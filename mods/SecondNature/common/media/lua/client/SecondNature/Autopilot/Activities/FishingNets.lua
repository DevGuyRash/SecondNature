-- Fishing nets: checks and baits again the fishing nets in the water by the roaming area, from its shore, and places the nets
-- carried beyond the last five (see FishingNets.lua in the folder above).
local Chores = require "SecondNature/Autopilot/Chores"
local FishingNets = require "SecondNature/Autopilot/FishingNets"

local entry = Chores.entry{
    id = "nets", title = "Fishing nets",
    color = {r = 0.36, g = 0.62, b = 0.78, a = 1}, icon = "FishingNets", iconStock = "Item_FishTrap",
    summary = "Checks the fishing nets in the water by the roaming area once an hour has passed, baits them with chum you carry, and places the nets you carry beyond the last five. Fishing XP.",
    ready = function(n) return n .. (n == 1 and " net to check, bait or place" or " nets to check, bait or place") end,
    nothing = FishingNets.nothing, explain = true,
    count = FishingNets.count,
    choose = FishingNets.choose, step = FishingNets.step, unitMs = 20000,
    tally = function(n) return "Tended " .. n .. (n == 1 and " fishing net" or " fishing nets") .. "." end,
    phases = {nets = "Tending the fishing nets"},
}
entry.exposure, entry.roams, entry.walks = "outdoor", true, true
return entry
