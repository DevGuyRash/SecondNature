# Provenance (REL-06)

PRD REL-06: KnoxAtlas owns its feature implementations; other mods are not copied, bundled, wrapped or required; anything permitted that is not its own keeps its permission and licence records. This file says, for each kind of file that ships and for the repository's history, who made it and from what, what was checked and how, and what that does not show. Checked on 2026-11-29 at commit 027eba1 (69 commits; 207 across all refs of the clone).

## What ships

`tools/package.py` ships only `workshop.txt`, `preview.png` and what is under `Contents/mods/KnoxAtlas/42` and `Contents/mods/KnoxAtlas/common`; the build checks that nothing else is in the Workshop folder.

| Kind | Files | Made by | From what |
|---|---|---|---|
| Client Lua | `Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas.lua`, `KnoxAtlas/*.lua` (39) and `KnoxAtlas/ui/*.lua` (14) | The repository's author, who is the only committer, working with AI coding assistants (`AGENTS.md` is written for "a person or an agent"; commits carry no attribution lines, so which lines an assistant drafted is not recorded) | Written for this repository. What the game defines is read from the running game at run time, not copied; the engine's rules (the loot roll, the restock rule) are re-stated from reading its bytecode with `javap` and tabled with where each was read (`Restock.MECHANICS`). Wrappers of 18 vanilla functions call the original and carry none of its text (allowed one by one in `tools/worldcalls.py`) |
| Translations | `42/media/lua/shared/Translate/EN/UI.json` (875 strings) | The author | Written for this mod |
| Mod description | `42/mod.info` (no `require=`: no other mod is required), `common/README.txt`, `.keep` files, `workshop.txt` | The author | Written for this mod |
| Preview image | `preview.png`, 512 by 512 | The author | A render of `art/preview.svg` with `rsvg-convert -w 512 -h 512`, pixel for pixel (zero pixels differ under ImageMagick `compare -metric AE`). The SVG is shapes and two lines of text set in DejaVu Sans; it has no embedded or linked image, and no font file is shipped, only the letters drawn. No game art |
| Game assets | none | | Map symbols and textures are named by path (`map_*`, `media/ui/...`) so the game draws its own; `tools/check.py --game` checks each name exists in the installed game. No texture, sound, model or script of the game or another mod is in the repository |

Not shipped: `art/` (the preview's source), `lab/` (the lab's REPL mod `AtlasLab`, its explorer and three test snapshot packs, `KAPackAlpha`, `KAPackBeta` and `KAPackBroken`), `tools/`, `tests/`, `docs/`, `PRD.md`, the README and the changelog. `tools/check.py` fails if shipped Lua mentions the lab (REL-03). The three test packs are fixtures written for KnoxAtlas, with invented places on the Muldraugh map; the manifest of each says so (`access: "test fixture written for KnoxAtlas, not real data"`).

The repository holds no `LICENSE` file: no software licence is chosen for KnoxAtlas, and nothing in it is offered under another party's licence.

## What was checked, and how

**Lua against other code.** Every line of 50 or more characters (whitespace normalised, comments left out) that was ever added to anything under `Contents/` on `main` (22,536 distinct lines, 4,890 of them in the current tree) was looked up in every Lua file of the installed game (`media/lua`, 1,395 files), of the Workshop mods installed on the author's machine (4,412 files, 96 items) and of the author's local `Zomboid/mods` folder without KnoxAtlas (164 files of three other mods). 25 lines matched, and each was read: all are one-line idioms that anyone writing Lua writes the same way: `local floor, min, max = math.floor, math.min, math.max`, finite-number tests, `table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)`, `getCore():getScreenWidth(), getCore():getScreenHeight()`, calls into the engine with its own names (`IsoObjectPicker.Instance:PickVehicle(...)`), and a colour table. This is a comparison against what is installed on one machine, line by line: a mod that is not installed was not compared, and a copy that was reworded would not match.

**Translations against other text.** Every string of 25 or more characters in `UI.json` was compared with every string of that length in the 4,066 translation files of the installed game and the installed Workshop mods (132,701 strings). None is identical.

**Images.** `preview.png` against a fresh render of `art/preview.svg`: identical. The repository holds one raster image, and it is that one.

**History.** The 207 commits of the clone (all refs) were searched for what was removed and for words such as copied, adapted, ported, forked, borrowed, licence, credit, attribution, vendor and third (`git log --all --diff-filter=D --name-only`, `git log --all --grep`), and the history of `Contents/` and `preview.png` on `main` was read for files that are not code. One thing was found, below.

## The earlier versions held other people's data

Between 2026-11-09 and 2026-11-25 (commits `c0ba4b3` to `3ff119d^`, version 0.1) the tree bundled, under `Contents/mods/KnoxAtlas/42/media/knoxatlas/`, data taken from three outside sources, each with a notice, a licence text and a provenance file naming the requests it was made from (URL, size, SHA-256):

| File | Source | Terms the notice gave |
|---|---|---|
| `toolkit.json` | Knox Toolkit tables (traits, occupations, skills, meta) at knoxtoolkit.com | Free to reuse with credit and a link, per the site's `sources` page (`licenses/KnoxToolkit.txt`) |
| `pzwiki.json` | Selected gameplay paragraphs of PZwiki, as plain text | CC BY-NC-SA 3.0, non-commercial (`licenses/CC-BY-NC-SA-3.0.txt`) |
| `pkszth.json` | The published coordinates of a 2024 treasure-hunt event (the `pkszTH` repository of the pkszZomboid publisher, a fixed revision), converted to JSON | CC BY-NC-SA 4.0 by the publisher's README; the notice says no mod code, quest, asset or event is included |

Alongside these were `native-roads-v1.json`, the `vanilla-sources-*.json` files and notices, which were derived from the game itself (the 0.1 changelog says 40 MB of bundled files).

The rewrite of 2026-11-25 (`3ff119d`, version 2.0.0, "Nothing of 0.1 remains in the mod") deleted all of it, and none of it is in the tree or in any shipped file now. The Workshop item recorded in `workshop.txt` was `visibility=private` in every commit that has the file (checked in the history of `workshop.txt`), so the repository does not show those files published. What was uploaded to the Workshop is not in the repository and was not checked. The terms above are the ones in the old notices, which stay in the history (`git show 3ff119d^:Contents/mods/KnoxAtlas/42/media/knoxatlas/NOTICE.txt`); they are what to follow if any of it is ever restored. The two non-commercial licences also rule out putting any of it in a mod that is sold.

The feature that loads others' data now (`Packs`, snapshot packs) ships none. It reads packs other mods ship, requires each pack's manifest to carry a licence and an attribution, keeps a copy only where the pack allows it, and shows the licence in the provider's menu (`docs/packs.md`).

## What this does not show

Provenance of the author's own words cannot be shown from the repository, only the absence of matches against what could be compared. The Lua comparison covers one machine's installed mods. The history search is by words and by file names; a copy under a new name with its credit removed would not be found by either. Nobody has asked the Workshop what was uploaded. Whether any text of the PRD, which is the author's requirements and cites sources in its section 22, is itself quoted from them is not part of this record: it does not ship.
