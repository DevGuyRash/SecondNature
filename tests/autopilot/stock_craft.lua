-- What the crafting skills assume of the installed game, read from its own recipe and item scripts: every craftRecipe parsed by
-- tests/autopilot/craft_world.lua (the hand recipes and the ones kept with the stations) and read through CraftKit the way CraftRecipe objects
-- are, the XP and numbers of named recipes (each worked out from the script text quoted beside it), the loops the installed recipes
-- contain, and the one-way chains they do not. The four loops expected below were also found by a separate brute-force search over the
-- same files (every pair and triple of recipes, every repeat count to six), not by the code under test. Pass the game's media directory.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
local media = assert(arg and arg[1], "Pass the installed game media directory")
local W = assert(loadfile("tests/autopilot/craft_world.lua"))()
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

local defs, items = W.scripts(media)
local T = {item = function(kind, properties) local i = properties or {}; i.kind = kind; return i end, container = function() return {items = {}} end}
local world = W.install(T, defs, items)
getTimestampMs = function() return 0 end
local CraftKit = require "SecondNature/Autopilot/CraftKit"
local Chain = require "SecondNature/Autopilot/Chain"
local Work = require "SecondNature/Core/Runtime/Work"
-- The search for loops is a background job: run frames until it is done.
local function searchLoops()
    CraftKit.loops()
    for _ = 1, 100000 do
        if not CraftKit.loopsPending() then return end
        Work.endFrame(); Work.tick(10, 4)
    end
    error("the search for loops never finished")
end
CraftKit.reset()
searchLoops()
local kit = CraftKit.catalog()

local function shell(command)
    local pipe = io.popen(command)
    local text = pipe:read("*a")
    pipe:close()
    return text
end
local function slotOf(rec, index) return rec.slots[index] end

test("every installed craftRecipe is in the catalogue, once, read once", function()
    -- Counted by grep, not by the parser: one "craftRecipe Name" line a recipe.
    local counted = tonumber(shell('grep -rh "^[[:space:]]*craftRecipe " "' .. media .. '"/scripts/generated | wc -l'))
    assert(counted > 900 and kit.count == counted, "catalogue " .. kit.count .. " vs " .. tostring(counted))
    assert(CraftKit.catalog() == kit, "cached: the same table again")
end)

