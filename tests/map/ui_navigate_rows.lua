-- The Navigate view and the Memory view's journal rows. Expected values are worked out by hand from the request or from the game's
-- own rules, never from the code under test. The views are the module's own over the core's UI doubles; a question the module asks
-- is the core's dialog in the UI manager, answered with the keys (Return is yes, Escape is no); what the player is told above their
-- head is what the game's halo text is given; the words are the keys with their arguments ("turnIn(a,b)") unless a test reads the
-- mod's English (plain Lua only: the game's Lua has no files).
--   lua5.1 tests/map/ui_navigate_rows.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

T.quietLog()
T.installGame({})
local D = T.ui()

-- The player: stands where the test says (px, py), in no vehicle unless a test puts one under them.
local px, py, now, driving, vehicle = 0, 0, 0, true, nil
local player = T.localPlayer({ getX = function() return px end, getY = function() return py end, getVehicle = function() return vehicle end })
WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }
getClimateManager = function() return nil end
getGameTime = function() return { getWorldAgeHours = function() return 100 end } end

local Roads = require "SecondNature/Map/Roads"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Sightings = require "SecondNature/Map/Sightings"
local Options = require "SecondNature/Map/Options"
local Journal = require "SecondNature/Map/Journal"
local Theme = require "SecondNature/Core/UI/Theme"
local Kit = require "SecondNature/Core/UI/Kit"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local Navigate = require "SecondNature/Map/UI/Navigate"
local Actions = require "SecondNature/Map/UI/Actions"
local Dock = require "SecondNature/Map/UI/Dock"
Actions.install()
local town2 = T.town2

-- The game's own Route.env and Trip.env are the ones Game puts in; these stand for what the tests move by hand.
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
local function ring(startX, startY)
    town2() px, py, now, driving = startX, startY, 0, true
    Route.clear() Route.resetUndo()
end
local function normal(text) return (string.gsub(text, "%s+", " ")) end

