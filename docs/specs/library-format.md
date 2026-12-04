# Library and note format

A library is a plain folder. Anything that can edit files can edit notes; the app watches the folder and picks up outside changes within a few seconds.

## Where the library lives

| Choice | Folder |
|---|---|
| Default, iCloud available | The app's iCloud Drive container `iCloud.com.luigiinred.htmlnotes`, shown in iCloud Drive as **Leaf Notes**. Needs a signed build (`Config/Local.xcconfig`) |
| Default, no iCloud | `~/Documents/HTML Notes` on Mac (kept from the app's old name), the app's Documents on iOS |
| Chosen folder | Any folder, including iCloud Drive, Dropbox, Google Drive, OneDrive or Box, kept with a security-scoped bookmark |

A shared folder is one CloudKit record zone with a zone-wide share: a `Notebook` record (title, and the owner's folder path) and one `File` record per file (relative path, SHA-256 hash, contents as an asset). Sync state lives in Application Support/Cloud Sharing. Folders shared with you are kept in `Shared with Me/<title>` in your library.

**Go › Show Library in Finder** and Settings › Library show the folder in use.

## Notes

| Extension | Kind |
|---|---|
| `.html`, `.htm` | HTML note, shown in a full WebKit view with JavaScript |
| `.md`, `.markdown` | Markdown note |
| `.txt`, `.text` | Plain text, opened as Markdown |

- Text is read as UTF-8, falling back to Latin-1.
- Files and folders whose names start with `.` are ignored. iCloud placeholders (`.Name.icloud`) are downloaded when seen.
- Packages are skipped.

### Title

1. HTML: the `<title>` element.
2. Markdown: the first `# Heading`.
3. Otherwise the file name without its extension.

### Tags

- HTML: `<meta name="tags" content="travel, weekly">`.
- Markdown: front matter `tags: [travel, weekly]` or inline `#hashtags`.
- Tags added in the app are stored in `.htmlnotes/library.json` and merged with the file's tags.

### Projects

A project is a page marked with `<meta name="htmlnotes-kind" content="project">` and `<meta name="project-status" content="active">` (`active`, `paused` or `done`). In Markdown, use front matter `kind: project` and `status: active`. New projects go in `Projects/`, and their notes are the project page's subpages: `Projects/Garden.html` keeps its notes in `Projects/Garden/`.

## Folders and subpages

- Every subfolder is a folder in the sidebar.
- The **subpages** of `X/Name.html` are the notes in the folder `X/Name/`. The sidebar shows that folder as the page, with its subpages nested under it, to any depth.
- Renaming or deleting a page in the app also renames or deletes its subpage folder.

```
Trips/
  Japan.html          ← page
  Japan/
    Kyoto.html        ← subpage
    Kyoto/
      Food.html       ← subpage of a subpage
```

## Attachments

Files added to a note (paperclip, drag and drop, or a drop onto the page) are copied into an `Attachments` folder beside the note and linked by a relative path. `Attachments` folders are never listed as folders.

| File type | Shown as |
|---|---|
| Images | `<figure class="hn-embed image">` with an `<img>` |
| PDF | An `<iframe>` at full width |
| Video, audio | `<video controls>` / `<audio controls>` |
| Anything else | A file card linking to the file; opens in Quick Look |

In Markdown, `![](Attachments/x.png)` shows an image and a link to any other file type becomes the same embed.

## The `.htmlnotes` folder

`.htmlnotes/library.json` holds app data, keyed by each note's path relative to the library root:

| Key | Holds |
|---|---|
| `notes` | Tags added in the app, pinned state, collection membership |
| `collections` | Named groups of notes from anywhere |
| `comments` | Comment threads: quoted text or image, prefix and suffix context, messages, resolved state |

Moving files outside the app leaves these keys on the old paths; moves inside the app carry them along.

## Version history

Each device keeps its own history in a SQLite database outside the library (Application Support), keyed by note path. Up to 200 versions per note; edits from one source (you, an agent, another app) within five minutes of each other are merged into one version, up to thirty minutes long. Each version records its source: the note before your edits, you, an agent, a change from outside the app (including sync), or a restore.
