-- Table helpers. Kahlua has no next(), so emptiness is a pairs() walk.
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"

local Tables = {}

-- A deep copy; shared and cyclic references stay shared and cyclic in the copy. Metatables are not copied.
function Tables.copy(value, seen)
    if type(value) ~= "table" then return value end
    seen = seen or {}
    if seen[value] then return seen[value] end
    local out = {}
    seen[value] = out
    for k, v in pairs(value) do out[Tables.copy(k, seen)] = Tables.copy(v, seen) end
    return out
end

-- Sets every field of `from` on `into` (what is not in `from` stays) and returns `into`.
function Tables.assign(into, from)
    for key, value in pairs(from) do into[key] = value end
    return into
end

-- A copy of the table's own fields, one level deep.
function Tables.shallow(t) return Tables.assign({}, t) end

function Tables.keys(t)
    local out = {}
    for k in pairs(t) do out[#out + 1] = k end
    return out
end

-- Keys in a fixed order: numbers by value, then everything else by its text.
function Tables.sortedKeys(t)
    return Sort.sort(Tables.keys(t), function(a, b)
        local na, nb = type(a) == "number", type(b) == "number"
        if na and nb then return a < b end
        if na ~= nb then return na end
        return tostring(a) < tostring(b)
    end)
end

function Tables.count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

function Tables.isEmpty(t)
    for _ in pairs(t) do return false end
    return true
end

-- The position of the first element equal to `value`, or nil.
function Tables.indexOf(list, value)
    for i = 1, #list do
        if list[i] == value then return i end
    end
    return nil
end

-- Moves list[from] so that it ends up at index `to` (kept within the list). False when nothing moved.
function Tables.move(list, from, to)
    if from < 1 or from > #list then return false end
    to = math.max(1, math.min(#list, to))
    if from == to then return false end
    table.insert(list, to, table.remove(list, from))
    return true
end

-- A Lua array from a Java list (size/get, 0-based) or from a Lua array; nil and missing lists give {}. Entries that
-- are nil are left out, so the result has no holes.
function Tables.list(source)
    local out = {}
    local kind = type(source)
    if source == nil or kind == "boolean" or kind == "number" or kind == "string" then return out end
    if type(source) == "table" and source.size == nil then
        for i = 1, #source do
            if source[i] ~= nil then out[#out + 1] = source[i] end
        end
        return out
    end
    local ok, size = pcall(source.size, source)
    size = ok and Num.of(size, 0) or 0
    for i = 0, size - 1 do
        local got, v = pcall(source.get, source, i)
        if got and v ~= nil then out[#out + 1] = v end
    end
    return out
end

-- The length of a Java list (its size) or a Lua array; nil, a list with no usable size and anything else give 0.
function Tables.size(list)
    if list == nil then return 0 end
    if type(list) == "table" and list.size == nil then return #list end
    local n = Num.of(Safe.call(list, "size"), 0)
    return n == n and n >= 0 and n or 0
end

-- The arguments as a table with their count in `n`, so nils in the middle are kept (`table.unpack(t, 1, t.n)` in Lua).
function Tables.pack(...) return { n = select("#", ...), ... } end

return Tables
