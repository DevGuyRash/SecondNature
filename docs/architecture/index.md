# Architecture

Second Nature is one Project Zomboid Build 42 client mod (mod ID `SecondNature`, Workshop item 3847462147). It is built as one shared core and four feature modules on top of it. This page is the map of that design: the layers, the rules that keep them apart, how the mod loads, and how each part is named. The pages linked at the bottom go deeper.

Second Nature was formed by merging four mods by the same author into one. The merge is a rebuild, not a copy: every concern the four handled separately (finding items, moving them, settings, logging, saving, menus, the window kit, zombie awareness, map and container knowledge) is written once, in the core, and every feature uses that one version. The former mods' names are dropped everywhere. They appear nowhere in the code: nothing is imported from them.

## Layers

```
            ┌──────────────┬──────────────┬──────────────┬──────────────┐
 Features   │  Autopilot   │  Logistics   │   Defense    │     Map      │
            │ needs care,  │ loot runs,   │ fight or     │ map search,  │
            │ training,    │ storage,     │ flee         │ routes,      │
            │ HUD, rejoin  │ item card    │              │ trips        │
            └──────┬───────┴──────┬───────┴──────┬───────┴──────┬───────┘
                   │  depend only on the core, never on each other │
            ┌──────▼───────────────────────────────────────────────▼───────┐
 Core       │ UI       theme, kit, menus and icons, toasts, tooltip, HUD   │
            │ Safety   threat picture, danger levels, safety ladder        │
            │ Items    wants, container keys, find, capacity, transfer,    │
            │          result watch, loans and receipts, recipes           │
            │ World    places, buildings, ways in, vehicles, memory        │
            │ Body     character adapter, presence, control, actions       │
            │ Data     store, schema versions, owner keys, per-character   │
            │          state, settings                                     │
            │ Runtime  log, features, hooks, clock, work scheduler         │
            │ Lang     safe calls, numbers, stable sort, tables, text,     │
            │          geometry                                            │
            └──────────────────────────────────────────────────────────────┘
                                 Project Zomboid (vanilla Lua and Java)
```

Each core package depends only on the packages drawn below it. The modules sit on top.

## The rules

1. **One source of truth.** A piece of logic exists once. When two features need the same thing, it moves into the core and both use it. A feature never carries a private copy of something the core offers.
2. **Features depend only on the core.** A feature never `require`s another feature's files and never reads another feature's state. Features cooperate through core contracts: a rung on the safety ladder, a claim on the character, a section on the item tooltip, a record in the world memory. `tools/verify.py` enforces this by scanning every `require`.
3. **The core never depends on a feature.** Core code is written for any feature that registers with it.
4. **A switched-off feature does nothing.** Every feature can be switched off on the settings page. A switched-off feature installs no event handler, no wrapper of a game function, no tick, no window, no HUD piece and no menu entry. Features register all of these through `Core/Runtime/Hooks`, which installs nothing for a feature that is off. Switches are read each time a world starts, so a change made at the main menu applies to the next world loaded.
5. **The character is always explicit.** Every function that acts on a survivor takes the character as an argument, through the `Core/Body` adapter, and never assumes the local player. Menu and update events carry their character and pass it on. Key and mouse events carry none, so `Body.fromInput()` resolves the local player at the controls, in one place. This keeps every behaviour working per character, for split screen today and for characters the mod drives on its own later.
6. **Client-side.** Second Nature runs on the client and works on servers that do not list it. Logic that needs the server (actions that re-check on completion) lives in `media/lua/shared/SecondNature/` and is used only when the server lists the mod (`Core/Body/Actions.sharedActions()`); otherwise the stock actions are used.
7. **The former mods' names appear nowhere in the code.** There is no import from them, no list of them and no path of theirs: what the mod keeps is created by the mod, at the current version of its shape (see [saved data](../data/index.md#versioned-data)), and snapshot packs for the map are read only from `media/secondnature/pack.txt`.

## Folder layout

