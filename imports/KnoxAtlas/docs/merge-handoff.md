# Merge handoff: KnoxAtlas

Notes for the agent merging KnoxAtlas into the Second Nature monorepo (github.com/DevGuyRash/SecondNature) with LootBox and ZedWatch. The owner's words on why: "I'm tired of maintaining all these separate mods that have overlapping logic." The combined mod keeps the name Second Nature, with each of today's mods as a module that can be switched off. At first each mod still builds and releases to its own Workshop item.

This file describes the repository as of 2.7.0 (main at `8f70ad7`, plus this document). It moves, renames and refactors nothing. Where it says "not checked", nobody has checked it.

## Identity

| What | Value | Where it is set |
|---|---|---|
| Mod ID | `KnoxAtlas` | `Contents/mods/KnoxAtlas/42/mod.info` (`id=`, `name=`) |
| Workshop ID | `3839405735` | `workshop.txt` (`id=`); `visibility=private` there today |
| Version | 2.7.0 | `mod.info` `modversion=` and `KnoxAtlas.version` in `42/media/lua/client/KnoxAtlas.lua`; the two must match |
| Game | `versionMin=42.22` is only the minimum. The target is 42.22.2 Stable (`docs/approved-scope.md`). The 2.7.0 in-game checks ran on 42.22, and `docs/capabilities.json` is a 42.22.2 capability record made with KnoxAtlas 2.2.0 | `mod.info` |
| Repository | github.com/DevGuyRash/KnoxAtlas, default branch `main` | |

**How changes land.** Each change goes on its own branch, as a PR to `main`. CI runs `.github/workflows/verify.yml` (installs `lua5.1`, then `python3 tools/check.py`, `python3 tools/build.py` and `python3 tools/package.py dist/workshop --quiet`; the timeout is 60 minutes, and a run takes about 40). The PR is squash-merged once CI passes. Commit and PR titles are short and plain, e.g. `2.7.0 (#122)` and `feat(atlas)!: ...`.

**How a release is made.** It goes through the same PR process, as a PR titled with the version:

1. Bump `modversion` in `mod.info` and `KnoxAtlas.version` in `client/KnoxAtlas.lua`. Add a `## x.y.z` entry at the top of `CHANGELOG.md` saying what changed, what was exercised in the game and what was not.
2. Record new evidence in `tools/trace.py` and regenerate `docs/traceability.md` with `python3 tools/trace.py`.
3. Verify: `python3 tools/check.py` (add `--game ~/.local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid` to also check the engine facts against the jar).
4. Package from the merged commit, never from the working tree: `python3 tools/package.py OUT --ref <commit>` (`OUT` must be absent or empty) writes the Workshop folder `OUT/KnoxAtlas` (only `workshop.txt`, `preview.png` and `Contents/mods/KnoxAtlas/{42,common}`), plus `OUT/MANIFEST.txt` with the commit and each file's hash, and checks it. It requires the folder ID, `mod.info`, the Lua version and the top CHANGELOG entry to agree. `python3 tools/build.py --ref <commit> [--output dist/KnoxAtlas.zip]` writes the same files as a reproducible zip.
5. Install locally by copying `OUT/KnoxAtlas/Contents/mods/KnoxAtlas` to `~/Zomboid/mods/KnoxAtlas`. 2.7.0 was installed this way from `8f70ad7`.
6. Publish: no publish step is scripted or recorded in this repository, and there are no git tags. The Workshop item exists (`3839405735`). The sibling mods upload with the shared tool in `~/repos/SteamWorkshopPublisher` (`python3 folder.py <workshop folder> --publish` updates an existing item through the signed-in desktop Steam client). KnoxAtlas has no settings in that tool, and no upload of KnoxAtlas through it is recorded. `docs/traceability.md` REL-08 says "No publication without the owner; nothing published." An earlier attempt with the game's own uploader failed with `k_EResultNoConnection`, so the item's remote ownership, metadata and content are unverified. That attempt is recorded in `docs/prd-completion-work.md` at commit `98c4c07`, a file that has since been deleted.

**What the tools assume about paths and history (matters for the move).** `tools/check.py`, `package.py`, `build.py` and `downgrade.py` find the mod at `Contents/mods/KnoxAtlas` relative to the repository root, and resolve `require "KnoxAtlas/..."` at `42/media/lua/client`. `tools/downgrade.py` walks git history for changes to the exact paths of `Store.lua` and `mod.info`, to find the older formats and releases it plays (CI checks out full history, `fetch-depth: 0`). A squash import, a shallow clone or a move to new paths leaves it without those trees. The verifier also enforces module boundaries and allowed cycles (`docs/developing.md`, "Module boundaries"), and the shipped code's only allowed global of its own is `KnoxAtlas`. A namespace or shared-module move needs matching changes to the verifier.

