/// Films that go by a voice, written in TypeScript. What comes out are Kiln's own files: a film, its scenes, and what
/// is drawn over them. Every time that is said with a word stays a word there, so `kiln check` and the window know it too.
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { basename, dirname, join, relative, resolve } from "node:path";
import { merged, same, told, type Change } from "./merge";
import { add, clamp, cross, dice, dot, sub, unit, type V3 } from "./shape";

export type Ease = "smooth" | "linear" | "in" | "out" | "in-out" | "hold" | [number, number, number, number];
export type Value = number | string | number[] | Record<string, unknown>;

// ---- What is said, and when.

type Said = { word: string; key: string; start: number; end: number; line: number };
const bare = (w: string) => w.toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");

/// A moment of the voice: a word, and maybe a bit before or after it.
export class Moment {
  constructor(private voice: Voice, private first: number, private words: number, private ended = false, private later = 0) {}
  /// In seconds, on the clock of the voice.
  get s() {
    return this.voice.words[this.ended ? this.first + this.words - 1 : this.first]![this.ended ? "end" : "start"] + this.later;
  }
  get end() {
    return new Moment(this.voice, this.first, this.words, true, this.later);
  }
  plus(s: number) {
    return new Moment(this.voice, this.first, this.words, this.ended, this.later + s);
  }
  minus(s: number) {
    return this.plus(-s);
  }
  /// As Kiln writes it, where the clock starts at `zero`: the words are counted from there.
  written(zero = 0) {
    const all = this.voice.words, phrase = all.slice(this.first, this.first + this.words).map((w) => w.key);
    let n = 0;
    for (let i = 0; i <= this.first; i++) if (phrase.every((k, q) => all[i + q]?.key === k) && all[i]!.start >= zero - 0.05) n++;
    const by = Math.round(this.later * 1000) / 1000;
    return `@${phrase.join(" ")}${n > 1 ? `#${n}` : ""}${this.ended ? ".end" : ""}${by > 0 ? "+" : ""}${by || ""}`;
  }
}
export type When = number | Moment;
export const seconds = (t: When) => (typeof t === "number" ? t : t.s);
export const later = (t: When, by: number): When => (typeof t === "number" ? t + by : t.plus(by));

export class Voice {
  words: Said[] = [];
  /// `file` is the recording, and `times` when each word is said, in frames or seconds, by lines.
  constructor(readonly file: string, readonly times: string) {
    const doc = JSON.parse(readFileSync(times, "utf8")), fps = doc.fps ?? 1;
    doc.segments.forEach((s: any, line: number) => {
      for (const w of s.words) if (bare(w.word)) this.words.push({ word: w.word, key: bare(w.word), start: w.start / fps, end: NaN, line });
      const own = this.words.filter((w) => w.line === line), over = doc.fps ? (s.from + s.durationInFrames) / fps : s.end;
      own.forEach((w, i) => (w.end = own[i + 1]?.start ?? over));
    });
  }
  /// One line of the script, counted from 1. Words are looked for in it alone, and one that isn't there is a mistake.
  line(n: number) {
    const from = this.words.findIndex((w) => w.line === n - 1), size = this.words.filter((w) => w.line === n - 1).length;
    if (from < 0) throw new Error(`the voice has no line ${n}`);
    const say = (phrase: string, nth = 1): Moment => {
      const keys = phrase.split(/\s+/).map(bare).filter(Boolean);
      for (let i = from, seen = 0; i + keys.length <= from + size; i++) if (keys.every((k, q) => this.words[i + q]!.key === k) && ++seen === nth) return new Moment(this, i, keys.length);
      throw new Error(`line ${n} doesn't say "${phrase}"${nth > 1 ? ` ${nth} times` : ""}: ${this.words.slice(from, from + size).map((w) => w.word).join(" ")}`);
    };
    return Object.assign(say, { first: new Moment(this, from, 1), last: new Moment(this, from + size - 1, 1).end });
  }
}

// ---- Things that change over time.

type Key = { t: When; v: Value; ease?: Ease };
const near = (a: number, b: number) => Math.abs(a - b) < 0.0005;

