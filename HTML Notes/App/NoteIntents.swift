import AppIntents
import CoreSpotlight
import CoreTransferable
import Foundation

/// A note as Siri, Shortcuts, Spotlight and Apple Intelligence see it.
struct NoteEntity: AppEntity, IndexedEntity, Identifiable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Note", numericFormat: "\(placeholder: .int) notes")
    static let defaultQuery = NoteQuery()

    /// The note's library path.
    let id: String
    let title: String
    let folder: String
    let kind: NoteKind
    let tags: [String]
    let modified: Date
    let text: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(folder.isEmpty ? kind.title : folder)",
            image: .init(systemName: kind.symbol)
        )
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = CSSearchableItemAttributeSet(contentType: kind == .html ? .html : .plainText)
        attributes.title = title
        attributes.displayName = title
        attributes.contentDescription = String(text.prefix(300))
        attributes.textContent = text
        attributes.keywords = tags
        attributes.contentModificationDate = modified
        return attributes
    }
}

extension NoteEntity: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.text)
    }
}

@MainActor
extension Library {
    func entity(for note: Note) -> NoteEntity {
        NoteEntity(id: note.path, title: note.title, folder: note.folder, kind: note.kind, tags: note.tags, modified: note.modified, text: readableText(of: note))
    }

    /// What Siri reads aloud: Markdown as written, HTML without its markup.
    func readableText(of note: Note) -> String {
        let source = content(of: note)
        switch note.kind {
        case .markdown: return NoteParser.frontmatter(source).body.trimmingCharacters(in: .whitespacesAndNewlines)
        case .html: return NoteParser.htmlPlainText(source)
        }
    }

    func loadedForIntents() -> Library {
        if notes.isEmpty { refreshNow() }
        return self
    }
}

struct NoteQuery: EntityStringQuery {
    @Dependency private var model: AppModel

    @MainActor
    func entities(for identifiers: [String]) async throws -> [NoteEntity] {
        let library = model.library.loadedForIntents()
        return identifiers.compactMap(library.note(at:)).map(library.entity(for:))
    }

    @MainActor
    func entities(matching string: String) async throws -> [NoteEntity] {
        let library = model.library.loadedForIntents()
        return NoteSearch.search(string, in: library.notes).prefix(20).map(library.entity(for:))
    }

    @MainActor
    func suggestedEntities() async throws -> [NoteEntity] {
        let library = model.library.loadedForIntents()
        return library.notes.sorted { $0.modified > $1.modified }.prefix(20).map(library.entity(for:))
    }
}

struct SearchNotesIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Notes"
    static let description = IntentDescription("Finds notes by title, tag, folder or text.")

    @Parameter(title: "Search For", requestValueDialog: "What should I look for?")
    var query: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Search notes for \(\.$query)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[NoteEntity]> & ProvidesDialog {
        let library = model.library.loadedForIntents()
        let notes = NoteSearch.search(query, in: library.notes).prefix(10).map(library.entity(for:))
        let dialog: IntentDialog = notes.isEmpty
            ? "No notes match “\(query)”."
            : "\(notes.count == 1 ? "One note" : "\(notes.count) notes") match: \(notes.map(\.title).formatted(.list(type: .and)))."
        return .result(value: Array(notes), dialog: dialog)
    }
}

struct ReadNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Note Contents"
    static let description = IntentDescription("Returns a note's text, so Siri can read or summarize it.")

    @Parameter(title: "Note")
    var note: NoteEntity

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Get the contents of \(\.$note)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let library = model.library.loadedForIntents()
        guard let current = library.note(at: note.id) else { throw NoteIntentError.missing }
        let text = library.readableText(of: current)
        let spoken = text.count > 600 ? String(text.prefix(600)) + "…" : text
        return .result(value: text, dialog: "\(spoken.isEmpty ? "“\(current.title)” is empty." : spoken)")
    }
}

enum NoteFormat: String, AppEnum {
    case markdown, html

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Note Format"
    static let caseDisplayRepresentations: [NoteFormat: DisplayRepresentation] = [
        .markdown: "Markdown",
        .html: "HTML page",
    ]
}

struct CreateNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Note"
    static let description = IntentDescription("Creates a note in Leaf Notes: Markdown text, or an HTML page such as a dashboard, plan or today view. For HTML, Text can be a full HTML document or a fragment for the page body.")

    @Parameter(title: "Title", requestValueDialog: "What should the note be called?")
    var title: String

    @Parameter(title: "Text", inputOptions: .init(multiline: true))
    var text: String?

    @Parameter(title: "Format", default: .html)
    var format: NoteFormat

    @Parameter(title: "Folder", description: "A folder path in the library. Leave empty for the top level.")
    var folder: String?

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Create \(\.$format) note called \(\.$title)") {
            \.$text
            \.$folder
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<NoteEntity> & ProvidesDialog {
        let library = model.library.loadedForIntents()
        let note = try Self.create(title: title, text: text, format: format, folder: folder, in: library)
        return .result(value: library.entity(for: note), dialog: "Created “\(note.title)” in Leaf Notes.")
    }

    @MainActor
    static func create(title: String, text: String?, format: NoteFormat, folder: String?, in library: Library) throws -> Note {
        let body = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch format {
        case .markdown:
            let folderPath = try LibraryActions.cleanFolder(folder)
            try LibraryActions.ensureFolder(folderPath, in: library)
            return try library.createNote(kind: .markdown, title: title, in: folderPath, content: "# \(title)\n\n" + (body.isEmpty ? "" : body + "\n"))
        case .html:
            return try LibraryActions.createPage(title: title, body: body, folder: folder, in: library)
        }
    }

    static func page(title: String, body: String) -> String {
        let lowered = body.lowercased()
        if lowered.contains("<html") || lowered.contains("<body") { return body }
        let blank = PageBuilder.page(title: title, summary: "")
        return body.isEmpty ? blank : TemplateCatalog.insert(body + "\n", beforeClosing: "main", in: blank)
    }
}

