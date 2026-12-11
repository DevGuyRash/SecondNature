-- The Moodles card and the clocks behind it. Tier lines are the game's
-- (Build 42 MoodleStat); every expected time below is worked out by hand from
-- them: minutes = distance to the line / change a minute.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path

-- A day lasts an hour of real time (Clock's fallback): a game minute is 2.5 real seconds.
local zen = {}
package.loaded["SecondNature/Autopilot/ZenMoodle"] = {countdown = function(_, name) return nil, zen[name] end}
CharacterStat = {HUNGER = "HUNGER", THIRST = "THIRST", FATIGUE = "FATIGUE", ENDURANCE = "ENDURANCE", BOREDOM = "BOREDOM",
    UNHAPPINESS = "UNHAPPINESS", PANIC = "PANIC", PAIN = "PAIN", SICKNESS = "SICKNESS", WETNESS = "WETNESS", ANGER = "ANGER",
    INTOXICATION = "INTOXICATION"}
MoodleType = {}
for _, name in ipairs({"HUNGRY", "THIRST", "TIRED", "ENDURANCE", "BORED", "UNHAPPY", "STRESS", "PANIC", "PAIN", "SICK", "WET",
    "ANGRY", "DRUNK", "HAS_A_COLD", "HEAVY_LOAD", "INJURED", "BLEEDING", "HYPOTHERMIA", "HYPERTHERMIA", "WINDCHILL",
    "UNCOMFORTABLE", "NOXIOUS_SMELL", "CANT_SPRINT", "FOOD_EATEN", "ZOMBIE"}) do MoodleType[name] = {name = name} end

local values, levels = {}, {}
local labels = {HUNGRY = {"Peckish", "Hungry", "Very Hungry", "Starving"}, ENDURANCE = {"Moderate Exertion", "High Exertion", "Excessive Exertion", "Exhausted"},
    HEAVY_LOAD = {"Heavy Load", "Very Heavy Load", "Extremely Heavy Load", "Maximum Load"}, FOOD_EATEN = {"Satiated", "Well Fed", "Stuffed", "Full"}}
local player = {
    getStats = function() return {get = function(_, id) return values[id] or 0 end, getNicotineStress = function() return values.STRESS or 0 end} end,
    getBodyDamage = function() return {getApparentInfectionLevel = function() return 0 end, getColdStrength = function() return 0 end} end,
    getMoodles = function()
        return {getMoodleLevel = function(_, t) return levels[t.name] or 0 end,
            getMoodleDisplayString = function(_, t) return labels[t.name][levels[t.name]] end,
            getMoodleDescriptionString = function() return "" end,
            getGoodBadNeutral = function(_, t) return t.name == "FOOD_EATEN" and 1 or 2 end}
    end,
}

local MoodleClock = require "SecondNature/Autopilot/MoodleClock"
local Card = require "SecondNature/Autopilot/Cards/Moodles"

local function near(a, b) return a and math.abs(a - b) < 1e-6 end
local function joined(spans) local out = {} for _, s in ipairs(spans or {}) do out[#out + 1] = s[1] end return table.concat(out) end
local function texts(rows)
    local out = {}
    for _, row in ipairs(rows) do out[#out + 1] = row.kind == "bar" and (row.label .. " | " .. joined(row.rightSpans)) or joined(row.spans) end
    return out
end
local hunger = {0.15, 0.25, 0.45, 0.7}
local endurance = {0.75, 0.5, 0.25, 0.1}

do
    -- Hungry (tier 2) at 0.30, rising 0.001 a minute: Very Hungry at 0.45, 150 minutes on.
    local t = MoodleClock.when(2, 0.30, 0.001, hunger)
    assert(near(t.worse, 150) and not t.gone, t.worse)
    -- Falling 0.002 a minute after a meal: back to Peckish at 0.25 in 25, clear below 0.15 in 75.
    t = MoodleClock.when(2, 0.30, -0.002, hunger)
    assert(near(t.ease, 25) and near(t.gone, 75) and not t.worse)
    -- Starving has no worse tier.
    t = MoodleClock.when(4, 0.8, 0.001, hunger)
    assert(not t.worse and not t.gone)
    -- Endurance worsens as it falls: High Exertion at 0.4 dropping 0.01 a minute reaches 0.25 in 15.
    t = MoodleClock.when(2, 0.4, -0.01, endurance, true)
    assert(near(t.worse, 15) and not t.gone)
    -- Resting, it climbs 0.005 a minute: past 0.5 in 20, past 0.75 (gone) in 70.
    t = MoodleClock.when(2, 0.4, 0.005, endurance, true)
    assert(near(t.ease, 20) and near(t.gone, 70))
    -- Holding still, or not measured yet: no clock at all.
    local function empty(t) return not t.worse and not t.ease and not t.gone end
    assert(empty(MoodleClock.when(2, 0.3, 0, hunger)) and empty(MoodleClock.when(2, 0.3, nil, hunger)))
    -- The game has not caught up yet (Hungry still showing at 0.46, past Very
    -- Hungry's 0.45; or at 0.24 after a meal): the change is due now, 0 minutes.
    assert(MoodleClock.when(2, 0.46, 0.001, hunger).worse == 0 and MoodleClock.when(2, 0.24, -0.002, hunger).ease == 0)
    -- Drifting so slowly nothing changes for days (0.15 away at 0.00001 a minute
    -- is 15000 minutes, past three days): holding, not "worse in 10d".
    assert(empty(MoodleClock.when(2, 0.30, 0.00001, hunger)))
    print("moodle-clock: tier times from the game's lines, rising and falling")
end

do
    -- Severity: halfway through Hungry (0.25..0.45) is 1.5 of 4 tiers.
    assert(near(MoodleClock.severity(2, 0.35, hunger), 1.5 / 4))
    -- Halfway through High Exertion (0.5 down to 0.25).
    assert(near(MoodleClock.severity(2, 0.375, endurance, true), 1.5 / 4))
    -- Exhausted runs down to 0: 0.05 is halfway from 0.1.
    assert(near(MoodleClock.severity(4, 0.05, endurance, true), 3.5 / 4))
    print("moodle-clock: bar shows how far through its tiers a moodle is")
end

do
    -- Watching: ten minutes of hunger rising 0.001 a minute measure that rate.
    for minute = 0, 10 do values.HUNGER = 0.30 + minute * 0.001; MoodleClock.sample(player, minute) end
    assert(near(MoodleClock.rate(player, "HUNGRY"), 0.001), MoodleClock.rate(player, "HUNGRY"))
    -- A meal (0.31 down to 0.10) starts the watch again: no rate until five minutes pass.
    values.HUNGER = 0.10; MoodleClock.sample(player, 11)
    assert(MoodleClock.rate(player, "HUNGRY") == nil)
    for minute = 12, 16 do values.HUNGER = 0.10 + (minute - 11) * 0.0005; MoodleClock.sample(player, minute) end
    assert(near(MoodleClock.rate(player, "HUNGRY"), 0.0005))
    -- A snack of 0.02 is more than a fortieth of Hungry's range (0.7 / 40 = 0.0175): it restarts too.
    values.HUNGER = values.HUNGER - 0.02; MoodleClock.sample(player, 17)
    assert(MoodleClock.rate(player, "HUNGRY") == nil)
    -- A loaded game whose clock went back also starts again.
    for minute = 18, 23 do MoodleClock.sample(player, minute) end
    MoodleClock.sample(player, 3)
    assert(MoodleClock.rate(player, "HUNGRY") == nil)
    MoodleClock.forget(player)
    -- A turn: Endurance falls 0.005 a minute for 20 minutes during a run, then
    -- recovers 0.005 a minute. The watch starts where it turned, so after five
    -- minutes of rest the rate is the recovery, not the average of both.
    for minute = 0, 20 do values.ENDURANCE = 0.60 - minute * 0.005; MoodleClock.sample(player, minute) end
    assert(near(MoodleClock.rate(player, "ENDURANCE"), -0.005))
    for minute = 21, 25 do values.ENDURANCE = 0.50 + (minute - 20) * 0.005; MoodleClock.sample(player, minute) end
    assert(near(MoodleClock.rate(player, "ENDURANCE"), 0.005), MoodleClock.rate(player, "ENDURANCE"))
    MoodleClock.forget(player)
    -- Fast but steady (0.02 a minute, more than a fortieth of Endurance's 0.75) is a rate, not a jump.
    for minute = 0, 10 do values.ENDURANCE = 0.30 + minute * 0.02; MoodleClock.sample(player, minute) end
    assert(near(MoodleClock.rate(player, "ENDURANCE"), 0.02), MoodleClock.rate(player, "ENDURANCE"))
    -- Every survivor being played has a history; one who is gone is forgotten.
    local second = setmetatable({}, {__index = player})
    for minute = 11, 20 do values.ENDURANCE = 0.50; MoodleClock.sample(second, minute) end
    assert(MoodleClock.rate(second, "ENDURANCE") == 0)
    MoodleClock.keep({second})
    assert(MoodleClock.rate(player, "ENDURANCE") == nil and MoodleClock.rate(second, "ENDURANCE") == 0)
    MoodleClock.keep({})
    assert(MoodleClock.rate(second, "ENDURANCE") == nil)
    print("moodle-clock: rate is watched, and a meal, a turn or a clock jump restarts it")
end

do
    -- The card: Zen on its last tier and Mindfulness on its second say when
    -- they are gone the same way; Hungry rising, Endurance easing, and a heavy
    -- load (no value to time) all show.
    zen.Zen = {tier = 1, left = 40, gone = 40, span = 100, next = 0, key = 1}
    zen.MindfulState = {tier = 2, left = 12, gone = 42, span = 31, next = 1, name = "Strong Mindfulness", key = 2}
    levels.HUNGRY, levels.ENDURANCE, levels.HEAVY_LOAD = 2, 1, 1
    for minute = 0, 10 do
        values.HUNGER = 0.30 + minute * 0.001
        values.ENDURANCE = 0.60 + minute * 0.005
        MoodleClock.sample(player, minute)
    end
    local model = Card.read(player)
    assert(model[1].label == "Zen I" and model[2].label == "Strong Mindfulness" and model[3].label == "Hungry", model[3].label)
    local rows = {}
    Card.rows(nil, model, rows)
    local lines = texts(rows)
    -- Zen I, 40 minutes (100 real seconds, shown to the nearest minute) left, its last tier.
    assert(lines[1] == "Zen I | 40m left (2m real)", lines[1])
    assert(lines[2] == "Last tier, gone in 40m (2m real).", lines[2])
    assert(lines[4] == "All tiers gone in 42m (2m real).", lines[4])
    -- Hungry at 0.31 rising 0.001: Very Hungry at 0.45 in 140 minutes (350 s, 6m real).
    assert(lines[5] == "Hungry | worse in 2h 20m (6m real)", lines[5])
    -- Both on tier 1, the heavy load (a quarter of the way, for want of a value)
    -- before Moderate Exertion at 0.65, a tenth of the way: (0.75 - 0.65) / (0.75 - 0.5) / 4.
    assert(lines[6] == "Heavy Load | tier 1 of 4", lines[6])
    -- Recovering 0.005 a minute, it clears past 0.75 in 20 minutes (50 s).
    assert(lines[7] == "Moderate Exertion | easing", lines[7])
    assert(lines[8] == "Clears in 20m (50s real).", lines[8])
    -- The worst game moodle heads the card; the timeline knows each change.
    local pill = Card.pill(model)
    assert(pill.text == "Hungry" and pill.tone == "warn")
    local events = {}
    for _, e in ipairs(Card.events(model)) do events[e.text] = e.minutes end
    assert(near(events["Hungry gets worse"], 140) and near(events["Moderate Exertion clears"], 20) and events["Zen I ends"] == 40
        and events["Strong Mindfulness fades a tier"] == 12, "timeline events")
    -- Two game moodle changes go on the timeline: one getting worse first
    -- (A, though later), then the soonest of the rest (B easing at 5).
    local many = {{label = "A", level = 1, worse = 30}, {label = "B", level = 2, ease = 5, gone = 50}, {label = "C", level = 1, gone = 10}}
    local soonest = {}
    for _, e in ipairs(Card.events(many)) do soonest[#soonest + 1] = e.text end
    assert(table.concat(soonest, ",") == "A gets worse,B eases a tier", table.concat(soonest, ","))
    -- Before five minutes of watching, a timed moodle says so instead of guessing.
    MoodleClock.forget(player)
    zen.Zen, zen.MindfulState = nil, nil
    levels.ENDURANCE, levels.HEAVY_LOAD = 0, 0
    rows = {}
    Card.rows(nil, Card.read(player), rows)
    assert(texts(rows)[1] == "Hungry | timing it", texts(rows)[1])
    -- Mindfulness on its last tier (the case that showed nothing) says when it ends.
    zen.MindfulState = {tier = 1, left = 160, gone = 160, span = 300, next = 0, name = "Mindfulness", key = 3}
    levels.HUNGRY = 0
    rows = {}
    Card.rows(nil, Card.read(player), rows)
    assert(texts(rows)[2] == "Last tier, gone in 2h 40m (7m real).", texts(rows)[2])
    zen.MindfulState = nil
    print("moodle-card: every moodle, with the same gone line on a last tier")
end

do
    -- Which moodles exist comes from the game's registry: another mod's moodle
    -- shows, untimed, under its own name.
    local custom = {name = "othermod:homesick"}
    labels["othermod:homesick"] = {"Homesick"}
    local list = {MoodleType.HUNGRY, custom}
    Registries = {MOODLE_TYPE = {values = function() return {size = function() return #list end, get = function(_, i) return list[i + 1] end} end}}
    local tostringBefore = tostring
    tostring = function(value) if value == custom then return "othermod:homesick" end return tostringBefore(value) end
    local moodlesBefore = player.getMoodles
    player.getMoodles = function()
        local inner = moodlesBefore()
        local level, display = inner.getMoodleLevel, inner.getMoodleDisplayString
        inner.getMoodleLevel = function(self, t) if t == custom then return 1 end return level(self, t) end
        inner.getMoodleDisplayString = function(self, t) if t == custom then return "Homesick" end return display(self, t) end
        return inner
    end
    levels.HUNGRY = 1
    local found = {}
    for _, entry in ipairs(MoodleClock.read(player)) do found[entry.label] = entry end
    assert(found.Homesick and not found.Homesick.clock and found.Peckish and found.Peckish.clock, "registry moodles, timed where known")
    player.getMoodles, tostring, Registries = moodlesBefore, tostringBefore, nil
    print("moodle-clock: every registered moodle shows, another mod's too")
end