export class Scene {
  private tracks = new Map<string, Key[]>();
  private objects = new Map<string, Record<string, unknown>>();
  /// Times are those of the film everywhere here, also when a scene begins later. `from` is when it does.
  constructor(readonly from: When = 0) {}
  materials: Record<string, unknown> = {};
  meshes: Record<string, unknown> = {};
  lights: Record<string, unknown>[] = [];
  render: Record<string, unknown> = {};
  environment: Record<string, unknown> = {};
  camera: { position: V3; look_at: V3; fov: number } & Record<string, unknown> = { position: [0, -4, 0], look_at: [0, 0, 0], fov: 30 };

  /// Puts a thing into the scene. A `shape` that is a file is opened by itself.
  add(name: string, what: { shape: string; material?: string; [k: string]: unknown }) {
    if (this.objects.has(name)) throw new Error(`there are two things called ${name}`);
    let shape = what.shape;
    if (/\.(glb|obj|svg)$/.test(shape)) this.meshes[(shape = name)] = { file: resolve(what.shape) };
    this.objects.set(name, { name, ...what, shape });
    return new Thing(this, name);
  }
  /// What a thing was added with, to change it.
  objectOf(name: string) {
    const thing = this.objects.get(name);
    if (!thing) throw new Error(`there is nothing called ${name}`);
    return thing;
  }
  /// All that goes along with a thing, and with what goes along with it.
  family(name: string): string[] {
    return [...this.objects.values()].filter((o) => o.on === name).flatMap((o) => [o.name as string, ...this.family(o.name as string)]);
  }
  /// One more key. Keys come in order.
  key(path: string, t: When, v: Value, ease?: Ease) {
    const all = this.tracks.get(path) ?? [], last = all.at(-1);
    if (last && near(seconds(t), seconds(last.t))) {
      if (JSON.stringify(last.v) !== JSON.stringify(v)) throw new Error(`${path} would be in two places at ${seconds(t).toFixed(2)} s`);
      return this;
    }
    if (last && seconds(t) < seconds(last.t)) throw new Error(`${path} still changes until ${seconds(last.t).toFixed(2)} s, so it can't start at ${seconds(t).toFixed(2)} s`);
    all.push({ t, v, ease });
    this.tracks.set(path, all);
    return this;
  }
  moves(path: string) {
    return this.tracks.has(path);
  }
  /// What it is without keys, or after the last one.
  now(path: string): Value {
    const all = this.tracks.get(path);
    if (all) return all.at(-1)!.v;
    const [kind, name, ...rest] = path.split("."), at = kind === "objects" ? this.objects.get(name!) : kind === "camera" ? { [name!]: this.camera[name!] } : (this as any)[kind!]?.[name!];
    const v = (kind === "camera" ? [name!] : rest).reduce((o: any, k) => (Array.isArray(o) && isNaN(+k) ? o.find((x) => x.name === k) : o?.[k]), at);
    if (v !== undefined) return v;
    const usual: Record<string, Value> = { scale: 1, position: [0, 0, 0], rotation: [0, 0, 0] };
    return usual[rest.at(-1)!] ?? 0;
  }
  /// Goes from what it is now to `v`: starts at `at` and takes `by` seconds, or arrives at the moment `by`.
  to(path: string, v: Value, at: When, by: number | Moment = 0.5, ease?: Ease) {
    const from = this.now(path);
    this.key(path, at, from);
    return this.key(path, typeof by === "number" ? later(at, by) : by, v, ease);
  }
  /// Something that is worked out for every frame, with as few keys as do for `off`.
  follow(path: string, from: number, until: number, at: (t: number) => number | number[], off: number, fps = 30) {
    const n = Math.max(1, Math.round((until - from) * fps)), all = Array.from({ length: n + 1 }, (_, i) => [at(from + i / fps)].flat());
    const kept = new Set([0, n]);
    const split = (a: number, b: number) => {
      let worst = off, k = -1;
      const from = all[a]!, to = all[b]!;
      for (let i = a + 1; i < b; i++) {
        const t = (i - a) / (b - a), v = all[i]!;
        for (let c = 0; c < v.length; c++) {
          const d = Math.abs(v[c]! - from[c]! * (1 - t) - to[c]! * t);
          if (d > worst) (worst = d), (k = i);
        }
      }
      if (k > 0) kept.add(k), split(a, k), split(k, b);
    };
    split(0, n);
    for (const i of [...kept].sort((a, b) => a - b)) {
      const v = all[i]!.map((x) => +x.toFixed(4));
      this.key(path, +(from + i / fps).toFixed(4), v.length === 1 ? v[0]! : v, "linear");
    }
    return this;
  }
  /// What a track of numbers is at a time, for what has to keep to it, such as a mark on a moving picture.
  at(path: string, t: number): number[] {
    const all = this.tracks.get(path) ?? [], b = all.findIndex((k) => seconds(k.t) > t), list = (v: Value) => [v].flat() as number[];
    if (b <= 0) return list(b === 0 ? all[0]!.v : this.now(path));
    const [k, l] = [all[b - 1]!, all[b]!], u = (t - seconds(k.t)) / (seconds(l.t) - seconds(k.t));
    const s = l.ease === "linear" ? u : l.ease === "hold" ? 0 : u * u * (3 - 2 * u);
    return list(k.v).map((x, c) => x + (list(l.v)[c]! - x) * s);
  }
  /// Which way is up in the picture.
  up(t: number): V3 {
    const ahead = unit(sub(this.at("camera.look_at", t) as V3, this.at("camera.position", t) as V3));
    return cross(unit(cross(ahead, (this.camera.up as V3) ?? [0, 0, 1])), ahead);
  }
  /// Where a point is in the picture at a time: [across, up] from its middle, in heights of the picture.
  seen(p: V3, t: number): [number, number] {
    const eye = this.at("camera.position", t) as V3, ahead = unit(sub(this.at("camera.look_at", t) as V3, eye)), right = unit(cross(ahead, (this.camera.up as V3) ?? [0, 0, 1])), up = cross(right, ahead);
    const d = sub(p, eye), k = 1 / (2 * Math.tan((this.at("camera.fov", t)[0]! * Math.PI) / 360) * dot(d, ahead));
    return [dot(d, right) * k, dot(d, up) * k];
  }
  /// Where a point of a thing is at a time. `own` is as `kiln inspect` and ⌥-click in the window give it: from the thing's own place.
  point(name: string, own: V3, t: number): V3 {
    const all = (p: string) => this.at(`objects.${name}.${p}`, t), s = all("scale"), [a, b, c] = all("rotation").map((x) => (x * Math.PI) / 180) as V3;
    let [x, y, z] = own.map((v, k) => v * (s[k] ?? s[0]!)) as V3;
    [y, z] = [y * Math.cos(a) - z * Math.sin(a), y * Math.sin(a) + z * Math.cos(a)];
    [x, z] = [x * Math.cos(b) + z * Math.sin(b), z * Math.cos(b) - x * Math.sin(b)];
    [x, y] = [x * Math.cos(c) - y * Math.sin(c), x * Math.sin(c) + y * Math.cos(c)];
    return add([x, y, z], all("position") as V3);
  }
  look(at: When, by: number | Moment, to: { position?: V3; look_at?: V3; fov?: number }, ease?: Ease) {
    for (const [k, v] of Object.entries(to)) this.to(`camera.${k}`, v, at, by, ease);
    return this;
  }
  written(length: number, dir: string) {
    const zero = seconds(this.from);
    const animate: Record<string, Record<string, unknown>> = {};
    for (const [path, keys] of this.tracks) {
      const track: Record<string, unknown> = {};
      for (const k of keys) track[typeof k.t === "number" ? `${+Math.max(0, k.t - zero).toFixed(4)}s` : k.t.written(zero)] = k.ease ? { value: k.v, ease: k.ease } : k.v;
      if (Object.keys(track).length !== keys.length) throw new Error(`${path} has two keys at the same word`);
      animate[path] = track;
    }
    const meshes = Object.fromEntries(Object.entries(this.meshes).map(([k, m]: any) => [k, m.file ? { ...m, file: relative(dir, m.file) } : m]));
    const { render, environment, camera, lights, materials } = this;
    return { render: { ...render, duration: length }, camera, environment, lights, materials, meshes, objects: [...this.objects.values()], animate };
  }
}

