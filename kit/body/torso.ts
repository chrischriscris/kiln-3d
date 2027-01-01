/// Sculpt in millimetres. Only the three exported surfaces take and return metres.
import { clamp, glide, join, rod, type Solid } from "../shape";

const sq = (x: number) => x * x;
const bell = (x: number, width: number) => Math.exp(-sq(x / width));
const oval = (x: number, y: number, z: number, a: number, b: number, c: number) => {
  const u = x / a, v = y / b, w = z / c, k = Math.sqrt(u * u + v * v + w * w);
  return k < 1e-6 ? -Math.min(a, b, c) : k * (k - 1) / Math.sqrt(sq(u / a) + sq(v / b) + sq(w / c));
};

// Height, centre, transverse and sagittal radii. Interpolate the landmarks smoothly,
// tabulating the sections once so meshing only has to interpolate within a millimetre.
type Section = [number, number, number, number, number];
function sweep(rows: Section[]): Solid {
  const lo = rows[0]![0], hi = rows.at(-1)![0];
  const table = new Float64Array((hi - lo + 2) * 4);
  for (let i = 0; i < rows.length - 1; i++) {
    const a = rows[i]!, b = rows[i + 1]!, p = rows[i - 1] ?? a, q = rows[i + 2] ?? b, span = b[0] - a[0];
    for (let j = 1; j <= 4; j++) {
      // The end sections meet round caps with zero slope.
      const m = i === 0 ? 0 : span * (b[j]! - p[j]!) / (b[0] - p[0]);
      const n = i === rows.length - 2 ? 0 : span * (q[j]! - a[j]!) / (q[0] - a[0]);
      for (let z = a[0]; z <= b[0]; z++) {
        const t = (z - a[0]) / span;
        table[(z - lo) * 4 + j - 1] = a[j]! + (b[j]! - a[j]!) * t * t * (3 - 2 * t) + t * (1 - t) * (m * (1 - t) - n * t);
      }
    }
  }
  return (x, y, z) => {
    const h = clamp(z, lo, hi), k = Math.floor(h), i = (k - lo) * 4, t = h - k;
    const at = (j: number) => table[i + j]! * (1 - t) + table[i + j + 4]! * t;
    const a = at(2), b = at(3);
    return oval(x - at(0), y - at(1), z - h, a, b, (a + b) * 0.5);
  };
}

const shoulders = rod([0, 10, 1400], [140, 10, 1400], 58);
const neck = rod([0, 15, 1420], [0, -5, 1560], 56, 50);
const trap = rod([31, 34, 1480], [157, 20, 1410], 39, 42);

