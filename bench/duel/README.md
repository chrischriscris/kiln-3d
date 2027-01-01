# Kiln against Remotion and Three.js

The same twelve films made by both, 10 s of 1080×1920 at 30 frames a second. `cases.ts` has what is in them.

    bun install
    # public/ needs photo0-3.jpg, clip.mp4 (1080×1920, 10 s) and hero.glb (`kiln export` of the character example)
    bun make.ts                                     # writes the films for Kiln into out/, and public/lump.glb
    kiln render out/words.json --fast -o words.mp4
    bun remotion.ts words                           # as Remotion does it by itself
    bun remotion.ts --mac --at-once 8 words         # with Apple's encoder and more tabs, the fastest found on an M-series Mac

`remotion.ts` says how long rendering took, without the second that bundling and starting the browser take. Render one at a time.

Seconds, best of two for Kiln (the whole command), 27 December 2026:

| film | Kiln | Remotion | Remotion at its fastest |
|---|---|---|---|
| words | 1.7 | 3.8 | 3.3 |
| chart | 1.7 | 3.6 | 2.9 |
| dots (1500 that move) | 2.9 | 4.0 | 3.0 |
| photos | 1.8 | 4.8 | 3.2 |
| clip (a video with words) | 1.8 | 7.8 | 7.0 |
| things | 1.9 | 4.2 | 3.4 |
| lamps (8 with shadows) | 3.0 | 5.6 | 4.0 |
| blocks (3000 that move) | 2.6 | 5.6 | 3.4 |
| model (1.5 million triangles) | 2.6 | 4.4 | 3.8 |
| glass | 5.2 | 4.3 | 3.5 |
| walkers (24 with bones) | 3.7 | 4.7 | 3.6 |
| lens (depth of field) | 3.2 | 4.4 | 3.9 |

Glass is slower because Kiln follows rays through it, where Three.js bends what is already on the screen.
