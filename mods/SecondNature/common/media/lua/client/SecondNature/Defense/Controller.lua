-- Defense's controller: one per local survivor, on the core. Two layers run from OnPlayerUpdate:
--   every frame   - the player's input and reclaim detection, and, while engaged, the gait, the path stepping, the doors
--                   behind us, close combat's frame and one slice of the plan being made
--   every picture - when the core's threat picture (Core/Safety/Threat) has a new one (at most every 0.2 s, a few zombies a
--                   frame under the work scheduler): decide whether to take over, and, once engaged, choose a tactic
-- Once engaged, Defense holds the survivor (a Core/Body/Control claim at priority "defense") until the player takes it back
-- on purpose. Not engaged, it does nothing heavy: it asks the core for the picture (only when something needs it: takeover,
-- the warnings, the ring), reads it, and at most makes a cheap estimate of the safest way (Advice), never a plan. Nothing
-- here runs at load: Feature.lua installs `Controller.install()` through Hooks.
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Access = require "SecondNature/Core/World/Access"
local Log = require "SecondNature/Core/Runtime/Log"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Body = require "SecondNature/Core/Body/Body"
local Control = require "SecondNature/Core/Body/Control"
local Presence = require "SecondNature/Core/Body/Presence"
local Threat = require "SecondNature/Core/Safety/Threat"
local Model = require "SecondNature/Core/Safety/Model"
local Rules = require "SecondNature/Core/Safety/Rules"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"
local Journal = require "SecondNature/Defense/Journal"
local Options = require "SecondNature/Defense/Options"
local Gait = require "SecondNature/Defense/Gait"
local Planner = require "SecondNature/Defense/Planner"
local Trigger = require "SecondNature/Defense/Trigger"
local Readers = require "SecondNature/Defense/Readers"
local Motor = require "SecondNature/Defense/Motor"
local Tactics = require "SecondNature/Defense/Tactics"
local Score = require "SecondNature/Defense/Score"
local Fight = require "SecondNature/Defense/Fight"
local Brain = require "SecondNature/Defense/Brain"
local Advice = require "SecondNature/Defense/Advice"
local Budget = require "SecondNature/Defense/Budget"
local Ring = require "SecondNature/Defense/Ring"

local Controller = {}

