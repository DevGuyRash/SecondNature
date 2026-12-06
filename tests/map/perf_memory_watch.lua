-- The look at an open container, made cheaper (the optimization pass over Watch and Memory's item index; a tidy in steps,
-- the survey in steps, the parts of a save, a memo of squares and the action log's guard skipped were tried and left out after
-- review). Each is exercised the way it is used and against answers worked out by hand from the crate below, never from the
-- output of the code under test; the call counts are what the old code made for the same crate, in the notes of each test.
--   lua5.1 tests/map/perf_memory_watch.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
local Log = require "SecondNature/Core/Runtime/Log"
local log = T.quietLog()

-- The game's files, in memory.
local game = T.installGame()
local hour = 100
function getGameTime() return { getWorldAgeHours = function() return hour end } end
function instanceof(o, cls)
    if type(o) == "table" then return o.classes ~= nil and o.classes[cls] == true end
    if type(o) == "userdata" then
        local c = getmetatable(o).classes
        return c ~= nil and c[cls] == true
    end
    return false
end

local Memory = require "SecondNature/Core/World/Memory"
local Watch = require "SecondNature/Map/Watch"

-- The look at an open container ----------------------------------------------------------------------------------------
local calls, byName = 0, {}
local function java(methods)
    local o = {}
    for k, f in pairs(methods) do o[k] = function(...) calls = calls + 1 byName[k] = (byName[k] or 0) + 1 return f(...) end end
    o.classes = methods.classes
    return o
