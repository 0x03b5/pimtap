import CryptoKit
import Foundation

@main struct Publisher {
    static func exportGitHub(to output: URL, publicKey: String?) throws {
        guard let publicKey, let key = Data(base64Encoded: publicKey), key.count == 32 else { throw PluginError.unavailable }
        let market = URL(fileURLWithPath: "build/PluginMarket", isDirectory: true)
        let catalog = market.appendingPathComponent("catalog.json")
        let data = try Data(contentsOf: catalog)
        guard data.count <= 1024 * 1024 else { throw PluginError.malformed }
        let signed = try JSONDecoder().decode(SignedPluginData.self, from: data)
        let index = try signed.verified(PluginCatalog.self, key: key)
        try index.validate()
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        for release in index.releases {
            let bytes = try Data(contentsOf: market.appendingPathComponent(release.filename))
            guard bytes.count <= PluginRelease.limit + 65536 else { throw PluginError.malformed }
            let package = try PropertyListDecoder().decode(PluginPackage.self, from: bytes)
            _ = try package.validated(key: key, expected: release)
            try bytes.write(to: output.appendingPathComponent(release.filename), options: .withoutOverwriting)
        }
        try data.write(to: output.appendingPathComponent("catalog.json"), options: .withoutOverwriting)
    }

    static func main() throws {
        let args = CommandLine.arguments
        let environment = ProcessInfo.processInfo.environment
        if args[1] == "--export-github" {
            do {
                try exportGitHub(to: URL(fileURLWithPath: args[2], isDirectory: true), publicKey: environment["PIMTAP_MARKET_PUBLIC_KEY"])
            } catch {
                FileHandle.standardError.write(Data("无法导出市场，请检查 PIMTAP_MARKET_PUBLIC_KEY、目录和插件包。\(error.localizedDescription)\n".utf8))
                exit(1)
            }
            return
        }
        let output = URL(fileURLWithPath: args[1], isDirectory: true)
        let key: Curve25519.Signing.PrivateKey
        if let encoded = environment["PIMTAP_MARKET_PRIVATE_KEY"] {
            guard let bytes = Data(base64Encoded: encoded) else { throw PluginError.untrusted }
            key = try .init(rawRepresentation: bytes)
        } else if environment["CI"] != nil {
            key = .init() // Test artifacts only. Never reuse a CI test key for distribution.
        } else {
            let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/PimTap Publisher")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = dir.appendingPathComponent("development.key")
            if FileManager.default.fileExists(atPath: file.path) {
                key = try .init(rawRepresentation: Data(contentsOf: file))
            } else {
                key = .init()
                try key.rawRepresentation.write(to: file, options: .withoutOverwriting)
            }
        }
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        if let pinned = environment["PIMTAP_MARKET_PUBLIC_KEY"], pinned != publicKey { throw PluginError.untrusted }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        func sign(_ value: some Encodable) throws -> SignedPluginData {
            let payload = try encoder.encode(value)
            return SignedPluginData(payload: payload, signature: try key.signature(for: payload))
        }
        var releases = [PluginRelease]()
        for name in args.dropFirst(2) {
            let manifest = URL(fileURLWithPath: "Plugins/\(name)/manifest.json")
            let command = try JSONDecoder().decode(PluginCommand.self, from: Data(contentsOf: manifest))
            let executable = output.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: executable.path) {
                // Preserve other reviewed packages byte-for-byte on a single-plugin build.
                guard command.valid else { throw PluginError.malformed }
                let file = "\(command.id)-\(command.version)-\(PluginRelease.architecture).pimtapplugin"
                let existing = URL(fileURLWithPath: "build/PluginMarket").appendingPathComponent(file)
                let package = try PropertyListDecoder().decode(PluginPackage.self, from: Data(contentsOf: existing))
                let release = try package.validated(key: key.publicKey.rawRepresentation)
                guard release.command == command else { throw PluginError.stale }
                releases.append(release)
                continue
            }
            let binary = try Data(contentsOf: executable)
            let release = PluginRelease(schema: 1, architecture: PluginRelease.architecture, command: command,
                                        bytes: binary.count, digest: Data(SHA256.hash(data: binary)))
            try release.validate()
            let package = PluginPackage(receipt: try sign(release), executable: binary)
            let data = try PropertyListEncoder().encode(package)
            try data.write(to: output.appendingPathComponent(release.filename), options: .atomic)
            releases.append(release)
        }
        let now = Int(Date().timeIntervalSince1970)
        let revoked = try JSONDecoder().decode([Data].self, from: Data(contentsOf: URL(fileURLWithPath: "Plugins/revoked.json")))
        let catalog = PluginCatalog(revision: now, releases: releases, revoked: revoked)
        try catalog.validate()
        try encoder.encode(sign(catalog)).write(to: output.appendingPathComponent("catalog.json"), options: .atomic)
        try publicKey.write(to: output.appendingPathComponent("public.key"), atomically: true, encoding: .utf8)
    }
}
