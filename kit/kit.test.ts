import { expect, test } from "bun:test";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Film, Scene, Voice } from "./index";
import { kept } from "./kept";
import { face, halve, pipe, skin, solidOf } from "./shape";

const dir = mkdtempSync(join(tmpdir(), "kit-"));
const words = (from: number, ...all: string[]) => all.map((word, i) => ({ word, start: from + i * 15 }));
writeFileSync(join(dir, "words.json"), JSON.stringify({
  fps: 30, totalFrames: 150,
  segments: [{ from: 0, durationInFrames: 60, words: words(0, "La", "puerta,", "¿sí?") }, { from: 60, durationInFrames: 90, words: words(60, "Otra", "Puerta", "más.") }],
}));
const voice = new Voice(join(dir, "voice.wav"), join(dir, "words.json"));

test("a word is looked for in its own line, and counted as Kiln counts", () => {
  const door = voice.line(2)("puerta");
  expect(door.s).toBe(2.5);
  expect(door.written()).toBe("@puerta#2");
  expect(door.written(2)).toBe("@puerta");
  expect(door.end.minus(0.1).written()).toBe("@puerta#2.end-0.1");
  expect(voice.line(1)("sí").end.s).toBe(2);
  expect(() => voice.line(1)("más")).toThrow(`line 1 doesn't say "más": La puerta, ¿sí?`);
});

test("movement starts from where a thing is, and can't overlap", () => {
  const s = new Scene(), ball = s.add("ball", { shape: "sphere", position: [1, 0, 0] });
  ball.to("position", [2, 0, 0], voice.line(1)("puerta"), 1);
  expect(() => ball.to("position", [3, 0, 0], 1)).toThrow("still changes until 1.50 s");
  ball.hide(3);
  const { animate } = s.written(5, dir);
  expect(animate["objects.ball.position"]).toEqual({ "@puerta": [1, 0, 0], "@puerta+1": [2, 0, 0] });
  expect(Object.keys(animate["objects.ball.scale"]!)).toEqual(["0s", "3s"]);
  expect(s.at("objects.ball.position", 1)[0]).toBeCloseTo(1.5);
});

test("what is worked out for every frame keeps few keys, and stays true", () => {
  const s = new Scene(), at = (t: number) => Math.sin(t * 3);
  s.follow("objects.a.scale", 0, 4, at, 0.01);
  const keys = Object.keys(s.written(4, dir).animate["objects.a.scale"]!);
  expect(keys.length).toBeLessThan(60);
  for (let t = 0; t <= 4; t += 0.1) expect(Math.abs(s.at("objects.a.scale", t)[0]! - at(t))).toBeLessThan(0.02);
});

test("a point in the middle of the picture is seen there", () => {
  const s = new Scene();
  s.camera = { position: [1, -4, 0], look_at: [1, 0, 0], fov: 90 };
  expect(s.seen([1, 0, 0], 0)).toEqual([0, 0]);
  expect(s.seen([5, 0, 4], 0).map((x) => +x.toFixed(6))).toEqual([0.5, 0.5]);
});

test("a film writes its scenes next to itself", async () => {
  const film = new Film(voice, { width: 90, height: 160, fps: 30 }), end = voice.line(2).last;
  film.shot("one", new Scene(), end);
  film.marks.push({ name: "Door", at: voice.line(1)("puerta"), until: end, around: [{ p: [0, 0, 0], wide: 0.2, tall: 0.1 }], label: [0, 0.3] });
  const doc = await Bun.file(film.write(join(dir, "film.json"))).json();
  expect(doc.voice).toEqual({ file: "voice.wav", words: "words.json" });
  expect(doc.shots[0].length).toBe("@más.end");
  expect(doc.titles[0].scene).toBe("marks.json");
});

test("the marks of a film end with the last of them", async () => {
  const film = new Film(voice, { width: 90, height: 160, fps: 30 }), around = [{ p: [0, 0, 0] as [number, number, number], wide: 0.2, tall: 0.1 }];
  film.shot("one", new Scene(), 4);
  film.marks.push({ name: "A", at: 0.5, until: 3, around, label: [0, 0.3] }, { name: "B", at: 0.5, until: 2, around, label: [0, 0.3] });
  const doc = await Bun.file(film.write(join(dir, "marks film.json"))).json();
  expect(doc.titles).toEqual([{ name: "marks", scene: "marks.json", at: 0, length: 3 }]);
});

