import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Turns a request like "a 4-day Tokyo trip in April" into a template's field values.
/// Apple Intelligence fills a runtime schema; API agents get a forced tool or JSON.
@MainActor
enum TemplateFiller {
    static func instructions(for template: NoteTemplate, style: String) -> String {
        """
        You fill in a "\(template.title)" note template: \(template.description)
        Write specific, realistic, useful content for the user's request. Keep each field short and \
        scannable: no Markdown, no HTML, no emoji unless the user's style asks for them. Leave a field empty \
        rather than inventing facts the user would need to be true, like booking codes, prices or addresses.
        \(style.isEmpty ? "" : "What the user likes:\n\(style)")
        """
    }

    static func fill(_ template: NoteTemplate, request: String, agent: AgentChat, library: Library) async throws -> TemplateValue {
        let system = instructions(for: template, library: library)
        switch agent.engine {
        case .claudeAPI:
            return try await fillWithClaude(template, request: request, system: system, model: agent.model)
        case .openAICompatible:
            return try await fillWithServer(template, request: request, system: system, agent: agent)
        default:
            if OnDeviceAgent.unavailableReason == nil {
                return try await fillOnDevice(template, request: request, system: system)
            }
            throw NoteTools.ToolError("Filling templates needs Apple Intelligence, the Claude API or an OpenAI-compatible server. Pick one in Settings.")
        }
    }

    static func fillOnDevice(_ template: NoteTemplate, request: String, library: Library) async throws -> TemplateValue {
        try await fillOnDevice(template, request: request, system: instructions(for: template, library: library))
    }

    private static func instructions(for template: NoteTemplate, library: Library) -> String {
        let style = AgentMemory.learns ? library.memory.entries(for: .user).map { "- \($0.text)" }.joined(separator: "\n") : ""
        return instructions(for: template, style: style)
    }

    // MARK: JSON Schema, for API agents

    static func jsonSchema(for fields: [NoteTemplate.Field]) -> [String: Any] {
        var properties: [String: Any] = [:]
        for field in fields {
            let description = [field.label, field.hint].compactMap { $0 }.joined(separator: ": ")
            switch field.type {
            case .string, .text, .image:
                properties[field.name] = ["type": "string", "description": description]
            case .list:
                properties[field.name] = ["type": "array", "description": description, "items": ["type": "string"]]
            case .items:
                properties[field.name] = ["type": "array", "description": description, "items": jsonSchema(for: field.fields ?? [])]
            }
        }
        let filled = fields.filter { $0.type != .image }
        return ["type": "object", "properties": properties.filter { key, _ in filled.contains { $0.name == key } },
                "required": filled.map(\.name), "additionalProperties": false]
    }

    private static func fillWithClaude(_ template: NoteTemplate, request: String, system: String, model: String) async throws -> TemplateValue {
        guard let key = Keychain.read(AgentChat.claudeKeyAccount), !key.isEmpty else { throw NoteTools.ToolError("Add a Claude API key in Settings.") }
        let tool: [String: Any] = ["name": "fill_template", "description": "Fills the template's fields.", "input_schema": jsonSchema(for: template.fields)]
        let reply = try await AgentAPI.claude(key: key, model: model.isEmpty ? "claude-opus-5-5" : model,
                                              messages: [["role": "user", "content": request]], system: system,
                                              tools: [tool], toolChoice: ["type": "tool", "name": "fill_template"])
        let blocks = reply["content"] as? [[String: Any]] ?? []
        guard let input = blocks.first(where: { $0["type"] as? String == "tool_use" })?["input"] else {
            throw NoteTools.ToolError("Claude didn't fill the template.")
        }
        return TemplateValue(json: input)
    }

    private static func fillWithServer(_ template: NoteTemplate, request: String, system: String, agent: AgentChat) async throws -> TemplateValue {
        guard let base = URL(string: agent.serverURL), !agent.serverURL.isEmpty else { throw NoteTools.ToolError("Add a server URL in Settings.") }
        let schema = jsonSchema(for: template.fields)
        let schemaText = String(decoding: (try? JSONSerialization.data(withJSONObject: schema, options: [.prettyPrinted, .sortedKeys])) ?? Data(), as: UTF8.self)
        let messages: [[String: Any]] = [
            ["role": "system", "content": system + "\nReply with only a JSON object matching this schema:\n" + schemaText],
            ["role": "user", "content": request],
        ]
        let (message, _) = try await AgentAPI.chatCompletion(base: base, key: Keychain.read(AgentChat.serverKeyAccount), model: agent.model,
                                                             messages: messages, tools: nil, extra: ["response_format": ["type": "json_object"]])
        let text = message["content"] as? String ?? ""
        guard let object = parseJSONObject(text) else { throw NoteTools.ToolError("The server's reply wasn't JSON.") }
        return TemplateValue(json: object)
    }

    nonisolated static func parseJSONObject(_ text: String) -> Any? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8))
    }

    // MARK: Apple Intelligence

    private static func fillOnDevice(_ template: NoteTemplate, request: String, system: String) async throws -> TemplateValue {
        #if canImport(FoundationModels)
        let root = schema(named: template.id, fields: template.fields.filter { $0.type != .image })
        let generation = try GenerationSchema(root: root, dependencies: [])
        let session = LanguageModelSession(instructions: system)
        do {
            let response = try await session.respond(to: request, schema: generation)
            return value(from: response.content, fields: template.fields)
        } catch {
            throw NoteTools.ToolError(OnDeviceAgent.message(for: error))
        }
        #else
        throw NoteTools.ToolError(OnDeviceAgent.unavailableReason ?? "Apple Intelligence isn't available.")
        #endif
    }

    #if canImport(FoundationModels)
    private static func schema(named name: String, fields: [NoteTemplate.Field]) -> DynamicGenerationSchema {
        DynamicGenerationSchema(name: name, properties: fields.map { field in
            let description = [field.label, field.hint].compactMap { $0 }.joined(separator: ": ")
            let schema: DynamicGenerationSchema
            switch field.type {
            case .string, .text, .image:
                schema = DynamicGenerationSchema(type: String.self)
            case .list:
                schema = DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self), maximumElements: 14)
            case .items:
                schema = DynamicGenerationSchema(arrayOf: Self.schema(named: name + "_" + field.name, fields: field.fields ?? []), maximumElements: 10)
            }
            return DynamicGenerationSchema.Property(name: field.name, description: description, schema: schema)
        })
    }

    private static func value(from content: GeneratedContent, fields: [NoteTemplate.Field]) -> TemplateValue {
        var object: [String: TemplateValue] = [:]
        for field in fields {
            switch field.type {
            case .string, .text, .image:
                object[field.name] = .string((try? content.value(String.self, forProperty: field.name)) ?? "")
            case .list:
                let items = (try? content.value([String].self, forProperty: field.name)) ?? []
                object[field.name] = .list(items.map(TemplateValue.string))
            case .items:
                let items = (try? content.value([GeneratedContent].self, forProperty: field.name)) ?? []
                object[field.name] = .list(items.map { value(from: $0, fields: field.fields ?? []) })
            }
        }
        return .object(object)
    }
    #endif

    /// Empty values for every field, so a template can start blank.
    static func blank(_ fields: [NoteTemplate.Field], title: String) -> TemplateValue {
        var object: [String: TemplateValue] = [:]
        for field in fields {
            switch field.type {
            case .string, .text, .image: object[field.name] = .string("")
            case .list, .items: object[field.name] = .list([])
            }
        }
        object["title"] = .string(title)
        return .object(object)
    }
}
