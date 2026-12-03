import Foundation

/// A value a template is filled with: text, a list, or a set of named fields.
indirect enum TemplateValue: Hashable, Sendable {
    case string(String)
    case list([TemplateValue])
    case object([String: TemplateValue])

    init(json: Any) {
        switch json {
        case let string as String: self = .string(string)
        case let number as NSNumber: self = .string(number.stringValue)
        case let array as [Any]: self = .list(array.map(TemplateValue.init(json:)))
        case let dictionary as [String: Any]: self = .object(dictionary.mapValues(TemplateValue.init(json:)))
        default: self = .string("")
        }
    }

    var json: Any {
        switch self {
        case .string(let string): string
        case .list(let items): items.map(\.json)
        case .object(let fields): fields.mapValues(\.json)
        }
    }

    var isEmpty: Bool {
        switch self {
        case .string(let string): string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .list(let items): items.allSatisfy(\.isEmpty)
        case .object(let fields): fields.values.allSatisfy(\.isEmpty)
        }
    }

    subscript(_ key: String) -> TemplateValue? {
        if case .object(let fields) = self { return fields[key] }
        return nil
    }

    var string: String? {
        if case .string(let string) = self { return string }
        return nil
    }
}

struct NoteTemplate: Identifiable, Hashable, Sendable {
    struct Field: Codable, Hashable, Sendable {
        enum Kind: String, Codable, Sendable { case string, text, list, items, image }
        let name: String
        let type: Kind
        let label: String
        var hint: String?
        var fields: [Field]?
    }

    let id: String
    let title: String
    let category: String
    let symbol: String
    let description: String
    let theme: String
    let fields: [Field]
    let sample: TemplateValue
    /// The page with its manifest removed, still holding `{{slots}}`.
    let source: String

    private struct Manifest: Decodable {
        let id, title, category, symbol, description: String
        let theme: String?
        let fields: [Field]
    }

    static let manifestPattern = #"<script type="application/json" id="htmlnotes-template">([\s\S]*?)</script>\s*"#

    init?(html: String) {
        guard let regex = try? NSRegularExpression(pattern: Self.manifestPattern),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let body = Range(match.range(at: 1), in: html),
              let whole = Range(match.range, in: html) else { return nil }
        let data = Data(html[body].utf8)
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        id = manifest.id
        title = manifest.title
        category = manifest.category
        symbol = manifest.symbol
        description = manifest.description
        theme = manifest.theme ?? "studio"
        fields = manifest.fields
        sample = TemplateValue(json: object["sample"] ?? [:])
        source = html.replacingCharacters(in: whole, with: "")
    }
}

struct NoteTheme: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let description: String
    let light: [String: String]
    let dark: [String: String]
    let shared: [String: String]

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String, let name = json["name"] as? String,
              let light = json["light"] as? [String: String], let dark = json["dark"] as? [String: String] else { return nil }
        self.id = id
        self.name = name
        description = json["description"] as? String ?? ""
        self.light = light
        self.dark = dark
        shared = json.compactMapValues { $0 as? String }.filter { !["id", "name", "description"].contains($0.key) }
    }

    func css(density: Double = 1) -> String {
        func block(_ values: [String: String]) -> String {
            values.sorted { $0.key < $1.key }.map { "--hn-\($0.key): \($0.value);" }.joined(separator: " ")
        }
        let scheme = light == dark ? "color-scheme: dark;" : "color-scheme: light dark;"
        return ":root { \(scheme) \(block(shared)) \(block(light)) --hn-density: \(density); }\n"
            + (light == dark ? "" : "@media (prefers-color-scheme: dark) { :root { \(block(dark)) } }\n")
    }

    /// For swatches in the app.
    var swatch: [String] { ["bg", "surface", "accent", "accent-2", "ink"].compactMap { light[$0] } }
}

