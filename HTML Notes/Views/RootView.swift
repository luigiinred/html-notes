import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Namespace private var agentZoom
    private var floatingAgent: Bool { sizeClass == .compact }
    #else
    private let floatingAgent = false
    #endif

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $model.columns) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } content: {
            NoteListView()
                .navigationSplitViewColumnWidth(min: 260, ideal: 320, max: 480)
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
        } detail: {
            Group {
                if case .examples = model.sidebarSelection, let id = model.selectedExample {
                    ExampleDetailView(id: id)
                        .id(id)
                } else if let path = model.selectedNotePath, let note = model.library.note(at: path) {
                    NoteDetailView(note: note)
                        .id(path)
                } else {
                    ContentUnavailableView {
                        Label("No Note Selected", systemImage: "doc.richtext")
                    } description: {
                        Text("Pick a note, or press ⌘K to find one.")
                    }
                }
            }
            .inspector(isPresented: Binding(get: { model.showAgent && !floatingAgent }, set: { model.showAgent = $0 })) {
                AgentPanel()
                    .inspectorColumnWidth(min: 300, ideal: 380, max: 560)
            }
        }
        #if os(iOS)
        .sheet(isPresented: Binding(get: { model.showAgent && floatingAgent }, set: { model.showAgent = $0 })) {
            AgentPanel()
                .presentationDetents([.medium, .large])
                .navigationTransition(.zoom(sourceID: "agent", in: agentZoom))
        }
        .overlay(alignment: .bottomTrailing) {
            if !model.showAgent, !floatingAgent || model.selectedNotePath != nil {
                AgentFloatingButton()
                    .matchedTransitionSource(id: "agent", in: agentZoom)
                    .padding(.trailing, 20)
                    .padding(.bottom, 8)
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

struct AgentFloatingButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.showAgent = true } label: {
            AgentIcon(working: model.agent.isRunning)
                .font(.title2)
                .frame(width: 56, height: 56)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(model.agent.isRunning ? "Agent, working" : "Agent")
    }
}

struct AgentIcon: View {
    let working: Bool

    var body: some View {
        if working {
            Image(systemName: "sparkles")
                .symbolEffect(.rotate, options: .repeat(.continuous))
                .foregroundStyle(.tint)
        } else {
            Image(systemName: "sparkles")
        }
    }
}
