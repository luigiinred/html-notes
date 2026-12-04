/** A small Markdown renderer for pages agents create and for shared Markdown notes. */

export const escapeHTML = (text) => String(text).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

export const slug = (text) => String(text).toLowerCase().normalize("NFKD").replace(/[^\p{L}\p{N}]+/gu, "-").replace(/^-+|-+$/g, "");

// Only web and relative links; `javascript:` and other schemes render as text.
const safeURL = (url) => /^(https?:|mailto:|#|\.{0,2}\/|[^:]*$)/i.test(url.trim()) ? url.trim() : null;

export function inline(text) {
  const codes = [];
  let html = escapeHTML(text).replace(/`([^`]+)`/g, (_, code) => `\u0000${codes.push(code) - 1}\u0000`);
  html = html
    .replace(/!\[([^\]]*)\]\(([^)\s]+)\)/g, (match, alt, url) => safeURL(url) ? `<img src="${url}" alt="${alt}">` : match)
    .replace(/\[\[([^\]|]+)(?:\|([^\]]+))?\]\]/g, (_, target, label) => `<span class="hn-wikilink" data-target="${target.trim()}">${(label ?? target).trim()}</span>`)
    .replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, (match, label, url) => safeURL(url) ? `<a href="${url}">${label}</a>` : match)
    .replace(/\*\*(.+?)\*\*/g, "<strong>$1</strong>")
    .replace(/(^|[^*\w])\*(?!\s)(.+?)\*(?!\w)/g, "$1<em>$2</em>")
    .replace(/~~(.+?)~~/g, "<del>$1</del>")
    .replace(/==(.+?)==/g, "<mark>$1</mark>");
  return html.replace(/\u0000(\d+)\u0000/g, (_, i) => `<code>${codes[Number(i)]}</code>`);
}

/** Block-level Markdown to HTML. `##` headings start kit sections when `sections` is true. */
export function renderMarkdown(source, { sections = false } = {}) {
  const lines = String(source).replace(/\r\n?/g, "\n").split("\n");
  const out = [];
  let paragraph = [];
  let list = null;
  let open = false;

  const flushParagraph = () => {
    if (paragraph.length) out.push(`<p>${inline(paragraph.join(" "))}</p>`);
    paragraph = [];
  };
  const flushList = () => {
    if (list) out.push(`<${list.tag}>${list.items.join("")}</${list.tag}>`);
    list = null;
  };
  const flush = () => { flushParagraph(); flushList(); };
  const startSection = (heading) => {
    if (open) out.push("</section>");
    out.push(heading
      ? `<section class="hn-section" id="${slug(heading)}" data-nav="${escapeHTML(heading)}">`
      : `<section class="hn-section">`);
    open = true;
  };

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const trimmed = line.trim();
    const fence = trimmed.match(/^```(\w*)/);
    if (fence) {
      flush();
      const code = [];
      while (++i < lines.length && !lines[i].trim().startsWith("```")) code.push(lines[i]);
      if (sections && !open) startSection();
      out.push(`<pre><code${fence[1] ? ` class="language-${fence[1]}"` : ""}>${escapeHTML(code.join("\n"))}</code></pre>`);
      continue;
    }
    const heading = trimmed.match(/^(#{1,6})\s+(.*?)\s*#*$/);
    if (heading) {
      flush();
      const level = heading[1].length;
      if (sections && level <= 2) {
        startSection(heading[2]);
        out.push(`<h2 class="hn-h2">${inline(heading[2])}</h2>`);
      } else {
        if (sections && !open) startSection();
        const tag = sections ? `h${Math.max(3, level)}` : `h${level}`;
        out.push(`<${tag}>${inline(heading[2])}</${tag}>`);
      }
      continue;
    }
    if (sections && !open && trimmed) startSection();
    const item = line.match(/^\s*([-*+]|\d+[.)])\s+(.*)$/);
    if (item) {
      flushParagraph();
      const tag = /\d/.test(item[1]) ? "ol" : "ul";
      if (list?.tag !== tag) { flushList(); list = { tag, items: [] }; }
      const task = item[2].match(/^\[([ xX])\]\s+(.*)$/);
      list.items.push(task
        ? `<li class="hn-task"><input type="checkbox" disabled${task[1] === " " ? "" : " checked"}> ${inline(task[2])}</li>`
        : `<li>${inline(item[2])}</li>`);
      continue;
    }
    if (/^(-{3,}|\*{3,}|_{3,})$/.test(trimmed)) { flush(); out.push("<hr>"); continue; }
    if (trimmed.startsWith(">")) { flush(); out.push(`<blockquote>${inline(trimmed.replace(/^>\s?/, ""))}</blockquote>`); continue; }
    if (!trimmed) { flush(); continue; }
    flushList();
    paragraph.push(trimmed);
  }
  flush();
  if (open) out.push("</section>");
  return out.join("\n");
}
