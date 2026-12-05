-- Pottery: trained at a pottery wheel, press or pottery bench from the game's own recipes, chosen by what pays most XP for each clay
-- (see CraftKit.lua and Stations.lua in the folder above). Pieces are left unfired: firing pays no Pottery XP.
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return CraftKit.entry{
    stations = true, title = "Pottery", id = "pottery", perk = "Pottery", color = {r = 0.76, g = 0.5, b = 0.36, a = 1}, icon = "Pottery", iconStock = "Item_Clay",
    summary = "Shapes the clay you can spare at a pottery wheel, press or bench in the roaming area (or by hand), with whichever recipe pays most XP for each clay. The pieces are left unfired.",
    phase = "Pottery",
}
