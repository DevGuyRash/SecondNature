local Json = require "KnoxAtlas/Json"
local BeforeJson = require "Before/Json"
local Text = require "KnoxAtlas/Text"
local BeforeText = require "Before/Text"
local cases = 0
local function decode(input, options)
    local before, beforeFailure = BeforeJson.decode(input, options)
    local after, afterFailure = Json.decode(input, options)
    assert(before == after and beforeFailure == afterFailure, "strict decoding must retain exact values and failures")
    cases = cases + 1
end
local function encode(input, options)
    local before, beforeFailure = BeforeJson.encode(input, options)
    local after, afterFailure = Json.encode(input, options)
    assert(before == after and beforeFailure == afterFailure, "strict encoding must retain exact bytes and failures")
    cases = cases + 1
end
for code = 0, 127 do
    local char = string.char(code)
    encode(char)
    decode('"' .. char .. '"')
end
for _, prefix in ipairs({"", string.rep("a", 8193)}) do
    for _, suffix in ipairs({'"', '\\n"', '\\u00e9"', '\\ud801\\udc00"', '\\"z"', '\\\\z"',
        '\\uD800"', '\\uDC00"', '\\uD800\\u0041"', '\\x"', '\\uZZZZ"', '\\', ""}) do
        decode('"' .. prefix .. suffix)
    end
    for _, code in ipairs({128, 233, 256, 20013, 65536, 1114111}) do
        local text = prefix .. assert(Text.fromCodepoint(code))
        encode(text)
        decode('"' .. text .. '"')
    end
    for _, carrier in ipairs({string.char(128), string.char(192, 128), string.char(224, 159, 128),
        string.char(237, 160, 128), string.char(244, 144, 128, 128), string.char(255), string.char(256)}) do
        local before, beforeFailure = BeforeText.fromBytes(prefix .. carrier)
        local after, afterFailure = Text.fromBytes(prefix .. carrier)
        assert(before == after and beforeFailure == afterFailure, "strict carrier conversion must retain exact failures")
        cases = cases + 1
    end
end
for limit = 1, 12 do
    for length = 0, 14 do
        local text = string.rep("a", length)
        encode(text, {maxString = limit})
        decode('"' .. text .. '"', {maxString = limit})
        decode('"' .. text, {maxString = limit})
        decode('"' .. text .. '\\u00e9"', {maxString = limit})
    end
end
print("PASS baseline/current exact ASCII and strict fallback equivalence cases=" .. cases)
return "PASS native JSON ASCII baseline equivalence"
