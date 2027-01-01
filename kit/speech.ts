/// Has a face say what a voice says. The words are taken apart into the sounds of Spanish, and each of them has a mouth. When a word begins is
/// known; how long it sounds and how loud it is comes from the recording.
import { readFileSync } from "node:fs";
import type { Thing, Voice } from "./index";
import { clamp, dice, glide } from "./shape";

/// What a mouth does, each from 0 to 1. A face has a form for each of them, and at 0 the mouth is closed and at rest.
/// `press` are lips on one another, and `bite` the upper teeth on the lower lip.
export type Mouth = { open: number; wide: number; round: number; press: number; bite: number };
const FORMS = ["open", "wide", "round", "press", "bite"] as const;
const REST: Mouth = { open: 0, wide: 0, round: 0, press: 0, bite: 0 };

/// One sound: which, whether it carries the word, and how long it is next to others.
export type Sound = { is: string; stressed?: boolean; long: number };

// ---- From letters to sounds.

const ONES = ["", "uno", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "once", "doce", "trece", "catorce", "quince", "dieciséis", "diecisiete", "dieciocho", "diecinueve", "veinte",
  "veintiuno", "veintidós", "veintitrés", "veinticuatro", "veinticinco", "veintiséis", "veintisiete", "veintiocho", "veintinueve"];
const TENS = ["", "", "", "treinta", "cuarenta", "cincuenta", "sesenta", "setenta", "ochenta", "noventa"];
const HUNDREDS = ["", "ciento", "doscientos", "trescientos", "cuatrocientos", "quinientos", "seiscientos", "setecientos", "ochocientos", "novecientos"];
/// A whole number in words.
export const numeral = (n: number): string => {
  // Before "mil" and "millones", "uno" loses its end.
  const short = (s: string) => s.replace(/veintiuno$/, "veintiún").replace(/uno$/, "un"), rest = (r: number) => (r ? ` ${numeral(r)}` : "");
  if (n === 0) return "cero";
  if (n < 30) return ONES[n]!;
  if (n < 100) return TENS[Math.floor(n / 10)]! + (n % 10 ? ` y ${ONES[n % 10]}` : "");
  if (n === 100) return "cien";
  if (n < 1000) return HUNDREDS[Math.floor(n / 100)]! + rest(n % 100);
  if (n < 1e6) return (n < 2000 ? "mil" : `${short(numeral(Math.floor(n / 1000)))} mil`) + rest(n % 1000);
  if (n < 1e12) return (n < 2e6 ? "un millón" : `${short(numeral(Math.floor(n / 1e6)))} millones`) + rest(n % 1e6);
  return [...String(n)].map((d) => ONES[+d] || "cero").join(" ");
};
const NAMES: Record<string, string> = { b: "be", c: "ce", d: "de", f: "efe", g: "ge", h: "hache", j: "jota", k: "ka", l: "ele", m: "eme", n: "ene", ñ: "eñe", p: "pe", q: "cu", r: "erre", s: "ese", t: "te", v: "uve", w: "doble uve", x: "equis", y: "ye", z: "zeta" };
/// What is said for something written: numbers in words, and letters by their names where nothing can be pronounced.
const spoken = (word: string) =>
  word.toLowerCase().replace(/\d{1,3}(?:\.\d{3})+(?!\d)/g, (n) => n.replaceAll(".", "")).replace(/(\d)[.,](?=\d)/g, "$1 coma ").replace(/%/g, " por ciento ")
    .replace(/\d+/g, (n) => ` ${numeral(+n)} `).split(/[^\p{L}]+/u).filter(Boolean)
    .map((w) => (/[aeiouáéíóúüy]/.test(w) ? w : [...w].map((c) => NAMES[c] ?? c).join(" "))).join(" ").split(" ").filter(Boolean);

const ACCENTS: Record<string, string> = { á: "a", é: "e", í: "i", ó: "o", ú: "u" };
/// Words that lean on the next one.
const LIGHT = new Set("el la los las lo le les un una unos unas de del al a en con por para y e o u que se me te nos su sus mi mis tu tus si ni sin como".split(" "));
const LONG: Record<string, number> = { a: 2, e: 2, i: 1.8, o: 2, u: 1.8, s: 1.3, f: 1.3, m: 1.2, p: 1.1, r: 0.8 };

