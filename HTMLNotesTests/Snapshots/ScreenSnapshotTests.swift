import SwiftUI
import Testing
@testable import HTML_Notes

@Suite("Screens", .serialized)
@MainActor
struct ScreenSnapshotTests {
    @Test("library split view")
    func library() throws {
        let model = try SnapshotFixture.model()
        assertPageSnapshots(of: RootView(), model: model, coverage: .split)
    }

    // Offscreen rendering can't draw WKWebView, so note screens are captured in their editors.
    @Test("HTML source editor")
    func htmlEditor() throws {
        let model = try SnapshotFixture.model(selectedNote: "Dashboards/Reading Stats.html")
        let note = try #require(model.library.note(at: "Dashboards/Reading Stats.html"))
        assertPageSnapshots(of: NoteDetailView(note: note, initialMode: .edit), model: model, inNavigationStack: true)
    }

    @Test("markdown editor")
    func markdownEditor() throws {
        let model = try SnapshotFixture.model(selectedNote: "Personal/Weekend Plans.md")
        let note = try #require(model.library.note(at: "Personal/Weekend Plans.md"))
        assertPageSnapshots(of: NoteDetailView(note: note, initialMode: .edit), model: model, inNavigationStack: true)
    }

    @Test("note list")
    func noteList() throws {
        let model = try SnapshotFixture.model()
        assertPageSnapshots(of: NoteListView(), model: model, inNavigationStack: true)
    }

    @Test("sidebar")
    func sidebar() throws {
        let model = try SnapshotFixture.model()
        assertPageSnapshots(of: SidebarView(), model: model, inNavigationStack: true, coverage: .sheet)
    }

    @Test("quick open")
    func quickOpen() throws {
        let model = try SnapshotFixture.model()
        model.showQuickOpen = true
        assertPageSnapshots(of: RootView(), model: model, coverage: .split)
    }

    @Test("tag editor")
    func tagEditor() throws {
        let model = try SnapshotFixture.model()
        let note = try #require(model.library.note(at: "Dashboards/Garden Sensors.html"))
        assertPageSnapshots(of: TagEditorView(note: note), model: model, coverage: .sheet, macSize: CGSize(width: 360, height: 280))
    }

    @Test("settings")
    func settings() throws {
        let model = try SnapshotFixture.model()
        assertPageSnapshots(of: SettingsView(), model: model, coverage: .sheet, macSize: CGSize(width: 760, height: 540))
    }

    @Test("agent panel")
    func agentPanel() throws {
        let model = try SnapshotFixture.model(selectedNote: "Dashboards/Garden Sensors.html")
        model.agent.show([
            .init(kind: .user, text: "Why is bed three flagged?", context: "Garden Sensors"),
            .init(kind: .tool, text: "Read Garden Sensors.html"),
            .init(kind: .assistant, text: "Bed three's soil moisture is **41%**, below the 45% line the chart flags. It dropped 6% since Wednesday."),
            .init(kind: .user, text: "Add a note under the chart saying to water it tonight.", context: "Garden Sensors"),
            .init(kind: .tool, text: "Edited Garden Sensors.html"),
            .init(kind: .assistant, text: "Added a callout under the moisture chart: “Water bed three tonight.”"),
        ])
        assertPageSnapshots(of: AgentPanel(), model: model, coverage: .sheet, macSize: CGSize(width: 400, height: 680))
    }

    @Test("markdown slash menu")
    func slashMenu() throws {
        let model = try SnapshotFixture.model()
        let palette = VStack(spacing: 0) {
            MarkdownToolbar { _ in }
            SlashCommandPalette(perform: { _ in }, dismiss: {})
            Spacer()
        }
        assertPageSnapshots(of: palette, model: model, coverage: .sheet, macSize: CGSize(width: 640, height: 420))
    }

    @Test("empty library")
    func emptyLibrary() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "HTMLNotesEmpty-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = Library(root: root)
        library.refreshNow()
        assertPageSnapshots(of: NoteListView(), model: AppModel(library: library), inNavigationStack: true, coverage: .sheet)
    }
}
