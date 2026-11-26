# Developing KnoxAtlas

## How it fits together

| Files | Job |
|---|---|
| `Items`, `World`, `Loot`, `Roads` | What the running game defines: items, every building and room, loot tables, streets |
| `Search`, `Route`, `Trip`, `Memory`, `Places`, `Restock`, `Sightings` | What the mod does with it. Plain Lua, tested outside the game |
| `Watch`, `Vehicles`, `Game`, `Store`, `Options`, `Install` | The only code that touches live objects, files, events and native screens |
| `Log`, `Snap`, `ActionLog` | The log |
| `ui/Actions`, `ui/Menus` | Every action and the condition under which it applies; menus built from them |
| `ui/SearchBox`, `ui/Dock`, `ui/Navigate`, `ui/MapLayer`, `ui/Hud`, `ui/Rows` | What is drawn (`ui/Navigate` makes the rows of the Navigate view and the maneuver lines; it draws nothing) |

**Adding an action.** Put one entry in `ui/Actions.lua` with `id`, `label`, `when(ctx)` and `run(ctx)`. `when` returns true, or false and a short reason; the reason goes in the log. Return false from `run` when nothing changed. Use `children` for a submenu and `job(ctx)` (a step function and a table, see below) if the list takes work; `children(ctx, table)` is then asked when it is done. There is no other place to register it.

**Getting data.** Ask the running game before inventing anything. These hold for 42.22.2 and were read from the engine and measured in it:

| Need | Where | Cost |
|---|---|---|
| Items | `getScriptManager():getAllItems()`; weight is `Item:getActualWeight()` | 50 ms for 5,092 |
| Every building and room, loaded or not | `getWorld():getMetaGrid():getBuildings()` | 0.3 s for 86,446 rooms |
| Loot | `SuburbsDistributions`, `ProceduralDistributions.list`, `VehicleDistributions`; the roll is `ItemPickerJava.doRollItemInternal` | 0.7 s for 117,000 entries |
| Streets | `UIWorldMap` > `getStreetsAPI()` > `getEditorAPI():setStreetData(file)`. `WorldMapStreets` itself is not exposed to Lua | 0.3 s with the junction graph |
| Restock rule | `zombie.LootRespawn`, tabled in `Restock.MECHANICS` (the facts, where each was read, checked against the running build by `Restock.verify`, and against the jar by `tools/check.py --game`) | |
| Crafting and building recipes | `getScriptManager():getAllCraftRecipes()` and `getAllBuildableRecipes()` (the lists the crafting and build windows use). Per recipe `getTranslationName()`, `getCategory()`, `getModID()`, `getInputs()`, `getOutputs()`; per input `getResourceType()` (compare with `ResourceType.Item`), `getPossibleInputItems()`, `isAcceptsAnyItem()`; per output `getPossibleResultItems()`. `getPossibleResultItems()` warns in the game's log for an output that is not an item, so only item outputs are asked. Found with javap and the game's `ISWidgetTooltipInput.lua` | not measured |
| Item tags (aliases) | `Item:getTags():toArray()`, read with `ipairs` as the game's Lua reads `InventoryItem:getTags()` (which returns the script's own set). Tags are registered in camel case (`base:BallPeenHammer`) | |
| Regions | `getWorld():getMetaGrid():getZonesAt(x, y, 0)`; zones of type `Region` have the region's name (`WestPoint`), shown by the map as `MapLabel_<name>`. The map files' `regions.lua` is registered by `media/lua/server/metazones/metazoneHandler.lua` on `OnLoadMapZones`; whether a multiplayer client has those zones was not checked, and where it has none a region is not known | |
| Discovered areas | `WorldMapVisited.getInstance():isKnown(x, y)` | |
| Zombies the player can see | `IsoPlayer:getSpottedList()`: a `Stack` (exposed, with `Vector`, in `LuaManager$Exposer`) that `IsoPlayer.updateLOS` refills every frame with the objects whose `isVisibleToPlayer` is true, the player included; `instanceof(o, "IsoZombie")`, `isDead()`, `isFakeDead()`, `getX/Y/Z()`. Read from the bytecode with `javap -c`; vanilla Lua never calls it, so not yet run in the game | a few dozen entries at most |
| Basements | A basement is a `BuildingDef` of its own (`Basements.createBasementBuildingDefs` adds it to the meta grid), its first room below ground (`BuildingDef.isBasement()`), placed under another building; nothing in either def says which, so `World.linker` asks `getMetaGrid():getBuildingAt(x, y, 0)` (the building with a room on the ground floor there; the two-argument form takes the first building whose bounding box holds the tile, a basement included) at the middle and corners of each | a few calls a basement |
| What turns into what | A food's `getReplaceOnRotten()`; `Food.updateRotting` swaps the item for module + "." + that, on the server or in single player only. Taken to be a transformation only when the target is really there beside the item that went | per type in a container |
| World generation | `getWorld():getMap()`; in single player `WorldGenParams.INSTANCE` (`getSeedString()`, `getMinXCell()`...). A multiplayer client never loads it. Counts of buildings or rooms are not an identity: players add buildings | |
| Mods as loaded | `getActivatedMods()` in load order; `getModInfoByID(id)` gives `getVersionDir()`, `getModVersion()`, `getWorkshopID()` | |
| Game build | `getCore():getVersion()` is "42.22.2 3d39148846" (number, revision, then anything the integrity report adds); `getVersionNumber()` is only "42.22" | |

