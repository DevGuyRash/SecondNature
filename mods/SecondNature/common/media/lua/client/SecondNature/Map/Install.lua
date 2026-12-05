-- Connects the atlas to the game's own screens and events. Native behaviour is
-- called through except where the atlas handles the input itself (Escape while a
-- panel is open, a click on one of its pins, the controller's free A button on the
-- map). Everything added is guarded so a fault cannot take the screen down with it.
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Options = require "SecondNature/Map/Options"
local Game = require "SecondNature/Map/Game"
local Work = require "SecondNature/Core/Runtime/Work"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Watch = require "SecondNature/Map/Watch"
local Vehicles = require "SecondNature/Map/Vehicles"
local Memory = require "SecondNature/Map/Memory"
local ActionLog = require "SecondNature/Map/ActionLog"
local Items = require "SecondNature/Map/Items"
local World = require "SecondNature/Map/World"
local Store = require "SecondNature/Map/Store"
local Theme = require "SecondNature/Map/UI/Theme"
local Rows = require "SecondNature/Map/UI/Rows"
local Menus = require "SecondNature/Map/UI/Menus"
local Actions = require "SecondNature/Map/UI/Actions"
local Select = require "SecondNature/Map/UI/Select"
local MapLayer = require "SecondNature/Map/UI/MapLayer"
local SearchBox = require "SecondNature/Map/UI/SearchBox"
local Dock = require "SecondNature/Map/UI/Dock"
local Hud = require "SecondNature/Map/UI/Hud"
local Install = { done = false }

-- Opening the map ------------------------------------------------------------

-- Goes through the native toggle so light, sandbox and animation rules apply;
-- `pending` is applied when the map really appears.
local pending = nil

local function settle(ok, result)
    local p = pending
    pending = nil
    if p and p.trace then p.trace:finish(ok, result) end
end

-- The game may refuse (too dark, interrupted); say so rather than leave it open.
function Install.expire()
    if not pending then return end
    -- Only time the player's character could have been opening it counts.
    local now = getTimestampMs()
    if not isGamePaused() then pending.waited = (pending.waited or 0) + (now - (pending.seen or now)) end
    pending.seen = now
    if pending.waited and pending.waited > 8000 then settle(false, "the map never opened") end
end

local function applyPending()
    local p = pending
    if not p then return end
    Log.current = p.trace
    if p.fn then p.fn() end
    if p.x then Actions.centerOn(p.x, p.y) end
    if p.search then
        local box = ISWorldMap_instance.mapSearch
        if box then box:open() end
    end
    settle(true, "map open")
end

function Actions.openMap(x, y, fn, search)
    if pending then settle(false, "replaced by another request") end
    local trace = Log.begin("map.open", { x = x, y = y, search = search or nil, state = Snap.state() })
    pending = { x = x, y = y, fn = fn, search = search, at = getTimestampMs(), trace = trace }
    -- It finishes later, so it must not become the parent of whatever comes next.
    Log.current = trace.parent
    local map = ISWorldMap_instance
    if map and map:isVisible() then applyPending() return "already open" end
    if not ISWorldMap.IsAllowed() then
        settle(false, "AllowWorldMap is off")
        return false, "map not allowed"
    end
    ISWorldMap.ToggleWorldMap(0)
    return "opening"
end

function Actions.centerOn(x, y)
    local map = ISWorldMap_instance
    if not (map and map:isVisible()) then return end
    -- Looking at something else is browsing: the map stops following until asked again.
    if Trip.follow then Trip.follow = false end
    if map.mapAPI:getZoomF() < 16.5 then map.mapAPI:setZoom(16.5) end
    map.mapAPI:centerOn(x, y)
end

function Actions.showTrip()
    local map = ISWorldMap_instance
    if map and map.mapDock then map.mapDock:showTrip() end
end

