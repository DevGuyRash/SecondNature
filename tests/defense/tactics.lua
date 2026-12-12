-- Tactics against the real Body, Control, Actions and the game's queue (ported in the Body doubles): the survivor is pulled
-- out of its own timed action when contact is near (the first review found `Motor.clearActions` given the player where it
-- takes a body, so nothing was cancelled), a vault lets the gait go, and a plan that no longer holds is not carried out.
-- Expected values come from the contract: contact within the margin (Tactics.PACK_MARGIN, 6 s) ends the chore; a gait
-- released is run and sprint off; a seat is never taken with a pursuer known.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/body/double.lua")) or assert(loadfile("tests/core/body/double.lua"))()
local eq, check = S.eq, S.check
S.game()
local clock = S.clock(1000)
local Base = D.stockQueue()
D.vector2()
IsoDirections = { N = 1, S = 2, E = 3, W = 4 }
package.preload["ISUI/ISUIElement"] = function() return true end

local Body = S.fresh "SecondNature/Core/Body/Body"
local Control = S.fresh "SecondNature/Core/Body/Control"
local Actions = S.fresh "SecondNature/Core/Body/Actions"
local Model = S.fresh "SecondNature/Core/Safety/Model"
local Motor = S.fresh "SecondNature/Defense/Motor"
local Fight = S.fresh "SecondNature/Defense/Fight"
local Tactics = S.fresh "SecondNature/Defense/Tactics"

local function survivor()
    local p = D.player()
    p.s.x, p.s.y = 0.5, 0.5
    function p:getX() return self.s.x end
    function p:getY() return self.s.y end
    function p:getZ() return 0 end
    function p:getCurrentStateName() return "IdleState" end
    function p:isSprinting() return self.s.forceSprint == true end
    function p:getInventoryWeight() return 0 end
    function p:getMaxWeight() return 10 end
    return p
end

local function controller(player)
    local body = Body.of(player)
    Control.claim(body, "defense", "defense", "test", { clears = true })
    return { body = body, motor = Motor.new(body), fight = Fight.newState(), opts = {}, tactic = "organize", model = Model.new(),
        badGoals = {} }, body
end

local function scene(ttc)
    local zed = { x = 3.5, y = 0.5, z = 0, dist = 3, ttc = ttc, engaged = true, activity = "chase", targetsMe = true }
    return { me = { x = 0.5, y = 0.5, z = 0 }, zeds = { zed } },
        { engaged = { zed }, all = { zed }, population = { zed }, idle = {}, minTtc = ttc, nearest = 3, nearestEngaged = 3, level = 3,
            enclosure = 0, coverage = 0 }
end

-- The chores and the planner are out of this: what is under test is the cancel.
local idle = function() return false end
Fight.treat, Fight.arm, Tactics.dropBroken = idle, idle, idle
Tactics.choose = function() return nil end
Tactics.sliced = function() return false end