## Where the Lua lives

All shipped Lua is under `Contents/mods/KnoxAtlas/42/media/lua/`, with `42/mod.info` beside `media/`. `Contents/mods/KnoxAtlas/common/` holds only a README and `.keep` files (under `media/AnimSets` and `media/actiongroups`). The UI requires vanilla `ISUI/ISPanel`, `ISPanelJoypad`, `ISButton` and `ISTextEntryBox`.

| Path (relative to `media/lua/`) | What |
|---|---|
| `client/KnoxAtlas.lua` | Entry point. Returns at once on a dedicated server (`isServer() and not isClient()`), and on a second load. Defines the global, registers Mod Options and runs `KnoxAtlas/Install` |
| `client/KnoxAtlas/*.lua` | 46 modules, loaded with `require "KnoxAtlas/<Name>"`: Access, ActionLog, Defs, Dusk, Fuel, Game, Gas, Hypotheses, Index, Install, Items, Journal, Json, Log, Loot, Memory, Models, Names, Options, Order, Others, Packs, Picked, Places, Query, Recipes, Regex, Restock, Revisit, Roads, Rounds, Route, Search, Sightings, Snap, Store, StreetsXml, Travel, Trip, Util, Vehicles, Watch, Watched, Why, Work, World |
| `client/KnoxAtlas/ui/*.lua` | 14 UI modules, `require "KnoxAtlas/ui/<Name>"`: Actions, Ask, Chips, Dock, FilterMenu, Hud, MapLayer, Menus, Navigate, Rows, SearchBox, Select, Targets, Theme |
| `shared/Translate/EN/UI.json` | All 1,213 strings, every key prefixed `UI_KnoxAtlas_` |

There is no `server/` Lua, and no shared Lua except the translations. `docs/developing.md` ("How it fits together") says which modules touch the game and which are plain Lua tested outside it.

**Globals.** The shipped code defines exactly one global, `KnoxAtlas = { version = "2.7.0", loaded = true }` (plus `KnoxAtlas.activeMods`). Every module is a local table returned through `require`. `tools/check.py` fails on any global read that is neither Lua's nor the game's.

**Path collisions to check when merging.** In the game, every mod's `media/lua` is merged, so the same path in two mods means one file silently replaces the other. KnoxAtlas claims `client/KnoxAtlas.lua` and `client/KnoxAtlas/`, and nothing else in `client/`. It also ships `shared/Translate/EN/UI.json`, a path every Build 42 mod with English text uses. Whether the engine reads each mod's `UI.json` separately or lets one replace another was not checked here. In one combined mod they would in any case become one file, and the `UI_KnoxAtlas_` prefix keeps the keys apart. Lab-only mods (not shipped) are `lab/AtlasLab` (`client/AtlasLab.lua`, `server/AtlasLabServer.lua`), `lab/mods/KALootOverride` and the test packs `lab/packs/KAPack*`.

**Data other mods give it.** KnoxAtlas reads `media/knoxatlas/pack.txt` from every active mod as a snapshot pack (data, never code; `docs/packs.md`). A mod in the monorepo that ships that path becomes a pack provider. Discovery opens one `pack.txt` per active mod and skips the mod ID `KnoxAtlas` itself (`Game.lua`, the pack load), and `pack-<id>.txt` is named by the pack's provider ID. Packs folded into one mod folder, or into a mod whose ID is skipped, change what is discovered, even with their provider IDs kept.

## Everything saved

Old saves and settings must carry over, so each of these names must stay as it is. All game files are written with `getFileWriter` and `getFileReader`, which are relative to `Zomboid/Lua/`.

