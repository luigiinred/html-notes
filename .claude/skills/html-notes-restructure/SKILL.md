---
name: html-notes-restructure
description: Reorganize an HTML Notes library on disk — move, rename or nest notes, turn notes into subpages, split a long note into a page with subpages, merge notes, tidy folders and attachments — without losing tags, pins, comments, history or interactive state. Use when asked to restructure, reorganize, nest, move, rename, split or clean up notes in the library folder or through the MCP server.
---

# Restructuring an HTML Notes library

The library is a plain folder. The folder tree in the app's sidebar is the folder tree on disk, so restructuring means moving files.

## The rules

- Notes are `.html` or `.md` (`.txt` opens as Markdown). Any subfolder is a folder in the sidebar.
- **Subpages**: the subpages of `X/Name.html` are the notes in the folder `X/Name/`. The sidebar shows that folder as the page itself, with its subpages under it. Nest as deep as you like: `Trips/Japan.html`, `Trips/Japan/Kyoto.html`, `Trips/Japan/Kyoto/Food.html`.
- **Attachments** live in an `Attachments` folder beside the note that uses them and are linked by a relative path. Moving a note to another folder means moving its attachments too and checking the links.
- **App data** lives in `.htmlnotes/library.json` at the library root: tags added in the app, pins, collections and comment threads, all keyed by the note's path relative to the root. Folders starting with `.` are never notes.
- **Version history** is a SQLite file on each device, keyed by path. It is not in the library folder.
- **Interactive state** (ticks, typed text) is in each note's `<script type="application/json" id="hn-state">` block. It moves with the file; keep it when you rewrite a note.

## Prefer the app for moves and renames

Renaming or moving a note in the app (or with Siri and Shortcuts) carries its subpage folder, its tags, pins, collections, comments and history with it. Moving files in Finder or the shell works, but `library.json` still points at the old paths, so tags added in the app, pins and comments on those notes are orphaned.

If you must move files directly (for example in a script or through the sync server):

1. Move the note, then its subpage folder (`Name/`) if it has one, with the same new name.
2. Update every key in `.htmlnotes/library.json` that equals the old path or starts with `old/path/` (in `notes`, `comments` and each collection's paths).
3. Fix relative links: `<a href>` and `src` in notes that point to the moved note, and the moved note's own links to attachments and siblings.
4. Keep tags in the file itself (`<meta name="tags">` or front matter) where you can, so they survive any move.

## Common jobs

**Nest notes under a page.** To make `Vendors.html` and `Budget.html` subpages of `Wedding.html`, create `Wedding/` beside `Wedding.html` and move them in. Add `<nav class="hn-breadcrumb" data-auto></nav>` near the top of each subpage and `<div class="hn-subpages" data-auto></div>` on the page; both fill themselves in.

**Turn a folder into a page.** For a folder `Garden/` of notes, add `Garden.html` beside the folder. The sidebar now shows Garden as a page with those notes as its subpages.

**Split a long note.** Keep the original as the page with a summary, the Subpages component and links. Move each big section into `Name/<Section>.html` with the same theme (copy its `hn-theme` style and `htmlnotes-theme` meta) and a breadcrumb. Move the matching parts of the `hn-state` block into the subpage that now holds those widgets.

**Merge notes.** Copy the content into one note, merge their `hn-state` entries (keys are widget ids; rename ids that clash), move comments in `library.json` if you can keep their quoted text, then delete the old notes. Deleting in the app moves the note and its subpage folder to the Trash.

**Tidy attachments.** An attachment no note links to can be deleted. Search the library for its file name before removing it.

## Before and after

- Before a big restructure, list what will move and confirm with the user.
- Never overwrite a note without reading it first. Through the MCP server, pass `expected_hash` to `write_note`.
- Afterwards, check the sidebar tree in the app, open a moved note's subpages and links, and confirm Open Items still lists the same unchecked items.
