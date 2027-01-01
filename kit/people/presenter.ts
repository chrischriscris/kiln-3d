/// Someone who talks to the camera: a grown-up with a short beard, from the chest up. All of it is built from Kiln's own parts, in metres, so
/// what one wants different can be changed in the scene. It faces -y, and stands with the top of the neck at 1.5 m.
import { lids, speak, type Speech } from "../speech";
import type { Scene, Thing } from "../index";
import { clamp, dice, glide, type V3 } from "../shape";

type Part = Record<string, unknown> & { name: string; shape: string };
const neat = (x: number) => +x.toFixed(5);

// ---- The mouth. Lips and the cut between them are made from the same few numbers, so that they always fit.

const LIPS = 0.056;
type Lips = { wide: number; up: number; down: number; corner?: number; out?: number; thick?: number; tuck?: number };
/// How far back the face is beside its middle.
const bent = (x: number) => 11 * x * x;
const mouth = ({ wide, up, down, corner = 0, out = 0, thick = 0.0047, tuck = 0 }: Lips) => {
  const turn = Array.from({ length: 12 }, (_, i) => (i / 12) * Math.PI * 2);
  // From the left corner over the upper lip and back below.
  const at = turn.map((a): [number, number] => {
    const x = -Math.cos(a), z = Math.sin(a);
    // The upper lip has a dip in its middle.
    const bow = z > 0 ? 1 - 0.16 * Math.exp(-((x / 0.22) ** 2)) : 1;
    return [x * wide, (z > 0 ? up * z * bow : down * z) + corner * x * x];
  });
  return {
    mouth: { outline: at.map(([x, z]) => [neat(x), neat(z)]) },
    lips: {
      points: at.map(([x, z], i) => {
        const s = Math.sin(turn[i]!), off = thick * 0.62 * (s >= 0 ? 0.85 : 1.1);
        return [neat(x * (1 + (0.0012 / wide))), neat(-0.1075 - out + bent(x) + (s < -0.1 ? tuck : 0)), neat(z + Math.sign(Math.round(s * 100)) * off * Math.abs(s) ** 0.6)];
      }),
      radius: turn.map((a) => neat(thick * (0.42 + 0.58 * Math.abs(Math.sin(a)) ** 0.8) * (Math.sin(a) < 0 ? 1.12 : 0.92))),
    },
  };
};
const REST = mouth({ wide: 0.0255, up: 0.0009, down: 0.0009 });
const jaw = (down: number) => ({ jaw: { position: [0, -0.026 + down * 0.25, 0.05 - down] }, chin: { position: [0, -0.083 + down * 0.35, 0.02 - down] } });
const FORMS = {
  open: { ...mouth({ wide: 0.0245, up: 0.0042, down: 0.0185, corner: -0.0025, thick: 0.004, out: -0.0012 }), ...jaw(0.012) },
  wide: mouth({ wide: 0.0315, up: 0.0012, down: 0.0014, corner: 0.0022, thick: 0.0042 }),
  round: { ...mouth({ wide: 0.0182, up: 0.0026, down: 0.003, out: 0.0025, thick: 0.0055 }), ...jaw(0.002) },
  press: mouth({ wide: 0.026, up: 0.0007, down: 0.0007, thick: 0.0035, out: -0.0012 }),
  bite: { ...mouth({ wide: 0.026, up: 0.0052, down: 0.0004, thick: 0.0042, tuck: 0.0045 }), ...jaw(-0.001) },
  smile: { ...mouth({ wide: 0.0315, up: 0.0008, down: 0.0014, corner: 0.0075, thick: 0.0043 }), cheeks: { position: [0.043, -0.068, 0.094], size: [0.052, 0.04, 0.044] } },
};

