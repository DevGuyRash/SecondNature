# Rules research: physical, combat and firearm skills (Project Zomboid Build 42.22)

Read-only research for automated skill training in Second Nature.
Game install: `/home/rashino/.local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid` (Lua paths below are relative to its `media/lua/`, script paths to `media/scripts/generated/`).
Java facts come from `javap -p -c` on `projectzomboid.jar` (Nov 9 build) and are cited as `Class.method`; Lua facts are cited as `file:line`.
Anything marked "inferred" or "not run" was decoded from bytecode or code reading and was not exercised in game.
Skill names follow the perk ids: Fitness, Strength, Sprinting, Lightfoot (Lightfooted), Nimble, Sneak (Sneaking), Axe, Blunt (Long Blunt), SmallBlunt (Short Blunt), LongBlade, SmallBlade (Short Blade), Spear, Maintenance, Aiming, Reloading.

## Shared engine pipeline: how any XP amount becomes stored XP

- Every vanilla award ends in `IsoGameCharacter$XP.AddXP(perk, amount, applyMultipliers=true, ...)` (the Lua global `addXp(player, perk, amount)` is `LuaManager$GlobalObject.addXp`, which calls it directly in single player and `GameServer.addXp` on a server; it returns early if the player is not `isExistInTheWorld()`).
- `AddXP` returns immediately when the character is asleep.
- Fitness XP is dropped entirely when `Nutrition.canAddFitnessXp()` is false: with Fitness level at least 9 and weight trouble (`characterHaveWeightTrouble()`), or Fitness level at least 6 with the EMACIATED, OBESE or VERY_UNDERWEIGHT trait (`Nutrition.canAddFitnessXp`).
- Strength XP is multiplied by 1.5 when Nutrition proteins are above 50 and below 300, and by 0.7 when proteins are below -300 (`XP.AddXP` offsets 119-189).
- Nothing is added once the perk is already at the level-10 XP total (for non-negative amounts).
- Profession and trait XP boosts (`SurvivorDesc.getXPBoostMap`, perk id to 0-3 points): entry 0 gives x0.25, entry 1 gives x1.0 (x1.25 for Sprinting), entry 2 gives x1.33, entry 3 or more gives x1.66, and a perk with no entry at all is also x0.25.
- Fitness and Strength are excluded from both the x0.25 reduction and the x1.33/x1.66 increase, and Sprinting is excluded from the x0.25 reduction only (`XP.isSkillExcludedFromSpeedReduction`, `isSkillExcludedFromSpeedIncrease`), so Fitness and Strength are never scaled by boosts and Sprinting is x1.0 at 0 points.
- Every other skill in this file (Lightfoot, Nimble, Sneak, the six weapon skills, Maintenance, Aiming, Reloading) is x0.25 for a character with no boost points in it, so read the real value with `player:getXp():getPerkBoost(perk)` before estimating times.
- Trait modifiers stack on top: Fast Learner x1.3 (not Fitness/Strength), Slow Learner x0.7 (not Sprinting/Fitness/Strength), Pacifist x0.75 on Axe, Blunt, SmallBlunt, LongBlade, SmallBlade, Spear and Aiming.
- A skill-book multiplier (`XP.getMultiplier(perk)`, only applied when above 1) multiplies the amount, and it only exists for Aiming, Reloading, LongBlade and Maintenance among this file's skills (`server/XpSystem/XPSystem_SkillBook.lua:163-195`).
- Book multipliers per volume I to V are x3, x5, x8, x12, x16 for Maintenance and x1.5, x2.5, x4, x6, x8 for Aiming, Reloading and LongBlade, and they apply to all XP of that perk while the level is inside the volume's band (see `docs/research/skill-books.md`).
- The sandbox multiplier is applied last: with `MultiplierConfig.GlobalToggle` true (the default) every perk is multiplied by `MultiplierConfig.Global` (default 1.0), otherwise by the perk's own `MultiplierConfig.<Perk>` option (defaults 1.0, range 0 to 1000) (`SandboxOptions$MultiplierConfig`).
- Level thresholds are per-level increments multiplied by 1.5 in `PerkFactory.AddPerk`: ordinary perks need 75, 150, 300, 750, 1500, 3000, 4500, 6000, 7500, 9000 for levels 1 to 10 (32,775 total, matching the guide), while Fitness and Strength (declared passive, base 1000, 2000, 4000, 6000, 12000, 20000, 40000, 60000, 80000, 100000) need 1500, 3000, 6000, 9000, 18000, 30000, 60000, 90000, 120000, 150000, which is 487,500 cumulative for level 10 and 37,500 for level 5 (`PerkFactory.init`, `PerkFactory$Perk.getXpForLevel`).
- New characters start with Fitness 5 and Strength 5 (`client/OptionScreens/CharacterCreationProfession.lua:424-425`).
- After the amount is added, `AddXP` loops `LevelPerk` while XP passes the next total, plays the level-up sound (not for Fitness/Strength level 10), loses levels if XP fell below the current level total, sets `CharacterStat.FITNESS` to `Fitness level / 5 - 1` for players, and fires the Lua event `AddXP` (`XP.AddXP` offsets 1000-1364).
- `AddXPNoMultiplier` and `addXpNoMultiplier` (Lua global) skip the whole multiplier chain by removing and restoring the perk's book multiplier and passing applyMultipliers=false.
- Real-time throttle used by the movement XP: `IsoPlayer.isRandXp(intervalMs, chance, perk)` keeps a per-perk "next check time" in `System.currentTimeMillis()`, returns false until it has passed, then arms the next check `intervalMs` later and returns true with probability `chance` (`ZombRand(1/chance) == 0`), so movement XP is limited to one roll per real second per perk regardless of game speed.
- Fitness and Strength decay: `XpUpdate.lua:293-325` adds 10 to a per-skill timer every game ten minutes (`getLoosingXpTick` returns 10), every positive Fitness or Strength XP award subtracts 3000 (floor -50000), and once the timer passes 20000 the skill loses 1 XP per 1200 timer units (`getLoosingXpValue` is -1), so any regular training keeps decay at zero.
- Level changes from `XpUpdate.lua:197-235`: Strength sets the trait WEAK (levels 0-1), FEEBLE (2-4), none (5), STOUT (6-8), STRONG (9-10), and Fitness sets UNFIT (0-1), OUT_OF_SHAPE (2-4), none (5), FIT (6-8), ATHLETIC (9-10).
- Engine endurance scale: Endurance is 0 to 1, `Stats.getEnduranceWarning()` is 0.5 and `getEnduranceDangerWarning()` is 0.25 (`Stats`), `IsoGameCharacter.isRunning()` is forced false at Endurance moodle level 3 or more and `canSprint()` is false at moodle level 2 or more or when an equipped item has the no-sprint flag (`IsoGameCharacter.isRunning`, `canSprint`).

## Fitness

### XP sources

