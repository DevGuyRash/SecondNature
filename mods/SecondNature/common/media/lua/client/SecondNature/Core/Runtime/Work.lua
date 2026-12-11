-- Work spread over frames. A job is a step function called repeatedly until it returns true. No coroutines: in
-- Kahlua a Java error inside one corrupts pcall. A job that has a long loop slices itself with `Work.slice`.
--   Work.now(key, step, done, failed)           something the player is waiting for; it runs its first slice at once, and
--                                               a new job with the same key replaces an unfinished one
--   Work.add(name, step, done, failed, onCancel) background; `onCancel` lets go of what the job holds open (a file)
--   Work.soon(name, step, done, failed)         waiting plans share the front budget with background indexing
--   Work.routine(name, step, done, failed)      background like add, but its end is not logged; the caller adds it again
--                                               when it wants it to come round (`done` or its own timer)
--   Work.cancel(key) / Work.cancelLike(prefix) / Work.busy([key])
--   Work.tick(frontMs, backMs)                  once a frame (OnTickEvenPaused): front jobs first, background only when no
--                                               front job waits
--   Work.endFrame()                             at the end of drawing (OnPostUIDraw): the next frame begins
--   Work.frame                                  frames begun so far
--   Work.finish(step)                           runs a step to its end now (the game is closing; tests)
--   Work.slice(every[, ms])                     a step's own clock: `over = Work.slice(8)`, then `over()` between units
-- A long loop is a step function run by `Work.add` and `Work.tick(0, 4)`, not a coroutine.
local Log = require "SecondNature/Core/Runtime/Log"
local Clock = require "SecondNature/Core/Runtime/Clock"

local Work = { queue = {}, front = {} }
local waiting = {}

local log
local function logger()
    if not log then log = Log.module("work") end
    return log
end

