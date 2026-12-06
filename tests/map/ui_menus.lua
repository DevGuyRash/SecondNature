-- Every menu the module builds, as the player meets it: opened through the module's own path (Actions.open, the dock's buttons and
-- rows, the search field's chips and results) over the core's context-menu double, in the states that give them the most options.
-- The rules (from the request): every option has an icon, and no two options of one menu or of one submenu share one. The core's
-- menu keeps them with a ladder where a module names none or names one twice, so what is asserted is the FINAL menu: each option as
-- the game's menu holds it. Opening a map, a dock, a search field, a dialog or a menu never pauses the game or changes its speed:
-- nothing here reaches the game's speed controls or its paused message (the sources are read for it in ui_no_pause).
--   lua5.1 tests/map/ui_menus.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

T.quietLog()
local game = T.installGame({})
local D = T.ui()
local px, py = 100, 10
T.localPlayer({ getX = function() return px end, getY = function() return py end })
getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
getClimateManager = function() return nil end
getSandboxOptions = function() return { getOptionByName = function() return nil end } end
getTimestamp = function() return 1700000000 end
WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }

local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Roads = require "SecondNature/Map/Roads"
local World = require "SecondNature/Core/World/Buildings"
local Items = require "SecondNature/Map/Items"
local Places = require "SecondNature/Map/Places"
local Picked = require "SecondNature/Map/Picked"
local Packs = require "SecondNature/Map/Packs"
local Query = require "SecondNature/Map/Query"
local Options = require "SecondNature/Map/Options"
local Work = require "SecondNature/Core/Runtime/Work"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local Actions = require "SecondNature/Map/UI/Actions"
local Targets = require "SecondNature/Map/UI/Targets"
local FilterMenu = require "SecondNature/Map/UI/FilterMenu"
local SearchBox = require "SecondNature/Map/UI/SearchBox"
local Dock = require "SecondNature/Map/UI/Dock"
Actions.install()
Game.ready, Game.loaded = true, true

-- The world these menus are about: a small town with its roads, shops and a saved place, a route of two stops going, the first
-- thing picked.
T.index()
Route.env = { position = function() return px, py end, driving = function() return true end }
Trip.env = { now = function() return 0 end, arrive = function() return 15 end }
T.town2()
Route.clear() Route.resetUndo()
Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
local place = Places.add("Camp", 20, 30, 0, "map_star")
local building = World.buildings[1]
local edge = Roads.at(200, 100, 10)

-- Every option of the menu and of the submenus below it, each with the menu it is in.
local function walk(menu, visit)
    for _, option in ipairs(menu.options) do
        visit(menu, option)
        if option.subOption then walk(menu:getSubMenu(option.subOption), visit) end
    end
end
-- The rules about icons, checked over a whole opened menu: every option has one, no two in one menu share one.
local function iconsOk(menu, label)
    local seen = 0
    local function unique(m, path)
        local named = {}
        for _, option in ipairs(m.options) do
            seen = seen + 1
            assert(option.iconTexture ~= nil, label .. ": '" .. tostring(option.name) .. "' carries an icon (in " .. path .. ")")
            local name = option.iconTexture:getName()
            assert(not named[name], label .. ": '" .. tostring(option.name) .. "' shares icon " .. tostring(name) .. " with '" .. tostring(named[name]) .. "' (in " .. path .. ")")
            named[name] = option.name
            if option.subOption then unique(m:getSubMenu(option.subOption), path .. " > " .. tostring(option.name)) end
        end
    end
    unique(menu, "the menu")
    return seen
end
-- Points at every submenu worked out as it is pointed at, lets the work finish, and looks at what came of it.
local function settle(menu)
    walk(menu, function(inside, option)
        if option.onHighlight then inside:highlight(option, true) end
    end)
    for _ = 1, 40 do Work.tick(5, 5) end
end
local function check(label, entries, ctx)
    D.reset_all()
    ctx = ctx or {}
    ctx.surface = ctx.surface or "map"
    local menu = Actions.open(entries, ctx, 10, 10)
    assert(menu, label .. ": the menu opened")
    settle(menu)
    -- (A submenu filled by the work above replaced its one "working" line: the final menu is what is looked at.)
    local count = iconsOk(menu, label)
    assert(count >= 1, label .. ": something to choose")
    return menu, count
