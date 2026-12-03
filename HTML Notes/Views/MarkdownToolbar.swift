import SwiftUI

/// Apple Notes–style formatting controls for the Markdown editor, with Notion-style blocks in the + menu.
struct MarkdownToolbar: View {
    enum Action: Equatable {
        case line(MarkdownEditing.LineStyle)
        case inline(MarkdownEditing.Inline)
        case block(MarkdownEditing.Block)
        case toggleCheckbox
        case attach
    }

    let perform: (Action) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 2) {
                        formatMenu
                        button("Checklist", "checklist") { perform(.line(.checklist)) }
                        listMenu
                        button("Table", "tablecells") { perform(.block(.table)) }
                        button("Attach File", "paperclip") { perform(.attach) }
                    }
                    .padding(.horizontal, 6)
                    .glassEffect(.regular.interactive(), in: .capsule)

                    HStack(spacing: 2) {
                        button("Bold", "bold") { perform(.inline(.bold)) }
                        button("Italic", "italic") { perform(.inline(.italic)) }
                        button("Highlight", "highlighter") { perform(.inline(.highlight)) }
                        button("Link", "link") { perform(.block(.link)) }
                    }
                    .padding(.horizontal, 6)
                    .glassEffect(.regular.interactive(), in: .capsule)

                    insertMenu
                        .padding(.horizontal, 6)
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
        }
        .background { shortcuts }
    }

    private var formatMenu: some View {
        Menu {
            Section {
                ForEach([MarkdownEditing.LineStyle.title, .heading, .subheading, .body]) { style in
                    Button(style.label, systemImage: style.symbol) { perform(.line(style)) }
                }
                Button("Monospaced", systemImage: "curlybraces") { perform(.block(.codeBlock)) }
            }
            Section {
                ForEach(MarkdownEditing.Inline.allCases) { style in
                    Button(style.label, systemImage: style.symbol) { perform(.inline(style)) }
                }
            }
        } label: {
            Label("Format", systemImage: "textformat")
        }
        .menuIndicator(.hidden)
        .help("Format")
        .modifier(BarItem())
    }

    private var listMenu: some View {
        Menu {
            ForEach([MarkdownEditing.LineStyle.bullet, .numbered, .checklist, .quote]) { style in
                Button(style.label, systemImage: style.symbol) { perform(.line(style)) }
            }
            Divider()
            Button("Check or Uncheck", systemImage: "checkmark.circle") { perform(.toggleCheckbox) }
        } label: {
            Label("Lists", systemImage: "list.bullet")
        }
        .menuIndicator(.hidden)
        .help("Lists")
        .modifier(BarItem())
    }

    private var insertMenu: some View {
        Menu {
            BlockMenuItems(perform: perform)
        } label: {
            Label("Insert", systemImage: "plus")
        }
        .menuIndicator(.hidden)
        .help("Insert a block, or type / at the start of a line")
        .modifier(BarItem())
    }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .help(title)
            .modifier(BarItem())
    }

    /// Menu items don't register shortcuts on their own, so hidden buttons carry Apple Notes' keys.
    private var shortcuts: some View {
        Group {
            Button("Title") { perform(.line(.title)) }.keyboardShortcut("t", modifiers: [.command, .shift])
            Button("Heading") { perform(.line(.heading)) }.keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Subheading") { perform(.line(.subheading)) }.keyboardShortcut("j", modifiers: [.command, .shift])
            Button("Body") { perform(.line(.body)) }.keyboardShortcut("b", modifiers: [.command, .shift])
            Button("Checklist") { perform(.line(.checklist)) }.keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Mark Checked") { perform(.toggleCheckbox) }.keyboardShortcut("u", modifiers: [.command, .shift])
            Button("Bold") { perform(.inline(.bold)) }.keyboardShortcut("b", modifiers: .command)
            Button("Italic") { perform(.inline(.italic)) }.keyboardShortcut("i", modifiers: .command)
            Button("Strikethrough") { perform(.inline(.strikethrough)) }.keyboardShortcut("x", modifiers: [.command, .shift])
            Button("Link") { perform(.block(.link)) }.keyboardShortcut("k", modifiers: [.command, .shift])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

/// Block choices shared by the + menu and the `/` palette.
struct BlockMenuItems: View {
    let perform: (MarkdownToolbar.Action) -> Void

    var body: some View {
        Section("Text") {
            ForEach([MarkdownEditing.LineStyle.heading, .subheading, .checklist, .bullet, .numbered, .quote]) { style in
                Button(style.label, systemImage: style.symbol) { perform(.line(style)) }
            }
        }
        Section("Blocks") {
            ForEach(MarkdownEditing.Block.allCases) { block in
                Button(block.label, systemImage: block.symbol) { perform(.block(block)) }
            }
            Button("Attachment…", systemImage: "paperclip") { perform(.attach) }
        }
    }
}

/// The palette that opens when `/` is typed at the start of a line, like Notion.
struct SlashCommandPalette: View {
    let perform: (MarkdownToolbar.Action) -> Void
    let dismiss: () -> Void

    private let items: [(String, String, MarkdownToolbar.Action)] = {
        var items: [(String, String, MarkdownToolbar.Action)] = [MarkdownEditing.LineStyle.title, .heading, .subheading, .checklist, .bullet, .numbered, .quote]
            .map { ($0.label, $0.symbol, .line($0)) }
        items += MarkdownEditing.Block.allCases.map { ($0.label, $0.symbol, .block($0)) }
        items.append(("Attachment", "paperclip", .attach))
        return items
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Insert block").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("Close", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 6)], spacing: 6) {
                ForEach(items, id: \.0) { item in
                    Button { perform(item.2) } label: {
                        Label(item.0, systemImage: item.1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
                }
            }
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(.horizontal, 16)
    }
}

private struct BarItem: ViewModifier {
    func body(content: Content) -> some View {
        content
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.system(size: 17, weight: .medium))
            .frame(minWidth: 36, minHeight: 36)
            .contentShape(.rect)
    }
}
