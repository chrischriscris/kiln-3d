import { carve, glide, join, rod, type Solid } from "../shape";

// Work in millimetres above 1.6 m, with positive depth towards the face.
const egg = (x: number, y: number, z: number, a: number, b: number, c: number) => {
  const u = x / a, v = y / b, w = z / c;
  const k = Math.sqrt(u * u + v * v + w * w);
  return k < 1e-6 ? -Math.min(a, b, c) : k * (k - 1) / Math.sqrt((u / a) ** 2 + (v / b) ** 2 + (w / c) ** 2);
};
const bell = (x: number, z: number) => Math.exp(-x * x - z * z);
const muscle = rod([46, -14, 23], [34, 25, -64], 11, 8);
const tendon = rod([34, 25, -64], [10, 28, -121], 8, 5);
const mandible = rod([42, 20, -9], [16, 65, -34], 14, 12);
const bridge = rod([0, 82, 71], [0, 101, 30], 6.5, 9.5);

export const head: Solid = (right, back, height) => {
  const x = Math.abs(right) * 1000, f = -back * 1000, z = height * 1000 - 1600;
  const bound = Math.max(x - 90, f - 120, -f - 100, z - 175, -z - 135);
  if (bound > 35) return bound / 1000;

  // Vault, forehead and facial mask. The mandible rises back from the chin to the ear.
  let d = egg(x, f + 2, z - 84, 73, 89, 86);
  d = join(d, egg(x, f - 32, z - 42, 64, 58, 81), 22);
  let jaw = egg(x, f - 27, z - 13, 58, 61, 65);
  jaw = carve(jaw, 0.89 * z + 0.46 * f + 13, 8);
  jaw = carve(jaw, 0.93 * f + 0.36 * z - 3, 11);
  jaw = join(jaw, mandible(x, f, z), 10);
  d = join(d, jaw, 15);
  d = join(d, egg(x, f - 69, z + 34, 29, 22, 19), 14);
  d = join(d, egg(x, f - 68, z + 2, 37, 23, 35), 17);

  if (f > 18) {
    // Broad planes first, then a fold across each closed lid.
    const u = x - 31, lid = z - 54 - 0.011 * u * u - 0.08 * u;
    let relief = 5 * bell((x - 25) / 27, (z - 76 + 0.009 * (x - 33) ** 2) / 10)
      - 10.8 * bell(u / 23, (z - 58) / 16)
      + 7.6 * bell(u / 17, (z - 57.5) / 8.5)
      - 3.3 * bell(((u - 0.7) / 16) ** 2, lid / 3.1)
      - 0.7 * bell(u / 15, (z - 65 + 0.012 * u * u) / 4)
      + 5.9 * bell((x - 44) / 21, (z - 33) / 23)
      - 2 * bell((x - 60) / 14, (z - 68) / 18);
    const seam = z + 7 - 0.0012 * x * x + 0.8 * bell((x - 8) / 5, 0);
    relief += 3.7 * bell(x / 20, (seam - 3.5) / 5.7)
      + 3.8 * bell(x / 17, (seam + 4) / 5.7)
      - 4 * bell((x / 21.5) ** 2, seam / 3.1)
      - 1.2 * bell((x - 22) / 5, (seam + 0.5) / 5)
      - 1.2 * bell(x / 4.5, (z - 6) / 7)
      + 0.7 * bell((x - 5) / 4, (z - 5) / 9)
      - 1.7 * bell(x / 16, (z + 20) / 6);
    d -= relief * glide(f, 18, 59);

    // Dorsum, tip, and wings. Without nostrils: under a nose they are only a smudge.
    let nose = join(bridge(x, f, z), egg(x, f - 102, z - 28, 10, 10, 9), 5);
    nose = join(nose, egg(x - 11, f - 94, z - 24, 7.5, 9, 7), 4);
    d = join(d, egg(x, f - 84, z - 41, 14, 12, 21), 11);
    d = join(d, nose, 11);
  }

  // Nape and paired sternocleidomastoids.
  d = join(d, egg(x, f + 5, z - 6, 44, 48, 75), 22);
  d = join(d, Math.min(muscle(x, f, z), tendon(x, f, z)), 15);
  d += 5.3 * bell((f - 31) / 30, (z + 20 + 0.52 * f) / 10) * glide(x, 22, 45);

  // Tilt the helix back at the top and cup its outer surface.
  const y = f + 4 + 0.19 * (z - 46), side = x - 70 + 0.28 * y;
  let ear = egg(side, y, z - 46, 10, 16, 30);
  ear = carve(ear, egg(side - 10, y, z - 49, 7, 10, 21), 3);
  ear = join(ear, egg(side - 5, y - 7, z - 42, 4, 5, 7), 3);
  ear = join(ear, egg(side - 4, y + 5, z - 49, 3.5, 3, 14), 3);
  return join(d, ear, 6) / 1000;
};
