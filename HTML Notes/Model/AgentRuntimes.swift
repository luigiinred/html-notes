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

    func respond(to prompt: String, library: Library, onTool: @escaping @MainActor (String, [String: Any]) -> Void) async throws -> String {
        #if canImport(FoundationModels)
        let run: @Sendable (String, [String: String]) async throws -> String = { name, input in
            try await MainActor.run {
                onTool(name, input)
                // A thrown tool error ends the on-device reply, so hand it back as text the model can act on.
                let output: String
                do { output = try NoteTools.run(name, input: input, library: library) } catch { output = "Error: \(error.localizedDescription)" }
                return output.count > 3000 ? String(output.prefix(3000)) + "\n…(cut off)" : output
            }
        }
        // A fresh session per request: the prompt carries the note and a recap, and old turns would overflow.
        let session = LanguageModelSession(
            tools: [SearchNotesTool(run: run), ReadNoteTool(run: run), EditNoteTool(run: run)],
            instructions: AgentChat.onDeviceInstructions
        )
        self.session = session
        return try await session.respond(to: prompt).content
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
