-- Connects the map module to the game's own screens and events. Native behaviour is called through except where the module
-- handles the input itself (Escape while a panel is open, a click on one of its pins, the controller's free A button on the
-- map). Everything is put in through Core/Runtime/Hooks under the module id "map", from Feature.install (nothing happens at
-- load), so a module that is switched off has no wrapper effect and no handler; `Install.off` puts back what the module
-- changed in the game's own state. A wrapper that consumes input returns without calling the next function (Hooks.wrap).
-- Every player is the event's: a menu event gives its player number, the world map has `map.playerNum`, a key event is the
-- player at the controls (Settings.onKey gives the body), and the one route follower is `Trip.playerNum`.
local Log = require "SecondNature/Core/Runtime/Log"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Settings = require "SecondNature/Core/Data/Settings"
local Body = require "SecondNature/Core/Body/Body"
local Num = require "SecondNature/Core/Lang/Num"
local Options = require "SecondNature/Map/Options"
local log = Log.module("map")
local Install = {}

-- What the game's screens and the module's parts give, required when the module installs (the UI files need the game).
local Game, Route, Trip, Watch, Vehicles, Cars, Memory, Items, World, Picked
local Select, MapLayer, SearchBox, Dock, TripHud, Actions
local Menu, Rows, Words
local bound = false
local switchedOff = false
local function bind()
    if bound then return end
    Game = require "SecondNature/Map/Game"
    Route = require "SecondNature/Map/Route"
    Trip = require "SecondNature/Map/Trip"
    Watch = require "SecondNature/Map/Watch"
    Vehicles = require "SecondNature/Map/Vehicles"
    Cars = require "SecondNature/Core/World/Vehicles"
    Memory = require "SecondNature/Core/World/Memory"
    Items = require "SecondNature/Map/Items"
    World = require "SecondNature/Core/World/Buildings"
    Picked = require "SecondNature/Map/Picked"
    Select = require "SecondNature/Map/UI/Select"
    MapLayer = require "SecondNature/Map/UI/MapLayer"
    SearchBox = require "SecondNature/Map/UI/SearchBox"
    Dock = require "SecondNature/Map/UI/Dock"
    TripHud = require "SecondNature/Map/UI/Hud"
    Actions = require "SecondNature/Map/UI/Actions"
    Menu = require "SecondNature/Core/UI/Menu"
    Rows = require "SecondNature/Core/UI/Kit/Rows"
    Words = require "SecondNature/Map/Words"
    bound = true
end

local function t(id, ...) return Words.t(id, ...) end

-- Whether the player of this map (or minimap) is in a world: the map can also be shown from the main menu.
local function inGame(owner)
    local num = owner and owner.playerNum or 0
    return MainScreen.instance ~= nil and MainScreen.instance.inGame == true and getSpecificPlayer(num) ~= nil
end

-- A context for the core Menu: the module's, with the player of the event.
local function contextFor(ctx, playerNum)
    ctx = ctx or {}
    ctx.module, ctx.playerIndex = "map", playerNum
    return ctx
end

-- The entry lists Actions gives (names of the former code; where the UI changes them, this is the one place that follows).
local function entries(kind)
    if kind == "route" then return Actions.routeChildren() end
    return Actions[kind]
end

-- Opening the map ------------------------------------------------------------

-- Goes through the native toggle so light, sandbox and animation rules apply;
-- `pending` is applied when the map really appears.
local pending = nil

local function settle(ok, result)
    local p = pending
    pending = nil
    if p then log:event("map.open.done", { ok = ok, result = result, ms = Clock.now() - p.clock }) end
end

-- The game may refuse (too dark, interrupted); say so rather than leave it open.
-- Only time the game ran counts (the clock stands still while it is paused).
function Install.expire()
    if not pending then return end
    if Clock.now() - pending.clock > 8000 then settle(false, "the map never opened") end
end

local function applyPending()
    local p = pending
    if not p then return end
    if p.fn then p.fn() end
    if p.x then Install.centerOn(p.x, p.y) end
    if p.search then
        local box = ISWorldMap_instance.mapSearch
        if box then box:open() end
    end
    settle(true, "map open")
end

