# Survival skill rules (Project Zomboid Build 42.22)

Source: the installed game's Lua under `media/lua` (paths below are relative to that) and decompiled Java (`javap -p -c` of `projectzomboid.jar`).
Scope: First Aid (`Perks.Doctor`), Fishing, Foraging (`Perks.PlantScavenging`), Tracking, Trapping, Farming (`Perks.Farming`), Animal Care (`Perks.Husbandry`), Butchering.
Rates marked "unverified in play" were read from code only.

## Common XP rules (all eight skills)

- All eight perks share the same per-level XP costs: 50, 100, 200, 500, 1000, 2000, 3000, 4000, 5000, 6000 for levels 1 to 10, so 21850 XP total for level 10 (`PerkFactory.<clinit>` in `PerkFactory$Perks` registration: Doctor, Farming, Husbandry, Fishing, Foraging, Tracking, Trapping, Butchering all call `AddPerk` with `50,100,200,500,1000,2000,3000,4000,5000,6000`).
- Lua `addXp(character, perk, amount)` ends in `IsoGameCharacter$XP.AddXP(perk, amount, ...)`, which applies multipliers before adding.
- `AddXP` does nothing while the character is asleep (`IsoGameCharacter$XP.AddXP(Perk,F,Z,Z,Z,Z)`: first check is `isAsleep()` then returns).
- Multipliers inside `AddXP`, in order: starting-level boost from the profession/trait XP boost map (no entry or boost 0: x0.25 for these skills; boost 1: x1.0; boost 2: x1.33; boost 3 or more: x1.66; Sprinting/Fitness/Strength are excluded from the reduction); `FAST_LEARNER` x1.3; `SLOW_LEARNER` x0.7; skill-book multiplier (`XP.getMultiplier(perk)`); sandbox per-perk multiplier (`SandboxOptions$MultiplierConfig`, option name per perk, plus a global multiplier option).
- The x0.25 default for an un-boosted perk is the single biggest factor in training speed. It is read from bytecode, unverified in play. A mod should read live XP gain (`getXP` before and after) rather than hard-code it.
- Skill books (`server/XpSystem/XPSystem_SkillBook.lua`): `FirstAid`->Doctor, `Fishing`, `Foraging`->PlantScavenging, `Farming`, `Husbandry`, `Butchering`, `Trapping`, `Tracking` each have `maxMultiplier1..5 = 3, 5, 8, 12, 16`.
- Book multiplier is applied via `addXpMultiplier(character, perk, multiplier, minLevel, maxLevel)` while reading (`shared/TimedActions/ISReadABook.lua:113-115`, `:339`). It only applies between the book's min and max trained levels.
- Reading a skill book grants no XP by itself, only a multiplier on later XP, scaled by the percent read (`ISReadABook.checkMultiplier`: `floor(readPercent/10) * maxMultiplier/10`, and only if higher than the current multiplier). It needs no outdoors, supplies or wounds, and the book is not consumed.
- Radio/TV broadcasts can also grant skill XP (`shared/RadioCom/ISRadioInteractions.lua:120`, `Interactions.DOC`, `FRM`, etc. call `doSkill`). Broadcast-driven, not something a mod can schedule.

## Summary matrix

- First Aid: XP needs real wounds, fractures, glass, bullets or burns, except a one-time 5/15/15 XP per body part (bandage/stitch/splint) that a mod could trigger on healthy parts by calling the timed actions directly. Indoors, stationary. Consumes bandages (recoverable on removal), thread and needle (stitching), with infection risk.
- Fishing: about 20-280 XP per rod catch, stationary at a shore, outdoors, but driven by live mouse polling. Consumes bait lures and line condition, can destroy the rod, noise radius 20 on a broken line. Net checks give 1-2 XP.
- Foraging: 1-80 XP per spotted icon, XP is the distance between consecutive spotted icons (capped 20). Needs walking in search mode at speed 1 in a forage zone, outdoors, exposed. No supplies.
- Tracking: 7-15 XP per track found plus a 10% chance of 2-4 XP per failed roll, rolled every 20 ticks within 20+2*level tiles while in search mode with the Tracks focus. Works standing still while hidden tracks exist nearby. No supplies.
- Trapping: 3-33 XP (10-19 live) per animal collected from your own trap. The catch roll runs hourly only when the trap square is unloaded, so the player must be away. Consumes bait and risks the trap.
- Farming: up to 100 XP per harvested plant you planted (health/2+25, 1-100). Growth takes weeks of game time. Consumes seeds and water, outdoors or greenhouse, dig risk of hand scratches without gloves.
- Animal Care: 2-9 XP per pet/feed/lure/water/milk/shear step, 1 per egg. Needs an animal within 3 tiles, stationary. Petting has a long cooldown, feeding consumes food, milking is bugged for stress above 40 at levels up to 7.
- Butchering: XP per item obtained from a carcass (3-25 base per item, x3 leather, higher for prime cuts) and 10 per fish or small-animal craft. Consumes the carcass, needs a sharp knife and for hook work a hook object. Stationary.

## First Aid (Perks.Doctor)

### XP sources

All are `addXp(self.character, Perks.Doctor, N)` inside the action's `complete()`; no random roll, flat amounts, not level-dependent.

- Apply bandage: 5 XP, `shared/TimedActions/ISApplyBandage.lua:117`. Conditions: `doIt` (applying, not removing), `bodyPart:isGetBandageXp()`, and computed `bandageLife > 0` (dirty bandage types force `bandageLife = 0`, so no XP from `*Dirty` items, `:112-118`).
- Stitch wound: 15 XP, `shared/TimedActions/ISStitch.lua:104-105`, if `bodyPart:isGetStitchXp()`. Removing a stitch (`doIt=false`) passes the same check but the flag is already false after a stitch.
- Splint: 15 XP, `shared/TimedActions/ISSplint.lua:90-92`, if `bodyPart:isGetSplintXp()`.
- Remove glass: 15 XP, `shared/TimedActions/ISRemoveGlass.lua:63`, unconditional on completion.
- Remove bullet: 20 XP, `shared/TimedActions/ISRemoveBullet.lua:65`, unconditional.
- Clean burn: 10 XP, `shared/TimedActions/ISCleanBurn.lua:66`, unconditional.
- No XP: disinfect (`ISDisinfect.lua`), poultice/cataplasm applications (`ISPlantainCataplasm.lua`, `ISGarlicCataplasm.lua`, `ISComfreyCataplasm.lua`), remove bandage/stitch/splint, medical check (`client/TimedActions/ISMedicalCheckAction.lua`), health-panel viewing.
- Other XP: skill book `FirstAid` multiplier (3/5/8/12/16), radio `DOC`.

### Per-body-part XP latches (the key to repeatability)

`BodyPart` (Java `zombie.characters.BodyDamage.BodyPart`) holds three booleans, all initialised true in the constructor (`getBandageXp`, `getStitchXp`, `getSplintXp`, bytecode offsets 58-70).

