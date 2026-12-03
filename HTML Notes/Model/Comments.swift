import Foundation

/// A comment thread pinned to text or an image in a note.
struct NoteComment: Codable, Hashable, Identifiable, Sendable {
    enum Target: String, Codable, Sendable { case text, image }

    struct Message: Codable, Hashable, Identifiable, Sendable {
        var id = UUID()
        var author: String
        var isAgent = false
        var text: String
        var date = Date.now
    }

    var id = UUID()
    var target: Target = .text
    /// The selected text, or an image's alt text or file name.
    var quote: String
    var prefix = ""
    var suffix = ""
    /// For images: the `src` as written in the page.
    var source: String?
    var messages: [Message] = []
    var resolved = false
    var created = Date.now

    var updated: Date { messages.last?.date ?? created }
}

/// What the page reports when the user selects text or clicks an image.
struct CommentAnchor: Equatable, Sendable {
    var target: NoteComment.Target
    var quote: String
    var prefix: String
    var suffix: String
    var source: String?
    /// In the web view's coordinates.
    var rect: CGRect
}

extension NoteComment {
    /// Unions two copies of a thread: every message from either side, local edits winning for the rest.
    static func merge(_ local: NoteComment, _ remote: NoteComment) -> NoteComment {
        var merged = local
        let known = Set(local.messages.map(\.id))
        merged.messages += remote.messages.filter { !known.contains($0.id) }
        merged.messages.sort { $0.date < $1.date }
        merged.resolved = local.resolved || remote.resolved
        return merged
    }

    static func merge(_ local: [NoteComment], _ remote: [NoteComment]) -> [NoteComment] {
        var byID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for comment in local {
            byID[comment.id] = byID[comment.id].map { merge(comment, $0) } ?? comment
        }
        return byID.values.sorted { $0.created < $1.created }
    }

    /// Plain-text form for agents.
    func transcript(path: String) -> String {
        var lines = ["Comment \(id.uuidString) on \(path)\(resolved ? " (resolved)" : ""), on \(target == .image ? "image" : "text"): \"\(quote)\""]
        lines += messages.map { "  \($0.author)\($0.isAgent ? " (agent)" : ""): \($0.text)" }
        return lines.joined(separator: "\n")
    }
}

@MainActor
extension Library {
    func comments(for path: String) -> [NoteComment] {
        metadata.comments[path] ?? []
    }

    var allComments: [(path: String, comment: NoteComment)] {
        metadata.comments.flatMap { path, comments in comments.map { (path, $0) } }
            .sorted { $0.comment.updated > $1.comment.updated }
    }

    var openCommentCount: Int {
        metadata.comments.values.reduce(0) { $0 + $1.filter { !$0.resolved }.count }
    }

    @discardableResult
    func addComment(on path: String, anchor: CommentAnchor, text: String, author: String = "You") -> NoteComment {
        var comment = NoteComment(target: anchor.target, quote: anchor.quote, prefix: anchor.prefix, suffix: anchor.suffix, source: anchor.source)
        comment.messages = [.init(author: author, text: text)]
        changeComments { $0[path, default: []].append(comment) }
        return comment
    }

    func reply(to id: UUID, text: String, author: String = "You", isAgent: Bool = false) throws {
        try updateComment(id) { $0.messages.append(.init(author: author, isAgent: isAgent, text: text)); $0.resolved = false }
    }

    func setResolved(_ id: UUID, _ resolved: Bool) throws {
        try updateComment(id) { $0.resolved = resolved }
    }

    func deleteComment(_ id: UUID) {
        changeComments { comments in
            for key in comments.keys {
                comments[key]?.removeAll { $0.id == id }
                if comments[key]?.isEmpty == true { comments[key] = nil }
            }
        }
    }

    func comment(_ id: UUID) -> (path: String, comment: NoteComment)? {
        for (path, comments) in metadata.comments {
            if let comment = comments.first(where: { $0.id == id }) { return (path, comment) }
        }
        return nil
    }

    private func updateComment(_ id: UUID, _ change: (inout NoteComment) -> Void) throws {
        guard let (path, _) = comment(id), let index = metadata.comments[path]?.firstIndex(where: { $0.id == id }) else {
            throw NoteTools.ToolError("No comment with that id.")
        }
        changeComments { change(&$0[path]![index]) }
    }
}
