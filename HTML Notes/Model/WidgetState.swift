import Foundation

/// The JSON block where a note's checklists and widgets keep what you ticked, added and moved.
enum WidgetState {
    static let blockPattern = #"<script type="application/json" id="hn-state">([\s\S]*?)</script>"#

    static func values(in html: String) -> [String: Any] {
        guard let match = html.range(of: blockPattern, options: .regularExpression) else { return [:] }
        let block = String(html[match])
        guard let open = block.range(of: ">"), let close = block.range(of: "</script>", options: .backwards) else { return [:] }
        let body = block[open.upperBound..<close.lowerBound]
        return (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] ?? [:]
    }

    static func merge(_ updates: [String: String], into html: String) -> String {
        var values = values(in: html)
        for (id, json) in updates {
            values[id] = (try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)) ?? NSNull()
        }
        guard let data = try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .withoutEscapingSlashes]) else { return html }
        // "</" inside the JSON would end the script element early.
        let json = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/")
        let block = "<script type=\"application/json\" id=\"hn-state\">\(json)</script>"
        if let match = html.range(of: blockPattern, options: .regularExpression) {
            return html.replacingCharacters(in: match, with: block)
        }
        // Must come before the kit script, which reads it as the page loads.
        if let kit = html.range(of: "<script id=\"hn-kit-js\"") {
            return html.replacingCharacters(in: kit.lowerBound..<kit.lowerBound, with: block + "\n")
        }
        if let body = html.range(of: "</body>", options: [.caseInsensitive, .backwards]) {
            return html.replacingCharacters(in: body.lowerBound..<body.lowerBound, with: block + "\n")
        }
        return html + "\n" + block
    }
}
