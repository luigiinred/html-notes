import Foundation

/// A note's subpages are the notes in a folder named like the note, beside it:
/// `Plans/Wedding.html` has subpages in `Plans/Wedding/`.
extension Library {
    nonisolated static func subpageFolder(of path: String) -> String {
        (path as NSString).deletingPathExtension
    }

    /// The note a folder holds the subpages of, when there is one beside it.
    /// Folders and notes as a file tree. A page with subpages sits in place of its subpage folder.
    func tree() -> [LibraryNode] {
        let folderSet = Set(folders)
        let byFolder = Dictionary(grouping: notes, by: \.folder)
        func build(_ parent: String) -> [LibraryNode] {
            let prefix = parent.isEmpty ? "" : parent + "/"
            let subfolders = folders
                .filter { $0.hasPrefix(prefix) && $0 != parent && !$0.dropFirst(prefix.count).contains("/") }
                .map { path -> LibraryNode in
                    let page = page(forFolder: path)
                    let children = build(path)
                    return LibraryNode(id: "folder:" + path, name: page?.title ?? (path as NSString).lastPathComponent,
                                       item: .folder(path), note: page, isFolder: page == nil, children: children.isEmpty ? nil : children)
                }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let leaves = (byFolder[parent] ?? [])
                .filter { !folderSet.contains(Library.subpageFolder(of: $0.path)) }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                .map { LibraryNode(id: "note:" + $0.path, name: $0.title, item: .note($0.path), note: $0, isFolder: false, children: nil) }
            return subfolders + leaves
        }
        return build("")
    }

    func page(forFolder folder: String) -> Note? {
        guard !folder.isEmpty else { return nil }
        return ["html", "htm", "md", "markdown", "txt"].lazy.compactMap { self.note(at: folder + "." + $0) }.first
    }

    func subpages(of path: String) -> [Note] {
        let folder = Library.subpageFolder(of: path)
        return notes.filter { $0.folder == folder }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func parent(of path: String) -> Note? {
        guard let note = note(at: path) else { return nil }
        return page(forFolder: note.folder)
    }

    /// Ancestors from the top down, not including the note itself.
    func trail(of path: String) -> [Note] {
        var result: [Note] = []
        var current = path
        while let parent = parent(of: current), !result.contains(where: { $0.path == parent.path }) {
            result.insert(parent, at: 0)
            current = parent.path
        }
        return result
    }

    /// The JSON the kit's breadcrumb and subpage components render from.
    func pageContext(for path: String) -> String {
        func entry(_ note: Note) -> [String: Any] {
            ["title": note.title, "href": note.url.absoluteString, "excerpt": note.excerpt,
             "subpages": subpages(of: note.path).count, "modified": note.modified.timeIntervalSince1970 * 1000]
        }
        let note = note(at: path)
        let object: [String: Any] = [
            "title": note?.title ?? "",
            "trail": trail(of: path).map(entry),
            "subpages": subpages(of: path).map(entry),
            "canAdd": note?.kind == .html,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/")
    }

    @discardableResult
    func createSubpage(of path: String, title: String = "Untitled") throws -> Note {
        guard let parent = note(at: path) else { throw LibraryError.missing }
        let catalog = TemplateCatalog.shared
        let themeID = parent.kind == .html ? catalog.themeID(of: content(of: parent)) : nil
        return try createNote(kind: .html, title: title, in: Library.subpageFolder(of: path), content: catalog.subpage(title: title, themeID: themeID ?? StylePreferences.theme))
    }
}
