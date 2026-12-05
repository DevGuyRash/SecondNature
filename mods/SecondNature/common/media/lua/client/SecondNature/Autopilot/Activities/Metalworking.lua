-- Metalworking: trained from loops of the game's recipes only, such as a metal sheet cut into small sheets and welded back
-- (see CraftKit.lua in the folder above). A loaded mod's loop appears by itself.
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return CraftKit.entry{
    title = "Metalworking", id = "metalworking", perk = "MetalWelding", loopsOnly = true, color = {r = 0.74, g = 0.52, b = 0.34, a = 1},
    icon = "Metalworking", iconStock = "Item_BlowTorch",
    summary = "Welds and cuts metal in loops where every sheet comes back, so only the torch's fuel is used. Needs a blowtorch and a welding mask.",
    phase = "Welding in a loop",
}
