-- Bounded, read-only discovery. A container the game has not explored is unknown:
-- only native adjacent interaction may request or generate its contents. An explored
-- one with no items is empty, in multiplayer too (every world container streams in
-- explored, with its contents, as its chunk loads). Indoors the search is the whole
-- place (every room joined by doors, openings and stairs, on every stair-connected
-- floor within the settings); outdoors it is the radius around the survivor's floor.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Vehicles = require "SecondNature/Core/World/Vehicles"
local Consumables = require "SecondNature/Autopilot/Consumables"
local Find = require "SecondNature/Core/Items/Find"
local Memory = require "SecondNature/Core/World/Memory"
local Supplies = require "SecondNature/Autopilot/Supplies"
local Fluids = require "SecondNature/Autopilot/Fluids"
local Storage = require "SecondNature/Autopilot/Storage"
local Grid = require "SecondNature/Autopilot/Grid"
local PainCare = require "SecondNature/Autopilot/PainCare"
local Hints = require "SecondNature/Core/World/Memory/Hints"
local ContainerKey = require "SecondNature/Core/Items/ContainerKey"
local SurvivalRoute = require "SecondNature/Autopilot/SurvivalRoute"
local Places = require "SecondNature/Core/World/Places"
local Explore = require "SecondNature/Autopilot/Explore"
local Outdoors = require "SecondNature/Autopilot/Outdoors"
local Wants = require "SecondNature/Core/Items/Wants"
local Nearby = {}
local Needs = require "SecondNature/Autopilot/SurvivalNeeds"
local Geom = require "SecondNature/Core/Lang/Geom"
local Tables = require "SecondNature/Core/Lang/Tables"
local Num = require "SecondNature/Core/Lang/Num"
local snapshots, offFloor, neighbourCache = {}, {}, {}

local key = Grid.key

local function permitted(player, square, loot) return Find.permitted(player, square, not loot and "interact" or nil) end

local function normalizedRadius(radius)
    radius = tonumber(radius) or 10
    if radius ~= radius then radius = 10 end
    return Num.clamp(math.floor(radius), 1, 50)
end

local function usableWater(object)
    if not object:hasWater() or object:getFluidAmount() <= 0 or object:isTaintedWater() and not Fluids.allowTainted then return false end
    local fluid = object:getFluidContainer()
    if fluid and not fluid:isEmpty() then
        return Fluids.isWater(fluid) and Fluids.inspect(fluid) ~= nil
    end
    local primary = object:getPrimaryFluid()
    return primary == Fluid.Water or Fluids.allowTainted and Fluid.TaintedWater ~= nil and primary == Fluid.TaintedWater
end

-- Revalidate a radius-cache entry before handing its current object to stock pathfinding.
function Nearby.waterObject(player, target)
    local part = target.object
    if not part or part:getSquare() ~= target.square then return nil end
    local master = part:getMasterObject()
    local square = master and master:getSquare()
    local ground = instanceof(part, "IsoWorldInventoryObject")
    if not square or not permitted(player, target.square, ground) or not permitted(player, square, ground)
            or (instanceof(master, "IsoThumpable") and master:isLockedToCharacter(player))
            or (ground and (not part:getItem() or part:getItem():isSealed())) or not usableWater(master) then return nil end
    return master
end

-- A radius scan is kept this long, unless something the job did clears it
-- (Nearby.invalidate); what it finds is checked again before any trip.
local snapshotMs = 3000

function Nearby.invalidate(player)
    snapshots[player] = nil
    offFloor[player] = nil
    neighbourCache[player] = nil
end

-- A tall building is read in at most this many tiles per pass, and what is on floors other
-- than the origin's is kept this long (the origin's own floor is read afresh whenever the
-- snapshot expires).
local MAX_TILES, MAX_OFF_FLOOR_TILES, offFloorMs = 8000, 16000, 10000
local LISTS = {"food", "water", "literature", "pain", "waterSources", "unknownTargets", "emptyTargets", "unusables"}
local COUNTS = {"unloadedSquares", "unloadedOutside", "containerCount", "cooldownLiterature", "potentialBulk"}

local function emptyResult(wants)
    local result = {unloadedSquares = 0, unloadedOutside = 0, containerCount = 0, cooldownLiterature = 0, potentialBulk = 0, wanted = {}}
    for _, name in ipairs(LISTS) do result[name] = {} end
    for _, want in ipairs(wants or {}) do result.wanted[want.id] = {} end
    return result
end

