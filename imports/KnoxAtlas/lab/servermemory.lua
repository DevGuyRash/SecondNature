-- Lab-only SYS-06/MEM: real Kahlua save/load and oldest-first tidy on an MP client.
-- Run: tools/lab.py --root R lua - --timeout 600 < lab/servermemory.lua
-- SETUP: changes only a lab world's Atlas memory/files, never engine containers.
-- Creates 120 synthetic records, saves and reads them back, prunes 20, removes the rest.
-- Run with no other lab script/job modifying memory and below the normal memory cap.
if not isClient() then return "FAIL client expected true; measured false" end
local M = require "KnoxAtlas/Memory"
local out, made = {}, {}
local function check(name, got, want)
    out[#out + 1] = string.format("%s: expected %s; measured %s %s", name, tostring(want), tostring(got), got == want and "OK" or "FAIL")
end
-- After a failed save or read-back the synthetic records stay in memory (and possibly on disk), where the
-- game's own save keeps them; they share tidycheck's days, so the rest of the batch needs a fresh lab world.
local LEFT = "\nThe lab world now holds synthetic serverbatch records: stop the batch here and continue on a fresh lab world (tidycheck uses the same days)."
local before, limit = M.total, M.LIMIT
if before + 120 > limit then return "BLOCKED: need room for 120 synthetic records below normal cap" end
for i = 1, 120 do
    local c = { key = "serverbatch" .. i, x = 2000 + i * 300, y = 2000, z = 0, type = "crate", building = "serverbatch",
        room = "kitchen", rid = "serverbatch-r" .. i, items = { ["Base.Nails"] = 1 }, count = 1, at = -100000 + 24 * i, looted = false }
    if M.find(c.key, c.x, c.y) then return "BLOCKED: reserved record exists; use fresh lab memory" end
    made[#made + 1] = c
end
for _, c in ipairs(made) do M.observe(c, true) end
check("added records", M.total - before, 120)
local written, whole = M.save()
check("save whole", whole, true)
out[#out + 1] = "files written measured " .. tostring(written) .. " (count depends on existing cells)"
if whole ~= true then return table.concat(out, "\n") .. "\nBLOCKED: incomplete save; memory left loaded" .. LEFT end
M.load()
local back, same, eligible = 0, 0, 0
for _, c in ipairs(made) do
    local r = M.find(c.key, c.x, c.y)
    if r then
        back = back + 1
        if M.itemCount(r) == 1 and M.countOf(r, "Base.Nails") == 1 then same = same + 1 end
        if r.at == c.at and not (r.mine or r.ignored) then eligible = eligible + 1 end
    end
end
check("records read back", back, 120)
check("records with one Base.Nails and no other items", same, 120)
check("records eligible on their original days", eligible, 120)
check("total read back", M.total, before + 120)
if back ~= 120 or same ~= 120 or eligible ~= 120 or M.total ~= before + 120 then
    return table.concat(out, "\n") .. "\nBLOCKED: incomplete fixture read-back; tidy and cleanup save skipped" .. LEFT
end
-- Each synthetic record predates the lab world and occupies a distinct day.
M.LIMIT = M.total - 20
local step, done, steps = M.tidyJob(), false, 0
repeat steps = steps + 1 done = step() until done or steps >= 100000
M.LIMIT = limit
check("tidy completed", done, true)
local gone, correct = 0, 0
for i, c in ipairs(made) do
    local present = M.find(c.key, c.x, c.y) ~= nil
    if not present then gone = gone + 1 end
    if present == (i > 20) then correct = correct + 1 end
end
check("pruned records", gone, 20)
check("oldest-first identities", correct, 120)
for _, c in ipairs(made) do local r = M.find(c.key, c.x, c.y) if r then M.forget(r) end end
local _, cleaned = M.save()
check("cleanup save whole", cleaned, true)
check("total restored", M.total, before)
check("limit restored", M.LIMIT, limit)
return table.concat(out, "\n")
