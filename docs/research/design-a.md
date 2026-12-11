# Design A: one activity registry for Second Nature's training and chores

Designer A, design only. Nothing here was run in game. Paths are under `mods/SecondNature/common/media/lua/client/AutoMindful/` unless they say otherwise; vanilla paths are under the installed game's `media/lua/`. Line numbers are from the tree at 0.12.0 (`1dffe72`). Where this design repeats a research claim, I checked it against the source; claims I could not check are marked "check in game".

## 0. Key decisions

- One registry, `Activities.lua`, declares every activity (a skill-training loop or a chore) as plain data plus a few functions; every surface (Start list, right-click menu, Now tab bars, strip, completion card, settings, decision labels, resume) reads it, replacing the hard-coded tables listed in 1.1.
- Activities run in one new runtime, `Runner.lua`, bound to the Controller the way `Recovery.bind` and `Kitchen.bind` already are (`Controller.lua:5327`), so ownership, cooperative windows, danger reads, care-first ordering, loans and returns stay exactly the existing code.
- Yoga and Meditation become registry entries that delegate to the existing `train()` path (`Controller.lua:2348`); their behaviour does not change in the first release, and they move under the general scheduler only in release 3, with today's scheduler tests as the oracle.
- Items are found through one search-kind registry, `Kinds.lua`, which plugs into the scans that exist (`Supplies.scan`, `Nearby.scan`, `Nearby.find`, `ScoutMemory`, `Supplies.scoutProbe`) instead of new search code; the three item traversals that exist today are folded into one `Supplies.walk`.
- Every activity that changes the world captures a receipt of the starting state before its first action, saved with the survivor (`Saved.set`), and restoring that receipt runs on every stop path, after loading and after a rejoin, before loans go back; this is the missing cleanup AutoAll never had.
- The loan ledger gains one variant, the stock loan (a count of a full type from an origin), because vanilla recreates bullets and magazines as new items on unload and eject, so item-ID loans cannot return them.
- Stalls are judged by progress signals (rounds in the magazine, rounds in the gun, clip in or out, XP, job delta) against measured per-unit times, never by a fixed timer, so a 100-round drum is legal.
- XP rates are measured per activity, method and level and saved (`Rates.lua`); they drive method choice, the "most XP per minute" policy, the read-a-book decision and the time-to-level line, so numbers come from the game, not from constants.
- Reloading ships first with three methods (cycle an empty magazine, fill and empty a magazine, load and unload a loose-round gun), chosen by measured rate; loose-round guns do train (4 XP per round below level 5, vanilla `ISReloadWeaponAction.lua:197-210`).
- Weapon skills, Aiming, Sneaking and Lightfooted are not automated (they need live targets); Sprinting and Nimble are opt-in experiments behind in-game checks.
- Scouting gains a vertical rule: the horizontal radius is unchanged and the floors searched are those of the survivor's own building that stairs connect, expanded outward only while nothing is found; the food outlook becomes a time-to-trouble forecast that credits unexplored containers and Mindfulness (as a buffer, never as food).

## 1. Architecture

### 1.1 What exists today (verified)

There is no job registry. A mode exists because its id is written into each of these places:

| Place | What is hard-coded |
|---|---|
| `Controller.lua:48-53` | `modeTitles`, `tierModes`, `practiceClasses` (admission rejects anything else at `:4884` and `:4922`) |
| `Controller.lua:94` `trainingPhase` and `:4846` `endedTraining` | the phases `meditation` and `yoga` |
| `Controller.lua:329-363` `showSessionEnd` | the XP loop over `{"meditation","yoga"}` |
| `Controller.lua:4920` `begin` | per-mode branches (treat, recovery, tier, training cycle) |
| `Jobs.lua:13-19`, `:119` | names, colours, icons, and the Start list (yoga, meditation, both, tier, Autopilot) |
| `Views.lua:94-128` `skillBars` | yoga, meditation, cooking |
| `Window.lua:81-83` | strip progress reads `cycle.nextKind` |
| `Progress.lua:30` `snapshot` | meditation, yoga, cooking |
| `Options.lua:208-225`, `Views.lua:500-519` | the cooking-practice combo and the settings rows |
| `DecisionHistory.lua:5-30` | phase labels |
| `TrainingCycle.lua:46` | a two-skill scheduler |
| `Recovery.lua:1151` | the one idle practice slot (`Kitchen.practice`) |

Item search has the same shape: fixed buckets in `Supplies.lua:123` and `Nearby.lua:57`, a kind whitelist in `Nearby.lua:195` and `ScoutMemory.lua:7`, per-kind branches in `Supplies.scoutProbe` (`:451-497`) and `Supplies.choose` (`:577-587`), and three separate traversals of carried and adjacent containers (`scanSupplies` `:121-197`, `findCareItem` `:223-268`, the vessel walk in `scoutProbe`).

### 1.2 New modules (all under `client/AutoMindful/`)

| Module | Owns | Release |
|---|---|---|
| `Activities.lua` | the registry: `define`, `get`, `list`, `perksOf`, `title`, `icon`, `offer`, `isWorkPhase`; requires each declaration by an explicit list (Kahlua cannot glob) | 1 |
| `Activities/<Name>.lua` | one declaration per activity: `Reloading`, `Yoga`, `Meditation`, `Cooking` (release 1), then `Study`, `Fitness`, `Strength`, `Carving`... | 1+ |
| `Kinds.lua` | the search-kind registry (what an item is, how to rank it, whether it may be scouted or remembered) | 1 |
| `Runner.lua` | one activity session: resolve, borrow, prepare, work, verify, restore; progress-aware stall watch | 1 |
| `Receipt.lua` | saving, loading and re-resolving restore receipts and stock loans | 1 |
| `Rates.lua` | measured XP per real minute per activity, method and level | 1 |
| `Firearms.lua` | the reloading kit (classify, plan, steps, capture, restore) | 1 |
| `Floors.lua` | which floors a scan covers and how far each is by stairs | 2 |
| `Plan.lua` | the N-activity scheduler (replaces `TrainingCycle.choose` for plans) | 3 |
| `Books.lua` | which skill book to read, for which perk, and whether it pays | 3 |
| `CraftKit.lua` | methods made from the game's craft recipes (Carving, Knapping, Masonry, Carpentry, Tailoring, Electrical, Maintenance...) built on `Craft.catalog` | 5 |
| `Shelter.lua` | hiding indoors and leaving the game when zombies come while away | 7 |

Nothing new is a framework layer: each module is called from one existing place in the Controller or Recovery, listed in 1.5.

### 1.3 How an activity is declared

An activity is a table passed to `Activities.define`. Only `id` and `perks` (or `kind = "chore"` with `goal`) are required; everything else has a default.

```lua
-- Field reference (defaults in brackets)
{
  id = "reloading",            -- also its work phase and its log/decision code
  kind = "training",           -- training | chore | practice (Lifestyle) ["training"]
  perks = {"Reloading"},       -- Perks[name] at use; title, icon, bars, cards and books follow from these
  title = nil,                 -- nil: the game's perk name via Theme.skillName / PerkFactory
  icon = nil,                  -- nil: the perk icon from Hud/Metrics.lua:410 skillIconPaths
  exposure = "indoor-still",   -- indoor-still | indoor-moving | outdoor-site | outdoor-moving
  unattended = "safe",         -- safe | away-policy (needs the Shelter choice) | attended | never
  endurance = false,           -- spends endurance (the scheduler treats it as a resource)
  idleAtMax = false,           -- keeps practising at 10 for side benefits (Yoga, Meditation)
  turn = {minutes = 10},       -- one scheduler turn
  needs = {"firearm", "magazine", "ammo"},  -- Kinds it may scout for; also the "Needs:" text
  find = function(ctx) end,    -- picks the concrete items from ctx.search(kind, params)
  methods = { ... },           -- see below; chosen by Rates among the ready ones
  capture = function(ctx) end, -- receipt of the starting state, before the first action
  restore = function(ctx, receipt) end, -- next restoring step, or nil when restored
  gate = function(ctx) end,    -- native admission (Lifestyle gates for Yoga/Meditation)
  menu = function(player, item) end, -- optional right-click entry on an item
  options = {"idle", "goal", "spend"}, -- generic settings rows the Settings tab draws
}

-- A method
{
  id = "cycle",
  from = 0, to = 10,           -- level band where it is offered
  safe = function(ctx) end,    -- ok, reason: level-dependent risk (Mechanics success, material loss)
  ready = function(ctx) end,   -- ok, reason: the resolved items allow it now
  prepare = function(ctx) end, -- optional queue function (equip, transfer) before the first unit
  step = function(ctx) end,    -- returns one unit: {queue=fn, signal=fn, expectMs=n, label=text}
  expect = function(ctx) end,  -- seed: raw XP and ms per unit, used until Rates has data
}
```

