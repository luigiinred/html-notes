import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

#if os(macOS)
/// Finds and drives agent CLIs, which aren't on a GUI app's PATH.
enum CLITools {
    enum Event: Equatable {
        case text(String), delta(String), tool(String), touched(String), session(String), error(String), done
    }

    static let searchPaths: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [".local/bin", ".claude/local", ".npm-global/bin", ".hermes/bin", ".bun/bin"]
            .map { home.appending(path: $0).path(percentEncoded: false) }
            + ["/opt/homebrew/bin", "/usr/local/bin"]
    }()

    static func find(_ command: String) -> String? {
        searchPaths.map { "\($0)/\(command)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (searchPaths + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
        return env
    }

    static func arguments(for engine: AgentChat.Engine, prompt: String, session: String?, resuming: Bool, model: String, root: URL) -> [String] {
        let folder = root.path(percentEncoded: false)
        switch engine {
        case .claudeCode:
            var args = ["-p", prompt, "--output-format", "stream-json", "--verbose",
                        "--append-system-prompt", AgentChat.instructions,
                        "--permission-mode", "acceptEdits",
                        "--allowedTools", "Read", "Edit", "Write", "Glob", "Grep",
                        "--disallowedTools", "Bash", "WebFetch", "WebSearch", "Task", "NotebookEdit"]
            if !model.isEmpty { args += ["--model", model] }
            if let session { args += resuming ? ["--resume", session] : ["--session-id", session] }
            return args
        case .codex:
            var args = ["exec", "--json", "--skip-git-repo-check", "--sandbox", "workspace-write"]
            if !model.isEmpty { args += ["-m", model] }
            if resuming, let session { return args + ["resume", session, prompt] }
            return args + ["-C", folder, prompt]
        case .hermes:
            var args = ["chat", "-q", prompt, "--format", "stream-json", "--in", folder, "--source", "tool"]
            if !model.isEmpty { args += ["-m", model] }
            if resuming, let session { args += ["--resume", session] }
            return args
        default:
            return []
        }
    }

    /// Turns one JSON line from an agent's stream into chat events.
    static func events(from json: [String: Any], engine: AgentChat.Engine) -> [Event] {
        let type = json["type"] as? String
        switch engine {
        case .claudeCode:
            if json["parent_tool_use_id"] is String { return [] }
            switch type {
            case "assistant":
                let content = (json["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
                return content.flatMap { block -> [Event] in
                    if block["type"] as? String == "text", let text = block["text"] as? String, !text.isEmpty { return [.text(text)] }
                    if block["type"] as? String == "tool_use", let name = block["name"] as? String {
                        let input = block["input"] as? [String: Any] ?? [:]
                        return [.tool(AgentChat.describe(tool: name, input: input))] + (AgentChat.touchedPath(tool: name, input: input).map { [.touched($0)] } ?? [])
                    }
                    return []
                }
            case "result":
                return json["is_error"] as? Bool == true ? [.error(json["result"] as? String ?? "Claude Code reported an error."), .done] : [.done]
            default:
                return []
            }

        case .codex:
            let item = json["item"] as? [String: Any] ?? [:]
            switch type {
            case "thread.started":
                return (json["thread_id"] as? String).map { [.session($0)] } ?? []
            case "item.completed":
                switch item["type"] as? String {
                case "agent_message":
                    return (item["text"] as? String).map { [.text($0)] } ?? []
                case "file_change":
                    let paths = (item["changes"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
                    return [.tool("Edited " + (paths.map { URL(filePath: $0).lastPathComponent }.joined(separator: ", ")))] + paths.map { .touched($0) }
                case "command_execution":
                    return [.tool("Ran " + (item["command"] as? String ?? "a command"))]
                case "web_search":
                    return [.tool("Searched the web")]
                case "error":
                    return [.error(item["message"] as? String ?? "Codex reported an error.")]
                default:
                    return []
                }
            case "turn.completed":
                return [.done]
            case "turn.failed":
                return [.error(((json["error"] as? [String: Any])?["message"] as? String) ?? "Codex failed."), .done]
            case "error":
                return [.error(json["message"] as? String ?? "Codex reported an error.")]
            default:
                return []
            }

        case .hermes:
            switch type {
            case "system":
                return (json["session_id"] as? String).flatMap { $0.isEmpty ? nil : [.session($0)] } ?? []
            case "text":
                return (json["text"] as? String).map { [.delta($0)] } ?? []
            case "tool_use":
                let name = json["name"] as? String ?? "tool", input = json["input"] as? [String: Any] ?? [:]
                return [.tool(AgentChat.describe(tool: name, input: input))] + (AgentChat.touchedPath(tool: name, input: input).map { [.touched($0)] } ?? [])
            case "result":
                var events: [Event] = []
                if let id = json["session_id"] as? String, !id.isEmpty { events.append(.session(id)) }
                if let error = json["error"] as? String { events.append(.error(error)) }
                return events + [.done]
            default:
                return []
            }

        default:
            return []
        }
    }
}
#endif

/// Apple Intelligence through the Foundation Models framework, with note tools.
@MainActor
final class OnDeviceAgent {
    #if canImport(FoundationModels)
    private var session: LanguageModelSession?
    #endif

    func reset() {
        #if canImport(FoundationModels)
        session = nil
        #endif
    }

    static var unavailableReason: String? {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.deviceNotEligible):
            return "This device doesn't support Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in System Settings to use it here."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence is still downloading. Try again soon."
        case .unavailable:
            return "Apple Intelligence isn't available right now."
        }
        #else
        return "Apple Intelligence isn't available on this system."
        #endif
    }

    static func isContextOverflow(_ error: Error) -> Bool {
        #if canImport(FoundationModels)
        if case LanguageModelSession.GenerationError.exceededContextWindowSize = error { return true }
        #endif
        return false
    }

    static func message(for error: Error) -> String {
        #if canImport(FoundationModels)
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: return "This chat outgrew the on-device model's memory. Start a new chat."
            case .guardrailViolation: return "Apple Intelligence declined this request."
            default: break
            }
        }
        #endif
        return error.localizedDescription
    }

    /// Remembers what one request has done so far, so a small model can't loop and a fresh session can pick up.
    @MainActor
    final class Progress {
        static let toolLimit = 14
        var calls = 0
        var seen: Set<String> = []
        var page: String?
        var steps: [String] = []
        var open: String?
        var request = ""

        static func asksForNewNote(_ request: String) -> Bool {
            let text = request.lowercased()
            if text.contains("new note") || text.contains("new page") || text.contains("a new ") || text.contains("separate") { return true }
            return text.range(of: #"\b(make|create|start|build|write|draft)\s+(me\s+)?(a|an|another)\b"#, options: .regularExpression) != nil
        }

        /// Returns a note to hand back instead of running the tool, or nil to run it.
        func check(_ name: String, _ input: [String: String]) -> String? {
            calls += 1
            if calls > Self.toolLimit { return "Tool limit reached. Stop calling tools and answer now with what you have." }
            if name == "create_page" || name == "create_from_template", let open, !Self.asksForNewNote(request) {
                return "Don't create a note. The user wants the open note \(open) changed: use add_section with path \(open), or read_note then edit_note."
            }
            let key = name + "|" + input.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
            if (name == "read_note" || name == "search_notes"), !seen.insert(key).inserted {
                return "You already did this and have the result. Don't repeat it. " + (page.map { "Add what you learned to \($0) with add_section, or answer." } ?? "Create the page with create_page, or answer.")
            }
            return nil
        }

        func record(_ name: String, _ input: [String: String], output: String) {
            steps.append(AgentChat.describe(tool: name, input: input))
            if name == "create_page" || name == "create_from_template", output.hasPrefix("Created "), let end = output.range(of: ". Add") {
                page = String(output[output.index(output.startIndex, offsetBy: 8)..<end.lowerBound])
            }
            if name == "add_section" || name == "edit_note" { page = page ?? input["path"] }
        }

        func continuation(of request: String, library: Library) -> String {
            var parts = ["The user asked: " + request]
            if let page, let note = library.note(at: page) {
                let headings = PageBuilder.headings(in: library.content(of: note))
                parts.append("You already created the page \(page)" + (headings.isEmpty ? "." : " with these sections: \(headings.joined(separator: ", ")).") + " Its contents are saved, so don't read it again.")
            }
            let done = Array(NSOrderedSet(array: steps)) as? [String] ?? steps
            if !done.isEmpty { parts.append("Steps already done: " + done.suffix(12).joined(separator: "; ") + ".") }
            parts.append("Finish the request: add any missing sections with add_section, then answer in two sentences.")
            return parts.joined(separator: "\n\n")
        }
    }

    @MainActor
    private static func createFromTemplate(_ input: [String: String], library: Library, progress: Progress, onTool: @MainActor (String, [String: Any]) -> Void) async -> String {
        let name = "create_from_template"
        if let stop = progress.check(name, input) { return stop }
        onTool(name, input)
        let output: String
        if let template = LibraryActions.template(named: input["id"] ?? "") {
            do {
                let result = try await LibraryActions.createFromTemplate(template, request: input["description"] ?? "", folder: input["folder"], in: library) { template, request in
                    try await TemplateFiller.fillOnDevice(template, request: request, library: library)
                }
                output = "Created \(result.note.path). Add to it with add_section." + (result.filled ? "" : " It's blank; fill it with edit_note.")
            } catch {
                output = "Error: \(error.localizedDescription)"
            }
        } else {
            output = "Error: No template with that id; call list_templates."
        }
        progress.record(name, input, output: output)
        return output
    }

    func respond(to prompt: String, request: String, open: String? = nil, library: Library, onTool: @escaping @MainActor (String, [String: Any]) -> Void) async throws -> String {
        #if canImport(FoundationModels)
        let progress = Progress()
        progress.open = open.flatMap { library.note(at: $0) }.map(\.path)
        progress.page = progress.open.flatMap { library.note(at: $0)?.kind == .html ? $0 : nil }
        progress.request = request
        let run: @Sendable (String, [String: String]) async throws -> String = { name, input in
            if name == "create_from_template" {
                return await Self.createFromTemplate(input, library: library, progress: progress, onTool: onTool)
            }
            return try await MainActor.run {
                if let stop = progress.check(name, input) { return stop }
                onTool(name, input)
                // A thrown tool error ends the on-device reply, so hand it back as text the model can act on.
                let output: String
                var input = input
                if name == "search_notes", let page = progress.page { input["exclude"] = page }
                do { output = try NoteTools.run(name, input: input, library: library) } catch { output = "Error: \(error.localizedDescription)" }
                progress.record(name, input, output: output)
                return output.count > 2000 ? String(output.prefix(2000)) + "\n…(cut off)" : output
            }
        }
        var next = prompt
        for attempt in 0..<3 {
            let session = LanguageModelSession(
                tools: [SearchNotesTool(run: run), ReadNoteTool(run: run), ListTemplatesTool(run: run), CreateFromTemplateTool(run: run), CreatePageTool(run: run), AddSectionTool(run: run), EditNoteTool(run: run)],
                instructions: AgentChat.onDeviceInstructions
            )
            self.session = session
            do {
                return try await session.respond(to: next).content
            } catch where Self.isContextOverflow(error) && attempt < 2 {
                // Start over small: the page holds the work, so only a summary carries forward.
                progress.calls = 0
                progress.seen = []
                next = progress.continuation(of: request, library: library)
            }
        }
        return progress.page.map { "I ran out of room, but the work so far is saved in \($0)." } ?? ""
        #else
        throw NoteTools.ToolError(Self.unavailableReason)
        #endif
    }
}

#if canImport(FoundationModels)
private struct SearchNotesTool: Tool {
    let name = "search_notes"
    let description = "Searches titles, tags, folders and text across every note. Supports #tag and in:folder filters."
    let run: @Sendable (String, [String: String]) async throws -> String

    @Generable
    struct Arguments {
        @Guide(description: "What to search for")
        var query: String
    }

    func call(arguments: Arguments) async throws -> String {
        try await run(name, ["query": arguments.query])
    }
}

private struct ReadNoteTool: Tool {
    let name = "read_note"
    let description = "Returns a note's source, given its library path."
    let run: @Sendable (String, [String: String]) async throws -> String

    @Generable
    struct Arguments {
        @Guide(description: "The note's library path, like Dashboards/Garden Sensors.html")
        var path: String
    }

    func call(arguments: Arguments) async throws -> String {
        try await run(name, ["path": arguments.path])
    }
}

private struct ListTemplatesTool: Tool {
    let name = "list_templates"
    let description = "Lists the app's designed page templates, like trip, recipe, meeting notes or weekly plan, with their ids."
    let run: @Sendable (String, [String: String]) async throws -> String

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        try await run(name, ["short": "true"])
    }
}

