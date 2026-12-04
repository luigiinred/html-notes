import Foundation

/// Reads a note's title, tags, and searchable text out of its source.
enum NoteParser {
    struct Result: Equatable, Sendable {
        var title: String?
        var tags: [String] = []
        var plainText: String = ""
        var appleNotesID: String?
        /// A project's status, like active or done; nil when the note isn't a project.
        var projectStatus: String?
    }

    static let searchTextLimit = 40_000

    static func parse(_ source: String, kind: NoteKind) -> Result {
        switch kind {
        case .html:
            let tags = metaContent(source, names: ["tags", "keywords"]).flatMap(splitTags)
            return Result(
                title: htmlTitle(source),
                tags: unique(tags),
                plainText: htmlPlainText(source),
                appleNotesID: metaContent(source, names: ["apple-notes-id"]).first,
                projectStatus: metaContent(source, names: ["htmlnotes-kind"]).first?.lowercased() == "project"
                    ? (metaContent(source, names: ["project-status"]).first.flatMap(nonEmpty) ?? "active") : nil
            )
        case .markdown:
            let (fields, body) = frontmatter(source)
            let tags = (fields["tags"].map(splitTags) ?? []) + hashtags(in: body)
            return Result(
                title: fields["title"].flatMap(nonEmpty) ?? markdownTitle(body),
                tags: unique(tags),
                plainText: markdownPlainText(body),
                projectStatus: fields["kind"]?.lowercased() == "project" ? (fields["status"].flatMap(nonEmpty) ?? "active") : nil
            )
        }
    }

    // MARK: HTML

    static func htmlTitle(_ html: String) -> String? {
        if let title = TextTools.firstMatch(html, "<title[^>]*>([\\s\\S]*?)</title>", options: .caseInsensitive)?[1],
           let cleaned = nonEmpty(TextTools.collapseWhitespace(TextTools.decodeEntities(title))) {
            return cleaned
        }
        if let heading = TextTools.firstMatch(html, "<h1[^>]*>([\\s\\S]*?)</h1>", options: .caseInsensitive)?[1] {
            let text = TextTools.replace(heading, "<[^>]+>") { _ in "" }
            return nonEmpty(TextTools.collapseWhitespace(TextTools.decodeEntities(text)))
        }
        return nil
    }

    static func metaContent(_ html: String, names: Set<String>) -> [String] {
        TextTools.matches(html, "<meta\\b[^>]*>", options: .caseInsensitive).compactMap { match in
            let attributes = attributes(in: match[0])
            guard let name = attributes["name"]?.lowercased(), names.contains(name) else { return nil }
            return attributes["content"].map(TextTools.decodeEntities)
        }
    }

    private static func attributes(in tag: String) -> [String: String] {
        var result: [String: String] = [:]
        for match in TextTools.matches(tag, "([A-Za-z][\\w-]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')") {
            result[match[1].lowercased()] = match[2].isEmpty ? match[3] : match[2]
        }
        return result
    }

    static func htmlPlainText(_ html: String) -> String {
        var text = html
        for pattern in ["<head[\\s\\S]*?</head>", "<script[\\s\\S]*?</script>", "<style[\\s\\S]*?</style>", "<!--[\\s\\S]*?-->"] {
            text = TextTools.replace(text, pattern, options: .caseInsensitive) { _ in " " }
        }
        text = TextTools.replace(text, "<[^>]+>") { _ in " " }
        return clipped(TextTools.collapseWhitespace(TextTools.decodeEntities(text)))
    }

    // MARK: Markdown

    /// Splits off a leading `---` YAML block. Only flat `key: value` pairs and `- item` lists are read.
    static func frontmatter(_ markdown: String) -> (fields: [String: String], body: String) {
        let lines = markdown.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return ([:], markdown)
        }
        var fields: [String: String] = [:]
        var listKey: String?
        for line in lines[1..<end] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- "), let key = listKey {
                let item = String(trimmed.dropFirst(2))
                fields[key] = fields[key].map { $0.isEmpty ? item : "\($0), \(item)" } ?? item
                continue
            }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" {
                value = String(value.dropFirst().dropLast())
            }
            fields[key] = value
            listKey = value.isEmpty ? key : nil
        }
        return (fields, lines[(end + 1)...].joined(separator: "\n"))
    }

    static func markdownTitle(_ body: String) -> String? {
        for line in body.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard trimmed.hasPrefix("# ") else { return nil }
            return nonEmpty(String(trimmed.dropFirst(2)).trimmingCharacters(in: CharacterSet(charactersIn: " #")))
        }
        return nil
    }

    static func markdownPlainText(_ body: String) -> String {
        let stripped = TextTools.replace(body, "[#>*_`~\\[\\]|]|!\\[|\\]\\([^)]*\\)") { _ in " " }
        return clipped(TextTools.collapseWhitespace(stripped))
    }

    // MARK: Tags

    static func hashtags(in text: String) -> [String] {
        TextTools.matches(text, "(?:^|(?<=\\s))#([A-Za-z][\\w/-]*)").map { normalizeTag($0[1]) }
    }

    static func splitTags(_ raw: String) -> [String] {
        raw.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
            .split(separator: ",")
            .map { normalizeTag(String($0)) }
            .filter { !$0.isEmpty }
    }

    static func normalizeTag(_ tag: String) -> String {
        var trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        trimmed = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        while trimmed.hasPrefix("#") { trimmed.removeFirst() }
        return trimmed.lowercased()
    }

    static func unique(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func clipped(_ text: String) -> String {
        text.count > searchTextLimit ? String(text.prefix(searchTextLimit)) : text
    }
}
