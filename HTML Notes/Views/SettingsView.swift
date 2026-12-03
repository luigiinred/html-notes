import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case library, sync, templates, style, agent, memory, publishing

    var id: String { rawValue }

    static let groups: [(title: String, panes: [SettingsPane])] = [
        ("Library", [.library, .sync]),
        ("Look", [.style, .templates]),
        ("Agents", [.agent, .memory, .publishing]),
    ]

    var title: String {
        switch self {
        case .library: "Library"
        case .sync: "Sync Server"
        case .agent: "Chat Agent"
        case .memory: "Memory"
        case .publishing: "Agent Publishing"
        case .templates: "Templates"
        case .style: "Style"
        }
    }

    var symbol: String {
        switch self {
        case .library: "folder.fill"
        case .sync: "arrow.triangle.2.circlepath"
        case .agent: "sparkles"
        case .memory: "brain.head.profile.fill"
        case .publishing: "tray.and.arrow.down.fill"
        case .templates: "square.grid.2x2.fill"
        case .style: "paintpalette.fill"
        }
    }

    var color: Color {
        switch self {
        case .library: .blue
        case .sync: .green
        case .agent: .purple
        case .memory: .pink
        case .publishing: .orange
        case .templates: .teal
        case .style: .indigo
        }
    }
}

struct SettingsBadge: View {
    let pane: SettingsPane
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: pane.symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(pane.color.gradient, in: .rect(cornerRadius: size * 0.22, style: .continuous))
    }
}

