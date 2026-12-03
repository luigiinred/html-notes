import AppIntents
import Foundation

func cleanFolder(_ raw: String?) throws -> String {
    let path = (raw ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    guard !path.split(separator: "/").contains("..") else { throw NoteIntentError.badFolder }
    return path
}

@MainActor
func ensureFolder(_ path: String, in library: Library) throws {
    guard !path.isEmpty, !library.folders.contains(path) else { return }
    var parent = ""
    for part in path.split(separator: "/").map(String.init) {
        let next = parent.isEmpty ? part : parent + "/" + part
        if !library.folders.contains(next) { _ = try library.createFolder(named: part, in: parent) }
        parent = next
    }
    library.refreshNow()
}

struct ListNotesIntent: AppIntent {
    static let title: LocalizedStringResource = "List Notes"
    static let description = IntentDescription("Lists the notes in HTML Notes, newest first: every note, or the notes in one folder.")

    @Parameter(title: "Folder", description: "A folder path. Leave empty for every note.")
    var folder: String?

    @Parameter(title: "Include Subfolders", default: true)
    var includeSubfolders: Bool

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("List notes in \(\.$folder)") { \.$includeSubfolders } }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[NoteEntity]> & ProvidesDialog {
        let library = model.library.loadedForIntents()
        let path = try cleanFolder(folder)
        let notes = library.notes
            .filter { note in
                path.isEmpty || note.folder == path || (includeSubfolders && note.folder.hasPrefix(path + "/"))
            }
            .sorted { $0.modified > $1.modified }
        return .result(value: notes.map(library.entity(for:)), dialog: "\(notes.count) notes.")
    }
}

struct ListFoldersIntent: AppIntent {
    static let title: LocalizedStringResource = "List Folders"
    static let description = IntentDescription("Lists every folder in HTML Notes as a path, like Trips/Japan.")

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        let folders = model.library.loadedForIntents().folders.sorted()
        return .result(value: folders, dialog: folders.isEmpty ? "No folders yet." : "\(folders.count) folders.")
    }
}

struct CreateFolderIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Folder"
    static let description = IntentDescription("Creates a folder in HTML Notes. A path like Work/Reports creates each missing level.")

    @Parameter(title: "Folder", requestValueDialog: "What should the folder be called?")
    var path: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Create folder \(\.$path)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let library = model.library.loadedForIntents()
        let folder = try cleanFolder(path)
        guard !folder.isEmpty else { throw NoteIntentError.badFolder }
        try ensureFolder(folder, in: library)
        return .result(value: folder, dialog: "Created the folder “\(folder)”.")
    }
}

struct MoveNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Move Note"
    static let description = IntentDescription("Moves a note into a folder in HTML Notes, creating the folder if needed. Leave Folder empty to move it to the top level.")

    @Parameter(title: "Note")
    var note: NoteEntity

    @Parameter(title: "Folder", requestValueDialog: "Which folder?")
    var folder: String?

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Move \(\.$note) to \(\.$folder)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<NoteEntity> & ProvidesDialog {
        let library = model.library.loadedForIntents()
        let moved = try Self.move(note.id, to: folder, in: library)
        if model.selectedNotePath == note.id { model.selectedNotePath = moved.path }
        return .result(value: library.entity(for: moved), dialog: "Moved “\(moved.title)” to \(moved.folder.isEmpty ? "the top level" : moved.folder).")
    }

    @MainActor
    static func move(_ path: String, to folder: String?, in library: Library) throws -> Note {
        guard library.note(at: path) != nil else { throw NoteIntentError.missing }
        let target = try cleanFolder(folder)
        try ensureFolder(target, in: library)
        return try library.move(path, toFolder: target)
    }
}

struct RenameNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Rename Note"
    static let description = IntentDescription("Renames a note in HTML Notes, changing its title and file name.")

    @Parameter(title: "Note")
    var note: NoteEntity

    @Parameter(title: "New Title", requestValueDialog: "What should it be called?")
    var title: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Rename \(\.$note) to \(\.$title)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<NoteEntity> & ProvidesDialog {
        let library = model.library.loadedForIntents()
        guard library.note(at: note.id) != nil else { throw NoteIntentError.missing }
        let renamed = try library.rename(note.id, to: title)
        if model.selectedNotePath == note.id { model.selectedNotePath = renamed.path }
        return .result(value: library.entity(for: renamed), dialog: "Renamed to “\(renamed.title)”.")
    }
}