`ctx` is built by the Runner per tick: `player`, `state`, `def`, `items` (what `find` chose), `receipt`, `level` (per perk), `search(kind, params)`, `rate(methodId)`, `P` (the Controller parts). Declarations never touch the queue directly; `unit.queue` is passed to `ownBatch` by the Runner.

### 1.4 Examples

Reloading (release 1; the methods are detailed in section 7):

```lua
-- Activities/Reloading.lua
local Firearms = require "AutoMindful/Firearms"
return {
  id = "reloading", perks = {"Reloading"},
  exposure = "indoor-still", unattended = "safe", idleAtMax = false,
  turn = {minutes = 10},
  needs = {"firearm", "magazine", "ammo"},
  find = Firearms.find,          -- best gun/magazine/rounds combination, own items first
  methods = {
    {id = "cycle", ready = Firearms.cycleReady, step = Firearms.cycleStep, expect = Firearms.cycleExpect},
    {id = "fill",  ready = Firearms.fillReady,  step = Firearms.fillStep,  expect = Firearms.fillExpect},
    {id = "loose", ready = Firearms.looseReady, step = Firearms.looseStep, expect = Firearms.looseExpect},
  },
  capture = Firearms.capture, restore = Firearms.restore,
  menu = Firearms.menu,          -- "Train Reloading with this" on a gun or magazine
  options = {"goal"},
}
```

Carving (release 5) through the recipe kit, which reads the game's craft recipes at run time instead of listing them:

```lua
-- Activities/Carving.lua
local CraftKit = require "AutoMindful/CraftKit"
return CraftKit.activity {
  id = "carving", perks = {"Carving"},
  exposure = "indoor-still", unattended = "safe",
  award = "Carving",     -- every craftRecipe whose xpAward names Carving is a candidate
  spend = "surplus",     -- never favourites, worn or equipped items; keep the per-type floor from Settings
  rank = "xpPerInput",   -- most XP per consumed input; follow-on recipes count (plank > handles > spoons > forks)
  outputs = "source",    -- products go back to the container the main input came from
}
```

`CraftKit.activity` fills in `needs` (the recipe inputs and kept tools as Kinds), `find`, one method per recipe family with `from` = the recipe's `SkillRequired`, `capture` (tools and inputs borrowed) and `restore` (tools back, products to their source). It generalises `Craft.catalog` (`Craft.lua:54`), which today filters to the Cooking category, by taking a filter argument (`award` perk), and it uses `Craft.logic` (`:163`) for the game's own can-craft test.

Mechanics (release 7) as an outdoor site activity:

```lua
-- Activities/Mechanics.lua
local Vehicles = require "AutoMindful/VehicleWork"
return {
  id = "mechanics", perks = {"Mechanics"},
  exposure = "outdoor-site", unattended = "away-policy",
  needs = {"tool:Screwdriver", "tool:Wrench", "tool:Jack", "tool:LugWrench"},
  find = Vehicles.find,          -- a still, empty, unowned, non-alarmed vehicle in radius
  methods = {
    {id = "parts", step = Vehicles.nextPart, ready = Vehicles.ready, safe = Vehicles.safePart},
  },
  capture = Vehicles.capture,    -- every part, its item ID and condition, doors and hood state
  restore = Vehicles.restore,    -- reinstall anything still off, close what was opened
}
```

`Vehicles.safePart` accepts a part only when the game's own success chance is 100% (the number the mechanics window shows; check the exact API in game, candidates are `VehicleUtils.calculateInstallationSuccess` and `server/Vehicles/Vehicles.lua:1463-1485`), its 24-hour XP key is unused, it needs no key or the key is at hand (`VehicleUtils.RequiredKeyNotFound`, `Vehicles.lua:1380-1388`), and opening it cannot trigger an alarm (`ISOpenVehicleDoor.lua:82-95`). So Mechanics is "safe from level N" per part, computed from the game, not declared by hand.

Yoga as an adapter (release 1; no behaviour change):

```lua
-- Activities/Yoga.lua
return {
  id = "yoga", kind = "practice", perks = {"Yoga"}, provider = "lifestyle",
  endurance = true, idleAtMax = true, exposure = "indoor-still",
  progress = function(player) return require("AutoMindful/Progress").yoga(player) end,
  gate = function(ctx) return ctx.P.yogaAdmission(ctx.player) end,
  methods = {{id = "native", step = function(ctx) return {delegate = "yoga"} end}},
}
```

A `delegate` unit tells the Runner to call the existing `train(player, state, "yoga")`; Lifestyle keeps its own receipts (`yogaReceipt`, `observePractice`).

### 1.5 How a session runs, and where it plugs in

Session state lives on the existing Controller state as `state.activity = {id, method, items, receipt, unit, watch, turnEndsAt, strikes}`, so `Controller.status` (`:5088`) can show it.

Steps of one turn, each through `ownBatch` (`Controller.lua:752`) so ownership, the cooperative window and native-stop handling stay as they are:

1. Resolve: `def.find(ctx)` with items searched held first, then main inventory, worn and nested bags, floor and adjacent containers and bags on the floor (section 1.6). If something is missing and scouting is on, start the existing trip with the activity's kind (`beginExcursion`, `Controller.lua:2085`); on arrival the kind's collect step borrows it (loan plus `Supplies.transfer`) and the trip walks home as it does for literature.
2. Capture: `def.capture(ctx)` once per session, written with `Receipt.save` before any action.
3. Borrow: `loanFor` (`:835`) and `Supplies.transfer` (`Supplies.lua:691`) move each item to the main inventory; owned items in bags also get loans (origin is the bag), so they go back to that bag.
4. Prepare: `method.prepare` (equip, stand) in phase `preparing`.
5. Work: `method.step` returns a unit; the Runner queues it with `ownBatch(player, state, def.id, unit.label, unit.queue)` and arms the stall watch.
6. Verify: when the owned batch ends (`finishPending`, `:3680`), the Runner reads `unit.signal` and the perk XP (`Progress.perk`, `Progress.lua:23`) and records the unit in `Rates`. The world, not the queue, decides success.
7. Repeat until the turn ends, the goal is reached, or no method is ready; then hand back to the scheduler.
8. Restore and return: when the next turn is a different activity or the job stops, `def.restore` steps run until it returns nil, then the existing `returnBorrowed` (`:847`) returns loans. Care breaks inside a turn do not restore.

Integration points (the only Controller edits):

- `advance` (`:3524`): after `Recovery.firstAid` and `lowHealthCare`, a plan job calls `Runner.advance(player, state, now)`, which runs the same care order the training branch runs today (`care`, `lifestyleCare`, pain, reading, `practiceCare`, `waitForSleep`, lines `:3605-3633`) and then the chosen activity.
- `Recovery.advance` (`Recovery.lua:1151`): `Kitchen.practice` becomes `Runner.idle(player, state, now)`, which runs the idle list (cooking practice is the first entry) behind the same `Options.searchNearby()` and `Recovery.permit(..., "explore")` gate; carried-only activities use the `posture` permit instead.
- `Controller.update` (`:4374`): `Runner.restore(player, state)` runs immediately before `returnBorrowed` at `:4869` (rounds leave the magazine before they go back to the shelf), and the early-return guard at `:4379` and `onPlayerUpdate` guard at `:5272` also keep ticking while `state.receipt` is owed, as they already do for loans.
- `Controller.stop` (`:398`): records `state.receipt` as owed instead of clearing it; every stop cause (player, danger, error, switch, death excepted) therefore restores.
- `trainingPhase` (`:94`) and `endedTraining` (`:4846`): read `Activities.isWorkPhase(phase)`.
- `Recovery.bind` (`:5327`): the parts table gains `train`, `stand`, `sit`, `clearOwned`, `beginExcursion`, `returnBorrowed` for the Runner.
- `Controller.resumeAfterLoad` (`:5191`): `Receipt.resume(player)` runs first, so a receipt left by a crash is restored before any job starts.
- `OnPlayerDeath` (`:5316`): `Receipt.forget(player)`.

Job modes: `state.mode` keeps `recovery`, `treat`, `meditateTo`, `yogaTo` as they are; every other started job is `mode = "plan"` with `state.plan = {entries = {...}, policy = ..., goals = {...}}`. Resume encodes it as `plan:reloading,yoga|alternate` through the existing `Recovery.rememberJob` (`Recovery.lua:194`), whose reader gains the `plan:` prefix; `both`, `yoga` and `meditation` keep their strings until release 3 maps them to plans.

### 1.6 Finding items through the scouting that exists

`Kinds.lua` declares what an item is; the scans stay where they are.