-- The jobs being run right now (a job's `done` may start another).
local running = {}

local function job(name, step, done, failed, onCancel)
    return { name = name, step = step, done = done, failed = failed, ms = 0, slices = 0, longest = 0, onCancel = onCancel }
end

-- Guard state is kept per operation, not per job: a key is a word and a number ("menu12"), and one site for each
-- number would leave a record behind for every job that ever ran.
local function site(j, what)
    return "work:" .. string.gsub(j.name, "%d+$", "") .. (what and (":" .. what) or "")
end

local function released(j)
    local f = j.onCancel
    if f then
        j.onCancel = nil
        Log.guard(site(j, "cancel"), f)
    end
end

function Work.add(name, step, done, failed, onCancel)
    Work.queue[#Work.queue + 1] = job(name, step, done, failed, onCancel)
end

function Work.soon(name, step, done, failed)
    waiting[#waiting + 1] = job(name, step, done, failed)
end

function Work.routine(name, step, done, failed)
    local j = job(name, step, done, failed)
    j.quiet = true
    Work.queue[#Work.queue + 1] = j
end

-- Takes the matching jobs out of the lists first, then lets each go: a callback that cancels a key of its own
-- finds the lists already settled, and cannot remove a neighbour.
local function cancelWhere(match)
    for i = 1, #running do if match(running[i].name) then running[i].cancelled = true end end
    local gone = {}
    for _, list in ipairs({ Work.front, waiting, Work.queue }) do
        for i = #list, 1, -1 do
            if match(list[i].name) then
                list[i].cancelled = true
                gone[#gone + 1] = list[i]
                table.remove(list, i)
            end
        end
    end
    for _, j in ipairs(gone) do released(j) end
end

function Work.cancel(key)
    cancelWhere(function(name) return name == key end)
end

-- Every job whose key starts with `prefix` (keys made of a word and a number).
function Work.cancelLike(prefix)
    local n = #prefix
    cancelWhere(function(name) return string.sub(name, 1, n) == prefix end)
end

function Work.busy(name)
    for _, list in ipairs({ Work.front, waiting, Work.queue }) do
        for i = 1, #list do if not name or list[i].name == name then return true end end
    end
    return false
end

local function advance(j, deadline)
    while true do
        if j.step() then return true end
        if j.cancelled then return false end
        if Clock.wallMs() >= deadline then return false end
    end
end

-- Runs jobs from one list until the time is used up.
local function run(list, budgetMs, quiet)
    -- The logger exists before the first fault, so a fault at `work:...` is written to it.
    logger()
    local deadline = Clock.wallMs() + budgetMs
    while list[1] do
        local j, from = list[1], Clock.wallMs()
        running[#running + 1] = j
        local ran, finished = false, false
        Log.guard(site(j), function()
            finished = advance(j, deadline)
            ran = true
        end)
        running[#running] = nil
        local spent = Clock.wallMs() - from
        j.ms, j.slices = j.ms + spent, j.slices + 1
        if spent > j.longest then j.longest = spent end
        if j.cancelled then
            released(j)
            if list[1] == j then table.remove(list, 1) end
        else
            if ran and not finished then return end
            table.remove(list, 1)
            local fields = { job = j.name, ok = ran, ms = j.ms, slices = j.slices, longest = j.longest }
            if not ran then
                logger():warn("job.failed", fields)
            elseif not (quiet or j.quiet) then
                logger():event("job", fields)
            end
            if ran and j.done then Log.guard(site(j, "done"), j.done)
            elseif not ran and j.failed then Log.guard(site(j, "failed"), j.failed) end
        end
        if Clock.wallMs() >= deadline then return end
    end
end

-- What a frame spends on jobs is bounded in total, not only per call. Work.now runs its first milliseconds in
-- whatever event the player's input came in (a key, a click), and Work.tick runs its slice in the same frame, so
-- several of them in one frame would stack. A frame is what the game does between two ends of drawing: input first
-- (the first slices of Work.now), then the tick (Work.tick), then drawing (panels may start jobs), and OnPostUIDraw
-- fires at its end: `Work.endFrame`, which begins the next frame (`used` 0). Every run of jobs in a frame is counted
-- once in `used`; a run begun inside another (a job's `done` asking for Work.now) counts what the outer one has taken
-- so far, so it is neither left out nor counted twice. The tick says the front budget (`cap`) and has what is left
-- of it; a first slice gets what is left, 3 ms at most; each call gets at least a step, so a job is never starved.
-- Where the end of a frame is never said (the event does not exist), a tick begins a frame itself.
local FIRST_MS = 3
local cap, used, depth, outerFrom, ended = FIRST_MS, 0, 0, 0, false
local function spentNow() return used + (depth > 0 and Clock.wallMs() - outerFrom or 0) end
local function counted(list, budgetMs, quiet)
    if depth == 0 then outerFrom = Clock.wallMs() end
    depth = depth + 1
    run(list, budgetMs, quiet)
    depth = depth - 1
    if depth == 0 then used = used + (Clock.wallMs() - outerFrom) end
end

Work.frame = 0

function Work.endFrame()
    used, ended = 0, true
    Work.frame = Work.frame + 1
end

function Work.now(key, step, done, failed)
    Work.cancel(key)
    local list = { job(key, step, done, failed) }
    counted(list, math.max(0, math.min(FIRST_MS, cap - spentNow())), true)
    local j = list[1]
    if j and not j.cancelled then Work.front[#Work.front + 1] = j end
end

function Work.tick(frontMs, backMs)
    -- Never inside a run: an error that got out of one (outside a job's guard) left `depth` raised.
    depth = 0
    cap = frontMs
    if not ended then used = 0 Work.frame = Work.frame + 1 end
    ended = false
    if Work.front[1] then
        counted(Work.front, math.max(0, frontMs - used), true)
    elseif waiting[1] then
        -- Reserve a background slice for saves and indexing. Charge both to the same frame.
        counted(waiting, math.max(0, math.min(backMs, frontMs - backMs) - used), false)
        if Work.queue[1] and used < frontMs then
            counted(Work.queue, math.min(backMs, frontMs - used), false)
        end
    elseif Work.queue[1] then
        counted(Work.queue, math.max(0, backMs - used), false)
    end
end

function Work.finish(step)
    while not step() do end
end

-- A step's own clock: `over = Work.slice(every)` when the step begins, then `over()` between units. It looks at the
-- clock on every `every`th call only (a call into Java costs about what a few units do) and says true once `ms`
-- (1 by default) has passed since it was made. The first call is never true, so a step does at least one unit, and
-- once it has said true it says true to every call after, so loops inside one another that share it all end.
Work.SLICE_MS = 1
function Work.slice(every, ms)
    local began, n, limit, fired = Clock.wallMs(), 0, ms or Work.SLICE_MS, false
    every = every or 1
    return function()
        n = n + 1
        if n == 1 then return false end
        if fired then return true end
        if n % every ~= 0 then return false end
        fired = Clock.wallMs() - began >= limit
        return fired
    end
end

return Work
