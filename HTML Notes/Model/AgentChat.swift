import Foundation
import Observation

/// A chat about the library that knows which note is open. It runs on whichever agent the user picks:
/// on-device Apple Intelligence, a local agent CLI on Mac, the Claude API, or any OpenAI-compatible server.
@MainActor
@Observable
final class AgentChat {
    struct Item: Identifiable, Equatable {
        enum Kind: Equatable { case user, assistant, tool, error }
        let id = UUID()
        var kind: Kind
        var text: String
        var context: String?
    }

    enum Engine: String, CaseIterable, Identifiable {
        case appleIntelligence, claudeCode, codex, hermes, claudeAPI, openAICompatible

        var id: String { rawValue }

        var title: String {
            switch self {
            case .appleIntelligence: "Apple Intelligence"
            case .claudeCode: "Claude Code"
            case .codex: "ChatGPT (Codex)"
            case .hermes: "Hermes"
            case .claudeAPI: "Claude API"
            case .openAICompatible: "OpenAI-Compatible Server"
            }
        }

        var symbol: String {
            switch self {
            case .appleIntelligence: "apple.intelligence"
            case .claudeCode, .claudeAPI: "sparkles"
            case .codex: "bubble.left.and.text.bubble.right"
            case .hermes: "bolt.horizontal"
            case .openAICompatible: "server.rack"
            }
        }

        var summary: String {
            switch self {
            case .appleIntelligence: "Runs on this device. Private and free, with a small context, so it reads notes in pieces."
            case .claudeCode: "Runs the Claude Code CLI in your library folder with your Claude login. It can read, search, and edit notes, but can't run commands or browse."
            case .codex: "Runs the Codex CLI with your ChatGPT sign-in, sandboxed to the library folder."
            case .hermes: "Runs your local Hermes Agent in the library folder, with its own model, memory, and skills."
            case .claudeAPI: "Calls the Claude API with your key, which stays in the Keychain."
            case .openAICompatible: "Any server with an OpenAI-style chat API: OpenAI, a Hermes gateway, Ollama, LM Studio, or OpenRouter."
            }
        }

        /// The CLI it runs, for engines that are local agents.
        var command: String? {
            switch self {
            case .claudeCode: "claude"
            case .codex: "codex"
            case .hermes: "hermes"
            default: nil
            }
        }

        var modelChoices: [(id: String, title: String)] {
            switch self {
            case .claudeCode, .claudeAPI:
                [("claude-opus-5-5", "Opus 5.5"), ("claude-sonnet-5-5", "Sonnet 5.5"), ("claude-haiku-5-5", "Haiku 5.5")]
            default:
                []
            }
        }

        var defaultModel: String { modelChoices.first?.id ?? "" }
    }

    struct ServerPreset: Identifiable {
        let name: String
        let url: String
        var id: String { name }
    }

    static let serverPresets = [
        ServerPreset(name: "OpenAI", url: "https://api.openai.com/v1"),
        ServerPreset(name: "Hermes Gateway", url: "http://localhost:8642/v1"),
        ServerPreset(name: "Ollama", url: "http://localhost:11434/v1"),
        ServerPreset(name: "LM Studio", url: "http://localhost:1234/v1"),
        ServerPreset(name: "OpenRouter", url: "https://openrouter.ai/api/v1"),
    ]

    static let claudeKeyAccount = "anthropicAPIKey"
    static let serverKeyAccount = "agentServerKey"

    private(set) var items: [Item] = []
    private(set) var isRunning = false
    private(set) var runningEngine: Engine?

    var engine: Engine {
        didSet {
            UserDefaults.standard.set(engine.rawValue, forKey: "agentEngine")
            if oldValue != engine { resetConversation() }
        }
    }

    var model: String {
        get { UserDefaults.standard.string(forKey: "agentModel.\(engine.rawValue)") ?? engine.defaultModel }
        set { UserDefaults.standard.set(newValue, forKey: "agentModel.\(engine.rawValue)"); modelRevision += 1 }
    }

    var serverURL: String {
        get { UserDefaults.standard.string(forKey: "agentServerURL") ?? Self.serverPresets[0].url }
        set { UserDefaults.standard.set(newValue, forKey: "agentServerURL"); modelRevision += 1 }
    }

