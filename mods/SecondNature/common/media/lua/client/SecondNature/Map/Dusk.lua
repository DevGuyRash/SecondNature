-- Whether the route is driven in daylight: the estimated arrival at each stop and at the end
-- against the game's dusk for today. Plain Lua; `Dusk.env.read()` is the game's clock.
--
-- The day: { tod, dawn, dusk, perSecond }, all in game hours (0 to 24) except perSecond, the game
-- hours that pass in a second of real time at normal speed (the estimates are real seconds at
-- normal speed, as the pace was learned); or { endless = "day" | "night" } for a world where the
-- sun never sets or never rises. Only today's dusk is read, so an arrival that falls on the next
-- day's daylight is "not known", not guessed at.
-- An arrival is a time or, where the time estimate is a range (Travel.interval), two: the early
-- and late ends. The range is compared with the daylight as a span, not by its ends:
--   light       the whole range is between dawn and dusk: "N to M min of light to spare"
--   dark        the whole range is after dusk
--   beforeDawn  the whole range is before dawn (it is now before dawn)
--   straddle    the range holds both light and dark (side: "dusk", "dawn" or "both")
--   endlessDay  the sun never sets: no dusk to be before
--   unknown     dusk cannot be read, or the arrival is on another day
local Format = require "SecondNature/Map/Format"
local Dusk = { env = { read = function() return nil, "noDusk" end } }

-- secs = { est, lo, hi }: seconds from now (lo and hi only for a range). `day` from Dusk.env.read.
-- Returns { state, spare = { lo, est, hi } (game minutes of light left, state "light"), best (state
-- "straddle", side "dusk": the most light there could be), side, reason (state "unknown") }.
function Dusk.assess(day, secs)
    if not day then return { state = "unknown", reason = "noDusk" } end
    if day.endless == "day" then return { state = "endlessDay" } end
    if day.endless == "night" then return { state = "dark", endless = true } end
    local lo, hi = secs.lo or secs.est, secs.hi or secs.est
    local aLo, aEst, aHi = day.tod + lo * day.perSecond, day.tod + secs.est * day.perSecond, day.tod + hi * day.perSecond
    if math.max(aLo, aEst, aHi) >= day.dawn + 24 then return { state = "unknown", reason = "nextDay" } end
    -- No overlap with the daylight at all: before dawn, or after dusk.
    if aHi < day.dawn then return { state = "beforeDawn" } end
    if aLo > day.dusk then return { state = "dark" } end
    if aLo >= day.dawn and aHi <= day.dusk then
        return { state = "light", spare = { lo = (day.dusk - aHi) * 60, est = (day.dusk - aEst) * 60, hi = (day.dusk - aLo) * 60 }, range = secs.lo ~= nil }
    end
    local dark = aLo < day.dawn
    local late = aHi > day.dusk
    if dark and late then return { state = "straddle", side = "both" } end
    if dark then return { state = "straddle", side = "dawn" } end
    return { state = "straddle", side = "dusk", best = (day.dusk - aLo) * 60 }
end

-- One assessment for each of `etas` (Route.etas): the arrival is the driving time plus the stays
-- at the stops before it. `interval(expected)` gives the low and high driving time or nil. A stop
-- whose leg is still being worked out has none (false), and neither has any stop after it: its
-- arrival counts the distance of that leg, which is not known yet.
function Dusk.stops(etas, interval)
    local day, reason = Dusk.env.read()
    local out, waiting = {}, false
    for i, e in ipairs(etas) do
        if e.working then waiting = true end
        if waiting then out[i] = false
        elseif not day then out[i] = { state = "unknown", reason = reason or "noDusk" }
        else
            local lo, hi = nil, nil
            if interval then lo, hi = interval(e.expected) end
            out[i] = Dusk.assess(day, { est = e.expected + e.stay, lo = lo and (lo + e.stay) or nil, hi = hi and (hi + e.stay) or nil })
        end
    end
    return out
end

local function minutes(m, say)
    local whole = math.floor(m + 0.5)
    if whole < 1 then return say("duskUnderMinute") end
    return Format.duration(whole * 60)
end

-- The words for one assessment, or nil for none (false). `say(key, ...)` is the translation.
function Dusk.text(d, say)
    if not d then return nil end
    if d.state == "light" then
        local s = d.spare
        local a, b = minutes(s.lo, say), minutes(s.hi, say)
        if d.range and a ~= b then return say("duskLightRange", a, b) end
        return say("duskLight", minutes(s.est, say))
    end
    if d.state == "dark" then return say("duskDark") end
    if d.state == "beforeDawn" then return say("duskBeforeDawn") end
    if d.state == "endlessDay" then return say("duskEndlessDay") end
    if d.state == "straddle" then
        if d.side == "dawn" then return say("duskMaybeDawn") end
        if d.side == "dusk" and d.best >= 0.5 then return say("duskMaybeBest", minutes(d.best, say)) end
        return say("duskMaybe")
    end
    if d.reason == "nextDay" then return say("duskNextDay") end
    return say("duskUnknown")
end

-- The sentences explaining it (for the route's menu): what dusk is today, and the arrival.
function Dusk.why(day, d, say)
    local out = {}
    if not day then out[1] = say("duskWhyNoDusk") return out end
    if day.endless == "day" then out[1] = say("duskWhyEndlessDay") return out end
    if day.endless == "night" then out[1] = say("duskWhyEndlessNight") return out end
    local function clock(h)
        local m = math.floor(h * 60 + 0.5)
        return string.format("%02d:%02d", math.floor(m / 60) % 24, m % 60)
    end
    out[1] = say("duskWhyDay", clock(day.dawn), clock(day.dusk), clock(day.tod))
    if d and d.state == "unknown" and d.reason == "nextDay" then out[#out + 1] = say("duskWhyNextDay") end
    out[#out + 1] = say("duskWhyRange")
    return out
end

return Dusk
