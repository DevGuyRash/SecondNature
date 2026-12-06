-- Found by game test batch 7 (rows SYS-07 and DAT-04 of the game test log): the periodic save, every couple of minutes, wrote the files of the round
-- (Rounds.FILES: the sightings of other players, the journal, the revisit counts) and the container memory but not the travel statistics, fuel by road
-- class, the estimate's own file, the sightings of areas or the ways in: only a game save did, so a crash lost what they learned since. Expected values are
-- worked out by hand from what each is told below, never taken from the code under test:
--   Travel.addFuel("car|none", 0.5) and 0.7: two samples, n 2, mean 0.6.
--   Travel.leftRoute(105, 205) twice: the cell 2_5 (105 / 40 and 205 / 40 rounded down), n 2.
--   RoadFuel.add("car|none", "main", 2, 10, 1): fuel 2 over 10 tiles on drive 1: 0.2 a tile, n 1 (the drive in progress counts).
--   Travel.addLeg(100, 200, "t1") and Travel.finishTrip(): one trip that took twice as long as expected: n 1, mean log(2) = 0.693147.
--   Sightings.see({ 100, 100, 110, 100, 120, 110 }, 10): three zombies in one area, n 3, seen at hour 10.
--   Access.see("100,200,110,210", a door seen closed on the north edge of (103, 200) and a window barricaded on the west of (100, 205), at hour 5): 2 ways,
--   both shut, value "closed" since hour 5.
--   lua5.1 tests/map/lab_b7_more.lua
-- (What the core's Store keeps for a file is two copies, `<name>.a.txt` and `<name>.b.txt`, written one at a time: a path is matched
-- by its name, and a save changes one copy.)
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near
T.quietLog()

-- A disk that can be cut: every open of a file for writing (which empties it) and every write is one event; from the event a crash is set at, nothing more
-- reaches the disk. A path in `failing` takes nothing (what a full disk does, since the writer hides the error).
local disk, events, crashAt, crashed, failing = {}, 0, nil, false, {}
-- The event each path was last written at, and the first event of the ledger (rounds.txt and its copy), in the round being made.
local lastWrite, ledgerFirst = {}, nil
T.installGame()
function isClient() return false end
local function takes(path)
    for part in pairs(failing) do if string.find(path, part, 1, true) then return false end end
    return true
end
local function event()
    if crashed then return false end
    events = events + 1
    if crashAt and events == crashAt then crashed = true return false end
    return true
end
function getFileWriter(path, createFolders, append)
    if event() and not (append and disk[path] ~= nil) then disk[path] = "" end
    if string.find(path, "/rounds.", 1, true) and not ledgerFirst then ledgerFirst = events end
    return {
        write = function(_, s)
            local whole = event()
            lastWrite[path] = events
            if not takes(path) then return end
            if whole then disk[path] = (disk[path] or "") .. s end
        end,
        close = function() end,
    }
end
function getFileReader(path)
    local text = disk[path]
    if not text then return nil end
    local lines, i = {}, 0
    for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    return { readLine = function() i = i + 1 return lines[i] end, close = function() end }
end
local hour, clock = 100, 0
function getGameTime() return { getWorldAgeHours = function() return hour end } end
function isGamePaused() return false end
function getSpecificPlayer() return nil end
function getTimestampMs() clock = clock + 0.01 return clock end

T.S.load("core/ui/doubles.lua")
local Store = require "SecondNature/Core/Data/Store"
local Files = require "SecondNature/Map/Files"
local Memory = require "SecondNature/Core/World/Memory"
local Travel = require "SecondNature/Map/Travel"
local Sightings = require "SecondNature/Map/Sightings"
local Access = require "SecondNature/Map/Access"
local Work = require "SecondNature/Core/Runtime/Work"
local Sort = require "SecondNature/Core/Lang/Sort"
local Journal = require "SecondNature/Map/Journal"
local Json = require "SecondNature/Core/Lang/Json"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local RoadFuel = Travel.RoadFuel

local function copy(t) local o = {} for k, v in pairs(t) do o[k] = v end return o end
-- A world read back as Game.load reads the kept files and the container memory (a fresh start: what the modules held is let go first).
local function reload(at)
    hour = at
    Work.queue, Work.front = {}, {}
    Travel.reset() Travel.Road.reset() RoadFuel.reset() Sightings.reset() Access.reset()
    -- A new process: what the store held of the files it could not write is forgotten.
    Store.readOnly, Store.blocked = {}, {}
    Game.unwritable, Game.readOnly = {}, false
    local step = Game.keptJob()
    while not step() do end
    Memory.load()
    Game.loaded = true
