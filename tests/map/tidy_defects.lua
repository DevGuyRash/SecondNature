-- The memory's tidy (Memory.tidyJob) runs over many frames while the player plays. Things the player does meanwhile must
-- not make it let go of what it should keep: a limit raised, a container marked theirs and unmarked, a vehicle claimed, and
-- a row read from another cell's file must never take a protected record with it. Each case was reproduced against an earlier
-- tidy by the reviews of the optimization pass; the expected values are worked out by hand from the scenario of each test.
-- A file read in with a row changed by hand is one the core Store reads as it does any other (two checked copies: the header
-- counts the lines, so a line put in by hand is counted there too).
--   lua5.1 tests/map/tidy_defects.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
T.quietLog()

local game = T.installGame()
-- The world's key is the core's to settle (tests/core/data/owner.lua); here it is given.
local Owner = require "SecondNature/Core/Data/Owner"
Owner.world = function() return "sp-test" end
local Store = require "SecondNature/Core/Data/Store"
local Files = require "SecondNature/Map/Files"
local Memory = require "SecondNature/Core/World/Memory"

local function fresh()
    game.files = {}
    Memory.reset()
end

-- A container at a square, looked into at hour `at`.
-- A container's key is the one grammar (Items/ContainerKey): a short name is a crate of that name on its square.
local function K(name, x, y)
    if name:find("^world:") then return name end
    return "world:" .. x .. ":" .. y .. ":0:#0:furn_c:0:" .. name
end
local function crate(key, x, y, at, extra)
    local c = { key = K(key, x, y), x = x, y = y, z = 0, type = "crate", building = "b1", room = "kitchen", rid = "r-" .. key,
        items = { ["Base.Nails"] = 1 }, count = 1, at = at, looted = false }
    for k, v in pairs(extra or {}) do c[k] = v end
    return c
end

-- Runs the job to its end, calling `between(n)` before each call n.
local function run(job, between)
    local n = 0
    repeat
        n = n + 1
        if between then between(n) end
        assert(n < 100000, "a tidy that does not end")
    until job()
    return n
end

local savedLimit, savedOthers = Memory.LIMIT, Memory.OTHERS

test("the limit raised while the tidy runs: nothing more goes once all that is left fits", function()
    fresh()
    Memory.LIMIT = 1000
    -- 1,201 containers, one to a cell (300 tiles), container i looked into at hour 24i (day i): 201 are over the limit.
    for i = 1, 1201 do Memory.observe(crate("c" .. i, (i % 60) * 300 + 5, math.floor(i / 60) * 300 + 5, i * 24), true) end
    eq(Memory.total, 1201)
    -- Control: left alone, it lets go of exactly the 201 oldest.
    run(Memory.tidyJob())
    eq(Memory.total, 1000, "the 201 over the limit")
    eq(Memory.find(K("c201", (201 % 60) * 300 + 5, math.floor(201 / 60) * 300 + 5), (201 % 60) * 300 + 5, math.floor(201 / 60) * 300 + 5), nil, "day 201 went")
    eq(Memory.find(K("c202", (202 % 60) * 300 + 5, math.floor(202 / 60) * 300 + 5), (202 % 60) * 300 + 5, math.floor(202 / 60) * 300 + 5) ~= nil, true, "day 202 stayed")
    -- Again, but once 15 have gone the player raises the limit to 2,000: the 1,186 left all fit, so none more goes.
    -- (A container a step here, so that the limit can be raised after exactly 15; the job lets go of Memory.TIDY_DROP a step.)
    fresh()
    Memory.LIMIT = 1000
    local drop = Memory.TIDY_DROP
    Memory.TIDY_DROP = 1
    for i = 1, 1201 do Memory.observe(crate("c" .. i, (i % 60) * 300 + 5, math.floor(i / 60) * 300 + 5, i * 24), true) end
    run(Memory.tidyJob(), function() if Memory.total <= 1201 - 15 then Memory.LIMIT = 2000 end end)
    eq(Memory.total, 1186, "15 went before the limit was raised, none after")
    for i = 1, 15 do eq(Memory.find(K("c" .. i, (i % 60) * 300 + 5, math.floor(i / 60) * 300 + 5), (i % 60) * 300 + 5, math.floor(i / 60) * 300 + 5), nil, "the 15 that went are the oldest, days 1 to 15") end
    Memory.TIDY_DROP = drop
    -- Raised before anything goes, so that only one of the 1,201 is over: the oldest goes, day 1, whatever cell it is in.
    fresh()
    Memory.LIMIT = 1000
    for i = 1, 1201 do Memory.observe(crate("c" .. i, (i % 60) * 300 + 5, math.floor(i / 60) * 300 + 5, i * 24), true) end
    run(Memory.tidyJob(), function(n) if n == 2 then Memory.LIMIT = 1200 end end)
    eq(Memory.total, 1200, "one went")
    eq(Memory.find(K("c1", 305, 5), 305, 5), nil, "the oldest")
    eq(Memory.find(K("c2", 605, 5), 605, 5) ~= nil, true, "and only it")
    Memory.LIMIT = savedLimit
end)