- Exercise reps (the main source): `ISFitnessAction:exeLooped` (`shared/TimedActions/ISFitnessAction.lua:~118`) calls `Fitness.exerciseRepeat()` on every `ActiveAnimLooped` animation event, which runs `incRegularity`, `reduceEndurance`, `incFutureStiffness`, `incStats` (`BodyDamage/Fitness.exerciseRepeat`).
- `Fitness.incStats` awards per rep, from the exercise's body-part list: arms +4 Strength, chest +2 Strength, legs +4 Fitness, abs +2 Fitness, then multiplies by the exercise `xpMod` (`shared/Definitions/FitnessExercises.lua`); the level bonus `1 + (level-5)/10` is integer division, so it stays x1 up to level 14 and never matters.
- Per rep that gives: squats +4 Fitness (xpMod 1, legs), situp +2 Fitness (abs), pushups +6 Strength (arms, chest), burpees +3.2 Fitness and +4.8 Strength (legs, arms, chest, xpMod 0.8), barbell curl +7.2 Strength (arms, chest, xpMod 1.2, needs `Base.BarBell`), dumbbell press +7.2 Strength (arms, xpMod 1.8, needs `Base.DumbBell`), biceps curl +7.2 Strength (arms, xpMod 1.8, `Base.DumbBell`).
- Rep period constants used by the multiplayer server emulation (`ISFitnessAction.lua:127-148`): squats 3000 ms, pushups 1300, situp 1300, burpees 2400, barbell curl 2200, dumbbell press 1500, biceps curl 1900; single player uses the animation loop, scaled by the animation variable `FitnessSpeed` (`IsoPlayer.setFitnessSpeed`, about `1 + Fitness/5/1.1 - enduranceMoodle/20`, clamped at 1.5, with a "FitnessStruggle" animation below 0.85; not run, the start of the expression was not fully decoded).
- Implied raw XP per second at the base period: squats 1.3 Fitness, situp 1.5 Fitness, pushups 4.6 Strength, dumbbell press 4.8 Strength, biceps curl 3.8 Strength, barbell curl 3.3 Strength, burpees 1.3 Fitness plus 2.0 Strength.
- Running or jogging: `XpUpdate.lua:9-23` gives +1.0 Fitness at 5% chance per real second (`isRandXp(1000, 0.05, Perks.Fitness)`) while `IsRunning()` or `isSprinting()` and Endurance is above 0.5, which is about 3 XP per real minute, roughly 25 times slower than squatting.
- Melee hits: `XpUpdate.lua:70-74` gives +1 Fitness per OnWeaponHitXp event (one per damaged target) for any non-ranged weapon while Endurance is above 0.5.
- Low-endurance bonus: `IsoPlayer.updateInternal2` gives +1 Fitness with probability 1 in `300 * GameTime.getInvMultiplier()` per frame when the player is NOT in the "manually moving with no path" case (standing, exercising, or path-walking) and Endurance is below 0.25 on a non-client; the exercise action stops at Endurance moodle level 3, so this mostly needs deliberate over-exertion (inferred, not run).
- Fitness XP is also dropped by the nutrition gate described in the shared section.

### Exercise mechanics

- Start rules (`ISFitnessAction:isValidStart`, `ISFitnessUI.updateButtons`): Endurance moodle level must be at most 2 (`ISFitnessUI.enduranceLevelThreshold = 2`), Heavy Load moodle at most 2, Pain moodle at most 3, no vehicle, not climbing, not sitting on the ground or furniture (the action asks the player to get up first), and the player must be in the idle state because the fitness state is only reachable from idle (`ISFitnessAction:waitToStart`).
- The action's `maxTime` is 5,000,000 ms and it ends itself when the in-game clock passes `endMS` (`timeToExe` is the in-game minutes typed in the UI), when the player presses a movement key, when Endurance moodle level rises above 2, or when aiming, climbing or sitting starts (`ISFitnessAction:update`); it also clears sneaking and nullifies aiming at start.
- A mod can queue it without the UI: `ISTimedActionQueue.add(ISFitnessAction:new(player, "squats", minutes, FitnessExercises.exercisesType.squats, "squats"))` (as `ISFitnessUI:onClick` does, `client/ISUI/ISFitnessUI.lua:306-312`); equipment exercises need `ISFitnessUI:equipItems` logic first (the item in hand, bags unequipped).
- Endurance cost per rep: `Fitness.reduceEndurance` removes `0.015 * ln(regularity/50 + 50)/ln(51)`, which is 0.015 within half a percent at any regularity, x1.3 for the "FitnessHeavy" metabolics exercises (burpees, barbell, dumbbell, biceps), x`(1 + HeavyLoadMoodle/3)` (integer division, so x1 below Heavy Load 3).
- That is about 67 squats per full endurance bar, and XP per full bar is about 267 Fitness (squats), 133 Fitness (situps), 400 Strength (pushups), 370 Strength (dumbbell press); endurance recovery at rest is slow (see Sprinting), so XP per endurance point, not per second, is the real limit.
- Regularity: each rep adds `0.08 * ln(5)/ln(Fitness/5 + 4)` to that exercise's regularity (about 0.08 at level 0, 0.072 at level 10), capped at 100, and loses 0.002 per game day when the exercise is not used (`Fitness.incRegularity`, `decreaseRegularity`); the UI shows it as "regularity" and it only changes stiffness (below), not XP or endurance (the endurance log term is nearly flat).
- Stiffness (soreness): each rep adds `0.5 * (120 - regularity)/170` (x1.3 heavy, x`(1 + TiredMoodle/3)`) to a per-body-part pool capped at 150, and the first rep starts a 72-tick timer (12 game hours, `HOURS_FOR_STIFFNESS`) per part; after it expires, every game ten minutes `Fitness.update` adds `stiffness + 2.5` pain to the limbs for that part and drains one unit from the pool, so a long session means many hours of sore arms, legs, chest or abs starting half a game day later (`Fitness.update`, `increasePain`, `incFutureStiffness`).
- Metabolics: squats, pushups and situps use `Metabolics.Fitness`, the heavier ones `Metabolics.FitnessHeavy`, so food, water and calories are consumed during sessions (`ISFitnessAction:update` sets the metabolic target; hunger rises faster while exercising, `shared/defines.lua` `HungerIncreaseWhenExercise`).

### What each level changes

- Fitness level scales endurance and combat: `getFatigueMod` (melee swing endurance loss) is x1.0 at level 0 falling to x0.75 at 10 (0.95, 0.92, 0.89, 0.87, 0.85, 0.83, 0.81, 0.79, 0.77 for 1 to 9); `getPacingMod` (run and sprint endurance drain) is x0.9 at 0, 0.8 at 1 and 0.43 at 10; `getRecoveryMod` (endurance regeneration) is x0.7 at 0, 1.0 at 3, 1.2 at 5, 1.6 at 10, further reduced by Fat/Heavy-weight traits and low lipids or proteins (`IsoGameCharacter.getFatigueMod`, `getPacingMod`, `getRecoveryMod`).
- Fitness also adds +0.02 per level to melee combat speed (`calculateCombatSpeed`), speeds the exercise animations, lowers climbing fail chance (`getClimbingFailChanceFloat`) and feeds bump and knockdown checks (`IsoMovingObject.separate`).
- Level 5 is the neutral point for the Fitness and Strength traits listed in the shared section; from level 6 the nutrition gate applies.

### Best repeatable training, risks

- Squats or situps standing still indoors consume nothing but endurance, food and water; they need free standing room, no zombies, no pain above moodle 3, and are safe unattended while the base is quiet; they raise stiffness and pain 12 game hours later.
- Squats suit Fitness and pushups or dumbbell work suit Strength by XP per endurance point; heavy exercises (burpees, weights) cost 30% more endurance per rep for Strength-heavy gains.
- Exhaustion: a session stops itself at Endurance moodle 3, so the only harm is the delayed stiffness pain; heavy load (carrying above capacity) adds endurance cost and blocks starting.
- Noise: the fitness state does not call a world sound in the Lua above (the animation may emit audio; zombie attraction was not established).

