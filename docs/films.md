# Films of more than one shot

A film that is cut from scenes is a file of its own, beside theirs:

    {
      "render": {"width": 1280, "height": 720, "fps": 30},
      "shots": [
        {"name": "wide", "scene": "room.json", "length": 3},
        {"name": "cup", "scene": "room.json", "from": 3, "length": 1.5, "camera": {"look_at": "cup", "fov": 15}},
        {"name": "outside", "scene": "street.json", "from": 2, "length": 4, "fade": 1},
        {"name": "end", "length": 0.5, "fade": 0.5}
      ],
      "titles": [
        {"text": "The Long Way Home", "at": 0.5, "length": 3, "size": 0.14},
        {"text": "Part one", "at": 5, "place": "bottom left", "way": "rise"}
      ],
      "sounds": [{"name": "music", "file": "tune.mp3", "volume": -18, "fade_out": 1}]
    }

- The order is the film. Make a shot shorter and all that comes after it moves up, so nothing can overlap or leave a gap.
- Every shot begins `from` a moment of its scene. Things that fall are where they would be by then.
- `camera` changes some fields of the scene's camera for that shot, or replaces it if it has a `position` or `from`.
- A shot brings the sounds of its scene, unless it is `silent`. The film's own `sounds` go on across the cuts.
- A shot without a `scene` is black.
- `fade` is how long a shot takes to appear over the one before it, which goes on moving below, and their sounds cross over. The
  first shot fades in from black. A black shot that fades in is a fade out.
- `titles` lie over the picture and go on across the cuts. They have a `place`, `size`, `color` and `font`, and a `way` to arrive:
  typed, rising, popping up and so on. A title can also be a `scene` that one sees through, such as a logo that moves.
- Nothing is copied: change a scene, and the film has it. Shots that go on where the one before ended have no seam, not even in
  the noise or the sound.

A film is kept in stretches of about a second, in `~/Library/Caches/Kiln/Films`, which holds six gigabytes at most. Rendered again after a change, only
the seconds that look different are made, and `kept` in the answer says how many weren't. That goes for films from the app and with `--later` too, but not
for those that several computers make together, for titles that are scenes with light of their own, or for films with `--fast` below 5 seconds. Another
colour in a scene is seen in all of its shots, so those are made anew, and so is what comes after a cut that moves by a part of a frame. With real light
the second after a change is often made anew too, as smoothing goes by the frames before. On a Mac only.
`--afresh` makes everything again.

### Films that go by a voice

A film can have a `voice`, and then a word can stand wherever a time goes:

    {
      "voice": {"file": "voice.wav", "words": "words.json"},
      "captions": true,
      "shots": [
        {"scene": "engine.json", "length": "@the gearbox"},
        {"scene": "gearbox.json"}
      ],
      "titles": [{"text": "300 kg", "at": "@three hundred", "length": 2}],
      "sounds": [{"name": "click", "make": "click", "at": ["@one", "@two", "@three"]}]
    }

- In a scene, so do the keys: `"objects.gear.rotation": {"@turns": [0, 0, 0], "@turns+1": [0, 0, 90]}`. When the voice is recorded
  again, all of it moves to the new times.
- `"@three hundred"` is several words, `"@gear#2"` the second time that it is said, `"@gear.end"` when it has been said, `"@gear-0.2"` a
  bit before, and `"@end"` when the voice is over. A `length` lasts until the word.
- In a shot, words count from where it begins. So a shot of a second gear can simply say `"@gear"`.
- `words` is a list of `{"word", "start", "end"}` in seconds, what Whisper writes with word timestamps, or a timeline in frames. Kiln
  doesn't make the voice or find the words in it.
- `captions` show a few words at a time, with the one being said in another colour. Instead of `true` it can be an object with
  their `size`, `font`, `color`, `highlight`, `outline`, how many `words` and how far `up`.
- A word that nobody says is a mistake, and the message has the closest one. `check` tells the lines with their times, and what time
  each word turned out to be.
- A single scene can have a `voice` too, for movement and sounds. `from` says at which second of it the scene begins, for one from later in a film. Captions need a film, which can be of one shot.

`render`, `check` and `listen` take such a file like a scene. `check` finds shots that go on after their scene is over, cuts
between two views so alike that they look like a mistake, and titles that are gone before anyone has read them. `render film.json --sheet` has a picture of each shot, `--strip 12` goes
through all of it, `--time 4,@door,@door.end+0.5` has the moments one asks for, and `--later`, `--on` another computer and `--on all` work as ever.

In the [window](window.md#films-cut-from-scenes), shots are moved, trimmed and split by hand.

`kiln example cuts` has one to start from. Shots that go slower or faster than their scene are not there yet.

For longer ones there is [the kit](../kit/README.md), which writes such films from TypeScript.