- `setBandaged(true, ...)` sets `getBandageXp=false` (`BodyPart.setBandaged` offset 52-54). It is re-armed to true only when a scratch timer, cut timer or deep-wound timer runs out (wound healed) in `DamageUpdate`, or when `bandageLife` falls below 0.
- `setStitched(true)` sets `getStitchXp=false`; re-armed when a deep wound heals or `stitchTime > 30` (`DamageUpdate` offsets 1962-1967, 2146-2148).
- `setSplint(true, ...)` sets `getSplintXp=false`; re-armed when the fracture timer runs out (`DamageUpdate` offset 2305).
- Consequence: every body part gives 5 (bandage), 15 (stitch) and 15 (splint) XP once from a fresh body, then nothing until a real wound/fracture heals or a bandage expires. Applying and removing a bandage repeatedly does not repeat the XP.
- Remove glass, remove bullet and clean burn have no latch, but each needs the real condition (`haveGlass()`, `haveBullet()`, `isNeedBurnWash()`), so they cannot be farmed without real injury.

### Can it be done without real wounds?

- The UI (`client/XpSystem/ISUI/ISHealthPanel.lua`) gates by wound: bandage requires `BaseHandler:isInjured()` (`HasInjury() or stitched() or splintFactor>0`, and not bandaged, `:1031-1035`, `HApplyBandage:addToMenu` `:1159`). Stitch requires `isDeepWounded()` and no glass (`HStitch:addToMenu` `:1378`). Splint requires `HasInjury()` and `getFractureTime() > 0` and not head/torso (`HSplint:addToMenu` `:1554-1565`). Clean burn requires `isNeedBurnWash()`.
- The timed actions themselves do not check the wound. `ISApplyBandage:isValid` only checks patient movement and that the item exists (`ISApplyBandage.lua:5-21`); `ISStitch`/`ISSplint` have the same shape. A mod calling `ISApplyBandage:new(player, player, bandageItem, bodyPart, true)` directly can bandage a healthy part and collect the one-time 5 XP. This bypasses the vanilla UI gate, so it is a design choice, not a vanilla behaviour.
- Repeat loop that is supply-neutral: bandage, then remove. `ISApplyBandage:complete` on removal re-adds the same bandage type to inventory (`instanceItem(bodyPart:getBandageType())`, `:127-135`) and only consumes it if `bandageLife <= 0` and it lacks `ItemTag.REUSABLE_BANDAGE`. Only the first apply gives XP (latch).
- Reusable-tag items: `BandageDirty`, `RippedSheetsDirty`, `DenimStripsDirty`, `LeatherStripsDirty` (`scripts/generated/items/normal.txt`); dirty items give no XP anyway.
- Splint remove returns plank and ripped sheet (`ISSplint.lua:99-117`), so splint/unsplint is supply-neutral, but XP is once per fracture.
- Stitch consumes the needle/thread: `ISStitch:complete` calls `self.item:UseAndSync()` (`ISStitch.lua:101`). It also adds pain `basePain` 20 (10 with suture needle or holder, 5 on removal) reduced by level, and a `ZombRand(5 + level*2.5) == 0` chance (1 in 5 at level 0) of `setInfectedWound(true)` (`ISStitch.lua:123`). Stitching a healthy part is therefore risky as well as consuming.
- Bandage supplies: `Bandage` (power 4), `AlcoholBandage` (4), `RippedSheets` (2), `AlcoholRippedSheets` (2), `DenimStrips` (2), `LeatherStrips` (2), `Bandaid` (1.5), dirty variants 0.5 (`normal.txt` around lines 8045-8125, 10559-10690). A new bandage on a part consumes the item (`ISApplyBandage.lua:120`); removal gives it back as above.
- Verdict: the only safe unattended First Aid source with no real wounds is the one-time per-part bandage XP (about 17 body parts times 5 XP = 85 XP at most per body reset), which is under level 2 (150 XP). After that, First Aid needs real wounds/fractures/glass/bullets/burns. First Aid is the hardest of the eight to train unattended.

### What each level changes

No hard recipe gate in vanilla Lua; effects are scaled durations and information visibility.

- Action duration: bandage `120 - 4*level`, disinfect `120 - 4*level`, poultice `120 - 4*level`, stitch `200 - 4*level` (150 base with suture needle/holder), clean burn and remove bullet `250 - 6*level`, remove glass `150 - 4*level` (300 base variant when hands are impaired) (`getDuration` in each `IS*.lua`).
- Bandage life: `rand((level+1)*0.5, (level+1)*1.0) + bandagePower` (`ISApplyBandage.lua:112`). Splint factor `(level+1)/2` (`ISSplint.lua:90`). Stitch time `((1+level)/2) * rand(2,5)` (`ISStitch.lua:119`). Poultice power `rand((level+1)*0.5,(level+1)) + 10` (`ISPlantainCataplasm.lua:72`).
- Pain from procedures drops by about 1 per level (`ISStitch`, `ISRemoveGlass` `30 - level`, `ISRemoveBullet` `80 - level`, `ISCleanBurn` `60 - level`, `ISDisinfect` `- level/2`).
- Stitch infection chance: 1 in `5 + 2.5*level` (level 10: 1 in 30).
- Health panel visibility (`ISHealthPanel.lua`): level >2 evaluates wound details (`:633`, `:651`), >4 pain (`:471`), burn wash need and further wound text (`:669`, `:758`, `:818`), >6 stitch-removal readiness and some wound text (`:742`, `:830`), >8 reliable infection detection (`:803`).
- `AutoLearnAny = Doctor:5;PlantScavenging:5` on the three poultice recipes (`scripts/generated/recipes/recipes_medical.txt:10,29,48`): level 5 First Aid or Foraging auto-learns them.

### Where, risks, positioning

- Self-treatment is done in place: `ISApplyBandage:new` sets `stopOnWalk` for body parts beyond the groin index and `stopOnRun = true` (`ISApplyBandage.lua:181`); `waitToStart` is skipped when `character == otherPlayer`. Standing still indoors is enough, no tools beyond items.
- `HEMOPHOBIC` trait adds 50 panic per bleeding bandage/stitch/glass removal (`ISApplyBandage.lua:105`, `ISStitch.lua:94`, `ISRemoveGlass.lua:57`).
- No noise generation in these actions (none found in the action files).
- Quality of the unattended option: low. Safe: bandage-once per body part (no real consumption if removed, but latched). Consuming: bandages when `bandageLife <= 0`, thread/needle on stitch. Real injury: required for everything else.

## Fishing (Perks.Fishing)

### XP sources

