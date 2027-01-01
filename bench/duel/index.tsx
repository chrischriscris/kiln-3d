// The films of cases.ts as someone who knows Remotion and Three.js would make them.
import { ThreeCanvas } from "@remotion/three";
import { useThree } from "@react-three/fiber";
import { DepthOfField, EffectComposer } from "@react-three/postprocessing";
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { AbsoluteFill, Composition, continueRender, delayRender, Img, interpolate, OffthreadVideo, registerRoot, spring, staticFile, useCurrentFrame } from "remotion";
import * as THREE from "three";
import { GLTFLoader } from "three/examples/jsm/loaders/GLTFLoader.js";
import { RoomEnvironment } from "three/examples/jsm/environments/RoomEnvironment.js";
import * as SkeletonUtils from "three/examples/jsm/utils/SkeletonUtils.js";
import * as C from "./cases";

const useTime = () => useCurrentFrame() / C.FPS;
const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;

const Words = () => {
  const frame = useCurrentFrame(), t = frame / C.FPS, line = C.words.find(l => t >= l.at && t < l.at + 1) ?? C.words.at(-1)!;
  return <AbsoluteFill style={{ background: "linear-gradient(#1b1440, #5b2a86, #d1495b)", justifyContent: "center", alignItems: "center" }}>
    <div style={{ width: 900, textAlign: "center", color: "white", font: "bold 120px Helvetica" }}>
      {line.words.map((w, i) => <span key={i} style={{ display: "inline-block", marginRight: 30, transform: `scale(${spring({ frame: frame - line.at * C.FPS - i * 3, fps: C.FPS, config: { damping: 12 } })})` }}>{w}</span>)}
    </div>
  </AbsoluteFill>;
};

const Chart = () => {
  const t = useTime(), x = (v: number) => v + 540, y = (v: number) => 960 - v, line = C.bars.map(b => `${x(b.x)},${y(b.tall - 440)}`).join(" ");
  return <AbsoluteFill style={{ background: "#101820" }}><svg viewBox="0 0 1080 1920" fontFamily="Helvetica">
    <text x={540} y={y(760)} fontSize={90} fontWeight="bold" fill="white" textAnchor="middle">Barcos por año</text>
    {Array.from({ length: 7 }, (_, i) => <g key={i}><rect x={50} y={y(-500 + i * 180)} width={980} height={2} fill="#33475b" /><text x={35} y={y(-492 + i * 180)} fontSize={26} fill="#8aa0b4">{i * 20}</text></g>)}
    {C.bars.map(b => { const g = C.smooth((t - b.at) / 1.2); return <g key={b.name}>
      <rect x={x(b.x) - 22} width={44} y={y(-500 + b.tall * g)} height={b.tall * g} fill={b.color} /><text x={x(b.x)} y={y(-540)} fontSize={22} fill="#d5dfe8" textAnchor="middle">{b.name}</text>
      <text x={x(b.x)} y={y(-485 + b.tall * g)} fontSize={26} fill="white" textAnchor="middle">{Math.round((b.tall / 9) * g)}</text></g>; })}
    <polyline points={line} fill="none" stroke="white" strokeWidth={8} strokeLinejoin="round" pathLength={1} strokeDasharray={`${C.smooth((t - 5) / 4)} 2`} />
  </svg></AbsoluteFill>;
};

const Dots = () => {
  const t = useTime(), ref = useRef<HTMLCanvasElement>(null);
  useLayoutEffect(() => {
    const c = ref.current!.getContext("2d")!; c.fillStyle = "#101820"; c.fillRect(0, 0, C.W, C.H);
    for (const o of C.dots) { const g = C.smooth((t - o.at) / o.long); c.fillStyle = o.color; c.beginPath(); c.arc(540 + o.from[0]! + (o.to[0]! - o.from[0]!) * g, 960 - o.from[1]! - (o.to[1]! - o.from[1]!) * g, o.wide / 2, 0, 7); c.fill(); }
  }, [t]);
  return <canvas ref={ref} width={C.W} height={C.H} />;
};

