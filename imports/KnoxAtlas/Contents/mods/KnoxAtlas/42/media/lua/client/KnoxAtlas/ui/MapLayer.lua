-- Draws the route, pins, saved places and searched buildings on the full map and
-- the minimap, and answers "what is under the cursor".
local Theme = require "KnoxAtlas/ui/Theme"
local Targets = require "KnoxAtlas/ui/Targets"
local Select = require "KnoxAtlas/ui/Select"
local Route = require "KnoxAtlas/Route"
local Roads = require "KnoxAtlas/Roads"
local Trip = require "KnoxAtlas/Trip"
local Places = require "KnoxAtlas/Places"
local Memory = require "KnoxAtlas/Memory"
local World = require "KnoxAtlas/World"
local Options = require "KnoxAtlas/Options"
local Game = require "KnoxAtlas/Game"
local Util = require "KnoxAtlas/Util"
local MapLayer = { hits = {} }

local SIZE = 22

local function project(map, x, y)
    return map.mapAPI:worldToUIX(x, y), map.mapAPI:worldToUIY(x, y)
end

-- Liang-Barsky clip to the panel, so nothing is drawn outside the minimap.
local function clip(x1, y1, x2, y2, w, h)
    local t0, t1, dx, dy = 0, 1, x2 - x1, y2 - y1
    local p, q = { -dx, dx, -dy, dy }, { x1, w - x1, y1, h - y1 }
    for i = 1, 4 do
        if p[i] == 0 then
            if q[i] < 0 then return nil end
        else
            local r = q[i] / p[i]
            if p[i] < 0 then
                if r > t1 then return nil end
                if r > t0 then t0 = r end
            else
                if r < t0 then return nil end
                if r < t1 then t1 = r end
            end
        end
    end
    return x1 + t0 * dx, y1 + t0 * dy, x1 + t1 * dx, y1 + t1 * dy
end

local function line(map, x1, y1, x2, y2, width, c, a)
    local ax, ay, bx, by = clip(x1, y1, x2, y2, map.width, map.height)
    if ax then map:drawLine(nil, ax, ay, bx, by, width, a, c[1], c[2], c[3]) end
end

local function polyline(map, pts, width, c, a)
    local px, py = project(map, pts[1], pts[2])
    for i = 2, #pts / 2 do
        local x, y = project(map, pts[i * 2 - 1], pts[i * 2])
        -- Skip sub-pixel steps on long routes at low zoom.
        if i == #pts / 2 or math.abs(x - px) + math.abs(y - py) > 2 then
            line(map, px, py, x, y, width, c, a)
            -- Fills the notch thick lines leave at a bend.
            if i < #pts / 2 and x > 4 and y > 4 and x < map.width - 4 and y < map.height - 4 then
                map:drawRect(x - width / 2 + 0.5, y - width / 2 + 0.5, width - 1, width - 1, a, c[1], c[2], c[3])
            end
            px, py = x, y
        end
    end
end

local function dashed(map, x1, y1, x2, y2, c)
    local ax, ay = project(map, x1, y1)
    local bx, by = project(map, x2, y2)
    local d = Util.dist(ax, ay, bx, by)
    if d < 2 then return end
    local n = math.min(math.floor(d / 14) + 1, 120)
    for i = 0, n - 1 do
        local f, g = i / n, math.min((i + 0.55) / n, 1)
        line(map, ax + (bx - ax) * f, ay + (by - ay) * f, ax + (bx - ax) * g, ay + (by - ay) * g, 3, c, 0.9)
    end
end

local DARK = { 0.03, 0.05, 0.1 }

