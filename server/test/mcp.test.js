import assert from "node:assert/strict";
import { mkdtemp } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { after, before, test } from "node:test";
import { createApp } from "../src/server.js";
import { Store } from "../src/store.js";

let server;
let base;
const token = "mcp-token";
let nextID = 1;

before(async () => {
  const store = new Store(await mkdtemp(path.join(tmpdir(), "html-notes-mcp-")));
  await store.init();
  await store.write("Dashboards/Garden.html", Buffer.from('<html><head><title>Garden Sensors</title><meta name="tags" content="garden, iot"></head><body><p>Soil moisture is low in bed three.</p></body></html>'));
  await store.write("Plans/Weekend.md", Buffer.from("# Weekend Plans\nBuy compost for the garden. #errands"));
  await store.write(".htmlnotes/library.json", Buffer.from(JSON.stringify({ version: 1, notes: { "Plans/Weekend.md": { tags: ["home"], pinned: true, collectionIDs: ["c1"] } }, collections: [{ id: "c1", name: "Agent Output" }] })));
  server = createApp({ store, token });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(() => server.close());

const post = (body, headers = { authorization: `Bearer ${token}` }) =>
  fetch(`${base}/mcp`, { method: "POST", body: JSON.stringify(body), headers: { "content-type": "application/json", accept: "application/json, text/event-stream", ...headers } });

async function rpc(method, params) {
  const response = await post({ jsonrpc: "2.0", id: nextID++, method, params });
  assert.equal(response.status, 200);
  return response.json();
}

async function call(name, args = {}) {
  const { result } = await rpc("tools/call", { name, arguments: args });
  return result;
}

test("MCP requires the token", async () => {
  assert.equal((await post({ jsonrpc: "2.0", id: 1, method: "ping" }, {})).status, 401);
});

test("initialize negotiates a version and lists tools", async () => {
  const { result } = await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "test", version: "1" } });
  assert.equal(result.protocolVersion, "2025-06-18");
  assert.equal(result.serverInfo.name, "html-notes");
  assert.match(result.instructions, /library_overview/);
  assert.equal((await post({ jsonrpc: "2.0", method: "notifications/initialized" })).status, 202);

  const { result: list } = await rpc("tools/list");
  assert.deepEqual(list.tools.map((tool) => tool.name), ["library_overview", "search_notes", "list_notes", "read_note", "write_note", "create_page", "edit_note", "set_section", "capture", "note_links", "share_note", "unshare_note", "list_shares", "create_project", "list_projects", "set_project_status", "tag_note", "delete_note", "list_comments", "add_comment", "reply_to_comment", "resolve_comment"]);
});

test("overview, search, and list see app tags, pins, and collections", async () => {
  const overview = (await call("library_overview")).structuredContent;
  assert.equal(overview.notes, 2);
  assert.deepEqual(overview.collections, ["Agent Output"]);
  assert.equal(overview.pinned[0].path, "Plans/Weekend.md");
  assert.equal(overview.tags.garden, 1);

  const search = (await call("search_notes", { query: "garden" })).structuredContent.results;
  assert.equal(search[0].title, "Garden Sensors");
  assert.equal(search.length, 2);

  const tagged = (await call("search_notes", { query: "#home" })).structuredContent.results;
  assert.deepEqual(tagged.map((note) => note.path), ["Plans/Weekend.md"]);
  assert.deepEqual(tagged[0].collections, ["Agent Output"]);

  const listed = (await call("list_notes", { folder: "Dashboards" })).structuredContent;
  assert.equal(listed.total, 1);
});

test("write and read round-trip with hash checks", async () => {
  const created = await call("write_note", { path: "Agents/Report.md", content: "# Report\nAll green.", expected_hash: "" });
  assert.equal(created.isError, false);
  const again = await call("write_note", { path: "Agents/Report.md", content: "# Dupe", expected_hash: "" });
  assert.equal(again.isError, true);

  const read = (await call("read_note", { path: "Agents/Report.md" })).structuredContent;
  assert.equal(read.title, "Report");
  assert.equal(read.content, "# Report\nAll green.");

  const stale = await call("write_note", { path: "Agents/Report.md", content: "# Report v2", expected_hash: "wrong" });
  assert.equal(stale.isError, true);
  const updated = await call("write_note", { path: "Agents/Report.md", content: "# Report v2", expected_hash: read.hash });
  assert.equal(updated.isError, false);

  assert.equal((await call("delete_note", { path: "Agents/Report.md" })).structuredContent.deleted, true);
  assert.equal((await call("read_note", { path: "Agents/Report.md" })).isError, true);
});

test("bad paths and unknown methods are errors", async () => {
  assert.equal((await call("write_note", { path: ".htmlnotes/library.json", content: "{}" })).isError, true);
  assert.equal((await call("read_note", { path: "../etc/passwd.txt" })).isError, true);
  assert.equal((await rpc("nope")).error.code, -32601);
});