/// A thing in a scene, and what it can do.
export class Thing {
  constructor(readonly scene: Scene, readonly name: string) {}
  private path = (p: string) => `objects.${this.name}.${p}`;
  key(p: string, t: When, v: Value, ease?: Ease) {
    this.scene.key(this.path(p), t, v, ease);
    return this;
  }
  to(p: string, v: Value, at: When, by?: number | Moment, ease?: Ease) {
    this.scene.to(this.path(p), v, at, by, ease);
    return this;
  }
  follow(p: string, from: number, until: number, at: (t: number) => number | number[], off: number) {
    this.scene.follow(this.path(p), from, until, at, off);
    return this;
  }
  /// A point on it that goes where it goes, for a mark. `own` is from its own place, as ⌥-click in the window and `kiln inspect` say.
  point(own: V3 = [0, 0, 0]) {
    return (t: number) => this.scene.point(this.name, own, t);
  }
  /// Goes through forms of a model as if they were one movement: `at` says how far it is, and `forms` has which form is
  /// whole at which value. The one that has no name is the model as it is.
  pose(forms: { at: number; name?: string }[], from: number, until: number, at: (t: number) => number) {
    forms.forEach((f, i) => {
      if (!f.name) return;
      const a = forms[i - 1]?.at ?? -Infinity, b = forms[i + 1]?.at ?? Infinity;
      this.follow(`morphs.${f.name}`, from, until, (t) => {
        const x = at(t);
        return x <= f.at ? (a === -Infinity ? 1 : clamp((x - a) / (f.at - a))) : b === Infinity ? 1 : clamp((b - x) / (b - f.at));
      }, 0.004);
    });
    return this;
  }
  /// Is there, or isn't, from one moment on.
  show(at: When, size: number | V3 = 1) {
    if (!this.scene.moves(this.path("scale"))) this.key("scale", this.scene.from, Array.isArray(size) ? [0, 0, 0] : 0);
    return this.key("scale", at, size, "hold");
  }
  hide(at: When) {
    const p = this.path("scale"), now = this.scene.now(p);
    if (!this.scene.moves(p)) this.key("scale", this.scene.from, now);
    return this.key("scale", at, Array.isArray(now) ? [0, 0, 0] : 0, "hold");
  }
}
/// Small things that run along a line, one after the other: `every` seconds a new one sets out, between two times, and
/// takes `takes` seconds. They come out of nothing and vanish at the end, so both ends belong inside of something.
export const stream = (scene: Scene, name: string, what: { shape: string; material: string; size: number }, line: V3[], run: { from: number; until: number; every: number; takes: number; wide?: number }) => {
  const r = dice(name.length * 77 + 5), n = Math.ceil((run.until - run.from) / run.every), wide = run.wide ?? 0.05, slots = Math.ceil(run.takes / run.every) + 1;
  const at = (u: number): V3 => {
    const x = clamp(u) * (line.length - 1), i = Math.min(line.length - 2, Math.floor(x)), t = x - i, p = (k: number) => line[clamp(k, 0, line.length - 1)]!;
    return [0, 1, 2].map((c) => {
      const [a, b, d, e] = [p(i - 1)[c]!, p(i)[c]!, p(i + 1)[c]!, p(i + 2)[c]!];
      return 0.5 * (2 * b + (d - a) * t + (2 * a - 5 * b + 4 * d - e) * t * t + (3 * b - a - 3 * d + e) * t * t * t);
    }) as V3;
  };
  for (let s = 0; s < Math.min(slots, n); s++) {
    const thing = scene.add(`${name} ${s}`, { shape: what.shape, material: what.material });
    thing.key("scale", scene.from, 0);
    for (let k = s; k < n; k += slots) {
      const a = Math.round((run.from + k * run.every) * 30) / 30, b = a + run.takes, off: V3 = [r() - 0.5, r() - 0.5, r() - 0.5], turn = [r() * 360, r() * 360, r() * 360], rate = r() * 300 - 150;
      const way = (t: number) => at((t - a) / run.takes), side = (t: number) => Math.sin(clamp((t - a) / run.takes) * Math.PI) * 2 * wide;
      thing.follow("position", a, b, (t) => way(t).map((x, c) => x + off[c]! * side(t)), 0.004).follow("rotation", a, b, (t) => turn.map((x) => x + rate * (t - a)), 4);
      thing.key("scale", a, 0).key("scale", a + 0.15, what.size).key("scale", b - 0.15, what.size).key("scale", b, 0);
    }
  }
};
/// Lights up for a moment, as when something new is there. Where layers have a colour of their own they hide what glows below, so such a
/// material lights up all over in its own colours.
export const flash = (scene: Scene, material: string, at: When, much = 0.8, color = "#fff6e6") => {
  const m = scene.materials[material] as { color?: unknown; layers?: { name?: string; color?: unknown }[] } | undefined;
  if (!m) throw new Error(`there is no material called ${material}`);
  const over = (m.layers ?? []).flatMap((l, i) => (l.color === undefined ? [] : [`materials.${material}.layers.${l.name ?? i}.glow`]));
  Object.assign(m, { emission: over.length ? m.color ?? color : color });
  for (const p of [`materials.${material}.emission_strength`, ...over]) scene.key(p, at, 0).key(p, later(at, 0.1), much, "out").key(p, later(at, 0.7), 0);
};
/// How far a squeeze is at a time: up in `up` seconds, held, and let go in `down`.
export type Beat = { at: number; up: number; hold: number; down: number; much: number };
export const beating = (beats: Beat[]) => (t: number) =>
  beats.reduce((m, b) => {
    const s = (x: number) => x * x * (3 - 2 * x);
    return Math.max(m, b.much * s(clamp((t - b.at) / b.up)) * (1 - s(clamp((t - b.at - b.up - b.hold) / b.down))));
  }, 0);

