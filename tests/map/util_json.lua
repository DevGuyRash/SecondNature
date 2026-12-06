-- Map's formatting helpers (the JSON of its files is tested with the core: tests/core/lang/json.lua). Expected values are worked out by hand from the request
-- or from the game's own rules, never from the code under test.
--   lua5.1 tests/map/util_json.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

local Format = require "SecondNature/Map/Format"
T.quietLog()

-- Formatting -------------------------------------------------------------------
test("distances and durations read naturally", function()
    eq(Format.distance(322, false), "320 m") eq(Format.distance(1499, false), "1.5 km")
    eq(Format.duration(42), "42 s") eq(Format.duration(150), "3 min") eq(Format.duration(4620), "1 h 17 min")
end)

T.finish()
