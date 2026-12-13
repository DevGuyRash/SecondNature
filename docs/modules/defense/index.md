# Defense

Defense keeps the survivor unbitten. It watches every zombie the client knows about, and when it takes over (on a key, or when the player is away, busy or asleep and danger comes) it fights, runs, hides, shelters, climbs, uses windows and doors, and tends to its weapon and wounds. It plays every option forward under worst-case and usual rules and picks the safest. Zombies that are far and have not noticed the survivor are counted, not simulated.

Its picture of the zombies is the core's [threat picture](../../core/index.md#safety-zombies-and-the-ladder), which every module reads. Fight or flee is also a [rung of the safety ladder](#the-fight-or-flee-rung), so jobs hand the survivor to Defense instead of only stopping or logging off.

## What the player sees

- The key (`defense.toggleKey`, Insert by default) takes control at once and gives it back. Holding a movement key (1.5 s by default) or aiming gives it back too. The status line at the top of the screen says what Defense is doing and how to take control back.
- Automatic takeover: never, when the player is asleep or away, when busy, sitting or idle (the default), or on any danger. It never takes over while the player drives.
- Fight back: never, only when cornered, winnable fights (the default), or clear the area.
- With an open wound, two health drops within five seconds put care ahead of resting. When it’s safe and the action queue is free, Defense can queue treatment with a bandage from your inventory or a worn bag. Defense doesn’t force you to stand. The game controls whether you stay seated during the animation. **Health falling, no bandage** means it found none. Defense checks again without cancelling your own rest. Take over to get supplies.

### Reading the threat ring

With **Show the Defense status line** and **Show where zombies are around you** on, crescents at your feet group zombies by direction, even off screen. The most urgent activity sets the colour and shape for that direction:

- **Solid red:** attacking. **Solid orange:** chasing or closing in.
- **Yellow outline:** searching. **Violet dashes:** following a noise.
- **Faint grey:** idle. **Faint blue-grey:** busy elsewhere.

A chevron points to the nearest active threat in that direction, not necessarily the one that set the colour. A number appears for two or more active threats. Faint marks get neither a chevron nor a number and never add to the group count.

## Kill history

**Kills** shows how many zombies the game credited to this survivor since joining. Hover for the past 30 minutes, day and week in real time, the current or last fight, earlier fights and the total since tracking began. Click to cycle through those counts. Right-click for a custom window of 1 to 10,080 minutes or to show a streak. A gap of more than a minute ends a streak and separates fights. Hiding the counter leaves counting on. Switching off Defense stops it.

## The fight-or-flee rung

