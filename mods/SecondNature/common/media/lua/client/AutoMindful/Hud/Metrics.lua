-- What the HUD's Vitals panel can show: one registry, built from the running
-- game. Every CharacterStat the game (or another mod) registers is a metric;
-- a stat a moodle shows reads through that moodle's own value and tier lines
-- (MoodleClock.kinds), so the panel and the moodle never disagree, and the
-- moodle's first tier is where a stat starts to count as a problem. A few
-- metrics are not stats (health, carried weight, body weight). A stat the
-- survivor could not know about (zombie infection) is left out.
--
-- A metric: {id, group, label, read(player) -> value or nil, min, max,
-- good = "low" | "high" | "middle" | nil, lines = moodle tier lines or nil,
-- falling = lines fall as it worsens, warn = default problem line, moodle =
-- MoodleType name or nil, icon = texture path or nil, format(value, player)}.
local MoodleClock = require "AutoMindful/MoodleClock"

local Metrics = {}

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

local moodleIcon = "media/ui/Moodles/48/"
-- How each known stat reads to a player: its group, words, which way is good,
-- and the moodle picture for it. Anything else (another mod's stat) goes to
-- Other, named from its id, with no direction assumed.
Metrics.known = {
    HUNGER = {group = "Survival", label = "Hunger", icon = "Status_Hunger"},
    THIRST = {group = "Survival", label = "Thirst", icon = "Status_Thirst"},
    FATIGUE = {group = "Survival", label = "Tiredness", icon = "Mood_Sleepy"},
    ENDURANCE = {group = "Survival", label = "Endurance", good = "high", icon = "Mood_Exhausted"},
    FITNESS = {group = "Survival", label = "Fitness", good = "high"},
    STRESS = {group = "Mental", label = "Stress", icon = "Mood_Stressed"},
    PANIC = {group = "Mental", label = "Panic", icon = "Mood_Panicked"},
    UNHAPPINESS = {group = "Mental", label = "Unhappiness", icon = "Mood_Sad"},
    BOREDOM = {group = "Mental", label = "Boredom", icon = "Mood_Bored"},
    ANGER = {group = "Mental", label = "Anger", icon = "Mood_Angry"},
    MORALE = {group = "Mental", label = "Morale", good = "high"},
    SANITY = {group = "Mental", label = "Sanity", good = "high"},
    IDLENESS = {group = "Mental", label = "Idleness"},
    NICOTINE_WITHDRAWAL = {group = "Mental", label = "Nicotine craving"},
    PAIN = {group = "Body", label = "Pain", icon = "Mood_Pained"},
    WETNESS = {group = "Body", label = "Wetness", icon = "Status_Wet"},
    DISCOMFORT = {group = "Body", label = "Discomfort", icon = "Mood_Discomfort"},
    SICKNESS = {group = "Body", label = "Sickness", icon = "Mood_Ill"},
    FOOD_SICKNESS = {group = "Body", label = "Food sickness", icon = "Mood_Nauseous"},
    POISON = {group = "Body", label = "Poison", icon = "Mood_Nauseous"},
    INTOXICATION = {group = "Body", label = "Drunkenness", icon = "Mood_Drunk"},
    TEMPERATURE = {group = "Body", label = "Body temperature", good = "middle", icon = "Status_TemperatureHot"},
    -- What the survivor cannot feel or know.
    ZOMBIE_INFECTION = {hidden = true}, ZOMBIE_FEVER = {hidden = true},
}
Metrics.groups = {"Survival", "Mental", "Body", "Nutrition", "Other"}
-- Shown until the player chooses otherwise.
Metrics.defaults = {health = true, HUNGER = true, THIRST = true, FATIGUE = true, ENDURANCE = true, STRESS = true, PANIC = true,
    UNHAPPINESS = true, BOREDOM = true, PAIN = true, WETNESS = true, SICKNESS = true, TEMPERATURE = true, carry = true, weight = true}

local function words(id)
    local text = string.lower((tostring(id):gsub("_", " ")))
    return (text:gsub("^%l", string.upper))
end

local function percent(value, metric)
    local span = metric.max - metric.min
    if span <= 0 then return tostring(value) end
    return string.format("%d%%", math.floor((value - metric.min) / span * 100 + 0.5))
end

-- The game's stats, as a list of CharacterStat objects.
local function stats()
    local list = {}
    local registry = CharacterStat and CharacterStat.REGISTRY
    local values = registry and read(function() return registry:values() end, nil)
    local it = values and read(function() return values:iterator() end, nil)
    if it then
        while read(function() return it:hasNext() end, false) do
            local stat = read(function() return it:next() end, nil)
            if stat then list[#list + 1] = stat end
        end
    end
    return list
end

-- The moodle kind that shows a stat, if any.
local function kindFor(id)
    for _, kind in ipairs(MoodleClock.kinds) do
        if kind.stat == id and kind.lines then return kind end
    end
end

-- One metric from a CharacterStat.
function Metrics.fromStat(stat)
    local id = read(function() return stat:getId() end, nil) or tostring(stat)
    local info = Metrics.known[id] or {}
    if info.hidden then return nil end
    local kind = kindFor(id)
    local metric = {id = id, group = info.group or "Other", label = info.label or words(id), good = info.good,
        min = read(function() return stat:getMinimumValue() end, 0), max = read(function() return stat:getMaximumValue() end, 1),
        icon = info.icon and (moodleIcon .. info.icon .. ".png") or nil}
    if not info.label and not info.group then metric.good = nil end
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
    metric.format = function(value) return percent(value, metric) end
    if id == "TEMPERATURE" then
        -- Body temperature in degrees, as the game's option shows them; a problem
        -- a degree either side of 37 C.
        metric.min, metric.max, metric.warn, metric.ideal = 33, 41, 1, 37
        metric.format = function(value)
            local celsius = read(function() return getCore():getOptionDisplayAsCelsius() end, true)
            if celsius then return string.format("%.1f C", value) end
            return string.format("%.1f F", value * 9 / 5 + 32)
        end
    end
    return metric
end

-- The metrics that are not stats.
local function derived()
    local list = {}
    list[#list + 1] = {id = "health", group = "Survival", label = "Health", good = "high", min = 0, max = 100, warn = 75,
        icon = moodleIcon .. "Status_InjuredMinor.png",
        read = function(player) return player:getBodyDamage():getHealth() end,
        format = function(value) return string.format("%d%%", math.floor(value + 0.5)) end}
    -- Carried weight against what the survivor can carry; past 1 the game's Heavy Load moodle shows.
    list[#list + 1] = {id = "carry", group = "Nutrition", label = "Carried", good = "low", min = 0, max = 2,
        lines = {1, 1.25, 1.5, 1.75}, warn = 1, moodle = "HEAVY_LOAD", icon = moodleIcon .. "Status_HeavyLoad.png",
        read = function(player) return player:getInventory():getCapacityWeight() / math.max(1, player:getMaxWeight()) end,
        format = function(value, player)
            local max = player and read(function() return player:getMaxWeight() end, nil)
            if max then return string.format("%.1f / %d", value * max, max) end
            return string.format("%d%%", math.floor(value * 100 + 0.5))
        end}
    -- Body weight on the game's weight bands: a problem outside the healthy band.
    list[#list + 1] = {id = "weight", group = "Nutrition", label = "Body weight", good = "middle", min = 35, max = 135,
        read = function(player) return player:getNutrition():getWeight() end,
        format = function(value) return string.format("%.1f kg", value) end, band = true}
    return list
end

-- Every metric the running game offers, ordered by group then as listed.
function Metrics.all()
    local list = derived()
    for _, stat in ipairs(stats()) do
        local metric = Metrics.fromStat(stat)
        if metric then list[#list + 1] = metric end
    end
    local rank = {}
    for index, group in ipairs(Metrics.groups) do rank[group] = index end
    local order = {}
    for index, metric in ipairs(list) do order[metric] = index end
    table.sort(list, function(a, b)
        if a.group ~= b.group then return (rank[a.group] or 99) < (rank[b.group] or 99) end
        return order[a] < order[b]
    end)
    return list
end

-- The value now, or nil when the game cannot say.
function Metrics.value(metric, player)
    local value = read(function() return metric.read(player) end, nil)
    if type(value) ~= "number" or value ~= value then return nil end
    return value
end

-- How far into its moodle a value is: 0 none, 1..4 the tier, from the lines.
function Metrics.tier(metric, value)
    if not metric.lines or not value then return 0 end
    local tier = 0
    for index, line in ipairs(metric.lines) do
        if (metric.falling and value <= line) or (not metric.falling and value > line) then tier = index end
    end
    return tier
end

-- Whether a value is a problem against a warning line (the player's, or the default).
function Metrics.problem(metric, value, warn)
    if not value then return false end
    warn = warn or metric.warn
    if metric.band then
        local Nutrition = require "AutoMindful/Nutrition"
        local band = Nutrition.band(value)
        return band ~= nil and band.tone ~= "good"
    end
    if metric.ideal then return math.abs(value - metric.ideal) > (warn or 1) end
    if not warn then return false end
    if metric.good == "high" then return value < warn end
    if metric.good == "low" then return value > warn end
    return false
end

-- good, warn or bad for colour: by the moodle tier where there is one, else
-- by the warning line and how far past it.
function Metrics.tone(metric, value, warn)
    if not value then return "muted" end
    if metric.lines then
        local tier = Metrics.tier(metric, value)
        if metric.warn ~= (warn or metric.warn) then
            if not Metrics.problem(metric, value, warn) then return "good" end
            return tier >= 3 and "bad" or "warn"
        end
        return tier == 0 and "good" or tier <= 2 and "warn" or "bad"
    end
    if not Metrics.problem(metric, value, warn) then return "good" end
    if metric.ideal then return math.abs(value - metric.ideal) > 2 * (warn or 1) and "bad" or "warn" end
    warn = warn or metric.warn
    if warn and metric.good == "high" then return value < (metric.min + (warn - metric.min) / 2) and "bad" or "warn" end
    if warn and metric.good == "low" then return value > (warn + (metric.max - warn) / 2) and "bad" or "warn" end
    return "warn"
end

-- Where the bar is filled to, 0..1: how much of the good thing is left for a
-- metric that is good high, how much of the bad thing for one good low.
function Metrics.fraction(metric, value)
    if not value or metric.max <= metric.min then return 0 end
    return math.max(0, math.min(1, (value - metric.min) / (metric.max - metric.min)))
end

-- Which way it is moving: 1 up, -1 down, 0 still or not known (moodle stats only).
function Metrics.trend(metric, player)
    if not metric.moodle then return 0 end
    local rate = MoodleClock.rate(player, metric.moodle)
    if not rate or math.abs(rate) < 1e-7 then return 0 end
    return rate > 0 and 1 or -1
end

return Metrics