end

-- The right-click menus of the world map and of the card, for what is pointed at ----------------------------------------------------------
test("the map's menu, on a point on a road, on a saved place, a building and a stop: every option has an icon, none shared in a menu", function()
    check("the map on a road", Actions.map, { target = Targets.point(200, 100), x = 200, y = 100, road = edge })
    check("the map on a saved place", Actions.map, { target = Targets.saved(place), x = 20, y = 30 })
    check("the map on a building", Actions.map, { target = Targets.building(building), x = 5, y = 5 })
    check("the map on a stop", Actions.map, { target = Targets.stop(Route.plan.stops[1]), x = 300, y = 10 })
    -- With a part of a stretch begun, and a stretch with a choice made on it.
    Actions.partFrom = { key = Roads.keyOf(edge), x = 150, y = 100 }
    check("the map on a road with a part begun", Actions.map, { target = Targets.point(250, 100), x = 250, y = 100, road = edge })
    Actions.partFrom = nil
    Route.chooseRoad(edge, "use", "E")
    check("the map on a chosen road", Actions.map, { target = Targets.point(200, 100), x = 200, y = 100, road = edge })
    Route.chooseRoad(edge, nil)
    check("the card of a place", Actions.place, { surface = "card", target = Targets.point(200, 100), x = 200, y = 100 })
end)

test("the route's menu, running and not, and the turn rules' menu: every option has an icon, none shared in a menu", function()
    check("the route", Actions.routeChildren(), { surface = "card" })
    Route.start()
    check("the route, followed", Actions.routeChildren(), { surface = "navigate" })
    check("the turn rules", Actions.turnChildren(), { surface = "navigate" })
    Route.pause()
    -- Rules that cannot be read, kept as saved: the menu says so first.
    Route.plan.turns = { turn = -1 }
    check("the turn rules that cannot be read", Actions.turnChildren(), { surface = "trip" })
    Route.plan.turns = nil
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
end)

test("a saved route's menu, the picked list's menu and the results' menus: every option has an icon, none shared in a menu", function()
    Route.plan.name = "Trip"
    local copy = Route.export()
    Places.saveRoute("Trip", copy)
    local saved = Places.findRoute("Trip")
    check("a saved route", Actions.savedRouteMenu(saved), { surface = "results" })
    check("the route's menu with a saved route", Actions.routeChildren(), { surface = "card" })
    Picked.clear()
    Picked.addAll({ { key = "saved:1", kind = "saved", id = place.id, title = "Camp", x = 20, y = 30 } })
    check("what is picked", Actions.picked, { surface = "picked" })
    check("an item found", Actions.item, { surface = "results", group = Items.byName["Nails"] })
    check("a setting found", Actions.settingMenu("pins"), { surface = "results" })
    check("a setting found, a choice", Actions.settingMenu("log"), { surface = "results" })
    check("a setting found, a switch", Actions.settingMenu("labels"), { surface = "results" })
    check("a saved search", Actions.savedSearch({ name = "axes", query = "axe" }), { surface = "results" })
    check("a sentence's lines", Actions.explainActions({ "The roads could not be read from the game, so searches wait for them." }), { surface = "results" })
    Picked.clear()
    Places.removeRoute("Trip")
end)

test("a recipe's, a source's and a profile's menu: every option has an icon, none shared in a menu", function()
    check("a recipe", Actions.recipeMenu({ build = false, outs = "Base.Hammer", ins = "Base.Nails|Base.Hammer" }, function() end), { surface = "results" })
    check("a recipe with nothing made", Actions.recipeMenu({ build = true, outs = "", ins = "" }, function() end), { surface = "results" })
    for _, state in ipairs({ "ok", "absent", "unapproved", "incompatible", "quarantined", "error" }) do
        Packs.providers.survey = { id = "survey", state = state, why = "build", cols = state == "ok" and { n = 3 } or nil, refused = state == "unapproved" and "unapproved" or nil,
            manifest = { version = 7, schema = 1, retention = 30, access = "personal use", attribution = "The Survey volunteers", license = "CC BY-SA 4.0",
            lineage = "Hand-surveyed", unsupported = { "fluids" }, name = "Survey" } }
        Packs.ledger.survey = { mod = "SurveyPack", workshop = "123", since = 1700000000 - 12 * 86400, read = 1700000000 - 3 * 86400, access = "personal use" }
        check("a source " .. state, Actions.sourceMenu("survey"), { surface = "results" })
    end
    Packs.providers.survey, Packs.ledger.survey = nil, nil
    Options.profiles = { { name = "Mine", uid = "p1", values = { pins = 30 } } }
    Options.profilesLoaded = true
    check("a profile", Actions.profileMenu(Options.profiles[1]), { surface = "results" })
    Options.profiles = {}
end)

