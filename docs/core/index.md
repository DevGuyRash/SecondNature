# Core services

The core is everything more than one module needs, written once. It lives in `mods/SecondNature/common/media/lua/client/SecondNature/Core/`, one folder per package. Something used by only one module stays in that module; it moves into the core when a second module needs it. No core file names a module.

The packages are listed in dependency order: a package may use the packages listed before it, never those after it. `tools/verify.py` enforces this order and the rule that modules use only the core.

Each entry gives the service's job, its contract in brief, and the former code it is built from. When the merge picked one implementation over others, the "built from" line names the one kept first.

## Lang: plain Lua helpers

Pure Lua, no game calls, usable everywhere including tests.

| Service | Job | Built from |
|---|---|---|
| `Lang/Safe` | `Safe.call(obj, method, ...)`, `Safe.read(fn, fallback)`, `Safe.try(fn, ...)`: call game methods that may be missing or throw, and get nil instead of an error | Autopilot's `read`/`try`/`call` (copied in 26 files), Logistics' `Safe` and its local `call` copies, Defense's `guarded` |
| `Lang/Num` | `Num.of(x)` turns Java Integers and strings into Lua numbers; `finite`, `integer`, `clamp`, `round` | Autopilot's `tonumber(tostring(x))` copies (19 files), Logistics' number checks (7 files), Map's `Util.num`/`clamp`/`round` |
| `Lang/Sort` | `Sort.sort(list, less)`: stable merge sort; `Sort.job(list, less)` steps it for the work scheduler; `Sort.sortBy(list, key)` | Logistics' `Sort`, Map's `Util.sort`/`sortJob`, Defense's `Order.sort`. Kahlua's `table.sort` is an unstable quicksort that goes quadratic on ordered input, and Defense's test arena needs Kahlua and LuaJIT to order ties alike |
| `Lang/Tables` | `copy`, `keys`, `sortedKeys`, `count`, `isEmpty`, `list` (Java list to Lua) | Copies in Autopilot, Logistics and Map |
| `Lang/Text` | `trim`, `split`, `startsWith`, `escapeRich` (tooltip and rich-text escaping), `hexKey` | Logistics' `UIKit.escape`, menu escaping and key escaping; Map's `Util` string helpers |
| `Lang/Geom` | `dist`, `dist2`, `bearing`, `compass`, `sector` | Inline distance code in all four, Defense's and Map's bearings |

## Runtime: modules, hooks, time, work and the log

