-- Glassmaking: the glass-blowing recipes, each drawing a quarter of a crucible of molten glass, and the melt that fills the crucible
-- at a furnace (see CraftKit.lua and Stations.lua in the folder above). The melt lights a fire, so it is made only while the player
-- is at the controls; the blowing itself runs unattended.
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return CraftKit.entry{
    stations = true, title = "Glassmaking", id = "glassmaking", perk = "Glassmaking", color = {r = 0.56, g = 0.78, b = 0.82, a = 1}, icon = "Glassmaking",
    iconStock = "Item_Ceramic_Crucible_Fired_Molten",
    summary = "Blows glass from a crucible of molten glass: panes, then drinking glasses, bottles, jars and lantern glass as the levels allow. Melts broken glass or sand into the crucible at a furnace in the roaming area while you are at the controls.",
    phase = "Glassmaking",
}
