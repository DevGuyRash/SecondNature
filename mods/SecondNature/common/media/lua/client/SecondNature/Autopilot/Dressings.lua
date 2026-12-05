-- Dressings looked after between wounds, with the game's own crafts: a dirty
-- bandage or rag washed in clean water (CleanBandage), a clean one sterilized
-- with alcohol (DisinfectRag) or in water hot off a heat (DisinfectBandage).
-- Judgement only: Recovery queues the steps and checks what each changed.
local Fluids = require "SecondNature/Autopilot/Fluids"
local Capacity = require "SecondNature/Core/Items/Capacity"
local Recipes = require "SecondNature/Core/Items/Recipes"
local FirstAid = require "SecondNature/Autopilot/FirstAid"
local Safe = require "SecondNature/Core/Lang/Safe"

local Dressings = {policy = {keepLiters = 0.5, spare = 1}}

local function kind(item) return Safe.read(function() return item:getType() end, "") end
local function fluidOf(item)
    local world = Safe.read(function() return item:getWorldItem() end)
    return world and world:getFluidContainer() or Safe.read(function() return item:getFluidContainer() end)
end

-- What the game's recipes take, read from their scripts once the game has
-- them: the dressing each uses up (its first item input, the items that can
-- bandage; not tailoring material such as denim and leather strips), and its
-- fluid and how much. Without the scripts (or a recipe changed past reading),
-- the values the recipes have in the installed game.
local fallback = {
    CleanBandage = {items = {BandageDirty = true, RippedSheetsDirty = true}, liters = 0.5},
    DisinfectRag = {items = {Bandage = true, RippedSheets = true}, fluids = {RubbingAlcohol = true, Vodka = true, Whiskey = true}, liters = 0.1},
    DisinfectBandage = {items = {Bandage = true, RippedSheets = true}, liters = 0.5},
}
local known = {}

local function readRecipe(name)
    local recipe = getScriptManager():getCraftRecipe(name)
    local inputs = recipe and recipe:getInputs()
    if not inputs then return nil end
    local found = {items = {}, fluids = nil, liters = nil}
    local dressing = false
    local function fluidInput(input)
        found.liters = input:getAmount()
        local list = input:getPossibleInputFluids()
        if list and list:size() > 0 then
            found.fluids = {}
            for k = 0, list:size() - 1 do found.fluids[list:get(k):getFluidTypeString()] = true end
        end
    end
    for index = 0, inputs:size() - 1 do
        local input = inputs:get(index)
        -- A "-fluid" line belongs to the item input before it (the bottle or
        -- pot it is poured from), as the game's own recipe panel reads it.
        local consumed = input.hasConsumeFromItem and input:hasConsumeFromItem() and input:getConsumeFromItemScript()
        if consumed and consumed:getResourceType() == ResourceType.Fluid then fluidInput(consumed) end
        if input:getResourceType() == ResourceType.Fluid then
            fluidInput(input)
        elseif input:getResourceType() == ResourceType.Item and not dressing then
            local list = input:getPossibleInputItems()
            for k = 0, list:size() - 1 do
                local script = list:get(k)
                if script:isCanBandage() and script:getDisplayCategory() ~= "Material" then
                    found.items[script:getName()] = true
                    dressing = true
                end
            end
        end
    end
    if not dressing or not found.liters then return nil end
    return found
end

function Dressings.recipe(name)
    if known[name] then return known[name] end
    local ok, found = pcall(readRecipe, name)
    if ok and found then known[name] = found; return found end
    -- The scripts are there but say something else: the installed values,
    -- remembered, and said once in the console.
    if getScriptManager and ok then
        known[name] = fallback[name]
        print("[SecondNature] Could not read the " .. name .. " recipe; using the installed game's values.")
    end
    return fallback[name]
end

-- Rubbing alcohol before a drink; a drink only when nothing else is there.
local spiritOrder = {RubbingAlcohol = 1}
local function spiritGrade(fluidType)
    local fluids = Dressings.recipe("DisinfectRag").fluids or fallback.DisinfectRag.fluids
    if not fluids[fluidType] then return nil end
    return spiritOrder[fluidType] or 2
end

Dressings.roles = {
    dirty = {match = function(item) return Dressings.recipe("CleanBandage").items[kind(item)] == true end, consumed = true},
    plain = {match = function(item) return Dressings.recipe("DisinfectRag").items[kind(item)] == true end, consumed = true},
    -- Clean water to wash in, with some left to drink afterwards.
    water = {match = function(item)
        local fluid = fluidOf(item)
        return fluid ~= nil and Safe.read(function()
            return fluid:getAmount() >= Dressings.recipe("CleanBandage").liters + Dressings.policy.keepLiters
                and Fluids.isWater(fluid) and not fluid:isTainted()
        end, false) == true
    end, grade = function(item) return -fluidOf(item):getAmount() end},
    -- RubbingAlcohol, Vodka or Whiskey: exactly what DisinfectRag takes (not
    -- cologne). Disinfectant is rubbing alcohol; a drink only when nothing else is there.
    spirit = {match = function(item)
        local fluid = fluidOf(item)
        return fluid ~= nil and Safe.read(function()
            return fluid:getAmount() >= Dressings.recipe("DisinfectRag").liters and spiritGrade(fluid:getPrimaryFluid():getFluidTypeString()) ~= nil
        end, false) == true
    end, grade = function(item) return spiritGrade(fluidOf(item):getPrimaryFluid():getFluidTypeString()) end},
}

