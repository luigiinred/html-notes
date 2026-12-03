import SwiftUI

/// Every unchecked checklist and task item across the library's HTML notes.
struct OpenItemsView: View {
    @Environment(AppModel.self) private var model
    @State private var justDone: [NoteItem] = []
    @State private var query = ""

    var body: some View {
        @Bindable var model = model
        let groups = groups
        List(selection: $model.selectedNotePath) {
            ForEach(groups, id: \.note.path) { group in
                Section {
                    ForEach(group.items) { item in row(item) }
                } header: {
                    Text(group.note.title)
                }
            }
        }
        .overlay {
            if groups.isEmpty {
                ContentUnavailableView(query.isEmpty ? "Nothing Open" : "No Matches", systemImage: "checklist.checked",
                                       description: Text(query.isEmpty ? "Unchecked checklist and task items from every note show up here." : "No open items match “\(query)”."))
            }
        }
        .searchable(text: $query, prompt: "Filter items")
        .navigationTitle("Open Items")
        .onChange(of: model.sidebarSelection) { justDone = [] }
    }

    private var groups: [(note: Note, items: [NoteItem])] {
        let filter = query.trimmingCharacters(in: .whitespaces).lowercased()
        let items = (model.library.openItems + justDone).filter { filter.isEmpty || $0.text.lowercased().contains(filter) }
        let byPath = Dictionary(grouping: items, by: \.path)
        return byPath.compactMap { path, items in
            model.library.note(at: path).map { note in
                (note, items.sorted { ($0.widget, $0.position) < ($1.widget, $1.position) })
            }
        }
        .sorted { $0.note.modified > $1.note.modified }
    }

    private func row(_ item: NoteItem) -> some View {
        let done = justDone.contains { $0.id == item.id }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button {
                toggle(item, done: !done)
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(done ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(done ? "Mark not done" : "Mark done")
            VStack(alignment: .leading, spacing: 2) {
                Text(item.text)
                    .strikethrough(done)
                    .foregroundStyle(done ? .secondary : .primary)
                if let due = item.due, !due.isEmpty {
                    Label(due, systemImage: "calendar")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .tag(item.path)
    }

    private func toggle(_ item: NoteItem, done: Bool) {
        model.perform {
            if done {
                try model.library.setDone(item, true)
                justDone.append(NoteItem(path: item.path, widget: item.widget, kind: item.kind, position: item.position, text: item.text, done: true, due: item.due))
            } else {
                try model.library.setDone(item, false)
                justDone.removeAll { $0.id == item.id }
            }
        }
    }
}
