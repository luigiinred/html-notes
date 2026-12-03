import Testing
@testable import HTML_Notes

struct NoteParserTests {
    @Test func htmlTitleTagsAndText() {
        let html = """
        <html><head><title>Q4 &amp; Metrics</title>
        <meta content="Metrics, #Weekly" name="tags">
        <style>body { color: red }</style></head>
        <body><h1>Heading</h1><script>var hidden = 1;</script><p>Visible&nbsp;text</p></body></html>
        """
        let result = NoteParser.parse(html, kind: .html)
        #expect(result.title == "Q4 & Metrics")
        #expect(result.tags == ["metrics", "weekly"])
        #expect(result.plainText == "Heading Visible text")
    }

    @Test func htmlFallsBackToFirstHeading() {
        #expect(NoteParser.htmlTitle("<body><h1 class='x'>Sales <b>Board</b></h1></body>") == "Sales Board")
        #expect(NoteParser.htmlTitle("<p>none</p>") == nil)
    }

    @Test func appleNotesID() {
        let result = NoteParser.parse("<meta name=\"apple-notes-id\" content=\"x-coredata://1\">", kind: .html)
        #expect(result.appleNotesID == "x-coredata://1")
    }

    @Test func markdownFrontmatterAndHashtags() {
        let markdown = """
        ---
        title: "Trip Plan"
        tags:
          - travel
          - Japan
        ---
        # Ignored Heading
        Pack bags #todo and see https://example.com/#anchor
        """
        let result = NoteParser.parse(markdown, kind: .markdown)
        #expect(result.title == "Trip Plan")
        #expect(result.tags == ["travel", "japan", "todo"])
    }

    @Test func markdownTitleFromLeadingHeading() {
        #expect(NoteParser.parse("\n# Groceries\n- milk", kind: .markdown).title == "Groceries")
        #expect(NoteParser.parse("Intro\n# Later", kind: .markdown).title == nil)
    }

    @Test func inlineTagList() {
        #expect(NoteParser.parse("---\ntags: [a, b]\n---\n", kind: .markdown).tags == ["a", "b"])
    }

    @Test func plainTextHashtags() {
        let result = NoteParser.parse("call mom #family\n#Errands", kind: .markdown)
        #expect(result.title == nil)
        #expect(result.tags == ["family", "errands"])
    }

    @Test func fileNamesAreSanitized() {
        #expect(TextTools.sanitizedFileName("  a/b:c  ") == "a-b-c")
        #expect(TextTools.sanitizedFileName("...") == "Untitled")
    }
}