-- Opens the world map for a player (the one at the controls when none is given), then centres it, runs `fn` and opens the
-- search field as asked.
function Install.openMap(x, y, fn, search, playerNum)
    if pending then settle(false, "replaced by another request") end
    if playerNum == nil then
        local body = Body.fromInput()
        playerNum = body and body.num or 0
    end
    log:event("map.open", { x = x, y = y, search = search or nil, player = playerNum })
    pending = { x = x, y = y, fn = fn, search = search, clock = Clock.now(), playerNum = playerNum }
    local map = ISWorldMap_instance
    if map and map:isVisible() then
        -- The one world map belongs to the player who has it open: another player's request takes it over (it closes and shows again for
        -- the requester, whose request is applied as it appears); it is not answered "open" and applied to someone else's screen.
        if map.playerNum == nil or map.playerNum == playerNum then applyPending() return "already open" end
        log:event("map.handover", { from = map.playerNum, to = playerNum })
        map:close()
        ISWorldMap.ToggleWorldMap(playerNum)
        return "opening"
    end
    if not ISWorldMap.IsAllowed() then
        settle(false, "AllowWorldMap is off")
        return false, "map not allowed"
    end
    ISWorldMap.ToggleWorldMap(playerNum)
    return "opening"
end

-- Looking at something else is browsing: the map stops following until asked again.
function Install.centerOn(x, y)
    local map = ISWorldMap_instance
    if not (map and map:isVisible()) then return end
    if Trip.follow and (Trip.playerNum == nil or Trip.playerNum == map.playerNum) then Trip.follow = false end
    if map.mapAPI:getZoomF() < 16.5 then map.mapAPI:setZoom(16.5) end
    map.mapAPI:centerOn(x, y)
end

function Install.showTrip()
    local map = ISWorldMap_instance
    if map and map.mapDock then map.mapDock:showTrip() end
end

function Install.nearestFuel()
    local Names = require "SecondNature/Map/Names"
    -- Every argument passed (the Kahlua trap in docs/developing.md).
    Select.rooms(t("cat_fuel"), Names.categories[1].rooms, Names.categories[1].icon, nil, function(sel)
        local first = sel.list[1]
        if first then Install.centerOn(first.building.cx, first.building.cy) end
    end, nil)
end

-- The world map --------------------------------------------------------------

local function attach(map)
    if map.mapDock or not Options.get("search") then return end
    map.mapSearch = SearchBox:new(map)
    map.mapSearch:initialise()
    map:addChild(map.mapSearch)
    map.mapDock = Dock:new(map)
    map.mapDock:initialise()
    map:addChild(map.mapDock)
    map.mapDock:setVisible(false)
    log:detail("map", { what = "panels attached", width = map.width, height = map.height })
end

-- A key whose press a list took: its release is the list's too, even once the list has let the keyboard go (Escape).
local held = {}

local function mapMenu(map, x, y, append)
    local r = MapLayer.contextJob(map, x, y)
    r.ctx, r.entries, r.append = contextFor(r.ctx, map.playerNum), entries("map"), append
    Actions.roadMenu(map, x + map:getAbsoluteX(), y + map:getAbsoluteY(), r)
end

