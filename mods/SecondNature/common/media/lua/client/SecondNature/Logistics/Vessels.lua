-- The stock steps on one vessel: fetch it from a shelf or the ground, pour into
-- another, put it back. Each finds the vessel again by id afterwards, because a
-- multiplayer move or sync may have replaced the object.
local Watch = require "SecondNature/Core/Items/Watch"
local Capacity = require "SecondNature/Core/Items/Capacity"
local Transfer = require "SecondNature/Core/Items/Transfer"
local Loans = require "SecondNature/Core/Items/Loans"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("logistics")
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
require "TimedActions/ISInventoryTransferUtil"

local Vessels = {}
-- Litres are Java floats that a pour rounds every frame.
Vessels.TOLERANCE = 0.02

local finite = Num.finite

-- What a pour of have into free moves, rounded as the game rounds it.
function Vessels.amount(have, free)
    if not finite(have) or not finite(free) then return nil end
    local most = math.min(have, free)
    local rounded = FluidUtil.roundTransfer(most)
    local amount = finite(rounded) and math.min(most, rounded) or 0
    return amount > 0 and amount or nil
end

-- The liquid of a vessel, carried or standing on the ground.
function Vessels.fluid(item)
    local ground = item.getWorldItem and item:getWorldItem()
    local standing = ground and ground:getItem() == item and ground:getFluidContainer()
    if standing and standing:getOwner() == ground then return standing end
    return item:getFluidContainer()
end

-- The game cannot pour out of, or into, a vessel that is not carried, except
-- one that stands on the ground with its own liquid.
local function pourable(item)
    local fluid = item and Vessels.fluid(item)
    return fluid and fluid:canPlayerEmpty() and fluid or nil
end

local function reading(flow, id)
    local item = Watch.find(flow.player, id)
    local fluid = item and Vessels.fluid(item)
    return fluid and fluid:getAmount()
end

-- Pours source into target. done(litres), or failed(why) with nothing moved.
function Vessels.pour(flow, source, target, opts)
    local a, b = pourable(source), pourable(target)
    if not a or not b or not FluidContainer.CanTransfer(a, b) then return opts.failed("The game does not allow pouring between these") end
    local amount = Vessels.amount(a:getAmount(), b:getFreeCapacity())
    if not amount then return opts.failed("There is nothing to pour or no room for it") end
    local from, id, before = source:getID(), target:getID(), b:getAmount()
    local function gained()
        local now = reading(flow, id)
        return now and now - before or 0
    end
    log:detail("pour.step", { litres = string.format("%.3f", amount), from = Log.describe.item(source, flow.player),
        into = Log.describe.item(target, flow.player) }, flow.player)
    local enough = math.max(amount * 0.5, amount - math.max(Vessels.TOLERANCE, amount * 0.02))
    local function full()
        local litres = gained()
        if litres >= enough then return litres end
    end
    local function settled(litres)
        flow.liters = flow.liters + litres
        return opts.done(litres)
    end
    -- What arrived counts, however the action ended.
    local function ended(why)
        return function()
            local litres = gained()
            if litres > 0 and not why then return settled(litres) end
            flow.liters = flow.liters + math.max(0, litres)
            return opts.failed(why or "The game did not confirm the pour")
        end
    end
    flow:act({ op = "pour", lasting = function() return Watch.find(flow.player, from) ~= nil and Watch.find(flow.player, id) ~= nil end,
        limitMs = 300000, begin = function()
        require "Fluids/ISFluidTransferAction"
        local source_, target_ = ISFluidContainer:new(a), ISFluidContainer:new(b)
        ISTimedActionQueue.add(ISFluidTransferAction:new(flow.player, source_, source_:getFluidObject(), target_, target_:getFluidObject(), amount))
    end }, function() flow:await(full, settled, ended()) end, function(why) flow:await(full, settled, ended(why), 1500) end)
end

-- Where a vessel on the ground stands, so it can be put back the same way; nil
-- when the game could not reproduce it.
function Vessels.spot(player, item)
    local object = item.getWorldItem and item:getWorldItem()
    local square = object and object:getSquare()
    if not square or object:getItem() ~= item or object:isExtendedPlacement() or Watch.equipped(player, item) then return nil end
    local x, y, z = object:getOffX(), object:getOffY(), object:getOffZ()
    if not finite(x) or not finite(y) or x <= 0 or x >= 1 or y <= 0 or y >= 1 or not finite(z) or math.abs(z) > 0.00002
        or Capacity.onFloor(square) >= Capacity.FLOOR then return nil end
    return { square = square, x = x, y = y, z = z, rotation = item:getWorldZRotation() }
end

-- The loan (Core/Items/Loans) of a vessel that is about to be fetched: it goes back where it came from, a vessel that stood on
-- the ground as it stood (its place and its turn, when the game can reproduce them). The caller's own table becomes the loan,
-- keeping its id and what it knows of itself. False when the vessel is carried already.
local function borrow(player, loan)
    local made = Loans.exact(player, loan.item)
    if not made then return false end
    if made.floor then
        local spot = Vessels.spot(player, loan.item)
        if spot then made.floor.rotation = spot.rotation else made.floor = nil end
    end
    Tables.assign(loan, made)
    return true
end

-- What may go back: the flow keeps the survivor where the work is, so every place is in reach and nothing guards the move.
local giving = {floor = function() return true end, origin = function() return true end, guard = function() return true end,
    allowed = function() return true end}

-- Brings loan.item to the main inventory. done(item) with the object it now is.
function Vessels.fetch(flow, loan, done, failed)
    local main = flow.player:getInventory()
    borrow(flow.player, loan)
    flow:act({ op = "fetch", begin = function()
        ISTimedActionQueue.add(Transfer.move(flow.player, loan.item, loan.origin, main))
    end }, function()
        flow:await(function() return main:getItemWithID(loan.id) end, function(item)
            loan.item = item
            log:detail("pour.fetched", { item = Log.describe.item(item, flow.player), from = Log.describe.container(loan.origin, flow.player) }, flow.player)
            return done(item)
        end, function() return failed("The vessel did not arrive in your inventory") end)
    end, failed)
end

-- Puts a fetched vessel back where it came from.
function Vessels.giveBack(flow, loan, done, failed)
    local player = flow.player
    local item = Watch.find(player, loan.id)
    if not item or item:getContainer() ~= player:getInventory() then return failed("The vessel is no longer in your inventory") end
    loan.items = {item}
    local action, notice = Loans.give(player, loan, giving)
    if not action then return failed(notice or "The vessel could not be put back") end
    flow:act({ op = "return", begin = function() ISTimedActionQueue.add(action) end }, function()
        local function sameVessel(candidate) return candidate:getID() == loan.id end
        flow:await(function()
            if loan.floor then return (Watch.eachNearby(player, sameVessel)) end
            return loan.origin:getItemWithID(loan.id)
        end, function(back)
            loan.item = back
            log:detail("pour.returned", { item = Log.describe.item(back, player), to = Log.describe.container(loan.origin, player) }, player)
            return done(back)
        end, function()
            if Vessels.held(flow, loan) then return failed("The vessel could not be put back") end
            return done(nil)
        end)
    end, failed)
end

-- A vessel that was fetched and is still with the player.
function Vessels.held(flow, loan)
    if not loan or not loan.item then return false end
    return Watch.findCarried(flow.player, loan.id) ~= nil
end

return Vessels
