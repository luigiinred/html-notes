import AppIntents
import Foundation

/// Siri's Notes domain: "make a note in Leaf Notes" goes to these, not to the app's own actions.
@available(iOS 27, macOS 27, *)
@AppEntity(schema: .notes.folder)
struct SchemaFolder {
    static let defaultQuery = SchemaFolderQuery()
    /// The folder's library path; empty is the top level.
    let id: String
    var name: String
    var account: SchemaAccount?
    var parentFolder: SchemaFolder?

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(path: String) {
        id = path
        name = path.isEmpty ? "Leaf Notes" : String(path.split(separator: "/").last ?? "")
        account = SchemaAccount()
        let parent = (path as NSString).deletingLastPathComponent
        parentFolder = path.isEmpty ? nil : SchemaFolder(path: parent)
    }
}

@available(iOS 27, macOS 27, *)
@AppEntity(schema: .notes.account)
struct SchemaAccount {
    static let defaultQuery = SchemaAccountQuery()
    let id: String
    var name: String

    init() {
        id = "library"
        name = "Leaf Notes"
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

@available(iOS 27, macOS 27, *)
struct SchemaAccountQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SchemaAccount] { identifiers.contains("library") ? [SchemaAccount()] : [] }
    func suggestedEntities() async throws -> [SchemaAccount] { [SchemaAccount()] }
}

@available(iOS 27, macOS 27, *)
struct SchemaFolderQuery: EntityStringQuery {
    @Dependency private var model: AppModel

    @MainActor
    func entities(for identifiers: [String]) async throws -> [SchemaFolder] {
        let folders = Set(model.library.loadedForIntents().folders)
        return identifiers.filter { $0.isEmpty || folders.contains($0) }.map(SchemaFolder.init(path:))
    }

    @MainActor
    func entities(matching string: String) async throws -> [SchemaFolder] {
        model.library.loadedForIntents().folders.filter { $0.localizedCaseInsensitiveContains(string) }.map(SchemaFolder.init(path:))
    }

    @MainActor
    func suggestedEntities() async throws -> [SchemaFolder] {
        model.library.loadedForIntents().folders.map(SchemaFolder.init(path:))
    }
}

@available(iOS 27, macOS 27, *)
@AppEntity(schema: .notes.note)
struct SchemaNote {
    static let defaultQuery = SchemaNoteQuery()
    /// The note's library path.
    let id: String
    var name: String
    var content: AttributedString?
    var attachments: [IntentFile]
    var folder: SchemaFolder?
    var isPinned: Bool
    var creationDate: Date?
    var modificationDate: Date?

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    @MainActor
    init(_ note: Note, in library: Library) {
        id = note.path
        name = note.title
        content = AttributedString(library.entity(for: note).text)
        attachments = []
        folder = SchemaFolder(path: note.folder)
        isPinned = note.pinned
        creationDate = note.created
        modificationDate = note.modified
    }
}

@available(iOS 27, macOS 27, *)
struct SchemaNoteQuery: EntityStringQuery {
    @Dependency private var model: AppModel

