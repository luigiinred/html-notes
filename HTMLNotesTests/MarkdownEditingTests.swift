import Foundation
import Testing
@testable import HTML_Notes

struct MarkdownEditingTests {
    private func edit(_ text: String, _ range: Range<Int>) -> MarkdownEditing {
        MarkdownEditing(text: text, selection: range)
    }

    @Test func boldWrapsAndUnwrapsSelection() {
        var e = edit("make this bold", 10..<14)
        e.toggle(.bold)
        #expect(e.text == "make this **bold**")
        #expect(e.selection == 12..<16)
        e.toggle(.bold)
        #expect(e.text == "make this bold")
        #expect(e.selection == 10..<14)
    }

    @Test func lineStylesReplaceEachOtherAndToggleOff() {
        var e = edit("Groceries", 3..<3)
        e.setLineStyle(.title)
        #expect(e.text == "# Groceries")
        e.setLineStyle(.checklist)
        #expect(e.text == "- [ ] Groceries")
        e.setLineStyle(.checklist)
        #expect(e.text == "Groceries")
    }

    @Test func numberedListCountsEachSelectedLine() {
        var e = edit("milk\neggs\nbread", 0..<15)
        e.setLineStyle(.numbered)
        #expect(e.text == "1. milk\n2. eggs\n3. bread")
    }

    @Test func returnContinuesAndEndsLists() {
        let old = "- [ ] milk"
        var e = edit(old + "\n", 11..<11)
        let continued = e.continueList(after: old)
        #expect(continued)
        #expect(e.text == "- [ ] milk\n- [ ] ")
        #expect(e.selection == 17..<17)

        let typed = e.text + "\n"
        var end = edit(typed, 18..<18)
        let ended = end.continueList(after: e.text)
        #expect(ended)
        #expect(end.text == "- [ ] milk\n\n")

        var numbered = edit("2. eggs\n", 8..<8)
        let next = numbered.continueList(after: "2. eggs")
        #expect(next)
        #expect(numbered.text == "2. eggs\n3. ")
    }

    @Test func blocksPlaceTheCursorInside() {
        var e = edit("Intro", 5..<5)
        e.insert(.table)
        #expect(e.text == "Intro\n|  | |\n| --- | --- |\n| | |\n")
        #expect(e.selection == 8..<8)

        var link = edit("see docs", 4..<8)
        link.insert(.link)
        #expect(link.text == "see [docs](https://)")
    }

    @Test func slashOpensOnlyAtLineStartOrAfterSpace() {
        #expect(edit("/", 1..<1).slashCommandRange(after: "") == NSRange(location: 0, length: 1))
        #expect(edit("a\n/", 3..<3).slashCommandRange(after: "a\n") != nil)
        #expect(edit("a/", 2..<2).slashCommandRange(after: "a") == nil)
    }

    @Test func checkboxToggles() {
        var e = edit("- [ ] call", 3..<3)
        e.toggleCheckbox()
        #expect(e.text == "- [x] call")
    }

    @Test func attachmentsLinkRelativeToTheNote() {
        var e = edit("", 0..<0)
        e.insertAttachment(name: "Chart", relativePath: "Attachments/My Chart.png", isImage: true)
        #expect(e.text == "![Chart](Attachments/My%20Chart.png)")
    }
}
