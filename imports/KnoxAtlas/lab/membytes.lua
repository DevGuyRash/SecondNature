-- What a Kahlua table, an array slot, a hash field and a string cost in the running game, from the JVM's own
-- figures (developer-only, never shipped). Kahlua's collectgarbage("count") is the JVM's heap in use
-- (Runtime totalMemory - freeMemory, in KiB) and collectgarbage() runs the JVM's collector (read in the game: a
-- table of 200,000 empty tables moved "count" by about 400 bytes each).
--   python3 tools/lab.py --root <lab> lua - --timeout 600 < lab/membytes.lua
-- Each case builds `n` copies, kept in one array; the heap is collected before and after, and the figure is the
-- difference over the copies, less the array slot that holds each copy (measured the same way, with `true`).
local function heap() collectgarbage() collectgarbage() return collectgarbage("count") * 1024 end

local function perCopy(n, build)
    local before = heap()
    local keep = {}
    for i = 1, n do keep[i] = build(i) end
    local after = heap()
    keep = nil
    return (after - before) / n
end

local slot = perCopy(200000, function() return true end)

local function median(list) table.sort(list) return list[2] end -- of three runs
local function run(n, build)
    local r = {}
    for k = 1, 3 do r[k] = perCopy(n, build) - slot end
    local lo, hi = math.min(r[1], r[2], r[3]), math.max(r[1], r[2], r[3])
    return median({ r[1], r[2], r[3] }), lo, hi
end

local out = { string.format("holder slot (an array of true): %.1f bytes", slot) }
local function say(label, n, build)
    local m, lo, hi = run(n, build)
    out[#out + 1] = string.format("%-46s %8.1f  (runs %.1f .. %.1f)", label, m, lo, hi)
    return m
end

local e = say("(1) empty table", 100000, function() return {} end)

local slots = {}
for _, N in ipairs({ 1, 4, 16, 64 }) do
    slots[N] = say("(2) table with t[i]=i, N=" .. N, math.floor(400000 / (N + 2)), function() local t = {} for i = 1, N do t[i] = i end return t end)
end
local slotsTrue = {}
for _, N in ipairs({ 1, 64 }) do
    slotsTrue[N] = say("(2b) table with t[i]=true, N=" .. N, math.floor(400000 / (N + 2)), function() local t = {} for i = 1, N do t[i] = true end return t end)
end

local names = {}
for j = 1, 12 do names[j] = "field_" .. string.format("%02d", j) end
local const = {}
for _, N in ipairs({ 1, 4, 12 }) do
    const[N] = say("(3) constant interned keys, v=true, N=" .. N, math.floor(400000 / (N + 2)), function() local t = {} for j = 1, N do t[names[j]] = true end return t end)
end
local constNum = {}
for _, N in ipairs({ 1, 12 }) do
    constNum[N] = say("(3b) constant keys, v=number, N=" .. N, math.floor(400000 / (N + 2)), function(i) local t = {} for j = 1, N do t[names[j]] = i + j end return t end)
end
local fresh = {}
for _, N in ipairs({ 1, 4, 12 }) do
    fresh[N] = say("(4) fresh distinct keys per copy, v=true, N=" .. N, math.floor(300000 / (N + 4)), function(i) local t = {} for j = 1, N do t["f" .. i .. "_" .. j] = true end return t end)
end

local s10 = say("(5) string of 10 characters", 200000, function(i) return string.format("%010d", i) end)
local s30 = say("(5) string of 30 characters", 200000, function(i) return string.format("%030d", i) end)

out[#out + 1] = ""
out[#out + 1] = string.format("fitted per table (empty): %.0f bytes", e)
out[#out + 1] = string.format("fitted per array slot, number values: %.1f bytes ((N=64 - N=1) / 63); with true: %.1f", (slots[64] - slots[1]) / 63, (slotsTrue[64] - slotsTrue[1]) / 63)
out[#out + 1] = string.format("fitted table with one array slot beyond empty: %.0f bytes (the first slot grows the array part)", slots[1] - e)
out[#out + 1] = string.format("fitted per hash field, constant keys, v=true: %.1f bytes ((N=12 - N=1) / 11); N=4 vs N=1: %.1f; with number values: %.1f", (const[12] - const[1]) / 11, (const[4] - const[1]) / 3, (constNum[12] - constNum[1]) / 11)
out[#out + 1] = string.format("table with one constant field beyond empty: %.0f bytes", const[1] - e)
out[#out + 1] = string.format("fitted per hash field, fresh keys: %.1f bytes ((N=12 - N=1) / 11); N=4 vs N=1: %.1f", (fresh[12] - fresh[1]) / 11, (fresh[4] - fresh[1]) / 3)
out[#out + 1] = string.format("so a fresh key string costs about %.1f bytes over a constant one (field with fresh key minus field with constant key)", (fresh[12] - fresh[1]) / 11 - (const[12] - const[1]) / 11)
out[#out + 1] = string.format("fitted per string: 10 characters %.1f, 30 characters %.1f; per character (30 - 10) / 20 = %.2f; fixed part %.1f", s10, s30, (s30 - s10) / 20, s10 - 10 * (s30 - s10) / 20)
return table.concat(out, "\n")
