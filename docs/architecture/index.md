# Architecture

Second Nature is one Project Zomboid Build 42 client mod (mod ID `SecondNature`, Workshop item 3847462147). It is built as one shared core and four feature modules on top of it. This page is the map of that design: the layers, the rules that keep them apart, how the mod loads, and how each part is named. The pages linked at the bottom go deeper.

Second Nature was formed by merging four mods by the same author into one. The merge is a rebuild, not a copy: every concern the four handled separately (finding items, moving them, settings, logging, saving, menus, the window kit, zombie awareness, map and container knowledge) is written once, in the core, and every feature uses that one version. The former mods' names are dropped everywhere. They appear only in the legacy-migration step that carries a player's old saves and settings over, and in the history.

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
 Core       │ Safety   threat picture, danger levels, safety ladder        │
            │ World    places, buildings, ways in, vehicles, memory        │
            │ Items    find, wants, container keys, capacity, transfer,    │
            │          loans and receipts, result watch                    │
            │ Body     character adapter, control, action queue, presence  │
            │ UI       theme, kit, menus and icons, toasts, tooltip, HUD   │
            │ Data     store, per-character state, settings, keys, legacy  │
            │ Runtime  features, hooks, clock, work scheduler, log         │
            │ Lang     safe calls, numbers, stable sort, tables, text,     │
            │          JSON, regex, random, geometry                       │
            └──────────────────────────────────────────────────────────────┘
                                 Project Zomboid (vanilla Lua and Java)
```

Each core package depends only on the packages below it in this list. The features sit on top.

## The rules

1. **One source of truth.** A piece of logic exists once. When two features need the same thing, it moves into the core and both use it. A feature never carries a private copy of something the core offers.
2. **Features depend only on the core.** A feature never `require`s another feature's files and never reads another feature's state. Features cooperate through core contracts: a rung on the safety ladder, a claim on the character, a section on the item tooltip, a record in the world memory. `tools/verify.py` enforces this by scanning every `require`.
3. **The core never depends on a feature.** Core code is written for any feature that registers with it.
4. **A switched-off feature does nothing.** Every feature can be switched off on the settings page. A switched-off feature installs no event handler, no wrapper of a game function, no tick, no window, no HUD piece and no menu entry. Features register all of these through `Core/Runtime/Hooks`, which installs nothing for a feature that is off. The switch takes effect the next time a game is loaded.
5. **The character is always explicit.** Every function that acts on a survivor takes the character as an argument, through the `Core/Body` adapter, and never assumes the local player. Code that must pick a local player (a key press, a menu event) gets it from the event and passes it on. This keeps every behaviour working per character, for split screen today and for characters the mod drives on its own later.
6. **Client-side.** Second Nature runs on the client and works on servers that do not list it. Logic that needs the server (actions that re-check on completion) lives in `media/lua/shared/SecondNature/` and is used only when the server lists the mod (`Core/Body/Actions.sharedActions()`).
7. **Old names live only in the legacy step.** `Core/Data/Legacy.lua` and its table in [saved data and migration](../data/index.md) are the only places a former mod name appears.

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
  common/media/lua/shared/Translate/EN/            all text, keys prefixed UI_SecondNature_
  common/media/ui/SecondNature/                    menu icons and HUD art
  common/media/textures/SecondNature/              world-space textures
tests/core, tests/autopilot, tests/logistics, tests/defense, tests/map, tests/support
tools/                                             build, verify, generators, lab
docs/                                              these pages
```

Every Lua path starts with `SecondNature/`. The game merges every enabled mod's `media/lua` into one tree, so a file at the same path in two mods silently replaces one with the other. No mod other than this one ships files under `SecondNature/`. A player who still has one of the former mods enabled therefore loses nothing to a collision. That feature of Second Nature stays off instead, and says so once, so the same game functions are never hooked twice.

Modules are required as `require "SecondNature/Core/Items/Find"` or `require "SecondNature/Logistics/Jobs"`. Each module returns a local table. The only global the mod defines is `SecondNature`, and it holds nothing but the loaded feature list and the public status function `SecondNature.status(character)`.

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

