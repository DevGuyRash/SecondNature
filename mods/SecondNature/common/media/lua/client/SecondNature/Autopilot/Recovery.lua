-- What Recovery decides. The Controller owns the queue, the trips and the
-- receipts; this file owns judgement: who is at the controls, how dangerous it
-- is, what may be done about which need, and when to ask for help. The survival
-- parts (danger, first aid, last resort) also stand behind every training job.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Name = require "SecondNature/Core/Items/Name"
local Alerts = require "SecondNature/Autopilot/Alerts"
local Capacity = require "SecondNature/Core/Items/Capacity"
local Find = require "SecondNature/Core/Items/Find"
local Body = require "SecondNature/Core/Body/Body"
local Kitchen = require "SecondNature/Autopilot/Kitchen"
local Places = require "SecondNature/Core/World/Places"
local Grid = require "SecondNature/Autopilot/Grid"
local Store = require "SecondNature/Core/Data/Store"
local State = require "SecondNature/Core/Data/State"
local Keys = require "SecondNature/Autopilot/Keys"
local Beds = require "SecondNature/Autopilot/Beds"
local Danger = require "SecondNature/Core/Safety/Danger"
local FirstAid = require "SecondNature/Autopilot/FirstAid"
local GlassLoop = require "SecondNature/Autopilot/GlassLoop"
local Idle = require "SecondNature/Autopilot/Idle"
local Dressings = require "SecondNature/Autopilot/Dressings"
local Boil = require "SecondNature/Autopilot/Boil"
local Fetch = require "SecondNature/Autopilot/Fetch"
local Fluids = require "SecondNature/Autopilot/Fluids"
local IntakeGuard = require "SecondNature/Autopilot/IntakeGuard"
local Interject = require "SecondNature/Autopilot/Interject"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Needs = require "SecondNature/Autopilot/SurvivalNeeds"
local Options = require "SecondNature/Autopilot/Options"
local Outlook = require "SecondNature/Autopilot/Outlook"
local Outdoors = require "SecondNature/Autopilot/Outdoors"
local Preferences = require "SecondNature/Autopilot/Preferences"
local Presence = require "SecondNature/Core/Body/Presence"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Describe = require("SecondNature/Core/Runtime/Log").describe
local Supplies = require "SecondNature/Autopilot/Supplies"
local WaterSources = require "SecondNature/Autopilot/WaterSources"
local Safe = require "SecondNature/Core/Lang/Safe"

local Recovery = {}
local P -- the Controller's parts, bound once it has loaded
local watchMs, sampleMs, outlookMs, guardMs = 5000, 15000, 300000, 1500
local setbackMs, setbackLimitMs, setbackForgetMs = 15000, 600000, 900000
local aidRetryMs, aidConfirmMs, bedRetryMs, refillRetryMs = 5000, 4000, 900000, 60000
local lastResortMs, stalledMs, boxedAfter = 60000, 120000, 4
local bedtimeTopUp = 0.05
local waterFirst = {"water", "food"}
local foodFirst = {"food", "water"}

function Recovery.bind(parts)
    P = parts
    require("SecondNature/Autopilot/Shelter").bind(parts)
    Kitchen.bind(parts)
    Idle.bind(parts, {permit=Recovery.permit, away=Recovery.away, backingOff=Recovery.backingOff,
        bottle=function(player, state) return Recovery.idleBottle(player, state) end})
end

-- ---------------------------------------------------------------- presence

-- How long nobody has used the controls and nothing else has used the body.
function Recovery.aloneMs(player, state, now)
    if not (state.recoveryIdleAt and now >= state.recoveryIdleAt) then return 0 end
    return math.min(Presence.aloneMs(Body.of(player)), now - state.recoveryIdleAt)
end

function Recovery.away(player) return Presence.level(Body.of(player)) == "away" end
function Recovery.otherAutomation(player) return require("SecondNature/Core/Body/Control").external(Body.of(player)) end

-- Milliseconds alone (Core/Body/Presence) before each kind of help may take over; supplies at hand and dying needs never wait.
Recovery.waitMs = {posture = 10000, topUp = 10000, pressing = 5000, due = 15000, early = 30000, explore = 30000, sleep = 60000, idle = 120000}
Recovery.dangerQuietMs = Recovery.waitMs.idle -- optional work waits as long after the last danger as after the player

function Recovery.setAway(player, state, away)
    Presence.pin(Body.of(player), away)
    if not away then Presence.observe(Body.of(player), "key") end
    state.watchAt = nil -- say now what would go wrong, while there is someone to tell
    log:event("presence.pin", {"away", away}, player)
end

-- scouting: a guard that only says a zombie is in view from a window does not hold back the walk to supplies or the
-- looking for them (it still holds back everything else).
function Recovery.permit(player, state, what, now, scouting)
    if not state.recovery then return true end
    if state.guard and not (scouting and state.guard.window) then return false end
    return Recovery.away(player) or Recovery.aloneMs(player, state, now) >= Recovery.waitMs[what]
end

-- Walking off with the survivor is the most intrusive thing Recovery does. How
-- long it waits depends on how badly it is needed.
function Recovery.mayTravel(player, state, kind, now)
    local vital = kind == "food" or kind == "water"
    -- A zombie seen only from inside does not hold back scouting for care; everything else about it stays as it was.
    if state.guard and not state.guard.window then return vital and state.guard.level ~= "vehicle" and Needs.critical(player, kind) end
    if not state.recovery then return true end
    local level = vital and Needs.level(player, kind) or 0
    if Recovery.backingOff(state, now, level >= 4) then return false end
    if vital then
        if level >= 3 or state.lowHealth then return true end
        if level == 2 then return Recovery.permit(player, state, "pressing", now, true) end
        if level == 1 then return Recovery.permit(player, state, "due", now, true) end
        if Needs.due(player, kind) then return Recovery.permit(player, state, "early", now, true) end
        return Recovery.away(player)
    end
    if kind == "restroom" then return Recovery.permit(player, state, "pressing", now, true) end
    if kind == "literature" then return Recovery.permit(player, state, "explore", now, true) end
    return Recovery.permit(player, state, "due", now, true)
end

-- After a setback nobody is walked anywhere for a while; a dying survivor waits
-- a minute at most, whatever the setback was about.
function Recovery.backingOff(state, now, dying)
    if not state.tripsAt or now >= state.tripsAt or state.tripsAt - now > setbackLimitMs then return false end
    return not (dying and state.setbacks and now - state.setbacks.at >= 60000)
end

function Recovery.mayExplore(player, state, kind, now)
    if not state.recovery or state.lowHealth then return true end
    if (kind == "food" or kind == "water") and Needs.level(player, kind) >= 3 then return true end
    return Recovery.permit(player, state, "explore", now, true)
end

-- ------------------------------------------------------------------ danger

-- "reloading-reseat" is the plan putting a magazine back in a gun when a zombie comes into view:
-- two quiet seconds that leave the gun ready, which danger must not cut short.
local essential = {eating=true, drinking=true, preparing=true, transferring=true, firstaid=true, paincare=true,
    ["restoring-mask"]=true, returning=true, standing=true, kitchen=true, ["reloading-reseat"]=true}

-- Work that can wait until it is safe. A bite, a bandage and the way to water
-- for someone dying of thirst are not.
function Recovery.optionalWork(player, state)
    -- Shutting itself in a room because something followed it is the answer to the danger, not work
    -- that waits for it to pass.
    if state.shelter and state.shelter.walked and state.pending and state.phase == "travelling" then return false end
    if state.practiceCare and not (state.practiceCare.lowHealthHeal or state.practiceCare.target == "hunger") then return true end
    local trip = state.excursion
    if trip and state.pending and (trip.stage == "outbound" or trip.stage == "homebound" or trip.stage == "bed") then
        -- The way to known water or food for someone dying is essential. A search for a supply
        -- (an unopened container, or a walk through the rooms) is not: it waits for safety.
        -- The way back in from outside is never optional: stopping it leaves the survivor in the yard (and the car's
        -- door open) for as long as a zombie stays in view.
        if trip.outdoor and trip.stage == "homebound" then return false end
        -- The way out is optional, whatever the need, unless it is the dying survivor's yard trip and that still passes its
        -- gate this moment (a zombie in view or close makes it wait, or turn back).
        if trip.outdoor and trip.stage == "outbound" then
            return not (trip.urgent and Outdoors.admitted(state.player or player, Clock.wallMs(), trip))
        end
        local speculative = trip.target and (trip.target.unknown or trip.target.explore)
        return speculative or not ((trip.kind == "food" or trip.kind == "water") and trip.stage == "outbound" and Needs.critical(player, trip.kind))
    end
    if not state.pending or #state.pending == 0 then return false end
    -- A meal eaten only for the diet goal is not a need: a zombie in view stops it.
    if state.dietEating and state.phase == "eating" then return true end
    -- Fetching food for practice can wait; taking a dish out cannot.
    if state.phase == "kitchen" then
        local entry = Kitchen.ledger(player)
        -- Boiling water for dressings can wait too, except taking it off the heat.
        return entry ~= nil and ((entry.reason == "practice" and entry.stage ~= "cooking" and entry.stage ~= "finishing")
            or (entry.kind == "boil" and (entry.stage ~= "boil-off" or entry.after == "fill")))
    end
    if state.phase == "collecting" then return state.supplyKind == "literature" or state.lifestylePickup ~= nil or state.wantFetch ~= nil end
    return not essential[state.phase]