const Photos = () => {
  const t = useTime();
  return <AbsoluteFill style={{ background: "black" }}>{C.photos.map((o, i) => {
    if (t < o.at || t > o.at + 3.1) return null;
    const g = interpolate(t, [o.at, o.at + 3], [0, 1], clamp);
    return <AbsoluteFill key={i} style={{ opacity: i ? interpolate(t, [o.at, o.at + 0.5], [0, 1], clamp) : 1, alignItems: "center", justifyContent: "center" }}>
      <Img src={staticFile(o.file)} style={{ height: C.H, transform: `translateX(${-o.x + 2 * o.x * g}px) scale(${o.from + (o.to - o.from) * g})` }} /></AbsoluteFill>;
  })}</AbsoluteFill>;
};

const View = ({ name, dim = 0.6 }: { name: string; dim?: number }) => {
  const t = useTime(), { camera, gl, scene } = useThree();
  useMemo(() => { const p = new THREE.PMREMGenerator(gl); scene.environment = p.fromScene(new RoomEnvironment(), 0.04).texture; scene.environmentIntensity = dim; scene.background = new THREE.Color("#a9bfd8").multiplyScalar(Math.min(1, dim * 1.6)); }, []);
  const v = C.views[name]!; camera.up.set(0, 0, 1); camera.position.set(...C.eye(name, t)); camera.lookAt(...v.at); camera.updateMatrixWorld();
  return null;
};
const Sun = () => <directionalLight position={[4, -3, 7]} intensity={3} castShadow shadow-mapSize={[2048, 2048]} shadow-camera-left={-5} shadow-camera-right={5} shadow-camera-top={5} shadow-camera-bottom={-5} shadow-bias={-0.0005} />;
const Floor = () => <mesh receiveShadow scale={30}><planeGeometry /><meshStandardMaterial color="#b8b2a7" roughness={0.8} /></mesh>;
const Shape = ({ shape }: { shape: string }) => shape === "sphere" ? <sphereGeometry args={[0.5, 64, 32]} /> : shape === "box" ? <boxGeometry /> : shape === "torus" ? <torusGeometry args={[0.35, 0.15, 32, 96]} /> : <cylinderGeometry args={[0.5, 0.5, 1, 64]} />;
const Stage = ({ name, dim, children }: { name: string; dim?: number; children: React.ReactNode }) =>
  <ThreeCanvas width={C.W} height={C.H} shadows camera={{ fov: C.views[name]!.fov, near: 0.1, far: 100 }} gl={{ antialias: true, toneMapping: THREE.ACESFilmicToneMapping }}><View name={name} dim={dim} /><Floor />{children}</ThreeCanvas>;
