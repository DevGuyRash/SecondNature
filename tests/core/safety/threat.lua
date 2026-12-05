-- Safety/Threat end to end over a world double: the picture a body gets from Sense and Assess, refreshed only when asked,
-- at most once an interval, in slices; what it costs with 200 zombies loaded (issue 264); Defense's options applied to
-- every refresh; the zombies in sight read directly. Expected values are worked by hand from the game's facts: a "slow1"
-- zombie goes 0.4687 tiles a second (GameFacts.speeds.walk), the reach is 1.05, the levels are Defense's (critical: one
-- at hand or contact within 1.5 s; danger under 4.5 s; threat with a pursuer).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/safety/double.lua")) or assert(loadfile("tests/core/safety/double.lua"))()
local eq, check = S.eq, S.check

local game = S.game()
local paused = false
isGamePaused = function() return paused end
S.fresh "SecondNature/Core/Runtime/Log"
local Work = S.fresh "SecondNature/Core/Runtime/Work"
local Body = S.fresh "SecondNature/Core/Body/Body"
local Threat = S.fresh "SecondNature/Core/Safety/Threat"

local function near(actual, expected, eps, message)
    check(math.abs(actual - expected) <= eps, message .. ": expected " .. expected .. ", got " .. tostring(actual))
end

-- What reading one near zombie in full may cost in game calls (the budget this design holds it to; measured at the end).
local MAX_READ = 60

local function scene()
    local w = D.world()
    local chaser = D.zombie({ x = 7, y = 0, target = w.player })
    local idler = D.zombie({ x = 12, y = 3, state = "ZombieIdleState" })
    local far = D.zombie({ x = 20, y = 0, state = "ZombieIdleState" })
    w.zombies = { chaser, idler, far }
    w.spotted = { chaser, far }
    return w, chaser, idler, far
end