    private var modelRevision = 0

    @ObservationIgnored private var cliSession: String?
    @ObservationIgnored private var claudeMessages: [[String: Any]] = []
    @ObservationIgnored private var serverMessages: [[String: Any]] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var streamingItem: UUID?
    @ObservationIgnored let onDevice = OnDeviceAgent()
    #if os(macOS)
    @ObservationIgnored private var process: Process?
    #endif

    init() {
        let saved = UserDefaults.standard.string(forKey: "agentEngine").flatMap(Engine.init)
        engine = saved.flatMap { Self.availableEngines.contains($0) ? $0 : nil } ?? Self.preferredEngine
    }

    static var availableEngines: [Engine] {
        #if os(macOS)
        Engine.allCases
        #else
        [.appleIntelligence, .claudeAPI, .openAICompatible]
        #endif
    }

    private static var preferredEngine: Engine {
        #if os(macOS)
        if CLITools.find("claude") != nil { return .claudeCode }
        #endif
        return OnDeviceAgent.unavailableReason == nil ? .appleIntelligence : .claudeAPI
    }

    // MARK: Keys

    func hasKey(_ account: String) -> Bool { Keychain.read(account)?.isEmpty == false }

    func setKey(_ key: String, account: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { Keychain.delete(account) } else { Keychain.write(trimmed, account: account) }
        modelRevision += 1
    }

    func isReady(_ engine: Engine) -> Bool { problem(for: engine) == nil }

    var setupProblem: String? { problem(for: engine) }

    func problem(for engine: Engine) -> String? {
        _ = modelRevision
        switch engine {
        case .appleIntelligence:
            return OnDeviceAgent.unavailableReason
        case .claudeCode, .codex, .hermes:
            #if os(macOS)
            guard CLITools.find(engine.command ?? "") == nil else { return nil }
            return switch engine {
            case .claudeCode: "Install Claude Code to use it here."
            case .codex: "Install the Codex CLI and sign in with your ChatGPT account (run codex once in Terminal)."
            default: "Install Hermes Agent to use it here."
            }
            #else
            return "\(engine.title) runs on Mac."
            #endif
        case .claudeAPI:
            return hasKey(Self.claudeKeyAccount) ? nil : "Add a Claude API key in Settings ▸ Agent."
        case .openAICompatible:
            if URL(string: serverURL)?.host() == nil { return "Enter the server's URL in Settings ▸ Agent." }
            return model.isEmpty ? "Enter a model name in Settings ▸ Agent." : nil
        }
    }

    // MARK: Conversation

    func reset() {
        stop()
        items = []
        resetConversation()
    }

    private func resetConversation() {
        cliSession = nil
        claudeMessages = []
        serverMessages = []
        onDevice.reset()
    }

    func stop() {
        task?.cancel()
        task = nil
        #if os(macOS)
        process?.terminate()
        process = nil
        #endif
        isRunning = false
        runningEngine = nil
    }

