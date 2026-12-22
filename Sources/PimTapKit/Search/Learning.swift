import CryptoKit
import Foundation

/// Only keyed object digests and cumulative counts are persisted. Tab counts stay in memory.
@MainActor
final class Learning {
    private struct Totals: Codable {
        var counts: [String: Int]
    }

    // Both query-based formats used the same object digest as the current format.
    private struct LegacyRecord: Decodable {
        struct Usage: Decodable { let count: Int }
        let uses: [String: Usage]?
        let preferred: String?
        let candidate: String?
    }

    // The background bookmark search uses this snapshot before applying its result limit.
    struct Ranking: Sendable {
        fileprivate let secret: SymmetricKey
        fileprivate let frequencies: [String: Int]

        func counts(in candidates: [Hit]) -> [String: Int] {
            var counts = [String: Int]()
            for hit in candidates {
                if Task.isCancelled { break }
                if let id = Learning.digest(hit.id, using: secret), let count = frequencies[id] {
                    counts[hit.id] = count
                    if counts.count == frequencies.count { break }
                }
            }
            return counts
        }
    }

    private let store: PreferenceStore
    private var secret: SymmetricKey?
    private var frequencies = [String: Int]()
    private var tabBrowsers = [String: Browser]()
    private var lastOpened: String?
    var privateSession = false
    var count: Int { frequencies.count }
    var canUndo: Bool { lastOpened != nil }
    private var keyURL: URL { store.directory.appendingPathComponent("ranking.key") }
    private var file: URL { store.directory.appendingPathComponent("ranking.json") }
    private var active: Bool { store.value.learning && !privateSession && !store.readOnly }

    init(_ store: PreferenceStore) {
        self.store = store
        guard !store.readOnly, let data = try? Data(contentsOf: keyURL), data.count == 32 else { return }
        secret = SymmetricKey(data: data)
        guard let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        if let totals = try? decoder.decode(Totals.self, from: data) {
            frequencies = totals.counts.filter { $0.value > 0 }
        } else if let legacy = try? decoder.decode([String: LegacyRecord].self, from: data) {
            for record in legacy.values {
                if let uses = record.uses {
                    for (id, usage) in uses where usage.count > 0 { add(usage.count, to: id) }
                } else {
                    if let id = record.preferred { add(2, to: id) }
                    if let id = record.candidate, id != record.preferred { add(1, to: id) }
                }
            }
            if active { save() }
        }
    }

    private func add(_ amount: Int, to id: String) {
        let current = frequencies[id, default: 0]
        frequencies[id] = current + min(amount, Int.max - current)
    }

    private func makeKeyIfNeeded() -> Bool {
        if secret != nil { return true }
        guard !FileManager.default.fileExists(atPath: keyURL.path) else { return false }
        let fresh = SymmetricKey(size: .bits256)
        do {
            try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let material = fresh.withUnsafeBytes { Data($0) }
            try material.write(to: keyURL, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
            secret = fresh
            return true
        } catch { return false }
    }

    private nonisolated static func digest(_ id: String, using secret: SymmetricKey) -> String? {
        guard let data = try? JSONEncoder().encode(["object", id]) else { return nil }
        return Data(HMAC<SHA256>.authenticationCode(for: data, using: secret)).base64EncodedString()
    }

    func ranking(_ query: Query) -> Ranking? {
        guard active, !query.isSensitive, !query.scope.isSingleLevel, !query.fullText,
              !frequencies.isEmpty, let secret else { return nil }
        return Ranking(secret: secret, frequencies: frequencies)
    }

    func recordOpen(_ item: Item, query: Query? = nil) {
        guard active, query?.isSensitive != true, query?.fullText != true,
              item.object.local?.canRemember == true || item.kind == .bookmark || item.kind == .tab,
              makeKeyIfNeeded(), let secret, let id = Self.digest(item.id, using: secret),
              frequencies[id] != Int.max else { return }
        add(1, to: id)
        lastOpened = id
        if case let .tab(tab) = item.object { tabBrowsers[id] = tab.browser }
        else { save() }
    }

    func undo() {
        guard let id = lastOpened, let count = frequencies[id] else { return }
        lastOpened = nil
        let tab = tabBrowsers[id] != nil
        if count == 1 {
            frequencies[id] = nil
            tabBrowsers[id] = nil
        } else { frequencies[id] = count - 1 }
        if !tab { save() }
    }

    func removeObjects(_ ids: [String]) {
        guard let secret else { return }
        var modified = false
        for object in ids {
            guard let id = Self.digest(object, using: secret), frequencies.removeValue(forKey: id) != nil else { continue }
            if lastOpened == id { lastOpened = nil }
            if tabBrowsers.removeValue(forKey: id) == nil { modified = true }
        }
        if modified { save() }
    }

    func removeDisabledTabs() {
        for (id, browser) in tabBrowsers where store.value.tabs[browser, default: .off] == .off {
            tabBrowsers[id] = nil
            frequencies[id] = nil
            if lastOpened == id { lastOpened = nil }
        }
    }

    func clear() {
        frequencies.removeAll()
        tabBrowsers.removeAll()
        lastOpened = nil
        save()
    }

    private func save() {
        guard !store.readOnly else { return }
        let totals = Totals(counts: tabBrowsers.isEmpty ? frequencies : frequencies.filter { tabBrowsers[$0.key] == nil })
        do { try PreferenceStore.save(totals, to: file) }
        catch { store.onError?(L.text("learning.canTSaveRankingHistory")) }
    }
}
