-- What the panels do every frame, made cheaper (lab batch 11) without changing what they draw or say. Expected values
-- come from the game's own code (vanilla ISUIElement.lua: what each drawing wrapper hands the panel's Java object), from
-- a full scan written here, or are worked out by hand; never from the code under test.
--   lua5.1 tests/map/perf_frames.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
T.quietLog()
T.installGame()
-- The game's UI classes as the core's doubles give them, and one text manager for the whole file, as the game has: every
-- character 7 px wide in the small font, 10 in the medium one, a line 12 high.
T.ui()
local PX = { Small = 7, Medium = 10, Large = 12 }
local textManager = { getFontHeight = function() return 12 end, MeasureStringX = function(_, font, s) return #s * (PX[font] or 7) end }
getTextManager = function() return textManager end
getTexture = function(path) return "tex:" .. path end
getText = function(key, ...) local args = { ... } return key .. (#args > 0 and ("(" .. table.concat(args, ",") .. ")") or "") end

local Theme = require "SecondNature/Core/UI/Theme"
Theme.forget()
local Words = require "SecondNature/Map/Words"
local Options = require "SecondNature/Map/Options"
local Places = require "SecondNature/Map/Places"
local Route = require "SecondNature/Map/Route"
local Memory = require "SecondNature/Core/World/Memory"
local Game = require "SecondNature/Map/Game"
local Select = require "SecondNature/Map/UI/Select"
local MapLayer = require "SecondNature/Map/UI/MapLayer"
local Dock = require "SecondNature/Map/UI/Dock"
local Hud = require "SecondNature/Map/UI/Hud"
local Navigate = require "SecondNature/Map/UI/Navigate"
local Trip = require "SecondNature/Map/Trip"
local Body = require "SecondNature/Core/Body/Body"

local seed = 7
local function rand(n) seed = (seed * 1103515245 + 12345) % 2147483648 return seed % n end

-- The saved places on the map --------------------------------------------------------------------------------------------
-- A map turned as the game's is in its isometric view (WorldMapRenderer, javap: rotateXYZ(1.0472, 0, 0.7854), a turn of 45
-- degrees and a tilt of 60), at a scale `s` around a centre: across s(dx - dy)/sqrt 2, down s(dx + dy)/(2 sqrt 2); with
-- every call to its Java object written down.
local R2 = math.sqrt(2)
local function fakeMap(cx, cy, s, log)
    local W, H = 800, 600
    local api = {
        getWorldScale = function() return s end,
        worldToUIX = function(_, x, y) return W / 2 + ((x - cx) - (y - cy)) * s / R2 end,
        worldToUIY = function(_, x, y) return H / 2 + ((x - cx) + (y - cy)) * s / (2 * R2) end,
        uiToWorldX = function(_, X, Y) local u, v = (X - W / 2) * R2 / s, (Y - H / 2) * 2 * R2 / s return cx + (u + v) / 2 end,
        uiToWorldY = function(_, X, Y) local u, v = (X - W / 2) * R2 / s, (Y - H / 2) * 2 * R2 / s return cy + (v - u) / 2 end,
    }
    local function rec(name) return function(_, ...) local t = { name } for i = 1, select("#", ...) do t[i + 1] = tostring((select(i, ...))) end log[#log + 1] = table.concat(t, " ") end end
    local jo = { DrawTextureScaledColor = rec("rect"), DrawTextureScaledAspect = rec("tex"), DrawText = rec("text"), DrawTextCentre = rec("centre"), DrawLine = rec("line") }
    local map = { width = W, height = H, mapAPI = api, javaObject = jo }
    function map:isMouseOverChild() return true end
    return map
end

-- What the game's wrappers hand the Java object (vanilla ISUIElement.lua), for a saved place drawn as before: its pin (drawRect,
-- drawRectBorder, drawTextureScaledAspect) and its label (the chip: drawRect and drawText).
local function f(v) return tostring(v) end
local function expectPlace(out, place, x, y, colour, label)
    local r, g, b = colour[1], colour[2], colour[3]
    local left, top = x - 11, y - 11
    out[#out + 1] = table.concat({ "rect", "nil", f(left), f(top), f(22), f(22), f(0.06), f(0.06), f(0.07), f(0.9) }, " ")
    out[#out + 1] = table.concat({ "rect", "nil", f(left), f(top), f(1), f(22), f(r), f(g), f(b), f(1) }, " ")
    out[#out + 1] = table.concat({ "rect", "nil", f(left + 1), f(top), f(20), f(1), f(r), f(g), f(b), f(1) }, " ")
    out[#out + 1] = table.concat({ "rect", "nil", f(left + 22 - 1), f(top), f(1), f(22), f(r), f(g), f(b), f(1) }, " ")
    out[#out + 1] = table.concat({ "rect", "nil", f(left + 1), f(top + 22 - 1), f(20), f(1), f(r), f(g), f(b), f(1) }, " ")
    out[#out + 1] = table.concat({ "tex", "tex:media/ui/LootableMaps/" .. place.icon .. ".png", f(left + 3), f(top + 3), f(16), f(16), f(r), f(g), f(b), f(1) }, " ")
    if label then
        local w = #label * 7 + 8
        local lx, ly = x - w / 2, y + 11 + 2
        out[#out + 1] = table.concat({ "rect", "nil", f(lx), f(ly), f(w), f(14), f(0.05), f(0.05), f(0.06), f(0.78) }, " ")
        out[#out + 1] = table.concat({ "text", f(Theme.metrics().small), label, f(lx + 4), f(ly + 1), f(Theme.colors.text.r), f(Theme.colors.text.g), f(Theme.colors.text.b), f(1) }, " ")
    end
end

test("the map draws exactly the saved places it drew before, in the same order, with the same calls, wherever it looks", function()
    local savedGet, savedPins, savedLegs, savedPlan, savedVehicles = Options.get, Select.pins, Route.legs, Route.plan, Memory.vehicles
    local labels = true
    Options.get = function(id)
        if id == "layerSaved" then return true elseif id == "labels" then return labels elseif id == "pins" then return 50 end
        return false
    end
    Select.pins, Route.legs, Route.plan, Memory.vehicles = {}, {}, nil, {}
    local colours = { "white", "yellow", "green", "blue", "red", "no such colour" }
    local list = {}
    for i = 1, 1500 do
        list[i] = { id = i, name = "P" .. i, x = rand(12000) - 2000, y = rand(12000) - 2000, z = (i % 17 == 0) and 1 or 0,
            icon = (i % 3 == 0) and "map_star" or "map_house", color = colours[1 + i % #colours],
            hidden = (i % 29 == 0) or nil, folder = (i % 31 == 0) and "away" or nil }
    end
    Places.list, Places.hiddenFolders = list, { away = true }
    local byId = {}
    for _, c in ipairs(Places.colors) do byId[c.id] = byId[c.id] or c end
    local shownAll = 0
    local views = { { 3000, 3000, 0.62 }, { 0, 0, 2.0 }, { -1500, 8000, 1.1 }, { 4000, 4000, 0.04 }, { 9500, -1900, 0.7 }, { 3000, 3000, 0.45 } }
    for _, v in ipairs(views) do
        for _, withLabels in ipairs({ true, false }) do
            labels = withLabels
            local log = {}
            local map = fakeMap(v[1], v[2], v[3], log)
            MapLayer.draw(map)
            -- Every place, in the list's order, as the full scan before did it.
            local want, wantHits = {}, {}
            for _, place in ipairs(list) do
                if not place.hidden and not (place.folder and Places.hiddenFolders[place.folder]) then
                    local x, y = map.mapAPI:worldToUIX(place.x, place.y), map.mapAPI:worldToUIY(place.x, place.y)
                    if not (x < -22 or y < -22 or x > 800 + 22 or y > 600 + 22) then
                        local floor = Words.floor(place.z)
                        local label = floor and (place.name .. "  (" .. floor .. ")") or place.name
                        expectPlace(want, place, x, y, byId[place.color] or Places.colors[1], (v[3] > 0.5 and withLabels) and label or nil)
                        wantHits[#wantHits + 1] = place
                    end
                end
            end
            eq(#log, #want, "calls at " .. table.concat(v, ","))
            -- The map projects by its own three points (projector), the scan here by the engine's call: the same to the last
            -- few digits, so numbers are compared to a millionth of a pixel.
            for i = 1, #want do
                local got, wanted = {}, {}
                for w in string.gmatch(log[i], "%S+") do got[#got + 1] = w end
                for w in string.gmatch(want[i], "%S+") do wanted[#wanted + 1] = w end
                eq(#got, #wanted, "call " .. i)
                for k = 1, #wanted do
                    local a, b = tonumber(got[k]), tonumber(wanted[k])
                    if a and b then T.near(a, b, 1e-6, "call " .. i .. " value " .. k) else eq(got[k], wanted[k], "call " .. i .. " at " .. table.concat(v, ",")) end
                end
            end
            eq(#MapLayer.hits, #wantHits, "places that can be pointed at")
            for i, place in ipairs(wantHits) do
                -- At the middle of its pin: the last place drawn whose pin covers that point (this one, or one after it).
                local x, y = map.mapAPI:worldToUIX(place.x, place.y), map.mapAPI:worldToUIY(place.x, place.y)
                local top = nil
                for _, other in ipairs(wantHits) do
                    local ox, oy = map.mapAPI:worldToUIX(other.x, other.y), map.mapAPI:worldToUIY(other.x, other.y)
                    if x >= ox - 11 - 1e-6 and x <= ox + 11 + 1e-6 and y >= oy - 11 - 1e-6 and y <= oy + 11 + 1e-6 then top = other end
                end
                local target = MapLayer.hitTest(x, y)
                eq(target ~= nil and target.kind, "saved")
                eq(target.ref, top, "the place named at pin " .. i)
            end
            shownAll = shownAll + #wantHits
        end
    end
    eq(shownAll > 500, true, "places were on show to compare: " .. shownAll)
    -- A pin just past each corner of the panel is still partly on it (drawn while any of it is): its place lies outside the
    -- box the corners make in the world, by up to a pin's size.
    labels = false
    for _, scale in ipairs({ 0.05, 0.6, 3 }) do
        local probe = fakeMap(3000, 3000, scale, {})
        local corners = {}
        for _, c in ipairs({ { -21, -21 }, { 821, -21 }, { -21, 621 }, { 821, 621 }, { -21, 300 }, { 400, 621 } }) do
            corners[#corners + 1] = { id = #corners + 1, name = "C" .. #corners, x = probe.mapAPI:uiToWorldX(c[1], c[2]), y = probe.mapAPI:uiToWorldY(c[1], c[2]), z = 0, icon = "map_star", color = "red" }
        end
        Places.list = corners
        local log = {}
        MapLayer.draw(fakeMap(3000, 3000, scale, log))
        eq(#MapLayer.hits, #corners, "every pin across an edge at scale " .. scale)
    end
    -- The last one drawn at a spot is the one named there, as before.
    local log = {}
    Places.list = { { id = 1, name = "Under", x = 100, y = 100, z = 0, icon = "map_star", color = "red" }, { id = 2, name = "Over", x = 100, y = 100, z = 0, icon = "map_star", color = "red" } }
    local map = fakeMap(100, 100, 1, log)
    MapLayer.draw(map)
    local t = MapLayer.hitTest(400, 300)
    eq(t.name, "Over") eq(t.ref, Places.list[2]) eq(t.x, 100) eq(t.icon, "map_star")
    eq(MapLayer.hitTest(400, 300), t, "made once for the frame")
    -- Renamed after it was drawn and before the pointer reached it: named as it was drawn, until the next frame.
    Places.list[2].name = "Renamed"
    eq(MapLayer.hitTest(400, 300).name, "Over", "the name on the pin")
    MapLayer.draw(fakeMap(100, 100, 1, {}))
    eq(MapLayer.hitTest(400, 300).name, "Renamed", "and the new one once drawn again")
    -- A place added, removed, or the list replaced: drawn from then on (the squares are made again).
    Places.list[3] = { id = 3, name = "Added", x = 5000, y = 5000, z = 0, icon = "map_star", color = "red" }
    log = {}
    MapLayer.draw(fakeMap(5000, 5000, 1, log))
    eq(MapLayer.hitTest(400, 300).name, "Added")
    table.remove(Places.list, 3)
    Places.list[3] = { id = 4, name = "Replaced", x = 5000, y = 5000, z = 0, icon = "map_star", color = "red" }
    MapLayer.draw(fakeMap(5000, 5000, 1, {}))
    eq(MapLayer.hitTest(400, 300).name, "Replaced", "same length, another last place")
    Places.list = { { id = 9, name = "New list", x = 5000, y = 5000, z = 0, icon = "map_star", color = "red" } }
    MapLayer.draw(fakeMap(5000, 5000, 1, {}))
    eq(MapLayer.hitTest(400, 300).name, "New list")
    -- A place moved (Places.change of its x and y) is drawn where it is now, far from where it was.
    Places.change(Places.list[1], "x", 9000, true)
    Places.change(Places.list[1], "y", 9000, true)
    MapLayer.draw(fakeMap(9000, 9000, 1, {}))
    eq(MapLayer.hitTest(400, 300) and MapLayer.hitTest(400, 300).name, "New list", "found where it was moved to")
    MapLayer.draw(fakeMap(5000, 5000, 1, {}))
    eq(MapLayer.hitTest(400, 300), nil, "and not where it was")
    -- Many places in one square, half of them in a hidden folder: drawn without a sort (the game's table.sort is a
    -- quicksort on the first element, n squared steps on a list already in order).
    local cluster = {}
    for i = 1, 1000 do cluster[i] = { id = i, name = "K" .. i, x = 6000 + i % 50, y = 6000 + math.floor(i / 50), z = 0, icon = "map_star", color = "red", folder = (i % 2 == 0) and "away" or nil } end
    Places.list = cluster
    local sorts, realSort = 0, table.sort
    table.sort = function(...) sorts = sorts + 1 return realSort(...) end
    MapLayer.draw(fakeMap(6025, 6010, 1, {}))
    table.sort = realSort
    eq(sorts, 0, "no sort while drawing")
    eq(#MapLayer.hits, 500, "the 500 not hidden, all on show")
    Options.get, Select.pins, Route.legs, Route.plan, Memory.vehicles = savedGet, savedPins, savedLegs, savedPlan, savedVehicles
end)

test("a leg made again from part of the old one (its way in, after a road is shut) is drawn as it is now, not as it was", function()
    local Roads = require "SecondNature/Map/Roads"
    local savedEnv = Route.env
    Route.env = { position = function() return 100, 10 end, driving = function() return true end }
    T.town2()
    Route.clear() Route.resetUndo()
    -- The way the route specs set it up (trip_navigate): Goal on Back St by way of Main St; then B St is shut and only the
    -- way in is worked out again, from the end of Main St.
    Route.goTo({ name = "Goal", x = 200, y = 0 }) Route.addStop({ name = "Later", x = 100, y = 10 }, "last")
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E")
    local old = Route.legs[1]
    -- What the map had worked out for it: every stretch known, and the box of its points.
    old.runs, old.runsAll, old.runsAt, old.runsDone, old.mapBox = { { known = true, pts = old.pts, lod = {} } }, false, 0, true, { 0, 0, 1, 1 }
    Route.plan.avoid[1] = Roads.keyOf(Roads.at(300, 50, 10))
    local ok, info = Route.recalculateApproach(Route.plan.stops[1])
    eq(ok, true) eq(info.whole, false, "part of the old leg was kept")
    local leg = Route.legs[1]
    eq(leg ~= old, true, "a new leg")
    eq(leg.runs, nil, "the old stretches are not this leg's") eq(leg.runsDone, nil) eq(leg.mapBox, nil, "nor the old box")
    Route.clear() Route.resetUndo()
    Route.env = savedEnv
end)

test("a leg made again from part of the old one (the way to a chosen road, after a road is shut) is drawn as it is now", function()
    local Roads = require "SecondNature/Map/Roads"
    local savedEnv = Route.env
    Route.env = { position = function() return 50, 100 end, driving = function() return true end }
    T.town2()
    Route.clear() Route.resetUndo()
    -- As trip_navigate sets it up: Main St east then Back St west to the goal; B St shut; only the way to Back St again.
    Route.goTo({ name = "Goal", x = 98, y = 0 }) Route.addStop({ name = "Later", x = 300, y = 10 }, "last")
    local goal = Route.plan.stops[1]
    local main, back, b = Roads.at(200, 100, 10), Roads.at(200, 0, 10), Roads.at(300, 50, 10)
    Route.chooseRoad(main, "use", "E", nil, goal) Route.chooseRoad(back, "use", "W", nil, goal)
    local old = Route.legs[1]
    old.runs, old.runsAll, old.runsAt, old.runsDone, old.mapBox = { { known = true, pts = old.pts, lod = {} } }, false, 0, true, { 0, 0, 1, 1 }
    Route.plan.avoid[1] = Roads.keyOf(b)
    local ok, info = Route.recalculateRoadApproach(back)
    eq(ok, true) eq(info.whole, false, "the road and what follows it were kept")
    local leg = Route.legs[1]
    eq(leg ~= old, true)
    eq(leg.runs, nil, "the old stretches are not this leg's") eq(leg.runsDone, nil) eq(leg.mapBox, nil)
    Route.clear() Route.resetUndo()
    Route.env = savedEnv
end)

test("the map's Forget has every leg worked out again, a wholly discovered one too", function()
    local savedGet, savedKnown, savedPos, savedLegs, savedClock = Options.get, Game.known, Game.position, Route.legs, getTimestampMs
    Options.get = function(id) if id == "unexplored" then return false end return savedGet(id) end
    Game.position = function() return 0, 0, 0 end
    local clock = 5000
    getTimestampMs = function() return clock end
    local asked, known = 0, true
    Game.known = function() asked = asked + 1 return known end
    -- 200 tiles in pieces of 40: 6 points asked about (worked out by hand).
    local leg = { pts = { 0, 0, 200, 0 }, stop = { x = 200, y = 0 }, startGap = 0, endGap = 0 }
    Route.legs = { leg }
    local map = { width = 400, height = 400, javaObject = { DrawLine = function() end, DrawTextureScaledColor = function() end } }
    local function to(x, y) return x + 50, y + 50 end
    MapLayer.drawRoute(map, to, 1, false, "v")
    eq(asked, 6) eq(leg.runsDone, true, "all of it discovered")
    clock = clock + 600000
    MapLayer.drawRoute(map, to, 1, false, "v")
    eq(asked, 6, "a leg wholly discovered is not asked about again")
    -- Forget: nothing is known now.
    known = false
    local rev = MapLayer.runsRev
    MapLayer.forgetKnown()
    MapLayer.drawRoute(map, to, 1, false, "v")
    eq(asked, 12, "asked again after the Forget") eq(leg.runsDone, false) eq(leg.runs[1].known, false, "drawn as undiscovered")
    eq(MapLayer.runsRev > rev, true, "nothing drawn before is replayed")
    Options.get, Game.known, Game.position, Route.legs, getTimestampMs = savedGet, savedKnown, savedPos, savedLegs, savedClock
end)

test("what the map worked out for a leg holds for its points only: a leg given other points is worked out again", function()
    local savedGet, savedKnown, savedPos, savedLegs, savedClock = Options.get, Game.known, Game.position, Route.legs, getTimestampMs
    Options.get = function(id) if id == "unexplored" then return false end return savedGet(id) end
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    local asked = 0
    Game.known = function() asked = asked + 1 return true end
    local leg = { pts = { 0, 0, 200, 0 }, stop = { x = 200, y = 0 }, startGap = 0, endGap = 0 }
    Route.legs = { leg }
    local map = { width = 400, height = 400, javaObject = { DrawLine = function() end, DrawTextureScaledColor = function() end } }
    local function to(x, y) return x + 50, y + 50 end
    MapLayer.drawRoute(map, to, 1, false, "v")
    eq(asked, 6) eq(leg.runsDone, true)
    -- A copy of the leg (as a job that keeps part of the old one makes) with other points, its caches carried over.
    local copy = {}
    for k, v in pairs(leg) do copy[k] = v end
    copy.pts = { 0, 0, 0, 120 }
    Route.legs = { copy }
    MapLayer.drawRoute(map, to, 1, false, "w")
    -- 120 tiles in pieces of 40: the start and 3 points (worked out by hand).
    eq(asked, 10, "asked about its own points") eq(copy.runs[1].pts[#copy.runs[1].pts], 120, "and drawn along them")
    eq(copy.mapBox[4], 120, "its box is of its own points")
    Options.get, Game.known, Game.position, Route.legs, getTimestampMs = savedGet, savedKnown, savedPos, savedLegs, savedClock
end)

-- The dock and the trip strip ------------------------------------------------------------------------------------------------
test("the dock is laid out again when, and only when, something it is laid out by changes", function()
    local keyUI = { visible = true, bottom = 200 }
    function keyUI:isVisible() return self.visible end
    function keyUI:getBottom() return self.bottom end
    -- The real panel (its children made as the game makes them), on a map of 1200 by 800 with its legend.
    local d = Dock:new({ width = 1200, height = 800, keyUI = keyUI })
    d:createChildren()
    d.buttonCount = 0 -- (the contents are made by Dock:rebuild: none here)
    local function rows(height) d.list:setRows({ { kind = "gap", height = height } }) end
    -- A list of 300 high: the gap and the list's padding above and below.
    local pad = Theme.metrics().pad
    rows(300 - 2 * pad)
    local laid = 0
    local real = Dock.layout
    d.layout = function(self) laid = laid + 1 return real(self) end
    d:layoutIfChanged()
    eq(laid, 1, "the first time")
    local where = { d.x, d.y, d.width, d.height }
    for _ = 1, 5 do d:layoutIfChanged() end
    eq(laid, 1, "nothing changed: not again")
    eq(table.concat({ d.x, d.y, d.width, d.height }, ","), table.concat(where, ","))
    local changes = {
        function() d.map.width = 1000 end, function() d.map.height = 700 end, function() Theme.version = Theme.version + 1 end,
        function() d.list.contentHeight = 360 end, function() keyUI.bottom = 260 end, function() keyUI.visible = false end,
        function() d.buttons[1].title = "Go" d.buttonCount = 1 end,
    }
    for i, change in ipairs(changes) do
        change()
        d:layoutIfChanged()
        eq(laid, 1 + i, "after change " .. i)
        d:layoutIfChanged()
        eq(laid, 1 + i, "and not again " .. i)
    end
    -- Worked out by hand for the last state, from Dock:layout's rules and the metrics of the 12 px lines (the padding is 0.6 of
    -- a line, 7; a button is a line and 8, 20): the map 1000 by 700, so 340 wide (0.34 of it, under 400); the head is the tab
    -- strip (a line and 10, 22, and 2 above it) + medium and small lines (12 + 12) + two paddings (14) + 2 = 64; the foot with
    -- a button is the button (20) + two paddings = 34; no legend, so 60 above; room 700 - 60 - 10 = 630, held to 0.55 of
    -- the map (385); the rows (360, the last state of the list) + 64 + 34 = 458, more than 385: 385 tall, at y 700 - 385 - 10 = 305.
    eq(pad, 7) eq(d.width, 340, "width") eq(d.x, 10) T.near(d.height, 385, 1e-9, "height") T.near(d.y, 305, 1e-9, "at the bottom")
    eq(d.head, 64, "the head")
    eq(d.buttons[1].x, 7, "the button after a padding") eq(d.buttons[1].width, 84, "at least 84 wide") T.near(d.buttons[1].y, 385 - 7 - 20, 1e-9)
end)

test("the trip strip works out what it says once for each view of the trip, and again for another view or text size", function()
    local savedLines, savedView, savedImperial = Navigate.lines, Trip.view, Game.imperial
    local asked = 0
    Navigate.lines = function(view) asked = asked + 1 return "Turn left in " .. view.n, "to A" end
    -- The strip's frame (one for each local player) and its character, in a vehicle when `inCar` is set.
    local frame = { num = 0 }
    local inCar
    local character = { getVehicle = function() return inCar end, getPlayerNum = function() return 0 end, isLocalPlayer = function() return true end }
    local function said(view)
        Trip.view = view
        local width, height = Hud.def.size(frame, character)
        return frame.tripSaid, width, height
    end
    local view = { n = 1, total = 100 }
    local kept, width, height = said(view)
    eq(kept.main, "Turn left in 1") eq(kept.sub, "to A") eq(kept.warn, nil)
    -- Worked out by hand: "Turn left in 1" is 14 characters, 140 px in the medium font; + 72 is 212; at least 260.
    eq(kept.w, 260) eq(kept.h, Theme.metrics().mediumH + Theme.metrics().smallH + 14) eq(width, 260) eq(height, kept.h)
    for _ = 1, 20 do said(view) end
    eq(asked, 1, "the same view: worked out once")
    eq(said({ n = 2, total = 90 }).main, "Turn left in 2") eq(asked, 2, "a new view")
    Theme.version = Theme.version + 1
    said(frame.tripSaid.view)
    eq(asked, 3, "another text size")
    -- In a vehicle short of fuel: the warning; out of it, with the same view, gone at once (and the strip one line shorter).
    local Vehicles, Fuel = require "SecondNature/Map/Vehicles", require "SecondNature/Map/Fuel"
    local savedAssess, savedHud = Vehicles.assess, Fuel.hud
    inCar = {}
    Vehicles.assess = function(body) return body.character:getVehicle() and { short = true } or nil end
    Fuel.hud = function(a) return a.short and "fuel short" or nil end
    local same = { n = 3, total = 50 }
    local m = Theme.metrics()
    eq(said(same).warn, "fuel short") eq(said(same).h, m.mediumH + m.smallH * 2 + 14)
    inCar = nil
    eq(said(same).warn, nil, "out of the vehicle") eq(said(same).h, m.mediumH + m.smallH + 14)
    -- Another unit of distance, with the same view: the words again at once.
    local before = asked
    Game.imperial = function() return true end
    said(same)
    eq(asked, before + 1, "worked out again for the units")
    Game.imperial = savedImperial
    Vehicles.assess, Fuel.hud = savedAssess, savedHud
    local long = { n = string.rep("x", 40), total = 1 }
    -- 13 + 40 characters at 10 px, + 72: 602, kept under half the 1920 px screen (960).
    eq(said(long).w, 602)
    Navigate.lines, Trip.view = savedLines, savedView
end)

T.finish()
