-- Every game moodle showing, and when it changes. Which moodles exist (the
-- game's moodle registry, other mods' included), which show, their names,
-- and tiers come from the running game (Moodles); how
-- fast each moves comes from watching the value behind it a game minute at a
-- time. The lines between tiers are the game's own (MoodleStat in Build 42),
-- copied here because the game does not expose that table to Lua.
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Safe = require "SecondNature/Core/Lang/Safe"
local Capacity = require "SecondNature/Core/Items/Capacity"
local Sort = require "SecondNature/Core/Lang/Sort"
local Clock = require "SecondNature/Autopilot/Clock"
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"
local Num = require "SecondNature/Core/Lang/Num"

local MoodleClock = {}

local function stat(id)
    return function(player) return player:getStats():get(CharacterStat[id]) end
end

-- stat: the CharacterStat the moodle shows (the HUD's Vitals read it through
-- value, so a composite such as Stress agrees with the moodle).
-- name: the MoodleType field. value(player): what the game compares with the
-- lines (Moodle.Update). lines: where tiers 1 to 4 start, in the order the
-- moodle gets worse; falling for Endurance, which worsens as it drops.
-- A moodle listed without lines (an injury, another mod's) is still
-- shown, only without a clock. The list stands in for the registry only on a
-- game without one.
MoodleClock.kinds = {
    {name = "HUNGRY", stat = "HUNGER", value = stat("HUNGER"), lines = {0.15, 0.25, 0.45, 0.7}},
    {name = "THIRST", stat = "THIRST", value = stat("THIRST"), lines = {0.12, 0.25, 0.7, 0.84}},
    {name = "TIRED", stat = "FATIGUE", value = stat("FATIGUE"), lines = {0.6, 0.7, 0.8, 0.9}},
    {name = "ENDURANCE", stat = "ENDURANCE", value = stat("ENDURANCE"), lines = {0.75, 0.5, 0.25, 0.1}, falling = true},
    {name = "BORED", stat = "BOREDOM", value = stat("BOREDOM"), lines = {25, 50, 75, 90}},
    {name = "UNHAPPY", stat = "UNHAPPINESS", value = stat("UNHAPPINESS"), lines = {20, 45, 60, 80}},
    -- Stress counts the craving for a smoke too.
    {name = "STRESS", stat = "STRESS", value = function(player) return player:getStats():getNicotineStress() end, lines = {0.25, 0.5, 0.75, 0.9}},
    {name = "PANIC", stat = "PANIC", value = stat("PANIC"), lines = {6, 30, 65, 80}},
    {name = "PAIN", stat = "PAIN", value = stat("PAIN"), lines = {10, 20, 50, 75}},
    -- Sickness counts how infected the survivor feels, as a fraction.
    {name = "SICK", stat = "SICKNESS", value = function(player)
        return player:getBodyDamage():getApparentInfectionLevel() / 100 + player:getStats():get(CharacterStat.SICKNESS)
    end, lines = {0.25, 0.5, 0.75, 0.9}},
    {name = "WET", stat = "WETNESS", value = stat("WETNESS"), lines = {15, 40, 70, 90}},
    {name = "ANGRY", stat = "ANGER", value = stat("ANGER"), lines = {0.1, 0.25, 0.5, 0.75}},
    {name = "DRUNK", stat = "INTOXICATION", value = stat("INTOXICATION"), lines = {10, 30, 50, 70}},
    {name = "HAS_A_COLD", value = function(player) return player:getBodyDamage():getColdStrength() end, lines = {20, 40, 60, 75}},
    -- Carried weight against what the survivor can carry (Moodle.Update).
    {name = "HEAVY_LOAD", value = function(player)
        return Capacity.used(player:getInventory()) / math.max(1, Capacity.maxWeight(player))
    end, lines = Capacity.HEAVY_LINES},
    {name = "INJURED"}, {name = "BLEEDING"}, {name = "HYPOTHERMIA"}, {name = "HYPERTHERMIA"},
    {name = "WINDCHILL"}, {name = "UNCOMFORTABLE"}, {name = "NOXIOUS_SMELL"}, {name = "CANT_SPRINT"},
    {name = "FOOD_EATEN"}, {name = "ZOMBIE"},
}

-- ---------------------------------------------------------------- watching

-- player -> moodle name -> {{minute, value}...}: the last stretch of game minutes.
local watched = {}
MoodleClock.windowMinutes, MoodleClock.minimumSpan = 20, 5

-- Where a fresh watch starts: from the newest sample, or from the one before
-- it when that step was the odd one out.
local function restart(list, keepLast)
    local last = list[#list]
    for index = #list, 1, -1 do list[index] = nil end
    if keepLast then list[1] = last end
end

-- A game minute's look at every value behind a moodle. The slope is only
-- trusted while the value keeps moving the way it was: a step that differs
-- from the one before by more than a fortieth of the moodle's range (a snack,
-- a sip, a painkiller taking hold), or that turns back (resting after a run),
-- starts the watch again. So does a clock that went back (a loaded game).
function MoodleClock.sample(player, minute)
    minute = minute or (Clock.worldHours() or 0) * 60
    local mine = watched[player] or {}
    watched[player] = mine
    for _, kind in ipairs(MoodleClock.kinds) do
        local value = kind.value and Safe.read(function() return kind.value(player) end, nil)
        if type(value) == "number" and value == value then
            local list = mine[kind.name] or {}
            mine[kind.name] = list
            local range = math.max(math.abs(kind.lines[1]), math.abs(kind.lines[4]))
            local last, before = list[#list], list[#list - 1]
            if last and minute < last[1] then restart(list, false)
            elseif last and minute > last[1] then
                local step = (value - last[2]) / (minute - last[1])
                local previous = before and (last[2] - before[2]) / (last[1] - before[1])
                local still = range / 4000
                local jump = previous and math.abs(step - previous) > range / 40
                local turn = previous and math.abs(step) > still and math.abs(previous) > still and (step > 0) ~= (previous > 0)
                -- After a jump, the bigger step is the change: drop it. A turn starts from where it turned.
                if jump then restart(list, math.abs(step) <= math.abs(previous))
                elseif turn then restart(list, true) end
            end
            last = list[#list]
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

-- Only the survivors being played keep a history: anyone else (dead, replaced,
-- a split-screen player who left) is forgotten.
function MoodleClock.keep(players)
    local current = {}
    for _, player in ipairs(players) do current[player] = true end
    for player in pairs(watched) do
        if not current[player] then watched[player] = nil end
    end
end

-- When a moodle at `level` changes, its value moving `rate` a minute:
-- {worse = minutes to the next tier up, ease = minutes to the tier below,
-- gone = minutes until it clears}. Each is nil when it is not heading there;
-- all are nil while the value holds still, moves so slowly that nothing would
-- change for days, or no rate is known yet. A line already crossed (the game
-- updates some moodles only now and then) is 0 minutes away.
MoodleClock.longest = 3 * 24 * 60
function MoodleClock.when(level, value, rate, lines, falling)
    local out = {}
    if not rate or not lines or level < 1 or math.abs(rate) < 1e-9 then return out end
    local function minutes(line)
        local left = math.max(0, (line - value) / rate)
        return left <= MoodleClock.longest and left or nil
    end
    if (rate > 0) ~= (falling == true) then
        if lines[level + 1] then out.worse = minutes(lines[level + 1]) end
    else
        out.ease, out.gone = minutes(lines[level]), minutes(lines[1])
        if not out.gone then out.ease = nil end
    end
    return out
end

-- How far through its tiers a moodle is, 0 just showing to 1 at its worst.
function MoodleClock.severity(level, value, lines, falling)
    if not lines or not value then return Num.clamp(level / 4, 0, 1) end
    local here, nextLine = lines[level], lines[level + 1]
    -- The last tier runs to the end of the scale: 0 for a falling value, or as
    -- far past its line as the third tier was wide.
    nextLine = nextLine or (falling and 0 or here + (here - lines[3]))
    local within = nextLine ~= here and (value - here) / (nextLine - here) or 1
    return Num.clamp((level - 1 + Num.clamp(within, 0, 1)) / 4, 0, 1)
end

-- Every moodle type the game has, each with its clock where one is known:
-- {type, kind}. From the registry where the game has one.
local function types()
    local known, out = {}, {}
    for _, kind in ipairs(MoodleClock.kinds) do
        local moodleType = MoodleType[kind.name]
        if moodleType then known[#known + 1] = {type = moodleType, kind = kind} end
    end
    local list = Registries and Safe.read(function() return Registries.MOODLE_TYPE:values() end, nil)
    if not list then return known end
    for index = 0, list:size() - 1 do
        local moodleType = list:get(index)
        local kind = {name = tostring(moodleType)}
        for _, entry in ipairs(known) do
            if entry.type == moodleType then kind = entry.kind break end
        end
        out[#out + 1] = {type = moodleType, kind = kind}
    end
    return out
end

-- Every game moodle showing now: {name, level, label, good,
-- value, lines, falling, severity, clock = whether it is timed, measured =
-- whether a rate is known, worse, ease, gone}. Most severe first.
function MoodleClock.read(player)
    local moodles = player and Safe.read(function() return player:getMoodles() end, nil)
    if not moodles or not MoodleType then return {} end
    local out = {}
    for _, known in ipairs(types()) do
        local moodleType, kind = known.type, known.kind
        local level = Safe.read(function() return moodles:getMoodleLevel(moodleType) end, 0) or 0
        if level > 0 then
            local entry = {name = kind.name, level = level, lines = kind.lines, falling = kind.falling,
                label = Look.plain(Safe.read(function() return moodles:getMoodleDisplayString(moodleType) end, kind.name)),
                good = Safe.read(function() return moodles:getGoodBadNeutral(moodleType) end, 2) == 1}
            entry.value = kind.value and Safe.read(function() return kind.value(player) end, nil)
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
    Sort.sort(out, function(a, b)
        if a.level ~= b.level then return a.level > b.level end
        return a.severity > b.severity
    end)
    return out
end

function MoodleClock.install()
    Hooks.on("autopilot", "EveryOneMinute", function()
        local players = {}
        for index = 0, 3 do
            local player = getSpecificPlayer and getSpecificPlayer(index)
            if player and not Safe.read(function() return player:isDead() end, true) then
                players[#players + 1] = player
                pcall(MoodleClock.sample, player)
            end
        end
        MoodleClock.keep(players)
    end, "moodleclock.minute")
end

return MoodleClock
