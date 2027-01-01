/// Shapes made by code: reading a .glb, solids as distances (below 0 is inside), and a smooth mesh around them.
/// Everything is z up with the front at -y, as in Kiln. Only the files themselves are y up.
import { readFileSync, writeFileSync } from "node:fs";
import { kept } from "./kept";

export type V3 = [number, number, number];
export type Mesh = { p: Float32Array; i: Uint32Array };
/// How far a point is from a surface, below 0 inside.
export type Solid = (x: number, y: number, z: number) => number;
/// Moves the points of a shape, for its other forms.
export type Bend = (p: V3) => V3;

export const add = (a: V3, b: V3, s = 1): V3 => [a[0] + b[0] * s, a[1] + b[1] * s, a[2] + b[2] * s];
export const sub = (a: V3, b: V3): V3 => add(a, b, -1);
export const times = (a: V3, s: number): V3 => [a[0] * s, a[1] * s, a[2] * s];
export const dot = (a: V3, b: V3) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
export const cross = (a: V3, b: V3): V3 => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
export const long = (a: V3) => Math.hypot(a[0], a[1], a[2]);
export const unit = (a: V3): V3 => times(a, 1 / (long(a) || 1));
export const mix = (a: V3, b: V3, t: number): V3 => add(times(a, 1 - t), b, t);
export const clamp = (x: number, a = 0, b = 1) => Math.min(b, Math.max(a, x));
export const glide = (x: number, a = 0, b = 1) => {
  const t = clamp((x - a) / (b - a));
  return t * t * (3 - 2 * t);
};
/// The same numbers every time, from 0 to 1.
export const dice = (seed: number) => () => {
  seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};

// ---- Files.

/// The meshes of a .glb by name, as the file has them (y up).
export const readGlb = (path: string) => {
  const b = readFileSync(path);
  const n = b.readUInt32LE(12);
  const j = JSON.parse(b.subarray(20, 20 + n).toString());
  const at = 28 + n;
  const read = (i: number) => {
    const a = j.accessors[i], v = j.bufferViews[a.bufferView];
    const wide = a.type === "VEC3" ? 3 : 1, from = at + (v.byteOffset ?? 0) + (a.byteOffset ?? 0);
    const size = { 5126: 4, 5125: 4, 5123: 2, 5121: 1 }[a.componentType as number];
    if (!size) throw new Error(`${path}: numbers of a kind that this can't read`);
    const step = v.byteStride ?? size * wide, out = new Float64Array(a.count * wide);
    for (let k = 0; k < a.count; k++)
      for (let c = 0; c < wide; c++) {
        const o = from + k * step + c * size;
        out[k * wide + c] = a.componentType === 5126 ? b.readFloatLE(o) : size === 4 ? b.readUInt32LE(o) : size === 2 ? b.readUInt16LE(o) : b[o]!;
      }
    return out;
  };
  const out = new Map<string, Mesh>();
  for (const node of j.nodes) {
    if (node.mesh === undefined) continue;
    const part = j.meshes[node.mesh].primitives[0];
    out.set(node.name, { p: Float32Array.from(read(part.attributes.POSITION)), i: Uint32Array.from(read(part.indices)) });
  }
  return out;
};

