import AppIntents
import QuickLook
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
        var title: String {
            switch self {
            case .preview: "Page"
            case .edit: "Source"
            case .split: "Source and Page"
            }
        }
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
    @State private var commentPopover: CommentPopover?
    @State private var focusedComment: UUID?
    @State private var showComments = false
    @State private var showHistory = false
    @State private var viewingVersion: NoteVersion?
    @State private var pageVersion: Date?
    @State private var pendingState: [String: String] = [:]
    @State private var stateTask: Task<Void, Never>?
    @State private var ownStateSave: Date?
    @State private var pageText: String?
    @State private var quickLookURL: URL?

    var body: some View {
        historyLayout
            .navigationTitle(note.title)
            #if os(macOS)
            .navigationSubtitle(note.folder.isEmpty ? note.kind.title : note.folder)
            #else
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
            .userActivity("com.luigiinred.htmlnotes.viewNote") { activity in
                activity.title = note.title
                activity.isEligibleForSearch = false
                activity.appEntityIdentifier = EntityIdentifier(for: NoteEntity.self, identifier: note.path)
            }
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
                // Our own widget saves keep the page as is; any other change reloads it.
                if note.file.modified != ownStateSave, stateTask == nil { pageVersion = nil }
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
            .quickLookPreview($quickLookURL)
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

    private var historyLayout: some View {
        HStack(spacing: 0) {
            Group {
                if let viewingVersion { versionPreview(viewingVersion) } else {
                    content
                        .dropDestination(for: URL.self) { urls, _ in
                            let files = urls.filter(\.isFileURL)
                            guard !files.isEmpty else { return false }
                            attach(files)
                            return true
                        }
                }
            }
            .frame(maxWidth: .infinity)
            if showHistory, sizeClass != .compact {
                Divider()
                VersionHistoryPanel(note: note, selection: $viewingVersion) { closeHistory() }
                    .frame(width: 300)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .sheet(isPresented: Binding(get: { showHistory && sizeClass == .compact }, set: { if !$0 { closeHistory() } })) {
            VersionHistoryPanel(note: note, selection: $viewingVersion) { closeHistory() }
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
    }

    private func versionPreview(_ version: NoteVersion) -> some View {
        let text = model.library.history.text(of: version, path: note.path) ?? ""
        let folder = note.url.deletingLastPathComponent()
        let content: HTMLWebView.Content = note.kind == .html
            ? .html(text, baseURL: folder)
            : .rendered(Markdown.document(text, title: note.title), folder: folder, readAccess: model.library.root)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: version.source.symbol)
                    .font(.title3)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(version.date, format: .dateTime.weekday(.wide).month().day().hour().minute())
                        .font(.headline)
                    Text(version.source.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Back to Current") { viewingVersion = nil }
                Button("Restore") { restore(version) }
                    .buttonStyle(.glassProminent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
            Divider()
            if rendersWebContent {
                HTMLWebView(content: content)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                Color.secondary.opacity(0.08)
            }
        }
    }

    private func closeHistory() {
        withAnimation(.snappy) {
            showHistory = false
            viewingVersion = nil
        }
    }

    private func restore(_ version: NoteVersion) {
        saveNow()
        model.perform {
            try model.library.restore(version, of: note.path)
            viewingVersion = nil
            load()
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

    private var webContent: HTMLWebView.Content {
        switch note.kind {
        case .html: .file(note.url, readAccess: model.library.root, version: pageVersion ?? note.file.modified)
        case .markdown: .rendered(Markdown.document(rendered, title: note.title), folder: note.url.deletingLastPathComponent(), readAccess: model.library.root)
        }
    }

    private var webPreview: some View {
        HTMLWebView(content: webContent, comments: model.library.comments(for: note.path), focusComment: focusedComment,
                    pageContext: model.library.pageContext(for: note.path), editable: note.kind == .html, onOpenFile: openFile) { event in
            switch event {
            case .select, .clear: break
            case .compose(let anchor): commentPopover = CommentPopover(kind: .new(anchor), rect: anchor.rect)
            case .open(let id, let rect): commentPopover = CommentPopover(kind: .thread(id), rect: rect)
            case .state(let id, let json): saveWidgetState(id: id, json: json)
            case .newSubpage: newSubpage()
            case .editText(let target, let html): applyPageEdit { PageEdit.replacingInner(of: target, with: html, in: $0) }
            case .dropFiles(let files, let target, let after): dropFiles(files, near: target, after: after)
            }
        }
        .overlay(alignment: .topLeading) {
            GeometryReader { geometry in
                commentLayer(in: CGRect(origin: .zero, size: geometry.size))
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }

    @ViewBuilder
    private func commentLayer(in bounds: CGRect) -> some View {
        let target = (commentPopover?.rect ?? .zero).intersection(bounds.insetBy(dx: 8, dy: 8))
        let anchor = target.isNull ? CGRect(x: bounds.midX, y: bounds.minY + 40, width: 1, height: 1) : target
        Color.clear
            .frame(width: max(anchor.width, 1), height: max(anchor.height, 1))
            .popover(item: $commentPopover, arrowEdge: .bottom) { _ in
                CommentPopoverView(note: note, popover: $commentPopover)
            }
            .padding(.leading, anchor.minX)
            .padding(.top, anchor.minY)
            .allowsHitTesting(false)
    }

    private func focus(_ id: UUID) {
        focusedComment = id
        Task {
            try? await Task.sleep(for: .seconds(1))
            if focusedComment == id { focusedComment = nil }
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
        if !model.noteBackStack.isEmpty {
            ToolbarItem(placement: .navigation) {
                Button("Back", systemImage: "chevron.backward") {
                    saveNow()
                    model.goBack()
                }
                .help("Back to the note you came from")
            }
        }
        if mode != .preview {
            ToolbarItem(placement: .primaryAction) {
                Button("Done") { mode = .preview }
                    .help("Back to the page")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                showComments = true
            } label: {
                Label(openComments == 0 ? "Comments" : "\(openComments) Comments", systemImage: openComments == 0 ? "text.bubble" : "text.bubble.fill")
                    .overlay(alignment: .topTrailing) {
                        if openComments > 0 {
                            Text("\(openComments)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .background(.orange, in: .capsule)
                                .offset(x: 8, y: -6)
                        }
                    }
            }
            .popover(isPresented: $showComments) {
                CommentListView(note: note, onFocus: focus)
            }
            .help("Comments")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("History", systemImage: "clock.arrow.circlepath") {
                if showHistory { closeHistory() } else {
                    saveNow()
                    withAnimation(.snappy) { showHistory = true }
                }
            }
            .help("Version history")
            Button("Tags", systemImage: "number") { showTags = true }
                .popover(isPresented: $showTags) {
                    TagEditorView(note: note)
                        .presentationCompactAdaptation(.popover)
                }
            subpagesMenu
            Button("Insert File", systemImage: "paperclip") { attaching = true }
                .help("Add an image, PDF, video or any file to this note")
            Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.fill" : "pin") {
                model.library.togglePinned(note.path)
            }
            if note.kind == .html {
                if mode != .preview {
                    SnippetMenu(insert: insertSnippet)
                }
                if TemplateCatalog.shared.themeID(of: text) != nil {
                    NoteStyleMenu(note: note)
                }
            }
            ShareLink(item: note.url)
            Menu("More", systemImage: "ellipsis") {
                Picker("View", selection: $mode) {
                    ForEach(availableModes) { mode in
                        Label(mode.title, systemImage: mode.symbol).tag(mode)
                    }
                }
                .pickerStyle(.inline)
                Divider()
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

    private var subpagesMenu: some View {
        let trail = model.library.trail(of: note.path)
        let subpages = model.library.subpages(of: note.path)
        return Menu {
            if !trail.isEmpty {
                Section("Inside") {
                    ForEach(trail.reversed()) { parent in
                        Button(parent.title, systemImage: "arrow.turn.left.up") { open(parent.path) }
                    }
                }
            }
            if !subpages.isEmpty {
                Section("Subpages") {
                    ForEach(subpages) { page in
                        Button(page.title, systemImage: "doc.text") { open(page.path) }
                    }
                }
            }
            Button("New Subpage", systemImage: "plus", action: newSubpage)
        } label: {
            Label(subpages.isEmpty ? "Subpages" : "\(subpages.count) Subpages", systemImage: "doc.on.doc")
        }
        .help("Pages inside this note")
    }

    private func open(_ path: String) {
        saveNow()
        model.openNote(path)
    }

    private func newSubpage() {
        saveNow()
        model.perform {
            let page = try model.library.createSubpage(of: note.path)
            model.openNote(page.path)
            model.editRequestPath = nil
        }
    }

    /// Links to other notes open them here; links to other files open in Quick Look.
    private func openFile(_ url: URL) {
        let root = model.library.root.standardizedFileURL.path(percentEncoded: false)
        let target = url.standardizedFileURL
        let path = target.path(percentEncoded: false)
        if path.hasPrefix(root), let linked = model.library.note(at: Library.relativePath(of: target, root: model.library.root)) {
            open(linked.path)
        } else if FileManager.default.fileExists(atPath: path) {
            quickLookURL = target
        } else {
            model.library.errorMessage = "That link points to a file that isn't there: \(target.lastPathComponent)"
        }
    }

    private var openComments: Int {
        model.library.comments(for: note.path).filter { !$0.resolved }.count
    }

    private var availableModes: [Mode] {
        sizeClass == .compact ? [.preview, .edit] : Mode.allCases
    }

    private func load() {
        model.library.rememberBaseline(note.path)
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

    private func saveWidgetState(id: String, json: String) {
        guard note.kind == .html else { return }
        pendingState[id] = json
        if pageVersion == nil { pageVersion = note.file.modified }
        stateTask?.cancel()
        stateTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let base = loaded ? text : model.library.content(of: note)
            let updated = WidgetState.merge(pendingState, into: base)
            pendingState = [:]
            model.perform {
                try model.library.save(updated, to: note.path)
                text = updated
                savedText = updated
            }
            ownStateSave = model.library.note(at: note.path)?.modified
            stateTask = nil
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
        if snapshot == pageText { ownStateSave = model.library.note(at: note.path)?.modified }
    }

    /// An edit typed on the page: the page already shows it, so the save must not reload it.
    private func applyPageEdit(_ change: (String) -> String?) {
        guard note.kind == .html else { return }
        if pageVersion == nil { pageVersion = note.file.modified }
        guard let updated = change(text) else {
            // The element couldn't be found in the source; reload to show the file as it is.
            pageVersion = .now
            return
        }
        pageText = updated
        text = updated
    }

    private func dropFiles(_ files: [PageEditor.DroppedFile], near target: PageEdit.Target?, after: Bool) {
        model.perform {
            let fm = FileManager.default
            let staging = fm.temporaryDirectory.appending(path: "dropped-\(UUID().uuidString)", directoryHint: .isDirectory)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: staging) }
            var blocks: [String] = []
            for file in files {
                let url = staging.appending(path: file.name)
                try file.data.write(to: url)
                let path = try model.library.addAttachment(from: url, for: note)
                blocks.append(Embed.html(path: path, name: url.deletingPathExtension().lastPathComponent, size: file.data.count))
            }
            let block = blocks.joined(separator: "\n")
            text = target.flatMap { PageEdit.inserting(block, near: $0, after: after, in: text) } ?? Embed.insert(block, into: text, at: nil)
            saveNow()
            pageVersion = nil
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

    /// Copies files into the note's Attachments folder and shows them in the note.
    private func attach(_ urls: [URL]) {
        model.perform {
            var edit = editing
            var html = text
            let folder = note.url.deletingLastPathComponent()
            var offset: Int? = mode == .preview ? nil : selection.flatMap { selection in
                if case .selection(let range) = selection.indices { return range.lowerBound.utf16Offset(in: text) } else { return nil }
            }
            for url in urls {
                let path = try model.library.addAttachment(from: url, for: note)
                let name = url.deletingPathExtension().lastPathComponent
                let size = (try? folder.appending(path: path).resourceValues(forKeys: [.fileSizeKey]))?.fileSize
                let block = Embed.html(path: path, name: name, size: size)
                switch note.kind {
                case .markdown:
                    if Embed.kind(ofExtension: url.pathExtension) == .image {
                        edit.insertAttachment(name: name, relativePath: path, isImage: true)
                    } else {
                        edit.insertBlock(block)
                    }
                case .html:
                    let before = (html as NSString).length
                    html = Embed.insert(block, into: html, at: offset)
                    if let current = offset { offset = current + (html as NSString).length - before }
                }
            }
            if note.kind == .markdown { apply(edit) } else { text = html }
        }
    }

    private func insertSnippet(_ snippet: NoteSnippet) {
        let length = (text as NSString).length
        var offset: Int?
        if let selection, case .selection(let range) = selection.indices {
            offset = min(range.lowerBound.utf16Offset(in: text), length)
        }
        let result = TemplateCatalog.shared.insert(snippet, into: text, at: offset, themeID: StylePreferences.theme)
        text = result.html
        let cursor = String.Index(utf16Offset: min(result.cursor, (text as NSString).length), in: text)
        selection = TextSelection(insertionPoint: cursor)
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
