import Testing
@testable import HTML_Notes

struct CreateNoteIntentTests {
    @Test func fullDocumentIsKeptAsIs() {
        let page = "<!DOCTYPE html><html><body><h1>Today</h1></body></html>"
        #expect(CreateNoteIntent.page(title: "Today", body: page) == page)
    }

    @Test func fragmentGoesInsideTheBody() {
        let page = CreateNoteIntent.page(title: "Today", body: "<p>Walk the dog</p>")
        #expect(page.contains("<title>Today</title>"))
        let body = try? #require(page.range(of: "<p>Walk the dog</p>"))
        let close = page.range(of: "</body>", options: .caseInsensitive)
        #expect(body != nil && close != nil && body!.upperBound <= close!.lowerBound)
    }
}
