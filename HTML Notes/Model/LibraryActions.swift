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
