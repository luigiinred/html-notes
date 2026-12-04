import SwiftUI

/// The one navigation column: the library as a tree of pages, with search, pinned and recent notes.
struct SidebarView: View {
    #if os(iOS)
    #endif
    @Environment(AppModel.self) private var model
    @State private var prompt: NamePrompt?
    @State private var promptText = ""
    @State private var folderToDelete: String?
    @State private var importing = false
    @State private var expanded: Set<String> = []
    @FocusState private var searchFocused: Bool
    @AppStorage("sidebar.libraryExpanded") private var libraryExpanded = true
    @AppStorage("sidebar.pinnedExpanded") private var pinnedExpanded = true
    @AppStorage("sidebar.sharedExpanded") private var sharedExpanded = true
    @AppStorage("sidebar.recentsOpen") private var recentsExpanded = true
    @AppStorage("sidebar.examplesExpanded") private var examplesExpanded = false
    @AppStorage("sidebar.projectsExpanded") private var projectsExpanded = true
    @AppStorage("sidebar.tagsExpanded") private var tagsExpanded = false

    private enum NamePrompt: Identifiable {
        case newFolder(parent: String)
        case renameFolder(String)
        case newProject

        var id: String {
            switch self {
            case .newFolder(let parent): "new-folder-\(parent)"
            case .renameFolder(let path): "rename-folder-\(path)"
            case .newProject: "new-project"
            }
        }

        var title: String {
            switch self {
            case .newFolder: "New Folder"
            case .renameFolder: "Rename Folder"
            case .newProject: "New Project"
            }
        }
    }

