# HTML Notes server

A small self-hosted alternative to iCloud Drive or Dropbox for HTML Notes. The app keeps a full copy of the library on each device, so notes still work offline, and syncs that copy with this server whenever it can reach it.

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
| `WEB_UI` | `on` | Set to `off` to turn off the web view. |

## Web view

Open `http://<host>:8787/` in a browser to browse the whole library: a folder tree with subpages under their page, search, and each note rendered as it looks in the app. It is read-only and checks for changes every 10 seconds.

The web view has **no password**. Anyone who can reach the port can read every note, so keep the server on your home network or behind a VPN like Tailscale, never forward port 8787 to the internet, and don't keep work or company data in it. Set `WEB_UI=off` to turn it off. The API and MCP always need the token, and files starting with `.` (like `.token`) are never served.

| Route | |
|---|---|
| `GET /` | The web view |
| `GET /web/notes.json` | Notes with titles, tags and folders |
| `GET /web/search.json?q=` | Search |
| `GET /view/<path>` | A note or attachment. HTML is sent with a sandboxing Content-Security-Policy. |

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
| `library_overview` | Counts, folders, tags, collections, pinned and recent notes. A good first call. |
| `search_notes` | Full-text search with the app's filters: `#tag`, `tag:x`, `in:folder`, `type:html\|md`. |
| `list_notes` | Notes in a folder, with a tag, or of a type, newest first. |
| `read_note` | A note's source, title, tags, and hash. |
| `write_note` | Creates or replaces a note. Pass `expected_hash` from `read_note` so it won't overwrite edits from another device. |
| `delete_note` | Moves a note to the server's trash. |
| `list_comments` | Comment threads on a note, or every open thread in the library. |
| `add_comment` | Starts a thread on a quoted passage of a note. |
| `reply_to_comment` | Replies in a thread. |
| `resolve_comment` | Resolves or reopens a thread. |

Add it to Claude Code:

```bash
claude mcp add --transport http html-notes http://localhost:8787/mcp --header "Authorization: Bearer $NOTES_TOKEN"
```

Other MCP clients take the same URL and header.

## Test

```bash
npm test
```
