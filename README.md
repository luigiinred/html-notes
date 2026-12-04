# Leaf Notes

A notes app for Mac, iPhone and iPad where every note is a file you own: **HTML** pages with full JavaScript, charts and interactive widgets, and **Markdown** notes in the Apple Notes style. Agents can write pages straight into the library folder, and the app organizes them.

**[Website and Docker setup guide →](https://luigiinred.github.io/html-notes/)** · **[Specs](docs/specs/README.md)**

![Leaf Notes on Mac](docs/screenshots/mac-library.png)

| iPad | iPhone |
|---|---|
| ![iPad dashboard](docs/screenshots/ipad-dashboard.png) | ![iPhone dashboard](docs/screenshots/iphone-dashboard.png) |

### Templates

| | | |
|---|---|---|
| ![Design System](docs/screenshots/template-design-system.jpg) | ![Wedding plan](docs/screenshots/template-wedding-plan.jpg) | ![Habit tracker](docs/screenshots/template-habit-tracker.jpg) |
| Design System | Wedding Plan | Habit Tracker |
| ![Net worth](docs/screenshots/template-net-worth.jpg) | ![Itinerary](docs/screenshots/template-itinerary.jpg) | ![Agent panel](docs/screenshots/mac-agent.png) |
| Net Worth | Itinerary | Agent panel |

## Features

### Your notes are files

- **Folders** are real folders on disk. **Tags** come from the file (`<meta name="tags">`, front matter, `#hashtags`) or are added in the app. **Collections** group notes from anywhere. **Pinned** and **Recents** too.
- **Subpages**: a note's subpages are notes in a folder of the same name beside it (`Wedding.html` and `Wedding/Vendors.html`). They show in the sidebar under their page, and the Breadcrumb and Subpages components fill themselves in. Links between notes open in the app, with Back.
- **Files in notes**: add images, PDFs, video, audio or any file with the paperclip or by dragging it in. Files are copied to an `Attachments` folder beside the note.
- **Sync** through any folder (iCloud Drive, Dropbox, Google Drive, OneDrive) or the self-hosted server in `server/`.
- **Version history**: every change is kept on the device in a local SQLite database, grouped by who made it. Open History to look back or restore.

### Pages you can use

- **Edit on the page**: in an HTML note, click a heading, paragraph, list item or table cell and type. Drop images or files onto the page to place them there. Changes are written into the note's HTML.
- **Interactive pages**: checklists, habit grids, task lists, sticky notes, text fields and Notes areas can be ticked, added to and typed in. Changes are saved into the note itself, in a `<script type="application/json" id="hn-state">` block, so the file is always current.
- **Open Items** lists every unchecked checklist and task item across your notes, and lets you tick them off.
- **Templates** (⌥⌘N): over 40 HTML templates for trips, meetings, budgets, journals, design systems and more. Describe what you want and Apple Intelligence, Claude or your server fills it in.
- **Snippets and themes**: insert blocks like a calendar, kanban board, tabs, line chart, task list or a pop-up into any HTML note, and switch between 14 themes.
- **Comments**, Google Docs style: right-click selected text or an image and choose Add Comment (on iPhone and iPad, Comment is in the selection menu). Agents can reply in the thread.

### Markdown like Apple Notes

- **Formatting bar**: title and heading styles, checklists, lists, tables, attachments, bold, italic, highlight and links. Apple Notes' shortcuts work (⇧⌘T, ⇧⌘H, ⇧⌘L, ⌘B, …).
- Type **/** at the start of a line for blocks: callout, toggle, code, divider, diagram, date. Lists continue when you press Return.

### Finding things

- **Search** in the list or with **⌘K** Quick Open. Filters: `#tag`, `tag:x`, `in:folder`, `type:html|md`.
- **Group by** date, folder, type or tag; sort by edited, created or title. **Swipe** a note to pin, delete or open more actions.
- **Widgets**: Recent Notes, and Note Preview, which shows a picture of a note's first screen.
- **Siri, Shortcuts and Spotlight**: search, read, create and append to notes.

### Agents

- **Agent panel** (⌥⌘A): chat about the open note or the whole library, and ask it to change notes. Pick the agent: Apple Intelligence on device; Claude Code, Hermes or the Codex CLI on Mac with your own login; the Claude API with your key; or any OpenAI-compatible server (OpenAI, Ollama, LM Studio, OpenRouter).
- **Agent memory**: the agent saves short notes about what you like (Settings › Memory) and uses them later. You can edit or forget any of them.
- **MCP server**: the sync server serves `/mcp`, so agents can search, read and write the library. It also has a read-only web view with a password and runs with `docker compose up`. See [server/README.md](server/README.md).
- **Agent skills** in `.claude/skills/`: `html-notes-templates`, `html-notes-restructure` and `html-notes-mcp`.

### Import

- HTML, Markdown and text files, by Import Files or by dropping them on the list.
- **Apple Notes** (Mac): copies notes in as HTML and can update them later.

## Self-hosting the server

```bash
cd server
docker compose up -d
docker compose exec notes cat /data/.token
```

Then in the app, open Settings › Sync Server and enter `http://<host>:8787` and the token. The web view at `http://<host>:8787/` asks for `WEB_PASSWORD`, or the token if you didn't set one. The [website](https://luigiinred.github.io/html-notes/) has the full guide.

## Specs

[docs/specs](docs/specs/README.md) describes what Leaf Notes supports: the [library and note format](docs/specs/library-format.md), [interactive state](docs/specs/interactive-state.md), [templates, kit and themes](docs/specs/templates.md), [app features](docs/specs/app-features.md) and the [sync server, MCP and web view](docs/specs/server.md).

## For agents

```text
Save notes as files in the Leaf Notes library folder (Settings › Library shows the path).
- .html for dashboards, .md for notes (.txt files open as Markdown). Subfolders become folders.
- Title: <title> in HTML, or the first "# Heading" in Markdown.
- Tags: <meta name="tags" content="metrics, weekly"> in HTML; "tags: [a, b]" front matter or #hashtags in Markdown.
- Keep scripts, data, and images beside the HTML file and link them by relative path.
- Subpages of "Name.html" go in a folder called "Name" beside it.
- Interactive state lives in the <script type="application/json" id="hn-state"> block; keep it when rewriting a note.
```

## Building

There are two schemes. **HTML Notes Preview** builds a separate app (orange icon, its own bundle ID) for day-to-day development; **HTML Notes** is the release app.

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

`Templates/` holds the note templates, snippets, themes and the shared `kit.css`/`kit.js`. To preview them all in a browser:

```bash
mkdir -p build/rt && cp scripts/render-templates-main.swift build/rt/main.swift
swiftc "HTML Notes/Model/Templates.swift" build/rt/main.swift -o build/render-templates && build/render-templates build/previews
```

`Samples/` holds made-up notes used by the snapshot tests and demos.

### Signing and widgets

Builds are unsigned by default, and widgets share data through `~/Library/Application Support/HTML Notes Widgets`. To sign with your team and use an App Group, create `Config/Local.xcconfig` with the lines in `Config/Signing.xcconfig`. `HN_CLOUD_FLAG = HN_CLOUDKIT` turns on shared folders, which also need the CloudKit capability on the `iCloud.com.luigiinred.htmlnotes` container; deploy its schema to Production in the CloudKit console before a release build.
