# Kiln in the background

Films take minutes, and agents think for a while. Neither should need a window, or a terminal that stays open. So there
is a background Kiln that does such work: one per person, started by whoever needs it first, and gone five seconds after
there is nothing left to do. Nobody has to know that it is there.

    kiln render scene.json -o film.mp4 --later       # hands it over, and is done
    kiln jobs                                        # what there is, and how far
    kiln jobs wait                                   # until all of it is done
    kiln jobs stop JOB, go JOB, forget JOB

The window hands its films, pictures and agents to the same one. Close it, and they go on. Open it, and there they are.

- A job is the scene **as it was** when it was asked for, with every file it uses. Changing the scene meanwhile doesn't
  change the film.
- A film is made in stretches of one second, each its own file. One that is stopped, or cut off by a crash or a restart,
  goes on from its last whole second. At the end they are joined as they are, without encoding anything again.
- On a Mac those seconds stay for the next film, in `~/Library/Caches/Kiln/Films`: made again after a change, only what looks different is made. Not
  so if several computers make it together.
- Whoever works in the window goes first. While they turn or drag, the film stands still, and goes on right after.
- Every job has a process of its own. Whatever goes wrong with one leaves the others, the background Kiln and the window
  alone. One film or picture is made at a time, because there is one graphics card; agents work beside it.
- A Mac doesn't fall asleep by itself as long as there is work. Closing the lid still puts it to sleep.

## On another computer

    kiln computers add attic me@192.168.0.7          # or ssh://me@studio:2222, or a name from SSH's settings
    kiln render scene.json -o film.mp4 --on attic    # waits for it; with --later it doesn't
    kiln computers check attic                       # whether it can be reached, and what does the work there

In the window it is File > Make On, which the film button also shows on a right click. What is chosen there holds for the
agent too, unless it is told otherwise.

- All it takes there is SSH and a key of yours. Kiln brings its own program along, the one for that kind of computer, and
  keeps it in `Programs` in its folder there. For films it needs `ffmpeg` there, and on Linux a Vulkan driver.
- The background Kiln here sends one helper with each job. It hands the job in at the background Kiln there, says here how
  it goes, and brings home what was made. So all that is true of films here is true of those too: they go on without the
  window, can be stopped and gone on with, and go on after a crash of either side.
- Once it is handed in, the other computer needs nobody. This one can sleep, or lose the network. The helper tries again
  after 1, 2, 4 and up to 30 seconds, asks for the same job, and hears what changed since.
- Only files that the other computer lacks are sent. It never learns where the scene is, or where the film goes, and only
  plain names are taken from it. What was made is fetched in pieces, so a break costs one piece, and is forgotten there.
- They don't need this computer's graphics card, so up to six are under way at once beside one that is made here. Each
  computer still makes one at a time, and people who work there go first.
- Something that can't be reached before the job was handed in is an error, said at once, with what to do about it.
- Nothing is ever asked in the background. The first login, where SSH shows a computer's fingerprint, is
  `kiln computers add` in a terminal, or `ssh` itself. `KILN_SSH` names another program to use instead of `ssh`.
### One film, several computers

    kiln render scene.json -o film.mp4 --on all      # this one and all others

In the window it is the last one in Make On: This Mac and the other one, or All of Them.

- This computer starts at the first frame, and the others make single frames from the last one on. They meet wherever
  their speeds let them, so nobody has to know beforehand how fast anyone is.
- **Nobody waits.** A computer gets as many frames as keep it busy for a second and a half. If this one arrives at a frame
  that is still in the making elsewhere, it makes it itself. A slow or lost computer never makes a film later than it
  would be without it.
- Frames come back as `.png`, without any loss, and are all encoded here. So there is no seam in the film, neither in the
  picture nor in the file.
- What is said about a film (who hides whom, and when) is worked out here for every frame, wherever it was made. The
  report says how many frames came from where, and whether something kept a computer from helping.
- All use Kiln's own denoiser: not all may have Intel's, only a Mac has MetalFX, and that needs the frame before. Quick
  films look rougher with it.
- While someone works in the window, only the part of this computer stands still.
- It pays off with computers of about the same speed. One that is ten times slower saves a tenth of the time at most.
- Pictures aren't shared yet, and neither are `.pfm` films.

### And else

- Old programs stay in `Programs` there, about 5 MB for each version of Kiln that was used.

## How they talk

Tools of this kind usually send events: started, frame 1, frame 2, done. Whoever misses one is wrong from then on, and
needs another way to find out what is true. So nothing here is an event.