-- The search field's menus ------------------------------------------------------------------------------------------------------------
test("the search field's + Filter, condition and result menus: every option has an icon, none shared in a menu", function()
    local tree = Query.parse("nails")
    local job = { facets = { kind = { item = 3, place = 2 }, cat = { Tool = 1, Material = 2 }, mod = { base = 5 }, state = { ok = 1 } }, none = {}, labels = { Tool = "Tool", Material = "Material" } }
    check("+ Filter", FilterMenu.add(tree, job, function() end), { surface = "results" })
    Places.list = { { name = "Camp", x = 1, y = 1, tags = { "a", "b" }, folder = "north" } }
    check("+ Filter with saved places", FilterMenu.add(tree, job, function() end), { surface = "results" })
    Places.list = { place }
    for _, text in ipairs({ "nails", "nails cat:tool", "-nails", "nails | hammer" }) do
        local t2 = Query.parse(text)
        for _, part in ipairs(Query.parts(t2)) do check("the condition " .. part.text, FilterMenu.part(t2, part, function() end), { surface = "results" }) end
    end
    local allof = Query.parse("allof(hammer, nails)")
    if allof and allof.op == "allof" then check("an all-of query", FilterMenu.allOf(allof, function() end), { surface = "results" }) end
end)

-- The dock and Navigate: the menus of its buttons and its rows -----------------------------------------------------------------------------------
test("the dock's buttons and rows, in the trip view and Navigate: every option has an icon, none shared in a menu", function()
    D.reset_all()
    local map = ISPanel:new(0, 0, 1200, 900)
    map:initialise() map:instantiate()
    map.playerNum = 0
    local dock = Dock:new(map)
    dock:initialise()
    map:addChild(dock)
    local function viewsMenus(what)
        dock.version = nil
        dock:sync()
        for _, b in ipairs(dock.buttons) do
            if b:isVisible() and b.open then
                D.resetMenus()
                b.open(100, 300)
                local menu = getPlayerContextMenu(0)
                assert(menu:isVisible(), what .. ": the '" .. tostring(b.title) .. "' menu opened")
                settle(menu)
                iconsOk(menu, what .. ": " .. tostring(b.title))
            end
        end
        local list = dock.list
        for i, row in ipairs(list.rows) do
            if row.menu then
                D.resetMenus()
                list:openMenu(i)
                local menu = getPlayerContextMenu(0)
                if menu:isVisible() then
                    settle(menu)
                    iconsOk(menu, what .. ": the row '" .. tostring(row.title) .. "'")
                end
            end
        end
    end
    viewsMenus("the trip view")
    Route.start()
    Trip.update(100, 10, 0)
    dock.nav = true
    viewsMenus("Navigate")
    dock.nav = false
    -- A card: a saved place, a building, a container's.
    local Select = require "SecondNature/Map/UI/Select"
    Select.playerNum = 0
    Select.target(Targets.saved(place))
    for _ = 1, 20 do Work.tick(5, 5) end
    viewsMenus("the card of a saved place")
    Select.target(Targets.building(building))
    for _ = 1, 100 do Work.tick(5, 5) end
    viewsMenus("the card of a building")
    Select.clear()
    Route.pause()
end)

