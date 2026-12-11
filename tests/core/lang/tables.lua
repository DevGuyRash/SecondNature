local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local Tables = require "SecondNature/Core/Lang/Tables"

-- copy: deep, independent, cycle-safe, sharing kept.
local shared = {1}
local original = {a = {b = {c = 1}}, s1 = shared, s2 = shared, [{}] = "tablekey"}
original.self = original
local copy = Tables.copy(original)
S.check(copy ~= original and copy.a ~= original.a and copy.a.b ~= original.a.b, "copy is deep")
S.eq(copy.a.b.c, 1, "copy keeps values")
copy.a.b.c = 2
S.eq(original.a.b.c, 1, "copy is independent")
S.eq(copy.self, copy, "copy keeps a cycle pointing at the copy")
S.eq(copy.s1, copy.s2, "copy keeps sharing")
S.check(copy.s1 ~= shared, "shared member is copied too")
S.eq(Tables.copy(5), 5, "copy of a number")
S.eq(Tables.copy("x"), "x", "copy of a string")
S.eq(Tables.copy(nil), nil, "copy of nil")

-- keys, count, isEmpty.
S.eq(Tables.count({}), 0, "count empty")
S.eq(Tables.count({1, 2, x = 3}), 3, "count mixed")
S.check(Tables.isEmpty({}), "isEmpty empty")
S.check(not Tables.isEmpty({false}), "isEmpty with a false value")
S.eq(#Tables.keys({a = 1, b = 2, 3}), 3, "keys")

-- sortedKeys: numbers by value (10 after 9), then text by text.
S.same(Tables.sortedKeys({[10] = 1, [9] = 1, [2] = 1, b = 1, a = 1, [-1] = 1}), {-1, 2, 9, 10, "a", "b"}, "sortedKeys")

-- list: Java list (0-based size/get, size as a Java Integer), Lua array, nil, throwing list.
local function javaInt(n) return setmetatable({}, {__tostring = function() return tostring(n) end}) end
local function javaList(...)
    local items = {...}
    return {size = function() return javaInt(#items) end, get = function(_, i) return items[i + 1] end}
end
S.same(Tables.list(javaList("a", "b", "c")), {"a", "b", "c"}, "list of a Java list")
S.same(Tables.list(javaList()), {}, "list of an empty Java list")
S.same(Tables.list(nil), {}, "list of nil")
S.same(Tables.list(false), {}, "list of false")
S.same(Tables.list({"x", "y"}), {"x", "y"}, "list of a Lua array")
local source = {"x"}
S.check(Tables.list(source) ~= source, "list of a Lua array is a copy")
S.same(Tables.list({size = function() error("java") end}), {}, "list whose size throws")
local halfBroken = {size = function() return 3 end, get = function(_, i) if i == 1 then error("java") end return i end}
S.same(Tables.list(halfBroken), {0, 2}, "list skips an entry whose get throws")
-- size: a Java list's size (a Java Integer), a Lua array's length, 0 for nil, a throwing list and a bad size.
S.eq(Tables.size(javaList("a", "b")), 2, "size of a Java list")
S.eq(Tables.size({"x", "y", "z"}), 3, "size of a Lua array")
S.eq(Tables.size(nil), 0, "size of nil")
S.eq(Tables.size({size = function() error("java") end}), 0, "size of a list whose size throws")
S.eq(Tables.size({size = function() return "x" end}), 0, "size that is not a number")
-- pack: the count survives a nil in the middle.
local packed = Tables.pack(1, nil, 3, nil)
S.eq(packed.n, 4, "pack counts every argument")
S.eq(packed[3], 3, "pack keeps the positions")
S.eq(Tables.pack().n, 0, "pack of nothing")

S.eq(Tables.indexOf({"a", "b", "c"}, "b"), 2, "indexOf finds the first")
S.eq(Tables.indexOf({"a", "b", "b"}, "b"), 2, "indexOf finds the first of two")
S.eq(Tables.indexOf({"a"}, "z"), nil, "indexOf of a missing value is nil")
local moved = {"a", "b", "c", "d"}
S.eq(Tables.move(moved, 1, 3), true, "move reports a move")
S.same(moved, {"b", "c", "a", "d"}, "move takes the element to its new place")
S.eq(Tables.move(moved, 4, 99), false, "moving the last one past the end changes nothing")
S.eq(Tables.move(moved, 0, 2), false, "moving from outside the list does nothing")
S.eq(Tables.move(moved, 2, 0), true, "a target before the start is the start")
S.same(moved, {"c", "b", "a", "d"}, "move to the front")
print("PASS core/lang/tables")
-- shallow: the fields themselves, not their tables.
local inner = {1}
local flat = Tables.shallow({a = inner, b = 2})
S.check(flat.a == inner and flat.b == 2, "shallow keeps the fields, sharing the tables inside")
local into = {a = 1, b = 2}
S.check(Tables.assign(into, {b = 3, c = 4}) == into and into.a == 1 and into.b == 3 and into.c == 4, "assign sets the fields of the second on the first and returns the first")
S.check(Tables.shallow({}) ~= nil, "shallow of nothing is a new empty table")
