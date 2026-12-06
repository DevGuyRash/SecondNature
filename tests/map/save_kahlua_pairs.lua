-- The container memory saved in steps, under the game's own table walk. In Kahlua, pairs(t) hands back an iterator that
-- takes a copy of the table's keys when it is made and gives them out in turn, whatever key it is called with
-- (se.krka.kahlua.j2se.KahluaTableImpl.iterator: keySet().toArray(), javap, 42.22.2); plain Lua's next() goes on from the
-- key it is given. A save that took a row from the walk, found it too dear for what was left of its step and asked for
-- it again in the next step got the row after it instead under Kahlua: that row was never written, and the round was
-- said whole. Expected values are the containers looked into, counted by hand; none come from the code under test.
--   lua5.1 tests/map/save_kahlua_pairs.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
T.quietLog()

local game = T.installGame()
-- The world's key is the core's to settle (tests/core/data/owner.lua); here it is given.
local Owner = require "SecondNature/Core/Data/Owner"
Owner.world = function() return "sp-test" end
local Memory = require "SecondNature/Core/World/Memory"

-- The game's walk: the keys copied when pairs is called, handed out in turn, the key passed in ignored.
local realPairs = pairs
local function kahluaPairs(t)
    local keys = {}
    for k in realPairs(t) do keys[#keys + 1] = k end
    local i = 0
    return function()
        i = i + 1
        local k = keys[i]
        if k == nil then return nil end
        return k, t[k]
    end, t, nil
end

-- A crate at a square of a cell, with `kinds` kinds of item.
local function crate(i, kinds, cellX)
    local items = {}
    for k = 1, kinds do items["Base.Thing" .. k] = k end
    return { key = "world:" .. i .. ":5:0:#0:furn_c:0:crate", x = (cellX or 0) * 300 + (i % 250), y = 5 + math.floor(i / 250), z = 0, type = "crate", building = "b" .. math.floor(i / 6), room = "kitchen", rid = "r" .. i,
        items = items, count = kinds, at = 10 + i / 100, looted = false }
end

local function fresh()
    game.files = {}
    Memory.reset()
end

-- Saves step by step with the game's walk, then reads the files back into an empty memory.
local function saveAndReload()
    local step, result = Memory.saveJob()
    pairs = kahluaPairs
    local ok, why = pcall(function() local n = 0 while not step() do n = n + 1 assert(n < 1e6, "a save that does not end") end end)
    pairs = realPairs
    assert(ok, why)
    Memory.reset()
    Memory.load()
    return result
end

test("nine crates of four kinds each, saved in one cell under the game's walk, all come back", function()
    fresh()
    -- Worked out by hand from Memory's step: a row costs 3 and one for each kind (7 here), a step has 60; eight rows take 56,
    -- and the ninth (7) is more than the 4 left, so it waits for the next step. Before, it was never written.
    for i = 1, 9 do Memory.observe(crate(i, 4), true) end
    eq(Memory.total, 9)
    local result = saveAndReload()
    eq(result.whole, true, "the round says it is whole")
    eq(Memory.total, 9, "and it is: nine come back")
    for i = 1, 9 do
        local c = crate(i, 4)
        eq(Memory.find(c.key, c.x, c.y) ~= nil, true, "crate " .. i .. " is there")
    end
end)

test("hundreds of crates of every size across cells, saved under the game's walk, come back with what they held", function()
    fresh()
    local want, where = {}, {}
    local seed = 3
    local function rand(n) seed = (seed * 1103515245 + 12345) % 2147483648 return seed % n end
    for i = 1, 600 do
        local kinds = 1 + rand(40)
        local c = crate(i, kinds, rand(5))
        Memory.observe(c, true)
        want[c.key], where[c.key] = kinds, c
    end
    eq(Memory.total, 600)
    local result = saveAndReload()
    eq(result.whole, true)
    eq(Memory.total, 600, "every crate comes back")
    for key, kinds in realPairs(want) do
        local record = Memory.find(key, where[key].x, where[key].y)
        eq(record ~= nil, true, key .. " is there")
        eq(Memory.rowKinds(record), kinds, key .. " holds as many kinds as it did")
    end
end)

T.finish()
