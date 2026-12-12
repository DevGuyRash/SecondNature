-- Observe stock local actions without owning, queuing, changing or cancelling them.
-- A start identifies the survivor's property. A finish only opens a short window
-- for the two inventory views to agree; it is not a placement receipt.
local Body = require "SecondNature/Core/Body/Body"
local Clock = require "SecondNature/Core/Runtime/Clock"
local ContainerKey = require "SecondNature/Core/Items/ContainerKey"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Locations = require "SecondNature/Core/World/Memory/Locations"
local Log = require "SecondNature/Core/Runtime/Log"
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Tables = require "SecondNature/Core/Lang/Tables"
local Toast = require "SecondNature/Core/UI/Toast"
local Transfer = require "SecondNature/Core/Items/Transfer"

local SetDown = {}
local log = Log.module("logistics")
local LIMIT, SETTLE_MS, CHECK_MS = 128, 5000, 150
-- Items the pending list could not follow: each gets its own JSONL row up to this many per window, the rest are counted.
local OVERFLOW_ROWS, OVERFLOW_MS = 32, 60000
-- The stock actions a manual drop queues. Only these carry a protection read before the stock menu detached the item.
local DROPS = {ISInventoryTransferAction = true, ISDropWorldItemAction = true, ISDropVehicleItemAction = true}
-- Reasons that say the check did not happen, not what protects the item.
local UNSURE = {["Protection unavailable"] = true, ["Protection could not be checked"] = true,
    ["Item missing"] = true, ["Item is missing"] = true, ["Item left inventory"] = true}

local bursts = {}

-- What world cleanup does about a floor row, as far as the client could read it. Never a promise.
local function hoursText(hours)
    local text = hours == math.floor(hours) and string.format("%d", hours) or string.format("%.1f", hours)
    return text .. (hours == 1 and " hour" or " hours")
end

local function cleanupText(row)
    if row.location ~= "floor" then return nil end
    local state = row.cleanup
    if state == "eligible" then
        local hours = Num.of(row.removalHours)
        return hours and ("World cleanup may remove it after about " .. hoursText(hours))
            or "World cleanup may remove it"
    elseif state == "exempt" then return "It is exempt from world cleanup"
    elseif state == "disabled" then return "World cleanup appears to be off"
    elseif state == "outside_policy" then return "The cleanup rule does not cover this kind"
    elseif state == "possible" then return "Cleanup status not verified"
    elseif state == "placement_requested" then return "Placement requested; cleanup status not verified" end
end

-- The card for a row, or nil when nothing here is worth interrupting for: a protection that could not be
-- read, or a cleanup status that could not be read, is not an alert on its own (the JSONL row keeps it).
local function cardOf(row)
    local sure = row.protection ~= nil and not UNSURE[row.protection]
    local eligible = row.location == "floor" and row.cleanup == "eligible" and Num.of(row.removalHours) ~= nil
    if not sure and not eligible then return nil end
    local place = string.format("%s at %d, %d, %d", row.location == "floor" and "Floor" or "Container", row.x, row.y, row.z)
    local cleanup = cleanupText(row)
    return {brand = "Second Nature", title = sure and "Protected item set down" or "Item set down",
        detail = row.protection and (row.item .. " (" .. row.protection .. ")") or row.item,
        note = cleanup and (place .. ". " .. cleanup) or place, theme = "warn", status = "stopped"}
end

-- Past the Toast queue's room, a burst folds into this module's last card that is still waiting (never the
-- one on screen, which is already laid out), as a count in its title. Every row is in the JSONL either way.
local function alert(num, card)
    local queue, burst = Toast.queue(num), bursts[num]
    local waiting = false
    if burst then
        for i, queued in ipairs(queue) do
            if queued == burst.card and i > 1 then waiting = true end
        end
        if not waiting then burst, bursts[num] = nil, nil end
    end
    if burst and #queue >= (tonumber(Toast.MAX) or 8) then
        if burst.more == 0 then burst.base = "Items set down" end
        burst.more = burst.more + 1
        burst.card.title = string.format("%s (+%d more)", burst.base, burst.more)
        return
    end
    if Toast.show(num, card) then bursts[num] = {card = card, base = card.title, more = 0} end
end

