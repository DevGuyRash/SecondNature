local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local Sort = require "SecondNature/Core/Lang/Sort"

local function before(x, y) return x.k < y.k end
local function ids(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = v.id end
    return out
end

-- Stability, worked by hand: keys 2,1,2,1,2 with ids a..e; equals keep their input order.
local list = {{k=2,id="a"},{k=1,id="b"},{k=2,id="c"},{k=1,id="d"},{k=2,id="e"}}
Sort.sort(list, before)
S.same(ids(list), {"b","d","a","c","e"}, "stable ties")

-- Defaults: plain values with <, and the list is returned.
local numbers = {5, 3, 9, 1, 3}
S.eq(Sort.sort(numbers), numbers, "returns the list")
S.same(numbers, {1, 3, 3, 5, 9}, "default order")
S.same(Sort.sort({}), {}, "empty")
S.same(Sort.sort({4}), {4}, "single")
S.same(Sort.sort({2, 1}), {1, 2}, "pair")

-- Against an insertion-sort reference written here, for every length 0..40 (not a power of two on purpose).
local seed = 12345
local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648; return seed % n end
for n = 0, 40 do
    local input, reference = {}, {}
    for i = 1, n do input[i] = {k = rnd(5), id = i} end
    for i = 1, n do
        local at = #reference + 1
        while at > 1 and reference[at - 1].k > input[i].k do at = at - 1 end
        table.insert(reference, at, input[i])
    end
    local copy = {}
    for i = 1, n do copy[i] = input[i] end
    Sort.sort(copy, before)
    S.same(ids(copy), ids(reference), "matches the stable reference, n=" .. n)
end

-- Ordered, reversed and all-equal input of 1024 must not be quadratic: a merge sort needs at most n*log2(n) comparisons
-- (10240); the quadratic quicksort the game's table.sort becomes needs about n*n/2 (524288).
local function counted(build)
    local input, count = {}, 0
    for i = 1, 1024 do input[i] = build(i) end
    Sort.sort(input, function(x, y) count = count + 1; return x < y end)
    for i = 2, 1024 do S.check(input[i - 1] <= input[i], "sorted at " .. i) end
    return count
end
S.check(counted(function(i) return i end) <= 10240, "ordered input is not quadratic")
S.check(counted(function(i) return 1025 - i end) <= 10240, "reversed input is not quadratic")
S.check(counted(function() return 7 end) <= 10240, "equal input is not quadratic")

-- Ties come out the same whatever the interpreter: less is called only as less(right, left), never an equal-key
-- inconsistency, so a comparator that is a strict weak order gives the order of the reference above. A comparator
-- that reports equals as "not less" in both directions must still leave them in input order.
local ties = {}
for i = 1, 30 do ties[i] = {k = i % 3, id = i} end
Sort.sort(ties, before)
local last = {}
for _, v in ipairs(ties) do
    if last[v.k] then S.check(last[v.k] < v.id, "ties of key " .. v.k .. " in input order") end
    last[v.k] = v.id
end

-- The stepped form: nothing happens until stepped; each step does at most its budget; it ends with true, and
-- finishes the same sort.
local jobList = {}
for i = 1, 100 do jobList[i] = {k = (i * 37) % 11, id = i} end
local step, calls = Sort.job(jobList, before), 0
S.eq(jobList[1].id, 1, "job does nothing until stepped")
while not step(10) do calls = calls + 1; S.check(calls < 1000, "job terminates") end
S.check(calls > 5, "job took several steps")
local expected = {}
for i = 1, 100 do expected[i] = {k = (i * 37) % 11, id = i} end
Sort.sort(expected, before)
S.same(ids(jobList), ids(expected), "job gives the sort's order")
S.eq(step(10), true, "a finished job stays finished")
local tiny = Sort.job({1}, nil)
S.eq(tiny(1), true, "a one-element job is done at once")
-- A budget of one move at a time still gets there.
local small = {3, 1, 2}
local one = Sort.job(small)
local guard = 0
while not one(1) do guard = guard + 1; S.check(guard < 100, "one move at a time terminates") end
S.same(small, {1, 2, 3}, "one move at a time")

-- The pause hook: called between moves, and the order is unchanged.
local paused, withPause = 0, {}
for i = 1, 20 do withPause[i] = {k = i % 4, id = i} end
local plain = {}
for i = 1, 20 do plain[i] = withPause[i] end
Sort.sort(plain, before)
Sort.sort(withPause, before, function() paused = paused + 1 end)
S.check(paused >= 20, "pause is called between moves")
S.same(ids(withPause), ids(plain), "pause does not change the order")

-- sortBy: keys computed once; up to three keys in turn; stable.
local keyCalls = 0
local people = {{n="b",a=2},{n="a",a=2},{n="c",a=1},{n="d",a=2}}
Sort.sortBy(people, function(p) keyCalls = keyCalls + 1; return p.a end)
S.eq(keyCalls, 4, "one key call per value")
S.same((function() local o = {} for i, p in ipairs(people) do o[i] = p.n end return o end)(), {"c","b","a","d"}, "sortBy stable")
local rows = {{1,"b",3},{1,"a",9},{0,"z",1},{1,"a",2}}
Sort.sortBy(rows, function(r) return r[1], r[2], r[3] end)
S.eq(rows[1][2], "z", "first key")
S.eq(rows[2][3], 2, "third key breaks the tie")
S.eq(rows[3][3], 9, "then the larger third key")
S.eq(rows[4][2], "b", "second key")
S.same(Sort.sortBy({3, 1, 2}), {1, 2, 3}, "sortBy without a key sorts the values")
print("PASS core/lang/sort")
