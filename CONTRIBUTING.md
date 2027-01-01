# Working on Kiln

    blood build -o kiln
    blood test --release src/FILE.blood --timeout 120    # the tests of a file you changed
    blood test --release --timeout 120                   # all of them, a minute or two

- Keep `--release`: without it the slowest tests take over a minute each.
- Blood doesn't see changes in `native/`. After those, test the file in `src/` that uses it, such as `src/gpu.blood`.
- After changing `native/kernel.slang` or `native/shared.h`, run `native/build_vulkan.sh`. It needs
  [slangc](https://github.com/shader-slang/slang/releases).
- GitHub runs all tests on Linux for each push and pull request, and on a Mac those about pictures. The Mac's others run once a
  day. `./tests.sh` has the same parts: `render`, `fast`, `window` and `program`. GitHub's Macs can't do some of `--fast`, so those
  tests only count on a real one.

## Against other programs

    python3 bench/race.py scene.json /tmp 64      # speed against Cycles, at equal noise
    bench/run.sh scene.json /tmp 1024             # do the images match Cycles?
    python3 bench/falls.py                        # physics against Blender's
    ./kiln gpu bench/scenes/model.json            # the scenes to compare devices with

## Layout

- `src/schema.blood`: the scene format. Validation, defaults and `kiln schema` all come from it.
- `src/validate.blood`, `src/scene.blood`: checking a scene and turning it into structs
- `src/animate.blood`: keyframes. A moment of a film is an ordinary scene with the values of that moment.
- `src/view.blood`: cameras, framing and camera moves
- `src/glb.blood`: reads `.glb` files. `src/figure.blood`: bone names, clips, poses, bending meshes.
- `src/parts.blood`: reads a model's parts. `src/solid.blood`: how far any point is from them.
  `src/surface.blood`: turns that into triangles, by dual contouring on an octree. `src/rig.blood`: its bones and
  clips, and which skin follows which bone. `src/reach.blood`: hands and feet that reach.
  `src/attach.blood`: things that others hold or carry.
- `src/morph.blood`: how much there is of every morph, and what that does to a mesh. `src/sway.blood`: where the skin
  of a built model goes when its parts change.
- `src/look.blood`: drawn looks, their palettes and large pixels. The kernel draws them. `src/sprites.blood`: sprite sheets.
- `src/drawing.blood`: flat shapes and what they become. `src/path.blood`: curves, outlines and one shape turning into
  another. `src/fill.blood`: what is inside of them, as triangles. `src/svg.blood`: reads .svg files. `src/font.blood`: reads fonts,
  with Kiln's own in `src/letters.blood`, which `fonts/pack.py` writes.
- `src/falls.blood`: what falls, from the scene and back into it. `src/tumble.blood`: how things move and push each other,
  with `src/ties.blood` for joints and `src/hull.blood` for where two of them touch. `src/carve.blood`: cuts hollow
  shapes into pieces without hollows. `src/slices.blood`: the same bit by bit, for the window.
- `src/sound.blood`: what is heard when, where and how loud. `src/tones.blood`: the sounds that Kiln makes. `src/listen.blood`:
  what it all sounds like, in words.
- `src/surfaces.blood`: ready-made materials, and reading layers. The kernel paints them.
- `src/sky.blood`: skies, from `.hdr` files or worked out, and where in them to look for light
- `src/export.blood`: writes `.glb` files, and one model as one. `src/export_scene.blood`: a whole scene.
  `src/borrow.blood`: copies parts of other `.glb` files as they are.
- `src/world.blood`, `src/mesh.blood`, `src/obj.blood`, `src/bvh.blood`, `src/glass.blood`: what the GPU reads
- `src/sea.blood`: the waves of open sea.
- `src/effort.blood`: which parts of a picture get how many samples. Knows nothing about the GPU.
- `src/light.blood`: where light comes from, and what keeps it away.
- `src/crop.blood`: parts of a picture. `src/differs.blood`: what differs between two. `src/photo.blood`: how a model differs from a photo, and where that was taken from. `src/motion.blood`: mistakes in how things move.
- `src/window.blood`: what goes on in the window, and `src/eye.blood`: looking around by hand. `src/hands.blood`:
  touching, dragging and the card. `src/home.blood`: the app, with its scenes and what one can put in. `src/touch.blood`: what that changes in a scene. `src/panels.blood`: every detail, from `src/details.blood`, and six versions or looks to choose from, from `src/six.blood`.
  `src/drawn.blood`: words, pictures and flat scenes. `src/pencil.blood`: drawing by hand, with `src/stroke.blood` making curves of it.
  `src/inside.blood`: one shape of a drawing, with its points in `src/knots.blood`. `src/posing.blood`: a figure's joints.
  `src/apart.blood`: a model's parts, with `src/solids.blood` changing the text. `src/pieces.blood`: those of a `.glb`.
  `src/strip.blood`: keys, curves and ways, from `src/moves.blood`. `src/ears.blood`: the sound. `src/cutting.blood`: the shots of a film. `src/dial.blood`: the sun, from `src/sun.blood`. `src/edit.blood`: changing a file
  without disturbing the rest of it.
- `src/serve.blood`: `kiln mcp`, what an agent can do with a scene. `src/models.blood`: what it can think with. `src/skill.blood`: what an agent anywhere else should know about Kiln. `src/steps.blood`: its steps in words. `src/mate.blood`: the agent at the side of the window,
  with `src/questions.blood`, `src/mine.blood` (what a person set by hand), `src/compare.blood` and `src/circle.blood`.
  `src/tasks.blood`: what the window leaves to the background Kiln.
- `src/background.blood`: the background Kiln, with `src/jobs.blood` for what it knows, `src/wire.blood` for how it talks,
  `src/work.blood` for the processes that do the work, and `src/ask.blood` for asking it.
  `src/far.blood`: having it done on other computers. [How it works](docs/background.md)
- `src/device.blood`: what the graphics card is and can do
- `src/render.blood`, `src/film.blood`, `src/report.blood`, `src/main.blood`: rendering, images, reports, commands
- `native/kernel.slang`: the path tracer, denoiser and solid view, for Metal and Vulkan.
- `native/shared.h`: the list of kernels and the sizes of what goes in and out, for the kernel and both bridges.
  `native/bridge.h`: what the bridges have in common. `native/oidn.h`: how they use Intel's denoiser, which `src/denoiser.blood` fetches. `src/layout_tests.blood` checks that Blood and the kernel mean the
  same data.
- `native/metalfx.metal`: what MetalFX needs to know, such as how everything moves, and what is done with its answer
- `native/metal.m`, `native/movie.m`: the bridge to it on a Mac, and `.mp4` files through Apple's hardware encoder. `native/sound.m`: reads and plays sound.
  `native/photo.m`: cuts what is in front out of a photo. `native/no_photo.c`: says that it can't, on Linux.
- `native/window.m`, `native/touch.m`, `native/home.m`, `native/talk.m`, `native/chat.m`, `native/message.m`, `native/jobs.m`, `native/details.m`, `native/six.m`,
  `native/strip.m`, `native/sun.m`, `native/question.m`, `native/compare.m`: the window on a Mac, what goes
  with a thing that is touched, the app's tools and scenes, the agent, films in the making, every detail, six versions, the film strip, the sun,
  the agent's questions, and before and after. They decide nothing. `mac/` makes the app out of it. 
- `native/gnome/`: the same in GTK, for Linux. `linux/` makes the packages out of it. `native/no_window.c` stands in where a
  program is built without GTK.
- `native/vulkan.c`, `native/ffmpeg.c`, `native/sound.c`: the same functions for Linux. `native/kernel.spv` is the kernel, compiled for
  Vulkan by `native/build_vulkan.sh`. Run that after changing the kernel.

Only `native/` knows which system it is on. The kernel is one file for all of them, and decisions belong in Blood, so
that they are made once.
