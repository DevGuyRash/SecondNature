-- Safety/Danger: the answers Autopilot's Danger gave (fire, chasing or very close: engaged; visible: wary; else clear,
-- with its reasons), taken from the game's counts, and the same answers from a fresh Threat picture; Autopilot's outdoor
-- quiet memory. The thresholds are the engine's (IsoPlayer.updateLOS: chasers within 10 tiles, "very close" under 3,
-- "visible" under 7 in the same room), worked by hand.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/safety/double.lua")) or assert(loadfile("tests/core/safety/double.lua"))()
local eq, check = S.eq, S.check

local clock = S.clock(1000000)
local Body = S.fresh "SecondNature/Core/Body/Body"
local Threat = S.fresh "SecondNature/Core/Safety/Threat"
local Danger = S.fresh "SecondNature/Core/Safety/Danger"

local function answer(body)
    local level, reason = Danger.read(body)
    return level .. "|" .. tostring(reason)
end

-- The game's counts, as Java Integers.
do
    local w = D.world()
    local body = Body.of(w.player)
    eq(answer(body), "clear|nil", "nothing about")
    w.stats = D.stats(0, 0, 1)
    eq(answer(body), "wary|zombies are nearby", "one in sight is wary")
    w.stats = D.stats(0, 1, 1)
    eq(answer(body), "engaged|zombies are nearby", "one very close is engaged")
    w.stats = D.stats(1, 0, 0)
    eq(answer(body), "engaged|zombies are after the survivor", "a chaser is engaged, and named before the close ones")
    w.stats = D.stats(1, 1, 1)
    eq(answer(body), "engaged|zombies are after the survivor", "chasing wins")
    w.player.isOnFire = function() return true end
    w.stats = D.stats(0, 0, 0)
    eq(answer(body), "engaged|the survivor is on fire", "fire is engaged, whatever the counts")
    eq(Danger.read(nil), "clear", "no body is clear")
    S.pass("Danger.read from the game's counts")
end

-- Bleeding is a wound to treat, not a danger.
do
    local w = D.world({ bleeding = D.int(2) })
    local body = Body.of(w.player)
    eq(Danger.bleeding(body), true, "a bleeding part")
    eq(Danger.bleeding(Body.of(D.world().player)), false, "none bleeding")
    eq(answer(body), "clear|nil", "and still clear")
    S.pass("Danger.bleeding")
end

-- From a fresh Threat picture: the counts say nothing, the picture does.
do
    local w = D.world()
    local body = Body.of(w.player)
    local chaser = D.zombie({ x = 9, y = 0, target = w.player })
    w.zombies, w.spotted = { chaser }, {}
    Threat.picture(body)
    eq(answer(body), "engaged|zombies are after the survivor", "a chaser within 10 tiles, from the picture")
    chaser.getX = function() return 11 end
    clock.ms = clock.ms + 300
    Threat.picture(body)
    eq(answer(body), "clear|nil", "one at 11 tiles is no chaser yet, and not in sight")
    local close = D.zombie({ x = 2.5, y = 0, state = "ZombieIdleState" })
    w.zombies, w.spotted = { close }, { close }
    clock.ms = clock.ms + 300
    Threat.picture(body)
    eq(answer(body), "engaged|zombies are nearby", "one in sight under 3 tiles is very close")
    local sighted = D.zombie({ x = 6.5, y = 0, state = "ZombieIdleState" })
    w.zombies, w.spotted = { sighted }, { sighted }
    clock.ms = clock.ms + 300
    Threat.picture(body)
    eq(answer(body), "wary|zombies are nearby", "one in sight under 7 tiles in the same room is wary")
    local unseen = D.zombie({ x = 6.5, y = 0, state = "ZombieIdleState" })
    w.zombies, w.spotted = { unseen }, {}
    clock.ms = clock.ms + 300
    Threat.picture(body)
    eq(answer(body), "clear|nil", "one not in sight is not")
    local indoors = D.zombie({ x = 6.5, y = 0, state = "ZombieIdleState", square = D.square({ room = {} }) })
    w.zombies, w.spotted = { indoors }, { indoors }
    clock.ms = clock.ms + 300
    Threat.picture(body)
    eq(answer(body), "clear|nil", "one in sight in another room is not")
    -- An old picture is not asked: the counts answer again.
    clock.ms = clock.ms + 1500
    w.stats = D.stats(0, 0, 1)
    eq(answer(body), "wary|zombies are nearby", "a picture older than a second gives way to the counts")
    S.pass("Danger.read from a Threat picture")
end

-- Autopilot's quiet memory: nothing seen or heard since first watched; a zombie within 15 tiles is heard, one in sight
-- seen; a stretch unwatched for over 15 s credits nothing.
do
    local w = D.world()
    local body = Body.of(w.player)
    local t0 = clock.ms
    eq(Danger.quietFor(body, t0), 0, "first watched: no quiet yet")
    eq(Danger.quietFor(body, t0 + 5000), 5000, "five quiet seconds")
    local ear = D.zombie({ x = 14, y = 0, state = "ZombieIdleState" })
    w.zombies = { ear }
    eq(Danger.quietFor(body, t0 + 6000), 0, "a zombie within 15 tiles is heard")
    eq(Danger.near(body), false, "but it is not near (8)")
    eq(Danger.quietFor(body, t0 + 6500), 500, "looked at once a second at most: counted from the last look's")
    w.zombies = {}
    eq(Danger.quietFor(body, t0 + 8000), 2000, "gone: quiet counts from the last time it was heard")
    w.stats = D.stats(0, 0, 1)
    eq(Danger.quietFor(body, t0 + 9000), 0, "one in sight is seen")
    eq(Danger.near(body), true, "and near")
    w.stats = D.stats(0, 0, 0)
    local far = D.zombie({ x = 16, y = 0 })
    w.zombies = { far }
    eq(Danger.quietFor(body, t0 + 10000), 1000, "16 tiles is not heard")
    eq(Danger.within(body, 15), 0, "within counts the loaded zombies")
    w.zombies = { D.zombie({ x = 3, y = 4 }), D.zombie({ x = 3, y = 4, z = 2 }), D.zombie({ x = 3, y = 4, dead = true }) }
    eq(Danger.within(body, 5), 1, "exactly 5 tiles counts; two floors up and a dead one do not")
    w.zombies = {}
    eq(Danger.quietFor(body, t0 + 10500 + 20000), 0, "unwatched for 20 s: that stretch says nothing")
    eq(Danger.quietFor(body, t0 + 10500 + 23000), 3000, "and quiet counts again from there")
    Danger.forget(body)
    eq(Danger.quietFor(body, t0 + 60000), 0, "forgotten: first watched again")
    S.pass("Danger.quietFor")
end

print("PASS core/safety/danger")