struct NoteSnippet: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let symbol: String
    let description: String
    let html: String

    init?(file: String) {
        guard let regex = try? NSRegularExpression(pattern: #"^\s*<!--\s*snippet\s*(\{[\s\S]*?\})\s*-->\s*"#),
              let match = regex.firstMatch(in: file, range: NSRange(file.startIndex..., in: file)),
              let json = Range(match.range(at: 1), in: file), let whole = Range(match.range, in: file),
              let info = try? JSONSerialization.jsonObject(with: Data(file[json].utf8)) as? [String: String],
              let id = info["id"], let title = info["title"] else { return nil }
        self.id = id
        self.title = title
        symbol = info["symbol"] ?? "square.on.square"
        description = info["description"] ?? ""
        html = String(file[whole.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The templates, themes and snippets bundled with the app.
final class TemplateCatalog: Sendable {
    static let shared = TemplateCatalog(folder: Bundle.main.url(forResource: "Templates", withExtension: nil))

    let templates: [NoteTemplate]
    let themes: [NoteTheme]
    let snippets: [NoteSnippet]
    let kitCSS: String
    let kitJS: String

    static let categoryOrder = ["Plan", "Travel & Events", "Food & Home", "Work", "Design", "Personal", "Health", "Money", "Learning", "Creative"]

    init(folder: URL?) {
        func read(_ path: String) -> String {
            folder.flatMap { try? String(contentsOf: $0.appending(path: path), encoding: .utf8) } ?? ""
        }
        func files(in path: String) -> [String] {
            guard let directory = folder?.appending(path: path, directoryHint: .isDirectory),
                  let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
            return urls.filter { $0.pathExtension == "html" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        kitCSS = read("kit.css") + "\n" + read("widgets.css")
        kitJS = read("kit.js") + "\n" + read("widgets.js")
        let themeJSON = (try? JSONSerialization.jsonObject(with: Data(read("themes.json").utf8))) as? [[String: Any]] ?? []
        themes = themeJSON.compactMap(NoteTheme.init(json:))
        templates = files(in: "notes").compactMap(NoteTemplate.init(html:)).sorted {
            let a = Self.categoryOrder.firstIndex(of: $0.category) ?? 99, b = Self.categoryOrder.firstIndex(of: $1.category) ?? 99
            return a == b ? $0.title < $1.title : a < b
        }
        snippets = files(in: "snippets").compactMap(NoteSnippet.init(file:))
    }

    var categories: [(name: String, templates: [NoteTemplate])] {
        var seen: [String] = []
        for template in templates where !seen.contains(template.category) { seen.append(template.category) }
        return seen.map { name in (name, templates.filter { $0.category == name }) }
    }

    func template(_ id: String) -> NoteTemplate? { templates.first { $0.id == id } }
    func theme(_ id: String?) -> NoteTheme? { themes.first { $0.id == id } ?? themes.first }

    // MARK: Pages

    static let styleMarker = "<!-- htmlnotes:style -->"

    func styleTags(theme: NoteTheme?, density: Double = 1) -> String {
        "<style id=\"hn-theme\">\n\(theme?.css(density: density) ?? "")</style>\n<style id=\"hn-kit\">\n\(kitCSS)</style>"
    }

    var scriptTag: String { "<script id=\"hn-kit-js\">\n\(kitJS)</script>" }

    /// A finished, self-contained note: values filled in, theme and kit inlined.
    func render(_ template: NoteTemplate, values: TemplateValue, themeID: String? = nil, density: Double = 1) -> String {
        let theme = theme(themeID ?? template.theme)
        var page = TemplateRenderer.render(template.source, values: values)
        let meta = "<meta name=\"htmlnotes-template\" content=\"\(template.id)\">\n<meta name=\"htmlnotes-theme\" content=\"\(theme?.id ?? "")\">\n"
        page = page.replacingOccurrences(of: Self.styleMarker, with: meta + styleTags(theme: theme, density: density))
        return Self.insert(scriptTag, beforeClosing: "body", in: page)
    }

    /// A plain kit page for a new subpage, with the breadcrumb and subpage list filled in by the app.
    func subpage(title: String, themeID: String?) -> String {
        let theme = theme(themeID)
        let escaped = TemplateRenderer.escape(title)
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escaped)</title>
        <meta name="htmlnotes-theme" content="\(theme?.id ?? "")">
        \(styleTags(theme: theme))
        </head>
        <body>
        <main class="hn-page">
          <nav class="hn-breadcrumb" data-auto aria-label="Breadcrumb"></nav>
          <header class="hn-section">
            <h1 class="hn-title">\(escaped)</h1>
          </header>
          <section class="hn-section">
            <div class="hn-notes" id="notes" data-placeholder="Write here…"></div>
          </section>
          <section class="hn-section">
            <h2 class="hn-h2">Subpages</h2>
            <div class="hn-subpages" data-auto></div>
          </section>
        </main>
        \(scriptTag)
        </body>
        </html>
        """
    }

    /// Swaps an HTML note's kit theme, if it has one.
    func applyTheme(_ theme: NoteTheme, to html: String, density: Double = 1) -> String? {
        guard let range = html.range(of: #"<style id="hn-theme">[\s\S]*?</style>"#, options: .regularExpression) else { return nil }
        var page = html.replacingCharacters(in: range, with: "<style id=\"hn-theme\">\n\(theme.css(density: density))</style>")
        if let meta = page.range(of: #"<meta name="htmlnotes-theme" content="[^"]*">"#, options: .regularExpression) {
            page.replaceSubrange(meta, with: "<meta name=\"htmlnotes-theme\" content=\"\(theme.id)\">")
        }
        return page
    }

    func themeID(of html: String) -> String? {
        guard let range = html.range(of: #"<meta name="htmlnotes-theme" content="([^"]*)">"#, options: .regularExpression) else { return nil }
        return html[range].split(separator: "\"").dropFirst(3).first.map(String.init)
    }

    /// Puts a snippet into an HTML note, adding the kit first if the note doesn't have it.
    func insert(_ snippet: NoteSnippet, into html: String, at offset: Int?, themeID: String? = nil) -> (html: String, cursor: Int) {
        var page = html
        if !page.contains("id=\"hn-kit\"") {
            let styles = styleTags(theme: theme(themeID))
            if page.range(of: "</head>", options: .caseInsensitive) != nil {
                page = Self.insert(styles, beforeClosing: "head", in: page)
            } else {
                page = styles + "\n" + page
            }
            page = Self.insert(scriptTag, beforeClosing: "body", in: page)
        }
        let added = (page as NSString).length - (html as NSString).length
        let block = "\n" + snippet.html + "\n"
        let ns = page as NSString
        let location: Int
        if let offset {
            location = min(max(offset + (offset > 0 ? added : 0), 0), ns.length)
        } else if let end = page.range(of: "</main>", options: [.caseInsensitive, .backwards]) ?? page.range(of: "</body>", options: [.caseInsensitive, .backwards]) {
            location = NSRange(end, in: page).location
        } else {
            location = ns.length
        }
        let result = ns.replacingCharacters(in: NSRange(location: location, length: 0), with: block)
        return (result, location + (block as NSString).length)
    }

    static func insert(_ text: String, beforeClosing tag: String, in html: String) -> String {
        guard let range = html.range(of: "</\(tag)>", options: [.caseInsensitive, .backwards]) else { return html + "\n" + text }
        return html.replacingCharacters(in: range.lowerBound..<range.lowerBound, with: text + "\n")
    }
}

/// A small Mustache: `{{name}}`, `{{.}}`, `{{@n}}` (1-based index), `{{#list}}…{{/list}}` (repeat),
/// `{{?name}}…{{/name}}` (once, if not empty) and `{{^name}}…{{/name}}` (if empty).
/// Every value is HTML-escaped, so filled text can't inject markup.
enum TemplateRenderer {
    private enum Mode { case each, when, unless }

    private indirect enum Node {
        case text(String)
        case value(String)
        case section(String, Mode, [Node])
    }

    static func render(_ source: String, values: TemplateValue) -> String {
        var output = ""
        render(parse(source), stack: [values], index: 0, into: &output)
        return output
    }

    private static func parse(_ source: String) -> [Node] {
        var stack: [(name: String, mode: Mode, nodes: [Node])] = [("", .each, [])]
        var rest = source[...]
        while let open = rest.range(of: "{{") {
            stack[stack.count - 1].nodes.append(.text(String(rest[..<open.lowerBound])))
            guard let close = rest[open.upperBound...].range(of: "}}") else {
                rest = rest[open.lowerBound...]
                break
            }
            let tag = rest[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            rest = rest[close.upperBound...]
            if let mode: Mode = tag.hasPrefix("#") ? .each : tag.hasPrefix("?") ? .when : tag.hasPrefix("^") ? .unless : nil {
                stack.append((String(tag.dropFirst()).trimmingCharacters(in: .whitespaces), mode, []))
            } else if tag.hasPrefix("/") {
                guard stack.count > 1 else { continue }
                let section = stack.removeLast()
                stack[stack.count - 1].nodes.append(.section(section.name, section.mode, section.nodes))
            } else {
                stack[stack.count - 1].nodes.append(.value(tag))
            }
        }
        stack[stack.count - 1].nodes.append(.text(String(rest)))
        while stack.count > 1 {
            let section = stack.removeLast()
            stack[stack.count - 1].nodes.append(.section(section.name, section.mode, section.nodes))
        }
        return stack[0].nodes
    }

    private static func lookup(_ name: String, in stack: [TemplateValue]) -> TemplateValue? {
        if name == "." { return stack.last }
        for value in stack.reversed() {
            if let found = value[name] { return found }
        }
        return nil
    }

    private static func render(_ nodes: [Node], stack: [TemplateValue], index: Int, into output: inout String) {
        for node in nodes {
            switch node {
            case .text(let text):
                output += text
            case .value(let name):
                if name == "@n" { output += String(index); continue }
                let (key, filter) = name.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    .reduce(into: ("", "")) { result, part in if result.0.isEmpty { result.0 = part } else { result.1 = part } }
                let found = lookup(key, in: stack)
                var text = found?.string ?? ""
                if filter == "count", case .list(let items)? = found { text = String(items.count) }
                if filter == "number", !text.isEmpty, text.allSatisfy({ $0.isNumber || $0 == "," || $0 == "." }), let number = Double(text.filter { $0.isNumber || $0 == "." }) {
                    text = number.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US")))
                }
                if filter == "short", let number = Double(text.filter { $0.isNumber || $0 == "." }) {
                    let prefix = text.hasPrefix("$") ? "$" : ""
                    let (scaled, suffix) = number >= 1_000_000 ? (number / 1_000_000, "M") : number >= 10_000 ? (number / 1_000, "k") : (number, "")
                    text = prefix + scaled.formatted(.number.precision(.fractionLength(0...(suffix == "M" ? 1 : 0))).locale(Locale(identifier: "en_US"))) + suffix
                }
                if filter == "initial" { text = text.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased() }
                output += escape(text)
            case .section(let name, let mode, let children):
                let value = lookup(name, in: stack)
                let empty = value?.isEmpty ?? true
                switch mode {
                case .unless:
                    if empty { render(children, stack: stack, index: index, into: &output) }
                    continue
                case .when:
                    if !empty { render(children, stack: stack, index: index, into: &output) }
                    continue
                case .each:
                    break
                }
                guard let value, !empty else { continue }
                switch value {
                case .list(let items):
                    for (offset, item) in items.enumerated() where !item.isEmpty {
                        render(children, stack: stack + [item], index: offset + 1, into: &output)
                    }
                case .object:
                    render(children, stack: stack + [value], index: index, into: &output)
                case .string:
                    render(children, stack: stack, index: index, into: &output)
                }
            }
        }
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\n", with: "<br>")
    }
}
