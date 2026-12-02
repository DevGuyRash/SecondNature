# AutoAll feature inventory

Source: Steam Workshop item 3777237134, `mods/AutoAll/42` (Build 42.20+, `id=AutoAll`, ~36k lines of Lua, client-side except one server file).
Research only: nothing here was run in game.
Evidence method: Core, Reload, Generator (finish/onStop) and the vanilla timed actions were read directly.
All other modules were read line by line by delegated readers; their claims are marked "(reader)" where I did not re-check the line myself.
Paths are relative to `42/media/lua/client/AutoAll/` unless a section says otherwise.
Vanilla references are from `ProjectZomboid/projectzomboid/media/lua/shared/TimedActions/` and `client/ISUI/ISInventoryPaneContextMenu.lua` in the local install.

## 1. Feature list (what a replacement has to cover)

- Cook: auto-fill an evolved-recipe base (pot, bowl, pan, bucket, mug) with scored ingredients, optional water fill, setup window, saved plans ("Cookbook"). Does not heat anything.
- Read: read every useful skill book and recipe magazine in reach.
- VHS: watch every tape in reach that still teaches something, using a nearby video player or the radio window button.
- Clean: wash self, clothing, bags, dirty bandages at a water source, with or without soap, plus a separate wring-and-rewear job.
- Sterilize: boil/alcohol-sterilize all bandages or all rags via the vanilla `DisinfectBandage` / `DisinfectRag` recipes.
- Medicine: "Treat All Wounds" from the Health window (bullets, glass, burns, splints, disinfect, poultice, bandage).
- Rip: batch-rip clothing into sheets, denim strips, leather strips.
- Dismantle: batch-dismantle electronics for Electrical XP.
- Open: batch-open cans, jars, ammo cartons and boxes; also packs loose rounds into boxes and boxes into cartons.
- Repair: mend every hole in garments within reach (worn included).
- Train Tailoring: patch and unpick patches in a loop for Tailoring XP.
- Train Mechanics: remove and reinstall vehicle parts in a loop for Mechanics XP (not a bulk strip, see section 6).
- Train Reload: load and unload a magazine or loose-round gun in a loop for Reloading XP; Fill Every Magazine: top up every magazine (and optionally loose-round guns) from loose ammo.
- Exercise (bundled Muscle Manager): AUTO tickbox on the vanilla fitness panel; rests, eats, treats pain, reads, uses FWO treadmill/bench.
- Fix Generator: repair one or all nearby generators using Electronics Scrap.
- Farming: harvest, cure, water, refill can, sow furrows.
- Fishing: check and re-bait nets; experimental rod fishing (drives vanilla fishing state machine).
- Haul Logs: carry logs lying around a crate into it.
- Server: worn-clothing repair sync patch.
- Infrastructure: task runner, safety stops, fast-forward, MP batch sizing, menu ordering, options panel, character tab, per-module sandbox override.
- `mod.info` text is stale in places: it describes Mechanics as "strip a car of every part ... or fit every part you are carrying" (`mod.info:12`), but the code is an XP-farming cycle.

## 2. Core infrastructure (`AutoAll_Core.lua`, `AutoAll_Config.lua`)

### Task model
- One task per player: `AA.tasks[playerNum]` (`AutoAll_Core.lua:32`, `:514-542`). `AA.startTask` stops any running task first (`:516-518`).
- A task is a table with `kind`, `player`, `think`, optional `onStop`, `allowMove`, `allowAim`, `ignoreDamage`, `expectedDamage`, `stallTimeout`, `maxStalls`, `clearQueueOnStop`, `startText`.
- Every step is a vanilla timed action queued on `ISTimedActionQueue`, so XP, animation and sync are vanilla. The mod grants no XP itself.
- Loop: `Events.OnPlayerUpdate` -> `onPlayerUpdate` (`:1117`), throttled to one decision per 250 ms (`THINK_INTERVAL`, `:162`). Local players only.
- Most `think` functions return early while `AA.isQueueBusy` (`:184`, any action in the queue), i.e. they plan only when the queue is empty. Tailoring and Reload count their own action types instead to keep a deep queue.
- Item lookup helpers: `AA.findItem`, `AA.findItemByTag`, `AA.holds` (recursive contains, with a by-ID fallback; `:208-270`). `AA.Reach` (`AutoAll_Reach.lua`) is the shared floor/container/square sweep used by Generator, Logs (and per its header Farming, Fishing).

### Stop conditions (`AA.checkSafety`, `:854-935`)
- Dead.
- `stopZombie` (default on): any visible, chasing or very close zombie (`stats:getNumVisibleZombies/ChasingZombies/VeryCloseZombies`). `ignoreNpcs` (default on) waives it when every zombie within 20 tiles on the same floor is an NPC / non-hostile bandit (`:759-849`), via `AA.bystanderTests` hooks.
- `stopDamage` (default on): overall body health drop of more than 0.05 since the last think (`:880`). Tasks may set `ignoreDamage` (Mechanics) or `expectedDamage` (Medicine) to waive it. With `ignoreDamage`, a stop still occurs when health < `healthFloor` (70) AND heavy load (`:890-893`).
- After a 1200 ms grace (`START_GRACE`): `stopOnMove` (movement key, or actual movement unless `task.allowMove`), `stopOnAim` unless `allowAim`, and the cancel key.
- ESC stops all tasks (`stopOnEsc`, `:1202`). Player death stops (`:1196`).
- Not checked anywhere: hunger, thirst, fatigue, sickness, temperature, darkness, vehicle occupancy (except Mechanics), another player using the same device or container.
- Stall: `queueStalled` (`:1087-1115`) fires when the SAME head action has been at the queue head longer than `task.stallTimeout`. It uses identity plus elapsed time only; job delta is not consulted (`actionIsProgressing` at `:1047` is only used for a log line). On a stall the queue is cleared (`:1160-1175`); `maxStalls` (default 3) consecutive stalls stop the task with "stuck".
- Per-module stall timeouts: 15-45 s (Reload 30 s `AutoAll_Reload.lua:629`, Cook 45 s, Mechanics 45 s, Medicine 30 s).

### Stop semantics (the central design defect)
- `AA.stop` (`:544-583`) does, in order: remove task, release speed, `ISTimedActionQueue.clear(player)` (unless `clearQueueOnStop == false`, default clears, `:573`), then `pcall(task.onStop)`, then say reason.
- Consequence: any cleanup actions queued BEFORE calling `AA.stop` are wiped. Cleanup only works if queued from `onStop` (after the clear).
- Most modules have no `onStop`. On a user stop, safety stop, stall or "no progress" stop, borrowed tools, fetched items, supplies and half-done state are left wherever they were. Details per module below.
- There is no resume anywhere. Every start re-surveys from scratch; no state is persisted across stop, save or reload.

