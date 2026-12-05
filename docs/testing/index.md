# Testing

One command checks the whole mod:

```sh
python3 tools/verify.py --game ~/.local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid \
  --lifestyle ~/.local/share/Steam/steamapps/workshop/content/108600/3403870858/mods/Lifestyle \
  --autoall ~/.local/share/Steam/steamapps/workshop/content/108600/3777237134/mods/AutoAll/42/media/lua/client
```

It builds the package first, then runs every suite, and writes `report.json` in its evidence folder. A run counts only when both `passed` and `sourceStable` are true (`sourceStable` means no source file changed while it ran). Without `--game` it runs the portable lane only (plain Lua 5.1, what CI runs); with `--game` it also reruns the suites inside the game's own Kahlua interpreter, compiles every packaged Lua file with the game's compiler in both its normal and its debug mode (the debug mode allows fewer locals per function, and the game loads every file even for a module that is switched off), and checks the mod against the installed game's Lua. `--lifestyle` and `--autoall` add the suites that read those mods' installed files.

## How tests are written

Build the whole change first, then test from the outside in: behaviour end to end, then integration, then units, adding a test only where it checks something the earlier ones do not. Every expected value comes from the game's code, a measured fact or a number worked out by hand, never from Second Nature's own code. A new test must fail without the change it checks.

Test doubles behave like the game at its boundaries, or they hide real bugs. The lessons that taught this (a dropped item's container is nil, a client's grab moves only the first world object, the game replaces items when it loads them, and others) are kept in the test kits' headers.

## Layout

Suites live under `tests/`, by the part they check (`tests/core`, `tests/autopilot`, `tests/logistics`, `tests/defense`, `tests/map`), with shared game doubles under `tests/support`. The Autopilot suites are still at the top of `tests/` until the module moves (see the [merge status](../architecture/index.md#status-of-the-merge)).

## Defense: the arena and the lab

The Defense suites are in `tests/defense/`. The arena (`tests/defense/arena/`) plays whole fights in a hermetic model of the engine's combat with Defense's own decision code in the loop, and holds every scenario at or above the survival recorded in `baseline.lua` (decisions must not regress): verify runs it under LuaJIT in the portable lane when `luajit` is installed, and in the game's interpreter (one interpreter per worker thread, `tools/KahluaArena.java`) in the native lane. The arena plays the plan as the module makes it (Relevance, slices and their latency, the survival fight or the run while a plan is made: `Arena.SLICED`), so its record is of what ships. `tests/defense/budget.lua` and `frame.lua` measure planning against the per-frame budget on the scene of issue 264, the second through the real controller update, threat picture and tactics with a clock double.

The Rust lab in `tools/lab/` (binary `sn-lab`, run from there with `cargo run --offline -- <command>`) holds what verify does not run: `facts` reads the animation sets, the item scripts and the combat configuration from the installed game into `Core/Safety/Facts/GameFacts.lua` and the arena's `weapons.lua` (`facts --check`, a few seconds, runs in verify's native lane), `calibrate` turns the lab's combat traces into `Measured.lua`, `tune` searches Defense's own weights into `Defense/Tuned.lua`, and `unit`, `arena`, `scenario`, `session` and `replay` drive the pure suites, the arena and real-game sessions (a loopback server and a headless client, pinned to two cores: `SECONDNATURE_CORES`; `SECONDNATURE_GL=software` draws with Mesa on those cores). The lab fixture mods are in `tests/defense/lab-fixtures/`.

## In the real game

Behaviour changes are also checked in a real game with the `stagehand` lab: a loopback session started with `stagehand session --evidence .lab/<name> --mod mods/SecondNature --window 1280x900 --wait-max N`, driven with `stagehand send --evidence .lab/<name> client0 lua|stat|give|tp|status ...`, and stopped with `stagehand stop`. The lab fixture mod in `tests/live/` adds commands for setting up cases. Never run the lab against a personal save.

## Map

The Map specs are in `tests/map/` (the former mod's 64 specs ported with their expected values, plus `install_off` for the switched-off contract and `review_fixes`). Each is one Lua process; `verify` runs every one in the plain lane and, with `--game`, in the game's Kahlua (`MAP_SUITES`, `MAP_TIMEOUTS`, `MAP_PLAIN_ONLY` and `MAP_GAME_SPECS` in `tools/verify.py` say how). A spec starts with `local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")`; a test that needs `io`, `os` or `debug.sethook` skips itself in Kahlua (`T.skip`), and a whole spec that does says so with `T.plain`. `lua5.1 tests/map/run.lua [name]` runs them by hand. `route_display_steps` counts instructions with `debug.sethook` and takes about 12 minutes in the plain lane (its timeout is 30 minutes); the native lane runs its other cases in about a minute.

The source checks for the whole mod (`tools/source_checks.py`: syntax, ASCII, globals created and read, requires, text keys defined and used) and for Map (`tools/map_checks.py`, `tools/worldcalls.py`: boundaries, live objects, privacy, the world calls it may make) run inside `verify` and by hand (`python3 tools/source_checks.py [name]`).

