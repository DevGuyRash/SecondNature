-- Independent stable insertion oracle; deterministic generated inputs and operation counts.
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local Util = require "KnoxAtlas/Util"
local Json = require "KnoxAtlas/Json"
local function insertion(input, less)
    local out = {}
    for i, value in ipairs(input) do
        local j = i
        while j > 1 and less(value, out[j - 1]) do out[j] = out[j - 1] j = j - 1 end
        out[j] = value
    end
    return out
end
local function copy(input) local out = {} for i, v in ipairs(input) do out[i] = v end return out end
local function instructions(fn)
    local count = 0
    debug.sethook(function() count = count + 1 end, "", 1)
    local ok, why = pcall(fn)
    debug.sethook()
    assert(ok, why)
    return count
end

T.test("sync, stepped and keyed sorts match an independent stable oracle", function()
    local seed = 29
    for trial = 0, 180 do
        local input = {}
        for i = 1, trial do
            seed = (seed * 16807) % 2147483647
            input[i] = { key = seed % 13, id = i }
        end
        local less = function(a, b) return a.key < b.key end
        local want = insertion(input, less)
        local sync, stepped, keyed = copy(input), copy(input), copy(input)
        T.eq(Util.sort(sync, less), sync)
        local step = Util.sortJob(stepped, less)
        local done = false
        while not done do
            local used
            done, used = step(7)
            assert(used <= 7)
        end
        local calls = 0
        Util.sortBy(keyed, function(v) calls = calls + 1 return v.key end)
        T.eq(calls, #input)
        for i = 1, #want do
            T.eq(sync[i], want[i]) T.eq(stepped[i], want[i]) T.eq(keyed[i], want[i])
        end
    end
    local strings = { "z", "a", "a", "c" }
    T.eq(table.concat(Util.sort(strings), ","), "a,a,c,z")
end)

T.test("2000 ordered, reversed and equal items have logarithmic comparison cost", function()
    -- The stated first-pivot degeneration: compare the pivot with every remaining
    -- key, then repeat on n-1 keys. This is a model, not a run of Kahlua's Java sort.
    local oldCalls = 0
    local oldInstructions = instructions(function()
        for n = 2000, 2, -1 do
            for _ = 2, n do oldCalls = oldCalls + 1 end
        end
    end)
    T.eq(oldCalls, 1999000) -- 2000 * 1999 / 2, by hand.
    for _, shape in ipairs({ "ordered", "reverse", "equal" }) do
        local input = {}
        for i = 1, 2000 do input[i] = shape == "ordered" and i or shape == "reverse" and 2001 - i or 1 end
        local calls = 0
        local cost = instructions(function()
            Util.sort(input, function(a, b) calls = calls + 1 return a < b end)
        end)
        -- Eleven merge passes, at most n comparisons per pass.
        assert(calls <= 22000, calls)
        assert(cost < 2000000, cost)
        for i = 1, 2000 do T.eq(input[i], shape == "equal" and 1 or i) end
        print(string.format("sort %s n=2000: first-pivot model %d comparisons / %d Lua instructions; merge %d comparisons / %d Lua instructions", shape, oldCalls, oldInstructions, calls, cost))
    end
end)

T.test("stepped sort limits instructions and honors the time slice including copy back", function()
    local input = {} for i = 1, 2000 do input[i] = 2001 - i end
    local step, done, maximum = Util.sortJob(input), false, 0
    while not done do
        local used
        local cost = instructions(function() done, used = step(25) end)
        assert(used <= 25)
        maximum = math.max(maximum, cost)
    end
    assert(maximum < 10000, maximum)
    for i = 1, 2000 do T.eq(input[i], i) end
    print("sort step n=2000, budget=25: max Lua instructions " .. maximum)
    input = {} for i = 1, 35 do input[i] = 36 - i end
    step, done = Util.sortJob(input), false
    while not done do
        local used
        done, used = step(100, function() return true end)
        assert(used <= 1)
    end
    for i = 1, 35 do T.eq(input[i], i) end
end)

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
