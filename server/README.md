# Leaf Notes server

A small self-hosted alternative to iCloud Drive or Dropbox for Leaf Notes. The app keeps a full copy of the library on each device, so notes still work offline, and syncs that copy with this server whenever it can reach it.

It has no dependencies beyond Node 22 or later. Notes are stored as plain files under `DATA_DIR`, so you can back them up or edit them directly.

## Run it

```bash
docker compose up -d
docker compose exec notes cat /data/.token   # the token to enter in the app
```

To update after pulling new code: `docker compose build --pull && docker compose up -d`.

Notes are kept in the `notes-data` Docker volume. To keep them in a folder you can see instead, switch the volume in `docker-compose.yml` to `./data:/data`.

Or without Docker:

```bash
DATA_DIR=~/notes-data npm start
```

In the app, open **Settings › Sync Server**, enter `http://<your-mac-or-nas>:8787` and the token, then tap **Connect**. Put the server behind HTTPS (for example Tailscale Serve or a reverse proxy) before exposing it beyond your home network.

| Variable | Default | |
|---|---|---|
| `PORT` | `8787` | |
| `HOST` | `0.0.0.0` | |
| `DATA_DIR` | `./data` | Where notes live. Deleted files go to `DATA_DIR/.trash`. |
| `NOTES_TOKEN` | generated | Saved to `DATA_DIR/.token` when generated. |
| `WEB_PASSWORD` | the token | Password for the web view. |
| `WEB_UI` | `on` | Set to `off` to turn off the web view. |

## Web view

Open `http://<host>:8787/` in a browser to browse the whole library: a folder tree with subpages under their page, search, and each note rendered as it looks in the app. It is read-only and checks for changes every 10 seconds.

The web view asks for a password: `WEB_PASSWORD` if set, otherwise the token. A sign-in lasts 30 days, and changing the password signs everyone out. After 10 wrong tries from one address, sign-in is blocked for 15 minutes. The server speaks plain HTTP, so reach it from outside your network through a VPN like Tailscale or an HTTPS reverse proxy. Set `WEB_UI=off` to turn the web view off. The API and MCP always need the token, and files starting with `.` (like `.token`) are never served.

| Route | |
|---|---|
| `GET /` | The web view, or the sign-in page |
| `POST /login`, `POST /logout` | Sign in with `password`, or sign out |
| `GET /web/notes.json` | Notes with titles, tags and folders |
| `GET /web/search.json?q=` | Search |
| `GET /view/<key>/<path>` | A note or attachment. `<key>` is the sign-in key, so sandboxed notes can load their attachments. HTML is sent with a sandboxing Content-Security-Policy. |

## API

All routes except `/api/health` need `Authorization: Bearer <token>`.

| Route | |
|---|---|
| `GET /api/health` | `{ ok: true }` |
| `GET /api/manifest` | `{ files: [{ path, size, modified, hash }] }`, where `hash` is SHA-256 |
| `GET /api/files/<path>` | The file |
| `PUT /api/files/<path>` | Writes the body. With `If-Match: <hash>` it fails with 409 if the file changed; `If-Match: ""` means the file must not exist yet. |
| `DELETE /api/files/<path>` | Moves the file to the trash. Takes `If-Match` like `PUT`. |

Agents can publish straight to the server:

```bash
curl -X PUT --data-binary @dashboard.html -H "Authorization: Bearer $NOTES_TOKEN" \
  "http://localhost:8787/api/files/Dashboards/Weekly%20Metrics.html"
```

## MCP

`POST /mcp` is an MCP server (Streamable HTTP, JSON responses) over the same library, so an agent can find context and publish notes. It needs the same token.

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

Agents told to use the library as a second brain search it before answering, `capture` what they learn, and link notes with `[[wikilinks]]`; the server's MCP instructions say so.

## Test

```bash
npm test
```