function Actions.nearestFuel()
    local Names = require "SecondNature/Map/Names"
    -- Every argument passed (the Kahlua trap in docs/developing.md).
    Select.rooms(Theme.t("cat_fuel"), Names.categories[1].rooms, Names.categories[1].icon, nil, function(sel)
        local first = sel.list[1]
        if first then Actions.centerOn(first.building.cx, first.building.cy) end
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

local function inGame() return MainScreen.instance and MainScreen.instance.inGame and Game.player() ~= nil end

local function hookMap()
    local show = ISWorldMap.ShowWorldMap
    ISWorldMap.ShowWorldMap = function(...)
        show(...)
        if not inGame() or not (ISWorldMap_instance and ISWorldMap_instance:isVisible()) then return end
        Log.guard("map:show", function()
            attach(ISWorldMap_instance)
            log:event("map", { what = "opened", state = Snap.state() })
            Select.refresh()
            applyPending()
        end)
    end

    -- The map's Forget empties what is known of the world: the route's stretches are worked out again.
    local forget = ISWorldMap.onConfirmForget
    if forget then
        ISWorldMap.onConfirmForget = function(self, button, ...)
            local result = forget(self, button, ...)
            if button and button.internal == "YES" then Log.guard("map:forget", MapLayer.forgetKnown) end
            return result
        end
    end

    local close = ISWorldMap.close
    ISWorldMap.close = function(self)
        Log.guard("map:close", function()
            if self.mapSearch then self.mapSearch:close() end
            if inGame() then log:event("map", { what = "closed", ui = Snap.ui() }) end
        end)
        return close(self)
    end

    local prerender = ISWorldMap.prerender
    ISWorldMap.prerender = function(self)
        prerender(self)
        if not inGame() then return end
        Log.guard("map:reveal", Install.revealCheck)
        Log.guard("map:follow", Install.follow, self)
        Log.guard("map:attach", attach, self)
        Log.guard("map:draw", MapLayer.draw, self)
        local on = Options.get("search") == true
        if self.mapSearch and self.mapSearch:isVisible() ~= on then
            self.mapSearch:close()
            self.mapSearch:setVisible(on)
        end
        if self.mapDock then
            if on then Log.guard("map:dock", self.mapDock.sync, self.mapDock) else self.mapDock:setVisible(false) end
        end
        -- The bar of picked results goes with the search field.
        if not on and self.mapSearch and self.mapSearch.bar then self.mapSearch.bar:setVisible(false) end
    end

    local rightUp = ISWorldMap.onRightMouseUp
    ISWorldMap.onRightMouseUp = function(self, x, y)
        local editing = self.symbolsUI and self.symbolsUI.currentTool ~= nil
        local result = rightUp(self, x, y)
        if editing or result == true and not (getDebug() or (isClient() and getAccessLevel() == "admin")) then return result end
        if not inGame() or not Options.get("search") then return result end
        Log.guard("map:menu", function()
            local ctx = MapLayer.context(self, x, y)
            -- Developers and admins already have a native menu here; add to it.
            if getDebug() or (isClient() and getAccessLevel() == "admin") then Menus.fill(getPlayerContextMenu(0), Actions.map, ctx)
            else Menus.open(Actions.map, ctx, x + self:getAbsoluteX(), y + self:getAbsoluteY()) end
        end)
        return true
    end

    local up = ISWorldMap.onMouseUp
    ISWorldMap.onMouseUp = function(self, x, y)
        local clicked = self.dragging and not self.dragMoved and not (self.symbolsUI and self.symbolsUI.currentTool) and not self.mouseOverPrintMedia and not self.mouseOverStashMap
        local typing = self.mapSearch and self.mapSearch:isTyping()
        if clicked and inGame() then
            local handled = false
            Log.guard("map:click", function()
                if typing then self.mapSearch.entry:unfocus() end
                local target = MapLayer.hitTest(x, y)
                if target then
                    local trace = Log.begin("map.pin", { target = require("SecondNature/Map/UI/Targets").summary(target) })
                    Select.target(target)
                    trace:finish(true, "shown")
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
        return up(self, x, y)
    end

    -- Escape steps back one level at a time; letters typed in the search field
    -- must not trigger the map's own shortcuts.
    local release = ISWorldMap.onKeyRelease
    ISWorldMap.onKeyRelease = function(self, key)
        local search, handled = self.mapSearch, false
        Log.guard("map:key", function()
            if not self:isVisible() or not inGame() then return end
            local menu = getPlayerContextMenu(0)
            local menuOpen = menu and menu:isAnyVisible()
            if key == Keyboard.KEY_ESCAPE and menuOpen then
                menu:hideAndChildren()
                handled = true
            elseif Rows.held[key] then
                Rows.held[key] = nil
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
        return release(self, key)
    end

    local press = ISWorldMap.onKeyPress
    ISWorldMap.onKeyPress = function(self, key)
        local handled = false
        Log.guard("map:keyPress", function()
            if not self:isVisible() or not inGame() then return end
            local menu = getPlayerContextMenu(0)
            local search = self.mapSearch
            if (menu and menu:isAnyVisible()) or (search and search:isTyping()) then return end
            -- Escape goes to the map's symbol tool first, as the map has it.
            if key == Keyboard.KEY_ESCAPE and self.symbolsUI and self.symbolsUI.currentTool then return end
            handled = Rows.onKey(key)
            -- Its release is the list's too, even once the list has let the keyboard go (Escape).
            if handled then Rows.held[key] = true end
        end)
        if handled then return end
        return press(self, key)
    end
    -- What the map consumes is not seen by the game: the keys of a list that has the keyboard too.
    local consumed = ISWorldMap.isKeyConsumed
    ISWorldMap.isKeyConsumed = function(self, key)
        local ok, takes = pcall(Rows.takes, key)
        local tool = key == Keyboard.KEY_ESCAPE and self.symbolsUI and self.symbolsUI.currentTool
        if ok and takes and not tool then return true end
        return consumed(self, key)
    end
    -- A click on the map itself (not on a list) leaves the keyboard to the map.
    local down = ISWorldMap.onMouseDown
    ISWorldMap.onMouseDown = function(self, x, y)
        Rows.focused = nil
        return down(self, x, y)
    end

    local joypad = ISWorldMap.onJoypadDown
    ISWorldMap.onJoypadDown = function(self, button, joypadData)
        local free = button == Joypad.AButton and not (self.symbolsUI and self.symbolsUI.currentTool) and not self.mouseOverPrintMedia and not self.mouseOverStashMap
            and not (self.stashMapUI and self.stashMapUI:isVisible())
        if free and inGame() and Options.get("search") then
            Log.guard("map:joypad", function()
                local x, y = self.width / 2, self.height / 2
                Menus.open(Actions.map, MapLayer.context(self, x, y), x + self:getAbsoluteX(), y + self:getAbsoluteY())
            end)
            return
        end
        return joypad(self, button, joypadData)
    end
end

-- The controller has no pointer to click the search field with.
table.insert(Actions.map, 1, { id = "search", icon = "map_eye", label = function() return Theme.t("searchHint") end,
    when = function(ctx) return JoypadState.players[1] ~= nil and not wasMouseActiveMoreRecentlyThanJoypad() and ISWorldMap_instance.mapSearch ~= nil, "mouse in use" end,
    run = function()
        local box = ISWorldMap_instance.mapSearch
        box:open()
        setJoypadFocus(0, box.list)
        OnScreenKeyboard.Show(0, box.entry, JoypadState.players[1])
    end })
table.insert(Actions.map, 2, { id = "panel", icon = "map_target", label = function() return Theme.t("goToPanel") end,
    when = function() return JoypadState.players[1] ~= nil and not wasMouseActiveMoreRecentlyThanJoypad() and ISWorldMap_instance.mapDock ~= nil and ISWorldMap_instance.mapDock:isVisible(), "mouse in use" end,
    run = function() setJoypadFocus(0, ISWorldMap_instance.mapDock.list) end })

-- The minimap ----------------------------------------------------------------

local function hookMiniMap()
    if not ISMiniMapInner then return end
    local prerender = ISMiniMapInner.prerender
    ISMiniMapInner.prerender = function(self)
        prerender(self)
        if inGame() then Log.guard("mini:draw", MapLayer.drawMini, self) end
    end
    local rightUp = ISMiniMapInner.onRightMouseUp
    ISMiniMapInner.onRightMouseUp = function(self, x, y)
        local down = self.rightMouseDown
        rightUp(self, x, y)
        if not down or not inGame() or not Route.exists() then return end
        Log.guard("mini:menu", function()
            local ctx = { surface = "minimap" }
            if getDebug() then Menus.fill(getPlayerContextMenu(0), Actions.routeChildren(), ctx)
            else Menus.open(Actions.routeChildren(), ctx, x + self:getAbsoluteX(), y + self:getAbsoluteY()) end
        end)
    end
end

-- World and inventory menus --------------------------------------------------

-- Only things the atlas has something to say about: a remembered container, a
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
        local usable = vehicle:isKeysInIgnition() or vehicle:isHotwired() or player:getInventory():haveThisKeyId(vehicle:getKeyId()) ~= nil
        if (known and known.own) or usable then ctx.vehicle = vehicle end
    end
    return ctx
end

local function onWorldMenu(playerNum, context, objects, test)
    if playerNum ~= 0 or not Options.get("world") then return end
    local ctx = worldContext(playerNum, objects)
    if not (ctx.record or ctx.vehicle or ctx.building) then return end
    if test then return ISWorldObjectContextMenu.setTest() end
    Menus.fill(context, Actions.world, ctx)
end

local function onInventoryMenu(playerNum, context, items)
    if playerNum ~= 0 or not Options.get("inventory") or not Game.ready then return end
    local group = nil
    for _, entry in ipairs(items) do
        local item = entry
        if not instanceof(entry, "InventoryItem") then item = entry.items and entry.items[1] end
        if not item then return end
        local g = Items.byType[item:getFullType()]
        if not g or (group and group ~= g) then return end
        group = g
    end
    if group then Menus.fill(context, Actions.inventory, { surface = "inventory", group = group }) end
end

-- Lifecycle ------------------------------------------------------------------

local function onStart()
    Log.guard("start", function()
        Options.applyLog()
        log:event("session", { version = KnoxAtlas.version, game = getCore():getVersion(), client = isClient(), map = getWorld():getMap(), world = not isClient() and getWorld():getWorld() or nil,
            screen = { getCore():getScreenWidth(), getCore():getScreenHeight() }, debug = getDebug(), mods = KnoxAtlas.activeMods() })
        Game.start()
        Watch.installTransfers()
        Watch.installMoves()
        Watch.installEmptying()
        Watch.installAsking()
        ActionLog.install()
    end)
end

local function onTick()
    Log.guard("tick", Game.tick)
    Log.guard("hud", Hud.sync)
    Log.guard("map:expire", Install.expire)
end

Game.onStartOver = function()
    Select.clear()
    require("SecondNature/Map/Picked").clear()
end

-- The picked ones on the map follow the list.
require("SecondNature/Map/Picked").onChange = function()
    local sel = Select.current
    if sel and (sel.kind == "picked" or sel.kind == "compare") then Select.refresh() end
end

-- Settings that change things outside the mod's own panels, followed as they change.
-- While a trip is followed, the open map stays on the player until the player drags it
-- (browsing); "Follow me again" in its menu brings it back. Zoom with speed, when on,
-- zooms the map and the minimap out as the vehicle goes faster, a step at a time, and
-- the minimap goes back to the player's own zoom when the trip ends.
local ZOOM = { { 0, nil }, { 9, 17.5 }, { 17, 16.5 } } -- tiles a second, zoom (nil: the player's)
local band, mapBand, ownMini = nil, nil, nil -- the minimap's and the world map's steps apart
local function zoomFor(speed)
    local z = nil
    for _, b in ipairs(ZOOM) do if speed >= b[1] then z = b[2] end end
    return z
end
Game.onFastTick = function()
    if not (ISWorldMap_instance and ISWorldMap_instance:isVisible()) then Install.follow(nil) end
end

function Install.follow(map)
    local active = Route.plan and Route.plan.active
    if not active then
        Trip.follow = nil
        if ownMini then
            local mini = getPlayerMiniMap and getPlayerMiniMap(0)
            if mini and mini.inner then mini.inner.mapAPI:setZoom(ownMini) end
        end
        ownMini, band, mapBand = nil, nil, nil
        return
    end
    if Trip.follow == nil then Trip.follow = true end
    if map and map.dragging and map.dragMoved and Trip.follow then
        Trip.follow = false
        log:event("map.browsed", { why = "dragged" })
    end
    local player = Game.player()
    if not player then return end
    if Trip.follow and map and map.mapAPI then map.mapAPI:centerOn(player:getX(), player:getY()) end
    if Trip.zoomWithSpeed == false then return end
    local v = player:getVehicle()
    local z = zoomFor(v and math.abs(v:getCurrentSpeedKmHour()) / 3.6 or 0)
    if z ~= band then
        band = z
        local mini = getPlayerMiniMap and getPlayerMiniMap(0)
        if mini and mini.inner then
            ownMini = ownMini or mini.inner.mapAPI:getZoomF()
            mini.inner.mapAPI:setZoom(z or ownMini)
        end
    end
    -- The world map takes the step when it is open and following, even if the minimap
    -- took it while the map was closed.
    if map and Trip.follow and map.mapAPI and z ~= mapBand then
        mapBand = z
        if z then map.mapAPI:setZoom(z) end
    end
end

local revealed, revealedMap, revealedMini = nil, nil, nil
local function reveal()
    -- The map's own switch, set when the setting changes or a map is made: a reversible
    -- way of showing what the map would hide, which leaves what has been explored as it
    -- was. The game makes its map with the switch on, so a new map is set again.
    local on = Options.get("unexplored") == true
    local map = ISWorldMap_instance
    local mini = getPlayerMiniMap and getPlayerMiniMap(0)
    if on == revealed and map == revealedMap and mini == revealedMini then return end
    revealed, revealedMap, revealedMini = on, map, mini
    if map and map.mapAPI then map.mapAPI:setBoolean("HideUnvisited", not on) end
    if mini and mini.inner and mini.inner.mapAPI then mini.inner.mapAPI:setBoolean("HideUnvisited", not on) end
end
Install.revealCheck = reveal
Install.reveal = function()
    revealed = nil
    reveal()
    -- Pins of places the player has not found go or come back with it.
    if Select.current then Select.refresh() end
end
table.insert(Options.watchers, function(id)
    if id == "unexplored" then Install.reveal() end
    if id == "size" or id == "contrast" then Theme.apply(Options.get("size") == 2, Options.get("contrast") == 2) end
    if id == "containers" then Memory.LIMIT = Options.get("containers") end
end)

-- A part of the mod that keeps failing rests for a minute; the player is told once.
Log.onRest = function(name)
    Game.tell("resting")
end

Trip.onArrive = function(stop, following)
    local player = Game.player()
    if player then HaloTextHelper.addGoodText(player, following and Theme.t("arrivedNext", stop.name, following.name) or Theme.t("arrived", stop.name)) end
end

function Install.run()
    if Install.done then return end
    Install.done = true
    hookMap()
    hookMiniMap()
    Events.OnFillWorldObjectContextMenu.Add(function(playerNum, context, objects, test)
        local ok, result = Log.guard("world:menu", onWorldMenu, playerNum, context, objects, test)
        return ok and result or nil
    end)
    Events.OnFillInventoryObjectContextMenu.Add(Log.guarded("inventory:menu", onInventoryMenu))
    -- A container's object leaves its square: what is remembered of it is not there any more.
    Events.OnObjectAboutToBeRemoved.Add(Log.guarded("object:removed", function(object) if Game.loaded then Watch.removed(object) end end))
    Events.OnNewGame.Add(function() Store.newGame = true end)
    Events.OnGameStart.Add(onStart)
    if Events.OnTickEvenPaused then Events.OnTickEvenPaused.Add(onTick) else Events.OnTick.Add(onTick) end
    -- The end of a frame's drawing (UIManager.render fires it last): the next frame's jobs are counted from here (Work).
    if Events.OnPostUIDraw then Events.OnPostUIDraw.Add(Log.guarded("work:frame", Work.endFrame)) end
    Events.OnSave.Add(Log.guarded("onSave", function() Game.save("game saved") end))
    Events.OnDisconnect.Add(Log.guarded("onDisconnect", function() Game.save("disconnected") end))
    Events.OnPlayerDeath.Add(Log.guarded("onDeath", function(player)
        log:event("player", { what = "died", state = Snap.state() })
        Game.save("death")
    end))
    Events.OnEnterVehicle.Add(Log.guarded("onEnter", function(player)
        if player ~= Game.player() then return end
        log:event("vehicle", { what = "entered", vehicle = Log.describe.vehicle(player:getVehicle()) })
        if Route.exists() and Route.plan.active then Route.calculate("entered vehicle") end
    end))
    Events.OnExitVehicle.Add(Log.guarded("onExit", function(player)
        if player ~= Game.player() then return end
        -- The vehicle is gone from the player by now; it is the one just driven.
        local last = Vehicles.sample
        local v = last and last.v
        log:event("vehicle", { what = "left", drove = last and last.driving, vehicle = Log.describe.vehicle(v), player = Log.describe.player(player) })
        -- A passenger's ride is not theirs; one already kept is kept up to date.
        if v and Game.loaded and Options.get("remember") and Options.get("vehicles") and (last.driving or Vehicles.find(v)) then
            if last.driving then Vehicles.remember(v, "left it here") else Memory.rememberVehicle(Vehicles.describe(v)) end
        end
        if Route.exists() and Route.plan.active then Route.calculate("left vehicle") end
    end))
    Events.OnKeyPressed.Add(Log.guarded("onKey", function(key)
        local bound = Options.get("key")
        if not bound or bound == 0 or key ~= bound or not inGame() or not Options.get("search") then return end
        if getPlayer():isDead() or getPlayer():isAsleep() then return end
        Actions.openMap(nil, nil, nil, true)
    end))
end

return Install
