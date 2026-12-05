-- Developer-only (lab). Adds the club hammer head (in no vanilla loot list) to the tool store list.
require "Items/ProceduralDistributions"
local items = ProceduralDistributions.list.ToolStoreTools.items
items[#items + 1] = "ClubHammerHead"
items[#items + 1] = 50