- Landing a catch with a rod: `addXp(character, Perks.Fishing, 2 * fishSize)` where `fishSize = item:getModData().fishing_FishSize`, and that value is the fish length in cm (`shared/Fishing/Fish.lua:createFish` sets `item:getModData().fishing_FishSize = fishSizeData.length`). Trash (no `fishing_FishSize`) gives 1 XP. Evidence: `shared/TimedActions/Fishing/TimedActions/ISPickupFishAction.lua:62-64` (server, `serverStart`) and `:82-84` (`start`, non-client). Fish length is 10 to species max cm (BaitFish 5-10), so a catch is worth roughly 20 to 280 XP before multipliers. Awarded when the pickup action starts, not when the fish is hooked.
- Fishing net check: `ISCheckFishingNetAction:complete` gives 1 XP per check (`shared/TimedActions/Fishing/TimedActions/ISCheckFishingNetAction.lua:36`), plus 1 more XP in `fishingNet.checkTrap` if anything was caught (`server/Fishing/BuildingObjects/FishingNet.lua:164`). So 1-2 XP per net check. Negligible.
- Recipe: `HarvestRoe` `xpAward = Fishing:10` (`scripts/generated/recipes/recipes_fishing.txt:109`); needs a `FishRoeSac` and a bowl and 0.3 water. Not repeatable without roe.
- Skill book `Fishing` multiplier 3/5/8/12/16. No other sources found in Lua or recipes.

### Mechanics of a rod catch (client-driven, requires input)

- A rod is a primary-hand item with `ItemTag.FISHING_ROD` (`client/Fishing/FishingHandler.lua:isFishingValid`). Equipping creates a `Fishing.FishingManager` state machine: None, Idle, Cast, Wait, ReelIn, ReelOut, PickupFish (`client/Fishing/FishingStates.lua`).
- Cast requires the aim point on a square with `IsoFlagType.water`, within 16 tiles (`isAccessibleAimDist`), outside `Fishing.NoFishZones` (`shared/Fishing/FishingUtils.lua:isPlayerAimOnWater`, `shared/Fishing/FishingZones.lua`). The cast button is the left mouse button (`isCastButtonPressed`), reel is left mouse, release is right mouse (`FishingRod:isReel`, `isReleaseLine`), and aim is the mouse position (`getAimCoords`). These are all polled input, not events, and the whole thing runs while `player:getCurrentState() == FishingState.instance()`. An automation mod must either override these Lua functions or drive input.
- The player stands still on the shore (no movement during the state; the manager exits to None on movement keys or `CancelAction`: `Fishing.Utils.stopFishingKeysKeyboard`, `FishingManager:update`). Outdoors, near water, one spot.
- Cast: bobber appears after 85 ticks at aim point with a random offset of up to 1.5/(level+1) tiles (`FishingRod:cast`, `getSpawnBobberCoords`).
- Bite: `Bobber:getNibbleTime` returns 500 to 2000 ticks from fish abundance at that spot (`FishSchoolManager.getFishAbundance`), temperature (best 15-30C; x0.75 at 0-15C or 30-40C; x0.5 hotter or below 0C; x0.25 at -10C or below), weather (x0.8 fog or wind, x1.2 rain) and time (x1.2 at hours 4-6 and 18-20). Then `Bobber:attractFish` rolls `0.8 * temperature * weather * time * hookCoeff * fishNumberCoeff`. Hook coefficients: Paperclip 0.8, Nails 1.0, FishingHook (and Forged, Bone) 1.2. No hook type gives coefficient 0, so never a fish (`FishingUtils.getHookParams`). A freshly crafted rod gets a random hook and line (`Fishing.onCreateFishingRod`).
- Once a fish is on, the player must reel (`catchFishStarted`) within 360 ticks (`nibbleTimer`), else the fish leaves and a non-trash fish costs the lure (`Bobber:update`).
- Which fish: needs a lure on the rod (`fishConfig.lure[self.lure]`); with no lure no species qualifies and the catch is trash (`Fish:getFishByLure`, "No fish for lure" fallthrough). Trash roll depends on `FishSchoolManager.getTrashAbundance`; level 5/7/9 cut trash chance to x0.8/x0.6/x0.2. River zones (`FishingZones.lua`) vs lake decide species; predators (BlueCatfish, FlatheadCatfish, Muskellunge, AligatorGar) only when the line is taut (`tension >= 0.1`) at the moment of the bite (`Fish:new(..., isReel, ...)` in `Bobber:update`).
- Level gates species by max weight: `skillSizeLimit` 1.4, 1.5, 1.9, 2.2, 2.3, 2.8, 4.5, 9, 27, 32, 45 kg for levels 0-10 (`FishingUtils.lua`). Size chance Small/Medium/Big: level 0 95/5/0, level 5 48/40/12, level 10 10/40/50; near shore (within 7 tiles of an actual shore tile) shifts mass toward Small (`getFishSizeChancesBySkillLevel`). Level 8+: 1 in 20 chance a Big fish becomes a trophy/Legendary (`Fish:createFish`).
- Because XP is 2 x length cm, higher level raises XP per catch both through size odds and larger species. A level 0 character mostly catches 10-20 cm fish for 20-40 XP.
- Surprise: `Fish:getFishByLure` calls `setGameSpeed(1)` and `getGameTime():setMultiplier(1)` when a fish is rolled, so any game-speed-up is cancelled at each bite.

### Supplies, losses and risks

- Lure: natural bait is consumed on a catch with probability `P(ZombRand(20) > level)` (about 95% at level 0, 45% at level 10) and never on trash; artificial lures (`JigLure`, `MinnowLure`) are consumed with 1 in `30 * (level+1)`; a missed or escaped real fish also removes the lure (`FishingRod:consumeLure`, `removeLure`, `Bobber:update`). Natural lures are the list in `shared/Fishing/fishing_properties.lua:lure` (insects, minnows, leeches, worms, flesh, plant).
- Line: tension above 0.8 damages `fishing_LineCondition` by the line coefficient with a 1 in 10 chance per tick (Twine 0.02, FishingLine 0.0133, PremiumFishingLine 0.0067 per hit, condition starts 1.0); at 0 the line breaks and the rod is destroyed (`FishingRod:damageLine`, `brokeLine`; replacement `FishingRodBreak` or `WoodenStick`; `breakRodReplacement`). Tension limit before a snap roll is `(120 + 10*level) * rodCoeff` ticks (rod coeff 1.0 FishingRod, 0.8 CraftedFishingRod), tripled for the first fishing ever (`Fishing_IsFirstFishing`). Over-limit: 1 in 4 line break else the fish escapes. Slack below -0.8 with a fish also loses it.
- Cancelling mid-cast (movement key or cancel) calls `damageLine()` once if not in Idle (`FishingManager:update`).
- A broken line plays `BreakFishingLine` and `addSound(..., 20, 1)`: a noise of radius 20 (`FishingRod:brokeLine`). Net check also makes radius-20 noise (`ISCheckFishingNetAction:start`). Casting/reeling only play local sounds.
- Line is restored by `ISChangeFishingRodEquip` with a fishing line item (uses 0.125 of the item, resets condition to 1.0, `ISChangeFishingRodEquip.lua:58-63`); hook swap consumes a hook item.
- Standing on a shore tile outdoors, usually in view of the fish zone; time exposed is long (500 to 2000 ticks per bite plus reeling plus a 267-tick pickup).

### Nets (passive, repeatable, almost no XP)

