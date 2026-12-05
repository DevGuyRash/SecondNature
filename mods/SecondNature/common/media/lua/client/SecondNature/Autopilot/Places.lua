-- What "here" means indoors: the place the survivor stands in, and the rooms of it
-- to search, walk and explore. A place is decided by walking, not by the game's
-- building records: every room reachable from where the survivor stands through
-- doors, openings and stairs without stepping outside. Joined stores (an inside
-- door between them) are one place; two shops that share a record and only open
-- to the street are two. A locked, barricaded or sealed inside door is a wall (breaking
-- in is never Second Nature's call), and so are windows, ladders and sheet ropes.
-- (The game lets a survivor who is inside open a locked door from the room on either side, IsoDoor.canBeOpenFromInside;
-- the plan still says wall.)
--
-- The place model, the 8x8 room sections, the floor penalty and the frontier walk
-- are ported from the author's own LootBox mod (LootBox/Places.lua, Survey.lua,
-- Jobs.lua and World.lua), copied here under Second Nature's MIT licence rather
-- than shared as a dependency, without LootBox's room naming. Everything reads
-- the game through pcall: a missing value is "not known", never an error.
local Places = {}

local MAX_RECORDS, MAX_ROOMS, CACHE_MS = 24, 800, 20000
local SECTION_SIZE, FLOOR_TILES, CELL = 8, 12, 16
local EXPLORE_TTL_MS, MAX_HOPS = 30 * 60 * 1000, 6

local graphs = {}

local function call(object, method, ...)
    local fn = object and object[method]
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, object, ...)
    if ok then return value end
end

-- Java ints can arrive as userdata.
local function num(value)
    if type(value) == "number" then return value end
    if value == nil then return nil end
    return tonumber(tostring(value))
end

local function integer(value)
    value = num(value)
    if value and value == value and value == math.floor(value) and math.abs(value) < 2147483647 then return value end
end

local function now() return getTimestampMs() end

local function roomOf(square)
    local room = call(square, "getRoom")
    return room and call(room, "getRoomDef") or nil
end

-- A missing tile is out of sight only where the ground under it is too; over loaded
-- ground it is open air (a level above a ground floor), or earth below a basement.
local function unseen(cell, x, y, z)
    return z <= 0 or cell:getGridSquare(x, y, 0) == nil
end

-- ------------------------------------------------------------------ the graph

