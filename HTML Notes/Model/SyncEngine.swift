import CryptoKit
import Foundation

/// Two-way sync between the library folder and an Leaf Notes server. The folder stays the
/// working copy, so everything works offline; each sync compares both sides against the
/// hashes from the last successful sync to tell edits from deletions.
struct SyncEngine {
    struct RemoteFile: Codable, Equatable {
        var path: String
        var size: Int
        var modified: Double
        var hash: String
    }

    struct State: Codable, Equatable {
        struct LocalFile: Codable, Equatable {
            var hash: String
            var size: Int
            var modified: Double
        }
        /// Hash of each file as of the last sync, on both sides.
        var base: [String: String] = [:]
        /// Hash cache for local files, keyed by path, so unchanged files aren't re-read.
        var local: [String: LocalFile] = [:]
    }

    struct Report: Equatable {
        var uploaded = 0
        var downloaded = 0
        var deleted = 0
        var conflicts = 0

        var changedLocalFiles: Bool { downloaded > 0 || deleted > 0 || conflicts > 0 }
    }

    enum SyncError: LocalizedError {
        case unauthorized
        case server(Int)
        case notAServer

        var errorDescription: String? {
            switch self {
            case .unauthorized: "The server rejected the token."
            case .server(let status): "The server answered with status \(status)."
            case .notAServer: "That address isn't an Leaf Notes server."
            }
        }
    }

    static let metadataPath = Library.metadataDirectory + "/" + Library.metadataFile

    let root: URL
    let server: URL
    let token: String
    var session: URLSession = .shared

    // MARK: Network

    private func request(_ path: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: server.appending(path: path))
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    private func fileRequest(_ path: String, method: String) -> URLRequest {
        request("api/files/" + path, method: method)
    }

