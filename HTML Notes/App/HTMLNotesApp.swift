import SwiftUI

@main
struct HTMLNotesApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Markdown Note") { model.createNote(.markdown) }
                    .keyboardShortcut("n")
                Button("New HTML Note") { model.createNote(.html) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandMenu("Go") {
                Button("Quick Open…") { model.showQuickOpen.toggle() }
                    .keyboardShortcut("k")
                Button(model.showAgent ? "Hide Agent" : "Show Agent") { model.showAgent.toggle() }
                    .keyboardShortcut("a", modifiers: [.command, .option])
                Button("Refresh Library") { Task { await model.library.refresh() } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                #if os(macOS)
                Divider()
                Button("Import from Apple Notes…") { model.showAppleNotesImport = true }
                #endif
            }
        }

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(model)
                .frame(width: 520, height: 560)
        }
        #endif
    }
}
