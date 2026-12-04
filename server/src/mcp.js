import { randomUUID } from "node:crypto";
import { cleanPath } from "./store.js";
import { METADATA_PATH, noteType } from "./notes.js";

export const PROTOCOL_VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

const INSTRUCTIONS = `This is the user's Leaf Notes library: a folder of notes they read in the Leaf Notes app on Mac and iPhone.
- Notes are .html (dashboards; full JavaScript and CDN scripts run), .md (Markdown notes), with .txt treated as Markdown. Folders are path prefixes.
- Start with library_overview, then search_notes or list_notes to find context, and read_note for full content.
- To publish a dashboard or note, call write_note. Give HTML a <title> and tags via <meta name="tags" content="a, b">; give Markdown a first "# Heading" and tags via #hashtags or "tags: [a, b]" front matter.
- Read a note before overwriting it, and pass its hash as expected_hash so you don't clobber edits made on another device.
- People leave comments on text and images in notes. Use list_comments to see open threads, reply_to_comment to answer, and resolve_comment once a request is done.`;

const pathProperty = { type: "string", description: "Path inside the library, like \"Dashboards/Weekly Metrics.html\"." };

export const TOOLS = [
  {
    name: "library_overview",
    title: "Library overview",
    description: "Counts, folders, tags, collections, and the most recently edited notes. Call this first to get oriented.",
    inputSchema: { type: "object", properties: {} },
    annotations: { readOnlyHint: true },
  },
  {
    name: "search_notes",
    title: "Search notes",
    description: "Full-text search across titles, tags, folders, and note text. Supports filters: #tag or tag:x, in:folder, type:html|md.",
    inputSchema: {
      type: "object",
      properties: { query: { type: "string" }, limit: { type: "integer", minimum: 1, maximum: 100, default: 20 } },
      required: ["query"],
    },
    annotations: { readOnlyHint: true },
  },
  {
    name: "list_notes",
    title: "List notes",
    description: "Lists notes, newest first, optionally narrowed to a folder (including subfolders), a tag, or a type.",
    inputSchema: {
      type: "object",
      properties: {
        folder: { type: "string" },
        tag: { type: "string" },
        type: { type: "string", enum: ["html", "markdown"] },
        limit: { type: "integer", minimum: 1, maximum: 500, default: 50 },
      },
    },
    annotations: { readOnlyHint: true },
  },
  {
    name: "read_note",
    title: "Read note",
    description: "Returns a note's full source with its title, tags, and hash. For HTML dashboards the source includes scripts and styles.",
    inputSchema: { type: "object", properties: { path: pathProperty }, required: ["path"] },
    annotations: { readOnlyHint: true },
  },
  {
    name: "write_note",
    title: "Create or update note",
    description: "Creates or replaces a .html or .md note. Parent folders are created as needed. Pass expected_hash from read_note to update safely, or an empty string to require that the note doesn't exist yet.",
    inputSchema: {
      type: "object",
      properties: { path: pathProperty, content: { type: "string" }, expected_hash: { type: "string" } },
      required: ["path", "content"],
    },
    annotations: { destructiveHint: false, idempotentHint: true },
  },
  {
    name: "delete_note",
    title: "Delete note",
    description: "Moves a note to the server's trash. Synced devices remove it on their next sync.",
    inputSchema: { type: "object", properties: { path: pathProperty, expected_hash: { type: "string" } }, required: ["path"] },
    annotations: { destructiveHint: true },
  },
  {
    name: "list_comments",
    title: "List comments",
    description: "Lists comment threads with their ids, the quoted text or image they're on, and every reply. Open threads only unless include_resolved is true.",
    inputSchema: { type: "object", properties: { path: pathProperty, include_resolved: { type: "boolean", default: false } } },
    annotations: { readOnlyHint: true },
  },
  {
    name: "add_comment",
    title: "Add comment",
    description: "Starts a comment thread on a note, pinned to an exact quote from the note's visible text.",
    inputSchema: {
      type: "object",
      properties: { path: pathProperty, quote: { type: "string", description: "Text copied exactly from the rendered note." }, text: { type: "string" } },
      required: ["path", "quote", "text"],
    },
    annotations: { destructiveHint: false },
  },
  {
    name: "reply_to_comment",
    title: "Reply to comment",
    description: "Adds a reply to a comment thread, reopening it if it was resolved.",
    inputSchema: { type: "object", properties: { id: { type: "string" }, text: { type: "string" } }, required: ["id", "text"] },
    annotations: { destructiveHint: false },
  },
  {
    name: "resolve_comment",
    title: "Resolve comment",
    description: "Marks a comment thread resolved, or reopens it with resolved: false.",
    inputSchema: { type: "object", properties: { id: { type: "string" }, resolved: { type: "boolean", default: true } }, required: ["id"] },
    annotations: { idempotentHint: true },
  },
];

