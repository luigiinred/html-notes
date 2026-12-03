import Foundation

/// A small Markdown-to-HTML renderer for notes: CommonMark blocks plus tables, task lists,
/// strikethrough and highlight. Single newlines inside a paragraph become line breaks, as in Apple Notes.
enum Markdown {
    static func html(_ source: String) -> String {
        let body = NoteParser.frontmatter(source.replacingOccurrences(of: "\r\n", with: "\n")).body
        return renderBlocks(body.components(separatedBy: "\n"))
    }

    static func document(_ source: String, title: String) -> String {
        """
        <!doctype html>
        <html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(TextTools.escapeHTML(title))</title>
        <style>\(stylesheet)</style>
        </head><body><article>
        \(html(source))
        </article></body></html>
        """
    }

    // MARK: Blocks

    static func renderBlocks(_ lines: [String]) -> String {
        var out = ""
        var paragraph: [String] = []
        var i = 0

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            out += "<p>" + paragraph.map(inline).joined(separator: "<br>\n") + "</p>\n"
            paragraph = []
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph()
                let fence = String(trimmed.prefix(3))
                let language = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i])
                    i += 1
                }
                i += 1
                let classAttribute = language.isEmpty ? "" : " class=\"language-\(TextTools.escapeHTML(language))\""
                out += "<pre><code\(classAttribute)>\(TextTools.escapeHTML(code.joined(separator: "\n")))</code></pre>\n"
                continue
            }

            if let heading = heading(trimmed) {
                flushParagraph()
                out += "<h\(heading.level)>\(inline(heading.text))</h\(heading.level)>\n"
                i += 1
                continue
            }

            if isRule(trimmed) {
                flushParagraph()
                out += "<hr>\n"
                i += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quoted: [String] = []
                while i < lines.count {
                    let current = lines[i].trimmingCharacters(in: .whitespaces)
                    guard current.hasPrefix(">") else { break }
                    var content = String(current.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoted.append(content)
                    i += 1
                }
                out += "<blockquote>\n\(renderBlocks(quoted))</blockquote>\n"
                continue
            }

            if trimmed.hasPrefix("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                flushParagraph()
                let (table, next) = renderTable(lines, from: i)
                out += table
                i = next
                continue
            }

            if listMarker(line) != nil, paragraph.isEmpty || listMarker(line)?.indent == 0 {
                flushParagraph()
                let (list, next) = renderList(lines, from: i)
                out += list
                i = next
                continue
            }

            if paragraph.isEmpty, isHTMLBlockStart(trimmed) {
                var block: [String] = []
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    block.append(lines[i])
                    i += 1
                }
                out += block.joined(separator: "\n") + "\n"
                continue
            }

            paragraph.append(trimmed)
            i += 1
        }
        flushParagraph()
        return out
    }

    private static func heading(_ line: String) -> (level: Int, text: String)? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
        return (hashes, text.trimmingCharacters(in: CharacterSet(charactersIn: "#")).trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func isHTMLBlockStart(_ line: String) -> Bool {
        TextTools.firstMatch(line, "^</?(div|table|details|summary|section|figure|iframe|svg|canvas|script|style|video|audio|img|p|h[1-6]|ul|ol|pre|blockquote|hr|br)\\b", options: .caseInsensitive) != nil
    }

    // MARK: Lists

    struct ListMarker: Equatable {
        var indent: Int
        var ordered: Bool
        var start: Int
        var content: String
    }

    static func listMarker(_ line: String) -> ListMarker? {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let indent = leading.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let rest = line.dropFirst(leading.count)
        if let first = rest.first, "-*+".contains(first), rest.dropFirst().first == " " {
            return ListMarker(indent: indent, ordered: false, start: 1, content: String(rest.dropFirst(2)))
        }
        let digits = rest.prefix(while: \.isNumber)
        if !digits.isEmpty, digits.count < 10 {
            let after = rest.dropFirst(digits.count)
            if let delimiter = after.first, delimiter == "." || delimiter == ")", after.dropFirst().first == " " {
                return ListMarker(indent: indent, ordered: true, start: Int(digits) ?? 1, content: String(after.dropFirst(2)))
            }
        }
        return nil
    }

    private static func indentation(_ line: String) -> Int {
        line.prefix(while: { $0 == " " || $0 == "\t" }).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private static func dedent(_ line: String, by count: Int) -> String {
        var removed = 0
        var index = line.startIndex
        while index < line.endIndex, removed < count, line[index] == " " || line[index] == "\t" {
            removed += line[index] == "\t" ? 4 : 1
            index = line.index(after: index)
        }
        return String(line[index...])
    }

    static func renderList(_ lines: [String], from start: Int) -> (String, Int) {
        guard let first = listMarker(lines[start]) else { return ("", start + 1) }
        let base = first.indent
        var items: [[String]] = []
        var i = start

        while i < lines.count {
            let line = lines[i]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                var next = i + 1
                while next < lines.count, lines[next].trimmingCharacters(in: .whitespaces).isEmpty { next += 1 }
                guard next < lines.count else { break }
                if let marker = listMarker(lines[next]), marker.indent == base, marker.ordered == first.ordered {
                    i = next
                    continue
                }
                if indentation(lines[next]) > base, !items.isEmpty {
                    items[items.count - 1].append("")
                    i = next
                    continue
                }
                break
            }
            if let marker = listMarker(line), marker.indent <= base {
                guard marker.indent == base, marker.ordered == first.ordered else { break }
                items.append([marker.content])
                i += 1
                continue
            }
            guard !items.isEmpty else { break }
            if indentation(line) > base {
                items[items.count - 1].append(dedent(line, by: base + 2))
            } else {
                items[items.count - 1].append(line.trimmingCharacters(in: .whitespaces))
            }
            i += 1
        }

        var hasTasks = false
        var body = ""
        for item in items {
            var content = item[0]
            var checkbox = ""
            if let task = TextTools.firstMatch(content, "^\\[( |x|X)\\]\\s+(.*)$") {
                hasTasks = true
                let checked = task[1].lowercased() == "x"
                checkbox = "<input type=\"checkbox\" disabled\(checked ? " checked" : "")> "
                content = task[2]
            }
            let rest = Array(item.dropFirst())
            let liClass = checkbox.isEmpty ? "" : " class=\"task\""
            if rest.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                body += "<li\(liClass)>\(checkbox)\(inline(content))</li>\n"
            } else {
                body += "<li\(liClass)>\(checkbox)\(inline(content))\n\(renderBlocks(rest))</li>\n"
            }
        }

        let tag = first.ordered ? "ol" : "ul"
        var attributes = ""
        if first.ordered, first.start != 1 { attributes += " start=\"\(first.start)\"" }
        if hasTasks { attributes += " class=\"tasks\"" }
        return ("<\(tag)\(attributes)>\n\(body)</\(tag)>\n", i)
    }

    // MARK: Tables

    private static func cells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let row = cells(line)
        return !row.isEmpty && row.allSatisfy { cell in
            !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" } && cell.contains("-")
        }
    }

    private static func renderTable(_ lines: [String], from start: Int) -> (String, Int) {
        let header = cells(lines[start])
        let alignments: [String] = cells(lines[start + 1]).map { cell in
            switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
            case (true, true): " style=\"text-align:center\""
            case (false, true): " style=\"text-align:right\""
            default: ""
            }
        }
        func align(_ index: Int) -> String { index < alignments.count ? alignments[index] : "" }

        var html = "<table>\n<thead><tr>"
        for (index, cell) in header.enumerated() { html += "<th\(align(index))>\(inline(cell))</th>" }
        html += "</tr></thead>\n<tbody>\n"
        var i = start + 2
        while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
            html += "<tr>"
            for (index, cell) in cells(lines[i]).enumerated() { html += "<td\(align(index))>\(inline(cell))</td>" }
            html += "</tr>\n"
            i += 1
        }
        html += "</tbody>\n</table>\n"
        return (html, i)
    }

    // MARK: Inline

    static func inline(_ text: String) -> String {
        var codeSpans: [String] = []
        var s = TextTools.replace(text, "`([^`]+)`") { groups in
            codeSpans.append(groups[1])
            return "\u{E000}\(codeSpans.count - 1)\u{E001}"
        }
        s = TextTools.escapeHTML(s)

        s = TextTools.replace(s, "!\\[([^\\]]*)\\]\\(([^)\\s]+)(?:\\s+&quot;[^&]*&quot;)?\\)") { g in
            let ext = (g[2].components(separatedBy: "?")[0] as NSString).pathExtension
            if !ext.isEmpty, Embed.kind(ofExtension: ext) != .image {
                return Embed.html(path: g[2].removingPercentEncoding ?? g[2], name: g[1].isEmpty ? ((g[2] as NSString).lastPathComponent) : g[1])
            }
            return "<img src=\"\(g[2])\" alt=\"\(g[1])\">"
        }
        s = TextTools.replace(s, "\\[([^\\]]+)\\]\\(([^)\\s]+)(?:\\s+&quot;[^&]*&quot;)?\\)") { g in
            "<a href=\"\(g[2])\">\(g[1])</a>"
        }
        s = TextTools.replace(s, "&lt;((?:https?|mailto):[^\\s&]+)&gt;") { g in
            "<a href=\"\(g[1])\">\(g[1])</a>"
        }
        s = TextTools.replace(s, "(?<![\"'=>/])\\bhttps?://[^\\s<]+[^\\s<.,;:!?)\\]'\"]") { g in
            "<a href=\"\(g[0])\">\(g[0])</a>"
        }
        s = TextTools.replace(s, "\\*\\*(?!\\s)(.+?)(?<!\\s)\\*\\*") { "<strong>\($0[1])</strong>" }
        s = TextTools.replace(s, "(?<!\\w)__(?!\\s)(.+?)(?<!\\s)__(?!\\w)") { "<strong>\($0[1])</strong>" }
        s = TextTools.replace(s, "(?<![\\*\\w])\\*(?![\\s\\*])(.+?)(?<![\\s\\*])\\*(?![\\*\\w])") { "<em>\($0[1])</em>" }
        s = TextTools.replace(s, "(?<![\\w])_(?![\\s_])(.+?)(?<![\\s_])_(?![\\w])") { "<em>\($0[1])</em>" }
        s = TextTools.replace(s, "~~(?!\\s)(.+?)(?<!\\s)~~") { "<del>\($0[1])</del>" }
        s = TextTools.replace(s, "==(?!\\s)(.+?)(?<!\\s)==") { "<mark>\($0[1])</mark>" }

        return TextTools.replace(s, "\u{E000}(\\d+)\u{E001}") { g in
            guard let index = Int(g[1]), index < codeSpans.count else { return g[0] }
            return "<code>\(TextTools.escapeHTML(codeSpans[index]))</code>"
        }
    }

    // MARK: Style

    static let stylesheet = """
    :root { color-scheme: light dark; --accent: #4F5BD5; --muted: rgba(127,127,127,.14); }
    @media (prefers-color-scheme: dark) { :root { --accent: #8C95F2; } }
    html { -webkit-text-size-adjust: 100%; }
    body { margin: 0; font: -apple-system-body; font-family: -apple-system, system-ui, sans-serif; line-height: 1.55; }
    article { max-width: 760px; margin: 0 auto; padding: 28px 28px 80px; }
    h1, h2, h3, h4 { line-height: 1.25; margin: 1.2em 0 .45em; }
    h1 { font-size: 1.9em; margin-top: .2em; }
    h2 { font-size: 1.45em; } h3 { font-size: 1.2em; }
    a { color: var(--accent); }
    p, ul, ol, blockquote, pre, table { margin: 0 0 .9em; }
    ul, ol { padding-left: 1.5em; }
    ul.tasks { list-style: none; padding-left: .3em; }
    li.task input { margin: 0 .5em 0 0; accent-color: var(--accent); transform: scale(1.15); }
    code { font-family: ui-monospace, Menlo, monospace; font-size: .9em; background: var(--muted); padding: .1em .35em; border-radius: 5px; }
    pre { background: var(--muted); padding: 14px 16px; border-radius: 12px; overflow-x: auto; }
    pre code { background: none; padding: 0; }
    blockquote { border-left: 3px solid var(--accent); padding: .1em 0 .1em 1em; color: color-mix(in srgb, CanvasText 72%, transparent); }
    hr { border: none; border-top: 1px solid var(--muted); margin: 1.6em 0; }
    table { border-collapse: collapse; width: 100%; font-size: .95em; }
    th, td { border: 1px solid var(--muted); padding: 6px 10px; text-align: left; }
    th { background: var(--muted); }
    img { max-width: 100%; border-radius: 10px; }
    mark { background: rgba(255, 214, 10, .45); color: inherit; border-radius: 3px; padding: 0 .15em; }
    """
}
