-- The food hover: what eating all of a food does to this survivor now,
-- against the game's calorie lines and protein band, worked by hand.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
package.loaded["PZAPI/ModOptions"] = true
for _, name in ipairs({"ISApplyBandage", "ISRemoveGlass", "ISRemoveBullet", "ISDisinfect", "ISStitch", "ISSplint",
        "ISCleanBurn", "ISComfreyCataplasm", "ISGarlicCataplasm", "ISPlantainCataplasm"}) do
    package.loaded["TimedActions/" .. name] = true
end
local function near(a, b, tolerance) return math.abs(a - b) <= (tolerance or 1e-6) end

local now, minutesPerDay, timeOfDay = 1000, 90, 9.5
function getTimestampMs() return now end
function getGameTime()
    return {getMinutesPerDay = function() return minutesPerDay end, getTimeOfDay = function() return timeOfDay end,
        getWorldAgeHours = function() return 100 end}
end
function instanceof(value, kind) return type(value) == "table" and value.kind == kind end
CharacterTrait = {WEIGHT_GAIN = "slow", WEIGHT_LOSS = "fast", DISCIPLINED = "disciplined", NUTRITIONIST = "nutritionist",
    NUTRITIONIST2 = "nutritionist2", ILLITERATE = "illiterate"}
UIFont = {Small = 1, Medium = 2, Large = 3}
function getTextManager()
    return {getFontHeight = function() return 16 end, MeasureStringX = function(_, _, text) return #tostring(text) * 7 end}
end

local Nutrition = require "AutoMindful/Nutrition"
local Clock = require "AutoMindful/Clock"

-- ------------------------------------------------------------- food hover
do
    package.loaded["AutoMindful/Options"] = {foodHover = function() return "always" end, dietGoal = function() return "balanced" end}
    local Hover = require "AutoMindful/FoodHover"
    local function body(calories, protein)
        return {getNutrition = function() return {getWeight = function() return 80 end, getCalories = function() return calories end,
                getCarbohydrates = function() return 0 end, getLipids = function() return 0 end, getProteins = function() return protein end,
                isIncWeight = function() return false end, isIncWeightLot = function() return false end, isDecWeight = function() return false end,
                canAddFitnessXp = function() return true end} end,
            hasTrait = function() return false end, isAsleep = function() return false end, isPlayerMoving = function() return false end,
            getBodyDamage = function() return {getThermoregulator = function() return {getEnergyMultiplier = function() return 1 end} end} end,
            getModData = function() return {} end}
    end
    local beans = {kind = "Food", getCalories = function() return 400 end, getCarbohydrates = function() return 60 end,
        getLipids = function() return 4 end, getProteins = function() return 20 end, getHungerChange = function() return -0.2 end,
        isPackaged = function() return false end, getModData = function() return {} end}
    -- 800 kcal now, 400 more: past the 1000 gain line.
    local lines = Hover.lines(body(800, 40), beans)
    assert(lines[1].text == "Eating it all: +400 kcal, stored energy 800 to 1200", lines[1].text)
    assert(lines[2].text == "This starts weight gain.")
    assert(lines[3].text == "Reaches the protein bonus to Strength XP.", "40 + 20 passes 50")
    assert(lines[4].bar and lines[5].cells[1].text == "Carbs 60 g", "grams where the game prints no label")
    assert(lines[#lines].text == "Eases 20 hunger, 20 kcal for each point.", "400 kcal over 20 hunger")
    -- At -500 kcal, still below the loss line after eating: still losing.
    lines = Hover.lines(body(-500, 200), beans)
    assert(lines[1].text == "Eating it all: +400 kcal, stored energy -500 to -100" and lines[2].text == "Weight keeps going down.", lines[2].text)
    -- 40 g protein and 270 more overshoots the 300 g top of the bonus band.
    local steak = {kind = "Food", getCalories = function() return 300 end, getCarbohydrates = function() return 0 end,
        getLipids = function() return 10 end, getProteins = function() return 270 end, getHungerChange = function() return -0.1 end,
        isPackaged = function() return false end, getModData = function() return {} end}
    for _, line in ipairs(Hover.lines(body(0, 40), steak)) do
        assert(line.text ~= "Reaches the protein bonus to Strength XP.", "no bonus past 300 g")
    end
    assert(Hover.recent(nil) == nil)
end
print("PASS the food hover says what eating it does to this survivor now")
-- ------------------------------------------------------------------ bait
do
    local Hover = require "AutoMindful/FoodHover"
    -- A small fishing table in the game's shape. With a bait on the hook the game
    -- picks among the fish it can land in that water, each by how much it likes
    -- the bait, so a fish's share is its liking over the sum of them.
    local function fish(itemType, liking, maxWeight, river, lake, predator)
        return {itemType = itemType, lure = {["Base.Worm"] = liking}, maxWeight = maxWeight, isRiver = river, isLake = lake, isPredator = predator}
    end
    Fishing = {lure = {Worms = {["Base.Worm"] = {}}, ArtificalLure = {["Base.JigLure"] = {}}, All = {}},
        Utils = {skillSizeLimit = {[0] = 1.4, [8] = 27}},
        fishes = {fish("Base.Perch", 0.6, 1, true, true), fish("Base.Gill", 0.3, 1, true, true), fish("Base.Cat", 0.1, 1, true, true, true),
            fish("Base.Pike", 0.9, 5, true, true), fish("Base.Carp", 0.5, 1, false, true), fish("Base.Gar", 0, 1, true, true)}}
    local names = {["Base.Perch"] = "Yellow Perch"}
    function getScriptManager() return {FindItem = function(_, t) return names[t] and {getDisplayName = function() return names[t] end} end} end
    Perks = {Fishing = "Fishing"}
    local level = 0
    local angler = {getPerkLevel = function() return level end}
    local worm = {kind = "Food", getFullType = function() return "Base.Worm" end, isCooked = function() return false end,
        getCalories = function() return 0 end, getCarbohydrates = function() return 0 end, getLipids = function() return 0 end,
        getProteins = function() return 0 end, getHungerChange = function() return 0 end}
    local function texts(lines) local out = {} for _, line in ipairs(lines or {}) do if line.text then out[#out + 1] = line.text end end return table.concat(out, " / ") end
    -- Fishing 0 lands up to 1.4 kg: no Pike (5 kg). Rivers: 0.6, 0.3 and 0.1 of 1.0.
    -- Lakes add Carp: 0.6, 0.5, 0.3 of 1.5 (40%, 33%, 20%) and Cat after them. Gar
    -- does not like worms at all, so it is no catch.
    assert(texts(Hover.lines(angler, worm)) == "As bait on a rod with a reel, of the fish you catch at Fishing 0: / Rivers: Yellow Perch 60%, Gill 30%, Cat 10% (reel)"
        .. " / Lakes: Yellow Perch 40%, Carp 33%, Gill 20%, +1 more", texts(Hover.lines(angler, worm)))
    -- Fishing 8 lands the Pike: in rivers 0.9 of 1.9 is 47%, 0.6 is 32%, 0.3 is 16%.
    level = 8
    assert(Hover.bait(angler, worm)[2].text == "Rivers: Pike 47%, Yellow Perch 32%, Gill 16%, +1 more", Hover.bait(angler, worm)[2].text)
    -- Cooked, the game no longer lets it go on a hook.
    worm.isCooked = function() return true end
    assert(texts(Hover.bait(angler, worm)) == "Cooked, so it is no longer fishing bait.")
    -- A lure that is not food still gets the line, even when no fish takes it.
    local jig = {kind = "Normal", getFullType = function() return "Base.JigLure" end}
    assert(Hover.isBait(jig) and texts(Hover.lines(angler, jig)) == "As bait on a rod with a reel, of the fish you catch at Fishing 8: / None that you can land yet takes it.")
    -- Not bait: nothing added.
    assert(not Hover.isBait({getFullType = function() return "Base.Bread" end}) and Hover.bait(angler, {getFullType = function() return "Base.Bread" end}) == nil)
    Fishing = nil
    assert(not Hover.isBait(worm), "without the game's fishing table, nothing is claimed")
end
print("PASS a bait says which fish it brings in, by the game's own odds")
print("Food hover PASS")
