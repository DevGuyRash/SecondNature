-- What 0.30.0's First Aid practice assumes of the installed game, read from its own files, and then the scenarios of
-- tests/autopilot/first_aid_practice.lua. Pass the game's media directory. (What the game's Java does, the foot-glass roll, the bandage
-- latch and the infection roll, is in GlassLoop.lua's and BandagePractice.lua's heads and in the plan, read from projectzomboid.jar.)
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
local function body(text, name)
    local at = text:find("function " .. name, 1, true)
    assert(at, name)
    return text:sub(at)
end

check("a dressing pays 5 First Aid XP only with the part's latch set and a clean dressing; one taken off comes back as its type", function()
    local bandage = lua("shared/TimedActions/ISApplyBandage.lua")
    has(bandage, "function ISApplyBandage:new(character, otherPlayer, item, bodyPart, doIt)")
    local complete = body(bandage, "ISApplyBandage:complete")
    has(complete, 'if string.match(self.item:getType(), "Dirty") then')
    has(complete, "if self.bodyPart:isGetBandageXp() and bandageLife > 0 then")
    has(complete, "addXp(self.character, Perks.Doctor, 5);")
    has(complete, "local bandage = instanceItem(self.bodyPart:getBandageType())")
    has(complete, "self.character:getInventory():AddItem(bandage);")
    has(complete, "if self.bodyPart:getBandageLife() <= 0 and not bandage:hasTag(ItemTag.REUSABLE_BANDAGE) then")
    -- Taking one off is valid on a client only when the part was dressed as the action was made: so it is its own step.
    has(bandage, "return self.wasBandaged")
end)

check("taking glass out pays 15 First Aid XP every time with no latch, and needs no item (tweezers only make it hurt less)", function()
    local glass = lua("shared/TimedActions/ISRemoveGlass.lua")
    has(glass, "function ISRemoveGlass:new(character, otherPlayer, bodyPart, handPain)")
    local complete = body(glass, "ISRemoveGlass:complete")
    has(complete, "addXp(self.character, Perks.Doctor, 15);")
    assert(not complete:sub(1, complete:find("addXp", 1, true)):find("if self.bodyPart", 1, true), "no latch before the XP")
    has(complete, "self.bodyPart:setHaveGlass(false);")
    local panel = lua("client/XpSystem/ISUI/ISHealthPanel.lua")
    has(panel, 'if item:hasTag(ItemTag.REMOVE_GLASS) or item:getType() == "SutureNeedleHolder" or item:getType() == "Tweezers" then')
end)

check("stitching pays 15 once a part and infects 1 time in 5 + 2.5 x level; disinfecting pays nothing", function()
    local stitch = lua("shared/TimedActions/ISStitch.lua")
    has(stitch, "function ISStitch:new(character, otherPlayer, item, bodyPart, doIt)")
    has(stitch, "if self.bodyPart:isGetStitchXp() then")
    has(stitch, "if ZombRand(5 + self.doctorLevel * 2.5) == 0 then")
    local disinfect = lua("shared/TimedActions/ISDisinfect.lua")
    has(disinfect, "function ISDisinfect:new(character, otherPlayer, alcohol, bodyPart)")
    assert(not disinfect:find("addXp", 1, true), "disinfecting pays no XP")
end)

check("socks and shoes come off and go back on with the game's own actions, each to its own slot", function()
    has(lua("shared/TimedActions/ISUnequipAction.lua"), "function ISUnequipAction:new(character, item, maxTimeInit, reason)")
    local wear = lua("shared/TimedActions/ISWearClothing.lua")
    has(wear, "function ISWearClothing:new(character, item)")
    has(wear, "WearClothingAnimations[ItemBodyLocation.SHOES]")
    has(wear, "WearClothingAnimations[ItemBodyLocation.SOCKS]")
end)

-- The scenarios.
assert(loadfile("tests/autopilot/first_aid_practice.lua"))()

print("PASS " .. checks .. " stock first aid practice cases")