local function wrapMap()
    local map = ISWorldMap
    local function wrap(name, wrapper) Hooks.wrap("map", map, name, wrapper, { id = "map." .. name }) end

    wrap("ShowWorldMap", function(nextFn, ...)
        nextFn(...)
        local shown = ISWorldMap_instance
        if not (shown and shown:isVisible()) or not inGame(shown) then return end
        Log.guard("map.show", function()
            Actions.cancelRoadMenu()
            attach(shown)
            log:event("map", { what = "opened", player = shown.playerNum })
            Select.refresh()
            applyPending()
        end)
    end)

    -- The map's Forget empties what is known of the world: the route's stretches are worked out again.
    if type(map.onConfirmForget) == "function" then
        wrap("onConfirmForget", function(nextFn, self, button, ...)
            local result = nextFn(self, button, ...)
            if button and button.internal == "YES" then Log.guard("map.forget", MapLayer.forgetKnown) end
            return result
        end)
    end

    wrap("close", function(nextFn, self)
        Log.guard("map.close", function()
            Actions.cancelRoadMenu()
            if self.mapSearch then self.mapSearch:close() end
            if inGame(self) then log:event("map", { what = "closed", player = self.playerNum }) end
        end)
        return nextFn(self)
    end)

    wrap("prerender", function(nextFn, self)
        nextFn(self)
        if not inGame(self) then return end
        Log.guard("map.reveal", Install.revealCheck)
        Log.guard("map.follow", Install.follow, self)
        Log.guard("map.attach", attach, self)
        Log.guard("map.draw", MapLayer.draw, self)
        local on = Options.get("search") == true
        if self.mapSearch and self.mapSearch:isVisible() ~= on then
            self.mapSearch:close()
            self.mapSearch:setVisible(on)
        end
        if self.mapDock then
            if on then Log.guard("map.dock", self.mapDock.sync, self.mapDock) else self.mapDock:setVisible(false) end
        end
        -- The bar of picked results goes with the search field.
        if not on and self.mapSearch and self.mapSearch.bar then self.mapSearch.bar:setVisible(false) end
    end)

    wrap("onRightMouseUp", function(nextFn, self, x, y)
        local editing = self.symbolsUI and self.symbolsUI.currentTool ~= nil
        local result = nextFn(self, x, y)
        local developer = getDebug() or (isClient() and getAccessLevel() == "admin")
        if editing or result == true and not developer then return result end
        if not inGame(self) or not Options.get("search") then return result end
        Log.guard("map.menu", mapMenu, self, x, y, developer)
        return true
    end)

    -- A click on one of the module's pins is its own: the map's click does not run.
    wrap("onMouseUp", function(nextFn, self, x, y)
        local clicked = self.dragging and not self.dragMoved and not (self.symbolsUI and self.symbolsUI.currentTool) and not self.mouseOverPrintMedia and not self.mouseOverStashMap
        local typing = self.mapSearch and self.mapSearch:isTyping()
        if clicked and inGame(self) then
            local handled = false
            Log.guard("map.click", function()
                if typing then self.mapSearch.entry:unfocus() end
                local target = MapLayer.hitTest(x, y)
                if target then
                    log:event("map.pin", { target = require("SecondNature/Map/UI/Targets").summary(target) })
                    Select.target(target)
                    handled = true
                elseif Select.current and Select.current.kind == "target" then
                    Select.clear()
                end
            end)
            if handled then
                self.dragging = false
                return true
            end
        end
        return nextFn(self, x, y)
    end)

    -- Escape steps back one level at a time; letters typed in the search field
    -- must not trigger the map's own shortcuts.
    wrap("onKeyRelease", function(nextFn, self, key)
        local search, handled = self.mapSearch, false
        Log.guard("map.key", function()
            if not self:isVisible() or not inGame(self) then return end
            local menu = getPlayerContextMenu(self.playerNum)
            local menuOpen = menu and menu:isAnyVisible()
            if key == Keyboard.KEY_ESCAPE and menuOpen then
                menu:hideAndChildren()
                handled = true
            elseif held[key] then
                held[key] = nil
                handled = true
            elseif not menuOpen and not (search and search:isTyping()) and Rows.takes(key)
                and not (key == Keyboard.KEY_ESCAPE and self.symbolsUI and self.symbolsUI.currentTool) then
                -- A list clicked has the keyboard (Rows): its keys act when pressed (with the
                -- modifiers held then); their release is the list's too.
                handled = true
            elseif search and (search:isTyping() or search:isOpen()) then
                if key == Keyboard.KEY_ESCAPE then search:close() end
                handled = true
            elseif key == Keyboard.KEY_ESCAPE and Select.current and not (self.symbolsUI and self.symbolsUI.currentTool) then
                Select.clear()
                handled = true
            elseif key == Keyboard.KEY_F and isCtrlKeyDown() and search and Options.get("search") then
                search:open()
                handled = true
            end
        end)
        if handled then return end
        return nextFn(self, key)
    end)

    wrap("onKeyPress", function(nextFn, self, key)
        local handled = false
        Log.guard("map.keyPress", function()
            if not self:isVisible() or not inGame(self) then return end
            local menu = getPlayerContextMenu(self.playerNum)
            local search = self.mapSearch
            if (menu and menu:isAnyVisible()) or (search and search:isTyping()) then return end
            -- Escape goes to the map's symbol tool first, as the map has it.
            if key == Keyboard.KEY_ESCAPE and self.symbolsUI and self.symbolsUI.currentTool then return end
            handled = Rows.onKey(key)
            if handled then held[key] = true end
        end)
        if handled then return end
        return nextFn(self, key)
    end)

    -- What the map consumes is not seen by the game: the keys of a list that has the keyboard too.
    wrap("isKeyConsumed", function(nextFn, self, key)
        local ok, takes = pcall(Rows.takes, key)
        local tool = key == Keyboard.KEY_ESCAPE and self.symbolsUI and self.symbolsUI.currentTool
        if ok and takes and not tool then return true end
        return nextFn(self, key)
    end)

    -- A click on the map itself (not on a list) leaves the keyboard to the map.
    wrap("onMouseDown", function(nextFn, self, x, y)
        Actions.cancelRoadMenu(self)
        Rows.focused = nil
        return nextFn(self, x, y)
    end)

    -- The controller's free A button opens the map's menu where the cursor is.
    wrap("onJoypadDown", function(nextFn, self, button, joypadData)
        local free = button == Joypad.AButton and not (self.symbolsUI and self.symbolsUI.currentTool) and not self.mouseOverPrintMedia and not self.mouseOverStashMap
            and not (self.stashMapUI and self.stashMapUI:isVisible())
        if free and inGame(self) and Options.get("search") then
            Log.guard("map.joypad", mapMenu, self, self.width / 2, self.height / 2, false)
            return
        end
        return nextFn(self, button, joypadData)
    end)
