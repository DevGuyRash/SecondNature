# Saved data and migration

Everything Second Nature keeps between sessions, and how a player's data from the four former mods carries over the first time they load the merged mod.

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

Settings: page `SecondNature`, ids `autopilot.<id>` (the former option ids, unchanged), the keybinds `autopilot.openWindow` and `autopilot.hudKey`. A combo's value is the name of its choice (the rejoin delay in seconds, `quiet`/`never`/`always`, the tier number `0` to `4`, ...); Mod Options stores the position, so a choice list is only added to at its end.

Per-survivor values (`Core/Data/State`, mod data key `SecondNature<Name>`, filed per world in `<world key>/state` unless marked mirror-only): `Receipt`, `Kitchen`, `Leftovers`, `SetAside`, `Recovery`, `Loops`, `Mechanics`, `Roam`, `Traps`, `Glass`, `GlassRound`; mirror-only (mod data only): `Resume`, `ResumeAt`, `Preferences`, `PainCare`, `ReadHistory`, `LastCompleted`, `Bags`.

Files under `Zomboid/Lua/SecondNature/autopilot/` (each `Store` file is two copies, `<name>.a.txt` and `<name>.b.txt`): `rejoin`, `resume`, `shelter` (each a table of text values, as the former files' `key=value` lines), `idle-training` (skill id to level), `window-<player number>` (`x`, `y`, `width`, `height`, `mini`), `hud-<player number>` (the HUD setting to its value) and, per survivor, `<world key>/<character key>/opened` (the doors and cars the survivor opened: `doors`, `cars`). The log stays in `Zomboid/Lua/AutoMindful/` until it moves onto the core log.

## Migration from the former mods

`Core/Data/Legacy` copies each former mod's data into the new names and records what it copied in `Zomboid/Lua/SecondNature/legacy.txt`, after the new copy is written, so nothing is copied twice and an interrupted copy is retried. It never deletes or changes the former files, so a player who goes back to a former mod still has their data there. A module whose former mod is still enabled stays off and is not migrated until that mod is removed. The first publication of Autopilot, under the mod id `AutoMindful` (before 0.7), counts as a former mod for it.

Migration runs in three steps, each as early as its data allows:

1. **At file load.** The game rewrites `ModOptions.ini` whenever the options screen is saved, and it writes the lines of pages it no longer knows back without line breaks, which corrupts them. The game's key binding file is rewritten the same way. So before anything else runs, Legacy snapshots the former pages' lines from `ModOptions.ini` into `Zomboid/Lua/SecondNature/legacy-options.txt`, and reads the former key bindings through the game's key API. Settings migrate from this snapshot, never from the live file. The key bindings LootBox registered are read through the game's key API while the game still knows them and otherwise from the key file (`keysB42.ini`), because the game's loader drops the lines of bindings it has no name for.
2. **When a world starts.** Settings and key bindings are written to the new page.
3. **When a character's identity is settled.** Files keyed by world or character migrate once the keys they were saved under can be computed: on a server the username can arrive after the player exists, and the former map module waited for the server's clock before choosing a reset generation. Records are re-keyed as they are copied:
   - Second Nature's `saved.txt` rows carry an owner column and key names; both are rewritten to the new owner keys and names.
   - LootBox's per-world folder name was a hex-escaped `world:username:playerNum`; its contents move under the new world and character keys.
   - KnoxAtlas's world folder (`sp-<save>-<id>`, `mp-<server folder>`, with `-<generation>` after a reset) maps to the new world key; its saved id moves to the new world mod data.
   - Container records keep their former keys readable (LootBox's `world:x:y:z:#<rank>:<sprite>:<slot>:<type>`, KnoxAtlas's `x,y,z:<type>:<nth>`), and are re-keyed to `Core/Items/ContainerKey` when a live container resolves the old key unambiguously.

What is migrated:

| Former | Kind | Carried to |
|---|---|---|
| Second Nature 0.32 and earlier | Mod Options page `AutoMindful`, every option id, including the keybinds `openWindow` and `hudKey` | page `SecondNature`, ids `autopilot.<id>` |
| | Files under `Zomboid/Lua/AutoMindful/`: `saved.txt`, `window-<n>.txt`, `hud-<n>.txt`, `idle-training.txt`, `rejoin.txt`, `resume.txt`, `shelter.txt`, `opened.txt` | Autopilot's files under `Zomboid/Lua/SecondNature/` |
| | Character mod data keys, those in `saved.txt` (`AutoMindfulReceipt`, `AutoMindfulKitchen`, `AutoMindfulLeftovers`, `AutoMindfulSetAside`, `AutoMindfulRecovery`, `AutoMindfulLoops`, `AutoMindfulMechanics`, `AutoMindfulRoam`, `AutoMindfulTraps`, `AutoMindfulGlass`, `AutoMindfulGlassRound`) and those kept only in mod data (`AutoMindfulPreferences`, `AutoMindfulPainCare`, `AutoMindfulReadHistory`, `AutoMindfulLastCompleted`, `SecondNatureBags`, `SecondNatureResume`, `SecondNatureResumeAt`) | `SecondNature<Name>` |
| LootBox 0.10.13 and earlier | Files under `Zomboid/Lua/LootBox/`: `categories`, `world/<key>` and its `setups` and `recovery` | Logistics' files under `Zomboid/Lua/SecondNature/` |
| | The `preferences` file (37 settings, each true or false) | options `logistics.<name>` on the settings page |
| | Mod Options page `LootBox` (`activateClickedContainer`) | `logistics.activateClickedContainer` |
| | Key bindings `LootBoxCurrentJob`, `LootBoxScrollTop`, `LootBoxScrollBottom`, `LootBoxScrollPageUp`, `LootBoxScrollPageDown` | keybind options `logistics.currentJob`, `logistics.scrollTop`, `logistics.scrollBottom`, `logistics.scrollPageUp`, `logistics.scrollPageDown` |
| ZedWatch 0.1.0 | Mod Options page `ZedWatch`, every option id, including the keybind `toggleKey` | `defense.<id>` |
| KnoxAtlas 2.7.0 and earlier | Files under `Zomboid/Lua/KnoxAtlas/`: each world's folder and its generations, `ids/`, `shared/profiles.txt`, and a pending `import.txt` or `import-profiles.txt` | Map's files under `Zomboid/Lua/SecondNature/` |
| | Mod Options page `KnoxAtlas`, every option id, including the keybind `key` | `map.<id>` |
| | `ModData.getOrCreate("KnoxAtlas").world` | `ModData.getOrCreate("SecondNature").world` |

Combo values are carried by the label they meant, not by their position, so a list that was reordered keeps each player's choice. Logs of the former mods are not migrated.

Other mods that ship a snapshot pack for the map at `media/knoxatlas/pack.txt` keep working: Map reads that path as well as `media/secondnature/pack.txt`.

The exact new file names for each module are fixed by the change that moves that module onto the core, and this page is updated in the same change.