export type Form = { name: string; p: Float32Array; n: Float32Array };
/// Writes one mesh with its normals and the other forms it can take, which Kiln has as `morphs`.
export const writeGlb = (path: string, name: string, mesh: Mesh, n: Float32Array, forms: Form[] = []) => {
  const pieces: Buffer[] = [], views: object[] = [], accessors: object[] = [];
  let size = 0;
  const put = (data: Float32Array | Uint32Array, type: string, bounds = false) => {
    const lo = [Infinity, Infinity, Infinity], hi = [-Infinity, -Infinity, -Infinity];
    if (bounds) data.forEach((x, k) => ((lo[k % 3] = Math.min(lo[k % 3]!, x)), (hi[k % 3] = Math.max(hi[k % 3]!, x))));
    const bytes = Buffer.from(data.buffer, data.byteOffset, data.byteLength);
    views.push({ buffer: 0, byteOffset: size, byteLength: bytes.length });
    pieces.push(bytes);
    size += bytes.length;
    accessors.push({ bufferView: views.length - 1, componentType: data instanceof Uint32Array ? 5125 : 5126, count: data.length / (type === "VEC3" ? 3 : 1), type, ...(bounds ? { min: lo, max: hi } : {}) });
    return accessors.length - 1;
  };
  const upright = (a: Float32Array) => {
    const o = new Float32Array(a.length);
    for (let k = 0; k < a.length; k += 3) (o[k] = a[k]!), (o[k + 1] = a[k + 2]!), (o[k + 2] = -a[k + 1]!);
    return o;
  };
  const less = (a: Float32Array, b: Float32Array) => a.map((x, k) => x - b[k]!);
  const primitive = {
    attributes: { POSITION: put(upright(mesh.p), "VEC3", true), NORMAL: put(upright(n), "VEC3") },
    indices: put(mesh.i, "SCALAR"),
    ...(forms.length ? { targets: forms.map((f) => ({ POSITION: put(upright(less(f.p, mesh.p)), "VEC3", true), NORMAL: put(upright(less(f.n, n)), "VEC3") })) } : {}),
  };
  const doc = {
    asset: { version: "2.0", generator: "Kiln kit" }, scene: 0, scenes: [{ nodes: [0] }], nodes: [{ name, mesh: 0 }],
    meshes: [{ name, primitives: [primitive], ...(forms.length ? { weights: forms.map(() => 0), extras: { targetNames: forms.map((f) => f.name) } } : {}) }],
    bufferViews: views, accessors, buffers: [{ byteLength: size }],
  };
  let text = JSON.stringify(doc);
  text += " ".repeat((4 - (Buffer.byteLength(text) % 4)) % 4);
  const words = Buffer.from(text), head = Buffer.alloc(20), next = Buffer.alloc(8);
  head.write("glTF", 0);
  head.writeUInt32LE(2, 4);
  head.writeUInt32LE(28 + words.length + size, 8);
  head.writeUInt32LE(words.length, 12);
  head.write("JSON", 16);
  next.writeUInt32LE(size, 0);
  next.write("BIN\0", 4);
  writeFileSync(path, Buffer.concat([head, words, next, ...pieces]));
};

// ---- Solids.

export const join = (a: number, b: number, soft: number) => {
  const h = Math.max(soft - Math.abs(a - b), 0) / soft;
  return Math.min(a, b) - (h * h * soft) / 4;
};
export const carve = (a: number, b: number, soft: number) => -join(-a, b, soft);
/// A rod with round ends, whose thickness may change along the way.
export const rod = (a: V3, b: V3, ra: number, rb = ra): Solid => {
  const ab = sub(b, a), ll = dot(ab, ab);
  return (x, y, z) => {
    const ap: V3 = [x - a[0], y - a[1], z - a[2]], t = clamp(dot(ap, ab) / ll);
    return Math.hypot(ap[0] - ab[0] * t, ap[1] - ab[1] * t, ap[2] - ab[2] * t) - (ra + (rb - ra) * t);
  };
};
/// The same with flat ends.
export const pipe = (a: V3, b: V3, r: number): Solid => {
  const ab = sub(b, a), l = long(ab), d = unit(ab);
  return (x, y, z) => {
    const ap: V3 = [x - a[0], y - a[1], z - a[2]], t = dot(ap, d);
    const side = Math.sqrt(Math.max(0, dot(ap, ap) - t * t)) - r, end = Math.abs(t - l / 2) - l / 2;
    return Math.min(Math.max(side, end), 0) + Math.hypot(Math.max(side, 0), Math.max(end, 0));
  };
};

