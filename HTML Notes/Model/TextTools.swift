import Foundation

enum TextTools {
    static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: options)
    }

    /// Replaces every match; `transform` receives the whole match at index 0 followed by its capture groups.
    static func replace(_ text: String, _ pattern: String, options: NSRegularExpression.Options = [], _ transform: ([String]) -> String) -> String {
        guard let re = regex(pattern, options) else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            result += transform(groups(match, in: ns))
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    static func matches(_ text: String, _ pattern: String, options: NSRegularExpression.Options = []) -> [[String]] {
        guard let re = regex(pattern, options) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { groups($0, in: ns) }
    }

    static func firstMatch(_ text: String, _ pattern: String, options: NSRegularExpression.Options = []) -> [String]? {
        guard let re = regex(pattern, options) else { return nil }
        let ns = text as NSString
        return re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)).map { groups($0, in: ns) }
    }

    private static func groups(_ match: NSTextCheckingResult, in ns: NSString) -> [String] {
        (0..<match.numberOfRanges).map {
            let range = match.range(at: $0)
            return range.location == NSNotFound ? "" : ns.substring(with: range)
        }
    }

    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&mdash;", "—"), ("&ndash;", "–"), ("&hellip;", "…")] {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        result = replace(result, "&#(x?)([0-9a-fA-F]+);") { groups in
            let value = groups[1].isEmpty ? UInt32(groups[2]) : UInt32(groups[2], radix: 16)
            return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? groups[0]
        }
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }

    static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func sanitizedFileName(_ name: String) -> String {
        var cleaned = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        if cleaned.count > 120 { cleaned = String(cleaned.prefix(120)).trimmingCharacters(in: .whitespaces) }
        return cleaned.isEmpty ? "Untitled" : cleaned
    }
}
