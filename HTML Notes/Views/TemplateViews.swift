import SwiftUI
import UniformTypeIdentifiers

enum StylePreferences {
    static let themeKey = "defaultTheme"
    static let densityKey = "themeDensity"
    static let onboardedKey = "styleOnboarded"

    static var theme: String? { UserDefaults.standard.string(forKey: themeKey).flatMap { $0.isEmpty ? nil : $0 } }
    static var density: Double { UserDefaults.standard.object(forKey: densityKey) as? Double ?? 1 }
}

extension AppModel {
    /// Writes a filled template as a new HTML note in the current folder and opens it.
    @discardableResult
    func createNote(from template: NoteTemplate, values: TemplateValue, themeID: String?, photo: URL? = nil) throws -> Note {
        let catalog = TemplateCatalog.shared
        let title = values["title"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? template.title
        var html = catalog.render(template, values: values, themeID: themeID, density: StylePreferences.density)
        var note = try library.createNote(kind: .html, title: title, in: currentFolder, content: html)
        if let photo, let field = template.fields.first(where: { $0.type == .image }) {
            let path = try library.addAttachment(from: photo, for: note)
            var filled = values
            if case .object(var object) = filled { object[field.name] = .string(path); filled = .object(object) }
            html = catalog.render(template, values: filled, themeID: themeID, density: StylePreferences.density)
            try library.save(html, to: note.path)
            note = library.note(at: note.path) ?? note
        }
        selectedNotePath = note.path
        return note
    }
}

struct ThemeSwatch: View {
    let theme: NoteTheme
    var selected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                ForEach(Array(theme.swatch.enumerated()), id: \.offset) { _, hex in
                    Color(hex: hex)
                }
            }
            .frame(height: 30)
            .clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.1)))
            Text(theme.name).font(.caption.weight(.semibold))
        }
        .padding(6)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(.rect)
    }
}

extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")).prefix(6), radix: 16) ?? 0
        self.init(red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255, blue: Double(value & 0xff) / 255)
    }
}

/// Browse templates, preview them in any style, and create a note filled by the agent or from the example.
struct TemplateGallery: View {
    var browsing = false
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selection: NoteTemplate.ID?

    private let catalog = TemplateCatalog.shared

