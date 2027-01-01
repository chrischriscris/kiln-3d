# Drawn looks

`look` says how a picture is made. `{"style": "cel"}` is all it takes; the others are `flat`, `comic`, `ink` and `pixel`,
and `real` is what you get without one. Everything that a style does can be set by itself:

    "look": {"style": "cel", "steps": 3, "line": 4, "line_color": "own", "shadow_pattern": "dots", "drawings": 12}

- Shading in steps, plain colours, or ink on paper. Shadows are hard, and come from the strongest light: a sun, if there is one.
- Lines go around things and along their edges and folds. `line_color: "own"` makes each a darker version of what it is
  on, and `wobble` draws them by hand. `"lines": false` keeps them off an object. They go on real light as well.
- `pixel` makes large pixels with hard edges, and `colors` allows only so many: a number picks the best ones for
  the whole film, `"pico-8"` and others are known by name, and a list is your own.
- `drawings` holds each drawing for a while, 12 in a second, say, as in animated films.
- `camera.flat` takes the perspective away, for side views and isometric ones; `camera.tall` is how many metres fit in.
- `render.transparent` leaves out what is behind everything. An .mp4 can't hold that; `frames/####.png` can.

There is no light to wait for, so there is no grain either, and `samples` don't matter.

## Sprites

`kiln sprites scene.json -o hero.png` puts everything a thing does into one picture, and says in `hero.json` where each
frame is. (If that is the name of a scene, it is `hero-frames.json`.)

    kiln sprites scene.json -o hero.png --only hero --directions 8 --clips walk,run --fps 12 --size 64x64

- What the thing carries comes along. Without `--only` it is the only thing there, or everything together, but for the floor.
- `--directions` turns it: 4, 8 or 16 all around, or some, such as `e,w`. South is towards the camera. The camera and
  the light stay where they are, so every side is lit the same way. Without it you see what the camera sees.
- All frames have one scale and one spot to stand on, which the file gives as the anchor. Set `camera.tall` to have the
  same scale in several sheets.
- Phaser reads the file with `load.aseprite` and `anims.createFromAseprite`, PixiJS with `Assets.load`. Godot, Unity and
  others have importers for Aseprite's format, which this is.
- `--normals` adds a second sheet that says which way each pixel faces, for light in the game.
