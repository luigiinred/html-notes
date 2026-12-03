import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    let location: LibraryLocation
    let sync = SyncService()
    let agent = AgentChat()
    private let widgets = WidgetPublisher()
    var showAgent = false
    private(set) var library: Library
    var sidebarSelection: SidebarItem? = .all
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
        if case .folder(let path) = sidebarSelection { return path }
        return ""
    }

    func startWatching() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await library.refresh()
                widgets.schedule(from: library)
                await sync.sync(library)
                await indexer.update(from: library)
                try? await Task.sleep(for: .seconds(3))
            }
        }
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
        sidebarSelection = .all
        startWatching()
    }

    func createNote(_ kind: NoteKind) {
        do {
            let note = try library.createNote(kind: kind, in: currentFolder)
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