-- The question on the screen, if any: the dialog on top of the UI manager, its text as one line. Answered with the keys.
local function asking()
    local top = D.ui[#D.ui]
    local box = top and top.lua
    if not (box and box.lines and box.buttons) then return nil end
    return normal(table.concat(box.lines, " ")), box
end
local function answer(yes)
    D.key(yes and Keyboard.KEY_RETURN or Keyboard.KEY_ESCAPE)
end
local function reset()
    D.reset_all()
    D.told, D.toldBad = {}, {}
    T.keyWords()
    Route.clear() Route.resetUndo()
end
local function last(list) return list[#list] end

-- The Navigate view (UX-03) -----------------------------------------------------------------------------------------------
test("Navigate shows the next maneuver, the street, the stops with both time meanings, and being off the route, from the one route and trip", function()
    reset()
    -- The vehicle has held a steady 36 km/h (10 tiles a second) over the last looks, and is then left (no fuel to say here).
    vehicle = { getCurrentSpeedKmHour = function() return 36 end }
    for _ = 1, 16 do Game.sampleSpeed(player, 0) end
    vehicle = nil
    eq(Game.steadySpeed(), 10)
    town2() px, py, now, driving = 100, 60, 0, true
    Route.clear() Route.resetUndo()
    local pace = Route.pace.drive Route.pace.drive = 11
    Route.goTo({ name = "One", x = 300, y = 60 }) Route.addStop({ name = "Two", x = 10, y = 100 }, "last")
    Route.setRule(Route.plan.stops[1], "dwell", 10)
    Route.start()
    now = 1000 px, py = 100, 80 Trip.update(px, py, 0)
    local v = Navigate.view(nil, nil)
    -- The maneuver and where it leads, from the same view the strip above the hotbar shows.
    local main, sub = Navigate.lines(Trip.view)
    eq(v.title, main) eq(v.sub, sub) eq(v.navigate, true)
    eq(string.find(v.title, "turnIn", 1, true) ~= nil, true, "the next turn is the first thing said")
    eq(v.rows[1].title, "navOn(A St)", "the street the player is on")
    -- Every stop still to go, nearest first, with how far and how long, each meaning of the time. The distance and the time are the
    -- first line of a stop row (the light, when it is said, is a second one).
    local function said(row) return row.sub or row.lines[1] end
    local stops = {}
    for _, row in ipairs(v.rows) do if row.number then stops[#stops + 1] = row end end
    eq(#stops, 2) eq(stops[1].title, "One") eq(stops[2].title, "Two")
    eq(string.find(said(stops[1]), "etaExpected", 1, true) ~= nil, true, "the expected time")
    eq(string.find(said(stops[1]), "etaSteady", 1, true) ~= nil, true, "the time at the steady speed")
    eq(string.find(said(stops[1]), "etaDwell", 1, true), nil, "no stay before the first")
    eq(string.find(said(stops[2]), "etaDwell(600 s", 1, true) ~= nil or string.find(said(stops[2]), "etaDwell(10 min", 1, true) ~= nil, true, "ten minutes at the first stop, apart")
    -- The distance to the first stop is what is left of its leg: the view's, not the leg's whole length (the player has gone 20 tiles of
    -- it: 20 tiles are 20 m at the game's 1 tile to 1 m, and a distance is said to the nearest 10 m).
    local left = Trip.view.remaining
    assert(left < Route.legs[1].length - 15, "the trip has moved along the leg: " .. left .. " of " .. Route.legs[1].length)
    eq(string.find(said(stops[1]), "^" .. Game.distance(left)) ~= nil, true, said(stops[1]))
    eq(string.find(said(stops[1]), "^" .. Game.distance(Route.legs[1].length)), nil, "not the whole leg")
    -- Off the route: said, with how far.
    px, py = 180, 50 now = 1500 Trip.update(px, py, 0)
    v = Navigate.view(nil, nil)
    eq(Trip.view.off, true)
    local offSaid = false
    for _, row in ipairs(v.rows) do if row.title and string.find(row.title, "navOff(", 1, true) then offSaid = true end end
    eq(offSaid, true, "off the route is a row of its own")
    -- Paused: the same route, said as not followed; the stops are still listed.
    Route.pause() Trip.update(px, py, 0)
    v = Navigate.view(nil, nil)
    eq(v.title, "navNotFollowing()") eq(#Route.etas(nil, nil), 2)
    local n = 0
    for _, row in ipairs(v.rows) do if row.number then n = n + 1 end end
    eq(n, 2)
    Route.pace.drive = pace
    Route.clear() Route.resetUndo()
end)

-- Row edits through the menus (NAV-15) --------------------------------------------------------------------------------------------
test("an edit that moves nothing applies at once; one that moves the road or the order is asked about first, and can be refused", function()
    reset()
    town2() px, py, now, driving = 100, 10, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
    local one, two = Route.plan.stops[1], Route.plan.stops[2]
    local undos = #Route.undo
    -- A lock moves nothing: applied, no question, one undo.
    Actions.edit("lock", function() return Route.setRule(one, "locked", true) end)
    eq(asking(), nil) eq(Route.plan.stops[1].locked, true) eq(#Route.undo, undos + 1)
    Route.undoLast() eq(Route.plan.stops[1].locked, nil)
    -- Removing a stop moves the road: asked, with before and after; nothing changes until yes.
    Actions.edit("remove Two", function() return Route.removeStop(two) end)
    local text = asking()
    assert(text, "asked") eq(#Route.plan.stops, 2, "not yet")
    eq(string.find(text, "editAsk(", 1, true) ~= nil, true, text) eq(string.find(text, "remove Two", 1, true) ~= nil, true, text)
    -- 220 tiles to One, 300 to Two: the route would be 220 instead of 300.
    eq(string.find(text, "220 m,300 m", 1, true) ~= nil, true, text)
    answer(true)
    eq(asking(), nil, "the question is gone")
    eq(#Route.plan.stops, 1) eq(#Route.undo, undos + 1)
    Route.undoLast() eq(#Route.plan.stops, 2, "one undo")
    -- Asked and refused (Escape): the route is as it was.
    Actions.edit("remove Two", function() return Route.removeStop(Route.plan.stops[2]) end)
    assert(asking(), "asked again") answer(false)
    eq(asking(), nil) eq(#Route.plan.stops, 2)
    -- Said when what was asked is refused by the order rules.
    Route.setRule(Route.plan.stops[2], "after", Route.plan.stops[1].id)
    local refused = Actions.edit("move", function() return Route.moveStop(Route.plan.stops[2], 1) end)
    eq(refused, false) eq(last(D.told), "stopOrderRule()") eq(last(D.toldBad), "stopOrderRule()", "as a warning")
    -- A stale answer is refused: the route changed after the question was asked.
    Actions.edit("remove One", function() return Route.removeStop(Route.plan.stops[1]) end)
    assert(asking(), "asked")
    Route.setReturn(true)
    answer(true)
    eq(last(D.told), "previewStale()") eq(#Route.plan.stops, 3, "nothing applied over the newer route")
    Route.clear() Route.resetUndo()
end)

test("the road menu offers a part of a stretch from two clicks, and the best leg for the road, each shown before it applies", function()
    reset()
    town2() px, py, now, driving = 130, 100, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 90 })
    local road
    for _, a in ipairs(Actions.map) do if a.id == "road" then road = a end end
    local edge = Roads.at(200, 100, 10)
    local function rows(x, y)
        local out = {}
        for _, r in ipairs(road.children({ road = edge, x = x, y = y })) do out[r.id] = r end
        return out
    end
    local first = rows(150, 100)
    eq(first.partEnd.when and first.partEnd.when(), false, "no end before a start")
    first.partStart.run()
    eq(last(D.told), "partStarted()") eq(Actions.partFrom ~= nil, true)
    local second = rows(250, 100)
    eq(second.partEnd.when(), true) eq(second.partEither.when(), true)
    -- Another stretch's menu does not offer the end of this one's part.
    local other = {}
    for _, r in ipairs(road.children({ road = Roads.at(100, 50, 10), x = 100, y = 50 })) do other[r.id] = r end
    eq(other.partEnd.when(), false)
    second.partEnd.run()
    assert(asking(), "a part moves the road, so it is shown first") eq(#Route.plan.vias, 0)
    answer(true)
    eq(Route.plan.vias[1].part.x1, 150) eq(Route.plan.vias[1].part.x2, 250) eq(Route.plan.vias[1].heading, "E")
    eq(Actions.partFrom, nil, "the first point is used up")
    -- The menu now says it is a part, and the whole-stretch choices are not ticked.
    local now2 = rows(200, 100)
    eq(now2.partNow.when(), true) eq(now2.use.checked(), false)
    -- Best remaining route via the stretch: asks for the question with what was tried.
    now2.best.children()[1].run()
    local text = asking()
    assert(text, "the best leg is shown before it applies")
    eq(string.find(text, "bestViaAskOne(", 1, true) ~= nil, true, text)
    eq(string.find(text, "bestViaKept", 1, true) ~= nil, true, "the order is kept, said")
    answer(false)
    Route.clear() Route.resetUndo()
end)

test("only zombies in sight are noted: not the player, the dead, another floor or other creatures; nothing while paused or switched off", function()
    reset()
    local savedInstance, savedPaused = instanceof, isGamePaused
    local paused = false
    instanceof = function(o, name) return o.kind == name end
    isGamePaused = function() return paused end
    local ok, why = pcall(function()
        Sightings.reset()
        local function creature(kind, x, y, z, flags)
            flags = flags or {}
            return { kind = kind, getX = function() return x end, getY = function() return y end, getZ = function() return z end,
                isDead = function() return flags.dead or false end, isFakeDead = function() return flags.fake or false end }
        end
        local list = { creature("IsoPlayer", 105, 105, 0), creature("IsoZombie", 100, 100, 0), creature("IsoZombie", 101, 100, 0, { dead = true }),
            creature("IsoZombie", 102, 100, 0, { fake = true }), creature("IsoZombie", 103, 100, 1.2), creature("IsoSurvivor", 104, 100, 0),
            creature("IsoZombie", 130, 100, 0.4) }
        local spotted = function() return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end
        player.getSpottedList = spotted
        local body = require("SecondNature/Core/Body/Body").of(player)
        Game.sight(body)
        -- Two zombies count: one at (100,100) in the square 3,3, one at (130,100) in the same square: x 96 to 127 is 3, 130 is 4.
        eq(Sightings.count, 2) eq(Sightings.cells[3 * 100000 + 3].n, 1) eq(Sightings.cells[4 * 100000 + 3].n, 1)
        -- Nothing in sight, or nothing asked of a player with no list: nothing noted, no error.
        Sightings.reset()
        list = { creature("IsoPlayer", 105, 105, 0) }
        Game.sight(body) eq(Sightings.count, 0)
        player.getSpottedList = function() return { size = function() return 0 end, get = function() return nil end } end
        Game.sight(body) eq(Sightings.count, 0)
        -- Paused: the list is last frame's, not noted. Switched off: not noted.
        list = { creature("IsoZombie", 100, 100, 0) }
        player.getSpottedList = spotted
        paused = true Game.sight(body) eq(Sightings.count, 0)
        paused = false
        eq(Options.set("sightings", false, "session"), true) Game.sight(body) eq(Sightings.count, 0)
        Options.unsetSession("sightings") Game.sight(body) eq(Sightings.count, 1)
    end)
    Options.unsetSession("sightings")
    instanceof, isGamePaused = savedInstance, savedPaused
    player.getSpottedList = nil
    Sightings.reset()
    if not ok then error(why, 0) end
end)

test("the route says what a quiet route goes by: both layers, the sightings, or nothing", function()
    reset()
    town2() px, py, now, driving = 100, 60, 0, true
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 60 })
    eq(Navigate.riskRow(), nil, "not a quiet route: nothing to say")
    Route.setObjective("quiet")
    Sightings.reset()
    -- Each state has a title and a short tag on the row, and the full sentence behind them as the row's explanation.
    local none = Navigate.riskRow()
    eq(none.title, "quietNoSightings()") eq(none.sub, "quietNoSightingsTag()") eq(none.explain[1], "quietNoSightingsHelp()")
    Sightings.see({ 100, 100, 101, 100 }, 90)
    local row = Navigate.riskRow()
    eq(row.title, "quietSightingsOne(1)") eq(row.sub, "quietSightingsTag(10 h 00 min)") eq(row.explain[1], "quietSightingsHelp(10 h 00 min)")
    Options.set("riskMap", false, "session")
    row = Navigate.riskRow()
    eq(row.title, "quietSightingsOnlyOne(1)") eq(row.sub, "quietSightingsTag(10 h 00 min)")
    -- Nothing to go by: with the sightings on but none seen, "not seen lately" is true; with them off it is not what is said.
    Sightings.reset()
    row = Navigate.riskRow()
    eq(row.title, "quietNone()") eq(row.sub, "quietNoneTag()") eq(row.explain[1], "quietNoneHelp()", "sightings on, none seen")
    Options.set("sightings", false, "session")
    row = Navigate.riskRow()
    eq(row.title, "quietNone()") eq(row.sub, "quietNoneTag()") eq(row.explain[1], "quietNoneOffHelp()", "sightings off")
    Options.unsetSession("riskMap")
    row = Navigate.riskRow()
    eq(row.title, "quietMapOnly()") eq(row.sub, "quietMapOnlyTag()") eq(row.explain[1], "quietMapOnlyHelp()")
    Options.unsetSession("riskMap") Options.unsetSession("sightings")
    Sightings.reset()
    Route.setObjective("fast")
    Route.clear() Route.resetUndo()
end)

test("the road menu offers the way to a chosen road only on that road, and says what was kept", function()
    reset()
    ring(50, 100)
    Route.goTo({ name = "Goal", x = 98, y = 0 })
    local goal = Route.plan.stops[1]
    local main, back, b = Roads.at(200, 100, 10), Roads.at(200, 0, 10), Roads.at(300, 50, 10)
    Route.chooseRoad(main, "use", "E", nil, goal) Route.chooseRoad(back, "use", "W", nil, goal)
    local road
    for _, a in ipairs(Actions.map) do if a.id == "road" then road = a end end
    local function row(edge)
        for _, r in ipairs(road.children({ road = edge, x = 200, y = 50 })) do if r.id == "wayIn" then return r end end
    end
    eq(row(main).when(), true, "a chosen road") eq(row(back).when(), true)
    local offered, reason = row(b).when()
    eq(offered, false, "a road with no choice on it") eq(reason, "no road chosen here")
    -- Run on the second road: the way to it is worked out, and what was kept is said once it is.
    Route.plan.avoid[1] = Roads.keyOf(b)
    eq(row(back).run(), "way to the road")
    eq(last(D.told), "entryKept(Back St)")
    -- Nothing to work out on a road that starts where the one before it ends: false, nothing said or remembered.
    Route.plan.avoid = {}
    Route.dropRoad(Roads.keyOf(back))
    Route.chooseRoad(b, "use", "N", nil, goal)
    local undos, said = #Route.undo, #D.told
    eq(row(b).when(), false) eq(row(b).run(), false) eq(#D.told, said) eq(#Route.undo, undos)
    Route.clear() Route.resetUndo()
end)

-- The Memory view's journal rows (Actions.journalRow, laid out by the core's list) ----------------------------------------------
-- Worked out by hand: 120 h is 5 days, 2 h is "2 h", half an hour "just now", 100 h 4 days, 50 h 2 days.
local WANT = {
    ["Kitchen Counter"] = { "3 more, 2 fewer", "some time between 5 days ago and 2 h ago", "includes time with no record of containers or players", "other players not ruled out" },
    ["Fridge"] = { "2 look like they turned into something else by the game's own rules", "some time between 12 days ago and just now",
        "includes time with no record of containers or players" },
    ["Whole world"] = { "not recorded: the world went on while you were away, other players included, or the game ended without saving", "some time between 4 days ago and 2 days ago" },
}
-- The journal as the test keeps it: a gap of the whole world with no record, a counter changed with others unseen, a fridge whose
-- contents turned into something else, in a world 1000 hours old.
local WORLD_NOW = 1000
local function journal()
    Journal.reset()
    Journal.gap({ why = "away", since = 900, at = 950 }, WORLD_NOW, nil)
    Journal.add({ key = "1,1,0:counter:0", x = 1, y = 1, z = 0, name = "Kitchen Counter" },
        { at = 998, since = 880, added = { ["Base.Axe"] = 3 }, removed = { ["Base.Nails"] = 2 }, others = "unseen" }, WORLD_NOW, nil)
    Journal.add({ key = "2,1,0:fridge:0", x = 2, y = 1, z = 0, name = "Fridge" },
        { at = 999.5, since = 700, added = {}, removed = {}, became = { ["Base.Milk>Base.MilkSpoiled"] = 2 } }, WORLD_NOW, nil)
end
local function rowsByTitle(multiplayer)
    local byTitle = {}
    for _, e in ipairs(Journal.recent(15)) do
        -- A gap is of the whole world: its entry has no name.
        byTitle[e.name or "Whole world"] = Actions.journalRow(e, WORLD_NOW, multiplayer)
    end
    return byTitle
end
-- A list of the dock's width with the rows, drawn: every text it draws, in order, and where.
local function drawnIn(width, row)
    D.reset()
    local list = Kit.rows(nil, { id = "map.dock", module = "map", player = 0 })
    list:setWidth(width) list:setHeight(600)
    list:setRows({ row })
    list:prerender()
    return list, D.texts_of(list)
end

-- The sentences as the player reads them (by hand above), laid out by the list at the dock's widths: 398 where the dock is 400 wide,
-- 346 on a smaller screen; at two text sizes (a font 7 and one 10 px a character).
for _, size in ipairs({ 7, 10 }) do
    for _, width in ipairs({ 398, 346 }) do
        test("a journal row's lines are laid out whole, none cut, at the dock's width " .. width .. ", " .. size .. " px a character", function()
            reset()
            D.font(size, 15)
            Theme.forget()
            for title, lines in pairs(WANT) do
                local row = { title = title, lines = lines, icon = "map_lock" }
                local list, texts = drawnIn(width, row)
                -- The title, then every line as laid out, none shortened or cut, all inside the list at the same left edge, in order.
                eq(texts[1].text, title, "the title is whole")
                local drawn = {}
                for k = 2, #texts do
                    drawn[#drawn + 1] = texts[k].text
                    eq(texts[k].x, texts[1].x, "the lines start under the title")
                    assert(texts[k].x + texts[k].w <= width - Theme.metrics().pad, "a line is cut by the list's edge: " .. texts[k].text)
                    assert(not string.find(texts[k].text, "...", 1, true), "a line is cut: " .. texts[k].text)
                end
                eq(normal(table.concat(drawn, " ")), normal(table.concat(lines, " ")), title .. ": every word, in order")
                -- Lines are drawn a font height apart, the row tall enough for all of them.
                for k = 3, #texts do eq(texts[k].y - texts[k - 1].y >= Theme.metrics().smallH, true, "a line height apart") end
                assert(texts[#texts].y + texts[#texts].h <= list.layout[1].y + list.layout[1].h, "inside the row: " .. title)
            end
        end)
    end
end

test("a journal row says, in the mod's English, what changed, when, and what that time cannot rule out", function()
    reset()
    if not T.englishWords() then T.skip("the mod's English is read in plain Lua only") end
    journal()
    local byTitle = rowsByTitle(true)
    for title, lines in pairs(WANT) do
        local row = assert(byTitle[title], title)
        eq(table.concat(row.lines, "|"), table.concat(lines, "|"), title)
    end
    eq(byTitle["Whole world"].title, "Whole world")
    -- In single player the span's note does not speak of players.
    eq(rowsByTitle(false)["Kitchen Counter"].lines[3], "includes time this journal has no record of")
end)

test("a journal row's lines are the sentences of the English file as the journal worked them out, in single player and in multiplayer", function()
    reset()
    journal()
    local multi = rowsByTitle(true)
    local single = rowsByTitle(false)
    -- In keys: what changed, when (from what hours), what the span holds, and what was seen of other players.
    eq(table.concat(multi["Kitchen Counter"].lines, "|"), "journalCounts(3,2)|journalBetween(daysAgo(5),hoursAgo(2))|journalHoldsGapPlayers()|journalOthersUnseen()")
    eq(table.concat(multi["Fridge"].lines, "|"), "journalBecame(2)|journalBetween(daysAgo(12),justNow())|journalHoldsGapPlayers()")
    eq(table.concat(multi["Whole world"].lines, "|"), "journalGapAway()|journalBetween(daysAgo(4),daysAgo(2))")
    -- In single player the span's note does not speak of players.
    eq(single["Kitchen Counter"].lines[3], "journalHoldsGap()")
end)

test("the Memory view the dock shows gives the journal's rows, not one line cut to fit", function()
    reset()
    journal()
    local savedClient, savedTime = isClient, getGameTime
    isClient = function() return true end
    getGameTime = function() return { getWorldAgeHours = function() return WORLD_NOW end } end
    local ok, why = pcall(function()
        local view = Dock.memoryView({ memory = { changed = {}, changedAll = 0, restock = {}, nearest = {}, containers = 2, entered = 1, searched = 1 } })
        local want = rowsByTitle(true)
        local shown = {}
        for _, r in ipairs(view.rows) do if r.title then shown[r.title] = r end end
        for title, row in pairs(want) do
            local r = assert(shown[row.title], title .. " is in the Memory view")
            eq(r.sub, nil, title .. ": no line cut to fit") eq(table.concat(r.lines, "|"), table.concat(row.lines, "|"), title .. " in the Memory view")
        end
    end)
    isClient, getGameTime = savedClient, savedTime
    Journal.reset()
    if not ok then error(why, 0) end
end)

test("a list made before its width is known lays its journal rows out again when given one", function()
    reset()
    D.font(7, 15)
    Theme.forget()
    journal()
    local row = rowsByTitle(true)["Whole world"]
    local list = Kit.rows(nil, { id = "map.dock", module = "map", player = 0 })
    list:setWidth(100) list:setHeight(200)
    list:setRows({ row })
    local narrow = list.layout[1].h
    list:setWidth(398)
    assert(list.layout[1].h < narrow, "fewer lines at the dock's width")
    eq(list.contentHeight, list.layout[1].y + list.layout[1].h + Theme.metrics().pad, "the content is as tall as the row")
    Journal.reset()
end)

-- The maps and strip share the trip's next instruction, including the position within a
-- segment. Read the drawing calls rather than reconstructing the renderer's visibility or LOD.
local MapLayer = require "SecondNature/Map/UI/MapLayer"
local Hud = require "SecondNature/Map/UI/Hud"
local Work = require "SecondNature/Core/Runtime/Work"
local function route()
    reset()
    local stop = { id = 1, x = 300, y = 220, name = "Market" }
    local leg = { pts = { 20, 20, 100, 20, 300, 20, 300, 220 }, roads = {
        { from = 1, to = 3, street = { name = "East" } }, { from = 3, to = 4, street = { name = "South" } } },
        startGap = 0, endGap = 0, length = 480, stop = stop }
    Route.plan = { active = true, stops = { stop }, vias = {}, avoid = {} }
    Route.legs, Trip.view, Trip.playerNum = { leg }, nil, 0
    now, vehicle = 1000, nil
    return leg
end
local function move(x, y, inVehicle)
    px, py, driving = x, y, inVehicle
    return assert(Trip.update(px, py, 0))
end
local function panel(mini, scale)
    local lines, dots
    local function noop() end
    local jo = { DrawTextureScaledAspect = noop, DrawText = noop, DrawTextCentre = noop }
    function jo:DrawLine(_, x, y, u, v, width, r, g, b, a)
        lines[#lines + 1] = { x, y, u, v, width, r, g, b, a }
    end
    function jo:DrawTextureScaledColor(_, x, y, width, h, r, g, b, alpha)
        if width == (mini and 3 or 4) and width == h then dots[#dots + 1] = { x + width / 2, y + h / 2, r, g, b } end
    end
    local api = { getWorldScale = function() return scale end, worldToUIX = function(_, x) return x * scale end,
        worldToUIY = function(_, x, y) return y * scale end, uiToWorldX = function(_, x) return x / scale end,
        uiToWorldY = function(_, x, y) return y / scale end }
    local map = { width = 400, height = 300, javaObject = jo, mapAPI = api, isMouseOverChild = function() return true end }
    return function()
        for _ = 1, 150 do
            lines, dots = {}, {}
            if mini then MapLayer.drawMini(map) else MapLayer.draw(map) end
            Work.endFrame()
            if not MapLayer.preparing then return lines, dots end
            Work.tick(3, 3)
        end
        error("route not ready")
    end
end

test("ahead: both panels clip between long samples and within a simplified piece; a reversal restores the earlier road", function()
    local leg = route()
    local full, mini = panel(false, 1), panel(true, 0.25)
    move(153.25, 21, true)
    local function begins(draw, x, scale)
        local lines = draw()
        assert(#lines > 0, "missing road")
        T.near(lines[1][1], x * scale, 0.001, "the projection rather than the old start")
        T.near(lines[1][2], 20 * scale, 0.001, "on the road rather than beside it")
        for _, l in ipairs(lines) do assert(l[1] >= x * scale - 0.001 and l[3] >= x * scale - 0.001, "travelled section visible") end
    end
    begins(full, 153.25, 1) begins(mini, 153.25, 0.25)
    local shared = leg.runs
    move(153.75, 21, true)
    begins(mini, 153.75, 0.25) begins(full, 153.75, 1)
    move(92, 20, true)
    begins(full, 92, 1)
    eq(leg.runs, shared, "movement didn't invalidate geometry") eq(leg.pts[1], 20)
    Route.plan.active = false
    begins(full, 20, 1)
    Route.plan.active = true
    Trip.playerNum = 1
    begins(full, 20, 1)
    Trip.playerNum = 0
    move(300, 60, true)
    local lines = full()
    for _, l in ipairs(lines) do eq(l[1], 300) assert(l[2] >= 60, "earlier turn still visible") end
    eq(lines[1][2], 60)
end)

test("ahead: the same route changes immediately between walking dots and a solid vehicle line, not stale cached calls", function()
    route()
    local full, mini = panel(false, 1), panel(true, 0.5)
    for _, draw in ipairs({ full, mini }) do
        move(122, 20, false)
        local lines, dots = draw()
        eq(#lines, 0) assert(#dots > 4 and #dots < 60)
        local first = draw == full and 122 or 61
        T.near(dots[1][1], first, 0.001)
        for _, dot in ipairs(dots) do assert(dot[1] >= first - 0.001, "dots behind the survivor") end
        move(122, 20, true)
        lines, dots = draw()
        eq(#dots, 0) assert(#lines > 1)
        T.near(lines[1][1], first, 0.001)
    end
end)

test("ahead: direct and undiscovered directions begin at the survivor without exposing hidden geometry", function()
    local leg = route()
    local full = panel(false, 1)
    local known = Game.known
    Game.known = function() return false end
    move(175, 29, true)
    local lines = full()
    Game.known = known
    assert(#lines >= 2)
    T.near(lines[1][1], 175, 0.001) T.near(lines[1][2], 29, 0.001)
    for _, l in ipairs(lines) do eq(l[5], 3) assert(l[2] >= 29 and l[1] >= 175, "no bend behind the fog") end
    leg = route()
    leg.direct, leg.why, leg.pts, leg.roads = true, "close", { 20, 20, 300, 220 }, {}
    move(129, 92, false)
    lines = full()
    assert(#lines >= 2)
    T.near(lines[1][1], 129, 0.001) T.near(lines[1][2], 92, 0.001)
    eq(lines[1][5], 4)
end)

test("ahead: route menu colors reach both panels and the strip, invalid input is rejected, reset follows the theme", function()
    route()
    local full, mini = panel(false, 1), panel(true, 0.5)
    local function choose(slot, text)
        local ctx = { surface = "navigate", player = 0 }
        for _, item in ipairs(Actions.routeChildren()) do if item.id == "colors" then
            for _, entry in ipairs(item.children(ctx)) do if entry.id == slot then
                entry.run(ctx)
                if text then
                    local _, box = asking()
                    box.entry:setText(text)
                    answer(true)
                end
                return
            end end
        end end
        error("missing color option " .. slot)
    end
    local frame = { num = 0, look = { text = Theme.colors.text, muted = Theme.colors.dim }, DrawTextureAngle = function() end, drawText = function() end,
        drawRect = function(self, x, y, w, h, a, r, g, b) self.cue = { w, r, g, b } end }
    local function cue(x, width, r, g)
        local v = move(x, 20, true)
        eq(v.turnIn, 300 - x)
        local w, h = Hud.def.size(frame, player)
        Hud.def.draw(frame, player, 0, 0, w, h)
        eq(frame.cue[1], width) T.near(frame.cue[2], r, 0.001) T.near(frame.cue[3], g, 0.001)
        for _, draw in ipairs({ full, mini }) do
            local line
            for _, l in ipairs(draw()) do if l[5] == 4 or l[5] == 3 then line = l break end end
            T.near(line[6], r, 0.001) T.near(line[7], g, 0.001)
        end
    end
    move(120, 20, true) full() mini()
    choose("road", "#ff0000") choose("turn", "00FF00")
    cue(120, 14, 1, 0) cue(195, 28, 0.5, 0.5) cue(230, 42, 0, 1)
    choose("turn", "0xFFFF00")
    assert(asking() and asking():find("routeRGBError", 1, true))
    answer(true)
    cue(230, 42, 0, 1)
    choose("defaults")
    cue(230, 42, Theme.colors.warn.r, Theme.colors.warn.g)
    local v = move(230, 20, false)
    eq(Trip.approach(v), 3.5, "only 20 tiles lead on foot")
    eq(Trip.approach(move(280, 20, false)), 1)
    eq(Trip.approach(move(205, 105, true)), nil, "off route")
    eq(Trip.approach({ waiting = true, turn = { kind = "left" }, turnIn = 1 }), nil)
    eq(Trip.approach({ turn = { kind = "straight" }, turnIn = 1 }), nil)
end)

test("ahead: crossing the old road stays on the arm being followed, not the first matching screen point", function()
    local leg = route()
    leg.pts, leg.roads = { 20, 20, 300, 20, 300, 120, 120, 120, 120, 5, 350, 5 }, {}
    leg.stop.x, leg.stop.y, leg.length = 350, 5, 905
    local full = panel(false, 1)
    move(120, 75, true)
    local v = move(120, 20, true)
    eq(v.remaining, 245)
    local lines = full()
    eq(lines[1][1], 120) eq(lines[1][2], 20) eq(lines[1][3], 120)
    assert(lines[1][4] < 20)
    for _, l in ipairs(lines) do assert(l[2] <= 20 and l[4] <= 20, "a completed arm was drawn") end
end)

test("ahead: keep later stops, not the initial gap; a pending route never instructs a turn", function()
    local leg = route()
    leg.startGap = 10
    local second = { id = 2, x = 360, y = 290, name = "Bank" }
    Route.plan.stops[2] = second
    Route.legs[2] = { pts = { 300, 220, 360, 220, 360, 290 }, roads = {}, startGap = 0, endGap = 0, length = 130, stop = second }
    local full = panel(false, 1)
    local v = move(150, 20, true)
    eq(v.total, 480)
    local lines, tail = full(), false
    for _, l in ipairs(lines) do
        assert(l[1] >= 150 and l[3] >= 150)
        if l[3] == 360 and l[4] == 290 then tail = true end
    end
    eq(tail, true)
    move(150, 20, false)
    local _, dots = full()
    local atStart = false
    for _, p in ipairs(dots) do if p[1] == 150 and p[2] == 20 then atStart = true end end
    eq(atStart, true, "later dots do not shift the first one away from the survivor")
    leg.waiting = true
    local text = Navigate.lines(move(275, 20, true))
    eq(text, "working()")
end)

T.finish()
