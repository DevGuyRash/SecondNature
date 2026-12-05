-- Defense's rung of the core's safety ladder (Core/Safety/Ladder): fight or flee before hiding or logging off. Registered
-- from Feature.install, so a switched-off Defense has no rung and the ladder is Autopilot's alone.
--
-- When danger comes while nobody is at the controls and the ladder gets to this rung (after the pause, before hiding and
-- logging off), the survivor goes to Defense: it takes it through a Core/Body/Control claim at its own priority (jobs and
-- care yield to it; the module whose work was running is told the update is taken) and runs its ordinary engaged behaviour,
-- all of it under the per-frame budget. When the danger is over the ladder gives the survivor back (the claim is released,
-- Defense stands down) and the work goes on. When Defense's own judgement is that every option is unsafe (a plan made from
-- the whole picture in which no option is safe even at the worst, held for UNSAFE_S) the rung cannot act, and the
-- ladder goes on to the next one (hide, log off); Defense then holds off its own takeover of an absent player until the
-- danger is clear again, so that it does not take the survivor back from the rung that moved on.
--
-- Engaged on its own trigger (an absent player, danger coming) is the rung's too, whether the ladder has read danger yet or
-- not (Rung.adopt, from Controller.think; Autopilot's work is already paused by the claim): the ladder is the one that gives
-- the survivor back when it is over. A takeover on the player's key is the player's and is never given back by it.
local Ladder = require "SecondNature/Core/Safety/Ladder"
local Threat = require "SecondNature/Core/Safety/Threat"
local Controller = require "SecondNature/Defense/Controller"
local Fight = require "SecondNature/Defense/Fight"
local Readers = require "SecondNature/Defense/Readers"

local Rung = {}

Rung.ID = "defense.fight"
Rung.UNSAFE_S = 1.0 -- an unsafe judgement this long (s) is the answer, not one bad plan

-- The rung's memory of a survivor, on its controller: mine (engaged for the ladder), gaveUp (judged unsafe: not again until
-- the danger is clear), unsafeSince.
local function memory(ctl)
    local m = ctl.rung
    if not m then
        m = {}
        ctl.rung = m
    end
    return m
end

local function controllerOf(r, make)
    local body = r.body
    local player = body and body.character
    if not player then return nil end
    return make and Controller.of(player) or Controller.all[body.num], player
end

-- Every option unsafe: the plan Defense made of the whole picture (not the provisional one while it is made, not a place to
-- hide from zombies that have not noticed) is not safe, and the planner puts a safe option before any other: none leaves the
-- survivor unbitten under the worst, so the best of them is the plan (Planner.decide, `safe`).
function Rung.unsafe(ctl)
    local plan = ctl.plan
    return plan ~= nil and not plan.provisional and not plan.hide and plan.safe == false
end

-- Unsafe for UNSAFE_S is the answer; a plan or two that finds a way is not a change of mind (they come and go as the zombies
-- close in), only one that holds for as long.
function Rung.hopeless(ctl, m, t)
    if Rung.unsafe(ctl) then
        m.unsafeSince, m.safeSince = m.unsafeSince or t, nil
        return t - m.unsafeSince >= Rung.UNSAFE_S
    end
    if m.unsafeSince then
        m.safeSince = m.safeSince or t
        if t - m.safeSince >= Rung.UNSAFE_S then m.unsafeSince, m.safeSince = nil, nil end
    end
    return false
end

-- Still a fight on, by Defense's own picture: what the ladder's reading (the game's counts) cannot tell it when a chase
-- reads clear for a moment.
function Rung.fighting(ctl)
    local s = ctl.summary
    return s ~= nil and (s.level >= Threat.THREAT or Fight.downedNear(s))
end

function Rung.applies(r)
    local ctl = controllerOf(r, true)
    if not ctl or r.presence == "present" or r.defend == false then return false end
    -- "Never" automatic takeover is the player's word that Defense never steps in unasked.
    if (ctl.opts.autoLevel or 0) < 1 then return false end
    return not memory(ctl).gaveUp
end

function Rung.act(r)
    local ctl, player = controllerOf(r, true)
    if not ctl then return false end
    local m = memory(ctl)
    if ctl.mode ~= "engaged" then
        if not Controller.engage(ctl, player, "safety ladder: " .. tostring(r.reason)) then return false end
        m.mine = true
    elseif ctl.engageReason ~= "key pressed" then
        m.mine = true
    end
    if Rung.hopeless(ctl, m, Readers.now()) then
        m.gaveUp, m.mine = true, false
        Controller.release(ctl, player, "every option is unsafe: the ladder goes on")
        return false
    end
    return true
end

function Rung.holding(r)
    local ctl = controllerOf(r, false)
    local m = ctl and ctl.rung
    if not (m and m.mine and ctl.mode == "engaged") then return false end
    if Rung.hopeless(ctl, m, Readers.now()) then return false end
    return Rung.fighting(ctl)
end

function Rung.release(r, why)
    local ctl, player = controllerOf(r, false)
    local m = ctl and ctl.rung
    if not m then return end
    if m.mine and ctl.mode == "engaged" then
        Controller.release(ctl, player, why == "clear" and "danger over: the ladder takes the survivor back"
            or why == "forget" and "the ladder let go" or "the ladder moved on")
    end
    m.mine, m.unsafeSince, m.safeSince = false, nil, nil
    -- A rung that gave up stays given up until the danger is clear (or the survivor is forgotten).
    if why == "clear" or why == "forget" then ctl.rung = nil end
end

-- Defense took the survivor on its own trigger while nobody was at the controls (Controller.think): the ladder holds it from
-- now, so that it is given back when the danger is over, whoever's work was running.
function Rung.adopt(ctl)
    memory(ctl).mine = true
    Ladder.hold(ctl.body, Rung.ID)
end

function Rung.install()
    Controller.adopt = Rung.adopt
    Ladder.rung({ id = Rung.ID, owner = "defense", order = Ladder.FIGHT, control = "defense",
        applies = Rung.applies, act = Rung.act, holding = Rung.holding, release = Rung.release })
end

return Rung
