-- Wash clothes: washes the dirty or bloody clothes you carry but do not wear at water within reach (see Washing.lua in the folder
-- above). Washing yourself stays with Lifestyle's hygiene care.
local Chores = require "SecondNature/Autopilot/Chores"
local Washing = require "SecondNature/Autopilot/Washing"

local entry = Chores.entry{
    id = "wash", title = "Wash clothes",
    color = {r = 0.5, g = 0.72, b = 0.86, a = 1}, icon = "Wash", iconStock = "Item_Soap",
    summary = "Washes the dirty or bloody clothes you carry but are not wearing at a sink, barrel or other water within reach, as many as its water covers, with your soap for the blood. They come back clean and wet.",
    ready = function(n) return n .. (n == 1 and " piece of clothing to wash" or " pieces of clothing to wash") end,
    nothing = Washing.nothing,
    count = Washing.count,
    choose = Washing.choose, step = Washing.step, unitMs = 15000,
    tally = function(n) return "Washed " .. n .. (n == 1 and " piece of clothing." or " pieces of clothing.") end,
    phases = {wash = "Washing clothes"},
}
-- Its work walks the survivor to the water: the Controller does not take that for the player walking off.
entry.walks = true
return entry
