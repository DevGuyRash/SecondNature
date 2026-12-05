-- Body/Control against player doubles whose engine clears the force flags every frame (IsoPlayer rebuilds run, sprint
-- and aim from its input state). Priorities are the user's order: input, defense, care, jobs.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/body/double.lua")) or assert(loadfile("tests/core/body/double.lua"))()
local eq, check = S.eq, S.check

S.clock(1000)
local Body = S.fresh "SecondNature/Core/Body/Body"
local Control = S.fresh "SecondNature/Core/Body/Control"
D.vector2()

local function fresh(opts)
    local p = D.player(opts)
    return Body.of(p), p
end

-- claim --------------------------------------------------------------------------------------------------------------
local body, p = fresh()
eq(Control.owner(body), nil, "a free body has no owner")
local ok, owner = Control.claim(body, "autopilot", "care", "eating")
eq(ok, true, "a free body is granted")
eq(owner.module, "autopilot", "the owner's module")
eq(owner.reason, "eating", "and reason")
eq(Control.owner(body), owner, "owner() reads it back")
local since = owner.since
ok, owner = Control.claim(body, "autopilot", "care", "walking")
eq(ok, true, "the owner may claim again")
eq(owner.reason, "walking", "with a new reason")
eq(owner.since, since, "and keeps its start")
ok, owner = Control.claim(body, "logistics", "jobs", "hauling")
eq(ok, false, "a lower priority is refused")
eq(owner.module, "autopilot", "and told the holder")
ok, owner = Control.claim(body, "other", "care", "same rank")
eq(ok, false, "an equal priority is refused: the holder keeps it")
ok = Control.claim(body, "defense", "defense", "zombies")
eq(ok, true, "a higher priority displaces the holder")
eq(Control.owner(body).module, "defense", "now defense holds it")
ok = Control.claim(body, "autopilot", "care", "again")
eq(ok, false, "and care cannot take it back")
ok = Control.claim(body, "player", "input", "keys")
eq(ok, true, "the player's own input outranks defense")
ok = Control.claim(body, "defense", 300, "numbers work too")
eq(ok, false, "a number is a priority as well")
eq(Control.release(body, "defense"), false, "a module that does not hold it cannot release it")
eq(Control.release(body, "player"), true, "the holder releases")
eq(Control.owner(body), nil, "and the body is free")
eq(Control.claim(nil, "x", "jobs", "r"), false, "no body, no claim")

-- a displaced owner's movement is undone ------------------------------------------------------------------------------
body, p = fresh()
Control.claim(body, "autopilot", "care", "yoga walk")
Control.move(body, "autopilot", { dx = 1, dy = 0 })
Control.gait(body, "autopilot", "run")
eq(p.s.autoWalk, true, "walking")
eq(p.s.forceRun, true, "running")
Control.claim(body, "defense", "defense", "zombies")
eq(p.s.autoWalk, false, "displaced: the walk it set is off")
eq(p.s.forceRun, false, "and the gait")

-- move ---------------------------------------------------------------------------------------------------------------
body, p = fresh()
local refused, holder = Control.move(body, "autopilot", { dx = 1, dy = 0 })
eq(refused, false, "no owner, no move")
eq(p.s.writes, 0, "nothing written")
Control.claim(body, "autopilot", "care", "walk")
refused, holder = Control.move(body, "defense", { dx = 1, dy = 0 })
eq(refused, false, "a non-owner's move is refused")
eq(holder.module, "autopilot", "with the owner")
eq(p.s.writes, 0, "and nothing written")
eq(Control.move(body, "autopilot", { dx = 3, dy = 4 }), true, "the owner moves")
eq(p.s.autoWalk, true, "auto-walk on")
check(math.abs(p.s.direction[1] - 0.6) < 1e-9 and math.abs(p.s.direction[2] - 0.8) < 1e-9, "a 3-4-5 direction is 0.6, 0.8")
Control.move(body, "autopilot", nil)
eq(p.s.autoWalk, false, "nil stops the walk")
Control.move(body, "autopilot", { dx = 0, dy = 0 })
eq(p.s.autoWalk, false, "a zero direction is no walk")

