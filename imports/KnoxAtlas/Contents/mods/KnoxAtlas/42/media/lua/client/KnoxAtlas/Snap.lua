local Util = require "KnoxAtlas/Util"
-- Turns live game objects into plain tables for the log. Read-only, and every
-- accessor is nil-checked because Java errors inside pcall are expensive.
local Log = require "KnoxAtlas/Log"
local Snap = {}

local function r1(v) return v and math.floor(v * 10 + 0.5) / 10 end

function Snap.square(sq)
    if not sq then return nil end
    local room = sq:getRoom()
    local building = sq:getBuilding()
    local def = building and building:getDef()
    return { x = sq:getX(), y = sq:getY(), z = sq:getZ(), room = room and room:getName(),
        building = def and def:getIDString(), outside = sq:isOutside(), zone = sq:getZone() and sq:getZone():getType() }
end

function Snap.item(item)
    if not item then return nil end
    return { type = item:getFullType(), id = item:getID(), kg = r1(item:getUnequippedWeight()) }
end

function Snap.object(o)
    if not o then return nil end
    local sprite = o.getSprite and o:getSprite()
    return { class = o.getObjectName and o:getObjectName(), sprite = sprite and sprite:getName(), index = o.getObjectIndex and o:getObjectIndex() }
end

-- Whether a line at this level (D, I, W or E) would be written at all (Log.write), so that a caller can leave out making what
-- only that line holds.
function Snap.wanted(level)
    if level == "E" then return true end
    return Log.enabled and (level ~= "D" or Log.detailed) or false
end

-- Counts by type, largest first, so a line stays readable for a full crate. `counts` is what the caller has counted already
-- ({ [type] = n }, as Watch reads a container): the list is not read again for it.
function Snap.contents(container, limit, counts)
    local order = {}
    if counts then
        for t in pairs(counts) do order[#order + 1] = t end
    else
        local items = container:getItems()
        counts = {}
        for i = 0, items:size() - 1 do
            local t = items:get(i):getFullType()
            if not counts[t] then counts[t] = 0 order[#order + 1] = t end
            counts[t] = counts[t] + 1
        end
    end
    Util.sort(order, function(a, b)
        if counts[a] ~= counts[b] then return counts[a] > counts[b] end
        return a < b
    end)
    local out = {}
    for i = 1, math.min(#order, limit or 30) do out[order[i]] = counts[order[i]] end
    return out, #order
end

-- `counts` and `n` (how many items), when the caller has them from the same look at the container: see Snap.contents.
function Snap.container(c, limit, counts, n)
    if not c then return nil end
    local parent = c:getParent()
    local contents, kinds = Snap.contents(c, limit, counts)
    local out = { type = c:getType(), items = counts and n or c:getItems():size(), kinds = kinds, contents = contents,
        kg = r1(c:getContentsWeight()), capacity = c:getCapacity(), explored = c:isExplored(), looted = c:isHasBeenLooted(),
        parent = Snap.object(parent), square = Snap.square(c:getSourceGrid()) }
    local holder = c:getContainingItem()
    if holder then out.inside = Snap.item(holder) end
    local part = c:getVehiclePart()
    if part then out.part = part:getId() end
    return out
end

function Snap.vehicle(v)
    if not v then return nil end
    local tank = v:getPartById("GasTank")
    return { script = v:getScriptName(), x = r1(v:getX()), y = r1(v:getY()), kmh = r1(v:getCurrentSpeedKmHour()),
        fuel = tank and r1(tank:getContainerContentAmount()), tank = tank and tank:getContainerCapacity(),
        engine = v:isEngineRunning(), key = v:getKeyId(), towing = v:getVehicleTowing() and v:getVehicleTowing():getScriptName() }
end

local function queue(player)
    if not ISTimedActionQueue then return nil end
    local q = ISTimedActionQueue.getTimedActionQueue(player)
    if not q or not q.queue or #q.queue == 0 then return nil end
    local names = {}
    for i = 1, math.min(#q.queue, 8) do names[i] = q.queue[i].Type or "?" end
    return names
end

function Snap.player(p)
    p = p or (getPlayer and getPlayer())
    if not p then return nil end
    local hand, off = p:getPrimaryHandItem(), p:getSecondaryHandItem()
    return { x = r1(p:getX()), y = r1(p:getY()), z = p:getZ(), square = Snap.square(p:getCurrentSquare()),
        vehicle = Snap.vehicle(p:getVehicle()), moving = p:isPlayerMoving(), running = p:isRunning(), sneaking = p:isSneaking(),
        aiming = p:isAiming(), asleep = p:isAsleep(), dead = p:isDead(), queue = queue(p),
        hand = hand and hand:getFullType(), off = off and off:getFullType(),
        kg = r1(p:getInventoryWeight()), maxKg = p:getMaxWeight(), health = r1(p:getBodyDamage():getOverallBodyHealth()) }
end

-- What the UI is doing right now, used with every intent and fault.
function Snap.ui()
    local map = ISWorldMap_instance
    local open = map ~= nil and map:isVisible()
    local out = { map = open, paused = isGamePaused() }
    if open then
        out.center = { math.floor(map.mapAPI:getCenterWorldX()), math.floor(map.mapAPI:getCenterWorldY()) }
        out.zoom = r1(map.mapAPI:getZoomF())
        out.tool = map.symbolsUI and map.symbolsUI.currentTool and true or nil
    end
    return out
end

-- Other modules add their own state here: Snap.extra.name = function() ... end
Snap.extra = {}

function Snap.state()
    local out = { player = Snap.player(), ui = Snap.ui() }
    for name, fn in pairs(Snap.extra) do
        local ok, value = pcall(fn)
        if ok then out[name] = value else out[name] = "unavailable: " .. tostring(value) end
    end
    return out
end

Log.snapshot = Snap.state

return Snap
