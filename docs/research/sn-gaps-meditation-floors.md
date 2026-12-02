# Second Nature gaps: meditation vs the "no food" alert, and scouting across floors

Read-only research. Paths: SN = `mods/SecondNature/common/media/lua/client/AutoMindful/`, LS = `/home/rashino/.local/share/Steam/steamapps/workshop/content/108600/3403870858/mods/Lifestyle/common/media/lua/`, game = `/home/rashino/.local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid/` (class facts read with `javap` from `projectzomboid.jar`).

## 1. Meditation and the "No food it could use." alert

### Short answer

- The alert is a stock check, not a survival forecast, and it is not "wrong" about food: nothing in Lifestyle's meditation produces calories, so meditation can never be a food source.
- It is, however, over-severe and incomplete: it never looks at the survivor's hunger, never credits Mindfulness hunger suppression, and fires as severity 3 ("would likely kill an unattended survivor") the instant no edible item is found within one floor.
- A large share of the user's real-world false alarms most likely come from finding no food on the survivor's own floor (see section 2), not from the meditation gap.

### What Lifestyle meditation actually does (per the code)

- The meditate action itself touches no hunger, thirst or fatigue. Every 100 countdown units (`LSMeditateAction.lua:420`, `AdjustStatsCountdownTotal = 100`) it runs `adjustStats` (`LSMeditateAction.lua:245-278`), which changes only Boredom (up, `:265`), Nicotine_Withdrawal and Stress (down, `:263-267`), Unhappiness (`:268`), Neck pain (up, `:271`) and Meditation XP (`:273`).
- The action sets `setMetabolicTarget(Metabolics.Fitness)` every update (`LSMeditateAction.lua:324`), so while sitting it burns more energy than idle. This is the only hunger-adjacent effect of the action and it goes the wrong way. Whether it moves the hunger stat noticeably was not measured.
- Mindfulness is the lasting effect, run by `AdjustPlayerMindfulness` (`LS client/ISMeditation/Mindfulness.lua:127-161`) from `LSPerMinute.lua:731-733`. That block sits under the comment "functions that play regardless of player asleep state" (`LSPerMinute.lua:725`), so it keeps ticking while the survivor sleeps. The deltas accumulate in `LSMoodHandler.PerMin` and are flushed by `ZLSUpdate.lua:72-110`.
- Rank gates (`Mindfulness.lua:127-148`, state steps in `getNewMindfulnessState`, `LSMeditateAction.lua:27-35`): below rank 3 nothing. Rank 3+ can earn MindfulState 0.2 (stress, panic, nicotine down). Rank 6+ can earn 0.4, which adds pain relief and hunger relief (`Mindfulness.lua:144`, `doMindfulnessPainHungerReduction` `:87-93`). Only rank 10 can earn 0.6, which adds healing (`:147`).
- Hunger relief per game minute while state >= 0.4 is `-0.004 * effect` (`Mindfulness.lua:91`), where `effect` comes from the table at `Mindfulness.lua:15-32` times the sandbox `Meditation.EffectMultiplier` (0.5/1/2, `:61-66`; the `Mindfulness.lua:15-32` table). Examples without Disciplined: rank 6 = 1.8 so -0.0072/min, rank 8 = 2.4 so -0.0096/min, rank 10 = 3 so -0.012/min. Disciplined rows are higher (rank 10 = 3.5).
- For scale: SN's default natural hunger rise is 0.04 per game hour (`Outlook.lua:19`, about 0.00067/min), so tier-2 relief is roughly 10x to 20x the natural rise. It does not just slow hunger, it pulls the stat down.
- Duration per tier is `duration` from the same table times the sandbox `MindfulnessDuration` (0.5/1/2): rank 6 = 30 min, rank 8 = 90 min, rank 10 = 180 min (260 Disciplined). Each time the counter hits 0 the state steps down 0.2 (`doMindfulnessDuration`, `Mindfulness.lua:108-125`), so hunger relief lasts only while state is 0.4 or 0.6: about 30 game minutes at rank 6, about 6 game hours at rank 10 (0.6 then 0.4, 180 min each). Rough totals: rank 6 about 0.22 of the hunger stat, rank 10 about 4 (so hunger is pinned at 0 for the whole window).
- Nothing in Mindfulness touches thirst, fatigue or endurance. The only thirst/hunger code outside it is the unrelated mint curio (`LSPerMinute.lua:155-171`).
- Re-earning a tier is slow and conditional: it needs meditation time past `MindfulTotal` (500, or 400 Disciplined, `LSMeditateAction.lua:418,340`) times 1 / 3 / 4 for tiers 0.2 / 0.4 / 0.6 (`getNewMindfulnessState`, `LSMeditateAction.lua:27-35`). Meditation is also refused when Boredom > 30 (`LS client/ISMeditation/ZenWellnessContextMenu.lua:197-202`), and the action itself raises Boredom, so it cannot be chained forever.
- SN's own text already says the right thing about calories: `WellnessInfo.lua:581` "It also reduces pain and hunger, without adding calories or hydration." and `WellnessInfo.lua:380` mirrors the `-0.004` coefficient (`WellnessFacts.lua:35`, `mindfulnessRelief={5,5,0.004,4}`).

