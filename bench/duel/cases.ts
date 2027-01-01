// The same ten short films for Kiln and for Remotion with Three.js. What is in them is worked out here once, so that both show the same.
// Metres and z up, as in Kiln. Flat ones are in pixels from the middle, y up.
export const W = 1080, H = 1920, FPS = 30, FRAMES = 300, LONG = FRAMES / FPS;

let seed = 7;
export const chance = () => { seed = (seed * 1664525 + 1013904223) >>> 0; return seed / 2 ** 32; };
const between = (a: number, b: number) => a + (b - a) * chance();
const many = <T,>(n: number, make: (i: number) => T) => Array.from({ length: n }, (_, i) => make(i));
export const smooth = (t: number) => { const x = Math.min(1, Math.max(0, t)); return x * x * (3 - 2 * x); };
export const colors = ["#e4572e", "#17bebb", "#ffc914", "#76b041", "#8f5bd6", "#f2f2f2"];
const color = (i: number) => colors[i % colors.length]!;

/** Lines of a speaker that pop in word by word, over a colour that runs through. */
export const words = ("El faro se enciende cuando cae la tarde|y nadie en el puerto levanta la vista|los barcos regresan despacio uno por uno|con las redes llenas y las luces bajas|" +
  "primero se escucha el motor más viejo|después las voces sobre el agua quieta|alguien lanza una cuerda desde la proa|y otra persona la amarra en el muelle|huele a sal y a café recién hecho|mañana volverán a salir antes del sol")
  .split("|").map((text, i) => ({ text, at: i, words: text.split(" ") }));

/** Bars that grow with their numbers, and a line that draws itself over them. */
export const bars = many(16, i => ({ name: `${2009 + i}`, x: -450 + i * 60, tall: 150 + 900 * (0.5 + 0.5 * Math.sin(i * 0.9)) * (0.4 + i / 26), at: 0.3 + i * 0.2, color: color(i) }));

/** Dots that each go their own way. */
export const dots = many(1500, i => ({ from: [between(-520, 520), between(-940, 940)], to: [between(-520, 520), between(-940, 940)], wide: between(8, 34), color: color(i), at: between(0, 6), long: between(1.5, 4) }));

/** Photos that drift, one over the other. */
export const photos = many(4, i => ({ file: `photo${i}.jpg`, at: i * 2.5, from: 1.05, to: 1.35, x: i % 2 ? -60 : 60 }));

/** Some things on a floor in the sun. */
export const things = many(14, i => ({ shape: (["sphere", "box", "torus", "cylinder"] as const)[i % 4]!, p: [Math.cos(i * 2.4) * (0.4 + i * 0.13), Math.sin(i * 2.4) * (0.4 + i * 0.13), 0.35], size: between(0.35, 0.6), color: color(i), metal: i % 3 === 0 ? 1 : 0, rough: 0.15 + 0.1 * (i % 5), turn: between(90, 400) }));

/** Lamps that wander over them. */
export const lamps = many(8, i => ({ color: color(i), a: (i / 8) * 360, far: 0.9 + 0.25 * (i % 3), up: 1 + 0.2 * (i % 4) }));

/** A crowd of blocks, each with a movement of its own. */
export const blocks = many(3000, i => ({ p: [((i % 50) - 24.5) * 0.12, (Math.floor(i / 50) - 29.5) * 0.12], up: between(0.1, 0.9), at: between(0, 7), long: between(0.8, 3), color: color(Math.floor(chance() * 6)) }));

/** Glass on a table. */
export const glasses = many(6, i => ({ shape: (["sphere", "torus", "box"] as const)[i % 3]!, p: [((i % 2) - 0.5) * 0.8, Math.floor(i / 2) * 0.7 - 0.7, 0.35], size: 0.55 }));

/** Figures with bones that walk. */
export const walkers = many(24, i => ({ p: [((i % 4) - 1.5) * 1.1, (Math.floor(i / 4) - 2.5) * 1.1], turn: between(-40, 40) }));

/** From where the ones in space are seen, going around. */
export const views: Record<string, { from: number; far: number; up: number; at: [number, number, number]; fov: number; swing: number }> = {
  things: { from: -70, far: 6, up: 3.2, at: [0, 0, 0.3], fov: 40, swing: 50 },
  lamps: { from: -70, far: 6, up: 3.2, at: [0, 0, 0.3], fov: 40, swing: 50 },
  blocks: { from: -60, far: 9, up: 6, at: [0, 0, 0.3], fov: 45, swing: 40 },
  model: { from: -80, far: 5, up: 1.2, at: [0, 0, 0.8], fov: 35, swing: 120 },
  glass: { from: -80, far: 4, up: 1.8, at: [0, 0, 0.3], fov: 40, swing: 40 },
  walkers: { from: -90, far: 9, up: 4, at: [0, 0, 0.8], fov: 40, swing: 40 },
  lens: { from: -70, far: 6, up: 2, at: [0, 0, 0.3], fov: 40, swing: 50 },
};
export const eye = (name: string, t: number): [number, number, number] => {
  const v = views[name]!, a = ((v.from + (v.swing * t) / LONG) * Math.PI) / 180;
  return [v.at[0] + Math.cos(a) * v.far, v.at[1] + Math.sin(a) * v.far, v.at[2] + v.up];
};
export const CASES = ["words", "chart", "dots", "photos", "clip", "things", "lamps", "blocks", "model", "glass", "walkers", "lens"] as const;
