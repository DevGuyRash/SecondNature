# Crafting-skill training rules (Project Zomboid Build 42.22, from the installed game files)

Scope: Carpentry (Perks.Woodwork), Carving, Cooking, Electrical (Perks.Electricity), Glassmaking, Knapping (Perks.FlintKnapping), Masonry, Smithing (Perks.Blacksmith), Mechanics, Pottery, Tailoring, Metalworking (Perks.MetalWelding).
Sources: Lua under `media/lua` (paths below are relative to it), scripts under `media/scripts/generated` (`recipes/*.txt`, `entities/**`, `vehicles/*.txt`, `characters/*.txt`, `items/literature.txt`), and Java read with `javap -p -c` from `projectzomboid.jar` (classes extracted to a temp dir and deleted afterwards).
Every `file:line` for scripts is relative to `media/scripts/generated/`.
Statements marked "bytecode" come from disassembly only, so exact branch conditions were reconstructed by hand; statements marked "not verified" were not traced to the end.

## Cross-cutting rules (apply to every skill below)

- All 12 skills are in the "Crafting" perk category and share one XP curve: per-level XP is `{50,100,200,500,1000,2000,3000,4000,5000,6000}` x1.5 (`zombie.characters.skills.PerkFactory.AddPerk`, 1.5f multiply in bytecode), i.e. 75, 150, 300, 750, 1500, 3000, 4500, 6000, 7500, 9000 per level.
- Cumulative XP to reach a level: L1 75, L2 225, L3 525, L4 1275, L5 2775, L6 5775, L7 10275, L8 16275, L9 23775, L10 32775 (sum of the per-level values; derived, not printed by the game).
- Build 42 `craftRecipe` XP is a flat integer from the script field `xpAward = Skill:N[;Skill2:M]`; it is granted once when a craft finishes, after inputs are consumed and outputs created (`zombie.entity.components.crafting.recipe.CraftRecipeData` perform path calls `CraftRecipe.addXP`, which calls `IsoGameCharacter$XP.AddXP(perk, amount, true, true, false, showPopup)`; on a server it calls `GameServer.addXp` instead).
- There is no failure roll, no diminishing return, no per-day limit and no level scaling on `xpAward` itself; the only randomness is in `OnCreate` hooks (e.g. rag counts) and in non-craftRecipe Lua actions listed per skill.
- `XP.AddXP` returns without effect while the character is asleep, and returns early once the skill's XP is at or above the level-10 total (two comparisons in the bytecode of `IsoGameCharacter$XP.AddXP(Perk,F,Z,Z,Z,Z)` at offsets 193-221; the second operand was not reconstructed).
- Multipliers applied inside `XP.AddXP` (bytecode, constants from `ldc`): profession/trait boost map (level 0 = x0.25 for non-excluded skills, 1 = x1.0, 2 = x1.33, 3+ = x1.66), Fast Learner x1.3, Slow Learner x0.7, Crafty trait x1.3 for any skill whose parent perk is Crafting, then the skill-book XPMultiplier (only while the skill level is inside the book's band), then sandbox `xpMultiplierGlobal` (if its toggle is on) and the per-perk sandbox `XPMultiplier<Perk>` option.
- Skill books exist for all 12 skills (`server/XpSystem/XPSystem_SkillBook.lua`, `SkillBook["Carpentry"]`, `["Carving"]`, `["Cooking"]`, `["Electricity"]`, `["FlintKnapping"]`, `["Glassmaking"]`, `["Masonry"]`, `["Blacksmith"]`, `["Mechanics"]`, `["Pottery"]`, `["Tailoring"]`, `["MetalWelding"]`), with max multipliers 3/5/8/12/16 for volumes 1-5 (Mechanics block lines 115-121; `shared/TimedActions/ISReadABook.lua:101-116` sets the multiplier in 10% steps of pages read).
- Crafting duration: `CraftRecipe.getTime(chr)` returns `time - (relevantSkillLevel - highestRequiredSkill) * (time/20)` once the character is above the recipe's highest required skill, i.e. about 5% faster per level above the requirement (bytecode of `zombie.scripting.entity.components.crafting.CraftRecipe.getTime(IsoGameCharacter)`); whether each UI path uses this value was not traced.
- Building a recipe entity (furniture, walls, fences) goes through `ISBuildIsoEntity` (`server/BuildingObjects/ISBuildIsoEntity.lua:550-575, 652-667`), which calls `buildPanelLogic:performCurrentRecipe()` (so the same flat `xpAward` fires) and then sets the built object's max health to `health + bonusHealth + skillLevel * skillBaseHealth` (sandbox `ConstructionBonusPoints` scales `bonusHealth` 0.5/0.7/1.0/1.3/1.5).
- `ISBuildIsoEntity` has no failure chance; the only way a build "fails" is missing materials, and nothing is lost when it cannot start.
- Furniture dismantle/scrap XP is off by default: `ISMoveableSpriteProps:scrapGiveXp` (`shared/Moveables/ISMoveableSpriteProps.lua:3812-3832`) grants `5 x sizeMultiplier` (Small 1, Medium 2, Large 3) only when the scrap perk level is below `SandboxVars.LevelForDismantleXPCutoff`, or always for Electricity.
- `LevelForDismantleXPCutoff` is an integer sandbox option with range 0-10 and default 0 (bytecode `SandboxOptions`, `newIntegerOption("LevelForDismantleXPCutoff", 0, 10, 0)`), and every preset (`shared/Sandbox/Apocalypse.lua:154` and the others) sets 0, so by default scrapping gives no XP except for Electricity.
- The scrap perk comes from the material, not from the object: most hammer materials map to Woodwork, BlowTorch materials to MetalWelding, "Brick" to Masonry, "Stone" to Strength, "Electric" to Electricity (`shared/Moveables/ISMoveableDefinitions.lua:348-540`).
- Scrap item return chance is `10 + perkLevel*10 + baseChance` percent per roll (`ISMoveableSpriteProps:getChanceByDef`, lines 4375 and 3840-3845); items built by the player (IsoThumpable with build materials) instead return each build material with `chancePerRoll = 80` up to the build amount (`ISMoveableSpriteProps.lua:3706-3720`).
- Recipe knowledge is separate from skill: `NeedToBeLearn` (417 script lines) needs the recipe learned from a magazine, and `AutoLearnAll/AutoLearnAny` (160/126 lines) learns it automatically at a skill level; `xpUpdate.levelPerk` calls `getScriptManager():checkAutoLearn(owner)` on every level-up (`server/XpSystem/XpUpdate.lua:200-204`).
- Level-up side effects in `XpUpdate.lua`: Mechanics 8/9/10 (7/8/9 with the Inventive trait) auto-learn "Basic/Intermediate/Advanced Mechanics" (lines 250-258), and Electricity level 3 (2 with Inventive) auto-learns "Generator" (line 262-264).

## Mechanics

### XP sources

- Vehicle part install and uninstall are the main source, and the XP is not in the Lua timed actions; it is granted in Java `IsoPlayer.addMechanicsItem(String key, VehiclePart part, Long timeMs)` (bytecode), which `ISUninstallVehiclePart:complete` (`shared/Vehicles/TimedActions/ISUninstallVehiclePart.lua:83`) and `ISInstallVehiclePart:complete` (`ISInstallVehiclePart.lua:101`) call after a successful operation.
- The 24-hour limit is real and per key: the key is `Long.parseLong(item:getID() .. vehicle:getMechanicalID() .. "0")` for uninstall or `... "1"` for install, so it is per inventory-item ID, per vehicle and per operation.
- If the key is already in the player's `mechanicsItem` map the call awards no XP; otherwise XP is awarded and the key is stored with the current game time, and `IsoPlayer.updateMechanicsItems` (called every player update) deletes entries older than 86,400,000 ms, i.e. 24 in-game hours (bytecode; `addMechanicsItem` first branch `ifnonnull 255`, and the `ldc2_w 86400000l` in `updateMechanicsItems`).
- The map is saved with the player (`IsoPlayer` save/load code writes the key/time pairs), so the limit survives save and reload.
- Reinstalling the same removed item reuses its item ID, so uninstall+install of one part gives at most 2 XP awards per 24 in-game hours, but a different spare item (different ID) installed on the same vehicle is a new key, as is the same part on another vehicle.
- The amount is `Rand.Next(min,max)` (max exclusive; equal bounds return that value) chosen by the first `Mechanics:N` found in the part's `uninstall` table `skills` string, even when the action is an install (bytecode of `addMechanicsItem`; the code reads `part:getTable("uninstall")` only):
  - N >= 6: `Next(6,14)`, so 6-13 XP.
  - N 4-5: `Next(6,10)`, so 6-9 XP.
  - N 2-3: `Next(4,8)`, so 4-7 XP.
  - N 0-1: 1 in 3 chance of 4 XP, otherwise 2 XP.
  - No `Mechanics` entry in the uninstall skills (battery, headlights, radio, hood ornament): 1 XP.
- Failed install or uninstall attempts also grant a flat 1 XP each with no 24-hour limit (`ISUninstallVehiclePart.lua:89`, `ISInstallVehiclePart.lua:108` and `:113`), but they damage things (see risks).
- Engine repair with Engine Parts (`shared/Vehicles/TimedActions/ISRepairEngine.lua:44-82`): XP equals the number of Engine Parts used, only if the key `mechanicalID .. "2"` is absent (once per vehicle per 24 h); it also calls `addMechanicsItem(item:getID() .. mechID .. "1", ...)`, and awards 1 XP when no part could be used.
- Take engine parts (`ISTakeEngineParts.lua:41-64`): sets the engine condition to 0, gives `floor(cond / condForPart)` Engine Parts, gives `floor(cond/condForPart)/2` XP once per vehicle per 24 h (key `mechID .. "3"`), and 1 XP when it yields no part.
- Lightbar repair (`ISRepairLightbar.lua:46-60`): 5 XP once per vehicle per 24 h (key `mechID .. "2"`), consumes the lightbar item.
- Hotwiring (`ISHotwireVehicle.lua:33`) uses Electricity level for the chance and gives no Mechanics XP in Lua (Java `tryHotwire` not traced).
- Vehicle part repair via `FixingManager` (`shared/TimedActions/ISFixVehiclePartAction.lua`) exists, but `scripts/generated/fixing.txt` defines only 19 gun fixes (Aiming), so no Mechanics repair recipes were found.
- No `xpAward = Mechanics:` line exists in any craftRecipe script (the xpAward skill histogram has no Mechanics entry).

### What each level changes

- Install and uninstall duration shrinks linearly with level: `workTime - level * workTime/15` (`ISUninstallVehiclePart:getDuration` line 106; install passes `time - level*(time/15)` from `client/Vehicles/ISUI/ISVehiclePartMenu.lua:194,197`), so level 10 takes one third of the base time (tire 400, brake 300, door 300, windshield 300, muffler/gas tank 500, battery/headlight/radio 100 ticks base).
- Opening the mechanics UI takes `200 - level*(200/15)` (`client/Vehicles/TimedActions/ISOpenMechanicsUIAction.lua:55`).
- Success chance is computed per `Mechanics:N` entry in the part's `install` table: if `level < N` then `success -= 20 + (N-level)*15` and `failure += 20 + (N-level)*15`, clamped to 0-100 (`server/Vehicles/Vehicles.lua:1463-1485`).
- Resulting success percentages: needing 1 (tire, basic seat): level 0 = 65%; needing 3 (brake, suspension, trunk lid, hood, windows): level 0 = 35%, 1 = 50%, 2 = 65%; needing 4 (doors): 0 = 20%, 1 = 35%, 2 = 50%, 3 = 65%; needing 5 (windshield, muffler, gas tank): 0 = 5%, 1 = 20%, 2 = 35%, 3 = 50%, 4 = 65%; needing 7 (brakes, suspension, gas tank on most cars): 0 and 1 = 0%, 2 = 5%, 3 = 20%, 4 = 35%, 5 = 50%, 6 = 65%, 7 = 100%.
- Part requirements by template (`vehicles/template_*.txt`; install and uninstall tables are identical in skill and time): Tire `Mechanics:1`, 400, Jack + lug wrench tag, no recipe (`template_tire.txt:73-76,96-99`); Brake `Mechanics:3`, 300, Jack + wrench, recipe "Basic Mechanics" (`template_brake.txt:80-82`); Suspension `Mechanics:3`, 300, Jack + wrench, Basic Mechanics (`template_suspension.txt:80-82`); Door `Mechanics:4`, 300, wrench, Basic Mechanics (`template_door.txt:181-184`); Hood (EngineDoor) and TrunkDoor `Mechanics:3`, 300, wrench (`template_engine_door.txt:49-51`, `template_trunk_door.txt:61-63`); Windows `Mechanics:3`, 300, screwdriver (`template_window_nodoor.txt:71,89`), Windshield `Mechanics:5`, 300, screwdriver (`template_windshield.txt:29-31`); Muffler `Mechanics:5`, 500, wrench (`template_muffler.txt:24-26`); Gas tank `Mechanics:5`, 500, screwdriver + wrench (`template_gastank.txt:44-46`); Seat `Mechanics:1`, 300, screwdriver, Basic Mechanics (`template_seat.txt:83-86`); Battery, Headlight*, Radio, HoodOrnament have no skills and no recipe, time 100, screwdriver for the first three (`template_battery.txt:25-42`, `template_headlight.txt:44-59`, `template_radio.txt:24-40`).
- Many vehicles override tables: 380 `recipes = Intermediate Mechanics` and 142 `recipes = Advanced Mechanics` lines appear in `vehicles/vehicle_*.txt`, and e.g. `vehicle_car_modern_template.txt:158-272` raises gas tank, brakes and suspension to `Mechanics:7` plus "Advanced Mechanics".
- Recipe knowledge needed for those parts comes from magazines (`items/literature.txt:5774-5814`, MechanicMag1 teaches "Basic Mechanics", MechanicMag2 "Intermediate Mechanics", MechanicMag3 "Advanced Mechanics"), from the Mechanics profession/trait (`characters/character_professions.txt:143-144`, `character_traits.txt:665`), or automatically at level 8/9/10 (see cross-cutting).
- The installer's level is stored on the part (`VehiclePart.setInventoryItem(item, mechanicLevel)` then `setMechanicSkillInstaller`) and feeds brake force and wheel friction in `BaseVehicle` (bytecode around `getMechanicSkillInstaller`), so higher-level installs make better brakes and tires.
- Engine repair/take-parts and lightbar repair need `Mechanics >= vehicle script engineRepairLevel` (4-6 across vehicle scripts: 21 vehicles at 5, 15 at 4, 7 at 6) and a wrench or screwdriver (`client/Vehicles/ISUI/ISVehicleMechanics.lua:324-346`); engine repair adds `1 + (level - engineRepairLevel)/2` condition per Engine Part, capped at 5 (`ISRepairEngine.lua:48-49`).

### Best repeatable training actions

- At level 0-2, the safe way to start is parts that have no skill roll: battery, headlights, radio and hood ornament give 1 XP per (item, vehicle, operation) per day, 100-tick actions, screwdriver only, 100% success.
- Tires are the best early target: `Mechanics:1` means 65% success at level 0 and 100% from level 1, the tire needs no recipe, and each successful uninstall or install gives 2 XP (4 with a 1 in 3 chance).
- A level-1 character on a car with 4 tires has up to 8 awards per 24 h from the tires alone (4 uninstalls + 4 reinstalls), around 21 XP per day, and more with spare tires or additional vehicles.
- Seats (`Mechanics:1`, screwdriver, Basic Mechanics) are the next safe tier; brakes/suspension/hood/trunk/windows (needing 3) become 100% safe at level 3 and give 4-7 XP; doors (needing 4) give 6-9 XP; windshield/muffler/gas tank (needing 5) give 6-9 XP; level-7 parts give 6-13 XP.
- Because the key is per item ID, carrying several spare parts of the same type and cycling them through the same slot yields one fresh award per spare per operation per day.
- Engine-parts repair gives XP equal to the parts used once per vehicle per day, but it consumes Engine Parts, and "Take engine parts" zeroes the engine, so it is not a repeatable loop.
- Each loop needs a vehicle with at least one door/window open, unlocked or removed, or the key, for any part flagged `mechanicRequireKey = true` (battery, headlights, gas tank, seats, doors, hood, windows, windshields, engine; tires, brakes, suspension and the opened-trunk lid are not flagged), see `VehicleUtils.RequiredKeyNotFound` (`server/Vehicles/Vehicles.lua:1380-1388`, called from `Vehicles.InstallTest.Default` line 894 and `UninstallTest.Default`).

### Risks and what breaks

- Failure on uninstall (`ISUninstallVehiclePart.lua:84-90`): the part's condition drops by `ZombRand(5,10)` (5-9 points) and the part stays installed; `ZombRand(failure) < 100` is always true when failure > 0, so every failed uninstall damages the part, and plays `PZ_MetalSnap`.
- Failure on install (`ISInstallVehiclePart.lua:102-114`): with probability `failure`% the item loses 5-9 condition, otherwise nothing is lost; the item always returns to the player's inventory, so a failed install never destroys the part.
- Condition cannot go below 0 by these actions as far as the Lua shows; no code path destroys the part outright, but a 0-condition part is functionally useless (engine condition 0 also means the car will not run).
- Low-level exposure: at Mechanics 0, a brake or suspension attempt fails 65% of the time, a door 80%, a windshield/muffler/gas tank 95%, a level-7 part 100%.
- "Take engine parts" sets `part:setCondition(0)` unconditionally (`ISTakeEngineParts.lua:52`), so it permanently wrecks the engine unless repaired with Engine Parts.
- Alarm: opening any door, trunk or hood of an alarmed, never-entered vehicle without its key triggers `vehicle:triggerAlarm()` every time (`shared/Vehicles/TimedActions/ISOpenVehicleDoor.lua:82-95`, the RNG check was commented out), and `ISVehicleMenu.onMechanic` opens the hood first (`client/Vehicles/ISUI/ISVehicleMenu.lua:962-1006`), so starting Mechanics work on an alarmed car sounds the alarm.
- Opening the hood needs the key if the hood is locked and no door/window is open or unlocked (`ISUnlockVehicleDoor` is queued in `onMechanic`).
- Injuries: none found in the Lua actions; they use `Metabolics.MediumWork` only (calorie and endurance cost).
- Noise: the Lua actions add no world sound beyond `playServerSound("PZ_MetalSnap")` on failure and the alarm; vehicle tampering noise in Java was not traced.
- Indoors: vehicle parts need the player to stand at the vehicle's mechanic area (`ISPathFindAction:pathToVehicleArea`), so the loop is done next to the car, normally outdoors; a car parked in a garage works but is not a general indoor loop.

### Reusable loop

- Loop A (level 0+): uninstall then reinstall battery/headlights/radio, no risk, only 1 XP per item per operation per day, then move to the next vehicle.
- Loop B (level 0-2): uninstall then reinstall each tire (Jack + lug wrench), 2-4 XP per success, 35% fail chance only at level 0 with 5-9 condition loss on the tire when failing.
- Loop C (level >= part requirement): uninstall/reinstall the whole set of parts whose `Mechanics:N <= level`, then repeat 24 in-game hours later or on another vehicle.

## Carpentry (Perks.Woodwork)

### XP sources

- 142 `xpAward = Woodwork:N` lines, all flat, no per-object or per-day limit; 22 of them need a learned recipe (`NeedToBeLearn`, mostly auto-learned by `AutoLearnAll Woodwork:N`).
- Building entities (`entities/furniture`, `entities/walls`, `entities/outdoors`, `entities/farming`, `entities/blacksmith` etc.) gives XP at completion; furniture is roughly 10 XP per required level at time 50 (e.g. `Wood_Shelves_Lvl1` 20 XP/req 2 `entity_carpentry_shelves_lvl1.txt:43`, `Wood_Chair_Lvl3` 60/req 6 `entity_carpentry_chair_lvl3.txt:42`, `Wood_Crate_Lvl2` 70/req 7 `entity_carpentry_crate_lvl2.txt:22`), walls, doors, frames and fences are 20-70 XP at time 200 (`entity_wood_walllvl1.txt:35` 20/req 2, `entity_wood_walllvl3.txt:35` 60/req 6, `entity_woodendoorlvl3.txt:44` 70/req 7, `entity_wood_fencelvl3.txt:32` 70/req 7), floors are 10-15 XP at time 200 (`entity_wood_floorlvl1.txt:24`).
- No-tool "rugged" builds have low XP: `Rugged_Stool` and `Rugged_Table` 10 XP/req 1, stick bookcase 5, `StickFence` 1, `LogFence` 5, `WoodPicket`/`WoodStake` 6, `ChoppingBlock` 10/req 1 (1 Log, saw kept; `entity_chopping_block.txt:25`).
- Saw recipes in `recipes/recipes_carpentry.txt`: `SawLogs` (line 3, 1 Log to 3 Planks, saw kept), `SawLongStick`, `SawWoodenRod`, `SawDownBaseballBat`, `SawLargeBranch` each give a flat 5 XP at time 160-230 with no skill requirement; `ChopLog`, log-stack and firewood recipes have no xpAward.
- Making recipes (`recipes_carpentry.txt:275-545`): molds, bucket, toolbox, oil press, bellows give 10-20 XP (req 1-2), framepack frames 40/60 (req 4/6), `MakeStagHeadTrophy` gives Woodwork 40 + Tailoring 40 (line 492).
- Improvised-weapon recipes (`recipes_improvised_weapons.txt`, 600 ticks, `AnySurfaceCraft`) give 10-60 XP each (`NailSpikeWeapon` line 277 10 XP at t300, `MakeSawbladeCudgel` 60 XP at t600) and consume the base weapon plus parts.
- Repair: `FixWithWoodGlue` (`recipes_fixing.txt:84`) gives Woodwork 5 + Maintenance 5 (req Woodwork 2).
- Barricading is a non-craftRecipe XP source: `ISBarricadeAction:complete` (`shared/TimedActions/ISBarricadeAction.lua:149-161`) consumes 1 Plank and 2 Nails and gives `addXpNoMultiplier(Woodwork, 3)`; `ISUnbarricadeAction:complete` (`ISUnbarricadeAction.lua:139-145`) returns the plank and gives `addXpNoMultiplier(Woodwork, 2)` plus `addXp(Strength, 2)`.
- `addXpNoMultiplier` bypasses the skill-book, trait and sandbox multipliers entirely, so barricade XP is a fixed 3 and 2 regardless of boosts.
- Scrapping/dismantling furniture gives 5/10/15 XP (small/medium/large) only if `LevelForDismantleXPCutoff` is above the player's level; the default 0 disables it (see cross-cutting), so it is not a default training source.
- The older helper `buildUtil.addWoodXp` (`server/BuildingObjects/ISBuildUtil.lua:101-107`, flat 3) and the `xp:Skill` modData handler (line 232) belong to the pre-B42 build path and were not seen being called by the recipe-entity builds.

### What each level changes

- Recipe gating (counts of Woodwork-awarding recipes by required Woodwork level, from the 142 lines): level 0: 28, 1: 21, 2: 19, 3: 24, 4: 13, 5: 19, 6: 13, 7: 5; no Woodwork recipe requires level 8-10.
- Level 1 unlocks table/chair/sign/floor tier 1, toolbox, molds; 2 unlocks shelves, wall frame, door frame, window frame, wooden wall lvl 1 (`entity_wood_walllvl1.txt`, req 2), bucket; 3 unlocks lvl 2 furniture, crates, rain collectors, fences, doors lvl 1; 4 unlocks beds, coffins, door/window frames lvl 2, double doors, drawer tables; 5 unlocks lvl 3 tables/bookcases, round rain collectors, barbed-wire fence, doors lvl 2; 6 unlocks stairs, composter, lvl 3 chairs/walls/frames; 7 unlocks crates lvl 2, fences and doors lvl 3.
- Built object toughness scales with level: `maxHealth = baseHealth + bonusHealth + woodworkLevel * skillBaseHealth` (`ISBuildIsoEntity.lua:666-675`).
- Barricade duration is `100 - 5*level` ticks (minus 20 with the Handy trait), metal barricades use MetalWelding `170 - 5*level` (`ISBarricadeAction.lua:175-186`).
- Scrap return chance for items is `10% + 10% per Woodwork level` and for player-built objects each build material is rolled at `80% x (10 + 10*level)%` (so 8% at level 0, 48% at level 5, flat 80% once the percentage exceeds 100 at level 10), `ISMoveableSpriteProps.lua:3350-3360` and `4375`.
- Crafting time falls about 5% per level above the recipe's requirement (cross-cutting).

### Best repeatable training actions

- Level 0-1 (no consumption of scarce items): barricade then unbarricade a window or door that already exists, +5 XP per cycle, costs 2 Nails per cycle, keeps the plank; needs a Plank in the secondary hand (plank barricade) and, for removal, an item with the `REMOVE_BARRICADE` tag equipped (`ISUnbarricadeAction:isValid`, `ISUnbarricadeAction.lua:5-20`); the barricading hammer requirement was not traced (`ISBarricadeAction.lua:5-30` checks only the plank/metal case).
- Level 0-3: `SawLogs` and the other saw recipes give 5 XP per cycle while turning 1 Log into 3 Planks (net material gain) and keep the saw (MayDegradeLight), so planks feed the build loop.
- Level 2-7: build the cheapest high-XP furniture: `Wood_Shelves_Lvl1` (1 Plank + 2 Nails, 20 XP, req 2), `Wood_Shelves_Lvl2` (1 Plank + 2 Nails, 50 XP, req 5, `entity_carpentry_shelves_lvl2.txt:43`), `Wood_TableSmall_Lvl3` (2 Planks + 2 Nails, 50 XP, req 5), `Wood_Chair_Lvl3` (2 Planks + 2 Nails, 60 XP, req 6), all at time 50 with only a hammer kept.
- Building is not material-neutral: dismantling a built object returns each build material at only `0.8 x (10+10*level)` percent, so build-then-dismantle loses about half or more of the materials at mid levels and has no dismantle XP by default.
- Barricading stays useful at any level because its XP is unaffected by multipliers, but 5 XP per cycle is small compared with a level-5 shelf (50 XP for 1 plank + 2 nails).

### Risks

- Noise: barricading adds a world sound of radius `20 * hammerSoundMod` (`ISBarricadeAction.lua:72-73`, metal: `20 * weldingSoundMod`), unbarricading planks adds radius 10 (`ISUnbarricadeAction.lua:60`) and metal 10; building timed actions (`timedactions.txt` `BuildWallHammer` etc.) define sound events but no radius in the scripts, so their zombie-attraction radius was not determined.
- Building timed actions set `HeavyWork` metabolics and `muscleStrain` on the right hand/arm (`timedactions.txt` lines for `BuildWallHammer`, `SawLogs`), so long loops cause arm strain and fatigue.
- No fire, cut or burn risk in the Carpentry actions; a failed craft never destroys materials because there is no failure roll.
- Materials are consumed on completion, and cancelling mid-action loses nothing (not verified for every path).

### Reusable loops and indoors

- Barricade/unbarricade on the same window or door can repeat indefinitely and works indoors (it is done on a window or door of the building); needs nails and planks only.
- Building loops need free squares and consume materials, so they are repeatable only with a log/plank supply; sawing logs can be done anywhere (`CanBeDoneFromFloor`, in-hand craft).

## Carving (Perks.Carving)

### XP sources

- 66 recipes carry `xpAward = Carving:N` (many as the secondary award of armor and jewellery recipes), all flat, all craftRecipe; 33 need a learned recipe (`NeedToBeLearn`, `AutoLearnAny Carving:N`).
- No-requirement recipes at 1-5 XP (`recipes_carving.txt:3-59`, `recipes_spears.txt:3-22`): `MakeStake`, `CarveTrowel`, `MakeCrudeWoodenTongs` (needs twine/rag), `CarveLongStick`, `CarveSpear`, `FireHardenSpear`, `MakeFishingRod`, `DrillPlank` (1 XP).
- Carving 1 recipes at 10 XP (`recipes_carving.txt:79-233`): `CarveKnappingTools` (Antlers_Wall to 2 KnappingTool), `CarveClaySculptingTool`, `CarveWoodenSpoon` (SmallHandle to spoon, t100), `CarveStick`, `CarveSmallHandle`, `Carve2SmallHandles`, `Carve4SmallHandles`, `Carve8SmallHandles` (LongStick/Sapling to 8 SmallHandle, t400), `CarveSmallHandlesFromPlank` (1 Plank to 12 SmallHandle, t500, line 233).
- Carving 2-3 at 20-30 XP: `CarveMediumHandlesFromPlank` (1 Plank to 6 Handle, 20 XP, line 317), `CarveMediumHandle`, `CarvePlank` (Large Branch to Plank, 20 XP), `CarveWoodenFork` (SmallHandle or Wooden Spoon to fork, 20 XP, line 337), `CarveDice` (20), `CarveCuttingBoards` (1 Plank to 2 boards, 30), `CarveLongHandle`, `CarveKnittingNeedles`, `CarvePipe` (30), bone recipes (`recipes_bone.txt`: sharpen bone 10-20, spoon 20, fork 30, needle 40, hook 50, bead 10-40).
- Higher tiers: `CarveGoblets` 50 (req 5), `CarveWhistle` 60 (req 6), `CarveShortBat` 70 (req 7), `CarveBat` 90 (req 9, 1 Large Branch, line 532); armor recipes give Carving 20-60 plus Tailoring 11-80 (`recipes_tailoring_armor.txt`).
- Carving also appears as a bonus on jewellery from teeth and tusks (20-30 XP) and has no non-craftRecipe XP source.

### What each level changes

- Required Carving levels across the 66 recipes: 0: 8, 1: 14, 2: 17, 3: 12, 4: 4, 5: 5, 6: 3, 7: 2, 9: 1 (counted from `SkillRequired`).
- Carving does not change failure rates (there is no failure roll); level only gates recipes and shortens craft time ~5% per level above the requirement.
- Knife condition matters more than skill: every carve recipe requires a knife tag with flags `IsNotDull;MayDegradeLight` (e.g. `CarveWoodenSpoon` `recipes_carving.txt:118-135`), so a dull knife blocks the loop until sharpened.

### Best repeatable training actions

- The chain starting from one Plank is the best low-consumption loop: Plank to 12 SmallHandle (10 XP), each SmallHandle to Wooden Spoon (10 XP, t100), each spoon to Wooden Fork (20 XP, learned at Carving 4 by `AutoLearnAny Carving:4`), about 370 XP per plank at about 4,100 ticks, using only a sharp knife (kept, light wear) and `AnySurfaceCraft`.
- `Carve8SmallHandles` (1 LongStick or Sapling to 8 SmallHandle, 10 XP, t400) feeds the same chain from sticks.
- For levels 0-1: `MakeStake`, `CarveTrowel`, `CarveSpear` (5 XP, 100 ticks, one stick/branch each) have no requirement.
- Bone recipes (`recipes_bone.txt`) need a whetstone or file plus a saw or knife and consume bones/fragments; they are not material-free.
- Cheap late-game targets: `CarveDice` (SmallHandle or SmallAnimalBone, 20 XP, t100), `CarvePipe` (SmallHandle, 30 XP, t400).

### Risks

- No burns, cuts, fire or noise events were found in the carve recipes (`timedAction = SharpenStakeWood`); the only wear is on the knife (`MayDegradeLight`).
- Nothing is lost on failure because there is no failure roll; finished items (forks, spoons, pipes, dice) are dead ends and pile up as junk.

### Loops and indoors

- All chain recipes are `AnySurfaceCraft` and can be done indoors on any surface; one Plank gives many repeats without moving.

## Cooking

### XP sources

- 42 craftRecipe lines carry `xpAward = Cooking:N`, none has a `SkillRequired`, and 19 need a learned recipe (magazines/books); amounts: 3 XP for most (slicing, bowls, cookie doughs, omelette prep, sushi/maki/onigiri, `ScoopIceCream`, `PrepareMuffins`), 10 XP for doughs and compound dishes (`MakeBreadDough` `recipes_baking.txt:177`, `MakePieDough`, `MakeCakeBatter`, `MakePizza` `recipes_cooking.txt:509`, `MakeGuacamole`, `MakeJar` `recipes_jarring.txt:33`), 20 XP for `CutChicken` (`recipes_cooking.txt:1129`) and `CutTurkey` (line 1150).
- Evolved recipes (sandwich, salad, soup, stir fry, pizza toppings, etc.) give 3 Cooking XP for each ingredient added: `EvolvedRecipe.addItem` ends with `XP.AddXP(Cooking, 3.0f)` (bytecode, `zombie.scripting.objects.EvolvedRecipe`, offsets 1886-1924), the action takes `100 - 2.5*cookingLevel` ticks (`shared/TimedActions/ISAddItemInRecipe.lua:228`), and each ingredient is consumed (drainable portion).
- Cooking food gives 10 XP when a Food item finishes cooking: `Food.update` (bytecode, `zombie.inventory.types.Food`, offsets 756-882) adds 10 Cooking XP to the item's `chef` the moment it becomes cooked, unless the item is rotten or has the `base:nocookingxp` tag (20 wild-creature/insect items, e.g. `items/food.txt:8133`).
- The `chef` is set to whoever last transferred the food between containers (`client/TimedActions/ISInventoryTransferAction.lua:670-672`, comment "Hack for giving cooking XP") and when adding it to an evolved recipe (`client/ISUI/ISInventoryPaneContextMenu.lua:2379-2386`), so putting raw food into an oven or pot yourself makes you the chef.
- The old `xpUpdate.onMakeItem` (3 Cooking XP on any Food craft result, `server/XpSystem/XpUpdate.lua:110-114`) is not registered (`Events.OnMakeItem.Add` is commented out at line 381).

### What each level changes

- Cooking level has no recipe gate in the 42 awarded recipes (all `SkillRequired` empty); level shortens evolved-recipe adds (`100 - 2.5*L` ticks) and appears in `Food.DoTooltip` and `Food.update` comparisons (cooked-food quality/hunger and burn handling by level; the exact formulas were not traced).
- Recipe knowledge gates 19 recipes and arrives through cookbooks/magazines or `AutoLearn` skill levels.

### Best repeatable training actions

- Cheapest repeatable XP: add ingredients to a sandwich/salad evolved recipe (3 XP each, 100 ticks at level 0), eat or discard the result, repeat; consumes ingredients.
- The 10 XP cooking-complete award can be farmed with the cheapest raw food that can be cooked, moved by you into a heat source (oven, stove, campfire, microwave) each time; consumes the food.
- `CutChicken`/`CutTurkey` at 20 XP each consume a whole bird (not cheap); `MakeBowlOfCereal` and `MakeFriedShrimp` give 3 XP in 10-20 ticks.

### Risks

- Cooked food left too long burns (`minutesToBurn`), which spoils the item and removes the cooking XP condition; stoves and campfires can start fires when unattended, and the `base:nocookingxp` tag excludes insects and similar foods.
- Knife actions use sharp knife tags and can dull the knife (`MayDegradeLight`).

### Loops and indoors

- Evolved-recipe adds and baking recipes are indoors-friendly (kitchen), no fixed object limit; XP per item is unlimited but ingredients are consumed.

## Electrical (Perks.Electricity)

### XP sources

- 22 craftRecipe lines carry `xpAward = Electricity:N` (18 need a learned recipe): dismantle recipes (`recipes_radio.txt:3` `DismantleElectronicsDevice` 10 XP, t60; `recipes_electrical.txt:37` `DismantleElectronics` 2 XP; `:56` `DismantleMiscElectronics` 2 XP; `:83` `DismantlePowerBar` 1 XP), improvised devices (`MakeImprovisedFlashlight`/`Lantern` 10 XP req 1, `MakeImprovisedLighter` 5 XP), makeshift radios (`recipes_radio.txt:22,49,78`: 10/30/20 XP, req 1/3/2), remote controllers, triggers, timers and bomb parts (`recipes_traps.txt`, 2-14 XP, req 0-6).
- `DismantleElectronicsDevice` takes one TV, radio, walkie-talkie, ham or makeshift radio (`mode:destroy`), keeps a screwdriver, and returns `ElectronicsScrap` plus extra parts from `RecipeCodeOnCreate.dismantleElectronics` (radio, two-way and TV variants add random components).
- `ISFixGenerator:complete` (`shared/TimedActions/ISFixGenerator.lua:63-71`): each Electronics Scrap used gives `addXp(Electricity, 5)` and raises generator condition by `4 + level/2`, only while the generator is off and its condition is below 100.
- Scrapping electrical world objects always gives XP, regardless of the sandbox dismantle cutoff (`ISMoveableSpriteProps.lua:3821`, Electricity exception): `Electric` material uses a screwdriver, base chance 10, and returns Electronics Scrap and Electric Wire (`ISMoveableDefinitions.lua:403-407`); XP is 5 (small), 10 (medium) or 15 (large).
- Hotwiring a vehicle (`ISHotwireVehicle.lua`) uses Electricity for chance and duration but grants no XP in Lua.

### What each level changes

- Required levels on the 22 recipes: 0: 7, 1: 4, 2: 5, 3: 2, 4: 2, 6: 2 (the best bomb-parts and remote-controller recipes need 4-6).
- Level 3 (2 with Inventive) auto-learns the "Generator" recipe (`server/XpSystem/XpUpdate.lua:262-264`).
- Level 5 is needed to modify lamps to run without power (`ISLightActions.perkLevel = 5`, `shared/TimedActions/ISLightActions.lua:4,72`).
- Generator repair time is `150 - 3*level`, hotwire time `200 - 3*level` (`ISFixGenerator.lua:78`, `ISHotwireVehicle.lua:47`); the hotwire menu entry appears at Electricity 1 plus Mechanics 2 (or the Burglar trait), `client/Vehicles/ISUI/ISVehicleMenu.lua:116-119`; the older Electricity 2 plus Mechanics 3 branch at line 98 has its slice commented out.

### Best repeatable training actions

- Dismantle spare electronics: devices with `base:miscelectronic`, camera, digital or flashlight tags give 2 XP each for `DismantleElectronics`, or 10 XP for a TV/radio via `DismantleElectronicsDevice`; needs only a screwdriver, indoors, no skill, ~60 ticks; the device is destroyed, so supply is limited by loot.
- Feed the scrap back into the generator loop: Electronics Scrap goes into `ISFixGenerator` for 5 XP each, so one dismantled radio can become several XP-bearing scrap uses, but generator repair stops at condition 100.
- Scrap Electric-material furniture and appliances: 5/10/15 XP each with a screwdriver and no cutoff.
- Crafting improvised devices needs components that come from the same dismantles (scrap, wire, bulb, can), so a dismantle-then-craft loop costs mostly loot.

### Risks

- No injury, shock or fire branch exists in the Electricity Lua actions I found (grep for electrocution is empty), so these loops are safe; bomb-parts recipes only assemble, they do not detonate.
- `DismantleElectronics` and `MakeImprovised*` recipes use `NoBrokenItems` on the screwdriver, so a broken screwdriver stops the loop; materials are consumed on completion.

### Loops and indoors

- Dismantling and generator repair work indoors if the generator is indoors (generators are normally outside); there is no per-object cooldown, but the inputs are finite.

## Glassmaking

### XP sources

- Only 8 craftRecipe lines award Glassmaking XP, all in `recipes/recipes_glassmaking.txt`, all with a learned-recipe requirement (7 have `AutoLearnAny Glassmaking:N`): `MakeGlassPanel` 25 XP (no level, line 135), `MakeDrinkingGlass` 45 (req 2, line 47), `MakeGlassBottle` 60 (req 3, line 25), `MakeMirror` 50 (req 4, line 153), `MakeGlassJar` 75 (req 5, line 3), `MakeWineGlass` 90 and `MakeLanternGlass` 90 (req 7, lines 91 and 113), `MakeChampagneGlass` 90 (req 9, line 69); all at time 100-120.
- There is no other Glassmaking XP source: melting sand or glass (`MeltSand`, `MeltGlass` in `entities/blacksmith/craftRecipes/recipes_blacksmith_furnace_ii.txt:3,22`) has no xpAward.

### What each level changes

- Level only gates recipes (1 recipe at 0, then 2, 3, 4, 5, 7, 7, 9); no failure chance exists.
- Each product consumes one use of `CeramicCrucibleWithGlass`, a drainable with `UseDelta = 0.25`, so one filled crucible yields 4 products before it turns into an empty small crucible (`items/drainable.txt:951-962`).
- Filling a crucible costs either 6 Broken Glass + 1 charcoal + a small crucible + a fire (`MeltGlass`) or a Sandbag + 2 charcoal (`MeltSand`).

### Best repeatable training actions

- Glass panel loop: melt 6 Broken Glass into a crucible (4 uses), make 4 `MakeGlassPanel` (25 XP each, 100 XP per crucible), needing a `ClaySheetMold` (kept) and no level.
- Broken Glass is cheap: `BreakGlass` (`recipes.txt:37`) turns any `base:glass` item into Broken Glass (no XP, no skill), so empties, bottles, jars and panels can be recycled, although 6 panels give 6 shards and 4 new panels, so recycling is lossy (6 to 4).
- At higher levels the same crucible gives 4 x 45-90 XP products; blowing recipes need pliers and a Glass Blowing Pipe (kept, light wear) and the pipe itself comes from pottery.

### Risks

- No injury or fire branch was found in the glassmaking recipes; the furnace/fire step before it is where heat and fire risk lie (not traced).
- Failing nothing is lost: there is no failure roll, only the crucible uses and shards are consumed.

### Loops and indoors

- Crafting at a table is `AnySurfaceCraft;Glassmaking`; melting needs a lit fire or furnace (outdoors/with ventilation constraints not traced).

## Knapping (Perks.FlintKnapping)

### XP sources

- 11 craftRecipe lines in `recipes/recipes_knapping.txt`, all `time = 230`, tools are a hammer stone, mallet or knapping tool (kept, `MayDegradeLight`), 10 need a learned recipe.
- `MakeSharpFlintFlake` (line 24, Flint Nodule to Sharped Stone, 10 XP, no level) and `MakeStoneAwl` (line 3, 10 XP, no level) are the starters.
- Level 1: `MakeStoneBlade` (20 XP, 1 Sharped Stone to a Stone Blade, line 130), `MakeStoneChisel` (20, 2 flakes, line 197), `RemakeLongStoneBlade` (20, line 152, Stone Blade Long to Stone Blade); level 2: `MakeStoneBladeScythe` 30; level 3: `MakeStoneBladeSaw` 40; level 4: `MakeLargeStoneAxeHead` 50 (Flat Stone); level 5: `MakeStoneDrill` 60 and `MakeStoneMaulHead` 60 (Flat Stone); level 6: `MakeLongStoneBlade` 70 (Flint Nodule).
- Masonry shares the stone supply: `ISPickAxeGroundCoverItem` gives Masonry (not Knapping) when you mine a flint boulder.

### What each level changes

- Required Knapping levels on the 11 recipes: 0: 2, 1: 3, 2: 1, 3: 1, 4: 1, 5: 2, 6: 1.
- `RecipeCodeOnCreate.knappFlake` gives an extra Sharped Stone with probability `level/11` when you flake a nodule (bytecode: add item if `Rand.Next(11) < level`), so higher levels return more than one flake per nodule.
- Ordinary crafting time falls about 5% per level above the requirement (cross-cutting).

### Best repeatable training actions

- Flake a nodule (10 XP) then make Stone Blades (20 XP each) for 30 XP per nodule at level 1+; `MakeStoneChisel` uses 2 flakes for 20 XP, so blades are the more efficient use.
- Loop: `RemakeLongStoneBlade` returns a Stone Blade (20 XP) from a Stone Blade Long, so a long blade can be reduced; the other recipes do not reverse.
- Only the nodules (and flat stones for the higher recipes) are consumed; the hammer stone or knapping tool is kept with light wear.

### Risks

- No injury, cut or noise branch was found in the knapping recipes (timed action `HammerStoneStanding`); knapping tools wear out (`MayDegradeLight`).

### Loops and indoors

- `AnySurfaceCraft` recipes; usable indoors on any surface, limited by nodule supply.

## Masonry

### XP sources

- 24 craftRecipe lines, none needs a learned recipe: stone processing in `recipes/recipes_stonemasonry_i.txt` and brick/stone building entities (`entities/walls`, `entities/furniture`, `entities/outdoors`).
- `Make_Stones_from_Large_Stone` (line 3): 1 Large Stone to 10 small stones, 10 XP, no level, t300, needs a club hammer, sledge, stone maul or pickaxe.
- `Make_Stone_Block_from_Stone` (line 21): 1 stone to a Stone Block, 20 XP, level 1, t100, hammer + chisel kept.
- Level 2 at 30 XP: `Make_Small_Stone_Wheel`, `Make_Stone_Wheel`, `Make_Stone_Anvil`; levels 6-8: `MakeLargeStoneAxeHead2` 60 (req 6), `MakeStoneMaulHead2` 70 (req 7), `MakeStoneMaceHead` 80 (req 8).
- Building: `StoneWall`, `StoneDoorFrame`, `StoneWindowFrame` 20 XP (req 2, 4-6 Stone Blocks + concrete), `BrickWall/DoorFrame/WindowFrame Lvl1` 20 (req 2), Lvl2 50 (req 5), `BrickFloorLvl1` 10 (no level), `Cooking_Pit` 20, `Simple_Cooking_Pit` 10, `Stone_Mill`/`Stone_Quern` 10.
- Mining ground cover with a pickaxe: `ISPickAxeGroundCoverItem:complete` (`shared/TimedActions/ISPickAxeGroundCoverItem.lua:80-142`) gives Masonry 5 for medium iron/copper ore, 10 for large (and 5 more at the end), and 5 per spawned item plus 5 for flint boulders and limestone boulders, then damages the pickaxe.
- Scrapping brick objects gives Masonry XP only if the sandbox cutoff allows (default off).

### What each level changes

- Required levels on the 24 recipes: 0: 3, 1: 4, 2: 10, 5: 4, 6: 1, 7: 1, 8: 1.
- Level raises scrap return chance for Masonry-scrapped brick objects (`10 + 10*level` percent per roll); no failure chance on crafting.

### Best repeatable training actions

- Level 0-1: break a Large Stone into 10 stones (10 XP) and turn stones into Stone Blocks at 20 XP each (one stone and a few hundred ticks), so one Large Stone gives 10 + 10x20 = 210 XP.
- Stone Block buildings (walls, frames) consume blocks and concrete, are placed in the world, and cannot be recovered at more than `0.8 x chance` when dismantled.
- Ore mining is a one-shot per deposit and makes noise (see risks).

### Risks

- Noise: pickaxe mining adds a world sound radius 20 at start and 10 at the end (`ISPickAxeGroundCoverItem.lua:46`, last line of `complete`).
- Tool wear: hammers and chisels use `MayDegradeLight`, the pickaxe takes condition loss.
- Nothing is lost on failure because there is no failure roll.

### Loops and indoors

- Stone-to-block crafting is `AnySurfaceCraft`-style bench work and can be done indoors; limited by stones supply.

## Smithing (Perks.Blacksmith)

### XP sources

- 123 `xpAward = Blacksmith:N` lines (106 need a learned recipe), almost all in `entities/blacksmith/craftRecipes/*.txt` as `craftRecipe`s attached to forge/furnace workstations (`CraftBench` Recipes = `PrimitiveForge`, etc.), flat XP at completion.
- Level 0 at 5-25 XP: bar/block handling (`Forge_Bar_Quarter_From_Chunk` `recipes_blacksmith_bar.txt:30`, `Forge_Bar_Half:57`, `Forge_Bar_From_Chunk:85`, `Forge_Block_From_Chunk:3`, `Pierce_Block:169`, `ExtractIronFromBloom` `recipes_blacksmith_ii.txt:104`, `ForgeIronBand`, `ForgeSmallIronBand`, `Forge_KeyRing` 5) all give 10 XP at times 100-500, and `Forge_Crude_Blade`, `Forge_Spoons` give 25 and 15.
- Level 1-3 at 20-45 XP: nails (`Forge_Nails*` 20), forks/spoons/knives (25-40), tools (`Forge_Tongs` 25, `Forge_Masons_Chisel` 45), pots and pans (20-25), coins (25).
- Levels 4-9 give 10-100 XP for armor, blades and large metal objects; armor recipes also give Tailoring 5-20 (`recipes_blacksmith_armor.txt`).
- Workstation entities themselves (`entities/blacksmith/workstations/entity_forge_*.txt`) carry no xpAward; a primitive forge is 1 concrete + 10 small stones + a Stone Anvil.

### What each level changes

- Required levels on the 123 recipes: 0: 16, 1: 12, 2: 9, 3: 11, 4: 30, 5: 13, 6: 11, 7: 6, 8: 10, 9: 5.
- 34 recipes use `RecipeCodeOnCreate.minorCondition`, which sets the crafted item's condition to `clamp(Rand.Next(5 + 10*level, 10 + 20*level), 5, 100)` percent of its maximum (bytecode, level = the recipe's highest relevant skill), so at level 0 the result starts at 5-9% condition and from level 5 upward it is full.
- Crafting time falls about 5% per level above the requirement; recipes also need tongs, hammer, chisel or pliers tags with `MayDegradeLight`.

