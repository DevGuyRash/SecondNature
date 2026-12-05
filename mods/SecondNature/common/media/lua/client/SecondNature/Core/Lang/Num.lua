-- Numbers from the game: Java Integers arrive as userdata, so they are converted through their text.
local Num = {}

-- A Lua number from a number, a Java number or a numeric string; `fallback` (nil by default) for anything else.
function Num.of(value, fallback)
    if type(value) == "number" then return value end
    if value == nil then return fallback end
    local number = tonumber(tostring(value))
    if number == nil then return fallback end
    return number
end

-- A real number (not NaN or infinite), within lo..hi where those are given.
function Num.finite(value, lo, hi)
    if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then return false end
    return (lo == nil or value >= lo) and (hi == nil or value <= hi)
end

-- A whole number within lo..hi; by default what a Java int holds, which is what the game's native indexes and ids take.
function Num.integer(value, lo, hi)
    if not Num.finite(value, lo or -2147483648, hi or 2147483647) then return false end
    return value == math.floor(value)
end

function Num.clamp(value, lo, hi)
    if value < lo then return lo end
    if value > hi then return hi end
    return value
end

-- To the nearest whole number, halves upward.
function Num.round(value) return math.floor(value + 0.5) end

return Num
