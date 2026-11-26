# KnoxAtlas

Find any item or kind of place on Project Zomboid's map, plan and follow a route to it, and remember what you saw in every container. Client-side Lua for Build 42.22. Nothing is added to your screen until you ask for it.

## Using it

Everything starts from things you already do.

| You do this | You get |
|---|---|
| Open the map and type in the field at the top (or Ctrl+F) | Items, kinds of places, streets, saved places, your vehicles. Pick an item to see where you have seen one, and where one could be, nearest and likeliest first |
| Right-click the map | Only what applies to the thing under the cursor: go there, add a stop, what could be in that building, road choices while you have a route, the nearest of sixteen kinds of place, saved routes, map layers |
| Right-click a saved place | Rename, a note, tags, a folder, its floor, hiding it from the map, its icon and colour. Search finds saved places by `tag:`, `folder:` and words in the note. Options > Mods exports them (with routes and collections) to `Zomboid/Lua/KnoxAtlas/export.txt` and imports `import.txt` |
| Right-click an item | **Find more**: the nearest ones you have seen, the likeliest places, or all of them on the map |
| Right-click a container you have looked into | What was in it and when, what changed since the last visit, and when it can restock. Marking it as yours stops treating it as loot |
| Right-click the door of a building you have entered | How much of it is searched, and marking it done. "Of at least" means not all of it was loaded when it was counted |
| Right-click your vehicle | Keeping track of where it is and what is in it |
| Follow a route | One strip above the hotbar or dashboard with the next turn. Right-click it for options, drag it anywhere. The map follows you until you drag it and zooms out with speed |
| Right-click a stop in the route panel | Keep it in its place, make it optional, only after another stop, its floor (a stop with a floor is reached only on it; "Any floor" when it is not known), a planned stay (5 to 60 minutes, said apart from the time on the road), work out its leg again. Right-click the map for a place to leave the vehicle, no-go areas, a detour or a reminder. **More > Recent plans** brings back one of the last five plans you replaced or cleared |
| Right-click a saved route | Start a new trip on it, take up the last one, start from a stop, rename, duplicate, tag |
| Search `kind:source` | Places listed by snapshot packs from other mods: what each holds, its licence, and which comes first (docs/packs.md) |

Search understands words (all must match), `"exact words"`, `a | b`, `-word`, brackets, small typos, item IDs such as `base.axe`, regular expressions such as `/^(wood|hand) axe$/`, and fields: `kind:` (item, place, street, saved, vehicle, route), `cat:`, `mod:`, `in:` (spawns in a kind of room), `is:seen`, `is:saved`, and numbers such as `seen>2`, `age<48` (hours since you last saw one; `2d` works too) and `weight<1`. `field:?` finds those with no value for it and `has:field` those with one; something with no value never counts as a yes or a no, and the results say how many were left out. `ALL_OF(nails, cat:tool) WITHIN building` lists buildings where something of every part could be or was seen (a part is everything it matches); `WITHIN container` lists remembered containers and kinds of container. Tick results to pick them; picks stay while you search for other things, and the chip under the field opens them: show them on the map, make a route of them, save them as a collection (found again by name), or compare items. Searches can be saved too. Everything can also be done by clicking: under the field, every condition in use is a chip whose menu removes it, leaves it out instead, joins it to the one before as either/or, keeps it together with the one before, takes a group apart, or changes its number or range; **+ Filter** (shown even on an empty field) offers every field and comparison, ranges, known or not known, exact words, leaving out a phrase, patterns, and all of these in one building or container. Suggested values with counts are chips too. Clicks and typing edit the same text. Typing coordinates (`10835, 10144`, or `x:10835 y:10144 z:1`) gives a point to show, go to, add as a stop or save; the map's right-click menu shows the coordinates under the cursor and offers **Find coordinates...** and **Waypoint at coordinates...**. Results say why they matched when it is not their name (an ID, a close spelling, a pattern). Quoted words must match as written: no close spellings. Searches follow the map's own fog until you choose **Show on map > Places you haven't discovered**: places and streets you have not discovered are not listed or named, though a panel may say how many more there are. A route may still use roads you have not discovered; those parts are drawn as a dashed straight line and their streets are not named. Settings are under Options > Mods (basic first, advanced after); searching for a setting's name on the map finds it too, where it can be reset or kept for one world only. **Full atlas** shows the whole map without changing what you have explored. The panel at the bottom left has Explore, Plan and Memory tabs; Memory lists what changed since you looked and what may have restocked.

On a server, add `KnoxAtlas` to the mod list. All code runs on the client and nothing is sent anywhere. Saved data is in `Zomboid/Lua/KnoxAtlas/<world>/`; a file that cannot be read is kept beside it as `.damaged`. About 6,000 containers are remembered, those looked into most recently, and always the ones you marked as yours or left out of search.

A log of what you do with the mod and what came of it is written to `Zomboid/Logs`, in full unless you choose less under Options > Mods. It stays on your computer. It holds positions and item names but not the server's address.

## What the words mean

- **Seen by you** is what was really in a container when you last looked.
- **Could be here** comes from the loot tables your game is running, mods and sandbox settings included. Common, Likely, Possible, Rare and Very rare are the chance per container of that kind, leaving out the small bonus for crowded areas. "Only in some" means it depends on the exact fixture or area, which is not known until you are there. They are never a promise that something is there now.
- **Listed** places come from snapshot packs other people made. They are their word, not what you saw; where packs disagree the menu says so.
- **Revisits** say what coming back to containers like this one found before. Words until there is enough evidence; never a claim about what is there now.
- **May have restocked** means the game's own restock rule allows it. The refill is still a roll, and a multiplayer client is not told everything the rule needs.
- Roads and junctions come from the game's street map. Blocked roads, wrecks and gates are not known. The street map has no heights, so a road passing over another counts as a junction. "Fewest zombies" uses the population baked into the map, not live zombies. "Shorter order" goes by straight-line distances and is not a proven best; it is worked out in the background and shown before anything changes.

## Developing

Requires Python 3.10, Lua 5.1 and, for anything in-game, an installed copy of the game.

```sh
python3 tools/check.py --game ~/.local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid
python3 tools/build.py
```

[docs/developing.md](docs/developing.md) covers how the mod is put together, the log, and driving a disposable game (including a private dedicated server) from the command line. [PRD.md](PRD.md) and [docs/approved-scope.md](docs/approved-scope.md) are the original specification and the decisions made on it; [docs/prd-plan.md](docs/prd-plan.md) lists what is still to be built, in order. [AGENTS.md](AGENTS.md) holds the principles for changing the mod.
