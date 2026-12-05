-- Safety/Threat end to end over a world double: the picture a body gets from Sense.snapshot and Assess, its refresh
-- interval, the per-body memory, the level and the zombies the survivor has in sight. Expected values are worked by
-- hand from the game's facts: a "slow1" zombie goes 0.4687 tiles a second (GameFacts.speeds.walk), the reach is 1.05,
-- the levels are Defense's (critical: one at hand or contact within 1.5 s; danger under 4.5 s; threat with a pursuer).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/safety/double.lua")) or assert(loadfile("tests/core/safety/double.lua"))()
local eq, check = S.eq, S.check

local clock = S.clock(1000000)
local Body = S.fresh "SecondNature/Core/Body/Body"
local Threat = S.fresh "SecondNature/Core/Safety/Threat"

local function near(actual, expected, eps, message)
    check(math.abs(actual - expected) <= eps, message .. ": expected " .. expected .. ", got " .. tostring(actual))
end

-- A shambler 7 tiles east on the survivor, an idle one 12 tiles off, one far off in sight but not after it.
local function scene()
    local w = D.world()
    local chaser = D.zombie({ x = 7, y = 0, target = w.player })
    local idler = D.zombie({ x = 12, y = 3, state = "ZombieIdleState" })
    local far = D.zombie({ x = 20, y = 0, state = "ZombieIdleState" })
    w.zombies = { chaser, idler, far }
    w.spotted = { chaser, far }
    return w, chaser, idler, far
end

-- The picture: a pursuer 7 tiles off at 0.4687 tiles/s is (7 - 1.05) / 0.4687 = 12.69 s from contact: a threat, not a danger.
do
    local w = scene()
    local body = Body.of(w.player)
    local summary, snap = Threat.picture(body)
    check(summary and snap, "a picture comes back")
    eq(#snap.zeds, 3, "every zombie the client knows")
    eq(#snap.allZeds, 3, "and all of them on every floor")
    eq(#summary.engaged, 1, "one pursuer")
    near(summary.minTtc, (7 - 1.05) / 0.4687, 1e-6, "time to contact of the pursuer")
    eq(summary.level, Threat.THREAT, "a pursuer far off is a threat")
    local level, name = Threat.level(body)
    eq(level, 2, "level number")
    eq(name, "threat", "level name")
    eq(summary.nearest, 7, "the nearest zombie of any kind")
    eq(summary.horde, 3, "the standing zombies counted by bearing")
    eq(snap.zeds[1].activity, "chase", "what the pursuer is doing about the survivor")
    eq(snap.zeds[2].activity, "idle", "one that has not noticed it")
    eq(snap.zeds[1].dist, 7, "its distance")
    eq(snap.zeds[1].class, 3, "a slow walk type is a shambler")
    S.pass("a body's picture: pursuers, time to contact, level")
end

-- Which the survivor has seen: the engine's spotted list, the field the map's sightings take.
do
    local w, chaser, idler, far = scene()
    local body = Body.of(w.player)
    local seen = Threat.spotted(body)
    eq(#seen, 2, "two are in sight")
    eq(seen[1].id, chaser, "the pursuer")
    eq(seen[2].id, far, "the one far off")
    local _, snap = Threat.picture(body)
    eq(snap.zeds[2].spotted, false, "one not in the list is not spotted")
    eq(snap.zeds[1].seen, 0, "`seen` stays the time the zombie has watched its target")
    far.isFakeDead = function() return true end
    Threat.picture(body, { force = true })
    eq(#Threat.spotted(body), 1, "a zombie playing dead is not a sighting")
    S.pass("spotted zombies")
end

-- The interval: 0.2 s of wall clock, however many callers ask; a forced refresh; a pause keeps the last picture.
do
    local w = scene()
    local body = Body.of(w.player)
    local first = Threat.picture(body)
    clock.ms = clock.ms + 150
    eq(Threat.picture(body), first, "within 0.2 s the same summary")
    clock.ms = clock.ms + 60
    check(Threat.picture(body) ~= first, "past 0.2 s a new one")
    local second = Threat.picture(body)
    eq(Threat.picture(body, { force = true }) ~= second, true, "force refreshes at once")
    local third = Threat.picture(body)
    clock.paused = true
    clock.ms = clock.ms + 1000
    eq(Threat.picture(body), third, "paused: the last picture stays")
    clock.paused = false
    check(Threat.picture(body) ~= third, "unpaused: refreshed")
    S.pass("the picture refreshes on the think interval")
end

-- One at hand is critical; one down is no pursuer; levels calm (nothing), aware (one in the sight radius, not after it).
do
    local w = D.world()
    local body = Body.of(w.player)
    eq(Threat.level(body), Threat.CALM, "no zombies is calm")
    w.zombies = { D.zombie({ x = 12, y = 0, state = "ZombieIdleState" }) }
    clock.ms = clock.ms + 300
    eq(Threat.level(body), Threat.AWARE, "an idle one within sight is aware")
    w.zombies = { D.zombie({ x = 1.5, y = 0, target = w.player }) }
    clock.ms = clock.ms + 300
    eq(Threat.level(body), Threat.CRITICAL, "one at hand (within reach 1.05 + 0.5) is critical")
    -- 3 tiles off at 0.4687 tiles/s: (3 - 1.05) / 0.4687 = 4.16 s, under 4.5: danger.
    w.zombies = { D.zombie({ x = 3, y = 0, target = w.player }) }
    clock.ms = clock.ms + 300
    eq(Threat.level(body), Threat.DANGER, "contact within 4.5 s is danger")
    S.pass("levels calm to critical")
end

-- A dead survivor has no picture; each body keeps its own memory and learned speeds; forgetting starts afresh.
do
    local w = scene()
    local body = Body.of(w.player)
    check(Threat.picture(body), "alive")
    w.dead = true
    clock.ms = clock.ms + 300
    eq(Threat.picture(body), nil, "dead")
    eq(Threat.level(body), Threat.CALM, "and calm")
    local w2 = scene()
    local other = Body.of(w2.player)
    check(Threat.memory(body) ~= Threat.memory(other), "two bodies, two memories")
    Threat.memory(body).model:observeZombie(3, 1.5)
    near(Threat.memory(other).model.zombie[3], 0.6446, 1e-4, "another body's learned speeds are untouched")
    local before = Threat.memory(body)
    Threat.forget(body)
    check(Threat.memory(body) ~= before, "forget starts afresh")
    eq(Threat.picture(nil), nil, "no body, no picture")
    S.pass("per-body memory")
end

print("PASS core/safety/threat")
