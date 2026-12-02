# Skill books: game rules and Second Nature's reusable pieces

Read-only research for a "read the relevant skill books for whatever is being trained" feature.
Game install: `/home/rashino/.local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid` (paths below are relative to its `media/`).
Mod code: `/home/rashino/repos/SecondNature/mods/SecondNature/common/media/lua/client/AutoMindful/` (abbreviated `AM/`).
Java facts come from `javap -c` on `projectzomboid.jar`; anything marked inferred was not run in game.

## 1. The game's rules

### Which volume covers which levels

- Every skill has five volumes, defined in `scripts/generated/items/literature.txt` (240 literature items carry `SkillTrained`, 24 skills x 5 volumes, all with `NumLevelsTrained = 2`).
- Volume N has `LvlSkillTrained` = 1, 3, 5, 7, 9 (volumes 1 to 5) and `NumberOfPages` = 220, 260, 300, 340, 380 (e.g. `BookCarpentry1` at literature.txt:6310, `BookCarpentry5` at :6366).
- The Java `Literature.getMaxLevelTrained()` is `LvlSkillTrained + NumLevelsTrained - 1` (javap of `zombie.inventory.types.Literature`), so volumes cover the level bands 1-2, 3-4, 5-6, 7-8, 9-10.
- All numbers (level, pages, volume) come from the item script, so a mod can enumerate books generically.
- The 24 `SkillTrained` strings are: Aiming, Blacksmith, Butchering, Carpentry, Carving, Cooking, Electricity, Farming, FirstAid, Fishing, FlintKnapping, Foraging, Glassmaking, Husbandry, LongBlade, Maintenance, Masonry, Mechanics, MetalWelding, Pottery, Reloading, Tailoring, Tracking, Trapping.
- Item names do not always match the skill string (`BookElectrician*` trains `Electricity`, `BookMechanic*` trains `Mechanics`), so always read `item:getSkillTrained()` rather than parsing names.
- `SkillBook[skill].perk` (`lua/server/XpSystem/XPSystem_SkillBook.lua`) maps the string to the perk, and three differ from the string: Carpentry is `Perks.Woodwork` (:20), FirstAid is `Perks.Doctor` (:60), Foraging is `Perks.PlantScavenging` (:84).
- `SkillBook` is already used from client code in this mod (`AM/Supplies.lua:31`), so it is a reliable global; it also gives the reverse lookup (iterate `pairs(SkillBook)` to find which strings feed a `Perks.X`).
- Hidden skills (Meditation, Yoga from Zen Wellness) have no skill book; only the 24 skills above do.

### XP multiplier per volume

- `maxMultiplier1..5` per skill (XPSystem_SkillBook.lua): 3, 5, 8, 12, 16 for volumes 1 to 5.
- Aiming, Reloading and LongBlade are intentionally lower: 1.5, 2.5, 4, 6, 8 (comments at :163, :172, :181).
- The multiplier is chosen by `item:getLvlSkillTrained()` in `ISReadABook:new` (`lua/shared/TimedActions/ISReadABook.lua:491-505`).
- A multiplier is progressive while reading: every 10% of pages read adds 10% of the max (`checkMultiplier`, ISReadABook.lua:103-118), and it only ever raises the current multiplier.
- On completion `complete()` calls `addXpMultiplier(character, perk, maxMultiplier, lvlSkillTrained, maxLevelTrained)` (ISReadABook.lua:337-340), so a finished volume always sets the full multiplier.

### How long the multiplier lasts

- The multiplier is stored per perk in `IsoGameCharacter$XP.xpMapMultiplier`, a map keyed by perk with one entry `{multiplier, minLevel, maxLevel}` (javap: `addXpMultiplier` overwrites the entry).
- It is saved with the character (the XP save routine writes multiplier, minLevel, maxLevel), so it survives saving and reloading and keeps applying after the book is put down.
- Reading a second volume of the same skill replaces the entry; different skills have separate entries, so reading books for several skills at once stacks across skills but never within one skill.
- It is removed inside `AddXP` when XP crosses upward through `getTotalXpForLevel(maxLevel)` (i.e. the perk reaches the book's top level), and also when XP falls back below `getTotalXpForLevel(minLevel - 1)` (decoded from bytecode around offsets 876-962; the second case matters if Second Nature's `SkillDecay.lua` ever lowers XP).
- The multiplier scales XP gained for that perk (`AddXP` reads `getMultiplier(perk)`, bytecode offset 740; inferred to apply to all XP sources for the perk, not only a particular activity).

