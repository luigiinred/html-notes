// Renders every template's sample, and every snippet, into a folder for review.
// cp scripts/render-templates-main.swift build/main.swift && swiftc "HTML Notes/Model/Templates.swift" build/main.swift -o build/render-templates
// build/render-templates <out-dir> [theme-id]
import Foundation

let args = CommandLine.arguments
let out = URL(filePath: args.count > 1 ? args[1] : "build/template-previews", directoryHint: .isDirectory)
let theme = args.count > 2 ? args[2] : nil
let catalog = TemplateCatalog(folder: URL(filePath: "Templates", directoryHint: .isDirectory))
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
var problems = 0
for template in catalog.templates {
    let html = catalog.render(template, values: template.sample, themeID: theme)
    if html.contains("{{") { print("⚠️ \(template.id): unfilled {{slot}}"); problems += 1 }
    if template.sample["title"] == nil { print("⚠️ \(template.id): sample has no title"); problems += 1 }
    try! Data(html.utf8).write(to: out.appending(path: "\(template.id).html"))
}
for snippet in catalog.snippets {
    let page = "<html><head><meta charset=\"utf-8\"><title>\(snippet.title)</title></head><body><main class=\"hn-page\"></main></body></html>"
    try! Data(catalog.insert(snippet, into: page, at: nil, themeID: theme).html.utf8).write(to: out.appending(path: "snippet-\(snippet.id).html"))
}
print("\(catalog.templates.count) templates, \(catalog.snippets.count) snippets, \(catalog.themes.count) themes → \(out.path)")
exit(problems == 0 ? 0 : 1)
