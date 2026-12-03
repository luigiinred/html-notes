import SwiftUI

/// Asks once what the user likes to see, then saves it as the default style and as agent memory.
struct StyleSetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.rendersWebContent) private var rendersWebContent
    @AppStorage(StylePreferences.themeKey) private var themeID = "paper"
    @AppStorage(StylePreferences.densityKey) private var density = 1.0
    @AppStorage(StylePreferences.onboardedKey) private var onboarded = false
    @State private var step = 0
    @State private var answers: [String: String] = [:]

    static let source = "Style setup"

    struct Question: Identifiable {
        let id: String
        let title: String
        let options: [(label: String, symbol: String, memory: String)]
    }

    static let questions: [Question] = [
        Question(id: "length", title: "How much should the agent write?", options: [
            ("Brief", "text.alignleft", "User wants brief answers and notes: short lines, no filler."),
            ("Balanced", "text.justify.left", "User likes a balance: a short summary first, then the key details."),
            ("Thorough", "doc.text", "User likes thorough, detailed notes with context and reasoning."),
        ]),
        Question(id: "shape", title: "What shape do you like information in?", options: [
            ("Lists & checklists", "checklist", "User prefers bullet lists and checklists over paragraphs."),
            ("Tables & numbers", "tablecells", "User likes tables, numbers and side-by-side comparisons."),
            ("Visual dashboards", "chart.bar.xaxis", "User likes visual layouts: stat tiles, charts, timelines and boards."),
            ("Flowing prose", "text.book.closed", "User prefers well-written prose with headings over lists."),
        ]),
        Question(id: "tone", title: "Which tone feels right?", options: [
            ("Plain & direct", "arrow.right", "User likes a plain, direct tone."),
            ("Warm & friendly", "face.smiling", "User likes a warm, friendly tone."),
            ("Professional", "briefcase", "User likes a polished, professional tone."),
        ]),
        Question(id: "detail", title: "When a page gets long…", options: [
            ("Show everything", "rectangle.expand.vertical", "User likes to see everything on the page at once."),
            ("Hide the details", "rectangle.compress.vertical", "User likes pages that show the essentials and tuck details into collapsible sections and pop-ups."),
        ]),
        Question(id: "emoji", title: "Emoji?", options: [
            ("None", "minus.circle", "User doesn't want emoji in notes."),
            ("A few", "sparkle", "User is fine with an occasional emoji as an accent."),
        ]),
    ]

    private var stepCount: Int { Self.questions.count + 1 }

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: Double(step + 1), total: Double(stepCount))
                .padding(.horizontal, 24)
                .padding(.top, 20)
            Group {
                if step == 0 { looks } else { question(Self.questions[step - 1]) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            .id(step)
            HStack {
                if step > 0 {
                    Button("Back") { withAnimation(.snappy) { step -= 1 } }
                }
                Spacer()
                if step < stepCount - 1 {
                    Button("Skip") { finish(save: false) }
                        .keyboardShortcut(.cancelAction)
                }
                Button(step == stepCount - 1 ? "Done" : "Next") {
                    if step == stepCount - 1 { finish(save: true) } else { withAnimation(.snappy) { step += 1 } }
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        #if os(macOS)
        .frame(width: 720, height: 620)
        #endif
        .onAppear(perform: loadAnswers)
    }

    private var looks: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Pick a look").font(.largeTitle.bold())
                Text("Templates and the agent's pages start in this style. You can change any note's style later.")
                    .foregroundStyle(.secondary)
            }
            if rendersWebContent, let template = TemplateCatalog.shared.template("itinerary") ?? TemplateCatalog.shared.templates.first {
                HTMLWebView(content: .html(TemplateCatalog.shared.render(template, values: template.sample, themeID: themeID, density: density), baseURL: nil))
                    .clipShape(.rect(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.1)))
                    .frame(minHeight: 220)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                ForEach(TemplateCatalog.shared.themes) { theme in
                    ThemeSwatch(theme: theme, selected: theme.id == themeID)
                        .onTapGesture { withAnimation(.snappy) { themeID = theme.id } }
                        .help(theme.description)
                }
            }
            Picker("Spacing", selection: $density) {
                Text("Compact").tag(0.8)
                Text("Balanced").tag(1.0)
                Text("Airy").tag(1.2)
            }
            .pickerStyle(.segmented)
        }
        .padding(24)
    }

    private func question(_ question: Question) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(question.title).font(.largeTitle.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                ForEach(question.options, id: \.label) { option in
                    let chosen = answers[question.id] == option.label
                    Button {
                        answers[question.id] = option.label
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            Image(systemName: option.symbol).font(.title2)
                            Text(option.label).font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
                        .padding(14)
                        .background(chosen ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.08), in: .rect(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(chosen ? Color.accentColor : .clear, lineWidth: 2))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("The agent remembers this as part of your profile. You can edit it in Settings › Memory.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(24)
    }

    private func loadAnswers() {
        let saved = model.library.memory.entries(for: .user).filter { $0.source == Self.source }.map(\.text)
        for question in Self.questions {
            if let option = question.options.first(where: { saved.contains($0.memory) }) { answers[question.id] = option.label }
        }
    }

    private func finish(save: Bool) {
        onboarded = true
        if save {
            let library = model.library
            for entry in library.memory.entries(for: .user) where entry.source == Self.source {
                library.forgetMemory(entry.id)
            }
            let theme = TemplateCatalog.shared.theme(themeID)
            var lines = Self.questions.compactMap { question in
                question.options.first { $0.label == answers[question.id] }?.memory
            }
            if let theme { lines.insert("User likes the \(theme.name) look for pages: \(theme.description.lowercased())", at: 0) }
            for line in lines {
                try? library.changeMemory(.add, target: .user, content: line, source: Self.source)
            }
        }
        dismiss()
    }
}
