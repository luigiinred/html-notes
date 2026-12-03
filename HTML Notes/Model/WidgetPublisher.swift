import Foundation
import WebKit
import WidgetKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Keeps the widgets' copy of recent notes current, with a picture of each note's first screen,
/// since a widget can't show a web page.
@MainActor
final class WidgetPublisher {
    static let count = 10
    static let snapshotCount = 6

    private var published: [WidgetNote]?
    private var snapshotter: PageSnapshotter?
    private var running: Task<Void, Never>?

    /// Starts an update unless one is still running, so slow pages never hold up the caller.
    func schedule(from library: Library) {
        guard running == nil else { return }
        running = Task {
            await update(from: library)
            running = nil
        }
    }

    func update(from library: Library) async {
        let recent = library.notes.sorted { $0.modified > $1.modified }.prefix(Self.count)
        if published == nil { published = WidgetShared.loadRecent() }
        var notes: [WidgetNote] = []
        for (index, note) in recent.enumerated() {
            let name = "\(Self.stableHash(note.path))-\(Int(note.file.modified.timeIntervalSince1970)).jpg"
            var snapshot: String?
            if index < Self.snapshotCount {
                if FileManager.default.fileExists(atPath: WidgetShared.snapshotURL(name).path) {
                    snapshot = name
                } else if let data = await render(note, root: library.root) {
                    try? data.write(to: WidgetShared.snapshotURL(name), options: .atomic)
                    snapshot = name
                }
            }
            notes.append(WidgetNote(path: note.path, title: note.title, isHTML: note.kind == .html, folder: note.folder,
                                    modified: note.file.modified, excerpt: note.file.excerpt, snapshot: snapshot))
        }
        guard notes != published else { return }
        published = notes
        try? WidgetShared.saveRecent(notes)
        removeSnapshots(except: Set(notes.compactMap(\.snapshot)))
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func render(_ note: Note, root: URL) async -> Data? {
        let snapshotter = snapshotter ?? PageSnapshotter()
        self.snapshotter = snapshotter
        switch note.kind {
        case .html:
            return await snapshotter.snapshot { $0.loadFileURL(note.url, allowingReadAccessTo: root) }
        case .markdown:
            guard let text = Library.readText(note.url) else { return nil }
            let html = Markdown.document(text, title: note.title)
            return await snapshotter.snapshot { $0.loadHTMLString(html, baseURL: note.url.deletingLastPathComponent()) }
        }
    }

    private func removeSnapshots(except keep: Set<String>) {
        let folder = WidgetShared.snapshotURL("")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(name) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    /// FNV-1a, so snapshot names stay the same across launches.
    nonisolated static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 36)
    }
}

/// Loads a page in an offscreen web view and returns a JPEG of its first screen, or the whole page as a PDF.
@MainActor
final class PageSnapshotter: NSObject, WKNavigationDelegate {
    let size: CGSize

    private let webView: WKWebView
    private var finished: CheckedContinuation<Void, Never>?

    init(size: CGSize = CGSize(width: 400, height: 420)) {
        self.size = size
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    func snapshot(_ load: (WKWebView) -> Void) async -> Data? {
        await render(load)
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(origin: .zero, size: size)
        guard let image = try? await webView.takeSnapshot(configuration: configuration) else { return nil }
        #if os(macOS)
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        #else
        return image.jpegData(compressionQuality: 0.8)
        #endif
    }

    func pdf(_ load: (WKWebView) -> Void) async -> Data? {
        await render(load)
        return try? await webView.pdf(configuration: WKPDFConfiguration())
    }

    private func render(_ load: (WKWebView) -> Void) async {
        #if os(iOS)
        // iOS only draws web views that are in a window.
        if webView.window == nil, let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            webView.frame = CGRect(origin: CGPoint(x: -size.width * 4, y: 0), size: size)
            window.insertSubview(webView, at: 0)
        }
        #endif
        await withCheckedContinuation { continuation in
            finished = continuation
            load(webView)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                self?.finish()
            }
        }
        _ = try? await webView.evaluateJavaScript("document.querySelectorAll('.hn-reveal').forEach(e => e.classList.add('in')); window.scrollTo(0, 0)")
        try? await Task.sleep(for: .milliseconds(900))
    }

    private func finish() {
        finished?.resume()
        finished = nil
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { finish() }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { finish() }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { finish() }
    }
}