local function drawRoute(map, mini)
    local x, y = Game.position()
    for i, leg in ipairs(Route.legs) do
        local c = i == 1 and Theme.route or { 0.35, 0.5, 0.75 }
        local n = #leg.pts
        if leg.direct then
            dashed(map, leg.pts[1], leg.pts[2], leg.pts[3], leg.pts[4], c)
        else
            polyline(map, leg.pts, mini and 5 or 7, DARK, 1)
            polyline(map, leg.pts, mini and 3 or 4, c, 1)
            if i == 1 and leg.startGap > 3 then dashed(map, Route.originX or x, Route.originY or y, leg.pts[1], leg.pts[2], c) end
            if leg.endGap > 3 then dashed(map, leg.pts[n - 1], leg.pts[n], leg.stop.x, leg.stop.y, c) end
        end
    end
end

-- A square pin with a symbol. Returns its rectangle when it is on screen.
local function pin(map, x, y, icon, c, size, label)
    if x < -size or y < -size or x > map.width + size or y > map.height + size then return nil end
    local half = size / 2
    map:drawRect(x - half, y - half, size, size, 0.9, 0.06, 0.06, 0.07)
    map:drawRectBorder(x - half, y - half, size, size, 1, c[1], c[2], c[3])
    if icon then map:drawTextureScaledAspect(Theme.icon(icon), x - half + 3, y - half + 3, size - 6, size - 6, 1, c[1], c[2], c[3])
    elseif label then map:drawTextCentre(label, x, y - Theme.smallH / 2, 1, 1, 1, 1, UIFont.Small) end
    return { x1 = x - half, y1 = y - half, x2 = x + half, y2 = y + half }
end

local function inside(map, x, y, pad) return x > -pad and y > -pad and x < map.width + pad and y < map.height + pad end