local function rectsOf(def)
    local result, list = {}, call(def, "getRects")
    local minX, minY, maxX, maxY
    for index = 0, (list and num(call(list, "size")) or 0) - 1 do
        local rect = call(list, "get", index)
        local x, y = integer(call(rect, "getX")), integer(call(rect, "getY"))
        local w, h = integer(call(rect, "getW")), integer(call(rect, "getH"))
        if x and y and w and h and w > 0 and h > 0 then
            result[#result + 1] = {x = x, y = y, x2 = x + w, y2 = y + h}
            minX, minY = math.min(minX or x, x), math.min(minY or y, y)
            maxX, maxY = math.max(maxX or x + w, x + w), math.max(maxY or y + h, y + h)
        end
    end
    return result, minX, minY, maxX, maxY
end

-- The building records that share one's ground or stand on it, as a basement does.
local function stacked(grid, first)
    local found, order, cursor = {[first] = true}, {first}, 1
    local near = ArrayList and ArrayList.new and ArrayList.new()
    while near and order[cursor] and #order < MAX_RECORDS do
        local def = order[cursor]
        cursor = cursor + 1
        near:clear()
        call(grid, "getBuildingsIntersecting", (integer(call(def, "getX")) or 0) - 1, (integer(call(def, "getY")) or 0) - 1,
            (integer(call(def, "getW")) or 0) + 2, (integer(call(def, "getH")) or 0) + 2, near)
        for index = 0, near:size() - 1 do
            local other = near:get(index)
            if other and not found[other] and #order < MAX_RECORDS then found[other] = true; order[#order + 1] = other end
        end
    end
    return order
end

local function collect(defs)
    local rooms = {}
    for _, def in ipairs(defs) do
        local list = call(def, "getRooms")
        local count = list and num(call(list, "size")) or 0
        for index = 0, count - 1 do
            if #rooms >= MAX_ROOMS then break end
            local native = call(list, "get", index)
            local z = integer(call(native, "getZ"))
            if native and z then
                local rects, x, y, x2, y2 = rectsOf(native)
                local name = call(native, "getName")
                local id = call(native, "getIDString") or call(native, "getID")
                rooms[#rooms + 1] = {def = native, building = def, z = z, name = type(name) == "string" and name or "",
                    id = tostring(id or ("room:" .. #rooms + 1)), rects = rects, x = x, y = y, x2 = x2, y2 = y2,
                    area = integer(call(native, "getArea")) or 0, index = #rooms + 1}
            end
        end
    end
    return rooms
end

local function sets(count)
    local parent = {}
    for index = 1, count do parent[index] = index end
    local function find(a)
        while parent[a] ~= a do parent[a] = parent[parent[a]]; a = parent[a] end
        return a
    end
    return find, function(a, b) a, b = find(a), find(b); if a ~= b then parent[b] = a end end
end

local function overlaps(p, q) return p.x < q.x2 and q.x < p.x2 and p.y < q.y2 and q.y < p.y2 end

local function contains(room, x, y)
    for _, rect in ipairs(room.rects) do
        if x >= rect.x and x < rect.x2 and y >= rect.y and y < rect.y2 then return true end
    end
    return false
end

-- A door that is no way through for a survivor already inside: the plan counts a locked or barricaded inside door (one
-- between rooms; a locked way out of the building is still a way out) as a wall (the game itself opens an ordinary locked door from inside, IsoDoor couldBeOpen and canBeOpenFromInside, Build
-- 42.22.2, but a search that planned on that would be breaking a lock the survivor was not meant to). A locked door,
-- a barricaded one, one its sprite says is forceLocked, a padlocked one and one with a mod lock (mod data CustomLock)
-- all stay walls here.
local function sealed(from, to, between)
    local door = call(from, "getDoorTo", to)
    if not door then return false end
    if call(door, "isBarricaded") == true or call(door, "isLockedByPadlock") == true then return true end
    -- Between rooms a locked door is a wall; the building's own way out stays one (the game opens it from inside).
    if between and (call(door, "isLocked") == true or call(door, "isLockedByKey") == true) then return true end
    local props = call(door, "getProperties")
    if props and (call(props, "has", "forceLocked") == true or call(props, "Is", "forceLocked") == true) then return true end
    local data = call(door, "getModData")
    if type(data) == "table" and data.CustomLock then return true end
    return false
end

-- What lies between two rooms on one floor, along their shared edges: whether one can walk
-- through (a door that opens, or no wall), whether it is open (no wall at all), whether the
-- only doors are sealed, and whether some of it is out of sight.
local function between(cell, a, b)
    local length, walked, open, unknown, blocked, z = 0, false, false, false, false, a.z
    local function edge(x1, y1, x2, y2, dx, dy, span)
        if span <= 0 then return end
        length = length + span
        for _ = 1, span do
            if open then return end
            local from = cell:getGridSquare(x1, y1, z)
            local to = from and cell:getGridSquare(x2, y2, z)
            if not to then unknown = unknown or unseen(cell, x1, y1, z) or unseen(cell, x2, y2, z)
            elseif call(from, "isDoorTo", to) == true then
                if sealed(from, to, true) then blocked = true else walked = true end
            elseif not (call(from, "isWallTo", to) == true or call(from, "isWindowTo", to) == true) then
                walked, open = true, true
                return
            end
            x1, y1, x2, y2 = x1 + dx, y1 + dy, x2 + dx, y2 + dy
        end
    end
    for _, p in ipairs(a.rects) do
        for _, q in ipairs(b.rects) do
            if overlaps(p, q) then length, walked, open = length + 1, true, true end
            if p.x2 == q.x or q.x2 == p.x then
                local left, right = p.x2 == q.x and p.x2 - 1 or p.x, p.x2 == q.x and q.x or p.x - 1
                local y = math.max(p.y, q.y)
                edge(left, y, right, y, 0, 1, math.min(p.y2, q.y2) - y)
            end
            if p.y2 == q.y or q.y2 == p.y then
                local top, bottom = p.y2 == q.y and p.y2 - 1 or p.y, p.y2 == q.y and q.y or p.y - 1
                local x = math.max(p.x, q.x)
                edge(x, top, x, bottom, 1, 0, math.min(p.x2, q.x2) - x)
            end
        end
    end
    return length, walked, open, unknown, blocked
end

local function sharesGround(a, b)
    for _, p in ipairs(a.rects) do for _, q in ipairs(b.rects) do if overlaps(p, q) then return true end end end
    return false
end

-- Where a flight of stairs arrives on the floor above: the tile beyond its top. North stairs
-- climb toward lower y and west stairs toward lower x. Nil when the game does not say which way
-- they go, and nil with true when part of the flight is out of sight.
local function landing(cell, x, y, z, square)
    local dx, dy = 0, 0
    if call(square, "HasStairsNorth") == true then dy = -1
    elseif call(square, "HasStairsWest") == true then dx = -1
    else return nil end
    for _ = 1, 3 do
        local step = cell:getGridSquare(x + dx, y + dy, z)
        if not step then
            if unseen(cell, x + dx, y + dy, z) then return nil, nil, true end
            break
        end
        if not ((dy ~= 0 and call(step, "HasStairsNorth") == true) or (dx ~= 0 and call(step, "HasStairsWest") == true)) then break end
        x, y = x + dx, y + dy
    end
    return x + dx, y + dy
end

-- Stairs in a loaded room lead to the room above that holds their landing. Only the ground
-- within a flight's length of a room above is looked at, one tile in three (a flight is three
-- tiles in a row). Ladders, sheet ropes and windows are never routes.
local function stairsUp(cell, room, nearby)
    local reached, unknown = {}, false
    for _, rect in ipairs(room.rects) do
        local x1, y1, x2, y2 = rect.x2, rect.y2, rect.x - 1, rect.y - 1
        for _, other in ipairs(nearby) do
            for _, top in ipairs(other.rects) do
                x1, y1 = math.min(x1, math.max(rect.x, top.x - 4)), math.min(y1, math.max(rect.y, top.y - 4))
                x2, y2 = math.max(x2, math.min(rect.x2 - 1, top.x2 + 3)), math.max(y2, math.min(rect.y2 - 1, top.y2 + 3))
            end
        end
        for x = x1, x2 do
            for y = y1 + (3 - (x + y1) % 3) % 3, y2, 3 do
                local square = cell:getGridSquare(x, y, room.z)
                if not square then unknown = unknown or unseen(cell, x, y, room.z)
                elseif call(square, "HasStairs") == true then
                    local lx, ly, hidden = landing(cell, x, y, room.z, square)
                    unknown = unknown or hidden == true
                    for _, other in ipairs(nearby) do
                        if not reached[other] and not hidden then
                            if lx then reached[other] = contains(other, lx, ly) or nil
                            else
                                for dx = -1, 1 do for dy = -1, 1 do
                                    if contains(other, x + dx, y + dy) then reached[other] = true end
                                end end
                            end
                        end
                    end
                end
            end
        end
    end
    return reached, unknown
end

-- Rooms of one floor by 16-tile cells, so a room meets only the rooms near it.
local function index(list)
    local cells, seen, query = {}, {}, 0
    for _, room in ipairs(list) do
        if room.x then
            for cx = math.floor((room.x - 1) / CELL), math.floor(room.x2 / CELL) do
                for cy = math.floor((room.y - 1) / CELL), math.floor(room.y2 / CELL) do
                    local key = cx * 100000 + cy
                    cells[key] = cells[key] or {}
                    table.insert(cells[key], room)
                end
            end
        end
    end
    return function(room, after, visit)
        query = query + 1
        for cx = math.floor((room.x - 1) / CELL), math.floor(room.x2 / CELL) do
            for cy = math.floor((room.y - 1) / CELL), math.floor(room.y2 / CELL) do
                for _, other in ipairs(cells[cx * 100000 + cy] or {}) do
                    if other.index > after and seen[other.index] ~= query then
                        seen[other.index] = query
                        if other.x <= room.x2 and room.x <= other.x2 and other.y <= room.y2 and room.y <= other.y2 then visit(other) end
                    end
                end
            end
        end
    end
end

local function connect(rooms, cell)
    local find, join = sets(#rooms)
    local byZ, near, open, walled = {}, {}, {}, {}
    for _, room in ipairs(rooms) do
        byZ[room.z] = byZ[room.z] or {}
        table.insert(byZ[room.z], room)
        open[room] = {}
    end
    for z, list in pairs(byZ) do near[z] = index(list) end
    for _, a in ipairs(rooms) do
        if a.x then
            near[a.z](a, a.index, function(b)
                local length, walked, wide, unknown, blocked = between(cell, a, b)
                if length == 0 then return end
                -- Out of sight, one record's rooms count as joined, as the game groups them.
                if walked or (unknown and a.building == b.building) then join(a.index, b.index) end
                if blocked and not walked then walled[#walled + 1] = {a, b} end
                if wide then open[a][b], open[b][a] = true, true end
            end)
        end
    end
    -- Floors are joined by stairs, or, out of sight, by sharing ground.
    for _, room in ipairs(rooms) do
        if byZ[room.z + 1] and room.x then
            local nearby, partners, apart = {}, {}, false
            near[room.z + 1](room, 0, function(other)
                nearby[#nearby + 1] = other
                apart = apart or find(room.index) ~= find(other.index)
                if sharesGround(room, other) then partners[#partners + 1] = other end
            end)
            if apart then
                local reached, unknown = stairsUp(cell, room, nearby)
                for other in pairs(reached) do join(room.index, other.index) end
                if unknown then
                    for _, other in ipairs(partners) do join(room.index, other.index) end
                end
            end
        end
    end
    return find, open, walled
end

local function graphOf(grid, record)
    local defs = stacked(grid, record)
    local rooms = collect(defs)
    local byDef, records = {}, {}
    for _, room in ipairs(rooms) do byDef[room.def] = room end
    for _, def in ipairs(defs) do records[def] = true end
    local find, open, walled = connect(rooms, getCell())
    return {rooms = rooms, byDef = byDef, records = records, find = find, open = open, walled = walled,
        places = {}, truncated = #rooms >= MAX_ROOMS}
end

local function fresh(record)
    local known = graphs[record]
    local stamp = now()
    return known and stamp >= known.stamp and stamp - known.stamp < CACHE_MS and known.graph or nil
end

local function keep(graph)
    local stamp = now()
    for record, known in pairs(graphs) do
        if stamp - known.stamp >= CACHE_MS or stamp < known.stamp then graphs[record] = nil end
    end
    for record in pairs(graph.records) do graphs[record] = {stamp = stamp, graph = graph} end
end

function Places.forget() graphs = {} end

-- ----------------------------------------------------------------- the place

local function placeOf(graph, mine)
    local root = graph.find(mine.index)
    local cached = graph.places[root]
    if cached then return cached end
    local place = {rooms = {}, byDef = {}, byId = {}, floors = {}, truncated = graph.truncated, walled = {}}
    local floorSeen, first = {}, nil
    for _, room in ipairs(graph.rooms) do
        if graph.find(room.index) == root then
            place.rooms[#place.rooms + 1] = room
            place.byDef[room.def], place.byId[room.id] = room, room
            if not floorSeen[room.z] then floorSeen[room.z] = true; place.floors[#place.floors + 1] = room.z end
            if not first or room.id < first then first = room.id end
        end
    end
    table.sort(place.floors)
    place.key = "place:" .. tostring(first)
    place.graph, place.root = graph, root
    -- Rooms next to this place that a sealed door keeps out: named, with why, for the report.
    local listed = {}
    for _, pair in ipairs(graph.walled) do
        for side = 1, 2 do
            local inside, outside = pair[side], pair[3 - side]
            if graph.find(inside.index) == root and graph.find(outside.index) ~= root and not listed[outside.id] then
                listed[outside.id] = true
                place.walled[#place.walled + 1] = {id = outside.id, name = outside.name, z = outside.z,
                    reason = "behind a locked, barricaded or sealed door"}
            end
        end
    end
    graph.places[root] = place
    return place
end

-- The place the square is in: its room's connected rooms. Nil with a reason outdoors or when
-- the game's records say nothing.
function Places.at(square)
    if not square then return nil, "no square" end
    local def = call(call(square, "getRoom"), "getRoomDef")
    if not def then return nil, "outdoors" end
    local record = call(def, "getBuilding")
    if not record then return nil, "no building record" end
    local graph = fresh(record)
    if not graph then
        local grid = getWorld and call(getWorld(), "getMetaGrid")
        if not grid then return nil, "no map" end
        local ok, built = pcall(graphOf, grid, record)
        if not ok then return nil, "could not be read" end
        keep(built)
        graph = built
    end
    local mine = graph.byDef[def]
    if not mine then return nil, "room not in the building's records" end
    return placeOf(graph, mine), nil, mine
end

-- Whether both squares are in one place (the whole place, whatever the floor settings): a walk
-- between them stays inside the building, by its own stairs and doors.
function Places.together(a, b)
    local place = Places.at(a)
    if not place or not b then return false end
    local def = call(call(b, "getRoom"), "getRoomDef")
    return def ~= nil and place.byDef[def] ~= nil
end

-- Settings: "building" (the whole place), "floor", "room"; floors up and down are limits or
-- nil for no limit. Read from Options when it is loaded; defaults otherwise.
local optionsModule, optionsTried
function Places.settings()
    -- The game's Lua has no `package` table: ask require, once, and never throw.
    if not optionsTried then
        optionsTried = true
        local ok, loaded = pcall(require, "SecondNature/Autopilot/Options")
        if ok and type(loaded) == "table" then optionsModule = loaded end
    end
    local options = optionsModule
    local mode = options and options.searchScope and options.searchScope() or "building"
    local up = options and options.searchFloorsUp and options.searchFloorsUp() or nil
    local down = options and options.searchFloorsDown and options.searchFloorsDown() or nil
    return {mode = mode, up = up, down = down}
end

-- The rooms to search from this square under the settings, or nil outdoors. The key says which
-- rooms and floors, so a cache never answers for another set.
function Places.scope(square, settings)
    local place, why, mine = Places.at(square)
    if not place then return nil, why end
    return Places.scopeOf(place, mine, settings)
end

-- The same rules for any place, from the room it is entered by (`mine`).
function Places.scopeOf(place, mine, settings)
    settings = settings or Places.settings()
    local mode = settings.mode == "floor" and "floor" or settings.mode == "room" and "room" or "building"
    local up, down = num(settings.up), num(settings.down)
    local memo = mine.id .. "/" .. mode .. "/" .. tostring(up) .. "/" .. tostring(down)
    place.scopes = place.scopes or {}
    if place.scopes[memo] then return place.scopes[memo] end
    local rooms = {}
    if mode == "room" then
        local seen, queue, cursor = {[mine] = true}, {mine}, 1
        while queue[cursor] do
            for other in pairs(place.graph.open[queue[cursor]] or {}) do
                if not seen[other] and other.z == mine.z and place.byDef[other.def] then seen[other] = true; queue[#queue + 1] = other end
            end
            cursor = cursor + 1
        end
        for _, room in ipairs(place.rooms) do if seen[room] then rooms[#rooms + 1] = room end end
    else
        for _, room in ipairs(place.rooms) do
            local dz = room.z - mine.z
            if mode == "floor" then
                if dz == 0 then rooms[#rooms + 1] = room end
            elseif not ((up and dz > up) or (down and -dz > down)) then rooms[#rooms + 1] = room end
        end
    end
    local scope = {place = place, mode = mode, rooms = rooms, byDef = {}, byId = {}, floorSet = {}, floors = {}, home = mine,
        homeZ = mine.z, truncated = place.truncated}
    for _, room in ipairs(rooms) do
        scope.byDef[room.def], scope.byId[room.id] = room, room
        if not scope.floorSet[room.z] then scope.floorSet[room.z] = true; scope.floors[#scope.floors + 1] = room.z end
    end
    table.sort(scope.floors)
    -- Rooms and floors decide the answer; only a room scope depends on which room one stands in.
    scope.key = place.key .. "/" .. mode .. "/" .. table.concat(scope.floors, ",") .. (mode == "room" and "/" .. mine.id or "")
    place.scopes[memo] = scope
    return scope
end

-- The tiles of one room (its RoomDef) as {x, y, z}, up to a cap.
function Places.roomTiles(def, cap)
    local tiles = {}
    local z = integer(call(def, "getZ")) or 0
    for _, rect in ipairs(rectsOf(def)) do
        for y = rect.y, rect.y2 - 1 do
            for x = rect.x, rect.x2 - 1 do
                if #tiles >= (cap or 2500) then return tiles end
                tiles[#tiles + 1] = {x = x, y = y, z = z}
            end
        end
    end
    return tiles
end

-- The ways out of a place to open ground: a door (or a gap with no wall) between a tile of one of its
-- ground-floor rooms and a loaded outdoor tile, that is no sealed door. Each is {x, y, z, ox, oy} (the
-- tile inside and the tile just outside). Read once with the place; a tile that is not loaded is not
-- a door that can be seen yet.
function Places.doors(place)
    if place.doors then return place.doors end
    local doors, seen = {}, {}
    local cell = getCell()
    local lowest
    for _, room in ipairs(place.rooms) do if not lowest or room.z < lowest then lowest = room.z end end
    local function look(room, x, y, ox, oy)
        local inside = cell:getGridSquare(x, y, room.z)
        local outside = inside and cell:getGridSquare(ox, oy, room.z)
        if not outside or roomOf(outside) then return end
        local id = x .. ":" .. y .. ":" .. ox .. ":" .. oy .. ":" .. room.z
        if seen[id] then return end
        if call(inside, "isDoorTo", outside) == true then
            if not sealed(inside, outside) then
                seen[id] = true
                -- Locked: opened from inside, but from the street only with its key (keyId, for those who carry it).
                local object = call(inside, "getDoorTo", outside)
                local locked = object ~= nil and (call(object, "isLocked") == true or call(object, "isLockedByKey") == true)
                doors[#doors + 1] = {x = x, y = y, z = room.z, ox = ox, oy = oy, locked = locked or nil,
                    keyId = locked and num(call(object, "getKeyId")) or nil}
            end
        elseif call(inside, "isWallTo", outside) == false and call(inside, "isWindowTo", outside) == false
                and call(inside, "isHoppableTo", outside) ~= true then
            -- A gap with no wall at all (a garage, an open frame) is a way out too, with no door to shut.
            seen[id] = true
            doors[#doors + 1] = {x = x, y = y, z = room.z, ox = ox, oy = oy, gap = true}
        end
    end
    if cell then
        for _, room in ipairs(place.rooms) do
            -- Doors to the street are on the ground floor (a basement has none worth the name).
            if room.z == 0 or (room.z == lowest and lowest > 0) then
                for _, rect in ipairs(room.rects) do
                    for x = rect.x, rect.x2 - 1 do
                        look(room, x, rect.y, x, rect.y - 1)
                        look(room, x, rect.y2 - 1, x, rect.y2)
                    end
                    for y = rect.y, rect.y2 - 1 do
                        look(room, rect.x, y, rect.x - 1, y)
                        look(room, rect.x2 - 1, y, rect.x2, y)
                    end
                end
            end
        end
    end
    place.doors = doors
    return doors
end

-- The doors in a room's walls that can be shut, to another room (interior) or to the outside: each is {x, y, z, ox, oy,
-- interior}, the room's tile beside it and the tile on the other side. A sealed or barricaded door is no door here.
function Places.roomDoors(room)
    local doors, seen = {}, {}
    local cell = getCell()
    if not cell then return doors end
    local function look(x, y, ox, oy)
        local inside, other = cell:getGridSquare(x, y, room.z), cell:getGridSquare(ox, oy, room.z)
        if not inside or not other or roomOf(other) == room.def then return end
        local id = x .. ":" .. y .. ":" .. ox .. ":" .. oy
        if not seen[id] and call(inside, "isDoorTo", other) == true and not sealed(inside, other, roomOf(other) ~= nil) then
            seen[id] = true
            doors[#doors + 1] = {x = x, y = y, z = room.z, ox = ox, oy = oy, interior = roomOf(other) ~= nil}
        end
    end
    for _, rect in ipairs(room.rects) do
        for x = rect.x, rect.x2 - 1 do look(x, rect.y, x, rect.y - 1); look(x, rect.y2 - 1, x, rect.y2) end
        for y = rect.y, rect.y2 - 1 do look(rect.x, y, rect.x - 1, y); look(rect.x2 - 1, y, rect.x2, y) end
    end
    return doors
end

local function roomRectDistance(room, x, y)
    local best
    for _, rect in ipairs(room.rects) do
        local dx, dy = math.max(rect.x - x, 0, x - rect.x2 + 1), math.max(rect.y - y, 0, y - rect.y2 + 1)
        local value = dx * dx + dy * dy
        if not best or value < best then best = value end
    end
    return best and math.sqrt(best) or nil
end

-- The nearest of the place's doors to a point, and how far it is.
function Places.nearestDoor(place, x, y)
    local best, away
    for _, door in ipairs(Places.doors(place)) do
        local d = math.sqrt((door.x - x) ^ 2 + (door.y - y) ^ 2)
        if not away or d < away then best, away = door, d end
    end
    return best, away
end

-- Other places within `distance` tiles of the points {ox, oy} (a place's doors, or where the survivor
-- stands): the rest of a joined record that the walk through doors does not connect (two shops that only
-- open to the street), and other buildings. Each is scoped by the same settings, entered by the
-- ground-floor room nearest to the points. Nearest first, at most `limit` when one is given. `home` is the place not to
-- return. Settings carry over: floors up and down, whole building or floor.
-- Whether the survivor could come in by this door from outside right now: read from the door itself (not from the record
-- of the place, which can be a few seconds old): not locked, or locked and its key carried (canEnter({keyId})).
function Places.openFromOutside(door, canEnter)
    local cell = getCell and getCell()
    local inside = cell and cell:getGridSquare(door.x, door.y, door.z)
    local outside = inside and cell:getGridSquare(door.ox, door.oy, door.z)
    local object = inside and outside and call(inside, "getDoorTo", outside)
    if not object then return not door.locked or (canEnter ~= nil and canEnter(door)) end
    if call(object, "isLocked") ~= true and call(object, "isLockedByKey") ~= true then return true end
    return canEnter ~= nil and canEnter({keyId = num(call(object, "getKeyId"))}) == true
end

function Places.around(points, home, distance, settings, limit, canEnter)
    if not points or #points == 0 or not distance or distance <= 0 then return {} end
    settings = settings or Places.settings()
    local grid = getWorld and call(getWorld(), "getMetaGrid")
    local cell = getCell()
    if not grid or not cell then return {} end
    local graphs, seenGraph, list = {}, {}, {}
    local function use(graph)
        if graph and not seenGraph[graph] then seenGraph[graph] = true; graphs[#graphs + 1] = graph end
    end
    if home then use(home.graph) end
    local minX, minY, maxX, maxY
    for _, point in ipairs(points) do
        minX, minY = math.min(minX or point.ox, point.ox), math.min(minY or point.oy, point.oy)
        maxX, maxY = math.max(maxX or point.ox, point.ox), math.max(maxY or point.oy, point.oy)
    end
    local near = ArrayList and ArrayList.new and ArrayList.new()
    if near then
        near:clear()
        call(grid, "getBuildingsIntersecting", minX - distance, minY - distance,
            maxX - minX + 2 * distance + 1, maxY - minY + 2 * distance + 1, near)
        for index = 0, math.min(near:size(), MAX_RECORDS) - 1 do
            local record = near:get(index)
            if record and not (home and home.graph.records[record]) then
                local graph = fresh(record)
                if not graph then
                    local ok, built = pcall(graphOf, grid, record)
                    if ok then keep(built); graph = built end
                end
                use(graph)
            end
        end
    end
    local seenPlace = {}
    if home then seenPlace[home.key] = true end
    for _, graph in ipairs(graphs) do
        local roots = {}
        for _, room in ipairs(graph.rooms) do
            local root = graph.find(room.index)
            if not roots[root] then roots[root] = room end
        end
        for root, first in pairs(roots) do
            if not (home and graph == home.graph and root == home.root) then
                local other = placeOf(graph, first)
                if not seenPlace[other.key] then
                    -- Reached by a usable way in: the place's own door (or gap) nearest the points, within the distance,
                    -- and the room it opens into. A wall that happens to be near is no entrance.
                    local entrance, away, entranceDoor
                    for _, door in ipairs(Places.doors(other)) do
                      if Places.openFromOutside(door, canEnter) then
                        for _, point in ipairs(points) do
                            local d = math.sqrt((door.ox - point.ox) ^ 2 + (door.oy - point.oy) ^ 2)
                            if d <= distance and (not away or d < away) then
                                for _, room in ipairs(other.rooms) do
                                    if room.z == door.z and contains(room, door.x, door.y) then entrance, away, entranceDoor = room, d, door end
                                end
                            end
                        end
                      end
                    end
                    if entrance then
                        seenPlace[other.key] = true
                        list[#list + 1] = {scope = Places.scopeOf(other, entrance, settings), distance = away, entrance = entrance, door = entranceDoor}
                    end
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.distance ~= b.distance then return a.distance < b.distance end
        return a.scope.key < b.scope.key
    end)
    while limit and #list > limit do table.remove(list) end
    return list
end

-- The other places within `distance` of a scope's place's doors.
function Places.neighbours(scope, distance, settings, limit, canEnter)
    local place = scope and scope.place
    if not place then return {} end
    local points = {}
    for _, door in ipairs(Places.doors(place)) do points[#points + 1] = {ox = door.ox, oy = door.oy} end
    return Places.around(points, place, distance, settings, limit, canEnter)
end

-- Whether a square lies in the scope's rooms (so the walk to it stays inside the place).
function Places.contains(scope, square)
    if not scope or not square then return false end
    local def = call(call(square, "getRoom"), "getRoomDef")
    return def ~= nil and scope.byDef[def] ~= nil
end

-- Calls visit(x, y, z, room) for each tile of the scope's rooms on the floors in `floors` (a set),
-- up to budget tiles. Returns how many it gave and whether it stopped for the budget.
-- from ({x, y, z}), when given, puts the nearest rooms first (the floor penalty applies), so a
-- building too big for the budget is read from where the survivor is outward.
function Places.eachTile(scope, floors, budget, visit, from)
    local rooms = {}
    for _, room in ipairs(scope.rooms) do
        if floors[room.z] then rooms[#rooms + 1] = room end
    end
    if from then
        local away = {}
        for _, room in ipairs(rooms) do
            local best
            for _, rect in ipairs(room.rects) do
                local dx = math.max(rect.x - from.x, 0, from.x - rect.x2 + 1)
                local dy = math.max(rect.y - from.y, 0, from.y - rect.y2 + 1)
                local value = dx * dx + dy * dy
                if not best or value < best then best = value end
            end
            away[room] = math.sqrt(best or 0) + math.abs(room.z - from.z) * FLOOR_TILES
        end
        table.sort(rooms, function(p, q)
            if away[p] ~= away[q] then return away[p] < away[q] end
            return p.id < q.id
        end)
    end
    -- Also returns the rooms read in full: a room the budget stopped in is not one of them.
    local count, done = 0, {}
    for _, room in ipairs(rooms) do
        for _, rect in ipairs(room.rects) do
            for y = rect.y, rect.y2 - 1 do
                for x = rect.x, rect.x2 - 1 do
                    count = count + 1
                    if count > budget then return count - 1, true, done end
                    visit(x, y, room.z, room)
                end
            end
        end
        done[room.id] = true
    end
    return count, false, done
end

-- ---------------------------------------------------------------- exploration

-- The pieces of the scope's rooms that still have to be looked at, 8x8 at most each.
function Places.sections(scope)
    if scope.sections then return scope.sections end
    local list = {}
    for _, room in ipairs(scope.rooms) do
        for _, rect in ipairs(room.rects) do
            for y = rect.y, rect.y2 - 1, SECTION_SIZE do
                for x = rect.x, rect.x2 - 1, SECTION_SIZE do
                    list[#list + 1] = {id = room.id .. ":" .. x .. ":" .. y, room = room, z = room.z, x1 = x, y1 = y,
                        x2 = math.min(x + SECTION_SIZE, rect.x2), y2 = math.min(y + SECTION_SIZE, rect.y2)}
                end
            end
        end
    end
    scope.sections = list
    return list
end

-- The walk of one place: which sections have been looked at, and why a room was not reached.
-- Kept with the survivor's scout memory (never saved): a place walked end to end is not walked
-- again for half an hour, and stairs, doors and sections found closed stay recorded.
function Places.progress(memory, scope)
    if type(memory) ~= "table" then return {visited = {}, failed = {}, hops = {}, tiles = {}, arrivals = {}, legs = 0, at = now()} end
    memory.explored = memory.explored or {}
    local record, stamp = memory.explored[scope.key], now()
    if not record or stamp < record.at or stamp - record.at >= EXPLORE_TTL_MS then
        record = {visited = {}, failed = {}, hops = {}, tiles = {}, arrivals = {}, legs = 0, at = stamp}
        memory.explored[scope.key] = record
    end
    return record
end

-- Whether the section's ground is loaded, and the loaded tile nearest its middle that a
-- survivor could stand on. Open air above ground does not count either way.
local function look(cell, section, permitted)
    local cx, cy = (section.x1 + section.x2 - 1) / 2, (section.y1 + section.y2 - 1) / 2
    local unloaded, best, score = 0, nil, nil
    for y = section.y1, section.y2 - 1 do
        for x = section.x1, section.x2 - 1 do
            local square = cell:getGridSquare(x, y, section.z)
            if not square then
                if unseen(cell, x, y, section.z) then unloaded = unloaded + 1 end
            elseif call(square, "isFree", false) ~= false and (not permitted or permitted(square)) then
                local value = (x - cx) ^ 2 + (y - cy) ^ 2
                if not score or value < score then best, score = square, value end
            end
        end
    end
    return unloaded, best
end

local function apart(section, x, y, z)
    local dx = math.max(section.x1 - x, 0, x - section.x2 + 1)
    local dy = math.max(section.y1 - y, 0, y - section.y2 + 1)
    return math.sqrt(dx * dx + dy * dy) + math.abs(section.z - z) * FLOOR_TILES
end

-- Up to 16 loaded tiles of the place's own rooms nearer to the point, on its floor (one floor per
-- hop) or the survivor's, so a corridor that first leads away still gets there. The world is
-- loaded in chunks; this is how ground that is not yet loaded is reached.
local function frontier(cell, scope, point, here, seen, permitted)
    local hx, hy, hz = here:getX(), here:getY(), here:getZ()
    local z = point.z
    if math.abs(z - hz) > 1 then z = hz + (z > hz and 1 or -1) end
    local levels = z == hz and {z} or {z, hz}
    local before = (point.x - hx) ^ 2 + (point.y - hy) ^ 2
    local best, bestScore
    for _, level in ipairs(levels) do
        local rects = {}
        for _, room in ipairs(scope.rooms) do
            if room.z == level then
                for _, rect in ipairs(room.rects) do
                    local dx = math.max(rect.x - point.x, 0, point.x - rect.x2 + 1)
                    local dy = math.max(rect.y - point.y, 0, point.y - rect.y2 + 1)
                    rects[#rects + 1] = {rect = rect, away = dx * dx + dy * dy}
                end
            end
        end
        table.sort(rects, function(p, q)
            if p.away ~= q.away then return p.away < q.away end
            if p.rect.y ~= q.rect.y then return p.rect.y < q.rect.y end
            return p.rect.x < q.rect.x
        end)
        local budget = 1500
        for _, entry in ipairs(rects) do
            if budget <= 0 then break end
            local rect = entry.rect
            for y = rect.y, rect.y2 - 1, 3 do
                for x = rect.x, rect.x2 - 1, 3 do
                    budget = budget - 1
                    local remaining = (point.x - x) ^ 2 + (point.y - y) ^ 2
                    local key = x .. ":" .. y .. ":" .. level
                    if not seen[key] and not (level == hz and remaining + 9 >= before) then
                        local square = cell:getGridSquare(x, y, level)
                        if square and call(square, "isFree", false) ~= false and (not permitted or permitted(square)) then
                            local score = remaining + ((x - hx) ^ 2 + (y - hy) ^ 2) * 0.05
                            if not bestScore or score < bestScore then best, bestScore = square, score end
                        end
                    end
                end
            end
        end
        if best then break end
    end
    return best
end

-- Records why a section (and so a room) was not reached. A section is given up on, not retried.
-- Whether the walk's coordinates lie in a room of the place this square is in (any floor), so an
-- origin whose own ground has streamed out is still known to be somewhere in the building.
function Places.holds(square, point)
    local place = Places.at(square)
    if not place or not point then return false end
    for _, room in ipairs(place.rooms) do
        if room.z == point.z and contains(room, point.x, point.y) then return true end
    end
    return false
end

function Places.fail(progress, section, reason)
    progress.visited[section.id] = true
    local room = section.room
    local old = progress.failed[room.id]
    progress.failed[room.id] = {id = room.id, name = room.name, z = room.z, reason = old and old.reason or reason,
        sections = (old and old.sections or 0) + 1}
end

-- The next piece of the walk, nearest first (distance + 12 tiles a floor), or nil when every
-- section has been looked at or given up on. Sections whose ground is all loaded need no walk:
-- the scan has already seen everything in them. A section with unloaded ground is walked to; when
-- none of it is loaded the target is a frontier tile of the place nearer to it, one floor per hop.
-- options.permitted(square) and options.skip(key) say what may not be walked to.
-- Returns {section, square, hop, key} and the number of sections left.
function Places.nextExplore(scope, here, progress, options)
    if not scope or not here then return nil, 0 end
    local cell = getCell()
    local x, y, z = here:getX(), here:getY(), here:getZ()
    options = options or {}
    local order = {}
    for _, section in ipairs(Places.sections(scope)) do
        if not progress.visited[section.id] then
            -- Exact tiles: a section the circle does not touch is not looked at.
            if options.within and not options.within(section) then progress.visited[section.id] = true
            else order[#order + 1] = {section = section, away = apart(section, x, y, z)} end
        end
    end
    table.sort(order, function(p, q)
        if p.away ~= q.away then return p.away < q.away end
        if p.section.z ~= q.section.z then return p.section.z < q.section.z end
        if p.section.y1 ~= q.section.y1 then return p.section.y1 < q.section.y1 end
        if p.section.x1 ~= q.section.x1 then return p.section.x1 < q.section.x1 end
        return p.section.id < q.section.id
    end)
    local left, scans = #order, 0
    for _, entry in ipairs(order) do
        local section = entry.section
        local unloaded, waypoint = look(cell, section, options.permitted)
        local unscanned = options.unscanned and options.unscanned(section)
        if unloaded == 0 and unscanned and options.scan then
            -- Loaded, but past what the scan could read: read it now, a few at a time, and only then
            -- is it looked at.
            if scans >= (options.maxScans or 6) then return nil, left, true end
            scans = scans + 1
            options.scan(section)
            progress.visited[section.id] = true
            left = left - 1
        elseif unloaded == 0 then
            -- Fully loaded: everything in it is already in the scan.
            progress.visited[section.id] = true
            left = left - 1
        else
            local hops = progress.hops[section.id] or 0
            local key = "explore:" .. section.id
            if waypoint then
                if not (options.skip and options.skip(key)) then
                    return {section = section, square = waypoint, hop = false, key = key, unscanned = unscanned}, left
                end
                Places.fail(progress, section, "no route found to it")
                left = left - 1
            elseif hops >= MAX_HOPS then
                Places.fail(progress, section, "its ground never loaded after " .. hops .. " walks toward it")
                left = left - 1
            else
                local point = {x = (section.x1 + section.x2 - 1) / 2, y = (section.y1 + section.y2 - 1) / 2, z = section.z}
                -- A tile already walked to, or refused, is not chosen again: the next best is.
                local square, hopKey, refused
                for _ = 1, 4 do
                    square = frontier(cell, scope, point, here, progress.tiles, options.permitted)
                    if not square then break end
                    hopKey = "explore:" .. section.id .. ":" .. square:getX() .. ":" .. square:getY() .. ":" .. square:getZ()
                    if not (options.skip and options.skip(hopKey)) then
                        return {section = section, square = square, hop = true, key = hopKey}, left
                    end
                    progress.tiles[square:getX() .. ":" .. square:getY() .. ":" .. square:getZ()] = true
                    refused = true
                end
                Places.fail(progress, section, refused and "no route found toward it" or "no loaded ground of the place leads toward it")
                left = left - 1
            end
        end
    end
    return nil, 0
end

-- The walk reached a waypoint. A hop's tile is noted so it is not chosen again; the section a
-- waypoint belongs to has been looked at, whatever else is still unloaded in it.
function Places.arrived(progress, target)
    if not target or not target.section then return end
    progress.legs = progress.legs + 1
    if target.hop then
        progress.hops[target.section.id] = (progress.hops[target.section.id] or 0) + 1
        local square = target.square
        if square then progress.tiles[square:getX() .. ":" .. square:getY() .. ":" .. square:getZ()] = true end
    else
        -- A room the scan did not reach is looked at when its ground has loaded and been read; a
        -- second arrival ends the wait for ground that never loads.
        local n = (progress.arrivals[target.section.id] or 0) + 1
        progress.arrivals[target.section.id] = n
        if not target.unscanned or n >= 2 then progress.visited[target.section.id] = true end
    end
end

-- What the walk found, for the Log: how much of the place was looked at and every room that was
-- not reached with its reason (rooms behind a sealed door included).
function Places.summary(scope, progress)
    local sections, visited = #Places.sections(scope), 0
    for _, section in ipairs(Places.sections(scope)) do if progress.visited[section.id] then visited = visited + 1 end end
    local unreached = {}
    for _, record in pairs(progress.failed) do
        unreached[#unreached + 1] = {id = record.id, name = record.name, z = record.z, reason = record.reason}
    end
    for _, record in ipairs(scope.place.walled) do unreached[#unreached + 1] = record end
    table.sort(unreached, function(a, b) return a.id < b.id end)
    return {rooms = #scope.rooms, floors = #scope.floors, sections = sections, visited = visited, legs = progress.legs,
        unreached = unreached}
end

return Places
