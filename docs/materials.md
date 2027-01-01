# Surfaces

A material can be `like` a ready-made one: wood, bricks, tiles, stone, ground, metal, cloth. Whatever else it says changes
that one, and so does a layer with the name of one of its layers:

    "wall": {"like": "bricks", "tint": [1, 0.9, 0.8], "layers": [
      {"name": "bricks", "color": "#b9b0a0"},
      {"name": "damp", "pattern": "ramp", "size": 0.5, "warp": 1, "color": "#3b3a30", "amount": 0.7}
    ]}

- Layers are painted over each other in order. Each is a pattern with a colour, a roughness, how metallic it is, how high it
  stands out, or only some of these.
- Sizes are in metres, so a brick is as large on a shed as on a tower. `pattern_scale` is for toys and giants.
- `roughness_scale` polishes all layers at once: 0.3 makes any floor shiny.
- There is nothing to unwrap or to bake. Patterns are worked out where light meets them: sharp up close, calm from afar,
  and they stay in place on what bends. They can be animated like any other field.
- `each` gives every plank its own grain. `"space": "world"` lets a pattern go on from one wall to the next.
- `image`, `normal_image` and so on take pictures of your own. `"tiled": false` shows one once, as a label. `image`
  may also be an .mp4 or .mov, for a screen that plays; see `moment`.
- To compare looks: `--sheet --shot "a materials.wall.like=marble" --shot "b materials.wall.layers.damp.size=1"`.
- `sheen` is for soft cloth such as wool, felt and velvet: a pale rim where it is seen from the side.
- Relief changes how light falls, not the outline. A picture with layers takes about one and a half times as long.

`"environment": {"sky": {"sun_height": 6}}` is a real sky with its sun, worked out from how air scatters light. Low suns are
much darker, as they are outside, so use `"exposure": "auto"` with them. `"image": "field.hdr"` lights a scene with a
picture, and `background` only changes what the camera sees behind everything.

`"fog": {"distance": 30}` in `environment` hides things the more the further away they are, until next to nothing is left of them
at 30 metres. With `"height": 1` it lies on the ground and thins out above. It doesn't show the beams of lamps. `"glow": 0.3` in `render`
lets light spill around what is brighter than white, such as neon with an `emission_strength` of 6. Both cost next to nothing, with
`--fast` as well. The glow is only there on Macs so far.

A light of type `area` shines everywhere in front of it. With `"beam": 60` it is a spotlight 60 degrees wide, and `beam_edge` says
how soft its rim is. Chrome is only as good as what it reflects: small bright lamps in dark surroundings give it contrast, and
large ones wash it out.
