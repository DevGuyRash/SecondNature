-- A single strip while a trip is being followed and the map is closed.
require "ISUI/ISPanel"
local Theme = require "SecondNature/Map/UI/Theme"
local Menus = require "SecondNature/Map/UI/Menus"
local Actions = require "SecondNature/Map/UI/Actions"
local Navigate = require "SecondNature/Map/UI/Navigate"
local Trip = require "SecondNature/Map/Trip"
local Route = require "SecondNature/Map/Route"
local Vehicles = require "SecondNature/Map/Vehicles"
local Fuel = require "SecondNature/Map/Fuel"
local Options = require "SecondNature/Map/Options"
local Game = require "SecondNature/Map/Game"
local Num = require "SecondNature/Core/Lang/Num"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")

local Hud = ISPanel:derive("SecondNatureMapHud")
local t = Theme.t

local TURN = { straight = 0, slight_right = 45, right = 90, sharp_right = 135, uturn = 180, slight_left = -45, left = -90, sharp_left = -135 }

function Hud:new()
    local h = Theme.mediumH + Theme.smallH + 14
    local o = ISPanel.new(self, 0, 60, 340, h)
    o.backgroundColor, o.borderColor = { r = 0.05, g = 0.05, b = 0.06, a = 0.72 }, Theme.line
    o.arrow = getTexture("media/ui/LootableMaps/map_arrownorth.png")
    return o
end

local function menuActions()
    return {
        { id = "map", icon = "map_eye", label = t("openMap"), run = function() return Actions.openMap() end },
        Actions.skipStop,
        Actions.pauseTrip,
        Actions.chime,
        { id = "reset", label = t("hudReset"), when = function() return Options.hud ~= nil, "not moved" end, run = function() Options.hud = nil Route.dirty = true end },
        { id = "hide", label = t("hideHud"), run = function()
            -- In the layer the value comes from, as a setting's own menu does; a refusal is said, not taken for done.
            local ok = Options.set("hud", false, Options.scope("hud"))
            if not ok then Game.tell("saveFailed") end
            return ok
        end },
        { id = "clear", label = t("routeClear"), run = function() Route.clear() end },
    }
end

function Hud:onMouseDown(x, y) self.held, self.moved = true, false return true end
function Hud:onMouseMove(dx, dy)
    if self.held and (dx ~= 0 or dy ~= 0) then
        self.moved = true
        self:setX(self.x + dx)
        self:setY(self.y + dy)
    end
end
function Hud:onMouseMoveOutside(dx, dy) self:onMouseMove(dx, dy) end
function Hud:onMouseUp()
    local click = self.held and not self.moved
    self.held = false
    if click then Log.guard("hud:open", Actions.openMap) end
    if self.moved then
        Options.hud = { x = (self.x + self.width / 2) / getCore():getScreenWidth(), y = (self.y + self.height) / getCore():getScreenHeight() }
        Route.dirty = true
    end
    return true
end
function Hud:onMouseUpOutside() self.held = false end
function Hud:onRightMouseDown() return true end
function Hud:onRightMouseUp(x, y)
    Log.guard("hud:menu", Menus.open, menuActions(), { surface = "hud" }, self:getAbsoluteX() + x, self:getAbsoluteY() + y)
    return true
end

-- Announces each turn once, close enough to act on.
function Hud:announce(view)
    if not Options.get("voice") or not view.turn or view.waiting then return end
    local lead = Game.driving() and 70 or 20
    if view.turnIn <= lead and self.announced ~= view.turn then
        self.announced = view.turn
        getSoundManager():playUISound("UIActivateButton")
        log:detail("announce", { turn = view.turn.kind, street = view.turn.street, tiles = Num.round(view.turnIn) })
    end
end

function Hud:lines(view) return Navigate.lines(view) end