### Reading above or below your level

- Too hard: `lvlSkillTrained > perkLevel + 1` or the character is illiterate; the action shows "don't get it" text, resets saved pages to 0 and force-stops (ISReadABook.lua:38-49, 79-91). The context menu greys the option out with `ContextMenu_TooComplicated` (`lua/client/ISUI/ISInventoryPaneContextMenu.lua:1060-1070`) and `onLiteratureItems` filters it out (:2777-2790).
- Too easy: `getMaxLevelTrained() < perkLevel + 1` shows "know the skill / obsolete" text, resets pages and force-stops (ISReadABook.lua:50-60); the menu shows `ContextMenu_TooSimple` (ISInventoryPaneContextMenu.lua:1068-1075).
- Equivalent "useful now" test: `item:getLvlSkillTrained() <= perkLevel + 1 <= item:getMaxLevelTrained()`. At perk level 10 nothing is useful.
- Perk level L maps to volumes: L 0-1 uses vol 1, L 2-3 vol 2, L 4-5 vol 3, L 6-7 vol 4, L 8-9 vol 5. Because the band is `lvl <= L+1 <= max`, exactly one volume is useful at each level; at L = 1 and L = 3, 5, 7, 9 the volume is also still useful while its top level is next.
- Right volume rule for a mod: for each skill, pick the item whose script has `lvl <= L+1 <= maxLevel`; no hard-coded list is needed. `ISInventoryPane:isLiteratureRead` (`lua/client/ISUI/ISInventoryPane.lua:2606-2618`) uses the same obsolescence test (`getMaxLevelTrained() < perkLevel + 1`) to mark a skill book as already read.

### Reading time, pages, progress

- Time: `numPages * minutesPerPage / f` with `f = 1 / minutesPerDay / 2` (ISReadABook.lua:442-480); `minutesPerPage` is sandbox `MinutesPerPage` (default 2, ISReadABook.lua:488-489).
- Modifiers: Fast Reader x0.7, Slow Reader x1.3, reading glasses (`Glasses_Reading`) x0.9, sitting x0.9; the `ISReadABook:new(player, item, 150)` third argument is ignored (the constructor takes only `character, item`).
- Progress is kept: `getDuration` loads saved pages from the character (`character:getAlreadyReadPages(item:getFullType())`) and starts at that page (ISReadABook.lua:449-451, :140-142); `update` and `ReadAPage` write pages back to both item and character (:29-37, :415-424).
- Saved pages are keyed by item full type, not item ID, so progress is shared by every copy of the same volume and survives returning the book to its shelf.
- Progress is wiped to 0 if the book is too hard, obsolete or the reader illiterate (`checkLevel`, :120-133).
- `complete()` ends with `alreadyReadPages = numberOfPages` (:370). A fully read volume therefore reads as 100% on a later read; whether a re-read of a finished volume re-applies the multiplier instantly was not tested (unknown).
- Server/client split: in multiplayer the server drives pages via `serverStart` (`emulateAnimEvent ReadAPage`, :434-440) and `animEvent` (:390-427); `isValid` requires the book in the character's inventory by ID (:14-18).

### Conditions that stop or change reading

- Light: `character:tooDarkToRead()` makes `isValid` false (ISReadABook.lua:6-9); the context menu shows `ContextMenu_TooDark` (ISInventoryPaneContextMenu.lua:1040-1050).
- Illiterate trait: cannot read anything except picture books (ISInventoryPaneContextMenu.lua:1051-1058); for skill books this also fails mid-action (:39).
- Driving: invalid if the character is the driver and the engine runs while moving (ISReadABook.lua:10-13).
- Skill books never change boredom, unhappiness or stress; the boredom snapshot at `start()` is only taken for non-skill books (:161-166). This matters for Second Nature's reading receipt (see section 2).
- Native flow for a book not in inventory: `ISInventoryPaneContextMenu.readItem` calls `transferIfNeeded`, queues `ISReadABook:new(playerObj, item, 150)` and then `ISCraftingUI.ReturnItemToOriginalContainer` (ISInventoryPaneContextMenu.lua:2798-2806).

