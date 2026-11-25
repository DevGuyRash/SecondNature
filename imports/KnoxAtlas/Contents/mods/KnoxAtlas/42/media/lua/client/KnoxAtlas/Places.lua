-- Places the player saved, and saved routes.
local Store = require "KnoxAtlas/Store"
local Log = require "KnoxAtlas/Log"
local Util = require "KnoxAtlas/Util"
local Places = { list = {}, routes = {}, nextId = 1, dirty = false }

Places.icons = { "map_star", "map_house", "map_lock", "map_apple", "map_medcross", "map_gun", "map_hammer", "map_fuel", "map_wrench", "map_book", "map_skull", "map_question", "map_x" }
Places.colors = { { id = "white", 1, 1, 1 }, { id = "yellow", 1, 0.82, 0.25 }, { id = "green", 0.45, 0.85, 0.45 }, { id = "blue", 0.45, 0.7, 1 }, { id = "red", 1, 0.42, 0.38 } }

function Places.load()
    Places.list, Places.routes, Places.nextId = {}, {}, 1
    for _, row in ipairs(Store.load("places") or {}) do
        if row.x and row.y then
            Places.list[#Places.list + 1] = row
            if row.id and row.id >= Places.nextId then Places.nextId = row.id + 1 end
        end
    end
    for _, row in ipairs(Store.load("routes") or {}) do if row.name then Places.routes[#Places.routes + 1] = row end end
end

function Places.save()
    Places.dirty = false
    return Store.save("places", Places.list) and Store.save("routes", Places.routes)
end

function Places.add(name, x, y, z, icon)
    local place = { id = Places.nextId, name = name, x = math.floor(x), y = math.floor(y), z = z or 0, icon = icon or "map_star", color = "yellow" }
    Places.nextId = Places.nextId + 1
    Places.list[#Places.list + 1] = place
    Places.save()
    Log.step("place saved", { place = place })
    return place
end

function Places.remove(place)
    local i = Util.indexOf(Places.list, place)
    if not i then return false end
    table.remove(Places.list, i)
    Places.save()
    Log.step("place removed", { place = place })
    return true
end

function Places.change(place, field, value)
    Log.step("place changed", { id = place.id, field = field, from = place[field], to = value })
    place[field] = value
    Places.save()
end

function Places.color(place)
    for _, c in ipairs(Places.colors) do if c.id == place.color then return c end end
    return Places.colors[1]
end

function Places.saveRoute(name, plan)
    for i, r in ipairs(Places.routes) do
        if r.name == name then
            Places.routes[i] = plan
            plan.name = name
            Places.save()
            Log.step("route replaced", { name = name, stops = #plan.stops })
            return
        end
    end
    plan.name = name
    Places.routes[#Places.routes + 1] = plan
    Util.sortBy(Places.routes, function(r) return string.lower(r.name) end)
    Places.save()
    Log.step("route saved", { name = name, stops = #plan.stops })
end

function Places.removeRoute(name)
    for i, r in ipairs(Places.routes) do
        if r.name == name then
            table.remove(Places.routes, i)
            Places.save()
            Log.step("route deleted", { name = name })
            return
        end
    end
end

return Places