end

-- The controller has no pointer to click the search field with.
local function addMapEntries()
    local list = Actions.map
    if type(list) ~= "table" then return end
    for _, entry in ipairs(list) do
        if entry.ownedBy == "map.install" then return end
    end
    local function onPad(ctx) return JoypadState.players[ctx.playerIndex + 1] ~= nil and not wasMouseActiveMoreRecentlyThanJoypad() end
    table.insert(list, 1, { id = "search", ownedBy = "map.install", icon = "map_eye", label = function() return t("searchHint") end,
        when = function(ctx) return onPad(ctx) and ISWorldMap_instance.mapSearch ~= nil, "mouse in use" end,
        run = function(ctx)
            local box = ISWorldMap_instance.mapSearch
            box:open()
            setJoypadFocus(ctx.playerIndex, box.list)
            OnScreenKeyboard.Show(ctx.playerIndex, box.entry, JoypadState.players[ctx.playerIndex + 1])
        end })
    table.insert(list, 2, { id = "panel", ownedBy = "map.install", icon = "map_target", label = function() return t("goToPanel") end,
        when = function(ctx) return onPad(ctx) and ISWorldMap_instance.mapDock ~= nil and ISWorldMap_instance.mapDock:isVisible(), "mouse in use" end,
        run = function(ctx) setJoypadFocus(ctx.playerIndex, ISWorldMap_instance.mapDock.list) end })
end

-- The minimap ----------------------------------------------------------------

local function wrapMiniMap()
    pcall(require, "ISUI/Maps/ISMiniMap")
    if not ISMiniMapInner then return end
    Hooks.wrap("map", ISMiniMapInner, "prerender", function(nextFn, self)
        nextFn(self)
        if inGame(self) then Log.guard("map.mini.draw", MapLayer.drawMini, self) end
    end, { id = "map.mini.prerender" })
    Hooks.wrap("map", ISMiniMapInner, "onRightMouseUp", function(nextFn, self, x, y)
        local down = self.rightMouseDown
        nextFn(self, x, y)
        if not down or not inGame(self) or not Route.exists() then return end
        Log.guard("map.mini.menu", function()
            local ctx = contextFor({ surface = "minimap" }, self.playerNum)
            if getDebug() then Menu.fill(getPlayerContextMenu(self.playerNum), entries("route"), ctx)
            else Menu.open(self.playerNum, entries("route"), ctx, x + self:getAbsoluteX(), y + self:getAbsoluteY()) end
        end)
    end, { id = "map.mini.onRightMouseUp" })
end

-- World and inventory menus --------------------------------------------------

