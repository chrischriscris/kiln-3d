# Sound

`sounds` are heard in films. Without any, a film is silent.

    {"name": "knocks", "hits": "all"}
    {"name": "music", "file": "tune.mp3", "from": 12, "volume": -18, "fade_out": 2}
    {"name": "steps", "make": "hit", "as": "wood", "at": [0.4, 0.9, 1.4], "on": "hero"}
    {"name": "air", "make": "wind", "volume": -26, "fade_in": 1}

- `hits` is what falling things sound like: a sound for everything that hits something, just then, by what both are made of, how
  large they are and how fast they meet. `physics` knows all of that, so there is nothing to place by hand.
- `file` is a recording or music. `from`, `length`, `loop`, `pitch` and the fades make it fit.
- `make` needs no file: hit, click, pop, beep, chime, whoosh, riser, rumble, wind and rain. The same `seed` is the same sound.
- `on` an object, a sound comes from where that is in the picture, and gets quieter as it goes away.
- `volume` and `pan` can have keys in `animate`, to make room for a voice.
- What would be too loud when it all comes together is turned down for that moment, so nothing distorts.

`kiln listen scene.json` tells in words what one would hear: what plays when, how loud all of it is, measured as films and music are,
what drowns in what, what is cut off, and where nothing is heard for a while. `-o sound.wav` makes the sound by itself, and
`-o sound.png` a picture of it, a line for each sound. Whether it is any good is for ears.

In the window, sounds lie in a lane under the film strip, to be heard, moved and turned down by hand.

`kiln example sound` has a bit of each. Rooms that echo are not there yet, and neither are voices.