end

-- The job left running lives with this survivor in the world file. On a server the
-- last choice is also available before the world key settles, even after a crash.
Recovery.jobFile = "autopilot/resume"

-- Who the job belongs to on a server: the server, the account and the survivor.
function Recovery.jobOwner(player)
    if not (isClient and Safe.read(isClient) == true) then return nil end
    -- The server the game says it is connected to; the one Rejoin last joined if it cannot say.
    local ip = getServerIP and Safe.read(getServerIP)
    local port = getServerPort and Safe.read(getServerPort)
    if not ip or ip == "" then
        local Rejoin = Safe.read(function() return require "SecondNature/Autopilot/Rejoin" end)
        local data = Rejoin and Safe.read(Rejoin.load) or {}
        ip, port = data.ip, data.port
    end
    local user = Safe.read(function() return player:getUsername() end)
    local name = Safe.read(function()
        local d = player:getDescriptor()
        return d:getForename() .. " " .. d:getSurname()
    end)
    if not ip or ip == "" or not user or not name then return nil end
    return (table.concat({tostring(ip), tostring(port or ""), user, name}, "|"):gsub("[\r\n=]", " "))
end

local function nowSeconds() return getTimestamp and Safe.read(getTimestamp) or 0 end
local function hoursSurvived(player) return Safe.read(function() return player:getHoursSurvived() end) or 0 end

local function readJobFile()
    local out = {}
    local ok, value = pcall(Store.load, Recovery.jobFile)
    if ok and type(value) == "table" then
        for key, text in pairs(value) do
            if type(key) == "string" and key:match("^%w+$") then out[key] = tostring(text) end
        end
    end
    return out
end

local function writeJobFile(owner, job, at, hours)
    pcall(Store.save, Recovery.jobFile, {owner = owner, job = job or "", at = tostring(at), hours = string.format("%.3f", hours)})
end

local function saveChoice(player, job, at, hours)
    -- A dated Stop must win over an older job still present in the mirror.
    State.set(player, "Resume", job or (at > 0 and "" or nil))
    State.set(player, "ResumeHours", hours)
    State.set(player, "ResumeAt", at > 0 and at or nil)
end

local function sameLife(player, hours)
    return hoursSurvived(player) + 0.05 >= (tonumber(hours) or 0)
end

local function lastChoice(player)
    local owner = Recovery.jobOwner(player)
    if not owner then return nil end
    local kept = readJobFile()
    if kept.owner == owner and sameLife(player, kept.hours)
            and (tonumber(kept.at) or 0) >= (tonumber(State.get(player, "ResumeAt")) or 0) then return kept end
end

-- State normally favours the client file. For a job, honour a newer choice from
-- another computer, and never give a namesake a job from an earlier life.
function Recovery.restore(player)
    local job, at = State.get(player, "Resume"), tonumber(State.get(player, "ResumeAt")) or 0
    if not Keys.restore(player) then return false end
    if at > (tonumber(State.get(player, "ResumeAt")) or 0) or not sameLife(player, State.get(player, "ResumeHours")) then
        saveChoice(player, job, at, hoursSurvived(player))
    end
    local kept = lastChoice(player)
    if kept then saveChoice(player, kept.job, tonumber(kept.at) or 0, tonumber(kept.hours) or 0) end
    return true
end

function Recovery.rememberJob(player, mode, tier)
    local job = mode and (mode .. (tier ~= nil and (":" .. tostring(tier)) or "")) or nil
    local at, hours = nowSeconds(), hoursSurvived(player)
    saveChoice(player, job, at, hours)
    local owner = Recovery.jobOwner(player)
    if owner then writeJobFile(owner, job, at, hours) end
    -- Before 0.7.7 only Autopilot was kept, under its own key.
    if State.get(player, "Recovery") ~= nil then State.set(player, "Recovery", nil) end
end

-- Autopilot on (it is the job to carry on with) or off.
function Recovery.remember(player, on) Recovery.rememberJob(player, on and "recovery" or nil) end

-- mode, tier of the job to carry on with, or nil.
function Recovery.rememberedJob(player)
    local value = State.get(player, "Resume")
    local kept = lastChoice(player)
    if kept then value = kept.job end
    if type(value) == "string" and value ~= "" then
        local mode, tier = value:match("^([^:]+):?(.*)$")
        return mode, tonumber(tier) or (tier ~= "" and tier or nil)
    end
    if State.get(player, "Recovery") == true then return "recovery" end
end

function Recovery.remembered(player) return Recovery.rememberedJob(player) == "recovery" end

function Recovery.ended(player)
    Fluids.allowTainted = false
    Alerts.forget(player)
    -- The job's record of who is at the controls goes with it (its AFK pin too): the next job starts it afresh.
    Presence.forget(Body.of(player))
    Outdoors.forget(player)
    require("SecondNature/Autopilot/Shelter").forget(player)
end

-- After Stop has cleared its own actions, so the switch-off is not cleared with them.
function Recovery.kitchenStopped(player)
    local stove = Kitchen.ended(player)
    if stove then
        log:headline("kitchen.ended", {"result", stove}, player)
        Alerts.notice(player, "Kitchen", stove)
    end
end

function Recovery.kitchenSettled(player, state, now, cut) Kitchen.settle(player, state, now, cut) end
function Recovery.kitchenMeal(player, state, now) return state.recovery and Kitchen.meal(player, state, now) end
function Recovery.kitchen(player, state) return Kitchen.status(player, state) end

function Recovery.alerts(player) return Alerts.list(player) end

function Recovery.collectNearby(player) return Preferences.collectNearby(player) end
function Recovery.partName(part) return FirstAid.partName(part) end

function Recovery.danger(player) return Danger.read(Body.of(player)) end

