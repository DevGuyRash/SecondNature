# Second Nature (mod ID SecondNature)

One client mod: a shared core and four modules (Autopilot, Logistics, Defense, Map). Start at [docs/index.md](docs/index.md); the rules every change follows are in [docs/architecture/index.md](docs/architecture/index.md#the-rules), and the decisions behind them are in [docs/decisions/index.md](docs/decisions/index.md).

## Working here

- Every piece of logic exists once ([decision 2](docs/decisions/0002-one-source-of-truth.md)). Before writing something, look for it in the [core services](docs/core/index.md); if two modules need it, move it into the core and leave no copy behind.
- Read what the game already knows instead of hard-coding it: items, recipes, tags, skills and names come from the game's own data at run time. Fix a problem generically, never for one item, one weapon, one mod or one scenario.
- The former mods' names are never written into the repository outside the release notes, the research and the checker's own list ([decision 3](docs/decisions/0003-former-names-dropped-no-import.md)). Name the module or core service instead.
- For work spread over frames, measure the busiest step and the total cost with both one oversized record and many ordinary ones. Include validation and finalization in the measurement. A limit on records per step cannot bound the work inside one record.
- Land work as small slices, each on its own branch and worktree cut from `origin/main`, with one review round and the full verify ([decision 5](docs/decisions/0005-work-tracking-and-landing.md), [testing](docs/testing/index.md)). When other agents are working at the same time, never edit their branches or worktrees, and do work that touches the same files one after another.
- Planned work and known bugs are GitHub issues labelled by module. Do not add plans or to-do lists to the docs.
- Ask the author before changing, retiring or redirecting the former mods' Workshop items or repositories, and before anything about server-side NPCs.

For versioned GitHub releases and Steam Workshop publishing, follow [docs/releasing/index.md](docs/releasing/index.md) and [docs/releasing/workshop.md](docs/releasing/workshop.md). No tag, GitHub release or Workshop upload happens until the author signs off.