local OWNER = "defense"
Controller.AIM_RELEASE = 0.6
Controller.REPLY_HOLD = 1.5       -- s a movement key is held to take control back, for a player with no toggle key
Controller.STALE_MS = 1500        -- the threat picture this old (unpaused ms) is not acted on: the survivor holds and does what a reflex does
Controller.RELEASE_MS = 4000      -- ... and this old, Defense lets go (the picture's refresh has failed)
Controller.OPTIONS_MS = 500       -- how often the settings are read again
-- (The decision log's roster of the zombies that matter: written when it changes, at most this often, and this often
-- regardless: s. Never one line per zombie.)
Controller.ROSTER_GAP = 2
Controller.ROSTER_EVERY = 15
Controller.ROSTER_NEAREST = 5     -- the nearest of those that matter named in it
Controller.ARMED_WATCH = 0.25     -- s between looks at a weapon's parts while not engaged (and then only in a threatened moment)

local controllers = {}            -- player number (a Lua number: Body's) -> controller
Controller.all = controllers

-- A controller: its own fields, and, through its metatable, the core's per-body threat memory (`model`, `memory`,
-- `watched`, `snap` and `summary`: the last complete picture, which Threat writes and this never does). `mem` is that
-- memory itself, what the core's readers take.
function Controller.new(body)
    local player = body.character
    local mem = Threat.memory(body)
    local t = Readers.now()
    local ctl = setmetatable({
        body = body, player = player, mem = mem,
        mode = "armed", tactic = "standby", gait = "walk", reason = "watching",
        motor = Motor.new(body), opts = Options.values(),
        lastPlanT = -1e9, entriesT = -1e9, entries = {},
        moveSince = nil, aimSince = nil,
        moving = false, assist = false, advice = nil, closed = {}, badGoals = {},
        badWindows = {}, badDoors = {}, badClimbs = {}, fight = Fight.newState(), seenAt = nil, createdT = t,
    }, { __index = mem })
    Tactics.unmarkAll(player)
    return ctl
end

-- The player's number as a Lua number (the key of everything here; a Java Integer is never one).
function Controller.numOf(character)
    local body = Body.of(character)
    return body and body.num
end

local function controllerFor(player)
    local body = Body.of(player)
    local num = body and body.num
    if num == nil then return nil end
    local ctl = controllers[num]
    if not ctl or ctl.player ~= player then
        ctl = Controller.new(body)
        controllers[num] = ctl
    end
    return ctl
end
Controller.of = controllerFor

local function say(...) Journal.say(...) end

-- Per-engagement state that must never leak into the next engagement.
local function clearTransient(ctl)
    ctl.goal, ctl.moving, ctl.window, ctl.hideUnsafe = nil, false, nil, nil
    ctl.climb, ctl.tie, ctl.wall, ctl.throw, ctl.throwAt = nil, nil, nil, nil, nil
    ctl.holdGait, ctl.progress, ctl.badGoals, ctl.climbPending = nil, nil, {}, nil
    ctl.hideFailed = nil
    ctl.restHealth, ctl.lastLossT, ctl.losingHealth = nil, nil, nil
    if ctl.fight.noBandage then ctl.fight.treatRetryT, ctl.fight.noBandage = nil, nil end
    ctl.lastPlanT = -1e9
    ctl.fight.waitFor, ctl.plan, ctl.planning = nil, nil, nil
    ctl.fight.arming, ctl.fight.armUntil = nil, nil
    ctl.watch, ctl.blockedT, ctl.motor.noSteerUntil = nil, nil, nil
    ctl.fight.struck, ctl.fight.step = {}, nil
    ctl.fight.approach, ctl.fight.unreachable = nil, {}
end

function Controller.engage(ctl, player, reason)
    if ctl.mode == "engaged" then return true end
    -- (Never while the car the survivor is in is driven: that is the player's; a seat in a car at rest is not.)
    local car = player:getVehicle()
    if car and not car:isStopped() then return false end
    -- The one owner of the survivor: Defense outranks the care and the jobs (their writes are undone), never the player's
    -- own input, nor another automation mod's driving.
    local ok, holder = Control.claim(ctl.body, OWNER, "defense", reason, { clears = true })
    if not ok then
        Journal.detail("engage.refused", { reason = reason, holder = holder and holder.module, why = holder and holder.reason }, player)
        return false
    end
    ctl.mode, ctl.engageReason = "engaged", reason
    -- Whose it is: the player's own (the key, or taken while the player is there) is never given back by the safety ladder.
    -- (The same reading as the trigger's and the ladder's: Presence.away.)
    ctl.playerOwned = reason == "key pressed" or not Presence.away(ctl.body)
    clearTransient(ctl)
    ctl.fight.killsAtEngage = ctl.fight.kills or 0
    ctl.tactic = "evade"
    -- A key or aim already held when control is taken (fleeing, aiming in a fight) is not a request to give it back: only a
    -- fresh press after this moment counts.
    ctl.moveSince, ctl.aimSince = nil, nil
    ctl.needFreshMove, ctl.needFreshAim = player:pressedMovement(false), player:isAiming()
    Motor.wake(player)
    -- A survivor sitting or resting is left to it (resting is the game's own timed action, which clearing the queue would
    -- end): the plan says whether it stays put, and Tactics gets it up for any plan but rest.
    if not Readers.resting(player) then
        Motor.clearActions(ctl.body)
        Motor.standUp(player)
    end
    -- Single player fast-forward makes walking refuse to run; escape at normal speed.
    if not isClient() and getGameSpeed() > 1 then setGameSpeed(1) end
    Journal.event("engaged", { reason = reason }, player)
    return true
end

-- keepRung: the safety ladder's own give-back (it keeps its memory, a rung that gave up stays given up); any other end of an
-- engagement (the key, movement, aim, a lost claim) leaves nothing of it for the next one.
function Controller.release(ctl, player, reason, keepRung)
    if ctl.mode ~= "engaged" then return end
    Motor.stop(ctl.motor, player)
    Motor.cancelAction(ctl.motor, player)
    -- (Getting out of a car is the game's own actions, queued as they are: Tactics.carStep. Given back, they go too.)
    if ctl.leavingCar then Motor.clearActions(ctl.body) end
    ctl.leavingCar = nil
    ctl.mode = "armed"
    clearTransient(ctl)
    -- The claim goes last: it undoes the auto-walk and the gait Defense wrote.
    Control.release(ctl.body, OWNER)
    ctl.reclaimT = Readers.now()
    ctl.reason = reason
    if not keepRung and Controller.detach then Controller.detach(ctl) end
    Journal.event("released", { reason = reason }, player)
end

function Controller.toggle(ctl, player)
    if ctl.mode == "engaged" then
        Controller.release(ctl, player, "key pressed")
    else
        Controller.engage(ctl, player, "key pressed")
    end
end

-- Another holder of the survivor (the player's own input is not a claim): Defense's claim lapsed or was taken, so it is not
-- engaged any more.
local function stillHolds(ctl)
    local held = Control.owner(ctl.body)
    return held ~= nil and held.module == OWNER
end

-- Movement or aiming held long enough is an explicit request for control.
local function checkReclaim(ctl, player, t)
    local moving, aiming = player:pressedMovement(false), player:isAiming()
    -- Our own attacks can raise the aiming flag; they are not the player's input. So does a throw of its own, for as long as
    -- it is under way (the game aims for one as it begins: CombatManager.pressedAttack).
    if ctl.mode == "engaged" and (t - (ctl.fight.lastStrikeT or -1e9) < 1.5 or ctl.throw) then aiming = false end
    -- Movement and aiming are player input on keyboard and gamepad alike.
    if moving then Presence.observe(ctl.body, "step") end
    if aiming then Presence.observe(ctl.body, "aim") end
    if not moving then ctl.needFreshMove = false end
    if not aiming then ctl.needFreshAim = false end
    if moving and not ctl.needFreshMove then ctl.moveSince = ctl.moveSince or t else ctl.moveSince = nil end
    if aiming and not ctl.needFreshAim then ctl.aimSince = ctl.aimSince or t else ctl.aimSince = nil end
    if ctl.mode ~= "engaged" then return end
    -- (The key belongs to the player at the keyboard: another local player, a controller's, would have no way to take control
    -- back with both of these off, so for them they stay on at their defaults.)
    local keyboard = Body.fromInput() == ctl.body
    local hold = ctl.opts.holdRelease
    if (not hold or hold <= 0) and not keyboard then hold = Controller.REPLY_HOLD end
    if hold and hold > 0 and ctl.moveSince and t - ctl.moveSince >= hold then
        Controller.release(ctl, player, "movement held")
    elseif (ctl.opts.aimRelease or not keyboard) and ctl.aimSince and t - ctl.aimSince >= Controller.AIM_RELEASE then
        -- (What the game said as it was taken for the player's aim, so a release nobody asked for can be traced.)
        Journal.detail("release.aim", { held = t - ctl.aimSince, attackStarted = player:isAttackStarted(), shove = player:isDoShove(),
            atFloor = player:isAimAtFloor(), sinceStrike = t - (ctl.fight.lastStrikeT or -1e9), tactic = ctl.tactic,
            strikeWaiting = ctl.fight.waitFor ~= nil }, player)
        Controller.release(ctl, player, "aiming")
    end
end

-- Close a door we just passed when a pursuer is behind it but not in the doorway.
local function doorsBehind(ctl, player, t)
    local sq = player:getCurrentSquare()
    local prev = ctl.prevSq
    ctl.prevSq = sq
    if not (ctl.opts.closeDoors and prev and sq and prev ~= sq and ctl.summary) then return end
    if #ctl.summary.engaged == 0 then return end
    local door = Readers.doorBetween(prev, sq)
    if not door or not Access.open(door) then return end
    local dx, dy = door:getX() + 0.5, door:getY() + 0.5
    for _, z in ipairs(ctl.summary.engaged) do
        if Geom.dist(z.x, z.y, dx, dy) < 1.7 then return end
    end
    if Motor.closeDoor(player, door) then
        ctl.closed[#ctl.closed + 1] = { door = door, t = t }
        say("closed door behind us")
    end
end

-- Moving into something that stops us (an edge the straight line did not show, a trunk): told by the survivor getting
-- nowhere, every frame, rather than by the slower stuck test. What stopped a straight line is left to the path finder for a
-- while.
Controller.BLOCKED_SECONDS, Controller.BLOCKED_SHARE, Controller.NO_STEER_SECONDS = 0.45, 0.25, 3

local function watchBlocked(ctl, player, t)
    local m = ctl.motor
    local going = ctl.moving and m.status == "working" and player:getCurrentStateName() == "PlayerMovementState"
        and (m.mode == "steer" or player:getPath2() ~= nil)
    local x, y = player:getX(), player:getY()
    local w = ctl.watch
    if not going then ctl.watch = nil; return end
    if not w then ctl.watch = { x = x, y = y, t = t }; return end
    if t - w.t < Controller.BLOCKED_SECONDS then return end
    local went = Geom.dist(x, y, w.x, w.y)
    if went < Controller.BLOCKED_SHARE * ctl.model:playerSpeed(ctl.gait) * (t - w.t) then
        if not ctl.blockedT or t - ctl.blockedT > 1 then
            Journal.detail("blocked", { x = x, y = y, goalX = m.goal and m.goal.x, goalY = m.goal and m.goal.y, mode = m.mode }, player)
        end
        ctl.blockedT = t
        if m.mode == "steer" then m.noSteerUntil = t + Controller.NO_STEER_SECONDS end
    end
    ctl.watch = { x = x, y = y, t = t }
end

local function calibrate(ctl, player, snap, t)
    -- (The legs as the game has them now, before anything is planned or learned of a gait: Model.limpShare.)
    local injury, walkSpeed = Readers.walkInjury(player)
    ctl.model:setLimp(injury, walkSpeed, ctl.gait)
    local last = ctl.lastSample
    ctl.lastSample = { x = snap.me.x, y = snap.me.y, t = t, gait = ctl.gait, moving = ctl.moving and ctl.motor.status == "working" }
    if not (last and last.moving and ctl.lastSample.moving and last.gait == ctl.gait) then return end
    if t - (ctl.motor.requestT or t) < 1.5 then return end
    local dt = t - last.t
    if dt <= 0.05 then return end
    ctl.model:observePlayer(ctl.gait, Geom.dist(snap.me.x, snap.me.y, last.x, last.y) / dt)
end

-- The roster of the zombies that matter, in the log at the detailed level only: one change-detected line (how many are
-- coming, searching, after a noise, not after the survivor, in its sight, and how many were never read in full), with the
-- nearest few that matter, each with a short number of this session's. Never a line for a far or unaware zombie, and never one
-- for each change of each zombie (the former module wrote nine thousand of those in twenty-five minutes).
local CLASS_NAME = { [Model.SPRINTER] = "sprinter", [Model.FAST] = "fast", [Model.SHAMBLER] = "shambler", [Model.CRAWLER] = "crawler" }
local COMPASS = { "E", "SE", "S", "SW", "W", "NW", "N", "NE" }

local function logRoster(ctl, player, s, snap)
    if not Journal.on() then return end
    local R = ctl.roster or { ids = {}, next = 0, at = -1e9 }
    ctl.roster = R
    local t = snap.t or 0
    if t - R.at < Controller.ROSTER_GAP then return end
    R.at = t
    local counts, sees, near = { coming = 0, searching = 0, noise = 0, other = 0 }, 0, {}
    for _, z in ipairs(snap.zeds) do
        local a = z.activity
        if a == "attack" or a == "chase" or a == "closing" then counts.coming = counts.coming + 1
        elseif a == "search" then counts.searching = counts.searching + 1
        elseif a == "noise" then counts.noise = counts.noise + 1
        else counts.other = counts.other + 1 end
        if z.visible then sees = sees + 1 end
        if z.engaged or z.targetsMe or z.dist <= 12 then near[#near + 1] = z end
    end
    Sort.sort(near, function(a, b) return a.dist < b.dist end)
    local parts, key = {}, { counts.coming, counts.searching, counts.noise, counts.other, sees }
    for i = 1, math.min(Controller.ROSTER_NEAREST, #near) do
        local z = near[i]
        local track = z.track or z.id
        local id = R.ids[track]
        if not id then R.next = R.next + 1; id = R.next; R.ids[track] = id end
        local dir = COMPASS[Geom.sector(z.x - snap.me.x, z.y - snap.me.y, #COMPASS)]
        parts[#parts + 1] = string.format("#%d %s %.1f %s %s", id, CLASS_NAME[z.class] or "?", z.dist, dir, z.activity or "?")
        key[#key + 1] = id .. (z.activity or "?")
    end
    -- (Ids of zombies no longer read are let go, so the table does not grow all session.)
    if R.next > 200 then R.ids, R.next = {}, 0 end
    Journal.logger():change("roster", table.concat(key, ","), { known = #snap.zeds, coming = counts.coming, searching = counts.searching,
        noise = counts.noise, other = counts.other, sight = sees, far = snap.far and snap.far.count, nearest = table.concat(parts, "; ") }, player)
end

-- What the picture needs of its consumers each frame: whether Defense wants it now. Engaged it always does; armed only for
-- an automatic takeover, the warnings or the ring (none of them: nothing is asked of the core).
local function wantsPicture(ctl)
    if ctl.mode == "engaged" then return true end
    local o = ctl.opts
    return (o.autoLevel or 0) > 0 or o.assist or o.hud or o.threatRing
end

local function think(ctl, player, t, s, snap)
    ctl.opts = Options.values()
    Journal.logger():setLevel(Options.logLevel)
    -- In a refuge reached by rope or ladder, zombies on other floors are not coming (they cannot climb); one that reaches
    -- our floor some other way ends the refuge (Threat.options keeps the survivors on its floor only).
    if ctl.refuge and snap.me.z ~= ctl.refuge.z then ctl.refuge = nil end
    logRoster(ctl, player, s, snap)
    -- The tally of this session's encounters, the player's own and Defense's (Score.lua): one line as each ends.
    local biting = false
    for _, z in ipairs(s.all) do
        if z.biting and z.dist < Score.AT_HAND then biting = true; break end
    end
    local health, wounds = Readers.body(player)
    ctl.score = ctl.score or Score.new()
    if Score.note(ctl.score, t, { engaged = #s.engaged, auto = ctl.mode == "engaged", health = health, wounds = wounds, biting = biting,
        kills = ctl.fight.kills or 0 }) then
        Journal.event("score", { tally = Score.line(ctl.score) }, player)
    end
    -- Zombies the steering bends around (standing ones close by).
    local obstacles = {}
    for _, z in ipairs(s.all) do
        if not z.down and z.dist < 4 then obstacles[#obstacles + 1] = { x = z.x, y = z.y } end
    end
    ctl.motor.obstacles = obstacles
    calibrate(ctl, player, snap, t)
    ctl.activity = Presence.activity(ctl.body)
    if ctl.mode == "armed" then
        local d = Trigger.evaluate({
            level = s.level, minTtc = s.minTtc, engaged = #s.engaged, coverage = s.coverage,
            enclosure = s.enclosure,
            endurance = snap.me.endurance, activity = ctl.activity,
            sinceReclaim = ctl.reclaimT and (t - ctl.reclaimT) or nil,
        }, ctl.opts)
        ctl.assist, ctl.reason = d.assist, d.reason
        -- (Not for an absent player whose safety ladder judged every option unsafe and moved on: Defense Rung. Until it is clear.)
        local movedOn = Controller.movedOn and Controller.movedOn(ctl)
        if d.engage and not movedOn and Controller.engage(ctl, player, d.reason) then
            -- (An absent player's takeover is the safety ladder's to give back: Defense/Rung, set by its install. A ladder
            -- that does not take it leaves it nobody's to give back, so it is let go.)
            if Controller.adopt and not ctl.playerOwned and not Controller.adopt(ctl) then
                Controller.release(ctl, player, "the safety ladder did not take it")
            end
        end
        -- The safest way, for the status line: a cheap estimate from who is after the survivor, never a plan (issue 264).
        if ctl.assist and ctl.opts.hud and t - (ctl.adviceT or -1e9) > 1.0 then
            ctl.advice = Advice.estimate(snap.me, s)
            ctl.adviceT = t
        end
    end
    -- Getting into a car, or driving the one it is in, is the player's: control goes back to them. (Taken while seated in one
    -- at rest, it stays: Tactics.carStep.)
    local car = player:getVehicle()
    if ctl.mode == "engaged" and car and (ctl.outOfCar or not car:isStopped()) then
        Controller.release(ctl, player, ctl.outOfCar and "entered a vehicle" or "driving")
    end
    ctl.outOfCar = car == nil
    if ctl.mode == "engaged" then
        -- One reading per fresh picture, not per frame. Two losses within a plan's lifetime, not one hit or
        -- low health alone. Keep the signal across identical readings, never across recovery or stale evidence.
        local prior = ctl.restHealth
        if not prior or health > prior or (ctl.lastLossT and t - ctl.lastLossT > Tactics.PLAN_MAX_AGE) then
            ctl.lastLossT, ctl.losingHealth = nil, nil
        end
        if prior and health < prior then
            ctl.losingHealth, ctl.lastLossT = ctl.lastLossT ~= nil, t
        end
        ctl.restHealth = health
        local before = ctl.tactic
        Tactics.decide(ctl, player, snap, s, t)
        ctl.used = ctl.used or {}
        ctl.used[ctl.tactic] = true
        if ctl.tactic ~= before then
            Journal.detail("tactic", { from = before, to = ctl.tactic, why = ctl.planWhy or ctl.gaitReason, pursuers = #s.engaged,
                nearest = math.min(s.nearestEngaged, 999), contactIn = math.min(s.minTtc, 999) }, player)
        end
    end
end

-- The zombies near, as far off as they are this frame.
local function atHand(ctl, player)
    local out = {}
    local px, py = player:getX(), player:getY()
    for _, e in ipairs(ctl.snap and ctl.snap.zeds or {}) do
        if e.dist < 4 and not e.id:isDead() then
            out[#out + 1] = { dist = Geom.dist(e.id:getX(), e.id:getY(), px, py), down = Readers.isDown(e.id), crawling = e.crawling, climbing = e.climbing }
        end
    end
    return out
end

-- What the core's picture is asked to do for this survivor's Defense (it keeps these on the body's memory and applies them
-- to every refresh, whoever asks).
local function pictureOptions(ctl)
    local f = ctl.fight
    local proof = f.arming and f.arming.proof
    Threat.options(ctl.body, {
        arming = ctl.mode == "engaged" and (ctl.opts.swapWeapons or f.armUntil) or nil,
        proof = proof and proof.done and proof or nil,
        refuge = ctl.refuge and ctl.refuge.z or nil, fight = f,
    })
end

-- A frame's engaged work: the plan's next slice, the gait, the path, close combat.
local function engagedFrame(ctl, player, t)
    if player:getVehicle() then
        -- In a car (Tactics.carStep) a plan is still made a slice a frame, but nothing moves, runs or strikes from a seat.
        if ctl.planning then
            local choice = Tactics.planStep(ctl)
            if choice then ctl.plan = choice end
        end
        return
    end
    -- The timed actions Defense was pulling the survivor out of: asked again until the engine has let go of them.
    if ctl.cancelling and Motor.clearActions(ctl.body) then
        ctl.cancelling = nil
        ctl.motor.action = nil
    end
    -- A plan being made goes on a slice a frame, and takes over when it is done; the weapon search has what the frame's one
    -- allowance (Budget) has left.
    if ctl.planning then
        local choice = Log.guardSteady("defense.plan", Tactics.planStep, ctl)
        if choice then
            ctl.plan = choice
            Tactics.noteRest(ctl)
        end
    end
    local left = Budget.spare()
    if left > Budget.MIN_MS / 2 then Log.guardSteady("defense.arm", Fight.armStep, ctl, t, left) end
    local gait = ctl.moving and ctl.gait or ctl.holdGait or "walk"
    if gait == "sprint" and ctl.tactic == "evade" and ctl.routeGoal then
        local endurance, allowed = Readers.sprintStatus(player)
        if not allowed or endurance <= Rules.sprintLimit(ctl.opts.minSprintEndurance) then
            gait = ctl.snap and ctl.snap.me.canRun == false and "walk" or "run"
            ctl.gait, ctl.routeGait = gait, gait
        end
    end
    -- A running vault can trip the survivor; walk over fences unless a zombie is so close that the slower vault is the
    -- bigger risk.
    if (gait == "run" or gait == "sprint") and ctl.snap and Gait.vaultRisk(ctl.snap.me, gait) > 0
        and (ctl.summary and ctl.summary.minTtc or 1e9) > 2.5 and Motor.fenceAhead(player) then
        gait = "walk"
    end
    -- Sprinting into a tree square always trips the survivor; jog through trees. So does sprinting into a zombie.
    if gait == "sprint" and (Motor.treeAhead(player) or Gait.clear(gait, atHand(ctl, player)) ~= gait) then gait = "run" end
    Motor.applyGait(ctl.body, gait)
    if ctl.moving then
        local status = Motor.update(ctl.motor, player)
        if status ~= "working" then ctl.moving = false end
    end
    watchBlocked(ctl, player, t)
    doorsBehind(ctl, player, t)
    Fight.frame(ctl, player, t)
end

function Controller.step(ctl, player)
    local t = Readers.now()
    -- How long a frame takes here (smoothed): what a plan in the making may take of one is a share of it (Budget.slice).
    local stamp = Budget.now()
    if ctl.frameStamp then ctl.frameMs = (ctl.frameMs or Budget.FRAME_MS) * 0.8 + math.min(200, stamp - ctl.frameStamp) * 0.2 end
    ctl.frameStamp = stamp
    -- One allowance for everything Defense does this frame (the plan's slice, the weapon search, the chores, the readers).
    Budget.begin(ctl.frameMs, ctl.planning and ctl.planning.urgent)
    local body = ctl.body
    -- The settings, read again twice a second (what wants the picture follows them, so a switch turned back on takes effect).
    if t - (ctl.optsT or -1e9) >= Controller.OPTIONS_MS / 1000 then
        ctl.optsT = t
        ctl.opts = Options.values()
    end
    Presence.sample(body)
    checkReclaim(ctl, player, t)
    -- Defense's claim lapsed (a holder that stopped renewing for a minute) or another automation took the survivor.
    if ctl.mode == "engaged" then
        if stillHolds(ctl) then Control.renew(body, OWNER) else Controller.release(ctl, player, "control was taken") end
    end
    -- A takeover the safety ladder holds is given back when it is over, whether or not Autopilot's work is ticking the ladder.
    if ctl.mode == "engaged" and Controller.settle then Controller.settle(ctl, player) end
    -- A broken weapon's parts are noted as they fall, whoever has the controls, and their marks kept true: not while nothing
    -- threatens (a look at the ground round the survivor is not free), and no oftener than a few times a second.
    local threatened = ctl.mode == "engaged" or (ctl.summary and ctl.summary.level >= Threat.AWARE)
    if threatened and t - (ctl.watchT or -1e9) >= Controller.ARMED_WATCH then
        ctl.watchT = t
        Log.guardSteady("defense.parts", Tactics.watchParts, ctl, player, t)
    end
    if ctl.salvage and #ctl.salvage.parts > 0 and t - (ctl.pruneT or -1e9) >= 1 then
        ctl.pruneT = t
        Log.guardSteady("defense.marks", Tactics.prune, ctl)
    end
    -- The picture: the core makes it, bounded, when asked and at most every 0.2 s; a new one is thought about once.
    if wantsPicture(ctl) then
        pictureOptions(ctl)
        local summary, snap = Threat.picture(body)
        if snap and snap ~= ctl.lastSnap then
            ctl.lastSnap, ctl.pictureAt = snap, Clock.now()
            Log.guardSteady("defense.think", think, ctl, player, t, summary, snap)
        end
        -- A picture that has stopped coming (its refresh keeps failing) is not acted on: the plan on it is dropped and the
        -- survivor holds; far too old, Defense lets go rather than steer by it. (Measured in the unpaused clock.)
        if ctl.mode == "engaged" and ctl.pictureAt then
            local age = Clock.now() - ctl.pictureAt
            if age > Controller.RELEASE_MS then
                Controller.release(ctl, player, "the threat picture is stale")
            elseif age > Controller.STALE_MS then
                if ctl.plan or ctl.moving then Journal.detail("picture.stale", { ageMs = age }, player) end
                ctl.plan, ctl.planning, ctl.moving = nil, nil, false
                Motor.stop(ctl.motor, player)
                ctl.tactic = "standby"
            end
        end
    end
    if ctl.mode == "engaged" then
        Log.guardSteady("defense.frame", engagedFrame, ctl, player, t)
    end
    Log.guardSteady("defense.ring", Ring.refresh, ctl, player)
end

-- Events ------------------------------------------------------------------------------------------------------------

local function onPlayerUpdate(player)
    if not player:isLocalPlayer() or player:isDead() then return end
    local ctl = controllerFor(player)
    if ctl then
        ctl.fight.kills = require("SecondNature/Defense/KillHistory").session(player)
        Controller.step(ctl, player)
    end
end

local function onKey() Presence.input("key") end

function Controller.toggleBody(body)
    local player = body and body.character
    if player and not player:isDead() then
        local ctl = controllerFor(player)
        if ctl then Controller.toggle(ctl, player) end
    end
end

local pointerAt = 0
local function onPointer()
    local now = Clock.wallMs()
    if now - pointerAt < 100 then return end
    pointerAt = now
    Presence.input("pointer")
end

local function onSwing(character)
    if not (instanceof(character, "IsoPlayer") and character:isLocalPlayer()) then return end
    local ctl = controllers[Controller.numOf(character)]
    if not ctl then return end
    -- Defense's own swings are not the player fighting.
    local now = Readers.now()
    if now - (ctl.fight.lastStrikeT or -1e9) > 0.5 then Presence.observe(ctl.body, "attack") end
end

-- A throw of Defense's own goes where it aims (Tactics.throwStep): the game takes the square aimed at from the mouse as a
-- throw begins, and throws at whatever square is set when the thing leaves the hand, right after this event
-- (CombatManager.attackCollisionCheck, IsoGameCharacter.Throw).
local function onSwingHitPoint(character, weapon)
    if not (instanceof(character, "IsoPlayer") and character:isLocalPlayer()) then return end
    local ctl = controllers[Controller.numOf(character)]
    local at = ctl and ctl.throwAt
    if at and weapon == at.item then
        local sq = getCell():getGridSquare(at.x, at.y, at.z)
        if sq then character:setAttackTargetSquare(sq) end
    end
end

local function onHitZombie(zombie, wielder)
    if not (wielder and instanceof(wielder, "IsoPlayer") and wielder:isLocalPlayer()) then return end
    local ctl = controllers[Controller.numOf(wielder)]
    if ctl then Fight.onZombieHit(ctl, zombie) end
end

local function onZombieDead(zombie)
    for _, ctl in pairs(controllers) do Fight.onZombieDead(ctl, zombie) end
end

local function onPlayerDeath(player)
    if not player:isLocalPlayer() then return end
    local num = Controller.numOf(player)
    local ctl = controllers[num]
    if ctl and ctl.mode == "engaged" then Control.release(ctl.body, OWNER) end
    Tactics.unmarkAll(player)
    controllers[num] = nil
    local body = Body.of(player)
    if body then Threat.forget(body) end
    Ring.remove(num)
end

-- Every handler goes through Hooks under the module "defense": a switched-off Defense has none. The per-frame ones never rest
-- (a bad frame must not silence them for a minute).
function Controller.install()
    local quiet = { rest = false }
    -- Close combat's choosing stops refining when the frame's allowance is spent.
    Brain.deadline = Budget.capOver
    Hooks.on(OWNER, "OnPlayerUpdate", onPlayerUpdate, "update", quiet)
    Hooks.on(OWNER, "OnKeyPressed", onKey, "key", quiet)
    Hooks.on(OWNER, "OnMouseDown", function() Presence.input("click") end, "mouse.down", quiet)
    Hooks.on(OWNER, "OnRightMouseDown", function() Presence.input("click") end, "mouse.right", quiet)
    Hooks.on(OWNER, "OnMouseMove", onPointer, "mouse.move", quiet)
    Hooks.on(OWNER, "OnWeaponSwing", onSwing, "swing", quiet)
    Hooks.on(OWNER, "OnWeaponSwingHitPoint", onSwingHitPoint, "swing.hit", quiet)
    Hooks.on(OWNER, "OnHitZombie", onHitZombie, "hit", quiet)
    Hooks.on(OWNER, "OnZombieDead", onZombieDead, "dead", quiet)
    Hooks.on(OWNER, "OnPlayerDeath", onPlayerDeath, "death")
end

-- The status the lab and the dev tools read (the former `status`): what the Control service does not hold.
function Controller.status(ctl)
    local s = ctl and ctl.summary
    if not ctl then return { mode = "none" } end
    return {
        mode = ctl.mode, tactic = ctl.tactic, gait = ctl.moving and ctl.gait or "stop",
        level = s and Threat.LEVEL_NAME[s.level], engaged = s and #s.engaged or 0,
        reason = ctl.reason, activity = ctl.activity, kills = ctl.fight.kills or 0,
        used = ctl.used,   -- every tactic used since the controller was created
        speedCheck = ctl.fight.speedCheck, -- the last check of the engine's combat speed against Rules
    }
end

return Controller
