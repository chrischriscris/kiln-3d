# Models

A model is a short list of named solids that apply in order. Each one adds, cuts, keeps or paints.

    "meshes": {"mug": {"parts": [
      {"name": "body", "shape": "cylinder", "size": [0.08, 0.08, 0.1], "round": 0.008},
      {"name": "handle", "shape": "tube", "points": [[0.035, 0, 0.03], [0.07, 0, 0.025], [0.07, 0, -0.02], [0.035, 0, -0.03]],
       "radius": 0.006, "blend": 0.012},
      {"name": "inside", "shape": "cylinder", "op": "cut", "size": [0.07, 0.07, 0.1], "position": [0, 0, 0.006]}]}}

- Shapes: box, sphere, cylinder, cone, torus, tube (follows points), extrude (pushes an outline up), lathe
  (spins one around), or another model by name.
- `blend` melts a part into what is there. `round` softens edges, `shell` hollows out, `bumps` roughens.
- `mirror`, `repeat` and `around` make copies.
- Parts can change over time: `"meshes.mug.parts.handle.position"` in `animate`. The model is then built again for every picture.
- Every number can be changed from the command line, so versions compare side by side:
  `--sheet --shot "as is" --shot "thin meshes.mug.parts.handle.radius=0.004"`

The result is always a closed surface with crisp edges, built in about a tenth of a second. How fine it is
follows from the thinnest part; `detail` sets it by hand. There are at most 1024 cells along the longest
side, so something under a thousandth of the model's size has to be an object of its own.
Not possible yet: moving single points of the surface, rounding just one edge, sculpting. In the window, parts are pulled, pushed and drawn
by hand: see [the window](window.md).

## Making them move

`bones` go next to `parts`. One with only `at` is a hinge, and carries the parts put on it as a stiff body of its
own. One with a `to` has a length and bends the body around it.

    "meshes": {"hero": {
      "bones": {"spine": {"at": [0, 0, 0.5], "to": [0, 0, 0.8]},
                "left_arm": {"parent": "spine", "at": [0.13, 0, 0.76], "to": [0.27, 0, 0.6], "mirror": "x"},
                "hat": {"parent": "spine", "at": [0, 0, 1.1]}},
      "parts": [..., {"name": "brim", "shape": "cylinder", "bone": "hat", ...}],
      "clips": {"wave": {"right_arm": {"rotation": {"0s": [0, 60, 0], "0.3s": [0, 100, 0], "0.6s": [0, 60, 0]}}}}}}

- The skin finds its bones by itself: a part follows the bones that run through it, and neighbours share the skin
  around the joint between them. `"bone"` on a part decides it by hand.
- `mirror` on a `left_` bone makes the `right_` one. A mirrored part gets each side on its own bone.
- Blends, cuts and paint stay within one body: the skin, or the parts on one hinge.
- Clips are played by objects with `clip` and `blend`, as those of a `.glb`. One that ends where it began, or some
  full turns on, loops without a stop. Objects can also move bones themselves, and `animate` can.
- `inspect` says how much of the surface each bone moves. `export` takes bones and clips along.

## Faces and other shapes

`morphs` go next to `parts` too. Each says what some parts are like when it is all there:

    "morphs": {"open": {"mouth": {"size": [0.06, 0.1, 0.03]}, "jaw": {"position": [0, -0.03, -0.09]}},
               "blink": {"lids": {"rotation": [62, 0, 0]}}},
    "clips": {"talk": {"morphs": {"open": {"0s": 0, "0.15s": 0.6, "0.3s": 0.1, "0.5s": 0.8, "0.7s": 0}}}}

Objects mix them with `"morphs": {"smile": 0.7, "blink": 1}`, and `animate` moves them: `objects.hero.morphs.smile`.
`kiln example face` talks, blinks and smiles.

- They add up. Past 1 there is more of it, and below 0 the opposite. What an object says wins over its clips.
- A clip with only `morphs` leaves the body alone, so `blend` it over a walk.
- The skin in between stretches along. It never tears, so a mouth starts as a thin slit, and eyes start open.
- Parts keep their make: a list of `points` stays as long as it was. Anything else about them can change.
- What turns goes around in steps, up to 8 of them, 25 degrees each. In a file those on the way are called
  `blink_25`, `blink_50` and so on.
- Change parts that meet, such as lips and the mouth they surround, by the same amount. If they slide along each other,
  the edge between them creases.

## Reaching

Say where a hand or foot goes, and Kiln turns the joints above it. In a clip, `reach` takes points in the model:

    "walk": {"left_foot": {"reach": {"0s": [0.08, -0.13, 0.06], "0.4s": {"value": [0.08, 0.078, 0.06], "ease": "linear"}, ...}}}

On an object it takes a point in the scene, or another object to follow, for `.glb` characters too:

    "bones": {"left_hand": {"reach": "ball", "grip": [0.5, 0, 0]}}

- Name the hand or foot. Without such a bone, name the last one of the arm or leg, and its end gets there.
  `inspect` gives the `end` and the `limb` of every bone.
- Feet don't slide when they go back at one speed while they are down, and the object goes forward just as fast.
- Elbows go back and knees to the front. `bend` says otherwise, for a bone of the model or for one object.
- `reach_amount` from 0 to 1 starts and stops reaching without a jump. `joints` lets more bones help: 3 for an arm
  that takes the back along, all of them for a tail.
- What is too far away gets a warning that says by how much.
- Clips turn into plain joint angles, so exports carry them. Reaching on an object goes along only when the whole scene
  is exported.

## Holding and carrying

`on` makes an object go along with another one, or with one of its bones:

    {"name": "flag", "shape": "flag", "on": "hero.right_hand", "grip": [0, 0, -0.1]}
    {"name": "cup", "shape": "cup", "on": "tray", "position": [0.1, 0, 0.02]}
    {"name": "ball", "shape": "sphere", "position": [1, 0, 0.6], "on": "hero.right_hand", "on_from": 1, "on_until": 3}

- `position` and `rotation` are then seen from the bone's `end`, with the model at rest, and `grip` is the point of
  the object that goes there. An object keeps its own size, whatever carries it.
- `on_from` picks it up at that second from wherever it stands, and `on_until` leaves it where it is by then. Let the
  hand `reach` it first.
- A second hand can `reach` for what the first one holds.
- To change hands, give `objects.ball.on` keys in `animate`. `""` is nobody.
