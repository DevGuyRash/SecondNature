-- What 0.29.0's chores assume of the installed game, read from its own files, and then the scenarios of tests/autopilot/stations_chores.lua
-- with the installed ISRadioInteractions.lua paying the media XP. Pass the game's media directory.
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

check("a harvest pays its owner health / 2 + 25 Farming XP (15 less after bad care), 1 to 100, and is the only farming XP", function()
    local system = lua("server/Farming/SFarmingSystem.lua")
    local gain = system:sub((system:find("function SFarmingSystem:gainXp", 1, true)))
    has(gain, "local xp = luaObject.health / 2")
    has(gain, "xp = xp - 15")
    has(gain, "xp = xp + 25")
    has(gain, "if xp > 100 then")
    has(gain, "elseif xp < 1 then")
    has(lua("shared/Farming/TimedActions/ISHarvestPlantAction.lua"), "function ISHarvestPlantAction:new(character, plant, maxTimeInit)")
    for _, name in ipairs({"ISWaterPlantAction", "ISCurePlantAction", "ISSeedActionNew", "ISPlowAction", "ISFertilizeAction"}) do
        assert(not lua("shared/Farming/TimedActions/" .. name .. ".lua"):find("addXp", 1, true), name .. " pays no XP")
    end
end)

check("a water use is 0.2 litres and 10 points, at most what takes the crop to 100; the menu's actions take the arguments Crops gives", function()
    has(lua("shared/defines.lua"), "farmingFluidContainerMillilitresPerUse = 200,")
    local menu = lua("client/Farming/ISUI/ISFarmingMenu.lua")
    has(menu, "local missingWaterUse = math.ceil((100 - plant.waterLvl) / 10);")
    has(menu, 'if fluidTypeString == "Water" or fluidTypeString == "TaintedWater" then')
    has(menu, "function ISFarmingMenu.walkToPlant(playerObj, square)")
    has(menu, "ISHarvestPlantAction:new(playerObj, plantToharvest, 100)")
    has(menu, "ISTimedActionQueue.add(ISSeedActionNew:new(playerObj, seed, typeOfSeed, plant))")
    has(menu, 'getSandboxOptions():getOptionByName("PlantGrowingSeasons"):getValue() == true')
    has(lua("shared/Farming/TimedActions/ISCurePlantAction.lua"), "function ISCurePlantAction:new(character, item, uses, plant, maxTimeInit, cure)")
    has(lua("shared/Farming/TimedActions/ISWaterPlantAction.lua"), "function ISWaterPlantAction:new(character, item, uses, sq, maxTimeInit)")
    has(menu, "ISWaterPlantAction:new(playerObj, handItem, use, sq, 20 + (6 * use))")
    local plant = lua("server/Farming/SPlantGlobalObject.lua")
    local _, kills = plant:gsub("local kill = 10 %+ skill", "")
    assert(kills == 4, "each cure use takes 10 plus the Farming level off: " .. kills)
    for _, spray in ipairs({"GardeningSprayMilk", "GardeningSprayCigarettes", "SlugRepellent", "GardeningSprayAphids"}) do
        has(menu, '"' .. spray .. '"', "the menu cures with " .. spray)
    end
    local items = readFile(media .. "/scripts/generated/items/normal.txt")
    local can = items:sub(items:find("item WateredCan", 1, true), items:find("item WateredCan", 1, true) + 600)
    has(can, "Capacity = 8.0,", "a watering can holds 8 litres")
    local crops = lua("server/Farming/farming_vegetableconf_vegetables.lua")
    has(crops, "seedTypes = {", "crops name their seed kinds")
    has(crops, "sowMonth = {", "crops name their sowing months")
end)

check("hand watering is 0.05 litres a tick for 2 Animal Care XP, an egg from a nest box 1, and the menu's thresholds are 0.1", function()
    local water = lua("shared/TimedActions/Animals/ISGiveWaterToAnimal.lua")
    has(water, "self.item:getFluidContainer():removeFluid(0.05, false);")
    has(water, "addXp(self.character, Perks.Husbandry, 2);")
    has(water, "function ISGiveWaterToAnimal:new(character, animal, item)")
    local egg = lua("shared/TimedActions/Animals/ISHutchGrabEgg.lua")
    has(egg, "addXp(self.character, Perks.Husbandry, 1);")
    has(egg, "function ISHutchGrabEgg:new(character, nestbox, hutch)")
    local menu = lua("client/ISUI/Animal/ISAnimalContextMenu.lua")
    has(menu, "if animal:getStats():get(CharacterStat.THIRST) >= 0.1 then")
    has(menu, "if animal:getStats():get(CharacterStat.HUNGER) >= 0.1 then")
    has(lua("shared/TimedActions/Animals/ISFeedAnimalFromHand.lua"), "function ISFeedAnimalFromHand:new(character, animal, food)")
    has(lua("shared/TimedActions/Animals/ISPetAnimal.lua"), "function ISPetAnimal:new(character, animal)")
    has(lua("shared/TimedActions/Animals/ISShearAnimal.lua"), "function ISShearAnimal:new(character, animal, shear)")
end)