```lua
Kinds.define("magazine", {
  match = function(player, item, params)           -- params: {type = gun:getMagazineType()}
    return item:getMaxAmmo() > 0 and item:getAmmoType() ~= nil and not instanceof(item, "HandWeapon")
      and (not params or not params.type or item:getFullType() == params.type)
  end,
  rank = function(player, item, params) end,         -- prefer empty, own, already compatible
  scout = "known",                                   -- known | blind (may open unexplored containers) | never
  remember = true,                                   -- ScoutMemory may keep a hint for it
})
```

- `Supplies.walk(player, includeNearby, visit)`: the traversal of main inventory, worn and nested bags (depth 8, cap 2048 as in `findCareItem`), floor items with reachability, bags lying on the floor (one level, as the loot window shows them) and adjacent containers through `Storage.containerReachable`. `scanSupplies` and `findCareItem` are rewritten on top of it with identical results (their tests stay as they are), and `Supplies.findAll(player, kind, params, includeNearby)` uses it for registered kinds. That covers held, floor, equipped containers, nested containers and nested on the floor, as the user asked, from one walk.
- `Nearby.scan` (`Nearby.lua:56`): `visitItem` also appends every entry to `result.items`; `Nearby.entries(snapshot, kind, params)` filters lazily with `Kinds.match` and memoises on the snapshot, so the 3-second cache (`:50`) serves every kind. The four built-in buckets stay as they are.
- `Nearby.find` (`:194`): the whitelist becomes `Kinds.get(kind)`; generic kinds rank by `Kinds.rank` and then distance (floor-aware after release 2).
- `Supplies.scoutProbe` (`:451`): a registered kind's probe is `Kinds.match` plus the existing presence and room checks.
- `ScoutMemory` (`:7`): `supplies[kind]` becomes `Kinds.get(kind).remember`.
- Order of preference for every activity: in hands, main inventory, worn bags, nested bags, floor and adjacent containers, known stock in the radius, remembered stops, unexplored containers. Blind trips stay bounded by the existing `Controller.scoutCooling` and `noteBlindTrip` (`:1930`, `:1942`).

### 1.7 Loans and receipts

- Item loans are unchanged (`Supplies.loan`, `:732`; `returnAction`, `:788`), tagged `loan.activity = id` and held with `loan.defer = true` while the activity uses them.
- Stock loan, new: `Supplies.loanStock(player, fullType, count, origin, floor)` records that `count` items of `fullType` came from `origin`. `Supplies.returnAction` gains one branch: pick any non-favourite items of that type from the main inventory, up to the count, and return them with the same reachability and room checks. It is used where vanilla recreates items: unloading rounds (`ISUnloadBulletsFromMagazine.lua:114`, `ISUnloadBulletsFromFirearm.lua:76`), ejecting a magazine (`ISEjectMagazine.lua` `unloadAmmo`), racking (`ISRackFirearm.lua:84`).
- Receipt: `{activity, version, startedAt, items = {...}, loans = {...}, world = {...}}`, plain numbers, strings and booleans only. Containers are recorded as `{x, y, z, suffix}` with `ScoutMemory.storageSuffix(container, square)` (`ScoutMemory.lua:108`) for identity, bags as `{bagId}`, floor items as `{x, y, z, offX, offY, offZ}`. `Receipt.save` writes through `Saved.set` (`Saved.lua:6`), which transmits mod data on a server; `Receipt.resume` re-resolves item IDs and containers after loading and rebuilds `state.loans`.
- This also covers the gap that loans are not saved across reloads (`sn-job-wiring.md`), for activities; care loans are left as they are.

### 1.8 Surfaces that read the registry

| Surface | Change |
|---|---|
| `Jobs.list` (`Jobs.lua:119`) | one row per `Activities.list(player)` entry from `def.offer`: level, XP, and either "Ready", "Needs: a gun with a magazine, or a magazine and rounds" or the blocking reason; then preset plans (Yoga and Meditation), the tier row, Autopilot |
| `Jobs.names/colors/icons` (`:13-19`) | removed; `Activities.title`, `def.color` or the perk-category colour, perk icons from `Hud/Metrics.lua:410` |
| `Views.skillBars` (`:96`) | bars for `status.trained`, the perks of the plan plus the idle list |
| `Window.lua:81-83` strip | `status.current.perk` |
| `WorldMenu.fillJobs` (`:35`) | unchanged (reads `Jobs.list`); item menus add `def.menu(player, item)` entries |
| `Progress.snapshot` (`:30`) | `Progress.snapshot(player, perks)`; the old three keys stay for the HUD |
| `showSessionEnd` (`Controller.lua:343`) | loops `Activities.perksOf(state)` |
| Settings (`Views.lua:500-519`, `Options.lua:208`) | `def.options` rows: "Practise while idle", "Train until level", "Use materials" (surplus floor); stored in `PZAPI.ModOptions` with ids `act_<id>_<option>` so Options > Mods and the window agree, as `Options.windowText` already does |
| `DecisionHistory` labels (`:5-30`) | `Decisions.label(code)` falls back to the activity title and its method labels |
| `CompletionHUD` | unchanged; fed by `showSessionEnd` |

Every UI change here is frontend code: per the user's rule it is written by Claude, reviewed by Claude, with a GPT review in parallel.

### 1.9 Progress-aware stall watch (in `Runner.lua`)

- A unit carries `signal()` (a number or string that changes when work happens) and `expectMs` (seeded from `method.expect`, then the measured per-change time from `Rates`).
- The watch keeps the last signal and when it changed; time does not count while the game is paused, an inspection window is open, a foreign action holds the queue or the survivor is moving (the same exclusions as `Controller.stallTime`, `:4315`, which it reuses for job delta when the head action has one).
- Allowance per change is `max(8 s, 3 x measured ms per change, 1.5 x expectMs)`; a 100-round load is one action whose signal changes every round, so it never trips.
- A stall releases only the owned batch (`clearOwned`), adds a strike to the method and logs which signal stopped; three strikes block that method for the session with its reason; no method left blocks the activity, and the scheduler moves on or the job gives up with the reasons.
- An XP watch runs beside it: below a probability of 1 in 1000 of a run of zero-XP units by the vanilla odds (for example 18 inserts at 1 in 3), the method is marked "no XP" (for instance a nutrition gate on Fitness) and blocked with that reason.

## 2. Scheduling

### 2.1 Plans

A plan is a list of activity ids, a policy and optional goals: `{entries = {"reloading", "yoga", "meditation"}, policy = "alternate", goals = {reloading = 5}}`. Starting one activity is a plan of one; "Yoga and Meditation" is a preset plan.

`Plan.choose(plan, facts, history)` generalises `TrainingCycle.choose` (`TrainingCycle.lua:46`) from two entries to N, keeping its semantics:

