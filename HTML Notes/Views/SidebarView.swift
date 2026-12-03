import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var prompt: NamePrompt?
    @State private var promptText = ""
    @State private var folderToDelete: String?
    @AppStorage("sidebar.libraryExpanded") private var libraryExpanded = true
    @AppStorage("sidebar.typesExpanded") private var typesExpanded = true
    @AppStorage("sidebar.examplesExpanded") private var examplesExpanded = false

    private enum NamePrompt: Identifiable {
        case newFolder(parent: String)
        case renameFolder(String)

        var id: String {
            switch self {
            case .newFolder(let parent): "new-folder-\(parent)"
            case .renameFolder(let path): "rename-folder-\(path)"
            }
        }

        var title: String {
            switch self {
            case .newFolder: "New Folder"
            case .renameFolder: "Rename Folder"
            }
        }
    }

    var body: some View {
        @Bindable var model = model
        let library = model.library
        List(selection: $model.sidebarSelection) {
            Section {
                row(.all, "All Notes", "tray.full", count: library.notes.count)
                    .dropDestination(for: String.self) { paths, _ in move(paths, to: "") }
                row(.pinned, "Pinned", "pin", count: library.notes(in: .pinned).count)
                row(.recents, "Recents", "clock", count: nil)
                row(.openItems, "Open Items", "checklist", count: library.openItems.count)
            }

            Section(isExpanded: $libraryExpanded) {
                OutlineGroup(library.tree(), children: \.children) { node in
                    treeRow(node)
                }
            } header: {
                header("Library") { ask(.newFolder(parent: "")) }
            }

            Section(isExpanded: $typesExpanded) {
                ForEach(NoteKind.allCases) { kind in
                    row(.kind(kind), kind.title, kind.symbol, count: library.notes(in: .kind(kind)).count)
                }
            } header: {
                Text("Types")
            }

            #if DEBUG
            Section(isExpanded: $examplesExpanded) {
                ForEach(ExampleSet.allCases, id: \.self) { set in
                    row(.examples(set), set.title, set.symbol, count: ExampleCatalog.items(in: set).count)
                }
            } header: {
                Text("Examples")
            }
            #endif
        }
        .navigationTitle("HTML Notes")
        .onChange(of: model.sidebarSelection) {
            switch model.sidebarSelection {
            case .folder(let path): if let page = library.page(forFolder: path) { model.selectedNotePath = page.path }
            case .note(let path): model.selectedNotePath = path
            default: break
            }
        }
        #if os(macOS)
        .toolbar(removing: .sidebarToggle)
        #endif
        .toolbar {
            #if os(macOS)
            ToolbarItem(placement: .navigation) {
                Button("Hide Sidebar", systemImage: "sidebar.left") { model.toggleSidebar() }
                    .help("Hide the sidebar (⌃⌘S)")
            }
            #else
            ToolbarItem(placement: .topBarLeading) {
                Button("Settings", systemImage: "gearshape") { model.showSettings = true }
            }
            #endif
            ToolbarItem(placement: .primaryAction) {
                Menu("Add", systemImage: "plus") {
                    Button("New Folder", systemImage: "folder.badge.plus") { ask(.newFolder(parent: model.currentFolder)) }
                    #if os(macOS)
                    Divider()
                    Button("Import from Apple Notes…", systemImage: "note.text") { model.showAppleNotesImport = true }
                    #endif
                }
            }
        }
        .alert(prompt?.title ?? "", isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }), presenting: prompt) { current in
            TextField("Name", text: $promptText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { commit(current) }
        }
        .confirmationDialog("Delete this folder and everything in it?", isPresented: Binding(get: { folderToDelete != nil }, set: { if !$0 { folderToDelete = nil } }), titleVisibility: .visible) {
            Button("Delete Folder", role: .destructive) {
                guard let path = folderToDelete else { return }
                model.perform { try library.deleteFolder(path) }
                if case .folder(let selected) = model.sidebarSelection, selected == path || selected.hasPrefix(path + "/") {
                    model.sidebarSelection = .all
                }
            }
        }
    }

    @ViewBuilder
    private func treeRow(_ node: LibraryNode) -> some View {
        let library = model.library
        if let note = node.note, !node.isFolder, case .folder(let path) = node.item {
            Label(note.title, systemImage: note.kind == .html ? "doc.richtext" : "doc.text")
                .tag(node.item)
                .dropDestination(for: String.self) { paths, _ in move(paths, to: path) }
                .contextMenu {
                    Button("New Subpage", systemImage: "doc.badge.plus") { newSubpage(of: note, folder: path) }
                    Divider()
                    NoteActionsMenu(note: note)
                }
        } else if let note = node.note {
            Label(note.title, systemImage: note.kind == .html ? "doc.richtext" : "doc.text")
                .tag(node.item)
                .draggable(note.path)
                .contextMenu {
                    Button("New Subpage", systemImage: "doc.badge.plus") { newSubpage(of: note, folder: Library.subpageFolder(of: note.path)) }
                    Divider()
                    NoteActionsMenu(note: note)
                }
        } else if case .folder(let path) = node.item {
            Label(node.name, systemImage: "folder")
                .badge(library.notes(in: .folder(path)).count)
                .tag(node.item)
                .dropDestination(for: String.self) { paths, _ in move(paths, to: path) }
                .contextMenu {
                    Button("New Subfolder…", systemImage: "folder.badge.plus") { ask(.newFolder(parent: path)) }
                    Button("Rename…", systemImage: "pencil") { ask(.renameFolder(path), prefill: node.name) }
                    Button("Delete Folder…", systemImage: "trash", role: .destructive) { folderToDelete = path }
                }
        }
    }

    private func newSubpage(of page: Note, folder: String) {
        let library = model.library
        model.perform {
            let subpage = try library.createSubpage(of: page.path)
            model.sidebarSelection = .folder(folder)
            model.openNote(subpage.path)
        }
    }

    private func row(_ item: SidebarItem, _ title: String, _ symbol: String, count: Int?) -> some View {
        Label(title, systemImage: symbol)
            .badge(count ?? 0)
            .tag(item)
    }

    private func header(_ title: String, add: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(action: add) { Image(systemName: "plus") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Add to \(title)")
        }
    }

    private func ask(_ request: NamePrompt, prefill: String = "") {
        promptText = prefill
        prompt = request
    }

    private func commit(_ request: NamePrompt) {
        let name = promptText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let library = model.library
        switch request {
        case .newFolder(let parent):
            model.perform {
                let path = try library.createFolder(named: name, in: parent)
                model.sidebarSelection = .folder(path)
            }
        case .renameFolder(let path):
            model.perform {
                let newPath = try library.renameFolder(path, to: name)
                if model.sidebarSelection == .folder(path) { model.sidebarSelection = .folder(newPath) }
            }
        }
    }

    private func move(_ paths: [String], to folder: String) -> Bool {
        let library = model.library
        var moved = false
        for path in paths where library.files[path] != nil {
            model.perform {
                let note = try library.move(path, toFolder: folder)
                if model.selectedNotePath == path { model.selectedNotePath = note.path }
                moved = true
            }
        }
        return moved
    }
}