const EYE: V3 = [0.0325, -0.0755, 0.1235], EYE_SIZE = 0.0365;
const face: Part[] = [
  { name: "skull", shape: "sphere", size: [0.158, 0.192, 0.196], position: [0, 0.012, 0.153] },
  { name: "mask", shape: "sphere", size: [0.138, 0.152, 0.19], position: [0, -0.022, 0.104], blend: 0.045 },
  { name: "jaw", shape: "box", size: [0.108, 0.118, 0.062], round: 0.029, position: [0, -0.026, 0.05], blend: 0.045 },
  { name: "chin", shape: "sphere", size: [0.046, 0.04, 0.036], position: [0, -0.083, 0.02], blend: 0.028 },
  { name: "muzzle", shape: "sphere", size: [0.072, 0.052, 0.062], position: [0, -0.078, 0.057], blend: 0.03 },
  { name: "cheeks", shape: "sphere", size: [0.048, 0.036, 0.04], position: [0.043, -0.067, 0.09], mirror: "x", blend: 0.03 },
  { name: "brow", shape: "tube", points: [[-0.052, -0.07, 0.143], [-0.028, -0.087, 0.147], [0, -0.09, 0.142], [0.028, -0.087, 0.147], [0.052, -0.07, 0.143]], radius: 0.009, blend: 0.022 },
  { name: "sockets", shape: "sphere", op: "cut", size: [0.046, 0.036, 0.034], position: [0.0325, -0.094, 0.1235], mirror: "x", blend: 0.012 },
  { name: "bridge", shape: "tube", points: [[0, -0.09, 0.137], [0, -0.1, 0.116], [0, -0.113, 0.094]], radius: [0.0065, 0.0075, 0.0098], blend: 0.014 },
  { name: "tip", shape: "sphere", size: [0.023, 0.022, 0.019], position: [0, -0.1155, 0.0895], blend: 0.009 },
  { name: "wings", shape: "sphere", size: [0.014, 0.019, 0.014], position: [0.0118, -0.1045, 0.0865], mirror: "x", blend: 0.008 },
  { name: "nostrils", shape: "sphere", op: "cut", size: [0.0065, 0.011, 0.006], position: [0.0065, -0.111, 0.0785], mirror: "x", blend: 0.003 },
  { name: "ears", shape: "sphere", size: [0.017, 0.036, 0.056], rotation: [-10, 0, 22], position: [0.079, 0.008, 0.108], mirror: "x", blend: 0.008 },
  { name: "shells", shape: "sphere", op: "cut", size: [0.012, 0.022, 0.036], rotation: [-10, 0, 22], position: [0.0885, 0.002, 0.112], mirror: "x", blend: 0.005 },
  { name: "lips", shape: "tube", closed: true, position: [0, 0, LIPS], blend: 0.0035, material: "lips", ...REST.lips },
  { name: "mouth", shape: "extrude", op: "cut", curve: true, height: 0.05, rotation: [90, 0, 0], position: [0, -0.105, LIPS], material: "inside", ...REST.mouth },
  { name: "hollow", shape: "sphere", op: "cut", size: [0.062, 0.05, 0.05], position: [0, -0.066, LIPS - 0.009], material: "inside" },
  { name: "teeth", shape: "tube", points: [[-0.022, -0.074, 0], [-0.013, -0.0865, 0], [0, -0.0905, 0], [0.013, -0.0865, 0], [0.022, -0.074, 0]], radius: 0.0066, position: [0, -0.005, LIPS + 0.0049], material: "teeth" },
  { name: "tongue", shape: "sphere", size: [0.034, 0.044, 0.014], position: [0, -0.064, LIPS - 0.022], material: "tongue" },
];

// ---- Hair, in locks.

