import Foundation
import Testing
@testable import HTML_Notes

@MainActor
struct LibraryTests {
    let root: URL
    let library: Library

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "HTMLNotesTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        library = Library(root: root)
    }

    private func write(_ text: String, to path: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    @Test func scanFindsNotesAndFoldersAndSkipsTheRest() throws {
        try write("<title>Board</title>", to: "Work/board.html")
        try write("# Plan", to: "plan.md")
        try write("hello #inbox", to: "Home/Errands/todo.txt")
        try write("ignored", to: "image.png")
        try write("{}", to: ".htmlnotes/library.json")
        library.refreshNow()

        #expect(Set(library.files.keys) == ["Work/board.html", "plan.md", "Home/Errands/todo.txt"])
        #expect(library.folders == ["Home", "Home/Errands", "Work"])
        #expect(library.note(at: "Work/board.html")?.title == "Board")
        #expect(library.note(at: "plan.md")?.title == "Plan")
        #expect(library.note(at: "Home/Errands/todo.txt")?.tags == ["inbox"])
        #expect(library.notes(in: .folder("Home")).count == 1)
    }

    @Test func createSaveAndRename() throws {
        let note = try library.createNote(kind: .html, title: "Draft", in: "Dashboards")
        #expect(note.path == "Dashboards/Draft.html")
        #expect(note.title == "Draft")

        let second = try library.createNote(kind: .html, title: "Draft", in: "Dashboards")
        #expect(second.path == "Dashboards/Draft 2.html")

        try library.save("<title>Draft</title><p>Sales numbers</p>", to: note.path)
        #expect(library.note(at: note.path)?.file.searchText.contains("sales numbers") == true)

        let renamed = try library.rename(note.path, to: "Sales Board")
        #expect(renamed.path == "Dashboards/Sales Board.html")
        #expect(renamed.title == "Sales Board")
        #expect(library.content(of: renamed).contains("<title>Sales Board</title>"))
        #expect(library.files[note.path] == nil)
    }

    @Test func metadataPersistsAndFollowsMoves() throws {
        let note = try library.createNote(kind: .markdown, title: "Ideas")
        library.setTags(["Later", "#ideas"], for: note.path)
        library.togglePinned(note.path)
        let collection = library.createCollection(named: "Agents")
        library.add(note.path, to: collection.id)

        let moved = try library.move(note.path, toFolder: "Archive")
        #expect(moved.path == "Archive/Ideas.md")

        let reopened = Library(root: root)
        reopened.refreshNow()
        let restored = try #require(reopened.note(at: "Archive/Ideas.md"))
        #expect(restored.tags == ["later", "ideas"])
        #expect(restored.pinned)
        #expect(reopened.notes(in: .collection(collection.id)).map(\.path) == ["Archive/Ideas.md"])
        #expect(reopened.metadata.collections.map(\.name) == ["Agents"])
    }

    @Test func fileTagsAreNotDuplicatedIntoMetadata() throws {
        try write("<meta name=\"tags\" content=\"ops\">", to: "a.html")
        library.refreshNow()
        library.setTags(["ops", "extra"], for: "a.html")
        #expect(library.metadata.notes["a.html"]?.tags == ["extra"])
        #expect(library.note(at: "a.html")?.tags == ["ops", "extra"])
    }

    @Test func folderRenameRemapsMetadata() throws {
        let note = try library.createNote(kind: .markdown, title: "Log", in: "Old")
        library.togglePinned(note.path)
        let newPath = try library.renameFolder("Old", to: "New")
        #expect(newPath == "New")
        #expect(library.note(at: "New/Log.md")?.pinned == true)
        #expect(library.folders == ["New"])
    }

    @Test func deleteRemovesFileAndMetadata() throws {
        let note = try library.createNote(kind: .markdown, title: "Temp")
        library.togglePinned(note.path)
        try library.delete(note.path)
        #expect(library.notes.isEmpty)
        #expect(library.metadata.notes[note.path] == nil)
        #expect(!FileManager.default.fileExists(atPath: note.url.path(percentEncoded: false)))
    }

    @Test func refreshPicksUpExternalEdits() async throws {
        try write("# One", to: "x.md")
        await library.refresh()
        #expect(library.note(at: "x.md")?.title == "One")
        try await Task.sleep(for: .milliseconds(1100))
        try write("# Two, longer", to: "x.md")
        await library.refresh()
        #expect(library.note(at: "x.md")?.title == "Two, longer")
    }

    @Test func retitleMarkdownOnlyWhenHeadingMatches() {
        #expect(Library.retitled("# Old\nbody", kind: .markdown, from: "Old", to: "New") == "# New\nbody")
        #expect(Library.retitled("# Other\nbody", kind: .markdown, from: "Old", to: "New") == "# Other\nbody")
    }

    @Test func appleNotesListParsing() {
        #if os(macOS)
        let output = "id1\u{1F}Groceries\u{1F}Notes\u{1F}2026-12-01T09:30:00\u{1E}id2\u{1F}Plan\u{1F}Work\u{1F}bad\u{1E}"
        let notes = AppleNotesBridge.parse(output)
        #expect(notes.map(\.name) == ["Groceries", "Plan"])
        #expect(notes[0].modified != nil)
        #expect(notes[1].modified == nil)
        #endif
    }
}
