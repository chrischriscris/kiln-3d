/// A quiet room at night for someone who talks to the camera, and a film to try them with:
///     bun kit/people/studio.ts voice.wav timeline.json [until which line]        writes out/presenter/film.json
import { Film, Scene, seconds, Voice, type When } from "../index";
import { dice } from "../shape";
import { Speech } from "../speech";
import { presenter } from "./presenter";

/// Puts the room, its light and a camera around someone who stands at 0. What is behind them stays out of focus, so it never asks to be looked at.
export const studio = (scene: Scene) => {
  Object.assign(scene.materials, {
    wall: { color: "#33403d", roughness: 0.95 }, board: { like: "walnut" }, brass: { color: "#c9a059", metallic: 1, roughness: 0.3 },
    shade: { color: "#f1dcb8", roughness: 0.9, emission: "#ffb46a", emission_strength: 2.2 }, pot: { color: "#a4532f", roughness: 0.8 },
    ...Object.fromEntries(["#7c2f26", "#b98b3e", "#2f4f5f", "#d2c4a4", "#4d5b3a", "#26262b"].map((color, i) => [`book${i}`, { color, roughness: 0.75 }])),
  });
  scene.meshes.lampshade = { parts: [{ name: "shade", shape: "cone", size: [0.3, 0.3, 0.22], top: 0.62 }, { name: "hollow", shape: "cone", op: "cut", size: [0.29, 0.29, 0.23], top: 0.62 }] };
  scene.add("wall", { shape: "plane", material: "wall", scale: 9, position: [0, 1.75, 1.5], rotation: [90, 0, 0] });
  const r = dice(12);
  [1.34, 1.72, 2.1].forEach((z, k) => {
    scene.add(`board ${k}`, { shape: "box", material: "board", scale: [1.1, 0.24, 0.028], position: [0.62, 1.6, z] });
    for (let x = 0.1 + r() * 0.05, i = 0; x < 1.12; i++) {
      const wide = 0.022 + r() * 0.03, tall = 0.19 + r() * 0.1;
      if (r() < 0.16) x += 0.07 + r() * 0.08;
      scene.add(`book ${k}.${i}`, { shape: "box", material: `book${Math.floor(r() * 6)}`, scale: [wide, 0.16, tall], position: [x + wide / 2, 1.59, z + 0.014 + tall / 2] });
      x += wide + 0.002;
    }
  });
  scene.add("lamp", { shape: "lampshade", material: "shade", position: [-0.46, 1.4, 1.74] });
  scene.add("stem", { shape: "cylinder", material: "brass", scale: [0.018, 0.018, 1.2], position: [-0.46, 1.4, 1.03] });
  scene.environment = { color: "#51627a", top_color: "#6d7f99", strength: 0.22 };
  scene.lights = [
    { name: "key", type: "area", position: [-0.72, -1.6, 2.2], look_at: [0, 0, 1.58], size: [0.9, 0.9], power: 40, color: "#ffe4c8" },
    { name: "rim", type: "area", position: [0.95, 0.85, 2.15], look_at: [0, 0, 1.55], size: [0.35, 0.7], power: 20, color: "#a9c8ff" },
    { name: "glow", type: "sphere", position: [-0.46, 1.4, 1.72], radius: 0.05, power: 9, color: "#ffb066" },
  ];
  scene.camera = { position: [0, -1.95, 1.6], look_at: [0, 0, 1.555], fov: 23.5, aperture: 0.014, focus_distance: 1.84 };
};

if (import.meta.main) {
  const [wav, words, last = "1"] = process.argv.slice(2).filter((a) => !a.startsWith("--"));
  if (!wav || !words) throw new Error("say which voice: bun kit/people/studio.ts voice.wav timeline.json [until which line]");
  const voice = new Voice(wav, words), speech = new Speech(voice), film = new Film(voice, { width: 1080, height: 1920, fps: 30 }, false);
  const until: When = voice.line(+last).last, scene = new Scene(0);
  studio(scene);
  presenter(scene).act(speech, 0, seconds(until));
  scene.look(0.2, until, { position: [0, -1.78, 1.6] }, "in-out").to("camera.focus_distance", 1.67, 0.2, until, "in-out");
  film.shot("talk", scene, until);
  console.log(film.write("out/presenter/film.json"));
}
