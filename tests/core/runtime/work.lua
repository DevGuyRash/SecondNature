-- Runtime/Work with a hand-moved millisecond clock: each step costs a stated number of milliseconds, and the expected
-- step counts are worked by hand from the budgets in the contract.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
S.game()
local LOG = "SecondNature/Core/Runtime/Log"
-- Lines the real Log kept in memory for a logger, counted by a needle.
local function count(id, needle, Log)
    return #Log.module(id):recent(1000, needle)
end
local function faults(Log, id, site)
    local n = 0
    for _, line in ipairs(Log.module(id):recent(1000, "site=" .. site)) do
        if line:find(" guard.fault ", 1, true) then n = n + 1 end
    end
    return n
end
local Log = S.fresh(LOG)
local game = S.clock(5000)
local eq, check = S.eq, S.check

local function fresh()
    S.fresh "SecondNature/Core/Runtime/Clock"
    return S.fresh "SecondNature/Core/Runtime/Work"
end

-- A job of `total` steps costing `cost` ms each; `counter.n` is the steps run.
local function steps(total, cost)
    local counter = { n = 0 }
    counter.step = function()
        counter.n = counter.n + 1
        game.ms = game.ms + cost
        return counter.n >= total
    end
    return counter
end

-- add: background work runs only on ticks, within the back budget, and ends with `done` and one log line.
local Work = fresh()
local a, finished = steps(10, 1), 0
Work.add("index", a.step, function() finished = finished + 1 end)
eq(a.n, 0, "nothing runs until a tick")
check(Work.busy("index") and Work.busy(), "busy by name and at all")
Work.tick(15, 4)
eq(a.n, 4, "a 4 ms back budget at 1 ms a step: four steps")
Work.tick(15, 4)
eq(a.n, 8, "the next frame: four more")
eq(finished, 0, "not done yet")
Work.tick(15, 4)
eq(a.n, 10, "the last two steps")
eq(finished, 1, "done ran once")
check(not Work.busy("index") and not Work.busy(), "no longer busy")
eq(count("work", " I job ", Log), 1, "a background job's end is logged once")
Work.tick(15, 4)
eq(finished, 1, "and it is not run again")

-- routine: the same, but its end is not logged.
Work = fresh()
local before = count("work", " I job ", Log)
local r = steps(1, 0)
Work.routine("save", r.step)
Work.tick(15, 4)
eq(r.n, 1, "routine ran")
eq(count("work", " I job ", Log), before, "a routine's end is not logged")

-- now: the first slice runs at once, 3 ms of it; the rest waits in the front lane and runs on ticks, ahead of background.
Work = fresh()
local bg = steps(5, 1)
Work.add("bg", bg.step)
local w = steps(20, 1)
Work.endFrame()
Work.now("search", w.step)
eq(w.n, 3, "a first slice of 3 ms is run inside the call")
Work.tick(10, 4)
eq(w.n, 10, "the tick has what the frame has left of its 10 ms: 3 spent, 7 more")
eq(bg.n, 0, "background waits while a front job does")
Work.endFrame()
Work.tick(10, 4)
eq(w.n, 20, "a new frame: ten more steps, done")
check(not Work.busy("search"), "front job finished")
Work.endFrame()
Work.tick(10, 4)
eq(bg.n, 4, "background gets its 4 ms once the front lane is empty")

-- now: a job that finishes inside its first slice runs `done` at once and never waits.
Work = fresh()
local quick, got = steps(2, 1), nil
Work.now("quick", quick.step, function() got = "done" end)
eq(got, "done", "done ran inside the call")
check(not Work.busy("quick"), "and nothing is left waiting")
eq(count("work", " I job ", Log), 1, "front work's end is not logged (the one line is the earlier background job)")

-- now with the same key replaces an unfinished job, which is never stepped again.
Work = fresh()
local old, new = steps(100, 1), steps(100, 1)
local cancelled = 0
Work.add("held", old.step, nil, nil, function() cancelled = cancelled + 1 end)
Work.cancel("held")
eq(cancelled, 1, "cancel lets go of what the job holds, once")
Work.cancel("held")
eq(cancelled, 1, "and only once")
Work = fresh()
local first, second = steps(100, 1), steps(100, 1)
Work.endFrame()
Work.now("k", first.step)
local ranFirst = first.n
Work.now("k", second.step)
Work.endFrame()
Work.tick(10, 4)
eq(first.n, ranFirst, "the replaced job is not stepped again")
check(second.n > 0, "the new one is")

