-- Map's formatting helpers and its JSON, the text of the files it keeps. Expected values are worked out by hand from the request
-- or from the game's own rules, never from the code under test.
--   lua5.1 tests/map/util_json.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

local Format = require "SecondNature/Map/Format"
local Json = require "SecondNature/Map/Json"
T.quietLog()

-- Formatting -------------------------------------------------------------------
test("distances and durations read naturally", function()
    eq(Format.distance(322, false), "320 m") eq(Format.distance(1499, false), "1.5 km")
    eq(Format.duration(42), "42 s") eq(Format.duration(150), "3 min") eq(Format.duration(4620), "1 h 17 min")
end)

-- JSON -------------------------------------------------------------------------
test("json encodes to the documented text", function()
    eq(Json.encode({ b = true, a = { 1, 2.5, -3 }, c = 'q"\\\n' }), '{"a":[1,2.5,-3],"b":true,"c":"q\\"\\\\\\n"}')
    eq(Json.encode({}), "{}")
    eq(Json.encode({ x = 1 / 0 }), '{"x":null}') eq(Json.encode({ 0.000024 }), "[0.000024]", "small numbers survive")
end)
test("a null outside strings is found, one inside a string is not", function()
    eq(Json.hasNull('[1,null]'), true)
    eq(Json.hasNull('{"a":[24,48,null]}'), true)
    eq(Json.hasNull('{"a":null}'), true)
    eq(Json.hasNull('{"proof":"[null]"}'), false)
    -- An escaped quote does not end the string, an escaped backslash before the closing quote does.
    eq(Json.hasNull('{"a":"x\\"null"}'), false)
    eq(Json.hasNull('{"a":"x\\\\","b":null}'), true)
    eq(Json.hasNull('{"name":"nullable","n":1}'), false)
    eq(Json.hasNull('[1,2]'), false)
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

T.finish()
