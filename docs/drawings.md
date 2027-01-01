# Drawings

A mesh can be flat: a list of shapes, each in front of those before it. Drawings stand upright in the same space as
everything else, so the camera, the looks, sprites and films work with them, and they mix with solid things.

    "meshes": {"title": {"drawing": [
      {"name": "sun", "shape": "ellipse", "size": 1, "fill": {"colors": ["#fff3b0", "#f8961e"], "angle": 90}},
      {"name": "words", "shape": "text", "text": "Slow Morning", "font": "poster", "size": 0.5, "fill": "#ffffff", "way": "pop"}]}},
    "objects": [{"name": "title", "shape": "title"}],
    "animate": {"meshes.title.drawing.words.shown": {"0s": 0, "1.5s": {"value": 1, "ease": "linear"}}}

- `rect`, `ellipse`, `polygon`, `line` and `path`, which is written as in an .svg but with y going up. `fill` and `stroke` take
  colours, colours that run into each other, or see-through ones (`#rrggbbaa`). `inside` and `outside` cut one shape
  with another.
- `picture` shows a .png or .jpg, see-through parts and all. If it holds many frames, `columns`, `rows` and `frame` play them.
  An .mp4 or .mov plays along with the scene, or shows the `moment` that its keys say, to cut, delay, slow down or hold it (Mac only for now).
- `svg` takes a whole .svg file, and `{"file": "logo.svg"}` alone is a mesh as well. `only` and `without` pick from it by id.
  Blurs, shadows and other filters are left out, and so is movement of its own. Kiln says what it left out.
- `text` has eight fonts built in, or takes any .ttf or .otf. Letters, words or lines arrive as `shown` goes from 0 to 1, in one of eight
  ways. `value` counts, `wave` waves, and `follow` puts the words on a line. Scripts whose letters join or that go from
  right to left don't work yet.
- **Everything can change over time**, by `meshes.NAME.drawing.SHAPE.FIELD` in `animate`. Two paths turn into one another whatever they are
  made of, and `trim` lets a line draw itself.
- **Cut-out characters** have `bones` and `clips` like any other model. `bone` says what a shape goes with. In an .svg, the
  things whose id is the name of a bone go with that bone. A bone with a `to` bends what is on it.
- `depth` makes letters and logos thick, and `material` gives them gold instead of a colour.

`kiln inspect scene.json title` lists the shapes, how large they are and what an .svg has in it. In a `.glb`, a drawing that changes
its shapes is one picture of itself; bones and clips go along.
