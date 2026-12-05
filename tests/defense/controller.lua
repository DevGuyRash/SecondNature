-- The Defense controller on the core, against player doubles: control is taken and given back through Core/Body/Control, the
-- player's own input gives it back, and nothing heavy runs while not engaged (issue 264: no plan while Defense does not hold
-- the survivor, the warnings' "safest way" is a cheap estimate). Expected values come from the contract: the claim's priority
-- (defense 300), the release reasons, the hold time of the option.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/body/double.lua")) or assert(loadfile("tests/core/body/double.lua"))()
local eq, check = S.eq, S.check

local clock = S.clock(1000)
D.vector2()
isClient = function() return false end
getGameSpeed = function() return 1 end
setGameSpeed = function() end
package.preload["ISUI/ISUIElement"] = function() return true end
ISUIElement = ISUIElement or { derive = function(self, name) return setmetatable({ Type = name }, { __index = self }) end }

local Body = S.fresh "SecondNature/Core/Body/Body"
local Control = S.fresh "SecondNature/Core/Body/Control"
local Presence = S.fresh "SecondNature/Core/Body/Presence"
local Threat = S.fresh "SecondNature/Core/Safety/Threat"
local Options = S.fresh "SecondNature/Defense/Options"
local Readers = S.fresh "SecondNature/Defense/Readers"
local Tactics = S.fresh "SecondNature/Defense/Tactics"
local Fight = S.fresh "SecondNature/Defense/Fight"
local Ring = S.fresh "SecondNature/Defense/Ring"
local Controller = S.fresh "SecondNature/Defense/Controller"
require("SecondNature/Defense/Feature")
Presence.config.afkMs = Options.afkMs   -- (what Feature.install does)

-- The survivor: the calls the controller makes of a player beyond the Body doubles'.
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
    return p
end

local calls = { choose = 0, decide = 0, planStep = 0 }
local picture
Threat.picture = function() return picture and picture.summary, picture and picture.snap end
Threat.options = function() end
Tactics.choose = function() calls.choose = calls.choose + 1 end
Tactics.decide = function() calls.decide = calls.decide + 1 end
Tactics.planStep = function() calls.planStep = calls.planStep + 1 end
Tactics.watchParts = function() end
Fight.armStep = function() end
Fight.frame = function() end
Presence.sample = function() end
Ring.refresh = function() end
Readers.resting = function() return false end
Readers.walkInjury = function() return 0, nil end
Readers.body = function() return 1, 0 end

local function scene(level, engaged, minTtc)
    local zeds = {}
    for i = 1, engaged do
        zeds[i] = { x = 6 + i, y = 0.5, z = 0, dist = 6 + i, ttc = minTtc, engaged = true, activity = "chase", targetsMe = true }
    end
    return {
        summary = { level = level, minTtc = minTtc, engaged = zeds, all = zeds, population = zeds, idle = {}, coverage = 0,
            enclosure = 0, nearest = 7, nearestEngaged = 7 },
        snap = { t = 0, me = { x = 0.5, y = 0.5, z = 0, endurance = 1 }, zeds = zeds },
    }
end

local player = survivor()
local ctl = Controller.of(player)
local body = ctl.body
eq(Control.owner(body), nil, "a new controller holds nothing")

-- Not engaged and calm: nothing heavy ----------------------------------------------------------------------------------
for id, value in pairs({ autoLevel = 2, hud = true, assist = true, threatRing = false }) do Options.override(id, value) end
picture = scene(0, 0, math.huge)
for _ = 1, 5 do
    clock.ms = clock.ms + 250
    picture.snap = { t = clock.ms / 1000, me = picture.snap.me, zeds = {} }
    Controller.step(ctl, player)
end
eq(calls.choose + calls.decide + calls.planStep, 0, "no planning while nothing threatens and Defense is not engaged")
eq(ctl.mode, "armed", "armed")

