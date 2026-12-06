-- World/Buildings: every building on the map and the rooms inside it, whether loaded or not, and the map's regions.
-- The engine keeps all of this in memory (IsoMetaGrid), so nothing is cached on
-- disk: about 10,000 buildings and 86,000 rooms index in under half a second. A module says what a building is called
-- and how it looks (Map's Kinds does); what is here is what the map's metadata says: where it is, its rooms, which basements
-- lie under it, and which region and loot zone a place is in.
local Counts = require "SecondNature/Core/Lang/Counts"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"
local Work = require "SecondNature/Core/Runtime/Work"
local Safe = require "SecondNature/Core/Lang/Safe"
-- The game's metagrid answers, as the module reads them: the building def at a tile, and the zones at one. A test, or a world with
-- no metagrid, puts its own in `env` and `zonesAt`.
-- The game's metagrid, and what Places reads of its building and room records (a record is a BuildingDef, a room a RoomDef; the
-- index below is made of the same records): every read of them goes through here.
local function grid() return getWorld and Safe.call(getWorld(), "getMetaGrid") or nil end
local function gameBuildingAt(x, y) return Safe.call(grid(), "getBuildingAt", x, y) end
local function gameZonesAt(x, y) return Safe.call(grid(), "getZonesAt", math.floor(x), math.floor(y), 0) end
local World = { env = { buildingAt = gameBuildingAt }, zonesAt = gameZonesAt, ready = false, buildings = {}, byRoom = {}, rooms = {}, frequency = {}, count = 0, byId = {}, under = {}, basements = 0, waiting = {} }

-- The rooms of a building as the count of each kind. Kept as one string ("|bedroom=2|kitchen=1|", Counts.packCounts) where it can be:
-- a table of them was a table and a field each in the game, about a quarter of what a building cost.
-- A table stays where a name or count cannot be kept in one, so a building may hold either; these three read both.
-- World.roomsOf is a table for the question that needs the whole, to be thrown away and not changed.
function World.roomsOf(b)
    local rooms = b.rooms
    if type(rooms) == "table" then return rooms end
    return Counts.unpackCounts(rooms)
end
-- How many rooms of a kind (0 if none), without making a table.
function World.roomCount(b, name)
    local rooms = b.rooms
    if type(rooms) == "table" then return rooms[name] or 0 end
    return Counts.packedCount(rooms, name)
end
-- How many rooms in all.
function World.roomTotal(b)
    local rooms, n = b.rooms, 0
    if type(rooms) == "table" then
        for _, c in pairs(rooms) do n = n + c end
    else
        for c in string.gmatch(rooms, "=(%d+)") do n = n + tonumber(c) end
    end
    return n
end

-- A building's middle is worked out from its box where it is asked for, not kept in two fields of each of 10,000 buildings (225 bytes each in the game).
local BUILDING = { __index = function(b, k)
    if k == "cx" then return (b.x + b.x2) / 2 elseif k == "cy" then return (b.y + b.y2) / 2 end
    return nil
end }

local function boxOf(def) return tostring(def:getX()) .. "," .. tostring(def:getY()) .. "," .. tostring(def:getX2()) .. "," .. tostring(def:getY2()) end
local function levelOf(def)
    local rooms = def:getRooms()
    local first = rooms and rooms:size() > 0 and rooms:get(0)
    return first and first:getZ() or 0
end
function World.reset()
    World.ready, World.buildings, World.byRoom, World.rooms, World.frequency, World.count, World.byId = false, {}, {}, {}, {}, 0, {}
    World.under, World.basements, World.shared, World.cells = {}, 0, {}, {}
    World.linked, World.making, World.waiting = nil, nil, {}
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
            World.ready, World.linked = true, nil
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
                x = x, y = y, x2 = x2, y2 = y2, rooms = Counts.packCounts(rooms) or rooms }
            setmetatable(b, BUILDING)
            -- BuildingDef.isBasement() in 42.22.2 is "the first room is below ground" (javap -c). A
            -- basement is a building of its own (Basements.createBasementBuildingDefs), put
            -- under another one; nothing in the def says which.
            -- Kept only for a basement, which names its box by it below.
            local firstZ = defs:get(0):getZ()
            if firstZ < 0 then
                b.basement, b.firstZ = true, firstZ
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
                base.id = box .. ":b" .. tostring(base.firstZ)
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
        -- Twenty buildings a step, fewer once the step has had its time (Work.slice; a basement is five calls into the game).
        local over = Work.slice(2)
        for _ = 1, 20 do
            local b = buildings[i]
            if not b then
                -- Aside until now: the buildings and World.under change together, at the end.
                for _, link in ipairs(overs) do link[1].over = link[2] end
                World.under = under
                World.linked = true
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
            if over() then return false end
        end
        return false
    end
