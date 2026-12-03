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
- **Comments**: right-click selected text or an image in an HTML note and choose Add Comment (on iPhone and iPad, Comment is in the selection menu), Google Docs style. A popover opens on Mac and a sheet on iPhone. Ask the agent to reply in the thread; agents see every open comment.
- **Agent memory**, modeled on Hermes: as you chat, the agent saves short notes about what you like (in Settings › Memory) and uses them in later chats. You can edit or forget any of them.
- **Templates** (⌥⌘N or Settings › Templates): over 40 dashboard-style HTML templates for recipes, trips, meetings, budgets, journals and more. Describe what you want and Apple Intelligence, Claude or your server fills it in. Templates use a shared kit with sticky headers, collapsible sections, pop-ups, tabs, calendars, boards and charts.
- **Snippets and styles**: insert blocks like a calendar, kanban board, tabs, line chart, task list or a pop-up into any HTML note, and switch a note between 14 themes. A short style setup on first launch tells the agent how you like pages to look.
- **Interactive pages**: checklists, habit grids, task lists, sticky notes, text fields and Notes areas can be ticked, added to and typed in. Changes are saved into the note itself, in a `<script type="application/json" id="hn-state">` block, so the HTML file is always current.
- **Open Items** lists every unchecked checklist and task item across your notes, and lets you tick them off.
- **Subpages**: a note's subpages are notes in a folder of the same name beside it (`Wedding.html` and `Wedding/Vendors.html`). They show in the sidebar under their page, and the Breadcrumb and Subpages components fill themselves in. Links between notes open in the app, with Back.
- **Edit on the page**: in an HTML note, click a heading, paragraph, list item or table cell and type. Drop images or files onto the page to place them there. Changes are written into the note's HTML.
- **Widgets**: Recent Notes, and Note Preview, which shows a picture of a note's first screen. Unsigned builds share widget data through `~/Library/Application Support/HTML Notes Widgets`; to sign with your team and use an App Group, see `Config/Signing.xcconfig`.
- **Files in notes**: add images, PDFs, video, audio or any file with the paperclip or by dragging it in. Files are copied to an `Attachments` folder beside the note.
- **Version history**: every change is kept on this device in a local SQLite database, grouped by who made it (you, an agent, another app). Open History to look back or restore.
- **Siri and Shortcuts** on iOS: search, read, create and append to notes, and notes show up in Spotlight.
- **Swipe** a note to pin it, delete it, or open more actions.
- **Apple Notes import** (Mac): copies notes in as HTML and can update them later.
- **MCP server**: the sync server in `server/` also serves `/mcp`, so agents can search, read, and write the library. It also has a read-only web view of every note and runs with `docker compose up`. See [server/README.md](server/README.md).
- **Agent skills** in `.claude/skills/`: `html-notes-templates` (the kit, templates, themes and interactive state), `html-notes-restructure` (folders, subpages and moving notes safely) and `html-notes-mcp` (the MCP tools, sync API and Docker).

## For agents

```text
Save notes as files in the HTML Notes library folder (Settings › Library shows the path).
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
