-- The `hint` records of World/Memory (provenance `hint`): what a module inferred this session about a reusable fixture or a
-- typed storage shelf, and the verdicts of visits to containers that looked empty. Optional session hints: the caller owns
-- the table for one local survivor/world and records only after the exact native success receipt. A hint is never saved,
-- never an object ID, permission or path proof, and never an entry in game ModData; Map's records of what the character saw
-- (`seen`) and the player's own marks (`user`) are the other provenances, and a consumer takes the ones it trusts.
local Wants = require "SecondNature/Core/Items/Wants"
local ContainerKey = require "SecondNature/Core/Items/ContainerKey"
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Hints = { PROV = "hint" }
local MAX_PER_KIND, MAX_ORIGINS, TTL_MS = 4, 4, 2*60*60*1000
local fixtures = {restroom=true, hygiene=true, water=true}
local supplies = {literature=true, food=true, pain=true, water=true}
-- A registered want (Wants.lua) is a supply kind like the rest.
local function isSupply(kind) return supplies[kind] == true or Wants.get(kind) ~= nil end

-- (Times are milliseconds of the clock, past Num.LIMIT: only NaN and infinity are not readings.)
local function finite(n) return Num.number(n) end

local function static(target,kind)
    if type(target) ~= "table" or not target.object or not target.square
            or target.item or target.ground or target.unknown or target.vehicle then return false end
    kind=kind or target.kind
    if target.container then return isSupply(kind) and not target.part end
    return fixtures[kind] and (not target.part or target.part == target.object)
end

local function property(props, key)
    local value = props and props:get(key)
    return type(value) == "string" and value or false
end

local function signature(object, square)
    -- Both doors/fixtures and decoration can be listed as IsoObject. The caller's
    -- fresh native-kind probe must still recognize this one on every resolution.
    if not object or not instanceof(object,"IsoObject") or instanceof(object,"IsoMovingObject")
            or instanceof(object,"IsoWorldInventoryObject") or object:getSquare() ~= square
            or object:getMasterObject() ~= object then return end
    local sprite = object:getSprite()
    local tile = sprite and sprite:getName()
    local className = object:getObjectName()
    if type(tile) ~= "string" or tile == "" or type(className) ~= "string" or className == "" then return end
    local props = sprite:getProperties()
    return tile, className, property(props,"GroupName"), property(props,"Facing")
end

local function matches(h, object, square)
    local tile, className, group, facing = signature(object,square)
    return tile == h.tile and className == h.className and group == h.group and facing == h.facing
end

local function fresh(at, now)
    return finite(at) and now >= at and now-at < TTL_MS
end

local function bucket(memory, kind, now)
    local records = memory[kind]
    if not records then return end
    for i=#records,1,-1 do
        local h = records[i]
        if not fresh(h.at,now) then
            table.remove(records,i)
        elseif h.times then
            for j=#h.times,1,-1 do
                if not fresh(h.times[j].at,now) then table.remove(h.times,j) end
            end
            if #h.times == 0 then h.times = nil end
        end
    end
    return records
end

local function unique(hint, square)
    local objects, match = square:getObjects()
    for i=0,objects:size()-1 do
        local object = objects:get(i)
        if matches(hint,object,square) then
            if match then return end -- no persistent ID; never guess between twins
            match=object
        end
    end
    return match
end

local function storageTarget(kind,container)
    if not isSupply(kind) or not container or not ContainerKey.fixture(container) then return end
    local object=container:getParent()
    local square=object and object:getSquare()
    if square then return {kind=kind,object=object,square=square,container=container} end
end

function Hints.storageTarget(kind,container)
    local ok,target=pcall(storageTarget,kind,container)
    if ok then return target end
end

-- Capture the exact, fixed storage source before the native pickup. It is not
-- a success receipt and is never itself saved to survivor or world data.
function Hints.supplyTarget(kind,item)
    local ok,target=pcall(function() return storageTarget(kind,item and item:getContainer()) end)
    if ok then return target end
end

local function liveStorage(target)
    if not static(target) or not target.container then return false end
    local object,square=target.object,target.square
    local cell=getCell()
    if not cell or cell:getGridSquare(square:getX(),square:getY(),square:getZ())~=square
            or not square:getObjects():contains(object) then return false end
    local key=ContainerKey.fixture(target.container)
    local hint=target.scoutHint
    return key~=nil and (not hint or key==hint.key)
end

function Hints.liveStorage(target)
    local ok,result=pcall(liveStorage,target)
    return ok and result==true
end

local function coordinate(n) return Num.integer(n, -math.huge, math.huge) end

