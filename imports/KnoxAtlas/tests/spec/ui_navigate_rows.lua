-- The Navigate view and the Memory view's journal rows. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] ui_navigate_rows
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
local Roads = require "KnoxAtlas/Roads"
local Memory = require "KnoxAtlas/Memory"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Sightings = require "KnoxAtlas/Sightings"
local Options = require "KnoxAtlas/Options"
local Journal = require "KnoxAtlas/Journal"
T.quietLog()

-- The stand-ins for the game that the Store and the modules over it need.
local files, resetId, worldName = {}, "7", "Test"
T.installGame({ files = function() return files end, resetId = function() return resetId end, worldName = function() return worldName end })

local town2 = T.town2

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
local function ring(startX, startY)
    town2() px, py, now, driving = startX, startY, 0, true
    Route.clear() Route.resetUndo()
end

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for fonts.
T.installFonts()
T.loadKeepingEnv("KnoxAtlas/Game")

-- The Navigate view (UX-03) -----------------------------------------------------------------------
test("Navigate shows the next maneuver, the street, the stops with both time meanings, and being off the route, from the one route and trip", function()
    -- Loading the view loads Theme, which asks the game for fonts, and Game, which sets the
    -- game's own Route.env and Trip.env: the tests' ones are put back.
    UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
    getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
    local routeEnv, tripEnv = Route.env, Trip.env
    local Navigate = require "KnoxAtlas/ui/Navigate"
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local sp, sd, sk, ss, sg = Game.position, Game.distance, Game.known, Game.steadySpeed, getText
    getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
    Game.distance = function(d) return tostring(math.floor(d)) .. "m" end
    Game.known = function() return true end
    Game.steadySpeed = function() return 10 end
    -- The view also asks for the player's vehicle (fuel) and the game's dusk: no player, no dusk here.
    local splayer, sdaylight = Game.player, Game.daylight
    Game.player = function() return nil end
    Game.daylight = function() return nil, "noDusk" end
    local ok, why = pcall(function()
    town2() px, py, now, driving = 100, 60, 0, true
    Game.position = function() return px, py, 0 end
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
    -- Every stop still to go, nearest first, with how far and how long, each meaning of the time.
    -- The distance and the time are a stop row's subtitle, or its first line when the light is said on a second one.
    local function said(row) return row.sub or row.lines[1] end
    local stops = {}
    for _, row in ipairs(v.rows) do if row.number then stops[#stops + 1] = row end end
    eq(#stops, 2) eq(stops[1].title, "One") eq(stops[2].title, "Two")
    eq(string.find(said(stops[1]), "etaExpected", 1, true) ~= nil, true, "the expected time")
    eq(string.find(said(stops[1]), "etaSteady", 1, true) ~= nil, true, "the time at the steady speed")
    eq(string.find(said(stops[1]), "etaDwell", 1, true), nil, "no stay before the first")
    eq(string.find(said(stops[2]), "etaDwell(600 s", 1, true) ~= nil or string.find(said(stops[2]), "etaDwell(10 min", 1, true) ~= nil, true, "ten minutes at the first stop, apart")
    -- The distance to the first stop is what is left of its leg: the view's, not the leg's whole length.
    eq(said(stops[1]):find("^" .. tostring(math.floor(Trip.view.remaining)) .. "m") ~= nil, true)
    -- Off the route: said, with how far.
    px, py = 180, 50 now = 1500 Trip.update(px, py, 0)
    v = Navigate.view(nil, nil)
    eq(Trip.view.off, true)
    local said = false
    for _, row in ipairs(v.rows) do if string.find(row.title, "navOff(", 1, true) then said = true end end
    eq(said, true, "off the route is a row of its own")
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
    Game.player, Game.daylight = splayer, sdaylight
    Game.position, Game.distance, Game.known, Game.steadySpeed, getText = sp, sd, sk, ss, sg
    if not ok then error(why, 0) end
end)

-- Row edits through the menus (NAV-15) -------------------------------------------------------------
test("an edit that moves nothing applies at once; one that moves the road or the order is asked about first, and can be refused", function()
    local routeEnv, tripEnv = Route.env, Trip.env
    local Actions = require "KnoxAtlas/ui/Actions"
    local Ask = require "KnoxAtlas/ui/Ask"
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local sc, st, sd, sg = Ask.confirm, Game.tell, Game.distance, getText
    local asked, told = {}, {}
    Ask.confirm = function(_, text, fn) asked[#asked + 1] = { text = text, yes = fn } end
    Game.tell = function(key) told[#told + 1] = key end
    Game.distance = function(d) return tostring(math.floor(d + 0.5)) .. "m" end
    getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
    local ok, why = pcall(function()
        town2() px, py, now, driving = 100, 10, 0, true
        Route.clear() Route.resetUndo()
        Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
        local one, two = Route.plan.stops[1], Route.plan.stops[2]
        local undos = #Route.undo
        -- A lock moves nothing: applied, no question, one undo.
        Actions.edit("lock", function() return Route.setRule(one, "locked", true) end)
        eq(#asked, 0) eq(Route.plan.stops[1].locked, true) eq(#Route.undo, undos + 1)
        Route.undoLast() eq(Route.plan.stops[1].locked, nil)
        -- Removing a stop moves the road: asked, with before and after; nothing changes until yes.
        Actions.edit("remove Two", function() return Route.removeStop(two) end)
        eq(#asked, 1) eq(#Route.plan.stops, 2, "not yet")
        eq(string.find(asked[1].text, "remove Two", 1, true) ~= nil, true) eq(string.find(asked[1].text, "editAsk(", 1, true) ~= nil, true)
        -- 220 tiles to One, 300 to Two: the route would be 220 instead of 300.
        eq(string.find(asked[1].text, "220m,300m", 1, true) ~= nil, true, asked[1].text)
        asked[1].yes()
        eq(#Route.plan.stops, 1) eq(#Route.undo, undos + 1)
        Route.undoLast() eq(#Route.plan.stops, 2, "one undo")
        -- Asked and refused (the dialog's No never runs it): the route is as it was.
        Actions.edit("remove Two", function() return Route.removeStop(Route.plan.stops[2]) end)
        eq(#asked, 2) eq(#Route.plan.stops, 2)
        -- Said when what was asked is refused by the order rules.
        Route.setRule(Route.plan.stops[2], "after", Route.plan.stops[1].id)
        local refused = Actions.edit("move", function() return Route.moveStop(Route.plan.stops[2], 1) end)
        eq(refused, false) eq(told[#told], "stopOrderRule")
        -- A stale answer is refused: the route changed after the question was asked.
        Actions.edit("remove One", function() return Route.removeStop(Route.plan.stops[1]) end)
        local last = asked[#asked]
        Route.setReturn(true)
        last.yes()
        eq(told[#told], "previewStale") eq(#Route.plan.stops, 3, "nothing applied over the newer route")
        Route.clear() Route.resetUndo()
    end)
    Ask.confirm, Game.tell, Game.distance, getText = sc, st, sd, sg
    if not ok then error(why, 0) end
end)

test("the road menu offers a part of a stretch from two clicks, and the best leg for the road, each shown before it applies", function()
    local routeEnv, tripEnv = Route.env, Trip.env
    local Actions = require "KnoxAtlas/ui/Actions"
    local Ask = require "KnoxAtlas/ui/Ask"
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local sc, st, sd, sg, sk = Ask.confirm, Game.tell, Game.distance, getText, Game.known
    Game.known = function() return true end
    local asked, told = {}, {}
    Ask.confirm = function(_, text, fn) asked[#asked + 1] = { text = text, yes = fn } end
    Game.tell = function(key) told[#told + 1] = key end
    Game.distance = function(d) return tostring(math.floor(d + 0.5)) .. "m" end
    getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
    local ok, why = pcall(function()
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
        eq(told[#told], "partStarted") eq(Actions.partFrom ~= nil, true)
        local second = rows(250, 100)
        eq(second.partEnd.when(), true) eq(second.partEither.when(), true)
        -- Another stretch's menu does not offer the end of this one's part.
        local other = {}
        for _, r in ipairs(road.children({ road = Roads.at(100, 50, 10), x = 100, y = 50 })) do other[r.id] = r end
        eq(other.partEnd.when(), false)
        second.partEnd.run()
        eq(#asked, 1, "a part moves the road, so it is shown first") eq(#Route.plan.vias, 0)
        asked[1].yes()
        eq(Route.plan.vias[1].part.x1, 150) eq(Route.plan.vias[1].part.x2, 250) eq(Route.plan.vias[1].heading, "E")
        eq(Actions.partFrom, nil, "the first point is used up")
        -- The menu now says it is a part, and the whole-stretch choices are not ticked.
        local now2 = rows(200, 100)
        eq(now2.partNow.when(), true) eq(now2.use.checked(), false)
        -- Best remaining route via the stretch: asks for the question with what was tried.
        now2.best.children()[1].run()
        eq(#asked >= 2, true)
        local text = asked[#asked].text
        eq(string.find(text, "bestViaAskOne(", 1, true) ~= nil, true, text)
        eq(string.find(text, "bestViaKept", 1, true) ~= nil, true, "the order is kept, said")
        Route.clear() Route.resetUndo()
    end)
    Ask.confirm, Game.tell, Game.distance, getText, Game.known = sc, st, sd, sg, sk
    if not ok then error(why, 0) end
end)

test("only zombies in sight are noted: not the player, the dead, another floor or other creatures; nothing while paused or switched off", function()
    local routeEnv, tripEnv = Route.env, Trip.env
    local Game = require "KnoxAtlas/Game"
    local Options = require "KnoxAtlas/Options"
    Route.env, Trip.env = routeEnv, tripEnv
    local si, sp, sg = instanceof, isGamePaused, getGameTime
    local paused = false
    instanceof = function(o, name) return o.kind == name end
    isGamePaused = function() return paused end
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    local ok, why = pcall(function()
        Sightings.reset()
        local function creature(kind, x, y, z, flags)
            flags = flags or {}
            return { kind = kind, getX = function() return x end, getY = function() return y end, getZ = function() return z end,
                isDead = function() return flags.dead or false end, isFakeDead = function() return flags.fake or false end }
        end
        local player = creature("IsoPlayer", 105, 105, 0)
        local list = { player, creature("IsoZombie", 100, 100, 0), creature("IsoZombie", 101, 100, 0, { dead = true }), creature("IsoZombie", 102, 100, 0, { fake = true }),
            creature("IsoZombie", 103, 100, 1.2), creature("IsoSurvivor", 104, 100, 0), creature("IsoZombie", 130, 100, 0.4) }
        player.getSpottedList = function() return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end
        Game.sight(player)
        -- Two zombies count: one at (100,100) in the square 3,3, one at (130,100) in the same square: x 96 to 127 is 3, 130 is 4.
        eq(Sightings.count, 2) eq(Sightings.cells[3 * 100000 + 3].n, 1) eq(Sightings.cells[4 * 100000 + 3].n, 1)
        -- Nothing in sight, or nothing asked of a player with no list: nothing noted, no error.
        Sightings.reset()
        list = { player }
        Game.sight(player) eq(Sightings.count, 0)
        player.getSpottedList = function() return nil end
        Game.sight(player) eq(Sightings.count, 0)
        -- Paused: the list is last frame's, not noted. Switched off: not noted.
        list = { player, creature("IsoZombie", 100, 100, 0) }
        player.getSpottedList = function() return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end
        paused = true Game.sight(player) eq(Sightings.count, 0)
        paused = false Options.world.sightings = false Game.sight(player) eq(Sightings.count, 0)
        Options.world.sightings = nil Game.sight(player) eq(Sightings.count, 1)
    end)
    Options.world.sightings = nil
    instanceof, isGamePaused, getGameTime = si, sp, sg
    Sightings.reset()
    if not ok then error(why, 0) end
end)
test("the route says what a quiet route goes by: both layers, the sightings, or nothing", function()
    local routeEnv, tripEnv = Route.env, Trip.env
    local Navigate = require "KnoxAtlas/ui/Navigate"
    local Options = require "KnoxAtlas/Options"
    Route.env, Trip.env = routeEnv, tripEnv
    local sg, st = getGameTime, getText
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
    local ok, why = pcall(function()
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
        Options.world.riskMap = false
        row = Navigate.riskRow()
        eq(row.title, "quietSightingsOnlyOne(1)") eq(row.sub, "quietSightingsTag(10 h 00 min)")
        -- Nothing to go by: with the sightings on but none seen, "not seen lately" is true; with them off it is not what is said.
        Sightings.reset()
        row = Navigate.riskRow()
        eq(row.title, "quietNone()") eq(row.sub, "quietNoneTag()") eq(row.explain[1], "quietNoneHelp()", "sightings on, none seen")
        Options.world.sightings = false
        row = Navigate.riskRow()
        eq(row.title, "quietNone()") eq(row.sub, "quietNoneTag()") eq(row.explain[1], "quietNoneOffHelp()", "sightings off")
        Options.world.riskMap = nil
        row = Navigate.riskRow()
        eq(row.title, "quietMapOnly()") eq(row.sub, "quietMapOnlyTag()") eq(row.explain[1], "quietMapOnlyHelp()")
    end)
    Options.world.riskMap, Options.world.sightings = nil, nil
    getGameTime, getText = sg, st
    Sightings.reset()
    Route.setObjective("fast")
    Route.clear() Route.resetUndo()
    if not ok then error(why, 0) end
end)

test("the road menu offers the way to a chosen road only on that road, and says what was kept", function()
    local routeEnv, tripEnv = Route.env, Trip.env
    local Actions = require "KnoxAtlas/ui/Actions"
    local Game = require "KnoxAtlas/Game"
    Route.env, Trip.env = routeEnv, tripEnv
    local st, sd, sg, sk = Game.tell, Game.distance, getText, Game.known
    local told = {}
    Game.known = function() return true end
    Game.tell = function(key, arg) told[#told + 1] = key .. "(" .. tostring(arg) .. ")" end
    Game.distance = function(d) return tostring(math.floor(d + 0.5)) .. "m" end
    getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
    local ok, why = pcall(function()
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
        eq(told[#told], "entryKept(Back St)")
        -- Nothing to work out on a road that starts where the one before it ends: false, nothing said or remembered.
        Route.plan.avoid = {}
        Route.dropRoad(Roads.keyOf(back))
        Route.chooseRoad(b, "use", "N", nil, goal)
        local undos, said = #Route.undo, #told
        eq(row(b).when(), false) eq(row(b).run(), false) eq(#told, said) eq(#Route.undo, undos)
    end)
    Game.tell, Game.distance, getText, Game.known = st, sd, sg, sk
    Route.clear() Route.resetUndo()
    if not ok then error(why, 0) end
end)


-- The Memory view's journal rows (Actions.journalRow laid out by ui/Rows) ------------------------
test("a journal row says what changed, when, and what that time cannot rule out, none of it cut, at the dock's widths", function()
    -- The mod's own English strings, with %1 and %2 put in as getText does.
    local f = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json"))
    local strings = assert(Json.decode(f:read("*a")))
    f:close()
    -- A stand-in font metric, not the game's: every character `px` wide, 7 for the small font
    -- and 10 for a wider one. The game's real widths were not measured here; the rows break
    -- their lines by measuring, so what is asserted holds for either: nothing is cut.
    local px = 7
    local saved = { getText = getText, getTextManager = getTextManager, UIFont = UIFont, ISPanelJoypad = ISPanelJoypad, preload = package.preload["ISUI/ISPanelJoypad"] }
    UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
    getTextManager = function() return { getFontHeight = function() return 15 end, MeasureStringX = function(_, _, s) return #s * px end } end
    getText = function(key, ...)
        local s = assert(strings[key], key)
        for i, v in ipairs({ ... }) do s = string.gsub(s, "%%" .. i, (string.gsub(v, "%%", "%%%%"))) end
        return s
    end
    -- ui/Rows derives from the game's panel; only its layout is used here.
    package.preload["ISUI/ISPanelJoypad"] = function() return true end
    ISPanelJoypad = { derive = function(self) return setmetatable({}, { __index = self }) end, setWidth = function(o, w) o.width = w end }
    local routeEnv, tripEnv = Route.env, Trip.env
    local Actions = require "KnoxAtlas/ui/Actions"
    local Rows = require "KnoxAtlas/ui/Rows"
    local Theme = require "KnoxAtlas/ui/Theme"
    Route.env, Trip.env = routeEnv, tripEnv
    Journal.reset()
    local now = 1000
    -- Away from hour 900 to 950 in multiplayer: a span of the whole world with no record.
    Journal.gap({ why = "away", since = 900, at = 950 }, now, nil)
    Journal.add({ key = "1,1,0:counter:0", x = 1, y = 1, z = 0, name = "Kitchen Counter" },
        { at = 998, since = 880, added = { ["Base.Axe"] = 3 }, removed = { ["Base.Nails"] = 2 }, others = "unseen" }, now, nil)
    Journal.add({ key = "2,1,0:fridge:0", x = 2, y = 1, z = 0, name = "Fridge" },
        { at = 999.5, since = 700, added = {}, removed = {}, became = { ["Base.Milk>Base.MilkSpoiled"] = 2 } }, now, nil)
    local byName = {}
    for _, e in ipairs(Journal.recent(15)) do
        local row = Actions.journalRow(e, now, true)
        byName[row.title] = row
    end
    -- Worked out by hand: 120 h is 5 days, 2 h is "2 h", half an hour "just now", 100 h 4 days, 50 h 2 days.
    local want = {
        ["Kitchen Counter"] = { "3 more, 2 fewer", "some time between 5 days ago and 2 h ago", "includes time with no record of containers or players", "other players not ruled out" },
        ["Fridge"] = { "2 look like they turned into something else by the game's own rules", "some time between 12 days ago and just now",
            "includes time with no record of containers or players" },
        ["Whole world"] = { "not recorded: the world went on while you were away, other players included, or the game ended without saving", "some time between 4 days ago and 2 days ago" },
    }
    for title, lines in pairs(want) do
        local row = assert(byName[title], title)
        eq(table.concat(row.lines, "|"), table.concat(lines, "|"), title)
        -- The dock is 400 wide at most (the list 398) and a third of the map on a smaller one
        -- (1024 wide: 348, the list 346). An icon row's text starts at the padding (8), the icon
        -- (28) and its gap (6), 42 in, and ends at the padding and 4 more from the right.
        for _, size in ipairs({ 7, 10 }) do
            -- Another font size in the same stand-in: what Theme kept of the other one is let go (in the game a font's
            -- measures hold for the session).
            px = size
            Theme.forget()
            for _, width in ipairs({ 398, 346 }) do
                local what = title .. " at " .. width .. ", " .. size .. " px"
                local room = width - 12 - 42
                local height = Rows.layout(row, width)
                assert(Theme.width(row.title) <= room, what .. ": the title is cut")
                for _, line in ipairs(row.wrapped) do assert(Theme.width(line) <= room, what .. ": a line is cut: " .. line) end
                eq(table.concat(row.wrapped, " "), table.concat(lines, " "), what .. ": every word, in order")
                -- Lines are drawn a font height apart (Theme.smallH, read from the game when Theme loads) under a 4 px top.
                assert(4 + Theme.smallH * (#row.wrapped + 1) <= height, what .. ": the row is tall enough for every line")
            end
        end
    end
    -- In single player the gap's note does not speak of players.
    px = 7
    Theme.forget()
    eq(Actions.journalRow(Journal.recent(15)[1], now, false).lines[3], "includes time this journal has no record of")
    -- A list made before its width is known lays its rows out again when given one (the dock
    -- sets the width after the rows).
    local list = setmetatable({ width = 100, height = 200, rows = {}, scroll = 0, index = 0 }, { __index = Rows })
    local row = byName["Whole world"]
    list:setRows({ row })
    local narrow = row.height
    list:setWidth(398)
    assert(row.height < narrow, "fewer lines at the dock's width") eq(list.total, row.height)
    for _, line in ipairs(row.wrapped) do assert(Theme.width(line) <= 398 - 12 - 42, line) end
    -- The Memory view the dock shows (in multiplayer) gives these rows, not one line cut to fit.
    local s2 = { getGameTime = getGameTime, isClient = isClient, getTexture = getTexture, ISPanel = ISPanel, button = package.preload["ISUI/ISButton"], panel = package.preload["ISUI/ISPanel"] }
    package.preload["ISUI/ISButton"] = function() return true end
    package.preload["ISUI/ISPanel"] = function() return true end
    ISPanel = ISPanelJoypad
    getGameTime = function() return { getWorldAgeHours = function() return now end } end
    isClient = function() return true end
    getTexture = function() return {} end
    local Dock = require "KnoxAtlas/ui/Dock"
    Route.env, Trip.env = routeEnv, tripEnv
    local view = Dock.memoryView({ memory = { changed = {}, changedAll = 0, restock = {}, nearest = {}, containers = 2, entered = 1, searched = 1 } })
    local shown = {}
    for _, r in ipairs(view.rows) do if not r.header and want[r.title] then shown[r.title] = r end end
    for title, lines in pairs(want) do
        local r = assert(shown[title], title .. " is in the Memory view")
        eq(r.sub, nil, title .. ": no line cut to fit") eq(table.concat(r.lines, "|"), table.concat(lines, "|"), title .. " in the Memory view")
    end
    -- Drawn: the title and then every line as laid out, none shortened, inside the row and its text
    -- room (42 in from the left, 12 in from the right), a font height apart.
    local drawn = {}
    local canvas = setmetatable({ width = 398, height = 600, rows = {}, scroll = 0, index = 0 }, { __index = Rows })
    canvas.drawText = function(_, text, x, y) drawn[#drawn + 1] = { text = text, x = x, y = y } end
    canvas.drawRect = function() end
    canvas.drawTextureScaledAspect = function() end
    canvas:setRows({ shown["Kitchen Counter"] })
    local r = shown["Kitchen Counter"]
    canvas:drawRow(1, r, 0)
    eq(#drawn, 1 + #r.wrapped) eq(drawn[1].text, "Kitchen Counter")
    local said = {}
    for k = 2, #drawn do
        local d = drawn[k]
        said[#said + 1] = d.text
        eq(d.x, 42, "text starts after the icon") assert(d.x + Theme.width(d.text) <= 398 - 12, "inside the text room: " .. d.text)
        eq(d.y, 4 + Theme.smallH * (k - 1)) assert(d.y + Theme.smallH <= r.height, "inside the row: " .. d.text)
    end
    eq(table.concat(said, " "), table.concat(want["Kitchen Counter"], " "), "drawn in full, in order")
    Journal.reset()
    getGameTime, isClient, getTexture, ISPanel = s2.getGameTime, s2.isClient, s2.getTexture, s2.ISPanel
    package.preload["ISUI/ISButton"], package.preload["ISUI/ISPanel"] = s2.button, s2.panel
    getText, getTextManager, UIFont, ISPanelJoypad = saved.getText, saved.getTextManager, saved.UIFont, saved.ISPanelJoypad
    package.preload["ISUI/ISPanelJoypad"] = saved.preload
    -- Loaded with stand-ins for the game's panels: not kept for anything after this.
    for _, name in ipairs({ "KnoxAtlas/ui/Rows", "KnoxAtlas/ui/Dock", "KnoxAtlas/ui/Chips" }) do package.loaded[name] = nil end
end)

T.finish()
