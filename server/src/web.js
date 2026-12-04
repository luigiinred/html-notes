/** A read-only web view of the library: a page tree, search, and each note rendered as the app shows it. */
import { createHmac, timingSafeEqual } from "node:crypto";
import { noteType } from "./notes.js";
import { PathError, cleanPath } from "./store.js";

const TYPES = {
  html: "text/html; charset=utf-8", htm: "text/html; charset=utf-8", md: "text/plain; charset=utf-8", markdown: "text/plain; charset=utf-8",
  txt: "text/plain; charset=utf-8", json: "application/json", js: "text/javascript", css: "text/css", csv: "text/csv",
  svg: "image/svg+xml", png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp", heic: "image/heic",
  pdf: "application/pdf", mp4: "video/mp4", mov: "video/quicktime", m4a: "audio/mp4", mp3: "audio/mpeg", wav: "audio/wav",
};

/** Web paths may not reach the token, the trash, or the app's metadata folder. */
function viewPath(raw) {
  const relative = cleanPath(raw);
  if (relative.split("/").some((part) => part.startsWith("."))) throw new PathError("Invalid path");
  return relative;
}

const COOKIE = "hn_web";
const SESSION_SECONDS = 30 * 24 * 60 * 60;
const MAX_FAILURES = 10;
const FAILURE_WINDOW_MS = 15 * 60 * 1000;

const same = (a, b) => {
  const x = Buffer.from(a), y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
};

const cookieValue = (request) => {
  for (const part of (request.headers.cookie ?? "").split(";")) {
    const [name, ...rest] = part.trim().split("=");
    if (name === COOKIE) return rest.join("=");
  }
  return "";
};

/** Signs in the web view with a password; the session key is derived from it, so changing it signs everyone out. */
export function webAuth(password) {
  const key = createHmac("sha256", password).update("html-notes-web-session").digest("base64url");
  const failures = new Map();

  const blocked = (address) => {
    const entry = failures.get(address);
    if (entry && Date.now() - entry.first > FAILURE_WINDOW_MS) failures.delete(address);
    return (failures.get(address)?.count ?? 0) >= MAX_FAILURES;
  };
  const failed = (address) => {
    if (failures.size > 10000) failures.clear();
    const entry = failures.get(address) ?? { count: 0, first: Date.now() };
    entry.count += 1;
    failures.set(address, entry);
  };

  return {
    key,
    signedIn: (request) => same(cookieValue(request), key),
    checkKey: (given) => same(given, key),
    async login(request, response, readBody) {
      const address = request.socket.remoteAddress ?? "";
      if (blocked(address)) return loginPage(response, 429, "Too many tries. Wait 15 minutes and try again.");
      const form = new URLSearchParams((await readBody(request)).toString("utf8"));
      if (!same(form.get("password") ?? "", password)) {
        failed(address);
        return loginPage(response, 401, "That password isn't right.");
      }
      failures.delete(address);
      const secure = request.headers["x-forwarded-proto"] === "https" ? "; Secure" : "";
      response.writeHead(303, { location: "/", "cache-control": "no-store", "set-cookie": `${COOKIE}=${key}; Path=/; HttpOnly; SameSite=Strict; Max-Age=${SESSION_SECONDS}${secure}` });
      response.end();
    },
    logout(response) {
      response.writeHead(303, { location: "/", "cache-control": "no-store", "set-cookie": `${COOKIE}=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0` });
      response.end();
    },
  };
}

