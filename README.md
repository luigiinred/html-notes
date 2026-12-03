# HTML Notes

A notes app for Mac, iPhone, and iPad where every note is a file: **HTML** dashboards (full JavaScript, CDN scripts, canvas), **Markdown** notes in the Apple Notes style. Agents can write dashboards straight into the library folder, and the app organizes them.

![iPad](docs/screenshots/ipad-dashboard.png)

## Features

- **Folders** are real folders on disk. **Tags** come from the file (`<meta name="tags">`, front matter, `#hashtags`) or are added in the app. **Collections** group notes from anywhere. **Pinned** and **Recents** too.
- **Search** in the list or with **⌘K** Quick Open. Filters: `#tag`, `tag:x`, `in:folder`, `type:html|md`.
- **Group by** date, folder, type, or tag; sort by edited, created, or title.
- **Preview, Edit, and Split** modes. Edits autosave, and changes made outside the app appear within a few seconds.
- **Sync** via any folder: iCloud Drive, Dropbox, Google Drive, OneDrive, or the self-hosted server in `server/`.
- **Formatting bar** for Markdown, like Apple Notes: title and heading styles, checklists, lists, tables, attachments, bold, italic, highlight, and links. Type **/** at the start of a line for Notion-style blocks (callout, toggle, code, divider, diagram, date). Lists continue when you press Return, and Apple Notes' shortcuts work (⇧⌘T, ⇧⌘H, ⇧⌘L, ⌘B, …).
- **Agent panel** (⌥⌘A): chat about the open note, ask it to change the note, or ask about anything in the library. Pick the agent:
  - **Apple Intelligence**, on device.
  - **Claude Code**, **Hermes**, or **ChatGPT through the Codex CLI** (Mac), run in the library folder with your own login.
  - **Claude API** with your key.
  - **Any OpenAI-compatible server**: OpenAI, a Hermes gateway, Ollama, LM Studio, or OpenRouter.
- **Swipe** a note to pin it, delete it, or open more actions.
- **Apple Notes import** (Mac): copies notes in as HTML and can update them later.
- **MCP server**: the sync server in `server/` also serves `/mcp`, so agents can search, read, and write the library. See [server/README.md](server/README.md).

## For agents

```text
Save notes as files in the HTML Notes library folder (Settings › Library shows the path).
- .html for dashboards, .md for notes (.txt files open as Markdown). Subfolders become folders.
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
xcodebuild -project "HTML Notes.xcodeproj" -scheme "HTML Notes" -destination 'platform=macOS' test
```

Snapshot references live in `HTMLNotesTests/Snapshots/__Snapshots__/` and are pinned to iOS 27.2 and macOS 27.0. Missing references are recorded on the first run. To re-record, prefix the command with `TEST_RUNNER_SNAPSHOT_TESTING_RECORD=all`.

`Samples/` holds made-up notes used by the snapshot tests and demos.
