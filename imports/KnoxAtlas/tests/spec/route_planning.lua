-- Route planning. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] route_planning
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near

local Util = require "KnoxAtlas/Util"
local Roads = require "KnoxAtlas/Roads"
local World = require "KnoxAtlas/World"
local Search = require "KnoxAtlas/Search"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Places = require "KnoxAtlas/Places"
local Store = require "KnoxAtlas/Store"
T.quietLog()

-- The stand-ins for the game that the Store and the modules over it need.
local files, resetId, worldName = {}, "7", "Test"
T.installGame({ files = function() return files end, resetId = function() return resetId end, worldName = function() return worldName end })

local street, town2 = T.street, T.town2

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }

-- Planning ---------------------------------------------------------------------------
local function names()
    local out = {}
    for _, s in ipairs(Route.plan and Route.plan.stops or {}) do out[#out + 1] = s.name end
    return table.concat(out, ",")
end
test("stops can be added next, last or where they fit", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "C", x = 300, y = 100 }, "last")
    Route.addStop({ name = "B", x = 200, y = 100 }, "best") eq(names(), "A,B,C")
    Route.addStop({ name = "Z", x = 350, y = 100 }, "next") eq(names(), "Z,A,B,C")
end)
test("best order untangles a crossed list and undo restores it", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "D", x = 400, y = 100 })
    for _, s in ipairs({ { "B", 200 }, { "C", 300 }, { "A", 100 } }) do Route.addStop({ name = s[1], x = s[2], y = 100 }, "last") end
    eq(Route.optimise(), true) eq(names(), "A,B,C,D")
    Route.undoLast() eq(names(), "D,B,C,A")
end)
test("reached stops keep their place when the rest is reversed", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last") Route.addStop({ name = "C", x = 300, y = 100 }, "last")
    Route.setDone(Route.plan.stops[1], true) Route.reverse() eq(names(), "A,C,B")
end)
local function stopNamed(name) for _, s in ipairs(Route.plan.stops) do if s.name == name then return s end end end
test("a locked stop keeps its place through best order, reverse and moves", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "D", x = 400, y = 100 })
    for _, s in ipairs({ { "B", 200 }, { "C", 300 }, { "A", 100 } }) do Route.addStop({ name = s[1], x = s[2], y = 100 }, "last") end
    eq(Route.setRule(stopNamed("C"), "locked", true), true)
    -- C stays third; the rest are ordered around it: A, B before it, D after.
    eq(Route.optimise(), true) eq(names(), "A,B,C,D")
    Route.reverse() eq(names(), "D,B,C,A", "reverse turns the others round C")
    local ok, why = Route.moveStop(stopNamed("C"), 1) eq(ok, false) eq(why, "locked")
    ok, why = Route.moveStop(stopNamed("D"), 3) eq(ok, false, "nor can another take its place") eq(why, "locked")
end)
test("a stop that has to come after another is never put before it", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "Far", x = 400, y = 100 }) Route.addStop({ name = "Near", x = 100, y = 100 }, "last")
    Route.addStop({ name = "Mid", x = 200, y = 100 }, "last")
    eq(Route.setRule(stopNamed("Near"), "after", stopNamed("Far").id), true)
    -- Nearest first would be Near, Mid, Far; Near must wait for Far.
    Route.optimise()
    local at = {}
    for i, st in ipairs(Route.plan.stops) do at[st.name] = i end
    eq(at.Near > at.Far, true, "Near comes after Far")
    local ok, why = Route.moveStop(stopNamed("Near"), 1) eq(ok, false) eq(why, "after")
    ok, why = Route.setRule(stopNamed("Far"), "after", stopNamed("Near").id) eq(ok, false, "a rule the order breaks is refused") eq(why, "after")
end)
test("optional stops are skipped together; the way back stays last", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("B"), "optional", true)
    eq(Route.setReturn(true), true) eq(names(), "A,B,Back")
    Route.addStop({ name = "C", x = 300, y = 100 }, "last") eq(names(), "A,B,C,Back", "a stop added last goes before the way back")
    eq(Route.plan.stops[4].x, 0, "back where the trip was planned from")
    eq(Route.skipOptional(), 1) eq(stopNamed("B").skipped, true) eq(stopNamed("A").done, nil)
    eq(Route.setReturn(false), true) eq(names(), "A,B,C")
