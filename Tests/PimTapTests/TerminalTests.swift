import AppKit
import Testing
@testable import PimTapKit

@Test func terminalOnlyAcceptsExplicitSingleLineCommands() {
    var settings = TerminalSettings()
    #expect(settings.application == .ghostty && settings.searchHistory && settings.source == .both)
    #expect(settings.command(in: ">echo 'a  b' | cat", scope: .root) == "echo 'a  b' | cat")
    #expect(settings.command(in: "> pwd", scope: .category(.all)) == "pwd")
    #expect(settings.command(in: "> pwd", scope: .category(.files)) == nil)
    #expect(settings.command(in: "a > b", scope: .root) == nil)
    settings.trigger = .dollar
    #expect(settings.command(in: "> pwd", scope: .root) == nil)
    #expect(settings.command(in: "$ echo $HOME", scope: .root) == "echo $HOME")
    for invalid in ["", "   ", "a\rb", "a\nb", "a\u{2028}b", "a\u{202e}b", "a\u{1b}b", "a\0b", String(repeating: "a", count: 4097)] {
        #expect(!TerminalCommand.valid(invalid))
    }
}

@Test func shellHistoryReadsOnlySelectedFilesAndDropsUnsafeRows() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    try fixture.file(".zsh_history", text: ": 12345:0;pwd\n: 12346:3;echo 中文\necho \\\nskip continuation\nls\n: 12348:0;pwd\n")
    try fixture.file(".bash_history", text: "#1234567890\nls\ngit status\n")
    let zsh = ShellHistory(home: fixture.root, source: .zsh)
    #expect(zsh.matches("", app: .system).map(\.item.title) == ["pwd", "ls", "echo 中文"])
    let bash = ShellHistory(home: fixture.root, source: .bash)
    #expect(bash.commands.map(\.text) == ["git status", "ls"])
    let both = ShellHistory(home: fixture.root, source: .both)
    #expect(both.matches("ls", app: .system).isEmpty)
    #expect(both.matches("STATUS git", app: .system).map(\.item.title) == ["git status"])
    #expect(both.matches("", app: .system).count == 4)
    let other = try fixture.folder("linked")
    try FileManager.default.createSymbolicLink(at: other.url.appendingPathComponent(".bash_history"), withDestinationURL: fixture.root.appendingPathComponent(".bash_history"))
    #expect(ShellHistory(home: other.url, source: .both).commands.isEmpty)
}

@MainActor @Test func terminalSearchIsIsolatedAndHistoryNeverRunsByDefault() async throws {
    let f = try Fixture()
    defer { f.remove() }
    try f.file(".zsh_history", text: "echo old\necho new\n")
    let store = PreferenceStore(directory: f.root)
    let session = SearchSession(store: store)
    session.historyHome = f.root
    session.demandTabs = { scope in
        #expect(scope == nil)
        return false
    }
    session.type(">")
    while session.pending { try await Task.sleep(for: .milliseconds(2)) }
    #expect(session.results.rows.map(\.item.title) == ["echo new", "echo old"])
    #expect(session.results.selected == nil && session.results.numberSelectsOnly)
    session.type("> echo")
    session.updateTabs([], pending: true, refresh: true)
    while session.pending { try await Task.sleep(for: .milliseconds(2)) }
    #expect(session.results.selected?.title == "echo")
    #expect(session.results.rows.count == 3 && session.tabScope == nil && !session.filePending)
    session.type("> echo new")
    session.type("> echo old")
    while session.pending { try await Task.sleep(for: .milliseconds(2)) }
    #expect(session.results.rows.map(\.item.title) == ["echo old"])
    let point = session.savePosition()
    session.suspend()
    store.update { $0.terminal.trigger = .bang; $0.terminal.searchHistory = false; $0.terminal.application = .system }
    let savedSettings = PreferenceStore(directory: f.root).value.terminal
    #expect(savedSettings.application == .system && !savedSettings.searchHistory)
    session.resume(point, previousMode: .mixed, previousStyle: false)
    #expect(session.text == "! echo old" && session.results.selected?.title == "echo old")
    session.type("!")
    #expect(session.inTerminal && session.results.rows.isEmpty && !session.pending)
    session.type("! echo\nother")
    #expect(session.results.rows.isEmpty && !session.issue.isEmpty)
    session.close()
    #expect(!session.inTerminal && session.results.rows.isEmpty && session.text.isEmpty)
    let saved = try String(contentsOf: store.file, encoding: .utf8)
    #expect(!saved.contains("echo"))
}