local function originIs(t,x,y,z) return t.x == x and t.y == y and t.z == z end

local function recordTime(h, sample, now)
    if type(sample) ~= "table" or not coordinate(sample.x) or not coordinate(sample.y)
            or sample.z ~= h.z or not finite(sample.ms) or sample.ms <= 0 then return end
    h.times = h.times or {}
    for i=#h.times,1,-1 do
        if originIs(h.times[i],sample.x,sample.y,sample.z) then table.remove(h.times,i) end
    end
    table.insert(h.times,1,{x=sample.x,y=sample.y,z=sample.z,ms=sample.ms,at=now})
    if #h.times > MAX_ORIGINS then table.remove(h.times) end
end

local function timeFor(h,x,y,z)
    if not h.times then return end
    for _,t in ipairs(h.times) do
        if originIs(t,x,y,z) then return t.ms end
    end
end

local function remember(memory,target,now,sample)
    if type(memory) ~= "table" or not finite(now) or not static(target) then return false end
    local kind, object, square, cell = target.kind, target.object, target.square, getCell()
    local x,y,z = square:getX(),square:getY(),square:getZ()
    if not cell or cell:getGridSquare(x,y,z) ~= square then return false end
    local tile, className, group, facing = signature(object,square)
    if not tile then return false end
    local hint = {prov=Hints.PROV,x=x,y=y,z=z,tile=tile,className=className,group=group,facing=facing,at=now}
    if target.container then
        -- A shelf is remembered by its container key (a twin on its square, or anything not a fixed object, has none).
        hint.key=ContainerKey.fixture(target.container)
        if not hint.key then return false end
        -- The slot and type the key says, kept readable beside it.
        local parsed=ContainerKey.parse(hint.key)
        hint.slot,hint.containerType=parsed.slot,parsed.containerType
    elseif unique(hint,square) ~= object then return false end
    local records = bucket(memory,kind,now) or {}
    memory[kind] = records
    for i=#records,1,-1 do
        local h=records[i]
        if h.x==x and h.y==y and h.z==z and h.tile==tile and h.className==className and h.group==group
                and h.facing==facing and h.key==hint.key then
            hint.times=h.times
            table.remove(records,i)
        end
    end
    recordTime(hint,sample,now)
    table.insert(records,1,hint)
    if #records > MAX_PER_KIND then table.remove(records) end
    return true
end

-- target is the already-confirmed fixed fixture, or its exact fixed container.
-- A water fixture may have .part == .object (canonical water adapter);
-- movable item, vehicle, corpse and loose floor targets are excluded. A successful
-- round trip can supply {x,y,z,ms}, measured at the exact training tile. An
-- adjacent use without a sample keeps, but does not refresh, older timings.
function Hints.remember(memory,target,now,sample)
    local ok, result = pcall(remember,memory,target,now,sample)
    return ok and result == true
end

local function closer(d,at,oldD,oldAt)
    return not oldD or d < oldD or (d == oldD and at > oldAt)
end