### VHS and radio/TV skill shows

- Skill XP from media is separate: `lua/shared/RadioCom/ISRadioInteractions.lua` maps codes (`SPR`, `CRP`, `COO`, `FRM`, `DOC`, `ELC`, `MTL`, `AIM`, `REL`, `FIS`, `TRA`, `FOR` and more, :107-131) to `doSkill`, which adds `50 * amount` XP via `addXp` (:4-20).
- It is gated by sandbox `LevelForMediaXPCutoff`: no XP once the perk level is at or above the cutoff (:7); `Rising.lua:153` and two challenges set it to 3.
- VHS items are `VHS_Retail` and `VHS_Home` (`scripts/generated/items/normal.txt:4984-5002`) played in a TV/VCR; the shows are scheduled broadcasts or recorded media (`lua/shared/RecordedMedia/recorded_media.lua`, `lua/client/RadioCom/RadioWindowModules/RWMMedia.lua`).
- They are a fixed-XP drip capped at a low level, not a multiplier, and need a powered device, so they do not fit "find an item, borrow it, read it, return it". Treat as out of scope.

## 2. Second Nature's reusable pieces

### What the mod trains and where reading already lives

- Second Nature trains hidden skills Meditation and Yoga (`AM/TrainingCycle.lua`, `AM/PracticeCare.lua`); none has a skill book, so "whatever is being trained" needs an explicit perk list from the new feature (the 24 `SkillBook` skills), not from `TrainingCycle`.
- Boredom reading already exists: `Controller.lua:3616-3632` (`wantsReading`, `Supplies.choose(player,"literature",...)`, then `supply(player,state,"literature")`); also `:2630`, `:2799`, `:3001`, `:3428`, `:4228`, `:4248`, `:4637`.
- The actual read is `ISTimedActionQueue.add(ISReadABook:new(player, item))` inside `useSupply` (`Controller.lua:1626-1629`, `useSupply` starts at :1588).
- The existing literature path deliberately excludes skill books: `readingState` returns false when `SkillBook[item:getSkillTrained()]` is set (`AM/Supplies.lua:31`), so boredom reading never picks them, and every scout/probe that uses `literatureInfo`/`eligibleLiterature` ignores them too.

### Finding items: where each location is covered

- Held (main inventory) and worn equipped bags and bags nested in them: `scanSupplies` calls `visit(inventory, true, true)` which recurses through every `InventoryContainer` in the inventory (`AM/Supplies.lua:121-186`, recursion at :183). Worn bags are inventory items, so they are included.
- `Supplies.findCareItem` is the same idea for a single predicate: depth 8, cap 2048 items, held first, then nearby containers (`AM/Supplies.lua:223-268`); it is how pain care finds a plain item with `eligible(item)` and `main:hasRoomFor`.
- Floor, adjacent containers, and nested-on-floor bags (adjacent range only): `scanSupplies` iterates `containers(player)` which is `ISInventoryPaneContextMenu.getContainers(player)` after `loot:refreshBackpacks()` (`AM/Supplies.lua:58-76`, loop at :189-197). A floor container is `container:getType()=="floor"` and each floor item must pass `reachable(player, world:getSquare())` (:147); other containers must pass `Storage.containerReachable` and `Grid.reachable` (adjacent, not through walls).
- Wider radius (nearby rooms, remembered, or unexplored containers): `Nearby.scan(player, origin, radius, force)` (`AM/Nearby.lua:56-184`, wrapper at :249) walks every square in the circle on the same floor, visits world objects, ground items (and one level of items inside a bag lying on the floor, :124-132), shelf/crate containers (:133-135), safe corpses (:154-160), and vehicle containers (:161-176), subject to `Storage.permitted` safehouse rules.
- `Nearby.find(player, kind, origin, radius, rejectedTargets, onlyWorldWater, rejectedItems)` (`AM/Nearby.lua:194-246`) returns the nearest confirmed target or, failing that, the nearest unknown container; it whitelists `kind` in `food|water|literature|pain` (:195).
- Floor-only pieces for other features that could be reused: `Fetch.floor(square, visit)` (`AM/Fetch.lua:421-442`) enumerates floor items, items in floor bags (one level), and corpse pockets; `Fetch.entry/present/square/queue` (:376, :398, :390, :407) describe, revalidate and queue a pickup (floor items use `ISGrabItemAction`, container items use `ISInventoryTransferUtil.newInventoryTransferAction`); `Grid.around(player, radius, visit, openAir)` (`AM/Grid.lua:343-362`) visits same-building squares.
- Remembered stops: `ScoutMemory.remember/choose/forget` and `Memory.supplyTarget(kind, item)` (`AM/ScoutMemory.lua:138, 215, 294, 300`) store verified storage hints per kind (4 per kind, 2 h TTL, `MAX_PER_KIND, MAX_ORIGINS, TTL_MS` at :5); the kind whitelist is `supplies = {literature, food, pain, water}` at :7, so a new kind must be added there.
- Scout/trip mechanics already generic over `kind`: `nearbyTarget` (`Controller.lua:1893`), `learnedStop` (:1799), `beginExcursion` (:2085), `tryExcursion` (:2002), unknown-container inspect stage (:4800-4840), `scoutRelief` (:1835), `arrivedHome` (:1850), `Controller.polled/comfortSupplyAvailable` (:2502-2530).

