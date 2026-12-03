import AppIntents
import SwiftUI
import WidgetKit

@main
struct HTMLNotesWidgets: WidgetBundle {
    var body: some Widget {
        RecentNotesWidget()
        NotePreviewWidget()
        #if os(iOS)
        AgentActivityWidget()
        #endif
    }
}

struct NotesEntry: TimelineEntry {
    var date: Date
    var notes: [WidgetNote]
}

// MARK: Recent notes

struct RecentNotesProvider: TimelineProvider {
    func placeholder(in context: Context) -> NotesEntry { NotesEntry(date: .now, notes: WidgetSamples.notes) }

    func getSnapshot(in context: Context, completion: @escaping (NotesEntry) -> Void) {
        let notes = WidgetShared.loadRecent()
        completion(NotesEntry(date: .now, notes: notes.isEmpty && context.isPreview ? WidgetSamples.notes : notes))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NotesEntry>) -> Void) {
        // The app reloads timelines when notes change; the hourly refresh keeps "edited" times fresh.
        completion(Timeline(entries: [NotesEntry(date: .now, notes: WidgetShared.loadRecent())], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct RecentNotesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.recentKind, provider: RecentNotesProvider()) { entry in
            RecentNotesView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Recent Notes")
        .description("The notes you edited last.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct RecentNotesView: View {
    @Environment(\.widgetFamily) private var family
    var entry: NotesEntry

    private var rows: Int {
        switch family {
        case .systemSmall: 3
        case .systemLarge: 7
        default: 3
        }
    }

    var body: some View {
        if entry.notes.isEmpty {
            ContentUnavailableView("No Notes Yet", systemImage: "doc.richtext", description: Text("Open HTML Notes to fill this in."))
        } else {
            VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 8) {
                Label("Recent", systemImage: "clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
                ForEach(entry.notes.prefix(rows)) { note in
                    Link(destination: note.openURL) { row(note) }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ note: WidgetNote) -> some View {
        HStack(spacing: 8) {
            if family != .systemSmall {
                Image(systemName: note.isHTML ? "doc.richtext" : "doc.plaintext")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(note.title)
                    .font(family == .systemSmall ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(1)
                if family != .systemSmall {
                    Text(note.excerpt.isEmpty ? (note.folder.isEmpty ? "Library" : note.folder) : note.excerpt)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if family != .systemSmall {
                Text(note.modified, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 70, alignment: .trailing)
            }
        }
    }
}

// MARK: Note preview

struct NoteChoice: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Note")
    static let defaultQuery = NoteChoiceQuery()

    var id: String
    var title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct NoteChoiceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [NoteChoice] {
        WidgetShared.loadRecent().filter { identifiers.contains($0.path) }.map { NoteChoice(id: $0.path, title: $0.title) }
    }

    func suggestedEntities() async throws -> [NoteChoice] {
        WidgetShared.loadRecent().map { NoteChoice(id: $0.path, title: $0.title) }
    }
}

struct ChooseNoteIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Note"
    static let description = IntentDescription("Pick a recent note, or leave it empty to show the latest one.")

    @Parameter(title: "Note")
    var note: NoteChoice?
}

struct NoteEntry: TimelineEntry {
    var date: Date
    var note: WidgetNote?
}

struct NotePreviewProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> NoteEntry { NoteEntry(date: .now, note: WidgetSamples.notes.first) }

    func snapshot(for configuration: ChooseNoteIntent, in context: Context) async -> NoteEntry {
        entry(for: configuration) ?? NoteEntry(date: .now, note: WidgetSamples.notes.first)
    }

    func timeline(for configuration: ChooseNoteIntent, in context: Context) async -> Timeline<NoteEntry> {
        Timeline(entries: [entry(for: configuration) ?? NoteEntry(date: .now, note: nil)], policy: .never)
    }

    private func entry(for configuration: ChooseNoteIntent) -> NoteEntry? {
        let notes = WidgetShared.loadRecent()
        let note = configuration.note.flatMap { choice in notes.first { $0.path == choice.id } } ?? notes.first
        return note.map { NoteEntry(date: .now, note: $0) }
    }
}

struct NotePreviewWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetShared.noteKind, intent: ChooseNoteIntent.self, provider: NotePreviewProvider()) { entry in
            NotePreviewView(note: entry.note)
                .containerBackground(.white, for: .widget)
        }
        .configurationDisplayName("Note Preview")
        .description("A picture of a note as it looks in the app.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct NotePreviewView: View {
    var note: WidgetNote?

    var body: some View {
        if let note {
            ZStack(alignment: .bottomLeading) {
                if let name = note.snapshot, let image = WidgetImage.load(name) {
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .clipped()
                } else {
                    Text(note.excerpt)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                Text(note.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: .capsule)
                    .padding(8)
            }
            .widgetURL(note.openURL)
        } else {
            ContentUnavailableView("No Notes Yet", systemImage: "doc.richtext", description: Text("Open HTML Notes to fill this in."))
        }
    }
}

enum WidgetImage {
    static func load(_ name: String) -> Image? {
        let url = WidgetShared.snapshotURL(name)
        #if os(macOS)
        return NSImage(contentsOf: url).map { Image(nsImage: $0) }
        #else
        return UIImage(contentsOfFile: url.path).map { Image(uiImage: $0) }
        #endif
    }
}

enum WidgetSamples {
    static let notes = [
        WidgetNote(path: "Garden Plan.html", title: "Garden Plan", isHTML: true, folder: "Home", modified: .now.addingTimeInterval(-600), excerpt: "Tomatoes, basil and a new raised bed"),
        WidgetNote(path: "Weekly Review.md", title: "Weekly Review", isHTML: false, folder: "", modified: .now.addingTimeInterval(-7200), excerpt: "Three wins and one thing to change"),
        WidgetNote(path: "Road Trip.html", title: "Road Trip", isHTML: true, folder: "Travel", modified: .now.addingTimeInterval(-86_400), excerpt: "Five days along the coast"),
    ]
}
