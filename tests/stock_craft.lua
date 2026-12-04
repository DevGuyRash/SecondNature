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
local world = W.install(T, defs)
getTimestampMs = function() return 0 end
local CraftKit = require "AutoMindful/CraftKit"
local Chain = require "AutoMindful/Chain"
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

test("the loops the installed recipes hold: two metal sheet pairs and two sack pairs, nothing else", function()
    local loops = CraftKit.loops()
    local keys = {}
    for _, loop in ipairs(loops) do keys[#keys + 1] = loop.key end
    assert(table.concat(keys, " ") == "CutSmallMetalSheet+MakeMetalSheet MakeMetalSheet+MakeSmallMetalSheet ScrapSack+SewSack ScrapSackLarge+SewSackGunny", table.concat(keys, " "))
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
    assert(#CraftKit.loopsFor("MetalWelding") == 2 and #CraftKit.loopsFor("Tailoring") == 2
        and #CraftKit.loopsFor("Electricity") == 0 and #CraftKit.loopsFor("Carving") == 0)
    assert(not loops.truncated, "the search finished inside its budget")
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
    -- A skill nothing pays XP for without a bench says so.
    local ok, reason = CraftKit.admit("Smithing")
    assert(ok == false and reason:find("workbench", 1, true), tostring(reason))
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
