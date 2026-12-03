import Foundation

/// Text edits behind the Markdown formatting bar. Offsets count UTF-16 units, like `NSRange`.
struct MarkdownEditing: Equatable {
    static let cursor = "\u{2063}"

    var text: String
    var selection: Range<Int>

    enum LineStyle: String, CaseIterable, Identifiable {
        case title, heading, subheading, body, bullet, numbered, checklist, quote

        var id: String { rawValue }

        var prefix: String {
            switch self {
            case .title: "# "
            case .heading: "## "
            case .subheading: "### "
            case .body: ""
            case .bullet: "- "
            case .numbered: "1. "
            case .checklist: "- [ ] "
            case .quote: "> "
            }
        }

        var label: String {
            switch self {
            case .title: "Title"
            case .heading: "Heading"
            case .subheading: "Subheading"
            case .body: "Body"
            case .bullet: "Bulleted List"
            case .numbered: "Numbered List"
            case .checklist: "Checklist"
            case .quote: "Quote"
            }
        }

        var symbol: String {
            switch self {
            case .title: "textformat.size.larger"
            case .heading: "textformat.size"
            case .subheading: "textformat.size.smaller"
            case .body: "text.alignleft"
            case .bullet: "list.bullet"
            case .numbered: "list.number"
            case .checklist: "checklist"
            case .quote: "text.quote"
            }
        }
    }

    enum Inline: String, CaseIterable, Identifiable {
        case bold, italic, strikethrough, highlight, code

        var id: String { rawValue }

        var marker: String {
            switch self {
            case .bold: "**"
            case .italic: "*"
            case .strikethrough: "~~"
            case .highlight: "=="
            case .code: "`"
            }
        }

        var label: String {
            switch self {
            case .bold: "Bold"
            case .italic: "Italic"
            case .strikethrough: "Strikethrough"
            case .highlight: "Highlight"
            case .code: "Inline Code"
            }
        }

        var symbol: String {
            switch self {
            case .bold: "bold"
            case .italic: "italic"
            case .strikethrough: "strikethrough"
            case .highlight: "highlighter"
            case .code: "chevron.left.forwardslash.chevron.right"
            }
        }
    }

    enum Block: String, CaseIterable, Identifiable {
        case table, codeBlock, divider, callout, toggle, link, image, date, mermaid

        var id: String { rawValue }

        var label: String {
            switch self {
            case .table: "Table"
            case .codeBlock: "Code Block"
            case .divider: "Divider"
            case .callout: "Callout"
            case .toggle: "Toggle"
            case .link: "Link"
            case .image: "Image from URL"
            case .date: "Today’s Date"
            case .mermaid: "Diagram"
            }
        }

        var symbol: String {
            switch self {
            case .table: "tablecells"
            case .codeBlock: "curlybraces"
            case .divider: "minus"
            case .callout: "lightbulb"
            case .toggle: "chevron.right.circle"
            case .link: "link"
            case .image: "photo"
            case .date: "calendar"
            case .mermaid: "point.3.connected.trianglepath.dotted"
            }
        }

        /// The inserted text, with `MarkdownEditing.cursor` marking where the cursor lands.
        func template(date: Date = .now) -> String {
            let c = MarkdownEditing.cursor
            return switch self {
            case .table: "| \(c) | |\n| --- | --- |\n| | |\n"
            case .codeBlock: "```\n\(c)\n```\n"
            case .divider: "---\n\(c)"
            case .callout: "> 💡 \(c)\n"
            case .toggle: "<details>\n<summary>\(c)</summary>\n\n</details>\n"
            case .link: "[\(c)](https://)"
            case .image: "![\(c)](https://)"
            case .date: date.formatted(date: .long, time: .omitted) + c
            case .mermaid: "```mermaid\ngraph LR\n  A[\(c)] --> B\n```\n"
            }
        }

        var isInline: Bool { [.link, .image, .date].contains(self) }
    }

    // MARK: Inline

    mutating func toggle(_ style: Inline) {
        let ns = text as NSString
        let marker = style.marker as NSString
        let m = marker.length
        let start = selection.lowerBound, end = selection.upperBound

        if start >= m, end + m <= ns.length,
           ns.substring(with: NSRange(location: start - m, length: m)) == style.marker,
           ns.substring(with: NSRange(location: end, length: m)) == style.marker {
            replace(NSRange(location: end, length: m), with: "")
            replace(NSRange(location: start - m, length: m), with: "")
            selection = (start - m)..<(end - m)
            return
        }
        let selected = ns.substring(with: NSRange(location: start, length: end - start))
        replace(NSRange(location: start, length: end - start), with: style.marker + selected + style.marker)
        selection = (start + m)..<(end + m)
    }

