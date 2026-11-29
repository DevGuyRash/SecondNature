-- Behaviour of the pure modules. Expected values are worked out by hand from the
-- request or from the game's own rules, never from the code under test.
--   lua5.1 tests/run.lua (this file is one of tests/spec) [path to the game's media folder]
package.path = "Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
local failed, passed, current = 0, 0, ""
local function test(name, fn)
    current = name
    local ok, why = xpcall(fn, debug.traceback)
    if ok then passed = passed + 1 else failed = failed + 1 io.write("FAIL " .. name .. "\n     " .. tostring(why) .. "\n") end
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
local resetId = "7"
function getServerOptions() return { getOptionByName = function(_, name) return name == "ResetID" and { getValue = function() return resetId end } or nil end } end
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
test("saving again after a cut-off save never risks the only good copy", function()
    local realWriter = getFileWriter
    local cut = nil -- characters that still reach the disk
    getFileWriter = function(path)
        files[path] = ""
        return { write = function(_, s)
            if cut then s = s:sub(1, cut) cut = cut - #s end
            files[path] = files[path] .. s
        end, close = function() end }
    end
    local realPrint = print print = function() end
    for first = 0, 60, 3 do
        for second = 0, 60, 3 do
            files = {} cut = nil Store.open(1)
            Store.save("places", { { name = "kept" } })
            cut = first Store.save("places", { { name = "kept" }, { name = "b" } })
            -- The game is restarted, and the next save is cut off as well.
            cut = nil Store.open(1) Store.load("places")
            cut = second Store.save("places", { { name = "kept" }, { name = "c" } })
            cut = nil Store.open(1)
            local rows = Store.load("places")
            eq(rows and rows[1] and rows[1].name, "kept", "cut at " .. first .. " then " .. second)
        end
    end
    getFileWriter, print = realWriter, realPrint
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
test("a server's reset number tells worlds apart whatever the clock says", function()
    isClient = function() return true end
    local realPrint = print print = function() end
    files = {} resetId = "7" Store.open(500) Store.save("places", { { name = "old" } })
    Store.open(501) eq(Store.load("places")[1].name, "old")
    resetId = "8" Store.open(502) eq(Store.load("places"), nil, "reset, with a clock that looks fine")
    Store.open(503) eq(Store.load("places"), nil, "and only once")
    Store.save("places", { { name = "new" } }) Store.startOver(504) eq(Store.load("places"), nil) Store.open(505) eq(Store.load("places"), nil)
    print = realPrint resetId = "7" isClient = function() return false end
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
    -- The game skips a square with no zone (LootRespawn: getZone() null jumps past the respawn).
    eq(Restock.status(rules, { at = 0, items = 0 }, { zone = nil }, 200).state, "never", "no zone at the square")
    -- Where it is could not be asked at all: not known, not "never".
    eq(Restock.status(rules, { at = 0, items = 0 }, nil, 200).state, "unknown", "the lookup did not happen")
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
test("a rule the game does not have is unknown, not off", function()
    eq(status({ at = 0, items = 0 }, nil, 999, { maxItems = 5, seenHours = 0 }).state, "unknown")
    eq(status({ at = 0, items = 0 }, nil, 999, { interval = 168, seenHours = 0 }).state, "unknown")
end)
test("a client that cannot know about looting does not call it untouched", function()
    eq(status({ at = 0, items = 0 }, nil, 200).state, "possible")
end)

-- Versioned restock mechanics (RSP-02): the table of what 42.22.2's zombie.LootRespawn does, checked against the build --
test("the restock rules are verified on the build they were read from, and unverified on any other", function()
    local options = { HoursForLootRespawn = 168, MaxItemsForLootRespawn = 5, SeenHoursPreventLootRespawn = 0, ConstructionPreventsLootRespawn = true }
    local function check(build, client, drop)
        return Restock.verify({ build = build, client = client, option = function(name) if name == drop then return nil end return options[name] end,
            serverOption = function(name) return name == "SafehousePreventsLootRespawn" and true or nil end })
    end
    -- "42.22.2 3d39148846" is what the game gave in this build (docs/capabilities.json); anything may follow it.
    eq(check("42.22.2 3d39148846", false).state, "verified")
    eq(check("42.22.2 3d39148846 something else", true).state, "verified")
    local other = check("42.23.0 3d39148846", false)
    eq(other.state, "unverified") eq(other.why[1], "build 42.23.0 3d39148846")
    eq(check("42.22.21 3d39148846", false).state, "unverified", "a longer number that starts with the same digits is another build")
    eq(check("42.22.2 ffffffffff", false).why[1], "revision of 42.22.2", "the same number from another revision")
    eq(check("42.22", false).state, "unverified")
    local lacking = check("42.22.2 3d39148846", false, "MaxItemsForLootRespawn")
    eq(lacking.state, "unverified") eq(lacking.why[1], "option MaxItemsForLootRespawn", "a build without an option it reads is not this build")
    local noServer = Restock.verify({ build = "42.22.2 3d39148846", client = true, option = function(name) return options[name] end, serverOption = function() return nil end })
    eq(noServer.why[1], "server option SafehousePreventsLootRespawn", "a multiplayer client reads the server's safehouse rule")
    eq(Restock.verify({ build = "42.22.2 3d39148846", client = false, option = function(name) return options[name] end, serverOption = function() error("single player has no server options") end }).state, "verified")
end)
test("on an unverified build nothing is claimed about restocking, not even that it is off", function()
    local r = { interval = 168, maxItems = 5, seenHours = 0, construction = true, unverified = true }
    eq(status({ at = 0, items = 0, looted = true }, nil, 999, r).state, "unverified")
    r.interval = 0
    eq(status({ at = 0, items = 0, looted = true }, nil, 999, r).state, "unverified", "an interval of 0 is only 'off' where the table says so")
    r.unverified = nil
    eq(status({ at = 0, items = 0, looted = true }, nil, 999, r).state, "off")
end)
test("the table names exactly the options the code reads, and every fact says where it was read from", function()
    local asked = {}
    local realOptions = getSandboxOptions
    getSandboxOptions = function() return { getOptionByName = function(_, name) asked[#asked + 1] = name return { getValue = function() return 1 end } end } end
    local realClient = isClient
    isClient = function() return false end
    Restock.verdict = nil
    Restock.rules()
    getSandboxOptions, isClient = realOptions, realClient
    table.sort(asked)
    local declared = {}
    for _, o in ipairs(Restock.MECHANICS.options) do declared[#declared + 1] = o.name end
    table.sort(declared)
    eq(table.concat(asked, ","), table.concat(declared, ","), "what Restock.rules reads against what the table declares")
    local ids = {}
    for _, f in ipairs(Restock.MECHANICS.facts) do
        assert(f.id and #f.rule > 20 and #f.where > 10, "a fact without its rule or its source: " .. tostring(f.id))
        ids[#ids + 1] = f.id
    end
    -- The facts read from the class (javap -c zombie.LootRespawn, 42.22.2), in the order of the code.
    eq(table.concat(ids, ","), "side,off,schedule,zone,construction,seen,safehouse,container,comparator,yield")
    eq(Restock.MECHANICS.build, "42.22.2")
end)
test("the comparator in the table is the one the code applies: fewer than the limit, not at most", function()
    -- respawnInContainer: `if (size >= max) return;`, so 4 of 5 may refill and 5 of 5 may not.
    eq(Restock.MECHANICS.facts[9].id, "comparator")
    eq(status({ at = 0, items = 4, looted = true }, nil, 200).state, "possible")
    eq(status({ at = 0, items = 5, looted = true }, nil, 200).state, "blocked")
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
test("what could be here says when only some fixtures hold it", function()
    build({ procedural = { S = { rolls = 1, items = { "Mag", 80 } }, P = { rolls = 1, items = { "Comb", 60 } } },
        suburbs = { garage = { shelf = { procedural = true, procList = { { name = "S", forceForTiles = "salon_1" }, { name = "P", weightChance = 10 } } } } } })
    local by = {}
    for _, row in ipairs(Loot.inRoom("garage", 10)) do by[row.item] = row end
    eq(by["Base.Mag"].special, true) eq(by["Base.Comb"].special, nil) near(by["Base.Comb"].chance, 0.6)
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
test("a place whose danger cannot be read is not preferred as safe", function()
    town2()
    local r = Roads.route(100, 60, 300, 60, { objective = "quiet", risk = function(x, y) if y > 90 then return nil end return 0.1 end })
    local used = {}
    for _, road in ipairs(r.roads) do used[road.street.name] = true end
    eq(used["Main St"], nil) eq(used["Back St"], true)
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

-- A chosen part of a stretch (PRD 8, NAV-16): checked against Bellman-Ford over (junction,
-- part driven yet), a different algorithm with the rule written out: the part counts when
-- some traversal of the stretch, whole or begun or ended on it, covers it in an allowed way.
test("a chosen part of a stretch is driven in the chosen way and the cost matches an exhaustive oracle", function()
    math.randomseed(11)
    local checked, mid, unreachable = 0, 0, 0
    for _ = 1, 12 do
        local raw = {}
        for i = 0, 4 do
            raw[#raw + 1] = street("H" .. i, 6, 0, i * 100 + math.random(0, 30), 400, i * 100 + math.random(0, 30))
            raw[#raw + 1] = street("V" .. i, 6, i * 100 + math.random(0, 30), 0, i * 100 + math.random(0, 30), 430)
        end
        Roads.build(raw)
        local long = {}
        for _, e in ipairs(Roads.edges) do if e.length >= 80 and e.a ~= e.b then long[#long + 1] = e end end
        local function at(e) return e.length * (0.25 + 0.5 * math.random()) end
        for _ = 1, 10 do
            local E = long[math.random(#long)]
            local lo = E.length * (0.2 + 0.25 * math.random())
            local hi = math.min(lo + 8 + E.length * 0.4 * math.random(), E.length * 0.85)
            local Es, Et = long[math.random(#long)], long[math.random(#long)]
            if math.random() < 0.3 then Es = E end
            if math.random() < 0.3 then Et = E end
            local ps, pt = at(Es), at(Et)
            local choice = math.random(3) -- 1: from a to b, 2: from b to a, 3: either
            local function ok(way) return choice == 3 or choice == way end
            local sx, sy = Roads.pointAlong(Es.pts, Es.cum, ps)
            local tx, ty = Roads.pointAlong(Et.pts, Et.cum, pt)
            -- The oracle.
            local inf, dist = math.huge, {}
            for _, n in ipairs(Roads.nodes) do dist[n.id] = { [false] = inf, [true] = inf } end
            local function relax(n, covered, cost) if cost < dist[n.id][covered] then dist[n.id][covered] = cost return true end return false end
            local best = inf
            local function covers(e, from, to) -- driven from position `from` to `to` along e
                if e ~= E then return false end
                if to >= from then return ok(1) and from <= lo and to >= hi end
                return ok(2) and from >= hi and to <= lo
            end
            if Es == Et then
                if covers(Es, ps, pt) then best = math.abs(pt - ps) end
            end
            relax(Es.a, covers(Es, ps, 0), ps) relax(Es.b, covers(Es, ps, Es.length), Es.length - ps)
            local changed = true
            while changed do
                changed = false
                for _, e in ipairs(Roads.edges) do
                    if e.a ~= e.b then
                        for _, c in ipairs({ false, true }) do
                            if dist[e.a.id][c] < inf and relax(e.b, c or covers(e, 0, e.length), dist[e.a.id][c] + e.length) then changed = true end
                            if dist[e.b.id][c] < inf and relax(e.a, c or covers(e, e.length, 0), dist[e.b.id][c] + e.length) then changed = true end
                        end
                    end
                end
            end
            for _, c in ipairs({ false, true }) do
                if dist[Et.a.id][c] < inf and (c or covers(Et, 0, pt)) then best = math.min(best, dist[Et.a.id][c] + pt) end
                if dist[Et.b.id][c] < inf and (c or covers(Et, Et.length, pt)) then best = math.min(best, dist[Et.b.id][c] + Et.length - pt) end
            end
            -- The search.
            local step, out = Roads.routeJob(sx, sy, tx, ty, { objective = "short" }, { E }, { choice < 3 and choice or nil }, { { lo, hi } })
            while not step() do end
            if best == inf then
                -- A stretch on its own (no street crosses it): the search may leave the road for
                -- the main network, which the oracle does not model; not compared.
                unreachable = unreachable + 1
            else
                assert(out.route, "a route: " .. tostring(out.why))
                near(out.route.length, best, 0.05, "part " .. string.format("%.0f-%.0f", lo, hi) .. " of a " .. string.format("%.0f", E.length) .. " stretch, choice " .. choice)
                -- The span the route says it drove is the part.
                local span = out.route.viaSpans[1]
                assert(span, "the part is recorded")
                near(span[2] - span[1], hi - lo, 0.05, "driven span")
                if Es == E or Et == E then mid = mid + 1 end
            end
            checked = checked + 1
        end
    end
    eq(checked, 120) eq(mid > 20, true, "the stops on the stretch itself were covered: " .. mid) eq(unreachable < 60, true, "most cases had a way: " .. unreachable)
end)
test("a part is driven in the chosen way: the way in turns round at the junction, never in the middle of the stretch", function()
    -- Main St between the side streets (x=100 to x=300) is 200 long. Start on B St near
    -- Main St, east of the part; the part is the 100 tiles from x=150 to x=250 and is to be
    -- driven eastwards. Turning round in the middle of the stretch is not a thing roads
    -- offer here, so the way in goes west along Main St past the part to the junction at
    -- x=100 (10 down B St's end, then 200), turns round there and drives 50 east to the
    -- part's start, then the 100 of the part: 10 + 200 + 50 + 100.
    Roads.build({ street("Main St", 8, 0, 100, 400, 100), street("A St", 6, 100, 0, 100, 96), street("B St", 6, 300, 0, 300, 96), street("Back St", 6, 97, 0, 303, 0) })
    local main
    for _, e in ipairs(Roads.edges) do if e.street.name == "Main St" and e.a.x >= 99 and e.b.x <= 301 then main = e end end
    local eastwards = main.a.x < main.b.x and 1 or 2
    -- Positions along the stretch are measured from its end a: from x=100 when that is a, else from x=300.
    local lo, hi = 50, 150
    local r = Roads.route(300, 90, 250, 90, { objective = "short" }, { main }, { eastwards }, { { lo, hi } })
    assert(r)
    near(r.length, 10 + 200 + 50 + 100, 1)
    -- Westwards instead: 10 to Main St, 50 west to the part's east end (x=250), the 100 of
    -- the part to x=150, 50 more to the junction at x=100, round, and 150 east to x=250.
    local westwards = eastwards == 1 and 2 or 1
    r = Roads.route(300, 90, 250, 90, { objective = "short" }, { main }, { westwards }, { { lo, hi } })
    assert(r)
    near(r.length, 10 + 50 + 100 + 50 + 150, 1)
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
local function stopNamed(name) for _, s in ipairs(Route.plan.stops) do if s.name == name then return s end end end
test("a locked stop keeps its place through best order, reverse and moves", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "D", x = 400, y = 100 })
    for _, s in ipairs({ { "B", 200 }, { "C", 300 }, { "A", 100 } }) do Route.addStop({ name = s[1], x = s[2], y = 100 }, "last") end
    eq(Route.setRule(stopNamed("C"), "locked", true), true)
    -- C stays third; the rest are ordered around it: A, B before it, D after.
    eq(Route.optimise(), true) eq(names(), "A,B,C,D")
    Route.reverse() eq(names(), "D,B,C,A", "reverse turns the others round C")
    local ok, why = Route.moveStop(stopNamed("C"), 1) eq(ok, false) eq(why, "locked")
    ok, why = Route.moveStop(stopNamed("D"), 3) eq(ok, false, "nor can another take its place") eq(why, "locked")
end)
test("a stop that has to come after another is never put before it", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "Far", x = 400, y = 100 }) Route.addStop({ name = "Near", x = 100, y = 100 }, "last")
    Route.addStop({ name = "Mid", x = 200, y = 100 }, "last")
    eq(Route.setRule(stopNamed("Near"), "after", stopNamed("Far").id), true)
    -- Nearest first would be Near, Mid, Far; Near must wait for Far.
    Route.optimise()
    local at = {}
    for i, st in ipairs(Route.plan.stops) do at[st.name] = i end
    eq(at.Near > at.Far, true, "Near comes after Far")
    local ok, why = Route.moveStop(stopNamed("Near"), 1) eq(ok, false) eq(why, "after")
    ok, why = Route.setRule(stopNamed("Far"), "after", stopNamed("Near").id) eq(ok, false, "a rule the order breaks is refused") eq(why, "after")
end)
test("optional stops are skipped together; the way back stays last", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("B"), "optional", true)
    eq(Route.setReturn(true), true) eq(names(), "A,B,Back")
    Route.addStop({ name = "C", x = 300, y = 100 }, "last") eq(names(), "A,B,C,Back", "a stop added last goes before the way back")
    eq(Route.plan.stops[4].x, 0, "back where the trip was planned from")
    eq(Route.skipOptional(), 1) eq(stopNamed("B").skipped, true) eq(stopNamed("A").done, nil)
    eq(Route.setReturn(false), true) eq(names(), "A,B,C")
end)
test("a vehicle goes to where it is left for a stop; on foot the leg goes to the stop", function()
    town2() px, py = 100, 10
    driving = true
    local stop = Route.goTo({ name = "Goal", x = 300, y = 40 })
    Route.setRule(stop, "approach", { x = 300, y = 10 })
    local leg = Route.legs[1]
    eq(leg.pts[#leg.pts - 1], 300) eq(leg.pts[#leg.pts], 10, "the drive ends at the approach")
    driving = false
    Route.calculate("on foot")
    leg = Route.legs[1]
    eq(leg.pts[#leg.pts], 40, "walking goes to the stop")
    driving = true
end)
test("saved routes keep the stop rules, and refuse ones that make no sense", function()
    local row = { stops = { { id = 2, name = "C", x = 7, y = 8 }, { id = 1, name = "A", x = 1, y = 2, locked = true, optional = true, after = 2, z = 2, approach = { x = 3, y = 4 } }, { id = 3, name = "B", x = 5, y = 6, back = true } } }
    local ok = Places.aRoute(row) eq(ok ~= nil, true) eq(ok.stops[2].approach.x, 3)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, after = 2 }, { id = 2, name = "B", x = 5, y = 6, back = true } } }), nil, "nothing comes after the way back")
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, after = 2 }, { id = 2, name = "B", x = 5, y = 6, after = 1 } } }), nil, "no loop of rules")
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, locked = "yes" } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, z = 1.5 } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, approach = { x = -1, y = 2 } } } }), nil)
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
test("avoid if possible is a cost, never is a rule, prefer is a pull", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local back, main = Roads.at(200, 0, 10), Roads.at(200, 100, 10)
    Route.setObjective("short")
    eq(Route.legs[1].edges[back.id], true, "Back St is the short way")
    Route.chooseRoad(back, "soft") eq(Route.roadChoice(back), "soft")
    eq(Route.legs[1].edges[main.id], true, "four times dearer, Back St loses to Main St (380 against 800)")
    Route.chooseRoad(main, "avoid")
    eq(Route.legs[1].edges[back.id], true, "with Main St never driven, Back St is used after all") eq(Route.legs[1].direct, nil)
    Route.clearRoads()
    -- Half price on Main, A and B St: 45 + 100 + 45 = 190 against 220 by Back St.
    for _, at in ipairs({ { 200, 100 }, { 100, 50 }, { 300, 50 } }) do Route.chooseRoad(Roads.at(at[1], at[2], 10), "prefer") end
    eq(Route.roadChoice(main), "prefer") eq(Route.legs[1].edges[main.id], true, "the preferred roads are taken")
    Route.setObjective("fast")
end)
test("a road to be driven one way is entered from the end that way", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.setObjective("short")
    local main = Roads.at(200, 100, 10)
    local h1, h2 = Route.headings(main)
    local east = h1 == "E" and h1 or h2
    eq((h1 == "E" and h2 == "W") or (h1 == "W" and h2 == "E"), true, "Main St runs east and west")
    Route.chooseRoad(main, "use", "E")
    local l = Route.legs[1]
    near(l.length + l.startGap + l.endGap, 380, 1, "east is on the way: down A St, along Main, up B St")
    Route.chooseRoad(main, "use", "W")
    l = Route.legs[1]
    eq(l.edges[main.id], true) eq(l.length > 600, true, "west means going round to enter it from its east end")
    local choice, heading = Route.roadChoice(main) eq(choice, "use") eq(heading, "W")
    Route.setObjective("fast")
end)
test("a chosen road that never-driven roads cut off is shown, and the player chooses what gives way", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local main = Roads.at(200, 100, 10)
    Route.chooseRoad(main, "use")
    Route.chooseRoad(Roads.at(100, 50, 10), "avoid") Route.chooseRoad(Roads.at(300, 50, 10), "avoid")
    eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "the chosen road cannot be reached", "nothing is dropped to make it work")
    eq(#Route.plan.vias, 1) eq(#Route.plan.avoid, 2)
    eq(Route.softenAvoided(), true)
    eq(Route.legs[1].direct, nil) eq(Route.legs[1].edges[main.id], true, "once the player softens them the chosen road is reached")
    eq(Route.roadChoice(Roads.at(100, 50, 10)), "soft")
end)
test("no-go areas: never entered shuts the roads through them, if possible makes them dearer", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.setObjective("short")
    local back, main = Roads.at(200, 0, 10), Roads.at(200, 100, 10)
    eq(Route.legs[1].edges[back.id], true)
    eq(Route.addArea(200, 0, 20, false), true)
    eq(Route.legs[1].edges[main.id], true, "Back St through an area avoided if possible: 800 against 380")
    Route.undoLast()
    eq(Route.addArea(200, 0, 20, true), true)
    eq(Route.legs[1].edges[main.id], true, "never entered: Main St")
    eq(Route.addArea(200, 100, 20, true), true)
    eq(Route.legs[1].direct, true, "both ways shut: no way by road, and nothing relaxed") eq(Route.legs[1].why, "avoided roads")
    eq(#Route.areasAt(200, 100), 1)
    eq(Route.removeArea(Route.areasAt(200, 100)[1]), true) eq(Route.legs[1].edges[main.id], true)
    Route.addArea(300, 10, 30, true)
    eq(Route.legs[1].why, "inside a no-go area", "a stop inside an area never entered is said to be")
    Route.setObjective("fast")
end)
test("least fuel is the shortest way; balanced weighs time and distance alike", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.setObjective("fuel")
    local back = Roads.at(200, 0, 10)
    eq(Route.legs[1].edges[back.id], true, "the shortest way")
    Route.setObjective("balanced") eq(Route.plan.objective, "balanced") eq(Route.legs[1].direct, nil)
    eq(Places.aRoute({ stops = {}, objective = "fuel" }).objective, "fuel")
    eq(Places.aRoute({ stops = {}, areas = { { x = 1, y = 1, r = -5 } } }), nil, "an area with no size is refused")
    Route.setObjective("fast")
end)
test("a preview works out a change on a copy; applied only if the route has not changed since", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "D", x = 400, y = 100 })
    for _, s in ipairs({ { "B", 200 }, { "C", 300 }, { "A", 100 } }) do Route.addStop({ name = s[1], x = s[2], y = 100 }, "last") end
    local before, undos = names(), #Route.undo
    local got = nil
    eq(Route.preview(Route.optimise, function(p) got = p end), true)
    eq(names(), before, "the route itself is untouched") eq(#Route.undo, undos, "and nothing is remembered for undo")
    local order = {}
    for i, st in ipairs(got.plan.stops) do order[i] = st.name end
    eq(table.concat(order, ","), "A,B,C,D") eq(got.length < got.before, true, "it is shorter")
    eq(Route.apply(got), true) eq(names(), "A,B,C,D") eq(Route.length, got.length)
    Route.undoLast() eq(names(), before, "one undo takes it back")
    Route.redoLast() eq(names(), "A,B,C,D", "and redo puts it back")
    -- A preview made before another change is refused.
    Route.undoLast()
    Route.preview(Route.optimise, function(p) got = p end)
    Route.addStop({ name = "E", x = 50, y = 100 }, "last")
    local ok, why = Route.apply(got) eq(ok, false) eq(why, "gone", "the change dropped the preview")
    eq(#Route.redo, 0, "a new change ends what could be redone")
end)
test("working out one leg again keeps every other leg as it was", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
    local first, second = Route.legs[1], Route.legs[2]
    -- The player has moved; a full calculation would redo the first leg.
    px, py = 100, 60
    Route.recalculate(Route.plan.stops[2], false)
    eq(Route.legs[1], first, "the first leg is kept as it was, though the player moved")
    eq(Route.legs[2] ~= second, true, "the second is worked out again")
    Route.calculate("moved")
    eq(Route.legs[1] ~= first, true, "a full calculation does redo it")
end)
test("a saved route is a plan, not a trip: progress is left out and can be taken up again", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last") Route.addStop({ name = "C", x = 300, y = 100 }, "last")
    Route.setReturn(true)
    Route.setDone(Route.plan.stops[1], true)
    Places.saveRoute("Loop", Route.export())
    local saved = Places.findRoute("Loop")
    eq(saved.stops[1].done, nil, "what was reached is not part of the plan") eq(saved.active, nil)
    Route.plan.name, Route.plan.from = "Loop", saved.rid -- as the Save route action does
    -- Another route is loaded: the trip on Loop is kept.
    Places.saveRoute("Other", { stops = { { id = 1, name = "Z", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("Other"))
    eq(Places.progress.Loop.done[1], 1, "stop A was reached on the trip left")
    px, py = 50, 100
    Route.load(saved, { resume = Places.progress.Loop })
    eq(names(), "A,B,C,Back") eq(Route.plan.stops[1].done, true, "taken up where it was left") eq(Route.plan.stops[2].done, nil)
    eq(Route.plan.stops[4].x, 50, "the way back comes back to where this trip starts")
    Route.load(saved, { from = 3 })
    eq(Route.plan.stops[1].skipped, true) eq(Route.plan.stops[2].skipped, true) eq(Route.plan.stops[3].done, nil, "starting from C") eq(Route.plan.stops[4].done, nil)
    Route.load(saved)
    eq(Route.plan.stops[1].done, nil, "a new trip starts from nothing")
end)
test("saved routes are renamed without taking a used name, duplicated under a free one, and tagged", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Run", { stops = { { id = 1, name = "Z", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Places.saveRoute("Walk", { stops = { { id = 1, name = "Y", x = 6, y = 6 } }, vias = {}, avoid = {} })
    local ok, why = Places.renameRoute("Run", "Walk") eq(ok, false) eq(why, "taken")
    eq(Places.renameRoute("Run", "Jog"), true) eq(Places.findRoute("Run"), nil) eq(Places.findRoute("Jog").stops[1].name, "Z")
    eq(Places.duplicateRoute("Jog"), "Jog (2)") eq(Places.duplicateRoute("Jog"), "Jog (3)")
    Places.findRoute("Jog (2)").stops[1].name = "changed"
    eq(Places.findRoute("Jog").stops[1].name, "Z", "a duplicate is a copy, not the same route")
    eq(Places.tagRoute("Jog", { "night", "fuel" }), true)
    Places.load()
    eq(Places.findRoute("Jog").tags[2], "fuel", "kept") eq(#Places.routes, 4)
    local rows = Search.run("kind:route tag:night", 0, 0, 10, {}) eq(#rows, 1) eq(rows[1].title, "Jog")
end)
test("review: a chosen road inside an area never entered is a conflict, not a way through", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local main = Roads.at(200, 100, 10)
    Route.chooseRoad(main, "use", "E")
    Route.addArea(200, 100, 15, true)
    eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "the chosen road cannot be reached")
    eq(Route.softenAvoided(), true, "the way out offered softens the area too") eq(Route.legs[1].edges[main.id], true)
end)
test("review: on foot, a short straight line through an area never entered is not taken", function()
    town2() driving = false px, py = 150, 100
    Route.goTo({ name = "Near", x = 250, y = 100 })
    eq(Route.legs[1].why, "close")
    Route.addArea(200, 100, 10, true)
    eq(Route.legs[1].why ~= "close", true, "not the straight line through it")
    driving = true
end)
test("review: a heading the road no longer runs is lost, not driven any way", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E")
    -- The same street rebuilt running north to south through the same middle.
    Roads.build({ street("Main St", 8, 200, 0, 200, 300), street("A St", 6, 100, 0, 100, 96), street("B St", 6, 300, 0, 300, 96), street("Back St", 6, 97, 0, 303, 0) })
    Route.calculate("map changed")
    eq(#Route.lostRoads(), 1, "kept and shown as lost") eq(Route.legs[1].missing, true) eq(#Route.plan.vias, 1)
end)
test("review: best order never breaks a lock or an order rule; reopening and removing keep the rules", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "P", x = 100, y = 100 }) Route.addStop({ name = "L", x = 101, y = 100 }, "last")
    Route.addStop({ name = "X", x = 0, y = 100 }, "last") Route.addStop({ name = "Y", x = 102, y = 100 }, "last")
    Route.setRule(stopNamed("L"), "locked", true) Route.setRule(stopNamed("L"), "after", stopNamed("P").id)
    Route.optimise()
    eq(Route.orderProblem(Route.plan.stops), nil, "whatever it does, the rules hold") eq(Route.plan.stops[2].name, "L", "L keeps its place")
    -- B after A; A reached; B moved first; reopening A would put B before it.
    town2()
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("B"), "after", stopNamed("A").id)
    Route.setDone(stopNamed("A"), true) Route.moveStop(stopNamed("B"), 1)
    local ok, why = Route.setDone(stopNamed("A"), false) eq(ok, false) eq(why, "after")
    Route.removeStop(stopNamed("A")) eq(stopNamed("B").after, nil, "a rule about a removed stop ends with it")
    Route.setReturn(true) Route.addMany({ { name = "C", x = 300, y = 100 } })
    eq(names(), "B,C,Back", "stops added together go before the way back")
end)
test("review: applying a preview keeps the trip paused if it was paused meanwhile", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    eq(Route.plan.active, true)
    local got
    Route.preview(Route.reverse, function(p) got = p end)
    Route.pause()
    eq(Route.apply(got), true) eq(Route.plan.active, false, "still paused")
end)
test("review: saved routes with duplicate ids, rules pointing nowhere or an unknown objective are refused", function()
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1 }, { id = 1, name = "B", x = 2, y = 2 } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1, after = 9 } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1 } }, vias = { { key = { x = 1, y = 1 }, stop = 7 } } }), nil)
    eq(Places.aRoute({ stops = {}, objective = "scenic" }), nil)
    local r = Places.aRoute({ stops = { { id = 1, name = "Back", x = 1, y = 1, back = true } } })
    eq(r.stops[1].locked, true, "the way back is always kept last")
end)
test("undo brings back the plan, not the trip: a stop reached since stays reached", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "One", x = 100, y = 100 }) Route.addStop({ name = "Two", x = 200, y = 100 }, "last")
    Route.addArea(350, 350, 10, false)
    px, py = 100, 100
    Trip.update(px, py)
    eq(stopNamed("One").done, true, "reached")
    Route.undoLast()
    eq(#(Route.plan.areas or {}), 0, "the area is undone") eq(stopNamed("One").done, true, "the stop stays reached")
end)
test("review: undo after loading another route does not mark that route's stops reached", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Route.goTo({ name = "A1", x = 100, y = 100 })
    Places.saveRoute("B", { stops = { { id = 1, name = "B1", x = 300, y = 100 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("B"))
    px, py = 300, 100
    Trip.update(px, py) Route.start() Trip.update(px, py)
    eq(Route.plan.stops[1].done, true, "B1 reached")
    Route.undoLast()
    eq(Route.plan.stops[1].name, "A1", "the load undone") eq(Route.plan.stops[1].done, nil, "A1 was never reached")
end)
test("review: a detour where no road was worked out says it is a straight line", function()
    Roads.build({}) px, py = 0, 0
    Route.goTo({ name = "A", x = 500, y = 0 })
    local got
    Route.preview(function() return Route.addStop({ name = "B", x = 250, y = 300 }, "best") end, function(p) got = p end)
    eq(got.straight, true)
end)
test("two time estimates: expected at the learned pace with turns, and at a steady speed only", function()
    driving = true
    local expected, steady = Route.estimates(1100, 2, nil)
    near(expected, 1100 / Route.pace.drive + 2 * Route.TURN_SECONDS, 0.01) eq(steady, nil, "no steady speed, no second estimate")
    expected, steady = Route.estimates(1100, 2, 10) near(steady, 110, 0.01)
    expected, steady = Route.estimates(1100, 2, 1) eq(steady, nil, "barely moving is not a speed to promise")
end)
test("along: how far a place is from the route still to go, and nothing when there is no route", function()
    town2() px, py = 100, 10
    Route.clear()
    eq(Route.along(200, 50), nil)
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    near(Route.along(200, 50), 50, 10, "Back St runs along y = 0 (the leg's line starts and ends a little off it)")
    files = {} Store.open(1) Places.load()
    Places.add("Near", 200, 20, 0, "map_star") Places.add("Far", 200, 300, 0, "map_star")
    local rows = Search.run("kind:saved along<100", 0, 0, 10, { along = Route.along })
    eq(#rows, 1) eq(rows[1].title, "Near")
    Route.clear()
    local job = Search.job("kind:saved along<100", 0, 0, 10, { along = Route.along })
    while not job.step() do end
    eq(#job.results, 0) eq(job.unknown, 0, "without a route the distance does not apply; it is not unknown")
end)
-- The distance from a point to a segment, worked out here (not Util.project).
local function segDist(x, y, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    local t = len2 > 0 and ((x - ax) * dx + (y - ay) * dy) / len2 or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local qx, qy = ax + t * dx - x, ay + t * dy - y
    return math.sqrt(qx * qx + qy * qy)
end
-- A route of `n` points wandering about (a seeded walk), set as the one leg still to go.
local function longRoute(n, seed)
    math.randomseed(seed)
    local pts, x, y = {}, 5000, 5000
    for _ = 1, n do
        x, y = x + math.random(-40, 60), y + math.random(-50, 50)
        pts[#pts + 1], pts[#pts + 2] = x, y
    end
    Route.plan = { stops = { { id = "s", name = "S", x = x, y = y } } }
    Route.legs = { { pts = pts, roads = {}, stop = Route.plan.stops[1] } }
    Route.version, Route.legSerial = (Route.version or 0) + 1, (Route.legSerial or 0) + 1
    return pts
end
test("along: the nearest point of a long route, skipping what cannot be nearer, is the nearest of all", function()
    for _, n in ipairs({ 2, 3, 17, 101, 1001 }) do
        local pts = longRoute(n, n)
        local most = 0
        for q = 1, 200 do
            local x, y = math.random(3000, 9000), math.random(3000, 9000)
            local want = nil
            if n == 1 then want = math.sqrt((x - pts[1]) ^ 2 + (y - pts[2]) ^ 2) end
            for i = 1, n - 1 do
                local d = segDist(x, y, pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2])
                if not want or d < want then want = d end
            end
            local got, work = Route.along(x, y)
            near(got, want, 1e-9, "n=" .. n .. " q=" .. q)
            if work > most then most = work end
        end
        -- 1000 segments looked at one by one would be 1000; chunks of 16 skipped by their box.
        if n == 1001 then eq(most < 400, true, "work for the farthest of 200 points: " .. most) end
    end
    Route.plan, Route.legs = nil, {}
end)
test("along: a search's step does about the same work on a route ten times longer", function()
    files = {} Store.open(1) Places.load()
    for i = 1, 300 do Places.add("P" .. i, 4000 + (i * 37) % 2000, 4000 + (i * 53) % 2000, 0, "map_star") end
    local realProject = Util.project
    local function worst(n)
        longRoute(n, 7)
        local count, most = 0, 0
        Util.project = function(...) count = count + 1 return realProject(...) end
        local job = Search.job("kind:saved detour:far,long,short,near", 0, 0, 400, { along = Route.along })
        local done = false
        while not done do
            count = 0
            done = job.step()
            if count > most then most = count end
        end
        Util.project = realProject
        return most, #job.results
    end
    local short, shortN = worst(101)
    local long, longN = worst(1001)
    eq(shortN, 300) eq(longN, 300, "every place has a band on both")
    -- A step is STEP_UNITS (40) of work, a unit for every 16 segments measured: at most about 640
    -- segments, and one distance more that overruns it. Linear in the route it would be ~10 times.
    eq(long <= 40 * 16 + 1000, true, "segments measured in the worst step of the long route: " .. long)
    eq(long < short * 4, true, "short " .. short .. ", long " .. long)
    Route.plan, Route.legs = nil, {}
end)
test("along: one distance looks at a few hundred pieces of the line, on one long leg or a hundred short ones", function()
    -- One straight leg of 10000 segments.
    local pts = {}
    for i = 0, 10000 do pts[#pts + 1], pts[#pts + 2] = 1000 + i, 5000 end
    Route.plan = { stops = { { id = "s", name = "S", x = 11000, y = 5000 } } }
    Route.legs = { { pts = pts, roads = {}, stop = Route.plan.stops[1] } }
    Route.along(0, 0) -- the boxes are made once, on the first
    local most = 0
    math.randomseed(3)
    for _ = 1, 100 do
        local x, y = math.random(0, 12000), math.random(4000, 6000)
        local want = math.abs(y - 5000)
        if x < 1000 then want = math.sqrt((x - 1000) ^ 2 + (y - 5000) ^ 2) elseif x > 11000 then want = math.sqrt((x - 11000) ^ 2 + (y - 5000) ^ 2) end
        local got, work = Route.along(x, y)
        near(got, want, 1e-9)
        if work > most then most = work end
    end
    -- 40 groups of 256 segments: about 40 to look at, then one group's 16 boxes, then a few chunks.
    eq(most < 200, true, "most work for one distance on 10000 segments: " .. most)
    -- A hundred legs of a hundred points each, checked against every segment.
    Route.plan = { stops = {} }
    Route.legs = {}
    math.randomseed(5)
    local all = {}
    for k = 1, 100 do
        local leg, x, y = {}, math.random(0, 10000), math.random(0, 10000)
        for _ = 1, 100 do
            x, y = x + math.random(-40, 40), y + math.random(-40, 40)
            leg[#leg + 1], leg[#leg + 2] = x, y
        end
        local stop = { id = "s" .. k, name = "S", x = x, y = y }
        Route.plan.stops[k] = stop
        Route.legs[k] = { pts = leg, roads = {}, stop = stop }
        all[k] = leg
    end
    Route.version, Route.legSerial = (Route.version or 0) + 1, (Route.legSerial or 0) + 1
    Route.along(0, 0)
    most = 0
    for q = 1, 100 do
        local x, y = math.random(0, 10000), math.random(0, 10000)
        local want = nil
        for _, leg in ipairs(all) do
            for i = 1, #leg / 2 - 1 do
                local d = segDist(x, y, leg[i * 2 - 1], leg[i * 2], leg[i * 2 + 1], leg[i * 2 + 2])
                if not want or d < want then want = d end
            end
        end
        local got, work = Route.along(x, y)
        near(got, want, 1e-9, "q=" .. q)
        if work > most then most = work end
    end
    eq(most < 400, true, "most work for one distance on 100 legs: " .. most)
    Route.plan, Route.legs = nil, {}
end)
test("along: a leg worked out has its boxes made by the route's own job, not by the first search", function()
    town2() px, py = 100, 10
    Route.clear()
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local l = Route.legs[1]
    eq(#l.pts >= 4, true) eq(l.boxes ~= nil, true, "made as the leg was worked out")
    local _, work = Route.along(200, 50)
    eq(work < 10, true, "the first distance makes nothing: " .. work)
    -- A leg kept from a run that something newer took over before it made the boxes: the newer
    -- run makes them.
    l.boxes, l.groups = nil, nil
    Route.calculate("again")
    eq(Route.legs[1] == l, true, "the same leg kept") eq(l.boxes ~= nil, true, "its boxes made by the run that kept it")
    Route.clear()
end)
test("a point is in a building's box from x to x2 - 1: the game's x2 is x + w, one past the last tile", function()
    local savedB, savedC = World.buildings, World.cells
    -- A house of 10 by 10 tiles at (10, 10) (BuildingDef: x2 = x + w = 20) and its neighbour from x = 20.
    World.buildings = { { id = "house", x = 10, y = 10, x2 = 20, y2 = 20 }, { id = "next", x = 20, y = 10, x2 = 26, y2 = 20 } }
    World.cells = { ["0,0"] = { 1, 2 } }
    eq(World.containing(19, 19).id, "house", "the last tile of the house")
    eq(World.containing(20, 15).id, "next", "the first tile of the next one, not the smaller house")
    eq(World.containing(15, 20), nil, "the row past the house is outside it")
    World.buildings, World.cells = savedB, savedC
end)
test("a point along a street, found by halving, is the one found by walking it", function()
    math.randomseed(11)
    for _ = 1, 50 do
        local n = math.random(1, 40)
        local pts, cum, x, y = {}, { 0 }, 0, 0
        for i = 1, n do
            x, y = x + math.random(0, 30), y + math.random(-20, 20)
            pts[#pts + 1], pts[#pts + 2] = x, y
            if i > 1 then cum[i] = cum[i - 1] + math.sqrt((x - pts[i * 2 - 3]) ^ 2 + (y - pts[i * 2 - 2]) ^ 2) end
        end
        local total = cum[#cum]
        for _, at in ipairs({ -5, 0, total / 3, total / 2, total, total + 10, math.random() * total }) do
            -- By hand: the first point at least `at` along, the segment before it, the fraction of it.
            local wx, wy = pts[1], pts[2]
            for i = 2, #cum do
                if at <= cum[i] or i == #cum then
                    local span = cum[i] - cum[i - 1]
                    local t = span > 0 and math.max(0, math.min(1, (at - cum[i - 1]) / span)) or 0
                    wx, wy = pts[i * 2 - 3] + t * (pts[i * 2 - 1] - pts[i * 2 - 3]), pts[i * 2 - 2] + t * (pts[i * 2] - pts[i * 2 - 2])
                    break
                end
            end
            local gx, gy = Roads.pointAlong(pts, cum, at)
            near(gx, wx, 1e-9) near(gy, wy, 1e-9)
        end
    end
end)
test("a preview made while legs are still worked out says it is rough", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 300, y = 100 }, "last") Route.addStop({ name = "C", x = 200, y = 100 }, "last")
    local got
    Route.busy = true
    Route.preview(Route.optimise, function(p) got = p end)
    eq(got.unsure, true)
    Route.busy = false
    Route.preview(Route.optimise, function(p) got = p end)
    eq(got.unsure, false)
end)
test("saved routes keep road choices and refuse ones that make no sense", function()
    local ok = Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2 } }, vias = { { key = { x = 1, y = 1 }, heading = "NE", stop = 1 } }, avoid = { { x = 2, y = 2, soft = true } }, prefer = { { x = 3, y = 3 } } })
    eq(ok ~= nil, true) eq(#ok.prefer, 1)
    eq(Places.aRoute({ stops = {}, vias = { { key = { x = 1, y = 1 }, heading = "up" } } }), nil)
    eq(Places.aRoute({ stops = {}, avoid = { { x = 1, y = 1, soft = "yes" } } }), nil)
end)
test("a destination straight across from the car has no road to follow", function()
    town2() driving = true px, py = 200, 100
    Route.goTo({ name = "Field", x = 200, y = 160 }) eq(Route.legs[1].direct, true)
    local v = Trip.update(px, py) near(v.remaining, 60, 0.1)
end)
test("a road choice that no longer matches is kept and reported, not dropped", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use") Route.chooseRoad(Roads.at(950, 900, 10), "avoid")
    eq(#Route.lostRoads(), 0)
    Roads.build({ street("Main St", 8, 0, 400, 400, 400), street("A St", 6, 100, 0, 100, 396), street("B St", 6, 300, 0, 300, 396), street("Back St", 6, 97, 0, 303, 0) })
    Route.calculate("map changed")
    eq(Route.legs[1].missing, true, "the leg says it goes without it")
    eq(#Route.lostRoads(), 2) eq(#Route.plan.vias, 1) eq(#Route.plan.avoid, 1)
    Route.dropRoad(Route.lostRoads()[1]) eq(#Route.lostRoads(), 1)
    town2() Route.calculate("map back") eq(#Route.lostRoads(), 0)
end)
test("a stop no road may reach says why", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    for _, e in ipairs(Roads.edges) do if e.street.name ~= "Island Rd" then Route.plan.avoid[#Route.plan.avoid + 1] = Roads.keyOf(e) end end
    Route.calculate("test") eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "avoided roads")
end)
test("only what changed is worked out again, and the result is the same", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 10 }) Route.addStop({ name = "B", x = 300, y = 10 }, "last") Route.addStop({ name = "C", x = 390, y = 100 }, "last")
    local kept, b, c = {}, Route.legs[2], Route.legs[3]
    px, py = 20, 100 Route.calculate("moved") eq(Route.legs[2], b) eq(Route.legs[3], c)
    local length = Route.length
    Route.legs = {} Route.calculate("from nothing") near(Route.length, length)
    Route.setObjective("short") assert(Route.legs[2] ~= b, "another preference is another route")
end)
test("worked out over frames: the old way shows until the new one is ready, a newer change wins", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local first, jobs = Route.legs[1], {}
    Route.env.later = function(step, done) jobs[#jobs + 1] = { step = step, done = done } end
    local function finish(j) while not j.step() do end j.done() end
    px, py = 100, 60 Route.calculate("moved") eq(Route.legs[1], first) eq(Route.busy, true)
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    finish(jobs[1]) eq(Route.busy, true, "the first answer is out of date") eq(Route.legs[1], first)
    finish(jobs[2]) eq(Route.busy, false) eq(Route.legs[1].roads[2].street.name, "Main St")
    Route.goTo({ name = "Elsewhere", x = 10, y = 100 }) eq(Route.legs[1].pending, true, "never another destination's way")
    eq(Trip.update(px, py).off, false)
    finish(jobs[3]) eq(Route.legs[1].pending, nil) eq(Route.legs[1].stop.name, "Elsewhere")
    Route.env.later = nil
end)
test("a stop passed over is not a stop reached", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 300, y = 100 }, "last")
    Route.setDone(Route.nextStop(), true, true) eq(Route.plan.stops[1].skipped, true)
    Route.setDone(Route.plan.stops[1], false) eq(Route.plan.stops[1].skipped, nil)
    Route.setDone(Route.plan.stops[1], true) eq(Route.plan.stops[1].skipped, nil)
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

-- Part of a stretch in the plan, the leg and the trip (NAV-16) --------------------------------
local function mainPart(x1, x2, heading)
    return { x1 = x1, y1 = 100, x2 = x2, y2 = 100 }, heading
end
test("a chosen part of a stretch is what the leg drives, and only that part is ticked off", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    local edge = Roads.at(200, 100, 10)
    local part, heading = mainPart(150, 250, "E")
    eq(Route.chooseRoad(edge, "use", heading, part), true)
    local leg = Route.legs[1]
    eq(leg.direct, nil)
    -- From x=130: 20 east to the part, its 100, 50 more to the junction at x=300, 10 up B St.
    near(leg.length, 20 + 100 + 50 + 10, 1)
    near(leg.viaSpans[1][2] - leg.viaSpans[1][1], 100, 0.5, "the part, not the stretch")
    eq(Route.roadChoice(edge), "use") eq(select(3, Route.roadChoice(edge)).x2, 250)
    -- Driving: the part is ticked off at its end, not before and not at the stretch's end.
    Route.start()
    local ticked = {}
    for _, p in ipairs({ { 140, 100 }, { 170, 100 }, { 200, 100 }, { 240, 100 }, { 262, 100 }, { 298, 100 } }) do
        now = now + 1000 px, py = p[1], p[2]
        Trip.update(px, py, 0)
        ticked[#ticked + 1] = Route.plan.vias[1].passed and "y" or "n"
    end
    eq(table.concat(ticked), "nnnnyy", "ticked once its end was reached having been on it, not before")
end)
test("a part shorter than the steps between samples is still driven when the player passed through it", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E", { x1 = 190, y1 = 100, x2 = 196, y2 = 100 })
    Route.start()
    for _, p in ipairs({ { 140, 100 }, { 170, 100 }, { 186, 100 } }) do now = now + 1000 px, py = p[1], p[2] Trip.update(px, py, 0) end
    eq(Route.plan.vias[1].passed, nil, "before it")
    -- A quarter of a second later the car is 14 tiles on: the part lay between the two samples.
    now = now + 250 px, py = 200, 100 Trip.update(px, py, 0)
    eq(Route.plan.vias[1].passed, true, "driven")
    -- A jump no vehicle makes (a teleport) is not driving through it.
    town2() px, py, now = 130, 100, 0
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E", { x1 = 190, y1 = 100, x2 = 196, y2 = 100 })
    Route.start()
    now = 1000 px, py = 140, 100 Trip.update(px, py, 0)
    now = 1250 px, py = 260, 100 Trip.update(px, py, 0)
    eq(Route.plan.vias[1].passed, nil, "not by being somewhere past it")
end)
test("a part whose points are no longer on the road is kept and shown as lost, never moved to another road", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E", { x1 = 150, y1 = 100, x2 = 250, y2 = 100 })
    eq(#Route.lostRoads(), 0)
    -- The map changed: the same stretch is found, but the points lie 60 tiles off it.
    Route.plan.vias[1].part = { x1 = 150, y1 = 160, x2 = 250, y2 = 160 }
    Route.calculate("test")
    eq(#Route.lostRoads(), 1, "shown") eq(#Route.plan.vias, 1, "and kept")
    eq(Route.legs[1].missing, true, "the leg says it is without the chosen road")
    -- Two points too close to be a part of it are lost too.
    Route.plan.vias[1].part = { x1 = 200, y1 = 100, x2 = 201, y2 = 100 }
    Route.calculate("test") eq(#Route.lostRoads(), 1)
    -- A refused part (off the stretch) changes nothing.
    local undos = #Route.undo
    eq(Route.chooseRoad(Roads.at(200, 100, 10), "use", "E", { x1 = 150, y1 = 160, x2 = 250, y2 = 160 }), false)
    eq(#Route.undo, undos, "and is not remembered for undo")
    Route.clear() Route.resetUndo()
end)
test("a saved route keeps the part of a stretch it was given, and a damaged part is refused", function()
    local plan = { stops = { { id = 1, name = "A", x = 1, y = 1 } }, vias = { { key = { street = "Main St", x = 200, y = 100 }, stop = 1, heading = "E", part = { x1 = 150, y1 = 100, x2 = 250, y2 = 100 } } }, avoid = {} }
    local back = Places.aRoute(Json.decode(Json.encode(plan)))
    eq(back ~= nil and back.vias[1].part.x2, 250)
    for _, bad in ipairs({ "text", { x1 = 1, y1 = 1, x2 = 1, y2 = 1 }, { x1 = 1, y1 = 1, x2 = "a", y2 = 1 }, { x1 = 1, y1 = 1 } }) do
        plan.vias[1].part = bad
        eq(Places.aRoute(Json.decode(Json.encode(plan))), nil)
    end
end)

-- Scoped edits and recalculation (NAV-15, NAV-17) ----------------------------------------------------
local function previewOf(change)
    local got = nil
    Route.preview(change, function(p) got = p end)
    return got
end
test("a preview says whether the change moves anything on the road or in the order", function()
    town2() px, py, now, driving = 100, 10, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
    local one, two = Route.plan.stops[1], Route.plan.stops[2]
    -- Rules that only describe a stop or the trip leave every leg depending on what it did.
    eq(previewOf(function() return Route.setRule(one, "locked", true) end).unchanged, true, "a lock")
    eq(previewOf(function() return Route.setRule(one, "optional", true) end).unchanged, true, "optional")
    eq(previewOf(function() return Route.setRule(one, "dwell", 15) end).unchanged, true, "a stay")
    eq(previewOf(function() return Route.setRule(one, "z", 2) end).unchanged, true, "a floor")
    eq(previewOf(function() return Route.setRule(two, "after", one.id) end).unchanged, true, "only after a stop it already follows")
    -- What moves a leg or the order does not.
    eq(previewOf(function() return Route.removeStop(two) end).unchanged, false, "a stop removed")
    eq(previewOf(function() return Route.chooseRoad(Roads.at(200, 100, 10), "use") end).unchanged, false, "a road to use")
    eq(previewOf(function() return Route.moveStop(two, 1) end).unchanged, false, "the order")
    eq(previewOf(function() return Route.setReturn(true) end).unchanged, false, "a way back")
    eq(previewOf(function() return Route.addArea(200, 100, 50, true) end).unchanged, false, "an area")
    eq(previewOf(function() return Route.setRule(one, "approach", { x = 200, y = 0 }) end).unchanged, false, "somewhere else to leave the vehicle")
    -- Nothing was touched by any of them.
    eq(names(), "One,Two") eq(one.locked, nil) eq(#Route.plan.vias, 0) eq(#Route.undo, 2, "only going there and adding a stop were remembered")
    -- An unchanged one applied is still one change, undone in one step.
    local p = previewOf(function() return Route.setRule(one, "locked", true) end)
    eq(Route.apply(p), true) eq(Route.plan.stops[1].locked, true) eq(#Route.undo, 3)
    Route.undoLast() eq(Route.plan.stops[1].locked, nil)
    -- An area is removed from a copy by what it is, not by being the same table.
    Route.addArea(200, 100, 50, true)
    p = previewOf(function() return Route.removeArea(Route.plan.areas[1]) end)
    eq(p ~= nil and #p.plan.areas, 0)
    Route.clear() Route.resetUndo()
end)
test("approach only keeps the way to the chosen road and the road, works out the way in again, and says what it kept", function()
    town2() px, py, now, driving = 100, 50, 0, true
    Route.clear() Route.resetUndo()
    -- Goal in the middle of Back St; Later is down A St, away from where the way in changes.
    Route.goTo({ name = "Goal", x = 200, y = 0 }) Route.addStop({ name = "Later", x = 100, y = 10 }, "last")
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E")
    local first, second = Route.legs[1], Route.legs[2]
    -- A St down 50, Main St 200, B St up 100, Back St 100 west.
    near(first.length, 50 + 200 + 100 + 100, 1)
    local kept = {}
    for i = 1, 6 do kept[i] = first.pts[i] end
    -- B St is shut. Approach only: the way up B St is replaced, the road and the way to it are not.
    Route.plan.avoid[1] = Roads.keyOf(Roads.at(300, 50, 10))
    local told = nil
    Route.onApproach = function(stop, why) told = { stop = stop.name, why = why } end
    local ok, info = Route.recalculateApproach(Route.plan.stops[1])
    Route.onApproach = nil
    eq(ok, true) eq(info.whole, false, "something was kept") eq(info.street, "Main St", "kept up to the end of Main St")
    local leg = Route.legs[1]
    eq(leg ~= first, true, "a new leg") eq(Route.legs[2], second, "the next stop's leg is the one it was")
    for i = 1, 6 do eq(leg.pts[i], kept[i], "the way to the road is as it was") end
    -- 50 + 200 kept; then back west along Main St 200, up A St 100, east along Back St 100.
    near(leg.length, 50 + 200 + 200 + 100 + 100, 1)
    eq(leg.viaSpans[1][2], first.viaSpans[1][2], "the road is where it was")
    eq(told ~= nil and told.stop, "Goal") eq(told.why, nil)
    local streets = {}
    for _, r in ipairs(leg.roads) do streets[#streets + 1] = r.street.name end
    eq(table.concat(streets, ","), "A St,Main St,A St,Back St", "its roads in order")
    near(leg.pts[#leg.pts - 1], 200, 0.5) near(leg.pts[#leg.pts], 0, 0.5)
    eq(leg.edges[Roads.at(300, 50, 10).id], nil, "the shut stretch is not on it")
    -- No way in from the road kept (the goal's own stretch is shut): the leg is not left with
    -- the old way, which may be through what is shut; the whole leg is worked out and says what is wrong.
    Route.plan.avoid = { Roads.keyOf(Roads.at(200, 0, 10)) }
    local message = "none"
    Route.onApproach = function(stop, why) message = why end
    ok, info = Route.recalculateApproach(Route.plan.stops[1])
    Route.onApproach = nil
    eq(ok, true) eq(info.whole, false) eq(message, "no way in from the road kept")
    eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "avoided roads")
    -- A road kept for it that is now never to be driven is not kept: the whole leg is worked out and that is said.
    Route.plan.avoid = {}
    Route.calculate("test")
    Route.plan.avoid = { Roads.keyOf(Roads.at(100, 25, 10)) }
    ok, info = Route.recalculateApproach(Route.plan.stops[1])
    eq(ok, true) eq(info.whole, true) eq(info.blocked, true)
    -- A leg with no road chosen has no road to keep up to: its whole leg is the approach.
    Route.plan.avoid = {}
    Route.calculate("test")
    ok, info = Route.recalculateApproach(Route.plan.stops[2])
    eq(ok, true) eq(info.whole, true) eq(info.blocked, nil)
    Route.clear() Route.resetUndo()
end)
-- The way to a chosen road (NAV-17, "approach to a road entry") --------------------------------------------
-- town2's ring: A St (x=100) and B St (x=300) run from Back St (y=0) down to Main St (y=100), so the four
-- junctions are (100,0), (300,0), (100,100) and (300,100). Main St has a stretch west of (100,100) as well; the
-- 3 tiles of Back St past each of its junctions are not roads of their own, so a point there is on the junction.
local function pointsOf(leg) local out = {} for i = 1, #leg.pts do out[i] = leg.pts[i] end return out end
-- Whether a[i] is b[i + shift] for i from `from` to `to`.
local function sameNumbers(a, b, from, to, shift)
    for i = from, to do if a[i] ~= b[i + (shift or 0)] then return false end end
    return true
end
-- A turn right round (the way on opposite to the way driven) only ever at a junction of the roads.
local function turnsRoundOnlyAtJunctions(leg)
    local p = leg.pts
    for i = 2, #p / 2 - 1 do
        local ax, ay, bx, by = p[i * 2 - 1] - p[i * 2 - 3], p[i * 2] - p[i * 2 - 2], p[i * 2 + 1] - p[i * 2 - 1], p[i * 2 + 2] - p[i * 2]
        if ax * bx + ay * by < 0 and math.abs(ax * by - ay * bx) < 0.01 then
            local atJunction = false
            for _, n in ipairs(Roads.nodes) do if Util.dist(n.x, n.y, p[i * 2 - 1], p[i * 2]) < 0.5 then atJunction = true end end
            if not atJunction then return false end
        end
    end
    return true
end
local function ring(startX, startY)
    town2() px, py, now, driving = startX, startY, 0, true
    Route.clear() Route.resetUndo()
end
test("the way to a chosen road is worked out again; the road, what follows it and what comes before are not touched", function()
    -- Main St (the stretch (100,100)-(300,100), driven east), then Back St (the stretch (100,0)-(300,0), west).
    ring(50, 100)
    Route.goTo({ name = "Goal", x = 98, y = 0 }) Route.addStop({ name = "Later", x = 300, y = 10 }, "last")
    local goal = Route.plan.stops[1]
    local main, back, b = Roads.at(200, 100, 10), Roads.at(200, 0, 10), Roads.at(300, 50, 10)
    Route.chooseRoad(main, "use", "E", nil, goal) Route.chooseRoad(back, "use", "W", nil, goal)
    local old, later = Route.legs[1], Route.legs[2]
    -- By hand: 50 east to the junction (100,100), Main St 200 to (300,100), B St up 100 to (300,0), Back St 200 west
    -- to (100,0), where the goal (98,0) is, 2 tiles off the road: 50 + 200 + 100 + 200.
    near(old.length, 550, 1) near(old.viaSpans[1][1], 50, 0.5) near(old.viaSpans[1][2], 250, 0.5)
    near(old.viaSpans[2][1], 350, 0.5) near(old.viaSpans[2][2], 550, 0.5)
    local oldPts = pointsOf(old)
    eq(#oldPts, 10, "five points: the start and four junctions")
    -- B St is shut. Only the way to Back St is worked out again: from (300,100), where Main St ends, to
    -- (300,0). B St is out, so it is Main St back west 200, A St up 100, and Back St east 200 to (300,0).
    Route.plan.avoid[1] = Roads.keyOf(b)
    eq(Route.roadApproachApplies(back), true)
    local undone = #Route.undo
    local told = nil
    Route.onEntry = function(stop, why) told = { stop = stop.name, why = why } end
    local ok, info = Route.recalculateRoadApproach(back)
    Route.onEntry = nil
    eq(ok, true) eq(info.whole, false) eq(info.street, "Back St") eq(told ~= nil and told.stop, "Goal") eq(told.why, nil)
    eq(#Route.undo, undone + 1, "one change for undo")
    local leg = Route.legs[1]
    eq(leg ~= old, true, "a new leg") eq(Route.legs[2], later, "the next stop's leg is the one it was")
    -- 250 kept (to (300,100)); 500 new; then Back St west 200 as it was: 250 + 500 + 200.
    near(leg.length, 950, 1)
    -- The way to the first road is as it was; the new way follows as worked out by hand ((100,100), (100,0)),
    -- then the road is entered at (300,0) and the rest is as it was.
    local want = { 50, 100, 100, 100, 300, 100, 100, 100, 100, 0, 300, 0, 100, 0 }
    eq(#leg.pts, #want)
    for i = 1, #want do near(leg.pts[i], want[i], 0.01) end
    eq(sameNumbers(leg.pts, oldPts, 1, 6), true, "the way to the first road is untouched")
    eq(sameNumbers(leg.pts, oldPts, 11, 14, -4), true, "the road and what follows are untouched")
    near(leg.viaSpans[1][1], 50, 0.5) near(leg.viaSpans[1][2], 250, 0.5)
    near(leg.viaSpans[2][1], 750, 0.5) near(leg.viaSpans[2][2], 950, 0.5)
    local streets = {}
    for _, r in ipairs(leg.roads) do streets[#streets + 1] = r.street.name end
    eq(table.concat(streets, ","), "Main St,A St,Back St", "Main St (to the road and back), A St, Back St")
    eq(leg.edges[b.id], nil, "the shut stretch is not on it") eq(leg.edges[main.id], true) eq(leg.edges[back.id], true)
    eq(turnsRoundOnlyAtJunctions(leg), true, "it turns round at junctions only")
    -- Undo puts the leg back as it was, not one worked out afresh; redo puts the new one back.
    eq(Route.undoLast(), true) eq(Route.legs[1], old, "the old leg is back")
    eq(#Route.plan.avoid, 1, "the plan is as it was when it was asked")
    eq(Route.redoLast(), true) eq(Route.legs[1], leg, "and the new one again") near(Route.legs[1].length, 950, 1)
    eq(Route.undoLast(), true) eq(Route.legs[1], old)
    Route.clear() Route.resetUndo()
end)
test("a way to a road from the middle of a stretch goes on the way it was going, never turning round there", function()
    ring(50, 100)
    Route.goTo({ name = "Goal", x = 98, y = 0 })
    local goal = Route.plan.stops[1]
    local main, back = Roads.at(200, 100, 10), Roads.at(200, 0, 10)
    -- A St is dear (avoid if possible, four times the cost), so that the ways round do not tie.
    local a = Roads.keyOf(Roads.at(100, 50, 10)) a.soft = true
    Route.plan.avoid[1] = a
    Route.calculate("test")
    -- The first road: the part of Main St from x=250 to x=150, going west. It is entered at (250,100)
    -- coming from the east, so the leg first goes on to (300,100) and comes back: 250 + 50, then the part, 100.
    Route.choosePart(main, 250, 100, 150, 100, false, goal)
    Route.chooseRoad(back, "use", "W", nil, goal)
    local old = Route.legs[1]
    -- From (150,100), going west, the way on is to (100,100) (50), then, with A St dear, Main St east 200 and
    -- B St up 100 to (300,0): 350. Turning round at once it would be 150 east and 100 up: 250. Then Back St 200.
    near(old.viaSpans[1][2], 400, 1) near(old.viaSpans[2][1], 750, 1)
    near(old.length, 400 + 350 + 200, 1)
    -- The way to the first road, then the way to the second, each worked out again on its own.
    local ok, info = Route.recalculateRoadApproach(main)
    eq(ok, true) eq(info.whole, false)
    near(Route.legs[1].length, 400 + 350 + 200, 1)
    ok, info = Route.recalculateRoadApproach(back)
    eq(ok, true) eq(info.whole, false)
    local leg = Route.legs[1]
    eq(leg ~= old, true, "worked out again")
    near(leg.length, 400 + 350 + 200, 1, "the way is 350, not the 250 of turning round in the middle of Main St")
    near(leg.viaSpans[2][1], 750, 1)
    -- The point where the part ends is (150,100); the next point is (100,100), west, as it was going.
    local at = nil
    for i = 1, #leg.pts / 2 do if math.abs(leg.pts[i * 2 - 1] - 150) < 0.01 and leg.pts[i * 2] == 100 then at = i end end
    eq(at ~= nil, true) near(leg.pts[at * 2 + 1], 100, 0.01) near(leg.pts[at * 2 + 2], 100, 0.01)
    eq(turnsRoundOnlyAtJunctions(leg), true)
    Route.clear() Route.resetUndo()
end)
test("what comes after the road is kept as it was even where a whole recalculation would now give another way", function()
    -- Start on A St (100,50); the road is Main St east; the goal is on A St (100,10). Main St east is 200 and
    -- ends at (300,100). The way on to the goal, back west 200 and 90 up A St (290), beats up B St
    -- and along Back St (100 + 200 + 10 = 310).
    ring(100, 50)
    Route.goTo({ name = "Goal", x = 100, y = 10 })
    local main = Roads.at(200, 100, 10)
    Route.chooseRoad(main, "use", "E", nil, Route.plan.stops[1])
    local old = Route.legs[1]
    near(old.length, 50 + 200 + 290, 1)
    local oldPts = pointsOf(old)
    -- Now A St is dear (four times the cost): a whole recalculation would take the other way (the 90 on A St
    -- costing 360 against 340 for the 100 + 200 round, ending 10 tiles off the road at (100,0), which is
    -- 30 against the 40 of the last 10 on A St): 50 + 200 + 300 = 550, not 540. The way to the road has no
    -- other way than 50 down A St (up and round it is 700 dear), so working out only that way changes nothing.
    local a = Roads.keyOf(Roads.at(100, 50, 10)) a.soft = true
    Route.plan.avoid[1] = a
    local ok, info = Route.recalculateRoadApproach(main)
    eq(ok, true) eq(info.whole, false)
    local leg = Route.legs[1]
    eq(leg ~= old, true, "a new leg")
    near(leg.length, 540, 1, "the way on from the road is kept")
    eq(#leg.pts, #oldPts) eq(sameNumbers(leg.pts, oldPts, 1, #oldPts), true, "every point is as it was")
    -- A whole recalculation of the leg, for the contrast, is the 550 one.
    Route.recalculate(Route.plan.stops[1], false)
    near(Route.legs[1].length, 550, 1)
    Route.clear() Route.resetUndo()
end)
test("a part kept that is now never to be driven is not kept, and a way that cannot be found says so", function()
    ring(50, 100)
    Route.goTo({ name = "Goal", x = 98, y = 0 })
    local goal = Route.plan.stops[1]
    local main, back, b = Roads.at(200, 100, 10), Roads.at(200, 0, 10), Roads.at(300, 50, 10)
    Route.chooseRoad(main, "use", "E", nil, goal) Route.chooseRoad(back, "use", "W", nil, goal)
    -- Back St itself, the road, is kept with what follows it, so a rule against it is not kept for: the whole leg, said.
    Route.plan.avoid[1] = Roads.keyOf(back)
    local ok, info = Route.recalculateRoadApproach(back)
    eq(ok, true) eq(info.whole, true) eq(info.blocked, true)
    Route.plan.avoid = {}
    Route.calculate("test")
    -- Nothing but Main St back west is left to reach Back St by (A St and B St are shut and are not kept parts):
    -- no way, so the whole leg is worked out and says what is wrong with it.
    Route.plan.avoid = { Roads.keyOf(b), Roads.keyOf(Roads.at(100, 50, 10)) }
    local message = "none"
    Route.onEntry = function(_, why) message = why end
    ok, info = Route.recalculateRoadApproach(back)
    Route.onEntry = nil
    eq(ok, true) eq(info.whole, false) eq(message, "no way to the road from where the part before it ends")
    eq(Route.legs[1].direct, true)
    eq(type(Route.legs[1].why), "string")
    Route.clear() Route.resetUndo()
end)
test("the way to a road is offered only where there is one, and refused without a trace where there is nothing to work out", function()
    ring(50, 100)
    Route.goTo({ name = "Goal", x = 98, y = 0 })
    local goal = Route.plan.stops[1]
    local main, back, b = Roads.at(200, 100, 10), Roads.at(200, 0, 10), Roads.at(300, 50, 10)
    local ok, why = Route.roadApproachApplies(main)
    eq(ok, false) eq(why, "no road chosen here")
    Route.chooseRoad(main, "use", "E", nil, goal)
    eq(Route.roadApproachApplies(main), true) eq(Route.roadApproachApplies(back), false)
    -- A road that begins where the one before it ends has no way to it: B St going north from (300,100),
    -- where Main St east ends.
    Route.chooseRoad(b, "use", "N", nil, goal)
    ok, why = Route.roadApproachApplies(b)
    eq(ok, false) eq(why, "starts where the part before it ends")
    local undos, legs = #Route.undo, Route.legs[1]
    ok, why = Route.recalculateRoadApproach(b)
    eq(ok, false) eq(Route.legs[1], legs, "nothing was worked out") eq(#Route.undo, undos, "and nothing to undo")
    -- A road of a stop already reached is not on a leg any more.
    Route.plan.stops[1].done = true
    eq(Route.roadApproachApplies(main), false)
    Route.clear() Route.resetUndo()
end)
test("the time and distance to every stop still to go, each time meaning apart and the stays apart from both", function()
    town2() px, py, now, driving = 100, 10, 0, true
    Route.clear() Route.resetUndo()
    local pace = Route.pace.drive
    Route.pace.drive = 11
    Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
    Route.setRule(Route.plan.stops[1], "dwell", 10)
    -- A St up 10, Back St 200, B St down 10 is 220 tiles in three roads; then 80 more down B St, one road.
    local list = Route.etas(nil, 10)
    eq(#list, 2)
    near(list[1].distance, 220, 1) near(list[2].distance, 300, 1)
    -- 11 tiles a second and three seconds a turn (four turns by the second stop).
    near(list[1].expected, 220 / 11 + 3 * 3, 0.5) near(list[2].expected, 300 / 11 + 4 * 3, 0.5)
    -- At the steady speed of 10 tiles a second: distance over speed, turns not counted.
    near(list[1].steady, 22, 0.1) near(list[2].steady, 30, 0.1)
    eq(list[1].stay, 0) eq(list[2].stay, 600, "ten minutes at the first stop come before the second")
    eq(Route.etas(nil, 1)[1].steady, nil, "no steady speed under two tiles a second")
    -- While following, the first leg is what is left of it.
    near(Route.etas(120, nil)[1].distance, 120, 0.01) near(Route.etas(120, nil)[2].distance, 200, 1)
    Route.pace.drive = pace
    Route.clear() Route.resetUndo()
end)
test("the best leg for a road is the one it costs least to add it to, previewed like any change", function()
    town2() px, py, now, driving = 100, 90, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 100, y = 5 }) Route.addStop({ name = "Two", x = 300, y = 5 }, "last")
    Route.setObjective("short")
    local main = Roads.at(200, 100, 10)
    local got, why = nil, nil
    Route.previewBestVia(main, {}, function(p, w) got, why = p, w end)
    assert(got, tostring(why))
    -- Shortest ways, by hand: on the way to One (85 as it is) the road costs 10 down, the
    -- 200 of it, then 100 up B St, 200 along Back St and 5 down A St: 515, 430 more. On the
    -- way from One to Two (210 as it is): 95 down A St, 200, 95 up B St: 390, 180 more.
    eq(got.stop.name, "Two") eq(got.tried, 2) eq(got.reordered, false)
    near(got.before, 85 + 210, 1) near(got.length, 85 + 390, 1)
    eq(#got.plan.vias, 1) eq(got.plan.vias[1].stop, got.stop.id)
    eq(#Route.plan.vias, 0, "nothing has changed until it is applied")
    eq(names(), "One,Two")
    eq(Route.apply(got), true) eq(Route.plan.vias[1].stop, got.stop.id)
    Route.undoLast() eq(#Route.plan.vias, 0, "one undo takes it back")
    -- The road is a part of the stretch, in a direction: kept as given.
    local part = { x1 = 150, y1 = 100, x2 = 250, y2 = 100 }
    got = nil
    Route.previewBestVia(main, { heading = "E", part = part }, function(p) got = p end)
    eq(got.plan.vias[1].part.x2, 250) eq(got.plan.vias[1].heading, "E")
    -- Changed meanwhile: dropped, never applied over the newer route.
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    got, why = "none", nil
    Route.previewBestVia(main, {}, function(p, w) got, why = p, w end)
    Route.setReturn(true)
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(got, nil) eq(why, "changed")
    -- With the order: the stops are tried in a shorter order (the straight-line heuristic), said so.
    Route.clear() Route.resetUndo() Route.setObjective("short")
    Route.addMany({ { name = "C", x = 300, y = 5 }, { name = "A", x = 100, y = 5 }, { name = "B", x = 200, y = 5 } }, true)
    got = nil
    Route.previewBestVia(main, { reorder = true }, function(p) got = p end)
    assert(got) eq(got.reordered, true) eq(got.tried, 3)
    local order = {}
    for i, s in ipairs(got.plan.stops) do order[i] = s.name end
    eq(table.concat(order, ","), "A,B,C", "the order the heuristic found")
    eq(names(), "C,A,B", "the route itself is as it was")
    Route.clear() Route.resetUndo()
end)
test("a part is chosen from one point to another, in the order they were given, or either way", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    local edge = Roads.at(200, 100, 10)
    eq(Route.choosePart(edge, 150, 100, 250, 100, false), true)
    eq(Route.plan.vias[1].heading, "E") eq(Route.plan.vias[1].part.x1, 150)
    eq(Route.choosePart(edge, 250, 100, 150, 100, false), true)
    eq(Route.plan.vias[1].heading, "W") eq(Route.plan.vias[1].part.x1, 250)
    eq(#Route.plan.vias, 1, "a choice for the stretch replaces the one before")
    eq(Route.choosePart(edge, 150, 100, 250, 100, true), true)
    eq(Route.plan.vias[1].heading, nil, "either way")
    -- Too close to be a part of it: refused, and the choice before stays.
    eq(Route.choosePart(edge, 200, 100, 201, 100, false), false)
    eq(Route.plan.vias[1].part.x1, 150)
    Route.clear() Route.resetUndo()
end)

-- Ways in (Access) ---------------------------------------------------------------------
-- Expected values from the request (only what is seen by looking: open, broken, gone, closed,
-- barricaded; unknown is not "closed"; every way seen, with how many) and the stated encoding
-- (times kept in tenths of an hour, rounded down).
local Access = require "KnoxAtlas/Access"
test("access: what each way in was last seen as, and what the building's value rests on", function()
    Access.reset()
    local id = "100,200,110,210"
    -- A door seen closed on the north edge of (103, 200) and a window barricaded on the west of
    -- (100, 205), at hour 5.
    eq((Access.see(id, { { x = 103, y = 200, z = 0, edge = "N", code = "C" }, { x = 100, y = 205, z = 0, edge = "W", code = "b" } }, 5)), 2)
    local s = Access.summary(id)
    eq(s.value, "closed") eq(s.n, 2) eq(s.shut, 2) eq(s.open, 0) eq(s.codes.C, 1) eq(s.codes.b, 1) near(s.since, 5)
    -- The door again at 7.25 (kept as 7.2): the same way, not a third; "closed" still rests on the
    -- window's look at 5, the earliest of them.
    eq((Access.see(id, { { x = 103, y = 200, z = 0, edge = "N", code = "C" } }, 7.25)), 0, "no state changed")
    s = Access.summary(id)
    eq(s.n, 2) near(s.since, 5) near(s.newest, 7.2) near(s.oldest, 5)
    -- The window broken at 9 (its barricade gone): open, resting on that look.
    eq((Access.see(id, { { x = 100, y = 205, z = 0, edge = "W", code = "s" } }, 9)), 1)
    s = Access.summary(id)
    eq(s.value, "open") eq(s.open, 1) eq(s.shut, 1) near(s.since, 9)
    -- A door whose square is across the west wall, outside the box.
    Access.see(id, { { x = 99, y = 201, z = 0, edge = "W", code = "O" } }, 9)
    local ways = Access.ways(id)
    eq(ways[1].x, 103) eq(ways[1].y, 200) eq(ways[1].edge, "N") eq(ways[2].x, 100) eq(ways[2].y, 205) eq(ways[2].code, "s") eq(ways[3].x, 99) eq(ways[3].y, 201)
    -- Nothing seen: not known, never "closed".
    eq(Access.summary("1,2,3,4"), nil) eq(Access.value("1,2,3,4"), nil)
    -- What is not a way in as coded is not taken, lock states included: they are never kept.
    eq((Access.see(id, { { x = 1, y = 1, z = 0, edge = "N", code = "Q" }, { x = 1, y = 1, z = 0, edge = "E", code = "O" }, { x = 1, y = 1, z = 0, edge = "N", code = "OC" },
        { x = 2, y = 1, z = 0, edge = "N", code = "L" }, { x = 3, y = 1, z = 0, edge = "N", code = "K" }, { x = 4, y = 1, z = 0, edge = "W", code = "l" } }, 10)), 0)
    eq(Access.summary(id).n, 3)
    eq((Access.see("2,2,4,4", { { x = 1, y = 1, z = 0, edge = "N", code = "Q" } }, 10)), 0) eq(Access.summary("2,2,4,4"), nil, "and no empty building is kept")
    Access.reset()
end)
test("access: limits, and what is let go", function()
    Access.reset()
    local ways, most = Access.WAYS, Access.MOST
    Access.WAYS = 3
    local id = "0,0,10,10"
    local function way(x, code) return { x = x, y = 0, z = 0, edge = "N", code = code } end
    Access.see(id, { way(1, "C"), way(2, "C"), way(3, "B") }, 1)
    Access.see(id, { way(4, "c") }, 2)
    local s = Access.summary(id)
    eq(s.n, 3, "a fourth shut one is not kept") eq(s.more, true, "and the building says more were seen")
    eq(s.value, nil, "so every way seen cannot be said to have been closed") eq(Access.value(id), nil)
    Access.see(id, { way(5, "o") }, 3)
    s = Access.summary(id)
    eq(s.n, 3) eq(s.value, "open", "an open one is never lost to the limit") eq(s.codes.o, 1)
    local xs = {}
    for _, w in ipairs(Access.ways(id)) do xs[#xs + 1] = w.x end
    eq(table.concat(xs, ","), "5,2,3", "in place of the shut one seen first (x 1, the first of those seen at hour 1)")
    -- Three open ways and a fourth left out; later the three kept seen closed. The one left out
    -- was last seen open, so this is not "closed" (GPT's review).
    Access.reset()
    Access.see(id, { way(1, "O"), way(2, "X"), way(3, "o") }, 1)
    Access.see(id, { way(4, "g") }, 1)
    Access.see(id, { way(1, "C"), way(2, "C"), way(3, "c") }, 2)
    eq(Access.summary(id).shut, 3) eq(Access.value(id), nil)
    Access.WAYS = ways
    Access.reset()
    Access.MOST = 2
    Access.see("0,0,1,1", { way(0, "C") }, 1) Access.see("10,0,11,1", { way(10, "C") }, 2)
    local _, let = Access.see("20,0,21,1", { way(20, "C") }, 3)
    eq(let, "0,0,1,1", "the building seen longest ago") eq(Access.count, 2) eq(Access.value("0,0,1,1"), nil)
    -- Seen again, a building is the newest: the other one goes next.
    Access.see("10,0,11,1", { way(10, "O") }, 4)
    _, let = Access.see("30,0,31,1", { way(30, "C") }, 5)
    eq(let, "20,0,21,1")
    Access.MOST = most
    Access.reset()
end)
test("access: kept with the world whole, and a damaged row is not taken", function()
    Access.reset()
    Access.see("0,0,10,10", { { x = 5, y = 10, z = 0, edge = "N", code = "O" } }, 4)
    Access.see("1000,0,1010,10:b-1", { { x = 1005, y = 10, z = -1, edge = "W", code = "b" } }, 6.5)
    local rows = Access.rows()
    eq(#rows, 2) eq(rows[1].id, "0,0,10,10", "the one seen first, first")
    eq(Access.dirty, true)
    Access.load(rows)
    eq(Access.dirty, false) eq(Access.count, 2) eq(Access.value("0,0,10,10"), "open") eq(Access.value("1000,0,1010,10:b-1"), "closed")
    near(Access.summary("1000,0,1010,10:b-1").since, 6.5)
    eq(Access.ways("1000,0,1010,10:b-1")[1].z, -1)
    for _, bad in ipairs({ { t = "b", id = "house", w = ";1,1,0NO10" }, { t = "b", id = "0,0,10,10", w = ";1,1,0NQ10" }, { t = "b", id = "0,0,10,10", w = "junk" },
        { t = "b", id = "0,0,10,10", w = ";1,1,0NO10", more = "yes" }, { t = "c", id = "0,0,10,10", w = ";1,1,0NO10" }, { t = "b", id = "0,0,10,10", w = "" },
        { t = "b", id = "0,0,10,10", w = ";1,1,0NO10;2,2" }, { t = "b", id = "0,0,10,10", w = ";1,1,0NK10" } }) do
        eq(Access.accept(bad), nil, tostring(bad.id) .. " " .. tostring(bad.w))
    end
    eq(Access.accept({ t = "b", id = "0,0,10,10", w = ";1,1,0NO10;-1,3,1WX0", more = true }) ~= nil, true)
    eq(Access.accept({ t = "b", id = "0,0,10,10", w = ";1,1,0NO10", at = 1.5 }), nil, "a time is whole tenths")
    -- A row without its time has it from its ways.
    Access.load({ { t = "b", id = "5,5,9,9", w = ";1,1,0NO10;2,1,0NC25" } })
    eq(Access.at["5,5,9,9"], 25)
    -- More rows than may be kept (a lower limit): those seen longest ago go.
    local most = Access.MOST
    Access.MOST = 1
    Access.load(rows)
    eq(Access.count, 1) eq(Access.value("0,0,10,10"), nil) eq(Access.value("1000,0,1010,10:b-1"), "closed")
    Access.MOST = most
    Access.reset()
    eq(Access.count, 0) eq(Access.value("1000,0,1010,10:b-1"), nil)
end)
test("access: the building let go is always the one seen longest ago, and finding it does not look at every one kept", function()
    local most = Access.MOST
    local function way(x) return { x = x, y = 0, z = 0, edge = "N", code = "C" } end
    -- Work counted by the Lua machine itself: instructions, in tens.
    local function cost(n)
        Access.reset()
        Access.MOST = n
        for i = 1, n do Access.see(tostring(i * 10) .. ",0," .. tostring(i * 10 + 5) .. ",5", { way(i * 10) }, i) end
        local count = 0
        debug.sethook(function() count = count + 1 end, "", 10)
        local _, let = Access.see("99990,0,99995,5", { way(99990) }, n + 1)
        debug.sethook()
        eq(let, "10,0,15,5", "the first seen goes")
        return count
    end
    local small, large = cost(20), cost(2000)
    -- A hundred times as many kept: a scan of them all would cost about a hundred times as much.
    assert(large < 3 * small, "with 2000 kept " .. large .. "0 instructions, with 20 " .. small .. "0")
    -- Against the rule worked out by hand at every step: seen again, seen anew past the limit, and
    -- loaded, the one let go is the earliest seen (then the smallest id), whatever came before.
    Access.reset()
    Access.MOST = 50
    math.randomseed(11)
    local at, now = {}, 0
    for step = 1, 2000 do
        if step % 7 == 0 then now = now + 1 end
        local k = math.random(1, 120)
        local id = tostring(k * 10) .. ",0," .. tostring(k * 10 + 5) .. ",5"
        local want = nil
        if not at[id] and Access.count >= Access.MOST then
            for other, t in pairs(at) do
                local w = want and at[want]
                if not want or t < w or (t == w and other < want) then want = other end
            end
        end
        local _, let = Access.see(id, { way(k * 10) }, now)
        eq(let, want, "step " .. step)
        if let then at[let] = nil end
        at[id] = math.max(at[id] or 0, math.floor(now * 10))
    end
    eq(Access.count, 50)
    -- Read back, then past a lower limit: the earliest go first, as before.
    local rows = Access.rows()
    Access.MOST = 10
    Access.load(rows)
    local left = {}
    for id in pairs(Access.byId) do left[#left + 1] = id end
    eq(#left, 10)
    table.sort(rows, function(a, b) if a.at ~= b.at then return a.at > b.at end return a.id > b.id end)
    for i = 1, 10 do eq(Access.byId[rows[i].id] ~= nil, true, "one of the ten seen last: " .. rows[i].id) end
    Access.MOST = most
    Access.reset()
end)
test("buildings near a point are found a bounded number of the map's grid entries a step, the same ones as in one go", function()
    local savedB, savedC = World.buildings, World.cells
    -- 900 small buildings 10 tiles apart in a 300 by 300 square: nine cells of 100 tiles.
    local list, cells = {}, {}
    for i = 0, 29 do
        for j = 0, 29 do
            local b = { index = #list + 1, id = "b" .. i .. "," .. j, x = i * 10, y = j * 10, x2 = i * 10 + 4, y2 = j * 10 + 4 }
            list[#list + 1] = b
            local key = math.floor(b.x / 100) .. "," .. math.floor(b.y / 100)
            cells[key] = cells[key] or {}
            table.insert(cells[key], b.index)
        end
    end
    -- Every read of a building counted.
    local reads = 0
    World.cells = cells
    World.buildings = setmetatable({}, { __index = function(_, k) reads = reads + 1 return list[k] end })
    local got = {}
    local step = World.nearJob(150, 150, 60, 25, function(b, d) got[#got + 1] = b.id .. "=" .. d end)
    local most, steps = 0, 0
    repeat
        reads = 0
        local done = step()
        steps = steps + 1
        if reads > most then most = reads end
    until done
    eq(most <= 25, true, "a step read " .. most) eq(steps > 4, true, "in several steps: " .. steps)
    -- By hand: a box within 60 tiles of (150, 150), as the distance from the point to the box.
    local want = {}
    for _, b in ipairs(list) do
        local dx, dy = math.max(b.x - 150, 0, 150 - b.x2), math.max(b.y - 150, 0, 150 - b.y2)
        local d = math.sqrt(dx * dx + dy * dy)
        if d <= 60 then want[#want + 1] = b.id .. "=" .. d end
    end
    table.sort(got) table.sort(want)
    eq(#got, #want) eq(table.concat(got, ";"), table.concat(want, ";"))
    local near = World.near(150, 150, 60)
    eq(#near, #want) eq(near[1].d, 0, "nearest first") eq(near[#near].d <= 60, true)
    World.buildings, World.cells = savedB, savedC
end)

-- Zombies the player saw (NAV-05) ----------------------------------------------------------------------
local Sightings = require "KnoxAtlas/Sightings"
test("frames of one encounter are one observation; a later encounter replaces it; places never seen are not known", function()
    Sightings.reset()
    -- Three zombies at once in one 32-tile square (cell 3,3 holds x and y from 96 to 127).
    eq(Sightings.see({ 100, 100, 110, 100, 120, 110 }, 10), 1) eq(Sightings.count, 1)
    -- The next quarter second, two of them still in sight: the same encounter, nothing new.
    eq(Sightings.see({ 100, 100, 110, 100 }, 10.05), 0) eq(Sightings.cells[3 * 100000 + 3].n, 3)
    -- Two more come into sight: the most seen at once counts, not the sum of the frames.
    eq(Sightings.see({ 100, 100, 110, 100, 120, 110, 121, 111, 122, 112 }, 10.1), 1) eq(Sightings.cells[3 * 100000 + 3].n, 5)
    -- Another square is another area.
    Sightings.see({ 500, 500 }, 10.1) eq(Sightings.count, 2)
    -- An hour later, one zombie: a new encounter (more than the quarter hour gap), the latest evidence.
    Sightings.see({ 100, 100 }, 11.2)
    eq(Sightings.cells[3 * 100000 + 3].n, 1) eq(Sightings.cells[3 * 100000 + 3].at, 11.2) eq(Sightings.count, 2)
    -- Where nothing was seen there is nothing: nil, not zero.
    eq(Sightings.risk(2000, 2000, 11.2, 48), nil)
    -- A hundred zombies are no more than 99 counted (a corrupt count cannot grow).
    local many = {}
    for i = 1, 200 do many[i] = 700 end
    Sightings.see(many, 12) eq(Sightings.cells[21 * 100000 + 21].n, 99)
    Sightings.reset()
end)
test("what was seen counts less as it ages, as exp(-age / life), and is let go once it counts for almost nothing", function()
    Sightings.reset()
    Sightings.see({ 100, 100, 110, 100, 120, 110 }, 100)
    -- Three at once is half of the six that count as certain; at once, no ageing.
    near(Sightings.risk(100, 100, 100, 48), 0.5, 1e-9)
    -- After one life, 1/e of that: 0.5 * 0.36788.
    near(Sightings.risk(100, 100, 148, 48), 0.5 * math.exp(-1), 1e-9)
    -- Six at once are certain danger, and never more than 1.
    Sightings.see({ 300, 300, 301, 300, 302, 300, 303, 300, 304, 300, 305, 300, 306, 300 }, 100)
    near(Sightings.risk(300, 300, 100, 48), 1, 1e-9)
    -- A longer life, slower ageing.
    near(Sightings.risk(100, 100, 148, 96), 0.5 * math.exp(-0.5), 1e-9)
    -- Counted: both still count after a day; pruned past 48 * ln 20 = 143.8 hours (weight under 0.05).
    local n, newest = Sightings.summary(124, 48) eq(n, 2) near(newest, 24, 1e-9)
    eq(Sightings.prune(200, 48), 0, "a hundred hours on, a sighting still counts for an eighth")
    eq(Sightings.prune(250, 48), 2) eq(Sightings.count, 0)
    n, newest = Sightings.summary(250, 48) eq(n, 0) eq(newest, nil)
    -- A clock that went back: the sighting is as fresh as now, never worth more than it was.
    Sightings.see({ 100, 100 }, 100)
    near(Sightings.risk(100, 100, 50, 48), 1 / 6, 1e-9)
    Sightings.reset()
end)
test("sightings are bounded: past the most kept the one seen longest ago is let go", function()
    Sightings.reset()
    local most = Sightings.MOST
    Sightings.MOST = 3
    for i = 1, 5 do Sightings.see({ i * 100, 0 }, i) end
    eq(Sightings.count, 3)
    local at = {}
    for _, c in pairs(Sightings.cells) do at[#at + 1] = c.at end
    table.sort(at)
    eq(table.concat(at, ","), "3,4,5", "the two seen first were let go")
    -- Loading more than the limit keeps the newest.
    local rows = Sightings.rows()
    rows[#rows + 1] = { t = "cell", cx = 50, cy = 50, n = 2, at = 9, from = 9 }
    Sightings.load(rows)
    eq(Sightings.count, 3) eq(Sightings.cells[50 * 100000 + 50] ~= nil, true) eq(Sightings.cells[9 * 100000], nil, "the oldest of those kept (x 300) went")
    Sightings.MOST = most
    Sightings.reset()
end)
test("sightings survive a save and load, and a damaged row is refused rather than guessed at", function()
    Sightings.reset()
    Sightings.see({ 100, 100, 101, 100 }, 7.5) Sightings.see({ 900, 40 }, 8)
    local rows = Json.decode(Json.encode(Sightings.rows()))
    Sightings.reset()
    Sightings.load(rows)
    eq(Sightings.count, 2) eq(Sightings.cells[3 * 100000 + 3].n, 2) eq(Sightings.cells[3 * 100000 + 3].at, 7.5)
    eq(Sightings.dirty, false, "what was just read is not to be written again")
    local good = { t = "cell", cx = 3, cy = 3, n = 2, at = 7.5, from = 7 }
    eq(Sightings.accept(good), good)
    for _, bad in ipairs({ { n = 0 }, { n = 100 }, { n = 1.5 }, { cx = -1 }, { cx = 1.5 }, { cy = "a" }, { at = 1 / 0 }, { at = 0 / 0 }, { from = 8 }, { t = "other" } }) do
        local row = { t = good.t, cx = good.cx, cy = good.cy, n = good.n, at = good.at, from = good.from }
        for k, v in pairs(bad) do row[k] = v end
        eq(Sightings.accept(row), nil)
    end
    Sightings.reset()
end)
test("the quiet route goes by the map's danger and by what was seen, as two layers; a sighting moves the route, switching them off moves it back", function()
    town2() px, py, now, driving = 100, 60, 0, true
    Route.clear() Route.resetUndo()
    local env = { risk = Route.env.risk, sightings = Route.env.sightings, priorOn = Route.env.priorOn }
    Sightings.reset()
    local on = true
    Route.env.risk = function() return 0.1 end
    Route.env.priorOn = function() return on end
    Route.env.sightings = function()
        if Sightings.count == 0 then return nil end
        return function(x, y) return Sightings.risk(x, y, 100, 48) end, "s" .. Sightings.version
    end
    local function streets()
        local out = {}
        for _, r in ipairs(Route.legs[1].roads) do out[#out + 1] = r.street.name end
        return table.concat(out, ",")
    end
    Route.goTo({ name = "Goal", x = 300, y = 60 })
    Route.setObjective("quiet")
    -- The map says 0.1 everywhere: the shorter way, Main St (40 + 200 + 40 against 60 + 200 + 60).
    eq(streets(), "A St,Main St,B St")
    -- Six zombies seen at once in the squares that two of the four points along Main St fall in
    -- (x 166.7 is in the square 160-192, x 233.3 in 224-256, both at y 100): half of Main St's
    -- points are certain danger. Its risk goes from 0.1 to 1 - 0.9 * 0.5 = 0.55: 860 for the
    -- stretch, against 320 for Back St. Back St wins whatever the rest costs.
    local six = {}
    for i = 1, 6 do six[#six + 1], six[#six + 2] = 170, 100 end
    for i = 1, 6 do six[#six + 1], six[#six + 2] = 240, 100 end
    Sightings.see(six, 100)
    Route.calculate("sighted")
    eq(streets(), "A St,Back St,B St", "the route is worked out again from the new evidence")
    -- The layers are separate: the map's own danger switched off leaves the sightings alone.
    on = false
    Route.calculate("map off")
    eq(streets(), "A St,Back St,B St", "the sightings alone still send it round")
    -- Sightings not used (the setting off, nothing to go by): the map's danger alone, as before.
    local saved = Route.env.sightings
    Route.env.sightings = function() return nil end
    on = true
    Route.calculate("sightings off")
    eq(streets(), "A St,Main St,B St", "without the evidence the shorter way")
    -- Both off: nothing to go by, so the shortest way (never a made-up danger).
    on = false
    Route.calculate("both off")
    eq(streets(), "A St,Main St,B St")
    -- Evidence aged away counts for nothing: the route is back on Main St.
    on = true
    Route.env.sightings = function()
        return function(x, y) return Sightings.risk(x, y, 100 + 48 * 6, 48) end, "aged"
    end
    Route.calculate("aged")
    eq(streets(), "A St,Main St,B St")
    Route.env.sightings = saved
    Route.env.risk, Route.env.sightings, Route.env.priorOn = env.risk, env.sightings, env.priorOn
    Sightings.reset()
    Route.setObjective("fast")
    Route.clear() Route.resetUndo()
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
    Memory.observe(seen({}, 1, { key = "k2" }), true) eq(Memory.progress(b), "partial", "counted with part of it not loaded")
    Memory.markBuilding("b1", "whole", true) eq(Memory.progress(b), "done")
    Memory.forget(Memory.find("k2", 10, 10)) eq(Memory.progress(b), "partial")
    eq(#Memory.inBuilding(b), 1)
    Memory.markBuilding("b1", "done", true) eq(Memory.progress(b), "marked", "the player's word is told apart")
end)
test("a container that is gone stops counting and being offered, until it is seen again", function()
    Memory.reset() local b = { id = "b1", x = 0, y = 0, x2 = 20, y2 = 20 }
    Memory.markBuilding("b1", "known", 1) Memory.markBuilding("b1", "whole", true)
    local record = Memory.observe(seen({ Axe = 1 }, 1), true) eq(Memory.progress(b), "done")
    Memory.setGone(record) Memory.setGone(record)
    eq(Memory.buildings.b1.seen, 0) eq(#Memory.holding({ "Axe" }, 0, 0), 0) eq(Memory.progress(b), nil)
    files = {} Store.open(1) Memory.save() Memory.load()
    eq(Memory.buildings.b1.seen, 0, "still gone after a restart") eq(#Memory.holding({ "Axe" }, 0, 0), 0)
    Memory.observe(seen({ Axe = 2 }, 5), true) eq(Memory.buildings.b1.seen, 1) eq(Memory.holding({ "Axe" }, 0, 0)[1].count, 2)
end)
test("a different container where a gone one stood does not inherit its history", function()
    -- Expected by hand from MEM-05: a coordinate and a type are not an identity; what was seen to leave is not what stands there now.
    Memory.reset() local b = { id = "b1", x = 0, y = 0, x2 = 20, y2 = 20 }
    local first = Memory.observe(seen({ Axe = 1 }, 1), true)
    Memory.setFlag(first, "mine", true) Memory.setFlag(first, "note", "good stuff")
    Memory.setGone(first)
    local record, change, old = Memory.observe(seen({ Axe = 1 }, 50), true)
    eq(change, nil, "no change is made up against the one that left") eq(old, nil, "nothing to compare with")
    eq(record.first, 50) eq(record.mine, nil) eq(record.note, nil)
    assert(Memory.find("10,10,0:crate:0", 10, 10) == record, "the slot is the new one's")
    local aside = Memory.find("10,10,0:crate:0~1", 10, 10)
    assert(aside == first and aside.gone and aside.note == "good stuff" and aside.mine and aside.first == 1, "what the player wrote is kept, set aside")
    eq(Memory.total, 2) eq(Memory.buildings.b1.seen, 1) eq(#Memory.holding({ "Axe" }, 0, 0), 1)
    files = {} Store.open(1) Memory.save() Memory.load()
    eq(Memory.total, 2) eq(Memory.find("10,10,0:crate:0~1", 10, 10).note, "good stuff") eq(Memory.find("10,10,0:crate:0", 10, 10).first, 50)
    eq(Memory.buildings.b1.seen, 1, "recounted: only the live one")
    -- Another one at the same place later takes the next free name.
    Memory.setGone(Memory.find("10,10,0:crate:0", 10, 10))
    Memory.observe(seen({}, 90), true) assert(Memory.find("10,10,0:crate:0~2", 10, 10))
end)
test("a piece of furniture put down again keeps who it is, not what it held", function()
    -- The game empties a container before it can be picked up and a placed one starts empty (ISMoveableSpriteProps, IsoObject:isObjectNoContainerOrEmpty).
    Memory.reset() local token = {}
    local r = Memory.observe(seen({ Axe = 2 }, 1), true)
    Memory.setFlag(r, "mine", true) Memory.setFlag(r, "note", "good stuff")
    eq(Memory.lift(token, { { type = "crate", record = r } }), true)
    eq(r.gone, true) eq(Memory.buildings.b1.seen, 0) eq(#Memory.holding({ "Axe" }, 0, 0), 0)
    local at = seen({}, 100, { key = "50,50,0:crate:0", x = 50, y = 50 })
    local out = Memory.lower(token, { at })
    local n = out[1]
    eq(n.first, 1) eq(n.mine, true) eq(n.note, "good stuff") eq(n.playerMade, true) eq(n.count, 0) eq(n.change, nil) eq(n.at, 100)
    eq(Memory.find("10,10,0:crate:0", 10, 10), nil, "its old record went with it")
    eq(Memory.total, 1) eq(Memory.buildings.b1.seen, 1) eq(Memory.carried[token], nil)
    -- Put down on its own square (turned round): the same record, in place.
    local t2 = {}
    Memory.lift(t2, { { type = "crate", record = n } })
    out = Memory.lower(t2, { seen({}, 120, { key = "50,50,0:crate:0", x = 50, y = 50 }) })
    eq(out[1].first, 1) eq(out[1].mine, true) eq(Memory.total, 1) eq(Memory.buildings.b1.seen, 1)
    assert(Memory.find("50,50,0:crate:0", 50, 50) == out[1])
end)
test("a piece that was not lifted here starts fresh, and what held its slot is set aside", function()
    Memory.reset()
    local stale = Memory.observe(seen({ Axe = 3 }, 1), true)
    Memory.setFlag(stale, "note", "old")
    local out = Memory.lower({}, { seen({}, 60) })
    local n = out[1]
    eq(n.first, 60) eq(n.note, nil) eq(n.playerMade, true) eq(n.change, nil)
    assert(stale.gone and stale.key == "10,10,0:crate:0~1" and stale.note == "old" and stale.first == 1)
    eq(#Memory.holding({ "Axe" }, 0, 0), 0, "nothing of the old one is offered") eq(Memory.total, 2) eq(Memory.buildings.b1.seen, 1)
    eq(Memory.lower(nil, { seen({}, 61, { key = "20,20,0:crate:0", x = 20, y = 20 }) })[1].first, 61)
end)
test("containers of a piece are paired only where the pairing is certain", function()
    Memory.reset()
    local a = Memory.observe(seen({ Axe = 1 }, 1, { key = "1,1,0:fridge:0", type = "fridge", x = 1, y = 1 }), true)
    local c = Memory.observe(seen({ Axe = 1 }, 2, { key = "1,1,0:freezer:0", type = "freezer", x = 1, y = 1 }), true)
    local t = {}
    Memory.lift(t, { { type = "fridge", record = a }, { type = "freezer", record = c } })
    -- Put down with the containers in the other order: types pair, positions do not matter.
    local out = Memory.lower(t, { seen({}, 9, { key = "5,5,0:freezer:0", type = "freezer", x = 5, y = 5 }), seen({}, 9, { key = "5,5,0:fridge:0", type = "fridge", x = 5, y = 5 }) })
    eq(out[1].first, 2) eq(out[2].first, 1)
    -- Two crates lifted, put down as three or one: not known which is which.
    Memory.reset()
    local r1 = Memory.observe(seen({}, 1, { key = "1,1,0:crate:0", x = 1, y = 1 }), true)
    local r2 = Memory.observe(seen({}, 2, { key = "1,1,0:crate:1", x = 1, y = 1 }), true)
    t = {} Memory.lift(t, { { type = "crate", record = r1 }, { type = "crate", record = r2 } })
    out = Memory.lower(t, { seen({}, 9, { key = "7,7,0:crate:0", x = 7, y = 7 }) })
    eq(out[1].first, 9, "one put down of two lifted") assert(r1.gone and r2.gone)
    -- Two of the same type pair in order.
    Memory.reset()
    r1 = Memory.observe(seen({}, 1, { key = "1,1,0:crate:0", x = 1, y = 1 }), true)
    r2 = Memory.observe(seen({}, 2, { key = "1,1,0:crate:1", x = 1, y = 1 }), true)
    t = {} Memory.lift(t, { { type = "crate", record = r1 }, { type = "crate", record = r2 } })
    out = Memory.lower(t, { seen({}, 9, { key = "7,7,0:crate:0", x = 7, y = 7 }), seen({}, 9, { key = "7,7,0:crate:1", x = 7, y = 7 }) })
    eq(out[1].first, 1) eq(out[2].first, 2)
    -- A container never seen has no history to take; the one seen still does.
    Memory.reset()
    r2 = Memory.observe(seen({}, 2, { key = "1,1,0:crate:1", x = 1, y = 1 }), true)
    t = {} Memory.lift(t, { { type = "crate", record = nil }, { type = "crate", record = r2 } })
    out = Memory.lower(t, { seen({}, 9, { key = "7,7,0:crate:0", x = 7, y = 7 }), seen({}, 9, { key = "7,7,0:crate:1", x = 7, y = 7 }) })
    eq(out[1].first, 9) eq(out[2].first, 2)
    Memory.reset() eq(Memory.lift({}, { { type = "crate" } }), false, "nothing remembered, nothing carried") eq(#Memory.carriedOrder, 0)
end)
test("only the latest pieces carried are followed", function()
    Memory.reset() local limit = Memory.CARRIED
    Memory.CARRIED = 2
    local tokens = { {}, {}, {} }
    for i, t in ipairs(tokens) do
        local r = Memory.observe(seen({}, i, { key = i .. ",1,0:crate:0", x = i, y = 1 }), true)
        Memory.lift(t, { { type = "crate", record = r } })
    end
    Memory.CARRIED = limit
    eq(#Memory.carriedOrder, 2) eq(Memory.carried[tokens[1]], nil)
    eq(Memory.lower(tokens[1], { seen({}, 9, { key = "9,9,0:crate:0", x = 9, y = 9 }) })[1].first, 9, "forgotten: new")
    eq(Memory.lower(tokens[3], { seen({}, 9, { key = "8,8,0:crate:0", x = 8, y = 8 }) })[1].first, 3, "still carried: followed")
end)
test("what a saved record says about who made it is checked field by field", function()
    files = {} Store.open(1) local dir = "KnoxAtlas/" .. Store.world .. "/"
    files[dir .. "cells.txt"] = '{"cell":"0_0"}\n#end'
    files[dir .. "seen-0_0.txt"] = '{"at":12,"count":0,"key":"10,10,0:crate:0","items":{},"type":"crate","x":10,"y":10,"z":0,"playerMade":"yes","note":"kept"}\n'
        .. '{"at":12,"count":0,"key":"11,10,0:crate:0","items":{},"type":"crate","x":11,"y":10,"z":0,"playerMade":true}\n#end'
    Memory.load()
    eq(Memory.total, 2) eq(Memory.find("10,10,0:crate:0", 10, 10).playerMade, nil) eq(Memory.find("10,10,0:crate:0", 10, 10).note, "kept", "the rest of the row stays")
    eq(Memory.find("11,10,0:crate:0", 11, 10).playerMade, true)
    -- Once known, it stays known on the next look.
    local r = Memory.observe(seen({}, 20, { key = "11,10,0:crate:0", x = 11, y = 10 }), true) eq(r.playerMade, true)
end)
-- Watch: the hooks on the game's own functions, with stand-ins for the game's objects. These check that the wiring does what
-- it was written to (follows the same Moveable, passes results through, waits for arrival); that the game behaves as the
-- stand-ins do was read from its code, not run (docs/developing.md).
do
    -- Loading Watch loads Snap, which gives the log a snapshot of the game's windows: not wanted by what follows.
    local snapshot = Log.snapshot
    local Watch = require "KnoxAtlas/Watch"
    local now, client = 1000, false
    local saved = { getTimestampMs = getTimestampMs, isClient = isClient, getGameTime = getGameTime, instanceof = instanceof,
        ISMoveableSpriteProps = ISMoveableSpriteProps, ISInventoryPane = ISInventoryPane }
    local function java(list, size) return { size = function() return #list end, get = function(_, i) return list[i + 1] end, isEmpty = function() return #list == 0 end } end
    local function square(x, y) local sq = { objects = {} }
        sq.getX, sq.getY, sq.getZ = function() return x end, function() return y end, function() return 0 end
        sq.getObjects = function() return java(sq.objects) end
        sq.getRoom, sq.getBuilding = function() return nil end, function() return nil end
        return sq end
    local function item(kind) return { getFullType = function() return kind end } end
    -- A piece of furniture with containers of the given types on a square.
    local function piece(sq, types, held)
        local o = { classes = { IsoObject = true }, containers = {} }
        o.getContainerCount = function() return #o.containers end
        o.getContainerByIndex = function(_, i) return o.containers[i + 1] end
        o.getSquare = function() return sq end
        for i, kind in ipairs(types) do
            local c = { list = {}, kind = kind }
            for _, it in ipairs(held and held[i] or {}) do c.list[#c.list + 1] = it end
            c.getType = function() return kind end
            c.getParent = function() return o end
            c.getContainingItem, c.getVehiclePart = function() return nil end, function() return nil end
            c.getItems = function() return java(c.list) end
            c.contains = function(_, it) for _, x in ipairs(c.list) do if x == it then return true end end return false end
            c.isExplored, c.isHasBeenLooted, c.getCustomName = function() return true end, function() return false end, function() return nil end
            c.getContentsWeight, c.getCapacity, c.getSourceGrid = function() return 0 end, function() return 50 end, function() return nil end
            o.containers[i] = c
        end
        table.insert(sq.objects, o)
        return o
    end
    local function leave(o) for i, x in ipairs(o.getSquare().objects) do if x == o then table.remove(o.getSquare().objects, i) break end end end
    getTimestampMs, isClient = function() return now end, function() return client end
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    instanceof = function(o, cls) return type(o) == "table" and o.classes ~= nil and o.classes[cls] == true end
    local player = { classes = { IsoPlayer = true }, isLocalPlayer = function() return true end }
    local other = { classes = { IsoPlayer = true }, isLocalPlayer = function() return false end }

    test("a piece picked up and put down by the player is followed, results passed through", function()
        Memory.reset() Watch.reset() Watch.moveHooked = false
        local made, placed = item("Moveables.Wardrobe"), nil
        local calls = {}
        -- Stand-ins for what ISMoveableSpriteProps does: the object leaves (event first), an item is made; put down: an object is made.
        ISMoveableSpriteProps = {
            pickUpMoveableInternal = function(self, character, sq, object, sprInstance, spriteName, createItem, rotating)
                calls[#calls + 1] = { createItem, rotating }
                Watch.removed(object) leave(object) return made
            end,
            placeMoveableInternal = function(self, character, sq, it, spriteName) return placed end,
        }
        Watch.installMoves()
        local sq1, sq2 = square(10, 10), square(50, 50)
        local old = piece(sq1, { "wardrobe" })
        local r = Memory.observe({ key = "10,10,0:wardrobe:0", x = 10, y = 10, z = 0, type = "wardrobe", items = {}, count = 0, at = 1 }, true)
        Memory.setFlag(r, "note", "mine")
        local got = ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sq1, old, nil, "sprite", true, false)
        assert(got == made, "the game's result is passed on") eq(calls[1][1], true) eq(calls[1][2], false)
        eq(r.gone, true) assert(Memory.carried[made])
        placed = piece(sq2, { "wardrobe" })
        assert(ISMoveableSpriteProps.placeMoveableInternal({}, player, sq2, made, "sprite") == placed, "the placed object is passed on")
        local n = Memory.find("50,50,0:wardrobe:0", 50, 50)
        assert(n, "a record at the new place") eq(n.first, 1) eq(n.note, "mine") eq(n.playerMade, true) eq(n.count, 0) eq(n.at, 100)
        eq(Memory.find("10,10,0:wardrobe:0", 10, 10), nil) eq(Memory.carried[made], nil)
        -- Hooking twice does not stack.
        local again = ISMoveableSpriteProps.pickUpMoveableInternal Watch.installMoves() assert(again == ISMoveableSpriteProps.pickUpMoveableInternal)
    end)
    test("a piece not lifted by the player, or lifted as a child sprite, is not followed", function()
        Memory.reset() Watch.reset() Watch.moveHooked = false
        local made, placed = item("Moveables.Wardrobe"), nil
        ISMoveableSpriteProps = { pickUpMoveableInternal = function() return made end, placeMoveableInternal = function() return placed end }
        Watch.installMoves()
        local sq1 = square(10, 10)
        local old = piece(sq1, { "wardrobe" })
        Memory.observe({ key = "10,10,0:wardrobe:0", x = 10, y = 10, z = 0, type = "wardrobe", items = {}, count = 0, at = 1 }, true)
        ISMoveableSpriteProps.pickUpMoveableInternal({}, other, sq1, old, nil, "s", true, false)
        ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sq1, old, {}, "s", true, false)
        eq(Memory.carried[made], nil) eq(Memory.find("10,10,0:wardrobe:0", 10, 10).gone, nil, "a poster taken off does not move the furniture")
        -- Put down by someone else: nothing is made of it here.
        placed = piece(square(5, 5), { "wardrobe" })
        ISMoveableSpriteProps.placeMoveableInternal({}, other, placed:getSquare(), made, "s")
        eq(Memory.find("5,5,0:wardrobe:0", 5, 5), nil)
    end)
    test("a piece rotated where the game puts down another like it carried: each keeps its own history", function()
        Memory.reset() Watch.reset() Watch.moveHooked = false
        local itemA, itemB, made, placed = item("Moveables.Crate"), item("Moveables.Crate"), nil, nil
        ISMoveableSpriteProps = {
            pickUpMoveableInternal = function(self, character, sq, object) Watch.removed(object) leave(object) return made end,
            placeMoveableInternal = function() return placed end,
        }
        Watch.installMoves()
        -- B is carried, with its note.
        local sqB, sqA, sq3 = square(20, 20), square(10, 10), square(30, 30)
        local b = piece(sqB, { "crate" })
        Memory.setFlag(Memory.observe({ key = "20,20,0:crate:0", x = 20, y = 20, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true), "note", "B")
        made = itemB
        ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sqB, b, nil, "s", true, false)
        -- A is rotated: picked up (rotating), and the game puts down the first crate it finds: B's item.
        local a = piece(sqA, { "crate" })
        Memory.setFlag(Memory.observe({ key = "10,10,0:crate:0", x = 10, y = 10, z = 0, type = "crate", items = {}, count = 0, at = 2 }, true), "note", "A")
        made = itemA
        ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sqA, a, nil, "s", true, true)
        placed = piece(sqA, { "crate" })
        ISMoveableSpriteProps.placeMoveableInternal({}, player, sqA, itemB, "s")
        local here = Memory.find("10,10,0:crate:0", 10, 10)
        assert(here, "the rotated crate is remembered") eq(here.note, "A", "the rotated crate keeps its own note") eq(here.first, 2)
        -- The crate still carried (the game's item A now) is B, and goes down with B's history.
        placed = piece(sq3, { "crate" })
        ISMoveableSpriteProps.placeMoveableInternal({}, player, sq3, itemA, "s")
        local there = Memory.find("30,30,0:crate:0", 30, 30)
        assert(there) eq(there.note, "B") eq(there.first, 1)
    end)
    test("split screen: each player's loot window is followed apart, each look its own visit", function()
        Memory.reset() Watch.reset()
        local savedLoot = getPlayerLoot
        local a, b = piece(square(60, 60), { "crate" }), piece(square(70, 70), { "fridge" })
        local shown = { [0] = a.containers[1], [1] = b.containers[1] }
        getPlayerLoot = function(n) return { isReallyVisible = function() return true end, isCollapsed = false, inventoryPane = { inventory = shown[n] } } end
        local function local_(n) return { classes = { IsoPlayer = true }, isLocalPlayer = function() return true end, getPlayerNum = function() return n end,
            isDead = function() return false end, isAsleep = function() return false end } end
        local p0, p1 = local_(0), local_(1)
        Watch.tick(p0) Watch.tick(p1)
        eq(Watch.visits[0].key, "60,60,0:crate:0") eq(Watch.visits[1].key, "70,70,0:fridge:0", "player 2's look is a visit of its own")
        eq(Watch.visit.key, "60,60,0:crate:0", "Watch.visit stays player 1's")
        -- Player 2 closes their window: only their visit ends.
        shown[1] = nil
        Watch.tick(p1)
        eq(Watch.visits[1], nil) eq(Watch.visits[0].key, "60,60,0:crate:0")
        getPlayerLoot = savedLoot
    end)
    test("a rotation whose put down did not happen is not taken for part of a later put down", function()
        Memory.reset() Watch.reset() Watch.moveHooked = false Watch.rotating = {}
        local itemA, itemB, made, placed = item("Moveables.Crate"), item("Moveables.Crate"), nil, nil
        ISMoveableSpriteProps = {
            pickUpMoveableInternal = function(self, character, sq, object) Watch.removed(object) leave(object) return made end,
            placeMoveableInternal = function() return placed end,
        }
        Watch.installMoves()
        local sqA, sqB, sq3 = square(10, 10), square(20, 20), square(30, 30)
        local b = piece(sqB, { "crate" })
        Memory.setFlag(Memory.observe({ key = "20,20,0:crate:0", x = 20, y = 20, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true), "note", "B")
        made = itemB
        ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sqB, b, nil, "s", true, false)
        local a = piece(sqA, { "crate" })
        Memory.setFlag(Memory.observe({ key = "10,10,0:crate:0", x = 10, y = 10, z = 0, type = "crate", items = {}, count = 0, at = 2 }, true), "note", "A")
        made = itemA
        ISMoveableSpriteProps.pickUpMoveableInternal({}, player, sqA, a, nil, "s", true, true)
        -- The game could not put it down (nothing placed).
        placed = nil
        ISMoveableSpriteProps.placeMoveableInternal({}, player, sqA, itemA, "s")
        -- Later, B is put down somewhere else: it is B, with B's history.
        placed = piece(sq3, { "crate" })
        ISMoveableSpriteProps.placeMoveableInternal({}, player, sq3, itemB, "s")
        local there = Memory.find("30,30,0:crate:0", 30, 30)
        assert(there) eq(there.note, "B") eq(there.first, 1)
    end)
    test("an object leaving its square sets what is remembered of its containers gone", function()
        Memory.reset() Watch.reset()
        local sq = square(3, 4)
        local o = piece(sq, { "crate", "crate" })
        Memory.observe({ key = "3,4,0:crate:0", x = 3, y = 4, z = 0, type = "crate", items = { Axe = 1 }, count = 1, at = 1 }, true)
        Memory.observe({ key = "3,4,0:crate:1", x = 3, y = 4, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
        Watch.removed(o) Watch.removed(o)
        eq(Memory.find("3,4,0:crate:0", 3, 4).gone, true) eq(Memory.find("3,4,0:crate:1", 3, 4).gone, true)
        Watch.removed({ classes = {} }) Watch.removed(piece(square(9, 9), { "crate" }))
        -- A new one on the same square is a new container.
        local r = Memory.observe({ key = "3,4,0:crate:0", x = 3, y = 4, z = 0, type = "crate", items = { Axe = 1 }, count = 1, at = 50 }, true)
        eq(r.first, 50)
    end)
    test("a transfer is looked at again only once its items have arrived", function()
        Memory.reset() Watch.reset()
        local sq = square(3, 4)
        local o = piece(sq, { "crate" }, { { item("Base.Axe") } })
        local crate = o.containers[1]
        local axe = crate.list[1]
        local mine = { list = {}, contains = function(self, it) for _, x in ipairs(self.list) do if x == it then return true end end return false end }
        Memory.observe({ key = "3,4,0:crate:0", x = 3, y = 4, z = 0, type = "crate", items = { ["Base.Axe"] = 1 }, count = 1, at = 1 }, true)
        client = true
        -- The player's items are not on the way yet: the crate still shows the axe.
        Watch.expect(crate, "transfer", function() return Watch.arrival(mine, { axe }) end, 1000, 5000)
        now = now + 1100 Watch.rechecks()
        eq(Memory.find("3,4,0:crate:0", 3, 4).items["Base.Axe"], 1, "not confirmed: the old baseline stands")
        -- It arrives: the crate is empty and the baseline is what the player left.
        table.remove(crate.list, 1) table.insert(mine.list, axe)
        now = now + 250 Watch.rechecks()
        local r = Memory.find("3,4,0:crate:0", 3, 4)
        eq(r.items["Base.Axe"], nil) eq(r.count, 0) eq(r.change, nil, "the player's own: not a change") eq(Watch.recheck, nil)
        -- Never arrives: nothing is taken, and it stops waiting.
        table.insert(crate.list, item("Base.Nails"))
        Watch.expect(crate, "transfer", function() return "none" end, 1000, 5000)
        now = now + 1100 Watch.rechecks() assert(Watch.recheck, "still waiting")
        now = now + 5000 Watch.rechecks() eq(Watch.recheck, nil)
        eq(Memory.find("3,4,0:crate:0", 3, 4).count, 0, "nothing taken from an unconfirmed one")
        -- Some arrived and the rest never will (the destination was full): after the wait it is taken as it stands.
        Watch.expect(crate, "transfer", function() return "some" end, 1000, 5000)
        now = now + 1100 Watch.rechecks() eq(Memory.find("3,4,0:crate:0", 3, 4).count, 0, "waits first")
        now = now + 5000 Watch.rechecks() eq(Memory.find("3,4,0:crate:0", 3, 4).count, 1) eq(Watch.recheck, nil)
        -- In single player nothing is waited for.
        client = false
        table.insert(crate.list, item("Base.Hammer"))
        Watch.expect(crate, "transfer", function() return "some" end, 300, 0)
        now = now + 300 Watch.rechecks() eq(Memory.find("3,4,0:crate:0", 3, 4).count, 2)
        -- A container that is not at a fixed place is not waited for at all.
        Watch.expect({ getParent = function() return nil end, getType = function() return "floor" end, getVehiclePart = function() return nil end }, "transfer", function() return "all" end, 1, 1)
        eq(Watch.recheck, nil)
    end)
    test("Remove all on a container is taken as the player's own once it is empty", function()
        Memory.reset() Watch.reset() Watch.emptyingHooked = false
        local sq = square(3, 4)
        local o = piece(sq, { "garbage" }, { { item("Base.Rag"), item("Base.Rag") } })
        local bin = o.containers[1]
        Memory.observe({ key = "3,4,0:garbage:0", x = 3, y = 4, z = 0, type = "garbage", items = { ["Base.Rag"] = 2 }, count = 2, at = 1 }, true)
        local asked = 0
        ISInventoryPane = { onConfirmDelete = function(self, button) asked = asked + 1 return "done" end }
        Watch.installEmptying()
        local pane = { inventory = bin }
        -- No: nothing happens.
        eq(ISInventoryPane.onConfirmDelete(pane, { internal = "NO" }), "done") eq(Watch.recheck, nil)
        -- Yes: the server empties it a moment later (here, at once, after the call).
        eq(ISInventoryPane.onConfirmDelete(pane, { internal = "YES" }), "done") eq(asked, 2)
        assert(Watch.recheck and Watch.recheck[bin], "waiting for it to be emptied")
        now = now + 400 Watch.rechecks() eq(Memory.find("3,4,0:garbage:0", 3, 4).count, 2, "still full: not confirmed")
        bin.list = {}
        now = now + 250 Watch.rechecks()
        local r = Memory.find("3,4,0:garbage:0", 3, 4) eq(r.count, 0) eq(r.change, nil) eq(Watch.recheck, nil)
    end)
    test("split screen: a transfer by any of this machine's players moves the baseline, one by a player elsewhere does not", function()
        Memory.reset() Watch.reset() Watch.transferHooked = false
        local Snap = require "KnoxAtlas/Snap"
        local snapPlayer = Snap.player
        Snap.player = function() return nil end
        -- IsoPlayer.isLocalPlayer, from javap -c (42.22.2): false on a server, else whether the player is one of
        -- IsoPlayer.players[0 .. numPlayers - 1], the split screen slots (getSpecificPlayer(0..3)).
        local players, numPlayers = {}, 2
        local function character(slot)
            local p = { classes = { IsoPlayer = true } }
            p.isLocalPlayer = function(self) for i = 1, numPlayers do if players[i] == self then return true end end return false end
            p.getPlayerNum = function() return slot end
            return p
        end
        players[1], players[2] = character(0), character(1)
        local elsewhere = character(-1)
        ISInventoryTransferAction = { start = function() end, stop = function() end, checkQueueList = function() end,
            perform = function(self)
                for i, x in ipairs(self.srcContainer.list) do if x == self.item then table.remove(self.srcContainer.list, i) break end end
                table.insert(self.destContainer.list, self.item)
            end }
        local ok, why = pcall(function()
            Watch.installTransfers()
            local crate = piece(square(3, 4), { "crate" }, { { item("Base.Axe"), item("Base.Saw"), item("Base.Nails") } }).containers[1]
            Memory.observe({ key = "3,4,0:crate:0", x = 3, y = 4, z = 0, type = "crate", items = { ["Base.Axe"] = 1, ["Base.Saw"] = 1, ["Base.Nails"] = 1 }, count = 3, at = 1 }, true)
            local function bag()
                local b = { list = {} }
                b.getType, b.getParent, b.getVehiclePart = function() return "none" end, function() return nil end, function() return nil end
                b.getItems = function() return java(b.list) end
                b.contains = function(_, it) for _, x in ipairs(b.list) do if x == it then return true end end return false end
                return b
            end
            local function take(who, it) ISInventoryTransferAction.perform({ character = who, item = it, srcContainer = crate, destContainer = bag() }) end
            -- The second player (slot 1) takes the axe: the player's own, so the baseline moves and it is no change.
            take(players[2], crate.list[1])
            now = now + 300 Watch.rechecks()
            local r = Memory.find("3,4,0:crate:0", 3, 4)
            eq(r.items["Base.Axe"], nil, "slot 1's own transfer moved the baseline") eq(r.count, 2) eq(r.change, nil)
            -- The first player the saw: the same.
            take(players[1], crate.list[1])
            now = now + 300 Watch.rechecks()
            eq(Memory.find("3,4,0:crate:0", 3, 4).count, 1)
            -- A player who is not one of this machine's: nothing is looked at again, the baseline stands.
            take(elsewhere, crate.list[1])
            now = now + 300 Watch.rechecks()
            eq(Memory.find("3,4,0:crate:0", 3, 4).count, 1, "not this machine's player: not the player's own")
        end)
        Snap.player = snapPlayer
        ISInventoryTransferAction, Watch.transferHooked = nil, false
        if not ok then error(why, 0) end
    end)
    test("a look at the ways in asks the game about a bounded number of squares a step, however many ways a building has", function()
        local Access = require "KnoxAtlas/Access"
        local savedCell, savedB, savedC = getCell, World.buildings, World.cells
        Access.reset()
        -- A building of 35 by 35 tiles at (85, 85) with all 64 ways it may keep: doors seen closed
        -- on its north wall (y = 85) and west wall (x = 85), within reach of a player at (100, 100).
        local id = "85,85,120,120"
        local ways = {}
        for i = 0, 31 do
            ways[#ways + 1] = { x = 85 + i, y = 85, z = 0, edge = "N", code = "C" }
            ways[#ways + 1] = { x = 85, y = 86 + i, z = 0, edge = "W", code = "C" }
        end
        eq((Access.see(id, ways, 10)), 64)
        World.buildings = { { index = 1, id = id, x = 85, y = 85, x2 = 120, y2 = 120, title = "Shop", rooms = {} } }
        World.cells = { ["0,0"] = { 1 }, ["1,0"] = { 1 }, ["0,1"] = { 1 }, ["1,1"] = { 1 } }
        -- Every square is loaded and in sight, and holds no door or window now.
        local calls = 0
        local cell = { getGridSquare = function(_, x, y, z)
            calls = calls + 1
            local sq = { getX = function() return x end, getY = function() return y end, getZ = function() return z end }
            sq.isCanSee = function() calls = calls + 1 return true end
            sq.getSpecialObjects = function() calls = calls + 1 return java({}) end
            sq.hasWindowFrame = function() return false end -- no empty window frames here
            return sq
        end }
        getCell = function() return cell end
        local who = { getPlayerNum = function() return 0 end, getX = function() return 100.5 end, getY = function() return 100.5 end }
        local step = Watch.waysJob(who)
        local most, steps = 0, 0
        repeat
            calls = 0
            local done = step()
            steps = steps + 1
            if calls > most then most = calls end
        until done
        -- A scan step asks about STEP (48) squares, two calls each: no step of the look asks more. A
        -- probe asks about two squares, one in sight, and what is on one (four calls): all 64 at once was 256.
        assert(most <= 2 * Watch.STEP, "a step made " .. most .. " calls")
        -- Loaded, in sight, nothing on the edge: every way seen removed, so the building has ways through.
        local s = Access.summary(id)
        eq(s.n, 64) eq(s.codes.X, 64) eq(Access.value(id), "open")
        getCell, World.buildings, World.cells = savedCell, savedB, savedC
        Access.reset()
    end)
    for k, v in pairs(saved) do _G[k] = v end
    getTimestampMs, isClient, getGameTime, instanceof = saved.getTimestampMs, saved.isClient, saved.getGameTime, saved.instanceof
    ISMoveableSpriteProps, ISInventoryPane = nil, nil
    Log.snapshot = snapshot
end
test("making room does not undo a searched building, nor finish one early", function()
    Memory.reset() local limit, b = Memory.LIMIT, { id = "b1", x = 0, y = 0, x2 = 20, y2 = 20 }
    Memory.markBuilding("b1", "known", 4) Memory.markBuilding("b1", "whole", true)
    for i = 1, 3 do Memory.observe(seen({ Axe = i }, i * 24, { key = "k" .. i }), true) end
    Memory.LIMIT = 1
    local step = Memory.tidyJob() while not step() do end
    Memory.LIMIT = limit
    eq(Memory.total, 1) eq(Memory.looked(Memory.buildings.b1), 3) eq(Memory.progress(b), "partial")
    Memory.observe(seen({ Axe = 1 }, 99, { key = "k1" }), true) eq(Memory.progress(b), "partial", "the same one again")
    Memory.observe(seen({ Axe = 1 }, 99, { key = "k2" }), true) Memory.observe(seen({ Axe = 1 }, 99, { key = "k4" }), true) eq(Memory.progress(b), "done")
end)
test("vehicles that are not the player's are let go of, oldest first", function()
    Memory.reset() local others = Memory.OTHERS
    Memory.OTHERS = 2
    for i = 1, 5 do Memory.rememberVehicle({ key = tostring(i), script = "Van", x = i, y = i, at = i, own = i == 1 or nil }) end
    local step = Memory.tidyJob() while not step() do end
    Memory.OTHERS = others
    eq(Memory.vehicles["1"].own, true) eq(Memory.vehicles["2"], nil) eq(Memory.vehicles["3"], nil) assert(Memory.vehicles["5"])
end)
test("rows that make no sense are kept aside and do not stop the rest", function()
    local realPrint = print print = function() end
    files = {} Store.open(1) local dir = "KnoxAtlas/" .. Store.world .. "/"
    files[dir .. "buildings.txt"] = '5\n{"id":"b1","entered":1}\n#end'
    files[dir .. "cells.txt"] = 'true\n{"cell":"0_0"}\n#end'
    files[dir .. "vehicles.txt"] = '{"key":"k","cargo":7}\n{"key":"8","x":1,"y":1}\n#end'
    files[dir .. "seen-0_0.txt"] = '{"key":"a","items":{"Axe":1}}\n{"at":1,"key":"k","x":1,"y":1,"z":0,"type":"crate","items":{"Axe":1},"count":1}\n#end'
    files[dir .. "places.txt"] = '7\n{"name":"one","x":1,"y":1}\n{"name":"no x"}\n#end'
    files[dir .. "routes.txt"] = '{"name":"bad","stops":[{"name":"s"}]}\n{"name":"good","stops":[{"id":1,"name":"s","x":1,"y":1}]}\n#end'
    for _ = 1, 3 do Memory.load() Places.load() end
    print = realPrint
    eq(Memory.total, 1) assert(Memory.buildings.b1 and Memory.vehicles["8"]) eq(#Places.list, 1) eq(#Places.routes, 1)
    assert(files[dir .. "seen-0_0.damaged.txt"]:find('"a"', 1, true) and files[dir .. "places.damaged.txt"]:find("no x", 1, true))
    eq(files[dir .. "places.damaged2.txt"], nil, "kept once, not once a session")
end)
test("past the limit the containers looked into longest ago go, never the player's own", function()
    Memory.reset() local limit = Memory.LIMIT
    Memory.LIMIT = 3
    for i = 1, 6 do Memory.observe(seen({ Axe = i }, i * 24, { key = "k" .. i, x = i * 400 }), true) end
    Memory.setFlag(Memory.find("k1", 400, 10), "mine", true)
    local step = Memory.tidyJob() while not step() do end
    Memory.LIMIT = limit
    eq(Memory.total, 3) assert(Memory.find("k1", 400, 10), "the player's own stays")
    eq(Memory.find("k2", 800, 10), nil) eq(Memory.find("k4", 1600, 10), nil) assert(Memory.find("k6", 2400, 10)) assert(Memory.find("k5", 2000, 10))
    -- Within one day any may go, but never one from a later day.
    Memory.reset() Memory.LIMIT = 2
    for i, at in ipairs({ 100, 101, 10, 11 }) do Memory.observe(seen({ Axe = i }, at, { key = "d" .. i, x = i * 400 }), true) end
    step = Memory.tidyJob() while not step() do end
    Memory.LIMIT = limit
    eq(Memory.total, 2) assert(Memory.find("d1", 400, 10)) assert(Memory.find("d2", 800, 10))
end)
test("a save spread over frames that is stopped halfway loses nothing", function()
    files = {} Store.open(1) Memory.reset()
    for i = 1, 4 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i, x = i * 400 }), true) end
    for stop = 1, 40 do
        files = {} Store.open(1)
        for i = 1, 4 do Memory.setFlag(Memory.find("k" .. i, i * 400, 10), "note", "n" .. stop) end
        Memory.dirty = true
        local step, result = Memory.saveJob()
        local finished = false
        for _ = 1, stop do if step() then finished = true break end end
        if not finished then result.abandon() end
        Memory.save()
        local total = 0
        for i = 1, 4 do for _, row in ipairs(Store.load("seen-" .. math.floor(i * 400 / 300) .. "_0") or {}) do if row.note == "n" .. stop then total = total + 1 end end end
        eq(total, 4, "stopped after " .. stop) eq(#Store.load("cells"), 4)
        for i = 1, 4 do Memory.find("k" .. i, i * 400, 10).note = nil end
    end
end)
test("what 2.0 saved is still read", function()
    files = {} Store.open(1) local dir = "KnoxAtlas/" .. Store.world .. "/"
    files[dir .. "cells.txt"] = '{"cell":"0_0"}\n#end'
    files[dir .. "seen-0_0.txt"] = '{"at":12,"building":"b1","count":3,"key":"10,10,0:crate:0","items":{"Base.Axe":1,"Base.Nails":2},"type":"crate","x":10,"y":10,"z":0}\n#end'
    Memory.load() eq(Memory.total, 1) eq(Memory.holding({ "Base.Nails" }, 0, 0)[1].count, 2)
    Memory.setFlag(Memory.find("10,10,0:crate:0", 10, 10), "mine", true) Memory.save() Memory.load()
    local r = Memory.find("10,10,0:crate:0", 10, 10) eq(r.items["Base.Axe"], 1) eq(r.mine, true) eq(r.count, 3)
end)
test("unreadable files are kept aside and what can be read is used", function()
    files = {} Store.open(1) local dir = "KnoxAtlas/" .. Store.world .. "/"
    files[dir .. "places.txt"] = '{"id":1,"name":"one","x":1,"y":1}\n{"id":2,"name":"two","x":2,"y":2}\n{"id":3,"na'
    local realPrint = print print = function() end
    Places.load() eq(#Places.list, 2) eq(Places.list[2].name, "two")
    Places.add("three", 5, 5) Places.load() eq(#Places.list, 3)
    assert(files[dir .. "places.damaged.txt"]:find('"na', 1, true), "the cut line is still there")
    -- The list of cells lost altogether: the cells are found again.
    Memory.reset() Memory.observe(seen({ Axe = 1 }, 1, { x = 650, y = 1300 }), true) Memory.save()
    files[dir .. "cells.txt"], files[dir .. "cells.new.txt"] = "{bro", "{bro"
    Memory.load() print = realPrint eq(Memory.total, 1) eq(#Memory.holding({ "Axe" }, 0, 0), 1)
end)
test("files from a newer version are read and left alone", function()
    files = {} Store.open(1) Store.save("places", { { name = "kept", x = 1, y = 1 } })
    local base = "KnoxAtlas/" .. Store.world .. "/"
    files[base .. "world.txt"] = files[base .. "world.txt"]:gsub('"format":%d+', '"format":99')
    local realPrint = print print = function() end
    Store.open(2) print = realPrint
    local before = files[base .. "places.txt"]
    eq(Store.save("places", {}), false) eq(files[base .. "places.txt"], before) eq(Store.load("places")[1].name, "kept")
    Store.readOnly = false
end)
-- Found by tools/downgrade.py. The rule: a version that finds a newer format writes nothing.
test("downgrade find: files of a newer format are not written at all, not even to set rows aside or the id copy", function()
    files = {} modData = {} Store.open(1) Store.save("places", { { name = "kept", x = 1, y = 1 } })
    local base = "KnoxAtlas/" .. Store.world .. "/"
    for _, f in ipairs({ "world.txt", "world.new.txt" }) do if files[base .. f] then files[base .. f] = files[base .. f]:gsub('"format":%d+', '"format":99') end end
    -- A kind of row this version cannot read, as a later version may add.
    files[base .. "places.txt"] = files[base .. "places.txt"]:gsub("#end", '{"t":"later"}\n#end')
    files[base .. "places.new.txt"] = nil
    local before = {}
    for k, v in pairs(files) do before[k] = v end
    local opened, realWriter = {}, getFileWriter
    getFileWriter = function(path, ...) opened[#opened + 1] = path return realWriter(path, ...) end
    local realPrint = print print = function() end
    Store.open(2)
    local rows = Store.load("places", function(row) return row.name and row or nil end)
    print = realPrint getFileWriter = realWriter
    eq(Store.readOnly, true) eq(rows[1].name, "kept")
    eq(#opened, 0, "files opened for writing: " .. table.concat(opened, ", "))
    for k, v in pairs(files) do eq(v, before[k], k) end
    for k in pairs(before) do assert(files[k], k .. " is gone") end
    Store.readOnly = false
end)
test("memory is the same after saving and loading", function()
    files = {} Store.open(1) Memory.reset()
    Memory.observe(seen({ Axe = 2 }, 1), true) Memory.observe(seen({ Saw = 1 }, 2, { key = "far", x = 5000, y = 10 }), true)
    Memory.markBuilding("b1", "known", 1)
    local v = Memory.rememberVehicle({ key = "77", script = "Van", x = 5, y = 5, own = true })
    Memory.observeCargo(v, "TruckBed", { key = "v77:TruckBed", type = "TruckBed", x = 5, y = 5, vehicle = "77", items = { Axe = 4 }, count = 4, at = 3 })
    Memory.save() Memory.load()
    eq(Memory.total, 2) eq(#Memory.holding({ "Saw" }, 0, 0), 1) eq(Memory.buildings.b1.seen, 2, "recounted")
    eq(Memory.holding({ "Axe" }, 0, 0)[1].count, 4, "trunk") 
    Memory.rememberVehicle({ key = "77", script = "Van", x = 800, y = 800 })
    eq(Memory.vehicles["77"].own, true) eq(Memory.holding({ "Axe" }, 800, 800)[1].record.x, 800, "cargo moved with the van")
    Memory.forgetVehicle("77") eq(#Memory.holding({ "Axe" }, 0, 0), 1)
end)

test("a save job that fails leaves what it had taken on still to be saved", function()
    files = {} Store.open(1) Memory.reset()
    Memory.observe(seen({ Axe = 1 }, 1), true)
    local real = getFileReader
    local step, result = Memory.saveJob()
    getFileReader = function() error("disk gone") end
    eq(pcall(function() while not step() do end end), false)
    getFileReader = real
    result.abandon() Memory.save() Memory.load() eq(Memory.total, 1)
end)
test("a catalogue with a bad row, or an empty one, does not hide what it listed", function()
    local realPrint = print print = function() end
    for _, text in ipairs({ "", '{"cell":5x}\n#end' }) do
        files = {} Store.open(1) Memory.reset()
        Memory.observe(seen({ Axe = 1 }, 1, { x = 650, y = 1300 }), true) Memory.save()
        local dir = "KnoxAtlas/" .. Store.world .. "/"
        files[dir .. "cells.txt"], files[dir .. "cells.new.txt"] = text, nil
        Memory.load() eq(Memory.total, 1, text)
    end
    print = realPrint
end)
test("a new history that cannot be recorded is not begun", function()
    isClient = function() return true end
    local realPrint, realWriter = print, getFileWriter print = function() end
    files = {} Store.open(500) Store.save("places", { { name = "old" } })
    getFileWriter = function() return nil end
    eq(Store.startOver(501), false) eq(Store.load("places")[1].name, "old")
    Store.open(10) eq(Store.readOnly, true, "wiped, but it cannot be told next time")
    getFileWriter, print = realWriter, realPrint
    isClient = function() return false end Store.readOnly = false
end)

-- Basements: BuildingDef.isBasement() is "the first room is below ground" and a basement is a building of its
-- own placed under another (javap -c zombie.basements.Basements.createBasementBuildingDefs) ----------------------
local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end
local function defAt(x, y, z, ...)
    local rooms = {}
    for _, n in ipairs({ ... }) do rooms[#rooms + 1] = { getName = function() return n end, getZ = function() return z end } end
    return { getRooms = function() return list(rooms) end, getX = function() return x end, getY = function() return y end, getX2 = function() return x + 10 end, getY2 = function() return y + 10 end }
end
test("a building's totals stay 'at least' until the basement under it was counted too", function()
    Memory.reset()
    Memory.under = { b1 = { "b1x" } }
    Memory.markBuilding("b1", "known", 3) Memory.markBuilding("b1", "whole", true)
    for i = 1, 3 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i }), true) end
    local b = { id = "b1" }
    local total = Memory.totals("b1")
    eq(total.complete, false, "the whole building was counted, its basement never")
    eq(total.missing, 1) eq(total.known, 3) eq(total.looked, 3)
    eq(Memory.progress(b), "partial", "all three looked into is not done while a basement is unknown")
    eq(Memory.isSearched("b1"), false)
    -- The basement is entered and counted with part of it not loaded: still not whole.
    Memory.markBuilding("b1x", "entered", 2) Memory.markBuilding("b1x", "known", 2)
    eq(Memory.totals("b1").missing, 1, "a basement counted part-loaded is still not counted") eq(Memory.totals("b1").known, 5, "but what was counted adds up, as at least")
    Memory.markBuilding("b1x", "whole", true)
    total = Memory.totals("b1")
    eq(total.complete, true) eq(total.known, 5) eq(total.looked, 3, "none of the two in the basement looked into")
    eq(Memory.progress(b), "partial")
    Memory.observe(seen({ Axe = 1 }, 1, { key = "u1", building = "b1x" }), true) Memory.observe(seen({ Axe = 1 }, 1, { key = "u2", building = "b1x" }), true)
    eq(Memory.progress(b), "done") eq(Memory.isSearched("b1"), true) eq(Memory.totals("b1").looked, 5)
    Memory.markBuilding("b1", "below", 1)
    eq(Memory.totals("b1").complete, false, "rooms below ground in its own definition that were not loaded") eq(Memory.progress(b), "partial")
    Memory.markBuilding("b1", "below", nil)
    eq(Memory.progress(b), "done")
    Memory.markBuilding("b1", "done", true) eq(Memory.progress(b), "marked", "the player's word needs no count")
    Memory.under = {}
    Memory.reset()
end)
test("basements are found as buildings with their first room below ground and linked to the building above them", function()
    -- Listed as the game lists them: a basement may come before the house it is under, and a neighbour's box
    -- may hold one of its corners. The house is at 0 to 10, its basement at 2 to 12, the neighbour at 11 to 21.
    local defs = { defAt(2, 2, -1, "basement"), defAt(0, 0, 0, "bedroom", "kitchen"), defAt(11, 0, 0, "grocery"), defAt(500, 500, -1, "basement"), defAt(100, 0, 0, "bedroom") }
    local step = World.builder(list(defs))
    while not step() do end
    eq(World.basements, 2)
    local house = World.fromDef(defs[2])
    -- IsoMetaGrid.getBuildingAt(x, y, 0) in 42.22.2: the building with a room on that level at the tile; rooms are
    -- the whole box here (all rooms of a def are on one level in this fixture).
    local asked = 0
    local function at(x, y)
        asked = asked + 1
        for _, d in ipairs(defs) do
            if d:getRooms():get(0):getZ() == 0 and x >= d:getX() and x < d:getX2() and y >= d:getY() and y < d:getY2() then return d end
        end
        return nil
    end
    local link = World.linker(at)
    while not link() do end
    eq(#World.under[house.id], 1) eq(World.under[house.id][1], World.fromDef(defs[1]).id) eq(World.fromDef(defs[1]).over, house.id)
    eq(World.fromDef(defs[4]).over, nil, "a basement with nothing above any of its points stays unlinked: no building is qualified by it")
    eq(World.under[World.fromDef(defs[3]).id], nil, "the neighbour holding one corner is not given it: the middle and two corners are the house's")
    eq(World.under[World.fromDef(defs[5]).id], nil, "a building with no basement has none listed")
    eq(asked, 10, "five points for each of the two basements, and nothing is asked about a building above ground")
end)
test("a basement counted whole with nothing in it is counted; one part's extra looks do not stand in for another's", function()
    Memory.reset()
    Memory.under = { b1 = { "b1x" } }
    Memory.markBuilding("b1", "known", 2) Memory.markBuilding("b1", "whole", true)
    Memory.markBuilding("b1x", "known", 0) Memory.markBuilding("b1x", "whole", true)
    local b = { id = "b1" }
    -- Two containers above and an empty basement: when both are looked into, that is everything there is.
    for i = 1, 2 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i }), true) end
    eq(Memory.totals("b1").missing, 0) eq(Memory.progress(b), "done")
    -- The main floor was counted at 2 and has 3 looks (a container was added meanwhile); its basement has 2 containers, one looked into:
    -- 4 of 4 added up is not "done".
    Memory.reset() Memory.under = { b1 = { "b1x" } }
    Memory.markBuilding("b1", "known", 2) Memory.markBuilding("b1", "whole", true)
    Memory.markBuilding("b1x", "known", 2) Memory.markBuilding("b1x", "whole", true)
    for i = 1, 3 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i }), true) end
    Memory.observe(seen({ Axe = 1 }, 1, { key = "u1", building = "b1x" }), true)
    eq(Memory.totals("b1").known, 4) eq(Memory.totals("b1").looked, 4)
    eq(Memory.progress(b), "partial", "4 looks of 4 counted, but the basement's own are 1 of 2")
    eq(Memory.isSearched("b1"), false)
    -- Until the basements have been linked to their buildings nothing is complete, and it says 'at least'.
    Memory.observe(seen({ Axe = 1 }, 1, { key = "u2", building = "b1x" }), true)
    eq(Memory.progress(b), "done", "with the basement counted and looked into, 5 of 5")
    Memory.under, Memory.underKnown = {}, false
    eq(Memory.totals("b1").complete, false) eq(Memory.progress(b), "partial")
    Memory.underKnown = true
    Memory.under = {}
    Memory.reset()
end)

-- Work -------------------------------------------------------------------------------
local Work = require "KnoxAtlas/Work"
test("a job that replaces or cancels itself is neither finished nor run on", function()
    local log, clock2 = {}, 0
    getTimestampMs = function() clock2 = clock2 + 0.25 return clock2 end
    local ran = 0
    Work.now("a", function()
        ran = ran + 1
        if ran == 1 then Work.now("a", function() return true end, function() log[#log + 1] = "new" end) end
        return false
    end, function() log[#log + 1] = "old" end)
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(ran, 1) eq(table.concat(log, ","), "new") eq(Work.busy(), false)
end)
test("a job that throws tells its owner and does not block the next", function()
    local realPrint = print print = function() end
    local told, after = false, false
    Work.add("bad", function() error("boom") end, function() told = "done" end, function() told = "failed" end)
    Work.add("good", function() return true end, function() after = true end)
    for _ = 1, 5 do Work.tick(3, 3) end
    print = realPrint getTimestampMs = nil
    eq(told, "failed") eq(after, true)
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
test("a broken pattern or filter is reported, not run", function()
    index()
    for _, bad in ipairs({ "/[/", "/a(/", "/*a/", "/a{99}/", "/(?=a)/", "/\\1/", "hammer /a[/" }) do
        local rows, problem = Search.run(bad, 0, 0, 5)
        eq(#rows, 0, bad) eq(problem, "pattern", bad)
    end
    local rows, problem = Search.run("is:bogus", 0, 0, 5) eq(#rows, 0) eq(problem, "value")
    eq(select(2, Search.run("hammer is:se", 0, 0, 5)), "unfinished")
    eq(titles("/^nail/")[1], "Nails")
end)
test("patterns are regular expressions, case ignored, classes kept apart", function()
    index()
    eq(titles("/CLAW\\shammer/")[1], "Claw Hammer") eq(#titles("/claw\\Shammer/"), 0)
    eq(#titles("/^(nails|hammer)$/"), 2) eq(titles("/sl.dge|xyz/")[1], "Sledgehammer") eq(#titles("/a{3}/"), 0) eq(#titles("/a$^/"), 0)
end)
test("a pattern too slow for some names gives no answer rather than half of one", function()
    local Regex = require "KnoxAtlas/Regex"
    eq(Regex.compile("\\b(\\w*\\w*){10}!"):matches(string.rep("abc def ", 8)), nil)
    index()
    local step = Items.builder(list({ item(string.rep("abc def ", 8), "Base.Long", "Tool"), item("Hammer", "Base.HammerX", "Tool") }))
    while not step() do end
    local rows, problem = Search.run("/\\b(\\w*\\w*){10}!/", 0, 0, 5)
    eq(problem, "slow") eq(#rows, 0)
end)
test("a pattern built to explode is still quick", function()
    local Regex = require "KnoxAtlas/Regex"
    local began = os.clock()
    for _, p in ipairs({ "(a*)*b", "(a|aa)+$b", ".*.*.*.*.*z", "(a?){30}a{30}", "(((((){50}){50}){50}){50})", "[aeiou][a-z ]{24}q", "(.*)(.*)(.*)(.*)[^ab]c", "\\b(a*)*\\bz" }) do
        local r = Regex.compile(p) -- too complex is an answer too
        if r then r:matches(string.rep("a", 60)) end
    end
    assert(os.clock() - began < 2, "took " .. (os.clock() - began))
end)
-- Found by tools/fuzz_regex.py; every answer below is Python's re.search with
-- re.IGNORECASE | re.ASCII on the same pattern and text.
test("fuzz find: a range keeps the case it was written in", function()
    local Regex = require "KnoxAtlas/Regex"
    local function m(p, t) return assert(Regex.compile(p), p):matches(string.lower(t)) end
    -- It was lower-cased at both ends: [@-Z] became @ to z and took in [ \ ] ^ _ and `.
    eq(m("[@-Z]", "_"), false) eq(m("[@-Z]", "["), false) eq(m("[@-Z]", "q"), true, "a capital in the range")
    eq(m("[^@-Z]", "_"), true)
    -- And [Z-h] was refused as backwards (z to h).
    eq(m("[Z-h]", "_"), true) eq(m("[Z-h]", "z"), true) eq(m("[Z-h]", "i"), false)
    -- A capital is a word character: \W in a set does not take it in.
    eq(m("[\\WN]", "D"), false) eq(m("[\\WN]", "n"), true) eq(m("EB\\[?D?[\\WN]", "WNWNEBD"), false)
end)
test("fuzz find: what other engines read differently is refused, not guessed", function()
    local Regex = require "KnoxAtlas/Regex"
    -- a*+ is possessive in Java and Python (no match for a*+a on aaa); a** and a??? are errors there.
    for _, p in ipairs({ "a*+", "a**", "a{2}{3}", "a???" }) do
        local r, why = Regex.compile(p)
        eq(r, nil, p) eq(why, "a repeat cannot be repeated (put it in brackets)", p)
    end
    eq(Regex.compile("(a*)+a"):matches("aaa"), true) eq(Regex.compile("a*?b"):matches("aab"), true, "a shortest repeat is still one")
    -- {,3} is a count in Python, text in JavaScript; a brace is written \{.
    eq(select(2, Regex.compile("x{,3}")), "{ that is not a repeat count (write \\{ for a brace)")
    eq(Regex.compile("\\{"):matches("{"), true)
    -- A range from a class: an error in Python and PCRE2, a hyphen in JavaScript.
    eq(select(2, Regex.compile("[\\s-z]")), "bad range")
    eq(Regex.compile("[a-z\\s-]"):matches("-"), true, "a hyphen last is a hyphen")
end)
test("fuzz find: every character costs, so a long text cannot take longer", function()
    local Regex = require "KnoxAtlas/Regex"
    -- No match is possible before the end, and each character costs at least one of the
    -- BUDGET units: twice as many characters as units is too slow to answer, by either path.
    local long = string.rep("q", 2 * Regex.BUDGET)
    eq(Regex.compile("[a-z]+x"):matches(long), nil)
    eq(Regex.compile("\\bq+x"):matches(long), nil)
    eq(Regex.compile("[a-z]+x"):matches("qqqx"), true)
end)
test("streets and counts follow what has been discovered", function()
    index()
    local function run(text, known) return (Search.run(text, 0, 0, 20, { known = function(x) return known and x < 150 end, knownBuilding = function(b) return known and b.x < 100 end })) end
    eq((Search.run("main st", 0, 0, 20, { known = function(x) return x > 60 and x < 110 end })[1] or {}).title, "Main St", "only a stretch between its ends discovered")
    eq(#run("island", true), 0) eq(run("main st", true)[1].title, "Main St") eq(#run("main st", false), 0)
    eq(run("hardware", true)[1].count, 1, "one of two discovered") eq(run("hardware", false)[1].count, 0)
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

-- Query model -------------------------------------------------------------------------
local Query = require "KnoxAtlas/Query"
local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if k ~= "regex" and not same(v, b[k]) then return false end end
    for k in pairs(b) do if k ~= "regex" and a[k] == nil then return false end end
    return true
end
test("text and tree turn into each other without loss", function()
    for _, text in ipairs({ "claw hammer", "hammer -claw", "a | b c", "(a | b) c", "NOT (a b)", "-(a | b)", 'cat:tool,weapon age<48 "big axe"', "seen>=2 weight<=1.5 has:age", "age:? kind:item",
        "/^a(b|c)$/ x", "a (b c)", "ALL_OF(axe, saw) WITHIN building", "ALL_OF(cat:tool hammer, nails) WITHIN container", '"cat:tool"', "in:kitchen | in:garage" }) do
        local tree = assert(Query.parse(text), text)
        local printed = Query.print(tree)
        assert(same(Query.parse(printed), tree), text .. " -> " .. printed)
        eq(Query.print(Query.parse(printed)), printed, "printing is stable for " .. text)
    end
    eq(Query.print(Query.parse("a AND b OR c")), "a b | c")
    eq(Query.print(Query.parse("age<2d")), "age<48", "days are hours")
end)
test("a wrong query says what is wrong and is not run", function()
    local cases = { ["has:"] = "unfinished", ["ALL_OF(a, b) WITH"] = "unfinished", ["("] = "unfinished", ["a )"] = "syntax", ["colour:red"] = "field", ["age:old"] = "value", ["cat<3"] = "value", ["is:bogus"] = "value", ["is:se"] = "unfinished",
        ['"open'] = "unfinished", ["/a(/"] = "pattern", ["ALL_OF(a) WITHIN building"] = "syntax", ["ALL_OF(a, b) WITHIN town"] = "value", ["x ALL_OF(a, b) WITHIN building"] = "syntax", ["age<"] = "unfinished" }
    for text, want in pairs(cases) do
        local tree, problem = Query.parse(text)
        eq(tree, nil, text) eq(problem, want, text)
    end
end)
test("unknown is neither yes nor no", function()
    local function record(age) return { text = "axe", field = function(f) if f == "age" then return age end end } end
    eq(Query.eval(Query.parse("age<10"), record(5)), true)
    eq(Query.eval(Query.parse("age<10"), record(20)), false)
    eq(Query.eval(Query.parse("age<10"), record(nil)), nil, "a comparison with nothing")
    eq(Query.eval(Query.parse("-age<10"), record(nil)), nil, "and its opposite")
    eq(Query.eval(Query.parse("age<10 | axe"), record(nil)), true, "either: the other side is enough")
    eq(Query.eval(Query.parse("age<10 hammer"), record(nil)), false, "both: one definite no is enough")
    eq(Query.eval(Query.parse("age:?"), record(nil)), true) eq(Query.eval(Query.parse("has:age"), record(nil)), false)
end)
test("filters picked from a list edit the same tree", function()
    local tree = Query.parse("hammer")
    tree = Query.toggle(tree, "cat", "tool") eq(Query.print(tree), "hammer cat:tool")
    tree = Query.toggle(tree, "cat", "weapon") eq(Query.print(tree), "hammer cat:tool,weapon")
    eq(Query.hasFilter(tree, "cat", "weapon"), true)
    tree = Query.toggle(tree, "cat", "tool") eq(Query.print(tree), "hammer cat:weapon")
    eq(#Query.filters(tree), 1) eq(Query.print(Query.without(tree, Query.filters(tree)[1].index)), "hammer")
end)
test("searching by ID, module, unknown values and with counts per filter", function()
    index()
    eq(titles("base.hammerx")[1], "Hammer", "an item's ID") eq(#titles("mod:base cat:material"), 1)
    local rows, _, total, job = Search.run("cat:tool", 0, 0, 20, { now = 10 })
    eq(total, 3) eq(job.facets.kind.item, 3) eq(job.facets.cat.Tool, 3)
    rows, _, total, job = Search.run("age<5", 0, 0, 20, { now = 10 }) eq(total, 0) eq(job.unknown, 4, "four kinds of item, none seen, so none known")
    Memory.observe({ key = "k", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.Nails"] = 2 }, count = 2, at = 8 }, true)
    rows, _, total = Search.run("age<5", 0, 0, 20, { now = 10 }) eq(rows[1].title, "Nails") eq(rows[1].why[1], "age=2", "seen at hour 8, now hour 10")
    eq(titles("kind:item hammer")[1], "Hammer") eq(#titles("kind:street main"), 1) eq(#titles("-kind:item hammer"), 0)
    eq(titles("claw | /^sledge/")[1], "Claw Hammer")
end)
test("found again after the review of the query model", function()
    index() Places.list = { { name = "Stash", x = 5, y = 5, id = 1 } }
    eq(#titles("kind:item | stash"), 5, "four kinds of item, and the stash: a kind inside OR limits nothing") eq(titles("kind:item | stash")[1], "Stash")
    eq(titles("base.sledge | claw")[1], "Claw Hammer") eq(#titles("base.sledge | claw"), 2, "an ID is found next to a name")
    for _, text in ipairs({ "NOT /^nails$/", 'NOT "claw hammer"', '"nials"', "weight<0.0004", "cat:survival_gear" }) do
        local tree = Query.parse(text)
        assert(same(Query.parse(Query.print(tree)), tree), text .. " -> " .. Query.print(tree))
    end
    eq(#titles("NOT /^nails$/ kind:item"), 3) eq(#titles('"nials"'), 0, "quoted means as written")
    eq(#titles("kind:place count>0"), 8, "eight kinds of room, each counted before it is judged") eq(#titles("kind:place count>1"), 1, "only the hardware store is in two buildings")
    eq(titles("toolstore")[1], "Hardware store", "room IDs as well as names")
    eq(select(2, Query.parse("has:in")), "value") eq(select(2, Query.parse("ALL_OF(ALL_OF(a, b) WITHIN building, c) WITHIN building")), "syntax")
    local rows, _, _, job = Search.run("-age<5", 0, 0, 20, { now = 10 }) eq(#rows, 0, "a street has no age to be young or old")
    rows = Search.run("ALL_OF(in:toolstore, nails) WITHIN building", 0, 0, 10) assert(#rows > 0, "in: is worked out for ALL_OF too")
    eq(#Search.run("ALL_OF(cat:tool, nails) WITHIN building", 0, 0, 10), 2, "a part is every item it matches, not the first")
    eq(#Search.run("ALL_OF(claw | hammer, nails) WITHIN building", 0, 0, 10), 2)
    rows, _, _, job = Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 10) eq(job.facets.kind.fixture, #rows)
    local step = Items.builder(list({ item(string.rep("abc def ", 8), "Base.Long", "Tool"), item("Hammer", "Base.HammerX", "Tool") }))
    while not step() do end
    eq(select(2, Search.run("ALL_OF(/\\b(\\w*\\w*){10}!/, hammer) WITHIN container", 0, 0, 10)), "slow")
end)
test("a container drawing on two lists is one row, with the chances combined", function()
    index()
    build({ procedural = { A = { rolls = 1, items = { "Nails", 50, "HammerX", 50 } }, B = { rolls = 1, items = { "Nails", 50, "HammerX", 50 } } },
        suburbs = { toolstore = { crate = { procedural = true, procList = { { name = "A", weightChance = 10 }, { name = "B", weightChance = 10 } } } } } })
    local rows = Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 10)
    eq(#rows, 1) near(rows[1].chance, 1 - (1 - 0.25 * 0.5) ^ 2, 1e-6, "each list: half of the draws, then a quarter for both")
end)
test("ALL_OF over thousands of remembered containers stays in small steps", function()
    index()
    for i = 1, 3000 do Memory.observe({ key = "k" .. i, x = i % 900, y = math.floor(i / 900), z = 0, type = "crate", building = World.buildings[i % 4 + 1].id, items = { ["Base.Nails"] = 1, ["Base.HammerX"] = 1 }, count = 2, at = 1 }, true) end
    for _, scope in ipairs({ "building", "container" }) do
        local job = Search.job("ALL_OF(nails, hammer) WITHIN " .. scope, 0, 0, 10, {})
        local worst = 0
        repeat
            local began = os.clock()
            local done = job.step()
            worst = math.max(worst, os.clock() - began)
        until done
        assert(worst < 0.01, scope .. " step took " .. worst)
        assert(#job.results > 0)
    end
end)
test("ALL_OF finds buildings where each could be, and remembered containers holding each", function()
    index()
    local rows, problem = Search.run("ALL_OF(nails, hammer) WITHIN building", 0, 0, 10)
    eq(problem, nil) eq(#rows, 2, "the two tool stores, not the kitchen with nails only") eq(rows[1].building.x, 50)
    near(rows[1].chance, 0.4 * 0.2, 1e-6, "both rolled in its one shelf list: 40% nails times 20% hammer")
    Memory.observe({ key = "k", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.Nails"] = 2, ["Base.HammerX"] = 1 }, count = 3, at = 8 }, true)
    rows = Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 10)
    eq(rows[1].kind, "container") eq(rows[1].record.key, "k") eq(rows[2].kind, "fixture") eq(#rows, 2, "one row per kind of container")
    eq(select(2, Search.run("ALL_OF(nails, zzzz) WITHIN building", 0, 0, 10)), "nothing")
end)

-- Picking and keeping ------------------------------------------------------------------
local Picked = require "KnoxAtlas/Picked"
test("picks survive other searches, and say how many a search hides", function()
    index() Picked.clear()
    local hammers = Search.run("hammer", 0, 0, 20)
    Picked.toggle(Picked.entry(hammers[1])) Picked.toggle(Picked.entry(hammers[2]))
    eq(Picked.count(), 2)
    local nails = Search.run("nails", 0, 0, 20)
    eq(Picked.hiddenBy(nails), 2, "both are hidden by a search for nails") eq(Picked.hiddenBy(hammers), 0)
    Picked.toggle(Picked.entry(hammers[1])) eq(Picked.count(), 1, "ticking again lets it go")
    eq(Picked.addAll({ Picked.entry(nails[1]), Picked.entry(hammers[2]) }, { query = "x", total = 2 }), 1, "no doubles")
    eq(Picked.snapshot, nil, "added to picks made by hand, they are not one search's results")
    Picked.clear() eq(Picked.count(), 0) eq(Picked.bringBack(), 2, "a clear can be taken back") Picked.clear() Picked.cleared = nil
    Picked.addAll({ Picked.entry(nails[1]) }, { query = "nails", total = 1 }) eq(Picked.snapshot.query, "nails")
    Picked.toggle(Picked.entry(hammers[1])) eq(Picked.snapshot, nil, "and stop being them once changed by hand")
    Picked.clear() eq(Picked.snapshot, nil)
end)
test("collections and saved searches are kept, found and replaced by name", function()
    index() files = {} Store.open(1) Places.load() Picked.clear()
    local rows = Search.run("hammer", 0, 0, 20)
    for i = 1, 3 do Picked.toggle(Picked.entry(rows[i])) end
    Places.saveCollection("Tools", Picked.copy(), "hammer") Places.saveSearch("Hammers", "hammer cat:tool", { "A", "B" })
    Places.saveSearch("Hammers", "hammer", { "A" })
    Places.load()
    eq(#Places.collections, 1) eq(#Places.collections[1].members, 3) eq(Places.collections[1].members[1].kind, "item")
    eq(#Places.searches, 1) eq(Places.searches[1].query, "hammer", "the newer one replaced it")
    eq(Search.run("tools", 0, 0, 20)[1].kind, "collection") eq(Search.run("kind:search hammers", 0, 0, 20)[1].search.query, "hammer")
    Places.removeCollection("Tools") Places.removeSearch("Hammers") Places.load() eq(#Places.collections, 0) eq(#Places.searches, 0)
end)

test("a save that fails changes nothing and says so", function()
    index() files = {} Store.open(1) Places.load()
    local realWriter, realPrint = getFileWriter, print
    getFileWriter, print = function() return nil end, function() end
    eq(Places.saveSearch("x", "hammer", {}), nil) eq(#Places.searches, 0, "not kept in memory either")
    getFileWriter, print = realWriter, realPrint
    eq(Places.saveSearch("x", "hammer", {}).name, "x")
end)
test("a route made from many is planned, not started, and one undo brings back the old one", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "Old", x = 100, y = 100 }) Route.start()
    local targets = {}
    for i = 1, 30 do targets[i] = { name = "S" .. i, x = 10 * i, y = 100 } end
    eq(Route.addMany(targets, true), 30) eq(#Route.plan.stops, 30) eq(Route.plan.active, false, "planned only")
    Route.undoLast() eq(names(), "Old") eq(Route.plan.active, true)
    local many = {}
    for i = 1, 150 do many[i] = { name = "M" .. i, x = i, y = 100 } end
    eq(Route.addMany(many, false), 99, "a route holds at most 100 stops")
end)
test("a picked saved place is not mistaken for another made since with the same id", function()
    index() files = {} Store.open(1) Places.load() Picked.clear()
    Places.add("A", 1, 1) local b = Places.add("B", 2, 2)
    local e = Picked.entry({ kind = "saved", title = "B", place = b, x = 2, y = 2 })
    Places.remove(b) Places.load() local c = Places.add("C far away", 900, 900)
    assert(c.id ~= e.id, "ids are not given twice")
end)
test("a picked item is kept by its ID, not its name, which changes with the language", function()
    index() eq(Picked.entry(Search.run("sledgehammer", 0, 0, 5)[1]).key, "item:Base.Sledge")
end)

-- Saved places ---------------------------------------------------------------------------
test("saved places keep notes, tags, folders and floors, and are found by them", function()
    index() files = {} Store.open(1) Places.load()
    local p = Places.add("Main base", 10, 10, 0)
    Places.change(p, "note", "Generator in the shed") Places.change(p, "tags", Places.tagsFrom(" Base, food ,base,  ")) Places.change(p, "folder", "Homes") Places.change(p, "z", 1)
    eq(table.concat(p.tags, ","), "base,food", "lower case, trimmed, each once")
    Places.load() local q = Places.list[1]
    eq(q.note, "Generator in the shed") eq(q.folder, "Homes") eq(q.z, 1) eq(#q.tags, 2)
    eq(titles("tag:food")[1], "Main base") eq(titles("folder:homes")[1], "Main base") eq(titles("generator")[1], "Main base")
    eq(Search.run("generator", 0, 0, 5)[1].why[1], "note=generator")
    Places.setFolderShown("Homes", false) eq(Places.shown(q), false) Places.load() eq(Places.shown(Places.list[1]), false, "remembered")
    Places.setFolderShown("Homes", true) Places.change(Places.list[1], "hidden", true) eq(Places.shown(Places.list[1]), false)
    Places.setFolderShown("Homes", false) Places.change(Places.list[1], "folder", nil)
    eq(Places.hiddenFolders.Homes, nil, "an emptied folder is not kept hidden for the next one of that name")
end)
test("a saved place that makes no sense is left out; one with a bad extra keeps the rest", function()
    eq(Places.aPlace({ name = "x" }), nil) eq(Places.aPlace({ name = "", x = 1, y = 1 }), nil) eq(Places.aPlace({ name = "x", x = -5, y = 1 }), nil)
    local p = Places.aPlace({ name = string.rep("n", 300), x = 1, y = 2, z = 99, tags = { "a", 7, "b" }, note = 5, folder = "" })
    eq(#p.name, 200) eq(p.z, nil, "a floor that makes no sense is not known, not the ground floor") eq(table.concat(p.tags, ","), "a,b") eq(p.note, nil) eq(p.folder, nil)
    local q = Places.aPlace({ name = "x", x = 1, y = 1, z = 4.5, tags = { "Food", " " }, icon = "../../../../x", extra = string.rep("y", 1000) })
    eq(q.z, 4) eq(table.concat(q.tags, ","), "food") eq(q.icon, "map_star") eq(q.extra, nil, "nothing that a saved place does not have")
    local r = Places.aRoute({ name = "R", stops = { { id = 3, name = "s", x = 1, y = 1 } } })
    eq(r.objective, "fast") eq(r.nextId, 4) eq(#r.vias, 0)
end)
test("an export can be imported elsewhere, says what it adds, and adds nothing twice", function()
    index() files = {} Store.open(1) Places.load()
    Places.add("Stash", 10, 10, 0) Places.saveRoute("Run", { stops = { { id = 1, name = "Stash", x = 10, y = 10 } }, vias = {}, avoid = {} })
    Places.saveCollection("Tools", { { key = "item:Hammer", kind = "item", id = "Hammer", title = "Hammer" } })
    eq(Store.writeFile("export.txt", Places.exportRows()), true)
    worldName = "Other" files["KnoxAtlas/import.txt"] = string.gsub(files["KnoxAtlas/export.txt"], "#end$", '{"t":"place","name":"broken"}\n#end')
    Store.open(1) Places.load() eq(#Places.list, 0)
    local plan = Places.importPlan((Store.readFile("import.txt")))
    eq(#plan.places, 1) eq(#plan.routes, 1) eq(#plan.collections, 1) eq(plan.bad, 1)
    eq(Store.writeFile("export.txt", {}), false, "an export is never written over")
    Places.importApply(plan) Places.load()
    eq(#Places.list, 1) eq(#Places.routes, 1) eq(#Places.collections, 1)
    plan = Places.importPlan((Store.readFile("import.txt"))) eq(plan.already, 3) eq(#plan.places, 0, "nothing twice")
    eq(Places.importPlan({ { name = "x" } }).notOurs, true) eq(Places.importPlan({ { t = "knoxatlas", format = 2 } }).newer, true)
    files["KnoxAtlas/cut.txt"] = '{"t":"knoxatlas","format":1}\n{"t":"place","name":"a","x":1,"y":1}'
    eq(select(2, Store.readFile("cut.txt")), "cut short", "a file without its end is not used")
    worldName = "Test"
end)
test("an imported collection points at the imported places, under their new ids", function()
    index() files = {} worldName = "One" Store.open(1) Places.load()
    local p = Places.add("Stash", 10, 10, 0)
    Places.saveCollection("Mine", { Picked.entry({ kind = "saved", title = "Stash", place = p, x = 10, y = 10 }) })
    Store.writeFile("export.txt", Places.exportRows(true))
    worldName = "Two" Store.open(1) Places.load()
    Places.add("Other", 50, 50, 0) Places.add("Another", 60, 60, 0)
    files["KnoxAtlas/import.txt"] = files["KnoxAtlas/export.txt"]
    Places.importApply(Places.importPlan((Store.readFile("import.txt"))))
    local member = Places.collections[1].members[1]
    local stash = Places.list[3]
    eq(stash.name, "Stash") eq(member.id, stash.id) eq(member.key, "saved:" .. tostring(stash.id))
    worldName = "Test"
end)
test("a plain export leaves out notes, tags, folders, hidden places and searches", function()
    index() files = {} Store.open(1) Places.load()
    local a = Places.add("Open", 1, 1) Places.change(a, "note", "secret") Places.change(a, "tags", { "x" })
    local b = Places.add("Hidden", 2, 2) Places.change(b, "hidden", true)
    Places.saveCollection("C", { Picked.entry({ kind = "saved", title = "Hidden", place = b, x = 2, y = 2 }) }, "secret query")
    local rows = Places.exportRows(false)
    local text = require("KnoxAtlas/Json").encode(rows)
    eq(string.find(text, "secret", 1, true), nil) eq(string.find(text, "Hidden", 1, true), nil, "neither the place nor its pick")
    assert(string.find(require("KnoxAtlas/Json").encode(Places.exportRows(true)), "secret", 1, true), "everything means everything")
end)
test("a plain export leaves out a route's tags and the ids that hold when it was made", function()
    index() files = {} Store.open(1) Places.load()
    Places.saveRoute("Run", { stops = { { id = 1, name = "Depot", x = 10, y = 20 } }, vias = {}, avoid = {}, trip = "1700000000123-1-42", from = "1700000000000-1-7" })
    eq(Places.tagRoute("Run", { "private" }), true)
    local function route(full)
        for _, r in ipairs(Places.exportRows(full)) do if r.t == "route" then return r end end
    end
    local plain = route(false)
    eq(plain.name, "Run") eq(plain.stops[1].name, "Depot") eq(plain.stops[1].x, 10) eq(plain.stops[1].y, 20)
    eq(plain.tags, nil) eq(plain.rid, nil) eq(plain.trip, nil) eq(plain.from, nil)
    local full = route(true)
    eq(full.tags[1], "private", "everything means everything") eq(full.trip, "1700000000123-1-42") assert(full.rid, "the saving's id")
    -- A plain export still imports as a route.
    eq(Store.writeFile("plain.txt", Places.exportRows(false)), true)
    local written = files["KnoxAtlas/plain.txt"]
    files = {} Store.open(1) Places.load()
    files["KnoxAtlas/import.txt"] = written
    local rows = Store.readFile("import.txt")
    local plan = Places.importPlan(rows)
    eq(#plan.routes, 1) eq(plan.routes[1].stops[1].name, "Depot")
end)

-- Settings ---------------------------------------------------------------------------------
local Options = require "KnoxAtlas/Options"
test("a setting is this world's value, else the page's, else its default; bad values are refused", function()
    files = {} Store.open(1) Options.world = {} Options.worldLoaded = true
    eq(Options.get("arrive"), 15) eq(Options.source("arrive"), "default")
    eq(Options.set("arrive", 30, "world"), true) eq(Options.get("arrive"), 30) eq(Options.source("arrive"), "world")
    eq(Options.set("arrive", 31, "world"), false, "between the steps") eq(Options.set("arrive", 99, "world"), false, "past the end")
    eq(Options.set("delay", 200, "world"), true) eq(Options.world.delay, nil, "a setting for every world is never kept for one")
    Options.loadWorld() eq(Options.get("arrive"), 30, "kept with the world")
    files["KnoxAtlas/" .. Store.world .. "/settings.txt"] = '{"id":"arrive","value":"x"}\n{"id":"nope","value":1}\n{"id":"voice","value":false}\n#end'
    Options.loadWorld() eq(Options.get("arrive"), 15, "a bad value is ignored") eq(Options.get("voice"), false)
    Options.reset("voice") eq(Options.get("voice"), true) eq(Options.source("voice"), "world", "a value kept for this world is reset for this world only")
    eq(Options.unsetWorld("voice"), true) eq(Options.source("voice"), "default", "and it can follow the shared value again")
    Options.world = {}
end)
test("every default is a value its setting can hold, so each can be reset", function()
    for _, s in ipairs(Options.schema) do eq(Options.valid(s, s.default), true, s.id) end
end)
test("a value for this world that could not be saved is not taken", function()
    files = {} Store.open(1) Options.world = {} Options.worldLoaded = true
    Store.readOnly = true
    eq(Options.set("arrive", 30, "world"), false, "the write failed") eq(Options.get("arrive"), 15) eq(Options.source("arrive"), "default")
    Store.readOnly = false Options.world = {}
end)
test("a setting, a saved search or a collection cannot be picked", function()
    local Picked = require "KnoxAtlas/Picked"
    eq(Picked.entry({ kind = "setting", title = "Chime", setting = "voice" }), nil)
    eq(Picked.entry({ kind = "search", title = "x" }), nil)
end)
test("settings are found by their names and the words that explain them", function()
    index()
    local env = { settings = { { id = "voice", name = "Chime before turns", tip = "A short sound when a turn is coming up." }, { id = "arrive", name = "Arrival distance", tip = "How close counts as arriving." } } }
    local rows = Search.run("chime", 0, 0, 10, env) eq(rows[1].kind, "setting") eq(rows[1].setting, "voice")
    rows = Search.run("sound", 0, 0, 10, env) eq(rows[1].setting, "voice") eq(rows[1].why[1], "explanation=sound")
    eq(#Search.run("kind:setting", 0, 0, 10, env), 2)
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
test("the log names no one's folder: home folders and Steam accounts in paths become ~", function()
    local lines, printed = {}, {}
    Log.sink = function(text) lines[#lines + 1] = Json.decode(text) end
    local realPrint = print
    print = function(s) printed[#printed + 1] = s end
    -- An error from a mod file as the game words it on Windows, through the hook guard.
    Log.guard("paths", function() error("C:\\Users\\Jane Doe\\Zomboid\\mods\\KnoxAtlas\\42\\media\\lua\\client\\KnoxAtlas\\Items.lua:17: boom", 0) end)
    Log.info("manifest", { layout = "KnoxAtlas:/home/rashino/.local/share/Steam/steamapps/workshop/content/108600/3839405735/mods/KnoxAtlas/42:2.2.0",
        mac = "/Users/jdoe/Zomboid/Logs", old = "C:\\Documents and Settings\\bob\\Zomboid", steam = "D:\\Steam\\userdata\\123456789\\108600\\remote",
        plain = "Zomboid/Lua/KnoxAtlas/export-1.txt", word = "the users of the map",
        -- Windows takes any case: these name the same folders.
        upper = "C:/USERS/Alice/mod.lua", oldUpper = "C:\\DOCUMENTS AND SETTINGS\\Bob\\x" })
    print = realPrint
    Log.sink = function() end
    local fault, info
    for _, l in ipairs(lines) do if l.ev == "fault" then fault = l elseif l.ev == "manifest" then info = l end end
    eq(fault.message, "C:\\Users\\~\\Zomboid\\mods\\KnoxAtlas\\42\\media\\lua\\client\\KnoxAtlas\\Items.lua:17: boom")
    eq(info.layout, "KnoxAtlas:/home/~/.local/share/Steam/steamapps/workshop/content/108600/3839405735/mods/KnoxAtlas/42:2.2.0")
    eq(info.mac, "/Users/~/Zomboid/Logs") eq(info.old, "C:\\Documents and Settings\\~\\Zomboid") eq(info.steam, "D:\\Steam\\userdata\\~\\108600\\remote")
    eq(info.plain, "Zomboid/Lua/KnoxAtlas/export-1.txt", "a path in no one's folder is kept") eq(info.word, "the users of the map")
    eq(info.upper, "C:/USERS/~/mod.lua") eq(info.oldUpper, "C:\\DOCUMENTS AND SETTINGS\\~\\x")
    -- The game's console gets the same line.
    local console = table.concat(printed, "\n")
    eq(string.find(console, "Jane", 1, true), nil) assert(string.find(console, "Users\\\\~", 1, true), console)
end)
test("an interaction that ends after its parent does not revive it", function()
    local parent = Log.begin("menu") local child = Log.begin("map.open")
    Log.current = parent parent:finish(true, "done") eq(Log.current, nil)
    Log.current = child child:finish(true, "open") eq(Log.current, nil)
end)
test("a failing hook is reported with state, closes its interaction, rests and is tried again", function()
    local lines = {}
    Log.sink = function(text) lines[#lines + 1] = Json.decode(text) end
    local realPrint = print
    print = function() end
    local calls = 0
    for _ = 1, 20 do Log.guard("bad", function() calls = calls + 1 Log.begin("inner") error("boom") end) end
    print = realPrint
    Log.sink = function() end
    eq(calls, 8) eq(Log.current, nil)
    local fault, reports
    for _, l in ipairs(lines) do if l.ev == "fault" then fault, reports = l, (reports or 0) + 1 end end
    eq(fault.resting, true) assert(fault.message:find("boom")) assert(reports <= 12)
end)
test("failures with successes in between never switch a hook off, nor flood the log", function()
    local lines = 0
    Log.sink = function(text) if text:find('"fault"', 1, true) then lines = lines + 1 end end
    local realPrint = print print = function() end
    local calls = 0
    for i = 1, 200 do Log.guard("sometimes", function() calls = calls + 1 if i % 2 == 0 then error("odd") end end) end
    print = realPrint Log.sink = function() end
    eq(calls, 200) assert(lines <= 12, lines)
end)

-- The real map, when the game is installed -----------------------------------------------
local media = arg and arg[1] ~= "" and arg[1] or nil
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

-- Snapshot packs ---------------------------------------------------------------------------
local Packs = require "KnoxAtlas/Packs"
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
local function readAll(list)
    local step, out = Packs.readJob(lines(list))
    for _ = 1, 1000 do if step() then break end end
    return out
end
test("a pack is taken whole, or refused with the reason and the line", function()
    local good = { manifestLine("a", "la", 1), '{"id":"p1","name":"Gas station","x":10650,"y":9800,"z":0,"cat":"Fuel"}', '{"id":"p2","name":"Pond","x":10700,"y":9850}', '{"end":2}' }
    local out = readAll(good)
    eq(out.problem, nil) eq(out.cols.n, 2) eq(out.cols.cat[1], "fuel", "categories are compared in lower case")
    eq(out.cols.z[2], false, "no floor given is not the ground floor")
    local function refused(list, why, line)
        local o = readAll(list)
        eq(o.cols, nil, why) eq(o.problem, why) if line then eq(o.line, line, why) end
    end
    refused({ good[1], good[2], good[3] }, "cut short", 4)
    refused({ good[1], good[2], '{"end":2}' }, "count")
    refused({ good[1], '{"end":0}' }, "empty")
    refused({ manifestLine("a", "la", 1, { license = "" }), good[2], '{"end":1}' }, "manifest: license", 1)
    refused({ good[1], '{"id":"p1","name":"X","x":10.5,"y":3}', '{"end":1}' }, "place: position", 2)
    refused({ good[1], good[2], good[2], '{"end":2}' }, "place: same id twice", 3)
    refused({ good[1], '{"id":"p1","name":"' .. string.rep("x", 2100) .. '","x":1,"y":1}', '{"end":1}' }, "line too long")
    refused({ good[1], 'print("hi")', '{"end":1}' }, "not JSON")
end)
test("a pack is for a build and maps; one for another is not used", function()
    local m = Packs.manifest(Json.decode(manifestLine("a", "la", 1)))
    eq(Packs.misfit(m, "42.22.2", { "Muldraugh, KY" }), nil)
    eq(Packs.misfit(m, "41.78", { "Muldraugh, KY" }), "build")
    eq(Packs.misfit(m, "420.1", { "Muldraugh, KY" }), "build", "42 is not the start of 420")
    eq(Packs.misfit(m, "42.22.2", { "Other" }), "map")
    local any = Packs.manifest(Json.decode(manifestLine("b", "lb", 1, { maps = { "*" }, domains = { "places", "loot" } })))
    eq(Packs.misfit(any, "42.1", { "Other" }), nil) eq(any.unsupported[1], "loot", "a domain this version cannot read is named")
end)
test("a newer good pack replaces the kept copy; a bad, older or missing one does not", function()
    local function fresh(v) return { manifest = { version = v }, cols = { n = 1 } } end
    local kept = { manifest = { version = 2 }, cols = { n = 1 } }
    eq(Packs.decide(fresh(3), kept), "pack")
    local use, state = Packs.decide(fresh(1), kept) eq(use, "cache") eq(state, "older")
    use, state = Packs.decide({ problem = "count", line = 9 }, kept) eq(use, "cache") eq(state, "stale")
    use, state = Packs.decide({ problem = "count", line = 9 }, nil) eq(use, nil) eq(state, "error")
    use, state = Packs.decide(nil, kept) eq(use, nil, "an uninstalled pack gives nothing") eq(state, "absent")
end)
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
test("places several providers list are one; each field from the provider first for it; mirrors are not corroboration", function()
    loadPacks({
        A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Knox Gas","x":100,"y":200,"cat":"fuel","key":"g1"}', '{"end":1}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"9","name":"Gas Station","x":104,"y":200,"cat":"fuel","key":"g1"}', '{"end":1}' },
        C = { manifestLine("mirror", "up-a", 1), '{"id":"1","name":"Knox Gas","x":100,"y":200,"key":"g1"}', '{"end":1}' },
    }, {}, {})
    eq(#Packs.list, 3)
    local v = Packs.view("alpha", 1)
    eq(v.name, "Knox Gas", "the first provider found comes first") eq(v.x, 100) eq(#v.sources, 3)
    eq(v.independent, 1, "alpha and its mirror are one upstream")
    local other = nil
    for _, o in ipairs(v.others) do if o.field == "name" then other = o end end
    eq(other.value, "Gas Station", "a disagreement is kept") eq(other.from, "beta")
    Packs.prefer("beta", "name")
    v = Packs.view("alpha", 1) eq(v.name, "Gas Station") eq(v.x, 100, "the position still comes from the first for positions")
    Packs.setOn("beta", false)
    v = Packs.view("alpha", 1) eq(v.name, "Knox Gas", "turning a source off takes away only what it gave") eq(#v.sources, 2)
    eq(Packs.find(v.key).name, "Knox Gas", "found again by its key")
    Packs.setOn("beta", true)
end)
test("a bad pack keeps the copy kept of it; one for another map or no longer installed is listed but not used", function()
    local keptRows = { Json.decode(manifestLine("alpha", "up-a", 1, { n = 1 })), { "1", "Kept", 5, 6, false, false, false } }
    loadPacks({
        A = { manifestLine("alpha", "up-a", 2), '{"id":"1","name":"New","x":1,"y":1}', '{"end":5}' },
        M = { manifestLine("elsewhere", "up-e", 1, { maps = { "Other Map" } }), '{"id":"1","name":"Far","x":1,"y":1}', '{"end":1}' },
    }, { alpha = keptRows }, { { id = "gone" } })
    local a = Packs.providers.alpha
    eq(a.state, "stale") eq(a.from, "cache") eq(a.cols.name[1], "Kept") eq(a.why, "count at line 3")
    eq(Packs.providers.elsewhere.state, "quarantined") eq(Packs.providers.elsewhere.cols, nil)
    eq(Packs.providers.gone.state, "absent")
    eq(#Packs.problems(), 3, "every source not giving what it has is reported")
end)
test("the copy kept of a pack reads back as it was", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 4), '{"id":"1","name":"Shop","x":7,"y":8,"z":1,"cat":"food","key":"k"}', '{"id":"2","name":"Hut","x":9,"y":9}', '{"end":2}' } }, {}, {})
    local p = Packs.providers.alpha
    eq(p.save, true, "a pack not kept before is kept")
    local rows, encode = Packs.cacheRows(p)
    local decoded = {}
    for i, r in ipairs(rows) do decoded[i] = Json.decode(Json.encode(encode(r))) end
    local function back(rowsIn)
        local step, out = Packs.fromCacheJob(rowsIn)
        while not step() do end
        return out
    end
    local out = back(decoded)
    local m, c = out.manifest, out.cols
    eq(m.version, 4) eq(c.n, 2) eq(c.z[1], 1) eq(c.z[2], false) eq(c.cat[1], "food") eq(c.key[2], false) eq(out.sum, p.sum, "with its fingerprint")
    local dup = { decoded[1], decoded[2], decoded[2] }
    eq(back(dup).cols, nil, "a kept copy with an id twice is not used")
    decoded[3] = nil
    eq(back(decoded).cols, nil, "a kept copy missing a place is not used")
end)
test("a pack with text after its end, or one key twice, is refused", function()
    local o = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"A","x":1,"y":1}', '{"end":1}', '{"id":"2","name":"B","x":1,"y":1}' })
    eq(o.cols, nil) eq(o.problem, "text after the end")
    o = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"A","x":1,"y":1}', '{"end":1}', '   ' })
    eq(o.problem, nil, "blank lines after the end are fine") eq(o.cols.n, 1)
    o = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"A","x":1,"y":1,"key":"k"}', '{"id":"2","name":"B","x":500,"y":500,"key":"k"}', '{"end":2}' })
    eq(o.problem, "place: same key twice")
end)
test("a pack whose manifest broke falls back to its kept copy, found by the mod it came in", function()
    local keptRows = { Json.decode(manifestLine("alpha", "up-a", 2, { n = 1 })), { "1", "Kept", 5, 6, false, false, false } }
    loadPacks({ A = { manifestLine("alpha", "up-a", 3, { license = "" }), '{"id":"1","name":"New","x":1,"y":1}', '{"end":1}' } },
        { alpha = keptRows }, { { id = "alpha", mod = "A" } })
    local a = Packs.providers.alpha
    eq(a.state, "stale") eq(a.from, "cache") eq(a.cols.name[1], "Kept") eq(a.why, "manifest: license at line 1")
    eq(Packs.providers["?A"], nil, "not listed a second time under no name")
end)
test("a newer pack for another map does not replace a kept copy for this one; a damaged copy is not used", function()
    local keptRows = { Json.decode(manifestLine("alpha", "up-a", 1, { n = 1 })), { "1", "Kept", 5, 6, false, false, false } }
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { maps = { "Elsewhere" } }), '{"id":"1","name":"New","x":1,"y":1}', '{"end":1}' } }, { alpha = keptRows }, {})
    eq(Packs.providers.alpha.state, "stale") eq(Packs.providers.alpha.cols.name[1], "Kept") eq(Packs.providers.alpha.why, "the pack is for another map")
    loadPacks({ A = { manifestLine("alpha", "up-a", 2), '{"id":"1","name":"New","x":1,"y":1}', '{"end":3}' } }, { alpha = keptRows }, {}, { alpha = true })
    eq(Packs.providers.alpha.state, "error", "a kept copy pieced together from what could be read is not a fallback")
end)
test("a changed pack with the same version is kept again; floors that differ are disagreements", function()
    local first = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Shop","x":7,"y":8,"key":"s"}', '{"end":1}' }
    loadPacks({ A = first }, {}, {})
    local p = Packs.providers.alpha
    local rows, encode = Packs.cacheRows(p)
    local kept = {}
    for i, r in ipairs(rows) do kept[i] = Json.decode(Json.encode(encode(r))) end
    loadPacks({ A = first }, { alpha = kept }, {})
    eq(Packs.providers.alpha.save, nil, "the same pack is not written again")
    loadPacks({ A = { first[1], '{"id":"1","name":"Shop!","x":7,"y":8,"key":"s"}', '{"end":1}' } }, { alpha = kept }, {})
    eq(Packs.providers.alpha.save, true, "a pack changed under the same version is kept again")
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Shop","x":7,"y":8,"key":"s"}', '{"end":1}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"9","name":"Shop","x":7,"y":8,"z":2,"key":"s"}', '{"end":1}' } }, {}, {})
    local v = Packs.view("alpha", 1)
    eq(v.z, nil, "the first for positions gave no floor") eq(v.others[1] and v.others[1].field, "place", "the floor beta gives is a disagreement")
end)
test("a merged place is searched on what its providers say together; a missing category is unknown", function()
    index()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Knox Gas","x":100,"y":200,"key":"g"}', '{"id":"2","name":"Hut","x":120,"y":200}', '{"end":2}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"9","name":"Fuel Stop","x":100,"y":200,"cat":"fuel","key":"g"}', '{"end":1}' } }, {}, {})
    local rows = Search.run("kind:listed fuel stop", 0, 0, 10, {})
    eq(#rows, 1, "found by the name beta gives") eq(rows[1].title, "Knox Gas", "shown by the name first for names")
    rows = Search.run("kind:listed source:alpha source:beta", 0, 0, 10, {}) eq(#rows, 1, "listed by both")
    rows = Search.run("kind:listed cat:fuel", 0, 0, 10, {}) eq(#rows, 1, "the category beta gives")
    local step, rowsOut = nil, nil
    local job = Search.job("kind:listed cat:fuel", 0, 0, 10, {})
    while not job.step() do end
    eq(job.unknown, 1, "Hut has no category: not known, not none")
    rows = Search.run("kind:listed", 0, 0, 10, { known = function(x) return x < 110 end })
    eq(#rows, 1, "a listed place where the player has not been is not shown")
    eq(Packs.find("p:alpha:2").name, "Hut", "a place without a key is found again by provider and id")
    eq(Packs.find("k:g").name, "Knox Gas")
    Packs.reset()
end)
test("turning a source off takes it out of the shared keys once the index is rebuilt", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"A","x":1,"y":1,"key":"g"}', '{"end":1}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"1","name":"B","x":1,"y":1,"key":"g"}', '{"end":1}' } }, {}, {})
    local step = Packs.setOn("alpha", false)
    eq(Packs.first("name"), "beta", "the first in use for names")
    while not step() do end
    eq(Packs.byKey.g, "beta\t1", "only beta holds the key") eq(Packs.indexing, nil)
    Packs.reset()
end)
test("listed places are found by name and by source; sources by name", function()
    index()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { name = "Alpha Atlas" }), '{"id":"1","name":"Knox Gas","x":100,"y":200,"cat":"fuel"}', '{"end":1}' } }, {}, {})
    local rows = Search.run("knox gas", 0, 0, 10, {})
    local found = nil
    for _, r in ipairs(rows) do if r.kind == "listed" then found = r end end
    eq(found and found.title, "Knox Gas") eq(found.x, 100)
    rows = Search.run("kind:listed source:alpha", 0, 0, 10, {}) eq(#rows, 1)
    rows = Search.run("kind:listed source:beta", 0, 0, 10, {}) eq(#rows, 0)
    rows = Search.run("kind:source atlas", 0, 0, 10, {}) eq(rows[1] and rows[1].source, "alpha")
    Packs.reset()
end)

test("review: a pack changed in one character has another fingerprint", function()
    local a = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"ABCD","x":1,"y":1}', '{"end":1}' })
    local b = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"ABCE","x":1,"y":1}', '{"end":1}' })
    eq(a.sum ~= b.sum, true)
end)

-- The access ledger, schema and retention of a source (SRC-03) ------------------------------------------------------
local function keptOf(id)
    -- What Game keeps of a provider read well, as the rows the file would hold.
    local p = Packs.providers[id]
    local rows, encode = Packs.cacheRows(p)
    local out = {}
    for i, r in ipairs(rows) do out[i] = Json.decode(Json.encode(encode(r))) end
    return out
end
local DAY = 86400
local place = '{"id":"1","name":"Shop","x":7,"y":8}'
test("a manifest's schema, access statement and retention are checked, never guessed", function()
    local function parse(extra) return Packs.manifest(Json.decode(manifestLine("a", "la", 1, extra))) end
    local m = parse({ schema = 1, retention = 30 })
    eq(m.schema, 1) eq(m.retention, 30) eq(m.access, "owner-published test data")
    m = parse({}) eq(m.schema, 1, "no schema stated is the one this version reads") eq(m.retention, nil, "no retention stated is not zero") eq(Packs.keepDays(m), Packs.KEEP_DAYS)
    eq(Packs.keepDays(parse({ retention = 0 })), 0)
    eq(select(2, parse({ schema = 0 })), "schema") eq(select(2, parse({ schema = 1.5 })), "schema")
    eq(select(2, parse({ retention = -1 })), "retention") eq(select(2, parse({ retention = 4000 })), "retention") eq(select(2, parse({ access = "  " })), "access")
    eq(parse({ access = false }).access, nil, "an access statement may be left out")
end)
test("a source is refused for a schema this version cannot read, or without a basis for using its data", function()
    local function m(extra) return Packs.manifest(Json.decode(manifestLine("a", "la", 1, extra))) end
    eq(Packs.refuse(m({}), nil), nil)
    local state, why = Packs.refuse(m({ schema = Packs.SCHEMA + 1 }), nil)
    eq(state, "incompatible") assert(why:find("schema 2", 1, true), why)
    eq(Packs.refuse(m({ schema = Packs.SCHEMA + 1, access = false }), { approved = 5 }), "incompatible", "allowing a source does not make its data readable")
    state = Packs.refuse(m({ access = false }), nil) eq(state, "unapproved")
    eq(Packs.refuse(m({ access = false }), {}), "unapproved")
    eq(Packs.refuse(m({ access = false }), { approved = 123 }), nil, "allowed by the player")
    eq(Packs.refuse(m({ access = false }), { approved = "earlier" }), nil)
end)
test("a pack in a newer schema is not used, and the kept copy of its older one is", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { schema = 1 }), place, '{"end":1}' } }, {}, {})
    local kept = keptOf("alpha")
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { schema = 2 }), place, '{"end":1}' } }, { alpha = kept }, {})
    local p = Packs.providers.alpha
    eq(p.state, "stale") eq(p.from, "cache") eq(p.manifest.version, 1) assert(p.why:find("schema 2", 1, true), p.why)
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { schema = 2 }), place, '{"end":1}' } }, {}, {})
    p = Packs.providers.alpha
    eq(p.state, "incompatible") eq(p.cols, nil) eq(Packs.usable("alpha"), false) eq(#Packs.problems(), 1, "said among the sources not giving what they have")
end)
test("a source whose provider does not say how its data may be used waits for the player, and the choice is kept", function()
    local pack = { A = { manifestLine("alpha", "up-a", 1, { access = false }), place, '{"end":1}' } }
    loadPacks(pack, {}, {}, nil, { now = 1000, workshop = function() return 777 end })
    local p = Packs.providers.alpha
    eq(p.state, "unapproved") eq(p.cols, nil) eq(Packs.usable("alpha"), false)
    eq(Packs.ledger.alpha.approved, nil)
    -- The player allows it; it is read again with the choice and the ledger as saved.
    Packs.approve("alpha", 1500)
    local rows = Packs.settingsRows()
    local saved
    for _, r in ipairs(rows) do if r.id == "alpha" then saved = r end end
    eq(saved.approved, 1500) eq(saved.since, 1000) eq(saved.workshop, "777") eq(saved.mod, "A")
    eq(Packs.acceptSetting(saved), saved, "what is saved reads back as valid")
    loadPacks(pack, {}, rows, nil, { now = 2000 })
    eq(Packs.providers.alpha.state, "ok") eq(Packs.usable("alpha"), true)
    eq(Packs.ledger.alpha.since, 1000, "first seen stays first seen") eq(Packs.ledger.alpha.read, 2000, "last read moves") eq(Packs.ledger.alpha.firstVersion, 1)
end)
test("a source in use before sources had a ledger counts as allowed, and says so", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { access = false }), place, '{"end":1}' } }, {}, { { id = "alpha", mod = "A", version = 1 } }, nil, { now = 5000 })
    eq(Packs.providers.alpha.state, "ok") eq(Packs.ledger.alpha.approved, "earlier") eq(Packs.ledger.alpha.since, 5000)
    eq(Packs.acceptSetting({ id = "x", approved = "later" }), nil) eq(Packs.acceptSetting({ id = 5 }), nil) eq(Packs.acceptSetting({ id = "x", schema = 0 }), nil)
    eq(Packs.acceptSetting({ id = "x", retention = 5000 }), nil) eq(Packs.acceptSetting({ first = "name", ids = { "a", 3 } }), nil)
    eq(Packs.acceptSetting({ first = "name", ids = { "a", "b" } }) ~= nil, true)
end)
test("a provider that allows no copy has none kept, and one that exists is not used and is emptied", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 0 }), place, '{"end":1}' } }, {}, {}, nil, { now = 100 })
    local p = Packs.providers.alpha
    eq(p.state, "ok") eq(p.save, nil, "nothing is written") eq(p.purge, nil)
    -- A copy from before the provider said so: not used while the pack is broken, and let go.
    local kept = keptOf("alpha")
    kept[1].retention = nil
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { retention = 0 }), place, '{"end":9}' } }, { alpha = kept }, {}, nil, { now = 100 })
    p = Packs.providers.alpha
    eq(p.purge, true) eq(p.state, "error", "the pack is broken and the copy may not be used") eq(p.cols, nil)
end)
test("a kept copy is let go once its pack has been away longer than the provider allows, the source and the choices stay", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 10 }), place, '{"end":1}' } }, {}, {}, nil, { now = 1000 })
    local kept = keptOf("alpha")
    eq(kept[1].retention, 10, "the copy carries the provider's retention")
    local rows = Packs.settingsRows()
    -- Ten days and a second later: past it. The pack is not installed any more.
    loadPacks({}, { alpha = kept }, rows, nil, { now = 1000 + 10 * DAY + 1 })
    local p = Packs.providers.alpha
    eq(p.state, "absent") eq(p.purge, true) eq(p.cols, nil) assert(p.why:find("dropped after 10 days", 1, true), p.why)
    eq(Packs.ledger.alpha.expired, 1000 + 10 * DAY + 1)
    -- On the tenth day exactly it is still kept.
    loadPacks({}, { alpha = kept }, rows, nil, { now = 1000 + 10 * DAY })
    eq(Packs.providers.alpha.purge, nil)
    -- With nothing stated the limit is the default; a copy kept before the ledger starts its clock at the ledger.
    loadPacks({ A = { manifestLine("beta", "up-b", 1), place, '{"end":1}' } }, {}, {}, nil, { now = 0 })
    local keptBeta = keptOf("beta")
    loadPacks({}, { beta = keptBeta }, { { id = "beta", mod = "A", version = 1 } }, nil, { now = 50 * DAY })
    eq(Packs.providers.beta.purge, nil, "a ledger that begins now has not run out")
    eq(Packs.ledger.beta.read, 50 * DAY)
    loadPacks({}, { beta = keptBeta }, { { id = "beta", mod = "A", version = 1, since = 0, read = 0 } }, nil, { now = Packs.KEEP_DAYS * DAY + 1 })
    eq(Packs.providers.beta.purge, true)
end)
test("the schema, access and retention a provider states are kept in the copy and in the ledger", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 3, { schema = 1, access = "own survey", retention = 45 }), place, '{"end":1}' } }, {}, {}, nil, { now = 9 })
    local l = Packs.ledger.alpha
    eq(l.access, "own survey") eq(l.schema, 1) eq(l.retention, 45) eq(l.since, 9) eq(l.read, 9)
    local m = Packs.manifest(keptOf("alpha")[1])
    eq(m.access, "own survey") eq(m.schema, 1) eq(m.retention, 45)
end)

test("a source whose copy was let go keeps its ledger and the player's choices, now and in later sessions", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 10 }), place, '{"end":1}' } }, {}, { { id = "alpha", mod = "A", off = true, since = 1000, read = 1000 } }, nil, { now = 1000 })
    local kept = keptOf("alpha")
    local rows = Packs.settingsRows()
    eq(rows[1].off, true)
    loadPacks({}, { alpha = kept }, rows, nil, { now = 1000 + 11 * DAY })
    eq(Packs.providers.alpha.purge, true)
    rows = Packs.settingsRows()
    local saved
    for _, r in ipairs(rows) do if r.id == "alpha" then saved = r end end
    assert(saved, "the row of the source is still saved")
    eq(saved.off, true, "turned off stays off") eq(saved.since, 1000) eq(saved.expired, 1000 + 11 * DAY) eq(saved.mod, "A") eq(Packs.acceptSetting(saved), saved)
    -- A later session: nothing kept, no pack. Still known, still off, still not forgotten.
    loadPacks({}, {}, rows, nil, { now = 1000 + 20 * DAY })
    rows = Packs.settingsRows()
    saved = nil
    for _, r in ipairs(rows) do if r.id == "alpha" then saved = r end end
    assert(saved and saved.off == true and saved.since == 1000, "kept across sessions")
    -- The pack comes back: its choices are as they were.
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { retention = 10 }), place, '{"end":1}' } }, {}, rows, nil, { now = 1000 + 30 * DAY })
    eq(Packs.settings.off.alpha, true) eq(Packs.ledger.alpha.since, 1000)
end)
test("a pack that is installed but cannot be read does not keep serving a copy past what the provider allows", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 10 }), place, '{"end":1}' } }, {}, {}, nil, { now = 1000 })
    local kept, rows = keptOf("alpha"), Packs.settingsRows()
    local broken = { A = { manifestLine("alpha", "up-a", 2, { retention = 10 }), place, '{"end":9}' } }
    loadPacks(broken, { alpha = kept }, rows, nil, { now = 1000 + 5 * DAY })
    eq(Packs.providers.alpha.state, "stale") eq(Packs.providers.alpha.cols ~= nil, true, "within the ten days the copy stands in")
    loadPacks(broken, { alpha = kept }, rows, nil, { now = 1000 + 11 * DAY })
    eq(Packs.providers.alpha.state, "error") eq(Packs.providers.alpha.cols, nil) eq(Packs.providers.alpha.purge, true, "past them it is not used and is emptied")
end)
test("what a source's pack stops saying is said: a copy that stands in for a pack with no access statement can still be allowed", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), place, '{"end":1}' } }, {}, {}, nil, { now = 1 })
    local kept = keptOf("alpha")
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { access = false }), place, '{"end":1}' } }, { alpha = kept }, {}, nil, { now = 2 })
    local p = Packs.providers.alpha
    eq(p.state, "stale") eq(p.refused, "unapproved", "the newer pack was refused, and the source says so")
end)
test("a source the player had turned off before the ledger is not counted as allowed", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { access = false }), place, '{"end":1}' } }, {}, { { id = "alpha", mod = "A", version = 1, off = true } }, nil, { now = 5 })
    eq(Packs.ledger.alpha.approved, nil) eq(Packs.providers.alpha.state, "unapproved")
end)

-- Journal ---------------------------------------------------------------------------------
local Journal = require "KnoxAtlas/Journal"
test("the journal keeps changes between visits as intervals, lets old ones go, and reads back", function()
    Journal.reset()
    local rec = { key = "c1", x = 5, y = 6, z = 0, name = "Crate" }
    Journal.add(rec, { at = 100, since = 40, added = { ["Base.Axe"] = 1 }, removed = { ["Base.Nails"] = 3, ["Base.Saw"] = 1 } }, 100, 28)
    local e = Journal.recent(1)[1]
    eq(e.since, 40) eq(e.at, 100, "between the visit before and the one that found it") eq(e.gained, 1) eq(e.lost, 4)
    Journal.add(rec, { at = 900, since = 100, added = {}, removed = { ["Base.Axe"] = 1 } }, 900, 28)
    eq(#Journal.entries, 1, "28 days is 672 hours: the change at hour 100 is let go at hour 900") eq(Journal.entries[1].at, 900)
    Journal.reset()
    for i = 1, Journal.MOST + 5 do Journal.add(rec, { at = i, since = i - 1, added = {}, removed = {} }, i, nil) end
    eq(#Journal.entries, Journal.MOST, "never more than the most kept") eq(Journal.entries[1].at, 6, "the oldest go first")
    local rows = Journal.rows()
    rows[#rows + 1] = { t = "change", at = "soon", since = 1, key = "x", x = 1, y = 1, added = {}, removed = {} }
    Journal.load(rows)
    eq(#Journal.entries, Journal.MOST, "a row that makes no sense is not read") eq(Journal.recent(1)[1].at, Journal.MOST + 5)
    Journal.reset()
end)
test("a reminder is told once when it comes due, and can be dismissed", function()
    Journal.reset()
    local r = Journal.remind("Shed", 10.6, 20.2, 48)
    eq(r.x, 10) eq(#Journal.due(47), 0, "not yet")
    eq(#Journal.due(48), 1) eq(#Journal.due(60), 0, "told once")
    Journal.load(Journal.rows())
    eq(Journal.reminders[1].told, true, "kept as told") eq(Journal.remind("Hut", 1, 1, 5).id, 2, "ids are not given twice")
    eq(Journal.dismiss(Journal.reminders[1]), true) eq(#Journal.reminders, 1)
    Journal.reset()
end)

-- Transformations and gaps, apart from net changes (PRD 9: "Observable changes") ---------------------------------
test("what the game turns into something else by itself is not counted as one thing removed and another added", function()
    -- Three ice creams before; two melted ones, nails and the axe now. Food.updateRotting swaps a rotten item for its
    -- ReplaceOnRotten type, so two of the three are the melted ones; the third was taken.
    local added, removed, became = Memory.settle({ Ice = 3, Axe = 1 }, { Melted = 2, Axe = 1, Nail = 4 }, { Ice = "Melted" })
    eq(became["Ice>Melted"], 2) eq(removed.Ice, 1) eq(added.Melted, nil) eq(added.Nail, 4) eq(Util.count(became), 1)
    -- The target must really have arrived: a removal alone is only a removal.
    added, removed, became = Memory.settle({ Ice = 3 }, {}, { Ice = "Melted" })
    eq(removed.Ice, 3) eq(Util.isEmpty(became), true)
    -- More melted ones than ice creams that went: only as many as went are transformations.
    added, removed, became = Memory.settle({ Ice = 1, Melted = 1 }, { Melted = 4 }, { Ice = "Melted" })
    eq(became["Ice>Melted"], 1) eq(added.Melted, 2) eq(removed.Ice, nil)
    -- Nothing declared, nothing claimed.
    added, removed, became = Memory.settle({ Ice = 1 }, { Melted = 1 }, nil)
    eq(removed.Ice, 1) eq(added.Melted, 1) eq(Util.isEmpty(became), true)
end)
test("a visit that finds only melted food is a transformation, with no new contents for the revisit model", function()
    Memory.reset() Journal.reset()
    Memory.observe(seen({ Ice = 2 }, 10, { becomes = { Ice = "Melted" } }), true)
    local r, change = Memory.observe(seen({ Melted = 2 }, 50), true)
    eq(Util.isEmpty(change.added), true) eq(Util.isEmpty(change.removed), true) eq(change.became["Ice>Melted"], 2)
    local e = Journal.add(r, change, 50, nil)
    eq(#Journal.entries, 1, "no change entry beside it: nothing was added or removed") eq(e.kind, "transform") eq(e.turned, 2) eq(e.since, 10) eq(e.at, 50)
    -- A change that is both: two entries, each of its own kind.
    Memory.observe(seen({ Ice = 1, Melted = 2 }, 60, { becomes = { Ice = "Melted" } }), true)
    r, change = Memory.observe(seen({ Melted = 3, Nail = 1 }, 90), true)
    Journal.add(r, change, 90, nil)
    eq(#Journal.entries, 3) eq(Journal.entries[2].kind, "change") eq(Journal.entries[2].gained, 1) eq(Journal.entries[3].kind, "transform")
    Journal.load(Journal.rows())
    eq(#Journal.entries, 3, "all kinds are read back") eq(Journal.entries[3].became["Ice>Melted"], 1)
    Memory.reset() Journal.reset()
end)
test("what the game declared a container's food becomes is kept with it and read back checked", function()
    files = {} Store.open(1) Memory.reset()
    Memory.observe(seen({ Ice = 2 }, 1, { becomes = { Ice = "Melted" } }), true)
    Memory.save() Memory.load()
    eq(Memory.find("10,10,0:crate:0", 10, 10).becomes.Ice, "Melted")
    local row = { key = "k", x = 1, y = 1, type = "crate", items = { Ice = 1 }, becomes = { Ice = 5 }, at = 1 }
    local dir = "KnoxAtlas/" .. Store.world .. "/"
    files[dir .. "cells.txt"] = '{"cell":"0_0"}\n#end'
    files[dir .. "seen-0_0.txt"] = Json.encode(row) .. "\n#end"
    Memory.load()
    eq(Memory.find("k", 1, 1).becomes, nil, "a declaration that is not type to type is not kept")
end)
test("a span nobody saw is a gap of its own, once, and only when it is long enough to matter", function()
    Journal.reset()
    eq(Journal.session(100, 100.5, true), nil, "half an hour is not a gap") eq(Journal.session(nil, 50, true), nil, "nothing stamped before: nothing known")
    local g = Journal.session(100, 172, true)
    eq(g.kind, "gap") eq(g.why, "away") eq(g.since, 100) eq(g.at, 172)
    eq(Journal.session(100, 172, true), g, "the same span is not told twice")
    eq(Journal.session(200, 400, false).why, "unrecorded", "in single player the world did not go on without you: the game ended without a save")
    eq(Journal.gap({ why = "because", since = 1, at = 2 }, 2, nil), nil, "only the reasons the journal knows")
    eq(Journal.gap({ why = "away", since = 5, at = 2 }, 2, nil), nil)
    local u = Journal.gap({ why = "unsynced", since = 300, at = 305, key = "1,1,0:crate:0", x = 1, y = 1, z = 0, name = "crate" }, 305, nil)
    eq(u.key, "1,1,0:crate:0")
    eq(Journal.gap({ why = "unsynced", since = 300, at = 310, key = "1,1,0:crate:0", x = 1, y = 1, z = 0 }, 310, nil), u, "the same container from the same last sight is one gap")
    -- A change whose interval spans 90 to 180 holds the first gap (100 to 172) but not the one of one container.
    eq(#Journal.gapsWithin(90, 180), 1) eq(Journal.gapsWithin(90, 180)[1].since, 100) eq(#Journal.gapsWithin(172, 180), 0, "a gap that ended when the interval began does not touch it")
    Journal.load(Journal.rows())
    eq(#Journal.entries, 3, "kept") eq(Journal.entries[1].why, "away") eq(Journal.entries[2].key, "1,1,0:crate:0")
    local rows = Journal.rows()
    rows[#rows + 1] = { t = "gap", at = 5, since = 1, why = "nonsense" }
    rows[#rows + 1] = { t = "transform", at = 5, since = 1, key = "k", x = 1, y = 1, became = { a = "text" } }
    eq(Journal.accept(rows[#rows]), nil, "a transformation whose count is not a number is set aside") eq(Journal.accept(rows[#rows - 1]), nil)
    Journal.reset()
end)

-- Revisits ---------------------------------------------------------------------------------
local Revisit = require "KnoxAtlas/Revisit"
test("revisit groups: a Beta(1,1) mean, one outcome per building and window, rules generations apart", function()
    Revisit.reset()
    local key = Revisit.groupKey(Revisit.generation({ interval = 0, maxItems = 5, seenHours = 0 }), false, "kitchen", 30)
    eq(Revisit.estimate(key), 0.5, "no evidence: the prior's half")
    eq(Revisit.observe(key, "b1", 100, true), "counted")
    eq(Revisit.observe(key, "b1", 110, true), "correlated", "the same building in the same day is the same evidence")
    eq(Revisit.observe(key, "b1", 130, false), "counted", "the next day is another window")
    eq(Revisit.observe(Revisit.groupKey(Revisit.generation({ interval = 0, maxItems = 5, seenHours = 0 }), false, "bedroom", 30), "b1", 135, true), "correlated",
        "another room in the same building and day is the same refill")
    local p, n = Revisit.estimate(key)
    near(p, 2 / 4, 1e-9, "(1 + 1) / (2 + 2)") eq(n, 2)
    local other = Revisit.groupKey(Revisit.generation({ interval = 24, maxItems = 5, seenHours = 0 }), false, "kitchen", 30)
    eq(other ~= key, true) eq(select(2, Revisit.estimate(other)), 0, "a new rules generation starts with nothing")
    eq(Revisit.groupKey("g", false, "kitchen", 30) ~= Revisit.groupKey("g", true, "kitchen", 30), true, "single player and multiplayer apart")
    eq(Revisit.bucket(23), 1) eq(Revisit.bucket(24), 2) eq(Revisit.bucket(5000), 5)
end)
test("revisit advice is words until enough outcomes, buildings and windows, and forecasts beating a half", function()
    Revisit.reset()
    local key = "g|sp|kitchen|2"
    eq(Revisit.advice(key).text, "revisit_sparse")
    -- 120 outcomes, 30 buildings, 12 windows, new contents 4 times in 5: forecasts learn it.
    for i = 1, 120 do Revisit.observe(key, "b" .. (i % 30), i * 24, i % 5 ~= 0) end
    local a = Revisit.advice(key)
    eq(a.text, "revisit_likely") eq(Revisit.calibrated(key), true)
    near(a.p, 80, 1, "about 4 in 5, as a percentage now")
    local other = "h|sp|kitchen|2"
    for i = 1, 10 do Revisit.observe(other, "z", 10000 + i * 24, i % 2 == 0) end
    eq(Revisit.calibrated(other), false, "outcomes under other rules do not calibrate these")
    Revisit.reset()
    for i = 1, 120 do Revisit.observe(key, "only", i * 24, i % 5 ~= 0) end
    eq(Revisit.calibrated(key), false, "one building is not enough, however many visits") eq(Revisit.advice(key).p, nil)
    local rows = Revisit.rows()
    Revisit.load(rows)
    eq(select(2, Revisit.estimate(key)), 120, "kept") eq(Revisit.scope(key).nb, 1)
    eq(Revisit.observe(key, "only", 120 * 24, true), "correlated", "a building and day already counted is not counted again after a reload")
    Revisit.reset()
end)

-- Pooling across groups, world generations and rules followed during play (RSP-09, RSP-12, DAT-02) ----------------
-- A scope with enough evidence across buildings and windows, and groups of given outcomes, as saved rows.
local function pooled(groups, scope)
    local rows = { { t = "scope", id = scope or "g|sp", n = 100, brier = 0, base = 0, buildings = { "a", "b", "c", "d" }, windows = { 1, 2, 3 } } }
    -- Each group's outcomes came from two windows (as saved since pooling counts the windows
    -- of the outcomes it borrows), unless the test says otherwise.
    for key, sf in pairs(groups) do rows[#rows + 1] = { t = "group", key = key, s = sf[1], f = sf[2], w = sf[3] or { 1, 2 } } end
    Revisit.load(rows)
end
test("a sparse group borrows from compatible groups beside it, with a prior worth a few outcomes only", function()
    -- Three kinds of room at the same elapsed time found new contents 8, 6 and 7 times in 10. Together 21 in 30:
    -- a Beta(1, 1) prior makes their mean (1 + 21) / (2 + 30) = 22/32 = 0.6875, worth 30 / 5 = 6 outcomes.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 } })
    local pool = Revisit.pool("g|sp|garage|2")
    eq(pool.state, "pooled") near(pool.mean, 0.6875, 1e-9) near(pool.strength, 6, 1e-9) eq(pool.outcomes, 30) eq(pool.groups, 3)
    -- Agreement check: Q = 2 * (8 - 7)^2 / (10 * 0.7 * 0.3) = 0.952 against 5.991 (chi-square, 2 degrees of freedom).
    near(pool.q, 2 / 2.1, 1e-9)
    local p, n = Revisit.estimate("g|sp|garage|2")
    near(p, 0.6875, 1e-9, "no outcomes of its own: the prior's mean") eq(n, 0)
    Revisit.groups["g|sp|garage|2"] = { s = 1, f = 1 }
    Revisit.members["g|sp|*|2"]["g|sp|garage|2"] = true
    -- (6 * 0.6875 + 1) / (6 + 2) = 5.125 / 8, not the (1 + 1) / (2 + 2) = 0.5 of a Beta(1, 1) prior.
    p, n = Revisit.estimate("g|sp|garage|2")
    near(p, 0.640625, 1e-9) eq(n, 2)
    -- The group's own outcomes are not also the prior's: asking about a member leaves it out; and
    -- the garage's 2 are too few to test, so they do not lend either: bedroom 10 + store 10.
    eq(Revisit.pool("g|sp|kitchen|2").outcomes, 20)
    -- A group in another time bucket, mode or rules generation is not a sibling.
    eq(Revisit.pool("g|sp|garage|3").state, "own") eq(Revisit.pool("g|mp|garage|2").state, "own") eq(Revisit.pool("h|sp|garage|2").state, "own")
    Revisit.reset()
end)
test("a group that agrees with the others is pooled with them; one that does not is split off and the answer widened", function()
    -- Siblings 8, 6 and 7 in 10 and this group 9 in 10: p-bar = 30 / 40 = 0.75, Q = (0.25 + 2.25 + 0.25 + 2.25) / 1.875 = 2.667 against 7.815.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 }, ["g|sp|garage|2"] = { 9, 1 } })
    local pool = Revisit.pool("g|sp|garage|2")
    eq(pool.state, "pooled") near(pool.q, 2.6667, 1e-3)
    near((Revisit.estimate("g|sp|garage|2")), (6 * 0.6875 + 9) / (6 + 10), 1e-9, "(6 * 22/32 + 9) / 16")
    -- Siblings 9, 1 and 5 in 10: p-bar = 0.5, Q = (16 + 16 + 0) / 2.5 = 12.8 against 5.991: they are not one model.
    pooled({ ["g|sp|kitchen|2"] = { 9, 1 }, ["g|sp|bedroom|2"] = { 1, 9 }, ["g|sp|store|2"] = { 5, 5 } })
    pool = Revisit.pool("g|sp|garage|2")
    eq(pool.state, "split") near(pool.q, 12.8, 1e-9)
    near((Revisit.estimate("g|sp|garage|2")), 0.5, 1e-9, "a split group borrows nothing")
    eq(Revisit.advice("g|sp|garage|2").text, "revisit_conflict", "and has no estimate of its own to give yet")
    Revisit.groups["g|sp|garage|2"] = { s = 12, f = 0 }
    Revisit.members["g|sp|*|2"]["g|sp|garage|2"] = true
    local a = Revisit.advice("g|sp|garage|2")
    eq(a.conflict, true) eq(a.p, nil, "no percentage while the groups disagree, however well calibrated") eq(a.text, "revisit_likely")
    Revisit.reset()
end)
test("pooling needs enough groups, outcomes, buildings and windows, and says words, never a percentage, for what it borrowed", function()
    -- One sibling only: nothing is borrowed.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 } })
    eq(Revisit.pool("g|sp|garage|2").state, "own")
    -- Two siblings with 4 outcomes between them: not enough.
    pooled({ ["g|sp|kitchen|2"] = { 3, 1 }, ["g|sp|bedroom|2"] = { 0, 0 } })
    eq(Revisit.pool("g|sp|garage|2").state, "own")
    -- Enough outcomes from one building and one window: a crowd in one place is one piece of evidence.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 } })
    Revisit.scores["g|sp"].buildings, Revisit.scores["g|sp"].nb, Revisit.scores["g|sp"].nw = { a = true }, 1, 1
    eq(Revisit.pool("g|sp|garage|2").state, "own")
    Revisit.scores["g|sp"].nb, Revisit.scores["g|sp"].nw = 4, 3
    local a = Revisit.advice("g|sp|garage|2")
    eq(a.text, "revisit_pooled_likely") eq(a.pooled, true) eq(a.n, 30) eq(a.p, nil, "words only: the numbers are the others'")
    -- What a group borrowed is there only while it has little of its own: its own ten outcomes speak for themselves.
    Revisit.groups["g|sp|garage|2"] = { s = 8, f = 2 }
    Revisit.members["g|sp|*|2"]["g|sp|garage|2"] = true
    eq(Revisit.advice("g|sp|garage|2").text, "revisit_likely")
    Revisit.reset()
end)
test("pooled groups are the same after saving and loading, and a let-go group leaves its parent", function()
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 } })
    local rows = Revisit.rows()
    Revisit.load(rows)
    near(Revisit.pool("g|sp|garage|2").mean, 0.6875, 1e-9)
    local most = Revisit.MOST_GROUPS
    Revisit.MOST_GROUPS = 3
    -- A fourth group under other rules makes room by letting go of one of those: the other-scope one first.
    Revisit.observe("h|sp|kitchen|2", "bx", 1, true)
    Revisit.MOST_GROUPS = most
    local left = 0
    for _ in pairs(Revisit.members["g|sp|*|2"] or {}) do left = left + 1 end
    eq(left, 2, "the group that was let go is no longer anyone's sibling")
    Revisit.reset()
end)
test("a changed world starts a new generation, apart from the old, and unknown is not a change", function()
    Revisit.reset()
    local rules = { interval = 168, maxItems = 5, seenHours = 0 }
    eq(Revisit.generation(rules), "168/5/0", "generation 0 keeps the key evidence was kept under before")
    eq((Revisit.noteWorld({ maps = "Muldraugh, KY", seed = "abc", cells = "0,0,5,5" })), "first")
    Revisit.observe(Revisit.groupKey(Revisit.generation(rules), false, "kitchen", 30), "b1", 100, true)
    local old = Revisit.groupKey(Revisit.generation(rules), false, "kitchen", 30)
    eq((Revisit.noteWorld({ maps = "Muldraugh, KY", seed = "abc", cells = "0,0,5,5" })), "same")
    eq((Revisit.noteWorld({ maps = "Muldraugh, KY" })), "same", "a multiplayer client cannot read the seed: not known is not changed")
    eq(Revisit.world.seed, "abc", "and what was known stays known")
    local result, changed = Revisit.noteWorld({ maps = "Muldraugh, KY;Riverside, KY", seed = "abc" })
    eq(result, "changed") eq(table.concat(changed, ","), "maps") eq(Revisit.worldEpoch, 1)
    eq(Revisit.generation(rules), "168/5/0/w1")
    local new = Revisit.groupKey(Revisit.generation(rules), false, "kitchen", 30)
    eq(select(2, Revisit.estimate(new)), 0, "the new generation starts with nothing") eq(select(2, Revisit.estimate(old)), 1, "and the old one is kept, not deleted")
    result, changed = Revisit.noteWorld({ maps = "Muldraugh, KY;Riverside, KY", seed = "other" })
    eq(result, "changed") eq(changed[1], "seed") eq(Revisit.generation(rules), "168/5/0/w2")
    Revisit.load(Revisit.rows())
    eq(Revisit.worldEpoch, 2, "kept") eq(Revisit.world.seed, "other") eq(select(2, Revisit.estimate(old)), 1)
    eq(Revisit.accept({ t = "world", epoch = -1 }), nil) eq(Revisit.accept({ t = "world", epoch = 1, maps = 5 }), nil)
    Revisit.reset()
    eq(Revisit.worldEpoch, 0, "starting over is a new history")
end)
test("a container seen under another world generation is a new baseline, not a change", function()
    Memory.reset()
    Memory.observe(seen({ Axe = 1 }, 10), true)
    local r, change, old, rebased = Memory.observe(seen({ Nail = 5 }, 50, { epoch = 1 }), true)
    eq(change, nil) eq(rebased, true) eq(r.epoch, 1) eq(r.change, nil) eq(old.items.Axe, 1)
    r, change, old, rebased = Memory.observe(seen({ Nail = 7 }, 90, { epoch = 1 }), true)
    eq(rebased, false) eq(change.added.Nail, 2, "compared again from the visit after")
    Memory.reset()
end)
test("a change in the loot rules, during play or between sessions, is noticed and separates evidence", function()
    Revisit.reset()
    local rules = { interval = 168, maxItems = 5, seenHours = 0, construction = true, safehouse = false }
    eq((Revisit.noteRules(rules)), "first")
    eq((Revisit.noteRules(rules)), "same")
    eq((Revisit.noteRules({ interval = 168, maxItems = 5, seenHours = 0, safehouse = false })), "same", "an option that cannot be read now is not a change")
    local result, changed = Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = true, safehouse = false })
    eq(result, "changed") eq(table.concat(changed, ","), "interval") eq(Revisit.rulesEpoch, 0, "the interval is in a group's key already")
    eq(Revisit.generation({ interval = 72, maxItems = 5, seenHours = 0 }), "72/5/0")
    result, changed = Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = false, safehouse = false })
    eq(result, "changed") eq(changed[1], "construction") eq(Revisit.rulesEpoch, 1, "what the construction rule says is not in the key: a generation of its own")
    eq(Revisit.generation({ interval = 72, maxItems = 5, seenHours = 0 }), "72/5/0/r1")
    Revisit.load(Revisit.rows())
    eq(Revisit.rulesEpoch, 1) eq(Revisit.rulesSeen.construction, false) eq((Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = false, safehouse = false })), "same", "a change between sessions is noticed against what was kept")
    eq((Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = false, safehouse = true })), "changed")
    eq(Revisit.rulesEpoch, 2)
    eq(Revisit.accept({ t = "rules", epoch = 1, construction = "yes" }), nil)
    Revisit.reset()
end)
test("every change of the loot rules, A to B and back to A, is a new serial; a changed world does not throw away what was weighed about the interval", function()
    Revisit.reset()
    local a = { interval = 168, maxItems = 5, seenHours = 0, construction = true, safehouse = false }
    local b = { interval = 72, maxItems = 5, seenHours = 0, construction = true, safehouse = false }
    eq((Revisit.noteRules(a)), "first") eq(Revisit.rulesSerial, 0)
    eq((Revisit.noteRules(b)), "changed") eq(Revisit.rulesSerial, 1)
    eq((Revisit.noteRules(a)), "changed") eq(Revisit.rulesSerial, 2, "the same numbers again are not the same time")
    eq((Revisit.noteRules(a)), "same") eq(Revisit.rulesSerial, 2)
    Revisit.load(Revisit.rows())
    eq(Revisit.rulesSerial, 2, "kept")
    Revisit.reset()
    Revisit.weigh(100, true) Revisit.weigh(100, true)
    local n = Revisit.hypo.n
    Revisit.noteWorld({ maps = "A" }) Revisit.noteWorld({ maps = "B" })
    eq(Revisit.hypo.n, n, "what was weighed is kept: the interval is a rule of the server, not of how the world was generated")
    Revisit.reset()
end)
test("a generation that is no longer used does not leave its scores behind, nor an empty parent", function()
    Revisit.reset()
    local most = Revisit.MOST_GROUPS
    Revisit.MOST_GROUPS = 2
    Revisit.observe("old|sp|kitchen|2", "b1", 1, true)
    Revisit.observe("new|sp|kitchen|2", "b1", 30, true)
    eq(Revisit.scores["old|sp"] ~= nil, true) eq(Revisit.members["old|sp|*|2"] ~= nil, true)
    -- A third group: past the most, the one of the other generation goes, and with it its scope and parent.
    Revisit.observe("new|sp|bedroom|2", "b2", 60, false)
    Revisit.MOST_GROUPS = most
    eq(Revisit.groups["old|sp|kitchen|2"], nil) eq(Revisit.scores["old|sp"], nil) eq(Revisit.members["old|sp|*|2"], nil)
    eq(Revisit.scores["new|sp"] ~= nil, true, "the scope being used keeps its scores") eq(Revisit.scores["new|sp"].n, 3 - 1)
    -- A scope with scores but no group left in a saved file is not read back.
    local rows = Revisit.rows()
    rows[#rows + 1] = { t = "scope", id = "stray|sp", n = 5, brier = 1, base = 1, buildings = { "x" }, windows = { 1 } }
    Revisit.load(rows)
    eq(Revisit.scores["stray|sp"], nil) eq(Revisit.scores["new|sp"] ~= nil, true)
    Revisit.reset()
end)

-- Travel statistics ------------------------------------------------------------------------
local Travel = require "KnoxAtlas/Travel"
test("running mean and spread match the plain formulas, and forget past the cap", function()
    local s = Travel.new()
    for _, x in ipairs({ 2, 4, 4, 4, 5, 5, 7, 9 }) do Travel.add(s, x) end
    -- Mean 5; sample variance 32 / 7.
    near(s.mean, 5, 1e-9) near(Travel.sd(s), math.sqrt(32 / 7), 1e-9)
    local c = Travel.new()
    for _ = 1, Travel.CAP do Travel.add(c, 1) end
    Travel.add(c, 1 + Travel.CAP)
    eq(c.n, Travel.CAP, "the count stops at the cap") near(c.mean, 2, 1e-9, "a new sample weighs 1/CAP: 1 + 50/50")
end)
test("fuel is learned per context and falls back to the vehicle; the range has two ends", function()
    Travel.load({})
    eq(Travel.context("Car", true, 150), "Car|tow|heavy") eq(Travel.context("Car", false, 10), "Car")
    Travel.addFuel("Car", 0.002)
    eq(Travel.fuelFor("Car", true, 0), nil, "towing costs more: driving alone does not stand in for it")
    local s, from = Travel.fuelFor("Car", false, 0) eq(from, "vehicle") near(s.mean, 0.002, 1e-12)
    for _, per in ipairs({ 0.004, 0.005, 0.006 }) do Travel.addFuel("Car|tow", per) end
    s, from = Travel.fuelFor("Car", true, 0) eq(from, "context") near(s.mean, 0.005, 1e-12)
    local est, lo, hi = Travel.range(10, s)
    near(est, 2000, 1e-6) near(lo, 10 / 0.006, 1e-6, "one spread (0.001) dearer") near(hi, 10 / 0.004, 1e-6)
    Travel.load(Travel.rows())
    eq(Travel.fuel["Car|tow"].n, 3, "kept")
end)
test("legs timed make an interval around the expected time only after five", function()
    Travel.load({})
    for _ = 1, 4 do Travel.addLeg(100, 120) end
    eq(Travel.interval(100), nil, "four legs say nothing yet")
    Travel.addLeg(100, 120)
    local lo, hi = Travel.interval(100)
    -- Every leg took a fifth longer; the spread is held at 0.1 at least, and the next leg's
    -- interval is t(4 df) = 2.132 times that times sqrt(1 + 1/5).
    local w = 2.132 * 0.1 * math.sqrt(1 + 1 / 5)
    near(lo, 120 * math.exp(-w), 1e-6) near(hi, 120 * math.exp(w), 1e-6)
end)
test("leaving the planned way three times near one place becomes a proposal, never a change", function()
    Travel.load({})
    Travel.leftRoute(105, 205) Travel.leftRoute(110, 210)
    eq(#Travel.proposals(), 0)
    Travel.leftRoute(100, 230)
    local p = Travel.proposals()
    eq(#p, 1) eq(p[1].n, 3)
    eq(Travel.dismiss(p[1].key), true) eq(#Travel.proposals(), 0, "dismissed stays dismissed")
    Travel.load({})
end)

test("review: a deleted route's trip is not taken up by a new route of that name; rename keeps it", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Run", { stops = { { id = 1, name = "Q1", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Places.progress.Run = { done = { 1 }, skipped = {} }
    eq(Places.renameRoute("Run", "Jog"), true)
    Places.load() eq(Places.progress.Jog ~= nil, true, "kept under the new name after a reload")
    Places.removeRoute("Jog") eq(Places.progress.Jog, nil)
    Places.load() eq(Places.progress.Jog, nil, "and stays gone")
end)
test("review: saved journal, revisit and travel rows that make no sense are set aside", function()
    eq(Journal.accept({ t = "change", at = 10, since = 20, key = "k", x = 1, y = 1, added = {}, removed = {} }), nil, "a change before its visit")
    eq(Travel.accept({ t = "fuel", key = "Car", n = 3, mean = 1 / 0, m2 = 0 }), nil, "an infinite mean")
    eq(Travel.accept({ t = "fuel", key = "Car", n = 3, mean = 0.004, m2 = 0 }) ~= nil, true)
    eq(Revisit.accept({ t = "group", key = "g", s = -1, f = 0 }), nil)
end)
test("review: a journal entry for a container without a name of its own is named by its kind", function()
    Journal.reset()
    Journal.add({ key = "c", x = 1, y = 1, type = "crate" }, { at = 2, since = 1, added = {}, removed = {} }, 2, nil)
    eq(Journal.recent(1)[1].name, "crate")
    Journal.reset()
end)

-- Trips, not legs, are the samples (TEL-07) -------------------------------------------------------------------
test("the legs of one trip count once: their totals, as the log of the ratio", function()
    Travel.load({})
    -- Two legs: 100 s expected and 120 taken, 200 expected and 260 taken. The trip: 300 expected, 380 taken.
    Travel.addLeg(100, 120, "T1") Travel.addLeg(200, 260, "T1")
    eq(Travel.eta, nil, "nothing is a sample until the trip is over")
    local s = Travel.finishTrip()
    eq(s.n, 1, "two correlated legs are one piece of evidence") near(s.mean, math.log(380 / 300), 1e-12)
    eq(Travel.finishTrip(), nil, "and it counts once")
    -- A trip left before its end (a leg of another trip comes in) is not a sample: its total lacks
    -- the legs never driven (GPT's review: it biased the interval).
    Travel.addLeg(100, 110, "T2") Travel.addLeg(100, 130, "T3")
    eq(Travel.eta.n, 1, "T2 was given up: not counted") eq(Travel.pending.trip, "T3") eq(Travel.abandoned, 1)
    Travel.finishTrip()
    eq(Travel.eta.n, 2) near(Travel.eta.mean, (math.log(380 / 300) + math.log(130 / 100)) / 2, 1e-12)
    -- A leg with no trip is a trip of its own, and a leg that is no reading is not added to any.
    Travel.addLeg(50, 60, nil) eq(Travel.eta.n, 3) eq(Travel.pending, nil)
    eq(Travel.addLeg(1, 1000, "T4"), nil, "a leg 1000 times longer than expected") eq(Travel.pending, nil)
    Travel.load({})
end)
test("an interval needs five trips, not five legs, and is from the trips' totals", function()
    Travel.load({})
    -- Four trips of three legs each (twelve legs) that all ran a fifth long, each driven to its end.
    for trip = 1, 4 do for _ = 1, 3 do Travel.addLeg(100, 120, "T" .. trip) end Travel.finishTrip() end
    eq(Travel.eta.n, 4) eq(Travel.interval(300), nil, "four trips say nothing yet, however many legs")
    for _ = 1, 3 do Travel.addLeg(100, 120, "T5") end
    Travel.finishTrip()
    local lo, hi = Travel.interval(300)
    -- Each trip: 300 expected, 360 taken, log(1.2); the spread is held at a tenth at least; t(4) = 2.132; sqrt(1 + 1/5).
    local w = 2.132 * 0.1 * math.sqrt(1 + 1 / 5)
    near(lo, 300 * math.exp(math.log(1.2) - w), 1e-6) near(hi, 300 * math.exp(math.log(1.2) + w), 1e-6)
    Travel.load({})
end)
test("trips driven after an interval was shown are held against it, and it widens when they leave it too often", function()
    Travel.load({})
    Travel.eta = { n = 5, mean = 0, m2 = 0 }
    -- The interval for 100 s is 100 * exp(+-0.2335): 79.2 to 126.3. A trip of 100 is in it, one of 300 is not.
    Travel.commit(100, 100)
    eq(Travel.cover.n, 1) eq(Travel.cover.hit, 1)
    Travel.commit(100, 300)
    eq(Travel.cover.n, 2) eq(Travel.cover.hit, 1)
    eq(Travel.widening(), 1, "two trips are too few to judge by")
    -- Ten held-out trips of which six were inside: 0.9 / 0.6 = 1.5 times as wide.
    Travel.eta, Travel.cover = { n = 5, mean = 0, m2 = 0 }, { n = 10, hit = 6 }
    near(Travel.widening(), 1.5, 1e-12)
    local lo, hi = Travel.interval(100)
    local w = 2.132 * 0.1 * math.sqrt(1 + 1 / 5)
    near(lo, 100 * math.exp(-1.5 * w), 1e-9) near(hi, 100 * math.exp(1.5 * w), 1e-9)
    -- Eight in ten is as good as it is meant to be (nine in ten, not less than eight); two in ten is widened at most twofold.
    Travel.cover = { n = 10, hit = 8 } eq(Travel.widening(), 1)
    Travel.cover = { n = 10, hit = 2 } eq(Travel.widening(), 2)
    -- Only the latest forty are held: at the limit a new one makes room by fading the rest.
    Travel.eta, Travel.cover = { n = 5, mean = 0, m2 = 0 }, { n = 40, hit = 36 }
    Travel.commit(100, 300)
    eq(Travel.cover.n, 40) near(Travel.cover.hit, 36 * 39 / 40, 1e-9)
    Travel.load({})
end)
test("what was kept before trips were told apart from legs is kept, not used, and a trip being driven survives a restart", function()
    Travel.load({ { t = "eta", n = 7, mean = 0.1, m2 = 0.2 } })
    eq(Travel.eta, nil, "samples that were legs are not trips") eq(Travel.interval(100), nil)
    local rows = Travel.rows()
    local legacy = nil
    for _, r in ipairs(rows) do if r.t == "eta" then legacy = r end end
    eq(legacy.n, 7) eq(legacy.by, nil, "written back as it was")
    Travel.addLeg(100, 120, "T9") Travel.addLeg(100, 150, "T9")
    Travel.cover = { n = 9, hit = 7 }
    Travel.eta = { n = 6, mean = 0.2, m2 = 0.05 }
    Travel.load(Travel.rows())
    eq(Travel.pending.trip, "T9") eq(Travel.pending.legs, 2) eq(Travel.pending.a, 270) eq(Travel.eta.n, 6) eq(Travel.cover.hit, 7) eq(Travel.legacy.n, 7)
    eq(Travel.accept({ t = "pending", trip = "T", e = 0, a = 5, legs = 1 }), nil, "a trip that expected nothing") eq(Travel.accept({ t = "cover", n = 3, hit = 4 }), nil)
    eq(Travel.accept({ t = "eta", by = "legs", n = 3, mean = 0, m2 = 0 }), nil)
    Travel.load({})
end)

test("the widening of an interval is judged by the interval it widened, not by its own result", function()
    Travel.load({})
    -- Ten held-out trips, six inside: widened 1.5 times. A trip of 135 s against 100 s expected is outside the plain
    -- interval (100 * exp(0.2335) = 126.3 s) and inside the widened one (100 * exp(0.3503) = 141.95 s): it is a miss.
    Travel.eta, Travel.cover = { n = 5, mean = 0, m2 = 0 }, { n = 10, hit = 6 }
    local lo, hi = Travel.interval(100)
    near(hi, 141.95, 0.01) near(select(2, Travel.interval(100, true)), 126.3, 0.05)
    Travel.commit(100, 135)
    eq(Travel.cover.n, 11) eq(Travel.cover.hit, 6, "a miss of the plain interval, so the widening is not talked out of by itself")
    Travel.load({})
end)
test("a gap still going on is extended, and a gap row naming a container without its place is not read", function()
    Journal.reset()
    local g = Journal.gap({ why = "unsynced", since = 300, at = 305, key = "1,1,0:crate:0", x = 1, y = 1, z = 0 }, 305, nil)
    eq(Journal.gap({ why = "unsynced", since = 300, at = 400, key = "1,1,0:crate:0", x = 1, y = 1, z = 0 }, 400, nil), g)
    eq(g.at, 400, "the span runs to the latest time it could still not be seen") eq(#Journal.entries, 1)
    eq(Journal.accept({ t = "gap", at = 9, since = 1, why = "unsynced", key = "k" }), nil, "no place: not a gap of the whole world")
    eq(Journal.accept({ t = "gap", at = 9, since = 1, why = "unsynced", key = "k", x = 1, y = 1 }) ~= nil, true)
    eq(Journal.accept({ t = "gap", at = 9, since = 1, why = "away" }) ~= nil, true, "the whole world: no key")
    Journal.reset()
end)

-- Respawn interval hypotheses -------------------------------------------------------------------
local Hypotheses = require "KnoxAtlas/Hypotheses"
test("hypotheses: revisits narrow the interval to a range; beyond every candidate is something else, not the largest", function()
    local h = Hypotheses.new()
    eq(Hypotheses.range(h), nil, "no revisits, nothing to say")
    -- True interval two days: nothing new after a day, something new after three days.
    for _ = 1, 8 do Hypotheses.observe(h, 30, false) Hypotheses.observe(h, 80, true) end
    local r = Hypotheses.range(h, 0.8, 10)
    eq(r[1], 48) eq(r[2], 72, "two to three days")
    -- True interval past every candidate: nothing new even after six weeks.
    local g = Hypotheses.new()
    for _ = 1, 12 do Hypotheses.observe(g, 1000, false) end
    local none, why = Hypotheses.range(g, 0.8, 10)
    eq(none, nil) eq(why, "never", "no respawn fits best (0.95 a revisit against 0.5 for 30 days); the largest candidate is not offered")
    -- No respawn, revisits from 6 to 120 hours, nothing new: never beats every interval.
    local n = Hypotheses.new()
    for k = 1, 30 do Hypotheses.observe(n, 6 + (k % 20) * 6, false) end
    eq(select(2, Hypotheses.range(n, 0.8, 10)), "never")
    local sum = 0
    for _, w in ipairs(g.w) do sum = sum + w end
    near(sum, 1, 1e-9, "shares add up to one")
end)

test("review: a detour is compared with the route as it is from where the player is now", function()
    Roads.build({}) px, py = 0, 0
    Route.goTo({ name = "A", x = 500, y = 0 })
    Route.pause()
    px, py = 250, 0
    local got
    Route.preview(function() return Route.addStop({ name = "B", x = 375, y = 100 }, "best") end, function(p) got = p end)
    near(got.before, 250, 1e-6, "250 left, not the 500 planned from the start")
    near(got.length - got.before, math.sqrt(125 ^ 2 + 100 ^ 2) * 2 - 250, 1e-6, "the detour by straight lines")
end)
test("review: a route deleted and saved again under its name does not take up the old trip", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Run", { stops = { { id = 1, name = "Q1", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("Run"))
    Route.plan.stops[1].done = true
    Places.removeRoute("Run")
    Places.saveRoute("Run", { stops = { { id = 1, name = "New", x = 9, y = 9 } }, vias = {}, avoid = {} })
    Places.keepProgress(Route.plan)
    eq(Places.progress.Run, nil, "the old trip is not the new route's")
end)
test("review: the time interval uses t for 11 degrees; a new rules generation can learn when groups are full", function()
    Travel.load({})
    for _ = 1, 12 do Travel.addLeg(100, 120) end
    local lo = Travel.interval(100)
    near(lo, 120 * math.exp(-1.796 * 0.1 * math.sqrt(1 + 1 / 12)), 1e-6)
    Revisit.reset()
    local saved = Revisit.MOST_GROUPS
    Revisit.MOST_GROUPS = 3
    for i = 1, 3 do Revisit.observe("old|sp|r" .. i .. "|1", "b" .. i, i * 24, true) end
    Revisit.observe("new|sp|kitchen|1", "z", 9999, true)
    eq(select(2, Revisit.estimate("new|sp|kitchen|1")), 1, "it learns; the smallest old group made room")
    Revisit.MOST_GROUPS = saved
    Revisit.reset()
    Travel.load({})
end)

test("explore seed 7: the way back stays last when it was reached and the order is shortened", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 300, y = 100 }) Route.addStop({ name = "B", x = 100, y = 100 }, "last") Route.addStop({ name = "C", x = 200, y = 100 }, "last")
    Route.setReturn(true)
    Route.setDone(stopNamed("Back"), true)
    Route.optimise()
    eq(Route.plan.stops[#Route.plan.stops].back, true, "still last")
    Route.reverse()
    eq(Route.plan.stops[#Route.plan.stops].back, true)
end)

test("explore seed 3: a saved route whose order held only because a stop was reached is put right on load", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("B"), "after", stopNamed("A").id)
    Route.setDone(stopNamed("A"), true) Route.moveStop(stopNamed("B"), 1)
    eq(names(), "B,A", "allowed while A is reached")
    Places.saveRoute("Loop", Route.export())
    Route.load(Places.findRoute("Loop"))
    eq(Route.orderProblem(Route.plan.stops), nil, "the rule holds on the new trip") eq(names(), "A,B") eq(Route.lastRepair, 1)
end)

test("explore seed 11: two stops cannot each come after the other, even while one is reached", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setDone(stopNamed("B"), true)
    eq(Route.setRule(stopNamed("A"), "after", stopNamed("B").id), true, "allowed: B is reached")
    local ok, why = Route.setRule(stopNamed("B"), "after", stopNamed("A").id)
    eq(ok, false, "a loop is refused") eq(why, "after")
    Route.setReturn(true)
    ok = Route.setRule(stopNamed("A"), "after", stopNamed("Back").id) eq(ok, false, "nothing comes after the way back")
end)
test("review: the interval model counts a tick inside a gap shorter than the interval", function()
    local h = Hypotheses.new()
    -- Revisits every 30 hours under a 72-hour rule: 30/72 of them straddle a tick and half
    -- of those refill, about 1 in 4 (7 of 30 here). Worked by hand from the likelihoods,
    -- the shortest range holding 80% of the belief in intervals is 2 to 7 days.
    for k = 1, 30 do Hypotheses.observe(h, 30, k % 4 == 0) end
    local r = Hypotheses.range(h, 0.8, 10)
    eq(r and r[1], 48) eq(r and r[2], 168, "the real interval, 72, is inside")
end)

test("repairing a loaded order never moves a locked stop, and says when a rule is left broken", function()
    local A = { id = 1, name = "A" }
    local B = { id = 2, name = "B", after = 1 }
    local L = { id = 3, name = "L", locked = true }
    local stops = { B, L, A }
    local moves, kept = Route.repairOrder(stops)
    eq(moves, 0) eq(kept, false, "B would have to cross L") eq(stops[2], L, "L where it was")
    stops = { B, A, L }
    moves, kept = Route.repairOrder(stops)
    eq(moves, 1) eq(kept, true) eq(stops[1], A) eq(stops[3], L)
end)
test("renaming a saved route renames the trip being followed on it, for saving and undo", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Places.saveRoute("Run", { stops = { { id = 1, name = "Q", x = 100, y = 100 }, { id = 2, name = "R", x = 200, y = 100 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("Run"))
    Route.moveStop(Route.plan.stops[2], 1)
    Route.dirty = false
    Places.renameRoute("Run", "Jog")
    eq(Route.plan.name, "Jog") eq(Route.dirty, true, "saved with the new name")
    Route.undoLast()
    eq(Route.plan.name, "Jog", "undo keeps the name it has now")
end)

test("revisit pairs past the most kept: the first counted go first, never the window being counted", function()
    Revisit.reset()
    local saved = Revisit.MOST_SEEN
    Revisit.MOST_SEEN = 3
    Revisit.observe("g|sp|k|1", "a", 0, true) Revisit.observe("g|sp|k|1", "b", 24, true) Revisit.observe("g|sp|k|1", "c", 48, true)
    Revisit.observe("g|sp|k|1", "d", 72, true)
    eq(Revisit.seenCount, 3, "kept to the most") eq(Revisit.seen["g|sp/a@0"], nil, "the first counted went") eq(Revisit.seen["g|sp/d@3"], true)
    for _, b in ipairs({ "e", "f", "g" }) do Revisit.observe("g|sp|k|1", b, 72, true) end
    eq(Revisit.observe("g|sp|k|1", "e", 73, true), "correlated", "pairs of the window being counted are kept, past the most if need be")
    Revisit.MOST_SEEN = saved
    Revisit.reset()
end)

test("nothing is saved while saved places are still being read", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Jog", { stops = { { id = 1, name = "Q", x = 1, y = 1 } }, vias = {}, avoid = {} })
    local step = Places.loadJob()
    step() -- part way
    eq(Places.loading, true)
    Places.add("Mid-load", 5, 5, 0, "map_star")
    while not step() do end
    eq(Places.findRoute("Jog") ~= nil, true, "the route not yet read was not written over")
    eq(Places.loading, false)
end)
test("revisit pairs survive many windows past the most kept and read back", function()
    Revisit.reset()
    local saved = Revisit.MOST_SEEN
    Revisit.MOST_SEEN = 5
    for w = 0, 30 do Revisit.observe("g|sp|k|1", "b", w * 24, true) end
    eq(Revisit.seenCount, 5)
    local seen = 0
    for _, r in ipairs(Revisit.rows()) do if r.t == "seen" then seen = seen + 1 end end
    eq(seen, 5, "all kept pairs are written")
    Revisit.load(Revisit.rows())
    eq(Revisit.observe("g|sp|k|1", "b", 30 * 24, true), "correlated", "and read back")
    Revisit.MOST_SEEN = saved
    Revisit.reset()
end)

test("revisit pairs at the real limit: more than three times over, all kept pairs are saved and eviction keeps going", function()
    Revisit.reset()
    for k = 0, 6499 do Revisit.observe("g|sp|k|1", "b" .. (k % 50), math.floor(k / 50) * 24, true) end
    eq(Revisit.seenCount <= Revisit.MOST_SEEN + 50, true, "bounded")
    local seen = 0
    for _, r in ipairs(Revisit.rows()) do if r.t == "seen" then seen = seen + 1 end end
    eq(seen, Revisit.seenCount, "every kept pair is written")
    Revisit.reset()
end)

test("coordinates typed in any common way are read; anything else is not", function()
    local function c(text) return { Util.parseCoords(text) } end
    local r = c("10835, 10144") eq(r[1], 10835) eq(r[2], 10144) eq(r[3], nil)
    r = c("10835 10144 1") eq(r[3], 1, "a third number is the floor")
    r = c("x:10835 y:10144 z:-1") eq(r[1], 10835) eq(r[3], -1)
    r = c("(10835,10144)") eq(r[2], 10144)
    eq(Util.parseCoords("axe 2"), nil, "words are not coordinates")
    eq(Util.parseCoords("10835"), nil, "one number is not a point")
    eq(Util.parseCoords("10835, 10144, 1, 2"), nil)
    eq(Util.parseCoords("10835.5, 10144"), nil, "squares are whole numbers")
    eq(Util.parseCoords("200000, 1"), nil, "off any map")
    eq(Util.parseCoords("10835, 10144, 99"), nil, "no such floor")
    r = c("y:10144 x:10835 z:1") eq(r[1], 10835, "labels in any order") eq(r[2], 10144) eq(r[3], 1)
    eq(Util.parseCoords("x:1 x:2 y:3"), nil, "a label twice")
    eq(Util.parseCoords("10835,10144--1"), nil, "a stray minus")
    eq(Util.parseCoords("10835 10144 1-2"), nil)
end)

-- Filters by clicking ---------------------------------------------------------------------------
test("clicked edits say what typing would: leave out, either, add, all in one place, and back", function()
    local tree = Query.parse("hammer cat:tool")
    eq(Query.print(Query.negate(tree, 2)), "hammer -cat:tool")
    eq(Query.print(Query.negate(Query.negate(tree, 2), 2)), "hammer cat:tool", "and back")
    eq(Query.print(Query.orPrevious(tree, 2)), "hammer | cat:tool")
    eq(Query.print(Query.splitOr(Query.orPrevious(tree, 2), 1)), "hammer cat:tool")
    eq(Query.print(Query.add(tree, "age<48")), "hammer cat:tool age<48")
    eq(Query.add(tree, "cat:"), nil, "what does not read as a filter is not added")
    eq(Query.print(Query.allOf(tree, "building")), "ALL_OF(hammer, cat:tool) WITHIN building")
    eq(Query.print(Query.unAllOf(Query.allOf(tree, "building"))), "hammer cat:tool")
    eq(Query.allOf(Query.parse("hammer"), "building"), nil, "one condition is not all of several")
    eq(Query.print(Query.without(Query.parse("axe"), 1)), "", "the last one removed leaves an empty search")
    eq(#Query.parts(tree), 2) eq(Query.parts(tree)[1].text, "hammer")
end)
test("every choice in the + Filter menu adds a filter the search reads", function()
    -- The menu module loads Theme, which asks the game for fonts.
    UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
    getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
    getText = getText or function(k) return k end
    -- Loading the menu loads Game, which sets the game's own Route.env and Trip.env; the
    -- tests' ones are put back.
    local routeEnv, tripEnv = Route.env, Trip.env
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    Route.env, Trip.env = routeEnv, tripEnv
    local tree = Query.parse("axe")
    local job = { facets = { cat = { tool = 3, weapon = 1 }, mod = { base = 4 } }, labels = { tool = "Tools" } }
    local applied, current = {}, nil
    -- Every prompt answered with a sample: two numbers for a range, else "5".
    local Ask = require "KnoxAtlas/ui/Ask"
    local realText = Ask.text
    Ask.text = function(_, _, _, fn) fn(string.find(current, "Between") and "1 to 5" or "5") end
    local Game = require "KnoxAtlas/Game"
    local realTell, told = Game.tell, 0
    Game.tell = function() told = told + 1 end
    local rows = FilterMenu.add(tree, job, function(t2) applied[#applied + 1] = Query.print(t2) end)
    local function run(rs)
        for _, r in ipairs(rs) do
            local ok = (not r.when) or r.when()
            if ok and r.children then run(r.children())
            elseif ok and r.run and not string.find(r.id, "allof") then
                current = r.id
                r.run()
            end
        end
    end
    run(rows)
    Ask.text, Game.tell = realText, realTell
    eq(told, 0, "no choice was refused")
    eq(#applied > 60, true, "every choice ran, typed ones too")
    local seenText = {}
    for _, text in ipairs(applied) do seenText[text] = true end
    eq(seenText["axe (age>=1 age<=5)"], true, "a range is one group") eq(seenText["axe /5/"], true) eq(seenText["axe in:5"], true)
    for _, text in ipairs(applied) do
        local parsed, why = Query.parse(text)
        eq(parsed ~= nil, true, text .. " " .. tostring(why))
    end
    local found = {}
    for _, text in ipairs(applied) do found[text] = true end
    eq(found["axe cat:tool"], true) eq(found["axe age<24"], true) eq(found["axe weight>10"], true) eq(found["axe seen>=2"], true)
    eq(found["axe kind:listed"], true) eq(found["axe cat:?"], true) eq(found["axe has:weight"], true) eq(found["axe is:seen"], true)
end)

test("menu values are one condition each, whatever they hold; a second kind widens", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    local function one(text) local tree = Query.parse(text) return tree and tree.op == "has" end
    eq(one(FilterMenu.term("folder", "Base (north)")), true, "brackets stay inside the value")
    eq(one(FilterMenu.term("folder", "my_stuff")), true)
    eq(Query.parse(FilterMenu.term("folder", "my_stuff")).values[1], "my_stuff", "an underscore of its own is kept")
    eq(one(FilterMenu.term("source", "Alpha,Atlas")), true, "a comma does not make a list")
    local record = { field = function(f) if f == "folder" then return "base (north)" end return false end }
    eq((Query.eval(Query.parse(FilterMenu.term("folder", "Base (north)")), record)), true, "and it matches the folder")
    eq(Query.print(Query.toggle(Query.parse("axe kind:item"), "kind", "place")), "axe kind:item,place")
    local t2 = Query.parse("axe NOT \"baseball bat\"")
    eq(t2 ~= nil, true) eq(Query.print(t2), 'axe NOT "baseball bat"', "a phrase is left out whole")
end)

-- Remaining features, batch 2 ---------------------------------------------------------------
test("a stop on a floor is reached only on that floor; reaching it without its chosen road is said", function()
    town2() px, py = 100, 10
    local stop = Route.goTo({ name = "Upstairs", x = 300, y = 10, z = 2 })
    Trip.update(300, 10, 0)
    eq(Route.plan.stops[1].done, nil, "the right spot on the wrong floor is not arrival")
    Trip.update(300, 10, 2)
    eq(Route.plan.stops[1].done, true)
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start()
    Trip.update(300, 10, nil)
    eq(Route.plan.stops[1].done, true) eq(Route.plan.stops[1].withoutRoad, true, "Main St was never driven")
end)
test("planned stays add to the time, and are checked when saved", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("A"), "dwell", 15) Route.setRule(stopNamed("B"), "dwell", 30)
    eq(Route.dwellSeconds(), 45 * 60)
    Route.setDone(stopNamed("A"), true)
    eq(Route.dwellSeconds(), 30 * 60, "stays at stops reached are over")
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1, dwell = 0 } } }), nil, "a stay of nothing is not a stay")
end)
test("a plan replaced or cleared can be taken back from recent plans", function()
    town2() px, py = 0, 100
    Route.clear()
    Route.drafts = {}
    Route.goTo({ name = "First", x = 100, y = 100 })
    Route.goTo({ name = "Second", x = 200, y = 100 })
    eq(#Route.drafts, 1) eq(Route.drafts[1].stops[1].name, "First")
    Route.clear()
    eq(#Route.drafts, 2) eq(Route.drafts[1].stops[1].name, "Second", "newest first")
    eq(Route.restoreDraft(2), true) eq(Route.plan.stops[1].name, "First")
    for k = 1, 10 do Route.goTo({ name = "p" .. k, x = k, y = 1 }) end
    eq(#Route.drafts, Route.DRAFTS, "only the last few")
end)
test("revisit forecasts are scored in fifths, with what was found in each", function()
    Revisit.reset()
    local key = "g|sp|kitchen|2"
    for i = 1, 40 do Revisit.observe(key, "b" .. i, i * 24, i % 4 ~= 0) end
    local r = Revisit.reliability(key)
    eq(r.n, 40) eq(#r.bins > 0, true)
    local total = 0
    for _, b in ipairs(r.bins) do total = total + b.n eq(b.forecast >= b.from and b.forecast <= b.to, true, "each forecast falls in its fifth") end
    eq(total, 40, "every outcome is in one fifth")
    Revisit.load(Revisit.rows())
    eq(Revisit.reliability(key).n, 40, "kept")
    Revisit.reset()
end)
test("floor is a field: a saved place on a floor is found by it", function()
    files = {} Store.open(1) Places.load()
    Places.add("Attic", 5, 5, 2, "map_star") Places.add("Porch", 6, 6, 0, "map_star")
    local rows = Search.run("kind:saved floor=2", 0, 0, 10, {}) eq(#rows, 1) eq(rows[1].title, "Attic")
    rows = Search.run("kind:saved floor<1", 0, 0, 10, {}) eq(#rows, 1) eq(rows[1].title, "Porch")
end)
test("forgetting a source drops it and the choices about it", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"A","x":1,"y":1}', '{"end":1}' } }, {}, { { id = "alpha" } })
    Packs.prefer("alpha", "name")
    Packs.forget("alpha")
    eq(Packs.providers.alpha, nil) eq(#Packs.list, 0) eq(#Packs.settings.first.name, 0) eq(#(Packs.known or {}), 0)
    Packs.reset()
end)

test("second review: values, patterns and numbers read back exactly as they were built", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    local function back(text) local t1 = Query.parse(text) return t1 and Query.print(Query.parse(Query.print(t1))) end
    local q = Query.parse(FilterMenu.term("name", "?"))
    eq(q.op, "has", "a value of ? is a value, not 'unknown'") eq(Query.parse(Query.print(q)).op, "has")
    eq(Query.parse(Query.print(Query.parse(FilterMenu.term("name", ":foo")))).values[1], ":foo")
    eq(Query.parse("weight:,,"), nil, "an empty list is unfinished, not an error")
    eq(Query.parse("/" .. FilterMenu.pattern([[a\\/,b]]) .. "/").op, "regex", "two backslashes then a slash: the slash is escaped")
    eq(Query.parse("/" .. FilterMenu.pattern([[a\/b]]) .. "/").op, "regex")
    local tiny = Query.parse("weight=0.00000000001")
    eq(tiny ~= nil, true) eq(Query.parse(Query.print(tiny)).value, tiny.value, "a tiny number reads back the same")
    local big = Query.parse("count=123456789012345678901")
    eq(Query.parse(Query.print(big)).value, big.value, "and a huge one")
    eq(back('name:a,"b"'), 'name:a,b', "a quoted value in a list stands for itself")
    local g = Query.addGroup(Query.parse(""), "weight>=1 weight<=5")
    eq(#Query.parts(g), 1, "a range added to an empty search is one chip")
    eq(Util.parseCoords("10835,10144][1"), nil, "stray brackets")
    local r = { Util.parseCoords("(10835, 10144)") } eq(r[1], 10835, "one pair around the whole is fine")
end)

test("third review: quoted lists stay one filter; ranges read dashes; ranges and groups can be changed back", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    -- Mod ids with an underscore: picking two and then the first again leaves the second only.
    local q = Query.toggle(Query.parse(""), "mod", "brita_2")
    q = Query.parse(Query.print(Query.toggle(q, "mod", "authenticz")))
    eq(Query.print(q), 'mod:"brita_2",authenticz', "one filter with two values")
    eq(Query.hasFilter(q, "mod", "brita_2"), true, "the first is still ticked")
    eq(Query.print(Query.toggle(q, "mod", "brita_2")), "mod:authenticz", "clicking it again takes it away")
    eq(Query.parse('mod:"a,b",c').values[1], "a,b", "a comma inside quotes is part of the value")
    eq(#Query.parse('mod:"a,b",c').values, 2)
    eq(Query.parse('mod:"a" x').op, "and", "a quoted value then a word")
    eq(Query.parse('mod:"a",'), nil, "a list ending in a comma is unfinished")
    eq(Query.print(Query.parse('cat:a"b')), 'cat:a"b', "a quote inside a plain value stays")
    -- Ranges: a dash is a separator; a unit written once counts for both ends.
    eq(FilterMenu.rangeText("weight", "1-5"), "weight>=1 weight<=5")
    eq(FilterMenu.rangeText("weight", "5 to 1"), "weight>=1 weight<=5", "smaller end first")
    eq(FilterMenu.rangeText("age", "1d-12"), "age>=1d age<=12d", "a unit written once is the unit of both ends")
    eq(FilterMenu.rangeText("age", "30h-1d"), "age>=1d age<=30h", "30 hours is more than 1 day: smaller first")
    eq(FilterMenu.rangeText("age", "2-5d"), "age>=2d age<=5d")
    eq(FilterMenu.rangeText("weight", "2-5kg"), "weight>=2kg weight<=5kg")
    eq(FilterMenu.rangeText("weight", "1--5"), nil, "two dashes are not a range")
    eq(FilterMenu.rangeText("weight", "1 5 9"), nil)
    eq(FilterMenu.rangeText("weight", "a to b"), nil)
    -- A range chip offers to change the range; a group chip offers to take it apart.
    local Ask = require "KnoxAtlas/ui/Ask"
    local saved = Ask.text
    Ask.text = function(_, _, _, cb) cb("3-7") end
    local tree = Query.addGroup(Query.parse("axe"), "weight>=1 weight<=5")
    local out
    local rows = FilterMenu.part(tree, Query.parts(tree)[2], function(t2) out = Query.print(t2) end)
    local function find(id) for _, r in ipairs(rows) do if r.id == id then return r end end end
    find("changeRange").run()
    eq(out, "axe (weight>=3 weight<=7)", "the range replaced in its place")
    find("ungroup").run()
    eq(out, "axe weight>=1 weight<=5", "taken apart into its conditions")
    Ask.text = saved
    eq(Query.replace(Query.parse("axe saw"), 1, "ALL_OF(a, b) WITHIN building"), nil, "ALL_OF cannot replace one part")
end)

test("best order is worked out in steps and previewed only if the route did not change", function()
    Route.clear()
    px, py = 0, 0
    -- On a line east of the player, listed out of order: the shortest order is by distance.
    local xs = { 50, 10, 90, 30, 70, 20, 80, 40, 60, 100 }
    local stops = {}
    for k, x in ipairs(xs) do stops[k] = { name = "s" .. x, x = x, y = 0 } end
    Route.addMany(stops, true)
    local step, out = Route.orderJob(Route.plan.stops, { x = 0, y = 0 })
    local steps = 1
    while not step() do steps = steps + 1 end
    local got = {}
    for k, s in ipairs(out.order) do got[k] = s.name end
    eq(table.concat(got, ","), "s10,s20,s30,s40,s50,s60,s70,s80,s90,s100")
    eq(out.after, 100, "100 m out along the line") eq(steps > 1, true, "more than one step")
    -- 100 stops: no step compares more pairs than allowed.
    local many = {}
    for k = 1, 100 do many[k] = { name = "m" .. k, x = (k * 37) % 101, y = (k * 53) % 97 } end
    Route.addMany(many, true)
    local calls, most, count = 0, 0, 0
    local real = math.sqrt
    math.sqrt = function(v) count = count + 1 return real(v) end
    local step2 = Route.orderJob(Route.plan.stops, { x = 0, y = 0 })
    local finished = false
    while not finished do
        count = 0
        finished = step2()
        calls = calls + 1
        if count > most then most = count end
    end
    math.sqrt = real
    -- Each pair compared asks for at most four new distances.
    eq(most <= 4 * Route.ORDER_PAIRS + 100, true, "bounded step: " .. most) eq(calls > 10, true)
    -- Already in order: nothing shorter.
    Route.addMany({ { name = "a", x = 10, y = 0 }, { name = "b", x = 20, y = 0 }, { name = "c", x = 30, y = 0 } }, true)
    local s3, o3 = Route.orderJob(Route.plan.stops, { x = 0, y = 0 })
    while not s3() do end
    eq(o3.why, "same") eq(o3.order, nil)
    -- In the background: the route changed before the job ended, so nothing is shown.
    Route.addMany(stops, true)
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got2, why2 = "none", nil
    Route.previewOrder(function(p, why) got2, why2 = p, why end)
    Route.setReturn(true)
    while not pending() do end
    finish()
    eq(got2, nil) eq(why2, "changed")
    -- Unchanged: the preview comes, and the route is not touched until it is applied.
    Route.setReturn(false)
    local before = Route.plan.stops[1].name
    got2 = "none"
    Route.previewOrder(function(p, why) got2, why2 = p, why end)
    -- Two jobs: the order, then the preview's legs.
    for _ = 1, 2 do
        if got2 == "none" then while not pending() do end finish() end
    end
    Route.env.background = nil
    eq(type(got2), "table") eq(Route.plan.stops[1].name, before, "a preview changes nothing")
    eq(Route.apply(got2), true) eq(Route.plan.stops[1].name, "s10")
    Route.clear()
end)

-- The Navigate view (UX-03) -----------------------------------------------------------------------
test("Navigate shows the next maneuver, the street, the stops with both time meanings, and being off the route, from the one route and trip", function()
    -- Loading the view loads Theme, which asks the game for fonts, and Game, which sets the
    -- game's own Route.env and Trip.env: the tests' ones are put back.
    UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
    getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
    local routeEnv, tripEnv = Route.env, Trip.env
    local Navigate = require "KnoxAtlas/ui/Navigate"
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local sp, sd, sk, ss, sg = Game.position, Game.distance, Game.known, Game.steadySpeed, getText
    getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
    Game.distance = function(d) return tostring(math.floor(d)) .. "m" end
    Game.known = function() return true end
    Game.steadySpeed = function() return 10 end
    local ok, why = pcall(function()
    town2() px, py, now, driving = 100, 60, 0, true
    Game.position = function() return px, py, 0 end
    Route.clear() Route.resetUndo()
    local pace = Route.pace.drive Route.pace.drive = 11
    Route.goTo({ name = "One", x = 300, y = 60 }) Route.addStop({ name = "Two", x = 10, y = 100 }, "last")
    Route.setRule(Route.plan.stops[1], "dwell", 10)
    Route.start()
    now = 1000 px, py = 100, 80 Trip.update(px, py, 0)
    local v = Navigate.view(nil, nil)
    -- The maneuver and where it leads, from the same view the strip above the hotbar shows.
    local main, sub = Navigate.lines(Trip.view)
    eq(v.title, main) eq(v.sub, sub) eq(v.navigate, true)
    eq(string.find(v.title, "turnIn", 1, true) ~= nil, true, "the next turn is the first thing said")
    eq(v.rows[1].title, "navOn(A St)", "the street the player is on")
    -- Every stop still to go, nearest first, with how far and how long, each meaning of the time.
    local stops = {}
    for _, row in ipairs(v.rows) do if row.number then stops[#stops + 1] = row end end
    eq(#stops, 2) eq(stops[1].title, "One") eq(stops[2].title, "Two")
    eq(string.find(stops[1].sub, "etaExpected", 1, true) ~= nil, true, "the expected time")
    eq(string.find(stops[1].sub, "etaSteady", 1, true) ~= nil, true, "the time at the steady speed")
    eq(string.find(stops[1].sub, "etaDwell", 1, true), nil, "no stay before the first")
    eq(string.find(stops[2].sub, "etaDwell(600 s", 1, true) ~= nil or string.find(stops[2].sub, "etaDwell(10 min", 1, true) ~= nil, true, "ten minutes at the first stop, apart")
    -- The distance to the first stop is what is left of its leg: the view's, not the leg's whole length.
    eq(stops[1].sub:find("^" .. tostring(math.floor(Trip.view.remaining)) .. "m") ~= nil, true)
    -- Off the route: said, with how far.
    px, py = 180, 50 now = 1500 Trip.update(px, py, 0)
    v = Navigate.view(nil, nil)
    eq(Trip.view.off, true)
    local said = false
    for _, row in ipairs(v.rows) do if string.find(row.title, "navOff(", 1, true) then said = true end end
    eq(said, true, "off the route is a row of its own")
    -- Paused: the same route, said as not followed; the stops are still listed.
    Route.pause() Trip.update(px, py, 0)
    v = Navigate.view(nil, nil)
    eq(v.title, "navNotFollowing()") eq(#Route.etas(nil, nil), 2)
    local n = 0
    for _, row in ipairs(v.rows) do if row.number then n = n + 1 end end
    eq(n, 2)
    Route.pace.drive = pace
    Route.clear() Route.resetUndo()
    end)
    Game.position, Game.distance, Game.known, Game.steadySpeed, getText = sp, sd, sk, ss, sg
    if not ok then error(why, 0) end
end)

-- Row edits through the menus (NAV-15) -------------------------------------------------------------
test("an edit that moves nothing applies at once; one that moves the road or the order is asked about first, and can be refused", function()
    local routeEnv, tripEnv = Route.env, Trip.env
    local Actions = require "KnoxAtlas/ui/Actions"
    local Ask = require "KnoxAtlas/ui/Ask"
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local sc, st, sd, sg = Ask.confirm, Game.tell, Game.distance, getText
    local asked, told = {}, {}
    Ask.confirm = function(_, text, fn) asked[#asked + 1] = { text = text, yes = fn } end
    Game.tell = function(key) told[#told + 1] = key end
    Game.distance = function(d) return tostring(math.floor(d + 0.5)) .. "m" end
    getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
    local ok, why = pcall(function()
        town2() px, py, now, driving = 100, 10, 0, true
        Route.clear() Route.resetUndo()
        Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
        local one, two = Route.plan.stops[1], Route.plan.stops[2]
        local undos = #Route.undo
        -- A lock moves nothing: applied, no question, one undo.
        Actions.edit("lock", function() return Route.setRule(one, "locked", true) end)
        eq(#asked, 0) eq(Route.plan.stops[1].locked, true) eq(#Route.undo, undos + 1)
        Route.undoLast() eq(Route.plan.stops[1].locked, nil)
        -- Removing a stop moves the road: asked, with before and after; nothing changes until yes.
        Actions.edit("remove Two", function() return Route.removeStop(two) end)
        eq(#asked, 1) eq(#Route.plan.stops, 2, "not yet")
        eq(string.find(asked[1].text, "remove Two", 1, true) ~= nil, true) eq(string.find(asked[1].text, "editAsk(", 1, true) ~= nil, true)
        -- 220 tiles to One, 300 to Two: the route would be 220 instead of 300.
        eq(string.find(asked[1].text, "220m,300m", 1, true) ~= nil, true, asked[1].text)
        asked[1].yes()
        eq(#Route.plan.stops, 1) eq(#Route.undo, undos + 1)
        Route.undoLast() eq(#Route.plan.stops, 2, "one undo")
        -- Asked and refused (the dialog's No never runs it): the route is as it was.
        Actions.edit("remove Two", function() return Route.removeStop(Route.plan.stops[2]) end)
        eq(#asked, 2) eq(#Route.plan.stops, 2)
        -- Said when what was asked is refused by the order rules.
        Route.setRule(Route.plan.stops[2], "after", Route.plan.stops[1].id)
        local refused = Actions.edit("move", function() return Route.moveStop(Route.plan.stops[2], 1) end)
        eq(refused, false) eq(told[#told], "stopOrderRule")
        -- A stale answer is refused: the route changed after the question was asked.
        Actions.edit("remove One", function() return Route.removeStop(Route.plan.stops[1]) end)
        local last = asked[#asked]
        Route.setReturn(true)
        last.yes()
        eq(told[#told], "previewStale") eq(#Route.plan.stops, 3, "nothing applied over the newer route")
        Route.clear() Route.resetUndo()
    end)
    Ask.confirm, Game.tell, Game.distance, getText = sc, st, sd, sg
    if not ok then error(why, 0) end
end)

test("the road menu offers a part of a stretch from two clicks, and the best leg for the road, each shown before it applies", function()
    local routeEnv, tripEnv = Route.env, Trip.env
    local Actions = require "KnoxAtlas/ui/Actions"
    local Ask = require "KnoxAtlas/ui/Ask"
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local sc, st, sd, sg, sk = Ask.confirm, Game.tell, Game.distance, getText, Game.known
    Game.known = function() return true end
    local asked, told = {}, {}
    Ask.confirm = function(_, text, fn) asked[#asked + 1] = { text = text, yes = fn } end
    Game.tell = function(key) told[#told + 1] = key end
    Game.distance = function(d) return tostring(math.floor(d + 0.5)) .. "m" end
    getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
    local ok, why = pcall(function()
        town2() px, py, now, driving = 130, 100, 0, true
        Route.clear() Route.resetUndo()
        Route.goTo({ name = "Goal", x = 300, y = 90 })
        local road
        for _, a in ipairs(Actions.map) do if a.id == "road" then road = a end end
        local edge = Roads.at(200, 100, 10)
        local function rows(x, y)
            local out = {}
            for _, r in ipairs(road.children({ road = edge, x = x, y = y })) do out[r.id] = r end
            return out
        end
        local first = rows(150, 100)
        eq(first.partEnd.when and first.partEnd.when(), false, "no end before a start")
        first.partStart.run()
        eq(told[#told], "partStarted") eq(Actions.partFrom ~= nil, true)
        local second = rows(250, 100)
        eq(second.partEnd.when(), true) eq(second.partEither.when(), true)
        -- Another stretch's menu does not offer the end of this one's part.
        local other = {}
        for _, r in ipairs(road.children({ road = Roads.at(100, 50, 10), x = 100, y = 50 })) do other[r.id] = r end
        eq(other.partEnd.when(), false)
        second.partEnd.run()
        eq(#asked, 1, "a part moves the road, so it is shown first") eq(#Route.plan.vias, 0)
        asked[1].yes()
        eq(Route.plan.vias[1].part.x1, 150) eq(Route.plan.vias[1].part.x2, 250) eq(Route.plan.vias[1].heading, "E")
        eq(Actions.partFrom, nil, "the first point is used up")
        -- The menu now says it is a part, and the whole-stretch choices are not ticked.
        local now2 = rows(200, 100)
        eq(now2.partNow.when(), true) eq(now2.use.checked(), false)
        -- Best remaining route via the stretch: asks for the question with what was tried.
        now2.best.children()[1].run()
        eq(#asked >= 2, true)
        local text = asked[#asked].text
        eq(string.find(text, "bestViaAsk(", 1, true) ~= nil, true, text)
        eq(string.find(text, "bestViaKept", 1, true) ~= nil, true, "the order is kept, said")
        Route.clear() Route.resetUndo()
    end)
    Ask.confirm, Game.tell, Game.distance, getText, Game.known = sc, st, sd, sg, sk
    if not ok then error(why, 0) end
end)

test("only zombies in sight are noted: not the player, the dead, another floor or other creatures; nothing while paused or switched off", function()
    local routeEnv, tripEnv = Route.env, Trip.env
    local Game = require "KnoxAtlas/Game"
    local Options = require "KnoxAtlas/Options"
    Route.env, Trip.env = routeEnv, tripEnv
    local si, sp, sg = instanceof, isGamePaused, getGameTime
    local paused = false
    instanceof = function(o, name) return o.kind == name end
    isGamePaused = function() return paused end
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    local ok, why = pcall(function()
        Sightings.reset()
        local function creature(kind, x, y, z, flags)
            flags = flags or {}
            return { kind = kind, getX = function() return x end, getY = function() return y end, getZ = function() return z end,
                isDead = function() return flags.dead or false end, isFakeDead = function() return flags.fake or false end }
        end
        local player = creature("IsoPlayer", 105, 105, 0)
        local list = { player, creature("IsoZombie", 100, 100, 0), creature("IsoZombie", 101, 100, 0, { dead = true }), creature("IsoZombie", 102, 100, 0, { fake = true }),
            creature("IsoZombie", 103, 100, 1.2), creature("IsoSurvivor", 104, 100, 0), creature("IsoZombie", 130, 100, 0.4) }
        player.getSpottedList = function() return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end
        Game.sight(player)
        -- Two zombies count: one at (100,100) in the square 3,3, one at (130,100) in the same square: x 96 to 127 is 3, 130 is 4.
        eq(Sightings.count, 2) eq(Sightings.cells[3 * 100000 + 3].n, 1) eq(Sightings.cells[4 * 100000 + 3].n, 1)
        -- Nothing in sight, or nothing asked of a player with no list: nothing noted, no error.
        Sightings.reset()
        list = { player }
        Game.sight(player) eq(Sightings.count, 0)
        player.getSpottedList = function() return nil end
        Game.sight(player) eq(Sightings.count, 0)
        -- Paused: the list is last frame's, not noted. Switched off: not noted.
        list = { player, creature("IsoZombie", 100, 100, 0) }
        player.getSpottedList = function() return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end
        paused = true Game.sight(player) eq(Sightings.count, 0)
        paused = false Options.world.sightings = false Game.sight(player) eq(Sightings.count, 0)
        Options.world.sightings = nil Game.sight(player) eq(Sightings.count, 1)
    end)
    Options.world.sightings = nil
    instanceof, isGamePaused, getGameTime = si, sp, sg
    Sightings.reset()
    if not ok then error(why, 0) end
end)
test("the route says what a quiet route goes by: both layers, the sightings, or nothing", function()
    local routeEnv, tripEnv = Route.env, Trip.env
    local Navigate = require "KnoxAtlas/ui/Navigate"
    local Options = require "KnoxAtlas/Options"
    Route.env, Trip.env = routeEnv, tripEnv
    local sg, st = getGameTime, getText
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
    local ok, why = pcall(function()
        town2() px, py, now, driving = 100, 60, 0, true
        Route.clear() Route.resetUndo()
        Route.goTo({ name = "Goal", x = 300, y = 60 })
        eq(Navigate.riskRow(), nil, "not a quiet route: nothing to say")
        Route.setObjective("quiet")
        Sightings.reset()
        eq(Navigate.riskRow().title, "quietNoSightings()")
        Sightings.see({ 100, 100, 101, 100 }, 90)
        local row = Navigate.riskRow()
        eq(row.title, "quietSightings(1)") eq(string.find(row.sub, "quietSightingsHelp(10 h", 1, true) ~= nil, true, row.sub)
        Options.world.riskMap = false
        eq(Navigate.riskRow().title, "quietSightingsOnly(1)")
        Options.world.sightings = false
        eq(Navigate.riskRow().title, "quietNone()")
        Options.world.riskMap = nil
        eq(Navigate.riskRow().title, "quietMapOnly()")
    end)
    Options.world.riskMap, Options.world.sightings = nil, nil
    getGameTime, getText = sg, st
    Sightings.reset()
    Route.setObjective("fast")
    Route.clear() Route.resetUndo()
    if not ok then error(why, 0) end
end)

test("the road menu offers the way to a chosen road only on that road, and says what was kept", function()
    local routeEnv, tripEnv = Route.env, Trip.env
    local Actions = require "KnoxAtlas/ui/Actions"
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local st, sd, sg, sk = Game.tell, Game.distance, getText, Game.known
    local told = {}
    Game.known = function() return true end
    Game.tell = function(key, arg) told[#told + 1] = key .. "(" .. tostring(arg) .. ")" end
    Game.distance = function(d) return tostring(math.floor(d + 0.5)) .. "m" end
    getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
    local ok, why = pcall(function()
        ring(50, 100)
        Route.goTo({ name = "Goal", x = 98, y = 0 })
        local goal = Route.plan.stops[1]
        local main, back, b = Roads.at(200, 100, 10), Roads.at(200, 0, 10), Roads.at(300, 50, 10)
        Route.chooseRoad(main, "use", "E", nil, goal) Route.chooseRoad(back, "use", "W", nil, goal)
        local road
        for _, a in ipairs(Actions.map) do if a.id == "road" then road = a end end
        local function row(edge)
            for _, r in ipairs(road.children({ road = edge, x = 200, y = 50 })) do if r.id == "wayIn" then return r end end
        end
        eq(row(main).when(), true, "a chosen road") eq(row(back).when(), true)
        local offered, reason = row(b).when()
        eq(offered, false, "a road with no choice on it") eq(reason, "no road chosen here")
        -- Run on the second road: the way to it is worked out, and what was kept is said once it is.
        Route.plan.avoid[1] = Roads.keyOf(b)
        eq(row(back).run(), "way to the road")
        eq(told[#told], "entryKept(Back St)")
        -- Nothing to work out on a road that starts where the one before it ends: false, nothing said or remembered.
        Route.plan.avoid = {}
        Route.dropRoad(Roads.keyOf(back))
        Route.chooseRoad(b, "use", "N", nil, goal)
        local undos, said = #Route.undo, #told
        eq(row(b).when(), false) eq(row(b).run(), false) eq(#told, said) eq(#Route.undo, undos)
    end)
    Game.tell, Game.distance, getText, Game.known = st, sd, sg, sk
    Route.clear() Route.resetUndo()
    if not ok then error(why, 0) end
end)

-- Fourth review (Claude and GPT) -----------------------------------------------------------
test("fourth review: the ground floor is a floor; a floor not known is any floor", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Ground", x = 300, y = 10, z = 0 }) Route.start()
    Trip.update(300, 10, 2)
    eq(Route.plan.stops[1].done, nil, "upstairs is not the ground floor")
    Trip.update(300, 10, 0)
    eq(Route.plan.stops[1].done, true)
    Route.goTo({ name = "Anywhere", x = 300, y = 10 }) Route.start()
    Trip.update(300, 10, 2)
    eq(Route.plan.stops[1].done, true, "no floor known: reached on any")
end)
test("fourth review: driving the chosen road to a stop just past its end is driving it", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "End", x = 300, y = 110 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start()
    Route.calculate("test")
    for _, p in ipairs({ { 100, 60 }, { 100, 99 }, { 130, 100 }, { 160, 100 }, { 190, 100 }, { 220, 100 }, { 250, 100 }, { 280, 100 }, { 289, 100 } }) do
        now = now + 1000 px, py = p[1], p[2] Trip.update(px, py, 0)
    end
    eq(Route.plan.stops[1].done, true, "reached at (289, 100), 14.9 tiles away")
    eq(Route.plan.vias[1].passed, true) eq(Route.plan.stops[1].withoutRoad, nil)
end)
test("fourth review: 'reached without its road' belongs to one trip", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start()
    Trip.update(300, 10, nil)
    eq(Route.plan.stops[1].withoutRoad, true)
    local saved = Places.template(Route.export())
    eq(saved.stops[1].withoutRoad, nil, "not in a saved route")
    Route.start()
    eq(Route.plan.stops[1].done, nil) eq(Route.plan.stops[1].withoutRoad, nil, "a new trip starts clean")
end)
test("fourth review: recent plans keep a plan once, and come back as they were", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "A", x = 100, y = 100 })
    Route.goTo({ name = "B", x = 200, y = 100 })
    Route.undoLast()
    eq(Route.plan.stops[1].name, "A")
    Route.goTo({ name = "B", x = 200, y = 100 })
    local count = 0
    for _, d in ipairs(Route.drafts) do if d.stops[1].name == "A" then count = count + 1 end end
    eq(count, 1, "A once, after go to, undo and go to again")
    Route.goTo({ name = "C", x = 300, y = 100 }) Route.addStop({ name = "D", x = 350, y = 100 }, "last")
    Route.setDone(stopNamed("C"), true)
    Route.clear()
    eq(Route.drafts[1].stops[1].name, "C")
    eq(Route.restoreDraft(1), true)
    eq(Route.plan.stops[1].name, "C") eq(Route.plan.stops[1].done, true, "a reached stop stays reached")
    -- Kept as a file of their own, a line per draft and per stop, each draft put together
    -- and checked like a saved route.
    local before, names = #Route.drafts, {}
    for i, d in ipairs(Route.drafts) do names[i] = #d.stops .. ":" .. d.stops[1].name end
    local rows = Route.Drafts.rows()
    local back = {}
    for _, r in ipairs(rows) do back[#back + 1] = Route.Drafts.accept(r) end
    eq(#back, #rows) eq(Route.Drafts.accept({ stops = "nonsense" }), nil)
    eq(#rows > before, true, "a stop a line")
    Route.Drafts.load(back) eq(#Route.drafts, before)
    for i, d in ipairs(Route.drafts) do eq(#d.stops .. ":" .. d.stops[1].name, names[i]) end
    -- A draft whose stops do not read as a route is left out, not loaded half.
    Route.Drafts.load({ { t = "draft", i = 1, plan = {} }, { t = "stop", i = 1, s = { name = "x" } } })
    eq(#Route.drafts, 0)
    Route.clear() Route.drafts = {}
end)
test("fourth review: a range on its own stays a range; ranges with signs and dots; numbers that read back", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    local alone = Query.parse(Query.print(Query.addGroup(Query.parse(""), "weight>=1 weight<=5")))
    eq(#Query.parts(alone), 1, "one chip after printing and reading back")
    local rows = FilterMenu.part(alone, Query.parts(alone)[1], function() end)
    local ids = {}
    for _, r in ipairs(rows) do ids[r.id] = true end
    eq(ids.changeRange, true) eq(ids.ungroup, true)
    eq(Query.print(alone), "(weight>=1 weight<=5)")
    eq(FilterMenu.rangeText("floor", "1 to -1"), "floor>=-1 floor<=1", "a basement is below zero")
    eq(FilterMenu.rangeText("floor", "-2 to 0"), "floor>=-2 floor<=0")
    eq(FilterMenu.rangeText("floor", "1-3"), "floor>=1 floor<=3", "a dash between numbers is still a separator")
    eq(FilterMenu.rangeText("weight", "1..5"), "weight>=1 weight<=5")
    eq(FilterMenu.rangeText("weight", "1 to -1"), nil, "a weight is never below zero: two dashes or a sign is refused")
    eq(Query.parse("weight=1e999"), nil, "too big to compare with")
    eq(FilterMenu.term("cat", ""), nil) eq(FilterMenu.term("cat", '""'), nil)
    eq(Util.parseCoords("(10835,10144]"), nil, "brackets that do not match")
    eq(Util.parseCoords("[10835, 10144]"), 10835)
end)

test("fifth review: distinct plans stay distinct; a preview made stale while its legs are worked out is dropped; a route holds 100 stops", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.keepDraft(Route.plan, "test")
    Route.setRule(stopNamed("A"), "approach", { x = 110, y = 100 })
    Route.keepDraft(Route.plan, "test")
    eq(#Route.drafts, 2, "a changed place to leave the vehicle is another plan")
    Route.keepDraft(Route.plan, "test")
    eq(#Route.drafts, 2, "the same plan again is kept once")
    -- The order is worked out, then the route changes while the preview's legs are.
    local xs = { 50, 10, 90, 30, 70 }
    local stops = {}
    for k, x in ipairs(xs) do stops[k] = { name = "s" .. x, x = x, y = 0 } end
    Route.addMany(stops, true)
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got, why = "none", nil
    Route.previewOrder(function(p, w) got, why = p, w end)
    while not pending() do end
    finish()
    Route.setReturn(true)
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(got, nil) eq(why, "changed")
    Route.setReturn(false)
    local many = {}
    for k = 1, 100 do many[k] = { name = "m" .. k, x = k, y = 0 } end
    Route.addMany(many, true)
    local ok, full = Route.addStop({ name = "one more", x = 5, y = 5 }, "last")
    eq(ok, false) eq(full, "full") eq(#Route.plan.stops, 100)
    -- A thousand stops: the nearest-first part looks at a bounded number of stops a step.
    local big = {}
    for k = 1, 1000 do big[k] = { id = k, name = "b" .. k, x = (k * 37) % 1009, y = (k * 53) % 997 } end
    local real, count, most = math.sqrt, 0, 0
    math.sqrt = function(v) count = count + 1 return real(v) end
    local step = Route.orderJob(big, { x = 0, y = 0 })
    for _ = 1, 50 do count = 0 step() if count > most then most = count end end
    math.sqrt = real
    eq(most <= 4 * Route.ORDER_PAIRS, true, "bounded: " .. most)
    Route.clear() Route.drafts = {}
end)
test("fifth review: signs after a dash, numbers too long to be numbers, one pair of brackets", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    eq(FilterMenu.rangeText("floor", "-2--1"), "floor>=-2 floor<=-1")
    eq(FilterMenu.rangeText("weight", "1--5"), nil)
    eq(Query.parse("weight=" .. string.rep("9", 309)), nil, "infinity is not a weight")
    eq(Util.parseCoords("([10835,10144])"), nil, "brackets inside brackets")
end)

test("sixth review: coming from beside the road is not driving it; old plans' floor 0; the newest preview wins; blank phrases", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "End", x = 300, y = 110 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start() Route.calculate("test")
    for _, p in ipairs({ { 292, 135 }, { 292, 116 } }) do now = now + 1000 px, py = p[1], p[2] Trip.update(px, py, 0) end
    eq(Route.plan.stops[1].done, true) eq(Route.plan.vias[1].passed, nil, "came from the south, off any road")
    eq(Route.plan.stops[1].withoutRoad, true)
    local old = Places.aRoute({ name = "Old", stops = { { id = 1, name = "a", x = 1, y = 1, z = 0 }, { id = 2, name = "b", x = 2, y = 2, z = 2 } } })
    eq(old.stops[1].z, nil, "an old plan's 0 was the default for not known") eq(old.stops[2].z, 2)
    local new = Places.aRoute({ name = "New", floorsKnown = true, stops = { { id = 1, name = "a", x = 1, y = 1, z = 0 } } })
    eq(new.stops[1].z, 0, "a plan made since: 0 is the ground floor")
    -- Shorter order asked for, then Reverse: the order's preview is dropped, Reverse is shown.
    local xs = { 50, 10, 90, 30, 70 }
    local stops = {}
    for k, x in ipairs(xs) do stops[k] = { name = "s" .. x, x = x, y = 0 } end
    Route.addMany(stops, true)
    local jobs = {}
    Route.env.background = function(st, fin) jobs[#jobs + 1] = { st, fin } end
    local orderGot, orderWhy, revGot = "none", nil, "none"
    Route.previewOrder(function(p, w) orderGot, orderWhy = p, w end)
    Route.preview(Route.reverse, function(p) revGot = p end)
    local function run(j) while not j[1]() do end j[2]() end
    run(jobs[2]) run(jobs[1])
    if jobs[3] then run(jobs[3]) end
    Route.env.background = nil
    eq(type(revGot), "table", "the newer question is answered") eq(orderGot, nil) eq(orderWhy, "superseded")
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    eq(FilterMenu.rangeText("floor", "-3--1"), "floor>=-3 floor<=-1")
    eq(FilterMenu.rangeText("floor", "2--1"), "floor>=-1 floor<=2")
    local Ask = require "KnoxAtlas/ui/Ask"
    local saved, Game, told = Ask.text, require "KnoxAtlas/Game", {}
    local savedTell = Game.tell
    Game.tell = function(k) told[#told + 1] = k end
    Ask.text = function(_, _, _, cb) cb("   ") end
    local applied = 0
    local rows = FilterMenu.add(Query.parse("axe"), { facets = {}, labels = {} }, function() applied = applied + 1 end)
    for _, r in ipairs(rows) do
        if r.id == "words" then for _, c in ipairs(r.children()) do if c.id == "exact" or c.id == "leaveOut" or c.id == "word" then c.run() end end end
    end
    Ask.text, Game.tell = saved, savedTell
    eq(applied, 0, "nothing but spaces is not a phrase") eq(told[1], "filterBad", "and the player is told")
    Route.clear()
end)

test("noticed: a whole query in brackets keeps its kind and filters for menus and search", function()
    local q = Query.parse("(kind:item axe)")
    eq(#Query.kinds(q), 1) eq(table.concat(Query.kinds(q)[1], ","), "item", "the search still looks at items only")
    eq(Query.hasFilter(q, "kind", "item"), true, "and the menu shows it ticked")
    eq(Query.print(Query.toggle(q, "kind", "place")), "(kind:item,place axe)", "another kind widens it where it is")
    eq(Query.print(Query.toggle(q, "kind", "item")), "(axe)", "clicking it again takes it out of the group")
    eq(#Query.kinds(Query.parse("kind:item (kind:item,place axe)")), 2, "both conditions must hold")
    eq(Query.kinds(Query.parse("kind:item | axe")), nil, "an either does not restrict the kind")
    -- Through a real search: values match as parts of the kind, as when a result is judged.
    index()
    local found = titles("(kind:item kind:it) hammer")
    eq(found[1], "Hammer", "kind:it is items too")
    eq(#titles("(kind:item hammer)"), #titles("kind:item hammer"), "brackets around the whole change nothing")
    eq(#titles("kind:item kind:place hammer"), 0, "nothing is both an item and a place")
    eq(Query.hasFilter(Query.parse("NOT (kind:item axe)"), "kind", "item"), false, "left out is not asked for")
end)
test("noticed: undoing a restored draft keeps the draft; applying a preview keeps roads driven meanwhile", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "A", x = 100, y = 100 })
    Route.goTo({ name = "B", x = 200, y = 100 })
    eq(Route.drafts[1].stops[1].name, "A")
    Route.restoreDraft(1)
    eq(Route.plan.stops[1].name, "A")
    Route.undoLast()
    eq(Route.plan.stops[1].name, "B")
    local kept = false
    for _, d in ipairs(Route.drafts) do if d.stops[1].name == "A" then kept = true end end
    eq(kept, true, "A is still a recent plan after the undo")
    -- A road ticked off while a preview is worked out stays ticked off once it is applied.
    px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 60 }, "last")
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got
    Route.preview(Route.reverse, function(p) got = p end)
    Route.plan.vias[1].passed = true
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(type(got), "table") eq(Route.apply(got), true)
    eq(Route.plan.vias[1].passed, true, "driven before the preview was applied")
    Route.clear() Route.drafts = {}
end)

test("noticed, review: a preview's reused legs tick off the plan's roads; the oldest draft restored survives an undo; off-screen lines do not thin the dashes", function()
    town2() px, py = 100, 10 now = 0
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.calculate("test")
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got
    Route.preview(function() return Route.addStop({ name = "Later", x = 10, y = 100 }, "last") end, function(p) got = p end)
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(Route.apply(got), true)
    local leg = Route.legs[1]
    eq(leg.vias and leg.vias[1], Route.plan.vias[1], "the reused leg's road is the plan's own")
    -- Five drafts and a plan of its own: the fifth restored, then undone, is still a draft.
    Route.clear() Route.drafts = {}
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    eq(#Route.drafts, 5) eq(Route.drafts[5].stops[1].name, "P1")
    Route.restoreDraft(5)
    eq(Route.plan.stops[1].name, "P1")
    Route.undoLast()
    local kept = false
    for _, d in ipairs(Route.drafts) do if d.stops[1].name == "P1" then kept = true end end
    eq(kept, true, "P1 is still a recent plan")
    Route.clear() Route.drafts = {}
end)

test("noticed, second review: restoring a draft loses none, undo and redo move it back and forth; a road driven after a preview is applied is ticked off", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    local function names()
        local out = {}
        for i, d in ipairs(Route.drafts) do out[i] = d.stops[1].name end
        return table.concat(out, ",")
    end
    eq(names(), "P5,P4,P3,P2,P1")
    local at
    for i, d in ipairs(Route.drafts) do if d.stops[1].name == "P3" then at = i end end
    Route.restoreDraft(at)
    eq(Route.plan.stops[1].name, "P3") eq(names(), "P6,P5,P4,P2,P1", "none lost, and the plan on show is not listed")
    Route.undoLast()
    eq(Route.plan.stops[1].name, "P6") eq(names(), "P5,P4,P3,P2,P1", "the list exactly as before the restore")
    Route.redoLast()
    eq(Route.plan.stops[1].name, "P3") eq(names(), "P6,P5,P4,P2,P1")
    -- Drive the chosen road after a detour preview was applied.
    Route.clear() Route.drafts = {}
    px, py = 100, 10 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start() Route.calculate("test")
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got
    Route.preview(function() return Route.addStop({ name = "Later", x = 10, y = 100 }, "last") end, function(p) got = p end)
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(Route.apply(got), true)
    for _, p in ipairs({ { 100, 60 }, { 100, 99 }, { 200, 100 }, { 298, 100 }, { 300, 90 }, { 300, 12 } }) do now = now + 1000 px, py = p[1], p[2] Trip.update(px, py, 0) end
    eq(stopNamed("Goal").done, true) eq(Route.plan.vias[1].passed, true) eq(stopNamed("Goal").withoutRoad, nil)
    Route.clear() Route.drafts = {}
end)

test("noticed, third review: restores undone one after another; dashes kept to a budget for the view on show, off-screen lines not counted, none past the end", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {} Route.resetUndo()
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    local function names()
        local out = {}
        for i, d in ipairs(Route.drafts) do out[i] = d.stops[1].name end
        return table.concat(out, ",")
    end
    local function restore(name) for i, d in ipairs(Route.drafts) do if d.stops[1].name == name then return Route.restoreDraft(i) end end end
    restore("P5") restore("P4")
    eq(Route.plan.stops[1].name, "P4") eq(names(), "P5,P6,P3,P2,P1")
    Route.undoLast() Route.undoLast()
    eq(Route.plan.stops[1].name, "P6") eq(names(), "P5,P4,P3,P2,P1", "as before both restores")
    Route.redoLast()
    eq(Route.plan.stops[1].name, "P5") eq(names(), "P6,P4,P3,P2,P1")
    Route.clear() Route.drafts = {} Route.resetUndo()
    -- The map layer's route drawing, on a panel that records what reaches the game.
    local MapLayer = require "KnoxAtlas/ui/MapLayer"
    local Game = require "KnoxAtlas/Game"
    local savedPos, savedLegs, savedClock = Game.position, Route.legs, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    local function panel(w, h)
        local calls = {}
        local jo = { DrawLine = function(_, _, x1, y1, x2, y2) calls[#calls + 1] = { x1, y1, x2, y2 } end, DrawTextureScaledColor = function() end }
        return { width = w, height = h, javaObject = jo }, calls
    end
    local function to(x, y) return x, y end
    local function straight(x1, y1, x2, y2) return { direct = true, pts = { x1, y1, x2, y2 }, stop = { x = x2, y = y2 } } end
    -- A hundred 500-pixel dashed lines in view: about DASHES dashes on the first frame, not 3,600.
    local legs = {}
    for k = 1, 100 do legs[k] = straight(10, k * 7, 510, k * 7) end
    Route.legs = legs
    local map, calls = panel(1600, 900)
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls <= 600 + 100, true, "bounded on the first frame: " .. #calls)
    -- One 140-pixel line: 11 dashes 14 apart, with or without lines passing outside.
    Route.legs = { straight(100, 100, 240, 100) }
    map, calls = panel(400, 400)
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls, 11)
    local many = { straight(100, 100, 240, 100) }
    for k = 1, 100 do many[#many + 1] = straight(-500, -10 * k, -100, -10 * k) end
    Route.legs = many
    map, calls = panel(400, 400)
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls, 11, "lines off the panel do not thin the dashes on it")
    -- No dash goes past the end of its line.
    Route.legs = { straight(50, 200, 1436, 200) }
    map, calls = panel(1700, 400)
    MapLayer.drawRoute(map, to, 1, false, nil)
    local furthest = 0
    for _, c in ipairs(calls) do furthest = math.max(furthest, c[1], c[3]) end
    eq(furthest <= 1436, true, "ends at " .. furthest)
    -- The same view again: kept from its second frame (the first may be a moving view's),
    -- then drawn from what was kept.
    map, calls = panel(1700, 400)
    MapLayer.drawRoute(map, to, 1, false, "view")
    local first = #calls
    eq(map.kaRouteKey, nil, "not kept on the first frame of a view")
    MapLayer.drawRoute(map, to, 1, false, "view")
    eq(map.kaRouteKey ~= nil, true, "kept on the second")
    MapLayer.drawRoute(map, to, 1, false, "view")
    eq(#calls, first * 3, "and replayed on the third: the same calls")
    Game.position, Route.legs, getTimestampMs = savedPos, savedLegs, savedClock
end)

test("noticed, fourth review: undo gives back the list of recent plans exactly; a refused change keeps redo", function()
    town2() px, py = 0, 100
    local function names()
        local out = {}
        for i, d in ipairs(Route.drafts) do out[i] = d.stops[1].name end
        return table.concat(out, ",")
    end
    local function restore(name) for i, d in ipairs(Route.drafts) do if d.stops[1].name == name then return Route.restoreDraft(i) end end end
    Route.clear() Route.drafts = {} Route.resetUndo()
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    restore("P3") Route.clear()
    Route.undoLast() Route.undoLast()
    eq(Route.plan.stops[1].name, "P6") eq(names(), "P5,P4,P3,P2,P1", "P1, pushed out by the clear, is back")
    -- No plan on show and a full list.
    Route.clear() Route.drafts = {} Route.resetUndo()
    for k = 2, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    Route.clear()
    eq(Route.plan, nil) eq(names(), "P6,P5,P4,P3,P2")
    restore("P4") Route.goTo({ name = "X", x = 5, y = 100 })
    Route.undoLast() Route.undoLast()
    eq(Route.plan, nil) eq(names(), "P6,P5,P4,P3,P2", "as before, none twice, none pushed out")
    -- A change refused after all leaves redo as it was.
    Route.clear() Route.drafts = {} Route.resetUndo()
    Route.goTo({ name = "A", x = 10, y = 100 }) Route.addStop({ name = "B", x = 20, y = 100 }, "last")
    Route.undoLast()
    eq(#Route.redo, 1)
    eq(Route.setRule(Route.plan.stops[1], "nonsense", true), false)
    eq(#Route.redo, 1, "still there") eq(Route.redoLast(), true) eq(#Route.plan.stops, 2)
    Route.clear() Route.drafts = {} Route.resetUndo()
end)

test("noticed, final review: a preview's origin goes in with its legs; a leg off the panel costs no drawing; a change in what is known of a leg is never replayed over", function()
    town2() px, py = 100, 10
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 60 }, "last")
    Route.calculate("test")
    px, py = 120, 10
    local got
    Route.preview(Route.reverse, function(p) got = p end)
    eq(Route.apply(got), true)
    eq(Route.originX, 120, "the connector starts where the preview measured it from") eq(Route.originY, 10)
    Route.clear() Route.resetUndo()
    local MapLayer = require "KnoxAtlas/ui/MapLayer"
    local Game = require "KnoxAtlas/Game"
    local savedPos, savedLegs, savedClock, savedKnown = Game.position, Route.legs, getTimestampMs, Game.known
    local savedAll = Options.get("unexplored")
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    local calls = {}
    local map = { width = 400, height = 400, javaObject = { DrawLine = function(_, _, x1, y1, x2, y2) calls[#calls + 1] = { x1, y1 } end, DrawTextureScaledColor = function() end } }
    local function to(x, y) return x, y end
    -- A road leg wholly to the left of the panel: nothing drawn, and its stretches are
    -- not worked out while it is out of sight.
    Game.known = function() return true end
    local road = { pts = { -900, 50, -700, 50, -500, 80 }, stop = { x = -500, y = 80 }, startGap = 0, endGap = 0 }
    Route.legs = { road }
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls, 0)
    -- A leg partly undiscovered, kept and replayed; once its refresh is due and the rest
    -- has been found, the next frames draw it as road rather than replaying the dashes.
    local widths = {}
    map.javaObject.DrawLine = function(_, _, x1, y1, x2, y2, width) widths[#widths + 1] = width end
    Game.known = function(x) return x < 150 end
    local visible = { pts = { 50, 50, 200, 50, 350, 80 }, stop = { x = 350, y = 80 }, startGap = 0, endGap = 0 }
    Route.legs = { visible }
    for _ = 1, 3 do MapLayer.drawRoute(map, to, 1, false, "view") end
    eq(map.kaRouteKey ~= nil, true, "kept") eq(visible.runsDone, false)
    local function dashes() local n = 0 for _, wd in ipairs(widths) do if wd == 3 then n = n + 1 end end return n end
    eq(dashes() > 0, true, "the undiscovered part is dashed")
    local rev = MapLayer.runsRev
    Game.known = function() return true end
    getTimestampMs = function() return 5000 + 4000 + 350 + 1 end
    MapLayer.drawRoute(map, to, 1, false, "view")
    eq(MapLayer.runsRev > rev, true, "what is known of it changed")
    widths = {}
    MapLayer.drawRoute(map, to, 1, false, "view")
    eq(dashes(), 0, "drawn as road now, not replayed as before")
    Game.position, Route.legs, getTimestampMs, Game.known = savedPos, savedLegs, savedClock, savedKnown
end)

test("noticed, last review: widening honours every condition on the field; a refused road choice changes nothing; two maps never replay a leg the other has learned more of", function()
    eq(Query.print(Query.toggle(Query.parse("kind:item (kind:item axe)"), "kind", "building")), "kind:item,building (kind:item,building axe)")
    -- "Use this road" on a route with no leg to give it to: refused, and the road's other
    -- choice stays as it was.
    town2() px, py = 100, 10
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "avoid")
    eq(#Route.plan.avoid, 1)
    local savedLegs, savedNext = Route.legs, Route.nextStop
    Route.legs, Route.nextStop = {}, function() return nil end
    local undos = #Route.undo
    eq(Route.chooseRoad(Roads.at(200, 100, 10), "use"), false)
    Route.legs, Route.nextStop = savedLegs, savedNext
    eq(#Route.plan.avoid, 1, "still avoided") eq(#Route.undo, undos, "and no undo step")
    Route.clear() Route.resetUndo()
    -- Two maps drawing the same legs: what one learns of a leg makes the other draw afresh.
    local MapLayer = require "KnoxAtlas/ui/MapLayer"
    local Game = require "KnoxAtlas/Game"
    local sp, sl, sc, sk = Game.position, Route.legs, getTimestampMs, Game.known
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    Game.known = function(x) return x < 150 end
    local function panel() return { width = 400, height = 400, javaObject = { DrawLine = function() end, DrawTextureScaledColor = function() end } } end
    local leg = { pts = { 50, 50, 200, 50, 350, 80 }, stop = { x = 350, y = 80 }, startGap = 0, endGap = 0 }
    Route.legs = { leg }
    local big, mini = panel(), panel()
    local function to(x, y) return x, y end
    for _ = 1, 3 do MapLayer.drawRoute(big, to, 1, false, "big") end
    local keyBefore = big.kaRouteKey
    eq(keyBefore ~= nil, true)
    -- Within the same second: the leg is due, the rest of it has been found, and the
    -- minimap is the one that works it out.
    Game.known = function() return true end
    leg.runsAt = 5000 - 4000 - 350 - 1
    MapLayer.drawRoute(mini, to, 1, true, "mini")
    MapLayer.drawRoute(big, to, 1, false, "big")
    eq(big.kaRouteKey == keyBefore, false, "the big map did not replay its old drawing")
    Game.position, Route.legs, getTimestampMs, Game.known = sp, sl, sc, sk
end)

test("noticed, last delta: legs off the panel are not even looked at; an either whose every branch asks for a kind is widened in each branch", function()
    local q = Query.toggle(Query.parse("(kind:item axe) | (kind:item hammer)"), "kind", "building")
    eq(Query.print(q), "kind:item,building axe | kind:item,building hammer", "each branch widened, nothing added beside")
    eq(Query.hasFilter(q, "kind", "building"), true, "and shown ticked")
    eq(Query.print(Query.toggle(q, "kind", "building")), "kind:item axe | kind:item hammer", "clicked again: back")
    eq(Query.hasFilter(Query.parse("kind:item axe | hammer"), "kind", "item"), false, "a branch without it: not asked for")
    local MapLayer = require "KnoxAtlas/ui/MapLayer"
    local Game = require "KnoxAtlas/Game"
    local sp, sl, sc, sk = Game.position, Route.legs, getTimestampMs, Game.known
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    local asked = 0
    Game.known = function() asked = asked + 1 return true end
    local map = { width = 400, height = 400, javaObject = { DrawLine = function() end, DrawTextureScaledColor = function() end } }
    Route.legs = { { pts = { -900, 50, -700, 50, -500, 80 }, stop = { x = -500, y = 80 }, startGap = 0, endGap = 0 } }
    for _ = 1, 3 do MapLayer.drawRoute(map, function(x, y) return x, y end, 1, false, "v") end
    eq(asked, 0, "nothing worked out for a leg out of sight")
    Game.position, Route.legs, getTimestampMs, Game.known = sp, sl, sc, sk
end)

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
        local Why = require "KnoxAtlas/Why"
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
        local Recipes = require "KnoxAtlas/Recipes"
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
        local Actions = require "KnoxAtlas/ui/Actions"
        Route.env, Trip.env = routeEnv, tripEnv
        local Recipes = require "KnoxAtlas/Recipes"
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
        for _, row in ipairs(big) do if row.id == "needsall" then eq(row.when(), false, "100 items are too many for one search") end end
    end)
    test("the + Filter menu and the ALL_OF chip offer every facet and scope, written as the parser reads them", function()
        UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
        getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
        getText = getText or function(k) return k end
        local routeEnv, tripEnv = Route.env, Trip.env
        local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
        Route.env, Trip.env = routeEnv, tripEnv
        local job = { facets = { evidence = { seen = 2, likely = 5 }, floor = { [0] = 3, [2] = 1 }, region = { ["west point"] = 4 }, state = { hidden = 1 }, cat = {}, mod = {} }, none = { floor = 5 }, labels = {} }
        local function find(rows, id) for _, r in ipairs(rows) do if r.id == id then return r end end end
        local got
        local function apply(t2) got = Query.print(t2) end
        local rows = FilterMenu.add(Query.parse("axe saw"), job, apply)
        local ev = find(rows, "evidence").children()
        find(ev, "evidenceseen").run() eq(got, "axe saw evidence:seen")
        eq(find(ev, "evidenceseen").label, "UI_KnoxAtlas_facet_evidence_seen  2", "with how many results have it")
        find(ev, "evidenceunknown").run() eq(got, "axe saw evidence:?")
        local floors = find(find(FilterMenu.add(Query.parse("axe floor=0"), job, apply), "floor").children(), "floor2")
        floors.run() eq(got, "axe (floor=0 | floor=2)")
        eq(find(find(FilterMenu.add(Query.parse("axe floor=0"), job, apply), "floor").children(), "floor0").checked(), true)
        eq(find(find(rows, "floor").children(), "floorunknown").label, "UI_KnoxAtlas_flt_unknown_floor  5", "the ones with no floor are counted apart")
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
    local Access = require "KnoxAtlas/Access"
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
        local Why = require "KnoxAtlas/Why"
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
        local function title(id) return World.title(World.byId[id]) end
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
        local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
        Route.env, Trip.env = routeEnv, tripEnv
        local job = { facets = { access = { open = 3, closed = 2 }, cat = {}, mod = {} }, none = { access = 7 }, labels = {} }
        local function find(rows, id) for _, r in ipairs(rows) do if r.id == id then return r end end end
        local got
        local function apply(t2) got = Query.print(t2) end
        local rows = FilterMenu.add(Query.parse("kind:place"), job, apply)
        local access = find(rows, "access").children()
        eq(find(access, "accessopen").label, "UI_KnoxAtlas_facet_access_open  3")
        eq(find(access, "accessclosed").label, "UI_KnoxAtlas_facet_access_closed  2")
        eq(find(access, "accessunknown").label, "UI_KnoxAtlas_flt_unknown_access  7", "none seen, counted apart")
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
        local Watch = require "KnoxAtlas/Watch"
        local Work = require "KnoxAtlas/Work"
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
        local function put(sq, o) o.getSquare = function() return sq end sq.objects[#sq.objects + 1] = o return o end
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
        Work.finish(Watch.waysJob(player))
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
        Work.finish(Watch.waysJob(player))
        local byKey = {}
        for _, w in ipairs(Access.ways("0,0,10,10")) do byKey[w.x .. "," .. w.y .. w.edge] = w end
        eq(byKey["5,0N"].code, "X") near(byKey["5,0N"].at, 13)
        eq(byKey["0,5W"].code, "c", "not loaded is not gone") near(byKey["0,5W"].at, 12)
        near(byKey["8,0N"].at, 13, 1e-9, "seen again")
        -- A window taken off its square while the player looks (OnObjectAboutToBeRemoved): a gap.
        getSpecificPlayer = function() return player end
        Watch.wayRemoved(squares["0,8,0"].objects[1])
        for _, w in ipairs(Access.ways("0,0,10,10")) do byKey[w.x .. "," .. w.y .. w.edge] = w end
        eq(byKey["0,8W"].code, "x")
        -- Every way of it gone while the player was away (GPT's review): nothing of the building
        -- is found, and still each kept way on a loaded, seen square is a gap now.
        hour = 14
        for _, key in ipairs({ "8,0,0", "0,7,0", "0,9,0", "9,0,0" }) do squares[key].objects = {} end
        squares["0,8,0"].objects = {}
        Work.finish(Watch.waysJob(player))
        for _, w in ipairs(Access.ways("0,0,10,10")) do byKey[w.x .. "," .. w.y .. w.edge] = w end
        eq(byKey["8,0N"].code, "X") eq(byKey["0,7W"].code, "x") eq(byKey["0,9W"].code, "X") eq(byKey["9,0N"].code, "X") near(byKey["9,0N"].at, 14)
        eq(byKey["0,5W"].code, "c", "still not loaded")
        -- Not a door or a window: nothing asked of the game, nothing kept.
        local before = Access.version
        Watch.wayRemoved({ classes = { IsoObject = true } })
        eq(Access.version, before)
        getCell, getGameTime, getTimestampMs, instanceof, getSpecificPlayer = saved.getCell, saved.getGameTime, saved.getTimestampMs, saved.instanceof, saved.getSpecificPlayer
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
        local Watch = require "KnoxAtlas/Watch"
        local Work = require "KnoxAtlas/Work"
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
                isExterior = function() return true end, getSquare = function() return sq end }
            sq.special[#sq.special + 1] = o
            return o
        end
        -- No isExterior: a frame has none, so asking one fails the test.
        local function frame(sq, north, barricaded)
            local o = { classes = { IsoObject = true, IsoWindowFrame = true }, isNorth = function() return north end, isBarricaded = function() return barricaded == true end,
                getSquare = function() return sq end }
            o.hasWindow = function()
                for _, w in ipairs(sq.special) do if w.classes.IsoWindow and w.isNorth() == north then return true end end
                return false
            end
            sq.other[#sq.other + 1] = o
            return o
        end
        local function door(sq, north, part)
            local o = { classes = { IsoObject = true, IsoDoor = true }, part = part, isNorth = function() return north end, isOpen = function() return false end,
                isLockedByKey = noLock, isLocked = noLock, isBarricaded = function() return false end, isExterior = function() return true end, getSquare = function() return sq end }
            sq.special[#sq.special + 1] = o
            return o
        end
        -- Asking a built window whether it is open, or for any lock, fails the test.
        local function built(sq, north, barricaded)
            local o = { classes = { IsoObject = true, IsoThumpable = true }, isDoor = function() return false end, isWindow = function() return true end,
                isNorth = function() return north end, isBarricaded = function() return barricaded == true end, isOpen = function() error("a built window's open was read", 2) end,
                isLocked = noLock, isLockedByKey = noLock, isLockedByPadlock = noLock, getLockedByCode = noLock, getSquare = function() return sq end }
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
        getSpecificPlayer = function() return player end
        Work.finish(Watch.waysJob(player))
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
        Work.finish(Watch.waysJob(player))
        eq(byKey()["0,3W"].code, "C", "kept as last seen: the leaf only swung") eq(byKey()["0,4W"].code, "C") near(byKey()["0,3W"].at, 20)
        -- Every part of it destroyed: nothing of a double door is left within reach, so the ways are gone.
        hour = 23
        for i = 1, 4 do take(leaves[i].getSquare(), leaves[i]) end
        Work.finish(Watch.waysJob(player))
        for y = 2, 5 do eq(byKey()["0," .. y .. "W"].code, "X", "0," .. y) end
        getCell, getGameTime, getTimestampMs, instanceof, getSpecificPlayer, IsoDoor = saved.getCell, saved.getGameTime, saved.getTimestampMs, saved.instanceof, saved.getSpecificPlayer, saved.IsoDoor
        Access.reset()
    end)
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
    local Game = require "KnoxAtlas/Game"
    Revisit.reset()
    local value = { HoursForLootRespawn = 168, MaxItemsForLootRespawn = 5, SeenHoursPreventLootRespawn = 0, ConstructionPreventsLootRespawn = true }
    local told = {}
    local s1, s2, s3, s4 = getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText
    getSandboxOptions = function() return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end } end
    getSpecificPlayer = function() return {} end
    HaloTextHelper = { addBadText = function(_, text) told[#told + 1] = text end }
    getText = function(key, ...) return key end
    eq(Game.checkRules("test"), "first") eq(Game.checkRules("test"), "same") eq(#told, 0)
    value.MaxItemsForLootRespawn = 8
    eq(Game.checkRules("test"), "changed") eq(#told, 1) eq(told[1], "UI_KnoxAtlas_rulesChanged")
    eq(Game.checkRules("test"), "same") eq(#told, 1, "told once, not on every check")
    getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText = s1, s2, s3, s4
    Revisit.reset()
    -- A manifest from before the layout was kept: that part is not a change.
    local now = { game = "42.22.2 x", atlas = "2.2.1", mods = "A;B", layout = "A:42:1.0;B:common:2" }
    eq(#Game.manifestChanges({ game = "42.22.2 x", atlas = "2.2.1", mods = "A;B" }, now), 0)
    eq(table.concat(Game.manifestChanges({ game = "42.22.2 x", atlas = "2.2.1", mods = "A;B", layout = "A:42:1.0;B:42:2" }, now), ","), "layout", "a mod now read from another version folder")
    eq(table.concat(Game.manifestChanges({ game = "42.22.2 x", atlas = "2.2.1", mods = "B;A", layout = now.layout }, now), ","), "mods", "the same mods in another load order")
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
    eq(World.title(World.fromDef(defs[3])), "UI_KnoxAtlas_Basement", "a basement under no building says what it is")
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
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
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
    local Sightings = require "KnoxAtlas/Sightings"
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

-- Index partitions (DAT-05) -----------------------------------------------------------------------
-- What depends on what is the requirement's own example: the loot tables on the loot options and the
-- mods, the roads and buildings on the map and the mods.
local Index = require "KnoxAtlas/Index"
local function names(t) return table.concat(t, ",") end
test("partitions: a changed loot option affects the loot tables only; the map, the buildings and what is built from them", function()
    eq(names(Index.affected({ "loot" })), "loot")
    eq(names(Index.affected({ "map" })), "buildings,basements,roads,regions", "the basements are made from the buildings; the Region zones are read from the map")
    eq(names(Index.affected({ "mods" })), "items,recipes,models,buildings,basements,loot,roads,regions")
    eq(names(Index.affected({ "game" })), "items,recipes,models,buildings,basements,loot,roads,regions")
    eq(names(Index.affected({})), "")
end)
test("partitions: a fingerprint that cannot be read, or was never read, is not a change; a change is acted on once", function()
    Index.seen = {}
    eq(#Index.changes({ loot = "a", game = "g" }), 0, "first reading")
    eq(#Index.changes({ loot = nil, game = "g" }), 0, "unreadable now")
    eq(Index.seen.loot, "a", "and what was seen is kept")
    eq(names(Index.changes({ loot = "b", game = "g" })), "loot")
    eq(#Index.changes({ loot = "b", game = "g" }), 0, "the same again")
    eq(#Index.changes({ map = "m" }), 0, "a key not seen before has nothing to differ from")
end)

-- A loot index for the new options: only a sledgehammer; the old one (index()) has nails and a hammer.
local function newLootStarter(log, steps)
    return function(done, failed)
        log[#log + 1] = "loot"
        local step = Loot.builder({ modifier = function() return 1 end, multiplier = 1, rollsMultiplier = 1,
            suburbs = { toolstore = { shelves = { rolls = 1, items = { "Sledge", 20 } } } } })
        local n = 0
        Work.add("loot", function() n = n + 1 return n > steps and step() end, done, failed)
    end
end
local function resetIndexState()
    Index.seen, Index.building, Index.failed, Index.rebuilt, Index.starters, Index.ready = {}, {}, {}, {}, {}, true
    Index.stale, Index.fresh = {}, {}
    Work.queue, Work.front = {}, {}
end
local function likely()
    local out = {}
    for _, r in ipairs((Search.run("kind:item evidence:likely", 0, 0, 20))) do out[#out + 1] = r.title end
    table.sort(out)
    return table.concat(out, ",")
end
test("partitions: a loot rebuild is built aside; the old index stays whole until the last step, and only loot is built", function()
    index() resetIndexState()
    eq(likely(), "Hammer,Nails")
    local log, fresh, stale = {}, {}, {}
    Index.stale[1] = function(n) stale[#stale + 1] = names(n) end
    Index.fresh[1] = function(n) fresh[#fresh + 1] = names(n) end
    for _, n in ipairs(Index.names()) do Index.starters[n] = function() log[#log + 1] = "WRONG " .. n end end
    Index.starters.loot = newLootStarter(log, 5)
    Index.remember({ loot = "A", map = "m" })
    local changed, rebuilt = Index.check({ loot = "B", map = "m" }, "test")
    eq(names(changed), "loot") eq(names(rebuilt), "loot") eq(table.concat(log, ","), "loot", "no other partition was started")
    eq(Index.ready, false) eq(stale[1], "loot") eq(#fresh, 0)
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    for _ = 1, 3 do
        Work.tick(1, 1)
        eq(Index.ready, false) eq(likely(), "Hammer,Nails", "while it is built the old index is read, all of it")
        eq(Loot.ready, true)
    end
    for _ = 1, 400 do Work.tick(3, 3) end
    getTimestampMs = nil
    eq(Index.ready, true) eq(#fresh, 1) eq(fresh[1], "loot")
    eq(likely(), "Sledgehammer", "then the new one, none of the old")
end)
test("partitions: a search running while loot is rebuilt is cancelled, never finished on a mix, and asks again on the new data", function()
    index() resetIndexState()
    local clock3, shown = 0, nil
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local job = Search.job("kind:item evidence:likely", 0, 0, 20, {})
    Work.now("search", job.step, function() shown = job end)
    eq(Work.busy("search"), true, "the search is under way, not finished in its first slice")
    eq(shown, nil)
    local log = {}
    Index.starters.loot = newLootStarter(log, 0)
    Index.remember({ loot = "A" })
    Index.check({ loot = "B" }, "test")
    eq(Work.busy("search"), false, "cancelled when the data under it went stale")
    for _ = 1, 400 do Work.tick(3, 3) end
    eq(shown, nil, "its answer is never shown")
    eq(Index.ready, true)
    -- Asked again, as the search box does when the index is ready again.
    eq(likely(), "Sledgehammer")
    getTimestampMs = nil
end)
test("partitions: a partition changed while it is being built starts over; a failed one is tried again with the next", function()
    index() resetIndexState()
    local log, finish = {}, true
    Index.starters.loot = function(done, failed) log[#log + 1] = "loot" Work.add("loot", function() return finish end, done, failed) end
    Index.starters.roads = function(done, failed) log[#log + 1] = "roads" Work.add("roads", function() error("boom") end, done, failed) end
    local realPrint, clock3, snapshot = print, 0, Log.snapshot
    print, Log.snapshot = function() end, nil
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "loot", "roads" }, "one")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(Index.failed.roads, true) eq(Index.ready, false, "a partition that failed is not served as built")
    finish = false
    Index.rebuild({ "loot" }, "two")
    eq(table.concat(log, ","), "loot,roads,loot,roads", "the failed roads were tried again with the loot")
    -- Changed again before it was done: the unfinished loot job is replaced, not kept beside the new one.
    Index.rebuild({ "loot" }, "three")
    print, getTimestampMs, Log.snapshot = realPrint, nil, snapshot
    local n = 0
    for _, j in ipairs(Work.queue) do if j.name == "loot" then n = n + 1 end end
    eq(n, 1)
end)
test("partitions: a stale index tells the game, which says so once and is not ready until it is rebuilt", function()
    resetIndexState()
    -- What requiring Game registered went with the reset: load it afresh to register its hooks again.
    package.loaded["KnoxAtlas/Game"] = nil
    local routeEnv, tripEnv = Route.env, Trip.env
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local value = { FoodLootNew = 1, RollsMultiplier = 1, LootItemRemovalList = "" }
    local told, s1, s2, s3, s4 = {}, getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText
    getSandboxOptions = function()
        return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end, getCurrentLootMultiplier = function() return 1.5 end }
    end
    getSpecificPlayer = function() return {} end
    HaloTextHelper = { addBadText = function(_, text) told[#told + 1] = text end }
    getText = function(key) return key end
    local started = {}
    Index.starters.loot = function(done) started[#started + 1] = done end
    Game.ready = true
    Index.remember(Game.fingerprints(false))
    eq(#Game.checkIndex("test", false), 0) eq(#told, 0) eq(Game.ready, true)
    value.FoodLootNew = 2
    eq(names(Game.checkIndex("test", false)), "loot")
    eq(#told, 1) eq(told[1], "UI_KnoxAtlas_indexRebuilding") eq(Game.ready, false) eq(#started, 1)
    eq(#Game.checkIndex("test", false), 0) eq(#told, 1, "told once, not on every check") eq(#started, 1)
    -- An option this build lacks reads as unknown, not as zero.
    eq(string.find(Game.lootFingerprint(), "MedicalLootNew=?", 1, true) ~= nil, true)
    eq(string.find(Game.lootFingerprint(), "FoodLootNew=2;", 1, true) ~= nil, true)
    started[1]()
    eq(Game.ready, true)
    getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText = s1, s2, s3, s4
end)

test("partitions: a partition that fails stops what is made from it, and both are built again with the next change", function()
    index() resetIndexState()
    local log, fail = {}, true
    Index.starters.buildings = function(done, failed) log[#log + 1] = "buildings" Work.add("buildings", function() if fail then error("boom") end return true end, done, failed) end
    -- The linker never ends by itself here: it is still queued when the buildings fail.
    Index.starters.basements = function(done, failed) log[#log + 1] = "basements" Work.add("basements", function() return not fail end, done, failed) end
    Index.starters.loot = function(done, failed) log[#log + 1] = "loot" Work.add("loot", function() return true end, done, failed) end
    local realPrint, clock3, snapshot = print, 0, Log.snapshot
    print, Log.snapshot = function() end, nil
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "buildings", "basements" }, "one")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(Index.failed.buildings, true) eq(Index.failed.basements, true, "not linked against the old buildings and called done")
    eq(Work.busy("basements"), false, "its job was stopped")
    fail = false
    log = {}
    Index.rebuild({ "loot" }, "two")
    eq(table.concat(log, ","), "buildings,basements,loot", "the failed buildings are tried again, and the basements made from them with them")
    for _ = 1, 20 do Work.tick(3, 3) end
    print, getTimestampMs, Log.snapshot = realPrint, nil, snapshot
    eq(Index.ready, true)
end)
test("partitions: with a partition failed the rest is used and the failure said; it is tried again 10 s after, then 20 s, at most five times", function()
    index() resetIndexState()
    Index.retries, Index.retryAt = 0, nil
    local fails, fresh, now = 2, {}, 0
    Index.clock = function() return now end
    Index.fresh[1] = function(n, epoch, failed) fresh[#fresh + 1] = names(n) .. "/" .. names(failed or {}) end
    Index.starters.loot = function(done, failed) Work.add("loot", function() if fails > 0 then fails = fails - 1 error("boom") end return true end, done, failed) end
    Index.starters.items = function(done) Work.add("items", function() return true end, done) end
    Index.starters.recipes = function(done) Work.add("recipes", function() return true end, done) end
    local realPrint, clock3, snapshot = print, 0, Log.snapshot
    print, Log.snapshot = function() end, nil
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "items", "loot" }, "one")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(fresh[1], "items,recipes/loot", "told what was built (recipes are made from the items) and what failed") eq(Index.ready, false) eq(names(Index.failedNames()), "loot")
    -- It failed at 0: not before 10 s.
    eq(Index.retryDue(9999), false)
    eq(Index.retryDue(10000), true, "tried again 10 s after it failed")
    now = 10000
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(fresh[2], "/loot", "failed again")
    eq(Index.retryDue(29999), false)
    eq(Index.retryDue(30000), true, "then twice as long (20 s) after that")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(fresh[3], "loot/") eq(Index.ready, true) eq(#Index.failedNames(), 0)
    eq(Index.retryDue(1e9), false, "nothing to try again")
    -- One that never succeeds: five tries, then only a change of the game's data.
    fails = 1e9
    Index.rebuild({ "loot" }, "two")
    for _ = 1, 5 do Work.tick(3, 3) end
    local tries = 0
    for _ = 1, 20 do
        now = now + 400000
        if Index.retryDue(now) then tries = tries + 1 for _ = 1, 5 do Work.tick(3, 3) end end
    end
    eq(tries, 5, "tried five times, not for the whole session")
    Index.rebuild({ "loot" }, "changed")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(Index.retryDue(now + 10000), true, "a change of the game's data gives it its tries again")
    print, getTimestampMs, Log.snapshot, Index.clock = realPrint, nil, snapshot, nil
end)
test("partitions: the wait before a retry counts from the failure, even while another partition is still built", function()
    index() resetIndexState()
    Index.retries, Index.retryAt = 0, nil
    local now, finishRoads = 0, nil
    Index.clock = function() return now end
    Index.starters.loot = function(done, failed) Work.add("loot", function() error("boom") end, done, failed) end
    Index.starters.roads = function(done) finishRoads = done end
    local realPrint, clock3, snapshot = print, 0, Log.snapshot
    print, Log.snapshot = function() end, nil
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "loot", "roads" }, "one")
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(Index.failed.loot, true)
    now = 60000
    eq(Index.retryDue(now), false, "not while the roads are still built")
    finishRoads()
    eq(Index.retryDue(now), true, "due since 10 s after the loot failed at 0")
    print, getTimestampMs, Log.snapshot, Index.clock = realPrint, nil, snapshot, nil
end)
test("partitions: a roads read that fails part way does not put the half read in place", function()
    index() resetIndexState()
    local installed = "old roads"
    Index.starters.roads = function(done, failed)
        Work.add("streets", function() error("a street file would not read") end, nil, failed)
        Work.add("roads", function() installed = "half the roads" return true end, done, failed)
    end
    local realPrint, clock3, snapshot = print, 0, Log.snapshot
    print, Log.snapshot = function() end, nil
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    Index.rebuild({ "roads" }, "one")
    for _ = 1, 10 do Work.tick(3, 3) end
    print, getTimestampMs, Log.snapshot = realPrint, nil, snapshot
    eq(Index.failed.roads, true) eq(installed, "old roads", "what it had is kept")
end)
test("partitions: the loot multiplier moving with the days rebuilds the loot only in steps of 0.05, and says why", function()
    resetIndexState()
    package.loaded["KnoxAtlas/Game"] = nil
    local routeEnv, tripEnv = Route.env, Trip.env
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local value, multiplier = { FoodLootNew = 1, MaximumDiminishedLoot = 50, DaysUntilMaximumDiminishedLoot = 30 }, 1
    local told, s1, s2, s3, s4 = {}, getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText
    getSandboxOptions = function()
        return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end, getCurrentLootMultiplier = function() return multiplier end }
    end
    getSpecificPlayer = function() return {} end
    HaloTextHelper = { addBadText = function(_, text) told[#told + 1] = text end }
    getText = function(key) return key end
    local started = 0
    Index.starters.loot = function(done) started = started + 1 done() end
    Game.ready = true
    Index.remember(Game.fingerprints(false))
    -- Day 1 of 30 to 50%: 1 - 50*1/30/100, about 0.983; rounds to 1.00 still.
    multiplier = 1 - 50 * 1 / 30 / 100
    eq(#Game.checkIndex("test", false), 0) eq(started, 0)
    -- Day 2: about 0.967, which is 0.95 to the nearest 0.05.
    multiplier = 1 - 50 * 2 / 30 / 100
    eq(names(Game.checkIndex("test", false)), "lootScale") eq(started, 1)
    eq(told[#told], "UI_KnoxAtlas_lootThinning", "said as the days passing, not a setting changed")
    -- An option changed is a setting changed.
    value.DaysUntilMaximumDiminishedLoot = 60
    eq(names(Game.checkIndex("test", false)), "loot") eq(told[#told], "UI_KnoxAtlas_indexRebuilding") eq(started, 2)
    getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText = s1, s2, s3, s4
end)
test("partitions: a route being worked out when what it reads goes stale is worked out again; a preview and pick-all stopped are said", function()
    resetIndexState()
    package.loaded["KnoxAtlas/Game"] = nil
    local routeEnv, tripEnv = Route.env, Trip.env
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local value = { FoodLootNew = 1 }
    local told, s1, s2, s3, s4 = {}, getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText
    getSandboxOptions = function()
        return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end, getCurrentLootMultiplier = function() return 1 end }
    end
    getSpecificPlayer = function() return {} end
    HaloTextHelper = { addBadText = function(_, text) told[#told + 1] = text end }
    getText = function(key) return key end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    town2() px, py = 100, 10
    -- Legs worked out in the background, as in the game.
    Route.env.later = function(step, done, failed) Work.add("route", step, done, failed) end
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    eq(Route.busy, true) eq(Route.legs[1].waiting, true)
    Work.add("routePreview", function() return false end)
    Work.add("pickAll", function() return false end)
    local finish = nil
    Index.starters.loot = function(done) finish = done end
    Game.ready = true
    Index.remember(Game.fingerprints(false))
    value.FoodLootNew = 2
    Game.checkIndex("test", false)
    -- The loot is not read by a route or a preview: they go on. Pick-all reads it: stopped, and said.
    eq(Work.busy("route"), true) eq(Work.busy("routePreview"), true) eq(Work.busy("pickAll"), false)
    local said = table.concat(told, ",")
    eq(string.find(said, "UI_KnoxAtlas_pickAllStopped", 1, true) ~= nil, true)
    eq(string.find(said, "UI_KnoxAtlas_previewStopped", 1, true), nil)
    local version = Route.version
    finish()
    eq(Route.version, version, "the route left running is not started over when the loot is ready")
    -- The buildings are read by both: stopped, the preview said, and the route asked again when ready.
    Index.starters.buildings = function(done) finish = done end
    Index.starters.basements = function(done) done() end
    -- Only the way to one stop being worked out: asked again as it was asked, not the whole route.
    local stopId = Route.plan.stops[1].id
    Route.calculate("one leg", { only = { [stopId] = true } })
    eq(Route.busy, true)
    local realCalculate, asked = Route.calculate, nil
    Route.calculate = function(reason, scope) asked = scope return realCalculate(reason, scope) end
    Index.rebuild({ "buildings" }, "test")
    eq(Work.busy("route"), false) eq(Work.busy("routePreview"), false)
    eq(string.find(table.concat(told, ","), "UI_KnoxAtlas_previewStopped", 1, true) ~= nil, true, "the before and after asked for is said stopped")
    finish()
    eq(Game.ready, true)
    eq(Work.busy("route"), true, "asked again when the index is ready")
    Route.calculate = realCalculate
    eq(asked and asked.only and asked.only[stopId], true, "with the scope it was asked with")
    for _ = 1, 400 do Work.tick(3, 3) end
    eq(Route.busy, false) eq(Route.legs[1].waiting, nil, "the leg is worked out, not left waiting")
    Route.env.later = nil
    Route.clear()
    getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText, getTimestampMs = s1, s2, s3, s4, nil
end)

test("a submenu being filled when the index went stale is filled again when pointed at, from the new index only", function()
    resetIndexState()
    local Menus = require "KnoxAtlas/ui/Menus"
    -- Stand-ins for the game's context menu: options, submenus, clear.
    local function newMenu()
        local m = { options = {}, subs = {} }
        function m:addOption(name, target, fn, param) local o = { name = name, subOption = #self.options + 1 } self.options[#self.options + 1] = o return o end
        function m:addSubMenu(option, sub) self.subs[option.subOption] = sub end
        function m:getSubMenu(i) return self.subs[i] end
        function m:clear() self.options = {} end
        function m:isOptionSingleMenu() return false end
        function m:setOptionChecked() end
        return m
    end
    local saved = { ISContextMenu = ISContextMenu, JoypadState = JoypadState, getTimestampMs = getTimestampMs, getText = getText }
    ISContextMenu = { getNew = function() return newMenu() end }
    JoypadState = { players = {} }
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    getText = function(key) return key end
    local data, finish = "old", false
    local action = { id = "lazy", label = "Lazy", job = function()
        local out, seen = {}, data
        return function() if finish then out.value = seen return true end return false end, out
    end, children = function(ctx, out) return { { id = "v", label = out.value, run = function() end } } end }
    local menu = newMenu()
    Menus.fill(menu, { action }, { surface = "test" })
    local option = menu.options[1]
    local sub = menu.subs[option.subOption]
    option.onHighlight(nil, nil, true)
    eq(#Work.front + #Work.queue, 1, "being filled")
    -- The index goes stale: the job is cancelled; the data is being replaced.
    Index.starters.loot = function(done) finish = done end
    Index.rebuild({ "loot" }, "test")
    local doneLoot = finish
    finish = false
    data = "new"
    option.onHighlight(nil, nil, true)
    eq(#Work.front + #Work.queue, 0, "not asked again while the index is being built")
    doneLoot()
    finish = true
    option.onHighlight(nil, nil, true)
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(sub.options[1] and sub.options[1].name, "new", "filled from the new index")
    ISContextMenu, JoypadState, getTimestampMs, getText = saved.ISContextMenu, saved.JoypadState, saved.getTimestampMs, saved.getText
end)

test("saving: sightings of other players reach the disk before the container memory, which waits when they could not be written", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Others = require "KnoxAtlas/Others"
    local saved = { saveJob = Store.saveJob, save = Store.save, memJob = Memory.saveJob, memSave = Memory.save, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    local order, othersOk = {}, true
    Store.stamp = function() return true end
    Store.saveJob = function(name, rows)
        order[#order + 1] = name
        local out = { ok = false, stop = function() end }
        return function() out.ok = (name ~= "others") or othersOk return true end, out
    end
    Store.save = function(name) order[#order + 1] = name return true end
    Memory.saveJob = function() order[#order + 1] = "memory" return function() return true end, { written = 0, abandon = function() end } end
    Memory.save = function() order[#order + 1] = "memory" return 0 end
    Store.world, Game.loaded = "test", true
    local realGameTime = getGameTime
    getGameTime = function() return { getWorldAgeHours = function() return 5 end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local function run() for _ = 1, 20 do Work.tick(5, 5) end end
    local ok, why = pcall(function()
    Others.reset() Others.dirty = true
    Game.saveSoon() run()
    eq(order[1], "others", "the sightings first") eq(order[2], "memory", "then the memory")
    -- Sightings that could not be written: the memory waits, and they are kept to write.
    order, othersOk = {}, false
    Others.dirty = true
    Game.saveSoon() run()
    eq(table.concat(order, ","), "others", "the memory was not written over sightings that were lost") eq(Others.dirty, true)
    -- The full save too.
    order, othersOk = {}, true
    Others.dirty = true
    Game.save("test")
    eq(order[1], "others") eq(order[2], "memory")
    end)
    -- Put back whether or not it passed: a stand-in left in place would fail the tests after it.
    Store.saveJob, Store.save, Memory.saveJob, Memory.save, Store.world, Game.loaded, Store.stamp = saved.saveJob, saved.save, saved.memJob, saved.memSave, saved.world, saved.loaded, saved.stamp
    getTimestampMs, getGameTime = nil, realGameTime
    Others.reset()
    if not ok then error(why, 0) end
end)

test("saving: sightings that cannot be written three rounds running are marked lost and the memory is saved; not held back for good", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Others = require "KnoxAtlas/Others"
    local saved = { saveJob = Store.saveJob, save = Store.save, memJob = Memory.saveJob, world = Store.world, loaded = Game.loaded, stamp = Store.stamp, gt = getGameTime }
    local order, hour = {}, 10
    Store.stamp = function() return true end
    Store.saveJob = function(name)
        order[#order + 1] = name
        local out = { ok = false, stop = function() end }
        return function() out.ok = (name ~= "others") return true end, out
    end
    Store.save = function(name) order[#order + 1] = name return true end
    Memory.saveJob = function() order[#order + 1] = "memory" return function() return true end, { written = 0, abandon = function() end } end
    Store.world, Game.loaded, Game.othersFailures = "test", true, 0
    getGameTime = function() return { getWorldAgeHours = function() return hour end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local function run() for _ = 1, 30 do Work.tick(5, 5) end end
    local ok, why = pcall(function()
    Others.reset() Others.Lost.reset() Others.savedAt = 8
    local function memorySaved() for _, n in ipairs(order) do if n == "memory" then return true end end return false end
    local function wrote(name) for _, n in ipairs(order) do if n == name then return true end end return false end
    for round = 1, 2 do
        order = {} Others.dirty = true hour = 10 + round
        Game.saveSoon() run()
        eq(memorySaved(), false, "round " .. round .. ": the memory waits")
    end
    eq(Others.near(0, 0, nil, 9, 11), "unseen", "nothing marked lost yet")
    order = {} Others.dirty = true hour = 13
    Game.saveSoon() run()
    eq(memorySaved(), true, "the third round saves the memory")
    eq(wrote("otherslost"), true, "after the lost mark was written")
    -- In this session the sightings in memory are whole: nothing is lost here. The mark, from 8
    -- (the last write) to 13, is for a restart.
    eq(Others.near(0, 0, nil, 9, 11), "unseen")
    eq(Others.Lost.spans[1], 8) eq(Others.Lost.spans[2], 13)
    -- The sightings written at last: the mark goes.
    Store.saveJob = function(name) order[#order + 1] = name local out = { ok = false, stop = function() end } return function() out.ok = true return true end, out end
    order = {} Others.dirty = true hour = 14
    Game.saveSoon() run()
    eq(#Others.Lost.spans, 0, "cleared once they are written")
    end)
    Store.saveJob, Store.save, Memory.saveJob, Store.world, Game.loaded, Store.stamp, getGameTime = saved.saveJob, saved.save, saved.memJob, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
    Others.reset() Others.Lost.reset() Game.othersFailures = 0
    if not ok then error(why, 0) end
end)

test("saving: the lost mark for sightings that could not be written is on disk, and back after a restart", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Others = require "KnoxAtlas/Others"
    local saved = { gt = getGameTime, save = Store.save }
    local hour = 12
    getGameTime = function() return { getWorldAgeHours = function() return hour end } end
    files = {} Store.open(10)
    Others.reset() Others.Lost.reset() Others.savedAt = 8
    -- The sightings file cannot be written; any other can.
    Store.save = function(name, rows) if name == "others" then return false end return saved.save(name, rows) end
    eq(Game.markOthersLost(), true, "the mark itself was written")
    -- A restart: the files read back as Game reads them, the sightings first, then the mark.
    Others.reset() Others.Lost.reset()
    Others.load(Store.load("others") or {})
    Others.Lost.load(Store.load("otherslost") or {})
    eq(Others.near(0, 0, nil, 9, 11), "lost", "between the last write (8) and now (12): not known after the restart")
    eq(Others.near(0, 0, nil, 6, 7), "unseen", "before it: as it was")
    -- Not even the mark can be written: the memory is held back (false).
    Store.save = function() return false end
    eq(Game.markOthersLost(), false)
    Store.save, getGameTime = saved.save, saved.gt
    Others.reset() Others.Lost.reset()
end)
test("saving: a full save writes the container memory only when the journal and the revisits it may be newer than were written", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Journal = require "KnoxAtlas/Journal"
    local saved = { gt = getGameTime, save = Store.save, memSave = Memory.save, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    getGameTime = function() return { getWorldAgeHours = function() return 5 end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local wrote, refuse = {}, {}
    Store.stamp = function() return true end
    Store.save = function(name) wrote[#wrote + 1] = name return not refuse[name] end
    Memory.save = function() wrote[#wrote + 1] = "memory" return 0 end
    Store.world, Game.loaded = "test", true
    local function has(name) for _, n in ipairs(wrote) do if n == name then return true end end return false end
    Journal.dirty = true refuse.journal = true
    Game.save("test")
    eq(has("memory"), false, "the journal was not written: the memory is not written over it")
    eq(Journal.dirty, true, "and the journal is still to write")
    wrote, refuse = {}, {}
    Game.save("test")
    eq(has("journal"), true) eq(has("memory"), true, "once it is written, the memory is")
    Store.save, Memory.save, Store.world, Game.loaded, Store.stamp, getGameTime = saved.save, saved.memSave, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
end)

test("saving: a journal that cannot be written three rounds running does not hold the memory back; the span is a gap in the journal after a restart", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Journal = require "KnoxAtlas/Journal"
    local saved = { gt = getGameTime, save = Store.save, saveJob = Store.saveJob, memJob = Memory.saveJob, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    local hour = 20
    getGameTime = function() return { getWorldAgeHours = function() return hour end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local memory = 0
    local ok, why = pcall(function()
        files = {} Store.open(10)
        Store.stamp = function() return true end
        -- The journal file cannot be written; the rest can (the real Store writes them).
        Store.saveJob = function(name, rows)
            if name == "journal" then local out = { ok = false, stop = function() end } return function() return true end, out end
            return saved.saveJob(name, rows)
        end
        Memory.saveJob = function() memory = memory + 1 return function() return true end, { written = 0, abandon = function() end } end
        Store.world, Game.loaded = Store.world, true
        Game.derivedFailures, Game.derivedSavedAt = 0, 18
        Game.Unsaved.reset()
        local function round() Journal.dirty = true hour = hour + 1 Game.saveSoon() for _ = 1, 40 do Work.tick(5, 5) end end
        round() round()
        eq(memory, 0, "two rounds: the memory waits")
        round()
        eq(memory, 1, "the third: the span is kept and the memory saved")
        -- A restart: the journal as on disk (nothing), then the kept span read back after it.
        Journal.reset()
        Game.Unsaved.load(Store.load("unsaved") or {})
        local gap = Journal.entries[#Journal.entries]
        assert(gap and gap.kind == "gap", "a gap in the journal")
        eq(gap.why, "unsaved") eq(gap.since, 18, "since the journal was last written") eq(gap.at, 23)
    end)
    Store.save, Store.saveJob, Memory.saveJob, Store.world, Game.loaded, Store.stamp, getGameTime = saved.save, saved.saveJob, saved.memJob, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
    Journal.reset() Game.Unsaved.reset() Game.derivedFailures = 0
    if not ok then error(why, 0) end
end)
test("saving: sightings marked lost start when this session last wrote them, or when it began, never at hour 0", function()
    local Game = require "KnoxAtlas/Game"
    local Others = require "KnoxAtlas/Others"
    local saved = { gt = getGameTime, save = Store.save }
    local hour = 50
    getGameTime = function() return { getWorldAgeHours = function() return hour end } end
    Store.save = function() return true end
    Others.reset() Others.Lost.reset()
    -- Loaded at hour 50 (Game.KEPT's after for the sightings), nothing written since.
    for _, k in ipairs(Game.KEPT) do if k.name == "others" and k.after then k.after(Others) end end
    hour = 60
    eq(Game.markOthersLost(), true)
    -- The mark (for a restart) covers this session since it began (50), not earlier sessions' time.
    eq(Others.Lost.spans[1], 50, "since the session began, never hour 0") eq(Others.Lost.spans[2], 60)
    Store.save, getGameTime = saved.save, saved.gt
    Others.reset() Others.Lost.reset() Others.savedAt = nil
end)

test("saving: spans kept for an unwritable journal are merged past 20, never dropped; cleared by a full save that writes it; the last write is when its rows were taken", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local Journal = require "KnoxAtlas/Journal"
    local saved = { gt = getGameTime, save = Store.save, saveJob = Store.saveJob, memJob = Memory.saveJob, memSave = Memory.save, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    local hour = 100
    getGameTime = function() return { getWorldAgeHours = function() return hour end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local ok, why = pcall(function()
        Store.stamp = function() return true end
        local written = {}
        Store.save = function(name, rows) written[name] = rows return true end
        -- 25 failed sessions' spans, one hour each, 1..2, 3..4, ... 49..50.
        Game.Unsaved.reset()
        for i = 1, 25 do
            Game.derivedSavedAt, hour = 2 * i - 1, 2 * i
            eq(Game.markDerivedLost({ "journal" }), true)
        end
        local rows = Game.Unsaved.rows_
        eq(#rows, 20)
        -- The oldest six made one (1..12), the rest as they were: every hour lost is still covered.
        eq(rows[1].since, 1) eq(rows[1].at, 12) eq(rows[2].since, 13) eq(rows[20].at, 50)
        -- A full save that writes the journal: the spans go, and the file is written empty.
        Store.world, Game.loaded = "test", true
        Memory.save = function() return 0 end
        Journal.dirty = true hour = 60
        Game.save("test")
        eq(#Game.Unsaved.rows_, 0) eq(written.unsaved and #written.unsaved, 0, "the kept spans cleared on disk")
        -- The time of the last write is when the rows were taken, not when the write finished.
        Store.saveJob = function(name, rows)
            local out = { ok = false, stop = function() end }
            return function() hour = hour + 0.5 out.ok = true return true end, out -- time passes while it is written
        end
        Memory.saveJob = function() return function() return true end, { written = 0, abandon = function() end } end
        hour = 70 Journal.dirty = true
        Game.saveSoon() for _ = 1, 40 do Work.tick(5, 5) end
        eq(Game.derivedSavedAt, 70, "taken at 70, written after")
    end)
    Store.save, Store.saveJob, Memory.saveJob, Memory.save, Store.world, Game.loaded, Store.stamp, getGameTime = saved.save, saved.saveJob, saved.memJob, saved.memSave, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
    Journal.reset() Game.Unsaved.reset() Game.derivedFailures = 0
    if not ok then error(why, 0) end
end)

test("saving: an unsaved gap is shown from its own file, never written into the journal (an older version would set it aside); earlier sessions' spans stay; revisits alone leave no gap", function()
    local Game = require "KnoxAtlas/Game"
    local Journal = require "KnoxAtlas/Journal"
    local saved = { gt = getGameTime, save = Store.save }
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    local wrote = {}
    Store.save = function(name, rows) wrote[name] = rows return true end
    local ok, why = pcall(function()
        Journal.reset() Game.Unsaved.reset()
        Game.Unsaved.load({ { t = "gap", since = 80, at = 90 } })
        local gap = Journal.entries[#Journal.entries]
        eq(gap.why, "unsaved") eq(gap.transient, true)
        for _, row in ipairs(Journal.rows()) do assert(row.why ~= "unsaved", "not in the journal file") end
        -- This session's span, then the journal written: only this session's goes.
        Game.derivedSavedAt = 95
        eq(Game.markDerivedLost({ "journal" }), true)
        eq(#Game.Unsaved.rows_, 2)
        Game.Unsaved.written()
        eq(#Game.Unsaved.rows_, 1) eq(Game.Unsaved.rows_[1].since, 80, "the earlier session's span stays")
        -- Revisit counts not written: fewer pairs counted, no journal gap.
        wrote = {}
        eq(Game.markDerivedLost({ "revisit" }), true)
        eq(wrote.unsaved, nil, "no gap written for revisits alone") eq(#Game.Unsaved.rows_, 1)
        -- Past the journal's retention (28 days by default, 672 hours), a span is let go at load.
        getGameTime = function() return { getWorldAgeHours = function() return 1000 end } end
        Journal.reset() Game.Unsaved.reset()
        Game.Unsaved.load({ { t = "gap", since = 1, at = 2 } })
        eq(#Game.Unsaved.rows_, 0)
    end)
    Store.save, getGameTime = saved.save, saved.gt
    Journal.reset() Game.Unsaved.reset()
    if not ok then error(why, 0) end
end)

test("saving: an earlier session's span merged past 20 stays one of the earlier session's; the full save writes the sightings once, with their mark handled", function()
    local Game = require "KnoxAtlas/Game"
    local Others = require "KnoxAtlas/Others"
    local saved = { gt = getGameTime, save = Store.save, memSave = Memory.save, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local ok, why = pcall(function()
        getGameTime = function() return { getWorldAgeHours = function() return 200 end } end
        local written = {}
        Store.save = function(name, rows) written[#written + 1] = name return true end
        -- 20 spans from earlier sessions, then one of this session's: the oldest two merge.
        local rows = {}
        for i = 1, 20 do rows[i] = { t = "gap", since = i * 2, at = i * 2 + 1 } end
        Game.Unsaved.reset() Game.Unsaved.load(rows)
        Game.derivedSavedAt = 190
        eq(Game.markDerivedLost({ "journal" }), true)
        eq(#Game.Unsaved.rows_, 20) eq(Game.Unsaved.rows_[1].since, 2) eq(Game.Unsaved.rows_[1].at, 5) eq(Game.Unsaved.rows_[1].loaded, true)
        Game.Unsaved.written()
        eq(#Game.Unsaved.rows_, 19, "only this session's span went") eq(Game.Unsaved.rows_[1].since, 2, "the merged earlier ones stay")
        -- A full save: the sightings are written once, by the step that clears their mark.
        Others.reset() Others.Lost.reset() Others.Lost.add(150, 160) Others.dirty = true
        Store.world, Game.loaded, Store.stamp = "test", true, function() return true end
        Memory.save = function() return 0 end
        written = {}
        Game.save("test")
        local n = 0
        for _, name in ipairs(written) do if name == "others" then n = n + 1 end end
        eq(n, 1, "written once") eq(#Others.Lost.spans, 0, "the mark cleared with it")
    end)
    Store.save, Memory.save, Store.world, Game.loaded, Store.stamp, getGameTime = saved.save, saved.memSave, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
    Game.Unsaved.reset() Others.reset() Others.Lost.reset()
    if not ok then error(why, 0) end
end)

test("saving: gaps shown from unsaved.txt never push real journal entries out nor mark it changed; the journal written clears this session's spans even when the revisits are not", function()
    local Game = require "KnoxAtlas/Game"
    local Journal = require "KnoxAtlas/Journal"
    local saved = { gt = getGameTime, save = Store.save, saveJob = Store.saveJob, memJob = Memory.saveJob, world = Store.world, loaded = Game.loaded, stamp = Store.stamp }
    getGameTime = function() return { getWorldAgeHours = function() return 900 end } end
    local clock3 = 0
    getTimestampMs = function() clock3 = clock3 + 1 return clock3 end
    local ok, why = pcall(function()
        Journal.reset()
        for i = 1, Journal.MOST do Journal.entries[i] = { kind = "change", at = 800 + i / 10, since = 700, key = "k" .. i, added = { a = 1 } } end
        Journal.dirty = false
        Game.Unsaved.reset()
        Game.Unsaved.load({ { t = "gap", since = 600, at = 610 }, { t = "gap", since = 620, at = 630 } })
        local real = 0
        for _, e in ipairs(Journal.entries) do if not e.transient then real = real + 1 end end
        eq(real, Journal.MOST, "every real entry kept") eq(Journal.dirty, false, "nothing new to write")
        eq(#Journal.rows(), Journal.MOST)
        -- This session's span; then a round where the journal is written and the revisits are not.
        Game.derivedSavedAt = 880
        Store.save = function() return true end
        eq(Game.markDerivedLost({ "journal" }), true)
        eq(#Game.Unsaved.rows_, 3)
        local Revisit = require "KnoxAtlas/Revisit"
        Store.stamp = function() return true end
        Store.saveJob = function(name, rows) local out = { ok = (name ~= "revisit"), stop = function() end } return function() return true end, out end
        Memory.saveJob = function() return function() return true end, { written = 0, abandon = function() end } end
        Store.world, Game.loaded = "test", true
        Journal.dirty, Revisit.dirty = true, true
        Game.saveSoon() for _ = 1, 40 do Work.tick(5, 5) end
        eq(#Game.Unsaved.rows_, 2, "this session's span went with the journal written") eq(Game.derivedSavedAt, 900)
    end)
    Store.save, Store.saveJob, Memory.saveJob, Store.world, Game.loaded, Store.stamp, getGameTime = saved.save, saved.saveJob, saved.memJob, saved.world, saved.loaded, saved.stamp, saved.gt
    getTimestampMs = nil
    Journal.reset() Game.Unsaved.reset() Game.derivedFailures = 0
    if not ok then error(why, 0) end
end)

-- A partition's builder leaves what is there alone until its last step (no half-built partition is visible).
test("partitions: items, recipes and buildings are built aside and put in place whole", function()
    index()
    local oldGroups, oldBuildings = Items.groups, World.buildings
    local step = Items.builder(list({ item("Saw", "Base.Saw", "Tool"), item("Axe", "Base.Axe", "Tool") }))
    step()
    eq(Items.groups, oldGroups, "a step in: the old groups")
    eq(Items.byName["Saw"], nil)
    eq(Items.byName["Nails"] ~= nil, true)
    step() eq(step(), true)
    eq(#Items.groups, 2) eq(Items.byName["Nails"], nil) eq(Items.byType["Base.Axe"].name, "Axe")
    local wstep = World.builder(list({ building(0, 0, "bedroom"), building(500, 0, "kitchen") }))
    wstep()
    eq(World.buildings, oldBuildings, "the old buildings until the last step")
    wstep() eq(wstep(), true)
    eq(#World.buildings, 2) eq(World.count, 2) eq(World.byRoom.toolstore, nil)
    local Recipes = require "KnoxAtlas/Recipes"
    local old = Recipes.list
    local rstep = Recipes.builder({ size = function() return 0 end }, nil)
    eq(Recipes.list, old, "recipes untouched until done")
    while not rstep() do end
    eq(#Recipes.list, 0)
end)
-- Search gaps: the cost of a step, how far off the route (detour), explanations, vehicle models ----
-- Expected values are worked out by hand from the requirement; the old street phase made
-- 20 streets x 101 probes (2,020 calls into the game) in a single step of "a".
do
    local function longStreet(n, y)
        return { name = "Avenue " .. n, lower = "avenue " .. n, width = 6, pts = { 0, y, 3000, y }, cum = { 0, 3000 }, length = 3000 }
    end
    local function streetsOf(list) Roads.streets = list end
    local function names(text, env)
        local out = {}
        for _, r in ipairs((Search.run(text, 0, 0, 20, env or { now = 10 }))) do out[#out + 1] = r.title end
        table.sort(out)
        return table.concat(out, ",")
    end
    test("a one-letter search: a step asks the game about a bounded number of street points, however many streets there are", function()
        index()
        local list = {}
        for i = 1, 60 do list[i] = longStreet(i, i * 10) end
        streetsOf(list)
        local calls = 0
        local env = { known = function() calls = calls + 1 return false end, knownBuilding = function() return false end }
        local job = Search.job("kind:street a", 0, 0, 100, env)
        local most, steps = 0, 0
        repeat
            local before = calls
            local done = job.step()
            steps = steps + 1
            if calls - before > most then most = calls - before end
        until done
        -- Every probe costs at least one unit and a step stops once STEP_UNITS are spent.
        assert(most <= Search.STEP_UNITS, "a step made " .. most .. " calls")
        assert(most >= 1, "something was asked")
        eq(#job.results, 0, "nothing discovered, nothing shown") eq(job.total, 0)
        -- 60 streets x (middle + 101 points): done in steps, not in one.
        assert(steps > 100, "took " .. steps .. " steps")
        town2()
    end)
    test("a one-letter search: regions are looked up a bounded number at a step and every street is still found", function()
        index()
        local list = {}
        for i = 1, 60 do list[i] = longStreet(i, i * 10) end
        streetsOf(list)
        local lookups = 0
        World.zonesAt = function() lookups = lookups + 1 return nil end
        local env = { known = function() return true end, knownBuilding = function() return true end }
        local job = Search.job("kind:street avenue", 0, 0, 100, env)
        local most = 0
        repeat
            local before = lookups
            local done = job.step()
            if lookups - before > most then most = lookups - before end
        until done
        -- A lookup costs COST.region (6) units: at most ceil(40 / 6) = 7 before a step is spent.
        assert(most <= 7, "a step made " .. most .. " lookups")
        eq(job.total, 60) eq(#job.results, 60) eq(job.facets.kind.street, 60)
        eq(lookups, 60, "one lookup for each street, however often it is asked")
        eq(job.none.region, 60, "the game gave no region: not known, counted apart")
        World.zonesAt = nil
        town2()
    end)
    test("a pattern is charged for its work: a step with a slow one costs about what a step without one does", function()
        local Regex = require "KnoxAtlas/Regex"
        index()
        local list = {}
        for i = 1, 60 do
            local n = "north something long avenue road " .. i
            list[i] = { name = n, lower = n, width = 6, pts = { 0, i * 10, 3000, i * 10 }, cum = { 0, 3000 }, length = 3000 }
        end
        streetsOf(list)
        -- Work counted by the Lua machine itself: instructions, in hundreds.
        local count = 0
        local function counting(on) if on then debug.sethook(function() count = count + 1 end, "", 100) else debug.sethook() end end
        local env = { known = function() return true end, knownBuilding = function() return true end }
        local function worst(text)
            local job = Search.job("kind:street " .. text, 0, 0, 100, env)
            local most, steps = 0, 0
            repeat
                count = 0
                counting(true)
                local done = job.step()
                counting(false)
                steps = steps + 1
                if count > most then most = count end
            until done
            return most, steps, job
        end
        -- The same streets and nothing matching: a word, and a pattern with word edges that
        -- reads each name for a long time (several hundred of Regex.BUDGET) and finds nothing.
        local plain = worst("zzzq")
        local pattern = "\\b\\w+\\s\\w+q"
        local slow, steps, job = worst("/" .. pattern .. "/")
        eq(job.problem, nil, "not too slow to answer") eq(job.total, 0) eq(#job.results, 0)
        -- One test of it on one name, outside the search.
        local r = Regex.compile(pattern)
        count = 0
        counting(true)
        local hit, work = r:matches(list[1].lower)
        counting(false)
        local one = count
        eq(hit, false) eq(work > 100, true, "a slow test: " .. tostring(work))
        -- A step does at least one thing: at most a step's worth of other work and one test past
        -- it. Charged as one record, a step judged 20 names, twenty tests.
        assert(slow <= plain + 2 * one, "worst step " .. slow .. "00 instructions; one without a pattern " .. plain .. "00, one test " .. one .. "00")
        assert(steps >= 60, "a name or so a step: " .. steps .. " steps")
        town2()
    end)
    test("a pattern's work is what its tests took, added up in Regex.work", function()
        local Regex = require "KnoxAtlas/Regex"
        local before = Regex.work
        local r = Regex.compile("zz")
        local _, a = r:matches("abc")
        local _, b = r:matches(string.rep("q", 40))
        -- Every character read costs one unit at least: three, then forty.
        eq(a >= 3, true, tostring(a)) eq(b >= 40, true, tostring(b))
        eq(Regex.work - before, a + b)
        -- Given up: past BUDGET, and counted.
        local _, c = Regex.compile("[a-z]+x"):matches(string.rep("q", 2 * Regex.BUDGET))
        eq(c > Regex.BUDGET, true, tostring(c)) eq(Regex.work - before, a + b + c)
    end)
    test("how far off the route is a facet in four bands, composing like the others", function()
        index()
        -- The distance from the route is |y| here: a route along y = 0.
        local function along(_, y) return math.abs(y) end
        Places.list = { { name = "A", x = 5, y = 50, id = 1 }, { name = "B", x = 5, y = 200, id = 2 }, { name = "C", x = 5, y = 500, id = 3 },
            { name = "D", x = 5, y = 2000, id = 4 }, { name = "E", x = 5, y = 100, id = 5 }, { name = "F", x = 5, y = 99, id = 6 }, { name = "G", x = 5, y = 300, id = 7 } }
        local function names(text, env)
            local out = {}
            for _, r in ipairs((Search.run(text, 0, 0, 20, env or { along = along }))) do out[#out + 1] = r.title end
            table.sort(out)
            return table.concat(out, ",")
        end
        -- Under 100 is near, under 300 short, under 1000 long, the rest far.
        eq(names("kind:saved detour:near"), "A,F") eq(names("kind:saved detour:short"), "B,E") eq(names("kind:saved detour:long"), "C,G") eq(names("kind:saved detour:far"), "D")
        eq(names("kind:saved detour:near,far"), "A,D,F", "two values of one facet: either")
        eq(names("kind:saved detour:near name:a"), "A", "composes with other conditions")
        eq(names("kind:saved -detour:near"), "B,C,D,E,G")
        local _, _, _, job = Search.run("kind:saved", 0, 0, 20, { along = along })
        eq(job.facets.detour.near, 2) eq(job.facets.detour.short, 2) eq(job.facets.detour.long, 2) eq(job.facets.detour.far, 1) eq(job.none.detour, nil)
        -- Narrowed by the facet, the counts are those of what is left.
        _, _, _, job = Search.run("kind:saved detour:far", 0, 0, 20, { along = along })
        eq(job.facets.detour.far, 1) eq(job.facets.detour.near, nil)
        -- No route: it does not apply (neither a band nor unknown), and nothing is left out as unknown.
        eq(names("kind:saved detour:near", {}), "") eq(names("kind:saved detour:near", { along = function() return nil end }), "")
        _, _, _, job = Search.run("kind:saved detour:near", 0, 0, 20, { along = function() return nil end })
        eq(job.unknown, 0) eq(job.facets.detour.near, nil)
        _, _, _, job = Search.run("kind:saved", 0, 0, 20, { along = function() return nil end })
        eq(job.none.detour, nil, "no route is not 'no distance known'")
        eq(job.facets.detour.near, nil) eq(job.facets.detour.far, nil)
        -- The same text through the parser and printer, and ticked from the facet list.
        for _, text in ipairs({ "detour:near", "detour:near,far", "kind:saved detour:long" }) do
            local tree = assert(Query.parse(text), text)
            eq(Query.print(tree), text) assert(same(Query.parse(Query.print(tree)), tree), text)
        end
        eq(Query.print(Query.toggle(Query.parse("kind:saved"), "detour", "near")), "kind:saved detour:near")
        eq(Query.print(Query.toggle(Query.parse("detour:near"), "detour", "far")), "detour:near,far", "clicked as typed")
        eq(select(2, Query.parse("detour:nearby")), "value") eq(select(2, Query.parse("detour:sh")), "unfinished")
        Places.list = {}
    end)
    -- Vehicle models: scripts as the game's VehicleScript gives them (getName, getFullName, the
    -- module's name, getCarModelName). Names are what ISVehicleMenu.getVehicleDisplayName gives.
    local Models = require "KnoxAtlas/Models"
    local function script(module, name, carName, broken)
        return { getName = function() if broken then error("unreadable") end return name end, getFullName = function() return module .. "." .. name end,
            getModule = function() return { getName = function() return module end } end, getCarModelName = function() return carName end }
    end
    local translations = { IGUI_VehicleNameCarNormal = "Chevalier Nyala", IGUI_VehicleNameStepVan = "Chevalier Step Van", IGUI_VehicleNameCarNormalSmashed = "Wrecked Chevalier Nyala" }
    local function withText(fn)
        local oldOrNull, oldText = getTextOrNull, getText
        getTextOrNull = function(k) return translations[k] end
        getText = function(k, a) if k == "IGUI_VehicleNameBurntCar" then return "Burnt " .. a end return translations[k] or k end
        local ok, why = pcall(fn)
        getTextOrNull, getText = oldOrNull, oldText
        if not ok then error(why, 0) end
    end
    local function modelWorld()
        Models.load(list({ script("Base", "CarNormal", "CarNormal"), script("Base", "CarNormalBurnt", "CarNormalBurnt"), script("Base", "StepVan_Citr8", "StepVan"),
            script("MyMod", "Hauler", nil), script("Base", "Broken", nil, true) }))
    end
    test("vehicle models are read from the game's scripts a few at a time, named as the game names a vehicle", function()
        withText(function()
            local scripts, reads = {}, 0
            for i = 1, 45 do
                local sc = script("Base", "Car" .. i, nil)
                local get = sc.getName
                sc.getName = function() reads = reads + 1 return get() end
                scripts[i] = sc
            end
            local step, most = Models.builder(list(scripts)), 0
            repeat
                local before = reads
                local done = step()
                if reads - before > most then most = reads - before end
            until done
            eq(most, Models.PER_STEP, "a step reads PER_STEP scripts") eq(#Models.list, 45) eq(Models.ready, true) eq(Models.failed, 0)
            modelWorld()
            eq(#Models.list, 4) eq(Models.failed, 1, "the one that could not be read is counted, not skipped silently") eq(Models.ready, true)
            local by = Models.byFull
            eq(by["base.carnormal"].name, "Chevalier Nyala", "the translation of the car model name")
            eq(by["base.carnormalburnt"].name, "Burnt Chevalier Nyala", "a wreck is burnt plus the car it was")
            eq(by["base.stepvan_citr8"].name, "Chevalier Step Van", "the car model name, not the script's, is translated")
            eq(by["mymod.hauler"].name, "Hauler", "no translation: the script's own name, nothing made up")
            eq(by["mymod.hauler"].moduleName, "MyMod")
        end)
    end)
    test("vehicle models are searched as kind:model, apart from kind:vehicle, with the player's own counted", function()
        index()
        withText(modelWorld)
        Memory.vehicles = { k1 = { key = "k1", script = "Base.CarNormal", name = "Dad's car", x = 3, y = 40, own = true, at = 4 },
            k2 = { key = "k2", script = "Base.CarNormal", name = "Spare", x = 9, y = 9, own = true, at = 8 },
            k3 = { key = "k3", script = "MyMod.Hauler", name = "Not mine", x = 9, y = 9, at = 8 } }
        eq(names("kind:model"), "Burnt Chevalier Nyala,Chevalier Nyala,Chevalier Step Van,Hauler")
        eq(names("kind:model nyala"), "Burnt Chevalier Nyala,Chevalier Nyala") eq(names("kind:model burnt"), "Burnt Chevalier Nyala")
        eq(names("kind:model van"), "Chevalier Step Van") eq(names("kind:model stepvan_citr8"), "Chevalier Step Van", "found by script name too")
        eq(names("kind:model id:base.carnormal"), "Chevalier Nyala", "a whole ID is one model") eq(names("kind:model mod:mymod"), "Hauler")
        eq(names("kind:vehicle"), "Dad's car,Spare", "only the player's own vehicles; a model is not a vehicle")
        local rows, _, _, job = Search.run("kind:model nyala", 0, 0, 10, { now = 10 })
        eq(rows[1].title, "Chevalier Nyala", "the name as typed first") eq(rows[1].count, 2) eq(rows[1].newest, 8) eq(rows[1].evidence[1], "seen")
        eq(rows[2].count, 0) eq(rows[2].evidence[1], "definition", "defined, none of yours")
        eq(job.facets.kind.model, 2) eq(job.facets.mod.Base, 2, "counted by the model's module") eq(job.modelsMissing, true, "one script could not be read")
        eq(names("kind:model count>0"), "Chevalier Nyala") eq(names("kind:model count=0"), "Burnt Chevalier Nyala,Chevalier Step Van,Hauler")
        eq(names("kind:model evidence:seen"), "Chevalier Nyala") eq(names("kind:model evidence:definition"), "Burnt Chevalier Nyala,Chevalier Step Van,Hauler")
        eq(names("kind:model fresh:day"), "Chevalier Nyala", "last seen 2 hours before now") eq(names("kind:model fresh:?"), "Burnt Chevalier Nyala,Chevalier Step Van,Hauler", "never seen is not known")
        eq(names("kind:model age<5"), "Chevalier Nyala") eq(select(4, Search.run("kind:model age<5", 0, 0, 10, { now = 10 })).unknown, 3)
        -- Everything, not only the best few, when asked to pick all.
        eq(#Search.run("kind:model", 0, 0, 2, { now = 10 }), 2)
        Models.load(list({})) eq(select(4, Search.run("kind:model", 0, 0, 10, { now = 10 })).modelsMissing, nil, "all read: nothing missing")
        Models.reset() eq(select(4, Search.run("kind:model", 0, 0, 10, { now = 10 })).modelsMissing, true, "not read yet is said")
        Memory.vehicles = {}
    end)
    test("a model's menu finds the player's own vehicles of it, through the parser", function()
        index()
        UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
        getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
        getText = getText or function(k) return k end
        local Actions = require "KnoxAtlas/ui/Actions"
        withText(modelWorld)
        Memory.vehicles = { k1 = { key = "k1", script = "Base.CarNormal", name = "Dad's car", x = 3, y = 40, own = true, at = 4 },
            k2 = { key = "k2", script = "MyMod.Hauler", name = "Hauler of mine", x = 9, y = 9, own = true, at = 8 } }
        local rows = Search.run("kind:model nyala", 0, 0, 10, { now = 10 })
        local asked
        local menu = Actions.modelMenu(rows[1], function(text) asked = text end)
        local find
        for _, r in ipairs(menu) do if r.id == "find" then find = r end end
        eq(find ~= nil, true, "a model of which one is remembered offers to find it") find.run()
        eq(asked, "kind:vehicle id:base.carnormal")
        eq(names(asked), "Dad's car", "the text the menu wrote finds that vehicle and not the other")
        asked = nil
        local none = Actions.modelMenu(rows[2], function(text) asked = text end)
        for _, r in ipairs(none) do eq(r.id ~= "find", true, "none of yours: nothing to find") end
        -- A script ID with an underscore is written in quotes, and still means the same.
        Memory.vehicles = { k3 = { key = "k3", script = "Base.StepVan_Citr8", name = "Delivery", x = 1, y = 1, own = true, at = 2 } }
        local text = "kind:vehicle " .. Query.term("id", { "base.stepvan_citr8" })
        eq(text, 'kind:vehicle id:"base.stepvan_citr8"') eq(names(text), "Delivery") eq(Query.print(Query.parse(text)), text)
        Memory.vehicles = {}
    end)
    -- "Why this result" (QRY-08): every reason, the evidence and the age, a line each. `say`
    -- writes the key and its arguments, so each line is checked as the words that were meant.
    local Why = require "KnoxAtlas/Why"
    local function say(key, ...) if select("#", ...) == 0 then return key end return key .. ":" .. table.concat({ ... }, "|") end
    local function lines(result, extra)
        local env = { say = say, ago = function(newest) return "ago" .. tostring(newest) end, chance = function(c) return c >= 0.3 and "Common" or "Rare" end,
            source = function(id) return string.upper(id) end }
        for k, v in pairs(extra or {}) do env[k] = v end
        return table.concat(Why.lines(result, env), ";")
    end
    test("why this result: each reason, the evidence and the age as lines of their own", function()
        eq(lines({ kind = "item", why = { "name=hammer", "cat=tool" }, evidence = { "seen", "likely" }, newest = 8 }),
            "why_kind:kind_item;why_matched:why_name:hammer;why_matched:why_field:cat|tool;why_evidence:ev_seen:ago8;why_evidence:ev_likely",
            "seen with its age, then the loot tables; nothing more about the age, it was said")
        eq(lines({ kind = "item", why = { "name=nails" }, evidence = { "definition" } }),
            "why_kind:kind_item;why_matched:why_name:nails;why_evidence:ev_definition;why_neverSeen", "an item never seen says so")
        eq(lines({ kind = "saved", evidence = { "saved" } }), "why_kind:kind_saved;why_matchedNone;why_evidence:ev_saved", "only filters: said, and no age to ask for")
        eq(lines({ kind = "vehicle", why = { "name=van" }, evidence = { "seen" } }), "why_kind:kind_vehicle;why_matched:why_name:van;why_evidence:ev_seenNoAge")
        eq(lines({ kind = "x", why = { "name=a" }, evidence = { "listed" }, newest = 5 }), "why_kind:kind_x;why_matched:why_name:a;why_evidence:ev_listed;why_lastSeen:ago5",
            "a last look that no evidence line says is its own line")
        eq(lines({ kind = "x", why = { "name=a" } }), "why_kind:kind_x;why_matched:why_name:a", "no evidence class, nothing to say of it")
        eq(lines({ kind = "model", why = { "unknown=age" }, evidence = { "definition" } }), "why_kind:kind_model;why_matched:why_unknown:age;why_evidence:ev_definition;why_neverSeen")
    end)
    test("why this result: parts, chance, size of the area, sources", function()
        local got = lines({ kind = "building", parts = { "Nails", "Hammer" }, chance = 0.5, evidence = { "likely" }, seenParts = 1, radius = 100, apart = 12.7 })
        eq(got, "why_kind:kind_building;couldTogether:chanceCommon: Nails, Hammer;withinTiles:100|12;seenOfParts:1|2;why_evidence:ev_likely", "a part of 12.7 tiles is told as 12 whole tiles")
        eq(lines({ kind = "container", parts = { "A", "B" }, seenHere = true, evidence = { "seen" }, newest = 2 }), "why_kind:kind_container;seenTogether: A, B;why_evidence:ev_seen:ago2")
        eq(lines({ kind = "stop", parts = { "A", "B" }, here = { "A" }, evidence = { "likely" } }), "why_kind:kind_stop;stopSupplies:A;why_evidence:ev_likely")
        eq(lines({ kind = "fixture", parts = { "A" }, evidence = { "likely" } }), "why_kind:kind_fixture;A;why_evidence:ev_likely", "no chance given: not made up")
        local listed = { sources = { "a", "b" }, nameFrom = "a", independent = 2, others = { { field = "name", from = "b", value = "Hall" }, { field = "cat", from = "b", value = "x" } } }
        eq(lines({ kind = "listed", why = { "name=hall" }, listed = listed, evidence = { "listed" } }),
            "why_kind:kind_listed;why_matched:why_name:hall;why_listed:listedMore:A|1;why_listedNote:listedAgree:2;why_listedNote:listedOther:B|Hall;why_listedNote:listedNoFloor;why_evidence:ev_listed",
            "two sources, they agree, one calls it another name, no floor; the other field is not a name")
        listed = { sources = { "a" }, independent = 1, others = {}, z = 0 }
        eq(lines({ kind = "listed", why = { "name=hall" }, listed = listed, evidence = { "listed" } }), "why_kind:kind_listed;why_matched:why_name:hall;why_listed:listedFrom:A;why_evidence:ev_listed")
    end)
    test("why this result is an entry of every result's menu, with a row for each line", function()
        index()
        UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
        getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
        getText = getText or function(k) return k end
        local Actions = require "KnoxAtlas/ui/Actions"
        local result = { kind = "item", why = { "name=hammer", "cat=tool" }, evidence = { "seen" }, newest = 90 }
        local before = #Actions.place
        local menu = Actions.withWhy(Actions.place, result)
        eq(#Actions.place, before, "the shared list is left as it is") eq(#menu, before + 1) eq(menu[#menu].id, "why")
        local old = getGameTime
        getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
        local rows = menu[#menu].children()
        getGameTime = old
        -- kind, two reasons, one evidence: four lines, each an info row that does nothing.
        eq(#rows, 4)
        for i, r in ipairs(rows) do eq(r.info, true) eq(r.run, nil) eq(r.id, "why" .. i) assert(r.label ~= "", "a line to read") end
        eq(#Actions.withWhy(nil, result), 1, "a result with no menu of its own still has this one")
    end)
    test("how far off the route covers listed places, vehicles and streets at the point they are shown", function()
        index()
        local function along(_, y) return math.abs(y) end
        Memory.vehicles = { k1 = { key = "k1", script = "Base.Van", name = "Van", x = 3, y = 40, own = true, at = 1 }, k2 = { key = "k2", script = "Base.Van", name = "Van 2", x = 3, y = 4000, own = true, at = 1 } }
        local rows = Search.run("kind:vehicle detour:near", 0, 0, 20, { along = along })
        eq(#rows, 1) eq(rows[1].title, "Van")
        Memory.vehicles = {}
        -- A street is judged where it is shown: its middle (x 1500) is not discovered, but its
        -- west end is, 2000 off the line: far, not near.
        streetsOf({ { name = "Far Street", lower = "far street", width = 6, pts = { 0, 2000, 3000, 2000 }, cum = { 0, 3000 }, length = 3000 },
            { name = "Near Street", lower = "near street", width = 6, pts = { 0, 50, 3000, 50 }, cum = { 0, 3000 }, length = 3000 } })
        local env = { along = along, known = function(x) return x < 100 end }
        local got = {}
        for _, r in ipairs((Search.run("kind:street detour:far", 0, 0, 20, env))) do got[#got + 1] = r.title .. "@" .. r.x .. "," .. r.y end
        eq(table.concat(got, ";"), "Far Street@0,2000")
        eq(#Search.run("kind:street along<100", 0, 0, 20, env), 1, "along works for streets too")
        local _, _, _, job = Search.run("kind:street", 0, 0, 20, env)
        eq(job.facets.detour.far, 1) eq(job.facets.detour.near, 1)
        -- A condition on a name only never asks where a street is until the name fits.
        local asked = 0
        Search.run("kind:street zzz", 0, 0, 20, { along = along, known = function() asked = asked + 1 return true end })
        eq(asked, 0)
        town2()
    end)
end

test("lab find: a burnt model is always said burnt, as the game names it", function()
    local Models = require "KnoxAtlas/Models"
    local sOr, sT = getTextOrNull, getText
    -- As read in the lab: the burnt pickup has a name of its own, the car's; no "Pickup" key.
    local texts = { IGUI_VehicleNamePickupBurnt = "Chevalier D6", IGUI_VehicleNameBurntCar = "Burnt %1" }
    getTextOrNull = function(k) return texts[k] end
    getText = function(k, a) local t = texts[k] or k return (string.gsub(t, "%%1", a or "")) end
    eq(Models.displayName("PickupBurnt", nil), "Burnt Chevalier D6", "not the same name as the car that is not burnt")
    texts.IGUI_VehicleNamePickup = "Chevalier D5"
    eq(Models.displayName("PickupBurnt", nil), "Burnt Chevalier D5", "the unburnt car's name where there is one")
    getTextOrNull, getText = sOr, sT
end)

-- Other players as a source of change (RSP-05) ------------------------------------------------------
-- Expected values from the request: in multiplayer a change between two visits while another player was
-- seen in or near that building is possibly theirs (kept out of the revisit evidence, said so); none
-- seen is "not known", never "no one"; in single player nothing changes. Cells and spans worked by hand.
local Others = require "KnoxAtlas/Others"
do
    local Watch = require "KnoxAtlas/Watch"
    local Game = require "KnoxAtlas/Game"
    local Actions = require "KnoxAtlas/ui/Actions"
    local Revisit = require "KnoxAtlas/Revisit"
    local Journal = require "KnoxAtlas/Journal"
    local snapshot = Log.snapshot
    local saved = { isClient = isClient, getGameTime = getGameTime, instanceof = instanceof, getOnlinePlayers = getOnlinePlayers, isGamePaused = isGamePaused,
        getSandboxOptions = getSandboxOptions, getServerOptions = getServerOptions, getText = getText, fromDef = World.fromDef }
    local hour, client, online = 0, true, {}
    local function java(list) return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end
    local function building(id) return id and { getDef = function() return { id = id } end } or nil end
    local function square(x, y, b)
        local sq = { objects = {} }
        sq.getX, sq.getY, sq.getZ = function() return x end, function() return y end, function() return 0 end
        sq.getObjects = function() return java(sq.objects) end
        sq.getRoom, sq.getBuilding = function() return nil end, function() return building(b) end
        return sq
    end
    local function item(kind) return { getFullType = function() return kind end } end
    -- A crate on a square, holding the given items; `looted` is what the game would say of it.
    local function crate(sq, kinds, looted)
        local o = { classes = { IsoObject = true } }
        local c = { list = {} }
        for _, k in ipairs(kinds) do c.list[#c.list + 1] = item(k) end
        c.getType = function() return "crate" end
        c.getParent = function() return o end
        c.getContainingItem, c.getVehiclePart = function() return nil end, function() return nil end
        c.getItems = function() return java(c.list) end
        c.isExplored, c.isHasBeenLooted, c.getCustomName = function() return true end, function() return looted end, function() return nil end
        c.getContentsWeight, c.getCapacity, c.getSourceGrid = function() return 0 end, function() return 50 end, function() return nil end
        o.getContainerCount = function() return 1 end
        o.getContainerByIndex = function() return c end
        o.getSquare = function() return sq end
        table.insert(sq.objects, o)
        return c
    end
    -- A character as the engine's list gives it.
    local function character(x, y, b, opts)
        opts = opts or {}
        local p = {}
        p.getX, p.getY = function() return x end, function() return y end
        p.isLocalPlayer = function() return opts.isLocal == true end
        p.isDead = function() return opts.dead == true end
        p.getVehicle = function() return opts.vehicle end
        p.isInvisible = function() return opts.invisible == true end
        p.isGhostMode = function() return opts.ghost == true end
        p.hidden = opts.hidden -- behind a wall or outside the facing cone: not seen by this player
        p.getSquare = function()
            local sq = square(math.floor(x), math.floor(y), b)
            sq.isCanSee = function() return opts.dark ~= true end -- the square in sight now
            return sq
        end
        return p
    end
    local me = character(100, 100, "b7", { isLocal = true })
    me.getPlayerNum = function() return 0 end
    me.checkCanSeeClient = function(_, other) return other.hidden ~= true end
    local function setup()
        isClient = function() return client end
        getGameTime = function() return { getWorldAgeHours = function() return hour end } end
        instanceof = function(o, cls) return type(o) == "table" and o.classes ~= nil and o.classes[cls] == true end
        getOnlinePlayers = function() return java(online) end
        isGamePaused = function() return false end
        getSandboxOptions = function() return { getOptionByName = function() return nil end } end
        getServerOptions = function() return { getOptionByName = function() return nil end } end
        getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
        World.fromDef = function(def) return def and { id = def.id } or nil end
        Memory.reset() Watch.reset() Journal.reset() Revisit.reset() Others.reset()
    end
    local function restore()
        for k, v in pairs(saved) do if k ~= "fromDef" then _G[k] = v end end
        World.fromDef = saved.fromDef
        Log.snapshot = snapshot
        Memory.reset() Watch.reset() Journal.reset() Revisit.reset() Others.reset()
    end
    local function run(name, fn)
        test(name, function()
            setup()
            local ok, why = pcall(fn)
            restore()
            if not ok then error(why, 0) end
        end)
    end
    local function has(text, part) return text ~= nil and string.find(text, part, 1, true) ~= nil end

    run("multiplayer: a container that changed while another player was near is possibly theirs, said so and kept out of the revisit evidence", function()
        client = true
        -- Two crates looked into at hour 10: one in building b7 at (100, 100), one far off in b8 at (1000, 1000).
        local near = crate(square(100, 100, "b7"), { "Base.Axe" }, false)
        local far = crate(square(1000, 1000, "b8"), { "Base.Axe" }, false)
        hour = 10
        Watch.see(near, "test", true) Watch.see(far, "test", true)
        -- Hour 11: another player stands at (105, 102), inside b7; this client's own player is in the list too.
        hour = 11
        online = { me, character(105, 102, "b7") }
        Game.others(me)
        -- Hour 12: both crates gained nails.
        hour = 12
        online = {}
        near.list[#near.list + 1] = item("Base.Nails")
        far.list[#far.list + 1] = item("Base.Nails")
        local rNear, cNear = Watch.see(near, "test", true)
        local rFar, cFar = Watch.see(far, "test", true)
        eq(cNear.others, "seen", "another player was in that building between hour 10 and hour 12")
        eq(cFar.others, "unseen", "none seen near the far one: not known, not no one")
        -- The journal says so, and never that the game restocked it.
        eq(#Journal.entries, 2)
        local eNear, eFar = Journal.entries[1], Journal.entries[2]
        eq(eNear.others, "seen") eq(eFar.others, "unseen")
        local wNear, wFar = Actions.journalWhat(eNear) .. Actions.journalOthers(eNear), Actions.journalWhat(eFar) .. Actions.journalOthers(eFar)
        eq(Actions.journalOthers(eNear), "journalOthersSeen()") assert(has(wNear, "journalCounts(1,0)"), wNear)
        eq(Actions.journalOthers(eFar), "journalOthersUnseen()")
        assert(not has(wNear, "restock") and not has(wFar, "restock"), "not said as restocking")
        assert(has(Actions.changeText(rNear), "changeOthers"), "the container's own change says possibly another player")
        assert(not has(Actions.changeText(rFar), "changeOthers"))
        -- Revisit evidence: only the far one counts (one outcome, new contents found); the near one is in no group.
        local outcomes, groups = 0, 0
        for _, g in pairs(Revisit.groups) do groups = groups + 1 outcomes = outcomes + g.s + g.f end
        eq(groups, 1) eq(outcomes, 1, "the pair with another player near is neither counted nor pooled")
        eq(Revisit.hypo.n, 1, "and not weighed against the respawn interval: only the far pair was")
        -- Saved and read back, the entries still say it.
        Journal.load(Json.decode(Json.encode(Journal.rows())))
        eq(Journal.entries[1].others, "seen") eq(Journal.entries[2].others, "unseen")
    end)

    run("multiplayer: a revisit with nothing new while another player was near is not counted either", function()
        client = true
        local c = crate(square(100, 100, "b7"), { "Base.Axe" }, false)
        hour = 10 Watch.see(c, "test", true)
        hour = 10.5 online = { character(90, 110, nil) } Game.others(me)
        hour = 12 online = {}
        local _, change = Watch.see(c, "test", true)
        eq(change, nil, "nothing changed")
        eq(Util.count(Revisit.groups), 0, "another player 10 tiles off could have taken new loot first")
        eq(#Journal.entries, 0)
    end)

    run("multiplayer: the container says when another player was near since the last look, and nothing when none was seen", function()
        client = true
        local c = crate(square(100, 100, "b7"), { "Base.Axe" }, false)
        hour = 10 local r = Watch.see(c, "test", true)
        hour = 11
        local before = Actions.othersSince(r)
        eq(before, nil, "none seen: nothing said either way")
        online = { character(101, 101, "b7") } Game.others(me)
        hour = 12
        local after = Actions.othersSince(r)
        assert(has(after, "revisitOthers"), after)
    end)

    run("single player: nothing is noted of other players and nothing changes in the journal or the revisits", function()
        client = false
        -- Looted is known in single player: the game says this crate was taken from.
        local c = crate(square(100, 100, "b7"), { "Base.Axe" }, true)
        hour = 10 Watch.see(c, "test", true)
        hour = 11 online = { me, character(101, 101, "b7") } Game.others(me)
        eq(Others.size(), 0, "nothing read in single player")
        hour = 12
        c.list[#c.list + 1] = item("Base.Nails")
        local r, change = Watch.see(c, "test", true)
        eq(change.others, nil)
        eq(Journal.entries[1].others, nil)
        eq(Actions.journalWhat(Journal.entries[1]), "journalCounts(1,0)", "as before")
        eq(Actions.journalOthers(Journal.entries[1]), nil, "no word about other players")
        eq(Actions.changeText(r), "changeAdded(1)")
        eq(Actions.othersSince(r), nil, "and the container says nothing of other players")
        local outcomes = 0
        for _, g in pairs(Revisit.groups) do outcomes = outcomes + g.s + g.f end
        eq(outcomes, 1, "counted as before")
        eq(Others.dirty, false, "no file of other players is written in single player")
    end)

    run("only other players on foot and alive are noted; this client's own players are not others", function()
        client = true
        hour = 5
        online = { me, character(10, 10, nil, { isLocal = true }), character(200, 200, nil, { dead = true }),
            character(300, 300, nil, { vehicle = {} }), character(40, 40, "b3"), character(500, 520, nil),
            -- Players this one cannot see, as the map's fog has it: none of them is noted.
            character(600, 600, nil, { dark = true }), character(700, 700, nil, { hidden = true }),
            character(800, 800, nil, { invisible = true }), character(900, 900, nil, { ghost = true }) }
        Game.others(me)
        -- (40, 40) is cell 2,2 and building b3; (500, 520) is cell 31,32. Nothing else.
        eq(Others.size(), 3, "not the one on a square out of sight, behind a wall or out of the cone, invisible or in ghost mode")
        assert(Others.fine.places["c2,2"] and Others.fine.places["bb3"] and Others.fine.places["c31,32"], "the cells and the building")
        eq(Others.fine.places["c0,0"], nil, "a second local player (split screen) is not another player")
        eq(Others.fine.places["c12,12"], nil, "dead") eq(Others.fine.places["c18,18"], nil, "in a vehicle")
        -- Paused, or memory switched off: nothing read.
        Others.reset() isGamePaused = function() return true end Game.others(me) eq(Others.size(), 0)
    end)

    run("a crash after the journal and revisits were written but before the container memory: what is found again is not entered or counted twice", function()
        client = false
        local c = crate(square(100, 100, "b7"), { "Base.Axe" }, true)
        hour = 10 Watch.see(c, "test", true)
        hour = 40 c.list[#c.list + 1] = item("Base.Nails")
        local _, change = Watch.see(c, "test", true)
        assert(change, "a change from the baseline of hour 10")
        local function outcomes() local n = 0 for _, g in pairs(Revisit.groups) do n = n + g.s + g.f end return n end
        eq(#Journal.entries, 1) eq(outcomes(), 1)
        -- On disk: the journal and revisits as of hour 40, the container memory as of hour 10.
        local journal, revisit = Json.decode(Json.encode(Journal.rows())), Json.decode(Json.encode(Revisit.rows()))
        Memory.reset() Watch.reset() Journal.reset() Revisit.reset()
        c.list = { item("Base.Axe") } hour = 10 Watch.see(c, "test", true)
        Journal.load(journal) Revisit.load(revisit)
        -- The player comes back the next day and finds the same.
        hour = 50 c.list = { item("Base.Axe"), item("Base.Nails") }
        Watch.see(c, "test", true)
        eq(#Journal.entries, 1, "one entry for the one change") eq(Journal.entries[1].since, 10) eq(Journal.entries[1].at, 40)
        eq(outcomes(), 1, "one revisit counted")
    end)
end

test("other players: a place keeps spans of when someone was seen, merged within a quarter hour; near is within 24 tiles or the same building", function()
    Others.reset()
    eq(Others.saw(100, 100, nil, 10), 1) eq(Others.saw(101, 100, nil, 10.2), 0, "same cell 6,6, 0.2 h later: the same span")
    local s = Others.fine.places["c6,6"]
    eq(s[1], 10) eq(s[2], 10.2)
    eq(Others.saw(100, 100, nil, 10.5), 1, "0.3 h after the last: a span of its own")
    eq(#s, 4)
    -- The player was in cell 6 (x 96 to 111). A container at (120, 100) reaches x 96 to 144, cells 6 to 9:
    -- near. One at (140, 100) reaches 116 to 164, cells 7 to 10: not (the player was 40 tiles off).
    eq((Others.near(120, 100, nil, 9, 11)), "seen")
    eq((Others.near(140, 100, nil, 9, 11)), "unseen")
    -- The interval has to touch a span: seen at 10.2 counts for an interval starting at 10.2, not at 10.21.
    local state, at = Others.near(100, 100, nil, 10.2, 10.4)
    eq(state, "seen") eq(at, 10.2)
    eq((Others.near(100, 100, nil, 10.21, 10.4)), "unseen")
    -- 17 tiles east of a container at the far edge of its cell is near: (127, 100) reaches 151, cell 9 holds 144.
    Others.reset() Others.saw(144, 100, nil, 1)
    eq((Others.near(127, 100, nil, 0, 2)), "seen")
    -- A big building is one place however far its rooms are apart.
    Others.saw(300, 300, "b9", 20)
    eq((Others.near(1000, 1000, "b9", 19, 21)), "seen")
    eq((Others.near(1000, 1000, "b8", 19, 21)), "unseen")
    eq((Others.near(100, 100, nil, nil, 21)), "unseen", "an interval that is not known is not cleared")
    Others.reset()
end)

test("other players: what has to go is kept as let go, near where it was, and never turns into seen", function()
    Others.reset()
    -- Sightings in one cell at hours 1, 5, 6, 20, 40, 60, 80, 100 and 120: nine spans, one more than kept.
    for _, h in ipairs({ 1, 5, 6, 20, 40, 60, 80, 100, 120 }) do Others.saw(0, 0, nil, h) end
    eq(#Others.fine.places["c0,0"], 16, "eight spans kept")
    eq((Others.near(0, 0, nil, 5.4, 5.6)), "unseen", "nothing was seen between 5.4 and 5.6, and nothing says it was")
    eq((Others.near(0, 0, nil, 0.5, 1.5)), "lost", "the span at hour 1 was let go: not known")
    eq((Others.near(0, 0, nil, 4.5, 5.5)), "seen")
    -- Past the most places, the one seen longest ago goes, to its region of 128 tiles.
    local most, regions = Others.MOST, Others.MOST_REGIONS
    Others.MOST = 2
    Others.reset()
    Others.saw(0, 0, nil, 1) Others.saw(1000, 0, nil, 2)
    -- The first seen again (a new span at hour 3): it is no longer the one seen longest ago.
    Others.saw(0, 0, nil, 3)
    Others.saw(2000, 0, nil, 4)
    eq(Others.size(), 2) assert(Others.fine.places["c0,0"], "renewed, kept") eq(Others.fine.places["c62,0"], nil, "seen last at hour 2: let go")
    eq((Others.near(1000, 0, nil, 1.5, 2.5)), "lost", "where it was")
    eq((Others.near(5000, 5000, nil, 1.5, 2.5)), "unseen", "far from it nothing is affected")
    eq((Others.near(1000, 0, nil, 2.5, 3.5)), "unseen", "nor a later interval")
    -- Renewed after the other, then again: A at 1, B at 2, B at 3, A at 4, then C at 5. B (last seen at 3)
    -- is the one seen longest ago, not A (at 4).
    Others.reset()
    Others.saw(0, 0, nil, 1) Others.saw(1000, 0, nil, 2) Others.saw(1000, 0, nil, 3) Others.saw(0, 0, nil, 4) Others.saw(2000, 0, nil, 5)
    assert(Others.fine.places["c0,0"], "A, seen at 4, kept") eq(Others.fine.places["c62,0"], nil, "B, seen at 3, let go")
    -- A building place let go is let go for the whole building: a container in it 300 tiles from where the
    -- player stood. Building "big" at (0, 0), hour 1 (two places: the cell and the building); two more places push both out.
    Others.reset()
    Others.saw(0, 0, "big", 1)
    eq((Others.near(300, 0, "big", 0.5, 1.5)), "seen")
    Others.saw(5000, 5000, nil, 2) Others.saw(6000, 6000, nil, 3)
    eq(Others.fine.places["bbig"], nil, "let go")
    eq((Others.near(300, 0, "big", 0.5, 1.5)), "lost", "still not known, not none seen")
    eq((Others.near(300, 0, "other", 0.5, 1.5)), "unseen", "another building 300 tiles off is not affected")
    -- Regions past their most go to wide areas of 1024 tiles, and those past theirs to the whole world. With one
    -- place, one region and one wide area kept, places at x 0, 1000, 2000, 3000, 4000 at hours 1 to 5:
    -- hour 1 goes to region 0,0, then to wide 0,0; hour 2 to region 7,0, then wide 0,0; hour 3 to region 15,0,
    -- then wide 1,0, which pushes wide 0,0 (hours 1 and 2) out to the whole world.
    Others.MOST, Others.MOST_REGIONS = 1, 1
    Others.reset()
    for h = 1, 5 do Others.saw((h - 1) * 1000, 0, nil, h) end
    eq((Others.near(0, 0, nil, 0.5, 1.5)), "lost", "in its wide area")
    eq((Others.near(9000, 9000, nil, 0.5, 1.5)), "unseen", "with room for wide areas, far away is not affected")
    local wide = Others.MOST_WIDE
    Others.MOST_WIDE = 1
    Others.reset()
    for h = 1, 5 do Others.saw((h - 1) * 1000, 0, nil, h) end
    eq((Others.near(9000, 9000, nil, 0.5, 1.5)), "lost", "past every limit: not known anywhere for that time")
    eq((Others.near(9000, 9000, nil, 2.5, 3.5)), "unseen", "hour 3 is still in wide area 1,0, far from here")
    eq((Others.near(2000, 0, nil, 2.5, 3.5)), "lost")
    Others.MOST, Others.MOST_REGIONS, Others.MOST_WIDE = most, regions, wide
    Others.reset()
end)

test("other players: kept with the world, in steps as in one go, read back the same; damaged rows are set aside", function()
    local most, rowsStep = Others.MOST, Others.ROWS_STEP
    Others.MOST = 2
    Others.reset()
    Others.saw(0, 0, "b1", 1) Others.saw(1000, 0, nil, 2) Others.saw(2000, 0, nil, 3)
    local rows = Json.decode(Json.encode(Others.rows()))
    local step, out = Others.rowsJob()
    while not step() do end
    eq(#out.rows, #rows, "the same rows")
    Others.reset() Others.load(rows)
    eq(Others.dirty, false, "what was just read is not to be written again")
    eq((Others.near(2000, 0, nil, 2.5, 3.5)), "seen") eq((Others.near(1000, 0, nil, 1.5, 2.5)), "seen")
    -- The cell and building seen at hour 1 were let go before the save, and are still let go after.
    eq((Others.near(0, 0, nil, 0.5, 1.5)), "lost")
    eq((Others.near(0, 0, "b1", 0.5, 1.5)), "lost")
    -- Let go while the job runs: two places, a row a step; after the keys and one row, a third place pushes
    -- the one seen at hour 1 out. Read back, hour 1 is seen or let go there, never none seen.
    Others.ROWS_STEP = 1
    Others.reset()
    Others.saw(0, 0, nil, 1) Others.saw(1000, 0, nil, 2)
    step, out = Others.rowsJob()
    step() step()
    Others.saw(2000, 0, nil, 3)
    while not step() do end
    Others.reset() Others.load(Json.decode(Json.encode(out.rows)))
    assert(Others.near(0, 0, nil, 0.5, 1.5) ~= "unseen", "what was seen at hour 1 is not lost by the save")
    Others.ROWS_STEP = rowsStep
    -- The same place twice (a file edited by hand): both are read.
    Others.MOST = most
    Others.load({ { t = "place", k = "c5,5", s = { 1, 2 }, l = "r0,0", w = "w0,0" }, { t = "place", k = "c5,5", s = { 7, 8 }, l = "r0,0", w = "w0,0" } })
    eq((Others.near(80, 80, nil, 1, 1.5)), "seen") eq((Others.near(80, 80, nil, 7.5, 9)), "seen")
    local function place(k, s, l, w) return { t = "place", k = k, s = s, l = l, w = w } end
    for _, bad in ipairs({ place("c1,1", { 1 }, "r0,0", "w0,0"), place("c1,1", { 3, 2 }, "r0,0", "w0,0"), place("x", { 1, 2 }, "r0,0", "w0,0"),
        place("c1,1", { 1, 2 }, nil, "w0,0"), place("c1,1", { 1, 2 }, "r0,0", nil), place("c1,1", { 1, "2" }, "r0,0", "w0,0"),
        place("c1,1", { 1, 2 }, "bhouse", "w0,0"), place("bhouse", { 1, 2 }, "r0,0", "w0,0"), place("bhouse", { 1, 2 }, "bshed", "w0,0"),
        { t = "region", k = "c1,1", s = { 1, 2 }, w = "w0,0" }, { t = "region", k = "r1,1", s = { 1, 2 } }, { t = "wide", k = "r1,1", s = { 1, 2 } }, { t = "gaps", s = {} },
        -- Nine spans, past the eight kept.
        place("c1,1", { 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9 }, "r0,0", "w0,0") }) do
        eq(Others.accept(bad), nil, Json.encode(bad))
    end
    assert(Others.accept(place("bsome building", { 1, 2 }, "bsome building", "w-1,3")), "a building id is any text")
    assert(Others.accept({ t = "region", k = "bsome building", s = { 1, 2 }, w = "w0,0" }), "what was let go of a building")
    Others.reset()
end)

test("journal: what an entry says of other players is kept, and one it does not know is set aside", function()
    local Journal = require "KnoxAtlas/Journal"
    Journal.reset()
    local rec = { key = "1,1,0:crate:0", x = 1, y = 1, z = 0, type = "crate" }
    Journal.add(rec, { at = 5, since = 1, added = { ["Base.Axe"] = 1 }, removed = {}, others = "lost" }, 5, nil)
    eq(Journal.entries[1].others, "lost")
    local rows = Journal.rows()
    eq(Journal.accept(rows[1]), rows[1])
    rows[1].others = "maybe"
    eq(Journal.accept(rows[1]), nil, "a row from something newer is set aside, not read as saying nothing")
    Journal.reset()
end)

test("a multiplayer world is marked so that the KnoxAtlas before this (format 3) writes nothing; a single player world is not", function()
    local client = isClient
    isClient = function() return true end
    assert(Store.formatWritten() > 3, "format 3 reads only up to 3: a higher mark makes it write nothing")
    isClient = function() return false end
    eq(Store.formatWritten() <= 3, true, "single player holds nothing new: it stays writable")
    isClient = client
end)

-- Diminishing loot square by square ----------------------------------------------------------
-- 42.22.2, javap -c: SandboxOptions.getCurrentDiminishedLootPercentage(square) is the percentage
-- with no square, times (int) RuralLooted where ItemPickerJava.getSquareRegion(square) is null,
-- kept to 0..100 (max <= 0: 0; DaysUntil <= 0: max, before the rest). getSquareRegion is
-- IsoGridSquare.getSquareRegion: the name of the first Region zone at (x, y, 0), or "General"
-- where there is none. getCurrentLootMultiplier(square) = 1 - that / 100, and
-- ItemPickerJava.getActualSpawnChance multiplies every roll's chance by it.
do
    local Why = require "KnoxAtlas/Why"
    local function zone(kind, name, x, y, w, h, rect, z)
        return { getType = function() return kind end, getName = function() return name end, getX = function() return x end, getY = function() return y end,
            getZ = function() return z or 0 end, getWidth = function() return w end, getHeight = function() return h end, isRectangle = function() return rect ~= false end }
    end
    local function readZones(zones)
        local step = World.regionsBuilder(list(zones))
        local steps = 1
        while not step() do steps = steps + 1 end
        return steps
    end
    -- A hardware store at 50 (box 50..59) wholly in a Region zone with no name (40..79); one at
    -- 1000 that such a zone (1005..) reaches only in part; a house at 0 in West Point.
    local ZONES = { zone("TownZone", "", 0, 0, 2000, 2000), zone("Region", nil, 40, -10, 40, 30), zone("Region", nil, 1005, 0, 100, 100), zone("Region", "WestPoint", 0, 0, 30, 30) }
    local function lootIndex()
        local step = Items.builder(list({ item("Nails", "Base.Nails", "Material"), item("Hammer", "Base.HammerX", "Tool") }))
        while not step() do end
        step = World.builder(list({ building(0, 0, "bedroom", "kitchen"), building(1000, 0, "toolstore"), building(50, 0, "toolstore") }))
        while not step() do end
        -- Read at the game's multiplier 0.8 (20% diminished): nails 40 * 0.8 = 0.32 a shelf, the
        -- hammer 20 * 0.8 = 0.16, the kitchen's nails 1 * 0.8 = 0.008.
        build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40, "HammerX", 20 } } }, kitchen = { counter = { rolls = 1, items = { "Nails", 1 } } } }, multiplier = 0.8 })
        Memory.reset() Places.list, Places.routes = {}, {}
    end
    local function at(rows, x, kind)
        for _, r in ipairs(rows) do
            local b = r.building
            if b and b.x == x and (not kind or r.kind == kind) then return r end
        end
        return nil
    end
    local function say(key, ...) if select("#", ...) == 0 then return key end return key .. ":" .. table.concat({ ... }, "|") end
    local function whyOf(result)
        return table.concat(Why.lines(result, { say = say, ago = function(h) return tostring(h) end, chance = Loot.word, source = function(id) return id end }), ";")
    end
    local function withSandbox(value, fn)
        local saved = getSandboxOptions
        getSandboxOptions = function()
            return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end,
                getCurrentLootMultiplier = function() return value.multiplier or 0.8 end, getCurrentDiminishedLootPercentage = function() return value.pct end }
        end
        local ok, why = pcall(fn)
        getSandboxOptions = saved
        if not ok then error(why, 0) end
    end
    local Game = require "KnoxAtlas/Game"

    test("diminishing loot: under a Region zone with no name the game takes RuralLooted in, and the chances there are scaled and say so; elsewhere nothing changes", function()
        lootIndex()
        -- 20% diminished, RuralLooted 2.0: (int) 2, so 40% under a Region zone with no name,
        -- a multiplier of 0.6 there against the tables' 0.8: a factor of 0.75.
        withSandbox({ pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 2.0 }, function()
            Game.readLootRule()
            eq(Loot.rule.pct, 20) eq(Loot.rule.nameless, 40) eq(Loot.rule.rural, 2.0)
            readZones(ZONES)
            local w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
            local inside, part, house = at(w.likely, 50), at(w.likely, 1000), at(w.likely, 0)
            -- 1 - (1 - 0.32)^0.75 = 0.2511726734 (the engine's own figure for this one roll
            -- is 0.4 * 0.6 = 0.24; the estimate is above it, below 0.32).
            near(inside.chance, 0.2511726734, 1e-9, "scaled in the zone with no name") near(inside.top, 0.2511726734, 1e-9, "and the room's own chance with it")
            eq(inside.loot.zone, "nameless") eq(inside.loot.here, 60) eq(inside.loot.elsewhere, 80) eq(inside.loot.rural, 2.0)
            near(part.chance, 0.32, 1e-9, "partly in it: not scaled") eq(part.loot.zone, "partly")
            near(house.chance, 0.008, 1e-9, "in West Point: as the tables say") eq(house.loot, nil, "and nothing to say")
            -- Together in one building: each part scaled, then together.
            -- (1 - 0.68^0.75) * (1 - 0.84^0.75) = 0.2511726734 * 0.1225760906 = 0.0307877644
            local rows = Search.run("ALL_OF(nails, hammer) WITHIN building", 0, 0, 20)
            local b = at(rows, 50, "building")
            near(b.chance, 0.0307877644, 1e-9) eq(b.loot.zone, "nameless")
            -- With the access facet: a building with no way in seen says so (why_accessNone).
            eq(whyOf(b), "why_kind:kind_building;couldTogether:chancePossible: Nails, Hammer;why_loot_nameless:60|80|80|why_ruralAs:2|2;why_accessNone:Hardware store;why_evidence:ev_likely",
                "the explanation says what the game does there, with the figures")
            local other = at(rows, 1000, "building")
            near(other.chance, 0.32 * 0.16, 1e-9) eq(other.loot.zone, "partly")
            eq(whyOf(other), "why_kind:kind_building;couldTogether:chancePossible: Nails, Hammer;why_loot_partly:60|80|80|why_ruralAs:2|2;why_accessNone:Hardware store;why_evidence:ev_likely")
            -- In one room: the same, the hardware store being the only room that has both.
            local r = at(Search.run("ALL_OF(nails, hammer) WITHIN room", 0, 0, 20), 50, "room")
            near(r.chance, 0.0307877644, 1e-9) eq(r.loot.zone, "nameless")
            -- An area is looked at from each building that could hold the rarer part (the hammer):
            -- the store at 50 supplies both itself; the one at 1000 is the only one within 100 of it.
            local area = Search.run("ALL_OF(nails, hammer) WITHIN area", 0, 0, 20)
            near(at(area, 50, "building").chance, 0.0307877644, 1e-9) eq(at(area, 50, "building").loot.zone, "nameless")
            eq(Why.loot(at(area, 50, "building").loot, say), "why_lootNear:why_loot_nameless:60|80|80|why_ruralAs:2|2", "said of the buildings it counts")
            near(at(area, 1000, "building").chance, 0.32 * 0.16, 1e-9) eq(at(area, 1000, "building").loot.zone, "partly")
            -- A kind of fixture is no one building: at the tables' multiplier, and said so.
            local f
            for _, row in ipairs(Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 20)) do if row.kind == "fixture" then f = row end end
            near(f.chance, 0.32 * 0.16, 1e-9) eq(f.loot.zone, "kind")
            eq(Why.loot(f.loot, say), "why_loot_kind:60|80|80|why_ruralAs:2|2")
            -- A list only some shelves of the kind draw (a fixture of its own): 80 * 0.8 = 0.64,
            -- worth a quarter, 0.16; at the factor 0.75, 1 - 0.84^0.75 = 0.1225760906.
            build({ procedural = { S = { rolls = 1, items = { "Mag", 80 } } },
                suburbs = { toolstore = { shelf = { procedural = true, procList = { { name = "S", forceForTiles = "salon_1" } } } } }, multiplier = 0.8 })
            local mag = Search.where({ name = "Mag", types = { "Base.Mag" } }, 0, 0, nil, 5)
            eq(at(mag.likely, 50).special, true) near(at(mag.likely, 50).top, 0.1225760906, 1e-9) eq(at(mag.likely, 50).loot.zone, "nameless")
            near(at(mag.likely, 1000).top, 0.16, 1e-9, "the other store is not scaled")
        end)
        Loot.rule, World.regions = nil, nil
    end)
    test("diminishing loot: where the rule changes nothing, nothing is scaled or said; where the zones are not read, not known is said", function()
        lootIndex()
        readZones(ZONES)
        -- RuralLooted 1.0: (int) 1, the same 20% everywhere.
        withSandbox({ pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 1.0 }, function()
            Game.readLootRule()
            local inside = at(Search.where(Items.byName["Nails"], 0, 0, nil, 10).likely, 50)
            near(inside.chance, 0.32, 1e-9) eq(inside.loot, nil)
        end)
        -- RuralLooted 0.5 (the presets'): (int) 0, so none diminished under a zone with no name:
        -- a factor of 1 / 0.8 = 1.25, 1 - 0.68^1.25 = 0.3825011674 (the engine's figure 0.4).
        withSandbox({ pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 0.5 }, function()
            Game.readLootRule()
            eq(Loot.rule.nameless, 0)
            local inside = at(Search.where(Items.byName["Nails"], 0, 0, nil, 10).likely, 50)
            near(inside.chance, 0.3825011674, 1e-9) eq(inside.loot.here, 100) eq(inside.loot.elsewhere, 80)
            -- The zones not read (not yet, or not on this client): the figure is the tables', and
            -- every building says it is not known which applies, not that none does.
            World.regions = nil
            local w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
            near(at(w.likely, 50).chance, 0.32, 1e-9) eq(at(w.likely, 50).loot.zone, "unknown") eq(at(w.likely, 0).loot.zone, "unknown")
            eq(Why.loot(at(w.likely, 0).loot, say), "why_loot_unknown:100|80|80|why_ruralAs:0.5|0", "RuralLooted 0.5, which the game takes as 0")
            eq(Why.lootTag(at(w.likely, 0).loot, say), "lootTag_unknown")
            local f
            for _, row in ipairs(Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 20)) do if row.kind == "fixture" then f = row end end
            eq(f.loot.zone, "kind", "a kind of fixture says it too")
            -- Zones read and none of them a Region zone with no name: nothing to say anywhere.
            readZones({ ZONES[1], ZONES[4] })
            w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
            near(at(w.likely, 50).chance, 0.32, 1e-9) eq(at(w.likely, 50).loot, nil)
            for _, row in ipairs(Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 20)) do if row.kind == "fixture" then eq(row.loot, nil) end end
        end)
        -- A build without the percentage method: the rule is not known, so neither is the loot
        -- of a building in a zone with no name; one outside every such zone is as the tables say.
        withSandbox({ MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 2.0 }, function()
            readZones(ZONES)
            local saved = getSandboxOptions
            getSandboxOptions = function() local o = saved() o.getCurrentDiminishedLootPercentage = nil return o end
            Game.readLootRule()
            getSandboxOptions = saved
            local w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
            eq(at(w.likely, 50).loot.zone, "rule", "the zones are read: it is the rule that is not") near(at(w.likely, 50).chance, 0.32, 1e-9) eq(at(w.likely, 0).loot, nil)
            eq(Why.loot(at(w.likely, 50).loot, say), "why_loot_rule:?|?|80|why_ruralAs:2|2")
        end)
        Loot.rule, World.regions = nil, nil
    end)
    test("diminishing loot: a building's view lists what could be there at the game's multiplier in it, and says why", function()
        lootIndex()
        readZones(ZONES)
        withSandbox({ pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 2.0 }, function()
            Game.readLootRule()
            UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
            getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
            getText = getText or function(k) return k end
            local Select = require "KnoxAtlas/ui/Select"
            local Targets = require "KnoxAtlas/ui/Targets"
            -- The game as the selection asks it: no player (so at 0, 0), the whole map known.
            local clock, player, visited = getTimestampMs, getSpecificPlayer, WorldMapVisited
            local t = 0
            getSpecificPlayer = function() return nil end
            WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }
            getTimestampMs = function() t = t + 1 return t end
            local ok, why = pcall(function()
                for _, b in ipairs(World.buildings) do
                    if b.x == 50 then Select.target(Targets.building(b)) end
                end
                for _ = 1, 200 do Work.tick(3, 3) end
                local contents = Select.current.contents
                local by = {}
                for _, row in ipairs(contents) do by[row.item] = row.chance end
                near(by["Base.Nails"], 0.2511726734, 1e-9) near(by["Base.HammerX"], 0.1225760906, 1e-9, "1 - 0.84^0.75")
                eq(contents.loot.zone, "nameless")
                eq(Loot.inRoom("toolstore", 10)[1].chance, 0.32, "the tables' own rows are left as they are")
                -- 60% diminished and RuralLooted 2: 120, kept to 100, so no loot at all there. Nothing
                -- is listed, and the view still has the reason.
                Loot.rule = { pct = 60, nameless = Loot.namelessPercent(60, 100, 60, 2.0), rural = 2.0 }
                eq(Loot.rule.nameless, 100)
                for _, b in ipairs(World.buildings) do
                    if b.x == 50 then Select.target(Targets.building(b)) end
                end
                for _ = 1, 200 do Work.tick(3, 3) end
                contents = Select.current.contents
                eq(#contents, 0) eq(contents.loot.zone, "nameless") eq(contents.loot.here, 0)
                eq(at(Search.where(Items.byName["Nails"], 0, 0, nil, 10).likely, 50), nil, "nor is it a likely place")
                -- Tables read at no loot (100% diminished) and RuralLooted 0.5: none diminished under a
                -- zone with no name, so loot there the tables hold nothing of; said, not left empty.
                build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40 } } } }, multiplier = 0 })
                Loot.rule = { pct = 100, nameless = Loot.namelessPercent(100, 100, 100, 0.5), rural = 0.5 }
                eq(Loot.rule.nameless, 0)
                for _, b in ipairs(World.buildings) do
                    if b.x == 50 then Select.target(Targets.building(b)) end
                end
                for _ = 1, 200 do Work.tick(3, 3) end
                contents = Select.current.contents
                eq(#contents, 0) eq(contents.loot.zone, "empty")
                eq(Why.loot(contents.loot, say), "why_loot_empty:100|0|0|why_ruralAs:0.5|0")
                Select.clear()
            end)
            getTimestampMs, getSpecificPlayer, WorldMapVisited = clock, player, visited
            if not ok then error(why, 0) end
        end)
        Loot.rule, World.regions = nil, nil
    end)
    test("diminishing loot: with no loot tables read, the loot in a zone with no name is not known", function()
        local multiplier = Loot.multiplier
        Loot.multiplier = nil
        Loot.rule = { pct = 20, nameless = 40, rural = 2.0 }
        readZones(ZONES)
        local factor, zone = Search.lootAt({ x = 50, y = 0, x2 = 60, y2 = 10 })
        eq(factor, 1) eq(zone, "unknown")
        Loot.multiplier, Loot.rule, World.regions = multiplier, nil, nil
    end)
    test("diminishing loot: a change of RuralLooted reads no table again, but stops and asks again what is on show", function()
        resetIndexState()
        Game.registerPartitions()
        local value = { pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 0.5 }
        withSandbox(value, function()
            local started, stale, fresh, s2, s3, s4, s5 = 0, {}, {}, getSpecificPlayer, HaloTextHelper, getText, getTimestampMs
            local clock = 0
            getTimestampMs = function() clock = clock + 1 return clock end
            getSpecificPlayer = function() return {} end
            HaloTextHelper = { addBadText = function() end }
            getText = function(k) return k end
            Index.starters.loot = function(done) started = started + 1 done() end
            Index.stale[1] = function(n, epoch, interrupted) stale[#stale + 1] = names(n) .. "/" .. names(interrupted or {}) end
            Index.fresh[1] = function(n) fresh[#fresh + 1] = names(n) end
            eq(string.find(Game.lootFingerprint(), "RuralLooted", 1, true), nil, "not an option the tables are read under")
            Index.remember(Game.fingerprints(false))
            Game.readLootRule()
            eq(Loot.rule.nameless, 0, "(int) 0.5 is 0")
            -- A search under way when it changes, as the search field runs one.
            Work.add("search", function() return false end)
            value.RuralLooted = 2.0
            local changed = Game.checkIndex("test", false)
            eq(names(changed), "lootRule") eq(started, 0, "no loot table read again")
            eq(stale[1], "lootRule/search", "what reads the index is stopped, and the search said to be") eq(Work.busy("search"), false)
            eq(Index.ready, false, "not ready until the rule is read again")
            for _ = 1, 5 do Work.tick(3, 3) end
            eq(fresh[1], "lootRule", "then ready again, so what was stopped asks again") eq(Index.ready, true)
            eq(Loot.rule.nameless, 40, "the rule as it is now: 20% times (int) 2")
            -- An option the tables are read under still reads them again, and not the rule.
            value.FoodLootNew = 2
            eq(names(Game.checkIndex("test", false)), "loot") eq(started, 1)
            getSpecificPlayer, HaloTextHelper, getText, getTimestampMs = s2, s3, s4, s5
        end)
        Loot.rule = nil
    end)
    -- The engine's multiplier is a Java float: 1 - pct / 100f (SandboxOptions, javap -c), here
    -- worked out as Java does, each step rounded to a float (24 bits).
    local function f32(x)
        if x == 0 then return 0 end
        local m, e = math.frexp(x)
        return math.ldexp(math.floor(m * 2 ^ 24 + 0.5) / 2 ^ 24, e)
    end
    local function gameMultiplier(pct) return f32(1 - f32(pct / 100)) end
    test("diminishing loot: the multiplier the tables are read at is never 0 while the game's is not, and at most 0.025 and 5% off", function()
        -- Worked out by hand: 98% is 1 - 0.98f = 0.019999980926513671875, 99% 0.0099999904632568359375.
        eq(gameMultiplier(98), 0.019999980926513671875) eq(gameMultiplier(99), 0.0099999904632568359375)
        eq(Game.lootScaleOf(gameMultiplier(98)), "0.02", "98% diminished: the game still spawns at 0.02") eq(Game.lootScaleOf(gameMultiplier(99)), "0.01")
        eq(Game.lootScaleOf(0), "0", "exactly 0 is loot off") eq(Game.lootScaleOf(1), "1") eq(Game.lootScaleOf(nil), nil, "not read: not known")
        -- 0.98000002 is within 0.025 of 1.00; 0.95 stays 0.95; 47% (0.47000003) to the nearest 0.02 is 0.48.
        eq(Game.lootScaleOf(gameMultiplier(2)), "1") eq(Game.lootScaleOf(gameMultiplier(5)), "0.95") eq(Game.lootScaleOf(gameMultiplier(53)), "0.48")
        -- 79% is 0.20999998, 0.20 to the nearest 0.02; 80% is 0.19999999, below 0.2 and taken as it is: the same text,
        -- so no rebuild between them; 81% is 0.19.
        eq(Game.lootScaleOf(gameMultiplier(79)), "0.2") eq(Game.lootScaleOf(gameMultiplier(80)), "0.2") eq(Game.lootScaleOf(gameMultiplier(81)), "0.19")
        -- Every whole percent the game can give: within the stated bounds, never 0 above 0, and
        -- the rebuilds over a whole run 0 .. 99%: 1.00 .. 0.50 by 0.05 (11 texts), 0.48 .. 0.22 by
        -- 0.02 (14 more; 0.50 and 0.20 are had already), 0.20 .. 0.01 by 0.01 (20): 45 texts, 44 changes.
        local texts, n, last = {}, 0, nil
        for pct = 0, 100 do
            local m = gameMultiplier(pct)
            local text = Game.lootScaleOf(m)
            local q = tonumber(text)
            if m > 0 then
                assert(q > 0, "nonzero at " .. pct)
                assert(math.abs(q - m) <= 0.025 + 1e-9, "at most 0.025 off at " .. pct)
                assert(math.abs(q - m) <= 0.05 * m + 1e-9, "at most 5% off at " .. pct)
                if text ~= last then n = n + 1 end
                last = text
                texts[text] = true
            else eq(q, 0, "100% diminished: loot off") end
        end
        eq(n, 45) eq(Util.count(texts), 45, "and none comes back")
    end)
    test("diminishing loot: at 98% diminished the tables hold the game's 2%, and every view of them says what is there", function()
        lootIndex()
        readZones(ZONES)
        -- 98% diminished, RuralLooted 0.5: (int) 0, so none diminished under a Region zone with no name.
        withSandbox({ pct = 98, MaximumDiminishedLoot = 98, DaysUntilMaximumDiminishedLoot = 1, RuralLooted = 0.5, multiplier = gameMultiplier(98) }, function()
            eq(Game.lootScale(), "0.02", "the fingerprint the tables are read at")
            eq(Game.tablesMultiplier(), 0.02)
            build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40, "HammerX", 20 } } }, kitchen = { counter = { rolls = 1, items = { "Nails", 1 } } } }, multiplier = Game.tablesMultiplier() })
            Game.readLootRule()
            eq(Loot.rule.nameless, 0)
            -- Partly in the zone: as the tables say, one roll of 40 in 100 at 0.02, 0.008 (Rare).
            local w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
            near(at(w.likely, 1000).top, 0.008, 1e-12, "as the game rolls it outside the zone") eq(Loot.word(at(w.likely, 1000).top), "Rare")
            -- Under the zone the game has 100%, a factor of 1 / 0.02 = 50: 1 - 0.992^50 = 0.3307573539 (the engine's 0.4).
            near(at(w.likely, 50).top, 0.3307573539, 1e-9) eq(at(w.likely, 50).loot.zone, "nameless")
            eq(Why.loot(at(w.likely, 50).loot, say), "why_loot_nameless:100|2|2|why_ruralAs:0.5|0", "the tables' 2%, not 0%")
            eq(Search.lootOff(), nil, "loot is not off")
        end)
        Loot.rule, World.regions = nil, nil
    end)
    test("diminishing loot: at 100% diminished loot is off, and is said so rather than not found", function()
        lootIndex()
        withSandbox({ pct = 100, MaximumDiminishedLoot = 100, DaysUntilMaximumDiminishedLoot = 1, RuralLooted = 2.0, multiplier = gameMultiplier(100) }, function()
            eq(gameMultiplier(100), 0) eq(Game.tablesMultiplier(), 0)
            build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40 } } } }, multiplier = Game.tablesMultiplier() })
            eq(Loot.byItem["Base.Nails"], nil, "every roll's chance is 0: the tables hold nothing")
            Game.readLootRule()
            -- 100% times (int) 2, kept to 100: off everywhere.
            eq(Loot.rule.nameless, 100) eq(Search.lootOff(), "off") eq(Why.lootOff("off", say), "lootOff")
            -- RuralLooted 0.5: under a Region zone with no name nothing is diminished. With the zones not
            -- read, or one such zone among them, loot may be there; with none such, it is off everywhere.
            Loot.rule = { pct = 100, nameless = Loot.namelessPercent(100, 1, 100, 0.5), rural = 0.5 }
            World.regions = nil
            eq(Search.lootOff(), "nameless") eq(Why.lootOff("nameless", say), "lootOffNameless")
            readZones(ZONES)
            eq(Search.lootOff(), "nameless")
            readZones({ ZONES[1], ZONES[4] })
            eq(Search.lootOff(), "off")
            eq(Why.lootOff(nil, say), nil)
            eq(Why.lootOffShort("off", say), "lootOffShort") eq(Why.lootOffShort("nameless", say), "lootOffShortNameless") eq(Why.lootOffShort(nil, say), nil)
            -- Said with a search's results only where they can rest on the loot tables: items (their
            -- likely places) and together-searches; not saved places.
            eq(Search.job("kind:item nails", 0, 0, 10, {}).lootAsked, true) eq(Search.job("ALL_OF(nails, hammer) WITHIN building", 0, 0, 10, {}).lootAsked, true)
            eq(Search.job("evidence:likely", 0, 0, 10, {}).lootAsked, true)
            eq(Search.job("kind:saved", 0, 0, 10, {}).lootAsked, false)
            -- A plain name asks nothing of loot by itself; it does once it finds items (the kind facet).
            eq(Search.job("main street", 0, 0, 10, {}).lootAsked, false)
            local job = Search.job("nails", 0, 0, 10, {})
            while not job.step() do end
            eq(job.lootAsked, false) eq(job.facets.kind.item, 1, "one item group called Nails found")
        end)
        Loot.rule, World.regions = nil, nil
    end)
    test("diminishing loot: the compare view's chance is the tables' for a kind of room, and tagged where the game's differs somewhere", function()
        lootIndex()
        readZones(ZONES)
        UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
        getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
        getText = getText or function(k) return k end
        local Select = require "KnoxAtlas/ui/Select"
        local Picked = require "KnoxAtlas/Picked"
        local clock, player, visited = getTimestampMs, getSpecificPlayer, WorldMapVisited
        local t = 0
        getSpecificPlayer = function() return nil end
        WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }
        getTimestampMs = function() t = t + 1 return t end
        local function compare()
            Picked.clear()
            Picked.toggle(Picked.entry({ kind = "item", title = "Nails", group = Items.byName["Nails"] }))
            Select.compare()
            for _ = 1, 200 do Work.tick(3, 3) end
            return Select.current.compare[1]
        end
        local ok, why = pcall(function()
            -- 20% diminished, RuralLooted 2.0: 40% under a Region zone with no name, so the figure differs there.
            withSandbox({ pct = 20, MaximumDiminishedLoot = 20, DaysUntilMaximumDiminishedLoot = 100, RuralLooted = 2.0 }, function()
                Game.readLootRule()
                local c = compare()
                -- The hardware store's shelf: 40 in 100 at the tables' 0.8, 0.32 (Common).
                eq(c.room, "toolstore") near(c.chance, 0.32, 1e-12) eq(c.loot.zone, "kind")
                eq(Why.tagged("chance" .. Loot.word(c.chance), c.loot, say), "chanceCommon (lootTag_kind)", "a tag as the likely rows have, saying the figure is a kind of room's from the tables")
                eq(Why.loot(c.loot, say), "why_loot_kind:60|80|80|why_ruralAs:2|2")
                -- RuralLooted 1.0: the same 20% everywhere, nothing to say.
                Loot.rule = { pct = 20, nameless = Loot.namelessPercent(20, 100, 20, 1.0), rural = 1.0 }
                c = compare()
                eq(c.loot, nil) eq(Why.tagged("chanceCommon", c.loot, say), "chanceCommon")
            end)
            Select.clear() Picked.clear()
        end)
        getTimestampMs, getSpecificPlayer, WorldMapVisited = clock, player, visited
        Loot.rule, World.regions = nil, nil
        if not ok then error(why, 0) end
    end)

    test("diminishing loot: the percentage under a Region zone with no name, as the engine's integer arithmetic gives it", function()
        -- (max, days until, the percentage with no square, RuralLooted) -> the percentage there
        eq(Loot.namelessPercent(0, 3650, 0, 0.5), 0, "no diminishing at all")
        eq(Loot.namelessPercent(20, 3650, 1, 0.5), 0, "(int) 0.5 is 0")
        eq(Loot.namelessPercent(20, 100, 20, 1.99), 20, "(int) 1.99 is 1")
        eq(Loot.namelessPercent(20, 100, 20, 2.0), 40)
        eq(Loot.namelessPercent(60, 100, 60, 2.0), 100, "120 is kept to 100")
        eq(Loot.namelessPercent(20, 0, 20, 2.0), 20, "days until 0: the maximum, before RuralLooted is looked at")
        eq(Loot.namelessPercent(20, 100, 0, 2.0), 0, "not diminished yet")
        eq(Loot.namelessPercent(20, 100, 5, nil), nil, "RuralLooted not read: not known")
        eq(Loot.namelessPercent(nil, 100, 0, nil), 0, "nothing diminished is the same everywhere, known or not")
    end)
    test("diminishing loot: a chance at another multiplier is an estimate, 1 - (1 - c)^factor", function()
        eq(Loot.rescale(0.32, 1), 0.32) eq(Loot.rescale(0, 1.25), 0) eq(Loot.rescale(0.5, 0), 0, "no loot at all there") eq(Loot.rescale(1, 0.75), 1)
        -- One roll of 0.4 * 0.8 = 0.32 in the tables: 1 - 0.68^0.75 = 0.2511726734 at 0.6, where the
        -- engine's is 0.4 * 0.6 = 0.24; 1 - 0.68^1.25 = 0.3825011674 at 1.0, where it is 0.4.
        near(Loot.rescale(0.32, 0.75), 0.2511726734, 1e-9) near(Loot.rescale(0.32, 1.25), 0.3825011674, 1e-9)
        -- A list drawn half the time, 20 rolls of 0.1: 0.5 * (1 - 0.9^20) = 0.4392116727 in the tables;
        -- at half the multiplier the engine's is 0.5 * (1 - 0.95^20) = 0.3207570388, and the
        -- estimate 1 - (1 - 0.4392116727)^0.5 = 0.2511419846 is well under it: an estimate, said so.
        near(Loot.rescale(0.5 * (1 - 0.9 ^ 20), 0.5), 0.2511419846, 1e-9)
        -- Scaling a container's chance and then taking three rooms of it is scaling the three.
        near(1 - (1 - Loot.rescale(0.1, 0.75)) ^ 3, Loot.rescale(1 - 0.9 ^ 3, 0.75), 1e-12)
    end)
    test("diminishing loot: which buildings a Region zone with no name reaches", function()
        local function box(x, y, x2, y2) return { x = x, y = y, x2 = x2, y2 = y2 } end
        readZones(ZONES)
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "nameless") eq(World.lootZoneOf(box(1000, 0, 1010, 10)), "partly") eq(World.lootZoneOf(box(0, 0, 10, 10)), "regional")
        -- The zone covers 40 .. 79 (Zone.contains: x < 40 + 40); a box 70 .. 79 is inside, 75 .. 84 is not.
        eq(World.lootZoneOf(box(70, 0, 80, 10)), "nameless") eq(World.lootZoneOf(box(75, 0, 85, 10)), "partly") eq(World.lootZoneOf(box(80, 0, 90, 10)), "regional", "next to it")
        -- A named Region zone over part of it: which one the game takes first is not known.
        readZones({ zone("Region", nil, 40, -10, 40, 30), zone("Region", "Muldraugh", 55, 0, 100, 100) })
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "partly")
        -- Only the box of a polygon is kept: inside the box is not inside the polygon.
        readZones({ zone("Region", nil, 40, -10, 40, 30, false) })
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "partly")
        -- An empty name is not a null one: the game does not take RuralLooted in there.
        readZones({ zone("Region", "", 40, -10, 40, 30) })
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "regional")
        -- A Region zone on another floor: the game asks for the region at z 0, so it is not one.
        readZones({ zone("Region", "WestPoint", 0, 0, 30, 30), zone("Region", nil, 40, -10, 40, 30, true, 1) })
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "regional") eq(World.regions.n, 1)
        -- No zones at all on this client, or zones but no Region zone: not known, not "regional".
        readZones({})
        eq(World.regions, nil) eq(World.lootZoneOf(box(50, 0, 60, 10)), nil)
        readZones({ zone("TownZone", "", 0, 0, 2000, 2000) })
        eq(World.regions, nil) eq(World.lootZoneOf(box(50, 0, 60, 10)), nil)
        -- Worked out once a building for each read of the zones, and again after the next read.
        local b = box(50, 0, 60, 10)
        readZones(ZONES)
        eq(World.lootZoneOf(b), "nameless")
        World.regions.x[2] = 5000
        eq(World.lootZoneOf(b), "nameless", "the same read: the answer kept")
        readZones({ ZONES[1], ZONES[3], ZONES[4] })
        eq(World.lootZoneOf(b), "regional", "a new read: asked again")
        eq(type(b.lootIn), "number", "the read is kept by its number, not the read itself")
        -- A named zone that meets the zone the building lies in, but not the building: all of it
        -- is still under the zone with no name.
        readZones({ zone("Region", nil, 40, -10, 40, 30), zone("Region", "Muldraugh", 70, 15, 100, 100) })
        eq(World.lootZoneOf(box(50, 0, 60, 10)), "nameless")
        -- A zone across several cells of 256: found from a building in the far one.
        readZones({ zone("Region", nil, 0, 0, 1000, 1000) })
        eq(World.lootZoneOf(box(900, 900, 910, 910)), "nameless") eq(World.lootZoneOf(box(1000, 0, 1010, 10)), "regional", "just past it")
        World.regions = nil
    end)
    test("diminishing loot: the Region zones are read from every zone a few hundred a step, put in place whole", function()
        local zones = {}
        for i = 1, 450 do zones[i] = zone(i == 300 and "Region" or "Nav", nil, i, 0, 1, 1) end
        World.regions = "before"
        local step = World.regionsBuilder(list(zones))
        eq(step(), false) eq(World.regions, "before", "the old ones are kept until the last step")
        eq(step(), false) eq(step(), false, "200 a step: three steps for 450") eq(World.regions, "before")
        eq(step(), true, "then the one with no name paired and put in its cell, in one step")
        eq(World.regions.n, 1) eq(World.regions.x[1], 300) eq(#World.regions.nameless, 1)
        -- The game's list changing while it is read: read again from the start, not half of each.
        local rows, restarts = { zone("Region", "A", 0, 0, 10, 10) }, World.regionRestarts
        step = World.regionsBuilder(list(rows))
        eq(step(), false)
        rows[2] = zone("Region", nil, 0, 0, 10, 10)
        while not step() do end
        eq(World.regionRestarts, restarts + 1) eq(World.regions.n, 2) eq(#World.regions.nameless, 1)
        eq(#World.regions.near[World.regions.nameless[1]], 1, "the named zone added meanwhile is paired with it")
        World.regions = nil
    end)
    test("diminishing loot: a list of zones that keeps changing is read a few times, then finished as possibly incomplete", function()
        -- 450 zones, one a Region zone with a name, and the game adds one every step for ever.
        local rows = {}
        for i = 1, 450 do rows[i] = zone(i == 300 and "Region" or "Nav", i == 300 and "A" or nil, i, 0, 1, 1) end
        local restarts = World.regionRestarts
        local step = World.regionsBuilder(list(rows))
        local steps, done = 0, false
        while not done and steps < 1000 do
            done = step()
            steps = steps + 1
            rows[#rows + 1] = zone("Nav", nil, 0, 0, 1, 1)
        end
        eq(done, true, "finished, in " .. steps .. " steps")
        eq(World.regionRestarts - restarts, World.REGION_RESTARTS, "started again only so often")
        eq(World.regions.partial, true, "and says it may have missed a zone") eq(World.regions.n, 1)
        -- No Region zone with no name was read, but one may have been missed: never "not under one".
        eq(World.lootZoneOf({ x = 0, y = 0, x2 = 5, y2 = 5 }), "partly")
        -- A read of a list that holds still is whole, and says so.
        step = World.regionsBuilder(list({ zone("Region", "A", 0, 0, 10, 10) }))
        while not step() do end
        eq(World.regions.partial, nil) eq(World.lootZoneOf({ x = 0, y = 0, x2 = 5, y2 = 5 }), "regional")
        World.regions = nil
    end)
    test("diminishing loot: a square's region is the first Region zone at it, as the game reads it", function()
        local function z(kind, name) return { getType = function() return kind end, getName = function() return name end } end
        local saved = World.zonesAt
        World.zonesAt = function() return list({ z("TownZone", ""), z("Region", nil), z("Region", "WestPoint") }) end
        eq(World.regionAt(5, 5), nil, "a Region zone with no name first: a region with no name, not the next one's")
        World.zonesAt = function() return list({ z("Region", "WestPoint"), z("Region", nil) }) end
        eq(World.regionAt(5, 5), "westpoint")
        World.zonesAt = saved
    end)
end

-- 2.3.1 ------------------------------------------------------------------------------------------
test("the manifest names each mod's folder without the home folder, and one written with absolute folders is the same layout", function()
    local Game = require "KnoxAtlas/Game"
    -- Worked out by hand from the folders the game gives (getVersionDir is absolute).
    eq(Game.modFolder("/home/rashino/.local/share/Steam/steamapps/workshop/content/108600/3839405735/mods/KnoxAtlas/42"), "workshop/3839405735/mods/KnoxAtlas/42")
    eq(Game.modFolder("C:\\Users\\Bob Smith\\Zomboid\\mods\\Foo\\common"), "Zomboid/mods/Foo/common")
    eq(Game.modFolder("/mnt/games/bob/SteamLibrary/steamapps/common/ProjectZomboid/projectzomboid/mods/Bar/42"), "mods/Bar/42")
    eq(Game.modFolder("D:\\SteamLibrary\\steamapps\\workshop\\content\\108600\\123\\mods\\Baz\\42"), "workshop/123/mods/Baz/42")
    eq(Game.modFolder("workshop/3839405735/mods/KnoxAtlas/42"), "workshop/3839405735/mods/KnoxAtlas/42", "a folder already without its root stays as it is")
    eq(Game.modFolder("Zomboid/mods/Foo/common"), "Zomboid/mods/Foo/common") eq(Game.modFolder("mods/Bar/42"), "mods/Bar/42")
    eq(Game.modFolder("/home/bob/odd/42"), "odd/42", "no mods folder: its last two parts")
    eq(Game.modFolder("/home/bob"), "home/~", "never the name") eq(Game.modFolder(nil), "?")
    local saved = { KnoxAtlas = KnoxAtlas, info = getModInfoByID, core = getCore, tell = Game.tell, ms = getTimestampMs }
    local dirs = { KnoxAtlas = "/home/rashino/.local/share/Steam/steamapps/workshop/content/108600/3839405735/mods/KnoxAtlas/42", Foo = "C:\\Users\\Bob\\Zomboid\\mods\\Foo\\42" }
    KnoxAtlas = { version = "2.3.1", activeMods = function() return { "KnoxAtlas", "Foo" } end }
    getModInfoByID = function(id) return { getVersionDir = function() return dirs[id] end, getModVersion = function() return "1.0" end } end
    getCore = function() return { getVersion = function() return "42.22.2 x" end } end
    local clock = 0
    getTimestampMs = function() clock = clock + 1 return clock end
    local told = {}
    Game.tell = function(key) told[#told + 1] = key end
    local ok, why = pcall(function()
        local now = Game.manifest()
        eq(now.layout, "KnoxAtlas:workshop/3839405735/mods/KnoxAtlas/42:1.0;Foo:Zomboid/mods/Foo/42:1.0")
        -- What the last version wrote: the same mods in the same folders, absolute.
        local old = { game = now.game, atlas = "2.3.0", mods = now.mods, layout = "KnoxAtlas:" .. dirs.KnoxAtlas .. ":1.0;Foo:" .. dirs.Foo .. ":1.0" }
        eq(table.concat(Game.manifestChanges(old, now), ","), "atlas", "KnoxAtlas's own version only: not the layout")
        -- Read from the world's folder as it is on disk: nothing said, and written again without the home folders.
        files = {} Store.open(10)
        Store.save("manifest", { old })
        eq(table.concat(Game.checkManifest(), ","), "atlas") eq(#told, 0, "no false word that the mods changed")
        for _ = 1, 50 do Work.tick(5, 5) end
        local text = files["KnoxAtlas/" .. Store.world .. "/manifest.txt"]
        assert(text and string.find(text, "workshop/3839405735/mods/KnoxAtlas/42", 1, true), text)
        eq(string.find(text, "rashino", 1, true), nil, "no home folder on disk") eq(string.find(text, "Users", 1, true), nil)
        -- A real change still is one: Foo now from the Workshop instead of the local copy.
        dirs.Foo = "/home/rashino/.local/share/Steam/steamapps/workshop/content/108600/555/mods/Foo/42"
        eq(table.concat(Game.checkManifest(), ","), "layout") eq(told[1], "indexChanged")
        -- A layout with a version holding ":" compares as it was.
        local odd = { game = now.game, atlas = "2.3.1", mods = now.mods, layout = "KnoxAtlas:/home/x/Zomboid/mods/KnoxAtlas/42:1:2" }
        eq(#Game.manifestChanges(odd, { game = now.game, atlas = "2.3.1", mods = now.mods, layout = "KnoxAtlas:Zomboid/mods/KnoxAtlas/42:1:2" }), 0)
    end)
    KnoxAtlas, getModInfoByID, getCore, Game.tell, getTimestampMs = saved.KnoxAtlas, saved.info, saved.core, saved.tell, saved.ms
    if not ok then error(why, 0) end
end)

test("the mod's own random numbers leave the game's random stream alone", function()
    local saved = ZombRand
    local calls = 0
    ZombRand = function(n) calls = calls + 1 return 0 end
    local ok, why = pcall(function()
        local a, b = Util.uid(), Util.uid()
        assert(a ~= b, "two ids differ")
        files = {} modData = {} Store.newGame = nil
        Store.open(10)
        eq(calls, 0, "ZombRand advances the game's own stream")
        assert(string.match(Store.world, "^sp%-Test%-%d+$"), Store.world)
        local seen = {}
        for _ = 1, 2000 do
            local r = Util.random(10)
            assert(r >= 0 and r < 10 and r == math.floor(r), r)
            seen[r] = (seen[r] or 0) + 1
        end
        for r = 0, 9 do assert((seen[r] or 0) > 100, "each of 0..9 comes up: " .. r .. " " .. tostring(seen[r])) end
    end)
    ZombRand = saved
    if not ok then error(why, 0) end
end)

test("journal: a change found again from the same baseline after a crash is not entered twice", function()
    Journal.reset()
    local rec = { key = "1,1,0:crate:0", x = 1, y = 1, z = 0, type = "crate" }
    local since = 5.123456789123
    Journal.add(rec, { at = 10, since = since, added = { ["Base.Axe"] = 1 }, removed = {} }, 10, nil)
    -- Saved, and read back after a crash that kept the journal but not the container's new baseline.
    Journal.load(Json.decode(Json.encode(Journal.rows())))
    local disk = Json.decode(Json.encode({ since }))[1]
    Journal.add(rec, { at = 12, since = disk, added = { ["Base.Axe"] = 1 }, removed = {} }, 12, nil)
    eq(#Journal.entries, 1, "the same change") eq(Journal.entries[1].at, 10, "first found at 10: the narrower interval stays")
    -- Found again with more since: one entry, the net change from that baseline to now.
    Journal.add(rec, { at = 14, since = disk, added = { ["Base.Axe"] = 1, ["Base.Nails"] = 2 }, removed = {} }, 14, nil)
    eq(#Journal.entries, 1) eq(Journal.entries[1].at, 14) eq(Journal.entries[1].gained, 3) eq(Journal.entries[1].since, disk)
    -- A change from the next baseline is an entry of its own, as is one of another container from the same hour.
    Journal.add(rec, { at = 20, since = 14, added = {}, removed = { ["Base.Axe"] = 1 } }, 20, nil)
    Journal.add({ key = "2,2,0:crate:0", x = 2, y = 2, z = 0, type = "crate" }, { at = 20, since = 14, added = {}, removed = { ["Base.Axe"] = 1 } }, 20, nil)
    eq(#Journal.entries, 3)
    Journal.reset()
end)

test("revisits: a revisit counted from a baseline is not counted again when the same baseline comes back after a crash", function()
    Revisit.reset()
    local key = Revisit.groupKey("168/5/0", false, "kitchen", 30)
    local since = 70.123456789
    eq(Revisit.observe(key, "b1", 100, true, "1,1,0:crate:0", since), "counted")
    -- The container memory on disk still holds the baseline from 70: the same revisit is found again, a day later.
    Revisit.load(Json.decode(Json.encode(Revisit.rows())))
    local disk = Json.decode(Json.encode({ since }))[1]
    eq(Revisit.observe(key, "b1", 130, true, "1,1,0:crate:0", disk), "again")
    eq(Revisit.groups[key].s, 1, "counted once") eq(Revisit.scores[Revisit.scopeOf(key)].n, 1, "and scored once")
    -- From the next baseline it counts.
    eq(Revisit.observe(key, "b1", 160, false, "1,1,0:crate:0", 100), "counted") eq(Revisit.groups[key].f, 1)
    -- The rows in steps are the rows in one go; a revisit counted after the first step is left out whole.
    for b = 2, 900 do Revisit.observe(key, "b" .. b, 100, b % 2 == 0, "c" .. b, 50) end
    local function text(rows) local t = {} for i, r in ipairs(rows) do t[i] = Json.encode(r) end table.sort(t) return table.concat(t, "\n") end
    local whole = text(Revisit.rows())
    local step, out = Revisit.rowsJob()
    local steps = 1
    while not step() do steps = steps + 1 end
    eq(text(out.rows), whole) assert(steps >= 5, "in steps: " .. steps)
    step, out = Revisit.rowsJob()
    step()
    eq(Revisit.observe(key, "late", 100, true, "late:crate", 50), "counted")
    while not step() do end
    eq(text(out.rows), whole, "neither the late count nor its pairs")
    Revisit.reset()
end)

test("memory: a cell with a change derived after the journal was taken is kept back until a later round", function()
    local saved = { saveJob = Store.saveJob }
    local written = {}
    Store.saveJob = function(name, rows)
        local out = { ok = false, stop = function() end }
        return function() written[#written + 1] = name out.ok = true return true end, out
    end
    local ok, why = pcall(function()
        Memory.reset()
        Memory.observe({ key = "1,1,0:crate:0", x = 1, y = 1, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
        local upTo = Memory.derivedSerial
        -- Found while the journal was being written (cell 3_3: cells are 300 tiles): its entry is not in the journal on disk yet.
        local late = Memory.observe({ key = "900,900,0:crate:0", x = 900, y = 900, z = 0, type = "crate", items = { A = 1 }, count = 1, at = 2 }, true)
        Memory.derived(late)
        local step, result = Memory.saveJob(upTo)
        while not step() do end
        local names = "," .. table.concat(written, ",") .. ","
        assert(string.find(names, ",seen-0_0,", 1, true), names)
        eq(string.find(names, ",seen-3_3,", 1, true), nil, "the cell of the change is not written over the journal that lacks it")
        eq(Memory.dirtyCells["3_3"], true, "still to write") eq(result.held, 1)
        -- The next round, with the journal written up to it.
        written = {}
        step = Memory.saveJob(Memory.derivedSerial)
        while not step() do end
        eq(written[1], "seen-3_3")
        eq(Memory.dirtyCells["3_3"], nil)
    end)
    Store.saveJob = saved.saveJob
    Memory.reset()
    if not ok then error(why, 0) end
end)

test("saving: the journal and the revisits reach the disk every couple of minutes, after the sightings and before the container memory", function()
    resetIndexState()
    local Game = require "KnoxAtlas/Game"
    local saved = { saveJob = Store.saveJob, save = Store.save, memJob = Memory.saveJob, memSave = Memory.save, world = Store.world, loaded = Game.loaded, stamp = Store.stamp,
        gt = getGameTime, ms = getTimestampMs }
    local order, fail, upTos = {}, {}, {}
    Store.stamp = function() return true end
    Store.saveJob = function(name, rows)
        order[#order + 1] = name
        local out = { ok = false, stop = function() end }
        return function()
            -- A change found while the journal is being written.
            if name == "journal" then Memory.derived({ x = 1, y = 1 }) end
            out.ok = not fail[name] return true
        end, out
    end
    Store.save = function(name) order[#order + 1] = name return true end
    Memory.saveJob = function(upTo) order[#order + 1] = "memory" upTos[#upTos + 1] = upTo return function() return true end, { written = 0, abandon = function() end } end
    Memory.save = function() order[#order + 1] = "memory" return 0 end
    Store.world, Game.loaded = "test", true
    getGameTime = function() return { getWorldAgeHours = function() return 5 end } end
    local clock = 0
    getTimestampMs = function() clock = clock + 1 return clock end
    local function run() for _ = 1, 30 do Work.tick(5, 5) end end
    local ok, why = pcall(function()
        Others.reset() Journal.reset() Revisit.reset()
        Others.dirty, Journal.dirty, Revisit.dirty = true, true, true
        local serial = Memory.derivedSerial
        Game.saveSoon() run()
        eq(table.concat(order, ","), "others,journal,revisit,memory")
        eq(upTos[1], serial, "the memory is written only up to what the journal on disk holds")
        eq(Journal.dirty, false) eq(Revisit.dirty, false)
        -- The journal could not be written: the memory waits, the journal is kept to write; the revisits are still written.
        order, fail = {}, { journal = true }
        Journal.dirty, Revisit.dirty = true, true
        Game.saveSoon() run()
        eq(table.concat(order, ","), "journal,revisit", "no memory over a journal that was lost") eq(Journal.dirty, true) eq(Revisit.dirty, false)
        -- Nothing of them to write: straight to the memory.
        order, fail = {}, {}
        Journal.dirty = false
        Game.saveSoon() run()
        eq(table.concat(order, ","), "memory")
        -- The full save in the same order.
        order = {}
        Others.dirty, Journal.dirty, Revisit.dirty = true, true, true
        Game.save("test")
        eq(order[1], "others") eq(order[2], "journal") eq(order[3], "revisit") eq(order[4], "memory")
    end)
    Store.saveJob, Store.save, Memory.saveJob, Memory.save, Store.world, Game.loaded, Store.stamp = saved.saveJob, saved.save, saved.memJob, saved.memSave, saved.world, saved.loaded, saved.stamp
    getGameTime, getTimestampMs = saved.gt, saved.ms
    Others.reset() Journal.reset() Revisit.reset()
    if not ok then error(why, 0) end
end)

-- The Memory view's journal rows (Actions.journalRow laid out by ui/Rows) ------------------------
test("a journal row says what changed, when, and what that time cannot rule out, none of it cut, at the dock's widths", function()
    -- The mod's own English strings, with %1 and %2 put in as getText does.
    local f = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json"))
    local strings = assert(Json.decode(f:read("*a")))
    f:close()
    -- A stand-in font metric, not the game's: every character `px` wide, 7 for the small font
    -- and 10 for a wider one. The game's real widths were not measured here; the rows break
    -- their lines by measuring, so what is asserted holds for either: nothing is cut.
    local px = 7
    local saved = { getText = getText, getTextManager = getTextManager, UIFont = UIFont, ISPanelJoypad = ISPanelJoypad, preload = package.preload["ISUI/ISPanelJoypad"] }
    UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
    getTextManager = function() return { getFontHeight = function() return 15 end, MeasureStringX = function(_, _, s) return #s * px end } end
    getText = function(key, ...)
        local s = assert(strings[key], key)
        for i, v in ipairs({ ... }) do s = string.gsub(s, "%%" .. i, (string.gsub(v, "%%", "%%%%"))) end
        return s
    end
    -- ui/Rows derives from the game's panel; only its layout is used here.
    package.preload["ISUI/ISPanelJoypad"] = function() return true end
    ISPanelJoypad = { derive = function(self) return setmetatable({}, { __index = self }) end, setWidth = function(o, w) o.width = w end }
    local routeEnv, tripEnv = Route.env, Trip.env
    local Actions = require "KnoxAtlas/ui/Actions"
    local Rows = require "KnoxAtlas/ui/Rows"
    local Theme = require "KnoxAtlas/ui/Theme"
    Route.env, Trip.env = routeEnv, tripEnv
    Journal.reset()
    local now = 1000
    -- Away from hour 900 to 950 in multiplayer: a span of the whole world with no record.
    Journal.gap({ why = "away", since = 900, at = 950 }, now, nil)
    Journal.add({ key = "1,1,0:counter:0", x = 1, y = 1, z = 0, name = "Kitchen Counter" },
        { at = 998, since = 880, added = { ["Base.Axe"] = 3 }, removed = { ["Base.Nails"] = 2 }, others = "unseen" }, now, nil)
    Journal.add({ key = "2,1,0:fridge:0", x = 2, y = 1, z = 0, name = "Fridge" },
        { at = 999.5, since = 700, added = {}, removed = {}, became = { ["Base.Milk>Base.MilkSpoiled"] = 2 } }, now, nil)
    local byName = {}
    for _, e in ipairs(Journal.recent(15)) do
        local row = Actions.journalRow(e, now, true)
        byName[row.title] = row
    end
    -- Worked out by hand: 120 h is 5 days, 2 h is "2 h", half an hour "just now", 100 h 4 days, 50 h 2 days.
    local want = {
        ["Kitchen Counter"] = { "3 more, 2 fewer", "some time between 5 days ago and 2 h ago", "includes time with no record of containers or players", "other players not ruled out" },
        ["Fridge"] = { "2 look like they turned into something else by the game's own rules", "some time between 12 days ago and just now",
            "includes time with no record of containers or players" },
        ["Whole world"] = { "not recorded: the world went on while you were away, other players included, or the game ended without saving", "some time between 4 days ago and 2 days ago" },
    }
    for title, lines in pairs(want) do
        local row = assert(byName[title], title)
        eq(table.concat(row.lines, "|"), table.concat(lines, "|"), title)
        -- The dock is 400 wide at most (the list 398) and a third of the map on a smaller one
        -- (1024 wide: 348, the list 346). An icon row's text starts at the padding (8), the icon
        -- (28) and its gap (6), 42 in, and ends at the padding and 4 more from the right.
        for _, size in ipairs({ 7, 10 }) do
            px = size
            for _, width in ipairs({ 398, 346 }) do
                local what = title .. " at " .. width .. ", " .. size .. " px"
                local room = width - 12 - 42
                local height = Rows.layout(row, width)
                assert(Theme.width(row.title) <= room, what .. ": the title is cut")
                for _, line in ipairs(row.wrapped) do assert(Theme.width(line) <= room, what .. ": a line is cut: " .. line) end
                eq(table.concat(row.wrapped, " "), table.concat(lines, " "), what .. ": every word, in order")
                -- Lines are drawn a font height apart (Theme.smallH, read from the game when Theme loads) under a 4 px top.
                assert(4 + Theme.smallH * (#row.wrapped + 1) <= height, what .. ": the row is tall enough for every line")
            end
        end
    end
    -- In single player the gap's note does not speak of players.
    px = 7
    eq(Actions.journalRow(Journal.recent(15)[1], now, false).lines[3], "includes time this journal has no record of")
    -- A list made before its width is known lays its rows out again when given one (the dock
    -- sets the width after the rows).
    local list = setmetatable({ width = 100, height = 200, rows = {}, scroll = 0, index = 0 }, { __index = Rows })
    local row = byName["Whole world"]
    list:setRows({ row })
    local narrow = row.height
    list:setWidth(398)
    assert(row.height < narrow, "fewer lines at the dock's width") eq(list.total, row.height)
    for _, line in ipairs(row.wrapped) do assert(Theme.width(line) <= 398 - 12 - 42, line) end
    -- The Memory view the dock shows (in multiplayer) gives these rows, not one line cut to fit.
    local s2 = { getGameTime = getGameTime, isClient = isClient, getTexture = getTexture, ISPanel = ISPanel, button = package.preload["ISUI/ISButton"], panel = package.preload["ISUI/ISPanel"] }
    package.preload["ISUI/ISButton"] = function() return true end
    package.preload["ISUI/ISPanel"] = function() return true end
    ISPanel = ISPanelJoypad
    getGameTime = function() return { getWorldAgeHours = function() return now end } end
    isClient = function() return true end
    getTexture = function() return {} end
    local Dock = require "KnoxAtlas/ui/Dock"
    Route.env, Trip.env = routeEnv, tripEnv
    local view = Dock.memoryView({ memory = { changed = {}, changedAll = 0, restock = {}, nearest = {}, containers = 2, entered = 1, searched = 1 } })
    local shown = {}
    for _, r in ipairs(view.rows) do if not r.header and want[r.title] then shown[r.title] = r end end
    for title, lines in pairs(want) do
        local r = assert(shown[title], title .. " is in the Memory view")
        eq(r.sub, nil, title .. ": no line cut to fit") eq(table.concat(r.lines, "|"), table.concat(lines, "|"), title .. " in the Memory view")
    end
    -- Drawn: the title and then every line as laid out, none shortened, inside the row and its text
    -- room (42 in from the left, 12 in from the right), a font height apart.
    local drawn = {}
    local canvas = setmetatable({ width = 398, height = 600, rows = {}, scroll = 0, index = 0 }, { __index = Rows })
    canvas.drawText = function(_, text, x, y) drawn[#drawn + 1] = { text = text, x = x, y = y } end
    canvas.drawRect = function() end
    canvas.drawTextureScaledAspect = function() end
    canvas:setRows({ shown["Kitchen Counter"] })
    local r = shown["Kitchen Counter"]
    canvas:drawRow(1, r, 0)
    eq(#drawn, 1 + #r.wrapped) eq(drawn[1].text, "Kitchen Counter")
    local said = {}
    for k = 2, #drawn do
        local d = drawn[k]
        said[#said + 1] = d.text
        eq(d.x, 42, "text starts after the icon") assert(d.x + Theme.width(d.text) <= 398 - 12, "inside the text room: " .. d.text)
        eq(d.y, 4 + Theme.smallH * (k - 1)) assert(d.y + Theme.smallH <= r.height, "inside the row: " .. d.text)
    end
    eq(table.concat(said, " "), table.concat(want["Kitchen Counter"], " "), "drawn in full, in order")
    Journal.reset()
    getGameTime, isClient, getTexture, ISPanel = s2.getGameTime, s2.isClient, s2.getTexture, s2.ISPanel
    package.preload["ISUI/ISButton"], package.preload["ISUI/ISPanel"] = s2.button, s2.panel
    getText, getTextManager, UIFont, ISPanelJoypad = saved.getText, saved.getTextManager, saved.UIFont, saved.ISPanelJoypad
    package.preload["ISUI/ISPanelJoypad"] = saved.preload
    -- Loaded with stand-ins for the game's panels: not kept for anything after this.
    for _, name in ipairs({ "KnoxAtlas/ui/Rows", "KnoxAtlas/ui/Dock", "KnoxAtlas/ui/Chips" }) do package.loaded[name] = nil end
end)

-- The access look as Game starts it: what its end says in the log, and when it comes round again.
do
    local Game = require "KnoxAtlas/Game"
    local Work = require "KnoxAtlas/Work"
    local Watch = require "KnoxAtlas/Watch"
    local saved = { waysJob = Watch.waysJob, ready = World.ready, clock = getTimestampMs, queue = Work.queue, front = Work.front,
        loaded = Game.loaded, save = Game.save, load = Game.load, startOver = Store.startOver, sink = Log.sink, age = getGameTime }
    local clock, lines = 0, {}
    local function setUp()
        getTimestampMs = function() clock = clock + 0.25 return clock end
        getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
        Work.queue, Work.front, World.ready = {}, {}, true
        Watch.waysJob = function() return function() return true end end
        Log.sink = function(text) lines[#lines + 1] = Json.decode(text) end
    end
    local function tearDown()
        Watch.waysJob, World.ready, getTimestampMs, Work.queue, Work.front = saved.waysJob, saved.ready, saved.clock, saved.queue, saved.front
        Game.loaded, Game.save, Game.load, Store.startOver, Log.sink, getGameTime = saved.loaded, saved.save, saved.load, saved.startOver, saved.sink, saved.age
    end
    local player = { getX = function() return 500.5 end, getY = function() return 700.5 end, isDead = function() return false end }
    local function ended(name)
        for i = #lines, 1, -1 do if lines[i].ev == "work" and lines[i].job == name then return lines[i].lv end end
        return nil
    end
    local function run() for _ = 1, 20 do Work.tick(3, 3) end end
    test("a look at the ways in that comes round every few seconds ends in the log at debug; work done once, at info", function()
        setUp()
        lines = {}
        Game.lookAtWays(player, 1000)
        eq(Work.busy("access"), true, "looked at")
        run()
        eq(ended("access"), "D")
        -- The periodic save, as the tick asks for it: sightings of other players, then the memory.
        local Others = require "KnoxAtlas/Others"
        local world, dirty = Store.world, Others.dirty
        Store.world, Game.loaded, Others.dirty = "test-routine", true, true
        Game.saveSoon()
        run()
        eq(ended("othersSave"), "D") eq(ended("save"), "D")
        Store.world, Others.dirty = world, dirty
        Work.add("once", function() return true end, nil, nil)
        run()
        eq(ended("once"), "I")
        tearDown()
    end)
    test("starting over looks at the ways in again at once, not when the old look's time is up", function()
        setUp()
        Game.lookAtWays(player, 50000)
        run()
        -- A second later, in the same place: not yet (AGAIN_MS, AGAIN_TILES).
        Game.lookAtWays(player, 51000)
        eq(Work.busy("access"), false, "the timer holds")
        Game.loaded = true
        Game.save, Game.load = function() end, function() end
        Store.startOver = function() return true end
        eq(Game.startOver(), true)
        Game.lookAtWays(player, 52000)
        eq(Work.busy("access"), true, "the new history is looked at")
        run()
        tearDown()
    end)
end

-- The search field while the index is being read: drawn with stand-ins for the game's panels (the
-- ISUI base classes and the objects under the field). Each answers only the methods the field
-- calls, which do nothing, and nil for anything else, as a missing field is in the game; what is
-- checked is what the field puts in its list and its chips, frame after frame.
do
    UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
    getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
    getText = getText or function(k) return k end
    local function none() return nil end
    -- An object with these methods doing nothing, and these fields.
    local function stand(methods, fields)
        local o = fields or {}
        for _, name in ipairs(methods) do if o[name] == nil then o[name] = none end end
        return o
    end
    local PANEL = { "setWidth", "setX", "setY", "setHeight", "setVisible", "isVisible", "isMouseOver", "bringToTop", "drawTextureScaledAspect" }
    local function class()
        local c = stand(PANEL, {})
        c.__index = c
        function c:derive(name) local d = setmetatable({ Type = name }, { __index = self }) d.__index = d return d end
        return c
    end
    for _, name in ipairs({ "ISPanelJoypad", "ISPanel", "ISTextEntryBox" }) do
        -- An earlier test may have loaded these with stand-ins of its own and cleared the globals.
        package.loaded["ISUI/" .. name] = nil
        package.preload["ISUI/" .. name] = function() _G[name] = _G[name] or class() end
    end
    local routeEnv, tripEnv = Route.env, Trip.env
    local SearchBox = require "KnoxAtlas/ui/SearchBox"
    Route.env, Trip.env = routeEnv, tripEnv
    local Game = require "KnoxAtlas/Game"
    local Menus = require "KnoxAtlas/ui/Menus"
    local typed, focused = "axe", true
    local function newBox()
        return setmetatable({
            x = 0, y = 10, width = 460, height = 30, getBottom = function() return 40 end,
            map = { width = 1200, height = 900 }, backgroundColor = { a = 1 }, pendingText = "axe", pendingAt = 0, lastText = "axe", shownFor = "axe",
            entry = stand({ "setHeight", "setWidth", "unfocus" }, { getInternalText = function() return typed end, isFocused = function() return focused end,
                setText = function(_, text) typed = text end }),
            list = stand({ "setY", "setWidth", "setHeight", "clamp" }, { rows = {}, total = 0, setRows = function(self, rows) self.rows = rows end }),
            chips = stand({ "setWidth" }, { all = {}, height = 20, setChips = function(self, chips) self.all = chips end }),
            panel = stand(PANEL, {}), bar = stand(PANEL, { height = 0, setChips = none }),
        }, { __index = SearchBox })
    end
    -- The answer for "axe", with its chips (+ Filter and what it can be narrowed to).
    local function answered(box)
        local job = Search.job("axe", 0, 0, 20, { now = 10 })
        while not job.step() do end
        box.shown = job.results
        box.list:setRows({ { title = "Axe", result = { title = "Axe" } } })
        box:showChips(job, "axe")
        eq(#box.chips.all > 1, true, "the answer has chips")
    end
    local saved = { ready = Game.ready, clock = getTimestampMs, texture = getTexture, panel = ISPanelJoypad.prerender, last = Menus.last,
        context = ISContextMenu, fill = Menus.fill, mx = getMouseX, my = getMouseY, joypad = JoypadState }
    -- The game's context menu: one object, filled again for every menu (ISContextMenu.get, which
    -- clears it: table.wipe of its options, every key). closeAll hides it with its submenus.
    local shared = { options = {}, visible = false, closed = 0 }
    function shared:isVisible() return self.visible end
    function shared:setVisible(v) self.visible = v end
    function shared:closeAll() self.closed, self.visible = self.closed + 1, false end
    local function get()
        for k in pairs(shared.options) do shared.options[k] = nil end
        shared.visible = true
        return shared
    end
    -- A menu the game itself opens, not through Menus.open (the map's own, an item's).
    local function gameMenu() get().options[1] = { name = "the game's" } end
    -- A chip clicked: + Filter's menu, through the field's own handler and Menus.open.
    local function chipMenu(box)
        for _, chip in ipairs(box.chips.all) do if chip.strong then chip.run() return end end
        error("no + Filter chip")
    end
    local faults = {}
    local function frame(box)
        local sink = Log.sink
        Log.sink = function(text) if string.find(text, '"ev":"fault"', 1, true) then faults[#faults + 1] = text end end
        box:prerender()
        Log.sink = sink
        eq(#faults, 0, faults[1])
    end
    local function setUp()
        getTimestampMs, getTexture = function() return 1000 end, function() return nil end
        ISPanelJoypad.prerender = function() end
        typed, focused, faults = "axe", true, {}
        ISContextMenu, JoypadState = { get = get }, { players = {} }
        getMouseX, getMouseY = function() return 100 end, function() return 100 end
        -- What goes in a menu is not looked at here (it reads the player for its log line).
        Menus.fill = function(menu) menu.options[1] = { name = "an entry" } return 1 end
        shared.visible, shared.closed = false, 0
    end
    local function tearDown()
        Game.ready, getTimestampMs, getTexture, ISPanelJoypad.prerender, Menus.last = saved.ready, saved.clock, saved.texture, saved.panel, saved.last
        ISContextMenu, Menus.fill, getMouseX, getMouseY, JoypadState = saved.context, saved.fill, saved.mx, saved.my, saved.joypad
    end
    local READING = getText("UI_KnoxAtlas_gettingReady")
    test("while the map is being read, nothing of the last answer stays under the field: no chips, no results, no menu of a chip", function()
        setUp()
        local box = newBox()
        answered(box)
        -- A chip's menu is open when the index is read again (a partition changed); the player types on.
        chipMenu(box)
        eq(shared.visible, true, "the chip's menu is open") eq(box.menuOpen ~= nil, true)
        Game.ready = false
        typed = "axe cat:tool"
        frame(box)
        eq(#box.list.rows, 1) eq(box.list.rows[1].title, READING)
        eq(#box.chips.all, 0, "no chips of the last answer") eq(box.shown, nil, "its results are not counted as shown")
        eq(box.shownFor, nil, "Enter waits for the answer to what the field says")
        eq(shared.visible, false, "the chip's menu is closed") eq(shared.closed, 1, "as the game closes one") eq(box.menuOpen, nil)
        -- Frames go by: still only that.
        frame(box) frame(box)
        eq(box.list.rows[1].title, READING) eq(#box.chips.all, 0)
        tearDown()
    end)
    test("while the map is being read, a field closed and typed in again, or emptied, shows what is true of it", function()
        setUp()
        local box = newBox()
        Game.ready = false
        frame(box)
        eq(box.list.rows[1].title, READING)
        -- Closed (Escape, a result taken), then typed in again: still being read.
        box:close()
        typed = "nails"
        frame(box)
        eq(#box.list.rows, 1) eq(box.list.rows[1].title, READING) eq(#box.chips.all, 0, "no chips made for the empty field")
        -- An answer on show, then the index read again and the field emptied before the next frame.
        box = newBox()
        Game.ready = true
        answered(box)
        Game.ready = false
        typed = ""
        frame(box)
        eq(box.list.rows[1].title, getText("UI_KnoxAtlas_searchStart"), "how to start, not the answer for axe")
        eq(#box.chips.all, 1, "+ Filter alone") eq(box.chips.all[1].text, getText("UI_KnoxAtlas_flt_add"))
        tearDown()
    end)
    test("while the map is being read, the menu of a chip goes with it, and only that menu", function()
        setUp()
        local function waitingWith(other, text)
            local box = newBox()
            Game.ready = true
            answered(box)
            chipMenu(box)
            if other then other() end
            Game.ready = false
            typed = text
            shared.closed = 0
            frame(box)
            return box
        end
        -- Emptied while a chip's menu is open: how to start, and the menu closed.
        local box = waitingWith(nil, "")
        eq(box.list.rows[1].title, getText("UI_KnoxAtlas_searchStart")) eq(shared.visible, false) eq(shared.closed, 1)
        -- The game's own menu opened over it before a frame of the field: that one stays.
        box = waitingWith(gameMenu, "axe cat:tool")
        eq(box.list.rows[1].title, READING) eq(shared.visible, true, "the game's menu stays") eq(shared.closed, 0) eq(box.menuOpen, nil)
        -- Another of the mod's menus (the map's) opened over it: that one stays too.
        box = waitingWith(function() Menus.open({}, { surface = "map" }, 5, 5, nil) end, "axe cat:tool")
        eq(shared.visible, true, "the map's menu stays") eq(shared.closed, 0)
        tearDown()
    end)
    test("while the map is being read, a result's menu goes with the results, and only that menu", function()
        setUp()
        local function waitingWith(other)
            local box = newBox()
            Game.ready = true
            -- A saved place to find; what earlier tests left of the index has no axe.
            local places = Places.list
            Places.list = { { name = "Tool Shed", x = 5, y = 5, id = 901 } }
            local job = Search.job("shed", 0, 0, 20, { now = 10 })
            while not job.step() do end
            Places.list = places
            -- Distances are shown in the game's units (getCore): not what is looked at here.
            local distance = Game.distance
            Game.distance = function(d) return tostring(d) end
            box:show("shed", job, 0)
            Game.distance = distance
            -- The first result's right-click menu, as its row opens it.
            local row = nil
            for _, r in ipairs(box.list.rows) do if r.result and r.menu then row = r break end end
            assert(row, "a result with a menu: " .. #job.results .. " results")
            row.menu(row, 10, 10, box.list)
            eq(shared.visible, true, "the result's menu is open")
            if other then other() end
            Game.ready = false
            typed = "axe cat:tool"
            shared.closed = 0
            frame(box)
            return box
        end
        local box = waitingWith(nil)
        eq(box.list.rows[1].title, READING) eq(shared.visible, false, "the result's menu is closed") eq(shared.closed, 1)
        box = waitingWith(gameMenu)
        eq(shared.visible, true, "the game's menu opened since stays") eq(shared.closed, 0)
        tearDown()
    end)
    test("a menu opened with the mouse gives a controller's focus to nothing it kept from an earlier menu", function()
        setUp()
        JoypadState = { players = { {} } }
        local mouseLast = false
        wasMouseActiveMoreRecentlyThanJoypad = function() return mouseLast end
        local focus = {}
        setJoypadFocus = function() end
        Menus.open({}, { surface = "results", focus = focus }, 1, 1, nil)
        eq(shared.origin, focus, "a controller's menu goes back where it came from")
        mouseLast = true
        Menus.open({}, { surface = "map" }, 1, 1, nil)
        eq(shared.origin, nil, "opened with the mouse: no focus to give back")
        wasMouseActiveMoreRecentlyThanJoypad, setJoypadFocus = nil, nil
        tearDown()
    end)
    test("an Enter pressed while the map is being read is not taken for words typed after the field was emptied", function()
        setUp()
        local box = newBox()
        Game.ready = false
        frame(box)
        box:choose(1)
        eq(box.chooseWhenReady, true, "waits for the answer")
        typed = ""
        frame(box)
        eq(box.chooseWhenReady, false, "emptied: no longer waiting to take one")
        tearDown()
    end)
end

io.write(string.format("%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
