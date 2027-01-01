# Kiln

Kiln is a 3D renderer you use from the command line. You describe a scene in a JSON file, and it gives you
a picture, a film, a sprite sheet or a `.glb`.

![A lighthouse, a chess board, a desk at night, three bottles, a figure by a windmill and a paper cut-out](docs/images/examples.jpg)

All of these are in [`examples/`](examples). Nothing in them was modelled in another program.

I made it so that coding agents could do 3D. They are good at editing text and bad at clicking through
Blender. So every command answers in JSON and says what is in the picture: what is hidden and behind what, what is
cropped, what sank into the floor. `kiln light` explains why something came out dark.

## Try it

You need an Apple silicon Mac, or [Linux](docs/linux.md) with Vulkan 1.2, and
[Blood](https://blood-lang.org) 0.0.20.

    git clone https://github.com/chrischriscris/kiln-3d && cd kiln-3d
    blood build -o kiln
    ./kiln render examples/Chess.json -o chess.png
    ./kiln window examples/Chess.json

`window` opens the same scene to work on by hand. It follows the file, so you and an agent can both change it.

## A scene

<img src="docs/images/mug.jpg" width="480" alt="A teal mug on an oak table in low sun">

```json
{
  "render": {"width": 1280, "height": 800, "samples": 256, "exposure": "auto"},
  "environment": {"sky": {"sun_height": 24, "sun_turn": -60}},
  "materials": {
    "table": {"like": "oak"},
    "glaze": {"color": "#1f6f78", "roughness": 0.15}
  },
  "meshes": {
    "mug": {"parts": [
      {"name": "body", "shape": "cylinder", "size": [0.08, 0.08, 0.1], "round": 0.008},
      {"name": "handle", "shape": "tube", "radius": 0.006, "blend": 0.012,
       "points": [[0.035, 0, 0.03], [0.07, 0, 0.025], [0.07, 0, -0.02], [0.035, 0, -0.03]]},
      {"name": "inside", "shape": "cylinder", "op": "cut", "size": [0.07, 0.07, 0.1], "position": [0, 0, 0.006]}
    ]}
  },
  "objects": [
    {"name": "table", "shape": "plane", "material": "table", "scale": 4},
    {"name": "mug", "shape": "mug", "material": "glaze", "anchor": "bottom", "rotation": [0, 0, -35]}
  ],
  "camera": {"position": [0.1, -0.42, 0.2], "look_at": "mug", "fov": 28}
}
```

Sizes are in metres and z is up. `kiln schema` prints every field there is.

## With an agent

    ./kiln skill add              # teaches Claude Code and Codex to use it
    ./kiln mcp scene.json         # or gives any agent tools for one scene, over MCP

## Docs

- Making things: [models](docs/models.md), [materials and light](docs/materials.md), [characters](docs/characters.md),
  [drawings and text](docs/drawings.md)
- Making them move: [physics and the sea](docs/physics.md), [sound](docs/sound.md), [films](docs/films.md)
- Getting them out: [all commands](docs/commands.md), [drawn looks and sprites](docs/looks.md),
  [export to `.glb`](docs/export.md), [background work and other computers](docs/background.md)
- [The window](docs/window.md), and [the kit](kit/README.md) for writing narrated films in TypeScript

It is young, and the scene format still changes. Linux has only been tried on Intel graphics, and can't do `--fast`, `glow`
or videos inside scenes yet. To change Kiln itself, see [CONTRIBUTING](CONTRIBUTING.md).

## License

[MIT](LICENSE). The fonts inside are under the [SIL Open Font License](fonts/OFL.txt).