check("milking above stress 40 at Animal Care 7 or lower always fails (the chance is set to 120), and shearing has the same check", function()
    local milk = lua("shared/TimedActions/Animals/ISMilkAnimal.lua")
    has(milk, "if self.animal:getStress() > 40 and self.character:getPerkLevel(Perks.Husbandry) <= 7 then")
    has(milk, "chance = 120;")
    has(milk, "function ISMilkAnimal:new(character, animal, bucket, right, all)")
    has(lua("shared/TimedActions/Animals/ISShearAnimal.lua"), "if self.animal:getStress() > 40 and self.character:getPerkLevel(Perks.Husbandry) <= 7 then")
    local defs = lua("shared/Definitions/animal/ChickenDefinitions.lua") .. lua("shared/Definitions/animal/TurkeyDefinitions.lua")
    has(defs, 'eggType = "Base.Egg"')
    has(defs, 'eggType = "Base.TurkeyEgg"')
end)

check("a wash takes ceil(4 + 3 x blood + dirt) litres, through the menu's onWashClothing", function()
    has(lua("shared/TimedActions/ISWashClothing.lua"), "return Math.ceil(4 + (blood*3) + dirt)")
    has(lua("client/ISUI/ISWorldObjectContextMenu.lua"), "ISWorldObjectContextMenu.onWashClothing = function(playerObj, sink, soapList, washList, singleClothing)")
end)

check("media XP is 50 x the amount, none at or above LevelForMediaXPCutoff (3 by default), once a line; the skill codes are Media.codes", function()
    local interactions = lua("shared/RadioCom/ISRadioInteractions.lua")
    has(interactions, "if SandboxVars and (_player:getPerkLevel(_perk) >= SandboxVars.LevelForMediaXPCutoff) then return; end")
    has(interactions, "local amount = 50*_amount;")
    has(interactions, "if player:isKnownMediaLine(_guid) then")
    has(interactions, "if _player:getX() >= _x-5 and _player:getX() <= _x+5")
    has(lua("shared/Sandbox/Apocalypse.lua"), "LevelForMediaXPCutoff = 3,")
    local game = {}
    for code, perk in interactions:gmatch("Interactions%.(%u%u%u) = function%(_player, _amount%) doSkill%([^\n]-Perks%.(%a+)%); end") do game[code] = perk end
    local source = readFile("mods/SecondNature/common/media/lua/client/SecondNature/Autopilot/Media.lua")
    local codes = source:sub(source:find("Media.codes = ", 1, true), source:find("local number, try", 1, true))
    local ours, n = {}, 0
    for code, perk in codes:gmatch("(%u%u%u) = \"(%a+)\"") do ours[code] = perk; n = n + 1 end
    assert(n > 30, "the codes were read: " .. n)
    for code, perk in pairs(game) do assert(ours[code] == perk, code .. " raises " .. perk) end
    for code, perk in pairs(ours) do assert(game[code] == perk, code .. " is not a skill code of the game") end
    has(lua("shared/TimedActions/ISDeviceMediaAction.lua"), "function ISDeviceMediaAction:new(character, isRemove, secondaryItem, parameter)")
    local radio = lua("shared/RadioCom/ISRadioAction.lua")
    for _, mode in ipairs({"ToggleOnOff", "SetVolume", "SetChannel", "TogglePlayMedia"}) do has(radio, "function ISRadioAction:perform" .. mode .. "()") end
    has(radio, "function ISRadioAction:new(mode, character, device, secondaryItem)")
end)

-- The scenarios, with the installed ISRadioInteractions paying the media XP.
SecondNatureStockMedia = media
assert(loadfile("tests/autopilot/stations_chores.lua"))()

print("PASS " .. checks .. " stock station chore cases")
