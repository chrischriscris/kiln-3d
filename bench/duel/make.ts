// Writes the films for Kiln, and the model and photos that both use.
import { existsSync, writeFileSync } from "node:fs";
import * as C from "./cases";

const out = `${import.meta.dir}/out`, pub = `${import.meta.dir}/public`;
const render = { width: C.W, height: C.H, fps: C.FPS, duration: C.LONG };
const px = (x: number, y: number) => [x / 1000, y / 1000];
type Keys = Record<string, unknown>;
const flat = (drawing: object[], animate: Record<string, Keys>, color = "#101820") => ({
  look: { style: "flat" }, render: { ...render, tonemap: "standard" }, environment: { color }, camera: { flat: true, from: "front", look_at: [0, 0, 0], tall: C.H / 1000 },
  meshes: { d: { drawing } }, objects: [{ name: "d", shape: "d" }], animate,
});
const at = (t: number) => `${+t.toFixed(4)}s`;
const save = (name: string, scene: object) => writeFileSync(`${out}/${name}.json`, JSON.stringify(scene));

/** A round thing with bumps, of about a million and a half triangles, as a .glb. */
function lump(file: string, across: number) {
  const up = across / 2, n = (across + 1) * (up + 1), p = new Float32Array(n * 3), idx = new Uint32Array(across * up * 6);
  for (let j = 0, k = 0; j <= up; j++) for (let i = 0; i <= across; i++, k += 3) {
    const a = (i % across / across) * Math.PI * 2, b = (j / up) * Math.PI, r = 0.8 + 0.09 * Math.sin(a * 7) * Math.sin(b * 6) * Math.sin(b) + 0.012 * Math.sin(a * 60) * Math.sin(b * 45) * Math.sin(b);
    p.set([r * Math.sin(b) * Math.cos(a), r * Math.cos(b), -r * Math.sin(b) * Math.sin(a)], k);
  }
  for (let j = 0, k = 0; j < up; j++) for (let i = 0; i < across; i++, k += 6) { const a = j * (across + 1) + i, b = a + across + 1; idx.set([a, b, a + 1, a + 1, b, b + 1], k); }
  const normal = new Float32Array(n * 3);
  for (let k = 0; k < idx.length; k += 3) {
    const [a, b, c] = [idx[k]! * 3, idx[k + 1]! * 3, idx[k + 2]! * 3], u = [0, 1, 2].map(i => p[b + i]! - p[a + i]!), v = [0, 1, 2].map(i => p[c + i]! - p[a + i]!);
    const f = [u[1]! * v[2]! - u[2]! * v[1]!, u[2]! * v[0]! - u[0]! * v[2]!, u[0]! * v[1]! - u[1]! * v[0]!];
    for (const at of [a, b, c]) for (let i = 0; i < 3; i++) normal[at + i]! += f[i]!;
  }
  for (let k = 0; k < normal.length; k += 3) { const l = Math.hypot(normal[k]!, normal[k + 1]!, normal[k + 2]!) || 1; for (let i = 0; i < 3; i++) normal[k + i]! /= l; }
  const parts = [p, normal, idx], sizes = parts.map(x => x.byteLength), lo = [0, 1, 2].map(i => { let m = 9; for (let k = i; k < p.length; k += 3) m = Math.min(m, p[k]!); return m; }), hi = [0, 1, 2].map(i => { let m = -9; for (let k = i; k < p.length; k += 3) m = Math.max(m, p[k]!); return m; });
  let json = JSON.stringify({
    asset: { version: "2.0" }, scene: 0, scenes: [{ nodes: [0] }], nodes: [{ mesh: 0 }], meshes: [{ primitives: [{ attributes: { POSITION: 0, NORMAL: 1 }, indices: 2, material: 0 }] }],
    materials: [{ pbrMetallicRoughness: { baseColorFactor: [0.75, 0.2, 0.1, 1], metallicFactor: 0, roughnessFactor: 0.4 } }],
    accessors: [{ bufferView: 0, componentType: 5126, count: n, type: "VEC3", min: lo, max: hi }, { bufferView: 1, componentType: 5126, count: n, type: "VEC3" }, { bufferView: 2, componentType: 5125, count: idx.length, type: "SCALAR" }],
    bufferViews: sizes.map((byteLength, i) => ({ buffer: 0, byteOffset: sizes.slice(0, i).reduce((a, b) => a + b, 0), byteLength })), buffers: [{ byteLength: sizes.reduce((a, b) => a + b, 0) }],
  });
  json = json.padEnd(Math.ceil(json.length / 4) * 4);
  const bin = Buffer.concat(parts.map(x => Buffer.from(x.buffer))), head = Buffer.alloc(20), mid = Buffer.alloc(8);
  head.write("glTF", 0); head.writeUInt32LE(2, 4); head.writeUInt32LE(28 + json.length + bin.length, 8); head.writeUInt32LE(json.length, 12); head.write("JSON", 16);
  mid.writeUInt32LE(bin.length, 0); mid.write("BIN\0", 4);
  writeFileSync(file, Buffer.concat([head, Buffer.from(json), mid, bin]));
}
if (!existsSync(`${pub}/lump.glb`)) lump(`${pub}/lump.glb`, 1224);