### Best repeatable training actions

- Metal-neutral loops cost only charcoal and tool wear: `ForgeBarIntoHalves` (`recipes_blacksmith_bar.txt:427`, 1 bar to 2 halves, or 1 half to 2 quarters, 10 XP, t100, 1 charcoal), `Forge_Bar_Half` (2 quarters to a half, 10 XP, t300, 2 charcoal), `Forge_Bar` (4 chunks/quarters or 2 halves to a bar, 10 XP, t500, 4 charcoal, line 112), `Forge_Block_From_Chunk` (4 chunks to a block, 10 XP, t300, 2 charcoal).
- One round trip bar to halves to quarters and back is about 60 XP for about 11 charcoal and no metal loss.
- Metalworking cuts can be paired: `CutBlockIntoChunks` (Metalworking 10 XP, 1 block to 4 chunks) and `Forge_Block_From_Chunk` (Smithing 10 XP, 4 chunks to a block) make a closed block/chunk loop that trains both skills.
- Charcoal comes from the charcoal burner/pit entities (`entities/blacksmith/workstations/entity_charcoal_*.txt`), so the real input is wood.

### Risks

- No burn, fire or noise branch was found in the forge recipes (the forge is a CraftBench entity, not a fire object); injuries from the heat were not found in the scripts or Lua read.
- Quality risk at low level: crafted weapons and tools start at 5-9% condition for the `minorCondition` recipes; materials are consumed on completion with no failure roll.

