import SwiftUI

struct VersionHistoryPanel: View {
    @Environment(AppModel.self) private var model
    let note: Note
    @Binding var selection: NoteVersion?
    var close: () -> Void

    var body: some View {
        let _ = model.library.historyRevision
        let versions = model.library.history.versions(for: note.path)
        let current = model.library.content(of: note)
        let currentID = versions.first.flatMap { model.library.history.text(of: $0, path: note.path) == current ? $0.id : nil }
        NavigationStack {
            Group {
                if versions.count < (currentID == nil ? 1 : 2) {
                    ContentUnavailableView("No Earlier Versions", systemImage: "clock",
                                           description: Text("Versions show up here as you, an agent or another app change this note."))
                } else {
                    List {
                        ForEach(days(versions), id: \.day) { group in
                            Section(dayTitle(group.day)) {
                                ForEach(group.versions) { version in
                                    row(version, delta: delta(of: version, in: versions), isCurrent: version.id == currentID)
                                }
                            }
                        }
                    }
                    #if os(macOS)
                    .listStyle(.sidebar)
                    #endif
                }
            }
            .navigationTitle("History")
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", action: close)
                }
            }
        }
    }

    private func row(_ version: NoteVersion, delta: Int?, isCurrent: Bool) -> some View {
        let selected = isCurrent ? selection == nil : selection?.id == version.id
        return Button {
            selection = isCurrent ? nil : version
        } label: {
            HStack(spacing: 10) {
                Image(systemName: version.source.symbol)
                    .frame(width: 26, height: 26)
                    .background(selected ? Color.accentColor : Color.secondary.opacity(0.15), in: .circle)
                    .foregroundStyle(selected ? .white : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(version.date, format: .dateTime.hour().minute())
                            .font(.headline)
                        if isCurrent {
                            Text("Current")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.tint.opacity(0.18), in: .capsule)
                                .foregroundStyle(.tint)
                        }
                    }
                    Text(version.source.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let delta, delta != 0 {
                    Text(delta > 0 ? "+\(Self.size(delta))" : "−\(Self.size(-delta))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(delta > 0 ? .green : .red)
                }
            }
            .padding(.vertical, 3)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(selected ? Color.accentColor.opacity(0.12) : nil)
    }

    private func days(_ versions: [NoteVersion]) -> [(day: Date, versions: [NoteVersion])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: versions) { calendar.startOfDay(for: $0.date) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0]!.sorted { $0.date > $1.date }) }
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month().day())
    }

    private func delta(of version: NoteVersion, in versions: [NoteVersion]) -> Int? {
        guard let index = versions.firstIndex(of: version), index + 1 < versions.count else { return nil }
        return version.size - versions[index + 1].size
    }

    private static func size(_ bytes: Int) -> String {
        bytes < 1000 ? "\(bytes)" : String(format: "%.1fk", Double(bytes) / 1000)
    }
}
