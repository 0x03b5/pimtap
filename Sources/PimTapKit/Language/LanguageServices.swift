import CryptoKit
import Foundation
import Security
import LocalAuthentication

enum LanguageIssue: String, LocalizedError {
    case imageUnsupported, address, credential, invalid, connection, incomplete, tooLong, noText, storage, noService, searchEmpty, searchFormat, searchAddress
    var errorDescription: String? { L.text("language.error.\(rawValue)") }
    static func describe(_ error: Error) -> String {
        (error as? LanguageIssue ?? .connection).localizedDescription
    }
}

struct ModelProfile: Codable, Identifiable, Equatable, Sendable {
    enum API: String, Codable, CaseIterable, Sendable { case completions = "Chat Completions", responses = "Responses" }
    var id = UUID()
    var name = ""
    var api = API.completions
    var base = "http://127.0.0.1:8000/v1"
    var model = ""
    var streaming = true
    // Missing in older profiles. Never infer image support from a model name.
    var multimodal: Bool?
    var supportsImages: Bool { multimodal == true }
    var credential: UUID?
    var budget = 24000

    var endpoint: URL? {
        guard !base.contains("\\"), !base.contains("%"), let parts = URLComponents(string: base),
              let host = parts.host, !host.isEmpty, parts.query == nil, parts.fragment == nil,
              parts.user == nil, parts.password == nil, !base.contains("@"),
              let url = URL(string: base, encodingInvalidCharacters: false),
              parts.scheme == "https" || (parts.scheme == "http" && Self.loopback(host)),
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        let suffix = api == .responses ? "responses" : "chat/completions"
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !["responses", "chat/completions"].contains(where: { path == $0 || path.hasSuffix("/" + $0) }) else { return nil }
        return url.appendingPathComponent(suffix)
    }
    static func loopback(_ host: String) -> Bool { ["127.0.0.1", "[::1]", "::1"].contains(host) }
    var local: Bool { Self.loopback(endpoint?.host ?? "") }
    var configured: Bool {
        endpoint != nil && !name.cleaned.isEmpty && !model.cleaned.isEmpty && (local || credential != nil)
    }
    var displayName: String { name == model ? name : name + " · " + model }
    var destination: String { [name, model, endpoint?.absoluteString ?? ""].joined(separator: " · ") }
    var identity: String { [id.uuidString, endpoint?.absoluteString ?? "", model].joined(separator: "\n") }
    var keyAccount: String? { credential.map { $0.uuidString + "-" + (endpoint?.absoluteString ?? "") } }
    func validate(key: String?) throws {
        guard endpoint != nil, !name.isEmpty, !model.isEmpty, !model.contains(where: \.isWhitespace),
              !name.contains(where: \.isNewline), (1000...200000).contains(budget) else { throw LanguageIssue.address }
        guard (key == nil && local && credential == nil) || (key?.isValidServiceKey == true) else { throw LanguageIssue.credential }
    }
}

extension String {
    var isValidServiceKey: Bool { !isEmpty && utf8.allSatisfy { (33...126).contains($0) } }
    var cleaned: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum TranslationSource: String, Codable, CaseIterable, Sendable {
    case apple, google, model
    var symbol: String { switch self { case .apple: "apple.logo"; case .google: "globe"; case .model: "sparkles" } }
    var title: String { L.text("language.provider.\(rawValue)") }
}

struct LanguageServices: Codable, Sendable, Equatable {
    var profiles: [ModelProfile] = []
    var chatID: UUID?
    var translatorID: UUID?
    var webSearch: WebSearchConfig?
    var googleCredential: UUID?
    var appleEnabled: Bool?
    var modelEnabled: Bool?
    var googleEnabled = false
    var order = TranslationSource.allCases
    var instruction = ""
    var retention = 0
    var keepDraft = false
    var chat: ModelProfile? { profiles.first { $0.id == chatID && $0.configured } }
    var translator: ModelProfile? { profiles.first { $0.id == translatorID && $0.configured } }
    var googleAccount: String? { googleCredential.map { "google-" + $0.uuidString } }
    var sources: [TranslationSource] {
        order.filter { source in
            switch source {
            case .apple: appleEnabled != false
            case .google: googleEnabled && googleCredential != nil
            case .model: modelEnabled != false && translator != nil
            }
        }
    }
}

struct LanguageVault: Sendable {
    let service: String
    static let current = LanguageVault(service: (Bundle.main.bundleIdentifier ?? "org.pimtap.tests") + ".language")
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }
    func read(_ account: String, interactive: Bool = true) throws -> Data? {
        var q = query(account)
        if !interactive {
            let context = LAContext()
            context.interactionNotAllowed = true
            q[kSecUseAuthenticationContext as String] = context
        }
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = interactive ? SecItemCopyMatching(q as CFDictionary, &result)
            : Self.silentLookup(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw LanguageIssue.credential }
        return data
    }
    // Legacy file-based login keychains can still show an ACL prompt even when
    // LAContext disallows interaction. Scope the legacy switch to this lookup.
    private static func silentLookup(_ query: CFDictionary, _ result: inout CFTypeRef?) -> OSStatus {
        var wasAllowed = DarwinBoolean(false)
        guard SecKeychainGetUserInteractionAllowed(&wasAllowed) == errSecSuccess,
              SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else { return errSecInteractionNotAllowed }
        defer { SecKeychainSetUserInteractionAllowed(wasAllowed.boolValue) }
        return SecItemCopyMatching(query, &result)
    }
    func key(_ account: String?) throws -> String? {
        guard let account else { return nil }
        guard let data = try read(account), let key = String(data: data, encoding: .utf8), key.isValidServiceKey else { throw LanguageIssue.credential }
        return key
    }
    func insert(_ data: Data, for account: String) throws {
        var q = query(account)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw LanguageIssue.credential }
    }
    func delete(_ account: String) throws {
        let result = SecItemDelete(query(account) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw LanguageIssue.credential }
    }
}

