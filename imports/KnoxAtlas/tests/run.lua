-- Behaviour of the pure modules. Expected values are worked out by hand from the
-- request or from the game's own rules, never from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder]
package.path = "Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
local failed, passed, current = 0, 0, ""
local function test(name, fn)
    current = name
    local ok, why = pcall(fn)
    if ok then passed = passed + 1 else failed = failed + 1 print("FAIL " .. name .. "\n     " .. tostring(why)) end
end
local function eq(got, want, what)
    if got ~= want then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end
local function near(got, want, tolerance, what)
    if not got or math.abs(got - want) > (tolerance or 1e-6) then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

local Util = require "KnoxAtlas/Util"
local Json = require "KnoxAtlas/Json"
local Log = require "KnoxAtlas/Log"
Log.sink = function() end
local Restock = require "KnoxAtlas/Restock"
local Loot = require "KnoxAtlas/Loot"
local Roads = require "KnoxAtlas/Roads"
local Memory = require "KnoxAtlas/Memory"
local World = require "KnoxAtlas/World"
local Items = require "KnoxAtlas/Items"
local Search = require "KnoxAtlas/Search"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Names = require "KnoxAtlas/Names"
local Places = require "KnoxAtlas/Places"
local Store = require "KnoxAtlas/Store"

-- Utilities ------------------------------------------------------------------
test("compass: +x is east, +y is south, every octant", function()
    local want = { { 1, 0, "E" }, { 1, 1, "SE" }, { 0, 1, "S" }, { -1, 1, "SW" }, { -1, 0, "W" }, { -1, -1, "NW" }, { 0, -1, "N" }, { 1, -1, "NE" }, { 0, 0, "E" } }
    for _, w in ipairs(want) do eq(Util.compass(0, 0, w[1], w[2]), w[3]) end
end)
test("project clamps to the segment ends", function()
    local d, x, y, t = Util.project(5, 3, 0, 0, 10, 0)
    eq(d, 3) eq(x, 5) eq(y, 0) eq(t, 0.5)
    d, x = Util.project(13, 4, 0, 0, 10, 0)
    eq(d, 5) eq(x, 10)
end)
test("distances and durations read naturally", function()
    eq(Util.distance(322, false), "320 m") eq(Util.distance(1499, false), "1.5 km")
    eq(Util.duration(42), "42 s") eq(Util.duration(150), "3 min") eq(Util.duration(4620), "1 h 17 min")
end)
test("sortBy keeps ties in order", function()
    local l = Util.sortBy({ { 1, "a" }, { 0, "b" }, { 1, "c" }, { 0, "d" } }, function(v) return v[1] end)
    eq(l[1][2] .. l[2][2] .. l[3][2] .. l[4][2], "bdac")
end)

-- JSON -------------------------------------------------------------------------
test("json encodes to the documented text", function()
    eq(Json.encode({ b = true, a = { 1, 2.5, -3 }, c = 'q"\\\n' }), '{"a":[1,2.5,-3],"b":true,"c":"q\\"\\\\\\n"}')
    eq(Json.encode({}), "{}")
    eq(Json.encode({ x = 1 / 0 }), '{"x":null}') eq(Json.encode({ 0.000024 }), "[0.000024]", "small numbers survive")
end)
test("json survives a round trip", function()
    local v = Json.decode(Json.encode({ list = { "x", "y" }, n = -12.25, t = { k = { deep = "v\tw" } } }))
    eq(v.list[2], "y") eq(v.n, -12.25) eq(v.t.k.deep, "v\tw")
end)
test("json rejects damaged text instead of guessing", function()
    for _, bad in ipairs({ "", "{", '{"a":1', "[1,]", '{"a" 1}', '"open', "nope", "{} x" }) do
        local v, why = Json.decode(bad)
        eq(v, nil, bad) assert(why, "no reason for " .. bad)
    end
end)