| What | Where | Notes |
|---|---|---|
| A world's files | `Zomboid/Lua/KnoxAtlas/<world>/<name>.txt` | The base folder is `sp-<save folder>-<id>` in single player and `mp-<the game's own server folder name>` on a server, with characters other than letters, digits, `-` and `_` turned into `_`. After a server reset or Start over, the active files move to `<base>-<generation>`. `world.txt` stays under `<base>`, and earlier histories stay on disk. `<name>` is one of `world`, `places`, `ids`, `routes`, `collections`, `searches`, `folders`, `trips`, `drafts`, `seen-<cell>`, `buildings`, `vehicles`, `cells`, `journal`, `revisit`, `mechanics`, `travel`, `roadtravel`, `roadfuel`, `sightings`, `access`, `watched`, `others`, `otherslost`, `unsaved`, `rounds`, `prefs`, `settings`, `sources`, `pack-<id>`, `manifest`. Each file has a second copy, `<name>.new.txt`. Unreadable lines are set aside in `<name>.damaged.txt`, then `<name>.damaged2.txt` up to `<name>.damaged50.txt` (there is no `.damaged1`). The world file `ids` (saved-place ids) is not the `ids/` folder below |
| The save's id copy | `Zomboid/Lua/KnoxAtlas/ids/sp-<save folder>.txt`, one file, no second copy | Single player only |
| Settings profiles | `Zomboid/Lua/KnoxAtlas/shared/profiles.txt`, with `profiles.new.txt` and `profiles.damaged*.txt` beside it | Shared by all worlds |
| Exports and imports | `Zomboid/Lua/KnoxAtlas/export-<time>.txt` (fails if the name is taken), `profiles-<time>.txt` or `profiles-<time>-<n>.txt` (n from 2 to 20); reads `import.txt` and `import-profiles.txt`, each of which must end with the `#end` marker | |
| The log | `Zomboid/Logs/<date>_KnoxAtlas.txt` (through `writeLog`), one JSON object per line. Warnings and errors also go to the game's console and `console.txt` through `print`, after `Log.redact` | `tools/logview.py` reads it |
| World ModData | `ModData.getOrCreate("KnoxAtlas")`, field `world` (the single-player save id) | Written by the game only on a full save; see `Store.worldKey` |
| Object ModData | Read only: a fuel pump's `fuelAmount` (vanilla's key), after `hasModData()` | Never writes object ModData |
| Mod Options | `PZAPI.ModOptions:create("KnoxAtlas", "KnoxAtlas")`. Option IDs: `search`, `world`, `inventory`, `key`, `unexplored`, `layerSaved`, `layerBuildings`, `layerSightings`, `minimap`, `hud`, `voice`, `arrive`, `sightings`, `riskMap`, `remember`, `log`, `labels`, `pins`, `size`, `contrast`, `typos`, `results`, `delay`, `reroute`, `sightingLife`, `journal`, `containers`, `vehicles`, `budget`. Buttons: `startOver`, `export`, `import`, `saveProfile`, `exportProfiles`, `importProfiles`, `resetAll` | Saved by the game's Mod Options under the ID `KnoxAtlas`. Settings come in four layers: session, the world's `settings.txt`, Mod Options, then the default (`docs/developing.md`, Decisions). The exceptions: `key` uses only Mod Options or its default, and profiles leave it out; `log`, `size`, `contrast`, `delay` and `budget` skip the world layer; an option the server does not allow is its default before any layer is asked |
| Keybinds | Mod Option `key` (a key bind, unbound by default) opens the search anywhere, when the `search` option is on and the player is alive and awake. Ctrl+F in the world map opens the search when `search` is on (hard-coded in `Install.lua`). Dialogs: Return and numpad Enter, Escape, and 1 and 2 for two-choice questions. Lists: the arrow keys, Ctrl+Up/Down to reorder, Return, Apps and Shift+F10, Escape. Search results: Insert toggles the highlighted result | |
| Sandbox options | None of its own. It reads vanilla ones (loot, `RuralLooted`, `FuelStationGasInfinite`, map reveal and others) | |

**Format and downgrade rules.** `world.txt` records the format the files were written in (`Store.FORMAT` = 4 on servers, `Store.FORMAT_SP` = 3 in single player). A version that finds a newer format writes nothing to that world (`Store.readOnly`). Shared profiles and exports are still written, and in single player the id copy can be repaired before `world.txt` is read. `tools/downgrade.py` (part of `tools/check.py`) plays older releases over this version's files and checks that nothing is lost. A merged build that changes any file name, folder or format must keep that test passing. `docs/developing.md` ("Files from a newer version" and "What is saved when") gives the full rules, including the 2.3.x marker files.

**Privacy.** What each file holds is in `docs/developing.md` under "Privacy and export (SYS-09)". No account or character name, Steam ID, server address or chat is read. `Log.redact` cuts home and Steam paths, and `tools/check.py` refuses the getters.

## Hooks, overrides and server behaviour

