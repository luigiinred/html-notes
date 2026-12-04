import Foundation
import Observation

/// A folder of `.html` and Markdown (`.md`, `.txt`) files. Folders on disk are the app's folders; tags,
/// pins, and collections live in `.htmlnotes/library.json` beside them, so the whole library
/// syncs through whatever provider owns the folder.
@MainActor
@Observable
final class Library {
    nonisolated static let metadataDirectory = ".htmlnotes"
    nonisolated static let metadataFile = "library.json"
    nonisolated static let attachmentsFolder = "Attachments"

    let root: URL
    private(set) var files: [String: NoteFile] = [:]
    private(set) var folders: [String] = []
    private(set) var metadata = LibraryMetadata()
    private(set) var notes: [Note] = []
    private(set) var hasLoaded = false
    var errorMessage: String?

    @ObservationIgnored private var isScanning = false

    @ObservationIgnored let history: VersionHistory
    private(set) var historyRevision = 0

    private(set) var openItems: [NoteItem] = []
    @ObservationIgnored private var itemCache: [String: (modified: Date, items: [NoteItem])] = [:]
    @ObservationIgnored private var itemsTask: Task<Void, Never>?
    @ObservationIgnored private var itemsPending = false

    init(root: URL, historyBase: URL? = nil) {
        self.root = root
        history = VersionHistory(libraryRoot: root, base: historyBase)
    }

    // MARK: Loading