## Strength

### XP sources

- Exercise reps: pushups +6, burpees +4.8, barbell curl +7.2, dumbbell press +7.2, biceps curl +7.2 per rep (see Fitness; squats and situps give none).
- Carrying: `XpUpdate.lua:32-36` gives +2 at 5% per real second (`isRandXp(1000, 0.05, Perks.Strength)`) while moving (inside `OnPlayerMove`, so manual or path movement) with `getInventoryWeight() > getMaxWeight() * 0.5`, which is about 6 XP per real minute.
- Tree hits: `XpUpdate.lua:43-47` gives +2 per swing that hits a tree with any weapon whose type is not `BareHands` (event `OnWeaponHitTree`, fired from `CombatManager.processMaintenanceCheck` for the `IsoTree` case and `processTreeHit`).
- Melee hits: `XpUpdate.lua:75-78` gives +`getLastHitCount()` for each non-ranged hit event.
- Unbarricading: `shared/TimedActions/ISUnbarricadeAction.lua:144` gives +2 (also scrapping stone with a hammer is defined in `ISMoveableDefinitions.lua:530`, not studied).
- All of it passes the shared pipeline (protein multiplier, no boost scaling), and decay is prevented by any positive award.

### What each level changes

- `getHittingMod` (melee damage) is x0.75 at level 0, 0.8 at 1, 1.0 at 5, 1.25 at 10, in 0.05 steps (`getDamage`); `getShovingMod` follows the same table for shove stagger and damage (`processHitDamage`, `HandWeapon.getStaggerBackTimeMod`).
- `getWeightMod` multiplies carry capacity: x0.8 at 0, 0.9 at 1, 1.07 at 2, then +0.17 per level to x1.58 at 5, x2.5 at 10 (`BodyDamage.UpdateStrength`).
- Strength also raises shove critical chance (`+2 per level`, `IsoPlayer.calculateCritChance`), force-open chance (`getBaseForceOpenChance`, `ISForceOpen.lua:72`), digging and dismantling speeds (`ISDismantleAction.lua:102`, `ISEmptyGraves.lua`), rope climbing, and bump or knockdown resistance.

### Best repeatable training, risks

- Pushups indoors standing still (ground-level exercise, no gear) give the best Strength per endurance with no consumption; dumbbell or barbell exercises need those items and are no better per endurance than pushups once the 1.3 heavy cost is counted.
- Carrying training needs the character above 50% of capacity while moving; overshooting capacity triggers the Heavy Load moodle, extra endurance drain and slower movement, so a mod would load to just over half and walk or jog a loop (not safe indoors in a small room, see Sprinting for loops).
- Soreness from pushups is arms and chest, arriving 12 game hours after the session.

## Sprinting

### XP sources (all of them)

- The only Sprinting XP in the game code is `XpUpdate.lua:9-23`: inside `Events.OnPlayerMove`, if `player:IsRunning() or player:isSprinting()` and Endurance is above 0.5 (`getEnduranceWarning`), then `isRandXp(1000, 0.05, Perks.Sprinting)` gives +1.0 raw XP, with an independent Fitness roll alongside it.
- That is one roll per real second at 5%, so about 0.05 raw XP per real second or 3 per real minute, scaled only by the boost entry (x1.0 at 0 points, x1.25 at 1, x1.33 at 2, x1.66 at 3 or more), Fast Learner and the sandbox multiplier.
- The throttle uses the wall clock, so raising game speed does not raise XP per real second (it raises XP per game hour); level 1 takes about 25 real minutes, level 10 (32,775 XP) about 180 hours at the base rate.
- Jogging counts exactly like sprinting (`IsRunning()` is true for both walk-run and the run toggle), and sprinting is not better for XP, only about 9 times more expensive in endurance, so jogging is the sustainable training mode.
- Radio broadcast lines can also grant Sprinting XP (`shared/RadioCom/ISRadioInteractions.lua:109`, code "SPR"), which is broadcast-driven and not something a mod can repeat.
- The perk's only other consumers are speed (`getSprintMod`, `calculateWalkSpeed`) and the XP table above; no other action awards it.

### Does the movement have to come from player input?

- `OnPlayerMove` fires from `IsoPlayer.updateInternal2` once per frame when `isJustMoved()` is true, the player is not an NPC, and neither `GameClient.client` nor `GameServer.server` is set, so the trigger is single-player (or host) only in this build; multiplayer uses a separate trigger in `updateRemotePlayer` that was not studied.
- `justMoved` is reset to false every frame and set true by `updateMovementFromInput` when there is input movement, or by the block "justMoved false, `hasPath()` true and `getPathFindBehavior2().shouldBeMoving()` true" (`IsoPlayer.updateInternal2`, offsets 1927-1969), so movement driven by the pathfinder (`ISWalkToTimedAction`, `ISPathFindAction`, `pathToLocation`) counts as moving and fires `OnPlayerMove`.
- `running` and `sprinting` are cleared every frame (`setRunning(false)`, `setSprinting(false)`, `updateInternal2` offset 1486-1493) and then re-derived from `UpdateInputState`: running = `isAllowRun() && inputState.isRunning()`, sprinting = `inputState.sprinting`, where the input state comes from the real run and sprint buttons, or from `IsoPlayer.isForceRun()` and `isForceSprint()` (`UpdateInputState` offsets 396-416).
- So code can drive it by calling `player:setForceRun(true)` (jog) or `player:setForceSprint(true)` before each frame's update: `updateInternal2` clears both force flags after reading them whenever `playerMoveDir` is (0,0), which is the case while path-walking, so a mod must set the flag again every tick (for example from an every-tick event) (inferred from bytecode, not run).
- `UpdateInputState` only runs when `isBlockMovement()` is false and the character is not an NPC (`updateInternal2` offset 1504-1511); the path-walk timed action does not block movement (it sets pathfinding and is cancelled by `pressedMovement`, `client/TimedActions/WalkToTimedAction.lua:13-17,37-43`), so the force flags should reach it (inferred).
- `IsoPlayer.updateInternal2` sets sprinting back to false when `isSprinting()` is true but `isJustMoved()` was false, and `canSprint()` is false when `isAllowSprint()` is false, an equipped item has the no-sprint flag, or the Endurance moodle is level 2 or more; `isRunning()` is false at moodle level 3 (`IsoGameCharacter.canSprint`, `isRunning`).
- The XP also needs the Lua handler's own check, `player:getStats():get(ENDURANCE) > getEnduranceWarning()` (0.5), so a code-driven loop must stop sprinting or jogging before Endurance drops to 0.5 and wait for recovery.
- `ISWalkToTimedAction:isValid()` returns false when `getGameSpeed() > 2` (`WalkToTimedAction.lua:6-8`), and `updateInternal2` resets the game speed to 1 when the player is manually moving with no path and speed above 1, so path-walking is the way to keep fast-forward on while training (speed up to 2).
- No Lua file in the vanilla game ever calls `setRunning`, `setSprinting` or `setForceSprint`, so there is no precedent; whether the pathfinder actually plays the run animation and moves at run speed under `setForceRun` was not run and should be checked in game before relying on it.

### Endurance cost, recovery and a loop

