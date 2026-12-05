-- Carry: the one place that decides whether what an activity is about to take or make fits on the survivor, and makes room the way
-- the Yoga setup does (BagPark) when it does not, so that nothing Second Nature does ends up on the ground for want of room.
--
-- The game's own rules, read from B42.22.2:
--   * What the game drops: ISUninstallVehiclePart:complete puts a part on the survivor's square when the main inventory has no room
--     for it (ItemContainer.hasRoomFor); a craft's outputs go through Actions.addOrDropItem (ISHandcraftAction:performRecipe), which
--     puts an output on the square when the carried weight is then past the inventory's effective capacity (50, 65 Organized).
--     Harvests, fishing-net catches, media taken out of a TV, a dressing taken off and a part that fails to go back on are added
--     past capacity instead, and picking up refuses when there is no room: none of those leaves anything down.
--   * What hurts: past getMaxWeight the Heavy Load moodle rises, and at its third tier the hands and arms lose health
--     (0.27.0's carry guard), so what Mechanics carries stays within it.
--   * Making room: only bags the survivor wears are set down, beside the survivor, with the game's place action (BagPark), the
--     heaviest first, never when coming off would reach Heavy Load's damaging tier. They go in Yoga's bag receipt (state.bagPark,
--     kept with the survivor), marked as Carry's: the activity that set them down picks them up again in its own restore (after the
--     part is back, after a Stop, after a load); Controller.restoreBags does it once nothing is owed and the work did not begin.
local BagPark = require "SecondNature/Autopilot/BagPark"

local Carry = {}

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

-- Whether `weight` more fits on the survivor once `freed` of what is carried has gone: room in the main inventory as the game's
-- check counts it, and (heavy) within what the survivor can carry. Unlimited carry always fits. False and why ("room", "load").
function Carry.fits(player, weight, heavy, freed)
    if read(function() return player:isUnlimitedCarry() end, false) == true then return true end
    local inventory = read(function() return player:getInventory() end, nil)
    if not inventory then return false, "room" end
    freed = freed or 0
    -- The game's own check (carried weight plus this within the effective capacity); with bags set down, that much less.
    if read(function() return inventory:hasRoomFor(player, weight - freed) end, false) ~= true then return false, "room" end
    if heavy then
        local max = tonumber(read(function() return player:getMaxWeight() end, 0)) or 0
        local carried = tonumber(read(function() return player:getInventoryWeight() end, 0)) or 0
        if max > 0 and carried - freed + weight > max + 0.001 then return false, "load" end
    end
    return true
end

-- Heavy Load's third tier (MoodleClock: 1.5 x what the survivor can carry), where the body is strained and loses health. A bag
-- coming off or going back on weighs its full weight in the main inventory for a moment, so neither is done past it.
function Carry.strains(player, load)
    if read(function() return player:isUnlimitedCarry() end, false) == true then return false end
    local max = tonumber(read(function() return player:getMaxWeight() end, 0)) or 0
    return max > 0 and load >= max * 1.5
end