```
mods/SecondNature/
  mod.info, 42/mod.info, common/mod.info
  common/media/lua/client/SecondNature.lua         the only entry file
  common/media/lua/client/SecondNature/
    Core/<Package>/<Service>.lua                   the core (packages above)
    Autopilot/                                     one folder per feature
    Logistics/
    Defense/
    Map/
  common/media/lua/shared/SecondNature/            server-checked actions
  common/media/lua/shared/Translate/EN/UI.json     all text, keys prefixed UI_SecondNature_
  common/media/ui/SecondNature/                    menu icons and HUD art
  common/media/textures/SecondNature/              world-space textures
tests/core, tests/autopilot, tests/logistics, tests/defense, tests/map, tests/support
tools/                                             build, verify, generators, lab
docs/                                              these pages
```

Every Lua path starts with `SecondNature/`. The game merges every enabled mod's `media/lua` into one tree, so a Lua file at the same path in two mods silently replaces one with the other. No mod other than this one ships Lua under `SecondNature/`, so a player who still has one of the former mods enabled loses nothing to a collision. The matching module of Second Nature stays off instead, and says so once, so the same game functions are never hooked twice. Translations are the exception to the path rule: the game reads each mod's own `Translate/EN/UI.json`, so every mod ships that path and none replaces another.

The game runs every Lua file under `client/` and `shared/` at load, whether or not anything requires it. So a module file only defines its tables at load: it registers nothing and changes no game state until its feature's `install` runs. Modules are required as `require "SecondNature/Core/Items/Find"` or `require "SecondNature/Logistics/Jobs"`, and each returns a local table.

The mod defines one Lua global of its own, `SecondNature`: the loaded feature list, the public `SecondNature.status(character)`, and one table per feature for state that must survive a Lua reload. The server-checked actions in `media/lua/shared/SecondNature/` are also globals, because the game rebuilds a networked timed action on the server by its global class name.

## Feature contract

Each feature folder has a `Feature.lua` that returns its declaration:

```lua
return {
    id = "logistics",                 -- lower-case, used in setting ids and file paths
    title = "Logistics",              -- shown on the settings page
    settings = { ... },               -- its options, in the core settings schema
    install = function(core) ... end, -- registers hooks, menus, HUD pieces, ladder rungs
}
```

`Core/Runtime/Features` calls `install` for each feature that is on, in a fixed order: Autopilot, Logistics, Defense, Map. A feature's `install` receives the core and registers everything through it.

## Load order

