-- The route's turn rules as the player sets them (NAV-23, PRD 13 "turn penalties"): the rows of the route's menu, the
-- preview they go through, and the vehicle's heading the first leg starts with. Expected values are worked out by hand
-- from the request and the rules in docs/developing.md, never read back from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] route_turns_menu
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near

local Roads = require "KnoxAtlas/Roads"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
T.quietLog()
local files = {}
T.installGame({ files = function() return files end })
T.installFonts()

-- Game puts the game's own Route.env in place: the vehicle's heading is part of it.
local Game = require "KnoxAtlas/Game"
local gameEnv = Route.env
local Actions = require "KnoxAtlas/ui/Actions"
local Ask = require "KnoxAtlas/ui/Ask"

local px, py, driving = 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return 0 end, arrive = function() return 15 end }
getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
Game.distance = function(d) return tostring(math.floor(d + 0.5)) .. "m" end
local asked, told = {}, {}
Ask.confirm = function(_, text, fn) asked[#asked + 1] = { text = text, yes = fn } end
Game.tell = function(key) told[#told + 1] = key end

local function find(list, id) for _, a in ipairs(list) do if a.id == id then return a end end end
local function rows() return find(Actions.routeChildren(), "turns").children() end
local function names(leg)
    local out = {}
    for _, r in ipairs(leg.roads) do if out[#out] ~= r.street.name then out[#out + 1] = r.street.name end end
    return table.concat(out, ",")
end

-- From (0,0) to (200,100): along the row and up the column, 300 tiles with one right angle at (200,0); or along the
-- loop, one street round by (0,110) and (200,110), 110 + 200 + 10 = 320 tiles and no junction on the way.
local function town()
    Roads.build({ T.street("row", 6, 0, 0, 200, 0), T.street("col", 6, 200, 0, 200, 100), T.street("loop", 6, 0, 0, 0, 110, 200, 110, 200, 100) })
end
local function fresh(x, y, onFoot)
    px, py, driving = x, y, not onFoot
    Route.turns = {}
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    asked, told = {}, {}
end

test("the route's menu offers its turn rules, with the weights said as the player's choice and the rules in force ticked", function()
    town() fresh(0, 0)
    local action = find(Actions.routeChildren(), "turns")
    eq(action.label, "routeTurns()")
    local ok, why = action.when({})
    eq(ok, false) eq(why, "no route")
    Route.goTo({ name = "Corner", x = 200, y = 100 })
    eq((action.when({})), true)
    local list = rows()
    eq(list[1].info, true) eq(list[1].label, "turnsAbout()", "the first row says the weights are a choice, not measured")
    -- The weights of each choice, as Route.TURN_COSTS states them: some, a turn 30 and a U-turn 120; strong, 90 and 360.
    eq(find(list, "turns.off").label, "turnsOff()")
    eq(find(list, "turns.some").label, "turns_some(30,120)")
    eq(find(list, "turns.strong").label, "turns_strong(90,360)")
    eq(find(list, "uturn.allow").label, "turnsUturnAllow()")
    eq(find(list, "uturn.ban").label, "turnsUturnBan()")
    eq(find(list, "turns.off").checked(), true) eq(find(list, "turns.some").checked(), false)
    eq(find(list, "uturn.allow").checked(), true) eq(find(list, "uturn.ban").checked(), false)
end)

test("a weight that moves the road is asked about first, applied on yes as one undo, and kept for the next plan", function()
    town() fresh(0, 0)
    Route.goTo({ name = "Corner", x = 200, y = 100 })
    near(Route.legs[1].length, 300) eq(names(Route.legs[1]), "row,col")
    local undos = #Route.undo
    eq(find(rows(), "turns.some").run({}), "previewing")
    -- With a turn at 30 the corner costs 330 against the loop's 320: the route would be 320 instead of 300.
    eq(#asked, 1) eq(Route.plan.turns, nil, "nothing changed before yes")
    assert(asked[1].text:find("editAsk(turns_some(30,120),320m,300m)", 1, true), asked[1].text)
    asked[1].yes()
    eq(Route.plan.turns.turn, 30) eq(Route.plan.turns.uturn, 120) eq(Route.plan.turns.noUturn, false)
    eq(names(Route.legs[1]), "loop") near(Route.legs[1].length, 320) near(Route.legs[1].cost, 320)
    eq(#Route.undo, undos + 1)
    eq(find(rows(), "turns.some").checked(), true) eq(find(rows(), "turns.off").checked(), false)
    -- What a new plan starts with is the player's last choice (as the objective is).
    eq(Route.turns.turn, 30)
    Route.undoLast()
    eq(Route.plan.turns, nil) eq(names(Route.legs[1]), "row,col")
    -- Refused (the dialog's No never runs it): nothing changes.
    find(rows(), "turns.strong").run({})
    eq(#asked, 2) eq(Route.plan.turns, nil)
    -- A new plan starts with the rules last chosen.
    Route.turns = { turn = 30, uturn = 120 }
    Route.clear() Route.goTo({ name = "Corner", x = 200, y = 100 })
    eq(Route.plan.turns.turn, 30) eq(names(Route.legs[1]), "loop")
end)

test("on foot the rules change no road, so the choice is applied at once; the U-turn ban keeps the weights chosen", function()
    town() fresh(0, 0, true)
    Route.goTo({ name = "Corner", x = 200, y = 100 })
    find(rows(), "turns.some").run({})
    eq(#asked, 0, "nothing on the road moves on foot") eq(Route.plan.turns.turn, 30)
    find(rows(), "uturn.ban").run({})
    eq(#asked, 0) eq(Route.plan.turns.noUturn, true) eq(Route.plan.turns.turn, 30, "the weights are kept")
    eq(find(rows(), "uturn.ban").checked(), true) eq(find(rows(), "uturn.allow").checked(), false)
    eq(find(rows(), "turns.some").checked(), true)
    -- Choosing what is in force already changes nothing (no undo step).
    local undos = #Route.undo
    eq(find(rows(), "uturn.ban").run({}), false) eq(#Route.undo, undos)
end)

test("a ban that leaves a leg without a way says so first, naming the turn rules, and the dock has words for it", function()
    -- A road chosen for the stop is a dead end eastward from (0,0): driven east to (100,0) it must be turned back on at the
    -- road's end to reach the stop (-50,0). With U-turns at junctions banned there is no way; with them allowed there is
    -- (100 + 100 + 50 + the 100 to it), so the rules, and nothing else, are the cause.
    Roads.build({ T.street("lead", 6, -100, 0, 0, 0), T.street("dead", 6, 0, 0, 100, 0) })
    fresh(-100, 0)
    Route.goTo({ name = "Home", x = -50, y = 0 })
    eq(Route.chooseRoad(Roads.at(50, 0, 5), "use", "E", nil, Route.plan.stops[1]), true)
    eq(Route.legs[1].direct, nil)
    find(rows(), "uturn.ban").run({})
    eq(#asked, 1)
    assert(asked[1].text:find("^brokeAsk%(Home,brokeTurns%(%)%)"), asked[1].text)
    asked[1].yes()
    eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "no route under turn rules")
    local source = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/ui/Dock.lua")):read("*a")
    assert(source:find('["no route under turn rules"] = "whyTurns"', 1, true), "the dock names the reason")
    local json = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json")):read("*a")
    for _, key in ipairs({ "whyTurns", "brokeTurns", "routeTurns", "turnsAbout", "turnsOff", "turns_some", "turns_strong", "turnsUturnAllow", "turnsUturnBan" }) do
        assert(json:find('"UI_KnoxAtlas_' .. key .. '"', 1, true), key)
    end
end)

test("the vehicle's heading is the way it moved over the last two seconds, kept while it stands, and none on foot", function()
    eq(gameEnv.heading, Game.heading, "Game gives Route its heading")
    local x, y = 0, 0
    local car, van = {}, {}
    local vehicle = car
    local player = { getX = function() return x end, getY = function() return y end, getVehicle = function() return vehicle end }
    local savedPlayer, savedPaused = Game.player, isGamePaused
    Game.player = function() return player end
    isGamePaused = function() return false end
    local ok, err = pcall(function()
        Game.sampleHeading(player)
        eq(Game.heading(), nil, "one look says nothing")
        x = 1 Game.sampleHeading(player)
        eq(Game.heading(), nil, "a tile is creeping, not a heading")
        x, y = 3, -1 Game.sampleHeading(player)
        local dx, dy = Game.heading()
        eq(dx, 3) eq(dy, -1)
        -- Standing at a stop for longer than the window: the last way it moved 2 tiles or more is kept. The window holds
        -- eight looks: once (0,0) has left it, (1,0) to (3,-1) is still the way it moved (2, -1, more than 2 tiles); once
        -- (1,0) has left too, it has not moved in the window, and (2, -1) stays.
        for _ = 1, 12 do Game.sampleHeading(player) end
        dx, dy = Game.heading()
        eq(dx, 2) eq(dy, -1)
        -- Into another vehicle standing there (GPT's review): it has not moved any way, so none, not the first one's.
        vehicle = van Game.sampleHeading(player)
        eq(Game.heading(), nil)
        x, y = 3, 2 Game.sampleHeading(player)
        dx, dy = Game.heading()
        eq(dx, 0) eq(dy, 3, "the van's own way: from (3,-1) to (3,2)")
        -- Out of the vehicle: none, and none again until it has moved once back in.
        vehicle = nil Game.sampleHeading(player)
        eq(Game.heading(), nil)
        vehicle = car Game.sampleHeading(player)
        eq(Game.heading(), nil)
    end)
    Game.player, isGamePaused = savedPlayer, savedPaused
    assert(ok, err)
end)

test("the trip is followed with the heading of the same look: reaching a stop starts the next leg with the way just driven", function()
    -- GPT's case: the trip was updated before the look was taken, so the next leg began with the way of the look before.
    -- Here the trip sees the heading as it stands when it is updated: from (0,0) to (-3,0) is (-3, 0) at the second look.
    local x, y = 0, 0
    local car = {}
    local player = { getX = function() return x end, getY = function() return y end, getZ = function() return 0 end, getVehicle = function() return car end }
    local saved = { Game.player, isGamePaused, Trip.update, Game.sampleSpeed, Game.sight, Game.timeLegs }
    local seen = {}
    Game.player = function() return player end
    isGamePaused = function() return false end
    Trip.update = function() seen[#seen + 1] = { Game.heading() } end
    Game.sampleSpeed, Game.sight, Game.timeLegs = function() end, function() end, function() end
    local ok, err = pcall(function()
        Game.fastTick(player, 0)
        eq(seen[1][1], nil, "one look: none yet")
        x = -3 Game.fastTick(player, 250)
        eq(seen[2][1], -3) eq(seen[2][2], 0)
    end)
    Game.player, isGamePaused, Trip.update, Game.sampleSpeed, Game.sight, Game.timeLegs = saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
    assert(ok, err)
end)

test("weights that leave every leg the same way are applied at once, one undo, and said; none is asked", function()
    -- One straight road from the vehicle to the stop: no turn on it, so no weight moves it (GPT's case: a "300 m against
    -- 300 m" question).
    Roads.build({ T.street("straight", 6, 0, 0, 300, 0) })
    fresh(0, 0)
    Route.goTo({ name = "End", x = 300, y = 0 })
    local undos = #Route.undo
    find(rows(), "turns.strong").run({})
    eq(#asked, 0, "nothing on the road moves")
    eq(Route.plan.turns.turn, 90) eq(#Route.undo, undos + 1)
    eq(told[#told], "editNoChange")
    near(Route.legs[1].length, 300)
    Route.undoLast() eq(Route.plan.turns, nil)
end)

test("the words say what the router does: a turn back along the same road at a junction is banned, a sharp turn weighed", function()
    local json = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json")):read("*a")
    local function text(key) return assert(json:match('"UI_KnoxAtlas_' .. key .. '": "([^"]*)"'), key) end
    local function has(key, piece) assert(text(key):find(piece, 1, true), key .. " lacks: " .. piece) end
    -- noUturn refuses turning back onto the stretch arrived by at a junction, never at a stop; a change of heading over 165
    -- degrees onto another stretch is weighed as a U-turn (Roads.lua, turnCost).
    has("turnsUturnBan", "same road at a junction") has("turnsUturnBan", "at a stop it is allowed") has("turnsUturnBan", "weighed, not refused")
    -- A weight is in the objective's units: a tile of plain road in the shortest, half that on a road the player prefers.
    has("turnsAbout", "not measured delays") has("turnsAbout", "only while driving") has("turnsAbout", "prefer costs half")
    has("turnsAbout", "22 tiles a second") has("turnsAbout", "more than 165")
    assert(not text("turnsAbout"):find("cheapest road", 1, true), "a preferred road is cheaper than the unit")
    assert(not text("turns_some"):find("tiles", 1, true), "the weights are not tiles in every objective")
end)

test("a saved route whose turn rules cannot be read is kept, said once, and a Turns choice replaces them at once", function()
    -- Opus's case: rules that cannot be read (a turn weighed -1) left the route unworked, said only in the log, and a Turns
    -- choice did nothing (its preview refused the plan as it was).
    town() fresh(0, 0)
    Route.goTo({ name = "Corner", x = 200, y = 100 })
    Route.plan.turns = { turn = -1 }
    eq(Route.calculate("bad rules"), false)
    eq(Route.calculate("asked again"), false)
    local said = 0
    for _, key in ipairs(told) do if key == "turnsUnreadable" then said = said + 1 end end
    eq(said, 1, "said once, not every time the trip asks")
    eq(rows()[1].info, true) eq(rows()[1].label, "turnsUnreadableRow()")
    local undos = #Route.undo
    eq(find(rows(), "turns.some").run({}), true)
    eq(#asked, 0, "nothing to compare with: replaced at once") eq(told[#told], "turnsReplaced")
    eq(Route.plan.turns.turn, 30) eq(Route.plan.turns.uturn, 120) eq(#Route.undo, undos + 1)
    -- With a turn at 30 the loop (320) is cheaper than the corner (300 + 30): worked out again.
    eq(names(Route.legs[1]), "loop")
    eq(Route.turns.turn, 30, "the choice is what a new plan starts with")
    Route.undoLast() eq(Route.plan.turns.turn, -1, "undo gives back the rules as they were saved")
end)

test("a leg that has no way only because turning back at a junction is refused shows a conflict with its ways out", function()
    -- The dead end chosen for the stop (above): with U-turns at junctions refused there is no way. The dock says so as it
    -- says a chosen road out of reach (NAV-19), with the ways out: allow it on this route, or let go of the road.
    package.preload["ISUI/ISButton"] = function() return true end
    package.preload["ISUI/ISPanel"] = function() return true end
    package.preload["ISUI/ISPanelJoypad"] = function() return true end
    ISPanelJoypad = ISPanelJoypad or { derive = function(self) return setmetatable({}, { __index = self }) end, setWidth = function(o, w) o.width = w end }
    ISPanel = ISPanel or ISPanelJoypad
    getTexture = getTexture or function() return {} end
    local Dock = require "KnoxAtlas/ui/Dock"
    local Menus = require "KnoxAtlas/ui/Menus"
    Roads.build({ T.street("lead", 6, -100, 0, 0, 0), T.street("dead", 6, 0, 0, 100, 0) })
    fresh(-100, 0)
    Route.goTo({ name = "Home", x = -50, y = 0 })
    Route.chooseRoad(Roads.at(50, 0, 5), "use", "E", nil, Route.plan.stops[1])
    Route.setTurns({ noUturn = true })
    eq(Route.legs[1].why, "no route under turn rules")
    local savedKnown, savedOpen, savedPlayer, savedDay, savedSpeed = Game.known, Menus.open, Game.player, Game.daylight, Game.steadySpeed
    Game.known = function() return true end
    -- No player (no fuel to say) and no dusk here: the trip's rows without them.
    Game.player, Game.daylight, Game.steadySpeed = function() return nil end, function() return nil, "noDusk" end, function() return nil end
    local opened
    Menus.open = function(list) opened = list end
    local ok, err = pcall(function()
        local row
        for _, r in ipairs(Dock.tripView().rows) do if r.title == "turnConflict()" then row = r end end
        assert(row, "the conflict is a row of its own") eq(row.sub, "conflictTag()")
        row.menu(nil, 0, 0, nil)
        local allow, drop
        for _, a in ipairs(opened) do
            if a.id == "allowUturn" then allow = a end
            if a.id and a.id:find("^drop") then drop = a end
        end
        assert(allow and drop, "both ways out are offered")
        eq(drop.label, "conflictDrop(dead)")
        assert(opened[1].info, "what keeps it so is said first")
        -- Allowing it moves the road (a way appears): asked, then applied; the leg goes to the dead end and back:
        -- 100 to (0,0), 100 to the end, back 100 and 50 to the stop.
        allow.run({})
        eq(#asked, 1) asked[1].yes()
        eq(Route.plan.turns, nil) eq(Route.legs[1].direct, nil)
        near(Route.legs[1].length, 100 + 100 + 100 + 50)
    end)
    Game.known, Menus.open, Game.player, Game.daylight, Game.steadySpeed = savedKnown, savedOpen, savedPlayer, savedDay, savedSpeed
    assert(ok, err)
end)

test("the first leg starts the way the vehicle faces: one reversed out of a driveway is not heading backwards", function()
    -- Opus's case: reversed 3 tiles west out of a driveway, facing east. The way it moved says west, which under strong
    -- weights charged a U-turn of 360 to drive east; it will drive the way it faces.
    local x, y = 0, 0
    local facing = { 1, 0 }
    local van = { getForwardVector = function(_, v) v.fx, v.fz = facing[1], facing[2] return v end }
    local player = { getX = function() return x end, getY = function() return y end, getVehicle = function() return van end }
    local saved = { Game.player, isGamePaused, Vector3f }
    Game.player = function() return player end
    isGamePaused = function() return false end
    Vector3f = { new = function() return { x = function(v) return v.fx end, z = function(v) return v.fz end } end }
    local ok, err = pcall(function()
        Game.sampleHeading(player) x = -3 Game.sampleHeading(player)
        local dx, dy = Game.heading()
        eq(dx, 1) eq(dy, 0)
        -- Through the route: from (97,0) to (297,0) on one straight road under strong weights: 200, no U-turn.
        Roads.build({ T.street("line", 6, 0, 0, 400, 0) })
        fresh(97, 0)
        Route.env.heading = Game.heading
        Route.turns = { turn = 90, uturn = 360 }
        Route.clear() Route.goTo({ name = "East", x = 297, y = 0 })
        near(Route.legs[1].cost, 200)
        -- Facing west, the same leg turns round first: 200 + 360.
        facing = { -1, 0 }
        Route.calculate("facing west")
        near(Route.legs[1].cost, 560)
        eq(Route.legs[1].input.incoming.deg, 180)
    end)
    Game.player, isGamePaused, Vector3f = saved[1], saved[2], saved[3]
    Route.env.heading = nil
    assert(ok, err)
end)

-- GPT's re-review of 10e8323 -----------------------------------------------------------------------------------------------
test("loading a route whose turn rules cannot be read lets go of the last trip's guidance: no leg rather than a wrong one", function()
    -- A 300-tile leg on screen; a saved route is loaded whose first stop has the same number, 100 tiles away, with a turn
    -- weighed -1. Before, the old leg and the route's revision survived, and the trip guided to the new stop by the old leg.
    Roads.build({ T.street("line", 6, 0, 0, 400, 0) })
    fresh(0, 0)
    Route.goTo({ name = "Far", x = 300, y = 0 })
    near(Route.legs[1].length, 300)
    Route.start()
    Trip.update(0, 0, 0)
    assert(Trip.view and Trip.view.stop.name == "Far")
    local version = Route.version
    Route.load({ name = "Saved", stops = { { id = 1, name = "Near", x = 100, y = 0 } }, vias = {}, avoid = {}, prefer = {}, areas = {}, objective = "short", nextId = 2, turns = { turn = -1 } })
    eq(#Route.legs, 0, "the old leg is let go") assert(Route.version > version, "work for the old route is stopped")
    eq(told[#told], "turnsUnreadable")
    Route.start()
    eq(Trip.update(0, 0, 0), nil) eq(Trip.view, nil, "nothing to guide by")
end)

test("allowing turning back on this route from the conflict changes this route only, not what a new plan starts with", function()
    package.preload["ISUI/ISButton"] = function() return true end
    package.preload["ISUI/ISPanel"] = function() return true end
    package.preload["ISUI/ISPanelJoypad"] = function() return true end
    Roads.build({ T.street("lead", 6, -100, 0, 0, 0), T.street("dead", 6, 0, 0, 100, 0) })
    fresh(-100, 0)
    Route.turns = { turn = 30, uturn = 120, noUturn = true }
    Route.goTo({ name = "Home", x = -50, y = 0 })
    eq(Route.plan.turns.noUturn, true)
    Route.chooseRoad(Roads.at(50, 0, 5), "use", "E", nil, Route.plan.stops[1])
    eq(Route.legs[1].why, "no route under turn rules")
    local allow
    local savedKnown = Game.known
    Game.known = function() return true end -- the road's name in the other way out
    for _, a in ipairs(Actions.turnWaysOut(Route.plan.stops[1])) do if a.id == "allowUturn" then allow = a end end
    Game.known = savedKnown
    allow.run({})
    eq(#asked, 1) asked[1].yes()
    eq(Route.plan.turns.noUturn, false, "this route allows it now") eq(Route.plan.turns.turn, 30)
    eq(Route.turns.noUturn, true, "a new plan still starts without it")
end)

-- Opus's round 3 on 531eb9a -------------------------------------------------------------------------------------------------
test("with turn rules that cannot be read, the trip says so as it starts and the panel shows no guidance, with the Turns menu", function()
    package.preload["ISUI/ISButton"] = function() return true end
    package.preload["ISUI/ISPanel"] = function() return true end
    package.preload["ISUI/ISPanelJoypad"] = function() return true end
    local Dock = require "KnoxAtlas/ui/Dock"
    local Menus = require "KnoxAtlas/ui/Menus"
    Roads.build({ T.street("line", 6, 0, 0, 400, 0), T.street("cross", 6, 200, -100, 200, 100) })
    fresh(0, 0)
    Route.load({ name = "Saved", stops = { { id = 1, name = "Mid", x = 300, y = 0 }, { id = 2, name = "End", x = 400, y = 0 } },
        vias = { { key = Roads.keyOf(Roads.at(250, 0, 3)), stop = 1 } }, avoid = {}, prefer = {}, areas = {}, objective = "short", nextId = 3, turns = { turn = -1 } })
    eq(#Route.legs, 0)
    told = {}
    Route.start()
    eq(told[#told], "turnsUnreadable", "said again as the trip starts")
    -- The route's panel: a row of its own, whose menu is the Turns menu.
    local saved = { Game.known, Menus.open, Game.player, Game.daylight, Game.steadySpeed }
    Game.known = function() return true end
    Game.player, Game.daylight, Game.steadySpeed = function() return nil end, function() return nil, "noDusk" end, function() return nil end
    local opened
    Menus.open = function(list) opened = list end
    local ok, err = pcall(function()
        local row
        for _, r in ipairs(Dock.tripView().rows) do if r.title == "turnsUnreadableTitle()" then row = r end end
        assert(row, "a row says the route is not worked out") eq(row.sub, "turnsUnreadableTag()")
        row.menu(nil, 0, 0, nil)
        local some
        for _, a in ipairs(opened) do if a.id == "turns.some" then some = a end end
        assert(some, "the Turns menu, to replace the rules")
    end)
    Game.known, Menus.open, Game.player, Game.daylight, Game.steadySpeed = saved[1], saved[2], saved[3], saved[4], saved[5]
    assert(ok, err)
end)

test("a stop reached with no leg to follow (rules that cannot be read) is not said to be reached without its chosen road", function()
    -- Opus's round 3: with no leg there is nothing to tell whether the chosen road was driven; it was recorded as not.
    Roads.build({ T.street("line", 6, 0, 0, 400, 0), T.street("cross", 6, 200, -100, 200, 100) })
    fresh(0, 0)
    Route.load({ name = "Saved", stops = { { id = 1, name = "Mid", x = 300, y = 0 }, { id = 2, name = "End", x = 400, y = 0 } },
        vias = { { key = Roads.keyOf(Roads.at(250, 0, 3)), stop = 1 } }, avoid = {}, prefer = {}, areas = {}, objective = "short", nextId = 3, turns = { turn = -1 } })
    Route.start()
    -- Driven along the chosen road to Mid with no leg to follow: reached, and not said to be without the road (not known).
    for x = 0, 300, 5 do Trip.update(x, 0, 0) end
    local mid = Route.plan.stops[1]
    eq(mid.done, true) eq(mid.withoutRoad, nil, "nothing was followed to tell")
end)

-- Opus's final checks on 8dff5e5 -------------------------------------------------------------------------------------------
test("Navigate says a route with unreadable turn rules is not worked out, and its row opens the Turns menu, where a choice replaces them", function()
    package.preload["ISUI/ISButton"] = function() return true end
    package.preload["ISUI/ISPanel"] = function() return true end
    package.preload["ISUI/ISPanelJoypad"] = function() return true end
    local Navigate = require "KnoxAtlas/ui/Navigate"
    local Rows = require "KnoxAtlas/ui/Rows"
    local Menus = require "KnoxAtlas/ui/Menus"
    town() fresh(0, 0)
    Route.load({ name = "Saved", stops = { { id = 1, name = "Corner", x = 200, y = 100 } }, vias = {}, avoid = {}, prefer = {}, areas = {}, objective = "short", nextId = 2, turns = { turn = -1 } })
    Route.start()
    Trip.update(0, 0, 0)
    local saved = { Game.known, Menus.open, Game.player, Game.daylight, Game.steadySpeed, Game.position, getGameTime }
    Game.known, Game.position = function() return true end, function() return 0, 0, 0 end
    Game.player, Game.daylight, Game.steadySpeed = function() return nil end, function() return nil, "noDusk" end, function() return nil end
    getGameTime = function() return { getWorldAgeHours = function() return 10 end } end
    local Dock = require "KnoxAtlas/ui/Dock"
    local opened
    Menus.open = function(list) opened = list end
    local ok, err = pcall(function()
        local view = Navigate.view(nil, nil)
        -- Following: the title says there is no guidance, in other words than the row's.
        eq(view.title, "navUnreadable()", "not \"no guidance yet\"")
        local row
        for _, r in ipairs(view.rows) do if r.title == "turnsUnreadableTitle()" then row = r end end
        assert(row, "the row is in Navigate too")
        -- A click, Enter or the A button (Rows:activate) opens its menu, as a warning row's does.
        local list = { rows = { row }, getAbsoluteX = function() return 0 end, getAbsoluteY = function() return 0 end, scroll = 0 }
        row.top, row.height = 0, 20
        Rows.activate(setmetatable(list, { __index = Rows }), 1)
        assert(opened, "opened by activating the row")
        for _, a in ipairs(opened) do assert(a.label ~= "turnsUnreadable()", "the menu does not send the player where they are") end
        -- Picking a rule from it replaces the rules: worked out at once (the loop, 320, with a turn at 30), said, and the row goes.
        local some
        for _, a in ipairs(opened) do if a.id == "turns.some" then some = a end end
        local before = Dock.stamp({ nav = true })
        eq(assert(some).run({}), true)
        eq(told[#told], "turnsReplaced") eq(Route.plan.turns.turn, 30)
        -- The loop, 110 + 200 + 10 = 320, is cheaper than the corner, 300 and a turn at 30.
        eq(names(Route.legs[1]), "loop") near(Route.legs[1].length, 320)
        Trip.update(0, 0, 0)
        assert(Dock.stamp({ nav = true }) ~= before, "the dock is made again: the row goes without reopening it")
        for _, r in ipairs(Navigate.view(nil, nil).rows) do assert(r.title ~= "turnsUnreadableTitle()", "no longer said") end
    end)
    Game.known, Menus.open, Game.player, Game.daylight, Game.steadySpeed, Game.position, getGameTime = saved[1], saved[2], saved[3], saved[4], saved[5], saved[6], saved[7]
    assert(ok, err)
end)

test("a second route with unreadable rules is shown in place of the first, and a paused trip still says it is not followed", function()
    -- GPT's review: route A then route B, both unreadable: the route's revision stayed, so the panel kept A's stops.
    package.preload["ISUI/ISButton"] = function() return true end
    package.preload["ISUI/ISPanel"] = function() return true end
    package.preload["ISUI/ISPanelJoypad"] = function() return true end
    local Navigate = require "KnoxAtlas/ui/Navigate"
    local Dock = require "KnoxAtlas/ui/Dock"
    town() fresh(0, 0)
    local saved = { Game.known, Game.player, Game.daylight, Game.steadySpeed, Game.position, getGameTime }
    Game.known, Game.position = function() return true end, function() return 0, 0, 0 end
    Game.player, Game.daylight, Game.steadySpeed = function() return nil end, function() return nil, "noDusk" end, function() return nil end
    getGameTime = function() return { getWorldAgeHours = function() return 10 end } end
    local ok, err = pcall(function()
        local function saved_(name) return { name = name, stops = { { id = 1, name = name, x = 200, y = 100 } }, vias = {}, avoid = {}, prefer = {}, areas = {}, objective = "short", nextId = 2, turns = { turn = -1 } } end
        Route.load(saved_("Corner"))
        Route.start() Trip.update(0, 0, 0)
        local version, stamp = Route.version, Dock.stamp({ nav = true })
        eq(Navigate.view(nil, nil).sub, "navNext(Corner,1)")
        Route.load(saved_("Depot"))
        assert(Route.version > version, "another route refused is another revision")
        assert(Dock.stamp({ nav = true }) ~= stamp, "so the dock is made again")
        Route.start() Trip.update(0, 0, 0)
        eq(Navigate.view(nil, nil).sub, "navNext(Depot,1)")
        -- Paused: "not following the route" still, and the row says the rest.
        Route.pause() Trip.update(0, 0, 0)
        local view = Navigate.view(nil, nil)
        eq(view.title, "navNotFollowing()")
        local row
        for _, r in ipairs(view.rows) do if r.title == "turnsUnreadableTitle()" then row = r end end
        assert(row, "the row is still there")
    end)
    Game.known, Game.player, Game.daylight, Game.steadySpeed, Game.position, getGameTime = saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
    assert(ok, err)
end)

T.finish()