- Place: square must have the water flag and be within 5 tiles of the player (`fishingNet:isValid`, `server/Fishing/BuildingObjects/FishingNet.lua:31-34`).
- Check: each hour elapsed (cap 20) rolls 1 in 8 for a random catch from `Fishing.fishNet` (BaitFish, Frog, Mussels, Seaweed, Crayfish, Tadpole); with bait, an extra roll per hour (1 in `4 + (200-bait)/25`) from `fishNetWithBait` (adds catfish). After more than 15 hours there is a 1 in 5 chance the net breaks and becomes `BrokenFishingNet` (`checkTrap`). Check duration `hours*13` ticks (150 if over 11 hours). Net XP is 1-2 per check regardless, so nets are for food, not skill.

### What each level changes

- Cast scatter shrinks (`1.5/(level+1)`), tension limit grows by 10 ticks/level, fish size/species caps grow, trash falls at 5/7/9, trophy at 8, natural-bait consumption falls (`> level` roll), artificial-lure consumption rate falls with `(level+1)`.
- Recipes `AutoLearnAny = Fishing:N` (`recipes_fishing.txt`): MakeFishingRod 4, FixFishingRod 4, MakeFishingNet 6, GetWireBack 7, MakeChum 5. A blacksmith recipe auto-learns with `Blacksmith:4;Fishing:1` (`recipes_blacksmith_tools.txt:226`).
- Level 6 reveals caught-fish info in the fish window (`client/PZAPI/ui/organisms/FishWindow.lua:41`).

### Automation verdict

- Fishing is the best raw XP per action of the eight (about 20-280 XP per catch) and it is stationary, but it is the only skill whose core loop depends on live mouse polling and a client manager (`isMouseButtonDown`, `getMouseXScaled`). It also needs lures, a hook and line, shore access, and consumes lures and line condition.

## Foraging (Perks.PlantScavenging)

### XP sources

- One source: spotting a forage icon, `forageSystem.giveXP` (`shared/Foraging/forageSystem.lua:2173-2181`). `xp = max(distance * 4 * diminishing, 1)` with `diminishing = 1 - (perkLevel - itemDef.skill) * 0.05`, `globalXPModifier = 400`, `levelXPModifier = 5` (`forageSystem.lua:154-158`).
- `distance` is the straight-line distance between this icon and the previously spotted icon, capped at `maxDistanceBonus = 20` (`client/Foraging/ISBaseIcon.lua:636-642`, `ISSearchManager.lua:1336`). Multiplayer server recomputes from the player position and caps at `forageServer.maxXPDistance = 20`, min 1 (`server/Foraging/forageServer.lua:323-363`). So one spot is worth at most about 80 XP at no level penalty and at least 1 XP.
- Diminishing: items whose `skill` is below your level pay less (5% per level of gap, floored by the `max(..., 1)`); items above your level cannot be seen anyway (`hasNeededPerks`: `itemDef.skill <= level`, `forageSystem.lua:2055`).
- Trigger path: `ISSearchManager:spotIcon` (`ISSearchManager.lua:642-654`) runs once per icon (`xpIcons`), calls `sendIconFound` in single player (which fires `Events.OnItemFound` via `ForageItemFoundPacket`, handled by `forageSystem.itemFound`, `forageSystem.lua:2166,2416`) or `sendForageSpot` in multiplayer. Picking the item up (`ISForageAction`, 50 ticks) awards no XP; the per-item `xp` field in item definitions is documented but unused (`giveItemXP` is commented out, `forageSystem.lua:2183-2198`).
- The first spot after toggling search mode uses the player's position at toggle as the reference (`ISSearchManager:toggleSearchMode`, `lastSpottedX/Y`).
- Skill book `Foraging` multiplier 3/5/8/12/16. Recipes `MakePlantainPoultice` etc. auto-learn at Foraging 5 (or First Aid 5).

### Search mode mechanics

- Toggle: `Keybind TOGGLE_SEARCH_MODE` (`ISSearchManager.handleKeyPressed`); `ISSearchManager:toggleSearchMode(bool)` can be called from Lua with `ISSearchManager.getManager(player):toggleSearchMode(true)`. Not available in the tutorial.
- It auto-disables (`checkShouldDisable`, `ISSearchManager.lua:1092-1111`, debounced by `disableTickMax = 15` ticks) when any zombie is very close (`getNumVeryCloseZombies() > 0`), when 3 or more zombies are visible and 3 or more are chasing, when running or sprinting, when another system overrides, in a vehicle, and (multiplayer) inside someone else's safehouse.
- Icons are only activated and checked when the game speed is exactly 1 (`checkIcons`, `checkWorldIcons`, `ISSearchManager.lua:822,854`, `getGameSpeed`). Speed-up pauses finding.
- Spotting needs line of sight and vision radius: base min 3, max 10, plus `0.5` squares per Foraging level (`levelBonus`), x1.33 when aiming, x1.10 sneaking, profession bonuses (park ranger 2, veteran 1.75, farmer 1.5 in `forageSkills.lua`), capped at 15 (`visionRadiusCap`). Penalties: darkness (light level; if the darkness penalty exceeds 50 nothing can be spotted, `lightPenaltyCutoff`), weather (rain, fog, snow up to 75%), exhaustion (endurance/fatigue up to 75%), panic (95%), pain/drunk/sick (75%), face clothing (up to 95%) (`forageSystem.lua:100-150` settings, `getWeatherPenalty` `:1838`, light `:1890`).
- Zones: icons exist only inside foraging zones: DeepForest, Forest, Vegitation, FarmLand, Farm, TrailerPark, TownZone, Nav, ForagingNav and the PH/PR forest variants (`shared/Foraging/forageZones.lua`); density 8-10 in forest, 3-5 in town. Items have month, rain, snow, day/night chance modifiers (`forageDefinitions.lua`).
- Force-find helper: while moving, once the distance since last find exceeds `10 + rand(20)` and `timeSinceFind` exceeds `30000 + 1500*level + rand(30000)` ms, an icon is moved next to the player and auto-spotted (`checkShouldForceIcon`, `doMoveIconNearPlayer`, `ISSearchManager.lua:675-745`). `timeSinceFind` only grows while the player is moving (`updateTimestamp:116` negates the delta when still), so a stationary player never triggers it.
- Foraging a spotted item: `ISForageAction` 50 ticks, `stopOnWalk = false`, `stopOnRun = true`, light work; cost `endurancePenalty 0.015` endurance and `fatiguePenalty -0.001` per pickup (`ISForageAction.lua`, `forageSystem.doEndurancePenalty`, `doFatiguePenalty`). No items consumed. Items added to inventory or dropped (`addOrDropItems`).

### What each level changes

- Vision radius +0.5 per level; items gated by `itemDef.skill` (0 to 9 in `shared/Foraging/Categories/*.lua`: `skill` is "skill level required to see the item"); category identification needs `identifyCategoryPerk` level (`client/Foraging/ISForageIcon.lua:38,118`); forced-find interval grows +1500 ms per level (`reducedTimePerLevel = -1500` subtracted).

