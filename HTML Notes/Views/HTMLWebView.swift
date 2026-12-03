import SwiftUI
import WebKit

extension EnvironmentValues {
    /// Off in snapshot tests: offscreen renderers crash when a WKWebView finishes loading mid-capture.
    @Entry var rendersWebContent = true
}

/// A full WebKit view: JavaScript, CDN scripts, canvas, and relative assets beside the file all work.
struct HTMLWebView {
    enum Content: Equatable {
        case file(URL, readAccess: URL, version: Date)
        case html(String, baseURL: URL?)
        /// Generated HTML written inside `readAccess`, so relative images beside the note load.
        case rendered(String, folder: URL, readAccess: URL)
    }

    let content: Content
    var comments: [NoteComment] = []
    var focusComment: UUID?
    /// JSON the kit's breadcrumb and subpage components read, as `window.__hnNav`.
    var pageContext: String?
    /// Text can be typed into and files dropped onto the page.
    var editable = false
    var onOpenFile: ((URL) -> Void)?
    var onComment: ((CommentBridge.Event) -> Void)?

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private var loaded: Content?
        private var commentsJSON = "[]"
        private var focused: UUID?
        var onComment: ((CommentBridge.Event) -> Void)?
        var onOpenFile: ((URL) -> Void)?
        private var context: String?
        private(set) var editable = false

        func update(editable: Bool, in webView: WKWebView) {
            guard editable != self.editable else { return }
            self.editable = editable
            webView.evaluateJavaScript(PageEditor.script(editing: editable))
        }

        func update(context: String?, in webView: WKWebView) {
            guard context != self.context else { return }
            self.context = context
            pushContext(to: webView)
        }

        private func pushContext(to webView: WKWebView) {
            guard let context else { return }
            webView.evaluateJavaScript("window.__hnNav = \(context); window.__hnSetNav && window.__hnSetNav(window.__hnNav)")
        }

        func update(comments: [NoteComment], focus: UUID?, in webView: WKWebView) {
            let json = CommentBridge.json(for: comments)
            if json != commentsJSON {
                commentsJSON = json
                pushComments(to: webView)
            }
            if focus != focused {
                focused = focus
                if let focus { webView.evaluateJavaScript("window.__htmlNotes && window.__htmlNotes.focus('\(focus.uuidString)')") }
            }
        }