    // MARK: Lines

    private static let prefixPattern = try! NSRegularExpression(pattern: "^(\\s*)(#{1,6} |- \\[[ xX]\\] |[-*+] |\\d+[.)] |> )?")

    /// Applies a style to every line the selection touches. Applying a line's current style turns it back into body text.
    mutating func setLineStyle(_ style: LineStyle) {
        let ns = text as NSString
        let lines = ns.lineRange(for: NSRange(location: selection.lowerBound, length: selection.count))
        let block = ns.substring(with: lines)
        var parts = block.components(separatedBy: "\n")
        let trailingNewline = parts.last == "" && parts.count > 1
        if trailingNewline { parts.removeLast() }

        let current = parts.compactMap { Self.style(of: $0) }
        let turnOff = !parts.isEmpty && current.count == parts.count && current.allSatisfy { $0 == style }
        var number = 1
        let restyled = parts.map { line -> String in
            let (indent, content) = Self.split(line)
            guard !turnOff, style != .body else { return indent + content }
            if style == .numbered {
                defer { number += 1 }
                return indent + "\(number). " + content
            }
            return indent + style.prefix + content
        }
        let replacement = restyled.joined(separator: "\n") + (trailingNewline ? "\n" : "")
        replace(lines, with: replacement)
        let delta = (replacement as NSString).length - lines.length
        if parts.count == 1 {
            let lineEnd = lines.location + (restyled[0] as NSString).length
            selection = lineEnd..<lineEnd
        } else {
            selection = lines.location..<(lines.location + lines.length + delta - (trailingNewline ? 1 : 0))
        }
    }

    static func style(of line: String) -> LineStyle? {
        let content = line.drop { $0 == " " || $0 == "\t" }
        if content.hasPrefix("# ") { return .title }
        if content.hasPrefix("## ") { return .heading }
        if content.hasPrefix("### ") { return .subheading }
        if content.hasPrefix("- [ ] ") || content.hasPrefix("- [x] ") || content.hasPrefix("- [X] ") { return .checklist }
        if content.hasPrefix("- ") || content.hasPrefix("* ") || content.hasPrefix("+ ") { return .bullet }
        if content.hasPrefix("> ") { return .quote }
        if content.first?.isNumber == true, content.contains(". ") || content.contains(") "),
           let digits = content.firstIndex(where: { !$0.isNumber }), content[digits...].hasPrefix(". ") || content[digits...].hasPrefix(") ") {
            return .numbered
        }
        return nil
    }

