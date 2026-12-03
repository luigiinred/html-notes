import Testing
@testable import HTML_Notes

struct PageBuilderTests {
    @Test func sectionsAreAddedThenReplacedByHeading() {
        var page = PageBuilder.page(title: "Home Lab", summary: "Servers to run at home.")
        page = PageBuilder.setSection("Media", text: "Run these:\n- Jellyfin\n- Navidrome", in: page)
        page = PageBuilder.setSection("Backups", text: "Use restic.", in: page)
        page = PageBuilder.setSection("Media", text: "- Jellyfin\n- Plex", in: page)
        #expect(PageBuilder.headings(in: page) == ["Media", "Backups"])
        #expect(page.contains("<li>Plex</li>"))
        #expect(!page.contains("Navidrome"))
        #expect(page.contains("<h1 class=\"hn-title\">Home Lab</h1>"))
    }

    @Test func textIsEscaped() {
        let page = PageBuilder.setSection("A <b>", text: "1 < 2 and **bold**", in: PageBuilder.page(title: "T", summary: ""))
        #expect(page.contains("1 &lt; 2 and <strong>bold</strong>"))
        #expect(page.contains("<h2 class=\"hn-h2\">A &lt;b&gt;</h2>"))
    }
}
