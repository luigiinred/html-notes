import PhotosUI
import SwiftUI

/// The pull-out chat beside a note: it sees the open note and can search and edit the whole library.
struct AgentPanel: View {
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    @State private var detachedPath: String?
    @State private var images: [Data] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var pickingPhotos = false
    @State private var pickingFiles = false
    @FocusState private var focused: Bool
    @AppStorage("settingsPane") private var settingsPane = SettingsPane.library
    #if os(macOS)
    @Environment(\.openSettings) private var openSettingsWindow
    #endif

    private var agent: AgentChat { model.agent }
    private var note: Note? { model.selectedNotePath.flatMap(model.library.note(at:)) }
    private var attached: Note? { note.flatMap { $0.path == detachedPath ? nil : $0 } }

    var body: some View {
        VStack(spacing: 0) {
            #if os(macOS)
            header
            Divider()
            #endif
            transcript
            composer
        }
        #if os(iOS)
        .ignoresSafeArea(.container, edges: .bottom)
        #endif
        .onAppear { focused = true }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Agent")
                .font(.headline)
            Spacer()
            Button("New Chat", systemImage: "square.and.pencil") { agent.reset() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(agent.items.isEmpty && !agent.isRunning)
                .help("New chat")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func openSettings(_ pane: SettingsPane) {
        settingsPane = pane
        #if os(macOS)
        openSettingsWindow()
        #else
        model.showSettings = true
        #endif
    }

    private var agentLabel: String {
        let model = agent.engine.modelChoices.first { $0.id == agent.model }?.title
        return model.map { "\(agent.engine.title) · \($0)" } ?? agent.engine.title
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    if agent.items.isEmpty { emptyState }
                    ForEach(AgentTurn.turns(from: agent.items)) { turn in
                        AgentTurnView(
                            turn: turn,
                            finished: agent.turnEnds[turn.id],
                            running: agent.isRunning && turn.id == agent.items.last(where: { $0.kind == .user })?.id
                        )
                        .id(turn.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: agent.items) {
                withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(note.map { "Ask about “\($0.title)”, or anything in your library." } ?? "Ask about anything in your library.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let problem = agent.setupProblem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            ForEach(suggestions, id: \.self) { suggestion in
                Button {
                    send(suggestion)
                } label: {
                    Text(suggestion)
                        .font(.callout)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            }
        }
    }

    private var suggestions: [String] {
        switch note?.kind {
        case .html: ["Summarize this dashboard", "Switch this dashboard to a dark theme", "Which other notes relate to this one?"]
        case .markdown: ["Summarize this note", "Turn this into a checklist", "Find notes that mention the same things"]
        case nil: ["What's in my library?", "Which dashboards changed this week?"]
        }
    }

    #if os(iOS)
    private static let composerShape = ConcentricRectangle(corners: .concentric(minimum: .fixed(24)), isUniform: true)
    #endif

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if attached != nil || !images.isEmpty {
                attachmentStrip
            }
            TextField("Ask anything…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .lineLimit(1...8)
                .padding(.vertical, 6)
                #if os(iOS)
                .padding(.horizontal, 6)
                #endif
                .focused($focused)
                .onSubmit { send(draft) }
                #if os(iOS)
                .submitLabel(.send)
                .onChange(of: draft) { old, new in
                    if new.count == old.count + 1, new.hasSuffix("\n") {
                        draft = String(new.dropLast())
                        send(draft)
                    }
                }
                #endif
            HStack(spacing: 8) {
                addMenu
                enginePill
                Spacer(minLength: 0)
                sendButton
            }
        }
        .photosPicker(isPresented: $pickingPhotos, selection: $photoItems, maxSelectionCount: 6, matching: .images)
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url), let jpeg = AgentImage.jpeg(from: data) { images.append(jpeg) }
            }
        }
        .onChange(of: photoItems) {
            let items = photoItems
            photoItems = []
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let jpeg = AgentImage.jpeg(from: data) { images.append(jpeg) }
                }
            }
        }
        #if os(iOS)
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .background(.primary.opacity(0.05), in: Self.composerShape)
        .overlay(Self.composerShape.stroke(.primary.opacity(0.1)))
        .padding(8)
        #else
        .padding(14)
        .background(.primary.opacity(0.05), in: .rect(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.primary.opacity(0.1)))
        .padding(12)
        #endif
    }

    private static let controlSize: CGFloat = 36

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                if let attached {
                    AttachmentCard(remove: { detachedPath = attached.path }) {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: attached.kind.symbol)
                                .font(.title3)
                                .foregroundStyle(.tint)
                            Spacer(minLength: 0)
                            Text(attached.title)
                                .font(.caption.weight(.medium))
                                .lineLimit(2)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(0.12))
                    }
                }
                ForEach(Array(images.enumerated()), id: \.offset) { index, data in
                    AttachmentCard(remove: { images.remove(at: index) }) {
                        if let image = AgentImage.cgImage(data) {
                            Image(decorative: image, scale: 1)
                                .resizable()
                                .scaledToFill()
                        }
                    }
                }
            }
            .padding(.top, 6)
            .padding(.trailing, 6)
        }
        .scrollClipDisabled()
    }

    private var addMenu: some View {
        Menu {
            Button("Photos", systemImage: "photo.on.rectangle") { pickingPhotos = true }
            Button("Image Files", systemImage: "folder") { pickingFiles = true }
            if let note, attached == nil {
                Button("Attach “\(note.title)”", systemImage: "doc.richtext") { detachedPath = nil }
            }
            Divider()
            Button("New Chat", systemImage: "square.and.pencil") { agent.reset() }
            Button("Agent Settings…", systemImage: "gearshape") { openSettings(.agent) }
            Button("Memory…", systemImage: "brain.head.profile") { openSettings(.memory) }
        } label: {
            Image(systemName: "plus")
                .font(.body.weight(.medium))
                .frame(width: Self.controlSize, height: Self.controlSize)
                .background(.primary.opacity(0.08), in: .circle)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Add")
    }

    private var enginePill: some View {
        Menu {
            Picker("Agent", selection: Binding(get: { agent.engine }, set: { agent.engine = $0 })) {
                ForEach(AgentChat.availableEngines) { engine in
                    Label(engine.title + (agent.isReady(engine) ? "" : " (Set Up)"), systemImage: engine.symbol).tag(engine)
                }
            }
            .pickerStyle(.inline)
            if !agent.engine.modelChoices.isEmpty {
                Picker("Model", selection: Binding(get: { agent.model }, set: { agent.model = $0 })) {
                    ForEach(agent.engine.modelChoices, id: \.id) { Text($0.title).tag($0.id) }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(agent.engine.title)
                    .foregroundStyle(.primary)
                if let model = agent.engine.modelChoices.first(where: { $0.id == agent.model })?.title {
                    Text(model).foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: Self.controlSize)
            .background(.primary.opacity(0.08), in: .capsule)
            .contentShape(.capsule)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(agent.isRunning)
    }

    @ViewBuilder
    private var sendButton: some View {
        if agent.isRunning {
            Button { agent.stop() } label: {
                Image(systemName: "stop.fill")
                    .font(.callout)
                    .frame(width: Self.controlSize, height: Self.controlSize)
                    .background(.primary.opacity(0.12), in: .circle)
            }
            .buttonStyle(.plain)
            .help("Stop")
        } else {
            let empty = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && images.isEmpty
            Button { send(draft) } label: {
                Image(systemName: "arrow.up")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(empty ? Color.secondary : Color.white)
                    .frame(width: Self.controlSize, height: Self.controlSize)
                    .background(empty ? Color.primary.opacity(0.1) : Color.accentColor, in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(empty)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Send (⌘↩)")
        }
    }

    private func send(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty else { return }
        agent.send(text, about: attached, library: model.library, images: images)
        draft = ""
        images = []
    }
}

/// One user message and everything the agent did for it.
struct AgentTurn: Identifiable {
    let id: UUID
    var user: AgentChat.Item?
    var lead: [AgentChat.Item] = []
    var work: [AgentChat.Item] = []
    var tail: [AgentChat.Item] = []

    static func turns(from items: [AgentChat.Item]) -> [AgentTurn] {
        var turns: [AgentTurn] = []
        var pending: [AgentChat.Item] = []
        var user: AgentChat.Item?
        func flush() {
            guard user != nil || !pending.isEmpty else { return }
            var turn = AgentTurn(id: user?.id ?? pending[0].id, user: user)
            if let first = pending.firstIndex(where: { $0.kind == .tool }), let last = pending.lastIndex(where: { $0.kind == .tool }) {
                turn.lead = Array(pending[..<first])
                turn.work = Array(pending[first...last])
                turn.tail = Array(pending[(last + 1)...])
            } else {
                turn.tail = pending
            }
            turns.append(turn)
        }
        for item in items {
            if item.kind == .user {
                flush()
                user = item
                pending = []
            } else {
                pending.append(item)
            }
        }
        flush()
        return turns
    }
}

private struct AgentTurnView: View {
    @Environment(AppModel.self) private var model
    let turn: AgentTurn
    let finished: Date?
    let running: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let user = turn.user { userMessage(user) }
            ForEach(turn.lead) { AgentMessageView(item: $0) }
            if !turn.work.isEmpty || running { workSummary }
            ForEach(turn.tail) { AgentMessageView(item: $0) }
            ForEach(touchedNotes, id: \.path) { NoteCard(note: $0) }
            if !running, let reply = replyText { footer(reply) }
        }
    }

    private func userMessage(_ item: AgentChat.Item) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !item.images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(item.images.enumerated()), id: \.offset) { _, data in
                        if let image = AgentImage.cgImage(data) {
                            Image(decorative: image, scale: 1)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 72, height: 72)
                                .clipShape(.rect(cornerRadius: 12))
                        }
                    }
                }
            }
            Text(item.text)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.quaternary.opacity(0.7), in: .rect(cornerRadius: 20))
                .padding(.leading, 40)
            HStack(spacing: 10) {
                if let context = item.context {
                    Text(context).lineLimit(1)
                    Text("·")
                }
                Text(item.date, style: .time)
                CopyButton(text: item.text)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var workSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    if running && finished == nil {
                        ProgressView().controlSize(.small)
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text("Working for \(Self.duration(from: turn.user?.date ?? .now, to: context.date))")
                        }
                    } else {
                        Text("Worked for \(Self.duration(from: turn.user?.date ?? .now, to: finished ?? .now))")
                    }
                    let steps = turn.work.filter { $0.kind == .tool && !$0.text.isEmpty }.count
                    if steps > 0 {
                        Text("· \(steps) \(steps == 1 ? "step" : "steps")")
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(turn.work.isEmpty)
            let shown = expanded ? turn.work.filter { !$0.text.isEmpty }
                : running && turn.tail.isEmpty ? Array(turn.work.filter { $0.kind == .tool && !$0.text.isEmpty }.suffix(1)) : []
            if !shown.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(shown) { item in
                        if item.kind == .tool {
                            Label(item.text, systemImage: Self.symbol(for: item.text))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            AgentMessageView(item: item, secondary: true)
                        }
                    }
                }
                .padding(.leading, 2)
            }
            Divider()
        }
    }

    private func footer(_ reply: String) -> some View {
        HStack(spacing: 12) {
            CopyButton(text: reply)
            if let finished { Text(finished, style: .time) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var replyText: String? {
        let replies = (turn.tail.isEmpty ? turn.lead : turn.tail).filter { $0.kind == .assistant }.map(\.text)
        return replies.isEmpty ? nil : replies.joined(separator: "\n\n")
    }

    private var touchedNotes: [Note] {
        var seen = Set<String>()
        return turn.work.compactMap(\.path).compactMap(resolve).filter { seen.insert($0.path).inserted }
    }

    private func resolve(_ raw: String) -> Note? {
        let library = model.library
        if !raw.hasPrefix("/") { return library.note(at: raw) }
        let file = URL(filePath: raw).resolvingSymlinksInPath().path(percentEncoded: false)
        var root = library.root.resolvingSymlinksInPath().path(percentEncoded: false)
        if !root.hasSuffix("/") { root += "/" }
        guard file.hasPrefix(root) else { return nil }
        return library.note(at: String(file.dropFirst(root.count)))
    }

    static func duration(from start: Date, to end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(start).rounded()))
        return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
    }

    static func symbol(for text: String) -> String {
        if text.hasPrefix("Edited") || text.hasPrefix("Wrote") { return "pencil" }
        if text.hasPrefix("Searched") || text.hasPrefix("Listed") { return "magnifyingglass" }
        if text.hasPrefix("Remembered") || text.hasPrefix("Updated memory") || text.hasPrefix("Forgot") { return "brain.head.profile" }
        if text.contains("comment") { return "text.bubble" }
        return "doc.text"
    }
}

