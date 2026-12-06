-- Flow (one request carried out as a series of stock actions) over the game's queue, as ported in
-- tests/core/body/double.lua. What a player meets: the step waits for their own queued actions and their movement,
-- gives up after its patience, stops when they take over, leaves what they queued where it was when it is cancelled,
-- and lets a follow-up of the game's own run on after the work stopped. Expected values come from the game's queue and
-- the contract of Flow (the step order the former suite checked end to end through the pouring and drinking flows).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/body/double.lua")) or assert(loadfile("tests/core/body/double.lua"))()
local eq, check = S.eq, S.check

package.preload["TimedActions/ISTimedActionQueue"] = function() return true end
package.preload["SecondNature/Core/Items/Watch"] = function() return {} end
package.preload["SecondNature/Logistics/Feedback"] = function() return { show = function() end } end
S.game()
local clock = S.clock(1000)
local Base = D.stockQueue()
HaloTextHelper = nil
local Clock = S.fresh "SecondNature/Core/Runtime/Clock"
S.fresh "SecondNature/Core/Runtime/Hooks"
S.fresh "SecondNature/Core/Body/Presence"
local Body = S.fresh "SecondNature/Core/Body/Body"
local Actions = S.fresh "SecondNature/Core/Body/Actions"
local Flow = S.fresh "SecondNature/Logistics/Flow"

local player = D.player({ num = 0 })
local body = Body.of(player)
local timed = ISTimedActionQueue.getTimedActionQueue(player)

-- A stock action: the base one, with the checks a flow hooks (isValid, waitToStart) and a result the test can see.
local function stock(kind)
    local a = Base.new(player)
    a.Type = kind or "ISThing"
    function a:isValid() return true end
    function a:waitToStart() return false end
    return a
end
local function reset()
    ISTimedActionQueue.resetQueue(timed)
    player.s.native = nil
    for key in pairs(player.s.flags or {}) do player.s[key] = false end
    player.s.moving = false
end
-- One game frame: the clock, then the flow.
local function frame(flow, ms)
    clock.ms = clock.ms + (ms or 100)
    Clock.tick()
    -- The game's queue ticks every frame; the double has a tick only while a stopped head is being handed over.
    if timed.tick then timed:tick() end
    flow:tick()
end

-- A flow whose one step queues one action, then ends.
local function simple(opts)
    opts = opts or {}
    local Thing = Flow.class()
    local flow = Flow.begin(Thing, player, nil, { action = "test", total = 1 })
    local queued = {}
    flow.count = 0
    function Thing:next()
        if self.did then return self:finish("finished") end
        self.did = true
        self:act({ op = "thing", keepAfter = opts.keepAfter, lasting = opts.lasting, allow = opts.allow, begin = function()
            for index, kind in ipairs(opts.kinds or { "ISThing" }) do
                queued[index] = stock(kind)
                ISTimedActionQueue.add(queued[index])
            end
        end }, function() self.count = 1 end)
    end
    return flow, queued
end

