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

The module's Lua is under `mods/SecondNature/common/media/lua/client/SecondNature/Autopilot/` (its former name is gone from the code; see the [merge status](../../architecture/index.md#status-of-the-merge)). The engine is `Controller.lua` (one state machine per survivor), `Recovery.lua` (the care chain), `Runner.lua` (plans), `Registry.lua` and `Activities/` (one declaration per activity).

`Feature.lua` is the module's declaration for the runtime (`id = "autopilot"`). Loading a file of the module registers nothing: no event, no wrapper of a game function, no window, no file. `Feature.install` runs when a world starts with the module on and does everything the old `Main.lua` did at load, through `Core/Runtime/Hooks` under the module id `autopilot`: each file that used to subscribe at load has an `install()` (`Controller`, `Shelter`, `Kitchen`, `Books`, `Hud/Hud`, `MoodleClock`, `SkillDecay`, `ZenMoodle`, `Rejoin`) and the permanent wrappers (`HealthPanel`, `SkillsPane`, `SkillDecay`, `WellnessInfo`, `WorldMenu`, `ZenMoodle`, `Autocook`, `Rejoin`) are `Hooks.wrap` calls, put in again at game start. `Feature.gameStart` runs from the runtime's `OnGameStart` handler and puts the wrappers in again. The end-of-job card and the alert cards are the core's (`Core/UI/Toast`, installed by `Feature.install`): `Alerts.card` gives them Autopilot's brand, its sage accent (`autopilot_card`) and its mark. What hovering over food says is a section of the core's item card (`Core/UI/Tooltip`): `FoodHover.install` registers `FoodHover.section` (`autopilot.food`) and puts the card's wrap in without switching the item card on (`Tooltip.install({ card = false })`); the "Food tooltip" setting is the section's mode (full: `replace`, a card of its own in place of the game's tooltip; below: `below`) and "Nutrition on food" (always, label only, off) is whether the nutrition rows are there. `FoodHover` holds only what the rows say; the card lays them out and draws them. `Feature.boot` runs at `OnGameBoot` for the one part that works on the main menu and the connect screens: `Rejoin`. Temporary swaps (`Fire`'s `ISTimedActionQueue.add`, `SkillsPane`'s bar constructor) are `Hooks.swap`. `tests/module_contract.lua` checks it end to end: nothing registered after every file loads or while the module is off, every former registration exactly once when it is on, and none doubled by a second boot. The module logs through the core logger (`Log.module("autopilot")`): a job is one trace, the window's Log tab and its "current log file" read that logger, and the Off, Decisions and Everything setting is the logger's level (off, normal, detailed). `Options.lua` is the module's settings schema for the core page (`settings = Options.schema` in `Feature.lua`, option ids `autopilot.<id>`) and the accessors the rest of the module reads them through; its window rows go through `Options.set`, which writes through `Core/Data/Settings`.

## Saved data

Everything is on the client and listed with the rest under [saved data](../../data/index.md#autopilot). Per-survivor values are declared in `Keys.lua` and kept through `Core/Data/State`; the files are under `Zomboid/Lua/SecondNature/autopilot/` through `Core/Data/Store`.
