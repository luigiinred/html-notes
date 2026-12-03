# HTML Notes server

A small self-hosted alternative to iCloud Drive or Dropbox for HTML Notes. The app keeps a full copy of the library on each device, so notes still work offline, and syncs that copy with this server whenever it can reach it.

It has no dependencies beyond Node 22 or later. Notes are stored as plain files under `DATA_DIR`, so you can back them up or edit them directly.

## Run it

```bash
docker compose up -d
docker compose logs notes        # shows the generated token
```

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
