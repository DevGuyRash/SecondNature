if package and debug then
    local source = debug.getinfo(1, "S").source:sub(2)
    local root = source:match("^(.*)/tests/domain/query_errors%.lua$") or "."
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Query = require "KnoxAtlas/Query"
local Regex = require "KnoxAtlas/Regex"
local JobBoundary = require "KnoxAtlas/JobBoundary"
local nativeError, errorCalls = error, 0
error = function(message, level)
    errorCalls = errorCalls + 1
    return nativeError(message, level)
end

local invalid = {
    {"(", "Expected a field, search term or group at byte 2"},
    {")", "Expected a field, search term or group at byte 1"},
    {"()", "Expected a field, search term or group at byte 2"},
    {"NOT", "Expected a field, search term or group at byte 4"},
    {"kind =", "Expected a string, number or boolean at byte 7"},
    {"kind IN", "Expected ( at byte 8"},
    {"kind IN ()", "Expected a string, number or boolean at byte 10"},
    {"kind IN (item,)", "Expected a string, number or boolean at byte 15"},
    {"kind IN (item", "Expected ) at byte 14"},
    {"kind IS", "IS requires UNKNOWN, NULL or KNOWN at byte 8"},
    {"kind IS NOT", "IS requires UNKNOWN, NULL or KNOWN at byte 12"},
    {"TEXT()", "Expected string at byte 6"},
    {"TEXT(item)", "Expected string at byte 6"},
    {'PHRASE("a"', "Expected ) at byte 11"},
    {"ANY()", "Expected a field, search term or group at byte 5"},
    {"ALL(a,)", "Expected a field, search term or group at byte 7"},
    {"ALL(a) WITHIN", "Expected word at byte 14"},
    {"ANY(a) WITHIN moon", "WITHIN requires entity, container, room, building, area or route at byte 19"},
    {"kind MATCHES item", "Expected regex at byte 14"},
    {"kind = item AND", "Expected a field, search term or group at byte 16"},
    {"kind = item OR", "Expected a field, search term or group at byte 15"},
    {"(kind = item", "Expected ) at byte 13"},
    {"kind = item other", "Unexpected token at byte 13; use AND or OR between expressions"},
    {"!", "Use NOT or != at byte 1"},
    {'"unterminated', "Unclosed string at byte 1"},
    {'"a\\q"', "Unsupported string escape at byte 4"},
    {"name MATCHES /unterminated", "Unclosed /regex/ at byte 14"},
    {"name MATCHES /(a)\\1/", "Backreferences are unsupported; use repeated literals or an alternation at byte 6 at byte 21"},
    {"name MATCHES /[z-a]/", "Reversed character-class range at byte 5 at byte 21"},
    {"name MATCHES /a/g", "Unsupported regex flag 'g'; use i, m or s at byte 18"},
    {"name MATCHES /a{129}/", "Repetition count exceeds the limit at byte 6 at byte 22"},
    {"name MATCHES /(a/", "Unclosed group at byte 3 at byte 18"},
    {"name MATCHES /a**/", "Repeated repetition operators are unsupported at byte 3 at byte 19"},
    {string.rep("a ", 2049), "Query exceeds the token limit"},
    {string.rep("(", 65) .. "a" .. string.rep(")", 65), "Query nesting exceeds the limit at byte 65"},
    {string.rep("NOT ", 65) .. "a", "Query nesting exceeds the limit at byte 261"},
    {string.rep("a OR ", 1023) .. "a", "Query exceeds the expression limit at byte 5117"}
}

local function checkQueries()
    for _, example in ipairs(invalid) do
        local ast, message = Query.parse(example[1])
        assert(ast == nil and message == example[2], tostring(message))
        local valid, validError = Query.parse("kind = item AND name MATCHES /axe|hammer/i")
        assert(valid and validError == nil and valid.type == "and" and #valid.children == 2)
        assert(valid.children[1].field == "kind" and valid.children[1].value.value == "item")
        assert(valid.children[2].op == "matches" and valid.children[2].flags == "i")
    end
    local program, message = Regex.compile("a{128}", "", {maxStates = 16})
    assert(program == nil and message == "Compiled regex exceeds the state limit at byte 7", message)
    return true
end

assert(checkQueries())
local caller = JobBoundary.create(checkQueries)
local ok, result = JobBoundary.resume(caller)
assert(ok and result == true and coroutine.status(caller) == "dead")
assert(errorCalls == 0, "invalid queries must not invoke native error()")

error = nativeError

print("PASS query errors: exact messages, no native exceptions, recovery and nested callers")