- Base constants (`shared/defines.lua:5-7`): `RunningEnduranceReduce = 0.0000520`, `SprintingEnduranceReduce = 0.0004550` (8.75 times larger), `ImobileEnduranceIncrease = 0.0000930/3 = 0.000031`; `IsoPlayer.updateEndurance` uses the running constant for jogging and the sprint constant for sprinting or dragging a corpse, then multiplies by further factors (trait terms for overweight and athletic, a base 2.3, `getPacingMod` from Fitness, a Heavy Load factor 1.5 / 1.9 / 2.3 / 2.8, `getHyperthermiaMod`, and `0.5 * GameTime.getMultiplier()`), and I did not fully resolve how those combine.
- Recovery while standing still (`isPlayerMoving()` false) adds the imobile constant times `(1 - Fatigue * 0.85)`, the sandbox `EnduranceRegenMultiplier` and `getRecoveryMod()` (Fitness), when Heavy Load is within the limit; while walking (not running) a slower recovery branch applies, and when the Endurance moodle is already high walking drains at one seventh of the running rate (`updateEndurance` offsets 554-770, partly decoded).
- Ratios of the base constants only: sprint drain is about 15 times the standing recovery constant and jog drain about 1.7 times, but the extra drain factors above make the real jog ratio larger, so the sustainable jog duration must be measured in game (read `player:getStats():get(CharacterStat.ENDURANCE)` while a loop runs) rather than assumed.
- Because XP needs Endurance above 0.5, a safe loop is: jog (force run) until Endurance is about 0.6, stand still until about 0.9, repeat; sprinting wastes endurance for the same XP.
- Exhaustion harm: at Endurance moodle 2 sprinting is blocked, at 3 running is blocked, and exertion at very low endurance raises the exertion and fall risk (not decoded in detail); keeping Endurance above 0.5 for the XP already keeps the character away from it.

### Does a small indoor loop work?

- Pathfinding walks through doors (open doors only; closed doors need the open-door timed action) and around furniture, but a small loop in a room has two limits: footprints are short, so the player turns often; and a sprint is stopped by collisions ("BumpType" and trip logic at `updateInternal2` offsets 3689-3790, `isInTreesNoBush` and fence/obstacle states), while jogging only slows when hitting obstacles.
- The XP check needs `isJustMoved()` and a run flag each frame; walking back and forth between two points is enough in principle, but the pathfinder must return a non-trivial path, and `getPathFindBehavior2().shouldBeMoving()` must stay true, so a short loop of two waypoints a few tiles apart is the likely minimum (not run).
- Level effects: `getSprintMod` multiplies run speed (x0.9 at level 0, 1.1 at 1, 1.3 at 5, 1.6 at 10), and `calculateWalkSpeed` adds `Sprinting/20` to the run speed term (`IsoGameCharacter.calculateWalkSpeed`).

### Noise and risks

- Footstep world sounds (`IsoGameCharacter.DoFootstepSound(float)`) use a base volume by gait of 0.25 (sneak walk and sneak run), 0.5 (walk, strafe), 0.75 (run), 1.0 (sprint) (`IsoPlayer.DoFootstepSound(String)`), multiplied by 1.4, the Lightfoot mod (x0.99 at level 0 to x0.2 at 10), Graceful x0.6, Clumsy x1.2, barefoot x0.5, and the Sneak mod while sneaking; the sound radius is `ceil(volume * 10)` tiles, halved indoors, and it is only emitted with a random chance per footstep (1 in 2 normally, more rarely when sneaking) (partially decoded, so treat the exact radius as an estimate).
- Jogging indoors therefore attracts at most a radius of about 10 to 15 tiles and about half that inside a building; sprinting is louder and costlier.
- Harm: footwear wear is not decoded here; tripping and bumps can injure (`BumpType`/`BumpFall` handling in `updateInternal2`), so a loop should avoid fences, vaults, trees and bushes.

## Lightfooted (Lightfoot)

### XP sources

- The only award is in `IsoZombie.spottedNew` (and `spottedOld`), the zombie-side sight test called from `IsoPlayer.TestZombieSpotPlayer` once per frame per nearby zombie; the Sandbox `ZombieLore.SpottedLogic` choice selects New or Old.
- When the zombie does NOT spot the player, the player is not flagged "could be seen" or "seen this frame" by any zombie, `isSneaking()` is true and `isJustMoved()` is true, then the code rolls `Rand.Next(1100 * GameTime.getInvMultiplier()) == 0` (a 1 in 1100 per-frame scale; 1 in 100 when the server is in debug), and a success gives +1.0 Sneak; a second independent roll with the same odds gives +1.0 Lightfoot (`IsoZombie.spottedNew` offsets 1757-1897).
- So Lightfoot and Sneak XP both need a live zombie in the engine's candidate range while the player crouch-walks unseen; it cannot be earned in an empty base, and each extra zombie in range adds rolls.
- Radio broadcasts can add one-time Lightfoot XP (`ISRadioInteractions.lua:110`, code "LFT").
- Code-driven movement does not matter: the movement only has to set `justMoved` (input or a path) while `sneaking` is true (`player:setSneaking(true)` works from Lua, used in `client/ISUI/ISJoystickButtonRadialMenu.lua:95`), but the zombie requirement stays.

### What each level changes

- `getLightfootMod` scales footstep volume: x0.99 at level 0, 0.9, 0.79, 0.71, 0.65, 0.59, 0.52, 0.45, 0.37, 0.3, 0.2 at levels 1 to 10 (`IsoGameCharacter.getLightfootMod`, used only in `DoFootstepSound`).
- No unlocks beyond quieter movement.

### Best repeatable training, risks

- Not trainable unattended: it needs live zombies nearby and carries detection and chase risk.
- Smallest realistic setup is one stationary zombie in a controlled position (an enclosed or restrained zombie) with the player crouch-walking nearby out of its view; whether the engine keeps testing a caged zombie was not studied.

## Nimble

### XP sources

- The only Nimble XP is `XpUpdate.lua:27-31`: while `player:isAiming()`, with `isRandXp(1000, 0.05, Perks.Nimble)` passing, the player's X or Y differs from the last stored position, and the player is not in a vehicle, +1.0 Nimble; this is again 5% per real second, about 3 raw XP per real minute, and the position check exists specifically to stop standing-still grinding.
- It runs inside `OnPlayerMove`, so it needs `isJustMoved()` (input or a pathfinder path) and the aiming flag; aiming sets `setMoving(false)`, `setRunning(false)` and `setSprinting(false)` (`IsoPlayer.updateInternal2` offsets 1771-1790), so the movement is the slow aimed walk.
- `IsoPlayer.isForceAim`/`setForceAim` forces `inputState.isAiming` and `isCharging` (`UpdateInputState` offsets 379-392), which would let code hold aiming; whether the pathfinder moves a player who is in the aimed state was not tested (the `PlayerMovementState` hint is that remote players have aiming cleared on state enter), so this is an open question.
- Radio broadcast one-time XP exists (`ISRadioInteractions.lua:111`, code "NIM").
- Guide-style claims such as "walk circuits in combat stance" correspond to this aiming rule only if the character is actually aiming (weapon equipped and aim held); walking without aiming gives nothing.

### What each level changes