### Borrow, use, return

- `Controller.loanFor(player, state, item)` (`Controller.lua:835-845`) creates or reuses a loan via `Supplies.loan(player, item)` (`AM/Supplies.lua:732-742`), recording origin container, original item, and for floor items the square and offsets; open loans live in `state.loans`; returns nil if the item is already in the main inventory.
- Pickup: `Supplies.transfer(player, item, careLoan)` (`AM/Supplies.lua:691-709`) queues an exact transfer with guards (vehicle/corpse access, loan-origin check); `supply()` calls it inside `ownBatch(..., "collecting", ...)` (`Controller.lua:2307-2314`).
- Use: `useSupply` sets `loan.defer = true` so the loan is not returned mid-use, calls `Supplies.watchLoan` and queues the action (`Controller.lua:1588-1629`); `Supplies.finishLoan` (`AM/Supplies.lua:761-779`) closes it after use.
- Return: `returnBorrowed(player, state)` (`Controller.lua:847-875`, called at :4869 and :4877) calls `Supplies.returnAction(player, loan)` (`AM/Supplies.lua:788-845`); it drops a floor item back at its original square/offset with `ISDropWorldItemAction`, or transfers it back to the origin container, and refuses (with a notice) when the origin is unreachable, full, or the item is a favorite.
- Access rules for returning: `Supplies.careLoanAllowed(player, loan, worldAllowed)` (`AM/Supplies.lua:644-660`).
- Skill books are never consumed, so no replacement-item logic applies (`Consumables.replacements` returns nothing for a book, `AM/Consumables.lua:91`).

### Functions a "find and read the right skill book" feature should call

- Choose the volume: new, but small. For each wanted perk P, derive the skill string from `SkillBook`, read `player:getPerkLevel(P)`, and accept an item iff `instanceof(item,"Literature")`, `item:getSkillTrained()` maps to P, and `item:getLvlSkillTrained() <= L+1 and L+1 <= item:getMaxLevelTrained()`; prefer an item with partly read pages (`player:getAlreadyReadPages(item:getFullType())`) before an untouched one. Illiterate (`CharacterTrait.ILLITERATE`) and `tooDarkToRead()` must be excluded (the mod already gates dark reading at `Controller.lua:2245`).
- Eligibility predicate: add a sibling of `Supplies.eligibleLiterature` (`AM/Supplies.lua:48`) such as `Supplies.eligibleSkillBook(player, item, perks)`; do not reuse `readingState` (it rejects skill books at :31).
- Held and adjacent search: `Supplies.scan` (`AM/Supplies.lua:951`, internally `scanSupplies`) with one extra bucket, or `Supplies.findCareItem(player, eligible, includeNearby)` (:223) as a quick single-predicate lookup; add the bucket beside `result.literature` at :170-180 to inherit reachability and room checks (`canCollect`, :102).
- Wider search and unexplored containers: `Nearby.scan`/`Nearby.find` (`AM/Nearby.lua:194, 249`); add a `skillbook` bucket next to `result.literature` at :86-90 and extend the `kind` whitelist at :195; the per-entry `usable()` check goes through `Supplies.scoutProbe` (`AM/Supplies.lua:451`), whose literature branch is :497, so add a matching branch for the new kind.
- Remembered shelves: `ScoutMemory.supplyTarget(kind, item)` and `learnFacility` (`Controller.lua:1825`) after a verified read, with the kind added to `supplies` at `ScoutMemory.lua:7`.
- Borrow and return: `loanFor` (`Controller.lua:835`), `Supplies.transfer` (:691), `Supplies.watchLoan` (:743), `Supplies.finishLoan` (:761), `returnBorrowed` (`Controller.lua:847`), `Supplies.returnAction` (:788); these need no changes.
- Reading itself: `ISReadABook:new(player, item)` queued through `ownBatch` as at `Controller.lua:1626-1629`; the game decides all the rules in sections 1 above, so the mod only has to choose a valid book.
- Wiring point: `supply(player, state, kind, ...)` (`Controller.lua:2237`) and `useSupply` (:1588) are keyed on a `kind` string; the cheapest design is a new `kind = "skillbook"` that goes through the same collect, loan, read, return path, with the literature-specific branches in `Supplies.choose` (:577-587) and `useSupply` (:1626) extended to cover it.

