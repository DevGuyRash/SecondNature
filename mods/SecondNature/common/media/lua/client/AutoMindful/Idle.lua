-- What Autopilot does when nothing needs doing: every need met, no danger,
-- and nobody at the controls for a while (Presence.policy.idle, or away).
-- Quick and timely first, long last: eat and drink before night; build
-- Mindfulness before stress, panic, pain or hunger come; keep carried bottles
-- full; read skill books (for the plan's skills, then those trained by hand lately, then any in reach; a read
-- gives way when Mindfulness needs renewing). Each has its own switch, gives way to any need, danger or input like
-- the rest of Autopilot, and rests after it ends so it never flaps. Every
-- choice and every skip is logged with its reason.
local Clock = require "AutoMindful/Clock"
local Fluids = require "AutoMindful/Fluids"
local Log = require "AutoMindful/Log"
local Needs = require "AutoMindful/SurvivalNeeds"
local Options = require "AutoMindful/Options"
local Books = require "AutoMindful/Books"

local Idle = {}
local P -- the Controller's parts, bound once it has loaded
local R -- what Recovery itself decides: permit, bottle

-- Evening runs from 19:00 until 05:00: what is eaten then lasts the night.
Idle.evening = {from = 19 * 60, to = 5 * 60}
Idle.topUpAt = 0.05          -- the bedtime top-up's own threshold
Idle.bottleRoom = 0.5        -- litres of room, or half a vessel, worth a walk
Idle.studyRestMs = 600000    -- after a book was put down without progress
Idle.fetchRestMs = 1200000   -- between walks to fill bottles
Idle.eveningRetryMs = 600000 -- after nothing at hand for an evening top-up
Idle.careRestMs = 60000      -- after a book was put down for other care
-- Care that puts a book down but that the idle rule does not itself wait on.
Idle.otherCare = {["care:painkillers-available"]=true, ["care:lifestyle-care"]=true,
    ["care:boredom-reading"]=true, ["care:other-automation"]=true}

function Idle.bind(parts, recovery) P, R = parts, recovery end

function Idle.isEvening(minute)
    if type(minute) ~= "number" then return false end
    return minute >= Idle.evening.from or minute < Idle.evening.to
end

-- The night an evening minute belongs to. The game's world age counts from
-- 07:00 (GameTime.getWorldAgeHours), so its whole days turn over at 07:00,
-- outside the evening: one evening, midnight included, is one whole day.
function Idle.eveningKey(worldHours)
    if type(worldHours) ~= "number" then return nil end
    return math.floor(worldHours / 24)
end

-- Why idle work may not start now, or nil. The same reasons put a skill book
-- down mid-read (Controller.studyBreak), so stopping never invites a restart.
function Idle.blocked(player, state, now)
    if not state.recovery then return "not-autopilot" end
    if state.guard then return "danger" end
    if state.lowHealth then return "low-health" end
    if state.excursion then return "trip" end
    if state.pending then return "busy" end
    return P.idleHeld(player, state, now)
end

-- Each activity returns started, or false and why not.
local activities = {}

activities[#activities + 1] = {id = "evening", run = function(player, state, now)
    if not Options.idleStock() then return false, "off" end
    local minute = Clock.minuteOfDay()
    if not Idle.isEvening(minute) then return false, "daytime" end
    local key = Idle.eveningKey(Clock.worldHours())
    state.idleEvening = state.idleEvening or {}
    state.idleEveningRetry = state.idleEveningRetry or {}
    local full = player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN) >= 3
    local why = "topped-up"
    for _, kind in ipairs({"water", "food"}) do
        local retry = state.idleEveningRetry[kind]
        if state.idleEvening[kind] ~= key then
            local value = P.stat(player, kind == "water" and "THIRST" or "HUNGER")
            if kind == "food" and full then why = "full"
            elseif value < Idle.topUpAt then why = "not-needed"
            elseif retry and now >= retry - Idle.eveningRetryMs and now < retry then why = "nothing-at-hand"
            elseif P.supply(player, state, kind, kind == "water" and full, nil, nil, true, true) then
                -- Once an evening each: the next bite waits for the night to pass.
                state.idleEvening[kind], state.idleEveningRetry[kind] = key, nil
                return true
            else
                -- Nothing at hand: look again in a while, in case something turns up.
                state.idleEveningRetry[kind], why = now + Idle.eveningRetryMs, "nothing-at-hand"
            end
        end
    end
    return false, why