const hair = (): Part[] => {
  const r = dice(41), out: Part[] = [
    { name: "cap", shape: "sphere", size: [0.168, 0.2, 0.18], position: [0, 0.018, 0.164] },
    { name: "forehead", shape: "sphere", op: "cut", size: [0.138, 0.13, 0.17], position: [0, -0.099, 0.1] },
    { name: "below", shape: "box", op: "cut", size: [0.3, 0.3, 0.2], round: 0.02, position: [0, 0.03, -0.012] },
    { name: "around ears", shape: "sphere", op: "cut", size: [0.05, 0.046, 0.07], position: [0.087, 0.006, 0.1], mirror: "x" },
  ];
  // Every lock starts at the hairline or behind it and goes back over the head and to one side. Those in front stand up a bit before they fall.
  const on = (side: number, along: number, high: number): V3 => {
    const e = clamp(side, -1, 1) * 1.12, x = Math.sin(e) * 0.081, k = Math.cos(e);
    return [x * (1 + high * 6), 0.018 + Math.sin(along) * 0.099 * (0.35 + 0.65 * k), 0.164 + Math.cos(along) * k * 0.089 + high * k + (1 - k) * 0.012];
  };
  const rows = [{ from: -1.12, many: 12, high: 0.019, long: 1.0 }, { from: -0.8, many: 13, high: 0.021, long: 1.05 }, { from: -0.35, many: 13, high: 0.016, long: 1.1 }, { from: 0.15, many: 12, high: 0.01, long: 1.05 }, { from: 0.7, many: 11, high: 0.006, long: 0.9 }];
  rows.forEach(({ from, many, high, long }, row) => {
    for (let i = 0; i < many; i++) {
      const s = ((i + (row % 2) * 0.5 + (r() - 0.5) * 0.55) / (many - 0.5)) * 2 - 1, middle = clamp(1 - s * s), start = from + (1 - middle) * (row < 2 ? 0.34 : 0.1) + (r() - 0.5) * 0.12, goes = long * (0.8 + r() * 0.4), lift = high * (0.35 + 0.65 * middle) * (0.65 + r() * 0.7), drift = 0.16 + r() * 0.2, curl = (r() - 0.5) * 0.12;
      const points = [0, 0.22, 0.5, 0.78, 1].map((t, k) => on(s + drift * t + curl * Math.sin(t * 5), start + goes * t, [-0.004, 0.75 * lift, lift, 0.55 * lift, 0.001][k]!).map(neat));
      const thick = (0.0068 + r() * 0.0045) * (0.7 + 0.3 * middle);
      out.push({ name: `lock ${row}.${i}`, shape: "tube", points, radius: [0.55, 0.95, 1, 0.7, 0.18].map((k) => neat(thick * k)), blend: 0.0035 });
    }
  });
  return out;
};

// ---- What is worn.

const jumper: Part[] = [
  { name: "chest", shape: "sphere", size: [0.35, 0.24, 0.44], position: [0, 0.012, -0.255] },
  { name: "belly", shape: "sphere", size: [0.33, 0.235, 0.5], position: [0, 0.01, -0.46], blend: 0.08 },
  { name: "shoulders", shape: "tube", points: [[0.03, 0.02, -0.062], [0.105, 0.022, -0.09], [0.168, 0.016, -0.14]], radius: [0.046, 0.054, 0.058], mirror: "x", blend: 0.05 },
  { name: "arms", shape: "tube", points: [[0.174, 0.016, -0.15], [0.214, 0.02, -0.3], [0.224, -0.012, -0.44], [0.21, -0.07, -0.56]], radius: [0.06, 0.053, 0.05, 0.043], mirror: "x", blend: 0.028 },
  { name: "opening", shape: "sphere", op: "cut", size: [0.134, 0.136, 0.13], position: [0, -0.002, -0.006], blend: 0.006 },
];
const collar: Part[] = [{ name: "band", shape: "tube", closed: true, points: Array.from({ length: 12 }, (_, i) => {
  const a = (i / 12) * Math.PI * 2, y = -Math.cos(a);
  return [neat(Math.sin(a) * 0.07), neat(0.004 + y * 0.068), neat(-0.046 + y * 0.021)];
}), radius: 0.0125 }];
const neck: Part[] = [
  { name: "neck", shape: "tube", points: [[0, 0.028, -0.13], [0, 0.016, -0.05], [0, 0.004, 0.045]], radius: [0.066, 0.0585, 0.056] },
  { name: "cords", shape: "tube", points: [[0.014, -0.034, -0.1], [0.036, -0.022, -0.03], [0.052, 0.008, 0.04]], radius: [0.007, 0.009, 0.009], mirror: "x", blend: 0.022 },
  { name: "throat", shape: "sphere", size: [0.018, 0.018, 0.026], position: [0, -0.043, -0.012], blend: 0.016 },
];

const half = (size: number, thick: number, name: string): Part[] => [
  { name, shape: "sphere", size: size + thick * 2 },
  { name: "eye", shape: "sphere", op: "cut", size: size + 0.0004 },
  { name: "half", shape: "box", op: "cut", size: [0.1, 0.1, 0.05], position: [0, 0, -0.025] },
];