export const trunk: Solid = (X, Y, Z) => {
  const x = Math.abs(X) * 1000, y = Y * 1000, z = Z * 1000;
  const far = Math.max(790 - z, z - 1620, x - 210, Math.abs(y) - 155);
  if (far > 60) return far / 1000;

  let d = oval(x, y - 5, z - 1260, 168, 118, 200);
  d = join(d, oval(x, y, z - 1060, 140, 98, 190), 70);
  d = join(d, oval(x, y - 10, z - 930, 165, 112, 120), 70);
  d = join(d, shoulders(x, y, z), 70);
  d = join(d, neck(x, y, z), 70);
  d = join(d, trap(x, y, z), 42);
  // Round the midline where the two gluteal masses meet.
  if (z < 1080) d = join(d, oval(Math.sqrt(x * x + 81) - 71, y - 62, z - 899, 85, 76, 100), 40);

  d += glide(x, 65, 146) * (5 * bell(z - 1080, 68) - 3 * bell(z - 990, 33));
  if (y < 0) {
    // Low relief follows the existing rib cage where the moving hand makes contact.
    const pec = bell(x - 70, 77) * bell(z - 1325 - 0.27 * (x - 70), 59);
    const fold = bell(z - 1278 - 0.004 * sq(x - 55), 15) * bell(x - 71, 64);
    const collar = bell(z - 1413 - 0.17 * x - 6 * bell(x - 55, 39), 12) * glide(x, 2, 22) * glide(x, 162, 121);
    const hollow = bell(z - 1436 - 0.12 * x, 17) * bell(x - 72, 46);
    const notch = bell(x, 14) * bell(z - 1422, 14);
    const axilla = bell(x - 148 + 0.46 * (z - 1370), 14) * bell(z - 1370, 52);
    const sternum = bell(x, 13) * bell(z - 1340, 85);
    const tendon = bell(x - 16 - 0.32 * (z - 1440), 10) * bell(z - 1490, 54);
    const chest = 6.4 * pec - 3.6 * fold + 5.5 * collar - 2.2 * hollow - 2.8 * notch - 2 * axilla - 3.4 * sternum + 3.8 * tendon;

    const rib = bell(z - 1242 + 0.58 * x, 32) * bell(x - 84, 48);
    const abdomen = bell(x - 31, 33) * bell(z - 1134, 129);
    const line = bell(x - 65 - 0.1 * (z - 1120), 16) * bell(z - 1120, 104);
    const oblique = bell(x - 100 - 0.25 * (z - 1060), 28) * bell(z - 1085, 87);
    const hip = bell(z - 920 - 0.64 * x, 21) * bell(x - 91, 47);
    const navel = bell(x, 8) * bell(z - 1068, 10);
    d -= glide(-y, 15, 70) * (chest + 4 * rib + 5 * abdomen - 2.5 * line + 4 * oblique - 3 * hip - 5 * navel);
  } else {
    const blade = bell(x - 91 - 0.3 * (z - 1320), 43) * bell(z - 1330, 75);
    const ridge = bell(z - 1341 - 0.41 * x, 21) * bell(x - 99, 53);
    const lower = bell(z - 1257 - 0.48 * (x - 68), 24) * bell(x - 84, 40);
    const lumbar = bell(x - 34, 21) * bell(z - 1110, 129);
    const spine = bell(x, 15) * bell(z - 1220, 256);
    const lat = bell(x - 121 - 0.35 * (z - 1250), 50) * bell(z - 1250, 92);
    d -= glide(y, 0, 70) * (15 * blade + 4 * ridge - 3 * lower + 5 * lumbar + 11 * lat - 7 * spine - 6 * bell(x, 14) * bell(z - 906, 68));
  }
  return d / 1000;
};

const sleeve = sweep([
  [900, 270, -40, 23, 31], [925, 268, -34, 22, 29], [970, 264, -24, 26, 33],
  [1040, 256, -5, 38, 43], [1080, 252, 7, 42, 47], [1117, 247, 15, 38, 42],
  [1140, 245, 20, 39, 40], [1170, 241, 17, 37, 41], [1240, 230, 9, 43, 51],
  [1280, 222, 6, 43, 53], [1310, 216, 5, 45, 55], [1355, 199, 1, 54, 62],
  [1395, 190, 0, 60, 65],
]);

export const arm: Solid = (X, Y, Z) => {
  const x = X * 1000, y = Y * 1000, z = Z * 1000;
  const far = Math.max(122 - x, x - 305, 865 - z, z - 1470, Math.abs(y) - 85);
  if (far > 55) return far / 1000;
  // Lean the shoulder cap in towards the clavicle.
  let d = sleeve(x + 0.19 * (z - 1395) * glide(z, 1310, 1380), y, z);
  const front = glide(-y, 0, 36), back = glide(y, 0, 46);
  const outside = glide(x, 214, 251);
  d += 3.5 * bell(z - 1148, 11) * glide(-y, 0, 22);
  d -= 5 * bell(z - 1137, 17) * glide(y, 37, 59) * bell(x - 246, 19);
  // Deltoid, biceps and triceps taper into one another on opposite diagonals.
  d -= outside * 4 * bell(z - 1360 + 0.4 * y, 63) * bell(y, 50);
  d -= front * 8 * bell(x - 222 + 0.22 * (z - 1245), 25) * bell(z - 1245, 71);
  d -= back * 7 * bell(x - 237 + 0.12 * (z - 1260), 29) * bell(z - 1260, 85);
  d += outside * 3.5 * bell(y + 10 + 0.15 * (z - 1230), 14) * bell(z - 1230, 64);
  d -= 5 * bell(x - 275 - 0.06 * (z - 1055), 19) * bell(z - 1060, 76) * front;
  d += 2.8 * bell(x - 254, 13) * bell(z - 1050, 65) * front;
  return d / 1000;
};

