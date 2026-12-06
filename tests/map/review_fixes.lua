-- Regression specs for what the reviews of the port found. Each test states the rule it holds (from the request or the game's
-- own behaviour), never a value read back from the code under test:
--   * the game has one world map for every local player: when it is shown to another player, the search field, its list and the
--     selection follow it;
--   * the map's Java draw calls take numbers, never nil: a selected pin's colour is a palette colour table, a saved place's an array;
--   * a setting's menu checks the choice in force, and a button setting has nothing to set;
--   * a stop that is no longer in the plan is not moved, and asking is not an error;
--   * the trip's Start button makes its dock's player the follower;
--   * an action that fails gives back the seat it was run for, so the questions after it go to the player they belong to.
--   lua5.1 tests/map/review_fixes.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
local S = T.S

T.quietLog()
local game = T.installGame({})
local P = S.load("core/data/pzapi.lua")
P.install(game)
local D = T.ui()
getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
getClimateManager = function() return nil end
getSandboxOptions = function() return { getOptionByName = function() return nil end } end
getTimestamp = function() return 1700000000 end
WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }

-- Two local players, as a split screen has: the keyboard and mouse belong to player 0.
local players = {}
local function twoPlayers()
    require("SecondNature/Core/Body/Body").clear()
    for num = 0, 1 do
        local p = { x = 100 * num, y = 0, z = 0 }
        p.getX = function() return p.x end
        p.getY = function() return p.y end
        p.getZ = function() return p.z end
        p.getPlayerNum = function() return num end
        p.isLocalPlayer = function() return true end
        p.getVehicle = function() return nil end
        p.isDead = function() return false end
        players[num] = p
    end
    getNumActivePlayers = function() return 2 end
    getSpecificPlayer = function(index) return players[index] end
end
twoPlayers()

local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Places = require "SecondNature/Map/Places"
local Memory = require "SecondNature/Core/World/Memory"
local Options = require "SecondNature/Map/Options"
local Theme = require "SecondNature/Core/UI/Theme"
local Kit = require "SecondNature/Core/UI/Kit"
local Menu = require "SecondNature/Core/UI/Menu"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local Select = require "SecondNature/Map/UI/Select"
local Targets = require "SecondNature/Map/UI/Targets"
local MapLayer = require "SecondNature/Map/UI/MapLayer"
local Actions = require "SecondNature/Map/UI/Actions"
local SearchBox = require "SecondNature/Map/UI/SearchBox"
local Dock = require "SecondNature/Map/UI/Dock"
Actions.install()
Targets.install()
Game.ready, Game.loaded = true, true
Route.env = { position = function() return 100, 10 end, driving = function() return true end }
Trip.env = { now = function() return 0 end, arrive = function() return 15 end }

local function worldMap(num)
    local map = ISPanel:new(0, 0, 1200, 900)
    map:initialise() map:instantiate()
    map.playerNum = num
    return map