- `facts[id] = {needed, eligible, temporary, progress, rate, materials, endurance}`; `needed` is false at the goal, or at 10 unless `idleAtMax`.
- Owed turns: an activity the policy preferred but whose gate is temporarily closed keeps its turn, and a filler runs meanwhile without spending it (today's Yoga bridge, `Controller.lua:3592-3602`, is this rule).
- Resources: endurance activities (Yoga, Fitness, Strength, Sprinting) count as temporarily blocked while endurance is below their start threshold, so fillers run from the non-endurance ones (Reloading, Carving, books); recovery time becomes training time.
- Materials: an activity with nothing at hand and nothing known in range is blocked with "Needs ..."; with scouting on and unexplored containers in range it is eligible but ranked after those with materials at hand.

Policies (an Options combo, replacing `cyclePolicy` for plans; the Yoga and Meditation preset keeps its three):

| Policy | Picks |
|---|---|
| Take turns | round-robin after each completed turn (today's "alternate") |
| Behind first | lowest level plus fraction (today's "lowest") |
| Nearest to done | highest level plus fraction (today's "closest") |
| Most XP per minute | highest `Rates` value as a fraction of the next level per real minute |
| What is at hand | fewest borrow and scouting steps, then most XP per minute |
| One after another | the first entry until its goal, then the next (sequential) |

A turn ends after `turn.minutes` of work (default 10, Lifestyle activities end with their native session), so interleaving is the default and sequential is one policy.

### 2.2 Care first, always

The Runner calls the existing care chain before any activity on every decision (section 1.5), and when Autopilot runs, activities only run from the idle slot at `Recovery.lua:1151`, after every care branch. Kitchen duties, eating, drinking, first aid, pain, Lifestyle care, sleep and refills therefore always win; nothing in the registry can reorder them.

### 2.3 Yoga and Meditation in the same scheduler

- Release 1: entries delegate to `train()`; mode `both` is untouched.
- Release 3: `both` becomes the preset plan; `TrainingCycle.complete` and the bridge rules become the Lifestyle activities' gate and owed-turn facts; `tests/autopilot/training_scheduler_integration.lua`, `tests/autopilot/training_cycle.lua` and `tests/autopilot/training_resume.lua` must pass unchanged, which is the regression oracle for the move.

### 2.4 At level 10

- `idleAtMax = true` (Yoga, Meditation): stays in the plan as background practice, as `backgroundPractice` does today (`Controller.lua:4960-4965`).
- Otherwise the entry is done: the completion card shows it, and the plan continues with the rest; when all are done the job hands over to Autopilot as today (`:3533-3548`).
- Idle training at max rank for pure-XP skills is pointless and is not offered.

## 3. Safety and presence

### 3.1 Exposure and danger

- Danger stays `Danger.read` (`Danger.lua:7`): engaged (chased, very close, on fire), wary (zombies in view), clear. A new `Danger.within(player, tiles)` counts living zombies within a radius on the survivor's floor from `getCell():getZombieList()` for outdoor activities that should leave before a zombie is in view; it is read at most once a second.
- Each activity declares `exposure`: `indoor-still` (Reloading, crafting, books, exercise), `indoor-moving` (an indoor jog loop), `outdoor-site` (Mechanics, generator, farming, nets), `outdoor-moving` (foraging, a yard jog loop).
- Indoor activities keep today's training rule: wary pauses and resumes after 10 quiet seconds (`Controller.threatYields`, `:994`); outdoor activities wait 60 quiet seconds before going back out.

### 3.2 Telling present from away

- `Presence` already measures time since the last input (movement, aim, attack, mouse, keys) and honours "I am going AFK" (`Presence.lua:37-75`); away means `awayMs` (1, 3, 5 or 10 minutes) without input.
- Between `Presence.policy.posture` (10 s) and `awayMs` the survivor is "unsure". When danger appears in that window, Second Nature sounds the alert (`Options.alertSound`), shows a banner "Zombies nearby: press any key within 15 seconds or Second Nature will <action>", and treats the survivor as away if nothing is pressed. Any input cancels it (`Presence.touch`). This answers "we don't know if they're always AFK": ask briefly, then act.

### 3.3 What happens

| | Present | Away (or unsure and unanswered) |
|---|---|---|
| Indoor, wary | pause, hands off | pause, keep still and quiet (today) |
| Indoor, engaged | pause, alert, hands off | after 5 s engaged: leave the game (if chosen), else keep still |
| Outdoor, zombie within warning range | finish the current unit, then pause | stop the activity, restore what is in the inventory, walk indoors (Hide) |
| Outdoor, wary | stop the activity, alert | leave the game at once (default) or hide if no zombie lies between |
| Outdoor, engaged | hands off, alert | leave the game at once (if chosen) |

- Setting "If zombies come while you are away": Keep still / Hide indoors / Hide, then leave the game (default) / Leave the game at once. An activity with `unattended = "away-policy"` (every outdoor one) cannot start while Keep still is chosen, because keeping still outdoors is not a plan.
- Hide (`Shelter.hide`): the nearest interior square of a building within the search radius whose route does not pass within 4 tiles of a known zombie, preferring a room with a door that can be closed behind (`ISOpenCloseDoor`); stock `ISPathFindAction` walks it; a failed path falls through to leaving the game.
- Leave the game (`Shelter.leave`): sound and halo first, a log headline, a note saved for the menu ("Second Nature left the game: zombies found the survivor while you were away, at <place>"), then the same save-and-exit the pause menu's Quit uses (check the exact call in game; `MainScreen` uses `onMenuItemMouseDownMainMenu`). In multiplayer this is a disconnect. `Rejoin` gets a hold reason `safety` (beside `kick`, `login`, `Rejoin.lua:540-542`), so the automatic rejoin does not walk the survivor back into the same zombies; the player rejoins by hand.
- Restores before leaving: only inventory-only restore steps that finish in a second or two (seating a magazine); anything needing a walk waits for the next session through the saved receipt.

### 3.4 Multiplayer

- All runtime stays client-side; every action is a vanilla timed action, so the server stays authoritative and awards the XP (`not isClient()` branches in every reload action).
- Items are re-resolved by ID every tick (`getItemById`), because the client's instances are replaced as transfers settle; one unit per batch on a client.
- Borrowing respects `Storage.permitted` safehouse rules everywhere (it already gates every scan); vehicles with another player within 10 tiles, or flagged as someone's, are never used for Mechanics.
- Movement XP (`OnPlayerMove`) fires only in single player in this build (`rules-physical-combat.md`, `IsoPlayer.updateInternal2`), so the jog and aim-walk experiments are single player only.
- Leaving the game on a server is a disconnect; whether the character stays in the world for a logout delay on some servers must be checked in game before relying on it.

### 3.5 Level-dependent risk, declared from the game

- Each method has `from`/`to` for where it is offered, and `safe(ctx)` for whether this attempt is safe now, computed from the game: Mechanics success chance (100% only), Tailoring patch recovery `10 + 5 * level` percent (fabric budget), Smithing `minorCondition` quality (irrelevant to XP, shown as a note), stitching infection 1 in `5 + 2.5 * level` (never offered on healthy parts).
- Materials: the "Use materials" setting per activity is Surplus only (default: never favourites, worn, equipped or the last N of a type, N from Settings) or Any spare; consumed inputs are listed in the completion card.
- Activities whose risk cannot be bounded (weapon wear on zombies, self-harm for First Aid, tree chopping noise) are not offered.

## 4. Skill books

### 4.1 The rules that matter (from `skill-books.md`, checked against `ISReadABook.lua`)

- One volume is useful at each level: the one with `LvlSkillTrained <= level + 1 <= MaxLevelTrained`; volumes cover 1-2, 3-4, 5-6, 7-8, 9-10.
- The multiplier (x3, x5, x8, x12, x16; halved for Aiming, Reloading, Long Blade) is saved with the character and multiplies all later XP of that perk until XP passes the volume's top level; reading grants no XP.
- Partial reading gives `floor(percent / 10) * max / 10`; pages are kept per full type across copies and reloads.
- So the right time is before training the band, and any time training is paused anyway; a book read while recovering endurance costs nothing.

### 4.2 What to read

- Wanted perks are the union of: the perks of the running plan, the perks of the idle list, and perks that gained XP in the last 24 game hours from anything (an `Events.AddXP` observer keeps `{perk, at}`), which is "anything currently being trained" in the user's words.
- `Books.wanted(player)` returns, per perk, the band's volume, skipping perks whose current `player:getXp():getMultiplier(perk)` already equals that volume's maximum (`SkillBook[skill].maxMultiplierN`, `XPSystem_SkillBook.lua`) and perks at 10.
- A new kind `skillbook` with params `{perk}` matches `instanceof(item, "Literature")`, `SkillBook[item:getSkillTrained()].perk == perk` and the band test; ranking prefers partly read volumes (`player:getAlreadyReadPages(fullType)`), then own items, then distance. Skill string to perk always goes through `SkillBook` (Carpentry is `Woodwork`, FirstAid is `Doctor`, Foraging is `PlantScavenging`).
- Illiterate, too dark (`tooDarkToRead`, already gated at `Controller.lua:2245`) and driving are refusals with reasons.

### 4.3 When it pays

- Read volume V for perk P iff `B / r * (1 - 1 / m) > readMs`, where `B` is XP left in the band, `r` the measured rate for the activity training P (`Rates`), `m` the volume's multiplier (or the gain over the current partial one), and `readMs` the remaining pages times `MinutesPerPage` times reader modifiers (Fast x0.7, Slow x1.3, glasses x0.9, sitting x0.9), converted from game minutes to real time with `getGameTime():getMinutesPerDay()`. With no rate yet, read.
- Book reading is an activity (`Study`, `kind = "training"`, no perk of its own, `endurance = false`) the scheduler gives priority when the test passes, and uses as the first filler during endurance waits, Mechanics 24-hour waits and night waits for outdoor work.
- Several perks: one book at a time, the largest expected saving first; each borrowed book returns before the next is fetched.

### 4.4 Receipt

- Reuse `supply(..., "skillbook")` and `useSupply` (`Controller.lua:2237`, `:1588`), whose literature branch queues `ISReadABook`; the success check at `Controller.lua:3891-3893` (boredom fell) is replaced for this kind by: pages rose (`getAlreadyReadPages`) or the multiplier rose. `Supplies.markRead` is not used; the game's page count is the record.
- A level-up during reading makes the volume obsolete and the game resets its pages; the receipt sees that and `Books.wanted` picks the next volume.
- Boredom reading keeps excluding skill books (`Supplies.lua:31`), and the boredom reader never counts a skill book as relief.

## 5. The two gaps

### 5.1 Scouting across floors

Today the vertical reach is zero floors (`Nearby.lua:60`, `:197`; `Options.lua:59` says "same floor"). The rule:

- The horizontal radius stays a disc from the training spot, as today.
- Vertically, the survivor's own building is searched: floors from `square:getBuilding():getDef():getMinLevel()` to `getMaxLevel()`, clamped to -32..31, that stairs connect to the survivor's floor. Outdoors, only the survivor's floor.
- On other floors only squares inside that building are visited (`square:getBuilding() == building`), so a wide yard is never scanned on floor 7.
- Connectivity: while a floor is scanned, its stair squares (`HasStairs`, `HasStairsNorth`, `HasStairsWest`, `HasStairTop*`) are collected; a floor joins the reachable set when a staircase links it to one already in it. Ladders, sheet ropes and window climbs are never routes (the stock pathfinder does not model them).
- Lazy expansion: the survivor's floor first; the next floor up and down only when no confirmed target was found, then outward one floor at a time; cached 10 s per off-floor floor. A 20-storey building is therefore only scanned to the floor where something is found.
- Bound: setting "Floors to search": This floor / 1 away / 2 away / 4 away / Whole building (default Whole building with lazy expansion).
- Ranking: on another floor, cost is horizontal distance to the nearest connecting stair, plus 3 per floor, plus distance from the stair top to the target; confirmed stock on the same floor wins ties.
- On another floor a missing square means no square, not unloaded (`Nearby.lua:150` counts it as unloaded today).

`Floors.lua` holds one rule, `Floors.reachable(origin, square)`, and these places call it instead of comparing z: `Nearby.lua:60`, `:168`, `:197`; `Controller.lua:1668`, `:2021`, `:2127`, `:2135`, `:2171`, `:4763` (arrival compares to the target's own floor, which already works); `ScoutMemory.lua:241`; `LifestyleCare.lua:58`, `:65`; `Recovery.lua:271`; `Storage.lua:68`. `Grid.adjacent`/`Grid.reachable` (`Grid.lua:13-24`) stay same-floor, because reach is always on the target's floor. The return walk (`homeWalk`, `returnToOrigin`) walks to the origin's z from wherever the survivor is; `rememberOrigin`'s stair warning (`:1663-1676`) stays. The snapshot cache key and the route layout string (`Nearby.lua:60-66`, `:140-186`) include the floor set and z. User-facing "same floor" text changes in `Options.lua:59`, the README and `docs/upstream.md:53`.

### 5.2 The food outlook

Today `Outlook.lua:158` raises severity 3 "No food it could use." whenever no usable food is counted, ignoring hunger, Mindfulness and unexplored containers (`result.unknown` is computed at `:97` and unused).

- Time to trouble: `hours = hoursLeft(player, "food", relief)` (`:125`) plus `buffer`, where `buffer` is the hours Mindfulness holds hunger: while `MindfulState >= 0.4`, `0.004 * effect` per game minute for the remaining minutes and the next tier (`WellnessInfo.mindfulnessAmounts`, `WellnessInfo.lua:370`), converted against the measured hunger rate. A survivor who can earn the tier again (rank >= 6, boredom <= 30, Lifestyle present; `Controller.hungerOpportunity`, `:2661`) gets that capability named in the text but not counted as hours.
- Issues: known food keeps today's branches. No known food with unexplored containers in range: severity 1, "No food known; N unexplored containers nearby will be checked when hungry." No known food and none unexplored: severity 2 if `hours >= 24`, "No food known nearby. About N hours before hunger matters (Meditation holds it off about M more, without calories)."; severity 3 only below 24 hours or once the hunger moodle is at 2 or more.
- Seen but unusable: `stock()` keeps the first `Consumables.inspect` reason (`Consumables.lua:113`) and the line says it ("Food nearby needs a can opener").
- The farewell alert (`Recovery.lua:1031-1032`) fires on severity 3 only, so it stops crying wolf; the hunger-gated "Very hungry" alert (`Recovery.lua:996-1008`) is unchanged.
- After 5.1 the outlook's `Nearby.scan` (`Outlook.lua:91-98`) sees the pantry downstairs, which removes the other main cause of the false alarm.

## 6. Catalogue

Phases refer to the releases in section 8. "Safe" means safe to leave unattended under the section 3 rules.

### 6.1 Every AutoAll feature

| AutoAll feature | Second Nature answer | Needs | Unattended | Phase |
|---|---|---|---|---|
| Train Reload | Reloading activity: cycle, fill, loose; exact restore | gun and magazine, or magazine and rounds, or loose-round gun and rounds | safe | 1 |
| Fill Every Magazine | Chore "Fill magazines" on the Firearms kit (fill without unload; rounds are spent into magazines on purpose; magazines return to source) | magazines, rounds | safe | 6 |
| Read | Study activity: the right skill book for every perk being trained; plus a chore "Read new recipe magazines" (magazines not in `getAlreadyReadBook`) | books in reach, light | safe | 3 (books), 6 (magazines) |
| Exercise (Muscle Manager) | Fitness and Strength activities on `ISFitnessAction`, rests filled by other activities, care by Autopilot | standing room, endurance | safe | 4 |
| Train Tailoring | Tailoring: patch and unpick loop (`ISRepairClothing`, `ISRemovePatch`) with a fabric budget; sack sew-and-rip loop through CraftKit | needle, thread, fabric or burlap, garment | safe | 5 (recipes), 6 (patch loop) |
| Repair (mend holes) | Chore "Mend clothes" (holes only, garments back to source) | needle, thread, fabric | safe | 6 |
| Train Mechanics | Mechanics activity: 100%-success parts, 24-hour keys respected, every part reinstalled | vehicle, tools | away-policy | 7 |
| Dismantle | Electrical method in CraftKit (dismantle recipes, surplus devices only, never the only working radio or TV) | screwdriver, devices | safe | 5 |
| Fix Generator | Electrical chore "Repair generators": off, scrap in, restored to its on/off state | scrap, generator | away-policy | 7 |
| Cook | already better in Second Nature (`Kitchen`, `Dish`, `Craft`: it also heats and takes out); registry entry "Cooking practice" | kitchen | safe | 1 (registry) |
| Medicine (Treat all) | already in Second Nature (`FirstAid`, Treat); no change | supplies | safe | done |
| Clean | Chore "Wash clothes and bandages" at a water source, using `ISWashClothing` with the water budget read live; self-washing stays with Lifestyle hygiene care | water source, soap optional | safe | 6 |
| Sterilize | Chore through CraftKit with the recipes found by output (sterile bandage, rag), not by name substring | alcohol or boiled water, pot | safe | 6 |
| Rip | Chore through CraftKit (rip recipes), favourites, worn and equipped excluded | scissors or knife | safe | 6 |
| Open | Chore through CraftKit (opening and packing recipes found by tag and output), outputs back to source | opener | safe | 6 |
| Farming | Chore "Tend crops": harvest, cure, water, sow, from `ISFarmingMenu` actions; XP only at harvest | crops, water, seeds | away-policy | 8 |
| Fishing nets | Chore "Check nets": `ISCheckFishingNetAction`, rebait | nets, chum | away-policy | 8 |
| Fishing rod | Experimental: driving the fishing state machine needs overriding input polling (`FishingHandler`), as AutoAll does | rod, lure, shore | attended | 9 |
| Haul Logs | Chore "Carry logs to a container" with weight-aware loads | logs, container | away-policy | 8 |
| VHS | Experimental chore "Watch skill tapes" (device state machine; media XP stops at `LevelForMediaXPCutoff`) | powered TV or VCR, tapes | safe | 9 |
| Server repair sync | not taken: Second Nature stays client-only; it is a vanilla sync bug | | | none |
| Fast-forward | not taken by default; single player may later offer "speed up while away" behind a setting, never during walks (`ISWalkToTimedAction` refuses speed above 2) | | | later |
| MP batch sizing, task runner, safety stops | replaced by the Controller's owned batches, care chain, danger reads and receipts | | | 1 |
| Menus, options panel, character tab, sandbox enable | replaced by registry-driven Start list, item menus and Settings rows; a server-side switch is out of scope for a client-only mod | | | 1 |

### 6.2 Every skill

| Skill | Method by level | Needs | Unattended | Phase |
|---|---|---|---|---|
| Reloading | 0-10: cycle an empty magazine (no ammo), fill and empty a magazine, load and unload a loose-round gun; best by measured rate (seeds: below 5 fill about 1.6 raw XP/s, cycle about 1.2; from 5 fill about 0.26, cycle about 0.16) | gun, magazine, rounds | safe | 1 |
| Meditation | existing Lifestyle practice | Lifestyle | safe | 1 (adapter), 3 |
| Yoga | existing Lifestyle practice | Lifestyle, mat | safe | 1 (adapter), 3 |
| Cooking | existing practice (cook raw food, dishes); CraftKit adds 3-XP prep crafts only on food that is cooked anyway | kitchen, raw food | safe | 1, 5 |
| Fitness | 0-10: squats (4 XP/rep), sit-ups (2), burpees (3.2 + 4.8 Strength); stop at endurance moodle 3, resume at moodle 0-1; soreness limit by body-part stiffness | room, endurance, food | safe | 4 |
| Strength | 0-10: push-ups (6 XP/rep); dumbbell or barbell exercises when owned or borrowed | room, endurance | safe | 4 |
| Sprinting | experimental jog loop (3.4); about 3 raw XP per real minute, wall-clock throttled; single player | cleared loop, shoes | indoor-moving, attended at first | 9 |
| Nimble | experimental aim-walk loop (`setForceAim` plus a path); unknown whether the pathfinder moves an aiming player | weapon, cleared area | attended | 9 |
| Lightfooted, Sneaking | not feasible: XP only inside the zombie spotting test (`IsoZombie.spottedNew`), so a live zombie must fail to see a moving, crouching survivor | live zombies | never | none |
| Axe, Long Blunt, Short Blunt, Long Blade, Short Blade, Spear | not feasible: XP only per hit on a living character (`XpUpdate.lua:50-107`); offered instead: Long Blade books through Study, weapon repair through Maintenance recipes | live targets | never | none (support 3, 5) |
| Aiming | not feasible: a hit on a living target, ammo per shot, gunshot noise radius 120-200 tiles; the "shoot a downed zombie's feet" idea needs aiming and target choice that a client mod cannot do safely; offered: Aiming books, reloading between the player's own shots | live target, ammo | never | none (support 1, 3) |
| Maintenance | CraftKit recipes awarding Maintenance (improvised whetstone, fixing an item that is actually damaged, sharpening a dull blade); tree hitting not taken (needs code-driven attacks, noise, wear) | stones, tape, glue, damaged items | safe | 5 |
| Carpentry | 0-10: saw logs and sticks (5 XP each, makes planks) through CraftKit; barricade then unbarricade an existing window (3 + 2 XP, fixed, 2 nails per cycle) as a world method; building furniture not taken at first (placement and clutter) | saw, logs; hammer, plank, nails | safe | 5 (saw), 6 (barricade) |
| Carving | 0: stakes; 1+: plank to small handles to spoons; 4+: to forks (about 370 XP per plank) | sharp knife, plank or sticks | safe | 5 |
| Electrical | 0+: dismantle surplus electronics (2-10 XP); generator repair chore (5 XP per scrap) | screwdriver, devices, scrap | safe / away-policy | 5, 7 |
| Glassmaking | station chain: melt glass in a furnace, then panes (25) to wine glasses (90) per crucible quarter | furnace, crucible, mold, learned recipes | safe once lit | 8 |
| Knapping | 0: flakes (10); 1+: blades (20); 5+: drills (60) | flint, hammer stone | safe | 5 |
| Masonry | 0-1: large stone to stones (10); 1+: stone blocks (20 each) | hammer, chisel, stones | safe | 5 |
| Smithing | forge closed loops (bar to halves and back, about 60 XP per round trip for charcoal) | forge, charcoal, tongs | safe once lit | 8 |
| Metalworking | torch cut then forge back (with Smithing); metal barricade loop (6 XP, propane) | torch, mask, propane | safe | 8 |
| Mechanics | per part where success is 100% at the current level: battery, headlights, radio from 0; tyres from 1; brakes, suspension, hood, trunk, windows from 3; doors from 4; windshield, muffler, gas tank from 5; level-7 parts from 7 | vehicle, tools | away-policy | 7 |
| Pottery | wheel crafts (mug, plate 15 XP per clay); clay is consumed for good | wheel or press, clay | safe | 8 |
| Tailoring | 0: sack sew and rip (8 XP, burlap reused, thread spent); patch and unpick (2 + 2p XP); knitting with yarn | needle, thread, burlap or fabric | safe | 5, 6 |
| First Aid | real wounds only (existing first aid); one optional "bandage practice" once per healthy body part (5 XP each, latched by the game) | bandages | safe | 6 (optional) |
| Fishing | nets chore (1-2 XP, food); rod experimental | nets; rod | away-policy; attended | 8, 9 |
| Foraging | experimental: search mode on a walked daylight route at speed 1 (XP is for spotting) | outdoor zone | outdoor-moving, attended | 9 |
| Tracking | experimental: search mode with the Tracks focus, standing still outdoors (rolls every 20 ticks against hidden tracks) | outdoor zone | outdoor-site, away-policy | 9 |
| Trapping | chore "Check traps": collect and rebait the survivor's own traps; catches roll only while the trap square is unloaded, so no loop exists for a survivor who stays | traps, bait | away-policy | 8 |
| Farming | chore "Tend crops" (XP at harvest only, weeks of game time) | crops | away-policy | 8 |
| Animal Care | experimental: pet (cooldown), hand-feed and water in rotation within 3 tiles; milking avoided while stress > 40 at level 7 or lower (vanilla bug) | animals, food, water | away-policy | 9 |
| Butchering | CraftKit recipes on fish and small carcasses already caught (10 XP each) | knife, carcasses | safe | 8 |

### 6.3 Sprinting, concretely

- Loop: two waypoints at least 6 tiles apart on one floor inside a closed, cleared area (a building's connected rooms with doors closed to the outside, or a fenced yard), chosen from squares the pathfinder accepts; stock `ISPathFindAction` walks between them while `player:setForceRun(true)` is set every tick from `OnPlayerUpdate` (the engine clears it when the move direction is zero).
- Endurance window: jog while endurance is above 0.6, stand (or run a still filler such as Reloading) until 0.9; XP needs endurance above 0.5 (`XpUpdate.lua:9-23`).
- Bonus: carrying more than half of capacity (but below the Heavy Load moodle) also rolls Strength while moving (`XpUpdate.lua:32-36`), so the loop can add a borrowed load; check the endurance cost in game first.
- Unknowns to check before shipping: whether the pathfinder plays the run animation and moves at run speed under `setForceRun`; the real endurance drain per second; footwear wear; trips and bumps on furniture; footstep noise (about 11 tiles running, halved indoors, partly decoded); that speed stays at 1 or 2 (`ISWalkToTimedAction` refuses above 2).
- Safety: `indoor-moving` exposure, stops at wary; single player only.

## 7. Reloading in detail

### 7.1 What the game does (vanilla Lua read for this design)

- `ISLoadBulletsInMagazine` (`shared/TimedActions/ISLoadBulletsInMagazine.lua`): one action that loops, one round per `InsertBullet` event, until the magazine is full or no round of `magazine:getAmmoType():getItemKey()` is in the inventory (`isLoadFinished`, `containsWithModule`); XP per round below level 5 is 4 with chance 1 in 2, from level 5 it is 1 with chance 1 in 5; `ammoCount` is only for the progress text. Any capacity works; a large magazine is one long action whose `getCurrentAmmoCount()` rises every round.
- `ISUnloadBulletsFromMagazine`: loops a round at a time, creating new round items (`instanceItem`, `:114`); no XP.
- `ISInsertMagazine`: gun in the primary hand, the magazine in the inventory, gun without a clip; XP on `loadFinished` regardless of rounds (below 5: 4 always; from 5: 1 at 1 in 3); it racks afterwards only when no round is chambered and the magazine holds at least `getAmmoPerShoot()` (`loadAmmo`, and `perform` on a client).
- `ISEjectMagazine`: makes a new magazine item of `gun:getMagazineType()` with the gun's count and sets the gun to no clip and 0 rounds; the chambered round stays; no XP.
- `ISReloadWeaponAction` (loose-round guns): XP per `loadFinished` (below 5: 4 always; from 5: 1 at 1 in 3); revolvers, shotguns and bolt actions load one round per event; insert-all guns (double barrel) load all at once; rounds must be directly in the main inventory (`getSomeType`, non-recursive); after loading, a gun with a chamber and no chambered round queues `ISRackFirearm` (`:251-252`), and racking can jam (`checkJam`) when it chambers a round.
- `ISUnloadBulletsFromFirearm`: empties the tube or cylinder (new round items); the chambered round stays.
- `ISRackFirearm`: with a chamber, returns the chambered round and chambers the next if the tube holds one (jam check only then); without a chamber, returns one round.
- Reload speed is the `ReloadSpeed` animation variable (`setReloadSpeed`, about `0.8 + 0.1 * level`); the server emulation times are 500 ms per round in or out of a magazine, 1500 ms insert, 1200 ms eject, 833/950/590/2500 ms per shotgun/revolver/bolt/double-barrel load, 2300 ms firearm unload (all divided by the speed).

### 7.2 Which items count (`Firearms.lua`, registered as Kinds)

- `firearm`: `instanceof(item, "HandWeapon") and item:isRanged() and item:getAmmoType()`; magazine-fed when `getMagazineType()` is not empty, loose-round otherwise (`getMaxAmmo() > 0`).
- `magazine` with params `{type}`: `getMaxAmmo() > 0`, `getAmmoType()`, not a weapon, full type equal to the gun's `getMagazineType()` when a gun is given.
- `ammo` with params `{key}`: `item:getFullType() == key` where `key = magazineOrGun:getAmmoType():getItemKey()`; boxes and cartons are not opened (opening is a recipe and the "Open" chore's business).
- Ranking: items in hands, then own, then nearby; for `cycle`, magazines whose count is below `getAmmoPerShoot()` (empty) first; for `fill`, empty or full magazines before partly filled ones (they restore exactly without staging, 7.5).

### 7.3 The three methods

| Method | Unit | Ready when | XP per unit (vanilla odds) | Signal |
|---|---|---|---|---|
| `cycle` | a set of insert/eject pairs sized to about 15 s | magazine-fed gun and a compatible magazine that inserts without a rack: `gun:isRoundChambered()` or magazine count < `getAmmoPerShoot()` | per insert: 4 below 5; 1/3 expected from 5 | `gun:isContainsClip()` toggles, then XP |
| `fill` | one load to full (or rounds out), then one unload | a magazine and at least one matching round | per round loaded: 2 expected below 5; 0.2 from 5 | `magazine:getCurrentAmmoCount()` |
| `loose` | one load, then one unload | a loose-round gun and at least one matching round | per round: 4 below 5; 1/3 expected from 5 (insert-all guns: one roll per load) | `gun:getCurrentAmmoCount()` |

- Choice: `Rates` picks the highest measured XP per real minute among ready methods at the current level; the seeds are the vanilla times above divided by the live `ReloadSpeed`. On those seeds the round methods beat `cycle` at every level when rounds exist, and `cycle` is the method when there are none; with equal rates, `cycle` wins because it touches no ammo.
- Sets, not single actions: units are queued as a set lasting about 15 s, so the cooperative window (`ActionYield.cooperativeWindowMs`, 1250 ms) opens between sets rather than after every 2-second insert (which would waste a third of the time); on a client the set is one pair or one load and unload.
- Equipping: `prepare` equips the gun in the primary hand with the vanilla helper (`ISInventoryPaneContextMenu.equipWeapon(gun, true, gun:isTwoHandWeapon(), playerNum)`, as `onInsertMagazine` does at `ISInventoryPaneContextMenu.lua:1947-1950`) only for `cycle` and `loose`; `fill` needs no gun.
- Rounds go to the main inventory before a load, because both loading actions read only the main inventory; rounds that came from a worn bag carry a stock loan back to that bag; nearby rounds are borrowed up to the magazine's free capacity, capped by `hasRoomFor`; the transfer may merge (they are fungible), so 30 rounds are not 30 actions.
- The seated magazine is only ever ejected when re-seating it later cannot rack (7.5 rule 5); otherwise training uses a spare magazine, the `fill` method, or nothing.

### 7.4 Stall handling

- `fill` and `loose`: the signal changes every round, the allowance is three times the measured per-round time (at least 8 s); a drum of 100 is about 62 s at level 0 and is fine.
- `cycle`: the clip state toggles once per action; allowance three times the measured insert or eject time.
- A load that ends early (rounds ran out, the game stopped it) is not a stall: the unit is verified by counts, and the next step unloads what went in.
- MP: the signals are synced item fields (`syncItemFields`, `syncHandWeaponFields`), so the same watch works on a client.

### 7.5 Exact restore

`Firearms.capture` records, before anything moves:

```lua
receipt = {
  activity = "reloading",
  hands = {primary = id, secondary = id, attached = {id = slot}},  -- hotbar slots via item:getAttachedSlot()
  gun = {id = id, type = fullType, clip = true|false, clipCount = n, chambered = bool, jammed = bool},
  magazines = {{id = id, type = fullType, count = n, where = origin}},   -- every magazine the session may touch
  rounds = {key = fullType, at = {{where = origin, count = n}}},          -- per container, own bags included
  loans = {...},                                                          -- item and stock loans
}
```

`Firearms.restore` returns the next step until all of these hold, checked in this order (each step is one owned action):

1. No training action of ours is still queued.
2. The gun is not jammed unless it was: rack (it never chambers here, so it cannot re-jam), at most five tries, then a notice.
3. A clip in the gun that is not the original count is ejected.
4. Every magazine has its starting count: start empty means unload to 0; start full means load until full (vanilla stops at full); a partial start count means stage exactly the missing rounds in the main inventory (surplus rounds moved to a carried bag, or placed on the floor beside and recorded) and load, since loading stops when the main inventory has no more rounds.
5. If the gun started with a clip, insert a magazine of its type holding the original count. This never racks, because the seated magazine was only ejected if the gun was chambered or the clip held fewer than `getAmmoPerShoot()` rounds; a gun holding a loaded clip with nothing chambered is trained with a spare magazine instead, so its state is never touched.
6. Chamber: if a loose-round gun with a chamber became chambered (the first load racked), unload the tube and rack once with the tube empty, which returns the round without chambering another.
7. Rounds are where they were: the stock loans return the borrowed count to each origin (shelves and own bags) through `returnBorrowed`.
8. Hands: the original primary and secondary are equipped again; a gun that was on the hotbar or the back is re-attached to its slot (check the hotbar API in game); a gun that was in a bag goes back through its loan.
9. Verify against the live world; any difference ("one round is still in the chamber", "the magazine came back as a new item of the same type") goes to the Now tab and the completion card.

- Identity: the vanilla eject makes a new magazine item, so a seated magazine cannot come back as the same item ID; restore compares type and count, and says so once if the original ID mattered (favourites: the new magazine inherits nothing, so a favourite magazine is never ejected).
- Spent casings: loading clears `spentRoundCount` (`ejectSpentRounds`), which has no item; this is the one change restore cannot undo, and it is harmless.
- Crash or quit mid-session: the receipt is saved; `Receipt.resume` runs this same list after loading, before Autopilot or a job resumes.
- Danger: wary pauses (the gun stays in hand); engaged hands control to the player; if the gun holds a practice magazine when that happens, the alert says "The gun holds an empty practice magazine". A setting "Keep a loaded magazine seated" restricts `cycle` to guns with a spare empty magazine and never ejects a loaded one.

### 7.6 Borrowing

- Search order is 1.6's; a gun found on a shelf is borrowed with an item loan (its ID never changes), its seated magazine with the gun; magazines and rounds are borrowed only for the chosen gun or magazine type.
- Plan selection (`Firearms.find`): enumerate guns (own first), for each the compatible magazines and matching rounds in reach; score by the best method's seeded or measured rate, minus a cost per borrowing walk; ties prefer own items and untouched loaded magazines.
- With nothing anywhere: "Needs: a gun with a magazine, or a magazine and rounds, or a revolver or shotgun and rounds. None within N tiles (M containers unexplored)."

### 7.7 Books

- From release 3 the Reloading volumes (x1.5 to x8) are read by the Study rule (4.3); at the level-5 cliff, XP per event drops about ten-fold, so the benefit test usually favours reading volumes III to V before training on.

### 7.8 What this fixes in AutoAll's Train Reload

- Large magazines: no fixed 15 s or 30 s timers (AutoAll `AutoAll_Reload.lua:47`, `:629`); progress decides.
- Magazine never re-inserted, chambered round left, gun left in hand: restored from the receipt.
- Cleanup wiped on stop: restore runs after the stop, through the update loop, from a saved receipt.
- No spare magazine: `fill` with the seated magazine's type is not possible without ejecting, so the rule set offers `fill` on a borrowed spare, `cycle` when rack-free, or says what is missing.
- Loose-round guns: trained (they do give XP), with the chamber restored.

## 8. Phasing

Each release is independently shippable and keeps every existing test green (`tools/verify.py`). Tests follow the user's rule: outside-in, expected values from the game (vanilla Lua loaded from the install, as `tests/stock_queue.lua` and `tests/autopilot/water_sources.lua` already do with the game media path), then integration with game doubles (`tests/autopilot/contracts.lua` harness), then units; real-game checks in a disposable session (`tools/play.py`, the `tests/live` fixture, and `tools/server.py` for the loopback server) before release, with evidence kept as `docs/verification.md` describes. UI work in every release: written by Claude, reviewed by Claude, GPT review in parallel.

### Release 1 (0.13.0): registry and Reloading

- 1a, no behaviour change: `Activities.lua` with Yoga, Meditation and Cooking practice adapters; every surface in 1.8 reads it; `trainingPhase`/`endedTraining` through the registry; `Supplies.walk` extraction.
  - Tests: every existing suite unchanged; `tests/activities.lua` (the registry contract: each definition has an id, a perk or goal, methods with ready/step; every surface lists exactly the registry's ids; Kahlua lint through `tools/KahluaCheck.java`); `tests/supplies_walk.lua` (old and new traversals return the same entries on the existing fixtures).
- 1b: `Kinds.lua` (firearm, magazine, ammo), stock loans, `Receipt.lua`, `Runner.lua` with the stall watch, `Rates.lua`, `Firearms.lua`, `Activities/Reloading.lua`, the Reloading row, item menu, bar and completion card.
  - End to end in game (live fixture command `reloadcase <case>`): 30-round magazine with rounds; 100-round drum; magazine-fed gun with only its seated loaded magazine, chambered and not; spare empty magazine only; revolver; pump shotgun (chamber, rack once); double barrel; bolt action; rounds in a worn bag; rounds and magazine on a shelf 6 tiles away; rounds upstairs (after release 2); stop at every phase; quit and reload mid-load; zombie appears (wary, engaged); level 4 to 5 crossing; multiplayer client on the loopback server. Evidence per case: Reloading XP before and after, the receipt, and a world diff showing the starting state restored.
  - Integration (doubles, vanilla actions loaded from the install): a 100-round load never stalls; a stopped load restores counts; eject replaces the magazine item and the stock loan still returns it; a chambered pump shotgun restores to unchambered; the seated loaded unchambered magazine is never ejected; `Controller.stop` with a receipt owed keeps ticking and restores before returning loans; `Receipt.resume` after a simulated reload.
  - Units: method readiness and the rack-free rule; XP expectations equal to the vanilla constants (read from the loaded vanilla files, not retyped); stall allowances; receipt serialisation.

### Release 2 (0.14.0): the two gaps

- Food outlook as in 5.2; multi-floor scouting as in 5.1, with the "Floors to search" setting.
- Tests: in game, a three-storey house with the pantry on the ground floor and the survivor on floor 2 (`Controller.outlook` shows no severity 3; a food trip walks downstairs and back), a basement, a 10+ floor building (scan time logged, lazy expansion stops at the first floor with food), a ladder-only attic (never targeted), a meditating rank-6 survivor with no food (severity 2 with the Mindfulness line); integration with a double world of several z levels and stair squares (`tests/autopilot/nearby.lua`, `tests/scout_memory.lua` extended); units for `Floors.reachable` and the outlook severity table with expected numbers worked out by hand from the Lifestyle constants (`WellnessFacts.lua:35`).

### Release 3 (0.15.0): books and the N-way scheduler

- `Books.lua`, the `skillbook` kind and Study activity with the XP-side receipt; `Plan.lua`; plans in the UI (pick several activities, policy, goals); `both` becomes a preset plan; the Autopilot idle slot reads the idle list.
- Tests: in game, Reloading level 2 with volume II on a shelf (read first if the benefit test passes, then train, multiplier observed in `getMultiplier`), two perks with books, a book upstairs, too dark, illiterate; Reloading mixed with Yoga and Meditation in each policy, care interrupting each; integration: the old scheduler suites unchanged, plus N-way owed-turn and resource-filler cases; units: the benefit test against hand-worked numbers.

### Release 4: Fitness and Strength

- `Activities/Fitness.lua`, `Activities/Strength.lua` on `ISFitnessAction` queued directly (`ISFitnessUI:onClick`, `client/ISUI/ISFitnessUI.lua:306-312`), equipment exercises through `ISFitnessUI:equipItems`, stiffness limit, nutrition-gate detection by the XP watch.
- Tests: in game, squats to endurance moodle 3 then a Reloading filler until recovered, push-ups, dumbbells borrowed from a shelf and returned, soreness 12 game hours later limiting the next session; integration with an `ISFitnessAction` double; units for exercise choice per perk.

### Release 5: CraftKit

- `CraftKit.lua` and Carving, Knapping, Masonry, Carpentry (saw recipes), Tailoring recipes, Maintenance recipes, Electrical dismantle, Cooking prep crafts.
- Tests: in game per skill, one full chain from a stocked shelf with tools borrowed and returned and products sent to source; a dull knife stopping Carving with its reason; the surplus floor respected; integration on the recipe catalogue read from the installed scripts (expected XP from each recipe's `xpAward`).

### Release 6: inventory chores

- Fill magazines, Open, Rip, Sterilize, Mend, Tailoring patch loop, Wash, Carpentry barricade loop, recipe magazines, optional bandage practice.
- Tests: in game per chore with interrupted runs (every borrowed item returned, every changed item restored or listed); integration on the stock loans and receipts.

### Release 7: outdoor safety, Mechanics, generators

- `Shelter.lua` (hide and leave), the away-policy setting, the unsure countdown, Rejoin `safety` hold; `VehicleWork.lua` and Mechanics; generator repair.
- Tests: in game in single player and on the loopback server: a zombie walking into view while away (hide, then leave), while present (hands off), while unsure (countdown, key pressed, no action); Mechanics at levels 0, 1, 3 and 5 showing only 100% parts attempted and every removed part reinstalled after a stop at each phase; an alarmed car refused; a car another player stands by refused.

### Release 8: outdoor chores and stations

- Farming tend, fishing nets, check traps, haul logs; Smithing, Metalworking, Glassmaking, Pottery and Butchering through CraftKit with station handling.

### Release 9: experiments (opt-in, single player first)

- Sprinting jog loop, Nimble aim-walk, Tracking and Foraging search mode, rod fishing, VHS, Animal Care; each ships only after its in-game check passes, behind a setting labelled experimental.

## 9. Risks, open questions, and what to check in game first

### 9.1 Check before committing release 1

- Whether `ISLoadBulletsInMagazine` finds rounds in worn bags (`containsWithModule` and `RemoveOneOf(key, true)` recursion); the design assumes main inventory only and moves rounds there.
- Real single-player per-round times at speeds 1 to 4 for each reload action, and that a 100-round drum completes as one action.
- That item IDs survive save and load in single player and multiplayer (receipts depend on it), and how a client sees an ejected magazine's new ID.
- The hotbar re-attach call for a gun that was on the back or belt.
- The client path of `ISInsertMagazine:perform` racking, to confirm the rack-free rule holds on a server.

### 9.2 Check before later releases

- Floors: `getGridSquare` returning nil for a loaded chunk's empty level versus an unloaded one; how stair squares link floors (which square carries `HasStairs*` and where the top lands); the stock pathfinder planning across floors near the loaded edge; scan time in a 20-storey building.
- Books: whether re-reading a finished volume re-applies the multiplier at once.
- Leaving the game: the exact save-and-exit call, and whether a server keeps a disconnected character in the world.
- Mechanics: the API behind the mechanics window's success chance, and whether `getMechanicsItem` (the 24-hour record) is readable on a client; if not, Second Nature keeps its own saved record with the same keys.
- Fitness: queuing `ISFitnessAction` without the panel, and reading body-part stiffness from Lua.
- `getNumVeryCloseZombies` through walls (an engaged reading behind a wall would leave the game needlessly).
- CraftKit: reading `xpAward` from a `CraftRecipe` in Lua, and the cost of iterating `getAllCraftRecipes` (cache it once, as `Craft.catalog` does).
- Sprinting and Nimble: the unknowns listed in 6.3 and the Nimble row.

### 9.3 Risks

- Moving Yoga and Meditation under the general scheduler (release 3) touches the most intricate code in the mod; it is deferred, done behind the existing suites, and can stay an adapter forever if the suites show any drift.
- Receipts make a stop do more work after the stop; if a restore step cannot complete (origin full, unreachable), it must notice and wait, never loop; the same notice and wait rules as `Supplies.returnAction` apply, and the job ends with the receipt still owed and visible.
- Leaving the game is drastic; it is the default only for outdoor activities while away, it is announced by sound first, and it can be turned off.
- Fungible stock loans return the right number of the right type, not the same items; condition-bearing items (magazines have none that matter) must never use them.
- Performance: lazy kind filtering on large snapshots and multi-floor scans are bounded by caching and lazy floor expansion; measure in the biggest building before release 2.
- Coexistence: while some users keep AutoAll, `Coexist.lua` stays; Second Nature's own activities count as optional work for `Coexist.owner` the way kitchen practice does.

### 9.4 Open questions for the user

- Default for "If zombies come while you are away": the design picks "Hide, then leave the game" for outdoor activities and "keep still" indoors with "leave after 5 s engaged"; is leaving the game acceptable as a default on servers you play with others?
- Should "Use materials" default to Surplus only (never the last N of a type) for every consuming activity, with N = 5?
- Should books be read for perks gaining XP from your own manual play (the AddXP observer), or only for activities Second Nature is running?

## Appendix: noticed outside this scope

- Care loans (food, books, tools borrowed by Autopilot) are not saved across reloads either; the receipt machinery could cover them later.
- `Supplies.report` (`Supplies.lua:847`) hard-codes the four kinds in its counts and text; it can read `Kinds` once release 1 lands.
- AutoAll's Generator finish path leaves the generator off and scrap in the inventory after a normal finish (`autoall-inventory.md` section 8); worth telling users who still run it.
