-- Places: the rooms, floors and buildings around a character, and how they connect. The game's building records do not
-- always say what a place is: two shops can share one record, and a basement is usually a record of its own. A place is
-- instead what can be walked through from where the character is: rooms joined by doors, openings and stairs, read from the
-- game's own room metadata, walls, doors and stairs. Where the world is not loaded, rooms of one record count as joined, as
-- the game groups them.
--
-- One graph is read per set of building records (a room at a time, so a background reading gives the frame back between
-- rooms: Runtime/Work), and two groupings are kept of it:
--   * the named view, what a player calls this room, this floor and this building. Doors count whether or not they are
--     locked, small unnamed pieces settle into their surroundings and the rooms of a motel are one place:
--     Places.around(character) -> {where, building, floor, room, z, provisional} or nil and why. `where` is "inside",
--     "outside" (in a yard or porch of the building) or "above" (on its roof); each of building, floor and room is
--     {rooms = {RoomDef}, records = {room}, buildings = {[BuildingDef] = true}, floors = {z, ...}, name, area, count}.
--   * the walking view, what a survivor can walk through without breaking in. A locked, barricaded or sealed inside
--     door is a wall (the game lets a survivor inside open a locked door from either side, IsoDoor.canBeOpenFromInside, but
--     opening one is never the mod's call), and so are windows, ladders and sheet ropes. Places.at(square) is the place,
--     Places.scope(square, settings) the rooms to search from it (the building, a floor, a room, with floor limits), and
--     Places.doors, Places.near and Places.eachTile what a search needs of it.
-- Exploring ground that has not loaded yet is shared too: Places.slice and Places.apart cut a place into 8x8 sections and
-- order them, and Places.frontier finds the loaded ground to walk to so that the rest streams in.
--
-- Reading an unloaded square. Where the game has no square it is either not loaded or nothing is built there. A square at
-- ground level (z = 0) that is missing is not loaded. A square at another level is judged by the ground under it: with the
-- ground square there, the chunk is loaded, and a missing basement tile or a missing tile above is earth or open air, not
-- out of sight (IsoChunk.getGridSquare answers null for both, and a chunk loads every level between its minLevel and maxLevel
-- at once). Only with the ground missing too is it unseen. The two former copies disagreed below ground: one called every
-- missing basement tile unseen, so rooms beside a loaded basement wall were guessed joined. This is the one that follows the
-- game.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Log = require "SecondNature/Core/Runtime/Log"
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Sort = require "SecondNature/Core/Lang/Sort"
local Geom = require "SecondNature/Core/Lang/Geom"
local Work = require "SecondNature/Core/Runtime/Work"
local Access = require "SecondNature/Core/World/Access"
local Buildings = require "SecondNature/Core/World/Buildings"

local call = Safe.call
local Places = {}
local MAX_RECORDS, MAX_ROOMS, CACHE_MS, PROVISIONAL_MS, LOOK_DOWN, CLOSE = 24, 4000, 30000, 1500, 32, 40
-- Exploration: a section is 8x8 tiles; a floor counts as 12 tiles of walking.
Places.SECTION_SIZE, Places.FLOOR_TILES = 8, 12
local CELL, empty = 16, {}

-- A whole number within a Java int (as a Lua number), or nil: Java ints can arrive as userdata.
local function integer(value)
    value = Num.of(value)
    if Num.integer(value, Num.INT_MIN, Num.INT_MAX) then return value end
end

-- A missing tile is out of sight only where the ground under it is too (see the header).
local function unseen(cell, x, y, z) return z == 0 or cell:getGridSquare(x, y, 0) == nil end

-- The game's own name for a kind of room, the one it gives the keys to such places.
local names = {}
function Places.typeName(raw)
    if type(raw) ~= "string" or raw == "" then return nil end
    if names[raw] == nil then
        local text = getTextOrNull and getTextOrNull("IGUI_" .. raw .. "Key")
        -- A secret place's keys say only "?": that is no name.
        names[raw] = type(text) == "string" and text:find("%a") and text or false
    end
    return names[raw] or nil
end

-- The room definition of a square (nil outdoors or unloaded), and the square a character stands on.
local function roomOf(square)
    return call(call(square, "getRoom"), "getRoomDef")
end
Places.roomDef = roomOf

function Places.standing(character)
    return call(character, "getCurrentSquare") or call(character, "getSquare")
end

local function rectsOf(def)
    local result, list = {}, call(def, "getRects")
    local minX, minY, maxX, maxY
    for index = 0, (list and Num.of(call(list, "size")) or 0) - 1 do
        local rect = call(list, "get", index)
        local x, y = integer(call(rect, "getX")), integer(call(rect, "getY"))
        local w, h = integer(call(rect, "getW")), integer(call(rect, "getH"))
        -- A rectangle says its far corner as well as its size; either gives the other.
        local x2, y2 = integer(call(rect, "getX2")), integer(call(rect, "getY2"))
        if x and y and not (w and h) and x2 and y2 then w, h = x2 - x, y2 - y end
        if x and y and w and h and w > 0 and h > 0 then
            x2, y2 = x + w, y + h
            result[#result + 1] = {x = x, y = y, x2 = x2, y2 = y2}
            minX, minY = math.min(minX or x, x), math.min(minY or y, y)
            maxX, maxY = math.max(maxX or x2, x2), math.max(maxY or y2, y2)
        end
    end
    return result, minX, minY, maxX, maxY
end

-- The building records that share this one's ground or stand on it, as a basement does.
-- Also returns, for each record whose neighbours were all found, the list of them.
local function stacked(grid, first)
    local found, order, cursor, expanded = {[first] = true}, {first}, 1, {}
    local near = ArrayList and ArrayList.new and ArrayList.new()
    while near and order[cursor] and #order < MAX_RECORDS do
        local def = order[cursor]
        cursor = cursor + 1
        near:clear()
        Buildings.intersecting(grid, (integer(call(def, "getX")) or 0) - 1, (integer(call(def, "getY")) or 0) - 1,
            (integer(call(def, "getW")) or 0) + 2, (integer(call(def, "getH")) or 0) + 2, near)
        local whole, touching = true, {}
        for index = 0, near:size() - 1 do
            local other = near:get(index)
            if other and other ~= def then touching[#touching + 1] = other end
            if other and not found[other] then
                if #order < MAX_RECORDS then found[other] = true; order[#order + 1] = other else whole = false end
            end
        end
        expanded[def] = whole and touching
    end
    return order, expanded
end

-- One room of the game's records as a room record: {def, building, z, name, id, rects, x, y, x2, y2, area}, or nil when its
-- floor is not a whole number.
local function readRoom(native, building, position)
    local z = integer(call(native, "getZ"))
    if not (native and z) then return nil end
    local name = call(native, "getName")
    local id = call(native, "getIDString") or call(native, "getID")
    local rects, x, y, x2, y2 = rectsOf(native)
    return {def = native, building = building, z = z, name = type(name) == "string" and name or "",
        id = tostring(id or ("room:" .. position)), rects = rects, x = x, y = y, x2 = x2, y2 = y2,
        area = integer(call(native, "getArea")) or 0, index = position}
end

-- Reads the rooms of one record into `rooms`, and says in `full` whether all of them fit.
local function collectOne(def, rooms, full)
    local list = call(def, "getRooms")
    local count = list and Num.of(call(list, "size")) or 0
    full[def] = #rooms + count <= MAX_ROOMS
    for index = 0, count - 1 do
        if #rooms >= MAX_ROOMS then break end
        local room = readRoom(call(list, "get", index), def, #rooms + 1)
        if room then rooms[#rooms + 1] = room end
    end
end

-- Room records for RoomDefs a caller holds one by one (a place it made itself), each with its own building record.
function Places.read(defs)
    local rooms = {}
    for _, native in ipairs(defs or {}) do
        local room = readRoom(native, call(native, "getBuilding"), #rooms + 1)
        if room then rooms[#rooms + 1] = room end
    end
    return rooms
end

-- Union-find over room indexes.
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

local function sharesGround(a, b)
    for _, p in ipairs(a.rects) do for _, q in ipairs(b.rects) do if overlaps(p, q) then return true end end end
    return false
end

local function contains(room, x, y)
    for _, rect in ipairs(room.rects) do
        if x >= rect.x and x < rect.x2 and y >= rect.y and y < rect.y2 then return true end
    end
    return false
end

-- A door that is no way through for a survivor already inside: a locked or barricaded door between rooms (a locked way out of
-- the building is still a way out), one its sprite says is forceLocked, a padlocked one and one with a mod lock (mod data
-- CustomLock). A search that planned on opening these would be breaking a lock the survivor was not meant to.
local function sealed(from, to, between)
    local door = Safe.try(Access.door, from, to)
    if not door then return false end
    if call(door, "isBarricaded") == true or call(door, "isLockedByPadlock") == true then return true end
    if between and Access.locked(door) then return true end
    local props = call(door, "getProperties")
    if props and (call(props, "has", "forceLocked") == true or call(props, "Is", "forceLocked") == true) then return true end
    local data = call(door, "getModData")
    if type(data) == "table" and data.CustomLock then return true end
    return false
end

-- What lies between two rooms on one floor, along their shared edges: the shared length, whether one can walk through (a
-- door that opens, or no wall), whether it is open (no wall at all), whether some of it is out of sight, and whether the
-- only doors are sealed.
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

-- Where a flight of stairs arrives on the floor above: the tile beyond its top. North stairs climb toward lower y and west
-- stairs toward lower x. Nil when the game does not say which way they go, and nil with true when part of the flight is out
-- of sight.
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

-- Stairs in a loaded room lead to the room above that holds their landing. Rooms are matched by the rectangles already read:
-- the game's own lookup can answer for the wrong basement level. Only the ground within a flight's length of a room above is
-- looked at, one tile in three (a flight is three tiles in a row). Returns the rooms reached, and whether some of that
-- ground could not be seen.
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
                for _, other in ipairs(cells[cx * 100000 + cy] or empty) do
                    if other.index > after and seen[other.index] ~= query then
                        seen[other.index] = query
                        if other.x <= room.x2 and room.x <= other.x2 and other.y <= room.y2 and room.y <= other.y2 then visit(other) end
                    end
                end
            end
        end
    end
end

-- The state of reading how the rooms connect: the walking groups (`find`, `join`: walkable doors, openings and stairs) and
-- the named groups (`named`, `joinNamed`: the same, and sealed doors too), the open and neighbour tables, the rooms whose
-- joins were assumed rather than seen, and the pairs a sealed door keeps apart. One room is read per step (connectFrom,
-- connectUp).
local function connectState(rooms, cell)
    local find, join = sets(#rooms)
    local named, joinNamed = sets(#rooms)
    local s = {rooms = rooms, cell = cell, find = find, named = named, assumed = {}, byZ = {}, near = {}, open = {},
        neighbours = {}, walled = {}}
    function s.join(a, b) join(a, b); joinNamed(a, b) end
    s.joinNamed = joinNamed
    for _, room in ipairs(rooms) do
        s.byZ[room.z] = s.byZ[room.z] or {}
        table.insert(s.byZ[room.z], room)
        s.open[room], s.neighbours[room] = {}, {}
    end
    for z, list in pairs(s.byZ) do s.near[z] = index(list) end
    return s
end

-- The joins on the room's own floor.
local function connectFrom(s, a)
    if not a.x then return end
    local join, joinNamed, cell, open, neighbours, assumed = s.join, s.joinNamed, s.cell, s.open, s.neighbours, s.assumed
    s.near[a.z](a, a.index, function(b)
        local length, walked, wide, unknown, blocked = between(cell, a, b)
        if length == 0 then return end
        -- Only rooms of one record settle into each other across a floor.
        if a.building == b.building then neighbours[a][b], neighbours[b][a] = length, length end
        -- Out of sight, one record's rooms count as joined, as the game groups them.
        if walked or unknown and a.building == b.building then join(a.index, b.index)
        -- A room behind a locked door is still part of the building; it is not on the way through it.
        elseif blocked then joinNamed(a.index, b.index) end
        if blocked and not walked then s.walled[#s.walled + 1] = {a, b} end
        if unknown and not walked then assumed[#assumed + 1], assumed[#assumed + 2] = a, b end
        if wide then open[a][b], open[b][a] = true, true end
    end)
end

-- Floors are joined by stairs, or, out of sight, by sharing ground.
local function connectUp(s, room)
    if not (s.byZ[room.z + 1] and room.x) then return end
    local find, join, neighbours = s.find, s.join, s.neighbours
    local nearby, partners, apart = {}, {}, false
    s.near[room.z + 1](room, 0, function(other)
        nearby[#nearby + 1] = other
        apart = apart or find(room.index) ~= find(other.index)
        if sharesGround(room, other) then
            partners[#partners + 1] = other
            if room.building == other.building then neighbours[room][other], neighbours[other][room] = 1, 1 end
        end
    end)
    -- Stairs can only tell something new about rooms not yet known to be joined.
    if apart then
        local reached, unknown = stairsUp(s.cell, room, nearby)
        for other in pairs(reached) do join(room.index, other.index) end
        if unknown then
            for _, other in ipairs(partners) do join(room.index, other.index) end
            s.assumed[#s.assumed + 1] = room
        end
    end
end

-- A piece of one record without a name of its own, such as a sealed shelf or a garage reached from outside, belongs with the
-- part of that record it touches most. A piece with one, such as the second shop in one record, stays apart. (The named
-- view only: a survivor cannot walk through a wall that a player would call one room.)
local function settle(rooms, find, join, neighbours)
    for _ = 1, 4 do
        local groups, named = {}, {}
        for _, room in ipairs(rooms) do
            local root = find(room.index)
            groups[root] = groups[root] or {}
            table.insert(groups[root], room)
            if Places.typeName(room.name) then named[root] = true end
        end
        local changed = false
        for root, members in pairs(groups) do
            if not named[root] then
                local weight = {}
                for _, room in ipairs(members) do
                    for other, length in pairs(neighbours[room]) do
                        local target = find(other.index)
                        if target ~= root then weight[target] = (weight[target] or 0) + length end
                    end
                end
                local best, most
                for target, length in pairs(weight) do
                    if not most or length > most or length == most and target < best then best, most = target, length end
                end
                if best then join(best, root); changed = true end
            end
        end
        if not changed then return end
    end
end

-- Groups of one record with the same named kinds are one place even when each is reached from outside, as a motel's units or
-- a row of storage units are. A gun store and a garden store in one record stay apart, even when each has an office behind it.
local function kindred(rooms, find, join)
    local kinds, root = {}, {}
    for _, room in ipairs(rooms) do
        root[room] = find(room.index)
        local name = Places.typeName(room.name)
        if name then
            kinds[root[room]] = kinds[root[room]] or {}
            kinds[root[room]][name] = true
        end
    end
    local signature = {}
    for group, kindNames in pairs(kinds) do
        local list = {}
        for name in pairs(kindNames) do list[#list + 1] = name end
        signature[group] = table.concat(Sort.sortBy(list), "|")
    end
    local first = {}
    for _, room in ipairs(rooms) do
        local key = signature[root[room]]
        if key then
            first[room.building] = first[room.building] or {}
            local seen = first[room.building][key]
            if seen then join(seen, room.index) else first[room.building][key] = room.index end
        end
    end
end

-- The game's own list of rooms that name a whole building when a key is found in it, as their place in that list: a hospital
-- room, a motel room, a warehouse.
local big
local function bigRooms()
    if big then return big end
    local list, found = KeyNamer and KeyNamer.bigBuildingRooms, {}
    local count = list and call(list, "size") or 0
    for position = 0, count - 1 do
        local raw = call(list, "get", position)
        if type(raw) == "string" and not found[raw] then found[raw] = position + 1 end
    end
    if count > 0 then big = found end
    return found
end

-- A named place's name. A kind of room names it when most of its named rooms are of that kind and there are three of them or
-- named rooms are a quarter of the place, as in a gun store or a motel; one office in a police station says little. Otherwise
-- a kind on the game's list of rooms that name whole buildings does when it is a third of the named rooms, as wards make a
-- hospital of all its offices, but one stockroom does not make a mall a warehouse. Otherwise see answer().
local function place(rooms)
    local result = {rooms = {}, records = {}, buildings = {}, floors = {}, area = 0, count = #rooms}
    local floors, count, area, whole = {}, {}, {}, nil
    local bigKinds = bigRooms()
    local named = 0
    for _, room in ipairs(rooms) do
        result.rooms[#result.rooms + 1] = room.def
        result.records[#result.records + 1] = room
        result.buildings[room.building] = true
        result.area = result.area + room.area
        if not floors[room.z] then floors[room.z] = true; result.floors[#result.floors + 1] = room.z end
        local name = Places.typeName(room.name)
        if name then
            named = named + 1
            count[name], area[name] = (count[name] or 0) + 1, (area[name] or 0) + room.area
            local rank = bigKinds[room.name]
            if rank then whole = whole or {}; whole[name] = rank end
        end
    end
    Sort.sortBy(result.floors)
    local best
    for name, n in pairs(count) do
        if not best or n > count[best] or n == count[best] and (area[name] > area[best] or area[name] == area[best] and name < best) then
            best = name
        end
    end
    if best and count[best] * 2 > named and (count[best] >= 3 or named * 4 >= #rooms) then result.name = best
    else
        -- The earliest such kind in the game's list that is a real part of the place: a third of its named rooms.
        local rank
        for name, order in pairs(whole or {}) do
            if count[name] * 3 >= named and (not rank or order < rank) then result.name, rank = name, order end
        end
    end
    return result
end

local function nearest(rooms, x, y, z)
    local best, score
    for _, room in ipairs(rooms) do
        for _, rect in ipairs(room.rects) do
            local dx = math.max(rect.x - x, 0, x - rect.x2 + 1)
            local dy = math.max(rect.y - y, 0, y - rect.y2 + 1)
            local value = dx * dx + dy * dy + math.abs(room.z - z) * 100
            if not score or value < score then best, score = room, value end
        end
    end
    return best
end

-- The room the character is in, or the building whose yard or roof they are on. The character's own tile knows its room; the
-- map's lookup can answer for another level of a deep basement.
local function seed(grid, square, x, y, z)
    local own = roomOf(square)
    if own and call(own, "getZ") == z then return own, "inside" end
    local room = Buildings.roomAt(grid, x, y, z)
    if room then return room, "inside" end
    local yard = Buildings.emptyOutsideAt(grid, x, y, z)
    if yard and call(yard, "getBuilding") then return yard, "outside" end
    -- A roof stands on a building; ground over a basement does not.
    for level = z - 1, math.max(0, z - LOOK_DOWN), -1 do
        room = Buildings.roomAt(grid, x, y, level)
        if room then return room, "above" end
    end
end

-- What the game calls the building on this tile when it names a key found there, as raw name and text: a zone such as a
-- police station, a home, or the kind of shop. Nil when it says nothing.
local function gameName(square)
    local namer = square and KeyNamer and KeyNamer.getName
    if not namer then return nil end
    local raw = Safe.try(namer, square)
    local text = Places.typeName(raw)
    if text then return raw, text end
end

-- A loaded tile of a room, for asking the game about it.
local function tileOf(cell, room)
    for _, rect in ipairs(room.rects) do
        for y = rect.y, rect.y2 - 1 do for x = rect.x, rect.x2 - 1 do
            local square = cell:getGridSquare(x, y, room.z)
            if square and square:getRoom() then return square end
        end end
    end
end

-- The record under this tile and where it falls within it, or nil and why.
local function locate(square)
    local x, y, z = call(square, "getX"), call(square, "getY"), call(square, "getZ")
    local grid = Buildings.grid()
    if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" or not grid then return nil, "You are not in the world" end
    local start, where = seed(grid, square, x, y, z)
    local record = start and call(start, "getBuilding")
    if not record then return nil, "Not in or by a building" end
    return record, where, grid, x, y, z, start
end

-- How the rooms of the records stacked with this one connect. This is the costly part, the same wherever in those records the
-- character stands, so it is kept for all of them. It is read a room at a time: `job.step()` does one room's share and returns
-- true once `job.graph` is made, so a background reading can give the frame back between rooms (Runtime/Work) and a caller
-- that needs the answer now runs it to its end.
local function graphJob(grid, record)
    local defs, expanded = stacked(grid, record)
    local rooms, full = {}, {}
    local job = {record = record}
    local phase, at, state = "collect", 1, nil
    local function finish()
        -- Kept for the records read in full, whose neighbours were all read too; the rest are only its edge.
        local byDef, records = {}, {[record] = true}
        for _, room in ipairs(rooms) do byDef[room.def] = room end
        for _, def in ipairs(defs) do
            local whole = expanded[def] and full[def]
            for _, other in ipairs(whole and expanded[def] or {}) do whole = whole and full[other] end
            if whole then records[def] = true end
        end
        local assumed, seen = {}, {}
        for _, room in ipairs(state.assumed) do if not seen[room] then seen[room] = true; assumed[#assumed + 1] = room end end
        settle(rooms, state.named, state.joinNamed, state.neighbours)
        kindred(rooms, state.named, state.joinNamed)
        job.graph = {rooms = rooms, byDef = byDef, records = records, find = state.find, named = state.named, open = state.open,
            assumed = assumed, walled = state.walled, places = {}, truncated = #rooms >= MAX_ROOMS}
    end
    function job.step()
        if phase == "collect" then
            if defs[at] then collectOne(defs[at], rooms, full); at = at + 1; return false end
            state, phase, at = connectState(rooms, getCell()), "floor", 1
        end
        if phase == "floor" then
            if rooms[at] then connectFrom(state, rooms[at]); at = at + 1; return false end
            phase, at = "stairs", 1
        end
        if phase == "stairs" then
            if rooms[at] then connectUp(state, rooms[at]); at = at + 1; return false end
            finish()
            phase = "done"
        end
        return true
    end
    return job
end

local function graphOf(grid, record)
    local job = graphJob(grid, record)
    Work.finish(job.step)
    return job.graph
end

local graphs, answers, warming, settled = {}, {}, {}, {}

-- Whether the graph assumed how rooms near this spot connect; there the world soon loads and can say.
local function guessed(graph, x, y)
    if #graph.assumed == 0 then return false end
    if graph.spotX == x and graph.spotY == y then return graph.near end
    local near = false
    for _, room in ipairs(graph.assumed) do
        if room.x and room.x - CLOSE <= x and x <= room.x2 + CLOSE and room.y - CLOSE <= y and y <= room.y2 + CLOSE then near = true; break end
    end
    graph.spotX, graph.spotY, graph.near = x, y, near
    return near
end

local function fresh(record, stamp, x, y)
    local known = graphs[record]
    local life = known and (x and y and guessed(known.graph, x, y) and PROVISIONAL_MS or CACHE_MS)
    return known and stamp >= known.stamp and stamp - known.stamp < life and known.graph or nil
end

local function keep(graph)
    local stamp = Clock.wallMs()
    for record, known in pairs(graphs) do
        if stamp - known.stamp >= CACHE_MS or stamp < known.stamp then graphs[record] = nil end
    end
    for record in pairs(graph.records) do graphs[record] = {stamp = stamp, graph = graph} end
end

-- The background reading of a character's records, if there is one: {record, key, step, graph}.
local function warmKey(character) return "places" .. tostring(Num.of(call(character, "getPlayerNum"), 0)) end

-- A reading that has ended, for good or not, is no longer waited for.
local function ended(character, job, graph)
    if warming[character] ~= job then return end
    warming[character] = nil
    if graph then keep(graph) end
end

-- The graph of a record now: the one kept, the background reading finished in one go (someone needs the answer now), or one
-- read from scratch. Nil when it could not be read.
local function graphFor(character, grid, record, x, y)
    local graph = fresh(record, Clock.wallMs(), x, y)
    if graph then return graph end
    local job = character and warming[character]
    if job and job.record == record then
        Work.cancel(job.key)
        local finished = Log.guard("core.places.graph", function() Work.finish(job.step); return true end)
        ended(character, job, finished ~= nil and job.graph or nil)
        graph = fresh(record, Clock.wallMs(), x, y)
        if graph then return graph end
    end
    if job then Work.cancel(job.key); warming[character] = nil end
    graph = Log.guard("core.places.graph", graphOf, grid, record)
    if graph then keep(graph) end
    return graph
end

-- ---------------------------------------------------------------- the named view

-- The room, floor and building of one spot, from the graph of its records.
local function answer(graph, here)
    local rooms, find = graph.rooms, graph.named
    local mine = here.where == "inside" and graph.byDef[here.start] or nil
    if not mine then
        local own = {}
        for _, room in ipairs(rooms) do if room.building == here.record then own[#own + 1] = room end end
        mine = nearest(own, here.x, here.y, here.where == "above" and here.z - 1 or here.z)
    end
    if not mine then return nil, "This building has no rooms" end
    local root, inside, floor = find(mine.index), {}, {}
    for _, room in ipairs(rooms) do
        if find(room.index) == root then
            inside[#inside + 1] = room
            if room.z == mine.z then floor[#floor + 1] = room end
        end
    end
    -- One room as the player sees it: the same kind of room with nothing between.
    local seen, queue, cursor = {[mine] = true}, {mine}, 1
    while queue[cursor] do
        for other in pairs(graph.open[queue[cursor]]) do
            if not seen[other] and other.name == mine.name and other.z == mine.z then seen[other] = true; queue[#queue + 1] = other end
        end
        cursor = cursor + 1
    end
    local result = {where = here.where, building = place(inside), floor = place(floor), room = place(queue), z = mine.z,
        provisional = guessed(graph, here.x, here.y)}
    result.room.name = Places.typeName(mine.name)
    if result.building.name then return result end
    -- Otherwise the place takes the name the game gives a key found there: a zone such as a police station or a mall, or a
    -- home. A basement's own record says nothing; the house above it does, the largest record first.
    local cell = getCell()
    local raw, text = gameName(here.where == "inside" and here.square or tileOf(cell, mine))
    if not text then
        local area, first, order = {}, {}, {}
        for _, room in ipairs(inside) do
            if room.building ~= mine.building then
                if not area[room.building] then order[#order + 1] = room.building end
                area[room.building] = (area[room.building] or 0) + room.area
                if not first[room.building] or room.area > first[room.building].area then first[room.building] = room end
            end
        end
        Sort.sortBy(order, function(record) return -area[record] end)
        for _, record in ipairs(order) do
            raw, text = gameName(tileOf(cell, first[record]))
            if text then break end
        end
    end
    -- The game names a key by any room of its record; a shop next door is not this place.
    for _, room in ipairs(rooms) do
        if text and room.name == raw and find(room.index) ~= root and result.building.buildings[room.building] then text = nil end
    end
    result.building.name = text
    return result
end

-- Where the character is. Walking about the same records changes nothing costly, so each room's answer is ready at once while
-- their graph lasts: half a minute, or a moment where it assumed what lay unseen near the character.
function Places.around(character)
    local square = call(character, "getCurrentSquare")
    local record, where, grid, x, y, z, start = locate(square)
    if not record then return nil, where end
    local graph = graphFor(character, grid, record, x, y)
    if not graph then return nil, "This place could not be read" end
    local known = answers[character]
    -- A room's number is a long a Lua number cannot hold exactly, and its text can.
    local id = where == "inside" and (call(start, "getIDString") or call(start, "getID"))
    local key = id and "room:" .. tostring(id) or where .. ":" .. x .. ":" .. y .. ":" .. z
    if known and known.graph == graph and known.key == key then return known.value, known.why end
    local here = {square = square, x = x, y = y, z = z, start = start, where = where, record = record}
    local value, reason = Log.guard("core.places.around", answer, graph, here)
    if value == nil and reason == nil then reason = "This place could not be read" end
    answers[character] = {graph = graph, key = key, value = value, why = reason}
    return value, reason
end

-- Called every tick: the records around the character are read in the background, a share of a frame at a time
-- (Runtime/Work), so that a menu opened there has its answer ready. A character still on the tile where the graph was found
-- ready is asked again only after half a second.
function Places.warm(character)
    local now, square = Clock.wallMs(), character and character:getCurrentSquare()
    local last = settled[character]
    if not warming[character] and last and last.square == square and now - last.at < 500 and now >= last.at then return end
    local record, _, grid, x, y = locate(square)
    if not record or fresh(record, now, x, y) then
        settled[character] = {square = square, at = now}
        return
    end
    settled[character] = nil
    local job = warming[character]
    if job and job.record == record then return end
    if job then Work.cancel(job.key) end
    job = graphJob(grid, record)
    job.key = warmKey(character)
    warming[character] = job
    Work.add(job.key, job.step, function() ended(character, job, job.graph) end, function() ended(character, job) end)
end

-- Whether the square is the one the world has now at its place (a square kept from before an unload is not).
function Places.loaded(square)
    if not square or not getCell then return false end
    return call(getCell(), "getGridSquare", call(square, "getX"), call(square, "getY"), call(square, "getZ")) == square
end

function Places.forget()
    for _, job in pairs(warming) do Work.cancel(job.key) end
    graphs, answers, warming, settled, big = {}, {}, {}, {}, nil
end

-- ------------------------------------------------------------- the walking view

-- The walking place of the graph that a room is in: every room reachable from it without breaking in.
local function placeOf(graph, mine)
    local root = graph.find(mine.index)
    local cached = graph.places[root]
    if cached then return cached end
    local walk = {rooms = {}, byDef = {}, byId = {}, floors = {}, truncated = graph.truncated, walled = {}}
    local floorSeen, first = {}, nil
    for _, room in ipairs(graph.rooms) do
        if graph.find(room.index) == root then
            walk.rooms[#walk.rooms + 1] = room
            walk.byDef[room.def], walk.byId[room.id] = room, room
            if not floorSeen[room.z] then floorSeen[room.z] = true; walk.floors[#walk.floors + 1] = room.z end
            if not first or room.id < first then first = room.id end
        end
    end
    table.sort(walk.floors)
    walk.key = "place:" .. tostring(first)
    walk.graph, walk.root = graph, root
    -- Rooms next to this place that a sealed door keeps out: named, with why, for the report.
    local listed = {}
    for _, pair in ipairs(graph.walled) do
        for side = 1, 2 do
            local inside, outside = pair[side], pair[3 - side]
            if graph.find(inside.index) == root and graph.find(outside.index) ~= root and not listed[outside.id] then
                listed[outside.id] = true
                walk.walled[#walk.walled + 1] = {id = outside.id, name = outside.name, z = outside.z,
                    reason = "behind a locked, barricaded or sealed door"}
            end
        end
    end
    graph.places[root] = walk
    return walk
end

-- The place the square is in: its room's connected rooms. Nil with a reason outdoors or when the game's records say nothing.
-- Also returns the room record of the square.
function Places.at(square)
    if not square then return nil, "no square" end
    local def = roomOf(square)
    if not def then return nil, "outdoors" end
    local record = call(def, "getBuilding")
    if not record then return nil, "no building record" end
    local grid = Buildings.grid()
    if not grid then return nil, "no map" end
    local graph = graphFor(nil, grid, record, call(square, "getX"), call(square, "getY"))
    if not graph then return nil, "could not be read" end
    local mine = graph.byDef[def]
    if not mine then return nil, "room not in the building's records" end
    return placeOf(graph, mine), nil, mine
end

-- Whether both squares are in one place (the whole place, whatever the floor settings): a walk between them stays inside the
-- building, by its own stairs and doors.
function Places.together(a, b)
    local walk = Places.at(a)
    if not walk or not b then return false end
    local def = roomOf(b)
    return def ~= nil and walk.byDef[def] ~= nil
end

-- The rooms to search from this square under the settings, or nil outdoors. Settings: mode "building" (the whole place),
-- "floor" or "room"; `up` and `down` limit the floors or are nil for no limit. The key says which rooms and floors, so a
-- cache never answers for another set.
function Places.scope(square, settings)
    local walk, why, mine = Places.at(square)
    if not walk then return nil, why end
    return Places.scopeOf(walk, mine, settings)
end

-- The same rules for any place, from the room it is entered by (`mine`).
function Places.scopeOf(walk, mine, settings)
    settings = settings or {}
    local mode = settings.mode == "floor" and "floor" or settings.mode == "room" and "room" or "building"
    local up, down = Num.of(settings.up), Num.of(settings.down)
    local memo = mine.id .. "/" .. mode .. "/" .. tostring(up) .. "/" .. tostring(down)
    walk.scopes = walk.scopes or {}
    if walk.scopes[memo] then return walk.scopes[memo] end
    local rooms = {}
    if mode == "room" then
        local seen, queue, cursor = {[mine] = true}, {mine}, 1
        while queue[cursor] do
            for other in pairs(walk.graph.open[queue[cursor]] or {}) do
                if not seen[other] and other.z == mine.z and walk.byDef[other.def] then seen[other] = true; queue[#queue + 1] = other end
            end
            cursor = cursor + 1
        end
        for _, room in ipairs(walk.rooms) do if seen[room] then rooms[#rooms + 1] = room end end
    else
        for _, room in ipairs(walk.rooms) do
            local dz = room.z - mine.z
            if mode == "floor" then
                if dz == 0 then rooms[#rooms + 1] = room end
            elseif not ((up and dz > up) or (down and -dz > down)) then rooms[#rooms + 1] = room end
        end
    end
    local scope = {place = walk, mode = mode, rooms = rooms, byDef = {}, byId = {}, floorSet = {}, floors = {}, home = mine,
        homeZ = mine.z, truncated = walk.truncated}
    for _, room in ipairs(rooms) do
        scope.byDef[room.def], scope.byId[room.id] = room, room
        if not scope.floorSet[room.z] then scope.floorSet[room.z] = true; scope.floors[#scope.floors + 1] = room.z end
    end
    table.sort(scope.floors)
    -- Rooms and floors decide the answer; only a room scope depends on which room one stands in.
    scope.key = walk.key .. "/" .. mode .. "/" .. table.concat(scope.floors, ",") .. (mode == "room" and "/" .. mine.id or "")
    walk.scopes[memo] = scope
    return scope
end

-- Whether a square lies in the scope's rooms (so the walk to it stays inside the place).
function Places.contains(scope, square)
    if not scope or not square then return false end
    local def = roomOf(square)
    return def ~= nil and scope.byDef[def] ~= nil
end

-- Whether the walk's coordinates lie in a room of the place this square is in (any floor), so an origin whose own ground has
-- streamed out is still known to be somewhere in the building.
function Places.holds(square, point)
    local walk = Places.at(square)
    if not walk or not point then return false end
    for _, room in ipairs(walk.rooms) do
        if room.z == point.z and contains(room, point.x, point.y) then return true end
    end
    return false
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

-- The ways out of a place to open ground: a door (or a gap with no wall) between a tile of one of its ground-floor rooms and a
-- loaded outdoor tile, that is no sealed door. Each is {x, y, z, ox, oy} (the tile inside and the tile just outside). Read
-- once with the place; a tile that is not loaded is not a door that can be seen yet.
function Places.doors(walk)
    if walk.doors then return walk.doors end
    local doors, seen = {}, {}
    local cell = getCell()
    local lowest
    for _, room in ipairs(walk.rooms) do if not lowest or room.z < lowest then lowest = room.z end end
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
                local object = Safe.try(Access.door, inside, outside)
                local locked = object ~= nil and Access.locked(object)
                doors[#doors + 1] = {x = x, y = y, z = room.z, ox = ox, oy = oy, locked = locked or nil,
                    keyId = locked and Num.of(call(object, "getKeyId")) or nil}
            end
        elseif call(inside, "isWallTo", outside) == false and call(inside, "isWindowTo", outside) == false
                and call(inside, "isHoppableTo", outside) ~= true then
            -- A gap with no wall at all (a garage, an open frame) is a way out too, with no door to shut.
            seen[id] = true
            doors[#doors + 1] = {x = x, y = y, z = room.z, ox = ox, oy = oy, gap = true}
        end
    end
    if cell then
        for _, room in ipairs(walk.rooms) do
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
    walk.doors = doors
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

-- The nearest of the place's doors to a point, and how far it is.
function Places.nearestDoor(walk, x, y)
    local best, away
    for _, door in ipairs(Places.doors(walk)) do
        local d = Geom.dist(x, y, door.x, door.y)
        if not away or d < away then best, away = door, d end
    end
    return best, away
end

-- Whether the survivor could come in by this door from outside right now: read from the door itself (not from the record of
-- the place, which can be a few seconds old): not locked, or locked and its key carried (canEnter({keyId})).
function Places.openFromOutside(door, canEnter)
    local cell = getCell and getCell()
    local inside = cell and cell:getGridSquare(door.x, door.y, door.z)
    local outside = inside and cell:getGridSquare(door.ox, door.oy, door.z)
    local object = inside and outside and Safe.try(Access.door, inside, outside)
    if not object then return not door.locked or (canEnter ~= nil and canEnter(door)) end
    if not Access.locked(object) then return true end
    return canEnter ~= nil and canEnter({keyId = Num.of(call(object, "getKeyId"))}) == true
end

-- Other places within `distance` tiles of the points {ox, oy} (a place's doors, or where the survivor stands): the rest of a
-- joined record that the walk through doors does not connect (two shops that only open to the street), and other buildings.
-- Each is scoped by the same settings, entered by the ground-floor room nearest to the points. Nearest first, at most `limit`
-- when one is given. `home` is the place not to return. Returns {scope, distance, entrance, door}.
function Places.near(points, home, distance, settings, limit, canEnter)
    if not points or #points == 0 or not distance or distance <= 0 then return {} end
    local grid = Buildings.grid()
    local cell = getCell()
    if not grid or not cell then return {} end
    local found, seenGraph, list = {}, {}, {}
    local function use(graph)
        if graph and not seenGraph[graph] then seenGraph[graph] = true; found[#found + 1] = graph end
    end
    if home then use(home.graph) end
    local minX, minY, maxX, maxY
    for _, point in ipairs(points) do
        minX, minY = math.min(minX or point.ox, point.ox), math.min(minY or point.oy, point.oy)
        maxX, maxY = math.max(maxX or point.ox, point.ox), math.max(maxY or point.oy, point.oy)
    end
    local nearby = ArrayList and ArrayList.new and ArrayList.new()
    if nearby then
        nearby:clear()
        Buildings.intersecting(grid, minX - distance, minY - distance,
            maxX - minX + 2 * distance + 1, maxY - minY + 2 * distance + 1, nearby)
        for position = 0, math.min(nearby:size(), MAX_RECORDS) - 1 do
            local record = nearby:get(position)
            if record and not (home and home.graph.records[record]) then use(graphFor(nil, grid, record)) end
        end
    end
    local seenPlace = {}
    if home then seenPlace[home.key] = true end
    for _, graph in ipairs(found) do
        local roots = {}
        for _, room in ipairs(graph.rooms) do
            local root = graph.find(room.index)
            if not roots[root] then roots[root] = room end
        end
        for root, first in pairs(roots) do
            if not (home and graph == home.graph and root == home.root) then
                local other = placeOf(graph, first)
                if not seenPlace[other.key] then
                    -- Reached by a usable way in: the place's own door (or gap) nearest the points, within the distance, and
                    -- the room it opens into. A wall that happens to be near is no entrance.
                    local entrance, away, entranceDoor
                    for _, door in ipairs(Places.doors(other)) do
                        if Places.openFromOutside(door, canEnter) then
                            for _, point in ipairs(points) do
                                local d = Geom.dist(point.ox, point.oy, door.ox, door.oy)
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
    local walk = scope and scope.place
    if not walk then return {} end
    local points = {}
    for _, door in ipairs(Places.doors(walk)) do points[#points + 1] = {ox = door.ox, oy = door.oy} end
    return Places.near(points, walk, distance, settings, limit, canEnter)
end

-- The tiles of the scope's rooms on the floors in `floors` (a set), one at a time: calling the first result gives x, y, z and the room of the
-- next tile (nil at the end), a room's tiles from its top left row by row; `done` is the set of rooms passed in full (a room
-- the caller stops in is not one). `from` ({x, y, z}), when given, puts the nearest rooms first (the floor penalty applies),
-- so a building too big for the budget is read from where the survivor is outward. Items/Find walks these under a budget.
function Places.tiles(scope, floors, from)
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
            away[room] = math.sqrt(best or 0) + math.abs(room.z - from.z) * Places.FLOOR_TILES
        end
        table.sort(rooms, function(p, q)
            if away[p] ~= away[q] then return away[p] < away[q] end
            return p.id < q.id
        end)
    end
    local done = {}
    local at, rectAt, room, rect, x, y = 0, 0, nil, nil, nil, nil
    -- The next rect that has a tile, in this room or the rooms after it; a room is done once its last rect is passed.
    local function nextRect()
        while true do
            if room then
                rectAt = rectAt + 1
                local found = room.rects[rectAt]
                if not found then
                    done[room.id] = true
                    room = nil
                elseif found.x < found.x2 and found.y < found.y2 then
                    rect, x, y = found, found.x - 1, found.y
                    return true
                end
            else
                at = at + 1
                room = rooms[at]
                if not room then return false end
                rectAt = 0
            end
        end
    end
    local function tile()
        while true do
            if rect then
                x = x + 1
                if x < rect.x2 then return x, y, room.z, room end
                y = y + 1
                if y < rect.y2 then x = rect.x; return x, y, room.z, room end
                rect = nil
            end
            if not nextRect() then return nil end
        end
    end
    return tile, done
end

-- Calls visit(x, y, z, room) for each tile of Places.tiles, up to budget tiles. Returns how many it gave, whether it stopped
-- for the budget, and the rooms read in full (a room the budget stopped in is not one).
function Places.eachTile(scope, floors, budget, visit, from)
    local tile, done = Places.tiles(scope, floors, from)
    local count = 0
    while true do
        local x, y, z, room = tile()
        if x == nil then return count, false, done end
        if count >= budget then return count, true, done end
        count = count + 1
        visit(x, y, z, room)
    end
end

-- ------------------------------------------------------------------ exploration

-- Calls visit(x1, y1, x2, y2) for each 8x8 piece of the rectangle [x1, x2) x [y1, y2), from its top left.
function Places.slice(x1, y1, x2, y2, visit)
    local size = Places.SECTION_SIZE
    for y = y1, y2 - 1, size do
        for x = x1, x2 - 1, size do visit(x, y, math.min(x + size, x2), math.min(y + size, y2)) end
    end
end

-- The pieces of the scope's rooms that still have to be looked at, 8x8 at most each: {id, room, z, x1, y1, x2, y2}.
function Places.sections(scope)
    if scope.sections then return scope.sections end
    local list = {}
    for _, room in ipairs(scope.rooms) do
        for _, rect in ipairs(room.rects) do
            Places.slice(rect.x, rect.y, rect.x2, rect.y2, function(x1, y1, x2, y2)
                list[#list + 1] = {id = room.id .. ":" .. x1 .. ":" .. y1, room = room, z = room.z, x1 = x1, y1 = y1, x2 = x2, y2 = y2}
            end)
        end
    end
    scope.sections = list
    return list
end

-- How far a section is from a point, in tiles of walking: its distance, and a floor counts for 12.
function Places.apart(section, x, y, z)
    local dx = math.max(section.x1 - x, 0, x - section.x2 + 1)
    local dy = math.max(section.y1 - y, 0, y - section.y2 + 1)
    return Geom.hypot(dx, dy) + math.abs(section.z - z) * Places.FLOOR_TILES
end

-- Where to walk next on the way to ground that has not loaded: up to `limit` (16) loaded tiles of the rooms nearer to the point
-- than `here` is, best first, on the point's floor (one floor per hop) or the walker's, so a corridor that first leads away
-- still gets there. The world loads in chunks; this is how ground that is not yet loaded is reached. `rooms` are room records
-- ({z, rects}); `here` is {x, y, z}; point is {x, y, z}.
--   opts.accept(square, level, room): whether a loaded tile may be walked to (permission, a floor, nothing in the way); a
--     loaded tile it refuses still counts against the budget
--   opts.visited: a set of "x:y:z" keys already walked to or refused
--   opts.limit: how many to give (16); opts.ring: with none found, try a ring of tiles around `here`
--   opts.exact: sample from each rectangle's first tile and count every sample, loaded or not, against the 1500 a level (Autopilot's
--     bound, a few hundred microseconds a call) instead of from its second tile and only the loaded ones against a reach of 20000
function Places.frontier(rooms, point, here, opts)
    opts = opts or {}
    local cell = getCell()
    local limit = opts.limit or 16
    local candidates = {}
    local z = point.z
    if math.abs(z - here.z) > 1 then z = here.z + (z > here.z and 1 or -1) end
    local before = (point.x - here.x) ^ 2 + (point.y - here.y) ^ 2
    local visited = opts.visited or empty
    -- Returns whether the tile was loaded.
    local function consider(x, y, level, room)
        local remaining = (point.x - x) ^ 2 + (point.y - y) ^ 2
        if level == here.z and remaining + 9 >= before or visited[x .. ":" .. y .. ":" .. level] then return false end
        local square = cell:getGridSquare(x, y, level)
        if not square then return false end
        if not opts.accept or opts.accept(square, level, room) then
            local dx, dy = x - here.x, y - here.y
            candidates[#candidates + 1] = {x = x, y = y, z = level, score = remaining + (dx * dx + dy * dy) * 0.05}
        end
        return true
    end
    -- Each rectangle's own grid of every third tile, outward from its point nearest the target, so the nearer ones come first.
    local function outward(first, last, from)
        if not opts.exact then first = first + math.min(1, last - first) end
        from = math.max(first, first + math.floor((from - first) / 3) * 3)
        local values, step = {}, 0
        while from - step >= first or from + step <= last do
            if from + step <= last then values[#values + 1] = from + step end
            if step > 0 and from - step >= first then values[#values + 1] = from - step end
            step = step + 3
        end
        return values
    end
    for _, level in ipairs(z == here.z and {z} or {z, here.z}) do
        local rects = {}
        for _, room in ipairs(rooms or empty) do
            if room.z == level then
                for _, rect in ipairs(room.rects) do
                    local dx = math.max(rect.x - point.x, 0, point.x - rect.x2 + 1)
                    local dy = math.max(rect.y - point.y, 0, point.y - rect.y2 + 1)
                    rects[#rects + 1] = {rect = rect, room = room, away = dx * dx + dy * dy}
                end
            end
        end
        Sort.sortBy(rects, function(value) return value.away, value.rect.y, value.rect.x end)
        -- Unloaded tiles cost little, so only loaded ones count against the budget; the reach is bounded too.
        local budget, reach = 1500, opts.exact and math.huge or 20000
        for _, entry in ipairs(rects) do
            if budget <= 0 or reach <= 0 or #candidates >= limit then break end
            local rect = entry.rect
            local cx = math.max(rect.x, math.min(rect.x2 - 1, point.x))
            local cy = math.max(rect.y, math.min(rect.y2 - 1, point.y))
            local columns = outward(rect.x, rect.x2 - 1, cx)
            for _, y in ipairs(outward(rect.y, rect.y2 - 1, cy)) do
                if budget <= 0 or reach <= 0 then break end
                for _, x in ipairs(columns) do
                    reach = reach - 1
                    if consider(x, y, level, entry.room) or opts.exact then budget = budget - 1 end
                    if budget <= 0 or reach <= 0 then break end
                end
            end
        end
        if #candidates == 0 and opts.ring then
            for dy = -24, 24, 3 do for dx = -24, 24, 3 do consider(here.x + dx, here.y + dy, level) end end
        end
        if #candidates > 0 then break end
    end
    Sort.sortBy(candidates, function(value) return value.score, value.y, value.x end)
    local result = {}
    for position = 1, math.min(limit, #candidates) do
        local value = candidates[position]
        result[position] = {x = value.x, y = value.y, z = value.z}
    end
    return result
end

return Places
