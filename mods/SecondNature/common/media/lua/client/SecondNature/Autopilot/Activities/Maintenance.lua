-- Maintenance: trained from the game's own recipes, chosen by what pays most XP for each scarce unit (see CraftKit.lua in the folder above).
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return CraftKit.entry{
    title = "Maintenance", id = "maintenance", perk = "Maintenance", color = {r = 0.58, g = 0.68, b = 0.76, a = 1}, icon = "Maintenance", iconStock = "Item_Whetstone2",
    summary = "Sharpens, fixes and makes small things from what you can spare, with whichever recipe the game lets you make that pays most XP for each item.",
    phase = "Maintenance by recipe",
}