-- Sightings are the engine's spotted list read directly: no picture, no memory, none of the heavy code loaded; a list
-- the engine does not give is logged once, not read as "nothing in sight".
do
    local w, chaser, _, far = scene()
    local body = Body.of(w.player)
    D.calls = 0
    local seen = Threat.spotted(body)
    eq(#seen, 2, "two are in sight")
    eq(seen[1].id, chaser, "the pursuer")
    eq(seen[1].x, 7, "where it is")
    eq(seen[2].id, far, "the one far off")
    -- 1 for the list; per zombie: instanceof is a global, isDead, isFakeDead, then getX, getY, getZ for the entry.
    eq(D.calls, 1 + 1 + 2 * (2 + 3) + 0 + 2, "a handful of calls: the list, its size and each zombie's few reads")
    eq(body.threat, nil, "no memory made for it")
    eq(package.loaded["SecondNature/Core/Safety/Sense"], nil, "the snapshot code is not loaded for it")
    far.isFakeDead = function() return true end
    eq(#Threat.spotted(body), 1, "a zombie playing dead is not a sighting")
    w.spottedFails = true
    eq(#Threat.spotted(body), 0, "an engine that gives no list gives none")
    Threat.spotted(body)
    local said = 0
    for _, line in ipairs(game.console) do if line:find("safety:spotted", 1, true) then said = said + 1 end end
    eq(said, 1, "and says so once")
    S.pass("spotted zombies, read directly")
end

-- The picture: a pursuer 7 tiles off at 0.4687 tiles/s is (7 - 1.05) / 0.4687 = 12.69 s from contact: a threat, not a danger.
do
    local w = scene()
    local body = Body.of(w.player)
    local summary, snap = Threat.picture(body)
    check(summary and snap, "a picture comes back")
    eq(#snap.zeds, 3, "every zombie that matters")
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
    eq(snap.zeds[1].class, 3, "a slow walk type is a shambler")
    eq(snap.zeds[1].spotted, true, "in the engine's spotted list")
    eq(snap.zeds[2].spotted, false, "not in it")
    eq(snap.zeds[1].seen, 0, "`seen` stays the time the zombie has watched its target")
    S.pass("a body's picture: pursuers, time to contact, level")
end

-- Refreshed only when asked, at most once an interval (0.2 s), whoever asks; a pause keeps the last picture.
do
    local w = scene()
    local body = Body.of(w.player)
    local first = Threat.picture(body)
    game.now = game.now + 150
    eq(Threat.picture(body), first, "within 0.2 s the same summary")
    game.now = game.now + 60
    local second = Threat.picture(body)
    check(second ~= first, "past 0.2 s a new one")
    D.calls = 0
    game.now = game.now + 1000
    eq(D.calls, 0, "and nothing was read while nobody asked")
    paused = true
    eq(Threat.picture(body), second, "paused: the last picture stays")
    paused = false
    check(Threat.picture(body) ~= second, "unpaused: refreshed")
    S.pass("the picture refreshes when asked, once an interval")
end

-- 200 zombies loaded (issue 264): the far unaware ones cost six calls each (the list entry and five reads) and are only counted; the near ones are read
-- in full, at most Sense.MAX_FULL; the summary still counts the whole horde.
do
    local function crowd(near, far)
        local w = D.world()
        for i = 1, near do w.zombies[#w.zombies + 1] = D.zombie({ x = 3 + i * 0.4, y = 2, state = "ZombieIdleState" }) end
        for i = 1, far do w.zombies[#w.zombies + 1] = D.zombie({ x = 40 + i * 0.5, y = -10, state = "ZombieIdleState" }) end
        return w
    end
    local function cost(w)
        local body = Body.of(w.player)
        game.now = game.now + 1000
        D.calls = 0
        local summary, snap = Threat.picture(body)
        return D.calls, summary, snap
    end
    local base = cost(crowd(10, 0))
    local calls, summary, snap = cost(crowd(10, 190))
    eq(calls - base, 6 * 190, "each far zombie costs six calls (the list entry, dead, x, y, floor, target) and no more")
    eq(#snap.zeds, 10, "only the near ones are read in full")
    eq(snap.far.count, 190, "the far ones are counted")
    eq(summary.horde, 200, "the horde counts them all")
    eq(summary.nearest, math.sqrt(3.4 ^ 2 + 2 ^ 2), "the nearest is still the nearest")
    local twenty = cost(crowd(20, 0))
    local each = (twenty - base) / 10
    check(each <= MAX_READ, "a near zombie is read in at most " .. MAX_READ .. " calls: " .. each)
    -- A crowd all near: 150 within 30 tiles. Sixty are read, the rest counted, and the cost is bounded.
    local calls2, summary2, snap2 = cost(crowd(150, 0))
    eq(#snap2.zeds, 60, "at most Sense.MAX_FULL are read in full")
    eq(summary2.horde, 150, "the rest still counted")
    check(calls2 <= 150 * 6 + 60 * MAX_READ + base, "bounded: " .. calls2)
    -- A pursuer far off that targets the survivor is read in full whatever its distance.
    local w = crowd(0, 20)
    w.zombies[1].opts.target = w.player
    local _, _, snap3 = cost(w)
    eq(#snap3.zeds, 1, "one targeting the survivor is read in full")
    eq(snap3.far.count, 19, "the others counted")
    S.pass("a 200-zombie world costs a bounded number of calls")
end

-- A refresh is a job of slices: no frame spends more than the front budget and a slice, the last whole picture is served
-- meanwhile, and the new one arrives once it is whole.
do
    local w = D.world()
    for i = 1, 200 do
        w.zombies[#w.zombies + 1] = D.zombie({ x = 2 + (i % 25), y = math.floor(i / 25) - 4, state = "ZombieIdleState" })
    end
    local body = Body.of(w.player)
    game.now = game.now + 1000
    local first = Threat.picture(body)
    check(first, "the first picture")
    while Work.busy() do Work.tick(10, 4) end
    D.onCall = function() game.now = game.now + 0.02 end -- a Java call costs 20 microseconds here
    game.now = game.now + 1000
    local old = Threat.picture(body)
    eq(old, first, "while the refresh is under way the last whole picture is served")
    local frames, worst = 0, 0
    while Threat.picture(body) == first do
        local from = game.now
        Work.tick(10, 4)
        worst = math.max(worst, game.now - from)
        frames = frames + 1
        check(frames < 200, "the refresh finishes")
    end
    D.onCall = nil
    check(frames > 1, "the refresh took more than one frame: " .. frames)
    check(worst <= 10 + Threat.SLICE_MS + 1, "no frame spent more than its budget and a slice: " .. worst .. " ms")
    S.pass("a refresh is sliced across frames within the budget")
end

-- Levels calm to critical.
do
    local w = D.world()
    local body = Body.of(w.player)
    game.now = game.now + 1000
    eq(Threat.level(body), Threat.CALM, "no zombies is calm")
    w.zombies = { D.zombie({ x = 12, y = 0, state = "ZombieIdleState" }) }
    game.now = game.now + 300
    eq(Threat.level(body), Threat.AWARE, "an idle one within sight is aware")
    w.zombies = { D.zombie({ x = 1.5, y = 0, target = w.player }) }
    game.now = game.now + 300
    eq(Threat.level(body), Threat.CRITICAL, "one at hand (within reach 1.05 + 0.5) is critical")
    -- 3 tiles off at 0.4687 tiles/s: (3 - 1.05) / 0.4687 = 4.16 s, under 4.5: danger.
    w.zombies = { D.zombie({ x = 3, y = 0, target = w.player }) }
    game.now = game.now + 300
    eq(Threat.level(body), Threat.DANGER, "contact within 4.5 s is danger")
    S.pass("levels calm to critical")
end

-- Defense's options live on the body's memory and apply to every refresh, whoever triggers it: a plain caller inside the
-- interval after a Defense caller gets the arming fields, and so does a plain caller's own refresh.
do
    local w = scene()
    local body = Body.of(w.player)
    Threat.options(body, { arming = true })
    game.now = game.now + 1000
    local plain = Threat.picture(body) -- a plain caller's refresh
    check(plain.armTtc ~= nil, "armed: the arming arrival is there for a plain caller too")
    check(Threat.picture(body).armTtc ~= nil, "and within the interval")
    D.calls = 0
    Threat.spotted(body)
    check(Threat.picture(body) == plain, "a light reader asks for nothing")
    game.now = game.now + 300
    check(Threat.level(body) == Threat.THREAT and Threat.picture(body).armTtc ~= nil, "the next plain refresh still arms")
    local w2 = scene()
    local other = Body.of(w2.player)
    check(Threat.picture(other).armTtc == nil, "a body with no options is not armed")
    Threat.options(body, nil)
    game.now = game.now + 300
    check(Threat.picture(body).armTtc == nil, "cleared options clear it")
    S.pass("Defense's options apply to every refresh")
end

-- A refuge holds on its own floor: with it the summary leaves out zombies on other floors (allZeds keeps them); once the
-- survivor is on another floor it no longer applies.
do
    local w = D.world()
    local up = D.zombie({ x = 4, y = 0, z = 1, state = "ZombieIdleState" })
    local here = D.zombie({ x = 6, y = 0, state = "ZombieIdleState" })
    w.zombies = { up, here }
    local body = Body.of(w.player)
    Threat.options(body, { refuge = 0 })
    game.now = game.now + 1000
    local _, snap = Threat.picture(body)
    eq(#snap.zeds, 1, "the refuge on this floor leaves the other floor out")
    eq(#snap.allZeds, 2, "and keeps it in allZeds")
    w.z = 1
    game.now = game.now + 300
    _, snap = Threat.picture(body)
    eq(#snap.zeds, 2, "on another floor the refuge is over: every zombie counts")
    S.pass("refuge ends with the floor")
end

-- A picture is stamped when a refresh completes: failed refreshes leave it old; the retry waits out the interval.
do
    local w = scene()
    local body = Body.of(w.player)
    game.now = game.now + 1000
    local good = Threat.picture(body)
    local failures = 0
    local was = w.player.getInventoryWeight
    w.player.getInventoryWeight = function() failures = failures + 1 error("the game cannot say") end
    for _ = 1, 3 do
        game.now = game.now + 300
        eq(Threat.picture(body), good, "a failed refresh leaves the last picture")
    end
    check(failures >= 3, "each was tried")
    local age = Threat.age(body)
    check(age >= 900, "and the picture is as old as it is: " .. tostring(age))
    game.now = game.now + 50
    eq(failures, 3, "a retry waits out the interval")
    Threat.picture(body)
    eq(failures, 3, "still not due")
    w.player.getInventoryWeight = was
    game.now = game.now + 300
    check(Threat.picture(body) ~= good, "when the game answers again, a new picture")
    check(Threat.age(body) < 100, "and a young one")
    S.pass("a picture is stamped on completion")
end

-- A dead survivor has no picture; each body keeps its own memory and learned speeds; forgetting starts afresh.
do
    local w = scene()
    local body = Body.of(w.player)
    game.now = game.now + 1000
    check(Threat.picture(body), "alive")
    w.dead = true
    game.now = game.now + 300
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

-- The game's list changes between slices (a zombie dies, one is unloaded): the scan reads its size again each look and is not
-- lost; its sorting and its room are slices of the job too (the second review: an out-of-bounds abort, a sort in one go, and
-- a pursuer behind a shut door priced as adjacent).
do
    local Sense = require "SecondNature/Core/Safety/Sense"
    local w = D.world()
    for i = 1, 90 do w.zombies[#w.zombies + 1] = D.zombie({ x = 3 + i * 0.2, y = 2, state = "ZombieIdleState" }) end
    local body = Body.of(w.player)
    local job = Sense.snapshotJob(w.player, Threat.memory(body))
    local steps, done, shrunk = 0, false, false
    local phases = {}
    while not done and steps < 5000 do
        steps = steps + 1
        done = job.step(function() return true end)    -- one unit a slice
        phases[job.phase] = true
        if steps == 3 and not shrunk then
            shrunk = true
            while #w.zombies > 10 do table.remove(w.zombies) end   -- the list the job holds is the same table
        end
    end
    check(done, "the job finishes after the list shrank")
    check(job.result and #job.result.zeds <= 10, "what is no longer there is not read: " .. tostring(job.result and #job.result.zeds))
    check(phases.choose or phases.room or phases.read, "it went on through its phases")

    -- A crowd past MAX_FULL sorts in slices (no slice does all of it): the sort is its own phase.
    local w2 = D.world()
    for i = 1, 150 do w2.zombies[#w2.zombies + 1] = D.zombie({ x = 3 + i * 0.1, y = 2, state = "ZombieIdleState" }) end
    local job2 = Sense.snapshotJob(w2.player, Threat.memory(Body.of(w2.player)))
    local sawChoose, total = false, 0
    repeat
        total = total + 1
        local finished = job2.step(function() return true end)
        if job2.phase == "choose" then sawChoose = true end
        if finished then break end
    until total > 20000
    check(sawChoose, "choosing the nearest is a phase of its own")
    check(total > 60 + 150, "and the job took many slices: " .. total)

    -- The room: the job asks Sense.shutJob before it reads a zombie, so one outside a shut room is priced by what holds it.
    local w3 = D.world()
    w3.zombies = { D.zombie({ x = 3, y = 0, target = w3.player }) }
    local asked = false
    local original = Sense.shutJob
    Sense.shutJob = function()
        asked = true
        return { shut = { inside = function() return false end, entries = {}, squares = {} }, step = function() return true end }
    end
    local job3 = Sense.snapshotJob(w3.player, Threat.memory(Body.of(w3.player)))
    job3.step(nil)
    Sense.shutJob = original
    check(asked, "the room was looked at")
    eq(job3.result.me.shut ~= nil, true, "the survivor is shut in")
    eq(job3.result.zeds[1].shutOut, true, "and the zombie outside it is shut out")
    S.pass("the scan survives a changing list and reads the room")
end

S.pass("core/safety/threat")