    private func check(_ response: URLResponse) throws -> Int {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw SyncError.unauthorized }
        return status
    }

    func verify() async throws {
        let (data, response) = try await session.data(for: request("api/health"))
        guard try check(response) == 200, String(decoding: data, as: UTF8.self).contains("html-notes-server") else { throw SyncError.notAServer }
        _ = try await manifest()
    }

    func manifest() async throws -> [RemoteFile] {
        struct Manifest: Decodable { var files: [RemoteFile] }
        let (data, response) = try await session.data(for: request("api/manifest"))
        let status = try check(response)
        guard status == 200 else { throw SyncError.server(status) }
        return try JSONDecoder().decode(Manifest.self, from: data).files
    }

    private func download(_ path: String) async throws -> Data {
        let (data, response) = try await session.data(for: fileRequest(path, method: "GET"))
        let status = try check(response)
        guard status == 200 else { throw SyncError.server(status) }
        return data
    }

    /// Returns the new hash, or nil when the server refused because the file changed underneath us.
    private func upload(_ path: String, data: Data, expecting hash: String?) async throws -> String? {
        var request = fileRequest(path, method: "PUT")
        request.setValue(hash ?? "", forHTTPHeaderField: "If-Match")
        let (_, response) = try await session.upload(for: request, from: data)
        let status = try check(response)
        if status == 409 { return nil }
        guard status == 200 else { throw SyncError.server(status) }
        return Self.sha256(data)
    }

    private func deleteRemote(_ path: String, expecting hash: String) async throws -> Bool {
        var request = fileRequest(path, method: "DELETE")
        request.setValue(hash, forHTTPHeaderField: "If-Match")
        let (_, response) = try await session.data(for: request)
        let status = try check(response)
        if status == 409 { return false }
        guard status == 200 else { throw SyncError.server(status) }
        return true
    }

    // MARK: Sync

    func sync(state: inout State, deviceName: String, now: Date = .now) async throws -> Report {
        let remote = Dictionary(try await manifest().map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let local = scanLocal(cache: &state)
        var report = Report()
        var pendingUploads: [String] = []

        for path in Set(remote.keys).union(local.keys).union(state.base.keys).sorted() {
            let l = local[path]
            let r = remote[path]?.hash
            let b = state.base[path]

            if l == r {
                state.base[path] = l
                continue
            }
            let localChanged = l != b
            let remoteChanged = r != b

            switch (localChanged, remoteChanged) {
            case (false, true):
                if let r {
                    try await pull(path, hash: r, state: &state)
                    report.downloaded += 1
                } else {
                    try Library.removeItem(at: url(for: path))
                    state.base[path] = nil
                    state.local[path] = nil
                    report.deleted += 1
                }
            case (true, false):
                if l != nil {
                    if let hash = try await upload(path, data: try Data(contentsOf: url(for: path)), expecting: r) {
                        state.base[path] = hash
                        report.uploaded += 1
                    }
                } else if let r {
                    if try await deleteRemote(path, expecting: r) { report.deleted += 1 }
                    state.base[path] = nil
                } else {
                    state.base[path] = nil
                }
            default:
                guard l != nil else {
                    if let r { try await pull(path, hash: r, state: &state); report.downloaded += 1 }
                    continue
                }
                guard let r else {
                    if let hash = try await upload(path, data: try Data(contentsOf: url(for: path)), expecting: nil) {
                        state.base[path] = hash
                        report.uploaded += 1
                    }
                    continue
                }
                report.conflicts += 1
                if path == Self.metadataPath {
                    let merged = Self.mergeMetadata(local: try Data(contentsOf: url(for: path)), remote: try await download(path))
                    try Library.coordinatedWrite(merged, to: url(for: path))
                    if let hash = try await upload(path, data: merged, expecting: r) { state.base[path] = hash }
                } else {
                    let copy = Self.conflictPath(for: path, device: deviceName, date: now)
                    try Library.coordinatedMove(from: url(for: path), to: url(for: copy))
                    state.local[path] = nil
                    try await pull(path, hash: r, state: &state)
                    pendingUploads.append(copy)
                }
            }
        }

        for path in pendingUploads {
            if let hash = try await upload(path, data: try Data(contentsOf: url(for: path)), expecting: nil) {
                state.base[path] = hash
                report.uploaded += 1
            }
        }
        return report
    }

    private func pull(_ path: String, hash: String, state: inout State) async throws {
        let data = try await download(path)
        let target = url(for: path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Library.coordinatedWrite(data, to: target)
        state.base[path] = Self.sha256(data)
        state.local[path] = nil
    }

    private func url(for path: String) -> URL {
        root.appending(path: path, directoryHint: .notDirectory)
    }

    /// Hashes every syncable file under the root, reusing cached hashes for files whose size and date haven't changed.
    func scanLocal(cache state: inout State) -> [String: String] {
        Self.scan(root, cache: &state)
    }

    static func scan(_ root: URL, cache state: inout State) -> [String: String] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
        var result: [String: String] = [:]
        var seen = Set<String>()
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants]) else { return [:] }
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let relative = Library.relativePath(of: url, root: root)
            if values?.isDirectory == true {
                if url.lastPathComponent.hasPrefix("."), relative != Library.metadataDirectory { enumerator.skipDescendants() }
                continue
            }
            if url.lastPathComponent.hasPrefix(".") { continue }
            if relative.hasPrefix(Library.metadataDirectory + "/"), relative != Self.metadataPath { continue }
            let size = values?.fileSize ?? 0
            let modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            seen.insert(relative)
            if let cached = state.local[relative], cached.size == size, cached.modified == modified {
                result[relative] = cached.hash
            } else if let data = try? Data(contentsOf: url) {
                let hash = Self.sha256(data)
                state.local[relative] = State.LocalFile(hash: hash, size: size, modified: modified)
                result[relative] = hash
            }
        }
        state.local = state.local.filter { seen.contains($0.key) }
        return result
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func conflictPath(for path: String, device: String, date: Date) -> String {
        let ns = path as NSString
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        let name = "\((ns.lastPathComponent as NSString).deletingPathExtension) (conflict \(TextTools.sanitizedFileName(device)) \(formatter.string(from: date)))"
        let file = ns.pathExtension.isEmpty ? name : name + "." + ns.pathExtension
        let folder = ns.deletingLastPathComponent
        return folder.isEmpty ? file : folder + "/" + file
    }

    /// Both sides' tags, pins, and collections survive; where both set the same note, this device wins.
    static func mergeMetadata(local: Data, remote: Data) -> Data {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let mine = (try? decoder.decode(LibraryMetadata.self, from: local)) ?? LibraryMetadata()
        let theirs = (try? decoder.decode(LibraryMetadata.self, from: remote)) ?? LibraryMetadata()
        var merged = theirs
        merged.notes.merge(mine.notes) { _, local in local }
        merged.comments.merge(mine.comments) { remote, local in NoteComment.merge(local, remote) }
        merged.memory = AgentMemory.merge(mine.memory, theirs.memory)
        for collection in mine.collections {
            if let index = merged.collections.firstIndex(where: { $0.id == collection.id }) {
                merged.collections[index] = collection
            } else {
                merged.collections.append(collection)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(merged)) ?? local
    }
}
