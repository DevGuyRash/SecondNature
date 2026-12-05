-- Lab-only, never shipped (SYS-06): puts the stores that have a limit at their limit, in the running game, through the modules' own entry
-- points, then says what each holds and whether the one let go was the right one. What is made is synthetic (no zombie was seen, no door
-- passed, no container looked into); what is measured is the game's own Kahlua running the modules' own code at the limit.
--
--   tools/lab.py --root DIR lua - --timeout 300 < lab/limits.lua
--
-- It leaves the stores full: use a lab world, and stop the lab without --keep, or carry on to a save round (`LIMITS_SAVE = true`).
-- Each line is "name: what was asked, what is held, what was let go"; "FAIL" says what was not as the module's comment says.
local out = {}
local function say(...) out[#out + 1] = table.concat({ ... }, " ") end
local function check(ok, what) if not ok then say("FAIL", what) end return ok end

local Sightings = require("KnoxAtlas/Sightings")
local Access = require("KnoxAtlas/Access")
local Journal = require("KnoxAtlas/Journal")
local Revisit = require("KnoxAtlas/Revisit")
local now = getGameTime():getWorldAgeHours()
local clock = getTimestampMs

-- Sightings: MOST areas; the one seen longest ago goes.
do
    local before = Sightings.count
    local t0 = clock()
    local first
    for i = 1, Sightings.MOST + 50 do
        local x, y = 3000 + (i % 40) * Sightings.CELL, 3000 + math.floor(i / 40) * Sightings.CELL
        if i == 1 then first = { x, y } end
        Sightings.see({ x + 1, y + 1 }, now + i * 0.5) -- half an hour apart: each a new encounter
    end
    local oldest = Sightings.cells[math.floor(first[1] / Sightings.CELL) * 100000 + math.floor(first[2] / Sightings.CELL)]
    check(Sightings.count == Sightings.MOST, "sightings held " .. Sightings.count .. " not " .. Sightings.MOST)
    check(oldest == nil, "the first area seen is still there")
    say("sightings: asked", Sightings.MOST + 50, "held", Sightings.count, "limit", Sightings.MOST, "first (oldest) let go", tostring(oldest == nil), "before", before, "ms", clock() - t0)
end

-- Access: MOST buildings, WAYS ways in one.
do
    local t0 = clock()
    local n0 = Access.count
    local made = 0
    for i = 1, Access.MOST + 100 do
        local x, y = 2000 + (i % 100) * 20, 2000 + math.floor(i / 100) * 20
        local id = x .. "," .. y .. "," .. (x + 8) .. "," .. (y + 8)
        Access.see(id, { { x = x + 1, y = y, z = 0, edge = "N", code = "C" } }, now + i * 0.01)
        made = made + 1
    end
    check(Access.count == Access.MOST, "access held " .. Access.count)
    -- WAYS ways in one building: an open one takes the place of a shut one, a shut one past the limit is left out and the building says more.
    local id = "5000,5000,5008,5008"
    local ways = {}
    for i = 1, Access.WAYS + 6 do ways[#ways + 1] = { x = 5000 + (i % 8), y = 5000 + math.floor(i / 8), z = 0, edge = i % 2 == 0 and "N" or "W", code = "C" } end
    Access.see(id, ways, now + 100)
    local kept = 0
    for _ in pairs(Access.ways(id) or {}) do kept = kept + 1 end
    check(kept <= Access.WAYS, "ways kept " .. kept)
    say("access: asked", made, "buildings, held", Access.count, "limit", Access.MOST, "; ways in one building asked", #ways, "kept", kept, "limit", Access.WAYS, "more", tostring(Access.more[id]), "ms", clock() - t0, "(before", n0 .. ")")
end

-- Journal: MOST entries, oldest first; gaps made by Game.checkWorld's kind are gaps too.
do
    local t0 = clock()
    for i = 1, Journal.MOST + 40 do
        Journal.gap({ why = "unrecorded", since = now + i, at = now + i + 2, key = "lab" .. i, x = 1, y = 1, z = 0, name = "lab" }, now + i + 2, nil)
    end
    local real = 0
    for _, e in ipairs(Journal.entries) do if not e.transient then real = real + 1 end end
    check(real <= Journal.MOST, "journal held " .. real)
    say("journal: asked", Journal.MOST + 40, "gaps, held", real, "limit", Journal.MOST, "ms", clock() - t0)
end

-- Revisit: the groups (MOST_GROUPS), the building and window pairs remembered (MOST_SEEN) and the coverage counted (MOST_COVER).
do
    local t0 = clock()
    local g0 = 0
    for _ in pairs(Revisit.groups) do g0 = g0 + 1 end
    for i = 1, Revisit.MOST_GROUPS + 60 do
        Revisit.observe("9/9/9|sp|room" .. i .. "|1", "b" .. i, now + i * 30, i % 2 == 0, "c" .. i, now + i * 30 - 2)
    end
    local g = 0
    for _ in pairs(Revisit.groups) do g = g + 1 end
    check(g <= Revisit.MOST_GROUPS, "revisit groups held " .. g)
    local sc = Revisit.scores["9/9/9|sp"]
    say("revisit groups: asked", Revisit.MOST_GROUPS + 60, "held", g, "limit", Revisit.MOST_GROUPS, "scope outcomes", sc and sc.n, "buildings counted", sc and sc.nb, "windows counted", sc and sc.nw, "limit", Revisit.MOST_COVER, "ms", clock() - t0)
    t0 = clock()
    for i = 1, Revisit.MOST_SEEN + 100 do
        Revisit.observe("8/8/8|sp|?|1", "bb" .. (i % 7), now + i * 24, true, "cc" .. i, now + i * 24 - 1)
    end
    say("revisit pairs remembered:", Revisit.seenCount, "limit", Revisit.MOST_SEEN, "ms", clock() - t0)
    check(Revisit.seenCount <= Revisit.MOST_SEEN, "revisit pairs held " .. tostring(Revisit.seenCount))
end

if LIMITS_SAVE then
    require("KnoxAtlas/Game").saveSoon()
    say("a save round was asked for")
end
return table.concat(out, "\n")