-- Only things the module has something to say about: a remembered container, a
-- vehicle that is yours or could be, or the way into a building you have entered.
local function worldContext(playerNum, objects)
    local ctx = { surface = "world" }
    local seen = {}
    for _, o in ipairs(objects) do
        local sq = o.getSquare and o:getSquare()
        if sq and not seen[sq] then
            seen[sq] = true
            local list = sq:getObjects()
            for i = 0, list:size() - 1 do
                local object = list:get(i)
                for c = 0, object:getContainerCount() - 1 do
                    if not ctx.record then
                        local container = object:getContainerByIndex(c)
                        local record = Watch.record(container)
                        if record then ctx.record, ctx.container, ctx.x, ctx.y = record, container, sq:getX(), sq:getY() end
                    end
                end
            end
        end
        if not ctx.building and (instanceof(o, "IsoDoor") or (instanceof(o, "IsoThumpable") and o:isDoor())) then
            local other = o:getOppositeSquare()
            local building = (o:getSquare() and o:getSquare():getBuilding()) or (other and other:getBuilding())
            local b = building and World.fromDef(building:getDef())
            local exterior = other and o:getSquare() and o:getSquare():getBuilding() ~= other:getBuilding()
            local state = b and Memory.building(b.id)
            if b and exterior and state and state.entered then ctx.building = b end
        end
    end
    local player = getSpecificPlayer(playerNum)
    local vehicle = nil
    if JoypadState.players[playerNum + 1] then
        -- A controller points with squares; the mouse may be anywhere.
        for sq in pairs(seen) do vehicle = vehicle or sq:getVehicleContainer() end
    else
        vehicle = IsoObjectPicker.Instance:PickVehicle(getMouseXScaled(), getMouseYScaled())
    end
    if vehicle then
        local known = Vehicles.find(vehicle)
        local usable = vehicle:isKeysInIgnition() or vehicle:isHotwired() or Cars.hasKey(player, vehicle)
        if (known and known.own) or usable then ctx.vehicle = vehicle end
    end
    return ctx
end

local function onWorldMenu(playerNum, context, objects, test)
    if not Options.get("world") then return end
    local ctx = worldContext(playerNum, objects)
    if not (ctx.record or ctx.vehicle or ctx.building) then return end
    if test then return ISWorldObjectContextMenu.setTest() end
    Menu.fill(context, entries("world"), contextFor(ctx, playerNum))
end

local function onInventoryMenu(playerNum, context, items)
    if not Options.get("inventory") or not Game.ready then return end
    local group = nil
    for _, entry in ipairs(items) do
        local item = entry
        if not instanceof(entry, "InventoryItem") then item = entry.items and entry.items[1] end
        if not item then return end
        local g = Items.byType[item:getFullType()]
        if not g or (group and group ~= g) then return end
        group = g
    end
    if group then Menu.fill(context, entries("inventory"), contextFor({ surface = "inventory", group = group }, playerNum)) end
end

-- Following a trip -------------------------------------------------------------------

-- The world map follows until dragged. Both panels zoom independently, and only for the follower.
-- Keep the previous speed steps, using the same tile lead as the trip strip to tighten before a turn.
local miniZoom, mapZoom
local function zoomFor(state, speed, view)
    local ratio = Trip.approach(view)
    state.close = ratio and ratio <= (state.close and 1.25 or 1)
    if state.close then return math.max(state.base, 18.5) end
    if speed >= 9 then
        local cruise = speed >= 17 and 16.5 or 17.5
        return view and math.min(state.base, cruise) or cruise
    end
    if view and not view.off and not view.waiting and (ratio and ratio > 2 or not view.turn and view.remaining > 2 * Trip.lead(view.driving)) then
        return math.min(state.base, 17.5)
    end
    return state.base
end

