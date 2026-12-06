-- Findings of the final reviews, across modules. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/map/final_reviews.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near

local Json = require "SecondNature/Core/Lang/Json"
local Roads = require "SecondNature/Map/Roads"
local Memory = require "SecondNature/Core/World/Memory"
local World = require "SecondNature/Core/World/Buildings"
local Kinds = require "SecondNature/Map/Kinds"
local Items = require "SecondNature/Map/Items"
local Search = require "SecondNature/Map/Search"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Places = require "SecondNature/Map/Places"
local Sightings = require "SecondNature/Map/Sightings"
local Query = require "SecondNature/Map/Query"
local Packs = require "SecondNature/Map/Packs"
local Revisit = require "SecondNature/Map/Revisit"
local Travel = require "SecondNature/Map/Travel"
T.quietLog()

-- The stand-ins for the game that Files and the modules over it need.
T.installGame()

local item, town2, build = T.item, T.town2, T.build

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
local function lines(list)
    local i = 0
    return { readLine = function() i = i + 1 return list[i] end, close = function() end }
end
local function manifestLine(id, lineage, version, extra)
    local m = { pack = 1, providerId = id, lineageId = lineage, version = version, license = "CC-BY-4.0", attribution = "Mapped by " .. id,
        domains = { "places" }, builds = { "42" }, maps = { "Muldraugh, KY" }, access = "owner-published test data" }
    for k, v in pairs(extra or {}) do m[k] = v end
    -- `access = false` leaves the statement out.
    if m.access == false then m.access = nil end
    return Json.encode(m)
