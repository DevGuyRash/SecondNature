-- Other automation that owns the survivor for now. While it runs, Autopilot
-- keeps to what cannot wait: such mods often wait for an empty action queue,
-- so a long optional practice of ours would hold them up until it ended.
local Coexist = {}

-- Auto All (exercise, and its other jobs) publishes the job that holds each
-- player's slot: AutoAll.tasks[playerNum]. Returns a name for the log and the
-- window, or nil when nothing else is in charge.
function Coexist.owner(player)
    local ok, name = pcall(function()
        if type(AutoAll) ~= "table" then return nil end
        if type(AutoAll.isRunning) == "function" and not AutoAll.isRunning(player) then return nil end
        local tasks = AutoAll.tasks
        local task = type(tasks) == "table" and tasks[player:getPlayerNum()]
        if type(task) ~= "table" or task.active == false then return nil end
        return "Auto All" .. (task.kind and (" (" .. tostring(task.kind) .. ")") or "")
    end)
    return ok and name or nil
end

local reloadTarget = {ISLoadBulletsInMagazine="magazine", ISUnloadBulletsFromMagazine="magazine",
    ISReloadWeaponAction="gun", ISUnloadBulletsFromFirearm="gun"}

local function targets(action, item)
    local field = action and reloadTarget[action.Type]
    local target = field and action[field]
    return target and type(target.getID) == "function" and target:getID() == item:getID()
end

function Coexist.reloading(player, queue)
    local aa = AutoAll
    if not (type(aa) == "table" and type(aa.getTask) == "function" and type(aa.startTask) == "function"
            and type(aa.stop) == "function" and type(aa.opt) == "function" and type(aa.Reload) == "table"
            and type(aa.Reload.start) == "function" and type(aa.Reload.isMagazine) == "function") then return nil end
    local ok, task = pcall(aa.getTask, player)
    if not ok or type(task) ~= "table" then return nil end
    if task and task.active and task.player == player and task.kind == "reload" and task.job == nil
            and task.phase == "cycling" and type(task.queued) == "number" and type(task.isMagazine) == "boolean"
            and task.item and type(task.item.getID) == "function"
            and targets(queue[1], task.item) then return task end
end

function Coexist.pauseReload(player, state, queue)
    local task = Coexist.reloading(player, queue)
    if not task then return false end
    local remaining = 0
    for _, action in ipairs(queue) do
        if targets(action, task.item) then remaining = remaining + 1 end
    end
    -- Auto All counts queued pairs. A pair still in the queue has not finished.
    local completed = math.max(0, math.floor((task.queued - remaining) / 2))
    local paused = {kind="reload", player=player, think=function() end, allowMove=true,
        clearQueueOnStop=false, speedGaveUp=true}
    local receipt = {task=paused, itemId=task.item:getID(), itemType=task.item:getFullType(),
        completed=completed, moved=task.moved, at=getTimestampMs(), firearm=not task.isMagazine,
        unloading=queue[1].Type=="ISUnloadBulletsFromMagazine" or queue[1].Type=="ISUnloadBulletsFromFirearm"}
    -- Replacing the trainer uses its own queue cancellation. Stop, Escape, safety
    -- checks and a new Auto All job can still retire the paused task normally.
    if not AutoAll.startTask(paused) then return false end
    state.pausedReload = receipt
    return true
end

function Coexist.finishReload(player, state, resume)
    local receipt = state.pausedReload
    if not receipt then return false end
    state.pausedReload = nil
    local ok, current = pcall(function() return AutoAll.getTask(player) end)
    if not ok or current ~= receipt.task then return false end
    if not resume then receipt.task.clearQueueOnStop=false; AutoAll.stop(player); return false end
    local inventory = player:getInventory()
    local item = inventory:getItemById(receipt.itemId)
    local held = receipt.firearm and player:getPrimaryHandItem()
    if not item or item:getFullType() ~= receipt.itemType or receipt.firearm and (not held or held:getID() ~= receipt.itemId) then
        receipt.task.clearQueueOnStop = false
        AutoAll.stop(player)
        return false
    end
    -- A fresh trainer opens with a load. Finish an interrupted unload through
    -- the stock menu, also freeing loose rounds if the item contains the last ones.
    local rounds = item:getCurrentAmmoCount()
    local ammoKey = item:getAmmoType():getItemKey()
    if not receipt.unloadQueued and rounds > 0 and (receipt.unloading or not inventory:containsWithModule(ammoKey)) then
        receipt.unloadQueued = true
        -- Stop Training leaves the queue alone: whatever the player queues behind this stock
        -- unload is theirs, and the unload itself is harmless to let finish.
        receipt.task.clearQueueOnStop = false
        state.pausedReload = receipt
        if AutoAll.Reload.isMagazine(item) then ISInventoryPaneContextMenu.onUnloadBulletsFromMagazine(player,item)
        else ISInventoryPaneContextMenu.onUnloadBulletsFromFirearm(player,item) end
        return true
    end
    receipt.task.clearQueueOnStop = false
    -- Magazine and loose rounds arrive in separate server updates.
    if receipt.unloadQueued and rounds > 0 or rounds == 0 and inventory:getItemCountRecurse(ammoKey) == 0 then
        local now = getTimestampMs()
        if not receipt.waitAmmoAt or now < receipt.waitAmmoAt then receipt.waitAmmoAt = now end
        if now - receipt.waitAmmoAt < 3000 then state.pausedReload = receipt; return true end
        AutoAll.stop(player)
        return false
    end
    if receipt.unloading then receipt.completed = receipt.completed + 1 end
    AutoAll.stop(player)
    local limit = AutoAll.opt("reloadMaxCycles") or 0
    if limit > 0 and receipt.completed >= limit then return false end
    AutoAll.Reload.start(player, item)
    local restarted = AutoAll.getTask(player)
    if not restarted then return false end
    -- Reload.start prepares the item. Its first update builds fresh actions
    -- from the current inventory and the pairs still owed under the cycle cap.
    restarted.cycles, restarted.cyclesQueued = receipt.completed, receipt.completed
    restarted.finished, restarted.queued = receipt.completed * 2, receipt.completed * 2
    restarted.moved = receipt.moved or 0
    return true
end

return Coexist
