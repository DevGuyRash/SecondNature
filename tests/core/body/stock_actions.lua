-- Body/Actions against the installed game's own queue and base action (client/TimedActions/ISTimedActionQueue.lua,
-- shared/TimedActions/ISBaseTimedAction.lua, client/TimedActions/WalkToTimedAction.lua). The native action stack, the path
-- result and the Java handle are explicit doubles.
-- Run: lua5.1 tests/core/body/stock_actions.lua <game media path> [--kahlua-queue-lookup]
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/body/double.lua")) or assert(loadfile("tests/core/body/double.lua"))()
local eq, check = S.eq, S.check

package.preload.ISBaseObject = function()
    ISBaseObject = {}
    function ISBaseObject:derive(kind)
        local obj = { Type = kind }
        setmetatable(obj, { __index = self })
        return obj
    end
end
function instanceof() return false end
table.wipe = function(t) for k in pairs(t) do t[k] = nil end end
Events = { OnTick = { Add = function() end } }
for _, name in ipairs({ "ClimbThroughWindowState", "ClimbOverFenceState", "ClimbOverWallState", "ClimbState",
    "ClimbDownState", "CloseWindowState", "OpenWindowState", "ForceOpenState" }) do
    _G[name] = { instance = function() return {} end }
end
ISLogSystem = { logAction = function() end }
LuaTimedActionNew = { new = function(lua)
    return { lua = lua, isStarted = function() return not lua.waiting end, getJobDelta = function() return 0 end,
        hasStalled = function() return false end, setPathfinding = function() end,
        setAllowedWhileDraggingCorpses = function() end, forceStop = function(self) self.lua:stop() end }
end }
local function stock(path)
    if loadUpstream then loadUpstream(path)
    else assert(loadfile(assert(arg[1], "Pass the game media path") .. "/lua/" .. path))() end
end
stock("client/TimedActions/ISTimedActionQueue.lua")
stock("shared/TimedActions/ISBaseTimedAction.lua")
-- Optional portable replay of the lookup observed in the installed game's Kahlua, where rawget on a queue instance can
-- return an inherited method. Scoped to these stock queue instances only; the native run uses its own implementation.
if not loadUpstream and arg and arg[2] == "--kahlua-queue-lookup" then
    local luaRawget = rawget
    rawget = function(instance, key)
        if getmetatable(instance) == ISTimedActionQueue then return instance[key] end
        return luaRawget(instance, key)
    end
end
S.game()
local clock = S.clock(0)

local Body = S.fresh "SecondNature/Core/Body/Body"
local Actions = S.fresh "SecondNature/Core/Body/Actions"
local MODULE = "autopilot"

-- A player whose native stack is the double's: StartAction begins the Lua action's handle, a clear stops it.
local function newPlayer()
    local p = D.player({ num = 0 })
    p.s.native = nil
    function p:StartAction(a) p.s.native = a; a.lua:start() end
    -- A started native action gets stop; one still waiting to start gets interruptWaitToStart and no stop (Java).
    function p:StopAllActionQueue()
        local native = p.s.native
        if native and native.lua then
            if native.lua.waiting then native.lua:interruptWaitToStart() else native.lua:stop() end
        end
        p.s.native = p.s.afterClear
    end
    return p, Body.of(p)
end
local function action(p, name)
    local a = ISBaseTimedAction:new(p)
    a.Type = name
    function a:start() self.starts = (self.starts or 0) + 1 end
    function a:forceCancel() self.cancels = (self.cancels or 0) + 1 end
    return a
end
local function mine(a) a.secondNatureOwner = { module = MODULE } return a end
local add = ISTimedActionQueue.add

-- Test public lookup behaviour: a queue's own hooks must be back after Actions is done with it.
local function checkBinding(q, name, localOverride)
    local original = ISTimedActionQueue[name]
    local later = function() end
    ISTimedActionQueue[name] = later
    local observed = q[name]
    ISTimedActionQueue[name] = original
    check(observed == (localOverride or later), "the queue did not get its binding back for " .. name)
end

