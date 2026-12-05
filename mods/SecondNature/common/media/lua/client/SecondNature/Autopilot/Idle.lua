-- What Autopilot does when nothing needs doing: every need met, no danger,
-- and nobody at the controls for a while (Recovery.waitMs.idle, or away).
-- Quick and timely first, long last: eat and drink before night; build
-- Mindfulness before stress, panic, pain or hunger come; keep carried bottles
-- full; read skill books (for the plan's skills, then those trained by hand lately, then any in reach; a read
-- gives way when Mindfulness needs renewing). Each has its own switch, gives way to any need, danger or input like
-- the rest of Autopilot, and rests after it ends so it never flaps. Last, any
-- training the player allowed for idle time (IdleTraining), run as a plan of
-- its own. Every choice and every skip is logged with its reason.
local Clock = require "SecondNature/Autopilot/Clock"
local Fluids = require "SecondNature/Autopilot/Fluids"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Needs = require "SecondNature/Autopilot/SurvivalNeeds"
local Options = require "SecondNature/Autopilot/Options"
local Books = require "SecondNature/Autopilot/Books"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"
local Runner = require "SecondNature/Autopilot/Runner"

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
Idle.trainRestMs = 600000    -- after idle training found nothing it could start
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
    log:event("idle.bottles", {"item", item:getFullType(), "room", room, "started", started}, player)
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

-- Training the player allowed for idle time: a plan of those skills that can start now, up to their own goal levels,
-- run by the same Runner as any plan (so the same care, danger, bag and restore rules), and ended by the first
-- thing that keeps idle work from starting. Nothing is fetched for it.
activities[#activities + 1] = {id = "train", run = function(player, state, now)
    local chosen = IdleTraining.chosen()
    if #chosen == 0 then return false, "off" end
    if state.plan then return false, "plan-running" end
    -- Cooking the player asked for is the job; idle training does not start beside it.
    if state.cooking then return false, "cooking" end
    -- Only someone who counts as away by the configured time: the generic idle wait is shorter.
    if not R.away(player, now) then return false, "not-away" end
    if state.idleTrainNext and now < state.idleTrainNext and state.idleTrainNext - now <= Idle.trainRestMs then return false, "resting" end
    local Registry = require "SecondNature/Autopilot/Registry"
    local ids, goals = {}, {}
    for _, row in ipairs(chosen) do
        local def = Registry.get(row.id)
        local level = def and Runner.levelOf(player, def)
        if level and level < row.goal and Runner.startable(player, state, row.id) then
            ids[#ids + 1], goals[row.id] = row.id, row.goal
        end
    end
    if #ids == 0 then
        state.idleTrainNext = now + Idle.trainRestMs
        return false, "nothing-ready"
    end
    state.plan = Runner.new(ids, "alternate", {explicit = false, goals = goals})
    log:event("idle.train", {"entries", table.concat(ids, ",")}, player)
    return Runner.advance(player, state, now)
end}

Idle.activities = activities

-- before: an activity's id; those ahead of it are tried and it, with the rest, is not (a running idle plan asks
-- whether anything ahead of training wants the time).
function Idle.advance(player, state, now, before)
    local blocked = Idle.blocked(player, state, now)
    if blocked then
        if not before then log:change("idle.skip", blocked, {"reason", blocked}, player) end
        return false
    end
    local skipped = {}
    for _, activity in ipairs(activities) do
        if activity.id == before then return false end
        local started, why = activity.run(player, state, now)
        if started then
            log:change("idle.skip", "chose:" .. activity.id, {"reason", "chose", "activity", activity.id}, player)
            log:event("idle.choice", {"activity", activity.id, "passed", table.concat(skipped, " ")}, player)
            return true
        end
        skipped[#skipped + 1] = activity.id .. "=" .. tostring(why or "no")
    end
    local summary = table.concat(skipped, " ")
    log:change("idle.skip", summary, {"reason", "nothing-to-do", "activities", summary}, player)
    return false
end

return Idle