### Best repeatable training, risks

- Needs to be moving (distance between spots is the XP). Walking with search mode on through a Forest/DeepForest zone at speed 1, not running. About 5 to 80 XP per spotted icon depending on gap.
- Standing still: only already-in-range icons get spotted once each and then nothing new appears. Low XP, so not suitable for unattended training.
- Outdoors, exposed to zombies by definition (search mode shuts off with a nearby zombie), no supply cost, small endurance cost per pickup. Time-of-day matters: dark halts spotting; rain/fog/snow shrink vision.
- Surprise: XP is for seeing, not picking up. A mod can skip pickups entirely, and `giveXP` can be called directly (`forageSystem.giveXP(player, itemDef, distance)`) or by firing `OnItemFound`, but that bypasses the movement requirement.

## Tracking (Perks.Tracking)

### XP sources

All Tracking XP is awarded inside Java `AnimalTracks.canFindTrack` -> `addTrackingExp` (`zombie.characters.animals.AnimalTracks`). No Lua `addXp` for Tracking exists; inspecting a track gives no XP (`client/TimedActions/Animal/ISInspectAnimalTrackAction.lua` only opens `ISAnimalTracksUI`).

- Successful find roll: `Rand.Next(7.0, 15.0)` XP (`addTrackingExp(chr, true)`, bytecode offsets 0-50; via `GameServer.addXp` on a server, else `getXp().AddXP`).
- Failed find roll: 10% chance (`Rand.NextBool(10)`) of `Rand.Next(2.0, 4.0)` XP (`addTrackingExp(chr, false)`, offsets 56-116).
- Both only fire when `Tracking level >= track type minSkill` (offset 74: `if_icmplt` skips below the minimum, so no roll and no XP) and only for tracks not yet in the world (`addedToWorld` returns true early, no roll, no XP).
- So XP is repeated per attempt for each still-hidden track inside the radius, then stops for that track once found. It is limited by how many hidden tracks exist near the player, not by an action.

### What triggers the rolls

- Search mode on, with the Search window focus category set to `Tracks` (`ISSearchManager:update`, `client/Foraging/ISSearchManager.lua:1222-1226`; category def `shared/Foraging/forageCategories.lua:4`, `identifyCategoryLevel = 0`).
- Every 20 ticks (`ISAnimalTracksFinder.tick = 20`, `client/Foraging/ISAnimalTracksFinder.lua`) `getAndFindNearestTracks(chr)` scans a square of radius `20 + 2 * level` tiles around the player (`AnimalTracks.getAndFindNearestTracks`, offsets 10-22) and rolls `canFindTrack` for each track.
- Roll chance: `base = animalDef.chanceToFindTrack + trackType.chanceToFindTrack` (deer footstep: 100 + 100), divided by `(level + 1) / 0.7`; if distance `d < 20` it is divided again by `((20-d)/20 + 2)` and by a further 20 (the second `< 4` test always follows because the transformed distance is at most 1). `Rand.NextBool(n)` is true 1 time in n (inferred from the `NextBool(10)` 10% usage, unverified). Example at level 0, deer footstep: 1 in about 140 beyond 20 tiles, about 1 in 3 at 10 tiles, near-certain at 1 tile.
- Definitions: `shared/Definitions/animal/AnimalTracksDefinitions.lua`. Track types: footstep (find 100, minskill 0), poop (50, 0), brokentwigs (150, 2), herbgraze (100, 1), flattenedherb (100, 1), fur (180, 2). Only two animals defined: deer (`skillToIdentify = 4`, `trackChance` walk 800/eat 200/sleep 100) and rabbit (`skillToIdentify = 1`).
- Tracks themselves are created by migrating virtual animals leaving tracks (`AnimalTracks.addAnimalTrack`); how many exist near a given spot depends on the animal system and was not traced. A found track becomes an `IsoAnimalTrack` tile (glows in search mode) or a world item.
- Search-mode restrictions from Foraging apply: needs speed 1 for icon handling and shuts off with close zombies, running, or vehicles (`checkShouldDisable`). The track scan itself runs inside `ISSearchManager:update` which returns early when game speed is 0.

### What each level changes

- Scan radius `20 + 2*level` tiles; find chance divisor `(level+1)/0.7`; track-type minimum skill gates (0, 1, 2 for the current types); identification of animal type at level `> 4` in `ISAnimalTracksUI:getAnimalType` (`client/ISUI/Animal/ISAnimalTracksUI.lua:53`), or per animal `skillToIdentify`; freshness text precision uses level (`getFreshnessString(trackingLevel)`); inspect duration `100 - 1.5 * level` ticks (`ISInspectAnimalTrackAction:getDuration`).
- Recipes: no `AutoLearn = Tracking:N` found in `scripts`.

### Positioning, risks

- Can run while standing still: the rolls repeat every 20 ticks against hidden tracks in a radius of at least 20 tiles, with 10% x 2-4 XP trickle from failures plus 7-15 on a find. Once every nearby track is revealed it stops, so it needs wandering or time for new tracks to spawn. Outdoors in a forest/farm/town zone (any foraging zone), exposed to zombies, no supply cost.
- Surprising: failed rolls also give XP, so it can be productive just standing in search mode. The yield is tied to track density and is unmeasured.

## Trapping (Perks.Trapping)

### XP sources

All three are in `server/Traps/STrapGlobalObject.lua`, run when the player collects the animal (`ISCheckTrapAction:complete` -> `trap:removeAnimal(character)`, `shared/Traps/TimedActions/ISCheckTrapAction.lua:31-42`).

- Live animal taken from the trap (rabbit, mouse, rat, raccoon have `canBeAlive`): `ZombRand(10, 20)` XP, i.e. 10-19 (`addAliveAnimal`, `:219-221`).
- Dead animal as corpse (`removeAnimalCorpse`, `:306`) or food item (`removeAnimalItem`, `:340`): `size / 3` with minimum 3, where `size = ZombRand(minSize, maxSize)`: rabbit 30-100 (about 10-33), squirrel 10-60, bird 2-32, mouse 1-10 (3), rat 5-25, raccoon 30-100 (`server/Traps/TrapDefinition.lua`).
- All three are conditional on `self.player == character:getUsername()`: only the player who baited the trap gets XP (set in `addBait`, `STrapGlobalObject.lua:445-453`). Another player emptying it gets none.
- No XP for building a trap, placing it, baiting it or removing it. Crafting the trap items awards Woodwork (`xpAward = Woodwork:5` on three of the trap recipes, `scripts/generated/recipes/recipes_trapping.txt`), not Trapping. Skill book `Trapping` multiplier 3/5/8/12/16.

### How a catch happens (the key constraint)