| Service | Job | Built from |
|---|---|---|
| `Runtime/Log` | One log service. Each module writes its own bounded, rotating set of files under `Zomboid/Lua/SecondNature/log/<module>/`, so a busy module cannot rotate away another's lines. Writes are buffered and flushed in batches. One line per event; trace ids tie an intent to its steps and outcome. `Log.guard(site, fn, ...)` logs a failure once per site and rests a hook that keeps failing; home folders are redacted. Starts at file load, so boot and main-menu work is logged too | Autopilot's `Log` (rotation, batching), Logistics' `Log.guard`/`fault`, Map's traces, redaction and resting, Defense's decision log |
| `Runtime/Features` | Knows the modules: loads each `Feature.lua`, reads its switch, keeps a module off while its former mod is enabled (the list of former mod ids comes from `Data/Legacy`) and says so once, calls `install`, answers `Features.on(id)` | new |
| `Runtime/Hooks` | The only way to subscribe to events or wrap game functions. See [hooks](#hooks) below | Logistics' and Map's permanent wrappers, Defense's and Logistics' temporary queue swaps, Autopilot's handler bookkeeping |
| `Runtime/Clock` | `Clock.now()`: real milliseconds that stop while the game is paused and cap a long frame; `Clock.every(ms)` timers; `Clock.wall()` for the few places that need wall time | Logistics' `Clock`, Defense's timers, Map's tick clocks |
| `Runtime/Work` | Step jobs under a per-frame budget: `Work.add(name, step)`, `Work.now(key, step)` for work the player waits on, `Work.tick`, `Work.endFrame`. Jobs are step functions, not coroutines (a Java error inside a Kahlua coroutine corrupts `pcall`); a pure planner may still slice itself | Map's `Work`, Logistics' `Places.warm`, Defense's sliced planner |

### Hooks

`Hooks.on(module, event, fn)` subscribes a guarded handler. `Hooks.wrap(module, owner, name, wrapper)` wraps a game function; `wrapper(nextFn, ...)` receives the next function in the chain and decides whether to call it:

- A wrapper may consume a call by returning without calling `nextFn` (a click on a map pin, an Escape that closed a window). Return values propagate back through the chain.
- If a wrapper throws, the chain logs it once and calls `nextFn` with the same arguments, so a fault never swallows the game's own behaviour. A wrapper rested by `Log.guard` passes straight through.
- `{ outermost = true }` keeps a wrapper outside wrappers other mods add later (the item card must draw over other tooltips); the chain re-checks this on the first tick.
- `Hooks.wrapClass(module, javaClass, method, wrapper)` patches a Java class's Lua-visible method through its class metatable, with the same rules.
- `Hooks.original(owner, name)` returns the game's own function underneath every wrapper, for code that must time or preview the vanilla behaviour (an environment swap on a wrapped function would reach the wrapper instead).
- `Hooks.swap(owner, name, temp, fn)` replaces a function only for the length of one call and always restores it.

A switched-off module registers nothing. When a switch is turned off between two worlds of one session, that module's event handlers are removed and its wrappers pass straight through until the game is restarted.

## Data: saving and settings

| Service | Job | Built from |
|---|---|---|
| `Data/Store` | Files under `Zomboid/Lua/SecondNature/`. Each logical file is written as two copies and read back after writing; a checksum or end marker shows a whole copy; a damaged copy is set aside and the other used. The default codec stores tagged Lua values; a module can supply its own row codec and write in steps through `Runtime/Work` (Map stores large row files this way) | Logistics' `Store` (two slots, checksum, read-back), Map's `Store` (stepped rows, set-aside) |
| `Data/Owner` | Two keys. `Owner.world()`: this world on this server (single player: the save plus an id kept in `ModData.getOrCreate("SecondNature")`; on a server: the server's own folder name, plus a generation after a server reset). `Owner.character(character)`: that character within the world. World-wide data (Map's memory of containers and roads) uses the world key; a survivor's own data (Autopilot's loans, Logistics' labels and setups) uses both | Autopilot's `ownerOf` (written twice), Logistics' world and player key, Map's world folder and generations |
| `Data/State` | Per-character saved values: `State.get(owner, key)`, `State.set(owner, key, value)`, keys declared by modules. Values are kept in a client file and mirrored in the character's local mod data, which is never sent to the server (a send replaces the whole table there and can roll back the game's own timers) | Autopilot's `Saved` |
| `Data/Settings` | One Mod Options page, id `SecondNature`: the module switches at the top, then a titled section per module. Option ids are `<module>.<name>`. Every key binding is a keybind option on this page. Code reads values through `Settings.get(id)`, which also honours a session override (`Settings.override(id, value)`, used by the lab and by a module's own world-level settings) | Autopilot's `Options`, Defense's `Options` and overrides, Logistics' preferences and Mod Options, Map's options page |
| `Data/Legacy` | Carries the former mods' data over, once per item, and is the one place their names appear. See [saved data and migration](../data/index.md) | new |

## Body: the character, its control and its actions

| Service | Job | Built from |
|---|---|---|
| `Body/Body` | The character adapter. `Body.of(character)` returns the record every service takes: the character, its player number, whether it is local, its owner keys, its inventory, its loot pane, its square, its action queue. Per-character state hangs off the body, not off globals or player number 0. `Body.fromInput()` is the one documented exception to passing the character in: key and mouse events carry no character, so it resolves the local player who owns the keyboard and mouse | Autopilot's per-player tables, Defense's controllers, Logistics' sessions |
| `Body/Presence` | Is the player at the controls: last input, away, AFK pin, attending a map or menu, acting (aiming, attacking, shoving, running, climbing, in a vehicle, typing, dragging), busy with their own action | Autopilot's `Presence` and `ActionYield.attending`; Logistics' six copies of "the player is acting" (`Act.blocked`, `AutoNeeds.safe`, `AutoPutAway.acting`, `Native.takeoverReason`, `App.onNeedsUpdate`, `GameWindows`); Defense's input and reclaim checks and activity classifier |
| `Body/Control` | One owner of a body at a time. `Control.claim(body, module, priority, reason)`, `Control.release`, `Control.owner(body)`. Only the owner moves the survivor, sets its gait or auto-walk, or clears its queue. Priorities: the player's own input, then Defense, then Autopilot care, then jobs. Another automation mod driving the survivor (Auto All) is an external owner every module yields to. `SecondNature.status(character)` reads it | Defense's take and give back, Autopilot's queue ownership, movement flags and `Coexist` |
| `Body/Actions` | Queues actions for a module and knows whose each queued action is: `Actions.queue(body, module, action)`, `own`, `foreign`, `busy`, `clearOwn`, `captured(fn)` (take the actions a game routine would queue, through `Hooks.swap`), `seconds(action)` (how long it takes, previewed on the original game functions), `sharedActions()` (true when the server lists the mod, so the server-checked actions in `media/lua/shared/SecondNature/` can be used) | Autopilot's `ownAction`/`ownBatch`/`ActionYield`, Logistics' `Act`/`Native`/`Flow`, Defense's `Motor` queue and timing helpers |

## World: places, buildings and memory

| Service | Job | Built from |
|---|---|---|
| `World/Places` | Rooms, floors and buildings around a character, the place graph through doors and stairs, the exploration frontier | Logistics' `Places` (Autopilot ran a port of it) |
| `World/Buildings` | Every building and room in the map's metadata, loaded or not; regions | Map's `World` |
| `World/Access` | Doors, windows and entries around a character, read live: open, locked, broken, climbable | Defense's entries and shut-in checks, Autopilot's door walking; Map keeps its own record of ways in it has seen |
| `World/Vehicles` | Vehicles near a character, door and seat handling | Autopilot's `Outdoors` vehicles, Logistics' vehicle operation, Defense's car steps |
| `World/Memory` | Records about containers: what was in them, labels on them, empty verdicts, bins. Every record carries its provenance: `seen` (the character looked inside), `user` (the player set it), `hint` (an inference for this session). Each consumer chooses which provenance it accepts: Map persists and searches only `seen` records; Autopilot's supply trips use hints too | Map's `Memory`, Logistics' labels and remembered bins, Autopilot's `ScoutMemory` (session hints) |

## Items: finding and moving things

| Service | Job | Built from |
|---|---|---|
| `Items/Wants` | Named item predicates and families (`book:<skill>`, `rounds:<type>`) every search takes | Autopilot's `Wants` |
| `Items/ContainerKey` | One identity for a container that survives unloading: bag, vehicle part, world fixture, floor, corpse. `Data/Legacy` keeps the former key grammars readable and re-keys a record when a live container resolves its old key unambiguously | Logistics' container keys, Autopilot's storage suffix, Map's container key |
| `Items/Find` | Searches carried bags, the floor, containers, vehicles and corpses in a scope (reach, room, floor, building, area, from `World/Places`) with item and container budgets, nearest first; tells unknown containers from empty ones | Autopilot's `Supplies`/`Nearby`/`Fetch`, Logistics' `World` scans and `Items`, Defense's weapon sources |
| `Items/Capacity` | Does it fit, carry factor of equipped and attached items, room in bags, heavy-load rules | Autopilot's `Carry`, Logistics' `World:carry*`/`Jobs:admits`, Defense's organize checks |
| `Items/Transfer` | Inventory transfers and pick-ups the way the game wants them in single player and on a server (a client's grab moves only the first world object) | Autopilot's `Supplies.transfer`/`Fetch.queue`, Logistics' `Native` transfer, Defense's pickup |
| `Items/Watch` | What did my action make: the item a transfer, craft, pour or open produced, by comparing what was there before and after | Logistics' `Items.watch`, Autopilot's craft result detection |
| `Items/Loans` | Take something, use it, put it back: loan records saved per character, rebuilt after a load and returned even after an interruption. An item that keeps its identity (staged personal gear) is matched by its exact id and type; an item the game replaces or an action consumes and remakes is matched by what it is | Autopilot's `Receipt` and loans, Logistics' gear `Recovery` and vessel borrowing |
| `Items/Recipes` | Reads the game's recipes: inputs, outputs, tools, skills | Autopilot's `CraftKit` recipe reader, Map's `Recipes` |

## Safety: zombies and the ladder

| Service | Job | Built from |
|---|---|---|
| `Safety/Threat` | The one zombie picture per body, refreshed on a short interval: every zombie the client knows, with position, class, activity, pursuit, sight and hearing, time to contact, whether the character has seen it, and an overall level from calm to critical | Defense's `Sense` and `Threat` |
| `Safety/Danger` | Simple answers for jobs: `Danger.read(body)` is clear, wary or engaged with a reason; `Danger.quietFor(body)` | Autopilot's `Danger` and outdoor quiet memory, Logistics' zombie checks in `AutoPutAway` and `AutoNeeds` |
| `Safety/Ladder` | What to do when danger comes while the player is away: an ordered list of rungs modules register (pause, hide, fight or flee, log off), the countdown and the note left for the player | Autopilot's `Shelter` |

## UI: one look, one kit

| Service | Job | Built from |
|---|---|---|
| `UI/Theme` | One palette, fonts, sizes, text measure, wrap and fit caches, icon textures, translated text (`Theme.t(id)` reads `UI_SecondNature_<id>`) | Autopilot's `Theme`, Logistics' `UIKit` colours, Map's `Theme`, Defense's HUD palette |
| `UI/Kit` | Widgets: buttons, toggles, cards, tabs, one scrolling row list, text entry, dialogs (ask, confirm, choose), and the window shell | Autopilot's `Rows` and `Window`, Logistics' `UIKit`, Map's `Rows`, `Chips`, `Ask` |
| `UI/Menu` | Context-menu builder: entries declared as data (`label`, `icon`, `when`, `run`, `children`), every option with an icon, no two options in one menu or submenu sharing an icon, entries hidden rather than disabled when they do not apply | Logistics' `Menus` builder, Map's `Actions` entry model, Autopilot's `MenuIcons` rule |
| `UI/Toast` | Bottom-centre cards when something finishes or stops | Autopilot's and Logistics' identical `CompletionHUD` |
| `UI/Tooltip` | The item card that stands in for the game's tooltip, with sections modules register (Autopilot registers the food section) | Logistics' item card, Autopilot's food tooltip |
| `UI/Hud` | The draggable, dockable HUD frame per local player that HUD pieces live in | Autopilot's HUD panel; used by Autopilot's vitals and body figure, Defense's status line and ring, Map's trip strip |
| `UI/Marker` | World markers and "show me" highlights | Logistics' homing point, Defense's grid-square markers |