end

function World.grid() return grid() end
-- The records of buildings that intersect a box, put in `into` (a Java list the caller made).
function World.intersecting(g, x, y, w, h, into) return Safe.call(g, "getBuildingsIntersecting", x, y, w, h, into) end
-- The room record at a tile, and the empty outside of a building at one (a yard).
function World.roomAt(g, x, y, z) return Safe.call(g, "getRoomAt", x, y, z) end
function World.emptyOutsideAt(g, x, y, z) return Safe.call(g, "getEmptyOutsideAt", x, y, z) end

-- The index and the links read from the game's own metagrid, for a module that has no list of its own to hand over: the steps for
-- Runtime/Work (nil when the game has no metagrid yet).
function World.gameBuilder()
    local list = Safe.call(grid(), "getBuildings")
    return list and World.builder(list) or nil
end
function World.gameLinker()
    return World.linker(function(x, y)
        return Safe.call(grid(), "getBuildingAt", x, y, 0)
    end)
end

-- Makes the index when nobody has: the buildings, then which basement lies under which, in the background (Runtime/Work), and
-- calls `done` when it is ready. Whether it is ready now is the answer. Asked while it is being made, it only waits.
function World.ensure(done)
    if World.ready and World.linked then
        if done then done() end
        return true
    end
    if done then World.waiting[#World.waiting + 1] = done end
    if World.making then return false end
    local build = World.gameBuilder()
    if not build then return false end
    World.making = true
    local function finish()
        World.making = nil
        local waiting = World.waiting
        World.waiting = {}
        for _, callback in ipairs(waiting) do callback() end
    end
    Work.add("buildings", build, function()
        Work.add("basements", World.gameLinker(), finish, finish)
    end, finish)
    return false
end

-- No verified Lua getter for the source directory on BuildingDef, IsoMetaCell or
-- LotHeader in 42.22.2 (javap). A point or a region cannot establish map ownership.
-- An adapter may supply mapSource only when an engine API gives that identity.
function World.mapAt(x, y)
    local name = World.mapSource and World.mapSource(x, y)
    return type(name) == "string" and name ~= "" and string.lower(name) or nil
end

function World.mapOf(b) return World.mapAt(b.cx, b.cy) end

-- The map's own region at a point: the game's metagrid zones of type "Region" (Muldraugh,
-- West Point, ...), which the map files register. `World.zonesAt(x, y)` is set by Game
-- (getWorld():getMetaGrid():getZonesAt) so this stays plain Lua. Returns the name the map
-- itself shows (its MapLabel text) in lower case, or the zone's own name where it has no
-- label; nil where the game gives none: no region is unknown, not "outside every region".
-- As the game reads a square's region (IsoGridSquare.getSquareRegion, 42.22.2, javap -c): the
-- first zone of type Region at (x, y, 0) is the region, whatever its name; a Region zone with
-- no name is a region with no name (nil here), not a reason to look at the next one.
function World.regionAt(x, y)
    if not World.zonesAt or not x or not y then return nil end
    local zones = World.zonesAt(x, y)
    if not zones then return nil end
    for i = 0, zones:size() - 1 do
        local zone = zones:get(i)
        if zone:getType() == "Region" then
            local raw = zone:getName()
            if not raw or raw == "" then return nil end
            local label = getTextOrNull and getTextOrNull("MapLabel_" .. raw)
            return string.lower(label or raw)
        end
    end
    return nil
end

-- The zones of type Region on the map, for where the game's diminishing loot takes RuralLooted
-- in (Loot.namelessPercent): only under a Region zone whose name is null. A square with no
-- Region zone has the region "General" (IsoGridSquare.getSquareRegion), so there it does not.
-- Read once from the metagrid's list of every zone (IsoMetaGrid.getZones), a few hundred a
-- step, into flat lists: World.regions = { n, x, y, w, h (ints, a zone covering x .. x + w - 1
-- as Zone.contains does), named (false where the name is null), rect (false for a polygon,
-- whose box is all that is kept), nameless = the indices of those with no name, near[k] = the
-- named ones whose box meets that of nameless zone k, cells = the nameless ones by cell of
-- REGION_CELL tiles, generation }. Only zones on z 0: the game asks for the region at
-- (x, y, 0), and Zone.contains wants the zone's own z. No Region zone at all is taken as the
-- zones not known on this client (a multiplayer client may have none; the 42.22.2 maps have
-- 168, all named), and World.regions is then nil. The list is the game's, and the game adds
-- to it in play (javap -c: ZoneGenerator.genForaging and IsoGridSquare.removeGrass call
-- registerZone, and so does RegisterZonePacket on a client) and takes from it (removeZone,
-- removeZonesForLotDirectory): if its size changes while it is read, the read starts again
-- (World.regionRestarts counts it), at most REGION_RESTARTS times a read. After that it reads
-- on, never past the list's size then, and what it gives is `partial`: a zone may have been
-- missed, so it never says there is none (World.lootZoneOf).
World.regions = nil
World.regionsGeneration = 0
World.regionRestarts = 0
World.REGION_RESTARTS = 3
World.REGION_ZONES_A_STEP = 200
-- Box comparisons, or cells filled, in one step of pairing and of the grid.
World.REGION_PAIRS_A_STEP = 400
World.REGION_CELL = 256

local function boxesMeet(R, a, c)
    return R.x[a] < R.x[c] + R.w[c] and R.x[c] < R.x[a] + R.w[a] and R.y[a] < R.y[c] + R.h[c] and R.y[c] < R.y[a] + R.h[a]
end

local function cellKey(cx, cy) return cx * 100000 + cy end

function World.regionsBuilder(zones)
    local R, size, i, phase, p, c, gx, gy
    local restarts = 0
    local function start(total)
        R = { n = 0, x = {}, y = {}, w = {}, h = {}, named = {}, rect = {}, nameless = {}, near = {}, cells = {} }
        size, i, phase, p, c, gx, gy = total, 0, "scan", 1, 1, nil, nil
    end
    start(zones and zones:size() or 0)
    local CELL = World.REGION_CELL
    return function()
        local total = zones and zones:size() or 0
        if total ~= size then
            if restarts < World.REGION_RESTARTS then
                restarts = restarts + 1
                World.regionRestarts = World.regionRestarts + 1
                start(total)
                return false
            end
            -- It keeps changing: read on, and say what this is.
            size, R.partial, R.restarts = total, true, restarts
        end
        if phase == "scan" then
            local stop = math.min(i + World.REGION_ZONES_A_STEP, total)
            while i < stop do
                local zone = zones:get(i)
                i = i + 1
                if zone and zone:getType() == "Region" and zone:getZ() == 0 then
                    local n = R.n + 1
                    R.n = n
                    R.x[n], R.y[n], R.w[n], R.h[n] = zone:getX(), zone:getY(), zone:getWidth(), zone:getHeight()
                    R.named[n] = zone:getName() ~= nil
                    R.rect[n] = zone:isRectangle() == true
                    if not R.named[n] then R.nameless[#R.nameless + 1] = n end
                end
            end
            if i >= total then phase = "pair" end
            return false
        end
        local budget = World.REGION_PAIRS_A_STEP
        -- For each nameless zone, the named ones that reach into it.
        while phase == "pair" and budget > 0 do
            local k = R.nameless[p]
            if not k then phase, p = "grid", 1 break end
            local list = R.near[k]
            if not list then list = {} R.near[k] = list end
            while c <= R.n and budget > 0 do
                if R.named[c] and boxesMeet(R, k, c) then list[#list + 1] = c end
                c, budget = c + 1, budget - 1
            end
            if c > R.n then p, c = p + 1, 1 end
        end
        -- Then each nameless zone in the cells its box covers.
        while phase == "grid" and budget > 0 do
            local k = R.nameless[p]
            if not k then phase = "done" break end
            local x1, y1 = math.floor(R.x[k] / CELL), math.floor(R.y[k] / CELL)
            local x2, y2 = math.floor((R.x[k] + R.w[k] - 1) / CELL), math.floor((R.y[k] + R.h[k] - 1) / CELL)
            if not gx then gx, gy = x1, y1 end
            while budget > 0 and gy <= y2 do
                local key = cellKey(gx, gy)
                local list = R.cells[key]
                if not list then list = {} R.cells[key] = list end
                list[#list + 1] = k
                budget = budget - 1
                gx = gx + 1
                if gx > x2 then gx, gy = x1, gy + 1 end
            end
            if gy > y2 then p, gx, gy = p + 1, nil, nil end
        end
        if phase ~= "done" then return false end
        if R.n > 0 then
            World.regionsGeneration = World.regionsGeneration + 1
            R.generation = World.regionsGeneration
            World.regions = R
        else World.regions = nil end
        return true
    end
end

local function touches(R, k, b)
    return b.x < R.x[k] + R.w[k] and R.x[k] < b.x2 and b.y < R.y[k] + R.h[k] and R.y[k] < b.y2
end

-- Whether the game takes RuralLooted into diminishing loot in a building (its box, x .. x2 - 1):
--   "regional"  no square of it is under a Region zone with no name: it does not
--   "nameless"  all of it lies in a rectangular Region zone with no name and no named Region
--               zone reaches it: it does, on every square
--   "partly"    it may on some squares or all, and which is not known: a zone with no name
--               reaches part of it, or only its box is known (a polygon), or a named Region
--               zone reaches it too and which one the game takes first is not known
--   nil         not known: the map's zones are not read (not yet, or not on this client)
-- Only the nameless zones in the cells the building's box is in are asked. Worked out once a
-- building for each read of the zones (b.lootIn is the read's generation, a number, so no old
-- read is kept alive by it), and only on a map that has a Region zone with no name.
-- A partial read (World.regions.partial) may have missed a zone, so "regional" and "nameless",
-- which rest on there being none of some kind, are "partly" there.
function World.lootZoneOf(b)
    local R = World.regions
    if not R then return nil end
    if #R.nameless == 0 then return R.partial and "partly" or "regional" end
    if b.lootIn == R.generation then return b.lootZone end
    local CELL = World.REGION_CELL
    local state, cover = "regional", nil
    for cy = math.floor(b.y / CELL), math.floor((b.y2 - 1) / CELL) do
        for cx = math.floor(b.x / CELL), math.floor((b.x2 - 1) / CELL) do
            for _, k in ipairs(R.cells[cellKey(cx, cy)] or {}) do
                if touches(R, k, b) then
                    if state == "regional" then state = "partly" end
                    if R.rect[k] and R.x[k] <= b.x and b.x2 <= R.x[k] + R.w[k] and R.y[k] <= b.y and b.y2 <= R.y[k] + R.h[k] then cover = k end
                end
            end
        end
    end
    if cover then
        -- A named zone that reaches the building reaches the zone it lies in, so only those are asked.
        state = "nameless"
        for _, c in ipairs(R.near[cover] or {}) do
            if touches(R, c, b) then state = "partly" break end
        end
    end
    if R.partial then state = "partly" end
    b.lootIn, b.lootZone = R.generation, state
    return state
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

-- The id of a building above ground without the index: its box, whatever else shares it (a building above ground
-- always keeps the plain box). nil for a basement, whose id depends on what shares its box, which only the index
-- knows: that stays unknown, not "no building".
function World.groundId(def)
    if def and levelOf(def) >= 0 then return boxOf(def) end
    return nil
end

function World.fromDef(def)
    if not def then return nil end
    return World.byId[World.idOf(def)]
end

World.CELL = 100
local NONE = {}

-- The buildings whose box lies within `reach` tiles of (x, y), as a job: each step looks at up to
-- `per` entries of the grid cells in reach and calls fn(b, d) for each building within reach (d
-- the distance from the point to its box, 0 inside it), once each, in no order. Returns true
-- once all are looked at. The cells and buildings are those in place when it began: a partition
-- put in place meanwhile is not mixed in.
function World.nearJob(x, y, reach, per, fn)
    local cells, buildings, seen = World.cells or NONE, World.buildings or NONE, {}
    local x0, x1 = math.floor((x - reach) / World.CELL), math.floor((x + reach) / World.CELL)
    local y0, y1 = math.floor((y - reach) / World.CELL), math.floor((y + reach) / World.CELL)
    local cx, cy, i = x0, y0, 1
    return function()
        local looked = 0
        while cx <= x1 do
            local index = (cells[cx .. "," .. cy] or NONE)[i]
            if index == nil then
                i, cy = 1, cy + 1
                if cy > y1 then cx, cy = cx + 1, y0 end
            else
                i = i + 1
                looked = looked + 1
                local b = buildings[index]
                if b and not seen[index] then
                    seen[index] = true
                    local dx = math.max(b.x - x, 0, x - b.x2)
                    local dy = math.max(b.y - y, 0, y - b.y2)
                    local d = math.sqrt(dx * dx + dy * dy)
                    if d <= reach then fn(b, d) end
                end
                if looked >= per then return false end
            end
        end
        return true
    end
end

-- The same in one go, nearest box first.
function World.near(x, y, reach)
    local out = {}
    local step = World.nearJob(x, y, reach, math.huge, function(b, d) out[#out + 1] = { b = b, d = d } end)
    while not step() do end
    -- The stable merge sort (the game's table.sort is quadratic on ordered input); boxes as near keep the order found.
    Sort.sort(out, function(a, c) return a.d < c.d end, nil)
    return out
end

-- The building whose box holds the point (x, y), the smallest where boxes overlap; a basement
-- only where no building above ground holds it (its ways in are the house's). nil where none
-- does. Boxes, not rooms: a point in the yard of an L-shaped building is taken to be in it.
function World.containing(x, y)
    if not x or not y then return nil end
    local best, bestArea, bestBase = nil, nil, true
    for _, index in ipairs((World.cells or {})[math.floor(x / World.CELL) .. "," .. math.floor(y / World.CELL)] or {}) do
        local b = World.buildings[index]
        -- BuildingDef's x2 and y2 are x + w and y + h (CalculateBounds): one past the last tile.
        if b and x >= b.x and x < b.x2 and y >= b.y and y < b.y2 then
            local area, base = (b.x2 - b.x) * (b.y2 - b.y), b.basement == true
            if not best or (bestBase and not base) or (base == bestBase and area < bestArea) then best, bestArea, bestBase = b, area, base end
        end
    end
    return best
end

function World.at(x, y)
    local def = World.env.buildingAt and World.env.buildingAt(math.floor(x), math.floor(y))
    -- The meta grid hands back the basement for a point over a building whose box a basement shares (4 on the
    -- 42.22.2 map; seen in lab batch 5), but a point on the map is on the ground floor: the building above, which
    -- keeps the plain box as its id (World.idOf). A basement with no building of its box above it is its own.
    if def and levelOf(def) < 0 then
        local above = World.byId[boxOf(def)]
        if above then return above end
    end
    return World.fromDef(def)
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
                -- The middle is worked out here, not asked of the building (its metatable would make the read 13 instructions each: 1.56 times the loop).
                local d = Geom.dist(x, y, (b.x + b.x2) / 2, (b.y + b.y2) / 2)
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
    -- A step keeps about as much work as at 40 rows: a longer list costs more to insert into.
    local perStep = limit and math.max(1, math.floor(40 * 40 / math.max(limit, 40))) or 40
    job.step = function()
        local list = rooms[r] and World.byRoom[rooms[r]]
        if not list then
            if not rooms[r] then return true end
            r, i = r + 1, 1
            return false
        end
        local over = Work.slice(8)
        for _ = 1, perStep do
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
                    local d, found = Geom.dist(x, y, (b.x + b.x2) / 2, (b.y + b.y2) / 2), job.list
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
            if over() then return false end
        end
        return false
    end
    return job
end

return World
