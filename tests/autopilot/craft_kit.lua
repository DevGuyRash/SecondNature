-- CraftKit and Chain, in pieces: reading a recipe the way the game's CraftRecipe reads out, finding loops among recipes (hand-built
-- graphs, with the repeat counts and costs worked out by hand), the XP of a chain, the surplus rule, the edges between skills.
-- Nothing here runs the plan; tests/autopilot/craft.lua does that, and tests/autopilot/stock_craft.lua runs these over the installed recipes.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. (package.path or "")
next = nil
local W = loadTest and loadTest("autopilot/craft_world.lua") or assert(loadfile("tests/autopilot/craft_world.lua"))()
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

-- A harness just big enough for the game objects the modules read.
local T = {item = function(kind, properties) local i = properties or {}; i.kind = kind; return i end,
    container = function() local c = {items = {}}; function c:getItems() return W.listOf(self.items) end; return c end}
local Chores = require "SecondNature/Autopilot/Chores"
local CraftKit = require "SecondNature/Autopilot/CraftKit"
local Chain = require "SecondNature/Autopilot/Chain"
local Work = require "SecondNature/Core/Runtime/Work"
-- The game's frames: the search for loops is a job of the work service, which the game ticks once a frame.
local function settle()
    for _ = 1, 10000 do
        if not CraftKit.loopsPending() then return end
        Work.tick(10, 4)
    end
    error("the search for loops never ended")
end
getTimestampMs = function() return 0 end

