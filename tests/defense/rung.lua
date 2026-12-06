-- Defense's rung of the core safety ladder (Defense/Rung.lua) with the real ladder, Control, and Defense's controller, against
-- a survivor double. Autopilot's rungs are stood in for by two plain ones at their documented orders (pause 100, log off 400:
-- the ladder's own contract, tests/core/safety/ladder.lua; Autopilot's side is tests/autopilot/shelter.lua and module_contract.lua).
-- Expected values come from the contracts, worked by hand: the ladder's order (100 pause, 200 fight, 300 hide, 400 log off),
-- Control's priorities (input 400 > defense 300 > care 200 > jobs 100: a lower claim is refused while a higher one is held and
-- is admitted again when it is released), and the plan the real planner makes of a ring of sixteen sprinters 7 tiles round the
-- survivor (nothing is safe at the worst: a way is bitten at 1.2 s) against one shambler six tiles off (a fight, safe).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/body/double.lua")) or assert(loadfile("tests/core/body/double.lua"))()
local SD = (loadTest and loadTest("core/safety/double.lua")) or assert(loadfile("tests/core/safety/double.lua"))()
local T = (loadTest and loadTest("defense/helper.lua")) or assert(loadfile("tests/defense/helper.lua"))()
local eq, check = S.eq, S.check

local clock = S.clock(1000)
D.vector2()
isClient = function() return false end
getGameSpeed = function() return 1 end
setGameSpeed = function() end
package.preload["ISUI/ISUIElement"] = function() return true end
ISUIElement = ISUIElement or { derive = function(self, name) return setmetatable({ Type = name }, { __index = self }) end }

S.fresh "SecondNature/Core/Runtime/Log"
local Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
local Body = S.fresh "SecondNature/Core/Body/Body"
local Control = S.fresh "SecondNature/Core/Body/Control"
local Presence = S.fresh "SecondNature/Core/Body/Presence"
local Threat = S.fresh "SecondNature/Core/Safety/Threat"
S.fresh "SecondNature/Core/Safety/Danger"
local Ladder = S.fresh "SecondNature/Core/Safety/Ladder"
local Model = S.fresh "SecondNature/Core/Safety/Model"
local Assess = S.fresh "SecondNature/Core/Safety/Assess"
local Options = S.fresh "SecondNature/Defense/Options"
local Readers = S.fresh "SecondNature/Defense/Readers"
local Tactics = S.fresh "SecondNature/Defense/Tactics"
local Fight = S.fresh "SecondNature/Defense/Fight"
local Ring = S.fresh "SecondNature/Defense/Ring"
local Combat = S.fresh "SecondNature/Defense/Combat"
local Planner = S.fresh "SecondNature/Defense/Planner"
local Controller = S.fresh "SecondNature/Defense/Controller"
local Rung = S.fresh "SecondNature/Defense/Rung"
require("SecondNature/Defense/Feature")
Presence.config.afkMs = Options.afkMs
local realActivity = Presence.activity

package.loaded["SecondNature/Core/UI/Banner"] = { show = function() end, hide = function() end }

local stats = SD.stats(0, 0, 0)
local function survivor()
    local p = D.player()
    p.s.x, p.s.y = 0.5, 0.5
    function p:getX() return self.s.x end
    function p:getY() return self.s.y end
    function p:getZ() return 0 end
    function p:isAttackStarted() return false end
    function p:isDoShove() return false end
    function p:isAimAtFloor() return false end
    function p:isDead() return false end
    function p:getCurrentStateName() return "IdleState" end
    function p:setVariable() end
    function p:forceAwake() end
    function p:isSitOnGround() return false end
    function p:isSittingOnFurniture() return false end
    function p:getPath2() return nil end
    function p:isOnFire() return self.s.fire == true end
    function p:getStats() return stats end
    return p
end

local picture
Threat.picture = function() return picture and picture.summary, picture and picture.snap end
Threat.options = function() end
Tactics.choose, Tactics.decide, Tactics.planStep, Tactics.watchParts = function() end, function() end, function() end, function() end
Fight.armStep, Fight.frame = function() end, function() end
Presence.sample = function() end
Ring.refresh = function() end
Readers.resting = function() return false end
Readers.walkInjury = function() return 0, nil end
Readers.body = function() return 1, 0 end

