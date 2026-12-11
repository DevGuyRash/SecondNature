-- Safety/Danger: the answers Autopilot's Danger gave (fire, chasing or very close: engaged; visible: wary; else clear,
-- with its reasons), always from the game's three live counts. The double computes those counts by the engine's own
-- rules (read with javap from IsoZombie.postUpdateInternal and IsoPlayer.updateLOS): a zombie targeting the survivor
-- counts as chasing at any distance; a zombie in view under 3 tiles is very close, one playing dead too; one under 7
-- tiles in the survivor's room that is not playing dead is visible. Expected values are worked by hand from those rules.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/safety/double.lua")) or assert(loadfile("tests/core/safety/double.lua"))()
local eq, check = S.eq, S.check

local game = S.game()
isGamePaused = function() return false end
S.fresh "SecondNature/Core/Runtime/Log"
local Work = S.fresh "SecondNature/Core/Runtime/Work"
local Clock = S.fresh "SecondNature/Core/Runtime/Clock"
local Body = S.fresh "SecondNature/Core/Body/Body"
local Threat = S.fresh "SecondNature/Core/Safety/Threat"
local Danger = S.fresh "SecondNature/Core/Safety/Danger"

local function answer(body)
    local level, reason = Danger.read(body)
    return level .. "|" .. tostring(reason)
end