### Loops and indoors

- Bar/block loops can run at any forge bench indefinitely; whether a forge can be built indoors depends on the entity placement rules (not traced).

## Pottery

### XP sources

- 21 craftRecipe lines, none needs a learned recipe: wheel recipes in `entities/pottery/cratRecipes/craftrecipe_potterywheel.txt`, hand-press recipes in `craftrecipe_handpress.txt`, manual presses in `recipes/recipes_pottery.txt`.
- Level 0 at 15 XP: `MakeClayBowl` (2 Clay, t80), `MakeClayMug` (1 Clay), `MakeClayPlate` (1 Clay), `MakeClayPipeSegment`, `MakeClayPot` (5 Clay), `MakeCeramicTeacup` and `MakeCeramicMortarAndPestle` (Clay + Sandbag), `MakeSheetMold` (3 Clay, claytool kept).
- Level 0 at 5 XP: `PressClayBrick`/`PressClayTile`/`PressClayShingle`/`PressBarMold`/`PressIngotMold` (1 Clay each, `craftrecipe_handpress.txt:3-75`); `PressBlacksmithAnvilMold` 20 XP (8 Clay).
- Level 1-5: `MakeCeramicCrucible(Small)` 25 (Clay + Sandbag), `MakeGlassBlowingPipe` 35 (req 2), `MakeSmokingPipe` 40 (req 3), `MakeClayJar` 40 (req 5).
- `MakeBrickMold`/`MakeShingleMold`/`MakeTileMold` (`recipes_pottery.txt:3-43`) give Woodwork 5, not Pottery.

