import SwiftUI

struct NoteListView: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @Environment(AppModel.self) private var model
    @AppStorage("noteGrouping") private var grouping: NoteGrouping = .date
    @AppStorage("noteSort") private var sort: NoteSort = .modified
    @State private var query = ""
    @State private var importing = false
    @FocusState private var searchFocused: Bool

    private var scope: SidebarItem { model.sidebarSelection ?? .all }

    private var sections: [NoteSection] {
        let scoped = model.library.notes(in: scope)
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            return NoteSection.sections(for: scoped, grouping: grouping, sort: sort)
        }
        let results = NoteSearch.search(query, in: scoped)
        return results.isEmpty ? [] : [NoteSection(title: "\(results.count) Results", notes: results)]
    }

    var body: some View {
        if case .examples(let set) = scope {
            ExampleListView(set: set)
        } else if scope == .openItems {
            OpenItemsView()
        } else {
            notesList
        }
    }

    private var notesList: some View {
        @Bindable var model = model
        let sections = sections
        return List(selection: $model.selectedNotePath) {
            #if os(macOS)
            searchField
                .listRowSeparator(.hidden)
                .selectionDisabled()
            #endif
            ForEach(sections) { section in
                Section(section.title) {
                    ForEach(section.notes) { note in
                        NoteRow(note: note, showsFolder: showsFolder(for: note))
                            .tag(note.path)
                            .draggable(note.path)
                            .contextMenu { NoteActionsMenu(note: note) }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash", role: .destructive) { model.delete(note.path) }
                                Menu("More", systemImage: "ellipsis.circle") { NoteActionsMenu(note: note) }
                                    .tint(.gray)
                            }
                            .swipeActions(edge: .leading) {
                                Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") {
                                    model.library.togglePinned(note.path)
                                }
                                .tint(.orange)
                            }
                    }
                }
            }
        }
        #if os(macOS)
        .listStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        #endif
        .overlay {
            if sections.isEmpty {
                Group {
                if !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if model.library.hasLoaded {
                    ContentUnavailableView {
                        Label("No Notes", systemImage: "doc.richtext")
                    } description: {
                        Text("Create a note, or drop HTML, Markdown, or text files here.")
                    } actions: {
                        Button("New Note") { model.createNote(.html) }
                            .buttonStyle(.glassProminent)
                    }
                } else {
                    ProgressView()
                }
                }
                #if os(macOS)
                .padding(.top, 48)
                #endif
            }
        }
        .navigationTitle(model.library.title(for: scope))
        .refreshable { await model.refreshNow() }
        #if os(iOS)
        .modifier(ListSearch(query: $query, focused: $searchFocused, compact: sizeClass == .compact))
        #endif
        .toolbar { toolbar }
        .fileImporter(isPresented: $importing, allowedContentTypes: NoteKind.importableTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.importFiles(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { $0.isFileURL && NoteKind(pathExtension: $0.pathExtension) != nil }
            guard !files.isEmpty else { return false }
            model.importFiles(files)
            return true
        }
    }

    #if os(macOS)
    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onExitCommand { query = ""; searchFocused = false }
            if !query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 8))
        .overlay(alignment: .trailing) {
            AgentButton()
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .offset(x: 30)
        }
        .padding(.trailing, 30)
        .background {
            Button("Find") { searchFocused = true }
                .keyboardShortcut("f")
                .hidden()
        }
    }
    #endif

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("HTML Page", systemImage: NoteKind.html.symbol) { model.createNote(.html) }
                Button("Markdown Note", systemImage: NoteKind.markdown.symbol) { model.createNote(.markdown) }
                Button("From Template…", systemImage: "square.grid.2x2") { model.showTemplates = true }
                Divider()
                Button("Import Files…", systemImage: "square.and.arrow.down") { importing = true }
            } label: {
                Label("New Note", systemImage: "square.and.pencil")
            } primaryAction: {
                model.createNote(.html)
            }
        }
        ToolbarItem(placement: .secondaryAction) {
            Menu("View Options", systemImage: "line.3.horizontal.decrease") {
                Picker("Group By", selection: $grouping) {
                    ForEach(NoteGrouping.allCases) { Text($0.title).tag($0) }
                }
                Picker("Sort By", selection: $sort) {
                    ForEach(NoteSort.allCases) { Text($0.title).tag($0) }
                }
            }
        }
        #if !os(macOS)
        ToolbarItem(placement: .secondaryAction) {
            Button("Quick Open", systemImage: "command") { model.showQuickOpen = true }
        }
        #endif
    }

    private func showsFolder(for note: Note) -> Bool {
        switch scope {
        case .folder(let path): note.folder != path
        default: grouping != .folder && !note.folder.isEmpty
        }
    }
}