/// A closed mesh as a solid. `soft` melts its corners away, for models with few triangles.
export const solidOf = (m: Mesh, step: number, soft = 0, room = 0.1): Solid => {
  const { lo, nx, ny, nz, d } = kept(import.meta.path, [m.p, m.i, step, soft, room], () => distances(m, step, soft, room));
  return (x, y, z) => {
    const fx = (x - lo[0]) / step, fy = (y - lo[1]) / step, fz = (z - lo[2]) / step;
    const cx = clamp(fx, 0, nx - 1.001), cy = clamp(fy, 0, ny - 1.001), cz = clamp(fz, 0, nz - 1.001);
    const i = cx | 0, j = cy | 0, k = cz | 0, u = cx - i, v = cy - j, w = cz - k, o = i + nx * (j + ny * k), e = nx * ny;
    const line = (q: number) => d[q]! * (1 - u) + d[q + 1]! * u;
    const inn = (line(o) * (1 - v) + line(o + nx) * v) * (1 - w) + (line(o + e) * (1 - v) + line(o + e + nx) * v) * w;
    return inn + Math.hypot(fx - cx, fy - cy, fz - cz) * step;
  };
};
/// How far each place of a grid around it is from its surface.
const distances = (m: Mesh, step: number, soft: number, room: number) => {
  const lo: V3 = [Infinity, Infinity, Infinity], hi: V3 = [-Infinity, -Infinity, -Infinity];
  m.p.forEach((x, k) => ((lo[k % 3] = Math.min(lo[k % 3]!, x)), (hi[k % 3] = Math.max(hi[k % 3]!, x))));
  for (let c = 0; c < 3; c++) (lo[c]! -= room), (hi[c]! += room);
  const [nx, ny, nz] = [0, 1, 2].map((c) => Math.ceil((hi[c]! - lo[c]!) / step) + 1) as V3;
  // Where lines along x go in and out.
  const hits: number[][] = Array.from({ length: ny * nz }, () => []);
  const at = (k: number): V3 => [m.p[k * 3]!, m.p[k * 3 + 1]!, m.p[k * 3 + 2]!];
  const off = step * 0.0137;
  for (let t = 0; t < m.i.length; t += 3) {
    const [a, b, c] = [at(m.i[t]!), at(m.i[t + 1]!), at(m.i[t + 2]!)];
    const area = (b[1] - a[1]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[1] - a[1]);
    if (Math.abs(area) < 1e-14) continue;
    const from = (c1: number, i: 1 | 2) => Math.floor((Math.min(a[i], b[i], c[i]) - lo[i]) / step) + c1;
    const to = (i: 1 | 2) => Math.ceil((Math.max(a[i], b[i], c[i]) - lo[i]) / step);
    for (let j = Math.max(0, from(0, 1)); j <= Math.min(ny - 1, to(1)); j++)
      for (let k = Math.max(0, from(0, 2)); k <= Math.min(nz - 1, to(2)); k++) {
        const y = lo[1] + j * step + off, z = lo[2] + k * step + off * 1.7;
        const u = ((y - a[1]) * (c[2] - a[2]) - (z - a[2]) * (c[1] - a[1])) / area;
        const v = ((b[1] - a[1]) * (z - a[2]) - (b[2] - a[2]) * (y - a[1])) / area;
        if (u >= 0 && v >= 0 && u + v <= 1) hits[j + ny * k]!.push(a[0] + u * (b[0] - a[0]) + v * (c[0] - a[0]));
      }
  }
  const inside = new Uint8Array(nx * ny * nz);
  hits.forEach((h, jk) => {
    h.sort((a, b) => a - b);
    for (let q = 0; q + 1 < h.length; q += 2)
      for (let i = Math.max(0, Math.ceil((h[q]! - lo[0]) / step)); i < nx && lo[0] + i * step <= h[q + 1]!; i++) inside[i + nx * jk] = 1;
  });
  const far = (what: number) => {
    const d = new Float32Array(inside.length);
    for (let q = 0; q < d.length; q++) d[q] = inside[q] === what ? 0 : 1e10;
    sweep(d, nx, ny, nz);
    return d;
  };
  const out = far(1), within = far(0), d = new Float32Array(inside.length);
  for (let q = 0; q < d.length; q++) d[q] = (inside[q] ? 0.5 - Math.sqrt(within[q]!) : Math.sqrt(out[q]!) - 0.5) * step;
  blur(d, nx, ny, nz, Math.max(soft / step, 0.8));
  return { lo, nx, ny, nz, d };
};
/// Squared distances to the nearest 0, one direction after the other (Felzenszwalb and Huttenlocher).
const sweep = (d: Float32Array, nx: number, ny: number, nz: number) => {
  const line = (from: number, step: number, n: number) => {
    const f = new Float64Array(n), v = new Int32Array(n), z = new Float64Array(n + 1);
    for (let q = 0; q < n; q++) f[q] = d[from + q * step]!;
    let k = 0;
    z[0] = -Infinity;
    z[1] = Infinity;
    for (let q = 1; q < n; q++) {
      let s = 0;
      for (;;) {
        s = (f[q]! + q * q - (f[v[k]!]! + v[k]! * v[k]!)) / (2 * q - 2 * v[k]!);
        if (s > z[k]! || k === 0) break;
        k--;
      }
      if (s <= z[k]!) s = z[k]!;
      k++;
      v[k] = q;
      z[k] = s;
      z[k + 1] = Infinity;
    }
    k = 0;
    for (let q = 0; q < n; q++) {
      while (z[k + 1]! < q) k++;
      d[from + q * step] = (q - v[k]!) ** 2 + f[v[k]!]!;
    }
  };
  for (let k = 0; k < nz; k++) for (let j = 0; j < ny; j++) line(nx * (j + ny * k), 1, nx);
  for (let k = 0; k < nz; k++) for (let i = 0; i < nx; i++) line(i + nx * ny * k, nx, ny);
  for (let j = 0; j < ny; j++) for (let i = 0; i < nx; i++) line(i + nx * j, nx * ny, nz);
};
const blur = (d: Float32Array, nx: number, ny: number, nz: number, wide: number) => {
  const reach = Math.ceil(wide * 2.5), w = Array.from({ length: reach * 2 + 1 }, (_, q) => Math.exp(-((q - reach) ** 2) / (2 * wide * wide)));
  const all = w.reduce((a, b) => a + b, 0);
  const line = (from: number, step: number, n: number) => {
    const f = new Float32Array(n);
    for (let q = 0; q < n; q++) f[q] = d[from + q * step]!;
    for (let q = 0; q < n; q++) {
      let s = 0;
      for (let r = -reach; r <= reach; r++) s += f[clamp(q + r, 0, n - 1)]! * w[r + reach]!;
      d[from + q * step] = s / all;
    }
  };
  for (let k = 0; k < nz; k++) for (let j = 0; j < ny; j++) line(nx * (j + ny * k), 1, nx);
  for (let k = 0; k < nz; k++) for (let i = 0; i < nx; i++) line(i + nx * ny * k, nx, ny);
  for (let j = 0; j < ny; j++) for (let i = 0; i < nx; i++) line(i + nx * j, nx * ny, nz);
};