test("a container the player's when counted and unmarked after: exactly the one over the limit goes, of those counted", function()
    fresh()
    Memory.LIMIT = 3
    -- Four containers in one cell, looked into on days 0, 1, 2 and 3: one is over the limit.
    for d = 0, 3 do Memory.observe(crate("d" .. d, 10 + d, 10, d * 24 + 1), true) end
    local zero = Memory.find(K("d0", 10, 10), 10, 10)
    zero.mine = true
    -- The job, worked out from Memory.tidyJob: call 1 lists the vehicles, call 2 counts the cell (day 0 is the player's, so it
    -- is not counted), call 3 puts the days in order, call 4 lets go. Day 0 is unmarked after the count: that run does not let
    -- it go (a container the player's when counted is not), so the oldest counted, day 1, goes, and only it.
    run(Memory.tidyJob(), function(n) if n == 3 then zero.mine = nil end end)
    eq(Memory.total, 3, "exactly the one over the limit went")
    eq(Memory.find(K("d0", 10, 10), 10, 10), zero, "day 0 stayed") eq(Memory.find(K("d1", 11, 10), 11, 10), nil, "day 1 went")
    eq(Memory.find(K("d2", 12, 10), 12, 10) ~= nil, true) eq(Memory.find(K("d3", 13, 10), 13, 10) ~= nil, true)
    Memory.LIMIT = savedLimit
end)

test("a container marked the player's while the tidy runs stays, and the next oldest go in its place", function()
    fresh()
    Memory.LIMIT = 2
    for d = 0, 3 do Memory.observe(crate("m" .. d, 10 + d, 10, d * 24 + 1), true) end
    -- Two are over: days 0 and 1 were to go. Day 0 is marked the player's after the count (call 3), before anything goes: it
    -- stays, and days 1 and 2 go (the job goes on past the days it counted on while more are over the limit).
    run(Memory.tidyJob(), function(n) if n == 3 then Memory.find(K("m0", 10, 10), 10, 10).mine = true end end)
    eq(Memory.total, 2)
    eq(Memory.find(K("m0", 10, 10), 10, 10) ~= nil, true, "the player's own stays")
    eq(Memory.find(K("m1", 11, 10), 11, 10), nil, "day 1 went") eq(Memory.find(K("m2", 12, 10), 12, 10), nil, "day 2 went in its place")
    eq(Memory.find(K("m3", 13, 10), 13, 10) ~= nil, true, "day 3 stays")
    Memory.LIMIT = savedLimit
end)

test("a container looked into again while the tidy runs is newer then, and stays", function()
    fresh()
    Memory.LIMIT = 2
    for d = 0, 3 do Memory.observe(crate("s" .. d, 10 + d, 10, d * 24 + 1), true) end
    -- Days 0 and 1 were to go; day 0 is looked into again on day 10 after the count: days 1 and 2 go instead.
    run(Memory.tidyJob(), function(n) if n == 3 then Memory.observe(crate("s0", 10, 10, 241), true) end end)
    eq(Memory.total, 2)
    eq(Memory.find(K("s0", 10, 10), 10, 10) ~= nil, true, "the one looked into again stays")
    eq(Memory.find(K("s1", 11, 10), 11, 10), nil) eq(Memory.find(K("s2", 12, 10), 12, 10), nil) eq(Memory.find(K("s3", 13, 10), 13, 10) ~= nil, true)
    Memory.LIMIT = savedLimit
end)

-- The files of the memory, as Memory.save writes them, with a line changed by hand.
local function copyPath(name, which) return Store.root .. Files.path(name) .. "." .. which .. ".txt" end
-- The lines of a copy between its header and its end marker, and what the header says of them: changed by `fn(lines)`, which
-- gives the new lines, and written back with the header's count made right. Both copies of a file are changed (a load reads
-- the newest whole one).
local function edit(name, fn)
    for _, which in ipairs({ "a", "b" }) do
        local text = game.files[copyPath(name, which)]
        if text then
            local lines = {}
            for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
            local head = table.remove(lines, 1)
            assert(table.remove(lines) == "#end", "the end marker")
            local rows = fn(lines)
            local format, revision, _, sum = head:match("^SN|(%d+)|(%d+)|(%d+)|(.*)$")
            game.files[copyPath(name, which)] = "SN|" .. format .. "|" .. revision .. "|" .. #rows .. "|" .. sum .. "\n" .. table.concat(rows, "\n") .. (#rows > 0 and "\n" or "") .. "#end"
        end
    end