### What each level changes

- Required levels: 0: 16, 1: 2, 2: 1, 3: 1, 5: 1; the only level-gated outputs are crucibles, glass pipe, smoking pipe and clay jar.
- The wheel and hand press need the pottery bench and press entities (`entity_pottery_bench.txt` needs Woodwork 5, 5 XP) built first.

### Best repeatable training actions

- Cheapest per XP: `MakeClayMug` (1 Clay for 15 XP) and `MakeClayPlate` (1 Clay for 15 XP) at the wheel, versus pressing bricks at 5 XP per Clay; `MakeCeramicTeacup` 15 XP per Clay + Sandbag.
- There is no recipe in the scripts that turns unfired clay items back into Clay (the only recipe producing Clay is `EmptySackClay`), so every pottery craft consumes Clay for good.
- Clay comes from digging or sacks; unfired items must be fired in a kiln (`entity_dome_kiln`, fuel not traced), which is optional for XP.

### Risks

- No injury or fire in the wheel recipes; the kiln/firing step was not traced.
- Nothing is lost on failure (no roll).

### Loops and indoors

- Wheel and press recipes can be repeated indefinitely at the bench; limited by clay supply; the bench is a built entity and can be indoors if placement allows.

## Tailoring

### XP sources

- 189 `xpAward = Tailoring:N` lines (106 need a learned recipe, 61 auto-learn at a level); sewing, leather, knitting, bags, armor, tarp and garbage-bag recipes, with the secondary Tailoring award appearing on smithing, carving, welding and bone recipes.
- Level 0-1 recipes at 5-11 XP: `SewRagBandana` (2 Ripped Sheets + thread, 8 XP, t100), `SewFootwrap/Handwrap/Headwrap/ImprovisedBandeau` 8-9, `SewDressKnees/Long`, `SewHeadSack` 9, `SewPillow` 9, `MakeGarbageBagTankTop`/`...Skirt` and tarp clothing 6, `MakeGarbageBagPoncho` 9, knitting (`recipes_tailoring_knitting.txt`: `KnitBeany`, `KnitScarf`, `KnitDoily` 9 each, 1 Yarn + knitting needles kept, t200).
- Higher tiers: leather and hide sewing (`recipes_tailoring_leatherAndHide.txt`) 11-90 XP (frame packs 55-90 at req 5-7), armor (`recipes_tailoring_armor.txt`) 11-80 XP.
- Garment patching (not craftRecipe): `ISRepairClothing:complete` (`shared/TimedActions/ISRepairClothing.lua:47-75`) gives a flat 2 XP per patch applied and consumes 1 fabric and 1 use of thread; duration `150 - 6*level`.
- Removing a patch (`ISRemovePatch:complete`, `shared/TimedActions/ISRemovePatch.lua:40-60`) gives 2 XP only when the patch comes back, which happens with probability `10 + 5*level` percent (`ISRemovePatch.chanceToGetPatchBack`, line 76); duration `150 - 6*level`; needs a needle.
- Ripping clothing (`RipClothing`, `recipes.txt:235`) has no xpAward at all (no XP) but is the main fabric source: `RecipeCodeOnCreate.ripClothing` returns `clamp(Rand.NextInclusive(min, n) + level/2, 1, n)` rags where `n = max(coveredParts - holes - patches, 1)` and `min` is 2 (1 if n = 1); each rag is a dirty/bloody variant with probability dirtiness+blood percent.

