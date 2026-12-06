-- Lang/Json: the text of the rows Core/Data/Rows keeps and of structured log lines. Expected values are worked out by hand
-- from the documented text (keys in order, whole numbers without a point, no value but null for what cannot be written).
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local Json = require "SecondNature/Core/Lang/Json"

S.eq(Json.encode({ b = true, a = { 1, 2.5, -3 }, c = 'q"\\\n' }), '{"a":[1,2.5,-3],"b":true,"c":"q\\"\\\\\\n"}', "the documented text")
S.eq(Json.encode({}), "{}", "an empty table is an object")
S.eq(Json.encode({ x = 1 / 0 }), '{"x":null}', "infinity is null")
S.eq(Json.encode({ 0.000024 }), "[0.000024]", "small numbers survive")

S.eq(Json.hasNull('[1,null]'), true, "a null in an array")
S.eq(Json.hasNull('{"a":[24,48,null]}'), true, "a null deep in a table")
S.eq(Json.hasNull('{"a":null}'), true, "a null value")
S.eq(Json.hasNull('{"proof":"[null]"}'), false, "a null inside a string is not one")
S.eq(Json.hasNull('{"a":"x\\"null"}'), false, "an escaped quote does not end the string")
S.eq(Json.hasNull('{"a":"x\\\\","b":null}'), true, "an escaped backslash before the closing quote does")
S.eq(Json.hasNull('{"name":"nullable","n":1}'), false, "a word that holds null is not one")
S.eq(Json.hasNull('[1,2]'), false, "no null")

local v = Json.decode(Json.encode({ list = { "x", "y" }, n = -12.25, t = { k = { deep = "v\tw" } } }))
S.eq(v.list[2], "y", "round trip: a list")
S.eq(v.n, -12.25, "round trip: a number")
S.eq(v.t.k.deep, "v\tw", "round trip: a tab")

for _, bad in ipairs({ "", "{", '{"a":1', "[1,]", '{"a" 1}', '"open', "nope", "{} x" }) do
    local value, why = Json.decode(bad)
    S.eq(value, nil, "damaged text is refused: " .. bad)
    S.check(why, "and says why: " .. bad)
end
print("PASS core lang json")