-- the step runs and ends -----------------------------------------------------------------------------------------------
do
    reset()
    local flow, queued = simple()
    frame(flow)
    eq(#timed.queue, 1, "the action is queued")
    eq(timed.queue[1].secondNatureOwner.module, "logistics", "and is the module's")
    eq(Actions.busy(body, "logistics"), true, "so Actions says the module is busy")
    frame(flow)
    queued[1]:perform()
    frame(flow)
    frame(flow)
    eq(flow.state, "finished", "performed, the request is finished")
    eq(flow.count, 1, "its done callback ran")
    eq(Actions.busy(body, "logistics"), false, "nothing of the module is left queued")
end

-- the player's own queue goes first -------------------------------------------------------------------------------------
do
    reset()
    local theirs = stock("ISPlayerThing")
    ISTimedActionQueue.add(theirs)
    local flow = simple()
    for _ = 1, 5 do frame(flow, 1000) end
    eq(#timed.queue, 1, "nothing is queued behind the player's own action")
    eq(flow:isBusy(), true, "the request waits")
    for _ = 1, 130 do frame(flow, 250) end
    eq(flow.state, "cancelled", "after its patience it gives up")
    eq(flow.reason, "You were busy with something else", "and says why")
    eq(timed.queue[1], theirs, "the player's action is untouched")
    reset()
    -- Their movement holds it too.
    local walking = simple()
    player.s.moving = true
    for _ = 1, 5 do frame(walking, 1000) end
    eq(#timed.queue, 0, "while they steer nothing is queued")
    player.s.moving = false
    frame(walking)
    eq(#timed.queue, 1, "once they stop the step runs")
    reset()
end

-- the player takes over -----------------------------------------------------------------------------------------------------
do
    reset()
    local flow = simple()
    player.s.isAiming = true
    frame(flow)
    eq(flow.state, "cancelled", "aiming ends it before it starts")
    eq(flow.reason, "You aimed", "in the words the player is told")
    eq(#timed.queue, 0, "with nothing queued")
    player.s.isAiming = false
    reset()
    local started, queued = simple()
    frame(started)
    player.s.isAiming = true
    frame(started)
    frame(started)
    eq(started.state, "running", "while the aim is held the engine's stopped head is not handed on")
    player.s.isAiming = false
    for _ = 1, 4 do frame(started) end
    eq(started.state, "cancelled", "aiming while it runs ends it once they let go")
    eq(started.reason, "You aimed", "saying why")
    reset()
end

-- cancelling keeps what the player queued --------------------------------------------------------------------------------------
do
    reset()
    local flow, queued = simple()
    frame(flow)
    local theirs = stock("ISPlayerThing")
    ISTimedActionQueue.add(theirs)
    check(flow.run:foreign(), "the run sees the player's action behind its own")
    flow:cancel(false, "Cancelled")
    for _ = 1, 6 do frame(flow) end
    eq(flow.state, "cancelled", "the request is cancelled")
    eq(Actions.busy(body, "logistics"), false, "nothing of ours is left in the queue")
    local found = false
    for _, entry in ipairs(timed.queue) do if entry == theirs then found = true end end
    check(found, "the player's action is still queued")
    eq(theirs.cancelled, nil, "and was not cancelled")
    reset()
end

-- follow-ups of the game's own go on after the work stops -------------------------------------------------------------------------
do
    reset()
    local flow, queued = simple({ keepAfter = true, kinds = { "ISWork", "ISFollowUp" } })
    frame(flow)
    eq(#timed.queue, 2, "the work and its follow-up are queued")
    eq(timed.queue[2].secondNatureOwner.module, "logistics.keep", "the follow-up is kept apart from the work")
    flow:cancel(false, "Cancelled")
    for _ = 1, 6 do frame(flow) end
    local kept = false
    for _, entry in ipairs(timed.queue) do if entry == queued[2] then kept = true end end
    check(kept, "stopping the work leaves the follow-up queued")
    eq(queued[2].cancelled, nil, "and not cancelled")
    reset()
end

-- allow() is asked at the last moment, and a refusal ends the step --------------------------------------------------------------------
do
    reset()
    local asked = {}
    local flow, queued = simple({ allow = function(phase) asked[#asked + 1] = phase; return phase ~= "start", "The stand changed" end })
    frame(flow)
    check(queued[1]:waitToStart() == true, "a refusal at the start keeps the engine from running it")
    eq(asked[1], "start", "the start phase is what was asked")
    for _ = 1, 6 do frame(flow) end
    eq(flow:isBusy(), false, "the request ended")
    eq(flow.state, "cancelled", "cancelled")
    reset()
end

-- the survivor: held at the jobs priority while it runs, refused while a higher claim or another mod has it ------------------------
do
    reset()
    local Control = S.fresh "SecondNature/Core/Body/Control"
    Control.release(body, "logistics")   -- (the requests above were put down by resetting the queue, not by ending)
    local flow = simple()
    frame(flow)
    local held = Control.owner(body)
    check(held and held.module == "logistics" and held.priority == Control.PRIORITY.jobs, "a running request holds the survivor at the jobs priority")
    for _ = 1, 8 do frame(flow) end
    -- (the step queued its action and waits for it: put the request down)
    flow:cancel(true, "stop")
    for _ = 1, 40 do frame(flow) end
    eq(flow:isBusy(), false, "the request ended: " .. tostring(flow.state))
    eq(Control.owner(body), nil, "and lets go when it ends")
    reset()
    -- A higher claim: it never starts.
    check(Control.claim(body, "defense", "defense", "a fight"), "defense holds the survivor")
    flow = simple()
    frame(flow)
    eq(flow.state, "cancelled", "a request does not start while a higher claim holds the survivor")
    check(tostring(flow.reason):find("a fight", 1, true), "and says who has it")
    eq(#timed.queue, 0, "nothing was queued")
    Control.release(body, "defense")
    reset()
    -- Another mod drives the survivor while it runs: it stops, whole.
    flow = simple()
    frame(flow)
    AutoAll = { tasks = { [0] = { kind = "exercise" } }, isRunning = function() return true end }
    frame(flow)
    check(flow.state == "cancelling" or flow.state == "cancelled", "a request stops when another mod takes the survivor")
    check(tostring(flow.stopping or flow.reason):find("Auto All", 1, true), "naming it")
    AutoAll = nil
    for _ = 1, 8 do frame(flow) end
    reset()
end

S.pass("logistics/flow")
