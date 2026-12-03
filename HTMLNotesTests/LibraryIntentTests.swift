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
        let moved = try MoveNoteIntent.move(note.path, to: "Travel/2027", in: library)
        #expect(moved.folder == "Travel/2027")
        #expect(library.folders.contains("Travel/2027"))
    }

    @Test func foldersOutsideTheLibraryAreRejected() {
        #expect(throws: NoteIntentError.self) { try cleanFolder("../Secrets") }
    }
}