end
-- The text of the newest copy of a file (the higher revision in its header).
local function newest(name)
    local best, bestRevision = "", -1
    for _, which in ipairs({ "a", "b" }) do
        local text = game.files[copyPath(name, which)]
        local revision = text and tonumber(text:match("^SN|%d+|(%d+)|"))
        if revision and revision > bestRevision then best, bestRevision = text, revision end
    end
    return best
end
local function reload()
    Memory.reset()
    Memory.load()
end

test("a row in another cell's file is filed where its place is when read, kept beside the container standing there, and never takes it with it", function()
    fresh()
    Memory.LIMIT = 1
    -- The player's own container at (301, 1), in cell 1_0, and a loose one at (5, 5), in cell 0_0.
    Memory.observe(crate("world:1:1:0:#0:furn_c:0:crate", 301, 1, 50, { mine = true }), true)
    Memory.observe(crate("world:2:2:0:#0:furn_c:0:crate", 5, 5, 900), true)
    Memory.save()
    -- An older, loose copy of x put by hand into cell 0_0's file (both copies of it).
    local line = '{"at":10,"building":"b1","count":1,"first":10,"held":"Base.Nails=1","key":"world:1:1:0:#0:furn_c:0:crate","looted":false,"rid":"r-x","room":"kitchen","type":"crate","x":301,"y":1,"z":0}\n'
    edit("seen-0_0", function(lines) lines[#lines + 1] = (string.gsub(line, "\n$", "")) return lines end)
    reload()
    -- Filed in 1_0, where its place is; x stands there, so it is kept beside it as no longer there, under x~1.
    eq(Memory.total, 3, "x, y and the stray row, each once")
    local own = Memory.find("world:1:1:0:#0:furn_c:0:crate", 301, 1)
    eq(own ~= nil and own.mine, true, "the player's own x is the one in its place")
    local stray = Memory.find("world:1:1:0:#0:furn_c:0:crate~1", 301, 1)
    eq(stray ~= nil and stray.gone, true, "the stray row kept, as no longer there") eq(stray.at, 10)
    eq(Memory.cells["0_0"]["world:1:1:0:#0:furn_c:0:crate"], nil, "not filed under 0_0")
    -- Written again where it is: cell 0_0's file without it, cell 1_0's with it.
    Memory.save()
    local zero, one = newest("seen-0_0"), newest("seen-1_0")
    eq(string.find(zero, '"key":"world:1:1:0:#0:furn_c:0:crate"', 1, true), nil, "cell 0_0's file no longer holds it")
    eq(string.find(one, '"key":"world:1:1:0:#0:furn_c:0:crate~1"', 1, true) ~= nil, true, "cell 1_0's file does")
    -- Two over the limit (3 > 1): the stray row (the oldest) and y go; the player's own stays.
    run(Memory.tidyJob())
    eq(Memory.total, 1) eq(Memory.find("world:1:1:0:#0:furn_c:0:crate", 301, 1), own, "the player's own stays")
    eq(Memory.find("world:1:1:0:#0:furn_c:0:crate~1", 301, 1), nil) eq(Memory.find("world:2:2:0:#0:furn_c:0:crate", 5, 5), nil)
    -- And forget lets go only of the record in its place.
    eq(Memory.forget(crate("world:1:1:0:#0:furn_c:0:crate", 301, 1, 10)), false, "another table of the same key is not what is there")
    Memory.LIMIT = savedLimit
end)

test("a cell named twice in the list of cells is read once, so its containers are counted once", function()
    fresh()
    Memory.LIMIT = 2
    for i = 1, 3 do Memory.observe(crate("world:" .. i .. ":9:0:#0:furn_c:0:z" .. i, i, 5, i * 24), true) end
    Memory.save()
    edit("cells", function(lines)
        for i, row in ipairs(lines) do
            if row == '{"cell":"0_0"}' then table.insert(lines, i, row) break end
        end
        return lines
    end)
    reload()
    eq(Memory.total, 3, "three containers, not six")
    -- One over the limit: the oldest goes, the other two stay (before, six were counted and all three went).
    run(Memory.tidyJob())
    eq(Memory.total, 2) eq(Memory.find("world:1:9:0:#0:furn_c:0:z1", 1, 5), nil) eq(Memory.find("world:2:9:0:#0:furn_c:0:z2", 2, 5) ~= nil, true) eq(Memory.find("world:3:9:0:#0:furn_c:0:z3", 3, 5) ~= nil, true)
    Memory.LIMIT = savedLimit
end)

test("a container whose hour is not a number the tidy can put on a day is not let go, and does not stop it", function()
    fresh()
    Memory.LIMIT = 2
    for d = 1, 3 do Memory.observe(crate("h" .. d, d, 5, d * 24), true) end
    local odd = Memory.find(K("h1", 1, 5), 1, 5)
    odd.at = 0 / 0
    -- One over the limit: h1 cannot be put on a day, so the oldest that can, h2, goes.
    run(Memory.tidyJob())
    eq(Memory.total, 2) eq(Memory.find(K("h1", 1, 5), 1, 5), odd) eq(Memory.find(K("h2", 2, 5), 2, 5), nil) eq(Memory.find(K("h3", 3, 5), 3, 5) ~= nil, true)
    Memory.LIMIT = savedLimit
end)

test("containers with a vast hour (a damaged file) cannot keep a step of the tidy from ending", function()
    if not T.isPlain then T.skip("counts the instructions of a step with the debugger: plain Lua only") end
    fresh()
    Memory.LIMIT = 1
    for i = 1, 3 do Memory.observe(crate("v" .. i, i, 5, 1e20), true) end
    -- A step that runs more than a million instructions is taken as one that does not end.
    local job, calls = Memory.tidyJob(), 0
    repeat
        calls = calls + 1
        local count = 0
        -- (The hook is called every 1,000 instructions: 1,000 calls are a million.)
        debug.sethook(function() count = count + 1 if count > 1000 then debug.sethook() error("a step that does not end") end end, "", 1000)
        local ok, done = pcall(job)
        debug.sethook()
        assert(ok, done)
    until done or calls > 1000
    eq(Memory.total, 1, "two of the three went")
    Memory.LIMIT = savedLimit
end)

test("days far apart (a damaged hour among them) are put in order all the same, and the oldest go first", function()
    fresh()
    Memory.LIMIT = 2
    -- Days 1, 2 and 3 and one at hour 1e9 (day 41,666,666): far apart, so they are sorted, not walked. Two are over: days 1 and 2.
    for d = 1, 3 do Memory.observe(crate("f" .. d, d, 5, d * 24), true) end
    Memory.observe(crate("far", 9, 5, 1e9), true)
    run(Memory.tidyJob())
    eq(Memory.total, 2) eq(Memory.find(K("f1", 1, 5), 1, 5), nil) eq(Memory.find(K("f2", 2, 5), 2, 5), nil)
    eq(Memory.find(K("f3", 3, 5), 3, 5) ~= nil, true) eq(Memory.find(K("far", 9, 5), 9, 5) ~= nil, true)
    Memory.LIMIT = savedLimit
end)

test("a tidy that was running when the memory was read again lets go of nothing of the new one", function()
    fresh()
    Memory.LIMIT = 2
    for d = 0, 3 do Memory.observe(crate("r" .. d, 10 + d, 10, d * 24 + 1), true) end
    Memory.save()
    -- Counted (call 2), then the memory is read again from its files before anything goes: every record is a new table.
    run(Memory.tidyJob(), function(n) if n == 3 then reload() end end)
    eq(Memory.total, 4, "none of the new memory went (the next tidy will see it afresh)")
    Memory.LIMIT = savedLimit
end)

test("a row in another cell's file, newer than the container standing there, takes its place unless that one is the player's", function()
    for _, mine in ipairs({ false, true }) do
        fresh()
        Memory.LIMIT = 100
        Memory.observe(crate("w", 301, 1, 50, { mine = mine or nil }), true)
        Memory.observe(crate("world:2:2:0:#0:furn_c:0:crate", 5, 5, 900), true)
        Memory.save()
        local line = '{"at":500,"building":"b1","count":2,"first":500,"held":"Base.Nails=2","key":"world:301:1:0:#0:furn_c:0:w","looted":false,"rid":"r-w","room":"kitchen","type":"crate","x":301,"y":1,"z":0}\n'
        edit("seen-0_0", function(lines) lines[#lines + 1] = (string.gsub(line, "\n$", "")) return lines end)
        reload()
        local here, aside = Memory.find(K("w", 301, 1), 301, 1), Memory.find(K("w", 301, 1) .. "~1", 301, 1)
        eq(Memory.total, 3)
        if mine then
            eq(here.mine, true, "the player's own keeps its place") eq(here.at, 50) eq(aside.at, 500) eq(aside.gone, true)
        else
            eq(here.at, 500, "the one looked into last stands there") eq(aside.at, 50) eq(aside.gone, true)
        end
    end
    Memory.LIMIT = savedLimit
end)

local function vehicle(key, at, own) return { key = key, x = 100, y = 100, z = 0, script = "Base.CarNormal", at = at, own = own } end
local function three()
    fresh()
    Memory.OTHERS = 1
    -- Three vehicles not the player's, seen at hours 10, 20 and 30: two more than the one allowed.
    Memory.rememberVehicle(vehicle("A", 10)) Memory.rememberVehicle(vehicle("B", 20)) Memory.rememberVehicle(vehicle("C", 30))
end
local function kept() local out = {} for _, k in ipairs({ "A", "B", "C" }) do if Memory.vehicles[k] then out[#out + 1] = k end end return table.concat(out, ",") end

test("vehicles not the player's beyond the allowance go oldest first, and one claimed or seen again meanwhile stays", function()
    -- Left alone: A and B go, C (the newest) stays.
    three() run(Memory.tidyJob()) eq(kept(), "C")
    -- A claimed after the list (call 1): it stays, the player's; of B and C, one is allowed: B goes, C stays.
    three() run(Memory.tidyJob(), function(n) if n == 2 then Memory.rememberVehicle(vehicle("A", 40, true)) end end)
    eq(kept(), "A,C") eq(Memory.vehicles["A"].own, true)
    -- C claimed: A and B are not the player's, one is allowed: A (older) goes, B stays.
    three() run(Memory.tidyJob(), function(n) if n == 2 then Memory.rememberVehicle(vehicle("C", 40, true)) end end)
    eq(kept(), "B,C")
    -- A seen again at hour 40 (a trunk looked into): it is the newest now and stays; B and C go.
    three() run(Memory.tidyJob(), function(n) if n == 2 then Memory.rememberVehicle(vehicle("A", 40)) end end)
    eq(kept(), "A")
    Memory.OTHERS = savedOthers
end)

T.finish()
