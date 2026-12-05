-- Found by game test batch 7 (tools/trace.py row TEL-08): one departure from the route was counted several times for the "You left the planned
-- way here N times" proposals, since a car that keeps driving away is rerouted every 9 s and every reroute counted, and the place counted was where the
-- player was at the reroute, on the road driven instead, not the planned road that was left. Expected values are worked out by hand here from the
-- town of tests/lib.lua (Main St y = 100 from x 0 to 400, A St x = 100 and B St x = 300 from y 0 to 96, Back St y = 0 from x 97 to 303), never taken
-- from the code under test:
--   from (150, 0) to a goal at (300, 60) the planned way is Back St east to B St and down it: points (150,0) (300,0) (300,60), 210 tiles. Off it
--   is more than 28 tiles (a car) from the planned leg. The reroute comes once the player has been off it for 2.5 s (the default) and at least 5 s
--   after the one before. A reroute from (200, 60) gives a way by Main St: (200,100) (300,100) (300,60), 40 tiles of it before the first point.
--   The cells of Travel.offs are 40 tiles wide: a place (x, y) is cell floor(x / 40) .. "_" .. floor(y / 40).
--   lua5.1 tests/run.lua [path to the game's media folder] lab_b7_departure
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Travel = require "KnoxAtlas/Travel"
local Work = require "KnoxAtlas/Work"
T.quietLog()
local files = {}
T.installGame({ files = function() return files end })

local px, py, now = 0, 0, 0
Route.env = { position = function() return px, py end, driving = function() return true end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
local function settle() for _ = 1, 2000 do if not Work.busy() then return end Work.tick(5, 5) end error("work did not finish") end

-- The player at (x, y) at time t (ms); the route's own version before and after tells whether it was worked out again.
local function at(t, x, y)
    now, px, py = t, x, y
    local before = Route.version
    Trip.update(x, y, 0)
    settle()
    return Route.version - before
end
local function count()
    local cells, total = {}, 0
    for key, o in pairs(Travel.offs) do cells[#cells + 1] = key .. "=" .. o.n total = total + o.n end
    table.sort(cells)
    return table.concat(cells, ","), total
end
local function begin()
    T.town2()
    Travel.reset()
    Trip.departure, Trip.lastOn, Trip.offSince, Trip.rerouted, Trip.leg = nil, nil, nil, nil, nil
    Route.clear() Route.resetUndo()
    px, py, now = 150, 0, 0
    Route.goTo({ name = "Goal", x = 300, y = 60 })
    settle()
    local leg = Route.legs[1]
    eq(table.concat(leg.pts, ","), "150,0,300,0,300,60", "the planned way")
    eq(at(0, 150, 0), 0) eq(at(1000, 200, 0), 0, "on the planned way")
end

test("a car that keeps driving away is rerouted every time, and the departure is counted once, at the planned road it left", function()
    begin()
    -- Off from t = 2000 at (200, 60), 60 tiles from the planned leg; 2.6 s later (4600) the reroute: the first departure, at the place last on the planned way,
    -- (200, 0): cell 5_0 (not (200, 60), cell 5_1, the road driven instead).
    eq(at(2000, 200, 60), 0, "off, not yet")
    eq(at(4000, 200, 60), 0, "2 s: not yet")
    eq(at(4600, 200, 60), 1, "rerouted")
    eq(count(), "5_0=1")
    eq(table.concat(Route.legs[1].pts, ","), "200,100,300,100,300,60", "by Main St, which the car is not following")
    -- Driving on away from both: off the new way from t = 5000, 4,700 ms before 9,700 and 5.1 s after the last reroute: rerouted again, not counted.
    eq(at(5000, 200, 200), 0) eq(at(7000, 200, 250), 0) eq(at(9000, 200, 350), 0, "4.4 s after the reroute: too soon for another")
    eq(at(9700, 200, 400), 1, "rerouted again")
    eq(count(), "5_0=1", "the same departure")
    -- And again 5 s after that (14,800 is 5.1 s after 9,700), the car still going away.
    eq(at(12000, 200, 450), 0) eq(at(14800, 200, 500), 1, "rerouted a third time")
    eq(count(), "5_0=1", "still the one departure")
    -- Three proposals' worth of counting needs three departures, not three reroutes of one.
    eq(#Travel.proposals(), 0)
end)

test("a departure is counted again when the route was changed by the player's choice", function()
    begin()
    eq(at(2000, 200, 60), 0) eq(at(4600, 200, 60), 1) eq(count(), "5_0=1")
    -- The player asks for the route again from where they are (any other Route.calculate: a stop, a road, an area, a vehicle entered): the way worked
    -- out is a new one, and the player is on it for a stretch. Driving the planned way again from (150, 0), leaving it again at (200, 0).
    Route.calculate("the player changed the route")
    settle()
    px, py = 150, 0
    Route.calculate("the player changed the route")
    settle()
    eq(table.concat(Route.legs[1].pts, ","), "150,0,300,0,300,60")
    eq(at(10000, 150, 0), 0) eq(at(11000, 200, 0), 0)
    eq(at(12000, 200, 60), 0) eq(at(14600, 200, 60), 1, "10 s after the first reroute")
    eq(count(), "5_0=2", "a second departure, from the same road")
end)

test("a departure is counted again once the way worked out was followed, at the road of that way that was left", function()
    begin()
    eq(at(2000, 200, 60), 0) eq(at(4600, 200, 60), 1) eq(count(), "5_0=1")
    -- The car takes the way worked out: on Main St at (200, 100) (the start of it), (250, 100) 50 tiles along, (290, 100) 90 tiles along: followed (60 or more).
    eq(at(5000, 200, 100), 0) eq(at(6000, 250, 100), 0)
    eq(Trip.departure ~= nil, true, "50 tiles along it: still the departure")
    eq(at(7000, 290, 100), 0)
    eq(Trip.departure, nil, "90 tiles along it: over")
    -- Off that way at (290, 200) from t = 8000, the reroute 2.7 s later (10,700, 6.1 s after the last): the second departure, at where it was last on that
    -- way: (290, 100), cell 7_2.
    eq(at(8000, 290, 200), 0) eq(at(10700, 290, 200), 1)
    eq(count(), "5_0=1,7_2=1")
end)

test("a way the player was never on is not left", function()
    begin()
    eq(at(2000, 200, 60), 0) eq(at(4600, 200, 60), 1) eq(count(), "5_0=1")
    -- The car never joins the way worked out; the route is worked out again by the player's choice, from far away, and the car keeps on: the leg is one
    -- it has never been on, so leaving it is nothing counted.
    Route.calculate("the player changed the route")
    settle()
    eq(at(20000, 200, 400), 0) eq(at(23000, 200, 450), 1, "rerouted")
    eq(count(), "5_0=1", "not a departure from a way it was never on")
end)

test("three departures at one place are the proposal, whatever the reroutes between", function()
    begin()
    for round = 1, 3 do
        local t = round * 100000
        if round > 1 then
            -- Each time on the planned way again: the player asks for the route from (150, 0).
            px, py = 150, 0
            Route.calculate("the player changed the route")
            settle()
            Trip.rerouted = nil
        end
        eq(at(t, 150, 0), 0) eq(at(t + 1000, 200, 0), 0)
        eq(at(t + 2000, 200, 60), 0) eq(at(t + 4600, 200, 60), 1, "rerouted")
        -- The car keeps driving away: two more reroutes, none counted.
        eq(at(t + 6000, 200, 200), 0) eq(at(t + 10000, 200, 300), 1) eq(at(t + 11000, 200, 350), 0) eq(at(t + 15200, 200, 400), 1)
    end
    eq(count(), "5_0=3")
    local p = Travel.proposals()
    eq(#p, 1) eq(p[1].n, 3, "You left the planned way here 3 times") eq(p[1].x, 200) eq(p[1].y, 0, "at the planned road: Back St, not the road driven")
    eq(require("KnoxAtlas/Roads").at(p[1].x, p[1].y, 30).street.name, "Back St", "the road the proposal names")
end)

test("a leg never joined opens no departure: the first real departure after it is counted", function()
    -- From (200, 60) the planned way is Main St: (200,100) (300,100) (300,60), its start 40 tiles from the car.
    T.town2()
    Travel.reset()
    Trip.departure, Trip.lastOn, Trip.offSince, Trip.rerouted, Trip.leg = nil, nil, nil, nil, nil
    Route.clear() Route.resetUndo()
    px, py, now = 200, 60, 0
    Route.goTo({ name = "Goal", x = 300, y = 60 })
    settle()
    eq(table.concat(Route.legs[1].pts, ","), "200,100,300,100,300,60")
    eq(at(0, 200, 60), 0, "getting to the road is off it by design")
    -- The car drives away to (200, 200), 100 tiles from the way, never on it: rerouted at 4.6 s, nothing counted, no departure open.
    eq(at(2000, 200, 200), 0) eq(at(4600, 200, 200), 1, "rerouted")
    eq(count(), "", "never on that leg: nothing counted")
    eq(Trip.departure, nil, "and none opened")
    -- It joins the way worked out at (200, 100), follows it 30 tiles (not the 60 that would end a departure), and leaves it at (230, 100).
    eq(at(5000, 200, 100), 0) eq(at(5500, 230, 100), 0)
    eq(at(6000, 230, 200), 0) eq(at(9700, 230, 250), 1, "rerouted 5.1 s after the last")
    -- Counted: where it was last on the way worked out, (230, 100): cell 5_2.
    eq(count(), "5_2=1")
end)

test("a reroute worked out later (the legs on screen wait for it) counts the same, and the departure stays one", function()
    begin()
    local pending = nil
    Route.env.later = function(advance, finished) pending = { advance = advance, finished = finished } end
    local function finish() local p = pending pending = nil while not p.advance() do end p.finished() end
    eq(at(2000, 200, 60), 0) eq(at(4600, 200, 60), 1, "rerouted")
    eq(count(), "5_0=1")
    eq(Route.legs[1].waiting, true, "the old leg waits for the new way")
    -- While it waits there is nothing to be off: no reroute, nothing counted, however long.
    eq(at(9000, 200, 150), 0) eq(at(12000, 200, 250), 0)
    eq(count(), "5_0=1")
    finish()
    eq(table.concat(Route.legs[1].pts, ","), "200,100,300,100,300,60")
    -- Off the new way from 13 s, the car still going away: rerouted at 16 s (more than 5 s after the last, more than 2.5 s off): not counted.
    eq(at(13000, 200, 300), 0) eq(at(16000, 200, 400), 1, "rerouted again")
    eq(count(), "5_0=1", "the same departure")
    finish()
    Route.env.later = nil
end)

T.finish()