export async function handleWeb(request, response, url, { store, index, send, auth, readBody }) {
  if (url.pathname === "/login" && request.method === "POST") {
    await auth.login(request, response, readBody);
    return true;
  }
  if (url.pathname === "/logout" && request.method === "POST") {
    auth.logout(response);
    return true;
  }
  if (request.method !== "GET" && request.method !== "HEAD") return false;

  if (url.pathname === "/" || url.pathname === "/index.html") {
    if (!auth.signedIn(request)) {
      loginPage(response, 200);
      return true;
    }
    response.writeHead(200, { "content-type": "text/html; charset=utf-8", "cache-control": "no-store", "referrer-policy": "no-referrer" });
    response.end(PAGE.replace("__HN_KEY__", auth.key));
    return true;
  }

  // Notes load in sandboxed frames that don't send cookies, so their URLs carry the session key instead.
  const isView = url.pathname.startsWith("/view/");
  if (isView ? !auth.checkKey(url.pathname.split("/")[2] ?? "") : url.pathname.startsWith("/web/") && !auth.signedIn(request)) {
    send(response, 401, { error: "Sign in to the web view" });
    return true;
  }

  if (url.pathname === "/web/notes.json") {
    const notes = (await index.notes()).map(({ text, links, sections, ...note }) => ({ ...note, excerpt: text.slice(0, 160) }));
    send(response, 200, { notes });
    return true;
  }

  if (url.pathname === "/web/search.json") {
    const query = url.searchParams.get("q") ?? "";
    const results = query.trim() ? (await index.search(query)).slice(0, 50) : [];
    send(response, 200, { results: results.map(({ note, snippet }) => ({ path: note.path, title: note.title, folder: note.folder, snippet })) });
    return true;
  }

  if (isView) {
    const relative = viewPath(decodeURIComponent(url.pathname.split("/").slice(3).join("/")));
    const current = await store.current(relative);
    if (!current) {
      send(response, 404, { error: "Not found" });
      return true;
    }
    const ext = relative.split(".").pop()?.toLowerCase() ?? "";
    const headers = { "content-type": TYPES[ext] ?? "application/octet-stream", "cache-control": "private, no-cache", "referrer-policy": "no-referrer", etag: `"${current.hash}"` };
    // Notes run their own scripts, so they get an opaque origin and can't read the web view's data.
    if (noteType(relative) === "html") headers["content-security-policy"] = "sandbox allow-scripts allow-popups allow-forms allow-modals";
    if (request.headers["if-none-match"] === `"${current.hash}"`) {
      response.writeHead(304, headers);
      response.end();
      return true;
    }
    response.writeHead(200, headers);
    response.end(request.method === "HEAD" ? undefined : await store.read(relative));
    return true;
  }
  return false;
}

function loginPage(response, status, message = "") {
  response.writeHead(status, { "content-type": "text/html; charset=utf-8", "cache-control": "no-store", "content-security-policy": "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'" });
  response.end(LOGIN.replace("__HN_ERROR__", message ? `<p class="error" role="alert">${message}</p>` : ""));
}