-- Notice an outside zoom before changing or restoring anything. Once the player takes over a panel,
-- leave it alone until a new trip or an explicit toggle; never transfer its saved zoom to another panel.
-- The map may hold a different zoom than the one asked for (it stores 18.5 as 18), so `last` is what the map reports
-- after our own change, the value an outside change is told apart by; `asked` is the last zoom requested, so a zoom the
-- map will not take is not requested again every frame.
local function zoom(state, api, num, speed, view)
    local now = api:getZoomF()
    if not state or state.api ~= api or state.num ~= num then
        state = { api = api, num = num, base = now, last = now }
    elseif state.last ~= now then state.manual = true end
    if not state.manual then
        local z = zoomFor(state, speed, view)
        if now == z then
            state.asked = z
        elseif state.asked ~= z then
            api:setZoom(z)
            state.asked = z
            state.last = api:getZoomF()
        end
    end
    return state
end

local function restore(state, panel, num)
    if state and not state.manual and panel and panel.mapAPI == state.api and state.num == num and
        state.last ~= state.base and state.api:getZoomF() == state.last then state.api:setZoom(state.base) end
end

local function miniOf(num)
    local mini = getPlayerMiniMap and num ~= nil and getPlayerMiniMap(num)
    return mini and mini.inner and mini.inner.mapAPI and mini.inner or nil
end

local function restoreZoom()
    local map = ISWorldMap_instance
    restore(mapZoom, map, map and map.playerNum)
    if miniZoom then restore(miniZoom, miniOf(miniZoom.num), miniZoom.num) end
    miniZoom, mapZoom = nil, nil
end

function Install.follow(map)
    local active = Route.plan and Route.plan.active
    if not active then
        Trip.follow, Trip.playerNum = nil, nil
        restoreZoom()
        return
    end
    if Trip.follow == nil then Trip.follow = true end
    -- A trip nobody has claimed yet (a plan kept from before) belongs to the player looking at the map, else the one at the controls.
    if Trip.playerNum == nil then
        local num = map and map.playerNum
        if num == nil then
            local body = Body.fromInput()
            num = body and body.num
        end
        Trip.playerNum = num
    end
    local mine = map ~= nil and map.playerNum == Trip.playerNum
    if mine and map.dragging and map.dragMoved and Trip.follow then
        Trip.follow = false
        log:event("map.browsed", { why = "dragged" })
    end
    local body = Game.follower()
    local player = body and body.character
    if not player then return end
    if Trip.follow and mine and map.mapAPI then map.mapAPI:centerOn(player:getX(), player:getY()) end
    if Trip.zoomWithSpeed == false then restoreZoom() return end
    if (miniZoom and miniZoom.num ~= body.num) or (mapZoom and mapZoom.num ~= body.num) then restoreZoom() end
    local v, view = player:getVehicle(), Trip.current()
    local speed = v and math.abs(v:getCurrentSpeedKmHour()) / 3.6 or 0
    local inner = miniOf(body.num)
    if inner then miniZoom = zoom(miniZoom, inner.mapAPI, body.num, speed, view) end
    if mine and Trip.follow and map.mapAPI then mapZoom = zoom(mapZoom, map.mapAPI, body.num, speed, view) end
end

-- What shows of the map -----------------------------------------------------------

-- The map's own switch, set when the setting changes or a map is made: a reversible way of showing what the map would hide,
-- which leaves what has been explored as it was. The game makes its map with the switch on, so a new map is set again. What
-- each map held before is kept, to put back when the module is switched off.
local revealed, revealedMap, revealedMinis = nil, nil, {}
local touched = {}   -- { api, was } of every map the module has set

local function setHidden(api, hide)
    if not api then return end
    local entry
    for _, known in ipairs(touched) do if known.api == api then entry = known end end
    if not entry then
        local ok, was = pcall(api.getBoolean, api, "HideUnvisited")
        -- A false is what the game had when the map showed everything: it is kept as false, not read as missing.
        local before = true
        if ok and type(was) == "boolean" then before = was end
        entry = { api = api, was = before }
        touched[#touched + 1] = entry
    end
    api:setBoolean("HideUnvisited", hide)
end

local function reveal()
    local on = Options.get("unexplored") == true
    local map = ISWorldMap_instance
    local changed = on ~= revealed or map ~= revealedMap
    local minis = {}
    for body in Body.locals() do
        local inner = miniOf(body.num)
        minis[body.num] = inner
        if inner ~= revealedMinis[body.num] then changed = true end
    end
    if not changed then return end
    revealed, revealedMap, revealedMinis = on, map, minis
    if map and map.mapAPI then setHidden(map.mapAPI, not on) end
    for _, inner in pairs(minis) do setHidden(inner.mapAPI, not on) end
end
Install.revealCheck = reveal
function Install.reveal()
    revealed = nil
    reveal()
    -- Pins of places the player has not found go or come back with it.
    if Select.current then Select.refresh() end
end

-- Settings that change things outside the module's own panels, followed as they change (the page itself tells no one, so
-- Options.poll looks a few times a second).
local function onOption(id)
    if id == "search" or id == "unexplored" then Actions.cancelRoadMenu() end
    if id == "unexplored" then Install.reveal() end
    if id == "containers" then Memory.LIMIT = Options.get("containers") end