/// The sounds of what is written, in order.
export const sounds = (written: string): Sound[] => spoken(written).flatMap((word) => {
  const out: Sound[] = [], vowels: { at: number; strong: boolean; marked: boolean }[] = [];
  const say = (is: string) => out.push({ is, long: LONG[is] ?? 1 });
  for (let i = 0; i < word.length; i++) {
    const c = word[i]!, next = word[i + 1] ?? "", soft = /[eiéí]/.test(next), plain = ACCENTS[c] ?? c;
    if (/[aeiou]/.test(plain) || c === "ü" || (c === "y" && !/[aeiouáéíóú]/.test(next))) {
      vowels.push({ at: out.length, strong: /[aeoíú]/.test(c) || /[áéó]/.test(c), marked: c in ACCENTS });
      say(c === "ü" ? "u" : c === "y" ? "i" : plain);
    } else if (c === "q" || (c === "g" && next === "u" && /[eiéí]/.test(word[i + 2] ?? ""))) say("k"), (i += next === "u" ? 1 : 0);
    else if (c === "c" && next === "h") say("ch"), i++;
    else if ((c === "l" && next === "l") || c === "y") say("y"), (i += c === "l" ? 1 : 0);
    else if (c === "s" && next === "h") say("ch"), i++;
    else if (c === "r" && next === "r") say("r"), i++;
    else if (c === "c" || c === "g") say(soft ? (c === "c" ? "s" : "k") : "k");
    else if (c === "x") say("k"), say("s");
    else if (c === "w") say("u");
    // Between vowels the lips of a b only come near one another.
    else if (c === "b" || c === "v") say(i > 0 && !/[mn]/.test(word[i - 1]!) ? "v" : "p");
    else if (c === "m" || c === "p") say(c === "m" ? "m" : "p");
    else if (c === "z") say("s");
    else if (c === "j" || c === "k") say("k");
    else if (c === "ñ") say("y");
    else if (c !== "h") say(c === "f" || c === "r" || c === "s" ? c : "t");
  }
  // A syllable for every strong vowel; weak ones lean on the one beside them.
  const cores: number[] = [];
  vowels.forEach((v, k) => {
    const beside = (o?: typeof v) => o && Math.abs(o.at - v.at) === 1;
    const leans = !v.strong && ((beside(vowels[k - 1]) && (vowels[k - 1]!.strong || cores.includes(k - 1))) || (beside(vowels[k + 1]) && vowels[k + 1]!.strong) || (beside(vowels[k + 1]) && !vowels[k + 1]!.strong));
    if (leans) out[v.at]!.long = 1;
    else cores.push(k);
  });
  const marked = vowels.findIndex((v) => v.marked), late = /[^aeiouáéíóúns]$/.test(word);
  const core = marked >= 0 ? marked : cores.at(late || cores.length < 2 ? -1 : -2);
  if (core !== undefined && !LIGHT.has(word)) (out[vowels[core]!.at]!.stressed = true), (out[vowels[core]!.at]!.long *= 1.4);
  return out;
});

const MOUTHS: Record<string, Partial<Mouth>> = {
  a: { open: 0.95, wide: 0.15 }, e: { open: 0.5, wide: 0.55 }, i: { open: 0.24, wide: 0.9 }, o: { open: 0.55, round: 0.65 }, u: { open: 0.22, round: 1 },
  m: { press: 1 }, p: { press: 1 }, v: { press: 0.35, open: 0.05 }, f: { bite: 1 },
  ch: { open: 0.16, round: 0.45 }, y: { open: 0.2, wide: 0.25 }, s: { open: 0.12 }, t: { open: 0.2 }, r: { open: 0.22 }, k: { open: 0.28 },
};
const isVowel = (s?: Sound) => !!s && /^[aeiou]$/.test(s.is);
const closes = (s: Sound) => s.is === "m" || s.is === "p" || s.is === "f";

// ---- How loud the voice is.

