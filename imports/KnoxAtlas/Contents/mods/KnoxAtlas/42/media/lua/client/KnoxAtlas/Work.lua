-- Time-sliced background jobs. A job is a step function called repeatedly until
-- it returns true. No coroutines: in Kahlua a Java error inside one corrupts pcall.
local Log = require "KnoxAtlas/Log"
local Work = { queue = {}, budgetMs = 4 }

function Work.add(name, step, done)
    Work.queue[#Work.queue + 1] = { name = name, step = step, done = done, ms = 0, slices = 0 }
end

function Work.busy(name)
    for i = 1, #Work.queue do if not name or Work.queue[i].name == name then return true end end
    return false
end

local function advance(job, deadline)
    while true do
        if job.step() then return true end
        if getTimestampMs() >= deadline then return false end
    end
end

function Work.tick(budgetMs)
    local job = Work.queue[1]
    if not job then return end
    local began = getTimestampMs()
    local ok, finished = Log.guard("work:" .. job.name, advance, job, began + (budgetMs or Work.budgetMs))
    job.ms = job.ms + getTimestampMs() - began
    job.slices = job.slices + 1
    if ok and not finished then return end
    table.remove(Work.queue, 1)
    Log.info("work", { job = job.name, ok = ok, ms = job.ms, slices = job.slices })
    if ok and job.done then Log.guard("work:" .. job.name .. ":done", job.done) end
end

-- Finishes everything queued now. Used when the player opens search before the
-- index is ready: the whole index takes a fraction of a second.
function Work.drain()
    while Work.queue[1] do Work.tick(10000) end
end

return Work
