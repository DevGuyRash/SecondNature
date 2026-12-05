-- Developer-only, never shipped. The jobs of tests/bench.lua run in the game on its real data, with the lab's
-- clock, so that a figure of the plain-Lua bench (SYS-05) has a counterpart in the game to be set beside it.
-- It changes nothing the player keeps unless BENCH_WRITE is set (below). Not run by any check: luac only parses it.
--   tools/lab.py --root DIR lua - --timeout 600 < lab/bench.lua
-- Globals stay set between REPL calls. Set them ahead of the chunk:
--   BENCH_SEARCHES  list of queries (default { "a", "st", "pharmacy", "nails" })
--   BENCH_ROUTES    list of { x1, y1, x2, y2 } legs (default the two legs lab/steptime.lua times)
--   BENCH_WRITE     true to also time the writes and reads of the world's files: Memory.save() writes the remembered containers
--                   of the world (run it only in a lab world) and Store.save/Store.load a file called "bench" of 2,000 rows
--                   (left in the world's folder afterwards: delete bench.txt and its copies by hand)
-- Output is the columns of tests/bench.lua, one tab-separated line a job, so tools/bench.py's parser reads it:
--   job  instructions  alloc_bytes  disk_bytes  disk_files  busiest_step  ms
-- What is different from the plain-Lua bench, because the game's Lua is Kahlua:
--   instructions   0: Kahlua has no debug.sethook, so no instruction count; the busiest step is in ms (whole milliseconds,
--                  getTimestampMs) in that column instead, and ms is the whole job's wall clock
--   alloc_bytes    the change in collectgarbage("count") over the job, which in Kahlua is the JVM's heap in use and moves with
--                  every other thread and the collector: a rough guide at best, and negative when the collector ran. Take the
--                  middle of several runs, never one
--   disk_bytes     bytes handed to the writer, counted by wrapping getFileWriter for the length of the job (put back after)
local Search = require "KnoxAtlas/Search"
local Roads = require "KnoxAtlas/Roads"
local Game = require "KnoxAtlas/Game"

local out = {}
local written, opened = 0, 0

local function counted(fn)
    local real = getFileWriter
    getFileWriter = function(...)
        local writer = real(...)
        opened = opened + 1
        -- The mod calls only write and close on a writer (Store); each is passed on to the game's own.
        return { write = function(_, text) written = written + #text writer:write(text) end, close = function() writer:close() end }
    end
    local ok, a = pcall(fn)
    getFileWriter = real
    if not ok then error(a, 0) end
    return a
end

local function measure(name, make, run)
    written, opened = 0, 0
    collectgarbage("collect")
    local before, began = collectgarbage("count"), getTimestampMs()
    local busiest = 0
    local prepared = make()
    counted(function()
        if prepared.step then
            local n = 0
            while true do
                local from = getTimestampMs()
                local done = prepared.step()
                local spent = getTimestampMs() - from
                if spent > busiest then busiest = spent end
                n = n + 1
                if done or n > 200000 then break end
            end
        else
            prepared.work()
        end
    end)
    local spent, after = getTimestampMs() - began, collectgarbage("count")
    out[#out + 1] = string.format("%s\t0\t%d\t%d\t%d\t%d\t%d", name, math.floor((after - before) * 1024), written, opened, busiest, spent)
end

local x, y = Game.position()
local env = { known = Game.known, knownBuilding = Game.discovered(), now = getGameTime():getWorldAgeHours(), typos = 1, settings = {}, along = nil }
for _, text in ipairs(BENCH_SEARCHES or { "a", "st", "pharmacy", "nails" }) do
    measure("search '" .. text .. "'", function() return { step = Search.job(text, x, y, 60, env).step } end)
end
for _, leg in ipairs(BENCH_ROUTES or { { 10790.5, 10260.5, 10790.5, 10880.5 }, { 10790.5, 10260.5, 14050.5, 2407.5 } }) do
    measure(string.format("route.leg %d,%d to %d,%d", leg[1], leg[2], leg[3], leg[4]), function()
        local step = Roads.routeJob(leg[1], leg[2], leg[3], leg[4], { objective = "fast", avoidHighways = false, avoid = {}, soft = {}, prefer = {}, avoiding = false, areas = {}, areaMemo = {} })
        return { step = step }
    end)
end
if BENCH_WRITE then
    local Memory = require "KnoxAtlas/Memory"
    local Store = require "KnoxAtlas/Store"
    local rows = {}
    for i = 1, 2000 do rows[i] = { name = "Row " .. i, x = i * 3, y = i * 5, z = 0, note = "a note for row " .. i, tags = { "a", "b" } } end
    measure("memory.save", function() return { work = function() Memory.save() end } end)
    measure("store.write", function() return { work = function() assert(Store.save("bench", rows)) end } end)
    measure("store.read", function() return { work = function() assert(#Store.load("bench") > 0) end } end)
end
print("job\tinstructions\talloc_bytes\tdisk_bytes\tdisk_files\tbusiest_step\tms")
for _, line in ipairs(out) do print(line) end
return #out
