import Foundation

/// Renders a note to a PDF file for sharing.
@MainActor
enum NotePDF {
    static func export(_ note: Note, root: URL) async -> URL? {
        let renderer = PageSnapshotter(size: CGSize(width: 820, height: 1100))
        let data: Data?
        switch note.kind {
        case .html:
            data = await renderer.pdf { $0.loadFileURL(note.url, allowingReadAccessTo: root) }
        case .markdown:
            guard let text = Library.readText(note.url) else { return nil }
            let html = Markdown.document(text, title: note.title)
            data = await renderer.pdf { $0.loadHTMLString(html, baseURL: note.url.deletingLastPathComponent()) }
        }
        guard let data else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: "PDF \(UUID().uuidString)", directoryHint: .isDirectory)
        let name = note.title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        let url = folder.appending(path: (name.isEmpty ? "Note" : name) + ".pdf")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }
}