local recipes = {wash = "CleanBandage", spirit = "DisinfectRag", boil = "DisinfectBandage"}

-- The survivor's own containers: the main inventory and the bags in it,
-- as deep as first aid looks.
local function carried(player)
    local list = {}
    local function add(container, depth)
        list[#list + 1] = container
        local items = container:getItems()
        for index = 0, items:size() - 1 do
            local item = items:get(index)
            if depth < 3 and instanceof(item, "InventoryContainer") then add(item:getInventory(), depth + 1) end
        end
    end
    add(player:getInventory(), 0)
    return list
end

-- The game's crafting logic for a recipe, started from one input as its own
-- menu does, with what is carried; nil when the survivor cannot make it now,
-- and "last-drink" when the game would wash in water someone may need to drink.
-- extra: containers beside the survivor to craft from too (a pot left on the heat).
function Dressings.logic(player, name, anchor, extra)
    local recipe = Safe.read(function() return getScriptManager():getCraftRecipe(name) end)
    local logic = recipe and Safe.read(function() return HandcraftLogic.new(player, nil, nil) end)
    if not logic then return nil end
    local list = ArrayList.new()
    for _, container in ipairs(carried(player)) do list:add(container) end
    for _, container in ipairs(extra or {}) do list:add(container) end
    logic:setContainers(list)
    logic:setRecipe(recipe)
    if not Safe.read(function() return logic:isRecipeAvailableForCharacter(recipe) end, false) then return nil end
    if anchor then logic:setRecipeFromContextClick(recipe, anchor) end
    if not Safe.read(function() return logic:canPerformCurrentRecipe() end, false) then return nil end
    -- The game picks the other inputs itself: never someone's last drink.
    if name == recipes.wash then
        local items = Safe.read(function() return logic:getRecipeData():getAllInputItems() end)
        for index = 0, items and items:size() - 1 or -1 do
            local fluid = fluidOf(items:get(index))
            if fluid and fluid:getAmount() < Dressings.recipe("CleanBandage").liters + Dressings.policy.keepLiters then return nil, "last-drink" end
        end
    end
    return logic
end

-- Queues the craft; true when the game's action was queued.
function Dressings.craft(player, logic)
    -- What it makes must fit as it is made, or the game puts it on the floor (Actions.addOrDropItem).
    if not Capacity.fits(player, Recipes.weight(Recipes.ofLogic(logic))) then return false end
    local action = ISEntityUI.HandcraftStart(player, logic, false, true)
    if not action then return false end
    action:setOnComplete(ISInventoryPaneContextMenu.OnNewCraftComplete, logic)
    logic:startCraftAction(action)
    return true
end

Dressings.recipes = recipes

-- How many wounds would take a dressing now or soon, and how many sterile
-- dressings are carried for them.
function Dressings.need(player)
    local parts = player:getBodyDamage():getBodyParts()
    local wounds, sterile = 0, 0
    for index = 0, parts:size() - 1 do
        local part = parts:get(index)
        if part.bandaged and (part:bandaged() or FirstAid.open(part)) then wounds = wounds + 1 end
    end
    for _, container in ipairs(carried(player)) do
        local items = container:getItems()
        for index = 0, items:size() - 1 do
            local item = items:get(index)
            if item.getBandagePower and item:getBandagePower() > 0 and Safe.read(function() return item:isAlcoholic() end, false)
                    and not string.find(kind(item), "Dirty", 1, true) then sterile = sterile + 1 end
        end
    end
    return wounds, sterile
end

-- The next dressing job, or nil. look(radius) gives FirstAid's picker with
-- these roles; the area is searched only once a carried dressing needs care.
-- A step: {kind = "wash" or "sterilize", recipe, anchor, uses}; anchor and
-- uses are found entries, the anchor always carried.
function Dressings.plan(player, look, radius)
    local carried = look(0)
    local dirty = carried("dirty", {carried = true})
    local wounds, sterile = Dressings.need(player)
    local plain = wounds > 0 and sterile < wounds + Dressings.policy.spare and carried("plain", {carried = true}) or nil
    if not dirty and not plain then return nil end
    local pick = look(radius)
    local water = dirty and pick("water")
    if water then return {kind = "wash", recipe = recipes.wash, anchor = dirty, uses = {water}} end
    local spirit = plain and pick("spirit")
    if spirit then return {kind = "sterilize", recipe = recipes.spirit, anchor = plain, uses = {spirit}} end
    -- No alcohol: boiled water does it (Boil), with the largest pot around.
    local pots = plain and FirstAid.roles.pot and pick("pot", {list = true}) or {}
    if #pots > 0 then return {kind = "boil", anchor = plain, pots = pots, count = wounds + Dressings.policy.spare - sterile} end
    return nil
end

FirstAid.addRoles(Dressings.roles)

return Dressings
