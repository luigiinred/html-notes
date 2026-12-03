import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var prompt: NamePrompt?
    @State private var promptText = ""
    @State private var folderToDelete: String?

    private enum NamePrompt: Identifiable {
        case newFolder(parent: String)
        case renameFolder(String)
        case newCollection
        case renameCollection(UUID)

        var id: String {
            switch self {
            case .newFolder(let parent): "new-folder-\(parent)"
            case .renameFolder(let path): "rename-folder-\(path)"
            case .newCollection: "new-collection"
            case .renameCollection(let id): "rename-collection-\(id)"
            }
        }

        var title: String {
            switch self {
            case .newFolder: "New Folder"
            case .renameFolder: "Rename Folder"
            case .newCollection: "New Collection"
            case .renameCollection: "Rename Collection"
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

            Section {
                ForEach(library.metadata.collections) { collection in
                    row(.collection(collection.id), collection.name, collection.symbol, count: library.notes(in: .collection(collection.id)).count)
                        .dropDestination(for: String.self) { paths, _ in
                            paths.forEach { library.add($0, to: collection.id) }
                            return true
                        }
                        .contextMenu {
                            Button("Rename…", systemImage: "pencil") { ask(.renameCollection(collection.id), prefill: collection.name) }
                            Button("Delete Collection", systemImage: "trash", role: .destructive) {
                                if model.sidebarSelection == .collection(collection.id) { model.sidebarSelection = .all }
                                library.deleteCollection(collection.id)
                            }
                        }
                }
            } header: {
                header("Collections") { ask(.newCollection) }
            }

            Section {
                OutlineGroup(FolderNode.tree(from: library.folders), children: \.children) { node in
                    if let page = library.page(forFolder: node.path) {
                        Label(page.title, systemImage: page.kind == .html ? "doc.richtext" : "doc.text")
                            .badge(library.subpages(of: page.path).count)
                            .tag(SidebarItem.folder(node.path))
                            .dropDestination(for: String.self) { paths, _ in move(paths, to: node.path) }
                            .contextMenu {
                                Button("New Subpage", systemImage: "doc.badge.plus") {
                                    model.perform {
                                        let subpage = try library.createSubpage(of: page.path)
                                        model.sidebarSelection = .folder(node.path)
                                        model.openNote(subpage.path)
                                    }
                                }
                                Divider()
                                NoteActionsMenu(note: page)
                            }
                    } else {
                        Label(node.name, systemImage: "folder")
                            .tag(SidebarItem.folder(node.path))
                            .dropDestination(for: String.self) { paths, _ in move(paths, to: node.path) }
                            .contextMenu {
                                Button("New Subfolder…", systemImage: "folder.badge.plus") { ask(.newFolder(parent: node.path)) }
                                Button("Rename…", systemImage: "pencil") { ask(.renameFolder(node.path), prefill: node.name) }
                                Button("Delete Folder…", systemImage: "trash", role: .destructive) { folderToDelete = node.path }
                            }
                    }
                }
            } header: {
                header("Folders") { ask(.newFolder(parent: "")) }
            }

            let tags = library.allTags
            if !tags.isEmpty {
                Section("Tags") {
                    ForEach(tags, id: \.tag) { item in
                        row(.tag(item.tag), item.tag, "number", count: item.count)
                    }
                }
            }

            Section("Types") {
                ForEach(NoteKind.allCases) { kind in
                    row(.kind(kind), kind.title, kind.symbol, count: library.notes(in: .kind(kind)).count)
                }
            }

            #if DEBUG
            Section("Examples") {
                ForEach(ExampleSet.allCases, id: \.self) { set in
                    row(.examples(set), set.title, set.symbol, count: ExampleCatalog.items(in: set).count)
                }
            }
            #endif
        }
        .navigationTitle("HTML Notes")
        #if os(macOS)
        .navigationSplitViewColumnWidth(min: 210, ideal: 240)
        #endif
        .onChange(of: model.sidebarSelection) {
            if case .folder(let path) = model.sidebarSelection, let page = library.page(forFolder: path) {
                model.selectedNotePath = page.path
            }
        }
        .toolbar {
            #if !os(macOS)
            ToolbarItem(placement: .topBarLeading) {
                Button("Settings", systemImage: "gearshape") { model.showSettings = true }
            }
            #endif
            ToolbarItem(placement: .primaryAction) {
                Menu("Add", systemImage: "plus") {
                    Button("New Folder", systemImage: "folder.badge.plus") { ask(.newFolder(parent: model.currentFolder)) }
                    Button("New Collection", systemImage: "square.stack.3d.up.badge.automatic") { ask(.newCollection) }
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
        case .newCollection:
            let collection = library.createCollection(named: name)
            model.sidebarSelection = .collection(collection.id)
        case .renameCollection(let id):
            library.renameCollection(id, to: name)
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
