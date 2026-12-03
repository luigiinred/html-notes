# HTML Notes

A notes app for Mac, iPhone, and iPad where every note is a file: **HTML** dashboards (full JavaScript, CDN scripts, canvas), **Markdown** notes in the Apple Notes style, or **plain text**. Agents can write dashboards straight into the library folder, and the app organizes them.

![iPad](docs/screenshots/ipad-dashboard.png)

## Features

- **Folders** are real folders on disk. **Tags** come from the file (`<meta name="tags">`, front matter, `#hashtags`) or are added in the app. **Collections** group notes from anywhere. **Pinned** and **Recents** too.
- **Search** in the list or with **⌘K** Quick Open. Filters: `#tag`, `tag:x`, `in:folder`, `type:html|md|txt`.
- **Group by** date, folder, type, or tag; sort by edited, created, or title.
- **Preview, Edit, and Split** modes. Edits autosave, and changes made outside the app appear within a few seconds.
- **Sync** via any folder: iCloud Drive, Dropbox, Google Drive, OneDrive, or the self-hosted server in `server/`.
- **Apple Notes import** (Mac): copies notes in as HTML and can update them later.

## For agents

```text
Save notes as files in the HTML Notes library folder (Settings › Library shows the path).
- .html for dashboards, .md for notes, .txt for plain text. Subfolders become folders.
- Title: <title> in HTML, or the first "# Heading" in Markdown.
- Tags: <meta name="tags" content="metrics, weekly"> in HTML; "tags: [a, b]" front matter or #hashtags in Markdown.
- Keep scripts, data, and images beside the HTML file and link them by relative path.
```

## Building

The Xcode project is generated from `project.yml`:

```bash
brew install xcodegen
xcodegen generate
open "HTML Notes.xcodeproj"
```

Tests (unit and snapshot tests, using swift-snapshot-testing):

```bash
xcodebuild -project "HTML Notes.xcodeproj" -scheme "HTML Notes" -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.2' test
xcodebuild -project "HTML Notes.xcodeproj" -scheme "HTML Notes" -destination 'platform=macOS' test CODE_SIGN_ENTITLEMENTS= ENABLE_APP_SANDBOX=NO
```

Snapshot references live in `HTMLNotesTests/Snapshots/__Snapshots__/` and are pinned to iOS 27.2 and macOS 27.0. Missing references are recorded on the first run. To re-record, prefix the command with `TEST_RUNNER_SNAPSHOT_TESTING_RECORD=all`.

`Samples/` holds made-up notes used by the snapshot tests and demos.
