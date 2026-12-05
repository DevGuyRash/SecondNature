-- Mend: patches every hole in the clothes the survivor carries. A garment that is worn comes off for it and goes back on.
local Chores = require "SecondNature/Autopilot/Chores"
local Tailoring = require "SecondNature/Autopilot/Tailoring"

return Chores.entry{
    id = "mend", title = "Mend holes",
    color = {r = 0.62, g = 0.62, b = 0.86, a = 1}, icon = "Mend", iconStock = "Item_Thread",
    summary = "Patches the holes in the clothes you carry. Worn ones come off for it and go back on.",
    ready = function(n) return n .. (n == 1 and " hole to patch" or " holes to patch") end,
    nothing = "No holes in the clothes you carry",
    count = Tailoring.countHoles,
    choose = Tailoring.mendChoose, step = Tailoring.mendStep, unitMs = 5000,
    tally = function(n) return "Patched " .. n .. (n == 1 and " hole." or " holes.") end,
    capture = Tailoring.mendCapture, restore = Tailoring.mendRestore,
    liveState = function(ctx, record) return Tailoring.mendLive(ctx.player, record) end,
    differences = Tailoring.mendDifferences,
    phases = {mend = "Mending holes", ["mend-restore"] = "Putting the garment back on"},
}
