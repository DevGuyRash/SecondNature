-- Masonry: trained from the game's own recipes, chosen by what pays most XP for each scarce unit (see CraftKit.lua in the folder above).
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return CraftKit.entry{
    title = "Masonry", id = "masonry", perk = "Masonry", color = {r = 0.7, g = 0.66, b = 0.6, a = 1}, icon = "Masonry", iconStock = "Item_Sledgehamer",
    summary = "Breaks Large Stones into stones and works stone into blocks, wheels and tool heads, with whichever recipe the game lets you make that pays most XP for each stone, down the chain it starts.",
    phase = "Masonry by recipe",
}
