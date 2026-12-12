-- The crafting skills as plan entries, end to end: the real Controller, Recovery, Runner, Registry entries, CraftKit, Chain, Receipt
-- and Saved over the contract doubles. The game is a double where crafting touches it (tests/autopilot/craft_world.lua: recipes that read out as
-- CraftRecipe does, the game's can-craft test over them, the craft action). The recipes are the installed Carving scripts (names,
-- levels, XP, times, inputs and outputs copied from media/scripts/generated/recipes; tests/autopilot/stock_craft.lua compares them with the
-- files) and a test-only pair that nothing in the code knows. Every expectation is worked out by hand or from those numbers.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local W = loadTest and loadTest("autopilot/craft_world.lua") or assert(loadfile("tests/autopilot/craft_world.lua"))()
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local Options = require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Recovery = require "SecondNature/Autopilot/Recovery"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Registry = require "SecondNature/Autopilot/Registry"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"
local CraftKit = require "SecondNature/Autopilot/CraftKit"
local Work = require "SecondNature/Core/Runtime/Work"
-- The game's frames: the search for loops is a job of the work service, which the game ticks once a frame, and a plan waits for it
-- (CraftKit.LOOKING). Frames pass before the plan is started or asks: the search ends in the first tick (the clock stands still here).
local function frames()
    CraftKit.loops()
    for _ = 1, 1000 do
        if not CraftKit.loopsPending() then return end
        Work.tick(10, 4)
    end
    error("the search for loops never ended")
end
local asking = {choose = CraftKit.choose, need = CraftKit.need}
function CraftKit.choose(...) frames(); return asking.choose(...) end
function CraftKit.need(...) frames(); return asking.need(...) end

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
Options.chainedTraining = function() return false end
function getGameSpeed() return 1 end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
local perkIds = {"Carving", "Woodwork", "FlintKnapping", "Masonry", "Maintenance", "Electricity", "Butchering", "MetalWelding", "Tailoring"}
for _, id in ipairs(perkIds) do
    Perks[id] = {id = id, name = id, getId = function() return id end, getName = function() return id end,
        getXpForLevel = function() return 100 end, getTotalXpForLevel = function(_, level) return level * 100 end}
end
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

