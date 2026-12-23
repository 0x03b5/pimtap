import Foundation

struct AppCatalog {
    static let defaults: [URL] = ["/Applications", "/System/Applications", "/System/Library/CoreServices/Applications",
                                  FilePolicy.home.appendingPathComponent("Applications").path].map { URL(fileURLWithPath: $0, isDirectory: true) }
    static let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)
    static let safari = URL(fileURLWithPath: "/Applications/Safari.app", isDirectory: true)
    static let safariSystemPath = "/System/Cryptexes/App/System/Applications/Safari.app"
    private static let synonyms = [
        "com.jetbrains.toolbox": ["JetBrains Toolbox", "tool", "Toolbox", "JetBrains Tools", "jbtool", "工具箱"],
        "com.jetbrains.intellij": ["IntelliJ IDEA", "IDEA", "IntelliJ"],
        "com.jetbrains.intellij.ce": ["IntelliJ IDEA CE", "IDEA", "IntelliJ"],
        "com.jetbrains.webstorm": ["WebStorm", "ws"],
        "com.jetbrains.pycharm": ["PyCharm", "py"],
        "com.jetbrains.pycharm.ce": ["PyCharm CE", "py"],
        "com.jetbrains.goland": ["GoLand", "go"],
        "com.jetbrains.rustrover": ["RustRover", "rr"],
        "com.jetbrains.phpstorm": ["PhpStorm", "php"],
        "com.jetbrains.datagrip": ["DataGrip", "dg"],
        "dev.zed.zed": ["Zed", "Zed Editor", "Zed 编辑器"],
        "dev.zed.zed-preview": ["Zed Preview", "Zed 预览版"],
        "dev.zed.zed-nightly": ["Zed Nightly"],
        "com.apple.finder": ["访达", "Finder"], "com.apple.calculator": ["计算器", "Calculator"],
        "com.apple.notes": ["备忘录", "Notes"], "com.apple.preview": ["预览", "Preview"],
        "com.apple.music": ["音乐", "Music"], "com.apple.terminal": ["终端", "Terminal"],
        "com.apple.textedit": ["文本编辑", "TextEdit"], "com.apple.systempreferences": ["系统设置", "系统偏好设置", "System Settings"],
        "com.apple.activitymonitor": ["活动监视器", "Activity Monitor"], "com.apple.safari": ["Safari 浏览器", "Safari"],
        "com.tencent.xinwechat": ["微信", "WeChat"], "com.tencent.weworkmac": ["企业微信", "WeCom"],
        "com.google.chrome": ["谷歌浏览器", "Google Chrome"], "com.microsoft.edgemac": ["微软浏览器", "Microsoft Edge"],
        "com.microsoft.vscode": ["VS Code", "VSCode", "Code", "Visual Studio Code"],
        "com.microsoft.vscodeinsiders": ["VS Code Insiders", "VSCode Insiders", "Code Insiders"],
        "com.todesktop.230313mzl4w4u92": ["Cursor", "Cursor 编辑器"],
        "com.apple.ical": ["日历", "Calendar"],
        "com.apple.spotlight": ["聚焦", "Spotlight"], "com.apple.mail": ["邮件", "Mail"],
    ]

    static func names(for bundleID: String) -> [String] { synonyms[bundleID.lowercased()] ?? [] }

    static func info(at url: URL) -> [String: Any]? { metadata(at: url)?.info }

    private static func metadata(at url: URL) -> (info: [String: Any], resources: URL, wrapped: Bool)? {
        if let info = plist(url.appendingPathComponent("Contents/Info.plist")) {
            return (info, url.appendingPathComponent("Contents/Resources", isDirectory: true), false)
        }

        // iPhone and iPad apps on macOS launch from the outer .app. Only use the
        // declared Wrapper/<name>.app for metadata, never as the launch target.
        let link = url.appendingPathComponent("WrappedBundle", isDirectory: false)
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return nil }
        let parts = target.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "Wrapper", !parts[1].hasPrefix("."), parts[1].hasSuffix(".app") else { return nil }
        let inner = url.appendingPathComponent(target, isDirectory: true)
        guard let info = plist(inner.appendingPathComponent("Info.plist", isDirectory: false), wrapped: true),
              info["CFBundlePackageType"] as? String == "APPL" else { return nil }
        return (info, inner, true)
    }

    private static func plist(_ url: URL, wrapped: Bool = false) -> [String: Any]? {
        let limit = 4_000_000
        // Reject additional symlinks, placeholders and non-regular files inside Wrapper.
        let data = wrapped
            ? try? SharedPreferences.readBytes(url, maxBytes: limit - 1)
            : try? Data(contentsOf: url, options: .mappedIfSafe)
        guard let data, data.count < limit else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    static func application(at url: URL) -> Item? {
        if url.path == safari.path, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            guard target == "../System/Cryptexes/App/System/Applications/Safari.app" || target == safariSystemPath,
                  let app = application(at: URL(fileURLWithPath: safariSystemPath, isDirectory: true)),
                  app.object.local?.bundleID == Browser.safari.bundleID else { return nil }
            return app
        }
        guard let directory = DiskObject.read(url), directory.kind == .folder, !directory.isPlaceholder,
              let (info, resources, wrapped) = metadata(at: url), let id = info["CFBundleIdentifier"] as? String, !id.isEmpty,
              info["LSBackgroundOnly"] as? Bool != true else { return nil }
        func resource(_ path: String) -> [String: Any]? {
            plist(resources.appendingPathComponent(path, isDirectory: false), wrapped: wrapped)
        }
        let table = resource("InfoPlist.loctable")
        var names: [String] = []
        var englishName: String?
        for locale in ["zh_CN", "zh-Hans", "en", "zh_TW"] {
            let strings = table?[locale] as? [String: Any] ?? resource("\(locale).lproj/InfoPlist.strings")
            if let localized = strings?["CFBundleDisplayName"] as? String ?? strings?["CFBundleName"] as? String,
               !localized.isEmpty, !localized.contains("$(") {
                names.append(localized)
                if locale == "en" { englishName = localized }
            }
        }
        let english = url.deletingPathExtension().lastPathComponent
        let bundleNames = [info["CFBundleDisplayName"], info["CFBundleName"]].compactMap { $0 as? String }
        let displayNames = wrapped ? names + bundleNames.filter { !$0.contains("$(") } : names
        let chineseName = displayNames.first(where: { $0.unicodeScalars.contains { (0x3400...0x9fff).contains($0.value) } })
            ?? Self.names(for: id).first ?? english
        // Keep every localized name searchable regardless of the display language.
        let title = L.language == "en" ? englishName ?? english : chineseName
        names.append(english)
        names += bundleNames
        names += Self.names(for: id)
        guard let app = DiskObject.read(url, appID: id, name: title), !app.isPlaceholder else { return nil }
        let subtitle = title == english ? (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath : english
        return Item(.local(app), title: title, subtitle: subtitle, alternatives: names, keywords: [id])
    }

    static func load(roots: [URL] = defaults, includeFinder: Bool = true, excluding: String? = nil) -> [Item] {
        load(policy: FilePolicy(roots: roots), includeFinder: includeFinder, excluding: excluding)
    }

    static func load(policy: FilePolicy, includeFinder: Bool = true, excluding: String? = nil) -> [Item] {
        let roots = policy.roots
        var seen = Set<String>()
        var apps = [Item]()
        func add(_ url: URL) {
            guard seen.insert(url.path).inserted, let app = application(at: url), app.object.local?.bundleID != excluding else { return }
            apps.append(app)
        }
        if includeFinder { add(finder) }
        if roots.contains(where: { $0.path == "/Applications" }) { add(safari) }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isAliasFileKey, .isUbiquitousItemKey]
        func visit(_ directory: URL, depth: Int) {
            guard policy.allowed(directory, folder: true),
                  directory.resolvingSymlinksInPath().localPath == directory.localPath,
                  let root = DiskObject.read(directory), root.kind == .folder, !root.isPlaceholder,
                  let children = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                                                                              options: [.skipsHiddenFiles]) else { return }
            for url in children {
                if Task.isCancelled { return }
                autoreleasepool {
                    guard policy.allowed(url), let props = try? url.resourceValues(forKeys: keys), props.isDirectory == true,
                          props.isSymbolicLink != true, props.isAliasFile != true, props.isUbiquitousItem != true else { return }
                    if url.pathExtension.lowercased() == "app" {
                        add(url)
                    } else if depth < 2, props.isPackage != true {
                        visit(url, depth: depth + 1)
                    }
                }
            }
        }
        for root in roots { visit(root, depth: 0) }
        return apps.sorted { $0.id < $1.id }
    }
}
