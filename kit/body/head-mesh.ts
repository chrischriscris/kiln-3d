import { normalsOf, skin, together, type Mesh, type Solid } from "../shape";

// Only the head needs a fine grid. Both cuts are across the narrow part of the neck,
// where the open edges form a single ring, ordered by angle about the z axis.
const rim = ({ p, i }: Mesh, offset: number) => {
  const count = p.length / 3, edges = new Set<number>();
  for (let t = 0; t < i.length; t += 3) {
    for (let j = 0; j < 3; j++) {
      const a = i[t + j]!, b = i[t + (j + 1) % 3]!;
      if (Math.abs(p[3 * a + 2]! - 1.51) > 0.035 || Math.abs(p[3 * b + 2]! - 1.51) > 0.035) continue;
      if (!edges.delete(b * count + a)) edges.add(a * count + b);
    }
  }
  return Array.from(edges, edge => {
    const k = edge % count;
    return { index: k + offset, angle: Math.atan2(p[3 * k + 1]!, p[3 * k]!) };
  }).sort((a, b) => a.angle - b.angle);
};

export const skinFigure = (f: Solid, step: number, e: number) => {
  const body = skin(f, [-0.45, -0.25, -0.05], [0.45, 0.25, 1.506], step);
  const top = skin(f, [-0.12, -0.14, 1.518], [0.12, 0.12, 1.8], 0.002);
  const mesh = together([{ ...body, n: normalsOf(f, body.p, e) }, { ...top, n: normalsOf(f, top.p, 0.0015) }]);
  const split = body.p.length / 3, low = rim(body, 0), high = rim(top, split);
  let a = low.at(-1)!.index, b = high.at(-1)!.index;
  const strip: number[] = [];
  for (const { index } of [...low, ...high].sort((u, v) => u.angle - v.angle)) {
    strip.push(a, index, b);
    if (index < split) a = index;
    else b = index;
  }
  const i = new Uint32Array(mesh.i.length + strip.length);
  i.set(mesh.i);
  i.set(strip, mesh.i.length);
  return { p: mesh.p, n: mesh.n, i };
};
