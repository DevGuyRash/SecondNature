# Changelog

## Unreleased

- Search has one query model behind the field and the filter chips under it: brackets, AND/OR/NOT, fields (`kind:`, `cat:`, `mod:`, `in:`, `is:`, `seen`, `age`, `weight`, `count`), item IDs, and `ALL_OF(...) WITHIN building | container`. Values that are not known count as neither yes nor no, and the results say how many were left out. Results say why they matched when it is not their name. Quoted words no longer allow close spellings.
- Results have tick boxes. Picks stay while you search for other things; one chip under the field says how many there are and how many the results on show leave out, and opens the list. "Pick these" and "Pick all that match" (the whole result, worked out again; nothing is picked if it changed meanwhile). From the list or the map's menu: show them on the map, make a route of them or add them to the route (planned, not started, one undo), save them as a collection, compare items, clear (with a minute to bring them back).
- Saved places have notes, tags, a folder and a floor, and can be hidden from the map; folders can be hidden from **Show on map > Folders**. Search finds them by `tag:`, `folder:` and words in their notes. Picked saved places can be tagged together. Options > Mods exports saved places, routes and collections to a file and imports one, saying first what will be written or added.
- Settings: one list, basic first and advanced after, on the Mod Options page. Search finds a setting by its name or the words that explain it; its menu changes it, puts it back to the default, or keeps it for this world only. New: full atlas (the whole map, reversibly; in multiplayer only where the server makes the map known), text size, contrast, names on the map, most pins, close spellings, results shown, search delay, reroute delay, containers remembered, vehicles remembered, background work, and resetting everything.
- The panel at the bottom left has Explore, Plan and Memory tabs. Memory lists containers that changed since you looked, those that may have restocked, and the nearest, with counts. Also from the map's menu: What I remember.
- Searches can be saved and found again by name; one saved with other mods, another version or language says so.

## 2.1.0

Speed and memory:

- Searching, looking up an item, building cards, the Nearest and Find more menus, routing, loading, and the regular saves are spread over frames. Before, a search could hold up the game for a tenth to half a second, loading 5,000 remembered containers for over two seconds, and a badly chosen `/pattern/` for half a minute. What is written when the game itself saves or closes is still written at once.
- The index takes under a third of the memory it did (164 MiB before and 48 MiB now with sixty mods).
- About 6,000 containers and 150 vehicles that are not yours are remembered; beyond that the ones seen longest ago are let go. Your own are never let go, and buildings stay as searched as they were.
- The map draws long routes and many visited buildings several times faster.
- Changing one stop works out only the legs it affects.

Results that could mislead:

- A building is "Searched" only if it was counted while all of it was loaded. Containers that are no longer there stop counting. Marked by you and worked out are told apart.
- A road you chose that no longer matches the map is kept, shown and no longer silently dropped. A stop that cannot be reached says why.
- "Fewest zombies" no longer prefers places it cannot read.
- Places and streets you have not discovered are not listed or named. (A panel may still say how many more there are.)
- "Could be here" on a building says when only some fixtures hold the item.
- A skipped stop is not shown as reached.
- A container whose contents have not arrived from the server is not recorded after a transfer.
- A restock rule the game does not have counts as unknown instead of off.
- `/pattern/` is a real regular expression. A wrong pattern or filter says so and is not run in part.

Safety of what you keep:

- Files that cannot be read are kept aside and whatever can be read is used, instead of being written over.
- A server reset is recognised by the game's own reset number. **Start this world over** in the options is for one that cannot be.
- Replacing a saved route under another name and removing a saved place or route ask first.
- A part of the mod that keeps failing rests for a minute instead of being off until you restart.
- The log no longer holds the server's folder name.

Correction to 2.0.0 below: only the latest change of each container is kept.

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
