---
name: print-toy
description: Turn a child's wish into a printed toy on the K2 - find two or three proven models, send their pictures, remix the one picked into the CFS colours, slice with the real colours, send the preview, print on "prindi" and keep a record; design our own only for what does not exist, tried in Claude 3D Builds first. Use when the operator asks for a toy, a figure, a fidget, a flexi animal or anything to print for the children, and before designing any new printed part of our own (a holder, a box, a hinge, an add-on for the makett).
---

# Print a toy

Proven models first, our own design last. Three own sculpted figures failed
where a downloaded one printed on the first try, so the loop starts by searching.
The printer, its tools, the colours and the go rule are in khe-meta
`house/k2-printer.md`; every toy is a project in khe-workshop-data
`projects/<id>/` (its `AGENTS.md` has the fields). Talk to the operator in Estonian. This file is public: no names or other family
detail here.

1. **The wish.** Take the reference when there is one (a picture, a link, a
   bought toy). Without one ask only what the search needs: which animal or
   thing, about how big, which colours, whether it moves or fidgets, whether it
   goes in a container. Not every wish comes with a picture.
2. **Find**, on the laptop, in the operator's Chrome (agent-vm has no browser):
   Printables and MakerWorld first, others when those are thin. Pick two or three
   proven models: downloads, makes, rating, licence, size and print time. Prefer
   print-in-place, no supports, the designer's own multicolour profile and four
   colours at most. Send each one's picture by SendUserFile with those numbers;
   the operator or the children pick.
3. **Get it.** Printables downloads without a login, MakerWorld with the
   operator logged in. Ask before each download, with its name, source and size.
   The files go to the toy's project folder, under `source/`, with a name of
   a-z, 0-9, dot, `_` and `-`, and into the homelab's print store, not git
   (khe-workshop-data `AGENTS.md` "Files"), so agent-vm can slice them too. A
   downloaded model or a remix of it never goes into khe-workshop, an artifact
   or any public build; most licences allow a private remix and forbid sharing it.
4. **Remix.** `k2_import_3mf.py list`, then `extract` with the slot mapping
   (`k2-printer.md` "Colours and flush"). Every colour change costs a flush, so
   keep colour where it reads (a red nose) and drop it where it adds little.
   Scale only within the designer's stated range: a print-in-place joint's
   clearance shrinks with it.
5. **Print.** `k2_slice.py --parts --colours` with the slots' colours, then look
   at the first layer. Follow the print order in `k2-printer.md`: the slice's
   preview goes to the operator with the time and flush grams, again after any
   change, and nothing starts before their "prindi" for that file. A camera frame
   after the first layers. "Prindi" is consent, not a check, so before asking for it:
   - look inside: a picture of the model cut open, and the slicer's layers at the
     heights where walls, floors and holes start;
   - read the project's `## Decisions` and tick them off part by part on the plate:
     scale, colours, rooms, joints, what was dropped;
   - a joint has fitted on a real part, at its full length and in the direction it prints;
   - our own design or gift carries the KHE cube (khe-workshop `parts/khe-calendar/khe-cube.scad`) and beside
     it the name `KHE.ee`, both black, under it or, on a thing that opens, inside: find both in the slice's
     layers, the letters readable at the size they print;
   - its paper (rules, cards, a leaflet) carries both too, the cube in colour from khe-ui `src/mark.svg`, at the
     top of the first page. A game gets its rules as one A4 PDF in Estonian, made from source kept in the
     project (`projects/tuulik/source/rules/` is the example);
   - after a failed print, name what was changed; the same file is not sent again;
   - a slice from an earlier session: search the sessions for its project since it was cut and say what was decided last,
     since the queue may be older than that (2026-12-27: a strip turned down three days before was printed);
   - a print turned down or changed leaves `waiting`, with a dated line under `## Decisions`, at once, before the next question.
6. **Record** in the project: `project.json` (kind, state, `logo`, `files` matching the
   printer's file name, source, licence, the slice in `slices/`, put in the print
   store (`scripts/prints.py put`), and under `waiting` until it has printed, then
   deleted with `prints.py delete`) and its README (designer, slots and colours, time, grams, changes,
   result under `## Decisions`). Write each slice's plate data with `python3
   ../khe-workshop/scripts/plate_data.py <slice> projects/<id>`, again after a re-slice; slice
   with `--colours` for one colour too, or the room draws the plate grey. It is deleted
   with its slice. After the print session run
   `python3 scripts/sync_prints.py` there (khe-meta `house/k2-printer.md` for
   agent-vm), then set the state, and commit and push khe-workshop-data. On the
   laptop, render the tile's `card.jpg` (khe-workshop `scripts/card.mjs --projects`).

**Nothing fits.** Design only the missing part, and try it in Claude 3D Builds
first, in every new project, household parts included (operator, 2026-12-22;
how, and what to check: `k2-printer.md` "A design of our own"). Its result need
not be the one printed: OpenSCAD or a generator we have takes over where it does
better, and a part published in khe-workshop still needs OpenSCAD source (its
ADR-001). The project's README says under `## Decisions` what 3D Builds gave and
which design was kept, why. A re-slice or a new run of a generator is not a new design. Show concept pictures before
building anything. A mechanism of our own gets a small test piece first. A
container is sized to the toy at the scale it prints. Check the slicer's first
layer, not only our model. Our own parts go to khe-workshop as public source.