-- The worn bags to set down so that `weight` fits: {bags = {{item, slot}}, keep = {}}, with bags empty when it fits already; nil
-- when none does it or one has nowhere to go, and "strain" when taking one off would reach the damaging tier. The bag that frees
-- the most first.
function Carry.plan(player, weight, heavy)
    if Carry.fits(player, weight, heavy) then return {bags = {}, keep = {}} end
    local bags = BagPark.wornBags(player)
    local function equipped(bag) return tonumber(read(function() return bag.item:getEquippedWeight() end, 0)) or 0 end
    table.sort(bags, function(a, b) return equipped(a) > equipped(b) end)
    local carried = tonumber(read(function() return player:getInventoryWeight() end, 0)) or 0
    local chosen, freed = {}, 0
    for _, bag in ipairs(bags) do
        local full = tonumber(read(function() return bag.item:getUnequippedWeight() end, 0)) or 0
        if Carry.strains(player, carried - freed - equipped(bag) + full) then return nil, "strain" end
        chosen[#chosen + 1] = bag
        freed = freed + equipped(bag)
        if Carry.fits(player, weight, heavy, freed) then
            local plan = {bags = chosen, keep = {}}
            if not BagPark.canPlace(player, plan) then return nil end
            return plan
        end
    end
    return nil
end

-- Queues setting the plan's bags down beside the survivor and writes them in the bag receipt. True when queued.
function Carry.park(player, state, plan)
    if not state or #plan.bags == 0 then return #plan.bags == 0 end
    local receipt = BagPark.queuePlace(player, plan, state.bagPark)
    if not receipt then return false end
    receipt.carry, receipt.parkedAt = true, getTimestampMs()
    BagPark.save(player, receipt)
    state.bagPark = receipt
    return true
end

-- The next step of picking Carry's bags back up and putting them on, as a restore step of the activity that set them down
-- ({phase, key, kind, message, queue}), or nil once every one is back on or left to the player (said in the plan's notes).
function Carry.restore(ctx, phase)
    local state, player = ctx.state, ctx.player
    local receipt = state and state.bagPark
    if not (receipt and receipt.carry) then return nil end
    if not receipt.restoring then BagPark.restart(receipt); receipt.restoring = true end
    local kind, queue = BagPark.next(player, receipt)
    if kind ~= "done" then
        -- Each step is its own key: BagPark counts each bag's steps itself.
        receipt.steps = (receipt.steps or 0) + 1
        local message = kind == "wear" and "Putting your bag back on" or kind == "walk" and "Walking to the bag set down" or "Picking up the bag set down"
        return {phase = phase, key = "bags:" .. receipt.steps, kind = "bags", message = message .. ".", queue = queue}
    end
    -- What could not be picked up is said: in the plan's notes, or on the card after a Stop, and on the status line.
    for _, text in ipairs(receipt.notices or {}) do
        local list = ctx.plan and ctx.plan or state
        local key = ctx.plan and "notes" or "restoreNotes"
        list[key] = list[key] or {}
        list[key][#list[key] + 1] = text
    end
    if receipt.notice then state.bagNotice = receipt.notice end
    state.bagPark = nil
    BagPark.close(player, receipt)
    return nil
end

-- What a craft makes, by weight: each output's item for the inputs the logic chose (OutputScript.getItem, which follows the
-- recipe's mapping: a box of .45 makes .45 rounds, not the first kind the recipe lists), else its first possible item, times the
-- most it can make.
function Carry.outputWeight(logic)
    local data = read(function() return logic:getRecipeData() end, nil)
    local recipe = data and read(function() return data:getRecipe() end, nil)
    local outputs = recipe and read(function() return recipe:getOutputs() end, nil)
    local total = 0
    for index = 0, outputs and outputs:size() - 1 or -1 do
        local output = outputs:get(index)
        local item = read(function() return output:getItem(data) end, nil)
        if not item then
            local items = read(function() return output:getPossibleResultItems() end, nil)
            item = items and items:size() > 0 and items:get(0) or nil
        end
        if item then
            local amount = math.max(1, tonumber(read(function() return output:getIntAmount() end, 1)) or 1,
                tonumber(read(function() return output:getIntMaxAmount() end, 1)) or 1)
            total = total + (tonumber(read(function() return item:getActualWeight() end, 0)) or 0) * amount
        end
    end
    return total
end

-- ------------------------------------------------------------------ heavy products
--
-- A craft's products go into the main inventory (Actions.addOrDropItem drops one only past the inventory's own capacity, 50), so a
-- craft can load the survivor far past getMaxWeight. A recipe that can be done from the floor therefore has its products set down
-- on the survivor's square as soon as they are carried, placed with the game's own ISDropWorldItemAction (never dropped, which
-- world cleanup would take), and the next step takes them from the floor. A square holds 50 of weight (ISDropWorldItemAction:isValid).
Carry.floorLimit = 50

-- What lies on the survivor's own square, by weight.
function Carry.floorWeight(player)
    local square = read(function() return player:getCurrentSquare() end, nil)
    return square and tonumber(read(function() return square:getTotalWeightOfItemsOnFloor() end, 0)) or 0
end

-- How a craft's products meet the survivor, given the weight of products still carried from earlier crafts (held) and the weight
-- about to be set down (placed), with `freed` of what is carried about to go down first (Carry.setDown): "carry" (they stay in the inventory), "place" (past what can be carried, from the floor: set down at
-- once), or nil and why: "room" (the game would drop them), "load" (they would reach the hurting tier), "floor" (nowhere to set them).
Carry.words = {room = "no room in the inventory for what it makes (the game would drop it)",
    load = "what it makes is too heavy to carry without getting hurt",
    floor = "no room on the floor beside the survivor to set down what it makes"}

function Carry.verdict(player, weight, held, placed, floorRecipe, freed)
    freed = freed or 0
    if not Carry.fits(player, held + weight, nil, freed) then return nil, "room" end
    if read(function() return player:isUnlimitedCarry() end, false) == true then return "carry" end
    local max = tonumber(read(function() return player:getMaxWeight() end, 0)) or 0
    local after = (tonumber(read(function() return player:getInventoryWeight() end, 0)) or 0) - freed + held + weight
    if floorRecipe and max > 0 and after > max + 0.001 then
        if Carry.floorWeight(player) + placed + weight > Carry.floorLimit then return nil, "floor" end
        return "place"
    end
    if Carry.strains(player, after) then return nil, "load" end
    return "carry"
end

-- The full types a recipe makes, as a set: each output's possible items, and (with the craft's data) the item it picked.
function Carry.recipeKinds(recipe, data)
    local outputs = recipe and read(function() return recipe:getOutputs() end, nil)
    local kinds = {}
    for index = 0, outputs and outputs:size() - 1 or -1 do
        local output = outputs:get(index)
        local picked = data and read(function() return output:getItem(data) end, nil)
        local list = {picked}
        local items = read(function() return output:getPossibleResultItems() end, nil)
        for i = 0, items and items:size() - 1 or -1 do list[#list + 1] = items:get(i) end
        for _, item in ipairs(list) do
            local kind = read(function() return item:getFullName() end, nil)
            if kind then kinds[kind] = true end
        end
    end
    return kinds
end

-- What the floor recipes among these recipe records ({recipe, floor}) make: the kinds a cut batch may have left carried.
function Carry.floorKinds(recs)
    local kinds = {}
    for _, rec in ipairs(recs) do
        if rec.floor then for kind in pairs(Carry.recipeKinds(rec.recipe)) do kinds[kind] = true end end
    end
    return kinds
end

function Carry.outputKinds(logic)
    local data = read(function() return logic:getRecipeData() end, nil)
    return Carry.recipeKinds(data and read(function() return data:getRecipe() end, nil), data)
end

-- The main inventory's item ids, as a set.
function Carry.inventoryIds(player)
    local ids = {}
    local items = read(function() return player:getInventory():getItems() end, nil)
    for index = 0, items and items:size() - 1 or -1 do
        local id = read(function() return items:get(index):getID() end, nil)
        if id then ids[tonumber(tostring(id))] = true end
    end
    return ids
end

-- The game's place action for an item, on the survivor's own square.
local function placeAction(player, item, square)
    local x, y = player:getX(), player:getY()
    return ISDropWorldItemAction:new(player, item, square, x - math.floor(x), y - math.floor(y), 0, 0, false)
end

-- The carried items of these kinds (that are not favourites, worn or held), heaviest first, that are not in `skip` (ids).
function Carry.carriedOf(player, kinds, skip)
    local Chores = require "SecondNature/Autopilot/Chores"
    local found = {}
    local items = read(function() return player:getInventory():getItems() end, nil)
    for index = 0, items and items:size() - 1 or -1 do
        local item = items:get(index)
        local kind = read(function() return item:getFullType() end, nil)
        local id = read(function() return item:getID() end, nil)
        if kind and kinds[kind] and not (skip and id and skip[tonumber(tostring(id))]) and not Chores.guarded(item) then found[#found + 1] = item end
    end
    return found
end

-- What is carried of these kinds that is owed to the floor: while the survivor is past what it can carry, all of it. {} when nothing is
-- owed; nil and "floor" when the square cannot take it (ISDropWorldItemAction:isValid refuses past 50).
function Carry.owedDown(player, kinds)
    if read(function() return player:isUnlimitedCarry() end, false) == true then return {} end
    local max = tonumber(read(function() return player:getMaxWeight() end, 0)) or 0
    local carried = tonumber(read(function() return player:getInventoryWeight() end, 0)) or 0
    if max <= 0 or carried <= max + 0.001 then return {} end
    local found = Carry.carriedOf(player, kinds)
    local weight = 0
    for _, item in ipairs(found) do weight = weight + (tonumber(read(function() return item:getUnequippedWeight() end, 0)) or 0) end
    if #found > 0 and Carry.floorWeight(player) + weight > Carry.floorLimit then return nil, "floor" end
    return found
end

-- The weight of what Carry.owedDown names (0 when nothing, or no room for it).
function Carry.owedWeight(player, kinds)
    local weight = 0
    for _, item in ipairs(Carry.owedDown(player, kinds) or {}) do
        weight = weight + (tonumber(read(function() return item:getUnequippedWeight() end, 0)) or 0)
    end
    return weight
end

-- Queues setting down what is owed to the floor (Carry.owedDown): true and how many, or false when there is nowhere to put it.
function Carry.setDown(player, kinds)
    local found = Carry.owedDown(player, kinds)
    if not found then return false, 0 end
    local square = read(function() return player:getCurrentSquare() end, nil)
    if not square then return #found == 0, 0 end
    for _, item in ipairs(found) do ISTimedActionQueue.add(placeAction(player, item, square)) end
    return true, #found
end

-- A craft that sets its products down writes their kinds on the entry's receipt before the craft is queued, so that a Stop between the
-- craft and the setting down is put right by the entry's restore (Carry.restoreMade); the entry clears it once nothing is owed.
function Carry.owe(player, id, kinds)
    local Receipt = require "SecondNature/Autopilot/Receipt"
    local record = Receipt.get(player, id) or {v = 1, startedAt = getTimestampMs()}
    record.kinds = record.kinds or {}
    for kind in pairs(kinds) do record.kinds[kind] = true end
    Receipt.save(player, id, record)
end

-- The receipt is done with when nothing it names is owed to the floor.
function Carry.settleOwed(player, id)
    local Receipt = require "SecondNature/Autopilot/Receipt"
    local record = Receipt.get(player, id)
    if not (record and record.kinds) then return end
    local found = Carry.owedDown(player, record.kinds)
    if found and #found == 0 then Receipt.clear(player, id) end
end

-- An entry's restore step for such a receipt: what a craft made and a Stop left carried past the limit is set down beside the survivor.
function Carry.restoreMade(ctx, record, options)
    if options and options.quick then return nil end
    local player, id = ctx.player, ctx.entry.id
    local kinds = record and record.kinds or {}
    local found = Carry.owedDown(player, kinds)
    if found and #found == 0 then return nil end
    local step = {phase = id .. "-restore", key = "setdown", kind = "setdown"}
    if not found then step.blocked = "there is no room on the floor here to set down what it made"; return step end
    step.message = "Setting down what it made."
    step.queue = function() Carry.setDown(player, kinds) end
    return step
end

-- The action that follows a craft in the queue and sets its products down: it waits a moment for them (on a server they arrive
-- after the craft's action ends), then queues a place action for each right after itself.
local Placer
function Carry.placer(player, kinds, before)
    if not Placer then
        require "TimedActions/ISBaseTimedAction"
        Placer = ISBaseTimedAction:derive("SNSetDownMade")
        function Placer:new(character, made, seen)
            local o = ISBaseTimedAction.new(self, character)
            o.kinds, o.before, o.ticks, o.maxTime = made, seen, 0, -1
            o.stopOnWalk, o.stopOnRun = false, false
            return o
        end
        function Placer:isValid() return true end
        -- True once the products were found and set down (once).
        function Placer:place()
            if self.placed then return true end
            local found = Carry.carriedOf(self.character, self.kinds, self.before)
            if #found == 0 then return false end
            local square = read(function() return self.character:getCurrentSquare() end, nil)
            if not square then return false end
            self.placed = true
            local after = self
            for _, item in ipairs(found) do
                local action = placeAction(self.character, item, square)
                ISTimedActionQueue.addAfter(after, action)
                after = action
            end
            return true
        end
        function Placer:update()
            self.ticks = self.ticks + 1
            if self:place() or self.ticks > 240 then self:forceComplete() end
        end
        function Placer:perform()
            self:place()
            ISBaseTimedAction.perform(self)
        end
    end
    return Placer:new(player, kinds, before)
end

-- What a recipe's outputs weigh with no craft under way: each output's first possible item times the most it can make.
function Carry.recipeWeight(recipe)
    local outputs = read(function() return recipe:getOutputs() end, nil)
    local total = 0
    for index = 0, outputs and outputs:size() - 1 or -1 do
        local output = outputs:get(index)
        local items = read(function() return output:getPossibleResultItems() end, nil)
        local item = items and items:size() > 0 and items:get(0) or nil
        if item then
            local amount = math.max(1, tonumber(read(function() return output:getIntAmount() end, 1)) or 1,
                tonumber(read(function() return output:getIntMaxAmount() end, 1)) or 1)
            total = total + (tonumber(read(function() return item:getActualWeight() end, 0)) or 0) * amount
        end
    end
    return total
end

return Carry
