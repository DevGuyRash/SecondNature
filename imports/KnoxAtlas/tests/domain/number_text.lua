local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Json = require "KnoxAtlas/Json"
local Query = require "KnoxAtlas/Query"
local Routing = require "KnoxAtlas/Routing"
local Numbers = require "KnoxAtlas/Numbers"
local JobBoundary = require "KnoxAtlas/JobBoundary"
local values = {0, -1 / math.huge, 1, -1, 0.1, 1 / 3, math.sqrt(52), 14295.921568627451,
    1.0000000000000002, 9007199254740991, 9007199254740992, 1e-300, -1e-300,
    4.9406564584124654e-324, 2.2250738585072014e-308, 1.7976931348623157e308}

local function predicate(value)
    return {type="predicate", field="distance", op="=", value={type="number", value=value, unit="tiles"}}
end

for index, value in ipairs(values) do
    local text, failure = Json.encode({coordinate=value})
    assert(text, failure)
    assert(assert(Json.decode(text)).coordinate == value, "JSON changed finite coordinate " .. index)
    local formatted, err = Query.format(predicate(value))
    assert(formatted, err)
    local parsed = assert(Query.parse(formatted))
    assert(parsed.value.value == value and parsed.value.unit == "tiles", "Query changed finite literal or units " .. index)
    assert(Routing.signature({x=value}) == Routing.signature({x=value}), "Identical coordinates have unstable signatures")
end

assert(Json.encode(0) == "0" and Json.encode(-1 / math.huge) == "0", "JSON zero normalization changed")
assert(Query.format(predicate(0)) == Query.format(predicate(-1 / math.huge)), "Equivalent query zeros differ")
assert(Routing.signature({x=0}) == Routing.signature({x=-1 / math.huge}), "Equivalent coordinate zeros differ")
assert(Routing.signature({x=1}) ~= Routing.signature({x=1.0000000000000002}), "Adjacent finite coordinates share rounded signature input")
assert(Routing.signature({x=1}) ~= "192192941-6", "Old rounded signature namespace remains reusable")

for _, value in ipairs({math.huge, -math.huge, 0 / 0}) do
    assert(Json.encode(value) == nil, "JSON accepted a non-finite number")
    assert(Query.format(predicate(value)) == nil, "Query accepted a non-finite number")
    local plan = assert(Routing.newPlan({{x=1,y=1,z=0}}, {mode="fixed",point={x=0,y=0,z=0}}, {}, {id="fixture-world"}))
    plan.stops[1].priority = value
    local task = Routing.optimizeJob({signature="fixture"}, plan, {})
    local result
    for _=1,10000 do
        local status = task.step(32)
        assert(not status.error, status.error)
        if status.done then result = status.result; break end
    end
    assert(result and result.feasible == false and result.conflicts[1].code == "invalid_plan", "Fingerprinting bypassed invalid-plan validation")
end

local original = tostring
for _, text in ipairs({"1,5", "+1", "01", "1.", "1..0", "1e+", "1e1e0", "0x1", "NaN", "Infinity", "1;run()"}) do
    tostring = function() return text end
    local ok, result = pcall(Numbers.text, 1)
    tostring = original
    assert(ok and result == nil, "Number text accepted invalid data token " .. text)
end

local thread = JobBoundary.create(function() return Routing.signature({x=1}) end)
tostring = function(value) return type(value) == "number" and "1,5" or original(value) end
local failure
for _=1,32 do
    local ok, result = JobBoundary.resume(thread)
    if not ok then failure = result; break end
    if coroutine.status(thread) == "dead" then break end
end
tostring = original
assert(failure == "non-JSON numeric locale", "Invalid numeric text did not cross the job failure boundary")
assert(Json.decode(assert(Json.encode({x=math.sqrt(52)}))).x == math.sqrt(52), "Numeric job failure damaged later native work")

print("PASS finite JSON, query units, exact coordinate signatures, zero normalization and invalid numeric text")
