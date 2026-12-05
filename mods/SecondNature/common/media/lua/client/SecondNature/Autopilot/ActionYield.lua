local ActionYield = {cooperativeWindowMs=1250}

local function advanceAfterStop(timed, head)
    -- This is a cancellation, not a door/action retrigger or a successful
    -- perform. Stock onCompleted still validates and begins the actual next head.
    timed.current = nil
    timed:onCompleted(head)
end

function ActionYield.hasForeign(queue, owner)
    for _, action in ipairs(queue) do
        if action.secondNatureOwner ~= owner then return true end
    end
    return false
end

-- A Java-initiated stop drains the native head after the Lua callback returns.
-- Don't start a foreign successor on top of that activity: native StartAction
-- wipes the character's current Java stack. Stock tick must not reap our stopped
-- Lua head as "bugged" while it waits. This hook belongs to this player only.
function ActionYield.finishHandoff(player)
    local timed = ISTimedActionQueue.getTimedActionQueue(player)
    local hold = timed.secondNatureHandoff
    if not hold then return true end
    if hold.inStop then return false end
    local unchanged = timed.queue[1] == hold.head and (not timed.current or timed.current == hold.head)
    if unchanged and not player:getCharacterActions():isEmpty() then
        if hold.timeout then
            local now = getTimestampMs()
            if now < hold.startedAt then hold.startedAt = now end
            if now - hold.startedAt >= hold.timeout then
                -- A failed home walk should not permanently replace stock
                -- queue handling. Leave the still-active native handle and
                -- waiting actions alone; never start a successor over it.
                if timed.tick == hold.tick then timed.tick = hold.prior end
                timed.secondNatureHandoff = nil
                hold.head.secondNatureNativeHandoffExpired = true
            end
        end
        return false
    end
    if timed.tick == hold.tick then timed.tick = hold.prior end
    timed.secondNatureHandoff = nil
    if unchanged then advanceAfterStop(timed, hold.head) end
    return true
end

local function keepWaiters() end

-- In stock B42 Kahlua, rawget(instance, key) can return a metatable method.
-- Restore only a field this queue actually owned; otherwise later class hooks
-- would be hidden behind a stale function copied onto the player instance.
local function ownField(instance, key)
    for name, value in pairs(instance) do
        if name == key then return value end
    end
end

local function deferHandoff(player, timed, head)
    if timed.secondNatureHandoff then return timed.secondNatureHandoff end
    local previous = timed.tick
    local hold = {head=head, prior=ownField(timed, "tick")}
    if head.secondNatureHandoffTimeout then
        hold.timeout, hold.startedAt = head.secondNatureHandoffTimeout, getTimestampMs()
    end
    hold.tick = function(self)
        if ActionYield.finishHandoff(player) and previous then return previous(self) end
    end
    timed.secondNatureHandoff, timed.tick = hold, hold.tick
    return hold
end

local function preserveWaiters(timed, fn, ...)
    -- Protect this player's actual queue only while stock stop/reset is on
    -- the stack. Additions remain visible and explicit later clears still win.
    local reset, clear = ownField(timed, "resetQueue"), ownField(timed, "clearQueue")
    timed.resetQueue, timed.clearQueue = keepWaiters, keepWaiters
    local ok, result = pcall(fn, ...)
    if timed.resetQueue == keepWaiters then timed.resetQueue = reset end
    if timed.clearQueue == keepWaiters then timed.clearQueue = clear end
    return ok, result
end

local function removeOwnWaiters(timed, owner)
    local queue = timed.queue
    for index = #queue, 2, -1 do
        local action = queue[index]
        if action.secondNatureOwner == owner and not action:isStarted() then
            timed:removeFromQueue(action)
            action:forceCancel()
        end
    end
