import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class AppModel {
    let location: LibraryLocation
    let sync = SyncService()
    let cloud = CloudSharingService()
    let agent = AgentChat()
    private let widgets = WidgetPublisher()
    var showAgent = false
    var isSearchingList = false
    var isViewingHistory = false
    /// The sidebar's search text, typed in the iPhone dock.
    var libraryQuery = ""
    var dockShowsSearch = false
    var columns: NavigationSplitViewVisibility = .all
    private(set) var library: Library
    var sidebarSelection: SidebarItem?
    var selectedNotePath: String?
    var selectedExample: String?
    var showQuickOpen = false
    var showSettings = false
    var showAppleNotesImport = false
    var showTemplates = false
    var showStyleSetup = false
    /// A note just created here opens in edit mode once.
    var editRequestPath: String?
    /// Notes left by following links, for Back.
    var noteBackStack: [String] = []

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private let indexer = NoteIndexer()

    init(location: LibraryLocation? = nil, library: Library? = nil) {
        let location = location ?? LibraryLocation()
        self.location = location
        self.library = library ?? Library(root: location.url)
    }

    func toggleSidebar() {
        columns = columns == .all ? .detailOnly : .all
    }

    /// The sidebar row for a note: its folder when it's a page with subpages, otherwise the note.
    func treeItem(for path: String) -> SidebarItem {
        let folder = Library.subpageFolder(of: path)
        return library.folders.contains(folder) ? .folder(folder) : .note(path)
    }

    /// Opens a note from outside the app (Siri, a widget, a link), picking up a file written moments ago.
    func show(_ path: String) {
        if library.note(at: path) == nil { library.refreshNow() }
        guard library.note(at: path) != nil else { return }
        showAgent = false
        showQuickOpen = false
        selectedNotePath = path
        sidebarSelection = treeItem(for: path)
    }

    func openNote(_ path: String) {
        guard path != selectedNotePath else { return }
        if let current = selectedNotePath { noteBackStack.append(current) }
        selectedNotePath = path
    }

    func goBack() {
        while let previous = noteBackStack.popLast() {
            if library.note(at: previous) != nil { selectedNotePath = previous; return }
        }
    }

    var currentFolder: String {
        switch sidebarSelection {
        case .folder(let path): return path
        case .note(let path): return library.note(at: path)?.folder ?? ""
        default: return ""
        }
    }

    func startWatching() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await library.refresh()
                widgets.schedule(from: library)
                await sync.sync(library)
                await cloud.sync(library)
                await indexer.update(from: library)
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// Pull to refresh: rescans the folder, which also asks iCloud for missing files, then syncs with the server.
    func refreshNow() async {
        await library.refresh()
        await sync.sync(library, force: true)
        await cloud.sync(library, force: true)
        await library.refresh()
        widgets.schedule(from: library)
    }

    func stopWatching() {
        pollTask?.cancel()
        pollTask = nil
    }

    func useFolder(_ url: URL) {
        do {
            try location.choose(url)
            switchLibrary()
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }

    func useDefaultFolder() {
        location.useDefault()
        switchLibrary()
    }

    private func switchLibrary() {
        library = Library(root: location.url)
        selectedNotePath = nil
        sidebarSelection = nil
        startWatching()
    }

    func createNote(_ kind: NoteKind) {
        do {
            let note = try library.createNote(kind: kind, in: currentFolder, content: kind == .markdown ? "" : nil)
            switch sidebarSelection {
            case .tag(let tag): library.setTags([tag], for: note.path)
            case .collection(let id): library.add(note.path, to: id)
            case .pinned: library.togglePinned(note.path)
            default: break
            }
            editRequestPath = note.path
            selectedNotePath = note.path
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }

    func importFiles(_ urls: [URL]) {
        do {
            let imported = try library.importFiles(urls, into: currentFolder)
            if let first = imported.first { selectedNotePath = first.path }
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }

    func delete(_ path: String) {
        do {
            try library.delete(path)
            if selectedNotePath == path { selectedNotePath = nil }
        } catch {
            library.errorMessage = error.localizedDescription
        }
    }

    func perform(_ action: () throws -> Void) {
        do { try action() } catch { library.errorMessage = error.localizedDescription }
    }
}