- Aimed walking speed: `calculateWalkSpeed` multiplies by `min(0.9 + Nimble/10, 1.5)` while aiming (`IsoGameCharacter.calculateWalkSpeed` offsets 225-300).
- `getNimbleMod` is x1.0 at level 0, 1.1, 1.14, 1.18, 1.22, 1.26, 1.3, 1.34, 1.38, 1.42, 1.5 at levels 1 to 10 and is used in `IsoPlayer.updateInternal2` and in the footstep volume (`DoFootstepSound`).
- Nimble, Fitness and Strength together lower climbing and fence-vault fail chance (`getClimbingFailChanceFloat`, `ClimbSystem.getClimbingMuscleStrain`) and affect muscle strain on climbs.

### Best repeatable training, risks

- Aim-walking with a weapon needs a cleared area and equipped weapon; there is no ammo use (aiming alone), no zombies required, no hit needed; risk is only the area.
- Because it needs the aimed state plus movement, it cannot be done standing still; whether the loop can be driven by code is unverified, and manual input would be needed otherwise.

## Sneaking (Sneak)

### XP sources

- Same single source as Lightfoot: `IsoZombie.spottedNew` and `spottedOld` give +1.0 Sneak with a 1-in-1100 per-frame roll when the zombie fails to spot a sneaking, moving player who is not seen and not "could be seen" by any zombie.
- Radio broadcasts: one-time XP (`ISRadioInteractions.lua:112`, code "SNE").
- Fitness exercises cancel sneaking (`ISFitnessAction.lua:18-37`).

### What each level changes

- `getSneakSpotMod` (multiplier on how easily zombies spot the sneaking player and on footstep volume): x0.95 at level 0, 0.9, 0.8, 0.75, 0.7, 0.65, 0.6, 0.55, 0.5, 0.45, 0.4 at levels 1 to 10 (the level-10 and fall-through branches contain an extra x1.2 that was not resolved) (`IsoGameCharacter.getSneakSpotMod`, used in `IsoZombie.spotted*` and `DoFootstepSound`).
- Sneaking slows walking (`calculateBaseSpeed`: x0.6, or x0.45 near a wall while crouching) and quiets footsteps by gait (base volume 0.25).

### Best repeatable training, risks

- Not trainable unattended, same reasons as Lightfoot; the chase risk is the whole risk.
- Do not treat sneaking in an empty room as training.

## Shared melee rules (Axe, Long Blunt, Short Blunt, Long Blade, Short Blade, Spear)

- XP trigger: `CombatManager.attackCollisionCheck` fires the Lua event `OnWeaponHitXp(owner, weapon, hitObject, damageSplit, 1)` once per damaged target, only when neither `GameClient.client` nor `GameServer.server` is set (single player), the hit's `isIgnoreDamage()` is false (shoves are ignored, `isIgnoreHitCountDamage`), and for range-falloff weapons (`isRangeFalloff`, shotguns) only for the first target of an attack.
- Handler (`server/XpSystem/XpUpdate.lua:50-107`): `exp = min(damage * 0.9, 3)` where `damage` is the per-target damage after the skill modifiers below; if `hitCount > 0` and the weapon is not ranged, it adds `exp` to every perk whose weapon category the item has (`containsWeaponCategory`): AXE gives Axe, BLUNT gives Blunt, SPEAR gives Spear, LONG_BLADE gives LongBlade, SMALL_BLADE gives SmallBlade, SMALL_BLUNT gives SmallBlunt (an item with two categories feeds both).
- The same event also gives Fitness +1 (Endurance above 0.5, any non-ranged weapon, `:70-74`) and Strength +`getLastHitCount()` (`:75-78`), and records a favourite-weapon counter in the player's modData.
- XP is only awarded per hit that reaches `Hit()` on an alive character; a miss, a swing at nothing, hitting a tree or hitting a wall gives no weapon-skill XP (trees give Strength +2 and Maintenance chances instead, see those sections).
- Valid melee targets (`CombatManager.calcValidTarget`): a living `IsoGameCharacter` (zombie, player when PVP allows, animal), not the attacker, within 3 tiles (`distance squared <= 9`), height difference under 0.5 for non-ranged weapons, not dead, not in the fake-dead state, not `isReanimatedForGrappleOnly`, hit reaction not containing "Death", `isShootable()`, line of sight not blocked or behind a closed door; there is no training dummy or inanimate target in vanilla.
- Crawling or downed zombies that are still alive are valid targets (no `isOnFloor` exclusion in `calcValidTarget`), dead bodies (`IsoDeadBody`, not an `IsoGameCharacter`) are not; whether the player can attack prone zombies from standing uses the aim-at-floor and stomp paths (`isAimAtFloor`, `isDoShove`), not studied further.
- Level effects common to all six (`CombatManager.applyWeaponLevelDamageModifier`, config `BASE_WEAPON_DAMAGE_MULTIPLIER = 0.3` and `WEAPON_LEVEL_DAMAGE_MULTIPLIER_INCREMENT = 0.1`): weapon damage is multiplied by `0.3 + 0.1 * level` of the weapon's skill (x0.3 at level 0, x1.3 at level 10, level capped at 10), so higher level also raises XP per hit through `damage * 0.9`.
- `IsoGameCharacter.calculateCombatSpeed` adds `+0.03` per weapon skill level and `+0.02` per Fitness level and subtracts `0.07` per Endurance moodle level and per Heavy Load level; a two-handed weapon held in one hand is x0.77.
- Critical chance has a per-skill-level term from the matching weapon skill (melee) or Aiming (ranged) plus the item's `CriticalChance` (for example Axe 20, `CritDmgMultiplier = 5`) (`IsoPlayer.calculateCritChance`; the per-level coefficients were not decoded).
- Endurance cost: every swing costs `(effectiveWeight * 0.18 * weapon.fatigueMod * Fitness fatigueMod * weapon.enduranceMod * 0.3 [+ weight/1.5/10 when a two-hander is held in one hand]) * 0.04 * traitModifier` (`CombatManager.processWeaponEndurance`, about 0.0065 Endurance for a 3.0 weight axe), and every hit adds `(weight * 0.28 * mods * 0.3 [+ two-hand penalty]) * 0.04` (`applyMeleeEnduranceLoss`, config `ENDURANCE_LOSS_*`), with x2 for floor shoves.
- Weapon wear: each melee hit runs `HandWeapon.damageCheck`, which rolls a one-in-N condition loss (`ConditionLowerChanceOneIn`, for example Axe 35 with `ConditionMax = 13`) with a denominator that grows with Maintenance level plus half the weapon-skill level (`InventoryItem.getMaintenanceMod`); blades roll a sharpness loss first (`sharpnessCheck`, `reduceSharpness` lowers `Sharpness`, then head condition or condition once sharpness is 0).
- Noise (`attackCollisionCheck` offsets 1387-1516): a hit makes a world sound of radius 8 tiles, close kills radius 4, plus a 1-in-3 chance (or any floor shove) of an additional radius 10 sound, otherwise a 1-in-7 chance of radius 16; a miss is quieter (not decoded).
- Risk: a live zombie is required and fights back (bites, scratches, lacerations), so weapon skills cannot be trained unattended; breakage is gradual wear, not sudden.
- Radio broadcast lines can also give one-time XP for each skill (`ISRadioInteractions.lua:114-140`); not repeatable.

## Axe

- XP: hits with weapons of category `base:axe` give Axe XP via the shared handler (`XpUpdate.lua:88-91`); chopping trees with an axe uses `ISChopTreeAction` and gives Strength and Maintenance chances, not Axe XP (the Maintenance line in `ISChopTreeAction.lua:81` is commented out).
- Level effects: damage and speed as in the shared section, plus tree chopping speed (`IsoGameCharacter.getChopTreeSpeed`, applied in `calculateCombatSpeed` for axes; the table was not decoded); the Axe also lowers wear through the Maintenance mod.
- Best repeatable training: needs a living zombie target; hitting a tree gives Strength and Maintenance but no Axe XP; consumes weapon condition (Axe: one-in-35 per hit); not safe unattended; noise radius 8 to 16 tiles per hit.