const slope = (f: Solid, p: V3, e: number): V3 => [
  f(p[0] + e, p[1], p[2]) - f(p[0] - e, p[1], p[2]),
  f(p[0], p[1] + e, p[2]) - f(p[0], p[1] - e, p[2]),
  f(p[0], p[1], p[2] + e) - f(p[0], p[1], p[2] - e),
];

/// A mesh around a solid, with triangles of about `step` (surface nets, then moved onto the surface).
export const skin = (f: Solid, lo: V3, hi: V3, step: number): Mesh => {
  const [nx, ny, nz] = [0, 1, 2].map((c) => Math.ceil((hi[c]! - lo[c]!) / step) + 1) as V3;
  const d = new Float32Array(nx * ny * nz);
  // Blocks that are far from the surface are all in or all out. Distances of melted solids are off a little, so there is room for that.
  const B = 8, near = B * step * Math.sqrt(3);
  for (let k = 0; k < nz; k += B) for (let j = 0; j < ny; j += B) for (let i = 0; i < nx; i += B) {
    const all = f(lo[0] + (i + B / 2) * step, lo[1] + (j + B / 2) * step, lo[2] + (k + B / 2) * step), far = Math.abs(all) > near;
    for (let c = k; c < Math.min(k + B, nz); c++) for (let b = j; b < Math.min(j + B, ny); b++) for (let a = i; a < Math.min(i + B, nx); a++) d[a + nx * (b + ny * c)] = far ? all : f(lo[0] + a * step, lo[1] + b * step, lo[2] + c * step);
  }
  const e = [1, nx, nx * ny] as const, mine = new Int32Array(d.length).fill(-1), p: number[] = [], tri: number[] = [];
  for (let k = 0; k < nz - 1; k++)
    for (let j = 0; j < ny - 1; j++)
      for (let i = 0; i < nx - 1; i++) {
        const o = i + nx * (j + ny * k);
        let n = 0, sx = 0, sy = 0, sz = 0;
        for (let c = 0; c < 8; c++) {
          const a = o + (c & 1) * e[0] + ((c >> 1) & 1) * e[1] + (c >> 2) * e[2];
          for (let x = 0; x < 3; x++) {
            if ((c >> x) & 1) continue;
            const da = d[a]!, db = d[a + e[x]!]!;
            if (da < 0 === db < 0) continue;
            const t = da / (da - db);
            n++;
            sx += (c & 1) + (x === 0 ? t : 0);
            sy += ((c >> 1) & 1) + (x === 1 ? t : 0);
            sz += (c >> 2) + (x === 2 ? t : 0);
          }
        }
        if (!n) continue;
        mine[o] = p.length / 3;
        let v: V3 = [lo[0] + (i + sx / n) * step, lo[1] + (j + sy / n) * step, lo[2] + (k + sz / n) * step];
        for (let r = 0; r < 2; r++) {
          const g = slope(f, v, step * 0.4), l = long(g) / (step * 0.8);
          if (l > 0.2) v = add(v, unit(g), -clamp(f(...v) / l, -step * 0.5, step * 0.5));
        }
        p.push(...v);
      }
  for (let k = 1; k < nz - 1; k++)
    for (let j = 1; j < ny - 1; j++)
      for (let i = 1; i < nx - 1; i++) {
        const o = i + nx * (j + ny * k);
        for (let x = 0; x < 3; x++) {
          const a = d[o]! < 0, b = d[o + e[x]!]! < 0;
          if (a === b) continue;
          const u = e[(x + 1) % 3]!, v = e[(x + 2) % 3]!;
          const q = [mine[o]!, mine[o - u]!, mine[o - u - v]!, mine[o - v]!];
          if (!a) q.reverse();
          tri.push(q[0]!, q[1]!, q[2]!, q[0]!, q[2]!, q[3]!);
        }
      }
  return { p: Float32Array.from(p), i: Uint32Array.from(tri) };
};
export const normalsOf = (f: Solid, p: Float32Array, e: number) => {
  const n = new Float32Array(p.length);
  for (let k = 0; k < p.length; k += 3) n.set(unit(slope(f, [p[k]!, p[k + 1]!, p[k + 2]!], e)), k);
  return n;
};

