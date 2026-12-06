-- Lang/Counts: a map of names to whole counts kept as one string. Expected strings are worked out by hand from the format
-- (names in order, a bar either side of each pair).
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local Counts = require "SecondNature/Core/Lang/Counts"

S.eq(Counts.packCounts({ kitchen = 1, bedroom = 2 }), "|bedroom=2|kitchen=1|", "names in order, a bar either side")
S.eq(Counts.packCounts({}), "", "nothing is the empty string")
S.eq(Counts.packCounts({ ["a|b"] = 1 }), nil, "a bar in a name cannot be kept")
S.eq(Counts.packCounts({ ["a=b"] = 1 }), nil, "an equals sign in a name cannot be kept")
S.eq(Counts.packCounts({ a = 1.5 }), nil, "a count that is not whole cannot be kept")
S.eq(Counts.packCounts({ a = -1 }), nil, "a negative count cannot be kept")
S.eq(Counts.packCounts({ a = 1e9 }), nil, "a count of a billion cannot be kept")
S.eq(Counts.packCounts({ a = 999999999 }), "|a=999999999|", "the largest count that can")

local packed = "|Base.Axe=1|Base.Nails=20|"
S.eq(Counts.packedCount(packed, "Base.Nails"), 20, "a count found by its name")
S.eq(Counts.packedCount(packed, "Base.Axe"), 1, "the first")
S.eq(Counts.packedCount(packed, "Base.Nail"), 0, "a name that is only the start of another is not it")
S.eq(Counts.packedCount(packed, "Hammer"), 0, "a name that is not there is 0")
S.eq(Counts.packedSize(packed), 2, "two names")
S.eq(Counts.packedSize(""), 0, "none")
local map = Counts.unpackCounts(packed)
S.eq(map["Base.Axe"], 1, "unpacked: one")
S.eq(map["Base.Nails"], 20, "unpacked: twenty")
print("PASS core lang counts")
