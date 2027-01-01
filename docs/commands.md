# Commands

`kiln help` lists all of them with their options. This page shows what they are good for.

    ./kiln example > scene.json
    ./kiln render scene.json -o scene.png
    ./kiln render scene.json --draft                 # real light in a fraction of a second
    ./kiln render scene.json --solid                 # shapes only, faster still
    ./kiln render scene.json -o s.png --sheet --shot "left from=left" --shot "close look_at=ball zoom=3"

    ./kiln render scene.json --draft --crop mug --closer max     # one thing from close up, and no light spent on the rest
    ./kiln compare old.json scene.json -o changed.png           # what a change did, where, and to which objects
    ./kiln compare photo.jpg scene.json --only mug -o mug.png   # how a model differs from the real thing

    ./kiln light scene.json mug                      # why it is as dark or bright as it is: which lights, and what is in their way

    ./kiln example animation > move.json
    ./kiln check move.json                           # mistakes, also in how things move, without a picture
    ./kiln render move.json -o strip.png --strip 9 --draft
    ./kiln render move.json -o move.mp4
    ./kiln help

    ./kiln inspect hero.glb                          # its bones, clips, size, and what Kiln can't use
    ./kiln render hero.glb --draft                   # show it, no scene needed
    ./kiln example hero.glb > hero.json              # a scene to start from

    ./kiln example model > model.json                # a mug and a gear, built from parts
    ./kiln render model.json --only mug --sheet      # one object, from all sides
    ./kiln inspect model.json mug                    # size, volume, parts that do nothing or hang loose
    ./kiln export model.json mug -o mug.glb          # one mesh, for other programs

    ./kiln example character > hero.json             # a figure that walks, and a windmill
    ./kiln example face > face.json                  # a head that talks, blinks and smiles
    ./kiln example cutout > pip.json                 # a flat character that walks, cut out of paper
    ./kiln example title > title.json                # words that pop in, and a drawing that changes shape
    ./kiln example physics > fall.json               # a marble, dominoes, and a ball that breaks down a wall
    ./kiln example sound > marbles.json              # marbles that ring as they land
    ./kiln listen marbles.json                       # what that sounds like, in words
    ./kiln example cuts > film.json                  # a film that is cut from several scenes
    ./kiln render hero.json -o walk.mp4 --draft
    ./kiln render hero.json -o walk.mp4 --quick     # about a twentieth of a second for each frame in full HD, and close to the real thing
    ./kiln render film.json -o film.mp4 --fast      # without rays, on a Mac. After a change only the seconds that show it are made again
    ./kiln export hero.json -o hero.glb              # all of it, for Blender or a game

    ./kiln example surfaces > surfaces.json          # all ready-made materials under a real sky
    ./kiln inspect oak                               # what one is made of

    ./kiln render hero.json --set look.style=cel     # drawn instead of real, in a fraction of the time
    ./kiln sprites hero.json --only hero --directions 8 --set look.style=pixel    # a sprite sheet for a game

    ./kiln gpu                                       # what does the work, and what it can do
    ./kiln gpu scene.json --samples 32               # what each of its shortcuts brings

    ./kiln render hero.json -o walk.mp4 --later      # in the background, whatever happens to this terminal
    ./kiln jobs                                      # how far it is

    ./kiln computers add attic me@192.168.0.7        # another computer, over SSH
    ./kiln render hero.json -o walk.mp4 --on attic   # made there, and the file comes back here

    ./kiln window scene.json                         # look around, touch things
    ./mac/app.sh                                     # makes Kiln.app, which opens on empty space
    ./linux/app.sh                                   # makes packages of the same app for Linux

Everything is a command, and nothing needs a screen. The [window](window.md) is for working by hand, with an agent as
a teammate: put things in, drag them, change their material, colour and size, make them move, set the sun, and ask Claude Code or Codex at the side for
the rest. It shows the real picture, and follows the file while anyone edits it. All of it can be undone.

