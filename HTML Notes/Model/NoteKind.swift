import Foundation
import UniformTypeIdentifiers

enum NoteKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case html, markdown

    var id: String { rawValue }

    init?(pathExtension: String) {
        switch pathExtension.lowercased() {
        case "html", "htm": self = .html
        case "md", "markdown", "txt", "text": self = .markdown
        default: return nil
        }
    }

    init?(searchToken: String) {
        switch searchToken.lowercased() {
        case "html", "htm": self = .html
        case "md", "markdown": self = .markdown
        default: return nil
        }
    }

    var fileExtension: String {
        switch self {
        case .html: "html"
        case .markdown: "md"
        }
    }

    var title: String {
        switch self {
        case .html: "HTML"
        case .markdown: "Markdown"
        }
    }

    var symbol: String {
        switch self {
        case .html: "chevron.left.forwardslash.chevron.right"
        case .markdown: "text.badge.star"
        }
    }

    static var importableTypes: [UTType] {
        [.html, UTType("net.daringfireball.markdown"), .plainText].compactMap { $0 }
    }
}