end
local function crate(kinds, per)
    local rows = {}
    for t = 1, kinds do for _ = 1, (type(per) == "function" and per(t) or per) do rows[#rows + 1] = java({ getFullType = function() return "Base.Thing" .. t end, classes = {} }) end end
    local items = java({ size = function() return #rows end, get = function(_, i) return rows[i + 1] end })
    local parentObject, container, square
    local sqObjects
    local theCrate = { classes = {} }
    sqObjects = java({ size = function() return 1 end, get = function() return theCrate end })
    square = java({ getX = function() return 10 end, getY = function() return 10 end, getZ = function() return 0 end, getObjects = function() return sqObjects end,
        getRoom = function() return nil end, getBuilding = function() return nil end, isOutside = function() return true end, getZone = function() return nil end })
    parentObject = java({ getSquare = function() return square end, getSprite = function() return nil end, getObjectName = function() return "Crate" end, getObjectIndex = function() return 0 end, classes = {} })
    container = java({ getParent = function() return parentObject end, getType = function() return "crate" end, getContainingItem = function() return nil end, getVehiclePart = function() return nil end,
        getItems = function() return items end, getCustomName = function() return nil end, isHasBeenLooted = function() return false end, getContentsWeight = function() return 12.5 end,
        getCapacity = function() return 50 end, isExplored = function() return true end, getSourceGrid = function() return square end })
    theCrate.getContainerCount = function() return 1 end
    theCrate.getContainerByIndex = function() return container end
    parentObject.getContainerIndex = function() return 0 end
    parentObject.getSpriteName = function() return "furn_crate" end
    return container, rows, function(newRows) rows = newRows end
end
-- What the look writes to the module's log, which the core keeps in memory: the lines after a marker. (The core lets a name
-- write only so many lines in a stretch of time: the clock is moved on for each look.)
local marks = 0
local function look(container, why, fresh)
    game.now = game.now + 100000
    marks = marks + 1
    log:event("mark", { n = marks })
    calls, byName = 0, {}
    Watch.see(container, why, fresh)
    local out, seen = {}, false
    for _, line in ipairs(log:recent(1000)) do
        if seen then out[#out + 1] = line end
        if line:find(" mark n=" .. marks, 1, true) then seen = true end
    end
    return out
end
local function lineOf(out, name)
    for _, l in ipairs(out) do if l:find(" " .. name .. " ", 1, true) then return l end end
    return nil
end
local function has(line, part) return line ~= nil and line:find(part, 1, true) ~= nil end
test("a fresh look at a crate of 200 items reads its list once, and the line it writes says what the crate holds", function()
    hour = 100 Memory.reset() log:setLevel("detailed")
    local container = crate(20, 10)
    local out = look(container, "opened", true)
    -- 200 items: a get and a getFullType each. The old code read the list again for the line: 847 calls in all.
    eq(byName.getFullType, 200) eq(byName.get, 201, "each item, and the object on the square (Memory.keyOf)")
    assert(calls < 500, "calls: " .. calls)
    local line = lineOf(out, "D seen")
    assert(line, "the line")
    -- From the crate as made above: a crate at (10,10,0), 12.5 kg of 50, 200 items of 20 kinds of ten. The line gives twelve kinds,
    -- the most of a kind first and ties by name (the text order: Thing1, Thing10 to Thing19, Thing2), and says there are more.
    local kinds = { "Base.Thing1x10" }
    for t = 10, 19 do kinds[#kinds + 1] = "Base.Thing" .. t .. "x10" end
    kinds[#kinds + 1] = "Base.Thing2x10"
    kinds[#kinds + 1] = "+more"
    assert(has(line, "container={crate@10,10,0 load=12.5/50 items=200 [" .. table.concat(kinds, ", ") .. "]}"), line)
    assert(has(line, "fresh=true") and has(line, "key=world:10:10:0:#0:furn_crate:0:crate") and has(line, "why=opened"), line)
end)
test("a look that no line will be written for builds no snapshot, and one that finds a change writes it all the same", function()
    hour = 100 Memory.reset() log:setLevel("normal")
    local container, rows, setRows = crate(20, 10)
    local out = look(container, "opened", true)
    eq(#out, 0) eq(byName.getContentsWeight, nil, "no snapshot for a debug line that is not written") eq(byName.getFullType, 200)
    -- Seen again with one item more: a change is an event line, written whatever the detail.
    local more = {}
    for i, r in ipairs(rows) do more[i] = r end
    more[#more + 1] = java({ getFullType = function() return "Base.Extra" end, classes = {} })
    setRows(more)
    hour = 101
    out = look(container, "opened", true)
    local line = lineOf(out, "I seen")
    assert(line, "the line of the change")
    assert(has(line, "items=201") and has(line, "Base.Extra"), line)
    eq(byName.getFullType, 201, "the list was read once for the look and the line")
    log:setLevel("detailed")
end)
test("an open crate looked at again unchanged reads its list once, says nothing, and moves its time and its newest look on", function()
    hour = 100 Memory.reset() log:setLevel("detailed")
    local container = crate(20, 10)
    look(container, "opened", true)
    hour = 102
    local out = look(container, "still open", false)
    eq(byName.getFullType, 200) eq(#out, 0) eq(byName.getContentsWeight, nil)
    local record = Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10)
    eq(record.at, 102) eq(record.first, 100)
    local count, newest = Memory.seenOf("Base.Thing1")
    eq(count, 10) eq(newest, 102)
end)
test("an item put in place of another, the same number of items, is a change of the record at the next look", function()
    hour = 100 Memory.reset() log:setLevel("detailed")
    local container, rows, setRows = crate(20, 10)
    look(container, "opened", true)
    local swapped = {}
    for i, r in ipairs(rows) do swapped[i] = r end
    swapped[1] = java({ getFullType = function() return "Base.Other" end, classes = {} })
    setRows(swapped)
    hour = 103
    look(container, "still open", false)
    local record = Memory.find("world:10:10:0:#0:furn_crate:0:crate", 10, 10)
    eq(Memory.countOf(record, "Base.Other"), 1) eq(Memory.countOf(record, "Base.Thing1"), 9) eq(record.count, 200)
    local one = Memory.seenOf("Base.Other")
    eq(one, 1) eq((Memory.seenOf("Base.Thing1")), 9)
end)
test("the line for a crate of many kinds names the most of a kind first, ties by name, twelve at most, and says there are more", function()
    hour = 100 Memory.reset() log:setLevel("detailed")
    -- 35 kinds: five of nine each (the first five by name are not those: the kinds 31 to 35), thirty of one.
    local container = crate(35, function(t) return t >= 31 and 9 or 1 end)
    local line = lineOf(look(container, "opened", true), "D seen")
    assert(line, "the line")
    -- Five of nine (Thing31 to Thing35, by name), then seven of one by name: Thing1, Thing10 to Thing15 (text order), and more.
    assert(has(line, "items=" .. (5 * 9 + 30) .. " [Base.Thing31x9, Base.Thing32x9, Base.Thing33x9, Base.Thing34x9, Base.Thing35x9, Base.Thing1, Base.Thing10, "
        .. "Base.Thing11, Base.Thing12, Base.Thing13, Base.Thing14, Base.Thing15, +more]}"), line)
end)
test("taking a record's items out of the index uses the count already read of the record itself, not a search for it", function()
    Memory.reset()
    local items = {}
    for t = 1, 100 do items["Base.Thing" .. t] = t end
    Memory.observe({ key = "k", x = 1, y = 1, z = 0, type = "crate", items = items, count = 5050, at = 1 }, true)
    local real, n = Memory.countOf, 0
    Memory.countOf = function(...) n = n + 1 return real(...) end
    local copyOfItems = {}
    for k, v in pairs(items) do copyOfItems[k] = v end
    Memory.observe({ key = "k", x = 1, y = 1, z = 0, type = "crate", items = copyOfItems, count = 5050, at = 2 }, false)
    Memory.countOf = real
    eq(n, 0, "the old: one search a kind, 100")
    local total = 0
    for t = 1, 100 do total = total + (Memory.seenOf("Base.Thing" .. t)) end
    eq(total, 5050) eq((Memory.seenOf("Base.Thing40")), 40)
    -- Taking it out and setting it aside still leaves the right totals.
    Memory.setFlag(Memory.find("k", 1, 1), "ignored", true)
    eq((Memory.seenOf("Base.Thing40")), 0)
end)

T.finish()