// ---- flat ones
{
  const d: object[] = [{ name: "back", shape: "rect", size: px(C.W, C.H), fill: { colors: ["#1b1440", "#5b2a86", "#d1495b"], angle: -90 } }], move: Record<string, Keys> = {};
  for (const [i, l] of C.words.entries()) {
    d.push({ name: `l${i}`, shape: "text", text: l.text, font: "bold", size: 0.12, position: [0, 0.1], wrap: 0.9, fill: "#ffffff", way: "pop", by: "word", overlap: 0.3, shown: 0, opacity: 0 });
    move[`meshes.d.drawing.l${i}.shown`] = { [at(l.at)]: 0, [at(l.at + 0.7)]: { value: 1, ease: "linear" } };
    move[`meshes.d.drawing.l${i}.opacity`] = { [at(l.at)]: { value: 1, ease: "hold" }, [at(l.at + 1)]: { value: 0, ease: "hold" }, ...(l.at ? { "0s": 0 } : {}) };
  }
  save("words", flat(d, move));
}
{
  const d: object[] = [], move: Record<string, Keys> = {};
  for (let i = 0; i <= 6; i++) d.push({ name: `g${i}`, shape: "rect", size: [0.98, 0.002], position: px(0, -500 + i * 180), fill: "#33475b" }, { name: `n${i}`, shape: "text", text: `${i * 20}`, size: 0.026, position: px(-505, -492 + i * 180), align: "left", fill: "#8aa0b4" });
  for (const b of C.bars) {
    d.push({ name: `b${b.name}`, shape: "rect", size: [0.044, 0.0001], position: px(b.x, -500), fill: b.color }, { name: `t${b.name}`, shape: "text", text: b.name, size: 0.022, position: px(b.x, -540), fill: "#d5dfe8" },
      { name: `v${b.name}`, shape: "text", text: "{}", value: 0, size: 0.026, position: px(b.x, -485), fill: "#ffffff" });
    const span = [at(b.at), at(b.at + 1.2)] as const;
    move[`meshes.d.drawing.b${b.name}.size`] = { [span[0]]: [0.044, 0.0001], [span[1]]: [0.044, b.tall / 1000] };
    move[`meshes.d.drawing.b${b.name}.position`] = { [span[0]]: px(b.x, -500), [span[1]]: px(b.x, -500 + b.tall / 2) };
    move[`meshes.d.drawing.v${b.name}.position`] = { [span[0]]: px(b.x, -485), [span[1]]: px(b.x, -485 + b.tall) };
    move[`meshes.d.drawing.v${b.name}.value`] = { [span[0]]: 0, [span[1]]: Math.round(b.tall / 9) };
  }
  d.push({ name: "line", shape: "line", points: C.bars.map(b => px(b.x, -440 + b.tall)), stroke: "#ffffff", width: 0.008, trim: [0, 0] }, { name: "title", shape: "text", text: "Barcos por año", font: "bold", size: 0.09, position: px(0, 760), fill: "#ffffff" });
  move["meshes.d.drawing.line.trim"] = { "5s": [0, 0], "9s": [0, 1] };
  save("chart", flat(d, move));
}
{
  const d = C.dots.map((o, i) => ({ name: `d${i}`, shape: "ellipse", size: o.wide / 1000, position: px(o.from[0]!, o.from[1]!), fill: o.color }));
  save("dots", flat(d, Object.fromEntries(C.dots.map((o, i) => [`meshes.d.drawing.d${i}.position`, { [at(o.at)]: px(o.from[0]!, o.from[1]!), [at(o.at + o.long)]: px(o.to[0]!, o.to[1]!) }]))));
}
{
  const move: Record<string, Keys> = {}, d = C.photos.map((o, i) => {
    const size = (s: number) => [(C.H / 1000) * 0.75 * s, (C.H / 1000) * s];
    move[`meshes.d.drawing.p${i}.size`] = { [at(o.at)]: size(o.from), [at(o.at + 3)]: { value: size(o.to), ease: "linear" } };
    move[`meshes.d.drawing.p${i}.position`] = { [at(o.at)]: px(-o.x, 0), [at(o.at + 3)]: { value: px(o.x, 0), ease: "linear" } };
    if (i) move[`meshes.d.drawing.p${i}.opacity`] = { [at(o.at)]: 0, [at(o.at + 0.5)]: { value: 1, ease: "linear" } };
    return { name: `p${i}`, shape: "picture", file: `../public/${o.file}`, size: size(o.from), position: px(-o.x, 0) };
  });
  save("photos", flat(d, move));
}
save("clip", flat([
  { name: "clip", shape: "picture", file: "../public/clip.mp4", size: [C.W / 1000, C.H / 1000] },
  { name: "word", shape: "text", text: "Así se ve de verdad", font: "bold", size: 0.09, position: px(0, -600), fill: "#ffffff" },
], {}));

