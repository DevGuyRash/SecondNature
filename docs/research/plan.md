# Plan: Second Nature's training and chores suite

This is the plan to approve before building. It merges two independent designs (`docs/research/design-a.md`, `docs/research/design-b.md`) under the user's own words in `docs/research/design-brief.md`. Where the designs disagreed, the decision below was made from the game's code, the mod's code and the research files, not by averaging. Paths are under `mods/SecondNature/common/media/lua/client/AutoMindful/` unless they start with `docs/`, `tests/` or `tools/`; vanilla paths are under the installed game's `media/lua/`. Line numbers are from 0.12.0 (`1dffe72`) and were re-checked for this plan. Nothing here was run in game; every claim that needs a game run is listed in section 9.

The user's words this plan answers (quoted from the brief, plus one later addition):

- "I want you to go ahead and recreate all of AutoAll. This includes training, phishing, mechanics, pretty much every single thing AutoAll is capable of, and the ones that it's not, within reason."
- "It should be able to train all of them sequentially or asynchronously. It should still have autopilot kicked in to take care of the user while it's doing everything. And if it sees a zombie, it should go somewhere and hide or log off, for example."
- "Something I think we need to expand is our capability to read the relevant skill books for anything currently being trained at the appropriate intervals."
- "It's also very important that this gets built generically. [...] we don't want to recreate it because single source of truth logic is king."
- "it fails with training reloading with large capacity magazines and ones that don't have magazines"
- Added later: "This one is conditional on the w900 mod or whatever it's called but it allows combining and then taking apart two tires over and over for welding XP".
- Added after approval: "Also be sure to take more from the guide for leveling at various skill levels. Like while leveling foraging it can also level masonry and knapping and carving and others if the tools are available."
- Added after approval: "Can also set a point of origin and wander distance too for outside ones that require roaming".

## 1. Summary

Second Nature gains one list of everything it can do: every skill it can train and every chore it can run. The player ticks the skills and chores they want, sets a target level, picks how to rotate them (take turns, behind first, nearest to done, or one after another) and presses Start. Autopilot then looks after the survivor exactly as it does today (food, drink, wounds, pain, sleep, Lifestyle needs, cooking) and spends the rest of the time on the chosen training. If the player picks one skill, it is a plan of one.

Every activity finds what it needs with the scouting that already exists: in the hands, the inventory, worn bags, bags inside bags, the floor and bags lying on it, nearby shelves, other floors of the same building, remembered shelves, and unexplored containers. Nothing new searches the world; activities only say which items they want.

