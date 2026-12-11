-- What the HUD's Vitals panel can show: one registry, built from the running
-- game. Every CharacterStat the game (or another mod) registers is a metric;
-- a stat a moodle shows reads through that moodle's own value and tier lines
-- (MoodleClock.kinds), so the panel and the moodle never disagree, and the
-- moodle's first tier is where a stat starts to count as a problem. Every
-- other moodle the game has is one too, read as its tier (0 to 4), and every
-- moodle another mod registers. A few
-- metrics are neither (health, body heat, felt infection, a cold, carried
-- weight, body weight and the nutrition values). The Knox infection is one of
-- them, read from the game's own infection level and flag, not the raw stat.
--
-- A metric: {id, group, label, about = what it is, Safe.read(player) -> value or
-- nil, min, max, good = "low" | "high" | "middle" | nil, lines = moodle tier
-- lines or nil, falling = lines fall as it worsens, warn = default problem
-- line, moodle = MoodleType name or nil, icon = texture path or nil,
-- format(value, player), percent = shown as a percentage (so it can count
-- either way), need = a need the Needs count setting turns (hunger, stress and
-- the like: the game has no such list), level = read
-- as a moodle's tier}.
--
-- Skills are metrics too, one per perk the game (or a mod) lists in
-- PerkFactory.PerkList, found at run time: group "Skills", sub = the perk's
-- category (its getParent()), skill = the perk's id. Its value is the level
-- plus the progress toward the next level, so the label says the level and
-- the bar the progress, both on the game's own XP lines (getTotalXpForLevel).
local MoodleClock = require "SecondNature/Autopilot/MoodleClock"
local Safe = require "SecondNature/Core/Lang/Safe"
local Theme = require "SecondNature/Core/UI/Theme"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Text = require "SecondNature/Core/Lang/Text"

local Metrics = {}

local moodleIcon = "media/ui/Moodles/48/"
-- How each known stat reads to a player: its group, words, which way is good,
-- the moodle picture for it, and what it is (its name is the game's). Anything
-- else (another mod's stat) goes to Other, named from its id, with no
-- direction assumed.
Metrics.known = {
    HUNGER = {need = true, group = "Survival", icon = "Status_Hunger",
        about = "How hungry the survivor is. Starving wears health down."},
    THIRST = {need = true, group = "Survival", icon = "Status_Thirst",
        about = "How thirsty the survivor is. At its worst, dehydration wears health down."},
    FATIGUE = {need = true, group = "Survival", icon = "Mood_Sleepy",
        about = "How tired the survivor is. Sleep brings it down; tired, they are slower and clumsier."},
    ENDURANCE = {group = "Survival", good = "high", icon = "Mood_Exhausted",
        about = "Breath for running, fighting and hard work. Low endurance slows every action; resting brings it back."},
    -- Fitness is a skill: its row is the Fitness perk's, in Skills.
    FITNESS = {hidden = true},
    STRESS = {need = true, group = "Mental", icon = "Mood_Stressed",
        about = "Stress, with a smoker's craving for a cigarette. It feeds unhappiness and, at its worst, hurts aim."},
    PANIC = {need = true, group = "Mental", icon = "Mood_Panicked",
        about = "Panic from zombies seen or heard. It shakes aim and narrows vision; it fades once safe."},
    UNHAPPINESS = {need = true, group = "Mental", icon = "Mood_Sad",
        about = "Unhappiness. At its worst the survivor works slowly and struggles to read. Comfort, books and good food help."},
    BOREDOM = {need = true, group = "Mental", icon = "Mood_Bored",
        about = "Boredom from doing nothing interesting. It feeds unhappiness; reading, music, TV or a change lowers it."},
    ANGER = {group = "Mental", icon = "Mood_Angry",
        about = "Anger, from frustration and some pains and traits."},
    MORALE = {group = "Mental", good = "high",
        about = "The game's sense of the survivor's spirits."},
    SANITY = {group = "Mental", good = "high",
        about = "The game's sanity value."},
    IDLENESS = {group = "Mental",
        about = "How long the survivor has been idle, as the game counts it."},
    NICOTINE_WITHDRAWAL = {group = "Mental",
        about = "A smoker's craving for a cigarette. It adds to stress until they smoke."},
    PAIN = {group = "Body", icon = "Mood_Pained",
        about = "Pain from wounds, fractures and stiffness. It slows actions and spoils sleep; painkillers ease it."},
    WETNESS = {need = true, group = "Body", icon = "Status_Wet",
        about = "How wet the survivor is. Wet clothes chill the body, risk a cold and add discomfort."},
    DISCOMFORT = {need = true, group = "Body", icon = "Mood_Discomfort",
        about = "Discomfort from wet, dirty or bloody clothing and the like. It adds to unhappiness."},
    SICKNESS = {need = true, group = "Body", icon = "Mood_Ill",
        about = "How sick the survivor feels: illness, food poisoning or an infection they can feel. At its worst it wears health down."},
    FOOD_SICKNESS = {group = "Body", icon = "Mood_Nauseous",
        about = "Food poisoning from rotten, raw or tainted food. It makes them sick and can kill."},
    POISON = {group = "Body", icon = "Mood_Nauseous",
        about = "Poison in the body, from poisoned food, bleach and the like. Deadly at high levels."},
    INTOXICATION = {need = true, group = "Body", icon = "Mood_Drunk",
        about = "How drunk the survivor is: steadier nerves, worse aim and balance."},
    TEMPERATURE = {group = "Body", good = "middle", icon = "Status_TemperatureHot",
        about = "Core body temperature. Too cold or too hot slows the survivor and harms them."},
    -- The Knox infection has its own metric (knox, below); the fever is part of
    -- what the survivor feels as Infection.
    ZOMBIE_INFECTION = {hidden = true}, ZOMBIE_FEVER = {hidden = true},
}
Metrics.groups = {"Survival", "Mental", "Body", "Nutrition", "Moodles", "Other", "Skills"}
Metrics.skillGroup = "Skills"
Metrics.maxLevel = 10
Metrics.groupAbout = {
    Survival = "Health, food, water, rest and endurance: what keeps the survivor alive and moving.",
    Mental = "Stress, panic, mood and boredom.",
    Body = "Pain, sickness, temperature and the state of the body.",
    Nutrition = "What they carry, their weight and what they have eaten.",
    Moodles = "Every other moodle the game has, by its tier (0 to 4).",
    Other = "Stats other mods add.",
    Skills = "Every skill the game and its mods have, in a group for each category: the level, and a bar filling toward the next.",
}
-- How each shows until the player chooses: "auto" shows (or only as a problem
-- with Only show problems on); "problem" shows once it passes its warning line.
-- The rare dangers wait until they matter; the rest is off.
Metrics.defaults = {health = "auto", HUNGER = "auto", THIRST = "auto", FATIGUE = "auto", ENDURANCE = "auto",
    STRESS = "auto", PANIC = "auto", UNHAPPINESS = "auto", BOREDOM = "auto",
    PAIN = "auto", SICKNESS = "auto", TEMPERATURE = "auto", WETNESS = "auto", DISCOMFORT = "problem",
    FOOD_SICKNESS = "problem", POISON = "problem", INTOXICATION = "problem", ANGER = "problem",
    NICOTINE_WITHDRAWAL = "problem", infection = "problem", knox = "problem", cold = "problem",
    carry = "auto", weight = "auto",
    BLEEDING = "problem", HYPOTHERMIA = "problem", HYPERTHERMIA = "problem", WINDCHILL = "problem"}

-- "NicotineWithdrawal" or "NICOTINE_WITHDRAWAL" as "Nicotine withdrawal".
local function words(id)
    local text = tostring(id):gsub("_", " "):gsub("(%l)(%u)", "%1 %2")
    text = string.lower(text)
    return (text:gsub("^%l", string.upper))
end

-- The game's own name for a stat, in the player's language: what its stats
-- panel calls it (IGUI_StatsAndBody_<Name>, the stat's id run together:
-- FOOD_SICKNESS is FoodSickness). A mod's stat can name itself the same way.
local function pascal(id)
    id = tostring(id)
    -- A mod's stat already in CamelCase (its own id) stays as it is.
    if not id:find("_") and id:find("%l") then return (id:gsub("^%l", string.upper)) end
    return (string.lower(id):gsub("^%l", string.upper):gsub("_(%w)", function(c) return string.upper(c) end))
end
function Metrics.gameName(id)
    if not getTextOrNull then return nil end
    local name = Safe.read(function() return getTextOrNull("IGUI_StatsAndBody_" .. pascal(id)) end, nil)
    return name ~= "" and name or nil
end

-- Any of the game's own words by key, else ours.
local function gameText(key, fallback)
    local text = getTextOrNull and Safe.read(function() return getTextOrNull(key) end, nil)
    return (text and text ~= "") and text or fallback
end

local function percentOf(value, metric)
    local span = metric.max - metric.min
    if span <= 0 then return 0 end
    return math.floor((value - metric.min) / span * 100 + 0.5)
end

-- The game's stats, as a list of CharacterStat objects. The registry's view of
-- its values is not a class Lua can call, but an ArrayList can be made from it.
local function stats()
    local list = {}
    local registry = CharacterStat and CharacterStat.REGISTRY
    local values = registry and ArrayList and Safe.read(function() return ArrayList.new(registry:values()) end, nil)
    local size = values and Safe.read(function() return values:size() end, 0) or 0
    for index = 0, size - 1 do
        local stat = Safe.read(function() return values:get(index) end, nil)
        if stat then list[#list + 1] = stat end
    end
    -- No registry to read (an older or changed game): the stats this file knows by name.
    if #list == 0 and CharacterStat then
        for name in pairs(Metrics.known) do
            local field = CharacterStat[name]
            if field ~= nil then list[#list + 1] = field end
        end
        table.sort(list, function(a, b) return tostring(a) < tostring(b) end)
    end
    return list
end

-- The name a stat goes by here: its CharacterStat field (HUNGER) when it is
-- one of the game's, so moodles and settings know it; its own id otherwise.
local function nameOf(stat)
    for name in pairs(Metrics.known) do
        local field = CharacterStat[name]
        if field ~= nil and field == stat then return name end
    end
    return Safe.read(function() return stat:getId() end, nil) or tostring(stat)
end

-- The moodle kind that shows a stat, if any.
local function kindFor(id)
    for _, kind in ipairs(MoodleClock.kinds) do
        if kind.stat == id and kind.lines then return kind end
    end
end

-- One metric from a CharacterStat.
function Metrics.fromStat(stat)
    local id = nameOf(stat)
    local info = Metrics.known[id] or {}
    if info.hidden then return nil end
    local kind = kindFor(id)
    local metric = {id = id, group = info.group or "Other", label = Metrics.gameName(id) or words(id), good = info.good,
        percent = true, need = info.need,
        about = info.about or ("A stat " .. ((info.group and "the game") or "another mod") .. " keeps: " .. words(id) .. "."),
        min = Safe.read(function() return stat:getMinimumValue() end, 0), max = Safe.read(function() return stat:getMaximumValue() end, 1),
        icon = info.icon and (moodleIcon .. info.icon .. ".png") or nil}
    if not info.group then metric.good = nil end
    if kind then
        metric.lines, metric.falling, metric.moodle = kind.lines, kind.falling, kind.name
        metric.good = metric.good or (kind.falling and "high" or "low")
        metric.read = kind.value
        metric.warn = kind.lines[1]
    else
        metric.read = function(player) return player:getStats():get(stat) end
        if metric.good == "low" or (metric.good == nil and info.group) then metric.good = "low" end
        if metric.good == "high" then metric.warn = metric.min + 0.75 * (metric.max - metric.min)
        elseif metric.good == "low" then metric.warn = metric.min + 0.25 * (metric.max - metric.min) end
    end
    metric.format = function(value) return percentOf(value, metric) .. "%" end
    if id == "TEMPERATURE" then
        -- Body temperature in degrees, as the game's option shows them; a problem
        -- a degree either side of 37 C.
        metric.min, metric.max, metric.warn, metric.ideal, metric.percent = 33, 41, 1, 37, false
        metric.format = function(value)
            local celsius = Safe.read(function() return getCore():getOptionDisplayAsCelsius() end, true)
            if celsius then return string.format("%.1f C", value) end
            return string.format("%.1f F", value * 9 / 5 + 32)
        end
    end
    return metric
end

-- The moodles no stat shows, read as their tier. Heavy load and discomfort
-- are stats already (carry, Discomfort); a cold reads as its strength.
Metrics.moodles = {
    {name = "BLEEDING", label = "Bleeding", icon = "Status_Bleeding", about = "The game's Bleeding moodle: how many wounds bleed. Bleeding drains health until dressed."},
    {name = "INJURED", label = "Injured", icon = "Status_InjuredMinor", about = "The game's Injured moodle: how badly hurt the survivor is overall."},
    {name = "HYPOTHERMIA", label = "Hypothermia", icon = "Status_TemperatureLow", about = "The game's Hypothermia moodle: dangerously cold. Warm clothes, shelter and a fire help."},
    {name = "HYPERTHERMIA", label = "Hyperthermia", icon = "Status_TemperatureHot", about = "The game's Hyperthermia moodle: dangerously hot. Shed layers, rest and drink."},
    {name = "WINDCHILL", label = "Wind chill", icon = "Status_Windchill", about = "The game's Wind chill moodle: wind cutting through clothing."},
    {name = "NOXIOUS_SMELL", label = "Noxious smell", icon = "Mood_NoxiousSmell", about = "The game's Noxious smell moodle: a smell that sickens, like rotting bodies."},
    {name = "CANT_SPRINT", label = "Can't sprint", icon = "Status_MovementRestricted", about = "The game's moodle for when the survivor cannot sprint."},
    {name = "FOOD_EATEN", label = "Well fed", icon = "Mood_Happy", positive = true, about = "The game's Well fed moodle: a good meal recently eaten."},
    {name = "ZOMBIE", label = "Zombified", icon = "Mood_Zombified", about = "The game's Zombified moodle, as the game shows it."},
}

local function moodleLevel(name)
    return function(player)
        local kind = MoodleType and MoodleType[name]
        if not kind then return nil end
        return player:getMoodles():getMoodleLevel(kind)
    end
end

-- The metrics that are not stats.
local function derived()
    local list = {}
    local health = {id = "health", group = "Survival", label = gameText("IGUI_StatsAndBody_OverallBodyHealth", "Health"), good = "high", min = 0, max = 100, warn = 75, percent = true,
        icon = moodleIcon .. "Status_InjuredMinor.png",
        about = "Overall health. Wounds, sickness, hunger and thirst wear it down; at 0 the survivor dies.",
        read = function(player) return player:getBodyDamage():getHealth() end}
    health.format = function(value) return percentOf(value, health) .. "%" end
    list[#list + 1] = health
    -- Heat the body makes against what it loses, as the game's temperature panel shows it (0 to 1, balanced in the middle).
    local heat = {id = "heat", group = "Body", label = "Body heat", good = "middle", min = 0, max = 1, ideal = 0.5, warn = 0.2, percent = true,
        about = "Heat the body makes from activity, against what clothing and the weather take away (the game's temperature panel). Balanced in the middle.",
        read = function(player) return player:getBodyDamage():getThermoregulator():getHeatGenerationUI() end}
    heat.format = function(value) return percentOf(value, heat) .. "%" end
    list[#list + 1] = heat
    -- How infected the survivor feels, as the game lets them feel it (wound infection or worse).
    local infection = {id = "infection", group = "Body", label = "Infection", good = "low", min = 0, max = 100, warn = 1, percent = true,
        about = "How infected the survivor feels: a wound gone bad, or worse. Only what the game lets them feel, never more.",
        read = function(player) return player:getBodyDamage():getApparentInfectionLevel() end}
    infection.format = function(value) return percentOf(value, infection) .. "%" end
    list[#list + 1] = infection
    -- The Knox infection itself, as the game keeps it. Each body part carries
    -- the game's own mark of it, which a server sends to its players and a
    -- cure clears; alone, the level (0 to 100) says how far it has gone. On a
    -- server the player's copy of the level grows by itself between the
    -- server's updates and can jump at each, so there it shows only as
    -- Infected. Fatal unless the sandbox makes it never kill (Mortality: Never).
    local function anyPartInfected(bodyDamage)
        local parts = bodyDamage:getBodyParts()
        for index = 0, parts:size() - 1 do
            if parts:get(index):IsInfected() then return true end
        end
        return false
    end
    local function onServer() return isClient and isClient() == true end
    local function neverKills()
        local lore = SandboxVars and SandboxVars.ZombieLore
        return lore ~= nil and tonumber(lore.Mortality) == 7
    end
    local knox = {id = "knox", group = "Body", label = "Knox infection", good = "low", min = 0, max = 100, warn = 0, fatal = true,
        about = "The Knox infection, as the game itself tracks it: an infected survivor dies and rises unless something cures them, or the sandbox makes it never kill. Shows only when infected.",
        read = function(player)
            local bodyDamage = player:getBodyDamage()
            local marked = anyPartInfected(bodyDamage) or (not onServer() and bodyDamage:IsInfected())
            if not marked then return 0 end
            -- (On a server, a full bar: the player's copy of the level jumps.)
            if onServer() then return 100 end
            local level = CharacterStat and CharacterStat.ZOMBIE_INFECTION and player:getStats():get(CharacterStat.ZOMBIE_INFECTION) or 0
            return math.max(level, 0.01)
        end}
    knox.format = function(value)
        if value <= 0 then return "None" end
        local text = (value < 1 or onServer()) and "Infected" or (percentOf(value, knox) .. "%")
        return neverKills() and (text .. ", not fatal") or text
    end
    list[#list + 1] = knox
    -- A common cold, on the moodle's own lines.
    for _, kind in ipairs(MoodleClock.kinds) do
        if kind.name == "HAS_A_COLD" and kind.lines then
            local cold = {id = "cold", group = "Body", label = "Cold", good = "low", min = 0, max = 100, lines = kind.lines, warn = kind.lines[1],
                moodle = kind.name, read = kind.value, icon = moodleIcon .. "Mood_Ill.png", percent = true,
                about = "A common cold's strength. Sneezing and coughing make noise; rest, warmth and food help it pass."}
            cold.format = function(value) return percentOf(value, cold) .. "%" end
            list[#list + 1] = cold
        end
    end
    -- Carried weight against what the survivor can carry; past 1 the game's Heavy Load moodle shows.
    -- (The Heavy Load moodle's own value and lines, as MoodleClock has them.)
    local load
    for _, kind in ipairs(MoodleClock.kinds) do if kind.name == "HEAVY_LOAD" then load = kind end end
    list[#list + 1] = {id = "carry", group = "Nutrition", label = "Carried", good = "low", min = 0, max = 2,
        lines = load.lines, warn = load.lines[1], moodle = "HEAVY_LOAD", icon = moodleIcon .. "Status_HeavyLoad.png",
        about = "Weight carried against what the survivor can carry. Past it they are heavily loaded: slower and tiring fast.",
        read = load.value,
        format = function(value, player)
            local max = player and Safe.read(function() return player:getMaxWeight() end, nil)
            if max then return string.format("%.1f / %d", value * max, max) end
            return string.format("%d%%", math.floor(value * 100 + 0.5))
        end}
    -- Body weight on the game's weight bands: a problem outside the healthy band.
    local bands = require("SecondNature/Autopilot/Nutrition")
    local fit = bands.bands[bands.healthy()]
    local under = bands.bands[bands.healthy() - 1]
    list[#list + 1] = {id = "weight", group = "Nutrition", label = gameText("IGUI_StatsAndBody_Weight", "Weight"), good = "middle", min = 35, max = 135,
        about = "Body weight. Between " .. under.upTo .. " and " .. fit.upTo .. " kg is healthy; lighter or heavier brings the game's weight traits.",
        read = function(player) return player:getNutrition():getWeight() end,
        format = function(value) return string.format("%.1f kg", value) end, band = true}
    -- The moodles no stat shows, as their tier.
    for _, m in ipairs(Metrics.moodles) do
        if not MoodleType or MoodleType[m.name] ~= nil then
            list[#list + 1] = {id = m.name, group = "Moodles", label = m.label, about = m.about, level = true, positive = m.positive,
                good = not m.positive and "low" or nil, min = 0, max = 4, lines = {0.5, 1.5, 2.5, 3.5}, warn = not m.positive and 0.5 or nil,
                moodle = m.name, icon = moodleIcon .. m.icon .. ".png", read = moodleLevel(m.name),
                format = function(value) return value >= 0.5 and ("Tier " .. math.floor(value + 0.5)) or "None" end}
        end
    end
    -- Moodles other mods register (the game's moodle registry): any that is
    -- not one of the game's own, by its tier.
    local registry = Registries and Registries.MOODLE_TYPE
    local registered = registry and Safe.read(function() return registry:values() end, nil)
    local count = registered and Safe.read(function() return registered:size() end, 0) or 0
    if count > 0 then
        local vanilla = {}
        for name, kind in pairs(MoodleType or {}) do if type(name) == "string" and name:match("^[%u_]+$") then vanilla[tostring(kind)] = true end end
        for index = 0, count - 1 do
            local kind = Safe.read(function() return registered:get(index) end, nil)
            local id = kind and tostring(kind)
            if id and not vanilla[id] then
                local short = id:match("([^:/%.]+)$") or id
                list[#list + 1] = {id = "moodle:" .. id, group = "Moodles", label = words(short), level = true, good = "low",
                    about = "A moodle another mod adds (" .. id .. "), by its tier.", min = 0, max = 4, lines = {0.5, 1.5, 2.5, 3.5}, warn = 0.5,
                    read = function(player) return player:getMoodles():getMoodleLevel(kind) end,
                    format = function(value) return value >= 0.5 and ("Tier " .. math.floor(value + 0.5)) or "None" end}
            end
        end
    end
    -- With nutrition off in the sandbox, weight and food values mean nothing.
    if SandboxVars and SandboxVars.Nutrition == false then
        for index = #list, 1, -1 do if list[index].id == "weight" then table.remove(list, index) end end
        return list
    end
    -- Calories and the macros on the game's own scales (Nutrition.rules), offered
    -- but not shown by default. Calories: a problem outside the lines between
    -- losing and gaining weight; carbs and fat below -300; protein past the
    -- line where it slows Strength XP.
    local Nutrition = require "SecondNature/Autopilot/Nutrition"
    local rules = Nutrition.rules
    local function nutrient(id, label, getter, warn, about)
        return {id = id, group = "Nutrition", label = label, good = "high", min = rules.macros.low, max = rules.macros.high, warn = warn,
            about = about, read = function(player) return player:getNutrition()[getter](player:getNutrition()) end,
            format = function(value) return string.format("%d g", math.floor(value + 0.5)) end}
    end
    list[#list + 1] = {id = "calories", group = "Nutrition", label = gameText("IGUI_StatsAndBody_Calories", "Calories"), good = "middle", min = rules.calories.low, max = rules.calories.high,
        about = "Calories stored from eating. Below the line the survivor loses weight; above it they gain.",
        read = function(player) return player:getNutrition():getCalories() end, calories = true,
        format = function(value) return string.format("%d kcal", math.floor(value + 0.5)) end}
    list[#list + 1] = nutrient("proteins", gameText("Tooltip_food_Prots", "Proteins"), "getProteins", rules.protein.penalty,
        "Protein eaten lately. Too little slows Strength and Fitness gains and healing.")
    list[#list + 1] = nutrient("carbohydrates", gameText("Tooltip_food_Carbs", "Carbohydrates"), "getCarbohydrates", -300,
        "Carbohydrates eaten lately; very low slows endurance recovery.")
    list[#list + 1] = nutrient("lipids", gameText("Tooltip_food_Fat", "Fat"), "getLipids", -300,
        "Fat eaten lately; very low slows endurance recovery.")
    return list
end

-- Pictures of Second Nature's own for metrics the game has none for (drawn to
-- sit beside the game's moodles; art/hud/icons says how): metric id -> file.
Metrics.ownIcons = {MORALE = "MORALE", SANITY = "SANITY", IDLENESS = "IDLENESS",
    NICOTINE_WITHDRAWAL = "NICOTINE_WITHDRAWAL", heat = "heat", infection = "infection", knox = "infection",
    weight = "weight", calories = "calories", proteins = "proteins", carbohydrates = "carbohydrates", lipids = "lipids"}
local ownIconDir = "media/ui/SecondNature/hud/icons/"

-- ------------------------------------------------------------------ skills
-- Where a texture for a skill (or any metric) can come from, in turn: this
-- table, id -> texture path (a mod, or art added later, sets
-- Metrics.icons["perk:Cooking"] = "media/ui/..."); a texture file named for the
-- perk in one of these folders (%s is the perk's id); then what the game
-- itself ties to the skill: the icon of a weapon that trains it, else of the
-- trait or profession that boosts it most when making a character, else of a
-- skill book that trains it and no other skill (gameIcons, below); then a good
-- moodle of the same name; and last the skill-book cover the game's books share,
-- so every skill has a picture (and its name can be hidden). The game gives a
-- perk no picture of its own to ask for, so a mod's skill, book or trait counts
-- the same as the game's.
Metrics.icons = {}
Metrics.skillIconPaths = {"media/ui/SecondNature/hud/skills/%s.png", "media/ui/Perks/%s.png"}

local function plain(text) return (tostring(text):lower():gsub("[^%w]", "")) end

-- The picture of a moodle this HUD knows by the perk's name.
-- Only a good moodle's: a skill is something gained, and a bad moodle's
-- picture (Exhausted for Endurance) would read as a warning.
local function moodleIconFor(id)
    local want = plain(id)
    for _, m in ipairs(Metrics.moodles) do
        if m.positive and plain(m.name) == want then return moodleIcon .. m.icon .. ".png" end
    end
end

local textureName = Theme.textureName

-- A script item's picture: its texture once loaded, else the icon its script
-- names (an item whose picture is picked per copy, IconsForTexture, has no
-- texture until one is made).
local function itemTexture(item)
    local loaded = textureName(Safe.read(function() return item:getNormalTexture() end, nil))
    if loaded then return loaded end
    local icon = Safe.read(function() return item:getIcon() end, nil)
    if not icon or icon == "" then return nil end
    local name = "Item_" .. icon
    return (not getTexture or Safe.read(function() return getTexture(name) end, nil)) and name or nil
end

-- The game's pictures for skills, by plain skill id (and English name: the
-- game's own Carpentry is Woodwork), worked out once: {weapons, boosts, books,
-- generic}, each key -> texture name; generic is the book cover most skills share.
local gameIconCache

-- Every definition's boosts as {key -> {amount, count, tex, order}}; the
-- strongest per skill wins, on a tie the one boosting fewest skills (the more
-- particular), then the earlier source (a trait before a profession), then the
-- first the game lists.
local function addBoosts(best, list, keep, order)
    for index = 0, list and list:size() - 1 or -1 do
        local def = list:get(index)
        local map = keep(def) and Safe.read(function() return transformIntoKahluaTable(def:getXpBoosts()) end, nil)
        local tex = map and textureName(Safe.read(function() return def:getTexture() end, nil))
        if tex then
            local count = Tables.count(map)
            for perk, amount in pairs(map) do
                -- (A Java Integer reaches Lua as userdata: tonumber alone gives nil.)
                local value, key = Num.of(amount), plain(Safe.read(function() return perk:getId() end, perk))
                local have = best[key]
                if value and value > 0 and (not have or value > have.amount or (value == have.amount
                        and (count < have.count or (count == have.count and order < have.order)))) then
                    best[key] = {amount = value, count = count, tex = tex, order = order}
                end
            end
        end
    end
end

-- The skill a book trains: the game's own table where it is loaded
-- (SkillBook.Carpentry.perk is Woodwork), else the name as written.
local function bookSkill(skill)
    local entry = SkillBook and SkillBook[skill]
    local perk = entry and entry.perk
    return plain(perk and Safe.read(function() return perk:getId() end, skill) or skill)
end

local function gameIcons()
    if gameIconCache then return gameIconCache end
    local covers, weapons, best = {}, {}, {}
    -- Weapons: their categories name the skill they train (base:spear). The
    -- truest weapon stands for it: one the game files as a Weapon, then any
    -- other made one (a tool), then one crafted by hand, then an improvised
    -- one, a broken one last; of those, the hardest hitting (its MaxDamage),
    -- then the shortest name (Sledgehammer before RailroadSpikePuller), then
    -- the first alphabetically, whatever order mods list them in. (The game's
    -- categories are a Java Set, which Lua cannot walk: read from its text.)
    -- Skill books: an item's SkillTrained names the skill; every volume's cover is noted.
    local items = Safe.read(function() return getScriptManager():getAllItems() end, nil)
    for index = 0, items and items:size() - 1 or -1 do
        local item = items:get(index)
        local cats = Safe.read(function() return tostring(item:getWeaponCategories()) end, nil)
        if cats and cats ~= "[]" then
            local shown = Safe.read(function() return item:getDisplayCategory() end, nil)
            local damage = Num.of(Safe.read(function() return item:getMaxDamage() end), 0)
            local name = Safe.read(function() return item:getName() end, "")
            local rank = (shown == "BrokenWeapon" and 4) or (cats:find("improvised", 1, true) and 3)
                or (shown == "Weapon" and 0) or (shown == "WeaponCrafted" and 2) or 1
            for word in cats:gmatch("[^%[%],%s]+") do
                local key = plain(word:match(":(.+)$") or word)
                local have = best[key]
                local better = not have or rank < have.rank or (rank == have.rank and (damage > have.damage or (damage == have.damage
                    and (#name < #have.name or (#name == #have.name and name < have.name)))))
                if key ~= "improvised" and better then
                    local tex = itemTexture(item)
                    if tex then weapons[key], best[key] = tex, {rank = rank, damage = damage, name = name} end
                end
            end
        end
        local skill = Safe.read(function() return item:getSkillTrained() end, nil)
        if skill and skill ~= "" then
            local tex = itemTexture(item)
            if tex then
                covers[#covers + 1] = {key = bookSkill(skill), level = Safe.read(function() return item:getLevelSkillTrained() end, 0), tex = tex}
            end
        end
    end
    -- A book's cover only where no other skill's books share it (most share
    -- the game's generic cover, which would say nothing); that shared cover is
    -- kept as the picture of last resort for any skill.
    local owners, books, low = {}, {}, {}
    for _, cover in ipairs(covers) do
        owners[cover.tex] = owners[cover.tex] or {}
        owners[cover.tex][cover.key] = true
    end
    local generic, most = nil, 1
    for tex, keys in pairs(owners) do
        local n = Tables.count(keys)
        if n > most then generic, most = tex, n end
    end
    for _, cover in ipairs(covers) do
        local n = Tables.count(owners[cover.tex])
        if n == 1 and (not low[cover.key] or cover.level < low[cover.key]) then books[cover.key], low[cover.key] = cover.tex, cover.level end
    end
    local boosts = {}
    -- Only a trait worth taking: a skill's picture should not be a weakness.
    addBoosts(boosts, CharacterTraitDefinition and Safe.read(function() return CharacterTraitDefinition.getTraits() end, nil),
        function(def) return Safe.read(function() return def:getCost() end, 0) > 0 end, 1)
    addBoosts(boosts, CharacterProfessionDefinition and Safe.read(function() return CharacterProfessionDefinition.getProfessions() end, nil),
        function() return true end, 2)
    local boosted = {}
    for key, entry in pairs(boosts) do boosted[key] = entry.tex end
    gameIconCache = {weapons = weapons, boosts = boosted, books = books, generic = generic}
    return gameIconCache
end

-- The game's picture for a skill: a weapon that trains it, the trait or
-- profession boosting it most, its own book; else, the generic skill-book
-- cover (so every skill has a picture).
local function gameIconFor(id, name)
    local icons = gameIcons()
    local a, b = plain(id), plain(name or id)
    for _, source in ipairs({icons.weapons, icons.boosts, icons.books}) do
        local tex = source[a] or source[b]
        if tex then return tex end
    end
end

local function textureFor(id)
    if not getTexture then return nil end
    for _, pattern in ipairs(Metrics.skillIconPaths) do
        local path = string.format(pattern, id)
        if Safe.read(function() return getTexture(path) end, nil) then return path end
    end
end

-- A perk's value: its level plus the way to the next level (0 up to just under
-- 1), from the game's own XP lines: getTotalXpForLevel(n) is the XP the perk
-- has when it reaches level n.
local function levelValue(perk, kind)
    return function(player)
        local level = player:getPerkLevel(kind)
        if level >= Metrics.maxLevel then return Metrics.maxLevel end
        local xp = player:getXp():getXP(kind)
        local from = level >= 1 and perk:getTotalXpForLevel(level) or 0
        local to = perk:getTotalXpForLevel(level + 1)
        local progress = to > from and Num.clamp((xp - from) / (to - from), 0, 1) or 0
        return level + math.min(progress, 0.999)
    end
end

local skillCache
-- Work the game's pictures out again (and so the skills' rows).
function Metrics.gameIcons() gameIconCache, skillCache = nil, nil; return gameIcons() end
-- The skills the game lists now: {categories = {{id, key, label}, in the
-- game's order}, metrics = {...}}. Worked out again only when the game's perk
-- list changes size (a mod's perks arrive with the game), not on every call.
local function skillCatalog()
    local list = PerkFactory and PerkFactory.PerkList
    if not list then skillCache = nil; return nil end
    local size = Safe.read(function() return list:size() end, 0)
    if skillCache and skillCache.list == list and skillCache.size == size then return skillCache end
    local none = Perks and Perks.None
    local skills, parents = {}, {}
    for index = 0, size - 1 do
        local perk = Safe.read(function() return list:get(index) end, nil)
        local parent = perk and Safe.read(function() return perk:getParent() end, nil)
        -- A skill has a category above it; a category, and the "none" perk, have not.
        if perk and parent ~= nil and parent ~= none and perk ~= none then
            skills[#skills + 1] = {perk = perk, parent = parent, index = index}
            parents[Safe.read(function() return parent:getId() end, tostring(parent))] = true
        end
    end
    local catalog = {list = list, size = size, categories = {}, metrics = {}}
    local byId = {}
    local function category(perk)
        local id = Safe.read(function() return perk:getId() end, nil) or tostring(perk)
        if not byId[id] then
            byId[id] = {id = id, key = Metrics.skillGroup .. "/" .. id,
                label = Safe.read(function() return perk:getName() end, nil) or words(id)}
            catalog.categories[#catalog.categories + 1] = byId[id]
        end
        return byId[id]
    end
    -- Categories in the order the game lists them: the category itself, or its first skill.
    for index = 0, size - 1 do
        local perk = Safe.read(function() return list:get(index) end, nil)
        if perk and parents[Safe.read(function() return perk:getId() end, "")] then category(perk) end
        for _, entry in ipairs(skills) do
            if entry.index == index then category(entry.parent) end
        end
    end
    -- Strength and Fitness lose XP when left untrained: that is the problem a skill row can show.
    local decay = Safe.read(function() return require("SecondNature/Autopilot/SkillDecay").skills end, {})
    for _, entry in ipairs(skills) do
        local perk = entry.perk
        local cat = category(entry.parent)
        local pid = Safe.read(function() return perk:getId() end, nil) or tostring(perk)
        local kind = Safe.read(function() return perk:getType() end, nil) or perk
        local name = Safe.read(function() return perk:getName() end, nil) or words(pid)
        local metric = {id = "perk:" .. pid, group = Metrics.skillGroup, sub = cat.id, subKey = cat.key, subLabel = cat.label,
            label = name, skill = pid, min = 0, max = Metrics.maxLevel,
            about = name .. ", a skill in " .. cat.label .. ": its level (0 to " .. Metrics.maxLevel .. ") and a bar filling toward the next, on the game's own XP lines.",
            read = levelValue(perk, kind),
            format = function(value) return "Lv " .. math.floor(value) end}
        metric.iconAuto = textureFor(pid) or gameIconFor(pid, name) or moodleIconFor(pid) or gameIcons().generic
        if decay[pid] then metric.decay = pid end
        catalog.metrics[#catalog.metrics + 1] = metric
    end
    skillCache = catalog
    Metrics.skillsRevision = (Metrics.skillsRevision or 0) + 1
    return catalog
end

-- The skill categories the game lists now: {{id, key, label}} in its order.
function Metrics.skillGroups()
    local catalog = skillCatalog()
    return catalog and catalog.categories or {}
end

-- Groups in the player's order, then any not in it as listed. `scope` is
-- "groups" (the top-level groups) or "skills" (the categories in Skills);
-- `saved` is the player's list of keys, or nil. Returns a list of keys.
function Metrics.order(scope, saved)
    local defaults = {}
    if scope == "skills" then
        for _, cat in ipairs(Metrics.skillGroups()) do defaults[#defaults + 1] = cat.key end
    else
        for _, group in ipairs(Metrics.groups) do defaults[#defaults + 1] = group end
    end
    local known, out, seen = {}, {}, {}
    for _, key in ipairs(defaults) do known[key] = true end
    for _, key in ipairs(saved or {}) do
        if known[key] and not seen[key] then seen[key] = true; out[#out + 1] = key end
    end
    for _, key in ipairs(defaults) do
        if not seen[key] then seen[key] = true; out[#out + 1] = key end
    end
    return out
end

local function rankOf(keys)
    local rank = {}
    for index, key in ipairs(keys) do rank[key] = index end
    return rank
end

local survival = {"health", "ENDURANCE", "HUNGER", "THIRST", "FATIGUE"}
local survivalOrder = rankOf(survival)

-- Every metric the running game offers, ordered by group then as listed (or
-- as the player ordered them: rank is id -> position; groupOrder and
-- skillOrder are lists of group and skill-category keys, see Metrics.order).
function Metrics.all(rank, groupOrder, skillOrder)
    local list = derived()
    for _, stat in ipairs(stats()) do
        local metric = Metrics.fromStat(stat)
        if metric then list[#list + 1] = metric end
    end
    for _, metric in ipairs(list) do
        if Metrics.icons[metric.id] then
            metric.icon = Metrics.icons[metric.id]
        elseif not metric.icon and Metrics.ownIcons[metric.id] then
            metric.icon = ownIconDir .. Metrics.ownIcons[metric.id] .. ".png"
        end
    end
    local catalog = skillCatalog()
    for _, metric in ipairs(catalog and catalog.metrics or {}) do
        metric.icon = Metrics.icons[metric.id] or metric.iconAuto
        list[#list + 1] = metric
    end
    local groupRank, subRank = rankOf(Metrics.order("groups", groupOrder)), rankOf(Metrics.order("skills", skillOrder))
    local order = {}
    for index, metric in ipairs(list) do order[metric] = survivalOrder[metric.id] or (#survival + index) end
    table.sort(list, function(a, b)
        if a.group ~= b.group then return (groupRank[a.group] or 99) < (groupRank[b.group] or 99) end
        if a.subKey ~= b.subKey then return (subRank[a.subKey] or 99) < (subRank[b.subKey] or 99) end
        local savedA, savedB = rank and rank[a.id], rank and rank[b.id]
        if savedA ~= savedB then return (savedA or math.huge) < (savedB or math.huge) end
        return order[a] < order[b]
    end)
    return list
end

-- The value now, or nil when the game cannot say.
function Metrics.value(metric, player)
    -- (pcall with the reader itself: no closure made for every reading.)
    local ok, value = pcall(metric.read, player)
    if not ok then return nil end
    if not Num.number(value) then return nil end
    return value
end

-- Whether a value is past a moodle line, as the game's Moodle.Update tests it:
-- above the line for a rising moodle, at or below it for a falling one.
local function past(metric, value, line)
    if metric.falling then return value <= line end
    return value > line
end

function Metrics.warningSide(metric, down)
    local side = down and "below" or "above"
    return metric.falling and ("at or " .. side) or side
end

-- How far into its moodle a value is: 0 none, 1..4 the tier, from the lines.
function Metrics.tier(metric, value)
    if not metric.lines or not value then return 0 end
    local tier = 0
    for index, line in ipairs(metric.lines) do
        if past(metric, value, line) then tier = index end
    end
    return tier
end

-- Whether Strength or Fitness is losing XP to going untrained, as SkillDecay forecasts it.
function Metrics.decaying(metric, player)
    if not (metric.decay and player) then return false end
    local f = Safe.read(function() return require("SecondNature/Autopilot/SkillDecay").forecast(player, metric.decay) end, nil)
    return f ~= nil and f.losing == true
end

-- Whether a value is a problem against a warning line (the player's, or the default).
function Metrics.problem(metric, value, warn, player)
    if not value or metric.positive then return false end
    if metric.skill then return Metrics.decaying(metric, player) end
    warn = warn or metric.warn
    if metric.band then
        local Nutrition = require "SecondNature/Autopilot/Nutrition"
        local band = Nutrition.band(value)
        return band ~= nil and band.tone ~= "good"
    end
    if metric.calories then
        local weight = player and Safe.read(function() return player:getNutrition():getWeight() end, nil)
        return Metrics.calorieProblem(value, weight)
    end
    if metric.ideal then return math.abs(value - metric.ideal) > (warn or 1) end
    if not warn then return false end
    -- A moodle stat counts a line the way the game's moodle does.
    if metric.lines then return past(metric, value, warn) end
    if metric.good == "high" then return value < warn end
    if metric.good == "low" then return value > warn end
    return false
end

-- (A saved warning line may come back a hair off.)
local function same(a, b) return a ~= nil and b ~= nil and math.abs(a - b) <= 1e-6 * math.max(1, math.abs(a)) end

-- How bad it is, 0 fine to 1 at its worst, for its colour: each moodle tier
-- is a quarter (tier 1 starts at 0.25), and between the lines it moves
-- smoothly; without a moodle, the warning line is where 0.25 starts.
function Metrics.severity(metric, value, warn, player)
    if not value or metric.positive then return 0 end
    -- Deadly at any level: no gentle start (as a warning, where the sandbox
    -- makes the Knox infection never kill).
    if metric.fatal then
        local lore = SandboxVars and SandboxVars.ZombieLore
        return value > 0 and ((lore and tonumber(lore.Mortality) == 7) and 0.5 or 1) or 0
    end
    if metric.skill then return Metrics.decaying(metric, player) and 0.45 or 0 end
    warn = warn or metric.warn
    if metric.band then
        local Nutrition = require "SecondNature/Autopilot/Nutrition"
        local band = Nutrition.band(value)
        return (band and band.tone == "bad" and 0.85) or (band and band.tone == "warn" and 0.45) or 0
    end
    if metric.calories then return Metrics.problem(metric, value, warn, player) and 0.45 or 0 end
    if metric.ideal then
        -- (A line of 0 counts any step off as past it.)
        local off, line = math.abs(value - metric.ideal), math.max(warn or 1, 1e-6)
        if off <= line then return 0.25 * off / line end
        return 0.25 + 0.75 * Num.clamp((off - line) / (3 * line), 0, 1)
    end
    local lines = metric.lines
    if lines and (not warn or same(warn, metric.warn)) then
        local tier = Metrics.tier(metric, value)
        if tier >= #lines then return 1 end
        local from = tier == 0 and (metric.falling and metric.max or metric.min) or lines[tier]
        local to = lines[tier + 1]
        local t = to ~= from and Num.clamp((value - from) / (to - from), 0, 1) or 0
        return (tier + t) / #lines
    end
    if not warn then return 0 end
    local best = metric.good == "high" and metric.max or metric.min
    local worst = metric.good == "high" and metric.min or metric.max
    if not Metrics.problem(metric, value, warn, player) then
        return warn ~= best and 0.25 * Num.clamp((value - best) / (warn - best), 0, 1) or 0
    end
    return worst ~= warn and (0.25 + 0.75 * Num.clamp((value - warn) / (worst - warn), 0, 1)) or 1
end

-- good, warn or bad as a word, from the severity (tooltips, the summary).
function Metrics.tone(metric, value, warn, player)
    if not value then return "muted" end
    local s = Metrics.severity(metric, value, warn, player)
    if s < 0.25 then return "good" end
    return s < 0.75 and "warn" or "bad"
end

-- Calories between the lines where weight is lost and gained (the game's own
-- lines for the survivor's weight, Nutrition.lines) are no problem.
function Metrics.calorieProblem(value, weight)
    local Nutrition = require "SecondNature/Autopilot/Nutrition"
    local gain, loss = Nutrition.lines(weight or 80, false, false)
    return value < loss or value > gain
end

-- Where the bar is filled to, 0..1, as the game keeps the value; flipped, the
-- other way (Hunger at 4% fills a Food bar to 96%).
function Metrics.fraction(metric, value, flipped)
    if not value or metric.max <= metric.min then return 0 end
    -- A skill's bar is the way to its next level (the fraction of its value), full at the top level.
    if metric.skill then return value >= metric.max and 1 or value - math.floor(value) end
    local f = Num.clamp((value - metric.min) / (metric.max - metric.min), 0, 1)
    return flipped and 1 - f or f
end

function Metrics.labelFor(metric) return metric.label end

function Metrics.text(metric, value, flipped, player, detailed)
    if metric.percent then
        local percent = Metrics.fraction(metric, value, flipped) * 100
        return (detailed and Text.decimal(percent) or math.floor(percent + 0.5)) .. "%"
    end
    return metric.format(value, player)
end

-- Direction since the previous panel reading, before rounding or reversing the
-- scale. Compare the level plus XP for a skill, not its bar (which wraps at
-- every level). The longer moodle forecast belongs in the tip, not the arrow.
function Metrics.trend(metric, value, previous)
    if previous == nil then return 0 end
    if metric.percent then
        value = Num.clamp(value, metric.min, metric.max)
        previous = Num.clamp(previous, metric.min, metric.max)
    end
    if value == previous then return 0 end
    local direction = value > previous and 1 or -1
    -- The second result says whether this is worse. For a band or a stat
    -- with no known good end, just show movement, not a recommendation.
    if metric.ideal then
        local before, after = math.abs(previous - metric.ideal), math.abs(value - metric.ideal)
        if before ~= after then return direction, after > before end
    elseif metric.good == "high" or metric.positive or metric.skill then
        return direction, direction < 0
    elseif metric.good == "low" then
        return direction, direction > 0
    end
    return direction
end

return Metrics
