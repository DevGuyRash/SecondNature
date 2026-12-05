-- Butchering: trained from the game's own recipes, chosen by what pays most XP for each scarce unit (see CraftKit.lua in the folder above).
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return CraftKit.entry{
    title = "Butchering", id = "butchering", perk = "Butchering", color = {r = 0.82, g = 0.46, b = 0.44, a = 1}, icon = "Butchering", iconStock = "Item_HuntingKnife",
    summary = "Butchers with whichever recipe the game lets you make that pays most XP, from what you can spare.",
    phase = "Butchering by recipe",
}
