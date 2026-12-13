require "ISUI/ISInventoryPaneContextMenu"
require "TimedActions/ISDrinkFluidAction"
local Safe = require "SecondNature/Core/Lang/Safe"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Fluids = require "SecondNature/Autopilot/Fluids"
local Capacity = require "SecondNature/Core/Items/Capacity"
local Recipes = require "SecondNature/Core/Items/Recipes"
local IntakeGuard = require "SecondNature/Autopilot/IntakeGuard"
local Needs = require "SecondNature/Autopilot/SurvivalNeeds"

local Handles = require "SecondNature/Autopilot/Handles"
local Tables = require "SecondNature/Core/Lang/Tables"
-- Zero is satisfied; negative hunger is the game's stuffed range. Only ignore
-- floating-point residue, never an entire percentage point of unmet need.
local Consumables = {careThreshold = Needs.careThreshold, restoredThreshold = Needs.restoredThreshold,
    pairedNeedThreshold = 0.01}
Handles.Consumables = Consumables

local function safeScriptFood(script)
    return not script:isCantEat() and script:getPoisonPower() <= 0 and script:getFoodSicknessChange() <= 0
        and not script:isAlcoholic() and not script:isDangerousUncooked()
end

-- The craft surface and the containers an opener may come from are the same
-- for every sealed item in one scan: inside Consumables.scan they are looked
-- up once for the scan, and outside one each time, as before.
-- No pcall, so an error keeps its own trace: a batch belongs to the moment it
-- began, and one left behind by an error is simply not that moment.
local places, placesAt = nil, nil
function Consumables.scan(fn, ...)
    local now = Clock.wallMs()
    local outer = places == nil or placesAt ~= now
    if outer then places, placesAt = {}, now end
    local a, b, c = fn(...)
    if outer then places = nil end
    return a, b, c
end

local function surroundings(player, logic, includeNearby)
    local key = includeNearby and "near" or "carried"
    local byPlayer = places and places[player]
    if byPlayer and byPlayer[key] then return byPlayer[key] end
    local containers = ArrayList.new()
    local available = ISInventoryPaneContextMenu.getContainers(player)
    local inventory = player:getInventory()
    for index = 0, available:size() - 1 do
        local container = available:get(index)
        if includeNearby or container:getOutermostContainer() == inventory then containers:add(container) end
    end
    local place = {surface = logic:findCraftSurface(player, 2), containers = containers}
    if places then
        places[player] = byPlayer or {}
        places[player][key] = place
    end
    return place
end

local function opening(player, item, includeNearby, holder)
    local name = item:getOpeningRecipe()
    local recipe = name and getScriptManager():getCraftRecipe(name)
    if not recipe then return nil, nil, "This item has no usable native opening recipe. Open it before training." end
    if recipe:isAnySurfaceCraft() then
        return nil, nil, "This opening recipe needs a separate crafting surface. Open the item before training."
    end
    local logic = HandcraftLogic.new(player, nil, nil)
    local place = surroundings(player, logic, includeNearby)
    logic:setIsoObject(place.surface)
    local containers = place.containers
    -- The opener lying beside the can counts, wherever that cupboard is.
    if holder and not containers:contains(holder) then
        containers = ArrayList.new()
        containers:addAll(place.containers)
        containers:add(holder)
    end
    logic:setContainers(containers)
    logic:setRecipeFromContextClick(recipe, item)
    if not logic:canPerformCurrentRecipe() then
        return nil, nil, "Opening needs its native recipe's tools, such as a can opener. Bring the required tool or open the item first."
    end
    return recipe, logic
end

local function requiredItemsAvailable(player, item)
    local required = item:getRequireInHandOrInventory()
    if not required or required:isEmpty() then return true end
    for index = 0, required:size() - 1 do
        local fullType = moduleDotType(item:getModule(), required:get(index))
        local available = player:getInventory():getFirstTypeEvalRecurse(fullType, function(candidate)
            return candidate:getCurrentUsesFloat() > 0
        end)
        if available then return true, available end
    end
    return false
end

function Consumables.replacements(item)
    local result = {}
    local replacement = item:getReplaceOnUseFullType()
    if replacement and replacement ~= "" then result[replacement] = true end
    return result
end

local function effects(description, hunger, thirst)
    description.hungerEffect, description.thirstEffect = hunger, thirst
    description.hungerRelief, description.thirstRelief = math.max(0, hunger), math.max(0, thirst)
    description.food, description.water = hunger > 0, thirst > 0
end

