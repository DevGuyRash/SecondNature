# Changelog

## 2.0.0

Rewritten from scratch. Nothing of 0.1 remains in the mod.

- The map shows one search field. Panels appear for what you select or the route you have, and go away again.
- Every action is in the right-click menu of the thing it acts on, in submenus, and only when it applies: map, buildings, saved places, stops, roads, containers, doors, vehicles, items, minimap, direction strip.
- Items, buildings, loot and roads are read from the running game instead of 40 MB of bundled files. Indexing takes about 1.5 seconds of background time instead of about 20 minutes, and covers mod items and maps.
- Loot chances use the game's own roll, and restocking uses the game's own rule.
- Routing works out junctions from the street map; 99.5% of its road length is one connected network. A route takes a few milliseconds.
- Containers, vehicle cargo, buildings and vehicles are remembered by looking at them. Changes between visits are kept.
- The log records each interaction from intent to outcome, what menus offered and withheld, timed actions and transfers, and the state of the player, containers and vehicles.
- Text loads again: 42.22 reads only `UI.json`, and 0.1 shipped only `UI_EN.txt`.

Saved data from 0.1 is not read.
