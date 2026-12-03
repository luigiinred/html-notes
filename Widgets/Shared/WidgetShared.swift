import Foundation

/// A recent note as the widgets show it, written by the app into the shared App Group folder.
struct WidgetNote: Codable, Hashable, Identifiable, Sendable {
    var path: String
    var title: String
    var isHTML: Bool
    var folder: String
    var modified: Date
    var excerpt: String
    var snapshot: String?

    var id: String { path }
    var openURL: URL { WidgetShared.openURL(for: path) }
}

enum WidgetShared {
    static let groupID = "group.com.luigiinred.htmlnotes"
    static let urlScheme = "htmlnotes"
    static let recentKind = "RecentNotes"
    static let noteKind = "NotePreview"

    /// The App Group folder; without one (unsigned builds), a folder in Application Support.
    static var folder: URL {
        let fm = FileManager.default
        #if HN_APP_GROUP
        let base = fm.containerURL(forSecurityApplicationGroupIdentifier: groupID) ?? fallbackFolder
        #else
        let base = fallbackFolder
        #endif
        try? fm.createDirectory(at: base.appending(path: "Snapshots", directoryHint: .isDirectory), withIntermediateDirectories: true)
        return base
    }

    /// The real home folder even inside a sandbox, which the Mac widget may read.
    private static var fallbackFolder: URL {
        #if os(macOS)
        let home = getpwuid(getuid()).map { URL(fileURLWithPath: String(cString: $0.pointee.pw_dir), isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        return home.appending(path: "Library/Application Support/HTML Notes Widgets", directoryHint: .isDirectory)
        #else
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "HTML Notes Widgets", directoryHint: .isDirectory)
        #endif
    }

    static var recentFile: URL { folder.appending(path: "recent.json") }

    static func snapshotURL(_ name: String) -> URL { folder.appending(path: "Snapshots/\(name)") }

    static func openURL(for path: String) -> URL {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "path", value: path)]
        return components.url!
    }

    static func path(from url: URL) -> String? {
        guard url.scheme == urlScheme, url.host == "open" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "path" }?.value
    }

    static func loadRecent() -> [WidgetNote] {
        guard let data = try? Data(contentsOf: recentFile) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([WidgetNote].self, from: data)) ?? []
    }

    static func saveRecent(_ notes: [WidgetNote]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(notes).write(to: recentFile, options: .atomic)
    }
}