**Events added.** OnGameStart, OnNewGame, OnSave, OnDisconnect, OnPlayerDeath, OnTick, OnTickEvenPaused, OnPostUIDraw, OnKeyPressed, OnEnterVehicle, OnExitVehicle, OnObjectAboutToBeRemoved, OnFillWorldObjectContextMenu and OnFillInventoryObjectContextMenu. All are added in `Install.lua`. `OnTick` is the fallback when `OnTickEvenPaused` is missing, and `OnPostUIDraw` is added only when the event exists. The map hooks are installed when the entry file loads. The inventory, furniture and timed-action hooks are installed on `OnGameStart`. `Install.run` runs once, behind a global guard, and has no teardown.

**Vanilla functions wrapped.** Most wrappers call the original first. Seven of the `ISWorldMap` input wrappers can consume the event and skip the original when KnoxAtlas handled it: `onMouseUp` (a click on a pin), `onKeyPress` and `onKeyRelease`, `isKeyConsumed`, and `onJoypadDown`; `onRightMouseUp` calls the original and then returns true when it opened its own menu. `ShowWorldMap` and `ISMiniMapInner.onRightMouseUp` call the original and drop its return value.

| Function | Where | Why |
|---|---|---|
| `ISWorldMap.ShowWorldMap`, `onConfirmForget`, `close`, `prerender`, `onRightMouseUp`, `onMouseUp`, `onMouseDown`, `onKeyPress`, `onKeyRelease`, `isKeyConsumed`, `onJoypadDown` | `Install.lua` | The search field, the map layer and map right-click menus |
| `ISMiniMapInner.prerender`, `onRightMouseUp` | `Install.lua` | Route on the minimap and its menu |
| `ISInventoryTransferAction.start`, `stop`, `perform`, `checkQueueList` | `Watch.lua` | Following items moved for the player |
| `ISInventoryPane.onConfirmDelete` | `Watch.lua` | "Remove all" (emptyTrash) |
| `ISMoveableSpriteProps.pickUpMoveableInternal`, `placeMoveableInternal` | `Watch.lua` | Furniture with containers picked up and put down |
| `ISTimedActionQueue.addToQueue`, `resetQueue`; `ISBaseTimedAction.begin`, `perform`, `stop`, `forceCancel` (the base class of every timed action, in all four mods) | `ActionLog.lua` | The action log |
| `ItemContainer.requestServerItemsForContainer`, through `__classmetatables[ItemContainer.class].__index` | `Watch.lua` | On a server, knowing when the game asked for a container's contents |

That is 27 functions. `docs/traceability.md` DEP-04 still says 18, which is out of date. Any other mod in the monorepo that wraps the same functions (the map, the transfer action, the timed actions) must chain, not replace, and must allow for the map wrappers that consume input.

**Shared game state it changes.** It sets `HideUnvisited` on the world map's and the minimap's `mapAPI`, and it sets their zoom while navigating (`Install.lua`). The street reader uses `getGameFilesInput`, a static stream the game shares with every mod; any mod's `endFileInput()` closes it. A switch that turns the module off in a combined mod needs to undo these hooks and map settings. Today nothing does.

**Server and multiplayer.** KnoxAtlas is client Lua only, and it sends no client commands. A server lists it in its mod list as usual, and the entry file does nothing on a dedicated server. On a client of a server: the world folder is `mp-<server folder>`; the store waits about 12 s for the server's clock and reads `ResetID` from the server options; container contents arrive from the server, so an explored container that still shows no items after the game asked for them is waited on for up to 6 s (then it may count as empty, while one still unexplored is a gap, not empty), and transfers are checked again on a client's timing (1 s, up to 5 s); the full atlas (map reveal) is allowed only when the sandbox's `Map.MapAllKnown` is true; restock reads the server's `SafehousePreventsLootRespawn` and safehouse bounds; the player's confirmed Remove all is still sent by vanilla as `emptyTrash`; furniture moves are not followed, because `complete` runs on the server; other players' sightings and revisit counts apply; `getHoursSinceLastSeen()` and `isHasBeenLooted()` are not kept up to date. The map menu's debug-only entries also show for an admin. `docs/developing.md` ("Getting data" and "Engine traps") covers each of these.

## Tools and test harness

