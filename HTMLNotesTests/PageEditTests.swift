import Foundation
import Testing
@testable import HTML_Notes

struct PageEditTests {
    private let page = """
    <html><head><title>Trip</title><style>p { color: red }</style></head><body>
    <!-- <p>Hidden</p> -->
    <main>
      <h1>Denver &amp; Boulder</h1>
      <p>Pack a <b>warm</b> jacket.</p>
      <ul><li>Tickets</li><li>Snacks<br>and water</li><li>Tickets</li></ul>
      <p>Arrive&nbsp;early &mdash; gates close at 9.</p>
      <img src="a.png">
    </main>
    <script>document.write("<p>Pack a warm jacket.</p>")</script>
    </body></html>
    """

    @Test func findsElementsByTextAndOccurrence() throws {
        let second = try #require(PageEdit.find(.init(tag: "li", text: "Tickets", occurrence: 1), in: page))
        let first = try #require(PageEdit.find(.init(tag: "li", text: "Tickets", occurrence: 0), in: page))
        #expect(second.outer.location > first.outer.location)
        #expect(PageEdit.find(.init(tag: "li", text: "Tickets", occurrence: 2), in: page) == nil)
        #expect(PageEdit.find(.init(tag: "p", text: "Hidden", occurrence: 0), in: page) == nil)
        #expect(PageEdit.find(.init(tag: "h1", text: "Denver & Boulder", occurrence: 0), in: page) != nil)
        #expect(PageEdit.find(.init(tag: "li", text: "Snacksand water", occurrence: 0), in: page) != nil)
        #expect(PageEdit.find(.init(tag: "p", text: "Arrive early — gates close at 9.", occurrence: 0), in: page) != nil)
    }

    @Test func replacesOnlyTheElementsContents() throws {
        let target = PageEdit.Target(tag: "p", text: "Pack a warm jacket.", occurrence: 0)
        let updated = try #require(PageEdit.replacingInner(of: target, with: "Pack a <b>warm</b> coat.", in: page))
        #expect(updated.contains("<p>Pack a <b>warm</b> coat.</p>"))
        #expect(updated.contains(#"document.write("<p>Pack a warm jacket.</p>")"#))
        #expect(updated.replacingOccurrences(of: "coat", with: "jacket") == page)
    }

    @Test func insertsBlocksBeforeOrAfter() throws {
        let target = PageEdit.Target(tag: "h1", text: "Denver & Boulder", occurrence: 0)
        let after = try #require(PageEdit.inserting("<figure>X</figure>", near: target, after: true, in: page))
        #expect(after.contains("Boulder</h1>\n<figure>X</figure>\n"))
        let before = try #require(PageEdit.inserting("<figure>X</figure>", near: target, after: false, in: page))
        #expect(before.contains("\n<figure>X</figure>\n<h1>"))
    }

    @Test func decodesEntities() {
        #expect(PageEdit.decodeEntities("a &lt; b &#38; c &#x2014; &unknown;") == "a < b & c — &unknown;")
    }
}