    @MainActor
    func entities(for identifiers: [String]) async throws -> [SchemaNote] {
        let library = model.library.loadedForIntents()
        return identifiers.compactMap { library.note(at: $0) }.map { SchemaNote($0, in: library) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [SchemaNote] {
        let library = model.library.loadedForIntents()
        return NoteSearch.search(string, in: library.notes).prefix(20).map { SchemaNote($0, in: library) }
    }

    @MainActor
    func suggestedEntities() async throws -> [SchemaNote] {
        let library = model.library.loadedForIntents()
        return library.notes.sorted { $0.modified > $1.modified }.prefix(20).map { SchemaNote($0, in: library) }
    }
}

@available(iOS 27, macOS 27, *)
@AppIntent(schema: .notes.createNote)
struct CreateNoteSchemaIntent {
    var name: String
    var content: AttributedString?
    var attachments: [IntentFile]
    var folder: SchemaFolder?
    var isPinned: Bool

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some ReturnsValue<SchemaNote> {
        let library = model.library.loadedForIntents()
        let text = content.map { String($0.characters) } ?? ""
        let note = try NotesSchemaActions.create(name: name, text: text, files: attachments, folder: folder?.id, pinned: isPinned, in: library)
        return .result(value: SchemaNote(note, in: library))
    }
}

@available(iOS 27, macOS 27, *)
@AppIntent(schema: .notes.appendText)
struct AppendTextSchemaIntent {
    var target: SchemaNote
    var content: AttributedString

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some ReturnsValue<SchemaNote> {
        let library = model.library.loadedForIntents()
        guard let note = library.note(at: target.id) else { throw NoteIntentError.missing }
        try library.save(AppendToNoteIntent.appending(String(content.characters), to: library.content(of: note), kind: note.kind), to: note.path)
        return .result(value: SchemaNote(library.note(at: note.path) ?? note, in: library))
    }
}

@available(iOS 27, macOS 27, *)
@AppIntent(schema: .notes.updateNote)
struct UpdateNoteSchemaIntent {
    var target: SchemaNote
    var name: String?
    var content: AttributedString?
    var attachments: [IntentFile]?
    var folder: SchemaFolder?
    var isPinned: Bool?

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some ReturnsValue<SchemaNote> {
        let library = model.library.loadedForIntents()
        guard var note = library.note(at: target.id) else { throw NoteIntentError.missing }
        if let content {
            try library.save(NotesSchemaActions.replacingBody(of: library.content(of: note), with: String(content.characters), kind: note.kind), to: note.path)
        }
        if let attachments, !attachments.isEmpty { note = try NotesSchemaActions.attach(attachments, to: note, in: library) }
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name != note.title {
            note = try LibraryActions.rename(note.path, to: name, in: library)
        }
        if let folder, folder.id != note.folder { note = try LibraryActions.move(note.path, to: folder.id, in: library) }
        if let isPinned, isPinned != note.pinned { note = try LibraryActions.setPinned(note.path, isPinned, in: library) }
        return .result(value: SchemaNote(library.note(at: note.path) ?? note, in: library))
    }
}

@available(iOS 27, macOS 27, *)
struct OpenSchemaNoteIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Note"

    @Parameter(title: "Note")
    var target: SchemaNote

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        model.show(target.id)
        return .result()
    }
}

@MainActor
enum NotesSchemaActions {
    static func create(name: String?, text: String, files: [IntentFile], folder: String?, pinned: Bool, in library: Library) throws -> Note {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let given = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = given.isEmpty ? Self.title(from: body) : given
        var note = try LibraryActions.createPage(title: title, body: body.isEmpty ? "" : PageBuilder.blocks(body), folder: folder, in: library)
        if !files.isEmpty { note = try attach(files, to: note, in: library) }
        if pinned { note = try LibraryActions.setPinned(note.path, true, in: library) }
        return library.note(at: note.path) ?? note
    }

    /// New text from Siri replaces the page's body below its title, keeping the theme, kit and breadcrumb.
    static func replacingBody(of source: String, with text: String, kind: NoteKind) -> String {
        guard kind == .html else { return text }
        let blocks = "\n" + PageBuilder.blocks(text) + "\n"
        let page = source.lowercased().contains("</main>") ? source : PageBuilder.page(title: title(from: text), summary: "")
        guard let open = page.range(of: "<main\\b[^>]*>", options: [.regularExpression, .caseInsensitive]),
              let close = page.range(of: "</main>", options: .caseInsensitive, range: open.upperBound..<page.endIndex) else { return page }
        let start = page.range(of: "</header>", options: .caseInsensitive, range: open.upperBound..<close.lowerBound)?.upperBound ?? open.upperBound
        return page.replacingCharacters(in: start..<close.lowerBound, with: blocks)
    }

    static func attach(_ files: [IntentFile], to note: Note, in library: Library) throws -> Note {
        var html = library.content(of: note)
        for file in files {
            let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            let source = temp.appending(path: file.filename.isEmpty ? "Attachment" : file.filename)
            try file.data.write(to: source)
            let path = try library.addAttachment(from: source, for: note)
            html = Embed.insert(Embed.html(path: path, name: file.filename, size: file.data.count), into: html, at: nil)
            try? FileManager.default.removeItem(at: temp)
        }
        try library.save(html, to: note.path)
        return library.note(at: note.path) ?? note
    }

    static func title(from text: String) -> String {
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let words = first.split(separator: " ").prefix(8).joined(separator: " ")
        return words.isEmpty ? "New Note" : words
    }
}