struct UpdateNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Replace Note Contents"
    static let description = IntentDescription("Replaces a note's whole source in HTML Notes: a full HTML document for HTML pages, or Markdown text. The old version stays in History.")

    @Parameter(title: "Note")
    var note: NoteEntity

    @Parameter(title: "Contents", inputOptions: .init(multiline: true))
    var contents: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Replace the contents of \(\.$note) with \(\.$contents)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let library = model.library.loadedForIntents()
        guard let current = library.note(at: note.id) else { throw NoteIntentError.missing }
        let text = current.kind == .html ? CreateNoteIntent.page(title: current.title, body: contents) : contents
        try library.save(text, to: current.path, source: .agent)
        return .result(dialog: "Updated “\(current.title)”.")
    }
}

struct CreateSubpageIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Subpage"
    static let description = IntentDescription("Creates an HTML subpage under a page in HTML Notes. Text can be a full HTML document or a body fragment.")

    @Parameter(title: "Parent Page")
    var parent: NoteEntity

    @Parameter(title: "Title", requestValueDialog: "What should the subpage be called?")
    var title: String

    @Parameter(title: "Text", inputOptions: .init(multiline: true))
    var text: String?

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Create subpage \(\.$title) under \(\.$parent)") { \.$text } }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<NoteEntity> & ProvidesDialog {
        let library = model.library.loadedForIntents()
        guard library.note(at: parent.id) != nil else { throw NoteIntentError.missing }
        let folder = Library.subpageFolder(of: parent.id)
        try ensureFolder(folder, in: library)
        let body = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let page = try library.createNote(kind: .html, title: title, in: folder, content: CreateNoteIntent.page(title: title, body: body))
        return .result(value: library.entity(for: page), dialog: "Created “\(page.title)” under “\(parent.title)”.")
    }
}

struct PinNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Pin Note"
    static let description = IntentDescription("Pins or unpins a note in HTML Notes.")

    @Parameter(title: "Note")
    var note: NoteEntity

    @Parameter(title: "Pinned", default: true)
    var pinned: Bool

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Set \(\.$note) pinned to \(\.$pinned)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let library = model.library.loadedForIntents()
        guard let current = library.note(at: note.id) else { throw NoteIntentError.missing }
        if current.pinned != pinned { library.togglePinned(current.path) }
        return .result(dialog: pinned ? "Pinned “\(current.title)”." : "Unpinned “\(current.title)”.")
    }
}

struct DeleteNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Delete Note"
    static let description = IntentDescription("Deletes a note from HTML Notes after asking to confirm.")

    @Parameter(title: "Note")
    var note: NoteEntity

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Delete \(\.$note)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let library = model.library.loadedForIntents()
        guard let current = library.note(at: note.id) else { throw NoteIntentError.missing }
        try await requestConfirmation(result: .result(dialog: "Delete “\(current.title)”?"))
        try library.delete(current.path)
        if model.selectedNotePath == current.path { model.selectedNotePath = nil }
        return .result(dialog: "Deleted “\(current.title)”.")
    }
}

struct RenameFolderIntent: AppIntent {
    static let title: LocalizedStringResource = "Rename Folder"
    static let description = IntentDescription("Renames a folder in HTML Notes. Notes inside move with it.")

    @Parameter(title: "Folder")
    var folder: String

    @Parameter(title: "New Name", requestValueDialog: "What should it be called?")
    var name: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Rename folder \(\.$folder) to \(\.$name)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let library = model.library.loadedForIntents()
        let path = try cleanFolder(folder)
        guard library.folders.contains(path) else { throw NoteIntentError.badFolder }
        let renamed = try library.renameFolder(path, to: name)
        return .result(value: renamed, dialog: "Renamed the folder to “\(renamed)”.")
    }
}

struct DeleteFolderIntent: AppIntent {
    static let title: LocalizedStringResource = "Delete Folder"
    static let description = IntentDescription("Deletes a folder and every note in it from HTML Notes after asking to confirm.")

    @Parameter(title: "Folder")
    var folder: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Delete folder \(\.$folder)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let library = model.library.loadedForIntents()
        let path = try cleanFolder(folder)
        guard !path.isEmpty, library.folders.contains(path) else { throw NoteIntentError.badFolder }
        let count = library.notes.filter { $0.folder == path || $0.folder.hasPrefix(path + "/") }.count
        try await requestConfirmation(result: .result(dialog: "Delete “\(path)” and its \(count) notes?"))
        try library.deleteFolder(path)
        return .result(dialog: "Deleted the folder “\(path)”.")
    }
}