/// What is left of a mesh where y times `side` is above 0, with a clean edge.
export const halve = (m: Mesh, side: 1 | -1): Mesh => {
  const p = Array.from(m.p), tri: number[] = [], between = new Map<string, number>();
  const s = (k: number) => p[k * 3 + 1]! * side;
  const cut = (a: number, b: number) => {
    const key = a < b ? `${a} ${b}` : `${b} ${a}`;
    let v = between.get(key);
    if (v === undefined) {
      const t = s(a) / (s(a) - s(b));
      v = p.length / 3;
      p.push(p[a * 3]! + (p[b * 3]! - p[a * 3]!) * t, 0, p[a * 3 + 2]! + (p[b * 3 + 2]! - p[a * 3 + 2]!) * t);
      between.set(key, v);
    }
    return v;
  };
  for (let t = 0; t < m.i.length; t += 3) {
    const at = [m.i[t]!, m.i[t + 1]!, m.i[t + 2]!], kept: number[] = [];
    for (let q = 0; q < 3; q++) {
      const a = at[q]!, b = at[(q + 1) % 3]!;
      if (s(a) >= 0) kept.push(a);
      if (s(a) >= 0 !== s(b) >= 0) kept.push(cut(a, b));
    }
    for (let q = 2; q < kept.length; q++) tri.push(kept[0]!, kept[q - 1]!, kept[q]!);
  }
  const mine = new Map<number, number>(), out: number[] = [];
  const i = tri.map((v) => {
    if (!mine.has(v)) mine.set(v, out.push(p[v * 3]!, p[v * 3 + 1]!, p[v * 3 + 2]!) / 3 - 1);
    return mine.get(v)!;
  });
  return { p: Float32Array.from(out), i: Uint32Array.from(i) };
};
/// The flat face that a cut through a solid at y = 0 leaves. `side` is where the rest of it is.
export const face = (f: Solid, lo: V3, hi: V3, step: number, side: 1 | -1): Mesh => {
  const nx = Math.ceil((hi[0] - lo[0]) / step) + 1, nz = Math.ceil((hi[2] - lo[2]) / step) + 1, g = (x: number, z: number) => f(x, 0, z);
  const d = new Float32Array(nx * nz), p: number[] = [], tri: number[] = [], known = new Map<number, number>();
  for (let k = 0; k < nz; k++) for (let i = 0; i < nx; i++) d[i + nx * k] = g(lo[0] + i * step, lo[2] + k * step);
  const spot = (o: number): [number, number] => [lo[0] + (o % nx) * step, lo[2] + Math.floor(o / nx) * step];
  const corner = (o: number) => {
    const key = o * 3;
    if (!known.has(key)) known.set(key, p.push(spot(o)[0], 0, spot(o)[1]) / 3 - 1);
    return known.get(key)!;
  };
  const edge = (a: number, b: number) => {
    const o = Math.min(a, b), key = o * 3 + (Math.abs(a - b) === 1 ? 1 : 2);
    if (!known.has(key)) {
      let [q, r] = d[a]! < 0 ? [spot(a), spot(b)] : [spot(b), spot(a)];
      for (let n = 0; n < 12; n++) {
        const m: [number, number] = [(q[0] + r[0]) / 2, (q[1] + r[1]) / 2];
        if (g(...m) < 0) q = m;
        else r = m;
      }
      known.set(key, p.push(q[0], 0, q[1]) / 3 - 1);
    }
    return known.get(key)!;
  };
  for (let k = 0; k < nz - 1; k++)
    for (let i = 0; i < nx - 1; i++) {
      const o = i + nx * k, c = [o, o + 1, o + 1 + nx, o + nx], ring: number[] = [];
      c.forEach((a, q) => {
        const b = c[(q + 1) % 4]!;
        if (d[a]! < 0) ring.push(corner(a));
        if (d[a]! < 0 !== d[b]! < 0) ring.push(edge(a, b));
      });
      for (let q = 2; q < ring.length; q++) tri.push(ring[0]!, ...(side > 0 ? [ring[q - 1]!, ring[q]!] : [ring[q]!, ring[q - 1]!]));
    }
  return { p: Float32Array.from(p), i: Uint32Array.from(tri) };
};
export const flat = (m: Mesh, n: V3) => Float32Array.from(m.p, (_, k) => n[k % 3]!);