    func send(_ text: String, about note: Note?, library: Library) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isRunning else { return }
        items.append(Item(kind: .user, text: trimmed, context: note?.title))
        if let problem = setupProblem {
            append(.error, problem)
            return
        }
        isRunning = true
        let engine = engine
        runningEngine = engine
        let prompt = Self.contextBlock(for: note) + trimmed
        task = Task {
            switch engine {
            case .appleIntelligence: await runOnDevice(prompt, library: library)
            case .claudeCode, .codex, .hermes:
                #if os(macOS)
                await runCLI(engine, prompt: prompt, library: library)
                #endif
            case .claudeAPI: await runClaudeAPI(prompt, library: library)
            case .openAICompatible: await runServer(prompt, library: library)
            }
            streamingItem = nil
            isRunning = false
            runningEngine = nil
            library.refreshNow()
        }
    }

    // MARK: Prompt

    nonisolated static let instructions = """
    You are the assistant inside HTML Notes, a notes app whose library is a folder of files: .html notes \
    (often dashboards made by agents; full JavaScript and CDN scripts run) and .md Markdown notes. Folders are \
    directories. Each message starts with a <context> block naming the note the user has open; "this note", \
    "this dashboard" and "here" mean that note. Search the whole library when a question needs other notes.
    - Answer briefly in Markdown. Name notes by title and path.
    - When asked to change a note, edit the file directly and keep everything you weren't asked to change. \
    Keep an HTML note's <title> and <meta name="tags">, and a Markdown note's first # heading.
    - Create new notes only when asked. Never delete notes or touch .htmlnotes/.
    - After a change, say in one line what you changed.
    """

    static func contextBlock(for note: Note?) -> String {
        guard let note else { return "<context>No note is open.</context>\n\n" }
        let tags = note.tags.isEmpty ? "" : " Tags: \(note.tags.joined(separator: ", "))."
        return "<context>The user is looking at \"\(note.title)\" at \(note.path) (\(note.kind.title)).\(tags)</context>\n\n"
    }

    /// Shows a finished conversation, for previews and snapshots.
    func show(_ items: [Item]) {
        stop()
        self.items = items
    }

    func append(_ kind: Item.Kind, _ text: String) {
        streamingItem = nil
        items.append(Item(kind: kind, text: text))
    }

    /// Streams text into the current reply, starting one if a tool call came in between.
    func appendDelta(_ text: String) {
        if let id = streamingItem, let index = items.firstIndex(where: { $0.id == id }) {
            items[index].text += text
        } else {
            let start = text.drop { $0.isWhitespace }
            guard !start.isEmpty else { return }
            let item = Item(kind: .assistant, text: String(start))
            items.append(item)
            streamingItem = item.id
        }
    }

    nonisolated static func describe(tool: String, input: [String: Any]) -> String {
        let file = (input["file_path"] ?? input["path"]) as? String
        let name = file.map { URL(filePath: $0).lastPathComponent }
        switch tool.lowercased() {
        case "read", "read_note", "read_file": return "Read \(name ?? "a note")"
        case "edit", "edit_note", "patch", "write_file": return "Edited \(name ?? "a note")"
        case "write", "write_note": return "Wrote \(name ?? "a note")"
        case "grep", "glob", "search_notes", "search_files": return "Searched \((input["pattern"] ?? input["query"]) as? String ?? "notes")"
        case "list_notes": return "Listed notes"
        default: return tool
        }
    }

    // MARK: Apple Intelligence

    private func runOnDevice(_ prompt: String, library: Library) async {
        do {
            let reply = try await onDevice.respond(to: prompt, library: library) { [weak self] name, input in
                self?.append(.tool, Self.describe(tool: name, input: input))
            }
            append(.assistant, reply)
        } catch {
            append(.error, OnDeviceAgent.message(for: error))
        }
    }

    // MARK: Local agent CLIs

    #if os(macOS)
    private func runCLI(_ engine: Engine, prompt: String, library: Library) async {
        guard let command = engine.command, let path = CLITools.find(command) else { return }
        let first = cliSession == nil
        if engine == .claudeCode, first { cliSession = UUID().uuidString }
        let fullPrompt = first && engine != .claudeCode ? Self.instructions + "\n\n" + prompt : prompt
        let arguments = CLITools.arguments(for: engine, prompt: fullPrompt, session: cliSession, resuming: !first,
                                           model: model, root: library.root)

        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.currentDirectoryURL = library.root
        process.environment = CLITools.environment
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        self.process = process
        do {
            try process.run()
        } catch {
            append(.error, error.localizedDescription)
            return
        }

        var finished = false
        do {
            for try await line in output.fileHandleForReading.bytes.lines {
                guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
                for event in CLITools.events(from: json, engine: engine) {
                    switch event {
                    case .text(let text): append(.assistant, text)
                    case .delta(let text): appendDelta(text)
                    case .tool(let text): append(.tool, text)
                    case .session(let id): cliSession = id
                    case .error(let text): append(.error, text)
                    case .done: finished = true
                    }
                }
            }
        } catch {}
        process.waitUntilExit()
        self.process = nil
        if !finished, process.terminationStatus != 0, !Task.isCancelled {
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            append(.error, message.isEmpty ? "\(engine.title) stopped (exit \(process.terminationStatus))." : String(message.suffix(600)))
            if first { cliSession = nil }
        }
    }
    #endif

    // MARK: Claude API

    private func runClaudeAPI(_ prompt: String, library: Library) async {
        guard let key = Keychain.read(Self.claudeKeyAccount) else { return }
        claudeMessages.append(["role": "user", "content": prompt])
        for _ in 0..<24 {
            if Task.isCancelled { return }
            let response: [String: Any]
            do {
                response = try await AgentAPI.claude(key: key, model: model, messages: claudeMessages)
            } catch {
                append(.error, error.localizedDescription)
                claudeMessages.removeLast()
                return
            }
            let content = response["content"] as? [[String: Any]] ?? []
            claudeMessages.append(["role": "assistant", "content": content])
            var results: [[String: Any]] = []
            for block in content {
                switch block["type"] as? String {
                case "text":
                    if let text = block["text"] as? String, !text.isEmpty { append(.assistant, text) }
                case "tool_use":
                    let name = block["name"] as? String ?? ""
                    let input = block["input"] as? [String: Any] ?? [:]
                    append(.tool, Self.describe(tool: name, input: input))
                    var result: [String: Any] = ["type": "tool_result", "tool_use_id": block["id"] as? String ?? ""]
                    do { result["content"] = try NoteTools.run(name, input: input, library: library) } catch {
                        result["content"] = error.localizedDescription
                        result["is_error"] = true
                    }
                    results.append(result)
                default:
                    break
                }
            }
            switch response["stop_reason"] as? String {
            case "tool_use": claudeMessages.append(["role": "user", "content": results])
            case "refusal": append(.error, "Claude declined this request."); return
            case "max_tokens": append(.error, "The reply hit its length limit."); return
            default: return
            }
        }
        append(.error, "Stopped after many tool calls.")
    }

    // MARK: OpenAI-compatible server

    private func runServer(_ prompt: String, library: Library) async {
        guard let base = URL(string: serverURL) else { return }
        if serverMessages.isEmpty { serverMessages.append(["role": "system", "content": Self.instructions]) }
        serverMessages.append(["role": "user", "content": prompt])
        let key = Keychain.read(Self.serverKeyAccount)
        for _ in 0..<24 {
            if Task.isCancelled { return }
            let message: [String: Any]
            let finish: String?
            do {
                (message, finish) = try await AgentAPI.chatCompletion(base: base, key: key, model: model, messages: serverMessages)
            } catch {
                append(.error, error.localizedDescription)
                serverMessages.removeLast()
                return
            }
            serverMessages.append(message)
            if let text = message["content"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                append(.assistant, text)
            }
            let calls = message["tool_calls"] as? [[String: Any]] ?? []
            guard !calls.isEmpty else {
                if finish == "length" { append(.error, "The reply hit its length limit.") }
                return
            }
            for call in calls {
                let function = call["function"] as? [String: Any] ?? [:]
                let name = function["name"] as? String ?? ""
                let input = ((function["arguments"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]) ?? [:]
                append(.tool, Self.describe(tool: name, input: input))
                let output: String
                do { output = try NoteTools.run(name, input: input, library: library) } catch { output = "Error: \(error.localizedDescription)" }
                serverMessages.append(["role": "tool", "tool_call_id": call["id"] as? String ?? "", "content": output])
            }
        }
        append(.error, "Stopped after many tool calls.")
    }
}

