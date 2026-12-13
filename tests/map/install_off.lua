-- The Map module's contract as a switchable module (docs/architecture/index.md, the rules): loading its files registers nothing,
-- installing it puts in exactly what the module is for, a world that starts with its switch off has none of it and the game's own
-- screens as the game made them, and one switched on again in the same session is back, once. Driven through the core's own Features
-- and Hooks over a recording `Events`, with the game's world map, minimap and their classes stood in. Expected values come from the
-- contract (the count of the game's functions the map wraps, the events it subscribes to, what the game's maps held before, what a
-- click, Escape and Ctrl+F do on the world map), never from what the code does.
--   lua5.1 tests/map/install_off.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
local S = T.S

local logger = T.quietLog()
local game = T.installGame({})
local P = S.load("core/data/pzapi.lua")
P.install(game)
local D = T.ui()
Keyboard.KEY_F, Keyboard.KEY_INSERT = 33, 210
getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
getClimateManager = function() return nil end
getSandboxOptions = function() return { getOptionByName = function() return nil end } end
getTimestamp = function() return 1700000000 end
WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }
getDebug = function() return false end
getWorld = function()
    return { getGameMode = function() return "Sandbox" end, getWorld = function() return "Test" end, getMap = function() return "Muldraugh, KY" end }
end
MainScreen = { instance = { inGame = true } }

-- The events the module and the runtime use, recording every Add (the number of subscriptions made, not the number standing).
local EVENTS = { "OnGameBoot", "OnInitWorld", "OnGameStart", "OnCreatePlayer", "OnSave", "OnDisconnect", "OnMainMenuEnter", "EveryOneMinute",
    "OnTickEvenPaused", "OnTick", "OnPostUIDraw", "OnPlayerUpdate", "OnPlayerDeath", "OnKeyPressed", "OnMouseWheel",
    "OnFillWorldObjectContextMenu", "OnFillInventoryObjectContextMenu", "OnObjectAboutToBeRemoved", "OnEnterVehicle", "OnExitVehicle",
    "OnInitGlobalModData" }
local events = S.events(EVENTS)
local added = 0
for _, name in ipairs(EVENTS) do
    local add = Events[name].Add
    Events[name].Add = function(fn) added = added + 1 return add(fn) end
end
local function standing()
    local out = {}
    for _, name in ipairs(EVENTS) do out[name] = events.count(name) end
    return out
end

-- The game's world map and minimap classes: every function the module wraps is the game's own, which counts how often it ran and says
-- so in what it returns. Nothing of the module is in them until it installs.
local ran = {}
local function gameFunction(name)
    return function() ran[name] = (ran[name] or 0) + 1 return "game:" .. name end
end
local function api(zoom, hide)
    local a = { zoom = zoom, bools = { HideUnvisited = hide }, center = nil, set = 0 }
    local R2, W, H, cx, cy, s = math.sqrt(2), 1200, 900, 5000, 5000, 1
    function a:getZoomF() return self.zoom end
    function a:setZoom(z) self.zoom = z end
    function a:getBoolean(name) return self.bools[name] end
    function a:setBoolean(name, value) self.bools[name] = value self.set = self.set + 1 end
    function a:centerOn(x, y) self.center = { x, y } end
    function a:getWorldScale() return s end
    function a:worldToUIX(x, y) return W / 2 + ((x - cx) - (y - cy)) * s / R2 end
    function a:worldToUIY(x, y) return H / 2 + ((x - cx) + (y - cy)) * s / (2 * R2) end
    function a:uiToWorldX(X, Y) local u, v = (X - W / 2) * R2 / s, (Y - H / 2) * 2 * R2 / s return cx + (u + v) / 2 end
    function a:uiToWorldY(X, Y) local u, v = (X - W / 2) * R2 / s, (Y - H / 2) * 2 * R2 / s return cy + (v - u) / 2 end
    return a
end
local WORLD_MAP_FUNCTIONS = { "ShowWorldMap", "onConfirmForget", "close", "prerender", "onRightMouseUp", "onMouseUp", "onKeyRelease", "onKeyPress",
    "isKeyConsumed", "onMouseDown", "onJoypadDown" }
local MINIMAP_FUNCTIONS = { "prerender", "onRightMouseUp" }
ISWorldMap, ISMiniMapInner = {}, {}
for _, name in ipairs(WORLD_MAP_FUNCTIONS) do ISWorldMap[name] = gameFunction(name) end
for _, name in ipairs(MINIMAP_FUNCTIONS) do ISMiniMapInner[name] = gameFunction("mini." .. name) end
function ISWorldMap.IsAllowed() return true end
function ISWorldMap.ToggleWorldMap() end
-- What the game's own close does to the one map: it is hidden.
ISWorldMap.close = function(self) ran.close = (ran.close or 0) + 1 self:setVisible(false) return "game:close" end
local originals = {}
for _, name in ipairs(WORLD_MAP_FUNCTIONS) do originals["ISWorldMap." .. name] = ISWorldMap[name] end
for _, name in ipairs(MINIMAP_FUNCTIONS) do originals["ISMiniMapInner." .. name] = ISMiniMapInner[name] end

