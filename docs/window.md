# The window

Kiln stays a set of commands that need no screen. The window is a place to work by hand, with an agent next to you as a
teammate: you do something, ask for something, fix something yourself, and ask again. There is no mode for one or the other.

`Kiln.app` opens it on a scene of your own, and `kiln window scene.json` on any file.

## Decisions

1. **The picture is the program.** It fills the window below the title bar, and it is the real render: soft light while something moves, all of
   it as soon as it rests. No fixed panels around it. Who wants a plain picture, or no light while moving, [says so](#the-view).
2. **Controls come to the thing.** Touch a vase, and a small card of glass appears beside it with the few things people
   change about vases. Touch the ground, and it is gone.
3. **Words before numbers.** Matte to glossy, small to tall. "Numbers" turns them into numbers, and "Details" opens
   everything the scene format has. That list is made from `src/schema.blood`, as validation and `kiln schema` are, so
   the window can do what the commands can, from the day something is added.
4. **Choose by looking.** "Variations" makes six versions, and you take the one you like, or ask for more like it.
5. **Light and movement are in the picture.** You drag the sun along its path, and a thrown lemon along the way it flies.
6. **Models come apart.** Pull one open to reach its parts, push or draw their outline, and put it together again.
7. **Figures pose by pulling.** Take a hand and the arm follows. Feet stay where they stand.
8. **You and the agent share the file.** Say what you want at the side, and compare before and after by dragging a line
   across the picture. What an agent does in one turn is one step, to keep or to undo.
9. **It asks where it is stuck.** The question stands at the spot it is about. What you set by hand is marked "Set by
   you", and the agent leaves it alone until you let go of it. Circle something to say "this here".
10. **Everything can be undone, and is always saved.**
11. **No modes.** Keys and hands mean the same everywhere. Esc always leads back.
12. **It never freezes.** Whatever takes long can be cancelled, and says how far it is.
13. **Problems show where they are**, with a way to fix them. Kiln finds most of these already, but so far only notices
    things that sink into a flat floor, not into a table.

What we leave out on purpose: a graph of nodes, windows within windows, layouts to manage, a preferences page as long as
a book, and agents that run any code they like. They give the same checked commands as everyone else. Sculpting and
moving single points of models are left out for now. They need tools that Kiln doesn't have.

## How it looks

It looks like the system it is on. On a Mac that is Apple's own glass, buttons, font and menus, not a drawing of them, so
light and dark, large text and VoiceOver work the way they do everywhere else. The only colour comes from what you hold.

On Linux it looks like Linux, not like a Mac: GNOME's own buttons, sliders, menus and dialogs, on solid cards instead of
glass, and everything else in one menu at the top. That is less work than a look of
our own for all systems, because what is on a card is decided once, as plain data ("a slider from matte to glossy, at
0.4"), and each system only draws it with what it has.

**The picture is what one looks at.** On a Mac it goes on under the title bar, so the bar takes its colours. Sliders, and
buttons that are on, are plain black or white, because the colours belong to the scene. An empty scene is a place too: a
pale floor up to a horizon, and a low sun, so the first thing put there already looks like something. What one can add is
shown as little clay models of it, which Kiln rendered itself (`art/pieces.py`).

**Every button says what it does.** The title bar is the system's own: click it twice to fill the screen, drag it to move the
window. The tools in it have their names beside them, and those on a card below them. In a narrow window only the signs are
left. A quarter of a second over any of them says more, with its key. What can't be used right now is grey, and a panel that
is open is marked on its button. "Reset View" is only there while you look from elsewhere.

Two earlier versions got half of this right. One had bare symbols on the picture and no title bar: calm, but nobody could
tell what was what. The next had a row of twelve small signs with names below, in a plain bar: clear, but ugly.

## The app

`./mac/app.sh` makes `Kiln.app`, and [on Linux](#on-linux) there is an entry among the apps. It opens on empty space with a grid of metres. No start page, and no questions.

- "Add", at the left, has the things to put in: box, ball, cylinder, cone, ring, light, text, a pencil, and a model or picture from a file.
  Click one, or drag it to where it should go. Files can also be dropped on the picture.
- Below are your last scenes and a few examples, until you start.
- Scenes are files in `~/Kiln` and save themselves. An untouched one leaves no file behind. ⌘S only says so. File > Rename Scene… changes the name.
- "Numbers" on the card gives exact numbers. They take units: `40 cm`, `1.2 m`, `6 in`.

## The agent

⌘L opens it on the right. It is the Claude Code or Codex that is on the computer already, signed in as you, and it uses
your plan there. Kiln has no account and no key of its own, and sends nothing anywhere itself.

- Beside its name is the model it thinks with, and how hard. The list comes from the agent's own program, so a new model is
  there once that knows it. `kiln models` prints the same list. What you choose goes for all scenes, from your next message
  on, also in the middle of a conversation. Until then it is what the agent does without any settings of yours.
- It knows what you have touched, so "make this taller" works. It also hears from where you look, and what you did by hand
  since you last spoke.
- You can go on working while it does. What you say meanwhile reaches it with its next step.
- All it does in one go is one step to undo. If you did something in between, that is a step of its own.
- It has Kiln's own commands for this one scene: read, change, look, measure, and the guide. No shell and no other files.
- Each scene has its own conversation, and it goes on there the next day.
- It goes on when you open another scene or close the window, and says when it is done.

Other agents can have the same: `kiln mcp scene.json` is an MCP server.

### What it does, as it does it

- What it thinks stands in grey, and appears while it thinks. Long thoughts are cut, with "More" below. Claude Code tells
  them. Codex hasn't told any so far, and they would show if it did.
- Each step has a line, also one that didn't work. Click on it to see what exactly the agent wrote, such as
  `objects › cup › scale: 0.7 → 0.84`, and what Kiln had to say about it.
- When it looks at the scene, the picture it saw stands there. Click on it for a larger one. The last 60 are kept.
- All of it is one text to select and copy.

### What you write

- Return sends, ⇧Return starts a new line, and ↑ in an empty box brings back what you said last.
- Paste or drop up to five pictures into the panel, and the agent sees them too. They are kept with the conversation, and
  gone when you start a new one.

### Its questions

What only you can decide, it asks, and doesn't wait for. A round mark stands at the thing the question is about, and moves
along with it. Click on the mark to open the question and to fold it again.

- Point at an answer, and the picture shows what it would do. Click, and it is done. Nothing is written before that.
- Or write something else, or leave it to the agent with "You Decide".
- A new question opens by itself, unless you are writing or have a thing in hand. It is still there the next day.
- An answer whose changes wouldn't work never gets as far as the window: the agent hears about that, not you.

### Set by you

What you move, turn, size, colour or type in is yours. The hand on the card is filled then, and a click on it lists what
is: place, turn, size, material, shape, movement, or everything. Let go of any of them there, or hold others. Details
has the same hand behind each setting, and "Set by You" in its menu.

The agent is told what is yours. A change to it is refused, unless the agent says that you asked for just that. After that
it isn't yours any more.

- It is kept beside the conversation, not in the scene file. Agents that edit the file directly know nothing of it.
- Whether you really asked, Kiln can't check. It takes the agent's word.
- An answer that you picked counts as set by you.

### Before and after

⌥⌘B, or the button that appears once the agent has changed something. The picture of before is at the left of a line, and
now is at the right. Drag the line. You can still go around, play, and change things.

- "Before" is where the agent's last turn began. The menu has other moments: before your last step, before earlier turns, and as it
  was when you opened it.
- "3 Changes" lists what is different, thing by thing. "Put Back" takes one of them back and keeps the rest. A thing
  that comes back brings its material and shape along.
- Putting back is a step like any other, so ⌘Z undoes it.

### This here

⇧⌘L, or the loop beside the message, and draw around something. Your next message is about that: the agent hears what is
inside, how much of each, and where in the scene the middle is. Esc, or the loop again, takes it away.

## Films

"Make Film" under Export, or the film button beside the player, makes one of the scene as it is right now. So do ⌘R, ⌥⌘R for a quick one, and ⇧⌘R for a
picture of what you see at twice its size. The file goes beside the scene.

⌃⌘R, or Make Sprite Sheet under Export, makes a sheet for games of what you touch, or else of everything but the
floor. One that has clips gets them all, in eight directions. It goes into a folder of its own, with the file that says
where each frame is. `kiln sprites` has more to choose from, and the agent can do all of that.

- It shows what the scene's camera sees, wherever you look from. View > Use This View as Camera (⇧⌘0) puts that camera where
  you are. If it moves over time, its keys are in Details.
- A small card shows the last frame, how far it is, and how long it still takes. You can go on working, and change the
  scene: the film stays as it was when you asked for it.
- While you move something the film waits, so the window stays as quick as without it.
- When you close the window, Kiln asks whether to keep working or to stop. Open it again, and the card is there.
- One that was stopped goes on where it was, also after a crash or a restart.
- File > Make On has the computers that can do it, this Mac together with them, and Add Computer…, which takes an SSH
  address. A right click on the film button shows the same. A film that is made elsewhere doesn't slow this Mac down, and
  its file comes back beside the scene.

[Kiln in the background](background.md) has how that works.

## Details

⌘I, or the button beside the agent's. What is in the scene stands at the left, with the camera, the sky and the picture
below the things. At the right is everything that can be set about the one you choose, its material and its parts
included. The agent has the same place at the right, so opening one closes the other.

- **It is the scene format.** The rows are made from the format's own description, so whatever the format gets is here
  too, and nothing can be set by command that can't be set here.
- **What the scene doesn't say is fainter**, and shows what counts instead.
- **⌘F finds any setting**, by its name here, in the file or in other programs: "emission" and "glow" are one thing.
- **Drag a number's name** to slide it, or type "30 cm", "12 in" or "45°". Each change is one step to undo.
- **"…" beside a name** copies the command that does the same, or takes the setting out again.
- **"Change Over Time", under the same "…"**, gives any setting two keys on the [film strip](#movement). What changes over
  time can only be typed at the moment of a key that is picked, and then it is that key. All keys are under "Movement".

It can't add or remove layers and parts yet. That belongs to taking models apart.

## The sun

⌥⌘L, or the sun button. The sun's way over the scene stands in the picture as an arc, with the sun on it. Drag it along
the arc for another time of day, or off it for another direction. The light in the scene follows your hand.

- It says the time and what that light is called. The time is what the clock would show if noon were where the arc is
  highest. A scene has no place on earth, so it is a way to talk about light, not a promise.
- Four lights to start from: high sun, late afternoon, golden hour and last light.
- Two sliders: clear to hazy, and hard shadows to soft ones.
- It moves the sun of the sky, or a `sun` among the lights if there is no sky. Without either, "Add a Sky" makes one. If
  the light comes from a photo, it can take the photo's place.
- If the sun moves over time, all of its way goes along.

## Movement

Click something that moves, and its way is in the picture: a dot for every moment, so they are close where it is slow, and
a larger one for each key.

- **Drag a large dot**, and only that place changes. It stays in the plane the way lies in, so a thrown thing stays on its
  throw. With a dot picked, dragging, turning or sizing the thing is about that moment alone.
- **Tap between two dots** for a new key there. It changes nothing by itself: the curve is cut in two.
- **"Animate" on the card** makes a still thing go somewhere, in two keys. "Stop Moving" is there instead for one that moves, and leaves it where it is.

The film strip at the bottom has small frames of the real picture, and the keys of what you hold.

- Click or drag on the frames to see another moment. Drag a key to have it earlier or later, or type its time.
- Pick a key, and the curve that leads to it lies over the frames, with two handles to pull. Beside it are nine ready-made
  ones, by name: smooth, even, heavy, snappy, hangs in the air, falls, slows down, overshoots, jumps. The field has the
  four numbers, the same that `cubic-bezier` takes in CSS.
- The pop-up says what else changes: its turn, its size, its paint. The sun, the camera and the lights have keys as well.
- ⌫ takes a picked key out. The last but one takes the movement with it.

The frames are painted after the picture, and wait until that is finished in scenes where they would take long.

It doesn't show faint copies along the way, and a camera move can't be made by looking around yet: its keys are set in
Details.

## Sound

**"Sound" under Add** has what Kiln makes by itself, what falling things sound like, and files. One can also drop a recording or
music on the picture; a copy goes next to the scene. It begins at the moment that shows, and a picture that stands still gets five
seconds.

What there is to hear lies in a lane below the frames, as loud as it is, and plays along with the picture.

- **Click it** where it is loud, and the loudest sound there is in hand, in yellow, with a dot where it starts. Another click there
  takes the next one. Where nothing is heard, a click is about the moment, as on the frames.
- **Drag it** to have it earlier or later.
- Below the lane are its name, its volume and the rest of it in Details: how it fades, which side it comes from, and which object it
  sits on. ⌫ takes it out.
- The speaker beside the lane is for you alone. Films keep their sound.

What falling things sound like follows from how they fall, so there is nothing to drag. Sound that changes how loud it is over time has keys
on the strip like anything else, and no slider.

## Films cut from scenes

"New Film" (⌥⌘N, or beside "New scene") begins with the scene that is open. A film only says which scene, from which moment and for
how long, so there is nothing to export first, and a scene that changes later changes in the film too.

Above the frames is a row with a name for each shot, as wide as it is long:

- **Click a shot** to go to it. Its length, Split, Open Scene, Details and the rest are below the strip then. ⌫ takes it out, and ⌘D makes
  another one.
- **Drag it** elsewhere, and a line shows where it goes. Its frames and its sound go along.
- **Drag an edge** to make it shorter or longer. The picture shows where it is cut while you do. All that comes after moves up, so
  there are never gaps. It ends where its scene does, unless nothing moves there.
- **⌘B** makes two shots of one, at the moment that shows.
- **Pull the dot** in the corner of its frames, and it fades in over the shot before it for as long as the line is. ⌘T gives it a
  second, and takes it away again. The first shot fades in from black, and the last one has a button to fade out.
- **Double-click it** to open its scene at that moment. A button at the top left leads back to the film.

At the left are your scenes instead of shapes, and one goes in after the shot in hand. Scenes can be dropped on the picture as well. "Black" is
a pause or an ending. Look around in a shot and choose "Use This View as Camera", and only that shot is seen from there. Sound that is
added belongs to the film and goes on across the cuts. What the scenes bring themselves shows in the lane, but is changed in them.

"Title" (⌥⌘T) puts words over the film at the moment that shows, and what you type takes their place. Titles have a row above the
shots. Drag one there to move it in time, or its edges for how long it stays. In the picture, drag it where it belongs. Size and place are
below the strip, and font, colour and how the letters arrive are in Details.

In a film with a voice, words can stand for times. What hands move then stays with its word: a title at "@engine" that is dragged half a
second later is at "@engine+0.5". Captions show in the picture, but aren't in the row of titles, as they come from the voice.

While a film plays in the window, the shot that goes away stands still during a fade. In the finished film it goes on moving.

Things are touched in their scene, not in the film. Slower or faster shots aren't there yet.

## Text and drawings

⌘7, or "Text" at the left. Words appear, and what you type takes their place as you type it. The card has the font, the colour,
and how they come in: typed, fading, rising, popping up and so on. Then the film strip has their two keys. ⌥Return starts
a new line.

- Where light falls on things the letters are thick and of clay, and take any material. In a drawn look they are flat.
- An .svg, .png or .jpg dropped on the picture stands where you let go. A .ttf or .otf becomes the font of the words you touched.
- **"New Drawing" (⇧⌘N)** is a flat scene seen from the front. There things move across and up, and turn like the hand of a
  clock. Two fingers slide the paper, and with shift you go around it as anywhere else.
- A copy shares its words with the first, until you change them on one of the two.

## The pencil

"Draw" at the left, or P. It stays in hand until Esc, and everything it draws goes into one drawing. In a flat scene
that lies on the paper. Among other things it stands upright and faces you.

- Drag, and the line comes out smooth. If its ends meet, it closes and is filled.
- Rest at the end, still holding, and a rough circle, box or line becomes a clean one.
- Click to set corners one by one. The first corner again closes the shape, and Return leaves it open.
- The card has the colour, how thick the line is, and whether closed shapes are filled.

Click a drawing that you have in hand once more, and one shape of it is in hand instead: move, turn and size it, change
its colour and line, copy it, or put it in front of the others. Drag its points and the ends of their handles. Click on the
line for another point, twice on a point to make it round or sharp, and ⌫ takes a picked one out. "Points" makes a circle or
a box into something that has them.

## Posing

Click a figure that you have in hand once more, or "Pose" on its card, and its joints are dots. That goes for `.glb` files, for
figures that Kiln built, and for drawings with bones.

- Large dots are hands, feet and hips. Pull on a hand and the arm follows. Pull on the hips and the feet stay where they are.
- Small ones turn one part: an elbow, a knee, the head. The card turns it by numbers, and has "As It Was".
- Only as many dots show as there is room for. Go nearer for the fingers.
- What the agent is told: which shape or joint you have in hand, so "bend this one more" works.

## Changing shape and pose over time

"Animate" on the card, then go to another moment and change something there. Shapes flow into each other, also when one
has more points. All of a pose is one key on the strip, and moves and eases as one.

Parts of models do the same: a door opens, a chimney grows.

Bones can't be put into a drawing by hand yet, and the frames before and after don't show through the paper.

## Taking models apart

Click a model that you have in hand once more, and one of its parts is in hand instead. A line shows its shape, also where
others hide it, so a hole shows as what was cut away. For figures, the card has "Parts" next to "Pose".

- Drag a part to move it, and its knobs to turn it and make it larger. Copy it, delete it, or give it a material of its own.
- **Dots on its sides** pull one side, and the other stays. Shift pulls both. If the top of a mug goes up, its inside goes
  along, so it stays open.
- Spun and pushed-out shapes and tubes have the points of their outline, as drawings do. "Points" gives them to boxes, balls
  and cylinders too.
- The card says whether a part adds or cuts, how softly it melts into the rest, and how round its edges are.
- **"Together to Apart"** spreads the parts out to get at them. It changes nothing in the file.
- **"Take Out"** makes a part a thing of its own, where it is. "Join To", on the card of a thing, makes it a part of another one.
- Whatever you put in from the left while a model is open becomes a part of it.
- **The pencil draws on its flat sides.** Pull what you drew out, or push it in and it becomes a hole. A line becomes a tube.
- A change to one of several things with the same model is for that one, unless "Changes" on the card says all of them.
- Plain boxes and balls open in the same way, and become models with the first change.

A model out of a `.glb` is only a surface, so its shape stays. "Pieces" on its card has what the file is made of: click one to
delete it, or to take it out. It then still moves with the same clip.

A part has one roundness for all of its edges. There are no brushes to sculpt with.

## Checking the light

"Check Light" on the card of a thing says where its light comes from, and why it is as dark or bright as it is: which lights
bring how much, what is in their way, and whether it faces them. It stays there until something changes, or until one
presses it again. Things in a drawn look have no light, so they don't have this.

## Falling

"Physics" on the card of a thing says whether it stays, falls, bounces, slides or lets everything through. If it falls,
"Hangs From" holds it by its top: at the place where it is, or on a rope from another thing. All else about it is in
Details: weight, how it is thrown, when it is let go, and what kind each joint is.

- Play, and it falls. Move the ramp while the marble is halfway down, and the marble is where it would be by then.
- What fell can't be dragged from where it lies, since that comes out of where it started. So taking hold of it goes back to
  the moment it is let go.
- Large piles are worked out between two pictures, 8 ms at a time. So the window never waits, and the film strip fills up as it goes.

## Variations

A button on the card, or ⌥⌘6. Six versions of the thing you touched, as real pictures of the scene from where you look:
other materials, sizes and shapes. Choose with a click, the arrows or 1 to 6. Then use it (Return, or click twice), or ask
for five more that are a small step away from it. Esc leaves everything as it was, and a version you use is one step to undo.

- Kiln makes them by itself, without an agent. The same thing gives the same six, until you ask for others.
- A thing keeps its size and shape if something stands on it, and so do floors. Lamps get another light instead,
  and words other letters and colours.
- What looks small from here is shown from nearer.
- All six are there in one or two seconds, roughly, and then get finer while you look.

## Style

"Style" at the top, or ⌥⌘K. The whole picture in six looks: real, cel, flat, comic, ink and pixel. "Six Others" has twelve
more, from a storybook to a blueprint, and "More Like This One" changes one thing at a time: thicker lines, dotted shadows,
eight colours. A look with settings of your own stays among the six as you made it.

- All it changes is `look` in the scene. "Look" in Details has each part of it by itself.
- The live picture is drawn too, also while you go around and play. Pixels stay sharp, and each is as large as in the film.
- What is see-through shows squares behind it.

## The view

"View" at the top, or ⌘1 to ⌘4. It is about this window only, and nothing in the scene changes.

- **Rendered** (⌘1): real light, always. This is how Kiln starts.
- **Rendered When Still** (⌘2): plain while anything moves, real light as soon as it rests.
- **Plain** (⌘3): colours and shapes without light or shadows, with a metre grid on floors. It is there at once and then the
  graphics card has nothing to do. This is what `kiln render --solid` makes.
- **As a Fast Film** (⌘4, only on a Mac): what `kiln render --fast` makes, so a picture is done as soon as it shows. `kiln app film.json --fast` starts
  with it. When a file of a film changes, only the shots that it is about are read again, and the same moment shows as it is now, for a two-minute film
  after about half a second.

⌥-click on anything copies where that spot is, and a note says what it is on and where on that, from its own place. `kiln inspect film.json X Y --time 12` tells
the same without a window.

Drawn looks have no real light to wait for, so ⌘2 leaves them as they are. Kiln remembers the choice.

## Hands

| | Trackpad | Mouse | Keys |
| --- | --- | --- | --- |
| Fly | | | W, A, S and D, E for up and Q for down, with shift for faster |
| Look around while you fly | two fingers | drag | arrows |
| In a flat scene | | | W, A, S and D go across it, E and Q nearer and further |
| Go around the touched thing, or the scene | two fingers | drag | arrows |
| Nearer | pinch, or ⌘ and two fingers | wheel | + and - |
| Sideways | shift and two fingers | shift or right button, and drag | shift and arrows |
| In a flat scene: go around | shift and two fingers | shift, and drag | shift and arrows |
| Look at a thing | tap twice with two fingers | double-click | F for what you touch |
| Touch a thing | click | click | |
| Move what you touch | drag it | drag it | |
| Up and down | shift, and drag it | shift, and drag it | |
| Turn it, or make it larger | drag its knobs | drag its knobs | |
| Let go of it | click on nothing | click on nothing | Esc |
| Set anything about it | | Details, at the top | ⌘I, and ⌘F to find a setting |
| Six versions of it | | Variations, on its card | ⌥⌘6 |
| Copy it, or delete it | | the buttons on its card | ⌘D and ⌫ |
| Move one place of its way | drag a dot | drag a dot | |
| Add a key, or take it out | click on its way | click on its way | ⌫ for a picked one |
| Draw | | Draw, at the left | P, and Esc to put it down |
| One shape of a drawing, a part of a model, or a figure's joints | click it again | click it again | |
| The sun | | Sun, at the top, then drag it | ⌥⌘L |
| Six looks | | Style, at the top | ⌥⌘K |
| Rendered, rendered when still, plain, as a fast film | | View, at the top | ⌘1 to ⌘4 |
| Copy where a spot is, as `[x, y, z]` | ⌥ and click | ⌥ and click | |
| Before and after | drag the line | drag the line | ⌥⌘B |
| Circle something for the agent | | the loop beside the message | ⇧⌘L |
| Put in a box, ball, cylinder, cone, ring, light, text | drag it from the left | drag it from the left | ⌃⌘1 to ⌃⌘7 |
| Undo, redo | | the button | ⌘Z and ⇧⌘Z; while you write, they are about the words |
| Copy the picture, paste a model or a picture into the scene | | | ⌘C, ⌘V |
| Back to the scene's camera | | double-click on nothing, or Reset View | ⌘0, or Esc |
| Make this view the scene's camera | | View menu | ⇧⌘0 |
| Save a picture | | Export | ⇧⌘S |
| Play | | the button | Space |
| All of this in short | | the round "?", at the bottom right | ⌘? |

On Linux ⌘ is Ctrl and ⌥ is Alt. A few are [different](#on-linux).

Flying needs no mode: hold a key and you move, let go and you stop. W goes where you look, but stays level, as E and Q are
there for up and down. How fast that is depends on how far the scene's camera is from what it looks at, and it is faster far away from there. While a key
is down, and for half a second after, two fingers turn your head where you are; otherwise they go around things. The keys
count by where they are, so they lie together on every keyboard.

A card with these comes with the scenes you open until you closed it once (Esc). Its keys light up as you press them, and it
makes way for the card of a thing you touch. The "?" at the bottom right has it again. With a mouse it says what a mouse does.

You go around the thing you touched, wherever the pointer is. If you touched none, you go around the middle of the scene,
and close up, where that isn't in sight as a whole, around what is in the middle of the picture. Nearer and sideways hold on
to what is under the pointer. The picture stops when your fingers leave the trackpad, and doesn't glide on.

Only what you touched moves when you drag it, so nobody moves a wall by accident while looking around. A thing stands on
whatever is below it: over a table it goes on the table, and at the table's side it stays in front of it. What floats
keeps its height. A thing that moves over time takes its whole path along, unless one
of its keys is picked. What another thing holds can't be dragged, and
the window says so.

## On Linux

All of the above, in GNOME's own controls. It needs GTK 4.14 and libadwaita 1.5 or newer, which Ubuntu has since 24.04,
Fedora since 40 and Debian since 13.

    ./linux/app.sh                                   # on a Mac, with Docker: makes a package for each kind of computer
    tar xzf kiln-x86_64.tar.gz && kiln-x86_64/install.sh           # there: for you alone, no root needed
    ~/.local/bin/kiln app                            # or Kiln, among the apps
    kiln-x86_64/install.sh remove                    # your scenes stay

- Keys that differ: Alt+1 to Alt+7 put things in, Ctrl+Alt+S is the sun, F2 renames, F11 is the full screen, and F1 has the controls.
- The whole row at the top moves the window, and a double click on it fills the screen.
- Sharing is "Save Picture" and "Copy Picture", as GNOME has nothing to share with.
- The program looks for GTK only when it opens a window. So it is the same program that makes films on computers without a screen.
- On a small graphics chip pictures get as small as 320 pixels across while things move, so that they keep moving.
- Not tried by hands on a real trackpad yet, nor on KDE.

## How it is built

- `native/window.m` is AppKit: the window, its glass and its menus. It shows pictures and says what hands did, and
  decides nothing. `native/gnome/` is the same for Linux, in GTK. `src/window.blood` does, and `src/eye.blood` is the arithmetic of looking around.
- AppKit has the main thread to itself. Pictures are made on another one, and the two only leave each other notes, so
  the window doesn't wait for the picture. Movements that pile up are added together, so the picture is never behind.
- A picture reaches the window as plain pixels, which takes about a millisecond. So the window and the graphics card's
  side know nothing of each other, and any system can have its own window.
- While things move, a picture is made in two parts, both of a size chosen so that they take 15 ms. The light is traced for
  few pixels, one sample each, and goes on with the light of up to 16 pictures before, wherever those showed the same place
  (`recall` in the kernel). Shapes and colours are found for more pixels, without any noise, and more often along edges
  (`sharpen`). So edges stay sharp and the light doesn't flicker, but reflections and the shadows of lamps are a little softer.
  - The sun isn't in that light. Every pixel of the larger picture works out what the sun does to it and sends one ray
    there, and 4 more where not all pixels around it agree (`glimpse`, `shade`). Those get evened out as far as the sun's
    width blurs a shadow (`evened`), so shadows are sharp or soft as in the finished picture, and never trail behind.
  - Only few pixels lie on an edge, of a thing or of a shadow. They go into lists, and the graphics card starts just as many
    rays as those need (`corners`). That pays for most of the sun's rays: they
    cost about 2 ms in a picture of 1.3 million pixels.
  - Things that move take their light along: every pixel looks up where its spot of an arm or a sail was a picture ago.
    Older light goes as soon as the last few pictures disagree with it by more than noise explains, or shadows would trail.
  - Every ray also says which way its light came from. That lights a surface's own relief, so bumps look as in the
    finished picture, and hardly show where light comes from all sides.
  - Nothing is out of focus until hands rest, but patterns get as coarse as the lens would make them.
  When something other than the camera changes, light goes back 3 pictures at most, or shadows would drag behind.
  No lens blurs these pictures; that comes when they rest.
- Once hands rest, one more of those comes in a finer size, about 0.1 seconds later. Then it starts again in full size, and
  shows 4, 8, 16 and more samples until it has as many as the scene asks for. It works in bites of 8 ms, so the next
  movement doesn't have to wait.
- macOS stops work on the graphics card when something else needs it. Then the window tries again.
- The file is the only truth. The window looks four times a second whether it or a file it uses changed. So any agent
  that edits it works with the window, with nothing to connect. After a mistake the last good picture stays, and a card
  says what is wrong, but only if it is still wrong a moment later: someone may be in the middle of writing.
- Touching is in `src/hands.blood`. What it changes is a short list of places in the file and what goes there
  (`src/touch.blood`), and only those characters of the file change (`src/edit.blood`). So the
  order and the spacing stay, and what an agent wrote a moment ago stays too: every change is made to the file as it is by
  then. Undo is the opposite list.
- While you drag, nothing is written. The file changes once, when you let go.
- To drag, the scene is looked at once without the thing. That says for every pixel what is behind it, so the thing can
  follow the pointer over anything without asking the graphics card again.
- A material that others wear too gets a copy before its colour changes, so one red chair doesn't turn all of them red.
- The rows of Details come from the scene format's schema (`src/details.blood`), and the window only knows which
  control each kind of value gets (`native/details.m`). It hears of changes at most twelve times a second, so sliding
  a number stays as quick as before.
- The six versions are lists of changes too (`src/six.blood`), each made and checked like any other scene. They are painted
  in the same bites of 8 ms, so choosing one doesn't have to wait for the others (`src/panels.blood`, `native/six.m`).
- What becomes of keys and curves is plain changes to the text as well (`src/moves.blood`, `src/sun.blood`), and so is what
  hands do to them (`src/strip.blood`, `src/dial.blood`). `native/strip.m` and `native/sun.m` only draw.
- Sound is mixed again after each change, once the hands rest, by the same code as for a film (`src/ears.blood`). The window plays it from the
  moment the picture is at, within a few thousandths of a second.
- A film in the window is the scene of the shot that shows (`src/cutting.blood`), with the film's length and time. While an edge is
  dragged the film is read anew for each picture; what the scenes are made of is there already.
- What a hand draws becomes as few curves as follow it closely (`src/stroke.blood`). `src/pencil.blood` is the pencil,
  `src/inside.blood` one shape in hand, `src/knots.blood` its points, and `src/posing.blood` joints and what follows them.
- `src/apart.blood` is the parts of a model in hand, and `src/pieces.blood` those of a `.glb`. `src/solids.blood` has what
  becomes of the text. The line around a part is worked out from its own shape, not from the picture, so nothing hides it.
- While a part moves, its model is built again for every picture, only as finely as there is time for: from 14 to 90 steps
  along it. It gets its full detail once the hand rests.
- A new sun means a new sky, a picture of 1024x1024 that is worked out. While you drag, only every eighth place of it is,
  and the ones between are blended. The whole one follows as soon as you rest.
- The app is the same window with `src/home.blood` around it, which knows the folder of scenes. The agent is a program that
  the [background Kiln](background.md) runs. `src/mate.blood` says with what, and reads what it writes. It works through
  `kiln mcp` (`src/serve.blood`), which checks the scene before it writes the file, in a process of its own: if Kiln breaks
  on a change, the agent hears so and goes on. The window then sees the file change, as it does with any other agent.
- `src/questions.blood` has the questions, `src/mine.blood` what is set by you, `src/compare.blood` before and after, and
  `src/circle.blood` what is inside a loop. `native/question.m` and `native/compare.m` only draw.
- What is yours is a list of places in the file. After every change by an agent, the values there are compared with those
  before, so it doesn't matter by which way it got there.
- Before and now are two scenes that take turns on the graphics card. So each gets half of the 15 ms while things move, and
  the finished pictures come one after the other.
- Films and agents belong to the background Kiln, and the window only shows what that says (`src/tasks.blood`,
  `native/jobs.m`). So nothing is lost with the window, and it holds nothing that anyone would miss.
- `kiln window scene.json -o window.png` saves what the window looks like once the picture is finished, and closes it, so
  agents can see it too. This one does need a screen.

- `native/window.h` is all that a system's window has to do, and `native/deeds.h` what it can say. `native/gnome/` calls GTK through
  `stubs.c`, which finds it when the first window opens. `native/gnome/names.sh` lists what is called.

## Is it fast enough

Turning the camera in a window of 1200x750 points, on an M1 Pro with 16 graphics cores:

| Scene | Pictures a second | Size of each | Longest wait |
| --- | --- | --- | --- |
| Wall of bricks | 77 | 1848x1160 | 24 ms |
| Bottles | 76 | 1200x752 | 20 ms |
| Lighthouse | 67 | 1104x688 | 26 ms |
| Windmill | 64 | 1200x752 | 17 ms |
| Night desk | 58 | 1008x632 | 20 ms |
| Chess | 56 | 776x488 | 20 ms |

These have other programs at work beside them. The numbers below are from before the light went on from picture to picture.

Dragging a thing makes 50 to 52 pictures a second in the character, a mug and a gear, and a dark room with a lamp, with 24 to
34 ms as the longest wait. That includes the line around it.

Dragging the sun, which works out a new sky each time, makes 39 pictures a second in the windmill and 45 with the bottles.

With before and after side by side, turning the windmill makes 30 pictures a second, and 54 without. The longest wait is 41 ms.

The window itself was never more than 20 ms late meanwhile. After letting go, the first picture in full size is there in
less than 0.7 seconds, and every next one is finer.

It takes 110 to 200 MB once the picture is finished, 130 to 270 while turning, and 450 to 670 while a picture of
2400x1350 gets finer. With Intel's denoiser that is 1.3 GB, until the picture is finished or things move. `kiln render` is as fast and as small as it was before there was a window.

On Linux, on a laptop whose processor does the graphics (Intel UHD), the chess board makes 16 pictures a second while it turns, 24
in the plain view, both 320 pixels across, and needs half a second for one in full size.

MetalFX, which makes films calmer, was tried for these pictures as well. It takes up to a second to get ready, and again each
time the size changes. `recall` and the smoothing after it take 0.5 to 4 ms, on any size and on Linux too.
