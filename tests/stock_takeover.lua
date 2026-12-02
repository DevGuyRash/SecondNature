-- Intake as the installed game builds it, and what Second Nature's takeover leaves of it.
-- The queues are made by the game's own Lua: ISInventoryPaneContextMenu.eatItem (the stock
-- "Eat" and "Open and Eat") and takePill, the stock timed actions and the stock queue. The
-- player, the items, the recipe logic and Java are doubles; every expectation below comes from
-- what that code does (an opened can is eaten by a handcraft action carrying an eat percentage;
-- a pill is an ISTakePillAction), not from Second Nature's own code.
local media = assert(arg and arg[1], "Pass the game media path")
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path

local blank
blank = setmetatable({}, {__index = function() return blank end, __call = function() return blank end})
require = function() end
function isClient() return false end
function isServer() return false end
function isDebugEnabled() return false end
function instanceof(object, kind) return type(object) == "table" and type(object.kinds) == "table" and object.kinds[kind] == true end
table.wipe = function(t) for key in pairs(t) do t[key] = nil end end
Events = setmetatable({}, {__index = function() return {Add = function() end} end})
for _, name in ipairs({"ClimbThroughWindowState", "ClimbOverFenceState", "ClimbOverWallState", "ClimbState", "ClimbDownState",
        "CloseWindowState", "OpenWindowState", "ForceOpenState"}) do
    _G[name] = {instance = function() return {} end}
end
ISLogSystem = {logAction = function() end}
LuaTimedActionNew = {new = function(lua)
    local java = {lua = lua}
    function java:isStarted() return self.started == true end
    function java:getJobDelta() return 0 end
    function java:hasStalled() return false end
    function java:setPathfinding() end
    function java:setLoopedAction() end
    function java:setAllowedWhileDraggingCorpses() end
    function java:forceStop() self.lua:stop() end
    return java
end}
-- Anything else the game's files reach for (Java classes, UI) is a no-op while they load and run.
setmetatable(_G, {__index = function() return blank end})

local function stock(path) assert(loadfile(media .. "/lua/" .. path))() end
stock("shared/ISBaseObject.lua")
stock("client/TimedActions/ISTimedActionQueue.lua")
stock("shared/TimedActions/ISBaseTimedAction.lua")
stock("shared/TimedActions/ISEatFoodAction.lua")
stock("shared/TimedActions/ISTakePillAction.lua")
stock("shared/TimedActions/ISDrinkFluidAction.lua")
stock("shared/Entity/TimedActions/ISHandcraftAction.lua")
stock("client/Entity/ISEntityUI.lua")
stock("client/ISUI/ISInventoryPaneContextMenu.lua")
-- The game's own transfer and drop actions, kept beside the double the shared queue shapes use.
local DoubleTransfer = ISInventoryTransferAction
stock("client/TimedActions/ISInventoryTransferAction.lua")
local RealTransfer = ISInventoryTransferAction
ISInventoryTransferAction = DoubleTransfer
stock("shared/TimedActions/ISDropWorldItemAction.lua")
local ActionYield = assert(loadfile("mods/SecondNature/common/media/lua/client/AutoMindful/ActionYield.lua"))()

-- ------------------------------------------------------------------ doubles
local function list(values)
    return {size = function() return #values end, get = function(_, index) return values[index + 1] end,
        contains = function(_, value) for _, v in ipairs(values) do if v == value then return true end end return false end}
end
local function nothing() return nil end