-- The game's own files the module asks for when it installs: found by name, counted.
local asked = {}
for _, name in ipairs({ "ISUI/Maps/ISWorldMap", "ISUI/Maps/ISMiniMap" }) do
    package.preload[name] = function() asked[name] = (asked[name] or 0) + 1 return true end
end

local worldApi, miniApi = api(16, false), api(18, true)
local map = ISPanel:new(0, 0, 1200, 900)
map:initialise() map:instantiate()
map.playerNum, map.mapAPI = 0, worldApi
function map:close() return ISWorldMap.close(self) end
function map:isMouseOverChild() return true end
for _, name in ipairs({ "DrawTextureScaledColor", "DrawTextureScaledAspect", "DrawText", "DrawTextCentre", "DrawLine" }) do map.javaObject[name] = function() end end
local mini = { playerNum = 0, mapAPI = miniApi, width = 200, height = 200 }
getPlayerMiniMap = function(num) return num == 0 and { inner = mini } or nil end
-- What the game's own ShowWorldMap does: the one map is shown, to the player.
ISWorldMap.ShowWorldMap = function(num)
    ran.ShowWorldMap = (ran.ShowWorldMap or 0) + 1
    ISWorldMap_instance, map.playerNum = map, num
    map:setVisible(true)
    return "game:ShowWorldMap"
end
originals["ISWorldMap.ShowWorldMap"] = ISWorldMap.ShowWorldMap
local gameOrder = {}
for _, name in ipairs(WORLD_MAP_FUNCTIONS) do gameOrder[#gameOrder + 1] = "ISWorldMap." .. name end

-- A vehicle the player drives at 60 km/h (16.7 tiles a second, which is past the 9 where the map zooms out one step).
local driving = true
local vehicle = { getCurrentSpeedKmHour = function() return 60 end, getPartById = function() return nil end,
    getKeyId = function() return 1 end, getScriptName = function() return "Base.CarNormal" end, getX = function() return 100 end, getY = function() return 10 end,
    getVehicleTowing = function() return nil end, getVehicleTowedBy = function() return nil end, getDriver = function() return nil end,
    getPartCount = function() return 0 end }
local player = T.localPlayer({ getVehicle = function() return driving and vehicle or nil end, isAsleep = function() return false end })
IsoObjectPicker = { Instance = { PickVehicle = function() return nil end } }
getMouseXScaled, getMouseYScaled = function() return 0 end, function() return 0 end

-- What the module's own parts do, counted instead of done where they need the rest of the game (the world's loading, the game's
-- container moves); the module's own wrappers over the game are what is under test, not those.
local counted = {}
local function count(name, fn) return function(...) counted[name] = (counted[name] or 0) + 1 if fn then return fn(...) end end end

local Features = require "SecondNature/Core/Runtime/Features"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Settings = require "SecondNature/Core/Data/Settings"
local CoreHud = require "SecondNature/Core/UI/Hud"
local Body = require "SecondNature/Core/Body/Body"
local Theme = require "SecondNature/Core/UI/Theme"

-- The game's own classes the module's files could wrap (a name is listed once): what each held before and after.
local CLASSES = { "ISWorldMap", "ISMiniMapInner", "ISWorldObjectContextMenu", "ISInventoryPaneContextMenu", "ISContextMenu", "ISPanel", "ISUIElement", "ISButton",
    "ISPanelJoypad", "ISTextEntryBox", "ISCollapsableWindow", "ISToolTip", "ISRichTextPanel", "ISLabel", "ISInventoryTransferUtil", "ISTimedActionQueue" }
local function snapshot()
    local out = {}
    for _, name in ipairs(CLASSES) do
        local class = _G[name]
        if type(class) == "table" then
            local row = { hooked = rawget(class, "_secondNatureHooks") ~= nil, functions = {} }
            for key, value in pairs(class) do if type(value) == "function" then row.functions[key] = value end end
            out[name] = row
        end
    end
    return out
end
local function sameSnapshot(a, b)
    for name, row in pairs(a) do
        if b[name] == nil or b[name].hooked ~= row.hooked then return false, name end
        for key, fn in pairs(row.functions) do if b[name].functions[key] ~= fn then return false, name .. "." .. key end end
        for key in pairs(b[name].functions) do if row.functions[key] == nil then return false, name .. "." .. key end end
    end
    return true
end

-- (a) Loading the module's files does nothing ---------------------------------------------------------------------------------------
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
Route.env = { position = function() return 100, 10 end, driving = function() return true end }
Trip.env = { now = function() return 0 end, arrive = function() return 15 end }

