-- A single strip while a trip is being followed and the map is closed.
require "ISUI/ISPanel"
local Theme = require "KnoxAtlas/ui/Theme"
local Menus = require "KnoxAtlas/ui/Menus"
local Actions = require "KnoxAtlas/ui/Actions"
local Trip = require "KnoxAtlas/Trip"
local Route = require "KnoxAtlas/Route"
local Vehicles = require "KnoxAtlas/Vehicles"
local Options = require "KnoxAtlas/Options"
local Game = require "KnoxAtlas/Game"
local Util = require "KnoxAtlas/Util"
local Log = require "KnoxAtlas/Log"

local Hud = ISPanel:derive("KnoxAtlasHud")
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
        { id = "skip", label = t("skipStop"), when = function() return #Route.pending() > 1, "only one stop left" end, run = function() Route.setDone(Route.nextStop(), true, true) end },
        { id = "pause", label = t("routePause"), run = function() Route.pause() end },
        { id = "voice", label = t("chime"), checked = function() return Options.get("voice") == true end, run = function() Options.toggle("voice") end },
        { id = "reset", label = t("hudReset"), when = function() return Options.hud ~= nil, "not moved" end, run = function() Options.hud = nil Route.dirty = true end },
        { id = "hide", label = t("hideHud"), run = function() Options.set("hud", false) end },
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
        Log.debug("announce", { turn = view.turn.kind, street = view.turn.street, tiles = Util.round(view.turnIn) })
    end
end

function Hud:lines(view)
    if view.off and not view.direct then return t("offRoute"), t("toStop", view.stop.name, Game.distance(view.remaining)) end
    local sub = t("toStop", view.stop.name, Game.distance(view.remaining)) .. "  -  " .. Util.duration(view.seconds)
    if view.more > 0 then sub = sub .. "  " .. t("moreStops", tostring(view.more)) end
    -- A street the player has not discovered is not named.
    if view.turn then
        local street = Game.known(view.turn.x, view.turn.y) and view.turn.street or t("theRoad")
        return t("turnIn", t("turn_" .. view.turn.kind, street), Game.distance(view.turnIn)), sub
    end
    if view.direct then return t("headFor", view.compass, Game.distance(view.remaining)), sub end
    local x, y = Game.position()
    return t("continueOn", view.street and Game.known(x, y) and view.street or t("theRoad")), sub
end

function Hud:prerender()
    local view = Trip.view
    if not view then return end
    self:announce(view)
    local main, sub = self:lines(view)
    local player = Game.player()
    local range = player and Vehicles.range(player)
    local warn = range and range < view.total and t("fuelShort", Game.distance(view.total - range)) or nil
    local w = math.max(Theme.width(main, UIFont.Medium), Theme.width(sub), warn and Theme.width(warn) or 0) + 72
    w = Util.clamp(w, 260, getCore():getScreenWidth() * 0.5)
    local h = Theme.mediumH + Theme.smallH * (warn and 2 or 1) + 14
    if math.abs(w - self.width) > 12 or h ~= self.height then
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
        self:setX(Util.clamp(cx - self.width / 2, 0, screenW - self.width))
        self:setY(Util.clamp(bottom - self.height, 0, screenH - self.height))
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
    self:drawText(Theme.fit(main, self.width - 68, UIFont.Medium), 60, 5, c[1], c[2], c[3], 1, UIFont.Medium)
    self:drawText(Theme.fit(sub, self.width - 68), 60, 6 + Theme.mediumH, Theme.dim[1], Theme.dim[2], Theme.dim[3], 1, UIFont.Small)
    if warn then self:drawText(warn, 60, 6 + Theme.mediumH + Theme.smallH, Theme.bad[1], Theme.bad[2], Theme.bad[3], 1, UIFont.Small) end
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
