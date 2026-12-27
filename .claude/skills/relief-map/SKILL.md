---
name: relief-map
description: Make a 3D-printed relief map of a country, a region or a city from a wish - write its spec, build it with the generator, send the colour sheet, keep it as a project, slice with the real colours and print only on "prindi". ALWAYS use when the operator asks for a relief map, a map gift, a city map with streets or buildings, or a country or region in relief, and when a map spec or map.py fails.
---

# Make a relief map

A map is a spec (khe-workshop ADR-004): one JSON file, built by
`parts/relief-map/map.py` in khe-workshop into colour parts, checked, and pictured
in palettes. The printer, its CFS colours and the go rule are in khe-meta
`house/k2-printer.md`; every map someone gets is a project in khe-workshop-data
`projects/<id>/` (its `AGENTS.md` has the fields). Talk to the operator in Estonian.
This skill file is public: no names, places or other detail of who a map is for here;
the spec in the client's project may name them.

## The tiers

| Tier | `area` | Terrain | Layers it can have | Prep from cache |
|---|---|---|---|---|
| Country | `{"kind": "country", "adm0_a3": "AUT"}` (Natural Earth code) | Copernicus GLO-90 | admin-1 borders, lakes, rivers | seconds |
| Region | `{"kind": "admin1", "adm0_a3": "AUT", "name": "Tirol"}` | GLO-90 | lakes, rivers | seconds |
| City | `{"kind": "city", "centre": [lat, lon], "size_km": [3, 3]}` | GLO-30; Maa- ja Ruumiamet's 5 m inside Estonia | streets, water, rivers, buildings (OSM; LoD2 inside Estonia) | under 2 min |

A first build downloads its sources into `build/<cache>/`: about 150 MB of terrain for
Austria, a Geofabrik extract for a city (Estonia 125 MB, Austria 818 MB). Ask before the
first build of a new area, with what it downloads and the sizes. A 248 mm map prints in
5 to 11 hours.

## Steps

1. **The wish.** Ask only what the spec needs: the area, how big (`size_mm`, the
   longer side; 248 is the most the K2's bed takes with its margin), the marks (up to
   four: a `heart` or `dot` at `[lat, lon]`, an optional `label` of 24 characters,
   upper case in the examples, and a `label_side`), for a city whether it has
   buildings, and the colours. Colours come from what the CFS holds (`k2_snapshot.py`,
   outside the sandbox): up to four slots, `"1"` to `"4"`. Without that, write the
   intended colours: the spec's `colours` are its default, and the sheet's palettes
   and the slice's `--colours` set the real ones.
2. **The spec**, in the shape of the examples (`parts/relief-map/examples/*.json`):
   `spec_version: 1`, `id` (`<place>-relief` for a country or region, kebab-case),
   `title`, `notes` (the design in a sentence), `area`, `size_mm`, `layers`, `marks`,
   `parts` and `colours`. `area.adm0_a3` is Natural Earth's `ADM0_A3`, the ISO code for most
   countries (`AUT`, `POL`) but not all (France `FRA`, Norway `NOR` have no ISO code
   there); a build stops when Natural Earth has no such country.
   - **Layers** are what the map draws. A country has admin-1 `borders` on by
     default (`"none"` turns them off; a country of many small regions trips the
     `thin` probe with them), water and rivers off; a city has streets, water, rivers
     and buildings on.
   - **Parts** are the colour pieces, `{"name", "layers", "slot"}`, one part holding
     one or more layers. Every layer the map has sits in exactly one part: always
     `base` (the frame), `land` and `marks`, plus each layer that is on. The usual
     split: `land` alone in the lightest colour, the frame and the marks in one
     colour (the countries put marks and borders in an `inlay` part of the frame's
     slot, the cities put streets and marks in `base`), water and rivers in blue,
     buildings in their own.
   - Leave `pins` out: they only rebuild a past map.

   `python3 parts/relief-map/map.py validate <spec>` checks the schema and that the
   parts hold every layer that is on, with the standard library alone, and prints
   `ok   <path>`.
3. **Build** under the pinned line in `prep.py`'s docstring (`uv run ... python -I
   parts/relief-map/map.py build <spec> --out <dir>`), from khe-workshop's root. A
   client's spec lives in its project, `--out` into it; the work goes to
   `build/maps/<id>/`. Look at `preview.png` there before going on.
4. **The sheet**: `map.py sheet build/maps/<id>... --palettes <file> --out <jpg>`, a
   palettes file of `[{"name", "colours": {slot: "#rrggbb"}}]`, two to four palettes
   the CFS can hold. Look at it (marks whole, streets continuous, buildings on the
   ground), then send it by SendUserFile; the operator picks.
5. **The project**: `project.json` with `kind` `gift`, the README's decisions, the
   spec as `map.json`, its card when a print exists. The KHE cube and `KHE.ee` go on the back, as a
   part of their own, before the slice (`print-toy` step 5; the latest map project's README has how).
6. **Slice** the parts in `build/maps/<id>/stl/` with khe-meta
   `house/k2-printer/k2_slice.py <parts...> --out <dir> --parts --layout <one
   position at 0, 0> --no-brim --filaments 4 --filament-ids <each part's slot>
   --colours <the four loaded colours>`, the pinned OrcaSlicer first in PATH. Send the
   preview with its time, grams, tool changes and flush. Small water in a country
   costs most of the flush: offer it off or in the frame's colour. The slice goes to the
   project's `slices/`, into the print store (khe-workshop-data `scripts/prints.py
   put`) and waits in its `waiting`.
7. **Upload and print**: `k2.py upload` puts a checked file on the printer and starts
   nothing; `k2.py print` only on "prindi" for that file (khe-meta
   `house/k2-printer.md`), asked for as its "Enough filament before "prindi"" says.

## When the build fails

| Failure | In words | What to change |
|---|---|---|
| `probe overlap` | two colour parts fill the same space | a library bug: report it, do not print |
| `probe tiling` | the parts do not fill the map exactly, or one reaches outside it | the same |
| `probe bed_margin` | the map does not fit the bed | a smaller `size_mm` |
| `probe label_fits` | a mark or its label reaches the coast or a border, or lies off the land | another `label_side`, a shorter label or another place |
| `probe thin` | a drawn line (border, river, street) is narrower than two nozzle lines | a larger `border_mm` or `size_mm` |
| `probe marks` | the marks leave no inlay at all | a library bug: report it |
| `label_glyphs` | the font has no letter of a label or the back text | other letters |
| `pieces` | the base would print in several pieces | `land: "largest"`, or a rectangle `frame` |
| `roofs` | a building's roof sits under the ground beside it | a library bug: report it |
| an export over 10 MB or its time limit | the room's model is too fine | a larger `grid.cell_mm` |
| a cached file differs from `prep.json` | the download changed since the map was built | `--refresh` only for a new map |
