-- The look at an open container, made cheaper (the optimization pass over Watch, Snap and Memory's item index; a tidy in steps,
-- the survey in steps, the parts of a save, a memo of squares and the action log's guard skipped were tried and left out after
-- review). Each is exercised the way it is used and against answers worked out by hand from the crate below, never from the
-- output of the code under test; the call counts are what the old code made for the same crate, in the notes of each test.
--   lua5.1 tests/run.lua [path to the game's media folder] perf_memory_watch
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq
local Log = T.quietLog()

-- The game's files, in memory.
local disk = {}
T.installGame({ files = function() return disk end })
function getFileWriter(path)
    disk[path] = ""
    return { write = function(_, text) disk[path] = disk[path] .. text end, close = function() end }
end
function getFileReader(path)
    local text = disk[path]
    if not text then return nil end
    local lines, i = {}, 0
    -- (A file with nothing in it has no lines: a reader gives nil at once.)
    if text ~= "" then for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end end
    return { readLine = function() i = i + 1 return lines[i] end, close = function() end }
end
function getWorld() return { getGameMode = function() return "Sandbox" end, getWorld = function() return "Test" end } end
local hour = 100
function getGameTime() return { getWorldAgeHours = function() return hour end } end
function getTimestampMs() return 0 end
function getPlayer() return nil end
function instanceof(o, cls)
    if type(o) == "table" then return o.classes ~= nil and o.classes[cls] == true end
    if type(o) == "userdata" then
        local c = getmetatable(o).classes
        return c ~= nil and c[cls] == true
    end
    return false
end

local Store = require "KnoxAtlas/Store"
local Memory = require "KnoxAtlas/Memory"
local Json = require "KnoxAtlas/Json"
local Snap = require "KnoxAtlas/Snap"
local Watch = require "KnoxAtlas/Watch"



local function lines() local out = {} Log.sink = function(t) out[#out + 1] = t end return out end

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
    for t = 1, kinds do for _ = 1, per do rows[#rows + 1] = java({ getFullType = function() return "Base.Thing" .. t end, classes = {} }) end end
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
    return container, rows, function(newRows) rows = newRows end
end
local function look(container, why, fresh)
    calls, byName = 0, {}
    local out = lines()
    Watch.see(container, why, fresh)
    return out
end
local function lineOf(out, ev) for _, l in ipairs(out) do local row = Json.decode(l) if row.ev == ev then return row end end return nil end
test("a fresh look at a crate of 200 items reads its list once, and the line it writes is the line it always wrote", function()
    hour = 100 Memory.reset() Log.detailed = true
    local container = crate(20, 10)
    local out = look(container, "opened", true)
    -- 200 items: a get and a getFullType each. The old code read the list again for the line: 847 calls in all.
    eq(byName.getFullType, 200) eq(byName.get, 201, "each item, and the object on the square (Watch.key)")
    assert(calls < 500, "calls: " .. calls)
    local row = lineOf(out, "seen")
    assert(row, "the line")
    -- All fields from the fixture: 20 types of ten items, one crate on (10,10,0), no room or building.
    local want = { type = "crate", items = 200, kinds = 20, kg = 12.5, capacity = 50, explored = true, looted = false,
        parent = { class = "Crate", index = 0 }, square = { x = 10, y = 10, z = 0, outside = true },
        contents = { ["Base.Thing1"] = 10, ["Base.Thing2"] = 10, ["Base.Thing3"] = 10, ["Base.Thing4"] = 10,
            ["Base.Thing5"] = 10, ["Base.Thing6"] = 10, ["Base.Thing7"] = 10, ["Base.Thing8"] = 10,
            ["Base.Thing9"] = 10, ["Base.Thing10"] = 10, ["Base.Thing11"] = 10, ["Base.Thing12"] = 10,
            ["Base.Thing13"] = 10, ["Base.Thing14"] = 10, ["Base.Thing15"] = 10, ["Base.Thing16"] = 10,
            ["Base.Thing17"] = 10, ["Base.Thing18"] = 10, ["Base.Thing19"] = 10, ["Base.Thing20"] = 10 } }
    eq(Json.encode(row.container), Json.encode(want), "the complete snapshot")
    -- And field by field, from the crate as made above (not from the code that writes the line).
    eq(row.container.type, "crate") eq(row.container.capacity, 50) eq(row.container.kg, 12.5) eq(row.container.explored, true)
    eq(row.container.looted, false) eq(row.container.square.x, 10) eq(row.container.square.y, 10) eq(row.container.square.outside, true)
end)
test("a look that no line will be written for builds no snapshot, and one that finds a change writes it all the same", function()
    hour = 100 Memory.reset() Log.detailed = false
    local container, rows, setRows = crate(20, 10)
    local out = look(container, "opened", true)
    eq(#out, 0) eq(byName.getContentsWeight, nil, "no snapshot for a debug line that is not written") eq(byName.getFullType, 200)
    -- Seen again with one item more: a change is an info line, written whatever the detail.
    local more = {}
    for i, r in ipairs(rows) do more[i] = r end
    more[#more + 1] = java({ getFullType = function() return "Base.Extra" end, classes = {} })
    setRows(more)
    hour = 101
    out = look(container, "opened", true)
    local row = lineOf(out, "seen")
    assert(row and row.lv == "I", "the line of the change")
    eq(row.container.items, 201) eq(row.container.contents["Base.Extra"], 1) eq(byName.getFullType, 201)
    Log.detailed = true
end)
test("an open crate looked at again unchanged reads its list once, says nothing, and moves its time and its newest look on", function()
    hour = 100 Memory.reset() Log.detailed = true
    local container = crate(20, 10)
    look(container, "opened", true)
    hour = 102
    local out = look(container, "still open", false)
    eq(byName.getFullType, 200) eq(#out, 0) eq(byName.getContentsWeight, nil)
    local record = Memory.find("10,10,0:crate:0", 10, 10)
    eq(record.at, 102) eq(record.first, 100)
    local count, newest = Memory.seenOf("Base.Thing1")
    eq(count, 10) eq(newest, 102)
end)
test("an item put in place of another, the same number of items, is a change of the record at the next look", function()
    hour = 100 Memory.reset() Log.detailed = true
    local container, rows, setRows = crate(20, 10)
    look(container, "opened", true)
    local swapped = {}
    for i, r in ipairs(rows) do swapped[i] = r end
    swapped[1] = java({ getFullType = function() return "Base.Other" end, classes = {} })
    setRows(swapped)
    hour = 103
    look(container, "still open", false)
    local record = Memory.find("10,10,0:crate:0", 10, 10)
    eq(Memory.countOf(record, "Base.Other"), 1) eq(Memory.countOf(record, "Base.Thing1"), 9) eq(record.count, 200)
    local one = Memory.seenOf("Base.Other")
    eq(one, 1) eq((Memory.seenOf("Base.Thing1")), 9)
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
test("Snap.contents given the counts makes what it makes from the list: the most first, ties by name, at most the limit, with how many kinds", function()
    local counts = {}
    for t = 1, 35 do counts["Base.T" .. string.format("%02d", t)] = t <= 5 and 9 or 1 end
    local got, kinds = Snap.contents(nil, 30, counts)
    eq(kinds, 35)
    local names = {}
    for name in pairs(got) do names[#names + 1] = name end
    eq(#names, 30)
    -- The five of 9, then the first 25 by name of the thirty of 1: T06 to T30.
    for t = 1, 5 do eq(got["Base.T0" .. t], 9) end
    for t = 6, 30 do eq(got["Base.T" .. string.format("%02d", t)], 1) end
    eq(got["Base.T31"], nil)
end)

T.finish()
