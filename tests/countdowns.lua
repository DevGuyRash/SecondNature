-- Moodle tier countdowns against Lifestyle's own decay (LSPerTenMinutes,
-- doMindfulnessDuration) and the sandbox day length, worked by hand: every
-- expected number below comes from those rules, not from the code.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
local function near(a, b, tolerance) return math.abs(a - b) <= (tolerance or 1e-6) end

local now, minutesPerDay, timeOfDay = 1000, 90, 9.5
function getTimestampMs() return now end
function getGameTime()
    return {getMinutesPerDay = function() return minutesPerDay end, getTimeOfDay = function() return timeOfDay end,
        getWorldAgeHours = function() return 100 end}
end
CharacterTrait = {DISCIPLINED = "disciplined"}
UIFont = {Small = 1, Medium = 2, Large = 3}
function getTextManager()
    return {getFontHeight = function() return 16 end, MeasureStringX = function(_, _, text) return #tostring(text) * 7 end}
end
local Clock = require "SecondNature/Autopilot/Clock"

-- --------------------------------------------------------------- the clock
do
    -- A 90 real-minute day: an in-game hour is 3.75 real minutes.
    assert(Clock.dayMinutes() == 90 and near(Clock.realSeconds(60), 225))
    assert(Clock.game(45) == "45m" and Clock.game(125) == "2h 5m" and Clock.game(1500) == "1d 1h" and Clock.game(1440) == "1d")
    assert(Clock.real(40) == "40s" and Clock.real(3725) == "1h 2m" and Clock.real(600) == "10m" and Clock.real(86400) == "1d")
    assert(Clock.both(60) == "1h (4m real)", Clock.both(60))
    -- 09:30 in game: Lifestyle's next ten-minute tick is at 09:40.
    assert(near(Clock.untilTick(10), 10)); timeOfDay = 9 + 37 / 60; assert(near(Clock.untilTick(10), 3))
    minutesPerDay = 0; assert(Clock.dayMinutes() == 60, "a broken setting falls back to the default hour"); minutesPerDay = 90
end
print("PASS game time turns into real time from the day length")

-- ----------------------------------------------------------- Zen, Mindfulness
function getModInfoByID() return {getModVersion = function() return "0.4.0.3" end} end
SandboxVars = {Text = {DividerMeditationNew = true}, Meditation = {MindfulnessDuration = 2}}
Perks = {Meditation = "meditation"}
local Info = require "SecondNature/Autopilot/WellnessInfo"
local data = {LSMoodles = {Zen = {Value = 1}, MindfulState = {Value = 0}}}
local rank, disciplined = 6, false
local survivor = {hasModData = function() return true end, getModData = function() return data end,
    getPerkLevel = function() return rank end, hasTrait = function(_, trait) return trait == "disciplined" and disciplined end}
do
    -- Lifestyle: -0.02 every ten minutes, gone below 0.2; HUD tiers at
    -- 0.15/0.3/0.5/0.7. From each Yoga strength (Value 0.25 x efficiency)
    -- the ticks to the first drop and to the end are 3/3, 1/15, 3/28, 15/40.
    for _, case in ipairs({{1, 4, 15, 40}, {0.75, 4, 3, 28}, {0.5, 3, 1, 15}, {0.25, 1, 3, 3}}) do
        data.LSMoodles.Zen.Value = case[1]
        local t = Info.zenCountdown(survivor, 10)
        assert(t.tier == case[2] and t.left == case[3] * 10 and t.gone == case[4] * 10,
            case[1] .. ": " .. t.tier .. " " .. t.left .. " " .. t.gone)
        assert(t.left <= t.span, "a tier never has more left than it lasts")
    end
    data.LSMoodles.Zen.Value = 0.5
    assert(Info.zenCountdown(survivor, 4).left == 4, "the first tick comes when the clock says")
    data.LSMoodles.Zen.Value = 0
    assert(Info.zenCountdown(survivor, 10) == nil)
end
print("PASS Zen counts down tick by tick as Lifestyle decays it")

do
    -- Strong Mindfulness (Value 0.45) with 25 minutes on the counter: it drops
    -- the minute after the counter reaches 0, so 26 minutes; then Mindfulness
    -- lasts the full duration: 30 minutes at rank 6, x1 at the default setting.
    data.LSMoodles.MindfulState.Value, data.MindfulnessMinutes = 0.45, 25
    local t = Info.mindfulnessCountdown(survivor, 0)
    assert(t.tier == 2 and t.left == 26 and t.gone == 56 and t.next == 1, t.tier .. " " .. t.left .. " " .. t.gone)
    disciplined = true
    assert(Info.mindfulnessCountdown(survivor, 0.5).gone == 25.5 + 60, "Disciplined doubles it at rank 6")
    -- A meditation that earned the tier holds it: Lifestyle's action keeps the
    -- counter false and the minute tick refills it to 60, over and over. Once it
    -- stops, the next tick refills to 60 without counting, then 59..0 by minute
    -- 61, and it drops on minute 62; Mindfulness lasts its 60 more.
    local meditation = {Type = "LSMeditateAction", holdTime = true}
    ISTimedActionQueue = {getTimedActionQueue = function() return {queue = {meditation}} end}
    for _, counter in ipairs({false, 60, false, 60}) do
        data.MindfulnessMinutes = counter
        local held = Info.mindfulnessCountdown(survivor, 0)
        assert(held and held.held and held.tier == 2 and held.left == 62 and held.gone == 122,
            "held the same whichever way the counter flips: " .. tostring(counter))
    end
    assert(Info.mindfulnessCountdown(survivor, 0.5).left == 62, "steady while meditating: the most it can last once you stop")
    meditation.holdTime = false
    data.MindfulnessMinutes = 60
    assert(not Info.mindfulnessCountdown(survivor, 0).held, "a meditation that has not earned a tier holds nothing")
    ISTimedActionQueue = nil
    data.MindfulnessMinutes = false
    local stopped = Info.mindfulnessCountdown(survivor, 0)
    assert(stopped and not stopped.held and stopped.left == 62, "just stopped: counting from the next refill, not vanishing")
    data.MindfulnessMinutes = nil
    assert(Info.mindfulnessCountdown(survivor, 0).left == 62, "before Lifestyle's first tick it is the same")
    -- The minute at 0: the tier still shows and drops at the next tick.
    data.MindfulnessMinutes = 0
    local last = Info.mindfulnessCountdown(survivor, 0.25)
    assert(last and last.left == 0.75 and last.tier == 2, "the last minute of a tier still has its timer")
    data.MindfulnessMinutes, data.LSMoodles.MindfulState.Value = 0, 0
    assert(Info.mindfulnessCountdown(survivor, 0) == nil, "no tier, no timer")
end
print("PASS Mindfulness counts down a minute at a time, then a tier at a time, and holds while meditating")

do
    -- On a server the client's clock is set back to the server's now and then.
    -- Zen 0.25 is tier I with three ticks left (0.23, 0.21, then 0.19 clears it).
    local Moodle = require "SecondNature/Autopilot/ZenMoodle"
    data.LSMoodles.Zen.Value = 0.25
    timeOfDay = 9 + 37 / 60 -- 3 minutes to the 09:40 tick: 3 + 2 x 10 = 23
    local _, t = Moodle.countdown(survivor, "Zen")
    assert(near(t.left, 23) and near(t.gone, 23), t.left)
    timeOfDay = 9 + 36 / 60; now = now + 1000 -- set back a minute: 24 by the clock, still 23 shown
    _, t = Moodle.countdown(survivor, "Zen")
    assert(near(t.left, 23) and near(t.gone, 23), "never up a minute: " .. t.left)
    timeOfDay = 9 + 38 / 60; now = now + 1000 -- the clock passes it again: 22
    _, t = Moodle.countdown(survivor, "Zen")
    assert(near(t.left, 22), t.left)
    -- A real change starts over: a fresh Yoga to 0.75 is tier IV with three
    -- ticks to its drop; set back to 09:37 that is 3 + 2 x 10 = 23, above the 22 shown.
    data.LSMoodles.Zen.Value = 0.75
    timeOfDay = 9 + 37 / 60; now = now + 1000
    _, t = Moodle.countdown(survivor, "Zen")
    assert(t.tier == 4 and near(t.left, 23), "a new value is read fresh: " .. t.left)
    -- A rise bigger than a clock correction is a new state too. At this 90-minute
    -- day a game minute is 3.75 real seconds, so one 10-second sync is 2.67 game
    -- minutes and two (a late one) 5.33. Set back to 09:30: 10 + 20 = 30, 7 more.
    timeOfDay = 9.5; now = now + 1000
    _, t = Moodle.countdown(survivor, "Zen")
    assert(near(t.left, 30), "more than a clock correction is read fresh: " .. t.left)
    -- No Zen forgets it.
    data.LSMoodles.Zen.Value = 0
    assert(Moodle.countdown(survivor, "Zen") == nil)
    -- Strong Mindfulness held by a meditation (Disciplined at rank 6: 60 minutes).
    -- Held, it says the most it can last once you stop, 1 + 60 + 1 = 62, and does
    -- not move while you sit.
    data.LSMoodles.MindfulState.Value = 0.45
    ISTimedActionQueue = {getTimedActionQueue = function() return {queue = {{Type = "LSMeditateAction", holdTime = true}}} end}
    for _, minute in ipairs({30.5, 31, 31.9}) do
        timeOfDay = 9 + minute / 60; now = now + 1000
        _, t = Moodle.countdown(survivor, "MindfulState")
        assert(t.held and near(t.left, 62), minute .. ": " .. t.left)
    end
    -- Stopped 0.4 into the next minute with the counter false: 0.6 + 60 + 1 = 61.6, down from 62.
    ISTimedActionQueue, data.MindfulnessMinutes, timeOfDay = nil, false, 9 + 32.4 / 60
    _, t = Moodle.countdown(survivor, "MindfulState")
    assert(not t.held and near(t.left, 61.6), t.left)
    -- A quarter into the next minute the counter reads 60: 60 + 1 - 0.25 = 60.75.
    -- Set back to the minute's start it would read 61; it stays at 60.75.
    data.MindfulnessMinutes, timeOfDay = 60, 9 + 32.25 / 60
    _, t = Moodle.countdown(survivor, "MindfulState")
    assert(near(t.left, 60.75), t.left)
    timeOfDay = 9 + 32 / 60
    _, t = Moodle.countdown(survivor, "MindfulState")
    assert(near(t.left, 60.75), "Mindfulness never goes up either: " .. t.left)
    -- A reading older than two clock syncs (20 real seconds) is not something a
    -- correction explains: after 21 seconds the clock's 61 is shown as read.
    now = now + 21000
    _, t = Moodle.countdown(survivor, "MindfulState")
    assert(near(t.left, 61), "an old reading is not held: " .. t.left)
    data.LSMoodles.MindfulState.Value, data.MindfulnessMinutes = 0, nil
    assert(Moodle.countdown(survivor, "MindfulState") == nil)
    timeOfDay = 9.5
end
print("PASS a countdown never goes up while its moodle is unchanged")

do
    -- Two times on a tier above the first: when it drops a tier, and when every
    -- tier has run out, said as such so the two are not read as the same thing.
    local Moodle = require "SecondNature/Autopilot/ZenMoodle"
    data.LSMoodles.Zen.Value = 0.65
    local rows = Moodle.countdown(survivor, "Zen")
    local texts = {}
    for _, row in ipairs(rows) do if row.text then texts[#texts + 1] = row.text end end
    assert(texts[1]:find("^Drops to ") and texts[2]:find("^All tiers gone in "), table.concat(texts, " / "))
end
print("PASS the moodle says when it drops a tier and when all of it is gone")

do
    local Theme = require "SecondNature/Autopilot/Theme"
    local full, empty, half = Theme.timeLeft(1), Theme.timeLeft(0), Theme.timeLeft(0.5)
    assert(full.g > full.r and full.g > 0.7, "strong green when fresh")
    assert(empty.r > empty.g * 3 and empty.r < 0.7, "dark red when nearly gone")
    assert(half.r > 0.8 and half.g > 0.6, "amber halfway")
end
print("PASS time left runs from strong green to dark red")
print("Countdowns PASS")
