-- Smithing: trained at a forge from the game's own recipes, chosen by what pays most XP for each scarce unit, loops first (see
-- CraftKit.lua and Stations.lua in the folder above). Every Smithing recipe is made at a forge, so it needs one in the roaming circle.
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return CraftKit.entry{
    stations = true, title = "Smithing", id = "smithing", perk = "Blacksmith", color = {r = 0.62, g = 0.5, b = 0.46, a = 1}, icon = "Smithing", iconStock = "Item_Anvil_Forged",
    summary = "Forges at a forge in the roaming area with the game's own recipes, loops first where the metal comes back. Burns charcoal only beyond your fuel allowance (the last five by default).",
    phase = "Smithing at the forge",
}