end}

activities[#activities + 1] = {id = "prepare", run = function(player, state, now)
    return P.prepareTier(player, state, now)
end}

activities[#activities + 1] = {id = "bottles", run = function(player, state, now)
    if not Options.idleBottles() then return false, "off" end
    if not Options.refill() then return false, "refill-off" end
    if not Options.searchNearby() then return false, "no-walking" end
    -- A walk is for someone away, as every other walk Autopilot takes for
    -- something not yet needed; and never while it backs off after a setback.
    if not R.away(player, now) then return false, "not-away" end
    if R.backingOff(state, now) then return false, "backing-off" end
    if state.idleFetchNext and now < state.idleFetchNext and state.idleFetchNext - now <= Idle.fetchRestMs then return false, "resting" end
    local item, room = R.bottle(player, state)
    if not item then return false, "full" end
    local fluid = Fluids.container(item)
    local capacity = fluid and fluid:getCapacity() or 0
    if room < Idle.bottleRoom and room < capacity * 0.5 then return false, "nearly-full" end
    state.idleFetchNext = now + Idle.fetchRestMs
    local started = P.fetchWater(player, state)
    Log.event(player, "idle.bottles", "item", item:getFullType(), "room", room, "started", started)
    return started, not started and "no-known-water" or nil
end}

activities[#activities + 1] = {id = "study", run = function(player, state, now)
    if not Options.idleStudy() then return false, "off" end
    -- A read that ended on its own without turning a page rests. One put down
    -- for a need, a step or Mindfulness waits on that cause instead.
    local last = state.idleStudyEnd
    local own = last and (last.cause == "cut" or last.cause == "finished" or last.cause == "context-menu")
    if own and not last.progressed and now >= last.at and now - last.at < Idle.studyRestMs then return false, "resting" end
    -- Put down for other care (painkillers, the toilet, a leisure read): give
    -- that care a minute to start, so the book is not picked up and put down again.
    local care = last and Idle.otherCare[last.cause]
    if care and now >= last.at and now - last.at < Idle.careRestMs then return false, "after-care" end
    -- The plan's perks first, then those trained by hand lately (a walk to a known book is for someone away,
    -- like any walk for something not yet needed), then any skill book in reach, as before.
    local trips = Options.searchNearby() and R.away(player, now) and not R.backingOff(state, now)
        and R.permit(player, state, "explore", now) and true or false
    local wanted = Books.planPerks(state)
    -- Cooking practice is an idle entry of its own: its skill's book counts.
    if Options.cookTraining and Options.cookTraining() ~= "off" then Books.addPerk(wanted, "Cooking") end
    return Books.advance(player, state, now, {source = "idle", plan = wanted, recent = Options.idleBooks and Options.idleBooks() or false,
        others = true, trips = trips})
end}

Idle.activities = activities

function Idle.advance(player, state, now)
    local blocked = Idle.blocked(player, state, now)
    if blocked then
        Log.change(player, "idle.skip", blocked, "reason", blocked)
        return false
    end
    local skipped = {}
    for _, activity in ipairs(activities) do
        local started, why = activity.run(player, state, now)
        if started then
            Log.change(player, "idle.skip", "chose:" .. activity.id, "reason", "chose", "activity", activity.id)
            Log.event(player, "idle.choice", "activity", activity.id, "passed", table.concat(skipped, " "))
            return true
        end
        skipped[#skipped + 1] = activity.id .. "=" .. tostring(why or "no")
    end
    local summary = table.concat(skipped, " ")
    Log.change(player, "idle.skip", summary, "reason", "nothing-to-do", "activities", summary)
    return false
end

return Idle
