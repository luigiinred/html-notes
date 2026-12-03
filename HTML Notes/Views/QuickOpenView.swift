import SwiftUI

/// A ⌘K palette over the whole library, in the spirit of Notion's search.
struct QuickOpenView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private var results: [Note] {
        let notes = model.library.notes
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            return Array(notes.sorted { $0.modified > $1.modified }.prefix(8))
        }
        return Array(NoteSearch.search(query, in: notes).prefix(14))
    }

    var body: some View {
        let results = results
        ZStack(alignment: .top) {
            Color.black.opacity(0.2)
                .ignoresSafeArea()
                .onTapGesture(perform: close)

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search notes, #tags, in:folder, type:html", text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($focused)
                        .onSubmit { open(results) }
                        .onKeyPress(.downArrow) {
                            highlighted = min(highlighted + 1, max(results.count - 1, 0))
                            return .handled
                        }
                        .onKeyPress(.upArrow) {
                            highlighted = max(highlighted - 1, 0)
                            return .handled
                        }
                        .onKeyPress(.escape) {
                            close()
                            return .handled
                        }
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    Button("Close", systemImage: "xmark.circle.fill", action: close)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)

                Divider()

                if results.isEmpty {
                    Text("No matches")
                        .foregroundStyle(.secondary)
                        .padding(24)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            Text(query.isEmpty ? "Recent" : "Best Matches")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.top, 6)
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, note in
                                Button { select(note) } label: {
                                    resultRow(note, isHighlighted: index == highlighted)
                                }
                                .buttonStyle(.plain)
                                .onHover { if $0 { highlighted = index } }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 400)
                }
            }
            .frame(maxWidth: 600)
            .glassPanel(cornerRadius: 26)
            .shadow(color: .black.opacity(0.18), radius: 30, y: 12)
            .padding(.horizontal, 20)
            .padding(.top, 70)
        }
        .onAppear { focused = true }
        .onChange(of: query) { highlighted = 0 }
    }

    private func resultRow(_ note: Note, isHighlighted: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: note.kind.symbol)
                .foregroundStyle(.tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(note.title).font(.body.weight(.medium)).lineLimit(1)
                Text([note.folder.isEmpty ? "Library" : note.folder, note.tags.prefix(3).map { "#\($0)" }.joined(separator: " ")]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(NoteDate.short(note.modified))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .background {
            if isHighlighted {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.tint.opacity(0.16))
            }
        }
    }

    private func open(_ results: [Note]) {
        guard results.indices.contains(highlighted) else { return }
        select(results[highlighted])
    }

    private func select(_ note: Note) {
        model.selectedNotePath = note.path
        close()
    }

    private func close() {
        model.showQuickOpen = false
    }
}
