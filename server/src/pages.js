/** Builds and edits kit pages on the server, matching what the app's PageBuilder makes. */
import { escapeHTML, renderMarkdown, slug } from "./markdown.js";

const FALLBACK_STYLE = `<style id="hn-kit">
:root{color-scheme:light dark;--bg:#fbfaf7;--ink:#24211c;--muted:#7a7268;--line:#e6e0d6;--accent:#2f7d55}
@media (prefers-color-scheme:dark){:root{--bg:#1b1a17;--ink:#ece6dc;--muted:#a09789;--line:#34302a;--accent:#6cc28f}}
body{margin:0;background:var(--bg);color:var(--ink);font:17px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
.hn-page{max-width:760px;margin:0 auto;padding:40px 22px 80px}.hn-title{font-size:2.1em;line-height:1.15;margin:0 0 .2em}
.hn-lede{color:var(--muted);font-size:1.1em}.hn-section{margin-top:2em}.hn-h2{font-size:1.35em;border-bottom:1px solid var(--line);padding-bottom:.25em}
a{color:var(--accent)}img{max-width:100%;border-radius:10px}pre{overflow:auto;padding:12px;border-radius:8px;background:color-mix(in srgb,var(--ink) 7%,transparent)}
blockquote{margin:1em 0;padding-left:14px;border-left:3px solid var(--line);color:var(--muted)}.hn-task{list-style:none;margin-left:-1.2em}
</style>`;

/** The theme and kit inlined in a page the app made, so new pages look like the rest of the library. */
export function kitFrom(source) {
  if (!source) return null;
  const pick = (pattern) => source.match(pattern)?.[0] ?? "";
  const theme = pick(/<style id="hn-theme">[\s\S]*?<\/style>/);
  const kit = pick(/<style id="hn-kit">[\s\S]*?<\/style>/);
  if (!kit) return null;
  return {
    meta: pick(/<meta name="htmlnotes-theme"[^>]*>/),
    styles: [theme, kit].filter(Boolean).join("\n"),
    script: pick(/<script id="hn-kit-js">[\s\S]*?<\/script>/),
  };
}

export function buildPage({ title, summary = "", markdown = "", tags = [], kit = null }) {
  const escaped = escapeHTML(title);
  const lede = summary ? `\n<p class="hn-lede">${escapeHTML(summary)}</p>` : "";
  const tagMeta = tags.length ? `\n<meta name="tags" content="${escapeHTML(tags.join(", "))}">` : "";
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escaped}</title>${tagMeta}
${kit?.meta ?? ""}
${kit?.styles ?? FALLBACK_STYLE}
</head>
<body>
<main class="hn-page">
<nav class="hn-breadcrumb" data-auto aria-label="Breadcrumb"></nav>
<header class="hn-hero"><h1 class="hn-title">${escaped}</h1>${lede}</header>
${renderMarkdown(markdown, { sections: true })}
</main>
${kit?.script ?? ""}
</body>
</html>
`;
}

/** The index of the page's closing `</main>`, skipping any that appear inside inlined styles or scripts. */
function mainEnd(html) {
  const open = html.search(/<main\b[^>]*>/i);
  if (open < 0) return -1;
  const close = html.slice(open).search(/<\/main>/i);
  return close < 0 ? -1 : open + close;
}

/** Adds a section, or replaces the one that already has this heading. Markdown notes get a `## Heading` block. */
export function setSection(source, type, heading, markdown) {
  if (type === "markdown") {
    const lines = source.split("\n");
    const start = lines.findIndex((line) => line.trim().replace(/^#+\s*/, "") === heading.trim() && /^#{1,3}\s/.test(line.trim()));
    const block = [`## ${heading}`, "", markdown.trim(), ""];
    if (start < 0) return source.replace(/\s*$/, "\n\n") + block.join("\n");
    let end = lines.findIndex((line, index) => index > start && /^#{1,2}\s/.test(line.trim()));
    if (end < 0) end = lines.length;
    lines.splice(start, end - start, ...block);
    return lines.join("\n");
  }
  const id = slug(heading);
  const section = `<section class="hn-section" id="${id}" data-nav="${escapeHTML(heading)}">\n<h2 class="hn-h2">${escapeHTML(heading)}</h2>\n${renderMarkdown(markdown)}\n</section>`;
  const existing = source.indexOf(`<section class="hn-section" id="${id}"`);
  if (existing >= 0) {
    const close = source.indexOf("</section>", existing);
    if (close >= 0) return source.slice(0, existing) + section + source.slice(close + "</section>".length);
  }
  const end = mainEnd(source);
  const at = end >= 0 ? end : source.search(/<\/body>/i);
  return at < 0 ? `${source}\n${section}` : `${source.slice(0, at)}${section}\n${source.slice(at)}`;
}

/** Marks an HTML page as a project with this status, replacing any earlier marks. */
export function markProject(html, status) {
  const page = html.replace(/\s*<meta name="(htmlnotes-kind|project-status)"[^>]*>/g, "");
  const marks = `\n<meta name="htmlnotes-kind" content="project">\n<meta name="project-status" content="${escapeHTML(status)}">`;
  const at = page.search(/<\/title>/i);
  if (at >= 0) return page.slice(0, at + 8) + marks + page.slice(at + 8);
  const head = page.search(/<head>/i);
  return head >= 0 ? page.slice(0, head + 6) + marks + page.slice(head + 6) : page;
}

/** Applies exact find-and-replace edits; each `find` must appear exactly once. */
export function applyEdits(source, edits) {
  let result = source;
  for (const [index, edit] of edits.entries()) {
    const find = String(edit?.find ?? "");
    if (!find) throw new Error(`Edit ${index + 1} has an empty find.`);
    const first = result.indexOf(find);
    if (first < 0) throw new Error(`Edit ${index + 1}: couldn't find ${JSON.stringify(find.slice(0, 80))}. Read the note again and copy the text exactly.`);
    if (result.indexOf(find, first + find.length) >= 0) throw new Error(`Edit ${index + 1}: ${JSON.stringify(find.slice(0, 80))} appears more than once. Include more surrounding text.`);
    result = result.slice(0, first) + String(edit.replace ?? "") + result.slice(first + find.length);
  }
  return result;
}

/** A shared Markdown note as a standalone page. */
export function markdownPage(title, source) {
  const body = source.replace(/^---\n[\s\S]*?\n---\n/, "");
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${escapeHTML(title)}</title>${FALLBACK_STYLE}</head><body><main class="hn-page">${renderMarkdown(body)}</main></body></html>`;
}
