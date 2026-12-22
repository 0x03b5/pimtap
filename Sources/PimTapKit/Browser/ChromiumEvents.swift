import AppKit

// Target a running process, never a bundle URL. A quit during a query must not
// relaunch the browser. No titles, URLs or user input are executed as scripts.
struct ChromiumEvents {
    typealias Descriptor = NSAppleEventDescriptor
    enum Failure: Error { case denied, unavailable, changed }
    let pid: pid_t
    private let transport: (Descriptor) throws -> Descriptor

    init(pid: pid_t, transport: @escaping (Descriptor) throws -> Descriptor = {
        try $0.sendEvent(options: [.waitForReply, .neverInteract], timeout: 2)
    }) {
        self.pid = pid
        self.transport = transport
    }

    func authorize() throws {
        let target = Descriptor(processIdentifier: pid)
        let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
        if status == errAEEventNotPermitted { throw Failure.denied }
        guard status == noErr else { throw Failure.unavailable }
    }

    // Four-character codes from Chrome and Edge's scripting dictionaries.
    private enum Code {
        static let window: OSType = 0x6377696E // cwin
        static let folder: OSType = 0x43724246 // CrBF
        static let bookmark: OSType = 0x43724249 // CrBI
        static let tab: OSType = 0x43725462 // CrTb
        static let id: OSType = 0x49442020 // ID
        static let mode: OSType = 0x6D6F6465 // mode
        static let title: OSType = 0x706E616D // pnam
        static let url: OSType = 0x55524C20 // URL
        static let activeIndex: OSType = 0x61635449 // acTI
        static let minimized: OSType = 0x706D6E64 // pmnd
        static let index: OSType = 0x70696478 // pidx
    }

