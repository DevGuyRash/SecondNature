-- Trap rounds: visits your traps inside the roaming area, takes the catches out and baits empty traps from spare food, then
-- waits at the origin for the next round (see Trapping.lua in the folder above).
local Chores = require "SecondNature/Autopilot/Chores"
local Trapping = require "SecondNature/Autopilot/Trapping"

local entry = Chores.entry{
    id = "traps", title = "Trap rounds",
    color = {r = 0.55, g = 0.62, b = 0.36, a = 1}, icon = "TrapRounds", iconStock = "Item_TrapBox",
    summary = "Visits your traps inside the roaming area, takes out what they caught and baits the empty ones with spare food their animals take. Trapping XP for each catch.",
    ready = function(n) return n .. (n == 1 and " trap to see to" or " traps to see to") end,
    nothing = Trapping.nothing, explain = true,
    count = Trapping.count,
    choose = Trapping.choose, step = Trapping.step, unitMs = 15000,
    tally = function(n) return "Saw to " .. n .. (n == 1 and " trap" or " traps") .. "." end,
    phases = {traps = "Going round the traps"},
}
entry.exposure, entry.roams, entry.walks = "outdoor", true, true
entry.ready = Trapping.ready
return entry