/// The loudness of a .wav, `RATE` times a second, where 1 is loud for this voice.
const RATE = 100;
export const loudness = (path: string): Float32Array => {
  const b = readFileSync(path);
  if (b.toString("latin1", 0, 4) !== "RIFF") throw new Error(`${path} has to be a .wav, for a mouth to follow how loud it is`);
  let at = 12, form = { kind: 1, many: 1, rate: 48000, bits: 16 };
  while (at + 8 <= b.length) {
    const id = b.toString("latin1", at, at + 4), size = b.readUInt32LE(at + 4), from = at + 8;
    if (id === "fmt ") form = { kind: b.readUInt16LE(from), many: b.readUInt16LE(from + 2), rate: b.readUInt32LE(from + 4), bits: b.readUInt16LE(from + 14) };
    if (id === "data") {
      const wide = form.bits / 8, real = form.kind === 3;
      if (!(form.bits === 16 || form.bits === 24 || (real && form.bits === 32))) throw new Error(`${path} has ${form.bits} bits, and 16 or 24 are needed`);
      // What was streamed says no size.
      const until = Math.min(from + size, b.length), n = Math.floor((until - from) / wide / form.many), step = form.rate / RATE, out = new Float32Array(Math.ceil(n / step));
      for (let k = 0; k < out.length; k++) {
        const a = Math.floor(k * step), z = Math.min(n, Math.floor((k + 1) * step));
        let sum = 0;
        for (let i = a; i < z; i++) {
          const p = from + i * wide * form.many, v = real ? b.readFloatLE(p) : b.readIntLE(p, wide) / 2 ** (form.bits - 1);
          sum += v * v;
        }
        out[k] = Math.sqrt(sum / Math.max(1, z - a));
      }
      const loud = [...out].sort((a, b) => a - b)[Math.floor(out.length * 0.95)] || 1;
      return out.map((v) => v / loud);
    }
    at = from + size + (size & 1);
  }
  throw new Error(`${path} has no sound in it`);
};
/// Below this nobody hears a voice.
const HUSH = 0.04;

// ---- What the mouth does.

