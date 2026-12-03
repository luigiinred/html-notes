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
}

/// What the app stores about a note in the library's sidecar file.
struct NoteMeta: Codable, Hashable, Sendable {
    var tags: [String] = []
    var pinned = false
    var collectionIDs: [UUID] = []

    var isEmpty: Bool { tags.isEmpty && !pinned && collectionIDs.isEmpty }
}

struct NoteCollection: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var symbol = "square.stack.3d.up"
}

struct LibraryMetadata: Codable, Equatable, Sendable {
    var version = 1
    var notes: [String: NoteMeta] = [:]
    var collections: [NoteCollection] = []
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
}

enum SidebarItem: Hashable, Codable, Sendable {
    case all
    case pinned
    case recents
    case folder(String)
    case tag(String)
    case collection(UUID)
    case kind(NoteKind)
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
