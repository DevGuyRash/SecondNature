-- The trip strip: one line of what to do next (the maneuver and how far, the street it leads to, the time left, the fuel verdict,
-- or that the player is off the route), above the hotbar while a route is followed and the map is closed. It is a piece of the core's
-- HUD frame (Core/UI/Hud): the frame gives it hold-and-drag moving, docking, lock, opacity and the right-click menu, and keeps where
-- it was left. This file only says what the strip shows and what a click and its menu do. Nothing runs at load: `Hud.install()`
-- registers the piece (Install calls it from the module's install, `Hud.off()` takes it away).
local Theme = require "SecondNature/Core/UI/Theme"
local CoreHud = require "SecondNature/Core/UI/Hud"
local Body = require "SecondNature/Core/Body/Body"
local Num = require "SecondNature/Core/Lang/Num"
local Log = require "SecondNature/Core/Runtime/Log"
local Words = require "SecondNature/Map/Words"
local Navigate = require "SecondNature/Map/UI/Navigate"
local Trip = require "SecondNature/Map/Trip"
local Route = require "SecondNature/Map/Route"
local Vehicles = require "SecondNature/Map/Vehicles"
local Fuel = require "SecondNature/Map/Fuel"
local Options = require "SecondNature/Map/Options"
local Game = require "SecondNature/Map/Game"
local log = Log.module("map")

local Hud = {}
local t = Words.t

local KEY = "trip"
local TURN = { straight = 0, slight_right = 45, right = 90, sharp_right = 135, uturn = 180, slight_left = -45, left = -90, sharp_left = -135 }
local ARROW_ROOM, TEXT_X = 68, 60

-- The actions the UI/Actions module offers, found when first needed (it requires the wiring's functions in its own time).
local function actions() return require "SecondNature/Map/UI/Actions" end

-- Announces each turn once, close enough to act on (the voice setting). Kept on the frame, so each player's strip has its own.
local function announce(frame, character, view)
    if not Options.get("voice") or not view.turn or view.waiting then return end
    local lead = Game.driving(character) and 70 or 20
    if view.turnIn <= lead and frame.announced ~= view.turn then
        frame.announced = view.turn
        getSoundManager():playUISound("UIActivateButton")
        log:detail("announce", { turn = view.turn.kind, street = view.turn.street, tiles = Num.round(view.turnIn) })
    end
end

-- What the strip says and how wide it wants to be, for one view of the trip. Trip.view is made again a few times a second
-- (Game.tick, every 250 ms) and the strip is drawn every frame: the words, the fuel and the sizes are worked out once for
-- each view (and again for another text size, screen width, vehicle or units), so a frame only places and draws them.
local function said(frame, character, view)
    local screenW = select(3, CoreHud.screen(frame.num))
    -- What the words also read at the moment they are drawn: the vehicle the player is in (its fuel line, gone at once
    -- when they get out) and the units. A street discovered, or a tank filled, shows with the next view.
    local vehicle = character:getVehicle() or false
    local imperial = Game.imperial()
    local kept = frame.tripSaid
    if kept and kept.view == view and kept.theme == Theme.version and kept.screenW == screenW and kept.vehicle == vehicle and kept.imperial == imperial then return kept end
    local m = Theme.metrics()
    local main, sub = Navigate.lines(view, nil, nil)
    local fuel = Vehicles.assess(Body.of(character), view.total)
    local warn = fuel and Fuel.hud(fuel, t) or nil
    local w = math.max(Theme.width(main, m.medium), Theme.width(sub, m.small), warn and Theme.width(warn, m.small) or 0) + 72
    kept = { view = view, theme = Theme.version, screenW = screenW, vehicle = vehicle, imperial = imperial, main = main, sub = sub, warn = warn,
        w = Num.clamp(w, 260, screenW * 0.5), h = m.mediumH + m.smallH * (warn and 2 or 1) + 14 }
    frame.tripSaid = kept
    return kept
end

-- The content's size: it grows at once when its text does not fit and is only made narrower when it is 12 px or more too wide,
-- so the strip does not shiver as the distance changes (Navigate.stripWidth).
local function size(frame, character)
    local view = Trip.view
    if not view then return frame.tripWidth or 260, 40 end
    local kept = said(frame, character, view)
    local grown = Navigate.stripWidth(frame.tripWidth or 0, kept.w)
    if grown then frame.tripWidth = grown end
    return frame.tripWidth, kept.h
end

local function draw(frame, character, x, y, w, h)
    local view = Trip.view
    if not view then return end
    announce(frame, character, view)
    local kept = said(frame, character, view)
    local m = Theme.metrics()
    local look = frame.look
    local main, sub, warn = kept.main, kept.sub, kept.warn
    local angle
    if view.turn and not view.off then angle = TURN[view.turn.kind] or 0
    else
        -- World to isometric screen direction.
        local dx, dy = math.cos(view.bearing), math.sin(view.bearing)
        angle = math.atan2((dx + dy) / 2, dx - dy) * 180 / math.pi + 90
    end
    local arrow = Theme.icon("map_arrownorth")
    if arrow then frame:DrawTextureAngle(arrow, x + 32, y + h / 2, angle) end
    local c = view.off and Theme.colors.bad or look.text
    -- Not room for the maneuver: the street's name is shortened, the distance is kept (kept with the view, for this width).
    local room = w - ARROW_ROOM
    if Theme.width(main, m.medium) > room then
        if kept.shortFor ~= w then kept.short, kept.shortFor = (Navigate.lines(view, room, m.medium)), w end
        main = kept.short
    end
    frame:drawText(Theme.fit(main, room, m.medium), x + TEXT_X, y + 5, c.r, c.g, c.b, 1, m.medium)
    frame:drawText(Theme.fit(sub, room, m.small), x + TEXT_X, y + 6 + m.mediumH, look.muted.r, look.muted.g, look.muted.b, 1, m.small)
    if warn then
        local bad = Theme.colors.bad
        frame:drawText(warn, x + TEXT_X, y + 6 + m.mediumH + m.smallH, bad.r, bad.g, bad.b, 1, m.small)
    end
end

-- Whether the strip shows for a character: they are the one following the route, it has a view, the setting is on and their own
-- map is not open.
local function wanted(character)
    if Trip.view == nil or not Options.get("hud") then return false end
    local body = Body.of(character)
    if not body or Game.follower() ~= body then return false end
    local map = ISWorldMap_instance
    return not (map and map:isVisible() and map.playerNum == body.num)
end

-- Above the hotbar or dashboard, where nothing else lives, until the player moves it.
local function home(num, screen, w, h)
    local bottom = screen.top + screen.height - 100
    local dash, hotbar = getPlayerVehicleDashboard(num), getPlayerHotbar(num)
    if dash and dash:isReallyVisible() then bottom = dash:getY() - 6
    elseif hotbar and hotbar:isReallyVisible() then bottom = hotbar:getY() - 8 end
    return screen.left + (screen.width - w) / 2, bottom - h
end

-- A core entry of the Actions module, run with this surface in its context.
local function onStrip(entry)
    local copy = {}
    for name, value in pairs(entry) do copy[name] = value end
    if entry.when then copy.when = function(ctx) ctx.surface = "hud"; return entry.when(ctx) end end
    if entry.run then copy.run = function(ctx) ctx.surface = "hud"; return entry.run(ctx) end end
    return copy
end

-- Its right-click menu (the frame adds lock, hide, separate and reset): the map, the stop and the trip, and clearing the route.
local function menu(character, frame)
    local Actions = actions()
    local num = frame.num
    return {
        { id = "map", icon = "map_eye", label = t("openMap"), run = function() return Actions.openMap(nil, nil, nil, nil, num) end },
        onStrip(Actions.skipStop),
        onStrip(Actions.pauseTrip),
        onStrip(Actions.chime),
        { id = "clear", icon = "map_x", label = t("routeClear"), run = function() Route.clear() end },
    }
end

-- "Hide this panel": the setting that shows the strip goes off, in the layer the value comes from, as a setting's own menu does;
-- a refusal is said, not taken for done.
local function hide(character)
    local ok = Options.set("hud", false, Options.scope("hud"))
    if not ok then Game.tellTo(Body.of(character), "saveFailed") end
    return ok
end

-- A click that was not a drag opens the map.
local function click(frame)
    actions().openMap(nil, nil, nil, nil, frame.num)
end

local def = { size = size, home = home, draw = draw, click = click, menu = menu, hide = hide, wanted = wanted }

-- Puts the strip among the core HUD's pieces and the core HUD's events in (both again are harmless). Where the strip and every other
-- piece are remembered is the core HUD's `configure`, called once by whoever starts the HUD for all modules.
function Hud.install()
    require("SecondNature/Map/UI/MapLayer").installIcons()
    -- Where the frames were left is kept by the caller (the core writes no file). Until the runtime does it for every module,
    -- the first module to install a piece gives it: one file per local player, the same for all pieces.
    if not CoreHud.configured then
        local Store = require "SecondNature/Core/Data/Store"
        CoreHud.configure({
            load = function(num) return (Store.load("hud/" .. tostring(num))) end,
            save = function(num, values) Store.queueSave("hud/" .. tostring(num), values) end,
        })
    end
    CoreHud.piece("map", KEY, def)
    CoreHud.install()
end

-- The module is off: the strip goes.
function Hud.off() CoreHud.unpiece("map", KEY) end

Hud.def = def

return Hud
