# Saved data and migration

Everything Second Nature keeps between sessions, and how a player's data from the four former mods carries over the first time they load the merged mod.

## Where data lives

All data is local to the client. Nothing is sent to the server, and nothing is written into a save's own files except one world id (below).

| What | Where | Service |
|---|---|---|
| Settings | The game's `Zomboid/Lua/ModOptions.ini`, page id `SecondNature`, option ids `<feature>.<name>` | `Core/Data/Settings` |
| Key bindings | The game's key settings, section `[SecondNature]`, binding names `SecondNature<Name>` | `Core/Data/Keys` |
| Files | `Zomboid/Lua/SecondNature/`, written through `Core/Data/Store` (two checked copies of each file) | `Core/Data/Store` |
| Per-character values | Files under `Zomboid/Lua/SecondNature/` keyed by `Core/Data/Owner`, mirrored in the character's local mod data under keys `SecondNature<Name>` | `Core/Data/State` |
| World id (single player) | `ModData.getOrCreate("SecondNature")`, field `world` | `Core/Data/Owner` |
| Log | `Zomboid/Lua/SecondNature/log/` | `Core/Runtime/Log` |

Each feature's own files and keys are listed on its module page, under "Saved data".

## Migration from the former mods

On first load, `Core/Data/Legacy` copies each former mod's data into the new names, for each feature that is switched on, and records what it copied in `Zomboid/Lua/SecondNature/legacy.txt` so it never copies twice. It never deletes or changes the old copies, so a player who goes back to a former mod still has their data there. A feature whose former mod is still enabled is not migrated until that mod is removed.

What is migrated:

| Former | Kind | Carried to |
|---|---|---|
| Second Nature 0.32 and earlier | Mod Options page `AutoMindful`, every option id | page `SecondNature`, ids `autopilot.<id>` |
| | Key bindings `openWindow`, `hudKey` on page `AutoMindful` | `SecondNatureWindow`, `SecondNatureHud` |
| | Files under `Zomboid/Lua/AutoMindful/` (`saved.txt`, `window-<n>.txt`, `hud-<n>.txt`, `idle-training.txt`, `rejoin.txt`, `resume.txt`, `shelter.txt`, `opened.txt`) | their autopilot and core equivalents under `Zomboid/Lua/SecondNature/` |
| | Character mod data keys `AutoMindful<Name>` and `SecondNature<Name>` | `SecondNature<Name>` |
| LootBox 0.10.13 and earlier | Files under `Zomboid/Lua/LootBox/` (`preferences`, `categories`, `world/<key>`, its `setups` and `recovery`) | logistics files under `Zomboid/Lua/SecondNature/` |
| | Mod Options page `LootBox` (`activateClickedContainer`) | `logistics.activateClickedContainer` |
| | Key bindings `LootBoxCurrentJob`, `LootBoxScrollTop`, `LootBoxScrollBottom`, `LootBoxScrollPageUp`, `LootBoxScrollPageDown` | `SecondNatureCurrentJob`, `SecondNatureScrollTop`, `SecondNatureScrollBottom`, `SecondNatureScrollPageUp`, `SecondNatureScrollPageDown` |
| ZedWatch 0.1.0 | Mod Options page `ZedWatch`, every option id (including the `toggleKey` binding) | `defense.<id>` |
| KnoxAtlas 2.7.0 and earlier | Files under `Zomboid/Lua/KnoxAtlas/` (each world's folder, `ids/`, `shared/profiles.txt`) | map files under `Zomboid/Lua/SecondNature/` |
| | Mod Options page `KnoxAtlas`, every option id | `map.<id>` |
| | `ModData.getOrCreate("KnoxAtlas").world` | `ModData.getOrCreate("SecondNature").world` |

The game keeps the lines of a Mod Options page it does not know in `ModOptions.ini` and writes them back, so the former pages' values are still there to read after the former mods are gone. Combo values are carried by the label they meant, not by position, so a reordered list keeps each player's choice.

Logs of the former mods are not migrated.

The exact new file names for each feature are fixed by the change that moves that feature onto the core, and this page is updated in the same change.