const AGENT = "Agent";

/** Matches Swift's `.iso8601` coding, which has no fractional seconds. */
const now = () => new Date().toISOString().replace(/\.\d{3}Z$/, "Z");

const message = (text) => ({ id: randomUUID().toUpperCase(), author: AGENT, isAgent: true, text, date: now() });

const threadSummary = (path, comment) => ({
  id: comment.id,
  path,
  target: comment.target,
  quote: comment.quote,
  resolved: comment.resolved,
  messages: comment.messages.map(({ author, isAgent, text, date }) => ({ author, isAgent, text, date })),
});

/** Reads, changes, and writes library.json, retrying if a device synced it in between. */
async function changeMetadata(store, change) {
  for (let attempt = 0; attempt < 5; attempt++) {
    const current = await store.current(METADATA_PATH);
    const metadata = current ? JSON.parse((await store.read(METADATA_PATH)).toString("utf8")) : { version: 1, notes: {}, collections: [] };
    metadata.comments ??= {};
    const result = change(metadata);
    const data = Buffer.from(JSON.stringify(metadata, null, 2));
    const written = await store.write(METADATA_PATH, data, current?.hash ?? "");
    if (!written.conflict) return result;
  }
  throw new ToolError("The library kept changing; try again.");
}

function findThread(metadata, id) {
  const wanted = String(id ?? "").toUpperCase();
  for (const [path, comments] of Object.entries(metadata.comments ?? {})) {
    const comment = comments.find((candidate) => String(candidate.id).toUpperCase() === wanted);
    if (comment) return { path, comment };
  }
  throw new ToolError(`No comment with id ${id}.`);
}

const summary = (note) => ({ path: note.path, title: note.title, type: note.type, folder: note.folder, tags: note.tags, pinned: note.pinned, collections: note.collections, modified: note.modified });

function textResult(value, isError = false) {
  const text = typeof value === "string" ? value : JSON.stringify(value, null, 2);
  return { content: [{ type: "text", text }], ...(typeof value === "object" && !isError ? { structuredContent: value } : {}), isError };
}

function notePath(raw) {
  const path = cleanPath(String(raw ?? ""));
  if (path === METADATA_PATH || !noteType(path)) throw new ToolError("Path must end in .html, .md, or .txt.");
  return path;
}

class ToolError extends Error {}

