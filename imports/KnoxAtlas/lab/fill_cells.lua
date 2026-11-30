-- Developer-only, never shipped. 82 remembered containers, one in each of 82 map cells of 300 by 300 tiles (10 columns, the last row
-- of two: the layout of tests/spec/lab_b4_fixes.lua), made through Memory.observe, the mod's own record path (Watch.see calls it),
-- with 12 kinds of item each named as the game names them. So that a save round has a memory of many cells to write.
--   FILL_AT     the world hour the look is dated (default: now)
--   FILL_SHIFT  added to every count, so that a later fill is a look that finds every container changed (default 0)
--   FILL_ROUND  true: begin a save round in the same call (Game.saveSoon, what the tick calls every two minutes), so that no round
--               of the tick's own runs between the fill and the round
--   tools/lab.py --root DIR lua - < lab/fill_cells.lua          then lab/crash_round.py, see there
local Memory = require "KnoxAtlas/Memory"
local all = getScriptManager():getAllItems()
local types = {}
for i = 0, math.min(all:size() - 1, 400), 13 do types[#types + 1] = all:get(i):getFullName() end
local at = FILL_AT or getGameTime():getWorldAgeHours()
local shift = FILL_SHIFT or 0
for j = 0, 81 do
    local items, count = {}, 0
    for k = 1, 12 do
        local ty = types[((j * 7 + k * 3) % #types) + 1]
        local n = 1 + ((j + k) % 4) + shift
        items[ty] = n
        count = count + n
    end
    local x, y = (j % 10) * 300 + 150, math.floor(j / 10) * 300 + 150
    Memory.observe({ key = string.format("%d,%d,0:crate:0", x, y), x = x, y = y, z = 0, type = "crate", items = items, count = count, at = at }, true)
end
local cells = 0
for _ in pairs(Memory.cells) do cells = cells + 1 end
if FILL_ROUND then require("KnoxAtlas/Game").saveSoon() end
return string.format("cells %d, total %s, kinds of item %d, round begun %s", cells, tostring(Memory.total), #types, tostring(FILL_ROUND == true))