/// The same mesh in another form: its points moved, and its normals turned with them.
export const formed = (name: string, m: Mesh, n: Float32Array, bend: Bend, e = 1e-3): Form => {
  const p = new Float32Array(m.p.length), o = new Float32Array(p.length);
  for (let k = 0; k < p.length; k += 3) {
    const a: V3 = [m.p[k]!, m.p[k + 1]!, m.p[k + 2]!], up: V3 = [n[k]!, n[k + 1]!, n[k + 2]!];
    const s = unit(cross(up, Math.abs(up[2]) < 0.9 ? [0, 0, 1] : [1, 0, 0])), t = cross(up, s), b = bend(a);
    p.set(b, k);
    o.set(unit(cross(sub(bend(add(a, s, e)), b), sub(bend(add(a, t, e)), b))), k);
  }
  return { name, p, n: o };
};

/// Sheets and ropes: a grid of points, `wide` by `tall`, with normals from its own neighbours.
export const grid = (wide: number, tall: number, at: (i: number, j: number) => V3, around = false) => {
  const p = new Float32Array(wide * tall * 3), n = new Float32Array(p.length), i: number[] = [];
  const get = (a: number, b: number) => at(around ? (a + wide) % wide : clamp(a, 0, wide - 1), clamp(b, 0, tall - 1));
  for (let b = 0; b < tall; b++)
    for (let a = 0; a < wide; a++) {
      const o = a + wide * b;
      p.set(at(a, b), o * 3);
      n.set(unit(cross(sub(get(a + 1, b), get(a - 1, b)), sub(get(a, b + 1), get(a, b - 1)))), o * 3);
      if (b + 1 < tall && (around || a + 1 < wide)) {
        const r = ((a + 1) % wide) + wide * b;
        i.push(o, r, r + wide, o, r + wide, o + wide);
      }
    }
  return { p, n, i: Uint32Array.from(i) };
};
/// Several meshes with normals as one.
export const together = (all: { p: Float32Array; n: Float32Array; i: Uint32Array }[]) => {
  const p: number[] = [], n: number[] = [], i: number[] = [];
  for (const m of all) {
    const from = p.length / 3;
    for (const x of m.p) p.push(x);
    for (const x of m.n) n.push(x);
    for (const x of m.i) i.push(x + from);
  }
  return { p: Float32Array.from(p), n: Float32Array.from(n), i: Uint32Array.from(i) };
};