### Fast forward and speed
- `fastForward` default 2 (`AutoAll_Config.lua:263`): option 2/3/4 maps to game speed slots with multipliers 5/20/40 (`:335-341`). Single player only (`canChangeSpeed`: not client, not server).
- `AA.applySpeed` sets the speed when the player is at slot 1; if the player changed speed, the task "follows" and never touches it (`:368-444`). `AA.releaseSpeed` sets speed back to 1 on stop.
- Sets `ISTimedActionQueue.shouldResetGameSpeed = false` while held (`:441`, `:502`), re-asserted each update by `holdGameSpeed`.
- Weakness: `shouldResetGameSpeed` is never restored to true by this mod (only a commented-out block at `:460-462`); whether vanilla re-arms it is unverified.

### Multiplayer handling
- Client batch sizing: `AA.batchSize` returns nil in SP, else `task.batchSize or 1`; `AA.batchFeedback` doubles up to `BATCH_MAX_CLIENT = 8` on full confirmation, resets to 1 otherwise (`:977-1045`). Used by Sterilize/Dismantle/Rip/Open crafting rounds.
- Round budgets: 40 rounds SP, 300 on a client in the crafting modules.
- Per-module "unsettled" waits (Open/Dismantle 14 ticks, Rip 5 ticks, Reload prepare 8 ticks) are hand-tuned guesses for server round-trips.
- Many modules re-resolve items by ID because item instances are replaced as transactions settle on a client (Reload `currentItem`, Clean/Tailoring comments); some do not (Tailoring `cameFrom` keyed by instance, Clean wash list).
- No server-side Lua except the repair sync patch. All automation is client-driven through vanilla actions; the server never knows a job exists.
- Sandbox: 18 tri-state integers `AutoAll.Enable<Module>` (`media/sandbox-options.txt`): -1 server has no opinion (default), 0 force off, 1 force on. `AA.enabled(key)` (`:91`) combines with the player's own `enable<Module>` tickbox; a veto is logged once per session.
- Options with no sandbox control: all safety options, caps, reach radii.

### Menus and UI
- `AA.registerMenu(key, event, handler)` (`:138`) wraps a menu handler with the enable check; `AA.addOption` tags entries; `liftOurOptions` moves AutoAll entries above vanilla ones on both inventory and world context menus (`:1243-1330`).
- Entries are usually greyed with a tooltip when not doable; a disabled module's entries vanish.
- Feedback: `AA.say` halo text / speech bubble / off (`notify` default 1), `AA.reason` repeats a waiting reason at most every `notifyEvery` (20) seconds.
- `AutoAll_Options.lua`: movable/resizable advanced options window reading/writing the same PZAPI options; `AutoAll_Panel.lua`: "Auto All" tab in the character window (`showTab` default true); both hook vanilla ISUI and are wrapped in pcall.
- Mod Options page built from `AA.MODULES` and `AA.defaults` (`AutoAll_Config.lua`).
- Logging: `print("[AutoAll] ...")` lines to console.txt; there is no in-game log or per-job report besides the halo text (the `AutoAll_Logs.lua` module is Haul Logs, not a log viewer).
- Translations: 17+ languages for UI and sandbox text (`media/lua/shared/Translate/*`); CS/JP/KO/PT/TR have UI only.

### Shared global defaults (safety, `AutoAll_Config.lua:240-266`)
- `stopOnMove`, `stopOnAim`, `stopOnEsc`, `stopZombie`, `ignoreNpcs`, `stopDamage`: true. `healthFloor` 70. `showTab` true. `fastForward` 2. `notify` 1. `notifyEvery` 20.

### Cross-cutting weaknesses
- Cleanup-on-stop is almost universally missing (see per-module "left behind").
- "Success" is usually inferred from `item:getContainer() == nil` or a queue draining, not from an observed result; a dropped, moved or misrouted item counts as consumed.
- Vanilla internals are called directly and silently drift with game updates: `HandcraftLogic`, `CraftRecipeManager`, `ISCraftingUI.ReturnItemToContainer`, `ISFitnessUI`, `ISHealthPanel`, `Fishing.*`, `ISGarmentUI`. Name matches use `string.find(..., 1, true)` substrings in Open/Sterilize (wrong recipe can match).
- Borrowed items are tracked per module in different shapes (`task.borrowed`, `cameFrom`, `home`, `borrowedFrom`), so return logic is duplicated and inconsistent.
- Menu entries are rebuilt with full container sweeps on every right-click in several modules (Farming `carriedSeeds`, Reach `findItems` up to 625 squares, Mechanics `needsKey`); costly on big areas.
- No tests, no dry-run mode, no per-job report.

## 3. Reload (`AutoAll_Reload.lua`, 1335 lines) - includes the user's reported failures

### Train Reload loop
- Entry: right-click a magazine or a firearm in inventory (`addReloadMenu`, `:1305-1335`, `AA.registerMenu("reload", ...)`). Entry greyed with tooltip if nothing trainable or no ammo.
- Target (`Reload.resolveTarget`, `:112-122`): magazine or loose-round gun -> itself; magazine-fed gun -> `item:getBestMagazine(player)` (best in INVENTORY, not the one seated in the gun).
- Magazine = `getMaxAmmo() > 0`, not a `HandWeapon`, has ammo type (`:77-80`). Loose-round gun = `HandWeapon`, empty `getMagazineType()`, `getMaxAmmo() > 0`, has ammo type (`:97-103`). Magazine-fed gun = `getMagazineType()` non-empty (`:106-109`).
- Gun holds its only magazine: `Reload.needsEject` (`:141-146`) -> phase `ejecting`: equip gun, queue `ISEjectMagazine` (`:643-646`), poll `getBestMagazine` for up to 8 ticks (`:395-410`).
- Phase `preparing` (`prepareCycling`, `:356-370`): `transferIfNeeded(item)`, `transferBullets(player, key, 0, maxAmmo)`, and for guns `equipWeapon`. The think waits until the queue is empty, then checks `containsWithModule(key)`; up to 8 ticks (2 s), with a Modern Firearms AmmoBag draw hook (`drawFromAmmoBag`, `:300-330`).
- Phase `cycling` (`beginCycling`, `:372-388`; `queueBatch`, `:202-241`): queues 40 pairs (`BATCH_PAIRS`) of `ISLoadBulletsInMagazine` + `ISUnloadBulletsFromMagazine` (magazines) or `ISReloadWeaponAction` + `ISUnloadBulletsFromFirearm` (loose-round guns). On a client or in a vehicle, one pair at a time (`oneAtATime`, `:196-198`).
- Refill when 16 or fewer own actions remain (`REFILL_AT`) in SP; client waits for an empty queue (`:553-561`).
- Progress is measured by actual ammo count change (`AMMO_STALL_MS` 12 s, `:497-531`) and by own actions leaving the queue (`STALL_MS` 15 s, `:535-543`).
- Where it stands: in place (no `allowMove`), gun stays in hands.