-- A plain recipe record, as CraftKit.read makes them: slots are {types, count, keep, uses}, outputs {type, count}.
local function rec(name, perks, slots, outputs, time)
    local r = {name = name, perks = perks or {}, levels = {}, slots = {}, outputs = {}, time = time or 100, free = true}
    for _, slot in ipairs(slots) do
        r.slots[#r.slots + 1] = {types = slot.types or {slot[1]}, count = slot.count or slot[2] or 1, keep = slot.keep or false, uses = slot.uses or false}
    end
    for _, output in ipairs(outputs) do r.outputs[#r.outputs + 1] = {type = output[1], count = output[2] or 1, chance = output.chance or 1} end
    return r
end
local function find(loops, key)
    for _, loop in ipairs(loops) do if loop.key == key then return loop end end
end
local function keys(loops)
    local list = {}
    for _, loop in ipairs(loops) do list[#list + 1] = loop.key end
    return table.concat(list, " | ")
end

-- ------------------------------------------------------------------ reading a recipe

test("a CraftRecipe reads out as plain data: XP awards, required levels, inputs with tools and uses, outputs, and whether it needs a bench", function()
    local defs = {
        {name = "Saw", title = "Saw a log", time = 300, perks = {Woodwork = 5}, levels = {Woodwork = 2}, inHand = true,
            slots = {{types = {"Base.Saw", "Base.Handsaw"}, count = 1, keep = true}, {types = {"Base.Log"}, count = 1}},
            outputs = {{type = "Base.Plank", count = 3}}},
        {name = "Weld", perks = {MetalWelding = 25, Maintenance = 2}, surface = true,
            slots = {{types = {"Base.SmallSheetMetal"}, count = 4}, {types = {"Base.BlowTorch"}, count = 2, uses = true}},
            outputs = {{type = "Base.SheetMetal"}}},
        {name = "Cook", perks = {Cooking = 5}, inHand = true, fluid = true, slots = {{types = {"Base.Pot"}}}, outputs = {{type = "Base.Soup"}}},
        {name = "Open", perks = {}, inHand = true, slots = {{types = {"Base.Can"}}}, outputs = {}, vague = true},
        {name = "Bench", perks = {Carving = 9}, slots = {{types = {"Base.Plank"}}}, outputs = {{type = "Base.Chair"}}},
    }
    W.install(T, defs)
    CraftKit.reset()
    local kit = CraftKit.catalog()
    assert(kit.count == 5 and kit.byName.Saw and kit.list[1] == kit.byName.Saw, "every recipe, once")
    local saw = kit.byName.Saw
    assert(saw.title == "Saw a log" and saw.time == 300 and saw.perks.Woodwork == 5 and saw.levels.Woodwork == 2 and saw.free and saw.inHand and not saw.surface)
    assert(#saw.slots == 2 and saw.slots[1].keep and saw.slots[1].types[2] == "Base.Handsaw" and saw.slots[2].count == 1 and not saw.slots[2].keep)
    assert(#saw.outputs == 1 and saw.outputs[1].type == "Base.Plank" and saw.outputs[1].count == 3)
    assert(saw.consumed["Base.Log"] and not saw.consumed["Base.Saw"], "the tool is kept, the log is used up")
    local weld = kit.byName.Weld
    assert(weld.perks.MetalWelding == 25 and weld.perks.Maintenance == 2 and weld.surface and weld.free)
    assert(weld.slots[2].uses and weld.slots[2].count == 2 and not weld.slots[1].uses, "the torch is two uses, not two torches")
    assert(not weld.consumed["Base.BlowTorch"] and weld.consumed["Base.SmallSheetMetal"])
    assert(kit.byName.Cook.skip, "a recipe that takes fluid is not reasoned about")
    assert(kit.byName.Open.vague and #kit.byName.Open.outputs == 0, "an output of many kinds is vague")
    assert(not kit.byName.Bench.free, "no hand or surface tag: it needs a bench")
    assert(kit.takers["Base.Log"][1] == saw and not kit.takers["Base.Plank"], "the recipes that use up a kind, benches left out")
end)

-- ------------------------------------------------------------------ mapped outputs

test("a recipe whose mapper picks its result is split into one variant a result, each with the mapped slot narrowed to every item that makes it", function()
    -- Press: item 3 [Base.IronOre;Base.SteelOre;Base.SteelIngot;Base.Junk] mappers[kind], a tool kept, item 2 mapper:kind, itemMapper kind {Base.IronBar =
    -- Base.IronOre, Base.SteelBar = Base.SteelOre, Base.SteelBar = Base.SteelIngot, default = Base.Slag}. SteelBar is named by two lines: both count
    -- (the game's own result-to-pattern lookup keeps the last). Junk is named by no line: it falls to the default, Slag.
    local defs = {
        {name = "Press", perks = {Carving = 7}, inHand = true,
            slots = {{types = {"Base.IronOre", "Base.SteelOre", "Base.SteelIngot", "Base.Junk"}, count = 3,
                line = "item 3 [Base.IronOre;Base.SteelOre;Base.SteelIngot;Base.Junk] mappers[kind],"},
                {types = {"Base.Tongs"}, keep = true}},
            outputMapper = {count = 2, default = "Base.Slag", entrees = {{result = "Base.IronBar", pattern = {"Base.IronOre"}},
                {result = "Base.SteelBar", pattern = {"Base.SteelOre"}}, {result = "Base.SteelBar", pattern = {"Base.SteelIngot"}}}}},
        -- A vague output with no mapper: not split.
        {name = "Twice", perks = {}, inHand = true, slots = {{types = {"Base.A"}}}, vague = true},
    }
    W.install(T, defs)
    CraftKit.reset()
    local kit = CraftKit.catalog()
    local press = kit.byName.Press
    assert(press.vague and #press.outputs == 0 and press.mapped.count == 2 and #press.mapped.results == 3, "the recipe itself stays vague")
    assert(#kit.variants == 3 and kit.variants[1].name == "Press@Base.IronBar" and kit.variants[2].name == "Press@Base.SteelBar"
        and kit.variants[3].name == "Press@Base.Slag", "one a result, in the script's order, the default last")
    local iron = kit.byName["Press@Base.IronBar"]
    assert(iron.base == "Press" and not iron.vague and iron.recipe == press.recipe and iron.perks.Carving == 7 and iron.free)
    assert(#iron.outputs == 1 and iron.outputs[1].type == "Base.IronBar" and iron.outputs[1].count == 2 and iron.outputs[1].chance == 1)
    assert(#iron.slots[1].types == 1 and iron.slots[1].types[1] == "Base.IronOre" and iron.slots[1].count == 3 and iron.slots[2].keep)
    assert(iron.consumed["Base.IronOre"] and not iron.consumed["Base.SteelOre"] and not iron.consumed["Base.Junk"] and iron.tools["Base.Tongs"])
    local steel = kit.byName["Press@Base.SteelBar"]
    assert(#steel.slots[1].types == 2 and steel.slots[1].types[1] == "Base.SteelOre" and steel.slots[1].types[2] == "Base.SteelIngot", "both lines")
    local slag = kit.byName["Press@Base.Slag"]
    assert(#slag.slots[1].types == 1 and slag.slots[1].types[1] == "Base.Junk", "what no line names resolves through the default")
    assert(#press.slots[1].types == 4, "the recipe's own slot is whole")
    assert(kit.sources["Base.IronBar"][1] == iron and kit.sources["Base.Slag"][1] == slag)
    assert(not kit.byName.Twice.mapped and #kit.variants == 3, "a recipe with a vague output of no mapper is not split")
end)

test("loops are made of variants, and a loop's first cycle is judged by what it cycles, not by feedstock a slot also takes", function()
    -- Mint: 1 [Base.Bar] and a charcoal -> 4 coins by the mapper (Base.Coin = Base.Bar). Smelt: 4 [Base.Coin;Base.Scrap] and a charcoal -> 1 bar.
    -- One of each, two charcoal; the coin and the bar come back, the scrap is a way in that nothing gives back.
    local defs = {
        {name = "Mint", perks = {Blacksmith = 25}, inHand = true,
            slots = {{types = {"Base.Charcoal"}, line = "item 1 tags[base:charcoal],"},
                {types = {"Base.Bar", "Base.Rod"}, line = "item 1 [Base.Bar;Base.Rod] mappers[m],"}},
            outputMapper = {count = 4, default = "Base.Coin", entrees = {{result = "Base.Coin", pattern = {"Base.Bar"}}, {result = "Base.Disc", pattern = {"Base.Rod"}}}}},
        {name = "Smelt", perks = {}, inHand = true, slots = {{types = {"Base.Charcoal"}, line = "item 1 tags[base:charcoal],"},
            {types = {"Base.Coin", "Base.Scrap"}, count = 4}}, outputs = {{type = "Base.Bar"}}},
    }
    W.install(T, defs)
    CraftKit.reset()
    CraftKit.loops(); settle()
    local loops = CraftKit.loops()
    assert(#loops == 1 and loops[1].key == "Mint@Base.Coin+Smelt", keys(loops))
    local loop = loops[1]
    assert(loop.repeats[1] == 1 and loop.repeats[2] == 1 and loop.uses == 2 and loop.xp.Blacksmith == 25, "one of each, two charcoal, 25 XP")
    assert(table.concat(loop.types, ",") == "Base.Bar,Base.Coin", "judged by the bar and the coin: " .. table.concat(loop.types, ","))
    -- The disc has nothing that takes it: its variant is no part of a loop.
    assert(CraftKit.catalog().byName["Mint@Base.Disc"] and not find(loops, "Mint@Base.Disc+Smelt"))
end)

-- ------------------------------------------------------------------ loops

test("two recipes that give each other's inputs back are a loop, one cycle each", function()
    -- A: 1 x -> 2 y; B: 2 y -> 1 x. One of each: 1 x and 2 y made, 1 x and 2 y used.
    local a = rec("A", {Carving = 10}, {{"x"}}, {{"y", 2}})
    local b = rec("B", {}, {{"y", 2}}, {{"x"}})
    local loops = CraftKit.cycles({a, b})
    assert(#loops == 1 and loops[1].key == "A+B" and loops[1].repeats[1] == 1 and loops[1].repeats[2] == 1 and loops[1].uses == 0, keys(loops))
    assert(loops[1].xp.Carving == 10 and loops[1].ms == (100 + 100) * CraftKit.msPerTime, "XP of a cycle and its time")
end)

-- #264: finding the loops of a big recipe list may not take a frame, nor stop when nobody asks. 750 pairs "A<n> x<n> -> y<n>, B<n> y<n> -> x<n>"
-- are 750 loops among 1500 recipes. The search is a background job of the work service (Core/Runtime/Work), 4 ms a tick of its own clock;
-- here every read of the clock takes 1 ms, so a frame costs the 4 ms of the slice and the reads the service makes around it (measured: 8,
-- and 10 in the frame that ends the job and logs it): 10 at most, against the 78 the three callers of the old search spent between them.
-- A caller that asks takes only its own look at the clock: the search was started and nothing ran.
local function pairsOf(count)
    local recs = {}
    for n = 1, count do
        recs[#recs + 1] = rec("A" .. n, {Carving = 10}, {{"x" .. n}}, {{"y" .. n}})
        recs[#recs + 1] = rec("B" .. n, {}, {{"y" .. n}}, {{"x" .. n}})
    end
    return recs
end
test("the search for loops takes one small slice a frame however many ask in it, goes on by itself every frame, and ends with the same loops as one go", function()
    local recs = pairsOf(750)
    local whole = CraftKit.cycles(recs)
    assert(#whole == 750, #whole)
    local clock = 0
    getTimestampMs = function() clock = clock + 1; return clock end
    local catalog, cycles = CraftKit.catalog, CraftKit.cycles
    CraftKit.catalog = function() return {list = recs, variants = {}} end
    local calls = 0
    CraftKit.cycles = function(...) calls = calls + 1; return cycles(...) end
    CraftKit.reset()
    local frames, quiet = 0, 0
    while true do
        -- Three plans ask for the loops of the perk in the frame; none of them may spend more than the look at the clock it takes.
        local began, before = clock, calls
        for _ = 1, 3 do CraftKit.loopsFor("Carving") end
        assert(clock - began <= 3 and calls == before, "asking spent " .. (clock - began) .. " ms and ran " .. (calls - before) .. " steps of the search")
        began = clock
        Work.endFrame()
        Work.tick(10, 4)
        frames = frames + 1
        assert(clock - began <= 10, "frame " .. frames .. " spent " .. (clock - began) .. " ms on the search")
        if not CraftKit.loopsPending() then break end
        if calls == before then quiet = quiet + 1 end
        assert(frames < 2000, "the search never ends")
    end
    -- 2 x 23 unit checks of the graph (64 recipes each) and 2 x 1500 recipes of the walk, 16 units a step: over 190 steps, a few a frame.
    assert(frames > 20 and quiet <= 1, "the search took " .. frames .. " frames, " .. quiet .. " of them with no step")
    local done = CraftKit.loops()
    assert(done == CraftKit.loopCache and #done == 750 and not CraftKit.loopsPending(), #done)
    for n, loop in ipairs(done) do assert(loop.key == whole[n].key, "sorted as the one go is: " .. loop.key .. " " .. whole[n].key) end
    CraftKit.catalog, CraftKit.cycles = catalog, cycles
    getTimestampMs = function() return 0 end
    CraftKit.reset()
end)

test("no loop is given while the search is going: a list found so far is not an answer", function()
    local recs = pairsOf(750)
    local clock = 0
    getTimestampMs = function() clock = clock + 1; return clock end
    local catalog = CraftKit.catalog
    CraftKit.catalog = function() return {list = recs, variants = {}} end
    CraftKit.reset()
    -- 750 loops are there to find. Forty frames of about 48 units (3 steps of 16) are 1920 of the 3046 units of the search (46 of the graph,
    -- then 1500 for the pairs and 1500 for the rings): every pair is found by then, and none of them is handed out.
    for _ = 1, 40 do
        CraftKit.loops()
        Work.endFrame(); Work.tick(10, 4)
    end
    assert(CraftKit.loopsPending(), "40 frames do not end the search")
    assert(#CraftKit.loops() == 0 and #CraftKit.loopsFor("Carving") == 0, "loops handed out while the search goes: " .. #CraftKit.loops())
    CraftKit.catalog = catalog
    getTimestampMs = function() return 0 end
    CraftKit.reset()
end)

test("the graph of recipes is built in the search's slices, not whole before the first look at the clock", function()
    local recs = pairsOf(750)
    local clock = 0
    getTimestampMs = function() clock = clock + 1; return clock end
    local catalog, cycles = CraftKit.catalog, CraftKit.cycles
    CraftKit.catalog = function() return {list = recs, variants = {}} end
    local built
    CraftKit.cycles = function(list, options)
        local result = cycles(list, options)
        if built == nil then built = options.state.succ ~= nil end
        return result
    end
    CraftKit.reset()
    CraftKit.loops()
    for _ = 1, 3 do Work.endFrame(); Work.tick(10, 4) end
    -- The first step of the search is 16 checks of 64 recipes: 1024 of the 1500 recipes of the first of the graph's two walks.
    assert(built == false, "the first step built the whole graph")
    CraftKit.catalog, CraftKit.cycles = catalog, cycles
    getTimestampMs = function() return 0 end
    CraftKit.reset()
end)

test("a loop needs some recipe that pays XP; one that pays none is not worth running", function()
    local a = rec("A", {}, {{"x"}}, {{"y"}})
    local b = rec("B", {}, {{"y"}}, {{"x"}})
    assert(#CraftKit.cycles({a, b}) == 0)
end)

test("a pair that comes back short is rejected: 1 x makes 2 y but 3 y make 1 x leaves no whole number of crafts", function()
    -- x: rB >= rA. y: 2 rA >= 3 rB. Together 2 rA >= 3 rB >= 3 rA, which has no solution.
    local a = rec("A", {Carving = 5}, {{"x"}}, {{"y", 2}})
    local b = rec("B", {}, {{"y", 3}}, {{"x"}})
    assert(#CraftKit.cycles({a, b}) == 0)
end)

test("a cycle of three recipes finds the smallest repeat counts: 1 x to 2 y, 1 y to 1 z, 2 z to 1 x is 1, 2 and 1", function()
    -- y: 2 rA >= rB. z: rB >= 2 rC. x: rC >= rA. So rB >= 2 rC >= 2 rA >= rB: rB = 2 rA, rC = rA. Smallest: 1, 2, 1.
    local a = rec("A", {Carving = 10}, {{"x"}}, {{"y", 2}})
    local b = rec("B", {Carving = 5}, {{"y"}}, {{"z"}})
    local c = rec("C", {}, {{"z", 2}}, {{"x"}})
    local loops = CraftKit.cycles({a, b, c})
    local loop = find(loops, "A+B+C")
    assert(loop and #loops == 1, keys(loops))
    assert(loop.repeats[1] == 1 and loop.repeats[2] == 2 and loop.repeats[3] == 1, "repeats " .. table.concat(loop.repeats, ","))
    -- XP of a cycle: 1 x 10 + 2 x 5.
    assert(loop.xp.Carving == 20, "cycle XP " .. tostring(loop.xp.Carving))
    -- The order the recipes are listed in does not change what is found.
    local again = CraftKit.cycles({c, a, b})
    assert(#again == 1 and again[1].key == "A+B+C" and again[1].xp.Carving == 20)
end)

test("a loop inside a bigger set is that loop, not a second one", function()
    -- A and B loop. C takes y and makes x too: A,B,C would be a ring but holds the loop A+B.
    local a = rec("A", {Carving = 10}, {{"x"}}, {{"y"}})
    local b = rec("B", {}, {{"y"}}, {{"x"}})
    local c = rec("C", {}, {{"y"}}, {{"x"}})
    local loops = CraftKit.cycles({a, b, c})
    assert(keys(loops) == "A+B | A+C", keys(loops))
end)

test("net consumption: uses of a drainable are the cost, tools are kept, and anything else used up ends the loop", function()
    -- A: 1 x and 2 uses of a torch -> 1 y. B: 1 y and 1 use -> 1 x. Torch uses are not returned, so 3 uses a cycle.
    local a = rec("A", {MetalWelding = 25}, {{"x"}, {"torch", 2, uses = true}, {"mask", 1, keep = true}}, {{"y"}})
    local b = rec("B", {MetalWelding = 25}, {{"y"}, {"torch", 1, uses = true}}, {{"x"}})
    local loops = CraftKit.cycles({a, b})
    assert(#loops == 1 and loops[1].uses == 3 and loops[1].xp.MetalWelding == 50, keys(loops) .. " uses " .. tostring(loops[1] and loops[1].uses))
    -- The same pair where B also uses up a nail it does not give back is not a loop.
    local lossy = rec("B", {MetalWelding = 25}, {{"y"}, {"nail"}}, {{"x"}})
    assert(#CraftKit.cycles({a, lossy}) == 0, "a nail used up is a net loss")
end)

test("one-way chains are rejected: x to y to z has no way back", function()
    local a = rec("A", {Carving = 10}, {{"x"}}, {{"y"}})
    local b = rec("B", {Carving = 10}, {{"y"}}, {{"z"}})
    local c = rec("C", {Carving = 10}, {{"z"}}, {{"w"}})
    assert(#CraftKit.cycles({a, b, c}) == 0)
end)

test("a slot that takes one of several kinds counts against the kind the cycle makes", function()
    -- B takes y or w; the cycle makes y.
    local a = rec("A", {Carving = 10}, {{"x"}}, {{"y"}})
    local b = rec("B", {}, {{types = {"w", "y"}}}, {{"x"}})
    assert(#CraftKit.cycles({a, b}) == 1)
    -- With nothing making either, it is not.
    local c = rec("C", {}, {{types = {"w", "v"}}}, {{"x"}})
    assert(#CraftKit.cycles({a, c}) == 0)
end)

test("recipes that make a thing only some of the time are never counted on", function()
    local a = rec("A", {Carving = 10}, {{"x"}}, {{"y", chance = 0.5}})
    local b = rec("B", {}, {{"y"}}, {{"x"}})
    assert(#CraftKit.cycles({a, b}) == 0)
end)

test("loops are found among the loaded recipes, for any perk they award, and set aside for good with the reason", function()
    local defs = {
        {name = "Join", perks = {MetalWelding = 25}, inHand = true, slots = {{types = {"Base.Small"}, count = 4}, {types = {"Base.Torch"}, count = 2, uses = true}},
            outputs = {{type = "Base.Sheet"}}},
        {name = "Split", perks = {MetalWelding = 25}, inHand = true, slots = {{types = {"Base.Sheet"}}, {types = {"Base.Torch"}, count = 2, uses = true}},
            outputs = {{type = "Base.Small", count = 4}}},
        {name = "Furnace", perks = {Smithing = 50}, slots = {{types = {"Base.Small"}}}, outputs = {{type = "Base.Sheet"}}},
    }
    W.install(T, defs)
    CraftKit.reset()
    CraftKit.loops(); settle()
    local loops = CraftKit.loopsFor("MetalWelding")
    assert(#loops == 1 and loops[1].key == "Join+Split" and loops[1].uses == 4 and loops[1].xp.MetalWelding == 50, keys(loops))
    assert(#CraftKit.loopsFor("Smithing") == 0, "a recipe that needs a furnace takes no part")
    local stored = {}
    package.loaded["SecondNature/Core/Data/State"] = {
        get = function(player, key) return stored[key] end,
        set = function(player, key, value) stored[key] = value; return true end}
    local player = {data = {}}
    function player:getModData() return self.data end
    assert(CraftKit.blocked(player, "Join+Split") == nil)
    CraftKit.block(player, "Join+Split", "its first cycle ended with 2 fewer Sheet than it began with")
    assert(CraftKit.blocked(player, "Join+Split"):find("2 fewer", 1, true) and stored.Loops["Join+Split"], "kept with the survivor under State's Loops")
    package.loaded["SecondNature/Core/Data/State"] = nil
end)

-- ------------------------------------------------------------------ chains

local function followOf(recs)
    return function(kind)
        local out = {}
        for _, r in ipairs(recs) do
            for _, slot in ipairs(r.slots) do
                if not slot.keep and not slot.uses then
                    for _, t in ipairs(slot.types) do if t == kind then out[#out + 1] = {rec = r, takes = slot.count} end end
                end
            end
        end
        return out
    end
end

test("the XP of a chain counts what a plank can become: 12 handles, 12 spoons, 12 forks is 370, as 10 + 12 x (10 + 20)", function()
    -- The numbers of the game's Carving scripts: a plank makes 12 small handles (10 XP), a handle a spoon (10), a spoon a fork (20),
    -- a handle a die (20).
    local plank = rec("Handles", {Carving = 10}, {{"Base.Plank"}}, {{"Base.SmallHandle", 12}})
    local spoon = rec("Spoon", {Carving = 10}, {{"Base.SmallHandle"}}, {{"Base.WoodenSpoon"}})
    local fork = rec("Fork", {Carving = 20}, {{types = {"Base.SmallHandle", "Base.WoodenSpoon"}}}, {{"Base.WoodenFork"}})
    local dice = rec("Dice", {Carving = 20}, {{"Base.SmallHandle"}}, {{"Base.Dice"}})
    local all = {plank, spoon, fork, dice}
    assert(CraftKit.chainXp(plank, "Carving", 3, followOf(all)) == 370)
    -- One link on: the handles and a spoon each (the plan's "about 130 per plank").
    assert(CraftKit.chainXp(plank, "Carving", 1, followOf({plank, spoon})) == 10 + 12 * 10)
    -- Without the fork known, the handle goes to a die: 10 + 12 x 20 = 250.
    assert(CraftKit.chainXp(plank, "Carving", 3, followOf({plank, spoon, dice})) == 250)
    -- The recipe's own XP alone at depth 0, and a perk it does not pay counts nothing.
    assert(CraftKit.chainXp(plank, "Carving", 0, followOf(all)) == 10 and CraftKit.chainXp(plank, "Knapping", 3, followOf(all)) == 0)
    -- A recipe taking 4 of what another makes once per 12 makes 3 sets: 12 handles, 4 to a craft.
    local chair = rec("Chair", {Carving = 7}, {{"Base.SmallHandle", 4}}, {{"Base.Chair"}})
    assert(CraftKit.chainXp(plank, "Carving", 1, followOf({plank, chair})) == 10 + 3 * 7)
end)

test("scarce units are the items and uses a recipe uses up; a tool is not one", function()
    local r = rec("R", {Carving = 5}, {{"knife", 1, keep = true}, {"plank", 2}, {"thread", 3, uses = true}}, {{"x"}})
    assert(CraftKit.units(r) == 5)
end)

-- ------------------------------------------------------------------ the surplus rule

local function stuff(kind, props)
    local item = W.item(T, kind, props)
    item.container = {}
    return item
end

test("the surplus rule over a craft's inputs: favourites, worn and held are never used, the last five of each kind used up are kept", function()
    -- Chores.probe takes crafts whose logic the game accepts; the logic is a double that says what it would pick.
    local planks = {}
    for index = 1, 7 do planks[index] = stuff("Base.Plank") end
    local twine = {}
    for index = 1, 5 do twine[index] = stuff("Base.Twine") end
    local knife = stuff("Base.Knife")
    local player = {}
    function player:getInventory()
        local container = {items = {}}
        function container:getItems() return W.listOf(self.items) end
        for _, list in ipairs({planks, twine, {knife}}) do for _, item in ipairs(list) do container.items[#container.items + 1] = item end end
        return container
    end
    local carried = player:getInventory()
    package.loaded.instanceof = nil
    function instanceof() return false end
    local function craft(inputs, consumed, anchor)
        return {anchor = anchor or inputs[1], consumed = consumed, make = function() return {}, inputs end}
    end
    local function accepted(crafts, ctx) return #Chores.probe(ctx or {player = player}, crafts, 10) end
    -- 7 planks: 2 are spare, so 2 crafts of 1 plank are fine and a third is not.
    assert(accepted({craft({planks[1], knife}, {["Base.Plank"] = true}), craft({planks[2], knife}, {["Base.Plank"] = true}),
        craft({planks[3], knife}, {["Base.Plank"] = true})}) == 2, "2 of 7 planks")
    -- Twine is a second thing the craft uses up: 5 twine leave none to spare, though the plank is spare.
    assert(accepted({craft({planks[1], twine[1]}, {["Base.Plank"] = true, ["Base.Twine"] = true})}) == 0, "the last five twine stay")
    -- The anchor's kind alone is checked when a craft names no consumed kinds (the chores' own use of the rule).
    assert(accepted({craft({planks[1], twine[1]}, nil, planks[1])}) == 1)
    -- Favourite, worn and held items are never picked, tools included.
    local favourite = stuff("Base.Knife", {favorite = true})
    local held = stuff("Base.Knife", {held = true})
    local worn = stuff("Base.Knife", {worn = true})
    function worn:isWorn() return true end
    for _, bad in ipairs({favourite, held, worn}) do
        assert(accepted({craft({planks[1], bad}, {["Base.Plank"] = true})}) == 0, "a protected tool is refused")
    end
    -- What lies at the source of borrowed stock counts toward the five: 2 carried and 20 on the shelf.
    local few = {stuff("Base.Plank"), stuff("Base.Plank")}
    local fewPlayer = {getInventory = function()
        local container = {items = few}
        function container:getItems() return W.listOf(self.items) end
        return container
    end}
    assert(accepted({craft({few[1]}, {["Base.Plank"] = true})}, {player = fewPlayer}) == 0, "2 planks, none to spare")
    assert(accepted({craft({few[1]}, {["Base.Plank"] = true})}, {player = fewPlayer, stock = {["Base.Plank"] = 20}}) == 1, "22 with the shelf")
    -- What the plan itself made is its own to use up, whatever else is carried.
    assert(accepted({craft({few[1]}, {["Base.Plank"] = true}), craft({few[2]}, {["Base.Plank"] = true})},
        {player = fewPlayer, made = {["Base.Plank"] = 2}}) == 2, "made planks go to zero")
    assert(accepted({craft({few[1]}, {["Base.Plank"] = true}), craft({few[2]}, {["Base.Plank"] = true})},
        {player = fewPlayer, made = {["Base.Plank"] = 1}}) == 1, "only as many as were made")
    local _ = carried
end)

test("a slot is uses of a drainable only when every item it allows is one; a roll of tape that may be whole is used up and guarded", function()
    local defs = {{name = "Lighter", perks = {Electricity = 5}, inHand = true,
        slots = {{types = {"Base.Wire"}}, {types = {"Base.Scotchtape", "Base.DuctTape"}, partial = {["Base.DuctTape"] = true}},
            {types = {"Base.DuctTape"}, uses = true}}, outputs = {{type = "Base.Lighter"}}}}
    W.install(T, defs)
    CraftKit.reset()
    local rec = CraftKit.catalog().byName.Lighter
    assert(rec.slots[2].uses == false and rec.consumed["Base.Scotchtape"] and rec.consumed["Base.DuctTape"], "mixed: whole items, last five kept")
    assert(rec.slots[3].uses == true and #rec.slots == 3, "every item partial: uses")
end)

test("what a craft would break is refused: a bag with something in it, a tool one use from breaking, and anything not made by the plan for a rider", function()
    local function bag(full)
        local inner = {items = full and {W.item(T, "Base.Rag")} or {}}
        function inner:getItems() return W.listOf(self.items) end
        local item = W.item(T, "Base.Sack")
        item.kind = "InventoryContainer"
        function item:getInventory() return inner end
        return item
    end
    local sacks = {}
    for index = 1, 7 do sacks[index] = bag(false) end
    local full = bag(true)
    local knife = W.item(T, "Base.Knife", {condition = 2})
    local good = W.item(T, "Base.Knife", {condition = 3})
    local player = {getInventory = function()
        local c = {items = {}}
        function c:getItems() return W.listOf(self.items) end
        for _, i in ipairs(sacks) do c.items[#c.items + 1] = i end
        c.items[#c.items + 1] = full
        return c
    end}
    local function craft(inputs, extra)
        local c = {anchor = inputs[1], consumed = {["Base.Sack"] = true}, tools = {["Base.Knife"] = true}, make = function() return {}, inputs end}
        return c
    end
    local function accepted(c, ctx) return #Chores.probe(ctx or {player = player}, {c}, 1) end
    function instanceof(item, kind) return item and item.kind == kind end
    assert(accepted(craft({sacks[1]})) == 1, "an empty sack goes")
    assert(accepted(craft({full})) == 0, "a sack with something in it never does")
    assert(accepted(craft({sacks[1], knife})) == 0 and accepted(craft({sacks[1], good})) == 1, "a tool at condition 2 is refused, 3 is not")
    assert(accepted(craft({sacks[1]}), {player = player, only = true}) == 0, "a rider spends nothing but what the plan made")
    assert(accepted(craft({sacks[1]}), {player = player, only = true, made = {["Base.Sack"] = 1}}) == 1)
    function instanceof() return false end
end)

-- ------------------------------------------------------------------ chains between skills

test("riders are the crafting skills outside the plan that use what the plan actually made, read from the recipes", function()
    local defs = {
        {name = "SawLog", perks = {Woodwork = 5}, inHand = true, slots = {{types = {"Base.Saw"}, keep = true}, {types = {"Base.Log"}}}, outputs = {{type = "Base.Plank", count = 3}}},
        {name = "Handle", perks = {Carving = 10}, inHand = true, slots = {{types = {"Base.Knife"}, keep = true}, {types = {"Base.Plank"}}}, outputs = {{type = "Base.SmallHandle", count = 12}}},
        {name = "Scythe", perks = {FlintKnapping = 30}, inHand = true, slots = {{types = {"Base.SmallHandle"}}, {types = {"Base.Flake"}}}, outputs = {{type = "Base.Scythe"}}},
        {name = "Block", perks = {Masonry = 20}, inHand = true, slots = {{types = {"Base.Stone"}}}, outputs = {{type = "Base.Block"}}},
    }
    W.install(T, defs)
    CraftKit.reset()
    CraftKit.perks = {carpentry = "Woodwork", carving = "Carving", knapping = "FlintKnapping", masonry = "Masonry"}
    local function ids(plan)
        local list = {}
        for _, rider in ipairs(Chain.riders(plan)) do list[#list + 1] = rider.id .. "<" .. tostring(rider.producer) end
        return table.concat(list, " ")
    end
    -- Nothing made, nothing to ride on, whatever the recipes could connect.
    assert(ids({entries = {{id = "carpentry"}}, made = {}}) == "")
    assert(ids({entries = {{id = "carpentry"}}, made = {["Base.Plank"] = 0}}) == "")
    -- Planks made by Carpentry: Carving takes them; a skill in the plan is not a rider.
    local plan = {entries = {{id = "carpentry"}}, made = {["Base.Plank"] = 3}, madeBy = {["Base.Plank"] = "carpentry"}}
    assert(ids(plan) == "carving<carpentry", ids(plan))
    plan.entries[2] = {id = "carving"}
    assert(ids(plan) == "", ids(plan))
    -- Handles made by Carving feed Knapping; stones nobody made feed nothing.
    plan = {entries = {{id = "carving"}}, made = {["Base.SmallHandle"] = 12}, madeBy = {["Base.SmallHandle"] = "carving"}}
    assert(ids(plan) == "knapping<carving", ids(plan))
end)

test("a cold craft plan reads recipes in slices ahead of unrelated indexing, once even with repeated menu queries", function()
    local defs = {}
    for i = 1, 80 do
        defs[i] = {name = "Plank" .. i, perks = {Woodwork = 5}, inHand = true,
            slots = {{types = {"Base.Log"}}}, outputs = {{type = "Base.Plank"}}}
    end
    local world = W.install(T, defs)
    local clock, reads = 0, 0
    getTimestampMs = function() return clock end
    for _, recipe in ipairs(world.list) do
        local name = recipe.getName
        recipe.getName = function(self)
            reads, clock = reads + 1, clock + 1
            return name(self)
        end
    end
    CraftKit.reset()
    local indexed = 0
    Work.add("index", function() indexed = indexed + 1; clock = clock + 4; return false end)
    assert(CraftKit.admit("Woodwork"))
    assert(reads <= 4, "Start read " .. reads .. " recipes")
    assert(#Chain.riders({made = {}}) == 0)
    for frame = 1, 25 do
        local before = reads
        assert(CraftKit.admit("Woodwork"), "a pending catalogue disabled a menu or saved plan")
        Chain.riders({made = {["Base.Log"] = 1}})
        CraftKit.loopsFor("Woodwork")
        assert(reads == before, "asking ran the pending job")
        Work.endFrame()
        Work.tick(10, 4)
        assert(reads - before <= 4, "more than a frame of reads")
        assert(indexed == frame, "the waiting plan starved background work")
    end
    assert(reads == 80 and not CraftKit.loopsPending(), "waiting behind indexing or rebuilding: " .. reads)
    assert(Work.busy("index") and CraftKit.catalog().count == 80)
    Work.cancel("index")
    getTimestampMs = function() return 0 end
    CraftKit.reset()
end)

test("a dense recipe row yields before its end and resumes every pair", function()
    local rows = {rec("Split", {Carving = 1}, {{"A"}}, {{"B"}}, 100)}
    for i = 1, 40 do rows[i + 1] = rec("Join" .. i, {}, {{"B"}}, {{"A"}}, 100) end
    local state, loops = {}, nil
    local function step()
        return CraftKit.cycles(rows, {state = state, pause = function() return true end})
    end
    assert(not step() and state.steps > 0 and state.steps < 40, "one step walked the whole row")
    for i = 1, 500 do
        loops = step()
        if loops then break end
    end
    assert(loops and #loops == 40)
    for i = 1, 40 do assert(find(loops, "Join" .. i .. "+Split")) end
end)

print("PASS " .. passes .. " craft kit cases")