export type Looks = { skin?: string; hair?: string; iris?: string; wool?: string };
/// Adds one to a scene, with `at` on the floor below it.
export const presenter = (scene: Scene, name = "presenter", { at = [0, 0, 0] as V3, skin = "#c68a66", hair: dark = "#2b1c15", iris = "#5d3b22", wool = "#24504f" }: { at?: V3 } & Looks = {}) => {
  const m = (part: string) => `${name}_${part.replaceAll(" ", "_")}`;
  Object.assign(scene.materials, {
    [m("skin")]: { color: skin, roughness: 0.48, layers: [
      { name: "blood", pattern: "noise", size: 0.045, soft: 1, cover: 0.45, amount: 0.22, color: "#b4553c" },
      { name: "pores", pattern: "noise", size: 0.0022, height: 0.00005, amount: 1 },
    ] },
    [m("stubble")]: { color: dark, roughness: 0.75, layers: [{ name: "hairs", pattern: "noise", size: [0.0012, 0.0012, 0.006], height: 0.0004, cover: 0.45, soft: 0.8, color: skin, amount: 0.16 }] },
    [m("lips")]: { color: "#a85e4e", roughness: 0.38 }, [m("tongue")]: { color: "#9c4a48", roughness: 0.35 }, [m("inside")]: { color: "#35100f", roughness: 0.6 },
    [m("teeth")]: { color: "#efe9dd", roughness: 0.25, emission: "#efe2d0", emission_strength: 0.1 }, [m("white")]: { color: "#ece7df", roughness: 0.08 }, [m("iris")]: { color: iris, roughness: 0.06 }, [m("pupil")]: { color: "#070606", roughness: 0.04 },
    [m("hair")]: { color: dark, roughness: 0.42, layers: [{ name: "strands", pattern: "noise", size: [0.0014, 0.05, 0.02], detail: 2, height: 0.00022, amount: 1 }] },
    [m("wool")]: { color: wool, roughness: 0.92, sheen: 0.7, layers: [{ name: "knit", pattern: "weave", wrap: "around", size: 0.0026, height: 0.0005, cover: 0.5, vary: 0.25, color: wool }] },
    [m("ribs")]: { color: wool, roughness: 0.92, sheen: 0.7, layers: [{ name: "ribs", pattern: "stripes", size: 0.0075, cover: 0.5, soft: 0.8, height: 0.0018 }] },
  });
  const own = (parts: Part[]) => parts.map((p) => (p.material ? { ...p, material: m(p.material as string) } : p));
  // The beard is what the head is, a bit thicker, below a line from the ears to the lip.
  const beard: Part[] = [
    { name: "jaw beard", shape: "tube", op: "paint", points: [[-0.079, -0.004, 0.1], [-0.07, -0.028, 0.062], [-0.05, -0.066, 0.03], [0, -0.094, 0.012], [0.05, -0.066, 0.03], [0.07, -0.028, 0.062], [0.079, -0.004, 0.1]], radius: [0.013, 0.021, 0.027, 0.0285, 0.027, 0.021, 0.013], material: "stubble" },
    { name: "moustache", shape: "tube", op: "paint", points: [[-0.036, -0.09, 0.044], [-0.024, -0.102, 0.0665], [0, -0.108, 0.0725], [0.024, -0.102, 0.0665], [0.036, -0.09, 0.044]], radius: [0.0085, 0.0062, 0.0055, 0.0062, 0.0085], material: "stubble" },
    { name: "sides", shape: "box", op: "paint", size: [0.3, 0.2, 0.2], round: 0.012, rotation: [6, 0, 0], position: [0, 0.072, 0.188], material: "stubble" },
    { name: "nape", shape: "box", op: "paint", size: [0.3, 0.1, 0.12], round: 0.012, position: [0, 0.096, 0.1], material: "stubble" },
    { name: "below the lip", shape: "sphere", op: "paint", size: [0.018, 0.05, 0.02], position: [0, -0.095, 0.036], material: "stubble" },
  ];
  const before = face.findIndex((p) => p.name === "ears");
  Object.assign(scene.meshes, {
    [m("head")]: { parts: own([...face.slice(0, before), ...beard, ...face.slice(before)]), morphs: FORMS, detail: 0.0016 },
    [m("hair")]: { parts: hair(), detail: 0.0018 },
    [m("eye")]: { parts: own([
      { name: "ball", shape: "sphere", size: EYE_SIZE }, { name: "lens", shape: "sphere", size: 0.02, position: [0, -0.0092, 0], blend: 0.002 },
      { name: "iris", shape: "cylinder", op: "paint", size: [0.0172, 0.0172, 0.03], rotation: [90, 0, 0], position: [0, -0.02, 0], material: "iris" },
      { name: "pupil", shape: "cylinder", op: "paint", size: [0.0078, 0.0078, 0.03], rotation: [90, 0, 0], position: [0, -0.02, 0], material: "pupil" },
    ]), detail: 0.0008 },
    [m("lid")]: { parts: half(EYE_SIZE, 0.0021, "lid"), detail: 0.0008 },
    [m("eyebrow")]: { parts: [{ name: "eyebrow", shape: "tube", points: [[-0.017, -0.0035, -0.003], [-0.004, -0.0045, 0.003], [0.01, 0, 0.0035], [0.022, 0.01, -0.0035]], radius: [0.0036, 0.0044, 0.0036, 0.0012] }], detail: 0.0009 },
    [m("jumper")]: { parts: jumper, detail: 0.004 }, [m("collar")]: { parts: collar, detail: 0.003 }, [m("neck")]: { parts: neck, detail: 0.003 },
  });
  const put = (part: string, shape: string, material: string, more: Record<string, unknown> = {}) => scene.add(m(part), { shape: m(shape), material: m(material), ...more });
  const base: V3 = [at[0], at[1], at[2] + 1.5];
  const body = put("body", "jumper", "wool", { position: base }), head = put("head", "head", "skin", { position: base });
  put("neck", "neck", "skin", { on: m("body") }), put("collar", "collar", "ribs", { on: m("body") }), put("hair", "hair", "hair", { on: m("head") });
  const both = (part: string, shape: string, material: string, p: V3, rotation: V3) =>
    ([["left", 1], ["right", -1]] as const).map(([side, s]) => put(`${side} ${part}`, shape, material, { on: m("head"), position: [p[0] * s, p[1], p[2]], rotation, ...(part === "brow" ? { scale: [s, 1, 1] } : {}) }));
  return new Presenter(scene, body, head, {
    eyes: both("eye", "eye", "white", EYE, [0, 0, 0]), upper: both("upper lid", "lid", "skin", EYE, [LID, 0, 0]), lower: both("lower lid", "lid", "skin", EYE, [LOW, 0, 0]),
    brows: both("brow", "eyebrow", "hair", BROW, [0, 0, 0]),
  }, base);
};
/// How far open eyes are at rest, as the turn of their lids, and where they meet.
const LID = -25, LOW = -152, SHUT = 20, BROW: V3 = [0.0325, -0.096, 0.1505];