test("comments can be added, answered, and resolved in the app's format", async () => {
  const added = (await call("add_comment", { path: "Dashboards/Garden.html", quote: "bed three", text: "Water it tonight?" })).structuredContent;
  assert.match(added.id, /^[0-9A-F-]{36}$/);

  const replied = (await call("reply_to_comment", { id: added.id.toLowerCase(), text: "Scheduled for 8pm." })).structuredContent;
  assert.deepEqual(replied.messages.map((m) => m.text), ["Water it tonight?", "Scheduled for 8pm."]);
  assert.match(replied.messages[1].date, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);

  const open = (await call("list_comments", { path: "Dashboards/Garden.html" })).structuredContent.comments;
  assert.equal(open.length, 1);

  await call("resolve_comment", { id: added.id });
  assert.equal((await call("list_comments")).structuredContent.comments.length, 0);
  assert.equal((await call("list_comments", { include_resolved: true })).structuredContent.comments[0].resolved, true);

  const missing = await call("reply_to_comment", { id: "nope", text: "hi" });
  assert.equal(missing.isError, true);

  const { result } = await rpc("tools/call", { name: "read_note", arguments: { path: "Plans/Weekend.md" } });
  assert.equal(result.structuredContent.pinned, true, "existing metadata survives comment writes");
});