-- Full map: called after the map is drawn and before its panels.
function MapLayer.draw(map)
    local hits = {}
    MapLayer.hits = hits
    local scale = map.mapAPI:getWorldScale()
    local function hit(rect, target) if rect then rect.target = target hits[#hits + 1] = rect end end

    if Options.get("layerBuildings") and scale > 0.35 then
        for id in pairs(Memory.buildings) do
            local b = World.byId[id]
            if b then
                local x, y = project(map, b.cx, b.cy)
                if inside(map, x, y, 10) then
                    local progress = Memory.progress(b)
                    local icon = progress == "done" and "map_checkmark" or (progress == "partial" and "map_exclamation" or "map_eye")
                    local c = progress == "done" and { 0.1, 0.45, 0.12 } or (progress == "partial" and { 0.75, 0.42, 0 } or { 0.25, 0.25, 0.3 })
                    map:drawTextureScaledAspect(Theme.icon(icon), x - 8, y - 8, 16, 16, 0.95, c[1], c[2], c[3])
                end
            end
        end
    end

    if #Route.legs > 0 then drawRoute(map, false) end

    -- Pins that would overlap are merged into one with a count.
    local groups, order = {}, {}
    for _, p in ipairs(Select.pins) do
        local x, y = project(map, p.target.x, p.target.y)
        if inside(map, x, y, SIZE) then
            local k = tostring(math.floor(x / (SIZE + 4))) .. ":" .. tostring(math.floor(y / (SIZE + 4)))
            local g = groups[k]
            if not g then
                g = { x = x, y = y, pin = p, n = 0 }
                groups[k] = g
                order[#order + 1] = g
            end
            g.n = g.n + 1
        end
    end
    for _, g in ipairs(order) do
        local rect = pin(map, g.x, g.y, g.pin.target.icon, g.pin.color, SIZE)
        if g.n > 1 and rect then Theme.chip(map, tostring(g.n), rect.x2 - 4, rect.y1 - 6, Theme.text) end
        hit(rect, g.pin.target)
    end

    if Options.get("layerSaved") then
        for _, place in ipairs(Places.list) do
            local x, y = project(map, place.x, place.y)
            local rect = pin(map, x, y, place.icon, Places.color(place), SIZE)
            if rect and scale > 0.5 then Theme.chip(map, place.name, x, rect.y2 + 2, Theme.text, true) end
            hit(rect, Targets.saved(place))
        end
        for _, v in pairs(Memory.vehicles) do
            local x, y = project(map, v.x, v.y)
            if v.own then hit(pin(map, x, y, "map_steeringwheel", { 0.6, 0.85, 1 }, 18), Targets.vehicle(v)) end
        end
    end

    if Route.plan then
        local number = 0
        for _, stop in ipairs(Route.plan.stops) do
            if not stop.done then number = number + 1 end
            local x, y = project(map, stop.x, stop.y)
            local rect = pin(map, x, y, stop.done and "map_checkmark" or nil, stop.done and Theme.dim or { 0.55, 0.75, 1 }, SIZE, not stop.done and tostring(number) or nil)
            if rect and not stop.done and scale > 0.3 then Theme.chip(map, stop.name, x, rect.y2 + 2, Theme.text, true) end
            hit(rect, Targets.stop(stop))
        end
        for _, v in ipairs(Route.plan.vias) do
            local x, y = project(map, v.key.x, v.key.y)
            if inside(map, x, y, 20) then map:drawTextureScaledAspect(Theme.icon("map_checkmark"), x - 8, y - 8, 16, 16, 1, 0.1, 0.4, 0.9) end
        end
        for _, k in ipairs(Route.plan.avoid) do
            local x, y = project(map, k.x, k.y)
            if inside(map, x, y, 20) then map:drawTextureScaledAspect(Theme.icon("map_x"), x - 8, y - 8, 16, 16, 1, 0.8, 0.1, 0.1) end
        end
    end

    -- Name whatever is under the cursor, unless a panel or menu is.
    if not map:isMouseOverChild() and not (getPlayerContextMenu(0) and getPlayerContextMenu(0):isAnyVisible()) then
        local target = MapLayer.hitTest(map:getMouseX(), map:getMouseY())
        if target then Theme.chip(map, target.name, map:getMouseX() + 16, map:getMouseY() + 10, Theme.accent) end
    end
end

-- Minimap: only what helps while moving.
function MapLayer.drawMini(map)
    if not Options.get("minimap") then return end
    if #Route.legs > 0 then drawRoute(map, true) end
    local function dot(x, y, icon, c)
        local ux, uy = project(map, x, y)
        if ux > 8 and uy > 8 and ux < map.width - 8 and uy < map.height - 8 then pin(map, ux, uy, icon, c, 14) end
    end
    for i = 1, math.min(#Select.pins, 30) do dot(Select.pins[i].target.x, Select.pins[i].target.y, Select.pins[i].target.icon, Select.pins[i].color) end
    local stop = Route.nextStop()
    if stop then dot(stop.x, stop.y, "map_target", { 0.55, 0.75, 1 }) end
end

-- The topmost thing drawn at a point of the map panel.
function MapLayer.hitTest(x, y)
    for i = #MapLayer.hits, 1, -1 do
        local r = MapLayer.hits[i]
        if x >= r.x1 and x <= r.x2 and y >= r.y1 and y <= r.y2 then return r.target end
    end
    return nil
end

-- Everything the menu needs to know about a point on the map.
function MapLayer.context(map, x, y)
    local wx, wy = map.mapAPI:uiToWorldX(x, y), map.mapAPI:uiToWorldY(x, y)
    local ctx = { surface = "map", x = wx, y = wy, focus = map }
    ctx.target = MapLayer.hitTest(x, y)
    ctx.known = Game.known(wx, wy)
    if not ctx.target and World.ready and ctx.known then
        local b = World.at(wx, wy)
        if b then ctx.target = Targets.building(b) end
    end
    if not ctx.target then
        if Roads.ready and ctx.known then
            -- Easier to hit when zoomed out, never wider than the road looks.
            ctx.road = Roads.at(wx, wy, math.max(4, 10 / map.mapAPI:getWorldScale()))
        end
        ctx.target = ctx.known and Targets.point(wx, wy) or { kind = "point", name = Theme.t("unexplored"), x = wx, y = wy, z = 0, icon = "map_target" }
    end
    return ctx
end

return MapLayer