All of it is built a millisecond or so per frame after loading, faster while someone waits at the search field. Nothing is cached on disk.

**Work is done in steps.** Anything that can take more than a couple of milliseconds is a job: a step function called until it returns true (`Work`). `Work.now(key, step, done)` is for what the player asked for, and a new one replaces an unfinished one with the same key; `Work.add` is for the rest. Aim for steps under 2 ms. Still done in one go, because they are short or the game is busy anyway: places and routes you save yourself, importing and exporting them, and everything when the game saves or closes. `Work.now` runs its first few milliseconds straight away, so quick answers never show "Working...". Every job has a plain version that runs to the end (`Search.run`, `Roads.route`, `Memory.load`) for tests.

**Lua tables are heavy.** In Kahlua a small table is several hundred bytes, so anything kept in the tens of thousands is kept as text and taken apart when asked for; see `Loot`.

**Engine traps.**

- Translations load only from `Translate/EN/UI.json`; `UI_EN.txt` is ignored.
- Kahlua has no `next`, `%` keeps the sign of the left side, source must be ASCII, and a Java error inside a coroutine corrupts `pcall`. `tools/check.py` rejects the ones it can see.
- Lua can call exposed instance methods and read static fields, not instance fields: `zone:haveCons()`, not `zone.haveConstruction`.
- `IsoRoom:getContainer()` is empty for loaded rooms; walk the squares.
- On a server the clock and account name are wrong when `OnGameStart` fires, and the clock is sent every ten seconds. Loading waits twelve.
- On a client `getHoursSinceLastSeen()` and `isHasBeenLooted()` are not kept up to date.
- Kahlua can leave a stale value in a parameter the caller left out: `f(a, b, { x = not t[i] or nil, y = z == nil or nil })` gave `f`'s sixth parameter `true` instead of nil (probed in 42.22.2; reference Lua gives nil). Pass every argument, `nil` included, where the last one is built from such expressions.
- Each call from Lua into a Java method costs microseconds, and `ISUIElement:drawLine` and `drawRect` add two Lua calls before theirs (`ISUITextureGetter.checkGetTexture`). Drawing hundreds of pieces a frame, call `javaObject:DrawLine` and `DrawTextureScaledColor` directly as those wrappers do, and draw fewer pieces: in the lab, 2,800 route dashes a frame cost 15 ms, of which the arithmetic was the smaller part.
- A `local function` is not seen by code above the line that defines it: such a name read there is a global, nil at run time, and fails only when that line runs (it hit three times in one change). `tools/check.py` lists every global the shipped code reads and fails on one that is neither Lua's nor the game's.
- `ModData` is written only by a full save. See `Store.worldKey` for what that means after a crash.

