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
-- Yield on every value, including while nested. A JSON null occupies its
-- array index even though it cannot itself be held in a Lua table.
local decode = Json.decoder(' [null, {"k":[false, 4]}, "end"] ')
local done, value, err
repeat
    done, value, err = decode(1)
    if not done then S.eq(value, nil, "no partial result") end
until done
S.eq(err, nil, "no syntax error")
S.eq(value[1], nil, "null")
S.eq(value[2].k[1], false, "nested false")
S.eq(value[2].k[2], 4, "nested number")
S.eq(value[3], "end", "array positions preserved")
local deep, why = Json.decode(string.rep("[", 41) .. "0" .. string.rep("]", 41))
S.eq(deep, nil, "depth limit")
S.eq(why, "too deep at 42", "the first value beyond 40 containers")

-- A single quoted name can have hundreds of escapes. Neither an escaped
-- key nor its value should force a whole string through one small step.
local quoted = string.rep('\\"', 200)
local key = string.rep('"', 200)
local text = Json.decoder('{"a":0,"' .. quoted .. '":"' .. quoted .. '","b":1}')
local steps = 0
repeat
    done, value, err = text(40)
    steps = steps + 1
until done or steps > 100
S.check(done and steps > 1, "a long escaped name spans multiple steps")
S.eq(err, nil, "escaped strings decoded")
S.eq(value[key], key, "both strings restored")
S.eq(value.b, 1, "resume after the quoted text")

S.pass("core lang json")
