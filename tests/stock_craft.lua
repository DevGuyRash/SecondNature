-- What the crafting skills assume of the installed game, read from its own recipe and item scripts: every craftRecipe parsed by
-- tests/craft_world.lua (the hand recipes and the ones kept with the stations) and read through CraftKit the way CraftRecipe objects
-- are, the XP and numbers of named recipes (each worked out from the script text quoted beside it), the loops the installed recipes
-- contain, and the one-way chains they do not. The four loops expected below were also found by a separate brute-force search over the
-- same files (every pair and triple of recipes, every repeat count to six), not by the code under test. Pass the game's media directory.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
local media = assert(arg and arg[1], "Pass the installed game media directory")
local W = assert(loadfile("tests/craft_world.lua"))()
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

local defs, items = W.scripts(media)
local T = {item = function(kind, properties) local i = properties or {}; i.kind = kind; return i end, container = function() return {items = {}} end}
local world = W.install(T, defs, items)
getTimestampMs = function() return 0 end
local CraftKit = require "SecondNature/Autopilot/CraftKit"
local Chain = require "SecondNature/Autopilot/Chain"
CraftKit.reset()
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
    for _, loop in ipairs(loops) do keys[#keys + 1] = loop.key end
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
    assert(#CraftKit.loopsFor("MetalWelding") == 5 and #CraftKit.loopsFor("Blacksmith") == 8 and #CraftKit.loopsFor("Tailoring") == 2
        and #CraftKit.loopsFor("Electricity") == 0 and #CraftKit.loopsFor("Carving") == 0)
    assert(not loops.truncated, "the search finished inside its budget")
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

print("PASS " .. passes .. " installed craft cases")
