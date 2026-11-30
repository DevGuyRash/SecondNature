-- DAT-08: the memory budget for what the mod keeps, measured. Each structure is filled to the size
-- its own limit allows (or, for what the game defines, the size the game has) and what it holds
-- is counted with collectgarbage("count") in plain Lua 5.1, after a full collection before and
-- after, with everything the filling needed (the stand-ins for the game's objects) made first and
-- not counted.
--   lua5.1 tests/spec/memory.lua [path to the game's media folder]
--
-- What this does not say: Kahlua, the game's Lua, costs a different amount for a table, a string
-- and a closure (a small table is several hundred bytes there: docs/developing.md), so these
-- are figures for plain Lua 5.1 and a floor for the game, not what the game will show. They will
-- be measured in the game later; until then the budgets below are what the shapes of the
-- structures say can be asked of them, and the check is that none grows past its budget as the
-- code changes. The sizes of the game's own data are those in docs/developing.md (5,092 items,
-- 10,000 buildings with 86,446 rooms, 117,000 loot entries); the names in this test are made up
-- (random words), so their lengths are a guess, and the streets are the real ones when the
-- game's media folder is given.
package.path = "Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
local failed, passed = 0, 0
local function test(name, fn)
    local ok, why = xpcall(fn, debug.traceback)
    if ok then passed = passed + 1 else failed = failed + 1 io.write("FAIL " .. name .. "\n     " .. tostring(why) .. "\n") end
end
local function eq(got, want, what)
    if got ~= want then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

local Log = require "KnoxAtlas/Log"
Log.sink = function() end
local Items = require "KnoxAtlas/Items"
local World = require "KnoxAtlas/World"
local Loot = require "KnoxAtlas/Loot"
local Roads = require "KnoxAtlas/Roads"
local Memory = require "KnoxAtlas/Memory"
local Journal = require "KnoxAtlas/Journal"
local Sightings = require "KnoxAtlas/Sightings"
local Access = require "KnoxAtlas/Access"
local Revisit = require "KnoxAtlas/Revisit"
local Defs = require "KnoxAtlas/Defs"
local Search = require "KnoxAtlas/Search"
local Travel = require "KnoxAtlas/Travel"

local media = arg and arg[1] ~= "" and arg[1] or nil

local function kb()
    collectgarbage("collect") collectgarbage("collect")
    return collectgarbage("count")
end
-- What `fill()` leaves alive, in KiB; `fill` returns what it made so that it stays alive until counted.
local function measure(fill)
    local before = kb()
    local keep = fill()
    local after = kb()
    return after - before, keep
end

-- Budgets, in KiB of plain Lua 5.1, for each structure at its limit. Each is the measured figure
-- rounded up with room to spare; docs/developing.md (Memory budget) states the same numbers.
local BUDGET = {
    items = 4300,      -- 5,092 item scripts grouped by the name players see
    buildings = 19000, -- 10,000 buildings with 86,446 rooms: boxes, room kinds, the cells they touch
    loot = 7000,       -- 117,000 loot entries, kept as text
    roads = 6000,      -- the map's streets and the junction graph
    containers = 6000, -- 2,000 remembered containers (a point on the way to the limit; not added to the total)
    containersMost = 15000, -- Memory.LIMIT, 6,000 of them
    journal = 760,     -- Journal.MOST entries
    sightings = 210,   -- Sightings.MOST areas
    access = 570,      -- Access.MOST buildings with six ways each
    revisit = 680,     -- Revisit.MOST_GROUPS groups and the counted pairs
    definitions = 3000, -- fluids, traits, professions and skills: Defs.FLAT as tables and Defs.TEXT as text of each kind, every table searched once
    roadfuel = 350,    -- Travel.ROAD_CONTEXTS fuel statistics, one per vehicle context and class of road
}
local TOTAL = 0
local measured = {}
local function note(name, size, per, what)
    measured[#measured + 1] = string.format("%-12s %8.0f KiB  %s", name, size, what)
    if per then measured[#measured] = measured[#measured] .. string.format(" (%.0f bytes each)", size * 1024 / per) end
end
local function within(name, size)
    if size > BUDGET[name] then error(string.format("%s holds %.0f KiB, over its budget of %d KiB", name, size, BUDGET[name]), 2) end
    if name ~= "containers" then TOTAL = TOTAL + size end
end

local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end

-- The game defines ----------------------------------------------------------------------
local words = {}
do
    math.randomseed(21)
    local letters = "abcdefghijklmnoprstuw"
    for i = 1, 600 do
        local w = {}
        for k = 1, math.random(3, 9) do local c = math.random(#letters) w[k] = letters:sub(c, c) end
        words[i] = table.concat(w)
    end
end
local function name(n) local out = {} for i = 1, n do out[i] = words[math.random(#words)] end return table.concat(out, " ") end

test("the item index at the game's size", function()
    math.randomseed(1)
    local rows = {}
    for i = 1, 5092 do
        local display, full, category = name(3), "Base." .. name(1) .. i, "Cat" .. math.random(30)
        rows[i] = { getDisplayName = function() return display end, getFullName = function() return full end, getDisplayCategory = function() return category end,
            getObsolete = function() return false end, isHidden = function() return false end }
    end
    local scripts = list(rows)
    local size = measure(function()
        local step = Items.builder(scripts)
        while not step() do end
        -- A search reads the joined blocks; every one is built once asked for.
        for b = 1, math.ceil(#Items.groups / Items.BLOCK) do Items.block(b) end
        return Items.groups
    end)
    note("items", size, #Items.groups, #Items.groups .. " names (item groups) with their joined search blocks")
    within("items", size)
end)

test("the buildings and rooms at the game's size", function()
    math.randomseed(2)
    local kinds = { "bedroom", "kitchen", "bathroom", "livingroom", "garage", "storage", "office", "hall", "laundry", "closet", "porch", "attic" }
    local rows = {}
    for i = 1, 10000 do
        local rooms, n = {}, 1 + math.floor(math.random() * 16)
        for r = 1, n do local kind = kinds[math.random(#kinds)] rooms[r] = { getName = function() return kind end, getZ = function() return 0 end } end
        local x, y = (i % 100) * 110, math.floor(i / 100) * 110
        rows[i] = { getRooms = function() return list(rooms) end, getX = function() return x end, getY = function() return y end, getX2 = function() return x + 12 end, getY2 = function() return y + 12 end }
    end
    local defs = list(rows)
    local size = measure(function()
        local step = World.builder(defs)
        while not step() do end
        return World.buildings
    end)
    note("buildings", size, #World.buildings, #World.buildings .. " buildings, about 86,000 rooms of " .. #kinds .. " kinds (made up)")
    within("buildings", size)
end)

test("the loot index at the game's size", function()
    math.randomseed(3)
    local suburbs = {}
    local items = {}
    for i = 1, 1500 do items[i] = "Item" .. i end
    local entries = 0
    for room = 1, 60 do
        local containers = {}
        for c = 1, 40 do
            local list = {}
            for k = 1, 49 do list[#list + 1] = items[math.random(#items)] list[#list + 1] = math.random(1, 40) entries = entries + 1 end
            containers["container" .. c] = { rolls = 2, items = list }
        end
        suburbs["room" .. room] = containers
    end
    local env = { suburbs = suburbs, modifier = function() return 1 end }
    local size = measure(function()
        local step = Loot.builder(env)
        while not step() do end
        return Loot.lists
    end)
    note("loot", size, entries, entries .. " entries (items in a container's list)")
    within("loot", size)
end)

test("the streets of the real map, when the game's media folder is given", function()
    local f = media and io.open(media .. "/maps/Muldraugh, KY/streets.xml")
    if not f then
        measured[#measured + 1] = string.format("%-12s %8s      not measured: needs the game's media folder (a made-up grid is not the map)", "roads", "-")
        return
    end
    local text, raw = f:read("*a"), {}
    f:close()
    for n, w, body in text:gmatch('<street name="(.-)" width="(%d+)">(.-)</street>') do
        local p = {}
        for x, y in body:gmatch('x="([%d%.]+)" y="([%d%.]+)"') do p[#p + 1] = tonumber(x) p[#p + 1] = tonumber(y) end
        raw[#raw + 1] = { name = n, width = tonumber(w), pts = p }
    end
    local size = measure(function()
        Roads.build(raw)
        return Roads.edges
    end)
    note("roads", size, #Roads.edges, #raw .. " streets of Muldraugh, KY, " .. #Roads.edges .. " stretches")
    within("roads", size)
end)

-- What the mod keeps -------------------------------------------------------------------------
-- A container with the number of kinds of item a loot window shows.
local function container(i, at)
    local c, k = math.floor(i / 25), i % 25
    local items = {}
    for n = 1, 12 do items["Base." .. words[(i * 7 + n * 13) % #words + 1]] = math.random(1, 9) end
    return { key = "k" .. i, x = (c % 40) * 300 + k * 10, y = math.floor(c / 40) * 300 + 5, z = 0, type = "crate", building = "b" .. math.floor(i / 6), room = "kitchen", rid = "r" .. i, items = items,
        count = 40, at = at or i / 3, name = nil }
end
test("the container memory, 2,000 remembered and at its limit", function()
    math.randomseed(4)
    for _, n in ipairs({ 2000, Memory.LIMIT }) do
        Memory.reset()
        -- The records are made inside the count: Memory keeps the very tables it is given.
        local size = measure(function()
            for i = 0, n - 1 do Memory.observe(container(i), true) end
            return Memory.cells
        end)
        note(n == 2000 and "containers" or "containers max", size, n, n .. " containers of 12 kinds of item each, with the by-item and by-building indexes")
        within(n == 2000 and "containers" or "containersMost", size)
        eq(Memory.total, n)
    end
    Memory.reset()
end)

test("the journal at its most", function()
    Journal.reset()
    local size = measure(function()
        for i = 1, Journal.MOST do
            local added, removed = {}, {}
            for n = 1, 4 do added["Base." .. words[(i + n) % #words + 1]] = n removed["Base." .. words[(i * 3 + n) % #words + 1]] = n end
            Journal.add({ key = "k" .. i, x = i, y = i, z = 0, name = "crate" }, { at = i, since = i - 1, added = added, removed = removed }, i, nil)
        end
        return Journal.entries
    end)
    eq(#Journal.entries, Journal.MOST)
    note("journal", size, Journal.MOST, Journal.MOST .. " entries (changes with 4 items added and 4 removed)")
    within("journal", size)
    Journal.reset()
end)

test("the sightings at their most", function()
    Sightings.reset()
    local size = measure(function()
        for i = 1, Sightings.MOST do Sightings.see({ i * 40, 5, i * 40 + 1, 6, i * 40 + 2, 7 }, i / 10) end
        return Sightings.cells
    end)
    eq(Sightings.count, Sightings.MOST)
    note("sightings", size, Sightings.MOST, Sightings.MOST .. " areas of 32 tiles")
    within("sightings", size)
    Sightings.reset()
end)

test("the ways in at their most", function()
    Access.reset()
    local looks = {}
    for i = 1, Access.MOST do
        local ways = {}
        for w = 1, 6 do ways[w] = { x = i * 11 + w, y = i * 7, z = 0, edge = w % 2 == 0 and "N" or "W", code = w % 3 == 0 and "O" or "C" } end
        looks[i] = { id = (i * 11) .. "," .. (i * 7) .. "," .. (i * 11 + 10) .. "," .. (i * 7 + 10), ways = ways }
    end
    local size = measure(function()
        for i, l in ipairs(looks) do Access.see(l.id, l.ways, i / 10) end
        return Access.byId
    end)
    eq(Access.count, Access.MOST)
    note("access", size, Access.MOST, Access.MOST .. " buildings with six ways each")
    within("access", size)
    Access.reset()
end)

test("the revisit counts at their most", function()
    Revisit.reset()
    local size = measure(function()
        local n = 0
        for g = 1, Revisit.MOST_GROUPS do
            local key = Revisit.groupKey("168/5/0", g % 2 == 0, "room" .. g, g % 700)
            for o = 1, 5 do
                n = n + 1
                Revisit.observe(key, "b" .. n, n * 25, n % 2 == 0, "k" .. n, n)
            end
        end
        return Revisit.groups
    end)
    note("revisit", size, Revisit.MOST_GROUPS, Revisit.MOST_GROUPS .. " groups, " .. Revisit.seenCount .. " counted pairs")
    within("revisit", size)
    Revisit.reset()
end)

-- What the game defines, from its script files (media/scripts/generated: 41 fluids, 97 trait definitions, 25 profession definitions)
-- and PerkFactory.init (42 AddPerk calls: 7 groups with the parent None, which are not kept, and 35 skills). The names are made up, as above.
test("the fluids, traits, professions and skills at the game's size, and at their limit", function()
    math.randomseed(7)
    local function kind(n, make)
        local rows = {}
        for i = 1, n do rows[i] = make(i) end
        return list(rows)
    end
    local function sources(n)
        local fluids, traits, professions, skills = n and n or 41, n and n or 97, n and n or 25, n and n or 35
        return {
            fluid = kind(fluids, function(i) local id, nm = "Fluid" .. i, name(2) return { getFluidTypeString = function() return id end, getDisplayName = function() return nm end } end),
            trait = kind(traits, function(i) local id, nm = "base:" .. name(1) .. i, name(2) return { getType = function() return { toString = function() return id end } end, getLabel = function() return nm end } end),
            profession = kind(professions, function(i) local id, nm = "base:" .. name(1) .. i, name(2) return { getType = function() return { toString = function() return id end } end, getUIName = function() return nm end } end),
            skill = kind(skills, function(i) local id, nm = "Skill" .. i, name(1) return { getId = function() return id end, getName = function() return nm end, getParent = function() return { getId = function() return "Crafting" end } end } end),
        }
    end
    -- A search that matches every one makes the ID list each keeps once it is looked at.
    local function searchedOnce()
        local rows = Search.run("kind:fluid,trait,profession,skill", 0, 0, 1, { now = 0 })
        return rows
    end
    local game = sources()
    -- Once with nothing to find, so that what the search itself sets up the first time is not counted as the definitions'.
    searchedOnce()
    local size = measure(function()
        Defs.load(game)
        searchedOnce()
        return Defs.list
    end)
    local total = Defs.count("fluid") + Defs.count("trait") + Defs.count("profession") + Defs.count("skill")
    eq(total, 41 + 97 + 25 + 35, "the game's own definitions are all kept")
    note("defs (game)", size, total, total .. " definitions of the game's own size (Kahlua, by the costs probed in the game, a table of 3 fields 664 bytes and of 12 fields 1,678: about 1.5 KB for an entry and its ID list, so about " .. string.format("%.0f", total * 1.5) .. " KiB)")
    Defs.reset()
    local limit = sources(Defs.FLAT + Defs.TEXT)
    local sizeMost = measure(function()
        Defs.load(limit)
        searchedOnce()
        return Defs.list
    end)
    total = Defs.count("fluid") + Defs.count("trait") + Defs.count("profession") + Defs.count("skill")
    eq(total, 4 * (Defs.FLAT + Defs.TEXT), "every one of the bound is kept") eq(Defs.failed, 0)
    note("definitions", sizeMost, total, total .. " definitions: Defs.FLAT as tables and Defs.TEXT as text of each kind, a mod adding thousands")
    within("definitions", sizeMost)
    Defs.reset()
end)

test("the fuel statistics of each road class at their limit", function()
    Travel.RoadFuel.reset()
    local size = measure(function()
        for i = 1, Travel.ROAD_CONTEXTS do Travel.RoadFuel.add("Base.Vehicle" .. i .. "|tow:Base.Trailer|heavy", ({ "wide", "main", "ordinary", "narrow" })[i % 4 + 1], 0.001 * i, 1, 1) end
        return Travel.RoadFuel.stats
    end)
    eq(#Travel.RoadFuel.rows(), Travel.ROAD_CONTEXTS)
    note("roadfuel", size, Travel.ROAD_CONTEXTS, Travel.ROAD_CONTEXTS .. " statistics, one per vehicle context and class of road")
    within("roadfuel", size)
    Travel.RoadFuel.reset()
end)

test("everything together: what was measured is within what is declared, and what is declared leaves room", function()
    -- PRD section 14: hot metadata, index and model memory, target 96 MiB, a hard cap of about 128 MiB.
    -- The budgets are in plain Lua 5.1, where a table costs less than in Kahlua; a rule of this
    -- repository is that they add up to no more than half the hard cap, 64 MiB, so that Kahlua
    -- may cost up to about twice as much per table before the cap is reached. Not measured there yet.
    local declared = 0
    for name, kib in pairs(BUDGET) do if name ~= "containers" then declared = declared + kib end end
    measured[#measured + 1] = string.format("%-12s %8.1f MiB  measured, all of the above at its limit at once, in plain Lua 5.1", "total", TOTAL / 1024)
    measured[#measured + 1] = string.format("%-12s %8.1f MiB  declared (the budgets), of the 64 MiB that leaves a factor of two for Kahlua under the PRD's 128 MiB cap", "budget", declared / 1024)
    eq(declared <= 64 * 1024, true, string.format("the budgets add up to %.1f MiB", declared / 1024))
    eq(TOTAL <= declared, true, "measured over declared")
end)

for _, line in ipairs(measured) do io.write("memory: ", line, "\n") end
io.write(string.format("%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