## Long Blunt (Blunt)

- XP: category `base:blunt` via the shared handler (`:92-94`), same targets, wear and noise as above.
- Level effects: shared damage, speed and critical chance terms (`IsoPlayer.calculateCritChance` reads the Blunt level for blunt weapons, per-level coefficient not decoded).
- Best repeatable training: live target only; blunt weapons wear by condition only (no sharpness); not safe unattended.

## Short Blunt (SmallBlunt)

- XP: category `base:smallblunt` via the shared handler (`:104-106`), same rules as other melee.
- Level effects, wear, noise and risk: as in the shared section; trained only by hitting living targets.

## Long Blade (LongBlade)

- XP: category `base:longblade` via the shared handler (`:98-100`), same rules as other melee; book multipliers apply (x1.5 to x8, see shared pipeline) and Pacifist reduces it to x0.75.
- Level effects: shared damage and speed; blades have a sharpness attribute that wears before condition.
- Best repeatable training: live target only; wear is sharpness first.

## Short Blade (SmallBlade)

- XP: category `base:smallblade` via the shared handler (`:101-103`); Pacifist x0.75; no skill book.
- Level effects, wear, noise and risk: as in the shared section; also the "close kill" stab (`HitReaction.KNIFE_DEATH`) uses radius 4 noise and cuts endurance loss (`ENDURANCE_LOSS_CLOSE_KILL_MODIFIER = 0.2`).

## Spear

- XP: category `base:spear` via the shared handler (`:95-97`); no skill book; spears can hit two targets (`MaxHitcount`), each producing its own XP event.
- Level effects, wear, noise and risk: as in the shared section.

## Maintenance

### XP sources

- Weapon hits: `CombatManager.processMaintenanceCheck(chr, weapon, hitObject)` runs after a melee hit on a character, a vehicle, a hit object (`objHit`: doors, windows, barricades and similar) and a tree (`processTreeHit`); it requires `isActuallyAttackingWithMeleeWeapon()`, a non-client, and a weapon.
- Per hit it first runs `damageCheck` (the wear roll), then with probability 1 in 2 (`Rand.NextBool(2)`) it calls `InventoryItem.awardMaintenanceXP(1, chr)` unless the player is aiming at the floor with a shove, and a two-handed weapon not held in both hands loses a further one third of those awards (`processMaintenanceCheck` offsets 124-182).
- `awardMaintenanceXP` gives `2 * amount` XP (so 2.0 raw), multiplied by `10 / ConditionLowerChanceOneIn` when that value is above 10 (an Axe at 35 gives about 0.57), and nothing for items with the tag `base:nomaintenancexp`, while shoving or stomping (`InventoryItem.awardMaintenanceXP`); 67 weapon scripts carry that tag (for example already-broken or improvised items).
- Expected raw XP per hit is therefore about 1.0 for weapons with `ConditionLowerChanceOneIn` of 10 or less and about 0.29 for an Axe (35), before the x0.25 default boost and any book multiplier (Maintenance has books, x3 to x16).
- Hitting trees is a no-zombie source: tree hits run `processTreeHit` which calls `processMaintenanceCheck` (the wear roll uses `ConditionLowerChanceOneIn * 2 + maintenanceMod` for axes and `* 1` for other weapons, so axes wear less on trees), and also give Strength +2 per hit, but they consume weapon condition and need standing trees.
- Crafting and repair recipes award Maintenance through script `xpAward` (50 recipe lines in `recipes/recipes_fixing.txt`, `recipes_spears.txt`, `recipes_bone.txt`, `recipes_knapping.txt`, `recipes_tailoring_armor.txt`, `recipes_assembly.txt`, `recipes_improvised_weapons.txt`), for example `FixWithDuctTape` gives 10 and `FixWithEpoxy` gives 15, but each consumes tape, epoxy, rags or other inputs and repairs need a damaged item.
- Radio broadcasts and the book multiplier are the only other modifiers (`XPSystem_SkillBook.lua:191`).

### What each level changes

- `getMaintenanceMod` is `Maintenance level + weaponSkillLevel/2` and is added into the wear roll denominator, so each Maintenance level lowers the chance that a hit costs the weapon a condition point; some Maintenance level gates also exist in crafting (`SkillRequired = Maintenance:N` in the repair recipes, for example epoxy repair needs 3).
- Level also unlocks recipes through `AutoLearnAny = Maintenance:10` style rules (`recipes/recipes.txt:368`).

### Best repeatable training, risks

- No consumption-free source exists: every XP path either wears a weapon, needs a target or tree, or consumes repair materials.
- The cheapest repeatable path is hitting trees with a durable weapon (low `ConditionLowerChanceOneIn` loss per hit, but it gives only 0.29 raw XP per hit for an axe), which needs trees, outdoors and noise radius 8 to 16 tiles per hit.
- Risks: weapon breakage, noise, and, for the recipe route, consumed materials.

## Aiming

### XP sources

- Ranged hits: `XpUpdate.lua:80-86`: for a weapon where `isRanged()`, `xp = hitCount` (the event always passes 1), and `xp = xp * 2.7` when Aiming is below level 5, so +2.7 raw per hit below level 5 and +1.0 from level 5 (this is the level-5 change); then `addXp(owner, Perks.Aiming, xp)`.
- The event only fires for a hit that was not "ignore damage" and, for range-falloff weapons (shotguns), only for the first target of a shot; it is single-player only like the melee case.
- A hit needs the hit roll to pass: `CombatManager.getHitData` rolls `Rand.Next(100) <= hitChance` (firearm config `MINIMUM_TO_HIT_CHANCE = 5`, `MAXIMUM_TO_HIT_CHANCE = 100`, `MAXIMUM_START_TO_HIT_CHANCE = 95`); on a miss the result is null (no hit) unless the sandbox option `FirearmUseDamageChance` is 3 (all misses become ignored-damage hits) or 2 and the target is a zombie, in which case the shot "hits" with damage ignored and gives no XP.
- Radio broadcast lines can add one-time XP (`ISRadioInteractions.lua:126`); books give x1.5 to x8.

### Are downed, crawling or dead zombies valid ranged targets?

- Valid (`CombatManager.calcValidTarget`, used by `calcValidTargets` for both melee and ranged): any living `IsoGameCharacter` that is `isShootable()`, not dead (`isDead()` false), not in `FakeDeadZombieState`, not `isReanimatedForGrappleOnly`, whose `getHitReaction()` does not contain "Death", with a height difference at most 3.3, and a clear line (`LosUtil.lineClear` not Blocked or ClearThroughClosedDoor), within the weapon's range and angle; there is no `isOnFloor` or prone exclusion in this function.
- So downed (knocked down) and crawling zombies are valid targets as long as they are alive and not mid death reaction; dead zombies and corpses are not (a corpse is an `IsoDeadBody`, which is not an `IsoGameCharacter`, and `isDead()` returns true for dead characters).
- One filter applies to prone zombies: `calcValidTargets` calls `shouldIgnoreProneZombies(chr, list, Core.getIgnoreProneZombieRange())` and drops prone zombies when a standing zombie that targets the player is within range with a clear path; the range comes from the client option `ignoreProneZombieRange` (1 to 5, default 2) mapped to -1 (off), 1.5, 2, 2.5, 3 tiles (`Core.getIgnoreProneZombieRange`), so with no standing zombie around, prone ones are shot normally (inferred from the call structure, not run).
- Shooting a living target in a loop still needs ammo and a living zombie that does not die, which is the practical constraint (a pinned, caged or crawling zombie is the natural "target dummy").