### Reloading XP: does the loop earn it?
- Magazines: yes, per round loaded. `ISLoadBulletsInMagazine:animEvent('InsertBullet')` rolls XP once per round: Reloading < 5: 50% for 4 XP; >= 5: 20% for 1 XP (vanilla `ISLoadBulletsInMagazine.lua`). Unloading a magazine awards nothing (`ISUnloadBulletsFromMagazine.lua` has no `addXp`).
- Loose-round guns: yes. `ISReloadWeaponAction:animEvent('loadFinished')` calls `loadAmmo()` then rolls XP: Reloading < 5: 100% for 4 XP; >= 5: 33% for 1 XP. Shotguns and revolvers loop one round per `loadFinished`, so roughly one XP roll per round. `isInsertAllBulletsReload` guns (double barrel) load everything on one event, so one roll per action.
- `ISUnloadBulletsFromFirearm` awards nothing. XP is granted only when `not isClient()` (SP or server), via server-emulated anim events in MP.
- So roughly half of every cycle (the unload half) is XP-free; the loop is correct but not optimal.
- Verdict: XP for loose-round guns is real; if that mode "fails", the cause is not XP.

### Why it can fail (hypotheses from code, not reproduced in game)
- Large-capacity magazines (strongest candidate): `ISLoadBulletsInMagazine`/`ISUnloadBulletsFromMagazine` run `maxTime = -1` and end only when the anim loop finishes, about 0.5-0.7 s per round at vanilla speed (server emulation uses 500 ms per event). A 60-100 round drum is one single action lasting tens of seconds.
  - `STALL_MS = 15000` (`:47`) stops the job with "interrupted" (`:540-542`) if no action has left the queue for 15 s. `finished` only increments when a whole action leaves the queue (`:535-538`), so the first big load trips it. Core's `stallTimeout = 30000` (`:629`) has the same shape: same head action for 30 s clears the queue (`AutoAll_Core.lua:1087-1115`, `:1160-1175`), and three of those stop the job.
  - Real-time effect depends on speed: default SP fast-forward (multiplier 5) shortens real time, so only very large magazines trip it; MP and fast-forward-off trip at roughly 25-30 rounds.
  - Neither timer consults `getJobDelta` or the ammo-count progress that `think` already tracks at `:497-531`.
- Gun with no spare magazine: `resolveTarget` returns nil, `needsEject` false when the gun does not contain a clip -> "no magazine" refusal (`:589-593`, tooltip `:1290-1300`). Correct refusal, but indistinguishable to the user from a bug.
- Gun whose only magazine is seated: handled by eject (`:594`, `:643-646`) but the magazine is never re-inserted (no `ISInsertMagazine` anywhere in the file; grep). The player ends with an empty gun and the magazine loose in inventory.
- Loose-round guns with a chamber: vanilla `ISReloadWeaponAction` queues `ISRackFirearm` after loading (`addAfter`, vanilla `:178`, `:205`). Racking moves a round into the chamber (`ISRackFirearm.lua rackBullet`), and `ISUnloadBulletsFromFirearm` only zeroes `getCurrentAmmoCount`, so the chambered round stays chambered. The loop still works, but "ends where it started" (header `:20-21`) is false: a chambered round and an equipped gun remain.
- Loose-round guns need `ISReloadWeaponAction:isValid` (`getPrimaryHandItem() == self.gun`). The gun is equipped once in `prepareCycling` (`:368`); if anything swaps the hand item mid-job, every queued action is dropped and drains at full speed with no progress. The ammo-moved test (`:497-531`) catches it only after 12 s.
- `ISReloadWeaponAction:start` forceStops if `self.bullets` is nil (`initVars` uses non-recursive `getSomeType`, vanilla `:121`). `transferBullets` moves rounds to the main inventory first, but a transfer that has not landed (client) yields a silent no-op batch.
- Vehicles: forced to one pair at a time (`:196-198`); header notes unverified anim events from a car seat (`:208-222`).

### Options and defaults (`AutoAll_Config.lua:226-237`)
- `reloadMaxCycles` 0 (unlimited), `fillWeapons` false, `fillReturnItems` true. Enable toggle `enableReload`, sandbox `EnableReload`.

### Start / stop / resume
- Start: menu only. Stop: menu entry, ESC, safety stop, stall, "stuck" (no rounds moved 12 s), "no ammo" confirmed for 3 s (`EMPTY_CONFIRM_MS`), cycle cap.
- No `onStop` in the training task (`:606-634`), `clearQueueOnStop = true`.
- Safety: Core `checkSafety` only. No ammo-per-weapon safety, no check that the gun is the player's and not a world item.

### Fill Every Magazine (second job in the same file, `:660-1230`)
- Entry: "fill this type" and "fill all" on a magazine or loose-round gun (`addFillOptions`, `:1226-1300`), with doable-count tooltip.
- Collect (`collectFillable`, `:711-783`): non-full magazines (and guns if `fillWeapons`) from inventory then loot-window containers; records `home = item:getContainer()` before anything moves. Ammo pool is counted with a seen-set to avoid double counting (`gatherRounds`, `:794-822`).
- Loop per entry: fetching phase (`queueFetch`, `:971-1010`: transfer magazine and rounds, equip if firearm), then one `ISLoadBulletsInMagazine`/`ISReloadWeaponAction` in `filling`, then next; returns magazines home at the end (`returnFilled`, `:927-942`) via `ISCraftingUI.ReturnItemToContainer` (skips a gun still in hand).
- Stall handling: 12 s without a round moving -> `ISTimedActionQueue.clear` and move on (`:1052-1066`).
- Bugs: no `onStop` and `clearQueueOnStop = true`, so on any stop the magazines and rounds already fetched stay in the main inventory (`returnFilled` only runs from `advanceFill`). The 12 s ammo-stall rule is safe for large magazines because the count changes continuously, but the 30 s head-action stall (`:1193`, Core `queueStalled`) can still cut a very big single load.
- Rounds are fetched as one transfer per round (`transferIfNeeded` per round, `:995-997`), so a 100-round magazine queues 100 transfers.
- State left behind: topped-up magazines (intended); fetched ones returned only on clean finish; loose rounds remain in inventory.

## 4. Training modules

### Train Tailoring (`AutoAll_Tailoring.lua:29-516`) (reader)
- Loop: patch every covered part with no patch, then unpick only patches added this cycle, repeat. Uses vanilla `ISInventoryPaneContextMenu.repairClothing` / `removePatch`.
- Needs needle, thread, fabric; garment may be in any container (`getItemById`). Player stands still (no `allowMove`).
- Queue depth 4 cycles SP, 1 on client; refill when 12 or fewer own actions remain (`REFILL_AT`).
- Options: `tailorFabric` 1 (any; 2 sheets, 3 denim, 4 leather), `tailorMaxCycles` 0, `tailorHolesFirst` true (`AutoAll_Config.lua:118-120`).
- Start: garment-window "Train" button or context menu. Stops: garment lost, materials missing, cycle cap, 20 s without a finished stitch (3 recoveries), core 30 s stall.
- Bugs: stopping mid-cycle leaves patches that become "player's own" next run (`prePatched` rebuilt `:472-476`), never unpicked, and they block those parts. Stitch count is `queued - remaining` (`:380-381`), so a vanilla-dropped action counts as done. A fabric type running out mid-queue half-queues a cycle (`:254-255`). `ISRemovePatch` returns fabric only by chance, so rags drain with no threshold stop. `canTrain` does not check Tailoring level.
- Left behind: patches on the garment if stopped mid-cycle; spent thread and rags.