### How SN decides the alert

- Alert text: `Outlook.lua:158`, `elseif held.food <= 0 then issue("food", 3, "No food it could use.")`. Severity 3 is documented as "would likely kill an unattended survivor" (`Outlook.lua:134`). The only softer branch is "Food is cooking on the stove." (`Outlook.lua:157`).
- `held.food` comes from `stock()` (`Outlook.lua:59-123`): the sum of `hungerRelief` (`Outlook.lua:48-52`, `Consumables.lua:98-102`: relief is only counted when the item's hunger change is negative) over (a) `Supplies.scan(player, near, near)` (`Outlook.lua:61`), inventory plus the vanilla adjacent loot window, (b) when range is "walk", `Nearby.scan(player, player:getSquare(), Options.searchRadius())` (`Outlook.lua:91-98`), and (c) raw food a stove can cook (`Outlook.lua:101-120`).
- Items are dropped before counting if `Consumables.inspect` says unsafe, frozen, raw, unopenable or needs a vessel without one (`Consumables.lua:106-166`, reason string at `:113`). So "no food it could use" also hides food it can see but cannot use, with no reason shown on this row.
- Unexplored containers are tracked (`result.unknown = #area.unknownTargets`, `Outlook.lua:97`; returned as `unknown`, `Outlook.lua:141`) but never used: the issue at `:158` fires whether or not unexplored containers exist, even though the scout trip would open them. "Nothing known" is reported as "no food".
- Where it surfaces: the outlook is recomputed every 5 minutes (`Recovery.lua:31`, `outlookMs = 300000`; run at `:1022-1033`) and logs the issue list. A severity 3 issue becomes the farewell alert "Before you go: ..." when the survivor is detected as away (`Recovery.lua:984`, `:1031-1032`). The same issue is also drawn red in the Now tab (`Views.lua:187-195`) and a muted "No food known nearby." appears when idle (`Views.lua:159`).
- Separate, actually hunger-gated alert: `Recovery.lua:996-1008` only raises "Very hungry, and there is nothing to eat within reach." when the hunger moodle level is >= 3 (`need >= 3`) and `P.available` is false. That one correctly depends on the survivor's state.
- No Mindfulness awareness anywhere in this chain: `grep -i meditat\|mindful` over `Outlook.lua`, `Recovery.lua`, `Supplies.lua`, `SurvivalNeeds.lua`, `Consumables.lua` returns nothing. Mindfulness appears only in `ZenMoodle.lua`, `WellnessInfo.lua`, `WellnessFacts.lua`, `Jobs.lua`, `TrainingCycle.lua`, `Snapshot.lua:221` (display and job scheduling). The measured hunger rate (`Outlook.sample`, `Outlook.lua:25-45`) does skip over drops as "meals" (`:30-31`), so a Mindfulness-driven drop is treated as a meal and then the rate smoothing is not corrupted, but the hours-left forecast (`hoursLeft`, `Outlook.lua:125-128`) still ignores the suppression window.

### Is the alert wrong?

- About stock: no. With zero edible calories in reach, meditation will not feed the survivor, and Mindfulness only masks the hunger stat for a bounded window. It does not add calories, so a long absence still ends in trouble. Whether the game's real starvation damage tracks the hunger stat or the calorie balance was not verified.
- About severity and framing: yes, partly. It claims a likely death at severity 3 from an inventory snapshot, ignoring (a) current hunger level (a full survivor with no food is not in danger for many hours), (b) that Mindfulness at rank 6+ can cut hunger for 30 minutes to about 6 hours, and (c) unexplored containers and other floors that the scout would search.
- About capabilities: SN does not model Lifestyle's real effects as supply or buffer. Hunger relief is knowable (rank, trait, sandbox, current MindfulState, MindfulnessMinutes) from the same inputs `WellnessInfo.mindfulnessAmounts` (`WellnessInfo.lua:370-386`) already uses.

### What a fix should consider

- Make the alert about time to trouble, not item count: combine current hunger, the measured rate, carried food, known food in range, and unexplored containers. Keep severity 3 only when hunger is already high or the forecast is short; use a lower severity or a distinct line such as "No food known; unexplored containers nearby" when `held.unknown > 0`.
- If Mindfulness is modelled, treat it as a bounded buffer, not food: current state >= 0.4 gives roughly `0.004 * effect` per game minute for the remaining `MindfulnessMinutes` plus the later tier. Never let it zero the stock warning, and say so in the text ("no calories added").
- Read live values rather than hard-coding: Lifestyle sandbox `Meditation.EffectMultiplier`, `MindfulnessDuration`, `StrengthMultiplier`, rank, Disciplined, and `LSMoodles.MindfulState.Value` (SN already reads these in `WellnessInfo.lua`).
- Gate any "meditate to hold off hunger" behavior on the real preconditions: rank >= 6 for hunger relief, Boredom <= 30, seated, and the multi-minute cost to earn the tier. Meditating also burns energy (`setMetabolicTarget`).
- Add a reason when food was seen but unusable (the `description.reason` from `Consumables.lua`) instead of the bare "No food it could use."

## 2. Scouting and nearby search across floors

### Short answer

- Every nearby scan, scout trip and remembered-fixture lookup is hard-wired to the survivor's own z-level. The "radius" is a flat horizontal circle in tiles (default 10, range 2 to 30) with zero vertical extent: other floors are not 1, 3 or 10 levels covered, they are never covered.
- This is documented as intended: `Options.lua:59` says "on the same floor", README line 78 says "a loaded square on the same floor", `docs/release-0.1.22.md:3` and `docs/upstream.md:53` say the same.
- In a multi-storey house the survivor trains upstairs, the kitchen and pantry are downstairs, and Second Nature sees an empty world. That feeds the "No food it could use." alert (section 1) and the "Very hungry, and there is nothing to eat within reach." alert.

### Where the radius and z are enforced

- Setting: `Options.lua:143-145` slider "Nearby search radius (tiles)", min 2, max 30, default 10, "Search distance from the original training spot". `Options.searchRadius()` clamps again at `Options.lua:440-442`.
- Hidden clamp: `Nearby.lua:19-23` `normalizedRadius` allows 1 to 50. The slider is the tighter bound.
- Scan: `Nearby.lua:56-60` returns an empty result when `here:getZ() ~= originSquare:getZ()`. The loop at `Nearby.lua:145-151` visits `cell:getGridSquare(x, y, z)` for the origin's own `z` only, inside `dx*dx + dy*dy <= radius*radius` (a disc). No `z` loop, no stair following.
- Find: `Nearby.lua:194-197` `Nearby.find` bails (returns nil) if the survivor is not on the origin's floor. Candidate choice then minimises horizontal `dx*dx + dy*dy` only (`Nearby.lua:222-232`).
- Outlook uses the same scan: `Outlook.lua:91-98` calls `Nearby.scan(player, player:getSquare(), Options.searchRadius())`, so its food and water totals are single-floor.
- Trip construction: `Controller.lua:2019-2023` rejects follow-up targets with `target.square:getZ() ~= origin.z`. Recording the origin keeps z (`rememberOrigin`, `Controller.lua:1663-1676`). Return-home requires `origin:getZ() == here:getZ()` and gives up otherwise (`Controller.lua:2171-2174`). The arrival check requires `here:getZ() == target:getZ()` (`Controller.lua:4763`).
- Remembered fixtures: `ScoutMemory.lua:230-246` (`choose`) only considers records with `h.z == z`. Hints carry z (`ScoutMemory.lua:184-190`) and timing samples are keyed by x:y:z (`ScoutMemory.lua:161-176`).
- Other fixture and care scans: `LifestyleCare.lua:65` (`here:getZ() ~= origin:getZ()` returns nil, then `cell:getGridSquare(x,y,z)` at `:74`), `LifestyleCare.lua:58`, `HygieneCare.lua:115,174`, `WaterSources.lua:94` (one tile around the survivor, same z), `Grid.lua:42-61` (`Grid.around`, same z and same building or open air; used by `Beds.lua:25`, `Kitchen.lua:282`, `FirstAid.lua:225`), `ScoutEgress.lua:26-29` (four cardinal neighbours, same z).
- Adjacency and reach: `Grid.adjacent` and `Grid.reachable` require identical z (`Grid.lua:13-24`). The inventory-side nearby list is the vanilla loot window (`Supplies.lua:58-70`, `ISInventoryPaneContextMenu.getContainers`), which is adjacent squares only, so it never sees other floors either. `Storage.vehicleAccessible` also requires same z (`Storage.lua:68`).
- Squares that do not exist are counted as "unloaded": `Nearby.lua:150` treats `getGridSquare(...) == nil` as unloaded and `Controller`/`Outlook` receive `unloadedSquares`. See the game facts below: nil also means "no tile here at that z", which this code cannot tell apart.

### Pathing between floors

- The walk itself would work across floors: SN walks with stock `ISPathFindAction` (`SurvivalRoute.lua:136-182`, `Controller.lua:1975`, `:2052`) and `luautils.walkAdj`, and game goals carry z (`game media/lua/client/Vehicles/TimedActions/ISPathFindAction.lua:122-128`, `pathToLocationF(x, y, z)`; nearest goals are x,y,z triples at `:229`). SN builds goals with `square:getZ()` (`SurvivalRoute.lua:162,187`, `ScoutEgress.lua:36`).
- The failure is upstream of walking: the target list never contains an off-floor target, and the arrival, trip, return and memory checks all assume one z. A cross-floor target would currently be rejected at `Controller.lua:2021` for indirect trips, and could not return home at `:2171`.
- Home return writes z in `homeWalk` (`Controller.lua:2127-2136`) with `here:getZ() == origin.z` as a precondition, so a return that passes through another floor and ends on a different one is treated as failure.

### What fails in multi-storey buildings

- Training upstairs, supplies on another storey: food, water, bandages, books and pain relief on that floor are never found, `Outlook` says "No food it could use.", and the scout never leaves the floor.
- Basements: same single-floor scan, with z negative (`Controller.floorText`, `Controller.lua:390-396`, already formats negative z as "basement N"), so a basement pantry is never found from the ground floor and vice versa.
- Radius is a horizontal disc, so a tall narrow house is covered but a wide house is truncated; neither dimension is a "level count". The user's guess "10 tiles means vertically infinite" is wrong for SN: vertical reach is exactly zero floors.
- Un-seen squares above or below look like unloaded terrain (`Nearby.lua:150`), so any future diagnostic that reports "unloaded squares" will mislead.
- `Recovery.unparkTrip` (`Recovery.lua:267-272`) only resumes a parked trip if the survivor is back on the origin z; walking upstairs by hand silently drops the trip.

### What the game offers

- World height: `IsoChunkMap.LEVELS = 64` and `isWorldSquareOutOfRangeZ` accepts only `-32 <= z <= 31` (`zombie/iso/IsoChunkMap` bytecode: `bipush -32`, `bipush 31`; `IsoCell.maxHeight = 32` from `IsoCell.<clinit>`). So a 20-storey building (z 0 to 19) and a deep basement (to about -32) both fit.
- `getCell():getGridSquare(x, y, z)` (`IsoCell.getGridSquare(int,int,int)`) goes to `IsoChunkMap.getGridSquareDirect`, which returns null outside the loaded XY window or outside -32..31, and `IsoChunk.getGridSquare` also returns null when `z > chunk.maxLevel` or `z < chunk.minLevel` (`IsoChunk.getGridSquare` bytecode: compares against `maxLevel` and `minLevel`). Squares only exist where tiles exist; open air above a roof is nil, not a floor.
- Building extents are queryable: `IsoBuilding.getDef()` gives a `BuildingDef` with `getMinLevel()`, `getMaxLevel()`, `containsXYZ(x, y, z)`, `getRooms()`, and `RoomDef.level`; `IsoGridSquare` offers `getBuilding()`, `getBuildingDef()`, `getRoom()`, `isOutside()`.
- Stairs and slopes in the square API: `HasStairs()`, `HasStairsNorth()`, `HasStairsWest()`, `HasStairTop()`, `HasStairTopNorth()`, `HasStairTopWest()`, `HasStairsBelow()`, `hasFloorAtTopOfStairs()`, `getStairs()`, `getStairsDirection()`, `isSameStaircase(x,y,z)`, `hasSlopedSurface()`, `getSheetRope()`, `canReachTo(square)` (all on `zombie.iso.IsoGridSquare`).
- Pathfinder: `PathFindBehavior2` requests carry z, and the high-level A* has first-class level transitions: `zombie/pathfind/highLevel/HLLevelTransition` with bottom/top floor x,y,z, `HLStaircase`, `HLSlopedSurface`, `HLAStar`, and `HLChunkLevel.stairs/slopedSurfaces`. So stock pathfinding can walk the survivor up and down staircases and sloped surfaces to a goal on another z, provided both chunks are loaded (`HLLevelTransition.isOnEdgeOfLoadedArea`).
- Not covered by that pathfinder: ladders, sheet ropes, rooftop and window climbs, and falling. No `HL*` class models ladders, so a target reachable only by sheet rope, ladder, or climbing out a window will not be found by the stock path request.

### What a fix should consider

- Decide the vertical rule explicitly, in the user's terms. The cleanest rule that matches the user's mental model: keep the horizontal radius, and add every floor of the survivor's own building (`square:getBuilding():getDef():getMinLevel()..getMaxLevel()`), plus maybe `z +/- N` outdoors. Do not mean "vertically infinite" and do not tie it to the radius number. A separate small setting (for example "floors up or down", 0 = this floor only) avoids surprising existing users.
- Scan: loop `z` from `max(-32, minLevel)` to `min(31, maxLevel)` only for the building the survivor stands in (outdoors, only the survivor's z or a tiny window). Treat `nil` as "no square" rather than "unloaded" for z other than the origin. Replace the single `dx*dx+dy*dy` ranking with a cost that includes stairs distance or the pathfinder's own result.
- Reachability: check floors are connected through stairs (`HasStairs*`, `HasStairTop*`, `HasStairsBelow`) before offering a target; do not offer ladders, sheet ropes or window climbs. Let stock `ISPathFindAction` do the cross-floor walk (it already takes z) and treat a failed path as a route rejection through the existing `SurvivalRoute.reject`/`RouteOutcome` flow.
- Trip state: every place that pins `origin.z` (`Controller.lua:2021,2127,2171,4763`, `Recovery.lua:271`, `LifestyleCare.lua:58,65`, `ScoutMemory.lua:246`, `Grid.lua:13`) needs a deliberate rule: the target square's z may differ, the origin z is for return only, and arrival/return must accept the survivor being on a staircase mid-trip (`rememberOrigin` already warns that stair elevation is not walkable ground, `Controller.lua:1663-1676`).
- Cache and layout keys: `Nearby.scan` caches per origin and radius (`Nearby.lua:60-66`) and builds a route layout string per square (`:140-186`); with several z-levels these keys must include the floor range or stale layouts will block fresh trips.
- Cost: a 3D scan multiplies the work by the number of floors. A 20-floor building at radius 30 is about 20x the squares of today's disc, so bound it (building floors only, cap floors, skip squares outside the building for off-floor z).
- The Outlook and the "very hungry" alert should use the same scan, so the new floor rule fixes the false "No food it could use." where food is simply downstairs.
- Update the user-facing strings that promise "same floor": `Options.lua:59`, README line 78, `docs/upstream.md:53`.

## Unknowns

- Whether the game's starvation damage follows the HUNGER stat that Mindfulness lowers or the calorie/weight balance. Not checked.
- Actual in-game hunger drift while meditating from `Metabolics.Fitness`. Not measured.
- Exact behaviour of `getGridSquare` for a loaded chunk's empty z-levels versus an unloaded chunk: both returned null in the bytecode paths read, but the in-game difference was not exercised.
- Whether stock pathfinding can plan from the survivor's floor to a goal on another floor when the intermediate staircase chunk is at the edge of the loaded area. Needs an in-game trial.
- Which of the two alert paths the user saw ("Before you go" farewell, red Now-tab line, or the muted "No food known nearby."): all three are plausible from the code.

## Smallest next checks

- Reproduce in game: survivor on floor 2, a known pantry on floor 1, read `Controller.outlook(player)` and the `outlook` log line (`Recovery.lua:1027`) and confirm `issues` contains `food:3`.
- Log `BuildingDef:getMinLevel()/getMaxLevel()` and `HasStairs*` along the staircase in a 3-floor test house to validate the building-floor rule before changing `Nearby.scan`.