-- A trip cannot go on from here, and nothing may wait for its end. The way back
-- is kept for when it is safe again, and it is the first one that counts.
function Recovery.parkTrip(state)
    local trip = state.excursion
    if not trip then return end
    -- Danger on a trip outside: were we followed? Outdoor trips pause, and the survivor shelters or holds.
    if trip.outdoor and state.player then Outdoors.watchDoors(state.player, trip) end
    -- Only once it is back inside its own building after having been out of it (not still indoors on the way out, not
    -- in the next building's doorway): a zombie met in the yard or next door is the way home's business, checked where
    -- it comes in.
    local here = state.player and state.player:getSquare()
    if trip.outdoor and trip.wasOut and here and trip.origin and Places.holds(here, trip.origin) then
        Recovery.followed(state.player, state, Clock.wallMs(), trip)
    end
    -- A trip outside keeps what it knows: that it went out, and what it opened (the way home shuts it again).
    if trip.origin and not trip.egressPlan and not state.parkedTrip then
        state.parkedTrip = {origin=trip.origin, stage="resume-home", outdoor=trip.outdoor, opened=trip.opened, wasOut=trip.wasOut,
            tag=trip.tag, path=trip.path, roaming=trip.roaming}
    end
    state.excursion = nil
end

-- After an outdoor trip (back in, or stopped by danger): whether something followed or is after the
-- survivor. If so outdoor trips pause for a long while; with the player present the survivor shuts itself
-- in a room with a door and warns, away it keeps still and alerts (Core/Safety/Ladder then takes it up its rungs: pause, hide, log off).
function Recovery.followed(player, state, now, trip)
    local found = Outdoors.after(player, now)
    if not found then return false end
    -- Being chased already is the player's to handle (hands off, as for any chase): no room is walked to.
    local chased = Danger.read(Body.of(player)) == "engaged"
    state.shelter = {at = now, present = found.present, reason = found.reason, origin = trip and trip.origin, walked = chased or nil}
    Alerts.raise(player, "followed", chased and ("Something followed the survivor and is after it (" .. found.reason .. "). It needs you.")
        or found.present
        and ("Something followed the survivor back in (" .. found.reason .. "). Shutting itself in a room with a door.")
        or ("Something may have followed the survivor back in (" .. found.reason .. "). Keeping still, out of sight."),
        now, chased or not found.present)
    return true
end

-- Walked off by someone, or on another floor: home is wherever they are now.
function Recovery.unparkTrip(player, state)
    local parked, square = state.parkedTrip, player:getSquare()
    state.parkedTrip = nil
    -- Another floor of the same place is still near: the way back goes by its stairs.
    if parked and square and (parked.outdoor or square:getZ() == parked.origin.z or Places.holds(square, parked.origin)) then state.excursion = parked end
end

-- Sets state.guard: what is wrong, and therefore what is still allowed.
function Recovery.readGuard(player, state)
    local level, reason = Danger.read(Body.of(player))
    state.guard = nil
    -- Zombies or fire, whichever path handles them: optional work waits a while after the last of it.
    if level ~= "clear" then state.dangerSeenAt = Clock.wallMs() end
    if level == "engaged" then return level, reason end
    if state.recovery and player:getVehicle() then
        state.guard = {level="vehicle", reason="the survivor is in a vehicle"}
    elseif level == "wary" then state.guard = {level="wary", reason=reason, window=Outdoors.sightedFromInside(player) or nil}
    -- A glass round's feet bleed by design, and any other bleeding ends the round, which then patches everything (GlassLoop.lua).
    elseif Danger.bleeding(Body.of(player)) and not GlassLoop.round(player) then state.guard = {level="bleeding", reason="the survivor is bleeding"} end
    return state.guard and state.guard.level or "clear", state.guard and state.guard.reason
end

-- ----------------------------------------------------------------- first aid

local function reach(state)
    return not (state.guard and state.guard.level == "vehicle") and (state.collectNearby or Options.searchNearby())
end

-- Borrowed for this wound stays borrowed until the wound is seen to; then it
-- goes back where it came from, the floor included (placed, not dropped).
-- uses: the items the next care still takes; everything else is released.
local function releaseAid(state, uses, list)
    list = list or "aidLoans"
    if state[list] == nil then return end
    local kept = {}
    for _, loan in ipairs(state[list]) do
        if uses and uses[loan.original] then kept[#kept + 1] = loan
        else loan.defer, loan.aidReturn = nil, true end
    end
    state[list] = #kept > 0 and kept or nil
end

-- What the last step was meant to change. A server may refuse it, or answer
-- late; neither is a reason to use up another bandage or to skip dinner.
local function aidSettled(player, state, now)
    local try = state.aidTry
    if not try then return true end
    if FirstAid.done(player, try.step) then
        state.aidTry = nil
        if try.step.kind == "bandage" and state.aidHeld then state.aidHeld[try.step.part] = nil end
        -- The fresh dressing the player asked for is on: asked once, done once.
        -- A dressing first aid took off stays its job until another is on;
        -- the fresh one the player asked for is asked once, done once.
        if try.step.kind == "unbandage" then
            state.aidUncovered = state.aidUncovered or {}
            state.aidUncovered[try.step.part] = true
        elseif try.step.kind == "bandage" then
            if state.aidUncovered then state.aidUncovered[try.step.part] = nil end
            local focus = state.aidFocus
            if focus and focus.choices then focus.choices[try.step.part] = nil end
        end
        return true
    end
    try.endedAt = try.endedAt or now
    if now >= try.endedAt and now - try.endedAt < aidConfirmMs then return false end
    state.aidTry = nil
    local part = try.step.part
    local held = state.aidHeld or {}
    state.aidHeld = held
    local record = held[part] or {count=0}
    held[part] = record
    -- Cut short says nothing about the supplies. Finished without effect does.
    if try.cut then record.at = now + 10000
    else
        record.count = record.count + 1
        record.at = now + math.min(setbackLimitMs, 30000 * 2 ^ (record.count - 1))
        local step = try.step
        local list = step.entries or {step.entry or step.item or step.tool or step.thread}
        for _, entry in ipairs(list) do state.rejected[entry.item:getID()] = now + 60000 end
    end
    FirstAid.forget(player)
    log:event("firstaid.refused", {"step", try.step.kind, "part", FirstAid.partName(part), "count", record.count, "cutShort", try.cut}, player)
    return true
end

-- A borrowed thing whose shelf is out of reach: walk back to it, so the
-- ordinary return can put it there.
local function returnTrip(player, state, now)
    for _, loan in ipairs(state.loans) do
        if loan.aidReturn and not loan.defer and (loan.aidWalks or 0) < 2 then
            local square = loan.floor and loan.floor.square or loan.origin and Supplies.sourceSquare(loan.origin)
            if square and not Find.reach(player, square) then
                if P.bagsHold(state) then return false end
                loan.aidWalks = (loan.aidWalks or 0) + 1
                return P.ownBatch(player, state, "firstaid", "Taking borrowed first aid supplies back.", function()
                    luautils.walkAdj(player, square, true)
                end)
            end
        end
    end
    return false
end

-- Once everything is back where it belongs, back to where first aid began:
-- the spot the survivor was training or resting on.
local function goBack(player, state)
    local origin = state.aidOrigin
    if not origin then return false end
    for _, loan in ipairs(state.loans) do if loan.aidReturn and (loan.aidWalks or 0) < 2 then return false end end
    state.aidOrigin = nil
    local square = getCell():getGridSquare(origin.x, origin.y, origin.z)
    local here = player:getSquare()
    if not square or not here or here == square or state.excursion then return false end
    if P.bagsHold(state) then state.aidOrigin = origin; return false end
    return P.ownBatch(player, state, "firstaid", "Back to where first aid began.", function()
        ISTimedActionQueue.add(ISWalkToTimedAction:new(player, square))
    end)
end

-- Auto All's jobs that look after wounds and dressings themselves.
local medicalJobs = {medicine = true, sterilize = true, clean = true, wring = true}
local coexistBleedMs = 30000

local function coexisting(player, state, step, other)
    local signature = "coexist:" .. other .. ":" .. FirstAid.partName(step.part) .. ":" .. step.kind
    if state.aidWaiting == signature then return end
    state.aidWaiting = signature
    log:event("firstaid.waiting", {"why", other, "part", FirstAid.partName(step.part), "next", step.kind, "chain", step.chain}, player)
end

-- Said once per change: what waits for safety, so the log shows it.
local function waiting(player, state, step, why)
    state.aidNotice = FirstAid.describe(step):gsub("%.$", "") .. " waits until it is safe."
    local signature = why .. ":" .. FirstAid.partName(step.part) .. ":" .. step.chain
    if state.aidWaiting == signature then return end
    state.aidWaiting = signature
    log:event("firstaid.waiting", {"why", why, "part", FirstAid.partName(step.part), "next", step.kind, "chain", step.chain}, player)
end

-- Brings what a job takes into the hands, each borrowed until the job is
-- done (state[list] holds the loans). Lying on the floor: picked up as the
-- game does, which needs no loot window to have listed it. No room, or the
-- game will not move it: held back a while, so something else may serve.
local function takeAll(player, state, now, entries, message, list, interrupt)
    local loans = {}
    for index, entry in ipairs(entries) do loans[index] = P.loanFor(player, state, entry.item) end
    local queued = P.ownBatch(player, state, "firstaid", message, function()
        for index, entry in ipairs(entries) do
            local loan = loans[index]
            if loan then
                loan.defer = true
                state[list] = state[list] or {}
                local known = false
                for _, other in ipairs(state[list]) do if other == loan then known = true end end
                if not known then state[list][#state[list] + 1] = loan end
            end
            local taken
            if entry.entry.world and Capacity.room(player, player:getInventory(), entry.item) then
                -- Several grabs merge into one action: whether each was
                -- taken is read afterwards, from the inventory.
                taken = Fetch.queue(player, entry.entry, interrupt) ~= false
            else taken = Supplies.transfer(player, entry.item, loan, interrupt) end
            if not taken then
                state.rejected[entry.item:getID()] = now + 60000
                if loan then loan.defer = nil end
            end
        end
    end)
    if not queued then
        for _, loan in pairs(loans) do if not loan.held then loan.defer = nil end end
        FirstAid.forget(player)
    end
    return queued
end

-- Walks beside what a job takes; first aid's walk back starts from here.
local function walkFor(player, state, now, step, message, interrupt)
    local from = player:getSquare()
    -- Bags set down for a practice go back on before any walk away from them.
    if P.bagsHold(state) then return false end
    local queued = P.ownBatch(player, state, "firstaid", message, function()
        if not interrupt then luautils.walkAdj(player, step.square, true); return end
        local square = luautils.getCorrectSquareForWall(player, step.square)
        local adjacent = AdjacentFreeTileFinder.Find(square, player)
        if adjacent then
            local walk = ISWalkToTimedAction:new(player, adjacent)
            interrupt()
            ISTimedActionQueue.add(walk)
        end
    end)
    -- Nothing to walk: a wall between, or no free square beside it.
    if not queued then state.rejected[step.entry.item:getID()] = now + 60000; FirstAid.forget(player)
    elseif not state.aidOrigin and not state.excursion and from then state.aidOrigin = {x = from:getX(), y = from:getY(), z = from:getZ()} end
    return queued
end

-- What is left of the care the player asked for, said plainly: done, or
-- which part still needs what, and why it stopped there.
function Recovery.aidOutcome(player, state, focus, missing, now)
    local radius = reach(state) and Options.searchRadius() or 0
    local parts, names, left = player:getBodyDamage():getBodyParts(), {}, {}
    for index = 0, parts:size() - 1 do
        local part = parts:get(index)
        if (not focus.parts or focus.parts[part]) and FirstAid.danger(player, part) > 0 then
            local preview = FirstAid.preview(player, part, radius)
            local held = state.aidHeld and state.aidHeld[part]
            local why = preview.missing[1] and ("needs " .. preview.missing[1])
                or (held and now < held.at and "the game would not do the last step") or nil
            if why then left[#left + 1] = FirstAid.partName(part):lower() .. " " .. why end
        end
        if focus.parts and focus.parts[part] then names[#names + 1] = FirstAid.partName(part) end
    end
    local message
    if missing == "bleeding" then message = "Still bleeding: there is no bandage within reach."
    elseif missing == "calming" then message = "Stopped: the sight of blood is too much right now. Ask again once the panic passes."
    elseif #left > 0 then message = "Done as far as it could: the " .. table.concat(left, "; the ") .. "."
    else message = (#names == 1 and (names[1] .. " seen to.")) or "Wounds seen to." end
    return {message = message, at = now, parts = #names > 0 and table.concat(names, ",") or "all", left = #left}
end

function Recovery.firstAid(player, state, now, interrupt)
    -- Dressing work nobody carries on (Autopilot switched off, Auto All in
    -- charge, or no calm moment for a while): its borrowed things go home.
    if state.dressBusy and (not state.recovery or Recovery.otherAutomation(player) or (not state.dressTry and (not state.dressSeen
            or now < state.dressSeen or now - state.dressSeen > 15000))) then
        state.dressBusy = nil
        releaseAid(state, nil, "dressLoans")
    end
    -- What the player asked for (Controller.treat) needs no setting and no
    -- waiting for a quiet moment: it is the reason for being here.
    local focus = state.aidFocus
    local treat = state.mode == "treat"
    -- A wound left bare is first aid's until it is covered (by anyone) or no longer needs it.
    if state.aidUncovered then
        for part in pairs(state.aidUncovered) do
            if part:bandaged() or not FirstAid.dressable(part) then state.aidUncovered[part] = nil end
        end
    end
    local asked = focus ~= nil or treat
    if not Options.firstAid() and not asked then releaseAid(state); releaseAid(state, nil, "dressLoans"); return false end
    if state.excursion and state.excursion.stage == "outbound" then return false end
    if state.aidNext and now < state.aidNext and state.aidNext - now <= 60000 then return false end
    if not player:getBodyDamage().getBodyParts then return false end
    if not aidSettled(player, state, now) then return false end
    state.aidNext = now + 1000
    local guarded = state.guard and state.guard.level ~= "bleeding"
    local other = Recovery.otherAutomation(player)
    local medical = other and medicalJobs[other:match("%(([%w_]+)%)")]
    local step, missing = FirstAid.plan(player, {radius = reach(state) and Options.searchRadius() or 0,
        rejected = state.rejected, now = now, hurry = guarded or medical, only = focus and focus.parts,
        onlyBleeding = interrupt ~= nil or treat and not focus, keep = state.aidUncovered,
        choice = function(part) return focus and focus.choices and focus.choices[part] end,
        blocked = function(part)
            -- A glass round's feet are the round's until its way out asks for all of this (GlassLoop.lua).
            if GlassLoop.holds(player, part) then return true end
            if state.aidUncovered and state.aidUncovered[part] then return false end
            local held = state.aidHeld and state.aidHeld[part]
            return held ~= nil and now < held.at and held.at - now <= setbackLimitMs
        end})
    if interrupt and not (step and step.urgent) then return false end
    releaseAid(state, step and step.uses)
    state.aidIdle = step == nil or nil
    if not step then
        if focus then
            state.aidFocus = nil
            state.aidFinished = Recovery.aidOutcome(player, state, focus, missing, now)
            log:event("firstaid.asked.done", {"parts", state.aidFinished.parts, "left", state.aidFinished.left, "missing", missing}, player)
        end
        state.aidBleedSince = nil
        state.aidNotice = missing == "bleeding" and "Bleeding, and there is no bandage within reach."
            or missing == "calming" and "Wounds wait until the panic passes: the sight of blood." or nil
        if missing then state.aidNext = now + aidRetryMs end
        state.aidWaiting = nil
        if state.guard or not (asked or Recovery.permit(player, state, "topUp", now)) then return false end
        -- Nothing to treat now, or nothing to treat it with: borrowed things still go home.
        if missing then return returnTrip(player, state, now) end
        -- A dressing job under way walks back by itself once it is done.
        return returnTrip(player, state, now) or (not state.dressBusy and goBack(player, state))
    end
    state.aidNotice = nil
    -- Auto All in charge: its Auto Medicine, Sterilize and Clean do this very
    -- work, so nothing is started or slipped in between, except a dressing on
    -- a wound that has bled undressed too long. Its other jobs leave room for
    -- care of a bleeding wound only.
    if other then
        if medical then
            local since = state.aidBleedSince
            if step.urgent and not since then state.aidBleedSince = now; since = now end
            if not (step.urgent and step.chain == "bandage" and now >= since and now - since >= coexistBleedMs) then
                coexisting(player, state, step, other)
                return false
            end
        elseif not step.urgent then
            coexisting(player, state, step, other)
            return false
        end
    end
    if not step.urgent then state.aidBleedSince = nil end
    -- Care for a bleeding wound goes on while someone is at the controls or
    -- something else is due; the rest waits until nobody needs the hands and
    -- no thirst or hunger is critical. Low health is no reason to wait:
    -- treating the wounds is how it comes back.
    if not step.urgent and not asked and (Needs.critical(player, "water") or Needs.critical(player, "food")
            or not Recovery.permit(player, state, "topUp", now)) then return false end
    -- With danger near only a dressing on a bleeding wound, where it stands.
    if guarded and not (step.urgent and (step.kind == "bandage" or step.kind == "take" and step.chain == "bandage")) then
        waiting(player, state, step, state.guard.reason or state.guard.level)
        return false
    end
    -- What the dressing leaves for later, said once while danger is near.
    if guarded and step.waits then waiting(player, state, {part = step.part, kind = step.waits:match("^[^>]+"), chain = step.waits}, state.guard.reason or state.guard.level)
    else state.aidWaiting = nil end
    state.aidTry, state.aidIdle = {step=step}, nil
    local message = FirstAid.describe(step)
    local queued
    if step.kind == "take" then
        queued = takeAll(player, state, now, step.entries, message, "aidLoans", interrupt)
        if not queued then state.aidNext = now + aidRetryMs end
    elseif step.kind == "walk" then
        queued = walkFor(player, state, now, step, message, interrupt)
        if not queued then state.aidNext = now + aidRetryMs end
    else
        queued = P.ownBatch(player, state, "firstaid", message, function()
            local action = FirstAid.action(player, step)
            if action and (not interrupt or action:isValid()) then
                if interrupt then interrupt() end
                ISTimedActionQueue.add(action)
            end
        end)
    end
    local item = step.item or step.tool or step.thread or step.plank or step.alcohol or step.rag or step.herb
    log:event("firstaid", {"step", step.kind, "part", FirstAid.partName(step.part), "chain", step.chain, "item", item and Describe.item(item.item), "urgent", step.urgent, "queued", queued}, player)
    if queued then return true end
    state.aidTry = nil
    state.pending = nil
    return false
end

-- ---------------------------------------------------------------- dressings

-- Between wounds, in a calm moment: a dirty dressing washed in clean water, a
-- clean one sterilized with alcohol, with the game's own crafts. A step is
-- done once the dressing it started from has turned into something else.
local function dressDone(player, try)
    local inventory = player:getInventory()
    if try.kind == "walk" then return Find.reach(player, try.square) end
    if try.kind == "take" then
        for _, entry in ipairs(try.entries) do
            local item = inventory:getItemById(entry.item:getID())
            if not item or item:getContainer() ~= inventory then return false end
        end
        return true
    end
    return not inventory:getItemById(try.id)
end

local function dressSettled(player, state, now)
    local try = state.dressTry
    if not try then return true end
    if dressDone(player, try) then state.dressTry = nil; return true end
    try.endedAt = try.endedAt or now
    if now >= try.endedAt and now - try.endedAt < aidConfirmMs then return false end
    state.dressTry = nil
    -- A walk or fetch that changed nothing: what it was for is passed over a while.
    if try.kind == "walk" or try.kind == "take" then
        for _, entry in ipairs(try.entries or {try.entry}) do state.rejected[entry.item:getID()] = now + 60000 end
        FirstAid.forget(player)
        log:event("dressing.refused", {"step", try.kind, "cutShort", try.cut}, player)
        return true
    end
    -- Stopped (darkness, the player): tried again later, and not for ever.
    state.dressCuts = try.cut and (state.dressCuts or 0) + 1 or 0
    if not try.cut or state.dressCuts >= 3 then state.rejected[try.id] = now + 600000; state.dressCuts = 0
    else state.dressNext = now + 30000 end
    log:event("dressing.refused", {"step", try.kind, "cutShort", try.cut}, player)
    return true
end

function Recovery.dressings(player, state, now)
    if not state.recovery or not Options.firstAid() then state.dressBusy = nil; releaseAid(state, nil, "dressLoans"); return false end
    -- Auto All in charge: its own Sterilize and Clean may be at it.
    if Recovery.otherAutomation(player) then return false end
    if state.guard or state.excursion or not player:getBodyDamage().getBodyParts then return false end
    -- Never in the middle of a wound: only while first aid has nothing under way.
    if not state.aidIdle or state.aidTry then return false end
    state.dressSeen = now
    if state.dressNext and now < state.dressNext and state.dressNext - now <= 600000 then return false end
    if not dressSettled(player, state, now) then return false end
    state.dressNext = now + 2000
    local job = Dressings.plan(player, function(radius) return FirstAid.picker(player, radius, state.rejected, now) end,
        reach(state) and Options.searchRadius() or 0)
    state.dressBusy = job ~= nil or nil
    if not job then
        releaseAid(state, nil, "dressLoans")
        state.dressNext = now + 30000
        return false
    end
    -- Boiling is a kitchen plan of its own: started here, run by the kitchen.
    if job.kind == "boil" then
        state.dressBusy = nil
        if not Kitchen.ledger(player) and Boil.start(player, state, now, job.count, job.pots) then return true end
        state.dressNext = now + 60000
        return false
    end
    -- What the game would craft with from what is carried decides first: a
    -- carried vessel it would use is used, and water someone may need to
    -- drink is never washed with. Only when nothing carried serves is the
    -- planned one fetched, and then it is the one the game takes.
    local logic, why = Dressings.logic(player, job.recipe, job.anchor.item)
    if why == "last-drink" then
        state.dressNext, state.dressBusy = now + 600000, nil
        releaseAid(state, nil, "dressLoans")
        log:event("dressing.waiting", {"why", why}, player)
        return false
    end
    local uses, far, near = {}, nil, {}
    for _, entry in ipairs(logic and {} or job.uses) do
        uses[entry.item] = true
        -- In a bag: into the hands with a loan, so it goes back to its bag.
        if not entry.carried then
            if entry.reach then near[#near + 1] = entry elseif not far then far = entry end
        end
    end
    releaseAid(state, uses, "dressLoans")
    local queued, message
    if #near > 0 then
        message = "Getting " .. Name.of(near[1].item, "item") .. " for the dressings."
        queued = takeAll(player, state, now, near, message, "dressLoans")
        if queued then state.dressTry = {kind = "take", entries = near} end
    elseif far then
        message = "Going for " .. Name.of(far.item, "item") .. " for the dressings."
        queued = walkFor(player, state, now, {square = far.square, entry = far}, message)
        if queued then state.dressTry = {kind = "walk", square = far.square, entry = far} end
    else
        if not logic then
            state.rejected[job.anchor.item:getID()] = now + 600000
            log:event("dressing.cannot", {"step", job.kind, "item", Describe.item(job.anchor.item)}, player)
            return false
        end
        message = job.kind == "wash" and ("Washing " .. Name.of(job.anchor.item, "item") .. ".")
            or ("Sterilizing " .. Name.of(job.anchor.item, "item") .. ".")
        state.dressTry = {id = job.anchor.item:getID(), kind = job.kind}
        queued = P.ownBatch(player, state, "firstaid", message, function() Dressings.craft(player, logic) end)
        if not queued then state.dressTry = nil end
    end
    log:event("dressing", {"step", job.kind, "item", Describe.item(job.anchor.item), "with", Describe.item(job.uses[1].item), "queued", queued}, player)
    if queued then return true end
    state.pending = nil
    state.dressNext = now + 30000
    return false
end

-- --------------------------------------------------------------- last resort

-- Dying of thirst is certain; water that makes you ill is not. Only when the
-- last moodle has stood for a while and nothing clean is left.
function Recovery.prepareCare(player, state, now)
    local critical = Needs.critical(player, "water")
    if not critical then state.parchedAt = nil
    elseif not state.parchedAt or now < state.parchedAt then state.parchedAt = now end
    local allow = false
    if critical and now - state.parchedAt >= lastResortMs and Options.lastResort() then
        if state.lastResortAt and now >= state.lastResortAt and now - state.lastResortAt < 10000 then
            allow = state.lastResort == true
        else
            -- Ask with clean water only: anything clean that is left comes first.
            state.lastResortAt = now
            Fluids.allowTainted, state.travelScan = false, nil
            allow = not P.available(player, state, "water")
        end
    end
    if allow ~= (state.lastResort == true) then
        state.lastResort, state.travelScan, state.polls = allow or nil, nil, nil
        log:headline("last-resort", {"taintedWater", allow}, player)
    end
    Fluids.allowTainted = allow == true
end

-- The permission belongs to this survivor; the fluid checks are shared.
function Recovery.allowTainted(state)
    Fluids.allowTainted = state.active == true and state.lastResort == true and Needs.critical(state.player, "water")
end

function Recovery.moodDue(player, need)
    return (not need or need == "boredom") and P.stat(player, "BOREDOM") >= P.policy.readAt
        or (not need or need == "unhappiness") and P.stat(player, "UNHAPPINESS") >= 20
end

-- Serious enough to interrupt other work while away: the second moodle of boredom (above
-- 50) or of unhappiness (above 45), as the game grades them (MoodleStat, Moodle.update).
-- Below that, mood care waits for a free queue (moodDue), so a mod's job or the player's
-- queued work is not cut short for a little boredom.
function Recovery.moodSevere(player, need)
    return (not need or need == "boredom") and P.stat(player, "BOREDOM") > 50
        or (not need or need == "unhappiness") and P.stat(player, "UNHAPPINESS") > 45
end

function Recovery.awayMoodCare(player, now)
    return Options.takeOver and Options.takeOver() and Recovery.away(player) and Recovery.moodSevere(player)
end

-- Lifestyle is gone or still loading: nothing here works without it.
function Recovery.unready(player, state, reason, now)
    state.unreadyAt = state.unreadyAt or now
    if now - state.unreadyAt >= 60000 then Alerts.raise(player, "unready", reason, now, Recovery.away(player)) end
end

function Recovery.errorAlert(player, now, count)
    if count >= 3 then Alerts.raise(player, "error", "Second Nature hit an error and keeps retrying. Copy report in the Log tab helps fix it.", now, true) end
end

function Recovery.ready(player, state)
    if state.unreadyAt then state.unreadyAt = nil; Alerts.clear(player, "unready") end
end

-- ------------------------------------------------------------------- sleep

-- A bite and a sip before eight hours without either.
local function topUpBeforeBed(player, state)
    local full = player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN) >= 3
    for _, kind in ipairs(waterFirst) do
        local value = P.stat(player, kind == "water" and "THIRST" or "HUNGER")
        if value >= bedtimeTopUp and (kind == "water" or not full)
                and P.supply(player, state, kind, kind == "water" and full, nil, nil, true, true) then return true end
    end
    return false
end

-- Returns true when something was started instead of lying down right here.
function Recovery.beforeSleep(player, state, now)
    if not state.recovery then return false end
    -- Nobody goes to bed with the stove on.
    if Kitchen.ledger(player) then
        if Kitchen.duty(player, state, now, true) then return true end
        if Kitchen.lit(player) then
            P.setPhase(state, "recovery-idle", "Not going to sleep: the stove is still on.")
            return true
        end
    end
    if topUpBeforeBed(player, state) then return true end
    state.bedTry = nil
    if state.lowHealth or state.excursion or not Options.useBeds() or not Options.searchNearby() or P.bagsHold(state) then return false end
    if state.bedsAt and now < state.bedsAt and state.bedsAt - now <= bedRetryMs then return false end
    local bed = Beds.find(player, Options.searchRadius(), state.bedsRejected, now)
    if not bed then return false end
    state.bedTry = {key=Beds.key(bed)}
    log:event("bed", {"bed", Describe.object(bed), "quality", ISWorldObjectContextMenu.getBedQuality(player, bed)}, player)
    state.excursion = {origin=P.rememberOrigin(player, player:getSquare()), stage="bed", kind="sleep"}
    local queued = P.ownBatch(player, state, "bed", "Going to bed.", function()
        P.prepareWalk(state)
        if player:isSitOnGround() then
            state.bedTry = nil -- stand first; the next look finds the bed again
            ISTimedActionQueue.add(ISWaitWhileGettingUp:new(player))
            return
        end
        ISWorldObjectContextMenu.onConfirmSleep(nil, {internal="YES"}, player:getPlayerNum(), bed)
        -- The game lies the survivor down by clearing the queue on arrival. Work
        -- that joined it on the way is somebody's; then there is no lying down.
        for _, action in ipairs(P.queueFor(player)) do
            local arrive = action.onCompleteFunc
            if arrive then
                action.onCompleteFunc = function(...)
                    if #P.queueFor(player) == 0 and state.active and state.excursion and state.excursion.stage == "bed" then return arrive(...) end
                end
            end
        end
    end)
    if player:isAsleep() then
        state.bedTry.slept = true
        P.setPhase(state, "sleeping", "Sleeping in bed. Continues after waking.")
        return true
    end
    if queued then
        if not state.bedTry then state.excursion = nil end
        return true
    end
    state.excursion, state.pending = nil, nil
    Recovery.bedFailed(player, state, now)
    return false
end

function Recovery.bedFailed(player, state, now)
    local try = state.bedTry
    state.bedTry = nil
    if not try or try.slept then return end
    state.bedsRejected = state.bedsRejected or {}
    state.bedsRejected[try.key] = now + bedRetryMs
    state.bedFails = (state.bedFails or 0) + 1
    if state.bedFails % 2 == 0 then state.bedsAt = now + bedRetryMs end -- the floor, for a while
    log:event("bed.unusable", {"bed", try.key, "failed", state.bedFails}, player)
end

-- ------------------------------------------------------------------- water

-- Worn, or hanging on a belt or other attachment point.
local function wornOrAttached(item)
    if item.isWorn and item:isWorn() then return true end
    local slot = item.getAttachedSlot and item:getAttachedSlot()
    return type(slot) == "number" and slot >= 0
end

-- An empty container meant for carrying drinking water: a bottle, canteen,
-- flask, thermos, water bag or hydration pack by name, or one the game files
-- as water that is worn or on a belt (another mod's water pouch). The game
-- files cups and glasses as water too, so loose or held ones are left empty,
-- like pots and sprayers.
local waterWords = {"bottle", "canteen", "flask", "thermos", "hydration", "waterbag", "waterskin"}
function Recovery.forWater(item)
    local name = string.lower(item:getFullType())
    for _, word in ipairs(waterWords) do
        if name:find(word, 1, true) then return true end
    end
    local category = item.getDisplayCategory and item:getDisplayCategory()
    return (category == "Water" or category == "WaterContainer") and wornOrAttached(item)
end

local function waterVessel(player, state, item)
    local fluid = Fluids.container(item)
    if not fluid or item:isSealed() or (Grid.favorite(item) and fluid:isEmpty()) then return nil end
    if not Fluids.drinkable(item, fluid) or fluid:isInputLocked() then return nil end
    state.vessels = state.vessels or {}
    if fluid:isEmpty() then
        if not state.vessels[item:getID()] and not Recovery.forWater(item) then return nil end
        return Fluids.emptyVessel(item) and fluid or nil
    end
    if not fluid:isPureFluid(Fluid.Water) or not Fluids.safe(fluid) then return nil end
    if Recovery.forWater(item) then state.vessels[item:getID()] = true end
    return fluid
end

-- The game sips from bottles in the main inventory by itself, which holds what
-- is worn (a western canteen, a water bag, a hydration pack) and what hangs on
-- a belt as well as what is carried; not what is inside a bag. A full one keeps
-- a survivor alive when no path works and nothing else may be done.
-- The vessel with the most room worth filling (a tenth of it or more) that
-- `fits(item, room)` allows, the room in it, and the water carried in all.
-- Water in a pot or sprayer counts as carried (the game drinks it too) but
-- only a vessel meant for water is ever filled.
function Recovery.bottle(player, state, fits)
    local items = player:getInventory():getItems()
    local best, free, carried = nil, 0, 0
    for index = 0, items:size() - 1 do
        local item = items:get(index)
        local fluid = waterVessel(player, state, item)
        if fluid then
            carried = carried + fluid:getAmount()
            local room = fluid:getCapacity() - fluid:getAmount()
            if (fluid:isEmpty() or Recovery.forWater(item)) and room > fluid:getCapacity() * 0.1 and room > free
                    and (not fits or fits(item, room)) then
                best, free = item, room
            end
        end
    end
    return best, free, carried
end

-- Whether filling adds no more weight than the survivor can take. What is worn
-- or equipped uses the configured EquippedOrWornEncumbranceMultiplier, or 1
-- if it is missing or not positive; what hangs on a belt uses a factor of 0.7.
local function light(player, kilograms, item)
    local inventory = player:getInventory()
    local limit = Capacity.maxWeight(player)
    if limit <= 0 then return true end
    if item and ((item.isWorn and item:isWorn()) or (item.isEquipped and item:isEquipped())) then
        local factor = ZomboidGlobals and tonumber(ZomboidGlobals.EquippedOrWornEncumbranceMultiplier)
        kilograms = kilograms * (factor and factor > 0 and factor or 1)
    elseif item and wornOrAttached(item) then
        kilograms = kilograms * 0.7
    end
    return Capacity.used(inventory) + kilograms <= limit
end

local function fitsFor(player) return function(item, room) return light(player, room, item) end end

-- The carried vessel with the most room the survivor can carry filled.
function Recovery.idleBottle(player, state) return Recovery.bottle(player, state, fitsFor(player)) end

function Recovery.refill(player, state, now, object)
    if not state.recovery or not Options.refill() or Fluids.allowTainted then return false end
    if state.refillNext and now < state.refillNext and state.refillNext - now <= refillRetryMs then return false end
    local item, room = Recovery.bottle(player, state, fitsFor(player))
    if not item then state.refillNext = now + refillRetryMs; return false end
    local source = WaterSources.choose(player, state.rejected, object)
    if not source then state.refillNext = now + 15000; return false end
    local queued = P.ownBatch(player, state, "refilling", "Filling " .. Name.of(item, "item") .. ".", function()
        local action = ISTakeWaterAction:new(player, item, source.object, false)
        if not action:isValid() then return end
        -- A shared barrel may have changed by the time the bottle is under it.
        IntakeGuard.bind(action, function(self)
            local live = self.waterObject == source.object and WaterSources.inspect(player, source.object, source.part)
            return live and live.directDrink and not Fluids.allowTainted and waterVessel(player, state, item) ~= nil
        end, "transferFluid")
        if player:isSitOnGround() then ISTimedActionQueue.add(ISWaitWhileGettingUp:new(player)) end
        ISTimedActionQueue.add(action)
    end)
    log:event("refill", {"item", Describe.item(item), "liters", room, "from", Describe.object(source.object), "queued", queued}, player)
    state.refillNext = now + (queued and 5000 or refillRetryMs)
    if not queued then state.pending = nil end
    return queued
end

-- ------------------------------------------------------------------ setbacks

-- An internal failure used to end the job. For someone who left the survivor in
-- Recovery's hands overnight that is the same as giving up on them.
function Recovery.setback(player, state, reason, cause)
    local now = Clock.wallMs()
    local record = state.setbacks
    if not record or now < record.at or now - record.at > setbackForgetMs then record = {count=0} end
    record.count, record.at, record.reason = record.count + 1, now, reason
    state.setbacks = record
    local limit = (Needs.critical(player, "water") or Needs.critical(player, "food")) and 60000 or setbackLimitMs
    state.tripsAt = now + math.min(limit, setbackMs * 2 ^ math.min(record.count - 1, 10))
    log:headline("recovery.setback", {"reason", reason, "cause", cause, "count", record.count, "noTripsForS", math.floor((state.tripsAt - now) / 1000), "phase", state.phase, "trip", state.excursion and state.excursion.stage}, player)
    state.excursion, state.travelScan, state.failures = nil, nil, 0
    state.stalledSkill, state.unknownPauses, state.lostWithoutAction, state.unconfirmedSince = nil, nil, nil, nil
    P.pause(player, state, (reason or "Something went wrong.") .. " Autopilot stays on and tries again.", "setback")
end

function Recovery.notePath(state, target, failed)
    local player = state.player
    local square = player and player:getSquare()
    if not square then return end
    local here = Grid.key(square)
    local record = state.pathFails
    if not failed or not record or record.here ~= here then
        record = {here=here, keys={}, count=0}
        state.pathFails = record
        if state.boxedIn then log:event("boxed-in.over", {"at", here}, player) end
        state.boxedIn = nil
        if not failed then return end
    end
    local key = target and target.key or "?"
    if not record.keys[key] then record.keys[key], record.count = true, record.count + 1 end
    if record.count >= boxedAfter and not state.boxedIn then
        state.boxedIn, state.outlookRead = true, nil
        log:headline("boxed-in", {"at", here, "failedTargets", record.count}, player)
    end
end

-- -------------------------------------------------------------------- watch

-- Runs whether or not Recovery may act, so that a survivor in trouble is never
-- in trouble quietly.
function Recovery.watch(player, state, now)
    if state.sampleAt and now >= state.sampleAt and now - state.sampleAt < sampleMs then
        -- sampled recently
    else
        state.sampleAt = now
        Outlook.sample(player, now)
    end
    if state.watchAt and now >= state.watchAt and now - state.watchAt < watchMs then return end
    state.watchAt = now
    local away = Recovery.away(player)
    if away ~= (state.wasAway == true) then
        state.wasAway = away or nil
        log:event("presence", {"away", away, "aloneS", math.floor(Presence.aloneMs(Body.of(player)) / 1000), "pinned", Presence.pinned(Body.of(player))}, player)
        if away then state.farewell = true end
    end
    if player:isAsleep() then return end
    Interject.settle(player, state, P.queueFor(player), now)
    local function report(id, problem, text)
        if problem then Alerts.raise(player, id, text, now, away or problem == "dying") else Alerts.clear(player, id) end
    end
    local level = Danger.read(Body.of(player))
    report("danger", away and level == "engaged", "Zombies have found the survivor.")
    -- Hands off: say what state the practice left the gun in.
    local gunText = level == "engaged" and P.planNotice and P.planNotice(player, state) or nil
    report("gun", gunText ~= nil, gunText)
    report("bleeding", Danger.bleeding(Body.of(player)) and state.aidNotice ~= nil, "Bleeding, and there is no bandage within reach.")
    state.needSince = state.needSince or {}
    for _, kind in ipairs(waterFirst) do
        local need = Needs.level(player, kind)
        local since = need >= 3 and (state.needSince[kind] or now) or nil
        state.needSince[kind] = since
        -- On the way to it, or already at it.
        local trip = state.excursion
        local busy = trip and trip.kind == kind and state.pending ~= nil or state.supplyKind == kind and state.pending ~= nil
        local short,waiting
        if since and not busy then
            local available
            available,waiting=P.available(player,state,kind)
            short=not available
        end
        -- There is something, and still nothing has happened for a while: a
        -- mask, a menu, a queue that never ends. Say so all the same.
        local stalled = since and now >= since and now - since >= stalledMs
        report(kind, (short or stalled) and (need >= 4 and "dying" or "short") or nil,
            kind == "water" and (short and waiting and "Very thirsty. A recent drink stopped; waiting briefly to retry."
                or short and "Very thirsty, and nothing safe to drink is within reach." or "Very thirsty, and not getting to drink.")
            or (short and "Very hungry, and there is nothing to eat within reach." or "Very hungry, and not getting to eat."))
    end
    local errors = state.errors
    if errors and now - errors.at > 120000 then state.errors = nil; Alerts.clear(player, "error") end
    if state.pathFails and not player:isPlayerMoving() then
        local square = player:getSquare()
        if square and state.pathFails.here ~= Grid.key(square) then
            Recovery.notePath(state, nil, false)
        end
    end
    report("boxed", state.boxedIn, "Cannot walk to any supply from here: closed doors, or a stuck spot.")
    local setbacks = state.setbacks
    report("setback", setbacks and setbacks.count >= 3 and now - setbacks.at < setbackForgetMs, setbacks and setbacks.reason or "")
    if not away then state.farewell = nil end
    if state.farewell or not state.outlookAt or now < state.outlookAt or now - state.outlookAt >= outlookMs then
        state.outlookAt = now
        local outlook = Recovery.outlook(player, state, now, true)
        local names = {}
        for _, issue in ipairs(outlook.issues) do names[#names + 1] = issue.id .. ":" .. issue.severity end
        log:event("outlook", {"foodH", outlook.foodHours, "waterH", outlook.waterHours, "endlessWater", outlook.endlessWater, "carriedFoodH", outlook.carriedFoodHours, "carriedWaterH", outlook.carriedWaterHours, "issues", table.concat(names, " "), "away", away}, player)
        -- The moment someone leaves is the last one at which telling them helps.
        local worst = outlook.issues[1]
        if not (worst and worst.severity >= 3) then Alerts.clear(player, "farewell")
        elseif state.farewell then Alerts.raise(player, "farewell", "Before you go: " .. worst.text, now, true) end
        state.farewell = nil
    end
    if not away then Alerts.clear(player, "farewell") end
end

-- True when the safety ladder took this update (the survivor is leaving the game).
function Recovery.observe(player, state, now)
    Presence.sample(Body.of(player))
    Recovery.watch(player, state, now)
    return require("SecondNature/Autopilot/Shelter").tick(player, state, now)
end

-- A shelter taken after something followed the survivor in is held until the danger has passed (Shelter.holdOver).
function Recovery.shelterOver(shelter, player, now) return require("SecondNature/Autopilot/Shelter").holdOver(shelter, player, now) end

function Recovery.between(player, state, queue, now, minLevel)
    return Interject.consider(player, state, queue, now, minLevel)
end

function Recovery.outlook(player, state, now, force)
    if not force and state.outlookRead and now >= state.outlookRead.at and now - state.outlookRead.at < 10000 then return state.outlookRead.value end
    local value = Outlook.read(player, Preferences.range(player), state)
    state.outlookRead = {at=now, value=value}
    return value
end

-- ------------------------------------------------------------------- advance

-- Zombies in view, bleeding, or sitting in a car: no walking, no practice, no
-- sleep. Eating, drinking, bandaging and a painkiller from where you are.
function Recovery.guarded(player, state, now)
    local guard = state.guard
    P.sampleIdle(state, now)
    if not (guard.window and state.excursion and not state.excursion.outdoor) then Recovery.parkTrip(state) end
    -- A round out in the roaming area is over: once it is safe, the survivor comes back to the origin first (Roam.home).
    if state.plan then state.plan.out = nil end
    if Recovery.firstAid(player, state, now) then return end
    if Kitchen.urgent(player) and Kitchen.duty(player, state, now, false) then return end
    -- A zombie in view with a gun mid-practice: the original magazine goes back in, quietly, first.
    if guard.level == "wary" and not state.pending and P.planGuard(player, state, now) then return end
    if state.guardAt and now >= state.guardAt and now - state.guardAt < guardMs then return end
    state.guardAt = now
    Recovery.prepareCare(player, state, now)
    local full = player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN) >= 3
    state.carriedOnly = guard.level == "vehicle" or nil
    local acted = false
    for _, kind in ipairs(Needs.critical(player, "food") and not Needs.critical(player, "water") and foodFirst or waterFirst) do
        if not acted and (Needs.due(player, kind) or Needs.critical(player, kind)) and (kind == "water" or not full) then
            local here = (not Needs.critical(player, kind) or guard.level == "vehicle") and not guard.window
            -- (confirmed stock only, unless the guard is only a zombie seen from a window: then unopened containers are looked into too)
            acted = P.supply(player, state, kind, kind == "water" and full, nil, nil, not guard.window, here) and true or false
        end
    end
    if not acted and guard.level ~= "vehicle" and P.painReady(player, state, now) then
        acted = P.supply(player, state, "pain", false, nil, nil, true, true) and true or false
    end
    state.carriedOnly = nil
    if acted or not state.active then return end
    P.setPhase(state, "recovery-paused", guard.level == "bleeding" and (state.aidNotice or "Bleeding. Looking for a bandage.")
        or guard.level == "vehicle" and "In a vehicle. Only what you carry is used."
        or ("Keeping still: " .. guard.reason .. ". Only care that needs no walking."), "recovery-danger")
end

function Recovery.advance(player, state, now)
    local policy = P.policy
    local endurance = P.endurance(player)
    P.sampleIdle(state, now)
    -- A cooked or burning dish comes before anything else; watching it does not.
    if Kitchen.urgent(player) and Kitchen.duty(player, state, now, true) then return end
    -- A glass round under way goes on before any optional care (a practice for the pain it causes, a book, a walk for supplies)
    -- can keep the survivor standing on the glass; a critical thirst or hunger ends the round first (GlassLoop.lua).
    if GlassLoop.round(player) and P.plan(player, state, now) then return end
    -- While something cooks, care uses what is carried or within reach: no trips away from the stove.
    -- Cooking comes before eating raw what could be cooked.
    if Kitchen.prefer(player, state, now) or not state.active then return end
    -- A hot drink before plain water, while only mildly thirsty.
    if Kitchen.drink(player, state, now) or not state.active then return end
    local cooking = Kitchen.lit(player)
    if cooking then state.carriedOnly = true end
    local cared = P.care(player, state)
    if cooking then state.carriedOnly = nil end
    if cared or not state.active then return end
    if Kitchen.meal(player, state, now) or not state.active then return end
    -- Another automation owns the survivor (Auto All's exercise, for one): only
    -- what cannot wait from here on. Optional work would hold the queue it waits on.
    local other = Recovery.otherAutomation(player)
    if other then
        if state.coexisting ~= other then log:event("coexist", {"owner", other}, player); state.coexisting = other end
        -- Short and needed: the toilet, leftovers kept cold, frozen food thawed, pain, sleep.
        if P.lifestyleCare(player, state, P.lifestyleReady(player, state, now), now) then return end
        if Kitchen.store(player, state, now) or not state.active then return end
        if Kitchen.thaw(player, state, now) or not state.active then return end
        if P.painAvailable(player, state, now) and P.supply(player, state, "pain") then return end
        if Recovery.awayMoodCare(player, now) then
            if P.stat(player, "BOREDOM") >= policy.readAt and P.supply(player, state, "literature", false, nil, nil, true) then return end
            local med, yoga = P.levels(player)
            if P.practiceCare(player, state, now, P.meditationGate(player), P.yogaAdmission(player), med, yoga) then return end
        end
        if P.waitForSleep(player, state) then return end
        P.setPhase(state, "recovery-idle", other .. " is running. Autopilot steps in only for urgent needs.")
        return
    end
    if state.coexisting then log:event("coexist", {"owner", "none"}, player); state.coexisting = nil end
    if Kitchen.store(player, state, now) or not state.active then return end
    if Kitchen.reclaim(player, state, now) or not state.active then return end
    if Kitchen.thaw(player, state, now) or not state.active then return end
    local away = Recovery.away(player)
    local calm = Recovery.permit(player, state, "posture", now)
    if P.lifestyleCare(player, state, P.lifestyleReady(player, state, now), now) then return end
    local pain = P.painAvailable(player, state, now)
    if pain and P.supply(player, state, "pain") then return end
    -- The diet goal's calories: cook for them first (a dish already made is eaten before), then eat.
    if Recovery.permit(player, state, "topUp", now) and Kitchen.prefer(player, state, now, true) then return end
    if Recovery.permit(player, state, "topUp", now) and P.earlySupply(player, state, true) then return end
    if Recovery.permit(player, state, "topUp", now) and Recovery.dressings(player, state, now) then return end
    local boredom = P.stat(player, "BOREDOM")
    local wantsReading = calm and boredom >= policy.readAt
    if wantsReading and P.supply(player, state, "literature", false, nil, nil, true, true) then return end
    if state.recoveryStockWaiting then
        if not P.waitForSleep(player, state) then
            P.setPhase(state, "recovery-idle", "Will collect a known supply if you stay idle.")
        end
        return
    end
    if calm then
        local med, yoga = P.levels(player)
        if P.resumeTier(player, state, now, med, yoga) then return end
        if P.practiceCare(player, state, now, P.meditationGate(player), P.yogaAdmission(player), med, yoga, nil, nil, pain) or not state.active then return end
    end
    if P.waitForSleep(player, state) then return end
    if away then
        if P.earlySupply(player, state, false) then return end
        if wantsReading and P.supply(player, state, "literature", false, nil, nil, true) then return end
    end
    if Recovery.permit(player, state, "explore", now) and P.lookInside(player, state, boredom) then return end
    if calm and Recovery.refill(player, state, now) then return end
    if away and Recovery.fetchWater(player, state, now) then return end
    -- Idle training that is under way gives the time to what idle time does ahead of it (Mindfulness, books, stocking up).
    local running = state.plan
    if running and running.explicit == false and not running.current and not running.course and not running.ending
            and Idle.advance(player, state, now, "train") then return end
    if not state.active then return end
    -- What the player chose to train (Reloading, for one): after every care step above, so it can never take their place.
    if (state.plan or Receipt.owed(player)) and not (state.plan and require("SecondNature/Autopilot/Shelter").afterDanger(state, now)) and P.plan(player, state, now) then return end
    -- Practice walks to the cupboards: the same permission as any other look around.
    -- The Cooking job the player started goes at once, whether or not scouting is on or the player is at the controls;
    -- everything above it (care) has already had its turn.
    local asked = state.cooking and not state.guard
    if (asked or Options.searchNearby() and Recovery.permit(player, state, "explore", now))
            and Kitchen.practice(player, state, now, state.cooking) then return end
    -- Every need met and nobody at the controls for a while: something useful.
    if Idle.advance(player, state, now) or not state.active then return end
    if not (calm and P.restNaturally(player, state, endurance)) then
        local strict = state.recoveryTier
        P.setPhase(state, "recovery-idle", strict and strict.waiting
            or away and "Looking after the survivor while you are away."
            or calm and "Nothing needs attention." or "Watching. You can carry on with other actions.")
    end
end

-- Away, nearly dry, and a known tap within range: go and fill up before it is
-- needed rather than after.
function Recovery.fetchWater(player, state, now)
    if not Options.refill() or not Options.searchNearby() or state.excursion or Recovery.backingOff(state, now) then return false end
    if state.fetchNext and now < state.fetchNext and state.fetchNext - now <= bedRetryMs then return false end
    local item, room, carried = Recovery.bottle(player, state, fitsFor(player))
    if not item or carried >= 0.5 then return false end
    state.fetchNext = now + bedRetryMs
    local started = P.fetchWater(player, state)
    log:event("refill.trip", {"carriedLiters", carried, "started", started}, player)
    return started
end

return Recovery
