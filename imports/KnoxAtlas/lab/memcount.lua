-- Developer-only, never shipped. The container memory at 2,000 and at its limit, measured in the running game the way
-- tests/spec/memory.lua measures it in plain Lua: the same shape of container (12 kinds of item, a record that keeps what the game
-- keeps: its room, a building, one in four with food that rots and one in four looked at twice with a change), made through
-- Memory.observe, the mod's own record path (Watch.see calls it), with the game's own item names. Two figures for each size:
--   heap   what Kahlua's collectgarbage("count") says the JVM heap grew by (two collections before and after), the
--          one real measurement of what the memory costs, with the Java heap's own noise (the game runs its other threads);
--   priced the tables reachable from Memory counted and priced at the costs lab/membytes.lua measured (a table 115 bytes, 150 more when it
--          holds anything, a slot 76, a field 56 or 73 for a number, a string 63 and a byte a character, once by value), the figure
--          tests/spec/memory.lua prints as "in the game's table costs".
-- It resets the container memory (Memory.reset) before and after, so run it only in a lab world, and put what the world needs back.
--   tools/lab.py --root DIR lua - --timeout 600 < lab/memcount.lua
local Memory = require "KnoxAtlas/Memory"
local GAME = { table = 115, alloc = 150, slot = 76, fieldTrue = 56, fieldNumber = 73, string = 63, char = 1 }

local function heap() collectgarbage() collectgarbage() return collectgarbage("count") * 1024 end

local function priced(root)
    local seenTables, seenStrings = {}, {}
    local r = { tables = 0, fields = 0, numbers = 0, slots = 0, filled = 0, strings = 0, chars = 0 }
    local stack = {}
    local function visit(v)
        local t = type(v)
        if t == "table" then
            if not seenTables[v] then seenTables[v] = true stack[#stack + 1] = v end
        elseif t == "string" and not seenStrings[v] then
            seenStrings[v] = true
            r.strings, r.chars = r.strings + 1, r.chars + #v
        end
    end
    visit(root)
    while #stack > 0 do
        local tb = table.remove(stack)
        local n = #tb
        r.tables, r.slots = r.tables + 1, r.slots + n
        local any = false
        for k, v in pairs(tb) do
            any = true
            if not (type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)) then
                r.fields = r.fields + 1
                if type(v) == "number" then r.numbers = r.numbers + 1 end
            end
            visit(k) visit(v)
        end
        if any then r.filled = r.filled + 1 end
    end
    r.bytes = r.tables * GAME.table + r.filled * GAME.alloc + r.slots * GAME.slot + (r.fields - r.numbers) * GAME.fieldTrue + r.numbers * GAME.fieldNumber
        + r.strings * GAME.string + r.chars * GAME.char
    return r
end

-- The game's own item names (full types), the kinds a container holds.
local words = {}
do
    local all = getScriptManager():getAllItems()
    for i = 0, all:size() - 1 do words[#words + 1] = all:get(i):getFullName() end
end

local function container(i, at)
    local c, k = math.floor(i / 25), i % 25
    local items = {}
    for n = 1, 12 do items[words[(i * 7 + n * 13) % #words + 1]] = ZombRand(1, 10) end
    local record = { key = "k" .. i, x = (c % 40) * 300 + k * 10, y = math.floor(c / 40) * 300 + 5, z = 0, type = "crate", building = "b" .. math.floor(i / 6), room = "kitchen", rid = "r" .. i, items = items,
        count = 40, at = at or i / 3, name = nil, looted = false }
    if i % 4 == 1 then
        record.becomes = {}
        for n = 1, 4 do record.becomes[words[(i * 5 + n * 11) % #words + 1]] = words[(i * 3 + n * 17) % #words + 1] end
    end
    return record
end

local function again(i)
    local record = container(i, i / 3 + 20)
    local items = record.items
    local removed = 0
    for item in pairs(items) do
        if removed < 3 then items[item] = nil removed = removed + 1 end
    end
    items[words[(i * 29) % #words + 1]] = 2
    items[words[(i * 31) % #words + 1]] = 1
    return record
end

local out = { string.format("game item names: %d", #words) }
for _, n in ipairs({ 2000, Memory.LIMIT }) do
    Memory.reset()
    local base = priced(Memory)
    local before = heap()
    for i = 0, n - 1 do Memory.observe(container(i), true) end
    for i = 0, n - 1, 4 do Memory.observe(again(i), true) end
    local after = heap()
    local r = priced(Memory)
    local changes = 0
    for _, cell in pairs(Memory.cells) do for _, rec in pairs(cell) do if rec.change then changes = changes + 1 end end end
    out[#out + 1] = string.format("%5d containers (%d with a change): heap +%.2f MiB; priced %.2f MiB (%d tables, %d fields, %d slots, %d strings of %d bytes); the empty memory priced %.3f MiB; Memory.total %s",
        n, changes, (after - before) / 1048576, (r.bytes - base.bytes) / 1048576, r.tables - base.tables, r.fields - base.fields, r.slots - base.slots, r.strings - base.strings, r.chars - base.chars, base.bytes / 1048576, tostring(Memory.total))
end
Memory.reset()
return table.concat(out, "\n")
