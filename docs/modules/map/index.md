# Map

Map adds a search field and a panel to the game's world map, and the knowledge behind them.

- **Search**: items, recipes, vehicle models, rooms, buildings, streets, saved places and routes, with a filter builder and an explanation of each result. One typed query is the same thing as the "+ Filter" builder; what is known (seen, likely from the loot tables, listed by a pack, saved, on the map, defined) is kept apart in every result.
- **Memory** (the core's `World/Memory`, which Map saves and searches as `seen` records only; the building index is the core's `World/Buildings`, and `Kinds` here names a building): what the survivor saw in each container, what changed since, reminders, a watch list, restock estimates learned from revisits. It records only what the survivor really looked at (the loot window, their own transfers).
- **Routes and trips**: multi-stop routes on the street graph, road choices, turn rules, fuel and daylight checks, a trip strip on foot and in vehicles, vehicle memory, learned pace and fuel use.
- **Snapshot packs**: other mods can ship lists of places as data in `media/secondnature/pack.txt`.

Nothing leaves the machine and no account or character name is read.

## Following a route

Start a trip to highlight only the road ahead on the world map and minimap. Moving back restores that part of the line; pausing shows the plan. The active line begins at your position on the road, while later stops stay muted. On foot, follow the dots. In a vehicle, follow the solid line. Unexplored stretches and off-road gaps keep their broken directions; a faint line is still being worked out. These are directions, not a claim that a straight path is clear.

The active leg and the underline beneath the trip arrow change color together. The underline also grows, so the warning is visible without relying on color. The change starts 40 tiles before a turn on foot and 140 in a vehicle, reaching full color at the optional chime distance (20 / 70). A street name change without a bend does not trigger it. In **Route → Route colors (this session)** enter separate road and turn colors as six hex digits or return both to the theme.

**Route → Zoom for turns and speed** lets each map open up on long stretches and zoom in near turns. Drag the world map to browse, then choose **Keep the map on me** to follow again. Zoom manually to take over that panel until the trip ends or you toggle auto zoom off and on. Ending a trip or disabling auto zoom restores only zooms the module still controls.

## Code

The module is in `mods/SecondNature/common/media/lua/client/SecondNature/Map/` and is switched on or off on the settings page like every module (`modules.map`). It installs through `Map/Feature.lua`, which `Core/Runtime/Boot` declares; nothing in the module runs at file load. Every event and every wrap of a game function goes through `Core/Runtime/Hooks`, so a world started with the module off has none of them, no panel, no menu entry and no tick, and a module switched off between two worlds restores the map state it changed (`Feature.off`: the "show unexplored" switch of each map and the zoom).

| Part | What it is |
|---|---|
| `Feature.lua`, `Install.lua` | The declaration, and what it puts into the game: the world map's and minimap's wrappers (the ones that consume input, such as clicks on a pin, Escape, Ctrl+F and the controller's A button, answer through `Hooks.wrap`'s consume rule), the events, the search key (`Settings.onKey`), zoom for turns and speed and the "show unexplored" switch. The character is the event's: the player who opened the map, `Body.fromInput()` for a key press |
| `Options.lua` | The module's settings (declared in the core's Settings schema as `map.<id>`), the world layer (values kept for one world) and the profiles built on `Settings.override` and `Files` |
| `Game.lua`, `Game/*.lua` | The adapter to the running game: reading the game's data into the index in steps (`Build`, `Streets`), loading and saving the world's files (`Load`, `Save`), snapshot packs (`Packs`), export and import (`Exchange`). Game ticks on the runtime's clock and scheduler; the one route follower is the player who set it going (`Game.follower()`) |
| `Watch.lua`, `Vehicles.lua` | The loot-window watch, the transfer and move wraps (`Hooks.wrap`, and `Hooks.wrapClass` for the container class's request), the ways-in look, vehicle state and where a car was left; per local player |
| `Journal`, `Revisit`, `Restock`, `Hypotheses`, `Others`, `Access`, `Watched`, `Picked`, `Places`, `Packs`, `Travel`, `Sightings`, `Rounds` | What the module remembers and learns, as plain Lua tested outside the game. Zombie sightings come from the core's `Safety/Spotted` (the light reader, never the full threat picture) |
| `Query`, `Search`, `Why`, `Items`, `Loot`, `Recipes`, `Models`, `Defs`, `Names`, `Kinds`, `Index`, `Core/Lang/Regex` | Search over everything known, and the index of what the game defines, built in steps with fingerprints |
| `Roads`, `Route`, `Trip`, `Order`, `Fuel`, `Dusk`, `Gas`, `StreetsXml` | The street graph, route planning and following, stop order rules, fuel and daylight verdicts, gas stations along a route |
| `Files.lua`, `Json.lua`, `Random.lua`, `Format.lua`, `Words.lua` | JSON-lines files through the core `Store`, the module's own random numbers and identifiers, text the player types and the module shows, and the translation helper (`UI_SecondNature_map_<id>`) |
| `UI/` | The search field and results (`SearchBox`, rows from `Kit.rows`), the dock (`Dock`, `Navigate`), the actions as core `Menu` entries (`Actions`, `FilterMenu`, `Select`, `Targets`), the trip strip as a core `Hud` piece (`Hud`), the shared route colors (`Guidance`), and the map layer's own drawing (`MapLayer`) |

What the core now does for it, so that Map keeps no copy: logging (`Log.module("map")`; lines are plain text with trace ids, rotated and redacted by the core), the work scheduler and its per-frame budget (the former "budget" option is gone with it), files with two checked copies and damaged-row set-aside (`Data/Store`), the world key and the generation after a server reset (`Data/Owner`), sorting, number, text and geometry helpers (`Lang`), the theme, dialogs, rows and menus (`UI`), and the HUD frame.

The former `Rounds` ledger stays for one reason: the files written together in one save round must be told apart from files written in another, which the core's per-file checks cannot say.

## Settings

The page `SecondNature` has a Map section with `map.search`, `map.world`, `map.inventory`, `map.key` (a key bind), `map.unexplored`, `map.layerSaved`, `map.layerBuildings`, `map.layerSightings`, `map.minimap`, `map.hud`, `map.voice`, `map.arrive`, `map.sightings`, `map.remember`, `map.log`, `map.labels`, `map.pins`, `map.typos`, `map.results`, `map.delay`, `map.riskMap`, `map.reroute`, `map.sightingLife`, `map.journal`, `map.containers`, `map.vehicles`, and the buttons that start this world over, export and import places, save a profile, export and import profiles, and reset every setting. A value can be kept for one world (the world layer) or for the session only, and saved sets of values are profiles. Text size and contrast are the core settings `core.size` and `core.contrast`, on the page above the module sections: Map reads the look through the core theme, follows a change by its version, and never changes it, also when Map is switched off.

## Saved data

See [Saved data](../../data/index.md#map) for every file and its place.

## Tests

`tests/map/` holds the module's specs (`tests/map/run.lua` runs them by hand in plain Lua; `tools/verify.py` runs each one in the plain lane and in the game's own Kahlua). Source checks specific to Map (the world calls it may make, what it may read of the player, the boundaries between its parts) are in `tools/map_checks.py` and `tools/worldcalls.py`.
