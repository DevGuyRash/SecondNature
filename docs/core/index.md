# Core services

The core is everything more than one feature needs, written once. It lives in `mods/SecondNature/common/media/lua/client/SecondNature/Core/`, one folder per package. A package depends only on the packages listed before it on this page. No core file names a feature.

Each entry gives the service's job, its contract in brief, and the former code it is built from. When the merge picked one implementation over others, the "built from" line names the one kept first.

## Lang: plain Lua helpers

Pure Lua, no game calls, usable everywhere including tests.

| Service | Job | Built from |
|---|---|---|
| `Lang/Safe` | `Safe.call(obj, method, ...)`, `Safe.read(fn, fallback)`, `Safe.try(fn, ...)`: call game methods that may be missing or throw, return nil instead of failing | Autopilot's `read`/`try`/`call` (copied in 26 files), Logistics' `Safe`, Map's probes |
| `Lang/Num` | `Num.of(x)` turns Java Integers and strings into Lua numbers; `finite`, `integer`, `clamp`, `round` | Copies of `tonumber(tostring(x))` and number checks in all four |
| `Lang/Sort` | `Sort.sort(list, less)`: stable merge sort; `Sort.job(list, less)` steps it for the work scheduler; `Sort.sortBy(list, key)` | Logistics' `Sort`, Map's `Util.sort`/`sortJob`, Defense's `Order.sort`. Kahlua's `table.sort` is a quadratic, unstable quicksort on ordered input, and Defense's test arena needs Kahlua and LuaJIT to order ties alike |
| `Lang/Tables` | `copy`, `keys`, `sortedKeys`, `count`, `isEmpty`, `list` (Java list to Lua) | Copies in all four |
| `Lang/Text` | `trim`, `split`, `startsWith`, `escapeRich` (tooltip and rich-text escaping), `hexKey` | Logistics' `UIKit.escape`, Menus escaping, App key escaping; Map's `Util` |
| `Lang/Json` | `encode` (sorted keys, stepped encoder), `decode` | Map's `Json` |
| `Lang/Regex` | non-backtracking regex with a step limit | Map's `Regex` |
| `Lang/Random` | own Park-Miller generator, so the game's random sequence is not disturbed | Map's `Util.random` |
| `Lang/Geom` | `dist`, `dist2`, `bearing`, `compass`, `sector`, `project` | Inline distance code in all four, Defense's bearings |

## Runtime: features, hooks, time and the log

| Service | Job | Built from |
|---|---|---|
| `Runtime/Features` | Loads each `Feature.lua`, reads its switch, refuses a feature whose former mod is also enabled (and says so once), calls `install` in order, answers `Features.on(id)` | new |
| `Runtime/Hooks` | The only way to subscribe to events or wrap game functions. `Hooks.on(feature, event, fn)`; `Hooks.wrap(feature, owner, name, wrapper)` keeps one chain per game function, so several features wrapping the same function compose in a fixed order instead of replacing each other; `Hooks.swap(owner, name, temp, fn)` for a temporary replacement inside one call. Every handler runs guarded through `Log.guard`. A switched-off feature registers nothing | Logistics' and Map's permanent wrappers, Defense's and Logistics' temporary queue swaps, Autopilot's handler bookkeeping |
| `Runtime/Clock` | `Clock.now()` real milliseconds that stop while the game is paused and cap long frames; game time and its wording; `Clock.every(ms)` timers | Logistics' `Clock`, Autopilot's `Clock`, Defense's wall-clock timers |
| `Runtime/Work` | Step jobs under a per-frame budget: `Work.add(name, step)`, `Work.now(key, step)` for work the player waits on, `Work.tick`, `Work.endFrame`. Jobs are step functions, not coroutines (a Java error inside a Kahlua coroutine corrupts `pcall`); pure planners may still slice themselves | Map's `Work`, Logistics' `Places.warm`, Defense's sliced planner |
| `Runtime/Log` | One log for the whole mod: buffered, bounded and rotating (five slots of 4 MiB under `Zomboid/Lua/SecondNature/log/`), writes in batches, one line per event with a feature channel, trace ids for intent, step and outcome, `Log.guard(site, fn, ...)` that logs a failure once and rests a hook that keeps failing, home-folder redaction | Autopilot's `Log` (rotation, batching), Logistics' `Log.guard`/`fault`, Map's traces and redaction, Defense's decision log |

