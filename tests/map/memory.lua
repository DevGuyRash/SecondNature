-- DAT-08: the memory budget for what the mod keeps, measured. Each structure is filled to the size
-- its own limit allows (or, for what the game defines, the size the game has) and what it holds
-- is counted with collectgarbage("count") in plain Lua 5.1, after a full collection before and
-- after, with everything the filling needed (the stand-ins for the game's objects) made first and
-- not counted.
--   lua5.1 tests/map/memory.lua [path to the game's media folder]
--
-- Each structure is also priced by the tables it holds, at the costs the game measured (lab batch 5: see `GAME` below), because
-- plain Lua prices a table at a fraction of what Kahlua does and the PRD's figures are about the game. The plain figures are a floor
-- for the game; the figures in the game's table costs are an estimate (the walk prices the lab's small tables within 15 percent), not a measurement of
-- the game's heap. The sizes of the game's own data are those in the former notes (5,092 items, 10,000 buildings with 86,446 rooms,
-- 117,000 loot entries, 1,405 recipes); the names in this test are made up (random words), so their lengths are a guess, and the
-- streets are the real ones when the game's media folder is given (without it the streets are not measured, and the total is the
-- total of the rest).
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
if T.plain("the memory budget is measured with collectgarbage and reads the game's media folder") == false then return end
T.quietLog()
local failed, passed = 0, 0
local function test(name, fn)
    local ok, why = xpcall(fn, function(e) if type(e) == "table" and e.skip then return e end return debug.traceback(e) end)
    if ok then passed = passed + 1
    elseif type(why) == "table" and why.skip then io.write("SKIP " .. name .. ": " .. why.skip .. "\n")
    else failed = failed + 1 io.write("FAIL " .. name .. "\n     " .. tostring(why) .. "\n") end
end
local function eq(got, want, what)
    if got ~= want then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