// ---- Marks: a loop drawn around something with a white marker, and its name written by hand.

export type Mark = { name: string; at: When; until: When; around?: { p: V3 | ((t: number) => V3); wide: number; tall: number }[]; label?: [number, number]; size?: number };
/// They are drawn, and wiped away in the same way at the end.
/// Without a `label` there are only loops, and without `around` only words.
/// Where the camera or the thing moves meanwhile, the loop goes along, and the line to its name with it.
/// A scene to lie over the film. It is 1 high, with its middle at 0.
const marker = (marks: Mark[], over: (t: number) => Scene) => {
  const drawing: Record<string, unknown>[] = [], animate: Record<string, Record<string, unknown>> = {};
  const movers = new Scene();
  // What moves is a thing of its own, drawn around its own middle.
  const line = (name: string, points: [number, number][], at: When, takes: number, until: When, width: number, moves = false) => {
    const own = { name: moves ? "line" : name, shape: "line", points: points.map((p) => p.map((x) => +x.toFixed(4))), curve: true, stroke: "#ffffff", width, trim: [0, 0] };
    if (moves) (movers.meshes[name] = { drawing: [own] }), movers.add(name, { shape: name });
    else drawing.push(own);
    animate[`meshes.${moves ? `${name}.drawing.line` : `marks.drawing.${name}`}.trim`] = { [say(at)]: [0, 0], [say(later(at, takes))]: { value: [0, 1], ease: "in-out" }, [say(later(until, -0.35))]: [0, 1], [say(until)]: [1, 1] };
  };
  const say = (t: When) => (typeof t === "number" ? `${+t.toFixed(3)}s` : t.written());
  marks.forEach((m, q) => {
    const start = seconds(m.at) + 0.3, end = Math.max(seconds(m.until), start), film = over(seconds(m.at));
    const size = m.size ?? 0.05, loops = (m.around ?? []).map((a) => {
      const where = (t: number) => (typeof a.p === "function" ? a.p(t) : a.p), c = (t: number) => film.seen(where(t), t);
      // How much larger things are there than at the start.
      const tall = (t: number) => Math.hypot(...sub([...film.seen(add(where(t), film.up(t), 0.01), t), 0], [...c(t), 0])), grown = (t: number) => tall(t) / tall(start);
      const times = Array.from({ length: Math.ceil((end - start) * 30) + 1 }, (_, i) => Math.min(start + i / 30, end)), [x, y] = c(start);
      return { c, grown, rx: a.wide / 2, ry: a.tall / 2, moves: times.some((t) => Math.hypot(c(t)[0] - x, c(t)[1] - y) > 0.004 || Math.abs(grown(t) - 1) > 0.03) };
    });
    // Its first pictures are from before `start`, when a thing may still be on its way.
    const along = (name: string, path: string, at: (t: number) => number | number[], off: number) => movers.follow(`objects.${name}.${path}`, start, end, at, off);
    loops.forEach(({ c: at, grown, rx, ry, moves }, k) => {
      const c = at(start), o = moves ? [0, 0] : c;
      const turn = Array.from({ length: 21 }, (_, i): [number, number] => {
        const a = 2.2 - (i / 18.6) * Math.PI * 2, w = 1 + 0.045 * Math.sin(a * 3 + q + k) + 0.012 * (i / 20);
        return [o[0]! + Math.cos(a) * rx * w + i * 0.0003, o[1]! + Math.sin(a) * ry * w];
      });
      line(`m${q} loop ${k}`, turn, later(m.at, k * 0.12), 0.45, m.until, 0.0048, moves);
      if (moves) along(`m${q} loop ${k}`, "position", (t) => [at(t)[0], 0, at(t)[1]], 0.0006), along(`m${q} loop ${k}`, "scale", grown, 0.006);
      if (!m.label) return;
      // From the loop to the name, bent a little.
      const label = m.label, side = k % 2 ? -0.1 : 0.1;
      const ends = (t: number): [[number, number], [number, number]] => {
        const c = at(t), g = moves ? grown(t) : 1, to = label[1] + size * (label[1] > c[1] ? -0.3 : 0.85);
        const d: [number, number] = [label[0] - c[0], to - c[1]], l = Math.hypot(d[0] / (rx * g), d[1] / (ry * g)) / 1.06;
        return [[c[0] + d[0] / l, c[1] + d[1] / l], [label[0] + (c[0] - label[0]) * 0.18, to]];
      };
      const [a, z] = ends(start), n = [-(z[1] - a[1]), z[0] - a[0]];
      const name = `m${q} arm ${k}`, arm: [number, number][] = [a, [(a[0] + z[0]) / 2 + n[0]! * side, (a[1] + z[1]) / 2 + n[1]! * side], z];
      line(name, moves ? arm.map((p): [number, number] => [p[0] - z[0], p[1] - z[1]]) : arm, later(m.at, 0.35 + k * 0.12), 0.25, m.until, 0.0034, moves);
      if (!moves) return;
      // It holds on to the name, and turns and stretches to where the loop is.
      const way = (t: number) => ends(t).reduce((a, z) => [z[0] - a[0], z[1] - a[1]]) as [number, number], [sx, sy] = way(start), was = Math.atan2(sy, sx);
      let turned = 0;
      along(name, "position", (t) => [ends(t)[1][0], 0, ends(t)[1][1]], 0.0006);
      along(name, "scale", (t) => Math.hypot(...way(t)) / Math.hypot(sx, sy), 0.006);
      // Turning about y goes the other way round in the picture.
      along(name, "rotation", (t) => {
        const a = ((was - Math.atan2(way(t)[1], way(t)[0])) * 180) / Math.PI;
        return [0, (turned = a - 360 * Math.round((a - turned) / 360)), 0];
      }, 0.3);
    });
    if (!m.label) return;
    // It is written for three quarters of a second and wiped for a third of one.
    const there = seconds(m.until) - seconds(m.at);
    if (there < 1.5) throw new Error(`the name "${m.name}" is only there for ${there.toFixed(1)} s, which is too short to read: let it stay longer`);
    const name = `m${q} name`;
    drawing.push({ name, shape: "text", text: m.name, font: "hand", size, position: m.label, fill: "#ffffff", stroke: "#ffffff", width: size * 0.03, way: "draw", shown: 0 });
    const t = later(m.at, loops.length ? 0.25 : 0);
    animate[`meshes.marks.drawing.${name}.shown`] = { [say(t)]: 0, [say(later(t, 0.5))]: { value: 1, ease: "linear" }, [say(later(m.until, -0.35))]: 1, [say(m.until)]: 0 };
  });
  const moving = movers.written(0, ".");
  return {
    camera: { position: [0, -5, 0], look_at: [0, 0, 0], flat: true, tall: 1 },
    look: { style: "flat" },
    meshes: { ...(drawing.length ? { marks: { drawing } } : {}), ...movers.meshes }, objects: [...(drawing.length ? [{ name: "marks", shape: "marks" }] : []), ...moving.objects], animate: { ...animate, ...moving.animate },
  };
};

