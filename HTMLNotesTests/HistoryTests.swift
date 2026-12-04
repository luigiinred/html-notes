import CryptoKit
import Foundation
import Testing
@testable import HTML_Notes

@MainActor
struct HistoryTests {
    private func temporaryLibrary() throws -> (Library, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = Library(root: root, historyBase: root.appending(path: ".test-history", directoryHint: .isDirectory))
        return (library, root)
    }

    @Test func nearbyEditsFoldTogetherAndSourcesSplit() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "vh-\(UUID().uuidString)")
        let history = VersionHistory(libraryRoot: URL(filePath: "/tmp/lib"), base: base)
        let start = Date(timeIntervalSince1970: 1_000_000)
        history.record("one", path: "a.md", source: .original, now: start)
        history.record("one two", path: "a.md", source: .you, now: start + 10)
        history.record("one two three", path: "a.md", source: .you, now: start + 60)
        #expect(history.versions(for: "a.md").count == 2)
        #expect(history.record("one two three", path: "a.md", source: .agent, now: start + 70) == false)
        history.record("agent rewrite", path: "a.md", source: .agent, now: start + 80)
        history.record("later", path: "a.md", source: .you, now: start + 90 + VersionHistory.mergeWindow)
        let versions = history.versions(for: "a.md")
        #expect(versions.map(\.source) == [.you, .agent, .you, .original])
        #expect(history.text(of: versions[2], path: "a.md") == "one two three")
    }

    @Test func agentBurstsBatchButNotForever() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "vh-\(UUID().uuidString)")
        let history = VersionHistory(libraryRoot: URL(filePath: "/tmp/lib"), base: base)
        let start = Date(timeIntervalSince1970: 2_000_000)
        for step in 0..<10 {
            history.record("draft \(step)", path: "p.html", source: .agent, now: start + Double(step) * 20)
        }
        #expect(history.versions(for: "p.html").count == 1)
        var time = start + 200
        while time < start + VersionHistory.batchLimit + 300 {
            history.record("long \(time)", path: "p.html", source: .agent, now: time)
            time += 4 * 60
        }
        #expect(history.versions(for: "p.html").count == 2)
    }

    @Test func saveKeepsBaselineAndRestoreWorks() throws {
        let (library, root) = try temporaryLibrary()
        try Data("# Plan\nfirst".utf8).write(to: root.appending(path: "Plan.md"))
        library.refreshNow()
        try library.save("# Plan\nsecond", to: "Plan.md")
        let versions = library.history.versions(for: "Plan.md")
        #expect(versions.map(\.source) == [.you, .original])
        try library.restore(versions[1], of: "Plan.md")
        #expect(Library.readText(root.appending(path: "Plan.md")) == "# Plan\nfirst")
        #expect(library.history.versions(for: "Plan.md").first?.source == .restore)

        let moved = try library.rename("Plan.md", to: "Trip")
        #expect(library.history.versions(for: moved.path).count == 3)
    }

    @Test func olderFolderHistoryMovesIntoTheDatabase() throws {
        func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() }
        let base = FileManager.default.temporaryDirectory.appending(path: "legacy-\(UUID().uuidString)", directoryHint: .isDirectory)
        let root = URL(filePath: "/tmp/legacy-lib")
        let folder = base.appending(path: hash(root.standardizedFileURL.path)).appending(path: hash("Plan.md"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = NoteVersion(id: UUID(), date: Date(timeIntervalSince1970: 1_000), source: .original, size: 5)
        try JSONEncoder().encode([old]).write(to: folder.appending(path: "index.json"))
        try Data("first".utf8).write(to: folder.appending(path: old.id.uuidString + ".txt"))

        let history = VersionHistory(libraryRoot: root, base: base)
        #expect(history.versions(for: "Plan.md").map(\.id) == [old.id])
        #expect(history.text(of: old, path: "Plan.md") == "first")
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        history.record("second", path: "Plan.md", source: .agent, now: Date(timeIntervalSince1970: 2_000))
        #expect(history.versions(for: "Plan.md").map(\.source) == [.agent, .original])
    }
}
