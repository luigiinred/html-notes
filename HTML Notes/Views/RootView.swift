import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var floatingAgent: Bool { sizeClass == .compact }
    #else
    private let floatingAgent = false
    #endif

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $model.columns) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 380)
        } detail: {
            detail
                #if os(macOS)
                .toolbar {
                    if model.columns != .all {
                        ToolbarItem(placement: .navigation) {
                            Button("Show Sidebar", systemImage: "sidebar.left") { model.toggleSidebar() }
                                .help("Show the sidebar (⌃⌘S)")
                        }
                    }
                }
                #endif
            .inspector(isPresented: Binding(get: { model.showAgent && !floatingAgent }, set: { model.showAgent = $0 })) {
                AgentPanel()
                    .inspectorColumnWidth(min: 300, ideal: 380, max: 560)
            }
        }
        #if os(iOS)
        .sheet(isPresented: Binding(get: { model.showAgent && floatingAgent }, set: { model.showAgent = $0 })) {
            AgentPanel()
                .presentationDetents([.medium, .large])
        }
        .overlay(alignment: .bottomTrailing) {
            if !model.showAgent, !model.isViewingHistory, model.dockShowsSearch || !model.isSearchingList {
                AgentFloatingButton()
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.snappy, value: model.showAgent)
        #endif
        .overlay {
            if model.showQuickOpen {
                QuickOpenView()
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .animation(.snappy(duration: 0.2), value: model.showQuickOpen)
        .sheet(isPresented: $model.showTemplates) {
            #if os(macOS)
            TemplateGallery()
            #else
            NavigationStack { TemplateGallery() }
            #endif
        }
        .sheet(isPresented: $model.showStyleSetup) {
            StyleSetupView()
        }
        #if !os(macOS)
        .sheet(isPresented: $model.showSettings) {
            NavigationStack { SettingsView() }
        }
        #else
        .sheet(isPresented: $model.showAppleNotesImport) {
            AppleNotesImportView()
        }
        #endif
        .alert("Something Went Wrong", isPresented: Binding(
            get: { model.library.errorMessage != nil },
            set: { if !$0 { model.library.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.library.errorMessage ?? "")
        }
        .task {
            if let path = UserDefaults.standard.string(forKey: "openNote") {
                model.library.refreshNow()
                model.selectedNotePath = path
            }
        }
        .onOpenURL { url in
            guard let path = WidgetShared.path(from: url), model.library.note(at: path) != nil else { return }
            model.openNote(path)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { model.startWatching() } else if phase == .background { model.stopWatching() }
        }
        .tint(Color.accentColor)
    }
}

struct AgentButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.showAgent.toggle() } label: {
            Label {
                Text("Agent")
            } icon: {
                AgentIcon(working: model.agent.isRunning)
            }
        }
        .help("Chat with an agent about this note (⌥⌘A)")
    }
}

/// The ✨ button; while the agent works it grows into a bar showing what it's doing. Tap or pull up for the chat.
struct AgentFloatingButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.dockShowsSearch {
            AgentDock { model.showAgent = true }
        } else {
            Button { model.showAgent = true } label: {
                AgentIcon(working: model.agent.isRunning)
                    .font(.title2)
                    .frame(width: 56, height: 56)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Agent")
            .padding(.trailing, 20)
            .padding(.bottom, 8)
        }
    }
}

/// The iPhone home screen's bottom bar, like Notes: a glass search capsule and a separate glass ✨ circle.
struct AgentDock: View {
    @Environment(AppModel.self) private var model
    var open: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: HN.Space.m) {
            HStack(spacing: HN.Space.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $model.libraryQuery)
                    .focused($focused)
                    .submitLabel(.search)
                if !model.libraryQuery.isEmpty || focused {
                    Button("Cancel", systemImage: "xmark.circle.fill") {
                        model.libraryQuery = ""
                        focused = false
                    }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, HN.Space.l)
            .frame(height: 48)
            .glassEffect(.regular.interactive(), in: .capsule)
            Button(action: open) {
                AgentIcon(working: model.agent.isRunning)
                    .font(.title3)
                    .frame(width: 48, height: 48)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Agent")
        }
        .padding(.horizontal, HN.Space.xl)
        .padding(.bottom, HN.Space.xxs)
        .onChange(of: focused) { _, isFocused in model.isSearchingList = isFocused }
    }
}

struct AgentIcon: View {
    let working: Bool

    var body: some View {
        if working {
            ProgressView()
                .controlSize(.small)
                .tint(.accentColor)
        } else {
            Image(systemName: "sparkles")
        }
    }
}

extension RootView {
    /// What the sidebar selection opens: a note, a folder's notes, open items or examples.
    @ViewBuilder
    var detail: some View {
        let library = model.library
        switch model.sidebarSelection {
        case .examples(let set):
            if let id = model.selectedExample {
                ExampleDetailView(id: id)
                    .id(id)
                    .toolbar {
                        ToolbarItem(placement: .navigation) {
                            Button("All \(set.title)", systemImage: "chevron.backward") { model.selectedExample = nil }
                        }
                    }
            } else {
                ExampleListView(set: set)
            }
        case .openItems:
            OpenItemsView()
        case .folder(let path) where library.page(forFolder: path) == nil:
            NoteListView()
        default:
            if let path = model.selectedNotePath, let note = library.note(at: path) {
                NoteDetailView(note: note)
                    .id(path)
            } else {
                ContentUnavailableView {
                    Label("No Note Selected", systemImage: "doc.richtext")
                } description: {
                    Text("Pick a page in the sidebar, or press ⌘K to find one.")
                }
            }
        }
    }
}
