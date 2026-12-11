require "ISUI/ISInventoryPaneContextMenu"
require "TimedActions/ISTakeWaterAction"
require "TimedActions/ISWaitWhileGettingUp"
require "TimedActions/ISWearClothing"
local Fluids = require "SecondNature/Autopilot/Fluids"
local Find = require "SecondNature/Core/Items/Find"
local IntakeGuard = require "SecondNature/Autopilot/IntakeGuard"

local Handles = require "SecondNature/Autopilot/Handles"
local SurvivalRoute = require "SecondNature/Autopilot/SurvivalRoute"
local WaterSources = {}
local Needs = require "SecondNature/Autopilot/SurvivalNeeds"
Handles.WaterSources = WaterSources

local function reachable(player, object)
    local here, square = player:getSquare(), object:getSquare()
    return SurvivalRoute.waterInReach(player,here,square)
end

function WaterSources.inspect(player, object, part)
    part = part or object
    -- Most things on a square hold no fluid: that is the cheap question, asked first.
    if part:getMasterObject() ~= object or object:getFluidAmount() <= 0 or not reachable(player, part) then return nil end
    local square = object:getSquare()
    if not square then return nil end
    local ground = instanceof(object, "IsoWorldInventoryObject")
    local partSquare=part:getSquare()
    local mode = ground and "take" or "interact"
    if not (Find.permitted(player, square, mode) and Find.permitted(player, partSquare, mode)) then return nil end
    if instanceof(object, "IsoThumpable") and object:isLockedToCharacter(player) then return nil end
    if object:getFluidAmount() <= 0 or object:isTaintedWater() and not Fluids.allowTainted then return nil end
    local item = ground and object:getItem() or nil
    if item and item:isSealed() then
        return nil, "A nearby fluid container is sealed. Open it before using it as a supply."
    end
    local fluid = object:getFluidContainer()
    local description, direct
    if fluid and not fluid:isEmpty() then
        local reason
        description, reason = Fluids.inspect(fluid)
        if not description then return nil, reason end
        direct = Fluids.isWater(fluid) and object:hasWater()
        if not direct then
            if not fluid:canPlayerEmpty() then return nil, "A nearby fluid supply cannot currently be opened or poured." end
            if item and Fluids.drinkable(item, fluid) then return nil end
            if not description.food and not description.water then return nil end
            description.needsVessel = true
        end
    else
        local primary = object:getPrimaryFluid()
        if not object:hasWater() or primary ~= Fluid.Water
                and not (Fluids.allowTainted and Fluid.TaintedWater and primary == Fluid.TaintedWater) then return nil end
        direct = true
    end
    local remaining = object:getFluidAmount()
    if direct then
        local quench = remaining * WaterSources.thirstPerLiter()
        description = {fluid = fluid, remainingLiters = remaining, hungerEffect = 0, thirstEffect = quench,
            hungerRelief = 0, thirstRelief = quench, food = false, water = true, calories = 0}
    end
    return {object = object, part = part, item = item, square = square, remainingLiters = remaining,
        description = description, directDrink = direct}
end

-- How much thirst a litre of water takes away, as the game's water says
-- (the script's -50 reads back already scaled, as -0.5 a litre). A reading
-- outside any sensible range keeps the installed game's 0.5.
local perLiter
function WaterSources.thirstPerLiter()
    if perLiter then return perLiter end
    local ok, change = pcall(function() return Fluid.Water:getProperties():getThirstChange() end)
    perLiter = ok and type(change) == "number" and -change >= 0.05 and -change <= 5 and -change or 0.5
    return perLiter
end

function WaterSources.scan(player)
    local result, seen = {}, {}
    local here = player:getSquare()
    if not here then return result end
    local function visit(objects)
        for index = 0, objects:size() - 1 do
            local part = objects:get(index)
            local object = part:getMasterObject()
            if object and not seen[object] then
                local source, reason = WaterSources.inspect(player, object, part)
                if source then result[#result + 1] = source; seen[object] = true end
                result.reason = result.reason or reason
            end
        end
    end
    for x = here:getX() - 1, here:getX() + 1 do
        for y = here:getY() - 1, here:getY() + 1 do
            local square = getCell():getGridSquare(x, y, here:getZ())
            if square then
                visit(square:getObjects())
                visit(square:getWorldObjects())
            end
        end
    end
    return result
end

function WaterSources.choose(player, rejected, object)
    local best
    for _, source in ipairs(WaterSources.scan(player)) do
        local rejection=Needs.supplyRejected(rejected,source.object)
        if source.directDrink and not rejection and (not object or source.object == object)
                and (not best or source.remainingLiters > best.remainingLiters) then best = source end
    end
    return best
end

function WaterSources.drink(player, source)
    local current, reason = WaterSources.inspect(player, source.object, source.part)
    if not current then return false, reason or "The nearby water source is empty, unsafe, or no longer reachable." end
    if not current.directDrink then return false, "Transfer this nearby fluid supply into a drinking vessel first." end
    local action = ISTakeWaterAction:new(player, nil, current.object, false)
    if not action:isValid() then return false, "The game currently refuses drinking from this water source. Make room in your inventory." end
    if isClient() and action.start then
        local start, valid = action.start, action.isValid
        function action:isValid(...)
            local allowed = valid(self, ...)
            if not allowed then self.secondNatureDrinkInvalid = true end
            return allowed
        end
        function action:start(...)
            self.secondNatureMeteredDrink = nil
            local world = self.waterObject
            -- Keep the existing behavior for external plumbing and the 10000 mains reading.
            if world == current.object and world:getSquare() == current.square and world.getUsesExternalWaterSource
                    and world:getUsesExternalWaterSource() == false then
                local amount = world:getFluidAmount()
                if amount > 0 and amount < 10000 then self.secondNatureMeteredDrink = world end
            end
            return start(self, ...)
        end
    end
    IntakeGuard.bind(action, function(self)
        if self.waterObject ~= current.object then return false end
        local live = WaterSources.inspect(self.character, self.waterObject, source.part)
        return live ~= nil and live.directDrink
    end, "transferFluid")
    if player:isSitOnGround() then ISTimedActionQueue.add(ISWaitWhileGettingUp:new(player)) end
    local mask = ISInventoryPaneContextMenu.getEatingMask(player, true)
    ISTimedActionQueue.add(action)
    if mask then ISTimedActionQueue.add(ISWearClothing:new(player, mask, 50)) end
    return true, nil, action
end

return WaterSources