struct AppendToNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Note"
    static let description = IntentDescription("Adds text to the end of a note.")

    @Parameter(title: "Note")
    var note: NoteEntity

    @Parameter(title: "Text", inputOptions: .init(multiline: true), requestValueDialog: "What should I add?")
    var text: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$text) to \(\.$note)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let library = model.library.loadedForIntents()
        guard let current = library.note(at: note.id) else { throw NoteIntentError.missing }
        try library.save(Self.appending(text, to: library.content(of: current), kind: current.kind), to: current.path)
        return .result(dialog: "Added to “\(current.title)”.")
    }

    static func appending(_ text: String, to source: String, kind: NoteKind) -> String {
        let addition = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .markdown:
            let trimmed = source.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            return trimmed + "\n\n" + addition + "\n"
        case .html:
            let escaped = addition
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\n", with: "<br>")
            let paragraph = "<p>\(escaped)</p>\n"
            guard let end = source.range(of: "</main>", options: [.caseInsensitive, .backwards])
                ?? source.range(of: "</body>", options: [.caseInsensitive, .backwards]) else { return source + "\n" + paragraph }
            return source.replacingCharacters(in: end.lowerBound..<end.lowerBound, with: paragraph)
        }
    }
}

struct OpenNoteIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Note"

    @Parameter(title: "Note")
    var target: NoteEntity

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        model.show(target.id)
        return .result()
    }
}

enum NoteIntentError: Error, CustomLocalizedStringResourceConvertible {
    case missing, badFolder, badStatus

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .missing: "That note isn't in the library anymore."
        case .badFolder: "Use a folder inside the library."
        case .badStatus: "Use active, paused or done."
        }
    }
}

struct HTMLNotesShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SearchNotesIntent(),
            phrases: ["Search \(.applicationName)", "Search my notes in \(.applicationName)", "Find a note in \(.applicationName)"],
            shortTitle: "Search Notes",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: ReadNoteIntent(),
            phrases: ["Read \(\.$note) in \(.applicationName)", "What's in \(\.$note) in \(.applicationName)", "Read a note in \(.applicationName)"],
            shortTitle: "Read Note",
            systemImageName: "text.page"
        )
        AppShortcut(
            intent: CreateNoteIntent(),
            phrases: ["New \(.applicationName) note", "Create a note in \(.applicationName)", "Make a note in \(.applicationName)", "Make a \(\.$format) note in \(.applicationName)", "Create a page in \(.applicationName)"],
            shortTitle: "New Note",
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: CreateFromTemplateIntent(),
            phrases: ["Make a \(\.$template) in \(.applicationName)", "Create a \(\.$template) page in \(.applicationName)", "Create from a template in \(.applicationName)"],
            shortTitle: "New from Template",
            systemImageName: "square.on.square"
        )
        AppShortcut(
            intent: AppendToNoteIntent(),
            phrases: ["Add to \(\.$note) in \(.applicationName)", "Add to a note in \(.applicationName)"],
            shortTitle: "Add to Note",
            systemImageName: "text.append"
        )
        AppShortcut(
            intent: OpenNoteIntent(),
            phrases: ["Open \(\.$target) in \(.applicationName)", "Open a note in \(.applicationName)"],
            shortTitle: "Open Note",
            systemImageName: "doc.text"
        )
    }
}

/// Keeps Spotlight's copy of the library current, so Siri and Apple Intelligence can find notes.
@MainActor
final class NoteIndexer {
    private var indexed: [String: Date] = [:]

    func update(from library: Library) async {
        let notes = library.notes
        let current = Dictionary(notes.map { ($0.path, $0.modified) }, uniquingKeysWith: { a, _ in a })
        guard current != indexed else { return }
        let changed = notes.filter { indexed[$0.path] != $0.modified }
        let removed = indexed.keys.filter { current[$0] == nil }
        indexed = current
        let index = CSSearchableIndex.default()
        if !removed.isEmpty { try? await index.deleteAppEntities(identifiedBy: Array(removed), ofType: NoteEntity.self) }
        if !changed.isEmpty { try? await index.indexAppEntities(changed.map(library.entity(for:))) }
        HTMLNotesShortcuts.updateAppShortcutParameters()
    }
}
