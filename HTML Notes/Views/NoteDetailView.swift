import SwiftUI
import UniformTypeIdentifiers

struct NoteDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.rendersWebContent) private var rendersWebContent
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
    @State private var selection: TextSelection?
    @State private var slashRange: NSRange?
    @State private var attaching = false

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
                if model.editRequestPath == note.path {
                    mode = sizeClass == .compact ? .edit : .split
                    model.editRequestPath = nil
                }
            }
            .onChange(of: note.file.modified) {
                if text == savedText { load() }
            }
            .onChange(of: text) { old, new in
                guard loaded else { return }
                if note.kind == .markdown { handleTyping(from: old, to: new) }
                guard new != savedText else { return }
                scheduleSave()
            }
            .fileImporter(isPresented: $attaching, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { attach(urls) }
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
        if !rendersWebContent {
            Color.secondary.opacity(0.08)
        } else {
            webPreview
        }
    }

    @ViewBuilder
    private var webPreview: some View {
        switch note.kind {
        case .html:
            HTMLWebView(content: .file(note.url, readAccess: model.library.root, version: note.file.modified))
                .ignoresSafeArea(edges: .bottom)
        case .markdown:
            HTMLWebView(content: .rendered(Markdown.document(rendered, title: note.title), folder: note.url.deletingLastPathComponent(), readAccess: model.library.root))
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var editor: some View {
        TextEditor(text: $text, selection: $selection)
            .font(note.kind == .markdown ? .body : .system(.body, design: .monospaced))
            .autocorrectionDisabled(note.kind == .html)
            #if os(iOS)
            .textInputAutocapitalization(note.kind == .html ? .never : .sentences)
            #endif
            .scrollContentBackground(.hidden)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .contentMargins(.vertical, 12, for: .scrollContent)
            #if os(macOS)
            .padding(.horizontal, 12)
            #endif
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if note.kind == .markdown {
                        MarkdownToolbar(perform: perform)
                        if slashRange != nil {
                            SlashCommandPalette(perform: perform) { slashRange = nil }
                                .padding(.bottom, 6)
                                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                        }
                    }
                    tagRow
                }
                .animation(.snappy(duration: 0.2), value: slashRange != nil)
            }
    }

    @ViewBuilder
    private var tagRow: some View {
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

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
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

    // MARK: Formatting

    private var editing: MarkdownEditing {
        let length = (text as NSString).length
        guard let selection, case .selection(let range) = selection.indices else { return MarkdownEditing(text: text, selection: length..<length) }
        let lower = min(range.lowerBound.utf16Offset(in: text), length)
        let upper = min(max(range.upperBound.utf16Offset(in: text), lower), length)
        return MarkdownEditing(text: text, selection: lower..<upper)
    }

    private func apply(_ edit: MarkdownEditing) {
        text = edit.text
        let lower = String.Index(utf16Offset: edit.selection.lowerBound, in: text)
        let upper = String.Index(utf16Offset: edit.selection.upperBound, in: text)
        selection = lower == upper ? TextSelection(insertionPoint: lower) : TextSelection(range: lower..<upper)
    }

    private func perform(_ action: MarkdownToolbar.Action) {
        var edit = editing
        if let slash = slashRange {
            edit.text = (edit.text as NSString).replacingCharacters(in: slash, with: "")
            edit.selection = slash.location..<slash.location
            slashRange = nil
        }
        switch action {
        case .line(let style): edit.setLineStyle(style)
        case .inline(let style): edit.toggle(style)
        case .block(let block): edit.insert(block)
        case .toggleCheckbox: edit.toggleCheckbox()
        case .attach:
            apply(edit)
            attaching = true
            return
        }
        apply(edit)
    }

    /// The cursor after a one-character insertion, found by diffing, since the selection can lag the text.
    private static func insertionPoint(from old: String, to new: String) -> Int? {
        let a = Array(old.utf16), b = Array(new.utf16)
        guard b.count == a.count + 1 else { return nil }
        var i = 0
        while i < a.count, a[i] == b[i] { i += 1 }
        return i + 1
    }

    private func handleTyping(from old: String, to new: String) {
        if slashRange != nil { slashRange = nil }
        guard let point = Self.insertionPoint(from: old, to: new) else { return }
        var edit = MarkdownEditing(text: new, selection: point..<point)
        if edit.continueList(after: old) {
            apply(edit)
        } else if let slash = edit.slashCommandRange(after: old) {
            slashRange = slash
        }
    }

    private func attach(_ urls: [URL]) {
        var edit = editing
        model.perform {
            for url in urls {
                let path = try model.library.addAttachment(from: url, for: note)
                let isImage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
                edit.insertAttachment(name: url.deletingPathExtension().lastPathComponent, relativePath: path, isImage: isImage)
            }
            apply(edit)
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
