---
name: blender-render
description: Render a picture or a film with Blender from code - pick the machine, look at stills before a long run, keep a long run resumable, and avoid the traps earlier renders hit. ALWAYS use before writing or running a Blender script in any repo (studio stills of a makett, the relief map sheet, the 3D house's stills, an opening or story film), and when a render is slow, black, missing parts or wrong in colour. Not for a printed part (print-toy) or a live 3D view on a page.
---

# Render with Blender

Blender 5.3 runs headless from a Python script. It is a hand tool: no
check, CI job or page needs it, and what ships is the finished picture or film. Each
repo has its own commands; this skill has what they share.

## Where it is used

| What | Commands |
|---|---|
| Studio stills and the drawing-to-makett film | khe-makett `AGENTS.md`, `scripts/stills.sh`, `scripts/film.sh` |
| Relief maps in their palettes | the `relief-map` skill |
| The 3D house's stills for the tablet | khe-home-assistant `docs/operational-notes.md`, "Tablet hero Cycles pictures" |
| khe.ee's boxes, rooms and films | khe-sites `film/README.md`; the look they share: `DESIGN.md` "The lit world" |
| A bedtime story as paper theatre | khe-bunny-tales `film/slowest-blink/README.md` |
| Drawings from a building model (Bonsai) | khe-kavand `AGENTS.md` |
| Lallipall's scenes, things, living animals and the ball himself | khe-study `art/README.md` |
| AI Seiklus' table | khe-ai-adventure `art/README.md` |
| The workshop's shelf and game pieces | khe-workshop `scripts/blender_parts.py` |

Start a new one from the nearest of these, not from an empty file.

**The lit toy world has one kit**, khe-sites `film/kit.py`: colours and materials, solids, cut-outs,
text, STLs, lamps, movement, the GPU and the render. khe-study, khe-ai-adventure and khe-workshop import it
from the khe-sites checkout beside them, and a new picture in that look does too. Write a helper
of your own only for what it lacks. It is not pinned, and a changed helper changes the others' pictures only
when they are drawn again: add a function or an argument with a default, and leave what is there as it is.
Paper theatre, the house's baked light and the makett's studio light are other looks with code of their own.

## Which machine

- **The laptop** does stills, previews and short films. Measured there: 7.5 s a frame at
  1920x1080 and 64 samples (paper scenes), about 25 s at 1480x924 and 64 samples
  (the house), half a minute at 1344x1008 and 128 samples (a makett).
- **The desktop** (Windows, RTX 4080) is for a film that would take the laptop many hours.
  Measured there on 2026-12-22, with OptiX: 0.9 to 2.3 s a frame at 1920x1080 and 64 samples,
  3.5 hours for the paper film's 7626 frames. A Claude
  session on the desktop runs the render itself. A session elsewhere cannot reach it: the
  operator opens one there, or gets a zip with one `.cmd`, like khe-bunny-tales' `ALUSTA.cmd`.
- Not agent-vm.

## Run it

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup \
      --python-exit-code 1 --python scene.py -- <arguments>

On the desktop the program is `"/c/Program Files/Blender Foundation/Blender 5.3/blender.exe"`.

- **Outside the Bash sandbox**, or Cycles does not reach the GPU.
- `--factory-startup` forgets the GPU setting, so the script picks the device itself: try
  `OPTIX`, `CUDA` and `METAL`, and print which one it got.
- `--factory-startup` also empties the shared extensions folder's Python packages. A
  project that needs an extension has its own `BLENDER_USER_EXTENSIONS` (khe-kavand).
- `--python-exit-code 1`, or a failed script exits as a success.

## Before a long run

1. **Stills first**: one per scene, small, on one sheet, looked at by you.
2. **A clip of about 20 seconds** to the operator for the style, before the rest is drawn.
3. **Time frames from all over the film**, not the first one, and multiply. Another render or
   a voice model at the same time about halves the speed; say the time after measuring it.
4. **A small preview of the whole**, every second frame, before full size.

## A long run

- One file per frame, and a frame that exists is skipped, so a stopped run goes on. After a
  scene changes, its old frames are deleted or go to a new folder, or they stay in the film.
  Render to a temporary name and rename it, or a half-written frame counts as done. Seed the
  random numbers where each scene is built, or stars and dust jump where a run was resumed.
- Run it in the background, two Blenders at most, and watch the memory: on 2026-12-22
  parallel work locked the laptop up. Stop only your own process, by its number.
- **Look at the frames in a row afterwards.** With `use_persistent_data` a long run lost the
  back walls of some boxes, while the same frames drawn alone were right. Turn it off, or draw
  the bad frames again from a fresh start.
- Two cut-outs that overlap in one plane flicker black: give each its own depth. Search the frames
  for black patches, and compare each with the one before it for jumps.
- A puppet moved on every other frame trembles when the camera follows it on every frame: in a
  shot where the camera walks along, move both on every frame.
- Look at a frame out of the finished video, not only at the pictures it was made from: Blender's
  sequencer does not scale a picture to the video's size, it cuts the edges off.
- **Many objects cost more than many pixels.** With 3700 objects a frame took 8 s whatever its
  size, the GPU at 22%. `children` looks through every object on each call, so look the parts up
  once a scene; and join what stands still (khe-bunny-tales `film/home-alone/film.py`,
  `known_kin` and `joined`): 2.8 s.
- The first frame with motion blur waits while the GPU code compiles; that is not a hang.

## Colour

`AgX` for a scene that should look like a photo. `Standard` when a colour has to come out as
its hex, as a filament swatch does: AgX lightens the middle tones.

## Windows

- Make every path absolute in the script (`os.path.abspath`), or the frames may land elsewhere.
- A `.cmd` has CRLF line ends and plain ASCII. Blender's own Python runs the picture
  steps; `pip` may need `ensurepip` first.
- Say that it is untried until it has run there.

A trap that cost time and holds for the next render goes here; one project's own goes in its README.