### What each level changes

- `getAimingMod` is x1.0 at level 0 rising to x1.1 at level 1, x1.26 at 5 and x1.5 at 10; `getAimingRangeMod` is x1.1 at 0, 1.2 at 1, 1.5 at 5, 2.0 at 10 (`IsoPlayer.getAimingMod`, `getAimingRangeMod`).
- Critical chance for ranged weapons adds `weapon.getAimingPerkCritModifier() * Aiming level` (`IsoPlayer.calculateCritChance`), the aiming-delay penalty falls with level (`POST_SHOT_AIMING_DELAY_AIMING_MODIFIER 0.05`), and `ISRackFirearm` shortens the aim delay after racking with Reloading level.
- Hit chance also depends on distance, aim delay, weather, movement (`getMovePenalty` uses Aiming and Nimble), endurance (`ENDURANCE_TO_HIT_BASE_PENALTY 2.5`), and the Marksman trait adds 10 (`calculateHitChanceData`).

### Best repeatable training, risks

- Training needs a hit on a living target, so it cannot be done without a zombie, and every shot uses ammo (`ISReloadWeaponAction.onShoot` removes `getAmmoPerShoot()` rounds from the gun; unlimited ammo exists only with the debug flag).
- Gunshot noise is the main risk: `ISReloadWeaponAction.attackHook` adds a world sound of radius `weapon:getSoundRadius() * FirearmNoiseMultiplier`, halved indoors (`ISReloadWeaponAction.lua:~440-450`), and firearm scripts use `SoundRadius` of 120, 150, 170 or 200, which wakes a large area; suppressors lower it.
- Other costs: jams (`getJamGunChance`, `checkJam`), recoil muscle strain (`FIREARM_RECOIL_MUSCLE_STRAIN_MODIFIER 0.05`), and moodle effects from stress and panic.

## Reloading

### XP sources and the exact numbers

- All Reloading XP is in four Lua actions; each calls `addXp(self.character, Perks.Reloading, xp)` and nothing else in the game grants it (apart from radio, `ISRadioInteractions.lua:127`, and books, `XPSystem_SkillBook.lua:174`).
- The level-5 change applies to all four: at Reloading below 5 the XP per event is 4 (raw), and at 5 or above it is 1 with a lower chance.
- `ISLoadBulletsInMagazine` (loading loose rounds into a magazine, `shared/TimedActions/ISLoadBulletsInMagazine.lua:112-126`): on each `InsertBullet` animation event, `chance = 2, xp = 4` below level 5 (50% per bullet, expected 2.0 raw per bullet) and `chance = 5, xp = 1` at 5 or above (20% per bullet, expected 0.2 raw).
- `ISInsertMagazine` (magazine into gun, `ISInsertMagazine.lua:80-92`): on the `loadFinished` event, `chance = 1, xp = 4` below level 5 (always 4 raw) and `chance = 3, xp = 1` at 5 or above (one in three, expected 0.33 raw); it is awarded before `loadAmmo`, regardless of how many rounds the magazine holds.
- `ISReloadWeaponAction` (loose rounds straight into a firearm: revolvers, shotguns, bolt-action or other internal-magazine guns, `ISReloadWeaponAction.lua:197-210`): on each `loadFinished` event (one round per event, except guns where `isInsertAllBulletsReload()` loads everything per event) the same `chance = 1, xp = 4` below 5 and `chance = 3, xp = 1` at 5 or above.
- No XP at all from `ISUnloadBulletsFromMagazine`, `ISUnloadBulletsFromFirearm`, `ISEjectMagazine`, `ISRackFirearm` (checked, no `addXp` in those files); XP is scaled by the usual boost x0.25 default and the book multiplier (x1.5 to x8).

### Per-action behaviour and ammo

- `ISLoadBulletsInMagazine`: one timed action with `getDuration() = -1` that loops once per bullet until the magazine reaches `getMaxAmmo()` or the inventory has no rounds of `magazine:getAmmoType():getItemKey()`; each bullet moves from inventory into the magazine (`RemoveOneOf` then `setCurrentAmmoCount(+1)`), so ammo is conserved; the `ammoCount` argument is only for the progress display, so a large magazine means one long action (stop it with `action:forceStop()` or `ISTimedActionQueue.clear` once enough XP is gained).
- `ISUnloadBulletsFromMagazine`: loops once per round until empty, creating a new bullet item of the same item key per round (`instanceItem(itemKey)`) and lowering the count by one, so the round count is preserved but item identity and condition are not; if the magazine is already empty it completes immediately with no XP.
- `ISInsertMagazine`: requires the gun in the primary hand, the magazine in the inventory and the gun not already containing a clip (`isValid`), removes the magazine item from the inventory, copies its count into the gun (`setContainsClip(true)`), and then queues `ISRackFirearm` only when no round is chambered and the count is at least `getAmmoPerShoot()`.
- `ISEjectMagazine`: requires the gun to contain a clip, creates a new magazine of `gun:getMagazineType()` with the gun's current count and adds it to the inventory, then sets the gun to 0 rounds and no clip (so the exact magazine item is replaced by a fresh one of the base magazine type).
- `ISUnloadBulletsFromFirearm`: loops per round (or all rounds at once for `isInsertAllBulletsReload()` guns such as the double-barrel) and returns new bullet items (`instanceItem`), no XP.
- `ISRackFirearm`: for chambered guns it returns a chambered round to the inventory and chambers the next if any, may jam (`checkJam`) or fail to clear a jam (`checkUnJam`), and for non-chambered guns just returns one bullet; no XP.
- Automatic reload logic (`ISReloadWeaponAction.BeginAutomaticReload`, `:318-376`) already inserts an empty magazine when the gun is empty and no bullets are available ("if hasMagazine is false, reload was started from an empty gun, so insert an empty magazine"), so inserting an empty magazine is a supported vanilla path.

### Per-round action duration by level

- Reload speed variable (`ISReloadWeaponAction.setReloadSpeed`, `:75-113`): `0.8 + 0.10 * Reloading - 0.05 * PanicMoodle` for loading actions, `0.8 + 0.04 * Reloading` for racking, x1.15 with a matching ammo strap or fast-reload gear, x0.8 for a vehicle driver; all animations use it as `m_SpeedScale` (`AnimSets/player/actions/InsertBullets.xml`).
- Base times (the multiplayer server emulation constants in each action, single player uses the animation clips with the same speed scale, clip lengths not measured): bullet into magazine 500 ms, bullet out of magazine 500 ms, shotgun shell 833 ms per `loadFinished`, revolver 950 ms, bolt-action internal 590 ms, double-barrel 2500 ms for both shells, magazine insert 1500 ms, magazine eject 1200 ms, rack 100 ms plus 1200 ms (600 ms for shotguns), firearm unload 2300 ms.
- Divide by the reload speed: Reloading 0 is x0.8 (bullet 625 ms, insert 1875 ms, eject 1500 ms), level 5 is x1.3 (385 ms, 1154 ms, 923 ms), level 10 is x1.8 (278 ms, 833 ms, 667 ms).
- A 30-round magazine therefore takes about 19 s to load at level 0 and about 8 s at level 10, and a 100-round one about 62 s and 28 s; unloading takes the same again but gives no XP.