Long work can go to the [background](background.md): it survives closing the window or the terminal, goes on after a
restart, and makes way while someone works in the window. It can also be done on
[another computer](background.md#on-another-computer), which needs nothing but SSH: Kiln brings itself along.
With `--on all` this computer and the others [make one film together](background.md#one-film-several-computers).
`./linux/build.sh` makes the programs that a Mac takes along to Linux computers, with Docker.

`kiln mcp scene.json` gives any agent the same tools for one scene, as an MCP server. There `compare` shows what its last change did, or all of them. What a person set by hand in the window
is refused there, unless the call says that they asked for it.

`kiln skill add` teaches Claude Code and Codex to use Kiln on their own: how a scene is made, how to look at it, what makes it look good,
and where to find the rest. It goes into `~/.claude/skills` and `~/.agents/skills`, or into the folder one names, such as a project's.
`kiln skill` prints it, and `kiln skill remove` takes it away. After moving Kiln, add it again: it says where Kiln is.

`kiln schema` prints the whole scene format, and `kiln schema materials.layers` one part of it. `render` reports what is in the picture: which objects
are visible, cropped, hidden (and behind what) or off screen (and where), how noisy and how bright
the image is, and warnings such as objects sunk into the floor. For a film it says when each of those
things happens.

`kiln check` goes through the whole animation without making a picture, mostly in under a second. It says what moves
when and how fast, when that is out of the picture and where the camera cuts, and warns of things that jump, shake, or are
there, gone or elsewhere for a frame or two. It judges by what the camera sees, so what is too small to notice is left out.
A jump that is meant ends in a key with `"ease": "hold"`.

`--crop` makes a part of the picture, `left,top,right,bottom` in pixels or the name of an object, exactly as it is in the
whole one. `--closer 4` makes it four times as large, with real detail. With `--time` or `--shot` it is that moment or that view.

`kiln compare` takes two pictures, or two versions of a scene, which it shows from the same place and equally bright. Its
answer lists the places that differ, by how much an eye would notice, with the objects there. Noise doesn't count.
Its picture has before, after, and only what changed.

With a photo and a scene it says how a model differs from the real thing: `kiln compare photo.jpg scene.json --only mug -o mug.png`.
It cuts the thing out of the photo, finds where it was taken from, and lays both outlines over each other: how much matches,
what is missing or too much, and whether the model is too wide or too narrow. It prints that camera as a `--shot`. Give it to the next version, so
that both are measured from the same place. While the shape is far off (it warns below 88%), the camera is only a guess, so look at the
picture, and if it shows another side than the photo, say where from yourself. It measures outlines, so a dent in the middle or an eye in the wrong place
doesn't count. It also takes a photo that is cut off at an edge, but not one that is tilted. On Linux the photo needs
a plain background or a see-through one, since there it's macOS that finds what is in front.

`kiln light` says where the light comes from that a pixel, an object or the whole picture shows: how much each light brings,
straight or off other things, and how much of it something else keeps away. In words, too: "shade keeps away 76% of the light
from bulb", "desk is dark by itself: it sends back only 5% of the light on it". It follows the same paths as a render does,
so the sum is the brightness of the picture. It takes about a second.

No two bricks are quite alike: copies made with `repeat` differ a little in how light and warm they are (`vary` in it says how much, 0 is not at
all), and the edges of boxes and cylinders catch the light as if they were a little round. Only the light on them does that, so nothing falls or
fits differently. `edges` on an object is how wide, in metres, and 0 is for boxes that should look like one piece.

`samples` is an average: noisy parts of a picture get more, calm ones fewer, for the same amount of work.
`--set render.adaptive=false` gives every pixel the same. `noise_target` stops early once the picture is clean enough.

## Shortcuts

Some devices have faster ways to a picture. `kiln gpu` lists those that yours has. With a scene it also takes
that picture with and without each of them, and says how long it took and whether the picture stayed the same.
`--without NAME` leaves one out and `--without all` all of them, for when a driver gets something wrong.

`metalfx` is for films only, and makes them better, not the same. On macOS 26 and later, frames use what earlier ones found:

- In hard light, such as a room lit by way of its walls, 16 samples look like 64 without it, in a third of the time.
  Such films also flicker less. Out in the sun there is little to win, and it makes no difference worth mentioning.
- It costs about 30 ms a frame and 480 MB at 1920x1080. Films too large for that in this Mac's memory do without.
- MetalFX alone drags moving shadows and reflections along. Where the samples of a frame say otherwise, they win.
- The answer has `"denoiser": "metalfx"` when it was used. Pictures by themselves never use it.

`oidn` is Intel's Open Image Denoise, a network that has seen many pictures with grain and without. It is better than Kiln's own
denoiser, but takes more room than all of Kiln, so it isn't there until `kiln denoiser add`, or "Get Intel's Denoiser"
in the app's menu, fetches it from its makers. `kiln denoiser remove` takes it away.

- Pictures of 16 samples have a fifth to two fifths of the error, and are mostly better than those of 64 without it. Films flicker
  up to 40% less than with MetalFX, and never more, so MetalFX stays out then.
- On an M1 Pro, a picture of 1920x1080 takes a second more, a draft a quarter of one, and a frame of a film 0.6 seconds. Pictures need
  1.3 GB of memory at that size, films 2.2 GB. If you have the time for many samples, the difference gets small.
- In the window it comes in once a picture has been in the making for long enough to be worth the wait.
- Films made on several computers at once do without, as all of their frames have to be smoothed the same way.
- Where it runs: Macs with Apple's chips, and Linux on x86-64, there on cards by NVIDIA, AMD and Intel or else on the
  processor. If it can't work, Kiln's own steps in, and the answer has a warning.
- Only version 2.5.1 gets in, checked by its SHA-256. Without a way to github.com, bring the file: `kiln denoiser add FILE`.

To add one, for example Apple's or NVIDIA's ray tracing hardware:

- Give it a name in `src/device.blood` and a flag in `native/bridge.h`.
- Let `kiln_gpu_shortcuts` offer it where the device can do it, and take it only while `shortcuts` has its flag. The
  ordinary way has to stay next to it.
- `kiln gpu bench/scenes/room.json` then says whether it is worth it, and the tests whether the picture is still right.
