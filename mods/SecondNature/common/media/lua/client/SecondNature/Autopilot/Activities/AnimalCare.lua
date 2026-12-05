-- Animal care: waters, feeds, milks, shears and pets the animals in your animal zones inside the roaming area and collects their
-- eggs and wool (see Animals.lua in the folder above). Nothing is killed.
local Chores = require "SecondNature/Autopilot/Chores"
local Animals = require "SecondNature/Autopilot/Animals"

local entry = Chores.entry{
    id = "animals", title = "Animal care",
    color = {r = 0.78, g = 0.6, b = 0.4, a = 1}, icon = "AnimalCare", iconStock = "Item_Egg",
    summary = "Sees to the tame animals in your animal zones inside the roaming area: water from your watering can, spare feed by hand, milk and wool when they are calm, a pet when it is due, and the eggs in the hutches and on the ground. Animal Care XP. Never kills or butchers.",
    ready = function(n) return n .. (n == 1 and " thing to do for the animals" or " things to do for the animals") end,
    nothing = Animals.nothing, explain = true,
    count = Animals.count,
    choose = Animals.choose, step = Animals.step, unitMs = 20000,
    tally = function(n) return "Saw to the animals " .. n .. (n == 1 and " time." or " times.") end,
    phases = {animals = "Seeing to the animals"},
}
entry.exposure, entry.roams, entry.walks = "outdoor", true, true
return entry
