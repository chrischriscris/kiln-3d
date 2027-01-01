/// Changes that hands made in the window to what a program had written, taken over into what it writes now.
type Any = unknown;
type Fields = Record<string, Any>;
export type Change = { path: string; now: Any; made: Any; both: boolean };

const isFields = (x: Any): x is Fields => typeof x === "object" && x !== null && !Array.isArray(x);
const named = (x: Any): x is (Fields & { name: string })[] => Array.isArray(x) && x.length > 0 && x.every((o) => isFields(o) && typeof o.name === "string") && new Set(x.map((o: any) => o.name)).size === x.length;
export const same = (a: Any, b: Any): boolean => {
  if (a === b) return true;
  if (Array.isArray(a)) return Array.isArray(b) && a.length === b.length && a.every((x, i) => same(x, b[i]));
  if (!isFields(a) || !isFields(b)) return false;
  const keys = Object.keys(a);
  return keys.length === Object.keys(b).length && keys.every((k) => k in b && same(a[k], b[k]));
};

/// `made` is what the program gives now, `was` what it gave last time, and `now` that with what hands did to it since. Where both changed the
/// same thing it is as hands left it, and `both` says so.
export const merged = (was: Any, now: Any, made: Any): { doc: Any; changes: Change[] } => {
  const changes: Change[] = [];
  const go = (was: Any, now: Any, made: Any, path: string): Any => {
    if (same(was, now) || same(now, made)) return made;
    // Keys at some of the old times among new ones would be neither the one movement nor the other.
    const whole = /^animate\./.test(path);
    if (!whole && isFields(was) && isFields(now) && isFields(made)) {
      const out: Fields = {};
      for (const k of new Set([...Object.keys(made), ...Object.keys(now)])) {
        const v = go(was[k], now[k], made[k], path ? `${path}.${k}` : k);
        if (v !== undefined) out[k] = v;
      }
      return out;
    }
    if (named(was) && named(now) && named(made)) {
      const at = (l: { name: string }[], n: string) => l.find((o) => o.name === n), all = [...made.map((o) => o.name)];
      // What hands added goes after what it came after.
      now.forEach((o, i) => all.includes(o.name) || (at(was, o.name) ? null : all.splice(i ? all.indexOf(now[i - 1]!.name) + 1 || all.length : 0, 0, o.name)));
      // What the program doesn't have any more is gone, whatever was done to it.
      return all.map((n) => go(at(was, n), at(now, n), at(made, n), `${path}.${n}`)).filter((o) => o !== undefined);
    }
    changes.push({ path, now, made, both: !same(was, made) });
    return now;
  };
  return { doc: go(was, now, made, ""), changes };
};

const short = (x: Any) => {
  const s = JSON.stringify(x) ?? "nothing";
  return s.length > 90 ? `${s.slice(0, 87)}…` : s;
};
export const told = (file: string, c: Change) => `${file}: ${c.path} is ${short(c.now)}, by hand${c.both ? `; the program now says ${short(c.made)}` : c.made === undefined ? "" : `; the program says ${short(c.made)}`}`;
