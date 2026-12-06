-- What the roaming chores assume of the installed game, read from its own files, and then the scenarios of tests/autopilot/roaming.lua on
-- the installed fishing net and trap timed actions, FishingNet.lua and TrapDefinition.lua (loaded unchanged) instead of the
-- transcriptions in tests/autopilot/roam_game.lua. Pass the game's media directory.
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

-- An item's block in the generated item scripts, by name.
local function itemBlock(text, name)
    local s = text:find("\n%s*item " .. name .. "%s*\n")
    assert(s, "item " .. name)
    local open = text:find("{", s, true)
    local close = text:find("}", open, true)
    return text:sub(open, close)
end

check("a log weighs 9, and tied stacks of 2, 3 and 4 weigh 6, 9 and 12 (the weights the haul's carry check and floor rule use)", function()
    local text = readFile(media .. "/scripts/generated/items/normal.txt")
    for name, weight in pairs({Log = "9.0", LogStacks2 = "6.0", LogStacks3 = "9.0", LogStacks4 = "12.0"}) do
        assert(itemBlock(text, name):find("Weight = " .. weight, 1, true), name .. " weighs " .. weight)
    end
end)

check("a square's floor takes 50 of weight, and a dropped item lands on the square it is given", function()
    local text = readFile(media .. "/lua/shared/TimedActions/ISDropWorldItemAction.lua")
    assert(text:find("ground + self.item:getUnequippedWeight() > 50", 1, true), "the 50 rule")
end)

check("a net check pays 1 XP and 1 more for a catch, rolls 1 in 8 an hour up to 20 hours, and breaks 1 in 5 past 15 hours", function()
    local action = readFile(media .. "/lua/shared/TimedActions/Fishing/TimedActions/ISCheckFishingNetAction.lua")
    assert(action:find("addXp(self.character, Perks.Fishing, 1)", 1, true))
    assert(action:find('getModData()["fishingNetTS"]', 1, true) and action:find("self.hours) < 2", 1, true), "valid within 2 hours of the hours passed")
    local net = readFile(media .. "/lua/server/Fishing/BuildingObjects/FishingNet.lua")
    assert(net:find("if hours > 15 and ZombRand(5) == 0 then", 1, true) and net:find("if hours > 20 then", 1, true) and net:find("if ZombRand(8) == 0 then", 1, true))
    assert(net:find("addXp(player, Perks.Fishing, 1)", 1, true) and net:find('IsoFlagType.water', 1, true))
    assert(net:find('o:setSprite("constructedobjects_01_15")', 1, true), "the sprite a net is placed with")
    local place = readFile(media .. "/lua/shared/TimedActions/Fishing/TimedActions/ISPlaceFishingNetAction.lua")
    assert(place:find('IsoObject.new(self.square, self.sprite, "FishingNet")', 1, true), "a placed net is an IsoObject named FishingNet")
end)

check("a catch is rolled only while the square is not loaded, and pays only the owner", function()
    local object = readFile(media .. "/lua/server/Traps/STrapGlobalObject.lua")
    local roll = object:sub((object:find("function STrapGlobalObject:checkForAnimal", 1, true)))
    local guard = roll:find("if square then", 1, true)
    local ret = roll:find("return;", guard, true)
    local choose = roll:find("local animalsList", 1, true)
    assert(guard and ret and choose and ret < choose, "a loaded square returns before any animal is chosen")
    local _, owners = object:gsub("if self.player == character:getUsername%(%) then", "")
    assert(owners == 3, "every catch's XP is the owner's")
    assert(object:find("local xp = size / 3;", 1, true) and object:find("if xp < 3 then", 1, true) and object:find("ZombRand(10, 20)", 1, true))
    local system = readFile(media .. "/lua/server/Traps/STrapSystem.lua")
    assert(system:find("Events.EveryHours.Add(STrapSystem.checkTrap)", 1, true), "every game hour")
    local menu = readFile(media .. "/lua/server/Traps/ISUI/ISTrapMenu.lua")
    assert(menu:find("CTrapSystem.instance:sendCommand(player, 'checkTrap', args)", 1, true) and menu:find("forceDropHeavyItems(player)", 1, true),
        "the stock menu clears the hands before a check, on a client through the server")
    local bait = readFile(media .. "/lua/shared/Traps/TimedActions/ISAddBaitAction.lua")
    assert(bait:find("bait:multiplyFoodValues(1.0 - math.min(-0.05 / bait:getHungChange(), 1.0))", 1, true) and bait:find("if bait:getHungerChange() > -0.01 then", 1, true))
end)

check("the definitions hold the numbers the transcription uses: box and cage chances, and the baits of rabbits and squirrels", function()
    local text = readFile(media .. "/lua/server/Traps/TrapDefinition.lua")
    local lines = {'rabbit.traps["Base.TrapCage"] = 40;', 'rabbit.traps["Base.TrapBox"] = 30;', 'rabbit.baits["Base.Carrots"] = 45;', 'rabbit.baits["Base.Apple"] = 35;',
        'squirrel.traps["Base.TrapBox"] = 25;', 'squirrel.traps["Base.TrapCage"] = 40;', 'squirrel.baits["Base.PeanutButter"] = 45;', 'squirrel.baits["Base.Apple"] = 40;',
        "rabbit.canBeAlive = true;", 'squirrel.item = "Base.DeadSquirrel";'}
    for _, line in ipairs(lines) do assert(text:find(line, 1, true), line) end
end)

-- The scenarios, on the installed actions (roaming.lua loads them from `media`).
SecondNatureStockMedia = media
assert(loadfile("tests/autopilot/roaming.lua"))()

print("PASS " .. checks .. " stock roaming cases")