// ---- The film.

export type Sound = Record<string, unknown> & { name: string; at?: When | When[]; length?: When };
export class Film {
  private shots: { name: string; scene: Scene; until: When; more: Record<string, unknown> }[] = [];
  marks: Mark[] = [];
  sounds: Sound[] = [];
  constructor(readonly voice: Voice, readonly render: Record<string, unknown>, readonly captions: Record<string, unknown> | boolean = true) {}
  /// A scene, from where the last one ended until a moment of the voice.
  shot(name: string, scene: Scene, until: When, more: Record<string, unknown> = {}) {
    const before = this.shots.at(-1)?.until ?? 0;
    if (Math.abs(seconds(before) - seconds(scene.from)) > 0.001) throw new Error(`the scene of ${name} begins at ${seconds(scene.from).toFixed(2)} s, but its shot at ${seconds(before).toFixed(2)} s`);
    this.shots.push({ name, scene, until, more });
  }
  /// Writes everything next to `path`, and gives the path back. What was changed by hand in these files since last time stays as it is, unless
  /// `anew` says otherwise or the program is run with `--anew`.
  write(path: string, { anew = process.argv.includes("--anew") } = {}) {
    const dir = dirname(resolve(path)), file = (f: string) => relative(dir, resolve(f)), said = (t: When) => (typeof t === "number" ? +t.toFixed(3) : t.written());
    const voice = { file: file(this.voice.file), words: file(this.voice.times) }, kept: [string, Change][] = [];
    mkdirSync(join(dir, ".made"), { recursive: true });
    const save = (name: string, doc: unknown) => {
      const out = join(dir, name), before = join(dir, ".made", name), read = (f: string) => (existsSync(f) ? readFileSync(f, "utf8") : ""), text = (d: unknown) => JSON.stringify(d, null, 1) + "\n";
      const made = text(doc), now = read(out), was = read(before);
      let next = made;
      if (!anew && now && was && now !== was) {
        const all = merged(JSON.parse(was), JSON.parse(now), JSON.parse(made));
        all.changes.forEach((c) => kept.push([name, c]));
        next = same(all.doc, JSON.parse(now)) ? now : text(all.doc);
      }
      // Whoever watches these files needs to look only at those that changed.
      if (next !== now) writeFileSync(out, next);
      if (made !== was) writeFileSync(before, made);
    };
    // Below a shot that fades in, the one before goes on for as long. With the voice in it, each scene also works by itself.
    this.shots.forEach((s, i) => {
      const from = +seconds(s.scene.from).toFixed(4);
      const scene = s.scene.written(+(seconds(s.until) - seconds(s.scene.from) + ((this.shots[i + 1]?.more.fade as number) ?? 0)).toFixed(3), dir);
      save(`${s.name}.json`, { voice: { ...voice, ...(from ? { from } : {}) }, ...scene, render: { ...this.render, ...scene.render } });
    });
    if (this.marks.length) save("marks.json", marker(this.marks, (t) => this.shots.find((q) => seconds(q.until) > t)!.scene));
    const captions = typeof this.captions === "object" && typeof this.captions.font === "string" && /\.(ttf|otf)$/.test(this.captions.font) ? { ...this.captions, font: file(this.captions.font) } : this.captions;
    // The marks end with the last of them: whatever they lie over is made again when it moves.
    save(basename(path), {
      render: this.render, voice, captions,
      shots: this.shots.map((s) => ({ name: s.name, scene: `${s.name}.json`, length: s.more.length ?? (typeof s.until === "number" ? +(s.until - seconds(s.scene.from)).toFixed(6) : s.until.written(seconds(s.scene.from))), ...s.more })),
      ...(this.marks.length ? { titles: [{ name: "marks", scene: "marks.json", at: 0, length: said(this.marks.map((m) => m.until).reduce((x, y) => (seconds(y) > seconds(x) ? y : x))) }] } : {}),
      sounds: this.sounds.map((s) => ({ ...s, ...(s.file ? { file: file(s.file as string) } : {}), ...(s.at === undefined ? {} : { at: Array.isArray(s.at) ? s.at.map(said) : said(s.at) }), ...(s.length === undefined ? {} : { length: said(s.length) }) })),
    });
    if (kept.length) console.error(["Changed by hand, and kept. Put it into the program, or run it with --anew to let go of it:", ...kept.map(([f, c]) => `  ${told(f, c)}`)].join("\n"));
    return path;
  }
}