end)
test("a vehicle goes to where it is left for a stop; on foot the leg goes to the stop", function()
    town2() px, py = 100, 10
    driving = true
    local stop = Route.goTo({ name = "Goal", x = 300, y = 40 })
    Route.setRule(stop, "approach", { x = 300, y = 10 })
    local leg = Route.legs[1]
    eq(leg.pts[#leg.pts - 1], 300) eq(leg.pts[#leg.pts], 10, "the drive ends at the approach")
    driving = false
    Route.calculate("on foot")
    leg = Route.legs[1]
    eq(leg.pts[#leg.pts], 40, "walking goes to the stop")
    driving = true
end)
test("saved routes keep the stop rules, and refuse ones that make no sense", function()
    local row = { stops = { { id = 2, name = "C", x = 7, y = 8 }, { id = 1, name = "A", x = 1, y = 2, locked = true, optional = true, after = 2, z = 2, approach = { x = 3, y = 4 } }, { id = 3, name = "B", x = 5, y = 6, back = true } } }
    local ok = Places.aRoute(row) eq(ok ~= nil, true) eq(ok.stops[2].approach.x, 3)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, after = 2 }, { id = 2, name = "B", x = 5, y = 6, back = true } } }), nil, "nothing comes after the way back")
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, after = 2 }, { id = 2, name = "B", x = 5, y = 6, after = 1 } } }), nil, "no loop of rules")
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, locked = "yes" } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, z = 1.5 } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, approach = { x = -1, y = 2 } } } }), nil)
end)
test("a road choice changes the route, belongs to its stop and goes with it", function()
    town2() px, py = 100, 10
    local stop = Route.goTo({ name = "Goal", x = 300, y = 10 })
    local edge = Roads.at(200, 100, 10)
    Route.chooseRoad(edge, "use") eq(Route.roadChoice(edge), "use") eq(Route.legs[1].edges[edge.id], true)
    Route.chooseRoad(edge, "avoid") eq(Route.roadChoice(edge), "avoid") eq(Route.legs[1].edges[edge.id], nil)
    Route.chooseRoad(edge, "use") Route.addStop({ name = "End", x = 10, y = 100 }, "last") Route.removeStop(stop)
    eq(#Route.plan.vias, 0)
end)
test("avoid if possible is a cost, never is a rule, prefer is a pull", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local back, main = Roads.at(200, 0, 10), Roads.at(200, 100, 10)
    Route.setObjective("short")
    eq(Route.legs[1].edges[back.id], true, "Back St is the short way")
    Route.chooseRoad(back, "soft") eq(Route.roadChoice(back), "soft")
    eq(Route.legs[1].edges[main.id], true, "four times dearer, Back St loses to Main St (380 against 800)")
    Route.chooseRoad(main, "avoid")
    eq(Route.legs[1].edges[back.id], true, "with Main St never driven, Back St is used after all") eq(Route.legs[1].direct, nil)
    Route.clearRoads()
    -- Half price on Main, A and B St: 45 + 100 + 45 = 190 against 220 by Back St.
    for _, at in ipairs({ { 200, 100 }, { 100, 50 }, { 300, 50 } }) do Route.chooseRoad(Roads.at(at[1], at[2], 10), "prefer") end
    eq(Route.roadChoice(main), "prefer") eq(Route.legs[1].edges[main.id], true, "the preferred roads are taken")
    Route.setObjective("fast")
end)
test("a road to be driven one way is entered from the end that way", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.setObjective("short")
    local main = Roads.at(200, 100, 10)
    local h1, h2 = Route.headings(main)
    local east = h1 == "E" and h1 or h2
    eq((h1 == "E" and h2 == "W") or (h1 == "W" and h2 == "E"), true, "Main St runs east and west")
    Route.chooseRoad(main, "use", "E")
    local l = Route.legs[1]
    near(l.length + l.startGap + l.endGap, 380, 1, "east is on the way: down A St, along Main, up B St")
    Route.chooseRoad(main, "use", "W")
    l = Route.legs[1]
    eq(l.edges[main.id], true) eq(l.length > 600, true, "west means going round to enter it from its east end")
    local choice, heading = Route.roadChoice(main) eq(choice, "use") eq(heading, "W")
    Route.setObjective("fast")
end)
test("a chosen road that never-driven roads cut off is shown, and the player chooses what gives way", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local main = Roads.at(200, 100, 10)
    Route.chooseRoad(main, "use")
    Route.chooseRoad(Roads.at(100, 50, 10), "avoid") Route.chooseRoad(Roads.at(300, 50, 10), "avoid")
    eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "the chosen road cannot be reached", "nothing is dropped to make it work")
    eq(#Route.plan.vias, 1) eq(#Route.plan.avoid, 2)
    eq(Route.softenAvoided(), true)
    eq(Route.legs[1].direct, nil) eq(Route.legs[1].edges[main.id], true, "once the player softens them the chosen road is reached")
    eq(Route.roadChoice(Roads.at(100, 50, 10)), "soft")
end)
test("no-go areas: never entered shuts the roads through them, if possible makes them dearer", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.setObjective("short")
    local back, main = Roads.at(200, 0, 10), Roads.at(200, 100, 10)
    eq(Route.legs[1].edges[back.id], true)
    eq(Route.addArea(200, 0, 20, false), true)
    eq(Route.legs[1].edges[main.id], true, "Back St through an area avoided if possible: 800 against 380")
    Route.undoLast()
    eq(Route.addArea(200, 0, 20, true), true)
    eq(Route.legs[1].edges[main.id], true, "never entered: Main St")
    eq(Route.addArea(200, 100, 20, true), true)
    eq(Route.legs[1].direct, true, "both ways shut: no way by road, and nothing relaxed") eq(Route.legs[1].why, "avoided roads")
    eq(#Route.areasAt(200, 100), 1)
    eq(Route.removeArea(Route.areasAt(200, 100)[1]), true) eq(Route.legs[1].edges[main.id], true)
    Route.addArea(300, 10, 30, true)
    eq(Route.legs[1].why, "inside a no-go area", "a stop inside an area never entered is said to be")
    Route.setObjective("fast")
end)
test("least fuel is the shortest way; balanced weighs time and distance alike", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.setObjective("fuel")
    local back = Roads.at(200, 0, 10)
    eq(Route.legs[1].edges[back.id], true, "the shortest way")
    Route.setObjective("balanced") eq(Route.plan.objective, "balanced") eq(Route.legs[1].direct, nil)
    eq(Places.aRoute({ stops = {}, objective = "fuel" }).objective, "fuel")
    eq(Places.aRoute({ stops = {}, areas = { { x = 1, y = 1, r = -5 } } }), nil, "an area with no size is refused")
    Route.setObjective("fast")
end)
test("a preview works out a change on a copy; applied only if the route has not changed since", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "D", x = 400, y = 100 })
    for _, s in ipairs({ { "B", 200 }, { "C", 300 }, { "A", 100 } }) do Route.addStop({ name = s[1], x = s[2], y = 100 }, "last") end
    local before, undos = names(), #Route.undo
    local got = nil
    eq(Route.preview(Route.optimise, function(p) got = p end), true)
    eq(names(), before, "the route itself is untouched") eq(#Route.undo, undos, "and nothing is remembered for undo")
    local order = {}
    for i, st in ipairs(got.plan.stops) do order[i] = st.name end
    eq(table.concat(order, ","), "A,B,C,D") eq(got.length < got.before, true, "it is shorter")
    eq(Route.apply(got), true) eq(names(), "A,B,C,D") eq(Route.length, got.length)
    Route.undoLast() eq(names(), before, "one undo takes it back")
    Route.redoLast() eq(names(), "A,B,C,D", "and redo puts it back")
    -- A preview made before another change is refused.
    Route.undoLast()
    Route.preview(Route.optimise, function(p) got = p end)
    Route.addStop({ name = "E", x = 50, y = 100 }, "last")
    local ok, why = Route.apply(got) eq(ok, false) eq(why, "gone", "the change dropped the preview")
    eq(#Route.redo, 0, "a new change ends what could be redone")
end)
test("working out one leg again keeps every other leg as it was", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
    local first, second = Route.legs[1], Route.legs[2]
    -- The player has moved; a full calculation would redo the first leg.
    px, py = 100, 60
    Route.recalculate(Route.plan.stops[2], false)
    eq(Route.legs[1], first, "the first leg is kept as it was, though the player moved")
    eq(Route.legs[2] ~= second, true, "the second is worked out again")
    Route.calculate("moved")
    eq(Route.legs[1] ~= first, true, "a full calculation does redo it")
end)
test("a saved route is a plan, not a trip: progress is left out and can be taken up again", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last") Route.addStop({ name = "C", x = 300, y = 100 }, "last")
    Route.setReturn(true)
    Route.setDone(Route.plan.stops[1], true)
    Places.saveRoute("Loop", Route.export())
    local saved = Places.findRoute("Loop")
    eq(saved.stops[1].done, nil, "what was reached is not part of the plan") eq(saved.active, nil)
    Route.plan.name, Route.plan.from = "Loop", saved.rid -- as the Save route action does
    -- Another route is loaded: the trip on Loop is kept.
    Places.saveRoute("Other", { stops = { { id = 1, name = "Z", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("Other"))
    eq(Places.progress.Loop.done[1], 1, "stop A was reached on the trip left")
    px, py = 50, 100
    Route.load(saved, { resume = Places.progress.Loop })
    eq(names(), "A,B,C,Back") eq(Route.plan.stops[1].done, true, "taken up where it was left") eq(Route.plan.stops[2].done, nil)
    eq(Route.plan.stops[4].x, 50, "the way back comes back to where this trip starts")
    Route.load(saved, { from = 3 })
    eq(Route.plan.stops[1].skipped, true) eq(Route.plan.stops[2].skipped, true) eq(Route.plan.stops[3].done, nil, "starting from C") eq(Route.plan.stops[4].done, nil)
    Route.load(saved)
    eq(Route.plan.stops[1].done, nil, "a new trip starts from nothing")
end)
test("saved routes are renamed without taking a used name, duplicated under a free one, and tagged", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Run", { stops = { { id = 1, name = "Z", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Places.saveRoute("Walk", { stops = { { id = 1, name = "Y", x = 6, y = 6 } }, vias = {}, avoid = {} })
    local ok, why = Places.renameRoute("Run", "Walk") eq(ok, false) eq(why, "taken")
    eq(Places.renameRoute("Run", "Jog"), true) eq(Places.findRoute("Run"), nil) eq(Places.findRoute("Jog").stops[1].name, "Z")
    eq(Places.duplicateRoute("Jog"), "Jog (2)") eq(Places.duplicateRoute("Jog"), "Jog (3)")
    Places.findRoute("Jog (2)").stops[1].name = "changed"
    eq(Places.findRoute("Jog").stops[1].name, "Z", "a duplicate is a copy, not the same route")
    eq(Places.tagRoute("Jog", { "night", "fuel" }), true)
    Places.load()
    eq(Places.findRoute("Jog").tags[2], "fuel", "kept") eq(#Places.routes, 4)
    local rows = Search.run("kind:route tag:night", 0, 0, 10, {}) eq(#rows, 1) eq(rows[1].title, "Jog")
end)
test("review: a chosen road inside an area never entered is a conflict, not a way through", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local main = Roads.at(200, 100, 10)
    Route.chooseRoad(main, "use", "E")
    Route.addArea(200, 100, 15, true)
    eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "the chosen road cannot be reached")
    eq(Route.softenAvoided(), true, "the way out offered softens the area too") eq(Route.legs[1].edges[main.id], true)
end)
test("review: on foot, a short straight line through an area never entered is not taken", function()
    town2() driving = false px, py = 150, 100
    Route.goTo({ name = "Near", x = 250, y = 100 })
    eq(Route.legs[1].why, "close")
    Route.addArea(200, 100, 10, true)
    eq(Route.legs[1].why ~= "close", true, "not the straight line through it")
    driving = true
end)
test("review: a heading the road no longer runs is lost, not driven any way", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E")
    -- The same street rebuilt running north to south through the same middle.
    Roads.build({ street("Main St", 8, 200, 0, 200, 300), street("A St", 6, 100, 0, 100, 96), street("B St", 6, 300, 0, 300, 96), street("Back St", 6, 97, 0, 303, 0) })
    Route.calculate("map changed")
    eq(#Route.lostRoads(), 1, "kept and shown as lost") eq(Route.legs[1].missing, true) eq(#Route.plan.vias, 1)
end)
test("review: best order never breaks a lock or an order rule; reopening and removing keep the rules", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "P", x = 100, y = 100 }) Route.addStop({ name = "L", x = 101, y = 100 }, "last")
    Route.addStop({ name = "X", x = 0, y = 100 }, "last") Route.addStop({ name = "Y", x = 102, y = 100 }, "last")
    Route.setRule(stopNamed("L"), "locked", true) Route.setRule(stopNamed("L"), "after", stopNamed("P").id)
    Route.optimise()
    eq(Route.orderProblem(Route.plan.stops), nil, "whatever it does, the rules hold") eq(Route.plan.stops[2].name, "L", "L keeps its place")
    -- B after A; A reached; B moved first; reopening A would put B before it.
    town2()
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("B"), "after", stopNamed("A").id)
    Route.setDone(stopNamed("A"), true) Route.moveStop(stopNamed("B"), 1)
    local ok, why = Route.setDone(stopNamed("A"), false) eq(ok, false) eq(why, "after")
    Route.removeStop(stopNamed("A")) eq(stopNamed("B").after, nil, "a rule about a removed stop ends with it")
    Route.setReturn(true) Route.addMany({ { name = "C", x = 300, y = 100 } })
    eq(names(), "B,C,Back", "stops added together go before the way back")
end)
test("review: applying a preview keeps the trip paused if it was paused meanwhile", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    eq(Route.plan.active, true)
    local got
    Route.preview(Route.reverse, function(p) got = p end)
    Route.pause()
    eq(Route.apply(got), true) eq(Route.plan.active, false, "still paused")
end)
test("review: saved routes with duplicate ids, rules pointing nowhere or an unknown objective are refused", function()
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1 }, { id = 1, name = "B", x = 2, y = 2 } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1, after = 9 } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1 } }, vias = { { key = { x = 1, y = 1 }, stop = 7 } } }), nil)
    eq(Places.aRoute({ stops = {}, objective = "scenic" }), nil)
    local r = Places.aRoute({ stops = { { id = 1, name = "Back", x = 1, y = 1, back = true } } })
    eq(r.stops[1].locked, true, "the way back is always kept last")
