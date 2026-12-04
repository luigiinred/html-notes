# Sync server, MCP and web view

`server/` is a dependency-free Node 22+ server. Notes are plain files under `DATA_DIR`; deleted files move to `DATA_DIR/.trash`.

## Settings

| Variable | Default | |
|---|---|---|
| `PORT` | `8787` | |
| `HOST` | `0.0.0.0` | |
| `DATA_DIR` | `./data` (`/data` in Docker) | |
| `NOTES_TOKEN` | generated | Saved to `DATA_DIR/.token`; printed only when first generated |
| `WEB_PASSWORD` | the token | Password for the web view |
| `WEB_UI` | `on` | `off` turns off the web view |

## HTTP API

Every `/api/*` route except `/api/health` needs `Authorization: Bearer <token>`.

| Route | |
|---|---|
| `GET /api/health` | `{ ok: true }` |
| `GET /api/manifest` | `{ files: [{ path, size, modified, hash }] }`; `hash` is SHA-256 |
| `GET /api/files/<path>` | The file |
| `PUT /api/files/<path>` | Writes the body |
| `DELETE /api/files/<path>` | Moves the file to the trash |

`PUT` and `DELETE` take `If-Match: <hash>` and fail with 409 if the file changed; `If-Match: ""` requires that it doesn't exist. Paths starting with `.` are rejected.

## MCP

`POST /mcp`: Streamable HTTP with JSON responses, same token.

| Tool | |
|---|---|
| `library_overview` | Counts, folders, tags, collections, pinned and recent notes |
| `search_notes` | Ranked search (BM25 over each note's sections) with `#tag`, `tag:x`, `in:folder`, `type:html\|md`, `is:project`; each hit names its best section |
| `list_notes` | Notes in a folder, with a tag, or of a type, newest first |
| `read_note` | Source, title, tags, hash, section headings, links and backlinks; `section` returns one section's text |
| `write_note` | Create or replace; `expected_hash` guards against overwriting other edits |
| `create_page` | A page in the library's theme from Markdown (`##` headings become sections), with the kit copied from the newest page the app made |
| `edit_note` | Exact find-and-replace edits; each `find` must appear once |
| `set_section` | Add a section, or replace the one with that heading |
| `capture` | Append a timestamped line to `Journal/YYYY-MM-DD.md` |
| `note_links` | Links, backlinks and related notes (linked, two hops away, shared tags, same folder) |
| `share_note`, `unshare_note`, `list_shares` | Read-only links anyone can open |
| `create_project`, `list_projects`, `set_project_status` | Projects in `Projects/`, each with a notes folder; active, paused or done |
| `tag_note` | Add or remove tags without editing the file |
| `delete_note` | Move to the trash |
| `list_comments`, `add_comment`, `reply_to_comment`, `resolve_comment` | Comment threads |

Links count both `[[Note Title]]` wikilinks (matched by title or file name, preferring the same folder) and relative `href`s. Share links are `GET /s/<token>`: the note with a sandboxing Content-Security-Policy and `noindex`, plus files in the note folder's `Attachments/`. Tokens live in the data folder's `.shares.json`, which is never synced. Set `PUBLIC_URL` (like `https://notes.example.com`) so links use your public address instead of the request's host.

```bash
claude mcp add --transport http html-notes http://localhost:8787/mcp --header "Authorization: Bearer $NOTES_TOKEN"
```

Hermes takes the same URL and header in `~/.hermes/config.yaml`:

```yaml
mcp_servers:
  leaf_notes:
    url: http://localhost:8787/mcp
    headers:
      Authorization: Bearer <token>
```

## Web view

A read-only browser view of the whole library at `/`: folder tree with subpages, search, and notes rendered as they look in the app.

| Route | |
|---|---|
| `GET /` | The web view, or the sign-in page |
| `POST /login`, `POST /logout` | Sign in with `password`, or sign out |
| `GET /web/notes.json` | Notes with titles, tags and folders |
| `GET /web/search.json?q=` | Search |
| `GET /view/<key>/<path>` | A note or attachment; `<key>` is the sign-in key. HTML is sent with a sandboxing Content-Security-Policy |

The web view asks for a password: `WEB_PASSWORD` if set, otherwise the token. A sign-in lasts 30 days, and changing the password signs everyone out. After 10 wrong tries from one address, sign-in is blocked for 15 minutes. Dot paths (like `.token`) are never served.

## Docker

```bash
cd server
docker compose up -d
docker compose exec notes cat /data/.token
```

Update with `git pull`, then `docker compose build --pull && docker compose up -d`. Notes live in the `notes-data` volume; switch the volume to `./data:/data` to keep them in a visible folder (it must be writable by uid 1000).
