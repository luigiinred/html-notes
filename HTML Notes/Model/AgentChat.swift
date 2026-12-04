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
        var date = Date()
        /// The note a tool call wrote, as the agent named it (absolute or library-relative).
        var path: String?
        var images: [Data] = []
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

        /// Calls the app's note tools itself, so it gets the memory tool instead of tags.
        var hasNoteToolAPI: Bool { self == .claudeAPI || self == .openAICompatible }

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
    @ObservationIgnored private let liveActivity = AgentLiveActivity()
    @ObservationIgnored private var pendingImages: [Data] = []

    private func takePendingImages() -> [Data] {
        defer { pendingImages = [] }
        return pendingImages
    }
    private(set) var isRunning = false
    /// When each turn finished, keyed by the user message that started it.
    private(set) var turnEnds: [UUID: Date] = [:]
    private var currentTurn: UUID?
    private(set) var replyingTo: UUID?
    @ObservationIgnored private var turnsSinceMemory = 0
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

    static var isSandboxed: Bool { ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil }

    static var availableEngines: [Engine] {
        #if os(macOS)
        // Sandboxed builds can't launch command-line agents.
        isSandboxed ? [.appleIntelligence, .claudeAPI, .openAICompatible] : Engine.allCases
        #else
        [.appleIntelligence, .claudeAPI, .openAICompatible]
        #endif
    }

    private static var preferredEngine: Engine {
        #if os(macOS)
        if !isSandboxed, CLITools.find("claude") != nil { return .claudeCode }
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

    private func endTurn() {
        if let currentTurn {
            turnEnds[currentTurn] = Date()
            let reply = items.last { $0.kind == .assistant }?.text
            liveActivity.finish(reply?.split(separator: "\n").first.map(String.init))
        }
        currentTurn = nil
    }

    func reset() {
        stop()
        items = []
        turnEnds = [:]
        resetConversation()
    }

    private func resetConversation() {
        turnsSinceMemory = 0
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
        endTurn()
        isRunning = false
        runningEngine = nil
        replyingTo = nil
    }

    func send(_ text: String, about note: Note?, library: Library, images: [Data] = [], replyingTo commentID: UUID? = nil, shown: String? = nil) {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty, !isRunning else { return }
        if trimmed.isEmpty { trimmed = "Look at the attached image." }
        let userItem = Item(kind: .user, text: shown ?? trimmed, context: note?.title, images: images)
        items.append(userItem)
        if let problem = setupProblem {
            append(.error, problem)
            return
        }
        isRunning = true
        currentTurn = userItem.id
        liveActivity.start(request: shown ?? trimmed, engine: engine.title)
        replyingTo = commentID
        let engine = engine
        runningEngine = engine
        let comments = note.map { library.comments(for: $0.path) } ?? []
        let firstTurn = !items.contains { $0.kind != .user } && items.filter { $0.kind == .user }.count == 1
        let memory = AgentMemory.learns ? Self.memoryBlock(library.memory, engine: engine, firstTurn: firstTurn, nudge: turnsSinceMemory >= AgentMemory.nudgeInterval) : ""
        if !memory.isEmpty, turnsSinceMemory >= AgentMemory.nudgeInterval { turnsSinceMemory = 0 }
        turnsSinceMemory += 1
        var prompt = engine == .appleIntelligence
            ? Self.onDevicePrompt(trimmed, note: note, recap: Self.recap(items.dropLast()))
            : Self.contextBlock(for: note, comments: comments) + memory + trimmed
        pendingImages = images
        if !images.isEmpty {
            switch engine {
            case .appleIntelligence:
                append(.error, "Apple Intelligence can't see images. Pick Claude or another agent to send them.")
            case .claudeCode, .codex, .hermes:
                let paths = AgentImage.writeForCLI(images)
                prompt += "\n\nAttached images (read them with your file tools):\n" + paths.joined(separator: "\n")
            case .claudeAPI, .openAICompatible:
                break
            }
        }
        let start = items.count
        let memoryBefore = library.memory
        let agentReplies = commentID.flatMap { library.comment($0) }?.comment.messages.filter(\.isAgent).count ?? 0
        task = Task {
            switch engine {
            case .appleIntelligence: await runOnDevice(prompt, short: Self.onDevicePrompt(trimmed, note: note, recap: nil, excerpt: 600), request: trimmed, open: note?.path, library: library)
            case .claudeCode, .codex, .hermes:
                #if os(macOS)
                await runCLI(engine, prompt: prompt, library: library)
                #endif
            case .claudeAPI: await runClaudeAPI(prompt, library: library)
            case .openAICompatible: await runServer(prompt, library: library)
            }
            streamingItem = nil
            applyMemoryTags(from: start, engine: engine, library: library)
            if library.memory != memoryBefore { turnsSinceMemory = 0 }
            endTurn()
            isRunning = false
            runningEngine = nil
            library.refreshNow()
            if let commentID { postReply(to: commentID, from: start, unless: agentReplies, engine: engine, library: library) }
            replyingTo = nil
        }
    }

    /// Ask the agent about one comment thread; its answer is posted to the thread.
    func reply(to commentID: UUID, about note: Note?, library: Library) {
        guard let thread = library.comment(commentID) else { return }
        let request = """
        Reply to this comment thread. If it asks for a change to the note, make it. Your final message is posted \
        to the thread as your reply, so write it to the commenter, briefly.

        \(thread.comment.transcript(path: thread.path))
        """
        send(request, about: note, library: library, replyingTo: commentID, shown: "Reply to the comment on “\(thread.comment.quote.prefix(60))”")
    }

    /// Hermes-style memory: a snapshot at the start of a chat, and now and then a reminder to save what it learned.
    static func memoryBlock(_ memory: AgentMemory, engine: Engine, firstTurn: Bool, nudge: Bool) -> String {
        var parts: [String] = []
        if firstTurn {
            let how = engine.hasNoteToolAPI
                ? "Save with the memory tool (action add, patch or remove; target user or library)."
                : #"Save by ending your reply with tags the app removes before showing it: <memory action="add" target="user">User likes charts with weekly totals</memory>, or action="patch" with old="part of the entry" to rewrite one, or <memory action="remove" target="user" old="part of the entry"/>."#
            parts.append("""
            You have a small persistent memory that is shown to you at the start of every chat. \
            Target "user": who the user is and what they like to see (style, layout, tone, detail, recurring interests). \
            Target "library": standing facts and conventions about this library. \
            Save only facts grounded in this conversation, written as short declarative facts ("User prefers dark dashboards", \
            not "Always use dark mode"). Never turn a one-off request into a standing preference unless the user said \
            "always", "from now on" or "remember". Skip task progress and anything obvious. Keep the stores small: patch \
            or merge entries rather than adding near-duplicates. \(how)
            """)
            let snapshot = memory.promptBlock
            parts.append(snapshot.isEmpty ? "Your memory is empty so far." : snapshot)
        }
        if nudge {
            parts.append("Before answering, consider whether this chat has shown a lasting preference or fact worth saving to memory.")
        }
        return parts.isEmpty ? "" : "<memory_context>\n" + parts.joined(separator: "\n\n") + "\n</memory_context>\n\n"
    }

    /// Applies and hides `<memory>` tags from agents that don't have the memory tool.
    private func applyMemoryTags(from start: Int, engine: Engine, library: Library) {
        for index in items.indices.dropFirst(start) where items[index].kind == .assistant && items[index].text.contains("<memory") {
            let (text, changes) = AgentMemory.extractTags(from: items[index].text)
            items[index].text = text
            for (action, target, content, old) in changes {
                guard AgentMemory.learns else { break }
                do {
                    try library.changeMemory(action, target: target, content: content, oldText: old, source: engine.title)
                    items.insert(Item(kind: .tool, text: Self.memoryNote(action, content: content ?? old ?? "")), at: index + 1)
                } catch {
                    items.insert(Item(kind: .tool, text: "Couldn't save to memory: \(error.localizedDescription)"), at: index + 1)
                }
            }
        }
        items.removeAll { $0.kind == .assistant && $0.text.isEmpty }
    }

    nonisolated static func memoryNote(_ action: AgentMemory.Action, content: String) -> String {
        switch action {
        case .add: "Remembered: \(content)"
        case .patch: "Updated memory: \(content)"
        case .remove: "Forgot: \(content)"
        }
    }

    private func postReply(to id: UUID, from start: Int, unless agentReplies: Int, engine: Engine, library: Library) {
        guard let thread = library.comment(id), thread.comment.messages.filter(\.isAgent).count == agentReplies else { return }
        let reply = items.dropFirst(start).filter { $0.kind == .assistant }.map(\.text).joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let error = items.dropFirst(start).last { $0.kind == .error }?.text
        guard !reply.isEmpty || error != nil else { return }
        try? library.reply(to: id, text: reply.isEmpty ? "I couldn't answer: \(error ?? "")" : reply, author: engine.title, isAgent: true)
    }

    // MARK: Prompt

    nonisolated static let instructions = """
    You are the assistant inside Leaf Notes, a notes app whose library is a folder of files: .html notes \
    (often dashboards made by agents; full JavaScript and CDN scripts run) and .md Markdown notes. Folders are \
    directories. Each message starts with a <context> block naming the note the user has open; "this note", \
    "this dashboard" and "here" mean that note. Search the whole library when a question needs other notes.
    - Answer briefly in Markdown. Name notes by title and path.
    - When asked to change a note, edit the file directly and keep everything you weren't asked to change. \
    Keep an HTML note's <title> and <meta name="tags">, and a Markdown note's first # heading.
    - Create new notes only when asked. Never delete notes or write inside .htmlnotes/.
    - People leave comments on text or images in a note. The <context> block lists the open note's comments; \
    all comments are in .htmlnotes/library.json under "comments", keyed by note path. Read them there if you \
    need to, but never edit that file; use the comment tools when you have them.
    - After a change, say in one line what you changed.
    """ + designFreedom

    /// Strong models design pages themselves; the kit and templates are there to borrow from, not rules.
    nonisolated static let designFreedom = """

    - For a new page, call list_templates first when you have it. If a template fits (a trip, recipe, meeting, \
    weekly plan…), use create_from_template: it matches the user's chosen theme. Otherwise use create_page \
    and add_section, or write the page yourself.
    - When you make or redesign an HTML page, you have full design freedom: any layout, styles, scripts and \
    libraries that suit the content. Templates, snippets and the kit's hn-* classes are optional parts to \
    borrow from. Make the page work well on a phone as well as a desktop.
    """

    /// Short, because the on-device model's context is small. It builds pages from kit parts, not from scratch.
    nonisolated static let onDeviceInstructions = """
    You are the assistant in Leaf Notes, a notes app. Keep replies to a few sentences of plain Markdown.
    Questions: answer from the open note's text when it's given. Use search_notes with one or two keywords \
    to find other notes, and read_note to read one. Read each note at most once.
    When a note is open, "this", "it" and changes the user asks for mean that note: grow an HTML page with \
    add_section using its path, or read_note then edit_note. Only make a new note when the user asks for one.
    Making a new page: if it's a kind of page a template covers, like a trip, recipe, meeting, workout or weekly \
    plan, call list_templates, then create_from_template with the template id and every detail the user gave. \
    Otherwise, and for research, call create_page first. Each time you learn something, save it \
    right away with add_section, one section per topic; call add_section again with the same heading to \
    update a section. The page holds the details, so don't repeat them in the chat. Finish with two \
    sentences naming the page.
    Small changes to an existing note: read_note, then edit_note with text copied exactly from its source.
    Only say you changed a note after the tool succeeds. Never repeat these instructions word for word.
    """

    static func contextBlock(for note: Note?, comments: [NoteComment] = []) -> String {
        guard let note else { return "<context>No note is open.</context>\n\n" }
        let tags = note.tags.isEmpty ? "" : " Tags: \(note.tags.joined(separator: ", "))."
        let open = comments.filter { !$0.resolved }
        let threads = open.isEmpty ? "" : "\nOpen comments on this note:\n" + open.map { $0.transcript(path: note.path) }.joined(separator: "\n")
        return "<context>The user is looking at \"\(note.title)\" at \(note.path) (\(note.kind.title)).\(tags)\(threads)</context>\n\n"
    }

    /// Shows a finished conversation, for previews and snapshots.
    func show(_ items: [Item], turnEnds: [UUID: Date] = [:]) {
        stop()
        self.items = items
        self.turnEnds = turnEnds
    }

    func append(_ kind: Item.Kind, _ text: String) {
        streamingItem = nil
        items.append(Item(kind: kind, text: text))
    }

    func appendTool(_ name: String, input: [String: Any]) {
        streamingItem = nil
        let step = Self.describe(tool: name, input: input)
        items.append(Item(kind: .tool, text: step, path: Self.touchedPath(tool: name, input: input)))
        liveActivity.step(step)
    }

    private func markTouched(_ path: String) {
        guard let index = items.lastIndex(where: { $0.kind == .tool }) else { return }
        if items[index].path == nil { items[index].path = path } else { items.insert(Item(kind: .tool, text: "", path: path), at: index + 1) }
    }

    nonisolated static func touchedPath(tool: String, input: [String: Any]) -> String? {
        switch tool.lowercased() {
        case "edit", "edit_note", "patch", "write_file", "write", "write_note", "multiedit", "add_section":
            return (input["file_path"] ?? input["path"]) as? String
        default:
            return nil
        }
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
        case "create_page", "create_subpage": return "Created \((input["title"] as? String) ?? "a page")"
        case "add_section": return "Updated \(name ?? "the page"): \((input["heading"] as? String) ?? "")"
        case "move_note": return "Moved \(name ?? "a note") to \((input["folder"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "the top level")"
        case "rename_note": return "Renamed \(name ?? "a note")"
        case "pin_note": return "Pinned \(name ?? "a note")"
        case "create_project": return "Created the project \((input["name"] as? String) ?? "")"
        case "list_projects": return "Listed projects"
        case "set_project_status": return "Marked \(name ?? "a project") \((input["status"] as? String) ?? "")"
        case "tag_note": return "Tagged \(name ?? "a note")"
        case "list_folders": return "Listed folders"
        case "create_folder": return "Created the folder \((input["path"] as? String) ?? "")"
        case "rename_folder": return "Renamed a folder"
        case "grep", "glob", "search_notes", "search_files": return "Searched \((input["pattern"] ?? input["query"]) as? String ?? "notes")"
        case "list_notes": return "Listed notes"
        case "list_templates", "template_fields": return "Looked at templates"
        case "create_from_template": return "Wrote \((input["id"] as? String) ?? "a") template note"
        case "list_open_items": return "Looked at open items"
        case "list_comments": return "Read comments"
        case "reply_to_comment": return "Replied to a comment"
        case "resolve_comment": return "Resolved a comment"
        case "memory":
            return memoryNote(AgentMemory.Action(rawValue: input["action"] as? String ?? "") ?? .add,
                              content: (input["content"] ?? input["old_text"]) as? String ?? "")
        default: return tool
        }
    }

    // MARK: Apple Intelligence

    private func runOnDevice(_ prompt: String, short: String, request: String, open: String?, library: Library) async {
        let onTool: @MainActor (String, [String: Any]) -> Void = { [weak self] name, input in self?.appendTool(name, input: input) }
        do {
            let reply: String
            do {
                reply = try await onDevice.respond(to: prompt, request: request, open: open, library: library, onTool: onTool)
            } catch where OnDeviceAgent.isContextOverflow(error) {
                reply = try await onDevice.respond(to: short, request: request, open: open, library: library, onTool: onTool)
            }
            append(.assistant, reply.isEmpty ? "Apple Intelligence didn't answer. Try asking another way." : reply)
        } catch {
            append(.error, OnDeviceAgent.message(for: error))
        }
    }

    /// The on-device model has a small context and copies tagged blocks back, so it gets plain sentences.
    nonisolated static func onDevicePrompt(_ request: String, note: Note?, recap: String?, excerpt: Int = 2400) -> String {
        var parts: [String] = []
        if let recap { parts.append("Earlier in this chat:\n" + recap) }
        if let note {
            let text = note.file.searchText.prefix(excerpt)
            let how = note.kind == .html ? "add_section with path \(note.path), or edit_note" : "edit_note on \(note.path)"
            parts.append("The user has the note \"\(note.title)\" open (path: \(note.path)). Changes they ask for go into this note with \(how), not into a new note. Its text:\n" + text)
        }
        parts.append("The user asks: " + request)
        return parts.joined(separator: "\n\n")
    }

    /// The last question and answer before this one, cut short.
    nonisolated static func recap(_ items: some BidirectionalCollection<Item>) -> String? {
        guard let question = items.last(where: { $0.kind == .user }) else { return nil }
        let answer = items.last(where: { $0.kind == .assistant })?.text ?? ""
        return "User: \(question.text.prefix(300))\nYou: \(answer.prefix(400))"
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
                    case .touched(let path): markTouched(path)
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
        let images = takePendingImages()
        claudeMessages.append(["role": "user", "content": images.isEmpty ? prompt as Any : images.map(AgentImage.claudeBlock) + [["type": "text", "text": prompt]]])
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
                    appendTool(name, input: input)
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
        let images = takePendingImages()
        serverMessages.append(["role": "user", "content": images.isEmpty ? prompt as Any : [["type": "text", "text": prompt]] + images.map(AgentImage.openAIBlock)])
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
                appendTool(name, input: input)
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

    static func claude(key: String, model: String, messages: [[String: Any]], system: String = AgentChat.instructions,
                       tools: [[String: Any]] = NoteTools.claudeDefinitions, toolChoice: [String: Any]? = nil) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "system": system,
            "fallbacks": "default",
            "tools": tools,
            "messages": messages,
        ]
        if let toolChoice {
            body["tool_choice"] = toolChoice
        } else {
            body["output_config"] = ["effort": "medium"]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request, service: "The Claude API")
    }

    static func chatCompletion(base: URL, key: String?, model: String, messages: [[String: Any]],
                               tools: [[String: Any]]? = NoteTools.openAIDefinitions, extra: [String: Any] = [:]) async throws -> ([String: Any], String?) {
        var request = URLRequest(url: base.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if let key, !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization") }
        var body: [String: Any] = ["model": model, "messages": messages]
        if let tools { body["tools"] = tools }
        body.merge(extra) { _, new in new }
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
        Spec(name: "create_page", description: "Creates an HTML page and returns its path. Use it first when making a page, plan or research; then grow it with add_section.",
             properties: ["title": "The page title.", "summary": "One sentence on what it's for.", "folder": "A folder path, or empty."], required: ["title"]),
        Spec(name: "add_section", description: "Adds a section to an HTML page, or replaces the section with the same heading. Lines starting with - become a list.",
             properties: ["path": "The page's library path.", "heading": "The section heading.", "text": "The section text."], required: ["path", "heading", "text"]),
        Spec(name: "create_subpage", description: "Creates an HTML subpage under a page.",
             properties: ["path": "The parent page's library path.", "title": "The subpage title.", "text": "Optional HTML for its body."], required: ["path", "title"]),
        Spec(name: "move_note", description: "Moves a note into a folder, creating the folder if needed. Empty folder means the top level.",
             properties: ["path": "The note's library path.", "folder": "The folder path."], required: ["path"]),
        Spec(name: "rename_note", description: "Renames a note, changing its title and file name.",
             properties: ["path": "The note's library path.", "title": "The new title."], required: ["path", "title"]),
        Spec(name: "pin_note", description: "Pins or unpins a note.",
             properties: ["path": "The note's library path.", "pinned": "\"true\" or \"false\"."], required: ["path"]),
        Spec(name: "list_folders", description: "Lists every folder path in the library.", properties: [:], required: []),
        Spec(name: "create_project", description: "Creates a project: a page in Projects/ marked as a project, with a subpage folder for its notes. Put the project's notes there with create_subpage.",
             properties: ["name": "The project name.", "summary": "One sentence on the goal.", "status": "active, paused or done."], required: ["name"]),
        Spec(name: "list_projects", description: "Lists projects with their status and how many notes each has.", properties: [:], required: []),
        Spec(name: "set_project_status", description: "Sets a project's status to active, paused or done.",
             properties: ["path": "The project page's library path.", "status": "active, paused or done."], required: ["path", "status"]),
        Spec(name: "tag_note", description: "Adds or removes tags on a note, to organize it and find it later with #tag searches. Tags are short, lowercase words.",
             properties: ["path": "The note's library path.", "add": "Comma-separated tags to add.", "remove": "Comma-separated tags to remove."], required: ["path"]),
        Spec(name: "create_folder", description: "Creates a folder; a path like Work/Reports creates each level.",
             properties: ["path": "The folder path."], required: ["path"]),
        Spec(name: "rename_folder", description: "Renames a folder; its notes move with it.",
             properties: ["path": "The folder path.", "name": "The new name."], required: ["path", "name"]),
        Spec(name: "list_open_items", description: "Lists unchecked checklist and task items across every HTML note, with their note paths and due dates.",
             properties: ["query": "Optional text to filter items by."], required: []),
        Spec(name: "list_comments", description: "Lists comment threads, with ids, quoted text and replies. Open threads only unless include_resolved is \"true\".",
             properties: ["path": "A note's library path, or empty for every note.", "include_resolved": "\"true\" to include resolved threads."], required: []),
        Spec(name: "reply_to_comment", description: "Adds your reply to a comment thread.",
             properties: ["id": "The comment id.", "text": "Your reply."], required: ["id", "text"]),
        Spec(name: "memory", description: "Saves, rewrites or removes one entry in your persistent memory, which you see at the start of every chat. Target user: who the user is and what they like to see. Target library: standing facts about this library.",
             properties: ["action": "add, patch or remove.", "target": "user or library.", "content": "The entry's text, for add and patch.",
                          "old_text": "A unique piece of the existing entry, for patch and remove."], required: ["action", "target"]),
        Spec(name: "list_templates", description: "Lists the app's designed note templates (recipes, itineraries, meeting notes, kanban boards…) with their ids.",
             properties: [:], required: []),
        Spec(name: "template_fields", description: "Returns a template's fields as JSON Schema, so you can fill it.",
             properties: ["id": "The template id."], required: ["id"]),
        Spec(name: "create_from_template", description: "Creates a designed HTML page from a template, in the user's theme. Prefer this over create_page or hand-written HTML when a template fits; call template_fields for the values.",
             properties: ["id": "The template id.", "values": "A JSON object matching template_fields.", "folder": "A folder path, or empty."], required: ["id", "values"]),
        Spec(name: "resolve_comment", description: "Marks a comment thread resolved, once what it asked for is done.",
             properties: ["id": "The comment id."], required: ["id"]),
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

    /// Finds an existing note from what a model passed: a path, a path without its extension,
    /// an absolute path or file URL inside the library, a file name, or a title.
    static func resolve(_ raw: String, in library: Library) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'`"))
        if let url = URL(string: text), url.isFileURL { text = url.path(percentEncoded: false) }
        let root = library.root.standardizedFileURL.path(percentEncoded: false)
        if text.hasPrefix(root) { text = String(text.dropFirst(root.count)) }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !text.isEmpty, !text.contains("..") else { return nil }
        let notes = library.notes
        let lower = text.lowercased()
        if let note = notes.first(where: { $0.path == text }) ?? notes.first(where: { $0.path.lowercased() == lower }) { return note.path }
        let stem = { (path: String) in (path as NSString).deletingPathExtension.lowercased() }
        if let note = notes.first(where: { stem($0.path) == stem(text) }) { return note.path }
        let name = (lower as NSString).lastPathComponent
        let byName = notes.filter { ($0.path.lowercased() as NSString).lastPathComponent == name || stem(($0.path as NSString).lastPathComponent) == stem(name) }
        if byName.count == 1 { return byName[0].path }
        let byTitle = notes.filter { $0.title.lowercased() == lower || $0.title.lowercased() == stem(name) }
        return byTitle.count == 1 ? byTitle[0].path : nil
    }

    static func run(_ name: String, input: [String: Any], library: Library) throws -> String {
        func string(_ key: String) throws -> String {
            guard let value = input[key] as? String else { throw ToolError("Missing \(key).") }
            return value
        }
        func notePath() throws -> String {
            let path = try string("path")
            if let existing = resolve(path, in: library) { return existing }
            let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            guard !trimmed.contains(".."), !trimmed.hasPrefix("."), NoteKind(pathExtension: URL(filePath: trimmed).pathExtension) != nil else {
                throw ToolError("No note matches “\(path)”. Use a library path ending in .html or .md, as list_notes or search_notes shows it.")
            }
            return trimmed
        }
        func summary(_ note: Note) -> String {
            "- \(note.title) — \(note.path)" + (note.tags.isEmpty ? "" : " [\(note.tags.joined(separator: ", "))]")
        }

        switch name {
        case "search_notes":
            let query = try string("query")
            let excluded = input["exclude"] as? String
            let notes = library.notes.filter { $0.path != excluded }
            let exact = NoteSearch.search(query, in: notes).prefix(20)
            let results = exact.isEmpty ? NoteSearch.searchAnyWord(query, in: notes).prefix(20) : exact
            let lines = results.map { summary($0) + "\n  " + $0.file.excerpt }.joined(separator: "\n")
            if results.isEmpty { return "No matches. Try one short keyword." }
            return exact.isEmpty ? "No note has every word; these match some of them:\n" + lines : lines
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
            try library.save(source.replacingOccurrences(of: old, with: try string("new_text")), to: path, source: .agent)
            return "Edited \(path)."
        case "create_page":
            let note = try LibraryActions.createPage(title: try string("title"), summary: (input["summary"] as? String) ?? "", folder: input["folder"] as? String, in: library)
            return "Created \(note.path). Add to it with add_section."
        case "add_section":
            let heading = try string("heading")
            let note = try LibraryActions.addSection(heading, text: try string("text"), to: try notePath(), in: library)
            return "Saved the \"\(heading)\" section. The page now has: \(PageBuilder.headings(in: library.content(of: note)).joined(separator: ", "))."
        case "create_subpage":
            let note = try LibraryActions.createSubpage(of: try notePath(), title: try string("title"), text: (input["text"] as? String) ?? "", in: library)
            return "Created \(note.path)."
        case "move_note":
            let note = try LibraryActions.move(try notePath(), to: input["folder"] as? String, in: library)
            return "Moved it to \(note.path)."
        case "rename_note":
            let note = try LibraryActions.rename(try notePath(), to: try string("title"), in: library)
            return "Renamed it to \(note.path)."
        case "pin_note":
            let pinned = (input["pinned"] as? String)?.lowercased() != "false"
            let note = try LibraryActions.setPinned(try notePath(), pinned, in: library)
            return pinned ? "Pinned \(note.path)." : "Unpinned \(note.path)."
        case "create_project":
            let note = try LibraryActions.createProject(try string("name"), summary: (input["summary"] as? String) ?? "",
                                                        status: ((input["status"] as? String) ?? "active").lowercased(), in: library)
            return "Created the project \(note.path). Its notes go in \(Library.subpageFolder(of: note.path))/."
        case "list_projects":
            let projects = library.notes.filter(\.isProject)
            return projects.isEmpty ? "No projects." : projects.map { project in
                "- \(project.title) (\(project.file.projectStatus ?? "active"), \(library.notes(in: .folder(Library.subpageFolder(of: project.path))).filter { $0.path != project.path }.count) notes) — \(project.path)"
            }.joined(separator: "\n")
        case "set_project_status":
            let note = try LibraryActions.setProjectStatus(try notePath(), try string("status"), in: library)
            return "\(note.title) is \(note.file.projectStatus ?? "active")."
        case "tag_note":
            let split = { (key: String) in ((input[key] as? String) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
            let note = try LibraryActions.setTags(try notePath(), adding: split("add"), removing: split("remove"), in: library)
            return note.tags.isEmpty ? "\(note.title) has no tags." : "\(note.title) is tagged \(note.tags.map { "#" + $0 }.joined(separator: " "))."
        case "list_folders":
            let folders = library.folders.sorted()
            return folders.isEmpty ? "No folders." : folders.joined(separator: "\n")
        case "create_folder":
            return "Created the folder \(try LibraryActions.createFolder(try string("path"), in: library))."
        case "rename_folder":
            return "Renamed the folder to \(try LibraryActions.renameFolder(try string("path"), to: try string("name"), in: library))."
        case "write_note":
            let path = try notePath()
            if library.note(at: path) != nil {
                try library.save(try string("content"), to: path, source: .agent)
                return "Wrote \(path)."
            }
            let url = library.url(for: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Library.coordinatedWrite(Data(try string("content").utf8), to: url)
            library.refreshNow()
            return "Wrote \(path)."
        case "list_open_items":
            let filter = ((input["query"] as? String) ?? "").lowercased()
            let items = library.openItems.filter { filter.isEmpty || $0.text.lowercased().contains(filter) }.prefix(200)
            return items.isEmpty ? "No open items." : items.map { "- [ ] \($0.text)" + ($0.due.map { " (due \($0))" } ?? "") + " — \($0.path)" }.joined(separator: "\n")
        case "list_comments":
            let path = ((input["path"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            let resolved = (input["include_resolved"] as? String) == "true"
            let threads = library.allComments
                .filter { path.isEmpty || $0.path == path }
                .filter { resolved || !$0.comment.resolved }
            return threads.isEmpty ? "No comments." : threads.map { $0.comment.transcript(path: $0.path) }.joined(separator: "\n\n")
        case "reply_to_comment":
            guard let id = UUID(uuidString: try string("id")) else { throw ToolError("That isn't a comment id.") }
            try library.reply(to: id, text: try string("text"), author: "Agent", isAgent: true)
            return "Replied."
        case "memory":
            guard AgentMemory.learns else { return "Memory is turned off in Settings." }
            guard let action = AgentMemory.Action(rawValue: try string("action")),
                  let target = AgentMemory.Target(rawValue: try string("target")) else { throw ToolError("Use action add, patch or remove, and target user or library.") }
            return try library.changeMemory(action, target: target, content: input["content"] as? String, oldText: input["old_text"] as? String, source: "Agent")
        case "list_templates":
            if input["short"] != nil { return TemplateCatalog.shared.templates.map { "\($0.id): \($0.title)" }.joined(separator: "\n") }
            return TemplateCatalog.shared.templates.map { "- \($0.id): \($0.title) (\($0.category)) — \($0.description)" }.joined(separator: "\n")
        case "template_fields":
            guard let template = TemplateCatalog.shared.template(try string("id")) else { throw ToolError("No template with that id; call list_templates.") }
            let data = try JSONSerialization.data(withJSONObject: TemplateFiller.jsonSchema(for: template.fields), options: [.sortedKeys])
            return String(decoding: data, as: UTF8.self)
        case "create_from_template":
            guard let template = LibraryActions.template(named: try string("id")) else { throw ToolError("No template with that id; call list_templates.") }
            let raw = input["values"]
            let object: Any? = (raw as? String).flatMap(TemplateFiller.parseJSONObject) ?? raw
            guard let object, object is [String: Any] else { throw ToolError("values must be a JSON object.") }
            let note = try LibraryActions.createFromTemplate(template, values: TemplateValue(json: object), folder: input["folder"] as? String, in: library)
            return "Created \(note.path). Add to it with add_section."
        case "resolve_comment":
            guard let id = UUID(uuidString: try string("id")) else { throw ToolError("That isn't a comment id.") }
            try library.setResolved(id, true)
            return "Resolved."
        default:
            throw ToolError("Unknown tool \(name).")
        }
    }
}