### Train Mechanics (`AutoAll_Mechanics.lua`, 2172 lines) (reader)
- One loop `think` (`:1577-1793`): each part is taken off then put back, once each, for XP twice. `workNext` queues exactly one vanilla `ISVehiclePartMenu.onInstallPart` / `onUninstallPart` (`:1184-1194`); vanilla fetches tools, walks, equips, opens the bonnet.
- Order: fixed `ORDER` list (`:249-271`), drops first, then anchored corner, failed part, fewest strikes, priority. `clear` action removes a spent tyre without refit to unblock a brake (`:979-1014`).
- Skip rules: SP-only vanilla 24-hour XP record via `player:getMechanicsItem` (`:510-554`), install success floor via `VehicleUtils.calculateInstallationSuccess` (`:318-336`), unreachable parts after 2 path failures (hook on `ISPathFindAction.start`, `:798-838`).
- Tools: stows idle tools into a worn bag after each attempt (`stowIdleTools`, `:1327-1359`); hotbar tools only unequipped.
- Options: `mechMinSuccess` 30, `mechMax` 0, `mechFailSound` true (`AutoAll_Config.lua:216-224`).
- Safety: refuses in a vehicle (`:1798`); `ignoreDamage = true`; stops when more than 5 tiles from the vehicle (`:1623`); `DEADLOCK` 40, `HARD_LIMIT` 200, `RETRY_LIMIT` 15; stall 45 s. `onStop = dropEverythingCarried` (`:1456-1474`).
- Bugs: MP has no XP-paid record (`:545`, `:552`), so every part is redone each session. `dropEverythingCarried` drops parts at the player's feet with no verification and does not re-pick them. Parts can be left off the car (cleared tyres, deferred drops `:922-931`). `unreachableOnWreck` heuristic skips any window/seat on "Burnt"/"Smashed" scripts (`:340-347`). `cornerOf` string matching misses ids (`:286-291`). `candidates()` is rebuilt every tick with O(parts^2) `wouldBlockWork` (`:694-719`). `stowIdleTools` runs only after a scored attempt and nothing unequips in `onStop`. Fail sound SP only.
- Left behind: half-installed car, parts on the floor, tools in bags, vehicle doors/bonnet as vanilla left them.

### Auto Exercise / Muscle Manager (`AutoAll_Exercise.lua`, `MuscleManager/*`) (reader)
- Gate (`AutoAll_Exercise.lua`): a per-frame watchdog that stops Muscle Manager loops and unticks AUTO when `AA.enabled("exercise")` is false (`:109-170`). It exists because the standalone Muscle Manager (workshop 3775968752) ships the same file paths and whichever copy loads later wins (`:16-36`). With the standalone loaded, the player can tick AUTO and the loop starts, then is killed next frame.
- Start: AUTO tickbox + OK on the vanilla fitness panel -> `MM.start` (`MuscleManager_Core.lua:665-715`, `MuscleManager_UI.lua:109-131`). Loop one decision per 350 ms (`:1521-1636`).
- Per set: `beginSet` (`:819-890`) builds a proxy of `ISFitnessUI`, `equipItems`, creates `ISFitnessAction`, queues via `addGetUpAndThen`. Rotates exercises if `rotate`. Delegates FWO treadmill/bench press to FWO's handlers (`MuscleManager_FWOCompat.lua`). Other mods' exercises via a synthesized OK click.
- Rest: `restAt` 25 / `resumeAt` 90 endurance; sits on nearby furniture within `travelRange` 6 via `ISWorldObjectContextMenu.onRest` (`MuscleManager_RestSpot.lua`) or on the ground; reads books while resting (`MuscleManager_RestRead.lua`, depends on `AutoAll.Read.appraise`); treats pain with `Base.Pills` (60 s cooldown) or alcohol; eats (hunger moodle >= `eatAt` 2, safe food, only what is needed, 20 s cooldown); borrows items from containers within `nearbyRange` 3 and puts them back.
- Options (`MuscleManager_Config.lua:204-258`): `restAt` 25, `resumeAt` 90, `setMinutes` 15, `maxSets` 0, `restOnFurniture` true, `travelRange` 6, `sitToRest` true, `rotate` false, `treatPain` true, `painLevel` 3, `usePills` true, `useBooze` false, `boozeSip` 5, `maxDrunk` 30, `autoEat` false, `eatAt` 2, `autoRead` false, `useNearby` true, `nearbyRange` 3, `putItemBack` true, `stopZombie` true, `stopDamage` true, `stopLowHealth` true, `minHealth` 80, `stopInjury` true, `stopManual` true, `stopHeavyLoad` true, `stopOnClose` false, `autoDefault` true, `fastForward` 2, `holdSpeed` true, `notify` 1, `notifyEvery` 20, `showSummary` true. No sandbox options except the enable gate.
- Safety (`:1439-1515`): death, in vehicle, zombies, health drop > 0.05 per think, health < `minHealth`, injured part (deep wound, bleeding, unsplinted fracture), heavy load, manual input, panel closed (optional), ESC. Not checked: thirst, fatigue/sleepiness, sickness, temperature, darkness.
- Bugs: `stopFitnessAction` only cancels `queue[1]`, so a set queued behind the get-up can start after the session ended; `MM.stop` never clears the queue (`clearQueueOnStop = false`, `:490`, `:529-537`). Pain threshold hard-coded 3 while `painLevel` option controls only treatment (`:1569`, `:1598`), so pain level 4 without pills rests with no timeout. `restAt >= resumeAt` is never validated (thrash). `state.sets` counts queued, not completed. `homeSquare` never re-anchored. Only `Base.Pills` recognised; no drinking of water at all. `findItem` for floor items depends on `getContainer()` of world items (see section 11). `isTooTired` dereferences `ISFitnessUI.enduranceLevelThreshold` unguarded (`:134`). AUTO tick state and options are global, shared across split-screen players. `ISTimedActionQueue.shouldResetGameSpeed` forced false and not restored (`:246`). Wraps vanilla `ISFitnessUI` methods globally; NeatUI compat reads private fields.
- Left behind: player may still sit on furniture/ground; borrowed items returned by queued transfers (lost if the queue is cleared); re-equip only taken from first set (`:623-637`); summary card shows only Strength/Fitness XP and counts queued sets.

## 5. Medical and hygiene

