-- Counts kept as one string: a map of names to whole counts, "|bedroom=2|kitchen=1|", where a table of them costs a table and
-- a field each in the game. What a remembered container holds (World/Memory) and the rooms of a building (World/Buildings) are
-- kept this way.
local Sort = require "SecondNature/Core/Lang/Sort"
local Counts = {}

-- A map of names to whole counts kept as one string, "|bedroom=2|kitchen=1|" (the names in order, a bar either side so that a
-- name is found by the bar and the name and an equals sign), where a table of them costs a table and a field each in the game
-- (docs/developing.md, Memory budget). nil when a name or a count cannot be kept in one (a bar or an equals sign in a name, a
-- count that is not a whole number from 0 to 999,999,999): the caller keeps the table. "" is a map with nothing in it.
function Counts.packCounts(map)
    local out = {}
    for name, n in pairs(map) do
        if type(name) ~= "string" or string.find(name, "[=|]") or type(n) ~= "number" or n ~= math.floor(n) or n < 0 or n >= 1e9 then return nil end
        out[#out + 1] = name .. "=" .. tostring(n)
    end
    if #out == 0 then return "" end
    Sort.sort(out, Sort.lower, nil)
    return "|" .. table.concat(out, "|") .. "|"
end

-- The table for the question that needs the whole (made to be thrown away).
function Counts.unpackCounts(packed)
    local map = {}
    for name, n in string.gmatch(packed, "|([^|=]+)=(%d+)") do map[name] = tonumber(n) end
    return map
end

-- One count of a packed map (0 if it is not in it), without making a table.
function Counts.packedCount(packed, name)
    local _, at = string.find(packed, "|" .. name .. "=", 1, true)
    if not at then return 0 end
    return tonumber(string.match(packed, "^%d+", at + 1)) or 0
end

-- How many names a packed map holds.
function Counts.packedSize(packed)
    local n = 0
    for _ in string.gmatch(packed, "|([^|=]+)=") do n = n + 1 end
    return n
end

return Counts
