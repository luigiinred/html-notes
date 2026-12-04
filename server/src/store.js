import { createHash } from "node:crypto";
import { mkdir, readdir, readFile, rename, rm, stat, writeFile } from "node:fs/promises";
import path from "node:path";

export const MAX_FILE_BYTES = 25 * 1024 * 1024;
const INTERNAL = new Set([".trash", ".token", ".tmp", ".shares.json"]);

export class PathError extends Error {}

/** Turns a client path into a safe relative path, or throws. `.htmlnotes/` is the only hidden folder clients may touch. */
export function cleanPath(raw) {
  if (typeof raw !== "string" || raw.length === 0 || raw.length > 1024 || raw.includes("\0")) {
    throw new PathError("Invalid path");
  }
  const parts = raw.replaceAll("\\", "/").split("/").filter((part) => part.length > 0);
  if (parts.length === 0) throw new PathError("Invalid path");
  for (const [index, part] of parts.entries()) {
    if (part === "." || part === "..") throw new PathError("Invalid path");
    if (part.startsWith(".") && !(index === 0 && part === ".htmlnotes" && parts.length > 1)) {
      throw new PathError("Hidden files aren't synced");
    }
  }
  return parts.join("/");
}

export class Store {
  constructor(root) {
    this.root = path.resolve(root);
    this.hashes = new Map();
  }

  async init() {
    await mkdir(path.join(this.root, ".trash"), { recursive: true });
    await mkdir(path.join(this.root, ".tmp"), { recursive: true });
  }

  absolute(relative) {
    const full = path.resolve(this.root, relative);
    if (!full.startsWith(this.root + path.sep)) throw new PathError("Invalid path");
    return full;
  }

  async hashOf(relative, info) {
    const cached = this.hashes.get(relative);
    if (cached && cached.mtimeMs === info.mtimeMs && cached.size === info.size) return cached.hash;
    const hash = sha256(await readFile(this.absolute(relative)));
    this.hashes.set(relative, { hash, mtimeMs: info.mtimeMs, size: info.size });
    return hash;
  }

  async manifest() {
    const files = [];
    const walk = async (directory, prefix) => {
      let entries;
      try {
        entries = await readdir(directory, { withFileTypes: true });
      } catch {
        return;
      }
      for (const entry of entries) {
        if (prefix === "" && INTERNAL.has(entry.name)) continue;
        if (entry.name.startsWith(".") && !(prefix === "" && entry.name === ".htmlnotes")) continue;
        const relative = prefix ? `${prefix}/${entry.name}` : entry.name;
        const full = path.join(directory, entry.name);
        if (entry.isDirectory()) {
          await walk(full, relative);
        } else if (entry.isFile()) {
          const info = await stat(full);
          files.push({ path: relative, size: info.size, modified: Math.round(info.mtimeMs), hash: await this.hashOf(relative, info) });
        }
      }
    };
    await walk(this.root, "");
    files.sort((a, b) => a.path.localeCompare(b.path));
    return files;
  }

  async current(relative) {
    try {
      const info = await stat(this.absolute(relative));
      if (!info.isFile()) return null;
      return { hash: await this.hashOf(relative, info), size: info.size, modified: Math.round(info.mtimeMs) };
    } catch {
      return null;
    }
  }

  async read(relative) {
    return readFile(this.absolute(relative));
  }

  /** Writes atomically. `expected` is the hash the client last saw: `""` means "must not exist yet", undefined skips the check. */
  async write(relative, data, expected) {
    const existing = await this.current(relative);
    if (expected !== undefined && (existing?.hash ?? "") !== expected) {
      return { conflict: true, current: existing };
    }
    const target = this.absolute(relative);
    await mkdir(path.dirname(target), { recursive: true });
    const temp = path.join(this.root, ".tmp", `${process.pid}-${Date.now()}-${Math.random().toString(36).slice(2)}`);
    await writeFile(temp, data);
    await rename(temp, target);
    const info = await stat(target);
    const hash = sha256(data);
    this.hashes.set(relative, { hash, mtimeMs: info.mtimeMs, size: info.size });
    return { conflict: false, current: { hash, size: info.size, modified: Math.round(info.mtimeMs) } };
  }

  /** Moves the file to `.trash` rather than deleting it. */
  async remove(relative, expected) {
    const existing = await this.current(relative);
    if (!existing) return { conflict: false, removed: false };
    if (expected !== undefined && existing.hash !== expected) return { conflict: true, current: existing };
    const trashed = path.join(this.root, ".trash", `${Date.now()}-${relative.replaceAll("/", "__")}`);
    await rename(this.absolute(relative), trashed);
    this.hashes.delete(relative);
    await this.pruneEmptyParents(path.dirname(this.absolute(relative)));
    return { conflict: false, removed: true };
  }

  async pruneEmptyParents(directory) {
    let current = directory;
    while (current.startsWith(this.root + path.sep)) {
      try {
        if ((await readdir(current)).length > 0) return;
        await rm(current, { recursive: false, force: true });
      } catch {
        return;
      }
      current = path.dirname(current);
    }
  }
}

export function sha256(data) {
  return createHash("sha256").update(data).digest("hex");
}
