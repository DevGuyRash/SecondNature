-- Places the player saved, saved routes, collections of picked results, and saved searches.
local Store = require "KnoxAtlas/Store"
local Log = require "KnoxAtlas/Log"
local Util = require "KnoxAtlas/Util"
local Places = { list = {}, routes = {}, collections = {}, searches = {}, nextId = 1, dirty = false }

Places.icons = { "map_star", "map_house", "map_lock", "map_apple", "map_medcross", "map_gun", "map_hammer", "map_fuel", "map_wrench", "map_book", "map_skull", "map_question", "map_x" }
Places.colors = { { id = "white", 1, 1, 1 }, { id = "yellow", 1, 0.82, 0.25 }, { id = "green", 0.45, 0.85, 0.45 }, { id = "blue", 0.45, 0.7, 1 }, { id = "red", 1, 0.42, 0.38 } }

local function aPlace(row)
    if type(row.x) ~= "number" or type(row.y) ~= "number" or type(row.name) ~= "string" then return nil end
    if type(row.id) ~= "number" then row.id = nil end
    return row
end

function Places.aRoute(row)
    if type(row.stops) ~= "table" then return nil end
    for _, stop in ipairs(row.stops) do
        if type(stop) ~= "table" or type(stop.x) ~= "number" or type(stop.y) ~= "number" or type(stop.name) ~= "string" or stop.id == nil then return nil end
    end
    for _, v in ipairs(row.vias or {}) do if type(v) ~= "table" or type(v.key) ~= "table" or type(v.key.x) ~= "number" or type(v.key.y) ~= "number" then return nil end end
    for _, k in ipairs(row.avoid or {}) do if type(k) ~= "table" or type(k.x) ~= "number" or type(k.y) ~= "number" then return nil end end
    return row
end

function Places.load()
    Places.list, Places.routes, Places.nextId = {}, {}, 1
    for _, row in ipairs(Store.load("places", aPlace) or {}) do
        Places.list[#Places.list + 1] = row
        if row.id and row.id >= Places.nextId then Places.nextId = row.id + 1 end
    end
    -- An id is never given twice, even after the place that had it is gone: a collection
    -- may still point at it.
    local kept = (Store.load("ids") or {})[1]
    if kept and type(kept.next) == "number" and kept.next > Places.nextId then Places.nextId = kept.next end
    Places.routes = Store.load("routes", function(row) return type(row.name) == "string" and Places.aRoute(row) or nil end) or {}
    Places.collections = Store.load("collections", function(row)
        if type(row.name) ~= "string" or type(row.members) ~= "table" then return nil end
        for _, m in ipairs(row.members) do if type(m) ~= "table" or type(m.key) ~= "string" or type(m.kind) ~= "string" then return nil end end
        return row
    end) or {}
    Places.searches = Store.load("searches", function(row) return type(row.name) == "string" and type(row.query) == "string" and row or nil end) or {}
end

-- Kept by name, newest replacing an older one of the same name.
-- Kept by name, newest replacing an older one of the same name. Nothing changes unless it
-- is safely written: returns the row, or nil.
local function keep(list, file, row, what)
    local copy = {}
    for i, r in ipairs(list) do copy[i] = r end
    local replaced = false
    for i, r in ipairs(copy) do
        if r.name == row.name then copy[i], replaced = row, true break end
    end
    if not replaced then
        copy[#copy + 1] = row
        Util.sortBy(copy, function(r) return string.lower(r.name) end)
    end
    if not Store.save(file, copy) then return nil end
    for i = #list, 1, -1 do list[i] = nil end
    for i, r in ipairs(copy) do list[i] = r end
    Log.step(what .. (replaced and " replaced" or " saved"), { name = row.name })
    return row
end

local function drop(list, file, name, what)
    for i, r in ipairs(list) do
        if r.name == name then
            local copy = {}
            for k, other in ipairs(list) do if k ~= i then copy[#copy + 1] = other end end
            if not Store.save(file, copy) then return false end
            table.remove(list, i)
            Log.step(what .. " deleted", { name = name })
            return true
        end
    end
    return false
end

function Places.find(list, name)
    for _, r in ipairs(list) do if r.name == name then return r end end
    return nil
end

-- members: picked entries (see Picked.lua); query: the search they came from, if any.
function Places.saveCollection(name, members, query, total)
    return keep(Places.collections, "collections", { name = name, members = members, query = query, total = total }, "collection")
end
function Places.removeCollection(name) return drop(Places.collections, "collections", name, "collection") end

-- `made` is what it was made with ({ mods, game, language }): the same words can mean
-- other things with other mods, another version or another language.
function Places.saveSearch(name, query, made)
    return keep(Places.searches, "searches", { name = name, query = query, made = made }, "search")
end
function Places.removeSearch(name) return drop(Places.searches, "searches", name, "search") end

function Places.save()
    Places.dirty = false
    Store.save("ids", { { next = Places.nextId } })
    local ok = Store.save("places", Places.list)
    return Store.save("routes", Places.routes) and ok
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

function Places.findRoute(name)
    for _, r in ipairs(Places.routes) do if r.name == name then return r end end
    return nil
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
