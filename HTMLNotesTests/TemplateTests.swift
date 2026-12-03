import Foundation
import Testing
@testable import HTML_Notes

struct TemplateTests {
    let catalog = TemplateCatalog.shared

    @Test func rendererFillsLoopsAndEscapes() {
        let values = TemplateValue(json: ["title": "A <b>", "items": [["n": "x"], ["n": "y"]], "tips": ["one"], "empty": [String]()])
        let html = TemplateRenderer.render("{{title}}|{{#items}}{{@n}}{{n}}{{title}},{{/items}}|{{?tips}}T{{#tips}}[{{.}}]{{/tips}}{{/tips}}|{{^empty}}none{{/empty}}{{?empty}}some{{/empty}}", values: values)
        #expect(html == "A &lt;b&gt;|1xA &lt;b&gt;,2yA &lt;b&gt;,|T[one]|none")
    }

    @Test func catalogLoadsEverything() {
        #expect(catalog.themes.count >= 6)
        #expect(catalog.templates.count >= 2)
        #expect(!catalog.kitCSS.isEmpty && !catalog.kitJS.isEmpty)
        #expect(Set(catalog.templates.map(\.id)).count == catalog.templates.count, "template ids are unique")
    }

    @Test func everyTemplateRendersItsSampleWithoutLeftovers() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "htmlnotes-template-previews", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for template in catalog.templates {
            #expect(!template.fields.isEmpty, "\(template.id) has fields")
            #expect(template.sample[template.fields[0].name] != nil, "\(template.id) sample fills \(template.fields[0].name)")
            let html = catalog.render(template, values: template.sample)
            #expect(!html.contains("{{"), "\(template.id) left a slot unfilled")
            #expect(!html.contains("htmlnotes-template\">\n{"), "\(template.id) kept its manifest")
            #expect(html.contains("id=\"hn-kit\""))
            let parsed = NoteParser.parse(html, kind: .html)
            #expect(parsed.title == template.sample["title"]?.string, "\(template.id) title")
            try Data(html.utf8).write(to: folder.appending(path: "\(template.id).html"))
            for field in template.fields where field.type == .items {
                #expect(field.fields?.isEmpty == false, "\(template.id).\(field.name) lists its item fields")
            }
        }
        for snippet in catalog.snippets {
            let page = "<html><head><title>Snippet</title></head><body><main class=\"hn-page\"></main></body></html>"
            let html = catalog.insert(snippet, into: page, at: nil).html
            try Data(html.utf8).write(to: folder.appending(path: "snippet-\(snippet.id).html"))
        }
        print("Template previews: \(folder.path)")
    }

    @Test func themesSwapInPlace() throws {
        let template = try #require(catalog.template("recipe"))
        let html = catalog.render(template, values: template.sample, themeID: "paper")
        #expect(catalog.themeID(of: html) == "paper")
        let midnight = try #require(catalog.theme("midnight"))
        let swapped = try #require(catalog.applyTheme(midnight, to: html))
        #expect(catalog.themeID(of: swapped) == "midnight")
        #expect(swapped.contains("#0b0d17"))
    }
}
