-- Developer-only, never shipped. What each of the mod's guarded hooks costs while the game runs, over a window of
-- real frames, from the mod's own counters (Log.perf: calls, total ms and the dearest call, timed by Log.guard with
-- getTimestampMs, whole milliseconds: one call under a millisecond is not resolved, and the total over hundreds of calls
-- is close to the true time as long as the calls do not keep step with the clock's ticks, which nothing here makes sure
-- of). The game keeps drawing between the two calls, which is the point: the REPL call itself blocks the game.
--   FRAMES="begin"  clears the counters (what they held since the last perf line is lost) and holds back the minute's perf
--                   line (Log.flushPerf) until "end"; a window never ended keeps it held back until the game is restarted
--   FRAMES="end"    prints, per hook: calls, total ms, ms a frame, the dearest call; frames are the calls of the
--                   end-of-frame hook (work:frame, Events.OnPostUIDraw), and puts Log.flushPerf back
--   (echo 'FRAMES="begin"'; cat lab/frames.lua) | tools/lab.py --root DIR lua -
--   ... let the game run (walk, drive, keep the map open) ...
--   (echo 'FRAMES="end"'; cat lab/frames.lua) | tools/lab.py --root DIR lua -
-- It changes nothing the player keeps.
local Log = require "KnoxAtlas/Log"

if FRAMES == "begin" then
    if not FRAMES_FLUSH then FRAMES_FLUSH = Log.flushPerf end
    Log.flushPerf = function() end
    Log.perf = {}
    FRAMES_BEGAN = getTimestampMs()
    return "counting from " .. tostring(FRAMES_BEGAN)
end

if FRAMES == "end" then
    local spent = getTimestampMs() - (FRAMES_BEGAN or getTimestampMs())
    local frames = Log.perf["work:frame"] and Log.perf["work:frame"].n or 0
    local rows = {}
    for name, p in pairs(Log.perf) do rows[#rows + 1] = { name = name, n = p.n, ms = p.ms, max = p.max } end
    table.sort(rows, function(a, b) if a.ms ~= b.ms then return a.ms > b.ms end return a.name < b.name end)
    local out = { string.format("window %d ms, %d frames (%.1f a second)", spent, frames, spent > 0 and frames * 1000 / spent or 0),
        "hook\tcalls\ttotal_ms\tms_per_frame\tmax_ms" }
    for _, r in ipairs(rows) do
        out[#out + 1] = string.format("%s\t%d\t%d\t%.3f\t%d", r.name, r.n, r.ms, frames > 0 and r.ms / frames or 0, r.max)
    end
    if FRAMES_FLUSH then Log.flushPerf, FRAMES_FLUSH = FRAMES_FLUSH, nil end
    return table.concat(out, "\n")
end

return 'set FRAMES to "begin" or "end" ahead of the chunk'
