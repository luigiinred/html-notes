---
name: html-notes-mcp
description: Use the HTML Notes server's MCP tools and sync API to search, read, write, organize and comment on notes in the user's library — and to run the server with Docker. Use when asked to find or update notes through the html-notes MCP server, publish a dashboard or page to the library, reply to comments on a note, connect an agent to the library, or host the notes backend.
---

# HTML Notes MCP and server

The server in `server/` stores the library as plain files, syncs it with the app, serves `/mcp` for agents and a read-only web view at `/`. See `server/README.md` for every route and setting.

## Connect

```bash
claude mcp add --transport http html-notes http://localhost:8787/mcp --header "Authorization: Bearer $NOTES_TOKEN"
```

The token is in `DATA_DIR/.token` (`docker compose exec notes cat /data/.token`); the logs show it only on the first start. Never put the token in a committed file.

## Tools

| Tool | Use it to |
|---|---|
| `library_overview` | Start here: counts, folders, tags, collections, pinned and recent notes |
| `search_notes` | Ranked search; filters `#tag`, `tag:x`, `in:folder`, `type:html` or `type:md`, `is:project`; each hit names its best section |
| `list_notes` | Notes in a folder, with a tag, or of a type, newest first |
| `read_note` | Source, title, tags, `hash`, links and backlinks; `section` returns one section |
| `write_note` | Create or replace a note; pass `expected_hash` |
| `create_page` | A themed page from Markdown; `##` headings become sections |
| `edit_note` | Exact find-and-replace edits to part of a note |
| `set_section` | Add or replace one section by heading |
| `capture` | Append a line to today's `Journal/YYYY-MM-DD.md` |
| `note_links` | Links, backlinks and related notes |
| `share_note`, `unshare_note`, `list_shares` | Read-only links anyone can open; share only when asked |
| `create_project`, `list_projects`, `set_project_status` | Projects in `Projects/`, each with a notes folder; active, paused or done |
| `tag_note` | Add or remove tags without editing the file |
| `delete_note` | Move a note to the server's trash |
| `list_comments` | Threads on one note, or all open threads |
| `add_comment` | Start a thread on a quoted passage |
| `reply_to_comment` | Reply in a thread |
| `resolve_comment` | Resolve or reopen a thread |

## How to work

1. **Find before you write.** `library_overview`, then `search_notes` or `list_notes`. Paths are relative to the library root and end in `.html` or `.md`.
2. **Edit in place.** Prefer `edit_note` or `set_section` to rewriting a page; they keep the rest of the page and its theme.
3. **Read, change, write back with the hash.** `read_note` returns `hash`; send it as `expected_hash` to `write_note`. A conflict means the note changed on another device: read it again and redo the change on the new text. To create a note that must not exist yet, send `expected_hash: ""`.
4. **Edit, don't regenerate.** Change only what was asked. Keep the `hn-theme` and `hn-kit` styles, the `hn-state` JSON block (the user's ticks and typed text) and the `hn-kit-js` script exactly as they are.
5. **New pages use the kit.** Build HTML notes with `hn-*` components (see the html-notes-templates skill). Put a `<title>` and `<meta name="tags">` in the head.
6. **Subpages and folders.** Subpages of `X/Name.html` go in `X/Name/`. Moving or renaming through the server does not update `.htmlnotes/library.json`; see the html-notes-restructure skill.
7. **Comments.** When asked to address comments, `list_comments`, make the edit, `reply_to_comment` saying what changed, then `resolve_comment` only if the user asked you to.

## Sync API

All `/api/*` routes need `Authorization: Bearer <token>`.

```bash
curl -H "Authorization: Bearer $NOTES_TOKEN" http://localhost:8787/api/manifest
curl -X PUT --data-binary @page.html -H "Authorization: Bearer $NOTES_TOKEN" \
  "http://localhost:8787/api/files/Dashboards/Weekly%20Metrics.html"
```

`PUT` and `DELETE` take `If-Match: <sha256>` to refuse overwriting a changed file, and `If-Match: ""` to require that it doesn't exist.

## Host it with Docker

```bash
cd server
docker compose up -d
docker compose exec notes cat /data/.token
```

To update: `git pull`, then `docker compose build --pull && docker compose up -d`.

- Notes are stored in the `notes-data` volume (or `./data` if you switch the volume in `docker-compose.yml`).
- The web view at `http://<host>:8787/` asks for `WEB_PASSWORD`, or the token if it isn't set. Reach it from outside the home network through a VPN such as Tailscale or an HTTPS proxy. Set `WEB_UI=off` to turn it off; the API and MCP always need the token.
- Don't put work or company data in a self-hosted library; keep that in company-managed tools.
