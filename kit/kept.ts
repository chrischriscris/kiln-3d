/// What takes long to work out, kept from one run to the next, so that a small change shows at once.
import { deserialize, serialize } from "bun:jsc";
import { existsSync, mkdirSync, readFileSync, readdirSync, renameSync, statSync, unlinkSync, utimesSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";

const FOLDER = process.env.KILN_KEPT ?? join(import.meta.dir, "node_modules/.cache/kept"), MOST = 300;
const scanner = new Bun.Transpiler({ loader: "ts" });

/// A program with all of its own files that it needs.
const sources = (file: string, seen = new Set<string>()) => {
  if (seen.has(file)) return seen;
  seen.add(file);
  for (const i of scanner.scanImports(readFileSync(file, "utf8"))) {
    if (!i.path.startsWith(".")) continue;
    const at = resolve(dirname(file), i.path), found = [at, `${at}.ts`, join(at, "index.ts")].find((p) => p.endsWith(".ts") && existsSync(p));
    if (found) sources(found, seen);
  }
  return seen;
};

/// What `make` gives, or gave before. It is made again when something in `uses` is different, which has to be all that it goes by, or when
/// `file` changes or anything that it imports.
export const kept = <T>(file: string, uses: unknown, make: () => T): T => {
  const h = new Bun.CryptoHasher("sha1");
  for (const f of sources(file)) h.update(readFileSync(f));
  h.update(make.toString()).update(new Uint8Array(serialize(uses)));
  const path = join(FOLDER, h.digest("hex"));
  try {
    const was = deserialize(readFileSync(path)) as T, now = new Date();
    utimesSync(path, now, now);
    return was;
  } catch {}
  const out = make();
  mkdirSync(FOLDER, { recursive: true });
  // Another run may be reading it.
  writeFileSync(`${path}.${process.pid}`, new Uint8Array(serialize(out)));
  renameSync(`${path}.${process.pid}`, path);
  const all = readdirSync(FOLDER).map((f) => join(FOLDER, f));
  if (all.length > MOST) all.map((f) => [statSync(f).mtimeMs, f] as const).sort((a, b) => a[0] - b[0]).slice(0, all.length - MOST).forEach(([, f]) => unlinkSync(f));
  return out;
};
