-- Game time in the player's own time. The sandbox day length makes an
-- in-game hour a real minute or several; this is the one place that knows.
-- Reads only. Real times are at normal speed: fast-forward and sleep shorten them.
local Num = require "SecondNature/Core/Lang/Num"
local Clock = {}

-- The wall clock, in whole milliseconds, is the core's one (Core/Runtime/Clock); the game-time functions below are this module's.
Clock.wallMs = require("SecondNature/Core/Runtime/Clock").wallMs

local function real(value) return Num.finite(value, -math.huge, math.huge) end

local function clock() return getGameTime and getGameTime() or nil end

-- Real minutes one in-game day takes at normal speed (the sandbox Day Length);
-- fallback (60 unless given) when the game cannot say.
function Clock.dayMinutes(fallback)
    local ok, minutes = pcall(function() return clock():getMinutesPerDay() end)
    return ok and real(minutes) and minutes > 0 and minutes or fallback or 60
end

-- Real seconds for a span of in-game minutes.
function Clock.realSeconds(gameMinutes) return gameMinutes * Clock.dayMinutes() * 60 / 1440 end

-- On a server the client's clock is set to the server's every syncMs real
-- milliseconds (GameTime.SYNC_CLOCK_MS, checked by tools/game_rules.py), so
-- it can be set back by at most the in-game time that passes in between.
Clock.syncMs = 10000

-- In-game minutes since midnight, with the fraction of the current minute.
function Clock.minuteOfDay()
    local ok, hours = pcall(function() return clock():getTimeOfDay() end)
    if ok and real(hours) then return hours * 60 end
end

-- In-game hours since the world began, for rates measured over time.
function Clock.worldHours()
    local ok, hours = pcall(function() return clock():getWorldAgeHours() end)
    if ok and real(hours) then return hours end
end

-- In-game minutes until the game's next tick of every `period` minutes.
function Clock.untilTick(period)
    local minute = Clock.minuteOfDay()
    if not minute then return period end
    local left = period - minute % period
    return left > 0 and left or period
end

-- Compact spans, two units at most and never a zero second unit:
-- "45m", "2h 5m", "3d", "3d 4h". Number and unit sit together.
local function span(value, big, bigUnit, smallUnit)
    local whole, rest = math.floor(value / big), value % big
    return whole .. bigUnit .. (rest > 0 and (" " .. rest .. smallUnit) or "")
end

-- An in-game span from minutes: "12m", "5h 20m", "3d 4h".
function Clock.game(minutes)
    minutes = math.max(0, math.floor((minutes or 0) + 0.5))
    if minutes < 60 then return minutes .. "m" end
    if minutes < 1440 then return span(minutes, 60, "h", "m") end
    return span(math.floor(minutes / 60), 24, "d", "h")
end

-- A real span from seconds: "40s", "12m", "1h 5m", "2d 3h".
function Clock.real(seconds)
    seconds = math.max(0, math.floor((seconds or 0) + 0.5))
    if seconds < 60 then return seconds .. "s" end
    local minutes = math.floor(seconds / 60 + 0.5)
    if minutes < 60 then return minutes .. "m" end
    if minutes < 1440 then return span(minutes, 60, "h", "m") end
    return span(math.floor(minutes / 60), 24, "d", "h")
end

-- Both halves of an in-game span, for styling them apart: "8d 3h", "1d".
function Clock.parts(minutes) return Clock.game(minutes), Clock.real(Clock.realSeconds(minutes)) end

-- An in-game span and its real time: "8d 3h (1d real)".
function Clock.both(minutes)
    local game, realTime = Clock.parts(minutes)
    return game .. " (" .. realTime .. " real)"
end

-- "In 2h (40m real) at normal speed." for a tooltip: the game time plain, the real part quieter.
function Clock.tip(minutes)
    local Theme = require "SecondNature/Core/UI/Theme"
    local game, realTime = Clock.parts(minutes)
    local c = Theme.colors
    return Theme.rich({{{"In ", c.dim}, {game, c.text}, {" (" .. realTime .. " real)", c.faint}, {" at normal speed.", c.dim}}})
end

return Clock
