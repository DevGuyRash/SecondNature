-- Lifestyle takes worn bags off before Yoga, and before Meditation below rank
-- 3, unless its sandbox keeps them on (ZenWellnessContextMenu.Options.*.onAction);
-- Meditation also empties both hands for the session and refills them after.
-- Off the body a bag weighs its full weight in the main inventory. What that
-- costs, in the game's own rules: past what the inventory holds
-- (ItemContainer.hasRoomFor against getEffectiveCapacity) the game drops a bag
-- on the spot as it comes off, and a dropped item counts for the world-item
-- cleanup and can vanish while the player is away; a *placed* one does not
-- (ISDropWorldItemAction). Standing (Yoga), from the Heavy Load moodle's second
-- tier endurance stops coming back (IsoPlayer.updateEndurance), and from its
-- third the body is strained and loses health (BodyDamage.Update); sitting
-- (Meditation: Lifestyle's needs the survivor sat on the ground) costs nothing
-- at any load. So only as many bags as it takes are first taken off and placed
-- on the floor, as the game's place cursor does it: the fewest that keep the
-- rest from being dropped and, standing, keep the load under the moodle's
-- second tier; the others stay with the survivor. A bag the game drops as it
-- comes off anyway is picked straight back up and placed. Once the job ends
-- the bags go back on, the kept ones too (Lifestyle leaves them off).
local Facts = require "SecondNature/Autopilot/WellnessFacts"
local Name = require "SecondNature/Core/Items/Name"
local Transfer = require "SecondNature/Core/Items/Transfer"
local Fetch = require "SecondNature/Autopilot/Fetch"
local MoodleClock = require "SecondNature/Autopilot/MoodleClock"
local Safe = require "SecondNature/Core/Lang/Safe"
local Capacity = require "SecondNature/Core/Items/Capacity"
local Find = require "SecondNature/Core/Items/Find"

local BagPark = {}
-- Steps each bag may take (pick up, place or walk, wear, each with a retry)
-- before it is left to the player.
local maxSteps = 6
-- Item IDs of the bags lying on the floor for us: nothing else may take them,
-- or what is inside them.
local placedIds = {}
local saveKey = "SecondNatureBags"

-- Whether Lifestyle will take worn bags off before this kind of session.
-- At a given rank: Lifestyle's own rule, read from its source at build time.
function BagPark.stripsAt(kind, rank)
    local vars = SandboxVars and SandboxVars[kind == "yoga" and "Yoga" or "Meditation"]
    if vars and vars.KeepBags then return false end
    return kind == "yoga" or (rank or 0) < Facts.meditationKeepsBags
end

function BagPark.strips(player, kind)
    return BagPark.stripsAt(kind, kind == "meditation" and Safe.read(function() return player:getPerkLevel(Perks.Meditation) end, 0) or nil)
end

-- The worn bags: {item, slot}.
local function wornBags(player)
    local list = {}
    local worn = Safe.read(function() return player:getWornItems() end, nil)
    for index = 0, worn and worn:size() - 1 or -1 do
        local entry = worn:get(index)
        local item = entry:getItem()
        if item and instanceof(item, "InventoryContainer") then list[#list + 1] = {item = item, slot = entry:getLocation()} end
    end
    return list
end
BagPark.wornBags = wornBags

-- The carried weight once this session starts, keeping the given bags
-- (default: every one) in the main inventory and placing the rest: each item
-- leaving the body weighs its unequipped weight instead of its equipped one
-- (IsoGameCharacter getInventoryWeight), as ISHotbar works it out; a placed
-- bag leaves altogether. Returns that weight and what the survivor can carry.
function BagPark.weightAfter(player, kind, bags, kept)
    local inventory = player:getInventory()
    local weight = Capacity.used(inventory)
    local leaving = {}
    for index, bag in ipairs(bags) do
        if kept == nil or kept[index] then leaving[#leaving + 1] = bag.item
        else weight = weight - bag.item:getEquippedWeight() end
    end
    if kind == "meditation" then
        local primary, secondary = player:getPrimaryHandItem(), player:getSecondaryHandItem()
        if primary then leaving[#leaving + 1] = primary end
        if secondary and secondary ~= primary then leaving[#leaving + 1] = secondary end
    end
    for _, item in ipairs(leaving) do weight = weight - item:getEquippedWeight() + item:getUnequippedWeight() end
    return weight, Safe.read(function() return player:getMaxWeight() end, nil) or inventory:getMaxWeight()
end

-- Sessions the survivor sits through: Lifestyle starts Meditation only sat on
-- the ground (MeditateContextMenu) and stops Yoga if they sit (LSYogaAction).
BagPark.seated = {meditation = true}

-- The carried weight as the game's room check rounds it: to hundredths, a
-- half and up rounded up (ItemContainer.floatingPointCorrection).
local function hundredths(weight)
    local scaled = weight * 100
    if scaled - math.floor(scaled) >= 0.5 then scaled = scaled + 1 end
    return math.floor(scaled) / 100
end

-- The Heavy Load moodle's tier lines, as the game has them (MoodleClock).
local function loadLines()
    for _, kind in ipairs(MoodleClock.kinds) do if kind.name == "HEAVY_LOAD" then return kind.lines end end
end

-- The bags to set down before this session, {bags = {{item, slot}}, keep =
-- the others (to put back on after: Lifestyle leaves them off), kept, after,
-- limit, why}: bags is empty when carrying them all is fine. Nil when the
-- session takes none off. The fewest bags that do it; of those, the ones
-- leaving the survivor carrying the most.
function BagPark.plan(player, kind)
    if not BagPark.strips(player, kind) then return nil end
    local bags = wornBags(player)
    if #bags == 0 then return nil end
    local everyone = {}
    for index = 1, #bags do everyone[index] = true end
    -- Unlimited carry: nothing to set down, but they still come off, and go back on after.
    if Safe.read(function() return player:isUnlimitedCarry() end, false) then
        return {bags = {}, keep = bags, kept = everyone, after = BagPark.weightAfter(player, kind, bags), limit = nil}
    end
    local inventory = player:getInventory()
    local room = Capacity.limit(player, inventory)
    local lines = loadLines()
    local standing = not BagPark.seated[kind]
    local carried = Capacity.used(inventory)
    -- Whether keeping these bags (the rest placed first, so gone) costs
    -- nothing, and if not why. Lifestyle takes the kept ones off in the order
    -- they are worn; as each leaves its slot it already weighs its full weight
    -- and the game's room check adds that weight again (setWornItem, then
    -- hasRoomFor), so each is checked at that moment. (Meditation empties the
    -- hands only after, so they do not count here.) Standing, the weight once
    -- all are off must stay under the moodle's second tier: at it, endurance
    -- already stops coming back.
    local function fits(kept, max)
        local weight = carried
        for index, bag in ipairs(bags) do
            if not kept[index] then weight = weight - bag.item:getEquippedWeight() end
        end
        for index, bag in ipairs(bags) do
            if kept[index] then
                weight = weight - bag.item:getEquippedWeight() + bag.item:getUnequippedWeight()
                -- (The game adds in single precision: a sum that lands on the room exactly fits.)
                if room and hundredths(weight) + bag.item:getUnequippedWeight() > room + 0.001 then return false, "room" end
            end
        end
        if standing and lines and weight >= max * lines[2] then return false, "load" end
        return true
    end
    local all, max = BagPark.weightAfter(player, kind, bags)
    local fine, why = fits(everyone, max)
    -- Nothing to set down: Lifestyle takes them all off, and they go back on after.
    if fine then return {bags = {}, keep = bags, kept = everyone, after = all, limit = max} end
    -- Every way to keep some and place the rest (a survivor wears a handful of bags at most).
    local best
    for mask = 0, 2 ^ #bags - 1 do
        local kept, placed, rest = {}, {}, mask
        for index = 1, #bags do
            kept[index] = rest % 2 == 1
            rest = math.floor(rest / 2)
            if not kept[index] then placed[#placed + 1] = bags[index] end
        end
        if #placed > 0 and fits(kept, max) then
            local after = BagPark.weightAfter(player, kind, bags, kept)
            if not best or #placed < #best.bags or (#placed == #best.bags and after > best.after) then
                best = {bags = placed, kept = kept, after = after}
            end
        end
    end
    -- None does it (the survivor carries too much without them): every bag, as before.
    best = best or {bags = bags, after = BagPark.weightAfter(player, kind, bags, {}), kept = {}}
    best.limit, best.why = max, why
    -- The ones staying with the survivor, to put back on after (Lifestyle does not).
    best.keep = {}
    for index, bag in ipairs(bags) do if best.kept[index] then best.keep[#best.keep + 1] = bag end end
    return best
end

-- The open squares around the survivor, then their own: the first where the
-- game's place action accepts this bag. One bag to a square, so the game's own
-- check of the weight already lying there holds for each. A bag the game drops
-- lands on the survivor's own square, so beside them a placed bag and a dropped
-- one are told apart by where they lie, even on a server, which keeps the
-- placed flag to itself.
-- How cluttered a square is for a bag lying there: 0 clear floor, 1 something
-- else stands on it, 2 a plant or vegetation (a bag in a bush or a potted
-- plant is hard to see). Walls, doors and windows on its edges, grass, and
-- items lying there do not count.
function BagPark.clutter(square)
    local objects = Safe.read(function() return square:getObjects() end, nil)
    local floor = Safe.read(function() return square:getFloor() end, nil)
    local worst = 0
    for index = 0, objects and objects:size() - 1 or -1 do
        local object = objects:get(index)
        local kind = Safe.read(function() return object:getType() end, nil)
        local name = tostring(Safe.read(function() return object:getSprite():getName() end, "")):lower()
        local edge = instanceof(object, "IsoDoor") or instanceof(object, "IsoWindow")
            or (instanceof(object, "IsoThumpable") and Safe.read(function() return object:isDoor() or object:isWindow() end, false))
            or (IsoObjectType ~= nil and (kind == IsoObjectType.wall or kind == IsoObjectType.doorFrN or kind == IsoObjectType.doorFrW))
        -- Grass is ground, not something in the way; items lying there are not either.
        local ground = object == floor or name:find("grass", 1, true) ~= nil or instanceof(object, "IsoWorldInventoryObject")
        if not edge and not ground then
            local props = Safe.read(function() return object:getProperties() end, nil)
            if instanceof(object, "IsoTree") or name:find("vegetation", 1, true) or name:find("plant", 1, true) or name:find("bush", 1, true)
                    or (props ~= nil and Safe.read(function() return props:has(IsoFlagType.vegitation) end, false)) then
                return 2
            end
            worst = 1
        end
    end
    return worst
end

local function placeAction(player, item, used)
    local here = player:getCurrentSquare()
    if not here then return nil end
    -- Clear floor first, then squares with something on them, then plants;
    -- the survivor's own square last (where a bag the game drops lands).
    local ranked = {{}, {}, {}}
    for dx = -1, 1 do
        for dy = -1, 1 do
            local square = (dx ~= 0 or dy ~= 0) and getCell():getGridSquare(here:getX() + dx, here:getY() + dy, here:getZ())
            if square and square:isFree(false) and not square:isBlockedTo(here) then
                local rank = ranked[BagPark.clutter(square) + 1]
                rank[#rank + 1] = square
            end
        end
    end
    local candidates = {}
    for _, rank in ipairs(ranked) do for _, square in ipairs(rank) do candidates[#candidates + 1] = square end end
    candidates[#candidates + 1] = here
    for _, square in ipairs(candidates) do
        if not used[square] then
            local x, y, z = ISTransferAction.GetDropItemOffset(player, square, item)
            local action = Transfer.park(player, item, square, x, y, z)
            if action then
                used[square] = true
                return action, square
            end
        end
    end
end
BagPark.placeAction = placeAction

-- Whether every bag of this plan has a square to be set down on (nothing is queued).
function BagPark.canPlace(player, plan)
    local used = {}
    for _, bag in ipairs(plan.bags) do
        if not placeAction(player, bag.item, used) then return false end
    end
    return true
end

-- A body slot is a game object, which mod data cannot keep: by name instead.
local function slotName(slot) return slot ~= nil and tostring(slot) or nil end

-- Whether this bag is worn, and what else is worn where it goes.
local function wornState(player, entry)
    local worn = Safe.read(function() return player:getWornItems() end, nil)
    local occupant
    for index = 0, worn and worn:size() - 1 or -1 do
        local slot = worn:get(index)
        local item = slot:getItem()
        if item and item:getID() == entry.id then return true end
        if item and slotName(slot:getLocation()) == entry.slot then occupant = item end
    end
    return false, occupant
end

local function plain(entry)
    return {id = entry.id, fullType = entry.fullType, slot = entry.slot, at = entry.at, left = entry.left, kept = entry.kept}
end

-- The receipt lives in the survivor's mod data too, so a reload still puts the
-- bags back on and keeps them safe from the fire.
function BagPark.save(player, receipt)
    local data = Safe.read(function() return player:getModData() end, nil)
    if not data then return end
    local bags = {}
    for _, entry in ipairs(receipt and receipt.bags or {}) do
        -- A bag left on the floor stays known, so what is in it stays safe.
        if not entry.done or entry.left then bags[#bags + 1] = plain(entry) end
    end
    -- carry: set down by Carry for an activity's room, which its own restore picks up again (Controller.restoreBags leaves it).
    data[saveKey] = #bags > 0 and {bags = bags, carry = receipt.carry} or nil
end

-- keepLeft: bags already left to the player stay closed (not tried again).
function BagPark.load(player, keepLeft)
    local data = Safe.read(function() return player:getModData() end, nil)
    local saved = data and data[saveKey]
    if type(saved) ~= "table" or type(saved.bags) ~= "table" or #saved.bags == 0 then return nil end
    local receipt = {bags = {}, carry = saved.carry}
    for _, entry in ipairs(saved.bags) do
        if entry.id and entry.fullType and entry.slot then
            local copy = plain(entry)
            if keepLeft and copy.left then copy.done = true else copy.left = nil end
            receipt.bags[#receipt.bags + 1] = copy
            if entry.at then placedIds[entry.id] = true end
        end
    end
    return #receipt.bags > 0 and receipt or nil
end

-- A bag already in the receipt is recorded anew, not twice: it is on the
-- survivor again, so whatever an older entry said of it (even one left on the
-- floor) is over.
local function forget(receipt, id)
    placedIds[id] = nil
    for index = #receipt.bags, 1, -1 do
        if receipt.bags[index].id == id then table.remove(receipt.bags, index) end
    end
end

-- Records the bags staying with the survivor, so they go back on after the
-- job too, first (from the inventory, which lightens the load before the
-- floor's are picked up). No spot: one the game drops after all is looked for
-- beside the survivor. Returns the receipt (nil when there is nothing to record).
function BagPark.keep(player, plan, receipt)
    receipt = receipt or BagPark.load(player, true)
    if not receipt and #(plan.keep or {}) == 0 and #plan.bags == 0 then return nil end
    receipt = receipt or {bags = {}}
    for index, bag in ipairs(plan.keep or {}) do
        local id = bag.item:getID()
        forget(receipt, id)
        table.insert(receipt.bags, index, {id = id, fullType = bag.item:getFullType(), slot = slotName(bag.slot), kept = true})
    end
    BagPark.save(player, receipt)
    return receipt
end

-- Queues taking each bag off and placing it, and records each in the receipt.
-- Returns the receipt, or nil when a bag has nowhere to go (nothing queued).
function BagPark.queuePlace(player, plan, receipt)
    local used, steps, entries = {}, {}, {}
    for _, bag in ipairs(plan.bags) do
        local place, square = placeAction(player, bag.item, used)
        if not place then return nil end
        local item = bag.item
        local remove = ISUnequipAction:new(player, item, 50, "place")
        local slot = bag.slot
        if not Transfer.guard(remove, function()
            if player.getWornItem and Safe.call(player, "getWornItem", slot) ~= item then return false end
            return not Transfer.protected(player, item, true)
        end, true) then return nil end
        steps[#steps + 1] = remove
        steps[#steps + 1] = place
        entries[#entries + 1] = {id = bag.item:getID(), fullType = bag.item:getFullType(), slot = slotName(bag.slot),
            at = {x = square:getX(), y = square:getY(), z = square:getZ()}, settling = true, place = place}
    end
    for _, action in ipairs(steps) do ISTimedActionQueue.add(action) end
    receipt = BagPark.keep(player, plan, receipt)
    for _, entry in ipairs(entries) do
        forget(receipt, entry.id)
        placedIds[entry.id] = true
        receipt.bags[#receipt.bags + 1] = entry
    end
    BagPark.save(player, receipt)
    return receipt
end

-- What lies within a step of the survivor or of where it was left.
local function findOnFloor(player, entry)
    local seen = {}
    local function look(square)
        if not square or seen[square] then return nil end
        seen[square] = true
        local worlds = square:getWorldObjects()
        for index = 0, worlds and worlds:size() - 1 or -1 do
            local world = worlds:get(index)
            local item = world.getItem and world:getItem()
            if item and item:getID() == entry.id and item:getFullType() == entry.fullType then return world, item, square end
        end
    end
    local at = entry.at and getCell():getGridSquare(entry.at.x, entry.at.y, entry.at.z)
    local world, item, square = look(at)
    if world then return world, item, square end
    local here = player:getCurrentSquare()
    for dx = -1, 1 do
        for dy = -1, 1 do
            world, item, square = look(here and getCell():getGridSquare(here:getX() + dx, here:getY() + dy, here:getZ()))
            if world then return world, item, square end
        end
    end
end

-- Whether our place action put the bag down. On a server the server places
-- it: the bag leaves the client's inventory, and the client's action then
-- fails its check (ISDropWorldItemAction:isValid wants the item still carried)
-- and is stopped, though it ran to the end. So a stop at full progress counts.
local function finished(action)
    if not action then return false end
    if action.secondNatureFinished and not action.secondNatureStopped then return true end
    if action.secondNatureStopped ~= true then return false end
    -- A light bag (a fanny pack) places in under a tick: its progress never moves.
    if (tonumber(action.maxTime) or 1) < 1 then return true end
    return Safe.read(function() return action.action:getJobDelta() end, 0) >= 0.99
end
BagPark.finished = finished

-- left: the bag stays on the floor, so it stays protected and remembered.
local function release(player, receipt, entry, notice, left)
    placedIds[entry.id] = left and true or nil
    entry.done, entry.left = true, left or nil
    if notice then
        receipt.notice = receipt.notice or notice
        -- Every notice, in order, for the decision log (receipt.notice keeps the first for the Now tab).
        receipt.notices = receipt.notices or {}
        receipt.notices[#receipt.notices + 1] = notice
    end
    BagPark.save(player, receipt)
end

local function where(square)
    return string.format("%d, %d", square:getX(), square:getY())
end

-- Right after the bags were set down: a bag our place action put down is done.
-- One the game dropped as it came off (the place action then had nothing to
-- place) is picked back up and placed. The flag that keeps a placed item from
-- the cleanup is not sent to clients, so what decides is whether our place
-- action finished. Returns a function that queues the next fix, or nil.
function BagPark.settle(player, receipt)
    for _, entry in ipairs(receipt and receipt.bags or {}) do
        -- A kept bag the game dropped after all (as it came off), seen while the
        -- survivor is still beside it: treated as any dropped bag, picked back up
        -- and placed (or, too heavy for that, its spot told), to limit the risk of cleanup.
        if entry.kept and not entry.done and not wornState(player, entry) and not player:getInventory():getItemById(entry.id) then
            local _, _, square = findOnFloor(player, entry)
            if square then
                entry.kept, entry.settling = nil, true
                entry.at = {x = square:getX(), y = square:getY(), z = square:getZ()}
                BagPark.save(player, receipt)
            end
        end
        if entry.settling and not entry.done then
            local inventory = player:getInventory()
            local wearing = wornState(player, entry)
            local carried = inventory:getItemById(entry.id)
            local world, item, square = findOnFloor(player, entry)
            entry.attempts = (entry.attempts or 0) + 1
            if wearing then
                -- Never came off: the next session plans again.
                release(player, receipt, entry)
            elseif entry.attempts > maxSteps then
                entry.settling = nil
                if world then
                    receipt.notice = receipt.notice or ("Your bag lies at " .. where(square) .. "; Second Nature could not place it properly.")
                    BagPark.save(player, receipt)
                else release(player, receipt, entry, "A bag could not be set down safely. Check your equipment.") end
            elseif carried and carried:getContainer() == inventory then
                -- Not on a square another of these bags already lies on.
                local used = {}
                for _, other in ipairs(receipt.bags) do
                    local spot = other ~= entry and other.at
                    local square = spot and getCell and getCell():getGridSquare(spot.x, spot.y, spot.z)
                    if square then used[square] = true end
                end
                local place, at = placeAction(player, carried, used)
                if not place then
                    release(player, receipt, entry, "There was no room nearby to set your bag down, so it is in your inventory.")
                else
                    entry.place, entry.at = place, {x = at:getX(), y = at:getY(), z = at:getZ()}
                    return function() ISTimedActionQueue.add(place) end
                end
            elseif world and finished(entry.place) and (not entry.at or (square:getX() == entry.at.x and square:getY() == entry.at.y)) then
                entry.settling, entry.place = nil, nil
                entry.at = {x = square:getX(), y = square:getY(), z = square:getZ()}
                -- Said once for each bag, so the player knows it is down and where.
                receipt.placed = receipt.placed or {}
                receipt.placed[#receipt.placed + 1] = {name = Name.of(item, "bag"), at = where(square), z = square:getZ()}
                BagPark.save(player, receipt)
            elseif world then
                -- Dropped, not placed: back into the inventory, then placed.
                entry.at = {x = square:getX(), y = square:getY(), z = square:getZ()}
                if not Capacity.room(player, inventory, item) then
                    entry.settling = nil
                    receipt.notice = receipt.notice or ("The game dropped your bag at " .. where(square)
                        .. " and it is too heavy to pick back up with what you carry.")
                    BagPark.save(player, receipt)
                else
                    local pick = Fetch.entry(item, nil, world)
                    return function() Fetch.queue(player, pick) end
                end
            else
                release(player, receipt, entry, "A bag Second Nature set down is no longer where it was left.")
            end
        end
    end
end

function BagPark.placed(item)
    if not item then return false end
    local id = Safe.read(function() return item:getID() end, nil)
    if id ~= nil and placedIds[id] then return true end
    -- Or inside one: the planks in a pack set down are not fuel.
    -- (An item on the floor is in no container: asked without a nil to index, which the game logs as an error.)
    local container = Safe.read(function() return item:getContainer() end, nil)
    local holder = container and Safe.read(function() return container:getContainingItem() end, nil)
    local outer = holder and Safe.read(function() return holder:getID() end, nil)
    return outer ~= nil and placedIds[outer] == true
end

-- The next step for one bag: "done", "manual" (with a reason), or a step to
-- queue: "walk" (square), "pick" (Fetch entry), "wear" (action).
-- strict: a bag Carry set down for room, picked up only below Heavy Load's damaging tier.
local function step(player, entry, strict)
    local inventory = player:getInventory()
    local wearing, worn = wornState(player, entry)
    if wearing then return "done" end
    local carried = inventory:getItemById(entry.id)
    if carried and carried:getFullType() == entry.fullType and carried:getContainer() == inventory then
        if worn then return "manual", "Something else is worn where a bag goes, so the bag stays in your inventory." end
        if carried:isEquipped() then return "manual", "A bag is in your hands, so Second Nature left it there." end
        local action = ISWearClothing:new(player, carried, 50)
        if not action:isValid() then return "manual", "A bag could not be put back on." end
        return "wear", action
    end
    local world, item, square = findOnFloor(player, entry)
    if not world then
        if entry.kept then return "manual", "A bag that came off for the session is not in your inventory or where it fell. Check your equipment." end
        return "manual", "A bag Second Nature set down is no longer where it was left."
    end
    local here = player:getCurrentSquare()
    if here ~= square and not square:isAdjacentTo(here) then
        -- Only as far as Second Nature looks for supplies: further off, it is the player's call.
        local reach = BagPark.reach and BagPark.reach()
        if square:getZ() ~= here:getZ() or reach and (math.abs(square:getX() - here:getX()) > reach or math.abs(square:getY() - here:getY()) > reach) then
            return "left", "Your bag is still on the floor at " .. where(square) .. ". Check there before world cleanup."
        end
        return "walk", square
    end
    if not Find.reach(player, square) then
        return "left", "Your bag is still on the floor at " .. where(square) .. ", out of reach."
    end
    -- Picked up, a bag weighs its full weight until it is worn: never into Heavy Load's damaging tier (1.5 x what the survivor can carry).
    local strains = strict and Capacity.strains(player, Capacity.carried(player) + item:getUnequippedWeight())
    if not Capacity.room(player, inventory, item) or strains then
        return "left", "Your bag is still on the floor at " .. where(square) .. ": too heavy to pick up with what you carry."
    end
    return "pick", Fetch.entry(item, nil, world)
end

-- Called at a quiet queue boundary once the job has ended. Returns the next
-- step's kind and a function that queues it, or "done" once every bag is back
-- on or left to the player (receipt.notice then says why).
function BagPark.next(player, receipt)
    for _, entry in ipairs(receipt.bags) do
        if not entry.done then
            local kind, detail = step(player, entry, receipt.carry)
            entry.attempts = (entry.attempts or 0) + 1
            if kind ~= "done" and kind ~= "manual" and kind ~= "left" and entry.attempts > maxSteps then
                local _, _, square = findOnFloor(player, entry)
                if square then kind, detail = "left", "Your bag is still on the floor at " .. where(square) .. ". Check there before world cleanup."
                else kind, detail = "manual", "A bag could not be put back on. Check your equipment." end
            end
            if kind == "left" and entry.kept then
                -- A kept bag on the floor was dropped by the game, not placed: say so, and remember where.
                local _, _, square = findOnFloor(player, entry)
                if square then
                    entry.at = {x = square:getX(), y = square:getY(), z = square:getZ()}
                    detail = "The game dropped your bag at " .. where(square) .. " and Second Nature could not pick it back up. Dropped items can be cleaned up: fetch it soon."
                end
            end
            if kind == "done" or kind == "manual" or kind == "left" then
                release(player, receipt, entry, kind ~= "done" and detail or nil, kind == "left")
            else
                return kind, function()
                    if kind == "walk" then luautils.walkAdj(player, detail, true)
                    elseif kind == "pick" then Fetch.queue(player, detail)
                    else ISTimedActionQueue.add(detail) end
                end
            end
        end
    end
    return "done"
end

-- Before the receipt is closed for good: a restore now begins counting afresh.
function BagPark.restart(receipt)
    for _, entry in ipairs(receipt and receipt.bags or {}) do entry.attempts, entry.settling, entry.place = nil, nil, nil end
end

-- The job's bags are back on or left to the player: only those still lying
-- on the floor stay known and protected.
function BagPark.close(player, receipt)
    for _, entry in ipairs(receipt and receipt.bags or {}) do
        if not entry.left then placedIds[entry.id] = nil end
    end
    BagPark.save(player, receipt)
end

function BagPark.forget(player, receipt)
    for _, entry in ipairs(receipt and receipt.bags or {}) do placedIds[entry.id] = nil end
    if player then BagPark.save(player, nil) end
end

return BagPark
