import Foundation
import Testing
@testable import HTML_Notes

@MainActor
struct IntentTests {
    @Test func appendAddsAParagraphToMarkdown() {
        #expect(AppendToNoteIntent.appending("Buy milk", to: "# List\n- eggs\n\n\n", kind: .markdown) == "# List\n- eggs\n\nBuy milk\n")
    }

    @Test func appendEscapesTextBeforeTheHTMLBodyEnds() {
        let html = AppendToNoteIntent.appending("a < b\nnext", to: "<html><body><h1>Hi</h1></body></html>", kind: .html)
        #expect(html == "<html><body><h1>Hi</h1><p>a &lt; b<br>next</p>\n</body></html>")
    }

    @Test func entitiesCarryReadableText() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "intents-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("<title>Board</title><body><script>x()</script><p>Revenue is up</p></body>".utf8).write(to: root.appending(path: "Board.html"))
        let library = Library(root: root)
        library.refreshNow()
        let entity = library.entity(for: try #require(library.note(at: "Board.html")))
        #expect(entity.title == "Board")
        #expect(entity.text.contains("Revenue is up"))
        #expect(!entity.text.contains("x()"))
    }
}
