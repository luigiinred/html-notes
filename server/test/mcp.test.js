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
  assert.deepEqual(list.tools.map((tool) => tool.name), ["library_overview", "search_notes", "list_notes", "read_note", "write_note", "delete_note", "list_comments", "add_comment", "reply_to_comment", "resolve_comment"]);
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
