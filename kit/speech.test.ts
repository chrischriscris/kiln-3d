import { expect, test } from "bun:test";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Scene, Voice } from "./index";
import { presenter } from "./people/presenter";
import { lids, loudness, numeral, sounds, speak, Speech } from "./speech";

const told = (w: string) => sounds(w).map((s) => s.is + (s.stressed ? "'" : "")).join(" ");

test("words are taken apart as they are said", () => {
  expect(told("guerra")).toBe("k e' r a");
  expect(told("pingüino")).toBe("p i t k u i' t o");
  expect(told("bahía,")).toBe("p a i' a");
  expect(told("chocolate")).toBe("ch o k o t a' t e");
  expect(told("ciudad")).toBe("s i u t a' t");
  expect(told("muy")).toBe("m u i'");
  // Those lean on the next word.
  expect(told("de")).toBe("t e");
});

test("numbers and letters are said in words", () => {
  expect([0, 16, 31, 100, 101, 1944, 21000, 2_000_000].map(numeral)).toEqual(["cero", "dieciséis", "treinta y uno", "cien", "ciento uno", "mil novecientos cuarenta y cuatro", "veintiún mil", "dos millones"]);
  expect(told("1.000")).toBe(told("mil"));
  expect(told("GPS")).toBe([told("ge"), told("pe"), told("ese")].join(" "));
});

// A voice of 3 seconds: "mapa" for half a second, a second of silence, and "tú".
const dir = mkdtempSync(join(tmpdir(), "speech-")), RATE = 8000, wav = Buffer.alloc(44 + RATE * 3 * 2);
wav.write("RIFF", 0), wav.writeUInt32LE(wav.length - 8, 4), wav.write("WAVEfmt ", 8), wav.writeUInt32LE(16, 16), wav.writeUInt16LE(1, 20), wav.writeUInt16LE(1, 22), wav.writeUInt32LE(RATE, 24), wav.writeUInt32LE(RATE * 2, 28);
wav.writeUInt16LE(2, 32), wav.writeUInt16LE(16, 34), wav.write("data", 36), wav.writeUInt32LE(RATE * 6, 40);
for (let i = 0; i < RATE * 3; i++) {
  const t = i / RATE;
  wav.writeInt16LE(t < 0.5 || (t >= 1.5 && t < 2) ? Math.round(Math.sin(t * 1200) * 9000) : 0, 44 + i * 2);
}
writeFileSync(join(dir, "voice.wav"), wav);
writeFileSync(join(dir, "words.json"), JSON.stringify({ fps: 30, segments: [{ from: 0, durationInFrames: 90, words: [{ word: "Mapa.", start: 0 }, { word: "Tú", start: 45 }] }] }));
const speech = new Speech(new Voice(join(dir, "voice.wav"), join(dir, "words.json")));

test("the mouth closes for an m and a p, opens for an a, and rests while nobody speaks", () => {
  expect(loudness(join(dir, "voice.wav"))[20]).toBeCloseTo(1, 1);
  const frames = Array.from({ length: 90 }, (_, i) => speech.at(i / 30));
  // The p is in the middle of the word, and one picture has it whole.
  expect(Math.max(...frames.slice(3, 12).map((m) => m.press))).toBeCloseTo(1);
  expect(Math.max(...frames.slice(0, 15).map((m) => m.open))).toBeGreaterThan(0.6);
  expect(speech.pauses[0]!.from).toBeCloseTo(0.5, 1);
  expect(speech.pauses[0]!.until).toBeCloseTo(1.5, 1);
  for (const m of frames.slice(20, 40)) expect(Object.values(m)).toEqual([0, 0, 0, 0, 0]);
  expect(Math.max(...frames.slice(45, 60).map((m) => m.round))).toBeCloseTo(1);
  for (const m of frames) for (const v of Object.values(m)) expect(v >= 0 && v < 1.3).toBeTrue();
});

test("eyes blink where the mouth is closed", () => {
  const [first] = speech.blinks(0, 3);
  expect(first! > 0.45 && first! < 1.5).toBeTrue();
  expect(lids([1])(1.08)).toBe(1);
  expect(lids([1])(1.3)).toBe(0);
});

test("a face takes only the forms it is told, and a presenter acts in a scene of its own", () => {
  const s = new Scene(), face = s.add("ann", { shape: "sphere" });
  speak(face, speech, 0, 3, { forms: { open: "jaw" } });
  expect(s.moves("objects.ann.morphs.jaw") && !s.moves("objects.ann.morphs.open") && s.moves("objects.ann.morphs.press")).toBeTrue();
  const film = new Scene(), who = presenter(film, "ann");
  who.act(speech, 0, 3, { glances: [{ at: 0.8, until: 1.4, to: [20, 0] }] });
  // The eyes are there before the head is.
  const eye = film.at("objects.ann_left_eye.rotation", 0.88)[2]!, head = film.at("objects.ann_head.rotation", 0.88)[2]!, before = film.at("objects.ann_head.rotation", 0.8)[2]!;
  expect(eye).toBeGreaterThan(10);
  expect(Math.abs(head - before)).toBeLessThan(2);
  expect(film.at("objects.ann_head.rotation", 1.35)[2]! - before).toBeGreaterThan(6);
});