type Pose = { t: number; mouth: Mouth };
/// What a mouth does while a voice speaks, and what in it the rest of a body can go by.
export class Speech {
  private poses: Pose[] = [];
  /// Where the voice leans on a word: when, and how much from 0 to 1.
  readonly accents: { t: number; much: number }[] = [];
  /// Where nobody speaks for a moment.
  readonly pauses: { from: number; until: number }[] = [];
  /// `say` has what is said for words that are written in another way, such as { PS5: "peese cinco" }. `lead` is how long before a sound its mouth is there.
  constructor(readonly voice: Voice, { say = {}, lead = 0.05, fps = 30 }: { say?: Record<string, string>; lead?: number; fps?: number } = {}) {
    const loud = loudness(voice.file), at = (t: number) => loud[Math.round(t * RATE)] ?? 0;
    const bare = (w: string) => w.replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}%]+$/gu, "");
    const spans = voice.words.map((w) => {
      let [a, b] = [w.start, w.end];
      while (b - 0.01 > a + 0.08 && at(b - 0.01) < HUSH) b -= 0.01;
      while (a + 0.01 < b - 0.08 && at(a) < HUSH) a += 0.01;
      // A gap that short belongs to a p or a t.
      return { a: a - w.start < 0.06 ? w.start : a, b: w.end - b < 0.1 ? w.end : b, all: sounds(say[bare(w.word)] ?? w.word) };
    });
    let before = 0;
    spans.forEach(({ a, b, all }, k) => {
      if (a - before > 0.12) this.pauses.push({ from: before, until: a }), this.rest(before - lead, a - lead);
      before = b;
      const whole = all.reduce((s, x) => s + x.long, 0);
      let t = a, peak = 0;
      for (let i = 0; i < Math.floor((b - a) * RATE); i++) peak = Math.max(peak, at(a + i / RATE));
      all.forEach((s, i) => {
        const takes = ((b - a) * s.long) / whole, middle = t + takes / 2, near = [-0.02, 0, 0.02].reduce((m, d) => Math.max(m, at(middle + d)), 0);
        const mouth: Mouth = { ...REST, ...MOUTHS[s.is] };
        if (isVowel(s)) {
          // There is no time to open wide in fast speech, and no need in soft speech.
          mouth.open *= clamp(0.6 + 0.45 * near, 0.6, 1.1) * clamp(0.55 + takes / 0.2, 0.6, 1) * (s.stressed ? 1.12 : 0.88);
          if (s.stressed) this.accents.push({ t: middle, much: clamp(peak * 0.7) * (k === 0 || a - (spans[k - 1]?.b ?? 0) > 0.12 ? 1 : 0.8) });
        } else {
          // Lips are already on the way to the next vowel, and still leave the last.
          const next = [all[i + 1], all[i + 2], all[i - 1]].find(isVowel), v = next && MOUTHS[next.is];
          if (v) for (const f of ["wide", "round"] as const) mouth[f] = Math.max(mouth[f], (v[f] ?? 0) * (closes(s) ? 0.35 : 0.6));
        }
        // A closed mouth is there for a whole picture, or nobody sees it.
        const shut = closes(s), c = shut ? Math.round((middle - lead) * fps) / fps : middle - lead, half = shut ? 0.004 : takes * 0.2;
        this.pose(c - half, mouth, shut), this.pose(c + half, mouth, shut);
        t += takes;
      });
    });
    this.rest(before - lead, before + 1);
    this.poses.sort((x, y) => x.t - y.t);
  }
  /// Closed lips win over what is too near to them to be seen beside them.
  private pose(t: number, mouth: Mouth, shut: boolean) {
    if (shut) while (this.poses.length && this.poses.at(-1)!.t > t - 0.02 && !(this.poses.at(-1)!.mouth.press === 1 || this.poses.at(-1)!.mouth.bite === 1)) this.poses.pop();
    const last = this.poses.at(-1);
    if (last && t < last.t + (last.mouth.press === 1 || last.mouth.bite === 1 ? 0.02 : 0) && last.mouth !== mouth) t = last.t + 0.02;
    this.poses.push({ t, mouth });
  }
  private rest(from: number, until: number) {
    const last = this.poses.at(-1)?.t ?? -1, a = Math.max(from + 0.09, last + 0.03), b = until - 0.08;
    if (b > a) this.poses.push({ t: a, mouth: REST }, { t: b, mouth: REST });
  }
  /// The mouth at a time of the film.
  at(t: number): Mouth {
    const p = this.poses;
    let [lo, hi] = [0, p.length];
    while (lo < hi) {
      const m = (lo + hi) >> 1;
      if (p[m]!.t <= t) lo = m + 1;
      else hi = m;
    }
    const a = p[lo - 1], b = p[lo];
    if (!a || !b) return (a ?? b)?.mouth ?? REST;
    const u = glide(t, a.t, b.t);
    return Object.fromEntries(FORMS.map((f) => [f, a.mouth[f] * (1 - u) + b.mouth[f] * u])) as Mouth;
  }
  /// When to blink: every few seconds, and where the mouth is as good as closed, best in a pause.
  blinks(from: number, until: number, seed = 1): number[] {
    const r = dice(seed * 91 + 7), out: number[] = [];
    for (let t = from + 0.8 + r(); t < until - 0.3; t = out.at(-1)! + 2 + r() * 2.6) {
      let best = t, least = Infinity;
      for (let d = -0.45; d <= 0.45; d += 1 / 30) {
        const s = t + d, inPause = this.pauses.some((p) => s >= p.from && s <= p.until), costs = this.at(s + 0.05).open + Math.abs(d) * 0.3 - (inPause ? 0.4 : 0);
        if (costs < least) (least = costs), (best = s);
      }
      out.push(best);
    }
    return out;
  }
}
/// How closed eyes are that blink at these times: fast down, slower up.
export const lids = (blinks: number[]) => (t: number) => blinks.reduce((m, b) => Math.max(m, glide(t, b, b + 0.07) * (1 - glide(t, b + 0.1, b + 0.25))), 0);

/// Moves the mouth of a face between two times. The face has the forms `open`, `wide`, `round`, `press` and `bite`, or `forms` says what they are called there.
export const speak = (face: Thing, speech: Speech, from: number, until: number, { much = 1, forms = {} }: { much?: number; forms?: Partial<Record<keyof Mouth, string>> } = {}) => {
  for (const f of FORMS) face.follow(`morphs.${forms[f] ?? f}`, from, until, (t) => speech.at(t)[f] * (f === "open" ? much : 1), 0.025);
};