local function choose(memory, kind, currentSquare, radius, now, resolve, prefer)
    if type(memory) ~= "table" or (not fixtures[kind] and not isSupply(kind)) or not currentSquare or not finite(radius) or radius < 0
            or not finite(now) or type(resolve) ~= "function" then return end
    local records = bucket(memory,kind,now)
    local cell = records and #records>0 and getCell()
    if not cell then return end
    local x,y,z = currentSquare:getX(),currentSquare:getY(),currentSquare:getZ()
    if cell:getGridSquare(x,y,z) ~= currentSquare then return end
    local nearest, nearestD, nearestAt, nearestMs
    local fastest, fastestD, fastestAt, fastestMs
    local latest, latestD, latestAt
    local i=1
    while i<=#records do
        local h=records[i]
        local d=Geom.dist2(x,y,h.x,h.y)
        local remove
        if h.z==z and d<=radius*radius and (h.key==nil or not latest) then
            local square = cell:getGridSquare(h.x,h.y,h.z)
            -- An unloaded/unknown tile is not evidence that the fixture is gone.
            if square then
                local container, object
                if h.key then
                    container=ContainerKey.resolve(nil,h.key,{unique=true})
                    object=container and container:getParent()
                else object=unique(h,square) end
                if not object then
                    remove=true -- loaded but removed/replaced/ambiguous
                else
                    local checked, candidate, obsolete = pcall(resolve,kind,object,square,container,h.key)
                    if checked and not candidate and obsolete==true then remove=true end
                    if checked and static(candidate,kind) and candidate.object==object and candidate.square==square
                            and candidate.container==container and (not candidate.kind or candidate.kind==kind)
                            and object:getSquare()==square and cell:getGridSquare(h.x,h.y,h.z)==square
                            and square:getObjects():contains(object)
                            and (not container or ContainerKey.fixture(container)==h.key) then
                        candidate.scoutHint=h
                        if container then
                            latest,latestD,latestAt=candidate,d,h.at
                        else
                            local ms = timeFor(h,x,y,z)
                            local ahead
                            if nearest and prefer then ahead=prefer(candidate,nearest) end
                            -- A strictly preferred candidate starts a new tie group.
                            -- Only comparable fixtures can use measured travel time.
                            if ahead==true then nearestD,nearestMs,fastestMs=nil,nil,nil end
                            if ahead~=false and closer(d,h.at,nearestD,nearestAt) then
                                nearest,nearestD,nearestAt,nearestMs = candidate,d,h.at,ms
                            end
                            if ahead~=false and ms and (not fastestMs or ms < fastestMs
                                    or (ms == fastestMs and closer(d,h.at,fastestD,fastestAt))) then
                                fastest,fastestD,fastestAt,fastestMs = candidate,d,h.at,ms
                            end
                        end
                    end
                end
            end
        end
        if remove then table.remove(records,i) else i=i+1 end
    end
    -- A travel-time comparison cannot displace a nearer, unmeasured fixture.
    -- If nearest was measured, only other comparable measurements compete.
    if nearestMs then nearest,nearestD,nearestAt=fastest,fastestD,fastestAt end
    local first
    if latest and nearest and prefer then first=prefer(latest,nearest) end
    if latest and (first==true or (first==nil and (not nearest or latestAt>=nearestAt))) then return latest,latestD end
    return nearest,nearestD
end

-- resolve(kind, liveObject, liveSquare, liveContainer, containerKey) returns a new native
-- candidate (or nil for permission/usability). Only explicit, confirmed obsolete
-- stock returns a second true. No routes get saved, replayed
-- or assumed. Revalidate the returned exact object normally on arrival.
function Hints.choose(memory,kind,currentSquare,radius,now,resolve,prefer)
    local ok, target, distance = pcall(choose,memory,kind,currentSquare,radius,now,resolve,prefer)
    if ok then return target,distance end
end

-- Remove only the exact recalled record that failed a later live check.
function Hints.forget(memory,target)
    local records=type(memory)=="table" and target and memory[target.kind]
    if not records or not target.scoutHint then return end
    for i=#records,1,-1 do
        if records[i]==target.scoutHint then table.remove(records,i); return end
    end
end

-- What a visit to a container decided, kept for this session only (never saved, and gone
-- when the container is: a reload makes a new container object). The game never says a
-- multiplayer container is empty, so "looked empty" is a decision with a time to look
-- again, not proof (a server's own Lua can add items without sending them): the first
-- empty look is checked once more later, the second stands. Anything in it, or a
-- different sprite, type, slot or square (the key says all of those), ends the verdict.
local RECHECK_MS, FINAL_LOOKS = 10 * 60 * 1000, 2

function Hints.lookedEmpty(memory, key, container, now)
    if type(memory) ~= "table" or type(key) ~= "string" or not container or not finite(now) then return false end
    memory.verdicts = memory.verdicts or {}
    local old = memory.verdicts[key]
    if old and old.container ~= container then old = nil end
    local looks = (old and old.looks or 0) + 1
    memory.verdicts[key] = {prov = Hints.PROV, container = container, at = now, looks = looks,
        recheckAt = looks < FINAL_LOOKS and now + RECHECK_MS or nil}
    return true
end

-- "empty": decided, never a target; "recheck": looked empty once, a second look is due;
-- "looked": looked empty, not yet due; nil: no verdict (or one that no longer holds).
function Hints.verdict(memory, key, container, now)
    local record = type(memory) == "table" and memory.verdicts and memory.verdicts[key]
    -- Another container under the same key (two on one tile with no way to tell them apart, or a
    -- reloaded one) has no verdict of its own, and does not end this one's.
    if not record or record.container ~= container then return nil end
    local items = container.getItems and container:getItems()
    if not finite(now) or now < record.at or not items or items:size() > 0 then
        memory.verdicts[key] = nil
        return nil
    end
    if not record.recheckAt then return "empty", record end
    if now >= record.recheckAt then return "recheck", record end
    return "looked", record
end

function Hints.forgetVerdict(memory, key)
    if type(memory) == "table" and memory.verdicts then memory.verdicts[key] = nil end
end

return Hints