/// Raw HTTP calls for the API engines.
enum AgentAPI {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    static func claude(key: String, model: String, messages: [[String: Any]]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "system": AgentChat.instructions,
            "output_config": ["effort": "medium"],
            "fallbacks": "default",
            "tools": NoteTools.claudeDefinitions,
            "messages": messages,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request, service: "The Claude API")
    }

    static func chatCompletion(base: URL, key: String?, model: String, messages: [[String: Any]]) async throws -> ([String: Any], String?) {
        var request = URLRequest(url: base.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if let key, !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization") }
        let body: [String: Any] = ["model": model, "messages": messages, "tools": NoteTools.openAIDefinitions]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await send(request, service: "The server")
        guard let choice = (json["choices"] as? [[String: Any]])?.first, var message = choice["message"] as? [String: Any] else {
            throw Failure(errorDescription: "The server's reply had no message.")
        }
        message["role"] = "assistant"
        return (message, choice["finish_reason"] as? String)
    }

    private static func send(_ request: URLRequest, service: String) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let error = json["error"]
            let message = (error as? [String: Any])?["message"] as? String ?? error as? String
            throw Failure(errorDescription: message ?? "\(service) returned HTTP \(status).")
        }
        return json
    }
}

/// The library as tools, for the engines that don't bring their own file access.
@MainActor
enum NoteTools {
    struct Spec: Sendable {
        let name: String
        let description: String
        let properties: [String: String]
        let required: [String]
    }

