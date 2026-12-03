import Foundation
import Testing
@testable import HTML_Notes

@MainActor
struct SubpageTests {
    @Test func subpagesNestAndFollowTheirParent() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "subpages-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = Library(root: root, historyBase: root.appending(path: ".test-history", directoryHint: .isDirectory))
        library.refreshNow()
        let plan = try library.createNote(kind: .html, title: "Wedding")
        let vendors = try library.createSubpage(of: plan.path, title: "Vendors")
        let florist = try library.createSubpage(of: vendors.path, title: "Florist")
        #expect(vendors.path == "Wedding/Vendors.html")
        #expect(florist.path == "Wedding/Vendors/Florist.html")
        #expect(library.trail(of: florist.path).map(\.title) == ["Wedding", "Vendors"])
        #expect(library.subpages(of: plan.path).map(\.title) == ["Vendors"])
        let context = try #require(try JSONSerialization.jsonObject(with: Data(library.pageContext(for: florist.path).utf8)) as? [String: Any])
        #expect((context["trail"] as? [[String: Any]])?.compactMap { $0["title"] as? String } == ["Wedding", "Vendors"])
        #expect(library.content(of: library.note(at: florist.path)!).contains("hn-breadcrumb"))
        #expect(library.page(forFolder: "Wedding")?.path == plan.path)
        #expect(Set(library.notes(in: .folder("Wedding")).map(\.path)) == [plan.path, vendors.path, florist.path])
        #expect(library.title(for: .folder("Wedding/Vendors")) == "Vendors")

        let renamed = try library.rename(plan.path, to: "Our Wedding")
        #expect(renamed.path == "Our Wedding.html")
        #expect(library.note(at: "Our Wedding/Vendors/Florist.html") != nil)
        #expect(library.trail(of: "Our Wedding/Vendors/Florist.html").first?.title == "Our Wedding")

        try library.delete(renamed.path)
        #expect(library.notes.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Our Wedding").path))
    }
}