- Hourly (`Events.EveryHours.Add(STrapSystem.checkTrap)`, `server/Traps/STrapSystem.lua`) each trap runs `calculTrap`. The catch roll only happens when the trap's square is NOT loaded: `checkForAnimal(square)` returns immediately if `square` is non-nil (it only checks wall exploits), comment "you won't find an animal if a player is near the trap" (`STrapGlobalObject.lua`, `checkForAnimal`). So the player must leave the area for the roll to run. Standing next to the trap never catches anything.
- A trap needs bait to roll (`if self.bait then self:checkForAnimal(square)`). Baited traps with an animal inside do not roll again.
- Per candidate animal per hour: `ZombRand(100) < trapChance + baitChance + 1.5*trappingSkill` AND hour window (`minHour..maxHour`, 19 to 5 for rabbit, squirrel, raccoon; 24/7 for bird, mouse, rat) AND `ZombRand(100) < zoneChance + 1.5*trappingSkill` AND bait still fresh (`isItemFresh`). One animal is picked at random from the matches (`testForAnimal`, `checkForAnimal`). `trappingSkill` is the skill at placement time stored in mod data (`TrapSystem.initObjectModData`), not the current level.
- Example: cage trap plus carrot, Forest, level 0: (40+45)% x 12% is about 10% per night hour for a rabbit; farmland stick trap plus bread for a bird: (40+50)% x 35% about 31% per hour; farm mouse trap plus cheese for a mouse: (30+60)% x 60% about 54% per hour.
- Zone is the metagrid zone type at the trap square (`TrapSystem.getTrapZones`); town zones are weak for rabbit/squirrel/raccoon (2%) but fine for mice (50%). Zone chances per animal are in `TrapDefinition.lua`.
- Trap chance per type: Cage 40 (rabbit, squirrel, raccoon), Snare 30, Box 30, Crate 30, Stick 40 (bird only), Mouse 30 (mouse) / 25 (rat).
- Bait: any food item listed under the animal's `baits` (e.g. rabbit Carrots 45, Lettuce 40; squirrel PeanutButter 45; bird insects and Bread 50; mouse Cheese 60). `ISAddBaitAction:complete` (`shared/Traps/TimedActions/ISAddBaitAction.lua:37-54`) removes only about 0.05 hunger worth from the item (the item is used up if left under 0.01), and the bait is cleared whenever an animal is caught (`setAnimal` -> `removeBait`). So each catch costs one baiting.
- While baited and empty, every hour: 1 in `trapStrength + 10` chance an animal steals the bait (`checkDestroy`); and while the square is unloaded 1 in 40 then 1 in `trapStrength` (about 0.17% for strength 15) that the trap is destroyed (spawns `UnusableWood` etc., `SpawnDestroyItems`).
- Alive animals suffer from time in the trap (`animalAliveHour`; `updateHungerAndThirst`/`updateHealth` loops in `addAliveAnimal`) and can die before pickup (corpse, XP still given).

### Placement and handling

- Place: `TrapBO:isValid` (`server/Traps/BuildingObjects/TrapBO.lua:108-117`): square must have solid floor, not solid/solidtrans, no tree, no moving objects, trap item in inventory, no hoppable wall or window frame next to it (`checkForWallExploit`). So outdoors on open ground, or on any floor tile without hoppable neighbours.
- Check: `ISCheckTrapAction` 40 ticks, heavy domestic metabolic load, `stopOnWalk/stopOnRun = false`. Add bait 20 ticks. Taking a live animal makes the player carry it in both hands and drops heavy items (`forceDropHeavyItems`, `addAliveAnimal`).
- Noise: an occupied trap with the square loaded plays a trapped-animal sound every 10 game minutes, with a 1 in 4 chance of `addSound(..., radius 40, volume 10)` that attracts zombies to the trap (`STrapGlobalObject:addSound`, `Events.EveryTenMinutes`). Only while the player is nearby.

### What each level changes

- +1.5 percentage points on both the bait and zone rolls per level, locked at placement. Recipes: `AutoLearnAny = Trapping:N` Stick 2, WoodenBox 4, Cage 5, Snare 6, TrapBox 8; `SkillRequired` Snare `Trapping:1`, TrapBox `Woodwork:1;Trapping:2`, Cage `Trapping:3` (`recipes_trapping.txt`). Skill book multiplier.

### Training verdict

- Place and bait several traps in good zones and then be away (leave the loaded area) overnight or for several hours; return and collect. XP per animal is small (3 to about 33, 10-19 for live), and requires your own traps. Standing still next to traps earns nothing.
- Supplies: bait item fraction per catch, trap destruction risk when unattended, trap items placed. Exposure: outdoors for placement and collection; the interim wait can be indoors elsewhere. Noise attracts zombies only when near an occupied trap.

## Farming (Perks.Farming)

### XP sources

- Harvesting a plant you planted: `SFarmingSystem:gainXp` (`server/Farming/SFarmingSystem.lua:538-552`), called from `ISHarvestPlantAction:complete` only `if isPlayerOwn` (`plant.owner == character player num/online id`, `shared/Farming/TimedActions/ISHarvestPlantAction.lua:64-72`). Owner is set at seeding (`ISSeedActionNew:complete`).
- Amount: `xp = plant.health / 2`, then `+25` if the plant never had bad care or `-15` if `badCare`, clamped to 1-100. Starting health is 37-44 (descending moon), 47-53 (ascending) or 57-64 (full moon or best month) plus the Farming level (`SFarmingSystem:getHealth`, `SPlantGlobalObject:initHealth`), and rises while the plant is healthy (see below). So a fresh well-cared plant gives about 43-57 XP at harvest and approaches the 100 cap as health passes 150; a badly cared plant gives roughly 3-20.
- `badCare` is set the first time a growth check finds water or max-water at -1 or worse (`badPlant`, `server/Farming/farming_vegetableconf.lua:343-347`) and is never cleared. Plants with `growBack` (e.g. berry plants) stay and can be harvested again, with XP each time (the harvest path runs `gainXp` every time) but with `badCare` carried over.
- No XP for plowing, planting, watering, fertilising, curing pests, removing weeds, or shovelling up plants (no `addXp` in those actions). Skill book `Farming` multiplier 3/5/8/12/16, radio `FRM` events, and recipe unlocks only.

### Planting and care mechanics

