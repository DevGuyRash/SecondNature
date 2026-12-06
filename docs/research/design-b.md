# Design B: one registry, one runner, every skill

Independent design for Second Nature's training and chores suite (the brief: `docs/research/design-brief.md`). It is built from the research files the brief lists and from the current source under `mods/SecondNature/common/media/lua/client/AutoMindful/` (paths below are relative to that folder unless they start with `docs/` or `tests/`). Line numbers are from the tree as read on 2026-12-02.

## 0. Decisions at a glance

- One runner. Every training and chore runs inside Autopilot as a *plan*, not as a new controller mode. "Train Reloading" starts Autopilot with the plan `{reloading}`. Today's Yoga, Meditation and Train Both modes become plan presets. This is what the user asked for ("It should still have autopilot kicked in to take care of the user while it's doing everything"), and it removes the need for a mode per skill.
- One registry (`Registry.lua`) is the single source of truth for every startable job, every activity, its skills, words, colours, icons, phases, settings, safety class and progress reader. Every surface that hard-codes a mode today reads it instead (table in 2.1).
- The player chooses *skills and chores*, not methods. Each activity picks its method from the survivor's level and the materials scouting finds, using the game's own action timings, and shows the measured XP per minute.
- No new scanner. Activities state what they want as item predicates ("wants"); the existing buckets in `Supplies.scan`, `Nearby.scan`, `Supplies.scoutProbe`, `ScoutMemory` and the `supply()` trip machinery take a registered want exactly like `food` or `literature` today. Held, worn, nested, adjacent floor, floor bags, corpses, vehicles and remembered shelves all come for free.
- Fungible loans and a saved restore ledger. Rounds and ejected magazines are new item instances after every cycle (`ISUnloadBulletsFromMagazine`, `ISEjectMagazine` create fresh items), so a loan by item ID silently "completes" and leaves them in the inventory. Loans for such items are by type and count, and every activity that changes equipment writes a restore ledger with `Saved.set` so it is put back even after a crash, a disconnect or a reload.
- Progress, not timers. A step is stalled only when its world counter (rounds in the magazine, patches on the garment, XP, the head action's job delta) stops moving for a budget derived from the observed time per unit. That is the fix for AutoAll's large-magazine failure.
- Safety is a ladder decided by three inputs: how dangerous it is (`Danger.read`), whether someone is at the controls (`Presence`), and the activity's exposure class. Rungs: carry on, keep still, go to shelter, log off. Logging off happens only while the player is away, and it holds Second Nature's own auto-rejoin.
- Books are a care step keyed to the game's own multiplier: read the band's volume when `getXp():getMultiplier(perk)` is below that volume's maximum and enough of the band is left to gain from it. The receipt is the multiplier or the saved page count, never boredom.
- Floors are the survivor's building's floors (from `BuildingDef`), scanned through its rooms, not a 3D disc. The radius stays horizontal and means what it means today.
- Where I disagree with the obvious reading: "train asynchronously" cannot mean two timed actions at once; it becomes interleaving with rest-window fillers (books and restful practice while endurance recovers) plus background chores (traps, nets, crops). Aiming, Sneaking, Lightfooted and the six melee skills are not trainable unattended; the design says so in the UI and offers what is reasonable instead (section 7.3).

## 1. How the player experiences it

The design starts from four player questions and works back to the engine.

### 1.1 Choosing what to train

- One "Train" entry in the window's Start list and in the right-click menu opens a plan list: every training activity the registry knows, one row each, ticked or not, with a target level (default 10) and a badge for how it runs: "Runs while you are away", "Only while you watch", "Outdoors", "Single player only".
- Rows that cannot run say why in the same row, in amber: "Needs a magazine and matching rounds (none within 10 tiles, 3 containers unexplored)", "Fitness XP stops at this weight", "Needs a car to practise on".
- A quick path stays: right-click the ground, Second Nature, Train, Reloading starts a one-skill plan. Right-click a gun or magazine in the inventory: "Train Reloading with this" starts a plan pinned to that item (AutoAll's entry point, kept because players reach for it).
- The last plan is remembered per survivor and offered first ("Again: Reloading, Fitness, Meditation").
- Chores (open all cans, mend every garment, fill every magazine, sterilise bandages, read every useful book) are the same rows under a "Chores" heading; a chore ends when there is nothing left to do, a training entry when its target level is reached.

### 1.2 Seeing progress across many skills

- The Now tab shows one compact block per plan entry: icon, skill and level, XP bar with this session's gain, the method in a few words ("Fill and empty a 30-round magazine"), the measured pace ("about 38 XP a minute, level 4 in 22 real minutes"), and a status chip: Running, Next, Waiting (endurance), Blocked (reason), Done.
- A book chip on the same row: "Vol 2 read, x2.5 until level 4", or "Reads Vol 3 next (on the shelf upstairs)", or "No Vol 3 found".
- The one-line strip shows the running entry and "+2 more".
- The completion card lists every trained skill's gain, generated from the plan, not from a hard-coded Meditation/Yoga loop (`Controller.lua:343-354` today).

### 1.3 Trusting it while away

- The row badge is a promise the engine keeps: an entry that is not marked "Runs while you are away" pauses itself when the player goes away, and says so ("Paused Mechanics: it works outdoors and you are away").
- Autopilot's care always comes first: food, water, wounds, pain, sleep, Lifestyle needs and relief practice run before any training session, exactly as Autopilot orders them today.
- The Autopilot outlook ("Before you go") reflects the plan: exercise raises food use, outdoor work raises exposure, and the food line no longer cries wolf (section 6.2).
- A new "If zombies find the survivor while you are away" setting is shown next to the AFK button with its current choice: Log off (default), Keep still and hidden, Do nothing.

### 1.4 Knowing why it did or did not do something

- Every decision already goes through `DecisionHistory` with a code and label. Each activity declares its phases and reason codes in the registry, so the Log tab and the Now tab explain "Fetching 30 rounds from the shelf, floor 2", "Restoring the pistol: magazine back in, chambered as before", "Skipped Mechanics on the pickup: brakes are 65% at level 2; practises them from level 3".
- When a restore cannot be exact, the card and the Now tab say what differs ("The pistol is chambered now; it was not. Same 15 rounds.").

## 2. Architecture

### 2.1 What is hard-coded today and what replaces it

| Today | Where | Registry field that replaces it |
|---|---|---|
| Mode list and titles | `Controller.lua:48-49` `modeTitles`, admission `:4884`, begin `:4922` | `entry.title`; `admission` asks `Registry.get(id)` |
| Mode to skill and native class | `Controller.lua:50-53` `tierModes`, `practiceClasses` | Lifestyle adapters' `entry.lifestyle = {class, tierMode}` |
| Job names, colours, icons | `Jobs.lua:13-20` | `entry.title`, `entry.color` (a `Theme.colors` key), `entry.icon` |
| Start list | `Jobs.list` `Jobs.lua:119-163` | `Registry.startable(player)` plus `Registry.check(player, id)` |
| Skill bars | `Views.lua:94-128` (yoga, meditation, cooking) | `Registry.skillsOf(plan)` with each skill's progress reader |
| Strip progress kind | `Window.lua:81-83` | primary skill of the running entry |
| Phase labels | `DecisionHistory.lua:5-30` | `entry.phases` merged into the label table at definition |
| Session-end XP lines | `Controller.lua:343-354` | `Registry.skillsOf(state.plan)` |
| Progress snapshot | `Progress.lua:30` (meditation, yoga, cooking) | `Progress.snapshot(player, skills)` over registry skills |
| Settings rows | `Options.lua:208-225` (cookTraining), `Views.lua:500-519` | `entry.settings` (option ids defined in Options from the registry) |
| Resume key | `Recovery.rememberJob` `Recovery.lua:194` ("mode" or "mode:tier") | "plan:reloading,fitness" plus the legacy strings, read both ways |

### 2.2 The registry (`Registry.lua`, new)

- One table of entries, defined at load by small declaration files under `Activities/` (pure data plus functions). Kinds: `job` (Autopilot, First aid), `training` (has `skills`), `chore` (has an end condition, may have `skills` it trains incidentally).
- Queries: `Registry.get(id)`, `Registry.all(kind)`, `Registry.startable(player)` (ordered, each with `ok, reason` from `Registry.check`), `Registry.forPerk(perkId)`, `Registry.skillsOf(plan)` (deduplicated perk ids in plan order), `Registry.phaseLabel(phase)`.
- `Registry.define(def)` validates once at load and logs (never throws) a bad entry: required `id`, `kind`, `title`; `skills` are perk id strings resolved with `Perks[id]` at run time (Yoga is the one non-`Perks` skill and brings its own `progress` reader, like `Progress.yoga`); `exposure` is one of `still`, `moving`, `outdoor`; method lists are non-empty for training.
- Words: `title` and phase labels are English like the rest of the mod today; each may be a `getText` key later without changing callers.
- Options: `Options.lua` iterates `Registry.all()` after the declarations load and creates each entry's declared settings with `settings:addTickBox` / `addComboBox` exactly as it creates `cookTraining` today, keeping stable ids so saved values survive. The window's settings rows iterate the same list.
- Existing jobs are entries from the first phase: `autopilot` (job), `treat` (job), `meditation`, `yoga` (training, Lifestyle adapters that call today's `train` and gate functions), `cooking` (training with `idleOnly=true`, adapter around `Kitchen.practice`). "Train Both" is the preset plan `{meditation, yoga}` with the existing cycle policy.

### 2.3 Wants: generic items through the existing scouting

The user's words: "It's kind of just prioritizing certain items... we don't want to recreate it". So the change is to make the existing buckets accept registered predicates.

- `Wants.lua` (new, small): `Wants.define{id, match=function(player, item) ... end, count=n, label}` and `Wants.get(id)`. An activity's `wants(ctx)` returns a list of want ids it registered with parameters already bound (for example `rounds:Base.Bullets9mm`), defined on first use and cached by id.
- `Supplies.scan` (`Supplies.lua:121-212` internals): one more optional argument `wanted` (list of ids). In `visit`, after the existing classification, each wanted predicate is tested and matches go to `result.wanted[id]` with the same `{item, owned}` entry shape. Held items, worn bags and bags nested in them (`visit(..., true, true)` recursion at `:183`), adjacent containers and adjacent floor items with their reachability rules all apply unchanged.
- `Nearby.scan` (`Nearby.lua:56-184`): same optional `wanted`; `visitItem` adds matches to `result.wanted[id]`. Ground bags keep the native one-level rule (`:127-131`), corpses (`:154-160`), vehicles (`:161-176`) and safehouse rules (`Storage.permitted`) apply unchanged. The snapshot cache key (`:65`) gains the sorted want ids.
- `Nearby.find` (`:194-246`): the kind whitelist at `:195` becomes "a built-in kind or a registered want". Unknown containers remain the fallback for wants, as for food and literature.
- `Supplies.scoutProbe` (`:451`): a branch before the literature branch: `if Wants.get(kind) then return Wants.get(kind).match(player, item) end` after the existing presence and `canCollect` checks.
- `ScoutMemory`: the `supplies` whitelist at `ScoutMemory.lua:7` becomes "built-in or registered want", so a shelf where the 9mm rounds were found is remembered like a pantry.
- `supply(player, state, kind, ...)` (`Controller.lua:2237`) and `useSupply` (`:1588`): for a want, "use" means "keep it here": the item is collected through the same `loanFor` / `Supplies.transfer` / excursion path, its loan gets `defer=true` and `plan=true`, and `useSupply` returns at once. A want with `count > 1` collects up to `count` matching items from the chosen container in one owned batch (one exact transfer each, as `Supplies.transfer` does now).
- "Nested on the floor": Second Nature mirrors what the game lets a player reach without picking anything up: a bag lying on the floor is opened one level (native loot window rule). A wanted item two bags deep on the floor is reported as "in a bag inside the duffel on the floor" and not fetched; borrowing the outer bag is an open question (section 10).

### 2.4 The activity engine (`Training.lua`, new)

The engine owns everything activities share; declarations own only what differs.

- Call site: one slot in `Recovery.advance` (section 3.1) calls `Training.advance(player, state, now)`. It returns true when it queued or is waiting on something it owns.
- Context: `ctx = {player, state, now, entry, level=function(perk), options}`.
- Method contract (each activity lists methods in its preferred order):
  - `choose(ctx)` returns `setup` or `nil, reason`. A setup names the items it will use and, for each want, whether it is at hand, fetchable (known nearby or unexplored) or missing.
  - `rate(ctx, setup)` returns an estimate of raw XP per real second from the game's own action timings and XP rules, used to order available methods.
  - `step(ctx, setup)` returns one step: `{phase, message, queue=function() ... end, progress=function() return number end, unitMs=number, verify=function(before, after) return ok, reason end}`.
- Fetching: when a setup has fetchable wants, the engine calls `P.supply(player, state, wantId)` (bound through `Recovery.bind`, `Controller.lua:5327`), so trips, unknown-container inspection, scout backoff (`Controller.scoutCooling`), route rejection (`SurvivalRoute`) and return home all run as for food.
- Queueing: steps go through `P.ownBatch(player, state, phase, message, queue)` (`Controller.lua:752`), so ownership, foreign-action yielding, cooperative windows and logging are the existing ones.
- World-verified success: the engine records `before = step.progress()` and the skill XP before the batch, and on batch end calls `step.verify(before, after)`. A drained queue is never success.
- Progress-aware stall: while the batch is pending, each tick reads `step.progress()` and the owned head action's `getJobDelta()` where it has one. Either moving resets `lastProgressAt`. The quiet budget is `max(15000, 4 * observedUnitMs)`, where `observedUnitMs` starts at `step.unitMs` (computed by the activity from the game's timing and the survivor's speed) and is replaced by the measured time per unit after the first unit. A stall releases only our batch (`ActionYield.release`), re-chooses the setup, and after three stalls in a row blocks the entry with the reason ("The magazine stopped filling; it is no longer in the inventory").
- Unproductive methods: if a method completes three steps with no XP for its skill (a modded gun that never fires the XP event, a server that awards nothing), it is set aside for the plan with a visible reason and the next method is tried.
- Session accounting: `state.session.progress` becomes `Progress.snapshot(player, Registry.skillsOf(state.plan))` at plan start, so the card, the bars and the pace line are generic.
- Restore ledger: activities that change equipment declare `snapshot(ctx)` and `restore(ctx, ledger)`. The engine writes `AutoMindfulTraining = {v=1, activity, stage, ledger}` with `Saved.set` before the first change, runs `restore` as a series of owned, verified steps on stop, on switching away from the activity, on plan end, and at the next update after a load when the ledger is still there, and clears it only when the restore verifies. `Controller.update`'s early return (`Controller.lua:4379`) gains `and not Training.restoring(player)`, the same way `restoreBags` keeps the update running after a job ends (`Controller.lua:810`).
- Fungible loans: `Supplies.loanCount(player, items)` returns `{origin, fullType, count, floor, fungible=true}`. `Supplies.returnAction` gets a branch: move up to `count` items of `fullType` from the main inventory (then carried bags) back to `origin`, one exact transfer each, counting down as they land. Origins in the world are saved by anchor (square, object signature and container slot, from the private `signature` and `storageSlot` helpers in `ScoutMemory.lua:21-57`, exposed as `ScoutMemory.anchor(container)` and `ScoutMemory.resolve(anchor)`) so a saved ledger can find the shelf again after a load. Today loans live only in memory (`state.loans`); plan loans are written into the restore ledger, so they survive too.
- Equipment courtesy: switching between entries runs the outgoing entry's restore for hands and equipment only; borrowed supplies stay deferred until the plan no longer includes that activity, so ammunition is not carried back upstairs every five minutes.

### 2.5 Declaration shape, with Reloading and Fitness

```lua
-- Activities/Reloading.lua
local Registry = require "AutoMindful/Registry"
local Firearms = require "AutoMindful/Firearms" -- reads and steps for guns, magazines, rounds

Registry.define{
    id = "reloading", kind = "training",
    title = "Reloading", icon = "Reload", color = "reloading",
    skills = {"Reloading"},                  -- perk ids; books come from SkillBook
    exposure = "still", noise = 0,           -- reload actions play sounds, add no world sound
    unattended = true, restful = true,       -- costs no endurance: may fill rest windows
    combatReady = true,                      -- on danger, restore the gun's magazine first
    session = {minMs = 300000},              -- stay at least 5 real minutes when rotating
    wants = Firearms.wants,                  -- gun / magazine:<type> / rounds:<ammo>
    methods = {
        {id = "loose", label = "Load and unload {gun}",
            choose = Firearms.looseSetup, rate = Firearms.looseRate, step = Firearms.looseStep},
        {id = "magazine", label = "Fill and empty {magazine}",
            choose = Firearms.magazineSetup, rate = Firearms.magazineRate, step = Firearms.magazineStep},
        {id = "insert", label = "Insert and eject an empty {magazine}",
            choose = Firearms.insertSetup, rate = Firearms.insertRate, step = Firearms.insertStep},
    },
    snapshot = Firearms.snapshot, restore = Firearms.restore,
    phases = {reloading = "Reloading for practice", ["reloading-restore"] = "Putting the gun back as it was"},
    settings = {
        {id = "reloadOpenBoxes", tick = false, label = "Open ammo boxes (packs them again after)"},
    },
}
```

```lua
-- Activities/Exercise.lua (Fitness; Strength is the same file with "pushups")
local Registry = require "AutoMindful/Registry"
local Exercise = require "AutoMindful/Exercise"

Registry.define{
    id = "fitness", kind = "training",
    title = "Fitness", icon = "Endurance", color = "fitness",
    skills = {"Fitness"},
    exposure = "still", noise = 0, unattended = true, restful = false,
    ready = Exercise.ready,     -- start only at Endurance moodle <= 1, Pain <= 2, Heavy Load <= 2, standing room
    gates = Exercise.weightGate, -- the game drops Fitness XP from level 6 with Emaciated/Obese/Very Underweight
    methods = {
        {id = "squats", label = "Squats", choose = Exercise.setup("squats"), rate = Exercise.rate, step = Exercise.step},
        {id = "situps", label = "Sit-ups", choose = Exercise.setup("situp"), rate = Exercise.rate, step = Exercise.step},
    },
    idleAtMax = Exercise.decayDue, -- at level 10, only to win back XP the game's decay took (SkillDecay)
    phases = {exercising = "Exercising"},
}
```

- `Exercise.step` queues `ISFitnessAction:new(player, type, minutes, FitnessExercises.exercisesType[type], type)` as `ISFitnessUI:onClick` does (`client/ISUI/ISFitnessUI.lua:306-312`); progress is the skill XP and the rep counter the action keeps; the set ends natively at Endurance moodle 3 or at its minutes.
- The Lifestyle adapters keep today's engine: `meditation` declares `ready = function(ctx) return P.meditationGate(ctx.player) end`, `run = function(ctx) return P.train(ctx.player, ctx.state, "meditation") end`, `progress = Progress.perk` and `idleAtMax = true`; Yoga the same with `yogaAdmission` and `Progress.yoga`. `run` replaces `methods` for adapters that drive a native menu action.

## 3. Scheduling

### 3.1 One runner, one slot

- A plan runs in Autopilot's state (`state.recovery = true`) with `state.plan = {entries = {...}, policy, explicit = true}`. `Controller.begin` (`Controller.lua:4920`) builds it for "plan:..." jobs; the old training modes map to presets.
- The slot: in `Recovery.advance` (`Recovery.lua:1086-1159`) the explicit plan runs after everything Autopilot does for survival and comfort, and before Autopilot's own idle work: after `P.waitForSleep` and the away-only supplies (`:1142-1146`), and after `lookInside`, `refill` and `fetchWater` (`:1147-1150`, all throttled so they cannot starve the plan), and before `Kitchen.practice` (`:1151`). Idle-only entries (cooking practice, max-rank practice) run where `Kitchen.practice` runs now.
- Presence: Autopilot's own posture work waits for 10 s without input (`Presence.policy.posture`). An explicit plan the player just started runs at once, as training does today. After the player takes over (moves, acts, aims), the plan waits for the `posture` window, then resumes where the survivor stands; it walks back to a training spot only for activities with a fixed place (Mechanics at the car, a jog route).
- Danger: phases named after activities are not in Autopilot's `essential` set (`Recovery.lua:101-102`), so `Controller.threatYields` (`Controller.lua:994`) and `Recovery.optionalWork` (`Recovery.lua:106`) already pause them. Section 4 adds the rest.
- Completion: when every training entry reaches its target, the existing behaviour at `Controller.lua:3533-3548` generalises: completion card, then Autopilot carries on, saying "Selected skills reached their targets. Autopilot stays on."

### 3.2 Plans and policies (generalised `TrainingCycle`)

- `TrainingCycle.choose(policy, lastCompleted, owed, entries)` takes an ordered list of `{id, needed, eligible, progress, allowCapped}` instead of two named arguments. The two-entry case must behave exactly as today; `tests/autopilot/training_cycle.lua` runs unchanged through a two-entry adapter.
- Policies (stored per plan; the existing `cyclePolicy` option keeps its index for Train Both): `alternate` becomes round robin (next entry after the one that last completed a session), `lowest` (lowest level plus fraction first), `closest` (closest to its target first), and a new `sequential` (finish entries in the listed order).
- Owed turns generalise unchanged: the preferred entry that is temporarily not ready is owed; a fallback entry may run without spending that turn (`TrainingCycle.lua:255-273`).
- A session is the activity's natural unit (one load and unload cycle, one exercise set, one native Meditation, one patch and unpick), held for at least `session.minMs` under round robin so equipment is not swapped every minute.

### 3.3 Interleaving is where the user's "asynchronously" is honoured

- Readiness does the interleaving: Fitness is not ready at Endurance moodle 2 or more, Sprinting not ready below 0.6 endurance, books not ready in the dark. While an entry waits, the scheduler runs any ready entry, preferring `restful` ones (Reloading, books, Tailoring, Meditation) during an endurance wait. Exercise until tired, reload or read while recovering: rest time is not wasted.
- Books are a step the scheduler can place before an entry's session or in any rest window (section 5).
- Background chores run truly in parallel because the world does the work: traps roll while the area is unloaded, crops grow, nets fill. The plan only schedules visits.
- Two timed actions at once is not possible in the game's queue; the design does not pretend otherwise.

### 3.4 Yoga and Meditation in the same scheduler

- Phase 4 replaces the special branch in `advance` (`Controller.lua:3524-3678`) with the plan path for `meditation` and `yoga` entries. The adapter keeps what is particular to them: native gates, the Yoga endurance bridge, tier goals, practice care for relief and bag parking all stay where they are and are called from the adapter's `run`.
- Tier goals ("Reach a moodle tier") are an entry option `goal = {tier=n}` on the adapter entries, ending the entry when reached, as `advanceTierGoal` (`Controller.lua:3415`) does now.

### 3.5 Idle training and maximum rank

- An entry at its target is complete. It keeps running in the idle slot only when it declares `idleAtMax`: Meditation and Yoga (their benefits, as `backgroundPractice` today, `Controller.lua:4960-4965`), Fitness and Strength (only to win back XP the game's decay took, read from `SkillDecay`), nothing else, because other skills gain nothing at 10.
- Idle entries chosen by the player (cooking practice today) run with Autopilot's `explore` permission and their own throttle, exactly where `Kitchen.practice` runs.

## 4. Safety and presence

### 4.1 Exposure classes and noise

- `still`: indoors, standing or sitting in place (Reloading, Fitness, Tailoring, crafting, books, Meditation).
- `moving`: walks a route indoors or in a yard (Sprinting, Nimble later, hauling).
- `outdoor`: works in the open (Mechanics, Farming, nets, trees).
- `noise`: the activity's own world-sound radius from the game (barricading 20, unbarricading 10, mining 20, gunfire 120 to 200). The plan refuses an entry whose noise exceeds the plan's noise budget while away (default: no world sound), and says so.

### 4.2 The response ladder

| Danger (`Danger.read`) | Present | Away, `still` | Away, `moving` or `outdoor` |
|---|---|---|---|
| clear | run | run | run |
| wary (zombies in view) | pause optional work in place; alert once | pause in place (today's guard: care that needs no walking) | stop the step, go to shelter if the way is clear, else keep still; with "Log off as soon as one is seen" chosen, log off |
| engaged (chasing, very close, on fire) | pause; alert with sound | log off (default choice) after 2 s still engaged | log off at once (default choice) |

- Presence comes from `Presence.away` (input-based, or the AFK pin). The user's point that we do not know whether they are really away is handled by the pin plus the input clock: a player who touches anything is present, and present players are never logged off or walked away by the safety ladder.
- `combatReady` activities (Reloading) restore the weapon first when danger appears and the restore can be done in place: a survivor who meets a zombie should not be holding a pistol with an empty practice magazine in it.
- After danger, `still` activities wait the existing 10 s quiet (`threatQuietMs`, `Controller.lua:993`); `moving` and `outdoor` wait 60 s and return from shelter first.

### 4.3 Shelter

- `Shelter.choose(player)` at plan start for any non-`still` entry: the nearest room square in a building within the search radius (via `Grid.around`), preferring the training spot when it is indoors. Saved in the plan.
- Going there uses the existing trip machinery (`SurvivalRoute`, stock `ISPathFindAction`), refused when a zombie is within 6 tiles of the path's first leg; then the survivor keeps still (no noise) until quiet.
- Outdoor activities restore what they changed before leaving if it takes under 5 s in place (a part being installed is left to finish); otherwise the ledger keeps the debt and the restore runs when they return.

### 4.4 Logging off

- `SafetyExit.leave(player, reason)`: writes the reason and the time into the resume record (`Recovery.rememberJob`, MP copy in `Recovery.jobFile`), sets the remembered job to Autopilot (not the plan), sets Rejoin's `held = "danger"` in `rejoin.txt` (`Rejoin.lua:20-38` already has a `held` field for kick, login, tries and cancel) so the automatic rejoin waits for the player, logs a headline, plays the alert sound, and leaves the game.
- Single player: save and quit to the main menu (the world stops, so the survivor is safe until the player chooses). Multiplayer: disconnect (the character leaves the world). The exact call (`getCore():exitToMenu()` or the escape menu's own quit path) is an in-game check (section 10).
- On the next load, the window opens with a one-line note: "Logged off at 14:32 because zombies came close while you were away (practising Mechanics at the pickup)." Nothing resumes training until the player does.
- The choice is a setting (`awayDanger`: Log off when they come close (default), Log off as soon as one is seen, Keep still, Do nothing), shown next to the AFK button.

### 4.5 Level-dependent risks and "safe from level N"

- Every method has `levels = {min, max}` and may declare `gate(ctx)` returning `ok` or `false, reason, safeFrom`. The row shows "Practises brakes from level 3" using the game's live numbers, not a copy:
  - Mechanics: success chance from the part's `install` table through the game's own calculation (`Vehicles.lua:1463-1485`, the same rule `VehicleUtils.calculateInstallationSuccess` exposes); only 100% parts are worked unattended.
  - Tailoring: unpicking loses the patch with probability `90 - 5*level`% (`ISRemovePatch.chanceToGetPatchBack`); the fabric budget is shown before starting.
  - First Aid stitching on a healthy part: infection 1 in `5 + 2.5*level`; never done.
  - Smithing at low level: `minorCondition` outputs start at 5-9% condition; harmless for XP loops that reforge the same metal, refused for recipes that would consume good items.
  - Cooking: burning is handled by Kitchen's ledger as today.
- Gates are rechecked at each session, because levels change mid-plan.

### 4.6 Multiplayer

- Everything runs client-side through stock timed actions; the server grants XP as it does for a player (the reload actions' XP events run where `not isClient()`, server-emulated on MP).
- `OnPlayerMove` XP (Sprinting, running Fitness, carrying Strength) fires only in single player in this build (research: `IsoPlayer.updateInternal2`); `running` is `sp = true` until an MP loopback check proves otherwise.
- Mechanics' 24-hour XP record is not readable on a client; the activity mirrors it in mod data (`AutoMindfulMechanicsXp`, key `itemID..mechID..op`, time) with `Saved.set`, the way `SkillDecay` mirrors the server's decay timer.
- One action at a time on a client where AutoAll found batching unreliable (reload pairs, crafts), and item references re-resolved by ID or type every step.
- Safehouse rules apply to every want through `Storage.permitted`.

## 5. Skill books

### 5.1 What to read

- `Books.lua` (new): `Books.band(player, perk)` returns the useful volume for the perk's level L by the game's rule `lvl <= L+1 <= maxLevel` (docs/research/skill-books.md 1), with `maxMultiplier` from `SkillBook[skill]["maxMultiplier"..volume]` and the skill string found by reverse lookup of `SkillBook[skill].perk` (Carpentry is `Woodwork`, FirstAid is `Doctor`, Foraging is `PlantScavenging`).
- Wanted when: the skill is in the plan, L < 10, not Illiterate, `player:getXp():getMultiplier(perk) < maxMultiplier`, and at least a quarter of the band's XP is still ahead (reading Vol 1 for seven game hours to gain on the last ten XP of level 2 is a waste).
- Several trained skills: one book per wanted perk, ordered by the plan's next entries; borrowed and read one at a time (inventory room).
- Want id `book:<skill>:<lvl>`, match `instanceof(item, "Literature") and item:getSkillTrained() == skill and item:getLvlSkillTrained() == lvl`; a partly read copy first (`player:getAlreadyReadPages(item:getFullType())`). Volumes and pages come from the item scripts, so modded books with `SkillTrained` work.

### 5.2 When

- Before a session of an entry whose band multiplier is missing, when a book is at hand or known nearby (fetch costs one trip). Reading first multiplies every later XP of that band.
- In rest windows of other entries (exercise recovery, jog recovery), because reading costs no endurance.
- Not when it is too dark (`player:tooDarkToRead()`); the row says "Too dark to read here".

### 5.3 How, and the receipt

- Fetch through `supply(player, state, "book:...")`, read with `ISReadABook:new(player, item)` in an owned batch (`Controller.lua:1626-1629` is the existing read), return through the loan.
- Receipt from the XP side: success when the multiplier rose or the saved pages rose; finished when pages reach `getNumberOfPages()`. A partial read is fine: pages are kept per item type, so the next session resumes.
- Boredom reading stays separate (`readingState` rejects skill books, `Supplies.lua:31`).
- The AutoAll "Read" chore is the same engine with "every useful skill book and recipe magazine within reach" as its want list.

## 6. The two gaps

### 6.1 Scouting across floors

- The user's question answered plainly: today's 10 tiles is a flat circle on the survivor's own floor; other floors are never searched (`Nearby.lua:60`, `:197`). The new rule: the same horizontal circle on every floor of the building the survivor is in, from `square:getBuilding():getDef():getMinLevel()` to `getMaxLevel()` (clamped to -32..31). Outdoors, only the current floor. A tick "Search other floors of this building" (default on) beside the radius slider.
- Scan cost: the origin floor is scanned as now; other floors only through the building's rooms (`BuildingDef:getRooms()`, each room's level and squares inside the circle), which skips open air and other buildings. A 20-floor tower scans its rooms, not 20 discs.
- Off-floor results carry their z; `nil` squares on other floors are "no square", not "unloaded" (`unloadedSquares` counts only the origin floor).
- Ranking: `dx² + dy² + (10 * |dz|)²` until `ScoutMemory` has a measured trip time for that stop (it already records times per x:y:z, `ScoutMemory.lua:161-176`), then the measured time.
- Walking: stock pathfinding already crosses stairs (goals carry z). A failed path is a route rejection through `SurvivalRoute` as today. Ladders, sheet ropes and windows are not offered.
- The z pins to relax deliberately: `Nearby.lua:60` and `:197`, `Controller.lua:2019-2023` (follow-up targets), `:2171-2174` (return home: arrival is the origin square, whatever floor the trip passed), `Recovery.lua:267-272` (unpark a trip from any floor of the building), `ScoutMemory.lua:230-246` (`choose` accepts floors of the building), and `ActionYield.leftArea`'s floor-change stop must accept floor changes during our own trip. Fixture scans in `LifestyleCare`, `HygieneCare` and `Grid.around` follow in a later step.
- Strings that promise "same floor": `Options.lua:59`, README line 78, `docs/upstream.md:53`.

### 6.2 The food outlook

- Replace the stock check at `Outlook.lua:157-159` with time to trouble: `(sinkingAt - hunger + knownRelief + mindfulBuffer) / rate`, using the live hunger stat and `Outlook.rate`.
- Mindfulness as a bounded buffer, never as food: from `WellnessInfo` (`Info.mindfulnessCountdown`, `WellnessInfo.lua:502`), the remaining minutes at tier 2 or above times `0.004 * effect` per game minute; zero below rank 6. The text says "adds no calories".
- Unexplored containers lower the severity: no known food but unexplored containers nearby (now including other floors) is severity 1, "No food known yet; 6 containers nearby are unexplored. It looks when hungry."
- Severity 3 ("would likely kill an unattended survivor") only when no food is known, nothing is unexplored, and trouble is less than 24 game hours away; otherwise severity 2 with the forecast ("No food it could use. Hunger is fine for about 30 h; Meditation holds it off longer.").
- When food was seen but is unusable, the reason from `Consumables` (`scan.foodReason`) joins the line.
- The farewell alert fires only at severity 3, so the false alarm the user saw goes away for the right reasons, not by muting.
- The "is it recognising its capabilities" question: the hunger practice already exists (`PracticeCare.lua:115`, `target="hunger"`); the outlook now counts it.

## 7. The catalogue

Columns: method by level range; needs; unattended safety; phase (section 9). "Raw" XP is before the boost (x0.25 with no boost points for most non-physical skills), traits, books and sandbox multipliers; the engine shows measured XP, not these numbers.

### 7.1 Skills

| Skill | Method by level | Needs | Unattended | Phase |
|---|---|---|---|---|
| Reloading | 0-4: loose-round gun load/unload (4 raw per round, 100%) else magazine fill/empty (4 at 50% per round) else empty magazine insert/eject (4 per insert); 5-10: same order, XP 1 at 1/3 or 1/5 | gun and/or magazine, matching rounds for the first two | yes, indoors, quiet | P1 |
| Fitness | 0-10: squats (or sit-ups) sets, rest at Endurance moodle 2 | standing room, food, water | yes, indoors; soreness 12 game hours later is treated by pain care | P6 |
| Strength | 0-10: push-ups sets; dumbbell press if a dumbbell is at hand (no faster per endurance) | standing room | yes | P6 |
| Sprinting | 0-10: jog loop between two waypoints with forced run, rest at endurance 0.6 to 0.9 | a clear route of 6+ tiles, single player | indoors or fenced yard only; spike first | P10 |
| Meditation, Yoga | Lifestyle's native practice (existing) | Lifestyle | yes (existing) | P1 adapters, P4 scheduler |
| Cooking | existing cooking practice and dish making; evolved-recipe adds; cook-to-XP | raw food, stove, fridge | yes (existing Kitchen) | P1 adapter |
| Tailoring | 0-10: patch and unpick on one garment (2 XP per patch, 2 more at `10+5L`% per unpick); sewing/knitting recipes when the plan allows materials | needle, thread, fabric | yes; fabric drains, budget shown | P7 |
| Carving | 0: stakes, trowels; 1+: plank to 12 small handles, handles to spoons; 2+/4+: spoons to forks (about 370 per plank) | sharp knife, planks or sticks, surface | yes | P8 |
| Masonry | 0: large stone to 10 stones; 1+: stone to block (20 each, 210 per large stone) | hammer and chisel, stones | yes | P8 |
| Knapping | 0: nodule to flake; 1+: flake to blade (30 per nodule); 6+: long blade then remake (90 per nodule) | hammer stone or knapping tool, flint | yes | P8 |
| Smithing and Metalworking | metal-neutral loops: bar to halves and back, block to chunks and back (pairs both skills) | forge bench, charcoal, torch for cutting | yes once a forge exists; propane and charcoal budget | P8 |
| Glassmaking | panes 0-1, then the best known recipe per crucible charge | furnace, crucible, mold or blowing pipe | yes after the melt; the melt is a fire step (attended) | P8 late |
| Pottery | one-clay mugs or plates at the wheel; pressed bricks without one | clay, wheel or press | yes; clay is consumed | P8 late |
| Carpentry | 0-3: saw logs into planks (5 each, net gain); 2+: cheapest high-XP furniture if the player allows building; barricade loop only attended (noise 20) | saw, logs; hammer, nails, planks | sawing yes; building places objects, so only with a chosen spot | P8 |
| Electrical | dismantle spare electronics (2 or 10 each); scrap into a damaged generator (5 each) | screwdriver, devices | yes indoors; devices are consumed, only junk ones | P11 (chore) |
| Maintenance | improvised whetstone batches (level 1+), Fix Saw; tree hits only attended | stones, file, damaged saw | yes for crafts | P8 |
| Mechanics | 0+: battery, headlights, radio (no roll); 1+: tyres; 3+: brakes, suspension, hood, trunk, windows; 4+: doors; 5+: windshield, muffler, tank; 7: level-7 parts; only parts at 100% success, each part once per 24 game hours | car the player designates, tools per part, key or open door | outdoors: shelter and log-off ladder; never the only working car unless allowed | P9 |
| First Aid | real wounds only (the existing First aid job); a one-time bandage per healthy body part (about 85 XP total) as an opt-in | bandages | yes for the opt-in; no other loop exists | P11 opt-in |
| Fishing | nets: place, check, re-bait (1-2 XP); rod: experimental, attended | net or rod, bait, shore | nets: outdoor chore; rod: attended | P11 nets, P12 rod |
| Foraging | walk in search mode through a forage zone at game speed 1 | outdoors, daylight | attended only | P12 |
| Tracking | stand or walk in search mode with the Tracks focus | outdoors | attended only | P12 |
| Trapping | set and bait own traps; check them when back from elsewhere (catch rolls need the area unloaded) | traps, bait | chore when the player has been away; not a loop | P11 |
| Farming | tend own crops (harvest gives XP, 1-100 per plant) | plot, seeds, water | outdoor chore | P11 |
| Animal Care | pet when the cooldown allows, hand-feed, water | an animal within 3 tiles | chore; never milk above stress 40 at level 7 or lower (game bug) | P11 |
| Butchering | slice fillets, butcher small animals already caught | knife, carcasses | yes, consumes catches only | P11 |
| Aiming | needs hits on a living target; no unattended loop | gun, ammo, target | no (section 7.3) | not planned |
| Nimble | aimed walking; whether code can hold aim while pathing is unknown | weapon, clear room | spike, attended only | P12 |
| Sneaking, Lightfooted | only rolls inside zombie spotting | live zombies | no | not planned |
| Axe, Long Blunt, Short Blunt, Long Blade, Short Blade, Spear | only hits on living targets | zombies | no | not planned |

### 7.2 AutoAll features

| AutoAll feature | Second Nature home | Notes | Phase |
|---|---|---|---|
| Train Reload | `reloading` | fixes large magazines, loose-round guns, re-seating, chamber, cleanup | P1 |
| Fill Every Magazine | `fill-magazines` chore on `Firearms` steps | returns magazines and rounds through loans on every stop path | P7 |
| Read | Books engine as a chore | XP-side receipt; returns books on any stop | P3 |
| Exercise (Muscle Manager) | `fitness`, `strength` | rest windows filled by restful entries; pain, food, water by Autopilot | P6 |
| Train Tailoring | `tailoring` | unpicks only patches it added, tracked in the ledger, even after a reload | P7 |
| Repair | `mend` chore | repairs worn garments off the body and puts them back on, which sidesteps the worn-garment sync problem AutoAll patches on the server | P7 |
| Rip | `rip` chore | favourites, worn and held items protected; outputs counted from the world | P7 |
| Dismantle | `dismantle` chore (Electrical) | results returned to source; supplies returned on every stop | P11 |
| Open | `open` chore | game recipes matched exactly by name, not substring; ammo boxes repacked on request | P7 |
| Sterilize | `sterilize` chore | outputs verified; alcohol and pot returned on every stop | P7 |
| Medicine | existing First aid job (`treat`) | already better than AutoAll's (stitch, splint, disinfect, bandage) | done |
| Cook | existing Autocook, Kitchen, Dish, Craft | heating included | done |
| Clean | `wash` chore | water budget from the fixture; self last | P11 |
| VHS | `media` chore | only below `LevelForMediaXPCutoff`; device state restored | P11 |
| Train Mechanics | `mechanics` | 100% parts, own 24 h ledger in MP, every part reinstalled before leaving | P9 |
| Fix Generator | `generator` chore | switched back on, scrap returned (AutoAll leaves it off) | P11 |
| Farming | `tend-crops` chore | harvest, cure, water, sow; seasons read live | P11 |
| Fishing nets / rod | `nets` chore / experimental rod | rod drives the vanilla state machine only while attended | P11 / P12 |
| Haul Logs | `haul` chore | delivers what fits, measured per transfer | P11 |
| Fast forward | optional "Speed up while training (single player)" | capped at 2 for path-walking activities (`ISWalkToTimedAction` refuses above 2) | P4 |
| Server repair sync | not needed | the mend chore works on unworn garments | n/a |

### 7.3 Infeasible, and what is reasonable instead

- Aiming: XP needs a hit on a living target, every shot uses ammo, and gunfire is heard 120 to 200 tiles away. The user's own idea (stand over a downed zombie and shoot its feet) works in the rules (prone, living zombies are valid targets), but a downed zombie gets up, and shooting is the loudest thing in the game. Reasonable instead: Aiming books through the Books engine (they still multiply the XP the player earns in real fights), and an attended-only "practice on a pinned zombie" later if the player asks.
- Melee skills: same constraint (living targets, wear, noise). Reasonable: Long Blade books, and Maintenance through crafts.
- Sneaking, Lightfooted: rolls only inside the zombie spotting code. Nothing is offered.
- First Aid: one-time 5 XP per body part per bandage latch; the rest needs real injury. Offer the latch as an opt-in, the existing First aid job for real wounds, and First Aid books.
- Trapping: the catch roll needs the trap's square unloaded, so the survivor must be elsewhere; a stationary AFK survivor cannot train it. Offer "check and re-bait my traps" when the player comes back from a trip.
- Foraging and Tracking: outdoors, moving, game speed 1; attended only.

### 7.4 Sprinting with a jog loop

- The rule: `XpUpdate.lua:9-23` gives Sprinting (and a separate Fitness roll) 1 raw XP at 5% per real second while running or sprinting with endurance above 0.5. Jogging counts the same as sprinting at about a ninth of the endurance cost, so the loop jogs.
- Route: two or more waypoints 6+ tiles apart on walkable, obstacle-free squares, either chosen by the player (right-click the ground: "Jog between here and there") or found automatically as the longest straight indoor run in the building (`Grid.around`, `canReachTo`). Avoid fences, trees and bushes (trips and bumps).
- Movement: queue stock path walks between the waypoints; while our walk action is the head of the queue and the activity runs, an `OnPlayerUpdate` hook calls `player:setForceRun(true)` every tick (the engine clears the flag each frame while path-walking).
- Endurance hysteresis: jog while endurance is above 0.6, stand (or run a restful entry or a book) until 0.9. Never sprint.
- Proof before trust: if Sprinting XP has not risen after 5 real minutes of forced running, the entry is blocked with "Running practice earned no XP in this game" and the spike's finding is logged.
- Honest pace: the throttle is on the wall clock, so fast-forward does not help; about 3 raw XP per real minute, about 25 real minutes to level 1 and about 180 real hours to level 10 at x1.0. The row says so.
- Single player only until an MP loopback check shows the XP event fires for a client.

### 7.5 Fitness and Strength

- XP per endurance, not per second, is the limit (about 67 reps per full endurance bar). Squats for Fitness, push-ups for Strength; burpees split both and cost 30% more.
- Readiness from the game's own start rules (`ISFitnessAction:isValidStart`, `ISFitnessUI.updateButtons`): Endurance moodle at most 2 (we start at 1 to get a useful set), Heavy Load at most 2, Pain at most 3 (we use 2), standing, idle, not in a vehicle. Sitting survivors stand first (the existing `stand` helper).
- Stiffness arrives 12 game hours later as limb pain; Autopilot's pain care handles it, and Pain above moodle 2 keeps the entry waiting with the reason.
- Weight gate: the game drops Fitness XP at level 6+ with Emaciated, Obese or Very Underweight, and at 9+ with weight trouble (`Nutrition.canAddFitnessXp`); the entry blocks with the reason rather than exercising for nothing.
- Protein: Strength XP is x1.5 with proteins between 50 and 300; the row can say "x1.5 from protein" (read-only).
- Maximum rank: the game decays Fitness and Strength when idle; `SkillDecay` already forecasts it. At level 10 the entry runs only after a loss, to win it back (in-game check: whether XP at the level-10 total resets the decay timer).

### 7.6 One engine for craft-based skills

- Carving, Masonry, Knapping, Smithing, Metalworking, Glassmaking, Pottery, Carpentry (sawing), Maintenance crafts, Tailoring recipes, Electrical dismantling and Butchering recipes all earn a flat `xpAward` when a `craftRecipe` completes. One activity family covers them: `craft:<perk>`.
- It reads recipes at run time (`getScriptManager():getAllCraftRecipes()`, as `Craft.catalog` does, `Craft.lua:54`), keeps those awarding XP to the perk that the survivor knows and can do (`HandcraftLogic`, as `Craft.logic` does, `Craft.lua:163`), and ranks them by XP per consumed input, preferring loops whose outputs are inputs of the next (plank to handles to spoons to forks; block to chunks and back).
- Materials are the player's call: the row shows "Will use: 3 planks, 1 sharp knife (kept)" before starting, and a per-plan allowance lists which inputs may be consumed. Nothing outside the allowance is used.
- Workstations (forge, wheel, press, furnace) are found through scouting as fixtures; recipes needing a fire are attended steps.

## 8. Reloading in detail (the first deliverable)

### 8.1 What the game does (docs/research/rules-physical-combat.md, Reloading)

- XP only from `ISLoadBulletsInMagazine` (per `InsertBullet`: below level 5, 4 raw at 50%; from 5, 1 at 20%), `ISInsertMagazine` (per insert: below 5, 4 at 100%; from 5, 1 at 1 in 3, regardless of rounds), `ISReloadWeaponAction` (per round loaded into a loose-round gun: below 5, 4 at 100%; from 5, 1 at 1 in 3; once per action for insert-all guns like the double barrel). Unloading, ejecting and racking give nothing.
- Speed: `0.8 + 0.1*Reloading - 0.05*Panic` for loading (`ISReloadWeaponAction.setReloadSpeed`); a 30-round magazine fills in about 19 s at level 0 and 8 s at level 10; a 100-round one in about 62 s and 28 s, as one action.
- Identities: unloaded rounds and ejected magazines are new items of the same type.

### 8.2 Finding what to use

- Wants (registered by `Firearms.wants`): `gun` (a ranged `HandWeapon` with an ammo type and either a magazine type or `getMaxAmmo() > 0`), `magazine:<type>` (items of `gun:getMagazineType()`, or any magazine when no gun is chosen), `rounds:<ammoKey>` (items of the magazine's or gun's ammo type). Held, worn, in bags, nested in bags, adjacent, on the floor, in floor bags, on other floors (after P2), in remembered shelves: all through section 2.3.
- An item-scoped start ("Train Reloading with this") pins that gun or magazine.
- Jammed guns: insert and eject still work, loose-round loading does not; the method list respects that.

### 8.3 Choosing the method

- Available methods, ordered by `rate` from the game's own timings and XP rules at the survivor's level:
  - `loose`: a loose-round gun and at least one matching round. Equip the gun (primary hand), `ISReloadWeaponAction` until full or out of rounds, then `ISUnloadBulletsFromFirearm`. Progress: `gun:getCurrentAmmoCount()`.
  - `magazine`: a magazine (a spare one first, so the gun is never touched) and at least one round. `ISLoadBulletsInMagazine(player, mag, n)` then `ISUnloadBulletsFromMagazine(player, mag)`. No gun needed. Progress: `mag:getCurrentAmmoCount()`.
  - `insert`: a magazine-fed gun and a magazine of its type that is empty (or made empty first by the `magazine` steps). Equip the gun, `ISInsertMagazine` then `ISEjectMagazine`; the ejected magazine is re-found by type in the main inventory each cycle. Progress: `gun:isContainsClip()` flips plus the head action's job delta.
- Any capacity works because nothing assumes a duration: a 100-round drum is one long action whose round count keeps moving.
- Partial supplies work: 7 rounds for a 30-round magazine load 7 and unload 7.
- Modded guns that never fire the XP event are set aside after three productive-looking cycles with no XP (2.4).

### 8.4 Stalls

- Budget `max(15000, 4 * observedUnitMs)`: the first unit's estimate is the base time per round divided by the survivor's reload speed; after the first round it is the measured time. A magazine that stops filling because it left the inventory, a gun swapped out of the hand, or a server that never confirmed a transfer is a stall; a big magazine filling slowly is not.
- Stall handling: release only our batch, re-find items (by ID, then by type), retry; three in a row block the entry with the cause.

### 8.5 Restoring the exact starting state

- Snapshot before the first change (saved with `Saved.set`): hands (primary and secondary item IDs, two-handed), the gun (`isContainsClip`, current ammo, `isRoundChambered`, `isJammed`, magazine type), the chosen magazine (type, rounds, where: seated, a carried container by its bag's item ID, or a world anchor), rounds of the ammo type by container (counts), and any ammo box opened (type, count, origin).
- Restore order, each step an owned, verified vanilla action:
  1. Release our batch.
  2. Empty the practice magazine (unload) if its count differs from the target.
  3. Return borrowed rounds and magazines through fungible loans, and put carried rounds back into their bags, leaving exactly the target count of rounds in the main inventory. Loading then stops exactly at the target, because the load action stops when the inventory has no more rounds; no forced stop at a count is needed.
  4. Load the magazine to its original count.
  5. If the magazine was seated, equip the gun and insert it. Insert queues a rack when no round is chambered and the magazine holds at least one shot (`ISInsertMagazine`); if the gun was not chambered before, that queued rack is removed from the queue before it starts (it is adopted as our action by `ownAction`'s child adoption, `Controller.lua:733-736`), and the chamber is checked afterwards.
  6. Loose-round guns: unload, clear the chamber with a rack if it was not chambered before, load the original count with exactly that many rounds in the main inventory, and handle a queued rack the same way.
  7. Re-equip the original hand items, or put the gun back where it was.
  8. Pack opened ammo boxes again with the game's own recipe and return them.
- When a target state is not reachable with vanilla actions, the restore stops at the closest state with the same rounds and says what differs. The ledger is cleared only after the final check passes; three failed attempts per step leave the notice up and stop retrying.
- Danger: Reloading is `combatReady`, so on danger the in-place parts of the restore (re-insert the original loaded magazine) run first.

### 8.6 Borrowing and books

- Gun, magazines and rounds from shelves, floors and bags are borrowed through the existing loan path; rounds and magazines as fungible loans; all deferred while the plan includes Reloading and returned when it does not.
- Reloading books (x1.5, x2.5, x4, x6, x8, halved by the game) come from the Books engine; at level 5+ (XP about ten times slower) the book matters most, so the band rule almost always reads it.

### 8.7 What the player sees

- Row: "Reloading 3 · 450 / 750 XP · Fill and empty a 15-round 9mm magazine · about 40 XP a minute · Vol 2 x2.5".
- Card: XP gained, rounds and magazines returned, the gun's state ("Pistol as before: magazine in, 15 rounds, chambered").

## 9. Phasing

Every phase is a small release that works end to end. Tests follow the user's rule: build the whole change first, then test outside in (real-game journey, then game-double integration, then units), with expected values from the game's rules and real output, not from Second Nature's code. Frontend changes in every phase are written by a Claude model and reviewed by a Claude model with a GPT review in parallel.

### P1a: Registry, no behaviour change

- `Registry.lua`, `Activities/` for Autopilot, First aid, Meditation, Yoga, Cooking practice; every surface in 2.1 reads the registry.
- Tests: a contract that defines a stub entry and checks it appears in `Jobs.list`, the world menu, the Now tab's bars, the strip, the card and the Log labels (`tests/autopilot/registry.lua`); existing `tests/autopilot/ui.lua`, `tests/autopilot/stock_menu.lua`, `tests/autopilot/training_scheduler_integration.lua`, `tests/completion_hud.lua` unchanged and passing.
- Real game: the release journeys in `docs/verification.md` for Yoga, Meditation, Train Both and Autopilot.

### P1b: Wants, fungible loans, the engine, Reloading

- `Wants.lua`, the `wanted` argument in `Supplies.scan` and `Nearby.scan`, `scoutProbe` and `ScoutMemory` whitelist changes, `supply` keep-mode, `Supplies.loanCount`, `ScoutMemory.anchor/resolve`, `Training.lua`, `Firearms.lua`, `Activities/Reloading.lua`, the item context menu entry, a single-entry plan (`plan:reloading`) with resume.
- Unit: method choice by level from the game's XP table; stall budget; restore planner from a matrix of starting states (spare magazine, seated only, chambered or not, loose-round with and without chamber, jammed, rounds split across bags and a shelf, an opened box) to the expected step list worked out by hand.
- Game-double integration: run the installed game's `ISLoadBulletsInMagazine`, `ISUnloadBulletsFromMagazine`, `ISInsertMagazine`, `ISEjectMagazine`, `ISReloadWeaponAction`, `ISUnloadBulletsFromFirearm`, `ISRackFirearm` Lua from the game's media root against item and character doubles (the pattern of `tests/stock_queue.lua`), with a 100-round magazine; check counts are conserved, fresh instances are returned through fungible loans, and the restored state equals the snapshot.
- Real game: extend `tests/live/AutoMindfulFixture` with a pistol and two 15-round magazines, a test-only 100-round magazine item script, a revolver, a pump shotgun, a double barrel, rounds on a shelf upstairs, a box of rounds, Reloading Vol 1 and Vol 3. Journeys: train from each start state, stop at every phase, quit and load mid-cycle, a zombie appears mid-cycle; expected XP per insert at level 0 with no boost is 4 x 0.25 = 1.0 raw-adjusted, checked from `getXp():getXP(Perks.Reloading)` deltas; then the MP loopback (`tools/server.py` with `AutoMindfulMPFixture`).

### P2: Floors and the food outlook

- Building-floor scanning through rooms, z pins relaxed, ranking with stairs cost, the new tick, the outlook rewrite.
- Unit: outlook severities from hand-computed cases (rank 6 relief -0.0072 per minute for 30 minutes; rank 10 about 6 game hours; unexplored containers; seen-but-unusable reasons).
- Integration: `tests/autopilot/nearby.lua` gains a three-floor building double with rooms and stairs; `tests/autopilot/smarter_recovery.lua` gains an upstairs-survivor, downstairs-pantry trip.
- Real game: survivor on floor 2, pantry on floor 1 (the research's smallest check), a basement, a 3-floor house; `outlook` log lines before and after.

### P3: Books

- `Books.lua`, `book:` wants, the book step in the plan, XP-side receipt, the Read chore.
- Unit: band and volume choice for every level from the game's script values; the quarter-band rule; illiterate and dark refusals.
- Integration: the installed `ISReadABook.lua` over doubles, checking the multiplier and pages receipt.
- Real game: Reloading at level 0 with Vol 1 on a shelf (reads, then trains, multiplier visible), level 2 with Vol 1 and Vol 2 present (picks Vol 2), interrupted read resumed.

### P4: Plans with several entries; Yoga and Meditation in the scheduler

- The plan editor (frontend rules apply), generalised `TrainingCycle`, readiness-driven interleaving, Lifestyle adapters driving their native practice through the plan, idle entries, optional single-player speed-up.
- Unit: `tests/autopilot/training_cycle.lua` unchanged through the two-entry adapter, plus N-entry cases for each policy and owed turns.
- Integration: `tests/autopilot/training_scheduler_integration.lua` with a plan of Reloading, Meditation and Yoga: care beats practice, owed Yoga turn survives a Reloading fallback.
- Real game: Train Both behaves as before; a plan of Reloading and Meditation rotates and the card lists both.

### P5: The safety ladder

- Exposure classes, `Shelter`, `SafetyExit`, Rejoin hold, the away-danger setting and note.
- Unit: the ladder table as cases; Rejoin `held="danger"` round trip in `tests/autopilot/rejoin.lua`.
- Real game: AFK with a zombie spawned in view and then close (single player: quit to menu, note on load; MP loopback: disconnect, no auto-rejoin); present player with the same zombie (pause and sound only).

### P6: Fitness and Strength

- `Exercise.lua`, two entries, rest windows filled by restful entries, the weight gate, decay win-back.
- Integration: the installed `ISFitnessAction.lua` over doubles for start rules and endurance stop.
- Real game: a long AFK plan of Fitness and Reloading: exercise to moodle 2, reload while recovering, eat and drink by Autopilot, stiffness pain treated.

### P7: Inventory chores and Tailoring

- Tailoring patch loop with the ledger of added patches, mend, rip, open (exact recipe names), sterilise, fill every magazine.
- Tests: each against the installed timed actions or recipes over doubles; real-game stop-at-every-phase journeys checking nothing is left in the main inventory that was not there.

### P8: Craft-for-XP family

- `craft:<perk>` with run-time recipe reading, loops, material allowance; Carving, Masonry, Knapping, Smithing and Metalworking loops, Carpentry sawing, Maintenance crafts, then Glassmaking and Pottery.
- Tests: recipe ranking from the installed recipe scripts; real-game plank-to-forks chain with XP per craft equal to each recipe's `xpAward` times the boost.

### P9: Mechanics

- 100% parts only, the 24-hour ledger, car designation, alarm and key checks, full reinstall before leaving, shelter and log-off for `outdoor`.
- Tests: success chances from the installed `Vehicles.lua` for each level and part template; real-game tyres at level 1 on a designated car, a zombie arrives mid-uninstall (part reinstalled later), quit and load with a part off.

### P10: Sprinting

- Spike first: a fixture command that forces a jog loop and logs Sprinting XP, endurance and the run animation. Only if XP rises: the route chooser, force-run hook and hysteresis.
- Real game: indoor hall route, XP rate close to 3 raw per real minute at x1.0, never below endurance 0.5.

### P11: World chores

- Generator, crops, nets, haul logs, wash, media, electronics dismantling, animal care, butchering, trap visits, the First Aid bandage opt-in.

### P12: Attended experiments

- Rod fishing, forage walk, tracking, Nimble aim-walk; each blocked while away.

## 10. Risks, open questions, in-game checks

### Risks

- Moving training into Autopilot changes one visible behaviour: walking or acting during training pauses it instead of stopping it. Mitigation: the takeover rule in 3.1 and a clear "Paused while you play; continues after 10 s" line; Stop still stops.
- The plan slot sits after throttled preventive care; if a future care step is unthrottled it could starve training. Mitigation: a contract test that a ready plan entry runs within N decisions on a calm, fed survivor.
- Restoring a chamber state relies on removing an auto-queued rack before it starts; if the game starts it in the same tick, the restore reports the difference instead of being exact.
- Multi-floor scanning cost in very large buildings; mitigated by rooms-only scanning and a longer cache for other floors, measured in game.
- Fungible loans could return someone else's identical rounds dropped into the same inventory mid-plan; acceptable (counts are the player's own), and the card shows counts.
- Logging off is a strong action; the default is only "while away and engaged", it is a setting, and it never happens to a present player.

### Open questions

- Should a want two bags deep on the floor be fetched by borrowing the outer bag?
- Does the user want building furniture for Carpentry XP (it places objects in the world), or only sawing?
- Should Mechanics be allowed on the player's only working car when they say so?
- Is the speed-up option wanted, given AutoAll had it and Second Nature has avoided changing game speed?

### In-game checks needed

- The call that saves and quits in single player and disconnects in MP from Lua without a dialog (`getCore():exitToMenu()` or the escape menu's path), and that it works while zombies are chasing.
- Whether the rack queued by `ISInsertMagazine` and by `ISReloadWeaponAction` can be removed before it starts, and when `ISReloadWeaponAction` queues it.
- `ISLoadBulletsInMagazine` stops exactly when the main inventory has no rounds of the type (rounds in bags ignored).
- Measured single-player durations for each reload action at levels 0, 5 and 10, and a 100-round test magazine.
- Whether modded magazines and guns (common large drums) fire the vanilla XP events.
- `BuildingDef:getMinLevel/getMaxLevel` and room enumeration in a 3-floor house, a basement and a 10-floor building; stock pathing across stairs to another floor's shelf at the edge of the loaded area.
- `setForceRun` with a path walk actually runs and earns Sprinting XP (single player), and whether a client earns it on a server.
- Whether XP at the level-10 total resets Fitness and Strength decay timers.
- Whether `getXp():getMultiplier(perk)` re-applies instantly when a finished volume is read again.
- Real hunger drift while meditating (`Metabolics.Fitness`) so the outlook's buffer is honest.
