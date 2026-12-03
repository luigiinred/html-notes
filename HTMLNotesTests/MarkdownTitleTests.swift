import Testing
@testable import HTML_Notes

struct MarkdownTitleTests {
    @Test func splitsTitleFromBody() {
        #expect(MarkdownTitle.split("# Groceries\n\n- Milk").title == "Groceries")
        #expect(MarkdownTitle.split("# Groceries\n\n- Milk").body == "- Milk")
        #expect(MarkdownTitle.split("# Groceries\n\n\nGap").body == "\nGap")
        #expect(MarkdownTitle.split("Just text").title == "")
        #expect(MarkdownTitle.split("Just text").body == "Just text")
        #expect(MarkdownTitle.split("").body == "")
    }

    @Test func composesBack() {
        #expect(MarkdownTitle.compose(title: "Groceries", body: "- Milk") == "# Groceries\n\n- Milk")
        #expect(MarkdownTitle.compose(title: "", body: "Body") == "Body")
        #expect(MarkdownTitle.compose(title: "A", body: "") == "# A\n\n")
        let text = "# Trip\n\nDay one\n\n## Food"
        let parts = MarkdownTitle.split(text)
        #expect(MarkdownTitle.compose(title: parts.title, body: parts.body) == text)
        #expect(MarkdownTitle.bodyOffset(in: text) == 8)
    }
}
