#if os(macOS)
import AppKit
import Foundation

struct AppleNoteSummary: Identifiable, Hashable {
    var id: String
    var name: String
    var folder: String
    var modified: Date?
}

/// Talks to Apple Notes over AppleScript. Notes has no public API on iOS, so this is Mac only.
enum AppleNotesBridge {
    private static let recordSeparator = "\u{1E}"
    private static let fieldSeparator = "\u{1F}"

    static func listNotes() throws -> [AppleNoteSummary] {
        let script = """
        set RS to (character id 30)
        set US to (character id 31)
        set out to ""
        tell application "Notes"
            repeat with f in folders
                set fname to name of f
                if fname is not "Recently Deleted" then
                    set noteIDs to id of notes of f
                    set noteNames to name of notes of f
                    set noteDates to modification date of notes of f
                    repeat with i from 1 to count of noteIDs
                        set out to out & (item i of noteIDs) & US & (item i of noteNames) & US & fname & US & ((item i of noteDates) as «class isot» as string) & RS
                    end repeat
                end if
            end repeat
        end tell
        return out
        """
        return parse(try run(script))
    }

    static func parse(_ output: String) -> [AppleNoteSummary] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        var seen = Set<String>()
        return output.components(separatedBy: recordSeparator).compactMap { record in
            let fields = record.components(separatedBy: fieldSeparator)
            guard fields.count >= 4, !fields[0].isEmpty, seen.insert(fields[0]).inserted else { return nil }
            return AppleNoteSummary(id: fields[0], name: fields[1], folder: fields[2], modified: formatter.date(from: fields[3]))
        }
    }

    static func body(of id: String) throws -> String {
        try run("tell application \"Notes\" to return body of note id \"\(escaped(id))\"")
    }

    static func show(_ id: String) {
        _ = try? run("""
        tell application "Notes"
            show note id "\(escaped(id))"
            activate
        end tell
        """)
    }

    static func document(for note: AppleNoteSummary, body: String) -> String {
        """
        <!doctype html>
        <html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(TextTools.escapeHTML(note.name))</title>
        <meta name="apple-notes-id" content="\(TextTools.escapeHTML(note.id))">
        <meta name="tags" content="apple-notes">
        <style>
          :root { color-scheme: light dark; }
          body { font-family: -apple-system, system-ui, sans-serif; line-height: 1.5; max-width: 760px; margin: 0 auto; padding: 28px; }
          img { max-width: 100%; height: auto; }
          ul.checklist, ul[class*="check"] { list-style: none; }
        </style>
        </head><body>
        \(body)
        </body></html>
        """
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func run(_ source: String) throws -> String {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { throw BridgeError.message("The script couldn't be built.") }
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int
            if code == -1743 {
                throw BridgeError.message("Leaf Notes isn't allowed to control Notes. Turn it on in System Settings › Privacy & Security › Automation.")
            }
            throw BridgeError.message(error[NSAppleScript.errorMessage] as? String ?? "Apple Notes didn't respond.")
        }
        return result.stringValue ?? ""
    }

    enum BridgeError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self { case .message(let text): text }
        }
    }
}

extension Library {
    /// Copies Apple Notes into `Apple Notes/<folder>/`. A note imported before is overwritten in place, wherever it was moved.
    @discardableResult
    func importAppleNotes(_ items: [AppleNoteSummary]) throws -> Int {
        var existing: [String: String] = [:]
        for file in files.values { if let id = file.appleNotesID { existing[id] = file.path } }
        var count = 0
        for item in items {
            let html = AppleNotesBridge.document(for: item, body: try AppleNotesBridge.body(of: item.id))
            if let path = existing[item.id] {
                try save(html, to: path)
            } else {
                let folder = "Apple Notes/" + TextTools.sanitizedFileName(item.folder)
                try createNote(kind: .html, title: item.name, in: folder, content: html)
            }
            count += 1
        }
        return count
    }

    func refreshAppleNote(_ note: Note) throws {
        guard let id = note.file.appleNotesID else { return }
        let summary = AppleNoteSummary(id: id, name: note.title, folder: "", modified: nil)
        try save(AppleNotesBridge.document(for: summary, body: try AppleNotesBridge.body(of: id)), to: note.path)
    }

    var appleNotesCount: Int { files.values.filter { $0.appleNotesID != nil }.count }

    func refreshAllAppleNotes() throws -> Int {
        let linked = notes.filter { $0.file.appleNotesID != nil }
        for note in linked { try refreshAppleNote(note) }
        return linked.count
    }
}
#endif