### Medicine (`AutoAll_Medicine.lua`, 1177 lines) (reader)
- Entry: appended to `ISHealthPanel.doBodyPartContextMenu` (`:1111-1175`), own panel only (`:1080`), greyed with tooltip when nothing to treat.
- Survey (`:420-443`): parts passing vanilla `isInjured` and not bandaged, ranked bullet, glass, burn, other.
- Per tick: `planNextStep` (`:507-659`) queues item fetches via `transferIfNeeded`; `runPlan` (`:664-798`) once the queue drained queues the vanilla action: `ISRemoveBullet`, `ISRemoveGlass`, `ISCleanBurn`, `ISSplint`, `ISDisinfect`, cataplasm actions, `ISApplyBandage`.
- Item choice: probe by tag/type; disinfectant needs fluid alcohol ratio >= 0.4 and > 0.15 amount (or drainable alcohol power 4.0) (`:171-216`); sterile (alcoholic) bandage preferred; splint = `Splint` or plank/branch + `RippedSheets`; poultices only three exact types.
- Options: `medDisinfect` true, `medSplint` true, `medPoultices` false (`AutoAll_Config.lua:204-210`).
- Start/stop: `allowMove = false`, stall 30 s, `expectedDamage = noNewAttack` aborts only on a NEW bite/scratch (`:892-922`); `MAX_STEPS` 200; 12 consecutive ticks without body-state change ends the job (`:836`, `:962-967`).
- Bugs: no stitching, antibiotics, painkillers; no treating others (`panel.otherPlayer` refused). `partNeedsWork` drops stitched-only/splint-only parts (`:413-416`). Disinfect is attempted once per part and flagged when queued, so a dropped action bandages undisinfected (`:772`); gated on a bandage existing (`:614`). A bullet roll failing 12 times in a row ends the job although bad luck is normal. `inInventory` uses non-recursive `containsID` (`:472`); an item in a worn bag that `transferIfNeeded` skips can stall the plan (8 ticks, `:676-693`). `ISSplint` argument order hard-coded (`:778`). Hard-coded copies of disinfectant thresholds; iodine/antiseptic items not handled.
- Left behind: consumed supplies; fetched items stay in the main inventory; wounds untreated if stopped early; no `onStop`.

### Sterilize (`AutoAll_Sterilize.lua`) (reader)
- Entry on `Base.Bandage` / `Base.RippedSheets` items: "Sterilize All Bandages/Rags" with doable/total count (`:652-690`). Dirty variants and denim/leather strips not covered.
- Runs vanilla recipes `DisinfectRag` (0.1 rubbing alcohol/vodka/whiskey) before `DisinfectBandage` (0.5 hot water) (`:64`, `:80-105`); recipe picked once per round from the first item (`:398`).
- Phases `gathering` -> `crafting` (`OnNewCraft` per item) -> `returning`. Batch via `HandcraftLogic.getPossibleCraftCount`, capped by `AA.batchSize` on a client.
- Option: `sterilReturnItems` true (`AutoAll_Config.lua:96`). `allowMove = true`, stall 30 s, 3 no-progress rounds stop, rounds 40/300.
- Bugs: supplies (alcohol, pot) are returned only in the normal finish path (`:582-586`); any other stop leaves them in the inventory. Success = `not item:getContainer()` (`:321`), so a dropped item counts as consumed; the sterilised output is never checked. `string.find` name match `:91` can match unrelated recipes.
- Left behind: borrowed supplies and unprocessed bandages in the main inventory on interrupted stops.

### Clean (`AutoAll_Clean.lua`) (reader)
- Entry: world menu on a water source; source chosen from clicked objects plus the 3x3 ring, largest fluid amount (`:89-116`); submenu with/without cleaning products; standalone wring entry. Dry source greyed.
- Collect (`:263-275`): everything in the player inventory (recursing into bags, worn items included) that `needsWashing` (dirty/bloody clothing and bags, dirty bandages/rags/strips, bloody weapons, `getItemAfterCleaning`).
- Run (`Clean.start`, `:732-771`): `luautils.walkAdjObject` to the source, then everything is queued up front: soap fetch (`gatherSoap`, Soap2 or Cleaning Liquid/Bleach container), `ISWashYourself` if `cleanSelf`, then `ISWashClothing` per item within a water budget read once (`:636-704`).
- Wring job (`startWring`, `:568-608`): per garment `ISUnequipAction`, `ISWringClothing`, re-wear (`ISWearClothing`) with verification; final redress sweep; `wringOnStop` re-wears on any stop path (`:464-471`).
- Options: `cleanSelf` true, `cleanWring` false (`AutoAll_Config.lua:89`, `:93`). No sandbox beyond the enable. `allowMove = true`; wash task has no `stallTimeout`; wring 20 s with 2 recoveries.
- Bugs: soap estimate computed before transfers land (`:661`); water budget one-shot, `ISWashYourself` is not subtracted before items so a small budget washes you and leaves every item dirty (`:664-667`); order is arbitrary, not by priority. Completion counted by `not item:getContainer()` (`:628`) with item references that go stale on a client. Only items in the player's inventory are washed; dirty items in nearby containers are skipped. Natural water (river/lake/sea) never works because `Water.amountOf` reports 0 (`AutoAll_Water.lua:37-42`), yet the header/menu text claim it does. Wring handles `Clothing` only. Same-floor search only; first world object is the anchor (`:109`). `allowMedical` filter dead (`:746`, `:862`).
- Left behind: soap stays in the main inventory; remaining items stay dirty on early stop; garments re-worn by `wringOnStop` (may be delayed by movement or combat).

### Water helper (`AutoAll_Water.lua`) (reader)
- Read-only predicates: `amountOf` (`getFluidAmount`), `isFixture`, `hasWater`, `isTainted`, `canFill`, all in `pcall`. Only the amount is used by Clean; `pcall` hides errors but not engine stack-trace spam.

## 6. Crafting and item processing

### Rip (`AutoAll_Rip.lua`) (reader)
- Recipes `RipDenimClothing`, `RipSheets`, `RipClothing` (`:93-97`). Candidates: items with a rip tag or any `Clothing`; engine decides via `recipeFor`.
- Protected: favourites (if `ripSkipFavorite`), worn, held, belt-attached, equipped. Corpse clothing is looted first (`ownedByDeadBody`, `:175-193`).
- Mixed-recipe batches per round, bounded by `getPossibleCraftCount`, `ripMax`, client batch size, carry weight; prefetch up to 6.
- Options: `ripSkipFavorite` true, `ripReturnItems` true, `ripResultsToSource` false, `ripMax` 0 (`AutoAll_Config.lua:108-115`).
- Bugs: no `onStop`, so scissors and produced strips are not returned on cancel. `ripMax` counts queued crafts, not successes (`:889`). `Rip.collect` unguarded by pcall at start (`:1205`). `MAX_UNSETTLED = 5` ticks is shorter than Dismantle's 14, risking a give-up mid-transfer on a client. `ripResultsToSource` defaults false (inconsistent with Dismantle).
- Left behind: strips in the main inventory; looted corpse clothing in the inventory.