    func refresh() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }
        let root = self.root
        let cache = files
        let result = await Task.detached(priority: .userInitiated) {
            (Library.scan(root: root, cache: cache), Library.loadMetadata(root: root))
        }.value
        apply(files: result.0.files, folders: result.0.folders, metadata: result.1)
        hasLoaded = true
    }

    /// Synchronous scan for tests and first launch.
    func refreshNow() {
        let result = Library.scan(root: root, cache: files)
        apply(files: result.files, folders: result.folders, metadata: Library.loadMetadata(root: root))
        hasLoaded = true
    }

    private func apply(files: [String: NoteFile], folders: [String], metadata: LibraryMetadata) {
        var recorded = false
        for (path, file) in files {
            guard let old = self.files[path], old.modified != file.modified, let text = Library.readText(file.url) else { continue }
            recorded = history.record(text, path: path, source: .outside) || recorded
        }
        if recorded { historyRevision += 1 }
        var changed = false
        if files != self.files { self.files = files; changed = true }
        if folders != self.folders { self.folders = folders }
        if metadata != self.metadata { self.metadata = metadata; changed = true }
        if changed || notes.isEmpty && !files.isEmpty { rebuildNotes() }
    }

    private func rebuildNotes() {
        notes = files.values.map { Note(file: $0, meta: metadata.notes[$0.path] ?? NoteMeta()) }
        refreshItems()
    }

    /// Re-reads checklist and task items from HTML notes whose files changed, off the main thread.
    private func refreshItems() {
        guard itemsTask == nil else { itemsPending = true; return }
        let stale = files.values.filter { $0.kind == .html && itemCache[$0.path]?.modified != $0.modified }
        let current = Set(files.keys)
        let gone = itemCache.keys.filter { !current.contains($0) }
        guard !stale.isEmpty || !gone.isEmpty else { return }
        itemsTask = Task {
            let read = await Task.detached(priority: .utility) {
                stale.map { file in (file.path, file.modified, NoteItems.items(in: Library.readText(file.url) ?? "", path: file.path)) }
            }.value
            gone.forEach { itemCache[$0] = nil }
            for (path, modified, items) in read { itemCache[path] = (modified, items) }
            openItems = itemCache.values.flatMap { $0.items.filter { !$0.done } }
                .sorted { ($0.due ?? "~", $0.path, $0.widget, $0.position) < ($1.due ?? "~", $1.path, $1.widget, $1.position) }
            itemsTask = nil
            if itemsPending { itemsPending = false; refreshItems() }
        }
    }

    /// Waits until open items reflect the files the library knows about.
    func itemsSettled() async {
        while let task = itemsTask { await task.value }
    }

    func setDone(_ item: NoteItem, _ done: Bool) throws {
        guard let note = note(at: item.path) else { throw LibraryError.missing }
        guard let updated = NoteItems.setting(item, done: done, in: content(of: note)) else { throw LibraryError.itemChanged }
        try save(updated, to: item.path)
    }

    func note(at path: String) -> Note? {
        files[path].map { Note(file: $0, meta: metadata.notes[path] ?? NoteMeta()) }
    }

    func url(for path: String, isDirectory: Bool = false) -> URL {
        path.isEmpty ? root : root.appending(path: path, directoryHint: isDirectory ? .isDirectory : .notDirectory)
    }

    func content(of note: Note) -> String {
        Library.readText(note.url) ?? ""
    }

    // MARK: Queries

    var allTags: [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for note in notes { for tag in note.tags { counts[tag, default: 0] += 1 } }
        return counts.map { ($0.key, $0.value) }.sorted { $0.tag < $1.tag }
    }

    func notes(in item: SidebarItem, now: Date = .now) -> [Note] {
        switch item {
        case .all: notes
        case .pinned: notes.filter(\.pinned)
        case .recents: notes.filter { now.timeIntervalSince($0.modified) < 7 * 86_400 }
        case .folder(let path): notes.filter { $0.folder == path || $0.folder.hasPrefix(path + "/") || $0.path == page(forFolder: path)?.path }
        case .note(let path), .pinnedNote(let path), .recentNote(let path):
            note(at: path).map { selected in notes.filter { $0.folder == selected.folder } } ?? []
        case .tag(let tag): notes.filter { $0.tags.contains(tag) }
        case .collection(let id): notes.filter { $0.meta.collectionIDs.contains(id) }
        case .kind(let kind): notes.filter { $0.kind == kind }
        case .examples, .openItems: []
        }
    }

    func title(for item: SidebarItem) -> String {
        switch item {
        case .all: "All Notes"
        case .pinned: "Pinned"
        case .recents: "Recents"
        case .folder(let path): page(forFolder: path)?.title ?? (path as NSString).lastPathComponent
        case .note(let path), .pinnedNote(let path), .recentNote(let path):
            note(at: path).map { $0.folder.isEmpty ? "All Notes" : title(for: .folder($0.folder)) } ?? "Notes"
        case .tag(let tag): "#\(tag)"
        case .collection(let id): metadata.collections.first { $0.id == id }?.name ?? "Collection"
        case .kind(let kind): kind.title
        case .examples(let set): set.title
        case .openItems: "Open Items"
        }
    }

    // MARK: Notes

    @discardableResult
    func createNote(kind: NoteKind, title: String = "Untitled", in folder: String = "", content: String? = nil) throws -> Note {
        let directory = url(for: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = TextTools.sanitizedFileName(title)
        let fileURL = Library.uniqueURL(in: directory, base: name, ext: kind.fileExtension)
        let body = content ?? Library.template(for: kind, title: title)
        try Library.coordinatedWrite(Data(body.utf8), to: fileURL)
        return try reload(path: Library.relativePath(of: fileURL, root: root))
    }

    func save(_ text: String, to path: String, source: NoteVersion.Source = .you) throws {
        let fileURL = url(for: path)
        if history.versions(for: path).isEmpty, let before = Library.readText(fileURL), before != text {
            history.record(before, path: path, source: .original)
        }
        try Library.coordinatedWrite(Data(text.utf8), to: fileURL)
        if history.record(text, path: path, source: source) { historyRevision += 1 }
        try reload(path: path)
    }

    /// Keeps the text a note had when it was first opened, so the first change can be undone.
    func rememberBaseline(_ path: String) {
        guard history.versions(for: path).isEmpty, let text = Library.readText(url(for: path)) else { return }
        if history.record(text, path: path, source: .original) { historyRevision += 1 }
    }

    func restore(_ version: NoteVersion, of path: String) throws {
        guard let text = history.text(of: version, path: path) else { throw LibraryError.missing }
        try save(text, to: path, source: .restore)
    }

    @discardableResult
    func rename(_ path: String, to newTitle: String) throws -> Note {
        guard let note = note(at: path) else { throw LibraryError.missing }
        let name = TextTools.sanitizedFileName(newTitle)
        var text = content(of: note)
        let updated = Library.retitled(text, kind: note.kind, from: note.title, to: newTitle)
        if updated != text {
            text = updated
            try Library.coordinatedWrite(Data(text.utf8), to: note.url)
        }
        guard name != note.file.fileName else { return try reload(path: path) }
        let destination = Library.uniqueURL(in: note.url.deletingLastPathComponent(), base: name, ext: note.url.pathExtension)
        let moved = try moveFile(from: path, to: destination)
        let children = Library.subpageFolder(of: path)
        if folders.contains(children) {
            _ = try renameFolder(children, to: destination.deletingPathExtension().lastPathComponent)
        }
        return moved
    }

    @discardableResult
    func move(_ path: String, toFolder folder: String) throws -> Note {
        guard let note = note(at: path) else { throw LibraryError.missing }
        guard note.folder != folder else { return note }
        let directory = url(for: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = Library.uniqueURL(in: directory, base: note.file.fileName, ext: note.url.pathExtension)
        return try moveFile(from: path, to: destination)
    }

    func delete(_ path: String) throws {
        let children = Library.subpageFolder(of: path)
        if folders.contains(children) { try deleteFolder(children) }
        try Library.removeItem(at: url(for: path))
        history.remove(path)
        files[path] = nil
        metadata.notes[path] = nil
        metadata.comments[path] = nil
        try saveMetadata()
        rebuildNotes()
    }

    func importFiles(_ urls: [URL], into folder: String) throws -> [Note] {
        let directory = url(for: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var imported: [Note] = []
        for source in urls {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            guard NoteKind(pathExtension: source.pathExtension) != nil else { continue }
            let name = source.deletingPathExtension().lastPathComponent
            let destination = Library.uniqueURL(in: directory, base: name, ext: source.pathExtension.lowercased())
            var error: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: source, options: [], writingItemAt: destination, options: .forReplacing, error: &error) { from, to in
                do { try FileManager.default.copyItem(at: from, to: to) } catch { copyError = error }
            }
            if let failure = error ?? copyError { throw failure }
            imported.append(try reload(path: Library.relativePath(of: destination, root: root)))
        }
        return imported
    }

    private func moveFile(from path: String, to destination: URL) throws -> Note {
        try Library.coordinatedMove(from: url(for: path), to: destination)
        let newPath = Library.relativePath(of: destination, root: root)
        history.move(from: path, to: newPath)
        files[path] = nil
        let meta = metadata.notes.removeValue(forKey: path)
        let comments = metadata.comments.removeValue(forKey: path)
        if meta != nil || comments != nil {
            metadata.notes[newPath] = meta
            metadata.comments[newPath] = comments
            try saveMetadata()
        }
        return try reload(path: newPath)
    }

    @discardableResult
    private func reload(path: String) throws -> Note {
        guard let file = Library.readNote(at: url(for: path), root: root) else { throw LibraryError.missing }
        files[path] = file
        let folder = file.folder
        if !folder.isEmpty, !folders.contains(folder) {
            folders = Library.ancestors(of: folder).filter { !folders.contains($0) } + folders
            folders.sort()
        }
        rebuildNotes()
        return Note(file: file, meta: metadata.notes[path] ?? NoteMeta())
    }

    // MARK: Folders

    @discardableResult
    func createFolder(named name: String, in parent: String = "") throws -> String {
        let directory = url(for: parent, isDirectory: true)
        let target = Library.uniqueURL(in: directory, base: TextTools.sanitizedFileName(name), ext: nil)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let path = Library.relativePath(of: target, root: root)
        folders = (folders + Library.ancestors(of: path)).uniqued().sorted()
        return path
    }

    @discardableResult
    func renameFolder(_ path: String, to name: String) throws -> String {
        let source = url(for: path, isDirectory: true)
        let destination = Library.uniqueURL(in: source.deletingLastPathComponent(), base: TextTools.sanitizedFileName(name), ext: nil)
        try Library.coordinatedMove(from: source, to: destination)
        let newPath = Library.relativePath(of: destination, root: root)
        for file in files.keys where file.hasPrefix(path + "/") {
            history.move(from: file, to: newPath + file.dropFirst(path.count))
        }
        remapMetadata(prefix: path, to: newPath)
        try saveMetadata()
        refreshNow()
        return newPath
    }

    func deleteFolder(_ path: String) throws {
        try Library.removeItem(at: url(for: path, isDirectory: true))
        metadata.notes = metadata.notes.filter { !($0.key.hasPrefix(path + "/")) }
        metadata.comments = metadata.comments.filter { !($0.key.hasPrefix(path + "/")) }
        try saveMetadata()
        refreshNow()
    }

    private func remapMetadata(prefix: String, to newPrefix: String) {
        var remapped: [String: NoteMeta] = [:]
        for (key, value) in metadata.notes {
            if key.hasPrefix(prefix + "/") {
                remapped[newPrefix + key.dropFirst(prefix.count)] = value
            } else {
                remapped[key] = value
            }
        }
        metadata.notes = remapped
        var comments: [String: [NoteComment]] = [:]
        for (key, value) in metadata.comments {
            comments[key.hasPrefix(prefix + "/") ? newPrefix + key.dropFirst(prefix.count) : key] = value
        }
        metadata.comments = comments
    }

    // MARK: Metadata

    func setTags(_ tags: [String], for path: String) {
        let fileTags = files[path]?.fileTags ?? []
        updateMeta(path) { $0.tags = NoteParser.unique(tags.map(NoteParser.normalizeTag)).filter { !fileTags.contains($0) } }
    }

    func togglePinned(_ path: String) {
        updateMeta(path) { $0.pinned.toggle() }
    }

    func toggle(_ collection: UUID, for path: String) {
        updateMeta(path) { meta in
            if let index = meta.collectionIDs.firstIndex(of: collection) {
                meta.collectionIDs.remove(at: index)
            } else {
                meta.collectionIDs.append(collection)
            }
        }
    }

    func add(_ path: String, to collection: UUID) {
        updateMeta(path) { meta in
            if !meta.collectionIDs.contains(collection) { meta.collectionIDs.append(collection) }
        }
    }

    @discardableResult
    func createCollection(named name: String, symbol: String = "square.stack.3d.up") -> NoteCollection {
        let collection = NoteCollection(name: name.trimmingCharacters(in: .whitespaces).isEmpty ? "Collection" : name, symbol: symbol)
        metadata.collections.append(collection)
        persistMetadata()
        return collection
    }

    func renameCollection(_ id: UUID, to name: String) {
        guard let index = metadata.collections.firstIndex(where: { $0.id == id }) else { return }
        metadata.collections[index].name = name
        persistMetadata()
    }

    func deleteCollection(_ id: UUID) {
        metadata.collections.removeAll { $0.id == id }
        for key in metadata.notes.keys {
            metadata.notes[key]?.collectionIDs.removeAll { $0 == id }
        }
        persistMetadata()
        rebuildNotes()
    }

    private func updateMeta(_ path: String, _ change: (inout NoteMeta) -> Void) {
        var meta = metadata.notes[path] ?? NoteMeta()
        change(&meta)
        metadata.notes[path] = meta.isEmpty ? nil : meta
        persistMetadata()
        rebuildNotes()
    }

    /// The one way to change comment threads; saves the sidecar file.
    func changeComments(_ change: (inout [String: [NoteComment]]) -> Void) {
        change(&metadata.comments)
        persistMetadata()
    }

    func changeMetadata(_ change: (inout LibraryMetadata) -> Void) {
        change(&metadata)
        persistMetadata()
    }

    private func persistMetadata() {
        do { try saveMetadata() } catch { errorMessage = error.localizedDescription }
    }

    func saveMetadata() throws {
        let directory = root.appending(path: Library.metadataDirectory, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try Library.coordinatedWrite(try encoder.encode(metadata), to: directory.appending(path: Library.metadataFile))
    }
}

enum LibraryError: LocalizedError {
    case missing
    case itemChanged

    var errorDescription: String? {
        switch self {
        case .missing: "The note couldn't be found. It may have been moved or deleted outside the app."
        case .itemChanged: "That item changed in its note. Open the note to check it off there."
        }
    }
}

// MARK: - File system

extension Library {
    struct ScanResult: Sendable {
        var files: [String: NoteFile]
        var folders: [String]
    }

    nonisolated static func scan(root: URL, cache: [String: NoteFile]) -> ScanResult {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey, .isPackageKey]
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants]) else {
            return ScanResult(files: [:], folders: [])
        }
        var files: [String: NoteFile] = [:]
        var folders: [String] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: Set(keys))
            if name.hasPrefix(".") {
                if name.hasSuffix(".icloud") {
                    let original = String(name.dropFirst().dropLast(".icloud".count))
                    try? fm.startDownloadingUbiquitousItem(at: url.deletingLastPathComponent().appending(path: original))
                }
                if values?.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            if values?.isDirectory == true {
                if values?.isPackage == true { continue }
                if name == Library.attachmentsFolder {
                    enumerator.skipDescendants()
                    continue
                }
                folders.append(relativePath(of: url, root: root))
                continue
            }
            guard NoteKind(pathExtension: url.pathExtension) != nil else { continue }
            let path = relativePath(of: url, root: root)
            if let cached = cache[path], cached.modified == values?.contentModificationDate, cached.size == values?.fileSize {
                files[path] = cached
            } else if let file = readNote(at: url, root: root) {
                files[path] = file
            }
        }
        return ScanResult(files: files, folders: folders.sorted())
    }

    nonisolated static func readNote(at url: URL, root: URL) -> NoteFile? {
        guard let kind = NoteKind(pathExtension: url.pathExtension), let text = readText(url) else { return nil }
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey])
        let parsed = NoteParser.parse(text, kind: kind)
        let fileName = url.deletingPathExtension().lastPathComponent
        let title = parsed.title ?? fileName
        let path = relativePath(of: url, root: root)
        var excerpt = parsed.plainText
        if excerpt.hasPrefix(title) { excerpt = String(excerpt.dropFirst(title.count)).trimmingCharacters(in: .whitespaces) }
        return NoteFile(
            path: path,
            url: url,
            kind: kind,
            title: title,
            fileName: fileName,
            folder: (path as NSString).deletingLastPathComponent,
            created: values?.creationDate ?? .distantPast,
            modified: values?.contentModificationDate ?? .distantPast,
            size: values?.fileSize ?? text.utf8.count,
            fileTags: parsed.tags,
            excerpt: String(excerpt.prefix(180)),
            searchText: (title + " " + parsed.plainText).lowercased(),
            appleNotesID: parsed.appleNotesID,
            projectStatus: parsed.projectStatus
        )
    }

    nonisolated static func readText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    nonisolated static func loadMetadata(root: URL) -> LibraryMetadata {
        let url = root.appending(path: metadataDirectory, directoryHint: .isDirectory).appending(path: metadataFile)
        guard let data = try? Data(contentsOf: url) else { return LibraryMetadata() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(LibraryMetadata.self, from: data)) ?? LibraryMetadata()
    }

    nonisolated static func relativePath(of url: URL, root: URL) -> String {
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path
        let full = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard full.hasPrefix(base) else { return url.lastPathComponent }
        var relative = String(full.dropFirst(base.count))
        while relative.hasPrefix("/") { relative.removeFirst() }
        return relative
    }

    nonisolated static func ancestors(of path: String) -> [String] {
        var result: [String] = []
        var current = ""
        for component in path.split(separator: "/") {
            current = current.isEmpty ? String(component) : current + "/" + component
            result.append(current)
        }
        return result
    }

    nonisolated static func uniqueURL(in directory: URL, base: String, ext: String?) -> URL {
        func candidate(_ name: String) -> URL {
            if let ext, !ext.isEmpty {
                return directory.appending(path: "\(name).\(ext)", directoryHint: .notDirectory)
            }
            return directory.appending(path: name, directoryHint: .isDirectory)
        }
        var url = candidate(base)
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = candidate("\(base) \(counter)")
            counter += 1
        }
        return url
    }

    nonisolated static func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do { try data.write(to: target, options: .atomic) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }

    nonisolated static func coordinatedMove(from source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var moveError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: source, options: .forMoving, writingItemAt: destination, options: .forReplacing, error: &coordinationError) { from, to in
            do {
                try FileManager.default.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError { throw error }
    }

    nonisolated static func removeItem(at url: URL) throws {
        var coordinationError: NSError?
        var removeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { target in
            do {
                #if os(macOS)
                try FileManager.default.trashItem(at: target, resultingItemURL: nil)
                #else
                try FileManager.default.removeItem(at: target)
                #endif
            } catch {
                do { try FileManager.default.removeItem(at: target) } catch { removeError = error }
            }
        }
        if let error = coordinationError ?? removeError { throw error }
    }

    nonisolated static func template(for kind: NoteKind, title: String) -> String {
        switch kind {
        case .html:
            """
            <!doctype html>
            <html lang="en">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(TextTools.escapeHTML(title))</title>
            <style>
              :root { color-scheme: light dark; font-family: -apple-system, system-ui, sans-serif; }
              body { max-width: 860px; margin: 0 auto; padding: 32px; line-height: 1.5; }
              p:empty { min-height: 1.5em; }
              p:empty::before { content: "Start writing"; color: GrayText; }
            </style>
            </head>
            <body>
            <h1>\(TextTools.escapeHTML(title))</h1>
            <p></p>
            </body>
            </html>

            """
        case .markdown:
            "# \(title)\n\n"
        }
    }

    /// Copies a file into an `Attachments` folder beside the note and returns its path relative to the note.
    func addAttachment(from source: URL, for note: Note) throws -> String {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let folder = note.url.deletingLastPathComponent().appending(path: Library.attachmentsFolder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = TextTools.sanitizedFileName(source.deletingPathExtension().lastPathComponent)
        let ext = source.pathExtension
        let destination = Library.uniqueURL(in: folder, base: name.isEmpty ? "Attachment" : name, ext: ext.isEmpty ? nil : ext)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            do { try FileManager.default.copyItem(at: readable, to: destination) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
        return "\(Library.attachmentsFolder)/\(destination.lastPathComponent)"
    }

    /// Keeps a note's own title in step with a rename: the `<title>` of an HTML file, or a leading `# ` heading.
    nonisolated static func retitled(_ text: String, kind: NoteKind, from oldTitle: String, to newTitle: String) -> String {
        switch kind {
        case .html:
            guard TextTools.firstMatch(text, "<title[^>]*>[\\s\\S]*?</title>", options: .caseInsensitive) != nil else { return text }
            var replaced = false
            return TextTools.replace(text, "(<title[^>]*>)[\\s\\S]*?(</title>)", options: .caseInsensitive) { groups in
                guard !replaced else { return groups[0] }
                replaced = true
                return groups[1] + TextTools.escapeHTML(newTitle) + groups[2]
            }
        case .markdown:
            var lines = text.components(separatedBy: "\n")
            guard let index = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
                  lines[index].trimmingCharacters(in: .whitespaces) == "# \(oldTitle)" else { return text }
            lines[index] = "# \(newTitle)"
            return lines.joined(separator: "\n")
        }
    }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
