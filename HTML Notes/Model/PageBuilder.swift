import Foundation

/// Builds and grows simple kit pages from plain text, for agents that can't write HTML reliably.
enum PageBuilder {
    static func page(title: String, summary: String) -> String {
        let blank = Library.template(for: .html, title: title)
        let body = """
        <main class="hn-page">
        <header class="hn-hero"><h1 class="hn-title">\(TextTools.escapeHTML(title))</h1>\(summary.isEmpty ? "" : "<p class=\"hn-lede\">\(inline(summary))</p>")</header>
        </main>
        """
        guard let start = blank.range(of: "<body>"), let end = blank.range(of: "</body>") else { return blank }
        return blank.replacingCharacters(in: start.upperBound..<end.lowerBound, with: "\n" + body + "\n")
    }

    /// Adds a section, or replaces the section that already has this heading.
    static func setSection(_ heading: String, text: String, in html: String) -> String {
        let id = slug(heading)
        let section = """
        <section class="hn-section" id="\(id)" data-nav="\(TextTools.escapeHTML(heading))">
        <h2 class="hn-h2">\(TextTools.escapeHTML(heading))</h2>
        \(blocks(text))
        </section>
        """
        if let existing = html.range(of: "<section class=\"hn-section\" id=\"\(id)\""),
           let close = html.range(of: "</section>", range: existing.upperBound..<html.endIndex) {
            return html.replacingCharacters(in: existing.lowerBound..<close.upperBound, with: section)
        }
        let anchor = html.range(of: "</main>", options: .backwards) ?? html.range(of: "</body>", options: [.caseInsensitive, .backwards])
        guard let anchor else { return html + "\n" + section }
        return html.replacingCharacters(in: anchor.lowerBound..<anchor.lowerBound, with: section + "\n")
    }

    static func headings(in html: String) -> [String] {
        html.components(separatedBy: "<h2 class=\"hn-h2\">").dropFirst().compactMap { $0.components(separatedBy: "</h2>").first }
    }

    static func blocks(_ text: String) -> String {
        var html: [String] = []
        var list: [String] = []
        func flush() {
            guard !list.isEmpty else { return }
            html.append("<ul>" + list.map { "<li>\(inline($0))</li>" }.joined() + "</ul>")
            list = []
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                list.append(String(line.dropFirst(2)))
            } else {
                flush()
                if !line.isEmpty { html.append("<p>\(inline(line))</p>") }
            }
        }
        flush()
        return html.joined(separator: "\n")
    }

    private static func inline(_ text: String) -> String {
        TextTools.escapeHTML(text)
            .replacingOccurrences(of: "\\*\\*(.+?)\\*\\*", with: "<strong>$1</strong>", options: .regularExpression)
    }

    private static func slug(_ text: String) -> String {
        let cleaned = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return String(cleaned).split(separator: "-").joined(separator: "-")
    }
}
