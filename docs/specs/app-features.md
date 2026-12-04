# App features

One SwiftUI app for Mac, iPad and iPhone (macOS 26 and iOS 26 or later).

## Browsing

- **Sidebar:** the one navigation column. Pinned notes, Recents with Open Items, Projects, Shared, the Library tree of folders and pages (subpages nested under their page), Tags (collapsed until you open it), and Examples. The folders and pages above the open note expand and are tinted, so you can see where it sits. Sections collapse.
- **Folders** without a page open a list of their notes: group by date, folder or type; sort by edited, created or title; swipe to pin or delete.
- **Search** at the top of the sidebar (at the bottom on iPhone) or with **⌘K** Quick Open. Filters: `in:folder`, `type:html`, `type:md`, `#tag`.
- **Projects:** **New Project…** makes a page in `Projects/` with a folder for its notes. Projects list active first, then paused and done; right-click a project to change its status. Agents can create projects, set their status and tag notes.

## Notes

| | HTML notes | Markdown notes |
|---|---|---|
| Default view | The page; **Edit Text** turns on editing in place. New notes are HTML pages and open with editing on | Editor: the first line is the title |
| Source | Edit or Source and Page (More menu) | Editor with formatting bar |
| Formatting | Snippets menu (in Source view) | Title, headings, lists, checklists, tables, bold, italic, highlight, links |
| Blocks | 40+ snippets | `/` commands: callout, toggle, code, divider, diagram, date |
| Files | Paperclip, drag in, drop on the page | Paperclip, drag in |

- **Share** sends the file or a PDF of the note.
- Edits autosave. Changes made outside the app appear within a few seconds, keeping your scroll position.
- Links between notes open in the app, with Back.
- Subpages: New Subpage in the toolbar's Subpages menu or the sidebar's context menu.

## Comments

- Mac: right-click selected text or an image and choose **Add Comment**. iPhone and iPad: **Comment** in the text selection menu.
- Threads are anchored to the quoted text with surrounding context, highlighted on the page, and listed in the Comments popover.
- Agents can read, reply to and resolve threads.

## History

Every change is kept on the device (see [Library and note format](library-format.md#version-history)). History opens a scrubber at the bottom of the note: drag along the timeline, oldest on the left, with a tick per version colored by who made it (you, an agent, another app, a restore). The page shows that version with its changes marked: added blocks in green, changed ones in yellow with the new words highlighted and the old ones struck through, and removed blocks struck through in red. A count of blocks added and removed sits beside the highlighter button, and Restore brings a version back. Edits from one source within five minutes fold into one version, up to thirty minutes long.

## Agent panel

**⌥⌘A** or the ✨ button opens a chat about the open note or the whole library. On iPhone the ✨ button floats over every screen, beside the search field on the home screen, and shows a spinner while the agent works. The agent can read, search, edit and create notes, list open items, and remember your preferences (Settings › Memory).

| Agent | Where |
|---|---|
| Apple Intelligence | On device. It starts from a template when one fits. Otherwise it creates the page first and adds each finding as a section, so a long task survives running out of context |
| Claude Code, Hermes, Codex CLI | Mac, run in the library folder with your own login |
| Claude API | Your API key |
| OpenAI-compatible servers | OpenAI, Ollama, LM Studio, OpenRouter, a Hermes gateway |

## Widgets

| Widget | Sizes | Shows |
|---|---|---|
| Recent Notes | Small, medium, large | The notes edited last, with folder or snippet and time; tap to open |
| Note Preview | Small, medium, large | A picture of a note's first screen; pick a note or show the latest |

WidgetKit can't show web content, so the app renders each recent note in an offscreen web view and saves a JPEG for the widget. Unsigned builds share widget data through `~/Library/Application Support/HTML Notes Widgets`; signed builds use the App Group `group.com.luigiinred.htmlnotes` (see `Config/Signing.xcconfig`).

## Siri, Shortcuts and Spotlight

Siri and Shortcuts can run the whole library:

| Notes | Folders |
|---|---|
| Create Note (an HTML page by default, or Markdown), Create from Template, Create Subpage, Get Note Contents, Replace Note Contents, Add to Note, Rename, Move, Pin, Delete, Open, Search, List Notes | List Folders, Create Folder (creates each missing level), Rename Folder, Delete Folder |

Siri also takes the Notes requests ("make a note", "add this to my note", "change my note"): new notes are themed pages created in the background, additions go into the note's page, and an update replaces the page's body below its title. The open note is the one Siri sees on screen, so "add this to this note" edits it. Create from Template fills a template from a description ("Make a Trip in Leaf Notes"). Pages from Siri and agents use your default theme and the kit. Add Section to Page adds or replaces a section by heading. Agents get the same abilities as tools, except deleting and opening; a test keeps the two lists matched. Deleting asks to confirm. Notes are indexed in Spotlight.

## Import

- Files: HTML, Markdown and text, by Import Files or by dropping them on the list.
- Apple Notes (Mac): copies notes in as HTML and can update them later.

## Sync

- Any synced folder (iCloud Drive, Dropbox, Google Drive, OneDrive).
- **Shared folders** (signed builds with iCloud): **Share Folder…** in a folder's menu invites people through iCloud, read-write or view only. Folders shared with you arrive in `Shared with Me/`, and both kinds list under **Shared** in the sidebar with who they're shared with. Each file syncs both ways every 30 seconds while the app is open, with the same conflict copies as the sync server. Tags, pins and comments stay on each person's device. View-only folders put back local edits.
- Or the self-hosted [sync server](server.md): Settings › Sync Server, with the server's URL and token. Conflicting edits keep both copies, the other one named `Name (conflict <device> <date>).html`.
