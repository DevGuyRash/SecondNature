-- Trip.locate (the player's place on the current leg) must answer exactly what the full scan it replaced did, for less work.
-- The reference below is that full scan, copied as it was; expected values are its answers, not the new code's.
--   lua5.1 tests/map/perf_trip.lua

local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

local Geom = require "SecondNature/Core/Lang/Geom"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
T.quietLog()

-- The full scan, as Trip.lua had it before boxes were used.
local function reference(leg, x, y)
    local cum = leg.cum
    if not cum then
        cum = { 0 }
        for i = 2, #leg.pts / 2 do cum[i] = cum[i - 1] + Geom.dist(leg.pts[i * 2 - 3], leg.pts[i * 2 - 2], leg.pts[i * 2 - 1], leg.pts[i * 2]) end
        leg.cum = cum
    end
    local best, at, bi = nil, 0, 1
    for i = 1, #cum - 1 do
        local o = i * 2
        local d, _, _, t = Geom.project(x, y, leg.pts[o - 1], leg.pts[o], leg.pts[o + 1], leg.pts[o + 2])
        local pos = cum[i] + t * (cum[i + 1] - cum[i])
        local jump = math.abs(pos - (leg.at or 0))
        local score = d + (jump > 80 and math.min(jump / 40, 12) or 0)
        if not best or score < best then best, at, bi = score, pos, i end
    end
    leg.at, leg.index = at, bi
    local px, py
    local span = cum[bi + 1] - cum[bi]
    local t = span > 0 and (at - cum[bi]) / span or 0
    px = leg.pts[bi * 2 - 1] + t * (leg.pts[bi * 2 + 1] - leg.pts[bi * 2 - 1])
    py = leg.pts[bi * 2] + t * (leg.pts[bi * 2 + 2] - leg.pts[bi * 2])
    return Geom.dist(x, y, px, py), at, px, py
end

local seed = 12345
local function rnd() seed = (seed * 16807) % 2147483647 return seed / 2147483647 end

-- kinds: "walk" (a random walk), "grid" (whole numbers, many exact ties), "back" (out and back along the same line),
-- "loop" (a loop that returns to its start), "still" (repeated points: zero-length segments)
local function makeLeg(kind, n)
    local pts, x, y = {}, 500, 500
    for i = 1, n + 1 do
        if kind == "walk" then x, y = x + (rnd() - 0.5) * 30, y + (rnd() - 0.5) * 30
        elseif kind == "grid" then x, y = x + math.floor(rnd() * 3 - 1) * 5, y + math.floor(rnd() * 3 - 1) * 5
        elseif kind == "back" then
            local k = i <= n / 2 + 1 and i or n + 2 - i
            x, y = 500 + k * 7, 500 + (k % 5)
        elseif kind == "loop" then
            local a = (i - 1) / n * 2 * math.pi
            x, y = 500 + math.cos(a) * 200, 500 + math.sin(a) * 200
        else
            if rnd() < 0.5 then x, y = x + 12, y + (rnd() - 0.5) * 10 end
        end
        pts[#pts + 1], pts[#pts + 2] = x, y
    end
    return { pts = pts }
end

local function copyLeg(l, boxes)
    local c = { pts = l.pts }
    if boxes then Route.prepareLeg(c) end
    return c
end

local function sample(leg, kind)
    local n = #leg.pts / 2
    local r = rnd()
    if r < 0.5 then
        local k = math.floor(rnd() * n) + 1 -- near the line
        return leg.pts[k * 2 - 1] + (rnd() - 0.5) * 20, leg.pts[k * 2] + (rnd() - 0.5) * 20
    elseif r < 0.65 then return leg.pts[1] + math.floor(rnd() * 3) * 5, leg.pts[2] + math.floor(rnd() * 3) * 5 -- on a vertex / grid
    elseif r < 0.8 then return rnd() * 4000 - 2000, rnd() * 4000 - 2000 -- far off, a teleport
    else
        local k = math.floor(rnd() * n) + 1
        return leg.pts[k * 2 - 1], leg.pts[k * 2] -- exactly on a vertex
    end
end

test("Trip.locate answers what the full scan did on random legs, doubled-back roads, teleports and far-off points", function()
    local compared = 0
    for _, kind in ipairs({ "walk", "grid", "back", "loop", "still" }) do
        for _, n in ipairs({ 1, 2, 3, 15, 16, 17, 255, 256, 257, 300, 700 }) do
            local base = makeLeg(kind, n)
            local old, new = copyLeg(base, false), copyLeg(base, true)
            for step = 1, 120 do
                local x, y = sample(base, kind)
                local o1, a1, px1, py1 = reference(old, x, y)
                local o2, a2, px2, py2 = Trip.locate(new, x, y)
                local what = kind .. " n=" .. n .. " step " .. step
                eq(o2, o1, what .. " offset") eq(a2, a1, what .. " along") eq(px2, px1, what .. " px") eq(py2, py1, what .. " py")
                eq(new.index, old.index, what .. " index") eq(new.at, old.at, what .. " at")
                compared = compared + 1
            end
        end
    end
    eq(compared, 5 * 11 * 120)
end)

test("Trip.locate on a leg that arrives without boxes makes them and answers the same; and the plain scan, if they cannot be made, too", function()
    local made = Route.prepareLeg
    for _, mode in ipairs({ "makes them", "cannot" }) do
        if mode == "cannot" then Route.prepareLeg = function() end end
        for _, kind in ipairs({ "walk", "grid", "back" }) do
            local base = makeLeg(kind, 400)
            local old, new = copyLeg(base, false), copyLeg(base, false)
            for step = 1, 150 do
                local x, y = sample(base, kind)
                local o1, a1 = reference(old, x, y)
                local o2, a2 = Trip.locate(new, x, y)
                eq(o2, o1, kind .. " offset") eq(a2, a1, kind .. " along") eq(new.index, old.index, kind .. " index")
            end
            eq(new.boxes ~= nil, mode == "makes them", mode)
        end
    end
    Route.prepareLeg = made
end)

test("the lowest score wins and the first segment among equals", function()
    -- Worked by hand: out along y=0 from x=0 to 100 and back along the same line (segments 1 to 4, 50 long each); the point
    -- (50, 3) is 3 from both passes. Last at 160 along (on the way back), the outward pass (50 along) is a jump of 110, penalised
    -- by min(110/40, 12) = 2.75, score 5.75; segment 3 (100 back to 50) reaches the point at 150, a jump of 10, score 3; segment 4
    -- (50 back to 0) touches it at its start, 150 along as well, score 3: equal, so the first, segment 3.
    local leg = { pts = { 0, 0, 50, 0, 100, 0, 50, 0, 0, 0 } }
    Route.prepareLeg(leg)
    leg.index, leg.at = 4, 160 -- last on the way back: the seed is the last segment
    local off, at = Trip.locate(leg, 50, 3)
    eq(leg.index, 3, "equal scores on the way back: the first segment")
    eq(off, 3)
    eq(at, 150)
    -- With nothing known (a fresh leg), the point on the exact join of two segments goes to the first.
    local fresh = { pts = { 0, 0, 10, 0, 20, 0 } }
    Route.prepareLeg(fresh)
    Trip.locate(fresh, 10, 4)
    eq(fresh.index, 1, "equal scores: the first segment")
    fresh.index = 2
    Trip.locate(fresh, 10, 4)
    eq(fresh.index, 1, "equal scores: the first segment, even with the second looked at first")
end)

test("a leg of 3,000 segments costs a small fraction of the full scan when the player drives along it", function()
    if not T.isPlain then T.skip("counts instructions with debug.sethook: plain Lua only") end
    local base = makeLeg("walk", 3000)
    local old, new = copyLeg(base, false), copyLeg(base, true)
    local function count(fn)
        local n = 0
        debug.sethook(function() n = n + 1 end, "", 1)
        fn()
        debug.sethook()
        return n
    end
    -- Prime both at the same place, then step along the leg.
    local k = 1500
    local x, y = base.pts[k * 2 - 1], base.pts[k * 2]
    reference(old, x, y) Trip.locate(new, x, y)
    local oldCost, newCost = 0, 0
    for s = 1, 20 do
        x, y = base.pts[(k + s) * 2 - 1] + 1, base.pts[(k + s) * 2] + 1
        local r1, r2
        oldCost = oldCost + count(function() r1 = reference(old, x, y) end)
        newCost = newCost + count(function() r2 = Trip.locate(new, x, y) end)
        eq(r2, r1)
    end
    print(string.format("     locate, 3000 segments: %d -> %d instructions a call", oldCost / 20, newCost / 20))
    eq(newCost < oldCost / 10, true, "less than a tenth of the full scan")
end)

T.finish()
