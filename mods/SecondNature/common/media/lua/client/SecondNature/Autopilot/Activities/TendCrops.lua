-- Tend crops: harvests, sprays, waters and sows the crops inside the roaming area (see Crops.lua in the folder above).
local Chores = require "SecondNature/Autopilot/Chores"
local Crops = require "SecondNature/Autopilot/Crops"

local entry = Chores.entry{
    id = "crops", title = "Tend crops",
    color = {r = 0.46, g = 0.7, b = 0.32, a = 1}, icon = "TendCrops", iconStock = "Item_TZ_WateringCan",
    summary = "Harvests the ripe crops inside the roaming area, sprays sick ones with a spray you carry, waters dry ones from your watering can (filled at water in the area) and sows empty furrows with spare seeds in season. Farming XP at harvest.",
    ready = function(n) return n .. (n == 1 and " crop to tend" or " crops to tend") end,
    nothing = Crops.nothing, explain = true,
    count = Crops.count,
    choose = Crops.choose, step = Crops.step, unitMs = 20000,
    tally = function(n) return "Tended " .. n .. (n == 1 and " crop" or " crops") .. "." end,
    phases = {crops = "Tending the crops"},
}
entry.exposure, entry.roams, entry.walks = "outdoor", true, true
return entry
