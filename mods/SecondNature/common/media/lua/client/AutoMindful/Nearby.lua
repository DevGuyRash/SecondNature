-- Bounded, read-only discovery. A container the game has not explored is unknown:
-- only native adjacent interaction may request or generate its contents. An explored
-- one with no items is empty, in multiplayer too (every world container streams in
-- explored, with its contents, as its chunk loads). Indoors the search is the whole
-- place (every room joined by doors, openings and stairs, on every stair-connected
-- floor within the settings); outdoors it is the radius around the survivor's floor.
local Consumables = require "AutoMindful/Consumables"
local Supplies = require "AutoMindful/Supplies"
local Fluids = require "AutoMindful/Fluids"
local Storage = require "AutoMindful/Storage"
local Grid = require "AutoMindful/Grid"
local PainCare = require "AutoMindful/PainCare"
local ScoutMemory = require "AutoMindful/ScoutMemory"
local SurvivalRoute = require "AutoMindful/SurvivalRoute"
local Places = require "AutoMindful/Places"
local Nearby = {}
local Needs = require "AutoMindful/SurvivalNeeds"
local snapshots, offFloor = {}, {}

local key = Grid.key

local function permitted(player, square, loot) return Storage.permitted(player, square, not loot) end

local function normalizedRadius(radius)
    radius = tonumber(radius) or 10
    if radius ~= radius then radius = 10 end
    return math.max(1, math.min(50, math.floor(radius)))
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
end

-- A tall building is read in at most this many tiles per pass, and what is on floors other
-- than the origin's is kept this long (the origin's own floor is read afresh whenever the
-- snapshot expires).
local MAX_TILES, MAX_OFF_FLOOR_TILES, offFloorMs = 8000, 16000, 10000
local LISTS = {"food", "water", "literature", "pain", "waterSources", "unknownTargets", "emptyTargets"}
local COUNTS = {"unloadedSquares", "containerCount", "cooldownLiterature", "potentialBulk"}

local function emptyResult()
    local result = {unloadedSquares = 0, containerCount = 0, cooldownLiterature = 0, potentialBulk = 0}
    for _, name in ipairs(LISTS) do result[name] = {} end
    return result
end

