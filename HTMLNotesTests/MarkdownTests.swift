import Testing
@testable import HTML_Notes

struct MarkdownTests {
    @Test func headingsAndParagraphs() {
        let html = Markdown.html("# Title\n\nFirst line\nsecond line")
        #expect(html.contains("<h1>Title</h1>"))
        #expect(html.contains("<p>First line<br>\nsecond line</p>"))
    }

    @Test func inlineStyles() {
        let html = Markdown.inline("**bold** *italic* ~~gone~~ ==hi== `a<b`")
        #expect(html == "<strong>bold</strong> <em>italic</em> <del>gone</del> <mark>hi</mark> <code>a&lt;b</code>")
    }

    @Test func linksAreNotLinkedTwice() {
        let html = Markdown.inline("[site](https://example.com) and https://apple.com.")
        #expect(html == "<a href=\"https://example.com\">site</a> and <a href=\"https://apple.com\">https://apple.com</a>.")
    }

    @Test func underscoresInsideWordsStayLiteral() {
        #expect(Markdown.inline("snake_case_name") == "snake_case_name")
    }

    @Test func escapesRawText() {
        #expect(Markdown.inline("<script>x</script>") == "&lt;script&gt;x&lt;/script&gt;")
    }

    @Test func nestedListsAndTasks() {
        let html = Markdown.html("- [x] done\n- [ ] todo\n  - child")
        #expect(html.contains("<ul class=\"tasks\">"))
        #expect(html.contains("<input type=\"checkbox\" disabled checked> done"))
        #expect(html.contains("<ul>\n<li>child</li>\n</ul>"))
    }

    @Test func orderedListKeepsStart() {
        let html = Markdown.html("3. three\n4. four")
        #expect(html.hasPrefix("<ol start=\"3\">"))
        #expect(html.contains("<li>four</li>"))
    }

    @Test func fencedCodeIsEscaped() {
        let html = Markdown.html("```js\nif (a < b) {}\n```")
        #expect(html == "<pre><code class=\"language-js\">if (a &lt; b) {}</code></pre>\n")
    }

    @Test func tables() {
        let html = Markdown.html("| A | B |\n|---|--:|\n| 1 | 2 |")
        #expect(html.contains("<th>A</th><th style=\"text-align:right\">B</th>"))
        #expect(html.contains("<td>1</td><td style=\"text-align:right\">2</td>"))
    }

    @Test func blockquoteAndRule() {
        let html = Markdown.html("> quoted\n\n---")
        #expect(html.contains("<blockquote>\n<p>quoted</p>\n</blockquote>"))
        #expect(html.contains("<hr>"))
    }

    @Test func frontmatterIsHidden() {
        let html = Markdown.html("---\ntags: [a]\n---\nBody")
        #expect(html == "<p>Body</p>\n")
    }

    @Test func rawHTMLBlocksPassThrough() {
        let html = Markdown.html("<div class=\"chart\"></div>\n\ntext")
        #expect(html.hasPrefix("<div class=\"chart\"></div>\n"))
    }
}
