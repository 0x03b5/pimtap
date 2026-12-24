import Foundation
import Testing
@testable import PimTapKit

private let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

private func table(_ path: String) throws -> [String: String] {
    let data = try Data(contentsOf: project.appendingPathComponent(path))
    return try PropertyListDecoder().decode([String: String].self, from: data)
}

@Test func localizationResolvesAppLanguageAndFallsBackToChinese() {
    if let flag = CommandLine.arguments.firstIndex(of: "-AppleLanguages"), flag + 1 < CommandLine.arguments.count {
        let requested = CommandLine.arguments[flag + 1]
        if requested == "(en)" { #expect(L.language == "en") }
        if requested == "(zh-Hans)" || requested == "(fr)" { #expect(L.language == "zh-Hans") }
    }
    for locale in ["zh-Hans", "zh-CN", "zh_SG", "zh-Hans-US"] { #expect(L.resolve([locale]) == "zh-Hans") }
    for locale in ["fr", "zh-Hant", "zh-TW"] { #expect(L.resolve([locale]) == "zh-Hans") }
    #expect(L.resolve(["en-GB"]) == "en")
    #expect(L.resolve(["de-DE", "zh-Hans", "en"]) == "zh-Hans")
    #expect(L.resolve(["en-US", "zh-CN"]) == "en")
    #expect(L.resolve([]) == "zh-Hans")
    #expect(L.translation("actions.open", in: "de") == "打开")
    #expect(L.translation("actions.open", in: "zh-Hans") == "打开")
    #expect(L.locale.language.languageCode?.identifier == (L.language == "en" ? "en" : "zh"))
    #expect(L.locale.region == Locale.current.region)
    let group = "Work {2} %@ 100%"
    let result = L.text("clipDialogs.deleteItsSnippetsWillMove", group, "Archive")
    #expect(result.contains(group) && result.contains("Archive"))
    #expect(L.text("clipController.items", 1, "OK") == 1.formatted(.number.locale(L.locale)) + (L.language == "en" ? " item · OK" : " 项 · OK"))
    #expect(L.text("clipController.items", 2, "OK") == 2.formatted(.number.locale(L.locale)) + (L.language == "en" ? " items · OK" : " 项 · OK"))
}

@Test func localizedAppNamesKeepSearchAlternativesAndExistingSnippetGroups() throws {
    let finder = try #require(AppCatalog.application(at: AppCatalog.finder))
    #expect(finder.title == (L.language == "en" ? "Finder" : "访达"))
    for word in ["Finder", "访达", "fd"] { #expect(finder.index.rank(Query(word)) != nil) }
    for name in ["ALL", "Clipboard", "全部", "剪贴板"] { #expect(Snippets.reservedGroupName(name)) }
    #expect(!Snippets.reservedGroupName("Personal"))
    let legacy = Snippets(groups: [ClipGroup(name: "All", color: 0), ClipGroup(name: "Clipboard", color: 1)])
    #expect(legacy.valid)
}

@Test func localizedTablesMatchBundledValuesAndPlaceholders() throws {
    let root = "Sources/PimTapLocalization/Resources/"
    let english = try table(root + "en.lproj/Localizable.strings")
    let chinese = try table(root + "zh-Hans.lproj/Localizable.strings")
    #expect(english.keys == chinese.keys)
    func placeholders(_ value: String) -> [String] {
        value.matches(of: /\{\d+\}/).map { String($0.0) }.sorted()
    }
    for (key, value) in english {
        let zh = try #require(chinese[key])
        #expect(!value.isEmpty && !zh.isEmpty)
        #expect(placeholders(value) == placeholders(zh), "Mismatched arguments in \(key)")
        #expect(L.translation(key, in: "en") == value)
        #expect(L.translation(key, in: "zh-Hans") == zh)
        if key.hasSuffix(".one") {
            #expect(placeholders(value) == placeholders(english[String(key.dropLast(4))] ?? ""))
        }
    }
    for folder in ["Sources/PimTapKit", "Sources/FinderSupport", "Sources/PimTapFinder", "Sources/PimTapFinderActions", "Plugins"] {
        let files = try #require(FileManager.default.enumerator(atPath: project.appendingPathComponent(folder).path))
        for case let file as String in files where file.hasSuffix(".swift") {
            let source = try String(contentsOf: project.appendingPathComponent(folder + "/" + file), encoding: .utf8)
            for match in source.matches(of: #/L\.(?:text|translation)\("([\w.]+)"/#) {
                #expect(english[String(match.1)] != nil, "Missing \(match.1) in \(file)")
            }
        }
    }
}

@Test(arguments: ["Resources", "Resources/Finder"])
func privacyPromptsAreCompleteAndChineseByDefault(_ folder: String) throws {
    let info = try Data(contentsOf: project.appendingPathComponent(folder + "/Info.plist"))
    let plist = try #require(PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any])
    #expect(plist["CFBundleDevelopmentRegion"] as? String == "zh-Hans")
    let keys = Set(plist.keys.filter { $0.hasSuffix("UsageDescription") })
    let english = try table(folder + "/en.lproj/InfoPlist.strings")
    let chinese = try table(folder + "/zh-Hans.lproj/InfoPlist.strings")
    #expect(Set(english.keys) == keys && Set(chinese.keys) == keys)
    for key in keys {
        #expect(chinese[key] == plist[key] as? String)
        #expect(english[key] != chinese[key])
    }
}

@Test func localizedTitlesPreserveStoredValuesAndSignedPluginFields() throws {
    #expect(try JSONDecoder().decode(Mode.self, from: Data("\"混合搜索\"".utf8)) == .mixed)
    #expect(Kind.file.rawValue == "文件" && Visibility.direct.rawValue == "主框直搜")
    #expect(try JSONDecoder().decode(Visibility.self, from: Data("\"仅范围\"".utf8)) == .scope)
    #expect(Visibility.allCases.map(\.displayName) == (L.language == "en"
        ? ["Off", "Command Only", "Global Search"] : ["关闭", "仅命令搜索", "全局搜索"]))
    #expect(Object.entry(.calculator).id == "entry/计算器")
    #expect(Query("计算").entry == .calculator && Query("calc").entry == .calculator)
    #expect(Query("项目").entry == .recentProjects && Query("prj").entry == .recentProjects)
    for folder in ["Chat", "Currency", "JSON"] {
        let path = project.appendingPathComponent("Plugins/\(folder)/manifest.json")
        let command = try JSONDecoder().decode(PluginCommand.self, from: Data(contentsOf: path))
        let prefix = "plugin." + folder.lowercased()
        #expect(command.searchTitles == [command.title, L.translation(prefix + ".title", in: "en")])
        #expect(command.displayTitle == L.text(prefix + ".title"))
        #expect(command.displayDetail == L.text(prefix + ".detail"))
        #expect(command.title == L.translation(prefix + ".title", in: "zh-Hans"))
        #expect(command.detail == L.translation(prefix + ".detail", in: "zh-Hans"))
    }
    let other = PluginCommand(id: "org.pimtap.chat", title: "Custom", symbol: "circle", keywords: ["demo"],
                              detail: "User text", author: "Example", version: 1, network: false)
    #expect(other.displayTitle == other.title && other.displayDetail == other.detail)
}

@MainActor @Test func clipboardTypeSearchSupportsBothLanguagesAndPinyin() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let library = ClipLibrary(directory: fixture.root)
    let clip = Clip(text: "https://example.invalid")
    #expect(library.refresh(ClipOptions(recording: true), adding: clip))
    for query in ["链接", "link", "lianjie", "clipboard", "剪贴板"] {
        #expect(library.rows(.history, search: query).count == 1)
    }
}