`SecondNature.lua` loads the core, reads which features are switched on, runs the legacy migration for those features, and calls `install` for each feature that is on, in a fixed order: Autopilot, Logistics, Defense, Map. A feature's `install` receives the core and registers everything through it. Nothing in a feature runs at file load except defining its tables.

## Load order

1. The game loads `SecondNature.lua` with every client file. It defines the global and requires `Core/Runtime/Features`.
2. At `OnGameBoot` the core reads the feature switches (`Core/Data/Settings` reads its own lines in `ModOptions.ini` directly, because the game fills option values later). It registers the settings page and installs each switched-on feature. Features that must act at the main menu (rejoining a server) install main-menu hooks here.
3. At `OnGameStart` the core starts the log, restores per-character state, runs per-world legacy migration, and starts the work scheduler. Features receive `onGameStart` through their hooks.
4. Per character, on that character's first update, `Core/Body` creates the body record and features receive `onCharacterReady(body)`.

## How the features use each other's strengths

The four former mods each built something the others needed. In the merged design that logic is shared through the core:

| Shared service | Built from | Used by |
|---|---|---|
| Threat picture (`Core/Safety/Threat`): every zombie's position, class, pursuit and time to contact | Defense's sensing and threat model | Autopilot's danger checks and outdoor gates, Logistics' pause rules, Map's quiet-route sightings, Defense's planner |
| Safety ladder (`Core/Safety/Ladder`): pause, hide, defend, log off | Autopilot's shelter ladder | Every job. Defense adds "fight or flee" as a rung, so jobs can hand the survivor to it instead of only stopping |
| Control (`Core/Body/Control`): one owner of the survivor at a time | Defense's take and give back, Autopilot's queue ownership | All features: only the owner moves the survivor or sets its gait |
| World memory (`Core/World/Memory`): what was seen in which container, labels, empty verdicts | Map's container memory, Logistics' labels, Autopilot's scout memory | Item finding for Autopilot's supply trips and Logistics' jobs, Map's search |
| Places and buildings (`Core/World`): rooms, floors, buildings, ways in | Logistics' place graph (Autopilot had a copy), Map's building index, Defense's entries | Every feature |
| Loans and receipts (`Core/Items/Loans`): take something, use it, put it back | Autopilot's loans, Logistics' gear recovery | Every feature that borrows items |
| Item tooltip (`Core/UI/Tooltip`): one item card with sections | Logistics' item card, Autopilot's food tooltip | Features add sections instead of each drawing a tooltip |
| Store (`Core/Data/Store`): checked, two-copy files | Logistics' store, Map's store | All saved data |

## Pages

- [Core services](../core/index.md): each core package and service, its contract and where it came from.
- [Modules](../modules/index.md): what each feature does for the player and how it is built.
- [Saved data and migration](../data/index.md): every file, setting and key the mod saves, and how old saves carry over.
- [Testing](../testing/index.md): the one verify command and the real-game lab.
- [Releasing](../releasing/index.md): versions, GitHub releases and the Workshop.

## Status of the merge

The design above is being built in small slices, each landing on `main` with passing checks. Until a slice lands, the former code waits under `imports/<former repository>/` (history only: nothing there is built, shipped or tested). This table records what has landed.

| Part | State |
|---|---|
| Histories of the former repositories imported under `imports/` | landed |
| Architecture and docs index | landed |
| Lua moved to `SecondNature/`, feature registry, switches, hooks | not yet |
| Core Lang, Runtime, Data | not yet |
| Core UI | not yet |
| Logistics on the core | not yet |
| Core Items and World shared by Autopilot and Logistics | not yet |
| Core Safety; Defense on the core; fight or flee as a ladder rung | not yet |
| Map on the core; world memory shared | not yet |
| One tooltip | not yet |
| One verify for everything | not yet |
| `imports/` removed | not yet |