const limb = sweep([
  [76, 101, 23, 31, 39], [100, 101, 23, 27, 37], [146, 101, 24, 26, 35],
  [225, 102, 26, 34, 43], [314, 102, 29, 49, 58], [362, 99, 25, 51, 62],
  [415, 97, 14, 46, 54], [455, 96, 3, 44, 47], [490, 95, -3, 48, 51],
  [515, 94, -6, 49, 52], [544, 93, -5, 49, 54], [595, 92, -7, 56, 66],
  [680, 96, -9, 70, 83], [765, 94, -6, 80, 93], [839, 89, 2, 86, 98], [901, 83, 7, 89, 93],
]);

const toes = [
  rod([-30, -123, 18], [-31, -174, 15], 17, 16),
  rod([-7, -131, 16], [-6, -175, 12], 14, 13),
  rod([12, -127, 15], [15, -168, 11], 13, 12),
  rod([29, -120, 14], [33, -158, 10], 12, 11),
  rod([43, -111, 14], [47, -145, 9], 11, 10),
];
const foot: Solid = (x, y, z) => {
  // Turn out slightly from the heel, keeping the weight on the heel and ball.
  const u = x - 101 + 0.14 * (y - 20);
  let d = oval(u, y - 28, z - 37, 36, 50, 46);
  d = join(d, oval(u, y + 38, z - 37 - 0.34 * (y + 38), 39, 89, 38), 23);
  d = join(d, oval(u - 2, y + 110, z - 22, 54, 53, 28), 20);
  if (y < -80) for (const toe of toes) d = join(d, toe(u, y, z), 9);
  const arch = 17 * glide(Math.abs(y + 37), 73, 0) * glide(-u, -24, 29);
  return -join(-d, z - arch, 8);
};

export const leg: Solid = (X, Y, Z) => {
  const x = X * 1000, y = Y * 1000, z = Z * 1000;
  const far = Math.max(-12 - x, x - 201, -z, z - 1002, Math.abs(y) - 200);
  if (far > 45) return far / 1000;
  let d = limb(x, y, z);
  if (z < 200) {
    d = join(d, foot(x, y, z), 22);
    d -= 6 * bell(z - 81 + 0.24 * (x - 100), 15) * bell(y - 16, 16);
  }
  if (z > 400) {
    const front = glide(-y, 0, 49);
    const quad = 7 * bell(x - 99 - 0.12 * (z - 690), 32) * bell(z - 698, 110)
      + 5 * bell(x - 147 - 0.15 * (z - 680), 28) * bell(z - 680, 85)
      - 3 * bell(x - 76 - 0.25 * (z - 651), 16) * bell(z - 659, 95);
    const patella = 9 * bell(z - 503, 28) * bell(x - 94, 23) - 3 * bell(z - 480, 21) * bell(Math.abs(x - 94) - 24, 12);
    const inner = 9 * bell(z - 566, 49) * bell(x - 60, 24);
    d -= front * (quad + patella + inner);
    d -= glide(y, 15, 62) * 6 * bell(x - 113, 32) * bell(z - 686, 117);
    d += glide(y, 14, 40) * 4 * bell(z - 498, 15);
  }
  if (z < 545) {
    const calf = 7 * bell(x - 78, 24) * bell(z - 338, 76) + 4 * bell(x - 125, 21) * bell(z - 357, 69);
    const shin = 5 * bell(x - 91 - 0.034 * (z - 310), 13) * bell(z - 334, 123);
    const achilles = 4 * bell(x - 101, 13) * bell(z - 147, 68);
    d -= glide(y, 30, 65) * calf + glide(-y, 0, 23) * shin + glide(y, 39, 55) * achilles;
  }
  return d / 1000;
};