end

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
        if action.secondNatureOwner ~= owner and not action:isStarted() and not ActionYield.intake(action)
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
-- foreign it leans on), unlike somebody else's meal. Returns how many it took out.
function ActionYield.stopHeadForBite(player, owner)
    local timed = ISTimedActionQueue.getTimedActionQueue(player)
    local queue = timed.queue
    local head, bite = queue[1], queue[2]
    if not head or not bite or not bite.secondNatureInterject or ActionYield.intake(head) or head.secondNatureInterject
            or head.secondNatureOwner == owner or timed.secondNatureHandoff
            or timed:isCurrentActionAddingOtherActions() then return 0 end
    local ok, reason = preserveWaiters(timed, ISTimedActionQueue.clear, player)
    if not ok then error(reason) end
    if timed.queue[1] ~= head or (timed.current and timed.current ~= head) then return 1 end
    if not player:getCharacterActions():isEmpty() then
        deferHandoff(player, timed, head)
        return 1
    end
    advanceAfterStop(timed, head)
    return 1
end

function ActionYield.nativeStop(player, owner, head, original, ...)
    local timed = ISTimedActionQueue.getTimedActionQueue(player)
    if timed.current ~= head or timed.queue[1] ~= head or timed:isCurrentActionAddingOtherActions() then
        return original(head, ...)
    end
    -- Already in the native stop callback. Never recursively clear the Java
    -- stack, nor begin a successor that its still-unwinding clear would erase.
    local hold = deferHandoff(player, timed, head)
    hold.inStop = true
    local ok, result = preserveWaiters(timed, original, head, ...)
    hold.inStop = nil
    if timed.queue[1] == head and (not timed.current or timed.current == head) then removeOwnWaiters(timed, owner) end
    if not ok then error(result) end
    return result
end

-- Stock clear stops the entire native stack, even when the Lua head is stale.
function ActionYield.canClearHead(player, head)
    local timed = ISTimedActionQueue.getTimedActionQueue(player)
    if not head or timed.current ~= head or timed.queue[1] ~= head or timed:isCurrentActionAddingOtherActions() then return false end
    local native = player:getCharacterActions()
    return native:isEmpty() or (native:size() == 1 and head.action and native:contains(head.action))
end

function ActionYield.release(player, owner)
    local timed = ISTimedActionQueue.getTimedActionQueue(player)
    if not ActionYield.finishHandoff(player) then return false end
    local queue, head = timed.queue, timed.queue[1]
    removeOwnWaiters(timed, owner)
    if not head or head.secondNatureOwner ~= owner then
        for _, action in ipairs(queue) do if action.secondNatureOwner == owner then return false end end
        return true
    end
    if head.secondNatureNativeHandoffExpired then return true end
    if not ActionYield.canClearHead(player, head) then return false end
    local ok, reason = preserveWaiters(timed, ISTimedActionQueue.clear, player)
    if not ok then error(reason) end
    if timed.queue[1] ~= head or (timed.current and timed.current ~= head) then return true end
    if not player:getCharacterActions():isEmpty() then
        deferHandoff(player, timed, head)
        return false
    end
    advanceAfterStop(timed, head)
    return true
end

function ActionYield.nativeBusy(player)
    return ISTimedActionQueue.isPlayerDoingAction(player) or player:hasTimedActions()
end

-- Match the actual started foreign Lua head to its native action before
-- treating engine movement without player input as ordinary cooperative work.
function ActionYield.foreignMoving(player,queue,owner)
    local head=queue[1]
    if not player:isPlayerMoving() or not head or head.secondNatureOwner==owner
            or not head.action or not head:isStarted() or head.secondNatureStopped then return false end
    local native=player:getCharacterActions()
    return native:size()==1 and native:contains(head.action)
end

function ActionYield.occupied(player, queue, owner, finishCare)
    if not finishCare and ActionYield.hasForeign(queue, owner) then return true end
    if not queue[1] then return ActionYield.nativeBusy(player) end
    local native = player:getCharacterActions()
    return not native:isEmpty() and (native:size() ~= 1 or not queue[1].action or not native:contains(queue[1].action))
end