end
local function loadPacks(packs, kept, known, damaged, extra)
    Packs.reset()
    Packs.applySettings(known)
    local mods = {}
    for mod in pairs(packs) do mods[#mods + 1] = mod end
    table.sort(mods)
    local env = { mods = mods, build = "42.22.2", maps = { "Muldraugh, KY" },
        open = function(mod) return packs[mod] and lines(packs[mod]) end,
        load = function(id)
            local out = { rows = kept[id], damaged = damaged and damaged[id] or false }
            return function() return true end, out
        end }
    for k, v in pairs(extra or {}) do env[k] = v end
    local step = Packs.loadJob(env)
    for _ = 1, 10000 do if step() then break end end
end
local function keptOf(id)
    -- What Game keeps of a provider read well, as the rows the file would hold.
    local p = Packs.providers[id]
    local rows, encode = Packs.cacheRows(p)
    local out = {}
    for i, r in ipairs(rows) do out[i] = Json.decode(Json.encode(encode(r))) end
    return out
end
local place = '{"id":"1","name":"Shop","x":7,"y":8}'
local function pooled(groups, scope)
    local rows = { { t = "scope", id = scope or "g|sp", n = 100, brier = 0, base = 0, buildings = { "a", "b", "c", "d" }, windows = { 1, 2, 3 } } }
    -- Each group's outcomes came from two windows (as saved since pooling counts the windows
    -- of the outcomes it borrows), unless the test says otherwise.
    for key, sf in pairs(groups) do rows[#rows + 1] = { t = "group", key = key, s = sf[1], f = sf[2], w = sf[3] or { 1, 2 } } end
    Revisit.load(rows)
end

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for fonts.
T.installUI()
T.loadKeepingEnv("SecondNature/Map/Game")

-- A player to be told things, above whose head the adapter says them.
local told = {}
do
    local player = T.S.load("core/body/double.lua").player({ num = 0 })
    function getNumActivePlayers() return 1 end
    function getSpecificPlayer(n) if n == 0 then return player end return nil end
    HaloTextHelper = { addGoodText = function(_, text) told[#told + 1] = text end, addBadText = function(_, text) told[#told + 1] = text end }
end

test("lab find: a whole item ID matches only that item; part of one matches every ID it is in", function()
    local function rec(ids) return { text = "x", field = function(name) if name == "id" then return ids end return nil end } end
    local whole, part = Query.parse("id:base.saw"), Query.parse("id:saw")
    eq((Query.eval(whole, rec({ "base.saw" }))), true)
    eq((Query.eval(whole, rec({ "base.saw_flint" }))), false, "not the flint saw")
    eq((Query.eval(whole, rec({ "base.sawflylarva" }))), false, "nor a caterpillar")
    eq((Query.eval(part, rec({ "base.saw_flint" }))), true) eq((Query.eval(part, rec({ "base.sawflylarva" }))), true)
end)
test("the game checks the rules and the world, says so once, and a changed mod folder or version is a change of the manifest", function()
    local Game = require "SecondNature/Map/Game"
    Revisit.reset()
    local value = { HoursForLootRespawn = 168, MaxItemsForLootRespawn = 5, SeenHoursPreventLootRespawn = 0, ConstructionPreventsLootRespawn = true }
    told = {}
    local s1 = getSandboxOptions
    getSandboxOptions = function() return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end } end
    eq(Game.checkRules("test"), "first") eq(Game.checkRules("test"), "same") eq(#told, 0)
    value.MaxItemsForLootRespawn = 8
    eq(Game.checkRules("test"), "changed") eq(#told, 1) eq(told[1], "UI_SecondNature_map_rulesChanged")
    eq(Game.checkRules("test"), "same") eq(#told, 1, "told once, not on every check")
    getSandboxOptions = s1
    Revisit.reset()
    -- A manifest from before the layout was kept: that part is not a change.
    local now = { game = "42.22.2 x", mod = "2.2.1", mods = "A;B", layout = "A:42:1.0;B:common:2" }
    eq(#Game.manifestChanges({ game = "42.22.2 x", mod = "2.2.1", mods = "A;B" }, now), 0)
    eq(table.concat(Game.manifestChanges({ game = "42.22.2 x", mod = "2.2.1", mods = "A;B", layout = "A:42:1.0;B:42:2" }, now), ","), "layout", "a mod now read from another version folder")
    eq(table.concat(Game.manifestChanges({ game = "42.22.2 x", mod = "2.2.1", mods = "B;A", layout = now.layout }, now), ","), "mods", "the same mods in another load order")
    eq(#Game.manifestChanges(nil, now), 0)
end)

test("lab find: a basement linked to the house above is part of it in ALL_OF ... WITHIN building, not a building of its own", function()
    local function rows(t) return { size = function() return #t end, get = function(_, i) return t[i + 1] end } end
    local function def(x, z, ...)
        local rs = {}
        for _, n in ipairs({ ... }) do rs[#rs + 1] = { getName = function() return n end, getZ = function() return z end } end
        return { getRooms = function() return rows(rs) end, getX = function() return x end, getY = function() return 0 end, getX2 = function() return x + 10 end, getY2 = function() return 10 end }
    end
    local step = Items.builder(rows({ item("Hammer", "Base.Hammer", "Tool"), item("Nails", "Base.Nails", "Material") }))
    while not step() do end
    -- The house (kitchen) at x 0, its basement under it, and a basement with nothing above it at x 500.
    local defs = { def(0, 0, "kitchen"), def(0, -1, "storageunit"), def(500, -1, "storageunit") }
    step = World.builder(rows(defs))
    while not step() do end
    local link = World.linker(function(x, y)
        for _, d in ipairs(defs) do
            if d:getRooms():get(0):getZ() == 0 and x >= d:getX() and x < d:getX2() and y >= d:getY() and y < d:getY2() then return d end
        end
        return nil
    end)
    while not link() do end
    build({ suburbs = { kitchen = { counter = { rolls = 1, items = { "Nails", 40 } } }, storageunit = { crate = { rolls = 1, items = { "Hammer", 50 } } } } })
    Memory.reset() Places.list, Places.routes = {}, {}
    local found = Search.run("ALL_OF(nails, hammer) WITHIN building", 0, 0, 20, {})
    local houses, basements = 0, 0
    for _, r in ipairs(found) do
        if r.building then
            if r.building.basement then basements = basements + 1 else houses = houses + 1 near(r.chance, 0.4 * 0.5, 1e-9) end
        end
    end
    eq(houses, 1, "the house, with nails above and a hammer in its basement") eq(basements, 0, "no basement listed on its own")
    -- The very box of the house above (4 basements on the 42.22.2 map): still a building of its own, linked.
    eq(World.fromDef(defs[2]).id ~= World.fromDef(defs[1]).id, true, "not the same building")
    eq(World.fromDef(defs[2]).over, World.fromDef(defs[1]).id)
    -- Ids saved before stay as they were: the house keeps its plain box, and a basement under no
    -- building with its box keeps the plain box too (Claude's review: suffixing every basement lost
    -- what was saved of each). Only the basement that shares the house's box is told apart.
    eq(World.fromDef(defs[1]).id, "0,0,10,10") eq(World.fromDef(defs[2]).id, "0,0,10,10:b-1")
    eq(World.fromDef(defs[3]).id, "500,0,510,10", "a basement whose box nothing else has keeps the id it had")
    eq(Kinds.title(World.fromDef(defs[3])), "UI_SecondNature_map_Basement", "a basement under no building says what it is")
    -- The basement indexed before the house: the same ids, and both found by their defs.
    local swapped = { def(0, -1, "storageunit"), def(0, 0, "kitchen") }
    step = World.builder(rows(swapped))
    while not step() do end
    eq(World.fromDef(swapped[2]).id, "0,0,10,10", "the house keeps the plain box") eq(World.fromDef(swapped[1]).id, "0,0,10,10:b-1")
    eq(World.byId["0,0,10,10"], World.fromDef(swapped[2])) eq(World.byId["0,0,10,10:b-1"], World.fromDef(swapped[1]))
end)

test("final review: arriving short of a chosen part's end, at a stop on the road, leaves the part undriven", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    -- The stop is on Main St at x 250, where the part ends; the arrival radius is 15.
    Route.goTo({ name = "On the road", x = 250, y = 100 })
    eq(Route.choosePart(Roads.at(200, 100, 10), 150, 100, 250, 100, false), true)
    Route.start() Route.calculate("test")
    for _, x in ipairs({ 140, 170, 200, 236 }) do now = now + 1000 px, py = x, 100 Trip.update(px, py, 0) end
    eq(Route.plan.stops[1].done, true, "arrived at x 236, 14 tiles from the stop")
    eq(Route.plan.vias[1].passed, nil, "14 tiles of the part were not driven")
    eq(Route.plan.stops[1].withoutRoad, true, "and it is said")
    -- Three tiles short of where a part and its stop both end: still not driven (GPT's review:
    -- a four-tile allowance let it count).
    Route.clear() Route.resetUndo()
    px, py, now = 130, 100, 0
    Route.goTo({ name = "At the end", x = 250, y = 100 })
    eq(Route.choosePart(Roads.at(200, 100, 10), 150, 100, 250, 100, false), true)
    Route.start() Route.calculate("test")
    for _, x in ipairs({ 140, 170, 200, 230, 247 }) do now = now + 1000 px, py = x, 100 Trip.update(px, py, 0) end
    eq(Route.plan.stops[1].done, true) eq(Route.plan.vias[1].passed, nil, "arrived three tiles short of the part's end")
    Route.clear() Route.resetUndo()
end)

test("final review: an older installed pack does not keep a newer copy past its retention", function()
    -- Version 2 read and kept, with ten days' retention; then only version 1 is installed.
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { retention = 10 }), place, '{"end":1}' } }, {}, {}, nil, { now = 1000 })
    local kept = keptOf("alpha")
    local rows = Packs.settingsRows()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 10 }), place, '{"end":1}' } }, { alpha = kept }, rows, nil, { now = 1000 + 11 * 86400 })
    local p = Packs.providers.alpha
    eq(p.purge, true, "the newer copy is past its ten days: let go")
    eq(p.from, "pack", "version 1, installed and read well, is what is used now")
end)

