-- Carving: trained from the game's own recipes, chosen by what pays most XP for each scarce unit (see CraftKit.lua in the folder above).
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return CraftKit.entry{
    title = "Carving", id = "carving", perk = "Carving", color = {r = 0.8, g = 0.62, b = 0.4, a = 1}, icon = "Carving", iconStock = "Item_Spoon_Wood",
    summary = "Carves with a sharp knife from the planks, sticks and handles you can spare: whichever recipe the game lets you make that pays most XP for each plank, down the chain it starts (a plank to handles, to spoons, to forks).",
    phase = "Carving by recipe",
}
