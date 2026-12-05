-- Knapping: trained from the game's own recipes, chosen by what pays most XP for each scarce unit (see CraftKit.lua in the folder above).
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return CraftKit.entry{
    title = "Knapping", id = "knapping", perk = "FlintKnapping", color = {r = 0.62, g = 0.62, b = 0.66, a = 1}, icon = "Knapping", iconStock = "Item_StoneAxeHead",
    summary = "Knaps stone tools from the flint and stones you can spare, with whichever recipe the game lets you make that pays most XP for each stone, down the chain it starts.",
    phase = "Knapping by recipe",
}
