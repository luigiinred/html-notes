#if os(macOS)
import SwiftUI

struct AppleNotesImportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var notes: [AppleNoteSummary] = []
    @State private var selection = Set<String>()
    @State private var filter = ""
    @State private var loading = true
    @State private var importing = false
    @State private var error: String?

    private var filtered: [AppleNoteSummary] {
        guard !filter.isEmpty else { return notes }
        return notes.filter { $0.name.localizedCaseInsensitiveContains(filter) || $0.folder.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("Reading Apple Notes…")
                } else if let error {
                    ContentUnavailableView {
                        Label("Can't Read Apple Notes", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try Again") { Task { await load() } }
                    }
                } else {
                    List(filtered, selection: $selection) { note in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.name).font(.headline).lineLimit(1)
                            HStack {
                                Label(note.folder, systemImage: "folder")
                                if let date = note.modified { Text(NoteDate.short(date)) }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .tag(note.id)
                    }
                    .searchable(text: $filter, prompt: "Filter")
                }
            }
            .navigationTitle("Import from Apple Notes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem {
                    Button("Select All") { selection = Set(filtered.map(\.id)) }
                        .disabled(filtered.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(importing ? "Importing…" : "Import \(selection.count)") { Task { await runImport() } }
                        .buttonStyle(.glassProminent)
                        .disabled(selection.isEmpty || importing)
                }
            }
        }
        .frame(minWidth: 560, minHeight: 520)
        .task { await load() }
    }

    private func load() async {
        loading = true
        error = nil
        await Task.yield()
        do {
            notes = try AppleNotesBridge.listNotes().sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func runImport() async {
        importing = true
        await Task.yield()
        let chosen = notes.filter { selection.contains($0.id) }
        do {
            try model.library.importAppleNotes(chosen)
            model.sidebarSelection = .folder("Apple Notes")
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
        importing = false
    }
}
#endif
