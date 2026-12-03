import Foundation
import Testing
@testable import HTML_Notes

@MainActor
struct WidgetStateTests {
    @Test func stateGoesBeforeTheKitScriptAndMerges() throws {
        let page = "<html><body><main></main><script id=\"hn-kit-js\">kit()</script></body></html>"
        let first = WidgetState.merge(["checklist-1": #"{"done":{"Book venue":true}}"#], into: page)
        #expect(first.range(of: "hn-state")!.lowerBound < first.range(of: "hn-kit-js")!.lowerBound)
        let second = WidgetState.merge(["tasks-main": #"{"note":"</script>"}"#], into: first)
        #expect(second.components(separatedBy: "id=\"hn-state\"").count == 2)
        #expect(!second.contains("\"</script>\""))
        let values = WidgetState.values(in: second)
        #expect((values["checklist-1"] as? [String: Any])?["done"] as? [String: Bool] == ["Book venue": true])
        #expect((values["tasks-main"] as? [String: String])?["note"] == "</script>")
    }

    @Test func agentPathsResolveFromTitlesAndStems() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "resolve-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root.appending(path: "Plans"), withIntermediateDirectories: true)
        try Data("<html><head><title>Our Wedding</title></head><body></body></html>".utf8).write(to: root.appending(path: "Plans/Wedding Plan.html"))
        let library = Library(root: root, historyBase: root.appending(path: ".test-history", directoryHint: .isDirectory))
        library.refreshNow()
        #expect(NoteTools.resolve("Plans/Wedding Plan.html", in: library) == "Plans/Wedding Plan.html")
        #expect(NoteTools.resolve("Plans/Wedding Plan", in: library) == "Plans/Wedding Plan.html")
        #expect(NoteTools.resolve("wedding plan.html", in: library) == "Plans/Wedding Plan.html")
        #expect(NoteTools.resolve(root.appending(path: "Plans/Wedding Plan.html").path, in: library) == "Plans/Wedding Plan.html")
        #expect(NoteTools.resolve("Nothing here", in: library) == nil)
    }
}

@MainActor
struct OpenItemsTests {
    private let page = """
    <html><body><main>
    <ul class="hn-checklist" id="next"><li><label><input type="checkbox"> Book venue</label></li><li><label><input type="checkbox" checked> Pick date</label></li><li><input type="checkbox"><span>Send <b>invites</b> &amp; maps</span></li></ul>
    <div class="hn-tasks" id="tasks-main"><ul><li data-due="2027-01-05">Call florist</li><li data-done>Order cake</li></ul></div>
    <script id="hn-kit-js">kit()</script></main></body></html>
    """

    @Test func itemsMatchWhatThePageShows() throws {
        var html = WidgetState.merge(["next": #"{"done":{"Book venue":true},"added":[{"t":"Hire DJ"}],"removed":["Pick date"]}"#], into: page)
        let items = NoteItems.items(in: html, path: "Plan.html")
        #expect(items.map(\.text) == ["Book venue", "Send invites & maps", "Hire DJ", "Call florist", "Order cake"])
        #expect(items.map(\.done) == [true, false, false, false, true])
        #expect(items[3].due == "2027-01-05")

        html = try #require(NoteItems.setting(items[3], done: true, in: html))
        html = try #require(NoteItems.setting(items[1], done: true, in: html))
        let after = NoteItems.items(in: html, path: "Plan.html")
        #expect(after.filter { !$0.done }.map(\.text) == ["Hire DJ"])
    }

    @Test func libraryListsOpenItemsAndTicksThemOff() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "index-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(page.utf8).write(to: root.appending(path: "Plan.html"))
        let library = Library(root: root, historyBase: root.appending(path: ".test-history", directoryHint: .isDirectory))
        library.refreshNow()
        await library.itemsSettled()
        #expect(library.openItems.map(\.text) == ["Call florist", "Book venue", "Send invites & maps"])

        let florist = try #require(library.openItems.first)
        try library.setDone(florist, true)
        await library.itemsSettled()
        #expect(library.openItems.map(\.text) == ["Book venue", "Send invites & maps"])
        #expect(WidgetState.values(in: Library.readText(root.appending(path: "Plan.html")) ?? "")["tasks-main"] != nil)

        try FileManager.default.removeItem(at: root.appending(path: "Plan.html"))
        library.refreshNow()
        await library.itemsSettled()
        #expect(library.openItems.isEmpty)
    }
}
