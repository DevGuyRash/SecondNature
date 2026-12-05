-- Queues the game's timed actions for a module and knows whose each queued action is. See docs/core/index.md, "Body".
--   Actions.queue(body, module, action, tag[, opts])   stamp action.secondNatureOwner = { module, tag }, watch it, add it;
--                                              the action when the game queued it, nil when it refused.
--                                              opts.merge: the game may merge it with another of the module's transfers of
--                                              the same tag (a batch of light items is one action); still never with anyone else's
--   Actions.own(body, module, fn, tag)         run fn; every action it queues for this body is the module's.
--                                              Returns true and the list, or false and the error
--   Actions.claim(action, module[, tag])      stamp and watch an action the module queues itself (it is added after this)
--                                              or that one of its running actions made; false when already stamped
--   Actions.mine(action[, module])             the action is the module's (with no module: any module's)
--   Actions.foreign(body[, module])            the first queued action that is not ours (not the module's; with no
--                                              module, one no Second Nature module stamped), or nil
--   Actions.busy(body[, module])               one of the module's (any module's) actions is still queued or running
--   Actions.occupied(body, module[, lenient])  the body is held by something that is not the module's: a foreign
--                                              action queued, or the engine busy beyond the head
--   Actions.nativeBusy(body)                   the engine is running an action for the body (whoever's)
--   Actions.canClear(body, head)               a clear would stop only this head: it is the running head and the engine
--                                              runs nothing else (stock clear stops the whole native stack)
--   Actions.clearOwn(body, module)             take the module's own actions out of the queue, never anyone else's,
--                                              unless the module holds the body with opts.clears. true when done;
--                                              false while the engine still drains (ask again next frame)
--   Actions.handoff(body)                      true when no deferred handoff is waiting (see nativeStop)
--   Actions.nativeStop(body, module, head, original, ...)   the body of a wrapped `stop` of an action that is the
--                                              head: runs it with the queue kept (stock stop resets the whole queue),
--                                              drops the module's own waiters, defers the successor until the engine
--                                              has drained the old head
--   Actions.watch(action, handlers)            record start, perform and stop on the action (Actions.state) and call
--                                              handlers.start / .perform / .stop(action) before each
--   Actions.state(action), Actions.rejected(action)   { started, performed, stopped, rejected, startedAt }; a server
--                                              turned the transfer down or it was never sent
--   Actions.captured(fn)                       the actions a game routine would queue, taken instead (Hooks.swap)
--   Actions.seconds(action)                    how long it takes this survivor now, at the engine's 30 fps clock
--   Actions.preview(fn, globals, ...)          run a game function under a temporary global environment; fn may be
--                                              {owner, name}, taken from Hooks.original so wrappers stay out of it
--   Actions.sharedActions()                    true when the server lists the mod (the server-checked actions can be
--                                              queued); always true off a server
-- Queue lessons built in: a stopped head resets the queue and unstarted siblings get only forceCancel; perform is
-- never called here; on a client ISGrabItemAction transacts only its first world object (a caller's concern).
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Log = require "SecondNature/Core/Runtime/Log"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Control = require "SecondNature/Core/Body/Control"
local Presence = require "SecondNature/Core/Body/Presence"

local Actions = {}

local function pack(...) return { n = select("#", ...), ... } end

-- The engine's clock: GameTime.getThirtyFPSMultiplier is getMultiplier() / 1.6, so an action's ticks pass at 1.6 a
-- thirtieth of a second, 48 a second (what Defense measured from the jar).
Actions.TICKS = 1.6 * 30

local function ownerOf(action)
    return type(action) == "table" and action.secondNatureOwner or nil
end

local function mine(action, module)
    local owner = ownerOf(action)
    if module == nil then return owner ~= nil end
    return owner ~= nil and owner.module == module
end

Actions.mine = mine

local function refuse() return false end
local function nothing() end

-- The game merges a transfer that follows another transfer of the same containers into the head and wipes it
-- (ISInventoryTransferAction:checkQueueList): our own transfer must never merge into somebody else's head, nor theirs
-- into ours, or items are lost from under whoever queued them. A transfer refuses a merge when either side has an
-- onCompleteFunc, and says no to canMergeAction itself.
-- A batch of a module's own (opts.merge) merges as the game would, with the callbacks the other check looks at set aside.
local function mergeable(action, module, tag)
    local game = action.canMergeAction
    action.canMergeAction = function(self, other)
        local owner = ownerOf(other)
        if not (owner and owner.merge and owner.module == module and owner.tag == tag) then return false end
        local mine, theirs = self.onCompleteFunc, other.onCompleteFunc
        self.onCompleteFunc, other.onCompleteFunc = nil, nil
        local ok, result = pcall(game, self, other)
        self.onCompleteFunc, other.onCompleteFunc = mine, theirs
        return ok and result == true
    end
end

local function stamp(action, module, tag, merge)
    action.secondNatureOwner = { module = module, tag = tag, merge = merge == true or nil }
    if action.canMergeAction ~= nil then
        if merge == true then mergeable(action, module, tag) else action.canMergeAction = refuse end
        if action.onCompleteFunc == nil then action.onCompleteFunc, action.onCompleteArgs = nothing, {} end
    end
end

local function timedQueue(body)
    return body and body:queue() or nil
end

-- A server turned this transfer down, or it was never sent, so nothing is on its way.
function Actions.rejected(action)
    return type(isClient) == "function" and isClient() == true and type(action) == "table"
        and action.transactionId ~= nil and type(isItemTransactionRejected) == "function"
        and isItemTransactionRejected(action.transactionId) == true
end

function Actions.state(action)
    return type(action) == "table" and action.secondNatureState or nil
end

local METHODS = { { "start", "started" }, { "perform", "performed" }, { "stop", "stopped" } }

-- handlers.start / .perform / .stop(action) run before the game's method, each under its own guard site named by the
-- module (handlers.name or the action's stamp), so one failing watcher never rests another module's.
function Actions.watch(action, handlers, module)
    if type(action) ~= "table" then return nil end
    local state = action.secondNatureState
    if not state then
        state = { hooks = { start = {}, perform = {}, stop = {} } }
        action.secondNatureState = state
        for _, pair in ipairs(METHODS) do
            local method, flag = pair[1], pair[2]
            local inner = action[method]
            if type(inner) == "function" then
                action[method] = function(self, ...)
                    if method ~= "perform" then state[flag] = true end
                    if method == "start" then state.startedAt = Clock.wallMs() end
                    if method == "stop" then state.rejected = Actions.rejected(self) end
                    for _, hook in ipairs(state.hooks[method]) do Log.guard(hook.site, hook.fn, self) end
                    local r = pack(inner(self, ...))
                    -- A stock transfer or grab performs once per item and resets itself: it is performed when the
                    -- game has taken it out of the queue.
                    if method == "perform" and not (ISTimedActionQueue and ISTimedActionQueue.hasAction
                            and ISTimedActionQueue.hasAction(self)) then
                        state.performed = true
                    end
                    return unpack(r, 1, r.n)
                end
            end
        end
    end
    if handlers then
        local who = tostring(handlers.name or module or (ownerOf(action) and ownerOf(action).module) or "?")
        for _, pair in ipairs(METHODS) do
            local handler = handlers[pair[1]]
            if type(handler) == "function" then
                local list = state.hooks[pair[1]]
                list[#list + 1] = { fn = handler, site = "actions:" .. who .. ":" .. pair[1] }
            end
        end
    end
    return state
end

function Actions.claim(action, module, tag)
    if type(action) ~= "table" or action.secondNatureOwner or module == nil then return false end
    stamp(action, module, tag)
    Actions.watch(action, nil, module)
    return true
end

function Actions.queue(body, module, action, tag, opts)
    if not body or type(action) ~= "table" or not (ISTimedActionQueue and ISTimedActionQueue.add) then return nil end
    if action.character ~= body.character then return nil, "wrong character" end
    stamp(action, module, tag, opts and opts.merge)
    Actions.watch(action)
    ISTimedActionQueue.add(action)
    if ISTimedActionQueue.hasAction and ISTimedActionQueue.hasAction(action) then return action end
    return nil
end

-- `opts.each(action)` is called for every action as it is claimed, before the game gets it (it may start it inside the
-- call that queues it); it may return another module name to stamp the action with instead (follow-ups that must outlive
-- the module's own stop). The module's claims are otherwise unchanged.
function Actions.own(body, module, fn, tag, opts)
    local queue = timedQueue(body)
    if not queue or type(fn) ~= "function" then return false, "no queue" end
    local character, claimed, before = body.character, {}, {}
    for _, action in ipairs(queue.queue) do before[action] = true end
    local function claim(action)
        if type(action) == "table" and not action.secondNatureOwner then
            local stampAs = module
            if opts and type(opts.each) == "function" then
                local other = Log.guard("actions:" .. tostring(module) .. ":each", opts.each, action)
                if type(other) == "string" then stampAs = other end
            end
            stamp(action, stampAs, tag)
            Actions.watch(action, nil, stampAs)
            claimed[#claimed + 1] = action
        end
    end
    local add = ISTimedActionQueue.add
    -- The game may start the first action inside the call that queues it, so each is taken in hand on its way there.
    local temp = function(action, ...)
        if type(action) == "table" and action.character == character then claim(action) end
        return add(action, ...)
    end
    local ok, err = Hooks.swap(ISTimedActionQueue, "add", temp, fn)
    -- What reached the queue another way (addAfter, a child action) is the module's too.
    for _, action in ipairs(queue.queue) do
        if not before[action] then claim(action) end
    end
    if not ok then return false, err end
    -- Only what the game admitted: a refused submission (ignoreAction, asleep) is not the module's.
    local admitted = {}
    for _, action in ipairs(claimed) do
        if queue:indexOf(action) ~= -1 then admitted[#admitted + 1] = action end
    end
    return true, admitted
end

function Actions.foreign(body, module)
    local queue = timedQueue(body)
    if not queue then return nil end
    for _, action in ipairs(queue.queue) do
        if module == nil then
            if not ownerOf(action) then return action end
        elseif not mine(action, module) then
            return action
        end
    end
    return nil
end

function Actions.busy(body, module)
    local queue = timedQueue(body)
    if not queue then return false end
    for _, action in ipairs(queue.queue) do
        if mine(action, module) then return true end
    end
    return false
end

local function nativeBusy(body)
    local c = body.character
    return (ISTimedActionQueue.isPlayerDoingAction and Safe.try(ISTimedActionQueue.isPlayerDoingAction, c) == true)
        or Safe.call(c, "hasTimedActions") == true
end

function Actions.nativeBusy(body) return body ~= nil and nativeBusy(body) end

function Actions.occupied(body, module, lenient)
    local queue = timedQueue(body)
    if not queue then return false end
    if not lenient and Actions.foreign(body, module) then return true end
    local head = queue.queue[1]
    if not head then return nativeBusy(body) end
    local native = Safe.call(body.character, "getCharacterActions")
    if not native then return false end
    return Safe.call(native, "isEmpty") ~= true
        and (Num.of(Safe.call(native, "size"), 0) ~= 1 or not head.action or Safe.call(native, "contains", head.action) ~= true)
end

-- ---------------------------------------------------------------------------------------------------- the handoff

-- A cancellation, not a retrigger or a successful perform: the head leaves and the next valid action begins. Stock
-- onCompleted would reset the whole queue (cancelling every waiter) at a successor that fails isValidStart; here only
-- that successor is force-cancelled and the others keep their place.
local function advanceAfterStop(timed, head)
    timed.current = nil
    timed:removeFromQueue(head)
    while timed.queue[1] do
        local successor = timed.queue[1]
        local ok, valid = pcall(successor.isValidStart, successor)
        if ok and valid then
            timed.current = successor
            successor:begin()
            return
        end
        timed:removeFromQueue(successor)
        Safe.call(successor, "forceCancel")
    end
end

-- The player's own movement, aim or fight is still going on: whatever it interrupted must not be started under it
-- (a held key stops the next action at once and wipes the rest of the queue).
local INTERRUPTS = { moving = true, running = true, aiming = true, attacking = true, shoving = true }
local function interrupted(body)
    return INTERRUPTS[Presence.acting(body)] == true
end

local function keepWaiters() end

-- In stock B42 Kahlua rawget(instance, key) can return a metatable method: only a field the queue itself holds is
-- put back, or later class hooks would hide behind a stale copy.
local function ownField(instance, key)
    for name, value in pairs(instance) do
        if name == key then return value end
    end
end

-- A stop that stock performs drains the engine's native head after the Lua callback returns: a successor must not
-- start on top of it (native StartAction wipes the character's current stack), and the stock tick must not reap the
-- stopped head as bugged meanwhile. The hook belongs to this body's queue only.
local function deferHandoff(timed, head)
    if timed.secondNatureHandoff then return timed.secondNatureHandoff end
    local previous = timed.tick
    local hold = { head = head, prior = ownField(timed, "tick") }
    if head.secondNatureHandoffTimeout then
        hold.timeout, hold.startedAt = head.secondNatureHandoffTimeout, Clock.wallMs()
    end
    hold.tick = function(self)
        if Actions.handoff(hold.body) and previous then return previous(self) end
    end
    timed.secondNatureHandoff, timed.tick = hold, hold.tick
    return hold
end

function Actions.handoff(body)
    local timed = timedQueue(body)
    if not timed then return true end
    local hold = timed.secondNatureHandoff
    if not hold then return true end
    hold.body = hold.body or body
    if hold.inStop then return false end
    local unchanged = timed.queue[1] == hold.head and (not timed.current or timed.current == hold.head)
    local native = Safe.call(body.character, "getCharacterActions")
    if unchanged and native and Safe.call(native, "isEmpty") ~= true then
        if hold.timeout then
            local at = Clock.wallMs()
            if at < hold.startedAt then hold.startedAt = at end
            if at - hold.startedAt >= hold.timeout then
                -- A failed walk must not replace stock queue handling for good: leave the still-active native
                -- handle and the waiting actions alone, and never start a successor over it.
                if timed.tick == hold.tick then timed.tick = hold.prior end
                timed.secondNatureHandoff = nil
                hold.head.secondNatureHandoffExpired = true
            end
        end
        return false
    end
    if unchanged and interrupted(body) then return false end
    if timed.tick == hold.tick then timed.tick = hold.prior end
    timed.secondNatureHandoff = nil
    if unchanged then advanceAfterStop(timed, hold.head) end
    return true
end

-- Runs fn with this queue's reset and clear turned off: stock stop and clear reset the whole queue.
local function keeping(timed, fn, ...)
    local reset, clear = ownField(timed, "resetQueue"), ownField(timed, "clearQueue")
    timed.resetQueue, timed.clearQueue = keepWaiters, keepWaiters
    local ok, result = pcall(fn, ...)
    if timed.resetQueue == keepWaiters then timed.resetQueue = reset end
    if timed.clearQueue == keepWaiters then timed.clearQueue = clear end
    return ok, result
end

local function removeOwnWaiters(timed, module)
    local queue = timed.queue
    for index = #queue, 2, -1 do
        local action = queue[index]
        if mine(action, module) and not Safe.call(action, "isStarted") then
            timed:removeFromQueue(action)
            Safe.call(action, "forceCancel")
        end
    end
end

function Actions.nativeStop(body, module, head, original, ...)
    local timed = timedQueue(body)
    if not timed or timed.current ~= head or timed.queue[1] ~= head or timed:isCurrentActionAddingOtherActions() then
        return original(head, ...)
    end
    -- Already inside the native stop callback: never clear the engine's stack again, nor begin a successor that
    -- its still-unwinding clear would erase.
    local hold = deferHandoff(timed, head)
    hold.body, hold.inStop = body, true
    local ok, result = keeping(timed, original, head, ...)
    hold.inStop = nil
    if timed.queue[1] == head and (not timed.current or timed.current == head) then removeOwnWaiters(timed, module) end
    if not ok then error(result, 0) end
    return result
end

-- Stock clear stops the engine's entire native stack, even when the Lua head is stale.
local function canClearHead(body, timed, head)
    if not head or timed.current ~= head or timed.queue[1] ~= head or timed:isCurrentActionAddingOtherActions() then
        return false
    end
    local native = Safe.call(body.character, "getCharacterActions")
    if not native then return false end
    return Safe.call(native, "isEmpty") == true
        or (Num.of(Safe.call(native, "size"), 0) == 1 and head.action ~= nil and Safe.call(native, "contains", head.action) == true)
end

function Actions.canClear(body, head)
    local timed = timedQueue(body)
    return timed ~= nil and canClearHead(body, timed, head)
end

function Actions.clearOwn(body, module)
    local timed = timedQueue(body)
    if not timed then return true end
    local held = Control.owner(body)
    if held and held.module == module and held.clears then
        ISTimedActionQueue.clear(body.character)
        return true
    end
    if not Actions.handoff(body) then return false end
    removeOwnWaiters(timed, module)
    local queue, head = timed.queue, timed.queue[1]
    if not head or not mine(head, module) then
        for _, action in ipairs(queue) do
            if mine(action, module) then return false end
        end
        return true
    end
    if head.secondNatureHandoffExpired then return true end
    if not canClearHead(body, timed, head) then return false end
    -- The engine drops a head still waiting to start without calling stop (interruptWaitToStart); the clear that would
    -- have cancelled it is turned off, so the one forceCancel is ours.
    local waiting = not Safe.call(head, "isStarted")
    local ok, reason = keeping(timed, ISTimedActionQueue.clear, body.character)
    if not ok then error(reason, 0) end
    if waiting then Safe.call(head, "forceCancel") end
    if timed.queue[1] ~= head or (timed.current and timed.current ~= head) then return true end
    local native = Safe.call(body.character, "getCharacterActions")
    if (native and Safe.call(native, "isEmpty") ~= true) or interrupted(body) then
        deferHandoff(timed, head).body = body
        return false
    end
    advanceAfterStop(timed, head)
    return true
end

-- ---------------------------------------------------------------------------------------------- timing and preview

function Actions.captured(fn)
    if not (ISTimedActionQueue and type(fn) == "function") then return nil end
    local actions = {}
    local ok, err = Hooks.swap(ISTimedActionQueue, "add", function(action)
        actions[#actions + 1] = action
        return action
    end, fn)
    if not ok then return nil, err end
    return actions
end

-- The ticks the action names, with what moods, pain and temperature add (ISBaseTimedAction.adjustMaxTime, as the game
-- does when it starts one). A negative count is the game's "until finished" (a client's transfer): no known length.
function Actions.seconds(action)
    if type(action) ~= "table" then return 0 end
    local ticks = Num.of(action.maxTime, 0)
    if ticks < 0 then return math.huge end
    if ticks > 1 and action.adjustMaxTime then
        local adjusted = Safe.call(action, "adjustMaxTime", ticks)
        if type(adjusted) == "number" then ticks = adjusted end
    end
    return math.max(0, ticks) / Actions.TICKS
end

-- Preview routines run synchronously: the environment is put back before any other action or UI event can use it.
function Actions.preview(fn, globals, ...)
    if type(fn) == "table" then fn = Hooks.original(fn[1], fn[2]) end
    if type(fn) ~= "function" or type(globals) ~= "table" then return false, "nothing to run" end
    local ok, environment = pcall(getfenv, fn)
    if not ok then return false, environment end
    local set, failure = pcall(setfenv, fn, setmetatable(globals, { __index = environment }))
    if not set then return false, failure end
    local result = pack(pcall(fn, ...))
    setfenv(fn, environment)
    return unpack(result, 1, result.n)
end

function Actions.sharedActions()
    if not (type(isClient) == "function" and isClient()) then return true end
    local mods = type(getActivatedMods) == "function" and Safe.try(getActivatedMods)
    return mods ~= nil and mods ~= false and Safe.call(mods, "contains", "SecondNature") == true
end

return Actions
