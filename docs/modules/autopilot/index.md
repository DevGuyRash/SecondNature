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

## Saved data

Listed under [saved data and migration](../../data/index.md).