test("loading Feature, Install, Options and every UI file registers nothing, wraps nothing and subscribes to no event", function()
    local before, addedBefore = snapshot(), added
    local loaded = {}
    for _, name in ipairs({ "Feature", "Install", "Options", "UI/Actions", "UI/Chips", "UI/Dock", "UI/FilterMenu", "UI/Hud", "UI/MapLayer", "UI/Navigate",
        "UI/SearchBox", "UI/Select", "UI/Targets" }) do
        loaded[#loaded + 1] = require("SecondNature/Map/" .. name)
    end
    eq(#loaded, 13, "every file loaded")
    eq(added, addedBefore, "no event was subscribed to")
    for _, name in ipairs(EVENTS) do eq(events.count(name), 0, name .. " has no handler") end
    local same, where = sameSnapshot(before, snapshot())
    eq(same, true, "nothing of the game's was wrapped or changed (" .. tostring(where) .. ")")
    for name, original in pairs(originals) do
        local owner, key = name:match("^(%w+)%.(.+)$")
        eq(_G[owner][key], original, name .. " is the game's own")
    end
    eq(asked["ISUI/Maps/ISWorldMap"], nil, "the game's map file was not asked for")
    local MapLayer = require "SecondNature/Map/UI/MapLayer"
    eq(Route.onCleared, nil, "the route's clear hook is not set")
    eq(MapLayer ~= nil, true)
end)

-- The module's own parts, with the game's loading and container moves counted.
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local Watch = require "SecondNature/Map/Watch"
local Install = require "SecondNature/Map/Install"
local Feature = require "SecondNature/Map/Feature"
local Options = require "SecondNature/Map/Options"
local Select = require "SecondNature/Map/UI/Select"
local MapLayer = require "SecondNature/Map/UI/MapLayer"
local Places = require "SecondNature/Map/Places"
local Targets = require "SecondNature/Map/UI/Targets"
Game.tick, Game.start = count("Game.tick"), count("Game.start")
Game.save = count("Game.save", function(why) counted.savedFor = (counted.savedFor or "") .. tostring(why) .. ";" end)
Watch.installTransfers, Watch.installMoves = count("Watch.installTransfers"), count("Watch.installMoves")
Watch.installEmptying, Watch.installAsking = count("Watch.installEmptying"), count("Watch.installAsking")
Watch.removed = count("Watch.removed")
Route.calculate = count("Route.calculate")
local realOpenMap = Install.openMap
Install.openMap = count("Install.openMap")
local realFollower = Game.follower
Game.follower = function() counted.follower = (counted.follower or 0) + 1 return realFollower() end
-- The core's HUD is started by whoever starts it for all modules (the runtime): here, before the module is on, so that what the
-- module adds is its own.
CoreHud.configure({ load = function() return nil end, save = function() end })
CoreHud.install()
T.town2()
Game.ready, Game.loaded = true, true
local switch = { map = true }
local offRuns = 0
local realOff = Feature.off
Feature.off = function(...) offRuns = offRuns + 1 return realOff(...) end
-- What the core and its HUD subscribed before the module is declared: the module's own subscriptions are what is added to it.
Features.boot({ core = {} })
local baseline = standing()
Features.declare(Feature)
local function boot() Features.boot({ switch = function(id) return switch[id] ~= false end, core = {} }) end
local function delta()
    local now, out = standing(), {}
    for _, name in ipairs(EVENTS) do out[name] = now[name] - baseline[name] end
    return out
end

-- (b) Switched on --------------------------------------------------------------------------------------------------------------------
test("a world with the module on: its wrappers, its events and its search key are in, under the module's name", function()
    -- The look is the core's (core.size, core.contrast): the module's install leaves it as it is.
    Theme.apply("large", "high")
    local version = Theme.version
    boot()
    eq(Theme.version, version, "installing did not apply a look")
    eq(Theme.size() == "large" and Theme.contrast() == "high", true, "the player's look stands")
    Theme.apply("normal", "normal")
    eq(Features.on("map"), true, "the module is on")
    -- Every function of the game's maps the module wraps (the world map's eleven and the minimap's two), and no other.
    local changed = {}
    for name, original in pairs(originals) do
        local owner, key = name:match("^(%w+)%.(.+)$")
        if _G[owner][key] ~= original then changed[#changed + 1] = name end
    end
    table.sort(changed)
    local want = {}
    for _, name in ipairs(WORLD_MAP_FUNCTIONS) do want[#want + 1] = "ISWorldMap." .. name end
    for _, name in ipairs(MINIMAP_FUNCTIONS) do want[#want + 1] = "ISMiniMapInner." .. name end
    table.sort(want)
    eq(#want, 13, "eleven and two")
    eq(table.concat(changed, ","), table.concat(want, ","), "the wrapped functions")
    eq(ISWorldMap.IsAllowed ~= nil and ISWorldMap.ToggleWorldMap ~= nil, true)
    eq(Hooks.original(ISWorldMap, "prerender"), originals["ISWorldMap.prerender"], "the game's own is kept under the wrapper")
    -- The events: the nine and the key, each once; no other.
    local d = delta()
    local expect = { OnFillWorldObjectContextMenu = 1, OnFillInventoryObjectContextMenu = 1, OnObjectAboutToBeRemoved = 1, OnTickEvenPaused = 2, OnSave = 1,
        OnDisconnect = 1, OnPlayerDeath = 1, OnEnterVehicle = 1, OnExitVehicle = 1, OnKeyPressed = 1 }
    for _, name in ipairs(EVENTS) do eq(d[name], expect[name] or 0, name .. " handlers the module added") end
    eq(asked["ISUI/Maps/ISWorldMap"], 1, "the game's world map file is asked for when the module installs")
end)

-- The world as it is played: the map open for the first player, a trip going in a vehicle. What the module does with the game's maps.
local function frame() ISWorldMap.prerender(map) ISMiniMapInner.prerender(mini) end
local function showMap()
    ISWorldMap.ShowWorldMap(0)
    return map
end

test("with the module on: the map gets its panels, shows what the setting says, and follows the trip with the zoom of its speed", function()
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 300, y = 10 })
    eq(Route.plan.active, true, "a trip is going")
    Trip.follow, Trip.playerNum = nil, nil
    showMap()
    eq(map.mapSearch ~= nil and map.mapDock ~= nil, true, "the search field and the dock are on the map")
    eq(ran.ShowWorldMap, 1, "and the game's own function ran once")
    frame()
    eq(ran.prerender, 1, "the game's own prerender ran") eq(mini and ran["mini.prerender"], 1)
    -- Full map is off by default: the map hides what is not discovered. The game's maps held false (world) and true (minimap) before.
    eq(worldApi.bools.HideUnvisited, true, "the world map hides what is not discovered")
    eq(miniApi.bools.HideUnvisited, true, "and so does the minimap")
    -- At 60 km/h the maps are one step out (17.5): the world map and the minimap.
    T.near(worldApi.zoom, 17.5, 1e-9, "the world map's zoom") T.near(miniApi.zoom, 17.5, 1e-9, "the minimap's zoom")
    eq(Trip.playerNum, 0, "the trip is the first player's")
    eq(#map.mapSearch.list.rows, 0, "no results yet")
end)

test("a map request of the second player is not answered from the first player's open map: the map goes to the requester", function()
    local shown = showMap()
    eq(shown.playerNum, 0, "the first player has the map open")
    local old = getSpecificPlayer
    getSpecificPlayer = function(num) if num == 1 then return player end return old(num) end
    local toggled, applied = {}, {}
    local game = ISWorldMap.ToggleWorldMap
    ISWorldMap.ToggleWorldMap = function(num) toggled[#toggled + 1] = num ISWorldMap.ShowWorldMap(num) end
    local first = realOpenMap(300, 10, function() applied[#applied + 1] = map.playerNum end, nil, 1)
    ISWorldMap.ToggleWorldMap = game
    getSpecificPlayer = old
    eq(first, "opening", "not answered \"already open\"")
    eq(table.concat(toggled, ","), "1", "the map was shown again for the second player")
    eq(map.playerNum, 1, "and is theirs")
    eq(table.concat(applied, ","), "1", "the request was applied once, when the map was theirs")
    -- The same player asking again is answered from their own open map.
    eq(realOpenMap(300, 10, nil, nil, 1), "already open")
    ISWorldMap.close(map)
    showMap()
end)

-- (e) What the module consumes, and what it leaves to the game ----------------------------------------------------------------------
local function pinOnMap()
    local place = Places.add("Camp", 20, 30, 0, "map_star")
    local target = Targets.saved(place)
    MapLayer.hits = { { x1 = 0, y1 = 0, x2 = 50, y2 = 50, target = target } }
    return target
end

test("a click on one of the module's pins is its own: the game's click does not run, and any other click is the game's", function()
    Select.clear()
    local target = pinOnMap()
    local before = ran.onMouseUp or 0
    map.dragging, map.dragMoved = true, false
    eq(ISWorldMap.onMouseUp(map, 10, 10), true, "consumed")
    eq(ran.onMouseUp or 0, before, "the game's onMouseUp did not run")
    eq(Select.current ~= nil and Select.current.kind, "target", "the pin is selected")
    eq(map.dragging, false)
    -- Elsewhere on the map: the game's, and what it gives back.
    MapLayer.hits = {}
    map.dragging, map.dragMoved = true, false
    eq(ISWorldMap.onMouseUp(map, 400, 400), "game:onMouseUp", "the game's click, with what it returns")
    eq(ran.onMouseUp, before + 1, "ran once")
    eq(Select.current, nil, "a click on nothing lets go of the pin")
    -- A drag that moved the map is not a click on a pin.
    MapLayer.hits = { { x1 = 0, y1 = 0, x2 = 50, y2 = 50, target = target } }
    map.dragging, map.dragMoved = true, true
    eq(ISWorldMap.onMouseUp(map, 10, 10), "game:onMouseUp", "a drag is the game's")
    eq(ran.onMouseUp, before + 2)
    MapLayer.hits = {}
end)

test("Escape that closes a panel is consumed, and Escape with nothing to close is the game's", function()
    local before = ran.onKeyRelease or 0
    -- The search field open and typed in: Escape closes it.
    map.mapSearch:open()
    map.mapSearch.entry:setText("axe")
    eq(map.mapSearch:isTyping(), true, "the field has the keyboard")
    ISWorldMap.onKeyRelease(map, Keyboard.KEY_ESCAPE)
    eq(map.mapSearch:isTyping(), false, "the field is closed")
    eq(ran.onKeyRelease or 0, before, "the game's key release did not run")
    -- A selection on show: Escape lets go of it.
    Select.target(Targets.saved(Places.add("Hut", 40, 50, 0, "map_star")))
    eq(Select.current ~= nil, true)
    ISWorldMap.onKeyRelease(map, Keyboard.KEY_ESCAPE)
    eq(Select.current, nil, "the selection is gone")
    eq(ran.onKeyRelease or 0, before, "consumed again")
    -- Nothing open: the game's.
    eq(ISWorldMap.onKeyRelease(map, Keyboard.KEY_ESCAPE), "game:onKeyRelease", "the game's, with what it returns")
    eq(ran.onKeyRelease, before + 1)
    -- A letter the player types while the field is open goes to the field, not to the map's shortcuts.
    map.mapSearch:open()
    ISWorldMap.onKeyRelease(map, Keyboard.KEY_1)
    eq(ran.onKeyRelease, before + 1, "a key released while typing is not the map's")
    map.mapSearch:close()
end)

test("Ctrl+F opens the search field and is consumed; F alone is the game's", function()
    local before = ran.onKeyRelease or 0
    D.ctrl = true
    ISWorldMap.onKeyRelease(map, Keyboard.KEY_F)
    D.ctrl = false
    eq(map.mapSearch:isTyping(), true, "the field has the keyboard")
    eq(ran.onKeyRelease or 0, before, "the game's key release did not run")
    map.mapSearch:close()
    eq(ISWorldMap.onKeyRelease(map, Keyboard.KEY_F), "game:onKeyRelease", "F alone")
    eq(ran.onKeyRelease, before + 1)
    eq(map.mapSearch:isTyping(), false)
end)

test("a wrapper that throws falls through to the game: its function runs once and its answer is given", function()
    local before = ran.onMouseUp or 0
    local kept = map.mapSearch
    map.mapSearch = { isTyping = function() error("a field that fails") end }
    map.dragging, map.dragMoved = true, false
    local result = ISWorldMap.onMouseUp(map, 5, 5)
    map.mapSearch = kept
    eq(result, "game:onMouseUp", "the game's answer")
    eq(ran.onMouseUp, before + 1, "the game's function ran once")
end)

-- (c) A world that starts with the switch off -----------------------------------------------------------------------------------------
local function fire(name, ...) events.fire(name, ...) end
local function resetCounted() for k in pairs(counted) do if k:sub(1, 5) ~= "Game." and k:sub(1, 6) ~= "Watch." then counted[k] = nil end end end

test("a second world with the module off: its handlers are out, the wrappers pass straight through, and what it changed is put back", function()
    Install.openMap = count("Install.openMap")
    switch.map = false
    counted.follower = 0
    -- What the module put on the map: the field, the panel of its results, the strip of picked results, the dock.
    local panels = { field = map.mapSearch, results = map.mapSearch.panel, strip = map.mapSearch.bar, dock = map.mapDock }
    eq(#map.childrenInOrder >= 4, true, "the map carries them: " .. #map.childrenInOrder)
    Theme.apply("large", "high")
    local version = Theme.version
    boot()
    eq(Theme.version, version, "switching the module off did not change the look")
    eq(Theme.size() == "large" and Theme.contrast() == "high", true, "the player's look stands")
    Theme.apply("normal", "normal")
    eq(Features.on("map"), false, "the module is off")
    eq(offRuns, 1, "Feature.off ran once")
    boot()
    eq(offRuns, 1, "and not again while it stays off")
    -- Handlers: the module's are out; the runtime's remain.
    local d = delta()
    for _, name in ipairs(EVENTS) do eq(d[name], 0, name .. ": no handler of the module") end
    counted.savedFor, counted["Game.save"], counted["Game.tick"], counted["Watch.removed"], counted["Route.calculate"] = nil, nil, nil, nil, nil
    fire("OnSave") fire("OnDisconnect") fire("OnPlayerDeath", player) fire("OnTickEvenPaused") fire("OnEnterVehicle", player) fire("OnExitVehicle", player)
    fire("OnObjectAboutToBeRemoved", {}) fire("OnKeyPressed", 99)
    eq(counted["Game.save"], nil, "nothing is saved for the module") eq(counted["Game.tick"], nil, "the module has no frame")
    eq(counted["Watch.removed"], nil) eq(counted["Route.calculate"], nil) eq(counted["Install.openMap"], nil)
    -- What the game's maps held before is back: the world map's false stays false (not read as missing and made true), the minimap's true.
    eq(worldApi.bools.HideUnvisited, false, "the world map's value, false")
    eq(miniApi.bools.HideUnvisited, true, "the minimap's value, true")
    -- The zoom the maps had before the trip took them is back.
    T.near(worldApi.zoom, 16, 1e-9, "the world map's zoom") T.near(miniApi.zoom, 18, 1e-9, "the minimap's zoom")
    -- The panels are off the map, with the field's results, its strip of picked results and the dock.
    eq(map.mapSearch, nil, "no search field") eq(map.mapDock, nil, "no dock")
    eq(#map.childrenInOrder, 0, "nothing of the module is left among the map's children")
    for name, panel in pairs(panels) do eq(panel:isVisible(), false, "the " .. name .. " is not shown") end
    eq(Trip.follow, nil) eq(Trip.playerNum, nil, "no one follows a trip any more")
    eq(Route.onCleared, nil, "the route's clear hook is out")
    -- The setting no longer moves the maps.
    local sets = worldApi.set
    eq(Options.set("unexplored", true), true)
    eq(worldApi.bools.HideUnvisited, false) eq(miniApi.bools.HideUnvisited, true, "the full map setting is not followed")
    eq(worldApi.set, sets, "the map was not touched")
    Options.set("unexplored", false)
    -- The strip is not among the core HUD's pieces: nobody asks whether it is wanted.
    Trip.view = {}
    counted.follower = 0
    CoreHud.syncAll()
    eq(counted.follower, 0, "the trip strip is not registered")
    Trip.view = nil
end)

test("with the module off, every wrapper passes straight through: the game's function runs and its answer is returned", function()
    local mark = {}
    for _, name in ipairs(WORLD_MAP_FUNCTIONS) do mark[name] = ran[name] or 0 end
    local drawn = 0
    for _, name in ipairs({ "DrawTextureScaledColor", "DrawTextureScaledAspect", "DrawText", "DrawTextCentre", "DrawLine" }) do
        map.javaObject[name] = function() drawn = drawn + 1 end
    end
    map.dragging, map.dragMoved = true, false
    MapLayer.hits = { { x1 = 0, y1 = 0, x2 = 500, y2 = 500, target = Targets.point(10, 10) } }
    local answers = {
        ShowWorldMap = ISWorldMap.ShowWorldMap(0), onConfirmForget = ISWorldMap.onConfirmForget(map, { internal = "YES" }), close = ISWorldMap.close(map),
        prerender = ISWorldMap.prerender(map), onRightMouseUp = ISWorldMap.onRightMouseUp(map, 10, 10), onMouseUp = ISWorldMap.onMouseUp(map, 10, 10),
        onKeyRelease = ISWorldMap.onKeyRelease(map, Keyboard.KEY_ESCAPE), onKeyPress = ISWorldMap.onKeyPress(map, Keyboard.KEY_ESCAPE),
        isKeyConsumed = ISWorldMap.isKeyConsumed(map, Keyboard.KEY_ESCAPE), onMouseDown = ISWorldMap.onMouseDown(map, 10, 10),
        onJoypadDown = ISWorldMap.onJoypadDown(map, Joypad.AButton, {}),
    }
    for _, name in ipairs(WORLD_MAP_FUNCTIONS) do
        eq(answers[name], "game:" .. name, name .. " gives the game's answer")
        eq(ran[name], mark[name] + 1, name .. ": the game's function ran once")
    end
    eq(ISMiniMapInner.prerender(mini), "game:mini.prerender") eq(ISMiniMapInner.onRightMouseUp(mini, 5, 5), "game:mini.onRightMouseUp")
    eq(drawn, 0, "nothing of the module is drawn on the maps")
    eq(map.mapSearch, nil, "no panel came back with a frame") eq(map.mapDock, nil)
    eq(worldApi.bools.HideUnvisited, false, "and the map's value is not touched")
    eq(getPlayerContextMenu(0):isVisible(), false, "no menu of the module opened")
    MapLayer.hits = {}
end)

-- (d) Switched on again in the same session ----------------------------------------------------------------------------------------
test("switched on again in the same session: the handlers are back once, the strip, the setting's watcher and the route's hook too", function()
    switch.map = true
    boot()
    eq(Features.on("map"), true, "the module is on again")
    eq(offRuns, 1, "Feature.off did not run again")
    local d = delta()
    local expect = { OnFillWorldObjectContextMenu = 1, OnFillInventoryObjectContextMenu = 1, OnObjectAboutToBeRemoved = 1, OnTickEvenPaused = 2, OnSave = 1,
        OnDisconnect = 1, OnPlayerDeath = 1, OnEnterVehicle = 1, OnExitVehicle = 1, OnKeyPressed = 1 }
    for _, name in ipairs(EVENTS) do eq(d[name], expect[name] or 0, name .. " handlers, once") end
    -- The game's start, which the runtime runs for a module that is on (what the module put back out of the game's state it puts in
    -- again here).
    Trip.view = {}
    counted.follower = 0
    Feature.gameStart()
    eq(counted["Game.start"] ~= nil, true, "the module started its world")
    eq(counted.follower ~= nil and counted.follower >= 1, true, "the trip strip is registered again on the core HUD and asked whether it is wanted")
    Trip.view = nil
    eq(type(Route.onCleared), "function", "the route's clear hook is back")
    -- The handlers do their work, once each.
    counted["Game.save"], counted.savedFor, counted["Game.tick"], counted["Watch.removed"], counted["Route.calculate"] = 0, "", 0, 0, 0
    fire("OnSave") eq(counted["Game.save"], 1, "one save for OnSave") eq(counted.savedFor, "game saved;")
    fire("OnDisconnect") eq(counted["Game.save"], 2) eq(counted.savedFor, "game saved;disconnected;")
    fire("OnPlayerDeath", player) eq(counted["Game.save"], 3, "a death") eq(counted.savedFor, "game saved;disconnected;death;")
    fire("OnTickEvenPaused") eq(counted["Game.tick"], 1, "the module's frame ran once")
    fire("OnObjectAboutToBeRemoved", {}) eq(counted["Watch.removed"], 1)
    driving = false
    fire("OnEnterVehicle", player) eq(counted["Route.calculate"], 1, "the trip is worked out again on getting in")
    fire("OnExitVehicle", player) eq(counted["Route.calculate"], 2, "and on getting out")
    driving = true
    -- The search key opens the map with the field ready, for the player who pressed it.
    eq(Options.set("key", 33), true)
    counted["Install.openMap"] = 0
    fire("OnKeyPressed", 33) eq(counted["Install.openMap"], 1, "the key was taken once")
    fire("OnKeyPressed", 34) eq(counted["Install.openMap"], 1, "another key is not the search key")
    Options.set("key", 0)
    -- The wrappers act again; the panels come back with the map.
    showMap()
    eq(map.mapSearch ~= nil and map.mapDock ~= nil, true, "the map has its panels again")
    ran.prerender = 0
    frame()
    eq(ran.prerender, 1, "the game's prerender ran once, not twice")
    eq(worldApi.bools.HideUnvisited, true, "the map hides what is not discovered, as the setting says")
    -- The setting is followed again: the full map shows everything, and the game's own value is what is put back on the next off.
    eq(Options.set("unexplored", true), true)
    eq(worldApi.bools.HideUnvisited, false, "the full map shows what is not discovered") eq(miniApi.bools.HideUnvisited, false, "also on the minimap")
    eq(Options.set("unexplored", false), true)
    eq(worldApi.bools.HideUnvisited, true) eq(miniApi.bools.HideUnvisited, true)
    -- The first world is again the one that was: the module is off once more, and what it changed is put back once more.
    switch.map = false
    boot()
    eq(offRuns, 2, "off once more")
    eq(map.mapSearch, nil, "the panels are gone again") eq(map.mapDock, nil)
    eq(#map.childrenInOrder, 0, "and off the map")
    eq(Route.onCleared, nil)
end)

test("switching the module off after a trip was paused gives the world map the zoom it had before the trip", function()
    switch.map = true
    boot()
    Feature.gameStart()
    worldApi.zoom, miniApi.zoom = 16, 18
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 300, y = 10 })
    showMap()
    frame()
    T.near(worldApi.zoom, 17.5, 1e-9, "the trip took the world map's zoom")
    Route.pause()
    frame()
    switch.map = false
    boot()
    T.near(worldApi.zoom, 16, 1e-9, "the world map's own zoom is back")
    T.near(miniApi.zoom, 18, 1e-9, "and the minimap's")
end)

test("ahead: zoom reacts to a real turn, releases both panels, and never fights a drag or a manual zoom", function()
    switch.map = true
    boot()
    Feature.gameStart()
    Route.clear() Route.resetUndo()
    worldApi.zoom, miniApi.zoom = 18, 18
    driving = true
    local stop = { id = 1, name = "East", x = 300, y = 200 }
    local leg = { pts = { 10, 10, 300, 10, 300, 200 }, roads = {
        { from = 1, to = 2, street = { name = "A" } }, { from = 2, to = 3, street = { name = "B" } } },
        startGap = 0, endGap = 0, stop = stop, length = 480 }
    Route.plan = { active = true, stops = { stop }, vias = {}, avoid = {} }
    Route.legs, Trip.playerNum = { leg }, 0
    showMap()
    local function at(x)
        assert(Trip.update(x, 10, 0))
        Install.follow(map)
    end
    at(100)
    eq(worldApi.zoom, 17.5) eq(miniApi.zoom, 17.5)
    -- The live world panel clamps a requested 18.5 to 18. Only the player can cancel following.
    local original, requests = worldApi.setZoom, 0
    function worldApi:setZoom(value)
        requests = requests + 1
        original(self, math.min(value, 18))
    end
    at(230)
    eq(worldApi.zoom, 18) eq(miniApi.zoom, 18.5)
    at(229)
    eq(requests, 1, "do not keep requesting the unreachable value")
    at(100)
    eq(worldApi.zoom, 17.5, "open up again after the turn, even when the panel clamped the close zoom")
    eq(miniApi.zoom, 17.5)
    worldApi.setZoom = original
    at(230)
    eq(worldApi.zoom, 18.5) eq(miniApi.zoom, 18.5)
    at(229)
    eq(worldApi.zoom, 18.5, "no oscillation at the boundary")
    worldApi.zoom = 19
    at(100)
    eq(worldApi.zoom, 19, "manual zoom sticks") eq(miniApi.zoom, 17.5)
    Trip.zoomWithSpeed = false
    Install.follow(map)
    eq(worldApi.zoom, 19, "manual zoom not restored over") eq(miniApi.zoom, 18, "minimap released on toggle")
    Trip.zoomWithSpeed = true
    at(100)
    eq(worldApi.zoom, 17.5)
    map.dragging, map.dragMoved = true, true
    at(240)
    eq(Trip.follow, false) eq(worldApi.zoom, 17.5, "browsing") eq(miniApi.zoom, 18.5)
    map.dragging, map.dragMoved = false, false
    Trip.follow, map.playerNum = true, 1
    at(250)
    eq(worldApi.zoom, 17.5, "another player's map")
    map.playerNum = 0
    local mode = Route.env.driving
    driving, Route.env.driving = false, function() return false end
    at(250)
    eq(miniApi.zoom, 17.5, "50 tiles away on foot is still a long stretch")
    at(280)
    eq(miniApi.zoom, 18.5, "20 tiles away on foot")
    driving, Route.env.driving = true, mode
    miniApi.zoom = 20
    Route.plan.active = false
    Install.follow(map)
    eq(miniApi.zoom, 20, "unobserved manual change survives trip end") eq(worldApi.zoom, 19)
    switch.map = false
    boot()
end)

test("a dense map menu yields, follows the same hit, and lets go when its view or menu goes away", function()
    switch.map = true
    boot()
    Feature.gameStart()
    Route.clear() Route.resetUndo()
    showMap()
    MapLayer.hits = {}
    local Roads = require "SecondNature/Map/Roads"
    local pts = {}
    for i = 0, 1200 do
        pts[#pts + 1] = 4970 + i / 20
        pts[#pts + 1] = 5000
    end
    Roads.build({ { name = "Center", width = 6, pts = pts } })
    local edge = assert(Roads.at(5000, 5000, 10))
    local menu = getPlayerContextMenu(0)
    local function click()
        eq(ISWorldMap.onRightMouseUp(map, 600, 450), true)
        eq(menu:isVisible(), true)
        eq(#menu.options, 1, "a working label, not a synchronous scan")
        eq(menu.options[1].onSelect, nil)
    end
    local function progress()
        for _ = 1, 16 do fire("OnTickEvenPaused") fire("OnPostUIDraw") end
    end
    click()
    progress()
    local ctx = menu.options[1].param1
    eq(ctx.road, edge)
    eq(ctx.target.name, "Center")
    click()
    local toX = worldApi.uiToWorldX
    worldApi.uiToWorldX = function() return 5001 end
    progress()
    worldApi.uiToWorldX = toX
    eq(menu:isVisible(), false, "the view moved")
    click()
    local pending = menu.options[1]
    local other = ISContextMenu.get(0, 5, 5):addOption("Other")
    eq(pending, other, "the option table itself is reused")
    progress()
    eq(#menu.options, 1)
    eq(menu.options[1].name, "Other", "the game reused the menu")
    click()
    map:close()
    showMap()
    progress()
    eq(menu:isVisible(), false, "the same map was reopened")

    -- The Plan tab's proposal has the same wait, tied to its own row.
    local Travel = require "SecondNature/Map/Travel"
    local stop = { id = 1, name = "End", x = 5100, y = 5000, z = 0 }
    Route.plan = { active = true, stops = { stop }, vias = {}, avoid = {}, areas = {} }
    Route.legs = { { stop = stop, length = 120, startGap = 0, endGap = 0, roads = {}, direct = true } }
    Route.length = 120
    for _ = 1, Travel.OFF_TIMES do Travel.leftRoute(5000, 5000) end
    local dock = map.mapDock
    dock:chooseTab("plan")
    dock:sync()
    local index, tag = nil, require("SecondNature/Map/Words").t("offProposalTag")
    for i, row in ipairs(dock.list.rows) do if row.sub == tag then index = i end end
    assert(index and dock.list:openMenu(index))
    eq(#menu.options, 1)
    dock:chooseTab("navigate")
    dock:chooseTab("plan")
    progress()
    eq(menu:isVisible(), false, "the old tab's answer did not arrive")
    dock:sync()
    assert(dock.list:openMenu(index))
    progress()
    eq(menu.options[2].target.id, "soft")
    menu:closeAll()
    switch.map = false
    boot()
end)

test("nothing the module does faulted, except the one wrapper this spec made fail on purpose", function()
    local others, deliberate = {}, 0
    for _, line in ipairs(game.console) do
        if string.find(line, "guard.fault", 1, true) then
            if string.find(line, "site=map:onMouseUp", 1, true) then deliberate = deliberate + 1 else others[#others + 1] = line end
        end
    end
    eq(#others, 0, others[1])
    eq(deliberate, 1, "the wrapper that failed on purpose was logged once")
end)

T.finish()
