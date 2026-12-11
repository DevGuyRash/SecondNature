-- Looks after the survivor between somebody else's actions. A row of trees, a
-- crafting batch or another mod's loop can keep the queue busy for hours; a
-- helper that waits for it to be empty never helps. One bite or sip of what is
-- already carried goes between the running action and the next, through the
-- game's own "add after". Nothing is cancelled, replaced or reordered.
require "TimedActions/ISQueueActionsAction"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Actions = require "SecondNature/Core/Body/Actions"
local Body = require "SecondNature/Core/Body/Body"
local Consumables = require "SecondNature/Autopilot/Consumables"
local Danger = require "SecondNature/Core/Safety/Danger"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local MaskRestore = require "SecondNature/Autopilot/MaskRestore"
local Needs = require "SecondNature/Autopilot/SurvivalNeeds"
local Describe = require("SecondNature/Core/Runtime/Log").describe
local Supplies = require "SecondNature/Autopilot/Supplies"
local Tables = require "SecondNature/Core/Lang/Tables"

local Interject = {}
-- Whose a bite is (Core/Body/Actions): Autopilot's, but not a batch of its session's, so its own Stop never clears it.
Interject.OWNER = "autopilot.interject"
local retryMs, confirmMs, blockedRetryMs, tries = 20000, 10000, 60000, 6
-- From the third moodle of hunger or thirst, with Take over for severe needs on,
-- a bite or sip is retried promptly: waiting a minute is how a survivor starves.
local severeLevel, severeRetryMs, severeBlockedMs = 3, 5000, 10000

local function stat(player, kind)
    return player:getStats():get(kind == "water" and CharacterStat.THIRST or CharacterStat.HUNGER)
end

-- Only what is on the survivor and ready: no walking, opening or pouring in
-- the middle of someone else's work. The best supply may not be ready; the next
-- one may be.
function Interject.supply(player, kind, rejected)
    if kind == "food" and player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN) >= 3 then return nil end
    local skipped = {}
    Tables.assign(skipped, rejected)
    for _ = 1, tries do
        local entry = Supplies.choose(player, kind, false, skipped)
        local item = entry and entry.item
        if not item then return nil end
        local d = entry.description
        if entry.owned and not entry.transfer and not (d and (d.needsOpening or d.needsVessel)) then return item end
        if entry.transfer and entry.transfer.source.item then skipped[entry.transfer.source.item:getID()] = Clock.wallMs() + 1000 end
        skipped[item:getID()] = Clock.wallMs() + 1000
    end
end

-- Whether a need this serious may be met more urgently (the controller sets
-- state.takeOver from the setting "Take over for severe needs").
function Interject.severe(player, state)
    if not state.takeOver then return false end
    return Needs.level(player, "food") >= severeLevel or Needs.level(player, "water") >= severeLevel
end

