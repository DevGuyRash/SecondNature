-- What an activity changed, written down before it changed it, so that everything can be
-- put back after a stop, a quit, a load or a rejoin. Kept with the survivor (State.set),
-- under one key:
--
--   {v = 1,
--    receipts = {reloading = {startedAt = n, stage = "work", ...whatever the activity records}},
--    loans = {{fungible = true, fullType = "Base.Bullets9mm", count = 30, activity = "reloading", want = "rounds:Base.Bullets9mm",
--              origin = {key = "world:x:y:z:#0:sprite:slot:type"}},
--             {id = itemId, activity = "reloading", want = "gun", origin = {bag = itemId}}}}
--
-- Only numbers, strings and booleans are kept: containers as {key = ...} (the container key Core/Items/ContainerKey gives a
-- fixed shelf; an older save has {x, y, z, suffix}, which Keys brings up to date and resolve still reads), carried bags as {bag = itemId},
-- an item lying on the ground as {floor = {x, y, z, offX, offY, offZ}}.
local State = require "SecondNature/Core/Data/State"
local Keys = require "SecondNature/Autopilot/Keys"
local ContainerKey = require "SecondNature/Core/Items/ContainerKey"
local Tables = require "SecondNature/Core/Lang/Tables"

local Receipt = {}
Receipt.key = Keys.Receipt
Receipt.version = 1

local function empty() return {v = Receipt.version, receipts = {}, loans = {}} end

-- A copy holding only what can be saved (numbers, strings, booleans, and tables of those).
local function plain(value, depth)
    local kind = type(value)
    if kind == "number" then
        if value ~= value or value == math.huge or value == -math.huge then return nil end
        return value
    end
    if kind == "string" or kind == "boolean" then return value end
    if kind ~= "table" or (depth or 0) > 6 then return nil end
    local result = {}
    for key, item in pairs(value) do
        local keyKind = type(key)
        if keyKind == "string" or keyKind == "number" then
            local kept = plain(item, (depth or 0) + 1)
            if kept ~= nil then result[key] = kept end
        end
    end
    return result
end
Receipt.plain = plain

-- Everything saved, or a fresh table. Never nil, never another version's layout.
function Receipt.read(player)
    local data = State.get(player, "Receipt")
    if type(data) ~= "table" or data.v ~= Receipt.version then return empty() end
    if type(data.receipts) ~= "table" then data.receipts = {} end
    if type(data.loans) ~= "table" then data.loans = {} end
    return data
end

local function write(player, data)
    if Tables.isEmpty(data.receipts) and #data.loans == 0 then data = nil end
    -- A table changed in place is still news: State.set files it, and at once: the receipt is what puts things back after a
    -- crash, so it is on the disk before the action it covers is queued (the former Saved.set wrote as it was called).
    -- False when the file was refused (written is false); true when it is written, or cannot be filed yet (the survivor's keys
    -- are not settled: it is in the mod data and filed as soon as they are).
    local _, written = State.set(player, "Receipt", data, {now = true})
    return written ~= false
end

-- Whether everything kept for the survivor is on the disk now (a failed write is tried again here). The Controller asks before
-- it queues anything that a receipt covers.
function Receipt.durable(player)
    return State.flush() == true
end

-- Records what an activity has changed so far. Called before the first change and after
-- every step that changes what a restore must do.
function Receipt.save(player, activity, record)
    local data = Receipt.read(player)
    data.receipts[activity] = plain(record) or {}
    return write(player, data)
end

function Receipt.get(player, activity)
    return Receipt.read(player).receipts[activity]
end

-- The receipt is kept until the final check passes; then it is cleared.
function Receipt.clear(player, activity)
    local data = Receipt.read(player)
    data.receipts[activity] = nil
    return write(player, data)
end

