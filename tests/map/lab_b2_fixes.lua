-- Fixes for four defects found by game test batch 2 (tools/trace.py rows NAV-03, NAV-15, UX-03, TEL-04).
-- Expected values come from the defect reports and from arithmetic written out here, never from running the
-- code under test:
--   1. the time a route shows ignores road speed, so the fastest way (longer) showed the longer time (when driving:
--      road width does not change how fast a person walks);
--   2. an area far from every leg asked for confirmation although the route did not change;
--   3. the strip cut "Left onto Perrine St in 150..." so the distance was the part lost;
--   4. "Gas stations along the way" said "no known gas station" without saying that some lay in places not discovered.
--   lua5.1 tests/map/lab_b2_fixes.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near

local Json = require "SecondNature/Core/Lang/Json"
local Roads = require "SecondNature/Map/Roads"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Route = require "SecondNature/Map/Route"
local Roads = require "SecondNature/Map/Roads"
local Gas = require "SecondNature/Map/Gas"
local Travel = require "SecondNature/Map/Travel"
local Vehicles = require "SecondNature/Map/Vehicles"
local World = require "SecondNature/Core/World/Buildings"
local log = T.quietLog()

local files, resetId, worldName = {}, "7", "Test"
T.installGame({ resetId = function() return resetId end, worldName = function() return worldName end })

local px, py, now, driving = 0, 0, 0, false
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for fonts (7 px a character).
local D = T.installUI()
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local Navigate = T.loadKeepingEnv("SecondNature/Map/UI/Navigate")
local Actions = T.loadKeepingEnv("SecondNature/Map/UI/Actions")
local Body = require "SecondNature/Core/Body/Body"
-- A player at a place in a vehicle, as the Body record the module takes (its character is the game's).
local function fakeDriver(car, x, y)
    return Body.of({ getVehicle = function() return car end, getX = function() return x end, getY = function() return y end,
        getPlayerNum = function() return 0 end, isLocalPlayer = function() return true end })
end

-- The mod's own English for the sentences the tests below read (the game's Lua has no files to read UI.json from, so they are
-- written here, and a test in plain Lua checks each against the translation file); any other text is its key with its
-- arguments, as "turnIn(a,b)".
local WORDS = {
    brokeArea = "an end is inside a no-go area",
    brokeAsk = "This leaves the way to %1 without a road (%2; 1 leg in all), drawn as a straight line.",
    brokeAvoided = "the roads it needs are avoided",
    editAsk = "%1: the route becomes %2 (it is %3 now). Apply it?",
    editNoChange = "%1: applied; the route did not change",
    gasAdd = "Add as a stop: %1",
    gasAhead = "%1 ahead",
    gasNone = "No known gas station within %1 of the route still to go",
    gasNoneUnseen = "None in places you have discovered; %1 in places you haven't, within %2 of the route still to go",
    gasNotLoaded = "pumps not looked at (not loaded): fuel not known",
    gasNote = "Stations are buildings the game lists as one. How far off the route each is, is a straight line, not a road worked out, and whether the tank reaches one counts it. A pump's fuel is known only where the game has kept its level; otherwise it is not known.",
    gasOff = "%1 from the route (a straight line, not a road worked out)",
    gasRow = "%1  -  %2",
    gasShow = "Show on the map",
    previewAsk = "%1: %2 instead of %3. Apply it?",
    previewFromHere = "The route is worked out again from where you are.",
    previewSame = "%1 would not make the route shorter (%2 instead of %3). Apply it anyway?",
    stop_best = "Wherever it fits best",
    stop_last = "Last",
    stop_next = "Next",
    turnIn = "%1 in %2",
    turnShort_left = "Left",
    turnShort_sharp_right = "Sharp right",
    turn_left = "Left onto %1",
    turn_sharp_right = "Sharp right onto %1",
    unexploredMore = "%1 more in places you haven't discovered",
}
local function useWords()
    getTextOrNull = nil
    getText = function(key, ...)
        local id = string.match(key, "^UI_SecondNature_map_(.*)$")
        if not id then return key end
        local args = { ... }
        local text = WORDS[id]
        if text then return (string.gsub(text, "%%(%d)", function(n) return tostring(args[tonumber(n)]) end)) end
        for i = 1, #args do args[i] = tostring(args[i]) end
        return id .. "(" .. table.concat(args, ",") .. ")"
    end
end
useWords()
Game.distance = function(d) return tostring(math.floor(d + 0.5)) .. " m" end
Game.known = function() return true end
Game.steadySpeed = function() return nil end
Game.daylight = function() return nil, "noDusk" end

-- 1. The time uses the road's speed ---------------------------------------------------------------------------
-- A narrow street (width 4: 8 tiles a second in Roads.speed) straight across, 400 tiles; and a wide road (width 13:
-- 22 tiles a second) round by two corners, 100 + 400 + 100 = 600 tiles. The fast objective prices a tile of the
-- narrow one at 22 / 8 = 2.75 and of the wide one at 22 / 22 = 1 (plus 6 a stretch), so by it the wide way is the fastest
-- although 200 tiles longer: the case the tester saw (1,337 m fastest against 1,136 m shortest, and the longer time).
local function twoWays()
    Roads.build({ T.street("Narrow St", 4, 0, 0, 400, 0), T.street("Wide Rd", 13, 0, 0, 0, 100, 400, 100, 400, 0) })
    Route.clear() Route.resetUndo()
    px, py, driving = 0, 0, false
end
local function goTo(objective)
    Route.clear() Route.resetUndo()
    Route.objective = objective
    Route.goTo({ name = "End", x = 400, y = 0 })
    return Route.legs[1]
end

test("the sentences these tests read are the ones in the translation file", function()
    local english = T.englishWords()
    if not english then T.skip("the translation file is read from disk: plain Lua only") end
    for id, text in pairs(WORDS) do eq(english["UI_SecondNature_map_" .. id], text, id) end
    useWords() -- (T.englishWords put the whole file in place of getText)
end)