    /// The indent and the line's text without its Markdown prefix.
    static func split(_ line: String) -> (indent: String, content: String) {
        let ns = line as NSString
        guard let match = prefixPattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return ("", line) }
        let indent = ns.substring(with: match.range(at: 1))
        return (indent, ns.substring(from: match.range.upperBound))
    }

    // MARK: Blocks

    mutating func insert(_ block: Block, date: Date = .now) {
        var snippet = block.template(date: date)
        let ns = text as NSString
        let start = selection.lowerBound
        let selected = ns.substring(with: NSRange(location: start, length: selection.count))
        if !selected.isEmpty, let bar = snippet.range(of: Self.cursor) {
            snippet.replaceSubrange(bar, with: selected + Self.cursor)
        }
        if !block.isInline {
            let atLineStart = start == 0 || ns.substring(with: NSRange(location: start - 1, length: 1)) == "\n"
            if !atLineStart { snippet = "\n" + snippet }
        }
        insertSnippet(snippet, replacing: NSRange(location: start, length: selection.count))
    }

    mutating func insertSnippet(_ snippet: String, replacing range: NSRange) {
        let cursor = (snippet as NSString).range(of: Self.cursor)
        let clean = cursor.location == NSNotFound ? snippet : (snippet as NSString).replacingCharacters(in: cursor, with: "")
        replace(range, with: clean)
        let at = range.location + (cursor.location == NSNotFound ? (clean as NSString).length : cursor.location)
        selection = at..<at
    }

    /// Inserts a link to a file that was copied next to the note.
    /// Puts a block of HTML on its own lines, which the Markdown renderer passes through.
    mutating func insertBlock(_ html: String) {
        let ns = text as NSString
        let start = selection.lowerBound
        let atLineStart = start == 0 || ns.substring(with: NSRange(location: start - 1, length: 1)) == "\n"
        insertSnippet((atLineStart ? "\n" : "\n\n") + html + "\n\n" + Self.cursor, replacing: NSRange(location: start, length: selection.count))
    }

    mutating func insertAttachment(name: String, relativePath: String, isImage: Bool) {
        let encoded = relativePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? relativePath
        let snippet = (isImage ? "![\(name)](\(encoded))" : "[\(name)](\(encoded))") + Self.cursor
        let ns = text as NSString
        let start = selection.lowerBound
        let atLineStart = start == 0 || ns.substring(with: NSRange(location: start - 1, length: 1)) == "\n"
        insertSnippet((atLineStart || !isImage ? "" : "\n") + snippet, replacing: NSRange(location: start, length: selection.count))
    }

    // MARK: Typing

    /// After Return, continues the list on the previous line, or ends it when that item was empty, like Apple Notes.
    /// Returns false when the edit wasn't a newline after a list item.
    mutating func continueList(after old: String) -> Bool {
        let ns = text as NSString
        let oldNS = old as NSString
        guard ns.length == oldNS.length + 1, selection.isEmpty, selection.lowerBound > 0,
              ns.substring(with: NSRange(location: selection.lowerBound - 1, length: 1)) == "\n" else { return false }
        let newline = selection.lowerBound - 1
        let previous = ns.lineRange(for: NSRange(location: newline, length: 0))
        let line = ns.substring(with: NSRange(location: previous.location, length: newline - previous.location))
        guard let style = Self.style(of: line), [.bullet, .numbered, .checklist, .quote].contains(style) else { return false }
        let (indent, content) = Self.split(line)
        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            replace(NSRange(location: previous.location, length: newline + 1 - previous.location), with: "\n")
            selection = (previous.location + 1)..<(previous.location + 1)
            return true
        }
        var prefix = style.prefix
        if style == .bullet, let bullet = line.drop(while: { $0 == " " || $0 == "\t" }).first { prefix = "\(bullet) " }
        if style == .numbered {
            let digits = line.drop { $0 == " " || $0 == "\t" }.prefix { $0.isNumber }
            prefix = "\((Int(digits) ?? 0) + 1). "
        }
        let insertion = indent + prefix
        replace(NSRange(location: selection.lowerBound, length: 0), with: insertion)
        let at = selection.lowerBound + (insertion as NSString).length
        selection = at..<at
        return true
    }

    /// The range of a `/` typed at the start of a line or after a space, which opens the block menu.
    func slashCommandRange(after old: String) -> NSRange? {
        let ns = text as NSString
        guard ns.length == (old as NSString).length + 1, selection.isEmpty, selection.lowerBound > 0 else { return nil }
        let slash = NSRange(location: selection.lowerBound - 1, length: 1)
        guard ns.substring(with: slash) == "/" else { return nil }
        if slash.location == 0 { return slash }
        let before = ns.substring(with: NSRange(location: slash.location - 1, length: 1))
        return before == "\n" || before == " " ? slash : nil
    }

    /// Toggles `- [ ]` and `- [x]` on the line with the cursor.
    mutating func toggleCheckbox() {
        let ns = text as NSString
        let line = ns.lineRange(for: NSRange(location: selection.lowerBound, length: 0))
        let content = ns.substring(with: line)
        for (from, to) in [("- [ ] ", "- [x] "), ("- [x] ", "- [ ] "), ("- [X] ", "- [ ] ")] {
            let found = (content as NSString).range(of: from)
            if found.location != NSNotFound {
                replace(NSRange(location: line.location + found.location, length: found.length), with: to)
                return
            }
        }
    }

    private mutating func replace(_ range: NSRange, with string: String) {
        text = (text as NSString).replacingCharacters(in: range, with: string)
    }
}

/// A Markdown note as Apple Notes shows it: a title line (stored as `# Title`) and the body under it.
enum MarkdownTitle {
    static func split(_ text: String) -> (title: String, body: String) {
        guard text.hasPrefix("# ") else { return ("", text) }
        let lineEnd = text.firstIndex(of: "\n") ?? text.endIndex
        let title = String(text[text.index(text.startIndex, offsetBy: 2)..<lineEnd])
        var rest = lineEnd < text.endIndex ? text[text.index(after: lineEnd)...] : ""
        if rest.hasPrefix("\n") { rest = rest.dropFirst() }
        return (title, String(rest))
    }

    static func compose(title: String, body: String) -> String {
        let title = title.replacingOccurrences(of: "\n", with: " ")
        return title.isEmpty ? body : "# \(title)\n\n" + body
    }

    /// UTF-16 length of everything before the body.
    static func bodyOffset(in text: String) -> Int {
        let parts = split(text)
        return (text as NSString).length - (parts.body as NSString).length
    }
}
