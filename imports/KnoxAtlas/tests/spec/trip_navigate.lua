-- Legs, trips, scoped edits, the way to a chosen road and travel statistics. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] trip_navigate
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near

local Util = require "KnoxAtlas/Util"
local Json = require "KnoxAtlas/Json"
local Roads = require "KnoxAtlas/Roads"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Places = require "KnoxAtlas/Places"
local Store = require "KnoxAtlas/Store"
local Journal = require "KnoxAtlas/Journal"
local Revisit = require "KnoxAtlas/Revisit"
T.quietLog()

-- The stand-ins for the game that the Store and the modules over it need.
local files, resetId, worldName = {}, "7", "Test"
T.installGame({ files = function() return files end, resetId = function() return resetId end, worldName = function() return worldName end })

local town2 = T.town2

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
local function names()
    local out = {}
    for _, s in ipairs(Route.plan and Route.plan.stops or {}) do out[#out + 1] = s.name end
    return table.concat(out, ",")
end

-- Part of a stretch in the plan, the leg and the trip (NAV-16) --------------------------------
local function mainPart(x1, x2, heading)
    return { x1 = x1, y1 = 100, x2 = x2, y2 = 100 }, heading
end
test("a chosen part of a stretch is what the leg drives, and only that part is ticked off", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    local edge = Roads.at(200, 100, 10)
    local part, heading = mainPart(150, 250, "E")
    eq(Route.chooseRoad(edge, "use", heading, part), true)
    local leg = Route.legs[1]
    eq(leg.direct, nil)
    -- From x=130: 20 east to the part, its 100, 50 more to the junction at x=300, 10 up B St.
    near(leg.length, 20 + 100 + 50 + 10, 1)
    near(leg.viaSpans[1][2] - leg.viaSpans[1][1], 100, 0.5, "the part, not the stretch")
    eq(Route.roadChoice(edge), "use") eq(select(3, Route.roadChoice(edge)).x2, 250)
    -- Driving: the part is ticked off at its end, not before and not at the stretch's end.
    Route.start()
    local ticked = {}
    for _, p in ipairs({ { 140, 100 }, { 170, 100 }, { 200, 100 }, { 240, 100 }, { 262, 100 }, { 298, 100 } }) do
        now = now + 1000 px, py = p[1], p[2]
        Trip.update(px, py, 0)
        ticked[#ticked + 1] = Route.plan.vias[1].passed and "y" or "n"
    end
    eq(table.concat(ticked), "nnnnyy", "ticked once its end was reached having been on it, not before")
end)
test("a part shorter than the steps between samples is still driven when the player passed through it", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E", { x1 = 190, y1 = 100, x2 = 196, y2 = 100 })
    Route.start()
    for _, p in ipairs({ { 140, 100 }, { 170, 100 }, { 186, 100 } }) do now = now + 1000 px, py = p[1], p[2] Trip.update(px, py, 0) end
    eq(Route.plan.vias[1].passed, nil, "before it")
    -- A quarter of a second later the car is 14 tiles on: the part lay between the two samples.
    now = now + 250 px, py = 200, 100 Trip.update(px, py, 0)
    eq(Route.plan.vias[1].passed, true, "driven")
    -- A jump no vehicle makes (a teleport) is not driving through it.
    town2() px, py, now = 130, 100, 0
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E", { x1 = 190, y1 = 100, x2 = 196, y2 = 100 })
    Route.start()
    now = 1000 px, py = 140, 100 Trip.update(px, py, 0)
    now = 1250 px, py = 260, 100 Trip.update(px, py, 0)
    eq(Route.plan.vias[1].passed, nil, "not by being somewhere past it")
end)
test("a part whose points are no longer on the road is kept and shown as lost, never moved to another road", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E", { x1 = 150, y1 = 100, x2 = 250, y2 = 100 })
    eq(#Route.lostRoads(), 0)
    -- The map changed: the same stretch is found, but the points lie 60 tiles off it.
    Route.plan.vias[1].part = { x1 = 150, y1 = 160, x2 = 250, y2 = 160 }
    Route.calculate("test")
    eq(#Route.lostRoads(), 1, "shown") eq(#Route.plan.vias, 1, "and kept")
    eq(Route.legs[1].missing, true, "the leg says it is without the chosen road")
    -- Two points too close to be a part of it are lost too.
    Route.plan.vias[1].part = { x1 = 200, y1 = 100, x2 = 201, y2 = 100 }
    Route.calculate("test") eq(#Route.lostRoads(), 1)
    -- A refused part (off the stretch) changes nothing.
    local undos = #Route.undo
    eq(Route.chooseRoad(Roads.at(200, 100, 10), "use", "E", { x1 = 150, y1 = 160, x2 = 250, y2 = 160 }), false)
    eq(#Route.undo, undos, "and is not remembered for undo")
    Route.clear() Route.resetUndo()
end)
test("a saved route keeps the part of a stretch it was given, and a damaged part is refused", function()
    local plan = { stops = { { id = 1, name = "A", x = 1, y = 1 } }, vias = { { key = { street = "Main St", x = 200, y = 100 }, stop = 1, heading = "E", part = { x1 = 150, y1 = 100, x2 = 250, y2 = 100 } } }, avoid = {} }
    local back = Places.aRoute(Json.decode(Json.encode(plan)))
    eq(back ~= nil and back.vias[1].part.x2, 250)
    for _, bad in ipairs({ "text", { x1 = 1, y1 = 1, x2 = 1, y2 = 1 }, { x1 = 1, y1 = 1, x2 = "a", y2 = 1 }, { x1 = 1, y1 = 1 } }) do
        plan.vias[1].part = bad
        eq(Places.aRoute(Json.decode(Json.encode(plan))), nil)
    end
end)

-- Scoped edits and recalculation (NAV-15, NAV-17) ----------------------------------------------------
local function previewOf(change)
    local got = nil
    Route.preview(change, function(p) got = p end)
    return got
end
test("a preview says whether the change moves anything on the road or in the order", function()
    town2() px, py, now, driving = 100, 10, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
    local one, two = Route.plan.stops[1], Route.plan.stops[2]
    -- Rules that only describe a stop or the trip leave every leg depending on what it did.
    eq(previewOf(function() return Route.setRule(one, "locked", true) end).unchanged, true, "a lock")
    eq(previewOf(function() return Route.setRule(one, "optional", true) end).unchanged, true, "optional")
    eq(previewOf(function() return Route.setRule(one, "dwell", 15) end).unchanged, true, "a stay")
    eq(previewOf(function() return Route.setRule(one, "z", 2) end).unchanged, true, "a floor")
    eq(previewOf(function() return Route.setRule(two, "after", one.id) end).unchanged, true, "only after a stop it already follows")
    -- What moves a leg or the order does not.
    eq(previewOf(function() return Route.removeStop(two) end).unchanged, false, "a stop removed")
    eq(previewOf(function() return Route.chooseRoad(Roads.at(200, 100, 10), "use") end).unchanged, false, "a road to use")
    eq(previewOf(function() return Route.moveStop(two, 1) end).unchanged, false, "the order")
    eq(previewOf(function() return Route.setReturn(true) end).unchanged, false, "a way back")
    eq(previewOf(function() return Route.addArea(200, 100, 50, true) end).unchanged, false, "an area")
    eq(previewOf(function() return Route.setRule(one, "approach", { x = 200, y = 0 }) end).unchanged, false, "somewhere else to leave the vehicle")
    -- Nothing was touched by any of them.
    eq(names(), "One,Two") eq(one.locked, nil) eq(#Route.plan.vias, 0) eq(#Route.undo, 2, "only going there and adding a stop were remembered")
    -- An unchanged one applied is still one change, undone in one step.
    local p = previewOf(function() return Route.setRule(one, "locked", true) end)
    eq(Route.apply(p), true) eq(Route.plan.stops[1].locked, true) eq(#Route.undo, 3)
    Route.undoLast() eq(Route.plan.stops[1].locked, nil)
    -- An area is removed from a copy by what it is, not by being the same table.
    Route.addArea(200, 100, 50, true)
    p = previewOf(function() return Route.removeArea(Route.plan.areas[1]) end)
    eq(p ~= nil and #p.plan.areas, 0)
    Route.clear() Route.resetUndo()
end)
test("approach only keeps the way to the chosen road and the road, works out the way in again, and says what it kept", function()
    town2() px, py, now, driving = 100, 50, 0, true
    Route.clear() Route.resetUndo()
    -- Goal in the middle of Back St; Later is down A St, away from where the way in changes.
    Route.goTo({ name = "Goal", x = 200, y = 0 }) Route.addStop({ name = "Later", x = 100, y = 10 }, "last")
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E")
    local first, second = Route.legs[1], Route.legs[2]
    -- A St down 50, Main St 200, B St up 100, Back St 100 west.
    near(first.length, 50 + 200 + 100 + 100, 1)
    local kept = {}
    for i = 1, 6 do kept[i] = first.pts[i] end
    -- B St is shut. Approach only: the way up B St is replaced, the road and the way to it are not.
    Route.plan.avoid[1] = Roads.keyOf(Roads.at(300, 50, 10))
    local told = nil
    Route.onApproach = function(stop, why) told = { stop = stop.name, why = why } end
    local ok, info = Route.recalculateApproach(Route.plan.stops[1])
    Route.onApproach = nil
    eq(ok, true) eq(info.whole, false, "something was kept") eq(info.street, "Main St", "kept up to the end of Main St")
    local leg = Route.legs[1]
    eq(leg ~= first, true, "a new leg") eq(Route.legs[2], second, "the next stop's leg is the one it was")
    for i = 1, 6 do eq(leg.pts[i], kept[i], "the way to the road is as it was") end
    -- 50 + 200 kept; then back west along Main St 200, up A St 100, east along Back St 100.
    near(leg.length, 50 + 200 + 200 + 100 + 100, 1)
    eq(leg.viaSpans[1][2], first.viaSpans[1][2], "the road is where it was")
    eq(told ~= nil and told.stop, "Goal") eq(told.why, nil)
    local streets = {}
    for _, r in ipairs(leg.roads) do streets[#streets + 1] = r.street.name end
    eq(table.concat(streets, ","), "A St,Main St,A St,Back St", "its roads in order")
    near(leg.pts[#leg.pts - 1], 200, 0.5) near(leg.pts[#leg.pts], 0, 0.5)
    eq(leg.edges[Roads.at(300, 50, 10).id], nil, "the shut stretch is not on it")
    -- No way in from the road kept (the goal's own stretch is shut): the leg is not left with
    -- the old way, which may be through what is shut; the whole leg is worked out and says what is wrong.
    Route.plan.avoid = { Roads.keyOf(Roads.at(200, 0, 10)) }
    local message = "none"
    Route.onApproach = function(stop, why) message = why end
    ok, info = Route.recalculateApproach(Route.plan.stops[1])
    Route.onApproach = nil
    eq(ok, true) eq(info.whole, false) eq(message, "no way in from the road kept")
    eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "avoided roads")
    -- A road kept for it that is now never to be driven is not kept: the whole leg is worked out and that is said.
    Route.plan.avoid = {}
    Route.calculate("test")
    Route.plan.avoid = { Roads.keyOf(Roads.at(100, 25, 10)) }
    ok, info = Route.recalculateApproach(Route.plan.stops[1])
    eq(ok, true) eq(info.whole, true) eq(info.blocked, true)
    -- A leg with no road chosen has no road to keep up to: its whole leg is the approach.
    Route.plan.avoid = {}
    Route.calculate("test")
    ok, info = Route.recalculateApproach(Route.plan.stops[2])
    eq(ok, true) eq(info.whole, true) eq(info.blocked, nil)
    Route.clear() Route.resetUndo()
end)
-- The way to a chosen road (NAV-17, "approach to a road entry") --------------------------------------------
-- town2's ring: A St (x=100) and B St (x=300) run from Back St (y=0) down to Main St (y=100), so the four
-- junctions are (100,0), (300,0), (100,100) and (300,100). Main St has a stretch west of (100,100) as well; the
-- 3 tiles of Back St past each of its junctions are not roads of their own, so a point there is on the junction.
local function pointsOf(leg) local out = {} for i = 1, #leg.pts do out[i] = leg.pts[i] end return out end
-- Whether a[i] is b[i + shift] for i from `from` to `to`.
local function sameNumbers(a, b, from, to, shift)
    for i = from, to do if a[i] ~= b[i + (shift or 0)] then return false end end
    return true
end
-- A turn right round (the way on opposite to the way driven) only ever at a junction of the roads.
local function turnsRoundOnlyAtJunctions(leg)
    local p = leg.pts
    for i = 2, #p / 2 - 1 do
        local ax, ay, bx, by = p[i * 2 - 1] - p[i * 2 - 3], p[i * 2] - p[i * 2 - 2], p[i * 2 + 1] - p[i * 2 - 1], p[i * 2 + 2] - p[i * 2]
        if ax * bx + ay * by < 0 and math.abs(ax * by - ay * bx) < 0.01 then
            local atJunction = false
            for _, n in ipairs(Roads.nodes) do if Util.dist(n.x, n.y, p[i * 2 - 1], p[i * 2]) < 0.5 then atJunction = true end end
            if not atJunction then return false end
        end
    end
    return true
end
local function ring(startX, startY)
    town2() px, py, now, driving = startX, startY, 0, true
    Route.clear() Route.resetUndo()
end
test("the way to a chosen road is worked out again; the road, what follows it and what comes before are not touched", function()
    -- Main St (the stretch (100,100)-(300,100), driven east), then Back St (the stretch (100,0)-(300,0), west).
    ring(50, 100)
    Route.goTo({ name = "Goal", x = 98, y = 0 }) Route.addStop({ name = "Later", x = 300, y = 10 }, "last")
    local goal = Route.plan.stops[1]
    local main, back, b = Roads.at(200, 100, 10), Roads.at(200, 0, 10), Roads.at(300, 50, 10)
    Route.chooseRoad(main, "use", "E", nil, goal) Route.chooseRoad(back, "use", "W", nil, goal)
    local old, later = Route.legs[1], Route.legs[2]
    -- By hand: 50 east to the junction (100,100), Main St 200 to (300,100), B St up 100 to (300,0), Back St 200 west
    -- to (100,0), where the goal (98,0) is, 2 tiles off the road: 50 + 200 + 100 + 200.
    near(old.length, 550, 1) near(old.viaSpans[1][1], 50, 0.5) near(old.viaSpans[1][2], 250, 0.5)
    near(old.viaSpans[2][1], 350, 0.5) near(old.viaSpans[2][2], 550, 0.5)
    local oldPts = pointsOf(old)
    eq(#oldPts, 10, "five points: the start and four junctions")
    -- B St is shut. Only the way to Back St is worked out again: from (300,100), where Main St ends, to
    -- (300,0). B St is out, so it is Main St back west 200, A St up 100, and Back St east 200 to (300,0).
    Route.plan.avoid[1] = Roads.keyOf(b)
    eq(Route.roadApproachApplies(back), true)
    local undone = #Route.undo
    local told = nil
    Route.onEntry = function(stop, why) told = { stop = stop.name, why = why } end
    local ok, info = Route.recalculateRoadApproach(back)
    Route.onEntry = nil
    eq(ok, true) eq(info.whole, false) eq(info.street, "Back St") eq(told ~= nil and told.stop, "Goal") eq(told.why, nil)
    eq(#Route.undo, undone + 1, "one change for undo")
    local leg = Route.legs[1]
    eq(leg ~= old, true, "a new leg") eq(Route.legs[2], later, "the next stop's leg is the one it was")
    -- 250 kept (to (300,100)); 500 new; then Back St west 200 as it was: 250 + 500 + 200.
    near(leg.length, 950, 1)
    -- The way to the first road is as it was; the new way follows as worked out by hand ((100,100), (100,0)),
    -- then the road is entered at (300,0) and the rest is as it was.
    local want = { 50, 100, 100, 100, 300, 100, 100, 100, 100, 0, 300, 0, 100, 0 }
    eq(#leg.pts, #want)
    for i = 1, #want do near(leg.pts[i], want[i], 0.01) end
    eq(sameNumbers(leg.pts, oldPts, 1, 6), true, "the way to the first road is untouched")
    eq(sameNumbers(leg.pts, oldPts, 11, 14, -4), true, "the road and what follows are untouched")
    near(leg.viaSpans[1][1], 50, 0.5) near(leg.viaSpans[1][2], 250, 0.5)
    near(leg.viaSpans[2][1], 750, 0.5) near(leg.viaSpans[2][2], 950, 0.5)
    local streets = {}
    for _, r in ipairs(leg.roads) do streets[#streets + 1] = r.street.name end
    eq(table.concat(streets, ","), "Main St,A St,Back St", "Main St (to the road and back), A St, Back St")
    eq(leg.edges[b.id], nil, "the shut stretch is not on it") eq(leg.edges[main.id], true) eq(leg.edges[back.id], true)
    eq(turnsRoundOnlyAtJunctions(leg), true, "it turns round at junctions only")
    -- Undo puts the leg back as it was, not one worked out afresh; redo puts the new one back.
    eq(Route.undoLast(), true) eq(Route.legs[1], old, "the old leg is back")
    eq(#Route.plan.avoid, 1, "the plan is as it was when it was asked")
    eq(Route.redoLast(), true) eq(Route.legs[1], leg, "and the new one again") near(Route.legs[1].length, 950, 1)
    eq(Route.undoLast(), true) eq(Route.legs[1], old)
    Route.clear() Route.resetUndo()
end)
test("a way to a road from the middle of a stretch goes on the way it was going, never turning round there", function()
    ring(50, 100)
    Route.goTo({ name = "Goal", x = 98, y = 0 })
    local goal = Route.plan.stops[1]
    local main, back = Roads.at(200, 100, 10), Roads.at(200, 0, 10)
    -- A St is dear (avoid if possible, four times the cost), so that the ways round do not tie.
    local a = Roads.keyOf(Roads.at(100, 50, 10)) a.soft = true
    Route.plan.avoid[1] = a
    Route.calculate("test")
    -- The first road: the part of Main St from x=250 to x=150, going west. It is entered at (250,100)
    -- coming from the east, so the leg first goes on to (300,100) and comes back: 250 + 50, then the part, 100.
    Route.choosePart(main, 250, 100, 150, 100, false, goal)
    Route.chooseRoad(back, "use", "W", nil, goal)
    local old = Route.legs[1]
    -- From (150,100), going west, the way on is to (100,100) (50), then, with A St dear, Main St east 200 and
    -- B St up 100 to (300,0): 350. Turning round at once it would be 150 east and 100 up: 250. Then Back St 200.
    near(old.viaSpans[1][2], 400, 1) near(old.viaSpans[2][1], 750, 1)
    near(old.length, 400 + 350 + 200, 1)
    -- The way to the first road, then the way to the second, each worked out again on its own.
    local ok, info = Route.recalculateRoadApproach(main)
    eq(ok, true) eq(info.whole, false)
    near(Route.legs[1].length, 400 + 350 + 200, 1)
    ok, info = Route.recalculateRoadApproach(back)
    eq(ok, true) eq(info.whole, false)
    local leg = Route.legs[1]
    eq(leg ~= old, true, "worked out again")
    near(leg.length, 400 + 350 + 200, 1, "the way is 350, not the 250 of turning round in the middle of Main St")
    near(leg.viaSpans[2][1], 750, 1)
    -- The point where the part ends is (150,100); the next point is (100,100), west, as it was going.
    local at = nil
    for i = 1, #leg.pts / 2 do if math.abs(leg.pts[i * 2 - 1] - 150) < 0.01 and leg.pts[i * 2] == 100 then at = i end end
    eq(at ~= nil, true) near(leg.pts[at * 2 + 1], 100, 0.01) near(leg.pts[at * 2 + 2], 100, 0.01)
    eq(turnsRoundOnlyAtJunctions(leg), true)
    Route.clear() Route.resetUndo()
end)
test("what comes after the road is kept as it was even where a whole recalculation would now give another way", function()
    -- Start on A St (100,50); the road is Main St east; the goal is on A St (100,10). Main St east is 200 and
    -- ends at (300,100). The way on to the goal, back west 200 and 90 up A St (290), beats up B St
    -- and along Back St (100 + 200 + 10 = 310).
    ring(100, 50)
    Route.goTo({ name = "Goal", x = 100, y = 10 })
    local main = Roads.at(200, 100, 10)
    Route.chooseRoad(main, "use", "E", nil, Route.plan.stops[1])
    local old = Route.legs[1]
    near(old.length, 50 + 200 + 290, 1)
    local oldPts = pointsOf(old)
    -- Now A St is dear (four times the cost): a whole recalculation would take the other way (the 90 on A St
    -- costing 360 against 340 for the 100 + 200 round, ending 10 tiles off the road at (100,0), which is
    -- 30 against the 40 of the last 10 on A St): 50 + 200 + 300 = 550, not 540. The way to the road has no
    -- other way than 50 down A St (up and round it is 700 dear), so working out only that way changes nothing.
    local a = Roads.keyOf(Roads.at(100, 50, 10)) a.soft = true
    Route.plan.avoid[1] = a
    local ok, info = Route.recalculateRoadApproach(main)
    eq(ok, true) eq(info.whole, false)
    local leg = Route.legs[1]
    eq(leg ~= old, true, "a new leg")
    near(leg.length, 540, 1, "the way on from the road is kept")
    eq(#leg.pts, #oldPts) eq(sameNumbers(leg.pts, oldPts, 1, #oldPts), true, "every point is as it was")
    -- A whole recalculation of the leg, for the contrast, is the 550 one.
    Route.recalculate(Route.plan.stops[1], false)
    near(Route.legs[1].length, 550, 1)
    Route.clear() Route.resetUndo()
end)
test("a part kept that is now never to be driven is not kept, and a way that cannot be found says so", function()
    ring(50, 100)
    Route.goTo({ name = "Goal", x = 98, y = 0 })
    local goal = Route.plan.stops[1]
    local main, back, b = Roads.at(200, 100, 10), Roads.at(200, 0, 10), Roads.at(300, 50, 10)
    Route.chooseRoad(main, "use", "E", nil, goal) Route.chooseRoad(back, "use", "W", nil, goal)
    -- Back St itself, the road, is kept with what follows it, so a rule against it is not kept for: the whole leg, said.
    Route.plan.avoid[1] = Roads.keyOf(back)
    local ok, info = Route.recalculateRoadApproach(back)
    eq(ok, true) eq(info.whole, true) eq(info.blocked, true)
    Route.plan.avoid = {}
    Route.calculate("test")
    -- Nothing but Main St back west is left to reach Back St by (A St and B St are shut and are not kept parts):
    -- no way, so the whole leg is worked out and says what is wrong with it.
    Route.plan.avoid = { Roads.keyOf(b), Roads.keyOf(Roads.at(100, 50, 10)) }
    local message = "none"
    Route.onEntry = function(_, why) message = why end
    ok, info = Route.recalculateRoadApproach(back)
    Route.onEntry = nil
    eq(ok, true) eq(info.whole, false) eq(message, "no way to the road from where the part before it ends")
    eq(Route.legs[1].direct, true)
    eq(type(Route.legs[1].why), "string")
    Route.clear() Route.resetUndo()
end)
test("the way to a road is offered only where there is one, and refused without a trace where there is nothing to work out", function()
    ring(50, 100)
    Route.goTo({ name = "Goal", x = 98, y = 0 })
    local goal = Route.plan.stops[1]
    local main, back, b = Roads.at(200, 100, 10), Roads.at(200, 0, 10), Roads.at(300, 50, 10)
    local ok, why = Route.roadApproachApplies(main)
    eq(ok, false) eq(why, "no road chosen here")
    Route.chooseRoad(main, "use", "E", nil, goal)
    eq(Route.roadApproachApplies(main), true) eq(Route.roadApproachApplies(back), false)
    -- A road that begins where the one before it ends has no way to it: B St going north from (300,100),
    -- where Main St east ends.
    Route.chooseRoad(b, "use", "N", nil, goal)
    ok, why = Route.roadApproachApplies(b)
    eq(ok, false) eq(why, "starts where the part before it ends")
    local undos, legs = #Route.undo, Route.legs[1]
    ok, why = Route.recalculateRoadApproach(b)
    eq(ok, false) eq(Route.legs[1], legs, "nothing was worked out") eq(#Route.undo, undos, "and nothing to undo")
    -- A road of a stop already reached is not on a leg any more.
    Route.plan.stops[1].done = true
    eq(Route.roadApproachApplies(main), false)
    Route.clear() Route.resetUndo()
end)
test("the time and distance to every stop still to go, each time meaning apart and the stays apart from both", function()
    town2() px, py, now, driving = 100, 10, 0, true
    Route.clear() Route.resetUndo()
    local pace = Route.pace.drive
    Route.pace.drive = 11
    Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
    Route.setRule(Route.plan.stops[1], "dwell", 10)
    -- A St up 10, Back St 200, B St down 10 is 220 tiles in three roads; then 80 more down B St, one road.
    local list = Route.etas(nil, 10)
    eq(#list, 2)
    near(list[1].distance, 220, 1) near(list[2].distance, 300, 1)
    -- 11 tiles a second and three seconds a turn (four turns by the second stop).
    near(list[1].expected, 220 / 11 + 3 * 3, 0.5) near(list[2].expected, 300 / 11 + 4 * 3, 0.5)
    -- At the steady speed of 10 tiles a second: distance over speed, turns not counted.
    near(list[1].steady, 22, 0.1) near(list[2].steady, 30, 0.1)
    eq(list[1].stay, 0) eq(list[2].stay, 600, "ten minutes at the first stop come before the second")
    eq(Route.etas(nil, 1)[1].steady, nil, "no steady speed under two tiles a second")
    -- While following, the first leg is what is left of it.
    near(Route.etas(120, nil)[1].distance, 120, 0.01) near(Route.etas(120, nil)[2].distance, 200, 1)
    Route.pace.drive = pace
    Route.clear() Route.resetUndo()
end)
test("the best leg for a road is the one it costs least to add it to, previewed like any change", function()
    town2() px, py, now, driving = 100, 90, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 100, y = 5 }) Route.addStop({ name = "Two", x = 300, y = 5 }, "last")
    Route.setObjective("short")
    local main = Roads.at(200, 100, 10)
    local got, why = nil, nil
    Route.previewBestVia(main, {}, function(p, w) got, why = p, w end)
    assert(got, tostring(why))
    -- Shortest ways, by hand: on the way to One (85 as it is) the road costs 10 down, the
    -- 200 of it, then 100 up B St, 200 along Back St and 5 down A St: 515, 430 more. On the
    -- way from One to Two (210 as it is): 95 down A St, 200, 95 up B St: 390, 180 more.
    eq(got.stop.name, "Two") eq(got.tried, 2) eq(got.reordered, false)
    near(got.before, 85 + 210, 1) near(got.length, 85 + 390, 1)
    eq(#got.plan.vias, 1) eq(got.plan.vias[1].stop, got.stop.id)
    eq(#Route.plan.vias, 0, "nothing has changed until it is applied")
    eq(names(), "One,Two")
    eq(Route.apply(got), true) eq(Route.plan.vias[1].stop, got.stop.id)
    Route.undoLast() eq(#Route.plan.vias, 0, "one undo takes it back")
    -- The road is a part of the stretch, in a direction: kept as given.
    local part = { x1 = 150, y1 = 100, x2 = 250, y2 = 100 }
    got = nil
    Route.previewBestVia(main, { heading = "E", part = part }, function(p) got = p end)
    eq(got.plan.vias[1].part.x2, 250) eq(got.plan.vias[1].heading, "E")
    -- Changed meanwhile: dropped, never applied over the newer route.
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    got, why = "none", nil
    Route.previewBestVia(main, {}, function(p, w) got, why = p, w end)
    Route.setReturn(true)
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(got, nil) eq(why, "changed")
    -- With the order: the stops are tried in a shorter order (the straight-line heuristic), said so.
    Route.clear() Route.resetUndo() Route.setObjective("short")
    Route.addMany({ { name = "C", x = 300, y = 5 }, { name = "A", x = 100, y = 5 }, { name = "B", x = 200, y = 5 } }, true)
    got = nil
    Route.previewBestVia(main, { reorder = true }, function(p) got = p end)
    assert(got) eq(got.reordered, true) eq(got.tried, 3)
    local order = {}
    for i, s in ipairs(got.plan.stops) do order[i] = s.name end
    eq(table.concat(order, ","), "A,B,C", "the order the heuristic found")
    eq(names(), "C,A,B", "the route itself is as it was")
    Route.clear() Route.resetUndo()
end)
test("a part is chosen from one point to another, in the order they were given, or either way", function()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    local edge = Roads.at(200, 100, 10)
    eq(Route.choosePart(edge, 150, 100, 250, 100, false), true)
    eq(Route.plan.vias[1].heading, "E") eq(Route.plan.vias[1].part.x1, 150)
    eq(Route.choosePart(edge, 250, 100, 150, 100, false), true)
    eq(Route.plan.vias[1].heading, "W") eq(Route.plan.vias[1].part.x1, 250)
    eq(#Route.plan.vias, 1, "a choice for the stretch replaces the one before")
    eq(Route.choosePart(edge, 150, 100, 250, 100, true), true)
    eq(Route.plan.vias[1].heading, nil, "either way")
    -- Too close to be a part of it: refused, and the choice before stays.
    eq(Route.choosePart(edge, 200, 100, 201, 100, false), false)
    eq(Route.plan.vias[1].part.x1, 150)
    Route.clear() Route.resetUndo()
end)


-- Travel statistics ------------------------------------------------------------------------
local Travel = require "KnoxAtlas/Travel"
test("running mean and spread match the plain formulas, and forget past the cap", function()
    local s = Travel.new()
    for _, x in ipairs({ 2, 4, 4, 4, 5, 5, 7, 9 }) do Travel.add(s, x) end
    -- Mean 5; sample variance 32 / 7.
    near(s.mean, 5, 1e-9) near(Travel.sd(s), math.sqrt(32 / 7), 1e-9)
    local c = Travel.new()
    for _ = 1, Travel.CAP do Travel.add(c, 1) end
    Travel.add(c, 1 + Travel.CAP)
    eq(c.n, Travel.CAP, "the count stops at the cap") near(c.mean, 2, 1e-9, "a new sample weighs 1/CAP: 1 + 50/50")
end)
test("fuel is learned per context and falls back to the vehicle; the range has two ends", function()
    Travel.load({})
    eq(Travel.context("Car", true, 150), "Car|tow|heavy") eq(Travel.context("Car", false, 10), "Car")
    Travel.addFuel("Car", 0.002)
    eq(Travel.fuelFor("Car", true, 0), nil, "towing costs more: driving alone does not stand in for it")
    local s, from = Travel.fuelFor("Car", false, 0) eq(from, "vehicle") near(s.mean, 0.002, 1e-12)
    for _, per in ipairs({ 0.004, 0.005, 0.006 }) do Travel.addFuel("Car|tow", per) end
    s, from = Travel.fuelFor("Car", true, 0) eq(from, "context") near(s.mean, 0.005, 1e-12)
    local est, lo, hi = Travel.range(10, s)
    near(est, 2000, 1e-6) near(lo, 10 / 0.006, 1e-6, "one spread (0.001) dearer") near(hi, 10 / 0.004, 1e-6)
    Travel.load(Travel.rows())
    eq(Travel.fuel["Car|tow"].n, 3, "kept")
end)
test("legs timed make an interval around the expected time only after five", function()
    Travel.load({})
    for _ = 1, 4 do Travel.addLeg(100, 120) end
    eq(Travel.interval(100), nil, "four legs say nothing yet")
    Travel.addLeg(100, 120)
    local lo, hi = Travel.interval(100)
    -- Every leg took a fifth longer; the spread is held at 0.1 at least, and the next leg's
    -- interval is t(4 df) = 2.132 times that times sqrt(1 + 1/5).
    local w = 2.132 * 0.1 * math.sqrt(1 + 1 / 5)
    near(lo, 120 * math.exp(-w), 1e-6) near(hi, 120 * math.exp(w), 1e-6)
end)
test("leaving the planned way three times near one place becomes a proposal, never a change", function()
    Travel.load({})
    Travel.leftRoute(105, 205) Travel.leftRoute(110, 210)
    eq(#Travel.proposals(), 0)
    Travel.leftRoute(100, 230)
    local p = Travel.proposals()
    eq(#p, 1) eq(p[1].n, 3)
    eq(Travel.dismiss(p[1].key), true) eq(#Travel.proposals(), 0, "dismissed stays dismissed")
    Travel.load({})
end)

test("review: a deleted route's trip is not taken up by a new route of that name; rename keeps it", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Run", { stops = { { id = 1, name = "Q1", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Places.progress.Run = { done = { 1 }, skipped = {} }
    eq(Places.renameRoute("Run", "Jog"), true)
    Places.load() eq(Places.progress.Jog ~= nil, true, "kept under the new name after a reload")
    Places.removeRoute("Jog") eq(Places.progress.Jog, nil)
    Places.load() eq(Places.progress.Jog, nil, "and stays gone")
end)
test("review: saved journal, revisit and travel rows that make no sense are set aside", function()
    eq(Journal.accept({ t = "change", at = 10, since = 20, key = "k", x = 1, y = 1, added = {}, removed = {} }), nil, "a change before its visit")
    eq(Travel.accept({ t = "fuel", key = "Car", n = 3, mean = 1 / 0, m2 = 0 }), nil, "an infinite mean")
    eq(Travel.accept({ t = "fuel", key = "Car", n = 3, mean = 0.004, m2 = 0 }) ~= nil, true)
    eq(Revisit.accept({ t = "group", key = "g", s = -1, f = 0 }), nil)
end)
test("review: a journal entry for a container without a name of its own is named by its kind", function()
    Journal.reset()
    Journal.add({ key = "c", x = 1, y = 1, type = "crate" }, { at = 2, since = 1, added = {}, removed = {} }, 2, nil)
    eq(Journal.recent(1)[1].name, "crate")
    Journal.reset()
end)

-- Trips, not legs, are the samples (TEL-07) -------------------------------------------------------------------
test("the legs of one trip count once: their totals, as the log of the ratio", function()
    Travel.load({})
    -- Two legs: 100 s expected and 120 taken, 200 expected and 260 taken. The trip: 300 expected, 380 taken.
    Travel.addLeg(100, 120, "T1") Travel.addLeg(200, 260, "T1")
    eq(Travel.eta, nil, "nothing is a sample until the trip is over")
    local s = Travel.finishTrip()
    eq(s.n, 1, "two correlated legs are one piece of evidence") near(s.mean, math.log(380 / 300), 1e-12)
    eq(Travel.finishTrip(), nil, "and it counts once")
    -- A trip left before its end (a leg of another trip comes in) is not a sample: its total lacks
    -- the legs never driven (GPT's review: it biased the interval).
    Travel.addLeg(100, 110, "T2") Travel.addLeg(100, 130, "T3")
    eq(Travel.eta.n, 1, "T2 was given up: not counted") eq(Travel.pending.trip, "T3") eq(Travel.abandoned, 1)
    Travel.finishTrip()
    eq(Travel.eta.n, 2) near(Travel.eta.mean, (math.log(380 / 300) + math.log(130 / 100)) / 2, 1e-12)
    -- A leg with no trip is a trip of its own, and a leg that is no reading is not added to any.
    Travel.addLeg(50, 60, nil) eq(Travel.eta.n, 3) eq(Travel.pending, nil)
    eq(Travel.addLeg(1, 1000, "T4"), nil, "a leg 1000 times longer than expected") eq(Travel.pending, nil)
    Travel.load({})
end)
test("an interval needs five trips, not five legs, and is from the trips' totals", function()
    Travel.load({})
    -- Four trips of three legs each (twelve legs) that all ran a fifth long, each driven to its end.
    for trip = 1, 4 do for _ = 1, 3 do Travel.addLeg(100, 120, "T" .. trip) end Travel.finishTrip() end
    eq(Travel.eta.n, 4) eq(Travel.interval(300), nil, "four trips say nothing yet, however many legs")
    for _ = 1, 3 do Travel.addLeg(100, 120, "T5") end
    Travel.finishTrip()
    local lo, hi = Travel.interval(300)
    -- Each trip: 300 expected, 360 taken, log(1.2); the spread is held at a tenth at least; t(4) = 2.132; sqrt(1 + 1/5).
    local w = 2.132 * 0.1 * math.sqrt(1 + 1 / 5)
    near(lo, 300 * math.exp(math.log(1.2) - w), 1e-6) near(hi, 300 * math.exp(math.log(1.2) + w), 1e-6)
    Travel.load({})
end)
test("trips driven after an interval was shown are held against it, and it widens when they leave it too often", function()
    Travel.load({})
    Travel.eta = { n = 5, mean = 0, m2 = 0 }
    -- The interval for 100 s is 100 * exp(+-0.2335): 79.2 to 126.3. A trip of 100 is in it, one of 300 is not.
    Travel.commit(100, 100)
    eq(Travel.cover.n, 1) eq(Travel.cover.hit, 1)
    Travel.commit(100, 300)
    eq(Travel.cover.n, 2) eq(Travel.cover.hit, 1)
    eq(Travel.widening(), 1, "two trips are too few to judge by")
    -- Ten held-out trips of which six were inside: 0.9 / 0.6 = 1.5 times as wide.
    Travel.eta, Travel.cover = { n = 5, mean = 0, m2 = 0 }, { n = 10, hit = 6 }
    near(Travel.widening(), 1.5, 1e-12)
    local lo, hi = Travel.interval(100)
    local w = 2.132 * 0.1 * math.sqrt(1 + 1 / 5)
    near(lo, 100 * math.exp(-1.5 * w), 1e-9) near(hi, 100 * math.exp(1.5 * w), 1e-9)
    -- Eight in ten is as good as it is meant to be (nine in ten, not less than eight); two in ten is widened at most twofold.
    Travel.cover = { n = 10, hit = 8 } eq(Travel.widening(), 1)
    Travel.cover = { n = 10, hit = 2 } eq(Travel.widening(), 2)
    -- Only the latest forty are held: at the limit a new one makes room by fading the rest.
    Travel.eta, Travel.cover = { n = 5, mean = 0, m2 = 0 }, { n = 40, hit = 36 }
    Travel.commit(100, 300)
    eq(Travel.cover.n, 40) near(Travel.cover.hit, 36 * 39 / 40, 1e-9)
    Travel.load({})
end)
test("what was kept before trips were told apart from legs is kept, not used, and a trip being driven survives a restart", function()
    Travel.load({ { t = "eta", n = 7, mean = 0.1, m2 = 0.2 } })
    eq(Travel.eta, nil, "samples that were legs are not trips") eq(Travel.interval(100), nil)
    local rows = Travel.rows()
    local legacy = nil
    for _, r in ipairs(rows) do if r.t == "eta" then legacy = r end end
    eq(legacy.n, 7) eq(legacy.by, nil, "written back as it was")
    Travel.addLeg(100, 120, "T9") Travel.addLeg(100, 150, "T9")
    Travel.cover = { n = 9, hit = 7 }
    Travel.eta = { n = 6, mean = 0.2, m2 = 0.05 }
    -- The statistics of the estimate are a file of their own (Travel.Road); the main file keeps what an older version wrote.
    local main, road = Travel.rows(), Travel.Road.rows()
    Travel.load(main) Travel.Road.load(road)
    eq(Travel.pending.trip, "T9") eq(Travel.pending.legs, 2) eq(Travel.pending.a, 270) eq(Travel.eta.n, 6) eq(Travel.cover.hit, 7) eq(Travel.legacy.n, 7)
    eq(Travel.accept({ t = "pending", trip = "T", e = 0, a = 5, legs = 1 }), nil, "a trip that expected nothing") eq(Travel.accept({ t = "cover", n = 3, hit = 4 }), nil)
    eq(Travel.accept({ t = "eta", by = "legs", n = 3, mean = 0, m2 = 0 }) ~= nil, true, "another estimator's row is kept as it is, never read as ours")
    Travel.load({})
end)

test("the widening of an interval is judged by the interval it widened, not by its own result", function()
    Travel.load({})
    -- Ten held-out trips, six inside: widened 1.5 times. A trip of 135 s against 100 s expected is outside the plain
    -- interval (100 * exp(0.2335) = 126.3 s) and inside the widened one (100 * exp(0.3503) = 141.95 s): it is a miss.
    Travel.eta, Travel.cover = { n = 5, mean = 0, m2 = 0 }, { n = 10, hit = 6 }
    local lo, hi = Travel.interval(100)
    near(hi, 141.95, 0.01) near(select(2, Travel.interval(100, true)), 126.3, 0.05)
    Travel.commit(100, 135)
    eq(Travel.cover.n, 11) eq(Travel.cover.hit, 6, "a miss of the plain interval, so the widening is not talked out of by itself")
    Travel.load({})
end)
test("a gap still going on is extended, and a gap row naming a container without its place is not read", function()
    Journal.reset()
    local g = Journal.gap({ why = "unsynced", since = 300, at = 305, key = "1,1,0:crate:0", x = 1, y = 1, z = 0 }, 305, nil)
    eq(Journal.gap({ why = "unsynced", since = 300, at = 400, key = "1,1,0:crate:0", x = 1, y = 1, z = 0 }, 400, nil), g)
    eq(g.at, 400, "the span runs to the latest time it could still not be seen") eq(#Journal.entries, 1)
    eq(Journal.accept({ t = "gap", at = 9, since = 1, why = "unsynced", key = "k" }), nil, "no place: not a gap of the whole world")
    eq(Journal.accept({ t = "gap", at = 9, since = 1, why = "unsynced", key = "k", x = 1, y = 1 }) ~= nil, true)
    eq(Journal.accept({ t = "gap", at = 9, since = 1, why = "away" }) ~= nil, true, "the whole world: no key")
    Journal.reset()
end)

T.finish()