### What each level changes

- Required levels on the 189 lines: 0: 31, 1: 49, 2: 26, 3: 28, 4: 29, 5: 18, 6: 5, 7: 3.
- Level adds `level/2` rags when ripping clothing, raises the patch recovery chance by 5 points per level, and shortens patching by 6 ticks per level.
- Patch defense scales with level via `Clothing.getScratchDefenseFromItem(chr, fabric)` (shown in `client/ISUI/ISGarmentUI.lua:134`).
- Level also shortens crafting about 5% per level above the recipe requirement.

### Best repeatable training actions

- Patch loop on one garment: apply a patch (2 XP) then remove it (2 XP with probability `10 + 5*level`%), needing thread (1 use per patch), a needle, and 1 rag; a patch can be placed on an undamaged covered body part ("Add pad" is allowed when `hole == false and patch == nil`, `ISGarmentUI.lua:150-170`), so one garment gives a loop with no wear on the garment itself.
- Per cycle: 2 + 2p XP, thread cost 1 use per cycle, fabric lost with probability 1 - p (level 0: lose 90% of patches, level 10: 40%).
- Rag supply: rip cheap clothing (no XP) for rags, then patch loop uses them; `RippedSheets` is the usual patch fabric.
- Sewing recipes (`SewRagBandana` and similar) consume rags and thread for 8-9 XP each; knitting consumes 1 Yarn for 9-30 XP (`KnitBalaclavaFull` 30 XP at req 4) and keeps the needles.
- For higher levels, leather/frame pack recipes give 55-90 XP per craft but need leather, heavy thread and straps.

