-- Work spread over frames. A job is a step function called repeatedly until it
-- returns true. No coroutines: in Kahlua a Java error inside one corrupts pcall.
--   Work.now(key, ...)  something the player is waiting for; a new job with the same
--                       key replaces an unfinished one
--   Work.add(name, ...) background
--   Work.routine(name, ...) background that comes round again by itself (the look at the ways
--                       in, the periodic saves): its end is logged at debug, not info, so a
--                       line every few seconds does not bury what the player did
-- What the player asks for (Work.now) is logged at debug as well, as it always was: a search
-- runs one a keystroke, and says what it found in its own lines.
local Log = require "KnoxAtlas/Log"
local Work = { queue = {}, front = {} }

-- The job being run right now, and the one that started it, if any.
local running = {}

local function job(name, step, done, failed, onCancel)
    return { name = name, step = step, done = done, failed = failed, ms = 0, slices = 0, longest = 0, onCancel = onCancel }
end

-- A job that holds something open (a file) says how to let it go: `onCancel` is called once, when the job is cancelled.
local function released(j)
    local f = j.onCancel
    if f then
        j.onCancel = nil
        Log.guard("work:" .. j.name .. ":cancel", f)
    end
end

function Work.add(name, step, done, failed, onCancel)
    Work.queue[#Work.queue + 1] = job(name, step, done, failed, onCancel)
end

function Work.routine(name, step, done, failed)
    local j = job(name, step, done, failed)
    j.quiet = true
    Work.queue[#Work.queue + 1] = j
end

function Work.cancel(key)
    for i = 1, #running do if running[i].name == key then running[i].cancelled = true end end
    for _, list in ipairs({ Work.front, Work.queue }) do
        for i = #list, 1, -1 do
            if list[i].name == key then
                list[i].cancelled = true
                released(list[i])
                table.remove(list, i)
            end
        end
    end
end

-- Cancels every job whose key starts with `prefix` (keys made of a word and a number).
function Work.cancelLike(prefix)
    local n = #prefix
    for i = 1, #running do if string.sub(running[i].name, 1, n) == prefix then running[i].cancelled = true end end
    for _, list in ipairs({ Work.front, Work.queue }) do
        for i = #list, 1, -1 do
            if string.sub(list[i].name, 1, n) == prefix then
                list[i].cancelled = true
                released(list[i])
                table.remove(list, i)
            end
        end
    end
end

function Work.busy(name)
    for i = 1, #Work.front do if not name or Work.front[i].name == name then return true end end
    for i = 1, #Work.queue do if not name or Work.queue[i].name == name then return true end end
    return false
end

local function advance(j, deadline)
    while true do
        if j.step() then return true end
        if j.cancelled then return false end
        if getTimestampMs() >= deadline then return false end
    end
end

-- Runs jobs from one list until the time is used up.
local function run(list, budgetMs, quiet)
    local began = getTimestampMs()
    local deadline = began + budgetMs
    while list[1] do
        local j, from = list[1], getTimestampMs()
        running[#running + 1] = j
        local ok, finished = Log.guard("work:" .. j.name, advance, j, deadline)
        running[#running] = nil
        local spent = getTimestampMs() - from
        j.ms, j.slices = j.ms + spent, j.slices + 1
        if spent > j.longest then j.longest = spent end
        if j.cancelled then
            released(j)
            if list[1] == j then table.remove(list, 1) end
        else
            if ok and not finished then return end
            table.remove(list, 1)
            Log.write((quiet or j.quiet) and "D" or "I", "work", { job = j.name, ok = ok, ms = j.ms, slices = j.slices, longest = j.longest })
            if ok and j.done then Log.guard("work:" .. j.name .. ":done", j.done)
            elseif not ok and j.failed then Log.guard("work:" .. j.name .. ":failed", j.failed) end
        end
        if getTimestampMs() >= deadline then return end
    end
end

-- Starts at once: most of what a player asks for is ready before the frame is over, and
-- nothing has to say "working".
local FIRST_MS = 3
function Work.now(key, step, done, failed)
    Work.cancel(key)
    local list = { job(key, step, done, failed) }
    run(list, FIRST_MS, true)
    local j = list[1]
    if j and not j.cancelled then Work.front[#Work.front + 1] = j end
end

function Work.tick(frontMs, backMs)
    if Work.front[1] then
        run(Work.front, frontMs, true)
    elseif Work.queue[1] then
        run(Work.queue, backMs, false)
    end
end

-- Runs a step function to its end at once, for tests and for work that must finish
-- now (the game is closing).
function Work.finish(step)
    while not step() do end
end

return Work
