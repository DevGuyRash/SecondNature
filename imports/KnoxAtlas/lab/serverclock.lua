-- Lab-only RSP-04/MEM-07: dedicated server clock, sandbox and client-command witness.
-- Run: tools/lab.py --root R lua --server - < lab/serverclock.lua
-- Reads only; any batch setup changes only a lab world (see serverbatch.md).
-- Re-run in the same server Lua after the client quits; SERVERBATCH_CLOCK_EXPECT is
-- "paused" or "advancing". Baseline is retained in Lua, not in the world's files.
if not isServer() then return "FAIL server expected true; measured false" end
local now = getGameTime():getWorldAgeHours()
local online = getOnlinePlayers()
local out = { string.format("world hours measured %.6f; online measured %d (expected 1 joined, 0 away)", now, online:size()) }
local so = getSandboxOptions()
for _, row in ipairs({ { "Map.MapAllKnown", false }, { "HoursForLootRespawn", 3 }, { "SeenHoursPreventLootRespawn", 1 }, { "DayLength", 1 } }) do
    local o = so:getOptionByName(row[1])
    out[#out + 1] = string.format("%s: expected %s (reveal true in allowed phase); measured %s", row[1], tostring(row[2]), tostring(o and o:getValue()))
end
if SERVERBATCH_CLOCK then
    local delta = now - SERVERBATCH_CLOCK
    local mode = SERVERBATCH_CLOCK_EXPECT
    local ok = mode == "paused" and delta == 0 or mode == "advancing" and delta > 1
    out[#out + 1] = string.format("clock delta: expected %s; measured %.6f %s", mode == "paused" and "0" or ">1 world hour", delta, ok and "OK" or "FAIL")
else
    SERVERBATCH_CLOCK = now
    out[#out + 1] = "clock baseline captured; expected first call after reset"
end
local total = 0
if not AtlasLabServer then return table.concat(out, "\n") .. "\nBLOCKED: server REPL command witness absent" end
for key, n in pairs(AtlasLabServer.commands) do
    if key:lower():find("knoxatlas", 1, true) then total = total + n end
end
out[#out + 1] = string.format("KnoxAtlas Lua commands: expected 0; measured %d", total)
return table.concat(out, "\n")
