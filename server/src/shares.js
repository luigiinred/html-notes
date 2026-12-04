/** Read-only share links for single notes. Tokens live in the data folder's `.shares.json`, which is never synced or served. */
import { randomBytes } from "node:crypto";
import { readFile, rename, writeFile } from "node:fs/promises";
import path from "node:path";

export class Shares {
  constructor(root) {
    this.file = path.join(root, ".shares.json");
    this.links = null;
  }

  async load() {
    if (this.links) return this.links;
    try {
      this.links = JSON.parse(await readFile(this.file, "utf8")).links ?? {};
    } catch {
      this.links = {};
    }
    return this.links;
  }

  async save() {
    const temp = `${this.file}.${process.pid}.tmp`;
    await writeFile(temp, JSON.stringify({ links: this.links }, null, 2), { mode: 0o600 });
    await rename(temp, this.file);
  }

  /** The note's existing link, or a new one. */
  async share(notePath) {
    const links = await this.load();
    const existing = Object.entries(links).find(([, link]) => link.path === notePath);
    if (existing) return { token: existing[0], ...existing[1] };
    const token = randomBytes(18).toString("base64url");
    links[token] = { path: notePath, created: new Date().toISOString() };
    await this.save();
    return { token, ...links[token] };
  }

  async unshare(notePath) {
    const links = await this.load();
    const tokens = Object.keys(links).filter((token) => links[token].path === notePath);
    for (const token of tokens) delete links[token];
    if (tokens.length) await this.save();
    return tokens.length > 0;
  }

  async find(token) {
    const links = await this.load();
    return Object.hasOwn(links, token) ? links[token] : null;
  }

  async list() {
    return Object.entries(await this.load()).map(([token, link]) => ({ token, ...link }));
  }
}
