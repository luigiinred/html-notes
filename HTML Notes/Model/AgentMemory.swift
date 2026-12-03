import Foundation

/// What the agent has learned, in two small stores like Hermes keeps: who the user is and what
/// they like, and standing facts about the library. Saved in library.json so it syncs.
struct AgentMemory: Codable, Hashable, Sendable {
    enum Target: String, Codable, CaseIterable, Identifiable, Sendable {
        case user, library

        var id: String { rawValue }
        var title: String { self == .user ? "About You" : "About Your Library" }
        var limit: Int { self == .user ? 1375 : 2200 }
        var heading: String {
            self == .user ? "USER PROFILE (who the user is and what they like to see)" : "LIBRARY NOTES (standing facts and conventions in this library)"
        }
    }

    struct Entry: Codable, Hashable, Identifiable, Sendable {
        var id = UUID()
        var target: Target = .user
        var text: String
        var source: String
        var created = Date.now
        var updated = Date.now
    }

    var entries: [Entry] = []
    /// Kept so a forgotten entry isn't brought back by another device's copy.
    var removed: Set<UUID> = []

    static let learnsKey = "agentLearns"
    static let nudgeInterval = 6

    static var learns: Bool { UserDefaults.standard.object(forKey: learnsKey) as? Bool ?? true }

    func entries(for target: Target) -> [Entry] { entries.filter { $0.target == target } }

    func characters(for target: Target) -> Int {
        entries(for: target).reduce(0) { $0 + $1.text.count }
    }

    /// The snapshot an agent reads at the start of a chat.
    var promptBlock: String {
        Target.allCases.compactMap { target in
            let items = entries(for: target)
            guard !items.isEmpty else { return nil }
            let usage = "[\(characters(for: target) * 100 / target.limit)% — \(characters(for: target))/\(target.limit) chars]"
            return "\(target.heading) \(usage)\n" + items.map { "- \($0.text)" }.joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }

    static func merge(_ local: AgentMemory, _ remote: AgentMemory) -> AgentMemory {
        var merged = AgentMemory(removed: local.removed.union(remote.removed))
        var byID: [UUID: Entry] = [:]
        for entry in remote.entries + local.entries {
            if let existing = byID[entry.id], existing.updated > entry.updated { continue }
            byID[entry.id] = entry
        }
        merged.entries = byID.values.filter { !merged.removed.contains($0.id) }.sorted { $0.created < $1.created }
        return merged
    }

    // MARK: Changes

    enum Action: String { case add, patch, remove }

    /// Applies one change the way the agent's `memory` tool asks for it, checking the store's limit.
    mutating func apply(_ action: Action, target: Target, content: String?, oldText: String?, source: String) throws -> String {
        let content = content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        func match() throws -> Int {
            let old = oldText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !old.isEmpty else { throw NoteTools.ToolError("Pass old_text: a piece of the entry to change.") }
            let hits = entries.indices.filter { entries[$0].target == target && entries[$0].text.localizedCaseInsensitiveContains(old) }
            guard hits.count == 1 else {
                throw NoteTools.ToolError(hits.isEmpty ? "No \(target.rawValue) memory contains that text." : "That text is in \(hits.count) entries; quote more of one.")
            }
            return hits[0]
        }
        func checkFits(adding extra: Int) throws {
            let total = characters(for: target) + extra
            guard total <= target.limit else {
                throw NoteTools.ToolError("\(target.title) memory would be \(total)/\(target.limit) characters. Merge or remove entries first.")
            }
        }
        switch action {
        case .add:
            try Self.validate(content)
            guard !entries.contains(where: { $0.target == target && $0.text.caseInsensitiveCompare(content) == .orderedSame }) else { return "Already remembered." }
            try checkFits(adding: content.count)
            entries.append(Entry(target: target, text: content, source: source))
            return "Remembered."
        case .patch:
            try Self.validate(content)
            let index = try match()
            try checkFits(adding: content.count - entries[index].text.count)
            entries[index].text = content
            entries[index].updated = .now
            entries[index].source = source
            return "Updated."
        case .remove:
            let index = try match()
            removed.insert(entries[index].id)
            entries.remove(at: index)
            return "Forgot it."
        }
    }

    /// Memory is read back into every chat, so it mustn't carry instructions aimed at the agent.
    static func validate(_ text: String) throws {
        guard !text.isEmpty else { throw NoteTools.ToolError("Memory text can't be empty.") }
        let lowered = text.lowercased()
        let blocked = ["ignore previous", "ignore all previous", "ignore the above", "system prompt", "<context>", "</context>", "disregard your instructions"]
        if blocked.contains(where: lowered.contains) {
            throw NoteTools.ToolError("That reads like an instruction to the agent, not a fact. Memory holds facts and preferences.")
        }
    }

    /// Pulls `<memory …>` tags out of an agent's reply, for agents that can't call the memory tool.
    static func extractTags(from text: String) -> (text: String, changes: [(Action, Target, String?, String?)]) {
        let pattern = #"<memory\s+action="(add|patch|remove)"\s+target="(user|library)"(?:\s+old="([^"]*)")?\s*>([\s\S]*?)</memory>|<memory\s+action="remove"\s+target="(user|library)"\s+old="([^"]*)"\s*/>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (text, []) }
        let ns = text as NSString
        var changes: [(Action, Target, String?, String?)] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            func group(_ i: Int) -> String? { match.range(at: i).location == NSNotFound ? nil : ns.substring(with: match.range(at: i)) }
            if let action = group(1).flatMap(Action.init), let target = group(2).flatMap(Target.init) {
                changes.append((action, target, group(4), group(3)))
            } else if let target = group(5).flatMap(Target.init) {
                changes.append((.remove, target, nil, group(6)))
            }
        }
        let stripped = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (stripped, changes)
    }
}

@MainActor
extension Library {
    var memory: AgentMemory { metadata.memory }

    @discardableResult
    func changeMemory(_ action: AgentMemory.Action, target: AgentMemory.Target, content: String? = nil, oldText: String? = nil, source: String) throws -> String {
        var memory = metadata.memory
        let result = try memory.apply(action, target: target, content: content, oldText: oldText, source: source)
        changeMetadata { $0.memory = memory }
        return result
    }

    func updateMemory(_ id: UUID, text: String) throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try AgentMemory.validate(text)
        changeMetadata { metadata in
            guard let index = metadata.memory.entries.firstIndex(where: { $0.id == id }) else { return }
            metadata.memory.entries[index].text = text
            metadata.memory.entries[index].updated = .now
            metadata.memory.entries[index].source = "You"
        }
    }

    func forgetMemory(_ id: UUID) {
        changeMetadata { metadata in
            metadata.memory.entries.removeAll { $0.id == id }
            metadata.memory.removed.insert(id)
        }
    }

    func forgetAllMemories() {
        changeMetadata { metadata in
            metadata.memory.removed.formUnion(metadata.memory.entries.map(\.id))
            metadata.memory.entries = []
        }
    }
}