// ---- in space
const seen = (name: string) => ({ position: { "0s": C.eye(name, 0), ...Object.fromEntries(Array.from({ length: 20 }, (_, i) => [at((i + 1) / 2), { value: C.eye(name, (i + 1) / 2), ease: "linear" }])) }, camera: { position: C.eye(name, 0), look_at: C.views[name]!.at, fov: C.views[name]!.fov } });
const space = (name: string, o: { objects: object[]; materials: object; meshes?: object; lights?: object[]; animate?: Record<string, Keys>; dim?: number; camera?: object }) => {
  const s = seen(name);
  save(name, {
    render: { ...render, tonemap: "aces" }, environment: { color: "#cfd8e3", top_color: "#7fa3d1", strength: o.dim ?? 0.6 }, camera: { ...s.camera, ...o.camera }, materials: { floor: { color: "#b8b2a7", roughness: 0.8 }, ...o.materials }, meshes: o.meshes ?? {},
    objects: [{ name: "floor", shape: "plane", material: "floor", scale: 30 }, ...o.objects], lights: o.lights ?? [{ name: "sun", type: "sun", position: [4, -3, 7], power: 3 }], animate: { "camera.position": s.position, ...o.animate },
  });
};
const things = {
  materials: Object.fromEntries(C.things.map((o, i) => [`m${i}`, { color: o.color, metallic: o.metal, roughness: o.rough }])),
  objects: C.things.map((o, i) => ({ name: `o${i}`, shape: o.shape, material: `m${i}`, position: o.p, scale: o.size })),
  animate: Object.fromEntries(C.things.map((o, i) => [`objects.o${i}.rotation`, { "0s": [0, 0, 0], "10s": { value: [o.turn, 0, o.turn], ease: "linear" } }])),
};
space("things", things);
space("lens", { ...things, camera: { aperture: 0.08, focus_distance: 5 } });
{
  const spot = (o: (typeof C.lamps)[number], t: number) => { const a = ((o.a + 36 * t) * Math.PI) / 180; return [Math.cos(a) * o.far * 1.6, Math.sin(a) * o.far * 1.6, o.up]; };
  space("lamps", { ...things, dim: 0.05, lights: C.lamps.map((o, i) => ({ name: `l${i}`, type: "sphere", radius: 0.05, color: o.color, power: 40, position: spot(o, 0) })),
    animate: { ...things.animate, ...Object.fromEntries(C.lamps.map((o, i) => [`lights.l${i}.position`, Object.fromEntries(Array.from({ length: 41 }, (_, k) => [at(k / 4), { value: spot(o, k / 4), ease: "linear" }]))])) } });
}
space("blocks", {
  materials: Object.fromEntries(C.colors.map((color, i) => [`m${i}`, { color, roughness: 0.5 }])),
  objects: C.blocks.map((o, i) => ({ name: `b${i}`, shape: "box", material: `m${C.colors.indexOf(o.color)}`, position: [...o.p, 0.05], scale: 0.1 })),
  animate: Object.fromEntries(C.blocks.map((o, i) => [`objects.b${i}.position`, { [at(o.at)]: [...o.p, 0.05], [at(o.at + o.long / 2)]: [...o.p, 0.05 + o.up], [at(o.at + o.long)]: [...o.p, 0.05] }])),
});
space("model", { materials: { clay: { color: [0.75, 0.2, 0.1], roughness: 0.4 } }, meshes: { lump: { file: "../public/lump.glb" } }, objects: [{ name: "lump", shape: "lump", material: "clay", position: [0, 0, 0.9] }] });
space("glass", { materials: { glass: { color: "#e8fff8", transmission: 1, roughness: 0.02 }, ...things.materials }, objects: [...C.glasses.map((o, i) => ({ name: `g${i}`, shape: o.shape, material: "glass", position: o.p, scale: o.size })), ...things.objects.slice(0, 8).map((o, i) => ({ ...o, position: [-1.4 + i * 0.4, 1.6, 0.3] }))],
  animate: Object.fromEntries(C.glasses.map((_, i) => [`objects.g${i}.rotation`, { "0s": [0, 0, 0], "10s": { value: [180, 0, 180], ease: "linear" } }])) });
space("walkers", { materials: { dough: { color: "#d9a066", roughness: 0.7 } }, meshes: { hero: { file: "../public/hero.glb" } }, objects: C.walkers.map((o, i) => ({ name: `w${i}`, shape: "hero", material: "dough", anchor: "bottom", position: [...o.p, 0], rotation: [0, 0, o.turn], clip: "walk" })) });