-- The body part range the stock action timing walks (the player's hands and arms: no pain here).
BodyPartType = {Hand_L = 1, ForeArm_R = 2, ToIndex = function(part) return part end, FromIndex = function(index) return index end}
local roomInInventory = true
local inventory = {kinds = {}}
function inventory:isInCharacterInventory() return true end
function inventory:getType() return "none" end
function inventory:isVehicleSeat() return false end
function inventory:isExistYet() return true end
function inventory:getParent() return nil end
function inventory:contains() return false end
function inventory:isInside() return false end
function inventory:isItemAllowed() return true end
function inventory:hasRoomFor() return roomInInventory end
function inventory:getFirstTagEvalRecurse() return nil end
function inventory:getFirstTypeEvalRecurse() return nil end
function inventory:getFirstTypeRecurse() return nil end
function inventory:getItems() return list({}) end

local player = {kinds = {IsoGameCharacter = true, IsoPlayer = true}, native = nil}
function player:getPlayerNum() return 0 end
function player:getInventory() return inventory end
function player:getVehicle() return nil end
function player:getWornItem() return nil end
function player:isTimedActionInstant() return false end
function player:hasAwkwardHands() return false end
function player:isLocalPlayer() return true end
function player:isAsleep() return false end
function player:isDraggingCorpse() return false end
function player:isFarming() return false end
function player:setIsFarming() end
function player:setTimedActionToRetrigger() end
function player:getTimedActionToRetrigger() return nil end
function player:getMoodles() return {getMoodleLevel = function() return 0 end} end
function player:getTimedActionTimeModifier() return 1 end
function player:hasTrait() return false end
function player:isWearingAwkwardGloves() return false end
function player:getBodyDamage() return {getBodyPart = function() return {getPain = function() return 0 end} end} end
function player:StartAction(java) self.native = java; java.started = true end
function player:StopAllActionQueue()
    local native = self.native
    self.native = nil
    if native then native:forceStop() end
end
function player:getCharacterActions()
    local owner = self
    return {isEmpty = function() return owner.native == nil end, size = function() return owner.native and 1 or 0 end,
        contains = function(_, action) return owner.native ~= nil and owner.native == action end}
end
function getSpecificPlayer() return player end

-- A bag one tile away: the stock code moves what it eats into the main inventory first.
local bag = {kinds = {}}
function bag:getItems() return list({}) end
function bag:isInCharacterInventory() return false end
function bag:getType() return "crate" end
function bag:isVehicleSeat() return false end
function bag:isExistYet() return true end
function bag:getParent() return nil end
function bag:contains() return true end
function bag:isRemoveItemAllowed() return true end
local function item(fields)
    local i = fields or {}
    i.kinds = {InventoryItem = true}
    setmetatable(i, {__index = function() return nothing end})
    function i:getContainer() return bag end
    function i:getBaseHunger() return -0.2 end
    function i:getHungerChange() return -0.2 end
    function i:getDisplayName() return "item" end
    function i:getActualWeight() return 1 end
    function i:getUnequippedWeight() return 1 end
    function i:isFavorite() return false end
    function i:getIsCraftingConsumed() return false end
    function i:getFullType() return "Base.Item" end
    function i:getModule() return "Base" end
    function i:hasTag() return false end
    function i:getRequireInHandOrInventory() return nil end
    return i
end
luautils = {haveToBeTransfered = function(_, thing) return thing:getContainer() ~= inventory end}
ISInventoryTransferAction = ISBaseTimedAction:derive("ISInventoryTransferAction")
ISInventoryTransferUtil = {newInventoryTransferAction = function(who, thing, from, to)
    local action = ISBaseTimedAction.new(ISInventoryTransferAction, who)
    action.item, action.srcContainer, action.destContainer = thing, from, to
    return action
end}
-- The recipe logic is Java; what the stock handcraft code asks of it is all that is answered here.
local recipe = {isAnySurfaceCraft = function() return false end, getTimedActionScript = nothing, getTime = function() return 50 end,
    getTags = function() return {contains = function() return false end} end, isCanBeDoneFromFloor = function() return true end}
local opened
HandcraftLogic = {new = function(who)
    local data = {getAllInputItems = function() return list({opened}) end, getAllPutBackInputItems = function() return list({}) end,
        getVariableInputRatio = function() return 1 end, setEatPercentage = function() end}
    local logic = {}
    function logic:setIsoObject() end
    function logic:findCraftSurface() return nil end
    function logic:setContainers() end
    function logic:setRecipeFromContextClick() end
    function logic:canPerformCurrentRecipe() return true end
    function logic:getRecipeData() return data end
    function logic:isUsingRecipeAtHandBenefit() return false end
    function logic:getPlayer() return who end
    function logic:getIsoObject() return nil end
    function logic:getCraftBench() return nil end
    function logic:getContainers() return list({}) end
    function logic:getRecipe() return recipe end
    function logic:isManualSelectInputs() return false end
    function logic:startCraftAction() end
    return logic
end}
ISInventoryPaneContextMenu.getContainers = function() return list({}) end
ISCraftingUI = {ReturnItemToOriginalContainer = function() end, ReturnItemsToOriginalContainer = function() end}

local function queue() return ISTimedActionQueue.getTimedActionQueue(player).queue end
local function clear() ISTimedActionQueue.clear(player); player.native = nil end
local function types()
    local out = {}
    for _, action in ipairs(queue()) do out[#out + 1] = tostring(action.Type) end
    return table.concat(out, " ")
end
local function foreign(name)
    local class = ISBaseTimedAction:derive(name)
    local action = ISBaseTimedAction.new(class, player)
    function action:isValid() return true end
    function action:forceCancel() self.cancelled = true end
    return action
end

local passed = 0
local function test(name, run) clear(); run(); passed = passed + 1; print("PASS " .. name) end

-- ------------------------------------------------------------------ the stock queues
test("Open and Eat: the game queues a handcraft action carrying the eat percentage, and it is intake", function()
    opened = item()
    ISInventoryPaneContextMenu.eatItem(opened, 1, 0, recipe, 0.5)
    local handcraft
    for _, action in ipairs(queue()) do if action.Type == "ISHandcraftAction" then handcraft = action end end
    assert(handcraft, "the stock opener is a handcraft action: " .. types())
    assert(handcraft.eatPercentage == 0.5, "it carries the percentage to eat: " .. tostring(handcraft.eatPercentage))
    assert(ActionYield.intake(handcraft), "so it is intake, with no name to match")
    local transfer
    for _, action in ipairs(queue()) do if action.Type == "ISInventoryTransferAction" then transfer = action end end
    assert(transfer and not ActionYield.intake(transfer), "the move into the main inventory is not intake itself")
    local plain = ISBaseTimedAction.new(ISHandcraftAction, player)
    plain.eatPercentage = 0
    assert(not ActionYield.intake(plain), "a craft that eats nothing is not")
end)

test("plain Eat, a pill and a drink are intake through the stock classes", function()
    opened = item()
    ISInventoryPaneContextMenu.eatItem(opened, 1, 0)
    local eat = queue()[#queue()]
    assert(eat.Type == "ISEatFoodAction" and ActionYield.intake(eat), types())
    clear()
    ISInventoryPaneContextMenu.takePill(item(), 0)
    local pill
    for _, action in ipairs(queue()) do if action.Type == "ISTakePillAction" then pill = action end end
    assert(pill and ActionYield.intake(pill), types())
    clear()
    local flask = item()
    flask.getFluidContainer = function()
        return {getFilledRatio = function() return 1 end, isEmpty = function() return false end, getCustomDrinkSound = function() return "" end,
            getProperties = function() return {getHungerChange = function() return 0 end, getThirstChange = function() return -0.2 end} end}
    end
    local drink = ISDrinkFluidAction:new(player, flask, 1)
    assert(drink.Type == "ISDrinkFluidAction" and ActionYield.intake(drink))
    -- A mod's own subclass of a stock class, whatever its name.
    local subclass = ISEatFoodAction:derive("SomeModsMeal")
    local mine = ISBaseTimedAction.new(subclass, player)
    assert(mine.Type == "SomeModsMeal" and ActionYield.intake(mine), "found through the class chain")
end)

-- ------------------------------------------------------------------ what takeover leaves of them
test("work waiting ahead of an Open and Eat stays in order; only its stalled head is stopped, and the meal comes after what waits", function()
    local owner = {}
    local head, waiter = foreign("ISChopTreeAction"), foreign("ISChopTreeAction")
    ISTimedActionQueue.add(head)
    ISTimedActionQueue.add(waiter)
    opened = item()
    ISInventoryPaneContextMenu.eatItem(opened, 1, 0, recipe, 0.5)
    local before = types()
    assert(before == "ISChopTreeAction ISChopTreeAction ISInventoryTransferAction ISHandcraftAction", before)
    -- Nothing between the running action and the meal is dropped: the game runs what is ahead of it in order.
    local dropped = ActionYield.dropWaiting(player, owner)
    assert(dropped == 0 and not waiter.cancelled and types() == before, types())
    -- The head that stalls in front of it is stopped; the work behind it keeps its place before the meal.
    local cleared = ActionYield.clearAhead(player, owner)
    assert(cleared >= 1, "the stalled head was stopped")
    assert(types() == "ISChopTreeAction ISInventoryTransferAction ISHandcraftAction", "waiter and meal intact, head gone: " .. types())
    for _, action in ipairs(queue()) do assert(not action.cancelled, tostring(action.Type) .. " was never cancelled") end
end)

test("work waiting behind the meal can still be dropped, what readies the meal never", function()
    local owner = {}
    ISTimedActionQueue.add(foreign("ISChopTreeAction"))
    opened = item()
    ISInventoryPaneContextMenu.eatItem(opened, 1, 0, recipe, 0.5)
    local behind = foreign("ISChopTreeAction")
    ISTimedActionQueue.add(behind)
    assert(ActionYield.dropWaiting(player, owner) == 1 and behind.cancelled)
    assert(types() == "ISChopTreeAction ISInventoryTransferAction ISHandcraftAction", types())
end)

-- Open and Eat behind a drop that makes room for its transfer. The game's own transfer checks the room again
-- when it starts, and the stock queue clears itself when the next action cannot start (onCompleted:
-- "bugged action, cleared queue"): so a drop cancelled ahead of the meal takes the meal with it.
test("chop, drop item, Open and Eat: the drop stays, and the meal survives and runs when the head is stopped", function()
    ISInventoryTransferUtil.newInventoryTransferAction = function(who, thing, from, to) return RealTransfer:new(who, thing, from, to) end
    local owner = {}
    local function build()
        roomInInventory = false
        ISTimedActionQueue.add(foreign("ISChopTreeAction"))
        local drop = ISDropWorldItemAction:new(player, item(), {}, 0, 0, 0, 0)
        ISTimedActionQueue.add(drop)
        opened = item()
        ISInventoryPaneContextMenu.eatItem(opened, 1, 0, recipe, 0.5)
        return drop
    end
    local drop = build()
    assert(types() == "ISChopTreeAction ISDropWorldItemAction ISInventoryTransferAction ISHandcraftAction", types())
    local transfer = queue()[3]
    assert(transfer.Type == "ISInventoryTransferAction" and not transfer:isValid(), "the game's transfer is refused while there is no room")
    assert(ActionYield.dropWaiting(player, owner) == 0 and not drop.cancelled, "the drop is not dropped")
    assert(ActionYield.clearAhead(player, owner) >= 1)
    assert(types() == "ISDropWorldItemAction ISInventoryTransferAction ISHandcraftAction", types())
    assert(queue()[1] == drop and ISTimedActionQueue.getTimedActionQueue(player).current == drop, "the drop runs next")
    -- The drop makes room; the queue starts the transfer, which the game now accepts, and Open and Eat is still there.
    roomInInventory = true
    ISBaseTimedAction.perform(drop)
    assert(types() == "ISInventoryTransferAction ISHandcraftAction" and ISTimedActionQueue.getTimedActionQueue(player).current == transfer,
        "the meal is under way: " .. types())
    assert(transfer:isValid(), "the stock capacity check passes once the drop ran")
    -- The control: with the drop gone the same queue cannot start its transfer, and the game clears the meal itself.
    clear()
    ISTimedActionQueue.add(foreign("ISChopTreeAction"))
    opened = item()
    roomInInventory = false
    ISInventoryPaneContextMenu.eatItem(opened, 1, 0, recipe, 0.5)
    local head, refused = queue()[1], queue()[2]
    ISTimedActionQueue.getTimedActionQueue(player):onCompleted(head)
    assert(ISTimedActionQueue.getTimedActionQueue(player).current == refused and not refused:isValid(), "the transfer starts and is refused")
    refused:stop() -- what the game does with an action whose isValid turns false: the stop callback resets the stock queue
    assert(types() == "", "without the room the game itself cleared Open and Eat: " .. types())
    roomInInventory = true
    ISInventoryTransferUtil.newInventoryTransferAction = function(who, thing, from, to)
        local action = ISBaseTimedAction.new(ISInventoryTransferAction, who)
        action.item, action.srcContainer, action.destContainer = thing, from, to
        return action
    end
end)

-- A transfer that feeds the meal and does not end: stalled like any other head, and made again, once.
test("a stalled inventory transfer ahead of Open and Eat is stopped and put back once; the meal is not cleared", function()
    ISInventoryTransferUtil.newInventoryTransferAction = function(who, thing, from, to) return RealTransfer:new(who, thing, from, to) end
    local owner = {}
    roomInInventory = true
    opened = item()
    ISInventoryPaneContextMenu.eatItem(opened, 1, 0, recipe, 0.5)
    local stalled, handcraft = queue()[1], queue()[2]
    assert(stalled.Type == "ISInventoryTransferAction" and stalled:isStarted() and handcraft.eatPercentage == 0.5, types())
    local got = ActionYield.clearAhead(player, owner)
    assert(got == 1, "the stalled transfer is stopped: " .. tostring(got) .. " " .. types())
    local again = queue()[1]
    assert(types() == "ISInventoryTransferAction ISHandcraftAction" and again ~= stalled and again.item == stalled.item
        and again.srcContainer == stalled.srcContainer and again.destContainer == stalled.destContainer, "and made again: " .. types())
    assert(queue()[2] == handcraft and not handcraft.cancelled, "Open and Eat itself was not touched")
    -- Once: the retry that stalls too is left to the game.
    assert(ActionYield.clearAhead(player, owner) == 0 and queue()[1] == again)
    ISInventoryTransferUtil.newInventoryTransferAction = function(who, thing, from, to)
        local action = ISBaseTimedAction.new(ISInventoryTransferAction, who)
        action.item, action.srcContainer, action.destContainer = thing, from, to
        return action
    end
end)

test("a pill behind a stalled head: the head is cleared, the pill stays and is next", function()
    local owner = {}
    local head = foreign("ISReadABook")
    ISTimedActionQueue.add(head)
    ISInventoryPaneContextMenu.takePill(item(), 0)
    assert(types() == "ISReadABook ISInventoryTransferAction ISTakePillAction", types())
    assert(ActionYield.clearAhead(player, owner) >= 1)
    assert(types() == "ISInventoryTransferAction ISTakePillAction", types())
end)

test("with no intake behind it, clearAhead leaves the queue as it is", function()
    local owner = {}
    ISTimedActionQueue.add(foreign("ISChopTreeAction"))
    ISTimedActionQueue.add(foreign("ISChopTreeAction"))
    assert(ActionYield.clearAhead(player, owner) == 0 and types() == "ISChopTreeAction ISChopTreeAction")
end)

print("STOCK TAKEOVER PASS " .. passed .. " cases (the game's own intake queues)")