end)
test("undo brings back the plan, not the trip: a stop reached since stays reached", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "One", x = 100, y = 100 }) Route.addStop({ name = "Two", x = 200, y = 100 }, "last")
    Route.addArea(350, 350, 10, false)
    px, py = 100, 100
    Trip.update(px, py)
    eq(stopNamed("One").done, true, "reached")
    Route.undoLast()
    eq(#(Route.plan.areas or {}), 0, "the area is undone") eq(stopNamed("One").done, true, "the stop stays reached")
end)
test("undo of Skip optional stops puts the skipped stops back and leaves the stop reached since", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 })
    for _, s in ipairs({ { "B", 200 }, { "C", 300 }, { "D", 400 } }) do Route.addStop({ name = s[1], x = s[2], y = 100 }, "last") end
    Route.setRule(stopNamed("B"), "optional", true) Route.setRule(stopNamed("C"), "optional", true)
    -- By hand: B and C are optional, D is not; before the skip nothing is reached or skipped.
    local function state()
        local out = {}
        for _, s in ipairs(Route.plan.stops) do out[#out + 1] = s.name .. ":" .. (s.done and (s.skipped and "skipped" or "reached") or "open") end
        return table.concat(out, ",")
    end
    eq(state(), "A:open,B:open,C:open,D:open")
    eq(Route.skipOptional(), 2) eq(state(), "A:open,B:skipped,C:skipped,D:open")
    -- A is reached after the skip: that is the trip, not an edit.
    px, py = 100, 100
    Trip.update(px, py)
    eq(state(), "A:reached,B:skipped,C:skipped,D:open")
    eq(Route.undoLast(), true)
    eq(state(), "A:reached,B:open,C:open,D:open", "the skip is undone, the stop reached stays reached")
    eq(Route.redoLast(), true)
    eq(state(), "A:reached,B:skipped,C:skipped,D:open", "redo skips them again")
end)
test("redo after undo of Skip optional stops keeps the stops reached in between reached, not skipped", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 })
    for _, s in ipairs({ { "B", 200 }, { "C", 300 }, { "D", 400 } }) do Route.addStop({ name = s[1], x = s[2], y = 100 }, "last") end
    Route.setRule(stopNamed("B"), "optional", true) Route.setRule(stopNamed("C"), "optional", true)
    local function state()
        local out = {}
        for _, s in ipairs(Route.plan.stops) do out[#out + 1] = s.name .. ":" .. (s.done and (s.skipped and "skipped" or "reached") or "open") end
        return table.concat(out, ",")
    end
    eq(Route.skipOptional(), 2)
    eq(Route.undoLast(), true) eq(state(), "A:open,B:open,C:open,D:open")
    -- The trip reaches A and then B while the skip is undone.
    px, py = 100, 100 Trip.update(px, py)
    px, py = 200, 100 Trip.update(px, py)
    eq(state(), "A:reached,B:reached,C:open,D:open")
    eq(Route.redoLast(), true)
    eq(state(), "A:reached,B:reached,C:skipped,D:open", "B was reached, so redo does not skip it; C was not")
end)
test("undo of a stop marked reached by hand reopens it; a stop the trip reached stays reached", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    eq(Route.setDone(stopNamed("A"), true), true) eq(stopNamed("A").done, true)
    eq(Route.undoLast(), true) eq(stopNamed("A").done, nil, "the hand-marked arrival is taken back")
    px, py = 100, 100 Trip.update(px, py)
    eq(stopNamed("A").done, true, "reached by the trip this time")
    Route.addArea(350, 350, 10, false)
    eq(Route.undoLast(), true) eq(stopNamed("A").done, true, "undo of another change leaves that arrival")
end)
test("a stop marked reached by hand stays an edit through undo of another change and through redo", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    -- Arrived A, then another edit; undo the edit, then undo Arrived: A is open again.
    eq(Route.setDone(stopNamed("A"), true), true)
    Route.addArea(350, 350, 10, false)
    eq(Route.undoLast(), true) eq(stopNamed("A").done, true, "undo of the area leaves Arrived")
    eq(Route.undoLast(), true) eq(stopNamed("A").done, nil, "undo of Arrived reopens A")
    -- Arrived A, undo, redo, undo: open again, not kept as progress.
    eq(Route.redoLast(), true) eq(stopNamed("A").done, true)
    eq(Route.undoLast(), true) eq(stopNamed("A").done, nil, "redo of Arrived did not make it trip progress")
end)
test("review: undo after loading another route does not mark that route's stops reached", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Route.goTo({ name = "A1", x = 100, y = 100 })
    Places.saveRoute("B", { stops = { { id = 1, name = "B1", x = 300, y = 100 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("B"))
    px, py = 300, 100
    Trip.update(px, py) Route.start() Trip.update(px, py)
    eq(Route.plan.stops[1].done, true, "B1 reached")
    Route.undoLast()
    eq(Route.plan.stops[1].name, "A1", "the load undone") eq(Route.plan.stops[1].done, nil, "A1 was never reached")
end)
test("review: a detour where no road was worked out says it is a straight line", function()
    Roads.build({}) px, py = 0, 0
    Route.goTo({ name = "A", x = 500, y = 0 })
    local got
    Route.preview(function() return Route.addStop({ name = "B", x = 250, y = 300 }, "best") end, function(p) got = p end)
    eq(got.straight, true)
end)
test("two time estimates: expected at the learned pace with turns, and at a steady speed only", function()
    driving = true
    local expected, steady = Route.estimates(1100, 2, nil)
    near(expected, 1100 / Route.pace.drive + 2 * Route.TURN_SECONDS, 0.01) eq(steady, nil, "no steady speed, no second estimate")
    expected, steady = Route.estimates(1100, 2, 10) near(steady, 110, 0.01)
    expected, steady = Route.estimates(1100, 2, 1) eq(steady, nil, "barely moving is not a speed to promise")
end)
test("along: how far a place is from the route still to go, and nothing when there is no route", function()
    town2() px, py = 100, 10
    Route.clear()
    eq(Route.along(200, 50), nil)
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    near(Route.along(200, 50), 50, 10, "Back St runs along y = 0 (the leg's line starts and ends a little off it)")
    files = {} Store.open(1) Places.load()
    Places.add("Near", 200, 20, 0, "map_star") Places.add("Far", 200, 300, 0, "map_star")
    local rows = Search.run("kind:saved along<100", 0, 0, 10, { along = Route.along })
    eq(#rows, 1) eq(rows[1].title, "Near")
    Route.clear()
    local job = Search.job("kind:saved along<100", 0, 0, 10, { along = Route.along })
    while not job.step() do end
    eq(#job.results, 0) eq(job.unknown, 0, "without a route the distance does not apply; it is not unknown")
end)
-- The distance from a point to a segment, worked out here (not Util.project).
local function segDist(x, y, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    local t = len2 > 0 and ((x - ax) * dx + (y - ay) * dy) / len2 or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local qx, qy = ax + t * dx - x, ay + t * dy - y
    return math.sqrt(qx * qx + qy * qy)
end
-- A route of `n` points wandering about (a seeded walk), set as the one leg still to go.
local function longRoute(n, seed)
    math.randomseed(seed)
    local pts, x, y = {}, 5000, 5000
    for _ = 1, n do
        x, y = x + math.random(-40, 60), y + math.random(-50, 50)
        pts[#pts + 1], pts[#pts + 2] = x, y
    end
    Route.plan = { stops = { { id = "s", name = "S", x = x, y = y } } }
    Route.legs = { { pts = pts, roads = {}, stop = Route.plan.stops[1] } }
    Route.version, Route.legSerial = (Route.version or 0) + 1, (Route.legSerial or 0) + 1
    return pts
end
test("along: the nearest point of a long route, skipping what cannot be nearer, is the nearest of all", function()
    for _, n in ipairs({ 2, 3, 17, 101, 1001 }) do
        local pts = longRoute(n, n)
        local most = 0
        for q = 1, 200 do
            local x, y = math.random(3000, 9000), math.random(3000, 9000)
            local want = nil
            if n == 1 then want = math.sqrt((x - pts[1]) ^ 2 + (y - pts[2]) ^ 2) end
            for i = 1, n - 1 do
                local d = segDist(x, y, pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2])
                if not want or d < want then want = d end
            end
            local got, work = Route.along(x, y)
            near(got, want, 1e-9, "n=" .. n .. " q=" .. q)
            if work > most then most = work end
        end
        -- 1000 segments looked at one by one would be 1000; chunks of 16 skipped by their box.
        if n == 1001 then eq(most < 400, true, "work for the farthest of 200 points: " .. most) end
    end
    Route.plan, Route.legs = nil, {}
end)
test("along: a search's step does about the same work on a route ten times longer", function()
    files = {} Store.open(1) Places.load()
    for i = 1, 300 do Places.add("P" .. i, 4000 + (i * 37) % 2000, 4000 + (i * 53) % 2000, 0, "map_star") end
    local realProject = Util.project
    local function worst(n)
        longRoute(n, 7)
        local count, most = 0, 0
        Util.project = function(...) count = count + 1 return realProject(...) end
        local job = Search.job("kind:saved detour:far,long,short,near", 0, 0, 400, { along = Route.along })
        local done = false
        while not done do
            count = 0
            done = job.step()
            if count > most then most = count end
        end
        Util.project = realProject
        return most, #job.results
    end
    local short, shortN = worst(101)
    local long, longN = worst(1001)
    eq(shortN, 300) eq(longN, 300, "every place has a band on both")
    -- A step is STEP_UNITS (40) of work, a unit for every 16 segments measured: at most about 640
    -- segments, and one distance more that overruns it. Linear in the route it would be ~10 times.
    eq(long <= 40 * 16 + 1000, true, "segments measured in the worst step of the long route: " .. long)
    eq(long < short * 4, true, "short " .. short .. ", long " .. long)
    Route.plan, Route.legs = nil, {}
end)
test("along: one distance looks at a few hundred pieces of the line, on one long leg or a hundred short ones", function()
    -- One straight leg of 10000 segments.
    local pts = {}
    for i = 0, 10000 do pts[#pts + 1], pts[#pts + 2] = 1000 + i, 5000 end
    Route.plan = { stops = { { id = "s", name = "S", x = 11000, y = 5000 } } }
    Route.legs = { { pts = pts, roads = {}, stop = Route.plan.stops[1] } }
    Route.along(0, 0) -- the boxes are made once, on the first
    local most = 0
    math.randomseed(3)
    for _ = 1, 100 do
        local x, y = math.random(0, 12000), math.random(4000, 6000)
        local want = math.abs(y - 5000)
        if x < 1000 then want = math.sqrt((x - 1000) ^ 2 + (y - 5000) ^ 2) elseif x > 11000 then want = math.sqrt((x - 11000) ^ 2 + (y - 5000) ^ 2) end
        local got, work = Route.along(x, y)
        near(got, want, 1e-9)
        if work > most then most = work end
    end
    -- 40 groups of 256 segments: about 40 to look at, then one group's 16 boxes, then a few chunks.
    eq(most < 200, true, "most work for one distance on 10000 segments: " .. most)
    -- A hundred legs of a hundred points each, checked against every segment.
    Route.plan = { stops = {} }
    Route.legs = {}
    math.randomseed(5)
    local all = {}
    for k = 1, 100 do
        local leg, x, y = {}, math.random(0, 10000), math.random(0, 10000)
        for _ = 1, 100 do
            x, y = x + math.random(-40, 40), y + math.random(-40, 40)
            leg[#leg + 1], leg[#leg + 2] = x, y
        end
        local stop = { id = "s" .. k, name = "S", x = x, y = y }
        Route.plan.stops[k] = stop
        Route.legs[k] = { pts = leg, roads = {}, stop = stop }
        all[k] = leg
    end
    Route.version, Route.legSerial = (Route.version or 0) + 1, (Route.legSerial or 0) + 1
    Route.along(0, 0)
    most = 0
    for q = 1, 100 do
        local x, y = math.random(0, 10000), math.random(0, 10000)
        local want = nil
        for _, leg in ipairs(all) do
            for i = 1, #leg / 2 - 1 do
                local d = segDist(x, y, leg[i * 2 - 1], leg[i * 2], leg[i * 2 + 1], leg[i * 2 + 2])
                if not want or d < want then want = d end
            end
        end
        local got, work = Route.along(x, y)
        near(got, want, 1e-9, "q=" .. q)
        if work > most then most = work end
    end
    eq(most < 400, true, "most work for one distance on 100 legs: " .. most)
    Route.plan, Route.legs = nil, {}
end)
test("along: a leg worked out has its boxes made by the route's own job, not by the first search", function()
    town2() px, py = 100, 10
    Route.clear()
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local l = Route.legs[1]
    eq(#l.pts >= 4, true) eq(l.boxes ~= nil, true, "made as the leg was worked out")
    local _, work = Route.along(200, 50)
    eq(work < 10, true, "the first distance makes nothing: " .. work)
    -- A leg kept from a run that something newer took over before it made the boxes: the newer
    -- run makes them.
    l.boxes, l.groups = nil, nil
    Route.calculate("again")
    eq(Route.legs[1] == l, true, "the same leg kept") eq(l.boxes ~= nil, true, "its boxes made by the run that kept it")
    Route.clear()
end)
test("a point is in a building's box from x to x2 - 1: the game's x2 is x + w, one past the last tile", function()
    local savedB, savedC = World.buildings, World.cells
    -- A house of 10 by 10 tiles at (10, 10) (BuildingDef: x2 = x + w = 20) and its neighbour from x = 20.
    World.buildings = { { id = "house", x = 10, y = 10, x2 = 20, y2 = 20 }, { id = "next", x = 20, y = 10, x2 = 26, y2 = 20 } }
    World.cells = { ["0,0"] = { 1, 2 } }
    eq(World.containing(19, 19).id, "house", "the last tile of the house")
    eq(World.containing(20, 15).id, "next", "the first tile of the next one, not the smaller house")
    eq(World.containing(15, 20), nil, "the row past the house is outside it")
    World.buildings, World.cells = savedB, savedC
end)
test("a point along a street, found by halving, is the one found by walking it", function()
    math.randomseed(11)
    for _ = 1, 50 do
        local n = math.random(1, 40)
        local pts, cum, x, y = {}, { 0 }, 0, 0
        for i = 1, n do
            x, y = x + math.random(0, 30), y + math.random(-20, 20)
            pts[#pts + 1], pts[#pts + 2] = x, y
            if i > 1 then cum[i] = cum[i - 1] + math.sqrt((x - pts[i * 2 - 3]) ^ 2 + (y - pts[i * 2 - 2]) ^ 2) end
        end
        local total = cum[#cum]
        for _, at in ipairs({ -5, 0, total / 3, total / 2, total, total + 10, math.random() * total }) do
            -- By hand: the first point at least `at` along, the segment before it, the fraction of it.
            local wx, wy = pts[1], pts[2]
            for i = 2, #cum do
                if at <= cum[i] or i == #cum then
                    local span = cum[i] - cum[i - 1]
                    local t = span > 0 and math.max(0, math.min(1, (at - cum[i - 1]) / span)) or 0
                    wx, wy = pts[i * 2 - 3] + t * (pts[i * 2 - 1] - pts[i * 2 - 3]), pts[i * 2 - 2] + t * (pts[i * 2] - pts[i * 2 - 2])
                    break
                end
            end
            local gx, gy = Roads.pointAlong(pts, cum, at)
            near(gx, wx, 1e-9) near(gy, wy, 1e-9)
        end
    end
end)
test("a preview made while legs are still worked out says it is rough", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 300, y = 100 }, "last") Route.addStop({ name = "C", x = 200, y = 100 }, "last")
    local got
    Route.busy = true
    Route.preview(Route.optimise, function(p) got = p end)
    eq(got.unsure, true)
    Route.busy = false
    Route.preview(Route.optimise, function(p) got = p end)
    eq(got.unsure, false)
end)
test("saved routes keep road choices and refuse ones that make no sense", function()
    local ok = Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2 } }, vias = { { key = { x = 1, y = 1 }, heading = "NE", stop = 1 } }, avoid = { { x = 2, y = 2, soft = true } }, prefer = { { x = 3, y = 3 } } })
    eq(ok ~= nil, true) eq(#ok.prefer, 1)
    eq(Places.aRoute({ stops = {}, vias = { { key = { x = 1, y = 1 }, heading = "up" } } }), nil)
    eq(Places.aRoute({ stops = {}, avoid = { { x = 1, y = 1, soft = "yes" } } }), nil)
end)
test("a destination straight across from the car has no road to follow", function()
    town2() driving = true px, py = 200, 100
    Route.goTo({ name = "Field", x = 200, y = 160 }) eq(Route.legs[1].direct, true)
    local v = Trip.update(px, py) near(v.remaining, 60, 0.1)
end)
test("a road choice that no longer matches is kept and reported, not dropped", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use") Route.chooseRoad(Roads.at(950, 900, 10), "avoid")
    eq(#Route.lostRoads(), 0)
    Roads.build({ street("Main St", 8, 0, 400, 400, 400), street("A St", 6, 100, 0, 100, 396), street("B St", 6, 300, 0, 300, 396), street("Back St", 6, 97, 0, 303, 0) })
    Route.calculate("map changed")
    eq(Route.legs[1].missing, true, "the leg says it goes without it")
    eq(#Route.lostRoads(), 2) eq(#Route.plan.vias, 1) eq(#Route.plan.avoid, 1)
    Route.dropRoad(Route.lostRoads()[1]) eq(#Route.lostRoads(), 1)
    town2() Route.calculate("map back") eq(#Route.lostRoads(), 0)
end)
test("a stop no road may reach says why", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    for _, e in ipairs(Roads.edges) do if e.street.name ~= "Island Rd" then Route.plan.avoid[#Route.plan.avoid + 1] = Roads.keyOf(e) end end
    Route.calculate("test") eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "avoided roads")
end)
test("only what changed is worked out again, and the result is the same", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 10 }) Route.addStop({ name = "B", x = 300, y = 10 }, "last") Route.addStop({ name = "C", x = 390, y = 100 }, "last")
    local kept, b, c = {}, Route.legs[2], Route.legs[3]
    px, py = 20, 100 Route.calculate("moved") eq(Route.legs[2], b) eq(Route.legs[3], c)
    local length = Route.length
    Route.legs = {} Route.calculate("from nothing") near(Route.length, length)
    Route.setObjective("short") assert(Route.legs[2] ~= b, "another preference is another route")
end)
test("worked out over frames: the old way shows until the new one is ready, a newer change wins", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local first, jobs = Route.legs[1], {}
    Route.env.later = function(step, done) jobs[#jobs + 1] = { step = step, done = done } end
    local function finish(j) while not j.step() do end j.done() end
    px, py = 100, 60 Route.calculate("moved") eq(Route.legs[1], first) eq(Route.busy, true)
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    finish(jobs[1]) eq(Route.busy, true, "the first answer is out of date") eq(Route.legs[1], first)
    finish(jobs[2]) eq(Route.busy, false) eq(Route.legs[1].roads[2].street.name, "Main St")
    Route.goTo({ name = "Elsewhere", x = 10, y = 100 }) eq(Route.legs[1].pending, true, "never another destination's way")
    eq(Trip.update(px, py).off, false)
    finish(jobs[3]) eq(Route.legs[1].pending, nil) eq(Route.legs[1].stop.name, "Elsewhere")
    Route.env.later = nil
end)
test("a stop passed over is not a stop reached", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 300, y = 100 }, "last")
    Route.setDone(Route.nextStop(), true, true) eq(Route.plan.stops[1].skipped, true)
    Route.setDone(Route.plan.stops[1], false) eq(Route.plan.stops[1].skipped, nil)
    Route.setDone(Route.plan.stops[1], true) eq(Route.plan.stops[1].skipped, nil)
end)
test("on foot, choosing a road beats the straight line", function()
    town2() driving = false px, py = 150, 60
    Route.goTo({ name = "Near", x = 250, y = 60 }) eq(Route.legs[1].direct, true)
    local edge = Roads.at(200, 100, 10) Route.chooseRoad(edge, "use")
    eq(Route.legs[1].direct, nil) eq(Route.legs[1].edges[edge.id], true)
    driving = true
end)
test("on foot a close stop is a straight line", function()
    town2() driving = false px, py = 150, 50
    Route.goTo({ name = "Near", x = 200, y = 60 }) eq(Route.legs[1].direct, true)
    driving = true
end)
test("a saved route is a copy and reloads unstarted", function()
    town2() px, py = 0, 100 files = {} Store.open(1) Places.load()
    Route.goTo({ name = "A", x = 100, y = 100 }) Places.saveRoute("Run", Route.export())
    Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Places.load() Route.load(Places.routes[1]) eq(names(), "A") eq(Route.plan.active, false)
end)

T.finish()