`Defense/Rung.lua`, registered from `Feature.install` as `defense.fight` (order 200, `control = "defense"`; a switched-off Defense registers nothing and the ladder is Autopilot's alone). It is the ladder's second step: after Autopilot's pause (100), before hiding (300) and logging off (400).

- **When it is asked.** Danger while nobody is at the controls (the core's presence is not "present"), the work running (Autopilot's "If zombies come while you are away" is "Fight or flee first", the default) wants it, and Defense's own "Automatic takeover" is not "Never". The pause rung comes first and keeps still for work that is still while the zombies are only in view, so Defense is reached when the ladder would otherwise hide or log off: zombies close, or work on the move or outdoors.
- **What it does.** The ladder claims the survivor for Defense at its priority (Autopilot's care and Logistics' jobs yield to it: their batches and claims are refused while it holds the survivor, and the update is Defense's, so Autopilot's work is paused) and the rung engages the controller (`Controller.engage`): the ordinary engaged behaviour, under the per-frame budget above. A survivor Defense takes on its own trigger while the player is away (the core's presence is not "present", or Defense's own "afk" or asleep reading of the activity, `Trigger.away`: a pointer that moves does not make a survivor that has not stepped or aimed for the afk time the player's) is the ladder's from that moment (`Controller.adopt`, `Ladder.hold`), usually before the game's counts read any danger, so that the ladder gives it back when it is over; one taken while the player is there, or on the key, is the player's and is never given back by the ladder.
- **Not for fire, not the player's.** A survivor on fire goes to the next rung (the log-off is the way out). A fight the player started (the key, or taken while they were there) is held but never judged or given back by the ladder, whatever "Automatic takeover" says.
- **Hand-off.** When the rung gives up, Defense keeps the survivor until the rung that takes it from here has; if none does, Defense takes it again on the next tick. Defense gives a takeover the ladder holds back by itself when it sees nothing and the game's counts agree, with Autopilot's work running or not, and when Defense is switched off. A Logistics job Defense paused goes on when it gives the survivor back.
- **Holding.** While Defense's own picture still shows a threat (or a zombie down within four tiles) the rung holds whatever the game's counts say: a chase reads clear for a moment now and then.
- **Giving back.** When the danger is clear the ladder releases the claim and Defense stands down (`Controller.release`: its auto-walk, gait and queued actions are undone); Autopilot's work goes on after its quiet spell.
- **Moving on.** When Defense's plan of the whole picture finds no option safe even at the worst (`Planner.decide`: `safe` false for the best option, a plan that is not the provisional one made meanwhile and not a place to hide from zombies that have not noticed) for a second (`Rung.UNSAFE_S`; a plan or two that finds a way as the zombies close in does not reset it, a safe judgement that holds for a second does), the rung cannot act: the survivor is let go and the ladder goes on to hide or log off. Defense then holds off its own takeover of an absent player until the danger is clear, so that it does not take the survivor back; the next danger starts afresh. A moving car (never taken over) and a refused claim (the player's own input, another automation mod) make the rung unable too.

## Not stalling the game

An earlier version could freeze the game's thread for a second or more with a couple of hundred known zombies (issue 264: 106 s of stalls in twenty-five minutes, and 13,466 of 32,666 log lines were its console prints). Defense now keeps these rules:

- **One time allowance for the whole frame** (`Defense/Budget`). `Controller.step` begins each frame's allowance from the smoothed frame time: a quarter of it, at least 1.5 ms and at most 5 ms (a plan in a hurry, one with no plan to keep or contact within 6 s, gets 60 percent of a frame and at most 10 ms). The picture's think, the plan's slice, the weapon search, the chores and close combat's choosing all draw on it; 1.2 ms stays back for what a frame cannot put down. Work that cannot yield polls the deadline (`Budget.over`, close combat stops refining at the cap).
- **Every plan is made in slices**, the first and one asked for "now" included. A plan is a coroutine that puts itself down when its slice is spent. Reading the ground and the offers (windows, climbs, ropes, throwables, the bag scans), the rollouts and each play put themselves down too, and the chores that read the world at length (a part to go back for, loose items to pack) are jobs of their own. A frame whose allowance is spent leaves the plan to the next frame, and a plan that has waited three is given a sliver, so nothing starves it.
- **While a plan is made** the survivor keeps its last plan; with none, close combat's survival fight at arm's length, or a run away from the pursuers (`Defense/Advice`'s bearing, a straight line that is clear), and a seated survivor gets up. A plan that completes after the survivor has moved six tiles, taken five seconds, or on a seat with a pursuer now known is thrown away, and an old plan is dropped. A plan that keeps failing is logged once (`Log.guardSteady`) and left alone for two seconds after three in a row.
- **A stale picture is not acted on.** The core picture is asked to refresh at once when close combat leaves a moment to the planner (`Threat.hurry`, still the same bounded job); when none has come for 1.5 s the plan is dropped and the survivor holds, and at 4 s Defense lets go.
- **Only the zombies that matter are played** (`Defense/Relevance`): near ones (within 12 tiles), those coming at the survivor, targeting it, doing something about it, or inside the sight radius where they stand, at most 32, the soonest two of every one of sixteen bearings first, so a crowd on one side never pushes out the one zombie on the other. The rest are counted by bearing in the log (`unplayed`); the picture itself reads the 60 nearest within 30 tiles in full and counts the others.
- **Nothing heavy while not engaged.** The module asks the core for the picture only when something needs it (an automatic takeover, the warnings, the ring; the settings are read twice a second, so turning one back on takes effect), reads each new one once, and shows a direction away from the pursuers in the warnings (a bearing, not a route) from a cheap estimate, never a plan. A broken weapon's parts are looked for only while threatened.
- **Logging through the core only** (`Defense/Journal`, module `defense` of `Core/Runtime/Log`): control taken and given back are events; at the detailed level a plan is one summary line (what it chose, over how many zombies of how many known, in how many milliseconds and slices), the weapon search one line, and the roster of zombies that matter one change-detected line. There is no `print`, no file of its own and no line per option, offer or zombie; `tools/verify.py` checks the source for it.

Measured in the game's own interpreter (`tests/defense/budget.lua` and `frame.lua`), on 200 known zombies (one coming) and a survivor cornered with 14 window offers: the whole plan in one frame took 150 to 370 ms; sliced the slices run past their budget by under a pause granule (2 ms) at the 95th percentile, and a whole frame of Defense stays within the cap and a granule. The real-game numbers are in the change's report.

## One owner of the survivor

Defense claims the survivor through `Core/Body/Control` at its own priority (above Autopilot's care and the jobs). Autopilot queues a batch only as the owner at the care priority (`Controller.holdsBody`, a short claim that lapses by itself) and its walks check it every frame, so a survivor Defense holds is neither queued for nor walked by Autopilot, and Autopilot is admitted again as soon as Defense lets go (`tests/autopilot/module_contract.lua` boots both).

## Code

`mods/SecondNature/common/media/lua/client/SecondNature/Defense/`, one `Feature.lua` that declares the module and installs through `Hooks` only. Nothing runs at load.

| File | Does | Built from |
|---|---|---|
| `Feature.lua`, `Options.lua` | the declaration and install; the settings schema and the per-think read of the values | the former entry file and `Options` |
| `Rung.lua` | its rung of the core's safety ladder: when it applies, the engage and give-back, the judgement that every option is unsafe | new |
| `Controller.lua` | one controller per local survivor: takes and gives back control (`Core/Body/Control`), reclaim by the player's input (`Core/Body/Presence`), the think step on each new picture, the engaged frame | `Controller` |
| `Tactics.lua`, `Fight.lua`, `Motor.lua` | carrying out the plan: evade, hide, window, climb, tie, throw, shelter, car, chores; close combat and the weapon search; moving and queueing through `Control` and `Actions` | same names |
| `Planner.lua`, `Rollout.lua`, `Brain.lua`, `Sim.lua`, `Combat.lua`, `Route.lua`, `Climb.lua`, `Gait.lua`, `Trigger.lua`, `Score.lua`, `Tuned.lua` | the pure decision code, played forward in a coarse world and a fine one | same names |
| `Readers.lua` | what the planner reads of the game that the threat picture does not: the ground, hide sight, weapon profiles, climbs, throwables, strike timing | the rest of `Sense` |
| `Budget.lua`, `Relevance.lua`, `Advice.lua`, `Journal.lua` | the per-frame budget, the zombies that matter, the cheap advice, the log | new |
| `Status.lua`, `Ring.lua` | the status line's text (a passive piece of `Core/UI/Hud`); the threat ring drawn on the ground (Defense's own element, made through `Hooks`) | `Hud` |
| `Lab.lua` | dev-only: `SecondNature.defense.lab(player, args)` (on, off, opt, reset, dump) for the test lab's fixture | `labCommand` |

What the core now does for it: the threat picture and its rules (`Core/Safety`), sorting (`Lang/Sort`), distances and bearings (`Lang/Geom`), taking and giving back the survivor, gait and auto-walk (`Body/Control`), queued actions, their stamp, timing and capture (`Body/Actions`), the player's input and activity (`Body/Presence`), drop markers (`UI/Marker`), the status line's frame (`UI/Hud`), the log (`Runtime/Log`), time (`Runtime/Clock`). The status the lab and other mods read is `SecondNature.status(character)`.

## Settings

Page `SecondNature`, section Defense, ids `defense.<id>`: `toggleKey`, `autoLevel`, `combatLevel`, `rest`, `logLevel`, `swapWeapons`, `salvage`, `markDrops`, `dropBroken`, `holdRelease`, `aimRelease`, `fightTakeover`, `assist`, `hud`, `killHud`, `killStreak`, `threatRing`, `allowSprint`, `minSprintEndurance`, `allowSneak`, `closeDoors`, `climb`, `throw`, `windows`, `glassEmergency`, `organize`, `afkSeconds`. The schema is in `Options.lua` and handed over by `Feature.settings`; values are read through `Settings.get` where the settings service exists, and from the defaults until it does. The exact names are in [saved data](../../data/index.md#defense).

## Saved data

[Kill history](../../data/index.md#defense) belongs to the local player in the current world across survivors. The two Mod Options switches apply to every local player. The HUD remembers each local player's display window.

Defense keeps five rotating files under `Zomboid/Lua/SecondNature/log/defense/`. The number in `index.txt` identifies the last file written. For example, `3` points to `log-3.txt`. A busy session can fill multiple files, so copy the ones you need before they rotate out. **Defense log detail: Off** stops recording new events to these files. Warnings and errors still reach `console.txt`.

## Testing

From the repository root with Pillow installed, run `python3 tools/ring_textures.py --check` to verify the seven shipped PNGs without writing. To stage them separately, run `python3 tools/ring_textures.py --output DIR` with an empty directory. The [ring tool](../../../tools/ring_textures.py) generates six masks and copies the original [chevron artwork](../../../mods/SecondNature/common/media/textures/SecondNature/Defense/chevron.png) unchanged. Without arguments it fills missing masks in the mod. Restore a missing chevron from Git; only update its checksum after reviewing a deliberate art change.

`tests/defense/` has the former unit suites on the module, `budget.lua` (the 200-zombie scene), `controller.lua` and `module.lua` (the contract), `rung.lua` (the ladder with Defense on and off: order, hand-over, give-back, moving on when every option is unsafe, with the real planner's judgement of a ring of sprinters); `tests/defense/arena/` the arena (whole fights in a hermetic model of the engine's combat, every scenario at or above its recorded survival: LuaJIT in the portable lane when `luajit` is installed, the game's interpreter in the native lane); `tools/lab/` the Rust lab (`sn-lab`: the game's facts, calibration, tuning, scenarios and real-game sessions). See [testing](../../testing/index.md).
