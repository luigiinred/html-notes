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

    @Test func createdPagesUseTheThemeAndKit() throws {
        let library = try library()
        let note = try CreateNoteIntent.create(title: "Plan", text: "<p>Hi</p>", format: .html, folder: nil, in: library)
        let html = library.content(of: note)
        #expect(html.contains("<style id=\"hn-kit\">"))
        #expect(html.contains("<script id=\"hn-kit-js\">"))
        let paragraph = try #require(html.range(of: "<p>Hi</p>"))
        let main = try #require(html.range(of: "</main>"))
        #expect(paragraph.upperBound <= main.lowerBound)
    }

    @Test func templatePagesFillFromADescriptionOrStartBlank() async throws {
        let library = try library()
        let template = try #require(TemplateCatalog.shared.templates.first)
        let filled = try await LibraryActions.createFromTemplate(template, request: "anything", folder: "Plans/Week", in: library) { template, _ in
            var values = template.sample
            if case .object(var object) = values { object["title"] = .string("Filled Page"); values = .object(object) }
            return values
        }
        #expect(filled.filled)
        #expect(filled.note.title == "Filled Page")
        #expect(filled.note.folder == "Plans/Week")
        #expect(library.content(of: filled.note).contains("htmlnotes-template\" content=\"\(template.id)\""))

        struct Failed: Error {}
        let blank = try await LibraryActions.createFromTemplate(template, request: "anything", folder: nil, in: library) { _, _ in throw Failed() }
        #expect(!blank.filled)
        #expect(blank.note.title == template.title)
    }

    @Test func templatesAreFoundByIdOrTitle() throws {
        let template = try #require(TemplateCatalog.shared.templates.first)
        #expect(LibraryActions.template(named: template.id)?.id == template.id)
        #expect(LibraryActions.template(named: template.title.uppercased())?.id == template.id)
        #expect(LibraryActions.template(named: "no such template") == nil)
    }

    @Test func siriNotesDomainCreatesAPinnedPage() throws {
        let library = try library()
        let note = try NotesSchemaActions.create(name: "", text: "Buy milk and eggs\n- milk\n- eggs", files: [], folder: "Errands", pinned: true, in: library)
        #expect(note.title == "Buy milk and eggs")
        #expect(note.folder == "Errands")
        #expect(note.pinned)
        #expect(library.content(of: note).contains("<li>eggs</li>"))
    }

    @Test func appendedTextLandsInsideTheKitPage() throws {
        let page = PageBuilder.page(title: "Log", summary: "")
        let updated = AppendToNoteIntent.appending("Walked 3 miles", to: page, kind: .html)
        let paragraph = try #require(updated.range(of: "<p>Walked 3 miles</p>"))
        let main = try #require(updated.range(of: "</main>"))
        #expect(paragraph.upperBound <= main.lowerBound)
    }

    @Test func siriUpdateReplacesTheBodyButKeepsTheTitle() throws {
        let page = AppendToNoteIntent.appending("Old line", to: PageBuilder.page(title: "Log", summary: ""), kind: .html)
        let updated = NotesSchemaActions.replacingBody(of: page, with: "New line", kind: .html)
        #expect(updated.contains("<h1 class=\"hn-title\">Log</h1>"))
        #expect(updated.contains("hn-breadcrumb"))
        #expect(updated.contains("<p>New line</p>"))
        #expect(!updated.contains("Old line"))
        #expect(NotesSchemaActions.replacingBody(of: "# Log\nOld", with: "# Log\nNew", kind: .markdown) == "# Log\nNew")
    }

    @Test func openingFromSiriSelectsTheNote() throws {
        let library = try library()
        let model = AppModel(library: library)
        let note = try library.createNote(kind: .html, title: "Trip")
        model.showAgent = true
        model.show(note.path)
        #expect(model.selectedNotePath == note.path)
        #expect(model.sidebarSelection == .note(note.path))
        #expect(!model.showAgent)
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
