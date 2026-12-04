import AppIntents
import SwiftUI

@main
struct HTMLNotesApp: App {
    @State private var model: AppModel
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #else
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        AppDependencyManager.shared.add { model }
        CloudShareInbox.handler = { [model] metadata in
            Task { await model.cloud.accept(metadata, library: model.library) }
        }
        #if os(iOS)
        AgentBackground.register()
        AgentBackground.onExpire = { [model] in model.agent.stop() }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New HTML Page") { model.createNote(.html) }
                    .keyboardShortcut("n")
                Button("New Markdown Note") { model.createNote(.markdown) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("New from Template…") { model.showTemplates = true }
                    .keyboardShortcut("n", modifiers: [.command, .option])
            }
            CommandGroup(replacing: .sidebar) {
                Button(model.columns == .all ? "Hide Sidebar" : "Show Sidebar") { model.toggleSidebar() }
                    .keyboardShortcut("s", modifiers: [.command, .control])
            }
            CommandMenu("Go") {
                Button("Quick Open…") { model.showQuickOpen.toggle() }
                    .keyboardShortcut("k")
                Button(model.showAgent ? "Hide Agent" : "Show Agent") { model.showAgent.toggle() }
                    .keyboardShortcut("a", modifiers: [.command, .option])
                Button("Refresh and Sync") { Task { await model.refreshNow() } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                #if os(macOS)
                Button("Show Library in Finder") { Platform.reveal(model.location.url) }
                Divider()
                Button("Import from Apple Notes…") { model.showAppleNotesImport = true }
                #endif
            }
        }

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(model)
        }
        #endif
    }
}