- Plow ("Dig"): `ISPlowAction`; square must be dirt floor (`ISShovelGroundCursor.GetDirtGravelSand(square) == "dirt"`), free of objects, ground level unless `PlaceDirtAboveground`, not a grave (`ISFarmingMenu.canDigHereSquare`, `client/Farming/ISUI/ISFarmingMenu.lua:514-533`). Needs a dig-plow tool (shovel, trowel, etc., `predicateDigPlow`) or bare hands. Bare-handed with no gloves has a 1 in 10 chance per dig of scratching a hand (`ISPlowAction:complete`, `shared/Farming/TimedActions/ISPlowAction.lua:75-84`). Adds arm and back muscle strain scaled by `(1 - 0.05*level)`.
- Seed: `ISSeedActionNew` 40 ticks; consumes one seed item (`ISSeedActionNew:complete`); needs a plowed furrow (`plant.state == "plow"`), and a whole seed or whole fresh food item (`predicateGoodSeed`: for food items it must be fresh and a whole unit). Adds back strain.
- Growth: stage time is `prop.timeToGrow + waterOffset + diseaseOffset` hours per stage (`farming_vegetableconf.grow`, `calcNextGrowing`, scaled by sandbox `FarmingSpeedNew`, default 1.0; Outbreak preset 1.5). `timeToGrow` runs 144-1444 hours in the definitions (mostly 292-484 for vegetables) and a crop is harvestable at `harvestLevel` (usually 5) stages. The in-game tooltip computes `timeToGrow * harvestLevel / 24` days (`ISFarmingMenu.plantInfo`, e.g. about 61 days for a 292-hour crop). Crops therefore take weeks to months of game time; XP arrives only at harvest.
- Water: `waterLvl` falls 1 point every 5 hours by default (`PlantResilience = 3`, `SFarmingSystem:EveryTenMinutes`/`lowerWaterLvlAndUpDisease`) and 0.1 per hour in sunny weather (`checkWater`); rain adds up to 30 x precipitation per hour on exterior squares. A growth step needs `waterLvl` at least `waterNeeded` (usually 70); under by up to 10% only adds delay, under by 10-30% stalls (and sets `badCare`), more than 30% under kills (`calcWater`). `ISWaterPlantAction` uses water from a container, limited to waterLvl 100.
- Health: updated every 2 hours (`changeHealth`): sunny exterior +1 (only outside bad months), indoors +0.25 only for houseplants/greenhouse/when `KillInsideCrops` is off, watered properly +0.4, below 10 C and not cold-hardy -0.5, below water thresholds -0.2/-0.5, cursed/weedy plants double the penalties. With default `KillInsideCrops = true` (`shared/Sandbox/Apocalypse.lua:159`), crops outside a greenhouse that are indoors lose 1 health per tick and cannot be farmed indoors. `PlantGrowingSeasons` (true in most presets) makes out-of-season sowing cursed and bad months/winter hit hard.
- Disease: `diseaseThis` each growth step; mildew, aphids, flies, slugs rise over time and kill above 60 unless cured (`ISCurePlantAction`, uses spray items) or prevented by companion plants (bane flags).
- Weeds raise water use and damage x2 and need removing (`ISRemoveGrass`, `ISRemoveBush`). Harvest also adds back strain `1 - 0.05*level` for low plants.

### What each level changes

- Seed health `+ level`; risk-month cursing chance `(11 - level)/20`; best-month bonus-yield chance `(9 + level)/20` (`SPlantGlobalObject:seed`); strain from digging/seeding/harvest scales `1 - 0.05*level`; harvest yield uses plant health and pests (`getVegetablesNumber`); information visibility via `CFarmingSystem:getXp` (e.g. level 6 shows season info in the tooltip: `ISFarmingMenu.canPlow` checks `getXp >= 6` or the season recipe is known). Recipes: six craft recipes `AutoLearnAny = Farming:6` in `scripts/generated/recipes/recipes_farming.txt` (growing-season knowledge).

### Position, supplies, risks

- All work is at the plot, standing next to plants; harvesting needs to be at the plant. No walking needed for tending once the plot is next to you, but the plot must be outdoors on dirt or in a greenhouse.
- Consumes: seeds (planting), water (watering), fertiliser/compost/pest spray (optional), plow tool wear (shovel use). Bare-hand scratch risk when digging, muscle strain. Outdoors, so zombie exposure; night work is possible with light. Growth runs only while the server is simulating; the loop needs patience (weeks of game time) so repeated unattended XP is bounded at ~50-100 XP per plant per crop cycle.

## Animal Care (Perks.Husbandry)

### XP sources

Lua actions (`shared/TimedActions/Animals/`) and Java `zombie.characters.animals.IsoAnimal` methods. All amounts are flat or small random ranges; none depends on level.

- Pet an animal: `Rand.Next(5, 10)` = 5-9 XP in `IsoAnimal.petAnimal` (bytecode offsets 85-123), only when `petTimer == 0`. On success the cooldown becomes `Rand.Next(15000, 25000) - 200 * level` and the timer counts down by `GameTime.getMultiplier()` per update (`IsoAnimal` update, offsets 148-183). Also lowers the animal's stress by `7..11 + level` and raises acceptance by 2-6. Action: `ISPetAnimal`, 400 ticks, `complete()` calls `animal:petAnimal(character)` (`ISPetAnimal.lua:62-65, 75`). The XP is gated by the cooldown, not by the action, so pet attempts during the cooldown give nothing.
- Hand-feed: `Rand.Next(4, 10)` = 4-9 XP per `IsoAnimal.feedFromHand` (offsets 14-60), unconditional once the action completes (`ISFeedAnimalFromHand`, 150 ticks, `complete` -> `animal:feedFromHand`, `ISFeedAnimalFromHand.lua:45-57`). Consumes the food item via `AnimalData.eatItem`.
- Lure (animal follows a held food): `Rand.Next(5, 10)` = 5-9 XP when `tryLure` succeeds (`IsoAnimal.tryLure`, offsets 181-224). Requires the animal to see the player, the player to hold a possible luring food, a roll `Rand.Next(100) < (100 - (acceptance + 20)) * (1 + level/10)` (as decoded from bytecode, unverified direction), and stress gates (above 40: 1 in 5 abort; above 60: 1 in 3; above 80: abort).
- Give water: 2 XP per 0.05 L unit given, every 20 ticks while animal thirst is above 0 (`ISGiveWaterToAnimal:update` `:36`, server `animEvent` `:88`). Ends when the animal thirst reaches 0 or the container is empty, so total XP per drink is about `thirst * 20 * 2` (up to about 40 XP at thirst 1 for 1 L). Duration `thirst * 20 * 20 + 5` ticks. Uses a water container (`FluidContainer.removeFluid(0.05)`).
- Milk: `Rand.Next(2, 5)` = 2-4 XP per milking step (`IsoAnimal.milkAnimal`, offsets 148-195), repeated every 40 ticks (`timePerLiter = 40`) while milk remains above 0.1, a container is not full, and inventory has room (`ISMilkAnimal`).
- Shear: `Rand.Next(2, 5)` = 2-4 XP per shear step when wool quantity is at least 1 and the shears are usable (`IsoAnimal.shearAnimal`, offsets 40-166); each step may wear shears (`Rand.NextBool(conditionLowerNormal)` reduces condition by 1, drainable shears `Use()`), `ISShearAnimal`.
- Collect hutch eggs: 1 XP per egg (`ISHutchGrabEgg:update` `:22`, server `:56`); needs eggs in the nest box.
- Skill book `Husbandry` multiplier 3/5/8/12/16. No XP found for cleaning hutches (`ISHutchCleanFloor`, `ISHutchCleanNest`), trough feeding, butcher-related actions (those are Butchering), or hutch door toggles.

### Reading the XP rates