### Best repeatable training, edge cases, risks

- Best no-ammo loop: eject then insert an empty (or any) magazine, because only the insert event gives XP and it needs no rounds; below level 5 it is 4 raw per about 3.4 s cycle at level 0 (eject 1.5 s plus insert 1.9 s), which is about 1.2 raw per second, and at level 5 or above it is 0.33 raw per about 2.1 s, about 0.16 per second.
- Best ammo-neutral loop for the same gun: load rounds into a magazine and unload them back, about 2.0 raw per bullet below level 5 (per 1.25 s of load plus unload at level 0, about 1.6 raw per second) and 0.2 raw per bullet from level 5 (about 0.26 raw per second at level 5); the rounds are conserved.
- For loose-round guns (revolver, shotgun, bolt-action), load all rounds in (4 raw each below level 5) then unload, ammo conserved; double-barrel shotguns load both shells in one event, so they give half the XP per round.
- Level-5 cliff: from Reloading 5 the XP per event drops from 4 to 1 and the chance from 100% (or 50%) to one in three (or one in five), so training past level 5 is roughly 12 to 10 times slower.
- Edge cases: a magazine that is already full gives no XP in `ISLoadBulletsInMagazine` (`isLoadFinished()` returns true and the `InsertBullet` event returns early); a gun that already contains a clip rejects `ISInsertMagazine` (`isValid` false); a jammed gun blocks loose-round loading in the automatic path (`BeginAutomaticReload` returns when `isJammed()`), but magazine insert and eject still work; a chambered round is not touched by eject or magazine unload and only comes out through `ISRackFirearm`; the magazine is locked to one ammo type (`getAmmoType()`), so mixed ammo is not possible in a magazine, and ejected or unloaded items are fresh instances of the base type.
- Gun, magazine and ammo items are not consumed in these loops; the gun must be in the primary hand for insert, eject, rack and reload (`isValid`), and the loading-bullets actions run standing still (`stopOnWalk = false`, `stopOnRun = true`, `stopOnAim = false`).
- Noise and harm: these actions call `playSound` for the insert, eject and rack sounds (no `addWorldSound` in any of the files above, so zombie attraction from the sound is not established), they use `Metabolics.LightDomestic`, and there is no injury or wear; the whole skill can be trained indoors, standing still, unattended, with the only cost being the player's time.

## Summary: what can be trained, and how safely

### Safe unattended (no zombie, no consumption beyond time, food and endurance)

- Fitness and Strength by menu exercises (`ISFitnessAction`): squats and situps for Fitness, pushups for Strength, standing still indoors, no items; the limits are endurance (a session ends itself at Endurance moodle 3), food and water, soreness starting 12 game hours later, and the character needing to be idle, not sitting and not overloaded.
- Reloading by eject then insert of an empty magazine (about 1.2 raw XP per second below level 5), or load then unload of rounds into a magazine or loose-round gun (ammo conserved), standing still indoors, with a gun in hand; XP drops 10 to 12 times at Reloading 5.
- Sprinting (and the matching Fitness roll) by jogging, which counts exactly like sprinting; it is safe but slow (about 3 raw XP per real minute, throttled by the wall clock) and needs real movement space, a recovery rule to keep Endurance above 0.5, and an in-game test that code-driven `setForceRun` movement through the pathfinder actually runs.
- Strength by walking or jogging while carrying more than half of capacity (about 6 raw XP per real minute); it needs room to move and a carry load management step.

### Needs a target, a tree, or a weapon at risk

- Axe, Blunt, SmallBlunt, LongBlade, SmallBlade and Spear: only hits on living zombies (or other living characters) give weapon XP, which cannot be done unattended; trees give only Strength and Maintenance chances.
- Aiming: needs a hit on a living target with ammo, and gunshots are the loudest thing a player can do (radius 120 to 200 tiles outdoors, halved indoors).
- Maintenance: needs weapon hits (zombies or trees, with wear) or repair and craft recipes that consume materials.
- Lightfooted and Sneaking: need live zombies in range that fail to spot a crouch-walking player (1 in 1100 per frame per zombie for each skill); not trainable in an empty base and risky.
- Nimble: needs aimed movement; no zombies or ammo, but the loop was not shown to work under code control.

### Surprising findings

- Boosts are x0.25 for almost every non-physical skill at 0 boost points (and for skills with no entry), but never for Fitness or Strength, and never x0.25 for Sprinting (`XP.AddXP`).
- Fitness and Strength thresholds are huge (level 5 to 6 is 30,000 XP, which is 7,500 squats at 4 raw XP per rep), while a rep gives only 4 to 7 raw XP.
- Movement XP (Sprinting, Fitness from running, Strength from carrying, Nimble) is limited to one 5% roll per real second per perk by `IsoPlayer.isRandXp` on the wall clock, so fast-forward does not speed it up per real second.
- Jogging trains Sprinting exactly as well as sprinting does, at about 1/9 of the base endurance constant.
- `OnPlayerMove` (and so all movement XP) is only fired in single player in this build, and pathfinder-driven movement counts as moving (`justMoved` is set from `hasPath()` and `shouldBeMoving()`).
- Reloading has a 12 times XP cliff at level 5 (4 raw at 100% below level 5, 1 raw at 33% from level 5), and the empty magazine insert awards full XP.
- Weapon skill damage is x0.3 at level 0 and x1.3 at level 10, so early hits give little XP (XP is `0.9 * damage`).
- Maintenance XP falls as weapons get more durable (`10 / ConditionLowerChanceOneIn` factor above 10), and hitting trees gives Maintenance chances but no weapon-skill XP.
- Sneak and Lightfoot XP only fires inside the zombie spotting code, so there is no zombie-free route at all.
- `ISWalkToTimedAction` is invalid above game speed 2 and manual walking resets speed to 1, so path-driven training is the only route that allows fast-forward (up to 2).

## Unknowns and what would settle them

- None of this was run in game: the smallest check is an in-game test that queues a path-walk loop with `setForceRun(true)` set every tick and watches `player:getXp():getXP(Perks.Sprinting)`, Endurance and the run animation.
- Exact Endurance drain per second while jogging and the sustainable jog time need a measurement loop (`player:getStats():get(CharacterStat.ENDURANCE)` sampled each tick).
- Single-player animation clip lengths for the reload actions (the times above are the server emulation constants) need `AnimSets` clip lengths or a timed in-game run.
- Whether the pathfinder moves a player who is forced into the aimed state (Nimble) is unresolved.
- The `ignoreProneZombieRange` behaviour for prone targets and the stomp and aim-at-floor attack path were not traced end to end.
- Per-level critical chance coefficients, hit chance internals, Axe tree chop speed and the level-10 branch of `getSneakSpotMod` (an extra x1.2) were not fully decoded.
- Footstep noise radius for running and sprinting (exact formula and emission rate) is partly decoded; the walk, run and sprint base volumes are 0.5, 0.75 and 1.0 and the radius is `ceil(volume * mods * 10)`.
- Multiplayer behaviour (the second `OnPlayerMove` trigger in `updateRemotePlayer`, server-side hit XP) was not studied.