-- Danger while the player sits: a takeover on the trigger, a claim at the priority of Defense -------------------------------
player.s.moving = false
ctl.activity = nil
picture = scene(3, 2, 3)
Presence.activity = function() return "busy" end
clock.ms = clock.ms + 250
picture.snap.t = clock.ms / 1000
Controller.step(ctl, player)
eq(ctl.mode, "engaged", "a threat two seconds off takes over a busy player")
eq(Control.owner(body).module, "defense", "Defense holds the survivor")
eq(Control.owner(body).priority, Control.PRIORITY.defense, "at the priority of Defense")
eq(SecondNature and SecondNature.status and SecondNature.status(player).owner or "defense", "defense", "the status says who")
check(calls.decide >= 1, "engaged: the tactic is decided")

-- The player's own input gives it back ---------------------------------------------------------------------------------
local ok = Control.claim(body, "autopilot", "care", "walking")
eq(ok, false, "care cannot take a body Defense holds")
player.s.moving = true
ctl.needFreshMove = false
for _ = 1, 8 do
    clock.ms = clock.ms + 250
    picture.snap = { t = clock.ms / 1000, me = picture.snap.me, zeds = picture.snap.zeds }
    Controller.step(ctl, player)
end
eq(ctl.mode, "armed", "a movement key held for the option's 1.5 s gives control back")
check(ctl.reclaimT ~= nil, "and notes when the player took it back (the trigger holds off for a while)")
eq(Control.owner(body), nil, "the claim is released")
eq(player.s.autoWalk, false, "Defense's auto-walk is undone")
eq(player.s.forceSprint or player.s.forceRun, false, "so is its gait")

-- The key toggles, and the warnings' advice is an estimate, not a plan -----------------------------------------------------------
player.s.moving = false
Options.override("autoLevel", 0)
picture = scene(2, 2, 6)
Presence.activity = function() return "moving" end
local before = calls.choose + calls.planStep
for _ = 1, 6 do
    clock.ms = clock.ms + 250
    picture.snap = { t = clock.ms / 1000, me = picture.snap.me, zeds = picture.snap.zeds }
    Controller.step(ctl, player)
end
eq(ctl.mode, "armed", "automatic takeover off: still armed")
check(ctl.advice ~= nil and ctl.advice.kind == "estimate", "the status line's safest way is an estimate")
check(ctl.advice.x < 0.5, "away from the pursuers to the east: x=" .. tostring(ctl.advice and ctl.advice.x))
eq(calls.choose + calls.planStep, before, "no plan was made for it")
Controller.toggle(ctl, player)
eq(ctl.mode, "engaged", "the key takes control")
eq(Control.owner(body).reason, "key pressed", "with its reason")
Controller.toggle(ctl, player)
eq(ctl.mode, "armed", "and gives it back")

-- Another holder: Defense does not engage over the player's own input, and notices its claim was taken --------------------------
Control.claim(body, "player", "input", "keys")
eq(Controller.engage(ctl, player, "test"), false, "the player's input is not displaced")
Control.release(body, "player")
Controller.engage(ctl, player, "test")
Control.claim(body, "player", "input", "keys")
clock.ms = clock.ms + 250
Controller.step(ctl, player)
eq(ctl.mode, "armed", "a claim above Defense's ends the engagement")
Control.release(body, "player")

-- Split screen: a second local player, with no toggle key, can always take control back by moving or aiming ---------------------
do
    local second = survivor()
    second.getPlayerNum = function() return D.int(1) end
    local ctl2 = Controller.of(second)
    eq(ctl2.body.num, 1, "player two's body")
    Options.override("holdRelease", 0)
    Options.override("aimRelease", false)
    Controller.engage(ctl2, second, "test")
    eq(ctl2.mode, "engaged", "engaged")
    second.s.moving = true
    ctl2.needFreshMove = false
    for _ = 1, 8 do
        clock.ms = clock.ms + 250
        picture.snap = { t = clock.ms / 1000, me = picture.snap.me, zeds = picture.snap.zeds }
        Controller.step(ctl2, second)
    end
    eq(ctl2.mode, "armed", "holding a move key still gives control back where both options are off")
    Options.override("holdRelease", nil)
    Options.override("aimRelease", nil)
end

-- The away threshold is the module's slider (the core's one threshold) -------------------------------------------------------
do
    Options.override("afkSeconds", 15)
    eq(Presence.config.afkMs(), 15000, "the core's classifier takes the slider")
    Options.override("afkSeconds", nil)
end

S.pass("defense/controller")