-- cancelLike removes by prefix and nothing else.
Work = fresh()
local p1, p2, other = steps(9, 0), steps(9, 0), steps(9, 0)
Work.add("route1", p1.step); Work.add("route2", p2.step); Work.add("routing", other.step)
Work.cancelLike("route1")
Work.cancelLike("route2")
check(not Work.busy("route1") and not Work.busy("route2"), "prefixed jobs gone")
check(Work.busy("routing"), "a job that merely begins the same way stays: only the prefix given matches")
Work.cancelLike("rout")
check(not Work.busy(), "a shorter prefix takes them all")

-- A failing step ends its job: `failed` runs, the error is logged, the others carry on.
Work = fresh()
local failedRan, okRan = 0, steps(1, 0)
Work.add("bad", function() error("step bug") end, function() error("must not run") end, function() failedRan = failedRan + 1 end)
Work.add("good", okRan.step)
Work.tick(15, 4)
eq(failedRan, 1, "failed callback ran")
eq(okRan.n, 1, "the next job still ran in the same tick")
eq(faults(Log, "work", "work:bad"), 1, "the fault is logged against the job")
eq(count("work", " W job.failed ", Log), 1, "and its end is a warning")
check(not Work.busy(), "failed job is gone")

-- A job cancelled from inside its own step ends there: no done, and its hold is let go.
Work = fresh()
local released, doneRan, n = 0, 0, 0
Work.add("self", function() n = n + 1; Work.cancel("self"); return false end, function() doneRan = doneRan + 1 end, nil,
    function() released = released + 1 end)
Work.tick(15, 4)
eq(n, 1, "one step")
eq(doneRan, 0, "no done after a cancel")
eq(released, 1, "released once")
check(not Work.busy(), "gone")

-- A job's `done` may ask for more work; it runs and the frame accounting survives it.
Work = fresh()
local chained = steps(2, 1)
Work.endFrame()
Work.add("first", steps(1, 1).step, function() Work.now("second", chained.step) end)
Work.tick(10, 4)
eq(chained.n, 2, "the job started from done ran its first slice")
check(not Work.busy(), "and finished")

-- An onCancel that cancels its own key must not take a neighbour with it.
Work = fresh()
local neighbour = steps(9, 0)
Work.add("first", steps(9, 0).step, nil, nil, function() Work.cancel("first") end)
Work.add("second", neighbour.step)
Work.cancel("first")
check(not Work.busy("first"), "the cancelled job is gone")
check(Work.busy("second"), "its neighbour in the queue is still there")
Work.cancelLike("fir")
check(Work.busy("second"), "and a prefix cancel from the callback side also leaves it")

-- Guard state is per operation, not per numbered job: eight failures of "menu1".."menu8" rest "work:menu".
Work = fresh()
local menuRuns = 0
for i = 1, 8 do
    Work.add("menu" .. i, function() menuRuns = menuRuns + 1; error("menu bug") end)
end
Work.tick(15, 50)
eq(menuRuns, 8, "eight failing jobs ran")
check(Log.resting("work:menu"), "the operation rests under one stable name")
Work.add("menu9", function() menuRuns = menuRuns + 1; return true end)
Work.tick(15, 50)
eq(menuRuns, 8, "the next numbered job of that operation waits out the rest")

-- finish runs a step to its end at once.
local f = steps(7, 1)
fresh().finish(f.step)
eq(f.n, 7, "finish steps to the end")

-- slice: never true on the first call; looks at the clock only every `every` calls; true for good once the time is spent.
Work = fresh()
local over = Work.slice(2)
eq(over(), false, "the first call is never true")
game.ms = game.ms + 5
eq(over(), true, "call 2 looks at the clock: 5 ms is over the default 1 ms")
eq(over(), true, "and it stays true")
local sparse = Work.slice(3)
eq(sparse(), false, "first call")
game.ms = game.ms + 5
eq(sparse(), false, "call 2 does not look at the clock")
eq(sparse(), true, "call 3 does")
local timed = Work.slice(1, 10)
timed()
game.ms = game.ms + 5
eq(timed(), false, "5 ms of a 10 ms slice")
game.ms = game.ms + 5
eq(timed(), true, "10 ms of 10")
local idle = Work.slice(1)
idle()
eq(idle(), false, "no time passed: not over")
S.pass("runtime/work")