end

-- Lifecycle ------------------------------------------------------------------

local function onTick()
    Log.guard("map.expire", Install.expire)
    Log.guard("map.options", Options.poll)
    if Actions.roadWait and not (inGame(ISWorldMap_instance) and Log.guard("map.roadMenu", Actions.tickRoadMenu)) then
        Actions.cancelRoadMenu()
    end
end

-- Installs everything the module puts into the game, once, when a world starts and the module is on.
function Install.run(core)
    bind()
    log:setLevel(function() return Options.get("log") end)
    Memory.LIMIT = Options.get("containers")
    Options.watch(onOption)

    -- The calls the rest of the module makes to open and move the map.
    Actions.openMap, Actions.centerOn, Actions.showTrip, Actions.nearestFuel = Install.openMap, Install.centerOn, Install.showTrip, Install.nearestFuel
    Actions.install()
    MapLayer.install()
    addMapEntries()

    -- The game's own screens.
    require "ISUI/Maps/ISWorldMap"
    wrapMap()
    wrapMiniMap()

    -- Menus.
    Hooks.on("map", "OnFillWorldObjectContextMenu", onWorldMenu, "menu.world", { rest = false })
    Hooks.on("map", "OnFillInventoryObjectContextMenu", onInventoryMenu, "menu.inventory", { rest = false })

    -- What is remembered follows the game: a container's object leaves its square, and what is remembered of it is not there any more.
    Hooks.on("map", "OnObjectAboutToBeRemoved", function(object) if Game.loaded then Watch.removed(object) end end, "removed")

    -- The module's own frame: the game's load and its timers, the direction strip, the map opening, the settings.
    Hooks.on("map", "OnTickEvenPaused", Game.tick, "tick.game", { rest = false })
    Hooks.on("map", "OnTickEvenPaused", onTick, "tick", { rest = false })
    TripHud.install()

    Hooks.on("map", "OnSave", function() Game.save("game saved") end, "save")
    Hooks.on("map", "OnDisconnect", function() Game.save("disconnected") end, "disconnect")
    Hooks.on("map", "OnPlayerDeath", function(player)
        log:event("player", { what = "died", player = Log.describe.player(player) })
        Game.save("death")
    end, "death")

    -- A drive: the trip is worked out again when its follower gets into or out of a vehicle.
    local function follows(player)
        local body = Body.of(player)
        if not (body and body.isLocal) then return false end
        if Trip.playerNum == nil then Trip.playerNum = body.num end
        return Trip.playerNum == body.num
    end
    Hooks.on("map", "OnEnterVehicle", function(player)
        local body = player and Body.of(player)
        if not (body and body.isLocal) then return end
        log:event("vehicle", { what = "entered", vehicle = Log.describe.vehicle(player:getVehicle()), player = body.num })
        if Route.exists() and Route.plan.active and follows(player) then Route.calculate("entered vehicle") end
    end, "enter")
    Hooks.on("map", "OnExitVehicle", function(player)
        local body = player and Body.of(player)
        if not (body and body.isLocal) then return end
        -- The vehicle is gone from the player by now; it is the one just driven.
        local last = Vehicles.sampleOf(body)
        local v = last and last.v
        log:event("vehicle", { what = "left", drove = last and last.driving, vehicle = Log.describe.vehicle(v), player = Log.describe.player(player) })
        -- A passenger's ride is not theirs; one already kept is kept up to date.
        if v and Game.loaded and Options.get("remember") and Options.get("vehicles") and (last.driving or Vehicles.find(v)) then
            if last.driving then Vehicles.remember(v, "left it here") else local described = Vehicles.describe(v) if described then Memory.rememberVehicle(described) end end
        end
        if Route.exists() and Route.plan.active and follows(player) then Route.calculate("left vehicle") end
    end, "exit")

    -- The search key, chosen on the settings page: opens the map with the search field ready, for the player who pressed it.
    Settings.onKey("map.key", function(body)
        local player = body and body.character
        if not player or player:isDead() or player:isAsleep() then return end
        if not inGame({ playerNum = body.num }) or not Options.get("search") then return end
        Install.openMap(nil, nil, nil, true, body.num)
    end)

    -- Slots the module's parts call.
    Game.onStartOver = function()
        Actions.cancelRoadMenu()
        Select.clear()
        Picked.clear()
    end
    -- The minimap follows turns and speed even with the world map closed.
    Game.onFastTick = function()
        if not (ISWorldMap_instance and ISWorldMap_instance:isVisible()) then Install.follow(nil) end
    end
    -- The picked ones on the map follow the list.
    Picked.onChange = function()
        local sel = Select.current
        if sel and (sel.kind == "picked" or sel.kind == "compare") then Select.refresh() end
    end
    Trip.onArrive = function(stop, following)
        local body = Game.follower()
        local player = body and body.character
        if player then HaloTextHelper.addGoodText(player, following and t("arrivedNext", stop.name, following.name) or t("arrived", stop.name)) end
    end
    -- A part of the module that keeps failing rests for a minute; the player is told once.
    if not Install.restHook then
        local before = Log.onRest
        Install.restHook = function(site)
            if tostring(site):match("^map[%.:]") then
                if not Hooks.isOff("map") then Game.tell("resting") end
            elseif before then before(site) end
        end
        Log.onRest = Install.restHook
    end