const LOGIN = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Sign in · Leaf Notes</title>
<style>
  :root { color-scheme: light dark; --bg: #f5f5f7; --surface: #fff; --ink: #1d1d1f; --muted: #6e6e73; --line: rgb(0 0 0 / .12); --accent: #0a7cff; }
  @media (prefers-color-scheme: dark) { :root { --bg: #161618; --surface: #1c1c1e; --ink: #f2f2f4; --muted: #98989d; --line: rgb(255 255 255 / .12); --accent: #3b9cff; } }
  body { margin: 0; min-height: 100vh; display: grid; place-items: center; background: var(--bg); color: var(--ink); font: 15px/1.4 -apple-system, system-ui, "Segoe UI", sans-serif; }
  form { width: min(340px, calc(100vw - 40px)); background: var(--surface); border: 1px solid var(--line); border-radius: 16px; padding: 28px; }
  .brand { display: flex; align-items: center; gap: 10px; font-weight: 700; font-size: 17px; margin-bottom: 6px; }
  .brand i { width: 24px; height: 24px; border-radius: 7px; background: linear-gradient(135deg, #ff7a59, #ffb547); }
  p { margin: 0 0 18px; color: var(--muted); }
  input { width: 100%; box-sizing: border-box; padding: 10px 12px; border: 1px solid var(--line); border-radius: 9px; background: transparent; color: inherit; font: inherit; }
  input:focus { outline: 2px solid var(--accent); outline-offset: -1px; }
  button { width: 100%; margin-top: 12px; padding: 10px; border: 0; border-radius: 9px; background: var(--accent); color: #fff; font: inherit; font-weight: 600; cursor: pointer; }
  .error { color: #e0352b; margin: 12px 0 0; }
</style>
</head>
<body>
<form method="post" action="/login">
  <div class="brand"><i></i>Leaf Notes</div>
  <p>Enter the web view password.</p>
  <input type="password" name="password" aria-label="Password" autocomplete="current-password" autofocus required>
  <button>Sign in</button>
  __HN_ERROR__
</form>
</body>
</html>`;

const PAGE = String.raw`<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Leaf Notes</title>
<style>
  :root { color-scheme: light dark; --bg: #f5f5f7; --side: #ececf0; --surface: #fff; --ink: #1d1d1f; --muted: #6e6e73; --line: rgb(0 0 0 / .1); --accent: #0a7cff; --hover: rgb(0 0 0 / .05); }
  @media (prefers-color-scheme: dark) { :root { --bg: #161618; --side: #1e1e21; --surface: #1c1c1e; --ink: #f2f2f4; --muted: #98989d; --line: rgb(255 255 255 / .1); --accent: #3b9cff; --hover: rgb(255 255 255 / .06); } }
  * { box-sizing: border-box; }
  html, body { height: 100%; margin: 0; }
  body { display: grid; grid-template-columns: 290px 1fr; font: 14px/1.4 -apple-system, system-ui, "Segoe UI", sans-serif; color: var(--ink); background: var(--bg); }
  aside { display: flex; flex-direction: column; min-height: 0; background: var(--side); border-right: 1px solid var(--line); }
  .brand { display: flex; align-items: center; gap: 10px; padding: 16px 16px 10px; font-weight: 700; font-size: 15px; }
  .brand i { width: 22px; height: 22px; border-radius: 6px; background: linear-gradient(135deg, #ff7a59, #ffb547); }
  .search { margin: 0 12px 8px; }
  .search input { width: 100%; padding: 8px 10px; border: 1px solid var(--line); border-radius: 8px; background: var(--surface); color: inherit; font: inherit; outline: none; }
  .search input:focus { border-color: var(--accent); }
  nav { flex: 1; overflow: auto; padding: 4px 8px 16px; }
  nav h4 { margin: 14px 8px 4px; font-size: 11px; text-transform: uppercase; letter-spacing: .06em; color: var(--muted); }
  nav ul { list-style: none; margin: 0; padding: 0; }
  nav ul ul { padding-left: 14px; }
  nav li > div { display: flex; align-items: center; gap: 6px; padding: 5px 8px; border-radius: 7px; cursor: pointer; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  nav li > div:hover { background: var(--hover); }
  nav li > div.active { background: var(--accent); color: #fff; }
  nav li > div.active .meta { color: rgb(255 255 255 / .8); }
  nav .twisty { flex: none; width: 14px; text-align: center; color: var(--muted); font-size: 10px; transition: rotate .15s; }
  nav li.open > div .twisty { rotate: 90deg; }
  nav li:not(.open) > ul { display: none; }
  nav .icon { flex: none; width: 16px; text-align: center; opacity: .75; }
  nav .label { overflow: hidden; text-overflow: ellipsis; }
  nav .meta { margin-left: auto; padding-left: 8px; color: var(--muted); font-size: 12px; }
  .result { padding: 7px 8px; border-radius: 7px; cursor: pointer; }
  .result:hover { background: var(--hover); }
  .result b { display: block; }
  .result small { color: var(--muted); display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
  main { display: flex; flex-direction: column; min-width: 0; min-height: 0; }
  header { display: flex; align-items: center; gap: 12px; padding: 10px 18px; border-bottom: 1px solid var(--line); background: var(--surface); min-height: 50px; }
  header .crumbs { flex: 1; display: flex; gap: 6px; flex-wrap: wrap; color: var(--muted); min-width: 0; }
  header .crumbs a { color: inherit; text-decoration: none; cursor: pointer; }
  header .crumbs a:hover { color: var(--ink); }
  header .crumbs span:last-child { color: var(--ink); font-weight: 600; }
  header .crumbs > * + *::before { content: "›"; margin-right: 6px; color: var(--muted); }
  header form { margin: 0; }
  header .actions { display: flex; gap: 8px; white-space: nowrap; }
  header .actions a { color: var(--accent); text-decoration: none; font-size: 13px; }
  .signout { border: 0; background: none; color: var(--muted); font: inherit; font-size: 13px; cursor: pointer; padding: 0; }
  .signout:hover { color: var(--ink); }
  .menu { display: none; border: 0; background: none; color: inherit; font-size: 20px; cursor: pointer; }
  iframe { flex: 1; width: 100%; border: 0; background: #fff; }
  .empty { margin: auto; text-align: center; color: var(--muted); padding: 40px; }
  .empty b { display: block; color: var(--ink); font-size: 17px; margin-bottom: 6px; }
  @media (max-width: 760px) {
    body { grid-template-columns: 1fr; }
    aside { position: fixed; inset: 0 25% 0 0; z-index: 2; translate: -100% 0; transition: translate .2s; box-shadow: 0 0 40px rgb(0 0 0 / .3); }
    body.nav-open aside { translate: 0 0; }
    .menu { display: block; }
  }
</style>
</head>
<body>
<aside>
  <div class="brand"><i></i>Leaf Notes</div>
  <div class="search"><input type="search" placeholder="Search notes" aria-label="Search notes"></div>
  <nav aria-label="Notes"></nav>
</aside>
<main>
  <header><button class="menu" aria-label="Show notes">☰</button><div class="crumbs"></div><div class="actions"></div><form method="post" action="/logout"><button class="signout">Sign out</button></form></header>
  <div class="empty"><b>Pick a note</b>Your library, read-only. Edit notes in the app.</div>
</main>
<script>
const nav = document.querySelector("nav"), crumbs = document.querySelector(".crumbs"), actions = document.querySelector(".actions");
const mainEl = document.querySelector("main"), search = document.querySelector(".search input");
let notes = [], byPath = new Map(), open = new Set(JSON.parse(localStorage.getItem("hn-web-open") || "[]"));
const esc = (t) => String(t ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
const KEY = "__HN_KEY__";
const viewURL = (path) => "/view/" + KEY + "/" + path.split("/").map(encodeURIComponent).join("/");
const stem = (path) => path.replace(/\.[^./]+$/, "");
const pageFor = (folder) => ["html", "htm", "md", "markdown", "txt"].map((e) => byPath.get(folder + "." + e)).find(Boolean);
const ago = (iso) => { const d = Math.round((Date.now() - Date.parse(iso)) / 864e5); return d <= 0 ? "today" : d === 1 ? "1d" : d < 30 ? d + "d" : new Date(iso).toLocaleDateString(undefined, { month: "short", day: "numeric" }); };

function tree() {
  const root = { folders: new Map(), notes: [] };
  const folderNode = (path) => {
    let node = root;
    for (const part of path ? path.split("/") : []) {
      if (!node.folders.has(part)) node.folders.set(part, { folders: new Map(), notes: [], path: node.path ? node.path + "/" + part : part });
      node = node.folders.get(part);
    }
    return node;
  };
  notes.forEach((n) => folderNode(n.folder).notes.push(n));
  return root;
}

function render(node, depth = 0) {
  const pageFolders = new Set();
  const items = [];
  const sorted = [...node.notes].sort((a, b) => a.title.localeCompare(b.title, undefined, { numeric: true }));
  for (const note of sorted) {
    const children = node.folders.get(stem(note.path).split("/").pop());
    if (children && stem(note.path) === children.path) pageFolders.add(children.path);
    items.push(noteItem(note, children && stem(note.path) === children.path ? children : null));
  }
  const folders = [...node.folders.values()].filter((f) => !pageFolders.has(f.path)).sort((a, b) => a.path.localeCompare(b.path));
  const folderItems = folders.map((f) => {
    const key = "folder:" + f.path;
    return '<li class="' + (open.has(key) ? "open" : "") + '" data-key="' + esc(key) + '"><div data-toggle><span class="twisty">▶</span><span class="icon">📁</span><span class="label">' + esc(f.path.split("/").pop()) + '</span><span class="meta">' + count(f) + "</span></div><ul>" + render(f, depth + 1) + "</ul></li>";
  });
  return folderItems.join("") + items.join("");
}

const count = (node) => node.notes.length + [...node.folders.values()].reduce((sum, f) => sum + count(f), 0);

function noteItem(note, children) {
  const key = "page:" + note.path;
  const kids = children ? render(children) : "";
  const icon = note.type === "html" ? "📄" : "📝";
  return '<li class="' + (children && open.has(key) ? "open" : "") + '" data-key="' + esc(key) + '"><div data-path="' + esc(note.path) + '">' +
    '<span class="twisty"' + (children ? " data-toggle" : "") + ">" + (children ? "▶" : "") + '</span><span class="icon">' + icon + '</span><span class="label">' + esc(note.title) + '</span><span class="meta">' + ago(note.modified) + "</span></div>" +
    (children ? "<ul>" + kids + "</ul>" : "") + "</li>";
}

function drawTree() {
  if (search.value.trim()) return;
  const root = tree();
  const pinned = notes.filter((n) => n.pinned);
  nav.innerHTML = (pinned.length ? "<h4>Pinned</h4><ul>" + pinned.map((n) => noteItem(n, null)).join("") + "</ul>" : "") + "<h4>Library</h4><ul>" + render(root) + "</ul>";
  highlight();
}

function highlight() {
  const current = decodeURIComponent(location.hash.slice(2));
  nav.querySelectorAll("[data-path]").forEach((el) => el.classList.toggle("active", el.dataset.path === current));
}

nav.addEventListener("click", (event) => {
  const toggle = event.target.closest("[data-toggle]");
  const li = event.target.closest("li");
  if (toggle && li) {
    li.classList.toggle("open");
    li.classList.contains("open") ? open.add(li.dataset.key) : open.delete(li.dataset.key);
    localStorage.setItem("hn-web-open", JSON.stringify([...open]));
    if (!event.target.closest("[data-path]") || event.target.closest(".twisty")) return;
  }
  const row = event.target.closest("[data-path]");
  if (row) { location.hash = "#/" + encodeURIComponent(row.dataset.path); document.body.classList.remove("nav-open"); }
});

let searchTimer;
search.addEventListener("input", () => {
  clearTimeout(searchTimer);
  searchTimer = setTimeout(async () => {
    const q = search.value.trim();
    if (!q) return drawTree();
    const { results } = await (await fetch("/web/search.json?q=" + encodeURIComponent(q))).json();
    nav.innerHTML = "<h4>" + results.length + " results</h4>" + results.map((r) => '<div class="result" data-path="' + esc(r.path) + '"><b>' + esc(r.title) + "</b><small>" + esc(r.snippet) + "</small></div>").join("");
  }, 200);
});

document.querySelector(".menu").addEventListener("click", () => document.body.classList.toggle("nav-open"));

function trail(note) {
  const parts = [];
  let folder = note.folder;
  while (folder) {
    const page = pageFor(folder);
    parts.unshift(page ? '<a data-go="' + esc(page.path) + '">' + esc(page.title) + "</a>" : "<span>" + esc(folder.split("/").pop()) + "</span>");
    folder = folder.includes("/") ? folder.slice(0, folder.lastIndexOf("/")) : "";
  }
  return parts.join("") + "<span>" + esc(note.title) + "</span>";
}

function navFor(note) {
  const entry = (n) => ({ title: n.title, href: "/#/" + encodeURIComponent(n.path), excerpt: n.excerpt, modified: Date.parse(n.modified), subpages: notes.filter((c) => c.folder === stem(n.path)).length });
  const trailNotes = [];
  for (let folder = note.folder; folder; folder = folder.includes("/") ? folder.slice(0, folder.lastIndexOf("/")) : "") {
    const page = pageFor(folder);
    if (!page) break;
    trailNotes.unshift(page);
  }
  const kids = notes.filter((n) => n.folder === stem(note.path)).sort((a, b) => a.title.localeCompare(b.title));
  return { title: note.title, trail: trailNotes.map(entry), subpages: kids.map(entry), canAdd: false, target: "_top" };
}

crumbs.addEventListener("click", (event) => {
  const go = event.target.closest("[data-go]");
  if (go) location.hash = "#/" + encodeURIComponent(go.dataset.go);
});

async function show() {
  const path = decodeURIComponent(location.hash.slice(2));
  const note = byPath.get(path);
  highlight();
  mainEl.querySelector("iframe, .empty")?.remove();
  if (!note) {
    crumbs.innerHTML = "";
    actions.innerHTML = "";
    mainEl.insertAdjacentHTML("beforeend", '<div class="empty"><b>' + (path ? "Note not found" : "Pick a note") + "</b>Your library, read-only. Edit notes in the app.</div>");
    return;
  }
  document.title = note.title + " · Leaf Notes";
  crumbs.innerHTML = trail(note);
  actions.innerHTML = '<a href="' + viewURL(note.path) + '" target="_blank" rel="noopener">Open</a>';
  for (let folder = note.folder; folder; folder = folder.includes("/") ? folder.slice(0, folder.lastIndexOf("/")) : "") {
    if (pageFor(folder)) open.add("page:" + pageFor(folder).path); else open.add("folder:" + folder);
  }
  const frame = document.createElement("iframe");
  frame.title = note.title;
  if (note.type === "html") {
    frame.src = viewURL(note.path);
    frame.addEventListener("load", () => frame.contentWindow.postMessage({ type: "hn-nav", nav: navFor(note) }, "*"));
  } else {
    const source = await (await fetch(viewURL(note.path))).text();
    const base = viewURL(note.folder ? note.folder + "/" : "");
    frame.setAttribute("sandbox", "allow-popups");
    frame.srcdoc = '<!doctype html><meta charset="utf-8"><base href="' + esc(base) + '" target="_blank"><style>' + MD_CSS + "</style><article>" + markdown(source) + "</article>";
  }
  mainEl.appendChild(frame);
  if (!search.value.trim()) drawTree();
}

const MD_CSS = "body{margin:0;font:16px/1.6 -apple-system,system-ui,sans-serif;color:#1d1d1f;background:#fff}article{max-width:760px;margin:0 auto;padding:40px 24px 80px}h1{font-size:2em;line-height:1.15;margin:0 0 .6em}h2{margin-top:1.6em}img,video{max-width:100%;border-radius:10px}pre{background:#f4f4f6;padding:14px;border-radius:10px;overflow:auto}code{font:13px ui-monospace,Menlo,monospace;background:#f4f4f6;padding:2px 5px;border-radius:5px}pre code{padding:0;background:none}blockquote{margin:0;padding-left:16px;border-left:3px solid #ddd;color:#555}table{border-collapse:collapse}td,th{border:1px solid #ddd;padding:6px 10px}li.task{list-style:none;margin-left:-1.2em}a{color:#0a7cff}hr{border:0;border-top:1px solid #e5e5ea;margin:2em 0}@media(prefers-color-scheme:dark){body{background:#1c1c1e;color:#f2f2f4}pre,code{background:#2c2c2e}blockquote{border-color:#444;color:#aaa}td,th{border-color:#444}}";

function inline(text) {
  return esc(text)
    .replace(/\x60([^\x60]+)\x60/g, "<code>$1</code>")
    .replace(/!\[([^\]]*)\]\(([^)\s]+)\)/g, '<img src="$2" alt="$1">')
    .replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, '<a href="$2">$1</a>')
    .replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>")
    .replace(/(^|[^*])\*([^*]+)\*/g, "$1<em>$2</em>")
    .replace(/==([^=]+)==/g, "<mark>$1</mark>")
    .replace(/~~([^~]+)~~/g, "<del>$1</del>");
}

function markdown(source) {
  const lines = source.replace(/^---\n[\s\S]*?\n---\n/, "").split("\n");
  let html = "", list = null, para = [];
  const flush = () => { if (para.length) { html += "<p>" + inline(para.join(" ")) + "</p>"; para = []; } };
  const close = () => { if (list) { html += "</" + list + ">"; list = null; } };
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (/^\x60\x60\x60/.test(line)) {
      flush(); close();
      const body = [];
      while (++i < lines.length && !/^\x60\x60\x60/.test(lines[i])) body.push(lines[i]);
      html += "<pre><code>" + esc(body.join("\n")) + "</code></pre>";
      continue;
    }
    let m;
    if (!line.trim()) { flush(); close(); continue; }
    if ((m = line.match(/^(#{1,6})\s+(.*)/))) { flush(); close(); html += "<h" + m[1].length + ">" + inline(m[2]) + "</h" + m[1].length + ">"; continue; }
    if (/^(-{3,}|\*{3,})$/.test(line.trim())) { flush(); close(); html += "<hr>"; continue; }
    if ((m = line.match(/^>\s?(.*)/))) { flush(); close(); html += "<blockquote>" + inline(m[1]) + "</blockquote>"; continue; }
    if (/^\s*\|.*\|\s*$/.test(line) && /^\s*\|?[\s:-]+\|/.test(lines[i + 1] || "")) {
      flush(); close();
      const row = (l) => l.trim().replace(/^\||\|$/g, "").split("|").map((c) => c.trim());
      html += "<table><tr>" + row(line).map((c) => "<th>" + inline(c) + "</th>").join("") + "</tr>";
      i++;
      while (i + 1 < lines.length && /^\s*\|/.test(lines[i + 1])) html += "<tr>" + row(lines[++i]).map((c) => "<td>" + inline(c) + "</td>").join("") + "</tr>";
      html += "</table>";
      continue;
    }
    if ((m = line.match(/^\s*[-*+]\s+\[( |x|X)\]\s+(.*)/))) { flush(); if (list !== "ul") { close(); html += "<ul>"; list = "ul"; } html += '<li class="task"><input type="checkbox" disabled' + (m[1] === " " ? "" : " checked") + "> " + inline(m[2]) + "</li>"; continue; }
    if ((m = line.match(/^\s*[-*+]\s+(.*)/))) { flush(); if (list !== "ul") { close(); html += "<ul>"; list = "ul"; } html += "<li>" + inline(m[1]) + "</li>"; continue; }
    if ((m = line.match(/^\s*\d+[.)]\s+(.*)/))) { flush(); if (list !== "ol") { close(); html += "<ol>"; list = "ol"; } html += "<li>" + inline(m[1]) + "</li>"; continue; }
    if (/^\s*</.test(line)) { flush(); close(); html += line; continue; }
    close();
    para.push(line.trim());
  }
  flush(); close();
  return html;
}

async function load() {
  const response = await fetch("/web/notes.json");
  if (response.status === 401) return location.reload();
  if (!response.ok) { nav.innerHTML = '<p style="padding:8px;color:var(--muted)">The web view is turned off on this server.</p>'; return; }
  notes = (await response.json()).notes;
  byPath = new Map(notes.map((n) => [n.path, n]));
  drawTree();
  show();
}

window.addEventListener("hashchange", show);
load();
setInterval(async () => {
  const response = await fetch("/web/notes.json");
  if (response.status === 401) return location.reload();
  const fresh = (await response.json()).notes;
  const changed = fresh.length !== notes.length || fresh.some((n) => byPath.get(n.path)?.modified !== n.modified);
  if (!changed) return;
  const current = decodeURIComponent(location.hash.slice(2));
  const wasModified = byPath.get(current)?.modified;
  notes = fresh;
  byPath = new Map(notes.map((n) => [n.path, n]));
  drawTree();
  if (byPath.get(current)?.modified !== wasModified) show();
}, 10000);
</script>
</body>
</html>`;
