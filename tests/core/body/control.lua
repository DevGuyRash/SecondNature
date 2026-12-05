-- Body/Control against player doubles whose engine clears the force flags every frame (IsoPlayer rebuilds run, sprint
-- and aim from its input state). Priorities are the user's order: input, defense, care, jobs.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/body/double.lua")) or assert(loadfile("tests/core/body/double.lua"))()
local eq, check = S.eq, S.check

local clock = S.clock(1000)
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
local function near(a, b) return math.abs(a - b) < 1e-9 end
-- The engine maps the vector it is given as world.x = in.y + in.x, world.y = in.y - in.x (the double does the same),
-- so the survivor's heading is the one asked for: that is what makes it walk where the module meant.
check(near(p.s.heading[1], 0.6) and near(p.s.heading[2], 0.8), "a world direction of 3, 4 makes the survivor head 0.6, 0.8")
-- Worked by hand from the same mapping: for (3, 4) the input is ((3-4)/2, (3+4)/2) = (-0.5, 3.5), normalised.
local size = math.sqrt(0.25 + 12.25)
check(near(p.s.input[1], -0.5 / size) and near(p.s.input[2], 3.5 / size), "from the screen-relative input vector Defense used")
Control.move(body, "autopilot", { dx = 1, dy = 0 })
check(near(p.s.heading[1], 1) and near(p.s.heading[2], 0), "east is east, not 45 degrees off")
Control.move(body, "autopilot", { dx = 0, dy = -2 })
check(near(p.s.heading[1], 0) and near(p.s.heading[2], -1), "north is north")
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
p.s.sneaking = true
Control.gait(body, "defense", "walk")
eq(p.s.sneaking, false, "walk puts a sneaking survivor back on its feet, every frame")
p.s.sneaking = false
Control.gait(body, "defense", "sneak")
Control.gait(body, "defense", "sneak")
eq(p.s.sneaking, true, "sneak is asserted")
p.s.sneaking = false
Control.gait(body, "defense", "sneak")
eq(p.s.sneaking, true, "and again when something turned it off")
p.s.forceRun = true
Control.gait(body, "defense", "walk")
eq(p.s.forceRun, false, "a force run left on is turned off by walk")
eq(body.drive.aim, nil, "and the marker")
-- keepSneak (Autopilot's Movement: the former walk never touched sneaking): a crouch the player made is kept through
-- run, aim and walk, and nothing is crouched that was not; "sneak" still crouches.
p.s.sneaking = true
Control.gait(body, "defense", "run", true)
eq(p.s.sneaking, true, "keepSneak: a run leaves a crouching survivor crouched")
eq(p.s.forceRun, true, "and runs")
Control.gait(body, "defense", "aim", true)
Control.gait(body, "defense", "walk", true)
eq(p.s.sneaking, true, "so do aim and walk")
p.s.sneaking = false
Control.gait(body, "defense", "walk", true)
eq(p.s.sneaking, false, "and a standing one stays standing")
Control.gait(body, "defense", "sneak", true)
eq(p.s.sneaking, true, "sneak crouches with keepSneak too")
Control.gait(body, "defense", "walk")
eq(p.s.sneaking, false, "without keepSneak, walk stands it up as before")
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

-- a claim made again keeps what the holder set unless it says otherwise ----------------------------------------------
body = fresh()
Control.claim(body, "defense", "defense", "fighting", { clears = true })
Control.claim(body, "defense", "defense", "still fighting")
eq(Control.owner(body).clears, true, "refreshing the reason keeps the right to clear the queue")
Control.claim(body, "defense", "defense", "calm", { clears = false })
eq(Control.owner(body).clears, false, "and it can be turned off")

-- a claim lapses when its holder stops renewing -------------------------------------------------------------------------
body, p = fresh()
Control.claim(body, "autopilot", "care", "yoga")
Control.move(body, "autopilot", { dx = 1, dy = 0 })
clock.ms = clock.ms + 59999
eq(Control.owner(body).module, "autopilot", "a minute is the most it holds without a word")
eq(Control.move(body, "autopilot", { dx = 1, dy = 0 }), true, "a write renews it")
clock.ms = clock.ms + 59999
eq(Control.renew(body, "autopilot"), true, "renew keeps it")
clock.ms = clock.ms + 59999
eq(Control.claim(body, "autopilot", "care", "yoga"), true, "a claim made again renews it")
clock.ms = clock.ms + 60000
eq(Control.owner(body), nil, "a holder that stopped renewing no longer holds the body")
eq(p.s.autoWalk, false, "and what it wrote is undone")
eq(Control.claim(body, "logistics", "jobs", "hauling"), true, "so a lower claim can have it")
eq(Control.renew(body, "autopilot"), false, "the lapsed holder cannot renew")
Control.claim(body, "defense", "defense", "short", { ttlMs = 1000 })
clock.ms = clock.ms + 1000
eq(Control.owner(body), nil, "a claim's own lifetime")
Control.release(body, "logistics")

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

-- Auto All starts after a module already holds the body: the module is revoked and its writes undone -----------------
do
    local eb, ep = fresh({ num = 2 })
    Control.claim(eb, "autopilot", "care", "walk")
    Control.move(eb, "autopilot", { dx = 1, dy = 0 })
    Control.gait(eb, "autopilot", "run")
    eq(ep.s.autoWalk, true, "walking before the other automation starts")
    AutoAll = { tasks = { [2] = { kind = "exercise" } }, isRunning = function() return true end }
    local moved, holder = Control.move(eb, "autopilot", { dx = 1, dy = 0 })
    eq(moved, false, "its move is refused once Auto All drives")
    eq(ep.s.autoWalk, false, "the walk it had is off")
    eq(ep.s.forceRun, false, "and the gait")
    eq(Control.owner(eb), nil, "and it no longer holds the body")
    eq(Control.gait(eb, "autopilot", "run"), false, "nor can it set a gait")
    AutoAll = nil
    Control.claim(eb, "player", "input", "keys")
    AutoAll = { tasks = { [2] = { kind = "exercise" } }, isRunning = function() return true end }
    eq(Control.owner(eb).module, "player", "the player's own claim is not revoked")
    AutoAll = nil
    Control.release(eb, "player")
end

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
