-- Observe stock local actions without owning, queuing, changing or cancelling them.
-- A start identifies the survivor's property. A finish only opens a short window
-- for the two inventory views to agree; it is not a placement receipt.
local Body = require "SecondNature/Core/Body/Body"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Locations = require "SecondNature/Core/World/Memory/Locations"
local Log = require "SecondNature/Core/Runtime/Log"
local Safe = require "SecondNature/Core/Lang/Safe"
local Tables = require "SecondNature/Core/Lang/Tables"
local Toast = require "SecondNature/Core/UI/Toast"
local Transfer = require "SecondNature/Core/Items/Transfer"

local SetDown = {}
local log = Log.module("logistics")
local LIMIT, SETTLE_MS, CHECK_MS = 128, 5000, 150

local function record(entry, scan)
    local row = Log.guard("logistics.location.confirm", Locations.confirm, entry, scan)
    if not row then return false end
    local body = entry.body
    log:jsonl("item.location", row, body.character)
    if row.protection then
        local unsure = row.protection == "Protection unavailable" or row.protection == "Protection could not be checked"
        Toast.show(body.num, {brand = "Second Nature", title = unsure and "Item set down" or "Protected item set down",
            detail = row.item .. " (" .. row.protection .. ")",
            note = string.format("%s at %d, %d, %d", row.location == "floor" and "Floor" or "Container", row.x, row.y, row.z),
            theme = "warn", status = "stopped"})
    end
    return true
end

local function observe(action, kind, item)
    local player = action.character
    if not item or not Locations.seat(player) then return end
    local source = action.srcContainer or item:getContainer()
    local squares, box
    if kind == "transfer" then
        local dest = action.destContainer
        if not dest then return end
        if dest:getType() == "floor" then squares = Transfer.floorDestinations(player, action) else box = dest end
    elseif kind == "unequip" then squares = {player:getCurrentSquare()}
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
    row.action, row.protection = kind, reason or row.protection
    if not box then row.cleanup = action.isPlaceItem and "placement_requested" or "possible" end
    entry.action, entry.untilAt = action, now + 120000
    if #list == LIMIT then table.remove(list, 1) end
    list[#list + 1], body.setDowns = entry, list
end

local function merged(action)
    -- A stock transfer can absorb more items while running. Capture only items
    -- whose source and destination we can still verify before the actual move.
    if not action.queueList or not Locations.seat(action.character) then return end
    local count = 0
    for _, group in ipairs(action.queueList) do
        local items = type(group) == "table" and group.items or {group}
        for _, item in ipairs(items) do
            if count >= LIMIT then return end
            observe(action, "transfer", item)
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
    local list, now, scan = body.setDowns, Clock.wallMs(), nil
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
    if body and body.setDowns then Log.guard("logistics.location.poll", poll, body) end
end

function SetDown.clear()
    for body in Body.all() do body.setDowns, body.itemLocations = nil, nil end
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
            local out = Tables.pack(nextFn(self, ...))
            Log.guard("logistics.location.merge", merged, self)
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

function SetDown.install(app)
    Transfer.protector("logistics", function(player, item, removingBag, action)
        local session = Locations.seat(player) and app.of(player, true)
        if not session or session.warning then return true, "Protection unavailable" end
        return session.world:setDownProtection(item, removingBag, action)
    end)
    Hooks.lifecycle("logistics", "locations", SetDown.clear)
    if not ISDropWorldItemAction then Safe.try(require, "TimedActions/ISDropWorldItemAction") end
    watch(ISDropWorldItemAction, "drop")
    watch(ISInventoryTransferAction, "transfer")
    watch(ISUnequipAction, "unequip")
end

return SetDown