## Data: saving and settings

| Service | Job | Built from |
|---|---|---|
| `Data/Store` | Files under `Zomboid/Lua/SecondNature/`. Each logical file is written as two copies, read back after writing, with a checksum; a damaged copy is set aside and the other used. Codecs: tagged values (the default) and JSON lines (for large row files, written and read in steps) | Logistics' `Store` (two slots, checksum, read-back), Map's `Store` (stepped rows, set-aside, format guard) |
| `Data/Owner` | One key for "this character in this world on this server", used by every per-character file | Autopilot's `ownerOf` (written twice), Logistics' world key, Map's world folder |
| `Data/State` | Per-character saved values: `State.get(body, key)`, `State.set(body, key, value)`, keys declared by features. Never sends a character's mod data to the server (a send replaces the whole table there and can roll back the game's own timers) | Autopilot's `Saved` |
| `Data/Settings` | One Mod Options page, id `SecondNature`, with a section per feature and the feature switches at the top. Values are looked up in four layers: session, world, page, default. Option ids are `<feature>.<name>`. Profiles save and load a set of values | Autopilot's `Options`, Map's layered `Options` and profiles, Logistics' preferences, Defense's `Options` |
| `Data/Keys` | Key bindings, in one `[SecondNature]` section of the game's key settings | Autopilot's, Logistics' and Defense's keybinds, Map's search key |
| `Data/Legacy` | Runs once per item on first load: copies each former mod's files, mod data, Mod Options values and key bindings into the new names, then records that it ran. Never deletes the old copies. The table of names is in [saved data and migration](../data/index.md) | new |

## Body: the character, its control and its actions

| Service | Job | Built from |
|---|---|---|
| `Body/Body` | The character adapter. `Body.of(character)` returns the record every service takes: the character, its player number, whether it is local, its inventory, its loot pane, its square, its action queue. Per-character state hangs off the body, not off globals or player number 0 | Autopilot's per-player tables, Defense's controllers, Logistics' sessions |
| `Body/Control` | One owner of a body at a time. `Control.claim(body, feature, priority, reason)`, `Control.release`, `Control.owner(body)`. Only the owner moves the survivor, sets its gait or auto-walk, or clears its queue. Priorities: player input, then Defense, then Autopilot care, then jobs. `SecondNature.status(character)` reads it | Defense's take and give back, Autopilot's queue ownership and movement flags |
| `Body/Actions` | Queues actions on behalf of a feature and knows which queued actions are whose: `Actions.queue(body, feature, action)`, `own`, `foreign`, `busy`, `clearOwn`, `captured(fn)` (take the actions a game routine would queue), `seconds(action)` (how long it takes), `sharedActions()` | Autopilot's `ownAction`/`ownBatch`/`ActionYield`, Logistics' `Act`/`Native`/`Flow`, Defense's `Motor` timing helpers |
| `Body/Presence` | Is the player at the controls: last input, away, AFK pin, "attending" a map or menu, busy with their own action | Autopilot's `Presence`, `ActionYield.attending`; Logistics' six copies of "the player is acting" checks; Defense's input and reclaim checks |

## UI: one look, one kit

| Service | Job | Built from |
|---|---|---|
| `UI/Theme` | One palette, fonts, sizes, text measure, wrap and fit caches, icon textures, translated text (`Theme.t(id)` reads `UI_SecondNature_<id>`) | Autopilot's `Theme`, Logistics' `UIKit` colours, Map's `Theme`, Defense's HUD palette |
| `UI/Kit` | Widgets: buttons, toggles, cards, tabs, one scrolling row list, text entry, dialogs (ask, confirm, choose), and the window shell | Autopilot's `Rows` and `Window`, Logistics' `UIKit`, Map's `Rows`, `Chips`, `Ask` |
| `UI/Menu` | Context-menu builder: entries declared as data (`label`, `icon`, `when`, `run`, `children`), one submenu per feature where it helps, every option with an icon, no two options in one menu sharing an icon, entries hidden rather than disabled when they do not apply | Logistics' `Menus` builder, Map's `Actions` entry model, Autopilot's `MenuIcons` rule |
| `UI/Toast` | Bottom-centre cards when something finishes or stops | Autopilot's and Logistics' identical `CompletionHUD` |
| `UI/Tooltip` | The item card that stands in for the game's tooltip, with sections features register (Autopilot registers the food section) | Logistics' item card, Autopilot's food tooltip |
| `UI/Hud` | The draggable, dockable HUD frame per local player that HUD pieces live in | Autopilot's HUD panel; used by Autopilot's vitals and body figure, Defense's status line, Map's trip strip |
| `UI/Marker` | World markers and "show me" highlights | Logistics' homing point, Defense's grid-square markers |

