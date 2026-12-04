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
        let model = try SnapshotFixture.model(selectedNote: "Dashboards/Garden Sensors.html")
        assertPageSnapshots(of: SidebarView(), model: model, inNavigationStack: true, coverage: .sheet)
    }

    @Test("quick open")
    func quickOpen() throws {
        let model = try SnapshotFixture.model()
        model.showQuickOpen = true
        assertPageSnapshots(of: RootView(), model: model, coverage: .split)
    }

    @Test("settings")
    func settings() throws {
        let model = try SnapshotFixture.model()
        assertPageSnapshots(of: SettingsView(), model: model, coverage: .sheet, macSize: CGSize(width: 760, height: 540))
    }

    @Test("agent panel")
    func agentPanel() throws {
        let model = try SnapshotFixture.model(selectedNote: "Dashboards/Garden Sensors.html")
        let start = SnapshotEnvironment.fileDate
        let first = AgentChat.Item(kind: .user, text: "Why is bed three flagged?", context: "Garden Sensors", date: start)
        let second = AgentChat.Item(kind: .user, text: "Add a note under the chart saying to water it tonight.", context: "Garden Sensors", date: start.addingTimeInterval(120))
        model.agent.show([
            first,
            .init(kind: .tool, text: "Read Garden Sensors.html", date: start),
            .init(kind: .assistant, text: "Bed three's soil moisture is **41%**, below the 45% line the chart flags. It dropped 6% since Wednesday.", date: start),
            second,
            .init(kind: .assistant, text: "I'll add a callout right under the moisture chart.", date: start.addingTimeInterval(121)),
            .init(kind: .tool, text: "Edited Garden Sensors.html", date: start.addingTimeInterval(130), path: "Dashboards/Garden Sensors.html"),
            .init(kind: .assistant, text: "Added a callout under the moisture chart: “Water bed three tonight.”", date: start.addingTimeInterval(140)),
        ], turnEnds: [first.id: start.addingTimeInterval(8), second.id: start.addingTimeInterval(187)])
        assertPageSnapshots(of: AgentPanel(), model: model, coverage: .sheet, macSize: CGSize(width: 400, height: 680))
    }

    @Test("history scrubber")
    func historyScrubber() throws {
        let model = try SnapshotFixture.model(selectedNote: "Welcome.md")
        let note = try #require(model.library.note(at: "Welcome.md"))
        let original = model.library.content(of: note)
        let start = SnapshotEnvironment.fileDate
        model.library.history.record(original, path: note.path, source: .original, now: start)
        model.library.history.record(original + "\nA line from you.", path: note.path, source: .you, now: start + 600)
        model.library.history.record(original + "\nA line from you.\nAn agent's section.", path: note.path, source: .agent, now: start + 1800)
        model.library.history.record(original + "\nAn agent's section.", path: note.path, source: .outside, now: start + 3600)
        let scrubber = VStack {
            Spacer()
            VersionScrubber(note: note, stop: .constant(nil), highlight: .constant(true),
                            summary: VersionDiff.Summary(added: 3, removed: 1), restore: { _ in }, close: {})
        }
        assertPageSnapshots(of: scrubber, model: model, coverage: .sheet, macSize: CGSize(width: 640, height: 240))
    }

    @Test("agent dock")
    func agentDock() throws {
        let model = try SnapshotFixture.model()
        let dock = VStack {
            Spacer()
            AgentDock {}
        }
        assertPageSnapshots(of: dock, model: model, coverage: .sheet, macSize: CGSize(width: 520, height: 160))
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
