import Foundation

/// What the library reads from a note's file on disk.
struct NoteFile: Hashable, Sendable {
    var path: String
    var url: URL
    var kind: NoteKind
    var title: String
    var fileName: String
    var folder: String
    var created: Date
    var modified: Date
    var size: Int
    var fileTags: [String]
    var excerpt: String
    var searchText: String
    var appleNotesID: String?
    var projectStatus: String? = nil
}

/// What the app stores about a note in the library's sidecar file.
struct NoteMeta: Codable, Hashable, Sendable {
    var tags: [String] = []
    var pinned = false
    var collectionIDs: [UUID] = []

    var isEmpty: Bool { tags.isEmpty && !pinned && collectionIDs.isEmpty }

    init(tags: [String] = [], pinned: Bool = false, collectionIDs: [UUID] = []) {
        self.tags = tags
        self.pinned = pinned
        self.collectionIDs = collectionIDs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        collectionIDs = try container.decodeIfPresent([UUID].self, forKey: .collectionIDs) ?? []
    }
}

struct NoteCollection: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var symbol = "square.stack.3d.up"
}

struct LibraryMetadata: Codable, Hashable, Sendable {
    var version = 1
    var notes: [String: NoteMeta] = [:]
    var collections: [NoteCollection] = []
    /// Comment threads by note path.
    var comments: [String: [NoteComment]] = [:]
    var memory = AgentMemory()

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        notes = try container.decodeIfPresent([String: NoteMeta].self, forKey: .notes) ?? [:]
        collections = try container.decodeIfPresent([NoteCollection].self, forKey: .collections) ?? []
        comments = try container.decodeIfPresent([String: [NoteComment]].self, forKey: .comments) ?? [:]
        memory = (try? container.decodeIfPresent(AgentMemory.self, forKey: .memory)) ?? AgentMemory()
    }
}

struct Note: Identifiable, Hashable, Sendable {
    var file: NoteFile
    var meta: NoteMeta

    var id: String { file.path }
    var path: String { file.path }
    var url: URL { file.url }
    var kind: NoteKind { file.kind }
    var title: String { file.title }
    var folder: String { file.folder }
    var modified: Date { file.modified }
    var created: Date { file.created }
    var excerpt: String { file.excerpt }
    var pinned: Bool { meta.pinned }
    var tags: [String] { NoteParser.unique(file.fileTags + meta.tags) }
    var isProject: Bool { file.projectStatus != nil }
}

enum SidebarItem: Hashable, Codable, Sendable {
    case all
    case pinned
    case recents
    case folder(String)
    case note(String)
    case tag(String)
    case collection(UUID)
    case kind(NoteKind)
    case examples(ExampleSet)
    case openItems
    case pinnedNote(String)
    case recentNote(String)

    /// The note this row opens, if it opens one.
    @MainActor
    func notePath(in library: Library) -> String? {
        switch self {
        case .note(let path), .pinnedNote(let path), .recentNote(let path): path
        case .folder(let path): library.page(forFolder: path)?.path
        default: nil
        }
    }
}

enum ExampleSet: String, Hashable, Codable, Sendable, CaseIterable {
    case templates, snippets, themes

    var title: String {
        switch self {
        case .templates: "Templates"
        case .snippets: "Components"
        case .themes: "Themes"
        }
    }

    var symbol: String {
        switch self {
        case .templates: "square.grid.2x2"
        case .snippets: "puzzlepiece.extension"
        case .themes: "paintpalette"
        }
    }
}

/// A row in the sidebar's file tree: a folder, a page with subpages, or a note.
struct LibraryNode: Identifiable, Hashable {
    var id: String
    var name: String
    var item: SidebarItem
    var note: Note?
    var isFolder: Bool
    var children: [LibraryNode]?
}

struct FolderNode: Identifiable, Hashable {
    var path: String
    var name: String
    var children: [FolderNode]?

    var id: String { path }

    static func tree(from folders: [String]) -> [FolderNode] {
        func build(parent: String) -> [FolderNode] {
            let prefix = parent.isEmpty ? "" : parent + "/"
            return folders
                .filter { $0.hasPrefix(prefix) && !$0.dropFirst(prefix.count).contains("/") && $0 != parent }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map { path in
                    let children = build(parent: path)
                    return FolderNode(path: path, name: (path as NSString).lastPathComponent, children: children.isEmpty ? nil : children)
                }
        }
        return build(parent: "")
    }
}
