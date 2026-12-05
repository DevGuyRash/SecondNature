-- Haul logs: brings the logs lying inside the roaming area to its origin, a load the survivor can carry at a time (see
-- Hauling.lua in the folder above).
local Chores = require "SecondNature/Autopilot/Chores"
local Hauling = require "SecondNature/Autopilot/Hauling"

local entry = Chores.entry{
    id = "haul", title = "Haul logs",
    color = {r = 0.62, g = 0.46, b = 0.30, a = 1}, icon = "HaulLogs", iconStock = "Item_Logs",
    summary = "Brings the logs lying inside the roaming area to its origin, as many as the survivor can carry at a time, into the nearest container there or onto the floor.",
    ready = function(n) return n .. (n == 1 and " log or load to bring in" or " logs and loads to bring in") end,
    nothing = Hauling.nothing, explain = true,
    count = Hauling.count,
    choose = Hauling.choose, step = Hauling.step, unitMs = 20000,
    tally = function(n) return "Hauled " .. n .. (n == 1 and " log" or " logs") .. " to the roaming origin." end,
    capture = Hauling.capture, restore = Hauling.restore, settleRestore = Hauling.settleRestore,
    phases = {haul = "Hauling logs", ["haul-restore"] = "Putting down the logs it was hauling"},
}
entry.exposure, entry.roams, entry.walks = "outdoor", true, true
return entry
