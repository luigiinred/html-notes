import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var choosingFolder = false
    @State private var copied = false

    var body: some View {
        let location = model.location
        Form {
            Section {
                LabeledContent("Storage", value: location.providerName)
                LabeledContent("Folder") {
                    Text(location.url.path(percentEncoded: false))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
                Button("Choose Folder…", systemImage: "folder.badge.gearshape") { choosingFolder = true }
                if location.isCustom {
                    Button("Use On-Device Folder", systemImage: "iphone") { model.useDefaultFolder() }
                }
            } header: {
                Text("Library")
            } footer: {
                Text("Choose a folder in iCloud Drive, Dropbox, Google Drive, or OneDrive and the library syncs through that service. Sign in through the provider's own app first. It then shows up in the folder picker.")
            }

            Section {
                Text(Self.agentInstructions(for: location.url))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Button(copied ? "Copied" : "Copy Instructions for Agents", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    Platform.copy(Self.agentInstructions(for: location.url))
                    copied = true
                }
            } header: {
                Text("Agents")
            } footer: {
                Text("Paste this into an agent's instructions so the dashboards it writes land here, already tagged.")
            }

            #if os(macOS)
            Section("Apple Notes") {
                Button("Import from Apple Notes…", systemImage: "note.text") { model.showAppleNotesImport = true }
                let linked = model.library.appleNotesCount
                if linked > 0 {
                    Button("Update \(linked) Imported Notes", systemImage: "arrow.clockwise") {
                        model.perform { _ = try model.library.refreshAllAppleNotes() }
                    }
                }
            }
            #endif
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        #if !os(macOS)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { dismiss() }
                    .buttonStyle(.glassProminent)
            }
        }
        #endif
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { model.useFolder(url) }
        }
    }

    static func agentInstructions(for root: URL) -> String {
        """
        Save notes as files in: \(root.path(percentEncoded: false))
        - .html for dashboards (full JavaScript and CDN scripts work), .md for notes, .txt for plain text.
        - Subfolders become folders in the app.
        - Title: <title> in HTML, or the first "# Heading" in Markdown.
        - Tags: <meta name="tags" content="metrics, weekly"> in HTML; "tags: [a, b]" front matter or #hashtags in Markdown.
        - Keep scripts, data, and images beside the HTML file and link them by relative path.
        """
    }
}
