import SwiftUI

/// The pull-out chat beside a note: it sees the open note and can search and edit the whole library.
struct AgentPanel: View {
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    @FocusState private var focused: Bool
    @AppStorage("settingsPane") private var settingsPane = SettingsPane.library
    #if os(macOS)
    @Environment(\.openSettings) private var openSettingsWindow
    #endif

    private var agent: AgentChat { model.agent }
    private var note: Note? { model.selectedNotePath.flatMap(model.library.note(at:)) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            transcript
            composer
        }
        .onAppear { focused = true }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Agent")
                .font(.headline)
            Spacer()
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
                Divider()
                Button("Agent Settings…", systemImage: "gearshape") { openSettings(.agent) }
                Button("Memory…", systemImage: "brain.head.profile") { openSettings(.memory) }
            } label: {
                Label(agentLabel, systemImage: agent.engine.symbol)
                    .font(.caption)
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .disabled(agent.isRunning)
            Button("New Chat", systemImage: "square.and.pencil") { agent.reset() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(agent.items.isEmpty && !agent.isRunning)
                .help("New chat")
        }
        .padding(.horizontal, 14)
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
                LazyVStack(alignment: .leading, spacing: 10) {
                    if agent.items.isEmpty { emptyState }
                    ForEach(agent.items) { item in
                        AgentItemView(item: item).id(item.id)
                    }
                    if agent.isRunning {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Working…").font(.callout).foregroundStyle(.secondary)
                        }
                        .id("working")
                    }
                }
                .padding(14)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: agent.items.count) {
                withAnimation { proxy.scrollTo(agent.items.last?.id, anchor: .bottom) }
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

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let note {
                Label(note.title, systemImage: note.kind.symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask or tell it to change something…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .focused($focused)
                    .onSubmit { send(draft) }
                    .padding(.vertical, 4)
                if agent.isRunning {
                    Button("Stop", systemImage: "stop.circle.fill") { agent.stop() }
                        .labelStyle(.iconOnly)
                        .font(.title2)
                        .buttonStyle(.borderless)
                } else {
                    Button("Send", systemImage: "arrow.up.circle.fill") { send(draft) }
                        .labelStyle(.iconOnly)
                        .font(.title2)
                        .buttonStyle(.borderless)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .rect(cornerRadius: 18))
        }
        .padding(12)
    }

    private func send(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        agent.send(text, about: note, library: model.library)
        draft = ""
    }
}

private struct AgentItemView: View {
    let item: AgentChat.Item

    var body: some View {
        switch item.kind {
        case .user:
            VStack(alignment: .trailing, spacing: 4) {
                Text(item.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.18), in: .rect(cornerRadius: 14))
                if let context = item.context {
                    Text("about \(context)").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant:
            Text(Self.markdown(item.text))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .tool:
            Label(item.text, systemImage: Self.symbol(for: item.text))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .error:
            Label(item.text, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.red)
                .textSelection(.enabled)
        }
    }

    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    static func symbol(for text: String) -> String {
        if text.hasPrefix("Edited") || text.hasPrefix("Wrote") { return "pencil" }
        if text.hasPrefix("Searched") || text.hasPrefix("Listed") { return "magnifyingglass" }
        if text.hasPrefix("Remembered") || text.hasPrefix("Updated memory") || text.hasPrefix("Forgot") { return "brain.head.profile" }
        if text.contains("comment") { return "text.bubble" }
        return "doc.text"
    }
}
