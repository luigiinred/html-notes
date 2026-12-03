import SwiftUI

struct NoteDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    let note: Note
    var initialMode: Mode?

    enum Mode: String, CaseIterable, Identifiable {
        case preview, edit, split
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .preview: "eye"
            case .edit: "pencil"
            case .split: "rectangle.split.2x1"
            }
        }
    }

    @State private var mode: Mode = .preview
    @State private var text = ""
    @State private var savedText = ""
    @State private var rendered = ""
    @State private var loaded = false
    @State private var saveTask: Task<Void, Never>?
    @State private var showTags = false
    @State private var renaming = false
    @State private var renameText = ""
    @State private var confirmDelete = false

    var body: some View {
        content
            .navigationTitle(note.title)
            #if os(macOS)
            .navigationSubtitle(note.folder.isEmpty ? note.kind.title : note.folder)
            #else
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
            .task {
                load()
                if let initialMode { mode = initialMode }
                if note.kind == .text || model.editRequestPath == note.path {
                    mode = note.kind == .text ? .edit : (sizeClass == .compact ? .edit : .split)
                    model.editRequestPath = nil
                }
            }
            .onChange(of: note.file.modified) {
                if text == savedText { load() }
            }
            .onChange(of: text) {
                guard loaded, text != savedText else { return }
                scheduleSave()
            }
            .onDisappear(perform: saveNow)
            .alert("Rename Note", isPresented: $renaming) {
                TextField("Title", text: $renameText)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { rename() }
            }
            .confirmationDialog("Delete “\(note.title)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Note", role: .destructive) { model.delete(note.path) }
            } message: {
                Text("The file is moved to the Trash where the provider supports it.")
            }
    }

    @ViewBuilder
    private var content: some View {
        if !loaded {
            ProgressView()
        } else if note.kind == .text {
            editor
        } else {
            switch mode {
            case .preview: preview
            case .edit: editor
            case .split:
                HStack(spacing: 0) {
                    editor.frame(maxWidth: .infinity)
                    Divider()
                    preview.frame(maxWidth: .infinity)
                }
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch note.kind {
        case .html:
            HTMLWebView(content: .file(note.url, readAccess: model.library.root, version: note.file.modified))
                .ignoresSafeArea(edges: .bottom)
        case .markdown:
            HTMLWebView(content: .html(Markdown.document(rendered, title: note.title), baseURL: note.url.deletingLastPathComponent()))
                .ignoresSafeArea(edges: .bottom)
        case .text:
            EmptyView()
        }
    }

    private var editor: some View {
        TextEditor(text: $text)
            .font(note.kind == .text ? .body : .system(.body, design: .monospaced))
            .autocorrectionDisabled(note.kind == .html)
            #if os(iOS)
            .textInputAutocapitalization(note.kind == .html ? .never : .sentences)
            #endif
            .scrollContentBackground(.hidden)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .contentMargins(.vertical, 12, for: .scrollContent)
            .safeAreaInset(edge: .top, spacing: 0) {
                if !note.tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(note.tags, id: \.self) { TagChip(tag: $0) }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    }
                }
            }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if note.kind != .text {
            ToolbarItem(placement: .principal) {
                Picker("Mode", selection: $mode) {
                    ForEach(availableModes) { mode in
                        Label(mode.title, systemImage: mode.symbol).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
                .fixedSize()
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Tags", systemImage: "number") { showTags = true }
                .popover(isPresented: $showTags) {
                    TagEditorView(note: note)
                        .presentationCompactAdaptation(.popover)
                }
            Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.fill" : "pin") {
                model.library.togglePinned(note.path)
            }
            ShareLink(item: note.url)
            Menu("More", systemImage: "ellipsis") {
                Button("Rename…", systemImage: "pencil") {
                    renameText = note.title
                    renaming = true
                }
                #if os(macOS)
                if let id = note.file.appleNotesID {
                    Button("Update from Apple Notes", systemImage: "arrow.clockwise") {
                        model.perform { try model.library.refreshAppleNote(note) }
                    }
                    Button("Open in Apple Notes", systemImage: "note.text") { AppleNotesBridge.show(id) }
                    Divider()
                }
                #endif
                NoteActionsMenu(note: note)
            }
        }
    }

    private var availableModes: [Mode] {
        sizeClass == .compact ? [.preview, .edit] : Mode.allCases
    }

    private func load() {
        let current = model.library.content(of: note)
        text = current
        savedText = current
        rendered = current
        loaded = true
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    private func saveNow() {
        saveTask?.cancel()
        guard loaded, text != savedText else { return }
        let snapshot = text
        model.perform {
            try model.library.save(snapshot, to: note.path)
            savedText = snapshot
            rendered = snapshot
        }
    }

    private func rename() {
        saveNow()
        let title = renameText.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        model.perform {
            let renamed = try model.library.rename(note.path, to: title)
            model.selectedNotePath = renamed.path
        }
    }
}

struct TagEditorView: View {
    @Environment(AppModel.self) private var model
    let note: Note
    @State private var draft = ""

    var body: some View {
        let library = model.library
        let current = library.note(at: note.path) ?? note
        let suggestions = library.allTags.map(\.tag)
            .filter { !current.tags.contains($0) && (draft.isEmpty || $0.hasPrefix(NoteParser.normalizeTag(draft))) }
            .prefix(10)

        VStack(alignment: .leading, spacing: 14) {
            Text("Tags").font(.headline)
            if current.tags.isEmpty {
                Text("No tags yet.").foregroundStyle(.secondary)
            } else {
                ChipFlow {
                    ForEach(current.tags, id: \.self) { tag in
                        TagChip(tag: tag, onRemove: current.meta.tags.contains(tag) ? {
                            library.setTags(current.meta.tags.filter { $0 != tag }, for: note.path)
                        } : nil)
                    }
                }
            }
            HStack {
                TextField("Add a tag", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                Button("Add", action: add)
                    .buttonStyle(.glassProminent)
                    .disabled(NoteParser.normalizeTag(draft).isEmpty)
            }
            if !suggestions.isEmpty {
                ChipFlow {
                    ForEach(Array(suggestions), id: \.self) { tag in
                        Button("#\(tag)") { add(tag) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
            if !current.file.fileTags.isEmpty {
                Text("Tags written inside the file, like `<meta name=\"tags\">` or `#hashtags`, change when you edit the file.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(minWidth: 300, idealWidth: 340)
    }

    private func add() { add(draft) }

    private func add(_ tag: String) {
        let normalized = NoteParser.normalizeTag(tag)
        guard !normalized.isEmpty, let current = model.library.note(at: note.path) else { return }
        model.library.setTags(current.meta.tags + [normalized], for: note.path)
        draft = ""
    }
}