local function absorb(result, partial)
    for _, name in ipairs(LISTS) do
        local into = result[name]
        for _, entry in ipairs(partial[name]) do into[#into + 1] = entry end
    end
    for id, entries in pairs(partial.wanted) do
        local into = result.wanted[id]
        if into then for _, entry in ipairs(entries) do into[#into + 1] = entry end end
    end
    for _, name in ipairs(COUNTS) do result[name] = result[name] + partial[name] end
    result.unusable = result.unusable or partial.unusable
end

-- Reads squares into a result: what each holds, deduplicated across the squares it is given.
-- wants: the registered wants (Wants.resolve) whose matches are listed under result.wanted.
local function collector(player, result, wants)
    local seenContainers, seenItems, seenWater, seenVehicles = {}, {}, {}, {}
    -- What the entries read next have in common: outside the building (outdoor), a vehicle, a
    -- nearby building, chosen by the radius (radiusBound, so the way to it is bounded by it too).
    local tag
    local function stamp(entry)
        if tag then Tables.assign(entry, tag) end
        return entry
    end
    local function visitItem(item, square, container, part, scopedKey, storageScoped, shut)
        if not item or seenItems[item] then return end
        seenItems[item] = true
        local entry = stamp({square=square,key=scopedKey or key(square),item=item,container=container,
            owned=false,part=part,storageScoped=storageScoped,shut=shut})
        for _, id in ipairs(wants and #wants > 0 and Wants.matching(player, item, wants) or {}) do
            local listed = result.wanted[id]
            listed[#listed + 1] = entry
        end
        if PainCare.eligible(item) then
            result.pain[#result.pain + 1] = entry
            return
        end
        local description = Consumables.inspect(player, item, false, container)
        entry.description = description
        -- Food that is there but no use says why (a can opener, say): the forecast names it.
        if not description.food and not description.water and description.reason and instanceof(item, "Food") then
            result.unusable = result.unusable or description.reason
            -- With where it was, so the forecast can ask the same questions of it as of the food it would fetch.
            result.unusables[#result.unusables + 1] = stamp({reason = description.reason, square = square,
                key = scopedKey or key(square), part = part, shut = shut, item = item})
        end
        if description.needsVessel and (description.food or description.water) then
            result.potentialBulk = result.potentialBulk + 1
        end
        if description.food then result.food[#result.food + 1] = entry end
        if description.water then result.water[#result.water + 1] = entry end
        local reading, last = Supplies.literatureInfo(player, item)
        if reading == "cooldown" then result.cooldownLiterature = result.cooldownLiterature + 1
        elseif reading then
            entry.lastRead = last
            result.literature[#result.literature + 1] = entry
        end
    end
    local function visitContainer(container, square, part, shut)
        if not container or seenContainers[container] then return end
        seenContainers[container] = true
        result.containerCount = result.containerCount + 1
        -- A fixed container is told by its container key; a car's storage by the car's id this session and its part's index.
        local fixture=not part and ContainerKey.fixture(container) or nil
        local scopedKey=fixture or (key(square)..(part and ":vehicle:"..tostring(part:getVehicle():getId())..":"..tostring(part:getIndex()) or ""))
        local items = container:getItems()
        local state = Find.state(container)
        if state == "unknown" then
            -- Not yet opened through the game's loot path: its contents are unknown.
            result.unknownTargets[#result.unknownTargets + 1] = stamp({
                square=square,key=scopedKey,container=container,unknown=true,part=part,storageScoped=fixture~=nil,shut=shut})
        elseif state == "empty" then
            -- Explored with nothing in it is empty, on a client too. A looked-empty verdict
            -- (Hints) may still schedule one later look.
            result.emptyTargets[#result.emptyTargets + 1] = stamp({
                square=square,key=scopedKey,container=container,part=part,storageScoped=fixture~=nil,shut=shut})
        end
        for index=0,items:size()-1 do visitItem(items:get(index),square,container,part,scopedKey,fixture~=nil,shut) end
    end
    -- A vehicle's storage, once. within(area): whether a storage area counts (the radius, outdoors).
    local function visitParts(vehicle, square, within)
        for _, storage in ipairs(Vehicles.storage(vehicle)) do
            local part = storage.part
            -- Behind a closed door still counts: it is opened from beside the car, if it may be.
            local eligible, area, shut = Storage.vehiclePart(part, true)
            if eligible and area:getZ() == square:getZ() and Find.permitted(player, area)
                    and Find.permitted(player, vehicle:getSquare()) and (not within or within(area)) then
                visitContainer(part:getItemContainer(), area, part, shut)
            end
        end
    end
    local function visitVehicle(vehicle, square, within)
        if not vehicle or seenVehicles[vehicle] then return end
        seenVehicles[vehicle] = true
        visitParts(vehicle, square, within)
    end
    -- What Find.square tells the collector about the square being read.
    local at, around, edges
    local function onObject(object)
        edges = edges .. SurvivalRoute.edgeState(object)
        if instanceof(object, "IsoThumpable") and object:isLockedToCharacter(player) then return true end
        local master = object.getMasterObject and object:getMasterObject() or object
        if not seenWater[master] and usableWater(object) then
            seenWater[master] = true
            result.waterSources[#result.waterSources + 1] = stamp({
                square = at, key = key(at), object = object, source = object, item = nil})
        end
    end
    -- An item lying there (a drinkable vessel on the floor is a source of water too); a bag lying there is read as a container.
    local function onFloor(item, world)
        local master = world.getMasterObject and world:getMasterObject() or world
        if not seenWater[master] and usableWater(world) and (not item or not item:isSealed()) then
            seenWater[master] = true
            result.waterSources[#result.waterSources + 1] = stamp({
                square = at, key = key(at), object = world, source = world, item = item})
        end
        visitItem(item, at, nil)
    end
    local function onContainer(container) visitContainer(container, at) end
    -- The open ground around a building leaves its cars to their own pass (by the doors, under the vehicle distance and the
    -- cars' own quiet): a car is never found again as a piece of yard.
    local cars = {}
    local function onVehicles(square)
        if tag and (tag.yard or tag.noCars) then return nil end
        local vehicle = square.getVehicleContainer and square:getVehicleContainer()
        cars[1] = vehicle
        return vehicle and cars or nil
    end
    local function onVehicle(vehicle)
        if seenVehicles[vehicle] then return false end
        seenVehicles[vehicle] = true
    end
    local function onParts(vehicle, _, square) visitParts(vehicle, square, around) end
    local handlers = {object = onObject, floor = onFloor, container = onContainer, vehicles = onVehicles,
        vehicle = onVehicle, parts = onParts}
    -- One square the walk has found permitted: what it holds, and what its route layout adds (the edges of its objects, its
    -- tile and car). within(area): the radius, outdoors.
    local function visit(square, within)
        at, around, edges = square, within, ""
        Find.square(player, square, handlers)
        local vehicle = square.getVehicleContainer and square:getVehicleContainer()
        return SurvivalRoute.tileState(square, vehicle) .. edges
    end
    return visit, function(fields) tag = fields end, visitVehicle
end

local roomOf = Places.roomDef

-- The place's rooms on floors other than the origin's, kept offFloorMs. Their tiles go through
-- one collector, so a container seen twice counts once.
local function offFloorPart(player, scope, z, force, from, filter, wants, wantKey)
    local floors, any = {}, false
    for _, level in ipairs(scope.floors) do
        if level ~= z then floors[level] = true; any = true end
    end
    if not any then return nil end
    local now = Clock.wallMs()
    local id = scope.key .. "|" .. z .. (filter and "|tiles:" .. filter.x .. ":" .. filter.y .. ":" .. filter.reach or "") .. "|" .. wantKey
    local cached = offFloor[player]
    if not force and cached and cached.id == id and cached.client == isClient() and now >= cached.time
            and now - cached.time < offFloorMs then
        return cached.result
    end
    local part = emptyResult(wants)
    local visit, mark = collector(player, part, wants)
    if filter then mark({radiusBound = true}) end
    -- The layout of these floors (doors, walls, what can be stood on) is route evidence too: a door
    -- cleared on another floor must lift a rejection of what lies behind it.
    local layout = {}
    local tiles, done = Places.tiles(scope, floors, from)
    local state = Find.sweep(player, {tiles = tiles, done = done, budget = MAX_OFF_FLOOR_TILES, mode = "interact",
        skip = filter and function(x, y) return Geom.dist2(filter.x, filter.y, x, y) > filter.reach end or nil,
        visit = function(square) layout[#layout+1] = visit(square) end,
        missing = function() part.unloadedSquares = part.unloadedSquares + 1; layout[#layout+1] = "?" end,
        denied = function() layout[#layout+1] = "!" end})
    part.truncated, part.tiles, part.scannedRooms, part.layout = state.truncated, state.tiles, state.done, table.concat(layout)
    offFloor[player] = {id = id, client = isClient(), time = now, result = part}
    return part
end

-- The other buildings within reach of the doors (or of the survivor, outdoors), each scoped by the same
-- rules, read like the place's own rooms and marked as outside it: reaching them means going out.
-- Kept offFloorMs, like another floor.
local function neighbourPart(player, scope, origin, force, wants, wantKey)
    local settings = Outdoors.settings()
    if not settings.buildings then return nil end
    local now = Clock.wallMs()
    local id = (scope and scope.key or key(origin)) .. "|" .. settings.buildingDistance .. "|" .. settings.area .. "|" .. wantKey
    local cached = neighbourCache[player]
    if not force and cached and cached.id == id and cached.client == isClient() and now >= cached.time
            and now - cached.time < offFloorMs then
        return cached.result
    end
    -- Nearest first, none left out: the scan runs until its tile budget is spent, not up to a fixed number of buildings.
    local canEnter = Outdoors.keyCheck(player)
    local list = scope and Places.neighbours(scope, settings.buildingDistance, Outdoors.placeSettings(), nil, canEnter)
        or Places.near({{ox = origin:getX(), oy = origin:getY()}}, nil, settings.buildingDistance, Outdoors.placeSettings(), nil, canEnter)
    -- Exact tiles: only what is within the distance of the doors (of the survivor, outdoors).
    local exact = settings.area == "tiles"
    local reach = settings.buildingDistance
    local function inside(x, y)
        if not exact then return true end
        if scope then
            local door, away = Places.nearestDoor(scope.place, x, y)
            return door ~= nil and away <= reach
        end
        return Geom.dist2(origin:getX(), origin:getY(), x, y) <= reach * reach
    end
    local part = emptyResult(wants)
    part.scopes = {}
    local visit, mark = collector(player, part, wants)
    local budget = MAX_OFF_FLOOR_TILES
    local from = {x = origin:getX(), y = origin:getY(), z = origin:getZ()}
    for _, near in ipairs(list) do
        local other = near.scope
        part.scopes[#part.scopes + 1] = other
        part.entrances = part.entrances or {}
        part.entrances[other.key] = near.door
        -- Its cars are read by their own pass (by the doors, under the vehicle distance), not with its rooms.
        mark({outdoor = true, building = other.key, reachBound = "building", noCars = true})
        local floors = {}
        for _, level in ipairs(other.floors) do floors[level] = true end
        local tiles, done = Places.tiles(other, floors, from)
        local state = Find.sweep(player, {tiles = tiles, done = done, budget = budget, mode = "interact",
            skip = function(x, y) return not inside(x, y) end,
            visit = function(square) visit(square) end,
            missing = function() part.unloadedSquares, part.unloadedOutside = part.unloadedSquares + 1, part.unloadedOutside + 1 end})
        budget = math.max(0, budget - state.tiles)
        part.tiles = (part.tiles or 0) + state.tiles
        part.truncated = part.truncated or state.truncated
        part.scannedRooms = part.scannedRooms or {}
        for room in pairs(done) do part.scannedRooms[room] = true end
        if budget <= 0 then break end
    end
    part.inside = inside
    -- A section of a building next door (an 8x8 piece of a room) touches the distance when any of it is within the reach of
    -- a door (or of the survivor, outdoors): the waypoints of an exact-tiles search are held to that too.
    part.insideSection = exact and function(section)
        local x1, y1, x2, y2 = section.x1, section.y1, section.x2 - 1, section.y2 - 1
        local function away(px, py)
            local dx, dy = math.max(x1 - px, 0, px - x2), math.max(y1 - py, 0, py - y2)
            return dx * dx + dy * dy
        end
        if scope then
            for _, door in ipairs(Places.doors(scope.place)) do
                if away(door.x, door.y) <= reach * reach then return true end
            end
            return false
        end
        return away(origin:getX(), origin:getY()) <= reach * reach
    end or nil
    neighbourCache[player] = {id = id, client = isClient(), time = now, result = part}
    return part
end

-- wanted: ids of registered wants to list too (result.wanted[id]); the cache is per set of them.
local function scanNearby(player, originSquare, radius, force, wanted)
    local wants, wantKey = Wants.resolve(wanted)
    local result = emptyResult(wants)
    local here = player:getSquare()
    if not here or not originSquare then return result end
    local scope = Places.scope(originSquare, Outdoors.placeSettings())
    -- Off the origin's floor only inside the place the origin is in (a trip down the stairs
    -- and back); anywhere else the origin's floor is the pin it always was.
    if here:getZ() ~= originSquare:getZ() and not (scope and Places.contains(scope, here)) then return result end
    radius = normalizedRadius(radius)
    local now, originKey = Clock.wallMs(), key(originSquare)
    local scopeKey = scope and scope.key or nil
    result.radius, result.scannedAt, result.scope, result.scopeKey = radius, now, scope, scopeKey
    local cached = snapshots[player]
    if not force and cached and cached.originKey == originKey and cached.radius == radius and cached.scopeKey == scopeKey
            and cached.wantKey == wantKey and cached.client == isClient() and now >= cached.time and now - cached.time < snapshotMs then
        return cached.result
    end
    local started = Clock.wallMs()
    local visit, mark, visitVehicle = collector(player, result, wants)
    local settings = Outdoors.settings()
    -- Whole rooms and vehicles that touch the radius, or only the exact tiles inside it.
    local exact = settings.area == "tiles"
    local layout={originKey,"/",tostring(radius),"/",scopeKey or "","/",settings.area,"/"}
    local ox, oy, z = originSquare:getX(), originSquare:getY(), originSquare:getZ()
    local reach = radius * radius
    local function within(area)
        local ax, ay = area:getX() - ox, area:getY() - oy
        return ax * ax + ay * ay <= reach
    end
    -- Outside a building the survivor is already out; from inside, everything outside it waits on
    -- the outdoor-trip rules (Outdoors.gate, applied when a target is chosen).
    local outside = scope ~= nil
    -- Cars first, so a car with any tile near is read whole: by the building's doors from inside, by
    -- the radius from outside. The radius bounds where it is, not the route to it.
    -- From inside, a car's way is bounded by the vehicle distance (set when the trip starts), not by the radius.
    mark({outdoor = outside, vehicle = true, radiusBound = not scope or nil, reachBound = scope and "vehicle" or nil})
    local cars = scope and Outdoors.vehiclesByDoors(player, scope, settings.vehicles, settings.area)
        or Outdoors.vehiclesNear(player, ox, oy, z, radius, settings.area)
    for _, car in ipairs(cars) do
        if permitted(player, car.square, false) then
            visitVehicle(car.vehicle, car.square, car.within or (exact and not scope and within) or nil)
        end
    end
    -- The open ground within the radius on this floor (the whole disc when the survivor is outside). From
    -- inside, rooms are the building's own (below) or another building's, which waits for "Also search
    -- nearby buildings".
    mark({outdoor = outside, radiusBound = true, yard = outside or nil})
    local touched, touchedAny = {}, false
    Find.sweep(player, {tiles = Find.disc(ox, oy, z, radius), mode = "interact",
        -- From inside, the squares of the building's own rooms are read with the rooms, below; from outside, a room touched by the
        -- circle is read whole.
        only = function(square)
            local def = roomOf(square)
            if scope then return def == nil end
            if def and not touched[def] then touched[def], touchedAny = true, true end
        end,
        visit = function(square) layout[#layout+1] = visit(square, within) end,
        denied = function() layout[#layout+1] = "!" end,
        missing = function(x, y)
            result.unloadedSquares = result.unloadedSquares + 1
            -- Outside only when it is not a tile of the building's own rooms (read, and counted, with them below).
            if outside then
                local mine = false
                for _, room in ipairs(scope.rooms) do
                    if room.z == z then
                        for _, rect in ipairs(room.rects) do
                            if x >= rect.x and x < rect.x2 and y >= rect.y and y < rect.y2 then mine = true end
                        end
                    end
                end
                if not mine then result.unloadedOutside = result.unloadedOutside + 1 end
            end
            layout[#layout+1]="?"
        end})
    -- Whole rooms: from outside, a room that has any tile inside the circle is read all of it.
    if touchedAny and not exact then
        for def in pairs(touched) do
            Find.sweep(player, {tiles = Find.points(Places.roomTiles(def)), mode = "interact",
                skip = function(_, _, level) return level ~= z end,
                visit = function(square) visit(square, within) end})
        end
    end
    mark(exact and {radiusBound = true} or nil)
    -- The place's own rooms on this floor, however far across the building (only the tiles inside the
    -- circle when the search area is exact tiles).
    local filter = exact and {x = ox, y = oy, reach = reach} or nil
    if scope and scope.floorSet[z] then
        local tiles, done = Places.tiles(scope, {[z]=true}, {x = ox, y = oy, z = z})
        local state = Find.sweep(player, {tiles = tiles, done = done, budget = MAX_TILES, mode = "interact",
            skip = filter and function(x, y) return Geom.dist2(ox, oy, x, y) > reach end or nil,
            visit = function(square) layout[#layout+1] = visit(square) end,
            denied = function() layout[#layout+1] = "!" end,
            missing = function() result.unloadedSquares = result.unloadedSquares + 1; layout[#layout+1]="?" end})
        result.truncated, result.tiles, result.scannedRooms = state.truncated, state.tiles, state.done
    end
    local part = scope and offFloorPart(player, scope, z, force, {x = ox, y = oy, z = z}, filter, wants, wantKey)
    local others = neighbourPart(player, scope, originSquare, force, wants, wantKey)
    result.exact = exact
    result.routeLayout=table.concat(layout)..(part and part.layout and "|"..part.layout or "")
    if others then
        absorb(result, others)
        result.neighbours, result.neighbourRooms, result.neighbourInside = others.scopes, others.scannedRooms, others.inside
        result.neighbourSection = others.insideSection
        result.neighbourEntrances = others.entrances
    end
    if part then
        absorb(result, part)
        -- Which rooms the scan read in full: what the caps left out is read by the walk.
        if part.scannedRooms then
            result.scannedRooms = result.scannedRooms or {}
            for id in pairs(part.scannedRooms) do result.scannedRooms[id] = true end
        end
        result.truncated = result.truncated or part.truncated
        result.tiles = (result.tiles or 0) + (part.tiles or 0)
    end
    -- What a scan of a tall building cost, for the Log (Nearby.onScan is set by the controller).
    result.scanMs = Clock.wallMs() - started
    if scope and Nearby.onScan then pcall(Nearby.onScan, result, player) end
    snapshots[player] = {originKey = originKey, radius = radius, scopeKey = scopeKey, wantKey = wantKey, client = isClient(), time = now, result = result}
    return result
end

function Nearby.routeEvidence(player,origin,radius,area)
    local here=player:getSquare()
    area=area or Nearby.scan(player,origin,radius)
    -- The layout starts with its origin, so a new training spot is a new answer;
    -- a source refused part-way along a trip is still refused back at home.
    if here and area and area.routeLayout then
        return area.routeLayout, key(origin).."/"..tostring(radius)..(area.scopeKey and "/"..area.scopeKey or "")
    end
end

-- memory: the survivor's Hints table, for looked-empty verdicts and the walk's progress.
-- Containers the character looked into before (World/Memory, provenance `seen`) that held what a registered want matches. The want
-- judges items, memory holds types: each type is judged once by an item made of it (a few new types a call). The records are read
-- a few steps a call, and the answer is kept 30 s, read again after that. What comes back is checked live each time: the record
-- not gone, a container of the world (a car's storage is read with its car), loaded, allowed by the safehouse rules, and
-- `admit(square)` (the caller's: in a place the scan covers, within its distance) says a tag or nil for it; the nearest few
-- that pass, as { square, tag }. The caller then reads them through the scan's own collector, so each goes through the same
-- admission as any scanned container.
local judged = {}
local NEW_TYPES, HOLDING_STEPS, KEPT_MS, MOST = 30, 5, 30000, 5
local function remembered(player, want, kind, origin, radius, hints, admit)
    local now = Clock.wallMs()
    local z = origin:getZ()
    local state = hints.remembered
    if state and (state.kind ~= kind or state.z ~= z or Geom.dist2(state.x, state.y, origin:getX(), origin:getY()) > 100
            or (state.rows and now - state.at > KEPT_MS)) then state = nil end
    if not state then
        local types, fresh = {}, 0
        for fullType in pairs(Memory.byItem) do
            local key = kind .. "|" .. fullType
            if judged[key] == nil and fresh < NEW_TYPES then
                fresh = fresh + 1
                local ok, item = pcall(function() return instanceItem(fullType) end)
                judged[key] = ok and item ~= nil and Wants.matching(player, item, {want}) ~= nil
            end
            if judged[key] then types[#types + 1] = fullType end
        end
        if #types == 0 then return {} end
        state = {kind = kind, z = z, x = origin:getX(), y = origin:getY(),
            job = Memory.holdingJob(types, origin:getX(), origin:getY(), 40, {radius = normalizedRadius(radius) + 40, z = z, resume = true})}
        hints.remembered = state
    end
    if not state.rows then
        for _ = 1, HOLDING_STEPS do
            if state.job.step() then break end
        end
        if not state.job.rows then return {} end
        state.rows, state.at, state.job = state.job.rows, now, nil
    end
    local found = {}
    for _, row in ipairs(state.rows) do
        local record = row.record
        local parsed = not record.gone and ContainerKey.parse(record.key)
        local container = parsed and parsed.kind == "world" and Memory.containerOf(record) or nil
        local square = container and Find.squareOf(container)
        if square and Find.permitted(player, square) then
            local tag = admit(square, record)
            if tag ~= false then
                found[#found + 1] = {square = square, tag = tag}
                if #found >= MOST then break end
            end
        end
    end
    return found
end

Nearby.remembered = remembered
function Nearby.find(player, kind, originSquare, radius, rejectedTargets, onlyWorldWater, rejectedItems, memory, forRefill, olderThan)
    local want = Wants.get(kind)
    if kind ~= "food" and kind ~= "water" and kind ~= "literature" and kind ~= "pain" and not want then return nil end
    local here = player:getSquare()
    if not here or not originSquare then return nil end
    local snapshot = Nearby.scan(player, originSquare, radius, nil, want and {kind} or nil)
    -- What this need is read from: its own list, or what a want matched.
    local function listed() return want and snapshot.wanted[kind] or snapshot[kind] end
    -- Another floor of the same place is fine; anywhere else the origin's floor is the pin.
    if here:getZ() ~= originSquare:getZ() and not (snapshot.scope and Places.contains(snapshot.scope, here)) then return nil end
    rejectedTargets = rejectedTargets or {}
    rejectedItems=rejectedItems or {}
    local now=Clock.wallMs()
    local routeLayout,routeScope=Nearby.routeEvidence(player,originSquare,radius,snapshot)
    SurvivalRoute.scope(rejectedTargets,routeScope)
    local probe
    -- What it takes to open a closed car door from beside the car, for each entry that needs it.
    local openings = {}
    local sweep=kind=="water" and not forRefill and Needs.hasDrinkSweep(rejectedItems)
    local function usable(entry,master)
        -- The snapshot may outlive permission at a stop or at its vehicle's center, even for known stock.
        if entry.unknown and not Find.permitted(player, entry.square) then return false end
        local vehicle = entry.part and entry.part:getVehicle()
        if entry.part and not Find.permitted(player, vehicle and vehicle:getSquare()) then return false end
        if entry.shut and entry.part then
            local opening = vehicle and Outdoors.vehicleOpening(player, vehicle, entry.shut)
            if not opening then return false end
            openings[entry] = opening
        end
        if entry.unknown then return true end
        if entry.object then
            -- Route to the part's tile, but use the master that owns the drink receipt.
            local object=master or Nearby.waterObject(player,entry)
            return object~=nil and not Needs.supplyRejected(rejectedItems,object,now)
                and Needs.allowDrinkRoute(rejectedItems,object,now,forRefill,olderThan)
        end
        if not Find.permitted(player, entry.square) then return false end
        probe=probe or Supplies.scoutProbe(player,kind,rejectedItems)
        return probe(entry)
    end
    -- Outside the building waits for the outdoor-trip rules, asked once per purpose.
    local mayGo = {}
    local isCritical
    -- Dying of thirst or hunger: the yard may not wait for a quiet spell (Outdoors.gate).
    local function critical()
        if isCritical == nil then
            local ok, value = pcall(function() return (kind == "food" or kind == "water") and Needs.critical(player, kind) end)
            isCritical = ok and value == true
        end
        return isCritical
    end
    local function mayGoOut(entry)
        local purpose = entry.building and "building" or entry.vehicle and "vehicle" or "yard"
        if mayGo[purpose] == nil then
            mayGo[purpose] = Outdoors.gate(player, now, purpose, purpose == "yard" and critical()) and true or false
        end
        -- Another building: its entrance is read again as the target is chosen (the scan may be a few seconds old).
        if purpose == "building" and mayGo[purpose] then
            local door = snapshot.neighbourEntrances and snapshot.neighbourEntrances[entry.building]
            if door and not Places.openFromOutside(door, Outdoors.keyCheck(player)) then return false end
        end
        return mayGo[purpose]
    end
    local function indoors(entry) return not entry.outdoor end
    local function outside(entry) return entry.outdoor and mayGoOut(entry) end
    local function choose(entries, allowAdjacent, best, accept)
        for _, entry in ipairs(entries) do
            local square = entry.square
            local dx, dy = square:getX() - here:getX(), square:getY() - here:getY()
            local dz = math.abs(square:getZ() - here:getZ())
            local targetKey = (entry.unknown and "unknown:" or kind .. ":") .. entry.key
            local rejection=(accept and not accept(entry))
                or SurvivalRoute.blocked(rejectedTargets,targetKey,entry,routeLayout,now)
                or SurvivalRoute.roomBlocked(rejectedTargets,square,here,routeLayout,now)
            -- The adjacent drink pass uses native wall-corrected reach to a
            -- fixture's part, not just distance to its uncorrected tile.
            if not rejection and (allowAdjacent or dz>0 or math.abs(dx)>1 or math.abs(dy)>1
                    or (entry.object and not SurvivalRoute.waterInReach(player,here,square))
                    or (entry.part and not Storage.vehicleAccessible(player, entry.part))
                    or (not entry.object and not entry.part and not Find.reach(player, square))) then
                local distance = dx * dx + dy * dy
                -- Another floor is farther by 12 tiles a floor, as the walk's sections are ranked.
                if dz > 0 then distance = (math.sqrt(distance) + 12 * dz) ^ 2 end
                local master,first
                if sweep and entry.object then master=Nearby.waterObject(player,entry) end
                if sweep and best then first=Needs.drinkFirst(rejectedItems,master,best.drinkMaster,now) end
                if (first==true or (first==nil and (not best or distance < best.distance or (distance == best.distance and (targetKey < best.key
                        or (targetKey == best.key and entry.object and entry.item and entry.item == best.item and not best.object)
                        -- (Food lying loose before the same food in a body's pockets: taking from the dead costs the living.)
                        or (targetKey == best.key and not entry.container and best.container and Find.bodyOf(best.container)))))))
                        and usable(entry,master) then
                    -- Do not mutate the shared snapshot while choosing targets.
                    best = {square = square, key = targetKey, distance = distance, drinkMaster=master, routeLayout=routeLayout, routeScope=routeScope,
                        unknown = entry.unknown, container = entry.container, storageScoped = entry.storageScoped,
                        item = entry.item, object = entry.object, part = entry.part, recheck = entry.recheck,
                        outdoor = entry.outdoor, vehicle = entry.vehicle, building = entry.building,
                        radiusBound = entry.radiusBound, reachBound = entry.reachBound, opening = openings[entry]}
                end
            end
        end
        return best
    end
    -- Indoors first, then what is out there (cars, rain collectors, sheds, other buildings), which waits
    -- for the outdoor-trip rules. Confirmed stock comes before looking into unopened containers.
    local function known(entries)
        return choose(entries, false, nil, indoors) or choose(entries, false, nil, outside)
    end
    local function blindIn(entries) return choose(entries, true, nil, indoors) end
    local function blindOut(entries) return choose(entries, true, nil, outside) end
    local function blind(entries) return blindIn(entries) or blindOut(entries) end
    local function stock(accept)
        local nearest = not onlyWorldWater and choose(listed(), false, nil, accept) or nil
        if kind == "water" then nearest = choose(snapshot.waterSources, false, nearest, accept) end
        return nearest
    end
    -- Indoors comes first: known stock, then the unopened containers of the building, and only then what is out
    -- there. A survivor dying of thirst or hunger takes known stock outside before opening cupboards.
    local best = stock(indoors)
    if best and best.drinkMaster and sweep and critical() then
        local other=stock(outside)
        if other and Needs.drinkFirst(rejectedItems,other.drinkMaster,best.drinkMaster,now) then best=other end
    elseif not best and critical() then best=stock(outside) end
    if best then return best end
    -- Pain care only scouts known medicine; never rummage blind for a dose.
    -- Nor for a book: a known one, indoors or out, but no opening cupboards to find one.
    if kind == "pain" or onlyWorldWater or (want and want.base == "book") then return stock(outside) end
    local unknown = blindIn(snapshot.unknownTargets)
    if unknown then return unknown end
    -- A container that looked empty once is looked into once more, later (Hints).
    local due = {}
    for _, entry in ipairs(snapshot.emptyTargets) do
        if Hints.verdict(memory, entry.key, entry.container, now) == "recheck" then
            due[#due + 1] = {square=entry.square,key=entry.key,container=entry.container,part=entry.part,
                storageScoped=entry.storageScoped,unknown=true,recheck=true,outdoor=entry.outdoor,vehicle=entry.vehicle,
                building=entry.building,radiusBound=entry.radiusBound,reachBound=entry.reachBound,shut=entry.shut}
        end
    end
    local recheck = blindIn(due)
    if recheck then return recheck end
    local out = stock(outside) or blindOut(snapshot.unknownTargets) or blindOut(due)
    if out then return out end
    -- Nothing near: a container seen before to hold it (a registered want only: the other needs read their own lists), read
    -- through the scan's own collector, so it is admitted as any scanned container is: its place, its distance, its car or key.
    if want and memory then
        local ox, oy, reach = originSquare:getX(), originSquare:getY(), normalizedRadius(radius)
        local function admit(square)
            local x, y = square:getX(), square:getY()
            if snapshot.scope and Places.contains(snapshot.scope, square) then
                if snapshot.exact and Geom.dist2(ox, oy, x, y) > reach * reach then return false end
                return nil
            end
            for _, other in ipairs(snapshot.neighbours or {}) do
                if Places.contains(other, square) then
                    if snapshot.exact and snapshot.neighbourInside and not snapshot.neighbourInside(x, y) then return false end
                    return {outdoor = true, building = other.key, reachBound = "building", noCars = true}
                end
            end
            return false
        end
        local candidates = remembered(player, want, kind, originSquare, radius, memory, admit)
        if #candidates > 0 then
            local scratch = emptyResult(Wants.resolve({kind}))
            local visit, mark = collector(player, scratch, Wants.resolve({kind}))
            for _, candidate in ipairs(candidates) do
                mark(candidate.tag)
                visit(candidate.square)
            end
            local hit = known(scratch.wanted[kind])
            if hit then return hit end
        end
    end
    -- Nothing in the loaded place has what is needed: walk its rooms (Explore.next), then, if the
    -- option is on and going out is allowed, the other buildings near its doors.
    local function found() return known(listed()) or blind(snapshot.unknownTargets) end
    local function explore(scope, outsideTag)
        local progress = Explore.progress(memory, scope)
        local scanned = (outsideTag and snapshot.neighbourRooms or snapshot.scannedRooms) or {}
        snapshot.sectionVisits = snapshot.sectionVisits or {}
        snapshot.stockedRead = snapshot.stockedRead or {}
        -- The exact-tiles search area walks only the sections that touch the circle.
        local ox, oy, reach = originSquare:getX(), originSquare:getY(), normalizedRadius(radius)
        local options = {
            player = player,
            -- With exact tiles the tile chosen to walk to is itself within the distance (not only its section).
            permitted = function(square)
                if not Find.permitted(player, square) then return false end
                if not snapshot.exact then return true end
                local x, y = square:getX(), square:getY()
                if outsideTag then return not snapshot.neighbourInside or snapshot.neighbourInside(x, y) end
                return Geom.dist2(ox, oy, x, y) <= reach * reach
            end,
            skip = function(exploreKey)
                local id = "unknown:" .. exploreKey
                return SurvivalRoute.blocked(rejectedTargets, id, {key = id}, routeLayout, now)
            end,
            within = outsideTag and snapshot.exact and snapshot.neighbourSection or not outsideTag and snapshot.exact and function(section)
                local dx = math.max(section.x1 - ox, 0, ox - section.x2 + 1)
                local dy = math.max(section.y1 - oy, 0, oy - section.y2 + 1)
                return dx * dx + dy * dy <= reach * reach
            end or nil,
            -- A section of a room the scan's tile caps left out is not looked at until it is read.
            unscanned = function(section) return not scanned[section.room.id] end,
            scan = function(section)
                local reader = snapshot.sectionVisits[scope.key]
                if not reader then
                    local visit, mark = collector(player, snapshot, want and Wants.resolve({kind}) or nil)
                    reader = {visit = visit, mark = mark}
                    snapshot.sectionVisits[scope.key] = reader
                end
                reader.mark(outsideTag and {outdoor = true, building = scope.key, reachBound = "building", noCars = true} or nil)
                local before = snapshot.containerCount
                -- Exact tiles: only what is within the distance of the doors, in the next building too.
                Find.sweep(player, {tiles = Find.rect(section.x1, section.y1, section.x2, section.y2, section.z), mode = "interact",
                    only = function(square, x, y)
                        return (not (outsideTag and snapshot.neighbourInside) or snapshot.neighbourInside(x, y))
                            and roomOf(square) == section.room.def
                    end,
                    visit = function(square) reader.visit(square) end})
                -- A section past the scan caps that holds containers is read again with every fresh
                -- snapshot, so what it holds is not lost when this one expires (its visited mark lasts).
                if snapshot.containerCount ~= before then progress.stocked[section.id] = true end
            end,
            maxScans = 6}
        progress.stocked = progress.stocked or {}
        if not snapshot.stockedRead[scope.key] then
            snapshot.stockedRead[scope.key] = true
            local before = snapshot.containerCount
            for _, section in ipairs(Places.sections(scope)) do
                if progress.stocked[section.id] and not scanned[section.room.id] then options.scan(section) end
            end
            if snapshot.containerCount ~= before then
                local hit = found()
                if hit then return hit end
            end
        end
        local target, left, more
        for _ = 1, 4 do
            local before = snapshot.containerCount
            target, left, more = Explore.next(scope, here, progress, options)
            if target or not more then break end
            -- Sections read just now may hold what is needed.
            if snapshot.containerCount ~= before then
                local hit = found()
                if hit then return hit end
            end
        end
        if not target then return found() end
        return {square = target.square, key = "unknown:" .. target.key, distance = 0, routeLayout = routeLayout, routeScope = routeScope,
            unknown = true, explore = target, exploreScope = scope, left = left, outdoor = outsideTag and true or nil,
            building = outsideTag and scope.key or nil, reachBound = outsideTag and "building" or nil}
    end
    local scope = snapshot.scope
    if scope then
        local own = explore(scope, nil)
        if own then return own end
    end
    -- Other buildings: reaching one is going out, so the outdoor-trip rules govern it, and it is
    -- never walked to while going out is not allowed.
    if snapshot.neighbours and #snapshot.neighbours > 0 and Outdoors.gate(player, now, "building") then
        for _, other in ipairs(snapshot.neighbours) do
            local hit = explore(other, true)
            if hit then return hit end
        end
    end
    return nil
end

-- The scan as the survivor would act on it, for the Supplies tab and the food forecast: only what it would actually
-- fetch under the settings and the dangers of the moment. Not on a clock: the quiet spell and the light decide when
-- a trip goes, not whether the stock counts (or a survivor leaving would hear "No food it could use" for stock two
-- quiet minutes away). Left out: cars behind a locked or alarmed door it cannot open, anything outside while outdoor
-- trips are never or something is in view, other buildings likewise, and what a failed approach has put aside
-- (rejected: the controller's travelRejected).
function Nearby.fetchable(player, area, rejected)
    if not area then return area end
    local now = Clock.wallMs()
    local outside
    local function outsideOk()
        if outside == nil then outside = Outdoors.static(player) and true or false end
        return outside
    end
    local function allowed(entry, kind, listName)
        if entry.shut and entry.part then
            local vehicle = entry.part:getVehicle()
            if not (vehicle and Outdoors.vehicleOpening(player, vehicle, entry.shut)) then return false end
        end
        if entry.outdoor and not outsideOk() then return false end
        if rejected and entry.key and entry.square and (kind or listName == "unknownTargets") then
            local id = (listName == "unknownTargets" and "unknown:" or kind .. ":") .. entry.key
            if SurvivalRoute.blocked(rejected, id, entry, area.routeLayout, now) then return false end
        end
        -- A whole room that approaches failed on is left alone as the search leaves it alone.
        if rejected and entry.square and SurvivalRoute.roomBlocked(rejected, entry.square, player:getSquare(), area.routeLayout, now) then
            return false
        end
        return true
    end
    local copy = {}
    Tables.assign(copy, area)
    local kinds = {food = "food", water = "water", literature = "literature", pain = "pain", waterSources = "water"}
    for _, name in ipairs(LISTS) do
        local kept = {}
        for _, entry in ipairs(area[name] or {}) do if allowed(entry, kinds[name], name) then kept[#kept + 1] = entry end end
        copy[name] = kept
    end
    -- What the lists no longer hold no longer explains or warns: an unusable food is asked the same questions.
    local keptUnusable = {}
    for _, entry in ipairs(area.unusables or {}) do
        if allowed(entry, entry.key and entry.square and "food" or nil, "unusables") then keptUnusable[#keptUnusable + 1] = entry end
    end
    copy.unusables = keptUnusable
    copy.unusable = keptUnusable[1] and keptUnusable[1].reason or nil
    local bulk, seen = 0, {}
    for _, name in ipairs({"food", "water"}) do
        for _, entry in ipairs(copy[name]) do
            local d = entry.description
            if d and d.needsVessel and (d.food or d.water) and not seen[entry.item or entry] then
                seen[entry.item or entry] = true; bulk = bulk + 1
            end
        end
    end
    copy.potentialBulk = bulk
    -- Another building the survivor would not walk to is not part of what it searches.
    if area.neighbours and #area.neighbours > 0 and not outsideOk() then copy.neighbours = {} end
    return copy
end

-- One scan is one batch for Consumables: what every item in it shares is looked up once.
function Nearby.scan(...)
    if Consumables.scan then return Consumables.scan(scanNearby, ...) end
    return scanNearby(...)
end

return Nearby
