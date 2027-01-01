# Things that fall

`"physics": {}` makes an object a real thing: it falls, rolls, tips over and gets knocked about. Everything else in the scene
is solid for it, and pushes it around when it moves: a floor, a bat, a walking figure's feet.

    {"name": "ball", "shape": "sphere", "position": [0, 0, 3], "physics": {"bounce": 0.8}}
    {"name": "wall", "shape": "box", "scale": [0.4, 0.2, 0.2], "repeat": {"count": [6, 1, 9], "spacing": [0.4, 0, 0.2]}, "physics": {}}
    {"name": "stone", "shape": "rock", "on": "hero.right_hand", "on_until": 1.2, "physics": {}}
    {"name": "door", "shape": "box", "physics": {"joints": [{"type": "hinge", "at": [-0.5, 0, 0], "opens": [0, 110]}]}}

- Its keys, or the hand that has it, bring it to where it is let go, and it goes on as fast as it was moving. So a figure
  throws by moving its arm. `velocity` and `spin` add to that, and `from` says when.
- With `repeat`, every copy falls by itself. Joined to its own name, they make a chain.
- `joints` hold it to another object or to a place: `ball`, `hinge`, `fixed`, `rope` and `spring`.
- It weighs what wood does unless `mass` says otherwise. Hollow shapes are hollow: a bowl holds what falls into it.
- `physics.gravity` of the scene is another planet.
- `--time rest` is a picture of when all of it lies still, even if the film is over before that. What still moves after 10 seconds is named.
- There is nothing to bake. A change is worked out again when it is needed, the same way each time, and any frame can be
  looked at by itself. Without a `duration`, a film lasts until all lies still, or 10 seconds.
- A wall of 972 bricks that a ball breaks down takes 5 seconds to work out for a film of 6, and 22 in Blender 5.3 with its
  own settings, on an M1 Pro.
- `kiln check` says what hit what, when and how hard, where each thing comes to rest, and what fell out of the scene or
  started inside something else. So an agent can tell whether the ball lands in the bowl without a picture.
- `export` writes it as movement, a node for every copy.

`kiln example physics` has most of it. Bodies that go limp, things that break, cloth and water that pours are not there yet.

## Open sea

A mesh can be `water`: a sea to the horizon, with the waves that a wind makes on real ones. This is a first version.

    "materials": {"water": {"color": "#0b414a", "roughness": 0.05, "ior": 1.33}},
    "meshes": {"sea": {"water": {"wind": 9, "toward": -60, "seed": 3}}},
    "objects": [{"name": "sea", "shape": "sea", "material": "water"}],
    "render": {"duration": 6}

- `wind` is in metres a second: 4 is a breeze, 8 has some white tops, 22 is a storm. `height`, `chop` and `foam` change what it makes.
- It moves by itself for as long as `duration` says, and any frame can be looked at by itself.
- The colour is that of the thin tops of waves. Foam lies where they fold over, and fades after that.
- Give the camera a `position` above it, higher than the waves. The mesh is finest where the camera looks.
- `--quick` smears what the water mirrors, so take `--draft`, or `--fast` on a Mac.
- Nothing floats on it yet, it knows no coast, and there is nothing to see under it. `bench/scenes/sea.json` is an example.
