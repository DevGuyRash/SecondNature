-- Hauling logs (plan 4.9 and 5.1): the logs lying inside the roaming circle are brought to its origin, a load at a time, and
-- put in the origin's nearest permitted container with room, else on the origin's floor. A load never takes the survivor
-- past what it can carry (getMaxWeight): the game hurts the hands and arms of one carrying well past it (0.27.0's carry check).
-- Each pick-up is a walk beside the logs and the game's own pick-up (Core/Items/Transfer.grab); the logs of several squares make one
-- load until the next would not fit, then one walk to the origin puts them all down.
--
-- The game, in short: a log (Base.Log) weighs 9; tied stacks of 2, 3 and 4 weigh 6, 9 and 12 (scripts/generated/items). A
-- square's floor holds 50 of weight (ISDropWorldItemAction:isValid). No step pays XP.
--
-- The receipt holds the ids of the logs being carried: a stop, danger or a load puts them down at the survivor's feet.
local Chores = require "SecondNature/Autopilot/Chores"
local Find = require "SecondNature/Core/Items/Find"
local Transfer = require "SecondNature/Core/Items/Transfer"
local Roam = require "SecondNature/Autopilot/Roam"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Grid = require "SecondNature/Autopilot/Grid"
local Storage = require "SecondNature/Autopilot/Storage"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"

local Hauling = {}
Hauling.types = {["Base.Log"] = true, ["Base.LogStacks2"] = true, ["Base.LogStacks3"] = true, ["Base.LogStacks4"] = true}
-- Logs this close to the origin (tiles each way, on its floor) are home already; containers this close take the load.
Hauling.home, Hauling.reach = 2, 3
-- What a square's floor holds (ISDropWorldItemAction:isValid), and how long a look at the circle is kept (ms).
Hauling.floorLimit, Hauling.lookMs = 50, 3000

local function weightOf(item) return Num.of(Safe.call(item, "getActualWeight") or Safe.call(item, "getWeight"), 0) end

local function isLog(item) return item ~= nil and Hauling.types[Safe.call(item, "getFullType")] == true end

-- The logs lying in the circle, away from the origin and not in someone else's safehouse, as {item, world, square, x, y, z}.
function Hauling.scan(player, origin)
    return Roam.cached("logs", player, origin, Hauling.lookMs, function()
        local logs = {}
        Roam.squares(origin, function(square, x, y, z)
            if z == origin.z and math.abs(x - origin.x) <= Hauling.home and math.abs(y - origin.y) <= Hauling.home then return end
            if not Find.permitted(player, square) then return end
            for _, world in ipairs(Tables.list(Safe.call(square, "getWorldObjects"))) do
                local item = Safe.call(world, "getItem")
                if isLog(item) then logs[#logs + 1] = {item = item, world = world, square = square, x = x, y = y, z = z, weight = weightOf(item), key = x .. ":" .. y .. ":" .. z} end
            end
        end)
        return logs
    end)
end

-- The logs this plan has not had to leave (a square it could not get to is left for the rest of the plan).
local function open(plan, logs)
    if not (plan and plan.roamFailed) then return logs end
    local out = {}
    for _, row in ipairs(logs) do if not Roam.failed(plan, row.key) then out[#out + 1] = row end end
    return out
end

-- The logs this chore picked up that the survivor still carries (by the ids on its receipt).
function Hauling.carried(player)
    local record = Receipt.get(player, "haul")
    local ids, out = {}, {}
    for _, id in ipairs(record and record.logs or {}) do ids[id] = true end
    local items = player:getInventory():getItems()
    for index = 0, items:size() - 1 do
        local item = items:get(index)
        if ids[Chores.idOf(item)] then out[#out + 1] = item end
    end
    return out
end

function Hauling.count(ctx)
    local origin = Roam.origin(ctx.player, ctx.state)
    if not origin then return 0 end
    local logs = open(ctx.plan, Hauling.scan(ctx.player, origin))
    return #logs + (#Hauling.carried(ctx.player) > 0 and 1 or 0)
end

-- No logs inside the circle: how far the nearest one outside is, looked for on loaded ground only when asked (kept 10 s).
local function outsideText(player, origin)
    local tiles = Roam.cached("logs-outside", player, origin, 10000, function()
        return Roam.nearestOutside(origin, function(square)
            for _, world in ipairs(Tables.list(Safe.call(square, "getWorldObjects"))) do if isLog(Safe.call(world, "getItem")) then return true end end
            return false
        end) or false
    end)
    if tiles then return "No logs inside the roaming area: the nearest " .. Roam.outside("log", tiles) end
    return "No logs lying inside the roaming area"
end

function Hauling.nothing(player, state)
    local origin = Roam.origin(player, state)
    if not origin then return "No logs lying inside the roaming area" end
    if state and state.plan and #Hauling.scan(player, origin) > 0 then return "The logs left inside the roaming area could not be reached" end
    return outsideText(player, origin)
end

-- Whether this much more weight keeps the survivor within what it can carry, and has room in the main inventory.
local function fits(player, item, extra)
    local limit = Num.of(Safe.call(player, "getMaxWeight"), 0)
    local carried = Num.of(Safe.call(player, "getInventoryWeight"), 0)
    if limit > 0 and carried + extra + weightOf(item) > limit then return false end
    return Safe.call(player:getInventory(), "hasRoomFor", player, item) ~= false
end

-- Containers that take no logs: stoves, fires and fridges.
local function cooks(object, container)
    if instanceof(object, "IsoStove") or instanceof(object, "IsoFireplace") or instanceof(object, "IsoBarbecue") then return true end
    local kind = tostring(Safe.call(container, "getType") or "")
    return kind:find("fridge", 1, true) ~= nil or kind:find("freezer", 1, true) ~= nil
end

-- Where the load goes: the origin's nearest permitted container with room for all of it, else squares of the origin's floor
-- (the origin's own first, then the eight around it) with room under 50 of weight. Nil when there is no room anywhere.
-- floorOnly: only the floor (a stop puts the logs down where the survivor stands).
function Hauling.dropPlace(player, origin, items, floorOnly)
    local cell = getCell and getCell()
    if not cell or #items == 0 then return nil end
    local total = 0
    for _, item in ipairs(items) do total = total + weightOf(item) end
    local best, bestAway
    local reach = floorOnly and -1 or Hauling.reach -- (an empty range: no container)
    for x = origin.x - reach, origin.x + reach do
        for y = origin.y - reach, origin.y + reach do
            local square = cell:getGridSquare(x, y, origin.z)
            if square and Find.permitted(player, square) then
                for _, object in ipairs(Tables.list(Safe.call(square, "getObjects"))) do
                    local container = Safe.call(object, "getContainer")
                    if container and not instanceof(object, "IsoWorldInventoryObject") and not cooks(object, container)
                            and Safe.call(container, "isItemAllowed", items[1]) ~= false and Safe.call(container, "hasRoomFor", player, total) == true then
                        local away = Geom.dist2(origin.x, origin.y, x, y)
                        if not bestAway or away < bestAway then best, bestAway = {container = container, square = square}, away end
                    end
                end
            end
        end
    end
    if best then return best end
    local here = cell:getGridSquare(origin.x, origin.y, origin.z)
    if not here or not Find.permitted(player, here) then return nil end
    local spots, room = {}, {}
    local candidates = {here}
    for dx = -1, 1 do
        for dy = -1, 1 do
            local square = (dx ~= 0 or dy ~= 0) and cell:getGridSquare(origin.x + dx, origin.y + dy, origin.z)
            if square and Find.permitted(player, square) and not Safe.call(here, "isBlockedTo", square) then candidates[#candidates + 1] = square end
        end
    end
    for _, square in ipairs(candidates) do room[square] = Hauling.floorLimit - Num.of(Safe.call(square, "getTotalWeightOfItemsOnFloor"), 0) end
    for _, item in ipairs(items) do
        local placed
        for _, square in ipairs(candidates) do
            if room[square] >= weightOf(item) then
                room[square] = room[square] - weightOf(item)
                placed = square
                break
            end
        end
        if not placed then return nil end
        spots[#spots + 1] = {item = item, square = placed}
    end
    return {floor = here, spots = spots}
end

function Hauling.choose(ctx)
    local player = ctx.player
    local origin = Roam.origin(player, ctx.state)
    if not origin then return nil, "No roaming origin" end
    local carried = Hauling.carried(player)
    local logs = open(ctx.plan, Hauling.scan(player, origin))
    local px, py = Num.of(player:getX(), 0), Num.of(player:getY(), 0)
    Sort.sort(logs, function(a, b) return Geom.dist2(px, py, a.x, a.y) < Geom.dist2(px, py, b.x, b.y) end)
    -- The nearest square with a log that still fits: every log there that fits, one after another.
    local heaviest
    for _, row in ipairs(logs) do
        if fits(player, row.item, 0) then
            local load, extra = {}, 0
            for _, other in ipairs(logs) do
                if other.square == row.square and fits(player, other.item, extra) then
                    load[#load + 1] = other
                    extra = extra + other.weight
                end
            end
            return {kind = "fetch", square = row.square, logs = load, key = row.key,
                label = "Fetch " .. #load .. (#load == 1 and " log" or " logs") .. " from " .. row.x .. ", " .. row.y}
        end
        heaviest = heaviest or row
    end
    if #carried > 0 then
        local place = Hauling.dropPlace(player, origin, carried)
        if not place then return nil, "No room for the logs at the roaming origin: its containers and floor are full" end
        return {kind = "drop", origin = origin, place = place, items = carried,
            label = "Bring " .. #carried .. (#carried == 1 and " log" or " logs") .. " to the roaming origin"
                .. (place.container and " and put them away" or "")}
    end
    if heaviest then
        return nil, "A log (" .. heaviest.weight .. ") would take the survivor past what it can carry ("
            .. string.format("%.1f", Num.of(Safe.call(player, "getInventoryWeight"), 0)) .. " of " .. Num.of(Safe.call(player, "getMaxWeight"), 0) .. ")"
    end
    return nil, Hauling.nothing(player, ctx.state)
end

-- Putting carried logs down where they were chosen to go (the drop step), or at the survivor's feet (the restore).
local function putDown(player, spots)
    for _, spot in ipairs(spots) do
        local x, y, z = 0.5, 0.5, 0
        if ISTransferAction and ISTransferAction.GetDropItemOffset then x, y, z = ISTransferAction.GetDropItemOffset(player, spot.square, spot.item) end
        ISTimedActionQueue.add(Transfer.place(player, spot.item, spot.square, x, y, z))
    end
end

-- The receipt keeps the ids of the logs being carried, written before they move.
function Hauling.capture(ctx, setup, previous)
    local ids, seen = {}, {}
    for _, id in ipairs(previous and previous.logs or {}) do
        if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
    end
    if setup.kind == "fetch" then
        for _, row in ipairs(setup.logs) do
            local id = Chores.idOf(row.item)
            if id and not seen[id] then seen[id] = true; ids[#ids + 1] = id end
        end
    end
    return {v = 1, startedAt = ctx.now or 0, logs = ids}
end

-- The ids still carried are all the receipt keeps once a batch is over.
local function prune(player)
    local record = Receipt.get(player, "haul")
    if not record then return end
    local kept = {}
    for _, item in ipairs(Hauling.carried(player)) do kept[#kept + 1] = Chores.idOf(item) end
    record.logs = kept
    Receipt.save(player, "haul", record)
end

function Hauling.step(ctx, setup)
    local player, plan = ctx.player, ctx.plan
    local inventory = player:getInventory()
    local function held(item) return inventory:contains(item) end
    if setup.kind == "fetch" then
        local function picked()
            local n = 0
            for _, row in ipairs(setup.logs) do if held(row.item) then n = n + 1 end end
            return n
        end
        return {phase = "haul", message = setup.label .. ".", unitMs = 20000,
            queue = function()
                if not luautils.walkAdj(player, setup.square, true) then return end
                for _, row in ipairs(setup.logs) do ISTimedActionQueue.add(Transfer.grab(player, row.item, row.world, 50)) end
            end,
            progress = function() return Roam.motion(player) + picked() * 1e11 end,
            -- What it picked up is not hauled until it is put down at the origin: the card counts deliveries.
            units = function() return 0 end,
            -- A square it could not get a log from is left for the rest of the plan (Roam.miss), and the others are still worked.
            done = function(cut)
                Roam.forget("logs")
                if picked() < 1 then setup.left = Roam.miss(plan, setup.key, cut) end
                prune(player)
            end,
            settled = function()
                if picked() < 1 and not setup.left then return false, "no log was picked up" end
                return true
            end}
    end
    local place = setup.place
    local function delivered()
        local n = 0
        for _, item in ipairs(setup.items) do if not held(item) then n = n + 1 end end
        return n
    end
    return {phase = "haul", message = setup.label .. ".", unitMs = 20000,
        queue = function()
            if place.container then
                if not luautils.walkAdj(player, place.square, true) then return end
                for _, item in ipairs(setup.items) do
                    ISTimedActionQueue.add(Transfer.move(player, item, inventory, place.container))
                end
            else
                if player:getSquare() ~= place.floor then ISTimedActionQueue.add(ISWalkToTimedAction:new(player, place.floor)) end
                putDown(player, place.spots)
            end
        end,
        progress = function() return Roam.motion(player) + delivered() * 1e11 end,
        units = delivered,
        done = function()
            Roam.forget("logs")
            -- What a hauled log feeds (Carpentry's sawing) may ride on it: what the plan brought is the plan's own (Chain).
            if plan then
                plan.made, plan.madeBy = plan.made or {}, plan.madeBy or {}
                for _, item in ipairs(setup.items) do
                    if not held(item) then
                        local kind = item:getFullType()
                        plan.made[kind] = (plan.made[kind] or 0) + 1
                        plan.madeBy[kind] = "haul"
                    end
                end
            end
            prune(player)
        end,
        settled = function()
            if delivered() < 1 then return false, "no log was put down at the roaming origin" end
            return true
        end}
end

-- A stop, danger or a load with logs carried: they are put down at the survivor's feet (and the squares around), nothing lost.
function Hauling.restore(ctx, record, options)
    if options and options.quick then return nil end
    local player = ctx.player
    local carried = Hauling.carried(player)
    if #carried == 0 then return nil end
    local here = player:getSquare()
    if not here then return nil end
    local place = Hauling.dropPlace(player, {x = here:getX(), y = here:getY(), z = here:getZ()}, carried, true)
    local spots = place and place.spots
    if not spots then return {phase = "haul-restore", key = "drop", kind = "drop", blocked = "there is no room to put the logs down here"} end
    return {phase = "haul-restore", key = "drop", kind = "drop", message = "Putting down the logs it was hauling.",
        queue = function() putDown(player, spots) end}
end

function Hauling.settleRestore(ctx, record)
    record.logs = {}
    for _, item in ipairs(Hauling.carried(ctx.player)) do record.logs[#record.logs + 1] = Chores.idOf(item) end
end

return Hauling
