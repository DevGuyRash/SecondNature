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
