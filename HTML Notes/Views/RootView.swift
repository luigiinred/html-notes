import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } content: {
            NoteListView()
                .navigationSplitViewColumnWidth(min: 260, ideal: 320, max: 480)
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
            .inspector(isPresented: $model.showAgent) {
                AgentPanel()
                    .inspectorColumnWidth(min: 300, ideal: 380, max: 560)
                    .presentationDetents([.medium, .large])
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Agent", systemImage: "sparkles") { model.showAgent.toggle() }
                        .help("Chat with an agent about this note (⌥⌘A)")
                }
            }
        }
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
        .task {
            let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            if !testing, !UserDefaults.standard.bool(forKey: StylePreferences.onboardedKey) {
                try? await Task.sleep(for: .seconds(1))
                model.showStyleSetup = true
            }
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
