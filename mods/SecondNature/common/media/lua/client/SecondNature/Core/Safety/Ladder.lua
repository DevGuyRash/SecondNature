-- The safety ladder: what is done about zombies, one rung at a time, by the modules that registered the rungs. See
-- docs/core/index.md, "Safety". The core owns the machinery (the order, the danger reading, who is at the controls, the
-- countdown for a player who may be there, one rung at a time, letting go); a module owns what its rungs do.
--
--   Ladder.rung(spec)          registers a rung (again with the same id: replaces it). spec:
--     id         module-qualified ("autopilot.hide")
--     owner      the module ("autopilot"): the log its countdown lines go to, the name its Control claim is made under
--     order      a number; rungs are tried from the lowest. The orders in use: 100 pause (Autopilot: a present player is
--                warned, work pauses; away, it keeps still), 200 fight or flee (Defense, see below), 300 hide and 400 log
--                off (Autopilot)
--     applies(r) true when the rung is wanted for this reading (r below)
--     act(r)     true: the rung holds the survivor and takes the update (the caller runs nothing else of its own);
--                "keep": the rung holds the survivor but the caller carries on (a pause that only warns, keeping still);
--                false or nil: it cannot now (no room to hide in, the game would not quit), and the next rung that
--                applies is tried
--     release(r, why)  optional: the ladder lets go of the rung. why: "clear" (the danger is over: every rung used since
--                the last clear reading is told), "changed" (another rung took over, or none could act), "forget"
--     holding(r) optional: true while the rung must keep the survivor whatever the reading says (a log-off under way, a
--                fight in progress): the ladder reads nothing else and returns true until it says false
--     ask        true: a player who may be there ("unsure") gets the countdown before this rung acts
--     words      what the countdown says the rung will do ("log off")
--     warn(r, seconds)  optional: called once when a countdown for this rung starts (a module's own alert)
--     control    a Control priority ("defense"): before the rung acts the ladder claims the body for `owner` at that
--                priority (Core/Body/Control: jobs and care, which rank below, yield to it), renews the claim while the
--                rung holds and releases it when it lets the rung go (only a claim the ladder made: a module that held the
--                body already keeps it). A refused claim (the player's own input, another automation mod) is "cannot"
--   Ladder.unrung(id)
--   Ladder.available(order)    true when a rung of that order is registered by a module that is on (Ladder.FIGHT: is there
--                              a fight-or-flee rung, for a setting that offers it only then)
--   Ladder.tick(body[, now[, given]]) -> took, rung id: runs the ladder once (the module whose work is running calls it
--                every update). took is true when the rung holding the survivor takes the update. now is wall-clock ms.
--                given (optional): `presence`, `pinned` and `here` from a module that keeps its own record of who is at
--                the controls; without them it is Core/Body/Presence (level, pinned, and a key observed)
--                `defend` (false: the module does not want a fight-or-flee rung to act before it leaves)
--   Ladder.hold(body, id)      a rung that took the survivor on its own, outside the ladder's tick (Defense on its own
--                              trigger), says so: the ladder counts it as the rung holding the survivor, so that it is
--                              given back (release "clear") when the danger is over. A rung that holds no claim (the pause)
--                              gives way to it; false (nothing changed) while a rung that holds a claim has the survivor
--   Ladder.current(body)       the id of the rung holding the survivor, or nil
--   Ladder.counting(body)      the countdown { at, rung, left (ms) } while one is on show, or nil
--   Ladder.here(body)          somebody is there (a key, the banner's "I am here"): presence is told, the countdown ends
--                              on the next tick
--   Ladder.forget(body[, owner]) lets go of everything (the rung's release with "forget", its claim, the countdown); with
--                              `owner`, only when the rung holding the survivor or the countdown is that module's
--
-- The reading r: { body, now, level, reason (Safety/Danger.read), presence ("present", "unsure" or "away"), pinned,
-- engagedMs (how long it has read engaged without a gap of GAP_MS: a chase reads engaged on one tick and clear on the
-- next), defend (false when the module whose work is running does not want the survivor defended before it leaves: its
-- own setting, passed as given.defend; a fight-or-flee rung does not apply then. Absent: wanted), countdown (true when
-- the countdown ran out and the rung acts for it) }. A countdown on show runs its
-- COUNTDOWN_MS even if the away time passes meanwhile; only an AFK pin skips it. The rungs of a module switched off
-- (Hooks.isOff) are passed over.
--
-- Defense's fight-or-flee rung (Defense/Rung.lua, registered from its install; Defense never requires Autopilot, and
-- Autopilot never names Defense):
--
--   Ladder.rung({ id = "defense.fight", owner = "defense", order = Ladder.FIGHT, control = "defense",
--       applies = function(r) return r.defend ~= false and r.presence ~= "present" and <Defense may take over> end,
--       act = function(r) <engage; return false when every option is unsafe> return true end,
--       holding = function(r) return <a fight is still under way> end,
--       release = function(r, why) <give the survivor back> end })
--
-- With it the ladder hands the survivor to Defense before hiding or logging off: Autopilot's work stops (the tick says the
-- update is taken), Defense holds the body at the `defense` priority, and when Defense's rung stops holding and no longer
-- applies, or cannot act, the ladder releases the claim and goes on with the next rung (hide, log off) or, once it is
-- clear, back to the work.
local Log = require "SecondNature/Core/Runtime/Log"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Safe = require "SecondNature/Core/Lang/Safe"
local Danger = require "SecondNature/Core/Safety/Danger"
local Presence = require "SecondNature/Core/Body/Presence"
local Control = require "SecondNature/Core/Body/Control"

local Ladder = {}

Ladder.GAP_MS = 1500        -- a chase that clears for less than this is the same chase
Ladder.COUNTDOWN_MS = 15000 -- unsure whether anyone is there: this long to press a key
Ladder.FIGHT = 200          -- the order of the fight-or-flee rung: after the pause, before hiding and logging off

local rungs = {} -- in order

local function sorted()
    table.sort(rungs, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.id < b.id
    end)
end

function Ladder.rung(spec)
    assert(type(spec) == "table" and type(spec.id) == "string" and type(spec.applies) == "function"
        and type(spec.act) == "function", "a rung needs an id, applies and act")
    Ladder.unrung(spec.id)
    spec.order = tonumber(spec.order) or 1000
    spec.owner = spec.owner or tostring(spec.id):match("^([^%.]+)") or "core"
    rungs[#rungs + 1] = spec
    sorted()
end

function Ladder.unrung(id)
    for i = #rungs, 1, -1 do
        if rungs[i].id == id then table.remove(rungs, i) end
    end
end

function Ladder.available(order)
    for _, rung in ipairs(rungs) do
        if rung.order == order and not Hooks.isOff(rung.owner) then return true end
    end
    return false
end

local function find(id)
    for _, rung in ipairs(rungs) do
        if rung.id == id then return rung end
    end
end

local function state(body)
    local l = body.ladder
    if not l then
        l = { used = {} }
        body.ladder = l
    end
    return l
end

-- A rung's function, under the guard of its owner's site (a failing rung is logged and reads as "no").
local function call(rung, what, ...)
    local fn = rung[what]
    if type(fn) ~= "function" then return nil end
    return Log.guardSteady(rung.owner .. ":ladder." .. rung.id .. "." .. what, fn, ...)
end

local function logger(rung) return Log.module(rung and rung.owner or "core") end

local function banner() return require "SecondNature/Core/UI/Banner" end

local function stopCountdown(body, l, why)
    local c = l.countdown
    if not c then return end
    l.countdown = nil
    Safe.try(banner().hide)
    if why then logger(find(c.rung)):event("ladder.countdown.over", { "rung", c.rung, "why", why }, body.character) end
end

-- Lets go of the current rung: its claim, if the ladder made it, then its release.
local function letGo(r, l, why)
    local rung = l.current and find(l.current)
    if l.claimed and rung then Control.release(r.body, rung.owner) end
    l.current, l.claimed = nil, nil
    if rung then call(rung, "release", r, why) end
end

-- How long the danger has read engaged without a gap: kept up while a rung holds the survivor too (the ladder reads nothing
-- else then), so that the moment it lets go the count is what the whole chase made it.
local function track(l, now, level)
    -- Time nobody read it says nothing: the next chase starts its own count.
    if l.readAt and (now < l.readAt or now - l.readAt > Ladder.GAP_MS) then l.engagedAt, l.lastEngaged = nil, nil end
    l.readAt = now
    if level == "engaged" then
        l.engagedAt = l.engagedAt or now
        l.lastEngaged = now
    elseif l.lastEngaged and (now < l.lastEngaged or now - l.lastEngaged > Ladder.GAP_MS) then
        l.engagedAt, l.lastEngaged = nil, nil
    end
end

local function reading(body, l, now, given)
    local level, reason = Danger.read(body)
    track(l, now, level)
    local presence, pinned = given.presence, given.pinned
    if presence == nil then
        presence, pinned = Presence.level(body), Presence.pinned(body)
        -- (Nobody at the controls by the one reading, though the pointer moves: away, as Defense's trigger reads it.)
        if presence ~= "away" and Presence.away(body) then presence = "away" end
    end
    if l.countdown and presence == "away" and not pinned then presence = "unsure" end
    return { body = body, now = now, level = level, reason = reason, presence = presence, pinned = pinned == true,
        engagedMs = l.engagedAt and now - l.engagedAt or 0, defend = given.defend }
end

local function wanted(r)
    local out = {}
    for _, rung in ipairs(rungs) do
        if not Hooks.isOff(rung.owner) and call(rung, "applies", r) then out[#out + 1] = rung end
    end
    return out
end

-- Tries the wanted rungs in order from the first; the first that acts holds the survivor.
local function climb(r, l, list)
    for _, rung in ipairs(list) do
        local claimed, ok = false, true
        if rung.control then
            local held = Control.owner(r.body)
            local mine = held and held.module == rung.owner
            if not mine then
                ok = Control.claim(r.body, rung.owner, rung.control, "safety ladder: " .. rung.id)
                claimed = ok
            end
        end
        local result = ok and call(rung, "act", r)
        if result == true or result == "keep" then
            if l.current ~= rung.id then
                -- (The claim the ladder made for the rung let go stays when the new rung's owner holds it now.)
                local before = l.current and find(l.current)
                local kept = rung.control and before and before.owner == rung.owner and l.claimed
                if kept then l.claimed = false end
                letGo(r, l, "changed")
                l.current, l.claimed = rung.id, claimed or kept
            elseif claimed then
                l.claimed = true
            end
            if rung.control then Control.renew(r.body, rung.owner) end
            l.used[rung.id] = true
            return result == true, rung.id
        end
        if claimed then Control.release(r.body, rung.owner) end
    end
    if l.current then letGo(r, l, "changed") end
    return false, nil
end

function Ladder.tick(body, now, given)
    if not body then return false end
    now = now or Clock.wallMs()
    given = given or {}
    local l = state(body)
    if given.here then l.here = given.here end
    local holder = l.current and find(l.current)
    if holder and call(holder, "holding", { body = body, now = now }) then
        if holder.control then Control.renew(body, holder.owner) end
        track(l, now, (Danger.read(body)))
        return true, holder.id
    end
    local r = reading(body, l, now, given)
    if r.level == "clear" then
        stopCountdown(body, l, "clear")
        local current = l.current and find(l.current)
        if l.claimed and current then Control.release(body, current.owner) end
        l.current, l.claimed = nil, nil
        local used = l.used
        l.used = {}
        for _, rung in ipairs(rungs) do
            if used[rung.id] then call(rung, "release", r, "clear") end
        end
        return false, nil
    end
    local list = wanted(r)
    local first = list[1]
    if first and first.ask and r.presence == "unsure" then
        local c = l.countdown
        if not c then
            c = { at = now, rung = first.id }
            l.countdown = c
            logger(first):event("ladder.countdown", { "rung", first.id, "why", r.reason }, body.character)
            call(first, "warn", r, math.floor(Ladder.COUNTDOWN_MS / 1000))
        end
        local left = Ladder.COUNTDOWN_MS - (now - c.at)
        if now >= c.at and left > 0 then
            c.left = left
            local seconds = math.ceil(left / 1000)
            Safe.try(banner().show, { kind = "countdown", title = "Zombies nearby", tone = "bad",
                text = "Press any key within " .. seconds .. " second" .. (seconds == 1 and "" or "s")
                    .. " or Second Nature will " .. tostring(first.words or "act") .. " to keep the survivor safe.",
                fraction = left / Ladder.COUNTDOWN_MS, button = "I am here",
                onButton = function() Ladder.here(body) end })
            return false, nil
        end
        -- Nobody pressed anything: as if away.
        stopCountdown(body, l, nil)
        r.presence, r.countdown = "away", true
        list = wanted(r)
    elseif l.countdown then
        stopCountdown(body, l, r.presence == "present" and "present" or "danger eased")
    end
    return climb(r, l, list)
end

function Ladder.hold(body, id)
    if not body or not find(id) then return false end
    local l = state(body)
    local held = l.current and find(l.current)
    if held and held.id ~= id then
        -- A rung that holds no claim (a pause that only keeps still) gives way; one that holds the survivor does not.
        if held.control then return false end
        letGo({ body = body, now = Clock.wallMs() }, l, "changed")
    end
    l.current, l.claimed = id, false
    l.used[id] = true
    return true
end

function Ladder.current(body)
    return body and body.ladder and body.ladder.current or nil
end

function Ladder.counting(body)
    return body and body.ladder and body.ladder.countdown or nil
end

function Ladder.here(body)
    if not body then return end
    Presence.observe(body, "key")
    local l = body.ladder
    if l and l.here then Safe.try(l.here) end
end

function Ladder.forget(body, owner)
    local l = body and body.ladder
    if not l then return end
    if owner then
        local rung = find(l.current or (l.countdown and l.countdown.rung) or "")
        if not (rung and rung.owner == owner) then return end
    end
    stopCountdown(body, l, nil)
    letGo({ body = body, now = Clock.wallMs() }, l, "forget")
    body.ladder = nil
end

return Ladder
