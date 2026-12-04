-- The crafting skills as plan entries, end to end: the real Controller, Recovery, Runner, Registry entries, CraftKit, Chain, Receipt
-- and Saved over the contract doubles. The game is a double where crafting touches it (tests/craft_world.lua: recipes that read out as
-- CraftRecipe does, the game's can-craft test over them, the craft action). The recipes are the installed Carving scripts (names,
-- levels, XP, times, inputs and outputs copied from media/scripts/generated/recipes; tests/stock_craft.lua compares them with the
-- files) and a test-only pair that nothing in the code knows. Every expectation is worked out by hand or from those numbers.
AutoMindfulContractHarnessOnly = true
if loadTest then loadTest("contracts.lua") else assert(loadfile("tests/contracts.lua"))() end
AutoMindfulContractHarnessOnly = nil
local W = loadTest and loadTest("craft_world.lua") or assert(loadfile("tests/craft_world.lua"))()
local T, C, Q = AutoMindfulTest, AutoMindfulTest.controller, ISTimedActionQueue
local Options = require "AutoMindful/Options"
local Presence = require "AutoMindful/Presence"
local Recovery = require "AutoMindful/Recovery"
local Receipt = require "AutoMindful/Receipt"
local Registry = require "AutoMindful/Registry"
local IdleTraining = require "AutoMindful/IdleTraining"
local CraftKit = require "AutoMindful/CraftKit"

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
    local mark = add(p.inventory, "Base.TestA", 4)
    start(p, "metalworking")
    assert(until_(p, function() return (world.crafts or 0) >= 6 end, 200), "the loop ran: " .. tostring(C.status(p).message) .. " | " .. tostring(C.status(p).plan and C.status(p).plan.entries[1].status)
        .. " " .. tostring(C.status(p).plan and C.status(p).plan.entries[1].reason) .. " crafts " .. tostring(world.crafts))
    -- Join: 2 As for a B (7 XP). Split: a B for 2 As (9 XP). Six crafts is three cycles when it started with the join.
    local joins, splits = world.made.TestJoin or 0, world.made.TestSplit or 0
    assert(p.xpOf.MetalWelding == 7 * joins + 9 * splits and joins >= 2 and splits >= 2, "XP " .. tostring(p.xpOf.MetalWelding))
    stopAll(p)
    -- Only 4 As, below the five kept of a kind: a loop gives its inputs back, so the rule does not stop it. Whole cycles end as they began.
    local as, bs = mine(p, "Base.TestA"), mine(p, "Base.TestB")
    assert(as + 2 * bs == 4, "nothing was lost: " .. as .. " As and " .. bs .. " Bs")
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
    add(p.inventory, "Base.TestA", 4)
    start(p, "metalworking")
    until_(p, function() return CraftKit.blocked(p, "TestJoin+TestSplit") ~= nil end, 200)
    local reason = CraftKit.blocked(p, "TestJoin+TestSplit")
    -- 4 As: join, join (2 Bs), split (2 As, one destroyed: 1), split (3, one destroyed: 2). The first whole cycle, two joins and two
    -- splits, ended with 2 As where it began with 4.
    assert(reason and reason:find("2 fewer", 1, true) and reason:find("TestA", 1, true), tostring(reason))
    local crafts = world.crafts
    for _ = 1, 40 do step(p) local a = head(p); if a and a.Type ~= "ISQueueActionsAction" then act(a) end end
    assert(world.crafts == crafts, "no more crafts after it was set aside: " .. world.crafts .. " vs " .. crafts)
    local noted = false
    for _, note in ipairs(C.status(p).plan.notes or {}) do if note:find("Set aside the loop", 1, true) then noted = true end end
    assert(noted, "the plan says it set the loop aside")
    stopAll(p)
    -- The reason is kept with the survivor, so a later session does not try it again.
    assert(p:getModData().AutoMindfulLoops["TestJoin+TestSplit"] == reason)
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
    assert(#plan.riders == 1 and plan.riders[1].id == "carving" and plan.riders[1].producer == "carpentry", "Carving is Carpentry's rider")
    assert(Registry.get("carpentry") and plan.entries[1].id == "carpentry" and #plan.entries == 1, "the rider is not a plan entry")
    assert(until_(p, function() return (p.xpOf.Carving or 0) > 0 end, 400), "Carving trained from the planks: " .. tostring(C.status(p).plan.entries[1].status)
        .. " " .. tostring(C.status(p).plan.entries[1].reason) .. " | rider " .. tostring(plan.riders[1].status) .. " " .. tostring(plan.riders[1].reason)
        .. " | sawn " .. tostring(world.made.SawLogs) .. " planks " .. mine(p, "Base.Plank") .. " phase " .. tostring(C.stateFor(p).phase))
    assert((world.made.SawLogs or 0) == 2, "the two spare logs were sawn first: 7 logs, the last 5 kept")
    local status = C.status(p).plan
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

print("PASS " .. passes .. " craft cases")
