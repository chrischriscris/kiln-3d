import { add, join, mix, rod, type Solid, type V3 } from "../shape";

// Palm faces the leg. The ulnar fingers flex progressively farther into the palm.
export const restingHand: Solid = (() => {
  const palm: Solid[] = [], digits: Solid[] = [];
  const roots: V3[] = [[.278,-.082,.808],[.281,-.059,.805],[.279,-.037,.81],[.274,-.016,.819]];
  const row = [
    [.042,.025,.018, .009,-.008],
    [.045,.028,.019, .012,-.003],
    [.041,.025,.018, .014,.003],
    [.033,.019,.016, .014,.008],
  ];
  for (const [i, root] of roots.entries()) {
    const [a,b,c,bend,splay] = row[i]! as [number,number,number,number,number];
    const r = [.0105,.0108,.0102,.009][i]!;
    const heel: V3 = [.271,-.06 + i*.013,.898];
    palm.push(rod(heel, root, .016, r+.002));
    const p = add(root, [-bend*.42,splay*.5,-a]), q = add(p, [-bend,splay*.35,-Math.sqrt(b*b-bend*bend)]);
    const curl = .58+.1*i, tip = add(q, [-c*curl,splay*.15,-c*Math.sqrt(1-curl*curl)]);
    const base = rod(root,p,r,r*.91), mid = rod(p,q,r*.91,r*.82), end = rod(q,tip,r*.82,r*.81);
    digits.push((x,y,z) => join(join(base(x,y,z),mid(x,y,z),.003),end(x,y,z),.002));
    if (i) palm.push(rod(mix(roots[i-1]!,root,.5), add(mix(roots[i-1]!,root,.5),[-.004,0,-.013]),.01,.0055));
  }
  const base: V3 = [.259,-.103,.847], joint: V3 = [.248,-.12,.818];
  palm.push(rod([.266,-.06,.879],base,.02,.014));
  digits.push(rod(base,joint,.013,.0115),rod(joint,[.233,-.122,.797],.0115,.0105));
  return (x,y,z) => {
    const box = Math.max(Math.abs(x-.264)-.055, Math.abs(y+.068)-.077, Math.abs(z-.82)-.109);
    if (box > .035) return box;
    let d = Infinity, f = Infinity;
    for (const part of palm) d = join(d,part(x,y,z),.013);
    for (const part of digits) f = join(f,part(x,y,z),.002);
    return join(d,f,.01);
  };
})();
