-- Developer-only. Times each step of one of the mod's jobs on its own, in the running game
-- (getTimestampMs, whole milliseconds), the way the steps of the batch 4 table were timed, against the
-- 2 ms aim. Reads and times; it changes nothing the player keeps. One REPL call runs one job to its end
-- and takes as long as the whole job (a search over everything is a few seconds); the game draws no
-- frame meanwhile, so the steps are not slowed by one.
--   tools/lab.py --root DIR lua - --timeout 300 < lab/steptime.lua
-- Set STEPTIME_SEARCHES, STEPTIME_ROUTES (lists) or STEPTIME_INDEX (partition names, or true) ahead of the chunk
-- to change what is timed. Prints, per job: steps, total ms, the
-- average, the worst, how many steps took 2 ms or more, 5 ms or more, and the dearest step's index.
local Search = require "KnoxAtlas/Search"
local Roads = require "KnoxAtlas/Roads"
local Game = require "KnoxAtlas/Game"

local function timed(label, step)
    local n, total, worst, worstAt, two, five = 0, 0, 0, 0, 0, 0
    local began = getTimestampMs()
    while true do
        local from = getTimestampMs()
        local done = step()
        local spent = getTimestampMs() - from
        n, total = n + 1, total + spent
        if spent > worst then worst, worstAt = spent, n end
        if spent >= 2 then two = two + 1 end
        if spent >= 5 then five = five + 1 end
        if done or n > 200000 then break end
    end
    return string.format("%-34s steps %6d  total %6d ms (wall %d)  avg %.3f ms  worst %d ms (step %d)  >=2 ms: %d  >=5 ms: %d",
        label, n, total, getTimestampMs() - began, total / n, worst, worstAt, two, five)
end

local out = {}
local x, y = Game.position()
local env = { known = Game.known, knownBuilding = Game.discovered(), now = getGameTime():getWorldAgeHours(), typos = 1, settings = {}, along = nil }
for _, text in ipairs(STEPTIME_SEARCHES or { "a", "e", "st", "pharmacy", "nails" }) do
    local job = Search.job(text, x, y, 60, env)
    out[#out + 1] = timed("search '" .. text .. "' (60 shown)", job.step) .. string.format("  total found %s", tostring(job.total))
end
for _, leg in ipairs(STEPTIME_ROUTES or { { 10790.5, 10260.5, 10790.5, 10880.5 }, { 10790.5, 10260.5, 14050.5, 2407.5 } }) do
    local job, result = Roads.routeJob(leg[1], leg[2], leg[3], leg[4], { objective = "fast", avoidHighways = false, avoid = {}, soft = {}, prefer = {}, avoiding = false, areas = {}, areaMemo = {}, sightMemo = {}, key = "steptime" }, {}, {}, {})
    out[#out + 1] = timed(string.format("route job %d,%d to %d,%d", leg[1], leg[2], leg[3], leg[4]), job) ..
        string.format("  length %s why %s", tostring(result and result.route and math.floor(result.route.length)), tostring(result and result.why))
end

-- The index's own jobs (STEPTIME_INDEX = { "items", "loot", ... }, or true for all the partitions): Index.rebuild
-- asks the starters Game registered to queue their jobs; the queue is put aside here and each job is run on its
-- own, step by step, the way Work would run it but with every step timed, and its `done` is called so that the
-- jobs it queues next (the streets, then the roads) are timed too. The partitions are put in place again, equal
-- to what they were: the index is rebuilt, which is what a change of the game or the mods does at load.
if STEPTIME_INDEX then
    local Work = require "KnoxAtlas/Work"
    local Index = require "KnoxAtlas/Index"
    local names = STEPTIME_INDEX
    if names == true then names = Index.names() end
    local saved = { add = Work.add, now = Work.now, routine = Work.routine }
    local queue = {}
    local function capture(name, step, done, failed) queue[#queue + 1] = { name = name, step = step, done = done, failed = failed } end
    Work.add, Work.now, Work.routine = capture, function(_, ...) return capture(...) end, capture
    local ok, problem = pcall(function()
        Index.rebuild(names, "steptime")
        local guard = 0
        while queue[1] and guard < 200 do
            guard = guard + 1
            local job = table.remove(queue, 1)
            out[#out + 1] = timed("index job " .. tostring(job.name), job.step)
            if job.done then job.done() end
        end
    end)
    Work.add, Work.now, Work.routine = saved.add, saved.now, saved.routine
    if not ok then out[#out + 1] = "ERROR " .. tostring(problem) end
end
return table.concat(out, "\n")
