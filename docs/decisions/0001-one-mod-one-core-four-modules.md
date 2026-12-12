# 1. One mod: one core and four modules

- Status: accepted
- Date: 2026-12-05

## Context

Four client mods by the same author each solved part of the same problem: looking after a survivor, moving items, staying alive near zombies, and knowing the map. Several of them had written the same concerns separately (finding items, moving them, settings, logging, saving, menus, the window kit, zombie awareness, container knowledge), and each needed what the others had built. The author asked for them to become "a singular mod under Second Nature", built so that "these repos can benefit each other" and so that it is "fully scalable and able to be worked with moving forward".

## Decision

Second Nature is one mod (mod ID `SecondNature`, Workshop item 3847462147) made of one shared core and four modules: Autopilot, Logistics, Defense and Map. Modules depend only on the core and never on each other. The core never depends on a module. Each module can be switched off completely. The layers, the rules and the folder layout are in [the architecture](../architecture/index.md).

## Consequences

- Work is organised by what it does (a core service or a module), never by which former mod it came from.
- A feature that needs another module's logic gets it from the core, which means moving that logic into the core first ([decision 2](0002-one-source-of-truth.md)).
- There is one test system and one release line: `tools/verify.py` checks everything, and the merged mod's first release is 1.0.0.
