import Foundation

/// A checklist or task line inside an HTML note, as the page shows it after its saved state is applied.
struct NoteItem: Hashable, Sendable, Identifiable {
    enum Kind: String, Sendable { case checklist, task }

    var path: String
    var widget: String
    var kind: Kind
    var position: Int
    var text: String
    var done: Bool
    var due: String?

    var id: String { "\(path)#\(widget)#\(position)" }
}

/// Reads items the same way kit.js and widgets.js do, so the index matches what the page shows.
enum NoteItems {
    nonisolated static func items(in html: String, path: String) -> [NoteItem] {
        let state = WidgetState.values(in: html)
        var items: [NoteItem] = []
        for (n, list) in blocks(in: html, tag: "ul", className: "hn-checklist").enumerated() {
            let widget = list.id ?? "checklist-\(n + 1)"
            let saved = state[widget] as? [String: Any] ?? [:]
            let done = saved["done"] as? [String: Bool] ?? [:]
            let removed = Set(saved["removed"] as? [String] ?? [])
            var lines: [(String, Bool)] = []
            for li in elements("li", in: list.body) where li.body.range(of: #"<input[^>]*type="checkbox""#, options: .regularExpression) != nil {
                let text = plainText(li.body)
                guard !removed.contains(text) else { continue }
                let checked = li.body.range(of: #"<input[^>]*\bchecked\b"#, options: .regularExpression) != nil
                lines.append((text, done[text] ?? checked))
            }
            for added in saved["added"] as? [[String: Any]] ?? [] {
                if let text = added["t"] as? String { lines.append((text, done[text] ?? false)) }
            }
            for (i, line) in lines.enumerated() {
                items.append(NoteItem(path: path, widget: widget, kind: .checklist, position: i, text: line.0, done: line.1))
            }
        }
        for (n, block) in blocks(in: html, tag: "div", className: "hn-tasks").enumerated() {
            let widget = block.id ?? block.dataID ?? "tasks-\(n + 1)"
            let lines: [(String, Bool, String?)]
            if let saved = (state[widget] as? [String: Any])?["items"] as? [[String: Any]] {
                lines = saved.map { (($0["t"] as? String) ?? "", truthy($0["d"]), $0["due"] as? String) }
            } else {
                lines = elements("li", in: block.body).map { (plainText($0.body), $0.attributes.contains("data-done"), attribute("data-due", in: $0.attributes)) }
            }
            for (i, line) in lines.enumerated() where !line.0.isEmpty {
                items.append(NoteItem(path: path, widget: widget, kind: .task, position: i, text: line.0, done: line.1, due: line.2))
            }
        }
        return items
    }

    /// The note's source with one item ticked or unticked, saved the way the page would save it.
    nonisolated static func setting(_ item: NoteItem, done: Bool, in html: String) -> String? {
        let current = items(in: html, path: item.path).filter { $0.widget == item.widget }
        guard current.indices.contains(item.position), current[item.position].text == item.text else { return nil }
        var saved = WidgetState.values(in: html)[item.widget] as? [String: Any] ?? [:]
        switch item.kind {
        case .checklist:
            var map = saved["done"] as? [String: Bool] ?? [:]
            map[item.text] = done
            saved["done"] = map
        case .task:
            var list = (saved["items"] as? [[String: Any]]) ?? current.map { line in
                var entry: [String: Any] = ["t": line.text]
                if line.done { entry["d"] = 1 }
                if let due = line.due { entry["due"] = due }
                return entry
            }
            guard list.indices.contains(item.position) else { return nil }
            if done { list[item.position]["d"] = 1 } else { list[item.position].removeValue(forKey: "d") }
            saved["items"] = list
        }
        guard let data = try? JSONSerialization.data(withJSONObject: saved, options: [.sortedKeys]) else { return nil }
        return WidgetState.merge([item.widget: String(decoding: data, as: UTF8.self)], into: html)
    }

    // MARK: Parsing

    private struct Element {
        var attributes: String
        var body: String
        var id: String? { NoteItems.attribute("id", in: attributes) }
        var dataID: String? { NoteItems.attribute("data-id", in: attributes) }
    }

    private nonisolated static func truthy(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String { return !text.isEmpty && text != "0" && text != "false" }
        return false
    }

    /// Elements with a class, matched with their nested same-name tags balanced.
    private nonisolated static func blocks(in html: String, tag: String, className: String) -> [Element] {
        let open = try! NSRegularExpression(pattern: "<\(tag)\\b([^>]*\\bclass=\"[^\"]*\\b\(className)\\b[^\"]*\"[^>]*)>", options: [.caseInsensitive])
        let any = try! NSRegularExpression(pattern: "<(/?)\(tag)\\b[^>]*>", options: [.caseInsensitive])
        let ns = html as NSString
        var result: [Element] = []
        for match in open.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            var depth = 1
            var end = ns.length
            for token in any.matches(in: html, range: NSRange(location: match.range.upperBound, length: ns.length - match.range.upperBound)) {
                depth += token.range(at: 1).length > 0 ? -1 : 1
                if depth == 0 { end = token.range.location; break }
            }
            result.append(Element(attributes: ns.substring(with: match.range(at: 1)), body: ns.substring(with: NSRange(location: match.range.upperBound, length: end - match.range.upperBound))))
        }
        return result
    }

    private nonisolated static func elements(_ tag: String, in html: String) -> [Element] {
        let regex = try! NSRegularExpression(pattern: "<\(tag)\\b([^>]*)>([\\s\\S]*?)</\(tag)>", options: [.caseInsensitive])
        let ns = html as NSString
        return regex.matches(in: html, range: NSRange(location: 0, length: ns.length)).map {
            Element(attributes: ns.substring(with: $0.range(at: 1)), body: ns.substring(with: $0.range(at: 2)))
        }
    }

    private nonisolated static func attribute(_ name: String, in attributes: String) -> String? {
        guard let range = attributes.range(of: "\\b\(name)=\"([^\"]*)\"", options: .regularExpression) else { return nil }
        let value = attributes[range].dropFirst(name.count + 2).dropLast()
        return decode(String(value))
    }

    nonisolated static func plainText(_ html: String) -> String {
        let stripped = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decode(stripped).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private nonisolated static func decode(_ text: String) -> String {
        var result = text
        for (entity, value) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        return result
    }
}
