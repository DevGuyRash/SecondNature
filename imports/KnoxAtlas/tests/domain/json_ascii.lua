local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end
local Text = require "KnoxAtlas/Text"
local Json = require "KnoxAtlas/Json"
local escapes = {[8] = "\\b", [9] = "\\t", [10] = "\\n", [12] = "\\f", [13] = "\\r", [34] = '\\"', [92] = "\\\\"}
for code = 0, 127 do
    local char = string.char(code)
    local expected = escapes[code] or (code < 32 and string.format("\\u%04x", code)) or char
    assert(Text.toBytes(char, 1) == char and Text.fromBytes(char, 1) == char,
        "text must preserve every ASCII code including NUL and DEL")
    assert(Json.encode(char) == '"' .. expected .. '"', "JSON must encode the specified ASCII character")
    assert(Json.decode('"' .. expected .. '"') == char, "JSON must decode the specified ASCII character")
    if code < 32 then
        local value, failure = Json.decode('"' .. char .. '"')
        assert(not value and failure:find("unescaped string control", 1, true), "raw JSON controls must fail")
    end
end

local prefix = string.rep("a", 8193)
for _, code in ipairs({128, 233, 256, 20013, 65536, 1114111}) do
    local char = assert(Text.fromCodepoint(code))
    local bytes = assert(Text.toBytes(char))
    local text = prefix .. char .. "z"
    assert(Text.toBytes(text) == prefix .. bytes .. "z", "a late non-ASCII scalar must enter strict conversion")
    assert(Text.fromBytes(prefix .. bytes .. "z") == text, "a late UTF-8 scalar must restore public text")
    assert(Json.decode(assert(Json.encode(text))) == text, "a late Unicode scalar must survive JSON fallback")
    assert(Json.decode('"' .. text .. '"') == text, "literal Unicode must survive JSON fallback")
end
for _, carrier in ipairs({string.char(128), string.char(192, 128), string.char(224, 159, 128),
    string.char(237, 160, 128), string.char(244, 144, 128, 128), string.char(255)}) do
    local value, failure = Text.fromBytes(prefix .. carrier)
    assert(not value and failure:find("invalid UTF-8", 1, true), "late malformed UTF-8 must fail")
end
if Text.nativeUtf16 then
    for _, unit in ipairs({55296, 56319, 56320, 57343}) do
        local value, failure = Text.toBytes(prefix .. string.char(unit))
        assert(not value and failure:find("UTF-16 surrogate", 1, true), "late unmatched UTF-16 must fail")
    end
    local value, failure = Text.fromBytes(prefix .. string.char(256))
    assert(not value and failure:find("invalid UTF-8", 1, true), "carrier units above 255 must fail")
end
for _, suffix in ipairs({'\\n"', '\\u00e9"', '\\ud801\\udc00"', '\\"z"', '\\\\z"'}) do
    local json = '"' .. prefix .. suffix
    local text = assert(Json.decode(json))
    assert(Json.decode(assert(Json.encode(text))) == text, "late JSON escapes must preserve strict fallback")
end
for _, suffix in ipairs({'\\uD800"', '\\uDC00"', '\\uD800\\u0041"', '\\x"', '\\uZZZZ"'}) do
    local value, failure = Json.decode('"' .. prefix .. suffix)
    assert(not value and failure, "late invalid JSON escapes must fail")
end
for _, text in ipairs({'"12345678"', '"12345678', '"1234567\\n"', '"1234567\\u00e9"'}) do
    local value, failure = Json.decode(text, {maxString = 7})
    assert(not value and failure:find("string limit", 1, true), "ASCII and fallback must enforce decoded byte caps")
end
assert(Json.decode('"1234567"', {maxString = 7}) == "1234567", "an exact ASCII string cap must pass")
local unfinished, unfinishedFailure = Json.decode('"1234567', {maxString = 7})
assert(not unfinished and unfinishedFailure:find("unterminated string", 1, true), "an unfinished exact-length string must fail")

for _, job in ipairs({Json.decodeJob('"' .. prefix .. '"'), Json.encodeJob(prefix)}) do
    local checks = 0
    local state = job.step(100000, {deadline = 0, clock = function() checks = checks + 1; return 1 end})
    assert(not state.done and checks == 1, "a native ASCII scan must stop at its first expired deadline checkpoint")
    job.cancel()
    state = job.step(100000)
    assert(state.done and state.error == "cancelled" and not state.result, "a native ASCII scan must remain cancellable")
end
print("PASS all 128 ASCII characters, bounded scans, strict late Unicode, escapes, limits, deadlines and cancellation")
return "PASS JSON ASCII run contract"