Every activity puts things back. Before it changes anything it saves a receipt of how things were (a gun's magazine and chamber, where the rounds sat), and that receipt is restored on every stop, after loading a save and after a rejoin. Borrowed things go back where they came from, including rounds and magazines the game recreates as new items, which are returned by type and count.

Work is judged by progress, not by timers: a 100-round drum that takes a minute to fill is fine because its round count keeps rising. A method that keeps earning no XP when the game's odds say it should is set aside with the reason.

Skill books are read for whatever is being trained, one at a time, when reading saves more training time than it costs or when the survivor is waiting anyway (resting, idle). Success is checked by the game's own multiplier and page count.

Safety is a ladder: carry on, keep still, go indoors, and, only while the player is away, log off, holding Second Nature's own auto-rejoin so it does not walk back into the zombies. When it cannot tell whether the player is there, it sounds an alert and gives 15 seconds to press any key before it acts.

Two reported problems are fixed on the way: scouting searches the other floors of the survivor's building that stairs connect, and the "No food it could use" alarm becomes a forecast of how long until hunger matters, which counts unexplored containers and treats Mindfulness as a buffer, never as food.

Reloading ships first. It trains with an empty magazine, by filling and emptying a magazine, or by loading and unloading a loose-round gun (revolvers and shotguns do give XP), picks whichever earns most, and puts the gun back exactly as it was. Then come floors and the food forecast, books, several-skill plans, the safety ladder, Fitness and Strength, inventory chores, the crafting skills (including any reversible recipe loop that loaded mods add, such as the tire combine and split the user mentioned), Mechanics, world chores, and finally running and the attended experiments. Twelve releases, each usable on its own.

Some skills cannot be trained without live zombies (Aiming, the six melee skills, Sneaking, Lightfooted). The list shows them with the reason and offers what is reasonable instead (their books, and reloading between the player's own shots).

## 2. Decisions

### 2.1 The six known disagreements

1. Runner: one runner inside Autopilot (design B), with Yoga and Meditation kept on today's `train()` path until a later release proves the move (design A's caution). Evidence: today's training branch runs only a subset of care (`care`, `lifestyleCare`, pain, reading, `practiceCare`, `waitForSleep`, `Controller.lua:3605-3633`), while Autopilot's `Recovery.advance` runs the whole chain including the kitchen, meals, dressings, top-ups and refills (`Recovery.lua:1086-1159`). The user asked for Autopilot "to take care of the user while it's doing everything", so the plan runs in Autopilot's state, in one slot of `Recovery.advance`, and gets every care step for free; a second runner beside the Controller would either duplicate that chain or run with less care. Autopilot already pauses, rather than ends, when the player walks, aims or attacks (`Controller.recoveryInterruption`, `Controller.lua:1013-1062`) and backs off instead of stopping when something fails (`Controller.giveUp`, `:437`), which is the right behaviour for long plans. Yoga, Meditation and Train Both enter the registry in release 1 as adapters that call today's code unchanged; Train Both becomes a preset plan only in release 5, with `tests/training_cycle.lua`, `tests/training_scheduler_integration.lua` and `tests/training_resume.lua` passing unchanged as the oracle, and stays an adapter if they show any drift.
2. Item search: registered item predicates ("wants") passed into the scans that exist (design B), not a new traversal (design A's `Supplies.walk`). Evidence: the three traversals differ on purpose: `scanSupplies` recurses only into owned bags and treats floor items by reachability (`Supplies.lua:121-197`), `findCareItem` searches depth 8 with a 2048-item cap and refuses favourites (`:223-268`), and the scout probe checks presence and room. Folding them is a refactor the feature does not need and would put every care path at risk. The user's words were "we don't want to recreate it": adding one optional `wanted` argument to `Supplies.scan` and `Nearby.scan` and one branch to `Nearby.find`, `Supplies.scoutProbe` and the `ScoutMemory` whitelist gives every location the user listed from the code that already covers it. Unifying the traversals is noted as a later cleanup (section 9.4).
3. When books are read: for the perks the plan trains, the perks of Autopilot's idle practice, and (setting, default on, open question 3) any perk that gained XP in the last 24 game hours, read when the time saved on the rest of the band is more than the reading time, or at any moment the survivor is waiting anyway (design A's test, plus design B's rest windows). Design B's "multiplier below max and a quarter of the band left" rule reads when it does not pay. Worked example from the game's numbers: at Reloading 0 the useful volume is Vol 1 (x1.5, 220 pages, `skill-books.md`); filling a magazine earns about 1.6 raw XP a second (`rules-physical-combat.md`), x0.25 without boost points, about 0.4 XP a second, so the 225 XP of levels 1 and 2 take about 9 real minutes and the book saves about 3; reading 220 pages at 2 game minutes a page takes about 7 game hours, about 18 real minutes on a one-hour day. B's rule reads it; the benefit test does not, unless the survivor is resting anyway. From Reloading 5 the XP per event falls about tenfold, so the test always reads Vol 3 to 5. The recent-XP set is built by polling perk XP, not from the `AddXP` event, because on a server that event fires only on the server (`SkillDecay.lua:13-19`).
4. Presence: design A's alert and 15-second "press any key" countdown, used only before a drastic rung (log off, or walk to shelter) and only when the player is neither clearly present nor clearly away. Evidence: `Presence` knows input age and the AFK pin (`Presence.lua:37-75`) and "away" means 1 to 10 minutes without input (`Options.awayMs`); between 10 seconds and that, it cannot know, which is the user's own point ("we don't know if they're always AFK or not"). Design B treats that band as present, so a player who stepped away two minutes ago would never be logged off. Asking briefly, then acting, answers it. A player with input in the last 10 seconds is never logged off or walked away.
5. Reloading methods: the three methods both designs share (insert and eject, fill and empty a magazine, load and unload a loose-round gun), with design A's rack-free rule for the gun and design B's in-place restore on danger. Evidence: `ISInsertMagazine` queues a rack only when no round is chambered and the magazine holds at least one shot (`shared/TimedActions/ISInsertMagazine.lua:52` single player, `:134` client). So a seated magazine is ejected for training only when re-seating it cannot rack (the gun is chambered, or the magazine holds less than one shot); a loaded magazine in an unchambered gun is never touched and training uses a spare. Design B instead removes the queued rack before it starts, which it lists as a risk itself; A's rule needs no race. Exact counts use the game's own stop: `ISLoadBulletsInMagazine:isLoadFinished` stops when the main inventory holds no more rounds (`ISLoadBulletsInMagazine.lua:59`), so staging exactly the missing rounds there loads to exactly the original count. Section 6 has the details.
6. Roadmap: twelve releases, in the order of section 7. Design A's nine bundle the safety ladder with Mechanics and the books with the several-skill scheduler; design B's twelve keep each of those separate. Separate is smaller and each piece is useful alone (books help a plan of one; the safety ladder helps Autopilot and every indoor plan), which matches "landing small changes that each merge once their checks pass". The order differs from B: the safety ladder comes before Fitness because a long AFK exercise plan is the first one players leave alone for hours.

### 2.2 Other disagreements found and settled

7. Registry contents: one `Registry.lua` for every startable thing, including Autopilot and First aid as job entries (design B), because the brief's agreement is "a single registry for every surface" and `Jobs.list` today hard-codes Autopilot beside the trainings (`Jobs.lua:119`).
8. Stall budget: a step is stalled after `max(15 s, 4 x the measured time per progress change)` without a change, seeded from the game's timing divided by the survivor's speed (design B). A's tighter `max(8 s, 3x)` saves little and false stalls are exactly AutoAll's large-magazine bug (`AutoAll_Reload.lua:47`, `:629`).
9. XP watch: a method is set aside only when its run of zero-XP units would happen less than once in a thousand by the game's own odds (design A). B's "three steps with no XP" is wrong for low-chance methods: an insert from Reloading 5 awards XP one time in three (`ISInsertMagazine.lua:80-92`), so three misses in a row happen 30% of the time.
10. Rates: XP per real minute is measured per activity, method and level during the session and kept on the plan, seeded from the game's action timings and XP rules (design B's estimate, A's measurement). It is not saved with the survivor (A's `Rates.lua` persistence): seeds are always available, and saving would send mod data on a server every turn.
11. Policies: today's three (take turns, behind first, nearest to done) plus one after another (design B). A's "most XP per minute" and "what is at hand" are not asked for and are dropped.
12. Turns: a turn is the activity's natural unit, held for at least 5 real minutes under take turns (design B; A's 10-minute turns were not tied to anything), and Lifestyle practice ends with its native session as today. When a turn moves to another activity, only hands and equipment are restored; borrowed supplies stay deferred until the plan no longer includes that activity, so ammunition is not carried upstairs every few minutes (design B).
13. Exposure: three classes, `still`, `moving`, `outdoor` (design B), plus `unattended = true|false`. Activities that make world sound (barricading 20 tiles, `ISBarricadeAction.lua:72-73`; mining; gunfire) are `unattended = false`. No noise-budget setting (B) and no extra zombie-radius read (A's `Danger.within`): outdoors the ladder already acts on the first zombie seen.
14. Floors: the stair-connected floors of the survivor's building, scanned only through that building's rooms within the horizontal radius (B's cost bound with A's stair rule), behind a tick "Search other floors of this building" (default on). A's lazy floor-by-floor expansion and five-step setting wait until scan time is measured in a 20-floor building (section 9). Ranking: horizontal distance plus a per-floor cost until `ScoutMemory` has a measured trip time for that stop, then the measured time (B).
15. Loans: stock loans (type, count, origin) return from the main inventory, never favourites, through the same reachability and room checks as item loans; origins are saved with `ScoutMemory.storageSuffix` (`ScoutMemory.lua:108`) plus a new resolver so a receipt finds the shelf after loading.
16. Danger with a gun in training: at wary (a zombie in view), Reloading runs its in-place restore first (re-seat the original magazine, about 2 seconds, quiet), then keeps still; at engaged, hands off and the alert says what state the gun is in (B's "combat ready" at wary, A's hands-off at engaged), because `Danger.read` already separates "stay put" from "hands off" (`Danger.lua:7-14`).
17. Stop: Stop ends the job, plan and Autopilot together, as today; Switch to Autopilot drops the plan and keeps care going. Restores and returns still run after Stop.
18. Ammo boxes: Reloading does not open boxes in release 2; the row says "Needs loose rounds (2 boxes of 9mm nearby)". Opening and repacking is the Open chore's job (release 8) and then Reloading may use it.
19. Infeasible skills are listed, greyed, with the reason and the alternative (their books), so the player sees why rather than wondering (design B).
20. Reversible craft loops (the user's later addition): the craft kit reads every recipe the running game loaded, vanilla and mods, and discovers loops automatically; nothing names a mod. Vanilla Smithing loops of that shape (design B's bar to halves and back, if the installed recipes contain the reverse) are found by the same rule. Details in sections 3.8 and 5.

## 3. Architecture

### 3.1 Modules

| Module | Owns | Release |
|---|---|---|
| `Registry.lua` | `define` (validates once, logs a bad entry, never throws), `get`, `all(kind)`, `startable(player)` with `check(player, id)`, `skillsOf(plan)`, `forPerk`, `phaseLabel`, `isWorkPhase`; requires each declaration from an explicit list (Kahlua cannot glob) | 1 |
| `Activities/<Name>.lua` | one declaration per activity: data plus a few functions | 1+ |
| `Wants.lua` | registered item predicates: `define{id, match, label}`, `get`, `bind(base, param)` for ids such as `rounds:Base.Bullets9mm` | 2 |
| `Runner.lua` | the plan: choose the entry (through `TrainingCycle.choose`), choose the method, fetch wants through `supply`, queue steps through `ownBatch`, verify by the world, stall and XP watch, turns, restore order, rates | 2 |
| `Receipt.lua` | save, resume and clear receipts and plan loans (`Saved.set`), re-resolve items by ID and origins by storage identity | 2 |
| `Firearms.lua` | Reloading's kit: wants, setups, steps, rates, capture, restore | 2 |
| `Floors.lua` | `Floors.reachable(origin, square)` and the floor set for a scan | 3 |
| `Books.lua` | the useful volume per perk, the benefit test, the recent-XP set, the `book:` wants | 4 |
| `Shelter.lua` | the safety ladder's rungs: hide indoors, the countdown, leave the game, the Rejoin hold | 6 |
| `Exercise.lua` | Fitness and Strength on `ISFitnessAction` | 7 |
| `CraftKit.lua` | methods made from the game's loaded craft recipes, including reversible-loop discovery | 9 |
| `Chain.lua` | the material graph (section 3.9): which activities' products and byproducts feed which methods, from declarations and loaded recipes; riders and their surplus check | 9 |
| `VehicleWork.lua` | Mechanics and generator work | 10 |

No `Plan.lua`: `TrainingCycle.choose` is generalised to N entries instead (section 4.2). No `Kinds.lua`, `Rates.lua` or `Supplies.walk` (decisions 2 and 10).

### 3.2 Data shapes

```lua
-- Plan, on the existing Controller state, inside Autopilot (state.recovery = true)
state.plan = {
  entries = {{id = "reloading", goal = 10, status = "running", reason = nil}, {id = "meditation", goal = 10}},
  policy = "alternate",              -- alternate | lowest | closest | sequential
  owed = nil, lastCompleted = nil,   -- TrainingCycle's turn debt, generalised
  current = {id = "reloading", method = "fill", setup = {...}, turnEndsAt = ms, strikes = {}, zeroRun = 0},
  rates = {["reloading:fill:3"] = {xp = n, ms = n, units = n}},
  explicit = true,                   -- the player chose it; false for idle practice
  roam = {origin = {x = n, y = n, z = n, pointX = n, pointY = n}, radius = 30, set = "start"},  -- section 4.9; origin from rememberOrigin; set = "start" | "player"
  riders = {carving = {feeder = "foraging", method = "craft:<recipe>", fed = {itemId, ...}, used = {["<fullType>"] = 6}}},  -- section 3.9
}
-- Resume string through Recovery.rememberJob (Recovery.lua:194): "plan:reloading,meditation|alternate"
-- The roaming origin and distance are saved beside it with Saved.set (AutoMindfulRoam = {x, y, z, pointX, pointY, radius, set}), so a reload or rejoin roams from the same place

-- Receipt, saved with Saved.set under one key before the first change
player:getModData().AutoMindfulReceipt = {v = 1,
  receipts = {reloading = {startedAt = ms, stage = "work", hands = {...}, gun = {...}, magazines = {...}, rounds = {...}}},
  loans = {{fungible = true, fullType = "Base.Bullets9mm", count = 30, origin = {x, y, z, suffix}, activity = "reloading"},
           {id = itemId, origin = {bag = itemId}, activity = "reloading"}},
}

-- A want
Wants.define{id = "magazine:Base.9mmClip", label = "a 9mm magazine",
  match = function(player, item) return item:getFullType() == "Base.9mmClip" end}
```

Receipts hold only numbers, strings and booleans. Containers are `{x, y, z, suffix}` from `ScoutMemory.storageSuffix`, carried bags `{bag = itemId}`, floor items `{x, y, z, offX, offY, offZ}`.

### 3.3 Declaring an activity

Only `id`, `kind` and `title` (or `skills`, from which the title comes) are required.

```lua
{
  id = "reloading",            -- also its work phase and its log code
  kind = "training",           -- job | training | chore
  skills = {"Reloading"},      -- perk ids, resolved with Perks[id] at use; bars, cards, books follow
  title = nil,                 -- nil: the game's perk name (Theme.skillName)
  icon = nil,                  -- nil: the perk icon (Hud/Metrics.lua skillIconPaths)
  exposure = "still",          -- still | moving | outdoor
  unattended = true,           -- false: pauses itself while the player is away
  restful = true,              -- costs no endurance: may fill rest windows
  idleAtMax = false,           -- keeps practising at 10 (Meditation, Yoga; Fitness/Strength only to undo decay)
  minTurnMs = 300000,
  roams = false,               -- true: works inside the plan's roaming circle and returns to its origin (section 4.9); only with exposure moving or outdoor
  produces = function(ctx) end, -- item full types and tags it may yield at this level, read from the game's tables (section 3.9); CraftKit methods derive it from the recipe
  wants = function(ctx) end,   -- want ids it may fetch; also the "Needs:" text
  methods = {...},             -- in preferred order; ordered at run time by rate
  capture = function(ctx) end, restore = function(ctx, receipt) end,  -- for activities that change things
  ready = function(ctx) end,   -- ok, reason: native admission (Lifestyle gates, endurance)
  run = nil,                   -- adapters only: drive a native practice instead of methods
  menu = function(player, item) end,  -- optional right-click entry on an item
  settings = {...},            -- Options rows, created from the registry with stable ids
  phases = {...},              -- DecisionHistory labels
}
-- A method
{ id = "fill", label = "Fill and empty {magazine}", levels = {0, 10},
  choose = function(ctx) end,   -- setup (items, each want at hand / fetchable / missing) or nil, reason
  safe = function(ctx, setup) end, -- ok, reason, safeFrom: level-dependent risk read from the game
  rate = function(ctx, setup) end, -- seed: raw XP and ms per unit from the game's timings and XP rules
  odds = function(ctx) end,     -- chance of XP per unit, for the XP watch
  step = function(ctx, setup) end, -- {phase, message, queue = fn, progress = fn, unitMs = n, verify = fn}
}
```

Reloading, the first declaration:

```lua
-- Activities/Reloading.lua: returns its declaration; Registry.lua requires each
-- declaration from its explicit list and defines it (an activity file never
-- requires the Registry, which would be a require cycle in the game's load order).
local Firearms = require "AutoMindful/Firearms"
return {
  id = "reloading", kind = "training", skills = {"Reloading"},
  exposure = "still", unattended = true, restful = true,
  wants = Firearms.wants,                  -- gun, magazine:<type>, rounds:<ammo key>
  methods = {
    {id = "loose",  label = "Load and unload {gun}",
      choose = Firearms.looseSetup,  rate = Firearms.looseRate,  odds = Firearms.looseOdds,  step = Firearms.looseStep},
    {id = "fill",   label = "Fill and empty {magazine}",
      choose = Firearms.fillSetup,   rate = Firearms.fillRate,   odds = Firearms.fillOdds,   step = Firearms.fillStep},
    {id = "insert", label = "Insert and eject {magazine}",
      choose = Firearms.insertSetup, rate = Firearms.insertRate, odds = Firearms.insertOdds, step = Firearms.insertStep},
  },
  capture = Firearms.capture, restore = Firearms.restore,
  menu = Firearms.menu,                    -- "Train Reloading with this" on a gun or magazine
  phases = {reloading = "Reloading for practice", ["reloading-restore"] = "Putting the gun back as it was"},
}
```

Yoga as an adapter (release 1, no behaviour change): `{id = "yoga", kind = "training", skills = {"Yoga"}, progress = Progress.yoga, idleAtMax = true, restful = false, ready = P.yogaAdmission, run = function(ctx) return P.train(ctx.player, ctx.state, "yoga") end}`; Meditation the same with `meditationGate`; Cooking practice wraps `Kitchen.practice` as an idle entry.

### 3.4 One step, end to end

1. Choose: `TrainingCycle.choose` picks the entry; the entry's methods are filtered by `levels`, `safe` and `choose`, then ordered by measured rate (seed until measured).
2. Fetch: wants that are fetchable go through `P.supply(player, state, wantId)` (`Controller.lua:2237`), so trips, unknown-container inspection, scout backoff (`Controller.scoutCooling`), route rejection (`SurvivalRoute`) and the walk home are today's. For a want, "use" means keep: the loan gets `defer = true` and `plan = true`.
3. Capture: once per activity per plan, before the first change, `Receipt.save`.
4. Queue: `P.ownBatch(player, state, phase, message, step.queue)` (`Controller.lua:752`): ownership, foreign-action yielding, the cooperative window and logging stay as they are.
5. Watch: each tick reads `step.progress()` and the owned head action's job delta; either moving resets the stall clock (decision 8). Paused time, inspection windows, foreign actions and walking do not count, as in `Controller.stallTime` (`:4315`).
6. Verify: when the batch ends, `step.verify(before, after)` and the skill XP decide success; a drained queue never does. The unit updates the rate and the XP watch (decision 9).
7. Turn end: at the goal, at `minTurnMs` under take turns, or when no method is ready; hands and equipment restore, supplies stay deferred (decision 12).
8. Restore and return: when the plan drops the activity, on Stop, after loading or a rejoin, `restore` steps run as owned, verified actions until it returns nil, then `returnBorrowed` returns loans. The receipt is cleared only when the final check passes; a step that fails three times leaves a visible notice and stops retrying.

### 3.5 Integration points

| Where | Change | Release |
|---|---|---|
| `Controller.lua:48-53` `modeTitles`, `tierModes`, `practiceClasses`; admission `:4882`, `begin` `:4920` | read the registry; `begin` builds `state.plan` with `state.recovery = true` for `plan:` jobs; legacy modes kept | 1, 2 |
| `Controller.lua:94` `trainingPhase`, `:4846` `endedTraining` | `Registry.isWorkPhase(phase)` | 1 |
| `Controller.lua:329-363` `showSessionEnd` | loops `Registry.skillsOf(state.plan)` | 1 |
| `Controller.lua:398` `stop` | leaves an owed receipt in place | 2 |
| `Controller.lua:4379` `update` early return | also keeps ticking while `Receipt.owed(player)` | 2 |
| `Controller.lua:4869` before `returnBorrowed` | `Runner.restore(player, state)` first (rounds leave the magazine before they go back to the shelf) | 2 |
| `Controller.lua:5191` `resumeAfterLoad` | `Receipt.resume(player)` before any job resumes | 2 |
| `Controller.lua:5316` death | `Receipt.forget(player)` | 2 |
| `Controller.lua:5327` `Recovery.bind` | parts gain `train`, `stand`, `clearOwned`, `returnBorrowed`, `meditationGate`, `yogaAdmission` for the Runner and adapters | 1, 2 |
| `Controller.lua:1588` `useSupply`, `:2237` `supply` | keep mode for wants; `book:` wants read with `ISReadABook` (`:1626-1629`) | 2, 4 |
| `Controller.lua:3891-3893` reading receipt | skill books: multiplier or pages rose, not boredom fell | 4 |
| `Recovery.lua:1150-1151` | the explicit plan runs here, after care, sleep, away-only supplies, look inside, refill and water; idle entries (cooking practice first) run where `Kitchen.practice` runs, behind the same `searchNearby` and `explore` gates | 2 |
| `Recovery.lua:101-102` `essential` | adds the in-place restore phase, so danger does not pause it | 2 |
| `Recovery.lua:194` `rememberJob` | reads and writes `plan:...` beside the legacy strings | 2 |
| `Supplies.lua:121` `scanSupplies` via `Supplies.scan` (`:951`) | optional `wanted`; matches go to `result.wanted[id]` with the usual `{item, owned}` entries | 2 |
| `Supplies.lua:451` `scoutProbe`, `:535` `choose` | a want branch after the presence and room checks | 2 |
| `Supplies.lua:732` `loan`, `:788` `returnAction` | `Supplies.loanStock`; a fungible branch in `returnAction` | 2 |
| `Nearby.lua:56-60` scan, `:194-197` find | optional `wanted` (cache key gains the sorted ids); the find whitelist accepts registered wants | 2 |
| `ScoutMemory.lua:7` | the `supplies` whitelist accepts registered wants | 2 |
| `ScoutMemory.lua:108` | `storageSuffix` reused; new `resolveStorage(x, y, z, suffix)` | 2 |
| `Nearby.lua:60`, `:150`, `:197`; `Controller.lua:2019-2023`, `:2127-2136`, `:2171-2174`, `:4763`; `Recovery.lua:267-272`; `ScoutMemory.lua:230-246`; `ActionYield.leftArea` | z pins replaced by `Floors.reachable`; nil off-floor squares are "no square", not "unloaded"; our own trips may change floor | 3 |
| `Outlook.lua:97`, `:157-159`; `Recovery.lua:1031-1032` | time-to-trouble forecast; the farewell alert only at severity 3 | 3 |
| `Options.lua:59`, README line 78, `docs/upstream.md:53` | "same floor" wording | 3 |
| `Rejoin.lua:140` `hold`, `:540-547` notes | hold reason `danger` and its note | 6 |
| `Craft.lua:54` `catalog`, `:163` `logic` | `catalog(filter)` instead of Cooking only; `logic` reused for the game's can-craft test | 9 |
| `Controller.lua:1659-1681` `atOrigin`, `rememberOrigin`, `resolveOrigin`; `:2145` `returnToOrigin`; `:1894-1903` the origin circle in `nearbyTarget` | exposed to the Runner through `Recovery.bind` parts, not copied; while the plan roams, a trip's origin is the plan's roaming origin (section 4.9) | 11 |
| `WorldMenu.lua:35` `fillJobs`; `Options.lua:143` beside `searchRadius` | "Set roaming origin here" on a square; the wander distance setting | 11 |
| UI: `Jobs.lua:13-19`, `:119`; `Views.lua:94-128`, `:202-275`, `:500-519`; `Window.lua:81-83`; `Progress.lua:30`; `Options.lua:208-225`; `DecisionHistory.lua:5-30`; `WorldMenu.lua:35` | read the registry and the plan | 1, 2, 5 |

### 3.6 Reused unchanged

`ownBatch`/`ownAction`, `loanFor`, `returnBorrowed`, `Supplies.transfer`, `watchLoan`, `finishLoan`, excursions and the unknown-container stage, `scoutCooling`/`noteBlindTrip`, `SurvivalRoute`, `Storage.permitted` and `containerReachable`, `Grid`, `Fetch`, `Danger.read`, `Presence`, `Recovery.permit`/`optionalWork`, `threatYields`, the care chain, `BagPark`, `MaskRestore`, `CompletionHUD`, `SkillDecay`, `Saved.set`, the resume and rejoin machinery, the Options/ModOptions plumbing.

### 3.7 Finding items

- Order of preference for every activity: in hands, main inventory, worn bags, bags inside them, floor and adjacent containers and bags on the floor, known stock in the radius (now other floors too), remembered stops, unexplored containers.
- "Nested on the floor": a bag lying on the floor is opened one level, as the game's loot window does; an item two bags deep on the floor is reported ("in a bag inside the duffel on the floor") and not fetched (open question 6).
- Blind trips stay bounded by `scoutCooling` and `noteBlindTrip`; safehouse rules apply to every want through `Storage.permitted`.

### 3.8 The recipe kit and reversible loops

- `CraftKit` reads `getScriptManager():getAllCraftRecipes()` once per session (as `Craft.catalog` does, `Craft.lua:54`), which includes every recipe from every loaded mod. For each recipe it keeps: consumed inputs, kept tools (`isKeep`/`isTool`), outputs, XP award per perk, required level, time, and whether it needs a station or fire.
- Which recipes a level allows: the game's own can-craft test (`Craft.logic`), so the required level, recipes known from magazines, `AutoLearnAny` levels and any early-use rule the game applies all come from the game, not from a table. The kit re-ranks at every level-up, because a level unlocks recipes (Carving's fork, Knapping's drill, Glassmaking's jar) and changes rates: crafts run about 5% faster per level above the requirement, Knapping's flake gives a bonus flake at `level/11`, and Tailoring's unpick returns the patch at `10 + 5 x level` percent (`rules-crafting.md`). The rows of section 5.2 are what this rule picks from the vanilla recipes at each level; a loaded mod's better recipe replaces a row by itself.
- Straight methods: recipes whose XP goes to the perk, ranked by the XP of the whole chain per scarce unit consumed (the plank, nodule, clay, stone or charge the allowance counts), then by measured XP per minute; methods that consume nothing rank by XP per minute alone. Chains whose outputs feed the next recipe count as one method (plank to 12 handles to 12 spoons to 12 forks is about 370 XP per plank, where the handles alone are 10). This is the guide's per-level advice made generic: it ranks by XP per plank, per nodule, per clay and per charcoal too.
- Reversible loops: from the recipe graph (consumed item types to output item types), find pairs, and cycles of up to three distinct recipes, each run a whole number of times (the guide's Smithing nails loop is one cut of a chunk into pieces, five nail crafts and one extraction), where the outputs of the cycle give back every consumed input, at least one recipe awards XP, tools are kept, and the only net consumption is uses of drainable items (fuel, propane, thread, tape) inside the player's material allowance. Each loop becomes a method of every perk it awards, ranked by XP per net consumed unit (per charcoal, per torch use, per thread use), then by measured XP per minute. Nothing names a mod: the user's example ("combining and then taking apart two tires over and over for welding XP", from a mod not installed here) becomes a Metalworking method by itself whenever that mod is loaded, and any vanilla loop of the same shape is found by the same rule (Smithing's halves and quarters, `ForgeBarIntoHalves` with `Forge_Bar_Half`; chunks to block with the torch cut back; Tailoring's sack sewn and ripped, if the installed recipes contain both directions).
- Stations: every Smithing recipe is a forge `craftRecipe` (`CraftBench`), so Smithing loops are station loops (release 11) even where the guide says "without a furnace". Stationless loops are those whose recipes need only a surface and kept tools: torch cuts and rejoins, sewing and ripping, the improvised lighter, and mods' loops such as the tire pair (release 9).
- Products that are another activity's inputs or tools (planks, handles, stones, bones, scrap, a sheet mold, a blowing pipe) feed chained training (section 3.9).
- Safety checks, all world-verified after every cycle: the inputs came back (count by full type before and after); their condition did not fall (a loop that loses condition is limited to a floor the player sets, default "no loss", and never runs on favourites, worn, equipped or installed items); outputs were not lower quality; tools' condition is tracked and the loop stops before a tool would break; recipes with Lua callbacks may randomise outputs, so the first cycle's world diff decides, and a loop that lost anything beyond the allowance is blocked for the save with the reason (saved in mod data, so it is not retried every session). Intermediate items inside a loop may come out at low condition (Smithing's `minorCondition` gives 5-9% at level 0); that does not matter while they go back in, and only the returned inputs are checked.

### 3.9 Chained training: the material graph

- What feeds what is derived, never listed as pairs. An activity may declare `produces(ctx)`: the item full types and tags it may yield at the survivor's level, read from the game's own loaded tables, so items that mods add to those tables count. Foraging reads the forage definitions the game loaded (`forageSystem` item definitions, filtered by `itemDef.skill <= level`, zone and month, `rules-survival.md`), Butchering reads `AnimalPartsDefinitions` and `ButcheringUtil` (meat, bones, leather, feathers), Trapping reads `TrapDefinition`, Fishing reads the fish and net tables, and every CraftKit method (Carpentry sawing, Electrical dismantling, Masonry breaking, each craft) takes its recipe's outputs, with `OnCreate` extras (dismantled parts, rags) learned from the first run's world diff. Consumers are every CraftKit method's consumed inputs and kept tools (full types and tags, from the recipe) and the wants of hand-written methods (Tailoring's patch fabric, generator repair's Electronics Scrap).
- `Chain.build(plan)` runs at plan start and after each level-up (a level changes what Foraging can find and which recipes the game allows): an edge joins a producer to every method whose inputs or tools match one of its outputs by full type or tag. Following edges up to three steps gives chains such as Foraging's branches to Carving's handles to Knapping's scythe blades, sawing's planks and long sticks to Carving, Butchering's bones to bone carving, dismantled scrap to generator repair, and stones to Masonry's blocks and Maintenance's whetstone.
- A method rides a producer when its perk is below 10 and below its goal if the plan has it; the player has not turned it off (section 4.2.1); its tools are at hand or fetchable as wants and pass the tool checks (not dull where the recipe says `IsNotDull`, not broken, condition tracked and stopped before a tool would break, as in 3.8); and every item it would consume passes the material rule the user chose (answer 2): surplus only, never favourites, worn, equipped or installed items, never the last 5 of a type (counted over the inventory and known stock in the radius), and never what Autopilot's care or a plan entry's wants have claimed (food and water first).
- Riders use what their producer brought into reach during this plan (item IDs recorded on `plan.riders[..].fed`) and existing surplus the material rule allows; they never fetch more of the chained material, so a chain cannot become a loop that eats stock. A chain that returns its own inputs is a loop only under 3.8's rule.
- When two riders want the same item (Knapping's and Masonry's heads both use flat stones), a perk in the plan beats one that is not, then behind first. Outputs go where craft outputs go (3.8, release 9), and the card counts them.

## 4. Behaviour the player sees

### 4.1 Choosing activities

- The Start list has one row per registry entry: icon, skill and level, target level (default 10), a badge ("Runs while you are away", "Only while you watch", "Outdoors", "Roams up to 30 tiles from the shed", "Single player only"), and either "Ready" or the reason in amber ("Needs a magazine and matching rounds: none within 10 tiles, 3 containers unexplored").
- Tick several rows and choose a policy to start a plan; click one row to start a plan of one. Chores sit in the same list under "Chores" and end when there is nothing left to do.
- Right-click the ground: Second Nature, Train, Reloading. Right-click a gun or magazine: "Train Reloading with this" pins that item.
- The last plan is offered first ("Again: Reloading, Meditation").
- Infeasible skills appear greyed with the reason and the alternative.

### 4.2 Scheduling

- `TrainingCycle.choose(policy, lastCompleted, owed, entries)` takes a list of `{id, needed, eligible, temporary, progress, allowCapped}`; the two-entry case behaves exactly as today and `tests/training_cycle.lua` runs unchanged through a two-entry adapter.
- Policies: take turns (round robin after each completed turn), behind first, nearest to done, one after another.
- Owed turns generalise unchanged: an entry the policy chose but whose gate is temporarily closed keeps its turn while another runs (today's Yoga bridge is this rule, `Controller.lua:3592-3602`).
- "Asynchronously" means interleaving by readiness, because the game's queue runs one timed action at a time: Fitness waits at Endurance moodle 2, books wait in the dark; while one waits, any ready entry runs, preferring `restful` ones (Reloading, books, Tailoring, Meditation) during endurance waits. Background chores (traps, nets, crops) are truly parallel because the world does the work; the plan only schedules visits.
- At the target an entry is done; it keeps running only if `idleAtMax`. When every entry is done: completion card, and Autopilot carries on ("Selected skills reached their targets. Autopilot stays on.").

#### 4.2.1 Chained training

- The rule: when an activity's products or byproducts are another activity's inputs, the plan trains the consuming activity alongside, from what the first one made or found, when its tools are available and the material rule allows (section 3.9). The user's example: Foraging's finds feed Knapping (flint), Masonry and Maintenance (stones), Carving (branches, twigs, saplings) and Pottery (clay, if the loaded forage definitions have it). The same rule, with nothing written per pair, makes sawing feed Carving, Butchering feed bone carving, Tailoring's leather recipes and Cooking, dismantling feed generator repair and improvised devices, and Pottery's sheet mold and blowing pipe become Glassmaking's tools.
- When riders run: the game's queue runs one timed action at a time, so "alongside" means in the producer's gaps: at the end of its turn, at the roaming origin between legs (section 4.9), and whenever the producer waits (darkness for Foraging, endurance, a closed gate). A rider whose perk is in the plan is simply that entry using the producer's surplus first, scheduled by the policy as usual. A rider whose perk is not in the plan takes only those gaps and never delays a ready plan entry; it ends when the surplus is used or its perk reaches 10.
- The player sees it: under a producer in the Start list, "Also trains with what it finds: Knapping, Masonry, Carving" with a tick per skill (default on; setting "Train other skills with what an activity makes or finds"), and the reason when one cannot run ("Masonry: needs a hammer and chisel"). In the Now tab the rider is a line under its producer: "Carving with the branches Foraging found (6 left, knife 80%)". The Log: "Knapped 4 flakes from the flint Foraging found; kept the last 5". The card: "Chained: Carving +130 XP, Knapping +60 XP, from 12 branches and 3 flint Foraging found; 12 spoons left in the duffel".

### 4.3 Autopilot care first

- The plan slot comes after every care step in `Recovery.advance` (food, drink, kitchen, meals, Lifestyle care, pain, top-ups, dressings, reading for boredom, relief practice, sleep, refills), so nothing in the registry can reorder care.
- A plan the player just started runs at once. After the player takes over (moves, aims, acts), it waits Autopilot's posture window (10 seconds) and resumes where the survivor stands; it walks back to a fixed place only for activities that have one (Mechanics at the car, the roaming origin for roaming activities, section 4.9).
- A contract test checks that a ready plan entry runs within a bounded number of decisions on a calm, fed survivor, so a future unthrottled care step cannot starve it.

### 4.4 Safety ladder and presence

| Danger (`Danger.read`) | Present | Away, `still` | Away, `moving` or `outdoor` |
|---|---|---|---|
| clear | run | run | run |
| wary (zombie in view) | pause optional work in place, alert once; Reloading re-seats the magazine first | keep still (today's rule) | log off (default); with "Hide first" chosen, walk to the roaming origin if it is indoors, else indoors, if no zombie is within 6 tiles of the first leg, else log off |
| engaged (chasing, very close, on fire) | hands off, alert with sound | log off after 3 seconds still engaged (default) | log off at once (default) |

- Unsure (input 10 seconds to `awayMs` ago) at a rung that would log off or walk: sound, banner "Zombies nearby: press any key within 15 seconds or Second Nature will log off", then act as away if nothing is pressed.
- Setting "If zombies come while you are away", shown beside the AFK button: Log off (default), Hide first then log off, Keep still only. With Keep still only, `moving` and `outdoor` entries pause while the player is away, because keeping still outdoors is not a plan.
- Logging off: sound and halo first, a log headline, a note saved for the next load ("Logged off at 14:32: zombies came close while you were away, practising Mechanics at the pickup"), the remembered job set to Autopilot (not the plan), Rejoin held with reason `danger` so the auto-rejoin waits for the player, then the game's own save-and-quit in single player or a disconnect on a server. Before leaving, only in-place restore steps that finish in a second or two run; the rest waits for the saved receipt.
- After danger, `still` entries wait today's 10 quiet seconds (`Controller.lua:993`), `moving` and `outdoor` wait 60 and come back from shelter to the roaming origin first.

### 4.5 Books

- Perks wanted: those of the plan, of the idle entries, and (setting, default on) those that gained XP in the last 24 game hours, found by polling perk XP. Recent-XP perks are read only in idle time, never instead of a plan turn.
- The useful volume: the item whose script has `LvlSkillTrained <= level + 1 <= MaxLevelTrained`, matched through `SkillBook[item:getSkillTrained()].perk` (Carpentry is `Woodwork`, FirstAid is `Doctor`, Foraging is `PlantScavenging`); skipped when `getXp():getMultiplier(perk)` already equals the volume's maximum or the perk is at 10. Modded books with `SkillTrained` work the same.
- When: the benefit test of decision 3 (rate measured, else seeded); or any wait (endurance rest, a gate closed, nothing else ready). Not when too dark, illiterate or driving; the row says why.
- How: one book at a time, the largest expected saving first, fetched through `supply("book:<skill>:<level>")`, read with `ISReadABook` in an owned batch, returned through its loan before the next. A partly read copy is preferred (`getAlreadyReadPages`).
- Receipt: pages rose or the multiplier rose; finished when pages reach the book's count. Boredom reading keeps excluding skill books (`Supplies.lua:31`).
- The row shows "Vol 2 read, x2.5 until level 4" or "Reads Vol 3 next (shelf upstairs)" or "No Vol 3 found".

### 4.6 Floors

- The radius stays a horizontal circle from the training spot. Indoors, the floors searched are the survivor's building's floors (`getBuilding():getDef():getMinLevel()` to `getMaxLevel()`, clamped to -32..31) that stairs connect to the survivor's floor; off-floor squares are visited only inside that building's rooms. Outdoors, only the current floor.
- Stairs connect floors (`HasStairs*`, `HasStairTop*`); ladders, sheet ropes and windows are never routes. Stock `ISPathFindAction` walks across floors; a failed path is a route rejection as today.
- Off-floor results are cached 10 seconds; the snapshot cache key includes the floor set.

### 4.7 The food forecast

- Hours to trouble = hours until hunger matters from the live hunger stat and the measured rate (`Outlook.hoursLeft`), plus known relief, plus the Mindfulness buffer: while `MindfulState >= 0.4`, `0.004 x effect` per game minute for the remaining minutes and the next tier, read live from Lifestyle (`WellnessInfo.mindfulnessAmounts`, `WellnessInfo.lua:370`). Zero below rank 6. The capability to earn it again is named, not counted.
- No known food but unexplored containers in range (other floors included): severity 1, "No food known yet; 6 containers nearby are unexplored. It looks when hungry."
- No known food and nothing unexplored: severity 2 with the forecast ("Hunger is fine for about 30 hours; Meditation holds it off about 4 more, without calories"); severity 3 only below 24 game hours.
- Seen but unusable food names the reason from `Consumables.inspect` ("Food nearby needs a can opener").
- The farewell alert fires only at severity 3; the hunger-gated "Very hungry" alert (`Recovery.lua:996-1008`) is unchanged.

### 4.8 Progress and reporting

- The Now tab shows one block per plan entry: icon, skill and level, XP bar with this session's gain, the method in words ("Fill and empty a 30-round 9mm magazine"), the measured pace ("about 38 XP a minute, level 4 in 22 real minutes"), the book chip, and a status: Running, Next, Waiting (reason), Blocked (reason), Done.
- The strip shows the running entry and "+2 more". The completion card lists every trained skill's gain, consumed materials, items returned and any restore that could not be exact ("The pistol is chambered now; it was not. Same 15 rounds.").
- Each entry's phases and reasons go through `DecisionHistory`, so the Log tab explains "Fetching 30 rounds from the shelf, floor 2" or "Skipped brakes: 65% at level 2; practises them from level 3".
- All UI work is written by a Claude model and reviewed by a Claude model, with a GPT review in parallel.

### 4.9 Roaming area

- Activities that move around outdoors (`roams = true`: Foraging's walk, Tracking, choosing a fishing spot and placing nets, trap rounds, hauling logs, crops and animals, the jog route, mining) work inside one roaming area per plan: an origin and a wander distance. It is not a new concept: the origin is today's training spot, the same `{x, y, z}` and exact foot point that `rememberOrigin` records for a care trip (`Controller.lua:1663`), taken where the plan starts. The player can move it from the world menu (Second Nature, "Set roaming origin here" on a square; "Roam from where the plan starts" puts it back). The wander distance is a setting beside the search radius: 10, 20, 30 (default), 50 or 75 tiles, horizontal from the origin; 30 lets Foraging space its spots the 20 tiles that pay most (`rules-survival.md`).
- Every target a roaming activity picks lies inside the circle: forage waypoints, tracking stands, the shore square, traps and crops tended, logs hauled, deposits mined. Anything outside is reported, not visited ("Nets: the nearest water is 44 tiles away; the wander distance is 30").
- Returning is today's return walk, `returnToOrigin` (`Controller.lua:2145`) with its retries, blocked-tile and permission handling. The survivor comes back between turns (entries that do not roam, and riders, run at the origin), for care (care trips leave from and return to the origin, as they already do from the training spot, with `Options.searchRadius` measured from it), at the end of the plan and after danger. The safety ladder uses it too: with "Hide first", shelter is the origin when it is indoors and the first leg is clear (section 4.4).
- Floors: the origin keeps its z, so a base on floor 2 can roam the yard. The legs out and back go by stairs through `Floors.reachable`, which release 3 puts in place of the same-floor refusal in `returnToOrigin` (`:2171`); the circle is horizontal around the origin's x and y, and outdoor scans use the current floor only (section 4.6).
- Chained training while roaming: finds are picked up only when a rider, Autopilot's care or the player's "Keep finds" tick wants them (Foraging XP is for spotting, not picking up), and only below the weight where Heavy Load starts. Riders run at the origin, where the tools are; what they leave stays with the survivor unless weight forces a drop in the origin's nearest permitted container, which the card names.
- Trapping: a trap's catch roll runs only while its square is unloaded, so the survivor waits at the origin or elsewhere out of range between rounds; if every trap stays loaded from the origin, the row says so.

## 5. Catalogue

"Unattended" follows section 4.4. Raw XP is before the boost (x0.25 with no boost points for most non-physical skills), traits, books and sandbox; the UI shows measured XP.

### 5.1 Every AutoAll feature

| AutoAll feature | Second Nature home | What is better | Release |
|---|---|---|---|
| Train Reload | `reloading` | large magazines by progress; loose-round guns; magazine re-seated; chamber and hands restored; receipts across stops and loads | 2 |
| Read | Books engine, plus a "Read" chore for every useful skill book and recipe magazine in reach | XP-side receipt; books returned on any stop | 4 (books), 8 (magazines) |
| Exercise (Muscle Manager) | `fitness`, `strength` | rests filled by restful entries; food, water, pain by Autopilot | 7 |
| Fill Every Magazine | `fill-magazines` chore on Firearms steps | magazines and rounds back on every stop path; rounds moved in bulk, not one transfer each | 8 |
| Train Tailoring | `tailoring` | unpicks only patches it added, tracked in the receipt across reloads | 8 |
| Repair (mend holes) | `mend` chore | garments off the body, mended, put back on | 8 |
| Rip | `rip` chore | favourites, worn and held items protected; outputs counted | 8 |
| Open | `open` chore | recipes matched exactly, not by substring; outputs back to source; ammo boxes repacked on request | 8 |
| Sterilize | `sterilize` chore | recipes found by output; alcohol and pot returned on every stop | 8 |
| Dismantle | Electrical through CraftKit | surplus devices only, never the only working radio or TV | 9 |
| Train Mechanics | `mechanics` | 100%-success parts only; 24-hour XP keys mirrored on servers; every part reinstalled | 10 |
| Fix Generator | `generator` chore | switched back to its on/off state; scrap returned | 10 |
| Farming | `tend-crops` chore | harvest, cure, water, sow; crops inside the roaming circle | 11 |
| Fishing nets | `nets` chore | check and re-bait; shore chosen inside the roaming circle | 11 |
| Haul Logs | `haul` chore | weight-aware loads from inside the roaming circle; logs feed Carpentry sawing as a rider | 11 |
| Clean | `wash` chore | water budget read live; self-washing stays with Lifestyle hygiene care | 11 |
| VHS | `media` chore | only below `LevelForMediaXPCutoff`; device state restored | 11 |
| Fishing rod | experimental, attended only | drives the vanilla state machine only while watched | 12 |
| Cook | already in Second Nature (Autocook, Kitchen, Dish, Craft; it also heats) | registry entry for cooking practice | 1 |
| Medicine | already in Second Nature (First aid, Treat) | stitch, splint, disinfect, bandage | done |
| Fast-forward | open question 4 | | 5 if wanted |
| Server repair sync | not needed: mending unworn garments avoids the sync problem | | none |
| Task runner, safety stops, MP batch sizing, menus, options, character tab, sandbox enable | Controller batches, care chain, danger ladder, receipts, registry-driven list, menus and settings; a server-side switch is out of scope for a client-only mod | | 1-6 |

### 5.2 Every skill

Levels are the survivor's current level. For the crafting skills each row is what CraftKit's rule (section 3.8) is expected to pick from the vanilla recipes at that level, not a hand-written list: the game's can-craft test decides what is allowed, the ranking is chain XP per scarce unit consumed, then measured XP per minute, and a loaded mod's better recipe replaces a row by itself. Craft XP is the recipe's flat `xpAward` (no failure roll, no level scaling, `rules-crafting.md`). The guide's level advice is taken wherever the game code supports it; where they disagree the game code wins and section 5.4 says so. "Consumes" is always within the material rule (answer 2: surplus only, never favourites, worn or equipped items, never the last 5 of a type), and kept tools wear. Riders (section 4.2.1) are named where a row's products feed another skill.

| Skill | Levels | Best method (raw XP) | Needs | Consumes | Unattended | Release |
|---|---|---|---|---|---|---|
| Reloading | 0-4 | load and unload a loose-round gun (4 per round), else fill and empty a magazine (4 at 1 in 2 per round), else insert and eject a magazine (4 per insert); ordered by rate (section 6) | gun and/or magazine; matching loose rounds for the first two | nothing (rounds conserved) | yes, still, quiet | 2 |
| Reloading | 5-10 | the same order; XP per event falls about tenfold (1 at 1 in 3 per round loaded or insert, 1 at 1 in 5 per round filled), so Vol 3 to 5 are read first (decision 3) | as above | nothing | yes, still, quiet | 2 (books 4) |
| Meditation, Yoga | 0-10 | Lifestyle's native practice (existing) | Lifestyle | nothing | yes (existing) | 1 adapters, 5 preset |
| Cooking | 0-10 | existing practice and dishes (evolved recipes 3 per ingredient; 10 when food the survivor put on the heat finishes cooking) | raw food, stove | ingredients Autopilot's care has not claimed | yes (existing) | 1 |
| Fitness | 0-10 | squats (4 per rep, the most Fitness per endurance; sit-ups pay a little more per second but half as much per endurance bar), start at Endurance moodle 1 or less, set ends natively at moodle 3; blocked with the reason when weight stops Fitness XP (`Nutrition.canAddFitnessXp`) | standing room | endurance, food, water | yes, still; stiffness treated by pain care | 7 |
| Strength | 0-10 | push-ups (6 per rep, the most Strength per endurance); dumbbell or barbell exercises only when owned or borrowed and their measured rate over a set and its rest beats push-ups, which on the game's numbers it does not | standing room; weights optional | endurance, food, water (protein between 50 and 300 gives x1.5) | yes, still | 7 |
| Sprinting | 0-10 | jog loop between two waypoints 6+ tiles apart inside the roaming circle with forced run; jog above endurance 0.6, rest (or a restful entry) to 0.9; about 3 raw XP per real minute at every level, wall-clock throttled | a cleared indoor route or fenced yard, single player | endurance, footwear wear | spike first, then `moving`, roams | 12 |
| Tailoring | 0 | sew a Sack (8, one burlap and one thread use) and rip it back, if the loaded recipes contain both directions (a CraftKit loop); else patch and unpick one garment (2 per patch; unpick returns the patch at `10 + 5 x level` percent for 2 more), fabric budget shown | needle, thread, burlap or fabric, knife or scissors | one thread use per cycle; patch fabric lost `90 - 5 x level` percent of the time | yes | 9 (sack loop), 8 (patch loop) |
| Tailoring | 1-10 | Gunny Sack (9, two burlap and one thread use) and Rip Large Sack back, if both exist; knitting with surplus yarn (9 per beanie or scarf; full balaclava 30 from 4); the patch loop as the fallback; thread made back from surplus rags with Pick Thread (no XP) | as above; knitting needles | thread uses, yarn | yes | 8, 9 |
| Carving | 0 | stakes, trowels, long sticks, spears (1-5 each) from branches | sharp knife (`IsNotDull`), surface | branches, sticks | yes | 9 |
| Carving | 1 | plank to 12 small handles (10) then each handle to a spoon (10): about 130 per plank; a long stick or sapling to 8 handles (10) feeds the same chain | sharp knife, surface, planks or long sticks (riders on sawing and Foraging) | planks, sticks | yes | 9 |
| Carving | 2-3 | spoons to forks (20) when the fork recipe is known from a magazine: about 370 per plank; without it handles to dice (20): about 250; handles to pipes (30) where known: about 370 in fewer crafts | as above | planks, sticks | yes | 9 |
| Carving | 4-10 | forks are known automatically from 4 (about 370 per plank); goblets, whistle and bats (50-90; a Large Branch to a bat for 90 at 9) only when their inputs are surplus; bone spoons, forks, needles and hooks (20-50) from Butchering's bones | sharp knife; for bone also a file or whetstone and a saw | planks, branches, bones | yes | 9 |
| Knapping | 0 | flake flint nodules (10); stone awls (10) if learned | hammer stone, mallet or knapping tool (kept, light wear), surface | flint nodules | yes | 9 |
| Knapping | 1 | flake, then a stone blade from each flake (20): 30 per nodule, plus a bonus flake at `level/11` (`knappFlake`) | as above | nodules | yes | 9 |
| Knapping | 2-4 | a stone scythe blade per flake (30, plus a branch or medium handle, riders on Foraging and Carving); saws from 3 (40) only with surplus twine or leather binding; Large Stone Axe Head at 4 (50) from a surplus flat stone | as above | nodules, handles or branches, binding, flat stones | yes | 9 |
| Knapping | 5-10 | a stone drill per flake (60): about 97 XP per nodule at 5 and 103 at 6 with the bonus flake; Stone Maul Head (60) from surplus flat stones; the long stone blade and its remake (70 + 20 = 90 per nodule from 6) only when the drill's tools are missing | the drill recipe's kept tool (the guide names a chisel) | nodules, flat stones | yes | 9 |
| Masonry | 0 | break a Large Stone into 10 stones (10); mining a deposit with a pickaxe (5-10 plus 5 per item) attended only (world sound 20 tiles) | club hammer, sledgehammer, stone maul or pickaxe | Large Stones; pickaxe condition | breaking yes; mining attended, roams | 9; mining 11 |
| Masonry | 1-5 | each stone to a stone block (20): about 210 per Large Stone; stones from Foraging ride here | hammer and chisel (kept, light wear), surface | stones | yes | 9 |
| Masonry | 6-10 | blocks; flat-stone heads (axe 60 at 6, maul 70 at 7, mace 80 at 8) when Large Smooth Flat Stones are surplus (Knapping's heads compete for them: section 3.9) | as above | stones, flat stones | yes | 9 |
| Carpentry | 0-10 | saw logs into 3 planks (5) and long sticks and rods into handles (5 each; Carving rides on both); sawing pays a flat 5 at every level, so past level 3 a level takes hundreds of logs; barricade and unbarricade an existing window (3 + 2, no multiplier) attended only (world sound 20 tiles); inventory Woodwork crafts (molds, bucket, toolbox 10-20 at 1-2; framepack frames 40 and 60 at 4 and 6) only when the player ticks them, and building (shelves 50 at 5, chair 60 at 6) only if the player asks (answer 5: sawing only) | saw; hammer, nails and a plank for barricades | logs, sticks; 2 nails per barricade cycle | sawing yes; barricade attended | 9 |
| Maintenance | 0 | sharpen blades that are actually dull (where the game awards it; the XP watch decides); fix items that are actually damaged with surplus tape or glue (duct tape 10, epoxy 15 from 3) | whetstone, file or grindstone; tape or glue | tape, glue; whetstone wear | yes | 9 |
| Maintenance | 1-10 | improvised whetstone from 2 stones (5; learned at 1, automatic at 2; stones from Masonry or Foraging ride here); glass shiv (10, broken glass and a rag; automatic at 3); Fix Saw (20, from 2) on a saw that is actually damaged; tree hits not taken (weapon wear, world sound 8-16 tiles) | stones, broken glass, rags, file | stones, glass, rags | yes | 9 |
| Electrical | 0-10 | dismantle surplus electronics (radios, TVs, walkie-talkies 10; small devices 2), never the only working radio, TV or media player; scrap into a damaged generator (5 each while it is off and below 100; scrap from dismantling rides here) | screwdriver (not broken); generator | devices, scrap | indoors yes; generator `outdoor` | 9, 10 |
| Electrical | 1-10 | improvised lighter made and dismantled (5 per tape use) if the loaded recipes reverse it; improvised flashlight or lantern (10, from 1) and makeshift radios (10-30 at 1-3) from surplus dismantled parts; Generator recipe learned at 3; scrapping electric furniture (5-15, no cutoff) not taken because it destroys world objects | screwdriver, recipes | tape, parts | yes | 9 |
| Butchering | 0-10 | slice fillets and butcher small animals already caught (10 each); carcasses already present butchered on the ground, or on a hook where one exists (2.8x yield, leather 3x XP per item); its meat, bones, leather and feathers feed riders | sharp knife or cleaver; hook optional | catches only, never breeding stock | yes | 9; hook 11 |
| Smithing | 0 | at a forge: halves to quarters and back (`ForgeBarIntoHalves` and `Forge_Bar_Half`, 20 per 3 charcoal), a bar round trip (about 60 per 11 charcoal), or chunks to a block (10, 2 charcoal) with the torch cut back (Metalworking 10, 2 torch uses); with a furnace and crucible the guide's crude blade smelted back (35 per 3 charcoal) if the loaded recipes contain the smelt | forge (every Smithing recipe is a forge recipe), hammer, tongs, chisel, saw | charcoal; torch uses for the paired cut | yes once a station exists; fuel within the allowance | 11 |
| Smithing | 1-4 | the guide's nails loop (a chunk cut into pieces, nails forged at 20 each, the iron extracted: 100 per 6 charcoal), a three-recipe cycle with repeat counts; precious spoons from 2 (35 per 2) and forks from 3 (40 per 2) with a surplus gold or silver sheet as the seed; Large Knife Blade reforged from 4 (45 per 3) when learned; each only if CraftKit finds the reverse and the first cycle returns the metal | forge, furnace, learned recipes | charcoal | yes | 11 |
| Smithing | 5-10 | the guide's precious goblet loop (50 per 2 charcoal, its best); Simple Sword Blade reforged from 8 (90 per 6); same conditions | as above | charcoal | yes | 11 |
| Metalworking | 0 | salvage a burnt wreck (5 plus the recovered items; uses up the wreck) | blowtorch, welding mask | propane, the wreck | `outdoor` chore, attended, roams | 11 |
| Metalworking | 1-10 | torch cuts paired with forge recipes: bar to halves (10, 1 torch use, from 1) or block to chunks (10, 2 uses), forged back (Smithing 10, charcoal), training both | blowtorch, mask, forge | propane, charcoal | yes once a station exists | 11 |
| Metalworking | 3-10 | metal sheet barricade and removal (6 per placement, no multiplier; world sound 20 tiles) | blowtorch, a sheet, a window | about 2 torch uses per cycle | attended only | 11 |
| Metalworking | 4-10 | the guide's sheet cut into 4 small sheets and rejoined (50 per 4 torch uses; recipe from a magazine, automatic at 6) as a stationless loop, if the loaded recipes contain both; any loaded mod's loop (the tire combine and split when that mod is loaded) | blowtorch, mask | propane, rods if the rejoin uses them | yes; fuel within the allowance | 9 |
| Glassmaking | 0-1 | panes (25 each) | furnace (the melt is attended), small crucible, tongs, sheet mold (Pottery makes it) | a quarter of a crucible charge per craft; a charge is 6 broken glass and 1 charcoal or a sandbag and 2 charcoal | after the melt | 11 |
| Glassmaking | 2-6 | drinking glass (45) at 2, bottle (60) at 3-4, jar (75) at 5-6; the mirror at 4 is not taken (it costs a steel sheet) | as above with a blowing pipe (Pottery makes it) and pliers | as above | after the melt | 11 |
| Glassmaking | 7-10 | wine glass or lantern glass (90); the champagne glass at 9 pays no more | as above | as above | after the melt | 11 |
| Pottery | 0 | one-clay mugs or plates at the wheel (15 per clay); pressed bricks (5 per clay) only where a press exists | wheel or press (the pottery bench needs Carpentry 5); water for mugs | clay, which no recipe turns back; output left unfired (firing gives no Pottery XP) | yes | 11 |
| Pottery | 1-2 | small ceramic crucibles (25 per clay and a sandbag) when sand is surplus, glass blowing pipes from 2 (35); both become Glassmaking's tools; else mugs | wheel; bench for pipes | clay, sand | yes | 11 |
| Pottery | 3-10 | smoking pipes (40) at the bench with a clay sculpting tool; clay jars from 5 (40); whichever pays more per clay | bench, sculpting tool | clay | yes | 11 |
| Mechanics | 0-2 | parts whose success chance is 100% at this level: battery, headlights, radio (1 each, no roll) from 0; tyres (2-4) from 1; each part item, vehicle and operation once per 24 game hours, so spare parts are fresh awards | a vehicle the player designates, tools per part, key or open door | nothing (every part reinstalled) | `outdoor`; never alarmed cars, never one another player stands by | 10 |
| Mechanics | 3-6 | add brakes, suspension, hood, trunk, windows (4-7) from 3; doors (6-9) from 4; windshield, muffler, gas tank (6-9) from 5 | as above; jack and wrench | nothing | as above | 10 |
| Mechanics | 7-10 | add level-7 parts (6-13) | as above | nothing | as above | 10 |
| First Aid | 0-10 | real wounds only (existing); one opt-in bandage per healthy body part (about 5 XP each, latched by the game); the user's glass loop (opt-in, attended), in the user's words: take socks and shoes off first; stand on the broken glass and only keep removing glass (tweezers; no disinfecting, stitching or bandaging between removals, so materials are not wasted) until the health threshold or the next skill book is due; then step off, put socks and shoes back on, and patch the wounds once (so the book read never waits on an open wound) | bandages; glass loop: tweezers, needle and thread, rags or bandages, disinfectant, broken glass on a reachable square | bandages; glass loop: dressings once per loop, health | bandage opt-in yes; glass loop attended only (deliberate wounds, infection risk) | 11 |
| Fishing | 0-10 | nets (1-2 per check; food, which Butchering's fillets ride on); rod experimental (2 XP per cm of fish, so it rises with level as size caps grow and trash falls at 5, 7 and 9) | net or rod, bait, a shore inside the roaming circle | bait, line condition | nets `outdoor`, roams; rod attended | 11, 12 |
| Trapping | 0-10 | check and re-bait own traps inside the roaming circle when back from elsewhere (3-33 per catch; the catch roll needs the area unloaded, section 4.9); catches feed Butchering | traps, bait | bait; trap loss risk | chore, not a loop; `outdoor`, roams | 11 |
| Farming | 0-10 | tend own crops inside the roaming circle (XP only at harvest, about 43-100 per plant) | plot, seeds, water | seeds, water | `outdoor` chore, roams | 11 |
| Animal Care | 0-10 | pet on cooldown, hand-feed, water; lure with held food only while the XP watch sees XP (5-9 per successful lure in the code); never milk above stress 40 at level 7 or lower (game bug) | an animal within 3 tiles, inside the roaming circle | feed, water | `outdoor` chore, roams | 11 |
| Foraging | 0-10 | search mode on a daylight walk inside the roaming circle at game speed 1; XP is for spotting (up to 80 per spot, from the distance since the last one, capped at 20 tiles), not picking up; each level widens sight by 0.5 tiles and reveals finds of that level (`itemDef.skill`), lower finds paying 5% less per level of gap; Knapping, Masonry, Maintenance, Carving and Pottery ride on its finds (section 4.2.1) | outdoors, daylight, the roaming area | endurance per pickup | attended only, roams | 12 |
| Tracking | 0-10 | search mode with the Tracks focus, standing at points inside the roaming circle and moving on when nearby tracks are found out (rolls every 20 ticks against hidden tracks within `20 + 2 x level` tiles; a failed roll still pays 2-4 one time in ten) | outdoors, the roaming area | nothing | attended only, roams | 12 |
| Nimble | 0-10 | aim-walk while pathing, if the pathfinder moves an aiming survivor; walking in combat stance without aiming earns nothing | weapon, cleared room | nothing | spike, attended only | 12 |
| Aiming | | not automated | | | | none |
| Axe, Long Blunt, Short Blunt, Long Blade, Short Blade, Spear | | not automated | | | | none |
| Sneaking, Lightfooted | | not automated: the XP needs zombies in the player's line of sight that have not noticed the survivor, which cannot be made safe or AFK-proof (see 5.3) | | | | none |

### 5.3 Infeasible, and the reasonable alternative

- Aiming: XP needs a hit on a living target, every shot uses ammo, and gunfire is heard 120 to 200 tiles away (`rules-physical-combat.md`). The user's idea (stand over a downed zombie and shoot its feet) is valid in the rules, but a downed zombie gets up and shooting is the loudest thing in the game, so it cannot be left alone. Alternative: Aiming books through the Books engine (they multiply XP the player earns in real fights), and Reloading between the player's own shots.
- Melee skills: XP only per hit on a living character (`XpUpdate.lua:50-107`), with weapon wear and noise. Alternative: Long Blade books, and weapon repair through Maintenance.
- Sneaking, Lightfooted: XP only inside the zombie spotting test (`IsoZombie.spottedNew`): each zombie it is called for rolls 1 in 1100 times the game's inverse speed multiplier a frame for Sneaking and again for Lightfooted while the survivor sneaks, has just moved and is neither seen nor could be seen. That is about 1.6 raw XP a real minute a zombie at 30 frames a second and normal speed, each skill, so it scales with the zombies. The test is reached from `IsoPlayer.updateLOS` only for zombies on squares the player's line of sight reaches, so zombies behind walls or on another floor pay nothing (read from the bytecode); the XP is paid by zombies in view that have not noticed the survivor, which is neither safe nor AFK-proof. Nothing offered (0.25.0 built a wall-hiding sneak practice and removed it for this reason).
- First Aid beyond the bandage latch, Trapping as a loop, Foraging and Tracking unattended: see their rows.

### 5.4 Where the guide and the game code disagree

The game code wins in each case; the guide (`guide-skill-training.md`) is a community snapshot that says it was not tested in game.

- Carpentry barricade: the guide gives 10 XP and 1 nail; `ISBarricadeAction` gives 3 XP with no multiplier and uses 2 nails, and removal gives 2 (plus 2 Strength).
- Metalworking sheet barricade: the guide gives 30 XP on the B42 path; `ISBarricadeAction` gives a flat 6 with no multiplier.
- Knapping from 6: the guide's long-blade route (90 per nodule) is its best; the code's bonus flake (`level/11`, which the guide calls uncertified) makes drills worth about 103 per nodule at 6, so the long blade is only the fallback.
- Pottery without a wheel: the guide presses bricks by hand in a wooden mold; the code's hand-press recipes need the press station.
- Smithing "without a furnace": every Smithing recipe is a forge recipe, so these loops still need a forge; the guide's block "sawn back" to chunks is, in the code, a blowtorch cut that awards Metalworking.
- Foraging: the guide says discover and collect; the code awards XP for spotting only, so picking up is for riders and supplies, not XP.
- Nimble: the guide's "walk circuits in combat stance" pays only while the survivor is actually aiming and moving.
- Aiming: the guide suggests one shotgun shell can register several hit awards; the code fires the XP event only for the first target of a shotgun shot (not automated either way).
- Smaller points where the code settles what the guide left open: filling a magazine is faster XP than insert and eject below Reloading 5 (1.6 against 1.2 raw a second); tree hits do give Maintenance XP (not taken: wear and noise); a successful lure gives Animal Care XP; Tracking pays while standing in search mode, not only while following animals.

## 6. Reloading in detail (the first build)

### 6.1 What the game does

- XP only from `ISLoadBulletsInMagazine` (per round: below 5, 4 raw at 1 in 2; from 5, 1 at 1 in 5), `ISInsertMagazine` (per insert, regardless of rounds: below 5, 4 always; from 5, 1 at 1 in 3) and `ISReloadWeaponAction` (per round loaded into a loose-round gun: below 5, 4 always; from 5, 1 at 1 in 3; one roll per load for insert-all guns such as the double barrel). Unload, eject and rack give nothing.
- Loading a magazine is one action that loops a round at a time until full or until the main inventory has no round of the type (`ISLoadBulletsInMagazine.lua:59`), so a 100-round drum is one long action whose count rises every round.
- Unloading and ejecting create new items of the same type; the chambered round stays and only a rack takes it out; racking checks for a jam only when it chambers a new round (`ISRackFirearm.lua:57-66`).
- Speed is `0.8 + 0.1 x level - 0.05 x panic`; at level 0 a round takes about 625 ms in and the same out, an insert about 1.9 s, an eject 1.5 s.

### 6.2 Wants

- `gun`: a ranged `HandWeapon` with an ammo type, magazine-fed when `getMagazineType()` is set, loose-round when `getMaxAmmo() > 0` without one.
- `magazine:<type>`: `getMaxAmmo() > 0`, an ammo type, not a weapon, full type equal to the gun's magazine type when a gun is chosen.
- `rounds:<key>`: full type equal to `getAmmoType():getItemKey()` of the magazine or gun.
- Found through section 3.7. A start from an item's menu pins that gun or magazine.

### 6.3 Methods

| Method | Unit | Ready when | Progress signal |
|---|---|---|---|
| `loose` | load until full or out of rounds, then unload | a loose-round gun and at least one matching round, not jammed | `gun:getCurrentAmmoCount()` |
| `fill` | load the magazine until full or out of rounds, then unload | a magazine (a spare first, so the gun is untouched) and at least one round; no gun needed | `magazine:getCurrentAmmoCount()` |
| `insert` | a set of insert/eject pairs lasting about 15 s | a magazine-fed gun and a magazine of its type whose insert cannot rack: the gun is chambered, or the magazine holds less than `getAmmoPerShoot()` | `gun:isContainsClip()` flips, plus job delta |

- Order: by rate seeded from the game's timings at the survivor's level, then measured. On the seeds `loose` beats `fill` beats `insert` at every level when rounds exist (level 0: about 2.4, 1.6 and 1.2 raw XP a second); `insert` is the method with no rounds; ties go to `insert` because it touches no ammo.
- Sets: in single player, `insert` pairs are queued as about 15-second sets, because the cooperative window opens after every owned batch (`ActionYield.cooperativeWindowMs = 1250`) and would waste about a quarter of 3.4-second pairs. On a client, one pair or one load and unload per batch, items re-resolved by ID each step.
- Equip: `insert` and `loose` equip the gun in the primary hand with the vanilla helper (`ISInventoryPaneContextMenu.equipWeapon`); `fill` needs no gun.
- Rounds go to the main inventory before loading (both loading actions read only there; check in game whether rounds in worn bags count), moved in bulk; rounds from a worn bag carry a stock loan back to that bag; nearby rounds are borrowed up to the free capacity and inventory room.
- `loose` with a chamber: the first load of the session racks once (the vanilla `addAfter`), which may jam once per session; later loads find the round chambered and do not rack. A jam stops `loose` with the reason and the restore clears it.
- Partial supplies work: 7 rounds for a 30-round magazine load 7 and unload 7.

### 6.4 Stalls and the XP watch

- `fill` and `loose`: the count changes every round, so a big magazine never stalls; the budget is decision 8's.
- `insert`: the clip flag flips once per action; job delta covers the time between.
- A load that ends early (out of rounds) is not a stall; counts verify it and the next step unloads what went in.
- Three stalls in a row block the method with the cause ("the magazine stopped filling; it is no longer in the inventory"). A run of zero-XP units below 1 in 1000 by the method's odds (below level 5 a single insert without XP, since each insert always pays; from level 5, 18 inserts in a row at 1 in 3; for `fill`, 10 rounds in a row below 5 and 31 from 5) sets the method aside ("this gun never awards Reloading XP"), which catches modded guns that skip the vanilla events.

### 6.5 Exact restore

Captured before anything moves: hands (primary, secondary, two-handed, hotbar slot), the gun (ID, type, clip in, count, chambered, jammed), every magazine the session may touch (ID, type, count, where), rounds of the type per container including own bags, and the loans.

Restored in this order, each step an owned, verified action:

1. No training action of ours is queued.
2. The gun is not jammed unless it was: rack (the tube is empty here, so it cannot re-jam), at most five tries, then a notice.
3. A clip in the gun that is not the original is ejected.
4. Every magazine has its starting count: start empty means unload; start full means load until full; a partial count means stage exactly the missing rounds in the main inventory (surplus moved to a carried bag, or set down beside and recorded) and load, so the game stops at the count.
5. If the gun started with a clip, insert a magazine of its type with the original count; by the rack-free rule this never racks.
6. Loose-round guns: unload the tube; if the gun became chambered and was not before, rack once with the tube empty (returns the round without chambering another); load the original count by staging.
7. Stock and item loans return rounds and magazines to each origin through `returnBorrowed`.
8. Hands: original items equipped again; a gun from the hotbar re-attached to its slot; a gun from a bag back through its loan.
9. Verify against the live world; any difference goes to the Now tab and the card. A seated magazine comes back as a new item of the same type (the game recreates it on eject), so a favourite magazine is never ejected. Spent casings cleared by loading cannot be put back and do not matter.

On a crash or quit the receipt is saved, and `Receipt.resume` runs this list after loading, before any job resumes.

### 6.6 What the player sees

- Row: "Reloading 3 · 450 / 750 XP · Fill and empty a 15-round 9mm magazine · about 40 XP a minute".
- Card: XP gained, rounds and magazines returned, the gun's state ("Pistol as before: magazine in, 15 rounds, chambered").
- From release 4, the book chip ("Vol 2 x2.5").

## 7. Roadmap

Every release is independently shippable, keeps every existing suite green (`tools/verify.py`), follows `docs/workshop.md` for the GitHub release and Workshop publish, and lands as small pull requests that each merge once checks pass. Tests follow the user's rule: build the whole change, then test outside in: the real-game journey first (stagehand sessions through `tools/play.py`, the `tests/live/AutoMindfulFixture`, and `tools/server.py` with `AutoMindfulMPFixture` for the loopback server, with evidence as `docs/verification.md` describes), then game-double integration (vanilla Lua loaded from the install, as `tests/stock_queue.lua` does), then units, each only where it checks something the earlier ones do not. Expected values come from the game's code, item scripts and real output, never from Second Nature's code. UI changes in every release: written by Claude, reviewed by Claude, GPT review in parallel.

### R1 (0.13.0): the registry, no behaviour change

- `Registry.lua`; entries for Autopilot, First aid, Meditation, Yoga, Cooking practice; every surface in 3.5 marked release 1 reads it; Train Both stays its own mode.
- Real game: the release journeys in `docs/verification.md` for Yoga, Meditation, Train Both, Autopilot and cooking practice, unchanged.
- Integration: `tests/registry.lua` defines a stub entry and checks it appears in the Start list, world menu, Now bars, strip, card and Log labels; `tests/ui.lua`, `tests/stock_menu.lua`, `tests/training_scheduler_integration.lua`, `tests/completion_hud.lua` unchanged.
- Units: `define` validation (missing id, unknown exposure, empty methods) logs and never throws; Kahlua lint through `tools/KahluaCheck.java`.

### R2 (0.14.0): Reloading

- First, the registry hardening left from R1's final review (no shipped entry is affected): reject self-referencing tables in `define` instead of overflowing; make `get` return copies (or keep `dispatch` in a private set) so a stored entry cannot be edited into a dispatched mode; reserve the Log's built-in phase codes for built-in declarations too and survive a Registry-only reload; Theme's cached Registry must follow a reload.

- `Wants.lua` and the scan arguments, stock loans, `ScoutMemory.resolveStorage`, `Receipt.lua`, `Runner.lua` and the plan slot, `Firearms.lua`, `Activities/Reloading.lua`, `plan:` resume, the item menu, the row, bar and card.
- Real game, fixture command `reloadcase <case>`: pistol with two 15-round magazines; a test-only 100-round magazine item script; gun whose only magazine is seated and loaded, chambered and not; spare empty magazine only; revolver; pump shotgun; double barrel; bolt action; rounds in a worn bag; rounds and magazine on a shelf 6 tiles away; stop at every phase; quit and load mid-load; a zombie in view and close; crossing level 4 to 5; loopback client. Evidence per case: Reloading XP before and after (at level 0 with no boost an insert adds 4 x 0.25 = 1.0), the receipt, and a world diff showing the start state restored.
- Integration with the installed `ISLoadBulletsInMagazine`, `ISUnloadBulletsFromMagazine`, `ISInsertMagazine`, `ISEjectMagazine`, `ISReloadWeaponAction`, `ISUnloadBulletsFromFirearm`, `ISRackFirearm` over item and character doubles: the 100-round load never stalls; counts are conserved; eject replaces the magazine item and the stock loan still returns it; the loaded unchambered seated magazine is never ejected; a chambered pump shotgun restores unchambered; Stop with a receipt owed keeps ticking and restores before loans return; resume after a simulated load.
- Units: method readiness and the rack-free rule; XP odds read from the loaded vanilla files, not retyped; stall budget; the XP-watch threshold; receipt serialisation; the restore planner over a matrix of start states, expected step lists worked out by hand.
- In-game checks before release: rounds in worn bags and the exact stop of `ISLoadBulletsInMagazine`; per-round times at levels 0, 5, 10; item IDs across save and load; the hotbar re-attach call; the client insert path.

### R3 (0.15.0): floors and the food forecast

Pulled forward ahead of R2 at the user's request, together with the scouting fixes their logs showed (38 trips in two sessions, all to containers 1 to 3 tiles away, none confirmed; never left the bathroom; empty containers on a server read as unknown forever and loop into the 60-600 s back-off). The user's words: "there are books directly beneath my survivor but it doesn't even scout multi floor and honestly it hasn't even left the current small bathroom a single time in multiple days so scouting hasn't even done anything at all? Isn't it supposed to walk its perimeter?" and "Also consider outside behavior and if the radius is all rooms and vehicles within it (even if by 1) or explicit radius of tiles and vertical slices too. What if there are stairs but it needs to go outside the radius to get to them? Etc. And what if outside is dangerous but inside isn't? Should it sneak inside too assuming danger out? Etc. can also give the user options but sensible defaults are king!"

- Measured in a stagehand loopback session (Build 42.22.2, 2026-12-02): on a multiplayer client every world container arrives already explored, with its contents, as its chunk streams in (two fresh Muldraugh spots: 164 containers, all `isExplored()` true, the empty ones included, within seconds of arrival). So on a client an explored container with no items is empty; Second Nature's rule that an empty list on a client means unknown (Nearby.lua around 100-105, Supplies `scoutedStock`) is what looped the user's survivor. Only a container that is not explored needs a request (`ISInventoryPage:checkExplored` asks the server only then). Items a server adds from its own Lua without the network send never reach a client that already explored the container (seen with `AddItem` on the server), so a remembered verdict still gets a recheck time.
- Empty versus unknown: open the container through the game's loot path, wait a bounded time for the server's contents (measured in a loopback session before choosing the time), then remember "empty as of T" in ScoutMemory until something changes; never re-pick a confirmed-empty container as unknown.
- Back-off counts distinct containers tried, not repeats; a rejected target does not count again.
- Exploration walk: when nothing in reach has what is needed, visit each room of the building (from its BuildingDef rooms, not the loaded tile scan) within the search area, opening containers as it goes, then come home; gated by `Recovery.permit(... "explore")`.
- Scope model, from the user's LootBox (the user: "So is a radius even the right move or are things like current room, current floor, current building, etc? Maybe a limit on floors above and below to check for ones like military research base? Though it can just go explore end to end entire buildings. You might want to spy on loot box since it has refined logic with all this"; see LootBox `Places.lua`, `Survey.lua`, `Jobs.lua`, `Routing.lua`): places, not a disc. The home place is the connected building the survivor stands in (rooms joined through doors, openings and stairs, from `BuildingDef:getRooms()`/`RoomDef:getRects()`, so a house and its basement are one place and a research base is all its floors); indoors the default scope is that whole building, explored end to end, with optional floors up/down caps (default unlimited); narrower choices: this floor, this room. The radius only seeds candidates: other buildings whose footprint comes within it, and vehicles (see below). Exploration walks room sections (8x8) nearest first with a floor penalty (distance + 12 x floors), draining known containers before walking on, reaching unloaded ground by a frontier walk through the place's own rooms (one floor per hop), and records a reason for every room it could not reach. Port the needed pieces from LootBox (same author; copied under Second Nature's MIT licence with the origin noted), not a shared dependency; drop LootBox's naming sugar. What LootBox lacks and Second Nature adds: a remembered verdict per container ("contents seen at T", "looked empty at T" after `checkExplored` plus a bounded wait and one later recheck, "unreachable, reason"; invalidated on a sprite/type/square change or reload; unloaded means unverified, not gone; the game never acknowledges an empty multiplayer container, so "looked empty" is a decision with a recheck time, not proof), and danger awareness below.
- Nearby buildings and where a building ends (the user: "the radius thing shouldn't account for nearby buildings unless that option is enabled because then what if there's 6 buildings within a small distance or like the gun store in Fallas connected to the camp store? What decides where one ends and another begins? And then do settings carry over for multi building? Etc"): only the building the survivor is in by default; "Also search nearby buildings" is an option (off by default) with a distance from the building's doors. A place is decided by walkability, not the game's records: every room reachable from where the survivor stands through doors, openings and stairs without stepping outside; joined stores (an inside door between them) are one place, stores that only open to the street are two; the game's building records only seed the search (two shops can share a record and still be two places, and the reverse). A locked or barricaded inside door counts as a wall (breaking in is never Second Nature's call). Settings carry over: each searched building gets the same scope rules (whole building, floor caps, room or floor scope); reaching a nearby building means going outside, so the outdoor-trip rules govern it (quiet only, sneak, the followed-back check), and it is never searched while going out is unsafe; remembered verdicts are kept per container in whichever building.
- Search area (setting, default first): whole rooms and vehicles (a room or vehicle counts when any tile of it is inside the radius, and the whole of it is searched) | exact tiles.
- Floors (setting): the whole building the survivor is in, every stair-connected floor (default); outdoors, the current floor plus buildings whose entrance is inside the radius | this floor only | N floors up and down.
- Reaching targets: the radius bounds where targets are, not the route; a walk may leave the circle through the building's own stairs and doors, up to a path of twice the radius; anything farther is out of reach with the reason shown.
- Outdoor vehicles while indoors (the user: "What about outdoor vehicles nearby though too if indoors? Remember it may be dangerous and if a hiding zombie sees the player it will just follow them back in and eventually get in"; approved as described): vehicles within a distance of the building's doors (default 10 tiles, a setting) are in scope only when outdoor trips are allowed and it is quiet (no zombie seen or heard nearby for a few minutes, a wider check than indoor trips; good light unless the player is present; never while chased). The trip sneaks both ways, closes every door behind it, takes what is needed in one visit and comes straight back. Afterwards it checks whether anything is targeting the survivor or came close behind: if followed and the player is present, it stops in a room with a closable door and warns instead of returning to its resting spot; if the player is away, the safety ladder takes over (keep still out of sight, log off if it keeps coming) rather than leading the zombie home; either way outdoor trips pause for a long while. Trunks and seats are searched from beside the car without getting in (no engine, alarm or lights); locked cars only with the key.
- Inside and outside: indoor targets first; outdoors only for what is out there (vehicles, rain collectors, water, sheds). Zombies seen outdoors with the building quiet: indoor-only routes, outdoor targets wait. "Move quietly near zombies" (default on): walk crouched whenever a zombie is in view or close, indoors too. Outdoor trips (setting): never | when quiet (default: while away, only after two quiet minutes with no zombie seen, the idle layer's rule; while present, as set) | always.

- `Floors.lua`, room-only off-floor scans, the z pins relaxed, ranking, the tick; the forecast rewrite and farewell threshold; the "same floor" wording.
- Real game: survivor on floor 2 and pantry on floor 1 (no severity 3, a food trip downstairs and back); a basement; a 3-floor house; a 10+ floor building with scan time logged; a ladder-only attic never targeted; a rank-6 meditator with no food (severity 2 with the Mindfulness line); `outlook` log lines before and after.
- Integration: `tests/nearby.lua` and `tests/scout_memory.lua` with a several-floor building double with rooms and stairs; `tests/smarter_recovery.lua` with an upstairs-survivor, downstairs-pantry trip.
- Units: `Floors.reachable`; forecast severities from hand-worked Lifestyle numbers (rank 6: -0.0072 per minute for 30 minutes; rank 10: about 6 game hours; `WellnessFacts.lua:35`).
- In-game checks: `BuildingDef` levels and rooms; which squares carry `HasStairs*` and where the top lands; nil squares on empty levels versus unloaded; pathing to another floor near the loaded edge.

### R4 (0.16.0): books

- Build on what #131 (0.13 idle layer) already added rather than beside it: `Supplies.skillBookInfo` and `Supplies.skillBook` (the useful volume by the game's rules, carried or nearby) and the idle "studying" phase in `Controller.lua`; R4 extends them to every perk in the plan and recent hand training, adds the benefit test and the XP-side receipt, and keeps one book chooser.

- `Books.lua`, `book:` wants, the benefit test, rest-window reading, the recent-XP poll and its setting, the XP-side receipt, the book chip, infeasible skills greyed with their book alternative.
- Real game: Reloading 5 with Vol 3 on a shelf upstairs (read first, multiplier visible in `getMultiplier`, then train); Reloading 0 with Vol 1 (not read while training is fast; read during an idle wait); two perks with books; interrupted read resumed from saved pages; too dark; illiterate.
- Integration: the installed `ISReadABook.lua` over doubles for the multiplier and pages receipt.
- Units: volume choice at every level from the game's script values; the benefit test against hand-worked numbers.
- In-game checks: whether re-reading a finished volume re-applies the multiplier; the reading-time conversion against a timed read.

### R5 (0.17.0): plans of several entries; Train Both as a preset

- Idle time levels skills too (the user: "remember that eventually with all the new stuff going on we can dramatically improve idle time after all is said and done to the point it can just start leveling skills for the player too"): once activities exist, Autopilot's idle layer (Idle.lua, from #131) may run any training activity the player has allowed for idle time, with its own goal levels, after needs, books and Mindfulness ahead, with the same presence, danger and bag rules; an "Idle training" list in Settings (which skills, how far, unattended-safe only by default). It grows with each release that adds activities (R2 Reloading first).

- The plan editor, `TrainingCycle.choose` over N entries, the four policies, readiness interleaving, idle entries; then Train Both as the preset plan, removing its special branch only if the three scheduler suites pass unchanged.
- Real game: Train Both behaves as before (same journeys as R1); a plan of Reloading and Meditation rotates under each policy, care interrupts each, the card lists both.
- Integration: `tests/training_scheduler_integration.lua` with Reloading, Meditation and Yoga: care beats practice; an owed Yoga turn survives a Reloading fallback; the starvation contract test.
- Units: `tests/training_cycle.lua` unchanged through the two-entry adapter, plus N-entry cases per policy and owed turns.

### R6 (0.18.0): the safety ladder

- `Shelter.lua` (hide, countdown, leave), the away setting and note, the Rejoin `danger` hold, exposure classes enforced.
- Real game: AFK pinned with a zombie spawned in view then close (single player: save and quit, note on load; loopback: disconnect, no auto-rejoin); present player with the same zombie (pause and sound only); unsure player (countdown, key pressed, nothing drastic; no key, logs off).
- Integration: `tests/rejoin.lua` round trip for `held = "danger"`; `tests/recovery_steward.lua` with the ladder cases.
- Units: the ladder table as cases, inputs from `Danger.read` and `Presence`.
- In-game checks: the save-and-quit and disconnect calls from Lua without a dialog, while chased; whether a server keeps a disconnected character in the world; `getNumVeryCloseZombies` through walls.

### R7 (0.19.0): Fitness and Strength

- `Exercise.lua`, two entries, rest windows filled by restful entries, the weight gate, decay win-back at 10.
- Real game: a long AFK plan of Fitness and Reloading: exercise to moodle 3, reload while recovering, eat and drink by Autopilot, stiffness 12 game hours later treated; dumbbells borrowed and returned.
- Integration: the installed `ISFitnessAction.lua` over doubles for start rules and the endurance stop.
- In-game checks: queuing `ISFitnessAction` without the panel (needs `Fitness:init()` first, which the panel's constructor does); whether XP at the level-10 total resets the decay timers (no: `XP.AddXP` returns at XP >= level 10's total, so there is no XP event; decay is won back from the level it takes, by idle training to 10).

### R8 (0.20.0): inventory chores and Tailoring

- Tailoring patch loop with its patch ledger; mend, rip, open (with ammo-box repacking, which Reloading may then use), sterilise, fill every magazine, read recipe magazines.
- Real game: each chore stopped at every phase, checking nothing is left in the main inventory that was not there and every changed item is restored or listed.
- Integration: each against the installed timed actions or recipes over doubles.
- Built in 0.24.0 (`Tailoring.lua`, `Chores.lua`, `Activities/`, `tests/chores.lua`, `tests/stock_chores.lua`). Read from the jar and the scripts: above Tailoring 7 a strip of the garment's own fabric on a hole mends it for good with no patch to unpick (`Clothing.canFullyRestore`), and unpicking a patch on a hole brings the hole back, so the patch loop only pads parts with no hole; a patch costs its strip and a use of thread whatever happens; the recipes are matched by exact name (`RipClothing`, `RipDenimClothing`, `OpenBoxOfBullets50`, `OpenBoxOfBullets20`, `OpenBoxOfShotgunShells`, `OpenCarton12`, `place_ammo_in_box`, `DisinfectRag`, `DisinfectBandage`). Not done: boiling water for Sterilise, packing cartons, a rip of bed sheets, chores inside "Plan several activities".

### R9 (0.21.0): crafting skills and reversible loops

- `CraftKit.lua` with `Craft.catalog(filter)`; Carving, Knapping, Masonry, Carpentry sawing, Maintenance crafts, Electrical dismantling, Butchering; the level-banded choice of section 5.2 (the game's can-craft test, chain XP per scarce unit, re-ranked at each level-up); reversible-loop discovery over every loaded recipe, cycles with repeat counts; the material allowance; stationless loops (torch cuts and rejoins, Tailoring's sack loops, mods' loops); `Chain.lua` and riders (section 3.9) between this release's crafts, with the Start-list ticks and the Now line.
- Real game: a plank-to-forks chain from a stocked shelf with the knife borrowed and returned and products to source; Carving 1, 2 and 4 survivors picking spoons, dice and forks by recipe knowledge; Knapping 5 choosing drills over the long blade; a dull knife stopping Carving with its reason; the allowance respected; sawing logs with Carving riding on the planks, a favourite plank and the last 5 never used; a test-only recipe pair added by the live fixture's own script (A to B, B to A, awarding Metalworking) discovered and trained with no code naming it, inputs verified returned each cycle; a test-only pair that loses condition, blocked with its reason after the first cycle; when the user's tire mod is installed, its loop appears by itself (user's check).
- Integration: recipe catalogue read from the installed scripts; expected XP per craft from each recipe's award; loop discovery finds whatever reversible pairs the installed vanilla scripts contain (Smithing's bar and block handling is the candidate) and rejects one-way chains such as Knapping's nodule to long blade to blade.
- Units: cycle finding on hand-built recipe graphs, including a three-recipe cycle with repeat counts; net-consumption accounting; chain edges from hand-built producers and recipes matched by full type and by tag; the surplus check over favourites, worn, equipped and the last 5.
- In-game checks: reading the XP award from a `CraftRecipe` in Lua; iteration cost of all recipes (cached once).
- Built in 0.26.0 (`CraftKit.lua`, `Chain.lua`, `Activities/` Carving, Knapping, Masonry, Carpentry, Maintenance, Electrical, Butchering, Metalworking and a loop method on Tailoring, `tests/craft_kit.lua`, `tests/craft.lua`, `tests/stock_craft.lua`). Read from the jar and the scripts: a `CraftRecipe` reads out as `getXPAward(i):getPerk():getId()` and `:getAmount()`, `getRequiredSkill(i)`, `getInputs()` (an `InputScript`: `getPossibleInputItems()` with tags already resolved to items, `isKeep()`, `getIntAmount()`, and `isUsesPartialItem(item)` for the uses of a drainable such as thread, tape or torch propane; a `-fluid` line is not a top-level input but hangs off the item input before it), `getOutputs()` (`getPossibleResultItems()`, `getIntAmount()`, `getChance()`), `getTags()` (`InHandCraft` or `AnySurfaceCraft` are the stationless ones) and `getTime()`. Perk ids are `Perks.<id>:getId()`: Woodwork, FlintKnapping, MetalWelding and Electricity are the ids of Carpentry, Knapping, Metalworking and Electrical. An any-surface craft needs `HandcraftLogic:findCraftSurface(player, 2)` set with `setIsoObject`, as the inventory menu does (a sprite with `GenericCraftingSurface = true` or a surface height from 24 to 47); plank to 12 small handles, handles to spoons and forks are all any-surface crafts, so the chain needs a table or counter within two tiles. The hand recipes sit in `scripts/generated/recipes` and in the station folders (`entities/*/craftRecipes`: stone masonry's hand crafts, Masonry 10 to break a Large Stone and 20 for a block from a stone, are there). The installed stationless recipes hold exactly four loops (a separate brute-force search over every pair and triple of the script files agrees): cut a metal sheet to four small ones with snips and weld them back (Metalworking 25, two torch uses), weld and split (50, four uses), a sack ripped and sewn (Tailoring 8, one use of thread: `ScrapSack` takes anything tagged `burlapbag`, which includes the empty sandbag `SewSack` makes) and a large sack ripped and a gunny bag sewn (Tailoring 9). The improvised lighter pair (`MakeImprovisedLighter`, `DismantleImprovisedLighter`) is not one: its tape slot takes `Scotchtape`, which is no drainable, or `DuctTape`, which is, so a slot counts as uses only when every item it allows is partial. With the wildcard input `item 1 [*]` of `MakeBiscuits` the game's own catalogue also gives a Cooking loop with `Get6Biscuits`, which only completes if the tray is cooked in between; no crafting entry trains Cooking, so it is never run. The Knapping chain (nodule to long blade to blade) has no way back to a nodule. A plank is worth 370 XP in Carving through the chain (10 + 12 x 30), the same by pipes (30 a handle) as by spoon then fork; at Carving 2 with nothing learned it is 250 by dice; at level 0 a plank is only drilled (`DrillPlank`, Carving 1, in `recipes_survivalist.txt`); a Large Stone is 210 for Masonry (10 + 10 x 20). Review round (0.26.0): `getCurrentUses` answers one on ordinary items, so uses are read only from real drainables; a loop runs one whole cycle first, only when its return step can run; `isCanBeDoneFromFloor` recipes (the W900 tire pair) take their inputs from the game's floor container and drop outputs there when the pack is full. Departures from the text above: one craft is queued a step, because a batch of the same recipe would make every logic pick the same inputs; riders are not plan entries but run in the gaps of a plan (`plan.riders`); a loop's first cycle is checked by counting everything it could use up, by full type, over whole cycles (condition is not read); the Start-list ticks are the one setting "Plans: train other crafts with what a craft makes". Real game (stagehand single-player, Build 42.22.2, 982 recipes with Lifestyle and a test mod loaded): reading the catalogue once took 1.1 s and the loop search 45 ms; `getXPAward` and `isUsesPartialItem` read as above; `isRecipeAvailableForCharacter` means known, skilled AND craftable from the containers given (`isValidRecipeForCharacter` is known and skilled only), so a chain's later links ask the second; Carving 4 with a schoolbag of 12 planks and a hunting knife on the floor beside a table borrowed both, carved planks to handles (2.5 XP a craft after the 0.25 multiplier) and, stopped, put 36 handles, the knife and the unused planks back in the bag (a bag past its weight stops the return with the game's own full-container notice); a test-only pair of recipes (`SNTestJoin`, `SNTestSplit`, from a fixture mod, awarding MetalWelding) was found and trained from 4 pencils with nothing blocked and nothing lost when stopped mid-cycle. Not run: the forks step of the chain in game (crafts take about 25 s each), a dull knife, a lossy pair, riders, and loopback or server play.

### R10 (0.22.0): Mechanics and generators

- `VehicleWork.lua`: 100%-success parts from the game's own chance, the 24-hour XP keys (the game's record where readable, else a saved mirror), car designation, alarm and key checks, full reinstall before leaving; generator repair restored to its on/off state.
- Real game: tyres at level 1 on a designated car; levels 0, 3, 5 showing only 100% parts attempted; a zombie arriving mid-uninstall (part reinstalled later); quit and load with a part off; an alarmed car refused; a car another player stands by refused; single player and loopback.
- Integration: success chances from the installed `Vehicles.lua` per level and part.
- In-game checks: the API behind the mechanics window's chance; whether `getMechanicsItem` is readable on a client.
- Built in 0.27.0 (`VehicleWork.lua`, `GeneratorWork.lua`, `Activities/Mechanics.lua`, `Activities/Generator.lua`, `tests/mechanics.lua`, `tests/stock_mechanics.lua`, `tests/vehicle_game.lua`). Read from the jar and the scripts: the chance is `VehicleUtils.calculateInstallationSuccess(skills, chr)` (`server/Vehicles/Vehicles.lua`): 100, less 20 and 15 a level short for each skill, within 0 and 100; the timed actions read the skill of the part's *install* table for both operations (`ISUninstallVehiclePart:complete` too), the mechanics window the table it is asked about, so the mod wants 100% from both. `BaseVehicle.canInstallPart` and `canUninstallPart` run the Lua `test` the table names (`Vehicles.InstallTest.Default` and the rest: tools, recipes, key, what must be in place or off), and `VehicleUtils.getItems` reads the inventory and loot panes, so a tool on the floor counts to the game. The 24 hours are `IsoPlayer.addMechanicsItem` (key = `Long.parseLong(itemId .. mechanicalId .. "0" or "1")`, kept as the game's calendar milliseconds, dropped once the clock is past it by 86400000): it awards XP only when the key is not there and not on a client (`GameClient.client`; the server pays with `GameServer.addXp`), from the part's *uninstall* skill (6 and up `Rand.Next(6,14)`, 4 and up `(6,10)`, 2 and up `(4,8)`, below that 4 one time in three and else 2, the same for taking off and putting on; a part with no skill pays 2), so a client's own `getMechanicsItem` stays empty and the mod keeps a mirror (`AutoMindfulMechanics` in Saved) read together with it. `ISVehiclePartMenu.onInstallPart` and `onUninstallPart` queue the whole job (walk, tools, hood, action) and are called as they are; `luautils.walkAdj` without `keepActions` clears the queue, which the menu's generator functions (`onActivateGenerator`, `onFixGenerator`) do, so the generator work queues `ISActivateGenerator` and `ISFixGenerator` itself beside a keeping walk. `ItemContainer.getFirstTypeRecurse` takes the container's own items before its bags, and `ISFixGenerator:complete` removes scrap from the main inventory only, so the repair goes on by itself over all the scrap carried and stops at 100: the last five are kept by count, not by item. Departures from the text above: the Start row, not a window, tells why nothing is done (the game's recipes `Basic Mechanics` and tools gate most parts above level 2 in the real tables, so the plan's level bands are only where chances reach 100); a brake or a suspension is worked as a pair with its tyre (the game wants the tyre off first and installed last); no spare parts are fitted; the entry is not offered to idle training; what is in the hands is put back after each part (the stock menu equips the tools); a part is taken off only when carrying it stays within `getMaxWeight` (see the real game below).

  Real game (stagehand loopback, Build 42.22.2, one admin client, a spawned `CarNormal` and the world's cars, Mechanics 1): `VehicleUtils`, `ISVehiclePartMenu` and `ISTimedActionQueue` are all there on a client, and so are `getTable`, `calculateInstallationSuccess`, `canUninstallPart`, `getMechanicalID`, `isAlarmed`, `getKeyId` and `getOnlinePlayers`. At level 0 the chances read 65 for a tyre or a seat (skill 1), 35 for a brake, suspension, hood, trunk or window (3), 20 for a door (4), 5 for a fuel tank, muffler or windshield (5), and 100 for the battery, radio and every headlight and taillight, exactly the hand numbers; `canUninstallPart` was true for those and the tyres (tools carried) only. The mod worked the battery, headlights, radio and the four tyres of a car at level 1 (its tyres at about 14 kg each), each put back after it came off, XP paid by the server (the client's own `getMechanicsItem` stayed nil for every key the server had filed; the part item keeps its id through uninstall and install, so the mirror's keys agree). Found live and fixed: the stock path action moves the survivor, which the Controller took for the player walking off until the entry said `walks = true` and `Runner.ownWalk` covered its restore phase (the test doubles never moved the survivor); carrying a tyre took the survivor to 19.4 of 12 and the game's heavy load took about 3 hp every 10 seconds off the hands and forearms (checked with spare axes: 14.1 of 12 does nothing, 20.1 of 12 is level 3 of the moodle and hurts), hence the carry check. A car's own alarm and locks, set on the client's copy, gave the two refusals; a stop with the battery off put it back (`Putting the Battery back on the car`) and cleared the receipt. A car the path finder could not reach (a spawned car beside a wall) failed its walk at once, three times, and the method was set aside by the Runner's strikes. Not run: a real quit and load with a part off (a loopback session cannot be restarted), levels 3 and 5 on the car (the chance table at level 0 and the doubles stand in), a second player near the car, and generator repair (no generator was set up).

### R11 (0.23.0): world chores and stations

- Crops, nets, trap visits, haul logs, wash, media, animal care, the First Aid bandage opt-in and the glass loop (the user's idea; research before building: the foot-glass injury roll and shoe protection, XP per removal, disinfect and stitch, infection odds per wound, and the health threshold's default); forge, furnace, wheel and press handling for Smithing, Metalworking, Glassmaking, Pottery, with their level bands (Smithing's nails and precious loops, the glass recipe per charge, the pottery piece per clay); Masonry mining and the metal sheet barricade, attended only; the roaming area (section 4.9: origin from `rememberOrigin`, the wander distance setting, "Set roaming origin here", the return between turns and for care through `returnToOrigin`, the hide step to an indoor origin).
- Real game per chore, stopped at every phase; station loops with fuel spent only within the allowance; nets and trap rounds that stay inside a 20-tile circle and report water outside it; a base on floor 2 roaming the yard and walking back upstairs for care; a zombie in view while away with "Hide first", shelter at the indoor origin.
- In-game checks: whether a server keeps the far edge of a 75-tile circle loaded; whether traps within the circle ever unload while the survivor waits at the origin.
- Built in 0.28.0, the first slice: the roaming area and three roaming chores (`Roam.lua`, `Hauling.lua`, `FishingNets.lua`, `Trapping.lua`, `Activities/HaulLogs.lua`, `Activities/FishingNets.lua`, `Activities/TrapRounds.lua`, `tests/roaming.lua`, `tests/roam_game.lua`, `tests/stock_roaming.lua`). An entry declares `roams = true` (with exposure `outdoor`); `plan.roam` holds the origin (`rememberOrigin` where the plan starts, or the square the player chose, used by a later plan only when it starts within the wander distance of it), saved as `AutoMindfulRoam`. The way home is a minimal trip (`kind = "roam"`, stage `resume-home`) that `Controller.roamHome` hands to `returnToOrigin`, right before it in the update: the Runner marks a round out (`plan.out`) while one roaming entry keeps working from where its last batch left the survivor, and the walk home comes when the round ends, when anything else runs, when the plan ends, after danger (`Recovery.guarded` ends the round), or when `Controller.planNeed` finds a need; care trips started out there take the roaming origin as theirs, and a roaming trip walks toward an unloaded origin by its coordinates (a 50 or 75-tile circle leaves it out of the loaded ground at the far edge). `Shelter.origin` falls back to the roaming origin, and `Outdoors.shelterPlan` prefers the origin's own room when the survivor is outside. Read from the jar and the scripts: a log weighs 9 and tied stacks 6, 9 and 12; a floor square holds 50 (`ISDropWorldItemAction:isValid`); a placed net is an IsoObject named `FishingNet` on a water square whose mod data holds `fishingNetTS` (calendar ms) and `fishingNetBait`, checked once a whole hour has passed (`ISWorldObjectContextMenuLogic.doPlacedFishNetOptions`), 1 Fishing XP a check and 1 more for a catch, breaking 1 in 5 past 15 hours, baited only with `Base.Chum`; a trap rolls for a catch every game hour only while its square is not loaded (`STrapGlobalObject:checkForAnimal`), and the client keeps a square of chunks of 8 tiles loaded whose width grows with the screen (`IsoChunkMap.CalcChunkWidth`: 13 by default, 19 at 1920x1080), so whether a trap can catch while the survivor waits is read from the origin itself; catch XP goes only to the trap's owner (`trap.player`), 10 to 19 alive, else a third of the size and at least 3; the stock menu sends the server `checkTrap` on a client (which drops heavy items there) before `ISCheckTrapAction`; bait takes 0.05 of a food's hunger. Departures from the text above: chores, not entries of a mixed plan, so riders on hauled logs (recorded in `plan.made`) get only a plan's gaps; nets and haul end after one round; far traps are visited every 6 game hours; the Start row tells the distance in its reason, not a badge. Real game (stagehand single player, Build 42.22.2, West Point riverside, wander distance 30): a haul of four logs with getMaxWeight 12 came one log a load to the origin's floor and left the one 50 tiles out; a net checked 3 hours before was checked (0.25 XP after the multiplier) and baited, and a sixth carried net was placed in the water, the survivor back on the origin after; a box trap with a squirrel placed through `TrapBO` was emptied (4.8 XP after the multiplier), baited with a spare carrot (hunger -0.08 to -0.03) and the chore ended with the loaded-ground reason; critical thirst in the middle of a load sent the survivor home before it ate; a stop with three logs carried put them down beside it and cleared the receipt. Not run: a server or loopback session, a base upstairs, Hide first, a far trap round, a live catch. Review round (0.28.0): a log square, net or trap that cannot be reached is left for the rest of the plan (`Roam.miss`: at once when the work failed, after a second cut try, since the stock path action stops itself on failure) so the rest is worked; the survivor's own traps are remembered by place (`AutoMindfulTraps` in Saved) and a far trap with no owner synced yet is walked to and confirmed there; a trap counts as far by what is loaded seen from the origin, not a fixed distance; the bait queued after a net check waits for the net to be there (a check can break it); a plan far from the chosen origin keeps the choice (`AutoMindfulRoam` = chosen, start, using); moving the origin cuts the roaming batch under way, so a carried load goes to the new origin; the outside-the-circle distance is looked for on demand over the loaded ground (100 tiles) and the circle's scans are cached by origin with interior water skipped; the yoga-mat menu offers the roaming commands; a clicked origin snaps to standable ground beside it (`Roam.standable`); logs in another's safehouse are not picked up.
- Built in 0.29.0, the second slice: four chores (`Tending.lua`, `Crops.lua`, `Animals.lua`, `Washing.lua`, `Media.lua`, `Activities/TendCrops.lua`, `Activities/AnimalCare.lua`, `Activities/Wash.lua`, `Activities/Media.lua`, `tests/stations_chores.lua`, `tests/chores_world.lua`, `tests/stock_stations_chores.lua`). Tend crops and Animal care roam; Wash clothes and Watch and listen work where the survivor stands. Read from the game: a client lists plants through `CFarmingSystem.instance` (a furrow is state `plow`, `canHarvest` is alive with a crop); only the harvest pays Farming XP, health / 2 + 25 (15 less after bad care) clamped 1 to 100, and only to the plant's owner (`getOnlineID` on a server, `getPlayerNum` in single player, set when sown); a water use is 0.2 litres and 10 points, at most 10 an action; each cure use takes 10 plus the Farming level off; seeds come from `farming_vegetableconf.props` (`seedTypes` else `seedName`), the menu's `predicateGoodSeed`, and `PlantGrowingSeasons` with `sowMonth`. Animals: designated zones (`DesignationZoneAnimal.getAllZones`, `getAnimalsConnected`, `getHutchsConnected`); hand watering 0.05 litres a tick for 2 Animal Care XP, hand feeding 4 to 9, petting 5 to 9 on its timer, milking and shearing 2 to 4 a pull, an egg from a nest box 1; the menu offers water and food at 0.1; above stress 40 at Animal Care 7 or lower `ISMilkAnimal` sets the flee chance to 120 (shearing has the same check), so neither is done then; no animal or zone has an owner and no animal action checks a safehouse. Wash: the menu's `onWashClothing` at an object with water in the survivor's building, `ceil(4 + 3 x blood + dirt)` litres an item, no XP. Media: `ISRadioInteractions` pays 50 x a code's amount for each line not heard (`isKnownMediaLine`) to survivors within 5 tiles on the device's floor, nothing at or above `LevelForMediaXPCutoff` (3 by default), the server paying it on a server; the 33 skill codes are checked against the file. Departures from the rows above: water is poured only from a watering can (`Base.WateredCan`), never drinking bottles, and the can is filled at water inside the circle; the harvest stays with the survivor (no harvest while it carries all it can); troughs are not filled (hand feeding and watering pay XP and need no trough); luring is not done (it pays no XP in the code); a carried CD player is not used and a device with a tape in it is passed over; on a server, ground with another player within 12 tiles or in another's safehouse is left. The device's on or off state, channel and volume and the tape are put back after each tape and on any stop (`Media.restore`, `restoreAfter`). Real game (stagehand single player, Build 42.22.2, West Point at 11699, 6901, wander distance 10 to leave a farm plot 16 tiles away out): a ripe carrot the survivor owned was harvested (16.25 Farming XP after the x0.25 multiplier, 65 raw), a crop at water 20 was watered to 100 from a watering can, a furrow was sown from the sixth carrot seed (five kept) and the seedling watered; a farming tape played on a battery TV the fixture placed (off, channel 200, volume 0): its lines paid 37.5 Farming XP after the multiplier and the TV went back off at volume 0 with the tape out. That first run left the ejected tape in the main inventory, because the game makes a new item when it ejects one, so tapes are now lent by kind and count; a second run put both tapes back in their bag (75 Carpentry XP after the multiplier). A bloody T-shirt and dirty jeans from a bag were washed at a house sink and went back into the bag wet. Not run: Animal care, a fill at water, a server or loopback session, a stop in the middle of a tape. Review round (0.29.0): a tape is played and taken out only while the device holds its title (`getMediaIndex` against the tape's `getRecordedMediaIndex`), so another player's tape put in first is never played, ejected or switched off; the chore takes a tape out of its bag itself and its restore puts the one of that title back (no loan by kind), and favourite tapes are not played; the crop actions ask again as they start that no other player is within 12 tiles and that a furrow is still empty; only seed items (names ending in Seed or Seeds) are sown, and only good ones count toward the five kept; sprays keep the last five; milking asks the stress before each pull (`ISMilkAnimal.milk` wrapped), waits for Animal Care 8 on a server where the pulls run, never milks into the watering can or while a favourite of the container's kind is in the main inventory (the action moves on to another of its kind when one fills); no pet while the hands hold what `isForceDropHeavyItem` drops; an animal is held still (`setBlockMovement`) from the walk to the end of its step; the wash gets the soap list only when no soap carried is a favourite or held, and leaves 20 litres in the water it uses.

### R12 (0.24.0): running and attended experiments

- Sprinting spike first: a fixture command forces a jog loop and logs Sprinting XP, endurance and the run animation; only if XP rises, the route chooser, the force-run hook and the endurance hysteresis; blocked with a reason if no XP after 5 real minutes. Then rod fishing, forage walk, tracking and Nimble, each blocked while away and labelled experimental; the forage walk and tracking stands inside the roaming circle, with the forage finds feeding riders (Knapping, Masonry, Maintenance, Carving, Pottery) through release 9's chain.
- Real game: an indoor hall route, XP close to 3 raw per real minute at x1.0, never below endurance 0.5; single player only until a loopback check shows a client earns movement XP; a forage walk that stays inside its circle, picks up only what riders want, and comes back to the origin where Carving uses the branches it found.

## 8. Open questions for the user

Answered by the user (2026-12-02): the plan is approved, build R1 then R2 in order. 1: yes, log off by default while away, on shared servers too. 2: surplus only (never favourites, worn or equipped items, never the last 5 of a type). 3: yes, read books for hand-trained perks, in idle time only. Questions 4 to 7 take the recommendations below (fast-forward a single-player opt-in, off by default; Carpentry sawing only; borrow the outer bag; Mechanics only on a designated car).

1. Log off by default while away? Recommendation: yes, Log off is the default for every activity while the player is away (indoor only when zombies are close, outdoor as soon as one is seen), on shared servers too, because a disconnect is the only thing that reliably saves an unattended survivor there; the 15-second countdown protects a present player. If you prefer Keep still on servers you share, the setting can default per world type.
2. Materials: should consuming activities (crafts, Tailoring fabric, fuel in loops) default to surplus only, never favourites, worn or equipped items, and never the last N of a type? Recommendation: yes, with N = 5, and "Any spare" as the alternative; the row shows what will be used before it starts.
3. Books for perks you train by hand: should Second Nature also read books for perks that gained XP from your own play in the last 24 game hours? Recommendation: yes, default on, read only in idle time so it never delays a plan.
4. Fast-forward: AutoAll speeds up the game while it works; Second Nature has avoided changing game speed. Should it offer "Speed up while training (single player)", off by default, dropping to normal speed on danger, any walk or any care? Recommendation: yes, as that opt-in.
5. Carpentry: only sawing logs into planks (no world changes), or also building furniture for XP at a spot you choose? Recommendation: sawing only until you ask for building.
6. An item two bags deep in a bag on the floor: fetch it by borrowing the outer bag (returned after), or only report it? Recommendation: borrow the outer bag; it goes back through the same loan.
7. Mechanics on your only working car, when you allow it? Recommendation: never by default; allowed only on a car you designate, with every part reinstalled before it leaves.

## 9. Risks and unknowns to check in game

### 9.1 Before R2

- Whether `ISLoadBulletsInMagazine` and `ISReloadWeaponAction` use rounds in worn bags (`RemoveOneOf(key, true)` against the non-recursive `containsWithModule`) and that the load stops exactly when the main inventory runs out.
- Real per-round times in single player at levels 0, 5 and 10, and that a 100-round magazine completes as one action.
- Item IDs surviving save and load in single player and multiplayer, and how a client sees an ejected magazine's new ID.
- The hotbar re-attach call for a gun that was on the back or belt.
- The client path of `ISInsertMagazine:perform` racking (`:134`), so the rack-free rule holds on a server.
- Whether modded drums and guns fire the vanilla XP events (the XP watch covers it if not).

### 9.2 Before later releases

- Floors: `BuildingDef` levels and rooms in real buildings; stair squares; scan time in a 20-floor building (add lazy floor expansion only if it is slow).
- Books: re-reading a finished volume; the reading-time conversion.
- Logging off: the exact calls, behaviour while chased, and whether servers keep a disconnected character in the world for a while (a risk on shared servers).
- Fitness: queuing without the panel; decay timer at 10.
- CraftKit: reading XP awards and tool flags from `CraftRecipe`; whether loop recipes with Lua callbacks change outputs; condition loss on the user's tire loop when that mod is installed.
- Mechanics: the success-chance API and the 24-hour record on a client.
- Sprinting and Nimble (answered in 0.25.0, stagehand loopback, Build 42.22.2): the pathfinder moves a survivor at walking speed (1.9 tiles a second) whatever `setForceRun`, `setForceSprint`, `setForceAim`, `setRunning` or `setPathfindRunning` say, because IsoPlayer rebuilds run, sprint and aim from its input state every frame. `setAutoWalk` with `setAutoWalkDirection` takes a direction like an input, and with `setForceSprint` set each frame the survivor really sprints (4.5 tiles a second, Endurance 1.0 to 0.75 in 15 s); `setForceAim` with it aims on about a sixth of the frames. A loopback client earned no Sprinting XP in 4.5 minutes of sprinting (`OnPlayerMove` is fired only where there is no network), so both are single player only; in a single-player session the same walks earned Sprinting XP (2 in 95 s, with Fitness) and Nimble XP (1 in 105 s, the roll's expectation at a sixth of the frames aimed). `setSneaking` is followed by the pathfinder (1.3 tiles a second). Running (0.25.1, single player): with `setForceRun` set each frame instead, an auto-walking survivor is `IsRunning()` on every frame for three minutes, about 3.3 tiles a second with the turns, Endurance down about 0.15 a minute against about 1.1 sprinting, and the same XP a minute (the roll is on the real clock), so Sprinting runs.
- Sneaking and Lightfooted (0.25.0, read from the bytecode; single player showed zombies in plain view beside the survivor paying Lightfooted XP, and the run with zombies only behind walls was cut short when the survivor died): `IsoZombie.spottedNew` is reached from `IsoPlayer.updateLOS` through `TestZombieSpotPlayer`, which it calls only for a zombie whose square the player's line of sight reaches (`isCouldSee`, or `canSee`). A zombie a wall hides, or one on another floor, is never tested, so it pays nothing; the XP comes from zombies in view that do not notice the survivor. The XP branch of `spottedNew` runs only in single player or on a server (a client skips it), and the zombies near a loopback client are simulated by that client.
- Real hunger drift while meditating, so the forecast's buffer is honest.

### 9.3 Risks

- Training inside Autopilot changes one visible behaviour: walking or acting during training pauses it instead of ending it. Mitigation: a clear "Paused while you play; continues after 10 s" line; Stop still stops.
- A restore step that cannot finish (origin full, unreachable) must wait and say so, never loop; the job ends with the receipt owed and visible, as `Supplies.returnAction` already behaves.
- Stock loans return the right count of the right type, not the same items; they are used only for items the game recreates (rounds, magazines), never for items whose condition matters.
- Moving Train Both into the plan touches the most intricate code in the mod; it is gated by the existing suites and can stay an adapter.
- Logging off is drastic; it happens only while away, after a sound, after the countdown when presence is unsure, and it can be turned off.
- Multi-floor scans and broad want predicates add scan cost; bounded by rooms-only scanning, caching and measurement before R3 ships.
- AutoAll may still be loaded: `Coexist.lua` stays, and Second Nature's plan counts as optional work for `Coexist.owner` the way kitchen practice does.

### 9.4 Noticed outside this scope

- The three item traversals (`scanSupplies`, `findCareItem`, the scout probe's vessel walk) could share one walk later, with their tests as the oracle.
- Care loans (food, tools borrowed by Autopilot) are not saved across reloads either; the receipt machinery could cover them later.
- `Supplies.report` (`Supplies.lua:847`) hard-codes four kinds in its counts and text; it could read the registered wants.
- AutoAll's generator finish path leaves the generator off and scrap in the inventory after a normal finish (`autoall-inventory.md` section 8), worth telling users who still run it.