const Things = ({ n = 99, row = false }) => {
  const t = useTime();
  return <>{C.things.slice(0, n).map((o, i) => { const a = (o.turn * t * Math.PI) / 1800; return <mesh key={i} castShadow receiveShadow position={(row ? [-1.4 + i * 0.4, 1.6, 0.3] : o.p) as [number, number, number]} scale={o.size} rotation={row ? [0, 0, 0] : [a, 0, a, "ZYX"]}><Shape shape={o.shape} /><meshStandardMaterial color={o.color} metalness={o.metal} roughness={o.rough} /></mesh>; })}</>;
};
const Lamps = () => {
  const t = useTime();
  return <>{C.lamps.map((o, i) => { const a = ((o.a + 36 * t) * Math.PI) / 180; return <pointLight key={i} castShadow shadow-mapSize={[1024, 1024]} color={o.color} power={40} position={[Math.cos(a) * o.far * 1.6, Math.sin(a) * o.far * 1.6, o.up]} />; })}</>;
};
const Blocks = () => {
  const t = useTime(), ref = useRef<THREE.InstancedMesh>(null);
  useLayoutEffect(() => {
    const m = new THREE.Matrix4(), s = new THREE.Vector3(0.1, 0.1, 0.1), q = new THREE.Quaternion(), c = new THREE.Color();
    C.blocks.forEach((o, i) => { const g = (t - o.at) / o.long, up = g < 0.5 ? C.smooth(g * 2) : C.smooth(2 - g * 2); ref.current!.setMatrixAt(i, m.compose(new THREE.Vector3(o.p[0], o.p[1], 0.05 + o.up * up), q, s)); ref.current!.setColorAt(i, c.set(o.color)); });
    ref.current!.instanceMatrix.needsUpdate = true; ref.current!.instanceColor!.needsUpdate = true;
  }, [t]);
  return <instancedMesh ref={ref} args={[undefined, undefined, C.blocks.length]} castShadow receiveShadow frustumCulled={false}><boxGeometry /><meshStandardMaterial roughness={0.5} /></instancedMesh>;
};
const useModel = (file: string) => {
  const [m, set] = useState<any>(null), [wait] = useState(() => delayRender());
  useEffect(() => { new GLTFLoader().load(staticFile(file), set); }, []);
  useEffect(() => { if (m) continueRender(wait); }, [m]);
  return m;
};
const Model = ({ g }: { g: any }) => {
  const up = useMemo(() => { g?.scene.traverse((o: any) => { o.castShadow = o.receiveShadow = true; }); return g?.scene; }, [g]);
  return up ? <group position={[0, 0, 0.9]} rotation={[Math.PI / 2, 0, 0]}><primitive object={up} /></group> : null;
};
const Glasses = () => {
  const t = useTime(), a = (t * Math.PI) / 10;
  return <>{C.glasses.map((o, i) => <mesh key={i} castShadow position={o.p as [number, number, number]} scale={o.size} rotation={[a, 0, a, "ZYX"]}><Shape shape={o.shape} /><meshPhysicalMaterial color="#e8fff8" transmission={1} roughness={0.02} thickness={0.5} ior={1.5} /></mesh>)}</>;
};
const Walkers = ({ g }: { g: any }) => {
  const t = useTime();
  const all = useMemo(() => g && C.walkers.map(() => { const s = SkeletonUtils.clone(g.scene); s.traverse((o: any) => { if (o.isMesh) { o.castShadow = o.receiveShadow = true; o.frustumCulled = false; o.material = new THREE.MeshStandardMaterial({ color: "#d9a066", roughness: 0.7 }); } }); const mix = new THREE.AnimationMixer(s); mix.clipAction(g.animations[0]).play(); return { s, mix }; }), [g]);
  if (!all) return null;
  return <>{all.map(({ s, mix }: any, i: number) => { mix.setTime(t); return <group key={i} position={[C.walkers[i]!.p[0]!, C.walkers[i]!.p[1]!, 0]} rotation={[0, 0, (C.walkers[i]!.turn * Math.PI) / 180]}><group rotation={[Math.PI / 2, 0, 0]}><primitive object={s} /></group></group>; })}</>;
};
// Post-processing makes its first pictures only once it has been drawn a few times.
const Kick = () => {
  const advance = useThree(s => s.advance);
  useEffect(() => { const wait = delayRender(); let n = 0; const go = () => { advance(performance.now()); if (++n < 3) requestAnimationFrame(go); else continueRender(wait); }; requestAnimationFrame(go); }, [advance]);
  return null;
};
/** Someone else's film, with a line of words over it. */
const Clip = () => <AbsoluteFill><OffthreadVideo src={staticFile("clip.mp4")} muted style={{ width: "100%", height: "100%", objectFit: "cover" }} /><div style={{ position: "absolute", bottom: 300, width: "100%", textAlign: "center", color: "white", font: "bold 90px Helvetica" }}>Así se ve de verdad</div></AbsoluteFill>;
const films: Record<string, React.FC> = {
  words: Words, chart: Chart, dots: Dots, photos: Photos, clip: Clip,
  things: () => <Stage name="things"><Sun /><Things /></Stage>,
  lamps: () => <Stage name="lamps" dim={0.05}><Lamps /><Things /></Stage>,
  blocks: () => <Stage name="blocks"><Sun /><Blocks /></Stage>,
  model: () => { const g = useModel("lump.glb"); return g && <Stage name="model"><Sun /><Model g={g} /></Stage>; },
  glass: () => <Stage name="glass"><Sun /><Glasses /><Things n={8} row /></Stage>,
  walkers: () => { const g = useModel("hero.glb"); return g && <Stage name="walkers"><Sun /><Walkers g={g} /></Stage>; },
  lens: () => <Stage name="lens"><Sun /><Things /><EffectComposer multisampling={4}><DepthOfField target={[0, 0, 0.3]} focusRange={1.5} bokehScale={6} /></EffectComposer><Kick /></Stage>,
};
registerRoot(() => <>{Object.entries(films).map(([id, component]) => <Composition key={id} id={id} component={component} width={C.W} height={C.H} fps={C.FPS} durationInFrames={C.FRAMES} />)}</>);
