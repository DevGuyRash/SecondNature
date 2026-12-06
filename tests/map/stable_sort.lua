-- The stepped key sorting inside Json.encoder (the sort itself is the core's, tests/core/lang/sort.lua).
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local Json = require "SecondNature/Core/Lang/Json"

T.test("JSON stepped key sorting preserves canonical text with bounded moves", function()
    local object, fields = {}, {}
    for i = 1, 2000 do
        local key = string.format("k%04d", i)
        object[key] = i
        fields[i] = '"' .. key .. '":' .. i
    end
    local want = '{' .. table.concat(fields, ',') .. '}'
    T.eq(Json.encode(object), want)
    local step, text = Json.encoder(object)
    local done, steps = false, 0
    while not done do
        local used
        done, used = step(17)
        assert(used <= 17)
        steps = steps + 1 assert(steps < 10000)
    end
    assert(steps > 1000, "sorting yields rather than running in one step")
    T.eq(text(), want)
    local mixed = { [2] = "two", a = "a", [10] = "ten" }
    want = '{"10":"ten","2":"two","a":"a"}'
    T.eq(Json.encode(mixed), want)
    step, text = Json.encoder(mixed)
    while not step(1) do end
    T.eq(text(), want)
end)
T.finish()
