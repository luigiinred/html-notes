import { randomBytes, timingSafeEqual } from "node:crypto";
import { readFile, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { handleMessage } from "./mcp.js";
import { handleWeb, webAuth } from "./web.js";
import { NoteIndex } from "./notes.js";
import { MAX_FILE_BYTES, PathError, Store, cleanPath } from "./store.js";
import { Shares } from "./shares.js";
import { markdownPage } from "./pages.js";

const TYPES = {
  html: "text/html; charset=utf-8", htm: "text/html; charset=utf-8", md: "text/markdown; charset=utf-8",
  txt: "text/plain; charset=utf-8", json: "application/json", js: "text/javascript", css: "text/css",
  csv: "text/csv", svg: "image/svg+xml", png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp",
};

/** The token comes from NOTES_TOKEN, or is generated once and kept in the data folder. */
export async function loadToken(dataDir, fromEnv) {
  if (fromEnv) return { token: fromEnv, generated: false };
  const file = path.join(dataDir, ".token");
  try {
    const saved = (await readFile(file, "utf8")).trim();
    if (saved) return { token: saved, generated: false };
  } catch {}
  const token = randomBytes(24).toString("base64url");
  await writeFile(file, token + "\n", { mode: 0o600 });
  return { token, generated: true };
}

export function createApp({ store, token, web = true, webPassword, publicURL = process.env.PUBLIC_URL }) {
  const expected = Buffer.from(token);
  const auth = webAuth(webPassword || token);
  const index = new NoteIndex(store);
  const shares = new Shares(store.root);
  const baseURL = (request) => (publicURL || `${request.headers["x-forwarded-proto"] === "https" ? "https" : "http"}://${request.headers["x-forwarded-host"] ?? request.headers.host ?? "localhost"}`).replace(/\/+$/, "");

  /** A shared note, and files in its folder's Attachments, for anyone with the link. */
  const serveShare = async (request, response, url) => {
    const [, , token = "", ...rest] = url.pathname.split("/");
    const link = await shares.find(token);
    if (!link || !(await store.current(link.path))) return send(response, 404, "This link isn't shared anymore.");
    const headers = { "cache-control": "no-store", "referrer-policy": "no-referrer", "x-robots-tag": "noindex, nofollow" };
    const folder = link.path.includes("/") ? link.path.slice(0, link.path.lastIndexOf("/") + 1) : "";
    if (rest.length) {
      const relative = cleanPath(folder + decodeURIComponent(rest.join("/")));
      if (!relative.startsWith(folder + "Attachments/") || !(await store.current(relative))) return send(response, 404, "Not found");
      const ext = relative.split(".").pop()?.toLowerCase() ?? "";
      response.writeHead(200, { ...headers, "content-type": TYPES[ext] ?? "application/octet-stream", "content-security-policy": "sandbox", "x-content-type-options": "nosniff" });
      return response.end(await store.read(relative));
    }
    const source = (await store.read(link.path)).toString("utf8");
    const note = (await index.notes()).find((candidate) => candidate.path === link.path);
    const base = `<base href="/s/${token}/">`;
    const html = note?.type === "html"
      ? (/<head\b[^>]*>/i.test(source) ? source.replace(/<head\b[^>]*>/i, (head) => `${head}${base}`) : base + source)
      : markdownPage(note?.title ?? "Note", source).replace("<head>", `<head>${base}`);
    // Shared pages run their own scripts in an opaque origin, away from the web view's session.
    response.writeHead(200, { ...headers, "content-type": "text/html; charset=utf-8", "content-security-policy": "sandbox allow-scripts allow-popups allow-modals" });
    return response.end(request.method === "HEAD" ? undefined : html);
  };

  const authorized = (request) => {
    const header = request.headers.authorization ?? "";
    const given = Buffer.from(header.startsWith("Bearer ") ? header.slice(7) : "");
    return given.length === expected.length && timingSafeEqual(given, expected);
  };

  const send = (response, status, body, headers = {}) => {
    const isJSON = typeof body === "object" && !Buffer.isBuffer(body);
    response.writeHead(status, { "content-type": isJSON ? "application/json" : "text/plain; charset=utf-8", "cache-control": "no-store", ...headers });
    response.end(isJSON ? JSON.stringify(body) : body);
  };

  const readBody = (request) => new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    request.on("data", (chunk) => {
      size += chunk.length;
      if (size > MAX_FILE_BYTES) {
        reject(Object.assign(new Error("File too large"), { status: 413 }));
        request.destroy();
      } else {
        chunks.push(chunk);
      }
    });
    request.on("end", () => resolve(Buffer.concat(chunks)));
    request.on("error", reject);
  });

  const ifMatch = (request) => {
    const value = request.headers["if-match"];
    if (value === undefined) return undefined;
    return value === "*" ? undefined : String(value).replaceAll('"', "");
  };

  return createServer(async (request, response) => {
    try {
      const url = new URL(request.url ?? "/", "http://localhost");
      if (url.pathname === "/api/health") return send(response, 200, { ok: true, app: "html-notes-server", version: 1 });
      if (url.pathname.startsWith("/s/") && (request.method === "GET" || request.method === "HEAD")) return await serveShare(request, response, url);
      if (web && !url.pathname.startsWith("/api/") && url.pathname !== "/mcp" && await handleWeb(request, response, url, { store, index, send, auth, readBody })) return;
      if (!authorized(request)) return send(response, 401, { error: "Missing or wrong token" }, { "www-authenticate": "Bearer" });

      if (url.pathname === "/mcp") {
        if (request.method !== "POST") return send(response, 405, { error: "Use POST for MCP" }, { allow: "POST" });
        let body;
        try {
          body = JSON.parse((await readBody(request)).toString("utf8"));
        } catch {
          return send(response, 400, { jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error" } });
        }
        const context = { store, index, shares, publicBase: baseURL(request) };
        const replies = Array.isArray(body)
          ? (await Promise.all(body.map((message) => handleMessage(message, context)))).filter(Boolean)
          : [await handleMessage(body, context)].filter(Boolean);
        if (replies.length === 0) {
          response.writeHead(202);
          return response.end();
        }
        return send(response, 200, Array.isArray(body) ? replies : replies[0]);
      }

      if (url.pathname === "/api/manifest" && request.method === "GET") {
        return send(response, 200, { files: await store.manifest(), serverTime: Date.now() });
      }

      if (url.pathname.startsWith("/api/files/")) {
        const relative = cleanPath(decodeURIComponent(url.pathname.slice("/api/files/".length)));
        switch (request.method) {
          case "GET": {
            const current = await store.current(relative);
            if (!current) return send(response, 404, { error: "Not found" });
            const ext = relative.split(".").pop()?.toLowerCase() ?? "";
            return send(response, 200, await store.read(relative), { "content-type": TYPES[ext] ?? "application/octet-stream", etag: `"${current.hash}"` });
          }
          case "PUT": {
            const result = await store.write(relative, await readBody(request), ifMatch(request));
            if (result.conflict) return send(response, 409, { error: "Changed on the server", current: result.current });
            return send(response, 200, { path: relative, ...result.current }, { etag: `"${result.current.hash}"` });
          }
          case "DELETE": {
            const result = await store.remove(relative, ifMatch(request));
            if (result.conflict) return send(response, 409, { error: "Changed on the server", current: result.current });
            return send(response, 200, { path: relative, removed: result.removed });
          }
          default:
            return send(response, 405, { error: "Method not allowed" });
        }
      }
      return send(response, 404, { error: "Not found" });
    } catch (error) {
      if (error instanceof PathError) return send(response, 400, { error: error.message });
      if (error?.status) return send(response, error.status, { error: error.message });
      console.error(error);
      return send(response, 500, { error: "Server error" });
    }
  });
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const dataDir = path.resolve(process.env.DATA_DIR ?? "./data");
  const store = new Store(dataDir);
  await store.init();
  const { token, generated } = await loadToken(dataDir, process.env.NOTES_TOKEN);
  const port = Number(process.env.PORT ?? 8787);
  const host = process.env.HOST ?? "0.0.0.0";
  const web = process.env.WEB_UI !== "off";
  const webPassword = process.env.WEB_PASSWORD;
  createApp({ store, token, web, webPassword }).listen(port, host, () => {
    console.log(`Leaf Notes server on http://${host}:${port}, storing notes in ${dataDir}`);
    if (web) console.log(`Web view at http://localhost:${port}/ (sign in with ${webPassword ? "WEB_PASSWORD" : "the token"})`);
    console.log(generated ? `Generated a token. Enter it in the app: ${token}` : `Token loaded from ${process.env.NOTES_TOKEN ? "NOTES_TOKEN" : path.join(dataDir, ".token")}`);
  });
}
