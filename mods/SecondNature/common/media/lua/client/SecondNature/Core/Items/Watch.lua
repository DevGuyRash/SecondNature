-- The one answer to "where is this item now?" and "what did my action make?".
--
-- A multiplayer item can come back as a new object under the same id, and some
-- stock actions delete an item and make another with a random id. Either way
-- the server sends the change before it reports the action done, on the same
-- ordered channel, so a result can be looked up as soon as the action performs.
--
--   Watch.eachCarried(character, visit)            visit(item, holder) for everything carried, outermost first
--   Watch.eachNearby(character, visit)             visit(item, square) for the items lying on and around the character's tile
--   Watch.find(character, id, containers)          the item with this id, wherever it now is: item, holder, "carried" |
--                                                  "container" | "ground"
--   Watch.holds(container, item), Watch.equipped(character, item)
--   Watch.watch(character, opts)                   the result of one action (below)
--   Watch.ids(character, where)                    the ids of what is there now, as a set, to tell afterwards what is new:
--                                                  where "main" (the main inventory's own list), "carried" (every bag too) or
--                                                  "beside" (carried, and what lies around the character's tile; the default)
--   Watch.made(character, before, matches, where)  the items now there that `before` (Watch.ids) did not hold and
--                                                  matches(item) accepts, in the order found: from the main inventory, or every
--                                                  bag, or (beside) also the character's own tile, where the game puts what a
--                                                  full inventory cannot take
local Log = require "SecondNature/Core/Runtime/Log"
local Safe = require "SecondNature/Core/Lang/Safe"
local Places = require "SecondNature/Core/World/Places"

local log = Log.module("core")

local Watch = {}
local MAX_CONTAINERS, MAX_ITEMS = 128, 8192

local function eachCarried(main, visit, id, scan)
    local queue, seen, count = { main }, { [main] = true }, 0
    for _, holder in ipairs(queue) do
        local list = holder:getItems()
        local size, check = list:size(), visit
        -- Let a container search itself only when it holds something and all of it fits in the traversal budget.
        if id and size > 0 and count + size <= MAX_ITEMS then
            local ok, item = Safe.invoke(holder, "getItemWithID", id)
            if ok then
                if item and item:getID() == id then return item, holder end
                check = nil
            end
        end
        for index = 0, size - 1 do
            local item = list:get(index)
            count = count + 1
            if count > MAX_ITEMS then
                if scan then scan.incomplete = true end
                return nil
            end
            if item then
                if check and check(item, holder) then return item, holder end
                local inside = item.getInventory and item:getInventory()
                if inside and not seen[inside] then
                    if #queue < MAX_CONTAINERS then
                        seen[inside] = true
                        queue[#queue + 1] = inside
                    elseif scan then scan.incomplete = true end
                end
            end
        end
    end
end

function Watch.findCarried(player, id)
    return eachCarried(player:getInventory(), function(item) return item:getID() == id end, type(id) == "number" and id)
end

-- Calls visit(item, holder) for everything carried, outermost first, until it
-- returns something true. Returns that item and its holder.
function Watch.eachCarried(player, visit)
    return eachCarried(player:getInventory(), visit)
end

local function eachOnSquare(square, visit)
    local list = square and Safe.call(square, "getWorldObjects")
    for index = 0, (list and list:size() or 0) - 1 do
        local object = list:get(index)
        local item = object and Safe.call(object, "getItem")
        if item and visit(item, square) then return item, square end
    end
end

-- Calls visit(item, square) for the items lying on and around the player's tile.
function Watch.eachNearby(player, visit)
    local here, cell = Places.standing(player), getCell and getCell()
    if not here or not cell then return nil end
    local x, y, z = here:getX(), here:getY(), here:getZ()
    for dx = -1, 1 do
        for dy = -1, 1 do
            local square = cell:getGridSquare(x + dx, y + dy, z)
            local item = eachOnSquare(square, visit)
            if item then return item, square end
        end
    end
end

-- The item with this id, in whatever object now represents it, its holder, and
-- "carried", "container" (one of those given) or "ground" (beside the player).
function Watch.find(player, id, containers)
    local item, holder = Watch.findCarried(player, id)
    if item then return item, holder, "carried" end
    for _, container in ipairs(containers or {}) do
        item = container:getItemWithID(id)
        if item then return item, container, "container" end
    end
    item = Watch.eachNearby(player, function(candidate) return candidate:getID() == id end)
    if item then return item, item:getContainer(), "ground" end
end

function Watch.holds(container, item)
    return container ~= nil and item ~= nil and item:getContainer() == container and container:contains(item) == true
end

-- The equipment boundary for set-downs. Only our own items report useful worn/attached
-- status (an item on a body can say it is worn). A planned bag removal may preview the worn
-- bag before it comes off, but never borrow a hand, hotbar or fake-equipped personal item.
function Watch.equipmentReason(player, item, own, main, read, removingBag)
    if item == read(player, "getPrimaryHandItem") or item == read(player, "getSecondaryHandItem") then return "Held" end
    if main and read(item, "isFakeEquipped", player) then return "Equipped" end
    local attached = own and read(item, "getAttachedSlot")
    if attached and attached >= 0 or read(player, "isAttachedItem", item) then return "Attached" end
    if not removingBag and (read(player, "isEquipped", item) or own and (read(item, "isEquipped") or read(item, "isWorn"))) then
        return "Equipped"
    end
end

-- Keep one bounded traversal for the contents of a bag, including when no
-- module supplies additional protection rules.
function Watch.bagProtection(item, read, requireEmpty, keep, keepTypes, recovery)
    local bag = read(item, "getInventory")
    if not bag then return false end
    local scan, reason = {}
    eachCarried(bag, function(child)
        if requireEmpty then reason = "Bag contains items"
        elseif read(child, "isFavorite") then reason = "Bag holds a Favorite item"
        elseif keep and keep[tostring(read(child, "getID"))] or keepTypes and keepTypes[tostring(read(child, "getFullType"))] then
            reason = "Bag holds a Keep item"
        elseif recovery and recovery:isProtected(child) then reason = "Bag holds personal gear reserved for recovery" end
        return reason ~= nil
    end, nil, scan)
    if scan.incomplete then reason = "Protection could not be checked" end
    return reason ~= nil, reason
end

function Watch.equipped(player, item)
    local main = Safe.call(player, "getInventory")
    return Watch.equipmentReason(player, item, true, main ~= nil and Safe.call(item, "getContainer") == main, Safe.call) ~= nil
end

local Result = {}
Result.__index = Result

-- Remembers everything in reach before an action, to tell its result apart
-- from what was already there.
--   item   what the action works on; it may survive under the same id
--   ready  ready(item): the survivor is what we wanted
--   makes  makes(item): false, or how well a new item fits (true or a number)
function Watch.watch(player, opts)
    local watch = setmetatable({ player = player, ready = opts.ready, makes = opts.makes,
        id = opts.item and opts.item:getID() }, Result)
    if watch.makes then
        local known = {}
        watch.known = known
        local function remember(item) known[item:getID()] = true end
        Watch.eachCarried(player, remember)
        Watch.eachNearby(player, remember)
    end
    return watch
end

-- The result: an item, its holder (nil on the ground), and whether it is the
-- original. Two equally good new items are equally good answers: both are the
-- player's, and neither existed when the action started.
function Result:find()
    if self.id and self.ready then
        local item, holder = Watch.find(self.player, self.id)
        if item and self.ready(item) then return item, holder, true end
    end
    if not self.makes then return nil end
    local best, bestHolder, bestScore, bestRank, matches = nil, nil, nil, nil, 0
    local main = self.player:getInventory()
    local bestId, here
    local function consider(item, place)
        local id = item:getID()
        if self.known[id] then return end
        local score = self.makes(item)
        if not score then return end
        score = type(score) == "number" and score or 0
        local placed = place == here and 0 or place == main and 2 or 1
        matches = matches + 1
        local carried, bestCarried = placed > 0, bestRank ~= nil and bestRank > 0
        if not best or carried and not bestCarried or carried == bestCarried and (score > bestScore
            or score == bestScore and (placed > bestRank or placed == bestRank and id < bestId)) then
            best, bestHolder, bestScore, bestRank, bestId = item, placed > 0 and place or nil, score, placed, id
        end
    end
    eachCarried(main, consider)
    -- The game drops a new result on the player's own tile when they are overloaded.
    here = self.player:getCurrentSquare()
    local cell = here and getCell and getCell()
    if cell and cell:getGridSquare(here:getX(), here:getY(), here:getZ()) == here then eachOnSquare(here, consider) end
    if best and not self.logged then
        self.logged = true
        log:detail("items.result", { item = Log.describe.item(best), matches = matches, score = bestScore, place = bestRank }, self.player)
    end
    return best, bestHolder, false
end

-- The original is gone: not carried, and not on the ground here.
function Result:retired()
    return self.id == nil or Watch.find(self.player, self.id) == nil
end

-- ----------------------------------------------------------- what is new since

local function main(character, visit)
    local list = character:getInventory():getItems()
    for index = 0, list:size() - 1 do
        local item = list:get(index)
        if item and visit(item) then return end
    end
end

-- Pass a scan table when relying on a negative carried result. If a traversal
-- bound was reached, lack of an ID is not proof that it left the survivor.
function Watch.ids(character, where, scan)
    local ids = {}
    local function remember(item) ids[item:getID()] = true end
    if where == "main" then main(character, remember)
    else
        eachCarried(character:getInventory(), remember, nil, scan)
        if where ~= "carried" then Watch.eachNearby(character, remember) end
    end
    return ids
end

function Watch.made(character, before, matches, where)
    local found = {}
    local function consider(item)
        if not before[item:getID()] and matches(item) then found[#found + 1] = item end
    end
    if where == "main" then main(character, consider)
    else
        eachCarried(character:getInventory(), consider)
        if where ~= "carried" then
            -- The game drops what a full inventory cannot take on the character's own tile.
            local here = Places.standing(character)
            local cell = here and getCell and getCell()
            if cell and cell:getGridSquare(here:getX(), here:getY(), here:getZ()) == here then eachOnSquare(here, consider) end
        end
    end
    return found
end

return Watch