-- The stock lesson, unprotected: a stopped head resets the queue and unstarted siblings get only forceCancel.
do
    local p = newPlayer()
    local head, waiter = action(p, "Head"), action(p, "Waiter")
    add(head); add(waiter)
    ISTimedActionQueue.clear(p)
    eq(waiter.cancels, 1, "stock: the unstarted sibling is cancelled when the head is stopped")
    eq(#ISTimedActionQueue.getTimedActionQueue(p).queue, 0, "stock: and the queue is empty")
end

-- clearOwn: the head is ours, a retrigger is pending, a foreign action follows and the stop appends another ------------
do
    local p, body = newPlayer()
    local head, ownTail = mine(action(p, "Meditate")), mine(action(p, "Stand"))
    local first, second, appended = action(p, "Workout"), action(p, "Drink"), action(p, "ReentrantWork")
    function head:stop()
        self.stops = (self.stops or 0) + 1
        ISBaseTimedAction.stop(self)
        add(appended)
    end
    head.retriggerLastAction = true
    local retrigger = {}
    function retrigger:getTable() error("A cancelled owned action must not trigger the previous action") end
    add(head)
    p:setTimedActionToRetrigger(retrigger)
    p.getTimedActionToRetrigger = function() return retrigger end
    add(first); add(ownTail); add(second)
    local q = ISTimedActionQueue.getTimedActionQueue(p)
    eq(Actions.clearOwn(body, MODULE), true, "the module's actions are cleared")
    eq(head.stops, 1, "the head was stopped once")
    eq(ownTail.cancels, 1, "its waiter was cancelled once")
    eq(#q.queue, 3, "three actions remain")
    check(q.queue[1] == first and q.queue[2] == second and q.queue[3] == appended, "in their order, the one appended by the stop last")
    eq(first.starts, 1, "the first foreign action began")
    check(not second.starts and not appended.starts, "and only it")
    eq(q.current, first, "the queue's current is that action")
    check(p.s.native == first.action, "and the engine runs its handle")
    checkBinding(q, "resetQueue")
    checkBinding(q, "clearQueue")
    q:tick()
    p.s.native = nil; first:perform()
    eq(second.starts, 1, "the second follows the first")
    p.s.native = nil; second:perform()
    eq(appended.starts, 1, "then the appended one")
    eq(Actions.clearOwn(body, MODULE), true, "foreign-only: nothing to clear")
    eq(appended.starts, 1, "and the foreign head is not disturbed")
    check(p.s.native == appended.action, "its handle still runs")
    p.s.native = nil; appended:perform()
    eq(#q.queue, 0, "the queue drains")
    eq(q.current, nil, "with no current")
end

-- The engine has not drained the native stack: the successor waits for it, ticks do not start it ---------------------------
do
    local p, body = newPlayer()
    local head, first = mine(action(p, "Meditate")), action(p, "Workout")
    add(head); add(first)
    local q = ISTimedActionQueue.getTimedActionQueue(p)
    p.s.afterClear = {}
    eq(Actions.clearOwn(body, MODULE), false, "still draining: ask again")
    check(q.queue[1] == head and not first.starts, "the foreign action has not started")
    eq(Actions.handoff(body), false, "the handoff is waiting")
    q:tick()
    check(not first.starts and q.secondNatureHandoff, "a tick does not start it over the draining handle")
    p.s.native = nil
    q:tick()
    eq(first.starts, 1, "once the engine is clear the next tick starts the successor")
    eq(q.current, first, "it is the queue's current")
    check(q.queue[1] == first, "and the head")
    checkBinding(q, "tick")
    q:tick()
    eq(first.starts, 1, "and starts once")
    check(p.s.native == first.action, "its handle runs")
end

-- Asking again while the engine drains waits; asked once it is clear, the pending handoff finishes exactly once -------------
do
    local p, body = newPlayer()
    local head, first = mine(action(p, "Meditate")), action(p, "Workout")
    add(head); add(first)
    local q = ISTimedActionQueue.getTimedActionQueue(p)
    p.s.afterClear = {}
    eq(Actions.clearOwn(body, MODULE), false, "draining")
    eq(Actions.clearOwn(body, MODULE), false, "asking again while it drains still waits")
    p.s.native = nil
    eq(Actions.clearOwn(body, MODULE), true, "once the engine is clear the pending handoff finishes and it is done")
    eq(first.starts, 1, "the successor started exactly once")
    eq(q.secondNatureHandoff, nil, "and the hold is gone")
end

-- A native handle nobody recognises: fail closed -------------------------------------------------------------------------------
do
    local p, body = newPlayer()
    local head, first = mine(action(p, "Meditate")), action(p, "Workout")
    add(head); add(first)
    local q = ISTimedActionQueue.getTimedActionQueue(p)
    local unexpected = {}
    p.s.native = unexpected
    eq(Actions.clearOwn(body, MODULE), false, "not cleared")
    check(p.s.native == unexpected and q.queue[1] == head and not first.starts, "nothing was touched")
end

-- Hooks the queue's own instance carries (even a copy of a class method) are put back, not lost ----------------------------------
do
    local p, body = newPlayer()
    local head, first = mine(action(p, "Meditate")), action(p, "Workout")
    add(head); add(first)
    local q = ISTimedActionQueue.getTimedActionQueue(p)
    local instanceReset = ISTimedActionQueue.resetQueue
    local instanceClear = function(self) return ISTimedActionQueue.clearQueue(self) end
    local ticks = 0
    local instanceTick = function(self) ticks = ticks + 1; return ISTimedActionQueue.tick(self) end
    q.resetQueue, q.clearQueue, q.tick = instanceReset, instanceClear, instanceTick
    p.s.afterClear = {}
    eq(Actions.clearOwn(body, MODULE), false, "draining")
    checkBinding(q, "resetQueue", instanceReset)
    checkBinding(q, "clearQueue", instanceClear)
    q:tick()
    check(ticks == 0 and not first.starts, "the held tick does not run the instance's tick yet")
    p.s.native = nil
    q:tick()
    check(ticks == 1 and first.starts == 1 and q.current == first and p.s.native == first.action, "after the drain it does")
    checkBinding(q, "tick", instanceTick)
end

-- A successor that fails isValidStart is cancelled alone: stock onCompleted would reset the queue and cancel every waiter -------
do
    local p, body = newPlayer()
    local head, bugged, valid, last = mine(action(p, "Walk")), action(p, "Eat"), action(p, "Wash"), action(p, "Read")
    function bugged:isValidStart() return false end
    add(head); add(bugged); add(valid); add(last)
    local q = ISTimedActionQueue.getTimedActionQueue(p)
    eq(Actions.clearOwn(body, MODULE), true, "cleared")
    eq(bugged.cancels, 1, "the invalid successor was cancelled once")
    check(valid.cancels == nil and last.cancels == nil, "the valid waiters were not")
    check(q.queue[1] == valid and q.queue[2] == last and #q.queue == 2, "they keep their order")
    eq(valid.starts, 1, "and the first valid one began")
    eq(q.current, valid, "as the queue's current")
    -- Every successor invalid: all cancelled once, the queue ends empty.
    local p2, body2 = newPlayer()
    local h, a, b = mine(action(p2, "Walk")), action(p2, "A"), action(p2, "B")
    function a:isValidStart() return false end
    function b:isValidStart() return false end
    add(h); add(a); add(b)
    eq(Actions.clearOwn(body2, MODULE), true, "cleared")
    check(a.cancels == 1 and b.cancels == 1 and #ISTimedActionQueue.getTimedActionQueue(p2).queue == 0, "all invalid: each cancelled once, nothing left")
end

-- A head still waiting to start is dropped by the engine without stop: the cancel is ours, once ---------------------------------
do
    local p, body = newPlayer()
    local head, first = mine(action(p, "Walk")), action(p, "Workout")
    head.waiting = true
    function head:stop() self.stops = (self.stops or 0) + 1; ISBaseTimedAction.stop(self) end
    add(head); add(first)
    eq(Actions.clearOwn(body, MODULE), true, "cleared")
    eq(head.cancels, 1, "forceCancel ran once for the head that never started")
    eq(head.stops, nil, "stop did not (the engine calls interruptWaitToStart)")
    eq(first.starts, 1, "the successor began")
    eq(first.cancels, nil, "and was not cancelled")
end

-- The successor waits for the input that interrupted the queue to clear -------------------------------------------------------
do
    local p, body = newPlayer()
    local head, first, second = mine(action(p, "Walk")), action(p, "Workout"), action(p, "Drink")
    add(head); add(first); add(second)
    local q = ISTimedActionQueue.getTimedActionQueue(p)
    p.s.moving = true -- the key the player held is still down
    eq(Actions.clearOwn(body, MODULE), false, "the engine is clear but the movement key is held: wait")
    check(not first.starts and q.secondNatureHandoff ~= nil, "the successor has not started")
    q:tick(); q:tick()
    check(not first.starts and #q.queue == 2 + 1, "ticks do not start it under the held key, and the queue is whole")
    p.s.moving = false
    q:tick()
    eq(first.starts, 1, "released: it starts")
    check(q.queue[1] == first and q.queue[2] == second and not second.cancels, "and nothing was wiped")
    -- Aiming holds it too; the survivor's own forced aim does not.
    local p2, body2 = newPlayer()
    local h2, f2 = mine(action(p2, "Walk")), action(p2, "Workout")
    add(h2); add(f2)
    local q2 = ISTimedActionQueue.getTimedActionQueue(p2)
    p2.s.pressedAim = true
    eq(Actions.clearOwn(body2, MODULE), false, "aim held")
    p2.s.pressedAim = false
    q2:tick()
    eq(f2.starts, 1, "released")
end

-- nativeStop: the stock walk's failed stop keeps the next actions and hands off in order -----------------------------------------
package.preload["TimedActions/ISBaseTimedAction"] = function() return ISBaseTimedAction end
stock("client/TimedActions/WalkToTimedAction.lua")
BehaviorResult = { Failed = "Failed" }
local function failedHome()
    local p, body = newPlayer()
    function p:getVehicle() return nil end
    function p:setPath2(path) self.path = path end
    local route = { pathToLocation = function(_, x, y, z) check(x == 2 and y == 3 and z == 1, "walks to the location") end,
        update = function() return BehaviorResult.Failed end, cancel = function() p.cancelledRoute = true end }
    function p:getPathFindBehavior2() return route end
    local location = { getX = function() return 2 end, getY = function() return 3 end, getZ = function() return 1 end }
    local walk = ISWalkToTimedAction:new(p, location)
    mine(walk)
    local original = walk.stop
    function walk:stop()
        check(self.result == BehaviorResult.Failed, "the stock walk failed")
        self.secondNatureHandoffTimeout = 5000
        Actions.nativeStop(body, MODULE, self, original)
    end
    local first, second = action(p, "ForeignWorkout"), action(p, "ForeignDrink")
    add(walk); add(first); add(second)
    local q = ISTimedActionQueue.getTimedActionQueue(p)
    local expectTick = q.tick
    walk:update()
    check(p.cancelledRoute and q.secondNatureHandoff and q.tick ~= expectTick, "the stop deferred the handoff")
    check(q.queue[1] == walk and q.queue[2] == first and q.queue[3] == second and p.s.native == walk.action,
        "the walk is still the head with both foreign actions behind it")
    check(not first.starts and not second.starts and not first.cancels and not second.cancels, "none started, none cancelled")
    return p, q, walk, first, second, expectTick, body
end

do
    clock.ms = 0
    local p, q, walk, first, second = failedHome()
    clock.ms = 4999; q:tick()
    check(q.current == walk and not first.starts, "inside the timeout the head stays")
    p.s.native = nil; q:tick()
    check(first.starts == 1 and q.current == first and q.queue[2] == second and not second.starts, "the first follows once the handle is gone")
    checkBinding(q, "tick")
    p.s.native = nil; first:perform()
    check(second.starts == 1 and q.current == second, "then the second")
    p.s.native = nil; second:perform()
    check(#q.queue == 0 and not q.current, "and the queue drains")
end

do
    clock.ms = 0
    local p, q, walk, first, second, expectTick, body = failedHome()
    clock.ms = 5000; q:tick()
    check(q.tick == expectTick and not q.secondNatureHandoff and walk.secondNatureHandoffExpired, "at the timeout the hold is given up")
    check(q.queue[1] == walk and q.queue[2] == first and q.queue[3] == second and p.s.native == walk.action, "the queue is untouched")
    eq(Actions.clearOwn(body, MODULE), true, "clearing then leaves an unresolved handle alone")
    check(p.s.native == walk.action and not first.starts and not second.starts, "no successor over it")
    check(not first.cancels and not second.cancels, "nothing cancelled")
    checkBinding(q, "tick")
end

-- A wrapped stop with a stock reset: ours behind the head go, foreign waiters stay ------------------------------------------------
do
    local p, body = newPlayer()
    local head = mine(action(p, "Haul"))
    local ownWaiter, foreignWaiter = mine(action(p, "Haul2")), action(p, "PlayerEat")
    local original = head.stop
    head.stop = function(self, ...) return Actions.nativeStop(body, MODULE, self, original, ...) end
    add(head); add(ownWaiter); add(foreignWaiter)
    local q = ISTimedActionQueue.getTimedActionQueue(p)
    p:StopAllActionQueue() -- the engine stops the native head (the player moved)
    eq(ownWaiter.cancels, 1, "our unstarted waiter was cancelled")
    eq(foreignWaiter.cancels, nil, "the player's waiter was not")
    check(q.queue[1] == head and q.queue[2] == foreignWaiter and #q.queue == 2, "the foreign waiter is kept")
    q:tick()
    eq(foreignWaiter.starts, 1, "and runs next, once the stopped head is gone from the engine")
    check(q.queue[1] == foreignWaiter, "as the head")
end

S.pass("core/body/stock_actions")