-- holder: also count opening tools in this container, for judging stock that
-- is still some steps away.
function Consumables.inspect(player, item, includeNearby, holder, readyOnly)
    local description = {food = false, water = false, needsOpening = false,
        outputTypes = {}, hungerRelief = 0, thirstRelief = 0, hungerEffect = 0, thirstEffect = 0, calories = 0}
    local food = instanceof(item, "Food")
    local fluid = Fluids.container(item)
    local cantEat = food and item:getScriptItem():isCantEat()
    if food and not Fluids.safeFood(item) then
        description.reason = "This food is unsafe, has an unverified effect, is frozen, or needs cooking."
        return description
    end
    -- An unsafe drink is unsafe sealed, too; do not ask for its opener first.
    if fluid and not fluid:isEmpty() then
        local safe, reason = Fluids.inspect(fluid)
        if not safe then
            description.reason, description.unsafeFluid = reason, true
            return description
        end
    end
    description.needsOpening = item:isSealed() or (food and (cantEat == true or item:getOpeningRecipe() ~= nil))
    if description.needsOpening then
        if readyOnly then return description end -- no preparing an item between other actions
        local recipe, logic, reason = opening(player, item, includeNearby == true, holder)
        if not recipe then
            description.reason = reason
            return description
        end
        description.openingRecipe = recipe
        description.openingLogic = logic
        description.inputItems, description.returnItems = {}, {}
        local recipeData = logic:getRecipeData()
        local inputs, putBack = recipeData:getAllInputItems(), recipeData:getAllPutBackInputItems()
        for index = 0, inputs:size() - 1 do
            local input = inputs:get(index)
            description.inputItems[#description.inputItems + 1] = input
            if putBack:contains(input) then description.returnItems[#description.returnItems + 1] = input end
        end
        if logic:isUsingRecipeAtHandBenefit() then
            local reference = logic:getUsingRecipeAtHandItem()
            if reference then
                description.inputItems[#description.inputItems + 1] = reference
                description.returnItems[#description.returnItems + 1] = reference
            end
        end
        description.outputTypes[item:getFullType()] = true
        local outputs = recipe:getOutputs()
        local consumableOutputs = 0
        for index = 0, outputs:size() - 1 do
            local output = outputs:get(index)
            local result = output:getResourceType() == ResourceType.Item and output:getItem(recipeData)
            if result then
                description.outputTypes[result:getFullName()] = true
                if safeScriptFood(result) and (result:getHungerChange() < 0 or result:getThirstChange() < 0) then
                    consumableOutputs = consumableOutputs + 1
                    effects(description, -result:getHungerChange() / 100, -result:getThirstChange() / 100)
                    local calories = Safe.call(result, "getCalories")
                    description.calories = type(calories) == "number" and math.max(0, calories) or 0
                end
            end
        end
        if consumableOutputs > 1 then
            effects(description, 0, 0)
            description.reason = "Opening creates several usable items. Open it before training so each item can be assessed."
            return description
        end
    end
    if food and not cantEat and not description.needsOpening and requiredItemsAvailable(player, item) then
        effects(description, -item:getHungerChange(), -item:getThirstChange())
        description.calories = math.max(0, item:getCalories())
        -- Native Eat rounds a remainder below 0.01 up to the whole food.
        -- Use raw remaining hunger (or thirst for hunger-free foods), not
        -- trait-adjusted relief, to predict that native quantity boundary.
        local rawHunger = item:getHungChange()
        description.nativeFoodRemaining = rawHunger < 0 and -rawHunger or -item:getThirstChange()
    end
    if fluid and not fluid:isEmpty() then
        description.food, description.water = false, false
        local fluidDescription, reason = Fluids.inspect(fluid)
        if not fluidDescription then
            description.reason = reason
            return description
        end
        if not fluid:canPlayerEmpty() and not description.openingRecipe then
            description.reason = "This container cannot currently be opened for drinking."
            return description
        end
        description.nativeFoodRemaining = nil
        Tables.assign(description, fluidDescription)
        description.needsVessel = not Fluids.drinkable(item, fluid, description.openingRecipe ~= nil)
        if description.needsVessel then description.reason = "This supply needs a clean, empty drinking vessel." end
    end
    return description
end

function Consumables.prepare(player, item, description)
    description = description or Consumables.inspect(player, item)
    if not description.needsOpening then return false, "This item is already open." end
    if not description.openingRecipe then return false, description.reason end
    local recipe, logic = description.openingRecipe, description.openingLogic
    if not logic:canPerformCurrentRecipe() then return false, "The opening recipe's tools or working conditions changed." end
    local inventory = player:getInventory()
    if not recipe:isCanBeDoneFromFloor() then
        for _, input in ipairs(description.inputItems) do
            if input:getContainer() ~= inventory and not Capacity.room(player, inventory, input) then
                return false, "Make room in your inventory for the opening recipe's tools."
            end
        end
        for _, input in ipairs(description.inputItems) do
            ISInventoryPaneContextMenu.transferIfNeeded(player, input)
        end
        logic:setRecipeFromContextClick(recipe, item)
    end
    -- What opening it makes must fit as it is made, or the game puts it on the floor (Actions.addOrDropItem).
    if not Capacity.fits(player, Recipes.weight(Recipes.ofLogic(logic))) then return false, "Make room in your inventory for what opening it makes." end
    local action = ISEntityUI.HandcraftStart(player, logic, false, true)
    if not action then return false, "The native opening action could not start here." end
    action:setOnComplete(ISInventoryPaneContextMenu.OnNewCraftComplete, logic)
    logic:startCraftAction(action)
    return true
end

function Consumables.plan(player, description, kind)
    local hunger = math.max(0, player:getStats():get(CharacterStat.HUNGER))
    local thirst = math.max(0, player:getStats():get(CharacterStat.THIRST))
    local hungerEffect, thirstEffect = description.hungerEffect, description.thirstEffect
    local need, otherNeed = kind == "water" and thirst or hunger, kind == "water" and hunger or thirst
    local effect, otherEffect = kind == "water" and thirstEffect or hungerEffect, kind == "water" and hungerEffect or thirstEffect
    -- The optional diet meal (Controller sets dietFor): the wanted calories count as hunger
    -- for this food, as much of it as covers them. Ordinary hunger meals plan as before.
    if kind == "food" and Consumables.dietFor == player and (description.calories or 0) > 0 and hungerEffect > 0 then
        local want = Needs.diet(player)
        if want > 0 then
            hunger = math.max(hunger, want * hungerEffect / description.calories)
            need = hunger
        end
    end
    if need <= Consumables.restoredThreshold or effect <= 0 then return nil end
    local fraction = math.min(1, need / effect)
    if hunger > Consumables.pairedNeedThreshold and thirst > Consumables.pairedNeedThreshold and hungerEffect > 0 and thirstEffect > 0 then
        fraction = math.min(fraction, hunger / hungerEffect, thirst / thirstEffect)
    end
    local rawRemaining = description.nativeFoodRemaining
    if rawRemaining and rawRemaining > 0 and fraction < 1
            and rawRemaining * (1 - fraction) < 0.010001 then
        fraction = math.max(0, 1 - 0.010001 / rawRemaining)
        if effect * fraction <= Consumables.restoredThreshold then return nil end
    end
    local primary = math.min(1, effect * fraction / need)
    local secondary = otherNeed > 0 and math.min(1, math.max(0, otherEffect * fraction) / otherNeed) or 0
    local penalty = (math.max(0, -otherEffect * fraction) + math.max(0, otherEffect * fraction - otherNeed)) / math.max(otherNeed, Consumables.careThreshold)
    return {fraction = fraction, primary = primary, secondary = secondary,
        utility = primary + math.min(primary, secondary) - penalty}
end

function Consumables.portion(player, item, kind)
    local description = Consumables.inspect(player, item)
    if description.needsOpening then return false, "Open this item before measuring its portion." end
    if description.needsVessel then return false, "Transfer this fluid into a drinking vessel before using it." end
    if not description[kind] then return false, description.reason or "This item cannot restore that need." end
    local plan = Consumables.plan(player, description, kind)
    if not plan then return false, "That need is restored, or the game cannot take a small enough bite without finishing this food." end
    local remainingFraction = plan.fraction
    local quantity = description.fluid and description.remainingLiters or description.nativeFoodRemaining
    local goal = {fullyCovered=plan.primary >= 1 - 0.000000001,
        fluid=description.fluid ~= nil, expectedRemaining=quantity and quantity*(1-remainingFraction)}
    if description.fluid then return remainingFraction, goal end
    local baseHunger, remainingHunger = item:getBaseHunger(), item:getHungChange()
    if baseHunger ~= 0 and remainingHunger ~= 0 then
        return math.min(1, remainingFraction * remainingHunger / baseHunger), goal
    end
    return remainingFraction, goal
end

function Consumables.consume(player, item, kind)
    local portion, reason = Consumables.portion(player, item, kind)
    if not portion then return false, reason end
    local fluid = Fluids.container(item)
    local inventory, source = player:getInventory(), item:getContainer()
    local drink = fluid and not fluid:isEmpty()
    local tool, toolSource, action
    if drink then
        action = ISDrinkFluidAction:new(player, item, portion)
    else
        local available
        available, tool = requiredItemsAvailable(player, item)
        if not available then return false, "The required item is no longer available." end
        if not ISEatFoodAction then require "TimedActions/ISEatFoodAction" end
        action = ISEatFoodAction:new(player, item, portion)
        toolSource = tool and tool:getContainer()
    end
    -- B42 can rebind an MP action by item ID at start. Reject a replaced
    -- handle and let the next fresh scan inspect the canonical item instead.
    local function safe(self)
        if self.item ~= item or item:getContainer() ~= inventory or not inventory:contains(item)
                or (isClient() and inventory:getItemById(item:getID()) ~= item) or item:isSealed() then return false end
        if drink then
            return self.fluidContainer == fluid and item:getFluidContainer() == fluid
                and Fluids.drinkable(item, fluid) and Fluids.safe(fluid)
        end
        local currentFluid = Fluids.container(item)
        return instanceof(item, "Food") and not item:getScriptItem():isCantEat()
            and (not currentFluid or currentFluid:isEmpty()) and Fluids.safeFood(item)
    end
    if drink then IntakeGuard.bind(action, safe, "updateEat")
    else IntakeGuard.bind(action, safe, "complete", "eat") end
    -- Same stock mask, prerequisite and return actions as the menu, but bind
    -- this exact intake before Queue.add can immediately begin it.
    if source ~= inventory then ISInventoryPaneContextMenu.transferIfNeeded(player, item) end
    local mask = ISInventoryPaneContextMenu.getEatingMask(player, true)
    if tool and toolSource ~= inventory then ISInventoryPaneContextMenu.transferIfNeeded(player, tool) end
    ISTimedActionQueue.add(action)
    if mask then ISTimedActionQueue.add(ISWearClothing:new(player, mask, 50)) end
    if tool and toolSource ~= inventory then ISCraftingUI.ReturnItemToContainer(player, tool, toolSource) end
    if source and source ~= inventory then ISCraftingUI.ReturnItemToContainer(player, item, source) end
    return portion, reason, action
end

function Consumables.portionUsed(item, goal)
    if not item or not goal or not goal.expectedRemaining then return false end
    local remaining
    if not item:getContainer() then remaining = 0
    elseif goal.fluid then
        local fluid = Fluids.container(item)
        remaining = fluid and fluid:getAmount() or 0
    else
        local hunger = item:getHungChange()
        remaining = hunger < 0 and -hunger or math.max(0,-item:getThirstChange())
    end
    return remaining <= goal.expectedRemaining + Consumables.restoredThreshold
end

-- A completed portion may be followed by natural need growth during the action
-- or mask restoration. Ignore that small drift only after the entire planned
-- quantity is confirmed, never after an insufficient item or partial packet.
function Consumables.goalSatisfied(player, item, kind, goal, completed)
    if not goal or not goal.fullyCovered or not goal.expectedRemaining then return false end
    local need = player:getStats():get(kind == "water" and CharacterStat.THIRST or CharacterStat.HUNGER)
    if need > Consumables.pairedNeedThreshold then return false end
    local remaining
    if goal.world then
        local world = goal.world
        remaining = world:getFluidAmount()
        if remaining <= goal.expectedRemaining + Consumables.restoredThreshold then return true end
        -- Otherwise only a completed drink that really quenched thirst counts,
        -- and only from water the fixture itself does not meter: a ground
        -- vessel always shows the debit.
        local hydrated = goal.baselineNeed and need < goal.baselineNeed - Consumables.restoredThreshold
        if completed ~= true or not hydrated or instanceof(world, "IsoWorldInventoryObject") then return false end
        -- A plumbed sink, tub or toilet draws on a tank or collector it shares
        -- with every fixture on the pipe, which rain refills and a server owns,
        -- so its reading need not drop by this sip.
        if world:getUsesExternalWaterSource() then return true end
        -- Build 42 reports 10000 for both the amount and capacity of unmetered
        -- (mains) water. Any other unmoved reading still needs a debit.
        if goal.worldAmount ~= 10000 or remaining ~= goal.worldAmount or world:getFluidCapacity() ~= remaining then return false end
        local reservoir = world:getFluidContainer()
        if reservoir and reservoir:getAmount() == remaining then return false end
        return true
    end
    return Consumables.portionUsed(item,goal)
end

return Consumables