export type Glance = { at: number; until: number; to: [number, number] };
export class Presenter {
  constructor(readonly scene: Scene, readonly body: Thing, readonly head: Thing, readonly parts: { eyes: Thing[]; upper: Thing[]; lower: Thing[]; brows: Thing[] }, private base: V3) {}
  /// Speaks from one time to another, as someone would: the eyes lead and the head comes after them, it nods where the voice leans on a word,
  /// brows go up as a sentence begins, and the shoulders breathe in the pauses. `glances` look elsewhere, in degrees to the side and up.
  act(speech: Speech, from: number, until: number, { glances = [] as Glance[], smile = 0.12, lively = 1, seed = 1 } = {}) {
    const r = dice(seed * 57 + 3), blinks = lids(speech.blinks(from, until, seed)), way = [0, 1, 2, 3, 4, 5].map(() => r() * 6.28);
    // Eyes don't glide: they stay somewhere, and jump.
    const spots: { t: number; to: [number, number] }[] = [{ t: from, to: [0, 0] }];
    for (let t = from + 0.7 + r(); t < until; t += 0.7 + r() * 1.5) spots.push({ t, to: spots.length % 2 ? [(r() - 0.5) * 5, (r() - 0.6) * 3] : [0, 0] });
    const gaze = (t: number, takes: number, late: number): [number, number] => {
      const g = glances.find((g) => t >= g.at + late - 0.01 && t < g.until + late + takes);
      const k = spots.findLastIndex((s) => s.t + late <= t), a = spots[Math.max(0, k - 1)]!.to, b = spots[Math.max(0, k)]!.to, u = glide(t, (spots[k]?.t ?? from) + late, (spots[k]?.t ?? from) + late + takes);
      const usual = [0, 1].map((c) => a[c]! + (b[c]! - a[c]!) * u) as [number, number];
      if (!g) return usual;
      const there = glide(t, g.at + late, g.at + late + takes) * (1 - glide(t, g.until + late, g.until + late + takes));
      return [0, 1].map((c) => usual[c]! * (1 - there) + g.to[c]! * there) as [number, number];
    };
    const near = speech.accents.filter((a) => a.t > from - 1 && a.t < until + 1).filter((a, i, all) => !all.some((b, k) => k !== i && Math.abs(b.t - a.t) < 0.45 && (b.much > a.much || (b.much === a.much && k < i))));
    const leans = (t: number) => near.reduce((s, a) => s + a.much * glide(t, a.t - 0.14, a.t + 0.02) * (1 - glide(t, a.t + 0.04, a.t + 0.42)), 0);
    const begins = [from, ...speech.pauses.filter((p) => p.until > from && p.until < until).map((p) => p.until)];
    const raised = (t: number) => begins.reduce((s, b) => Math.max(s, glide(t, b - 0.08, b + 0.1) * (1 - glide(t, b + 0.45, b + 1.1))), 0);
    const breath = (t: number) => speech.pauses.reduce((s, p) => Math.max(s, glide(t, p.from, p.until) * (1 - glide(t, p.until, p.until + 1.6))), 0.35 * (0.5 + 0.5 * Math.sin(t * 1.5)));
    const sway = (t: number, k: number, pace: number) => Math.sin(t * pace + way[k]!) * 0.6 + Math.sin(t * pace * 1.73 + way[k + 1]!) * 0.4;
    const turn = (t: number): V3 => {
      const [side, up] = gaze(t, 0.32, 0.09);
      return [lively * (leans(t) * 7 - raised(t) * 3 + sway(t, 0, 0.9) * 1.1) - up * 0.55, lively * sway(t, 1, 0.7) * 3.2, side * 0.6 + lively * sway(t, 3, 0.8) * 6];
    };
    speak(this.head, speech, from, until);
    this.head.follow("morphs.smile", from, until, (t) => smile * (1 - 0.6 * speech.at(t).round), 0.02).follow("rotation", from, until, turn, 0.08);
    this.head.follow("position", from, until, (t) => [this.base[0] + sway(t, 3, 0.8) * 0.007, this.base[1] - leans(t) * 0.009, this.base[2] + breath(t) * 0.003], 0.0003);
    this.body.follow("position", from, until, (t) => [this.base[0] + sway(t, 3, 0.8) * 0.006, this.base[1] - leans(t) * 0.004, this.base[2] + breath(t) * 0.003], 0.0003);
    this.body.follow("rotation", from, until, (t) => [0, lively * sway(t, 1, 0.7) * 0.5, lively * sway(t - 0.2, 3, 0.8) * 1.2], 0.05);
    // Eyes keep to what they look at while the head moves.
    const eyes = (t: number): V3 => {
      const [side, up] = gaze(t, 0.05, 0), h = turn(t);
      return [-up - h[0] * 0.85, 0, side - h[2] * 0.85];
    };
    for (const e of this.parts.eyes) e.follow("rotation", from, until, eyes, 0.15);
    // Lids go along with the eyes when those look down.
    for (const l of this.parts.upper) l.follow("rotation", from, until, (t) => [LID + eyes(t)[0] * 0.5 + (SHUT - LID - eyes(t)[0] * 0.5) * blinks(t) - 5 * raised(t) * lively, 0, 0], 0.4);
    for (const l of this.parts.lower) l.follow("rotation", from, until, (t) => [LOW - (LOW + 180 - SHUT) * 0.35 * blinks(t) - smile * 12, 0, 0], 0.4);
    this.parts.brows.forEach((b, i) => {
      const s = i ? -1 : 1, up = (t: number) => lively * (raised(t) * 0.0062 + leans(t) * 0.0035) - blinks(t) * 0.0012;
      b.follow("position", from, until, (t) => [BROW[0] * s, BROW[1], BROW[2] + up(t)], 0.0002);
    });
    return this;
  }
}
