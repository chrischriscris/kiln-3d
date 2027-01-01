# Taking it elsewhere

`kiln export scene.json -o scene.glb` writes the whole scene for Blender, game engines and web viewers:

- Every object under its own name, with its bones. What came from a `.glb` is copied as it was, textures, materials
  and morphs too.
- What is `on` a bone hangs from that bone, so it goes along with any other clip. Something that is picked up or put
  down on the way, or changes hands, moves by itself.
- One animation called `scene`, with a key for every frame of the film: objects, bones, reaching, camera and lights.
  `--set render.fps=60` reads movement more finely, and `--time 2` writes one moment, without movement.
- The camera of the scene or of `--shot`, and the lights. Area lights become wide spotlights.
- Layers of a material come out as one colour, their average.
- `notes` in the answer lists what a `.glb` can't hold: light from the sky, layers, depth of field, a changing field of view, and colours,
  materials or shapes that change over time.

To get a character with its clips, each one by itself, export its mesh: `kiln export scene.json hero -o hero.glb`.