local function visibleOptions(menu)
    return menu and menu.options and menu.options[1] ~= nil and menu:isVisible()
        and (not menu.isReallyVisible or menu:isReallyVisible())
end

-- A right-click menu in use: shown, and the player at the controls (attending).
function ActionYield.contextOpen(player)
    if getTimestampMs and not ActionYield.attending(player, getTimestampMs()) then return false end
    return ActionYield.contextShown(player)
end

-- A right-click menu of this player's is shown, whoever is at the controls.
function ActionYield.contextShown(player)
    local menu = getPlayerContextMenu and getPlayerContextMenu(player:getPlayerNum())
    if visibleOptions(menu) then return true end
    -- In single-menu mode the root can be hidden while a submenu is open.
    if menu and menu.instanceMap and #menu.instanceMap > 0 and menu.isOptionSingleMenu and menu:isOptionSingleMenu() then
        for _, child in ipairs(menu.instanceMap) do
            if visibleOptions(child) then return true end
        end
    end
    return false
end

-- Whether the player is at the controls: any input in the last 15 seconds (after I am
-- going AFK, only deliberate input: a key, a click, a step). A map, a dialog or a
-- right-click menu left open by somebody who has walked away is no reason to wait (the
-- user: "the design should go off whether or not I'm afk in the map for like 10-15s or
-- so without moving", and "even leaving anything open at all while I'm afk is a death
-- sentence"). Ordinary windows (skills, crafting, building, mechanics, loot and
-- inventory panes) never count: they are often left open while Second Nature works.
ActionYield.attentionMs = 15000
function ActionYield.attending(player, now)
    local Presence = require "SecondNature/Autopilot/Presence"
    local idle = Presence.pinned(player) and Presence.quietMs(player, now) or Presence.aloneMs(player, now)
    return idle < ActionYield.attentionMs
end

-- Stock map reading ends its timed action before the map closes. Paper maps are
-- nonmodal windows, unlike a true blocking dialog. Only a map or a modal dialog in use
-- (see attending) is evidence of the player looking at something instead of the world.
-- A stock confirmation (ISModalDialog, or a class derived from it) is often added to the UI
-- without being the game's registered modal (the Sleep? question, for one).
local function modalDialog(panel)
    local class = panel and getmetatable(panel)
    for _ = 1, 12 do
        if type(class) ~= "table" then return false end
        if rawget(class, "Type") == "ISModalDialog" then return true end
        class = getmetatable(class)
    end
    return false
end

-- Whether a map or a dialog of this player's is open, whoever is at the controls. Escape
-- pressed with one open closes it; it is not a stop (see Controller sampleInspection).
function ActionYield.uiOpen(player, state, now)
    local index = player:getPlayerNum()
    local world = ISWorldMap_instance
    if world and world.playerNum == index and world:isVisible() then return true end
    local modal = UIManager and UIManager.getModal and UIManager.getModal()
    if modal and modal:isVisible() then
        local panel = modal.getTable and modal:getTable()
        if not panel or panel.playerNum == nil or panel.playerNum == index then return true end
    end
    if not UIManager or not UIManager.getUI then return false end
    if state.windowChecked and now >= state.windowChecked and now - state.windowChecked < 250 then
        return state.paperMapOpen
    end
    state.windowChecked, state.paperMapOpen = now, false
    local elements = UIManager.getUI()
    for i = 0, elements:size()-1 do
        local element = elements:get(i)
        local panel = element and element.getTable and element:getTable()
        local owner = panel and (panel.Type == "ISMapWrapper" and panel.mapUI and panel.mapUI.playerNum
            or modalDialog(panel) and (panel.player or panel.playerNum or index))
        if owner == index and not panel.isCollapsed and panel:isReallyVisible() then
            state.paperMapOpen = true
            break
        end
    end
    return state.paperMapOpen
end

-- A map or a dialog in use: open, and the player at the controls (attending).
function ActionYield.inspecting(player, state, now)
    return ActionYield.uiOpen(player, state, now) and ActionYield.attending(player, now)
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
