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
local Num = require "SecondNature/Core/Lang/Num"
local State = require "SecondNature/Core/Data/State"
local Keys = require "SecondNature/Autopilot/Keys"
local Loans = require "SecondNature/Core/Items/Loans"
local Tables = require "SecondNature/Core/Lang/Tables"

local Receipt = { CARE = "care" }
Receipt.key = Keys.Receipt
-- The shape of the table itself (`v` inside it: receipts and loans, as above). It is not the version of the saved value, which is
-- Data/State's (version 2 of this key: what its origins are written as) and is kept beside the value, not in it.
Receipt.layout = 1

local function empty() return {v = Receipt.layout, receipts = {}, loans = {}} end

-- A copy holding only what can be saved (numbers, strings, booleans, and tables of those).
local function plain(value, depth)
    local kind = type(value)
    if kind == "number" then
        if not Num.number(value) then return nil end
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
    if type(data) ~= "table" or data.v ~= Receipt.layout then return empty() end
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

-- A care return must wake the controller on load, but never hold up a training plan.
function Receipt.owed(player, activity)
    local data = State.get(player, "Receipt")
    if type(data) ~= "table" or data.v ~= Receipt.layout then return false end
    if activity and activity ~= Receipt.CARE then return type(data.receipts) == "table" and data.receipts[activity] ~= nil end
    if not activity and type(data.receipts) == "table" and not Tables.isEmpty(data.receipts) then return true end
    if type(data.loans) == "table" then
        for _, record in ipairs(data.loans) do
            if (record.activity == Receipt.CARE) == (activity == Receipt.CARE) then return true end
        end
    end
    return false
end

-- The survivor died: nothing of this can be put back.
function Receipt.forget(player)
    State.set(player, "Receipt", nil)
end

-- ------------------------------------------------------------------ loans

-- Where a loan came from, as saveable numbers and text; nil when that cannot be said (then the loan is not saved, and says so).
function Receipt.origin(player, loan) return Loans.origin(player, loan) end
-- The items a transfer is moving right now, and which way (saved with the loan).
function Receipt.inflight(player, loan) return Loans.inflight(player, loan) end
-- The saveable record of a plan loan.
function Receipt.loanRecord(player, loan, activity) return Loans.record(player, loan, activity) end

-- Writes the open loans of an activity (replacing the ones saved for it). Returns how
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
        if activity == Receipt.CARE and not loan.plan then
            -- The game can replace a supply as it is opened or used. Keep each positively
            -- identified result with the original destination, never a substitute of its type.
            loan.savedOrigin = loan.savedOrigin or Receipt.origin(player, loan)
            if loan.savedOrigin then
                for _, item in ipairs(loan.items) do
                    local record = Loans.identity(item)
                    record.activity, record.origin, record.pain = activity, loan.savedOrigin, loan.pain
                    kept[#kept + 1] = record
                end
            else unsaved = unsaved + 1 end
        elseif loan.plan and loan.activity == activity then
            local record = Receipt.loanRecord(player, loan, activity)
            if record then kept[#kept + 1] = record else unsaved = unsaved + 1 end
        end
    end
    data.loans = kept
    write(player, data)
    return unsaved
end

-- The container a saved origin names right now, or nil and why ("unloaded", "missing").
function Receipt.resolveOrigin(player, origin) return Loans.resolve(player, origin) end

-- A live loan from a saved record, ready for the Controller's list; nil and why when its origin cannot be found yet. Open loans
-- from before a load are never deferred: they go back as soon as the restore has run.
function Receipt.liveLoan(player, record, supplies)
    local loan, why = Loans.live(player, record, supplies and supplies.inventoryIDs(player) or nil)
    if loan and record.activity == Receipt.CARE then
        if not Loans.matches(loan.original, record) then return nil, "missing" end
        loan.plan, loan.pain, loan.savedOrigin = nil, record.pain, record.origin
    end
    return loan, why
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
