import Foundation
import Testing
@testable import HTML_Notes

struct SyncEngineUnitTests {
    @Test func conflictCopyKeepsFolderAndExtension() {
        let date = Date(timeIntervalSince1970: 1_796_000_000)
        let path = SyncEngine.conflictPath(for: "Work/Board.html", device: "Timmy's Mac", date: date)
        #expect(path.hasPrefix("Work/Board (conflict Timmy's Mac "))
        #expect(path.hasSuffix(").html"))
    }

    @Test func metadataMergeKeepsBothSides() throws {
        let shared = UUID()
        var mine = LibraryMetadata()
        mine.notes["a.md"] = NoteMeta(tags: ["mine"])
        mine.notes["both.md"] = NoteMeta(pinned: true)
        mine.collections = [NoteCollection(id: shared, name: "Renamed Here")]
        var theirs = LibraryMetadata()
        theirs.notes["b.md"] = NoteMeta(tags: ["theirs"])
        theirs.notes["both.md"] = NoteMeta(tags: ["lost"])
        theirs.collections = [NoteCollection(id: shared, name: "Old"), NoteCollection(name: "Other")]

        let merged = try JSONDecoder().decode(LibraryMetadata.self, from: SyncEngine.mergeMetadata(local: JSONEncoder().encode(mine), remote: JSONEncoder().encode(theirs)))
        #expect(merged.notes["a.md"]?.tags == ["mine"])
        #expect(merged.notes["b.md"]?.tags == ["theirs"])
        #expect(merged.notes["both.md"]?.pinned == true)
        #expect(merged.collections.map(\.name) == ["Renamed Here", "Other"])
    }
}

#if os(macOS)
/// Runs the real Node server from `server/` and syncs two device folders through it.
@Suite(.serialized)
struct SyncEngineServerTests {
    final class Server {
        let process = Process()
        let url: URL
        let token = "sync-test-token"

        init?() {
            guard let node = Self.nodePath() else { return nil }
            let repo = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            let data = FileManager.default.temporaryDirectory.appending(path: "server-\(UUID().uuidString)")
            let port = Int.random(in: 20_000...40_000)
            url = URL(string: "http://127.0.0.1:\(port)")!
            process.executableURL = URL(filePath: node)
            process.arguments = [repo.appending(path: "server/src/server.js").path(percentEncoded: false)]
            process.environment = ["PORT": "\(port)", "HOST": "127.0.0.1", "DATA_DIR": data.path(percentEncoded: false), "NOTES_TOKEN": token]
            process.standardOutput = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
        }

        deinit { process.terminate() }

        func waitUntilReady() async throws {
            for _ in 0..<50 {
                if let (_, response) = try? await URLSession.shared.data(from: url.appending(path: "api/health")),
                   (response as? HTTPURLResponse)?.statusCode == 200 { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw URLError(.cannotConnectToHost)
        }

        static func nodePath() -> String? {
            let fm = FileManager.default
            var candidates = ["/opt/homebrew/bin/node", "/usr/local/bin/node"]
            let mise = fm.homeDirectoryForCurrentUser.appending(path: ".local/share/mise/installs/node")
            if let versions = try? fm.contentsOfDirectory(atPath: mise.path(percentEncoded: false)) {
                candidates += versions.sorted().reversed().map { mise.appending(path: "\($0)/bin/node").path(percentEncoded: false) }
            }
            return candidates.first { fm.isExecutableFile(atPath: $0) }
        }
    }

    struct Device {
        let root = FileManager.default.temporaryDirectory.appending(path: "device-\(UUID().uuidString)", directoryHint: .isDirectory)
        var state = SyncEngine.State()
        let name: String

        init(_ name: String) throws {
            self.name = name
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func write(_ text: String, _ path: String) throws {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(.random(in: 1...1000))], ofItemAtPath: url.path(percentEncoded: false))
        }

        func read(_ path: String) -> String? {
            (try? Data(contentsOf: root.appending(path: path))).map { String(decoding: $0, as: UTF8.self) }
        }

        func files() -> [String] {
            var state = SyncEngine.State()
            return SyncEngine(root: root, server: URL(string: "http://x")!, token: "").scanLocal(cache: &state).keys.sorted()
        }

        @discardableResult
        mutating func sync(_ server: Server) async throws -> SyncEngine.Report {
            try await SyncEngine(root: root, server: server.url, token: server.token).sync(state: &state, deviceName: name)
        }
    }

    @Test func twoDevicesConverge() async throws {
        guard let server = Server() else { return }
        try await server.waitUntilReady()
        var mac = try Device("Mac")
        var phone = try Device("Phone")

        try mac.write("<title>Board</title>", "Dashboards/Board.html")
        try mac.write("# Plan", "plan.md")
        #expect(try await mac.sync(server).uploaded == 2)
        #expect(try await phone.sync(server).downloaded == 2)
        #expect(phone.read("Dashboards/Board.html") == "<title>Board</title>")

        try phone.write("# Plan v2", "plan.md")
        try FileManager.default.removeItem(at: phone.root.appending(path: "Dashboards/Board.html"))
        let phoneReport = try await phone.sync(server)
        #expect(phoneReport.uploaded == 1)
        #expect(phoneReport.deleted == 1)

        let macReport = try await mac.sync(server)
        #expect(macReport.downloaded == 1)
        #expect(macReport.deleted == 1)
        #expect(mac.read("plan.md") == "# Plan v2")
        #expect(mac.files() == ["plan.md"])

        let quiet = try await mac.sync(server)
        #expect(quiet == SyncEngine.Report())
    }

    @Test func conflictingEditsKeepBothVersions() async throws {
        guard let server = Server() else { return }
        try await server.waitUntilReady()
        var mac = try Device("Mac")
        var phone = try Device("Phone")
        try mac.write("v1", "note.txt")
        try await mac.sync(server)
        try await phone.sync(server)

        try mac.write("mac edit", "note.txt")
        try phone.write("phone edit", "note.txt")
        try await mac.sync(server)
        let report = try await phone.sync(server)
        #expect(report.conflicts == 1)
        #expect(phone.read("note.txt") == "mac edit")
        let copy = try #require(phone.files().first { $0.contains("conflict Phone") })
        #expect(phone.read(copy) == "phone edit")

        try await mac.sync(server)
        #expect(mac.files().count == 2)
    }
}
#endif
