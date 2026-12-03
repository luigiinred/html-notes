import SwiftUI

/// Rendered previews of every template, component and theme, for the Preview build.
enum ExampleCatalog {
    struct Item: Identifiable, Hashable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        let group: String
    }

    static let allComponentsID = "kit:all"

    static func items(in set: ExampleSet) -> [Item] {
        let catalog = TemplateCatalog.shared
        switch set {
        case .templates:
            return catalog.templates.map { Item(id: "template:\($0.id)", title: $0.title, subtitle: $0.description, symbol: $0.symbol, group: $0.category) }
        case .snippets:
            let all = Item(id: allComponentsID, title: "All Components", subtitle: "Every component on one page.", symbol: "square.stack.3d.up", group: "Overview")
            return [all] + catalog.snippets.map { Item(id: "snippet:\($0.id)", title: $0.title, subtitle: $0.description, symbol: $0.symbol, group: "Components") }
        case .themes:
            return catalog.themes.map { Item(id: "theme:\($0.id)", title: $0.name, subtitle: $0.description, symbol: "paintpalette", group: "Themes") }
        }
    }

    static func html(for id: String, themeID: String?) -> String {
        let catalog = TemplateCatalog.shared
        let (kind, name) = split(id)
        switch kind {
        case "template":
            guard let template = catalog.template(name) else { return "" }
            return catalog.render(template, values: template.sample, themeID: themeID ?? template.theme)
        case "snippet":
            guard let snippet = catalog.snippets.first(where: { $0.id == name }) else { return "" }
            return catalog.insert(snippet, into: page(snippet.title), at: nil, themeID: themeID).html
        case "theme":
            return componentsPage(themeID: name)
        default:
            return componentsPage(themeID: themeID)
        }
    }

    static func template(for id: String) -> NoteTemplate? {
        let (kind, name) = split(id)
        return kind == "template" ? TemplateCatalog.shared.template(name) : nil
    }

    private static func componentsPage(themeID: String?) -> String {
        let catalog = TemplateCatalog.shared
        var html = page("All Components")
        for snippet in catalog.snippets.reversed() where !snippet.html.contains("hn-masthead") {
            html = catalog.insert(snippet, into: html, at: nil, themeID: themeID).html
        }
        return html
    }

    private static func page(_ title: String) -> String {
        "<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>\(title)</title></head><body><main class=\"hn-page\"></main></body></html>"
    }

    private static func split(_ id: String) -> (String, String) {
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        return (parts.first ?? "", parts.count > 1 ? parts[1] : "")
    }
}

struct ExampleListView: View {
    @Environment(AppModel.self) private var model
    let set: ExampleSet

    var body: some View {
        @Bindable var model = model
        let items = ExampleCatalog.items(in: set)
        let groups = Dictionary(grouping: items, by: \.group)
        let order = items.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        List(selection: $model.selectedExample) {
            ForEach(order, id: \.self) { group in
                Section(group) {
                    ForEach(groups[group] ?? []) { item in
                        HStack(spacing: 12) {
                            Image(systemName: item.symbol)
                                .font(.title3)
                                .foregroundStyle(.tint)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.headline)
                                Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .padding(.vertical, 4)
                        .tag(item.id)
                    }
                }
            }
        }
        .navigationTitle(set.title)
        .onAppear {
            if model.selectedExample.map({ id in !items.contains { $0.id == id } }) ?? true {
                model.selectedExample = items.first?.id
            }
        }
    }
}

struct ExampleDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.rendersWebContent) private var rendersWebContent
    let id: String
    @State private var themeID: String?

    var body: some View {
        let html = ExampleCatalog.html(for: id, themeID: themeID)
        Group {
            if rendersWebContent {
                HTMLWebView(content: .html(html, baseURL: nil))
            } else {
                Color.clear
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(ExampleCatalog.items(in: set).first { $0.id == id }?.title ?? "Example")
        .toolbar {
            if !id.hasPrefix("theme:") {
                ToolbarItem {
                    Menu("Theme", systemImage: "paintpalette") {
                        Picker("Theme", selection: $themeID) {
                            Text("Default").tag(String?.none)
                            ForEach(TemplateCatalog.shared.themes) { theme in
                                Text(theme.name).tag(Optional(theme.id))
                            }
                        }
                        .pickerStyle(.inline)
                    }
                }
            }
            if let template = ExampleCatalog.template(for: id) {
                ToolbarItem {
                    Button("New Note from This", systemImage: "doc.badge.plus") {
                        if let note = try? model.createNote(from: template, values: template.sample, themeID: themeID ?? template.theme) {
                            model.sidebarSelection = .all
                            model.selectedNotePath = note.path
                        }
                    }
                }
            }
        }
    }

    private var set: ExampleSet {
        if id.hasPrefix("template:") { return .templates }
        if id.hasPrefix("theme:") { return .themes }
        return .snippets
    }
}