    private var filtered: [(name: String, templates: [NoteTemplate])] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return catalog.categories.compactMap { category in
            let matches = category.templates.filter {
                query.isEmpty || $0.title.lowercased().contains(query) || $0.description.lowercased().contains(query) || category.name.lowercased().contains(query)
            }
            return matches.isEmpty ? nil : (category.name, matches)
        }
    }

    var body: some View {
        #if os(macOS)
        HStack(spacing: 0) {
            list
                .frame(width: 270)
            Divider()
            if let template = selection.flatMap(catalog.template) {
                TemplateDetail(template: template, browsing: browsing) { if !browsing { dismiss() } }
                    .id(template.id)
            } else {
                ContentUnavailableView("Pick a Template", systemImage: "square.grid.2x2", description: Text("\(catalog.templates.count) layouts, from recipes to project boards."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: browsing ? 600 : 920, minHeight: 600)
        .toolbar {
            if !browsing {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .onAppear { selection = selection ?? catalog.templates.first?.id }
        #else
        list
            .navigationTitle(browsing ? "Templates" : "New from Template")
            .navigationDestination(for: NoteTemplate.ID.self) { id in
                if let template = catalog.template(id) {
                    TemplateDetail(template: template, browsing: browsing) { dismiss() }
                }
            }
            .toolbar {
                if !browsing {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                }
            }
        #endif
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(filtered, id: \.name) { category in
                Section(category.name) {
                    ForEach(category.templates) { template in
                        #if os(macOS)
                        TemplateRow(template: template).tag(template.id)
                        #else
                        NavigationLink(value: template.id) { TemplateRow(template: template) }
                        #endif
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Search templates")
        #if os(macOS)
        .listStyle(.sidebar)
        #endif
    }
}

private struct TemplateRow: View {
    let template: NoteTemplate

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(template.title)
                Text(template.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        } icon: {
            let theme = TemplateCatalog.shared.theme(template.theme)
            Image(systemName: template.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Color(hex: theme?.light["accent"] ?? "#2563eb").gradient, in: .rect(cornerRadius: 7, style: .continuous))
        }
        .padding(.vertical, 2)
    }
}

struct TemplateDetail: View {
    let template: NoteTemplate
    var browsing = false
    var onCreate: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.rendersWebContent) private var rendersWebContent
    @State private var themeID: String
    @State private var request = ""
    @State private var filling = false
    @State private var error: String?
    @State private var photo: URL?
    @State private var choosingPhoto = false

    private let catalog = TemplateCatalog.shared

    init(template: NoteTemplate, browsing: Bool = false, onCreate: @escaping () -> Void) {
        self.template = template
        self.browsing = browsing
        self.onCreate = onCreate
        _themeID = State(initialValue: StylePreferences.theme ?? template.theme)
    }

    var body: some View {
        VStack(spacing: 0) {
            preview
            Divider()
            controls
        }
        .navigationTitle(template.title)
        .fileImporter(isPresented: $choosingPhoto, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { photo = url }
        }
    }

    @ViewBuilder
    private var preview: some View {
        if rendersWebContent {
            HTMLWebView(content: .html(catalog.render(template, values: template.sample, themeID: themeID, density: StylePreferences.density), baseURL: nil))
        } else {
            Color.secondary.opacity(0.08)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(catalog.themes) { theme in
                        ThemeSwatch(theme: theme, selected: theme.id == themeID)
                            .frame(width: 92)
                            .onTapGesture { withAnimation(.snappy) { themeID = theme.id } }
                    }
                }
            }
            if !browsing {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(placeholder, text: $request, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.plain)
                        .padding(10)
                        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 12))
                        .onSubmit(fill)
                    if template.fields.contains(where: { $0.type == .image }) {
                        Button(photo == nil ? "Photo" : photo!.lastPathComponent, systemImage: photo == nil ? "photo.badge.plus" : "photo.fill") { choosingPhoto = true }
                            .lineLimit(1)
                            .frame(maxWidth: 140)
                    }
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                }
                HStack {
                    Button("Use Example") { create(template.sample) }
                        .help("Start from the example content and edit it")
                    Spacer()
                    Button {
                        fill()
                    } label: {
                        if filling {
                            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Filling…") }
                        } else {
                            Label("Fill with \(fillerName)", systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(filling || request.trimmingCharacters(in: .whitespaces).isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .padding(16)
    }

    private var placeholder: String {
        switch template.category {
        case "Travel & Events": "Describe it, like “4 days in Tokyo in April with two kids”"
        case "Food & Home": "Describe it, like “vegetarian weeknight dinners for two”"
        case "Work": "Describe it, or paste your rough notes"
        default: "Describe what this note should hold, or paste rough notes"
        }
    }

    private var fillerName: String {
        switch model.agent.engine {
        case .claudeAPI, .openAICompatible: model.agent.engine.title
        default: "Apple Intelligence"
        }
    }

    private func fill() {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !filling else { return }
        filling = true
        error = nil
        Task {
            do {
                let values = try await TemplateFiller.fill(template, request: text, agent: model.agent, library: model.library)
                create(values)
            } catch {
                self.error = error.localizedDescription
            }
            filling = false
        }
    }

    private func create(_ values: TemplateValue) {
        model.perform {
            try model.createNote(from: template, values: values, themeID: themeID, photo: photo)
            onCreate()
        }
    }
}

/// Swaps a kit-styled HTML note's look in place.
struct NoteStyleMenu: View {
    @Environment(AppModel.self) private var model
    let note: Note

    var body: some View {
        let source = model.library.content(of: note)
        let current = TemplateCatalog.shared.themeID(of: source)
        Menu("Style", systemImage: "paintpalette") {
            ForEach(TemplateCatalog.shared.themes) { theme in
                Button {
                    guard let restyled = TemplateCatalog.shared.applyTheme(theme, to: source, density: StylePreferences.density) else { return }
                    model.perform { try model.library.save(restyled, to: note.path) }
                } label: {
                    if theme.id == current { Label(theme.name, systemImage: "checkmark") } else { Text(theme.name) }
                }
            }
        }
    }
}

/// Snippets for the HTML editor's Insert menu.
struct SnippetMenu: View {
    var insert: (NoteSnippet) -> Void

    var body: some View {
        Menu("Insert", systemImage: "plus.square.on.square") {
            ForEach(TemplateCatalog.shared.snippets) { snippet in
                Button(snippet.title, systemImage: snippet.symbol) { insert(snippet) }
            }
        }
    }
}