### Risks

- No injury, fire or noise branch exists in the tailoring actions (sewing sound only); tools are kept (`scissors`, `sewingneedle`, `awl`).
- Failure never destroys materials because there is no failure roll; ripping clothing destroys the garment, and removal of a patch destroys it with probability `90 - 5*level`%.

### Loops and indoors

- Patching and removing patches, sewing and knitting are inventory actions and can be done indoors (the sewing animation `SewingCloth`; most sewing recipes are `AnySurfaceCraft`).

## Metalworking (Perks.MetalWelding)

### XP sources

- 67 `xpAward = MetalWelding:N` lines (43 need a learned recipe): cutting recipes in `recipes_blacksmith_bar.txt`, welded weapons (`recipes_blacksmith_welded_etc_weapons.txt`), scrap armor (`recipes_metalWelding_Armor.txt`, 10 XP plus Tailoring 5), welded structures in `entities/walls` and `entities/furniture` (metal walls, fences, gates, frames, lockers, counters, 10-100 XP).
- Cutting recipes (blowtorch needed, welding mask kept): `CutBar` (`recipes_blacksmith_bar.txt:399`, 1 bar to 2 halves, 10 XP, req 1, t50, 1 torch use), `CutBlockIntoChunks` (line 373, 1 block to 4 chunks, 10 XP, req 1, 2 torch uses), `CutIngotIntoBlocks` (line 347, 1 ingot to 3 blocks, 10 XP, req 2, 2 torch uses).
- Metal barricade (not craftRecipe): `ISBarricadeAction:complete` (`shared/TimedActions/ISBarricadeAction.lua:123-141`) gives `addXpNoMultiplier(MetalWelding, 6)` per sheet or three bars welded; `ISUnbarricadeAction` returns the sheet (no XP) and uses a torch charge.
- Scrapping metal objects with a blowtorch (materials `MetalBars`, `MetalPipe`, `Fridge`, `MetalPlates`, `Sink`, `MetalScrap` etc.) gives MetalWelding XP 5/10/15 only above the sandbox cutoff (default 0 = none); wrecked cars: `ISRemoveBurntVehicle` (`shared/Vehicles/TimedActions/ISRemoveBurntVehicle.lua:138`) adds `totalXp` of MetalWelding.