-- A timed action under way and contact imminent -----------------------------------------------------------------------------
do
    local player = survivor()
    local ctl, body = controller(player)
    local action = Base.new(player)
    action.Type = "ISInventoryTransferAction"
    eq(Actions.queue(body, "defense", action, "organize"), action, "queued as Defense's own")
    ctl.motor.action = { action = action, label = "organize" }
    local snap, s = scene(0.1)
    Tactics.decide(ctl, player, snap, s, 1)
    eq(#ISTimedActionQueue.getTimedActionQueue(player).queue, 0, "contact 0.1 s away: the survivor is out of the chore")
    eq(ctl.motor.action, nil, "and it is no longer tracked")
    eq(ctl.cancelling, nil, "the clear is done")
end

-- A clear the engine has not finished stays tracked, and is asked again --------------------------------------------------------
do
    local player = survivor()
    local ctl, body = controller(player)
    local action = Base.new(player)
    action.Type = "ISInventoryTransferAction"
    Actions.queue(body, "defense", action, "organize")
    ctl.motor.action = { action = action, label = "organize" }
    local clears = 0
    local real = Motor.clearActions
    Motor.clearActions = function(b) clears = clears + 1; return clears >= 2 and real(b) end
    local snap, s = scene(0.1)
    Tactics.decide(ctl, player, snap, s, 1)
    eq(ctl.cancelling, true, "the engine still drains: the cancel is pending")
    check(ctl.motor.action ~= nil, "the action stays tracked until the cancel is done")
    Motor.clearActions = real
end

-- Over a fence at a walk: the gait Defense wrote is let go ---------------------------------------------------------------------
do
    local player = survivor()
    local ctl, body = controller(player)
    Control.gait(body, "defense", "run")
    eq(player.s.forceRun, true, "running")
    local hops = {}
    function player:hopFence(dir, test) hops[#hops + 1] = test; return true end
    local snap, s = scene(2)
    Tactics.unstick(ctl, player, snap, s, 1)
    eq(player.s.forceRun, false, "the gait is let go before the vault: only running vaults can trip")
    eq(hops[#hops], false, "and the vault is made")
end

-- With the best way blocked, equally good alternatives retain cardinal order -------------------------------------------
do
    local Readers = require "SecondNature/Defense/Readers"
    local world, lineClear, goTo, step = Readers.world, Motor.lineClear, Motor.goTo, Fight.step
    Motor.lineClear = function() return true end
    Motor.goTo, Fight.step = idle, idle
    local function detour(zx, zy)
        local player = survivor()
        local ctl = controller(player)
        local snap, s = scene(3)
        snap.zeds[1].x, snap.zeds[1].y = zx, zy
        function player:hopFence() return false end
        function player:canClimbOverWall() return false end
        -- Only the two perpendicular neighbours are open.
        local function walkable(_, x, y)
            if zx == 0.5 then return y == 0.5 end
            return x == 0.5
        end
        Readers.world = function() return { walkable = walkable } end
        ctl.plan = { kind = "go", x = 8, y = 9, z = 0, gait = "walk", why = "ordinary", madeT = 3 }
        ctl.goal, ctl.lastPlanT, ctl.moving, ctl.motor.status = ctl.plan, 3, true, "working"
        ctl.progress = { x = 0.5, y = 0.5, t = 1 }
        Tactics.decide(ctl, player, snap, s, 3)
        eq(ctl.goal.why, "unsticking", "the stalled plan was replaced")
        return ctl.goal
    end
    eq(detour(3.5, 0.5).y, -1.5, "north before south when west is blocked")
    eq(detour(0.5, 3.5).x, 2.5, "east before west when north is blocked")
    Readers.world, Motor.lineClear, Motor.goTo, Fight.step = world, lineClear, goTo, step
end

-- A seat is not taken with a pursuer known: a rest plan is dropped before it is carried out ---------------------------------------
do
    local player = survivor()
    local ctl = controller(player)
    ctl.opts = { rest = true }
    ctl.plan = { kind = "rest", why = "recover endurance", madeT = 1 }
    ctl.tactic = "standby"
    local sat = false
    Motor.sit = function() sat = true end
    local snap, s = scene(0.5)
    snap.me.sitting, snap.me.resting = true, false
    Tactics.decide(ctl, player, snap, s, 2)
    eq(sat, false, "the survivor is not sat down with contact half a second away")
    eq(ctl.plan == nil or ctl.plan.kind ~= "rest", true, "the old rest plan is gone")
end

-- (In the game's interpreter an error inside a coroutine leaves `resume` itself: the rate limit is tested there by the flag below.)
-- A plan that keeps failing is logged once, not every 0.6 s, and is left alone for a while after a few in a row ------------------------
do
    local Log = require "SecondNature/Core/Runtime/Log"
    local Journal = require "SecondNature/Defense/Journal"
    local player = survivor()
    local ctl = controller(player)
    local warned = 0
    local logger = Journal.logger()
    local warn = logger.warn
    logger.warn = function(...) warned = warned + 1; return warn(...) end
    local count = 0
    for _ = 1, 30 do
        if loadTest then
            -- The game's interpreter: the failure never returns from resume; the next step finds the flag.
            ctl.planning = { resuming = true, ms = 0, most = 0, slices = 0, t0 = 0, budget = 0 }
        else
            ctl.planning = { co = coroutine.create(function() error("a nil index in a rare option", 0) end), ms = 0, most = 0, slices = 0, t0 = 0,
                budget = 0 }
        end
        Tactics.planStep(ctl)
        count = count + 1
    end
    logger.warn = warn
    eq(warned, 0, "no synchronous warning line of its own for each failure")
    local lines = Log.module("defense"):recent(100, "defense.plan")
    check(#lines >= 1 and #lines <= 3, "logged once, then now and then: " .. #lines .. " lines for 30 failures")
    check(ctl.planBackoff ~= nil, "left alone for a while after three in a row")
    ctl.snap = nil
    local zed = { x = 3.5, y = 0.5, z = 0, dist = 3, ttc = 5, engaged = true }
    local snap = { me = { x = 0.5, y = 0.5, z = 0 }, zeds = { zed } }
    Tactics.choose = function() end    -- (the stub above is for decide; the real one is asked for now)
end

-- While a plan is made and there is none: the way away is walked while contact is a few seconds off, run within three, and not
-- begun at all with contact far (a run makes noise: it drew every zombie in earshot in the first real-game trial) ---------------------
do
    Motor.lineClear = function() return true end
    Fight.step, Fight.opportunity = idle, idle
    local function provisional(ttc)
        local player = survivor()
        local ctl = controller(player)
        ctl.tactic, ctl.opts = "standby", {}
        ctl.planning = { co = coroutine.create(function() end), ms = 0, most = 0, slices = 0, t0 = 0, budget = 0 }
        local snap, s = scene(ttc)
        Tactics.decide(ctl, player, snap, s, 5)
        return ctl.plan
    end
    eq(provisional(18), nil, "contact 18 s away: no run while the plan is made")
    local walking = provisional(5)
    check(walking and walking.kind == "go" and walking.gait == "walk", "contact 5 s away: away at a walk")
    local running = provisional(2)
    check(running and running.kind == "go" and running.gait == "run" and running.provisional, "contact 2 s away: away at a run")
    check(running.x < 0.5, "away from the pursuer to the east: x=" .. tostring(running.x))
end

S.pass("defense/tactics")
