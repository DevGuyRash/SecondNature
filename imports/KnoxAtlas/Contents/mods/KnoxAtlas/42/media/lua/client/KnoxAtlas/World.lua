-- Every building on the map and the rooms inside it, whether loaded or not.
-- The engine keeps all of this in memory (IsoMetaGrid), so nothing is cached on
-- disk: about 10,000 buildings and 86,000 rooms index in under half a second.
local Names = require "KnoxAtlas/Names"
local Util = require "KnoxAtlas/Util"
local World = { ready = false, buildings = {}, byRoom = {}, rooms = {}, frequency = {}, count = 0, byId = {}, under = {}, basements = 0 }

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

local function boxOf(def) return tostring(def:getX()) .. "," .. tostring(def:getY()) .. "," .. tostring(def:getX2()) .. "," .. tostring(def:getY2()) end
local function levelOf(def)
    local rooms = def:getRooms()
    local first = rooms and rooms:size() > 0 and rooms:get(0)
    return first and first:getZ() or 0
end
function World.reset()
    World.ready, World.buildings, World.byRoom, World.rooms, World.frequency, World.count, World.byId = false, {}, {}, {}, {}, 0, {}
    World.under, World.basements, World.shared, World.cells = {}, 0, {}, {}
end

-- `list` behaves like a Java ArrayList of BuildingDef.
-- Built aside: World keeps the old buildings until the last step puts the finished ones in
-- their place (with no basements linked yet: World.linker does that for these buildings).
function World.builder(list)
    local st = { buildings = {}, byRoom = {}, rooms = {}, frequency = {}, byId = {}, shared = {}, cells = {}, basements = 0 }
    local i, total = 0, list:size()
    return function()
        if i >= total then
            World.buildings, World.byRoom, World.rooms, World.frequency, World.byId = st.buildings, st.byRoom, st.rooms, st.frequency, st.byId
            World.shared, World.cells, World.basements, World.under = st.shared, st.cells, st.basements, {}
            World.count = #st.buildings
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
            local b = { index = #st.buildings + 1, id = World.idOf(def, st.shared),
                x = x, y = y, x2 = x2, y2 = y2, cx = (x + x2) / 2, cy = (y + y2) / 2, rooms = rooms, roomCount = n, minZ = level }
            -- BuildingDef.isBasement() in 42.22.2 is "the first room is below ground" (javap -c). A
            -- basement is a building of its own (Basements.createBasementBuildingDefs), put
            -- under another one; nothing in the def says which.
            b.firstZ = defs:get(0):getZ()
            if b.firstZ < 0 then
                b.basement = true
                st.basements = st.basements + 1
            end
            -- A box both a basement and a building above ground have: the one above keeps the
            -- plain id, the basement takes its level as well (whichever was indexed first).
            local other = st.byId[b.id]
            if other and other.basement ~= b.basement then
                local box = boxOf(def)
                st.shared[box] = true
                local base, above = b, other
                if not b.basement then base, above = other, b end
                -- The level of its first room, as World.idOf reads it, so a lookup finds it.
                base.id = box .. ":b" .. tostring(base.firstZ or base.minZ)
                st.byId[base.id] = base
                st.byId[box] = above
            else
                st.byId[b.id] = b
            end
            st.buildings[b.index] = b
            -- A coarse grid of the buildings by the cells their box touches, for "which buildings
            -- are near this point" without walking all of them.
            for cx = math.floor(x / World.CELL), math.floor(x2 / World.CELL) do
                for cy = math.floor(y / World.CELL), math.floor(y2 / World.CELL) do
                    local k = cx .. "," .. cy
                    local cell = st.cells[k]
                    if not cell then cell = {} st.cells[k] = cell end
                    cell[#cell + 1] = b.index
                end
            end
            for name in pairs(rooms) do
                st.frequency[name] = (st.frequency[name] or 0) + 1
                local list2 = st.byRoom[name]
                if not list2 then
                    list2 = {}
                    st.byRoom[name] = list2
                    st.rooms[#st.rooms + 1] = name
                end
                list2[#list2 + 1] = b.index
            end
        end
        return false
    end
end

-- Which building each basement lies under, as a job. `at(x, y)` gives the building def that has a
-- room on the ground floor at a tile, or nil: IsoMetaGrid.getBuildingAt(x, y, 0), which asks the
-- chunk's rooms at that level. (The two-argument getBuildingAt takes the first building whose
-- bounding box holds the tile, a basement included, so it is not used.) A basement is probed at its
-- middle and just inside its four corners and goes under the building most of those land in; one
-- with nothing above any of them stays unlinked, and no building is qualified by it.
-- World.under[id] lists the ids of the basements under the building `id`.
function World.linker(at)
    local i, buildings, under, overs = 1, World.buildings, {}, {}
    return function()
        for _ = 1, 20 do
            local b = buildings[i]
            if not b then
                -- Aside until now: the buildings and World.under change together, at the end.
                for _, link in ipairs(overs) do link[1].over = link[2] end
                World.under = under
                return true
            end
            i = i + 1
            if b.basement then
                local probes = { { b.cx, b.cy }, { b.x + 1, b.y + 1 }, { b.x2 - 1, b.y + 1 }, { b.x + 1, b.y2 - 1 }, { b.x2 - 1, b.y2 - 1 } }
                local votes, best, bestVotes = {}, nil, 0
                for _, p in ipairs(probes) do
                    local above = World.fromDef(at(math.floor(p[1]), math.floor(p[2])))
                    if above and not above.basement then
                        votes[above.id] = (votes[above.id] or 0) + 1
                        -- The first to reach the most votes keeps the lead: the middle's building on a tie.
                        if votes[above.id] > bestVotes then best, bestVotes = above, votes[above.id] end
                    end
                end
                if best then
                    local list = under[best.id]
                    if not list then list = {} under[best.id] = list end
                    list[#list + 1] = b.id
                    overs[#overs + 1] = { b, best.id }
                end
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
    -- A basement under no building it could be linked to says what it is.
    if b.basement then
        b.title = getText and getText("UI_KnoxAtlas_Basement") or "Basement"
        return b.title
    end
    local kind = World.kind(b)
    if kind then b.title = Names.room(kind)
    elseif b.rooms.bedroom or b.rooms.livingroom then b.title = getText and getText("UI_KnoxAtlas_House") or "House"
    elseif b.rooms.garagestorage or b.rooms.garage then b.title = Names.room("garagestorage")
    elseif b.rooms.office then b.title = getText and getText("UI_KnoxAtlas_Offices") or "Offices"
    else b.title = getText and getText("UI_KnoxAtlas_Building") or "Building" end
    return b.title
end

-- The map's own region at a point: the game's metagrid zones of type "Region" (Muldraugh,
-- West Point, ...), which the map files register. `World.zonesAt(x, y)` is set by Game
-- (getWorld():getMetaGrid():getZonesAt) so this stays plain Lua. Returns the name the map
-- itself shows (its MapLabel text) in lower case, or the zone's own name where it has no
-- label; nil where the game gives none: no region is unknown, not "outside every region".
function World.regionAt(x, y)
    if not World.zonesAt or not x or not y then return nil end
    local zones = World.zonesAt(x, y)
    if not zones then return nil end
    for i = 0, zones:size() - 1 do
        local zone = zones:get(i)
        if zone:getType() == "Region" then
            local raw = zone:getName()
            if raw and raw ~= "" then
                local label = getTextOrNull and getTextOrNull("MapLabel_" .. raw)
                return string.lower(label or raw)
            end
        end
    end
    return nil
end

-- The region of a building (its middle), worked out once.
function World.regionOf(b)
    if b.region == nil then b.region = World.regionAt(b.cx, b.cy) or false end
    return b.region or nil
end

-- A building's id is its box, as it always was (memory and stops saved before keep finding
-- their building). Only a basement whose box is the very box of a building above ground (4 on
-- the 42.22.2 map) is told apart, by its level: the building above keeps the plain id.
function World.idOf(def, shared)
    local box, z = boxOf(def), levelOf(def)
    if z < 0 and (shared or World.shared)[box] then return box .. ":b" .. tostring(z) end
    return box
end

function World.icon(b)
    local kind = World.kind(b)
    local category = kind and Names.category(kind)
    if category then return category.icon end
    return (b.rooms.bedroom and not kind) and "map_house" or "map_skyscraper"
end

function World.fromDef(def)
    if not def then return nil end
    return World.byId[World.idOf(def)]
end

-- The buildings whose box lies within `reach` tiles of (x, y), nearest box first.
World.CELL = 100
function World.near(x, y, reach)
    local out, seen = {}, {}
    for cx = math.floor((x - reach) / World.CELL), math.floor((x + reach) / World.CELL) do
        for cy = math.floor((y - reach) / World.CELL), math.floor((y + reach) / World.CELL) do
            for _, index in ipairs(World.cells[cx .. "," .. cy] or {}) do
                if not seen[index] then
                    seen[index] = true
                    local b = World.buildings[index]
                    -- Distance from the point to the box (0 inside it).
                    local dx = math.max(b.x - x, 0, x - b.x2)
                    local dy = math.max(b.y - y, 0, y - b.y2)
                    local d = math.sqrt(dx * dx + dy * dy)
                    if d <= reach then out[#out + 1] = { b = b, d = d } end
                end
            end
        end
    end
    table.sort(out, function(a, c) return a.d < c.d end)
    return out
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
-- `accept` is what the player may be shown (others are counted as hidden); `keep`, what was
-- asked for (others are simply not part of the answer: a region, say).
function World.withRoomsJob(rooms, x, y, limit, accept, keep)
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
                if keep and not keep(b) then -- not asked for
                elseif accept and not accept(b) then job.hidden = job.hidden + 1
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