### Limits and risks

- Receipt: the success check for reading is "boredom fell" (`Controller.lua:3891-3893`) and the learned/seen record is `Supplies.markRead` (`AM/Supplies.lua:623`, called at `Controller.lua:3924`); a skill book does not lower boredom, so the stock receipt would mark a successful read as failed. Use an XP-side receipt instead: `player:getXp():getMultiplier(perk)` rose, or `player:getAlreadyReadPages(fullType)` reached `getNumberOfPages()` (both are read directly by the game's own code).
- Partial reading: a read that is interrupted keeps pages (character-keyed by type), so returning the book and resuming later is safe; but the multiplier is only the partial `floor(percent/10) * max/10` until the book finishes.
- Radius: `Options.searchRadius()` defaults to 10, slider 2 to 30 (`AM/Options.lua:143-146, 440-442`); `Nearby.normalizedRadius` clamps to 1 to 50 (`AM/Nearby.lua:19-23`); scanning is the same floor only (`Nearby.lua:60`, `Grid.around` also requires the same building unless `openAir`).
- The whole scouting path is off unless `Options.searchNearby()` is on (`AM/Options.lua:430`); `nearbyTarget` and `beginExcursion` return nil otherwise (`Controller.lua:1895, 2087`).
- Radius scans are cached for 3000 ms (`Nearby.lua:50`, `Nearby.invalidate` at :52) and revalidated before any trip.
- Unexplored and multiplayer: a container with `not isExplored()` or an empty replicated list on a client becomes an `unknownTargets` entry, never treated as empty (`Nearby.lua:102-105`); `Nearby.find` returns it only after confirmed stock fails (:245); `Controller.yieldUnknownScout`, `scoutCooling` and `noteBlindTrip` (`Controller.lua:1871, 1930, 1942`) bound blind trips (3 trips, then 60 s doubling to 10 min). Safehouse rules (`Storage.permitted`, `AM/Storage.lua:5-9`) apply to every square and container.
- Capacity: `canCollect` requires `main:hasRoomFor` (a 1.0-weight book; `AM/Supplies.lua:102-105`); several books for several skills could crowd inventory, so borrow one at a time.
- Skill decay interplay: `AM/SkillDecay.lua` could lower XP, and the game removes a multiplier when XP drops below `getTotalXpForLevel(minLevel - 1)`; not checked how decay lowers XP (unknown).
- Level source for "trained" skills: nothing in `AM/` currently lists which of the 24 perks the user is training; the feature must define that list (setting or an observed recent-XP set).

## 3. Unknowns and smallest next checks

- Item enumeration API: use `getScriptManager():getAllItems()` (filter `getSkillTrained()` non-nil) or scan each `Literature` seen; confirm the script `Item` getters (`getLevelSkillTrained`, `getMaxLevelTrained`, `getSkillTrained`, `getNumberOfPages` exist per `javap zombie.scripting.objects.Item`).
- Whether re-reading a finished volume re-applies the full multiplier immediately: run `ISReadABook` on a completed volume in-game and watch `getXp():getMultiplier(perk)`.
- Whether `AddXP` applies the multiplier to Lua `addXp` calls from mods and from Meditation/Yoga-style hidden perks (hidden skills are out of scope here since they have no book).
