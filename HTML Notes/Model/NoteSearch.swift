import Foundation

/// A search string with Notion-style filters: `#tag` or `tag:x`, `in:folder`, `type:html`.
struct SearchQuery: Equatable {
    var terms: [String] = []
    var tags: [String] = []
    var folders: [String] = []
    var kinds: [NoteKind] = []

    init(_ raw: String) {
        for token in raw.lowercased().split(whereSeparator: \.isWhitespace).map(String.init) {
            if token.hasPrefix("tag:"), token.count > 4 {
                tags.append(NoteParser.normalizeTag(String(token.dropFirst(4))))
            } else if token.hasPrefix("#"), token.count > 1 {
                tags.append(NoteParser.normalizeTag(token))
            } else if token.hasPrefix("in:"), token.count > 3 {
                folders.append(String(token.dropFirst(3)))
            } else if token.hasPrefix("type:"), let kind = NoteKind(searchToken: String(token.dropFirst(5))) {
                kinds.append(kind)
            } else {
                terms.append(token)
            }
        }
    }

    var isEmpty: Bool { terms.isEmpty && tags.isEmpty && folders.isEmpty && kinds.isEmpty }
}

enum NoteSearch {
    static func score(_ note: Note, for query: SearchQuery) -> Int? {
        for tag in query.tags where !note.tags.contains(where: { $0.hasPrefix(tag) }) { return nil }
        let folder = note.folder.lowercased()
        for name in query.folders where !folder.contains(name) { return nil }
        if !query.kinds.isEmpty, !query.kinds.contains(note.kind) { return nil }

        let title = note.title.lowercased()
        var total = 0
        for term in query.terms {
            if title.hasPrefix(term) {
                total += 100
            } else if title.contains(term) {
                total += 60
            } else if note.tags.contains(where: { $0.contains(term) }) {
                total += 40
            } else if folder.contains(term) {
                total += 25
            } else if note.file.searchText.contains(term) {
                total += 10
            } else {
                return nil
            }
        }
        return total + (note.pinned ? 5 : 0)
    }

    static func search(_ raw: String, in notes: [Note]) -> [Note] {
        let query = SearchQuery(raw)
        guard !query.isEmpty else { return notes.sorted { $0.modified > $1.modified } }
        return notes
            .compactMap { note in score(note, for: query).map { (note, $0) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.modified > $1.0.modified }
            .map(\.0)
    }

    /// Notes holding any of the query's longer words, most matches first.
    static func searchAnyWord(_ raw: String, in notes: [Note]) -> [Note] {
        let skip: Set<String> = ["what", "with", "that", "this", "from", "your", "have", "about", "make", "page", "notes", "note"]
        let words = Set(raw.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 && !skip.contains($0) })
        guard !words.isEmpty else { return [] }
        return notes
            .map { note -> (Note, Int) in
                let text = (note.title + " " + note.file.searchText).lowercased()
                return (note, words.filter { text.contains($0) }.count)
            }
            .filter { $0.1 > 0 }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.modified > $1.0.modified }
            .map(\.0)
    }
}

enum NoteGrouping: String, CaseIterable, Identifiable {
    case none, date, folder, type

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "None"
        case .date: "Date"
        case .folder: "Folder"
        case .type: "Type"
        }
    }
}

enum NoteSort: String, CaseIterable, Identifiable {
    case modified, created, title

    var id: String { rawValue }

    var title: String {
        switch self {
        case .modified: "Date Edited"
        case .created: "Date Created"
        case .title: "Title"
        }
    }

    func sorted(_ notes: [Note]) -> [Note] {
        switch self {
        case .modified: notes.sorted { $0.modified > $1.modified }
        case .created: notes.sorted { $0.created > $1.created }
        case .title: notes.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
}

struct NoteSection: Identifiable, Equatable {
    var title: String
    var notes: [Note]

    var id: String { title }

    static func sections(for notes: [Note], grouping: NoteGrouping, sort: NoteSort, now: Date = .now, calendar: Calendar = .current) -> [NoteSection] {
        let pinned = sort.sorted(notes.filter(\.pinned))
        let rest = sort.sorted(notes.filter { !$0.pinned })
        var result: [NoteSection] = pinned.isEmpty ? [] : [NoteSection(title: "Pinned", notes: pinned)]

        func grouped(_ key: (Note) -> [String], order: [String]? = nil) -> [NoteSection] {
            var buckets: [String: [Note]] = [:]
            var seen: [String] = []
            for note in rest {
                for name in key(note) {
                    if buckets[name] == nil { seen.append(name) }
                    buckets[name, default: []].append(note)
                }
            }
            let names = order.map { $0.filter { buckets[$0] != nil } } ?? seen.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            return names.map { NoteSection(title: $0, notes: buckets[$0] ?? []) }
        }

        switch grouping {
        case .none:
            if !rest.isEmpty { result.append(NoteSection(title: "Notes", notes: rest)) }
        case .date:
            let bucket = { (note: Note) in dateBucket(note.modified, now: now, calendar: calendar) }
            let order = NoteSort.modified.sorted(rest).map(bucket).uniqued()
            result += grouped({ [bucket($0)] }, order: order)
        case .folder:
            result += grouped { [$0.folder.isEmpty ? "Library" : $0.folder] }
        case .type:
            result += grouped({ [$0.kind.title] }, order: NoteKind.allCases.map(\.title))
        }
        return result
    }

    static func dateBucket(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days < 7 { return "Previous 7 Days" }
        if days < 30 { return "Previous 30 Days" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.dateFormat = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "MMMM" : "MMMM yyyy"
        return formatter.string(from: date)
    }
}
