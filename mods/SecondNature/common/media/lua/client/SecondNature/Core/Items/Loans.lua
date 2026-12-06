-- Loans: take something, use it, put it back. A loan is a thing taken from where it lives for a purpose and owed back
-- afterwards, whatever happens in between: an interruption, a quit, a load, a rejoin. What is owed is written down before the
-- action it covers is queued (Autopilot's Receipt files it through Data/State with the write done at once), and what is
-- found again later is matched the way the game treats the thing:
--   * an exact loan names the very item (its id and full type), for an item that keeps its identity and whose condition
--     matters: a bottle, a tool, a gun, a staged bag. `identity` and `matches` are that rule;
--   * a stock loan names a full type and a count, for what the game replaces (rounds out of a magazine are new items, a magazine
--     is a new item when it is loaded, unloaded or ejected): what goes back is any item of the type, never tracked by item id.
-- The container it came from is named by its container key (Core/Items/ContainerKey), so it is found again after an unload; an
-- item lying on the ground by the square and the spot on it, a carried bag by its item id.
--
--   Loans.identity(item)                      -> {id, fullType}; Loans.matches(item, identity) -> whether it is that very item
--   Loans.exact(character, item, expected)    -> the loan of one item, or nil when it is carried already. `expected` is a set of
--                                                the full types the game turns the item into when it is used (an empty bottle)
--   Loans.stock(character, items, origin, held) -> the loan of so many items of one full type (and, for a magazine, its rounds)
--   Loans.watch(character, loan, item, expected) the item has been taken to use (it may be replaced by what the game makes)
--   Loans.finish(character, loan, now)        -> whether the use is over: the replacement, if one was expected, is found (and
--                                                added to the loan) or given up on after 3 s
--   Loans.poll(character, loan)               -> whether the owed count of a stock loan moved with the transfers that finished
--   Loans.origin(character, loan)             -> where the loan came from as saveable numbers and text (a container key, {bag = id},
--                                                or {floor = {x, y, z, offX, offY, offZ}}), or nil when that cannot be said
--   Loans.record(character, loan, activity)   -> the saveable record of a loan, or nil
--   Loans.inflight(character, loan)           -> the items a transfer is moving right now and which way ("in" or "out"): saved
--                                                with the loan, so that a save between a finished transfer and the next update
--                                                loses or doubles nothing
--   Loans.resolve(character, origin)          -> the container a saved origin names right now, or nil and why ("unloaded",
--                                                "missing"): a shelf saved before container keys is {x, y, z, suffix}, still read
--   Loans.live(character, record[, ids])      -> a live loan from a saved record, or nil and why
--   Loans.give(character, loan, policy)       -> action, notice, finished, rest: the action that puts the loan back (the loan
--                                                gone: finished), or why not yet. `policy` says what the feature allows:
--                                                floor(square) whether the square the item lay on is in reach,
--                                                origin(container) whether the container is reachable now, guard(action,
--                                                container) false when it cannot be, else the action also asks each time,
--                                                allowed(loan) whether the loan may go back now (a pain loan)
local Watch = require "SecondNature/Core/Items/Watch"
local ContainerKey = require "SecondNature/Core/Items/ContainerKey"
local Transfer = require "SecondNature/Core/Items/Transfer"
local Capacity = require "SecondNature/Core/Items/Capacity"
local Tables = require "SecondNature/Core/Lang/Tables"

local Loans = {}

local function favorite(item) return item ~= nil and item.isFavorite ~= nil and item:isFavorite() == true end

-- The item as a loan or receipt names it: an item keeps its id and type while it stays the same item.
function Loans.identity(item)
    return {id = item:getID(), fullType = tostring(item:getFullType())}
end

function Loans.matches(item, identity)
    return item ~= nil and item:getID() == identity.id and tostring(item:getFullType()) == identity.fullType
end

function Loans.exact(character, item, expected)
    if item:getContainer() == character:getInventory() then return nil end
    local loan = {origin = item:getContainer(), items = {item}, original = item,
        before = Watch.ids(character, "main"), expected = expected or {}, defer = true}
    local world = item:getWorldItem()
    if world then
        loan.floor = {square = world:getSquare(), x = world:getOffX(), y = world:getOffY(), z = world:getOffZ()}
    end
    return loan
end


function Loans.watch(character, loan, item, expected)
    if not loan then return end
    loan.before = Watch.ids(character, "main")
    loan.interference = nil
    loan.expected = expected or {}
    loan.usedItem = item
    local known = false
    for index, entry in ipairs(loan.items) do
        if entry:getID() == item:getID() then loan.items[index] = item; known = true; break end
    end
    if not known then loan.items[#loan.items + 1] = item end
end

function Loans.finish(character, loan, now)
    if not loan or not loan.usedItem then return true end
    if not character:getInventory():getItemById(loan.usedItem:getID()) and not loan.interference then
        local replacements = Watch.made(character, loan.before, function(item) return loan.expected[item:getFullType()] end, "main")
        if #replacements == 1 then loan.items[#loan.items + 1] = replacements[1]
        elseif #replacements > 1 then loan.notice = "An empty container could not be identified safely; it stays in your inventory."
        elseif now and not Tables.isEmpty(loan.expected) then
            loan.awaitResultUntil = loan.awaitResultUntil or now + 3000
            if now < loan.awaitResultUntil then return false end
            loan.notice = "The game did not confirm an empty container; any delayed result stays in your inventory."
        end
    end
    loan.usedItem, loan.awaitResultUntil = nil, nil
    return true
end


-- A stock loan: so many of one full type taken from one container, to go back there as
-- the same type and count (any items of it), never as the same items. For what the game
-- recreates (rounds out of a magazine are new items), never for items whose condition matters.
function Loans.stock(character, items, origin, held)
    local first = items[1]
    local loan = {fungible = true, fullType = first:getFullType(), count = #items, origin = origin, items = {first},
        original = first, before = Watch.ids(character, "main"), expected = {}, defer = true}
    -- The survivor's own loose ones of the type are not the loan's: a return never sends them.
    local keep, list = 0, character:getInventory():getItems()
    for index = 0, list:size() - 1 do
        local item = list:get(index)
        if item:getFullType() == loan.fullType and not favorite(item) and item:getContainer() == character:getInventory() then keep = keep + 1 end
    end
    for _, item in ipairs(items) do
        if item:getContainer() == character:getInventory() then keep = keep - 1 end
    end
    -- Rounds an earlier loan of the type still holds are not the survivor's own either.
    loan.keep = math.max(0, keep - (held or 0))
    -- The very items taken: only for noticing, as they arrive, how many have (Loans.poll). What is owed is
    -- loan.count, which starts at none and follows the transfers; it is never worked out from items again, because
    -- the game replaces the item when it loads, unloads or ejects.
    loan.ids = {}
    for _, item in ipairs(items) do loan.ids[#loan.ids + 1] = item:getID() end
    loan.fetching, loan.count = loan.ids, 0
    -- Lying on the ground: it goes back by being set down on that square.
    local world = first:getWorldItem()
    if world then loan.floor = {square = world:getSquare(), x = world:getOffX(), y = world:getOffY(), z = world:getOffZ()} end
    -- A magazine goes back as the one that holds what it held (the practice put its rounds back).
    local ammo = first.getMaxAmmo and first:getMaxAmmo()
    if type(ammo) == "number" and ammo > 0 and first.getCurrentAmmoCount then
        loan.ammo = first:getCurrentAmmoCount()
        -- The survivor's own magazines of the type: the practice may swap the borrowed one for a new item, and
        -- what goes back is never one of these.
        loan.ownIds = {}
        for index = 0, list:size() - 1 do
            local item = list:get(index)
            if item:getFullType() == loan.fullType and item:getID() ~= first:getID() then loan.ownIds[#loan.ownIds + 1] = item:getID() end
        end
    end
    return loan
end


-- Moves the owed count with the world, one completed transfer at a time: while collecting, each of the very items
-- taken that is loose in the main inventory is one more owed; while returning, each one sent that has left it is one
-- fewer. Returns whether the count changed (so it is saved).
function Loans.poll(character, loan)
    if not loan.fungible then return false end
    local inventory, changed = character:getInventory(), false
    if loan.fetching then
        local arrived = 0
        for _, id in ipairs(loan.fetching) do
            local item = inventory:getItemById(id)
            if item and item:getContainer() == inventory then arrived = arrived + 1 end
        end
        if arrived ~= loan.count then loan.count, changed = arrived, true end
    end
    if loan.sent then
        loan.sentGone = loan.sentGone or {}
        for _, id in ipairs(loan.sent) do
            if not loan.sentGone[id] then
                local item = inventory:getItemById(id)
                if not item or item:getContainer() ~= inventory then
                    loan.sentGone[id] = true
                    loan.count = math.max(0, loan.count - 1)
                    loan.returnedTotal = (loan.returnedTotal or 0) + 1
                    changed = true
                end
            end
        end
    end
    return changed
end


-- The loose items of a type in the main inventory, never a favourite.
local function looseOfType(character, fullType)
    local found, list = {}, character:getInventory():getItems()
    for index = 0, list:size() - 1 do
        local item = list:get(index)
        if item:getFullType() == fullType and not favorite(item) then found[#found + 1] = item end
    end
    return found
end

-- Gives a stock loan back: as many of its items as are loose in the main inventory move
-- to its origin, one batch. What went last time is counted off first, by the items that
-- have left the main inventory. nil and a notice when it cannot go yet; complete when
-- nothing is owed.
local returnLimit, returnTries = 100, 3
local function returnStock(character, loan, policy)
    local inventory = character:getInventory()
    Loans.poll(character, loan)
    if loan.sent then
        -- The batch is over: how many of it got there, counted by the poll as each left.
        local gone = Tables.count(loan.sentGone or {})
        loan.tries = gone > 0 and 0 or (loan.tries or 0) + 1
        loan.sent, loan.sentGone = nil, nil
    end
    local loose = looseOfType(character, loan.fullType)
    -- What goes first: the very items that were lent, then (for a magazine, which the game recreates) one that is
    -- not among the survivor's own, then the one holding the count it held; the lowest id last of all.
    local mine, own = {}, {}
    for _, id in ipairs(loan.ids or {}) do mine[id] = true end
    for _, id in ipairs(loan.ownIds or {}) do own[id] = true end
    local function rank(item)
        if mine[item:getID()] then return 0 end
        if loan.ownIds and own[item:getID()] then return 3 end
        if loan.ammo and item:getCurrentAmmoCount() == loan.ammo then return 1 end
        return 2
    end
    table.sort(loose, function(a, b)
        local ra, rb = rank(a), rank(b)
        if ra ~= rb then return ra < rb end
        return a:getID() < b:getID()
    end)
    -- A magazine of the survivor's own is never sent in the place of the borrowed one.
    if loan.ownIds then
        local kept = {}
        for _, item in ipairs(loose) do if not own[item:getID()] then kept[#kept + 1] = item end end
        loose = kept
    end
    -- Only what came on top of the survivor's own: decided after the own are set aside.
    local owed = loan.ownIds and #loose or #loose - (loan.keep or 0)
    if loan.count <= 0 then return nil, nil, true end
    if #loose == 0 or owed <= 0 then
        loan.notice = loan.count > 0 and "The borrowed rounds are not in your inventory any more; nothing was left to return." or nil
        return nil, nil, true
    end
    if (loan.tries or 0) >= returnTries then
        loan.notice = "Borrowed supplies stay with you because their original container did not take them back."
        return nil, nil, true
    end
    local origin = loan.origin
    if loan.floor then
        if not policy.floor(loan.floor.square) then
            return nil, "Borrowed supplies stay with you because their original floor square is out of reach."
        end
        local actions, sent = {}, {}
        for index = 1, math.min(loan.count, owed, returnLimit) do
            local item = loose[index]
            local action = Transfer.place(character, item, loan.floor.square, loan.floor.x, loan.floor.y, loan.floor.z)
            if action:isValid() then actions[#actions + 1], sent[#sent + 1] = action, item:getID() end
        end
        if #actions == 0 then return nil, "Borrowed supplies stay with you because the original floor square cannot accept them." end
        loan.sent = sent
        local rest = {}
        for index = 2, #actions do rest[#rest + 1] = actions[index] end
        return actions[1], nil, nil, rest
    end
    local owned = origin:getOutermostContainer() == inventory
    if not owned and not policy.origin(origin) then
        return nil, "Borrowed supplies stay with you because their original container is no longer reachable."
    end
    if not Capacity.room(character, origin, loose[1]) then
        return nil, "Borrowed supplies stay with you because their original container is full."
    end
    local actions, sent = {}, {}
    for index = 1, math.min(loan.count, owed, returnLimit) do
        local item = loose[index]
        local action = Transfer.move(character, item, inventory, origin)
        if Transfer.refused(action) then break end
        if not owned and not policy.guard(action, origin) then
            return nil, "Borrowed supplies stay with you because the original container cannot currently accept them."
        end
        actions[#actions + 1] = action
        sent[#sent + 1] = item:getID()
    end
    if #actions == 0 then return nil, "Borrowed supplies stay with you because the original container cannot currently accept them." end
    loan.sent = sent
    local rest = {}
    for index = 2, #actions do rest[#rest + 1] = actions[index] end
    return actions[1], nil, nil, rest
end
Loans.giveStock = returnStock


local favoriteReturnNotice = "Borrowed supplies marked as favorites stay in your inventory. Unfavorite them to allow their return."


local function protectFavoriteReturn(action, item)
    local nativeValid = action.isValid
    action.isValid = function(self, ...)
        return not favorite(self.item or item) and nativeValid(self, ...)
    end
end

function Loans.give(character, loan, policy)
    if loan.fungible then return returnStock(character, loan, policy) end
    local inventory = character:getInventory()
    local origin = loan.origin
    local item, protected
    for _, candidate in ipairs(loan.items) do
        local current = inventory:getItemById(candidate:getID())
        if current and current:getContainer() ~= origin then
            if favorite(current) then protected = true
            else item = current; break end
        end
    end
    if not item then
        -- Native container returns silently do nothing for a favorite, and
        -- native exact placement can drop it. Don't queue either kind; leave
        -- this loan pending without blocking other loans or training.
        if protected then return nil, favoriteReturnNotice end
        return nil, nil, true
    end
    local function painReturnAllowed()
        -- Returning a borrowed bottle does not require permission to take a new dose.
        return policy.allowed(loan)
    end
    if loan.pain and not painReturnAllowed() then
        return nil, "Borrowed supplies stay with you because their original source cannot currently be accessed."
    end
    if loan.floor then
        if not policy.floor(loan.floor.square) then
            return nil, "Borrowed supplies stay with you because their original floor square is out of reach."
        end
        local floor = loan.floor
        local action = Transfer.place(character, item, floor.square, floor.x, floor.y, floor.z, floor.rotation)
        if loan.pain and not Transfer.guard(action, painReturnAllowed) then
            return nil, "Borrowed supplies stay with you because their original floor square cannot be accessed."
        end
        protectFavoriteReturn(action, item)
        if not action:isValid() then return nil, "Borrowed supplies stay with you because the original floor square cannot accept them." end
        return action
    end
    local owned = origin:getOutermostContainer() == inventory
    if not owned and not policy.origin(origin) then
        return nil, "Borrowed supplies stay with you because their original container is no longer reachable."
    end
    if not Capacity.room(character, origin, item) then
        return nil, "Borrowed supplies stay with you because their original container is full."
    end
    local action = Transfer.move(character, item, item:getContainer(), origin, true)
    local guarded = not Transfer.refused(action) and ((loan.pain and Transfer.guard(action, painReturnAllowed))
        or (not loan.pain and policy.guard(action, origin)))
    if guarded then protectFavoriteReturn(action, item) end
    if not guarded or not action:isValid() then
        return nil, "Borrowed supplies stay with you because the original container cannot currently accept them."
    end
    return action
end

-- ------------------------------------------------------------------ saved

-- Where a loan came from, as saveable numbers and text; nil when that cannot be said
-- (then the loan is not saved, and says so).
function Loans.origin(character, loan)
    if loan.floor then
        local floor = loan.floor
        local at = floor.square
        if not at then return nil end
        return {floor = {x = at:getX(), y = at:getY(), z = at:getZ(), offX = floor.x, offY = floor.y, offZ = floor.z}}
    end
    local origin = loan.origin
    if not origin then return nil end
    local inventory = character:getInventory()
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
function Loans.inflight(character, loan)
    local inventory = character:getInventory()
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
local function settled(character, record)
    local count = record.count
    local flight = record.inflight
    if not flight then return count end
    local inventory = character:getInventory()
    for _, id in ipairs(flight.ids or {}) do
        local item = inventory:getItemById(id)
        local inMain = item ~= nil and item:getContainer() == inventory
        if flight.dir == "in" and inMain then count = count + 1 end
        if flight.dir == "out" and not inMain then count = math.max(0, count - 1) end
    end
    return count
end

-- The saveable record of a plan loan.
function Loans.record(character, loan, activity)
    local origin = Loans.origin(character, loan)
    if not origin then return nil end
    local record = {activity = activity, want = loan.want, origin = origin}
    if loan.fungible then
        record.fungible, record.fullType, record.count, record.ammo, record.keep = true, loan.fullType, loan.count, loan.ammo, loan.keep
        record.ownIds = loan.ownIds
        record.inflight = Loans.inflight(character, loan)
    else
        local item = loan.original
        if not item then return nil end
        record.id, record.fullType = item:getID(), item:getFullType()
    end
    return record
end

-- The container a saved origin names right now, or nil and why ("unloaded", "missing").
function Loans.resolve(character, origin)
    if type(origin) ~= "table" then return nil, "missing" end
    if origin.bag then
        local bag = character:getInventory():getItemById(origin.bag)
        local inner = bag and bag.getInventory and bag:getInventory()
        if inner then return inner end
        return nil, "missing"
    end
    -- A shelf saved before container keys is {x, y, z, suffix}.
    local key = origin.key or ContainerKey.fromLegacy(origin.x, origin.y, origin.z, origin.suffix)
    if key then return ContainerKey.resolve(character, key, {unique = true}) end
    if origin.suffix and type(origin.x) == "number" and type(origin.y) == "number" and type(origin.z) == "number" then
        local cell = getCell()
        if not (cell and cell:getGridSquare(origin.x, origin.y, origin.z)) then return nil, "unloaded" end
    end
    return nil, "missing"
end

-- A live loan from a saved record, ready for the Controller's list; nil and why when its
-- origin cannot be found yet. Open loans from before a load are never deferred: they go
-- back as soon as the restore has run.
function Loans.live(character, record, ids)
    if record.origin and record.origin.floor then
        local at = record.origin.floor
        local cell = getCell()
        local where = cell and cell:getGridSquare(at.x, at.y, at.z)
        if not where then return nil, "unloaded" end
        local inventory, loan = character:getInventory(), nil
        if record.fungible then
            local here = settled(character, record)
            return {fungible = true, fullType = record.fullType, count = here, ammo = record.ammo, keep = record.keep, ownIds = record.ownIds, items = {},
                before = ids or Watch.ids(character, "main"), expected = {}, plan = true, activity = record.activity, want = record.want,
                floor = {square = where, x = at.offX, y = at.offY, z = at.offZ}}
        end
        local item = inventory:getItemById(record.id)
        if not item then return nil, "missing" end
        loan = {origin = nil, items = {item}, original = item, before = ids or Watch.ids(character, "main"), expected = {},
            defer = nil, plan = true, activity = record.activity, want = record.want,
            floor = {square = where, x = at.offX, y = at.offY, z = at.offZ}}
        return loan
    end
    local container, why = Loans.resolve(character, record.origin)
    if not container then return nil, why end
    local inventory = character:getInventory()
    local loan = {origin = container, before = ids or Watch.ids(character, "main"), expected = {}, defer = nil,
        plan = true, activity = record.activity, want = record.want}
    if record.fungible then
        loan.fungible, loan.fullType, loan.count, loan.ammo, loan.keep = true, record.fullType, settled(character, record), record.ammo, record.keep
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

return Loans
