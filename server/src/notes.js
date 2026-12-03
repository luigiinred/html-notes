/** Reads titles, tags, and text out of notes the same way the app does, so agents see the same library. */

export const NOTE_TYPES = { html: "html", htm: "html", md: "markdown", markdown: "markdown", txt: "markdown", text: "markdown" };
export const METADATA_PATH = ".htmlnotes/library.json";

export function noteType(path) {
  return NOTE_TYPES[path.split(".").pop()?.toLowerCase() ?? ""] ?? null;
}

const decode = (text) => text
  .replace(/&nbsp;/g, " ").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'")
  .replace(/&#(x?)([0-9a-f]+);/gi, (match, hex, digits) => {
    const code = parseInt(digits, hex ? 16 : 10);
    return Number.isFinite(code) ? String.fromCodePoint(code) : match;
  })
  .replace(/&amp;/g, "&");

const collapse = (text) => text.split(/\s+/).filter(Boolean).join(" ");
const normalizeTag = (tag) => tag.trim().replace(/^["']|["']$/g, "").replace(/^#+/, "").toLowerCase();
const splitTags = (raw) => raw.replace(/^\[|\]$/g, "").split(",").map(normalizeTag).filter(Boolean);
const unique = (items) => [...new Set(items.filter(Boolean))];
const hashtags = (text) => [...text.matchAll(/(?:^|(?<=\s))#([A-Za-z][\w/-]*)/g)].map((match) => normalizeTag(match[1]));

function frontmatter(markdown) {
  const lines = markdown.split("\n");
  if (lines[0]?.trim() !== "---") return { fields: {}, body: markdown };
  const end = lines.findIndex((line, index) => index > 0 && line.trim() === "---");
  if (end < 0) return { fields: {}, body: markdown };
  const fields = {};
  let listKey = null;
  for (const line of lines.slice(1, end)) {
    const trimmed = line.trim();
    if (trimmed.startsWith("- ") && listKey) {
      fields[listKey] = fields[listKey] ? `${fields[listKey]}, ${trimmed.slice(2)}` : trimmed.slice(2);
      continue;
    }
    const colon = trimmed.indexOf(":");
    if (colon < 0) continue;
    const key = trimmed.slice(0, colon).trim().toLowerCase();
    const value = trimmed.slice(colon + 1).trim().replace(/^(["'])(.*)\1$/, "$2");
    fields[key] = value;
    listKey = value === "" ? key : null;
  }
  return { fields, body: lines.slice(end + 1).join("\n") };
}

export function parseNote(path, source) {
  const type = noteType(path);
  const fileName = path.split("/").pop().replace(/\.[^.]+$/, "");
  if (type === "html") {
    const title = source.match(/<title[^>]*>([\s\S]*?)<\/title>/i)?.[1] ?? source.match(/<h1[^>]*>([\s\S]*?)<\/h1>/i)?.[1]?.replace(/<[^>]+>/g, "");
    const tags = [...source.matchAll(/<meta\b[^>]*>/gi)].flatMap(([tag]) => {
      const name = tag.match(/name\s*=\s*["']([^"']*)["']/i)?.[1]?.toLowerCase();
      const content = tag.match(/content\s*=\s*["']([^"']*)["']/i)?.[1];
      return (name === "tags" || name === "keywords") && content ? splitTags(decode(content)) : [];
    });
    const text = source
      .replace(/<head[\s\S]*?<\/head>|<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>|<!--[\s\S]*?-->/gi, " ")
      .replace(/<[^>]+>/g, " ");
    return { type, title: collapse(decode(title ?? "")) || fileName, tags: unique(tags), text: collapse(decode(text)) };
  }
  if (type === "markdown") {
    const { fields, body } = frontmatter(source);
    const heading = body.split("\n").find((line) => line.trim())?.trim();
    const title = fields.title || (heading?.startsWith("# ") ? heading.slice(2).replace(/#+$/, "").trim() : "") || fileName;
    const tags = unique([...(fields.tags ? splitTags(fields.tags) : []), ...hashtags(body)]);
    return { type, title, tags, text: collapse(body.replace(/[#>*_`~[\]|]|!\[|\]\([^)]*\)/g, " ")) };
  }
}

/** Builds a searchable view of the library on top of a `Store`. */
export class NoteIndex {
  constructor(store) {
    this.store = store;
    this.cache = new Map();
  }

  async metadata() {
    try {
      return JSON.parse((await this.store.read(METADATA_PATH)).toString("utf8"));
    } catch {
      return { notes: {}, collections: [] };
    }
  }

  async notes() {
    const [files, metadata] = await Promise.all([this.store.manifest(), this.metadata()]);
    const collections = new Map((metadata.collections ?? []).map((collection) => [collection.id, collection.name]));
    const result = [];
    for (const file of files) {
      if (!noteType(file.path) || file.path.startsWith(".")) continue;
      let parsed = this.cache.get(file.path);
      if (parsed?.hash !== file.hash) {
        parsed = { hash: file.hash, ...parseNote(file.path, (await this.store.read(file.path)).toString("utf8")) };
        this.cache.set(file.path, parsed);
      }
      const meta = metadata.notes?.[file.path] ?? {};
      const folder = file.path.includes("/") ? file.path.slice(0, file.path.lastIndexOf("/")) : "";
      result.push({
        path: file.path,
        title: parsed.title,
        type: parsed.type,
        folder,
        tags: unique([...parsed.tags, ...(meta.tags ?? [])]),
        pinned: Boolean(meta.pinned),
        collections: (meta.collectionIDs ?? []).map((id) => collections.get(id)).filter(Boolean),
        modified: new Date(file.modified).toISOString(),
        size: file.size,
        text: parsed.text,
      });
    }
    return result;
  }

  async search(query, notes) {
    const tokens = query.toLowerCase().split(/\s+/).filter(Boolean);
    const filters = { tags: [], folders: [], types: [] };
    const terms = [];
    for (const token of tokens) {
      if (token.startsWith("#") && token.length > 1) filters.tags.push(normalizeTag(token));
      else if (token.startsWith("tag:") && token.length > 4) filters.tags.push(normalizeTag(token.slice(4)));
      else if (token.startsWith("in:") && token.length > 3) filters.folders.push(token.slice(3));
      else if (token.startsWith("type:")) filters.types.push(NOTE_TYPES[token.slice(5)] ?? token.slice(5));
      else terms.push(token);
    }
    const scored = [];
    for (const note of notes ?? (await this.notes())) {
      if (filters.tags.some((tag) => !note.tags.some((own) => own.startsWith(tag)))) continue;
      if (filters.folders.some((name) => !note.folder.toLowerCase().includes(name))) continue;
      if (filters.types.length && !filters.types.includes(note.type)) continue;
      const title = note.title.toLowerCase();
      const body = note.text.toLowerCase();
      let score = 0;
      let missed = false;
      for (const term of terms) {
        if (title.startsWith(term)) score += 100;
        else if (title.includes(term)) score += 60;
        else if (note.tags.some((tag) => tag.includes(term))) score += 40;
        else if (note.folder.toLowerCase().includes(term)) score += 25;
        else if (body.includes(term)) score += 10;
        else { missed = true; break; }
      }
      if (missed) continue;
      const at = terms.length ? body.indexOf(terms[0]) : -1;
      const snippet = at >= 0 ? note.text.slice(Math.max(0, at - 60), at + 140) : note.text.slice(0, 200);
      scored.push({ note, score: score + (note.pinned ? 5 : 0), snippet });
    }
    return scored.sort((a, b) => b.score - a.score || b.note.modified.localeCompare(a.note.modified));
  }
}