| Tool | Run | Needs |
|---|---|---|
| Full verify | `python3 tools/check.py [--game <game dir>]` (about 40 minutes; most of it is `tests/spec/route_display_steps.lua`) | Python 3, `lua5.1` and `luac5.1`, git (for the downgrade trees); `--game` needs the game install and `javap` (a JDK) |
| Verify maintenance | `python3 tools/check.py --game DIR --write-mutators` regenerates `tools/world-mutators.txt`; `--list-allowed` prints the exceptions; `--game` also checks symbols and textures and passes the game's media folder to the Lua specs | as above |
| Lua tests | `lua5.1 tests/run.lua [game media folder] [one spec]`. `KA_TEST_ONLY=<text>` runs only tests whose names contain the text (it can match several) | `lua5.1` |
| Paired benchmark | `python3 tools/bench.py BEFORE AFTER` (two commits); `check.py` runs only its self-test | Python 3, git, `lua5.1` |
| Package and build | `python3 tools/package.py OUT --ref REF`, `python3 tools/build.py [--ref REF]`, each with `--selftest` | Python 3, git |
| Traceability | `python3 tools/trace.py` regenerates `docs/traceability.md` | Python 3 |
| Others run by check | `tools/downgrade.py`, `tools/bench.py`, `tools/fuzz_regex.py`, `tools/worldcalls.py` (allowed world calls; `tools/world-mutators.txt`) | as above |
| Log viewer | `python3 tools/logview.py --problems`, `--trace <id>`, `--ev <kinds>` (the file is not executable) | Python 3 |
| Old lab | `python3 tools/lab.py --root /tmp/lab start [--server]`, then `lua` (with `--server` for the dedicated server's Lua, through the test-only `AtlasLabServer.lua`), `x click`, `shot` and `stop`, plus the scripts in `lab/` (`explore_run.py`, `oracle_run.py`, `drive.py`, `crash_round.py`, `revisit_run.py`). The dedicated-server protocol is [lab/serverbatch.md](../lab/serverbatch.md) | The game at `PZ_GAME` (default `~/.local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid`), Xvfb, Mesa llvmpipe, `taskset`, `xdotool` (for `x`), ImageMagick's `import` (for `shot`); runs one game at a time and never touches `~/Zomboid` |
| In-game checks now | The shared `stagehand` CLI (`~/repos/stagehand`): `stagehand session --evidence DIR --mod <mod folder> --clients 1 --software-gl --wait-max N`, `stagehand send --evidence DIR client0 lua '<chunk>'` (also `tp`, `car`, `enter`, `render`, `frames`, `clock`), `stagehand stop --evidence DIR` | stagehand and the game; it queues heavy sessions machine-wide. These are machine-local examples: no stagehand revision is pinned, the repository has no stagehand runbook, and no dedicated-server scenario was run through it |

`docs/developing.md` ("Tests" and "A disposable game") describes the harness in full: per-spec Lua processes, the stand-ins in `tests/lib.lua`, and the lab's packs and regressions.

## Its own future plans

These stay where they live. They are linked, not copied, so nothing is trimmed.

- **The product specification:** [PRD.md](../PRD.md), the original Atlas.txt kept verbatim, with requirement IDs in section 21.
- **The owner's later decisions:** [docs/approved-scope.md](approved-scope.md). These govern where they differ from the PRD.
- **The build order of what is left:** [docs/prd-plan.md](prd-plan.md), stages B to E.
- **Status of every requirement:** [docs/traceability.md](traceability.md), generated by `tools/trace.py`. At 2.7.0: 71 met, 38 partly, 4 changed by the owner (DEP-01, SRC-06, SRC-07, SRC-08) and 1 blocked (SRC-02, real adapter breadth). Each "partly" row says what is missing.
- **Known gaps and what was not exercised:** [docs/developing.md](developing.md) (the "Known gap", "Not covered" and "not yet run in the game" notes in "Getting data" and the save sections) and each release's "Not ... in the game" lines in [CHANGELOG.md](../CHANGELOG.md).
- **Other docs:** [docs/native-map-checklist.md](native-map-checklist.md) (UX-01), [docs/packs.md](packs.md) ("What this does not do") and [docs/provenance.md](provenance.md) ("What this does not show").
- **Stagehand improvements found while testing KnoxAtlas:** DevGuyRash/stagehand issues [#24](https://github.com/DevGuyRash/stagehand/issues/24) to [#29](https://github.com/DevGuyRash/stagehand/issues/29).

**In-flight and follow-up work not recorded anywhere else.** These lived only in an agent's local notes. They are copied here so they survive:

- The finished frame of a long route costs about 2.45M Lua instructions at overview zoom, at 10,000 points. This predates 2.7.0; the waiting frame now costs about the same. These figures came from one-off agent measurements, with no fixture checked in for them. The checked-in comparison of waiting and ready frames in one view is in `tests/spec/route_display_steps.lua`.
- A collection's saved line is decoded in one step: about 120,000 instructions for 100 members and about 1.2M for 1,000. It needs a stepped JSON decoder. `docs/developing.md` ("Work is done in steps") already names this.
- The road builder's early phases handle one 4,000-point street in a single step (about 666k instructions).
- A pocket of undiscovered country narrower than the 40-tile sampling is drawn as road (in `docs/developing.md`, "Discovered areas").
- Two stand-in paths in `ui/MapLayer.lua`. While a leg is still being worked out, one of at most `LEG_ALONG` (64) points is dotted along its own segments. A longer one, however bent, is a straight dotted line between its ends (exact only when up to 64 sampled points lie within 0.8 px of it), or dotted panel edges where that line misses the panel. A ready piece of dotted geometry is drawn along its points only while the round's `ALONG_POINTS` budget (512 across the maps) lasts; past it, the line between its ends stands in.
- Turn rules were not driven in the game (the session could not seat the player) or tried on a dedicated server. Map stand-ins were not caught on screen.

No other branch, PR or stash holds unfinished work. This document lands through its own PR, and once that merges, `main` is the only branch.

**A plan that touches the merge.** `docs/approved-scope.md` records the owner's earlier choice, "Keep it standalone through Workshop", and that "Production code belongs exclusively in client Lua." The monorepo plan keeps each mod's own Workshop item at first, so this does not clash yet. Whether a combined Second Nature still keeps KnoxAtlas as client-only Lua (Second Nature ships one shared file) is the owner's call. It is listed for them, not decided here.

## Where it overlaps with the other mods

These are notes for the merge agent, as far as is known from KnoxAtlas's side and the other mods' READMEs. Nothing was compared line by line.

| Area | In KnoxAtlas | Likely overlap |
|---|---|---|
| Item finding and loot | `Items` (the item list), `Loot` (loot tables, diminished-loot rule), `Search`, `Query`, `Regex`, `Memory` (what each container held), `Watch` (contents and transfers) | LootBox (looting, categories, putting away) reads items, containers and transfers |
| Hauling and transfers | `Watch.installTransfers` wraps `ISInventoryTransferAction` and `onConfirmDelete` | LootBox and ZedWatch (moving items into bags) queue transfers; Second Nature runs timed actions. Wrappers must chain |
| Timed-action queue | `ActionLog` wraps `ISTimedActionQueue.addToQueue` and `resetQueue` | Second Nature, ZedWatch and LootBox all queue actions |
| Menus | `ui/Actions` (one entry per action with `when`/`run`) and `ui/Menus`, on world, inventory and map right-click | LootBox ("one entry, only when useful") and Second Nature use the same right-click events, with the same no-disabled-rows idea |
| Map and route data | `World` (buildings, rooms), `Roads` and `StreetsXml` (streets), `Route`, `Trip`, `ui/MapLayer`, `Access` (doors and windows), `Places` | ZedWatch plans escape routes over doors, windows and fences; Second Nature walks to doors and cars |
| Vehicles | `Vehicles`, `Fuel`, `Gas`, `Travel` | Second Nature's car actions |
| Combat and zombies | Only the zombies the player can see (`IsoPlayer:getSpottedList()`), for route risk | ZedWatch reads every zombie |
| Settings | `Options` (PZAPI Mod Options, four layers, profiles in `shared/profiles.txt`) | Each mod has its own Mod Options page; a core settings layer is a candidate |
| Logging | `Log` (JSON lines, `intent`/`step`/`outcome` sharing a trace id, redaction), `Snap`, `tools/logview.py` | ZedWatch's `decisions.log`; Second Nature's logs |
| Scheduling | `Work` (step jobs under a per-frame budget, `Work.now`, `Work.tick`, `Work.endFrame` on OnPostUIDraw) | Any per-tick work in the others |
| Persistence | `Store` (two copies, read back, `.damaged` set aside, format guard), `Json`, `Rounds` | Each mod's own files under `Zomboid/Lua/<Mod>/` |
| Engine knowledge | `docs/developing.md` "Getting data" and "Engine traps" (Kahlua's `%`, no `next`, stale parameters, translations only from `UI.json`) | Applies to all four |
