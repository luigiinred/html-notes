import assert from "node:assert/strict";
import { mkdtemp, readdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { after, before, test } from "node:test";
import { createApp, loadToken } from "../src/server.js";
import { Store, cleanPath, sha256 } from "../src/store.js";

let server;
let base;
let dataDir;
const token = "test-token";
const auth = { authorization: `Bearer ${token}` };

before(async () => {
  dataDir = await mkdtemp(path.join(tmpdir(), "html-notes-server-"));
  const store = new Store(dataDir);
  await store.init();
  server = createApp({ store, token });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(() => server.close());

const put = (file, body, headers = {}) => fetch(`${base}/api/files/${encodeURI(file)}`, { method: "PUT", body, headers: { ...auth, ...headers } });

test("health needs no token, everything else does", async () => {
  assert.equal((await fetch(`${base}/api/health`)).status, 200);
  assert.equal((await fetch(`${base}/api/manifest`)).status, 401);
  assert.equal((await fetch(`${base}/api/manifest`, { headers: { authorization: "Bearer nope" } })).status, 401);
});

test("put, get, and list a note", async () => {
  const response = await put("Work/Board One.html", "<title>Board</title>");
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.hash, sha256("<title>Board</title>"));

  const read = await fetch(`${base}/api/files/Work/Board%20One.html`, { headers: auth });
  assert.equal(await read.text(), "<title>Board</title>");
  assert.match(read.headers.get("content-type"), /text\/html/);

  const manifest = await (await fetch(`${base}/api/manifest`, { headers: auth })).json();
  assert.deepEqual(manifest.files.map((file) => file.path), ["Work/Board One.html"]);
});

test("If-Match guards against overwriting someone else's change", async () => {
  const first = await (await put("plan.md", "one")).json();
  assert.equal((await put("plan.md", "two", { "if-match": first.hash })).status, 200);
  const stale = await put("plan.md", "three", { "if-match": first.hash });
  assert.equal(stale.status, 409);
  assert.equal((await stale.json()).current.hash, sha256("two"));
  assert.equal((await put("plan.md", "new", { "if-match": "" })).status, 409);
});

test("delete moves the file to the trash", async () => {
  const created = await (await put("Old/gone.txt", "bye")).json();
  const response = await fetch(`${base}/api/files/Old/gone.txt`, { method: "DELETE", headers: { ...auth, "if-match": created.hash } });
  assert.equal(response.status, 200);
  assert.equal((await fetch(`${base}/api/files/Old/gone.txt`, { headers: auth })).status, 404);
  assert.ok((await readdir(path.join(dataDir, ".trash"))).some((name) => name.endsWith("Old__gone.txt")));
});

test("metadata syncs but other hidden paths and traversal are refused", async () => {
  assert.equal((await put(".htmlnotes/library.json", "{}")).status, 200);
  assert.equal((await put(".secret", "x")).status, 400);
  assert.equal((await put("a/.git/config", "x")).status, 400);
  assert.equal((await fetch(`${base}/api/files/..%2F..%2Fetc%2Fpasswd`, { headers: auth })).status, 400);
  const manifest = await (await fetch(`${base}/api/manifest`, { headers: auth })).json();
  assert.ok(manifest.files.some((file) => file.path === ".htmlnotes/library.json"));
  assert.ok(!manifest.files.some((file) => file.path.startsWith(".trash")));
});

test("cleanPath", () => {
  assert.equal(cleanPath("a//b/c.md"), "a/b/c.md");
  assert.throws(() => cleanPath("../x"));
  assert.throws(() => cleanPath(".htmlnotes"));
  assert.throws(() => cleanPath(""));
});

test("a generated token is reused", async () => {
  const directory = await mkdtemp(path.join(tmpdir(), "html-notes-token-"));
  const first = await loadToken(directory);
  const second = await loadToken(directory);
  assert.ok(first.generated);
  assert.equal(second.token, first.token);
  assert.equal((await loadToken(directory, "env")).token, "env");
});