1. **State, by number.** Every change of anything gets the next number. A caller says "I know everything up to 41", and
   hears what is different now, in one message. It doesn't matter whether they were away for a millisecond or a week, and
   a slow one gets fewer, larger answers instead of a queue. Numbers belong to an *era*, one run of the background Kiln.
   With an old era, everything is sent once more.
2. **Files go by what is in them.** A job names its files by a digest of their content. The answer says which of them
   are lacking, and only those are sent. A model that ten films use is sent and stored once.
3. **The same request is the same job.** A job's name is a digest of all it takes. Asking twice, after a lost connection
   or by a second click, changes nothing.
4. **People first.** Whoever needs the graphics card right now says for how long, in milliseconds, and says it again while
   that lasts. Nobody has to give it back: a window that crashes stops saying it.

It is made for a stream of bytes in both directions, and doesn't care which. On one computer that is a Unix socket,
`kiln.sock` in Kiln's folder, open to the same user only. To another one it is SSH, which runs `kiln connect` there. That
passes everything on to the socket. Before the messages it says `KILN here` on a line of its own, as a login may print
other things first.

### Messages

A message is a head and a body: the length of each as 32 bits, least significant byte first, then the head as JSON, then
the body as plain bytes. Only pictures and files have a body.

What a caller says, and what comes back:

| Head | What it means | Answer |
| --- | --- | --- |
| `{"hello": 1}` | which version of these messages it speaks | `{"hello", "build", "idle", "understood"}` |
| `{"watch": 41, "era": "…", "heard": {JOB: 7}, "pictures": true}` | tell me what is new after number 41, now and from now on, and what these jobs said after line 7 | news, whenever there is any |
| `{"want": {"kind", "name", "scene", "out", "files": {NAME: DIGEST}, …}}` | do this | `{"job": JOB, "lack": [DIGEST…]}` |
| `{"put": DIGEST}` and the file | here is one that you lack | |
| `{"list": JOB}` | what was made, if it is kept there | `{"files": [{"name", "size"}]}` |
| `{"get": JOB, "file": NAME, "from": 0}` | that file from this byte on | `{"file": NAME, "from": 0}` and up to 4 MB |
| `{"do": JOB, "frames": [95, 94]}` | for a job of the kind `frames`: make these next, in this order, and nothing else. They become `95.png`, and a line of the job says `95` | |
| `{"first": 400}` | I need the graphics card for so many milliseconds. 0 gives it back | |
| `{"stop": JOB}`, `{"go": JOB}`, `{"forget": JOB}` | stop it, go on with it, or forget it | `{"job": JOB}` |
| `{"retire": true}` | make way for a newer Kiln, if you are idle | `{"retire": true}` |

Whatever can't be done is answered with `{"no": "why"}`.

A film or a picture also has `options`, as on the command line, and `doc`, the scene. If `out` is a plain name instead of
a path, the file is kept in the job's own folder until someone fetches it. `on` names another computer to do it. An agent has `program`, `command`,
`args`, `input` and `folder`.

News are `{"era", "now", "whole", "jobs": […], "gone": […], "lines": {JOB: {"from", "text"}}}`: the jobs that changed, as they
are now, and those that are gone. `whole` means to forget what one knew. The last frame of a job comes as
`{"picture": JOB}` with a small `.png` as its body.

The processes that do the work use the same wire: `{"work": JOB, "pid"}` gets them the recipe, then they say
`{"at": 41, "of": 96, "left": 12, "note": "…"}` with a picture, or `{"line": "…"}` for an agent, and in the end `{"made": "…"}` or
`{"failed": "why"}`. They hear `{"stop": true}`, and with `"forget": true` that nobody will go on with it.

One that has frames made elsewhere says `{"take": 4}` when it could use four more, and hears `{"frames": [95, 94, 93, 92]}`
as soon as there are any. It says `{"there": 95}` when that one has arrived, and `{"lend": "why not"}` when something keeps
it, or `{"lend": ""}` when nothing does. The job over there rests after ten seconds without frames to make, and goes on
with the next `do`.

## What is on disk

In `~/Library/Application Support/Kiln` on a Mac and `~/.local/share/kiln` on Linux:

- `Jobs/JOB/`: `card.json` is what anyone may know about it, `recipe.json` all it takes, `lines.txt` what an agent said,
  `part-24.mp4` the second of film that starts with frame 24 where those aren't kept for the next film, `frame-95.png` a frame that another computer made. The recipe and the parts go once the job is done. `made/`
  is what waits to be fetched by another computer. It goes after two weeks if nobody comes.
- `computers.json`: the other computers, and which one is chosen in the window.
- `Files/`: what jobs use, by digest. Files that no job needs any more go.
- `background.lock`: held by the one that runs, so that there is never a second.

## Not yet

- One big picture split between several computers.
