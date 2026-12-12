# Second Nature documentation

Second Nature is one Project Zomboid Build 42 client mod: a shared core and four modules (Autopilot, Logistics, Defense, Map) that a player can switch on or off. Start with the architecture, then go to the part you are working on.

- [Architecture](architecture/index.md): layers, rules, folder layout, load order, how the modules share the core, and the merge status.
- [Decisions](decisions/index.md): the decisions that shape the mod, with their context and consequences.
- [Core services](core/index.md): every shared service, its contract and where it came from.
- [Modules](modules/index.md)
  - [Autopilot](modules/autopilot/index.md): needs care, training, the window and HUD, rejoin.
  - [Logistics](modules/logistics/index.md): loot runs, storage, the item card, pouring.
  - [Defense](modules/defense/index.md): fight or flee.
  - [Map](modules/map/index.md): map search, memory, routes and trips.
- [Saved data](data/index.md): what is saved where, and how its shapes are versioned.
- [Testing](testing/index.md): the one verify command and the real-game lab.
- [Releasing](releasing/index.md): versions, GitHub releases and [Workshop publishing](releasing/workshop.md).
- [Release notes](releases/index.md)
- [Research](research/index.md): the game's rules and earlier design studies.

Planned work and known bugs are [GitHub issues](https://github.com/DevGuyRash/SecondNature/issues), labelled by module.