@MainActor @Test func launchingTerminalDoesNotRequestAnEmptyWindow() {
    for app in TerminalApp.allCases {
        let config = app.launchConfiguration()
        #expect(!config.activates && !config.createsNewApplicationInstance)
        #expect(config.appleEvent?.eventClass == 0x61736372 && config.appleEvent?.eventID == 0x6E6F6F70) // ascr/noop
        #expect(config.arguments == (app == .ghostty ? ["--initial-window=false"] : []))
    }
}

@Test func systemTerminalUsesNativeTabCommandWhenAvailable() throws {
    let text = #"printf '%s' "中文 $HOME" | cat"#
    for tabs in [true, false] {
        var requests = [NSAppleEventDescriptor]()
        let events = TerminalEvents(pid: 42) { requests.append($0); return .record() }
        try events.execute(text, in: .system, systemTabs: tabs)
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.eventClass == (tabs ? 0x74726D78 : kAECoreSuite))
        #expect(request.eventID == (tabs ? 0x64737462 : 0x646F7363))
        #expect(request.paramDescriptor(forKeyword: keyDirectObject)?.stringValue == text)
    }
}

@Test func ghosttyCreatesOneWindowThenTargetsItsTabs() throws {
    typealias AE = NSAppleEventDescriptor
    let text = #"printf '%s' "中文 $HOME" | cat"#
    let spec = AE.record()
    spec.setDescriptor(AE(typeCode: 0x47776E64), forKeyword: OSType(keyAEDesiredClass))
    spec.setDescriptor(AE(string: "window-id"), forKeyword: OSType(keyAEKeyData))
    let window = try #require(spec.coerce(toDescriptorType: typeObjectSpecifier))
    var requests = [AE]()
    let events = TerminalEvents(pid: 42) { event in
        let reply = AE(eventClass: kCoreEventClass, eventID: kAEAnswer, targetDescriptor: .null(), returnID: 1, transactionID: 0)
        if event.eventID == kAEGetData {
            let prop = event.paramDescriptor(forKeyword: keyDirectObject)
            #expect(prop?.forKeyword(OSType(keyAEKeyData))?.typeCodeValue == 0x4746576E)
            reply.setParam(requests.isEmpty ? AE(typeCode: 0x6D736E67) : window, forKeyword: keyDirectObject)
        } else { requests.append(event) }
        return reply
    }
    for _ in 0..<2 { try events.execute(text, in: .ghostty, systemTabs: false) }
    #expect(requests.map(\.eventID) == [0x4E57696E, 0x4E546162])
    for (index, event) in requests.enumerated() {
        #expect(event.eventClass == 0x47687374)
        let config = try #require(event.paramDescriptor(forKeyword: index == 0 ? 0x474E7753 : 0x474E7453))
        #expect(config.forKeyword(0x47536349)?.stringValue == text + "\r")
        let target = event.paramDescriptor(forKeyword: 0x474E7457)
        #expect(target?.forKeyword(OSType(keyAEKeyData))?.stringValue == (index == 0 ? nil : "window-id"))
    }
}

@Test func terminalDeliveryErrorsNeverResendCommands() {
    var sent = 0
    let events = TerminalEvents(pid: 42) { _ in
        sent += 1
        throw TerminalApp.Failure.delivery
    }
    #expect(throws: TerminalApp.Failure.delivery) { try events.execute("pwd", in: .system, systemTabs: true) }
    #expect(sent == 1)
    #expect(throws: TerminalApp.Failure.delivery) { try events.execute("pwd", in: .ghostty, systemTabs: false) }
    #expect(sent == 2)
}

@MainActor @Test func systemTerminalMatchesItsSigningRequirement() throws {
    let url = try #require(TerminalApp.system.installedURL)
    #expect(TerminalApp.system.trusted(url))
    #expect(!TerminalApp.ghostty.trusted(url))
}