### Dismantle (`AutoAll_Dismantle.lua`) (reader)
- Four vanilla recipes best XP first: `DismantleElectronicsDevice`, `DismantleMiscElectronics`, `DismantleElectronics`, `DismantlePowerBar` (`:100-105`). Candidates by tags CAMERA/DIGITAL/MISC_ELECTRONIC/FLASHLIGHT, `Radio`, and a few types (`:195-209`).
- Collect inventory then `getContainers`; skips broken, favourites, in-use (worn/held/attached) (`:306-323`); corpse loot up to 12 items (3 on a client).
- Phases looting, gathering (screwdriver once + batch + prefetch 6), crafting (`OnNewCraft`), returning (screwdriver, then scrap to source container).
- Options: `dismantleSkipFavorite` true, `dismantleReturnItems` true, `dismantleResultsToSource` true, `dismantleMax` 0 (`AutoAll_Config.lua:102-105`).
- Bugs: no `onStop`; screwdriver and scrap stay in inventory on cancel. `dismantleMax` counts queued, not successful, crafts. `queueCrafting` runs outside a recipe cache (`:1180`), so `recipeFor` runs per item (Rip guards this at `:523-524`). `returnResults` sends everything not in the start snapshot (including items the player picked up mid-job) to the source container (`:786-808`); Rip fixed this with `task.produced`. `MAX_UNSETTLED = 14` guess. One recipe per round, first workable item wins.
- Left behind: looted corpse items in inventory; supplies on interrupted stop.

### Open (`AutoAll_Open.lua`) (reader)
- Families by recipe name: food cans/jars (10 recipes), `OpenCarton12`, `OpenBox*`, `place_ammo_in_box`, `Place12BoxesInCarton`, preserved-food tag. Wine/beer excluded.
- Entry on any item: "Open X" and "Open all"; packing families only "all".
- Collect: inventory then `getContainers` (loot window, not a radius). Round loop plans a batch capped by `getPossibleCraftCount`, `openMax`, client batch size, carry capacity; phases gathering, crafting, `confirmPendingCrafts` (no container = consumed), returning.
- Output recovery: snapshots inventory and the starting square before/after each round; overweight drops are picked up with `ISGrabItemAction` (`:661-934`).
- Options: `openReturnItems` true, `openResultsToSource` true, `openMax` 0 (`AutoAll_Config.lua:130-132`). `allowMove = true`, stall 30 s, `MAX_UNSETTLED` 14.
- Bugs: recovery looks only at the start square (`:719`). `confirmPendingCrafts` treats "no container" as success (`:802`). `queueGathering` calls `transferIfNeeded` per item, each clearing the queue and walking (`:645`, `:651`). `returnSupplies` only on the done path (`:1345`, `:1363`). `recipeFor` substring match (`OpenCannedFood2` matches `OpenCannedFood`). Hard-coded ammo batch types (`:502-524`) skip modded ammo. No vehicle check. Slow on a client (batch size 1).
- Left behind: can opener or knife in inventory unless clean finish.

### Auto Repair (`AutoAll_Tailoring.lua:519-904`) (reader)
- Menu or garment-window button: mend clicked garment or everything in reach. Holes via `getVisual():getHole(part) > 0`; skips parts with patches and garments without `getFabricType()` (`:533-556`).
- `collectHoled` sweeps inventory then containers (`:647-704`); phase fetching moves garments to main inventory recording `cameFrom`; sewing queues `repairClothing(player, clothing, part, piece, thread, needle)` per hole with a distinct fabric instance each (`takeFabric`, `:169-215`); up to 20 re-passes (`:828`); phase returning puts garments back (`:787-798`).
- Option: `tailorFabric` 1 (any, cheapest first: sheets, denim, leather). `allowMove = true`.
- Bugs: no `onStop`, so on a user stop fetched garments stay in the main inventory. `cameFrom` keyed by item instance, stale on a client (`:724`, `:791-793`); `remainingHoles` re-reads instances (`:707-713`). Fabric fallback can put a mismatched patch (`:614-619`). Start check does not verify fabric covers all holes. `canTrain` gate hides "all" for garments that cannot be patched.
- Left behind: patches on mended holes (by design); unreturned garments on stop.

### Server repair sync (`media/lua/server/AutoAll/AutoAll_RepairSync.lua`) (reader)
- Server only (`isServer()`). Wraps `ISRepairClothing.complete` on `OnServerStarted` (`:60-69`): when a worn garment's hole fully restores, calls `syncVisuals` and `syncClothingFields` that vanilla's `Clothing.addPatch` skips after a full restore (`:1-2`).
- Weakness: `syncVisuals`/`syncClothingFields` used as globals unguarded (`:58-59`), after the original has run. Skips unequipped garments. No options.

## 7. Reading and media

### Read (`AutoAll_Read.lua`) (reader)
- Loop: queue up to 6 `ISReadABook` (`BATCH_BOOKS`), refill at 2 left (`:309-341`). Per book: `transferIfNeeded`, `ISReadABook`, then `ISCraftingUI.ReturnItemToContainer` queued right behind it when the book came from a container (`:218-241`).
- Selection `appraise` (`:65-135`): `Literature`, not `UNINTERESTING`; skill books pass `level+1 >= lvlSkillTrained`, `maxLevelTrained > level`, not fully read, ordered by level with started books first; magazines skipped if in `getAlreadyReadBook()` or all recipes known.
- Sources: inventory + loot window containers if `readNearby`.
- Options: `readSkillBooks` true, `readMagazines` true, `readNearby` true, `readReturnItems` true, `readMaxBooks` 0 (`AutoAll_Config.lua:123-127`).
- Start: refuses if `ILLITERATE`, too dark, or empty (`:343-359`). Stops: asleep, too dark, 3 no-progress, cap, nothing left.
- Bugs: duplicates tracked by full type (`keyOf`, `:187`). Return actions queued up front, so any stop clears them and leaves borrowed books in inventory. Re-appraises only at confirm time. No boredom/hunger gating.

### VHS (`AutoAll_VHS.lua`) (reader)
- Entry: tape context menu, or a button on the radio window media panel (`RWMMedia` hooks, `:1019-1105`). Finds nearest video player (media type 1) within 6 tiles (`SEARCH_RADIUS`).
- Tape counts if at least one line is unknown and teaches (skill code from a hand-written `SKILL_CODES` table `:76-95` below `LevelForMediaXPCutoff`, or an unknown `RCP` recipe); optional book-multiplier gate (`vhsBooksOnly`, `vhsBookXpThreshold`).
- State machine insert -> play -> watch -> eject (`:585-873`), driven by device state, with 20 s step timeouts and 3 retries; watch capped at 15 real minutes (`WATCH_LIMIT`); aborts if > 5 tiles away.
- Options: `vhsNearby` true, `vhsBooksOnly` false, `vhsBookXpThreshold` 100, `vhsReturnItems` true, `vhsMaxTapes` 0 (`AutoAll_Config.lua:135-145`).
- Bugs: on any non-clean stop the tape stays in the machine, fetched tapes stay in inventory, device stays on (`onTaskStop` `:705-712` only on clean finish). Tapes keyed by recording index (`getIndexForLua`, `:333-334`). `ejectedTape` takes the first new tape in inventory (`:533-547`). `SKILL_CODES` goes stale on game updates. Power loss mid-tape leaves the job in `watch` until the 15-minute cap. No sleep/hunger checks; no MP device contention.

## 8. World jobs

