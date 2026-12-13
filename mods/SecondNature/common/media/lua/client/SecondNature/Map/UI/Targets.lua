-- Everything that can be gone to, saved or inspected is described the same way:
--   { kind, name, x, y, z, box?, building?, sub?, icon, and the source object }
-- kind = point | building | saved | stop | vehicle | container
-- `icon` is a name of the game's map glyphs (media/ui/LootableMaps/map_*.png), which `Targets.install` puts in the core's
-- Theme as stock art, so `Theme.icon(name)` (a row's `icon`, a menu entry's `icon`) finds them.
local Safe = require "SecondNature/Core/Lang/Safe"
local World = require "SecondNature/Core/World/Buildings"
local Kinds = require "SecondNature/Map/Kinds"
local Roads = require "SecondNature/Map/Roads"
local Names = require "SecondNature/Map/Names"
local Memory = require "SecondNature/Core/World/Memory"
local Game = require "SecondNature/Map/Game"
local Theme = require "SecondNature/Core/UI/Theme"
local Words = require "SecondNature/Map/Words"
local t = Words.t
local Targets = {}

-- The game's own map glyphs (media/ui/LootableMaps), every one it ships.
Targets.GLYPHS = { "map_anvil", "map_apple", "map_armor", "map_arroweast", "map_arrownortheast", "map_arrownorth", "map_arrownorthwest",
    "map_arrowsoutheast", "map_arrowsouth", "map_arrowsouthwest", "map_arrowwest", "map_asterisk", "map_axe", "map_baseball", "map_bed",
    "map_bird", "map_boat", "map_bomb", "map_book", "map_bullets", "map_burger", "map_checkmark", "map_chicken", "map_club", "map_columns",
    "map_cow", "map_crossedswords", "map_cross", "map_deer", "map_diamond", "map_dollarsign", "map_door", "map_egg", "map_exclamation",
    "map_eye", "map_facedead", "map_facehappy", "map_facesad", "map_firet", "map_fish", "map_flower", "map_fuel", "map_furnace",
    "map_garbage", "map_gears", "map_gun", "map_hammer", "map_heartbroken", "map_heart", "map_house", "map_key", "map_knifefork",
    "map_knife", "map_ladder", "map_leaf", "map_lightbulb", "map_lightning", "map_lock", "map_medcross", "map_moon", "map_o",
    "map_pawprint", "map_pig", "map_pill", "map_police", "map_question", "map_rabbit", "map_raccoon", "map_radiation", "map_rodent",
    "map_satellite", "map_sheep", "map_shirt", "map_skull", "map_skyscraper", "map_snowflake", "map_spade", "map_star",
    "map_steeringwheel", "map_sun", "map_target", "map_tent", "map_tire", "map_trap", "map_tree", "map_triangle", "map_turkey",
    "map_vhs", "map_waves", "map_wrench", "map_x", "map_z" }

-- Puts the game's map glyphs in the core's Theme as stock art, and the colour of a pin (a module-specific meaning: the
-- palette's accent is the window's, the route's blue is the road's). Called by the module's install, never at load.
function Targets.install()
    for _, name in ipairs(Targets.GLYPHS) do Theme.setStock(name, "media/ui/LootableMaps/" .. name .. ".png") end
    Theme.setAccent("map_pin", { r = 1, g = 0.82, b = 0.25, a = 1 })
end

-- The colour of a pin on the map for what is looked at (the palette's `warn` where the module is not installed).
function Targets.pinColor() return Theme.accent("map_pin") or Theme.colors.warn end

-- The picture of an item as the game draws it in a list: its script's normal texture, nil when it has none.
function Targets.scriptIcon(script)
    if not script then return nil end
    local texture = Safe.call(script, "getNormalTexture")
    if Theme.usable(texture) then return texture end
    return nil
end

function Targets.building(b)
    return { kind = "building", name = Kinds.title(b), x = b.cx, y = b.cy, z = nil, box = { b.x, b.y, b.x2, b.y2 }, building = b.id, ref = b, icon = Kinds.icon(b) }
end

-- A point's label uses the same nearest hit as the map menu, but its own reach.
Targets.POINT_REACH = 60
function Targets.pointAt(x, y, hit)
    local edge = hit and hit.d <= Targets.POINT_REACH and Game.known(hit.x, hit.y) and hit.edge or nil
    local name = edge and (hit.d < 8 and edge.street.name or t("near", edge.street.name)) or (tostring(math.floor(x)) .. ", " .. tostring(math.floor(y)))
    return { kind = "point", name = name, x = x, y = y, z = nil, icon = "map_target" }
end

function Targets.point(x, y)
    local _, hit
    if Roads.ready then _, hit = Roads.at(x, y, Targets.POINT_REACH) end
    return Targets.pointAt(x, y, hit)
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
    if z and z ~= 0 then name = name .. " (" .. Words.floor(z) .. ")" end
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
        return { kind = "container", name = name .. ", " .. (v and (v.name or v.script) or t("vehicleMenu")), x = record.x, y = record.y, z = nil, ref = record, icon = "map_steeringwheel" }
    end
    local b = record.building and World.byId[record.building]
    local where = b and Kinds.title(b) or nil
    local name = record.name or Names.container(record.type)
    return { kind = "container", name = where and (name .. ", " .. where) or name, x = record.x, y = record.y, z = record.z, building = record.building, ref = record, icon = "map_lock" }
end

function Targets.summary(t)
    if not t then return nil end
    return { kind = t.kind, name = t.name, x = math.floor(t.x), y = math.floor(t.y), z = t.z, building = t.building, key = t.ref and (t.ref.key or t.ref.id) }
end

return Targets
