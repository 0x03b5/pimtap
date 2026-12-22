import PimTapLocalization

typealias L = PimTapLocalization.L

// Only provide translations for known first-party copy. Never mutate signed data
// or replace a new or third-party description based on an identifier alone.
extension PluginCommand {
    private var translationPrefix: String? {
        guard author == "PimTap", ["org.pimtap.chat", "org.pimtap.json", "org.pimtap.currency"].contains(id) else { return nil }
        return "plugin." + id.dropFirst("org.pimtap.".count)
    }

    var searchTitles: [String] {
        guard let prefix = translationPrefix, title == L.translation(prefix + ".title", in: "zh-Hans") else { return [title] }
        return [title, L.translation(prefix + ".title", in: "en")]
    }

    var displayTitle: String { L.language == "en" ? searchTitles.last ?? title : title }
    var displayDetail: String {
        guard let prefix = translationPrefix, detail == L.translation(prefix + ".detail", in: "zh-Hans") else { return detail }
        return L.text(prefix + ".detail")
    }
}