test("the search field's results: the menu of each kind of result has an icon on every option, none shared", function()
    D.reset_all()
    local map = ISPanel:new(0, 0, 1200, 900)
    map:initialise() map:instantiate()
    map.playerNum = 0
    local box = SearchBox:new(map)
    box:initialise()
    map:addChild(box)
    for _, text in ipairs({ "nails", "camp", "kitchen", "pins" }) do
        box.entry:setText(text)
        local Search = require "SecondNature/Map/Search"
        local job = Search.job(text, 0, 0, 20, { settings = {}, known = Game.known, knownBuilding = Game.discovered(), now = 100 })
        for _ = 1, 10000 do if job.step() then break end end
        box:show(text, job, 0)
        for i, row in ipairs(box.list.rows) do
            if row.menu then
                D.resetMenus()
                box.list:openMenu(i)
                local menu = getPlayerContextMenu(0)
                if menu:isVisible() then
                    settle(menu)
                    iconsOk(menu, "the result '" .. tostring(row.title) .. "' of " .. text)
                end
            end
        end
    end
end)

-- Long lists --------------------------------------------------------------------------------------------------------------------------------
-- A menu holds as many options as it has distinct icons: the lists of the module that have no bound (saved routes, the stops to start
-- from, folders) go through the core menu's overflow, so the sixtieth option has its own icon like the first, and none repeats.
test("sixty saved routes, sixty stops to start from and sixty folders: every option in every menu and submenu has an icon, none repeats", function()
    local many = 60
    local saved = {}
    for i = 1, many do
        local stops = { { id = 1, name = "From " .. i, x = 10, y = 10 } }
        for n = 2, many do stops[n] = { id = n, name = "Stop " .. n, x = 10 + n, y = 10 } end
        saved[i] = { name = "Route " .. i, stops = stops, vias = {}, avoid = {}, prefer = {}, areas = {}, nextId = many + 1 }
    end
    local routes, list, hidden = Places.routes, Places.list, Places.hiddenFolders
    Places.routes = saved
    local menu, count = check("the route's menu with sixty saved routes", Actions.routeChildren(), { surface = "card" })
    -- Every saved route is somewhere in the menu: none was dropped to make room.
    local found = 0
    walk(menu, function(_, option) if tostring(option.name):find("^Route %d+  %(") then found = found + 1 end end)
    eq(found, many, "all sixty saved routes are offered")
    check("a saved route with sixty stops", Actions.savedRouteMenu(saved[1]), { surface = "results" })
    Places.routes = routes
    Places.list = {}
    for i = 1, many do Places.list[i] = { id = i, name = "Place " .. i, x = i, y = i, z = 0, icon = "map_star", folder = "Folder " .. i } end
    Places.hiddenFolders = {}
    local function folders(label, entries, ctx)
        local opened = check(label, entries, ctx)
        local n = 0
        walk(opened, function(_, option) if tostring(option.name):find("^Folder %d+$") then n = n + 1 end end)
        eq(n, many, label .. ": all sixty folders are offered")
    end
    folders("the place's menu with sixty folders", Actions.place, { surface = "card", target = Targets.saved(Places.list[1]), x = 1, y = 1 })
    folders("the map's layers with sixty folders", Actions.map, { target = Targets.point(200, 100), x = 200, y = 100, road = edge })
    Places.list, Places.hiddenFolders = list, hidden
    eq(count > 0, true)
end)

-- Nothing opened above touched the game's speed -------------------------------------------------------------------------------------------
test("nothing the map, the dock, the field, a dialog or a menu does touches the game's speed or shows its paused message", function()
    D.reset_all()
    -- A dialog of the module's (a question and a prompt), opened and answered.
    local confirmed = 0
    Actions.ask.confirm("test.confirm", "Sure?", function() confirmed = confirmed + 1 end)
    D.key(Keyboard.KEY_RETURN)
    eq(confirmed, 1)
    local prompt = Actions.ask.text("test.ask", "Name it", "x", function() end)
    prompt.entry:type("y")
    D.key(Keyboard.KEY_ESCAPE)
    Actions.ask.tell("test.tell", "Done")
    D.key(Keyboard.KEY_RETURN)
    -- (D keeps these from the start of the spec: every menu, the dock and the field above are counted too.)
    eq(D.speedTouched, nil, "nothing touched the game's speed")
    eq(D.pausedMessage, nil, "nothing showed the paused message")
end)

T.finish()
