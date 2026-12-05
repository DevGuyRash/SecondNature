-- Text the player types and text the module shows: coordinates, distances, durations, and counts kept as one string.
local Num = require "SecondNature/Core/Lang/Num"
local Text = require "SecondNature/Core/Lang/Text"
local Sort = require "SecondNature/Core/Lang/Sort"

local Format = {}

-- Coordinates typed by the player: "10835, 10144", "10835 10144", "x:10835 y:10144",
-- with an optional floor as a third number ("10835,10144,1" or "z:1"). Returns x, y and
-- z (nil when not given), or nil when the text is anything else.
function Format.parseCoords(text)
    if type(text) ~= "string" then return nil end
    local t = string.lower(Text.trim(text))
    if string.find(t, "%-%-") then return nil end
    -- One pair of matching brackets around the whole may be there; none inside.
    local inner = string.match(t, "^%(%s*(.-)%s*%)$") or string.match(t, "^%[%s*(.-)%s*%]$")
    t = inner or t
    if string.find(t, "[%(%)%[%]]") then return nil end
    local x, y, z
    if string.find(t, "[xyz]%s*[:=]") then
        -- Labelled: each of x, y (and z) once, in any order, and nothing else.
        local seen, rest = {}, t
        for label, v in string.gmatch(t, "([xyz])%s*[:=]%s*(%-?%d+)") do
            if seen[label] then return nil end
            seen[label] = tonumber(v)
        end
        rest = string.gsub(rest, "[xyz]%s*[:=]%s*%-?%d+", " ")
        if string.find(rest, "[^%s,;]") then return nil end
        x, y, z = seen.x, seen.y, seen.z
        if not x or not y then return nil end
    else
        t = string.gsub(t, "[,;]", " ")
        -- Nothing but numbers and spaces may be left.
        if string.find(t, "[^%d%s%-]") then return nil end
        local n = {}
        for v in string.gmatch(t, "%S+") do
            if not string.match(v, "^%-?%d+$") then return nil end
            n[#n + 1] = tonumber(v)
        end
        if #n < 2 or #n > 3 then return nil end
        x, y, z = n[1], n[2], n[3]
    end
    if not Num.integer(x, 0, 100000) or not Num.integer(y, 0, 100000) then return nil end
    if z ~= nil and not Num.integer(z, -32, 31) then return nil end
    return x, y, z
end

-- One tile is one metre.
function Format.distance(tiles, imperial)
    if imperial then
        local feet = tiles * 3.28084
        if feet < 1000 then return tostring(Num.round(feet / 10) * 10) .. " ft" end
        return string.format("%.1f mi", tiles / 1609.34)
    end
    if tiles < 1000 then return tostring(Num.round(tiles / 5) * 5) .. " m" end
    return string.format("%.1f km", tiles / 1000)
end

function Format.duration(seconds)
    local s = Num.round(seconds)
    if s < 60 then return tostring(s) .. " s" end
    local m = Num.round(s / 60)
    if m < 60 then return tostring(m) .. " min" end
    return string.format("%d h %02d min", math.floor(m / 60), m % 60)
end

-- A map of names to whole counts kept as one string, "|bedroom=2|kitchen=1|" (the names in order, a bar either side so that a
-- name is found by the bar and the name and an equals sign), where a table of them costs a table and a field each in the game
-- (docs/developing.md, Memory budget). nil when a name or a count cannot be kept in one (a bar or an equals sign in a name, a
-- count that is not a whole number from 0 to 999,999,999): the caller keeps the table. "" is a map with nothing in it.
function Format.packCounts(map)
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
function Format.unpackCounts(packed)
    local map = {}
    for name, n in string.gmatch(packed, "|([^|=]+)=(%d+)") do map[name] = tonumber(n) end
    return map
end

-- One count of a packed map (0 if it is not in it), without making a table.
function Format.packedCount(packed, name)
    local _, at = string.find(packed, "|" .. name .. "=", 1, true)
    if not at then return 0 end
    return tonumber(string.match(packed, "^%d+", at + 1)) or 0
end

-- How many names a packed map holds.
function Format.packedSize(packed)
    local n = 0
    for _ in string.gmatch(packed, "|([^|=]+)=") do n = n + 1 end
    return n
end

return Format
