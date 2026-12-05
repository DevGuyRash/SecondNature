-- Electrical: trained from the game's own recipes, chosen by what pays most XP for each scarce unit (see CraftKit.lua in the folder above).
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return CraftKit.entry{
    title = "Electrical", id = "electrical", perk = "Electricity", color = {r = 0.92, g = 0.8, b = 0.36, a = 1}, icon = "Electrical", iconStock = "Item_Screwdriver",
    summary = "Takes apart and builds electrical things from what you can spare, with whichever recipe the game lets you make that pays most XP for each item.",
    phase = "Electrical work by recipe",
}