struct NoteRow: View {
    let note: Note
    var showsFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(note.title)
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if note.pinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Pinned")
                }
            }
            HStack(spacing: 6) {
                Text(NoteDate.short(note.modified))
                    .monospacedDigit()
                Text(note.excerpt.isEmpty ? "No additional text" : note.excerpt)
                    .lineLimit(1)
                    .foregroundStyle(.tertiary)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Label(note.kind.title, systemImage: note.kind.symbol)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.tint)
                if showsFolder {
                    Label(note.folder, systemImage: "folder")
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}

struct NoteActionsMenu: View {
    @Environment(AppModel.self) private var model
    let note: Note

    var body: some View {
        let library = model.library
        Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") {
            library.togglePinned(note.path)
        }
        Menu("Move To", systemImage: "folder") {
            Button("Library") { move(to: "") }
            ForEach(library.folders, id: \.self) { folder in
                Button(folder) { move(to: folder) }
                    .disabled(folder == note.folder)
            }
        }
        if !library.metadata.collections.isEmpty {
            Menu("Collections", systemImage: "square.stack.3d.up") {
                ForEach(library.metadata.collections) { collection in
                    Toggle(collection.name, isOn: Binding(
                        get: { note.meta.collectionIDs.contains(collection.id) },
                        set: { _ in library.toggle(collection.id, for: note.path) }
                    ))
                }
            }
        }
        ShareLink(item: note.url)
        #if os(macOS)
        Button("Show in Finder", systemImage: "folder") { Platform.reveal(note.url) }
        if note.kind == .html {
            Button("Open in Browser", systemImage: "safari") { Platform.open(note.url) }
        }
        #endif
        Button("Copy Path", systemImage: "doc.on.doc") { Platform.copy(note.url.path(percentEncoded: false)) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { model.delete(note.path) }
    }

    private func move(to folder: String) {
        model.perform {
            let moved = try model.library.move(note.path, toFolder: folder)
            if model.selectedNotePath == note.path { model.selectedNotePath = moved.path }
        }
    }
}

#if os(iOS)
/// On iPhone the search bar sits at the bottom, leaving room on its right for the floating agent button.
private struct ListSearch: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var query: String
    var focused: FocusState<Bool>.Binding
    let compact: Bool

    func body(content: Content) -> some View {
        if compact {
            content
                .safeAreaInset(edge: .bottom, spacing: 0) { bar }
                .onChange(of: focused.wrappedValue) { _, isFocused in
                    withAnimation(.snappy) { model.isSearchingList = isFocused }
                }
                .onDisappear { model.isSearchingList = false }
        } else {
            content.searchable(text: $query, prompt: "Search")
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $query)
                .focused(focused)
                .submitLabel(.search)
            if !query.isEmpty || focused.wrappedValue {
                Button("Cancel", systemImage: "xmark.circle.fill") {
                    query = ""
                    focused.wrappedValue = false
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.leading, 20)
        .padding(.trailing, model.isSearchingList ? 20 : 20 + 56 + 12)
        .padding(.bottom, 8)
    }
}
#endif