export async function callTool(name, args, { store, index }) {
  switch (name) {
    case "library_overview": {
      const notes = await index.notes();
      const tags = {};
      const folders = {};
      for (const note of notes) {
        for (const tag of note.tags) tags[tag] = (tags[tag] ?? 0) + 1;
        if (note.folder) folders[note.folder] = (folders[note.folder] ?? 0) + 1;
      }
      const metadata = await index.metadata();
      return textResult({
        notes: notes.length,
        byType: Object.fromEntries(["html", "markdown"].map((type) => [type, notes.filter((note) => note.type === type).length])),
        folders,
        tags,
        collections: (metadata.collections ?? []).map((collection) => collection.name),
        pinned: notes.filter((note) => note.pinned).map(summary),
        recent: [...notes].sort((a, b) => b.modified.localeCompare(a.modified)).slice(0, 10).map(summary),
      });
    }
    case "search_notes": {
      const limit = Math.min(Number(args.limit ?? 20), 100);
      const results = (await index.search(String(args.query ?? ""))).slice(0, limit);
      return textResult({ results: results.map(({ note, snippet }) => ({ ...summary(note), snippet })) });
    }
    case "list_notes": {
      const limit = Math.min(Number(args.limit ?? 50), 500);
      const tag = args.tag ? String(args.tag).replace(/^#/, "").toLowerCase() : null;
      const folder = args.folder ? cleanPath(String(args.folder)) : null;
      const notes = (await index.notes())
        .filter((note) => !folder || note.folder === folder || note.folder.startsWith(folder + "/"))
        .filter((note) => !tag || note.tags.includes(tag))
        .filter((note) => !args.type || note.type === args.type)
        .sort((a, b) => b.modified.localeCompare(a.modified));
      return textResult({ total: notes.length, notes: notes.slice(0, limit).map(summary) });
    }
    case "read_note": {
      const path = notePath(args.path);
      const current = await store.current(path);
      if (!current) throw new ToolError(`No note at ${path}.`);
      const note = (await index.notes()).find((candidate) => candidate.path === path);
      return textResult({ ...summary(note), hash: current.hash, content: (await store.read(path)).toString("utf8") });
    }
    case "write_note": {
      const path = notePath(args.path);
      const expected = args.expected_hash === undefined ? undefined : String(args.expected_hash);
      const result = await store.write(path, Buffer.from(String(args.content ?? ""), "utf8"), expected);
      if (result.conflict) {
        throw new ToolError(result.current ? `The note changed since you read it (hash ${result.current.hash}). Read it again before writing.` : "The note doesn't exist; omit expected_hash to create it.");
      }
      return textResult({ path, hash: result.current.hash, size: result.current.size });
    }
    case "delete_note": {
      const path = notePath(args.path);
      const result = await store.remove(path, args.expected_hash === undefined ? undefined : String(args.expected_hash));
      if (result.conflict) throw new ToolError("The note changed since you read it. Read it again before deleting.");
      return textResult({ path, deleted: result.removed });
    }
    case "list_comments": {
      const path = args.path ? notePath(args.path) : null;
      const metadata = await index.metadata();
      const threads = Object.entries(metadata.comments ?? {})
        .filter(([notePath]) => !path || notePath === path)
        .flatMap(([notePath, comments]) => comments.map((comment) => threadSummary(notePath, comment)))
        .filter((thread) => args.include_resolved === true || !thread.resolved);
      return textResult({ comments: threads });
    }
    case "add_comment": {
      const path = notePath(args.path);
      if (!(await store.current(path))) throw new ToolError(`No note at ${path}.`);
      const quote = String(args.quote ?? "").trim();
      if (!quote) throw new ToolError("quote can't be empty.");
      const comment = { id: randomUUID().toUpperCase(), target: "text", quote, prefix: "", suffix: "", messages: [message(String(args.text ?? ""))], resolved: false, created: now() };
      await changeMetadata(store, (metadata) => { (metadata.comments[path] ??= []).push(comment); });
      return textResult(threadSummary(path, comment));
    }
    case "reply_to_comment": {
      const text = String(args.text ?? "").trim();
      if (!text) throw new ToolError("text can't be empty.");
      const thread = await changeMetadata(store, (metadata) => {
        const found = findThread(metadata, args.id);
        found.comment.messages.push(message(text));
        found.comment.resolved = false;
        return threadSummary(found.path, found.comment);
      });
      return textResult(thread);
    }
    case "resolve_comment": {
      const thread = await changeMetadata(store, (metadata) => {
        const found = findThread(metadata, args.id);
        found.comment.resolved = args.resolved !== false;
        return threadSummary(found.path, found.comment);
      });
      return textResult(thread);
    }
    default:
      throw Object.assign(new Error(`Unknown tool: ${name}`), { code: -32602 });
  }
}

/** Handles one JSON-RPC message from MCP's Streamable HTTP transport. Returns null for notifications. */
export async function handleMessage(message, context) {
  const { id, method, params = {} } = message ?? {};
  const reply = (result) => ({ jsonrpc: "2.0", id, result });
  const fail = (code, text) => ({ jsonrpc: "2.0", id: id ?? null, error: { code, message: text } });

  if (message?.jsonrpc !== "2.0" || typeof method !== "string") return fail(-32600, "Invalid request");
  if (id === undefined) return null;

  switch (method) {
    case "initialize": {
      const requested = params.protocolVersion;
      return reply({
        protocolVersion: PROTOCOL_VERSIONS.includes(requested) ? requested : PROTOCOL_VERSIONS[0],
        capabilities: { tools: { listChanged: false } },
        serverInfo: { name: "html-notes", title: "Leaf Notes", version: "1.0.0" },
        instructions: INSTRUCTIONS,
      });
    }
    case "ping":
      return reply({});
    case "tools/list":
      return reply({ tools: TOOLS });
    case "tools/call": {
      try {
        return reply(await callTool(params.name, params.arguments ?? {}, context));
      } catch (error) {
        if (error.code) return fail(error.code, error.message);
        return reply(textResult(error.message ?? "Tool failed", true));
      }
    }
    default:
      return fail(-32601, `Method not found: ${method}`);
  }
}