### Cook (`AutoAll_Cook.lua`, `AutoAll_CookUI.lua`, `AutoAll_Cookbook.lua`) (reader)
- Entry: `OnFillInventoryObjectContextMenu`, one "Auto Cook: <dish>" per `RecipeManager.getEvolvedRecipe` result (`:1364-1389`); water dishes for an empty pot with reachable water (`:1302-1317`); "Setup..." opens the plan window.
- Loop (`think`, `:1092`): wait for the pending `ISAddItemInRecipe`; verify content count grew (else "interrupted"); re-sweep containers; `pickNext`; `queueAdd` (`:816-860`: transfer ingredient and base to main inventory, then `ISAddItemInRecipe`). Ends on nothing pickable or `MAX_ITERATIONS` 30.
- Fetching: `Cook.getContainers` = loot list + every square within `cookReach` (default 2) via `isBlockedTo` hops; skips locked. Ingredients are transferred remotely; the player walks only in the water phase.
- Water phase (`fillThink`, `:998-1090`): nearest source within 4 (clean preferred), `luautils.walkAdjObject`, `ISTakeWaterAction`, 8-tick settle, 4 rounds.
- Picker: score from calories/hunger per goal (1 gain weight, 2 fill up, 3 balanced, 4 lose weight), -12 per unhappy, -6 boredom, +60 cooked, -250 per repeat of a full type, -120 per repeat of a food type, spoil-first bonus +1000 x urgency (48 h window); drops unhappy items while a pleasant one exists; spices handled separately (`:655-778`).
- Filters: not the base, `needToBeCooked`, favourites, frozen, rotten/burnt/tainted and poison each toggleable (`:527-555`).
- Options: `cookMaxIngredients` 0, `cookSameTypeMax` 2, `cookSpices` true, `cookSpiceMax` 3, `cookSkipUnhappy` true, `cookSkipRotten` true, `cookFillWater` true, `cookSkipPoison` true, `cookSkipFavorite` true, `cookReturnItems` true, `cookPriority` 1, `cookBadFromLevel` 0, `cookReach` 2 (1-8), `cookSpoilFirst` false (`AutoAll_Config.lua:61-86`). `allowMove = true`, stall 45 s.
- Return phase: borrowed leftovers returned by ID with `setAllowMissingItems(true)`, up to 5 attempts (`:926-948`, `:1123-1149`). Disorganized trait skips returns and stops immediately (`:921-924`).
- Bugs: `object:getContainer()` sees only the first container of an object (`:259`), missing stove+oven or fridge+freezer, vehicle trunks, corpses, floor. `findRecipe` falls back to any recipe producing the base (`:285`). Unreachable ingredients are only noticed when the transfer fails (`:1102-1105`). `onStop` queues returns after `AA.stop` cleared the queue (`:1182-1185`), unclear whether they survive. 30-item hard cap. No heating, no non-evolved crafting recipes, no hunger awareness. CookUI: `goalCombo.selected` uses the option value as an index (`:321`); counts never refresh while open; empty plan can start and end "done 0". Cookbook: `Zomboid/Lua/AutoAll_Cookbook.txt`, `name|recipeId|goal|maxItems|Type=n;...`, rewritten whole on every save with no backup, 200-plan cap truncates silently, no version field.
- Left behind: the dish (and the pot) in the main inventory; leftovers go home only if the return phase completes; partial dish stays partial.

### Farming (`AutoAll_Farming.lua`) (reader)
- Entry: world menu on a crop/furrow: "Tend" plus "sow <seed>" per carried seed type (`:670-707`).
- Job order (`nextJob`, `:434-515`): harvest, cure, water, sow; nearest first from the player's square. Queued per plant: `ISFarmingMenu.walkToPlant` then `ISHarvestPlantAction`, `ISCurePlantAction`, `ISWaterPlantAction`, `ISSeedActionNew`.
- Cures: mildew -> `GardeningSprayMilk`, flies -> `GardeningSprayCigarettes`, aphids -> `GardeningSprayAphids`, slugs -> `SlugRepellent` (`:66-71`).
- Water: when `waterLvl < waterNeeded + 15`, pours up to 10 uses per action; source ranked can > tainted > drinking water; refills up to 3 times at the nearest fixture (`:262-316`, `:554-565`). Respects the vanilla "Unusable in Recipes" flag (`:187-191`).
- Sow only into `plow` state furrows; never digs or fertilizes (`:32-36`).
- Options: `farmReach` 10 (2-25), `farmHarvest` true, `farmWater` true, `farmCure` true, `farmRefill` true, `farmSow` true, `farmSowSeason` true (`AutoAll_Config.lua:178-184`). `allowMove = true`, stall 45 s.
- Stops: no job left, heavy load (`isHeavilyLoaded`, `:578`), out of water.
- Bugs: `tried()` counters never reset in a job, so interrupted plants are skipped for the rest of the run and a plant needing more than 6 water rounds is abandoned (`:421-429`). Tries are spent before the walk is queued (`:529`) and return values are ignored (`:599`). Counts increment at queue time, not on success. Season checked only at menu time (`:697`). Sow uses `getFirstTypeEvalRecurse(seedName)` (`:502`). Water step uses 10-level pours, ends up to 9 short. Rain and sprinklers ignored. Heavy-load stop instead of dropping produce. `nextJob` recomputed every tick with a 51x51 sweep at max reach. Sub-options bypass `AA.addOption`.
- Left behind: harvest in inventory; watering can or spray left equipped in the primary hand (previous item not restored).

### Fishing (`AutoAll_Fishing.lua`) (reader)
- Net job: scans squares within `fishReach` for `FishingNet`, calls `ISWorldObjectContextMenu.onCheckFishingNet` when at least one in-game hour has passed (`:107-129`), re-baits with `Base.Chum` if `fishNetBait`; each net once per job.
- Rod job: drives vanilla `Fishing/FishingStates` by overriding `Fishing.Utils.getAimCoords`, `isPlayerAimOnWater`, `facePlayerToAim`, `isCastButtonPressed`, `FishingRod:isReel/isReleaseLine` (`:302-358`). Casts at most once per 4 s; reels when tension < 0.62, gives line above 0.74 (vanilla line damage above 0.8); recasts after 90 s without a bite; re-baits with `AIAttachLureAction`; stops at `fishMax` or no lure/hook.
- Options: `fishReach` 15 (3-30), `fishNetBait` true, `fishRod` true (experimental), `fishMax` 0 (`AutoAll_Config.lua:187-192`). Rod job has no `allowMove` (a move key stops it), `allowAim = true`.
- Bugs: hooks installed at `OnGameStart` and lazily; split-screen `anySession()` can cast for another player (`:337-342`). Catch counted on state entry without checking inventory. Real-time constants (90 s bite wait, 4 s cooldown) ignore fast-forward. Net marked checked before its walk is queued (`:127`). `netKey` ignores z. `findRod` accepts a broken rod in hand (`:179-189`). Spare-rod equip passes a possibly nil item (`:455-460`). No heavy-load stop; no drop-off. Hooks depend on vanilla private shapes.
- Left behind: rod equipped, fish in inventory, chum consumed.

