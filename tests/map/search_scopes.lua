-- Search: scopes, facets, aliases, explanations, recipes, access. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/map/search_scopes.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near

local Memory = require "SecondNature/Core/World/Memory"
local World = require "SecondNature/Core/World/Buildings"
local Kinds = require "SecondNature/Map/Kinds"
local Items = require "SecondNature/Map/Items"
local Search = require "SecondNature/Map/Search"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Places = require "SecondNature/Map/Places"
local Access = require "SecondNature/Map/Access"
local Body = require "SecondNature/Core/Body/Body"
local Work = require "SecondNature/Core/Runtime/Work"
local Query = require "SecondNature/Map/Query"
local Log = T.quietLog()

local list, item, building, build = T.list, T.item, T.building, T.build

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if k ~= "regex" and not same(v, b[k]) then return false end end
    for k in pairs(b) do if k ~= "regex" and a[k] == nil then return false end end
    return true
end

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for fonts.
T.installUI()
T.loadKeepingEnv("SecondNature/Map/Game")

-- Search: scopes, facets, aliases, explanations, recipes -----------------------------------------
-- Every expected value below is worked out by hand from the requirement or from the loot
-- roll (a weight of w in 100 is a chance of w/100 per roll) and the rooms given.
do
    local function tagged(name, full, category, ...)
        local tags = {}
        for _, tag in ipairs({ ... }) do tags[#tags + 1] = setmetatable({}, { __tostring = function() return tag end }) end
        local script = item(name, full, category)
        script.getTags = function() return { toArray = function() return tags end } end
        return script
    end
    -- Six buildings of 10 x 10 tiles, by the corner:
    --   1 (0,0)    kitchen + bedroom      2 (1000,0) kitchen      3 (40,0) bedroom
    --   4 (5000,0) toolstore              5 (2000,0) bedroom      6 (2060,0) kitchen
    -- Tables: kitchen counter 40% nails; bedroom wardrobe 20% hammer; toolstore shelves 50% each.
    local function scopeIndex()
        local step = Items.builder(list({ tagged("Hammer", "Base.Hammer", "Tool", "base:BallPeenHammer"), tagged("Nails", "Base.Nails", "Material"),
            tagged("Hand Saw", "Base.Saw", "Tool", "base:Saw", "mymod:sharp_blade", "base:HDD") }))
        while not step() do end
        step = World.builder(list({ building(0, 0, "kitchen", "bedroom"), building(1000, 0, "kitchen"), building(40, 0, "bedroom"), building(5000, 0, "toolstore"),
            building(2000, 0, "bedroom"), building(2060, 0, "kitchen") }))
        while not step() do end
        build({ suburbs = { kitchen = { counter = { rolls = 1, items = { "Nails", 40 } } }, bedroom = { wardrobe = { rolls = 1, items = { "Hammer", 20 } } },
            toolstore = { shelves = { rolls = 1, items = { "Nails", 50, "Hammer", 50 } } } } })
        Memory.reset() Places.list, Places.routes = {}, {}
        World.zonesAt = nil
    end
    local function xsOf(text, env)
        local rows = Search.run(text, 0, 0, 20, env or {})
        local out = {}
        for _, r in ipairs(rows) do out[#out + 1] = r.building and r.building.x or -1 end
        table.sort(out)
        return table.concat(out, ",")
    end
    local function names(text, env)
        local out = {}
        for _, r in ipairs((Search.run(text, 0, 0, 20, env or { now = 10 }))) do out[#out + 1] = r.title end
        table.sort(out)
        return table.concat(out, ",")
    end

    test("scopes parse, print and round-trip; a wrong one is refused", function()
        for _, text in ipairs({ "ALL_OF(a, b) WITHIN room", "ALL_OF(a, b) WITHIN trip", "ALL_OF(a, b) WITHIN area:150", "ALL_OF(a, b) WITHIN area:2.5", "ALL_OF(a, b) WITHIN container" }) do
            local tree = assert(Query.parse(text), text)
            eq(Query.print(tree), text) assert(same(Query.parse(Query.print(tree)), tree), text)
        end
        eq(Query.print(Query.parse("ALL_OF(a, b) WITHIN area")), "ALL_OF(a, b) WITHIN area:100", "area alone is 100 tiles")
        eq(Query.parse("ALL_OF(a, b) WITHIN AREA:150").radius, 150)
        local cases = { ["ALL_OF(a, b) WITHIN area:0"] = "value", ["ALL_OF(a, b) WITHIN area:5001"] = "value", ["ALL_OF(a, b) WITHIN street"] = "value", ["ALL_OF(a, b) WITHIN ar"] = "unfinished",
            ["ALL_OF(a, b) WITHIN area:"] = "unfinished", ["ALL_OF(a, b) WITHIN area:x"] = "value", ["ALL_OF(a, b) WITHIN tr"] = "unfinished", ["ALL_OF(a, b) WITHIN roomy"] = "value" }
        for text, want in pairs(cases) do
            local tree, problem = Query.parse(text)
            eq(tree, nil, text) eq(problem, want, text)
        end
        eq(Query.print(Query.allOf(Query.parse("a b"), "area", 250)), "ALL_OF(a, b) WITHIN area:250")
        eq(Query.print(Query.allOf(Query.parse("a b"), "trip", 250)), "ALL_OF(a, b) WITHIN trip", "only an area has a size")
        eq(Query.allOf(Query.parse("a b"), "town"), nil)
    end)

    test("room, building, area and trip are different questions about the same parts", function()
        scopeIndex()
        eq(xsOf("ALL_OF(nails, hammer) WITHIN building"), "0,5000", "buildings whose rooms between them could hold both: 1 (kitchen and bedroom) and 4")
        eq(xsOf("ALL_OF(nails, hammer) WITHIN room"), "5000", "one room: only the hardware store rolls both in the same room")
        local rows = Search.run("ALL_OF(nails, hammer) WITHIN room", 0, 0, 20, {})
        near(rows[1].chance, 0.5 * 0.5, 1e-9, "50% nails times 50% hammer in one shelf list") eq(rows[1].room, "toolstore") eq(rows[1].kind, "room")
        eq(xsOf("ALL_OF(nails, hammer) WITHIN area:50"), "0,5000", "buildings 5 and 6 are 60 tiles apart")
        eq(xsOf("ALL_OF(nails, hammer) WITHIN area:59"), "0,5000")
        eq(xsOf("ALL_OF(nails, hammer) WITHIN area:60"), "0,2060,5000", "exactly 60 apart is within 60")
        eq(xsOf("ALL_OF(nails, hammer) WITHIN area:100"), "0,2060,5000", "kitchen 6 with the wardrobe of 5 next door; building 3 has no nails")
        eq(xsOf("ALL_OF(nails, hammer) WITHIN area"), "0,2060,5000")
        rows = Search.run("ALL_OF(nails, hammer) WITHIN area:100", 0, 0, 20, {})
        for _, r in ipairs(rows) do
            if r.building.x == 2060 then near(r.chance, 0.4 * 0.2, 1e-9) near(r.apart, 60, 1e-9) eq(r.radius, 100) end
            if r.building.x == 0 then near(r.apart, 0, 1e-9, "both in the same building: none apart") end
        end
        -- Part of the area is not discovered: what could supply from there is left out, and counted.
        local rows2, _, _, job = Search.run("ALL_OF(nails, hammer) WITHIN area:100", 0, 0, 20, { knownBuilding = function(b) return b.x ~= 2000 end })
        eq(#rows2, 2, "without building 5 nothing near 6 holds a hammer") eq(job.hidden, 1)
    end)

    test("seen containers count in rooms, buildings and areas; one with no room is not known", function()
        scopeIndex()
        Memory.observe({ key = "c1", x = 3, y = 3, z = 0, type = "crate", building = World.buildings[1].id, room = "kitchen", rid = "0,0,5,5,0", items = { ["Base.Nails"] = 1, ["Base.Hammer"] = 1 }, count = 2, at = 8 }, true)
        Memory.observe({ key = "c2", x = 43, y = 3, z = 0, type = "crate", building = World.buildings[3].id, items = { ["Base.Nails"] = 1 }, count = 1, at = 6 }, true)
        eq(xsOf("ALL_OF(nails, hammer) WITHIN building"), "0,40,5000", "nails seen in 3, where a wardrobe could hold a hammer")
        local rows, _, _, job = Search.run("ALL_OF(nails, hammer) WITHIN room", 0, 0, 20, {})
        eq(xsOf("ALL_OF(nails, hammer) WITHIN room"), "0,5000", "the kitchen of 1 holds both; 3's crate has no room recorded")
        eq(job.unknown, 1, "and that one is counted, not called a miss")
        -- Nails in a bedroom downstairs and a hammer in one upstairs: two rooms of one kind,
        -- never one room holding both (GPT's review found them merged by name).
        Memory.reset()
        Memory.observe({ key = "d1", x = 2, y = 2, z = 0, type = "wardrobe", building = World.buildings[1].id, room = "bedroom", rid = "0,0,5,5,0", items = { ["Base.Nails"] = 1 }, count = 1, at = 8 }, true)
        Memory.observe({ key = "d2", x = 2, y = 2, z = 1, type = "wardrobe", building = World.buildings[1].id, room = "bedroom", rid = "0,0,5,5,1", items = { ["Base.Hammer"] = 1 }, count = 1, at = 8 }, true)
        local confirmed = 0
        for _, r in ipairs((Search.run("ALL_OF(nails, hammer) WITHIN room", 0, 0, 20, {}))) do if r.seenHere then confirmed = confirmed + 1 end end
        eq(confirmed, 0, "two bedrooms are not one room seen holding both")
        -- One remembered before rooms were told apart is not known to share a room.
        Memory.reset()
        Memory.observe({ key = "e1", x = 2, y = 2, z = 0, type = "crate", building = World.buildings[1].id, room = "kitchen", items = { ["Base.Nails"] = 1, ["Base.Hammer"] = 1 }, count = 2, at = 8 }, true)
        local _, _, _, j2 = Search.run("ALL_OF(nails, hammer) WITHIN room", 0, 0, 20, {})
        eq(j2.unknown, 1, "an old record without its room's identity is counted as not known")
        Memory.reset()
        Memory.observe({ key = "c1", x = 3, y = 3, z = 0, type = "crate", building = World.buildings[1].id, room = "kitchen", rid = "0,0,5,5,0", items = { ["Base.Nails"] = 1, ["Base.Hammer"] = 1 }, count = 2, at = 8 }, true)
        Memory.observe({ key = "c2", x = 43, y = 3, z = 0, type = "crate", building = World.buildings[3].id, items = { ["Base.Nails"] = 1 }, count = 1, at = 6 }, true)
        rows = Search.run("ALL_OF(nails, hammer) WITHIN room", 0, 0, 20, {})
        local seen
        for _, r in ipairs(rows) do if r.building.x == 0 then seen = r end end
        eq(seen.seenHere, true) near(seen.chance, 1, 1e-9) eq(seen.evidence[1], "seen") eq(seen.newest, 8)
        rows = Search.run("ALL_OF(nails, hammer) WITHIN building", 0, 0, 20, {})
        for _, r in ipairs(rows) do
            if r.building.x == 0 then eq(r.seenParts, 2) eq(#r.evidence, 1) eq(r.evidence[1], "seen") end
            if r.building.x == 40 then eq(r.seenParts, 1) eq(r.evidence[1], "seen") eq(r.evidence[2], "likely", "one seen, the other from a table") eq(r.newest, 6) end
            if r.building.x == 5000 then eq(r.seenParts, 0) eq(r.evidence[1], "likely") end
        end
    end)

    test("a trip is covered by its stops together; a stop beside no building is not known", function()
        scopeIndex()
        local stops = { { name = "Wardrobe stop", x = 2005, y = 5 }, { name = "Kitchen stop", x = 2065, y = 5 }, { name = "Nowhere", x = 3000, y = 3000 } }
        local env = { stops = function() return stops end }
        local rows, problem, total, job = Search.run("ALL_OF(nails, hammer) WITHIN trip", 0, 0, 20, env)
        eq(problem, nil) eq(total, 2) eq(rows[1].title, "Wardrobe stop") eq(rows[1].here[1], "Hammer") eq(rows[2].title, "Kitchen stop") eq(rows[2].here[1], "Nails")
        eq(job.unknownStops, 1, "the stop on open ground is not known to supply anything")
        eq(rows[1].kind, "stop") eq(rows[1].evidence[1], "likely")
        eq(xsOf("ALL_OF(nails, hammer) WITHIN building"), "0,5000", "neither of these stops is a building that holds both")
        stops = { { name = "Wardrobe stop", x = 2005, y = 5 }, { name = "Nowhere", x = 3000, y = 3000 } }
        rows, problem, _, job = Search.run("ALL_OF(nails, hammer) WITHIN trip", 0, 0, 20, env)
        eq(problem, "uncovered") eq(job.detail, "Nails") eq(#rows, 0) eq(job.unknownStops, 1)
        stops = { { name = "Beside it", x = 2014, y = 5 } }
        rows = Search.run("ALL_OF(nails, hammer) WITHIN trip", 0, 0, 20, env)
        eq(select(2, Search.run("ALL_OF(nails, hammer) WITHIN trip", 0, 0, 20, env)), "uncovered", "a stop 4 tiles from the wardrobe's building supplies the hammer only")
        stops = { { name = "Made from it", x = 2030, y = 5, building = World.buildings[5].id }, { name = "Kitchen stop", x = 2065, y = 5 } }
        eq(#Search.run("ALL_OF(nails, hammer) WITHIN trip", 0, 0, 20, env), 2, "a stop made from a building knows it, wherever its point is")
        stops = { { name = "Far", x = 2030, y = 5 } }
        eq(select(2, Search.run("ALL_OF(nails, hammer) WITHIN trip", 0, 0, 20, env)), "uncovered", "20 tiles away is not beside it")
        eq(select(2, Search.run("ALL_OF(nails, hammer) WITHIN trip", 0, 0, 20, {})), "notrip", "no route")
        -- A stop three tiles beside a small building, between where nine fixed points around it
        -- would have looked (GPT's review): the nearest box within reach is found.
        stops = { { name = "By the bedroom", x = 2013, y = 5 }, { name = "Kitchen stop", x = 2065, y = 5 } }
        eq(#Search.run("ALL_OF(nails, hammer) WITHIN trip", 0, 0, 20, env), 2, "the building 3 tiles away is found")
        -- Each stop answers for what it supplies: nails seen at one, a hammer seen at the other, no tables
        -- needed (GPT's review: a stop said "seen and likely" against the whole trip).
        Memory.observe({ key = "t1", x = 2005, y = 5, z = 0, type = "wardrobe", building = World.buildings[5].id, room = "bedroom", rid = "a", items = { ["Base.Hammer"] = 1 }, count = 1, at = 4 }, true)
        Memory.observe({ key = "t2", x = 2065, y = 5, z = 0, type = "counter", building = World.buildings[6].id, room = "kitchen", rid = "b", items = { ["Base.Nails"] = 1 }, count = 1, at = 6 }, true)
        stops = { { name = "Wardrobe stop", x = 2005, y = 5 }, { name = "Kitchen stop", x = 2065, y = 5 } }
        for _, r in ipairs((Search.run("ALL_OF(nails, hammer) WITHIN trip", 0, 0, 20, env))) do
            eq(#r.evidence, 1, r.title .. ": one class") eq(r.evidence[1], "seen", r.title .. " supplies what was seen there")
        end
        Memory.reset()
    end)

    test("facets compose: either within one, all across, with counts and the unknown kept apart", function()
        scopeIndex()
        Memory.observe({ key = "c1", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.Nails"] = 2 }, count = 2, at = 8 }, true)
        eq(names("kind:item evidence:seen"), "Nails")
        eq(names("kind:item evidence:likely"), "Hammer,Nails")
        eq(names("kind:item evidence:definition"), "Hand Saw", "defined, never seen, in no table")
        eq(names("kind:item evidence:seen,definition"), "Hand Saw,Nails", "two values of one facet: either")
        eq(names("kind:item evidence:likely cat:tool"), "Hammer", "two facets: both")
        eq(names("kind:item fresh:day"), "Nails") eq(names("kind:item fresh:week"), "") eq(names("kind:item fresh:older"), "")
        eq(names("kind:item fresh:?"), "Hammer,Hand Saw", "never seen is not known; asked for as such")
        eq(names("kind:item -fresh:day"), "", "and not young does not take the unknown for old")
        local _, _, _, job = Search.run("kind:item", 0, 0, 20, { now = 10 })
        eq(job.facets.evidence.likely, 2) eq(job.facets.evidence.seen, 1) eq(job.facets.evidence.definition, 1, "an item with several values counts under each")
        eq(job.facets.fresh.day, 1) eq(job.none.fresh, 2, "the two never seen are counted apart") eq(job.facets.floor[0], nil) eq(job.none.floor, nil, "an item has no floor to be missing")
        eq(Query.print(Query.toggle(Query.parse("kind:item"), "evidence", "seen")), "kind:item evidence:seen")
        eq(Query.print(Query.toggle(Query.parse("evidence:seen"), "evidence", "likely")), "evidence:seen,likely", "clicked as typed")
        eq(select(2, Query.parse("evidence:bogus")), "value") eq(select(2, Query.parse("fresh:da")), "unfinished")
    end)

    test("state, floor and region are facets where a record has them", function()
        scopeIndex()
        local function zone(kind, name) return { getType = function() return kind end, getName = function() return name end } end
        -- Kinds of room with a region asked for (Claude's review): the kitchens at x 0 (West Point),
        -- 1000 (Muldraugh) and 2060 (no region). Only the matching ones are counted, and has:region
        -- is answered building by building, not dropped as "not known" before they are looked at.
        World.zonesAt = function(x) if x > 1500 then return list({ zone("TownZone", "") }) end return list({ zone("TownZone", ""), zone("Region", x < 500 and "WestPoint" or "Muldraugh") }) end
        for _, b in ipairs(World.buildings) do b.region = nil end
        local function kitchens(q)
            for _, r in ipairs((Search.run(q, 0, 0, 20, { now = 10 }))) do if r.room == "kitchen" then return r.count, r.regions end end
            return nil
        end
        local n, regions = kitchens("kind:place kitchen region:westpoint")
        eq(n, 1, "only the West Point kitchen is counted") eq(regions[1], "westpoint")
        eq((kitchens("kind:place kitchen has:region")), 2, "the two in a region, not none")
        eq((kitchens("kind:place kitchen")), 3, "with no region asked for, all three")
        -- The count is about the kind, not one building (GPT's review: count>1 erased the result).
        eq((kitchens("kind:place kitchen region:muldraugh,westpoint count>1")), 2, "two kitchens in those regions, more than one")
        local nn, rr = kitchens("kind:place kitchen region:?")
        eq(nn, 1, "the kitchen with no region known") eq(rr[1], "", "and picking it shows that building")
        -- Picking it: the other kitchens are not part of the answer, nor "undiscovered".
        local job = World.withRoomsJob({ "kitchen" }, 0, 0, 10, function() return true end, function(b) return World.regionOf(b) == "westpoint" end)
        while not job.step() do end
        eq(job.total, 1) eq(job.hidden, 0, "not counted as places you have not discovered")
        -- No region zones at all (a multiplayer client may have none): not a confident "no".
        for _, b in ipairs(World.buildings) do b.region = nil end
        World.zonesAt = function() return list({ zone("TownZone", "") }) end
        local _, _, _, jobN = Search.run("kind:place kitchen region:westpoint", 0, 0, 20, { now = 10 })
        eq(jobN.unknown >= 1, true, "kitchens whose region is not known are counted as not known")
        for _, b in ipairs(World.buildings) do b.region = nil end
        for _, b in ipairs(World.buildings) do b.region = nil end
        World.zonesAt = function(x) return list({ zone("TownZone", ""), zone("Region", x < 500 and "WestPoint" or "Muldraugh") }) end
        Places.list = { { name = "Shown", x = 1, y = 1, z = 2, id = 1 }, { name = "Hid", x = 2, y = 2, z = 0, hidden = true, id = 2 }, { name = "Plain", x = 600, y = 2, id = 3 } }
        eq(names("kind:saved state:hidden"), "Hid") eq(names("kind:saved state:shown"), "Plain,Shown")
        eq(names("kind:saved floor=2"), "Shown") eq(names("kind:saved floor:?"), "Plain", "no floor given is not known (it was taken for not applying)")
        eq(names("kind:saved (floor=0 | floor=2)"), "Hid,Shown") eq(names("kind:saved floor>=0"), "Hid,Shown")
        eq(names("kind:saved region:westpoint"), "Hid,Shown") eq(names("kind:saved region:muldraugh"), "Plain")
        local _, _, _, job = Search.run("kind:saved", 0, 0, 20, { now = 10 })
        eq(job.facets.floor[2], 1) eq(job.facets.floor[0], 1) eq(job.none.floor, 1)
        eq(job.facets.state.shown, 2) eq(job.facets.state.hidden, 1)
        eq(job.facets.region.westpoint, 2) eq(job.facets.region.muldraugh, 1)
        eq(job.facets.evidence.saved, 3)
        -- A kind of room is in the regions of the discovered buildings that have it.
        eq(names("kind:place region:muldraugh"), "Bedroom,Hardware store,Kitchen", "the bedroom of 5 and the kitchens of 2 and 6 are in Muldraugh")
        eq(names("kind:place region:westpoint"), "Bedroom,Kitchen")
        eq(names("kind:place region:westpoint", { now = 10, knownBuilding = function(b) return b.x > 500 end }), "", "a building not discovered does not tell its region")
        _, _, _, job = Search.run("kind:place", 0, 0, 20, { now = 10 })
        eq(job.none.region, 3, "not worked out unless a region is asked for: not known, not none") eq(job.facets.evidence.map, 3)
        -- No region given by the game at all: unknown, not "outside every region".
        World.zonesAt = nil
        local rows, _, _, job2 = Search.run("kind:saved region:westpoint", 0, 0, 20, { now = 10 })
        eq(#rows, 0) eq(job2.unknown, 3)
        eq(names("kind:saved region:?"), "Hid,Plain,Shown")
        eq(select(2, Search.run("kind:place state:?", 0, 0, 20, {})), nil)
    end)

    test("the same facet values are numbers in a query: floor=0 | floor=1 and back", function()
        local tree = Query.toggleNumber(Query.parse("kind:saved"), "floor", 0)
        eq(Query.print(tree), "kind:saved floor=0") eq(Query.hasNumber(tree, "floor", 0), true) eq(Query.hasNumber(tree, "floor", 1), false)
        tree = Query.toggleNumber(tree, "floor", 1)
        eq(Query.print(tree), "kind:saved (floor=0 | floor=1)") assert(same(Query.parse(Query.print(tree)), tree))
        tree = Query.toggleNumber(tree, "floor", -1)
        eq(Query.print(tree), "kind:saved (floor=0 | floor=1 | floor=-1)")
        tree = Query.toggleNumber(tree, "floor", 0)
        eq(Query.print(tree), "kind:saved (floor=1 | floor=-1)")
        tree = Query.toggleNumber(Query.toggleNumber(tree, "floor", 1), "floor", -1)
        eq(Query.print(tree), "kind:saved", "all taken away")
    end)

    test("item tags are aliases: searched like names, said as such, and unreadable ones are unknown", function()
        scopeIndex()
        local rows = Search.run("peen", 0, 0, 10, {})
        eq(#rows, 1) eq(rows[1].title, "Hammer") eq(rows[1].why[1], "alias=ball peen hammer", "found by a name the game gives it, and says so")
        eq(Search.run("sharp", 0, 0, 10, {})[1].title, "Hand Saw")
        rows = Search.run("hammer", 0, 0, 10, {})
        eq(rows[1].why[1], "name=hammer", "its own name first")
        rows = Search.run("tag:blade", 0, 0, 10, {})
        eq(#rows, 1) eq(rows[1].title, "Hand Saw") eq(rows[1].why[1], "tag=sharp blade")
        eq(#Search.run("tag:hdd", 0, 0, 10, {}), 1, "a run of capitals stays one word") eq(#Search.run("tag:\"saw\"", 0, 0, 10, {}), 1, "the namespace is not part of it")
        eq(#Search.run("tag:?", 0, 0, 10, {}), 0, "tags that could be read and are none are none")
        -- Items taken from a game that would not give tags have an unknown tag list.
        local step = Items.builder(list({ item("Plain", "Base.Plain", "Tool") }))
        while not step() do end
        assert(Items.tagError, "said once")
        eq(#Search.run("tag:?", 0, 0, 10, {}), 1) eq(#Search.run("tag:blade", 0, 0, 10, {}), 0)
        eq(Search.run("plain", 0, 0, 10, {})[1].title, "Plain", "still found by name")
    end)

    test("every result says why for every condition, its evidence and its age", function()
        scopeIndex()
        Memory.observe({ key = "c1", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.Nails"] = 2 }, count = 2, at = 8 }, true)
        local rows = Search.run("hammer cat:tool -claw", 0, 0, 10, { now = 10 })
        eq(#rows, 1) eq(table.concat(rows[1].why, ";"), "name=hammer;cat=tool;not=claw", "each condition on its own") eq(rows[1].evidence[1], "likely")
        rows = Search.run("nails age<5 seen>=1", 0, 0, 10, { now = 10 })
        eq(table.concat(rows[1].why, ";"), "name=nails;age=2;seen=2") eq(rows[1].evidence[1], "seen") eq(rows[1].evidence[2], "likely") eq(rows[1].newest, 8)
        Places.list = { { name = "Stash", x = 5, y = 5, id = 1, note = "has a generator" } }
        rows = Search.run("generator", 0, 0, 10, {})
        eq(rows[1].kind, "saved") eq(rows[1].why[1], "note=generator") eq(rows[1].evidence[1], "saved")
        rows = Search.run("kitchen", 0, 0, 10, {})
        eq(rows[1].kind, "place") eq(rows[1].evidence[1], "map") eq(rows[1].why[1], "name=kitchen")
        rows = Search.run("/^nai/", 0, 0, 10, {}) eq(rows[1].why[1], "pattern=^nai")
        rows = Search.run("hamer", 0, 0, 10, {}) eq(rows[1].why[1], "typo=hamer")
        rows = Search.run("base.saw", 0, 0, 10, {}) eq(rows[1].why[1], "id=base.saw")
        rows = Search.run("kitchen weight:?", 0, 0, 10, {}) eq(#rows, 0, "a kind of room has no weight to be unknown")
        rows = Search.run("saw age:?", 0, 0, 10, {}) eq(rows[1].why[2], "unknown=age")
        local Why = require "SecondNature/Map/Why"
        local function say(key, ...) return key .. ":" .. table.concat({ ... }, "|") end
        local got = Why.reasons({ "name=axe", "cat=tool", "age=8", "not=claw", "alias=x", "name=axe", "known=weight", "typo=hamr" }, say)
        eq(table.concat(got, ";"), "why_name:axe;why_field:cat|tool;why_f_age:8;why_not:claw;why_alias:x;why_known:weight;why_typo:hamr", "each reason once")
        local function ago(hours) return tostring(10 - hours) .. "h" end
        eq(Why.evidence({ evidence = { "seen", "likely" }, newest = 8 }, say, ago), "ev_seen:2h, ev_likely:")
        eq(Why.evidence({ evidence = { "seen" } }, say, ago), "ev_seenNoAge:", "seen, and no age to say")
        eq(Why.evidence({}, say, ago), nil) eq(Why.evidence({ evidence = {} }, say, ago), nil)
    end)

    -- Recipes ---------------------------------------------------------------------------------
    ResourceType = ResourceType or { Item = "item", Fluid = "fluid", Energy = "energy" }
    require("SecondNature/Map/Recipes").env = { resourceKind = function(rt)
        if rt == ResourceType.Item then return "item" end
        if rt == ResourceType.Fluid then return "fluid" end
    end }
    local calls = {}
    local function thing(full, name) return { getFullName = function() calls[#calls + 1] = full return full end, getDisplayName = function() return name end } end
    local function inputOf(rt, things, any)
        return { getResourceType = function() return rt end, isAcceptsAnyItem = function() return any == "item" end, isAcceptsAnyFluid = function() return any == "fluid" end,
            getPossibleInputItems = function() return list(things) end, getPossibleInputFluids = function() return list(things) end }
    end
    local function outputOf(rt, things)
        return { getResourceType = function() return rt end, getPossibleResultItems = function() return list(things) end, getPossibleResultFluids = function() return list(things) end }
    end
    local function recipe(key, name, cat, learn, inputs, outputs)
        return { getName = function() return key end, getTranslationName = function() return name end, getCategory = function() return cat end, getModID = function() return "base" end,
            getInputs = function() return list(inputs) end, getOutputs = function() return list(outputs) end, needToBeLearn = function() return learn end, hasPlayerLearned = function() return false end }
    end
    local function recipes()
        local many = {}
        for i = 1, 100 do many[i] = thing("Base.Junk" .. i, "Junk " .. i) end
        local craft = list({
            recipe("ForgeNails", "Forge Nails", "Metalworking", true, { inputOf(ResourceType.Item, { thing("Base.IronBar", "Iron Bar") }) }, { outputOf(ResourceType.Item, { thing("Base.Nails", "Nails") }) }),
            recipe("Mystery", "Mystery Craft", "General", false, { inputOf(ResourceType.Item, {}, "item") }, { outputOf(ResourceType.Item, { thing("Base.Hammer", "Hammer") }) }),
            recipe("Pile", "Sort the Pile", "General", false, { inputOf(ResourceType.Item, many), inputOf(ResourceType.Item, many) }, { outputOf(ResourceType.Item, { thing("Base.Nails", "Nails") }) }),
        })
        local build = list({
            recipe("Shelf", "Build Shelf", "Carpentry", false, { inputOf(ResourceType.Item, { thing("Base.Plank", "Plank"), thing("Base.Log", "Log") }), inputOf(ResourceType.Item, { thing("Base.Nails", "Nails") }),
                inputOf(ResourceType.Fluid, { thing("Water", "Water") }) }, { outputOf(ResourceType.Item, { thing("Base.Shelf", "Shelf") }) }),
        })
        return craft, build
    end
    test("recipes are read from the game in small steps and found with nothing known of where", function()
        scopeIndex() World.reset() Memory.reset()
        local Recipes = require "SecondNature/Map/Recipes"
        local craft, build = recipes()
        eq(select(4, Search.run("kind:recipe", 0, 0, 10, {})).recipesMissing, true, "recipes not read: said, not 'no recipes'")
        local step, steps, worst = Recipes.builder(craft, build), 0, 0
        repeat
            local before = #calls
            local done = step()
            steps = steps + 1
            worst = math.max(worst, #calls - before)
        until done
        eq(#Recipes.list, 4) eq(Recipes.ready, true)
        eq(select(4, Search.run("kind:recipe", 0, 0, 10, {})).recipesMissing, nil)
        assert(worst <= Recipes.PER_STEP + 1, "a step read " .. worst .. " entries")
        assert(steps > 200 / Recipes.PER_STEP, "the long inputs took several steps, not one")
        local pile
        for _, r in ipairs(Recipes.list) do if r.key == "Pile" then pile = r end end
        local _, n = string.gsub(pile.ins, "|Base.Junk", "")
        eq(n, 100, "every item of the two equal inputs kept, once")
        eq(Recipes.list[1].ins, "|Base.IronBar|") eq(Recipes.list[1].outs, "|Base.Nails|") eq(Recipes.list[4].build, true)
        eq(Recipes.list[4].insNames, "plank|log|nails|water", "a fluid is named, an item named and listed")
        eq(Recipes.list[2].insNames, "any item", "an input that takes anything is said so, not listed") eq(Recipes.list[2].ins, "||")
        -- Searched: by name, kind, what it makes, what it needs; no building, loot table or sighting anywhere.
        eq(names("kind:recipe"), "Build Shelf,Forge Nails,Mystery Craft,Sort the Pile")
        eq(names("forge"), "Forge Nails") eq(names("makes:nails"), "Forge Nails,Sort the Pile") eq(names("needs:base.nails"), "Build Shelf")
        eq(names("needs:water"), "Build Shelf") eq(names("makes:hammer"), "Mystery Craft")
        eq(names("kind:recipe cat:carpentry"), "Build Shelf") eq(names("kind:recipe evidence:definition"), "Build Shelf,Forge Nails,Mystery Craft,Sort the Pile")
        local rows = Search.run("iron", 0, 0, 10, {})
        eq(rows[1].title, "Forge Nails") eq(rows[1].why[1], "needs=iron") eq(rows[1].evidence[1], "definition")
        rows = Search.run("makes:hammer", 0, 0, 10, {}) eq(rows[1].why[1], "makes=hammer")
        local env = { recipeState = function(script) return script:needToBeLearn() and "locked" or "free" end }
        eq(names("kind:recipe state:locked", env), "Forge Nails") eq(names("kind:recipe state:free", env), "Build Shelf,Mystery Craft,Sort the Pile")
        eq(select(4, Search.run("kind:recipe state:free", 0, 0, 10, {})).unknown, 4, "no player: not known which are learned")
        local _, _, _, job = Search.run("kind:recipe", 0, 0, 10, env)
        eq(job.facets.state.locked, 1) eq(job.facets.state.free, 3) eq(job.facets.kind.recipe, 4) eq(job.facets.cat.General, 2)
    end)
    test("a recipe's menu finds what it makes and needs, as searches the parser reads", function()
        scopeIndex()
        UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
        getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
        getText = getText or function(k) return k end
        local routeEnv, tripEnv = Route.env, Trip.env
        local Actions = require "SecondNature/Map/UI/Actions"
        Route.env, Trip.env = routeEnv, tripEnv
        local Recipes = require "SecondNature/Map/Recipes"
        Recipes.load(recipes())
        local entry
        for _, r in ipairs(Recipes.list) do if r.key == "Shelf" then entry = r end end
        local asked = {}
        local rows = Actions.recipeMenu(entry, function(text) asked[#asked + 1] = text end)
        local byId = {}
        for _, row in ipairs(rows) do byId[row.id] = row end
        eq(byId.makesall.when(), true) eq(byId.needsall.when(), true)
        byId.makesall.run() byId.needsall.run() byId.needs1.run()
        eq(asked[1], "id:base.shelf") eq(asked[2], "id:base.plank,base.log,base.nails") eq(asked[3], "id:base.plank")
        for _, text in ipairs(asked) do assert(Query.parse(text), text) end
        eq(Search.run(asked[3], 0, 0, 5, {})[1], nil, "Plank is not an item of this test's world")
        local pile
        for _, r in ipairs(Recipes.list) do if r.key == "Pile" then pile = r end end
        local big = Actions.recipeMenu(pile, function() end)
        local needsall
        for _, row in ipairs(big) do if row.id == "needsall" then needsall = row end end
        assert(needsall, "the large recipe offers needsall")
        eq(needsall.when(), false, "100 items are too many for one search")
    end)
    test("the + Filter menu and the ALL_OF chip offer every facet and scope, written as the parser reads them", function()
        UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
        getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
        getText = getText or function(k) return k end
        local routeEnv, tripEnv = Route.env, Trip.env
        local FilterMenu = require "SecondNature/Map/UI/FilterMenu"
        Route.env, Trip.env = routeEnv, tripEnv
        local job = { facets = { evidence = { seen = 2, likely = 5 }, floor = { [0] = 3, [2] = 1 }, region = { ["west point"] = 4 }, state = { hidden = 1 }, cat = {}, mod = {} }, none = { floor = 5 }, labels = {} }
        local function find(rows, id) for _, r in ipairs(rows) do if r.id == id then return r end end end
        local got
        local function apply(t2) got = Query.print(t2) end
        local rows = FilterMenu.add(Query.parse("axe saw"), job, apply)
        local ev = find(rows, "evidence").children()
        find(ev, "evidenceseen").run() eq(got, "axe saw evidence:seen")
        eq(find(ev, "evidenceseen").label, "UI_SecondNature_map_facet_evidence_seen  2", "with how many results have it")
        find(ev, "evidenceunknown").run() eq(got, "axe saw evidence:?")
        local floors = find(find(FilterMenu.add(Query.parse("axe floor=0"), job, apply), "floor").children(), "floor2")
        floors.run() eq(got, "axe (floor=0 | floor=2)")
        eq(find(find(FilterMenu.add(Query.parse("axe floor=0"), job, apply), "floor").children(), "floor0").checked(), true)
        eq(find(find(rows, "floor").children(), "floorunknown").label, "UI_SecondNature_map_flt_unknown_floor  5", "the ones with no floor are counted apart")
        find(find(rows, "region").children(), "regionwest point").run() eq(got, "axe saw region:west_point")
        assert(Query.parse(got))
        find(rows, "allofroom").run() eq(got, "ALL_OF(axe, saw) WITHIN room")
        find(rows, "allofbuilding").run() eq(got, "ALL_OF(axe, saw) WITHIN building")
        local area = find(rows, "allofarea").children()
        find(area, "allofarea250").run() eq(got, "ALL_OF(axe, saw) WITHIN area:250")
        eq(find(rows, "alloftrip").when(), false, "no route to look along")
        eq(find(rows, "allofroom").when(), true)
        eq(find(FilterMenu.add(Query.parse("axe"), job, apply), "allofroom").when(), false, "one condition is not all of several")
        -- The one chip of an ALL_OF query: another scope, another size.
        local chip = FilterMenu.allOf(Query.parse("ALL_OF(axe, saw) WITHIN area:100"), apply)
        find(chip, "scoperoom").run() eq(got, "ALL_OF(axe, saw) WITHIN room")
        find(chip, "radius250").run() eq(got, "ALL_OF(axe, saw) WITHIN area:250")
        eq(find(chip, "radius100"), nil, "the size in use is not offered again") eq(find(chip, "scopearea"), nil)
        find(chip, "scopebuilding").run() eq(got, "ALL_OF(axe, saw) WITHIN building")
        find(chip, "plain").run() eq(got, "axe saw")
        find(FilterMenu.allOf(Query.parse("ALL_OF(axe, saw) WITHIN building"), apply), "scopearea").run() eq(got, "ALL_OF(axe, saw) WITHIN area:100")
    end)

    -- The access facet (QRY-02): ways into buildings as this client saw them. The buildings of
    -- scopeIndex: 1 (0,0) kitchen + bedroom, 2 (1000,0) kitchen, 6 (2060,0) kitchen; ids are their
    -- boxes. Expected values are worked out by hand from what each building was given below.
    local Access = require "SecondNature/Map/Access"
    local function seeWays()
        Access.reset()
        -- Building 1: its front door (north wall) seen open, at hour 4.
        Access.see("0,0,10,10", { { x = 5, y = 10, z = 0, edge = "N", code = "O" } }, 4)
        -- Building 2: a door closed and a window barricaded, at hour 6. Building 6: nothing seen.
        Access.see("1000,0,1010,10", { { x = 1005, y = 10, z = 0, edge = "N", code = "C" }, { x = 1000, y = 4, z = 0, edge = "W", code = "b" } }, 6)
    end

    test("access: kinds of room are judged building by building on what was seen of their ways in", function()
        scopeIndex()
        seeWays()
        local function kitchens(q, env)
            for _, r in ipairs((Search.run(q, 0, 0, 20, env or { now = 10 }))) do if r.room == "kitchen" then return r.count, r.keep, r.accessCount end end
            return nil
        end
        -- What picking the kind shows: the buildings the search's own test keeps.
        local function picked(keep)
            local job = World.withRoomsJob({ "kitchen" }, 0, 0, 10, function() return true end, keep)
            while not job.step() do end
            local xs = {}
            for _, f in ipairs(job.list) do xs[#xs + 1] = f.building.x end
            table.sort(xs)
            return table.concat(xs, ",")
        end
        local n, keep = kitchens("kind:place kitchen access:open")
        eq(n, 1, "building 1's door was open") eq(picked(keep), "0")
        eq((kitchens("kind:place kitchen access:closed")), 1, "building 2: both of its ways seen shut")
        local nn, kk = kitchens("kind:place kitchen access:?")
        eq(nn, 1, "building 6, none of whose ways in was seen") eq(picked(kk), "2060", "and picking it shows that building")
        eq((kitchens("kind:place kitchen access:open,closed")), 2)
        eq((kitchens("kind:place kitchen has:access")), 2)
        eq((kitchens("kind:place kitchen -access:open")), 1, "only building 2: the one never seen is not taken for not open")
        -- Leaving out is judged building by building too, for regions as well (it used to drop the
        -- NOT and then refuse the kind): kitchens at x 0 West Point, 1000 Muldraugh, 2060 none known.
        local function zone(kind, name) return { getType = function() return kind end, getName = function() return name end } end
        World.zonesAt = function(x) if x > 1500 then return list({ zone("TownZone", "") }) end return list({ zone("TownZone", ""), zone("Region", x < 500 and "WestPoint" or "Muldraugh") }) end
        for _, b in ipairs(World.buildings) do b.region = nil end
        eq((kitchens("kind:place kitchen -region:westpoint")), 1, "Muldraugh's; the one in no known region is not taken for not West Point")
        eq((kitchens("kind:place kitchen region:muldraugh,westpoint access:open")), 1, "both asked of each building: building 1")
        eq((kitchens("kind:place kitchen region:muldraugh access:open")), nil, "no building is both")
        -- An either whose branch has a condition on the kind (GPT's review): each building is
        -- judged on its own part, the kind on the rest. Buildings 1 (open) and 2 (closed).
        eq((kitchens("kind:place kitchen (access:open count>1) | access:closed")), 2)
        -- Picking keeps region and ways in together (GPT's and Claude's reviews): building 6 seen
        -- open and put in Muldraugh is neither West Point and open nor Muldraugh and closed.
        World.zonesAt = function(x) return list({ zone("TownZone", ""), zone("Region", x < 500 and "WestPoint" or "Muldraugh") }) end
        for _, b in ipairs(World.buildings) do b.region = nil end
        Access.see("2060,0,2070,10", { { x = 2065, y = 10, z = 0, edge = "N", code = "O" } }, 7)
        local nl, kl = kitchens("kind:place kitchen (region:westpoint access:open) | (region:muldraugh access:closed)")
        eq(nl, 2) eq(picked(kl), "0,1000")
        -- Each building passes on a different unknown (GPT's review): 1 and 2 with no ways in seen
        -- and a region, 6 seen open in no region known. All three, not none.
        Access.reset()
        Access.see("2060,0,2070,10", { { x = 2065, y = 10, z = 0, edge = "N", code = "O" } }, 7)
        World.zonesAt = function(x) if x > 1500 then return list({ zone("TownZone", "") }) end return list({ zone("TownZone", ""), zone("Region", x < 500 and "WestPoint" or "Muldraugh") }) end
        for _, b in ipairs(World.buildings) do b.region = nil end
        eq((kitchens("kind:place kitchen (access:? | region:?)")), 3)
        seeWays()
        World.zonesAt = nil
        for _, b in ipairs(World.buildings) do b.region = nil end
        -- A basement's ways in are the house's (Claude's review): building 3 (a bedroom at 40,0)
        -- taken for a basement under building 1 counts building 1's open door.
        local b3 = World.byId["40,0,50,10"]
        b3.over = "0,0,10,10"
        local _, _, bed = (function()
            for _, r in ipairs((Search.run("kind:place bedroom", 0, 0, 20, { now = 10 }))) do if r.room == "bedroom" then return r.count, r.keep, r.accessCount end end
        end)()
        eq(bed.open, 2, "buildings 1 and 3") eq(bed.none, 1, "building 5")
        b3.over = nil
        local all, _, tally = kitchens("kind:place kitchen")
        eq(all, 3, "with no access asked for, all three") eq(tally.open, 1) eq(tally.closed, 1) eq(tally.none, 1)
        -- Facets over the kinds: the kitchens have both values, the bedrooms (buildings 1, 3, 5) one
        -- open, the hardware store (building 4) none seen.
        local _, _, _, job = Search.run("kind:place", 0, 0, 20, { now = 10 })
        eq(job.facets.access.open, 2) eq(job.facets.access.closed, 1) eq(job.none.access, 1)
        -- A building not discovered says nothing of its ways in.
        eq(kitchens("kind:place kitchen access:closed", { now = 10, knownBuilding = function(b) return b.x < 500 end }), nil, "building 2 is not discovered: no kitchen known to be closed")
        Access.reset()
    end)

    test("access: a place is judged on the building its point is in; outside every building it does not apply", function()
        scopeIndex()
        seeWays()
        Places.list = { { name = "Front", x = 5, y = 5, id = 1 }, { name = "Shop", x = 1005, y = 5, id = 2 }, { name = "Far", x = 2065, y = 5, id = 3 }, { name = "Field", x = 300, y = 300, id = 4 } }
        eq(names("kind:saved access:open"), "Front") eq(names("kind:saved access:closed"), "Shop")
        eq(names("kind:saved access:?"), "Far", "in a building none of whose ways in was seen; the field is in no building")
        eq(names("kind:saved has:access"), "Front,Shop")
        eq(names("kind:saved -access:open"), "Shop", "not open: the closed one only, neither the unknown nor the one in no building")
        local _, _, _, job = Search.run("kind:saved", 0, 0, 20, { now = 10 })
        eq(job.facets.access.open, 1) eq(job.facets.access.closed, 1) eq(job.none.access, 1, "the one in a building with nothing seen; the field is counted in neither")
        -- Why this result: what was seen by state, how many, and the age of what the value rests on
        -- (the earliest of the shut ways, hour 6, at hour 10: 4 hours); locks are said not known.
        local Why = require "SecondNature/Map/Why"
        local function say(k, ...)
            local a = { ... }
            return k .. (#a > 0 and ("(" .. table.concat(a, "|") .. ")") or "")
        end
        local env = { say = say, ago = function(h) return "ago" .. tostring(10 - h) end, chance = function() return "" end }
        local function linesOf(q)
            local r = Search.run(q, 0, 0, 20, { now = 10 })[1]
            return table.concat(Why.lines(r, env), "\n")
        end
        local shop = linesOf("kind:saved shop")
        -- The building's name is World's own (not what is tested here).
        local function title(id) return Kinds.title(World.byId[id]) end
        assert(string.find(shop, "why_accessClosed(" .. title("1000,0,1010,10") .. "|2|way_doorClosed(1), way_windowBarricaded(1)|ago4)", 1, true), shop)
        local far = linesOf("kind:saved far")
        assert(string.find(far, "why_accessNone(" .. title("2060,0,2070,10") .. ")", 1, true), far)
        local field = linesOf("kind:saved field")
        eq(string.find(field, "why_access", 1, true), nil, "a place in no building says nothing of ways in")
        local kitchen = nil
        for _, r in ipairs((Search.run("kind:place kitchen", 0, 0, 20, { now = 10 }))) do if r.room == "kitchen" then kitchen = r end end
        local kinds = table.concat(Why.lines(kitchen, env), "\n")
        assert(string.find(kinds, "why_accessKinds(1|1|1|ago4)", 1, true), kinds)
        -- Nothing seen of any of them: no row of ways in.
        local bed = nil
        for _, r in ipairs((Search.run("kind:place toolstore", 0, 0, 20, { now = 10 }))) do if r.room == "toolstore" then bed = r end end
        eq(string.find(table.concat(Why.lines(bed, env), "\n"), "why_access", 1, true), nil)
        -- A building the player has not discovered is not named, and its ways in are not known (Claude's review).
        local hidden = { now = 10, knownBuilding = function(b) return b.x < 500 end }
        eq(names("kind:saved access:?", hidden), "Far,Shop")
        local shopHidden = Search.run("kind:saved shop", 0, 0, 20, hidden)[1]
        eq(string.find(table.concat(Why.lines(shopHidden, env), "\n"), "why_access", 1, true), nil)
        -- A building found by ALL_OF says the same of its ways in.
        local home = nil
        for _, r in ipairs((Search.run("ALL_OF(nails, hammer) WITHIN building", 0, 0, 20, {}))) do if r.building.x == 0 then home = r end end
        eq(home.access.summary.value, "open") eq(home.access.summary.codes.O, 1)
        Places.list = {}
        Access.reset()
    end)

    test("access: + Filter offers both values with their counts and the ones with none seen", function()
        UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
        getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
        getText = getText or function(k) return k end
        local routeEnv, tripEnv = Route.env, Trip.env
        local FilterMenu = require "SecondNature/Map/UI/FilterMenu"
        Route.env, Trip.env = routeEnv, tripEnv
        local job = { facets = { access = { open = 3, closed = 2 }, cat = {}, mod = {} }, none = { access = 7 }, labels = {} }
        local function find(rows, id) for _, r in ipairs(rows) do if r.id == id then return r end end end
        local got
        local function apply(t2) got = Query.print(t2) end
        local rows = FilterMenu.add(Query.parse("kind:place"), job, apply)
        local access = find(rows, "access").children()
        eq(find(access, "accessopen").label, "UI_SecondNature_map_facet_access_open  3")
        eq(find(access, "accessclosed").label, "UI_SecondNature_map_facet_access_closed  2")
        eq(find(access, "accessunknown").label, "UI_SecondNature_map_flt_unknown_access  7", "none seen, counted apart")
        find(access, "accessclosed").run() eq(got, "kind:place access:closed")
        find(find(FilterMenu.add(Query.parse("kind:place access:closed"), job, apply), "access").children(), "accessopen").run()
        eq(got, "kind:place access:closed,open", "a second value of one facet is either")
        eq(select(2, Query.parse("access:locked")), "value", "locks are not seen by looking: no such value")
        find(access, "accessunknown").run() eq(got, "kind:place access:?")
        eq(select(2, Query.parse("access:ajar")), "value", "only the two values")
        assert(Query.parse("access:open"))
    end)

    test("access: the look round the player reads doors and windows as the game's rules say, only loaded and seen squares", function()
        scopeIndex()
        Access.reset()
        local Watch = require "SecondNature/Map/Watch"
        local Work = require "SecondNature/Core/Runtime/Work"
        local saved = { getCell = getCell, getGameTime = getGameTime, getTimestampMs = getTimestampMs, instanceof = instanceof, getSpecificPlayer = getSpecificPlayer, IsoDoor = IsoDoor }
        local hour = 12
        getGameTime = function() return { getWorldAgeHours = function() return hour end } end
        getTimestampMs = function() return 0 end
        instanceof = function(o, cls) return type(o) == "table" and o.classes ~= nil and o.classes[cls] == true end
        IsoDoor = { getDoubleDoorIndex = function(o) return o.part or -1 end } -- no double doors here
        local squares = {}
        getCell = function() return { getGridSquare = function(_, x, y, z) return squares[x .. "," .. y .. "," .. z] end } end
        -- Building 1 of scopeIndex, as the game hands it: a square's building has the def.
        local house = { getDef = function() return building(0, 0, "kitchen", "bedroom") end }
        local function square(x, y, inside, seen)
            local s = { objects = {} }
            s.getX, s.getY, s.getZ = function() return x end, function() return y end, function() return 0 end
            s.getBuilding = function() return inside and house or nil end
            s.isInARoom = function() return inside end
            s.isCanSee = function() return seen end
            s.getSpecialObjects = function() return list(s.objects) end
            -- No window frames on these squares (the next test has them).
            s.getObjects = function() return list(s.objects) end
            s.hasWindowFrame = function() return false end
            squares[x .. "," .. y .. ",0"] = s
            return s
        end
        -- As the game: the object keeps its square when it is taken off (RemoveTileObject), and its index among the square's objects is then -1.
        local function put(sq, o)
            o.getSquare = function() return sq end
            o.getObjectIndex = function() for i, x in ipairs(sq.objects) do if x == o then return i - 1 end end return -1 end
            sq.objects[#sq.objects + 1] = o
            return o
        end
        -- A lock is not seen by looking: asking a stand-in for one fails the test.
        local function noLock() error("a lock was read", 2) end
        local function door(t)
            return { classes = { IsoObject = true, IsoDoor = true }, isNorth = function() return t.north == true end, isOpen = function() return t.open == true end,
                isLockedByKey = noLock, isLocked = noLock, hasModData = noLock, getModData = noLock, isBarricaded = function() return t.barricaded == true end,
                isExterior = function() return t.exterior ~= false end }
        end
        local function window(t)
            return { classes = { IsoObject = true, IsoWindow = true }, isNorth = function() return t.north == true end, isOpen = function() return t.open == true end,
                isLocked = noLock, isPermaLocked = noLock, isSmashed = function() return t.smashed == true end,
                isGlassRemoved = function() return t.cleared == true end, isBarricaded = function() return t.barricaded == true end, isExterior = function() return t.exterior ~= false end }
        end
        -- Inside squares of the house on its north wall (y 0, across is y -1) and west wall (x 0,
        -- across is x -1), and the outside squares around them.
        for x = 0, 10 do square(x, -1, false, true) end
        for y = 0, 10 do square(-1, y, false, true) end
        put(square(5, 0, true, true), door({ north = true }))                                    -- C: closed
        put(square(8, 0, true, true), door({ north = true, open = true, barricaded = true }))    -- B: a barricade first
        put(square(3, 0, true, true), door({ north = true, exterior = false }))                  -- interior: no way in
        put(square(7, 0, true, false), door({ north = true, open = true }))                      -- open, but seen from neither side...
        squares["7,-1,0"].isCanSee = function() return false end                                    -- ...so not taken
        put(square(0, 5, true, true), window({}))                                                -- c: closed (locked or not: not seen)
        put(square(0, 9, true, true), door({}))                                                  -- C
        put(square(0, 7, true, true), window({ smashed = true, cleared = true }))                -- g: broken, the glass cleared
        put(square(0, 8, true, true), window({}))                                                -- c
        put(square(9, 0, true, true), { classes = { IsoObject = true, IsoThumpable = true }, isDoor = function() return true end, isNorth = function() return true end,
            isBarricaded = function() return false end, isOpen = function() return false end, isLockedByPadlock = noLock,
            getLockedByCode = noLock, isLockedByKey = noLock, isLocked = noLock }) -- C: built, closed
        -- A gate the player built in the yard, no building on either side: no way in.
        put(square(20, 20, false, true), { classes = { IsoThumpable = true }, isDoor = function() return true end, isNorth = function() return true end,
            isBarricaded = function() return false end, isOpen = function() return true end })
        square(20, 19, false, true)
        -- The player upstairs: the ground floor's ways in are still the ones looked at.
        local player = { getPlayerNum = function() return 0 end, getX = function() return 5 end, getY = function() return 5 end, getZ = function() return 1 end }
        Work.finish(Watch.waysJob(Body.of(player)))
        local s = Access.summary("0,0,10,10")
        eq(s.n, 7, "doors at 5,0 9,0 0,9 closed; 8,0 barricaded; windows 0,5 and 0,8 closed; 0,7 broken")
        eq(s.codes.C, 3) eq(s.codes.B, 1) eq(s.codes.c, 2) eq(s.codes.g, 1)
        eq(s.value, "open", "the broken window") eq(s.open, 1) eq(s.shut, 6) near(s.since, 12)
        eq(Access.count, 1, "the yard's gate belongs to no building")
        -- An hour on: the front door broken down (gone from its square), the square of the closed
        -- window at 0,5 no longer loaded. The door's way is a gap now; the window keeps what it was, and when.
        hour = 13
        squares["5,0,0"].objects = {}
        squares["0,5,0"] = nil
        Work.finish(Watch.waysJob(Body.of(player)))
        local byKey = {}
        for _, w in ipairs(Access.ways("0,0,10,10")) do byKey[w.x .. "," .. w.y .. w.edge] = w end
        eq(byKey["5,0N"].code, "X") near(byKey["5,0N"].at, 13)
        eq(byKey["0,5W"].code, "c", "not loaded is not gone") near(byKey["0,5W"].at, 12)
        near(byKey["8,0N"].at, 13, 1e-9, "seen again")
        -- A window taken off its square while the player looks (OnObjectAboutToBeRemoved): a gap.
        getSpecificPlayer = function() return player end getNumActivePlayers = function() return 1 end
        Watch.wayRemoved(squares["0,8,0"].objects[1])
        for _, w in ipairs(Access.ways("0,0,10,10")) do byKey[w.x .. "," .. w.y .. w.edge] = w end
        eq(byKey["0,8W"].code, "x")
        -- Every way of it gone while the player was away (GPT's review): nothing of the building
        -- is found, and still each kept way on a loaded, seen square is a gap now.
        hour = 14
        for _, key in ipairs({ "8,0,0", "0,7,0", "0,9,0", "9,0,0" }) do squares[key].objects = {} end
        squares["0,8,0"].objects = {}
        Work.finish(Watch.waysJob(Body.of(player)))
        for _, w in ipairs(Access.ways("0,0,10,10")) do byKey[w.x .. "," .. w.y .. w.edge] = w end
        eq(byKey["8,0N"].code, "X") eq(byKey["0,7W"].code, "x") eq(byKey["0,9W"].code, "X") eq(byKey["9,0N"].code, "X") near(byKey["9,0N"].at, 14)
        eq(byKey["0,5W"].code, "c", "still not loaded")
        -- Not a door or a window: nothing asked of the game, nothing kept.
        local before = Access.version
        Watch.wayRemoved({ classes = { IsoObject = true } })
        eq(Access.version, before)
        getCell, getGameTime, getTimestampMs, instanceof, getSpecificPlayer = saved.getCell, saved.getGameTime, saved.getTimestampMs, saved.instanceof, saved.getSpecificPlayer
        getNumActivePlayers = nil
        IsoDoor = saved.IsoDoor
        Access.reset()
    end)

    -- Engine facts this follows (javap -c, 42.22.2): CellLoader adds a map window frame as an
    -- IsoWindowFrame with AddObject, so it is in getObjects() and not in getSpecialObjects();
    -- hasWindow() is an IsoWindow on that edge of its square; canClimbThrough refuses a barricade
    -- and otherwise only what it refuses for a window too; it has no isExterior (IsoWindow.isExterior is "exactly one side isInARoom").
    -- IsoDoor.toggleDoubleDoorObject opens a double door by RemoveTileObject on its middle leaves
    -- (which fires OnObjectAboutToBeRemoved) and a new door on the square beside.
    -- A window the player built (javap -c, 42.22.2): an IsoThumpable whose sprite has WindowN or
    -- WindowW (IsoObject.isWindow), among the special objects; canClimbThrough refuses only a
    -- barricade (and what it refuses for any window); its `open` is the door code's, never a
    -- window's; it has no broken state; a window fitted on its edge is the game's "window in frame".
    test("access: an empty window frame or built window is a way through; a window taken out of its frame leaves one; a double door opened is not a door taken away", function()
        scopeIndex()
        Access.reset()
        local Watch = require "SecondNature/Map/Watch"
        local Work = require "SecondNature/Core/Runtime/Work"
        local saved = { getCell = getCell, getGameTime = getGameTime, getTimestampMs = getTimestampMs, instanceof = instanceof, getSpecificPlayer = getSpecificPlayer, IsoDoor = IsoDoor }
        local hour = 20
        getGameTime = function() return { getWorldAgeHours = function() return hour end } end
        getTimestampMs = function() return 0 end
        instanceof = function(o, cls) return type(o) == "table" and o.classes ~= nil and o.classes[cls] == true end
        IsoDoor = { getDoubleDoorIndex = function(o) return o.part or -1 end }
        local squares = {}
        getCell = function() return { getGridSquare = function(_, x, y, z) return squares[x .. "," .. y .. "," .. z] end } end
        local house = { getDef = function() return building(0, 0, "kitchen", "bedroom") end }
        -- A square keeps its special objects (doors, windows) and its other objects (frames); the
        -- game's getObjects holds both, and hasWindowFrame is whether an IsoWindowFrame is among them.
        local function square(x, y, inside, seen)
            local s = { special = {}, other = {} }
            s.getX, s.getY, s.getZ = function() return x end, function() return y end, function() return 0 end
            s.getBuilding = function() return inside and house or nil end
            s.isInARoom = function() return inside end
            s.isCanSee = function() return seen end
            s.getSpecialObjects = function() return list(s.special) end
            s.getObjects = function()
                local all = {}
                for _, o in ipairs(s.special) do all[#all + 1] = o end
                for _, o in ipairs(s.other) do all[#all + 1] = o end
                return list(all)
            end
            s.hasWindowFrame = function()
                for _, o in ipairs(s.other) do if o.classes.IsoWindowFrame then return true end end
                return false
            end
            squares[x .. "," .. y .. ",0"] = s
            return s
        end
        local function noLock() error("a lock was read", 2) end
        local function window(sq, north)
            local o = { classes = { IsoObject = true, IsoWindow = true }, isNorth = function() return north end, isOpen = function() return false end, isLocked = noLock,
                isPermaLocked = noLock, isSmashed = function() return false end, isGlassRemoved = function() return false end, isBarricaded = function() return false end,
                isExterior = function() return true end, getSquare = function() return sq end, getObjectIndex = function() return 0 end }
            sq.special[#sq.special + 1] = o
            return o
        end
        -- No isExterior: a frame has none, so asking one fails the test.
        local function frame(sq, north, barricaded)
            local o = { classes = { IsoObject = true, IsoWindowFrame = true }, isNorth = function() return north end, isBarricaded = function() return barricaded == true end,
                getSquare = function() return sq end, getObjectIndex = function() return 0 end }
            o.hasWindow = function()
                for _, w in ipairs(sq.special) do if w.classes.IsoWindow and w.isNorth() == north then return true end end
                return false
            end
            sq.other[#sq.other + 1] = o
            return o
        end
        local function door(sq, north, part)
            local o = { classes = { IsoObject = true, IsoDoor = true }, part = part, isNorth = function() return north end, isOpen = function() return false end,
                isLockedByKey = noLock, isLocked = noLock, isBarricaded = function() return false end, isExterior = function() return true end, getSquare = function() return sq end, getObjectIndex = function() return 0 end }
            sq.special[#sq.special + 1] = o
            return o
        end
        -- Asking a built window whether it is open, or for any lock, fails the test.
        local function built(sq, north, barricaded)
            local o = { classes = { IsoObject = true, IsoThumpable = true }, isDoor = function() return false end, isWindow = function() return true end,
                isNorth = function() return north end, isBarricaded = function() return barricaded == true end, isOpen = function() error("a built window's open was read", 2) end,
                isLocked = noLock, isLockedByKey = noLock, isLockedByPadlock = noLock, getLockedByCode = noLock, getSquare = function() return sq end, getObjectIndex = function() return 0 end }
            sq.special[#sq.special + 1] = o
            return o
        end
        local function take(sq, o)
            for _, l in ipairs({ sq.special, sq.other }) do
                for i = #l, 1, -1 do if l[i] == o then table.remove(l, i) end end
            end
        end
        for x = -1, 10 do square(x, -1, false, true) end
        for y = 0, 10 do square(-1, y, false, true) end
        for x = 0, 10 do for y = 0, 10 do square(x, y, true, true) end end
        -- North wall (across is y -1, outside): an empty frame, a barricaded empty frame, a frame
        -- holding a closed window, and an empty frame seen from neither side.
        frame(squares["2,0,0"], true)
        frame(squares["4,0,0"], true, true)
        local win6 = window(squares["6,0,0"], true)
        frame(squares["6,0,0"], true)
        frame(squares["8,0,0"], true)
        squares["8,0,0"].isCanSee = function() return false end
        squares["8,-1,0"].isCanSee = function() return false end
        -- Inside, between two rooms: an empty frame on the west edge of 5,5 (across 4,5, also a room).
        frame(squares["5,5,0"], false)
        -- Windows the player built: on the north wall an empty one, a barricaded one and one with a
        -- closed window fitted; one between two squares of the house (1,5 west, across 0,5); one in
        -- a yard with no building on either side.
        local built3 = built(squares["3,0,0"], true)
        built(squares["5,0,0"], true, true)
        -- (the window first among the square's objects, so the frame's reading would come last)
        local win7 = window(squares["7,0,0"], true)
        built(squares["7,0,0"], true)
        built(squares["1,5,0"], false)
        built(square(20, 20, false, true), true)
        square(20, 19, false, true)
        -- West wall (across is x -1, outside): a double door, parts 1 to 4 at y 2 to 5, shut.
        local leaves = {}
        for i = 1, 4 do leaves[i] = door(squares["0," .. (i + 1) .. ",0"], false, i) end
        local player = { getPlayerNum = function() return 0 end, getX = function() return 5 end, getY = function() return 5 end, getZ = function() return 0 end }
        getSpecificPlayer = function() return player end getNumActivePlayers = function() return 1 end
        Work.finish(Watch.waysJob(Body.of(player)))
        local s = Access.summary("0,0,10,10")
        eq(s.n, 10, "frames at 2,0 and 4,0, the window at 6,0 (its frame is the window's), built windows at 3,0 and 5,0, the window at 7,0 (its built frame is the window's), the double door's 4 parts")
        eq(s.codes.o, 2, "the empty frame and the empty built window: ways through, as a window open") eq(s.codes.b, 2, "the barricaded frame and built window")
        eq(s.codes.c, 2, "the windows in their frames")
        eq(Access.count, 1, "the yard's built window belongs to no building")
        eq(s.codes.C, 4) eq(s.value, "open")
        local function byKey()
            local out = {}
            for _, w in ipairs(Access.ways("0,0,10,10")) do out[w.x .. "," .. w.y .. w.edge] = w end
            return out
        end
        eq(byKey()["8,0N"], nil, "not seen from either side") eq(byKey()["5,5W"], nil, "between two rooms: no way in")
        eq(byKey()["1,5W"], nil, "a built window inside the house: no way in")
        eq(byKey()["3,0N"].code, "o") eq(byKey()["5,0N"].code, "b") eq(byKey()["7,0N"].code, "c")
        -- The window taken out of its frame (OnObjectAboutToBeRemoved with it still there): the
        -- frame stays, so the way is an empty frame now, not a gap.
        hour = 21
        Watch.wayRemoved(win6)
        take(squares["6,0,0"], win6)
        eq(byKey()["6,0N"].code, "o") near(byKey()["6,0N"].at, 21)
        -- The frame at 2,0 taken away with its wall: a gap.
        local f2 = squares["2,0,0"].other[1]
        Watch.wayRemoved(f2)
        take(squares["2,0,0"], f2)
        eq(byKey()["2,0N"].code, "x")
        -- The same for a built one: its window taken out leaves it empty; it taken down is a gap.
        Watch.wayRemoved(win7)
        take(squares["7,0,0"], win7)
        eq(byKey()["7,0N"].code, "o")
        Watch.wayRemoved(built3)
        take(squares["3,0,0"], built3)
        eq(byKey()["3,0N"].code, "x")
        -- The double door opened: the game takes parts 2 and 3 off their squares (the event fires
        -- for each) and puts an open door on the square beside each. Not a door taken away, by the
        -- event or by the next look.
        hour = 22
        local before = Access.version
        for i = 2, 3 do
            Watch.wayRemoved(leaves[i])
            take(squares["0," .. (i + 1) .. ",0"], leaves[i])
            leaves[i] = door(squares["1," .. (i + 1) .. ",0"], true, i)
        end
        eq(Access.version, before, "the event changed nothing")
        Work.finish(Watch.waysJob(Body.of(player)))
        eq(byKey()["0,3W"].code, "C", "kept as last seen: the leaf only swung") eq(byKey()["0,4W"].code, "C") near(byKey()["0,3W"].at, 20)
        -- Every part of it destroyed: nothing of a double door is left within reach, so the ways are gone.
        hour = 23
        for i = 1, 4 do take(leaves[i].getSquare(), leaves[i]) end
        Work.finish(Watch.waysJob(Body.of(player)))
        for y = 2, 5 do eq(byKey()["0," .. y .. "W"].code, "X", "0," .. y) end
        getCell, getGameTime, getTimestampMs, instanceof, getSpecificPlayer, IsoDoor = saved.getCell, saved.getGameTime, saved.getTimestampMs, saved.instanceof, saved.getSpecificPlayer, saved.IsoDoor
        getNumActivePlayers = nil
        Access.reset()
    end)
end

T.finish()