const volume = (m: { p: Float32Array; i: Uint32Array }) => {
  let v = 0;
  for (let t = 0; t < m.i.length; t += 3) {
    const [a, b, c] = [0, 1, 2].map((q) => m.p.subarray(m.i[t + q]! * 3, m.i[t + q]! * 3 + 3)) as Float32Array[];
    v += (a![0]! * (b![1]! * c![2]! - b![2]! * c![1]!) - a![1]! * (b![0]! * c![2]! - b![2]! * c![0]!) + a![2]! * (b![0]! * c![1]! - b![1]! * c![0]!)) / 6;
  }
  return v;
};
test("a skin faces outwards, and a cut closes it again", () => {
  const rod = pipe([0, 0, -0.5], [0, 0, 0.5], 0.3), all = skin(rod, [-0.5, -0.5, -0.7], [0.5, 0.5, 0.7], 0.03), right = Math.PI * 0.09;
  expect(volume(all)).toBeCloseTo(right, 2);
  // The face of the cut lies in y = 0, so it adds nothing to the volume.
  expect(volume(halve(all, 1))).toBeCloseTo(right / 2, 2);
  const cut = face(rod, [-0.5, -0.5, -0.7], [0.5, 0.5, 0.7], 0.03, 1);
  expect(Math.max(...cut.p)).toBeCloseTo(0.5, 2);
  const again = solidOf(all, 0.02);
  expect(again(0, 0, 0)).toBeCloseTo(-0.3, 1);
  expect(again(0.45, 0, 0)).toBeCloseTo(0.15, 1);
});

test("a scene that begins later counts from there", () => {
  const from = voice.line(2).first, s = new Scene(from), ball = s.add("ball", { shape: "sphere" });
  ball.show(2.2).to("position", [1, 0, 0], voice.line(2)("puerta"), 0.5);
  const { animate } = s.written(3, dir);
  expect(Object.keys(animate["objects.ball.scale"]!)).toEqual(["@otra", "0.2s"]);
  expect(Object.keys(animate["objects.ball.position"]!)).toEqual(["@puerta", "@puerta+0.5"]);
  const film = new Film(voice, { width: 90, height: 160 });
  expect(() => film.shot("late", s, 4)).toThrow("begins at 2.00 s, but its shot at 0.00 s");
});

test("what is in a list goes by its name, and a shot goes on below the fade after it", () => {
  const a = new Scene(), b = new Scene(1.5);
  a.materials.m = { layers: [{ name: "dirt", cover: 0.2 }] };
  a.to("materials.m.layers.dirt.cover", 1, 0.5, 0.5);
  a.add("ball", { shape: "sphere" }).show(0.5, [1, 2, 1]).hide(1);
  const film = new Film(voice, { width: 90, height: 160 });
  film.shot("a", a, 1.5);
  film.shot("b", b, 2.5, { fade: 0.25 });
  film.write(join(dir, "faded.json"));
  const read = (f: string) => JSON.parse(readFileSync(join(dir, f), "utf8"));
  expect(read("a.json").render.duration).toBe(1.75);
  expect(read("a.json").animate["materials.m.layers.dirt.cover"]["0.5s"]).toBe(0.2);
  expect(Object.values(read("a.json").animate["objects.ball.scale"]).map((k: any) => k.value ?? k)).toEqual([[0, 0, 0], [1, 2, 1], [0, 0, 0]]);
  expect(read("faded.json").shots[1].length).toBe(1);
});

