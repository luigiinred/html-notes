import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var choosingFolder = false
    @State private var copied = false
    @State private var serverText = ""
    @State private var tokenText = ""
    @State private var connecting = false
    @State private var connectError: String?
    @State private var apiKeyText = ""

    var body: some View {
        let location = model.location
        Form {
            Section {
                LabeledContent("Storage", value: location.providerName)
                LabeledContent("Folder") {
                    Text((location.url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
                Button("Choose Folder…", systemImage: "folder.badge.gearshape") { choosingFolder = true }
                if location.isCustom {
                    Button("Use On-Device Folder", systemImage: "iphone") { model.useDefaultFolder() }
                }
            } header: {
                Text("Library")
            } footer: {
                Text("Choose a folder in iCloud Drive, Dropbox, Google Drive, or OneDrive and the library syncs through that service. Sign in through the provider's own app first. It then shows up in the folder picker.")
            }

            serverSection

            agentSection

            Section {
                Text(Self.agentInstructions(for: location.url))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Button(copied ? "Copied" : "Copy Instructions for Agents", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    Platform.copy(Self.agentInstructions(for: location.url))
                    copied = true
                }
            } header: {
                Text("Agents")
            } footer: {
                Text("Paste this into an agent's instructions so the dashboards it writes land here, already tagged.")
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
        .formStyle(.grouped)
        .navigationTitle("Settings")
        #if !os(macOS)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { dismiss() }
                    .buttonStyle(.glassProminent)
            }
        }
        #endif
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { model.useFolder(url) }
        }
    }

    @ViewBuilder
    private var agentSection: some View {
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
            switch agent.engine {
            case .claudeAPI:
                keyField("Claude API Key", account: AgentChat.claudeKeyAccount, prompt: "sk-ant-…")
            case .openAICompatible:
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
            default:
                EmptyView()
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

    @ViewBuilder
    private var serverSection: some View {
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
