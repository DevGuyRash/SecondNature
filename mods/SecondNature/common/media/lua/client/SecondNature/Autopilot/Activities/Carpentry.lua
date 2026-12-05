-- Carpentry: trained from the game's own recipes, chosen by what pays most XP for each scarce unit (see CraftKit.lua in the folder above).
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return CraftKit.entry{
    title = "Carpentry", id = "carpentry", perk = "Woodwork", color = {r = 0.76, g = 0.56, b = 0.34, a = 1}, icon = "Carpentry", iconStock = "Item_Plank",
    summary = "Saws and joins wood you can spare with whichever recipe the game lets you make that pays most XP for each log or plank, down the chain it starts.",
    phase = "Carpentry by recipe",
}
