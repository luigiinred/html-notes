import Foundation
import Testing
@testable import HTML_Notes

struct SearchTests {
    static func note(_ title: String, folder: String = "", kind: NoteKind = .html, tags: [String] = [], body: String = "", modified: Date = .now, pinned: Bool = false) -> Note {
        let path = (folder.isEmpty ? "" : folder + "/") + title + "." + kind.fileExtension
        let file = NoteFile(path: path, url: URL(filePath: "/tmp/" + path), kind: kind, title: title, fileName: title, folder: folder,
                            created: modified, modified: modified, size: 1, fileTags: tags, excerpt: "", searchText: (title + " " + body).lowercased())
        return Note(file: file, meta: NoteMeta(pinned: pinned))
    }

    @Test func queryParsing() {
        let query = SearchQuery("Revenue #Weekly tag:ops in:work type:md")
        #expect(query.terms == ["revenue"])
        #expect(query.tags == ["weekly", "ops"])
        #expect(query.folders == ["work"])
        #expect(query.kinds == [.markdown])
    }

    @Test func titleMatchesRankAboveBody() {
        let notes = [
            Self.note("Notes", body: "mentions revenue"),
            Self.note("Revenue Dashboard"),
            Self.note("Quarterly revenue"),
        ]
        #expect(NoteSearch.search("revenue", in: notes).map(\.title) == ["Revenue Dashboard", "Quarterly revenue", "Notes"])
    }

    @Test func everyTermMustMatch() {
        let notes = [Self.note("Sales", body: "west"), Self.note("Sales East")]
        #expect(NoteSearch.search("sales east", in: notes).map(\.title) == ["Sales East"])
    }

    @Test func filters() {
        let notes = [
            Self.note("A", folder: "Work/Reports", tags: ["weekly"]),
            Self.note("B", folder: "Home", kind: .markdown, tags: ["weekly"]),
            Self.note("C", folder: "Work"),
        ]
        #expect(NoteSearch.search("#weekly in:work", in: notes).map(\.title) == ["A"])
        #expect(NoteSearch.search("type:md", in: notes).map(\.title) == ["B"])
    }

    @Test func dateSectionsWithPinnedFirst() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12))!
        let day: TimeInterval = 86_400
        let notes = [
            Self.note("Today", modified: now),
            Self.note("Yesterday", modified: now - day),
            Self.note("Week", modified: now - 3 * day),
            Self.note("Month", modified: now - 20 * day),
            Self.note("Old", modified: now - 90 * day),
            Self.note("Pinned", modified: now - 90 * day, pinned: true),
        ]
        let sections = NoteSection.sections(for: notes, grouping: .date, sort: .modified, now: now, calendar: calendar)
        #expect(sections.map(\.title) == ["Pinned", "Today", "Yesterday", "Previous 7 Days", "Previous 30 Days", "September"])
    }

    @Test func tagSectionsListNoteUnderEachTag() {
        let notes = [Self.note("A", tags: ["x", "y"]), Self.note("B")]
        let sections = NoteSection.sections(for: notes, grouping: .tag, sort: .title)
        #expect(sections.map(\.title) == ["#x", "#y", "Untagged"])
    }

    @Test func folderTree() {
        let tree = FolderNode.tree(from: ["Work", "Work/Reports", "Home", "Work/Reports/2026"])
        #expect(tree.map(\.name) == ["Home", "Work"])
        #expect(tree[1].children?.first?.children?.first?.path == "Work/Reports/2026")
        #expect(tree[0].children == nil)
    }
}
