-- Every building on the map and the rooms inside it, whether loaded or not.
-- The engine keeps all of this in memory (IsoMetaGrid), so nothing is cached on
-- disk: about 10,000 buildings and 86,000 rooms index in under half a second.
local Names = require "KnoxAtlas/Names"
local Util = require "KnoxAtlas/Util"
local World = { ready = false, buildings = {}, byRoom = {}, rooms = {}, frequency = {}, count = 0, byId = {} }

local function nameOf(b)
    local best, bestDf = nil, nil
    for room in pairs(b.rooms) do
        if not Names.generic[room] then
            local df = World.frequency[room] or 1
            local known = Names.category(room) ~= nil
            -- A recognised kind of place beats a rare side room such as "vault",
            -- and a shop floor beats the stockroom behind it.
            local back = string.find(room, "storage", 1, true) or string.find(room, "kitchen", 1, true) or string.find(room, "counter", 1, true)
            local rank = (known and 0 or 100000) + (back and 50000 or 0) + df
            if not bestDf or rank < bestDf then best, bestDf = room, rank end
        end
    end
    return best
end

function World.reset()
    World.ready, World.buildings, World.byRoom, World.rooms, World.frequency, World.count, World.byId = false, {}, {}, {}, {}, 0, {}
end

-- `list` behaves like a Java ArrayList of BuildingDef.
function World.builder(list)
    World.reset()
    local i, total = 0, list:size()
    return function()
        if i >= total then
            World.count = #World.buildings
            World.ready = true
            return true
        end
        local def = list:get(i)
        i = i + 1
        local rooms, defs = {}, def:getRooms()
        local n, level = defs:size(), 99
        for r = 0, n - 1 do
            local room = defs:get(r)
            local name = room:getName()
            rooms[name] = (rooms[name] or 0) + 1
            local z = room:getZ()
            if z < level then level = z end
        end
        if n > 0 then
            local x, y, x2, y2 = def:getX(), def:getY(), def:getX2(), def:getY2()
            local b = { index = #World.buildings + 1, id = tostring(x) .. "," .. tostring(y) .. "," .. tostring(x2) .. "," .. tostring(y2),
                x = x, y = y, x2 = x2, y2 = y2, cx = (x + x2) / 2, cy = (y + y2) / 2, rooms = rooms, roomCount = n, minZ = level }
            World.buildings[b.index] = b
            World.byId[b.id] = b
            for name in pairs(rooms) do
                World.frequency[name] = (World.frequency[name] or 0) + 1
                local list2 = World.byRoom[name]
                if not list2 then
                    list2 = {}
                    World.byRoom[name] = list2
                    World.rooms[#World.rooms + 1] = name
                end
                list2[#list2 + 1] = b.index
            end
        end
        return false
    end
end

-- The room that best says what this building is, resolved on first use because
-- it depends on how common each room is across the finished index.
function World.kind(b)
    if b.kind == nil then b.kind = nameOf(b) or false end
    return b.kind or nil
end

function World.title(b)
    if b.title then return b.title end
    local kind = World.kind(b)
    if kind then b.title = Names.room(kind)
    elseif b.rooms.bedroom or b.rooms.livingroom then b.title = getText and getText("UI_KnoxAtlas_House") or "House"
    elseif b.rooms.garagestorage or b.rooms.garage then b.title = Names.room("garagestorage")
    elseif b.rooms.office then b.title = getText and getText("UI_KnoxAtlas_Offices") or "Offices"
    else b.title = getText and getText("UI_KnoxAtlas_Building") or "Building" end
    return b.title
end

function World.icon(b)
    local kind = World.kind(b)
    local category = kind and Names.category(kind)
    if category then return category.icon end
    return (b.rooms.bedroom and not kind) and "map_house" or "map_skyscraper"
end

function World.fromDef(def)
    if not def then return nil end
    return World.byId[tostring(def:getX()) .. "," .. tostring(def:getY()) .. "," .. tostring(def:getX2()) .. "," .. tostring(def:getY2())]
end

function World.at(x, y)
    if not getWorld then return nil end
    return World.fromDef(getWorld():getMetaGrid():getBuildingAt(math.floor(x), math.floor(y)))
end

-- The closest building with any of the rooms. `accept` may be costly, so it is
-- only asked about buildings that would win.
function World.nearest(rooms, x, y, accept)
    local best, bestD = nil, nil
    for _, room in ipairs(rooms) do
        local list = World.byRoom[room]
        if list then
            for i = 1, #list do
                local b = World.buildings[list[i]]
                local d = Util.dist(x, y, b.cx, b.cy)
                if (not bestD or d < bestD) and (not accept or accept(b)) then best, bestD = b, d end
            end
        end
    end
    return best, bestD
end

-- Buildings that contain any of the rooms, nearest first, as a job. Afterwards job.list
-- holds the nearest `limit` that `accept` allows, job.total how many it allowed and
-- job.hidden how many it did not.
function World.withRoomsJob(rooms, x, y, limit, accept)
    local job, seen = { list = {}, total = 0, hidden = 0 }, {}
    local r, i = 1, 1
    job.step = function()
        local list = rooms[r] and World.byRoom[rooms[r]]
        if not list then
            if not rooms[r] then return true end
            r, i = r + 1, 1
            return false
        end
        for _ = 1, 40 do
            local index = list[i]
            if not index then
                r, i = r + 1, 1
                return false
            end
            i = i + 1
            if not seen[index] then
                seen[index] = true
                local b = World.buildings[index]
                if accept and not accept(b) then job.hidden = job.hidden + 1
                else
                    job.total = job.total + 1
                    local d, found = Util.dist(x, y, b.cx, b.cy), job.list
                    local n = #found
                    if not limit or n < limit or d < found[n].d then
                        local at = (not limit or n < limit) and n + 1 or n
                        while at > 1 and found[at - 1].d > d do
                            found[at] = found[at - 1]
                            at = at - 1
                        end
                        found[at] = { building = b, d = d }
                    end
                end
            end
        end
        return false
    end
    return job
end

return World