private struct CreateFromTemplateTool: Tool {
    let name = "create_from_template"
    let description = "Creates a designed page from a template, filled in from a description. Use it instead of create_page when a template fits."
    let run: @Sendable (String, [String: String]) async throws -> String

    @Generable
    struct Arguments {
        @Guide(description: "The template id from list_templates")
        var id: String
        @Guide(description: "What the page is about, with every detail the user gave")
        var description: String
        @Guide(description: "A folder path, or empty for the top level")
        var folder: String
    }

    func call(arguments: Arguments) async throws -> String {
        try await run(name, ["id": arguments.id, "description": arguments.description, "folder": arguments.folder])
    }
}

private struct CreatePageTool: Tool {
    let name = "create_page"
    let description = "Creates a new HTML page and returns its path. Use it first when asked to make a page, plan or research."
    let run: @Sendable (String, [String: String]) async throws -> String

    @Generable
    struct Arguments {
        @Guide(description: "The page title")
        var title: String
        @Guide(description: "One sentence saying what the page is for")
        var summary: String
        @Guide(description: "A folder path, or empty for the top level")
        var folder: String
    }

    func call(arguments: Arguments) async throws -> String {
        try await run(name, ["title": arguments.title, "summary": arguments.summary, "folder": arguments.folder])
    }
}

