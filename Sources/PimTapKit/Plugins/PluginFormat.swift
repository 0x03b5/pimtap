import CryptoKit
import Foundation

// The publisher and host compile the same wire format. Neither a manifest
// field nor an embedded developer key can confer marketplace approval.
struct PluginCommand: Codable, Hashable, Sendable {
    let id, title, symbol: String
    let keywords: [String]
    let detail, author: String
    let version: Int
    let network: Bool

    var valid: Bool {
        func text(_ s: String, limit: Int) -> Bool {
            !s.isEmpty && s.utf8.count <= limit && s == s.trimmingCharacters(in: .whitespacesAndNewlines) &&
            !s.unicodeScalars.contains { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) }
        }
        return id.utf8.count <= 100 && id.wholeMatch(of: /[a-z][a-z0-9-]*(?:\.[a-z][a-z0-9-]*)+/) != nil &&
            (1...999999999).contains(version) && text(title, limit: 100) && text(author, limit: 100) &&
            text(detail, limit: 512) && text(symbol, limit: 80) && (1...16).contains(keywords.count) &&
            keywords.allSatisfy { text($0, limit: 64) }
    }
}

enum PluginError: String, Error, LocalizedError {
    case unavailable = "尚未配置市场公钥，请使用已配置插件市场的应用。"
    case untrusted = "认证签名无效，请从可信来源重新获取。"
    case malformed = "插件包或目录格式不正确，或文件过大。"
    case incompatible = "插件需要其他处理器架构或更新的宿主。"
    case damaged = "插件内容与认证记录不符，请重新安装。"
    case conflict = "插件标识、发布者或命令冲突，请先检查已安装项目。"
    case stale = "已有相同或更高版本，未替换。"
    case revoked = "该版本已被市场撤回。"
    case storage = "无法保存插件，请检查本机目录权限与剩余空间。"
    case missing = "找不到插件包。请刷新市场，或手动导入已认证的包。"

    #if SWIFT_PACKAGE
    var displayName: String {
        switch self {
        case .unavailable: L.text("pluginFormat.noMarketplacePublicKeyUse")
        case .untrusted: L.text("pluginFormat.invalidSignatureDownloadAgainFrom")
        case .malformed: L.text("pluginFormat.invalidOrOversizedPluginPackage")
        case .incompatible: L.text("pluginFormat.thisPluginRequiresADifferent")
        case .damaged: L.text("pluginFormat.pluginContentsDonTMatch")
        case .conflict: L.text("pluginFormat.pluginIdPublisherOrCommand")
        case .stale: L.text("pluginFormat.sameOrNewerVersionAlready")
        case .revoked: L.text("pluginFormat.theMarketplaceWithdrewThisVersion")
        case .storage: L.text("pluginFormat.canTSaveThePlugin")
        case .missing: L.text("pluginFormat.pluginPackageMissingRefreshThe")
        }
    }
    #else
    var displayName: String { rawValue }
    #endif
    var errorDescription: String? { displayName }
}

struct PluginRelease: Codable, Hashable, Sendable {
    #if arch(arm64)
    static let architecture = "arm64"
    #else
    static let architecture = "x86_64"
    #endif
    static let limit = 16 * 1024 * 1024
    let schema: Int
    let architecture: String
    let command: PluginCommand
    let bytes: Int
    let digest: Data
    var filename: String { "\(command.id)-\(command.version)-\(architecture).pimtapplugin" }

    func validate() throws {
        guard schema == 1, architecture == Self.architecture else { throw PluginError.incompatible }
        guard command.valid, (1...Self.limit).contains(bytes), digest.count == 32 else { throw PluginError.malformed }
    }
    func verify(_ binary: Data) throws {
        try validate()
        guard binary.count == bytes, Data(SHA256.hash(data: binary)) == digest else { throw PluginError.damaged }
    }
}

struct PluginCatalog: Codable, Sendable {
    let revision: Int
    let releases: [PluginRelease]
    let revoked: [Data]

    func validate() throws {
        guard revision > 0, releases.count <= 256, Set(releases.map(\.command.id)).count == releases.count,
              revoked.allSatisfy({ $0.count == 32 }) else { throw PluginError.malformed }
        for release in releases {
            try release.validate()
            guard !revoked.contains(release.digest) else { throw PluginError.revoked }
        }
    }
}

struct SignedPluginData: Codable, Equatable, Sendable {
    let payload: Data
    let signature: Data

    func verified<T: Decodable>(_ type: T.Type, key: Data?) throws -> T {
        guard let key, let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: key) else { throw PluginError.unavailable }
        guard verifier.isValidSignature(signature, for: payload) else { throw PluginError.untrusted }
        return try JSONDecoder().decode(T.self, from: payload)
    }
}

struct PluginPackage: Codable, Sendable {
    let receipt: SignedPluginData
    let executable: Data

    func validated(key: Data?, expected: PluginRelease? = nil) throws -> PluginRelease {
        let release = try receipt.verified(PluginRelease.self, key: key)
        if let expected, expected != release { throw PluginError.damaged }
        try release.verify(executable)
        return release
    }
}