### What each level changes

- Required levels on the 67 lines: 0: 1, 1: 3, 2: 3, 3: 25, 4: 7, 5: 17, 6: 3, 7: 2, 8: 3, 9: 2, 10: 1; the bulk of welded structures unlock at 3-5.
- Metal barricade duration is `170 - 5*level` ticks (`ISBarricadeAction:getDuration`).
- Crafting time falls about 5% per level above the requirement.

### Best repeatable training actions

- Metal-neutral loop with Smithing: `CutBlockIntoChunks` (MW 10, 2 torch uses) then `Forge_Block_From_Chunk` (Blacksmith 10, 2 charcoal), or `CutBar` then `Forge_Bar`; only propane uses and charcoal are consumed.
- Metal barricade/unbarricade loop: +6 XP per barricade with no multiplier, 1 sheet returned each time, about 2 torch uses per cycle (one per barricade perform at `ISBarricadeAction.lua:100-103`, one on removal at `ISUnbarricadeAction.lua:89`).
- Building welded structures consumes torch uses, welding rods, sheet metal/pipes and gives 10-30 XP at level 0-3.

### Risks

- Noise: barricading with a blowtorch adds a world sound of radius `20 * weldingSoundMod` (`ISBarricadeAction.lua:65-67`), unbarricading metal adds radius 10 (`ISUnbarricadeAction.lua:43,86`).
- Propane is consumed on each torch use; no eye-burn or fire branch was found in Lua for welding (the cutting recipes require a welding mask kept in inventory, the barricade action does not check one).
- Materials are lost only through the recipe inputs; there is no failure roll.

### Loops and indoors

- Metal barricade loops work on any existing barricadable window or door (indoors from inside); cutting recipes are `AnySurfaceCraft`.
