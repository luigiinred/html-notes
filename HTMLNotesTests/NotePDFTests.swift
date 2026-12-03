import Foundation
import Testing
@testable import HTML_Notes

@MainActor
struct NotePDFTests {
    @Test func exportsHTMLAndMarkdownNotesAsPDF() async throws {
        let model = try SnapshotFixture.model()
        for path in ["Dashboards/Garden Sensors.html", "Welcome.md"] {
            let note = try #require(model.library.note(at: path))
            let url = try #require(await NotePDF.export(note, root: model.library.root))
            let data = try Data(contentsOf: url)
            #expect(data.prefix(4) == Data("%PDF".utf8), "\(path)")
            #expect(url.lastPathComponent == note.title + ".pdf")
        }
    }
}