local function record(entry, scan)
    -- A drop of an equipped light is replaced by a new item in single player; the action knows which.
    local replacement
    local origin = entry.origin
    if entry.kind == "drop" and origin and not Safe.try(isClient) and origin.item ~= nil and origin.item ~= entry.item then
        replacement = origin.item
    end
    -- A vehicle drop's square follows the survivor while the action runs.
    local square = entry.kind == "vehicle" and origin and origin.dropSquare
    if square then
        local known = false
        for _, seen in ipairs(entry.squares) do known = known or seen == square end
        if not known then entry.squares[#entry.squares + 1] = square end
    end
    local row = Log.guard("logistics.location.confirm", Locations.confirm, entry, scan, replacement)
    if not row then return false end
    local body = entry.body
    log:jsonl("item.location", row, body.character)
    local card = cardOf(row)
    if card then alert(body.num, card) end
    return true
end

-- A pending item the module could not follow still leaves a bounded trace, never silence.
local function summarise(body)
    local over = body.setDownOverflow
    body.setDownOverflow = nil
    if over and over.skipped > 0 then
        log:jsonl("item.location.overflow", {skipped = over.skipped, listed = over.rows, windowMs = OVERFLOW_MS}, body.character)
    end
end

local function unobserved(body, item, why)
    local now = Clock.wallMs()
    local over = body.setDownOverflow
    if over and (now < over.at or now - over.at >= OVERFLOW_MS) then summarise(body); over = nil end
    if not over then over = {at = now, rows = 0, skipped = 0}; body.setDownOverflow = over end
    if over.rows >= OVERFLOW_ROWS then over.skipped = over.skipped + 1; return end
    over.rows = over.rows + 1
    log:jsonl("item.location.unobserved",
        {id = Num.of(Safe.call(item, "getID")), item = Safe.call(item, "getFullType"), reason = why}, body.character)
end

local function observe(action, kind, item, stamps)
    local player = action.character
    if not item or not Locations.seat(player) then return end
    local source = action.srcContainer or item:getContainer()
    local squares, box
    if kind == "transfer" then
        local dest = action.destContainer
        if not dest then return end
        if dest:getType() == "floor" then squares = Transfer.floorDestinations(player, action) else box = dest end
    elseif kind == "unequip" then squares = {player:getCurrentSquare()}
    elseif kind == "vehicle" then squares = {action.dropSquare}
    else squares = {action.sq or action.square} end
    local entry = Locations.expect(player, item, source, squares, box)
    if not entry then return end
    local row, body, now = entry.row, entry.body, Clock.wallMs()
    local list = body.setDowns or {}
    -- A new action for that same item supersedes any incomplete one, including
    -- the ordinary unequip immediately before a drop.
    for i = #list, 1, -1 do
        local old = list[i]
        if old.row.id == row.id then
            if old.action == action then return end
            if old.row.action == "unequip" and old.item == item and now <= old.untilAt then
                row.protection = old.row.protection
            end
            table.remove(list, i)
        end
    end
    local _, reason = Transfer.protected(player, item, false, action)
    -- A manual drop's own protection was read before the stock menu detached the item.
    local stamp = action._secondNatureProtection
    local menu = stamp and stamp.item == item and stamp.reason or stamps and stamps[item]
    row.action, row.protection = kind, menu or reason or row.protection
    if not box then row.cleanup = action.isPlaceItem and "placement_requested" or "possible" end
    entry.action, entry.untilAt, entry.kind, entry.origin = action, now + 120000, kind, action
    if #list == LIMIT then unobserved(body, table.remove(list, 1).item, "pending_limit") end
    list[#list + 1], body.setDowns = entry, list
end

-- Stock wipes absorbed actions. Read their pre-detach reasons before the merge
-- and apply them only to items that actually reached the head's queueList.
local function queuedReasons(action)
    local queue = ISTimedActionQueue.getTimedActionQueue(action.character)
    local reasons
    for _, pending in ipairs(queue.queue) do
        local stamp = pending._secondNatureProtection
        if stamp and pending.destContainer == action.destContainer and pending.srcContainer == action.srcContainer then
            reasons = reasons or {}
            reasons[stamp.item] = stamp.reason
        end
    end
    return reasons
end

local function merged(action, stamps)
    -- A stock transfer can absorb more items while running. Capture only items
    -- whose source and destination we can still verify before the actual move.
    local player = action.character
    if not action.queueList or not Locations.seat(player) then return end
    local leaving
    local count = 0
    for _, group in ipairs(action.queueList) do
        local items = type(group) == "table" and group.items or {group}
        for _, item in ipairs(items) do
            if count < LIMIT then
                observe(action, "transfer", item, stamps)
            else
                -- Beyond the batch there is no evidence to wait for; say so once per item instead of dropping it.
                if leaving == nil then
                    local dest = action.destContainer
                    leaving = dest ~= nil and not ContainerKey.owns(player, dest)
                        and ContainerKey.owns(player, action.srcContainer or Safe.call(item, "getContainer")) or false
                end
                local seen = action._secondNatureUnobserved
                if not seen then seen = {}; action._secondNatureUnobserved = seen end
                if leaving and item and not seen[item] then
                    seen[item] = true
                    unobserved(Body.of(player), item, "batch_limit")
                end
            end
            count = count + 1
        end
    end
end

local function finish(body, action, stopped)
    local list = body and body.setDowns
    if not list then return end
    local now, scan = Clock.wallMs(), {}
    for i = #list, 1, -1 do
        local entry = list[i]
        if entry.action == action then
            if now > entry.untilAt or record(entry, scan) or stopped then table.remove(list, i)
            else
                entry.action, entry.untilAt, entry.checkAt = nil, now + SETTLE_MS, now
            end
        end
    end
    if #list == 0 then body.setDowns = nil end
end

local function poll(body)
    local now = Clock.wallMs()
    local over = body.setDownOverflow
    if over and (now < over.at or now - over.at >= OVERFLOW_MS) then summarise(body) end
    local list, scan = body.setDowns, nil
    if not list then return end
    if Locations.seat(body.character) ~= body.num then body.setDowns = nil; return end
    for i = #list, 1, -1 do
        local entry = list[i]
        if now > entry.untilAt then table.remove(list, i)
        elseif entry.checkAt and now >= entry.checkAt then
            entry.checkAt = now + CHECK_MS
            scan = scan or {}
            if record(entry, scan) then table.remove(list, i) end
        end
    end
    if #list == 0 then body.setDowns = nil end
end

function SetDown.update(player)
    local body = Body.known(player)
    if body and (body.setDowns or body.setDownOverflow) then Log.guard("logistics.location.poll", poll, body) end
end

function SetDown.clear()
    bursts = {}
    for body in Body.all() do body.setDowns, body.itemLocations, body.setDownOverflow = nil, nil, nil end
end

local function watch(class, kind)
    if not class then return end
    local function wrap(name, fn)
        if class[name] then Hooks.wrap("logistics", class, name, fn, {id = "locations." .. kind .. "." .. name}) end
    end
    wrap("start", function(nextFn, self, ...)
        Log.guard("logistics.location.start", observe, self, kind, self.item)
        return nextFn(self, ...)
    end)
    if kind == "transfer" then
        wrap("checkQueueList", function(nextFn, self, ...)
            local stamps = Safe.try(queuedReasons, self)
            local out = Tables.pack(nextFn(self, ...))
            Log.guard("logistics.location.merge", merged, self, stamps)
            return unpack(out, 1, out.n)
        end)
    end
    local function endAction(stopped)
        return function(nextFn, self, ...)
            local body = Body.known(self.character)
            local out = Tables.pack(nextFn(self, ...))
            Log.guard("logistics.location.finish", finish, body, self, stopped)
            return unpack(out, 1, out.n)
        end
    end
    wrap("perform", endAction(false))
    wrap("stop", endAction(true))
end

-- The stock inventory menu takes attached gear off before it queues anything, so the item's protection is read
-- first. It is stamped on that exact item's own drop action as the action is queued (the game may start it inside
-- that very call) and nowhere else: a cancelled action takes its stamp with it, and the drop itself is untouched.
local function menuProtection(item, num)
    local player = Safe.try(getSpecificPlayer, num)
    if not item or not player or not Locations.seat(player) then return nil end
    if not ContainerKey.owns(player, Safe.call(item, "getContainer")) then return nil end
    local _, reason = Transfer.protected(player, item, false, nil)
    if reason and not UNSURE[reason] then return reason, player end
end

local function watchMenu()
    if not ISInventoryPaneContextMenu then Safe.try(require, "ISUI/ISInventoryPaneContextMenu") end
    local menu = ISInventoryPaneContextMenu
    if not (menu and menu.dropItem) then return end
    Hooks.wrap("logistics", menu, "dropItem", function(nextFn, item, num, ...)
        local reason, player = Log.guard("logistics.location.menu", menuProtection, item, num)
        if not reason or not (ISTimedActionQueue and ISTimedActionQueue.add) then return nextFn(item, num, ...) end
        local add = ISTimedActionQueue.add
        local function stamp(action, ...)
            if type(action) == "table" and DROPS[action.Type] and action.character == player and action.item == item
                    and action._secondNatureProtection == nil then
                action._secondNatureProtection = {item = item, reason = reason}
            end
            return add(action, ...)
        end
        local out = Tables.pack(Hooks.swap(ISTimedActionQueue, "add", stamp, nextFn, item, num, ...))
        if not out[1] then error(out[2], 0) end
        return unpack(out, 2, out.n)
    end, {id = "locations.menu.dropItem"})
end

function SetDown.install(app)
    Transfer.protector("logistics", function(player, item, removingBag, action)
        local session = Locations.seat(player) and app.of(player, true)
        if not session or session.warning then return true, "Protection unavailable" end
        return session.world:setDownProtection(item, removingBag, action)
    end)
    Hooks.lifecycle("logistics", "locations", SetDown.clear)
    if not ISDropWorldItemAction then Safe.try(require, "TimedActions/ISDropWorldItemAction") end
    if not ISDropVehicleItemAction then Safe.try(require, "TimedActions/ISDropVehicleItemAction") end
    watch(ISDropWorldItemAction, "drop")
    watch(ISDropVehicleItemAction, "vehicle")
    watch(ISInventoryTransferAction, "transfer")
    watch(ISUnequipAction, "unequip")
    watchMenu()
end

return SetDown