end

-- At OnGameStart, from the runtime's own handler (it keeps its place among other mods' game-start handlers): the session's
-- line, the index and rules of this build, and the hooks of what the game moves between containers, put in again over what
-- other mods have wrapped since.
function Install.gameStart()
    bind()
    -- Switched off and on again in one session: the hooks come back by themselves (Hooks.enable), what `off` took away does not.
    if switchedOff then
        switchedOff = false
        Options.watch(onOption)
        Memory.LIMIT = Options.get("containers")
        TripHud.install()
        MapLayer.install()
    end
    Log.guard("map.start", function()
        log:event("session", { game = getCore():getVersion(), client = isClient(), map = getWorld():getMap(),
            world = not isClient() and getWorld():getWorld() or nil,
            screen = { Num.of(getCore():getScreenWidth(), 0), Num.of(getCore():getScreenHeight(), 0) }, debug = getDebug() })
        Game.start()
        Watch.installTransfers()
        Watch.installMoves()
        Watch.installEmptying()
        Watch.installAsking()
    end)
end

-- The module has been switched off since it was installed (the handlers are out and the wrappers pass through): what it
-- changed in the game's own state goes back, and the panels it put on the maps go.
function Install.off()
    if not bound then return end
    Actions.cancelRoadMenu()
    Options.unwatch(onOption)
    TripHud.off()
    MapLayer.off()
    switchedOff = true
    for _, entry in ipairs(touched) do
        pcall(entry.api.setBoolean, entry.api, "HideUnvisited", entry.was)
    end
    touched, revealed, revealedMap, revealedMinis = {}, nil, nil, {}
    restoreZoom()
    Trip.follow, Trip.playerNum = nil, nil
    local map = ISWorldMap_instance
    if map then
        -- The search field keeps its results and its strip of picked results on the map itself: they go with it, and the
        -- keyboard it held goes back.
        local box = map.mapSearch
        if box then
            pcall(box.close, box)
            for _, part in ipairs({ box.bar, box.panel }) do
                pcall(function() part:setVisible(false) map:removeChild(part) end)
            end
        end
        for _, name in ipairs({ "mapSearch", "mapDock" }) do
            local panel = map[name]
            if panel then
                pcall(function() panel:setVisible(false) map:removeChild(panel) end)
                map[name] = nil
            end
        end
    end
    pending = nil
    log:event("map.off", { what = "switched off: the maps are as the game made them" })
end

return Install
