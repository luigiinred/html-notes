import Foundation
import Testing
@testable import HTML_Notes

@MainActor
struct LibraryIntentTests {
    private func library() throws -> Library {
        let root = FileManager.default.temporaryDirectory.appending(path: "intents-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = Library(root: root)
        library.refreshNow()
        return library
    }

    @Test func createNoteMakesAnHTMLPageInANewFolder() throws {
        let library = try library()
        let note = try CreateNoteIntent.create(title: "Today View", text: "<p>Walk the dog</p>", format: .html, folder: "Daily/December", in: library)
        #expect(note.kind == .html)
        #expect(note.folder == "Daily/December")
        #expect(library.content(of: note).contains("Walk the dog"))
    }

    @Test func moveNoteCreatesTheTargetFolder() throws {
        let library = try library()
        let note = try library.createNote(kind: .html, title: "Trip")
        let moved = try LibraryActions.move(note.path, to: "Travel/2027", in: library)
        #expect(moved.folder == "Travel/2027")
        #expect(library.folders.contains("Travel/2027"))
    }

    @Test func everySiriActionHasAMatchingAgentTool() throws {
        let metadata = try #require(Bundle.main.url(forResource: "extract", withExtension: "actionsdata", subdirectory: "Metadata.appintents"))
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: metadata)) as? [String: Any])
        let intents = Set((json["actions"] as? [String: Any] ?? [:]).keys)
        #expect(intents == Set(LibraryActions.parity.keys), "Add new Siri actions to LibraryActions.parity")
        let tools = Set(NoteTools.specs.map(\.name))
        for case let (intent, tool?) in LibraryActions.parity {
            #expect(tools.contains(tool), "\(intent) has no agent tool named \(tool)")
        }
    }

    @Test func agentToolsMoveAndRenameLikeSiri() throws {
        let library = try library()
        let note = try library.createNote(kind: .html, title: "Trip")
        _ = try NoteTools.run("move_note", input: ["path": note.path, "folder": "Travel"], library: library)
        let moved = try #require(library.notes.first { $0.title == "Trip" })
        #expect(moved.folder == "Travel")
        _ = try NoteTools.run("rename_note", input: ["path": moved.path, "title": "Japan Trip"], library: library)
        #expect(library.notes.contains { $0.path == "Travel/Japan Trip.html" })
    }

    @Test func foldersOutsideTheLibraryAreRejected() {
        #expect(throws: NoteIntentError.self) { try LibraryActions.cleanFolder("../Secrets") }
    }
}
