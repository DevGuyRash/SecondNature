-- Numbers from the game: Java Integers arrive as userdata, so they are converted through their text.
local Num = {}

-- The bounds saved data is checked with: an infinite or absurd value is not a reading. A caller that means the range
-- of a Java int (native ids and indexes) passes Num.INT_MIN and Num.INT_MAX.
Num.LIMIT = 1e12
Num.INT_MIN, Num.INT_MAX = -2147483648, 2147483647

-- A real Lua number from a number, a Java number or a numeric string; `fallback` (nil by default) for anything else,
-- including NaN and infinities (Kahlua's tonumber reads "nan" and "Infinity" as numbers).
function Num.of(value, fallback)
    local number = value
    if type(number) ~= "number" then
        if value == nil then return fallback end
        number = tonumber(tostring(value))
    end
    if number == nil or number ~= number or number == math.huge or number == -math.huge then return fallback end
    return number
end

-- A real number (not NaN or infinite) within lo..hi, by default plus or minus Num.LIMIT.
function Num.finite(value, lo, hi)
    if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then return false end
    return value >= (lo or -Num.LIMIT) and value <= (hi or Num.LIMIT)
end

-- Whether the value is a real number of any size (a wall-clock millisecond count is past Num.LIMIT).
function Num.number(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- The value itself when it is a real number within lo..hi (see Num.finite), nil otherwise.
function Num.real(value, lo, hi)
    if Num.finite(value, lo, hi) then return value end
    return nil
end

-- A whole number within lo..hi, by default plus or minus Num.LIMIT.
function Num.integer(value, lo, hi)
    if not Num.finite(value, lo, hi) then return false end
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
