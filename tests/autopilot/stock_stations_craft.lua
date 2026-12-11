-- What 0.31.0's station crafts and mining assume of the installed game, read from its own files, and then the scenarios of
-- tests/autopilot/stations_craft.lua with the installed ISPickAxeGroundCoverItem.lua doing the mining. Pass the game's media directory.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
local media = assert(arg and arg[1], "Pass the installed game media directory")
local checks = 0
local function check(name, fn) fn(); checks = checks + 1; print("PASS " .. name) end

local function readFile(path)
    local file = assert(io.open(path, "rb"), path)
    local text = file:read("*a")
    file:close()
    return text
end
local function lua(path) return readFile(media .. "/lua/" .. path) end
local function has(text, needle, why) assert(text:find(needle, 1, true), why or needle) end
local function entity(path) return readFile(media .. "/scripts/generated/entities/" .. path) end

check("the forge, furnace, kilns, wheel, press and bench are craft benches with no fuel or lit state: charcoal and a fire starter are recipe inputs", function()
    for _, path in ipairs({"blacksmith/workstations/entity_forge_i.txt", "blacksmith/workstations/entity_forge_ii.txt", "blacksmith/workstations/entity_forge_iii.txt",
            "blacksmith/workstations/entity_furnace_i.txt", "blacksmith/workstations/entity_furnace_ii.txt", "blacksmith/workstations/entity_furnace_iii.txt",
            "pottery/workstations/entity_kiln_small.txt", "pottery/workstations/entity_kiln_large.txt", "pottery/workstations/entity_pottery_wheel.txt",
            "pottery/workstations/entity_hand_press.txt", "pottery/workstations/entity_pottery_bench.txt"}) do
        local text = entity(path)
        has(text, "component CraftBench", path)
        for _, other in ipairs({"component Resources", "component FluidContainer", "component DryingCraftLogic"}) do
            assert(not text:find(other, 1, true), path .. " has " .. other)
        end
    end
    local melt = entity("blacksmith/craftRecipes/recipes_blacksmith_furnace_ii.txt")
    has(melt, "craftRecipe MeltGlass")
    has(melt, "item 1 tags[base:startfire],")
    has(melt, "item 1 tags[base:charcoal],")
end)

check("a craft at a bench is valid only while the station's using player is the survivor, and the window sets and clears it", function()
    has(lua("shared/Entity/TimedActions/ISHandcraftAction.lua"), "if (not self.isoObject) or (not self.isoObject:isUsingPlayer(self.character)) then")
    local window = lua("client/Entity/ISUI/ISBaseEntityWindow.lua")
    has(window, "o.entity:setUsingPlayer(o.player);")
    has(window, "self.entity:setUsingPlayer(nil);")
    -- A craft stops in the dark unless its recipe is tagged CanBeDoneInDark; the forge and furnace recipes are not.
    has(lua("shared/Entity/TimedActions/ISHandcraftAction.lua"), 'not self.craftRecipe:getTags():contains("CanBeDoneInDark") and self.character:tooDarkToRead() then')
    for _, path in ipairs({"blacksmith/craftRecipes/recipes_blacksmith_tools.txt", "blacksmith/craftRecipes/recipes_blacksmith_furnace_ii.txt"}) do
        assert(not entity(path):find("CanBeDoneInDark", 1, true), path)
    end
end)

check("mining: the menu walks beside the deposit, equips a pickaxe, sledgehammer, club hammer or stone maul and queues the game's action, which pays the XP Mining.lua says", function()
    local menu = lua("client/ISUI/ISWorldObjectContextMenu.lua")
    has(menu, "ISWorldObjectContextMenu.onRemoveGroundCoverItemHammerOrPickAxe = function(worldobjects, player, object)")
    has(menu, "item:hasTag(ItemTag.STONE_MAUL) or item:hasTag(ItemTag.SLEDGEHAMMER) or item:hasTag(ItemTag.CLUB_HAMMER) or item:hasTag(ItemTag.PICK_AXE)")
    local action = lua("shared/TimedActions/ISPickAxeGroundCoverItem.lua")
    has(action, "addSound(self.character, self.character:getX(),self.character:getY(),self.character:getZ(), 20, 10);")
    has(action, "if self.objectType == " .. string.char(34) .. "ironOreMedium" .. string.char(34) .. " then")
    has(action, "elseif self.objectType == " .. string.char(34) .. "FlintBoulder" .. string.char(34) .. " then")
    has(action, "o.maxTime = 300 - (character:getPerkLevel(Perks.Strength) * 10);")
end)

SecondNatureStockMedia = media
assert(loadfile("tests/autopilot/stations_craft.lua"))()
print("PASS " .. checks .. " installed station and mining checks")