-- Most pressing first. One that cannot be met must not hide one that can.
local function due(player, minLevel)
    local kinds = {}
    for _, kind in ipairs({"water", "food"}) do if Needs.level(player, kind) >= (minLevel or 1) then kinds[#kinds + 1] = kind end end
    if #kinds == 2 and Needs.level(player, "food") > Needs.level(player, "water") then kinds = {"food", "water"} end
    return kinds
end

local function allowed(player, state)
    return state.active and state.recovery and Danger.read(Body.of(player)) ~= "engaged" and not player:isAiming()
        and not player:isAttacking() and not player:isDraggingCorpse()
end

-- A stopped action resets the whole stock queue. That is right when the player
-- asked for it and wrong when a bite could not be finished.
local function protect(action, player)
    action.secondNatureIntake = true
    local begin, validStart, stop, perform = action.begin, action.isValidStart, action.stop, action.perform
    action.perform = function(self, ...)
        self.secondNatureFinished = true
        return perform(self, ...)
    end
    action.isValidStart = function() return true end
    action.begin = function(self, ...)
        if validStart(self) then return begin(self, ...) end
        self.secondNatureStopped = true
        local timed = ISTimedActionQueue.getTimedActionQueue(self.character)
        if timed.current == self and timed.queue[1] == self then timed:onCompleted(self) end
    end
    action.stop = function(self, ...)
        self.secondNatureStopped = true
        if player:pressedMovement(false) or player:pressedCancelAction() or player:isAiming() then return stop(self, ...) end
        return Actions.nativeStop(Body.of(player), Interject.OWNER, self, stop, ...)
    end
end

-- The stock chooser, except that finding nothing to do must not reset the
-- queue it was put into.
local function chooser(player, state, kind, receipt)
    local timed = ISTimedActionQueue.getTimedActionQueue(player)
    local action = ISQueueActionsAction:new(player, function()
        if state.interject ~= receipt or not allowed(player, state) or Needs.level(player, kind) < 1 then return end
        local item = Interject.supply(player, kind, state.rejected)
        if not item then return end
        local before = {}
        for _, queued in ipairs(timed.queue) do before[queued] = true end
        receipt.item, receipt.before = item, stat(player, kind)
        local mask = not state.maskRestore and MaskRestore.capture(player) or nil
        local ok, err = Actions.own(Body.of(player), Interject.OWNER, function() Consumables.consume(player, item, kind) end, kind)
        if not ok then error(err, 0) end
        for _, queued in ipairs(timed.queue) do
            if not before[queued] then protect(queued, player); receipt.actions[#receipt.actions + 1] = queued end
        end
        -- Should the bite be cut short with the mask off, it goes back on later.
        if mask then state.maskRestore = MaskRestore.track(mask, receipt.actions) end
    end)
    action.secondNatureInterject = true
    action.secondNatureIntake = true
    function action:start()
        self:beginAddingActions()
        local ok, message = pcall(self.addActionsFunction, self.character)
        local added = self:endAddingActions()
        receipt.queued = ok and added
        if not ok then log:error("error", {"where", "Interject", "message", message}, self.character) end
        self:forceComplete()
    end
    return action
end

function Interject.settle(player, state, queue, now)
    local receipt = state.interject
    if not receipt then return false end
    for _, action in ipairs(queue) do
        if action == receipt.action then return true end
        for _, bite in ipairs(receipt.actions) do if action == bite then return true end end
    end
    if not receipt.queued or not receipt.item then
        state.interject, state.interjectNext = nil, now + blockedRetryMs
        return false
    end
    receipt.leftAt = receipt.leftAt or now
    local value = stat(player, receipt.kind)
    local helped = value < receipt.before - Consumables.restoredThreshold
    if not helped and now >= receipt.leftAt and now - receipt.leftAt < confirmMs then return true end
    log:event("interject.result", {"kind", receipt.kind, "item", Describe.item(receipt.item), "before", receipt.before, "now", value, "helped", helped}, player)
    local interrupted = false
    for _, action in ipairs(receipt.actions) do if action.secondNatureStopped then interrupted = true end end
    if not helped and not interrupted then Supplies.rejectScoutIntake(state.rejected, receipt.item, receipt.kind, true) end
    state.interject = nil
    local severe = Interject.severe(player, state)
    state.interjectNext = now + (helped and (severe and severeRetryMs or retryMs) or (severe and severeBlockedMs or blockedRetryMs))
    return false
end

-- queue[1] is foreign and running. Returns the kind when something was placed.
-- minLevel: only needs at least this serious (Autopilot's own switch for
-- eating between actions may be off while severe needs are still met).
function Interject.consider(player, state, queue, now, minLevel)
    if Interject.settle(player, state, queue, now) then return nil end
    if state.interjectNext and now < state.interjectNext and state.interjectNext - now <= blockedRetryMs then return nil end
    local head = queue[1]
    local timed = ISTimedActionQueue.getTimedActionQueue(player)
    if not head or Actions.mine(head, "autopilot") or not head.isStarted or not head:isStarted() or head.secondNatureStopped
            or timed.current ~= head or timed:isCurrentActionAddingOtherActions() or timed.secondNatureHandoff then return nil end
    if not allowed(player, state) then return nil end
    local kinds = due(player, minLevel)
    if #kinds == 0 then return nil end
    state.interjectNext = now + (Interject.severe(player, state) and severeRetryMs or retryMs)
    local kind
    for _, candidate in ipairs(kinds) do
        if not kind and Interject.supply(player, candidate, state.rejected) then kind = candidate end
    end
    if not kind then
        log:change("interject.none", table.concat(kinds), {"needs", table.concat(kinds, " "), "behind", Describe.action(head)}, player)
        return nil
    end
    local receipt = {kind=kind, actions={}}
    local action = chooser(player, state, kind, receipt)
    if not ISTimedActionQueue.addAfter(head, action) then return nil end
    receipt.action = action
    state.interject = receipt
    log:event("interject", {"kind", kind, "level", Needs.level(player, kind), "behind", Describe.action(head), "ahead", #queue}, player)
    return kind
end

return Interject
