# Autopilot

Autopilot looks after the survivor while the player plays or is away, and trains skills for them. It is the module the mod started as.

- **Care**: eats, drinks, treats wounds, rests, sleeps, keeps warm and clean, and fetches what it needs from nearby containers, returning what it borrowed.
- **Training**: plans that train skills one after another or in turns, with the activities each skill needs (crafting, mechanics, reloading, exercise, chores, first aid practice and more), reading skill books at the right time.
- **Safety**: when danger comes while the player is away, it climbs the [safety ladder](../../core/index.md#safety-zombies-and-the-ladder): pause, hide, hand over to Defense, log off.
- **Window and HUD**: the Second Nature window (now, body, supplies, kitchen, log, guide, HUD, settings) and the vitals and body HUD.
- **Rejoin**: rejoins the last server after a disconnect.

The player-facing behaviour is described in the [README](../../../README.md). Deeper notes:

- [Supply selection](supplies.md)
- [Verification journeys](verification.md), with the earlier [0.1.2](verification-0.1.2.md) and [0.1.3](verification-0.1.3.md) scopes
- [Lifestyle: Hobbies upstream notes](upstream.md)
- HUD screenshots in [hud/](hud/)

## Code

The module's Lua is under `mods/SecondNature/common/media/lua/client/SecondNature/Autopilot/` (its former name is gone from the code; see the [merge status](../../architecture/index.md#status-of-the-merge)). The engine is `Controller.lua` (one state machine per survivor), `Recovery.lua` (the care chain), `Runner.lua` (plans), `Registry.lua` and `Activities/` (one declaration per activity). Its rungs of the core's safety ladder (pause, hide, log off, with the exposure table, the hiding room and the note after a log-off) are `Shelter.lua`, registered on `Core/Safety/Ladder` from `install`; its danger readings and outdoor quiet memory are `Core/Safety/Danger`.

`Feature.lua` is the module's declaration for the runtime (`id = "autopilot"`). Loading a file of the module registers nothing: no event, no wrapper of a game function, no window, no file. `Feature.install` runs when a world starts with the module on and does everything the old `Main.lua` did at load, through `Core/Runtime/Hooks` under the module id `autopilot`: each file that used to subscribe at load has an `install()` (`Controller`, `Shelter`, `Kitchen`, `Books`, `CompletionHUD`, `Hud/Hud`, `MoodleClock`, `SkillDecay`, `ZenMoodle`, `Rejoin`) and the permanent wrappers (`FoodHover`, `HealthPanel`, `SkillsPane`, `SkillDecay`, `WellnessInfo`, `WorldMenu`, `ZenMoodle`, `Autocook`, `Rejoin`) are `Hooks.wrap` calls, put in again at game start. `Feature.gameStart` runs from the runtime's `OnGameStart` handler and puts the wrappers in again. `CompletionHUD` publishes the shared `PZActionCompletionHUD` only when its `install` runs, so a standalone mod's bundled copy draws its own when the module is off. `Feature.boot` runs at `OnGameBoot` for the one part that works on the main menu and the connect screens: `Rejoin`. Temporary swaps (`Fire`'s `ISTimedActionQueue.add`, `SkillsPane`'s bar constructor) are `Hooks.swap`. `tests/module_contract.lua` checks it end to end: nothing registered after every file loads or while the module is off, every former registration exactly once when it is on, and none doubled by a second boot. The module logs through the core logger (`Log.module("autopilot")`): a job is one trace, the window's Log tab and its "current log file" read that logger, and the Off, Decisions and Everything setting is the logger's level (off, normal, detailed). `Options.lua` is the module's settings schema for the core page (`settings = Options.schema` in `Feature.lua`, option ids `autopilot.<id>`) and the accessors the rest of the module reads them through; its window rows go through `Options.set`, which writes through `Core/Data/Settings`.

The body is the core's (`Core/Body`): who is at the controls (`Presence`: away, the AFK pin, attending a map, dialog or right-click menu; `Feature.install` makes "counts you as away after" its away threshold and feeds it keys and the mouse wheel), whose each queued action is (`Actions`: every action of a batch is stamped `autopilot` as the game gets it, `Controller.traceAction` is a set of `Actions.watch` handlers, Stop clears only Autopilot's own actions and a stopped head hands over to the next once the engine has drained it), and who moves the survivor (`Control`: a batch is queued only while Autopilot holds the body at the care priority, the Sprinting and aimed walks write auto-walk and gait through `Control.move` and `Control.gait`, and Auto All driving the survivor is `Control.external`). What stays here is Autopilot's own: `Recovery.waitMs` (how long each kind of help waits after the player), `ActionYield.lua` (what counts as eating, drinking or medicine, the one bite that may stop a foreign head, whether the survivor left the spot a job began on) and `Coexist.lua` (Auto All's reload trainer paused and handed back around care). A bite placed between somebody else's actions (`Interject`) is stamped `autopilot.interject`, so Autopilot's own Stop never clears it.

## Saved data

Everything is on the client and listed with the rest under [saved data](../../data/index.md#autopilot). Per-survivor values are declared in `Keys.lua` and kept through `Core/Data/State`; the files are under `Zomboid/Lua/SecondNature/autopilot/` through `Core/Data/Store`.
