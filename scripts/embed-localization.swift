import Foundation

// Standalone binaries have no resource directory. Embed just the strings used by
// their sources before signing, without changing the package or receipt format.
var keys = Set<String>()
for file in CommandLine.arguments.dropFirst() {
    let source = try String(contentsOfFile: file, encoding: .utf8)
    for match in source.matches(of: #/L\.text\("([\w.]+)"/#) { keys.insert(String(match.1)) }
}
print("enum EmbeddedStrings {")
for (language, name) in [("en", "english"), ("zh-Hans", "chinese")] {
    let url = URL(fileURLWithPath: "Sources/PimTapLocalization/Resources/\(language).lproj/Localizable.strings")
    let table = try PropertyListDecoder().decode([String: String].self, from: Data(contentsOf: url))
    print("    static let \(name): [String: String] = [")
    for key in keys.sorted() {
        guard table[key] != nil else { fatalError("Missing \(language) translation for \(key)") }
        for variant in [key, key + ".one"] {
            if let value = table[variant] { print("        \(variant.debugDescription): \(value.debugDescription),") }
        }
    }
    print("    ]")
}
print("}")