end
local function faults()
    local out = {}
    for _, line in ipairs(game.console) do if string.find(line, "guard.fault", 1, true) then out[#out + 1] = line end end
    return out
end

-- (a) The search field follows the player the map is shown to ----------------------------------------------------------------------
test("the map shown to another player: the search field, its list and the selection follow on the next frame", function()
    D.reset_all()
    game.console = {}
    Theme.apply("normal", "normal")
    local map = worldMap(0)
    local box = SearchBox:new(map)
    box:initialise()
    map:addChild(box)
    box:open()
    eq(box.playerNum, 0, "the field is for the first player") eq(box.list.player, 0) eq(Select.playerNum, 0, "and so is the selection")
    -- The game has one world map: player two opens it, and it is the same panel with another player number.
    map.playerNum = 1
    eq(box.playerNum, 0, "nothing changes before a frame")
    box:prerender()
    eq(#faults(), 0, faults()[1])
    eq(box.playerNum, 1, "the field is for the second player") eq(box.list.player, 1, "its list too") eq(Select.playerNum, 1, "and the selection")
    -- And back again.
    map.playerNum = 0
    box:prerender()
    eq(box.playerNum, 0) eq(box.list.player, 0) eq(Select.playerNum, 0)
end)

-- (b) A pin's colour, as a palette colour or as an array, is three numbers for the game's Java draw calls ----------------------------
-- The map as the game's world map is turned and tilted (a scale around a centre), with every call to its Java object written down
-- with its arguments as they are (nil stays nil: the game's Java would refuse it).
local R2 = math.sqrt(2)
local function recordingMap(cx, cy, s, calls)
    local W, H = 800, 600
    local api = {
        getWorldScale = function() return s end,
        worldToUIX = function(_, x, y) return W / 2 + ((x - cx) - (y - cy)) * s / R2 end,
        worldToUIY = function(_, x, y) return H / 2 + ((x - cx) + (y - cy)) * s / (2 * R2) end,
        uiToWorldX = function(_, X, Y) local u, v = (X - W / 2) * R2 / s, (Y - H / 2) * 2 * R2 / s return cx + (u + v) / 2 end,
        uiToWorldY = function(_, X, Y) local u, v = (X - W / 2) * R2 / s, (Y - H / 2) * 2 * R2 / s return cy + (v - u) / 2 end,
    }
    local function rec(name)
        return function(_, ...)
            local call = { name = name, n = select("#", ...), ... }
            calls[#calls + 1] = call
        end
    end
    local jo = { DrawTextureScaledColor = rec("rect"), DrawTextureScaledAspect = rec("tex"), DrawText = rec("text"), DrawTextCentre = rec("centre"), DrawLine = rec("line") }
    local map = { width = W, height = H, mapAPI = api, javaObject = jo }
    function map:isMouseOverChild() return true end
    return map
end

local function drawnPin(color)
    local savedGet, savedPins, savedLegs, savedPlan, savedVehicles, savedList = Options.get, Select.pins, Route.legs, Route.plan, Memory.vehicles, Places.list
    Options.get = function(id)
        if id == "pins" then return 50 end
        return false
    end
    Select.pins = { { target = Targets.point(5000, 5000), color = color } }
    Route.legs, Route.plan, Memory.vehicles, Places.list = {}, nil, {}, {}
    local calls = {}
    local ok, err = pcall(MapLayer.draw, recordingMap(5000, 5000, 1, calls))
    Options.get, Select.pins, Route.legs, Route.plan, Memory.vehicles, Places.list = savedGet, savedPins, savedLegs, savedPlan, savedVehicles, savedList
    assert(ok, err)
    return calls
end

-- Every call carries its arguments: the texture (nil for a plain rectangle), four numbers of a box and the colour's four numbers.
local function checkPin(calls, r, g, b, what)
    eq(#calls >= 5, true, what .. ": the pin was drawn (" .. #calls .. " calls)")
    local borders = 0
    for i, call in ipairs(calls) do
        eq(call.n, 9, what .. ": call " .. i .. " has all its arguments")
        for k = 2, call.n do eq(type(call[k]), "number", what .. ": call " .. i .. " (" .. call.name .. ") argument " .. k .. " is a number") end
        -- The frame of the pin and its symbol take the colour; the dark backing does not.
        if call[6] ~= 0.06 then
            T.near(call[6], r, 1e-9, what .. ": red of call " .. i)
            T.near(call[7], g, 1e-9, what .. ": green of call " .. i)
            T.near(call[8], b, 1e-9, what .. ": blue of call " .. i)
            borders = borders + 1
        end
    end
    eq(borders >= 4, true, what .. ": the four sides of the frame carry the colour")
end

test("a selected pin whose colour is a palette colour { r =, g =, b =, a = } is drawn with three numbers", function()
    -- What the module's palette gives for a pin (Targets.pinColor), and one written out by hand.
    local palette = Targets.pinColor()
    eq(type(palette.r), "number") eq(palette[1], nil, "a palette colour has no array part")
    checkPin(drawnPin(palette), palette.r, palette.g, palette.b, "the module's pin colour")
    checkPin(drawnPin({ r = 0.9, g = 0.4, b = 0.1, a = 1 }), 0.9, 0.4, 0.1, "a palette colour")
end)

test("a pin whose colour is an { r, g, b } array is drawn with three numbers", function()
    checkPin(drawnPin({ 0.55, 0.75, 1 }), 0.55, 0.75, 1, "an array colour")
end)

-- (c) A setting's own menu ---------------------------------------------------------------------------------------------------------
local function entryOf(rows, id)
    for _, row in ipairs(rows) do if row.id == id then return row end end
    return nil
end
local function ids(rows)
    local out = {}
    for _, row in ipairs(rows) do out[#out + 1] = row.id end
    return table.concat(out, ",")
end

test("a combo setting's menu checks the choice in force, for the default and after another is chosen", function()
    Options.get("log") -- the page is made on first use
    eq(Options.get("log"), "detailed", "the log starts at detailed (the schema's default)")
    local rows = Actions.settingMenu("log")
    local detailed, normal = entryOf(rows, "vdetailed"), entryOf(rows, "vnormal")
    eq(detailed ~= nil and normal ~= nil and entryOf(rows, "voff") ~= nil, true, "a row for each of the three choices: " .. ids(rows))
    eq(detailed.checked(), true, "detailed is the one in force") eq(normal.checked(), false, "normal is not")
    eq(Options.set("log", "normal"), true)
    rows = Actions.settingMenu("log")
    detailed, normal = entryOf(rows, "vdetailed"), entryOf(rows, "vnormal")
    eq(detailed.checked(), false, "detailed is no longer") eq(normal.checked(), true, "normal is")
    -- The rows made before the change read the setting when asked, not when made.
    eq(entryOf(Actions.settingMenu("log"), "vnormal").checked(), true)
    Options.set("log", "detailed")
    eq(normal.checked(), false, "a row made earlier follows the setting back")
    eq(detailed.checked(), true)
end)

test("a button setting's menu has no value to set, no default, and nothing for a world or a session", function()
    local rows = Actions.settingMenu("export")
    eq(#rows >= 1, true, "it says where the setting is: " .. ids(rows))
    for _, row in ipairs(rows) do
        eq(row.id:sub(1, 1) == "v", false, "no value row (" .. row.id .. ")")
    end
    eq(entryOf(rows, "default"), nil, "no default row")
    eq(entryOf(rows, "world"), nil, "no world row")
    eq(entryOf(rows, "session"), nil, "no session row")
    eq(entryOf(rows, "saveProfile"), nil, "nor a profile to save")
end)

-- (d) A stop that is not in the plan ------------------------------------------------------------------------------------------------
test("a stop no longer in the plan is not moved: false, and nothing thrown, from the menu's up and down as well", function()
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 300, y = 10 })
    Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
    local gone = { id = "gone-stop", name = "Gone", x = 1, y = 1 }
    local ok = Actions.moveStop(gone, 1)
    eq(ok, false, "a stop that is not in the plan is not moved")
    eq(#Route.plan.stops, 2, "the plan is as it was") eq(Route.plan.stops[1].name, "One")
    -- A menu left open names a stop; the route is replaced; the entry is chosen.
    local one = Route.plan.stops[1]
    local ctx = { surface = "map", target = Targets.stop(one), module = "map", playerIndex = 0 }
    local list = nil
    for _, entry in ipairs(Actions.map) do if entry.id == "stopMenu" then list = entry.children(ctx) end end
    eq(list ~= nil, true, "the stop's menu")
    Route.clear()
    for _, id in ipairs({ "up", "down", "first" }) do
        local entry = entryOf(list, id)
        eq(entry ~= nil, true, "the entry " .. id)
        local ran, result = pcall(entry.run, ctx)
        eq(ran, true, id .. " threw: " .. tostring(result))
        eq(result, false, id .. " moves nothing")
    end
    eq(Route.plan, nil, "and no plan came of it")
    eq(Actions.moveStop(gone, 1), false, "no plan: nothing moved")
end)

-- (e) The trip's Start button -------------------------------------------------------------------------------------------------------
test("the Plan tab's Start makes the dock's player the follower before the trip starts", function()
    D.reset_all()
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 300, y = 10 })
    Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
    Route.pause()
    Select.clear()
    local map = worldMap(1)
    local dock = Dock:new(map)
    dock:initialise()
    map:addChild(dock)
    eq(dock.playerNum, 1, "the dock is the second player's")
    Trip.playerNum = 0
    dock.version = nil
    dock:sync()
    local start = nil
    for _, b in ipairs(dock.buttons) do
        if b:isVisible() and b.action and b.action.id == "start" then start = b end
    end
    eq(start ~= nil, true, "the plan has a Start button")
    eq(Route.plan.active, false, "the trip is not going")
    start:forceClick()
    eq(Route.plan.active, true, "the trip started")
    eq(Trip.playerNum, 1, "and its follower is the dock's player")
    Route.pause()
    Trip.playerNum = nil
end)

-- (f) A failing action gives the seat back -----------------------------------------------------------------------------------------
test("a menu action that throws gives the seat back, and the next question goes to the follower again", function()
    Route.clear()
    Trip.playerNum = 0
    local asked = {}
    local realConfirm = Kit.confirm
    Kit.confirm = function(opts) asked[#asked + 1] = opts.player return nil end
    eq(Game.seatNum, nil, "no seat before")
    local entries = Actions.trace({ { id = "boom", label = "Boom", icon = "map_star", run = function() error("an action that fails") end } })
    -- Run for the second player, as that player's menu runs it (the core's menu guards the call).
    Menu.run(entries[1], { module = "map", playerIndex = 1 })
    eq(Game.seatNum, nil, "the seat is given back")
    Actions.ask.confirm("test.after", "Sure?", function() end)
    eq(asked[#asked], 0, "a question asked later goes to the follower")
    -- A question's answer that throws gives it back as well.
    local ctx = { module = "map", playerIndex = 1 }
    local entry = Actions.trace({ { id = "ask", label = "Ask", icon = "map_star", run = function(c)
        Actions.ask.confirm("test.answer", "Sure?", function() error("the answer fails") end)
    end } })[1]
    Menu.run(entry, ctx)
    eq(Game.seatNum, nil, "the seat is back after the question was put")
    eq(asked[#asked], 1, "a question asked while running is for the player it runs for")
    Kit.confirm = realConfirm
    Trip.playerNum = nil
end)

T.finish()
