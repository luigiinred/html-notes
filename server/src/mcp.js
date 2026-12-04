import { randomUUID } from "node:crypto";
import { cleanPath } from "./store.js";
import { METADATA_PATH, normalizeTag, noteType, parseNote } from "./notes.js";
import { applyEdits, buildPage, kitFrom, markProject, setSection } from "./pages.js";

export const PROTOCOL_VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

const INSTRUCTIONS = `This is the user's Leaf Notes library: a folder of notes they read in the Leaf Notes app on Mac and iPhone.
- Notes are .html (dashboards; full JavaScript and CDN scripts run), .md (Markdown notes), with .txt treated as Markdown. Folders are path prefixes.
- Start with library_overview, then search_notes or list_notes to find context, and read_note for full content.
- Treat the library as the user's second brain. Before answering from memory, search it; when you learn something worth keeping, save it: capture for quick facts and logs (they land in today's Journal note), create_page for anything with structure.
- Link related notes with [[Note Title]] in Markdown. note_links shows a note's links, backlinks and related notes, so you can follow context the way the user does.
- create_page makes a page in the library's own theme from Markdown. To change a page, prefer edit_note (exact find and replace) or set_section (add or replace one ## section) over rewriting it with write_note.
- To build a dashboard with custom HTML, call write_note. Give HTML a <title> and tags via <meta name="tags" content="a, b">; give Markdown a first "# Heading" and tags via #hashtags or "tags: [a, b]" front matter.
- Read a note before overwriting it, and pass its hash as expected_hash so you don't clobber edits made on another device.
- share_note returns a read-only link anyone can open; only share when the user asks, and unshare_note turns the link off.
- Projects are pages in Projects/ marked as projects, with their notes in a folder of the same name (Projects/Garden.html keeps its notes in Projects/Garden/). Use create_project for ongoing work, put its notes there with create_page, and keep its status current with set_project_status.
- Tags are a light layer for organizing and finding notes across folders. Use tag_note with a few short lowercase tags, reuse tags from library_overview before inventing new ones, and search with #tag.
- People leave comments on text and images in notes. Use list_comments to see open threads, reply_to_comment to answer, and resolve_comment once a request is done.`;

