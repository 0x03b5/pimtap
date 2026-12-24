import Foundation

/// Use the explicit per-app language, independently of the Mac’s global language list.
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
        return "zh-Hans"
    }

    public struct Preference {
        private let defaults: UserDefaults
        private let domain: String

        public init(defaults: UserDefaults = .standard, domain: String = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName) {
            self.defaults = defaults
            self.domain = domain
        }

        // Reading the app domain directly excludes NSGlobalDomain's AppleLanguages.
        public var selection: String? {
            let languages = defaults.persistentDomain(forName: domain)?["AppleLanguages"] as? [String]
            return languages.map(L.resolve)
        }

        public func select(_ language: String) {
            defaults.set([L.resolve([language])], forKey: "AppleLanguages")
        }
    }

    // Finder keeps its process alive when the containing application restarts.
    // The extension may read just this dedicated domain, never the host's defaults.
    private static let finderDomain = Bundle.main.object(forInfoDictionaryKey: "PimTapFinderLanguageDomain") as? String
    public static var language: String {
        guard let finderDomain else { return launchLanguage }
        let value = CFPreferencesCopyValue("language" as CFString, finderDomain as CFString,
                                           kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
        return value == "en" ? "en" : "zh-Hans"
    }

    public static func publishFinderLanguage() {
        guard let id = Bundle.main.bundleIdentifier, ["org.pimtap.app", "org.pimtap.app.dev"].contains(id) else { return }
        let domain = (id + ".finder-language") as CFString
        CFPreferencesSetValue("language" as CFString, launchLanguage as CFString, domain,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    private static let launchLanguage: String = {
        #if PIMTAP_PLUGIN
        if let host = ProcessInfo.processInfo.environment["PIMTAP_LANGUAGE"] { return resolve([host]) }
        #endif
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        if let languages = arguments["AppleLanguages"] as? [String] { return resolve(languages) }
        return Preference().selection ?? "zh-Hans"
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
        if ["app", "appex", "xpc"].contains(Bundle.main.bundleURL.pathExtension) { return .main }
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
        if language == "en", let value = english[key] { return value }
        return chinese[key] ?? english[key] ?? key
    }

    public static func text(_ key: String, _ arguments: Any...) -> String {
        let singular = arguments.first as? Int == 1 && chinese[key + ".one"] != nil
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
