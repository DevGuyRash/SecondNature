-- Everything that can be gone to, saved or inspected is described the same way:
--   { kind, name, x, y, z, box?, building?, sub?, icon, and the source object }
-- kind = point | building | saved | stop | vehicle | container
local World = require "SecondNature/Map/World"
local Roads = require "SecondNature/Map/Roads"
local Names = require "SecondNature/Map/Names"
local Memory = require "SecondNature/Map/Memory"
local Game = require "SecondNature/Map/Game"
local Theme = require "SecondNature/Map/UI/Theme"
local Targets = {}

function Targets.building(b)
    return { kind = "building", name = World.title(b), x = b.cx, y = b.cy, z = nil, box = { b.x, b.y, b.x2, b.y2 }, building = b.id, ref = b, icon = World.icon(b) }
end

function Targets.point(x, y)
    local edge, hit = nil, nil
    if Roads.ready then edge, hit = Roads.at(x, y, 60) end
    -- A street the player has not discovered is not named.
    if hit and not Game.known(hit.x, hit.y) then edge = nil end
    local name = edge and (hit.d < 8 and edge.street.name or Theme.t("near", edge.street.name)) or (tostring(math.floor(x)) .. ", " .. tostring(math.floor(y)))
    return { kind = "point", name = name, x = x, y = y, z = nil, icon = "map_target" }
end

-- A place from a snapshot pack. Its floor may not be known.
function Targets.listed(v)
    -- z stays nil when no provider gave a floor: a stop or saved place made from it then
    -- has no floor rather than the ground floor.
    return { kind = "point", name = v.name, x = v.x, y = v.y, z = v.z, listed = v, icon = "map_diamond" }
end

-- A point typed as coordinates, named by them (and its floor, when given).
function Targets.coords(x, y, z)
    local name = tostring(x) .. ", " .. tostring(y)
    if z and z ~= 0 then name = name .. " (" .. Theme.floor(z) .. ")" end
    return { kind = "point", name = name, x = x + 0.5, y = y + 0.5, z = z, icon = "map_target", coords = true }
end

function Targets.saved(place)
    return { kind = "saved", name = place.name, x = place.x, y = place.y, z = place.z, ref = place, icon = place.icon or "map_star" }
end

function Targets.stop(stop)
    return { kind = "stop", name = stop.name, x = stop.x, y = stop.y, z = stop.z, box = stop.box, building = stop.building, ref = stop, icon = "map_target" }
end

function Targets.vehicle(v)
    return { kind = "vehicle", name = v.name or v.script, x = v.x, y = v.y, z = nil, ref = v, icon = "map_steeringwheel" }
end

function Targets.container(record)
    if record.vehicle then
        local v = Memory.vehicles[record.vehicle]
        local part = string.gsub(record.key, "^.*:", "")
        local name = getTextOrNull("IGUI_VehiclePart" .. record.type) or getTextOrNull("IGUI_VehiclePart" .. part) or part
        return { kind = "container", name = name .. ", " .. (v and (v.name or v.script) or Theme.t("vehicleMenu")), x = record.x, y = record.y, z = nil, ref = record, icon = "map_steeringwheel" }
    end
    local b = record.building and World.byId[record.building]
    local where = b and World.title(b) or nil
    local name = record.name or Names.container(record.type)
    return { kind = "container", name = where and (name .. ", " .. where) or name, x = record.x, y = record.y, z = record.z, building = record.building, ref = record, icon = "map_lock" }
end

function Targets.summary(t)
    if not t then return nil end
    return { kind = t.kind, name = t.name, x = math.floor(t.x), y = math.floor(t.y), z = t.z, building = t.building, key = t.ref and (t.ref.key or t.ref.id) }
end

return Targets
