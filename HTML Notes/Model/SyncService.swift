import Foundation
import Observation
import Security
#if canImport(UIKit)
import UIKit
#endif

/// Owns the connection to a self-hosted HTML Notes server and runs `SyncEngine` against the current library.
@MainActor
@Observable
final class SyncService {
    enum Status: Equatable {
        case off
        case idle
        case syncing
        case synced(Date)
        case failed(String)
    }

    private static let urlKey = "syncServerURL"
    private static let tokenAccount = "syncServerToken"

    private(set) var serverURL: URL?
    private(set) var status: Status = .off
    private(set) var lastReport: SyncEngine.Report?
    @ObservationIgnored private var lastAttempt: Date = .distantPast
    @ObservationIgnored private var lastLocalSignature: Int?

    init() {
        if let raw = UserDefaults.standard.string(forKey: Self.urlKey), let url = URL(string: raw), Keychain.read(Self.tokenAccount) != nil {
            serverURL = url
            status = .idle
        }
    }

    var isConnected: Bool { serverURL != nil }

    static func normalizedURL(_ text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") { trimmed = "http://" + trimmed }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), url.host() != nil, ["http", "https"].contains(url.scheme ?? "") else { return nil }
        return url
    }

    func connect(to text: String, token: String, library: Library) async throws {
        guard let url = Self.normalizedURL(text) else { throw URLError(.badURL) }
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        try await SyncEngine(root: library.root, server: url, token: token).verify()
        Keychain.write(token, account: Self.tokenAccount)
        UserDefaults.standard.set(url.absoluteString, forKey: Self.urlKey)
        serverURL = url
        status = .idle
        await sync(library, force: true)
    }

    func disconnect() {
        UserDefaults.standard.removeObject(forKey: Self.urlKey)
        Keychain.delete(Self.tokenAccount)
        serverURL = nil
        status = .off
        lastReport = nil
    }

    /// Syncs when forced, when the library changed since the last sync, or every 30 seconds to pick up other devices' edits.
    func sync(_ library: Library, force: Bool = false) async {
        guard let serverURL, let token = Keychain.read(Self.tokenAccount), status != .syncing else { return }
        let signature = Self.signature(of: library)
        let due = Date.now.timeIntervalSince(lastAttempt) > 30
        guard force || due || signature != lastLocalSignature else { return }

        lastAttempt = .now
        status = .syncing
        let engine = SyncEngine(root: library.root, server: serverURL, token: token)
        let stateURL = Self.stateURL(root: library.root, server: serverURL)
        let device = Self.deviceName
        do {
            let report = try await Task.detached(priority: .utility) {
                var state = Self.loadState(stateURL)
                let report = try await engine.sync(state: &state, deviceName: device)
                Self.saveState(state, to: stateURL)
                return report
            }.value
            lastReport = report
            status = .synced(.now)
            if report.changedLocalFiles || report.uploaded > 0 { await library.refresh() }
            lastLocalSignature = Self.signature(of: library)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private static func signature(of library: Library) -> Int {
        var hasher = Hasher()
        for file in library.files.values.sorted(by: { $0.path < $1.path }) {
            hasher.combine(file.path)
            hasher.combine(file.modified)
        }
        hasher.combine(library.metadata)
        return hasher.finalize()
    }

    // MARK: State

    nonisolated static func stateURL(root: URL, server: URL) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Sync", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let key = SyncEngine.sha256(Data((root.standardizedFileURL.path + "|" + server.absoluteString).utf8)).prefix(24)
        return support.appending(path: "\(key).json")
    }

    nonisolated static func loadState(_ url: URL) -> SyncEngine.State {
        guard let data = try? Data(contentsOf: url) else { return SyncEngine.State() }
        return (try? JSONDecoder().decode(SyncEngine.State.self, from: data)) ?? SyncEngine.State()
    }

    nonisolated static func saveState(_ state: SyncEngine.State, to url: URL) {
        if let data = try? JSONEncoder().encode(state) { try? data.write(to: url, options: .atomic) }
    }

    static var deviceName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }
}

enum Keychain {
    private static let service = Bundle.main.bundleIdentifier ?? "com.luigiinred.htmlnotes"

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, account: String) {
        delete(account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