test("the XP, levels, inputs and outputs of recipes the plan builds on, as the scripts say", function()
    -- MakeMetalSheet: xpAward = MetalWelding:25, SkillRequired = MetalWelding:4, Tags = InHandCraft;Welding, inputs: item 4 [Base.SmallSheetMetal],
    -- item 2 [Base.BlowTorch], item 1 tags[base:weldingmask] mode:keep; outputs: item 1 Base.SheetMetal.
    local weld = kit.byName.MakeMetalSheet
    assert(weld.perks.MetalWelding == 25 and weld.levels.MetalWelding == 4 and weld.inHand and not weld.surface and weld.free)
    assert(#weld.slots == 3 and weld.slots[1].count == 4 and weld.slots[1].types[1] == "Base.SmallSheetMetal" and not weld.slots[1].uses)
    assert(weld.slots[2].count == 2 and weld.slots[2].uses and weld.slots[2].types[1] == "Base.BlowTorch", "two uses of the torch")
    assert(weld.slots[3].keep and #weld.slots[3].types > 0, "the mask is kept")
    assert(#weld.outputs == 1 and weld.outputs[1].type == "Base.SheetMetal" and weld.outputs[1].count == 1)
    -- MakeSmallMetalSheet: the same award and level; 1 Base.SheetMetal and 2 uses make item 4 Base.SmallSheetMetal.
    local split = kit.byName.MakeSmallMetalSheet
    assert(split.perks.MetalWelding == 25 and split.slots[1].types[1] == "Base.SheetMetal" and split.slots[2].uses and split.slots[2].count == 2
        and split.outputs[1].type == "Base.SmallSheetMetal" and split.outputs[1].count == 4)
    -- CutSmallMetalSheet: Tags = AnySurfaceCraft, no xpAward; item 1 [Base.SheetMetal], item 1 tags[base:sheetmetalsnips] mode:keep.
    local cut = kit.byName.CutSmallMetalSheet
    assert(not cut.perks.MetalWelding and cut.surface and not cut.inHand and cut.free and cut.slots[2].keep and cut.outputs[1].count == 4)
    -- CarveSmallHandlesFromPlank: time = 500, SkillRequired = Carving:1, xpAward = Carving:10, AnySurfaceCraft, 12 handles from one plank.
    local handles = kit.byName.CarveSmallHandlesFromPlank
    assert(handles.time == 500 and handles.levels.Carving == 1 and handles.perks.Carving == 10 and handles.surface and #handles.slots == 2
        and handles.slots[2].types[1] == "Base.Plank" and #handles.slots[2].types == 1 and handles.outputs[1].count == 12)
    -- CarveWoodenFork: xpAward = Carving:20, SkillRequired = Carving:2, NeedToBeLearn = true, takes [Base.SmallHandle;Base.WoodenSpoon].
    local fork = kit.byName.CarveWoodenFork
    assert(fork.perks.Carving == 20 and fork.levels.Carving == 2 and fork.slots[2].types[1] == "Base.SmallHandle" and fork.slots[2].types[2] == "Base.WoodenSpoon")
    assert(fork.recipe.def.learned == false, "learned from a magazine or at Carving 4")
    -- SewSack: xpAward = Tailoring:8 with a burlap piece, a needle (kept) and thread or twine; CarveStake pays 5.
    local sack = kit.byName.SewSack
    assert(sack.perks.Tailoring == 8 and sack.slots[1].types[1] == "Base.BurlapPiece" and sack.slots[2].keep and sack.slots[3].uses)
    assert(kit.byName.MakeStake.perks.Carving == 5 and kit.byName.MakeStake.levels.Carving == nil)
end)

test("the loops the installed recipes hold: the four stationless pairs, and with stations the forge and furnace loops where charcoal is the cost", function()
    local loops = CraftKit.loops()
    local keys = {}
    -- The loops of recipes that name what they make: a mapped recipe's variants (named Recipe@Result) are the next test's.
    for _, loop in ipairs(loops) do if not loop.key:find("@", 1, true) then keys[#keys + 1] = loop.key end end
    -- The same fourteen were found by a separate search (its own parser and balance, written in Python for 0.31.0) over every recipe in the
    -- hand, on a surface or at a station, every pair and every ring of three, each run 1 to 6 times, uses of drainables and fuel the only
    -- net cost; the four stationless ones are 0.26.0's.
    local expected = {"CutSmallMetalSheet+MakeMetalSheet", "Cut_Steel_Sheet_Into_Small_Sheets+MakeMetalSheet",
        "Drill_Steel_Chunk+ExtractSteelFromSmallItem+Forge_Ball_Peen_Hammer_Head", "Drill_Steel_Chunk+ExtractSteelFromSmallItem+Forge_Clawhammer_Head",
        "Drill_Steel_Chunk+ExtractSteelFromSmallItem+Forge_Hand_Axe_Head", "ExtractIronFromSmallerItems+Forge_Nails",
        "ExtractSteelFromLargeItem+Forge_Small_Steel_Sheet+MakeMetalSheet", "ExtractSteelFromMediumItem+Forge_Cooking_Pot+Forge_Small_Steel_Sheet",
        "ExtractSteelFromSmallItem+Forge_Small_Steel_Sheet", "Forge_Copper_Sheet+Forge_Saucepan+Scrap_Large_Copper", "MakeMetalSheet+MakeSmallMetalSheet",
        "MakeMetalSheet+Split_Steel_Sheet_Into_Small_Sheets", "ScrapSack+SewSack", "ScrapSackLarge+SewSackGunny"}
    assert(table.concat(keys, " ") == table.concat(expected, " "), table.concat(keys, " "))
    -- The nails loop: Forge_Nails (PrimitiveForge, 2 charcoal, a chunk to 10 nails, Blacksmith 20) and ExtractIronFromSmallerItems
    -- (PrimitiveFurnace, 1 charcoal, 10 nails to a chunk): one each, 3 charcoal a cycle, 20 XP.
    local byKey0 = {}
    for _, loop in ipairs(loops) do byKey0[loop.key] = loop end
    local nails = byKey0["ExtractIronFromSmallerItems+Forge_Nails"]
    assert(nails.repeats[1] == 1 and nails.repeats[2] == 1 and nails.uses == 3 and nails.xp.Blacksmith == 20, "nails loop")
    for _, kind in ipairs(nails.types) do assert(not kind:find("Charcoal", 1, true), "charcoal is the cost, not watched: " .. kind) end
    local byKey = {}
    for _, loop in ipairs(loops) do byKey[loop.key] = loop end
    -- Cut a sheet to 4 small (snips kept), weld 4 small and 2 uses of the torch to a sheet: one of each, the sheet and the small sheets
    -- come back, 2 torch uses, 25 XP from the weld.
    local cutWeld = byKey["CutSmallMetalSheet+MakeMetalSheet"]
    assert(cutWeld.repeats[1] == 1 and cutWeld.repeats[2] == 1 and cutWeld.uses == 2 and cutWeld.xp.MetalWelding == 25)
    -- Weld and split: 2 + 2 uses of the torch, 25 + 25 XP.
    local round = byKey["MakeMetalSheet+MakeSmallMetalSheet"]
    assert(round.repeats[1] == 1 and round.repeats[2] == 1 and round.uses == 4 and round.xp.MetalWelding == 50)
    -- MakeImprovisedLighter takes one of [Scotchtape;DuctTape]: Scotchtape is no drainable, so the slot may use a whole roll up, and the
    -- lighter pair is not a loop (it would eat Scotch tape); the slot is not "uses".
    assert(kit.byName.MakeImprovisedLighter.slots[3].uses == false and kit.byName.MakeImprovisedLighter.consumed["Base.Scotchtape"])
    -- Rip a sack to a burlap piece (no XP), sew it with a use of thread back to a sack (Tailoring 8); the gunny pair makes the bag from
    -- 2 burlap pieces (Tailoring 9) and ripping the large sack gives 2 back.
    local sew = byKey["ScrapSack+SewSack"]
    assert(sew.uses == 1 and sew.xp.Tailoring == 8 and sew.repeats[1] == 1 and sew.repeats[2] == 1)
    local gunny = byKey["ScrapSackLarge+SewSackGunny"]
    assert(gunny.uses == 1 and gunny.xp.Tailoring == 9 and gunny.repeats[1] == 1 and gunny.repeats[2] == 1)
    -- MetalWelding: the two stationless sheet pairs, the two steel sheet pairs and the large-steel ring; Blacksmith: the eight forge loops.
    local function plain(perk)
        local n = 0
        for _, loop in ipairs(CraftKit.loopsFor(perk)) do if not loop.key:find("@", 1, true) then n = n + 1 end end
        return n
    end
    assert(plain("MetalWelding") == 5 and plain("Blacksmith") == 8 and plain("Tailoring") == 2 and plain("Electricity") == 0 and plain("Carving") == 0)
    assert(not loops.truncated, "the search finished inside its budget")
end)

test("mapped outputs: a recipe whose itemMapper picks its result is split into one variant a result, and the coin loops and the steel bar quarters and halves loop appear", function()
    -- Forge_Coins (recipes_blacksmith_other_metals.txt): item 10 mapper:metalType, itemMapper metalType {Base.GoldCoin = Base.GoldSheet,
    -- Base.SilverCoin = Base.SilverSheet, default = Base.SilverCoin}; xpAward = Blacksmith:25; item 1 tags[base:charcoal], the hammer and the
    -- pliers or tongs kept, item 1 [Base.GoldSheet;Base.SilverSheet] mappers[metalType]. The recipe itself stays vague (a straight craft counts
    -- on nothing it makes); its variants are what a loop is made of.
    local coins = kit.byName.Forge_Coins
    assert(coins.vague and #coins.outputs == 0 and coins.mapped and coins.mapped.count == 10 and #coins.mapped.results == 2, "the recipe stays vague")
    local gold = kit.byName["Forge_Coins@Base.GoldCoin"]
    assert(gold and gold.base == "Forge_Coins" and not gold.vague and gold.recipe == coins.recipe and gold.station and gold.perks.Blacksmith == 25)
    assert(#gold.outputs == 1 and gold.outputs[1].type == "Base.GoldCoin" and gold.outputs[1].count == 10, "ten gold coins")
    assert(#gold.slots == 4 and gold.slots[4].count == 1 and #gold.slots[4].types == 1 and gold.slots[4].types[1] == "Base.GoldSheet", "the sheet slot is gold's")
    assert(gold.slots[1].fuel and gold.slots[2].keep and gold.slots[3].keep and #gold.slots[3].types == 3, "charcoal and the tools are the recipe's")
    assert(gold.consumed["Base.GoldSheet"] and not gold.consumed["Base.SilverSheet"] and gold.consumed["Base.Charcoal"], "what it uses up")
    local silver = kit.byName["Forge_Coins@Base.SilverCoin"]
    assert(silver and silver.slots[4].types[1] == "Base.SilverSheet" and #silver.slots[4].types == 1 and silver.outputs[1].type == "Base.SilverCoin")
    -- Forge_Gold_Sheet and Forge_Silver_Sheet: 1 charcoal and item 10 [Base.GoldCoin;Base.GoldScrap] make 1 sheet, no XP. One of each: 2
    -- charcoal a cycle, 25 XP, the sheet and the coins come back. A loop's first cycle is judged by the kinds the loop cycles, not the scrap.
    local byKey = {}
    for _, loop in ipairs(CraftKit.loops()) do byKey[loop.key] = loop end
    for _, row in ipairs({{"Gold", "Base.GoldCoin", "Base.GoldSheet", "Base.GoldScrap"}, {"Silver", "Base.SilverCoin", "Base.SilverSheet", "Base.SilverScrap"}}) do
        local loop = byKey["Forge_Coins@" .. row[2] .. "+Forge_" .. row[1] .. "_Sheet"]
        assert(loop, row[1] .. " coin loop")
        assert(loop.repeats[1] == 1 and loop.repeats[2] == 1 and loop.uses == 2 and loop.xp.Blacksmith == 25, row[1] .. " numbers")
        assert(#loop.types == 2 and loop.types[1] == (row[2] < row[3] and row[2] or row[3]) and loop.types[2] == (row[2] < row[3] and row[3] or row[2]),
            row[1] .. " judged by the coin and the sheet: " .. table.concat(loop.types, ","))
    end
    -- CutBar (MetalWelding 10, 1 use of the torch, item 2 mapper: SteelBarQuarter = SteelBarHalf) and Forge_Bar_Half (Blacksmith 10, 2 charcoal,
    -- item 2 [chunks and quarters] to item 1 mapper: SteelBarHalf = SteelBarQuarter): a half cut to two quarters, two quarters forged to a half.
    -- One of each: 1 torch use and 2 charcoal, the half bar comes back.
    local bars = byKey["CutBar@Base.SteelBarQuarter+Forge_Bar_Half@Base.SteelBarHalf"]
    assert(bars and bars.repeats[1] == 1 and bars.repeats[2] == 1 and bars.uses == 3 and bars.xp.Blacksmith == 10 and bars.xp.MetalWelding == 10)
    assert(#bars.types == 2 and bars.types[1] == "Base.SteelBarHalf" and bars.types[2] == "Base.SteelBarQuarter", table.concat(bars.types, ","))
    -- Every loop of a mapped recipe is made of its variants: a base recipe with a vague output is never in one.
    for _, loop in ipairs(CraftKit.loops()) do
        for _, rec in ipairs(loop.recs) do assert(not rec.vague, loop.key .. " holds the vague " .. rec.name) end
    end
    assert(not CraftKit.loops().truncated, "the search finished inside its budget")
    assert(#CraftKit.loopsFor("Blacksmith") > 8 and #kit.variants > 100)
    -- A recipe with two mapped outputs is left vague: ForgeBarIntoRod has mapper:MetalType and mapper:ScrapType.
    assert(kit.byName.ForgeBarIntoRod.vague and not kit.byName.ForgeBarIntoRod.mapped)
end)

test("a loop keeps the last-five rule on what its slots accept but it does not give back: scissors, saucepans, a mail bag", function()
    -- ExtractSteelFromSmallItem takes item 1 tags[base:smeltablesteelsmall] (scissors, saucepans, armour...); the small-sheet loop gives back
    -- Base.SmallSheetMetal only; ScrapSackLarge takes tags[base:largesack] (a mail bag among them) and SewSackGunny gives back a gunny sack.
    local seen = {steel = 0, sack = 0}
    for _, loop in ipairs(CraftKit.loops()) do
        for _, rec in ipairs(loop.recs) do
            local consumed = CraftKit.loopConsumed(rec, loop)
            if rec.name == "ExtractSteelFromSmallItem" then
                seen.steel = seen.steel + 1
                assert(consumed["Base.Scissors"] and consumed["Base.Saucepan"], loop.key .. ": scissors and saucepans keep the rule")
                if loop.key == "ExtractSteelFromSmallItem+Forge_Small_Steel_Sheet" then
                    assert(not consumed["Base.SmallSheetMetal"], "the sheets that loop gives back do not")
                end
            elseif rec.name == "ScrapSackLarge" and loop.key == "ScrapSackLarge+SewSackGunny" then
                seen.sack = seen.sack + 1
                assert(consumed["Base.Bag_Mail"], "a mail bag keeps the rule")
                assert(not consumed[kit.byName.SewSackGunny.outputs[1].type], "the gunny sack the loop makes does not")
            end
        end
    end
    -- The small-sheet loop and the three drill rings hold the steel slot; the gunny loop the sack slot.
    assert(seen.steel >= 4 and seen.sack == 1, "loops seen: steel " .. seen.steel .. " sack " .. seen.sack)
end)

test("one-way chains are rejected: Knapping's nodule to long blade to blade has no way back to a nodule", function()
    -- MakeLongStoneBlade: item 1 [Base.FlintNodule] -> Base.StoneBladeLong (70 XP). RemakeLongStoneBlade: Base.StoneBladeLong -> Base.StoneBlade.
    local make, remake = kit.byName.MakeLongStoneBlade, kit.byName.RemakeLongStoneBlade
    assert(make.slots[1].types[1] == "Base.FlintNodule" and make.outputs[1].type == "Base.StoneBladeLong")
    assert(remake.slots[1].types[1] == "Base.StoneBladeLong" and remake.outputs[1].type == "Base.StoneBlade")
    -- Nothing in the scripts makes a nodule, and nothing takes a blade to make one.
    for _, rec in ipairs(kit.list) do
        for _, output in ipairs(rec.outputs) do assert(output.type ~= "Base.FlintNodule", rec.name .. " makes a nodule") end
    end
    for _, loop in ipairs(CraftKit.loops()) do assert(not loop.key:find("StoneBlade", 1, true), loop.key) end
end)

test("the XP of the plank chain over the installed recipes: handles then pipes or spoons then forks is 370, the plan's figure", function()
    local function follow(kind)
        local out = {}
        for _, rec in ipairs(kit.takers[kind] or {}) do
            local takes = 1
            for _, slot in ipairs(rec.slots) do
                if not slot.keep and not slot.uses then for _, t in ipairs(slot.types) do if t == kind then takes = slot.count end end end
            end
            out[#out + 1] = {rec = rec, takes = takes}
        end
        return out
    end
    local plank = kit.byName.CarveSmallHandlesFromPlank
    -- CarvePipe pays Carving 30 a handle, and spoon (10) then fork (20) is 30 too: 10 + 12 x 30.
    assert(kit.byName.CarvePipe.perks.Carving == 30 and kit.byName.CarveWoodenSpoon.perks.Carving == 10)
    assert(CraftKit.chainXp(plank, "Carving", 3, follow) == 370, tostring(CraftKit.chainXp(plank, "Carving", 3, follow)))
    assert(CraftKit.chainXp(plank, "Carving", 0, follow) == 10)
end)

-- The choice over the installed recipes -----------------------------------------------------------------------------------------

local function survivor(level, known)
    local list = {}
    local inventory = {items = list}
    function inventory:getItems() return W.listOf(self.items) end
    local player = {inventory = inventory, levels = {Carving = level}}
    function player:getInventory() return self.inventory end
    function player:getPerkLevel(perk) return self.levels[perk.id] or 0 end
    world.known = known or {}
    world.surface = {}
    return player
end
local function give(player, fullType, n)
    for _ = 1, n or 1 do
        local item = W.item(T, fullType)
        item.container = player.inventory
        table.insert(player.inventory.items, item)
    end
end
function instanceof() return false end
Perks = {}
for _, id in ipairs({"Carving", "Woodwork", "FlintKnapping", "MetalWelding", "Maintenance", "Tailoring", "Electricity", "Butchering", "Masonry"}) do
    Perks[id] = {id = id, getId = function() return id end}
end

test("with the installed recipes the choice follows the level and what is learned: handles and dice at 2, the fork chain from 4", function()
    local function chosen(level, known)
        local player = survivor(level, known)
        give(player, "Base.HuntingKnife")
        give(player, "Base.Plank", 8)
        CraftKit.reset()
        searchLoops()
        return CraftKit.choose({player = player, level = level, cache = {}, plan = {made = {}}, state = {loans = {}}}, "Carving")
    end
    assert(items["Base.HuntingKnife"].tags["base:sharpknife"], "the knife is a sharp knife in the item scripts")
    -- Level 2 knows no fork or pipe: a handle goes to a die (xpAward = Carving:20): 10 + 12 x 20.
    local setup = chosen(2)
    assert(setup and setup.rec.name == "CarveSmallHandlesFromPlank" and setup.xp == 250, setup and (setup.rec.name .. " " .. setup.xp) or "none")
    -- Level 4 with the fork known (AutoLearnAny = Carving:4): 10 + 12 x (10 + 20) = 370, as with pipes.
    setup = chosen(4, {CarveWoodenFork = true, CarvePipe = true})
    assert(setup and setup.rec.name == "CarveSmallHandlesFromPlank" and setup.xp == 370 and setup.units == 1, setup and tostring(setup.xp) or "none")
    -- Level 0: the handles need level 1, so a plank is only drilled: DrillPlank (recipes_survivalist.txt, Carving:1, no skill needed).
    local low = chosen(0)
    assert(low and low.rec.name == "DrillPlank" and low.xp == 1, low and (low.rec.name .. " " .. low.xp) or "none")
end)

test("Masonry has hand recipes in the stonemasonry scripts, so every row has something to train with", function()
    -- recipes_stonemasonry_i.txt: Make_Stones_from_Large_Stone is xpAward = Masonry:10 (a Large Stone to item 10 Base.Stone2, InHandCraft);
    -- Make_Stone_Block_from_Stone is xpAward = Masonry:20 with SkillRequired = Masonry:1 (AnySurfaceCraft).
    local stones = kit.byName.Make_Stones_from_Large_Stone
    assert(stones.perks.Masonry == 10 and stones.inHand and stones.slots[2].types[1] == "Base.LargeStone" and stones.outputs[1].type == "Base.Stone2"
        and stones.outputs[1].count == 10)
    local block = kit.byName.Make_Stone_Block_from_Stone
    assert(block.perks.Masonry == 20 and block.levels.Masonry == 1 and block.surface and block.outputs[1].type == "Base.StoneBlock")
    -- A Large Stone: 10, then 10 stones that each make a block for 20: the plan's "about 210".
    local function follow(kind)
        local out = {}
        for _, rec in ipairs(kit.takers[kind] or {}) do
            local takes = 1
            for _, slot in ipairs(rec.slots) do
                if not slot.keep and not slot.uses then for _, t in ipairs(slot.types) do if t == kind then takes = slot.count end end end
            end
            out[#out + 1] = {rec = rec, takes = takes}
        end
        return out
    end
    assert(CraftKit.chainXp(stones, "Masonry", 3, follow) == 210, tostring(CraftKit.chainXp(stones, "Masonry", 3, follow)))
    for _, perk in ipairs({"Masonry", "Carving", "FlintKnapping", "Woodwork", "Maintenance", "Electricity", "Butchering"}) do
        assert(CraftKit.admit(perk) == true, perk)
    end
    assert(CraftKit.admit("MetalWelding", {loopsOnly = true}) == true)
    assert(CraftKit.admit("Tailoring", {loopsOnly = true}) == true)
    -- Smithing (perk Blacksmith) is made only at stations: with no survivor to look around, it says a station is needed.
    local ok, reason = CraftKit.admit("Blacksmith")
    assert(ok == false and reason:find("made at a station", 1, true), tostring(reason))
    ok, reason = CraftKit.admit("NoSuchSkill")
    assert(ok == false and reason:find("No loaded recipe", 1, true), tostring(reason))
end)

test("station recipes over the installed scripts: forge recipes need a station and burn charcoal, the melt lights a fire and fills the glass crucible", function()
    -- Forge_Nails: Tags = PrimitiveForge (no hand or surface tag), item 2 tags[base:charcoal].
    local forge = kit.byName.Forge_Nails
    assert(forge.station and not forge.free and forge.burns and forge.fuel["Base.Charcoal"] and not forge.fire, "Forge_Nails")
    -- MeltGlass: Tags = Furnace, item 1 tags[base:startfire], item 1 tags[base:charcoal], no xpAward; makes Base.CeramicCrucibleWithGlass.
    local melt = kit.byName.MeltGlass
    assert(melt.station and melt.fire and melt.burns and next == nil, "MeltGlass")
    local makers = kit.makers["Base.CeramicCrucibleWithGlass"]
    local names = {}
    for _, rec in ipairs(makers) do names[#names + 1] = rec.name end
    table.sort(names)
    assert(table.concat(names, ",") == "MeltGlass,MeltSand", table.concat(names, ","))
    -- The crucible of glass turns back into Base.CeramicCrucibleSmall when used up (ReplaceOnDeplete), so the melt does not use it up; the
    -- broken glass and the charcoal it does. A lighter in the fire starter slot gives a use, not itself.
    assert(not melt.consumed["Base.CeramicCrucibleSmall"] and melt.consumed["Base.BrokenGlass"] and melt.consumed["Base.Charcoal"], "what the melt uses up")
    assert(not melt.consumed["Base.Lighter"], "a lighter gives uses")
    -- The glass recipes are surface crafts: MakeGlassPanel 25, MakeDrinkingGlass 45 at 2, MakeGlassJar 75 at 5.
    assert(kit.byName.MakeGlassPanel.free and kit.byName.MakeGlassPanel.perks.Glassmaking == 25)
    assert(kit.byName.MakeDrinkingGlass.levels.Glassmaking == 2 and kit.byName.MakeDrinkingGlass.perks.Glassmaking == 45)
    assert(kit.byName.MakeGlassJar.levels.Glassmaking == 5 and kit.byName.MakeGlassJar.perks.Glassmaking == 75)
    -- Pottery at the wheel: MakeCeramicCrucibleSmall, Tags = PotteryWheel, Pottery 25 at 1; the mug takes water and is not reasoned about.
    assert(kit.byName.MakeCeramicCrucibleSmall.station and kit.byName.MakeCeramicCrucibleSmall.perks.Pottery == 25)
    assert(kit.byName.MakeClayMug.skip, "the mug takes water")
end)

test("riders over the installed recipes: planks made by sawing go to Carving, stones from breaking go to Maintenance (MakeStoneHammer takes Base.Stone2)", function()
    CraftKit.perks = {carpentry = "Woodwork", carving = "Carving", knapping = "FlintKnapping", masonry = "Masonry", maintenance = "Maintenance"}
    local function riders(plan)
        local found = {}
        for _, rider in ipairs(Chain.riders(plan)) do found[rider.id] = rider.producer end
        return found
    end
    local planks = riders({entries = {{id = "carpentry"}}, made = {["Base.Plank"] = 3}, madeBy = {["Base.Plank"] = "carpentry"}})
    assert(planks.carving == "carpentry", "planks go to the handle recipe")
    local stones = riders({entries = {{id = "masonry"}}, made = {["Base.Stone2"] = 10}, madeBy = {["Base.Stone2"] = "masonry"}})
    assert(stones.maintenance == "masonry" and stones.carving == nil, "stones go to the stone hammer")
    assert(#Chain.riders({entries = {{id = "masonry"}}, made = {}}) == 0, "nothing made, nothing to ride on")
end)

-- The lead-in over the installed recipes ------------------------------------------------------------------------------------------

-- A forge that makes the two coin-loop recipes, in reach, in place of Stations (which looks at the iso world).
local forge = {title = "Primitive Forge", bench = {makes = {Forge_Coins = true, Forge_Gold_Sheet = true, Forge_Silver_Sheet = true, Forge_Bar_Half = true}},
    object = {}}
local realStations = package.loaded["SecondNature/Autopilot/Stations"]
local standIn = {near = function() return {forge} end, reach = function() return true end, claim = function() return true end,
    release = function() end, distance = function() return 0 end,
    pick = function(list, name) for _, station in ipairs(list) do if station.bench.makes[name] then return station end end end}
for _, id in ipairs({"Blacksmith"}) do Perks[id] = {id = id, getId = function() return id end} end
local function smith(options)
    options = options or {}
    local player = survivor(0)
    player.levels.Blacksmith = 1
    world.inReach = function() return true end
    give(player, "Base.SmithingHammer")
    give(player, "Base.Tongs")
    give(player, "Base.Charcoal", options.charcoal or 9)
    return player
end
local function have(player, fullType)
    local n = 0
    for _, item in ipairs(player.inventory.items) do if item.fullType == fullType then n = n + 1 end end
    return n
end
local function take(player, fullType, n)
    for index = #player.inventory.items, 1, -1 do
        if n > 0 and player.inventory.items[index].fullType == fullType then table.remove(player.inventory.items, index); n = n - 1 end
    end
end
-- The loops' choice now (a skill that trains from loops only), for a plan that has made `made` (full type -> count).
-- A plan that has run `loops` (key -> {count, ran, verified}) is part way through them.
local optIn = false
local realOptions = package.loaded["SecondNature/Autopilot/Options"]
local function pick(player, made, loops, all)
    CraftKit.reset()
    searchLoops()
    package.loaded["SecondNature/Autopilot/Stations"] = standIn
    package.loaded["SecondNature/Autopilot/Options"] = {craftKeepsakes = function() return optIn end, awayMs = function() return math.huge end}
    local ok, setup, why = pcall(CraftKit.choose, {player = player, level = 1, cache = {}, plan = {made = made or {}, loops = loops}, state = {loans = {}}},
        "Blacksmith", {loopsOnly = not all})
    package.loaded["SecondNature/Autopilot/Stations"], package.loaded["SecondNature/Autopilot/Options"] = realStations, realOptions
    optIn = false
    assert(ok, setup)
    return setup, why
end

test("lead-in: gold scrap becomes the sheet the coin loop begins with; the loop then runs on the sheet, never on the scrap", function()
    -- 17 scrap, 12 charcoal, the hammer and tongs. Forge_Coins wants a gold sheet and the survivor has none; Forge_Gold_Sheet makes one from
    -- item 10 [Base.GoldCoin;Base.GoldScrap]. The last five scrap stay (17 - 10 = 7), so ten may go: one lead-in craft.
    local player = smith({charcoal = 12})
    give(player, "Base.GoldScrap", 17)
    local setup = pick(player)
    assert(setup and setup.rec.name == "Forge_Gold_Sheet" and setup.loop == nil and setup.lead and setup.lead.key == "Forge_Coins@Base.GoldCoin+Forge_Gold_Sheet",
        setup and (setup.rec.name .. " " .. tostring(setup.loop and setup.loop.key)) or tostring(select(2, pick(player))))
    assert(setup.walk == nil and setup.label:find("to start the", 1, true), setup.label)
    -- The craft takes ten scrap and a charcoal (by hand): 7 scrap, 8 charcoal, one sheet.
    take(player, "Base.GoldScrap", 10)
    take(player, "Base.Charcoal", 1)
    give(player, "Base.GoldSheet")
    -- 11 charcoal: 6 beyond the last five cover the cycle's 2. Now the loop begins, on the sheet.
    setup = pick(player)
    assert(setup and setup.rec.name == "Forge_Coins@Base.GoldCoin" and setup.loop and setup.loop.key == "Forge_Coins@Base.GoldCoin+Forge_Gold_Sheet" and not setup.lead,
        setup and setup.rec.name or "nothing")
    -- Ten coins come of it; the sheet step then takes the coins (anchored on one), not the 7 scrap lying beside them.
    take(player, "Base.GoldSheet", 1)
    give(player, "Base.GoldCoin", 10)
    take(player, "Base.Charcoal", 1)
    setup = pick(player, {["Base.GoldCoin"] = 10})
    assert(setup and setup.rec.name == "Forge_Gold_Sheet" and setup.loop, tostring(select(2, pick(player))))
    local anchor = setup.crafts[1].anchor
    assert(anchor:getFullType() == "Base.GoldCoin", "the loop's step starts from the coin, not the scrap: " .. anchor:getFullType())
end)

test("lead-in: the last five scrap stay, and a favourite or held piece is never feedstock", function()
    -- 14 scrap: ten may go only with five left, and 14 - 10 = 4.
    local player = smith()
    give(player, "Base.GoldScrap", 14)
    local setup, why = pick(player)
    assert(setup == nil and why:find("needs 10 GoldCoin of one kind (or 15 GoldScrap to start)", 1, true), "no lead-in with 14 scrap: " .. tostring(why))
    -- 15 is enough...
    give(player, "Base.GoldScrap", 1)
    assert(pick(player) ~= nil, "15 scrap")
    -- ...but not when 3 are favourites and 2 are held: 10 are free, and ten more than the last five are needed (the five kept are of the
    -- free ones as well as the rest: carried 15, 15 - 10 = 5 stays, yet the ten must all be unprotected).
    local guarded = smith()
    give(guarded, "Base.GoldScrap", 15)
    local n = 0
    for _, item in ipairs(guarded.inventory.items) do
        if item.fullType == "Base.GoldScrap" then
            n = n + 1
            if n <= 3 then item.favorite = true elseif n <= 6 then item.held = true end
        end
    end
    setup = pick(guarded)
    assert(setup == nil, "9 free scrap are not ten: " .. tostring(setup and setup.rec.name))
    -- With the tongs a favourite the forge cannot be used either.
    local tongs = smith()
    give(tongs, "Base.GoldScrap", 17)
    for _, item in ipairs(tongs.inventory.items) do if item.fullType == "Base.Tongs" then item.favorite = true end end
    assert(pick(tongs) == nil, "a favourite tool is not used")
end)

test("lead-in: jewellery becomes scrap and the scrap a sheet, a few steps deep, before the coin loop", function()
    -- Scrap_Gold_Jewellery (AnySurfaceCraft): item 1 tags[base:tinygoldscrap] and pliers kept, item 1 Base.GoldScrap. Fifteen rings: ten may go
    -- (the last five stay), which make the ten scrap one Forge_Gold_Sheet takes; the scrap the plan made is its own to use up.
    local player = smith()
    give(player, "Base.Pliers")
    give(player, "Base.BellyButton_RingGold", 15)
    local made = {}
    -- Rings are jewellery, a keepsake: a loop's lead-in uses them up only when the player allows it.
    assert(pick(player) == nil, "a ring is not material")
    for turn = 1, 10 do
        optIn = true
        local setup = pick(player, made)
        assert(setup and setup.rec.name == "Scrap_Gold_Jewellery" and setup.lead and not setup.loop,
            "turn " .. turn .. ": " .. (setup and setup.rec.name or "nothing"))
        take(player, "Base.BellyButton_RingGold", 1)
        give(player, "Base.GoldScrap")
        made["Base.GoldScrap"] = (made["Base.GoldScrap"] or 0) + 1
    end
    assert(have(player, "Base.BellyButton_RingGold") == 5 and have(player, "Base.GoldScrap") == 10, "five rings kept, ten scrap made")
    optIn = true
    local setup = pick(player, made)
    assert(setup and setup.rec.name == "Forge_Gold_Sheet" and setup.lead, setup and setup.rec.name or "nothing")
    take(player, "Base.GoldScrap", 10)
    take(player, "Base.Charcoal", 1)
    give(player, "Base.GoldSheet")
    made["Base.GoldScrap"] = 0
    optIn = true
    setup = pick(player, made)
    assert(setup and setup.rec.name == "Forge_Coins@Base.GoldCoin" and setup.loop, setup and setup.rec.name or "nothing")
    -- Not with ten rings: only five may go.
    local few = smith()
    give(few, "Base.Pliers")
    give(few, "Base.BellyButton_RingGold", 10)
    optIn = true
    assert(pick(few) == nil, "ten rings leave the last five: five scrap cannot be a sheet")
end)

test("lead-in: the row says what the lead-in still lacks, and what the loop lacks when the feedstock is short", function()
    -- Rings and charcoal but no tool to scrap them (item 1 of the saws and pliers, kept): the lead-in lacks the tool, and the row says so.
    local player = smith()
    give(player, "Base.BellyButton_RingGold", 15)
    optIn = true
    local setup, why = pick(player)
    assert(setup == nil and why:find("needs", 1, true) and why:find("SmallSaw", 1, true), tostring(why))
    -- Smithing keeps its straight crafts (no loopsOnly): the row says the same, and the scrap it would take: ten and the last five.
    local smithing = smith()
    give(smithing, "Base.GoldScrap", 14)
    setup, why = pick(smithing, nil, nil, true)
    assert(setup == nil and why:find("15 GoldScrap", 1, true), tostring(why))
    -- With the pliers the same rings are a lead-in: nothing is said to be lacking.
    give(player, "Base.Pliers")
    optIn = true
    assert(pick(player) ~= nil)
end)

test("a cycle under way keeps its materials: the coin loop does not take the sheet a gold cup loop has just made", function()
    -- The cup loop (Scrap_Gold_Object: a cup to ten scrap; Forge_Gold_Sheet: ten scrap to a sheet; Forge_Cup: a sheet to a cup), one of each a cycle,
    -- has scrapped the cup and forged the sheet: Forge_Cup is next. The coin loop (Forge_Coins on that very sheet) is as good a loop by its
    -- cost, and first by name, but the cycle under way goes on.
    local cupLoop = "Forge_Cup@Base.GoldCup+Forge_Gold_Sheet+Scrap_Gold_Object"
    local player = smith({charcoal = 12})
    player.levels.Blacksmith = 3
    world.known.Forge_Cup = true
    forge.bench.makes.Forge_Cup = true
    give(player, "Base.GoldSheet")
    local loops = {[cupLoop] = {count = 2, verified = true, base = {}, ran = {Scrap_Gold_Object = 1, Forge_Gold_Sheet = 1}}}
    local setup = pick(player, {["Base.GoldSheet"] = 1}, loops)
    assert(setup and setup.loop and setup.loop.key == cupLoop and setup.rec.name == "Forge_Cup@Base.GoldCup", setup and (setup.rec.name .. " " .. tostring(setup.loop and setup.loop.key)) or "nothing")
    -- Between cycles (every step has run as often as the others) the coin loop is free to begin on the sheet.
    loops[cupLoop].ran = {Scrap_Gold_Object = 1, Forge_Gold_Sheet = 1, ["Forge_Cup@Base.GoldCup"] = 1}
    setup = pick(player, {["Base.GoldSheet"] = 1}, loops)
    assert(setup and setup.loop and setup.loop.key == "Forge_Coins@Base.GoldCoin+Forge_Gold_Sheet", setup and setup.rec.name or "nothing")
    forge.bench.makes.Forge_Cup = nil
end)

test("a loop never gives back what its own steps keep: the tongs loop is not a loop, and no loop makes a tool its own steps keep", function()
    -- ExtractIronFromMediumItem takes item 1 tags[base:smeltableironmedium] (Base.Tongs among them) mode:destroy, and Forge_Tongs makes Base.Tongs
    -- while Forge_Bar_Quarter_From_Chunk keeps item 1 tags[base:tongs]: a loop of them would smelt the tongs it works with.
    local byKey = {}
    for _, loop in ipairs(CraftKit.loops()) do byKey[loop.key] = loop end
    assert(not byKey["ExtractIronFromMediumItem+Forge_Bar_Quarter_From_Chunk@Base.IronBarQuarter+Forge_Tongs"], "the tongs loop")
    for _, loop in ipairs(CraftKit.loops()) do
        local kept = {}
        for _, rec in ipairs(loop.recs) do for kind in pairs(rec.tools) do kept[kind] = true end end
        for _, rec in ipairs(loop.recs) do
            for _, output in ipairs(rec.outputs) do assert(not kept[output.type], loop.key .. " makes the tool " .. output.type) end
        end
    end
end)

test("bar loops with weighted inputs: two halves are the four of a bar, and a quarter the default result of its half", function()
    -- Forge_Bar: item 4 charcoal, item 4 [Base.IronChunk;Base.SteelChunk;Base.IronBarQuarter;Base.SteelBarQuarter;2:Base.IronBarHalf;2:Base.SteelBarHalf]
    -- mappers[metalType]: four chunks or quarters, or two halves, make a bar; itemMapper metalType names IronBar three times (chunk, quarter, half).
    local bar = kit.byName["Forge_Bar@Base.IronBar"]
    assert(bar and bar.slots[2].count == 4 and bar.slots[2].per["Base.IronBarHalf"] == 2 and #bar.slots[2].types == 3 and bar.outputs[1].type == "Base.IronBar",
        "iron bar: chunks, quarters and halves")
    assert(CraftKit.takes(bar.slots[2], "Base.IronBarHalf") == 2 and CraftKit.takes(bar.slots[2], "Base.IronChunk") == 4)
    -- Cut_Iron_Bar_Halves (bar to 2 halves, no XP) and Forge_Bar (2 halves and 4 charcoal to a bar, Blacksmith 10): one of each, 4 charcoal.
    local byKey = {}
    for _, loop in ipairs(CraftKit.loops()) do byKey[loop.key] = loop end
    local halves = byKey["Cut_Iron_Bar_Halves@Base.IronBarHalf+Forge_Bar@Base.IronBar"]
    assert(halves and halves.repeats[1] == 1 and halves.repeats[2] == 1 and halves.uses == 4 and halves.xp.Blacksmith == 10, "halves loop")
    -- Cut_Iron_Bar_Quarters (a half to 2 quarters: IronBarQuarter = IronBarHalf, default IronBarQuarter) and Forge_Bar_Half (2 charcoal and 2 chunks or
    -- quarters to a half; the iron half is the default result, so quarters make it): one of each, 2 charcoal.
    local half = kit.byName["Forge_Bar_Half@Base.IronBarHalf"]
    assert(#half.slots[2].types == 2 and half.slots[2].types[1] == "Base.IronChunk" and half.slots[2].types[2] == "Base.IronBarQuarter", "chunks, and quarters by the default")
    local quarters = byKey["Cut_Iron_Bar_Quarters@Base.IronBarQuarter+Forge_Bar_Half@Base.IronBarHalf"]
    assert(quarters and quarters.repeats[1] == 1 and quarters.repeats[2] == 1 and quarters.uses == 2 and quarters.xp.Blacksmith == 10, "quarters loop")
    -- The steel half has two lines (chunk and quarter): both are inputs.
    local steel = kit.byName["Forge_Bar_Half@Base.SteelBarHalf"]
    assert(#steel.slots[2].types == 2 and steel.slots[2].types[1] == "Base.SteelChunk" and steel.slots[2].types[2] == "Base.SteelBarQuarter")
    -- What the balance takes for each slot: the halves the first step makes, the bar the second makes.
    assert(halves.picks[1][1] == "Base.IronBar" and halves.picks[2][2] == "Base.IronBarHalf", "picks")
end)

test("a loop step supplies the inputs the balance chose: the quarters, never the chunks that lie first", function()
    -- CutBar (half to 2 quarters, MetalWelding 1, a torch and a welding mask) and Forge_Bar_Half (2 charcoal, 2 chunks or quarters to a half): the steel
    -- loop. 5 chunks lie in the pack before the 2 quarters; the game would fill the furnace's slot from the chunks.
    local player = smith({charcoal = 9})
    player.levels.MetalWelding = 1
    give(player, "Base.BlowTorch")
    for _, item in ipairs(player.inventory.items) do if item.fullType == "Base.BlowTorch" then item.uses, item.kind = 20, "DrainableComboItem" end end
    give(player, "Base.WeldingMask")
    give(player, "Base.SteelBarHalf")
    give(player, "Base.SteelChunk", 5)
    give(player, "Base.SteelBarQuarter", 2)
    local loops = {}
    local setup = pick(player, {["Base.SteelBarHalf"] = 1}, loops)
    assert(setup and setup.loop and setup.loop.key == "CutBar@Base.SteelBarQuarter+Forge_Bar_Half@Base.SteelBarHalf" and setup.rec.name == "Forge_Bar_Half@Base.SteelBarHalf",
        setup and setup.rec.name or "nothing")
    local _, inputs = setup.crafts[1].make(player, {player.inventory})
    local kinds = {}
    for _, input in ipairs(inputs or {}) do kinds[input:getFullType()] = (kinds[input:getFullType()] or 0) + 1 end
    assert(kinds["Base.SteelBarQuarter"] == 2 and not kinds["Base.SteelChunk"], "the two quarters, no chunk")
end)

test("loops and lead-ins leave tools, cookware and keepsakes alone unless the player allows it", function()
    -- A gold cup is cookware: Scrap_Gold_Object would scrap it (ten scrap), a loop would forge it again, but it is the survivor's own cup.
    local function cupOwner()
        local player = smith({charcoal = 12})
        player.levels.Blacksmith = 3
        world.known.Forge_Cup = true
        give(player, "Base.GoldCup")
        give(player, "Base.Saw")
        return player
    end
    forge.bench.makes.Forge_Cup = true
    assert(pick(cupOwner()) == nil, "the cup is not material")
    optIn = true
    local setup = pick(cupOwner())
    assert(setup and setup.rec.name == "Scrap_Gold_Object" and setup.loop and setup.loop.key == "Forge_Cup@Base.GoldCup+Forge_Gold_Sheet+Scrap_Gold_Object",
        setup and setup.rec.name or "nothing")
    -- What the plan made itself is its own: a cup the cup loop has forged is scrapped for the next cycle.
    local own = cupOwner()
    local made = {["Base.GoldCup"] = 1}
    setup = pick(own, made)
    assert(setup and setup.rec.name == "Scrap_Gold_Object", "the plan's own cup")
    forge.bench.makes.Forge_Cup = nil
    -- Every kind of what a loop takes up that is not material (a tool some recipe keeps; a category that is not Material) is a keepsake, from the scripts.
    assert(CraftKit.keepsake("Base.Tongs") and CraftKit.keepsake("Base.SmallPunchSet") and CraftKit.keepsake("Base.GoldCup") and CraftKit.keepsake("Base.BellyButton_RingGold")
        and CraftKit.keepsake("Base.EmptySandbag"), "tools, cookware, jewellery, containers")
    assert(not CraftKit.keepsake("Base.GoldScrap") and not CraftKit.keepsake("Base.IronChunk") and not CraftKit.keepsake("Base.SteelBar") and not CraftKit.keepsake("Base.GoldSheet"),
        "metal is material")
end)

test("a lead-in runs only when its fuel and a whole first cycle's are there: 15 scrap and 7 charcoal begin nothing, 8 do", function()
    -- The lead-in burns 1 charcoal, the cycle 2 (a coin forge, a sheet forge), and the last 5 stay: 8.
    local short = smith({charcoal = 7})
    give(short, "Base.GoldScrap", 15)
    assert(pick(short) == nil, "7 charcoal")
    local enough = smith({charcoal = 8})
    give(enough, "Base.GoldScrap", 15)
    local setup = pick(enough)
    assert(setup and setup.lead and setup.rec.name == "Forge_Gold_Sheet", setup and setup.rec.name or "nothing")
end)

test("a lead-in never melts the coins the loop would use: five coins are not made into scrap", function()
    -- Scrap_Smallest_Gold_Object makes 1 scrap of a gold coin (a keepsake the player has allowed): the scrap would be for the very slot the coins are counted for.
    local player = smith({charcoal = 12})
    give(player, "Base.GoldCoin", 5)
    give(player, "Base.Saw")
    optIn = true
    local setup, why = pick(player)
    assert(setup == nil, setup and setup.rec.name or "")
end)

print("PASS " .. passes .. " installed craft cases")
