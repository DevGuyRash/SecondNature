-- The module's own random numbers and identifiers. ZombRand and math.random draw from streams the game and other mods
-- share, so a draw here would change what they get next; this is the Park-Miller generator (x = 16807 x mod 2^31 - 1;
-- every product stays below 2^53, exact in a double), seeded from the clock on the first draw. Not for anything that has
-- to be unpredictable.
local Clock = require "SecondNature/Core/Runtime/Clock"

local Random = {}

local MODULUS, seed = 2147483647, nil

-- A whole number from 0 to n - 1.
function Random.below(n)
    if not seed then seed = math.floor(Clock.wallMs()) % (MODULUS - 1) + 1 end
    seed = (16807 * seed) % MODULUS
    return math.floor((seed - 1) / (MODULUS - 1) * n)
end

-- An identifier unlikely to be given twice: the clock and a counter.
local uids = 0
function Random.uid()
    uids = uids + 1
    return tostring(Clock.wallMs()) .. "-" .. uids .. "-" .. Random.below(1000000)
end

return Random