private struct AgentMessageView: View {
    let item: AgentChat.Item
    var secondary = false

    var body: some View {
        switch item.kind {
        case .assistant:
            Text(Self.markdown(item.text))
                .font(secondary ? .callout : .body)
                .foregroundStyle(secondary ? .secondary : .primary)
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .error:
            Label(item.text, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.red)
                .textSelection(.enabled)
        case .tool, .user:
            Label(item.text, systemImage: "doc.text")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

private struct NoteCard: View {
    @Environment(AppModel.self) private var model
    let note: Note

    var body: some View {
        Button { model.openNote(note.path) } label: {
            HStack(spacing: 14) {
                Image(systemName: note.kind.symbol)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 52, height: 52)
                    .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(note.title).font(.headline).lineLimit(1)
                    Text(note.folder.isEmpty ? "Library" : note.folder)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 16))
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 360, alignment: .leading)
        .help("Open \(note.title)")
    }
}

private struct CopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            Platform.copy(text)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .help("Copy")
    }
}

private struct AttachmentCard<Content: View>: View {
    let remove: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(width: 84, height: 84)
            .clipShape(.rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.1)))
            .overlay(alignment: .topTrailing) {
                Button(action: remove) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(width: 22, height: 22)
                        .background(.white, in: .circle)
                        .shadow(radius: 2)
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: -6)
                .accessibilityLabel("Remove attachment")
            }
    }
}
