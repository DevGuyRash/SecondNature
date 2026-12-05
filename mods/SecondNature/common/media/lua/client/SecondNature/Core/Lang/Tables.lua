-- Table helpers. Kahlua has no next(), so emptiness is a pairs() walk.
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

-- A Lua array from a Java list (size/get, 0-based) or from a Lua array; nil and missing lists give {}. Entries that
-- are nil are left out, so the result has no holes.
function Tables.list(source)
    local out = {}
    if source == nil then return out end
    if type(source) == "table" and source.size == nil then
        for i = 1, #source do
            if source[i] ~= nil then out[#out + 1] = source[i] end
        end
        return out
    end
    local ok, size = pcall(source.size, source)
    size = ok and tonumber(tostring(size)) or 0
    for i = 0, size - 1 do
        local got, v = pcall(source.get, source, i)
        if got and v ~= nil then out[#out + 1] = v end
    end
    return out
end

return Tables