end
local function settle() for _ = 1, 20000 do if not Work.busy() then return end Work.tick(5, 5) end error("work did not finish") end
local function periodic() Game.saveSoon() settle() end

local ID = "100,200,110,210"
-- A look at a container, as Watch.see makes it: the container memory and the journal's entry made from its old baseline.
local C1 = "1,1,0:crate:0"
local function look(items, at)
    local n = 0
    for _, c in pairs(items) do n = n + c end
    local record, change = Memory.observe({ key = C1, x = 1, y = 1, z = 0, type = "crate", items = items, count = n, at = at }, true)
    if change then Journal.add(record, change, at, nil) end
end
local function learn()
    -- The container memory and the journal have something to write too: a change since the full save at hour 100.
    look({ A = 1, B = 2 }, 100.5)
    Travel.addFuel("car|none", 0.5) Travel.addFuel("car|none", 0.7)
    Travel.leftRoute(105, 205) Travel.leftRoute(105, 205)
    RoadFuel.add("car|none", "main", 2, 10, 1)
    Travel.addLeg(100, 200, "t1") Travel.finishTrip()
    Sightings.see({ 100, 100, 110, 100, 120, 110 }, 10)
    Access.see(ID, { { x = 103, y = 200, z = 0, edge = "N", code = "C" }, { x = 100, y = 205, z = 0, edge = "W", code = "b" } }, 5)
end
-- What a world read back holds of each, or nil where it holds nothing of it.
local function facts()
    local f = {}
    local s = Travel.fuel["car|none"]
    f.fuel = s and { n = s.n, mean = s.mean } or nil
    local o = Travel.offs["2_5"]
    f.off = o and o.n or nil
    local r = RoadFuel.get("car|none", "main")
    f.road = r and { n = r.n, mean = r.mean } or nil
    f.eta = Travel.eta and { n = Travel.eta.n, mean = Travel.eta.mean } or nil
    f.sightings = Sightings.count
    for _, c in pairs(Sightings.cells) do f.sighted = { n = c.n, at = c.at } end
    local a = Access.summary(ID)
    f.access = a and { n = a.n, shut = a.shut, value = a.value } or nil
    f.gaps = 0
    for _, e in ipairs(Journal.entries) do if e.kind == "gap" then f.gaps = f.gaps + 1 end end
    return f
end
local function checkAll(f, what)
    eq(f.fuel and f.fuel.n, 2, what .. ": fuel samples") near(f.fuel and f.fuel.mean or -1, 0.6, 1e-9, what .. ": fuel mean")
    eq(f.off, 2, what .. ": departures at the place")
    eq(f.road and f.road.n, 1, what .. ": fuel by road class") near(f.road and f.road.mean or -1, 0.2, 1e-9, what .. ": a tile")
    eq(f.eta and f.eta.n, 1, what .. ": trips") near(f.eta and f.eta.mean or -1, math.log(2), 1e-9, what .. ": log 2")
    eq(f.sightings, 1, what .. ": areas") eq(f.sighted and f.sighted.n, 3, what .. ": zombies seen") eq(f.sighted and f.sighted.at, 10)
    eq(f.access and f.access.n, 2, what .. ": ways in") eq(f.access and f.access.shut, 2) eq(f.access and f.access.value, "closed")
end

local function emptyWorld()
    disk, failing, crashAt, crashed, events = {}, {}, nil, false, 0
    reload(99)
    look({ A = 1 }, 100)
    hour = 100
    T.fullSave(Game, "test")
    return copy(disk)
end
local S0 = emptyWorld()

test("a crash after a periodic round keeps what the travel, road fuel, trip, sighting and access files learned", function()
    disk, failing, crashAt, crashed = copy(S0), {}, nil, false
    reload(100)
    local before = facts()
    eq(before.fuel, nil) eq(before.sightings, 0) eq(before.access, nil, "a world that knew none of it")
    learn()
    hour = 100.7
    periodic()
    -- No game save: the disk as it is now is what a crash leaves.
    local crash = copy(disk)
    disk = crash
    reload(101)
    checkAll(facts(), "after the crash")
    eq(Travel.dirty, false) eq(Sightings.dirty, false) eq(Access.dirty, false) eq(RoadFuel.dirty, false) eq(Travel.Road.dirty, false)
end)