/// A sidebar of pages on Mac, like System Settings; a list that pushes each page on iPhone and iPad.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("settingsPane") private var pane = SettingsPane.library

    var body: some View {
        #if os(macOS)
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(selection: Binding(get: { pane }, set: { if let new = $0 { pane = new } })) {
                ForEach(SettingsPane.groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.panes) { pane in
                            Label { Text(pane.title) } icon: { SettingsBadge(pane: pane) }
                                .tag(pane)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(200)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            SettingsPage(pane: pane)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .sidebarToggle)
        .frame(minWidth: 720, idealWidth: 780, minHeight: 500, idealHeight: 600)
        #else
        List {
            ForEach(SettingsPane.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.panes) { pane in
                        NavigationLink(value: pane) {
                            Label { Text(pane.title) } icon: { SettingsBadge(pane: pane, size: 29) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Settings")
        .navigationDestination(for: SettingsPane.self) { SettingsPage(pane: $0) }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { dismiss() }
                    .buttonStyle(.glassProminent)
            }
        }
        #endif
    }
}

struct SettingsPage: View {
    let pane: SettingsPane

    var body: some View {
        if pane == .templates {
            TemplateGallery(browsing: true)
                .navigationTitle(pane.title)
        } else {
            form
        }
    }

    private var form: some View {
        Form {
            switch pane {
            case .library: LibrarySettings()
            case .sync: SyncSettings()
            case .agent: AgentSettings()
            case .memory: MemorySettings()
            case .publishing: PublishingSettings()
            case .style: StyleSettings()
            case .templates: EmptyView()
            }
        }
        .formStyle(.grouped)
        .navigationTitle(pane.title)
    }
}

private struct LibrarySettings: View {
    @Environment(AppModel.self) private var model
    @State private var choosingFolder = false

    var body: some View {
        let location = model.location
        Section {
            LabeledContent("Storage", value: location.providerName)
            LabeledContent("Folder") {
                Text((location.url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .multilineTextAlignment(.trailing)
            }
            #if os(macOS)
            Button("Show in Finder", systemImage: "folder") { Platform.reveal(location.url) }
            #endif
            Button("Choose Folder…", systemImage: "folder.badge.gearshape") { choosingFolder = true }
            if location.isCustom {
                Button("Use On-Device Folder", systemImage: "iphone") { model.useDefaultFolder() }
            }
        } header: {
            Text("Library")
        } footer: {
            Text("Choose a folder in iCloud Drive, Dropbox, Google Drive, or OneDrive and the library syncs through that service. Sign in through the provider's own app first. It then shows up in the folder picker.")
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { model.useFolder(url) }
        }

        #if os(macOS)
        Section("Apple Notes") {
            Button("Import from Apple Notes…", systemImage: "note.text") { model.showAppleNotesImport = true }
            let linked = model.library.appleNotesCount
            if linked > 0 {
                Button("Update \(linked) Imported Notes", systemImage: "arrow.clockwise") {
                    model.perform { _ = try model.library.refreshAllAppleNotes() }
                }
            }
        }
        #endif
    }
}

private struct SyncSettings: View {
    @Environment(AppModel.self) private var model
    @State private var serverText = ""
    @State private var tokenText = ""
    @State private var connecting = false
    @State private var connectError: String?

    var body: some View {
        let sync = model.sync
        Section {
            if let url = sync.serverURL {
                LabeledContent("Server", value: url.absoluteString)
                LabeledContent("Status") { SyncStatusLabel(status: sync.status) }
                Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await sync.sync(model.library, force: true) }
                }
                .disabled(sync.status == .syncing)
                Button("Disconnect", systemImage: "xmark.circle", role: .destructive) { sync.disconnect() }
            } else {
                TextField("Server address", text: $serverText, prompt: Text("http://my-mac.local:8787"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                SecureField("Token", text: $tokenText)
                if let connectError {
                    Text(connectError).foregroundStyle(.red).font(.callout)
                }
                Button {
                    Task { await connect() }
                } label: {
                    if connecting { ProgressView().controlSize(.small) } else { Text("Connect") }
                }
                .buttonStyle(.glassProminent)
                .disabled(connecting || serverText.isEmpty || tokenText.isEmpty)
            }
        } header: {
            Text("Sync Server")
        } footer: {
            Text("Run the HTML Notes server on a Mac, NAS, or VPS to sync without a cloud provider. Every device keeps a full copy, so notes work offline and sync when the server is reachable.")
        }
    }

    private func connect() async {
        connecting = true
        connectError = nil
        do {
            try await model.sync.connect(to: serverText, token: tokenText, library: model.library)
            tokenText = ""
        } catch {
            connectError = error.localizedDescription
        }
        connecting = false
    }
}

private struct AgentSettings: View {
    @Environment(AppModel.self) private var model
    @State private var apiKeyText = ""

    var body: some View {
        @Bindable var agent = model.agent
        Section {
            Picker("Agent", selection: $agent.engine) {
                ForEach(AgentChat.availableEngines) { engine in
                    Label(engine.title, systemImage: engine.symbol).tag(engine)
                }
            }
            if !agent.engine.modelChoices.isEmpty {
                Picker("Model", selection: $agent.model) {
                    ForEach(agent.engine.modelChoices, id: \.id) { Text($0.title).tag($0.id) }
                }
            } else if agent.engine != .appleIntelligence {
                TextField("Model", text: $agent.model, prompt: Text(agent.engine == .openAICompatible ? "Required, like the server's model name" : "Optional; uses the agent's default"))
                    .autocorrectionDisabled()
            }
            if let problem = agent.setupProblem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                Label("Ready", systemImage: "checkmark.circle").foregroundStyle(.green)
            }
        } header: {
            Text("Agent")
        } footer: {
            Text(agent.engine.summary + " Notes you chat about are sent to the agent you pick, so use one you're allowed to share them with.")
        }

        switch agent.engine {
        case .claudeAPI:
            Section("Claude API") {
                keyField("API Key", account: AgentChat.claudeKeyAccount, prompt: "sk-ant-…")
            }
        case .openAICompatible:
            Section {
                TextField("Server URL", text: $agent.serverURL, prompt: Text("https://…/v1"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                Menu("Presets") {
                    ForEach(AgentChat.serverPresets) { preset in
                        Button(preset.name) { agent.serverURL = preset.url }
                    }
                }
                keyField("API Key", account: AgentChat.serverKeyAccount, prompt: "Optional for local servers")
            } header: {
                Text("Server")
            } footer: {
                Text("Any server with an OpenAI-style /chat/completions endpoint: OpenAI, a Hermes gateway, Ollama, LM Studio, or OpenRouter.")
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func keyField(_ title: String, account: String, prompt: String) -> some View {
        let agent = model.agent
        SecureField(title, text: $apiKeyText, prompt: Text(agent.hasKey(account) ? "Saved in Keychain" : prompt))
            .onSubmit { agent.setKey(apiKeyText, account: account); apiKeyText = "" }
        HStack {
            Button("Save Key") { agent.setKey(apiKeyText, account: account); apiKeyText = "" }
                .disabled(apiKeyText.isEmpty)
            if agent.hasKey(account) {
                Button("Remove Key", role: .destructive) { agent.setKey("", account: account) }
            }
        }
    }
}

private struct MemorySettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AgentMemory.learnsKey) private var learns = true
    @State private var confirmClear = false

    var body: some View {
        let memory = model.library.memory
        Section {
            Toggle("Learn from chats", isOn: $learns)
        } footer: {
            Text("Like Hermes, the agent keeps short notes on what you like to see and how your library works, and reads them at the start of every chat. It only saves what came up in a chat, and turns a request into a standing preference only when you say \u{201C}always\u{201D} or \u{201C}remember\u{201D}. Memory is saved in the library, so it follows you to your other devices and is sent to whichever agent you chat with.")
        }

        ForEach(AgentMemory.Target.allCases) { target in
            MemoryStoreSection(target: target, memory: memory)
        }

        if !memory.entries.isEmpty {
            Section {
                Button("Forget Everything", systemImage: "trash", role: .destructive) { confirmClear = true }
                    .confirmationDialog("Forget everything the agent has learned?", isPresented: $confirmClear) {
                        Button("Forget Everything", role: .destructive) { model.library.forgetAllMemories() }
                    }
            }
        }
    }
}

private struct MemoryStoreSection: View {
    @Environment(AppModel.self) private var model
    let target: AgentMemory.Target
    let memory: AgentMemory
    @State private var draft = ""
    @State private var editing: UUID?
    @State private var editText = ""

    var body: some View {
        let entries = memory.entries(for: target)
        Section {
            ForEach(entries) { entry in
                if editing == entry.id {
                    TextField("Memory", text: $editText, axis: .vertical)
                        .onSubmit { save(entry.id) }
                    HStack {
                        Button("Save") { save(entry.id) }
                            .disabled(editText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Cancel", role: .cancel) { editing = nil }
                    }
                } else {
                    MemoryRow(entry: entry, edit: { editing = entry.id; editText = entry.text }, forget: { model.library.forgetMemory(entry.id) })
                }
            }
            HStack {
                TextField(target == .user ? "Add something about you" : "Add a fact about this library", text: $draft)
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            HStack {
                Text(target.title)
                Spacer()
                Gauge(value: Double(min(memory.characters(for: target), target.limit)), in: 0...Double(target.limit)) { EmptyView() }
                    .gaugeStyle(.accessoryLinearCapacity)
                    .frame(width: 80)
                    .tint(.pink)
                Text("\(memory.characters(for: target))/\(target.limit)")
                    .monospacedDigit()
            }
        } footer: {
            if entries.isEmpty {
                Text(target == .user ? "What you like to see, how you want things written, and what you're working on." : "Where things live, naming habits, and what each dashboard is for.")
            }
        }
    }

    private func add() {
        model.perform { try model.library.changeMemory(.add, target: target, content: draft, source: "You") }
        draft = ""
    }

    private func save(_ id: UUID) {
        model.perform { try model.library.updateMemory(id, text: editText) }
        editing = nil
    }
}

private struct MemoryRow: View {
    let entry: AgentMemory.Entry
    var edit: () -> Void
    var forget: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.text)
                    .textSelection(.enabled)
                Text("\(entry.source) · \(entry.updated.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(macOS)
            Button("Edit", systemImage: "pencil", action: edit)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            Button("Forget", systemImage: "minus.circle", action: forget)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            #endif
        }
        .contextMenu {
            Button("Edit", systemImage: "pencil", action: edit)
            Button("Forget", systemImage: "trash", role: .destructive, action: forget)
        }
        #if os(iOS)
        .swipeActions {
            Button("Forget", systemImage: "trash", role: .destructive, action: forget)
            Button("Edit", systemImage: "pencil", action: edit)
        }
        #endif
    }
}

private struct StyleSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(StylePreferences.themeKey) private var themeID = ""
    @AppStorage(StylePreferences.densityKey) private var density = 1.0

    var body: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                ThemeAutoSwatch(selected: themeID.isEmpty)
                    .onTapGesture { themeID = "" }
                ForEach(TemplateCatalog.shared.themes) { theme in
                    ThemeSwatch(theme: theme, selected: theme.id == themeID)
                        .onTapGesture { themeID = theme.id }
                        .help(theme.description)
                }
            }
            Picker("Spacing", selection: $density) {
                Text("Compact").tag(0.8)
                Text("Balanced").tag(1.0)
                Text("Airy").tag(1.2)
            }
        } header: {
            Text("Default Look")
        } footer: {
            Text("New notes from templates start in this style. Change any note's look later from its Style menu.")
        }
        Section {
            Button("Run Style Setup…", systemImage: "wand.and.stars") { model.showStyleSetup = true }
        } footer: {
            Text("A few questions about how you like things written and laid out. Your answers become part of the agent's memory.")
        }
    }
}

private struct ThemeAutoSwatch: View {
    var selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 8)
                .fill(.linearGradient(colors: [.orange, .pink, .purple, .blue], startPoint: .leading, endPoint: .trailing))
                .frame(height: 30)
            Text("Each Template's Own").font(.caption.weight(.semibold)).lineLimit(1)
        }
        .padding(6)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(.rect)
    }
}

