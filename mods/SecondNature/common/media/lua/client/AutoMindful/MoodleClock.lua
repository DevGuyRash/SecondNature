-- Every game moodle showing, and when it changes. Which moodles show, their
-- names, descriptions and tiers come from the running game (Moodles); how
-- fast each moves comes from watching the value behind it a game minute at a
-- time. The lines between tiers are the game's own (MoodleStat in Build 42),
-- copied here because the game does not expose that table to Lua.
local Clock = require "AutoMindful/Clock"

local MoodleClock = {}

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

local function stat(id)
    return function(player) return player:getStats():get(CharacterStat[id]) end
end

-- name: the MoodleType field. value(player): what the game compares with the
-- lines (Moodle.Update). lines: where tiers 1 to 4 start, in the order the
-- moodle gets worse; falling for Endurance, which worsens as it drops.
-- A moodle not listed here (a heavy load, an injury, the cold of a chill) is
-- still shown, only without a clock.
MoodleClock.kinds = {
    {name = "HUNGRY", value = stat("HUNGER"), lines = {0.15, 0.25, 0.45, 0.7}},
    {name = "THIRST", value = stat("THIRST"), lines = {0.12, 0.25, 0.7, 0.84}},
    {name = "TIRED", value = stat("FATIGUE"), lines = {0.6, 0.7, 0.8, 0.9}},
    {name = "ENDURANCE", value = stat("ENDURANCE"), lines = {0.75, 0.5, 0.25, 0.1}, falling = true},
    {name = "BORED", value = stat("BOREDOM"), lines = {25, 50, 75, 90}},
    {name = "UNHAPPY", value = stat("UNHAPPINESS"), lines = {20, 45, 60, 80}},
    -- Stress counts the craving for a smoke too.
    {name = "STRESS", value = function(player) return player:getStats():getNicotineStress() end, lines = {0.25, 0.5, 0.75, 0.9}},
    {name = "PANIC", value = stat("PANIC"), lines = {6, 30, 65, 80}},
    {name = "PAIN", value = stat("PAIN"), lines = {10, 20, 50, 75}},
    -- Sickness counts how infected the survivor feels, as a fraction.
    {name = "SICK", value = function(player)
        return player:getBodyDamage():getApparentInfectionLevel() / 100 + player:getStats():get(CharacterStat.SICKNESS)
    end, lines = {0.25, 0.5, 0.75, 0.9}},
    {name = "WET", value = stat("WETNESS"), lines = {15, 40, 70, 90}},
    {name = "ANGRY", value = stat("ANGER"), lines = {0.1, 0.25, 0.5, 0.75}},
    {name = "DRUNK", value = stat("INTOXICATION"), lines = {10, 30, 50, 70}},
    {name = "HAS_A_COLD", value = function(player) return player:getBodyDamage():getColdStrength() end, lines = {20, 40, 60, 75}},
    {name = "HEAVY_LOAD"}, {name = "INJURED"}, {name = "BLEEDING"}, {name = "HYPOTHERMIA"}, {name = "HYPERTHERMIA"},
    {name = "WINDCHILL"}, {name = "UNCOMFORTABLE"}, {name = "NOXIOUS_SMELL"}, {name = "CANT_SPRINT"},
    {name = "FOOD_EATEN"}, {name = "ZOMBIE"},
}

-- ---------------------------------------------------------------- watching

-- player -> moodle name -> {{minute, value}...}: the last stretch of game minutes.
local watched = {}
MoodleClock.windowMinutes, MoodleClock.minimumSpan = 20, 5