    var body: some View {
        @Bindable var model = model
        let library = model.library
        let trail = ancestors(of: model.selectedNotePath)
        List(selection: $model.sidebarSelection) {
            if showsTopSearch {
                searchField
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
            }
            if !model.libraryQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                let results = NoteSearch.search(model.libraryQuery, in: library.notes)
                Section(results.isEmpty ? "No Results" : "\(results.count) Results") {
                    ForEach(results) { note in
                        noteRow(note, tag: model.treeItem(for: note.path), subtitle: note.folder)
                    }
                }
            } else {
                let pinned = library.notes(in: .pinned)
                if !pinned.isEmpty {
                    Section("Pinned", isExpanded: $pinnedExpanded) {
                        ForEach(pinned) { noteRow($0, tag: .pinnedNote($0.path), subtitle: $0.folder) }
                    }
                }
                let recent = library.notes.sorted { ($0.modified, $1.path) > ($1.modified, $0.path) }.prefix(5)
                if !recent.isEmpty {
                    Section("Recents", isExpanded: $recentsExpanded) {
                        ForEach(recent) { noteRow($0, tag: .recentNote($0.path), subtitle: $0.folder) }
                        row(.openItems, "Open Items", "checklist", count: library.openItems.count)
                    }
                }
                projectsSection
                if !model.cloud.folders.isEmpty {
                    Section("Shared", isExpanded: $sharedExpanded) {
                        ForEach(model.cloud.folders) { folder in
                            Button { model.sidebarSelection = .folder(folder.path) } label: { SharedFolderRow(folder: folder) }
                                .buttonStyle(.plain)
                                .contextMenu { ShareFolderButton(path: folder.path) }
                        }
                    }
                }
                Section(isExpanded: $libraryExpanded) {
                    TreeRows(nodes: library.tree(), expanded: $expanded, trail: trail) { node in AnyView(treeRow(node, onTrail: trail.contains(node.id))) }
                } header: {
                    header("Library") { ask(.newFolder(parent: "")) }
                }
                .dropDestination(for: String.self) { paths, _ in move(paths, to: "") }
                tagsSection
                #if DEBUG
                Section("Examples", isExpanded: $examplesExpanded) {
                    ForEach(ExampleSet.allCases, id: \.self) { set in
                        row(.examples(set), set.title, set.symbol, count: ExampleCatalog.items(in: set).count)
                    }
                }
                #endif
            }
        }
        .refreshable { await model.refreshNow() }
        #if os(iOS)
        .modifier(SidebarSearch())
        #endif
        .onChange(of: model.selectedNotePath, initial: true) { _, path in
            guard let path else { return }
            expanded.formUnion(ancestors(of: path))
            if model.sidebarSelection?.notePath(in: library) != path { model.sidebarSelection = model.treeItem(for: path) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: NoteKind.importableTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.importFiles(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { $0.isFileURL && NoteKind(pathExtension: $0.pathExtension) != nil }
            guard !files.isEmpty else { return false }
            model.importFiles(files)
            return true
        }
        .navigationTitle("Leaf Notes")
        .onChange(of: model.sidebarSelection) {
            if let path = model.sidebarSelection?.notePath(in: library), path != model.selectedNotePath { model.selectedNotePath = path }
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
            #if !os(macOS)
            ToolbarItem(placement: .secondaryAction) {
                Button("Quick Open", systemImage: "command") { model.showQuickOpen = true }
            }
            #endif
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("HTML Page", systemImage: NoteKind.html.symbol) { model.createNote(.html) }
                    Button("Markdown Note", systemImage: NoteKind.markdown.symbol) { model.createNote(.markdown) }
                    Button("From Template…", systemImage: "square.grid.2x2") { model.showTemplates = true }
                    Divider()
                    Button("New Folder", systemImage: "folder.badge.plus") { ask(.newFolder(parent: model.currentFolder)) }
                    Button("New Project…", systemImage: "shippingbox") { ask(.newProject) }
                    Button("Import Files…", systemImage: "square.and.arrow.down") { importing = true }
                    #if os(macOS)
                    Button("Import from Apple Notes…", systemImage: "note.text") { model.showAppleNotesImport = true }
                    #endif
                } label: {
                    Label("New Note", systemImage: "square.and.pencil")
                } primaryAction: {
                    model.createNote(.html)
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
                    model.sidebarSelection = nil
                }
            }
        }
    }

    @ViewBuilder
    private func treeRow(_ node: LibraryNode, onTrail: Bool) -> some View {
        let library = model.library
        if let note = node.note, case .folder(let path) = node.item {
            pageLabel(note.title, note: note, onTrail: onTrail, children: node.children?.count ?? 0)
                .tag(node.item)
                .draggable(note.path)
                .dropDestination(for: String.self) { paths, _ in move(paths, to: path) }
                .contextMenu {
                    Button("New Subpage", systemImage: "doc.badge.plus") { newSubpage(of: note, folder: path) }
                    Divider()
                    NoteActionsMenu(note: note)
                }
        } else if let note = node.note {
            pageLabel(note.title, note: note, onTrail: false, children: 0)
                .tag(node.item)
                .draggable(note.path)
                .contextMenu {
                    Button("New Subpage", systemImage: "doc.badge.plus") { newSubpage(of: note, folder: Library.subpageFolder(of: note.path)) }
                    Divider()
                    NoteActionsMenu(note: note)
                }
        } else if case .folder(let path) = node.item {
            Label {
                Text(node.name).fontWeight(onTrail ? .semibold : nil)
            } icon: {
                Image(systemName: model.cloud.isShared(path) ? "person.2.fill" : onTrail ? "folder.fill" : "folder")
                    .foregroundStyle(onTrail || model.cloud.isShared(path) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
            .badge(library.notes(in: .folder(path)).count)
            .tag(node.item)
            .dropDestination(for: String.self) { paths, _ in move(paths, to: path) }
            .contextMenu {
                Button("New Subfolder…", systemImage: "folder.badge.plus") { ask(.newFolder(parent: path)) }
                ShareFolderButton(path: path)
                Button("Rename…", systemImage: "pencil") { ask(.renameFolder(path), prefill: node.name) }
                Button("Delete Folder…", systemImage: "trash", role: .destructive) { folderToDelete = path }
            }
        }
    }

    /// A page's row; pages above the open note are tinted so the path to it stands out.
    private func pageLabel(_ title: String, note: Note, onTrail: Bool, children: Int) -> some View {
        Label {
            HStack(spacing: HN.Space.xs) {
                Text(title).fontWeight(onTrail ? .semibold : nil).lineLimit(1)
                if note.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange) }
            }
        } icon: {
            Image(systemName: note.isProject ? "shippingbox.fill" : children > 0 ? (note.kind == .html ? "doc.richtext.fill" : "doc.text.fill") : note.kind.symbol)
                .foregroundStyle(onTrail ? AnyShapeStyle(.tint) : children > 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
        }
        .badge(children)
    }

    private func noteRow(_ note: Note, tag: SidebarItem, subtitle: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(note.title).lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        } icon: {
            Image(systemName: note.kind.symbol).foregroundStyle(.secondary)
        }
        .tag(tag)
        .draggable(note.path)
        .contextMenu { NoteActionsMenu(note: note) }
    }

    /// Tree ids of the folders and pages above a note.
    private func ancestors(of path: String?) -> Set<String> {
        guard let path else { return [] }
        let parts = path.split(separator: "/").dropLast()
        var result: Set<String> = []
        var folder = ""
        for part in parts {
            folder = folder.isEmpty ? String(part) : folder + "/" + part
            result.insert("folder:" + folder)
        }
        return result
    }

    /// Mac and iPad search at the top of the list; iPhone searches from the bottom dock.
    private var showsTopSearch: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom != .phone
        #else
        true
        #endif
    }

    private var searchField: some View {
        @Bindable var model = model
        return HStack(spacing: HN.Space.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $model.libraryQuery)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                #if os(macOS)
                .onExitCommand { model.libraryQuery = ""; searchFocused = false }
                #endif
            if !model.libraryQuery.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { model.libraryQuery = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, HN.Space.s)
        .padding(.vertical, HN.Space.xs)
        .background(HN.fill, in: .rect(cornerRadius: HN.Radius.small))
        .background {
            Button("Find") { searchFocused = true }
                .keyboardShortcut("f")
                .hidden()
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

    /// A project's row: its status beside the title, opening the project page.
    private func projectRow(_ note: Note) -> some View {
        let status = note.file.projectStatus ?? "active"
        return Button { model.show(note.path) } label: {
            Label {
                HStack(spacing: HN.Space.xs) {
                    Text(note.title).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(status.capitalized)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(status == "active" ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
            } icon: {
                Image(systemName: status == "done" ? "checkmark.seal" : "shippingbox").foregroundStyle(.tint)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(LibraryActions.projectStatuses, id: \.self) { option in
                Button(option.capitalized) { [library = model.library] in model.perform { _ = try LibraryActions.setProjectStatus(note.path, option, in: library) } }
                    .disabled(option == status)
            }
            Divider()
            NoteActionsMenu(note: note)
        }
    }

    @ViewBuilder
    private var projectsSection: some View {
        let projects = Self.projects(in: model.library.notes)
        if !projects.isEmpty {
            Section(isExpanded: $projectsExpanded) {
                ForEach(projects) { projectRow($0) }
            } header: {
                header("Projects") { ask(.newProject) }
            }
        }
    }

    @ViewBuilder
    private var tagsSection: some View {
        let tags: [TagCount] = Self.tagCounts(model.library.notes)
        if !tags.isEmpty {
            Section("Tags", isExpanded: $tagsExpanded) {
                ForEach(tags) { tag in row(.tag(tag.tag), "#" + tag.tag, "number", count: tag.count) }
            }
        }
    }

    struct TagCount: Identifiable, Equatable {
        let tag: String
        let count: Int
        var id: String { tag }
    }

    static func statusOrder(_ status: String?) -> Int {
        LibraryActions.projectStatuses.firstIndex(of: status ?? "active") ?? LibraryActions.projectStatuses.count
    }

    static func projects(in notes: [Note]) -> [Note] {
        notes.filter(\.isProject).sorted { first, second in
            let a = (statusOrder(first.file.projectStatus), first.title.localizedLowercase)
            let b = (statusOrder(second.file.projectStatus), second.title.localizedLowercase)
            return a < b
        }
    }

    static func tagCounts(_ notes: [Note]) -> [TagCount] {
        var counts: [String: Int] = [:]
        for note in notes { for tag in note.tags { counts[tag, default: 0] += 1 } }
        return counts.map { TagCount(tag: $0.key, count: $0.value) }.sorted { ($1.count, $0.tag) < ($0.count, $1.tag) }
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
        case .newProject:
            model.perform {
                let note = try LibraryActions.createProject(name, in: library)
                model.show(note.path)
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

/// Folders and pages, nested; the ones above the open note open themselves.
private struct TreeRows: View {
    let nodes: [LibraryNode]
    @Binding var expanded: Set<String>
    let trail: Set<String>
    let row: (LibraryNode) -> AnyView

    var body: some View {
        ForEach(nodes) { node in
            if let children = node.children {
                DisclosureGroup(isExpanded: Binding(
                    get: { expanded.contains(node.id) },
                    set: { if $0 { expanded.insert(node.id) } else { expanded.remove(node.id) } }
                )) {
                    TreeRows(nodes: children, expanded: $expanded, trail: trail, row: row)
                } label: {
                    row(node)
                }
            } else {
                row(node)
            }
        }
    }
}

#if os(iOS)
/// On iPhone the search field lives in the bottom dock beside ✨; on iPad it sits at the top of the sidebar.
private struct SidebarSearch: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        // The sidebar column reads as compact on iPad too, so check the device.
        if UIDevice.current.userInterfaceIdiom == .phone {
            content
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: 76) }
                .onAppear { model.dockShowsSearch = true }
                .onDisappear { model.dockShowsSearch = false }
        } else {
            content
        }
    }
}
#endif
