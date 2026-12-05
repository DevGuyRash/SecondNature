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

local Nutrition = require "SecondNature/Autopilot/Nutrition"
-- A row's words, as the item card's section rows hold them (Core/UI/Tooltip/Sections): a line of words, or a note.
local function words(row)
    if row.spans then
        local out = {}
        for _, word in ipairs(row.spans) do out[#out + 1] = word.text end
        return table.concat(out)
    end
    return row.note
end
local Clock = require "SecondNature/Autopilot/Clock"

-- ------------------------------------------------------------- food hover
do
    package.loaded["SecondNature/Autopilot/Options"] = {foodHover = function() return "always" end, dietGoal = function() return "balanced" end}
    local Hover = require "SecondNature/Autopilot/FoodHover"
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
    assert(words(lines[1]) == "Eating it all: +400 kcal, stored energy 800 to 1200", words(lines[1]))
    assert(words(lines[2]) == "This starts weight gain.")
    assert(words(lines[3]) == "Reaches the protein bonus to Strength XP.", "40 + 20 passes 50")
    assert(lines[4].segments and lines[5].cells[1].text == "Carbs 60 g", "grams where the game prints no label")
    assert(words(lines[#lines]) == "Eases 20 hunger, 20 kcal for each point.", "400 kcal over 20 hunger")
    -- At -500 kcal, still below the loss line after eating: still losing.
    lines = Hover.lines(body(-500, 200), beans)
    assert(words(lines[1]) == "Eating it all: +400 kcal, stored energy -500 to -100" and words(lines[2]) == "Weight keeps going down.", words(lines[2]))
    -- 40 g protein and 270 more overshoots the 300 g top of the bonus band.
    local steak = {kind = "Food", getCalories = function() return 300 end, getCarbohydrates = function() return 0 end,
        getLipids = function() return 10 end, getProteins = function() return 270 end, getHungerChange = function() return -0.1 end,
        isPackaged = function() return false end, getModData = function() return {} end}
    for _, line in ipairs(Hover.lines(body(0, 40), steak)) do
        assert(words(line) ~= "Reaches the protein bonus to Strength XP.", "no bonus past 300 g")
    end
    assert(Hover.recent(nil) == nil)
end
print("PASS the food hover says what eating it does to this survivor now")
-- ------------------------------------------------------------------ bait
do
    local Hover = require "SecondNature/Autopilot/FoodHover"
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
    local function texts(lines) local out = {} for _, line in ipairs(lines or {}) do if words(line) then out[#out + 1] = words(line) end end return table.concat(out, " / ") end
    -- Fishing 0 lands up to 1.4 kg: no Pike (5 kg). Rivers: 0.6, 0.3 and 0.1 of 1.0.
    -- Lakes add Carp: 0.6, 0.5, 0.3 of 1.5 (40%, 33%, 20%) and Cat after them. Gar
    -- does not like worms at all, so it is no catch.
    assert(texts(Hover.lines(angler, worm)) == "As bait on a rod with a reel, of the fish you catch at Fishing 0: / Rivers: Yellow Perch 60%, Gill 30%, Cat 10% (reel)"
        .. " / Lakes: Yellow Perch 40%, Carp 33%, Gill 20%, +1 more", texts(Hover.lines(angler, worm)))
    -- Fishing 8 lands the Pike: in rivers 0.9 of 1.9 is 47%, 0.6 is 32%, 0.3 is 16%.
    level = 8
    assert(words(Hover.bait(angler, worm)[2]) == "Rivers: Pike 47%, Yellow Perch 32%, Gill 16%, +1 more", words(Hover.bait(angler, worm)[2]))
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
-- --------------------------------------------------------- full tooltip
do
    local Hover = require "SecondNature/Autopilot/FoodHover"
    local Theme = require "SecondNature/Autopilot/Theme"
    local hours = 200
    getGameTime = function()
        return {getMinutesPerDay = function() return 90 end, getTimeOfDay = function() return 9.5 end, getWorldAgeHours = function() return hours end}
    end
    local nextId = 1000
    local function food(fields)
        nextId = nextId + 1
        local f = {kind = "Food", id = nextId, age = 1, fresh = 3, rots = 5, hunger = -0.075, thirst = 0, boredom = 0, unhappy = 0, stress = 0,
            endurance = 0, fatigue = 0, cookable = false, cooked = false, burnt = false, frozen = false, heat = 1, cooking = 0, cook = 0, burn = 0,
            dangerous = false, micro = false, weight = 0.4}
        for k, v in pairs(fields or {}) do f[k] = v end
        local api = {getID = "id", getAge = "age", getOffAge = "fresh", getOffAgeMax = "rots", getHungerChange = "hunger", getThirstChange = "thirst",
            getBoredomChange = "boredom", getUnhappyChange = "unhappy", getStressChange = "stress", getEnduranceChange = "endurance",
            getFatigueChange = "fatigue", isCookable = "cookable", isCooked = "cooked", isBurnt = "burnt", isFrozen = "frozen", getHeat = "heat",
            getCookingTime = "cooking", getMinutesToCook = "cook", getMinutesToBurn = "burn", isbDangerousUncooked = "dangerous",
            isBadInMicrowave = "micro", getUnequippedWeight = "weight"}
        for method, field in pairs(api) do f[method] = function(self) return self[field] end end
        f.getDisplayName = function() return "Skinned Mouse" end
        return f
    end
    local function texts(lines) local out = {} for _, line in ipairs(lines) do out[#out + 1] = words(line) or "" end return out end
    local function find(lines, pattern) for _, text in ipairs(texts(lines)) do if text:find(pattern, 1, true) then return text end end end
    -- State, coloured: stale (age 4 between 3 and 5) and uncooked, dangerous so in red.
    local mouse = food({age = 4, cookable = true, cook = 20, burn = 40, dangerous = true, boredom = 10, unhappy = 20})
    local state = Hover.state(mouse)
    assert(Theme.joinSpans(state) == "Stale, Uncooked" and state[1][2] == "warn" and state[3][2] == "bad")
    -- Hunger as the game prints it, truncated: -0.075 is -7. Boredom and unhappiness are bad going up.
    local effects = Hover.effects(mouse)
    assert(effects[1].label == "Hunger" and effects[1].value == -7 and effects[1].good, "the game's -7, not 8")
    local unhappy
    for _, e in ipairs(effects) do if e.label == "Unhappiness" then unhappy = e end end
    assert(unhappy.value == 20 and not unhappy.good)
    -- Freshness: first seen, a day a day ("about"): rots in 1 day of age = 1 game day.
    local lines = Hover.fullLines({}, mouse)
    local fresh = find(lines, "Rots in")
    assert(fresh and fresh:find("Rots in about", 1, true) and not fresh:find("Stale in", 1, true), fresh)
    -- Seen again two game hours later, 0.25 days older: it ages 0.125 days an hour (a fridge
    -- would be slower), so the 0.75 days left to rot take 6 hours, and the estimate goes.
    hours, mouse.age = hours + 2, 4.25
    fresh = find(Hover.fullLines({}, mouse), "Rots in")
    assert(fresh:find("Rots in 6h", 1, true) and not fresh:find("about", 1, true), fresh)
    -- Frozen food is not ageing.
    assert(find(Hover.fullLines({}, food({frozen = true})), "Not ageing while frozen."))
    -- Cooking: at heat 3 the game cooks 2 a minute; 5 of 20 done is 25%, 15 left take 7.5
    -- minutes, shown rounded up as every time is: 8m.
    local pie = food({cookable = true, cook = 20, burn = 40, heat = 3, cooking = 5, hunger = 0})
    lines = Hover.fullLines({}, pie)
    assert(find(lines, "Cooking 25%: cooked in 8m"), table.concat(texts(lines), " | "))
    assert(find(lines, "Burns in 18m"), "35 to burning at 2 a minute: 17.5, rounded up")
    -- Measured from the pie itself three game minutes later (cooking grows in steps, so
    -- never over less): it went 5 to 14, 3 a minute: 6 left is 2 minutes, 70% done.
    hours, pie.cooking = hours + 3 / 60, 14
    assert(find(Hover.fullLines({}, pie), "Cooking 70%: cooked in 2m"), table.concat(texts(Hover.fullLines({}, pie)), " | "))
    -- Cooked and still on the heat: take it off before it burns.
    pie.cooked, pie.cooking = true, 30
    assert(find(Hover.fullLines({}, pie), "Cooked. Burns in"):find("take it off the heat.", 1, true))
    -- Not heating: how long it needs in a hot oven (20 at 2 a minute: 10 minutes), and the danger said.
    lines = Hover.fullLines({}, mouse)
    assert(find(lines, "Needs cooking: about 10m") and find(lines, "Dangerous uncooked: cook it before eating."))
    -- Ours replaces the game's for food unless the settings say otherwise.
    package.loaded["SecondNature/Autopilot/Options"].foodTooltip = function() return "full" end
    assert(Hover.replaces(mouse) and not Hover.replaces({kind = "Normal"}))
    -- "Nutrition on food: Never" turns off only the nutrition rows, not the tooltip.
    package.loaded["SecondNature/Autopilot/Options"].foodHover = function() return "off" end
    assert(Hover.replaces(mouse))
    package.loaded["SecondNature/Autopilot/Options"].foodHover = function() return "always" end
    package.loaded["SecondNature/Autopilot/Options"].foodTooltip = function() return "below" end
    assert(not Hover.replaces(mouse))
    -- Toast has nothing to cook (0 minutes) but burns at 20: at heat 3, 2 a minute,
    -- 10 done leaves 5 minutes, and no "Cooking" line.
    local toast = food({cookable = true, cook = 0, burn = 20, heat = 3, cooking = 10, hunger = 0})
    lines = Hover.fullLines({}, toast)
    assert(find(lines, "Burns in 5m") and not find(lines, "Cooking "), table.concat(texts(lines), " | "))
    -- Tainted food is said only where the server shows tainted water.
    local tainted = food({isTainted = function() return true end})
    local shown = false
    getSandboxOptions = function() return {getOptionByName = function() return {getValue = function() return shown end} end} end
    assert(not find(Hover.fullLines({}, tainted), "Unsafe"))
    shown = true
    assert(find(Hover.fullLines({}, tainted), "Unsafe for consumption. Sterilize in a microwave."), "the game's words, plastic: a microwave")
    tainted.hasMetal = function() return true end
    assert(find(Hover.fullLines({}, tainted), "Sterilize in an oven or over a fire."))
    -- Hunger exactly as the game prints it. Java hands Lua the float itself: -0.08 is
    -- -0.0799999982, and the game multiplies by 100 in floats, then cuts: -8, not -7.
    -- (Each value here is the float, and each answer Java's (int)(f * 100f).)
    for _, case in ipairs({{-0.07999999821186066, -8}, {-0.11999999731779099, -12}, {-0.28999999165534973, -29},
            {-0.07500000298023224, -7}, {-0.009999999776482582, -1}, {-0.07000000029802322, -7}}) do
        local got = Hover.effects(food({hunger = case[1]}))[1].value
        assert(got == case[2], case[1] .. " gave " .. got)
    end
    -- What the game also says: an egg is only a slight danger raw; what a dish contains;
    -- better hot while cold; and the hunger the game hides stays hidden.
    ItemTag = {EGG = "egg", HIDE_HUNGER_CHANGE = "hide"}
    local egg = food({cookable = true, cook = 10, burn = 30, dangerous = true, hasTag = function(_, tag) return tag == "egg" end})
    lines = Hover.fullLines({}, egg)
    assert(find(lines, "Can cause illness or nausea if eaten uncooked.") and not find(lines, "Dangerous uncooked"))
    local list = function(values) return {size = function() return #values end, get = function(_, i) return values[i + 1] end} end
    getScriptManager = function() return {getItem = function(_, t) return {getDisplayName = function() return ({["Base.Carrots"] = "Carrots", ["Base.Salt"] = "Salt"})[t] end} end} end
    local stew = food({cooked = true, getExtraItems = function() return list({"Base.Carrots", "Base.Salt", "Base.Carrots"}) end,
        isGoodHot = function() return true end})
    lines = Hover.fullLines({}, stew)
    assert(find(lines, "Contains: Carrots x2, Salt") and find(lines, "Better hot."), table.concat(texts(lines), " | "))
    -- Cooking takes unhappiness away only where the game's script says so: a potato, not a pie.
    -- Read from the script bodies the game keeps for each item (mod, body, mod, body...,
    -- in load order); the last value set wins, as when the game applies them.
    local function scripted(fullType, bodies)
        return food({cookable = true, cook = 20, burn = 60, unhappy = 5, getFullType = function() return fullType end,
            getScriptItem = function() return {getLoadedScriptBodies = function() return list(bodies) end} end})
    end
    -- (A body as the game keeps it: "item Potato { ... }", the item's header included.)
    local potato = scripted("Base.Potato", {"pz-vanilla", "item Potato\n{\n DisplayName = Potato,\n RemoveUnhappinessWhenCooked = true,\n UnhappyChange = 5,\n}"})
    local pie = scripted("Base.PieWhole", {"pz-vanilla", "{ DisplayName = Pie, UnhappyChange = 5, }"})
    assert(find(Hover.fullLines({}, potato), "Cook to remove happiness malus.") and not find(Hover.fullLines({}, pie), "happiness malus"))
    -- A modded item, any letter case; and a mod overriding a vanilla item to false.
    local fish = scripted("MyMod.Eel", {"mymod", "{ removeunhappinesswhencooked=TRUE, }"})
    local squash = scripted("Base.Squash", {"pz-vanilla", "{ RemoveUnhappinessWhenCooked = true, }", "othermod", "{ RemoveUnhappinessWhenCooked = false, }"})
    assert(Hover.removesUnhappiness(fish) and not Hover.removesUnhappiness(squash))
    -- As the game parses it (ScriptParser, Item.DoParam, Boolean.parseBoolean): a value
    -- counts only once a comma ends it; only "true" is true, so "0" or "true1" set false;
    -- the key is matched whole; a nested block's own parameters are not the item's.
    local flag = function(text) return Hover.lastFlag(text, "removeunhappinesswhencooked", false) end
    assert(not flag("{ RemoveUnhappinessWhenCooked = true }"), "no comma: never read")
    assert(not flag("{ RemoveUnhappinessWhenCooked = true1, }") and not flag("{ RemoveUnhappinessWhenCooked = yes, }"))
    assert(not flag("{ RemoveUnhappinessWhenCooked = true, RemoveUnhappinessWhenCooked = 0, }"), "a later 0 sets false")
    assert(not flag("{ NoRemoveUnhappinessWhenCooked = true, }"), "a longer key is another key")
    assert(not flag("{ component X { RemoveUnhappinessWhenCooked = true, } }"), "inside a nested block")
    assert(not flag("item Pie { component X { RemoveUnhappinessWhenCooked = true, } Weight = 1, }"), "nested, with the header")
    assert(flag("{ component X { A = 1, } RemoveUnhappinessWhenCooked = True, }"))
    -- A script reload (a new version) is read again, not taken from the cache.
    local version, bodies = 1, {"pz-vanilla", "{ RemoveUnhappinessWhenCooked = true, }"}
    local leek = food({getFullType = function() return "Base.Leek" end,
        getScriptItem = function() return {getScriptVersion = function() return version end, getLoadedScriptBodies = function() return list(bodies) end} end})
    assert(Hover.removesUnhappiness(leek))
    bodies, version = {"pz-vanilla", "{ RemoveUnhappinessWhenCooked = false, }"}, 2
    assert(not Hover.removesUnhappiness(leek), "reloaded: read again")
    -- The item's own script tooltip, translated.
    getText = function(key) return key == "Tooltip_CanOpener" and "Needs a can opener to be opened." or key end
    assert(find(Hover.fullLines({}, food({getTooltip = function() return "Tooltip_CanOpener" end})), "Needs a can opener to be opened."))
    getText = nil
    local hidden = food({hasTag = function(_, tag) return tag == "hide" end})
    assert(Hover.effects(hidden)[1] == nil or Hover.effects(hidden)[1].label ~= "Hunger")
    -- The section of the item card: food with "Food tooltip" full is a card of its own in place of the game's tooltip, its
    -- rows the full ones, then the nutrition rows after a gap; below, only the nutrition rows, under the game's tooltip;
    -- below with "Nutrition on food" off, nothing; not food nor bait, nothing.
    package.loaded["SecondNature/Autopilot/Options"].foodTooltip = function() return "full" end
    local survivor = {getNutrition = function() return nil end, hasTrait = function() return false end, getModData = function() return {} end}
    local section = Hover.section(pie, survivor)
    assert(section.mode == "replace" and find(section.rows, "Needs cooking: about 10m"), table.concat(texts(section.rows), " | "))
    package.loaded["SecondNature/Autopilot/Options"].foodTooltip = function() return "below" end
    section = Hover.section(pie, survivor)
    assert(section == nil or (section.mode == "below" and not find(section.rows, "Needs cooking")), "below: no full rows")
    local nutritious = food({getCalories = function() return 400 end, getCarbohydrates = function() return 60 end, getLipids = function() return 4 end,
        getProteins = function() return 20 end, isPackaged = function() return false end})
    section = Hover.section(nutritious, survivor)
    assert(section and section.mode == "below" and find(section.rows, "400 kcal") and not find(section.rows, "Rots in"), section and table.concat(texts(section.rows), " | "))
    package.loaded["SecondNature/Autopilot/Options"].foodHover = function() return "off" end
    assert(Hover.section(nutritious, survivor) == nil, "nutrition off, below: nothing")
    package.loaded["SecondNature/Autopilot/Options"].foodHover = function() return "always" end
    assert(Hover.section({kind = "Normal", getFullType = function() return "Base.Sock" end}, survivor) == nil, "not food: nothing")
    -- Every row is one the item card takes (Core/UI/Tooltip/Sections leaves out anything that is not a row).
    local Sections = require "SecondNature/Core/UI/Tooltip/Sections"
    package.loaded["SecondNature/Autopilot/Options"].foodTooltip = function() return "full" end
    for _, item in ipairs({pie, mouse, stew, nutritious, toast}) do
        local rows = Hover.section(item, survivor).rows
        local group = Sections.group({rows = rows}, nil, "replace")
        assert(group and #group.rows == #rows, #rows .. " rows, " .. (group and #group.rows or 0) .. " taken")
    end
end
print("PASS the full food tooltip: state, freshness and cooking measured from the item, the game's numbers")
print("Food hover PASS")
