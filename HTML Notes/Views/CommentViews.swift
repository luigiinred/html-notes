import SwiftUI

/// What the comment popover shows, and where on the page it points.
struct CommentPopover: Identifiable, Equatable {
    enum Kind: Equatable {
        case new(CommentAnchor)
        case thread(UUID)
    }

    var kind: Kind
    var rect: CGRect

    var id: String {
        switch kind {
        case .new: "new"
        case .thread(let id): id.uuidString
        }
    }
}

/// A new comment, or an existing thread, in a popover on Mac and iPad and a bottom sheet on iPhone.
struct CommentPopoverView: View {
    @Environment(AppModel.self) private var model
    let note: Note
    @Binding var popover: CommentPopover?

    var body: some View {
        Group {
            switch popover?.kind {
            case .new(let anchor):
                NewCommentView(note: note, anchor: anchor) { id in
                    popover?.kind = .thread(id)
                }
            case .thread(let id):
                CommentThreadView(note: note, id: id) { popover = nil }
            case nil:
                EmptyView()
            }
        }
        #if os(macOS)
        .frame(width: 360)
        #endif
        .presentationCompactAdaptation(.sheet)
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationDragIndicator(.visible)
    }
}

struct CommentQuote: View {
    let target: NoteComment.Target
    let quote: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(.orange)
                .frame(width: 3)
            Label {
                Text(quote)
                    .lineLimit(3)
                    .italic(target == .text)
            } icon: {
                if target == .image { Image(systemName: "photo") }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct NewCommentView: View {
    @Environment(AppModel.self) private var model
    let note: Note
    let anchor: CommentAnchor
    var onCreate: (UUID) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Comment").font(.headline)
            CommentQuote(target: anchor.target, quote: anchor.quote)
            TextField("Add a comment…", text: $draft, axis: .vertical)
                .lineLimit(2...8)
                .textFieldStyle(.plain)
                .focused($focused)
                .padding(10)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
                .onSubmit { create(askAgent: false) }
            HStack {
                Button("Ask Agent", systemImage: "sparkles") { create(askAgent: true) }
                    .disabled(empty || model.agent.isRunning)
                    .help("Post this comment and have the agent reply")
                Spacer()
                Button("Comment") { create(askAgent: false) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(empty)
            }
        }
        .padding(16)
        .onAppear { focused = true }
    }

    private var empty: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func create(askAgent: Bool) {
        guard !empty else { return }
        let comment = model.library.addComment(on: note.path, anchor: anchor, text: draft.trimmingCharacters(in: .whitespacesAndNewlines))
        if askAgent { model.agent.reply(to: comment.id, about: note, library: model.library) }
        onCreate(comment.id)
    }
}

struct CommentThreadView: View {
    @Environment(AppModel.self) private var model
    let note: Note
    let id: UUID
    var onClose: () -> Void
    @State private var draft = ""

    var body: some View {
        if let comment = model.library.comment(id)?.comment {
            thread(comment)
        } else {
            ContentUnavailableView("Comment Deleted", systemImage: "text.bubble")
                .padding()
        }
    }

    private func thread(_ comment: NoteComment) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                CommentQuote(target: comment.target, quote: comment.quote)
                Spacer(minLength: 8)
                Button(comment.resolved ? "Reopen" : "Resolve", systemImage: comment.resolved ? "arrow.uturn.backward.circle" : "checkmark.circle") {
                    model.perform { try model.library.setResolved(id, !comment.resolved) }
                    if !comment.resolved { onClose() }
                }
                .labelStyle(.iconOnly)
                .help(comment.resolved ? "Reopen" : "Resolve")
                Menu("More", systemImage: "ellipsis") {
                    Button("Delete Thread", systemImage: "trash", role: .destructive) {
                        onClose()
                        model.library.deleteComment(id)
                    }
                }
                .labelStyle(.iconOnly)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .buttonStyle(.borderless)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(comment.messages) { CommentMessageRow(message: $0) }
                    if model.agent.replyingTo == id {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("\(model.agent.engine.title) is replying…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)
            .defaultScrollAnchor(.bottom)

            TextField("Reply…", text: $draft, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.plain)
                .padding(10)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
                .onSubmit(reply)
            HStack {
                Button("Ask Agent", systemImage: "sparkles") {
                    reply()
                    model.agent.reply(to: id, about: note, library: model.library)
                }
                .disabled(model.agent.isRunning)
                .help("Have the agent reply, and make any change the thread asks for")
                Spacer()
                Button("Reply", action: reply)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(empty)
            }
        }
        .padding(16)
    }

    private var empty: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func reply() {
        guard !empty else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        model.perform { try model.library.reply(to: id, text: text) }
        draft = ""
    }
}

struct CommentMessageRow: View {
    let message: NoteComment.Message

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if message.isAgent {
                    Image(systemName: "sparkles").foregroundStyle(.purple)
                }
                Text(message.author).font(.subheadline.weight(.semibold))
                Text(message.date, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Text((try? AttributedString(markdown: message.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(message.text))
                .font(.callout)
                .textSelection(.enabled)
        }
    }
}

/// Every thread on a note, opened from the toolbar.
struct CommentListView: View {
    @Environment(AppModel.self) private var model
    let note: Note
    var onFocus: (UUID) -> Void
    @State private var showResolved = false
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            let comments = model.library.comments(for: note.path).filter { showResolved || !$0.resolved }
            List {
                if comments.isEmpty {
                    Text(showResolved ? "No comments on this note." : "No open comments. Select text or click an image in the preview to comment.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(comments.reversed()) { comment in
                    Button {
                        onFocus(comment.id)
                        path = [comment.id]
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            CommentQuote(target: comment.target, quote: comment.quote)
                            if let last = comment.messages.last {
                                Text("\(last.author): \(last.text)")
                                    .font(.callout)
                                    .lineLimit(2)
                            }
                            Text("\(comment.messages.count) \(comment.messages.count == 1 ? "message" : "messages")\(comment.resolved ? " · Resolved" : "")")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Comments")
            .navigationDestination(for: UUID.self) { id in
                CommentThreadView(note: note, id: id) { path = [] }
            }
            .toolbar {
                Toggle("Show Resolved", isOn: $showResolved)
                    #if os(macOS)
                    .toggleStyle(.checkbox)
                    #endif
            }
        }
        #if os(macOS)
        .frame(width: 380, height: 460)
        #endif
        .presentationCompactAdaptation(.sheet)
        .presentationDetents([.medium, .large])
    }
}
