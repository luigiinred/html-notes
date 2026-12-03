import Foundation
import Testing
import WebKit
@testable import HTML_Notes

@MainActor
struct CommentTests {
    private func makeLibrary() throws -> (Library, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "comments-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("<title>Board</title><p>Revenue is up</p>".utf8).write(to: root.appending(path: "Board.html"))
        let library = Library(root: root)
        library.refreshNow()
        return (library, root)
    }

    private let anchor = CommentAnchor(target: .text, quote: "Revenue", prefix: "", suffix: " is up", source: nil, rect: .zero)

    @Test func threadsPersistAcrossLaunches() throws {
        let (library, root) = try makeLibrary()
        let comment = library.addComment(on: "Board.html", anchor: anchor, text: "Source?")
        try library.reply(to: comment.id, text: "From the Q3 sheet.", author: "Claude", isAgent: true)
        try library.setResolved(comment.id, true)

        let reopened = Library(root: root)
        reopened.refreshNow()
        let saved = try #require(reopened.comments(for: "Board.html").first)
        #expect(saved.messages.map(\.text) == ["Source?", "From the Q3 sheet."])
        #expect(saved.messages.last?.isAgent == true)
        #expect(saved.resolved)

        try reopened.reply(to: comment.id, text: "One more thing")
        #expect(reopened.comment(comment.id)?.comment.resolved == false)
        reopened.deleteComment(comment.id)
        #expect(reopened.comments(for: "Board.html").isEmpty)
    }

    @Test func mergeKeepsMessagesFromBothSides() {
        var local = NoteComment(quote: "x")
        local.messages = [.init(author: "You", text: "a", date: .init(timeIntervalSince1970: 1))]
        var remote = local
        remote.messages.append(.init(author: "Agent", isAgent: true, text: "b", date: .init(timeIntervalSince1970: 2)))
        remote.resolved = true
        local.messages.append(.init(author: "You", text: "c", date: .init(timeIntervalSince1970: 3)))

        let merged = NoteComment.merge(local, remote)
        #expect(merged.messages.map(\.text) == ["a", "b", "c"])
        #expect(merged.resolved)
    }

    @Test func agentToolsReadReplyAndResolve() throws {
        let (library, _) = try makeLibrary()
        let comment = library.addComment(on: "Board.html", anchor: anchor, text: "Is this right?")
        let note = try #require(library.note(at: "Board.html"))

        #expect(AgentChat.contextBlock(for: note, comments: library.comments(for: note.path)).contains("Is this right?"))
        #expect(try NoteTools.run("list_comments", input: [:], library: library).contains(comment.id.uuidString))
        _ = try NoteTools.run("reply_to_comment", input: ["id": comment.id.uuidString, "text": "Yes."], library: library)
        _ = try NoteTools.run("resolve_comment", input: ["id": comment.id.uuidString], library: library)
        #expect(try NoteTools.run("list_comments", input: [:], library: library) == "No comments.")
        #expect(library.comment(comment.id)?.comment.messages.last?.isAgent == true)
    }

    @Test func decodesCommentsWrittenByTheServer() throws {
        let json = """
        {"version":1,"notes":{},"collections":[],"comments":{"Board.html":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","target":"text",
        "quote":"Revenue","prefix":"","suffix":"","messages":[{"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","author":"Agent","isAgent":true,
        "text":"Checked.","date":"2026-12-03T16:50:22Z"}],"resolved":false,"created":"2026-12-03T16:50:22Z"}]}}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let metadata = try decoder.decode(LibraryMetadata.self, from: Data(json.utf8))
        #expect(metadata.comments["Board.html"]?.first?.messages.first?.isAgent == true)
    }

    @Test func bridgeParsesPageEvents() throws {
        let select = CommentBridge.event(from: ["type": "select", "target": "image", "quote": "Chart", "prefix": "0", "suffix": "img",
                                                "source": "chart.png", "rect": ["x": 10, "y": 20, "width": 30, "height": 40]])
        guard case .select(let anchor) = select else { Issue.record("Expected a selection"); return }
        #expect(anchor.target == .image)
        #expect(anchor.source == "chart.png")
        #expect(anchor.rect == CGRect(x: 10, y: 20, width: 30, height: 40))

        let id = UUID()
        guard case .open(let opened, _) = CommentBridge.event(from: ["type": "open", "id": id.uuidString]) else { Issue.record("Expected open"); return }
        #expect(opened == id)
    }

    @Test func pageHighlightsCommentsAndReportsSelections() async throws {
        let page = WebPageHarness()
        try await page.load("<html><body><p id='p'>Hello brave new world</p><img src='chart.png' alt='Sales chart' width='40' height='40'></body></html>")

        var text = NoteComment(quote: "brave new", prefix: "Hello ", suffix: " world")
        text.messages = [.init(author: "You", text: "?")]
        var image = NoteComment(target: .image, quote: "Sales chart", prefix: "0", suffix: "img", source: "chart.png")
        image.messages = [.init(author: "You", text: "?")]
        try await page.run("window.__htmlNotes.setComments(\(CommentBridge.json(for: [text, image])))")

        #expect(try await page.run("CSS.highlights.get('htmlnotes-comment').size") as? Int == 1)
        #expect(try await page.run("document.querySelector('img').getAttribute('data-htmlnotes-comment')") as? String == image.id.uuidString)

        try await page.run("""
        const node = document.getElementById('p').firstChild;
        const range = document.createRange(); range.setStart(node, 12); range.setEnd(node, 15);
        getSelection().removeAllRanges(); getSelection().addRange(range);
        """)
        let selected = try await page.run("window.__htmlNotes.contextAnchor()")
        guard case .select(let anchor) = CommentBridge.event(from: selected as Any) else { Issue.record("Expected a selection"); return }
        #expect(anchor.quote == "new")
        #expect(anchor.prefix == "Hello brave ")
        #expect(anchor.suffix == " world")

        try await page.run("""
        getSelection().removeAllRanges();
        document.querySelector('img').dispatchEvent(new MouseEvent('contextmenu', { bubbles: true }));
        """)
        let pictured = try await page.run("window.__htmlNotes.contextAnchor()")
        guard case .select(let imageAnchor) = CommentBridge.event(from: pictured as Any) else { Issue.record("Expected an image"); return }
        #expect(imageAnchor.target == .image)
        #expect(imageAnchor.source == "chart.png")
    }
}

@MainActor
private final class WebPageHarness: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let webView: WKWebView
    private var loaded: CheckedContinuation<Void, Error>?
    private var events: [CommentBridge.Event] = []

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(CommentBridge.userScript)
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakScriptHandler(self), name: CommentBridge.handlerName)
        webView.navigationDelegate = self
    }

    func load(_ html: String) async throws {
        try await withCheckedThrowingContinuation { continuation in
            loaded = continuation
            webView.loadHTMLString(html, baseURL: URL(string: "https://example.test/"))
        }
    }

    @discardableResult
    func run(_ script: String) async throws -> Any? {
        try await webView.callAsyncJavaScript(script.contains("return") || script.contains(";") ? script : "return \(script)", contentWorld: .page)
    }

    func nextEvent(timeout: Duration = .seconds(3)) async throws -> CommentBridge.Event? {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let index = events.firstIndex(where: { if case .clear = $0 { false } else { true } }) {
                return events.remove(at: index)
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded?.resume()
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loaded?.resume(throwing: error)
        loaded = nil
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let event = CommentBridge.event(from: message.body) { events.append(event) }
    }
}