local function absorb(result, partial)
    for _, name in ipairs(LISTS) do
        local into = result[name]
        for _, entry in ipairs(partial[name]) do into[#into + 1] = entry end
    end
    for _, name in ipairs(COUNTS) do result[name] = result[name] + partial[name] end
end

-- Reads squares into a result: what each holds, deduplicated across the squares it is given.
local function collector(player, result)
    local seenContainers, seenItems, seenWater, seenVehicles = {}, {}, {}, {}
    local function visitItem(item, square, container, part, scopedKey, storageScoped)
        if not item or seenItems[item] then return end
        seenItems[item] = true
        local entry = {square=square,key=scopedKey or key(square),item=item,container=container,
            owned=false,part=part,storageScoped=storageScoped}
        if PainCare.eligible(item) then
            result.pain[#result.pain + 1] = entry
            return
        end
        local description = Consumables.inspect(player, item, false, container)
        entry.description = description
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
    local function visitContainer(container, square, part)
        if not container or seenContainers[container] then return end
        seenContainers[container] = true
        result.containerCount = result.containerCount + 1
        local suffix=not part and ScoutMemory.storageSuffix(container,square) or nil
        local scopedKey=key(square)..(suffix or (part and ":vehicle:"..tostring(part:getVehicle():getId())..":"..tostring(part:getIndex()) or ""))
        local items = container:getItems()
        if not container:isExplored() then
            -- Not yet opened through the game's loot path: its contents are unknown.
            result.unknownTargets[#result.unknownTargets + 1] = {
                square=square,key=scopedKey,container=container,unknown=true,part=part,storageScoped=suffix~=nil}
        elseif items:size() == 0 then
            -- Explored with nothing in it is empty, on a client too. A looked-empty verdict
            -- (ScoutMemory) may still schedule one later look.
            result.emptyTargets[#result.emptyTargets + 1] = {
                square=square,key=scopedKey,container=container,part=part,storageScoped=suffix~=nil}
        end
        for index=0,items:size()-1 do visitItem(items:get(index),square,container,part,scopedKey,suffix~=nil) end
    end
    local function visitObjects(objects, square, ground)
        local edges=""
        local loot = permitted(player, square, true)
        for index = 0, objects:size() - 1 do
            local object = objects:get(index)
            if not ground then edges=edges..SurvivalRoute.edgeState(object) end
            local locked = instanceof(object, "IsoThumpable") and object:isLockedToCharacter(player)
            if not locked then
                local item = ground and object:getItem() or nil
                local master = object.getMasterObject and object:getMasterObject() or object
                if (not ground or loot) and not seenWater[master] and usableWater(object)
                        and (not item or not item:isSealed()) then
                    seenWater[master] = true
                    result.waterSources[#result.waterSources + 1] = {
                        square = square, key = key(square), object = object, source = object, item = item}
                end
                if loot then
                    if ground then
                        visitItem(item, square, nil)
                        -- Match native ground-bag access, without recursively
                        -- inventing access to every bag inside another bag.
                        if item and instanceof(item, "InventoryContainer") then
                            visitContainer(item:getInventory(), square)
                        end
                    else
                        for ci = 0, object:getContainerCount() - 1 do
                            visitContainer(object:getContainerByIndex(ci), square)
                        end
                    end
                end
            end
        end
        return edges
    end
    -- within(area): whether a vehicle storage area counts (the radius, outdoors).
    return function(square, within)
        if not permitted(player, square, false) then return "!" end
        local edges=visitObjects(square:getObjects(), square, false)
        visitObjects(square:getWorldObjects(), square, true)
        if permitted(player, square, true) and square.getStaticMovingObjects then
            local bodies = square:getStaticMovingObjects()
            for index = 0, bodies:size() - 1 do
                local body = bodies:get(index)
                if Storage.safeCorpse(body) then visitContainer(body:getContainer(), square) end
            end
        end
        local vehicle = square.getVehicleContainer and square:getVehicleContainer()
        if vehicle and not seenVehicles[vehicle] then
            seenVehicles[vehicle] = true
            for index = 0, vehicle:getPartCount() - 1 do
                local part = vehicle:getPartByIndex(index)
                local eligible, area = Storage.vehiclePart(part)
                if eligible and area:getZ() == square:getZ() and Storage.permitted(player, area)
                        and Storage.permitted(player, vehicle:getSquare()) and (not within or within(area)) then
                    visitContainer(part:getItemContainer(), area, part)
                end
            end
        end
        return SurvivalRoute.tileState(square,vehicle)..edges
    end
end

local function roomOf(square)
    local room = square.getRoom and square:getRoom()
    return room and room.getRoomDef and room:getRoomDef() or nil
end

-- The place's rooms on floors other than the origin's, kept offFloorMs. Their tiles go through
-- one collector, so a container seen twice counts once.
local function offFloorPart(player, scope, z, force, from)
    local floors, any = {}, false
    for _, level in ipairs(scope.floors) do
        if level ~= z then floors[level] = true; any = true end
    end
    if not any then return nil end
    local now = getTimestampMs()
    local id = scope.key .. "|" .. z
    local cached = offFloor[player]
    if not force and cached and cached.id == id and cached.client == isClient() and now >= cached.time
            and now - cached.time < offFloorMs then
        return cached.result
    end
    local part = emptyResult()
    local visit = collector(player, part)
    local cell = getCell()
    -- The layout of these floors (doors, walls, what can be stood on) is route evidence too: a door
    -- cleared on another floor must lift a rejection of what lies behind it.
    local layout = {}
    local tiles, truncated, done = Places.eachTile(scope, floors, MAX_OFF_FLOOR_TILES, function(x, y, level)
        local square = cell:getGridSquare(x, y, level)
        if not square then part.unloadedSquares = part.unloadedSquares + 1; layout[#layout+1] = "?"
        else layout[#layout+1] = visit(square) end
    end, from)
    part.truncated, part.tiles, part.scannedRooms, part.layout = truncated, tiles, done, table.concat(layout)
    offFloor[player] = {id = id, client = isClient(), time = now, result = part}
    return part
end

local function scanNearby(player, originSquare, radius, force)
    local result = emptyResult()
    local here = player:getSquare()
    if not here or not originSquare then return result end
    local scope = Places.scope(originSquare)
    -- Off the origin's floor only inside the place the origin is in (a trip down the stairs
    -- and back); anywhere else the origin's floor is the pin it always was.
    if here:getZ() ~= originSquare:getZ() and not (scope and Places.contains(scope, here)) then return result end
    radius = normalizedRadius(radius)
    local now, originKey = getTimestampMs(), key(originSquare)
    local scopeKey = scope and scope.key or nil
    result.radius, result.scannedAt, result.scope, result.scopeKey = radius, now, scope, scopeKey
    local cached = snapshots[player]
    if not force and cached and cached.originKey == originKey and cached.radius == radius and cached.scopeKey == scopeKey
            and cached.client == isClient() and now >= cached.time and now - cached.time < snapshotMs then
        return cached.result
    end
    local started = getTimestampMs()
    local visit = collector(player, result)
    local layout={originKey,"/",tostring(radius),"/",scopeKey or "","/"}
    local ox, oy, z = originSquare:getX(), originSquare:getY(), originSquare:getZ()
    local cell = getCell()
    local reach = radius * radius
    local function within(area)
        local ax, ay = area:getX() - ox, area:getY() - oy
        return ax * ax + ay * ay <= reach
    end
    -- The open ground within the radius on this floor (the whole disc when there is no place).
    for x = ox - radius, ox + radius do
        for y = oy - radius, oy + radius do
            local dx, dy = x - ox, y - oy
            if dx * dx + dy * dy <= reach then
                local square = cell:getGridSquare(x, y, z)
                if not square then result.unloadedSquares = result.unloadedSquares + 1; layout[#layout+1]="?"
                elseif not scope or not roomOf(square) then layout[#layout+1]=visit(square, within) end
            end
        end
    end
    -- The place's own rooms on this floor, however far across the building.
    if scope and scope.floorSet[z] then
        local tiles, truncated, done = Places.eachTile(scope, {[z]=true}, MAX_TILES, function(x, y, level)
            local square = cell:getGridSquare(x, y, level)
            if not square then result.unloadedSquares = result.unloadedSquares + 1; layout[#layout+1]="?"
            else layout[#layout+1]=visit(square) end
        end, {x = ox, y = oy, z = z})
        result.truncated, result.tiles, result.scannedRooms = truncated, tiles, done
    end
    local part = scope and offFloorPart(player, scope, z, force, {x = ox, y = oy, z = z})
    result.routeLayout=table.concat(layout)..(part and part.layout and "|"..part.layout or "")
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
    result.scanMs = getTimestampMs() - started
    if scope and Nearby.onScan then pcall(Nearby.onScan, result, player) end
    snapshots[player] = {originKey = originKey, radius = radius, scopeKey = scopeKey, client = isClient(), time = now, result = result}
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

-- memory: the survivor's ScoutMemory table, for looked-empty verdicts and the walk's progress.
function Nearby.find(player, kind, originSquare, radius, rejectedTargets, onlyWorldWater, rejectedItems, memory)
    if kind ~= "food" and kind ~= "water" and kind ~= "literature" and kind ~= "pain" then return nil end
    local here = player:getSquare()
    if not here or not originSquare then return nil end
    local snapshot = Nearby.scan(player, originSquare, radius)
    -- Another floor of the same place is fine; anywhere else the origin's floor is the pin.
    if here:getZ() ~= originSquare:getZ() and not (snapshot.scope and Places.contains(snapshot.scope, here)) then return nil end
    rejectedTargets = rejectedTargets or {}
    rejectedItems=rejectedItems or {}
    local now=getTimestampMs()
    local routeLayout,routeScope=Nearby.routeEvidence(player,originSquare,radius,snapshot)
    SurvivalRoute.scope(rejectedTargets,routeScope)
    local probe
    local function usable(entry)
        if entry.unknown then return true end
        if entry.object then
            local reject=Needs.supplyRejected(rejectedItems,entry.object)
            return not reject and Nearby.waterObject(player,entry)~=nil
        end
        if not Storage.permitted(player,entry.square) then return false end
        probe=probe or Supplies.scoutProbe(player,kind,rejectedItems)
        return probe(entry)
    end
    local function choose(entries, allowAdjacent, best)
        for _, entry in ipairs(entries) do
            local square = entry.square
            local dx, dy = square:getX() - here:getX(), square:getY() - here:getY()
            local dz = math.abs(square:getZ() - here:getZ())
            local targetKey = (entry.unknown and "unknown:" or kind .. ":") .. entry.key
            local rejection=SurvivalRoute.blocked(rejectedTargets,targetKey,entry,routeLayout,now)
                or SurvivalRoute.roomBlocked(rejectedTargets,square,here,routeLayout,now)
            -- The adjacent drink pass uses native wall-corrected reach to a
            -- fixture's part, not just distance to its uncorrected tile.
            if not rejection and (allowAdjacent or dz>0 or math.abs(dx)>1 or math.abs(dy)>1
                    or (entry.object and not SurvivalRoute.waterInReach(player,here,square))
                    or (entry.part and not Storage.vehicleAccessible(player,entry.part))
                    or (not entry.object and not entry.part and square~=here and not here:canReachTo(square))) then
                local distance = dx * dx + dy * dy
                -- Another floor is farther by 12 tiles a floor, as the walk's sections are ranked.
                if dz > 0 then distance = (math.sqrt(distance) + 12 * dz) ^ 2 end
                if (not best or distance < best.distance or (distance == best.distance and (targetKey < best.key
                        or (targetKey == best.key and entry.object and entry.item and entry.item == best.item and not best.object))))
                        and usable(entry) then
                    -- Do not mutate the shared snapshot while choosing targets.
                    best = {square = square, key = targetKey, distance = distance, routeLayout=routeLayout, routeScope=routeScope,
                        unknown = entry.unknown, container = entry.container, storageScoped = entry.storageScoped,
                        item = entry.item, object = entry.object, part = entry.part, recheck = entry.recheck}
                end
            end
        end
        return best
    end
    local best = not onlyWorldWater and choose(snapshot[kind], false) or nil
    if kind == "water" then best = choose(snapshot.waterSources, false, best) end
    if best then return best end
    -- Pain care only scouts known medicine; never rummage blind for a dose.
    if kind == "pain" or onlyWorldWater then return nil end
    local unknown = choose(snapshot.unknownTargets, true)
    if unknown then return unknown end
    -- A container that looked empty once is looked into once more, later (ScoutMemory).
    local due = {}
    for _, entry in ipairs(snapshot.emptyTargets) do
        if ScoutMemory.verdict(memory, entry.key, entry.container, now) == "recheck" then
            due[#due + 1] = {square=entry.square,key=entry.key,container=entry.container,part=entry.part,
                storageScoped=entry.storageScoped,unknown=true,recheck=true}
        end
    end
    local recheck = choose(due, true)
    if recheck then return recheck end
    -- Nothing in the loaded place has what is needed: walk its rooms (Places.nextExplore).
    local scope = snapshot.scope
    if not scope then return nil end
    local progress, scanned = Places.progress(memory, scope), snapshot.scannedRooms or {}
    local options = {
        permitted = function(square) return Storage.permitted(player, square) end,
        skip = function(exploreKey)
            local id = "unknown:" .. exploreKey
            return SurvivalRoute.blocked(rejectedTargets, id, {key = id}, routeLayout, now)
        end,
        -- A section of a room the scan's tile caps left out is not looked at until it is read.
        unscanned = function(section) return not scanned[section.room.id] end,
        scan = function(section)
            snapshot.sectionVisit = snapshot.sectionVisit or collector(player, snapshot)
            local cell, before = getCell(), snapshot.containerCount
            for y = section.y1, section.y2 - 1 do
                for x = section.x1, section.x2 - 1 do
                    local square = cell:getGridSquare(x, y, section.z)
                    if square and roomOf(square) == section.room.def then snapshot.sectionVisit(square) end
                end
            end
            -- A section past the scan caps that holds containers is read again with every fresh
            -- snapshot, so what it holds is not lost when this one expires (its visited mark lasts).
            if snapshot.containerCount ~= before then progress.stocked[section.id] = true end
        end,
        maxScans = 6}
    progress.stocked = progress.stocked or {}
    if not snapshot.stockedRead then
        snapshot.stockedRead = true
        local before = snapshot.containerCount
        for _, section in ipairs(Places.sections(scope)) do
            if progress.stocked[section.id] and not scanned[section.room.id] then options.scan(section) end
        end
        if snapshot.containerCount ~= before then
            local found = choose(snapshot[kind], false) or choose(snapshot.unknownTargets, true)
            if found then return found end
        end
    end
    local target, left, more
    for _ = 1, 4 do
        local before = snapshot.containerCount
        target, left, more = Places.nextExplore(scope, here, progress, options)
        if target or not more then break end
        -- Sections read just now may hold what is needed.
        if snapshot.containerCount ~= before then
            local found = choose(snapshot[kind], false) or choose(snapshot.unknownTargets, true)
            if found then return found end
        end
    end
    if not target then
        local found = choose(snapshot[kind], false) or choose(snapshot.unknownTargets, true)
        return found
    end
    return {square = target.square, key = "unknown:" .. target.key, distance = 0, routeLayout = routeLayout, routeScope = routeScope,
        unknown = true, explore = target, left = left}
end

-- One scan is one batch for Consumables: what every item in it shares is looked up once.
function Nearby.scan(...)
    if Consumables.scan then return Consumables.scan(scanNearby, ...) end
    return scanNearby(...)
end

return Nearby