const STATUSES = ["active", "paused", "done"];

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
    description: "Ranked full-text search across titles, tags, folders, and note text, returning the best-matching section of each note. Supports filters: #tag or tag:x, in:folder, type:html|md, is:project.",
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
    description: "Returns a note's full source with its title, tags, hash, links and backlinks. For HTML dashboards the source includes scripts and styles. Pass section to get just that heading's text.",
    inputSchema: { type: "object", properties: { path: pathProperty, section: { type: "string", description: "A heading from the note; returns that section's text instead of the source." } }, required: ["path"] },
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
    name: "create_page",
    title: "Create page",
    description: "Creates an HTML page in the library's theme from Markdown: ## headings become sections; lists, task lists, links, images and code work. Returns the new path.",
    inputSchema: {
      type: "object",
      properties: {
        title: { type: "string" },
        content: { type: "string", description: "Markdown body." },
        folder: { type: "string", description: "Folder path, like \"Projects/Garden\". Created if missing; omit for the top level." },
        summary: { type: "string", description: "One line shown under the title." },
        tags: { type: "array", items: { type: "string" } },
      },
      required: ["title", "content"],
    },
    annotations: { destructiveHint: false },
  },
  {
    name: "edit_note",
    title: "Edit note",
    description: "Changes part of a note with exact find-and-replace edits, applied in order. Each find must appear exactly once in the note's current source.",
    inputSchema: {
      type: "object",
      properties: {
        path: pathProperty,
        edits: { type: "array", items: { type: "object", properties: { find: { type: "string" }, replace: { type: "string" } }, required: ["find", "replace"] }, minItems: 1 },
        expected_hash: { type: "string" },
      },
      required: ["path", "edits"],
    },
    annotations: { destructiveHint: false },
  },
  {
    name: "set_section",
    title: "Add or replace section",
    description: "Adds a section with a heading to a note, or replaces the section that already has that heading. Content is Markdown.",
    inputSchema: {
      type: "object",
      properties: { path: pathProperty, heading: { type: "string" }, content: { type: "string" } },
      required: ["path", "heading", "content"],
    },
    annotations: { destructiveHint: false, idempotentHint: true },
  },
  {
    name: "capture",
    title: "Capture to journal",
    description: "Appends a timestamped line to today's Journal note (Journal/YYYY-MM-DD.md), creating it if needed. Use it for facts, decisions and logs worth remembering.",
    inputSchema: { type: "object", properties: { text: { type: "string" }, date: { type: "string", description: "YYYY-MM-DD; defaults to today on the server." } }, required: ["text"] },
    annotations: { destructiveHint: false },
  },
  {
    name: "note_links",
    title: "Links and related notes",
    description: "A note's outgoing links, backlinks, and related notes (linked, linked through a neighbor, shared tags, same folder).",
    inputSchema: { type: "object", properties: { path: pathProperty, limit: { type: "integer", minimum: 1, maximum: 50, default: 10 } }, required: ["path"] },
    annotations: { readOnlyHint: true },
  },
  {
    name: "share_note",
    title: "Share note",
    description: "Returns a read-only link to a note that anyone with the link can open, reusing the note's existing link. Only share when the user asks.",
    inputSchema: { type: "object", properties: { path: pathProperty }, required: ["path"] },
    annotations: { destructiveHint: false, idempotentHint: true, openWorldHint: true },
  },
  {
    name: "unshare_note",
    title: "Stop sharing note",
    description: "Turns off a note's share link.",
    inputSchema: { type: "object", properties: { path: pathProperty }, required: ["path"] },
    annotations: { idempotentHint: true },
  },
  {
    name: "list_shares",
    title: "List shared notes",
    description: "Lists notes that have a share link, with their links.",
    inputSchema: { type: "object", properties: {} },
    annotations: { readOnlyHint: true },
  },
  {
    name: "create_project",
    title: "Create project",
    description: "Creates a project: a page in Projects/ marked as a project, plus the folder its notes go in. Returns the page path and that folder.",
    inputSchema: {
      type: "object",
      properties: {
        name: { type: "string" },
        summary: { type: "string", description: "One line on the goal." },
        content: { type: "string", description: "Markdown body, like ## Goals and ## Next steps." },
        status: { type: "string", enum: STATUSES, default: "active" },
        tags: { type: "array", items: { type: "string" } },
      },
      required: ["name"],
    },
    annotations: { destructiveHint: false },
  },
  {
    name: "list_projects",
    title: "List projects",
    description: "Lists projects with their status, folder, note count and last edit, active ones first.",
    inputSchema: { type: "object", properties: { status: { type: "string", enum: STATUSES } } },
    annotations: { readOnlyHint: true },
  },
  {
    name: "set_project_status",
    title: "Set project status",
    description: "Marks a project active, paused or done. Also turns an existing HTML page into a project.",
    inputSchema: { type: "object", properties: { path: pathProperty, status: { type: "string", enum: STATUSES } }, required: ["path", "status"] },
    annotations: { idempotentHint: true },
  },
  {
    name: "tag_note",
    title: "Tag note",
    description: "Adds or removes tags on a note without editing its file. Tags written in the note itself (meta tags, #hashtags) can only be removed by editing the note.",
    inputSchema: {
      type: "object",
      properties: { path: pathProperty, add: { type: "array", items: { type: "string" } }, remove: { type: "array", items: { type: "string" } } },
      required: ["path"],
    },
    annotations: { idempotentHint: true },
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

const summary = (note) => ({ path: note.path, title: note.title, type: note.type, folder: note.folder, tags: note.tags, pinned: note.pinned, collections: note.collections, modified: note.modified, ...(note.project ? { project: note.project } : {}) });

const projectFolder = (path) => path.replace(/\.[^./]+$/, "");

function projectSummaries(notes) {
  return notes.filter((note) => note.project).map((note) => {
    const folder = projectFolder(note.path);
    const inside = notes.filter((other) => other.folder === folder || other.folder.startsWith(folder + "/"));
    const modified = [note, ...inside].map((other) => other.modified).sort().at(-1);
    return { path: note.path, title: note.title, status: note.project, folder, notes: inside.length, tags: note.tags, modified };
  }).sort((a, b) => STATUSES.indexOf(a.status) - STATUSES.indexOf(b.status) || b.modified.localeCompare(a.modified));
}

function status(raw) {
  const value = String(raw ?? "active").trim().toLowerCase();
  if (!STATUSES.includes(value)) throw new ToolError("Use active, paused or done.");
  return value;
}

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

const fileName = (title) => String(title).replace(/[\/\\:*?"<>|\u0000-\u001f]/g, "-").replace(/\s+/g, " ").trim().slice(0, 120) || "Untitled";

async function freePath(store, folder, title, extension) {
  const base = (folder ? folder + "/" : "") + fileName(title);
  for (let n = 1; n < 1000; n++) {
    const candidate = `${base}${n === 1 ? "" : ` ${n}`}.${extension}`;
    if (!(await store.current(candidate))) return candidate;
  }
  throw new ToolError("Too many notes with that title.");
}

/** The kit from the most recently edited page the app made, so server pages match the library. */
async function libraryKit(store, notes) {
  for (const note of [...notes].filter((n) => n.type === "html").sort((a, b) => b.modified.localeCompare(a.modified)).slice(0, 25)) {
    const kit = kitFrom((await store.read(note.path)).toString("utf8"));
    if (kit) return kit;
  }
  return null;
}

async function writeExisting(store, path, change, expected) {
  const current = await store.current(path);
  if (!current) throw new ToolError(`No note at ${path}.`);
  if (expected !== undefined && expected !== current.hash) throw new ToolError(`The note changed since you read it (hash ${current.hash}). Read it again first.`);
  const next = change((await store.read(path)).toString("utf8"));
  const result = await store.write(path, Buffer.from(next, "utf8"), current.hash);
  if (result.conflict) throw new ToolError("The note changed while editing. Try again.");
  return result.current;
}

export async function callTool(name, args, { store, index, shares, publicBase = "" }) {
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
        projects: projectSummaries(notes).filter((project) => project.status !== "done").map(({ path, title, status, notes }) => ({ path, title, status, notes })),
        recent: [...notes].sort((a, b) => b.modified.localeCompare(a.modified)).slice(0, 10).map(summary),
      });
    }
    case "search_notes": {
      const limit = Math.min(Number(args.limit ?? 20), 100);
      const results = (await index.search(String(args.query ?? ""))).slice(0, limit);
      return textResult({ results: results.map(({ note, snippet, section }) => ({ ...summary(note), section, snippet })) });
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
      const notes = await index.notes();
      const note = notes.find((candidate) => candidate.path === path);
      const graph = index.graph(notes);
      const context = { ...summary(note), hash: current.hash, links: graph.outgoing.get(path) ?? [], backlinks: graph.backlinks.get(path) ?? [], sections: note.sections.map((section) => section.heading).filter(Boolean) };
      if (args.section) {
        const wanted = String(args.section).trim().toLowerCase();
        const section = note.sections.find((candidate) => candidate.heading.toLowerCase() === wanted) ?? note.sections.find((candidate) => candidate.heading.toLowerCase().includes(wanted));
        if (!section) throw new ToolError(`No section "${args.section}". Sections: ${context.sections.join(", ") || "none"}.`);
        return textResult({ ...context, section: section.heading, text: section.text });
      }
      return textResult({ ...context, content: (await store.read(path)).toString("utf8") });
    }
    case "create_page": {
      const title = String(args.title ?? "").trim();
      if (!title) throw new ToolError("title can't be empty.");
      const folder = args.folder ? cleanPath(String(args.folder)) : "";
      if (folder.startsWith(".")) throw new ToolError("Use a folder inside the library.");
      const path = await freePath(store, folder, title, "html");
      const tags = Array.isArray(args.tags) ? args.tags.map(String).filter(Boolean) : [];
      const html = buildPage({ title, summary: String(args.summary ?? ""), markdown: String(args.content ?? ""), tags, kit: await libraryKit(store, await index.notes()) });
      const result = await store.write(path, Buffer.from(html, "utf8"), "");
      return textResult({ path, hash: result.current.hash, size: result.current.size });
    }
    case "edit_note": {
      const path = notePath(args.path);
      const edits = Array.isArray(args.edits) ? args.edits : [];
      if (!edits.length) throw new ToolError("Give at least one edit.");
      const current = await writeExisting(store, path, (source) => {
        try { return applyEdits(source, edits); } catch (error) { throw new ToolError(error.message); }
      }, args.expected_hash === undefined ? undefined : String(args.expected_hash));
      return textResult({ path, hash: current.hash, size: current.size, edits: edits.length });
    }
    case "set_section": {
      const path = notePath(args.path);
      const heading = String(args.heading ?? "").trim();
      if (!heading) throw new ToolError("heading can't be empty.");
      const current = await writeExisting(store, path, (source) => setSection(source, noteType(path), heading, String(args.content ?? "")));
      return textResult({ path, heading, hash: current.hash });
    }
    case "capture": {
      const text = String(args.text ?? "").trim();
      if (!text) throw new ToolError("text can't be empty.");
      const day = /^\d{4}-\d{2}-\d{2}$/.test(String(args.date ?? "")) ? String(args.date) : new Date().toISOString().slice(0, 10);
      const path = `Journal/${day}.md`;
      const time = new Date().toISOString().slice(11, 16);
      const line = `- ${time} ${text.replace(/\s*\n\s*/g, " ")}`;
      for (let attempt = 0; attempt < 5; attempt++) {
        const current = await store.current(path);
        const source = current ? (await store.read(path)).toString("utf8") : `# ${day}\n\n#journal\n\n`;
        const result = await store.write(path, Buffer.from(source.replace(/\s*$/, "\n") + line + "\n", "utf8"), current?.hash ?? "");
        if (!result.conflict) return textResult({ path, added: line });
      }
      throw new ToolError("The journal kept changing; try again.");
    }
    case "note_links": {
      const path = notePath(args.path);
      const notes = await index.notes();
      if (!notes.some((note) => note.path === path)) throw new ToolError(`No note at ${path}.`);
      const graph = index.graph(notes);
      const titles = new Map(notes.map((note) => [note.path, note.title]));
      const describe = (paths) => paths.map((p) => ({ path: p, title: titles.get(p) }));
      const limit = Math.min(Number(args.limit ?? 10), 50);
      return textResult({
        path,
        links: describe(graph.outgoing.get(path) ?? []),
        backlinks: describe(graph.backlinks.get(path) ?? []),
        related: index.related(path, notes, graph).slice(0, limit).map((entry) => ({ ...entry, title: titles.get(entry.path) })),
      });
    }
    case "share_note": {
      const path = notePath(args.path);
      if (!(await store.current(path))) throw new ToolError(`No note at ${path}.`);
      const link = await shares.share(path);
      return textResult({ path, url: `${publicBase}/s/${link.token}`, created: link.created });
    }
    case "unshare_note": {
      const path = notePath(args.path);
      return textResult({ path, unshared: await shares.unshare(path) });
    }
    case "create_project": {
      const name = String(args.name ?? "").trim();
      if (!name) throw new ToolError("name can't be empty.");
      const wanted = status(args.status);
      const path = await freePath(store, "Projects", name, "html");
      const tags = Array.isArray(args.tags) ? args.tags.map(String).filter(Boolean) : [];
      const page = buildPage({ title: name, summary: String(args.summary ?? ""), markdown: String(args.content ?? ""), tags, kit: await libraryKit(store, await index.notes()) });
      const result = await store.write(path, Buffer.from(markProject(page, wanted), "utf8"), "");
      return textResult({ path, folder: projectFolder(path), status: wanted, hash: result.current.hash });
    }
    case "list_projects": {
      const projects = projectSummaries(await index.notes()).filter((project) => !args.status || project.status === args.status);
      return textResult({ projects });
    }
    case "set_project_status": {
      const path = notePath(args.path);
      if (noteType(path) !== "html") throw new ToolError("Only HTML pages can be projects.");
      const wanted = status(args.status);
      const current = await writeExisting(store, path, (source) => markProject(source, wanted));
      return textResult({ path, status: wanted, hash: current.hash });
    }
    case "tag_note": {
      const path = notePath(args.path);
      if (!(await store.current(path))) throw new ToolError(`No note at ${path}.`);
      const list = (value) => (Array.isArray(value) ? value : value ? [value] : []).map((tag) => normalizeTag(String(tag))).filter(Boolean);
      const add = list(args.add);
      const remove = new Set(list(args.remove));
      const fileTags = parseNote(path, (await store.read(path)).toString("utf8")).tags;
      const tags = await changeMetadata(store, (metadata) => {
        metadata.notes ??= {};
        const meta = (metadata.notes[path] ??= { tags: [], pinned: false, collectionIDs: [] });
        meta.tags = [...new Set([...(meta.tags ?? []), ...add])].filter((tag) => !remove.has(tag) && !fileTags.includes(tag));
        return [...new Set([...fileTags, ...meta.tags])];
      });
      const stuck = [...remove].filter((tag) => fileTags.includes(tag));
      return textResult({ path, tags, ...(stuck.length ? { note: `${stuck.map((tag) => "#" + tag).join(", ")} is written in the note itself; edit the note to remove it.` } : {}) });
    }
    case "list_shares": {
      return textResult({ shares: (await shares.list()).map((link) => ({ path: link.path, url: `${publicBase}/s/${link.token}`, created: link.created })) });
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
