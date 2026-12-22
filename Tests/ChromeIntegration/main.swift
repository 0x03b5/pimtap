import AppKit
import Foundation

// Both Chromium profiles launch this same binary as their native messaging host.
// Never install a test host in the current user's Application Support directory.
let files = FileManager.default
let home = files.homeDirectoryForCurrentUser
let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
guard home.localPath.hasPrefix("/private/tmp/pimtap-tabs-"),
      files.fileExists(atPath: home.appendingPathComponent(".integration").path),
      support.isInside(home), NativeMessaging.location.isInside(home) else { exit(2) }
NativeMessaging.serveIfRequested()

struct CheckFailed: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

@MainActor
final class ChromeChecks {
    private let app = NSApplication.shared
    private let delegate = PimTapDelegate()
    private var controller: PimTapController { delegate.launcher }
    private var search: SearchSession { controller.session }
    private var injected: NSEvent?
    private let address = "https://gitlab.qa-pimtap.invalid/review?team=1#spec"

    // Let the test browser act only after the real panel has reached each checkpoint.
    private func ready(_ phase: String) {
        FileHandle.standardOutput.write(Data((phase + "\n").utf8))
    }

    private func wait(_ message: String, until predicate: () -> Bool) throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while !predicate() {
            guard ContinuousClock.now < deadline else {
                let state = "会话=\(controller.hasSession) 暂停=\(controller.suspended) 等待=\(search.pending) " +
                    "结果=\(search.results.rows.count) 标签=\(search.tabs.count) 部分=\(search.tabPartial)"
                throw CheckFailed("\(message)（\(state)）")
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    // Two browser choices for a new address must not satisfy the two-profile checks.
    private var bothProfiles: Bool {
        let matches = search.results.rows.compactMap { row -> UUID? in
            guard case let .tab(tab) = row.item.object, tab.browser == .chrome,
                  tab.address.original == address else { return nil }
            return tab.session
        }
        return !search.pending && !search.tabPartial && Set(matches).count == 2
    }

    private func browserStep(_ name: String) throws {
        let path = home.appendingPathComponent(name).path
        try wait("未收到 Chrome 的 \(name) 信号") { files.fileExists(atPath: path) }
    }

    private func press(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                            timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: controller.panel.windowNumber, context: nil,
                                            characters: "", charactersIgnoringModifiers: "",
                                            isARepeat: false, keyCode: code) else { throw CheckFailed("无法生成面板事件") }
        injected = event
        controller.panel.sendEvent(event)
        injected = nil
        controller.flagsChanged([])
    }

    private func checkScopedAccess() throws {
        if !controller.hasSession { controller.show() }
        guard let editor = controller.field.editor else { throw CheckFailed("未能聚焦主框") }
        editor.insertText("tabs", replacementRange: NSRange(location: 0, length: 0))
        try wait("主框未显示标签入口") { !search.pending && controller.selected?.object.destination == .category(.tabs) }
        guard search.tabs.isEmpty, search.results.rows.allSatisfy({ $0.item.kind != .tab }) else {
            throw CheckFailed("仅范围模式在主框请求了标签")
        }
        try press(48)
        try wait("进入范围后未收到两份配置的标签") {
            search.scope == .category(.tabs) && bothProfiles
        }
        try press(48, .shift)
        try wait("退出范围后仍保留标签或丢失原查询") {
            search.scope == .root && !search.pending && search.text == "tabs" && search.tabs.isEmpty &&
                search.results.rows.allSatisfy { $0.item.kind != .tab }
        }
        controller.dismiss(restore: false)
        ready("scoped")
    }

    private func typeAddress() throws {
        if !controller.hasSession { controller.show() }
        guard search.text.isEmpty, search.tabs.isEmpty, controller.field.stringValue.isEmpty,
              let editor = controller.field.editor else { throw CheckFailed("重新唤起未回到空框") }
        editor.insertText(address, replacementRange: NSRange(location: 0, length: 0))
        try wait("两套配置的同址结果应当空选") {
            search.text == address && search.results.rows.count == 2 && bothProfiles &&
                search.results.selectedID == nil && search.results.numberSelectsOnly
        }
        try press(36)
        guard !controller.executing, controller.hasSession, controller.selected == nil else {
            throw CheckFailed("空选时回车触发了操作")
        }
    }

    private func select(_ profile: String) throws -> String {
        let rows = search.results.rows
        guard let index = rows.firstIndex(where: { $0.item.subtitle.contains(" · \(profile) · ") }),
              index < 2 else { throw CheckFailed("找不到配置 \(profile)") }
        try press(index == 0 ? 18 : 19, .command)
        guard controller.hasSession, !controller.executing, controller.selected?.id == rows[index].id,
              controller.actions.first == .switchTab else { throw CheckFailed("⌘数字应只选中目标标签") }
        return rows[index].id
    }

    private func activate() throws {
        guard controller.selected?.kind == .tab, controller.actions[safe: search.results.action] == .switchTab else {
            throw CheckFailed("目标已不再是可切换的标签")
        }
        try press(36)
        try wait("切换后未收起或仍保留标签数据") {
            !controller.hasSession && !controller.executing && search.text.isEmpty && search.tabs.isEmpty
        }
    }

    private func checkSettingsReturn(to id: String, replaceWhileOpen: Bool = false) throws {
        try press(19, .option)
        guard controller.actions[safe: search.results.action] == .copyURL else {
            throw CheckFailed("未选中复制网址动作")
        }
        delegate.settings.panel.ignoresMouseEvents = true
        try press(43, .command)
        guard delegate.settings.isOpen, !controller.panel.isVisible, controller.suspended,
              search.tabScope == nil, search.tabs.isEmpty, search.results.rows.isEmpty else {
            throw CheckFailed("进入设置时标签或面板没有收起")
        }
        if replaceWhileOpen {
            ready("suspended")
            try browserStep("changed-in-settings")
        }
        delegate.settings.close()
        try wait("设置返回后未重新取得两份配置") {
            controller.hasSession && !controller.suspended && search.results.rows.count == 2 && bothProfiles
        }
        if replaceWhileOpen {
            guard controller.selected == nil, search.results.action == 0, search.text == address,
                  !search.tabs.contains(where: { $0.id == id }) else {
                throw CheckFailed("在设置中被替换的标签继承了旧选择或动作")
            }
            try press(36)
            guard !controller.executing, controller.hasSession else { throw CheckFailed("设置返回后误执行了替代页") }
            ready("cleared")
            return
        }
        guard controller.selected?.id == id, search.text == address, search.results.numberSelectsOnly else {
            throw CheckFailed("设置返回后未恢复同一窗口和标签")
        }
        guard controller.actions[safe: search.results.action] == .copyURL else {
            throw CheckFailed("设置返回后丢失了复制网址动作")
        }
        try press(18, .option)
        guard controller.actions[safe: search.results.action] == .switchTab else {
            throw CheckFailed("无法重新选择切换标签动作")
        }
        ready("resumed")
    }

    func run() throws {
        guard let executable = Bundle.main.executableURL else { throw CheckFailed("无测试程序路径") }
        let resources = URL(fileURLWithPath: files.currentDirectoryPath, isDirectory: true)
        let first = BrowserSetup(support: support, executable: executable, resources: resources)
        let second = BrowserSetup(support: home.appendingPathComponent("Second"), executable: executable, resources: resources)
        try first.install(.chrome)
        defer { try? first.remove(.chrome) }
        try second.install(.chrome)
        defer { try? second.remove(.chrome) }
        let store = delegate.settings.store
        guard store.directory.isInside(home), store.update({
            $0.searchHome = false
            $0.configured = true
            $0.tabs[.chrome] = .scope
        }) else { throw CheckFailed("无法建立隔离设置") }
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let intercept = controller.panel.intercept
        controller.panel.ignoresMouseEvents = true
        controller.panel.intercept = { [weak self] event in
            guard self?.injected === event else { return true }
            return intercept?(event) ?? false
        }
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        ready("ready")
        try browserStep("named")
        try wait("两个配置尚未连接") {
            delegate.settings.browserSummary?(.chrome).contains("已连接 2") == true && !search.indexing
        }
        try checkScopedAccess()
        guard store.update({ $0.tabs[.chrome] = .direct }) else { throw CheckFailed("未能切换到主框直搜") }
        delegate.sourcesChanged()
        controller.show()
        controller.field.editor?.insertText("gitlab.", replacementRange: NSRange(location: 0, length: 0))
        try wait("未选书签文件时，主框按域名片段查不到两份配置中的标签") {
            search.scope == .root && search.text == "gitlab." && bothProfiles
        }
        controller.dismiss(restore: false)
        try typeAddress()
        let work = try select("工作")
        try checkSettingsReturn(to: work)
        try activate()
        try typeAddress()
        let original = try select("工作")
        ready("work")
        try browserStep("replaced")
        try wait("被关闭的标签仍可执行") {
            !search.tabs.contains { $0.id == original } && controller.selected == nil
        }
        try press(36)
        guard !controller.executing && controller.hasSession else { throw CheckFailed("误切到了另一份配置") }
        delegate.refresh()
        try wait("同址新页继承了旧选中目标") {
            search.results.rows.count == 2 && bothProfiles && controller.selected == nil &&
                !search.tabs.contains { $0.id == original }
        }
        ready("blocked")
        let replacement = try select("工作")
        try checkSettingsReturn(to: replacement, replaceWhileOpen: true)
        try browserStep("choose-personal")
        _ = try select("个人")
        try activate()
        ready("personal")
        try browserStep("disconnected")
        try wait("断开后仍保留两份连接") { delegate.settings.browserSummary?(.chrome).contains("已连接 1") == true }
        guard store.update({ $0.tabs[.chrome] = .off }) else { throw CheckFailed("关闭来源失败") }
        delegate.sourcesChanged()
        guard search.tabs.isEmpty, !files.fileExists(atPath: NativeMessaging.location.path) else {
            throw CheckFailed("关闭来源后未清空标签和连接")
        }
        ready("done")
    }
}

do {
    try ChromeChecks().run()
} catch {
    FileHandle.standardError.write(Data("Chrome integration failed: \(error)\n".utf8))
    exit(1)
}