test("create_page uses the library's kit, and edits change part of it", async () => {
  const kit = '<!doctype html><html><head><title>Themed</title><style id="hn-theme">:root{--accent:red}</style><style id="hn-kit">.hn-page{}</style></head><body><main class="hn-page"><h1>Themed</h1></main><script id="hn-kit-js">window.kit=1</script></body></html>';
  assert.equal((await call("write_note", { path: "Themed.html", content: kit })).isError, false);
  const created = (await call("create_page", { title: "Trip: Moab", folder: "Trips", content: "Intro line.\n\n## Packing\n- [ ] Tent\n- Water\n\nSee [[Garden Sensors]].", tags: ["travel"] })).structuredContent;
  assert.equal(created.path, "Trips/Trip- Moab.html");
  const page = (await call("read_note", { path: created.path })).structuredContent;
  assert.match(page.content, /<style id="hn-theme">:root\{--accent:red\}<\/style>/);
  assert.match(page.content, /<section class="hn-section" id="packing" data-nav="Packing">/);
  assert.match(page.content, /<input type="checkbox" disabled> Tent/);
  assert.match(page.content, /window\.kit=1/);
  assert.deepEqual(page.tags, ["travel"]);
  assert.deepEqual(page.links, ["Dashboards/Garden.html"]);
  assert.deepEqual(page.sections.slice(1), ["Packing"]);
  assert.equal((await call("read_note", { path: created.path, section: "packing" })).structuredContent.text, "Tent Water See Garden Sensors .");

  const edited = await call("edit_note", { path: created.path, edits: [{ find: "Intro line.", replace: "Three days in the desert." }] });
  assert.equal(edited.isError, false);
  const missing = await call("edit_note", { path: created.path, edits: [{ find: "nowhere", replace: "x" }] });
  assert.equal(missing.isError, true);
  assert.match(missing.content[0].text, /couldn't find/);

  await call("set_section", { path: created.path, heading: "Packing", content: "- Hat" });
  await call("set_section", { path: created.path, heading: "Route", content: "Drive **I-70**." });
  const after = (await call("read_note", { path: created.path })).structuredContent.content;
  assert.match(after, /Three days in the desert/);
  assert.ok(!after.includes("Tent"));
  assert.ok(after.indexOf('id="route"') < after.lastIndexOf("</main>"));
  assert.match(after, /<strong>I-70<\/strong>/);
});

test("links resolve both ways, and related notes follow them", async () => {
  await call("write_note", { path: "Plans/Hub.md", content: "# Hub\nSee [[Weekend Plans]] and [garden](../Dashboards/Garden.html). #garden" });
  const links = (await call("note_links", { path: "Plans/Hub.md" })).structuredContent;
  assert.deepEqual(links.links.map((l) => l.path).sort(), ["Dashboards/Garden.html", "Plans/Weekend.md"]);
  const garden = (await call("note_links", { path: "Dashboards/Garden.html" })).structuredContent;
  assert.ok(garden.backlinks.some((l) => l.path === "Plans/Hub.md"));
  assert.ok(garden.related.some((r) => r.path === "Plans/Hub.md" && r.reasons.includes("linked")));
});

test("search ranks by section and names the section", async () => {
  await call("write_note", { path: "Notes/Soil.md", content: "# Soil\n## Compost\nCompost compost compost keeps beds healthy.\n## Water\nDrip lines." });
  const { results } = (await call("search_notes", { query: "compost" })).structuredContent;
  assert.equal(results[0].path, "Notes/Soil.md");
  assert.equal(results[0].section, "Compost");
});

test("capture appends to today's journal", async () => {
  await call("capture", { text: "Decided on drip irrigation.", date: "2026-12-04" });
  await call("capture", { text: "Ordered parts.", date: "2026-12-04" });
  const journal = (await call("read_note", { path: "Journal/2026-12-04.md" })).structuredContent;
  assert.equal(journal.title, "2026-12-04");
  assert.ok(journal.tags.includes("journal"));
  assert.match(journal.content, /- \d\d:\d\d Decided on drip irrigation\.\n- \d\d:\d\d Ordered parts\.\n$/);
});

test("share links open read-only for anyone, serve only the note's attachments, and can be turned off", async () => {
  const shared = (await call("share_note", { path: "Plans/Weekend.md" })).structuredContent;
  assert.match(shared.url, /^http:\/\/127\.0\.0\.1:\d+\/s\/[\w-]{20,}$/);
  assert.equal((await call("share_note", { path: "Plans/Weekend.md" })).structuredContent.url, shared.url);
  const page = await fetch(shared.url);
  assert.equal(page.status, 200);
  assert.match(page.headers.get("content-security-policy"), /^sandbox/);
  assert.equal(page.headers.get("x-robots-tag"), "noindex, nofollow");
  assert.match(await page.text(), /<h1>Weekend Plans<\/h1>/);

  await call("write_note", { path: "Plans/Attachments/map.txt", content: "map" });
  const attachment = await fetch(shared.url + "/Attachments/map.txt");
  assert.equal(attachment.status, 200);
  assert.equal(await attachment.text(), "map");
  assert.equal((await fetch(shared.url + "/../Dashboards/Garden.html")).status, 404);
  assert.equal((await fetch(shared.url + "/Garden.html")).status, 404);
  assert.equal((await fetch(`${base}/s/not-a-token`)).status, 404);
  assert.equal((await call("list_shares")).structuredContent.shares.length, 1);

  assert.equal((await call("unshare_note", { path: "Plans/Weekend.md" })).structuredContent.unshared, true);
  assert.equal((await fetch(shared.url)).status, 404);
});

test("projects are marked pages with a notes folder, listed active first", async () => {
  const created = (await call("create_project", { name: "Shed Build", summary: "A garden shed.", content: "## Next steps\n- [ ] Buy wood" })).structuredContent;
  assert.equal(created.path, "Projects/Shed Build.html");
  assert.equal(created.folder, "Projects/Shed Build");
  const page = (await call("read_note", { path: created.path })).structuredContent;
  assert.match(page.content, /<meta name="htmlnotes-kind" content="project">/);
  assert.equal(page.project, "active");
  await call("create_page", { title: "Lumber List", content: "2x4s", folder: created.folder });
  await call("create_project", { name: "Old Fence", status: "done" });
  const listed = (await call("list_projects")).structuredContent.projects;
  assert.deepEqual(listed.map(({ title, status, notes }) => [title, status, notes]), [["Shed Build", "active", 1], ["Old Fence", "done", 0]]);
  const paused = (await call("set_project_status", { path: created.path, status: "paused" })).structuredContent;
  assert.equal(paused.status, "paused");
  const reread = (await call("read_note", { path: created.path })).structuredContent.content;
  assert.equal(reread.match(/project-status/g).length, 1);
  const bad = await call("set_project_status", { path: created.path, status: "someday" });
  assert.equal(bad.isError, true);
  const found = (await call("search_notes", { query: "is:project shed" })).structuredContent.results;
  assert.deepEqual(found.map((result) => result.path), [created.path]);
  const overview = (await call("library_overview")).structuredContent;
  assert.deepEqual(overview.projects.map((project) => project.title), ["Shed Build"]);
});

test("tag_note adds and removes metadata tags without touching the file", async () => {
  const path = "Dashboards/Garden.html";
  const before = (await call("read_note", { path })).structuredContent;
  const tagged = (await call("tag_note", { path, add: ["#Outdoors", "plants"] })).structuredContent;
  assert.ok(tagged.tags.includes("outdoors") && tagged.tags.includes("plants"));
  const removed = (await call("tag_note", { path, remove: ["plants", before.tags[0]] })).structuredContent;
  assert.ok(!removed.tags.includes("plants"));
  assert.ok(removed.tags.includes(before.tags[0]));
  assert.match(removed.note, /written in the note itself/);
  const after = (await call("read_note", { path })).structuredContent;
  assert.equal(after.hash, before.hash);
  const search = (await call("search_notes", { query: "#outdoors" })).structuredContent.results;
  assert.deepEqual(search.map((result) => result.path), [path]);
});