-- gait: written every frame because the engine clears it ----------------------------------------------------------------
body, p = fresh()
Control.claim(body, "defense", "defense", "run away")
eq(Control.gait(body, "autopilot", "run"), false, "a non-owner's gait is refused")
eq(p.s.forceRun, false, "nothing set")
Control.gait(body, "defense", "run")
eq(p.s.forceRun, true, "run")
p:frame()
eq(p.s.forceRun, false, "the engine clears it at the next frame")
Control.gait(body, "defense", "run")
eq(p.s.forceRun, true, "asserted again")
Control.gait(body, "defense", "sprint")
eq(p.s.forceRun, false, "sprint turns run off")
eq(p.s.forceSprint, true, "and sprint on")
Control.gait(body, "defense", "sneak")
eq(p.s.forceSprint, false, "sneak turns sprint off")
eq(p.s.sneaking, true, "and sneaking on")
Control.gait(body, "defense", "aim")
eq(p.s.sneaking, false, "aim turns sneaking off")
eq(p.s.forceAim, true, "and forced aim on")
eq(body.drive.aim, true, "Presence is told the aim is the survivor's own")
Control.gait(body, "defense", "walk")
eq(p.s.forceAim, false, "walk clears aim")
eq(body.drive.aim, nil, "and the marker")
Control.gait(body, "defense", "sprint")
Control.move(body, "defense", { dx = 1, dy = 1 })
eq(Control.stop(body, "autopilot"), false, "a non-owner cannot stop it")
eq(p.s.forceSprint, true, "which stays")
eq(Control.stop(body, "defense"), true, "the owner stops")
eq(p.s.forceSprint, false, "gait off")
eq(p.s.autoWalk, false, "walk off")
Control.gait(body, "defense", "run")
Control.release(body, "defense")
eq(p.s.forceRun, false, "release undoes what the owner wrote")

-- external automation -----------------------------------------------------------------------------------------------
body, p = fresh({ num = 1 })
eq(Control.external(body), nil, "no other mod, no external owner")
AutoAll = { tasks = { [1] = { kind = "exercise" } }, isRunning = function() return true end }
eq(Control.external(body), "Auto All (exercise)", "Auto All's task for this player is an external owner")
ok, owner = Control.claim(body, "autopilot", "care", "eating")
eq(ok, false, "every module yields to it")
eq(owner.module, "external", "named as the holder")
eq(owner.reason, "Auto All (exercise)", "with its job")
ok = Control.claim(body, "jobs", "jobs", "x")
eq(ok, false, "jobs too")
ok = Control.claim(body, "player", "input", "keys")
eq(ok, true, "the player's own input is not refused")
Control.release(body, "player")
AutoAll.tasks[1].active = false
eq(Control.external(body), nil, "a finished task is not an owner")
AutoAll.tasks[1].active = true
AutoAll.isRunning = function() return false end
eq(Control.external(body), nil, "Auto All not running for this player")
AutoAll.isRunning = nil
AutoAll.tasks = { [0] = { kind = "x" } }
eq(Control.external(body), nil, "another player's task is not this one's")
AutoAll = { isRunning = function() error("boom") end }
eq(Control.external(body), nil, "a throwing check is nobody")
AutoAll = nil
Control.detector(function(character) if character == p then return "Other Bot" end end)
eq(Control.external(body), "Other Bot", "a registered detector names another automation")
eq(Control.claim(body, "autopilot", "care", "r"), false, "and is yielded to")

-- status --------------------------------------------------------------------------------------------------------------
local sb = fresh({ num = 3 })
eq(Control.status(sb).owner, nil, "free: no owner")
Control.claim(sb, "defense", "defense", "fighting")
local status = Control.status(sb)
eq(status.owner, "defense", "status names the owner")
eq(status.reason, "fighting", "and the reason")
eq(status.priority, 300, "and its priority")
eq(Control.status(nil), nil, "no body, no status")

S.pass("core/body/control")