private struct AddSectionTool: Tool {
    let name = "add_section"
    let description = "Adds a section to an HTML page, or replaces the section with the same heading. Lines starting with - become a list."
    let run: @Sendable (String, [String: String]) async throws -> String

    @Generable
    struct Arguments {
        @Guide(description: "The page's library path")
        var path: String
        @Guide(description: "The section heading")
        var heading: String
        @Guide(description: "The section text: short sentences, and lines starting with - for lists")
        var text: String
    }

    func call(arguments: Arguments) async throws -> String {
        try await run(name, ["path": arguments.path, "heading": arguments.heading, "text": arguments.text])
    }
}

private struct EditNoteTool: Tool {
    let name = "edit_note"
    let description = "Replaces one exact, unique piece of a note's source with new text."
    let run: @Sendable (String, [String: String]) async throws -> String

    @Generable
    struct Arguments {
        @Guide(description: "The note's library path, like Dashboards/Garden Sensors.html")
        var path: String
        @Guide(description: "Text copied exactly from the note")
        var oldText: String
        @Guide(description: "The replacement text")
        var newText: String
    }

    func call(arguments: Arguments) async throws -> String {
        try await run(name, ["path": arguments.path, "old_text": arguments.oldText, "new_text": arguments.newText])
    }
}
#endif