## The log

`Zomboid/Logs/<date>_KnoxAtlas.txt`, one JSON object per line. Options > Mods sets how much.

| `ev` | Meaning |
|---|---|
| `intent`, `step`, `outcome` | One interaction, sharing a `tr` id: what was asked and the full state then, what the mod decided and why, what changed |
| `menu` | What was pointed at, what was offered, and what was hidden with the reason |
| `action` | Timed actions, from queued to done, stopped, cancelled, rejected or merged into another, with what each acts on and the player |
| `transfer` | Items moving: both containers before and after, and whether they arrived |
| `seen`, `visit`, `building`, `vehicle` | Container contents and changes, loot-window visits, buildings, vehicles |
| `trip`, `search`, `map`, `store`, `work`, `perf` | Guidance once a second, queries, the map opening and closing, files, background jobs, time spent per hook |
| `fault` | A hook failed: the message, the state, the interaction it was in. A hook that fails eight times in a row rests for a minute |

```sh
tools/logview.py --problems
tools/logview.py --trace i12
tools/logview.py --ev menu transfer
```

## A disposable game

`tools/lab.py` runs the game in a private X display with its own cache folder and talks Lua to it. It never touches your Zomboid folder or desktop.

```sh
tools/lab.py --root /tmp/lab start                 # a new world; click once to enter
tools/lab.py --root /tmp/lab start --server        # joins a private dedicated server
tools/lab.py --root /tmp/lab lua 'return require("KnoxAtlas/Route").summary()'
tools/lab.py --root /tmp/lab x click 800 500 3     # right-click
tools/lab.py --root /tmp/lab shot out.png
tools/lab.py --root /tmp/lab stop
```

`lab/packs/` holds three test snapshot packs (good, a second provider sharing a key, one cut short); pass them with `--mod lab/packs/KAPackAlpha` and so on. `lab/explore.lua` runs a seeded random journey in the running game and checks after each action that order rules hold, the way back is last and no hook faulted; on a failure it prints the seed, the step and the actions, which replay it:

```sh
(echo "EXPLORE_SEED=7 EXPLORE_STEPS=400"; cat lab/explore.lua) | tools/lab.py --root /tmp/lab lua - --timeout 200
```

## Decisions

**Turn costs (NAV-23) are not built.** The search is Dijkstra over junctions. A turn-aware one needs the incoming stretch and direction in the state, which doubles the states (two a stretch), and it makes a leg depend on how the leg before it ended, so reuse would have to carry that heading in each leg's signature and recalculate downstream legs when it changes. It is sound (non-negative costs keep the straight-line bound admissible, and it could be checked against a brute-force oracle like the part intervals are), but there is nothing to price a turn with: the game gives no traffic rules or turn delays, the `+6` a stretch of the fast objective and the three seconds a turn of the estimate are already stand-ins, and a penalty for angles or U-turns would be a number invented to fit. Only a ban on U-turns at junctions has a basis in the geometry (reversing onto the stretch just driven). Between two required points a shortest route never reverses onto the stretch it just left (it would come back to the junction it left); reversals happen only where a chosen road or a stop forces one, and then at a junction, never in the middle of a stretch (the tests on parts of a stretch pin that down). Revisit when the game's own turn behaviour can be read or measured in a real drive.

**Parts of a stretch are for must-use only.** A stretch has no junction inside it, so any route driving part of it enters or leaves it at its ends or at a stop on it; preferring or avoiding a part could not be told from preferring or avoiding the whole stretch except for a stop in the middle of it. A part is kept as two points on the map and found on the road again (within 8 tiles, at least 3 tiles apart), not as an edge number, so it survives a restart.

**What is previewed.** `Route.preview` says whether a change leaves every leg depending on the same things and the stops in the same order (`unchanged`). `Actions.edit` applies such a change at once and shows any other first. Moving a stop (menu or drag) is the one order change not shown first, since dragging is a direct edit with undo in the PRD.

## What is still to be built

[prd-plan.md](prd-plan.md) lists what of the PRD is not built yet and the order it is being built in.