test("what hands changed stays when the program runs again", () => {
  const program = (more: { ball?: number; box?: boolean; key?: number } = {}) => {
    const s = new Scene();
    s.add("ball", { shape: "sphere", position: [more.ball ?? 1, 0, 0], size: 2 }).to("scale", 2, more.key ?? 1);
    if (more.box !== false) s.add("box", { shape: "box" });
    s.lights.push({ name: "key", type: "sun", power: 3 });
    const film = new Film(voice, { fps: 30 });
    film.shot("only", s, 5);
    return film;
  };
  const path = join(dir, "hands.json"), only = join(dir, "only.json"), read = () => JSON.parse(readFileSync(only, "utf8"));
  program().write(path);
  const by = read();
  by.objects[0].position = [7, 0, 0];
  by.objects.splice(1, 0, { name: "cone", shape: "cone" });
  by.lights[0].power = 5;
  by.animate["objects.ball.scale"] = { "2s": 1, "3s": 4 };
  writeFileSync(only, JSON.stringify(by));
  const lines: string[] = [], was = console.error;
  console.error = (x: string) => void lines.push(x);
  program({ box: false, key: 1.5 }).write(path);
  console.error = was;
  const now = read();
  expect(now.objects.map((o: any) => o.name)).toEqual(["ball", "cone"]);
  expect(now.objects[0].position).toEqual([7, 0, 0]);
  expect(now.lights[0].power).toBe(5);
  expect(now.animate["objects.ball.scale"]).toEqual({ "2s": 1, "3s": 4 });
  expect(lines[0]).toContain(`only.json: objects.ball.position is [7,0,0], by hand; the program says [1,0,0]`);
  expect(lines[0]).toContain("by hand; the program now says");
  // Once the program says the same, there is nothing left to keep, and it goes on from there.
  program({ ball: 7, box: false }).write(path);
  program({ ball: 8, box: false }).write(path);
  expect(read().objects[0].position).toEqual([8, 0, 0]);
  program({ box: false }).write(path, { anew: true });
  expect(read().objects.map((o: any) => o.name)).toEqual(["ball"]);
});

test("each scene has the voice from where it begins", () => {
  const film = new Film(voice, { width: 90, height: 160, fps: 30 }), door = voice.line(2)("puerta"), b = new Scene(door);
  b.add("ball", { shape: "sphere" }).to("scale", 2, voice.line(2)("más"));
  film.shot("first", new Scene(), door);
  film.shot("then", b, 5);
  film.write(join(dir, "two.json"));
  const then = JSON.parse(readFileSync(join(dir, "then.json"), "utf8"));
  expect(then.voice).toEqual({ file: "voice.wav", words: "words.json", from: 2.5 });
  expect(then.render).toEqual({ width: 90, height: 160, fps: 30, duration: 2.5 });
});

test("a mark goes along with what it is around", () => {
  const write = (move: boolean) => {
    const s = new Scene(), ball = s.add("ball", { shape: "sphere", rotation: [0, 0, 90], scale: 2 }), film = new Film(voice, { fps: 30 });
    if (move) ball.to("position", [1, 0, 0], 1, 1, "linear");
    expect(ball.point([1, 0, 0.5])(0).map((x) => +x.toFixed(3))).toEqual([0, 2, 1]);
    film.shot("only", s, 5);
    film.marks.push({ name: "Bola", at: 0.5, until: 2, around: [{ p: ball.point(), wide: 0.2, tall: 0.2 }], label: [0, 0.4] });
    film.write(join(dir, "marked.json"));
    return [JSON.parse(readFileSync(join(dir, "marks.json"), "utf8")), s] as const;
  };
  const [still] = write(false), [moved, s] = write(true);
  expect(still.objects.map((o: any) => o.name)).toEqual(["marks"]);
  expect(moved.objects.map((o: any) => o.name)).toEqual(["marks", "m0 loop 0", "m0 arm 0"]);
  const last = Object.values(moved.animate["objects.m0 loop 0.position"]).at(-1) as any, there = s.seen([1, 0, 0], 2);
  expect((last.value as number[])[0]).toBeCloseTo(there[0], 3);
});

test("what takes long is worked out once", () => {
  let times = 0;
  const work = (n: number) => kept(import.meta.path, ["test", n, dir], () => (times++, new Float32Array([n, 2])));
  expect([work(1), work(1), work(3)].map((x) => x[0])).toEqual([1, 1, 3]);
  expect(times).toBe(2);
});
