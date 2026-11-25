# Working on KnoxAtlas

Principles for anyone, person or agent, changing this mod. [docs/developing.md](docs/developing.md) has the mechanics (modules, engine traps, the log, the lab); [PRD.md](PRD.md) and [docs/approved-scope.md](docs/approved-scope.md) say what to build. The user's own words outrank all three.

## Principles

**The running game is the source of truth.** Read definitions, maps, loot and rules from the engine at run time, and follow its code (decompile it) for any rule it applies. Bundled data goes stale and misses mods; a rule rebuilt by guesswork is wrong in ways no amount of statistics fixes.

**Verify against the engine before relying on it.** A method in the Java docs may not be callable from Lua, synchronised to a client, or mean what its name says. Check with `javap`, the vanilla Lua, or a probe in the lab, and write down what was found.

**Every frame belongs to the game.** Anything that can take more than a couple of milliseconds is a job in steps (`Work`), cheap enough that a step stays under 2 ms on a slow machine. Per-frame work scales with what is on screen, never with what is known. Measure; do not estimate.

**Memory is a budget.** A small Kahlua table costs hundreds of bytes. Data kept in the tens of thousands is stored compactly (as text, shared strings, flat arrays) and expanded only for the question being asked. Everything that grows with play has a limit and a rule for what is let go.

**Unknown is a state, not a default.** Not seen is not empty, partly counted is not complete, unreadable is not safe, a missing option is not zero, a prediction is not an observation. Every claim on screen says which it is, and every gap is shown rather than filled in.

**The player's intent is never silently changed.** A choice that can no longer be honoured is kept and flagged, not dropped or swapped for something close. Irreversible actions ask first; most others can be undone.

**The player's data survives anything.** Write the copy that cannot be trusted first, verify by reading back, keep what cannot be read aside instead of overwriting it, and refuse to write rather than write over history that failed to load.

**Actions live where they apply.** Every action is one entry with the condition under which it makes sense (`ui/Actions.lua`), offered in the right-click menu of the thing it acts on. Nothing stays on screen that the player did not ask for.

**Every interaction is logged from intent to outcome.** Log what was asked, what was decided and why, what changed, and what was withheld and why, with enough state to reproduce it.

**Tests have independent answers.** Expected values come from the request, the engine's code, hand calculation or an independent oracle, never from the code under test. Pure modules are tested outside the game; anything the player sees is exercised in the real game with real input (`tools/lab.py`), in single player and on a dedicated server.

**Claims match evidence.** README, changelog, comments and reports say only what was measured or exercised, and name what was not.

## Anti-patterns

- Shipping a copy of what the engine already holds, or "improving" a rule the engine states.
- Doing a whole search, index, file or list in one call because it was fast on the test data.
- A table per entry for anything large; caching without a limit.
- Turning `nil`, an error or a missing record into a confident answer: empty, zero, safe, done.
- Falling back silently: dropping a constraint, swapping a road, overwriting a damaged file, disabling a feature for good after a passing error.
- Applying a result computed for an older question after the player has moved on.
- Permanent panels, buttons for everything, and options for choices that belong in one task's menu.
- Logs that say "done" without what, why and the state.
- Tests that assert the current output of the code, mocks standing in for the game in behaviour tests, and screenshots as the only evidence.
- Calling something finished because the code exists; stating numbers no one measured.
- Broad side effects on a shared machine: `pkill -f` by pattern, touching the player's own game, saves or folders.