-- Whether anything is owed: a receipt of an activity (or this one), or a loan.
function Receipt.owed(player, activity)
    local data = State.get(player, "Receipt")
    if type(data) ~= "table" or data.v ~= Receipt.version then return false end
    if activity then return type(data.receipts) == "table" and data.receipts[activity] ~= nil end
    if type(data.receipts) == "table" and not Tables.isEmpty(data.receipts) then return true end
    return type(data.loans) == "table" and #data.loans > 0
end

-- The survivor died: nothing of this can be put back.
function Receipt.forget(player)
    State.set(player, "Receipt", nil)
end

-- ------------------------------------------------------------------ loans

-- Where a loan came from, as saveable numbers and text; nil when that cannot be said
-- (then the loan is not saved, and says so).
function Receipt.origin(player, loan)
    if loan.floor then
        local floor = loan.floor
        local at = floor.square
        if not at then return nil end
        return {floor = {x = at:getX(), y = at:getY(), z = at:getZ(), offX = floor.x, offY = floor.y, offZ = floor.z}}
    end
    local origin = loan.origin
    if not origin then return nil end
    local inventory = player:getInventory()
    if origin:getOutermostContainer() == inventory then
        local bag = origin.getContainingItem and origin:getContainingItem()
        return bag and {bag = bag:getID()} or nil
    end
    local key = ContainerKey.fixture(origin)
    return key and {key = key} or nil
end