    nonisolated static let specs = [
        Spec(name: "search_notes", description: "Searches titles, tags, folders and text across every note. Filters: #tag, in:folder, type:html|md.",
             properties: ["query": "What to search for."], required: ["query"]),
        Spec(name: "list_notes", description: "Lists notes with path, title and tags, newest first, optionally in one folder.",
             properties: ["folder": "A folder path, or empty for the whole library."], required: []),
        Spec(name: "read_note", description: "Returns a note's full source.", properties: ["path": "The note's library path."], required: ["path"]),
        Spec(name: "edit_note", description: "Replaces one exact, unique piece of a note's source with new text.",
             properties: ["path": "The note's library path.", "old_text": "Text copied exactly from the note.", "new_text": "The replacement."],
             required: ["path", "old_text", "new_text"]),
        Spec(name: "write_note", description: "Creates a note, or replaces a whole note. Paths end in .html or .md; folders are created as needed.",
             properties: ["path": "The note's library path.", "content": "The full source."], required: ["path", "content"]),
    ]

    nonisolated private static func schema(_ spec: Spec) -> [String: Any] {
        ["type": "object", "properties": spec.properties.mapValues { ["type": "string", "description": $0] },
         "required": spec.required, "additionalProperties": false]
    }

    nonisolated static var claudeDefinitions: [[String: Any]] {
        specs.map { ["name": $0.name, "description": $0.description, "input_schema": schema($0)] }
    }

    nonisolated static var openAIDefinitions: [[String: Any]] {
        specs.map { ["type": "function", "function": ["name": $0.name, "description": $0.description, "parameters": schema($0)]] }
    }

    struct ToolError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func run(_ name: String, input: [String: Any], library: Library) throws -> String {
        func string(_ key: String) throws -> String {
            guard let value = input[key] as? String else { throw ToolError("Missing \(key).") }
            return value
        }
        func notePath() throws -> String {
            let path = try string("path").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            guard !path.contains(".."), !path.hasPrefix("."), NoteKind(pathExtension: URL(filePath: path).pathExtension) != nil else {
                throw ToolError("Use a library path ending in .html or .md.")
            }
            return path
        }
        func summary(_ note: Note) -> String {
            "- \(note.title) — \(note.path)" + (note.tags.isEmpty ? "" : " [\(note.tags.joined(separator: ", "))]")
        }

        switch name {
        case "search_notes":
            let results = NoteSearch.search(try string("query"), in: library.notes).prefix(20)
            return results.isEmpty ? "No matches." : results.map { summary($0) + "\n  " + $0.file.excerpt }.joined(separator: "\n")
        case "list_notes":
            let folder = (input["folder"] as? String) ?? ""
            let notes = library.notes
                .filter { folder.isEmpty || $0.folder == folder || $0.folder.hasPrefix(folder + "/") }
                .sorted { $0.file.modified > $1.file.modified }
                .prefix(200)
            return notes.isEmpty ? "No notes." : notes.map(summary).joined(separator: "\n")
        case "read_note":
            guard let note = library.note(at: try notePath()) else { throw ToolError("No note at that path.") }
            return library.content(of: note)
        case "edit_note":
            let path = try notePath()
            guard let note = library.note(at: path) else { throw ToolError("No note at that path.") }
            let source = library.content(of: note)
            let old = try string("old_text")
            let count = old.isEmpty ? 0 : source.components(separatedBy: old).count - 1
            guard count == 1 else { throw ToolError(count == 0 ? "old_text isn't in the note." : "old_text appears \(count) times; include more context.") }
            try library.save(source.replacingOccurrences(of: old, with: try string("new_text")), to: path)
            return "Edited \(path)."
        case "write_note":
            let path = try notePath()
            let url = library.url(for: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Library.coordinatedWrite(Data(try string("content").utf8), to: url)
            library.refreshNow()
            return "Wrote \(path)."
        default:
            throw ToolError("Unknown tool \(name).")
        }
    }
}