local files = {}
function getFileReader(name)
    if not files[name] then return nil end
    local lines = {}
    for line in files[name]:gmatch("[^\n]+") do lines[#lines + 1] = line end
    local at = 0
    return {readLine = function() at = at + 1; return lines[at] end, close = function() end}
end
function getFileWriter(name)
    files[name] = ""
    return {write = function(_, text) files[name] = files[name] .. text end, close = function() end}
end

-- The recipes ------------------------------------------------------------------------------------------------------------
local KNIFE = "Base.HuntingKnife"
-- From media/scripts/generated/recipes/recipes_carving.txt: time, XP, required level, surface and what each takes and makes.
local carving = {
    {name = "CarveSmallHandlesFromPlank", time = 500, perks = {Carving = 10}, levels = {Carving = 1}, surface = true,
        slots = {{types = {KNIFE}, keep = true}, {types = {"Base.Plank"}}}, outputs = {{type = "Base.SmallHandle", count = 12}}},
    {name = "CarveWoodenSpoon", time = 100, perks = {Carving = 10}, levels = {Carving = 1}, surface = true,
        slots = {{types = {KNIFE}, keep = true}, {types = {"Base.SmallHandle"}}}, outputs = {{type = "Base.WoodenSpoon"}}},
    -- NeedToBeLearn = true, AutoLearnAny = Carving:4: known by itself from level 4.
    {name = "CarveWoodenFork", time = 200, perks = {Carving = 20}, levels = {Carving = 2}, surface = true, learned = false,
        slots = {{types = {KNIFE}, keep = true}, {types = {"Base.SmallHandle", "Base.WoodenSpoon"}}}, outputs = {{type = "Base.WoodenFork"}}},
    {name = "MakeStake", time = 100, perks = {Carving = 5}, inHand = true,
        slots = {{types = {KNIFE}, keep = true}, {types = {"Base.TreeBranch2", "Base.Handle"}}}, outputs = {{type = "Base.Stake"}}},
}
-- Sawing (Woodwork 5 a craft) as the Carpentry row has it: a log makes three planks.
local sawing = {name = "SawLogs", time = 150, perks = {Woodwork = 5}, inHand = true,
    slots = {{types = {"Base.Saw"}, keep = true}, {types = {"Base.Log"}}}, outputs = {{type = "Base.Plank", count = 3}}}
-- A pair of recipes the code has never heard of: join two As to a B, split a B to two As.
local pair = {
    {name = "TestJoin", time = 100, perks = {MetalWelding = 7}, inHand = true, slots = {{types = {"Base.TestA"}, count = 2}}, outputs = {{type = "Base.TestB"}}},
    {name = "TestSplit", time = 100, perks = {MetalWelding = 9}, inHand = true, slots = {{types = {"Base.TestB"}}}, outputs = {{type = "Base.TestA", count = 2}}},
}
-- The installed W900 shape (mods 3409472393): Tags = AnySurfaceCraft;CanBeDoneFromFloor, MetalWelding 2, 15 XP a craft; two tires and a
-- lug wrench (kept) make a double tire, and a double tire and the wrench make two tires.
local tires = {
    {name = "Make_Valu_Double_Tires", time = 150, perks = {MetalWelding = 15}, levels = {MetalWelding = 2}, surface = true, floor = true,
        slots = {{types = {"Base.OldTire2"}, count = 2}, {types = {"Base.LugWrench"}, keep = true}}, outputs = {{type = "Base.DoubleOldTire2"}}},
    {name = "Dismantle_Valu_Double_Tires", time = 150, perks = {MetalWelding = 15}, levels = {MetalWelding = 2}, surface = true, floor = true,
        slots = {{types = {"Base.DoubleOldTire2"}}, {types = {"Base.LugWrench"}, keep = true}}, outputs = {{type = "Base.OldTire2", count = 2}}},
}
local function recipes(...)
    local all = {}
    for _, list in ipairs({...}) do
        if list.name then all[#all + 1] = list else for _, def in ipairs(list) do all[#all + 1] = def end end
    end
    return all
end
local world
local function install(...)
    world = W.install(T, recipes(...))
    world.known = {}
    CraftKit.reset()
end

-- The world ----------------------------------------------------------------------------------------------------------------
local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function step(p, ms) T.now = T.now + (ms or 1000); C.update(p) end
local function act(a)
    if a.isValid and a:isValid() == false then a:stop() return end
    a:perform()
end

-- A survivor in an empty room with these skill levels.
local function survivor(levels)
    Presence.policy.idle = 0
    local p = T.playerNew()
    T.now = T.now + 200000
    Presence.touch(p, T.now - 200000)
    p.noXP, p.sitting = true, false
    p.meditation, p.yoga = 0, {0, 0, 100}
    p.levels, p.xpOf = levels or {}, {}
    local levelOf = p.getPerkLevel
    function p:getPerkLevel(which)
        if which and which.id then return self.levels[which.id] or 0 end
        return levelOf(self, which)
    end
    function p:getXp()
        return {getXP = function(_, which) return which and which.id and p.xpOf[which.id] or p.xp end, getMultiplier = function() return 0.25 end}
    end
    function p:isTimedActionInstant() return false end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return self.secondary end
    function p:getAlreadyReadPages() return 0 end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    return p
end

local function start(p, spec, nearby)
    frames()
    local ok, why = C.start(p, "plan", nearby == true, spec)
    assert(ok, why)
end
local function until_(p, done, limit)
    for _ = 1, limit or 400 do
        step(p)
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        if done() then return true end
    end
    return false
end
local function stopAll(p)
    C.stop(p)
    ISTimedActionQueue.clear(p)
    until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 600)
end
local function reset()
    files = {}
    IdleTraining.reload()
    Options.chainedTraining = function() return false end
end

local function add(container, fullType, n, props)
    local list = {}
    for index = 1, n or 1 do list[index] = T.add(container, W.item(T, fullType, props and {favorite = props.favorite, uses = props.uses})) end
    return list
end
local function count(container, fullType)
    local n = 0
    for _, item in ipairs(container.items) do if item.fullType == fullType then n = n + 1 end end
    return n
end
local function mine(p, fullType) return count(p.inventory, fullType) end
-- A shelf beside the survivor.
local function shelf(p)
    local container = T.container(1, 0)
    p.available, p.nearby = {container}, {container}
    return container
end

-- Carving a plank into forks ---------------------------------------------------------------------------------------------

test("Carving from a stocked shelf: the knife and planks are borrowed, a plank becomes handles, spoons and forks, and every product goes back to the shelf", function()
    reset()
    install(carving)
    local p = survivor({Carving = 4})
    world.known.CarveWoodenFork = true
    world.surface = {}
    local s = shelf(p)
    local knife = add(s, KNIFE)[1]
    add(s, "Base.Plank", 12)
    start(p, "carving", true)
    assert(until_(p, function() return (world.made.CarveWoodenFork or 0) >= 6 end, 900), "forks were made: " .. tostring(C.status(p).message)
        .. " made " .. tostring(world.made.CarveWoodenFork) .. " entry " .. tostring(C.status(p).plan and C.status(p).plan.entries[1].status)
        .. " " .. tostring(C.status(p).plan and C.status(p).plan.entries[1].reason)
        .. " | made " .. (function() local l = {} for k, v in pairs(world.made) do l[#l + 1] = k .. "=" .. v end return table.concat(l, ",") end)()
        .. " | inv " .. #p.inventory.items .. " shelf " .. #s.items .. " loans " .. #C.loans(p))
    local status = C.status(p)
    assert(status.plan.current == nil or status.plan.current.id == "carving")
    stopAll(p)
    -- A plank makes 12 handles; every handle goes to a spoon and a spoon to a fork (the chain of 30 XP a handle beats a fork straight
    -- from the handle at 20). So the products are conserved: handles, spoons and forks together are 12 for each plank used.
    local planks = 12 - count(s, "Base.Plank")
    local products = count(s, "Base.SmallHandle") + count(s, "Base.WoodenSpoon") + count(s, "Base.WoodenFork")
    local left = {}
    for _, item in ipairs(p.inventory.items) do left[#left + 1] = item.fullType end
    -- 12 planks and the last five stay (counting the shelf's own): 7 are spare, and the chain starts every spare plank before it
    -- goes on, because a plank is worth 370 and a handle 30.
    assert(planks == 7 and products == 12 * planks, "12 products a plank: " .. planks .. " planks, " .. products .. " products; carried " .. table.concat(left, ",")
        .. " loans " .. #C.loans(p))
    assert(count(s, "Base.WoodenFork") == world.made.CarveWoodenFork, "every fork is on the shelf")
    assert(knife:getContainer() == s, "the knife is back on the shelf")
    assert(#p.inventory.items == 0, "nothing is left in the main inventory: " .. #p.inventory.items)
    -- Never the last five planks, counting the shelf's.
    assert(count(s, "Base.Plank") >= 5, "the last five planks stay: " .. count(s, "Base.Plank"))
    -- XP is the recipes' own: 10 a plank, 10 a spoon, 20 a fork.
    local expected = 10 * (world.made.CarveSmallHandlesFromPlank or 0) + 10 * (world.made.CarveWoodenSpoon or 0) + 20 * (world.made.CarveWoodenFork or 0)
    assert(p.xpOf.Carving == expected and expected > 0, "XP " .. tostring(p.xpOf.Carving) .. " vs " .. expected)
end)

test("a favourite plank is never used and the last five are kept, even with nothing else to carve", function()
    reset()
    install(carving)
    local p = survivor({Carving = 1})
    world.surface = {}
    add(p.inventory, KNIFE)
    local fav = add(p.inventory, "Base.Plank", 1, {favorite = true})[1]
    add(p.inventory, "Base.Plank", 7)
    start(p, "carving")
    -- 8 planks, 5 kept: 3 may be used, and not the favourite.
    until_(p, function() return false end, 400)
    stopAll(p)
    local used = 8 - mine(p, "Base.Plank")
    assert(used == 3, "3 planks were spare: " .. used)
    assert(fav:getContainer() == p.inventory, "the favourite plank is still there")
    assert(world.made.CarveSmallHandlesFromPlank == 3)
    local entry = C.status(p).plan and C.status(p).plan.entries[1]
    assert(p.xpOf.Carving > 30, "the handles went on to spoons: " .. tostring(p.xpOf.Carving))
end)

test("the choice follows the level and the recipes the game lets the survivor make: handles at 1, the same at 2 (the fork is not learned), forks from 4", function()
    reset()
    install(carving)
    world.surface = {}
    local function chosen(level, known)
        local p = survivor({Carving = level})
        world.known = known or {}
        add(p.inventory, KNIFE)
        add(p.inventory, "Base.Plank", 8)
        CraftKit.reset()
        local ctx = {player = p, level = level, cache = {}, plan = {made = {}}, state = {loans = {}}}
        return CraftKit.choose(ctx, "Carving")
    end
    local setup = chosen(1)
    assert(setup.rec.name == "CarveSmallHandlesFromPlank" and setup.xp == 10 + 12 * 10, "level 1: handles then spoons, 130 a plank: " .. tostring(setup.xp))
    setup = chosen(2)
    assert(setup.xp == 130, "level 2, fork not known: " .. tostring(setup.xp))
    setup = chosen(4, {CarveWoodenFork = true})
    assert(setup.xp == 370, "level 4, fork known: 10 + 12 x (10 + 20) = " .. tostring(setup.xp))
    -- Level 0 has no recipe that takes a plank (the handles need Carving 1): it says so, and a branch is a stake for 5.
    local p = survivor({Carving = 0})
    add(p.inventory, KNIFE)
    add(p.inventory, "Base.Plank", 8)
    local context = {player = p, level = 0, cache = {}, plan = {made = {}}, state = {loans = {}}}
    local none, why = CraftKit.choose(context, "Carving")
    assert(none == nil and why:find("Nothing carried makes a Carving recipe", 1, true), tostring(why))
    add(p.inventory, "Base.TreeBranch2", 6)
    context.cache = {}
    local stake = CraftKit.choose(context, "Carving")
    assert(stake and stake.rec.name == "MakeStake" and stake.xp == 5, "a branch makes a stake at level 0")
end)

-- A loop nothing names --------------------------------------------------------------------------------------------------

test("a pair of recipes that undo each other is found by itself and trained, and what it uses comes back every cycle", function()
    reset()
    install(pair)
    local p = survivor({})
    -- 8 As: more than a cycle's 2 (no last-five rule on a loop's inputs, #253).
    local mark = add(p.inventory, "Base.TestA", 8)
    start(p, "metalworking")
    assert(until_(p, function() return (world.crafts or 0) >= 6 end, 200), "the loop ran: " .. tostring(C.status(p).message) .. " | " .. tostring(C.status(p).plan and C.status(p).plan.entries[1].status)
        .. " " .. tostring(C.status(p).plan and C.status(p).plan.entries[1].reason) .. " crafts " .. tostring(world.crafts))
    -- Join: 2 As for a B (7 XP). Split: a B for 2 As (9 XP). Six crafts is three cycles when it started with the join.
    local joins, splits = world.made.TestJoin or 0, world.made.TestSplit or 0
    assert(p.xpOf.MetalWelding == 7 * joins + 9 * splits and joins >= 2 and splits >= 2, "XP " .. tostring(p.xpOf.MetalWelding))
    stopAll(p)
    -- A loop gives its inputs back, so whole cycles end as they began.
    local as, bs = mine(p, "Base.TestA"), mine(p, "Base.TestB")
    assert(as + 2 * bs == 8, "nothing was lost: " .. as .. " As and " .. bs .. " Bs")
    assert(not CraftKit.blocked(p, "TestJoin+TestSplit"), "the first cycle returned its inputs, so the loop stays")
    assert(Registry.get("metalworking").methods[1].id == "craft")
    local _ = mark
end)

test("a loop whose first cycle comes back short is set aside with the reason, and never run again", function()
    reset()
    install(pair)
    -- Something the script does not say: a craft callback destroys one A after each split.
    world.after = function(def)
        if def.name == "TestSplit" then
            local inventory = T.player.inventory
            for _, item in ipairs(inventory.items) do
                if item.fullType == "Base.TestA" then T.remove(inventory, item); return end
            end
        end
    end
    local p = survivor({})
    T.player = p
    add(p.inventory, "Base.TestA", 8)
    start(p, "metalworking")
    until_(p, function() return CraftKit.blocked(p, "TestJoin+TestSplit") ~= nil end, 200)
    local reason = CraftKit.blocked(p, "TestJoin+TestSplit")
    -- 8 As: one whole cycle is a join (6 As, a B) and a split (8, one destroyed: 7), then it is checked: 1 fewer than it began with, and
    -- the loop stops there, with only that cycle's material lost.
    assert(reason and reason:find("1 fewer", 1, true) and reason:find("TestA", 1, true), tostring(reason))
    local crafts = world.crafts
    for _ = 1, 40 do step(p) local a = head(p); if a and a.Type ~= "ISQueueActionsAction" then act(a) end end
    assert(world.crafts == crafts, "no more crafts after it was set aside: " .. world.crafts .. " vs " .. crafts)
    local noted = false
    for _, note in ipairs(C.status(p).plan.notes or {}) do if note:find("Set aside the loop", 1, true) then noted = true end end
    assert(noted, "the plan says it set the loop aside")
    stopAll(p)
    -- The reason is kept with the survivor, so a later session does not try it again.
    assert(require("SecondNature/Core/Data/State").get(p, "Loops")["TestJoin+TestSplit"] == reason)
    world.after = nil
end)

-- Riders --------------------------------------------------------------------------------------------------------------------

test("Carving rides in the gaps of Carpentry on the planks it sawed, never on a favourite plank, and fetches nothing", function()
    reset()
    Options.chainedTraining = function() return true end
    install(carving, sawing)
    world.surface = {}
    CraftKit.reset()
    local p = survivor({Carving = 1})
    add(p.inventory, KNIFE)
    add(p.inventory, "Base.Saw")
    add(p.inventory, "Base.Log", 7)
    local fav = add(p.inventory, "Base.Plank", 1, {favorite = true})[1]
    start(p, "carpentry")
    local plan = C.stateFor(p).plan
    assert(#plan.riders == 0 and plan.entries[1].id == "carpentry" and #plan.entries == 1, "no rider before anything is made, and a rider is not a plan entry")
    assert(until_(p, function() return (p.xpOf.Carving or 0) > 0 end, 400), "Carving trained from the planks: " .. tostring(C.status(p).plan.entries[1].status)
        .. " " .. tostring(C.status(p).plan.entries[1].reason) .. " | rider " .. tostring(plan.riders[1].status) .. " " .. tostring(plan.riders[1].reason)
        .. " | sawn " .. tostring(world.made.SawLogs) .. " planks " .. mine(p, "Base.Plank") .. " phase " .. tostring(C.stateFor(p).phase))
    assert((world.made.SawLogs or 0) == 2, "the two spare logs were sawn first: 7 logs, the last 5 kept")
    local status = C.status(p).plan
    assert(#plan.riders == 1 and plan.riders[1].id == "carving" and plan.riders[1].producer == "carpentry", "Carving is Carpentry's rider")
    assert(status.riders[1].id == "carving")
    -- Two spare logs are 6 planks. The plan made them, so they are its own to use up (not held back as the last five); the favourite stays.
    until_(p, function() return false end, 300)
    stopAll(p)
    assert(fav:getContainer() == p.inventory and fav.favorite, "the favourite plank was not used")
    assert(mine(p, "Base.Plank") == 1, "all 6 sawn planks were carved: " .. mine(p, "Base.Plank"))
    assert(world.made.CarveSmallHandlesFromPlank == 6, "six planks carved: " .. tostring(world.made.CarveSmallHandlesFromPlank))
    assert(#C.loans(p) == 0 and C.stateFor(p).excursion == nil, "nothing was fetched for it")
end)

test("riders stay out of it when the setting is off", function()
    reset()
    install(carving, sawing)
    world.surface = {}
    local p = survivor({Carving = 1})
    add(p.inventory, KNIFE)
    add(p.inventory, "Base.Saw")
    add(p.inventory, "Base.Log", 7)
    start(p, "carpentry")
    assert(#C.stateFor(p).plan.riders == 0)
    until_(p, function() return false end, 120)
    stopAll(p)
    assert((p.xpOf.Carving or 0) == 0 and (world.made.CarveSmallHandlesFromPlank or 0) == 0, "Carving did not run")
    assert(mine(p, "Base.Plank") == 6)
end)

test("a rider spends nothing when its producer made nothing, even with planks carried", function()
    reset()
    Options.chainedTraining = function() return true end
    install(carving, sawing)
    world.surface = {}
    local p = survivor({Carving = 1})
    add(p.inventory, KNIFE)
    add(p.inventory, "Base.Saw")
    add(p.inventory, "Base.Plank", 7)
    start(p, "carpentry")
    until_(p, function() return false end, 150)
    stopAll(p)
    assert((p.xpOf.Carving or 0) == 0 and mine(p, "Base.Plank") == 7, "nothing was made, so nothing was ridden")
end)

test("a rider's products go back to the shelf its producer borrowed the logs from", function()
    reset()
    Options.chainedTraining = function() return true end
    install(carving, sawing)
    world.surface = {}
    local p = survivor({Carving = 1})
    add(p.inventory, KNIFE)
    local s = shelf(p)
    local saw = add(s, "Base.Saw")[1]
    add(s, "Base.Log", 9)
    start(p, "carpentry", true)
    assert(until_(p, function() return (world.made.CarveSmallHandlesFromPlank or 0) >= 2 end, 900), "Carving rode on the planks: " .. tostring(C.status(p).message))
    stopAll(p)
    local carried = {}
    for _, item in ipairs(p.inventory.items) do carried[#carried + 1] = item.fullType end
    assert(#p.inventory.items == 1 and p.inventory.items[1].fullType == KNIFE, "only the survivor's own knife is carried: " .. table.concat(carried, ","))
    assert(saw:getContainer() == s and count(s, "Base.SmallHandle") + count(s, "Base.WoodenSpoon") + count(s, "Base.WoodenFork") > 0, "the saw and the products are on the shelf")
end)

test("carried stock that is only the reserve is topped up from the shelf instead of waiting", function()
    reset()
    install(carving)
    world.surface = {}
    local p = survivor({Carving = 1})
    add(p.inventory, KNIFE)
    add(p.inventory, "Base.Plank", 5)
    local s = shelf(p)
    add(s, "Base.Plank", 12)
    start(p, "carving", true)
    assert(until_(p, function() return (world.made.CarveSmallHandlesFromPlank or 0) >= 1 end, 600), "it fetched more: " .. tostring(C.status(p).message))
    stopAll(p)
    assert(mine(p, "Base.Plank") + count(s, "Base.Plank") >= 5, "the last five stay")
end)

test("a loop is begun only when it can be finished, and runs one whole cycle to prove itself before anything else", function()
    reset()
    local sheets = {
        {name = "Weld", time = 100, perks = {MetalWelding = 25}, inHand = true,
            slots = {{types = {"Base.SmallSheet"}, count = 4}, {types = {"Base.Torch"}, count = 2, uses = true}, {types = {"Base.Mask"}, keep = true}},
            outputs = {{type = "Base.Sheet"}}},
        {name = "Split", time = 100, perks = {MetalWelding = 25}, inHand = true,
            slots = {{types = {"Base.Sheet"}}, {types = {"Base.Torch"}, count = 2, uses = true}, {types = {"Base.Mask"}, keep = true}},
            outputs = {{type = "Base.SmallSheet", count = 4}}},
    }
    install(sheets)
    local p = survivor({})
    add(p.inventory, "Base.Sheet", 6)
    start(p, "metalworking")
    until_(p, function() return false end, 40)
    assert(world.crafts == 0, "no torch and no mask: the sheet is not cut, because it could not be welded back")
    local torch = add(p.inventory, "Base.Torch", 1, {uses = 10})[1]
    until_(p, function() return false end, 20)
    assert(world.crafts == 0, "a torch alone is not enough either")
    add(p.inventory, "Base.Mask")
    -- The first cycle: one split, one weld; then it is checked and the loop goes on.
    local function runs() local l = C.stateFor(p).plan.loops; return l and l["Split+Weld"] end
    assert(until_(p, function() return runs() and runs().verified end, 200), "the cycle ran")
    assert(runs().ran.Split == 1 and runs().ran.Weld == 1 and world.crafts == 2, "one whole cycle, then proved: " .. world.crafts)
    assert(not CraftKit.blocked(p, "Split+Weld"))
    stopAll(p)
    assert(mine(p, "Base.Sheet") + mine(p, "Base.SmallSheet") / 4 == 6, "every sheet is still there")
    assert(torch.uses <= 10 and torch.uses % 4 == 2, "the torch spent 4 uses a cycle: " .. torch.uses)
end)

test("a loop that works from the floor: the tires beside the survivor are inputs, and tires the pack could not hold are found on the floor", function()
    reset()
    -- The installed W900 shape (see `tires` above).
    install(tires)
    world.surface = {}
    world.dropOutputs = true
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(world.floor, "Base.OldTire2", 8)
    start(p, "metalworking")
    assert(until_(p, function() return (world.crafts or 0) >= 6 end, 400), "it trained from the floor: " .. tostring(C.status(p).message))
    assert(not CraftKit.blocked(p, "Dismantle_Valu_Double_Tires+Make_Valu_Double_Tires"), "tires on the floor are not tires lost")
    stopAll(p)
    assert(count(world.floor, "Base.OldTire2") + 2 * count(world.floor, "Base.DoubleOldTire2") == 8, "every tire is on the floor, whole or doubled")
    assert(p.xpOf.MetalWelding == 15 * world.crafts)
end)

test("a loop starts from one cycle's inputs: the W900 tire pair with 2 tires and a favourite, which is never used", function()
    reset()
    install(tires)
    world.surface = {}
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(p.inventory, "Base.OldTire2", 2)
    local favourite = add(p.inventory, "Base.OldTire2", 1, {favorite = true})[1]
    start(p, "metalworking")
    assert(until_(p, function() return (world.crafts or 0) >= 4 end, 400), "it trained on one cycle's tires: " .. tostring(C.status(p).message))
    stopAll(p)
    assert(not CraftKit.blocked(p, "Dismantle_Valu_Double_Tires+Make_Valu_Double_Tires"), "no tire was lost")
    -- 2 plain tires and the favourite: the plain two are 1 double or 2 tires, the favourite one more, always.
    local plain, doubles = 0, mine(p, "Base.DoubleOldTire2")
    for _, item in ipairs(p.inventory.items) do
        if item.fullType == "Base.OldTire2" and item ~= favourite then plain = plain + 1 end
    end
    assert(plain + 2 * doubles == 2, "the two plain tires are all there: " .. plain .. " tires, " .. doubles .. " doubles")
    local there = false
    for _, item in ipairs(p.inventory.items) do if item == favourite then there = true end end
    assert(there and favourite:isFavorite(), "the favourite tire was not touched")
    assert(world.made.Make_Valu_Double_Tires >= 2 and world.made.Dismantle_Valu_Double_Tires >= 2, "joined and split at least twice each")
    assert(p.xpOf.MetalWelding == 15 * world.crafts, "15 XP a craft")
end)

test("the W900 row: one plain tire and a favourite are not a cycle's inputs, and the row says it needs 2 Tire - Old; with two, it asks for the table", function()
    reset()
    -- The installed recipe takes only Base.OldTire2, which the game's English translation (ItemName.json) calls "Tire - Old".
    world = W.install(T, recipes(tires), {["Base.OldTire2"] = {displayName = "Tire - Old"}})
    world.known = {}
    CraftKit.reset()
    world.surface = {}
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(p.inventory, "Base.OldTire2", 1)
    add(p.inventory, "Base.OldTire2", 1, {favorite = true})
    start(p, "metalworking")
    until_(p, function() return false end, 40)
    assert(world.crafts == 0, "the favourite is not the second tire")
    local function why()
        CraftKit.forgetChoice()
        local setup, text = CraftKit.choose({player = p, level = 2, cache = {}, plan = {made = {}}, state = {loans = {}}}, "MetalWelding", {loopsOnly = true})
        assert(setup == nil)
        return text
    end
    assert(why():find("needs 2 Tire - Old", 1, true) and not why():find("of one kind", 1, true), why())
    stopAll(p)
    -- Two plain tires but no table: the combine step has all it takes, and what stops it is the surface.
    add(p.inventory, "Base.OldTire2", 1)
    world.surface = nil
    CraftKit.reset()
    assert(why():find("needs a work surface within reach", 1, true), why())
end)

test("a slot of several kinds names the one the loop makes and says 'of one kind'; a fuel slot counts the cycle's burn and the allowance", function()
    reset()
    local Options = require "SecondNature/Autopilot/Options"
    local fuelKeep = Options.fuelKeep
    Options.fuelKeep = function() return 4 end
    -- A synthetic pair: two of either tyre kind make a double, which splits into two of kind A. A burns 3 charcoal a cycle.
    local either = {
        {name = "TestMake", time = 100, perks = {MetalWelding = 15}, inHand = true,
            slots = {{types = {"Base.TyreB", "Base.TyreA"}, count = 2}, {types = {"Base.Charcoal"}, count = 3, line = "item 3 tags[base:charcoal],"}},
            outputs = {{type = "Base.TyreDouble"}}},
        {name = "TestSplit", time = 100, perks = {MetalWelding = 15}, inHand = true, slots = {{types = {"Base.TyreDouble"}}},
            outputs = {{type = "Base.TyreA", count = 2}}},
    }
    world = W.install(T, recipes(either), {["Base.TyreA"] = {displayName = "Tyre A"}, ["Base.TyreB"] = {displayName = "Tyre B"},
        ["Base.Charcoal"] = {displayName = "Charcoal"}})
    world.known = {}
    CraftKit.reset()
    local p = survivor({})
    add(p.inventory, "Base.TyreA", 1)
    add(p.inventory, "Base.Charcoal", 7)
    start(p, "metalworking")
    until_(p, function() return false end, 20)
    assert(world.crafts == 0, "one tyre and 7 charcoal: not a cycle")
    local function why()
        CraftKit.forgetChoice()
        local _, text = CraftKit.choose({player = p, level = 0, cache = {}, plan = {made = {}}, state = {loans = {}}}, "MetalWelding", {loopsOnly = true})
        return text
    end
    -- Two tyres of one kind (named by the kind the loop makes), and the fuel: 3 burnt and 4 kept is 7, which is carried, so only tyres.
    assert(why():find("needs 2 Tyre A of one kind", 1, true) and not why():find("Charcoal", 1, true), why())
    ISTimedActionQueue.clear(p)
    stopAll(p)
    -- Two tyres but 5 charcoal: the fuel is what is short, 3 burnt + 4 kept = 7 are needed.
    for index = #p.inventory.items, 1, -1 do
        if p.inventory.items[index].fullType == "Base.Charcoal" then table.remove(p.inventory.items, index) end
    end
    add(p.inventory, "Base.Charcoal", 5)
    add(p.inventory, "Base.TyreA", 1)
    assert(why():find("7 Charcoal", 1, true), why())
    Options.fuelKeep = fuelKeep
end)

test("a loop never uses up a kind its slot accepts but the loop does not give back: scissors stay while a matching small item is used", function()
    reset()
    -- The shape of ExtractSteelFromSmallItem: a slot that takes the small sheet or scissors (and more), but the loop returns only small sheets.
    install({
        {name = "TestMelt", time = 100, perks = {MetalWelding = 5}, inHand = true,
            slots = {{types = {"Base.TestSmall", "Base.TestScissors"}}}, outputs = {{type = "Base.TestSheet"}}},
        {name = "TestMake", time = 100, perks = {MetalWelding = 5}, inHand = true,
            slots = {{types = {"Base.TestSheet"}}}, outputs = {{type = "Base.TestSmall"}}},
    })
    local p = survivor({})
    local scissors = add(p.inventory, "Base.TestScissors", 1)[1]
    start(p, "metalworking")
    until_(p, function() return false end, 40)
    assert(world.crafts == 0 and mine(p, "Base.TestScissors") == 1, "the only scissors are not melted: " .. tostring(world.crafts))
    add(p.inventory, "Base.TestSmall", 1)
    assert(until_(p, function() return (world.crafts or 0) >= 4 end, 200), "it runs on the small piece: " .. tostring(C.status(p).message))
    stopAll(p)
    assert(mine(p, "Base.TestScissors") == 1 and scissors.container == p.inventory, "the scissors are still there")
    assert(mine(p, "Base.TestSmall") + mine(p, "Base.TestSheet") == 1, "the small piece is whole again")
end)

test("a loop starts from the kind it gives back even when more of other kinds its slot accepts are carried", function()
    reset()
    -- The slot takes five kinds; four are carried 3 each (more than the one small piece), and none of them comes back.
    install({
        {name = "TestMelt", time = 100, perks = {MetalWelding = 5}, inHand = true,
            slots = {{types = {"Base.TestJunk1", "Base.TestJunk2", "Base.TestJunk3", "Base.TestJunk4", "Base.TestSmall"}}},
            outputs = {{type = "Base.TestSheet"}}},
        {name = "TestMake", time = 100, perks = {MetalWelding = 5}, inHand = true,
            slots = {{types = {"Base.TestSheet"}}}, outputs = {{type = "Base.TestSmall"}}},
    })
    local p = survivor({})
    for index = 1, 4 do add(p.inventory, "Base.TestJunk" .. index, 3) end
    add(p.inventory, "Base.TestSmall", 1)
    start(p, "metalworking")
    assert(until_(p, function() return (world.crafts or 0) >= 4 end, 200), "it began from the small piece: " .. tostring(C.status(p).message))
    stopAll(p)
    local junk = 0
    for index = 1, 4 do junk = junk + mine(p, "Base.TestJunk" .. index) end
    assert(junk == 12 and mine(p, "Base.TestSmall") + mine(p, "Base.TestSheet") == 1, "only the loop's own piece was used")
end)

test("what is inside a favourite bag is as protected as the bag", function()
    reset()
    install(pair)
    local p = survivor({})
    local bag = W.item(T, "Base.Bag", {favorite = true})
    bag.kind = "InventoryContainer"
    bag.inventory = T.container(0, 0)
    bag.inventory.containingItem = bag
    T.add(p.inventory, bag)
    for _ = 1, 2 do T.add(bag.inventory, W.item(T, "Base.TestA")) end
    start(p, "metalworking")
    until_(p, function() return false end, 40)
    assert(world.crafts == 0 and #bag.inventory.items == 2, "the two As in the favourite bag are left alone: " .. tostring(world.crafts))
    stopAll(p)
end)

test("a cycle is begun only when what every step makes fits: two tires and a double fit, the double's split does not", function()
    reset()
    install(tires)
    world.surface = {}
    -- Kilograms: a tire 8, the double 15, so the split makes 16. The pack holds 40: two tires carried are 16, 15 more fits, 15 + 16 more does not.
    W.weights["Base.OldTire2"], W.weights["Base.DoubleOldTire2"] = 8, 15
    local p = survivor({MetalWelding = 2})
    local capacity = 40
    function p.inventory:hasRoomFor(_, weight)
        local carried = 0
        for _, item in ipairs(self.items) do carried = carried + (W.weights[item.fullType] or 0) end
        return carried + weight <= capacity
    end
    add(p.inventory, "Base.LugWrench")
    add(p.inventory, "Base.OldTire2", 2)
    start(p, "metalworking")
    until_(p, function() return false end, 60)
    assert(world.crafts == 0, "no cycle that could not finish: " .. tostring(world.crafts))
    capacity = 60
    CraftKit.forgetChoice()
    assert(until_(p, function() return (world.crafts or 0) >= 4 end, 300), "with room it runs: " .. tostring(C.status(p).message))
    stopAll(p)
    W.weights["Base.OldTire2"], W.weights["Base.DoubleOldTire2"] = nil, nil
end)

test("a modded loop found among the loaded recipes starts from one cycle's inputs, 2 of one kind, and keeps looping", function()
    reset()
    install(pair)
    local p = survivor({})
    add(p.inventory, "Base.TestA", 2)
    start(p, "metalworking")
    assert(until_(p, function() return (world.crafts or 0) >= 4 end, 200), "it ran on 2 inputs: " .. tostring(C.status(p).message))
    stopAll(p)
    local joins, splits = world.made.TestJoin or 0, world.made.TestSplit or 0
    assert(joins >= 2 and splits >= 2 and p.xpOf.MetalWelding == 7 * joins + 9 * splits, "XP " .. tostring(p.xpOf.MetalWelding))
    assert(mine(p, "Base.TestA") + 2 * mine(p, "Base.TestB") == 2, "both inputs are still there")
    assert(not CraftKit.blocked(p, "TestJoin+TestSplit"))
end)

test("the vanilla metal sheet loop runs on one spare sheet, and the torch's reserve still holds", function()
    reset()
    -- MakeMetalSheet and MakeSmallMetalSheet as the scripts have them: MetalWelding 4, 25 XP; 4 small sheets and 2 torch uses make a
    -- sheet, a sheet and 2 uses make 4 small sheets (tests/autopilot/stock_craft.lua checks these against the files).
    install({
        {name = "MakeMetalSheet", time = 100, perks = {MetalWelding = 25}, levels = {MetalWelding = 4}, inHand = true,
            slots = {{types = {"Base.SmallSheetMetal"}, count = 4}, {types = {"Base.BlowTorch"}, count = 2, uses = true}, {types = {"Base.WeldingMask"}, keep = true}},
            outputs = {{type = "Base.SheetMetal"}}},
        {name = "MakeSmallMetalSheet", time = 100, perks = {MetalWelding = 25}, levels = {MetalWelding = 4}, inHand = true,
            slots = {{types = {"Base.SheetMetal"}}, {types = {"Base.BlowTorch"}, count = 2, uses = true}, {types = {"Base.WeldingMask"}, keep = true}},
            outputs = {{type = "Base.SmallSheetMetal", count = 4}}},
    })
    local p = survivor({MetalWelding = 4})
    add(p.inventory, "Base.SheetMetal", 1)
    add(p.inventory, "Base.WeldingMask")
    -- A cycle burns 4 uses and the last 5 stay: the split must leave the weld its 2 and the 5 (7), so 9 uses can begin it and 8 cannot.
    local torch = add(p.inventory, "Base.BlowTorch", 1, {uses = 8})[1]
    start(p, "metalworking")
    until_(p, function() return false end, 40)
    assert(world.crafts == 0, "the torch's reserve holds: 8 uses cannot pay a cycle and leave 5")
    torch.uses = 13
    assert(until_(p, function() return (world.crafts or 0) >= 4 end, 300), "one sheet was enough: " .. tostring(C.status(p).message) .. " " .. tostring(C.status(p).plan and C.status(p).plan.entries[1].status) .. " " .. tostring(C.status(p).plan and C.status(p).plan.entries[1].reason) .. " crafts " .. world.crafts)
    until_(p, function() return false end, 40)
    stopAll(p)
    -- 13 uses: cycle 1 leaves 9; cycle 2 splits to 7 and welds to 5, the five kept; a third needs 4 uses and the 5 kept, 9, and 5 are left.
    assert(world.crafts == 4 and torch.uses == 5, "two cycles, 5 uses left: " .. world.crafts .. " crafts, " .. torch.uses .. " uses")
    assert(mine(p, "Base.SheetMetal") + mine(p, "Base.SmallSheetMetal") / 4 == 1, "the sheet is still there")
    assert(p.xpOf.MetalWelding == 100)
end)

-- Heavy products (issue #259) ----------------------------------------------------------------------------------------------
-- The W900 numbers, in kilograms: a Tire - Old and a double tire weigh 15 (media/scripts of workshop mod 3409472393), so the split makes
-- 30 and the join 15. The game's own rules: a craft's products go into the inventory (Actions.addOrDropItem drops one only past the
-- inventory's capacity, 50), Heavy Load hurts at 1.5 x what can be carried, and ISDropWorldItemAction:isValid refuses an item once the
-- square's floor would hold more than 50.
local function heavySurvivor(p, max, other, capacity)
    local function load()
        local total = other
        for _, item in ipairs(p.inventory.items) do total = total + (W.weights[item.fullType] or 0) end
        return total
    end
    function p:getMaxWeight() return max end
    function p:getInventoryWeight() return load() end
    function p:isUnlimitedCarry() return false end
    function p:getCurrentSquare() return self:getSquare() end
    function p.inventory:hasRoomFor(_, weight) return load() + weight <= (capacity or 50) end
    local square = p:getSquare()
    square.floorContainer = world.floor
    local function onFloor()
        local total = 0
        for _, item in ipairs(world.floor.items) do total = total + (W.weights[item.fullType] or 0) end
        return total
    end
    function square:getTotalWeightOfItemsOnFloor() return onFloor() end
    local stock = ISDropWorldItemAction
    ISDropWorldItemAction = {new = function(_, character, item, at)
        local action = T.action(character, "ISDropWorldItemAction", function()
            T.remove(character.inventory, item)
            item.world = T.world(at)
            T.add(at.floorContainer, item)
        end)
        function action:isValid()
            if at:getTotalWeightOfItemsOnFloor() + (W.weights[item.fullType] or 0) > 50 then return false end
            return character.inventory:contains(item)
        end
        return action
    end}
    return load, onFloor, function() ISDropWorldItemAction = stock end
end
local function tireWeights()
    W.weights["Base.OldTire2"], W.weights["Base.DoubleOldTire2"], W.weights["Base.LugWrench"] = 15, 15, 1
end
local function noWeights()
    for _, kind in ipairs({"Base.OldTire2", "Base.DoubleOldTire2", "Base.LugWrench", "Base.Junk", "Base.TestB"}) do W.weights[kind] = nil end
end
local function tiresOf(p)
    return count(world.floor, "Base.OldTire2") + 2 * count(world.floor, "Base.DoubleOldTire2")
        + mine(p, "Base.OldTire2") + 2 * mine(p, "Base.DoubleOldTire2")
end

test("a floor loop's heavy products are set down at once: a survivor who carries 20 kg, with 11.8 kg on them, keeps looping and loses no tire", function()
    reset()
    install(tires)
    world.surface = {}
    tireWeights()
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(world.floor, "Base.DoubleOldTire2", 1)
    -- 10.8 kg of other things and the 1 kg wrench: 11.8 kg of 20.
    local load, onFloor, restore = heavySurvivor(p, 20, 10.8)
    local worst = 0
    start(p, "metalworking")
    local ok = until_(p, function() worst = math.max(worst, load()); return world.crafts >= 6 end, 600)
    assert(ok, "it kept looping: " .. tostring(C.status(p).message) .. " after " .. world.crafts .. " crafts")
    -- One craft's products at most are ever carried on top of the 11.8: the split's two tires, 30 kg, make 41.8.
    assert(worst <= 41.8 + 0.001, "never more than one craft's products carried at once: " .. worst)
    -- Cut right after a craft, before its products were set down (a care break): 26.8 of 20 are carried. The next step sets them down
    -- before it makes anything, and the loop goes on.
    local before = world.crafts
    ISTimedActionQueue.clear(p)
    assert(load() > 20, "the cut left the products carried: " .. load())
    assert(until_(p, function() worst = math.max(worst, load()); return load() <= 20 end, 100), "it set them down: " .. load())
    assert(world.crafts == before, "before making anything more: " .. world.crafts - before .. " more crafts")
    assert(until_(p, function() return world.crafts >= before + 2 end, 200), "and the loop goes on: " .. tostring(C.status(p).message))
    stopAll(p)
    restore()
    assert(load() <= 20, "nothing heavy is left carried: " .. load())
    assert(tiresOf(p) == 2, "no tire was lost: " .. tiresOf(p))
    assert(onFloor() <= 50, "the square holds no more than 50")
    noWeights()
end)

test("a Stop between a craft and its setting down sets the products down too", function()
    reset()
    install(tires)
    world.surface = {}
    tireWeights()
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(world.floor, "Base.DoubleOldTire2", 1)
    local load, _, restore = heavySurvivor(p, 20, 10.8)
    start(p, "metalworking")
    -- Until the first craft has made its products: they are carried (41.8 of 20) and the set-down is still queued.
    assert(until_(p, function() return world.crafts >= 1 end, 200), "a craft was made")
    assert(load() > 20, "the products are carried past the limit: " .. load())
    C.stop(p)
    ISTimedActionQueue.clear(p)
    stopAll(p)
    restore()
    assert(load() <= 20, "the Stop's restore set the products down: " .. load())
    assert(tiresOf(p) == 2 and mine(p, "Base.OldTire2") == 0, "the tires lie beside the survivor: " .. tiresOf(p))
    assert(not Receipt.owed(p), "nothing is owed after it")
    noWeights()
end)

test("a craft that cannot be done from the floor is not made when its products would hurt: 25 + 10 of 20 kg is refused, 15 + 10 is made", function()
    reset()
    install(pair)
    W.weights["Base.TestB"] = 10
    local p = survivor({})
    add(p.inventory, "Base.TestA", 8)
    local _, _, restore = heavySurvivor(p, 20, 25)
    start(p, "metalworking")
    until_(p, function() return false end, 60)
    -- Heavy Load hurts from 1.5 x 20 = 30 kg; 25 + 10 is 35.
    assert(world.crafts == 0, "nothing was made at 25 + 10 of 20 kg: " .. world.crafts)
    local row = C.status(p).plan.entries[1]
    assert(tostring(row.reason):find("too heavy to carry", 1, true), "the row says why: " .. tostring(row.reason))
    stopAll(p)
    restore()
    -- 15 + 10 is 25: past what is carried, not yet hurting, so it is made.
    reset()
    install(pair)
    W.weights["Base.TestB"] = 10
    p = survivor({})
    add(p.inventory, "Base.TestA", 8)
    _, _, restore = heavySurvivor(p, 20, 15)
    start(p, "metalworking")
    assert(until_(p, function() return world.crafts >= 1 end, 100), "made at 15 + 10 of 20 kg")
    stopAll(p)
    restore()
    noWeights()
end)

test("a floor craft whose products the square cannot take is not made: 45 kg lying there, 30 more would pass the 50", function()
    reset()
    install(tires)
    world.surface = {}
    tireWeights()
    W.weights["Base.Junk"] = 10
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(world.floor, "Base.DoubleOldTire2", 1)
    add(world.floor, "Base.Junk", 3)
    -- 16 kg of 20 carried: the split's 30 would hurt (46 of 30), and set down there they would pass the 50.
    local load, _, restore = heavySurvivor(p, 20, 15)
    start(p, "metalworking")
    until_(p, function() return false end, 80)
    -- 15 (the double) + 30 (3 Junk) lie on the square: the split's 30 would make 75, and 60 once the double is used up.
    assert(world.crafts == 0, "nothing was made: " .. world.crafts)
    assert(load() == 16, "nothing is carried: " .. load())
    local row = C.status(p).plan.entries[1]
    assert(tostring(row.reason):find("floor", 1, true), "the row says why: " .. tostring(row.reason))
    stopAll(p)
    restore()
    noWeights()
end)

test("a floor craft is judged by its anchor being neither carried nor beside the survivor, not by a container the game still names", function()
    reset()
    install(tires)
    world.surface = {}
    world.staleFloor = true
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(world.floor, "Base.DoubleOldTire2", 1)
    start(p, "metalworking")
    assert(until_(p, function() return world.crafts >= 6 end, 400), "it kept looping on what lies on the floor: " .. tostring(C.status(p).message))
    assert(not CraftKit.blocked(p, "Dismantle_Valu_Double_Tires+Make_Valu_Double_Tires"), "the loop was not set aside as making nothing")
    stopAll(p)
    assert(p.xpOf.MetalWelding == 15 * world.crafts, "15 XP a craft")
end)

-- Follow-up (review of #259) -------------------------------------------------------------------------------------------------
-- Actions are driven the way the game runs them: update() every tick, perform() only when it ends (an action with no end of its own,
-- maxTime -1, ends by forceComplete from update).
local function drive(p)
    step(p)
    local a = head(p)
    if a and a.Type ~= "ISQueueActionsAction" then
        if a.update then a:update() end
        if head(p) == a and a.maxTime ~= -1 then act(a) end
    end
end
local function driveUntil(p, done, limit)
    for _ = 1, limit or 400 do
        drive(p)
        if done() then return true end
    end
    return false
end

test("the set-down actions belong to the plan: driven by update() they are never read as the player taking over, and Stop clears them", function()
    reset()
    install(tires)
    world.surface = {}
    tireWeights()
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(world.floor, "Base.DoubleOldTire2", 1)
    local load, _, restore = heavySurvivor(p, 20, 10.8)
    start(p, "metalworking")
    local waited, foreign = false, false
    assert(driveUntil(p, function()
        if tostring(C.status(p).message):find("Waiting for your action", 1, true) then waited = true end
        local a = head(p)
        if a and not a.secondNatureOwner then foreign = true end
        return world.crafts >= 4
    end, 600), "the loop ran: " .. tostring(C.status(p).message))
    assert(not waited and not foreign, "no action of the plan was read as the player's: waited " .. tostring(waited) .. ", foreign " .. tostring(foreign))
    -- Stop while a set-down is queued: nothing of it stays in the queue.
    C.stop(p)
    assert(#Q.getTimedActionQueue(p).queue == 0, "Stop left " .. #Q.getTimedActionQueue(p).queue .. " actions queued")
    stopAll(p)
    restore()
    noWeights()
end)

test("only the products the craft made are set down: the survivor's own tire of the same kind stays carried after a Stop", function()
    reset()
    install(tires)
    world.surface = {}
    tireWeights()
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(p.inventory, "Base.OldTire2", 1)
    add(world.floor, "Base.DoubleOldTire2", 1)
    -- 15 kg tire + 1 kg wrench carried of 20; the split's two tires make 46.
    local load, _, restore = heavySurvivor(p, 20, 0, 200)
    start(p, "metalworking")
    assert(driveUntil(p, function() return world.crafts >= 1 end, 200), "the split was made")
    assert(mine(p, "Base.OldTire2") == 3, "three tires are carried: " .. mine(p, "Base.OldTire2"))
    C.stop(p)
    ISTimedActionQueue.clear(p)
    stopAll(p)
    restore()
    assert(mine(p, "Base.OldTire2") == 1, "the survivor's own tire is still carried: " .. mine(p, "Base.OldTire2"))
    assert(count(world.floor, "Base.OldTire2") == 2, "the two made lie beside the survivor: " .. count(world.floor, "Base.OldTire2"))
    noWeights()
end)

test("products that arrive after a Stop, one on each tick (a server), are still set down, and the receipt is kept until they are", function()
    reset()
    install(tires)
    world.surface = {}
    world.late = true
    tireWeights()
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(world.floor, "Base.DoubleOldTire2", 1)
    local load, _, restore = heavySurvivor(p, 20, 10.8)
    start(p, "metalworking")
    assert(driveUntil(p, function() return world.crafts >= 1 end, 200), "the split was made")
    assert(mine(p, "Base.OldTire2") == 0 and #world.arriving == 2, "nothing has arrived yet")
    C.stop(p)
    ISTimedActionQueue.clear(p)
    -- The first tire arrives; the receipt must still be open (the second is on its way).
    world.arrive(p, 1)
    for _ = 1, 3 do drive(p) end
    assert(Receipt.owed(p), "the receipt stays open while a product is still to come")
    world.arrive(p, 1)
    assert(driveUntil(p, function() return not Receipt.owed(p) end, 120), "it settles once both are down")
    restore()
    assert(mine(p, "Base.OldTire2") == 0 and count(world.floor, "Base.OldTire2") == 2, "both tires lie beside the survivor")
    assert(load() <= 20, "the survivor is within the limit: " .. load())
    world.late = nil
    noWeights()
end)

test("a set-down that the square cannot take (it filled meanwhile) stays owed and is done once there is room; leaving the square cancels it", function()
    reset()
    install(tires)
    world.surface = {}
    tireWeights()
    W.weights["Base.Junk"] = 10
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(world.floor, "Base.DoubleOldTire2", 1)
    local load, onFloor, restore = heavySurvivor(p, 20, 10.8)
    -- While the craft runs, someone fills the square: 4 Junk is 40, and a 15 kg tire would make 55.
    local junk
    world.after = function() junk = add(world.floor, "Base.Junk", 4) end
    start(p, "metalworking")
    assert(driveUntil(p, function() return world.crafts >= 1 end, 200), "the split was made")
    world.after = nil
    for _ = 1, 20 do drive(p) end
    assert(mine(p, "Base.OldTire2") == 2 and load() > 20, "the tires could not be placed: " .. mine(p, "Base.OldTire2"))
    C.stop(p)
    ISTimedActionQueue.clear(p)
    for _ = 1, 40 do drive(p) end
    assert(Receipt.owed(p) and mine(p, "Base.OldTire2") == 2, "still owed, still carried, the receipt kept")
    -- Room again.
    for _, item in ipairs(junk) do T.remove(world.floor, item) end
    assert(driveUntil(p, function() return not Receipt.owed(p) end, 120), "set down once there is room")
    assert(mine(p, "Base.OldTire2") == 0 and onFloor() <= 50, "both are down and the square holds no more than 50")
    restore()
    -- A survivor who has left the square the products were made on places nothing there.
    reset()
    install(tires)
    tireWeights()
    p = survivor({MetalWelding = 2})
    local _, _, restore2 = heavySurvivor(p, 20, 10.8)
    local Carry = require "SecondNature/Autopilot/Carry"
    Carry.owe(p, "metalworking", {["Base.OldTire2"] = true}, 1)
    local placer = Carry.placer(p, "metalworking", 1)
    ISTimedActionQueue.add(placer)
    add(p.inventory, "Base.OldTire2", 1)
    local elsewhere = T.square(5, 5)
    p.square = elsewhere
    placer:update()
    assert(#Q.getTimedActionQueue(p).queue == 0 and mine(p, "Base.OldTire2") == 1, "nothing was placed from a square it had left")
    restore2()
    noWeights()
end)

test("a heavy product is set down only when carrying it would hurt or it is itself heavy: a survivor already over the limit keeps light products, and a full floor is no reason to refuse", function()
    local floorPair = {{name = "TestJoinF", time = 100, perks = {MetalWelding = 7}, inHand = true, floor = true, slots = {{types = {"Base.TestA"}, count = 2}},
        outputs = {{type = "Base.TestB"}}}, {name = "TestSplitF", time = 100, perks = {MetalWelding = 9}, inHand = true, floor = true,
        slots = {{types = {"Base.TestB"}}}, outputs = {{type = "Base.TestA", count = 2}}}}
    -- A 2 kg product: not heavy, and 24 of 20 is not 30. The survivor is over the limit with unrelated things (22 of 20): the square is free.
    reset()
    install(floorPair)
    W.weights["Base.TestB"] = 2
    local p = survivor({})
    add(p.inventory, "Base.TestA", 8)
    local _, _, restore = heavySurvivor(p, 20, 22)
    start(p, "metalworking")
    local down = false
    assert(driveUntil(p, function() down = down or count(world.floor, "Base.TestB") > 0; return world.crafts >= 2 end, 300),
        "it kept crafting: " .. tostring(C.status(p).message))
    assert(not down, "a light product was not set down")
    stopAll(p)
    restore()
    -- A 12 kg product (heavy: more than half of 20) at 22 of 20 would not hurt: the square is full (50 of Junk), which is no reason to
    -- refuse it; it is carried.
    reset()
    install(floorPair)
    W.weights["Base.TestB"], W.weights["Base.Junk"] = 12, 10
    p = survivor({})
    add(p.inventory, "Base.TestA", 8)
    _, _, restore = heavySurvivor(p, 20, 10)
    add(world.floor, "Base.Junk", 5)
    start(p, "metalworking")
    down = false
    assert(driveUntil(p, function() down = down or count(world.floor, "Base.TestB") > 0; return world.crafts >= 2 end, 300),
        "a full floor did not stop it: " .. tostring(C.status(p).message))
    assert(not down, "it was carried")
    stopAll(p)
    restore()
    noWeights()
end)

test("a floor craft's inputs that it uses up are credited: the W900 double beside 10 kg of clutter is not 55", function()
    reset()
    install(tires)
    world.surface = {}
    tireWeights()
    W.weights["Base.Junk"] = 10
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(world.floor, "Base.DoubleOldTire2", 1)
    add(world.floor, "Base.Junk", 1)
    local load, onFloor, restore = heavySurvivor(p, 20, 10.8)
    start(p, "metalworking")
    -- 15 + 10 lie there; the split uses the double up, so 10 + 30 = 40 is what the square holds after.
    assert(driveUntil(p, function() return world.crafts >= 2 end, 300), "the loop ran: " .. tostring(C.status(p).message))
    assert(onFloor() <= 50, "the square never holds more than 50: " .. onFloor())
    stopAll(p)
    restore()
    noWeights()
end)

test("what a craft uses up of what is carried is credited when judging what hurts", function()
    reset()
    install(tires)
    tireWeights()
    W.weights["Base.TestB"] = 14
    local p = survivor({})
    add(p.inventory, "Base.DoubleOldTire2", 1)
    -- 10 kg of other things and the 15 kg double carried (25 of 20); a recipe that uses the double up and makes 14 kg: 39 would hurt
    -- (30), but with the double gone it is 24.
    local _, _, restore = heavySurvivor(p, 20, 10)
    local Carry = require "SecondNature/Autopilot/Carry"
    local rec = {slots = {{types = {"Base.DoubleOldTire2"}, count = 1}}}
    local verdict = Carry.verdict(p, 14, 0, 0, rec, 0, true)
    assert(verdict == "carry", "carried: " .. tostring(verdict))
    assert(Carry.verdict(p, 14, 0, 0, {slots = {}}, 0, true) == nil, "without the credit it would hurt")
    restore()
    noWeights()
end)

test("a product the next recipe needs from what is carried is not set down: Carpentry's planks stay for its Carving rider, which earns XP", function()
    reset()
    Options.chainedTraining = function() return true end
    -- The installed SawLogs is done from the floor too; a log is 9 kg and a plank 3 (media/scripts/generated/items).
    local saw = {name = "SawLogs", time = 150, perks = {Woodwork = 5}, inHand = true, floor = true,
        slots = {{types = {"Base.Saw"}, keep = true}, {types = {"Base.Log"}}}, outputs = {{type = "Base.Plank", count = 3}}}
    install(carving, saw)
    world.surface = {}
    CraftKit.reset()
    assert(CraftKit.catalog().byName.SawLogs.setDown == false, "carving takes planks from what is carried, so they are not set down")
    W.weights["Base.Log"], W.weights["Base.Plank"] = 9, 3
    local p = survivor({Carving = 1})
    add(p.inventory, KNIFE)
    add(p.inventory, "Base.Saw")
    add(p.inventory, "Base.Log", 7)
    -- 63 kg of logs of 60: past what can be carried, as in the review's case.
    local _, _, restore = heavySurvivor(p, 60, 0, 100)
    start(p, "carpentry")
    assert(until_(p, function() return (p.xpOf.Carving or 0) > 0 end, 600), "Carving trained from the planks: "
        .. tostring(C.stateFor(p).plan.riders[1] and C.stateFor(p).plan.riders[1].reason))
    assert(count(world.floor, "Base.Plank") == 0, "no plank was set down")
    stopAll(p)
    restore()
    W.weights["Base.Log"], W.weights["Base.Plank"] = nil, nil
end)

test("a carried-only recipe that pays no XP does not stop products being set down: the installed CutUpTire takes a Tire - Old and pays nothing", function()
    reset()
    -- recipes.txt CutUpTire: AnySurfaceCraft, SkillRequired Strength:4, no xpAward, takes a tire and makes 4 tire pieces.
    install(tires, {name = "CutUpTire", time = 100, levels = {Strength = 4}, surface = true, slots = {{types = {"Base.OldTire2"}}},
        outputs = {{type = "Base.TirePiece", count = 4}}})
    CraftKit.reset()
    local byName = CraftKit.catalog().byName
    assert(byName.Dismantle_Valu_Double_Tires.setDown == true, "the split's tires may be set down: " .. tostring(byName.Dismantle_Valu_Double_Tires.setDown))
    assert(byName.Make_Valu_Double_Tires.setDown == true)
end)

test("moving away does not make an unmade craft: with the loot window on another square, the untouched anchor is not 'gone'", function()
    reset()
    install(tires)
    world.surface = {}
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(world.floor, "Base.DoubleOldTire2", 1)
    start(p, "metalworking")
    local queued = false
    for _ = 1, 60 do
        step(p)
        local a = head(p)
        if a and a.Type == "ISHandcraftAction" then queued = true; break end
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
    end
    assert(queued, "the craft was queued")
    -- The survivor walks off before it runs: the loot window now shows the new square, where nothing lies.
    local old = world.floor
    world.floor = T.container(7, 7)
    p.square = world.floor.square
    ISTimedActionQueue.clear(p)
    for _ = 1, 3 do step(p) end
    local plan = C.stateFor(p).plan
    assert(world.crafts == 0, "no craft was made: " .. world.crafts)
    assert(((plan and plan.done) or {}).metalworking == nil, "and none is counted as done: " .. tostring(plan and plan.done and plan.done.metalworking))
    world.floor = old
    stopAll(p)
end)

test("the plan notes placement requests, never a successful location on submission", function()
    reset()
    install(tires)
    world.surface = {}
    tireWeights()
    local p = survivor({MetalWelding = 2})
    add(p.inventory, "Base.LugWrench")
    add(world.floor, "Base.DoubleOldTire2", 1)
    local _, _, restore = heavySurvivor(p, 20, 10.8)
    start(p, "metalworking")
    assert(driveUntil(p, function() return world.crafts >= 2 end, 300), "the loop ran")
    local said = table.concat(C.stateFor(p).plan.notes or {}, " ")
    assert(said:find("Set down requested", 1, true) and said:find("placement not confirmed", 1, true), "not proof: " .. said)
    local legacy = require("SecondNature/Autopilot/Carry").differences({placed = {["Base.TestB"] = 1}})
    assert(legacy[1]:find("placement not confirmed", 1, true), "an old request is not evidence either")
    C.stop(p)
    ISTimedActionQueue.clear(p)
    stopAll(p)
    restore()
    noWeights()
end)

test("sharpening and mending, where both inputs are tools, are offered when the game says the item needs it", function()
    reset()
    local dull = true
    install({{name = "SharpenBlade", time = 300, perks = {Maintenance = 5}, inHand = true, when = function() return dull end,
        slots = {{types = {"Base.Whetstone"}, keep = true}, {types = {"Base.Blade"}, keep = true}}, outputs = {}}})
    world.after = function() dull = false end
    local p = survivor({})
    add(p.inventory, "Base.Whetstone")
    add(p.inventory, "Base.Blade")
    start(p, "maintenance")
    assert(until_(p, function() return world.crafts >= 1 end, 100), "the dull blade was sharpened: " .. tostring(C.status(p).message))
    until_(p, function() return false end, 40)
    assert(world.crafts == 1 and p.xpOf.Maintenance == 5, "once, for the recipe's 5 XP, and no more when it is sharp")
    stopAll(p)
    world.after = nil
end)

test("a recipe that maps what it takes to what it makes returns its products too: a rabbit's meat goes back to the shelf", function()
    reset()
    install({{name = "ButcherSmallAnimal", time = 100, perks = {Butchering = 10}, inHand = true, vague = true, mapped = {["Base.Rabbit"] = "Base.RabbitMeat"},
        slots = {{types = {KNIFE}, keep = true}, {types = {"Base.Rabbit"}}}, outputs = {}}})
    local p = survivor({})
    local s = shelf(p)
    add(s, KNIFE)
    add(s, "Base.Rabbit", 11)
    start(p, "butchering", true)
    assert(until_(p, function() return (world.crafts or 0) >= 3 end, 500), "it butchered: " .. tostring(C.status(p).message))
    stopAll(p)
    assert(count(p.inventory, "Base.RabbitMeat") == 0 and #p.inventory.items == 0, "nothing is left carried")
    assert(count(s, "Base.RabbitMeat") == world.crafts and count(s, "Base.Rabbit") == 11 - world.crafts, "the meat is on the shelf with the rabbits left")
end)

test("the choice stands for a moment, and is made again after it has passed", function()
    reset()
    install(carving)
    world.surface = {}
    local p = survivor({Carving = 1})
    add(p.inventory, KNIFE)
    add(p.inventory, "Base.Plank", 8)
    local plan, state = {made = {}}, {loans = {}}
    local function ask() return CraftKit.choose({player = p, level = 1, cache = {}, plan = plan, state = state}, "Carving") end
    local first = ask()
    assert(first and ask() == first, "the same answer within a moment")
    T.now = T.now + 2000
    assert(ask() ~= first, "a new look after it has passed")
end)

-- A plan does not act on a partial answer. The pair above is a loop on As; TestStamp uses up an A for 8 XP, which the loop would not
-- (its Join takes two As and its Split gives them back). With 1100 recipes of no relation the search takes many steps, and while it goes
-- the loop is not found: a plan that acted then would craft the As one recipe at a time, or fetch As for a recipe, before the loop that
-- reuses them is known.
test("while the search for loops goes on, the plan waits and says it is still looking; once it is whole, the loop is chosen over the stamp", function()
    reset()
    local stamp = {name = "TestStamp", time = 100, perks = {MetalWelding = 8}, inHand = true, slots = {{types = {"Base.TestA"}}}, outputs = {{type = "Base.TestC"}}}
    local filler = {}
    for n = 1, 1100 do
        filler[n] = {name = "TestFill" .. n, time = 10, perks = {}, inHand = true, slots = {{types = {"Base.F" .. n}}}, outputs = {{type = "Base.G" .. n}}}
    end
    install(pair, stamp, filler)
    local p = survivor({})
    add(p.inventory, "Base.TestA", 8)
    local clock = 0
    local tick = getTimestampMs
    getTimestampMs = function() clock = clock + 1; return clock end
    local function ctx() return {player = p, level = 0, cache = {}, plan = {made = {}}, state = {loans = {}}} end
    local choose, need = asking.choose, asking.need
    CraftKit.reset()
    -- Frames pass (the search runs its few milliseconds in each) while the plan asks every one of them: it never gets an answer, and never
    -- a want to fetch As with.
    local asked = 0
    for _ = 1, 3 do
        CraftKit.forgetChoice()
        local setup, why = choose(ctx(), "MetalWelding")
        local want, wantWhy = need(ctx(), "MetalWelding")
        assert(setup == nil and why == "Still looking for loops in the game's recipes.", "choose: " .. tostring(setup and setup.rec.name) .. " " .. tostring(why))
        assert(want == nil and wantWhy == why, "need: " .. tostring(want) .. " " .. tostring(wantWhy))
        asked = asked + 1
        Work.endFrame(); Work.tick(10, 4)
        assert(CraftKit.loopsPending(), "1100 recipes are not done in " .. asked .. " frames")
    end
    for _ = 1, 2000 do
        if not CraftKit.loopsPending() then break end
        Work.endFrame(); Work.tick(10, 4)
    end
    assert(not CraftKit.loopsPending(), "the search never ends")
    CraftKit.forgetChoice()
    local setup = choose(ctx(), "MetalWelding")
    assert(setup and setup.loop and setup.loop.key == "TestJoin+TestSplit", "with the whole answer the loop is chosen: " .. tostring(setup and setup.rec.name))
    getTimestampMs = tick
    CraftKit.reset()
end)

print("PASS " .. passes .. " craft cases")
