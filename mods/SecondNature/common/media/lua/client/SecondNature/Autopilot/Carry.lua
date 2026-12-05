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
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"

local Carry = {}

-- Whether `weight` more fits on the survivor once `freed` of what is carried has gone: room in the main inventory as the game's
-- check counts it, and (heavy) within what the survivor can carry. Unlimited carry always fits. False and why ("room", "load").
function Carry.fits(player, weight, heavy, freed)
    if Safe.read(function() return player:isUnlimitedCarry() end, false) == true then return true end
    local inventory = Safe.read(function() return player:getInventory() end, nil)
    if not inventory then return false, "room" end
    freed = freed or 0
    -- The game's own check (carried weight plus this within the effective capacity); with bags set down, that much less.
    if Safe.read(function() return inventory:hasRoomFor(player, weight - freed) end, false) ~= true then return false, "room" end
    if heavy then
        local max = tonumber(Safe.read(function() return player:getMaxWeight() end, 0)) or 0
        local carried = tonumber(Safe.read(function() return player:getInventoryWeight() end, 0)) or 0
        if max > 0 and carried - freed + weight > max + 0.001 then return false, "load" end
    end
    return true
end

-- Heavy Load's third tier (MoodleClock: 1.5 x what the survivor can carry), where the body is strained and loses health. A bag
-- coming off or going back on weighs its full weight in the main inventory for a moment, so neither is done past it.
function Carry.strains(player, load)
    if Safe.read(function() return player:isUnlimitedCarry() end, false) == true then return false end
    local max = tonumber(Safe.read(function() return player:getMaxWeight() end, 0)) or 0
    return max > 0 and load >= max * 1.5
end

-- The worn bags to set down so that `weight` fits: {bags = {{item, slot}}, keep = {}}, with bags empty when it fits already; nil
-- when none does it or one has nowhere to go, and "strain" when taking one off would reach the damaging tier. The bag that frees
-- the most first.
function Carry.plan(player, weight, heavy)
    if Carry.fits(player, weight, heavy) then return {bags = {}, keep = {}} end
    local bags = BagPark.wornBags(player)
    local function equipped(bag) return tonumber(Safe.read(function() return bag.item:getEquippedWeight() end, 0)) or 0 end
    Sort.sort(bags, function(a, b) return equipped(a) > equipped(b) end)
    local carried = tonumber(Safe.read(function() return player:getInventoryWeight() end, 0)) or 0
    local chosen, freed = {}, 0
    for _, bag in ipairs(bags) do
        local full = tonumber(Safe.read(function() return bag.item:getUnequippedWeight() end, 0)) or 0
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
    local data = Safe.read(function() return logic:getRecipeData() end, nil)
    local recipe = data and Safe.read(function() return data:getRecipe() end, nil)
    local outputs = recipe and Safe.read(function() return recipe:getOutputs() end, nil)
    local total = 0
    for index = 0, outputs and outputs:size() - 1 or -1 do
        local output = outputs:get(index)
        local item = Safe.read(function() return output:getItem(data) end, nil)
        if not item then
            local items = Safe.read(function() return output:getPossibleResultItems() end, nil)
            item = items and items:size() > 0 and items:get(0) or nil
        end
        if item then
            local amount = math.max(1, tonumber(Safe.read(function() return output:getIntAmount() end, 1)) or 1,
                tonumber(Safe.read(function() return output:getIntMaxAmount() end, 1)) or 1)
            total = total + (tonumber(Safe.read(function() return item:getActualWeight() end, 0)) or 0) * amount
        end
    end
    return total
end

-- ------------------------------------------------------------------ heavy products
--
-- A craft's products go into the main inventory (Actions.addOrDropItem drops one only past the inventory's own capacity, 50), so a
-- craft can load the survivor far past getMaxWeight. A heavy product of a recipe that can be done from the floor (and that no
-- carried-only recipe needs next, CraftKit's rec.setDown) is therefore set down on the survivor's square as soon as it is carried,
-- placed with the game's own ISDropWorldItemAction (never dropped, which world cleanup would take); the next step takes it from the
-- floor. A square holds 50 of weight (ISDropWorldItemAction:isValid), checked again when each product is placed.
--
-- The activity's receipt (Receipt, under its own id) says what is owed: {kinds, before (ids the survivor carried that are its own),
-- pending (products promised by queued crafts that have not been seen), placed (kind -> how many were set down)}. A product is a
-- carried item of those kinds whose id is not in `before`: exact, so the survivor's own items of the same kinds are left alone. It is
-- cleared only when nothing is pending and nothing owed is carried.
Carry.floorLimit = 50
-- A product is heavy when it alone is more than this share of what the survivor can carry.
Carry.heavyShare = 0.5
-- How long a placing action waits for products to arrive (a server sends them after the craft ends): frames, and for a restore, ms.
Carry.arrivalTicks, Carry.arrivalMs = 600, 5000