test("what is not dirty is not written again, and what has nothing to say is not written", function()
    disk, failing, crashAt, crashed = copy(S0), {}, nil, false
    reload(100)
    learn()
    hour = 100.7
    periodic()
    local written = copy(disk)
    periodic()
    -- (The world's age, a file of its own, is written by every round.)
    for k, v in pairs(disk) do if not k:find("/age.", 1, true) then eq(v, written[k], "unchanged " .. k) end end
    -- One of them learns more: only its file is written (both copies).
    Travel.addFuel("car|none", 0.9)
    periodic()
    local changed = {}
    for k, v in pairs(disk) do if v ~= written[k] and not k:find("/age.", 1, true) then changed[#changed + 1] = k:match("([^/]+)$") end end
    table.sort(changed)
    eq(#changed, 1, "one copy of one file: " .. table.concat(changed, ","))
    assert(changed[1] == "travel.a.txt" or changed[1] == "travel.b.txt", "only the travel file: " .. tostring(changed[1]))
end)

test("a crash at every write of the round leaves each file as it was or as it will be, and a crash before the ledger is no gap", function()
    -- A clean round first: how many writes it makes, where the five files end and where the ledger begins (the journal and the memory are dirty too).
    disk, failing, crashAt, crashed, events = copy(S0), {}, nil, false, 0
    reload(100)
    learn()
    hour = 100.7
    events, lastWrite, ledgerFirst = 0, {}, nil
    periodic()
    local total, first = events, ledgerFirst
    local keptEnd = 0
    for path, at in pairs(lastWrite) do
        for _, name in ipairs({ "travel", "roadtravel", "roadfuel", "sightings", "access" }) do
            if string.find(path, "/" .. name .. ".", 1, true) and at > keptEnd then keptEnd = at end
        end
    end
    eq(keptEnd >= 10, true, "the five files take at least ten writes: " .. keptEnd)
    eq(first ~= nil and keptEnd < first, true, "the five files are on disk before the ledger is touched (" .. keptEnd .. " before " .. tostring(first) .. ")")
    local cellsAt, ledgerLast = 0, 0
    for path, at in pairs(lastWrite) do
        if string.find(path, "/seen-", 1, true) and at > cellsAt then cellsAt = at end
        if string.find(path, "/rounds.", 1, true) and at > ledgerLast then ledgerLast = at end
    end
    eq(cellsAt > first, true, "the memory's cells follow the ledger") eq(ledgerLast > cellsAt, true, "and the second ledger follows the cells") eq(total >= ledgerLast, true)
    local whole, empty = 0, 0
    for at = 1, total + 1 do
        disk, failing, crashAt, crashed, events = copy(S0), {}, nil, false, 0
        reload(100)
        learn()
        hour = 100.7
        events, crashAt = 0, at
        periodic()
        -- The crash: whatever reached the disk, read back by a new process.
        crashAt, crashed = nil, false
        reload(101)
        local f = facts()
        -- Each is complete or absent while the round is among them (a file cut in its first copy is read as it was, one cut in the second as it will be);
        -- once they are all written every one is there.
        if f.fuel then eq(f.fuel.n, 2, "crash " .. at .. ": fuel") near(f.fuel.mean, 0.6, 1e-9) end
        if f.off then eq(f.off, 2, "crash " .. at .. ": departures") end
        if f.road then eq(f.road.n, 1, "crash " .. at .. ": road fuel") end
        if f.eta then eq(f.eta.n, 1, "crash " .. at .. ": trips") end
        if f.sighted then eq(f.sighted.n, 3, "crash " .. at .. ": sightings") end
        if f.access then eq(f.access.n, 2, "crash " .. at .. ": ways in") end
        if at > keptEnd then checkAll(f, "crash " .. at) end
        -- Before the ledger says the memory is begun a crash is not between the ledger and the memory: no gap of the journal.
        if at <= first then eq(f.gaps, 0, "crash " .. at .. ": no gap before the ledger") end
        if at == 1 then eq(f.fuel, nil, "a crash at the first write keeps none of it") eq(f.sightings, 0) eq(f.access, nil) empty = empty + 1 end
        if at == total + 1 then checkAll(f, "no crash") whole = whole + 1 end
    end
    eq(whole, 1) eq(empty, 1)
end)

test("the watch list that failed to write is written by the next round, by the one writer, as the list is then", function()
    local Watched = require "SecondNature/Map/Watched"
    local file = Store.root .. Files.path("watched")
    disk, failing, crashAt, crashed, events = copy(S0), {}, nil, false, 0
    reload(100)
    Watched.load({})
    Watched.add("Base.Axe", 100)
    eq(Game.saveWatched(), true, "A saved")
    -- B is added while the disk takes nothing: not saved, dirty.
    failing["/watched."] = true
    Watched.add("Base.Nails", 100.1)
    eq(Game.saveWatched(), false) eq(Watched.dirty, true)
    -- The disk takes writes again; a round (nothing else learned) writes the list as it is now.
    failing = {}
    hour = 100.7
    periodic()
    eq(Watched.dirty, false)
    -- C added after the round finished is saved by its own call; the file holds all three, nothing older over it.
    Watched.add("Base.Hammer", 100.8)
    eq(Game.saveWatched(), true)
    reload(101)
    eq(Watched.has("Base.Axe") and Watched.has("Base.Nails") and Watched.has("Base.Hammer"), true, "A, B and C after the reload")
    eq(Watched.count, 3)
    Watched.load({})
    eq(disk[file .. ".a.txt"] ~= nil or disk[file .. ".b.txt"] ~= nil, true)
end)

test("a file a newer version wrote, or one that is blocked, is not written to; the others are, and they are not held back", function()
    disk, failing, crashAt, crashed, events = copy(S0), {}, nil, false, 0
    reload(100)
    learn()
    hour = 100.7
    periodic()
    -- Three of the files were written by a newer version (format 99 in the header): the store reads them and never writes over them.
    local newer = { "travel", "sightings", "access" }
    for _, name in ipairs(newer) do
        for _, copy2 in ipairs({ "a", "b" }) do
            local path = Store.root .. Files.path(name) .. "." .. copy2 .. ".txt"
            if disk[path] then disk[path] = disk[path]:gsub("^SN|%d+|", "SN|99|") end
        end
        eq(disk[Store.root .. Files.path(name) .. ".a.txt"] ~= nil or disk[Store.root .. Files.path(name) .. ".b.txt"] ~= nil, true, name .. " has a file to be newer")
    end
    reload(100)
    for _, name in ipairs(newer) do eq(Game.unwritable[name], true, name .. " is left alone") end
    eq(Game.readOnly, true)
    learn()
    hour = 100.7
    local before = copy(disk)
    periodic()
    for _, name in ipairs(newer) do
        for _, copy2 in ipairs({ "a", "b" }) do
            local path = Store.root .. Files.path(name) .. "." .. copy2 .. ".txt"
            eq(disk[path], before[path], "nothing written where the files are a newer version's: " .. path)
        end
    end
    eq(Travel.dirty, true, "left dirty") eq(Sightings.dirty, true) eq(Access.dirty, true)
    eq(RoadFuel.dirty, false, "the others were written") eq(Travel.Road.dirty, false)
    -- A file that cannot be put aside (blocked) is not written over either; nothing else is held back.
    disk, failing, crashAt, crashed, events = copy(S0), {}, nil, false, 0
    reload(100)
    learn()
    hour = 100.7
    Store.blocked[Files.path("access")] = true
    periodic()
    Store.blocked[Files.path("access")] = nil
    eq(Access.dirty, true, "the blocked one waits") eq(Travel.dirty, false) eq(Sightings.dirty, false) eq(RoadFuel.dirty, false) eq(Travel.Road.dirty, false)
    eq(disk[Store.root .. Files.path("access") .. ".a.txt"], nil, "and was not written") eq(disk[Store.root .. Files.path("access") .. ".b.txt"], nil)
    -- When it can be, the next round writes it.
    periodic()
    eq(Access.dirty, false)
    reload(101)
    checkAll(facts(), "after the blocked one could be written")
end)

test("a file that could not be written is written again by the next round, and the rest are not held back by it", function()
    disk, failing, crashAt, crashed, events = copy(S0), {}, nil, false, 0
    reload(100)
    learn()
    hour = 100.7
    failing["/sightings."] = true
    periodic()
    eq(Sightings.dirty, true, "not written: dirty again") eq(Travel.dirty, false) eq(Access.dirty, false)
    -- A crash now: the others are on disk, the sightings are not.
    local crash = copy(disk)
    disk = crash
    failing = {}
    reload(101)
    local f = facts()
    eq(f.sightings, 0, "the one that failed is as it was") eq(f.fuel and f.fuel.n, 2) eq(f.access and f.access.n, 2) eq(f.eta and f.eta.n, 1)
    -- The disk takes it again: the next round writes it.
    disk, failing = copy(S0), {}
    reload(100)
    learn()
    failing["/sightings."] = true
    periodic()
    failing = {}
    periodic()
    eq(Sightings.dirty, false)
    reload(102)
    checkAll(facts(), "after the retry")
end)

test("a full save after a periodic round writes only what changed since, and what the round was cut short of", function()
    disk, failing, crashAt, crashed, events = copy(S0), {}, nil, false, 0
    reload(100)
    learn()
    hour = 100.7
    -- A round given up halfway (the game saving): what was not yet written stays dirty and is written by the full save.
    Game.saveSoon()
    for _ = 1, 6 do Work.tick(5, 5) end
    T.fullSave(Game, "test")
    settle()
    reload(101)
    checkAll(facts(), "after the full save")
end)

-- The rows of a job are the rows, in the same order, a step at a time ------------------------------------------------
test("Files.rowsJob: the rows of a table in the order asked for, a bounded number of rows and moves a step", function()
    -- 305 rows keyed by name; the order asked for is by `at` and then name. `at` is (i * 7) mod 13, so there are many ties.
    local tbl, want = {}, {}
    for i = 1, 305 do tbl["k" .. string.format("%03d", i)] = { at = (i * 7) % 13, name = "k" .. string.format("%03d", i) } end
    -- The order by hand: ties broken by name, found by choosing the least left each time (not by the sort under test).
    local left = {}
    for _, v in pairs(tbl) do left[#left + 1] = v end
    while #left > 0 do
        local best = 1
        for i = 2, #left do
            local a, b = left[i], left[best]
            if a.at < b.at or (a.at == b.at and a.name < b.name) then best = i end
        end
        want[#want + 1] = left[best].name
        table.remove(left, best)
    end
    local made, compared, mostMade, mostCompared, steps = 0, 0, 0, 0, 0
    local step, out = Files.rowsJob({ { tbl = tbl, make = function(key, v) made = made + 1 return { name = key, at = v.at } end } },
        function(a, b) compared = compared + 1 if a.at ~= b.at then return a.at < b.at end return a.name < b.name end)
    while true do
        made, compared = 0, 0
        local done = step()
        steps = steps + 1
        if made > mostMade then mostMade = made end
        if compared > mostCompared then mostCompared = compared end
        if done then break end
        if steps > 100000 then error("a job that does not end") end
    end
    eq(#out.rows, 305)
    for i, row in ipairs(out.rows) do eq(row.name, want[i], "row " .. i) end
    eq(mostMade <= Files.ROWS_STEP, true, "rows made in a step: " .. mostMade)
    eq(mostCompared <= Sort.STEP, true, "comparisons in a step: " .. mostCompared)
    -- A table of 305 rows is a step for the keys, then the rows 100 a step (4 steps), then a merge sort of ceil(log2 305) = 9 passes that move 305 each:
    -- 2,745 moves at 100 a step is at least 28 steps.
    eq(steps >= 28, true, "steps " .. steps)
end)

test("Files.rowsJob: a key let go before its turn is left out, and no order asked for keeps the order of the keys' pass", function()
    local tbl = { a = 1, b = 2, c = 3 }
    local step, out = Files.rowsJob({ { tbl = tbl, make = function(k, v) return { k = k, v = v } end } })
    step() -- the keys
    tbl.b = nil
    while not step() do end
    local keys = {}
    for _, r in ipairs(out.rows) do keys[#keys + 1] = r.k end
    table.sort(keys)
    eq(table.concat(keys, ","), "a,c")
end)

test("the modules' own row jobs give the rows their rows() gives, in the same order", function()
    -- Access: 300 buildings seen at hours 0.1 apart in an order that is not the order of their names.
    Access.reset()
    for i = 1, 300 do
        local id = string.format("%d,%d,%d,%d", i * 20, 100, i * 20 + 10, 110)
        Access.see(id, { { x = i * 20 + 3, y = 100, z = 0, edge = "N", code = (i % 2 == 0) and "C" or "O" } }, ((i * 37) % 50) / 10)
    end
    -- Sightings: 120 areas.
    Sightings.reset()
    for i = 1, 120 do Sightings.see({ i * 30 + 5, ((i * 7) % 20) * 30 + 5 }, (i * 11) % 17) end
    -- Fuel by road class: 150 contexts each learned in turn (the order of the file is how lately each was learned).
    RoadFuel.reset()
    for i = 1, 150 do RoadFuel.add("ctx" .. i, "main", 1 + (i % 5), 10, i) end
    -- The travel statistics: contexts and places.
    Travel.reset()
    for i = 1, 40 do Travel.addFuel("v" .. i, i / 100) Travel.leftRoute(i * 50, i * 13) end
    for _, m in ipairs({ Access, Sightings, RoadFuel, Travel }) do
        local step, out = m.rowsJob()
        local steps = 0
        while not step() do steps = steps + 1 if steps > 100000 then error("a job that does not end") end end
        local want = m.rows()
        eq(#out.rows, #want)
        if m == Travel then
            -- The statistics and places in the order of the tables, which is not defined: the same set of rows.
            local a, b = {}, {}
            for _, r in ipairs(out.rows) do a[#a + 1] = Json.encode(r) end
            for _, r in ipairs(want) do b[#b + 1] = Json.encode(r) end
            table.sort(a) table.sort(b)
            eq(table.concat(a, "\n"), table.concat(b, "\n"), "travel")
        else
            for i = 1, #want do eq(Json.encode(out.rows[i]), Json.encode(want[i]), "row " .. i) end
        end
    end
    -- The first of 300 buildings is one seen first: hour 0.0 is i = 50k (37 * 50k mod 50 = 0).
    eq(Access.rows()[1].at, 0)
    -- Orders written out by hand, for the rows and the job alike. Access: time of the last look (tenths of an hour), then the id as text.
    Access.reset()
    local function door(id, hourSeen) Access.see(id, { { x = tonumber(id:match("^(%d+)")) + 1, y = 10, z = 0, edge = "N", code = "C" } }, hourSeen) end
    door("30,10,40,20", 1) door("70,10,80,20", 2) door("50,10,60,20", 3) door("10,10,20,20", 3)
    -- seen at 1: 30; at 2: 70; at 3: "10..." before "50..." (text order).
    local want = { "30,10,40,20", "70,10,80,20", "10,10,20,20", "50,10,60,20" }
    local step, out = Access.rowsJob()
    while not step() do end
    for i, id in ipairs(want) do eq(out.rows[i].id, id, "access row " .. i) eq(Access.rows()[i].id, id, "access rows() " .. i) end
    -- Sightings: 32-tile cells, oldest first, then cx and cy for ties. Two sightings
    -- in one encounter keep its first hour and move its latest hour, retaining the larger count.
    Sightings.reset()
    Sightings.see({ 65, 1 }, 2)
    Sightings.see({ 1, 65, 2, 66 }, 1)
    Sightings.see({ 1, 65 }, 1.125)
    Sightings.see({ 33, 65 }, 2)
    Sightings.see({ 33, 33 }, 2)
    local sightingRows = {
        { t = "cell", cx = 0, cy = 2, n = 2, at = 1.125, from = 1 },
        { t = "cell", cx = 1, cy = 1, n = 1, at = 2, from = 2 },
        { t = "cell", cx = 1, cy = 2, n = 1, at = 2, from = 2 },
        { t = "cell", cx = 2, cy = 0, n = 1, at = 2, from = 2 },
    }
    step, out = Sightings.rowsJob()
    while not step() do end
    for _, rows in ipairs({ Sightings.rows(), out.rows }) do
        eq(#rows, 4, "four sighting cells")
        for i, row in ipairs(sightingRows) do eq(Json.encode(rows[i]), Json.encode(row), "hand-written sighting " .. i) end
    end
    -- Fuel by road class: the order of the file is how lately each was learned: c, then a, then b, then c again moves c last.
    RoadFuel.reset()
    RoadFuel.add("c", "main", 1, 10, 1) RoadFuel.add("a", "main", 1, 10, 2) RoadFuel.add("b", "main", 1, 10, 3) RoadFuel.add("c", "main", 1, 10, 4)
    step, out = RoadFuel.rowsJob()
    while not step() do end
    local keys = {}
    for _, r in ipairs(out.rows) do keys[#keys + 1] = r.key end
    eq(table.concat(keys, " "), "a|road:main b|road:main c|road:main")
    local keys2 = {}
    for _, r in ipairs(RoadFuel.rows()) do keys2[#keys2 + 1] = r.key end
    eq(table.concat(keys2, " "), "a|road:main b|road:main c|road:main")
end)

T.finish()
