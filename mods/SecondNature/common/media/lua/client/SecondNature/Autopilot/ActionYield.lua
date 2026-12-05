-- How Autopilot yields to somebody else's actions and when it steps in for intake. Whose an action is, the queue's
-- handoff after a stop and the engine's own state are the core's (Core/Body/Actions); what is here is only Autopilot's:
-- what counts as eating, drinking or medicine, the one bite that may stop a foreign head, and whether the survivor has
-- left the spot a job began on.
local Actions = require "SecondNature/Core/Body/Actions"
local Body = require "SecondNature/Core/Body/Body"

local ActionYield = {}

-- What eats, drinks or takes medicine, by what the action is and carries rather than
-- by one name: an eat percentage (the stock "Open and Eat" is a handcraft action with
-- one), the stock intake classes (a mod's subclass of them counts), the marker this
-- mod puts on its own bite or sip, and the usual names as a last hint. Intake is never
-- cancelled by anything that clears a queue for somebody else's need.
local intakeClasses = {ISEatFoodAction=true, ISDrinkFluidAction=true, ISTakePillAction=true, ISTakeWaterAction=true,
    ISDrinkFromBottle=true}
local intakeNames = {"eatfood", "drink", "takewater", "fluidtransfer", "takepill", "pill", "medicine", "swallow", "consume"}
function ActionYield.intake(action)
    if type(action) ~= "table" then return false end
    if action.secondNatureIntake == true then return true end
    local percentage = action.eatPercentage
    if type(percentage) == "number" and percentage > 0 then return true end
    -- The class chain of a stock action: the metatable of each is its parent class.
    local class = action
    for _ = 1, 12 do
        local type_ = type(class) == "table" and rawget(class, "Type")
        if type_ and intakeClasses[type_] then return true end
        class = type(class) == "table" and getmetatable(class) or nil
        if type(class) ~= "table" then break end
    end
    local kind = string.lower(tostring(action.Type or ""))
    if kind == "eat" then return true end
    for _, hint in ipairs(intakeNames) do
        if kind:find(hint, 1, true) then return true end
    end
    return false
end

function ActionYield.caring(player, head)
    return (player.isEating and player:isEating()) or ActionYield.intake(head) or (head and head.bodyPart and head.otherPlayer)
end

-- Whether any intake waits in the queue, and where.
function ActionYield.firstIntake(queue)
    for index, action in ipairs(queue) do
        if ActionYield.intake(action) then return action, index end
    end
end

-- What only gets intake ready (taking the item out of its bag, putting a mask back).
local supportClasses = {ISInventoryTransferAction=true, ISWearClothing=true, ISUnequipAction=true, ISQueueActionsAction=true}
local function supports(action)
    if action.secondNatureInterject then return true end
    local class = action
    for _ = 1, 12 do
        local type_ = type(class) == "table" and rawget(class, "Type")
        if type_ and supportClasses[type_] then return true end
        class = type(class) == "table" and getmetatable(class) or nil
        if type(class) ~= "table" then break end
    end
    return supportClasses[tostring(action.Type)] == true
end

-- Somebody else's actions still waiting behind the running one (never the
-- running action, never one of this owner's, never intake): cancelled so the queue
-- drains once the running action finishes. Returns how many. With an intake in the
-- queue nothing ahead of it is dropped: what readies it (a transfer, a mask) and what it
-- depends on (a drop that makes room for that transfer: stock checks the room again when
-- it runs, and a refusal there stops the intake with it) stay in order. Only what waits
-- behind the intake can go.
function ActionYield.dropWaiting(player, owner)
    local timed = ISTimedActionQueue.getTimedActionQueue(player)
    local queue, dropped = timed.queue, 0
    local _, keepAt = ActionYield.firstIntake(queue)
    for index = #queue, 2, -1 do
        local action = queue[index]
        if not Actions.mine(action, owner) and not action:isStarted() and not ActionYield.intake(action)
                and not (keepAt and (index < keepAt or supports(action))) then
            timed:removeFromQueue(action)
            action:forceCancel()
            dropped = dropped + 1
        end
    end
    return dropped
end

-- Our own bite stalled behind a foreign running head: only that head is stopped, so the
-- bite comes next. It is ours and whole (it queues the eating when it starts, with nothing
-- foreign it leans on), unlike somebody else's meal. The stop keeps the waiters and hands over
-- once the engine has drained the head (Actions.nativeStop). Returns how many it took out.
function ActionYield.stopHeadForBite(player)
    local body = Body.of(player)
    local timed = body:queue()
    local queue = timed.queue
    local head, bite = queue[1], queue[2]
    if not head or not bite or not bite.secondNatureInterject or ActionYield.intake(head) or head.secondNatureInterject
            or Actions.mine(head, "autopilot") or timed.secondNatureHandoff or timed.current ~= head
            or timed:isCurrentActionAddingOtherActions() then return 0 end
    -- (No module's waiters are dropped: the bite behind it is nobody's batch.)
    Actions.nativeStop(body, false, head, function() return ISTimedActionQueue.clear(player) end)
    return 1
end

-- Match the actual started foreign Lua head to its native action before
-- treating engine movement without player input as ordinary cooperative work.
function ActionYield.foreignMoving(player,queue)
    local head=queue[1]
    if not player:isPlayerMoving() or not head or Actions.mine(head,"autopilot")
            or not head.action or not head:isStarted() or head.secondNatureStopped then return false end
    local native=player:getCharacterActions()
    return native:size()==1 and native:contains(head.action)
end

function ActionYield.rememberPosition(state, player)
    state.motionX, state.motionY, state.motionZ = player:getX(), player:getY(), player:getSquare():getZ()
end

function ActionYield.leftArea(state, player, ownWalk)
    local square = player:getSquare()
    if not square or not state.motionZ then return true end
    -- Our own walk may take the building's stairs; anyone else's change of floor is not ours.
    if ownWalk then
        ActionYield.rememberPosition(state, player)
        return false
    end
    if state.motionZ ~= square:getZ() then return true end
    local dx, dy = player:getX() - state.motionX, player:getY() - state.motionY
    return dx * dx + dy * dy > 1.5 * 1.5
end

return ActionYield