-- The items a transfer is moving right now, and which way: the ids of a collection not yet seen arrived, or of a
-- return not yet seen gone. Saved with the loan, so a save in the instant between a finished transfer and the next
-- update loses or doubles nothing: on load they are read from where they actually are.
function Receipt.inflight(player, loan)
    local inventory = player:getInventory()
    local ids = {}
    if loan.sent and #loan.sent > 0 then
        for _, id in ipairs(loan.sent) do
            if not (loan.sentGone and loan.sentGone[id]) then ids[#ids + 1] = id end
        end
        if #ids > 0 then return {dir = "out", ids = ids} end
    elseif loan.fetching then
        for _, id in ipairs(loan.fetching) do
            local item = inventory:getItemById(id)
            if not (item and item:getContainer() == inventory) then ids[#ids + 1] = id end
        end
        if #ids > 0 then return {dir = "in", ids = ids} end
    end
end

-- What is owed after a load: the saved count, moved by the items that were in flight when it was saved.
local function settled(player, record)
    local count = record.count
    local flight = record.inflight
    if not flight then return count end
    local inventory = player:getInventory()
    for _, id in ipairs(flight.ids or {}) do
        local item = inventory:getItemById(id)
        local inMain = item ~= nil and item:getContainer() == inventory
        if flight.dir == "in" and inMain then count = count + 1 end
        if flight.dir == "out" and not inMain then count = math.max(0, count - 1) end
    end
    return count
end

-- The saveable record of a plan loan.
function Receipt.loanRecord(player, loan, activity)
    local origin = Receipt.origin(player, loan)
    if not origin then return nil end
    local record = {activity = activity, want = loan.want, origin = origin}
    if loan.fungible then
        record.fungible, record.fullType, record.count, record.ammo, record.keep = true, loan.fullType, loan.count, loan.ammo, loan.keep
        record.ownIds = loan.ownIds
        record.inflight = Receipt.inflight(player, loan)
    else
        local item = loan.original
        if not item then return nil end
        record.id, record.fullType = item:getID(), item:getFullType()
    end
    return record
end

-- Writes the open plan loans of an activity (replacing the ones saved for it). Returns how
-- many could not be saved because their origin cannot be identified after a load.
function Receipt.syncLoans(player, activity, loans, waiting)
    local data = Receipt.read(player)
    local kept = {}
    -- Records that could not be turned into loans yet (their shelf is not loaded) are still owed: kept as they are.
    for _, held in ipairs(waiting or {}) do
        if held.record.activity == activity then kept[#kept + 1] = held.record end
    end
    for _, record in ipairs(data.loans) do
        if record.activity ~= activity then kept[#kept + 1] = record end
    end
    local unsaved = 0
    for _, loan in ipairs(loans) do
        if loan.plan and loan.activity == activity then
            local record = Receipt.loanRecord(player, loan, activity)
            if record then kept[#kept + 1] = record else unsaved = unsaved + 1 end
        end
    end
    data.loans = kept
    write(player, data)
    return unsaved
end

-- The container a saved origin names right now, or nil and why ("unloaded", "missing").
function Receipt.resolveOrigin(player, origin)
    if type(origin) ~= "table" then return nil, "missing" end
    if origin.bag then
        local bag = player:getInventory():getItemById(origin.bag)
        local inner = bag and bag.getInventory and bag:getInventory()
        if inner then return inner end
        return nil, "missing"
    end
    -- A shelf saved before container keys is {x, y, z, suffix}.
    local key = origin.key or ContainerKey.fromLegacy(origin.x, origin.y, origin.z, origin.suffix)
    if key then return ContainerKey.resolve(player, key, {unique = true}) end
    if origin.suffix and type(origin.x) == "number" and type(origin.y) == "number" and type(origin.z) == "number" then
        local cell = getCell()
        if not (cell and cell:getGridSquare(origin.x, origin.y, origin.z)) then return nil, "unloaded" end
    end
    return nil, "missing"
end

-- A live loan from a saved record, ready for the Controller's list; nil and why when its
-- origin cannot be found yet. Open loans from before a load are never deferred: they go
-- back as soon as the restore has run.
function Receipt.liveLoan(player, record, supplies)
    if record.origin and record.origin.floor then
        local at = record.origin.floor
        local cell = getCell()
        local where = cell and cell:getGridSquare(at.x, at.y, at.z)
        if not where then return nil, "unloaded" end
        local inventory, loan = player:getInventory(), nil
        if record.fungible then
            local here = settled(player, record)
            return {fungible = true, fullType = record.fullType, count = here, ammo = record.ammo, keep = record.keep, ownIds = record.ownIds, items = {},
                before = supplies.inventoryIDs(player), expected = {}, plan = true, activity = record.activity, want = record.want,
                floor = {square = where, x = at.offX, y = at.offY, z = at.offZ}}
        end
        local item = inventory:getItemById(record.id)
        if not item then return nil, "missing" end
        loan = {origin = nil, items = {item}, original = item, before = supplies.inventoryIDs(player), expected = {},
            defer = nil, plan = true, activity = record.activity, want = record.want,
            floor = {square = where, x = at.offX, y = at.offY, z = at.offZ}}
        return loan
    end
    local container, why = Receipt.resolveOrigin(player, record.origin)
    if not container then return nil, why end
    local inventory = player:getInventory()
    local loan = {origin = container, before = supplies.inventoryIDs(player), expected = {}, defer = nil,
        plan = true, activity = record.activity, want = record.want}
    if record.fungible then
        loan.fungible, loan.fullType, loan.count, loan.ammo, loan.keep = true, record.fullType, settled(player, record), record.ammo, record.keep
        -- What is owed is the saved count, as it was after the last transfer that finished (Supplies.pollStock saves it
        -- after each): never worked out from items, which the game replaces.
        loan.ownIds = record.ownIds
        -- Rounds may all be inside a gun or a magazine just now: a stock loan is a type and a count,
        -- and needs no item of its own.
        loan.items = {}
    else
        local item = inventory:getItemById(record.id)
        if not item then return nil, "missing" end
        loan.items, loan.original = {item}, item
    end
    return loan
end

-- After loading, before any job resumes: what is owed is put into a list the Controller's
-- restore reads. Loans whose shelf is not loaded stay as records and are tried again.
-- Returns the receipts owed and the loans rebuilt.
function Receipt.resume(player, supplies)
    local data = Receipt.read(player)
    local live, waiting = {}, {}
    for _, record in ipairs(data.loans) do
        local loan, why = Receipt.liveLoan(player, record, supplies)
        if loan then live[#live + 1] = loan else waiting[#waiting + 1] = {record = record, why = why} end
    end
    return data.receipts, live, waiting
end

return Receipt
