import Foundation
import Security

/// Shared by the recent-project providers and the sandboxed Finder extension.
/// The Finder extension never needs to read the editor's project history.
package enum ApplicationIdentity {
    package static let code = [
        "com.microsoft.vscode": "Code",
        "com.microsoft.vscodeinsiders": "Code - Insiders",
        "com.todesktop.230313mzl4w4u92": "Cursor",
    ]
    package static let zed = ["dev.zed.zed": "stable", "dev.zed.zed-preview": "preview", "dev.zed.zed-nightly": "nightly"]
    package static let jetBrains = [
        "com.jetbrains.intellij": "IntelliJIdea", "com.jetbrains.intellij.ce": "IdeaIC",
        "com.jetbrains.pycharm": "PyCharm", "com.jetbrains.pycharm.ce": "PyCharmCE",
        "com.jetbrains.webstorm": "WebStorm", "com.jetbrains.phpstorm": "PhpStorm",
        "com.jetbrains.goland": "GoLand", "com.jetbrains.clion": "CLion",
        "com.jetbrains.rider": "Rider", "com.jetbrains.rubymine": "RubyMine",
        "com.jetbrains.datagrip": "DataGrip", "com.jetbrains.dataspell": "DataSpell",
        "com.jetbrains.rustrover": "RustRover", "com.jetbrains.aqua": "Aqua",
        "com.jetbrains.appcode": "AppCode", "com.jetbrains.writerside": "Writerside",
    ]
    package static let terminal = "com.apple.Terminal"
    package static let ghostty = "com.mitchellh.ghostty"
    package static let iTerm = "com.googlecode.iterm2"
    package static let systemTerminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app", isDirectory: true)
    package static let pasteboardMarker = "org.pimtap.selfWrite"

    package static func trusted(_ url: URL, bundleID: String, checkingResources: Bool = true) -> Bool {
        let id = bundleID.lowercased()
        let team: String?
        switch id {
        case "com.apple.terminal", "com.apple.dt.xcode": team = nil
        case ghostty: team = "24VZTF6M5V"
        case iTerm: team = "H7V7XYVQ7D"
        case "com.microsoft.vscode", "com.microsoft.vscodeinsiders": team = "UBF8T346G9"
        case "com.todesktop.230313mzl4w4u92": team = "VDXQ22DGB9"
        case "com.sublimetext.4", "com.sublimetext.3": team = "Z6D26JE4Y4"
        default:
            if jetBrains[id] != nil { team = "2ZEFAR8TH3" }
            else if zed[id] != nil { team = "MQ55VZLNZQ" }
            else { return false }
        }
        let signer = team.map { "anchor apple generic and certificate leaf[subject.OU] = \"\($0)\"" } ?? "anchor apple"
        let rule = "identifier \"\(bundleID)\" and \(signer)"
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags()
        guard SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, flags, &requirement) == errSecSuccess, let requirement else { return false }
        // Discovery only. Recheck the full signature before handing off a URL.
        let validation = checkingResources ? flags : SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        return SecStaticCodeCheckValidity(code, validation, requirement) == errSecSuccess
    }
}
