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

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private var loaded: Content?

        func load(_ content: Content, into webView: WKWebView) {
            guard content != loaded else { return }
            loaded = content
            switch content {
            case .file(let url, let readAccess, _):
                webView.loadFileURL(url, allowingReadAccessTo: readAccess)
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
        #if !os(macOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        let webView = WKWebView(frame: .zero, configuration: configuration)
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
        context.coordinator.load(content, into: webView)
    }
}
#else
extension HTMLWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        makeWebView(context.coordinator)
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.load(content, into: webView)
    }
}
#endif
