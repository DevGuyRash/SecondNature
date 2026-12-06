-- What a broad search asks again and again, and what the loot builder does before its first step and in each step. Expected values are worked out by hand from the request (how many
-- categories there are, which of two items was seen, the order the tables hold their entries in), never from the code under test.
--   lua5.1 tests/map/perf_search_loot.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

local Loot = require "SecondNature/Map/Loot"
local Items = require "SecondNature/Map/Items"
local Search = require "SecondNature/Map/Search"
local Memory = require "SecondNature/Core/World/Memory"
T.quietLog()

T.installGame()

-- Search: a category is translated once for the query -----------------------------------------------
test("a search that matches many items of three categories translates three category names", function()
    local rows = {}
    for i = 1, 30 do rows[i] = T.item("Thing " .. i, "Base.Thing" .. i, ({ "Tool", "Food", "Weapon" })[i % 3 + 1]) end
    local step = Items.builder(T.list(rows))
    while not step() do end
    Memory.reset()
    local asked = {}
    getTextOrNull = function(key) asked[#asked + 1] = key return "T:" .. key end
    local job = Search.job("thing", 0, 0, 60, { now = 10 })
    while not job.step() do end
    getTextOrNull = nil
    eq(#asked, 3, "a call for each of the three categories, not for each of the 30 items")
    eq(#job.results, 30)
    eq(job.labels["Tool"], "T:IGUI_ItemCat_Tool")
    eq(job.labels["Food"], "T:IGUI_ItemCat_Food")
    eq(job.facets.cat["Tool"], 10, "the facet still counts each item")
end)

test("an item that was seen ranks above one that was not, of the same name quality", function()
    local rows = { T.item("Pan Aa", "Base.PanA", "Tool"), T.item("Pan Zz", "Base.PanZ", "Tool") }
    local step = Items.builder(T.list(rows))
    while not step() do end
    Memory.reset()
    -- Two names of the same length that both start with the word asked for: nothing but the seen bonus (0.6 off the score) separates them,
    -- and with none the one met first (Pan Aa) comes first.
    local before = Search.run("pan", 0, 0, 10, { now = 10 })
    eq(before[1].title, "Pan Aa", "nothing seen: in the order they are met")
    Memory.observe({ key = "k", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.PanZ"] = 2 }, count = 2, at = 8 }, true)
    local after = Search.run("pan", 0, 0, 10, { now = 10 })
    eq(after[1].title, "Pan Zz", "the seen one first") eq(after[1].seen, 2) eq(after[2].seen, 0)
    eq(after[1].score, after[2].score - 0.6, "by the seen bonus of 0.6")
end)

-- Loot: the tasks are found as the steps need them ----------------------------------------------------
-- The order the tables give their entries in is their own: `pairs` over the procedural lists, then over the suburbs (a
-- bag for a room that has rolls, else each of its containers), then over the vehicles and their parts.
test("the loot builder reads the lists and places in the tables' own order", function()
    local function e(item) return { rolls = 1, items = { item, 10 } } end
    local env = { procedural = { PA = e("A"), PB = e("B"), PC = e("C"), skipped = 3 }, suburbs = { kitchen = { counter = e("D"), fridge = e("E"), plain = 4 }, bag = e("F"),
        garage = { crate = { procedural = true, procList = { { name = "PA" } } }, shelf = e("G") }, scalar = 7 }, vehicles = { { car = { Normal = { trunk = e("H"), door = e("I") } }, bike = { Normal = 3 }, boat = 5 } },
        modifier = function() return 1 end }
    local want, places = {}, {}
    for key, def in pairs(env.procedural) do if type(def) == "table" then want[#want + 1] = key end end
    for room, def in pairs(env.suburbs) do
        if type(def) == "table" then
            if def.rolls then want[#want + 1] = "bag/" .. room places[#places + 1] = "bag " .. room
            else
                for container, inner in pairs(def) do
                    if type(inner) == "table" then
                        if inner.items then want[#want + 1] = room .. "/" .. container end
                        if inner.items or inner.procedural then places[#places + 1] = room .. "/" .. container end
                    end
                end
            end
        end
    end
    for name, def in pairs(env.vehicles[1]) do
        if type(def) == "table" and type(def.Normal) == "table" then
            for part, inner in pairs(def.Normal) do
                if type(inner) == "table" and inner.items then want[#want + 1] = "vehicle/" .. name .. "/" .. part places[#places + 1] = "vehicle " .. name .. "/" .. part end
            end
        end
    end
    T.build(env)
    local got = {}
    for i, list in ipairs(Loot.order) do got[i] = list.key end
    eq(table.concat(got, ","), table.concat(want, ","), "lists in the order they were made")
    local at = {}
    for i, p in ipairs(Loot.places) do
        at[i] = p.bag and ("bag " .. p.bag) or p.vehicle and ("vehicle " .. p.vehicle .. "/" .. p.part) or (p.room .. "/" .. p.container)
    end
    -- The procedural lists have no place of their own; the order of the others is the tables'.
    eq(table.concat(at, ","), table.concat(places, ","), "places in the order they were made")
    -- Empty and missing tables are a build of nothing.
    T.build({})
    eq(#Loot.order, 0) eq(Loot.ready, true)
end)
test("starting the builder over thousands of containers does not walk them before the first step", function()
    local env = { suburbs = {}, procedural = {}, modifier = function() return 1 end }
    for r = 1, 100 do
        local def = {}
        for c = 1, 20 do def["c" .. c] = { rolls = 1, items = { "Axe", 10 } } end
        env.suburbs["room" .. r] = def
    end
    for p = 1, 100 do env.procedural["P" .. p] = { rolls = 1, items = { "Axe", 10 } } end
    -- The instructions are counted in plain Lua only (Kahlua has no debugger); the build itself runs in both.
    local n = 0
    if T.isPlain then debug.sethook(function() n = n + 1 end, "", 1) end
    local step = Loot.builder(env)
    step()
    if T.isPlain then debug.sethook() end
    -- 2,100 tasks: made one at a time, a few hundred instructions to the first step; all of them first took tens of thousands.
    eq(n < 3000, true, "instructions to the first step: " .. n)
    while not step() do end
    eq(#Loot.order, 2100)
end)
test("no step of a build is long however many empty rooms and scalar entries the tables hold", function()
    local env = { suburbs = {}, procedural = {}, modifier = function() return 1 end }
    for r = 1, 5000 do env.suburbs["empty" .. r] = {} end
    for r = 1, 2000 do env.suburbs["scalar" .. r] = r end
    for r = 1, 50 do env.suburbs["room" .. r] = { crate = { rolls = 1, items = { "Axe", 10 } } } end
    -- A clock that gains a millisecond a call: a step is over at its first look at the clock, which is at its 8th unit.
    local was, now = getTimestampMs, 0
    getTimestampMs = function() now = now + 1 return now end
    local step, n, worst, steps = Loot.builder(env), 0, 0, 0
    local last = 0
    if T.isPlain then debug.sethook(function() n = n + 1 end, "", 1) end
    repeat
        n = 0
        local done = step()
        steps = steps + 1
        if n > worst then worst = n end
    until done
    if T.isPlain then debug.sethook() end
    getTimestampMs = was
    -- At most 8 entries are passed over in a step, a few dozen instructions each, and a task's own first unit: well under
    -- 3,000. (All 7,000 in one step, as a build that does not charge them would, is about 300,000.)
    eq(worst < 3000, true, "the busiest step took " .. worst .. " instructions in " .. steps .. " steps")
    eq(#Loot.order, 50) eq(Loot.ready, true)
end)

T.finish()
