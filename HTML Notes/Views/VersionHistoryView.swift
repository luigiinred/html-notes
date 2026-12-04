import SwiftUI

/// One point on the history timeline: a saved version, or the note as it is now when that isn't saved yet.
struct HistoryStop: Identifiable, Hashable {
    let version: NoteVersion?
    let date: Date
    let source: NoteVersion.Source
    /// The version this one is compared against; nil for the first.
    var previous: NoteVersion?

    var id: String { version?.id.uuidString ?? "current" }

    /// Oldest first, with bursts from one source folded into their last version.
    static func timeline(_ versions: [NoteVersion], currentMatchesLatest: Bool, now: Date = .now) -> [HistoryStop] {
        var stops: [HistoryStop] = []
        var batchStart: Date?
        for version in versions.sorted(by: { $0.date < $1.date }) {
            if let last = stops.last, last.source == version.source, VersionHistory.batched.contains(version.source),
               version.date.timeIntervalSince(last.date) < VersionHistory.mergeWindow,
               version.date.timeIntervalSince(batchStart ?? last.date) < VersionHistory.batchLimit {
                stops[stops.count - 1] = HistoryStop(version: version, date: version.date, source: version.source, previous: last.previous)
            } else {
                stops.append(HistoryStop(version: version, date: version.date, source: version.source, previous: stops.last?.version))
                batchStart = version.date
            }
        }
        if !currentMatchesLatest { stops.append(HistoryStop(version: nil, date: now, source: .you, previous: stops.last?.version)) }
        return stops
    }
}

extension NoteVersion.Source {
    var color: Color {
        switch self {
        case .original: .gray
        case .you: .blue
        case .agent: .purple
        case .outside: .orange
        case .restore: .teal
        }
    }
}

/// A bottom bar for scrubbing through a note's versions, oldest on the left.
struct VersionScrubber: View {
    @Environment(AppModel.self) private var model
    let note: Note
    @Binding var stop: HistoryStop?
    @Binding var highlight: Bool
    var summary: VersionDiff.Summary?
    var restore: (NoteVersion) -> Void
    var close: () -> Void

    @State private var stops: [HistoryStop] = []
    @State private var index = 0

    var body: some View {
        VStack(spacing: 12) {
            header
            if stops.count > 1 { track } else {
                Text("Versions show up here as you, an agent or another app change this note.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(HN.Space.l)
        .glassEffect(.regular, in: .rect(cornerRadius: HN.Radius.concentric(inset: HN.Space.l)))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .onAppear(perform: reload)
        .onChange(of: model.library.historyRevision) { reload() }
        .onChange(of: index) { select(index) }
        .sensoryFeedback(.selection, trigger: index)
    }

    private var current: HistoryStop? { stops.indices.contains(index) ? stops[index] : nil }
    private var isLatest: Bool { index == stops.count - 1 }

    private var header: some View {
        HStack(spacing: 10) {
            if let current {
                Image(systemName: current.source.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(current.source.color.gradient, in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(isLatest ? "Now" : current.source.title)
                        .font(.subheadline.weight(.semibold))
                    Group {
                        if isLatest { Text("Current version") } else { Text(current.date, format: .relative(presentation: .named)) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let summary, !summary.isEmpty {
                HStack(spacing: 4) {
                    if summary.added > 0 { Text("+\(summary.added)").foregroundStyle(.green) }
                    if summary.removed > 0 { Text("−\(summary.removed)").foregroundStyle(.red) }
                }
                .font(.caption.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(.quaternary, in: .capsule)
                .accessibilityLabel("\(summary.added) blocks added, \(summary.removed) removed")
            }
            HNIconButton(highlight ? "Hide changes" : "Show changes", systemImage: "highlighter", isOn: highlight) { highlight.toggle() }
            if let version = current?.version, !isLatest {
                HNIconButton("Restore", systemImage: "arrow.uturn.backward", prominent: true) { restore(version) }
            }
            HNIconButton("Done", systemImage: "xmark", action: close)
        }
    }

    private var track: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let step = stops.count > 1 ? width / CGFloat(stops.count - 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary).frame(height: 6)
                Capsule().fill(.tint.opacity(0.35)).frame(width: max(6, step * CGFloat(index)), height: 6)
                ForEach(Array(stops.enumerated()), id: \.element.id) { offset, stop in
                    Capsule()
                        .fill(stop.source.color)
                        .frame(width: 3, height: offset == index ? 0 : 12)
                        .offset(x: step * CGFloat(offset) - 1.5)
                }
                Circle()
                    .fill(.background)
                    .overlay(Circle().strokeBorder(current?.source.color ?? .accentColor, lineWidth: 3))
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 1)
                    .frame(width: 26, height: 26)
                    .offset(x: step * CGFloat(index) - 13)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard step > 0 else { return }
                let next = Int((value.location.x / step).rounded())
                index = min(max(next, 0), stops.count - 1)
            })
        }
        .frame(height: 30)
        .padding(.horizontal, 13)
        .accessibilityElement()
        .accessibilityLabel("Version")
        .accessibilityValue(current.map { "\($0.source.title), \($0.date.formatted(date: .abbreviated, time: .shortened))" } ?? "")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: index = min(index + 1, stops.count - 1)
            case .decrement: index = max(index - 1, 0)
            @unknown default: break
            }
        }
        #if os(macOS)
        .focusable()
        .onKeyPress(.leftArrow) { index = max(index - 1, 0); return .handled }
        .onKeyPress(.rightArrow) { index = min(index + 1, stops.count - 1); return .handled }
        #endif
    }

    private func reload() {
        let history = model.library.history
        let versions = history.versions(for: note.path)
        let latest = versions.first.flatMap { history.text(of: $0, path: note.path) }
        let stayOnLatest = stops.isEmpty || isLatest
        stops = HistoryStop.timeline(versions, currentMatchesLatest: latest == model.library.content(of: note))
        if stayOnLatest || index >= stops.count { index = max(stops.count - 1, 0) }
        select(index)
    }

    private func select(_ index: Int) {
        stop = stops.indices.contains(index) ? stops[index] : nil
    }
}
