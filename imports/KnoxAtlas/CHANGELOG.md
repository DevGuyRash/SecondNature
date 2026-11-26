# Changelog

## 2.2.0

- Search has one query model behind the field and the filter chips under it: brackets, AND/OR/NOT, fields (`kind:`, `cat:`, `mod:`, `in:`, `is:`, `seen`, `age`, `weight`, `count`), item IDs, and `ALL_OF(...) WITHIN building | container`. Values that are not known count as neither yes nor no, and the results say how many were left out. Results say why they matched when it is not their name. Quoted words no longer allow close spellings.
- Everything the query language can say can also be clicked. **+ Filter** under the field adds a kind, category, mod, source, folder, tag, room, age, weight, count or distance along the route (presets, a range such as `1-5`, under or over), words, close spellings, a phrase to leave out, a pattern, any field with a comparison, whether a value is known, and "all of these in one building or container". Each condition's chip opens a menu: remove it, leave it out instead, make it either this or the one before, keep it together with the one before, take a group apart, change a number or a range. Clicking writes the same text into the field that typing would, so the two always agree. Values with spaces or punctuation are written in quotes (`mod:"brita_2",authenticz`). A chip's menu does nothing once the field says something else, and says so.
- Coordinates: type `10835, 10144` (or `x:10835 y:10144 z:1`) in the search to show that spot on the map or save it as a place. The map's menu shows where you clicked and has **Find coordinates...** and **Waypoint at coordinates...**.
- A search typed wholly in brackets, such as `(kind:item axe)`, keeps its kind: only items are looked at, and the + Filter menu shows it ticked and takes it out where it is.
- Results have tick boxes. Picks stay while you search for other things; one chip under the field says how many there are and how many the results on show leave out, and opens the list. "Pick these" and "Pick all that match" (the whole result, worked out again; nothing is picked if it changed meanwhile). From the list or the map's menu: show them on the map, make a route of them or add them to the route (planned, not started, one undo), save them as a collection, compare items, clear (with a minute to bring them back).
- Saved places have notes, tags, a folder and a floor, and can be hidden from the map; folders can be hidden from **Show on map > Folders**. Search finds them by `tag:`, `folder:` and words in their notes. Picked saved places can be tagged together. Options > Mods exports saved places, routes and collections to a file and imports one, saying first what will be written or added.
- Settings: one list, basic first and advanced after, on the Mod Options page. Search finds a setting by its name or the words that explain it; its menu changes it, puts it back to the default, or keeps it for this world only. New: full atlas (the whole map, reversibly; in multiplayer only where the server makes the map known), text size, contrast, names on the map, most pins, close spellings, results shown, search delay, reroute delay, containers remembered, vehicles remembered, background work, and resetting everything.
- The panel at the bottom left has Explore, Plan and Memory tabs. Memory lists containers that changed since you looked, those that may have restocked, and the nearest, with counts. Also from the map's menu: What I remember.
- Searches can be saved and found again by name; one saved with other mods, another version or language says so.
- Snapshot packs: other mods can carry places others have listed (docs/packs.md). Each pack is taken whole or not at all; the last good copy is kept with the world and used, marked stale, when a pack breaks. Places several packs share a key for are one, each field from the source you put first, with disagreements shown and copies of one upstream counted once. Search for `kind:source` to see each source, what it holds and why, and to turn it off, put it first for names, categories or positions, or read every pack again. No real pack ships with KnoxAtlas.
- Stops can be kept in their place, be optional (skip them all at once), come only after another stop, have a floor, and have a place to leave the vehicle (from the map's menu). **Come back at the end** adds a last stop where the trip starts. Moves, reverse and Shorter order never break these, and say so when they would.
- Roads: drive a stretch one way, prefer it, avoid it if possible, or never drive it. A chosen road that roads you never drive cut off is shown with the ways out, for you to pick.
- Objectives: balanced (half time, half distance) and least fuel (the shortest way, which is what fuel per tile amounts to). No-go circles from the map's menu: never entered, or avoided if possible.
- Shorter order is worked out in the background a little at a time (100 stops no longer hold up a frame) and dropped if the route changes meanwhile. Shorter order, Reverse and Detour to here are worked out first and shown as before and after; nothing changes until you say so, and not at all if the route changed meanwhile. Redo. A stop's leg, or every leg from it on, can be worked out again on its own.
- A stop can have a planned stay (5 to 60 minutes); the route says the time at stops apart from the time on the road. A stop whose floor is known is reached only on that floor (ground floor included); one whose floor is not known, on any. A stop reached without passing the road chosen for it says so. The last five plans replaced or cleared are kept: **Route > Recent plans** brings one back.
- Undoing a restored recent plan puts it back in the list, and redo takes it out again; no other recent plan is pushed out. Applying a preview keeps the stops reached and roads driven meanwhile, and a road driven after applying one is ticked off.
- The map draws long routes far faster: dashes get longer when many are on screen, and the route is drawn again from what was worked out while the view and route stay the same. Measured in the lab (software rendering) with 100 stops through undiscovered country: the map layer took about 15.5 ms a frame before and 3.4 to 4.6 ms after; with the stops in a good order, 5.3 ms before and 3.1 to 4.1 ms after (about 2 ms of that is the pins and the rest of the layer).
- Saved routes are plans: starting one starts a new trip, or takes up the last trip on it, or starts from a chosen stop. Rename, duplicate and tag them.
- While following a route the map stays on you until you drag it (Follow me again brings it back) and zooms out with speed. The route panel shows the expected time and, when the vehicle is moving steadily, the time at that speed; after five driven legs, how far off such times have been. `along<200` finds places within 200 m of the route still to go.
- Memory: a journal of changes found between visits, each said as having happened between the two visits, kept as long as you choose. Reminders at any place, due in 1, 3 or 7 days.
- A source whose pack is no longer installed can have what is kept of it forgotten (it asks first). Search has a `floor` field for saved and listed places; a listed place with no floor given counts as not known.
- Containers you looted say what comparable revisits found: not enough yet, likely, rarely or mixed. A percentage appears only after 100 revisits across 20 buildings and 5 days, with forecasts that beat a coin toss. The revisit text gives the score of those forecasts (Brier, lower is better) next to the score of a coin toss, and how many forecasts like the one shown came true. This is about revisits, not a claim that the game restocked anything.
- Vehicles: fuel per tile is learned per vehicle, trailer and heavy load, only from driving (refills and fuel gone while parked are left out), with a low and high end for the range. Places where you keep leaving the planned way are offered as roads to avoid; nothing changes by itself.
- Order rules are kept everywhere: the way back stays last, a saved route whose order only held because a stop was reached is put right when started (and says so), and two stops can no longer each come after the other. Found by seeded random journeys in the game (lab/explore.lua).
- Fixed: the full atlas did not apply to a map opened after turning it on, and its pins did not go when it was turned off; a hand-edited Mod Options file could stop background work; resetting a world's setting changed every world.
- Speed: saved places and the journal, revisits and travel statistics load in steps; search looks at saved places and the rest a few dozen at a time; the loot index is built in smaller steps; remembered revisit pairs past the limit are let go oldest first, a pair at a time.
- docs/traceability.md gives every PRD requirement a status and its evidence; docs/capabilities.json records the feasibility gates.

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