local Items = require "SecondNature/Map/Items"
local World = require "SecondNature/Core/World/Buildings"
local Loot = require "SecondNature/Map/Loot"
local Roads = require "SecondNature/Map/Roads"
local Memory = require "SecondNature/Core/World/Memory"
local Journal = require "SecondNature/Map/Journal"
local Sightings = require "SecondNature/Map/Sightings"
local Access = require "SecondNature/Map/Access"
local Revisit = require "SecondNature/Map/Revisit"
local Defs = require "SecondNature/Map/Defs"
local Recipes = require "SecondNature/Map/Recipes"
local Search = require "SecondNature/Map/Search"
local Travel = require "SecondNature/Map/Travel"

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
-- rounded up with room to spare; the former notes (Memory budget) states the same numbers.
local BUDGET = {
    items = 3900,      -- 5,451 item groups by the name players see
    buildings = 8500,  -- 10,000 buildings with 86,446 rooms: boxes, room kinds (as text), the cells they touch
    loot = 7100,       -- 3,554 loot lists of 117,000 entries, kept as text
    roads = 6000,      -- the map's streets and the junction graph
    containers = 4300, -- 2,000 remembered containers (a point on the way to the limit; not added to the total)
    containersMost = 11500, -- Memory.LIMIT, 6,000 of them
    journal = 760,     -- Journal.MOST entries
    sightings = 210,   -- Sightings.MOST areas
    access = 570,      -- Access.MOST buildings with six ways each
    revisit = 680,     -- Revisit.MOST_GROUPS groups and the counted pairs
    definitions = 3000, -- fluids, traits, professions and skills: Defs.FLAT as tables and Defs.TEXT as text of each kind, every table searched once
    roadfuel = 350,    -- Travel.ROAD_CONTEXTS fuel statistics, one per vehicle context and class of road
    recipes = 4400,    -- 1,405 crafting and building recipes with the items they take and make, as text
}
-- The same structures in the game's table costs (MiB, priced below): each guard is what the structure is measured at, to 0.1 MiB, so that none grows
-- unnoticed. They add up to no more than the PRD's 96 MiB, and the total is held to 96 itself (below), so the guards are the target shared out, not
-- a limit to be raised with the measure.
local ROAD_MAP_BYTES = 80 -- additional plain Lua bytes per street for its numeric map index
local GAME_BUDGET = {
    items = 7.1, buildings = 16.1, loot = 9.0, roads = 12.9, containers = 5.3, containersMost = 14.9,
    journal = 1.3, sightings = 0.4, access = 1.0, revisit = 1.0, recipes = 5.0, definitions = 2.8, roadfuel = 0.6,
}
local PRD_TARGET_MIB = 96
local TOTAL = 0
local measured = {}
local function note(name, size, per, what)
    measured[#measured + 1] = string.format("%-12s %8.0f KiB  %s", name, size, what)
    if per then measured[#measured] = measured[#measured] .. string.format(" (%.0f bytes each)", size * 1024 / per) end
end
-- What the same tables cost in the game (Kahlua). Plain Lua prices a table at 40 bytes and 16 for each slot, the game at far more, so the figures above
-- say little of a count of tables and fields. THESE ARE MEASURED, in lab batch 5 (lab/membytes.lua: the JVM heap through Kahlua's collectgarbage("count"),
-- collected twice before and after, 25,000 to 200,000 copies, three runs each, less the holding array's slot): an empty table 115 bytes; an array slot
-- (t[i] = i or true) about 76; a hash field with a constant interned key about 56 with a true value and about 73 with a number (the number is boxed); a hash
-- field with a fresh key string for each copy about 111 (so a fresh key string is about 55 of it); a string 63 bytes and 1 for each character (73 at 10
-- characters, 94 at 30). A table with anything in it costs 150 more than these add up to, for the arrays it allocates at the first entry: the totals the lab
-- measured are, for a table of N true fields, 315 at 1, 503 at 4, 933 at 12 (and 1,154 for 12 numbers), and for an array of N slots 315 at 1, 503 at 4,
-- 1,416 to 1,510 at 16, 4,405 to 5,097 at 64. That is 115 + 150 + 56 N (and 73 N for numbers, 76 N for slots), which the check below prices back within 15 percent.
-- Every string is counted once by value wherever it is a key or a value (the walk below: a field name in the source, a key kept in a record and shared by the
-- maps that hold it); a key string made fresh for each map is not shared, which the figure "with every key string fresh" adds (55 for each field). Functions are
-- not counted (the walk cannot see their size). The earlier fit of lab batch 3's probes (326 a table, 112.67 a field, 60.25 a slot) is replaced: the table was
-- 115, not 326, and the field's 112.67 was a fresh key string and an entry together. These are costs of the game's JVM heap, not of what the game's own tables
-- (which are other kinds of object) cost.
local GAME = { table = 115, alloc = 150, slot = 76, fieldTrue = 56, fieldNumber = 73, string = 63, char = 1, freshKey = 55 }
-- The tables reachable from `roots` (a table or a list of them), counted and priced as the game would: tables, fields set by
-- key, array slots (1..#t), and each distinct string once, by its length. `strings` and `seenTables` carry over to count
-- several structures that share some.
local function priced(root, seenTables, seenStrings)
    seenTables, seenStrings = seenTables or {}, seenStrings or {}
    local r = { tables = 0, fields = 0, numbers = 0, slots = 0, filled = 0, strings = 0, chars = 0 }
    local stack = {}
    local function visit(v)
        local t = type(v)
        if t == "table" then
            -- A stand-in for a Java object of the game (marked by the test): one reference in the field that holds it, not a table.
            local mt = getmetatable(v)
            if mt and mt.java then return end
            if not seenTables[v] then seenTables[v] = true stack[#stack + 1] = v end
        elseif t == "string" and not seenStrings[v] then
            seenStrings[v] = true
            r.strings, r.chars = r.strings + 1, r.chars + #v
        end
    end
    visit(root)
    while #stack > 0 do
        local tb = table.remove(stack)
        local n = #tb
        r.tables, r.slots = r.tables + 1, r.slots + n
        local any = false
        for k, v in pairs(tb) do
            any = true
            if not (type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)) then
                r.fields = r.fields + 1
                if type(v) == "number" then r.numbers = r.numbers + 1 end
            end
            visit(k) visit(v)
        end
        if any then r.filled = r.filled + 1 end
    end
    r.bytes = r.tables * GAME.table + r.filled * GAME.alloc + r.slots * GAME.slot + (r.fields - r.numbers) * GAME.fieldTrue + r.numbers * GAME.fieldNumber
        + r.strings * GAME.string + r.chars * GAME.char
    return r
end
local GAME_TOTAL, GAME_HIGH = 0, 0
-- The tables the game counted under each module in lab batch 3 (single player, 1,503 containers remembered), for the structures this
-- fixture must be the shape of: what is counted here is within 15 percent of them. (Not the buildings, whose rooms are text now, nor the
-- recipes, which kept six tables each that they no longer do.)
local GAME_TABLES = { roads = 22400, items = 11586, loot = 7429 }
local function within(name, size, keep)
    if size > BUDGET[name] then error(string.format("%s holds %.0f KiB, over its budget of %d KiB", name, size, BUDGET[name]), 2) end
    if name ~= "containers" then TOTAL = TOTAL + size end
    local r = priced(keep)
    local mib = r.bytes / 1048576
    local counted = GAME_TABLES[name]
    if counted and math.abs(r.tables - counted) > counted * 0.15 then
        error(string.format("%s holds %d tables, where the game counted %d: the fixture is not the shape of the game's", name, r.tables, counted), 2)
    end
    measured[#measured + 1] = string.format("%-12s %8.1f MiB  in the game's table costs (budget %.2f): %d tables, %d fields, %d slots, %d strings", name, mib, GAME_BUDGET[name], r.tables, r.fields, r.slots, r.strings)
    if mib > GAME_BUDGET[name] then error(string.format("%s costs %.2f MiB in the game's table costs, over its budget of %.2f MiB", name, mib, GAME_BUDGET[name]), 2) end
    if name ~= "containers" then
        GAME_TOTAL = GAME_TOTAL + mib
        -- The other end: every field's key string made fresh for it, none shared (GAME.freshKey more for each).
        GAME_HIGH = GAME_HIGH + mib + r.fields * GAME.freshKey / 1048576
    end
end

local JAVA = { java = true }
local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end

-- A check that the walk prices what lab batch 5 measured, within 15 percent (the model is 115 + 150 + 56 per true field, 73 per number, 76 per slot; the lab's
-- totals for the small tables are in the comment above). It says the walk counts what it should (fields by the type of their value, slots, strings once, a
-- stand-in for a Java object as none), not that the costs hold for tables of other shapes. No structure of the mod is in it.
test("the game's table costs: the walk prices what lab batch 5 measured, within 15 percent", function()
    local function within15(got, want, what)
        if math.abs(got - want) > want * 0.15 then error(what .. ": priced " .. got .. ", measured " .. want, 2) end
    end
    -- The keys are strings the walk prices apart (63 and a byte a character each, once): the probes' keys were constant interned ones.
    local function alone(r) return r.bytes - r.strings * GAME.string - r.chars * GAME.char end
    eq(alone(priced({})), 115, "an empty table")
    within15(alone(priced({ a = true })), 315, "a table of 1 true field")
    within15(alone(priced({ a = true, b = true, c = true, d = true })), 503, "a table of 4 true fields")
    local twelve, numbers = {}, {}
    for i = 1, 12 do twelve["f" .. i] = true numbers["f" .. i] = i end
    within15(alone(priced(twelve)), 933, "a table of 12 true fields")
    within15(alone(priced(numbers)), 1154, "a table of 12 numbers")
    for _, case in ipairs({ { 1, 315 }, { 4, 503 }, { 16, 1463 }, { 64, 4750 } }) do
        local array = {}
        for i = 1, case[1] do array[i] = i end
        within15(priced(array).bytes, case[2], "an array of " .. case[1] .. " slots")
    end
    eq(priced({ string.rep("x", 10) }).bytes - priced({ true }).bytes + 0 >= 0, true)
    local function text(n) return priced({ string.rep("x", n) }) end
    eq(text(10).strings * GAME.string + text(10).chars, 73, "a string of 10 characters") eq(text(30).strings * GAME.string + text(30).chars, 93, "30 characters (94 measured)")
    -- A Java object of the game (a stand-in with the mark) is no table; a shared table or string is counted once.
    eq(priced({ setmetatable({ 1, 2, 3 }, JAVA) }).tables, 1)
    local shared = { 1 }
    eq(priced({ shared, shared, { shared } }).tables, 3)
    eq(priced({ "abc", "abc", { "abc" } }).strings, 1)
end)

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
    for i = 1, 5451 do
        local display, full, category = name(3), "Base." .. name(1) .. i, "Cat" .. math.random(30)
        rows[i] = setmetatable({ getDisplayName = function() return display end, getFullName = function() return full end, getDisplayCategory = function() return category end,
            getObsolete = function() return false end, isHidden = function() return false end,
            getTags = function() return { toArray = function() return {} end } end }, JAVA)
    end
    local scripts = list(rows)
    local size, keep = measure(function()
        local step = Items.builder(scripts)
        while not step() do end
        -- A search reads the joined blocks; every one is built once asked for.
        for b = 1, math.ceil(#Items.groups / Items.BLOCK) do Items.block(b) end
        return Items
    end)
    note("items", size, #Items.groups, #Items.groups .. " names (item groups) with their joined search blocks")
    within("items", size, keep)
end)

test("the buildings and rooms at the game's size", function()
    math.randomseed(2)
    local kinds = { "bedroom", "kitchen", "bathroom", "livingroom", "garage", "storage", "office", "hall", "laundry", "closet", "porch", "attic" }
    local rows = {}
    for i = 1, 10000 do
        local rooms, n = {}, 1 + math.floor(math.random() * 16)
        for r = 1, n do local kind = kinds[math.random(#kinds)] rooms[r] = { getName = function() return kind end, getZ = function() return 0 end } end
        -- 45 tiles apart: about five to a cell of 100 by 100 tiles (World.CELL), as the game's own count of 21,837 tables for the
        -- buildings (lab batch 3: 9,784 of them, a table each and one for the rooms, so about 2,200 lists of cells and kinds) implies.
        local x, y = (i % 100) * 45, math.floor(i / 100) * 45
        rows[i] = { getRooms = function() return list(rooms) end, getX = function() return x end, getY = function() return y end, getX2 = function() return x + 12 end, getY2 = function() return y + 12 end }
    end
    local defs = list(rows)
    local size, keep = measure(function()
        local step = World.builder(defs)
        while not step() do end
        return World
    end)
    note("buildings", size, #World.buildings, #World.buildings .. " buildings, about 86,000 rooms of " .. #kinds .. " kinds (made up)")
    within("buildings", size, keep)
end)

test("the loot index at the game's size", function()
    math.randomseed(3)
    -- The game's own counts (the log of lab batch 3): 3,554 lists of loot (a kind of container in a kind of room) over 4,539 items, and about
    -- 117,000 entries (33 an entry) among them.
    local suburbs = {}
    local items = {}
    for i = 1, 4539 do items[i] = "Item" .. i end
    local entries, lists = 0, 0
    for room = 1, 78 do
        local containers = {}
        for c = 1, 46 do
            if lists < 3554 then
                lists = lists + 1
                local list = {}
                for k = 1, 33 do list[#list + 1] = items[math.random(#items)] list[#list + 1] = math.random(1, 40) entries = entries + 1 end
                containers["container" .. c] = { rolls = 2, items = list }
            end
        end
        suburbs["room" .. room] = containers
    end
    local env = { suburbs = suburbs, modifier = function() return 1 end }
    local size, keep = measure(function()
        local step = Loot.builder(env)
        while not step() do end
        return Loot
    end)
    note("loot", size, entries, entries .. " entries (items in a container's list)")
    within("loot", size, keep)
end)

test("the crafting and building recipes at the game's size", function()
    math.randomseed(6)
    ResourceType = ResourceType or { Item = "item", Fluid = "fluid", Energy = "energy" }
    require("SecondNature/Map/Recipes").env = { resourceKind = function(rt)
        if rt == ResourceType.Item then return "item" end
        if rt == ResourceType.Fluid then return "fluid" end
    end }
    local things = {}
    for i = 1, 1500 do
        local full, display = "Base." .. name(1) .. i, name(2)
        things[i] = setmetatable({ getFullName = function() return full end, getDisplayName = function() return display end }, JAVA)
    end
    local function some(n)
        local picked = {}
        for k = 1, n do picked[k] = things[math.random(#things)] end
        return list(picked)
    end
    -- 1,405 recipes (lab batch 3); each takes three things, from a handful of items to a whole kind of them ("any food"), and makes one or two.
    local rows = {}
    for i = 1, 1405 do
        local inputs, outputs = {}, {}
        for k = 1, 3 do
            local n = math.random(1, 4) == 1 and math.random(40, 120) or math.random(1, 8)
            inputs[k] = { getResourceType = function() return ResourceType.Item end, isAcceptsAnyItem = function() return false end, getPossibleInputItems = function() return some(n) end }
        end
        for k = 1, math.random(1, 2) do outputs[k] = { getResourceType = function() return ResourceType.Item end, getPossibleResultItems = function() return some(math.random(1, 3)) end } end
        local key, title, category = "Recipe" .. i, name(3), "Cat" .. math.random(20)
        rows[i] = setmetatable({ getName = function() return key end, getTranslationName = function() return title end, getCategory = function() return category end, getModID = function() return "Base" end,
            getInputs = function() return list(inputs) end, getOutputs = function() return list(outputs) end }, JAVA)
    end
    local craft = list(rows)
    local size, keep = measure(function()
        local step = Recipes.builder(craft, nil)
        while not step() do end
        -- Searched, as they are in play: whatever a search keeps on each recipe is then in what is counted (it was six tables a recipe: lab batch
        -- 3 counted 10,506 tables for 1,405 recipes, 7.5 a recipe).
        local job = Search.job("kind:recipe", 0, 0, 20, { now = 0 })
        while not job.step() do end
        return Recipes
    end)
    eq(#Recipes.list, 1405)
    note("recipes", size, #Recipes.list, #Recipes.list .. " recipes taking three things and making one or two (made up)")
    within("recipes", size, keep)
end)

test("the per-street map index has a bounded cost, with names shared", function()
    -- Build actual streets without provenance before measuring the new numeric field.
    local raw = {}
    for i = 1, 2000 do raw[i] = { name = "Road", width = 6, pts = { i * 100, 0, i * 100, 10 } } end
    Roads.build(raw)
    local streets = Roads.streets
    local before = priced(streets).bytes
    local size = measure(function()
        for _, street in ipairs(streets) do street.map = 1 end
        return streets
    end)
    local per = size * 1024 / #streets
    local estimate = (priced(streets).bytes - before) / #streets
    -- The estimate's independent answer is GAME.fieldNumber, 73 bytes per numeric field;
    -- the one new key string is shared across the 2,000 streets, not one per street.
    eq(math.abs(estimate - 73) < 0.1, true)
    eq(per <= ROAD_MAP_BYTES, true, "per-street map index budget: " .. per .. " bytes")
    measured[#measured + 1] = string.format("road map     %.2f bytes/street added in Lua 5.1 (budget %d); %.2f estimated at lab table costs, not a JVM measurement; shared names apart", per, ROAD_MAP_BYTES, estimate)
    Roads.build({})
end)

local streetsMeasured = false
test("the streets of the real map, when the game's media folder is given", function()
    local f = media and io.open(media .. "/maps/Muldraugh, KY/streets.xml")
    if not f then
        measured[#measured + 1] = string.format("%-12s %8s      not measured: needs the game's media folder (a made-up grid is not the map)", "roads", "-")
        error({ skip = "no game media folder given (not measured; the total is without the streets)" }, 0)
    end
    local text, raw = f:read("*a"), { maps = { "Muldraugh, KY" } }
    f:close()
    for n, w, body in text:gmatch('<street name="(.-)" width="(%d+)">(.-)</street>') do
        local p = {}
        for x, y in body:gmatch('x="([%d%.]+)" y="([%d%.]+)"') do p[#p + 1] = tonumber(x) p[#p + 1] = tonumber(y) end
        raw[#raw + 1] = { name = n, width = tonumber(w), pts = p, map = 1 }
    end
    local size, keep = measure(function()
        Roads.build(raw)
        return Roads
    end)
    streetsMeasured = true
    note("roads", size, #Roads.edges, #raw .. " streets of Muldraugh, KY, " .. #Roads.edges .. " stretches")
    within("roads", size, keep)
end)

-- What the mod keeps -------------------------------------------------------------------------
-- A container with the number of kinds of item a loot window shows.
local function container(i, at)
    local c, k = math.floor(i / 25), i % 25
    local items = {}
    for n = 1, 12 do items["Base." .. words[(i * 7 + n * 13) % #words + 1]] = math.random(1, 9) end
    local record = { key = "k" .. i, x = (c % 40) * 300 + k * 10, y = math.floor(c / 40) * 300 + 5, z = 0, type = "crate", building = "b" .. math.floor(i / 6), room = "kitchen", rid = "r" .. i, items = items,
        count = 40, at = at or i / 3, name = nil, looted = false }
    -- Food that rots into something else (Watch.describe: a table of type to type), in one container in four.
    if i % 4 == 1 then
        record.becomes = {}
        for n = 1, 4 do record.becomes["Base." .. words[(i * 5 + n * 11) % #words + 1]] = "Base." .. words[(i * 3 + n * 17) % #words + 1] end
    end
    return record
end
-- A second look at a container in four, with something added and taken: the change the record keeps (an assumption about how many are looked at
-- twice and found different; the game's count of tables under the memory, 4,321 for 1,503 containers against 2 a container and the lists
-- by item, is about one container in ten with one).
local function again(i)
    local record = container(i, i / 3 + 20)
    local items = record.items
    local added, removed = 0, 0
    for item in pairs(items) do
        if removed < 3 then items[item] = nil removed = removed + 1 end
    end
    items["Base." .. words[(i * 29) % #words + 1]] = 2
    items["Base." .. words[(i * 31) % #words + 1]] = 1
    return record
end
test("the container memory, 2,000 remembered and at its limit", function()
    math.randomseed(4)
    for _, n in ipairs({ 2000, Memory.LIMIT }) do
        Memory.reset()
        -- The records are made inside the count: Memory keeps the very tables it is given.
        local size, keep = measure(function()
            for i = 0, n - 1 do Memory.observe(container(i), true) end
            -- One in four looked at again after something was taken (3 kinds of item) and put there (2): each keeps its change.
            for i = 0, n - 1, 4 do Memory.observe(again(i), true) end
            return Memory
        end)
        note(n == 2000 and "containers" or "containers max", size, n, n .. " containers of 12 kinds of item each, with the by-item and by-building indexes")
        within(n == 2000 and "containers" or "containersMost", size, keep)
        eq(Memory.total, n)
    end
    Memory.reset()
end)

test("the journal at its most", function()
    Journal.reset()
    local size, keep = measure(function()
        for i = 1, Journal.MOST do
            local added, removed = {}, {}
            for n = 1, 4 do added["Base." .. words[(i + n) % #words + 1]] = n removed["Base." .. words[(i * 3 + n) % #words + 1]] = n end
            Journal.add({ key = "k" .. i, x = i, y = i, z = 0, name = "crate" }, { at = i, since = i - 1, added = added, removed = removed }, i, nil)
        end
        return Journal
    end)
    eq(#Journal.entries, Journal.MOST)
    note("journal", size, Journal.MOST, Journal.MOST .. " entries (changes with 4 items added and 4 removed)")
    within("journal", size, keep)
    Journal.reset()
end)

test("the sightings at their most", function()
    Sightings.reset()
    local size, keep = measure(function()
        for i = 1, Sightings.MOST do Sightings.see({ i * 40, 5, i * 40 + 1, 6, i * 40 + 2, 7 }, i / 10) end
        return Sightings
    end)
    eq(Sightings.count, Sightings.MOST)
    note("sightings", size, Sightings.MOST, Sightings.MOST .. " areas of 32 tiles")
    within("sightings", size, keep)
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
    local size, keep = measure(function()
        for i, l in ipairs(looks) do Access.see(l.id, l.ways, i / 10) end
        return Access
    end)
    eq(Access.count, Access.MOST)
    note("access", size, Access.MOST, Access.MOST .. " buildings with six ways each")
    within("access", size, keep)
    Access.reset()
end)

test("the revisit counts at their most", function()
    Revisit.reset()
    local size, keep = measure(function()
        local n = 0
        for g = 1, Revisit.MOST_GROUPS do
            local key = Revisit.groupKey("168/5/0", g % 2 == 0, "room" .. g, g % 700)
            for o = 1, 5 do
                n = n + 1
                Revisit.observe(key, "b" .. n, n * 25, n % 2 == 0, "k" .. n, n)
            end
        end
        return Revisit
    end)
    note("revisit", size, Revisit.MOST_GROUPS, Revisit.MOST_GROUPS .. " groups, " .. Revisit.seenCount .. " counted pairs")
    within("revisit", size, keep)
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
    note("defs (game)", size, total, total .. " definitions of the game's own size (Kahlua: about 1.5 KB for an entry and its ID list, a figure read from lab batch 3's probes of a table of 3 fields at 664 bytes and of 12 fields at 1,678, which lab batch 5's costs replaced everywhere else and which was not worked out again, so about " .. string.format("%.0f", total * 1.5) .. " KiB)")
    Defs.reset()
    local limit = sources(Defs.FLAT + Defs.TEXT)
    local sizeMost, keepMost = measure(function()
        Defs.load(limit)
        searchedOnce()
        return Defs
    end)
    total = Defs.count("fluid") + Defs.count("trait") + Defs.count("profession") + Defs.count("skill")
    eq(total, 4 * (Defs.FLAT + Defs.TEXT), "every one of the bound is kept") eq(Defs.failed, 0)
    note("definitions", sizeMost, total, total .. " definitions: Defs.FLAT as tables and Defs.TEXT as text of each kind, a mod adding thousands")
    within("definitions", sizeMost, keepMost)
    Defs.reset()
end)

test("the fuel statistics of each road class at their limit", function()
    Travel.RoadFuel.reset()
    local size, keep = measure(function()
        for i = 1, Travel.ROAD_CONTEXTS do Travel.RoadFuel.add("Base.Vehicle" .. i .. "|tow:Base.Trailer|heavy", ({ "wide", "main", "ordinary", "narrow" })[i % 4 + 1], 0.001 * i, 1, 1) end
        return Travel.RoadFuel.stats
    end)
    eq(#Travel.RoadFuel.rows(), Travel.ROAD_CONTEXTS)
    note("roadfuel", size, Travel.ROAD_CONTEXTS, Travel.ROAD_CONTEXTS .. " statistics, one per vehicle context and class of road")
    within("roadfuel", size, keep)
    Travel.RoadFuel.reset()
end)

test("everything together: what was measured is within what is declared, and what is declared leaves room", function()
    -- Without the streets the total is not the whole: it is not asked whether it is under the target, and it is not said to have passed.
    if not streetsMeasured then error({ skip = "the streets were not measured (no game media folder given), so the total is not the whole" }, 0) end
    -- PRD section 14: hot metadata, index and model memory, target 96 MiB, a hard cap of about 128 MiB.
    -- In plain Lua 5.1 the budgets add up to no more than half the hard cap, 64 MiB (a floor for the game, whose tables cost
    -- several times as much); in the game's table costs, which are what the PRD's figures are about, to no more than 96 MiB.
    local declared, gameDeclared = 0, 0
    for name, kib in pairs(BUDGET) do if name ~= "containers" then declared = declared + kib end end
    for name, mib in pairs(GAME_BUDGET) do if name ~= "containers" then gameDeclared = gameDeclared + mib end end
    measured[#measured + 1] = string.format("%-12s %8.1f MiB  measured, all of the above at its limit at once, in plain Lua 5.1", "total", TOTAL / 1024)
    measured[#measured + 1] = string.format("%-12s %8.1f MiB  declared (the budgets), of the 64 MiB that is half the PRD's 128 MiB cap", "budget", declared / 1024)
    measured[#measured + 1] = string.format("%-12s %8.1f MiB  in the game's table costs, all of the above at its limit at once, against the PRD's %d MiB target", "game total", GAME_TOTAL, PRD_TARGET_MIB)
    measured[#measured + 1] = string.format("%-12s %8.1f MiB  declared in the game's table costs (the budgets)", "game budget", gameDeclared)
    eq(declared <= 64 * 1024, true, string.format("the budgets add up to %.1f MiB", declared / 1024))
    eq(TOTAL <= declared, true, "measured over declared")
    -- The target: the whole at its limits, in the game's table costs, against the PRD's 96 MiB (the hard cap is about 128).
    eq(gameDeclared <= PRD_TARGET_MIB, true, string.format("the guards add up to %.1f MiB, over the PRD's %d MiB", gameDeclared, PRD_TARGET_MIB))
    eq(GAME_TOTAL <= gameDeclared, true, string.format("measured %.1f MiB in the game's table costs, over the %.1f MiB declared", GAME_TOTAL, gameDeclared))
    eq(GAME_TOTAL <= PRD_TARGET_MIB, true, string.format("measured %.1f MiB in the game's table costs, over the PRD's %d MiB target", GAME_TOTAL, PRD_TARGET_MIB))
    measured[#measured + 1] = string.format("%-12s %8.1f MiB  with every key string fresh, none shared: %s the PRD's %d MiB", "game, high", GAME_HIGH, GAME_HIGH > PRD_TARGET_MIB and "OVER" or "under", PRD_TARGET_MIB)
    if streetsMeasured then
        measured[#measured + 1] = string.format("%-12s %8.1f MiB  under the PRD's %d MiB target, at lab batch 5's measured costs", "to target", PRD_TARGET_MIB - GAME_TOTAL, PRD_TARGET_MIB)
    end
end)

for _, line in ipairs(measured) do io.write("memory: ", line, "\n") end
T.passed, T.failed = passed, failed
T.finish()