-- What the strip says and how wide it wants to be, for one view of the trip. Trip.view is made again a few times a second
-- (Game.tick, every 250 ms) and the strip is drawn every frame: the words, the fuel and the sizes are worked out once for
-- each view (and again for another text size, screen width, vehicle or units), so a frame only places and draws them.
function Hud:said(view)
    local screenW = getCore():getScreenWidth()
    -- What the words also read at the moment they are drawn: the vehicle the player is in (its fuel line, gone at once
    -- when they get out) and the units. A street discovered, or a tank filled, shows with the next view.
    local player = Game.player()
    local vehicle = player and player:getVehicle() or false
    local imperial = Game.imperial()
    local kept = self.kept
    if kept and kept.view == view and kept.theme == Theme.version and kept.screenW == screenW and kept.vehicle == vehicle and kept.imperial == imperial then return kept end
    local main, sub = self:lines(view)
    local fuel = player and Vehicles.assess(player, view.total)
    local warn = fuel and Fuel.hud(fuel, t) or nil
    local w = math.max(Theme.width(main, Theme.medium), Theme.width(sub), warn and Theme.width(warn) or 0) + 72
    kept = { view = view, theme = Theme.version, screenW = screenW, vehicle = vehicle, imperial = imperial, main = main, sub = sub, warn = warn,
        w = Num.clamp(w, 260, screenW * 0.5), h = Theme.mediumH + Theme.smallH * (warn and 2 or 1) + 14 }
    self.kept = kept
    return kept
end

function Hud:prerender()
    local view = Trip.view
    if not view then return end
    self:announce(view)
    local said = self:said(view)
    local main, sub, warn, w, h = said.main, said.sub, said.warn, said.w, said.h
    local grown = Navigate.stripWidth(self.width, w)
    if grown or h ~= self.height then
        self:setWidth(w)
        self:setHeight(h)
    end
    if not self.held then
        -- Above the hotbar or dashboard, where nothing else lives, unless moved.
        local screenW, screenH = getCore():getScreenWidth(), getCore():getScreenHeight()
        local place = Options.hud
        local cx, bottom = screenW / 2, screenH - 100
        local dash, hotbar = getPlayerVehicleDashboard(0), getPlayerHotbar(0)
        if dash and dash:isReallyVisible() then bottom = dash:getY() - 6
        elseif hotbar and hotbar:isReallyVisible() then bottom = hotbar:getY() - 8 end
        if place then cx, bottom = place.x * screenW, place.y * screenH end
        local x, y = Num.clamp(cx - self.width / 2, 0, screenW - self.width), Num.clamp(bottom - self.height, 0, screenH - self.height)
        if x ~= self.x then self:setX(x) end
        if y ~= self.y then self:setY(y) end
    end
    ISPanel.prerender(self)
    local angle
    if view.turn and not view.off then angle = TURN[view.turn.kind] or 0
    else
        -- World to isometric screen direction.
        local dx, dy = math.cos(view.bearing), math.sin(view.bearing)
        angle = math.atan2((dx + dy) / 2, dx - dy) * 180 / math.pi + 90
    end
    if self.arrow then self:DrawTextureAngle(self.arrow, 32, self.height / 2, angle) end
    local c = view.off and Theme.bad or Theme.text
    -- Not room for the maneuver: the street's name is shortened, the distance is kept (kept with the view, for this width).
    if Theme.width(main, Theme.medium) > self.width - 68 then
        if said.shortFor ~= self.width then said.short, said.shortFor = (Navigate.lines(view, self.width - 68, Theme.medium)), self.width end
        main = said.short
    end
    self:drawText(Theme.fit(main, self.width - 68, Theme.medium), 60, 5, c[1], c[2], c[3], 1, Theme.medium)
    self:drawText(Theme.fit(sub, self.width - 68), 60, 6 + Theme.mediumH, Theme.dim[1], Theme.dim[2], Theme.dim[3], 1, Theme.small)
    if warn then self:drawText(warn, 60, 6 + Theme.mediumH + Theme.smallH, Theme.bad[1], Theme.bad[2], Theme.bad[3], 1, Theme.small) end
end

Hud.prerender = Log.guarded("hud:draw", Hud.prerender)

-- Keeps exactly one strip on screen, only when it is useful.
function Hud.sync()
    local map = ISWorldMap_instance
    local want = Trip.view ~= nil and Options.get("hud") and not (map and map:isVisible())
    if want and not Hud.instance then
        Hud.instance = Hud:new()
        Hud.instance:initialise()
        Hud.instance:addToUIManager()
        Hud.instance:setVisible(true)
    elseif not want and Hud.instance then
        Hud.instance:removeFromUIManager()
        Hud.instance = nil
    end
end

return Hud
