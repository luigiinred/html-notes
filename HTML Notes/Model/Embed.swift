import Foundation
import UniformTypeIdentifiers

/// The markup for a file shown inside a note: images, PDFs, video and audio inline, anything else as a file card.
/// Inline styles keep it readable in notes that don't use the kit.
enum Embed {
    enum Kind { case image, pdf, video, audio, file }

    static func kind(ofExtension ext: String) -> Kind {
        guard let type = UTType(filenameExtension: ext.lowercased()) else { return .file }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        return .file
    }

    /// `path` is relative to the note's folder; `size` is in bytes when known.
    static func html(path: String, name: String, size: Int? = nil) -> String {
        let src = TemplateRenderer.escape(path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)
        let title = TemplateRenderer.escape(name)
        let ext = (path as NSString).pathExtension
        let detail = [ext.uppercased(), size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let caption = "<figcaption style=\"display:flex;justify-content:space-between;gap:12px;margin-top:8px;font-size:13px;opacity:.75\"><a href=\"\(src)\">\(title)</a><span>\(detail)</span></figcaption>"
        switch kind(ofExtension: ext) {
        case .image:
            return "<figure class=\"hn-embed image\" style=\"margin:1.5em 0\"><img src=\"\(src)\" alt=\"\(title)\" loading=\"lazy\" style=\"display:block;max-width:100%;height:auto;border-radius:12px\"><figcaption style=\"margin-top:8px;font-size:13px;opacity:.75\">\(title)</figcaption></figure>"
        case .pdf:
            return "<figure class=\"hn-embed pdf\" style=\"margin:1.5em 0\"><iframe src=\"\(src)#view=FitH\" title=\"\(title)\" loading=\"lazy\" style=\"display:block;width:100%;height:min(80vh,900px);border:1px solid rgb(128 128 128 / .25);border-radius:12px;background:#fff\"></iframe>\(caption)</figure>"
        case .video:
            return "<figure class=\"hn-embed video\" style=\"margin:1.5em 0\"><video src=\"\(src)\" controls playsinline preload=\"metadata\" style=\"display:block;width:100%;border-radius:12px;background:#000\"></video>\(caption)</figure>"
        case .audio:
            return "<figure class=\"hn-embed audio\" style=\"margin:1.5em 0\"><audio src=\"\(src)\" controls preload=\"metadata\" style=\"display:block;width:100%\"></audio>\(caption)</figure>"
        case .file:
            return "<figure class=\"hn-embed file\" style=\"margin:1.5em 0\"><a class=\"hn-file\" href=\"\(src)\" style=\"display:flex;align-items:center;gap:14px;padding:14px 16px;border:1px solid rgb(128 128 128 / .3);border-radius:12px;text-decoration:none;color:inherit\"><span style=\"display:grid;place-items:center;width:40px;height:48px;border-radius:6px;background:rgb(128 128 128 / .15);font:700 11px system-ui\">\(TemplateRenderer.escape(ext.uppercased().prefix(4).description))</span><span style=\"display:grid;gap:2px\"><b>\(title)</b><small style=\"opacity:.7\">\(detail)</small></span></a></figure>"
        }
    }

    /// Puts an embed at a UTF-16 offset in an HTML note, or before the end of its main content.
    static func insert(_ block: String, into html: String, at offset: Int?) -> String {
        let ns = html as NSString
        let location: Int
        if let offset {
            location = min(max(offset, 0), ns.length)
        } else if let end = html.range(of: "</main>", options: [.caseInsensitive, .backwards]) ?? html.range(of: "<script id=\"hn-kit-js\"") ?? html.range(of: "</body>", options: [.caseInsensitive, .backwards]) {
            location = NSRange(end, in: html).location
        } else {
            location = ns.length
        }
        return ns.replacingCharacters(in: NSRange(location: location, length: 0), with: "\n" + block + "\n")
    }
}
