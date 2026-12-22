import Foundation

/// One language per process. macOS includes per-app overrides in the preferred languages.
public enum L {
    public static func resolve(_ preferences: [String]) -> String {
        for identifier in preferences {
            let language = Locale.Language(identifier: identifier)
            switch language.languageCode?.identifier {
            case "en": return "en"
            case "zh" where language.script?.identifier == "Hans": return "zh-Hans"
            default: continue
            }
        }
        return "en"
    }

    public static let language: String = {
        #if PIMTAP_PLUGIN
        if let host = ProcessInfo.processInfo.environment["PIMTAP_LANGUAGE"] { return resolve([host]) }
        #endif
        return resolve(Locale.preferredLanguages)
    }()

    // Relative dates and list conjunctions need the app language even in a bare
    // executable. Keep the user’s region for units, dates and decimal separators.
    public static let locale: Locale = {
        var components = Locale.Components(identifier: Locale.current.identifier)
        components.languageComponents = Locale.Language.Components(identifier: language)
        components.region = Locale.current.region
        return Locale(components: components)
    }()

    #if SWIFT_PACKAGE
    // App packaging installs the tables at the resource root alongside InfoPlist.strings.
    // SwiftPM tools and tests use their generated resource bundle instead.
    private static let resources: Bundle = {
        if Bundle.main.bundleURL.pathExtension == "app" { return .main }
        return .module
    }()
    private static func load(_ language: String) -> [String: String] {
        guard let url = resources.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language),
              let data = try? Data(contentsOf: url),
              let table = try? PropertyListDecoder().decode([String: String].self, from: data) else { return [:] }
        return table
    }
    private static let english = load("en")
    private static let chinese = load("zh-Hans")
    #else
    // Single-file plugin executables carry the same tables inside their signed bytes.
    private static let english = EmbeddedStrings.english
    private static let chinese = EmbeddedStrings.chinese
    #endif

    public static func translation(_ key: String, in language: String) -> String {
        if language == "zh-Hans", let value = chinese[key] { return value }
        return english[key] ?? key
    }

    public static func text(_ key: String, _ arguments: Any...) -> String {
        let singular = arguments.first as? Int == 1 && english[key + ".one"] != nil
        let template = translation(singular ? key + ".one" : key, in: language)
        guard !arguments.isEmpty else { return template }
        // Only substitute tokens in the original template. User text may itself contain {2} or %.
        return template.replacing(/\{([1-9])\}/) { match in
            guard let index = Int(match.1), index <= arguments.count else { return String(match.0) }
            let value = arguments[index - 1]
            if let number = value as? Int { return number.formatted(.number.locale(locale)) }
            return String(describing: value)
        }
    }
}
