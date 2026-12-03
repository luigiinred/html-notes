import AppIntents
import Foundation

struct TemplateEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Template"
    static let defaultQuery = TemplateQuery()

    let id: String
    let title: String
    let category: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(category)")
    }

    init(_ template: NoteTemplate) {
        id = template.id
        title = template.title
        category = template.category
    }
}

struct TemplateQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [TemplateEntity] {
        identifiers.compactMap { TemplateCatalog.shared.template($0).map(TemplateEntity.init) }
    }

    func entities(matching string: String) async throws -> [TemplateEntity] {
        let key = string.lowercased()
        return TemplateCatalog.shared.templates
            .filter { $0.title.lowercased().contains(key) || $0.id.contains(key) || $0.category.lowercased().contains(key) }
            .map(TemplateEntity.init)
    }

    func suggestedEntities() async throws -> [TemplateEntity] {
        TemplateCatalog.shared.templates.map(TemplateEntity.init)
    }
}

struct CreateFromTemplateIntent: AppIntent {
    static let title: LocalizedStringResource = "Create from Template"
    static let description = IntentDescription("Creates a designed HTML page from one of the app's templates, like a trip, recipe, meeting or weekly plan, filled in from a description.")

    @Parameter(title: "Template")
    var template: TemplateEntity

    @Parameter(title: "Description", description: "What the page is about, like a 4-day Tokyo trip in April.", inputOptions: .init(multiline: true))
    var request: String?

    @Parameter(title: "Folder", description: "A folder path in the library. Leave empty for the top level.")
    var folder: String?

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Create a \(\.$template) page") {
            \.$request
            \.$folder
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<NoteEntity> & ProvidesDialog {
        guard let found = TemplateCatalog.shared.template(template.id) else { throw NoteIntentError.missing }
        let library = model.library.loadedForIntents()
        let agent = model.agent
        let result = try await LibraryActions.createFromTemplate(found, request: request ?? "", folder: folder, in: library) { template, request in
            try await TemplateFiller.fill(template, request: request, agent: agent, library: library)
        }
        let dialog: IntentDialog = result.filled || (request ?? "").isEmpty
            ? "Created “\(result.note.title)” from the \(found.title) template."
            : "Created a blank \(found.title) page. Filling it in needs Apple Intelligence or an API agent."
        return .result(value: library.entity(for: result.note), dialog: dialog)
    }
}
