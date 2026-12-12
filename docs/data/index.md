# Saved data

Everything Second Nature keeps between sessions, and how its shapes are versioned.

## Where data lives

All of it is kept on the client.

| What | Where | Service |
|---|---|---|
| Settings and key bindings | The game's `Zomboid/Lua/ModOptions.ini`, page id `SecondNature`, option ids `<module>.<name>`. Every key binding is a keybind option on this page | `Core/Data/Settings` |
| Files | `Zomboid/Lua/SecondNature/`, written through `Core/Data/Store` (two checked copies of each file). World-wide files sit under the world key, a survivor's own files under the world key and the character key (`Core/Data/Owner`) | `Core/Data/Store` |
| Per-character values | A client file per world, keyed by character, mirrored in the character's local mod data under keys `SecondNature<Name>`; a key declared mirror-only (Autopilot's resume job) is only in the mod data. The mod never transmits a character's mod data | `Core/Data/State` |
| World id (single player) | `ModData.getOrCreate("SecondNature")`, field `world`, saved by the game with the world, and a copy in `ids/<save>` written before the key is first used (a crash in a world's first session still finds it). On a server, `worlds/<mp-folder>` holds the generation, ResetID and clock | `Core/Data/Owner` |
| Log | `Zomboid/Lua/SecondNature/log/<module>/` | `Core/Runtime/Log` |

Two things are shared with the server on purpose. Autopilot marks a stove it is cooking on (`secondNatureCookAt`, `secondNatureCookBy` in the stove's mod data, sent through the game's own sync) so two watchers on a server do not switch the same stove off and on. And the game's own actions Second Nature queues are carried out by the server as usual.

Each module's own files and keys are listed on its module page, under "Saved data", and for the modules already on the core below.

### Autopilot

Settings: page `SecondNature`, ids `autopilot.<id>`, the keybinds `autopilot.openWindow` and `autopilot.hudKey`. A combo's value is the name of its choice (the rejoin delay in seconds, `quiet`/`never`/`always`, the tier number `0` to `4`, ...); Mod Options stores the position, so a choice list is only added to at its end.

Per-survivor values (`Core/Data/State`, mod data key `SecondNature<Name>`, filed per world in `<world key>/state`): `Receipt` (version 2: a loan's shelf is named by its container key, `{key = "world:x:y:z:#0:sprite:slot:type"}`; version 1 kept `{x, y, z, suffix}`, brought up to date when the file is read), `Kitchen`, `Leftovers`, `SetAside`, `Recovery`, `Loops`, `Mechanics`, `Roam`, `Traps`, `Glass`, `GlassRound`, `Resume`, `ResumeAt`, `ResumeHours`, `Preferences`, `PainCare`, `ReadHistory`, `LastCompleted`, `Bags`.

The resume choice includes when it was made and how long the survivor had lived. A newer choice wins, including Stop. A new survivor with the same name and fewer hours does not inherit the job. The separate multiplayer resume file records the last change immediately, including before the world key settles.

Files under `Zomboid/Lua/SecondNature/autopilot/` (each `Store` file is two copies, `<name>.a.txt` and `<name>.b.txt`): `rejoin`, `resume`, `shelter` (each a table of text values), `idle-training` (skill id to level), `window-<player number>` (`x`, `y`, `width`, `height`, `mini`), `hud-<player number>` (the HUD setting to its value) and, per survivor, `<world key>/<character key>/opened` (the doors and cars the survivor opened: `doors`, `cars`). Autopilot's own log is in `Zomboid/Lua/SecondNature/autopilot/log-N.txt` until it moves onto the core log.

### Logistics

Settings: page `SecondNature`, ids `logistics.<name>` (38 tick boxes: the switches of the Logistics window's Settings page and the Options > Mods page, `activateClickedContainer` among them), the keybinds `logistics.currentJob`, `logistics.scrollTop`, `logistics.scrollBottom`, `logistics.scrollPageUp` and `logistics.scrollPageDown`, and the buttons `logistics.openSettings`, `logistics.openCategories` and `logistics.openHelp`. The full list with defaults is `Logistics/Options.lua`; see [Logistics](../modules/logistics/index.md#settings).

Files under `Zomboid/Lua/SecondNature/logistics/` (each `Store` file is two copies, `<name>.a.txt` and `<name>.b.txt`; each holds `{ v = 1, value = ... }` through `Core/Data/Schema`):

| File | What | Owner |
|---|---|---|
| `categories` | the player's item categories (`categories`, `nextId`) | none (shared by every world) |
| `<world key>/<player key>/state` | `itemLabels`, `keep`, `keepTypes`, `vehicle`, `checklist` (the loot list), `trip` (the container fields are in `memory/`) | `Owner.world()` and `Owner.player(character)`: labels and setups outlive a survivor |
| `memory/<world key>/<player key>` (in the core's own folder, `Zomboid/Lua/SecondNature/memory/`) | the player's records of containers (`World/Memory/User`, provenance `user`, `{ v = 1 }` through `Core/Data/Schema`): `labels` (`containerLabels` of the old state), `details` (`storage`: the name and fill order of a container) and `bins` (`trash`: remembered bins and their capacity), each by container key | the same |
| `<world key>/<player key>/setups` | saved job setups and presets (at most 32) and the last job | the same |
| `<world key>/<player key>/recovery` | the receipts of personal gear a clean-up left staged | the same |
| `window-<player number>` | where the Logistics window was left (`x`, `y`, `width`, `height`) | the player number |
| `../log/logistics/` | the module's log (the core log: `log-1.txt` to `log-5.txt`, `index.txt`) | none |

The keys of the `labels`, `details` and `bins` fields of the `memory` file (they were `containerLabels`, `storage` and `trash` of the `state` file) name a container in the grammar of `Core/Items/ContainerKey` (`world:<x>:<y>:<z>:#<rank>:<sprite>:<slot>:<type>`, `corpse:...`, `bag:<item id>`, `vehicle:<key id>:<model>:<part id>`); moving the code into the core changed no key, so no step was needed and every saved label still resolves. The `recovery` file's receipts keep the same identity as an anchor (point, sprite, index, slot, type), which `ContainerKey.resolve` still reads. Logistics keeps nothing in a character's mod data and sends nothing to a server. Its files are created at version 1; a later release that changes a shape adds a `steps` entry to the file's spec (`App.lua`, `Recovery.lua`, `MainWindow.lua`).

### Map

Settings: page `SecondNature`, ids `map.<id>` (the list is on the [module page](../modules/map/index.md#settings)), the keybind `map.key`. A combo's value is the name of its choice (`map.log`: `off`, `normal`, `detailed`). A value kept for one world, and the session's values, are not stored in Mod Options.

Map's data belongs to the world, never to a survivor: no file holds a character name. Files are written through `Core/Data/Store` as JSON lines (one row per line, written a few lines a step), each as two copies (`<name>.a.txt` and `<name>.b.txt`), under `Zomboid/Lua/SecondNature/<world key>/map/` (the world key comes from `Core/Data/Owner`, so a server's reset gives a new folder):

| File | Holds |
|---|---|
| `places`, `ids`, `routes`, `collections`, `searches`, `folders`, `trips` | Saved places (and the counter their ids come from), saved routes, collections, saved searches, folders, saved trips |
| `drafts`, `prefs` | Recent route plans; the route settings the player last used (pace, fuel, objective, turn rules, plan) |
| `cells`, `buildings`, `vehicles`, `seen-<x>_<y>` | Remembered containers by 300-tile cell (`<x>_<y>` is the cell), buildings, and where vehicles were left |
| `journal`, `revisit`, `mechanics`, `others` | Changes between visits, restock statistics from revisits, what was learned of the game's restock rules, where other players were seen |
| `travel`, `roadtravel`, `roadfuel` | Learned pace and fuel use, by context and road class |
| `sightings`, `access`, `watched` | Zombies seen as aged evidence for quiet routes, ways in with their last seen state, the watch list |
| `rounds`, `age`, `manifest` | Which save round wrote each file whole, the world's age at the last save, the game's version and the mods the index was built from |
| `sources`, `pack-<id>` | Which snapshot packs are allowed and in which order, and the kept copy of each pack |
| `settings` | The values kept for this world only (the world layer of the settings) |

Shared by every world: `Zomboid/Lua/SecondNature/shared/map/profiles` (settings profiles; at most 50). The trip strip's place on the screen is the core HUD's file `Zomboid/Lua/SecondNature/hud/<player number>`.

Files the player moves around are plain text in `Zomboid/Lua/SecondNature/map/`: `export-<time>.txt` (saved places, routes and collections; a new file each time, never over one), `profiles-<time>[-n].txt`, and `import.txt` and `import-profiles.txt` to read one back. A map import can have up to 20,000 rows, a profiles import 150, including the header but not the required final `#end`. Each encoded line has a length limit of 20,000, excluding the newline. The log is the core's, in `Zomboid/Lua/SecondNature/log/map/`. Snapshot packs of other mods are read only from `media/secondnature/pack.txt`.

**Everything** exports use map format 2 with `preserveTiles: true`. Two places with the same name stay separate on different tiles or floors, including an unknown floor versus ground level. An exact match keeps the local place and its note. New places get local ids, and collections follow those ids. Older readers refuse this format rather than merge the places. **Names and positions only** still writes format 1. Format 1 imports (including old Everything files) still match names within one tile and treat an unknown floor as ground.

Each collection is one row. **Everything** checks the size limits before writing a file. If a format 2 import has any unreadable or invalid rows, nothing is imported. Format 1 still offers to import the valid rows.

Map keeps no data on the server, sends no client commands and sets no mod data.

## Versioned data

What the mod keeps carries the version of its shape, so a later release can change a shape without losing what a player has. There is nothing to import from before: a new player's data is created at the current version.

- **Files** (`Core/Data/Schema`): a file kept through `Schema.save` holds `{ v = <version>, value = ... }` inside the usual two checked copies. A module gives `spec = { version = 3, steps = { [1] = fn, [2] = fn } }`; `steps[from](value)` makes version `from + 1`. `Schema.load` runs the steps in order from the stored version, once, and saves the result at the current version. If that save does not reach the disk the file is still the old one and the steps run again at the next read, so a step must give the same answer when repeated. A file with no version is version 1. A step that is missing or raises gives no value and writes nothing.
- **Survivors' keys** (`Core/Data/State`): `State.declare(module, key, { version = 2, upgrade = { [1] = fn } })`. A value is filed with its version (version 1 is not written), brought up to date when the survivor's file is read, and filed again at the new version.
- **The settings page** (`Core/Data/Settings`): `Settings.VERSION` and `Settings.steps[from](old, api)`. A step gets the saved text of every option by id and `api.set` / `api.rename` to move values to new ids or types; the page version is recorded in `settings-version` only after the page has been saved. A new player's page starts at the current version.
- **A newer version than the code knows** (a player went back to an older release) is left exactly as it is: a file's value is given as it is and never written over, a survivor's key is not read and not written over, and the settings page is not changed or saved by the mod.

Snapshot packs for the map are read only from `media/secondnature/pack.txt`.

## Defense

Settings: page `SecondNature`, ids `defense.<id>`: `toggleKey` (a keybind, Insert by default), `autoLevel` and `combatLevel` (combos), `rest`, `logLevel` (a combo), `swapWeapons`, `salvage`, `markDrops`, `dropBroken`, `aimRelease`, `fightTakeover`, `assist`, `hud`, `killHud`, `killStreak`, `threatRing`, `allowSprint`, `allowSneak`, `closeDoors`, `climb`, `throw`, `windows`, `glassEmergency`, `organize` (ticks), and the sliders `holdRelease` (0 to 5 seconds, 1.5), `minSprintEndurance` (0 to 80 percent, 25) and `afkSeconds` (15 to 600, 60). A combo's value is the name of its choice: `autoLevel` is `Never`, `Asleep or away`, `Busy/sitting/idle` (default) or `Any danger`; `combatLevel` is `Never`, `Only when cornered`, `Winnable fights` (default) or `Clear the area`; `logLevel` is `off`, `normal` (default) or `detailed`. Until the settings service is on, Defense reads the defaults.

Defense stores kill counts in `defense/<world>/kills/<player>` using schema version 1. The head stores the count of complete pages and pairs of wall-clock seconds and kill counts. Each numbered page ending in `-1`, `-2` and so on holds 128 such pairs. Only the current session count resets when the player leaves. The grid-square markers it makes for a broken weapon's parts are the game's own, owned by the character and removed with it.

Log: `Zomboid/Lua/SecondNature/log/defense/log-1.txt` to `log-5.txt` and `index.txt` (`Core/Runtime/Log`). Defense prints only warnings and errors to the console.