1. The game runs every client and shared file. `SecondNature.lua` defines the global. `Core/Runtime/Log` does nothing at load: each module logs through its own logger from its first line, and the runtime calls `Log.session` when a world starts and `Log.flush` on save, on disconnect and every minute.
2. At `OnGameBoot` the core registers the settings page and its keybinds, reads the saved values and brings an older page up to date. Features that act at the main menu (rejoining a server) register their main-menu hooks, which check the feature's switch each time they run.
3. When a world starts (`OnInitWorld`), the core reads the switches from the settings page and installs each switched-on feature and applies the look (`core.size`, `core.contrast`) and the HUD's persistence.
4. At `OnGameStart` the core restores per-character state, starts the work scheduler and runs each installed feature's `gameStart` (a mod loaded into a running world does this itself, once).
5. Per character, once its identity is settled (the username on a server, the server's clock for a reset generation), per-character state is read from its file, and features receive `onCharacterReady(body)`.

## How the features use each other's strengths

The four former mods each built something the others needed. In the merged design that logic is shared through the core:

| Shared service | Built from | Used by |
|---|---|---|
| Threat picture (`Core/Safety/Threat`): every zombie's position, class, pursuit and time to contact, and whether the character has seen it | Defense's sensing and threat model | Autopilot's danger checks and outdoor gates, Logistics' pause rules, Defense's planner; Map's quiet-route sightings take only zombies the character has seen |
| Safety ladder (`Core/Safety/Ladder`): pause, hide, defend, log off | Autopilot's shelter ladder | Every job. Defense registers "fight or flee" as a rung (200), so jobs hand the survivor to it instead of only stopping or logging off |
| Control (`Core/Body/Control`): one owner of the survivor at a time | Defense's take and give back, Autopilot's queue ownership | All features: only the owner moves the survivor or sets its gait |
| World memory (`Core/World/Memory`): what was seen in which container, labels, empty verdicts, each record marked seen, set by the player, or hinted | Map's container memory, Logistics' labels, Autopilot's scout memory | Item finding for Autopilot's supply trips and Logistics' jobs; Map's search and saved memory use only what was seen |
| Places and buildings (`Core/World`): rooms, floors, buildings, ways in | Logistics' place graph and Autopilot's copy of it (`World/Places`); Map's building index (`World/Buildings`); Defense's entries and Autopilot's door walking (`World/Access`); the cars the modules each read (`World/Vehicles`) | Every feature |
| Loans and receipts (`Core/Items/Loans`): take something, use it, put it back | Autopilot's loans, Logistics' gear recovery | Every feature that borrows items |
| Item tooltip (`Core/UI/Tooltip`): one item card with sections | Logistics' item card, Autopilot's food tooltip | Features add sections instead of each drawing a tooltip |
| Store (`Core/Data/Store`): checked, two-copy files | Logistics' store, Map's store | All saved data |
| Recipes (`Core/Items/Recipes`): what each recipe takes and makes | Autopilot's craft kit, Map's recipe index | Autopilot's crafting training, Map's search |

## Pages

- [Core services](../core/index.md): each core package and service, its contract and where it came from.
- [Modules](../modules/index.md): what each feature does for the player and how it is built.
- [Saved data](../data/index.md): every file, setting and key the mod saves, and and how its shapes are versioned.
- [Testing](../testing/index.md): the one verify command and the real-game lab.
- [Releasing](../releasing/index.md): versions, GitHub releases and the Workshop.

## Status of the merge

The design above is built and on `main`. The code of the former repositories is gone from the tree: their histories are in git (the import merge commits and tags), and nothing of them is built, shipped or tested. This table records what landed.

| Part | State |
|---|---|
| Histories of the former repositories imported into git | landed (the `imports/` copies are removed) |
| Architecture and docs index | landed |
| Autopilot Lua under `SecondNature/Autopilot/`, old name dropped from code | landed |
| Autopilot on the core (log, Lang, Body, Safety including the ladder, UI) | landed: its own copies of those services are deleted |
| Lua moved to `SecondNature/`, feature registry, switches, hooks | landed (`Core/Runtime/Boot`, `Core/Runtime/Features`, `Core/Runtime/Hooks`; module switches on `Core/Data/Settings`) |
| Core Lang, Runtime, Data | landed |
| Core UI (Theme, Kit, Menu, Toast, Hud, Marker) | landed |
| One tooltip (the item card with sections) | landed: `Core/UI/Tooltip` |
| Logistics on the core | landed: `Logistics/`, no migration from the former mod |
| Core Items and World shared by Autopilot and Logistics: places, container keys, finding, capacity, transfers, result watching, loans, recipes | landed: the copies in both modules are deleted (see [core services](../core/index.md#world-places-buildings-and-memory)) |
| Core Safety | landed |
| Defense on the core: per-frame planning budget, relevant zombies only, core-only logging, the module contract | landed |
| Fight or flee as a rung of the safety ladder | landed: `Defense/Rung.lua` registers `defense.fight` (order 200); Autopilot's "If zombies come while you are away" gains "Fight or flee first" (the default; Log off with Defense off) |
| Map on the core (search, routes and trips, its memory kept per world) | landed |
| World memory with provenance and buildings and ways in shared with the other modules | landed: `Core/World/Memory`, `Buildings`, `Access`, `Vehicles` |
| One verify for everything | landed: `tools/verify.py`, with a source check for the old names and for logic that lives once |
| `imports/` removed | landed |

Remaining work is tracked in the open issues labelled `roadmap` (one per module). One item has no issue yet: the Autopilot suites still sit at the top of `tests/` and move to `tests/autopilot/` when the module's tests are regrouped.
