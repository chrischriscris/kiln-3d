# The kit

For films that explain something while a voice speaks. They are written in TypeScript, and what comes out are Kiln's own files. So `kiln check`, `render`, `listen` and the window
work as with any other film. It has only what a real video has needed so far.

```ts
const voice = new Voice("voice.wav", "timeline.json"), say = voice.line(3);

const scene = new Scene(say.first);
const door = scene.add("door", { shape: "door.glb", material: "wood" });
door.key("scale", 0, 0).to("scale", 1, say("puertas"), 0.35);
scene.look(say.first, say("entrada"), { position: [0, -3, 0.5] });

const film = new Film(voice, { width: 1080, height: 1920, fps: 30 });
film.shot("doors", scene, voice.line(4).first);
film.marks.push({ name: "Bisagra", at: say("bisagra"), until: say.last, around: [{ p: [0, 0, 0.4], wide: 0.17, tall: 0.12 }], label: [0, 0.34] });
film.write("out/film.json");
```

- `voice.line(3)` looks for words in that line alone. A word that isn't said there stops the program and shows the line. In the files it stays a word, so a new recording moves everything along.
- Times are those of the film everywhere, also in a scene that begins later. `new Scene(from)` says when it does, and it has to be where the shot before it ends. `{ fade: 0.4 }` after a shot's end lets it appear over the one before.
- `to` goes from what something is now to something else. Two movements that overlap are a mistake, and it says which.
- `follow` writes down what is worked out for every frame, with as few keys as do. Run the program again after a new recording, for these are plain seconds.
- `pose` goes through several shapes of a model as one movement, and `beating` is a squeeze that comes and goes.
- A mark is a loop drawn around something with a white marker, with its name written by hand. It goes along when the camera moves, and the line to its name with it. `p` is a place, or
  `thing.point([0, 0, 0.1])` for a spot on something that moves. ⌥-click in the window copies a place, and tells where that is on the thing.
- `flash` lights a material up for a moment.
- `shape.ts` makes models: solids out of meshes, walls, cuts with a clean face, sheets and ropes, and their other forms.
- `body/` has a person as solids, in metres, to dress and to bend: `trunk`, `arm` and `leg` (`torso.ts`), `head`, a finer mesh for it (`head-mesh.ts`) and a hand at rest (`resting.ts`).
- `new Speech(voice)` in `speech.ts` knows what a mouth does for every sound of a Spanish voice: which one from the words, and how long and how loud from the recording, which has to be a .wav.
  `speak(face, speech, from, until)` moves a face that has the forms `open`, `wide`, `round`, `press` and `bite`. `say: { km: "kilómetros" }` is for words that are said in another way than written.
- `people/` has a presenter who talks to the camera, from the chest up. `presenter(scene).act(speech, from, until, { glances })` speaks, blinks, looks around, and nods where the voice leans on a word.
  `studio(scene)` is a room for them: `bun kit/people/studio.ts voice.wav timeline.json 2` films the first two lines. They have no hands yet.
- `kept(import.meta.path, uses, make)` works out what takes long only once, until something in `uses` or the program itself changes.

## While you work

    bun kit/live.ts path/to/film.ts

opens the film in Kiln and runs the program again every time you save it. The window stays at its moment and shows it as it is now, about a second later. Each scene is a file that works by itself, with
its part of the voice: double-click a shot to open one, or `kiln render doors.json --fast`. To see a few moments at once: `kiln render film.json --fast --time 4,@puerta,@puerta.end+0.5 -o look.png`.

What is changed by hand in the window stays when the program runs again, also if that now says something else, and it lists what that is so that it can go into the program. Then there is nothing left to
keep. `--anew` lets go of all of it. For this it keeps what it wrote last in `.made`, beside the film.

    cd kit && bun install && bun run check && bun test

Films live in projects of their own, not here. One finds the kit with `paths` in its `tsconfig.json`, which Bun follows too:

    "paths": { "kiln-kit": ["../kiln-3d/kit/index.ts"], "kiln-kit/*": ["../kiln-3d/kit/*"] }