    private func object(_ kind: OSType, in container: Descriptor, form: OSType, key: Descriptor) throws -> Descriptor {
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: kind), forKeyword: OSType(keyAEDesiredClass))
        record.setDescriptor(container, forKeyword: OSType(keyAEContainer))
        record.setDescriptor(Descriptor(enumCode: form), forKeyword: OSType(keyAEKeyForm))
        record.setDescriptor(key, forKeyword: OSType(keyAEKeyData))
        guard let spec = record.coerce(toDescriptorType: typeObjectSpecifier) else { throw Failure.unavailable }
        return spec
    }

    private func every(_ kind: OSType, in container: Descriptor) throws -> Descriptor {
        guard let all = Descriptor(descriptorType: typeAbsoluteOrdinal, data: Descriptor(enumCode: OSType(kAEAll)).data) else {
            throw Failure.unavailable
        }
        return try object(kind, in: container, form: OSType(formAbsolutePosition), key: all)
    }

    private func property(_ code: OSType, of container: Descriptor, set value: Descriptor? = nil) throws -> Descriptor {
        try Task.checkCancellation()
        let spec = try object(typeProperty, in: container, form: OSType(formPropertyID), key: Descriptor(typeCode: code))
        let event = Descriptor(eventClass: kAECoreSuite, eventID: value == nil ? kAEGetData : kAESetData,
                               targetDescriptor: Descriptor(processIdentifier: pid), returnID: AEReturnID(kAutoGenerateReturnID),
                               transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(spec, forKeyword: keyDirectObject)
        if let value { event.setParam(value, forKeyword: keyAEData) }
        let reply: Descriptor
        do { reply = try transport(event) }
        catch let error as NSError where error.code == Int(errAEEventNotPermitted) { throw Failure.denied }
        catch let error as NSError where error.code == Int(errAENoSuchObject) { throw Failure.changed }
        let error = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value ?? 0
        if error == errAEEventNotPermitted { throw Failure.denied }
        if error == errAENoSuchObject { throw Failure.changed }
        guard error == 0 else { throw Failure.unavailable }
        if value != nil { return .null() }
        guard let result = reply.paramDescriptor(forKeyword: keyDirectObject) else { throw Failure.unavailable }
        return result
    }

    private func values(_ code: OSType, of container: Descriptor) throws -> [Descriptor] {
        let result = try property(code, of: container)
        guard result.descriptorType == typeAEList else { throw Failure.unavailable }
        return try (0..<result.numberOfItems).map { i in
            guard let value = result.atIndex(i + 1) else { throw Failure.changed }
            return value
        }
    }

    private func bookmarkID(_ value: Descriptor) throws -> String {
        guard let id = value.stringValue, !id.isEmpty else { throw Failure.changed }
        return id
    }

    private func identifier(_ value: Descriptor) throws -> Int {
        guard let raw = value.stringValue, let id = Int(raw), id >= 0 else { throw Failure.changed }
        return id
    }

    private func window(_ id: Descriptor) throws -> Descriptor {
        try object(Code.window, in: .null(), form: OSType(formUniqueID), key: id)
    }

    private func child(_ kind: OSType, of folder: Descriptor, index: Int32) throws -> Descriptor {
        try object(kind, in: folder, form: OSType(formAbsolutePosition), key: Descriptor(int32: index))
    }

    private func rootFolder(_ root: Bookmark.Path.Root) throws -> Descriptor {
        let code: OSType
        switch root {
        case .indexed(let index): return try child(Code.folder, of: .null(), index: index)
        case .bar: code = 0x43684242 // ChBB
        case .other: code = 0x43684F42 // ChOB
        }
        return try object(typeProperty, in: .null(), form: OSType(formPropertyID), key: Descriptor(typeCode: code))
    }

    // Some macOS versions protect Chromium's profile directory. The browser
    // exposes bookmark folders separately from tabs, even with no open windows.
    func bookmarks(browser: Browser, session: UUID) throws -> (items: [Item], partial: Bool) {
        var items = [Item]()
        var folders = 0
        var partial = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        func available() -> Bool {
            folders < 512 && items.count < 10000 && ContinuousClock.now < deadline
        }
        // A single folder can disappear mid-read. Keep its siblings, but never
        // retain any browser data on cancellation or loss of consent.
        func attempt<T>(_ read: () throws -> T) throws -> T? {
            do { return try read() }
            catch Failure.denied { throw Failure.denied }
            catch is CancellationError { throw CancellationError() }
            catch { return nil }
        }
        func visit(_ folder: Descriptor, root: Bookmark.Path.Root, path: [Int32], names: [String]) throws {
            guard available(), path.count < 32 else { partial = true; return }
            folders += 1
            let entries = try every(Code.bookmark, in: folder)
            let read = try attempt { () -> Bool in
                let ids = try values(Code.id, of: entries).map(bookmarkID)
                guard !ids.isEmpty else { return true }
                let addresses = try values(Code.url, of: entries)
                let titles = try values(Code.title, of: entries)
                guard addresses.count == ids.count, titles.count == ids.count,
                      try values(Code.id, of: entries).map(bookmarkID) == ids else { return false }
                let directory = names.joined(separator: " / ")
                for j in ids.indices {
                    try Task.checkCancellation()
                    guard items.count < 10000 else { return false }
                    guard let raw = addresses[j].stringValue, let address = WebAddress(raw) else { continue }
                    let mark = Bookmark(browser: browser, sourceID: session, profile: L.text("chromiumEvents.currentBrowserProfile"),
                                        key: "\(ids[j])/\(raw)", folder: directory, address: address,
                                        automationPath: .init(root: root, folders: path, index: Int32(j + 1)))
                    let title = String((titles[j].stringValue ?? "").prefix(512))
                    items.append(Item(.bookmark(mark), title: title.isEmpty ? address.host : title,
                                      subtitle: "\(browser.rawValue) · \(address.host)", alternatives: [address.host],
                                      keywords: [raw, directory]))
                }
                return true
            }
            if read != true { partial = true }
            guard let children = try attempt({ try values(Code.title, of: every(Code.folder, in: folder)) }) else {
                partial = true
                return
            }
            for i in children.indices {
                guard available() else { partial = true; break }
                let position = Int32(i + 1)
                let nested = try child(Code.folder, of: folder, index: position)
                try visit(nested, root: root, path: path + [position], names: names + [String((children[i].stringValue ?? "").prefix(160))])
            }
        }
        // The scripting dictionary also exposes the bar and other bookmarks
        // as independent properties. Try them when enumeration yields nothing.
        let roots = try attempt { try values(Code.title, of: every(Code.folder, in: .null())) } ?? []
        for i in roots.indices {
            let root = Bookmark.Path.Root.indexed(Int32(i + 1))
            try visit(rootFolder(root), root: root, path: [], names: [String((roots[i].stringValue ?? "").prefix(160))])
        }
        if items.isEmpty && available() {
            let completeEmpty = !roots.isEmpty && !partial
            partial = false
            for root in [Bookmark.Path.Root.bar, .other] {
                let folder = try rootFolder(root)
                let title = try attempt { try property(Code.title, of: folder) }?.stringValue
                try visit(folder, root: root, path: [], names: [String((title ?? (root == .bar ? L.text("chromiumEvents.bookmarksBar") : L.text("chromiumEvents.otherBookmarks"))).prefix(160))])
            }
            if items.isEmpty && completeEmpty { partial = false }
        }
        return (items, partial)
    }

    func validate(_ bookmark: Bookmark) throws -> Bool {
        guard let path = bookmark.automationPath else { return false }
        var folder = try rootFolder(path.root)
        for position in path.folders { folder = try child(Code.folder, of: folder, index: position) }
        let entry = try child(Code.bookmark, of: folder, index: path.index)
        let id = try bookmarkID(property(Code.id, of: entry))
        guard let url = try property(Code.url, of: entry).stringValue else { return false }
        return url == bookmark.address.original && bookmark.key == "\(id)/\(url)"
    }

    func snapshot(browser: Browser, session: UUID) throws -> (items: [Item], partial: Bool) {
        let windows = try values(Code.id, of: every(Code.window, in: .null()))
        var items = [Item]()
        var partial = false
        for raw in windows {
            do {
                let number = try identifier(raw)
                let owner = try window(raw)
                // Chrome's window mode is immutable. Never address a window by its
                // position or read any tab property until its mode is known.
                guard try property(Code.mode, of: owner).stringValue == "normal" else { continue }
                let tabs = try every(Code.tab, in: owner)
                let ids = try values(Code.id, of: tabs).map(identifier)
                let addresses = try values(Code.url, of: tabs)
                let titles = try values(Code.title, of: tabs)
                guard ids.count == addresses.count, ids.count == titles.count,
                      try values(Code.id, of: tabs).map(identifier) == ids else { partial = true; continue }
                for i in ids.indices {
                    guard let url = addresses[i].stringValue, let address = WebAddress(url) else { continue }
                    if items.count >= 1000 { return (items, true) }
                    let tab = Tab(browser: browser, session: session, profile: L.text("chromiumEvents.regularWindow"), window: number, number: ids[i], address: address)
                    let title = String((titles[i].stringValue ?? "").prefix(512))
                    items.append(Item(.tab(tab), title: title.isEmpty ? address.host : title,
                                      subtitle: L.text("chromiumEvents.windowSubtitle", browser.rawValue, number, address.host), alternatives: [address.host], keywords: [url]))
                }
            } catch Failure.changed {
                // A window can close between listing its ID and reading its
                // tabs. Permission errors and cancellation must still escape.
                partial = true
            }
        }
        return (items, partial)
    }

    func perform(_ tab: Tab, activate: Bool) throws {
        let windows = try values(Code.id, of: every(Code.window, in: .null()))
        guard let raw = try windows.first(where: { try identifier($0) == tab.window }) else { throw Failure.changed }
        let owner = try window(raw)
        guard try property(Code.mode, of: owner).stringValue == "normal" else { throw Failure.changed }
        let ids = try values(Code.id, of: every(Code.tab, in: owner)).map(identifier)
        guard let position = ids.firstIndex(of: tab.number) else { throw Failure.changed }
        let index = Descriptor(int32: Int32(position + 1))
        let target = try object(Code.tab, in: owner, form: OSType(formAbsolutePosition), key: index)
        guard try property(Code.url, of: target).stringValue == tab.address.original,
              try identifier(property(Code.id, of: target)) == tab.number else { throw Failure.changed }
        guard activate else { return }
        _ = try property(Code.activeIndex, of: owner, set: index)
        guard try property(Code.activeIndex, of: owner).int32Value == index.int32Value,
              try identifier(property(Code.id, of: target)) == tab.number,
              try property(Code.url, of: target).stringValue == tab.address.original else { throw Failure.changed }
        if try property(Code.minimized, of: owner).booleanValue {
            _ = try property(Code.minimized, of: owner, set: Descriptor(boolean: false))
        }
        _ = try property(Code.index, of: owner, set: Descriptor(int32: 1))
    }
}