-- Autopilot's rungs as the ladder knows them: a pause that keeps still while zombies are only in view, and a log-off.
local calls
local function standIn()
    Ladder.rung({ id = "test.pause", owner = "test", order = 100, applies = function(r) return r.level == "wary" end,
        act = function() calls[#calls + 1] = "pause" return "keep" end })
    Ladder.rung({ id = "test.logoff", owner = "test", order = 400, applies = function(r) return r.level == "engaged" end,
        act = function() calls[#calls + 1] = "logoff" return true end })
end

-- The plan the real planner makes of these zombies (the survivor at 0.5, 0.5 with an axe, fighting allowed).
local me = { x = 0.5, y = 0.5, z = 0, fx = 1, fy = 0, endurance = 1 }
local axe = { range = 1.2, minRange = 0.61, swing = 0.95, damage = 0.35, hits = 2, angle = 0.72, endurance = 0.01, weaponType = "2handed" }
local function planFor(zeds)
    for _, z in ipairs(zeds) do z.dist = math.sqrt((z.x - me.x) ^ 2 + (z.y - me.y) ^ 2) end
    local summary = Assess.assess({ t = 0, me = me, zeds = zeds }, Model.new(), Assess.newMemory())
    return Planner.decide({ view = { me = me, summary = summary, prof = axe, level = Combat.WINNABLE, walk = 1.9, run = 3.7, sprint = 4.6 },
        world = T.world(), interval = 0.8, sprint = true })
end
local function pursuer(id, x, y, class) return T.zed(id, x, y, class, { targetsMe = true, seen = 1 }) end
local horde = {}
for i = 1, 16 do
    local a = i * math.pi / 8
    horde[i] = pursuer(i, 0.5 + 7 * math.cos(a), 0.5 + 7 * math.sin(a), Model.SPRINTER)
end
local hordePlan = planFor(horde)
local lonePlan = planFor({ pursuer(1, 6.5, 0.5, Model.SHAMBLER) })
eq(hordePlan.safe, false, "the planner finds nothing safe against sixteen sprinters round the survivor")
eq(lonePlan.safe, true, "and a fight against one shambler safe")

local function scene()
    local p = survivor()
    local ctl = Controller.of(p)
    local body = ctl.body
    Presence.pin(body, true)   -- away
    Options.resetOverrides()
    ctl.opts = Options.values()
    calls = {}
    return p, ctl, body
end
local function tick(body, ms, given)
    clock.ms = clock.ms + (ms or 100)
    return Ladder.tick(body, clock.ms, given)
end
local function zombies(chasing, close, visible) stats = SD.stats(chasing, close, visible) end
-- Defense's own picture of the moment (what the core's Threat keeps on the body's memory).
local function sees(ctl, level, down) ctl.mem.summary = { level = level, all = down or {}, engaged = {} } end

-- Defense off: no rung, the ladder is Autopilot's alone ---------------------------------------------------------------------
do
    Ladder.unrung(Rung.ID); Ladder.unrung("test.pause"); Ladder.unrung("test.logoff")
    standIn()
    local p, ctl, body = scene()
    eq(Ladder.available(Ladder.FIGHT), false, "no fight rung registered: none offered")
    zombies(1, 0, 0)
    local took, id = tick(body)
    eq(id, "test.logoff", "zombies after the survivor, nobody there: straight to the log-off")
    eq(table.concat(calls, " "), "logoff", "and only that")
    eq(ctl.mode, "armed", "Defense took nothing")
    Ladder.forget(body)
    Controller.all[body.num] = nil
end

-- The rung is registered by Defense's install, and a switched-off Defense is passed over -------------------------------------
do
    Rung.install()
    eq(Ladder.available(Ladder.FIGHT), true, "Defense on: the fight rung is offered")
    Hooks.off("defense")
    eq(Ladder.available(Ladder.FIGHT), false, "switched off: not offered")
    Hooks.enable("defense")
    eq(Ladder.available(Ladder.FIGHT), true, "and again when it is on")
end

-- The ladder with Defense on: pause, then Defense, then the log-off; the work's claims yield and come back -------------------
do
    Ladder.unrung("test.pause"); Ladder.unrung("test.logoff")
    standIn()
    local p, ctl, body = scene()
    -- Autopilot's job holds the survivor at the care priority, Logistics wants it at the jobs priority.
    check(Control.claim(body, "autopilot", "care", "a job"), "Autopilot's job holds the survivor")
    zombies(0, 0, 1)
    local took, id = tick(body)
    eq(id, "test.pause", "zombies only in view: the pause (order 100) comes first")
    eq(ctl.mode, "armed", "Defense stays out of it")
    eq(Control.owner(body).module, "autopilot", "the job still has the survivor")
    -- They come.
    zombies(1, 0, 1)
    sees(ctl, Threat.THREAT)
    took, id = tick(body)
    eq(id, "defense.fight", "after the pause, before the log-off")
    eq(took, true, "the update is Defense's: the work yields")
    eq(ctl.mode, "engaged", "Defense is engaged")
    eq(Control.owner(body).module, "defense", "it holds the survivor")
    eq(Control.owner(body).priority, Control.PRIORITY.defense, "at its own priority")
    eq(table.concat(calls, " "), "pause", "the log-off was never asked")
    eq(Control.claim(body, "autopilot", "care", "a job"), false, "Autopilot's batches are refused meanwhile")
    eq(Control.claim(body, "logistics", "jobs", "hauling"), false, "and Logistics' jobs")
    -- A chase reads clear for a moment: the ladder holds on, as Defense still sees the threat.
    zombies(0, 0, 0)
    took, id = tick(body)
    eq(took, true, "a clear reading mid-fight")
    eq(id, "defense.fight", "does not let go while Defense sees a threat")
    eq(ctl.mode, "engaged", "still engaged")
    -- Over: Defense sees nothing, the game's counts agree.
    sees(ctl, Threat.CALM)
    took, id = tick(body)
    eq(took, false, "danger over: the update is the work's again")
    eq(id, nil, "no rung holds the survivor")
    eq(ctl.mode, "armed", "Defense stood down")
    eq(Control.owner(body), nil, "the claim is released")
    eq(ctl.rung, nil, "and its memory of this danger is clear")
    eq(Control.claim(body, "autopilot", "care", "a job"), true, "Autopilot's job has the survivor back")
    Control.release(body, "autopilot")
    check(Control.claim(body, "logistics", "jobs", "hauling"), "and so may Logistics' job")
    Control.release(body, "logistics")
    Controller.all[body.num] = nil
    Ladder.forget(body)
end

-- A job that held the survivor is displaced by the ladder's claim, not refused --------------------------------------------------
do
    local p, ctl, body = scene()
    check(Control.claim(body, "autopilot", "care", "a job"), "Autopilot's job holds the survivor")
    zombies(1, 0, 0)
    sees(ctl, Threat.THREAT)
    tick(body)
    eq(Control.owner(body).module, "defense", "Defense displaced the job")
    Ladder.forget(body)
    eq(Control.owner(body), nil, "forget: the claim the ladder made is let go")
    eq(ctl.mode, "armed", "and Defense stood down")
    Controller.all[body.num] = nil
end

-- Every option unsafe: the ladder moves on to the log-off, and Defense does not take the survivor back ---------------------------
do
    local p, ctl, body = scene()
    zombies(1, 1, 1)
    sees(ctl, Assess.DANGER)
    ctl.plan = lonePlan
    local took, id = tick(body)
    eq(id, "defense.fight", "a safe plan: Defense fights")
    ctl.plan = hordePlan
    took, id = tick(body, 100)
    eq(id, "defense.fight", "one unsafe plan is not yet the answer")
    -- (Unsafe since the tick above: a second is 1000 ms, written here, not read from the code.)
    took, id = tick(body, 999)
    eq(id, "defense.fight", "unsafe for 999 ms: still Defense's")
    took, id = tick(body, 1)
    eq(id, "test.logoff", "unsafe for 1000 ms: the next rung")
    eq(ctl.mode, "armed", "Defense let the survivor go")
    eq(Control.owner(body), nil, "no claim of Defense's")
    eq(calls[#calls], "logoff", "the log-off was asked")
    -- Not again while it lasts, and not on Defense's own trigger either.
    took, id = tick(body)
    eq(id, "test.logoff", "the next tick: still the log-off")
    eq(ctl.mode, "armed", "Defense is not asked again")
    picture = { summary = { level = Assess.CRITICAL, minTtc = 1, engaged = {}, all = {}, population = {}, idle = {}, coverage = 1,
        enclosure = 1, nearest = 2, nearestEngaged = 2 }, snap = { t = 1, me = { x = 0.5, y = 0.5, z = 0, endurance = 1 }, zeds = {} } }
    ctl.activity = nil
    Presence.activity = function() return "afk" end
    for _ = 1, 3 do
        clock.ms = clock.ms + 250
        picture.snap = { t = clock.ms / 1000, me = picture.snap.me, zeds = {} }
        Controller.step(ctl, p)
    end
    eq(ctl.mode, "armed", "its own takeover of an absent player holds off while the ladder has moved on")
    -- Clear: the next danger is Defense's again.
    zombies(0, 0, 0)
    took = tick(body)
    eq(ctl.rung, nil, "clear: forgotten")
    zombies(1, 0, 0)
    sees(ctl, Threat.THREAT)
    ctl.plan = nil
    took, id = tick(body)
    eq(id, "defense.fight", "the next danger goes to Defense again")
    Presence.activity = realActivity
    picture = nil
    Controller.all[body.num] = nil
    Ladder.forget(body)
end

-- A plan or two that finds a way is not a change of mind; a safe judgement that holds for a second is --------------------------
do
    local p, ctl, body = scene()
    zombies(1, 0, 0)
    sees(ctl, Threat.THREAT)
    tick(body, 50)             -- (engaged: an engagement starts with no plan)
    ctl.plan = hordePlan
    tick(body, 100)            -- unsafe since here
    ctl.plan = lonePlan
    tick(body, 400)            -- a safe plan comes (0.4 s)
    ctl.plan = hordePlan
    local _, id = tick(body, 700)   -- unsafe again, 1.2 s after it began: the flicker did not reset it
    eq(id, "test.logoff", "unsafe, a safe plan in between for under a second, unsafe again: it has been a second")
    Controller.all[body.num] = nil
    Ladder.forget(body)
    p, ctl, body = scene()
    zombies(1, 0, 0)
    sees(ctl, Threat.THREAT)
    tick(body, 50)
    ctl.plan = hordePlan
    tick(body, 100)
    ctl.plan = lonePlan
    tick(body, 100)            -- safe from here
    tick(body, 1200)           -- and still safe a second on: the unsafe judgement is over
    ctl.plan = hordePlan
    tick(body, 100)            -- unsafe afresh
    _, id = tick(body, 700)
    eq(id, "defense.fight", "a safe judgement that held for a second starts the count again")
    -- The provisional plan made while the real one is made, and a place to hide, are not the judgement.
    ctl.plan = { kind = "fight", safe = false, provisional = true }
    _, id = tick(body, 2000)
    eq(id, "defense.fight", "a provisional plan is not the answer")
    ctl.plan = { kind = "go", safe = false, hide = true }
    _, id = tick(body, 2000)
    eq(id, "defense.fight", "nor is where to hide from zombies that have not noticed")
    Controller.all[body.num] = nil
    Ladder.forget(body)
end

-- When the rung does not apply -----------------------------------------------------------------------------------------------
do
    -- The module whose work is running does not want it (its setting): straight to the log-off.
    local p, ctl, body = scene()
    zombies(1, 0, 0)
    local _, id = tick(body, 100, { defend = false })
    eq(id, "test.logoff", "the work's setting says no")
    Controller.all[body.num] = nil
    Ladder.forget(body)
    -- A present player is at the controls: Defense's own trigger and the player's key are theirs, not the ladder's.
    p, ctl, body = scene()
    Presence.pin(body, false)
    Presence.observe(body, "key")
    _, id = tick(body)
    eq(id, "test.logoff", "a present player: not the rung")
    Controller.all[body.num] = nil
    Ladder.forget(body)
    -- Automatic takeover "Never": Defense never steps in unasked.
    p, ctl, body = scene()
    Options.override("autoLevel", 0)
    ctl.opts = Options.values()
    _, id = tick(body)
    eq(id, "test.logoff", "automatic takeover Never: not the rung")
    Options.override("autoLevel", nil)
    Controller.all[body.num] = nil
    Ladder.forget(body)
    -- Driving: Defense does not take the wheel, so the rung cannot act and the ladder goes on.
    p, ctl, body = scene()
    p.s.vehicle = { isStopped = function() return false end }
    _, id = tick(body)
    eq(id, "test.logoff", "a moving car: Defense cannot take over, the next rung")
    p.s.vehicle = nil
    Controller.all[body.num] = nil
    Ladder.forget(body)
    -- The player's own input holds the survivor: the claim is refused and the rung counts as unable.
    p, ctl, body = scene()
    check(Control.claim(body, "player", "input", "keys"), "the player has it")
    _, id = tick(body)
    eq(id, "test.logoff", "a refused claim: the next rung")
    Control.release(body, "player")
    Controller.all[body.num] = nil
    Ladder.forget(body)
end

-- Engaged already on its own trigger: the ladder adopts it and gives it back; the player's key is never given back -----------
do
    local p, ctl, body = scene()
    Controller.engage(ctl, p, "afk with threat 2.0s away")
    sees(ctl, Threat.THREAT)
    zombies(1, 0, 0)
    local _, id = tick(body)
    eq(id, "defense.fight", "the rung holds what Defense took on its own")
    sees(ctl, Threat.CALM)
    zombies(0, 0, 0)
    tick(body)
    eq(ctl.mode, "armed", "and gives it back when it is clear")
    eq(Control.owner(body), nil, "claim released")
    Controller.all[body.num] = nil
    Ladder.forget(body)
    p, ctl, body = scene()
    Controller.engage(ctl, p, "key pressed")
    sees(ctl, Threat.THREAT)
    zombies(1, 0, 0)
    _, id = tick(body)
    eq(id, "defense.fight", "a takeover on the key is held by the rung too")
    sees(ctl, Threat.CALM)
    zombies(0, 0, 0)
    tick(body)
    eq(ctl.mode, "engaged", "but it is the player's: never given back by the ladder")
    Control.release(body, "defense")
    Controller.all[body.num] = nil
    Ladder.forget(body)
end

-- A player whose pointer moves (level "present") but who has not stepped or aimed for the afk time is away for the takeover's
-- trigger ("afk"), so the takeover is the ladder's to give back too: the claim does not outlive the zombies ------------------
do
    local p, ctl, body = scene()
    Presence.pin(body, false)
    Presence.observe(body, "pointer")
    eq(Presence.level(body), "present", "the pointer moved a moment ago: present")
    Presence.activity = function() return "afk" end
    picture = { summary = { level = Assess.THREAT, minTtc = 3, engaged = {}, all = {}, population = {}, idle = {}, coverage = 0,
        enclosure = 0, nearest = 7, nearestEngaged = 7 }, snap = { t = 1, me = { x = 0.5, y = 0.5, z = 0, endurance = 1 }, zeds = {} } }
    zombies(0, 0, 0)
    clock.ms = clock.ms + 250
    picture.snap = { t = clock.ms / 1000, me = picture.snap.me, zeds = {} }
    Controller.step(ctl, p)
    eq(ctl.mode, "engaged", "Defense took the afk survivor on its own trigger")
    eq(ctl.playerOwned, false, "an afk takeover is not the player's own")
    eq(Ladder.current(body), "defense.fight", "the ladder holds it")
    sees(ctl, Threat.CALM)
    clock.ms = clock.ms + 250
    picture.snap = { t = clock.ms / 1000, me = picture.snap.me, zeds = {} }
    picture.summary = { level = Assess.CALM, minTtc = math.huge, engaged = {}, all = {}, population = {}, idle = {}, coverage = 0,
        enclosure = 0, nearest = 99, nearestEngaged = 99 }
    Controller.step(ctl, p)
    eq(ctl.mode, "armed", "the zombies are gone: given back")
    eq(Control.owner(body), nil, "no claim is left")
    eq(Control.claim(body, "autopilot", "care", "a job"), true, "Autopilot's job has the survivor")
    Control.release(body, "autopilot")
    Presence.activity, picture = realActivity, nil
    Controller.all[body.num] = nil
    Ladder.forget(body)
end

-- One reading of "away" for the trigger, the ownership, the rung and the ladder (so Autopilot's rungs): with the real afk clock ---
-- A player whose pointer moves but who has not pressed, clicked, stepped or aimed for 60 s is away for all of them. Autopilot's
-- own pause rung (hands off a present player) stands in as a rung that applies only to a present player.
do
    Ladder.unrung("test.pause"); Ladder.unrung("test.logoff"); Ladder.unrung("test.present")
    standIn()
    Ladder.rung({ id = "test.present", owner = "test", order = 100, applies = function(r) return r.presence == "present" end,
        act = function() calls[#calls + 1] = "hands-off" return true end })
    local p, ctl, body = scene()
    Presence.pin(body, false)
    Presence.observe(body, "step")
    clock.ms = clock.ms + 59000
    Presence.observe(body, "pointer")
    eq(Presence.away(body), false, "59 s after a step, the pointer moving: not away")
    zombies(1, 1, 1)
    sees(ctl, Assess.DANGER)
    ctl.plan = hordePlan
    local took, id = tick(body, 100)
    eq(id, "test.present", "an active player: the ladder still hands off (Autopilot's present rung is unchanged)")
    Ladder.forget(body)
    calls = {}
    clock.ms = clock.ms + 1000
    Presence.observe(body, "pointer")
    eq(Presence.level(body), "present", "the pointer moved just now: the level reads present")
    eq(Presence.activity(body), "afk", "60 s without a key, click, step or aim: afk")
    eq(Presence.away(body), true, "away by the one reading")
    took, id = tick(body, 100)
    eq(id, "defense.fight", "afk with the pointer moving: the ladder is Defense's, not the present player's hands-off")
    eq(ctl.mode, "engaged", "Defense holds the survivor")
    ctl.plan = hordePlan
    -- No churn: unsafe for under a second stays Defense's, with the pointer moving all along.
    for _ = 1, 4 do
        Presence.observe(body, "pointer")
        took, id = tick(body, 200)
        eq(id, "defense.fight", "still Defense's while the plan is unsafe for under a second")
    end
    eq(table.concat(calls, " "), "", "the present player's rung was never asked")
    -- A second of unsafe: it moves on to the log-off like an absent player's.
    Presence.observe(body, "pointer")
    took, id = tick(body, 500)
    eq(id, "test.logoff", "unsafe for a second: the next rung, as for an absent player")
    -- A key press ends it: the player is there.
    Presence.observe(body, "key")
    eq(Presence.away(body), false, "a key press: not away")
    Ladder.unrung("test.present")
    Controller.all[body.num] = nil
    Ladder.forget(body)
end

-- A takeover the player's key ends is the player's own the next time: nothing of the old engagement is left for the ladder -------
do
    local p, ctl, body = scene()
    Presence.pin(body, true)
    zombies(1, 0, 0)
    sees(ctl, Threat.THREAT)
    eq(select(2, tick(body)), "defense.fight", "the ladder's takeover")
    check(ctl.rung and ctl.rung.mine, "it is the ladder's")
    Controller.toggle(ctl, p)
    eq(ctl.mode, "armed", "the key gives it back")
    eq(ctl.rung, nil, "and the ladder's memory of it goes")
    Controller.toggle(ctl, p)
    eq(ctl.mode, "engaged", "the key takes it again")
    eq(ctl.playerOwned, true, "this one is the player's own")
    zombies(0, 0, 0)
    sees(ctl, Threat.CALM)
    tick(body, 1000)
    eq(ctl.mode, "engaged", "the zombies are gone: the player's own fight is not given back by the ladder")
    eq(Control.owner(body).module, "defense", "and the claim is still Defense's")
    Controller.all[body.num] = nil
    Ladder.forget(body)
end

-- Defense's own takeover of an absent player (before the ladder reads any danger) is the ladder's to give back -----------------
do
    local p, ctl, body = scene()
    check(Control.claim(body, "autopilot", "care", "a job"), "Autopilot's job holds the survivor")
    picture = { summary = { level = Assess.THREAT, minTtc = 3, engaged = {}, all = {}, population = {}, idle = {}, coverage = 0,
        enclosure = 0, nearest = 7, nearestEngaged = 7 }, snap = { t = 1, me = { x = 0.5, y = 0.5, z = 0, endurance = 1 }, zeds = {} } }
    Presence.activity = function() return "afk" end
    zombies(0, 0, 0)   -- (the game's counts see nothing yet: the zombies are coming from afar)
    clock.ms = clock.ms + 250
    picture.snap = { t = clock.ms / 1000, me = picture.snap.me, zeds = {} }
    Controller.step(ctl, p)
    eq(ctl.mode, "engaged", "Defense took the absent survivor on its own trigger")
    eq(Ladder.current(body), "defense.fight", "and the ladder holds it from now")
    eq(Control.claim(body, "autopilot", "care", "a job"), false, "Autopilot's work is paused meanwhile")
    -- Still a threat by its own picture: the ladder holds on whatever the counts say.
    sees(ctl, Threat.THREAT)
    eq(select(2, tick(body)), "defense.fight", "held while Defense sees a threat")
    -- Over.
    sees(ctl, Threat.CALM)
    local took, id = tick(body)
    eq(took, false, "over: the work's update again")
    eq(id, nil, "no rung")
    eq(ctl.mode, "armed", "Defense stood down")
    eq(Control.owner(body), nil, "and the claim is gone")
    eq(Control.claim(body, "autopilot", "care", "a job"), true, "Autopilot's job has the survivor back")
    -- A takeover while the player is there is the player's: not the ladder's.
    Control.release(body, "autopilot")
    Controller.all[body.num] = nil
    Ladder.forget(body)
    p, ctl, body = scene()
    Presence.pin(body, false)
    Presence.observe(body, "key")
    Presence.activity = function() return "busy" end
    clock.ms = clock.ms + 250
    picture.snap = { t = clock.ms / 1000, me = picture.snap.me, zeds = {} }
    Controller.step(ctl, p)
    eq(ctl.mode, "engaged", "Defense took a busy player's survivor")
    eq(Ladder.current(body), nil, "the ladder does not hold that one")
    Presence.activity = realActivity
    picture = nil
    Controller.all[body.num] = nil
    Ladder.forget(body)
end

-- Review round: fire, hand-off, adoption refused, switched off, player-owned, no Autopilot ticking ---------------------------
do
    -- Fire with no zombies: not for fighting; the next rung (the way out) is asked and Defense takes nothing.
    local p, ctl, body = scene()
    p.s.fire = true
    zombies(0, 0, 0)
    local _, id = tick(body)
    eq(id, "test.logoff", "fire: straight to the next rung")
    eq(ctl.mode, "armed", "Defense takes nothing for a fire")
    p.s.fire = false
    Controller.all[body.num] = nil
    Ladder.forget(body)

    -- Defense keeps the survivor until another rung takes it: a log-off that cannot act (split screen, cooldown) leaves it Defense's.
    p, ctl, body = scene()
    Ladder.unrung("test.logoff")
    Ladder.rung({ id = "test.logoff", owner = "test", order = 400, applies = function(r) return r.level == "engaged" end,
        act = function() return false end })
    zombies(1, 0, 0)
    sees(ctl, Threat.THREAT)
    tick(body, 50)
    ctl.plan = hordePlan
    tick(body, 100)
    _, id = tick(body, 1000)
    eq(id, nil, "the rung could not take it and neither could the next: nobody holds it this tick")
    _, id = tick(body, 100)
    eq(id, "defense.fight", "the next tick has Defense take it again")
    eq(ctl.mode, "engaged", "and it is engaged")
    Ladder.unrung("test.logoff"); standIn()
    Controller.all[body.num] = nil
    Ladder.forget(body)

    -- The game's counts read clear on the tick Defense gives up, while it still sees the chase: it keeps the survivor.
    p, ctl, body = scene()
    zombies(1, 0, 0)
    sees(ctl, Threat.THREAT)
    tick(body, 50)
    ctl.plan = hordePlan
    tick(body, 100)
    zombies(0, 0, 0)
    _, id = tick(body, 1100)
    eq(ctl.mode, "engaged", "a clear reading from the counts does not end the chase Defense sees")
    eq(Ladder.current(body), "defense.fight", "the ladder still holds it")
    Controller.all[body.num] = nil
    Ladder.forget(body)

    -- Adopted while the pause rung (keeping still, no claim) holds the ladder: it gives way, and Defense is given back later.
    p, ctl, body = scene()
    zombies(0, 0, 1)
    eq(select(2, tick(body)), "test.pause", "zombies in view: the pause")
    check(Control.claim(body, "autopilot", "care", "a job"), "a job")
    Presence.activity = function() return "afk" end
    picture = { summary = { level = Assess.THREAT, minTtc = 3, engaged = {}, all = {}, population = {}, idle = {}, coverage = 0,
        enclosure = 0, nearest = 7, nearestEngaged = 7 }, snap = { t = 1, me = { x = 0.5, y = 0.5, z = 0, endurance = 1 }, zeds = {} } }
    clock.ms = clock.ms + 250
    picture.snap = { t = clock.ms / 1000, me = picture.snap.me, zeds = {} }
    Controller.step(ctl, p)
    eq(ctl.mode, "engaged", "taken on its own trigger")
    eq(Ladder.current(body), "defense.fight", "the pause gave way")
    -- Over, with Autopilot's work not ticking the ladder at all: Defense gives it back by itself.
    zombies(0, 0, 0)
    sees(ctl, Threat.CALM)
    clock.ms = clock.ms + 250
    picture.snap = { t = clock.ms / 1000, me = picture.snap.me, zeds = {} }
    picture.summary = { level = Assess.CALM, minTtc = math.huge, engaged = {}, all = {}, population = {}, idle = {}, coverage = 0,
        enclosure = 0, nearest = 99, nearestEngaged = 99 }
    Controller.step(ctl, p)
    eq(ctl.mode, "armed", "over: given back without a tick of the ladder")
    eq(Control.owner(body), nil, "claim gone")
    eq(Control.claim(body, "autopilot", "care", "a job"), true, "the job has it")
    Control.release(body, "autopilot")
    Presence.activity, picture = realActivity, nil
    Controller.all[body.num] = nil
    Ladder.forget(body)

    -- Autopilot's work ends mid-fight (its forget leaves the Defense rung): Defense still gives the survivor back.
    p, ctl, body = scene()
    Controller.engage(ctl, p, "afk with threat")
    check(Controller.adopt(ctl), "adopted")
    Ladder.forget(body, "autopilot")
    eq(Ladder.current(body), "defense.fight", "another module's forget leaves the rung")
    sees(ctl, Threat.CALM)
    zombies(0, 0, 0)
    Controller.step(ctl, p)
    eq(ctl.mode, "armed", "and Defense hands the survivor back when it is over")
    Controller.all[body.num] = nil
    Ladder.forget(body)

    -- Defense switched off while it holds the survivor for the ladder.
    p, ctl, body = scene()
    zombies(1, 0, 0)
    sees(ctl, Threat.THREAT)
    eq(select(2, tick(body)), "defense.fight", "holding")
    Hooks.off("defense")
    eq(ctl.mode, "armed", "switched off: Defense stood down")
    eq(Control.owner(body), nil, "no claim")
    eq(Ladder.current(body), nil, "and the ladder does not hold it")
    Hooks.enable("defense")
    Controller.all[body.num] = nil
    Ladder.forget(body)

    -- The player's own fight (the key) is not the ladder's: not released on an unsafe plan, nor judged, and "Never" is for new claims.
    p, ctl, body = scene()
    Options.override("autoLevel", 0)
    ctl.opts = Options.values()
    Controller.engage(ctl, p, "key pressed")
    zombies(1, 0, 0)
    sees(ctl, Threat.THREAT)
    tick(body, 50)
    ctl.plan = hordePlan
    _, id = tick(body, 100)
    _, id = tick(body, 3000)
    eq(id, "defense.fight", "Never automatic takeover: a fight already on is still held by the rung")
    eq(ctl.mode, "engaged", "an unsafe plan does not take the player's fight away")
    Options.override("autoLevel", nil)
    Control.release(body, "defense")
    Controller.all[body.num] = nil
    Ladder.forget(body)
end

S.pass("defense/rung")