## Items: finding and moving things

| Service | Job | Built from |
|---|---|---|
| `Items/Wants` | Named item predicates and families (`book:<skill>`, `rounds:<type>`) every search takes | Autopilot's `Wants` |
| `Items/Find` | Searches carried bags, the floor, containers, vehicles and corpses in a scope (reach, room, floor, building, area) with item and container budgets, nearest first; tells unknown containers from empty ones | Autopilot's `Supplies`/`Nearby`/`Fetch`, Logistics' `World` scans and `Items`, Defense's weapon sources |
| `Items/ContainerKey` | One identity for a container that survives unloading: bag, vehicle part, world fixture, floor, corpse | Logistics' container keys, Autopilot's storage suffix, Map's container key |
| `Items/Capacity` | Does it fit, carry factor of equipped and attached items, room in bags, heavy-load rules | Autopilot's `Carry`, Logistics' `World:carry*`/`Jobs:admits`, Defense's organize checks |
| `Items/Transfer` | Inventory transfers and pick-ups the way the game wants them in single player and on a server (a client's grab moves only the first world object) | Autopilot's `Supplies.transfer`/`Fetch.queue`, Logistics' `Native` transfer, Defense's pickup |
| `Items/Loans` | Take something, use it, put it back: loan records saved per character, rebuilt after a load, items tracked by what they are rather than by id (the game replaces items when it loads or ejects them), returned even after an interruption | Autopilot's `Receipt` and loans, Logistics' gear `Recovery`, its vessel borrowing |
| `Items/Watch` | What did my action make: the item a transfer, craft or pour produced | Logistics' `Items.watch` |

## World: places, buildings and memory

| Service | Job | Built from |
|---|---|---|
| `World/Places` | Rooms, floors and buildings around a character, the place graph through doors and stairs, exploration frontier | Logistics' `Places` (Autopilot ran a port of it) |
| `World/Buildings` | Every building and room in the map's metadata, loaded or not; regions | Map's `World` |
| `World/Access` | Doors, windows and entries: open, locked, broken, last seen | Map's `Access`, Defense's entries and shut-in checks, Autopilot's door ledger |
| `World/Vehicles` | Vehicles near a character, where a car was left, door and seat handling | Autopilot's `Outdoors` vehicles, Logistics' remembered vehicle, Map's `Vehicles` |
| `World/Memory` | What the character saw in which container and when, labels on containers, empty verdicts, remembered bins; persisted per world | Map's `Memory`, Logistics' labels and bins, Autopilot's `ScoutMemory` |

## Safety: zombies and the ladder

| Service | Job | Built from |
|---|---|---|
| `Safety/Threat` | The one zombie picture per body, refreshed on a short interval: every zombie's position, class, activity, pursuit, sight and hearing, time to contact, and an overall level from calm to critical | Defense's `Sense` and `Threat` |
| `Safety/Danger` | Simple answers for jobs: `Danger.read(body)` is clear, wary or engaged with a reason; `Danger.quietFor(body)` | Autopilot's `Danger`, Logistics' two danger checks, Autopilot's outdoor quiet memory |
| `Safety/Ladder` | What to do when danger comes while the player is away: an ordered list of rungs features register (pause, hide, fight or flee, log off), the countdown and the note left for the player | Autopilot's `Shelter` |
| `Safety/Sightings` | Zombie sightings aged over time as area evidence | Map's `Sightings`, fed by the threat picture |
