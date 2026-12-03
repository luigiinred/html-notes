import Foundation
import UniformTypeIdentifiers

enum NoteKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case html, markdown, text

    var id: String { rawValue }

    init?(pathExtension: String) {
        switch pathExtension.lowercased() {
        case "html", "htm": self = .html
        case "md", "markdown": self = .markdown
        case "txt", "text": self = .text
        default: return nil
        }
    }

    init?(searchToken: String) {
        switch searchToken.lowercased() {
        case "html", "htm": self = .html
        case "md", "markdown": self = .markdown
        case "txt", "text": self = .text
        default: return nil
        }
    }

    var fileExtension: String {
        switch self {
        case .html: "html"
        case .markdown: "md"
        case .text: "txt"
        }
    }

    var title: String {
        switch self {
        case .html: "HTML"
        case .markdown: "Markdown"
        case .text: "Plain Text"
        }
    }

    var symbol: String {
        switch self {
        case .html: "chevron.left.forwardslash.chevron.right"
        case .markdown: "text.badge.star"
        case .text: "text.alignleft"
        }
    }

    static var importableTypes: [UTType] {
        [.html, UTType("net.daringfireball.markdown"), .plainText].compactMap { $0 }
    }
}