test("final review: a revisit under new rules is not correlated with one under the old rules", function()
    Revisit.reset()
    eq(Revisit.observe("old|sp|kitchen|1", "b1", 30, true), "counted")
    eq(Revisit.observe("new|sp|kitchen|1", "b1", 31, true), "counted", "same building and day, another rules generation")
    eq(Revisit.observe("new|sp|kitchen|1", "b1", 32, true), "correlated", "but twice under the same rules is one event")
    Revisit.reset()
end)

test("final review: pooling borrows only from outcomes seen across windows, not one window's", function()
    -- Two donor kinds of room, 20 outcomes each, all in window 7: one window's evidence.
    pooled({ ["g|sp|kitchen|2"] = { 14, 6, { 7 } }, ["g|sp|bedroom|2"] = { 13, 7, { 7 } } })
    eq(Revisit.pool("g|sp|garage|2").state, "own", "donors seen in one window only: not pooled")
    -- The same with the donors' outcomes from two windows: pooled.
    pooled({ ["g|sp|kitchen|2"] = { 14, 6, { 7 } }, ["g|sp|bedroom|2"] = { 13, 7, { 8 } } })
    eq(Revisit.pool("g|sp|garage|2").state, "pooled")
    -- And the windows a group was seen in are saved and read back.
    local again = {}
    for _, row in ipairs(Revisit.rows()) do if row.t == "group" and row.key == "g|sp|kitchen|2" then again = row.w end end
    eq(#again, 1) eq(again[1], 7)
    Revisit.reset()
end)

test("final review: a short part is not ticked off at its start or before it", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    eq(Route.choosePart(Roads.at(200, 100, 10), 190, 100, 193, 100, false), true)
    Route.start() Route.calculate("test")
    for _, x in ipairs({ 150, 180, 189 }) do now = now + 1000 px, py = x, 100 Trip.update(px, py, 0) end
    eq(Route.plan.vias[1].passed, nil, "one tile before a three-tile part")
    now = now + 1000 Trip.update(190, 100, 0) now = now + 1000 Trip.update(190, 100, 0)
    eq(Route.plan.vias[1].passed, nil, "standing still at its start")
    now = now + 1000 Trip.update(200, 100, 0)
    eq(Route.plan.vias[1].passed, true, "past its end: driven")
    Route.clear() Route.resetUndo()
end)

test("final review: with only sightings, a place nobody saw is not taken as safe", function()
    town2()
    -- Back St (y 0) is the short way from (100, 10) to (300, 10); the long way goes down to Main St.
    local function quiet(sighted) return Roads.route(100, 10, 300, 10, { objective = "quiet", sighted = sighted }) end
    -- Nothing seen anywhere: unseen ground carries the unknown weight everywhere, so the short way stays best,
    -- and its cost is above its length (1 + 6 * 0.5 = 4 times), not the length as if it were known empty.
    local plain = quiet(function() return nil end)
    eq(plain.roads[1].street.name, "Back St") eq(plain.cost > plain.length * 3.9, true, "unseen is not free: about 4 times the length")
    -- Zombies seen on Back St: it costs more than unseen ground (the long way, about 400 tiles at 4 times,
    -- still costs more, so the route stays; seen danger only ever adds).
    local seen = quiet(function(x, y) return y < 20 and x > 120 and x < 280 and 0.9 or nil end)
    eq(seen.cost > plain.cost, true, "seen zombies make it dearer than unseen ground")
end)

test("final review: the way in worked out again does not turn round in the middle of the road", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    -- Part of Main St from x 150 to x 250, eastwards, then up A St (x 100) to the goal at (100, 10).
    Route.goTo({ name = "Up A St", x = 100, y = 10 })
    eq(Route.choosePart(Roads.at(200, 100, 10), 150, 100, 250, 100, false), true)
    Route.calculate("test")
    local whole = Route.legs[1].length
    -- Legally: on east to the junction with B St (x 300), round by Back St and down A St: no turning at x 250.
    Route.onApproach = function() end
    eq(Route.recalculateApproach(Route.plan.stops[1]), true)
    Route.onApproach = nil
    local leg = Route.legs[1]
    -- After the part ends at x 250 the way goes on east (x grows) before it can turn: it never
    -- heads straight back west along Main St from x 250.
    local reversed = false
    for i = 2, #leg.pts / 2 - 1 do
        local x0, x1, x2 = leg.pts[i * 2 - 3], leg.pts[i * 2 - 1], leg.pts[i * 2 + 1]
        local y1 = leg.pts[i * 2]
        if math.abs(y1 - 100) < 1 and math.abs(x1 - 250) < 1 and x0 < x1 and x2 < x1 then reversed = true end
    end
    eq(reversed, false, "no turn back at the part's end on Main St")
    eq(leg.length >= whole - 1, true, "the way in is no shorter than the route the planner allows: " .. leg.length .. " vs " .. whole)
    Route.clear() Route.resetUndo()
end)

test("final review: groups too small to test for agreement are not pooled on trust", function()
    -- Claude's case: kitchen 4/4, office 4/4, bedroom 0/4, storage 0/4, garage 1/2, hall 1/2 - all
    -- below the 5 outcomes a group needs to be tested. Nothing shows they agree (they plainly do not).
    pooled({ ["g|sp|kitchen|2"] = { 4, 0 }, ["g|sp|office|2"] = { 4, 0 }, ["g|sp|bedroom|2"] = { 0, 4 },
        ["g|sp|storage|2"] = { 0, 4 }, ["g|sp|garage|2"] = { 1, 1 }, ["g|sp|hall|2"] = { 1, 1 } })
    eq(Revisit.pool("g|sp|shop|2").state, "own", "no two groups large enough to test: not pooled")
    local p = Revisit.estimate("g|sp|kitchen|2")
    near(p, (1 + 4) / (2 + 4), 1e-9, "kitchen stands on its own Beta(1, 1): 5/6, not pulled to 0.73")
    Revisit.reset()
end)

test("final review: working out only the next leg starts it from the stop, keeping the walk off the road", function()
    town2() px, py, now, driving = 100, 10, 0, true
    Route.clear() Route.resetUndo()
    -- A stop 25 tiles off Back St (y 0), then one further on.
    Route.goTo({ name = "Off the road", x = 180, y = 25 }) Route.addStop({ name = "Next", x = 300, y = 60 }, "last")
    Route.calculate("test")
    local full = Route.legs[2].startGap
    near(full, 25, 1)
    Route.recalculate(Route.plan.stops[2], false)
    local leg = Route.legs[2]
    near(leg.startGap, full, 0.5, "the same 25 tiles from the stop to the road as when everything is worked out")
    Route.clear() Route.resetUndo()
end)

test("final review: a floor or region ticked leaves the others of that facet on offer", function()
    eq(Query.print(Query.withoutField(Query.parse("kind:saved floor=0 axe"), "floor")), "kind:saved axe")
    eq(Query.print(Query.withoutField(Query.parse("kind:saved (floor=0 | floor=1)"), "floor")), "kind:saved", "an either all on floors goes")
    eq(Query.print(Query.withoutField(Query.parse("kind:saved (floor=0 | axe)"), "floor")), "kind:saved (floor=0 | axe)", "an either with something else stays")
    local FilterMenu = require "SecondNature/Map/UI/FilterMenu"
    local box = {}
    -- First the search with nothing on floors: floors 0 and 1 on show.
    local job1 = { tree = Query.parse("kind:saved"), facets = { floor = { [0] = 2, [1] = 1 } } }
    FilterMenu.keepFacets(box, job1)
    -- Then floor 0 ticked: only floor 0 on show, floor 1 must still be offered.
    local job2 = { tree = Query.parse("kind:saved floor=0"), facets = { floor = { [0] = 2 } } }
    FilterMenu.keepFacets(box, job2)
    local labels = {}
    for _, r in ipairs(FilterMenu.add(job2.tree, job2, function() end)) do
        if r.id == "floor" then for _, c in ipairs(r.children()) do labels[#labels + 1] = c.id end end
    end
    local has1 = false
    for _, id in ipairs(labels) do if id == "floor1" then has1 = true end end
    eq(has1, true, "floor 1 can still be added")
    -- Another query altogether: what was kept for the last one is not offered.
    local job3 = { tree = Query.parse("kind:listed"), facets = { floor = { [3] = 1 } } }
    FilterMenu.keepFacets(box, job3)
    eq(job3.seenFacets.floor[1], nil) eq(job3.seenFacets.floor[3], true)
end)

test("final review: a stretch marked never can still be put on the leg it fits, as choosing it lifts the ban", function()
    town2() px, py, now, driving = 100, 90, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 100, y = 5 }) Route.addStop({ name = "Two", x = 300, y = 5 }, "last")
    Route.setObjective("short")
    local main = Roads.at(200, 100, 10)
    Route.chooseRoad(main, "avoid")
    eq(#Route.plan.avoid, 1)
    local got, why = nil, nil
    Route.previewBestVia(main, {}, function(p, w) got, why = p, w end)
    eq(type(got), "table", "a leg is found: " .. tostring(why))
    eq(Route.apply(got), true)
    eq(#Route.plan.avoid, 0, "the ban is lifted by using it") eq(#Route.plan.vias, 1)
    Route.clear() Route.resetUndo()
end)

test("final review: a rejected leg of a new trip still drops the trip given up; windows only from groups that lend", function()
    Travel.load({})
    Travel.addLeg(100, 120, "Old")
    eq(Travel.addLeg(1, 1000, "New"), nil, "a leg that is no reading")
    eq(Travel.pending, nil, "the trip given up is dropped all the same")
    eq(Travel.finishTrip(), nil) eq(Travel.eta, nil, "nothing counted")
    Travel.load({})
    -- Two five-outcome donors in window 7, and one outcome of a third group in window 8.
    pooled({ ["g|sp|kitchen|2"] = { 3, 2, { 7 } }, ["g|sp|bedroom|2"] = { 3, 2, { 7 } }, ["g|sp|hall|2"] = { 1, 0, { 8 } } })
    eq(Revisit.pool("g|sp|garage|2").state, "own", "the second window came from a group that lends nothing")
    Revisit.reset()
end)

test("final review: an older pack's longer retention does not keep a newer copy; a long sighting is marked to be saved", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { retention = 1 }), place, '{"end":1}' } }, {}, {}, nil, { now = 1000 })
    local kept = keptOf("alpha")
    local rows = Packs.settingsRows()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 30 }), place, '{"end":1}' } }, { alpha = kept }, rows, nil, { now = 1000 + 2 * 86400 })
    eq(Packs.providers.alpha.purge, true, "the newer copy's one day is what counts, not the older pack's thirty")
    local Sightings = require "SecondNature/Map/Sightings"
    Sightings.reset()
    Sightings.see({ 10, 10 }, 100)
    Sightings.dirty = false
    for i = 1, 30 do Sightings.see({ 10, 10 }, 100 + i * 0.01) end
    eq(Sightings.dirty, true, "an encounter seen for 0.3 hours is saved with its time")
    Sightings.reset()