- Fastest bursts: feed from hand (4-9 XP per 150-tick action, 1 food item) and petting (5-9 XP, cooldown 15000-25000 multiplier-ticks) are small. Water is the largest per action (about 40 XP for a very thirsty animal) but is limited by how fast animals get thirsty.
- Everything needs a live domestic or tamed animal within 3 tiles (`ISPetAnimal:isValid`: `DistTo < 3`; `ISMilkAnimal:isValid` the same). The player must be at the animal, so a mod has to bring the player to the animal or the animal to the player. Standing still next to a penned animal works for pet and feed.

### Risks and surprises

- Milking has a bug in `ISMilkAnimal:stress` (`ISMilkAnimal.lua:15-26`): when animal stress is above 40 and Husbandry is 7 or lower, the code computes a chance from stress and skill and then overwrites it with `chance = 120`, so the check always fails: the animal flees, the milk is spilled and the bucket is dropped on the ground. `ISShearAnimal:stress` has the same structure without the override, so shearing fails only with probability `stress - 5*level - 5*acceptance`.
- Stress rises from handling; petting is the supported way to reduce it (stress change `-(7..11) - level`). Keep stress at or below 40 before milking or shearing.
- Handling an animal can drop heavy items (`forceDropHeavyItems` in `ISPetAnimal:start`).
- Outdoors or in a pen; no noise generation found in these actions. Animals can wander or flee; `setBlockMovement(true)` is used during pet/water/feed.

### What each level changes

- Pet cooldown shortens by `200 * level` ticks, stress reduction grows by `+level` per pet, acceptance gain on `addAcceptance` scaled by `1 + level/10` (grouping in the bytecode not decoded), lure success multiplied by `1 + level/10`. Stress-flee roll in shearing falls by `5 * level` and disappears above level 7 (`ISShearAnimal.lua:16`, `ISMilkAnimal.lua:17`). Milking time per liter can fall by `2 * level` (commented out in `ISMilkAnimal.lua:241`; active in `ISShearAnimal.lua:159`).
- Information shown in the animal UI (`client/ISUI/Animal/ISAnimalUI.lua`): level 3+ egg/fertility info and growth info (`:118, :128, :138` with `> 3` or `> 2`), level 5+ (`> 4`) gender/pregnancy details and exact health/udder text (`:102, :161, :195, :527, :549`), age and health text scale with level (`getAgeText`, `getHealthText(..., level)`).

## Butchering (Perks.Butchering)

### XP sources

- Every item handed to the player from an animal part: `addXp(player, Perks.Butchering, animalDef.xpPerItem)` (`shared/Definitions/animal/ButcheringUtil.lua:339`, `addAnimalPart`). One award per item created, so XP scales with how many items the carcass yields.
- Meat with variants (prime cut etc., `AnimalPartsDefinitions.meat`): `xpPerItem * (numberOfVariants + 1 - index) * 0.8` per item, so the best cuts pay most (`giveMeatModified`, `ButcheringUtil.lua:379-407`).
- Remove head (on the hook): `xpPerItem` once (`ISRemoveHeadFromAnimal.lua:142`, `o.xp = animalDef.xpPerItem` `:178`).
- Remove leather (on the hook): `xpPerItem * 3` once (`ISRemoveLeatherFromAnimal.lua:105`, `o.xp` `:145`).
- Recipes (Cooking category, `scripts/generated/recipes/recipes_cooking.txt`): `SliceFillet` `xpAward = Butchering:10` (line 654; one uncut fish plus a sharp knife or cleaver -> 2 fillets) and `ButcherSmallAnimal` `xpAward = Butchering:10` (line 709; one of DeadBird, DeadMouse, DeadSquirrel, DeadRat, Frog, DeadRabbit plus a sharp knife or cleaver). These are flat 10 XP per craft.
- No XP for putting an animal on the hook (`ISPutAnimalOnHook`), bleeding, cutting open (`ISCutAnimalOnHook`), gathering blood (`ISGatherBloodFromAnimal`), bones (`ISGetAnimalBones`), feathers, or removing from the hook. No XP for killing animals. No Java XP (`IsoButcherHook` has no `AddXP`). Skill book `Butchering` multiplier 3/5/8/12/16.
- `xpPerItem` by animal (`AnimalPartsDefinitions.lua`): chicks, rabbit kittens, turkey poults 3; mice 5; lambs 6; hens, cockerels, turkeys, rabbit does, rats 7; sheep (ewe/ram) and raccoons 10; piglets 12; sows, boars, calves 18; cows, bulls, deer 25.

### Mechanics and requirements

- Ground butcher: `ISButcherAnimal`, 900 - 20*level ticks, requires a corpse with `modData.parts`, a knife-like tool with `ItemTag.BUTCHER_ANIMAL` equipped (`AnimalContextMenu.onButcherAnimal`, `ISAnimalContextMenu.lua:716-720`; items with that tag include knives, axes and scythes in `scripts/generated/items/weapon.txt`). Gives parts (meat/offal) at 0.6 x the yield for hookable animals, no leather or head XP, feathers, and it turns the corpse into a skeleton (`carcass.modData.skeleton`) unless `noSkeleton`. Small animals that cannot hang (babies, `AnimalAvatarDefinition[...].hook` false) get full yield and babies give leather.
- Hook route (`ISButcherHookUI`, needs an `IsoButcherHook` object and a tool with `BUTCHER_ANIMAL`, `ISButcherHookUI.lua:106,265`): put on hook `250 - 10*level`, cut `150 - 10*level`, remove meat `450 - 15*level`, remove leather `400 - 15*level`, remove head `250 - 10*level`, gather blood, remove from hook. Yield multiplier 2.8 x versus 0.6 x on the ground. Only hookable animals with `animalSize >= 0.4` and not skeletons (`ISButcherAnimal:isLargeAnimal`).
- Carcass supply: dead animals only. Sources are trapping (`removeAnimalCorpse`, `Base.AnimalCorpse` item), livestock the player kills, hunted/roadkill animals, wild kills. Each carcass is consumed (turns into a skeleton or disappears). Fish for `SliceFillet` come from fishing and must be large enough (`RecipeCodeOnTest.cutFish`, tooltip `Tooltip_Fishing_TooSmallForSlicing`).
- Freshness: carcasses older than 12 hours since death get fewer parts (`deathAge / 13` divisor) and rot (`ButcheringUtil.lua:302-310`).

### What each level changes

- Durations fall as above; max meat per part multiplied by `1 + floor(level/2)/10`; prime-cut chance scales with `skillMod = level/7` (`getPartChance`); blood splatter on the player `ZombRand(22 - 2*level)` (`ButcheringUtil.lua:170`). No hard unlock gates found.

### Positioning, risks

- Stand next to the corpse or the hook. Indoors or outdoors both work; the hook is a placed object. Heavy blood on the character (visual) and in the area; no injury. Noise not found. A carcass corpse on the ground is outdoors exposure. Requires a sharp knife (non-dull for the recipes; sharpness check) which wears with use for the recipes (`SharpnessCheck`).
- Not repeatable without a supply of dead animals or fish: consumes the carcass (or fish) each time.
