-- Developer-only, never shipped. Whether the container memory saved in steps comes back whole in the running game, where
-- pairs is Kahlua's (an iterator that hands its keys out in turn and ignores the key it is called with): SAVEWALK_N crates
-- (600 by default) of 1 to 40 kinds of item, in five cells far from where the lab plays, are remembered through
-- Memory.observe, the memory is saved (Memory.save, the round's own job run to its end), emptied and read back from the
-- files (Memory.load), and the crates that came back are counted, with what each holds. Then they are let go again and
-- the memory saved, so the world is left as it was. It writes the world's files: run it only in a lab world.
--   tools/lab.py --root DIR lua - --timeout 600 < lab/savewalk.lua
local Memory = require "KnoxAtlas/Memory"
local n = SAVEWALK_N or 600
local seed = 3
local function rand(k) seed = (seed * 1103515245 + 12345) % 2147483648 return seed % k end
local made, kinds = {}, {}
local before = Memory.total
for i = 1, n do
    local items, k = {}, 1 + rand(40)
    for j = 1, k do items["Base.Thing" .. j] = j end
    local cell = rand(5)
    local c = { key = "savewalk" .. i, x = 1000 + cell * 300 + (i % 250), y = 1000 + math.floor(i / 250), z = 0, type = "crate", building = "savewalk" .. math.floor(i / 6),
        room = "kitchen", rid = "savewalk-r" .. i, items = items, count = k, at = getGameTime():getWorldAgeHours(), looted = false }
    Memory.observe(c, true)
    made[#made + 1], kinds[c.key] = c, k
end
local written, whole = Memory.save()
Memory.reset()
Memory.load()
local back, same = 0, 0
for _, c in ipairs(made) do
    local record = Memory.find(c.key, c.x, c.y)
    if record then
        back = back + 1
        if Memory.rowKinds(record) == kinds[c.key] then same = same + 1 end
    end
end
local total = Memory.total
for _, c in ipairs(made) do
    local record = Memory.find(c.key, c.x, c.y)
    if record then Memory.forget(record) end
end
Memory.save()
return string.format("remembered before %d; made %d; save wrote %s files, said whole %s; back %d of %d, holding what they did %d; total after the load %d; total now %d",
    before, n, tostring(written), tostring(whole), back, n, same, total, Memory.total)
