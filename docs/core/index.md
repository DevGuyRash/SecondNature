# Core services

The core is everything more than one module needs, written once. It lives in `mods/SecondNature/common/media/lua/client/SecondNature/Core/`, one folder per package. Something used by only one module stays in that module; it moves into the core when a second module needs it. No core file names a module.

The packages are listed in dependency order: a package may use the packages listed before it, never those after it. `tools/verify.py` enforces this order and the rule that modules use only the core.

Each entry gives the service's job, its contract in brief, and the former code it is built from. When the merge picked one implementation over others, the "built from" line names the one kept first.

## Lang: plain Lua helpers

Pure Lua, no game calls, usable everywhere including tests.

| Service | Job | Built from |
|---|---|---|
| `Lang/Safe` | `Safe.call(obj, method, ...)`, `Safe.read(fn, fallback)`, `Safe.try(fn, ...)`: call game methods that may be missing or throw, and get exactly one nil instead of an error; `Safe.invoke(obj, method, ...)` returns `true, results` or `false, message` so `Log.guard`-style callers can log the real exception once (a missing method is `true, nil`) | Autopilot's `read`/`try`/`call` (copied in 26 files), Logistics' `Safe` and its local `call` copies, Defense's `guarded` |
| `Lang/Num` | `Num.of(x, fallback)` turns Java Integers and strings into real Lua numbers (never NaN or infinity); `finite(x, lo, hi)` and `integer(x, lo, hi)` default to ±1e12 (`Num.LIMIT`; a caller that means a Java int passes `Num.INT_MIN`, `Num.INT_MAX`); `clamp`, `round` | Autopilot's `tonumber(tostring(x))` copies (19 files), Logistics' number checks (7 files), Map's `Util.num`/`clamp`/`round` |
| `Lang/Sort` | `Sort.sort(list, less, pause)`: stable merge sort (`pause` is called between moves, for sliced planners); `Sort.job(list, less)` returns `step(units, over)` for the work scheduler (100 moves by default, `over()` is the optional deadline check) giving `finished, done`; a list is valid only once its job has finished, so a job whose comparator throws or that is abandoned leaves the list half merged; `Sort.sortBy(list, key)` (key gives up to three values) | Logistics' `Sort`, Map's `Util.sort`/`sortJob`, Defense's `Order.sort`. Kahlua's `table.sort` is an unstable quicksort that goes quadratic on ordered input, and Defense's test arena needs Kahlua and LuaJIT to order ties alike |
| `Lang/Tables` | `copy` (deep, cycle-safe), `keys`, `sortedKeys` (numbers by value, then text), `count`, `isEmpty`, `list` (Java list or Lua array to a Lua array) | Copies in Autopilot, Logistics and Map |
| `Lang/Text` | `trim`, `split`, `startsWith`, `escapeRich` (false and nil give ""; tooltip and rich-text escaping: only `<`, `>` and newline, as `ISRichTextPanel` reads them), `hexKey` (four hex digits per byte, a `/` every 24 bytes: LootBox's former world folder name) | Logistics' `UIKit.escape`, menu escaping and key escaping; Map's `Util` string helpers |
| `Lang/Geom` | `dist`, `dist2`, `sector(dx, dy, n)` (1..n clockwise from east; n is always given, Defense uses 16 and 12), `compass(fromX, fromY, toX, toY)` (8 points), `bearing(fx, fy, dx, dy)` (ahead, behind, left or right of a facing; nil for a zero facing) | Inline distance code in all four, Defense's and Map's bearings |

## Runtime: modules, hooks, time, work and the log

| Service | Job | Built from |
|---|---|---|
| `Runtime/Log` | One log service. Each module writes its own bounded, rotating set of files under `Zomboid/Lua/SecondNature/log/<module>/`, so a busy module cannot rotate away another's lines. Writes are buffered and flushed in batches. One line per event; trace ids tie an intent to its steps and outcome. `Log.guard(site, fn, ...)` logs a failure once per site and rests a hook that keeps failing; home folders are redacted. Nothing runs at load: boot and main-menu work is logged as soon as a module uses its logger. See [log](#log) below | Autopilot's `Log` (rotation, batching, levels, ring buffer, `change`, heartbeat) and `Snapshot` describers, Logistics' `Log.guard`/`fault`/`intent` and describers, Map's traces, redaction and resting, Defense's decision log and its write-and-read-back folder check |
| `Runtime/Features` | The module registry. `Features.declare(decl)` takes a `Feature.lua` declaration; `Features.boot(opts)` goes through the modules in the fixed order (autopilot, logistics, defense, map, then any other in declaration order), reads each switch from `opts.switch(id)` (default on; the Settings service supplies it), keeps a module off while `opts.conflict(id)` names a former mod that is enabled (`Data/Legacy` supplies it) and logs why once, and calls `install(core)` under `Log.guard` for the rest. `Features.on(id)` answers whether a module is on; `Features.status()` lists each module with its title, state and reason. A module that is off is switched off in `Hooks` before anything of it can register. Boot may run again at the next world: nothing is installed twice, a module turned off has its handlers taken out, and one turned back on gets them back. An install that throws leaves its module off, removes what it had registered and is not retried until the game restarts | new |
| `Runtime/Hooks` | The only way to subscribe to events or wrap game functions. See [hooks](#hooks) below | Logistics' and Map's permanent wrappers, Defense's and Logistics' temporary queue swaps, Autopilot's handler bookkeeping |
| `Runtime/Clock` | `Clock.now()`: real milliseconds that stop while the game is paused and cap a long frame (250 ms); `Clock.every(ms[, wall])` returns a timer whose `:due()` is true once per period (the first call is due at once; `:reset()` restarts the wait; `wall` counts through pauses); `Clock.wall()` wall-clock seconds and `Clock.wallMs()` whole milliseconds, for the few places that need wall time, and for what bounds a step | Logistics' `Clock`, Defense's wall clock (`getTimestampMs() / 1000`), Map's tick clocks |
| `Runtime/Work` | Step jobs under a per-frame budget. A job is a step function called until it returns true: `Work.add(name, step, done, failed, onCancel)` background, `Work.routine(...)` background that recurs and is not logged, `Work.now(key, step, done, failed)` for work the player waits on (a same-key job replaces an unfinished one and the first 3 ms run inside the call), `Work.cancel(key)`, `Work.cancelLike(prefix)`, `Work.busy([key])`, `Work.tick(frontMs, backMs)` once a frame (front jobs first; background only when none waits), `Work.endFrame()` at the end of drawing, `Work.frame`, `Work.finish(step)`, and `Work.slice(every[, ms])`, a step's own clock for slicing a long loop. Jobs are step functions, not coroutines (a Java error inside a Kahlua coroutine corrupts `pcall`): Logistics' `Places.warm` (a coroutine given 4 ms a frame) becomes a step run by `Work.add` and `Work.tick(0, 4)`. A job's end is logged by the `work` logger, a failure as a warning | Map's `Work` and `Util.slice`, Logistics' `Places.warm`, Defense's sliced planner |

### Log

`Log.module(id)` returns the logger of one module (or `"core"`); the same id is always the same logger. Files are `log/<id>/log-1.txt` to `log-5.txt` (4 MiB each, `Log.config.slots` and `slotBytes`) plus `index.txt`, under `Log.config.root`; a new session starts in the slot after the last one, so earlier sessions stay readable until five newer ones push them out. Lines are batched: written at 200 lines, 128K characters or 15 s (checked as lines arrive and by `Log.flushDue()`), at once for a warning or an error, and on `Log.flush()`. Nothing runs at load: the runtime calls `Log.session(text)` when a world starts and `Log.flush()` on save, on disconnect and every minute (through `Hooks`, in a later slice), and a module's lines before that wait in memory for the first flush.

Before a module's first batch is written, the logger writes a token to `check.txt` and reads it back, because the game's writer stays silent when a disk is full. Until that read-back succeeds the batch stays pending, the folder is reported once, and each later flush tries the check again; the newest lines are kept in memory (capped at 400, with a `log.dropped` note) and arrive once the folder works. A disk that fails after the check passed cannot be seen and loses what it swallows.

A line: `12:04:33.218 w9d08:41 autopilot #142 I trip.outbound p=1 trace=i3 need=water`: time, world day and clock, module, sequence, level (`D` detail, `I` event, `W` warn, `E` error), event, `p=<player number>` when the call named a character, `trace=` when one is open, then `key=value` fields. Fields are a map (printed in key order) or an ordered list `{"key", value, ...}`; nil values are skipped, strings with spaces are quoted, tables print one level deep (a dense array as `[a,b]`, anything else as `{k=v}`), and home folders and Steam ids are cut from every key and value (`Log.redact`). One event name may write 60 lines per 10 s; the rest are counted and reported as `log.suppressed` when the window closes (on the next line of that event, or at the next flush). Warnings, errors and trace lines are never suppressed.

Levels: `off` writes no file and prints nothing except warnings and errors, which still reach `console.txt`; `normal` (default) writes events and prints headlines; `detailed` adds details and heartbeats. Only warnings, errors and headlines are printed, prefixed `[SecondNature]`.

Change detection, heartbeats and open traces are kept per character, so two local players do not disturb each other. Every call with such state takes the character last (a player, or `nil` for the module as a whole). A known limit: `Log.session` clears this state, so a trace still open across a session start is not closed and its later lines carry ids that restart at `i1`.

| Call | What it does |
|---|---|
| `logger:event(name, fields, character)`, `:detail(...)`, `:warn(...)`, `:error(...)` | The ordinary line; a line only at the detailed level; warnings and errors are flushed at once. An event with a character joins that character's open trace |
| `logger:headline(name, fields, character)` | An event that is also printed to `console.txt` (job start and stop, alerts), for the lines players attach to bug reports |
| `logger:setLevel(level)` | `"off"`, `"normal"` or `"detailed"` (or 1..3), or a function returning one that is read at every line (a settings page passes its option). `logger:enabled(level)` says whether a line at that level would be written, so callers skip building what only it holds |
| `logger:recent(n, needle, character)` | The last `n` lines of this session, oldest first, for in-game views: the whole module's, or one character's; `needle` keeps lines containing that plain text |
| `logger:path()` | The log file now being written, relative to `Zomboid/Lua` (the window's "current log file") |
| `logger:begin(intent, fields, character)` | Returns a trace: `trace:step(name, fields)`, `trace:finish(outcome, fields)`. Lines carry `trace=i<n>`; a trace begun inside another of the same character names it `parent=`; while a trace is open that character's other lines belong to it |
| `logger:change(name, signature, fields, character)` | Writes only when `signature` differs from the last one for `name`, adding `heldMs` and `evaluations` for the one it replaces. `logger:heartbeat(name, fields, character)` and `heartbeatDue(name, character)`: a detailed line at most every 30 s |
| `Log.guard(site, fn, ...)` | Calls `fn` and returns all its results. A failure returns nothing, is logged once per site and message (then every 100th time; a success lets the same message be logged again) to the logger named by the site's first word (`autopilot.tick` to `autopilot`, otherwise `core`), and ends the traces the call left open. After 8 failures in a row the site rests for 60 s (calls are skipped, `Log.resting(site)` is true) and is then tried once again; one success clears the count. `Log.onRest(site)` is called once per site for the UI to tell the player. `Log.guarded(site, fn)` returns the wrapped function. KnoxAtlas's per-hook timing (`flushPerf`) and the state snapshot on a fault are not carried over |
| `Log.flush()`, `Log.flushDue()`, `Log.session(text)` | Write everything pending; report closed rate windows and write what is due; start a new session (next slot, sequence and `recent` restarted, `text` added to each file's header) |
| `Log.describe.item / container / square / point / where / object / vehicle / action / queue / player / needs / posture / target` | Text for game objects, every getter optional and pcall'd, never throws; a braced result such as `{Base.Axe#42 in=bag:Base.Bag#7}` is one log value. `needs` shows moodle levels (`thirst:0.18/1`), `player` includes needs, load (the container's `getCapacityWeight` first), state and zombies |

### Hooks

`Hooks.on(module, event, fn)` subscribes a guarded handler. `Hooks.wrap(module, owner, name, wrapper)` wraps a game function; `wrapper(nextFn, ...)` receives the next function in the chain and decides whether to call it:

- A wrapper may consume a call by returning without calling `nextFn` (a click on a map pin, an Escape that closed a window). Return values propagate back through the chain.
- If a wrapper throws, the chain logs it once and calls `nextFn` with the same arguments, so a fault never swallows the game's own behaviour. A wrapper rested by `Log.guard` passes straight through.
- `{ outermost = true }` keeps a wrapper outside wrappers other mods add later (the item card must draw over other tooltips); the chain re-checks this on the first tick.
- Asking again for a wrapper already installed (a hook put in at each world start) returns the one there. `Hooks.wrap` installs nothing, quietly, when the module is off or the function does not exist in this build.
- If a wrapper throws after it called `nextFn`, the game's own result stands and the game's function is not run again. An error raised by the game's function itself reaches the caller unchanged.
- `Hooks.wrapClass(module, javaClass, method, wrapper)` patches a Java class's Lua-visible method through its class metatable, with the same rules.
- `Hooks.original(owner, name)` returns the game's own function underneath every wrapper, for code that must time or preview the vanilla behaviour (an environment swap on a wrapped function would reach the wrapper instead).
- `Hooks.swap(owner, name, temp, fn, ...)` replaces a function (or a plain field) only for the length of one `fn(...)` call and always restores it, also when `fn` throws. It returns what `pcall` does: `true` and the results, or `false` and the error. The replacement forwards to the function it replaced by reading `owner[name]` before the swap, as the former code did. Swaps nest.
- `Hooks.off(module)` takes a module's handlers out of their events and makes its wrappers pass straight through; `Hooks.enable(module)` puts the handlers back. `Features.boot` uses them.

Not expressible through this API, so the modules that used them keep them or change them when adopted: swapping a function's environment with `setfenv` (Defense's `previewWith` for `ISInventoryTransferAction.new` and `ISHotbar.equipItem`: once those functions can be wrapped, call `Hooks.original` and run it under `setfenv` instead, which is the reason `Hooks.original` exists); inserting handler classes into the game's container-control handler lists (Logistics' `Matching.lua`); and moving another mod's handler in and out of an event list (Logistics' NeatUI `Keys.onKeyStartPressed` re-dispatch), which needs `Events` directly. Per-instance method wrappers (Logistics' pane methods) and the `before`/`after` post-hooks go through `Hooks.wrap` with the instance as owner. The class-field temporaries (`MAX_ITEMS_IN_STACK_TO_RENDER`) and the several-function replacement while one menu is built (`ObjectMenu.lua`) are nested `Hooks.swap` calls.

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
