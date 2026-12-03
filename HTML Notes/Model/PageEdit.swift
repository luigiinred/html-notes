import Foundation

/// Applies edits made on a rendered HTML page back to the note's source.
/// The page names an element by tag, its text before the edit, and which match it is.
enum PageEdit {
    struct Target: Hashable, Sendable {
        var tag: String
        var text: String
        var occurrence: Int
    }

    struct Element: Hashable, Sendable {
        var tag: String
        var outer: NSRange
        var inner: NSRange
    }

    nonisolated static func replacingInner(of target: Target, with inner: String, in html: String) -> String? {
        guard let element = find(target, in: html) else { return nil }
        return (html as NSString).replacingCharacters(in: element.inner, with: inner)
    }

    nonisolated static func inserting(_ block: String, near target: Target, after: Bool, in html: String) -> String? {
        guard let element = find(target, in: html) else { return nil }
        let location = after ? element.outer.upperBound : element.outer.location
        return (html as NSString).replacingCharacters(in: NSRange(location: location, length: 0), with: "\n" + block + "\n")
    }

    nonisolated static func find(_ target: Target, in html: String) -> Element? {
        let ns = html as NSString
        let tag = target.tag.lowercased()
        let matches = elements(in: html).filter { $0.tag == tag && plainText(ns.substring(with: $0.inner)) == target.text }
        return matches.indices.contains(target.occurrence) ? matches[target.occurrence] : nil
    }

    private nonisolated static let voidTags: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]
    private nonisolated static let token = try! NSRegularExpression(
        pattern: #"<!--[\s\S]*?-->|<(script|style|template|textarea|title|noscript)\b[^>]*>[\s\S]*?</\1\s*>|<(/?)([a-zA-Z][\w:-]*)((?:[^>"']|"[^"]*"|'[^']*')*)>"#,
        options: [.caseInsensitive])

    /// Every closed element in source order, skipping comments and raw-text elements.
    nonisolated static func elements(in html: String) -> [Element] {
        let ns = html as NSString
        var stack: [(tag: String, start: Int, innerStart: Int)] = []
        var result: [Element] = []
        for match in token.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            guard match.range(at: 3).location != NSNotFound else { continue }
            let name = ns.substring(with: match.range(at: 3)).lowercased()
            let closing = match.range(at: 2).length > 0
            let attributes = match.range(at: 4).location == NSNotFound ? "" : ns.substring(with: match.range(at: 4))
            if closing {
                guard let index = stack.lastIndex(where: { $0.tag == name }) else { continue }
                let open = stack[index]
                stack.removeSubrange(index...)
                result.append(Element(tag: name,
                                      outer: NSRange(location: open.start, length: match.range.upperBound - open.start),
                                      inner: NSRange(location: open.innerStart, length: match.range.location - open.innerStart)))
            } else if !voidTags.contains(name), !attributes.hasSuffix("/") {
                stack.append((name, match.range.location, match.range.upperBound))
            }
        }
        return result.sorted { $0.outer.location < $1.outer.location }
    }

    /// The text the way the page's `textContent` reads it, with whitespace collapsed.
    nonisolated static func plainText(_ html: String) -> String {
        let stripped = html
            .replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<(script|style)\b[^>]*>[\s\S]*?</\1\s*>"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeEntities(stripped).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private nonisolated static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "mdash": "—", "ndash": "–", "hellip": "…", "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”",
        "middot": "·", "times": "×", "bull": "•", "copy": "©", "reg": "®", "trade": "™", "deg": "°",
        "rarr": "→", "larr": "←", "uarr": "↑", "darr": "↓", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢",
        "frac12": "½", "frac14": "¼", "frac34": "¾", "check": "✓", "star": "☆", "hearts": "♥", "minus": "−", "plusmn": "±",
    ]
    private nonisolated static let entity = try! NSRegularExpression(pattern: "&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);")

    nonisolated static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let ns = text as NSString
        var output = ""
        var last = 0
        for match in entity.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            output += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let body = ns.substring(with: match.range(at: 1))
            var value: String?
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                value = UInt32(body.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else if body.hasPrefix("#") {
                value = UInt32(body.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else {
                value = named[body]
            }
            output += value ?? ns.substring(with: match.range)
            last = match.range.upperBound
        }
        return output + ns.substring(from: last)
    }
}
