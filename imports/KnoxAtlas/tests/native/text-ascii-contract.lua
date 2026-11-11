local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/native/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end
local Text = require "KnoxAtlas/Text"
local Scheduler = require "KnoxAtlas/Scheduler"
local cases = 0
local vectors = {
    {{0}, {0}}, {{1}, {1}}, {{127}, {127}}, {{128}, {194, 128}},
    {{233}, {195, 169}}, {{2047}, {223, 191}}, {{2048}, {224, 160, 128}},
    {{55295}, {237, 159, 191}}, {{57344}, {238, 128, 128}}, {{65535}, {239, 191, 191}},
    {{55296, 56320}, {240, 144, 128, 128}}, {{55357, 56832}, {240, 159, 152, 128}},
    {{56319, 57343}, {244, 143, 191, 191}},
}
local function verify(input, expected)
    local encoded, failure = Text.toBytes(input, #expected)
    assert(encoded == expected and failure == nil, "Encoding must match the independent UTF-8 byte vector")
    local limited, limitFailure = Text.toBytes(input, #expected - 1)
    assert(limited == nil and limitFailure == "text byte limit exceeded", "Encoding must enforce the exact UTF-8 byte limit")
    cases = cases + 1
end
for _, prefix in ipairs({0, 62, 63, 64, 65, 126, 127, 128, 8190, 8191, 8192, 8193, 16383}) do
    local before, after = string.rep("a", prefix), string.rep("z", 65) .. "\0"
    for _, vector in ipairs(vectors) do
        local encoded = string.char(unpack(vector[2]))
        local input = Text.nativeUtf16 and string.char(unpack(vector[1])) or encoded
        verify(before .. input .. after, before .. encoded .. after)
    end
end
local ascii = {}
for code = 0, 127 do ascii[#ascii + 1] = string.char(code) end
ascii = table.concat(ascii)
for _, length in ipairs({1, 63, 64, 65, 127, 128, 129, 2048, 8191, 8192, 8193, 16384, 16385}) do
    local input = string.rep(ascii, math.ceil(length / 128)):sub(1, length)
    verify(input, input)
    local points = {}
    assert(Text.toBytes(input, length, function(at, total)
        assert(total == length, "Pulses must report the original input length")
        points[#points + 1] = at
    end) == input)
    local expected = {}
    for first = 1, length, 8192 do
        local last = math.min(first + 8191, length)
        if last - first + 1 >= 128 then expected[#expected + 1] = last end
    end
    assert(#points == #expected, "ASCII encoding must preserve the existing pulse count")
    for index, point in ipairs(expected) do
        assert(points[index] == point, "ASCII encoding must preserve the existing pulse positions")
    end
end
assert(Text.toBytes("", 0) == "", "An empty string fits a zero-byte limit")
for _, invalid in ipairs({false, 0, {}}) do
    local encoded, failure = Text.toBytes(invalid)
    assert(encoded == nil and failure == "text must be a string", "Wrong input types must preserve the boundary failure")
end
for _, limit in ipairs({false, "1", -1, 0.5, math.huge, 0 / 0}) do
    local encoded, failure = Text.toBytes("a", limit)
    assert(encoded == nil and failure == "invalid text byte limit", "Invalid limits must preserve the boundary failure")
end
local malformed = Text.nativeUtf16 and {
    {55296}, {56319}, {56320}, {57343}, {55296, 65}, {56320, 55296},
} or {
    {128}, {192, 128}, {194}, {224, 159, 128}, {237, 160, 128},
    {240, 143, 191, 191}, {244, 144, 128, 128}, {245, 128, 128, 128}, {255},
}
for _, prefix in ipairs({0, 62, 63, 64, 65, 8191, 8192}) do
    for _, units in ipairs(malformed) do
        local input = string.rep("x", prefix) .. string.char(unpack(units))
        local encoded, failure = Text.toBytes(input)
        local expected = Text.nativeUtf16 and "invalid UTF-16 surrogate at unit " or "invalid UTF-8 at byte "
        assert(encoded == nil and failure == expected .. (prefix + 1), "Malformed input must keep its absolute failure position")
        cases = cases + 1
    end
end
local input = string.rep("a\0", 8192)
local calls, result = 0, nil
local job = Scheduler.job("ascii-cancellation", 6, "fixed", function(pulse)
    result = Text.toBytes(input, #input, function() calls = calls + 1; pulse() end)
    return result
end)
assert(not job.step(1).done and calls == 1, "ASCII encoding must yield after the first complete bounded window")
job.cancel()
local canceled = job.step(1000)
assert(canceled.done and canceled.error == "Cancelled" and calls == 1 and result == nil,
    "Cancellation must not resume or publish the remaining conversion")
print("TEXT_ASCII_INDEPENDENT_CASES", cases)
return "PASS independent UTF-8 bytes, NUL, 63/64/65 and8192 boundaries, limits, malformed input, exact ASCII pulses and cancellation"
