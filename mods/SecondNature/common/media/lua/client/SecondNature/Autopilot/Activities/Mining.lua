-- Mine deposits: breaks the ore and stone deposits the game marks as minable inside the roaming area for Masonry XP, only while you
-- are at the controls (see Mining.lua in the folder above).
local Chores = require "SecondNature/Autopilot/Chores"
local Mining = require "SecondNature/Autopilot/Mining"

local entry = Chores.entry{
    id = "mining", title = "Mine deposits",
    color = {r = 0.6, g = 0.56, b = 0.5, a = 1}, icon = "Mining", iconStock = "Item_Pickaxe_Forged",
    summary = "Breaks the iron, copper, flint and limestone deposits inside the roaming area with a pickaxe, sledgehammer, club hammer or stone maul you carry, for Masonry XP. Only while you are at the controls: it is heard 20 tiles away. What a deposit drops stays where it lay, and your hands get back what they held.",
    ready = function(n) return n .. (n == 1 and " deposit to mine" or " deposits to mine") end,
    nothing = Mining.nothing, explain = true,
    count = Mining.count,
    choose = Mining.choose, step = Mining.step, unitMs = 15000,
    capture = Mining.capture, restore = Mining.restore, differences = Mining.differences,
    tally = function(n) return "Mined " .. n .. (n == 1 and " deposit." or " deposits.") end,
    phases = {mining = "Mining"},
}
-- Outdoors, inside the roaming circle, and it walks there.
entry.exposure, entry.roams, entry.walks = "outdoor", true, true
return entry