-- A game minute's look at every value behind a moodle. A jump of more than a
-- fortieth of the moodle's range in one go (a snack, a sip, a painkiller taking
-- hold; ordinary drift is a tenth of that or less) starts the watch again: the
-- slope from before says nothing about after.
function MoodleClock.sample(player, minute)
    minute = minute or (Clock.worldHours() or 0) * 60
    local mine = watched[player] or {}
    watched[player] = mine
    for _, kind in ipairs(MoodleClock.kinds) do
        local value = kind.value and read(function() return kind.value(player) end, nil)
        if type(value) == "number" and value == value then
            local list = mine[kind.name] or {}
            mine[kind.name] = list
            local last = list[#list]
            local range = math.max(math.abs(kind.lines[1]), math.abs(kind.lines[4]))
            if last and (minute < last[1] or math.abs(value - last[2]) > range / 40) then
                for index = #list, 1, -1 do list[index] = nil end
                last = nil
            end
            if not last or minute > last[1] then list[#list + 1] = {minute, value} end
            while #list > 2 and minute - list[1][1] > MoodleClock.windowMinutes do table.remove(list, 1) end
        end
    end
end

-- Change a game minute, once watched long enough; nil before.
function MoodleClock.rate(player, name)
    local list = watched[player] and watched[player][name]
    if not list or #list < 2 then return nil end
    local first, last = list[1], list[#list]
    if last[1] - first[1] < MoodleClock.minimumSpan then return nil end
    return (last[2] - first[2]) / (last[1] - first[1])
end

function MoodleClock.forget(player) watched[player] = nil end

-- When a moodle at `level` changes, its value moving `rate` a minute:
-- {worse = minutes to the next tier up, ease = minutes to the tier below,
-- gone = minutes until it clears}. Each is nil when it is not heading there;
-- all are nil while the value holds still or no rate is known yet.
function MoodleClock.when(level, value, rate, lines, falling)
    local out = {}
    if not rate or not lines or level < 1 or math.abs(rate) < 1e-9 then return out end
    local speed = math.abs(rate)
    if (rate > 0) ~= (falling == true) then
        if lines[level + 1] then out.worse = math.max(0, math.abs(lines[level + 1] - value)) / speed end
    else
        out.ease = math.max(0, math.abs(value - lines[level])) / speed
        out.gone = math.max(0, math.abs(value - lines[1])) / speed
    end
    return out
end

-- How far through its tiers a moodle is, 0 just showing to 1 at its worst.
function MoodleClock.severity(level, value, lines, falling)
    if not lines or not value then return math.max(0, math.min(1, level / 4)) end
    local here, nextLine = lines[level], lines[level + 1]
    -- The last tier runs to the end of the scale: 0 for a falling value, or as
    -- far past its line as the third tier was wide.
    nextLine = nextLine or (falling and 0 or here + (here - lines[3]))
    local within = nextLine ~= here and (value - here) / (nextLine - here) or 1
    return math.max(0, math.min(1, (level - 1 + math.max(0, math.min(1, within))) / 4))
end

-- Every game moodle showing now: {name, level, label, description, good,
-- value, lines, falling, severity, clock = whether it is timed, measured =
-- whether a rate is known, worse, ease, gone}. Most severe first.
function MoodleClock.read(player)
    local moodles = player and read(function() return player:getMoodles() end, nil)
    if not moodles or not MoodleType then return {} end
    local out = {}
    for _, kind in ipairs(MoodleClock.kinds) do
        local moodleType = MoodleType[kind.name]
        local level = moodleType and read(function() return moodles:getMoodleLevel(moodleType) end, 0) or 0
        if level > 0 then
            local entry = {name = kind.name, level = level, lines = kind.lines, falling = kind.falling,
                label = read(function() return moodles:getMoodleDisplayString(moodleType) end, kind.name),
                description = read(function() return moodles:getMoodleDescriptionString(moodleType) end, nil),
                good = read(function() return moodles:getGoodBadNeutral(moodleType) end, 2) == 1}
            entry.value = kind.value and read(function() return kind.value(player) end, nil)
            if type(entry.value) ~= "number" then entry.value = nil end
            entry.clock = entry.value ~= nil and kind.lines ~= nil
            local rate = entry.clock and MoodleClock.rate(player, kind.name)
            entry.measured = rate and true or false
            if entry.measured then
                local timing = MoodleClock.when(level, entry.value, rate, kind.lines, kind.falling)
                entry.worse, entry.ease, entry.gone = timing.worse, timing.ease, timing.gone
            end
            entry.severity = MoodleClock.severity(level, entry.value, kind.lines, kind.falling)
            out[#out + 1] = entry
        end
    end
    table.sort(out, function(a, b)
        if a.level ~= b.level then return a.level > b.level end
        return a.severity > b.severity
    end)
    return out
end

function MoodleClock.install()
    if MoodleClock.installed or not Events or not Events.EveryOneMinute then return end
    MoodleClock.installed = true
    Events.EveryOneMinute.Add(function()
        local player = getPlayer and getPlayer()
        if player and not read(function() return player:isDead() end, true) then pcall(MoodleClock.sample, player) end
    end)
end

return MoodleClock