private struct PublishingSettings: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        let instructions = SettingsView.agentInstructions(for: model.location.url)
        Section {
            Text(instructions)
                .font(.caption.monospaced())
                .textSelection(.enabled)
            Button(copied ? "Copied" : "Copy Instructions for Agents", systemImage: copied ? "checkmark" : "doc.on.doc") {
                Platform.copy(instructions)
                copied = true
            }
        } header: {
            Text("Instructions")
        } footer: {
            Text("Paste this into an agent's instructions so the dashboards it writes land here, already tagged.")
        }
        Section {
            Text("The sync server also speaks MCP at /mcp, so agents like Claude Code can search, read, write and comment on notes directly. See the server README.")
                .foregroundStyle(.secondary)
        } header: {
            Text("MCP")
        }
    }
}

extension SettingsView {
    static func agentInstructions(for root: URL) -> String {
        """
        Save notes as files in: \(root.path(percentEncoded: false))
        - .html for dashboards (full JavaScript and CDN scripts work), .md for notes.
        - Subfolders become folders in the app.
        - Title: <title> in HTML, or the first "# Heading" in Markdown.
        - Tags: <meta name="tags" content="metrics, weekly"> in HTML; "tags: [a, b]" front matter or #hashtags in Markdown.
        - Keep scripts, data, and images beside the HTML file and link them by relative path.
        """
    }
}

struct SyncStatusLabel: View {
    let status: SyncService.Status

    var body: some View {
        switch status {
        case .off: Text("Off").foregroundStyle(.secondary)
        case .idle: Text("Waiting").foregroundStyle(.secondary)
        case .syncing: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Syncing…") }
        case .synced(let date): Label("Synced \(date.formatted(date: .omitted, time: .shortened))", systemImage: "checkmark.icloud").foregroundStyle(.green)
        case .failed(let message): Label(message, systemImage: "exclamationmark.icloud").foregroundStyle(.red)
        }
    }
}