struct DialogueTurn: Codable, Identifiable, Sendable, Equatable {
    var id = UUID()
    let question: String
    let answer: String
    var sources: [WebSource]?
    var hadImage: Bool?
    var displayQuestion: String { hadImage == true ? L.text("chat.sentImage") + (question.isEmpty ? "" : "\n" + question) : question }
}

struct Dialogue: Codable, Identifiable, Sendable, Equatable {
    var id = UUID()
    let target: String
    var updated = Date()
    var turns: [DialogueTurn] = []

    func canResume(at date: Date) -> Bool {
        (0...1800).contains(date.timeIntervalSince(updated))
    }

    func context(for profile: ModelProfile, question: String, include: Bool) throws -> [DialogueTurn] {
        guard profile.identity == target else { throw LanguageIssue.noService }
        var remaining = profile.budget - question.unicodeScalars.count
        guard remaining >= 0 else { throw LanguageIssue.tooLong }
        guard include else { return [] }
        var result: [DialogueTurn] = []
        for exchange in turns.suffix(8).reversed() {
            if exchange.question.cleaned.isEmpty { continue }
            remaining -= exchange.question.unicodeScalars.count + exchange.answer.unicodeScalars.count
            if remaining < 0 { break }
            result.append(exchange)
        }
        return result.reversed()
    }
}

struct DialogueArchive: Sendable {
    let url: URL
    var vault = LanguageVault.current
    var suppliedKey: SymmetricKey?

    // An update can change Keychain access. Never prompt for history just to
    // prune it. Only the key lookup runs off-main, so file writes stay serialized.
    func forMaintenance() async -> Self? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return await Task.detached(priority: .utility) {
            guard let key = try? encryptionKey(create: false, interactive: false) else { return nil }
            return Self(url: url, vault: vault, suppliedKey: key)
        }.value
    }

    private func encryptionKey(create: Bool, interactive: Bool = true) throws -> SymmetricKey {
        if let suppliedKey { return suppliedKey }
        let account = "history-v1"
        if let data = try vault.read(account, interactive: interactive) { return SymmetricKey(data: data) }
        guard create else { throw LanguageIssue.storage }
        let key = SymmetricKey(size: .bits256)
        try vault.insert(key.withUnsafeBytes { Data($0) }, for: account)
        return key
    }
    func load(days: Int, now: Date = Date()) throws -> [Dialogue] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        if days <= 0 { try save([]); return [] }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: url))
        let bytes = try AES.GCM.open(box, using: encryptionKey(create: false))
        let all = try JSONDecoder().decode([Dialogue].self, from: bytes)
        let recent = all.filter { now.timeIntervalSince($0.updated) < Double(days) * 86400 }
        if recent.count != all.count { try save(recent) }
        return recent
    }
    func save(_ records: [Dialogue]) throws {
        if records.isEmpty {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        let key = try encryptionKey(create: !FileManager.default.fileExists(atPath: url.path))
        let data = try JSONEncoder().encode(records)
        guard let bytes = try AES.GCM.seal(data, using: key).combined else { throw LanguageIssue.storage }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try PreferenceStore.writePrivate(bytes, to: url)
    }
}

extension PreferenceStore {
    var services: LanguageServices { value.languageServices ?? LanguageServices() }
    var dialogues: DialogueArchive { DialogueArchive(url: directory.appendingPathComponent("conversations.sealed")) }
}