### Fix Generator (`AutoAll_Generator.lua`) (read directly for finish/onStop)
- Entry: world menu on a generator; `genFixAll` repairs all damaged generators within `genReach` of the clicked one, nearest first (`:251-259`).
- Per generator (`think`, `:156-237`): if running and `genToggle`, walk and `ISActivateGenerator(false)` (recorded in `switchedOff`); find `ElectronicsScrap` in inventory else `Reach.findItems` radius 3 around the generator, `Reach.fetch` up to 6; walk; one `ISFixGenerator` (vanilla chains while scrap is in the main inventory); restore on finish.
- Options: `genFixAll` true, `genReach` 8, `genToggle` true, `genReturnItems` true (`AutoAll_Config.lua:169-175`). `allowMove = true`, stall 45 s, 3 idle rounds skip a generator.
- Bug (verified in code, not in game): `finish()` queues `restore` (re-activate) and `Reach.returnAll`, then calls `AA.stop` (`:148-154`), and `AA.stop` clears the queue before `onStop` (`AutoAll_Core.lua:573`). `restore` already nils `switchedOff[gen]` (`:134`) and `returnAll` already clears `task.borrowed`, so `onStop` (`:281-285`) finds nothing. Net: after a normal finish the generator stays OFF and scrap stays in the inventory. `genToggle` defaults on, so this is the default path. The same shape (queue cleanup, then `AA.stop`) is a pattern risk anywhere else.
- Other: scrap fetch searches radius 3 around the generator only; no Electrical level check; fetches up to 6 scrap though vanilla uses 1 per action.

### Haul Logs (`AutoAll_Logs.lua`) (reader)
- Entry: container object menu; takes the first non-locked container (`:70-78`). Logs per `logsKind`: 1 logs + log stacks, 2 adds planks, 3 adds firewood (`:39-44`); favourites excluded.
- Loop: one log pickup per think (nearest to destination), carry until weight limit (`getInventoryWeight + weight <= getMaxWeight`), then walk to the destination and transfer the load.
- Options: `logsReach` 10, `logsKind` 1, `logsFromContainers` false (`AutoAll_Config.lua:195-198`). Stall 45 s.
- Bugs: `deliver` checks `hasRoomFor` per item but all transfers queue before any run, so it can over-queue and loop until the stall timeout (`:128-141`, `:181-189`). Counts any matching log in the main inventory including the player's own (`:102-110`); logs in bags ignored. Capacity test ignores bag capacity. One pickup per tick. Depends on `item:getContainer()` for floor items (section 11). The destination is a held reference.
- Left behind: delivered logs in destination; undelivered load in inventory.

### Reach infrastructure (`AutoAll_Reach.lua`) (reader)
- `squaresAround(center, radius)` Chebyshev, same floor, sorted by distance; line test (`isBlockedTo`) only within 3 tiles (`:44`, `:57-77`); `findItems` order: inventory, floor world objects, container objects, deduped by item ID; default radius 3.
- `fetch` records `task.borrowed` and queues `walkNear` + transfer; `returnAll` walks and `ReturnItemToContainer` for container items, drops floor items at the player's feet (`:327-352`). Returned floor items do not return to the original square.
- Weaknesses: `fetch` returns true once queued (no confirmation); full inventory unhandled; `walkNear` ignores z/floor of the adjacent tile; Disorganized characters get no returns.

## 9. Option and sandbox surface

- Per-module enable tickbox + sandbox tri-state: cook, read, clean, sterilize, rip, repair, tailoring, mechanics, reload, dismantle, vhs, medicine, exercise, open, generator, farming, fishing, logs (`AA.MODULES`, `AutoAll_Config.lua`).
- Behavioural options per module listed in the module sections above. Shared: `stopOnMove`, `stopOnAim`, `stopOnEsc`, `stopZombie`, `ignoreNpcs`, `stopDamage`, `healthFloor`, `fastForward`, `notify`, `notifyEvery`, `showTab`.
- Sandbox options carry no numeric limits or safety overrides; a server cannot cap batch size or reach.

## 10. State left behind on a non-clean stop (summary)

- Borrowed or fetched items stay in the main inventory: Read, Medicine, Clean (soap), Sterilize, Dismantle, Rip, Open, Cook (partial), Repair (garments), VHS (tapes), Reload fill, Generator (scrap, after normal finish too).
- Equipment left changed: Reload (gun in hand, magazine ejected and never re-seated, chambered round), Farming (can or spray in hand), Fishing (rod), Mechanics (tools in bags, parts on the floor, tyres off).
- World state left changed: Generator switched off, VHS device on with tape inside, Mechanics half-installed vehicle, Tailoring patches stuck on garment, Medicine untreated or partially treated wounds, Exercise player sitting.
- Only these restore on stop: Clean wring (re-wear on stop), Generator early-stop path, Mechanics drop of carried parts.

## 11. Open questions (not verified here)

- Whether `InventoryItem:getContainer()` is non-nil for floor world items in B42; Reach `fetch` (`:294-315`), Logs, Exercise item borrowing all depend on it.
- Whether `ISTimedActionQueue.shouldResetGameSpeed` re-arms by itself after a task releases speed.
- Real per-round duration of `ISLoadBulletsInMagazine` on large magazines at various Reloading levels and speeds (determines exactly where the 15 s and 30 s timers trip).
- Whether `ISFixGenerator` gates on Electrical level in B42.
- Whether `transferIfNeeded` moves items out of worn bags (affects Medicine's `containsID` plan check).

## 12. Design implications for a safer, generic replacement

- One task runner with a mandatory cleanup phase that runs AFTER the queue clear (or a queue-clear-free stop), driven by a ledger of borrowed items, held equipment, toggled devices and changed world state; every stop path (user, ESC, zombie, damage, stall, error, death, load) must run it.
- Verify results from the world (ammo count, container, patch state, hole count), never from "queue drained" or "no container"; treat a dropped or lost item as a failure.
- Replace fixed stall timers with progress-aware ones: per-action job delta, ammo/round counters, expected duration scaled by item size and skill; make large-capacity actions legal.
- Track items by ID and re-resolve each tick (all MP-sensitive code needs this); one shared borrowed-item ledger replacing the per-module shapes.
- Make "no state change for N ticks" a per-step budget with the reason reported (which part, which tool) rather than a global stop.
- Add the missing safety stops once, centrally: hunger/thirst/fatigue thresholds, darkness, vehicle occupancy, sleep, panic, encumbrance; per-task opt-in so Mechanics-like jobs can waive them.
- One shared fetch layer: walk to the container, queue the transfer, wait for ID arrival, handle full inventory, return to the original container (and floor square) afterwards.
- Cap and batch on the server side too: sandbox options for max batch size, reach, enabled modules.
- Training modules (Reload, Tailoring, Mechanics, Exercise) should derive XP-optimal loops from vanilla XP events (e.g. load-only half cycles, empty-unload cost) and offer a resume that re-derives state from the world.
- Add a dry run and a per-job report (what was done, what was skipped and why, what is still borrowed) and write it to the UI, not just console.txt.
- Test items: large-capacity magazines, magazine-fed guns with no spare magazine, loose-round guns with and without a chamber, MP client, vehicle seat, low Reloading level, Disorganized trait, full inventory, a stop at every phase.