end)

test("final review 2: the way in from a chosen road's end at a junction may turn there", function()
    town2() px, py, now, driving = 300, 110, 0, true
    Route.clear() Route.resetUndo()
    -- Main St chosen whole; the stop up A St. The planner drives Main St west and turns up A St at (100, 100).
    Route.goTo({ name = "Up A St", x = 100, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.calculate("test")
    local whole = Route.legs[1].length
    Route.onApproach = function() end
    eq(Route.recalculateApproach(Route.plan.stops[1]), true)
    Route.onApproach = nil
    near(Route.legs[1].length, whole, 1, "no detour to the dead end and back")
    Route.clear() Route.resetUndo()
end)

test("final review 2: arriving by a big building's edge does not count a road with much of it undriven", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    -- A building from x 230 to 330 just south of Main St; its middle is far from the road.
    Route.goTo({ name = "Big", x = 280, y = 126, box = { 230, 102, 330, 150 } })
    eq(Route.choosePart(Roads.at(200, 100, 10), 150, 100, 250, 100, false), true)
    Route.start() Route.calculate("test")
    for _, x in ipairs({ 140, 170, 200, 226 }) do now = now + 1000 px, py = x, 100 Trip.update(px, py, 0) end
    eq(Route.plan.stops[1].done, true, "arrived by the building's edge")
    eq(Route.plan.vias[1].passed, nil, "24 tiles of the part were not driven")
    Route.clear() Route.resetUndo()
end)

T.finish()