        private func pushComments(to webView: WKWebView) {
            webView.evaluateJavaScript("window.__htmlNotes && window.__htmlNotes.setComments(\(commentsJSON))")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            pushComments(to: webView)
            pushContext(to: webView)
            if editable { webView.evaluateJavaScript(PageEditor.script(editing: true)) }
            if let restoreScroll {
                self.restoreScroll = nil
                webView.evaluateJavaScript(restoreScroll)
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let event = CommentBridge.event(from: message.body) { onComment?(event) }
        }

        private var restoreScroll: String?

        func composeComment(in webView: WKWebView) {
            webView.evaluateJavaScript("window.__htmlNotes && window.__htmlNotes.contextAnchor()") { [weak self] result, _ in
                guard let result, case .select(let anchor) = CommentBridge.event(from: result) else { return }
                self?.onComment?(.compose(anchor))
            }
        }

        func load(_ content: Content, into webView: WKWebView) {
            guard content != loaded else { return }
            let previous = loaded
            loaded = content
            switch content {
            case .file(let url, let readAccess, _):
                if case .file(let old, _, _) = previous, old == url {
                    // A changed file reloads in place, keeping your scroll position.
                    webView.evaluateJavaScript("[window.scrollX, window.scrollY]") { [weak self] result, _ in
                        if let point = result as? [NSNumber], point.count == 2 { self?.restoreScroll = "window.scrollTo(\(point[0]), \(point[1]))" }
                        webView.loadFileURL(url, allowingReadAccessTo: readAccess)
                    }
                } else {
                    webView.loadFileURL(url, allowingReadAccessTo: readAccess)
                }
            case .html(let html, let baseURL):
                webView.loadHTMLString(html, baseURL: baseURL)
            case .rendered(let html, let folder, let readAccess):
                let file = readAccess.appending(path: "\(Library.metadataDirectory)/preview.html")
                let base = "<base href=\"\(folder.absoluteString.hasSuffix("/") ? folder.absoluteString : folder.absoluteString + "/")\">"
                let page = html.replacingOccurrences(of: "<head>", with: "<head>" + base, options: [], range: html.range(of: "<head>"))
                do {
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(page.utf8).write(to: file, options: .atomic)
                    webView.loadFileURL(file, allowingReadAccessTo: readAccess)
                } catch {
                    webView.loadHTMLString(html, baseURL: folder)
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            if navigationAction.navigationType == .linkActivated, let onOpenFile,
               let url = navigationAction.request.url, url.isFileURL,
               url.path(percentEncoded: false) != webView.url?.path(percentEncoded: false) {
                onOpenFile(url)
                return .cancel
            }
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               ["http", "https", "mailto", "tel"].contains(scheme) {
                Platform.open(url)
                return .cancel
            }
            return .allow
        }

        /// File-provider folders can refuse WebKit's read access; fall back to loading the source inline.
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            switch loaded {
            case .file(let url, _, _):
                if let html = Library.readText(url) { webView.loadHTMLString(html, baseURL: url.deletingLastPathComponent()) }
            case .rendered(let html, let folder, _):
                webView.loadHTMLString(html, baseURL: folder)
            default:
                break
            }
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url { Platform.open(url) }
            return nil
        }
    }

    @MainActor func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    fileprivate func makeWebView(_ coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.userContentController.addUserScript(CommentBridge.userScript)
        configuration.userContentController.addUserScript(PageEditor.userScript)
        configuration.userContentController.add(WeakScriptHandler(coordinator), name: CommentBridge.handlerName)
        #if !os(macOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        let webView = NoteWebView(frame: .zero, configuration: configuration)
        webView.onAddComment = { [weak coordinator, weak webView] in
            guard let coordinator, let webView else { return }
            coordinator.composeComment(in: webView)
        }
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        webView.isInspectable = true
        webView.allowsBackForwardNavigationGestures = true
        return webView
    }
}

#if os(macOS)
extension HTMLWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        makeWebView(context.coordinator)
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onComment = onComment
        context.coordinator.onOpenFile = onOpenFile
        context.coordinator.update(editable: editable, in: webView)
        context.coordinator.load(content, into: webView)
        context.coordinator.update(comments: comments, focus: focusComment, in: webView)
        context.coordinator.update(context: pageContext, in: webView)
    }
}
#else
extension HTMLWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        makeWebView(context.coordinator)
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onComment = onComment
        context.coordinator.onOpenFile = onOpenFile
        context.coordinator.update(editable: editable, in: webView)
        context.coordinator.load(content, into: webView)
        context.coordinator.update(comments: comments, focus: focusComment, in: webView)
        context.coordinator.update(context: pageContext, in: webView)
    }
}
#endif

/// Adds "Add Comment" to the page's right-click menu on Mac and to the selection menu on iOS.
final class NoteWebView: WKWebView {
    var onAddComment: (() -> Void)?

    #if os(macOS)
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        guard onAddComment != nil, menu.items.contains(where: { $0.identifier?.rawValue.contains("Copy") == true }) else { return }
        let item = NSMenuItem(title: "Add Comment", action: #selector(addComment), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "text.bubble", accessibilityDescription: nil)
        menu.insertItem(.separator(), at: 0)
        menu.insertItem(item, at: 0)
    }
    #else
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard onAddComment != nil else { return }
        let action = UIAction(title: "Comment", image: UIImage(systemName: "text.bubble")) { [weak self] _ in self?.onAddComment?() }
        builder.insertChild(UIMenu(options: .displayInline, children: [action]), atStartOfMenu: .standardEdit)
    }
    #endif

    @objc private func addComment() { onAddComment?() }
}