local function weightOf(item)
    return tonumber(Safe.read(function() return item:getUnequippedWeight() end, nil)) or tonumber(Safe.read(function() return item:getActualWeight() end, 0)) or 0
end
local function key(item)
    local id = Safe.read(function() return item:getID() end, nil)
    return id and string.format("%d", Num.of(id, 0)) or nil
end

function Carry.floorOf(player)
    return Safe.read(function() return ISInventoryPage.GetFloorContainer(player:getPlayerNum()) end, nil)
end

-- The items lying beside the survivor: the floor container's (the loot window's), and whatever lies on its own square (products
-- placed before the loot window has looked). Each once.
function Carry.hereItems(player, floor)
    local list, seen = {}, {}
    local function add(item)
        local id = item and key(item)
        if id and not seen[id] then seen[id] = true; list[#list + 1] = item end
    end
    floor = floor or Carry.floorOf(player)
    local held = floor and Safe.read(function() return floor:getItems() end, nil)
    for index = 0, held and held:size() - 1 or -1 do add(held:get(index)) end
    local square = Safe.read(function() return player:getCurrentSquare() end, nil)
    local objects = square and Safe.read(function() return square:getWorldObjects() end, nil)
    for index = 0, objects and objects:size() - 1 or -1 do add(Safe.read(function() return objects:get(index):getItem() end, nil)) end
    return list
end

-- What lies on a square, by weight.
function Carry.floorWeight(square)
    return square and tonumber(Safe.read(function() return square:getTotalWeightOfItemsOnFloor() end, 0)) or 0
end

-- The survivor's own square, then the open squares around it: where a product may be set down.
function Carry.squares(player)
    local here = Safe.read(function() return player:getCurrentSquare() end, nil)
    if not here then return {} end
    local list = {here}
    for dx = -1, 1 do
        for dy = -1, 1 do
            local square = (dx ~= 0 or dy ~= 0) and Safe.read(function() return getCell():getGridSquare(here:getX() + dx, here:getY() + dy, here:getZ()) end, nil)
            if square and Safe.read(function() return square:isFree(false) and not square:isBlockedTo(here) end, false) == true then list[#list + 1] = square end
        end
    end
    return list
end

-- What a craft's own inputs weigh that it uses up, from the square beside the survivor (floor) and from what is carried: the game
-- adds a craft's products before it takes the inputs away, but once it has, that much less is carried or lies there.
function Carry.credit(player, rec)
    local floor, carried = 0, 0
    if not rec then return floor, carried end
    local here = Carry.hereItems(player)
    local used = {}
    local Chores = require "SecondNature/Autopilot/Chores"
    local items = Chores.carried(player).items
    for _, slot in ipairs(rec.slots or {}) do
        if not slot.keep and not slot.uses then
            local set = {}
            for _, kind in ipairs(slot.types) do set[kind] = true end
            local need = slot.count or 1
            for _, item in ipairs(here) do
                local id = key(item)
                if need > 0 and not used[id] and set[Safe.read(function() return item:getFullType() end, "")] then
                    used[id], need, floor = true, need - 1, floor + weightOf(item)
                end
            end
            for _, row in ipairs(items) do
                local item = row.item
                local id = key(item)
                if need > 0 and id and not used[id] and set[Safe.read(function() return item:getFullType() end, "")] then
                    used[id], need, carried = true, need - 1, carried + weightOf(item)
                end
            end
        end
    end
    return floor, carried
end

Carry.words = {room = "no room in the inventory for what it makes (the game would drop it)",
    load = "what it makes is too heavy to carry without getting hurt",
    floor = "no room on the floor beside the survivor to set down what it makes"}

-- How a craft's products meet the survivor. `held`: weight of products still carried from earlier crafts of the batch; `placed`:
-- weight of the batch's products about to be set down; `freed`: what is carried that is about to go down first; `rec`: the recipe's
-- record, whose `setDown` says the products may be set down where `allowed` (the entry can restore them). The game adds products before it takes inputs, so room is judged with
-- the inputs still carried; what hurts and what is heavy, after they are gone (Carry.credit).
-- "carry" (they stay in the inventory), "place" (heavy, past what can be carried: set down at once), or nil and why: "room" (the
-- game would drop them), "load" (they would reach the hurting tier), "floor" (they would hurt and there is nowhere to set them).
function Carry.verdict(player, weight, held, placed, rec, freed, allowed)
    freed = freed or 0
    if not Carry.fits(player, held + weight, nil, freed) then return nil, "room" end
    if Safe.read(function() return player:isUnlimitedCarry() end, false) == true then return "carry" end
    local max = tonumber(Safe.read(function() return player:getMaxWeight() end, 0)) or 0
    local floorCredit, carriedCredit = Carry.credit(player, rec)
    local after = (tonumber(Safe.read(function() return player:getInventoryWeight() end, 0)) or 0) - freed - carriedCredit + held + weight
    local noRoom
    if allowed and rec and rec.setDown and max > 0 and after > max + 0.001 and (weight > max * Carry.heavyShare or Carry.strains(player, after)) then
        local square = Safe.read(function() return player:getCurrentSquare() end, nil)
        if Carry.floorWeight(square) - floorCredit + placed + weight <= Carry.floorLimit then return "place" end
        noRoom = true
    end
    if Carry.strains(player, after) then return nil, noRoom and "floor" or "load" end
    return "carry"
end

-- The full types a recipe makes, as a set: each output's possible items, and (with the craft's data) the item it picked.
function Carry.recipeKinds(recipe, data)
    local outputs = recipe and Safe.read(function() return recipe:getOutputs() end, nil)
    local kinds = {}
    for index = 0, outputs and outputs:size() - 1 or -1 do
        local output = outputs:get(index)
        local picked = data and Safe.read(function() return output:getItem(data) end, nil)
        local list = {picked}
        local items = Safe.read(function() return output:getPossibleResultItems() end, nil)
        for i = 0, items and items:size() - 1 or -1 do list[#list + 1] = items:get(i) end
        for _, item in ipairs(list) do
            local kind = Safe.read(function() return item:getFullName() end, nil)
            if kind then kinds[kind] = true end
        end
    end
    return kinds
end

function Carry.outputKinds(logic)
    local data = Safe.read(function() return logic:getRecipeData() end, nil)
    return Carry.recipeKinds(data and Safe.read(function() return data:getRecipe() end, nil), data)
end

-- How many items a craft makes (each output's amount).
function Carry.outputCount(logic)
    local data = Safe.read(function() return logic:getRecipeData() end, nil)
    local recipe = data and Safe.read(function() return data:getRecipe() end, nil)
    local outputs = recipe and Safe.read(function() return recipe:getOutputs() end, nil)
    local total = 0
    for index = 0, outputs and outputs:size() - 1 or -1 do
        total = total + math.max(1, tonumber(Safe.read(function() return outputs:get(index):getIntAmount() end, 1)) or 1)
    end
    return total
end

-- The ids of the main inventory's items, as a set.
local function carriedIds(player)
    local ids = {}
    local items = Safe.read(function() return player:getInventory():getItems() end, nil)
    for index = 0, items and items:size() - 1 or -1 do
        local id = key(items:get(index))
        if id then ids[id] = true end
    end
    return ids
end

local function receipt(player, id)
    return require("SecondNature/Autopilot/Receipt").get(player, id)
end

-- The products owed to the floor that are carried now: items of the receipt's kinds the survivor did not already have.
function Carry.owedItems(player, id)
    local record = receipt(player, id)
    if not (record and record.kinds) then return {} end
    local Chores = require "SecondNature/Autopilot/Chores"
    local found = {}
    local items = Safe.read(function() return player:getInventory():getItems() end, nil)
    for index = 0, items and items:size() - 1 or -1 do
        local item = items:get(index)
        local kind = Safe.read(function() return item:getFullType() end, nil)
        if kind and record.kinds[kind] and not (record.before or {})[key(item)] and not Chores.guarded(item) then found[#found + 1] = item end
    end
    return found
end

-- Whether the square beside the survivor can take these (weighed together) now: the weight of what they are, or nil.
function Carry.canSetDown(player, items)
    local total = 0
    for _, item in ipairs(items) do total = total + weightOf(item) end
    for _, square in ipairs(Carry.squares(player)) do
        if Carry.floorWeight(square) + total <= Carry.floorLimit then return total end
    end
    return nil
end

local function placeAction(player, item, square)
    local x, y, z = 0.5, 0.5, 0
    if square == Safe.read(function() return player:getCurrentSquare() end, nil) then
        x, y = player:getX(), player:getY()
        x, y = x - math.floor(x), y - math.floor(y)
    end
    return ISDropWorldItemAction:new(player, item, square, x, y, z, 0, false)
end

-- Sets products down on the first square around the survivor that can take each (the game refuses an item once the square would hold
-- more than 50, so it is asked again here, at the moment of placing): `queue(action)` puts each place action in the queue. What no
-- square can take stays owed. The receipt says what was set down. Returns how many were queued.
function Carry.setDownItems(player, id, items, queue)
    local squares, added, record, queued = Carry.squares(player), {}, receipt(player, id), 0
    for _, item in ipairs(items) do
        local weight = weightOf(item)
        for _, square in ipairs(squares) do
            if Carry.floorWeight(square) + (added[square] or 0) + weight <= Carry.floorLimit then
                added[square] = (added[square] or 0) + weight
                queue(placeAction(player, item, square))
                queued = queued + 1
                if record then
                    record.placed = record.placed or {}
                    local kind = Safe.read(function() return item:getFullType() end, "")
                    record.placed[kind] = (record.placed[kind] or 0) + 1
                end
                break
            end
        end
    end
    if record and queued > 0 then require("SecondNature/Autopilot/Receipt").save(player, id, record) end
    return queued
end

-- A craft that will set products down writes it on the entry's receipt before it is queued: what the survivor carries now is its own,
-- and `expect` products are to come. A Stop between the craft and the setting down is put right by the entry's restore.
function Carry.owe(player, id, kinds, expect)
    local Receipt = require "SecondNature/Autopilot/Receipt"
    local record = Receipt.get(player, id) or {v = 1, startedAt = getTimestampMs()}
    local old = record.kinds or {}
    record.kinds, record.before, record.pending = old, record.before or {}, record.pending or 0
    local items = Safe.read(function() return player:getInventory():getItems() end, nil)
    for index = 0, items and items:size() - 1 or -1 do
        local item = items:get(index)
        local kind = Safe.read(function() return item:getFullType() end, nil)
        -- A product of an earlier craft that is still carried stays owed.
        if not (kind and old[kind] and not record.before[key(item)]) then record.before[key(item)] = true end
    end
    for kind in pairs(kinds) do record.kinds[kind] = true end
    record.pending = record.pending + expect
    Receipt.save(player, id, record)
end

-- The receipt is done with once no product is awaited and none owed is carried.
function Carry.settleOwed(player, id)
    local record = receipt(player, id)
    if not (record and record.kinds) then return end
    if (record.pending or 0) <= 0 and #Carry.owedItems(player, id) == 0 then
        require("SecondNature/Autopilot/Receipt").clear(player, id)
    end
end

-- The action that follows a craft in the queue and sets its products down: it waits for them (on a server they arrive after the
-- craft's action ends, one by one), then queues a place action for each right after itself, from its own perform so that the plan
-- owns them. It does not place from a square the survivor has left.
local Placer
function Carry.placer(player, id, expect, adopt)
    if not Placer then
        require "TimedActions/ISBaseTimedAction"
        Placer = ISBaseTimedAction:derive("SNSetDownMade")
        function Placer:new(character, entry, count, take)
            local o = ISBaseTimedAction.new(self, character)
            o.id, o.expect, o.adopt, o.ticks, o.maxTime = entry, count, take, 0, -1
            o.known = carriedIds(character)
            o.square = Safe.read(function() return character:getCurrentSquare() end, nil)
            o.stopOnWalk, o.stopOnRun = false, false
            return o
        end
        function Placer:isValid() return true end
        -- The products that came since the craft was queued.
        function Placer:arrived()
            local count = 0
            for _, item in ipairs(Carry.owedItems(self.character, self.id)) do
                if not self.known[key(item)] then count = count + 1 end
            end
            return count
        end
        function Placer:update()
            self.ticks = self.ticks + 1
            if self:arrived() >= self.expect or self.ticks > Carry.arrivalTicks then self:forceComplete() end
        end
        function Placer:place()
            if self.placed then return end
            self.placed = true
            local record = receipt(self.character, self.id)
            if record then
                record.pending = math.max(0, (record.pending or 0) - self:arrived())
                require("SecondNature/Autopilot/Receipt").save(self.character, self.id, record)
            end
            if Safe.read(function() return self.character:getCurrentSquare() end, nil) ~= self.square then return end
            local last = self
            Carry.setDownItems(self.character, self.id, Carry.owedItems(self.character, self.id), function(action)
                if self.adopt then self.adopt(action) end
                ISTimedActionQueue.addAfter(last, action)
                last = action
            end)
        end
        function Placer:perform()
            self:place()
            ISBaseTimedAction.perform(self)
        end
    end
    return Placer:new(player, id, expect, adopt)
end

-- An entry's restore step for such a receipt: what a craft made and a Stop left carried is set down beside the survivor, and a
-- product still to arrive is waited for a moment.
function Carry.restoreMade(ctx, record, options)
    if options and options.quick then return nil end
    local player, id = ctx.player, ctx.entry.id
    local items = Carry.owedItems(player, id)
    local step = {phase = id .. "-restore", key = "setdown", kind = "setdown"}
    if #items > 0 then
        if not Carry.canSetDown(player, items) then
            step.wait, step.message = true, "There is no room on the floor here to set down what it made"
            return step
        end
        step.message = "Setting down what it made."
        step.queue = function() Carry.setDownItems(player, id, items, ISTimedActionQueue.add) end
        return step
    end
    if (record.pending or 0) > 0 then
        local now = getTimestampMs()
        record.since = record.since or now
        if now - record.since < Carry.arrivalMs then
            step.wait, step.message = true, "Waiting for what it made to arrive"
            return step
        end
        record.pending = 0
    end
    return nil
end

-- What the restore tells the player: the products set down are on the square (a note on the card, and what the restore says).
function Carry.differences(record)
    local parts = {}
    for kind, count in pairs(record and record.placed or {}) do
        local name = type(getItemDisplayName) == "function" and getItemDisplayName(kind) or kind
        parts[#parts + 1] = count .. " " .. name
    end
    table.sort(parts)
    if #parts == 0 then return {} end
    return {"Set down on the square beside the survivor, too heavy to carry: " .. table.concat(parts, ", ") .. "."}
end

-- A plan's own note about what was set down by the batch that just ended, once.
function Carry.noteSetDown(ctx)
    local record = receipt(ctx.player, ctx.entry.id)
    local texts = ctx.plan and record and Carry.differences(record) or {}
    if #texts == 0 then return end
    ctx.plan.notes = ctx.plan.notes or {}
    for _, text in ipairs(texts) do ctx.plan.notes[#ctx.plan.notes + 1] = text end
    record.placed = nil
    require("SecondNature/Autopilot/Receipt").save(ctx.player, ctx.entry.id, record)
end

-- What a recipe's outputs weigh with no craft under way: each output's first possible item times the most it can make.
function Carry.recipeWeight(recipe)
    local outputs = Safe.read(function() return recipe:getOutputs() end, nil)
    local total = 0
    for index = 0, outputs and outputs:size() - 1 or -1 do
        local output = outputs:get(index)
        local items = Safe.read(function() return output:getPossibleResultItems() end, nil)
        local item = items and items:size() > 0 and items:get(0) or nil
        if item then
            local amount = math.max(1, tonumber(Safe.read(function() return output:getIntAmount() end, 1)) or 1,
                tonumber(Safe.read(function() return output:getIntMaxAmount() end, 1)) or 1)
            total = total + (tonumber(Safe.read(function() return item:getActualWeight() end, 0)) or 0) * amount
        end
    end
    return total
end

return Carry
