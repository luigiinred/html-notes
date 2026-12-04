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
export const normalizeTag = (tag) => tag.trim().replace(/^["']|["']$/g, "").replace(/^#+/, "").toLowerCase();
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

const EXTERNAL = /^(?:[a-z][a-z0-9+.-]*:|#|\/\/)/i;
const wikilinks = (text) => [...text.matchAll(/\[\[([^\]|#]+)(?:#[^\]|]*)?(?:\|[^\]]*)?\]\]/g)].map((match) => ({ wiki: match[1].trim() }));

/** Splits visible text into sections at each heading, so search and reads can work a section at a time. */
function htmlSections(body) {
  const sections = [];
  let heading = "";
  let last = 0;
  const strip = (html) => collapse(decode(html.replace(/<[^>]+>/g, " ")));
  for (const match of body.matchAll(/<h([1-6])\b[^>]*>([\s\S]*?)<\/h\1>/gi)) {
    const text = strip(body.slice(last, match.index));
    if (text || heading) sections.push({ heading, text });
    heading = strip(match[2]);
    last = match.index + match[0].length;
  }
  const rest = strip(body.slice(last));
  if (rest || heading) sections.push({ heading, text: rest });
  return sections;
}

function markdownSections(body) {
  const sections = [];
  let current = { heading: "", lines: [] };
  for (const line of body.split("\n")) {
    const heading = line.match(/^#{1,6}\s+(.*?)\s*#*$/);
    if (heading) {
      if (current.heading || current.lines.some((l) => l.trim())) sections.push(current);
      current = { heading: heading[1], lines: [] };
    } else {
      current.lines.push(line);
    }
  }
  if (current.heading || current.lines.some((l) => l.trim())) sections.push(current);
  return sections.map(({ heading, lines }) => ({ heading, text: collapse(lines.join(" ").replace(/[#>*_`~[\]|]|!\[|\]\([^)]*\)/g, " ")) }));
}

export function parseNote(path, source) {
  const type = noteType(path);
  const fileName = path.split("/").pop().replace(/\.[^.]+$/, "");
  if (type === "html") {
    const title = source.match(/<title[^>]*>([\s\S]*?)<\/title>/i)?.[1] ?? source.match(/<h1[^>]*>([\s\S]*?)<\/h1>/i)?.[1]?.replace(/<[^>]+>/g, "");
    const metas = [...source.matchAll(/<meta\b[^>]*>/gi)].map(([tag]) => ({
      name: tag.match(/name\s*=\s*["']([^"']*)["']/i)?.[1]?.toLowerCase(),
      content: decode(tag.match(/content\s*=\s*["']([^"']*)["']/i)?.[1] ?? ""),
    }));
    const tags = metas.flatMap(({ name, content }) => (name === "tags" || name === "keywords") && content ? splitTags(content) : []);
    const meta = (wanted) => metas.find(({ name }) => name === wanted)?.content.trim().toLowerCase();
    const project = meta("htmlnotes-kind") === "project" ? meta("project-status") || "active" : null;
    const body = source.replace(/<head[\s\S]*?<\/head>|<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>|<!--[\s\S]*?-->/gi, " ");
    const text = collapse(decode(body.replace(/<[^>]+>/g, " ")));
    const hrefs = [...body.matchAll(/<a\b[^>]*\bhref\s*=\s*["']([^"']+)["']/gi)].map((match) => decode(match[1])).filter((href) => !EXTERNAL.test(href)).map((href) => ({ href }));
    const wikiTargets = [...body.matchAll(/data-target="([^"]+)"/g)].map((match) => ({ wiki: decode(match[1]) }));
    return { type, title: collapse(decode(title ?? "")) || fileName, tags: unique(tags), project, text, links: [...hrefs, ...wikiTargets, ...wikilinks(text)], sections: htmlSections(body) };
  }
  if (type === "markdown") {
    const { fields, body } = frontmatter(source);
    const heading = body.split("\n").find((line) => line.trim())?.trim();
    const title = fields.title || (heading?.startsWith("# ") ? heading.slice(2).replace(/#+$/, "").trim() : "") || fileName;
    const tags = unique([...(fields.tags ? splitTags(fields.tags) : []), ...hashtags(body)]);
    const hrefs = [...body.matchAll(/(?<!!)\[[^\]]*\]\(([^)\s]+)\)/g)].map((match) => match[1]).filter((href) => !EXTERNAL.test(href)).map((href) => ({ href }));
    const project = String(fields.kind ?? "").toLowerCase() === "project" ? String(fields.status || "active").toLowerCase() : null;
    return { type, title, tags, project, text: collapse(body.replace(/[#>*_`~[\]|]|!\[|\]\([^)]*\)/g, " ")), links: [...hrefs, ...wikilinks(body)], sections: markdownSections(body) };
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
        fileTags: parsed.tags,
        project: parsed.project,
        pinned: Boolean(meta.pinned),
        collections: (meta.collectionIDs ?? []).map((id) => collections.get(id)).filter(Boolean),
        modified: new Date(file.modified).toISOString(),
        size: file.size,
        text: parsed.text,
        links: parsed.links,
        sections: parsed.sections,
      });
    }
    return result;
  }

  /** Resolves each note's links to library paths: `outgoing` and `backlinks` by path. */
  graph(notes) {
    const byPath = new Map(notes.map((note) => [note.path, note]));
    const byName = new Map();
    for (const note of notes) {
      const file = note.path.split("/").pop().replace(/\.[^.]+$/, "").toLowerCase();
      for (const key of new Set([note.title.toLowerCase(), file])) {
        if (!byName.has(key)) byName.set(key, []);
        byName.get(key).push(note);
      }
    }
    const resolve = (note, link) => {
      if (link.wiki) {
        const wanted = link.wiki.toLowerCase().replace(/\.(html?|md|markdown|txt)$/, "");
        const candidates = byName.get(wanted.split("/").pop()) ?? [];
        return (candidates.find((c) => c.folder === note.folder) ?? candidates.find((c) => c.path.toLowerCase().replace(/\.[^.]+$/, "").endsWith(wanted)) ?? candidates[0])?.path;
      }
      let target;
      try { target = decodeURIComponent(link.href.split(/[?#]/)[0]); } catch { return undefined; }
      if (!target) return undefined;
      const parts = (target.startsWith("/") ? [] : note.folder.split("/").filter(Boolean));
      for (const part of target.split("/")) {
        if (part === "..") parts.pop();
        else if (part && part !== ".") parts.push(part);
      }
      const joined = parts.join("/");
      return [joined, `${joined}.html`, `${joined}.md`].find((candidate) => byPath.has(candidate));
    };
    const outgoing = new Map();
    const backlinks = new Map();
    for (const note of notes) {
      const targets = unique((note.links ?? []).map((link) => resolve(note, link)).filter((path) => path && path !== note.path));
      outgoing.set(note.path, targets);
      for (const target of targets) {
        if (!backlinks.has(target)) backlinks.set(target, []);
        backlinks.get(target).push(note.path);
      }
    }
    return { outgoing, backlinks };
  }

  /** Notes that share links, backlinks or tags with this one, strongest first. */
  related(path, notes, graph = this.graph(notes)) {
    const note = notes.find((candidate) => candidate.path === path);
    if (!note) return [];
    const neighbors = new Set([...(graph.outgoing.get(path) ?? []), ...(graph.backlinks.get(path) ?? [])]);
    const scores = new Map();
    const add = (other, points, reason) => {
      if (other === path) return;
      const entry = scores.get(other) ?? { score: 0, reasons: new Set() };
      entry.score += points;
      entry.reasons.add(reason);
      scores.set(other, entry);
    };
    for (const other of neighbors) add(other, 10, "linked");
    for (const neighbor of neighbors) for (const second of [...(graph.outgoing.get(neighbor) ?? []), ...(graph.backlinks.get(neighbor) ?? [])]) add(second, 2, "linked through " + neighbor);
    for (const other of notes) {
      const shared = other.tags.filter((tag) => note.tags.includes(tag));
      if (shared.length) add(other.path, 4 * shared.length, "tags " + shared.join(", "));
      if (other.folder && other.folder === note.folder) add(other.path, 1, "same folder");
    }
    return [...scores.entries()].sort((a, b) => b[1].score - a[1].score).map(([other, { score, reasons }]) => ({ path: other, score, reasons: [...reasons].slice(0, 3) }));
  }

  /** Ranks with BM25 over note sections, plus boosts for title, tag and folder matches. */
  async search(query, notes) {
    const tokens = query.toLowerCase().split(/\s+/).filter(Boolean);
    const filters = { tags: [], folders: [], types: [] };
    const terms = [];
    for (const token of tokens) {
      if (token.startsWith("#") && token.length > 1) filters.tags.push(normalizeTag(token));
      else if (token.startsWith("tag:") && token.length > 4) filters.tags.push(normalizeTag(token.slice(4)));
      else if (token.startsWith("in:") && token.length > 3) filters.folders.push(token.slice(3));
      else if (token.startsWith("type:")) filters.types.push(NOTE_TYPES[token.slice(5)] ?? token.slice(5));
      else if (token === "is:project") filters.project = true;
      else terms.push(token);
    }
    const candidates = (notes ?? (await this.notes())).filter((note) =>
      !filters.tags.some((tag) => !note.tags.some((own) => own.startsWith(tag)))
      && !filters.folders.some((name) => !note.folder.toLowerCase().includes(name))
      && (!filters.types.length || filters.types.includes(note.type))
      && (!filters.project || note.project));

    const sections = candidates.flatMap((note) => (note.sections?.length ? note.sections : [{ heading: "", text: note.text }])
      .map((section) => ({ note, heading: section.heading, text: section.text, lower: `${section.heading} ${section.text}`.toLowerCase() })));
    const averageLength = sections.reduce((sum, section) => sum + section.lower.length, 0) / Math.max(1, sections.length);
    const frequency = new Map(terms.map((term) => [term, sections.filter((section) => section.lower.includes(term)).length]));
    const count = (text, term) => { let n = 0, at = -1; while ((at = text.indexOf(term, at + 1)) >= 0) n++; return n; };
    const bm25 = (section) => terms.reduce((sum, term) => {
      const tf = count(section.lower, term);
      if (!tf) return sum;
      const df = frequency.get(term);
      const idf = Math.log(1 + (sections.length - df + 0.5) / (df + 0.5));
      return sum + idf * (tf * 2.2) / (tf + 1.2 * (0.25 + 0.75 * section.lower.length / averageLength));
    }, 0);

    const scored = [];
    for (const note of candidates) {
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
      const own = sections.filter((section) => section.note === note).map((section) => ({ section, rank: bm25(section) }));
      const best = own.sort((a, b) => b.rank - a.rank)[0];
      const text = best?.rank ? best.section.text : note.text;
      const lower = text.toLowerCase();
      const start = terms.length ? terms.map((term) => lower.indexOf(term)).filter((i) => i >= 0).sort((a, b) => a - b)[0] ?? -1 : -1;
      const snippet = start >= 0 ? text.slice(Math.max(0, start - 60), start + 140) : text.slice(0, 200);
      scored.push({ note, score: score + 10 * (best?.rank ?? 0) + (note.pinned ? 5 : 0), snippet, section: best?.rank ? best.section.heading : "" });
    }
    return scored.sort((a, b) => b.score - a.score || b.note.modified.localeCompare(a.note.modified));
  }
}