-- Files --------------------------------------------------------------------------
local files = {}
function getFileWriter(path) local buf = {} return { write = function(_, s) buf[#buf + 1] = s end, close = function() files[path] = table.concat(buf) end } end
function getFileReader(path)
    local text = files[path]
    if not text then return nil end
    local lines, i = {}, 0
    for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    return { readLine = function() i = i + 1 return lines[i] end, close = function() end }
end
function isClient() return false end
local worldName = "Test"
modData = {}
ModData = { getOrCreate = function(tag) modData[tag] = modData[tag] or {} return modData[tag] end }
function getTimestamp() return 1700000000 + math.random(1e6) end
function ZombRand(n) return math.random(n) - 1 end
function getWorld() return { getGameMode = function() return "Sandbox" end, getWorld = function() return worldName end } end

test("a save cut short falls back to the other copy", function()
    files = {} Store.open(10)
    Store.save("places", { { name = "one" }, { name = "two" } })
    local path = "KnoxAtlas/" .. Store.world .. "/places.txt"
    files[path] = files[path]:sub(1, 20)
    local rows = Store.load("places")
    eq(#rows, 2) eq(rows[2].name, "two")
end)
test("a save that cannot be written stays pending and keeps the old copy", function()
    files = {} Store.open(1) Memory.reset()
    Memory.observe({ key = "k", x = 1, y = 1, z = 0, type = "crate", items = { Axe = 1 }, count = 1, at = 1 }, true) Memory.save()
    Memory.observe({ key = "k", x = 1, y = 1, z = 0, type = "crate", items = { Axe = 2 }, count = 2, at = 2 }, true)
    local realWriter, realPrint = getFileWriter, print
    print = function() end
    getFileWriter = function() return { write = function() end, close = function() end } end
    Memory.save()
    getFileWriter = function() return nil end
    Memory.save()
    getFileWriter, print = realWriter, realPrint
    local rows = Store.load("seen-0_0") eq(rows[1].count, 1, "old copy intact")
    Memory.save() eq(Store.load("seen-0_0")[1].count, 2, "written once possible")
end)
test("a wiped server starts a separate history; a restored backup does not", function()
    isClient = function() return true end
    files = {} Store.open(500) Store.save("places", { { name = "old", x = 1, y = 1 } })
    Store.open(300) eq(Store.load("places")[1].name, "old", "older backup")
    Store.open(90)
    eq(Store.load("places"), nil)
    Store.save("places", { { name = "new" } })
    Store.open(91)
    eq(Store.load("places")[1].name, "new")
    isClient = function() return false end
end)
test("in singleplayer the id kept in the save decides, not its name or clock", function()
    files = {} modData = {} Store.open(500) Store.save("places", { { name = "mine" } })
    Store.open(1) eq(Store.load("places")[1].name, "mine", "backup")
    modData = {} Store.newGame = true Store.open(400) eq(Store.load("places"), nil, "new world, same name")
    Store.newGame = nil
end)
test("a crash before the first full save keeps the history", function()
    files = {} modData = {} Store.newGame = true Store.open(2) Store.save("places", { { name = "mine" } })
    modData = {} Store.newGame = nil Store.open(2) eq(Store.load("places")[1].name, "mine")
end)

-- Restock: zombie.LootRespawn.checkChunk / respawnInChunk / respawnInContainer -----
local rules = { interval = 168, maxItems = 5, seenHours = 0, construction = true }
local town = { zone = "TownZone", seenHours = 999, built = false }
local function status(c, place, now, r) return Restock.status(r or rules, c, place or town, now) end
test("restock is off when the sandbox interval is 0", function() eq(status({ at = 0, items = 0 }, nil, 999, { interval = 0, maxItems = 5, seenHours = 0 }).state, "off") end)
test("restock check passes at each multiple of the interval", function()
    eq(status({ at = 100, items = 2, looted = true }, nil, 167.9).state, "waiting")
    near(status({ at = 100, items = 2, looted = true }, nil, 150).hours, 18)
    eq(status({ at = 100, items = 2, looted = true }, nil, 168).state, "possible")
    eq(status({ at = 170, items = 2, looted = true }, nil, 300).state, "waiting", "seen after the last check")
end)
test("a container holding the limit does not restock, one fewer does", function()
    eq(status({ at = 0, items = 5, looted = true }, nil, 200).state, "blocked")
    eq(status({ at = 0, items = 4, looted = true }, nil, 200).state, "possible")
end)
test("only town zones and trailer parks restock", function()
    for _, zone in ipairs({ "TownZone", "TownZones", "TrailerPark" }) do eq(status({ at = 0, items = 0, looted = true }, { zone = zone }, 200).state, "possible", zone) end
    for _, zone in ipairs({ "Forest", "Nav", "Vegitation" }) do eq(status({ at = 0, items = 0, looted = true }, { zone = zone }, 200).state, "never", zone) end
    eq(Restock.status(rules, { at = 0, items = 0 }, nil, 200).state, "never")
end)
test("a claimed safehouse does not restock when the server says so", function()
    local r = { interval = 168, maxItems = 5, seenHours = 0, safehouse = true }
    eq(status({ at = 0, items = 0, looted = true }, { zone = "TownZone", safehouse = true }, 200, r).why, "safehouse")
    r.safehouse = false
    eq(status({ at = 0, items = 0, looted = true }, { zone = "TownZone", safehouse = true }, 200, r).state, "possible")
end)
test("untouched, player-built and construction containers are excluded", function()
    eq(status({ at = 0, items = 0, looted = false }, nil, 200).why, "untouched")
    eq(status({ at = 0, items = 0, looted = true, playerMade = true }, nil, 200).why, "playerMade")
    eq(status({ at = 0, items = 0, looted = true }, { zone = "TownZone", built = true }, 200).why, "construction")
end)
test("with a seen-hours rule a passed check is only ever a maybe", function()
    local r = { interval = 168, maxItems = 5, seenHours = 24, construction = false }
    eq(status({ at = 100, items = 0, looted = true }, nil, 150, r).state, "waiting")
    local s = status({ at = 100, items = 0, looted = true }, nil, 200, r)
    eq(s.state, "possible") eq(s.unsure, true)
    eq(status({ at = 100, items = 0, looted = true }, nil, 200).unsure, nil)
end)
test("a client that cannot know about looting does not call it untouched", function()
    eq(status({ at = 0, items = 0 }, nil, 200).state, "possible")
end)

-- Loot: zombie.inventory.ItemPickerJava.doRollItemInternal -------------------------
local function build(env)
    env.modifier = env.modifier or function() return 1 end
    local step = Loot.builder(env)
    while not step() do end
end
test("a roll succeeds weight in 100, each roll independently", function()
    build({ suburbs = { kitchen = { counter = { rolls = 2, items = { "Pan", 10 } } } } })
    near(Loot.sources({ "Base.Pan" }).rooms.kitchen.containers.counter, 1 - 0.9 * 0.9)
end)
test("sandbox loot modifier scales items and 0 removes them", function()
    build({ suburbs = { kitchen = { counter = { rolls = 1, items = { "Pan", 10, "Knife", 10 } } } }, modifier = function(i) return i == "Base.Pan" and 0.5 or 0 end })
    near(Loot.sources({ "Base.Pan" }).rooms.kitchen.chance, 0.05)
    eq(Loot.byItem["Base.Knife"], nil)
end)
test("junk ignores the modifier and uses 1.4 times the weight", function()
    build({ suburbs = { kitchen = { counter = { rolls = 1, items = {}, junk = { rolls = 1, items = { "Cork", 10 } } } } }, modifier = function() return 0.2 end })
    near(Loot.sources({ "Base.Cork" }).rooms.kitchen.chance, 0.14)
end)
test("procedural lists share a container by weight; forced ones stand alone", function()
    build({ procedural = { A = { rolls = 1, items = { "Axe", 50 } }, B = { rolls = 1, items = { "Saw", 50 } }, C = { rolls = 1, items = { "Gun", 50 } } },
        suburbs = { garage = { crate = { procedural = true, procList = { { name = "A", min = 0, max = 99, weightChance = 30 }, { name = "B", min = 0, max = 99, weightChance = 10 }, { name = "C", min = 0, max = 99, forceForRooms = "armory" } } } } } })
    near(Loot.sources({ "Base.Axe" }).rooms.garage.chance, 0.5 * 0.75)
    near(Loot.sources({ "Base.Saw" }).rooms.garage.chance, 0.5 * 0.25)
    local gun = Loot.sources({ "Base.Gun" }).rooms.garage
    eq(gun.chance, 0, "not in an ordinary garage") near(gun.needs[1].chance, 0.5) eq(gun.needs[1].rooms[1], "armory")
end)
test("loot forced by another room is only offered where that room exists", function()
    local step = World.builder((function(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end)({
        (function() local rooms = { "garage" } return { getRooms = function() return { size = function() return 1 end, get = function() return { getName = function() return rooms[1] end, getZ = function() return 0 end } end } end, getX = function() return 0 end, getY = function() return 0 end, getX2 = function() return 9 end, getY2 = function() return 9 end } end)(),
        (function() local rooms = { "garage", "armory" } return { getRooms = function() return { size = function() return 2 end, get = function(_, i) return { getName = function() return rooms[i + 1] end, getZ = function() return 0 end } end } end, getX = function() return 50 end, getY = function() return 0 end, getX2 = function() return 59 end, getY2 = function() return 9 end } end)() }))
    while not step() do end
    Memory.reset()
    local w = Search.where({ name = "Gun", types = { "Base.Gun" } }, 0, 0, nil, 5)
    eq(w.total, 1) eq(w.likely[1].building.x, 50)
    -- There it replaces the ordinary draw, so ordinary loot is only in the other one.
    w = Search.where({ name = "Axe", types = { "Base.Axe" } }, 0, 0, nil, 5)
    eq(w.total, 1) eq(w.likely[1].building.x, 0)
end)
test("loot tied to a particular fixture is offered as such", function()
    build({ procedural = { S = { rolls = 1, items = { "Mag", 80 } }, P = { rolls = 1, items = { "Comb", 80 } } },
        suburbs = { garage = { shelf = { procedural = true, procList = { { name = "S", forceForTiles = "salon_1;salon_2" }, { name = "P", weightChance = 10 } } } } } })
    local w = Search.where({ name = "Mag", types = { "Base.Mag" } }, 0, 0, nil, 5)
    eq(w.likely[1].special, true) near(w.likely[1].top, 0.8 * 0.25)
    eq(Search.where({ name = "Comb", types = { "Base.Comb" } }, 0, 0, nil, 5).likely[1].special, false)
end)
test("zombies, bags, vehicles and any-room containers are told apart", function()
    build({ suburbs = { all = { crate = { rolls = 1, items = { "Nail", 20 } }, inventorymale = { rolls = 1, items = { "Nail", 20 } }, Outfit_Police = { rolls = 1, items = { "Nail", 20 } } }, Bag_School = { rolls = 1, items = { "Nail", 20 } } },
        vehicles = { { Van = { Normal = { TruckBed = { rolls = 1, items = { "Nail", 20 } } } } } } })
    local s = Loot.sources({ "Base.Nail" })
    near(s.anywhere.crate, 0.2) near(s.zombies.any, 0.2) near(s.zombies.Police, 0.2) near(s.bags.Bag_School, 0.2) near(s.vehicles.Van, 0.2)
    eq(Util.isEmpty(s.rooms), true)
end)

-- Roads ------------------------------------------------------------------------------
local function street(name, width, ...) return { name = name, width = width, pts = { ... } } end
-- Main St runs west-east; A and B join it from the north ending at its edge (y=96,
-- half of width 8 short of y=100); Back St joins A and B in the north.
local function town2()
    Roads.build({ street("Main St", 8, 0, 100, 400, 100), street("A St", 6, 100, 0, 100, 96), street("B St", 6, 300, 0, 300, 96), street("Back St", 6, 97, 0, 303, 0),
        street("Old Railroad", 4, 0, 50, 400, 50), street("Island Rd", 4, 900, 900, 1000, 900) })
end
test("street ends join the street whose edge they touch", function()
    town2()
    local r = Roads.route(100, 10, 300, 10, { objective = "short" })
    near(r.length, 10 + 200 + 10, 0.5) eq(r.roads[2].street.name, "Back St")
end)
test("avoiding a stretch takes the other way round", function()
    town2()
    local avoid = {}
    for _, e in ipairs(Roads.edges) do if e.street.name == "Back St" then avoid[e.id] = true end end
    local r = Roads.route(100, 10, 300, 10, { objective = "short", avoid = avoid })
    near(r.length, 90 + 200 + 90, 0.5) eq(r.roads[2].street.name, "Main St")
end)
test("a chosen road is driven end to end, in the cheaper direction", function()
    town2()
    local main
    for _, e in ipairs(Roads.edges) do if e.street.name == "Main St" and e.a.x >= 99 and e.b.x <= 301 then main = e end end
    local r = Roads.route(100, 10, 300, 10, { objective = "short" }, { main })
    near(r.length, 90 + 200 + 90, 0.5) eq(r.edges[main.id], true)
end)
test("railways are not roads and islands are not shortcuts", function()
    town2()
    for _, s in ipairs(Roads.streets) do assert(s.name ~= "Old Railroad") end
    local r = Roads.route(100, 10, 950, 880, { objective = "short" })
    assert(r, "should still end on the main network") assert(r.endGap > 400)
end)
test("both ends on one stretch of road go straight along it", function()
    town2()
    local r = Roads.route(120, 102, 180, 98, { objective = "short" })
    near(r.length, 60, 0.5) near(r.startGap, 2, 0.1)
end)
test("avoiding highways accepts a detour, but not any detour", function()
    Roads.build({ street("KY-60", 16, 0, 0, 1000, 0), street("Side Rd", 6, 0, 200, 1000, 200), street("W", 6, 0, 8, 0, 197), street("E", 6, 1000, 8, 1000, 197) })
    eq(Roads.route(2, 0, 998, 0, { objective = "short" }).roads[1].street.name, "KY-60")
    local used = {}
    for _, road in ipairs(Roads.route(2, 0, 998, 0, { objective = "short", avoidHighways = true }).roads) do used[road.street.name] = true end
    eq(used["Side Rd"], true)
end)
test("fewest zombies goes round a dangerous street", function()
    town2()
    local r = Roads.route(100, 60, 300, 60, { objective = "quiet", risk = function(x, y) return y > 90 and 1 or 0 end })
    local names = {}
    for _, road in ipairs(r.roads) do names[road.street.name] = true end
    eq(names["Back St"], true) eq(names["Main St"], nil)
end)
test("a stretch of road is found again after a restart", function()
    town2()
    for _, e in ipairs(Roads.edges) do
        if e.street.name ~= "Island Rd" then
            local key = Json.decode(Json.encode(Roads.keyOf(e)))
            eq(Roads.fromKey(key), e)
        end
    end
end)
test("the shortest route matches an exhaustive search on random towns", function()
    math.randomseed(7)
    for _ = 1, 25 do
        local raw = {}
        for i = 0, 4 do
            raw[#raw + 1] = street("H" .. i, 6, 0, i * 100 + math.random(0, 30), 400, i * 100 + math.random(0, 30))
            raw[#raw + 1] = street("V" .. i, 6, i * 100 + math.random(0, 30), 0, i * 100 + math.random(0, 30), 430)
        end
        Roads.build(raw)
        -- Floyd-Warshall over junctions as the independent answer.
        local n, d = #Roads.nodes, {}
        for i = 1, n do d[i] = {} for j = 1, n do d[i][j] = i == j and 0 or math.huge end end
        for _, e in ipairs(Roads.edges) do d[e.a.id][e.b.id] = math.min(d[e.a.id][e.b.id], e.length) d[e.b.id][e.a.id] = d[e.a.id][e.b.id] end
        for k = 1, n do for i = 1, n do for j = 1, n do if d[i][k] + d[k][j] < d[i][j] then d[i][j] = d[i][k] + d[k][j] end end end end
        for _ = 1, 6 do
            local a, b = Roads.nodes[math.random(n)], Roads.nodes[math.random(n)]
            if a ~= b and d[a.id][b.id] < math.huge then near(Roads.route(a.x, a.y, b.x, b.y, { objective = "short" }).length, d[a.id][b.id], 0.01) end
        end
    end
end)

-- Guidance ---------------------------------------------------------------------------
local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
test("turns are named from the driver's point of view", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 40 })
    local turns = Trip.maneuvers(Route.legs[1])
    -- North on A St, then east: a right turn. East then south: another right.
    eq(turns[1].kind, "right") eq(turns[1].street, "Back St") eq(turns[2].kind, "right") eq(turns[2].street, "B St")
    px, py = 300, 10
    Route.goTo({ name = "Goal", x = 100, y = 40 })
    turns = Trip.maneuvers(Route.legs[1])
    eq(turns[1].kind, "left") eq(turns[2].kind, "left")
end)
test("a chosen road counts once: recalculating after driving it goes on, not back", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local edge = Roads.at(200, 100, 10) Route.chooseRoad(edge, "use")
    for _, p in ipairs({ { 100, 60 }, { 100, 99 }, { 200, 100 }, { 298, 100 }, { 300, 90 } }) do now = now + 1000 px, py = p[1], p[2] Trip.update(px, py) end
    Route.calculate("test") near(Route.legs[1].length, 80, 1)
    Route.plan.stops[1].done = true Route.start() eq(Route.plan.vias[1].passed, nil, "a new trip uses it again")
end)
test("a chosen road that was skipped is not counted as driven", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Trip.update(px, py) px, py = 300, 80 now = 1000 Trip.update(px, py)
    eq(Route.plan.vias[1].passed, nil)
end)
test("following a route counts down, arrives and moves to the next stop", function()
    town2() px, py = 100, 60 now = 0
    Route.goTo({ name = "One", x = 300, y = 60 }) Route.addStop({ name = "Two", x = 10, y = 100 }, "last")
    local seen, last = {}, 1e9
    for _, p in ipairs({ { 100, 80 }, { 100, 98 }, { 200, 100 }, { 299, 100 }, { 300, 80 } }) do
        now = now + 1000 px, py = p[1], p[2]
        local v = Trip.update(px, py)
        assert(v.remaining < last, "remaining must fall") last = v.remaining
        eq(v.off, false) seen[#seen + 1] = v.turn and v.turn.street or "-"
    end
    eq(seen[1], "Main St") eq(seen[3], "B St") eq(seen[5], "-")
    local reached
    Trip.onArrive = function(stop, following) reached = stop.name .. ">" .. (following and following.name or "end") end
    px, py = 300, 64 now = now + 1000
    eq(Trip.update(px, py).stop.name, "Two") eq(reached, "One>Two")
    px, py = 12, 100
    eq(Trip.update(px, py), nil) eq(reached, "Two>end") eq(Route.plan.active, false)
end)
test("leaving the road reroutes after a moment, not at once", function()
    town2() px, py = 100, 20 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 60 })
    Trip.update(px, py)
    px, py = 180, 50 now = 100 Trip.update(px, py)
    local version = Route.version
    now = 1500 Trip.update(px, py) eq(Route.version, version, "too soon")
    now = 9000 Trip.update(px, py) eq(Route.version, version + 1, "rerouted")
end)
test("inside the destination building counts as arriving", function()
    town2() px, py = 100, 20
    Route.goTo({ name = "Mall", x = 300, y = 300, box = { 240, 120, 360, 480 } })
    px, py = 250, 130
    eq(Trip.update(px, py), nil)
end)

-- Planning ---------------------------------------------------------------------------
local function names()
    local out = {}
    for _, s in ipairs(Route.plan and Route.plan.stops or {}) do out[#out + 1] = s.name end
    return table.concat(out, ",")
end
test("stops can be added next, last or where they fit", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "C", x = 300, y = 100 }, "last")
    Route.addStop({ name = "B", x = 200, y = 100 }, "best") eq(names(), "A,B,C")
    Route.addStop({ name = "Z", x = 350, y = 100 }, "next") eq(names(), "Z,A,B,C")
end)
test("best order untangles a crossed list and undo restores it", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "D", x = 400, y = 100 })
    for _, s in ipairs({ { "B", 200 }, { "C", 300 }, { "A", 100 } }) do Route.addStop({ name = s[1], x = s[2], y = 100 }, "last") end
    eq(Route.optimise(), true) eq(names(), "A,B,C,D")
    Route.undoLast() eq(names(), "D,B,C,A")
end)
test("reached stops keep their place when the rest is reversed", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last") Route.addStop({ name = "C", x = 300, y = 100 }, "last")
    Route.setDone(Route.plan.stops[1], true) Route.reverse() eq(names(), "A,C,B")
end)
test("a road choice changes the route, belongs to its stop and goes with it", function()
    town2() px, py = 100, 10
    local stop = Route.goTo({ name = "Goal", x = 300, y = 10 })
    local edge = Roads.at(200, 100, 10)
    Route.chooseRoad(edge, "use") eq(Route.roadChoice(edge), "use") eq(Route.legs[1].edges[edge.id], true)
    Route.chooseRoad(edge, "avoid") eq(Route.roadChoice(edge), "avoid") eq(Route.legs[1].edges[edge.id], nil)
    Route.chooseRoad(edge, "use") Route.addStop({ name = "End", x = 10, y = 100 }, "last") Route.removeStop(stop)
    eq(#Route.plan.vias, 0)
end)
test("a destination straight across from the car has no road to follow", function()
    town2() driving = true px, py = 200, 100
    Route.goTo({ name = "Field", x = 200, y = 160 }) eq(Route.legs[1].direct, true)
    local v = Trip.update(px, py) near(v.remaining, 60, 0.1)
end)
test("on foot, choosing a road beats the straight line", function()
    town2() driving = false px, py = 150, 60
    Route.goTo({ name = "Near", x = 250, y = 60 }) eq(Route.legs[1].direct, true)
    local edge = Roads.at(200, 100, 10) Route.chooseRoad(edge, "use")
    eq(Route.legs[1].direct, nil) eq(Route.legs[1].edges[edge.id], true)
    driving = true
end)
test("on foot a close stop is a straight line", function()
    town2() driving = false px, py = 150, 50
    Route.goTo({ name = "Near", x = 200, y = 60 }) eq(Route.legs[1].direct, true)
    driving = true
end)
test("a saved route is a copy and reloads unstarted", function()
    town2() px, py = 0, 100 files = {} Store.open(1) Places.load()
    Route.goTo({ name = "A", x = 100, y = 100 }) Places.saveRoute("Run", Route.export())
    Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Places.load() Route.load(Places.routes[1]) eq(names(), "A") eq(Route.plan.active, false)
end)

-- Memory -----------------------------------------------------------------------------
local function seen(items, at, extra)
    local n = 0
    for _, v in pairs(items) do n = n + v end
    local r = { key = "10,10,0:crate:0", x = 10, y = 10, z = 0, type = "crate", building = "b1", items = items, count = n, at = at }
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
end
test("a difference on a new visit is a change; during a visit it is the player", function()
    Memory.reset() Memory.observe(seen({ Axe = 1 }, 1), true)
    local r, change = Memory.observe(seen({ Axe = 2 }, 2), false) eq(change, nil)
    r, change = Memory.observe(seen({ Axe = 1, Nail = 5 }, 30), true)
    eq(change.added.Nail, 5) eq(change.removed.Axe, 1) eq(change.since, 2)
end)
test("remembered items are found, nearest first, and ignored ones are not", function()
    Memory.reset() Memory.observe(seen({ Axe = 1 }, 1), true) Memory.observe(seen({ Axe = 3 }, 1, { key = "k2", x = 900, y = 10 }), true)
    local rows = Memory.holding({ "Axe" }, 800, 10) eq(rows[1].count, 3) eq(#rows, 2)
    Memory.setFlag(rows[1].record, "ignored", true) eq(#Memory.holding({ "Axe" }, 800, 10), 1)
    Memory.observe(seen({ Axe = 3 }, 5, { key = "k2", x = 900, y = 10 }), true) eq(#Memory.holding({ "Axe" }, 800, 10), 1, "still ignored after another look")
end)
test("a building is done when every counted container was seen", function()
    Memory.reset() local b = { id = "b1", x = 0, y = 0, x2 = 20, y2 = 20 }
    eq(Memory.progress(b), nil) Memory.markBuilding("b1", "entered", 1) eq(Memory.progress(b), "entered")
    Memory.markBuilding("b1", "known", 2) Memory.observe(seen({}, 1), true) eq(Memory.progress(b), "partial")
    Memory.observe(seen({}, 1, { key = "k2" }), true) eq(Memory.progress(b), "done")
    Memory.forget(Memory.find("k2", 10, 10)) eq(Memory.progress(b), "partial")
    eq(#Memory.inBuilding(b), 1)
end)
test("memory is the same after saving and loading", function()
    files = {} Store.open(1) Memory.reset()
    Memory.observe(seen({ Axe = 2 }, 1), true) Memory.observe(seen({ Saw = 1 }, 2, { key = "far", x = 5000, y = 10 }), true)
    Memory.markBuilding("b1", "known", 1)
    local v = Memory.rememberVehicle({ key = "77", script = "Van", x = 5, y = 5, own = true })
    Memory.observeCargo(v, "TruckBed", { key = "v77:TruckBed", x = 5, y = 5, vehicle = "77", items = { Axe = 4 }, count = 4, at = 3 })
    Memory.save() Memory.load()
    eq(Memory.total, 2) eq(#Memory.holding({ "Saw" }, 0, 0), 1) eq(Memory.buildings.b1.seen, 2, "recounted")
    eq(Memory.holding({ "Axe" }, 0, 0)[1].count, 4, "trunk") 
    Memory.rememberVehicle({ key = "77", script = "Van", x = 800, y = 800 })
    eq(Memory.vehicles["77"].own, true) eq(Memory.holding({ "Axe" }, 800, 800)[1].record.x, 800, "cargo moved with the van")
    Memory.forgetVehicle("77") eq(#Memory.holding({ "Axe" }, 0, 0), 1)
end)

-- Search -----------------------------------------------------------------------------
local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end
local function item(name, full, category, obsolete)
    return { getDisplayName = function() return name end, getFullName = function() return full end, getDisplayCategory = function() return category end,
        getObsolete = function() return obsolete or false end, isHidden = function() return false end }
end
local function room(name) return { getName = function() return name end, getZ = function() return 0 end } end
local function building(x, y, ...)
    local rooms = {}
    for _, n in ipairs({ ... }) do rooms[#rooms + 1] = room(n) end
    return { getRooms = function() return list(rooms) end, getX = function() return x end, getY = function() return y end, getX2 = function() return x + 10 end, getY2 = function() return y + 10 end }
end
local function index()
    local step = Items.builder(list({ item("Claw Hammer", "Base.Hammer", "Tool"), item("Hammer", "Base.HammerX", "Tool"), item("Sledgehammer", "Base.Sledge", "Tool"), item("Nails", "Base.Nails", "Material"),
        item("Nails", "Base.NailsBox", "Material"), item("Old", "Base.Old", "Tool", true) }))
    while not step() do end
    step = World.builder(list({ building(0, 0, "bedroom", "kitchen"), building(1000, 0, "toolstore", "storage", "office"), building(100, 0, "grocerystorage", "grocery", "bathroom"), building(50, 0, "toolstore") }))
    while not step() do end
    build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40, "HammerX", 20 } } }, kitchen = { counter = { rolls = 1, items = { "Nails", 1 } } } } })
    town2() Memory.reset() Places.list, Places.routes = {}, {}
end
local function titles(text)
    local out = {}
    for _, r in ipairs((Search.run(text, 0, 0, 20))) do out[#out + 1] = r.title end
    return out
end
test("exact beats prefix beats inside a word", function()
    index()
    local r = titles("hammer")
    eq(r[1], "Hammer") eq(r[2], "Claw Hammer") eq(r[3], "Sledgehammer")
end)
test("words, exclusions, alternatives, categories and rooms narrow it down", function()
    index()
    eq(#titles("claw hammer"), 1) eq(titles("hammer -claw")[2], "Sledgehammer") eq(#titles("nails | sledge"), 2)
    eq(titles("cat:material")[1], "Nails") eq(#titles("cat:material"), 1)
    local r = titles("in:toolstore") eq(#r, 2)
    eq(#titles("hammer is:seen"), 0)
end)
test("a typo still finds it, but only when nothing else does", function()
    index()
    eq(titles("sledgehamer")[1], "Sledgehammer") eq(titles("nials")[1], "Nails")
    eq(#titles("qwertyuiop"), 0)
end)
test("places, streets and saved places are found too", function()
    index() Places.list = { { name = "Hammer stash", x = 5, y = 5 } }
    eq(titles("hammer st")[1], "Hammer stash") eq(titles("hammer")[1], "Hammer", "exact name first") eq(titles("hardware")[1], "Hardware store") eq(titles("main st")[1], "Main St")
end)
test("a broken pattern is reported, not run", function()
    index()
    local rows, problem = Search.run("/[/", 0, 0, 5)
    eq(#rows, 0) eq(problem, "pattern")
    eq(titles("/^nail/")[1], "Nails")
end)
test("where: likely buildings by chance and distance, seen ones first", function()
    index()
    Memory.observe({ key = "k", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.NailsBox"] = 2 }, count = 2, at = 1 }, true)
    local w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
    eq(w.seen[1].count, 2) eq(w.total, 3)
    eq(w.likely[1].building.x, 50, "near shop") eq(w.likely[2].building.x, 1000, "far shop at 40% beats a near kitchen at 1%")
    local hidden = Search.where(Items.byName["Nails"], 0, 0, function(b) return b.x == 0 end, 10)
    eq(#hidden.likely, 1) eq(hidden.hidden, 2)
end)
test("buildings are named for what they are", function()
    index()
    eq(World.title(World.buildings[1]), "House") eq(World.title(World.buildings[2]), "Hardware store") eq(World.title(World.buildings[3]), "Grocery store")
    eq(World.nearest({ "toolstore" }, 0, 0).x, 50)
    eq(Names.room("jewelrystorage"), "Jewelry storage") eq(Names.room("bedroom"), "Bedroom") eq(Names.room("guestbedroom"), "Guestbedroom") eq(Names.room("Some_mod_room"), "Some mod room")
end)

-- Log ----------------------------------------------------------------------------------
test("an interaction is logged from intent to outcome with one id", function()
    local lines = {}
    Log.sink = function(text) lines[#lines + 1] = Json.decode(text) end
    local trace = Log.begin("test.action", { ctx = 1 })
    Log.step("did something", { detail = 5 })
    trace:finish(true, "done")
    Log.sink = function() end
    eq(lines[1].ev, "intent") eq(lines[2].what, "did something") eq(lines[3].ev, "outcome") eq(lines[3].ok, true)
    eq(lines[1].tr, lines[2].tr) eq(lines[2].tr, lines[3].tr) eq(Log.current, nil)
end)
test("an interaction that ends after its parent does not revive it", function()
    local parent = Log.begin("menu") local child = Log.begin("map.open")
    Log.current = parent parent:finish(true, "done") eq(Log.current, nil)
    Log.current = child child:finish(true, "open") eq(Log.current, nil)
end)
test("a failing hook is reported with state, closes its interaction and is switched off", function()
    local lines = {}
    Log.sink = function(text) lines[#lines + 1] = Json.decode(text) end
    local realPrint = print
    print = function() end
    local calls = 0
    for _ = 1, 20 do Log.guard("bad", function() calls = calls + 1 Log.begin("inner") error("boom") end) end
    print = realPrint
    Log.sink = function() end
    eq(calls, 8) eq(Log.current, nil)
    local fault
    for _, l in ipairs(lines) do if l.ev == "fault" then fault = l end end
    eq(fault.disabled, true) assert(fault.message:find("boom"))
end)

-- The real map, when the game is installed -----------------------------------------------
local media = arg and arg[1]
if media then
    test("the game's own streets form one network that reaches everywhere", function()
        local f = assert(io.open(media .. "/maps/Muldraugh, KY/streets.xml"))
        local text, raw = f:read("*a"), {}
        f:close()
        for name, w, body in text:gmatch('<street name="(.-)" width="(%d+)">(.-)</street>') do
            local p = {}
            for x, y in body:gmatch('x="([%d%.]+)" y="([%d%.]+)"') do p[#p + 1] = tonumber(x) p[#p + 1] = tonumber(y) end
            raw[#raw + 1] = { name = name, width = tonumber(w), pts = p }
        end
        Roads.build(raw)
        local all, main = 0, 0
        for _, e in ipairs(Roads.edges) do
            all = all + e.length
            if e.a.part == Roads.main then main = main + e.length end
        end
        assert(main / all > 0.99, "connected share " .. main / all)
        math.randomseed(3)
        for _ = 1, 60 do
            local a, b = Roads.edges[math.random(#Roads.edges)], Roads.edges[math.random(#Roads.edges)]
            if a.a.part == Roads.main and b.a.part == Roads.main then
                local r = assert(Roads.route(a.a.x, a.a.y, b.a.x, b.a.y, { objective = "fast" }))
                assert(r.length >= Util.dist(a.a.x, a.a.y, b.a.x, b.a.y) - 1, "shorter than a straight line")
                for i = 2, #r.pts / 2 do
                    local d = Roads.near(r.pts[i * 2 - 1], r.pts[i * 2], 1)[1].d
                    assert(d < 0.5, "left the road by " .. d)
                end
            end
        end
    end)
end

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
