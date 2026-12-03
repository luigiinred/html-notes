import Foundation
import Testing
@testable import HTML_Notes

@MainActor
struct AgentTests {
    @Test func contextNamesTheOpenNote() {
        #expect(AgentChat.contextBlock(for: nil).contains("No note is open"))
    }

    @Test func noteToolsSearchReadAndEdit() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "agent-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root.appending(path: "Work"), withIntermediateDirectories: true)
        try Data("# Plan\nShip the board #work".utf8).write(to: root.appending(path: "Work/Plan.md"))
        let library = Library(root: root)
        library.refreshNow()

        #expect(try NoteTools.run("search_notes", input: ["query": "ship"], library: library).contains("Work/Plan.md"))
        #expect(try NoteTools.run("read_note", input: ["path": "Work/Plan.md"], library: library).hasPrefix("# Plan"))
        _ = try NoteTools.run("edit_note", input: ["path": "Work/Plan.md", "old_text": "Ship", "new_text": "Launch"], library: library)
        #expect(try String(contentsOf: root.appending(path: "Work/Plan.md"), encoding: .utf8).contains("Launch the board"))
        #expect(throws: NoteTools.ToolError.self) {
            try NoteTools.run("read_note", input: ["path": "../secret.md"], library: library)
        }
        _ = try NoteTools.run("write_note", input: ["path": "New/Report.html", "content": "<title>Report</title>"], library: library)
        #expect(library.note(at: "New/Report.html")?.title == "Report")
    }

    @Test func toolDefinitionsMatchEachAPI() {
        #expect(NoteTools.claudeDefinitions.allSatisfy { $0["input_schema"] != nil })
        #expect(NoteTools.openAIDefinitions.allSatisfy { $0["type"] as? String == "function" })
    }

    #if os(macOS)
    private func parse(_ line: String, _ engine: AgentChat.Engine) -> [CLITools.Event] {
        CLITools.events(from: try! JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any], engine: engine)
    }

    @Test func claudeCodeStream() {
        #expect(parse(#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/Plan.md"}},{"type":"text","text":"Done."}]}}"#, .claudeCode)
                == [.tool("Read Plan.md"), .text("Done.")])
        #expect(parse(#"{"type":"result","is_error":false,"result":"Done."}"#, .claudeCode) == [.done])
    }

    @Test func hermesStream() {
        #expect(parse(#"{"type":"text","text":"Hi"}"#, .hermes) == [.delta("Hi")])
        #expect(parse(#"{"type":"tool_use","name":"search_files","input":{"pattern":"soil"}}"#, .hermes) == [.tool("Searched soil")])
        #expect(parse(#"{"type":"result","session_id":"local-1","exit_code":0}"#, .hermes) == [.session("local-1"), .done])
    }

    @Test func codexStream() {
        #expect(parse(#"{"type":"thread.started","thread_id":"t1"}"#, .codex) == [.session("t1")])
        #expect(parse(#"{"type":"item.completed","item":{"type":"agent_message","text":"Hi"}}"#, .codex) == [.text("Hi")])
        #expect(parse(#"{"type":"item.completed","item":{"type":"file_change","changes":[{"path":"/x/a.md","kind":"update"}]}}"#, .codex) == [.tool("Edited a.md"), .touched("/x/a.md")])
    }

    @Test func resumeArguments() {
        let root = URL(filePath: "/lib")
        let claude = CLITools.arguments(for: .claudeCode, prompt: "p", session: "s", resuming: true, model: "", root: root)
        #expect(claude.suffix(2) == ["--resume", "s"])
        #expect(claude.contains("Bash"))
        let hermes = CLITools.arguments(for: .hermes, prompt: "p", session: "s", resuming: true, model: "", root: root)
        #expect(hermes.suffix(2) == ["--resume", "s"])
        let codex = CLITools.arguments(for: .codex, prompt: "p", session: "s", resuming: true, model: "", root: root)
        #expect(codex.suffix(3) == ["resume", "s", "p"])
    }
    #endif
}