local function zombie(w, opts)
    local z = D.zombie(opts)
    w.zombies[#w.zombies + 1] = z
    return z
end

-- The counts, as Java Integers, by the engine's rules.
do
    local w = D.world()
    local body = Body.of(w.player)
    eq(answer(body), "clear|nil", "nothing about")
    zombie(w, { x = 6, y = 0, state = "ZombieIdleState" })
    eq(answer(body), "wary|zombies are nearby", "one in sight under 7 tiles is wary")
    w.zombies = { D.zombie({ x = 7.5, y = 0, state = "ZombieIdleState" }) }
    eq(answer(body), "clear|nil", "one at 7.5 tiles is not visible")
    w.zombies = { D.zombie({ x = 2.5, y = 0, state = "ZombieIdleState" }) }
    eq(answer(body), "engaged|zombies are nearby", "one in view under 3 tiles is very close")
    w.zombies = { D.zombie({ x = 2.5, y = 0, fakeDead = true }) }
    eq(answer(body), "engaged|zombies are nearby", "one playing dead under 3 tiles is very close too")
    w.zombies = { D.zombie({ x = 5, y = 0, fakeDead = true }) }
    eq(answer(body), "clear|nil", "one playing dead farther off is not visible")
    w.zombies = { D.zombie({ x = 5, y = 0, state = "ZombieIdleState", square = { room = {} } }) }
    eq(answer(body), "clear|nil", "one in sight in another room is not visible")
    w.zombies = { D.zombie({ x = 11, y = 0, target = w.player, state = "ZombieIdleState" }) }
    eq(answer(body), "engaged|zombies are after the survivor", "a hunter 11 tiles off is engaged")
    w.zombies = { D.zombie({ x = 60, y = 0, target = w.player, inView = false, state = "ZombieIdleState" }) }
    eq(answer(body), "engaged|zombies are after the survivor", "and one 60 tiles off, out of sight, in any state")
    w.zombies = { D.zombie({ x = 60, y = 0, target = {} }) }
    eq(answer(body), "clear|nil", "one that targets someone else is not chasing the survivor")
    w.zombies = { D.zombie({ x = 1, y = 0, target = w.player }), D.zombie({ x = 2, y = 0 }) }
    eq(answer(body), "engaged|zombies are after the survivor", "chasing is named before the close ones")
    w.zombies = {}
    w.onFire = true
    eq(answer(body), "engaged|the survivor is on fire", "fire is engaged, whatever the counts")
    w.onFire = false
    eq(Danger.read(nil), "clear", "no body is clear")
    w.stats = D.stats(0, 0, 1)
    eq(answer(body), "wary|zombies are nearby", "the counts are read as the game gives them (Java Integers)")
    S.pass("Danger.read from the game's counts")
end

-- A cached picture makes no difference: the answer is the live counts, with a stale picture, a fresh one, or one that
-- calls a hunter calm.
do
    local w = D.world()
    local body = Body.of(w.player)
    local hunter = zombie(w, { x = 11, y = 0, target = w.player, state = "ZombieIdleState" })
    local before = answer(body)
    game.now = game.now + 1000
    Threat.picture(body)
    eq(answer(body), before, "the same with a picture of the scene")
    eq(before, "engaged|zombies are after the survivor", "and engaged")
    w.zombies = {}
    eq(answer(body), "clear|nil", "the hunter gone: clear at once, whatever the picture still says")
    check(Threat.picture(body), "(the picture is still there)")
    S.pass("Danger.read ignores the picture")
end

-- Bleeding is a wound to treat, not a danger.
do
    local w = D.world({ bleeding = 2 })
    local body = Body.of(w.player)
    eq(Danger.bleeding(body), true, "a bleeding part")
    eq(Danger.bleeding(Body.of(D.world().player)), false, "none bleeding")
    eq(answer(body), "clear|nil", "and still clear")
    S.pass("Danger.bleeding")
end

-- Autopilot's quiet memory: nothing seen or heard since first watched; a zombie within 15 tiles is heard, one in sight
-- seen; a stretch unwatched for over 15 s credits nothing.
do
    local w = D.world()
    local body = Body.of(w.player)
    local t0 = game.now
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
    eq(Danger.within(body, 15), false, "within looks at the loaded zombies")
    w.zombies = { D.zombie({ x = 3, y = 4 }), D.zombie({ x = 3, y = 4, z = 2 }), D.zombie({ x = 3, y = 4, dead = true }) }
    Work.endFrame()
    eq(Danger.within(body, 5), true, "exactly 5 tiles counts; two floors up and a dead one do not")
    -- Around a point (the middle of a walk, a door): 10,0 is sqrt(49 + 16) = 8.06 tiles from 3,4; the floor is still the
    -- survivor's.
    eq(Danger.within(body, 8, 10, 0), false, "8.06 tiles from the point is outside 8")
    eq(Danger.within(body, 9, 10, 0), true, "and inside 9; two floors up and the dead one still do not count")
    eq(Danger.within(body, 1, 3, 4), true, "on the point")
    w.zombies = {}
    eq(Danger.quietFor(body, t0 + 10500 + 20000), 0, "unwatched for 20 s: that stretch says nothing")
    eq(Danger.quietFor(body, t0 + 10500 + 23000), 3000, "and quiet counts again from there")
    Danger.forget(body)
    eq(Danger.quietFor(body, t0 + 60000), 0, "forgotten: first watched again")
    S.pass("Danger.quietFor")
end

-- No list cap: a zombie at entry 650 of 700 loaded ones, two tiles off, is seen near; one pass stops once both answers
-- are known; the near flag can be set by a caller that found one itself (Autopilot's Outdoors.gate).
do
    local w = D.world()
    local body = Body.of(w.player)
    for i = 1, 700 do
        w.zombies[i] = D.zombie({ x = i == 650 and 2 or 50 + i, y = 0, state = "ZombieIdleState" })
    end
    w.stats = D.stats(0, 0, 0)
    local t0 = game.now
    Danger.quietFor(body, t0)
    eq(Danger.near(body), true, "a near zombie past the 600th loaded one")
    eq(Danger.quietFor(body, t0 + 5000), 0, "heard, so no quiet accrues")
    eq(Danger.within(body, 5), true, "and within")
    D.calls = 0
    for i = 1, 700 do w.zombies[i] = D.zombie({ x = i == 3 and 2 or 50 + i, y = 0 }) end
    Danger.forget(body)
    Danger.quietFor(body, t0 + 60000)
    check(D.calls < 80, "a near zombie third in the list ends the pass: " .. D.calls .. " calls")
    local w2 = D.world()
    local calm = Body.of(w2.player)
    Danger.quietFor(calm, t0 + 70000)
    eq(Danger.near(calm), false, "nothing near")
    eq(Danger.near(calm, true), true, "set by a caller")
    eq(Danger.near(calm), true, "and it stays until the next look")
    S.pass("Danger.near and the unlimited scan")
end

-- Danger.first and Danger.within: one walk over every loaded zombie (the one that matters at entry 650 of 700 is found),
-- stopped at the first hit (counted in the list's `get` calls), and asked twice in one frame it walks once; the next
-- frame, or a step of the clock, walks again.
do
    local w = D.world()
    local body = Body.of(w.player)
    local gets = 0
    w.cell.getZombieList = function()
        return { size = function() return #w.zombies end, get = function(_, i) gets = gets + 1 return w.zombies[i + 1] end }
    end
    for i = 1, 700 do w.zombies[i] = D.zombie({ x = i == 650 and 4 or 100 + i, y = 0 }) end
    Work.endFrame()
    eq(Danger.within(body, 6), true, "a zombie four tiles off at entry 650 of 700 is within six tiles")
    eq(gets, 650, "and the walk stopped there: 650 entries read, not 700")
    eq(Danger.within(body, 6), true, "asked again in the same frame")
    eq(gets, 650, "it does not walk again")
    -- Three points in one question: one walk, stopped at the first zombie near any of them.
    gets = 0
    eq(Danger.within(body, 6, 500, 500, 0, 0, 900, 900), true, "near the second of three points")
    eq(gets, 650, "one walk for the three points")
    -- Nothing near: the walk covers the whole list once, and once only in the frame.
    gets = 0
    eq(Danger.within(body, 6, 5000, 5000), false, "nothing near a far point")
    eq(Danger.within(body, 6, 5000, 5000), false, "asked twice")
    eq(gets, 700, "every entry once")
    -- The next frame asks afresh: the zombie has gone.
    w.zombies[650] = D.zombie({ x = 300, y = 0 })
    eq(Danger.within(body, 6), true, "still the frame's answer")
    Work.endFrame()
    eq(Danger.within(body, 6), false, "the next frame looks again")
    -- So does a step of the clock within a frame (a tick that ended no frame).
    w.zombies[650] = D.zombie({ x = 4, y = 0 })
    eq(Danger.within(body, 6), false, "the frame's answer")
    game.now = game.now + 16
    Clock.tick()
    game.now = game.now + 16
    Clock.tick()
    eq(Danger.within(body, 6), true, "a clock step looks again")
    -- Danger.first: the caller's own test, under its own key; whether any awake zombie was listed at all.
    gets = 0
    local seen = 0
    local found, listed = Danger.first(body, "test.far", function(x) seen = seen + 1 return x > 799 end)
    eq(found, w.zombies[700], "the first that passes the test")
    eq(listed, true, "zombies were listed")
    eq(seen, 700, "every awake zombie shown to the test")
    eq(select("#", Danger.first(body, "test.far", function() error("asked twice") end)), 2, "the second ask is kept")
    w.zombies = {}
    Work.endFrame()
    local none, any = Danger.first(body, "test.far", function() return true end)
    eq(none == nil and any == false, true, "an empty list: nothing found, nothing listed")
    S.pass("Danger.first: every loaded zombie, stopped at the first hit, once a frame")
end

-- Danger.counts: the engine's three counts, in the order chasing, very close, visible; `unknown` (0) where the game gives none.
do
    local function stats(chasing, close, visible)
        return {getStats = function() return {getNumChasingZombies = function() return chasing end,
            getNumVeryCloseZombies = function() return close end, getNumVisibleZombies = function() return visible end} end}
    end
    local a, b, c = Danger.counts(stats(3, 2, 1))
    eq(a .. "," .. b .. "," .. c, "3,2,1", "chasing, close, visible")
    a, b, c = Danger.counts({})
    eq(a .. "," .. b .. "," .. c, "0,0,0", "a character with no stats has no counts")
    a, b, c = Danger.counts({}, 1)
    eq(a .. "," .. b .. "," .. c, "1,1,1", "or the count asked for as unknown")
    local reads = 0
    local only = {getStats = function() return {getNumChasingZombies = function() reads = reads + 1 return 4 end,
        getNumVeryCloseZombies = function() error("not asked") end, getNumVisibleZombies = function() error("not asked") end} end}
    eq(Danger.chasing(only), 4, "chasing alone")
    eq(reads, 1, "reads one engine counter, not three")
    eq(Danger.chasing({}, 7), 7, "or the count asked for as unknown")
    S.pass("Danger.counts")
end

S.pass("core/safety/danger")
