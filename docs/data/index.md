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

Per-survivor values (`Core/Data/State`, mod data key `SecondNature<Name>`, filed per world in `<world key>/state` unless marked mirror-only): `Receipt`, `Kitchen`, `Leftovers`, `SetAside`, `Recovery`, `Loops`, `Mechanics`, `Roam`, `Traps`, `Glass`, `GlassRound`; mirror-only (mod data only): `Resume`, `ResumeAt`, `Preferences`, `PainCare`, `ReadHistory`, `LastCompleted`, `Bags`.

Files under `Zomboid/Lua/SecondNature/autopilot/` (each `Store` file is two copies, `<name>.a.txt` and `<name>.b.txt`): `rejoin`, `resume`, `shelter` (each a table of text values), `idle-training` (skill id to level), `window-<player number>` (`x`, `y`, `width`, `height`, `mini`), `hud-<player number>` (the HUD setting to its value) and, per survivor, `<world key>/<character key>/opened` (the doors and cars the survivor opened: `doors`, `cars`). Autopilot's own log is in `Zomboid/Lua/SecondNature/autopilot/log-N.txt` until it moves onto the core log.

### Logistics

Settings: page `SecondNature`, ids `logistics.<name>` (38 tick boxes: the switches of the Logistics window's Settings page and the Options > Mods page, `activateClickedContainer` among them), the keybinds `logistics.currentJob`, `logistics.scrollTop`, `logistics.scrollBottom`, `logistics.scrollPageUp` and `logistics.scrollPageDown`, and the buttons `logistics.openSettings`, `logistics.openCategories` and `logistics.openHelp`. The full list with defaults is `Logistics/Options.lua`; see [Logistics](../modules/logistics/index.md#settings).

Files under `Zomboid/Lua/SecondNature/logistics/` (each `Store` file is two copies, `<name>.a.txt` and `<name>.b.txt`; each holds `{ v = 1, value = ... }` through `Core/Data/Schema`):

| File | What | Owner |
|---|---|---|
| `categories` | the player's item categories (`categories`, `nextId`) | none (shared by every world) |
| `<world key>/<player key>/state` | `containerLabels`, `itemLabels`, `storage` (vehicle part names and fill order), `keep`, `keepTypes`, `vehicle`, `checklist` (the loot list), `trip`, `trash` (remembered bins) | `Owner.world()` and `Owner.player(character)`: labels and setups outlive a survivor |
| `<world key>/<player key>/setups` | saved job setups and presets (at most 32) and the last job | the same |
| `<world key>/<player key>/recovery` | the receipts of personal gear a clean-up left staged | the same |
| `window-<player number>` | where the Logistics window was left (`x`, `y`, `width`, `height`) | the player number |
| `../log/logistics/` | the module's log (the core log: `log-1.txt` to `log-5.txt`, `index.txt`) | none |

Logistics keeps nothing in a character's mod data and sends nothing to a server. Its files are created at version 1; a later release that changes a shape adds a `steps` entry to the file's spec (`App.lua`, `Recovery.lua`, `MainWindow.lua`).

## Versioned data

What the mod keeps carries the version of its shape, so a later release can change a shape without losing what a player has. There is nothing to import from before: a new player's data is created at the current version.

- **Files** (`Core/Data/Schema`): a file kept through `Schema.save` holds `{ v = <version>, value = ... }` inside the usual two checked copies. A module gives `spec = { version = 3, steps = { [1] = fn, [2] = fn } }`; `steps[from](value)` makes version `from + 1`. `Schema.load` runs the steps in order from the stored version, once, and saves the result at the current version. If that save does not reach the disk the file is still the old one and the steps run again at the next read, so a step must give the same answer when repeated. A file with no version is version 1. A step that is missing or raises gives no value and writes nothing.
- **Survivors' keys** (`Core/Data/State`): `State.declare(module, key, { version = 2, upgrade = { [1] = fn } })`. A value is filed with its version (version 1 is not written), brought up to date when the survivor's file is read, and filed again at the new version.
- **The settings page** (`Core/Data/Settings`): `Settings.VERSION` and `Settings.steps[from](old, api)`. A step gets the saved text of every option by id and `api.set` / `api.rename` to move values to new ids or types; the page version is recorded in `settings-version` only after the page has been saved. A new player's page starts at the current version.
- **A newer version than the code knows** (a player went back to an older release) is left exactly as it is: a file's value is given as it is and never written over, a survivor's key is not read and not written over, and the settings page is not changed or saved by the mod.

Snapshot packs for the map are read only from `media/secondnature/pack.txt`.
