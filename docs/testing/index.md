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

## In the real game

Behaviour changes are also checked in a real game with the `stagehand` lab: a loopback session started with `stagehand session --evidence .lab/<name> --mod mods/SecondNature --window 1280x900 --wait-max N`, driven with `stagehand send --evidence .lab/<name> client0 lua|stat|give|tp|status ...`, and stopped with `stagehand stop`. The lab fixture mod in `tests/live/` adds commands for setting up cases. Never run the lab against a personal save.