test("driving, the fastest way is longer than the shortest and shows the shorter time, by the speeds the objective prices with", function()
    twoWays()
    driving = true
    local short = goTo("short")
    eq(short.length, 400) eq(short.roads[1].street.name, "Narrow St")
    local fastLeg = goTo("fast")
    eq(fastLeg.length, 600) eq(fastLeg.roads[1].street.name, "Wide Rd")
    eq(#fastLeg.roads, 1, "one road: one turn counted for each")
    eq(fastLeg.timed.done, true, "a leg comes out of the routing steps weighed")
    -- A road is its length scaled by the reference speed 12 over its speed: narrow 400 * 12 / 8 = 600; wide
    -- 600 * 12 / 22 = 327.2727... With the learned pace 11 and three seconds a turn: narrow 600 / 11 + 3 = 57.5455;
    -- wide 327.2727 / 11 + 3 = 32.7521.
    local pace = Route.pace.drive
    Route.pace.drive = 11
    goTo("short")
    near(Route.etas(nil, nil)[1].expected, 57.5455, 0.001)
    goTo("fast")
    near(Route.etas(nil, nil)[1].expected, 32.7521, 0.001)
    -- The header's total uses the same distance as the time takes it.
    near(Route.estimates(Route.length, 1, nil, Route.timeTotal(nil)), 32.7521, 0.001)
    Route.pace.drive = pace
end)

test("on foot the time is the plain distance at the walking pace, whatever the road: road width does not change a walk", function()
    twoWays()
    driving = false
    -- The walking pace 1.6 tiles a second and three seconds a turn: 400 / 1.6 + 3 = 253; 600 / 1.6 + 3 = 378.
    goTo("short")
    near(Route.etas(nil, nil)[1].expected, 253, 0.001)
    goTo("fast")
    near(Route.etas(nil, nil)[1].expected, 378, 0.001)
    near(Route.estimates(Route.length, 1, nil, Route.timeTotal(nil)), 378, 0.001)
end)

test("the steady-speed time and the distance stay the plain distance", function()
    twoWays()
    driving = true
    goTo("fast")
    -- 600 tiles at a steady 10 a second is 60, whatever the road.
    local e = Route.etas(nil, 10)[1]
    near(e.steady, 60, 1e-9) eq(e.distance, 600)
end)

test("what is left of a leg is weighed from where the player is: after a narrow road, the wide one that follows", function()
    -- 100 tiles of a width 4 road (8 a second) and then 100 of a width 13 road (22 a second): a leg of 200 tiles.
    Roads.build({ T.street("Narrow St", 4, 0, 0, 100, 0), T.street("Wide Rd", 13, 100, 0, 200, 0) })
    px, py, driving = 0, 0, true
    Route.clear() Route.resetUndo()
    Route.objective = "short"
    Route.goTo({ name = "End", x = 200, y = 0 })
    local leg = Route.legs[1]
    eq(leg.length, 200) eq(#leg.roads, 2)
    local pace = Route.pace.drive
    Route.pace.drive = 11
    -- Whole: 100 * 12 / 8 + 100 * 12 / 22 = 150 + 54.5455 = 204.5455 tiles of time.
    near(Route.timeOf(leg, 200), 204.5455, 0.001)
    -- 100 left, all of it the wide road: 54.5455 (the leg's average, 1.0227 a tile, would give 102.27).
    near(Route.timeOf(leg, 100), 54.5455, 0.001)
    -- 150 left: 50 narrow (75) and the wide road (54.5455).
    near(Route.timeOf(leg, 150), 129.5455, 0.001)
    -- As the expected time with two roads, so two turns: 54.5455 / 11 + 6 = 10.9587.
    near(Route.etas(100, nil)[1].expected, 10.9587, 0.001)
    Route.pace.drive = pace
    Route.clear() Route.resetUndo()
end)

test("a leg made by hand: gaps count as they are, a leg changed by a new way is weighed again, one not weighed or on foot counts plain", function()
    driving = true
    -- 10 tiles to the road, 100 on a width 13 road (100 * 12 / 22 = 54.5455), 5 from it.
    local hand = { pts = { 0, 0, 100, 0 }, roads = { { street = { width = 13 }, from = 1, to = 2 } }, length = 100, startGap = 10, endGap = 5 }
    near(Route.legTime(hand), 115, 1e-9, "not weighed yet: plain")
    eq(Route.weigh(hand, math.huge), true)
    near(Route.legTime(hand), 10 + 54.5455 + 5, 0.001)
    hand.pts, hand.roads = { 0, 0, 100, 0, 200, 0 }, { { street = { width = 4 }, from = 1, to = 3 } }
    hand.length = 200 -- 200 on a width 4 road: 200 * 12 / 8 = 300
    near(Route.legTime(hand), 215, 1e-9, "changed: plain until weighed again")
    Route.weigh(hand, math.huge)
    near(Route.legTime(hand), 10 + 300 + 5, 0.001)
    driving = false
    near(Route.legTime(hand), 215, 1e-9, "on foot: plain")
    driving = true
    local line = { pts = { 0, 0, 50, 0 }, roads = {}, length = 50, startGap = 0, endGap = 0, direct = true }
    Route.weigh(line, math.huge)
    near(Route.legTime(line), 50, 1e-9)
    driving = false
end)

test("weighing a long leg takes a few segments a step", function()
    -- A leg of 1,000 segments, 300 a step: 300, 600, 900, 1,000: four steps by hand.
    local pts = {}
    for i = 0, 1000 do pts[#pts + 1], pts[#pts + 2] = i, 0 end
    local leg = { pts = pts, roads = { { street = { width = 6 }, from = 1, to = 1001 } }, length = 1000, startGap = 0, endGap = 0 }
    local calls = 0
    repeat calls = calls + 1 until Route.weigh(leg, Route.WEIGH) or calls > 10
    eq(Route.WEIGH, 300) eq(calls, 4)
    -- Width 6 is speed 12: weighed as it is.
    driving = true
    near(Route.legTime(leg), 1000, 1e-6)
    driving = false
end)

test("the driving pace is learned in the units the estimate divides by: a road's tiles as the time takes them, off a road plain", function()
    twoWays()
    getGameSpeed = function() return 1 end
    local car = { getDriver = function() return "me" end, getPartById = function() return nil end }
    local function player(x, y) return fakeDriver(car, x, y) end
    local me = "me"
    local function drive(x1, x2, y)
        Vehicles.sample = nil
        local p1, p2 = player(x1, y), player(x2, y)
        car.getDriver = function() return p1.character end
        Vehicles.tick(p1, 0)
        car.getDriver = function() return p2.character end
        Vehicles.tick(p2, 1000)
    end
    local pace = Route.pace.drive
    -- A second at 22 tiles a second, so the sample weighs 1 / 45: on Wide Rd (width 13, speed 22, along y = 100) the 22 tiles
    -- are 22 * 12 / 22 = 12 tiles as the time takes them: 11 * (1 - 1/45) + 12 / 45 = 11.0222.
    Route.pace.drive = 11
    drive(50, 72, 100)
    near(Route.pace.drive, 11 * 44 / 45 + 12 / 45, 1e-6)
    -- Away from every road the 22 tiles are 22: 11 * 44 / 45 + 22 / 45 = 11.2444.
    Route.pace.drive = 11
    drive(50, 72, 500)
    near(Route.pace.drive, 11 * 44 / 45 + 22 / 45, 1e-6)
    Route.pace.drive = pace
    Vehicles.sample = nil
    getGameSpeed = nil
end)

-- Lua VM instructions run by fn() (plain Lua: the debugger's hook).
local function instructions(fn, ...)
    local n = 0
    debug.sethook(function() n = n + 1 end, "", 1)
    local ok, a, b, c = pcall(fn, ...)
    debug.sethook()
    if not ok then error(a, 0) end
    return n, a, b, c
end

test("the stretch under a car is found in a bounded number of steps on a long road, and a lookup the cap still stops is said", function()
    if not T.isPlain then T.skip("instructions are counted with debug.sethook: plain Lua only") end
    local pts = {}
    for i = 0, 10000 do pts[#pts + 1], pts[#pts + 2] = i, 100 end
    Roads.build({ { name = "Long Rd", width = 6, pts = pts } })
    local edge = Roads.edges[1]
    eq(#edge.pts / 2 - 1, 10000, "one stretch of 10,000 segments")
    -- The most one lookup may do: Roads.UNDER_CAP (400) projections, each some 100 instructions taken one at a time (a projection
    -- alone is 53, counted by `instructions` below; the call and the loop about it the rest), so under 400 * 110.
    local ceiling = Roads.UNDER_CAP * 110
    -- The old way (Roads.at projected onto every segment of the stretch): about 735,000 instructions, measured here for the record.
    -- It looks outwards by cell now (Roads.onEdge, lab batch 3), so it is held to the same bound.
    local old = instructions(Roads.at, 5000.5, 103, 12)
    eq(old < ceiling, true, "Roads.at, " .. old .. " instructions, is under the bound " .. ceiling)
    -- With the last place found: the few segments about it. The car at x 5001.5 is on the segment from x 5001 to 5002, the 5002nd.
    local n, found, seg = instructions(Roads.under, 5001.5, 103, 12, { edge = edge, seg = 5001, confirmed = true })
    eq(found, edge) eq(seg, 5002)
    eq(n < 2000, true, "with a hint: " .. n .. " instructions")
    -- With none, on a stretch longer than the cap: only the segments of the cells about the car, a cell being 64 tiles
    -- and a segment a tile, so three cells' worth at most, 192 of them.
    local n2, near, at2, capped = instructions(Roads.under, 5001.5, 103, 12, nil)
    eq(near, edge) eq(at2, 5002) eq(capped, false)
    eq(n2 < ceiling, true, "from nothing: " .. n2 .. " instructions")
    -- A road of 500 segments (over the cap), driven end to end in steps of 8 tiles (62 samples): found at every one.
    local short = {}
    for i = 0, 500 do short[#short + 1], short[#short + 2] = i, 100 end
    Roads.build({ { name = "Mid Rd", width = 6, pts = short } })
    local lost, last = 0, nil
    for x = 0, 496, 8 do
        local e = Roads.under(x + 0.5, 103, 12, last)
        if not e then lost = lost + 1 end
        last = nil -- nothing remembered: each from nothing
    end
    eq(lost, 0, "every sample on the 500-segment road found its stretch")
    -- A stretch whose segments in the cells about the car are over the cap (2,000 segments of a hundredth of a tile): the cap
    -- stops the looking after 400, and if those are not near, it is not found and said to be the cap.
    local dense = {}
    for i = 0, 2000 do dense[#dense + 1], dense[#dense + 2] = i / 100, 100 end
    Roads.build({ { name = "Dense Rd", width = 6, pts = dense } })
    -- (The car is at x = 18; the first 400 segments of the cell end at x = 4, 14 tiles off: none of them within the reach of 12.)
    local n4, nothing, _, cap4 = instructions(Roads.under, 18, 103, 12, nil)
    eq(nothing, nil) eq(cap4, true) eq(n4 < ceiling + 2000, true, "capped: " .. n4 .. " instructions")
    -- A candidate and the cap: a narrow street of 2,000 segments of a hundredth of a tile at y = 100 and a wider one beside it at
    -- y = 108. At (10, 108) the first 400 segments of the narrow one (x up to 4) are 10 away, within reach, and the cap stops the
    -- look before the wider one, which is on top of the car: the narrow one comes back as a candidate, and the cap is said.
    local two = {}
    for i = 0, 2000 do two[#two + 1], two[#two + 2] = i / 100, 100 end
    Roads.build({ { name = "Narrow", width = 4, pts = two }, { name = "Wide", width = 13, pts = { 0, 108, 20, 108 } } })
    local _, cand, candSeg, candCap = instructions(Roads.under, 10, 108, 12, nil)
    eq(cand ~= nil and cand.street.name, "Narrow") eq(candSeg, 400) eq(candCap, true, "a candidate under the cap is flagged all the same")
    -- That candidate as a hint is where to start looking, never an answer: the look goes on, and is capped again. Confirmed, it is the answer.
    local narrow = cand
    local _, again, _, againCap = instructions(Roads.under, 10, 108, 12, { edge = narrow, seg = 400, confirmed = false })
    eq(againCap, true, "an unconfirmed hint is not answered from")
    -- Confirmed, and the car on the road (within half its width, 2, and the margin Roads.UNDER_ON, 2: 4 tiles; at (4, 101), by segment 400 of the hint, 1 off), it is.
    local _, sure, _, sureCap = instructions(Roads.under, 4, 101, 12, { edge = narrow, seg = 400, confirmed = true })
    eq(sure, narrow) eq(sureCap, nil, "a confirmed one is, the car being on that road")
    -- Not on it (8 off, at y = 108, though within the reach of 12): the look is made, and is cut by the cap.
    local _, notOn, _, notOnCap = instructions(Roads.under, 10, 108, 12, { edge = narrow, seg = 400, confirmed = true })
    eq(notOnCap, true, "a road merely within reach does not answer")
    -- A short road is found whole from nothing.
    Roads.build({ { name = "Short", width = 6, pts = { 0, 0, 50, 0, 100, 0 } } })
    local n3, shortFound, at = instructions(Roads.under, 30, 3, 12, nil)
    eq(shortFound.street.name, "Short") eq(at, 1) eq(n3 < ceiling, true)
    -- Far from any road: nothing, and not the cap.
    local _, nothing2, _, cap2 = instructions(Roads.under, 30, 300, 12, nil)
    eq(nothing2, nil) eq(cap2, false)
end)

test("a driving sample the cap stopped is not used for the road pace, with a candidate or without: not learned as plain, not counted", function()
    Roads.build({ { name = "Dense Rd", width = 6, pts = (function() local d = {} for i = 0, 2000 do d[#d + 1], d[#d + 2] = i / 100, 100 end return d end)() } })
    getGameSpeed = function() return 1 end
    local car = { getPartById = function() return nil end }
    local function player(x, y) return fakeDriver(car, x, y) end
    local p1, p2 = player(10, 103), player(32, 103)
    car.getDriver = function() return p1.character end
    Vehicles.reset()
    local pace, plain, prior = Route.pace.drive, Route.pace.plain, Route.pace.prior
    Route.pace.drive, Route.pace.plain, Route.pace.prior = 11, 11, 1
    Vehicles.tick(p1, 0)
    car.getDriver = function() return p2.character end
    Vehicles.tick(p2, 1000)
    eq(Route.pace.drive, 11, "the road pace did not learn from it") eq(Route.pace.prior, 1, "and did not count it")
    near(Route.pace.plain, 11 * 44 / 45 + 22 / 45, 1e-9, "the plain pace learned it as it always did")
    eq(Vehicles.stateOf(p1).capped, 1)
    -- With a candidate: a narrow street whose first 400 segments are in reach of the car, a wider one beside it the cap stops short of.
    local two = {}
    for i = 0, 2000 do two[#two + 1], two[#two + 2] = i / 100, 100 end
    Roads.build({ { name = "Narrow", width = 4, pts = two }, { name = "Wide", width = 13, pts = { 0, 108, 20, 108 } } })
    local q1, q2 = player(0, 108), player(10, 108)
    car.getDriver = function() return q1.character end
    Vehicles.sample, Vehicles.stateOf(q1).hint = nil, nil
    Vehicles.tick(q1, 0)
    car.getDriver = function() return q2.character end
    Vehicles.tick(q2, 1000)
    eq(Route.pace.drive, 11, "a candidate is not relied on") eq(Route.pace.prior, 1) eq(Vehicles.stateOf(q1).capped, 2)
    eq(Vehicles.stateOf(q1).hint ~= nil and Vehicles.stateOf(q1).hint.edge.street.name, "Narrow", "the road found is kept as where the car is, so the next look starts there")
    eq(Vehicles.stateOf(q1).hint.confirmed, false, "but as a candidate, not an answer")
    -- One tick later, from there: the candidate does not weight the pace, the look being cut short again.
    local q3 = player(11, 108)
    car.getDriver = function() return q3.character end
    Vehicles.tick(q3, 2000)
    eq(Route.pace.drive, 11, "the candidate did not weight the pace a tick later") eq(Route.pace.prior, 1) eq(Vehicles.stateOf(q1).capped, 3)
    Route.pace.drive, Route.pace.plain, Route.pace.prior = pace, plain, prior
    Vehicles.reset()
    getGameSpeed = nil
end)

test("the road pace is the player's own once the prior's share is 5% or less: 134 one-second samples, not 30", function()
    twoWays()
    getGameSpeed = function() return 1 end
    local car = { getPartById = function() return nil end }
    local function player(x, y) return fakeDriver(car, x, y) end
    local pace, prior = Route.pace.drive, Route.pace.prior
    Route.pace.prior = 1
    local function sample()
        Vehicles.reset()
        local p1, p2 = player(50, 500), player(72, 500)
        car.getDriver = function() return p1.character end
        Vehicles.tick(p1, 0)
        car.getDriver = function() return p2.character end
        Vehicles.tick(p2, 1000)
    end
    for _ = 1, 30 do sample() end
    -- After 30 samples (44/45)^30 = 0.5058 of the prior is left: far from learned.
    near(Route.pace.prior, (44 / 45) ^ 30, 1e-9) eq(Route.pace.prior > Route.PRIOR_MAX, true)
    for _ = 31, 133 do sample() end
    -- ln(0.05) / ln(44/45) = 133.3: after 133 it is 0.0503, still more than 5%; after the 134th 0.0491, under.
    near(Route.pace.prior, (44 / 45) ^ 133, 1e-9) eq(Route.pace.prior > Route.PRIOR_MAX, true, "133: not yet")
    sample()
    eq(Route.pace.prior <= Route.PRIOR_MAX, true, "134: learned")
    eq(Route.PRIOR_MAX, 0.05)
    Route.pace.drive, Route.pace.prior = pace, prior
    Vehicles.sample = nil
    getGameSpeed = nil
end)

test("the road estimate has a file of its own: the main file does not carry it, and its file takes only its own kind", function()
    Travel.load({})
    Travel.Road.load({ { t = "eta", by = "trip", n = 5, mean = 0.2, m2 = 0.1 }, { t = "cover", n = 4, hit = 3 } })
    eq(Travel.eta.n, 5) eq(Travel.cover.hit, 3)
    for _, r in ipairs(Travel.rows()) do eq(r.t == "eta" and r.by == "trip" and r.n == 5, false, "not in the main file") end
    local road = Travel.Road.rows()
    eq(#road, 2) eq(road[1].n, 5)
    eq(Travel.Road.accept({ t = "eta", by = "future", n = 3, mean = 0, m2 = 0 }), nil, "its own file takes only its own kind")
    Travel.load({}) Travel.Road.load({})
end)

test("a trip expected before the road pace had learned from driving is no sample, and neither is a leg of one", function()
    Travel.load({}) Travel.Road.load({})
    -- A leg by itself, seeded: nothing. Not seeded: one sample.
    eq(Travel.addLeg(100, 120, nil, true), nil) eq(Travel.eta, nil)
    Travel.addLeg(100, 120, nil, false) eq(Travel.eta.n, 1)
    -- A trip of two legs, the first expected with the prior: when it ends, nothing is added; the next trip, whole, is.
    Travel.addLeg(100, 150, "T1", true) Travel.addLeg(100, 150, "T1", false)
    eq(Travel.finishTrip(), nil) eq(Travel.eta.n, 1, "the trip with a seeded leg is not counted") eq(Travel.pending, nil)
    Travel.addLeg(100, 150, "T2", false) Travel.finishTrip()
    eq(Travel.eta.n, 2)
    Travel.load({}) Travel.Road.load({})
end)

test("a trip waiting that was expected with the prior pace is still no sample after a restart", function()
    Travel.load({}) Travel.Road.load({})
    Travel.addLeg(100, 150, "T1", true)
    local rows = Travel.Road.rows()
    eq(#rows, 1) eq(rows[1].t, "pending") eq(rows[1].seeded, true, "saved")
    Travel.Road.load(rows)
    eq(Travel.pending.seeded, true, "and restored")
    Travel.addLeg(100, 150, "T1", false)
    eq(Travel.finishTrip(), nil) eq(Travel.eta, nil, "so it makes no sample")
    -- One that was not seeded is a sample, restored or not.
    Travel.addLeg(100, 150, "T2", false)
    Travel.Road.load(Travel.Road.rows())
    eq(Travel.pending.seeded, nil)
    Travel.finishTrip() eq(Travel.eta.n, 1)
    Travel.load({}) Travel.Road.load({})
end)

test("a trip being followed shows the same time: the view's seconds are those of the road", function()
    twoWays()
    driving = true
    local pace = Route.pace.drive
    Route.pace.drive = 11
    goTo("fast")
    Route.start()
    Trip.update(0, 0, 0)
    local view = Trip.view
    eq(view.remaining, 600)
    -- 327.2727 / 11 = 29.7521, without the turn seconds the strip's time never had.
    near(view.seconds, 29.7521, 0.001) near(view.totalSeconds, 29.7521, 0.001)
    Route.pace.drive = pace
    Route.clear() Route.resetUndo()
    driving = false
end)

test("the time a stop added costs is what the header would grow by: the legs' time distance and turns, not the extra distance at one pace", function()
    driving = true
    local pace = Route.pace.drive
    Route.pace.drive = 11
    -- 500 tiles of time and 5 turns after, 300 and 3 before: 200 / 11 + 2 * 3 = 24.1818 s.
    near(Route.previewSeconds({ timed = 500, turns = 5, beforeTimed = 300, beforeTurns = 3 }), 24.1818, 0.001)
    -- A way that is quicker than the one before adds nothing.
    near(Route.previewSeconds({ timed = 300, turns = 3, beforeTimed = 500, beforeTurns = 5 }), 0, 1e-9)
    Route.pace.drive = pace
    driving = false
end)

-- 2. An area far from every leg is applied without a question ----------------------------------------------------
local Ask = Actions.ask
local function withAsk(body)
    local sc, st = Ask.confirm, Game.tell
    local asked, told = {}, {}
    Ask.confirm = function(_, text, fn) asked[#asked + 1] = { text = text, yes = fn } end
    Game.tell = function(key, ...) told[#told + 1] = { key = key, args = { ... } } end
    local ok, why = pcall(body, asked, told)
    Ask.confirm, Game.tell = sc, st
    if not ok then error(why, 0) end
end
local function ring()
    Trip.view = nil
    T.town2()
    px, py, now, driving = 100, 10, 0, true
    Route.clear() Route.resetUndo()
    Route.objective = "short"
    Route.goTo({ name = "One", x = 300, y = 10 })
end

local function sunkLog(body)
    local lines, release = T.captureLog(log)
    local ok, why = pcall(body)
    release()
    if not ok then error(why, 0) end
    return lines
end

-- The oracle for an edit applied without a question: every leg shown, asked of the router again (Route.rework) under the plan as it
-- is now, from exactly the inputs the leg was made from, comes out the same, point for point (Route.sameLeg).
local function sameAsKept(why)
    eq(#Route.legs > 0, true, why .. ": there are legs")
    for k, leg in ipairs(Route.legs) do
        local again = Route.rework(leg)
        eq(again ~= nil, true, why .. ": leg " .. k .. " has its inputs")
        eq(Route.sameLeg(leg, again), true, why .. ": the router, asked again with the leg's own inputs, gives the leg shown (leg " .. k .. ")")
    end
end

-- The legs worked out by hand from the fixture, not by the code under test: points, the streets in order, and the whole length
-- with the gaps to and from the road.
local function expectLeg(leg, pts, streets, total, why)
    eq(leg ~= nil, true, why)
    eq(leg.direct, nil, why .. ": on roads")
    eq(#leg.pts, #pts, why .. ": the points")
    for k, v in ipairs(pts) do near(leg.pts[k], v, 0.01, why .. ": point " .. k) end
    local names = {}
    for _, r in ipairs(leg.roads) do names[#names + 1] = r.street.name end
    eq(table.concat(names, ","), table.concat(streets, ","), why .. ": the streets")
    near(leg.length + leg.startGap + leg.endGap, total, 0.01, why .. ": the length")
end
local RING = { { 100, 10, 100, 0, 300, 0, 300, 10 }, { "A St", "Back St", "B St" }, 220 } -- A St up 10, Back St east 200, B St down 10

-- The route on screen: 220 tiles from (100, 10) by A St up 10, Back St (y = 0) east 200, B St down 10 to (300, 10).
test("an area that touches no part of the route still to go, hard or soft, is applied at once, the legs on screen kept, and said not to change it", function()
    withAsk(function(asked, told)
        ring()
        local legs, leg = Route.legs, Route.legs[1]
        local undos, length = #Route.undo, Route.length
        -- The island at (900, 900) is some 800 tiles from every point of the route.
        local lines = sunkLog(function() Actions.edit("Avoid", function() return Route.addArea(900, 900, 30, false) end) end)
        eq(#asked, 0, "no question: nothing would change")
        eq(#Route.plan.areas, 1, "the area is in the plan") eq(not Route.plan.areas[1].hard, true, "a soft one")
        eq(Route.length, length) eq(rawequal(Route.legs, legs), true, "the same table of legs") eq(rawequal(Route.legs[1], leg), true, "the very leg")
        eq(Route.legs[1].stop, Route.plan.stops[1], "its stop is the plan's own")
        expectLeg(Route.legs[1], RING[1], RING[2], RING[3], "a soft area far away")
        sameAsKept("a soft area far away")
        eq(#Route.undo, undos + 1, "one undo takes it back")
        eq(#told, 1) eq(told[1].key, "editNoChange") eq(told[1].args[1], "Avoid")
        -- What the player reads for it.
        eq(getText("UI_SecondNature_map_editNoChange", "Avoid"), "Avoid: applied; the route did not change")
        local logged = false
        for _, line in ipairs(lines) do if string.find(line, "the router gives the same legs", 1, true) then logged = true end end
        eq(logged, true, "the outcome is in the log with its reason")
        local preview = nil
        for _, line in ipairs(lines) do if string.find(line, "route.preview ", 1, true) == 1 then preview = line end end
        eq(preview ~= nil and string.find(preview, 'far="true"', 1, true) ~= nil, true, "the preview is logged as far")
        eq(string.find(preview, 'before="', 1, true), nil, "with no lengths of legs that were not worked out") eq(string.find(preview, 'after="', 1, true), nil)
        Route.undoLast() eq(#Route.plan.areas, 0)
        -- A hard one the same.
        Actions.edit("Never enter", function() return Route.addArea(900, 900, 30, true) end)
        eq(#asked, 0) eq(#Route.plan.areas, 1) eq(told[#told].key, "editNoChange")
        Route.undoLast()
        -- A hard area across Back St: touches the route, so it is asked first, as ever.
        told[1], told[2] = nil, nil
        Actions.edit("Never enter", function() return Route.addArea(200, 0, 20, true) end)
        eq(#asked, 1) eq(#Route.plan.areas, 0, "nothing applied until yes") eq(#told, 0)
        eq(string.find(asked[1].text, "Never enter: the route becomes ", 1, true) == 1, true, asked[1].text)
        eq(string.find(asked[1].text, "(it is 220 m now)", 1, true) ~= nil, true, asked[1].text)
        eq(string.find(asked[1].text, "worked out again", 1, true), nil, "worked out from where the legs on screen were: nothing to say of it")
        Route.clear() Route.resetUndo()
    end)
end)

test("following a route: an area far away is applied, the router agreeing; one on a stretch it drove, or is on, is asked about", function()
    withAsk(function(asked, told)
        ring()
        Route.start()
        px, py = 200, 0
        Trip.update(px, py, 0)
        eq(Trip.view.total, 110, "the header: 100 along Back St to (300, 0) and 10 down B St")
        local leg = Route.legs[1]
        Actions.edit("Avoid", function() return Route.addArea(900, 900, 30, false) end)
        eq(#asked, 0) eq(#Route.plan.areas, 1) eq(told[#told].key, "editNoChange") eq(rawequal(Route.legs[1], leg), true)
        expectLeg(Route.legs[1], RING[1], RING[2], RING[3], "following")
        sameAsKept("following")
        -- A St (the stretch driven first) is part of the leg the router made, and an area on it is read when the leg is worked out
        -- again: asked, though the car is past it.
        -- (Undo works the route out again from the car, so each case begins again.)
        ring()
        Route.start()
        px, py = 200, 0
        Trip.update(px, py, 0)
        asked[1] = nil
        Actions.edit("Never enter", function() return Route.addArea(100, 5, 2, true) end)
        eq(#asked, 1, "on a stretch the leg drove") eq(#Route.plan.areas, 0)
        -- On Back St, the stretch the car is on, behind it at (150, 0): the router prices the stretch whole.
        asked[1] = nil
        Actions.edit("Never enter", function() return Route.addArea(150, 0, 10, true) end)
        eq(#asked, 1, "asked: the stretch under the car is marked whole") eq(#Route.plan.areas, 0)
        eq(string.find(asked[1].text, "(it is 110 m now)", 1, true) ~= nil, true, asked[1].text)
        Route.clear() Route.resetUndo()
    end)
end)

test("an area over the off-road way to the road or to a stop is not read by the router: applied, and the route worked out again is the same", function()
    withAsk(function(asked, told)
        T.town2()
        px, py, now, driving = 130, 10, 0, true
        Route.clear() Route.resetUndo() Trip.view = nil
        Route.objective = "short"
        Route.goTo({ name = "One", x = 300, y = 10 })
        eq(Route.legs[1].startGap, 10, "the player is 10 tiles from Back St (y = 0)")
        -- On the 10 tiles drawn from the player to the road, 5 from Back St and from the player: the router prices those tiles at
        -- a fixed cost, so it is not read.
        Actions.edit("Never enter", function() return Route.addArea(130, 5, 2, true) end)
        eq(#asked, 0) eq(#Route.plan.areas, 1)
        expectLeg(Route.legs[1], { 130, 0, 300, 0, 300, 10 }, { "Back St", "B St" }, 190, "start gap") -- 10 to the road, 170 east, 10 down
        sameAsKept("start gap")
        ring()
        Route.clear() Route.resetUndo()
        Route.goTo({ name = "Off", x = 250, y = -10 })
        eq(Route.legs[1].endGap, 10, "10 tiles above Back St at x = 250")
        Actions.edit("Never enter", function() return Route.addArea(250, -5, 2, true) end)
        eq(#asked, 0) eq(#Route.plan.areas, 1)
        expectLeg(Route.legs[1], { 100, 10, 100, 0, 250, 0 }, { "A St", "Back St" }, 170, "end gap") -- 10 up, 150 east, 10 to the stop
        sameAsKept("end gap")
        Route.clear() Route.resetUndo()
    end)
end)

-- Probes of the reviewers: an area that the line drawn on the map does not touch and the router reads all the same.
test("an area on the stretch of the route past the stop, or on the unused part of the stretch it drives, is asked about: the router prices the stretch whole", function()
    withAsk(function(asked, told)
        ring()
        -- Never enter (300, 45), radius 3: on B St, past the stop (300, 10). The stretch of B St the route ends on is shut whole.
        Actions.edit("Never enter", function() return Route.addArea(300, 45, 3, true) end)
        eq(#asked, 1, "past the stop on the same stretch: asked") eq(#Route.plan.areas, 0)
        Route.clear() Route.resetUndo()
        -- Two roads side by side, y = 0 and y = 10, joined at both ends; the route (200, 0) to (800, 0) is on the first, the stretch of
        -- it 0 to 1000 whole. A hard area of radius 25 at (50, -20) is on the unused part of that stretch.
        Roads.build({ T.street("Main", 8, 0, 0, 1000, 0), T.street("Parallel", 8, 0, 10, 1000, 10), T.street("Link W", 8, 0, 0, 0, 10), T.street("Link E", 8, 1000, 0, 1000, 10) })
        px, py, now, driving = 200, 0, 0, true
        Route.clear() Route.resetUndo() Trip.view = nil
        Route.objective = "short"
        Route.goTo({ name = "East", x = 800, y = 0 })
        eq(Route.length, 600)
        asked[1] = nil
        Actions.edit("Never enter", function() return Route.addArea(50, -20, 25, true) end)
        eq(#asked, 1, "the unused part of a stretch the route drives: asked") eq(#Route.plan.areas, 0)
        -- And an area touching neither road, or only the parallel one's far end, is not: applied, and the route worked out again is the same.
        Actions.edit("Avoid", function() return Route.addArea(500, 60, 5, false) end)
        eq(#asked, 1) eq(#Route.plan.areas, 1)
        expectLeg(Route.legs[1], { 200, 0, 800, 0 }, { "Main" }, 600, "an area touching nothing")
        sameAsKept("an area touching nothing")
        Route.clear() Route.resetUndo()
    end)
end)

test("a hard area that contains a stop, or the point the leg ends at, is asked about, however small the way to the road", function()
    withAsk(function(asked, told)
        Roads.build({ T.street("Main", 8, 0, 0, 1000, 0), T.street("Parallel", 8, 0, 10, 1000, 10), T.street("Link W", 8, 0, 0, 0, 10), T.street("Link E", 8, 1000, 0, 1000, 10) })
        px, py, now, driving = 200, 0, 0, true
        Route.clear() Route.resetUndo() Trip.view = nil
        Route.objective = "short"
        -- The stop (800, 2) is 2 tiles from Main; the hard circle of radius 25 at (800, 26) is 26 from Main, and holds the stop (24 away).
        Route.goTo({ name = "Near", x = 800, y = 2 })
        eq(Route.legs[1].endGap, 2)
        Actions.edit("Never enter", function() return Route.addArea(800, 26, 25, true) end)
        eq(#asked, 1, "the stop is inside the area: the leg would be a straight line, 'inside a no-go area'") eq(#Route.plan.areas, 0)
        -- The stop (200, -2.5), 2.5 from Main, and a circle of radius 3.5 at (200, -4): 1.5 from the stop, 4 from Main.
        Route.clear() Route.resetUndo()
        px, py = 500, 0
        Route.goTo({ name = "Close", x = 200, y = -2.5 })
        asked[1] = nil
        Actions.edit("Never enter", function() return Route.addArea(200, -4, 3.5, true) end)
        eq(#asked, 1, "the stop is inside the area, which does not touch the road") eq(#Route.plan.areas, 0)
        -- The same small circle as a soft one is not read there (only a hard one makes a leg a straight line), and touches no stretch:
        asked[1] = nil
        Actions.edit("Avoid", function() return Route.addArea(200, -4, 3.5, false) end)
        eq(#asked, 0) eq(#Route.plan.areas, 1)
        expectLeg(Route.legs[1], { 500, 0, 200, 0 }, { "Main" }, 302.5, "a soft area over a stop") -- 300 west, 2.5 to the stop
        sameAsKept("a soft area over a stop")
        Route.clear() Route.resetUndo()
    end)
end)

-- More probes of the reviewers: what the router reads that a look at the route does not show.
test("the stretches the start is seeded from: a hard area over the nearest ones takes the route's way in, so it is asked about", function()
    withAsk(function(asked, told)
        -- Four roads meet at (0, 0): East to (900, 0) and three branches west, W1 along y = 0 and W2, W3 off it by up to 10 at x = -1000.
        -- The start (-5, 0) is on W1 and within 0.05 of W2 and W3: the three nearest stretches, of which Roads.near keeps three, so the way in
        -- is by a branch (5 tiles to (0, 0)) and then East: 905 tiles. East, 5 off, is not among the seeds.
        Roads.build({ T.street("East", 8, 0, 0, 900, 0), T.street("W1", 8, 0, 0, -1000, 0), T.street("W2", 8, 0, 0, -1000, 10), T.street("W3", 8, 0, 0, -1000, -10) })
        px, py, now, driving = -5, 0, 0, true
        Route.clear() Route.resetUndo() Trip.view = nil
        Route.objective = "short"
        Route.goTo({ name = "East end", x = 900, y = 0 })
        eq(Route.legs[1].direct, nil) near(Route.length, 905, 0.5)
        -- A hard circle of radius 100 at (-500, 0) holds all three branches (0, 5 and -5 off y = 0 at x = -500): no seed is left, the way in is
        -- shut, and the router makes the leg a straight line. The route on screen goes east by a branch, so the edit changes it: asked.
        Actions.edit("Never enter", function() return Route.addArea(-500, 0, 100, true) end)
        eq(#asked, 1, "asked: the way in is shut") eq(#Route.plan.areas, 0)
        eq(asked[1].yes(), true)
        eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "avoided roads") near(Route.length, 905, 0.5, "the straight line")
        Route.clear() Route.resetUndo()
    end)
end)

test("a straight leg kept after the player moved is judged from its own inputs, not from where the player is", function()
    withAsk(function(asked, told)
        T.town2()
        px, py, now, driving = 100, 10, 0, false
        Route.clear() Route.resetUndo() Trip.view = nil
        Route.objective = "short"
        Route.goTo({ name = "One", x = 150, y = 10 })
        eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "close")
        -- The player walks off to (100, 40). A hard area at (125, 10), radius 10, is across the old straight way (100, 10) to (150, 10): the
        -- short walk straight is not taken when a hard area is across it. The line from (100, 40) to the stop does not touch it.
        px, py = 100, 40
        Actions.edit("Never enter", function() return Route.addArea(125, 10, 10, true) end)
        eq(#asked, 1, "asked: the leg shown, from its own start, would not be a straight line") eq(#Route.plan.areas, 0)
        Route.clear() Route.resetUndo()
    end)
end)

test("a walking straight leg kept after the player has walked on: a hard area across the way from where they are now is asked about", function()
    withAsk(function(asked, told)
        -- On foot, the stop (100, 0) is 100 tiles from (0, 0): closer than 140, a straight line. A road "Side St" runs (50, 60) to (50, 0) to (110, 0).
        Roads.build({ T.street("Side St", 8, 50, 60, 50, 0, 110, 0) })
        px, py, now, driving = 0, 0, 0, false
        Route.clear() Route.resetUndo() Trip.view = nil
        Route.objective = "short"
        Route.goTo({ name = "There", x = 100, y = 0 })
        eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "close")
        -- The player walks to (50, 50). A hard circle at (75, 25), radius 10, is on the straight way from there to the stop (100, 0): the router, which
        -- reads where the player is, would not take the short walk but a road, 100 tiles. From the leg's own start (0, 0) the line is 25 off.
        px, py = 50, 50
        Actions.edit("Never enter", function() return Route.addArea(75, 25, 10, true) end)
        eq(#asked, 1, "asked") eq(#Route.plan.areas, 0)
        Route.clear() Route.resetUndo()
    end)
end)

test("Soften from the conflict row is asked about: hard areas made soft are a different route, which no look at the old one shows", function()
    withAsk(function(asked, told)
        ring()
        -- The start (100, 10) is inside a hard area, so the way is a straight line, 200 tiles, "inside a no-go area".
        Route.addArea(100, 10, 15, true)
        eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "inside a no-go area")
        local straight = Route.length
        Actions.edit("Soften", function() return Route.softenAvoided() end)
        eq(#asked, 1, "asked: the route would be the road, not the straight line") eq(#told, 0)
        eq(Route.length, straight, "nothing changed until yes") eq(Route.plan.areas[1].hard, true)
        eq(asked[1].yes(), true)
        eq(Route.plan.areas[1].hard, nil) eq(not Route.legs[1].direct, true)
        Route.clear() Route.resetUndo()
    end)
end)

test("a straight leg chosen because the road is too long on foot: a soft area on the road the router picked makes it pick another, so it is asked", function()
    withAsk(function(asked, told)
        -- On foot, 150 tiles apart. A wide road (speed 22) round by two corners, 450 tiles: the cheapest way, but over 2.2 times the straight
        -- way (330), so the leg is a straight line, "shorter on foot". A narrow one (speed 8) of some 250 tiles is dearer.
        Roads.build({ T.street("Wide Loop", 13, 0, 0, 0, 150, 150, 150, 150, 0), T.street("Narrow Way", 4, 0, 0, 75, 100, 150, 0) })
        px, py, now, driving = 0, 0, 0, false
        Route.clear() Route.resetUndo() Trip.view = nil
        Route.objective = "fast"
        Route.goTo({ name = "Across", x = 150, y = 0 })
        eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "shorter on foot")
        -- A soft area on the wide road makes it four times dearer: the router would take the narrow way (250 tiles, under 330), a road.
        Actions.edit("Avoid", function() return Route.addArea(75, 150, 5, false) end)
        eq(#asked, 1, "asked: the leg would be the narrow road, not a straight line") eq(#Route.plan.areas, 0)
        eq(string.find(asked[1].text, "Avoid: the route becomes ", 1, true) == 1, true, asked[1].text)
        Route.clear() Route.resetUndo()
    end)
end)

-- A route with no legs, and a route that changes while the router is asked.
test("an area added to a finished route, which has no legs, does not fail", function()
    withAsk(function(asked, told)
        ring()
        Route.setDone(Route.plan.stops[1], true)
        eq(#Route.legs, 0, "every stop reached: no legs")
        local ok, why = pcall(Actions.edit, "Avoid", function() return Route.addArea(900, 900, 30, false) end)
        eq(ok, true, tostring(why)) eq(#Route.plan.areas, 1) eq(#told == 0 or told[#told].key ~= "searchFailed", true)
        Route.clear() Route.resetUndo()
    end)
end)

test("a leg that goes, or a route that changes, while the router is being asked ends the preview as changed", function()
    withAsk(function(asked, told)
        local saved = Route.env.background
        local job = nil
        local ended = {}
        for _, how in ipairs({ "legs gone", "route changed" }) do
            ring()
            Route.env.background = function(advance, finished, failed) job = { advance = advance, finished = finished } end
            local got, why = nil, nil
            Route.preview(function() return Route.addArea(900, 900, 30, false) end, function(p, problem) got, why = p, problem end)
            job.advance() -- a first step: asking the router about the first leg
            if how == "legs gone" then Route.legs = {} else Route.version = Route.version + 1 end
            local guard = 0
            while not job.advance() do guard = guard + 1 if guard > 2000 then error("never done") end end
            job.finished()
            eq(got, nil, how) eq(why, "changed", how)
            Route.clear() Route.resetUndo()
        end
        Route.env.background = saved
    end)
end)

test("a hard area that holds the player, off the legs on screen, is asked about with the question that says a leg is left without a road", function()
    withAsk(function(asked, told)
        ring()
        -- The player is at (0, 300), a long way from the route; a hard circle of radius 40 there holds them.
        px, py = 0, 300
        Actions.edit("Never enter", function() return Route.addArea(0, 300, 40, true) end)
        eq(#asked, 1, "asked: from here the way would be a straight line, inside a no-go area") eq(#Route.plan.areas, 0)
        eq(string.find(asked[1].text, "This leaves the way to One without a road (an end is inside a no-go area", 1, true) == 1, true, asked[1].text)
        Route.clear() Route.resetUndo()
    end)
end)

test("chosen parts of roads: a distant area applied without a question leaves each part's span with its own road, and the second is not marked driven", function()
    withAsk(function(asked, told)
        -- Two roads in a line: A (0, 0) to (400, 0), B (400, 0) to (1000, 0). Parts of them to use: 100 to 200 on A, 600 to 700 on B.
        Roads.build({ T.street("Road A", 8, 0, 0, 400, 0), T.street("Road B", 8, 400, 0, 1000, 0) })
        px, py, now, driving = 0, 0, 0, true
        Route.clear() Route.resetUndo() Trip.view = nil
        Route.objective = "short"
        Route.goTo({ name = "End", x = 1000, y = 0 })
        eq(Route.chooseRoad(Roads.at(150, 0, 10), "use", "E", { x1 = 100, y1 = 0, x2 = 200, y2 = 0 }), true)
        eq(Route.chooseRoad(Roads.at(650, 0, 10), "use", "E", { x1 = 600, y1 = 0, x2 = 700, y2 = 0 }), true)
        eq(#Route.legs[1].viaSpans, 2)
        Route.start()
        -- Drive the first part: the car is at 205, past its end.
        for _, x in ipairs({ 50, 150, 205 }) do now = now + 1000 px, py = x, 0 Trip.update(px, py, 0) end
        eq(Route.plan.vias[1].passed, true, "the first part is driven") eq(Route.plan.vias[2].passed, nil)
        -- A distant area at 250: the router gives the same leg, so it is applied and the leg kept.
        local leg = Route.legs[1]
        Actions.edit("Avoid", function() return Route.addArea(250, 400, 30, false) end)
        eq(#asked, 0) eq(rawequal(Route.legs[1], leg), true) eq(#Route.plan.areas, 1)
        eq(#leg.vias, 2, "the leg still has both its chosen roads, as its spans have") eq(leg.vias[1], Route.plan.vias[1]) eq(leg.vias[2], Route.plan.vias[2])
        -- The car on to 260: the second part (600 to 700) is far ahead, and is not marked driven.
        now = now + 1000 px, py = 260, 0 Trip.update(px, py, 0)
        eq(Route.plan.vias[2].passed, nil, "the second part is not marked driven")
        Route.clear() Route.resetUndo()
    end)
end)

test("a hint is answered from only when the car is on its road: after moving from a wide road onto a narrow one beside it, it is the narrow one", function()
    -- A wide road (width 13) along y = 0 and a narrow one (width 4) along y = 10, not joined.
    Roads.build({ { name = "Wide", width = 13, pts = { 0, 0, 300, 0 } }, { name = "Narrow", width = 4, pts = { 0, 10, 300, 10 } } })
    local wide, narrow = nil, nil
    for _, e in ipairs(Roads.edges) do if e.street.name == "Wide" then wide = e else narrow = e end end
    -- The hint is the wide road, confirmed; the car is at (100, 10), 10 off the wide road (within the reach of 12, past 6.5 + 2) and on the narrow.
    local edge = Roads.under(100, 10, 12, { edge = wide, seg = 1, confirmed = true })
    eq(edge, narrow, "the narrow road, not the hint")
    -- And on the wide road, 3 off its middle (within 6.5 + 2), the hint answers.
    eq((Roads.under(100, 3, 12, { edge = wide, seg = 1, confirmed = true })), wide)
end)

test("a lock, with the player a hair from where the route was worked out, is applied and the legs on screen are kept", function()
    withAsk(function(asked, told)
        ring()
        local legs, leg = Route.legs, Route.legs[1]
        px, py = 100.05, 10
        Actions.edit("lock", function() return Route.setRule(Route.plan.stops[1], "locked", true) end)
        eq(#asked, 0, "not asked: nothing the router reads") eq(Route.plan.stops[1].locked, true) eq(#told, 0)
        eq(rawequal(Route.legs, legs), true) eq(rawequal(Route.legs[1], leg), true) eq(Route.length, 220)
        eq(Route.legs[1].stop, Route.plan.stops[1], "its stop is the plan's own")
        expectLeg(Route.legs[1], RING[1], RING[2], RING[3], "a lock")
        sameAsKept("a lock")
        -- Far from where it was worked out, the same: no leg depends on it.
        px, py = 300, 90
        Actions.edit("unlock", function() return Route.setRule(Route.plan.stops[1], "locked", false) end)
        eq(#asked, 0) eq(rawequal(Route.legs[1], leg), true) eq(Route.length, 220)
        Route.clear() Route.resetUndo()
    end)
end)

test("after the player has moved, an area far from the route to go changes nothing and an area over it is asked about with the length shown", function()
    withAsk(function(asked, told)
        ring()
        local leg = Route.legs[1]
        px, py = 300, 90
        Actions.edit("Avoid", function() return Route.addArea(900, 900, 30, false) end)
        eq(#asked, 0) eq(rawequal(Route.legs[1], leg), true) eq(Route.length, 220)
        expectLeg(Route.legs[1], RING[1], RING[2], RING[3], "an area far away, the player moved")
        sameAsKept("an area far away, the player moved")
        -- (Undo would work the route out again from here, so the second case begins again.)
        ring()
        px, py = 300, 90
        -- The route not being followed, the line to go is the whole of it, through the area at (200, 0). The question is the
        -- preview's: 80 tiles from (300, 90) (B St only), against the 220 shown, and says the preview is from another place.
        Actions.edit("Never enter", function() return Route.addArea(200, 0, 20, true) end)
        eq(#asked, 1)
        eq(string.find(asked[1].text, "Never enter: the route becomes 80 m (it is 220 m now)", 1, true) == 1, true, asked[1].text)
        eq(string.find(asked[1].text, "The route is worked out again from where you are.", 1, true) ~= nil, true, asked[1].text)
        -- Yes installs exactly that preview: its legs, from (300, 90).
        eq(asked[1].yes(), true) eq(#Route.plan.areas, 1) eq(Route.length, 80)
        Route.clear() Route.resetUndo()
    end)
end)

test("a Yes after the player has moved on installs the preview that was approved, whatever the move", function()
    withAsk(function(asked, told)
        ring()
        local lines = sunkLog(function() Actions.edit("Never enter", function() return Route.addArea(200, 0, 20, true) end) end)
        eq(#asked, 1)
        -- The preview was worked out from (100, 10): down A St to Main St 90, along it 200, up B St 90: 380 tiles.
        px, py = 100, 70
        eq(asked[1].yes(), true)
        eq(#Route.plan.areas, 1) eq(#asked, 1, "not asked again") eq(Route.length, 380, "its legs, as approved") eq(#told, 0)
        Route.clear() Route.resetUndo()
    end)
end)

test("a preview that is not an edit, as Best via makes, is refused only when the route changed, and says as the others do", function()
    withAsk(function(asked, told)
        ring()
        local got = nil
        Route.preview(function() return Route.addArea(200, 0, 20, true) end, function(p) got = p end)
        eq(Actions.installPreview("best via", got), true) eq(Route.length, 380)
        local again = nil
        Route.preview(function() return Route.addArea(200, 60, 5, false) end, function(p) again = p end)
        Route.setReturn(true)
        eq(Actions.installPreview("best via", again), false) eq(told[#told].key, "previewStale")
        -- Best via's question sets the length against the one shown, as the others do (the same helper).
        -- Like with like: while following, the length shown leaves out the way to the road, which `before` has: a player standing 10
        -- tiles off the road, 180 shown and 190 from here, is not told the route is worked out again.
        local now, note = Actions.previewNow({ before = 190, shown = 180, shownRemaining = true, beforeStartGap = 10 })
        eq(now, 190) eq(note, nil)
        now, note = Actions.previewNow({ before = 190, shown = 180, shownRemaining = false })
        eq(now, 180) eq(note, "The route is worked out again from where you are.")
        local p = { before = 80, shown = 220 }
        now, note = Actions.previewNow(p)
        eq(now, 220) eq(note, "The route is worked out again from where you are.")
        now, note = Actions.previewNow({ before = 220, shown = 220.4 })
        eq(now, 220) eq(note, nil)
        Route.clear() Route.resetUndo()
    end)
end)

test("a leg the change leaves without a road is asked about, and a walk made straight by an area over its end is not 'unchanged'", function()
    withAsk(function(asked, told)
        T.town2()
        px, py, now, driving = 100, 10, 0, false
        Route.clear() Route.resetUndo() Trip.view = nil
        Route.objective = "short"
        -- 50 tiles on foot: closer than Route.DIRECT (140), so a straight line ("close").
        Route.goTo({ name = "One", x = 150, y = 10 })
        eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "close")
        Actions.edit("Never enter", function() return Route.addArea(150, 10, 20, true) end)
        eq(#asked, 1, "the way now ends inside an area never to be entered: asked") eq(#told, 0) eq(#Route.plan.areas, 0)
        eq(string.find(asked[1].text, "This leaves the way to One without a road", 1, true) ~= nil, true, asked[1].text)
        Route.clear() Route.resetUndo()
    end)
end)

test("a change that moves the road is previewed, and an answer given after the route changed is refused", function()
    withAsk(function(asked, told)
        ring()
        Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
        Actions.edit("remove Two", function() return Route.removeStop(Route.plan.stops[2]) end)
        eq(#asked, 1, "a stop gone moves the road: asked") eq(#told, 0)
        Route.setReturn(true)
        asked[1].yes()
        eq(told[#told].key, "previewStale") eq(#Route.plan.stops, 3, "nothing applied over the newer route")
        Route.clear() Route.resetUndo()
    end)
end)

-- 3. The maneuver line keeps the distance whole ---------------------------------------------------------------
-- The medium font is 7 px a character here, as the widths worked out by hand below count (the doubles' small font is 6 and each
-- size up is a pixel wider).
local Theme = require "SecondNature/Core/UI/Theme"
D.font(6, 16)
Theme.forget()
local MEDIUM = UIFont.Medium
local function turnView(street, distance)
    return { stop = { name = "End" }, remaining = 900, seconds = 100, more = 0, off = false, direct = false,
        turn = { kind = "left", street = street, x = 0, y = 0 }, turnIn = distance }
end

test("a maneuver line that does not fit gives way in the street's name, then in 'onto ...'; the distance is never cut", function()
    local view = turnView("Perrine St", 150)
    -- The whole line is "Left onto Perrine St in 150 m": 29 characters, 203 px at 7 px a character.
    eq((Navigate.lines(view)), "Left onto Perrine St in 150 m")
    eq((Navigate.lines(view, 210, MEDIUM)), "Left onto Perrine St in 150 m", "fits: as it was")
    -- 175 px is 25 characters. "Left onto " and " in 150 m" are 10 and 9, which leaves 6 for the name with its "...": "Per...".
    eq((Navigate.lines(view, 175, MEDIUM)), "Left onto Per... in 150 m")
    -- 160 px is 22 characters: 3 left for the name, which is just "...".
    eq((Navigate.lines(view, 160, MEDIUM)), "Left onto ... in 150 m")
    -- 100 px is 14 characters: no name fits ("Left onto ... in 150 m" is 22), so "onto ..." goes: "Left in 150 m" is 13.
    eq((Navigate.lines(view, 100, MEDIUM)), "Left in 150 m")
    -- 60 px is 8 characters: only the distance, "150 m" (5), is left.
    eq((Navigate.lines(view, 60, MEDIUM)), "150 m")
end)

test("what the strip and the dock draw: the formatter and then the cut to the width keep the distance whole", function()
    local view = turnView("Perrine St", 150)
    view.turn.kind = "sharp_right"
    -- "Sharp right onto Perrine St in 150 m" is 36 characters. At 200 px (28): "Sharp right onto " is 17, " in 150 m" 9,
    -- 26 leave 2: not even "...". The compact "Sharp right in 150 m" is 20.
    local line = Navigate.lines(view, 200, MEDIUM)
    eq(line, "Sharp right in 150 m")
    eq(Theme.fit(line, 200, MEDIUM), line, "the cut to the width leaves it")
    -- Every width from "150 m" up: what is drawn ends with the distance, whole.
    for w = 35, 300, 7 do
        local drawn = Theme.fit((Navigate.lines(view, w, MEDIUM)), w, MEDIUM)
        eq(string.sub(drawn, -5), "150 m", "at " .. w .. " px: " .. drawn)
    end
end)

test("the strip grows at once when its text does not fit and shrinks only when 12 px or more too wide", function()
    eq(Navigate.stripWidth(300, 301), 301, "a pixel short: grown")
    eq(Navigate.stripWidth(300, 340), 340)
    eq(Navigate.stripWidth(300, 300), nil)
    eq(Navigate.stripWidth(300, 290), nil, "10 px too wide: left")
    eq(Navigate.stripWidth(300, 288), nil, "12 px too wide: left")
    eq(Navigate.stripWidth(300, 287), 287, "13 px too wide: made narrower")
end)

test("the view the dock draws shortens the same line by the same rule", function()
    T.town2()
    px, py, now, driving = 100, 60, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 300, y = 60 })
    Route.start()
    now = 1000 px, py = 100, 80 Trip.update(px, py, 0)
    local v = Navigate.view(nil, nil)
    eq(type(v.fitTitle), "function")
    eq(v.fitTitle(10000, MEDIUM), v.title, "room enough: the title as it is")
    local line = v.fitTitle(10 * 7, MEDIUM)
    eq(string.find(line, "%d+ m$") ~= nil, true, "the distance is kept whole: " .. line)
    Route.clear() Route.resetUndo()
end)

-- 4. Gas stations in places not discovered are said ------------------------------------------------------------
local function station(id, x, y) return { id = id, x = x, y = y, x2 = x + 10, y2 = y + 10, cx = x + 5, cy = y + 5, title = "Gas " .. id, kind = "gasstore", rooms = { gasstore = 1 } } end
local function setWorld(list)
    World.buildings, World.byId, World.byRoom = {}, {}, { gasstore = {} }
    for i, b in ipairs(list) do
        World.buildings[i], World.byId[b.id] = b, b
        World.byRoom.gasstore[#World.byRoom.gasstore + 1] = i
    end
end
local function gasRows(list, discovered)
    px, py, driving = 0, 0, true
    Route.clear() Route.resetUndo()
    Roads.ready = false -- no roads: a straight line from (0, 0) to (1000, 0)
    Route.goTo({ name = "Far", x = 1000, y = 0 })
    Gas.env.lineStepper = Route.lineStepper
    Gas.env.version = function() return Route.version end
    Gas.env.progress = Route.progress
    Gas.env.busy = function() return false end
    Gas.env.position = function() return 0, 0 end
    Gas.env.infinite = function() return false end
    Gas.env.square = function() return nil end
    setWorld(list)
    local saved = Game.discovered
    Game.discovered = function() return function(b) return discovered[b.id] == true end end
    local action
    for _, a in ipairs(Actions.routeChildren()) do if a.id == "gas" then action = a end end
    local step, out = action.job({})
    local guard = 0
    while not step() do guard = guard + 1 if guard > 2000 then error("never done") end end
    local rows = action.children({}, out)
    Roads.ready = true
    Game.discovered = saved
    Route.clear() Route.resetUndo()
    return rows, out
end
local function joined(rows) local t = {} for _, r in ipairs(rows) do t[#t + 1] = r.label or "" end return table.concat(t, "\n") end

test("with stations only in places not discovered, the menu says none are in places discovered and how many are in places not", function()
    -- Two stations near the route (40 and 20 tiles off, 400 and 700 along it), neither discovered, both within the 1,500 reach.
    local rows, out = gasRows({ station("a", 400, 40), station("b", 700, 20) }, {})
    eq(out.hidden, 2) eq(#out.list, 0)
    eq(rows[1].info, true)
    eq(string.find(rows[1].label, "None in places you have discovered; 2 in places you haven't", 1, true) ~= nil, true, rows[1].label)
    eq(string.find(rows[1].label, "No known gas station", 1, true), nil, "the old line is not said as well")
end)

test("with some discovered, the rest are counted in a row of their own as the search counts them", function()
    local rows, out = gasRows({ station("a", 400, 40), station("b", 700, 20) }, { a = true })
    eq(out.hidden, 1) eq(#out.list, 1)
    eq(string.find(rows[1].label, "Gas a", 1, true) ~= nil, true)
    eq(string.find(joined(rows), "1 more in places you haven't discovered", 1, true) ~= nil, true, joined(rows))
end)

test("stations too far, or behind the start, are not counted as in places not discovered; with none anywhere the old line stays", function()
    -- (400, 1600) is 1,600 off the route: past the 1,500 reach. (-305, 100) lies behind the start of the route.
    local rows, out = gasRows({ station("far", 400, 1600), station("behind", -305, 100) }, {})
    eq(out.hidden, 0)
    eq(rows[1].label, "No known gas station within 1500 m of the route still to go") eq(rows[1].id, "none")
    -- All discovered: nothing is hidden and nothing extra is said.
    local rows2, out2 = gasRows({ station("a", 400, 40) }, { a = true })
    eq(out2.hidden, 0)
    eq(string.find(joined(rows2), "haven't", 1, true), nil)
end)

local function hiddenJob(list)
    px, py, driving = 0, 0, true
    Route.clear() Route.resetUndo()
    Roads.ready = false
    Route.goTo({ name = "Far", x = 1000, y = 0 })
    Roads.ready = true
    Gas.env.lineStepper = Route.lineStepper
    Gas.env.version = function() return Route.version end
    Gas.env.progress = function() return 0 end
    Gas.env.busy = function() return false end
    Gas.env.position = function() return 0, 0 end
    Gas.env.infinite = function() return false end
    Gas.env.square = function() return nil end
    setWorld(list)
    local step, out = Gas.job(function() return false end)
    local guard = 0
    while not step() do guard = guard + 1 if guard > 2000 then error("never done") end end
    return out
end

test("the count of stations in places not discovered is moved on with the player, every one of them, and one now behind is not counted", function()
    -- Stations 40 off the route (the middle of the first is at x = 100, of the second at x = 500): 100 and 500 along it.
    local out = hiddenJob({ station("a", 95, 35), station("b", 495, 35) })
    eq(out.hidden, 2) eq(#out.hiddenAhead, 2)
    near(out.hiddenAhead[1], 100, 1e-6) near(out.hiddenAhead[2], 500, 1e-6)
    -- The player has gone 300 along: the first is 200 behind, the second 200 ahead.
    Gas.env.progress = function() return 300 end
    eq(Gas.publish(out, nil), true)
    eq(out.hidden, 1) near(out.hiddenAhead[1], 200, 1e-6)
    -- Sixty-five stations 100 along the route: all are kept (a bound by the map, not by a number here), and all are passed.
    local many = {}
    for i = 1, 65 do many[i] = station("m" .. i, 95, 35) end
    out = hiddenJob(many)
    eq(out.hidden, 65) eq(#out.hiddenAhead, 65)
    Gas.env.progress = function() return 300 end
    Gas.publish(out, nil)
    eq(out.hidden, 0, "all 65 are behind now")
    Route.clear() Route.resetUndo()
end)

test("a station in a place not discovered is measured as one discovered is: behind the start it is not counted", function()
    -- A route that loops: east along y = 0 to (1000, 0), north to (1000, 400), west to (0, 400), south to (0, 50).
    -- S1 (-100, 10) is 100.5 from the start (0, 0), the nearest point of the route (the last stretch, x = 0 from y = 400 to
    -- 50, is 107.7 away at (0, 50)), and lies behind it. S2 (500, 100) is 100 from y = 0, 300 from y = 400: ahead.
    -- S3 (900, 200) is 100 from x = 1000: ahead.
    local pts = { 0, 0, 1000, 0, 1000, 400, 0, 400, 0, 50 }
    local function run(known)
        px, py, driving = 0, 0, true
        Gas.env.lineStepper = function()
            local at = 1
            return function(limit)
                if at > #pts then return nil end
                local out = {}
                while at <= #pts and #out < limit * 2 do out[#out + 1], out[#out + 2] = pts[at], pts[at + 1] at = at + 2 end
                return out
            end
        end
        Gas.env.version = function() return 1 end
        Gas.env.progress = function() return 0 end
        Gas.env.busy = function() return false end
        setWorld({ station("s1", -105, 5), station("s2", 495, 95), station("s3", 895, 195) })
        local step, out = Gas.job(known)
        local guard = 0
        while not step() do guard = guard + 1 if guard > 2000 then error("never done") end end
        return out
    end
    local seen = run(function() return true end)
    eq(seen.found, 2) eq(seen.behind, 1) eq(seen.hidden, 0)
    local unseen = run(function() return false end)
    eq(unseen.hidden, 2, "the same two, counted as not discovered, and the one behind is not among them") eq(unseen.found, 0)
    eq(#unseen.list, 0)
end)

T.finish()
