import AppIntents
import Foundation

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
        let path = try LibraryActions.cleanFolder(folder)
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
        let folder = try LibraryActions.createFolder(path, in: model.library.loadedForIntents())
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
        let moved = try LibraryActions.move(note.id, to: folder, in: library)
        if model.selectedNotePath == note.id { model.selectedNotePath = moved.path }
        return .result(value: library.entity(for: moved), dialog: "Moved “\(moved.title)” to \(moved.folder.isEmpty ? "the top level" : moved.folder).")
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
        let renamed = try LibraryActions.rename(note.id, to: title, in: library)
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
        let page = try LibraryActions.createSubpage(of: parent.id, title: title, text: (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), in: library)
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
        let current = try LibraryActions.setPinned(note.id, pinned, in: library)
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
        let renamed = try LibraryActions.renameFolder(folder, to: name, in: library)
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
        let path = try LibraryActions.cleanFolder(folder)
        guard !path.isEmpty, library.folders.contains(path) else { throw NoteIntentError.badFolder }
        let count = library.notes.filter { $0.folder == path || $0.folder.hasPrefix(path + "/") }.count
        try await requestConfirmation(result: .result(dialog: "Delete “\(path)” and its \(count) notes?"))
        try library.deleteFolder(path)
        return .result(dialog: "Deleted the folder “\(path)”.")
    }
}

struct AddSectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Section to Page"
    static let description = IntentDescription("Adds a section with a heading to an HTML page in HTML Notes, or replaces the section that already has that heading. Lines starting with - become a list.")

    @Parameter(title: "Page")
    var page: NoteEntity

    @Parameter(title: "Heading", requestValueDialog: "What's the section called?")
    var heading: String

    @Parameter(title: "Text", inputOptions: .init(multiline: true), requestValueDialog: "What should it say?")
    var text: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$heading) to \(\.$page)") { \.$text } }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let library = model.library.loadedForIntents()
        let current = try LibraryActions.addSection(heading, text: text, to: page.id, in: library)
        return .result(dialog: "Updated “\(heading)” on “\(current.title)”.")
    }
}
