import Foundation

/// The library operations shared by Siri actions and agent tools, so both behave the same.
@MainActor
enum LibraryActions {
    /// Each Siri action and the agent tool that does the same thing; nil marks a deliberate gap.
    nonisolated static let parity: [String: String?] = [
        "SearchNotesIntent": "search_notes",
        "ListNotesIntent": "list_notes",
        "ReadNoteIntent": "read_note",
        "CreateNoteIntent": "create_page",
        "CreateFromTemplateIntent": "create_from_template",
        "CreateSubpageIntent": "create_subpage",
        "AddSectionIntent": "add_section",
        "AppendToNoteIntent": "add_section",
        "UpdateNoteIntent": "write_note",
        "RenameNoteIntent": "rename_note",
        "MoveNoteIntent": "move_note",
        "PinNoteIntent": "pin_note",
        "ListFoldersIntent": "list_folders",
        "CreateFolderIntent": "create_folder",
        "RenameFolderIntent": "rename_folder",
        // Deleting and opening stay with the user.
        "DeleteNoteIntent": nil,
        "DeleteFolderIntent": nil,
        "OpenNoteIntent": nil,
        "OpenSchemaNoteIntent": nil,
        // Siri's Notes domain, the same as Create Note and Add to Note.
        "CreateNoteSchemaIntent": "create_page",
        "AppendTextSchemaIntent": "add_section",
        "UpdateNoteSchemaIntent": "write_note",
    ]

    static func cleanFolder(_ raw: String?) throws -> String {
        let path = (raw ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !path.split(separator: "/").contains("..") else { throw NoteIntentError.badFolder }
        return path
    }

    static func ensureFolder(_ path: String, in library: Library) throws {
        guard !path.isEmpty, !library.folders.contains(path) else { return }
        var parent = ""
        for part in path.split(separator: "/").map(String.init) {
            let next = parent.isEmpty ? part : parent + "/" + part
            if !library.folders.contains(next) { _ = try library.createFolder(named: part, in: parent) }
            parent = next
        }
        library.refreshNow()
    }

    static let projectsFolder = "Projects"
    static let projectStatuses = ["active", "paused", "done"]

    /// A project is a page marked as one, in Projects/, whose notes live in its subpage folder.
    static func createProject(_ name: String, summary: String = "", status: String = "active", in library: Library) throws -> Note {
        let note = try createPage(title: name, summary: summary, folder: projectsFolder, in: library)
        try library.save(PageBuilder.markProject(library.content(of: note), status: status), to: note.path)
        try ensureFolder(Library.subpageFolder(of: note.path), in: library)
        library.refreshNow()
        return library.note(at: note.path) ?? note
    }

    static func setProjectStatus(_ path: String, _ status: String, in library: Library) throws -> Note {
        guard let note = library.note(at: path) else { throw NoteIntentError.missing }
        let wanted = status.lowercased().trimmingCharacters(in: .whitespaces)
        guard projectStatuses.contains(wanted) else { throw NoteIntentError.badStatus }
        try library.save(PageBuilder.markProject(library.content(of: note), status: wanted), to: path)
        return library.note(at: path) ?? note
    }

    static func setTags(_ path: String, adding: [String], removing: [String], in library: Library) throws -> Note {
        guard let note = library.note(at: path) else { throw NoteIntentError.missing }
        let remove = Set(removing.map(NoteParser.normalizeTag))
        library.setTags((note.meta.tags + adding).filter { !remove.contains(NoteParser.normalizeTag($0)) }, for: path)
        return library.note(at: path) ?? note
    }

    static func createPage(title: String, summary: String = "", body: String = "", folder: String?, in library: Library) throws -> Note {
        let folder = try cleanFolder(folder)
        try ensureFolder(folder, in: library)
        let lowered = body.lowercased()
        let source: String
        if lowered.contains("<html") || lowered.contains("<body") {
            source = body
        } else {
            let page = PageBuilder.page(title: title, summary: summary)
            source = body.isEmpty ? page : TemplateCatalog.insert(body + "\n", beforeClosing: "main", in: page)
        }
        return try library.createNote(kind: .html, title: title, in: folder, content: source)
    }

    static func template(named raw: String) -> NoteTemplate? {
        let key = raw.trimmingCharacters(in: .whitespaces).lowercased()
        let catalog = TemplateCatalog.shared
        return catalog.template(key) ?? catalog.templates.first { $0.title.lowercased() == key }
    }

    static func createFromTemplate(_ template: NoteTemplate, values: TemplateValue, folder: String?, in library: Library) throws -> Note {
        let folder = try cleanFolder(folder)
        try ensureFolder(folder, in: library)
        let title = values["title"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? template.title
        let html = TemplateCatalog.shared.render(template, values: values, themeID: StylePreferences.theme, density: StylePreferences.density)
        return try library.createNote(kind: .html, title: title, in: folder, content: html)
    }

    /// Fills the template from a description; when filling fails the note starts blank.
    static func createFromTemplate(_ template: NoteTemplate, request: String, folder: String?, in library: Library,
                                   fill: (NoteTemplate, String) async throws -> TemplateValue) async throws -> (note: Note, filled: Bool) {
        _ = try cleanFolder(folder)
        var values = TemplateFiller.blank(template.fields, title: template.title)
        var filled = false
        if !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let result = try? await fill(template, request) {
            values = result
            filled = true
        }
        return (try createFromTemplate(template, values: values, folder: folder, in: library), filled)
    }

    static func addSection(_ heading: String, text: String, to path: String, in library: Library) throws -> Note {
        guard let note = library.note(at: path), note.kind == .html else { throw NoteIntentError.missing }
        try library.save(PageBuilder.setSection(heading, text: text, in: library.content(of: note)), to: path, source: .agent)
        return library.note(at: path) ?? note
    }

    static func createSubpage(of parent: String, title: String, text: String = "", in library: Library) throws -> Note {
        guard library.note(at: parent) != nil else { throw NoteIntentError.missing }
        return try createPage(title: title, body: text, folder: Library.subpageFolder(of: parent), in: library)
    }

    static func move(_ path: String, to folder: String?, in library: Library) throws -> Note {
        guard library.note(at: path) != nil else { throw NoteIntentError.missing }
        let target = try cleanFolder(folder)
        try ensureFolder(target, in: library)
        return try library.move(path, toFolder: target)
    }

    static func rename(_ path: String, to title: String, in library: Library) throws -> Note {
        guard library.note(at: path) != nil else { throw NoteIntentError.missing }
        return try library.rename(path, to: title)
    }

    static func setPinned(_ path: String, _ pinned: Bool, in library: Library) throws -> Note {
        guard let note = library.note(at: path) else { throw NoteIntentError.missing }
        if note.pinned != pinned { library.togglePinned(path) }
        return library.note(at: path) ?? note
    }

    static func createFolder(_ raw: String, in library: Library) throws -> String {
        let folder = try cleanFolder(raw)
        guard !folder.isEmpty else { throw NoteIntentError.badFolder }
        try ensureFolder(folder, in: library)
        return folder
    }

    static func renameFolder(_ raw: String, to name: String, in library: Library) throws -> String {
        let path = try cleanFolder(raw)
        guard library.folders.contains(path) else { throw NoteIntentError.badFolder }
        return try library.renameFolder(path, to: name)
    }
}
