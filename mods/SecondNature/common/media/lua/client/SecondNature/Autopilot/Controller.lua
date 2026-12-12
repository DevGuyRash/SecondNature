require "TimedActions/ISTimedActionQueue"
require "TimedActions/ISReadABook"
require "TimedActions/ISDrinkFluidAction"
require "TimedActions/ISWaitWhileGettingUp"
require "ISUI/ISWorldObjectContextMenu"
local Supplies = require "SecondNature/Autopilot/Supplies"
local Find = require "SecondNature/Core/Items/Find"
local Grid = require "SecondNature/Autopilot/Grid"
local Consumables = require "SecondNature/Autopilot/Consumables"
local Needs = require "SecondNature/Autopilot/SurvivalNeeds"
local WaterSources = require "SecondNature/Autopilot/WaterSources"
local Progress = require "SecondNature/Autopilot/Progress"
local Registry = require "SecondNature/Autopilot/Registry"
local TrainingCycle = require "SecondNature/Autopilot/TrainingCycle"
local Decisions = require "SecondNature/Autopilot/DecisionHistory"
local Name = require "SecondNature/Core/Items/Name"
local PracticeCare = require "SecondNature/Autopilot/PracticeCare"
local WellnessInfo = require "SecondNature/Autopilot/WellnessInfo"
local Fluids = require "SecondNature/Autopilot/Fluids"
local Nearby = require "SecondNature/Autopilot/Nearby"
local Places = require "SecondNature/Core/World/Places"
local Storage = require "SecondNature/Autopilot/Storage"
require "Vehicles/TimedActions/ISPathFindAction"
local Options = require "SecondNature/Autopilot/Options"
local Tiers = require "SecondNature/Autopilot/TierTargets"
local Actions = require "SecondNature/Core/Body/Actions"
local MaskRestore = require "SecondNature/Autopilot/MaskRestore"
local Wants = require "SecondNature/Core/Items/Wants"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Runner = require "SecondNature/Autopilot/Runner"
local Roam = require "SecondNature/Autopilot/Roam"
local BagPark = require "SecondNature/Autopilot/BagPark"
-- A bag set down is walked back to only as far as supplies are looked for.
BagPark.reach = function() return Options.searchRadius() end
local Endurance = require "SecondNature/Autopilot/Endurance"
local PainCare = require "SecondNature/Autopilot/PainCare"
local LifestyleCare = require "SecondNature/Autopilot/LifestyleCare"
local Hints = require "SecondNature/Core/World/Memory/Hints"
local RouteOutcome = require "SecondNature/Autopilot/RouteOutcome"
local SurvivalRoute = require "SecondNature/Autopilot/SurvivalRoute"
local ScoutEgress = require "SecondNature/Autopilot/ScoutEgress"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Alerts = require "SecondNature/Autopilot/Alerts"
local Describe = require("SecondNature/Core/Runtime/Log").describe
local Recovery = require "SecondNature/Autopilot/Recovery"
local Clock = require "SecondNature/Autopilot/Clock"
local Body = require "SecondNature/Core/Body/Body"
local Presence = require "SecondNature/Core/Body/Presence"
local Interject = require "SecondNature/Autopilot/Interject"
local Outdoors = require "SecondNature/Autopilot/Outdoors"
require "TimedActions/WalkToTimedAction"

local Handles = require "SecondNature/Autopilot/Handles"
local Controller = {}
-- (Controller.update is at the 60 upvalue limit: it reads the clock through this table, not through a local of its own.)
Controller.wallMs = Clock.wallMs
Handles.Controller = Controller
Controller.cooperativeWindowMs = 1250 -- the opening left for other actions between Autopilot's own
-- Bounds of the care added for starvation, in one table (the file is near Lua's limit of locals).
local Tune = {careBagsQuietMs=15000, bridgeSessions=6, bridgeProgress=1, severeLevel=3, severeWaitMs=60000, asideMs=300000,
    takeOverRetryMs=4000, takeOverLimitMs=600000, biteStallMs=5000, takeOverHoldMs=10000, takeOverHoldClears=4, takeOverQuietMs=5000}
local states = {}
-- A mode's name for cards and notices; the registry holds the wording.
-- The code a skill's Lifestyle gate is recorded under; the entry declares it.
local function gateCode(kind) return Registry.gatePhase(kind) end
local function modeTitle(mode) return Registry.sessionTitle(mode) or tostring(mode) end
local tierAttempts, tierWorkMs, tierWaitingMs = 4, 480000, 480000
local recoveryTierMs = {[1]=90000, [2]=240000, [3]=420000}
local aimStopMessage = "Cancelled because you started aiming."
local homeCancel = "The return walk was cancelled. Start again when you are ready."
local homeRetryDelay, homeSettleTimeout, homeAttemptLimit = 750, 5000, 3
local unconfirmedSettleTimeout = 5000
local yogaBridgeMs, noXPGameHours, finalPracticeSampleMs = 30000, 6, 1500
local yogaEnduranceBridge = "yoga-endurance"
local minRecoveryPracticeMs = 5000
local interruptBoredom = 30
local careMenuWait = "Care is paused while you use the right-click menu. It carries on 15 seconds after your last input, or when you close it."
local careWindowWait = "Care is paused while you use the map or a dialog. It carries on 15 seconds after your last input, or when you close it."
local homeNoRoute = "The game found no path back to the original training spot after three attempts. Clear the route and start training again."

-- Persistent Recovery is more sensitive than a training interruption, but
-- distant care and unsolicited posture still need a useful quiet gap.
local recoveryPolicy={supplyAt=0.10,remainder=0.02,readAt=15,sitBelow=0.95,quietGapMs=1000}
Tune.drinkRetryNotice="Waiting briefly before retrying a stopped drink."

local function stateFor(player)
    if not states[player] then
        states[player] = {player = player, body = Body.of(player), active = false, failures = 0, loans = {}, phase = "idle", message = "Choose a training mode to begin."}
    end
    return states[player]
end

local function queueFor(player)
    return ISTimedActionQueue.getTimedActionQueue(player).queue
end

-- Called both by normal polling and at the native stop boundary. A real
-- Escape in the world is a stop; Escape dismissing an inspection is not.
local function sampleInspection(player, state, queue, now)
    -- Every job needs to know how long the player has been idle: a map or menu left open by
    -- somebody who walked away is no reason to wait (Presence.attending).
    local body = Body.of(player)
    Presence.sample(body)
    if state.pausedReload and not (state.active and state.recovery) then
        state.contextVisible=Presence.attending(body) and Presence.menuOpen(body)
    end
    -- A new head (a map being read) or Escape looks at the windows again at once: a map opened a moment ago counts
    -- for the key that closes it.
    if state.uiQueueHead ~= queue[1] or player:pressedCancelAction() then Presence.refresh(body) end
    state.uiQueueHead = queue[1]
    local wasInspecting = state.inspectingUI
    state.inspectingUI = Presence.attending(body) and Presence.mapOpen(body)
    -- Escape with a map, a dialog or a menu open closes it, however long it was left open:
    -- never a stop (the game closes a map on the key's release, after Second Nature sees it).
    local shown = state.inspectingUI or Presence.mapOpen(body) or Presence.menuOpen(body)
    if not player:pressedCancelAction() then state.uiCancelHeld = nil
    elseif shown or wasInspecting then state.uiCancelHeld = true end
end

local function trainingPhase(phase)
    return Registry.isWorkPhase(phase)
end

local function isPractice(action, kind)
    local className = Registry.practiceClass(kind)
    if not className or not action then return false end
    local class = _G[className]
    local expected = class and class.Type or className
    return action.Type == expected or (class and class.instanceof and class:instanceof(action, expected))
end

local function otherSkill(kind)
    return kind == "meditation" and "yoga" or "meditation"
end

local function playerRunIntent(player)
    -- Running/sprinting are engine animation flags, not evidence of player
    -- intent by themselves. Read the raw move axis even while a timed action
    -- blocks stepping, so a genuine held run is honored before displacement.
    return (player:isRunning() or player:isSprinting()) and player:pressedMovement(true)
end

local function stat(player, name)
    return player:getStats():get(CharacterStat[name])
end

local function levels(player)
    local meditation = Perks and Perks.Meditation and player:getPerkLevel(Perks.Meditation) or 0
    local yoga = HiddenSkills and HiddenSkills.getLevel and HiddenSkills.getLevel(player, "Yoga") or 0
    return meditation, yoga
end

local function atSkillGoal(player, state)
    if state.backgroundPractice or state.tierGoal then return false end
    local meditation, yoga = levels(player)
    return (state.mode == "yoga" or meditation >= 10) and (state.mode == "meditation" or yoga >= 10)
end

local function currentCyclePolicy(player)
    return TrainingCycle.normalizePolicy(Options.cyclePolicy and Options.cyclePolicy(player))
end

local function skillCounters()
    return {hoursWithoutXP=0, started=0, completed=0, positiveXPGains=0}
end

local function newCycle(player)
    local last = require("SecondNature/Core/Data/State").get(player, "LastCompleted")
    if not Registry.practiceClass(last) then last=nil end
    return {policy=currentCyclePolicy(player), lastCompleted=last, gates={},
        skills={meditation=skillCounters(), yoga=skillCounters()}}
end

local function setCycleDebt(cycle, kind)
    if kind ~= cycle.owed then
        cycle.owed, cycle.bridgeUsed = kind, nil
    end
end

local function completeTurn(player,state,kind)
    local cycle=state.cycle
    local completed,owed=TrainingCycle.complete(cycle.lastCompleted,cycle.owed,kind)
    cycle.lastCompleted=completed
    cycle.cooperativeKind,cycle.cooperativeTurns=nil,nil
    setCycleDebt(cycle,owed)
    require("SecondNature/Core/Data/State").set(player, "LastCompleted", completed)
end

local function noteCycle(state, reason, preferred, selected)
    local cycle=state.cycle
    if not cycle then return end
    cycle.reason, cycle.preferred, cycle.nextKind = reason, preferred, selected
    local gate=cycle.gates.yoga
    local med=cycle.gates.meditation
    local yogaGate,medGate=gate and gate.kind or "unknown",med and med.kind or "unknown"
    log:change("schedule", table.concat({state.mode,cycle.policy,reason,cycle.owed or "none",preferred or "none",
        selected or "none",yogaGate,medGate,tostring(cycle.bridge==true)},"|"), {"mode", state.mode, "policy", cycle.policy, "reason", reason, "due", cycle.owed or "none", "preferred", preferred or "none", "next", selected or "none", "lastCompleted", cycle.lastCompleted, "yogaGate", yogaGate, "yogaBlock", gate and gate.reason, "meditationGate", medGate, "meditationBlock", med and med.reason, "bridge", cycle.bridge==true}, state.player)
end

-- Only a matching owned practice (not its preparation or any foreign action)
-- can charge the no-XP clock or make a voluntary interruption productive.
local function observePractice(player, state, queue, now, final)
    local cycle, work = state.cycle, state.practiceWork
    if not cycle or not work then return end
    local head=queue[1]
    local running=head and Actions.mine(head,"autopilot") and isPractice(head,work.kind)
        and head:isStarted() and not head.secondNatureStopped
    if running and not work.started then
        work.started, work.bridgeStartedAt = true, work.bridge and now or nil
        if work.bridge ~= yogaEnduranceBridge then cycle.skills[work.kind].started=cycle.skills[work.kind].started+1 end
    end
    -- A Yoga-only endurance wait is not Meditation training, even when its
    -- native action awards incidental XP. Rank 10 and zero XP are both valid.
    if work.bridge == yogaEnduranceBridge then return end
    if not running and not (final and work.started) then
        work.lastGameHours=nil
        return
    end
    local meter=cycle.skills[work.kind]
    if work.kind=="yoga" and work.settled then
        return meter.hoursWithoutXP > noXPGameHours and "yoga" or nil
    end
    local current=Progress.snapshot(player)[work.kind]
    -- A completed rank may still grant Fitness/Nimble or recovery effects,
    -- but waiting for XP in the capped target would trip a false watchdog.
    if state.backgroundPractice and current and current.capped then return end
    local gameHours=player:getHoursSurvived()
    local elapsed=0
    if work.lastGameHours and (running or (final and not head and work.lastSampleMs
            and now>=work.lastSampleMs and now-work.lastSampleMs<=finalPracticeSampleMs)) then
        -- Only a prompt final idle sample can close the last observed interval.
        elapsed=math.max(0,gameHours-work.lastGameHours)
    end
    work.lastGameHours=running and gameHours or nil
    work.lastSampleMs=running and now or nil
    if work.kind=="yoga" then
        local hours=TrainingCycle.observeYoga(meter,work,current,elapsed)
        return hours > noXPGameHours and work.kind or nil
    end
    local change=Progress.change(work.progress,current)
    if change and change.positive then
        work.productive=true
        meter.positiveXPGains=meter.positiveXPGains+1
        meter.hoursWithoutXP=0
    else
        meter.hoursWithoutXP=meter.hoursWithoutXP+elapsed
    end
    work.progress=current or work.progress
    return meter.hoursWithoutXP > noXPGameHours and work.kind or nil
end

local function stalledMessage(kind)
    if kind=="yoga" then
        return "Yoga retained no XP over six game hours of practice. Early stops can undo pose XP. Let a session finish or check Lifestyle XP settings."
    end
    return modeTitle(kind).." produced no XP for six game hours of practice. Check Lifestyle XP settings or server restrictions."
end

local function closePractice(state)
    state.practiceWork=nil
    if state.cycle then state.cycle.bridge=nil end
end

local function rotateAfterOpportunity(player,state,work)
    local cycle=state.cycle
    if cycle.policy=="alternate" and (not cycle.owed or cycle.owed==work.kind) then
        local med,yoga=levels(player)
        local nextSkill=otherSkill(work.kind)
        if state.backgroundPractice or (nextSkill=="meditation" and med<10) or (nextSkill=="yoga" and yoga<10) then
            setCycleDebt(cycle,nextSkill)
        end
    end
    cycle.cooperativeKind,cycle.cooperativeTurns=nil,nil
    state.trainingKind=nil
end

-- A real cooperative handoff can end partial practice without fabricating
-- native completion. Alternate gets one quiet same-leg retry before giving
-- the other skill a turn, even when repeated starts were too short for XP.
local function countOpportunity(player,state,work)
    local cycle=state.cycle
    if not cycle or state.mode~="both" or not work or not work.started or work.bridge then return end
    local pin=state.turnTier
    if pin and pin.kind==work.kind then
        local tier=Tiers.current(player,work.kind)
        if not tier or tier<pin.target then return end
        -- A pre-existing badge is not a completed practice. It also cannot
        -- keep an already satisfied minimum pinned forever.
        state.turnTier=nil
        if pin.addedDebt and cycle.owed==work.kind then setCycleDebt(cycle,nil) end
    end
    local exhausted=false
    if cycle.policy=="alternate" then
        cycle.cooperativeTurns=cycle.cooperativeKind==work.kind and (cycle.cooperativeTurns or 0)+1 or 1
        cycle.cooperativeKind=work.kind
        exhausted=cycle.cooperativeTurns>=2
    end
    if work.productive or exhausted then
        rotateAfterOpportunity(player,state,work)
    elseif work.kind=="yoga" and not state.backgroundPractice and not work.settled then
        -- Our release runs the early-stop penalty after this decision.
        -- One retained gain permits replanning; don't charge a second turn.
        work.recheckOpportunity=true
    end
end

local function yieldPractice(player, state, cooperative)
    local work=state.practiceWork
    if not work then return end
    if cooperative then
        observePractice(player,state,queueFor(player),Clock.wallMs(),false)
        countOpportunity(player,state,work)
    end
    if work.bridge then state.trainingKind=nil end
    closePractice(state)
end

local function setPhase(state, phase, message, cause, nativeReason)
    if state.phase ~= phase or state.message ~= message then
        log:event("phase", {"from", state.phase, "to", phase, "cause", cause, "native", nativeReason, "message", message}, state.player)
    end
    state.phase, state.message = phase, message
    Decisions.transition(state, phase, cause, nativeReason)
end

local function clearOwned(player, state)
    state.pending = nil
    local done = Actions.clearOwn(Body.of(player), "autopilot")
    state.releasePending = not done or nil
    return done
end

local function noteCareWait(state, message)
    if state.careWait ~= message then
        state.careWait = message
        log:event("care.wait", {"reason", message}, state.player)
        Decisions.note(state, message==careMenuWait and "care-menu" or message==careWindowWait and "care-window" or "care-settle")
    end
end

local function breakForCare(player, state, message, reason)
    local course=state.practiceCare
    log:event("care.interrupt", {"trigger", reason or "unspecified", "intent", message, "mode", state.mode, "phase", state.phase, "practice", course and course.kind or state.trainingKind, "practiceMs", state.actionStarted and Clock.wallMs()-state.actionStarted, "action", Describe.action(queueFor(player)[1])}, player)
    yieldPractice(player,state,true)
    state.careHandoff = true
    clearOwned(player, state)
    setPhase(state, "care", message)
end

local function showSessionEnd(player, state)
    if state.endPhase == "complete" then
        log:headline("job.complete", {"mode", state.mode, "message", state.endMessage, "tally", Controller.tally(state)}, player)
        if not state.active then Controller.endJobTrace(state, "complete") end
        log:flush()
    end
    local session = state.session
    if not session then return end
    state.session = nil
    local detail = {require("SecondNature/Core/UI/Toast").duration((Clock.wallMs() - session.startedAt) / 1000)}
    if state.tierGoal and state.endPhase=="complete" then
        detail[#detail+1]=Tiers.label(state.tierGoal.kind,state.tierGoal.target) or "Requested tier"
    end
    local progress = Progress.snapshot(player)
    local mode = Registry.get(state.mode)
    -- A plan is Autopilot running chosen activities: the card is theirs, and what could not be put back.
    local plan = state.plan or state.endPlan
    local cardSkills = {}
    for _, id in ipairs(plan and Runner.ids(plan) or {}) do
        for _, owner in ipairs(Registry.skillsOf(id)) do cardSkills[#cardSkills + 1] = owner end
    end
    if not plan then cardSkills = mode and mode.cardXP ~= false and Registry.skillsOf(state.mode) or {} end
    for _, skill in ipairs(cardSkills) do
        local kind = skill.id
        local before, after = session.progress[kind], progress[kind]
        local change = Progress.change(before, after)
        if change and change.amount then
            local sign = change.amount > 0 and "+" or ""
            table.insert(detail, sign .. Progress.number(change.amount) .. " " .. modeTitle(kind) .. " XP")
        elseif change and change.levels then
            table.insert(detail, string.format("%s level %d to %d", modeTitle(kind), before.level, after.level))
        end
    end
    local stopped = state.endPhase == "stopped"
    for _, text in ipairs(state.restoreNotes or {}) do detail[#detail + 1] = text end
    state.restoreNotes = nil
    local planTitle
    if plan then
        local names = {}
        for _, id in ipairs(Runner.ids(plan)) do names[#names + 1] = modeTitle(id) end
        planTitle = table.concat(names, " and ")
    end
    Alerts.card(player, {
        title=(planTitle or modeTitle(state.mode)) .. (stopped and " session stopped" or " session complete"),
        detail=table.concat(detail, " | "),
        status=state.endPhase, note=stopped and state.endMessage or nil,
    })
end

-- What the session actually did, for the line that ends it.
function Controller.tally(state)
    local t=state.tally or {}
    return string.format("elapsedS:%d queued:%d done:%d stopped:%d trips:%d tripsFailed:%d yields:%d",
        state.startedAt and (Clock.wallMs()-state.startedAt)/1000 or 0,t.queued or 0,t.done or 0,t.stopped or 0,
        t.trips or 0,t.tripsFailed or 0,t.yields or 0)
end

function Controller.count(state,name)
    state.tally=state.tally or {}
    state.tally[name]=(state.tally[name] or 0)+1
end

-- Each bag notice once, in the decision log, as a warning under `code`; the
-- receipt remembers how many were said, whichever job is running. True when
-- this call said any.
function Controller.logBagNotices(state, code)
    local receipt = state.bagPark
    local notices = receipt and receipt.notices
    if not notices then return false end
    local said = receipt.noticesLogged or 0
    for index = said + 1, #notices do Decisions.note(state, code, notices[index]) end
    receipt.noticesLogged = #notices
    return #notices > said
end

-- A storey in a player's words: the game counts from 0 at the ground, so z 1
-- is the second floor; nothing for the ground floor.
function Controller.floorText(z)
    if z and z > 0 then return ", floor " .. (z + 1) end
    if z and z < 0 then return ", basement " .. -z end
    return ""
end

-- A last look at the doors beside the survivor before a trip is dropped (a Stop, a give-up): one the pathfinder has just
-- opened is on the ledger, crossed or not.
function Controller.noteDoors(player)
    local state=states[player]
    local trip=state and state.excursion
    if trip and trip.outdoor then Outdoors.watchDoors(player,trip) end
end

function Controller.stop(player, reason, cause, nativeReason)
    Controller.noteDoors(player)
    local state = stateFor(player)
    state.switchTo = nil
    if player:isDead() then require("SecondNature/Autopilot/Coexist").finishReload(player,state,false) end
    if state.active then
        log:headline("job.stop", {"mode", state.mode, "reason", reason, "cause", cause, "native", nativeReason, "phase", state.phase, "trip", state.excursion and state.excursion.stage, "supply", state.supplyKind, "loans", #state.loans, "tally", Controller.tally(state)}, player)
        Controller.endJobTrace(state, reason or "stopped")
        -- A job's end (a death included) is written at once, not with the next batch.
        log:flush()
    end
    MaskRestore.observe(player,state.maskRestore,queueFor(player))
    if cause ~= "switch" and state.mode ~= "treat" then Recovery.remember(player, false) end
    if cause ~= "switch" and Controller.settleResume then Controller.settleResume(player) end
    Recovery.ended(player)
    state.parkedTrip, state.aidTry, state.bedTry, state.lastResort, state.dressTry = nil, nil, nil, nil, nil
    state.dressBusy, state.dressLoans, state.aidLoans, state.aidIdle = nil, nil, nil, nil
    state.guard, state.aidNotice, state.setbacks, state.interject = nil, nil, nil, nil
    state.active, state.trainingStopReason, state.trainingKind = false, nil, nil
    state.turnTier,state.recoveryTier,state.restroomDrain=nil,nil,nil
    closePractice(state)
    state.excursion, state.lifestyleCourse, state.lifestylePickup, state.practiceCare, state.mindfulnessWatch = nil, nil, nil, nil, nil
    state.yielding, state.idleSince, state.cycleUntil = nil, nil, nil
    state.careHandoff, state.careWait, state.careReleaseSince = nil, nil, nil
    if Actions.foreign(Body.of(player), "autopilot") then
        for _, loan in ipairs(state.loans) do loan.interference = true end
    end
    Controller.closeStudy(player,state,Clock.wallMs(),"stop")
    -- What a plan was collecting is counted as it stands now, so a loan names what really moved.
    if state.wantFetch then Runner.collected(player, state, Clock.wallMs()) end
    clearOwned(player, state)
    Recovery.kitchenStopped(player)
    Supplies.finishLoan(player, state.supplyLoan)
    for _, loan in ipairs(state.loans) do if not loan.held then loan.defer = nil end end
    state.supplyItem, state.supplyKind, state.supplyLoan, state.supplySource = nil, nil, nil, nil
    state.supplyStop = nil
    state.supplyBaseline, state.preparation, state.collectingItem, state.fluidSupply = nil, nil, nil, nil
    state.endPhase, state.endMessage = "stopped", reason or "Stopped. Start again when you are ready."
    state.endCause, state.endNativeReason = cause, nativeReason
    state.wantFetch, state.restoreStep = nil, nil
    -- A plan's card is read from the plan; its loans and receipt stay, and are put back by update.
    state.endPlan = state.plan
    Runner.drop(player, state, reason)
    setPhase(state, state.endPhase, state.endMessage, cause, nativeReason)
    showSessionEnd(player, state)
    state.endPlan = nil
end

-- The job cannot go on by itself. Training says so and ends. Recovery was left in
-- charge of a survivor: it backs off and tries again, and only Stop ends it.
function Controller.giveUp(player, reason, cause, nativeReason)
    Controller.noteDoors(player)
    local state = stateFor(player)
    if state.active and state.recovery and state.mode ~= "treat" and not player:isDead() then Recovery.setback(player, state, reason, cause)
    else Controller.stop(player, reason, cause, nativeReason) end
end

function Controller.setCollectNearby(player, enabled)
    local state = stateFor(player)
    state.collectNearby = enabled == true
end

local function recordHomeStop(player, state, action)
    local trip = state.excursion
    if not state.active or not state.pending or not trip or trip.homeWalk ~= action or action.secondNatureFinished then return false end
    if trip.homeStopRecorded == action then return true end
    trip.homeStopRecorded = action
    -- Stock movement/cancel can stop the action between controller ticks. Do
    -- not turn such a stop into another walk, even if the input was released.
    if player:isAiming() then
        trip.homeCancelled = aimStopMessage
    elseif playerRunIntent(player) then
        trip.homeCancelled = "Cancelled because you started running."
    elseif player:pressedCancelAction()
            and not (state.uiCancelHeld or state.inspectingUI or state.contextVisible) then
        trip.homeCancelled = homeCancel
    elseif player:pressedMovement(false) then
        -- A plain walk can interrupt the stock route before our next tick.
        -- Do not restart that route or turn it into a terminal cancellation.
        state.walkTakenOver = true
    elseif action.result ~= nil and action.result == BehaviorResult.Failed then
        trip.homeFailures = (trip.homeFailures or 0) + 1
        trip.homeRetrySince = Clock.wallMs()
        trip.homeFailedWalk = action
        local moved = "unknown"
        if action.secondNatureHomeStartX then
            local dx = player:getX() - action.secondNatureHomeStartX
            local dy = player:getY() - action.secondNatureHomeStartY
            moved = string.format("%.2f", require("SecondNature/Core/Lang/Geom").hypot(dx, dy))
        end
        -- Count and log here, including the final failure, before the stock
        -- stop clears the queue or the next tick disarms this session.
        log:event("trip.home-walk-failed", {"action", tostring(action.Type), "attempt", trip.homeFailures, "limit", homeAttemptLimit, "aim", action.secondNatureHomeAim or "stock-tile", "displacementTiles", moved, "to", trip.origin.x..":"..trip.origin.y..":"..trip.origin.z, "homeTile", Describe.square(getCell():getGridSquare(trip.origin.x,trip.origin.y,trip.origin.z))}, player)
    elseif not state.inspectingUI and not state.contextVisible and (isClient() or getGameSpeed() <= 2) then
        -- Ordinary yielding clears pending before doing its own stop. A
        -- different, unexplained native stop does not authorize another walk.
        trip.homeCancelled = homeCancel
    end
    return true
end

local function routeAction(action)
    return action and (action.Type == "ISWalkToTimedAction" or action.Type == "ISPathFindAction")
end

-- Compare ordinary-speed native walking, not sitting, care, or queue delay.
-- Start at the first native update since adding an action can start it
-- synchronously before Second Nature can attach its per-instance observers.
local function timeScoutLeg(player,state,action)
    local trip=state.excursion
    local leg=trip and trip.stage
    if not trip or trip.indirect or not (trip.careTarget or trip.waterObject)
            or (leg~="outbound" and leg~="homebound") or not routeAction(action) then return end
    trip.walkTiming=trip.walkTiming or {}
    if trip.walkTiming[leg] then trip.walkTiming.invalid=true; return end
    local update,record=action.update,{}
    if type(update)~="function" then return end
    trip.walkTiming[leg]=record
    local function sample(a)
        if trip.walkTiming.invalid then return end
        local now=Clock.wallMs()
        if state.excursion~=trip or trip.stage~=leg or queueFor(player)[1]~=a
                or state.contextVisible or state.inspectingUI or getGameSpeed()~=1
                or Actions.foreign(Body.of(player),"autopilot")
                or player:pressedMovement(false) or player:pressedCancelAction()
                or (record.last and (now<record.last or now-record.last>2000)) then
            trip.walkTiming.invalid=true
            return
        end
        record.start=record.start or now
        record.last=now
    end
    function action:update(...)
        sample(self)
        return update(self,...)
    end
    return function(method,a)
        if method=="stop" then trip.walkTiming.invalid=true
        elseif method=="perform" and record.start then
            sample(a)
            if not trip.walkTiming.invalid and record.last>record.start then
                record.ms=record.last-record.start
            end
        end
    end
end

local unsafeReason

-- Bind to the exact owned action while we still have its admission baseline.
-- Cooperative release clears state.practiceWork *before* invoking native stop.
-- Read after Lifestyle has applied its stop deduction, before the queue owner
-- hands over to a successor. Never ascribe that successor's XP/time to us.
local function yogaReceipt(player,state,work,method,original)
    return function(self,...)
        local bound=state.active and not work.settled and queueFor(player)[1]==self
            and (work.started or self:isStarted())
        if not bound then return original(self,...) end
        local meter=state.cycle.skills.yoga
        local before=Progress.yoga(player)
        local hours=player:getHoursSurvived()
        local elapsed=work.lastGameHours and math.max(0,hours-work.lastGameHours) or 0
        TrainingCycle.observeYoga(meter,work,before,elapsed)
        work.lastGameHours,work.closing=nil,true
        local result=original(self,...)
        work.closing=nil
        local head=queueFor(player)[1]
        local retained=work.terminalXP
        if retained then
            work.terminalXP=nil -- captured after Lifestyle's own award or penalty
        elseif not head or head==self then
            retained=Progress.yoga(player)
        elseif method=="perform" then
            -- Stock perform may synchronously start somebody else's action.
            -- Its pre-perform poses are now retained (no stop deduction);
            -- ignore an ambiguous bonus or change made by that successor.
            retained=before
        end
        TrainingCycle.settleYoga(meter,work,retained)
        if work.recheckOpportunity and work.productive then rotateAfterOpportunity(player,state,work) end
        if meter.hoursWithoutXP>noXPGameHours then state.stalledSkill="yoga" end
        return result
    end
end

-- The last walk (or native repair/flush) can finish just after a poll. Use
-- the first genuinely idle boundary before an idle floor-rest can interpose.
-- Never reenter over a foreign action or even our own unwinding Java handle.
function Controller.restroomBoundary(player,state,action)
    local trip,course=state.excursion,state.lifestyleCourse
    if not state.active or not ((trip and trip.kind=="restroom" and trip.stage=="outbound" and routeAction(action))
            or (course and course.before.preparation=="unclog")) or queueFor(player)[1] then return end
    state.lastUpdate=nil
    local native=player:getCharacterActions()
    if native:isEmpty() and not Actions.nativeBusy(Body.of(player)) then
        Controller.update(player) -- normal need, safety, input, access and posture gates
    elseif native:isEmpty() or (native:size()==1 and action.action and native:contains(action.action)) then
        state.restroomDrain={handle=action.action,batch=state.pending,at=Clock.wallMs()}
    end
end

-- The trace of each action of ours (Actions.watch handlers, run as the game's method begins).
function Controller.traceAction(player,state,action)
    if not log:enabled() then return end
    -- Adding to an empty queue starts an action before we can observe it.
    if not action.secondNatureTrace and action.isStarted and action:isStarted() then
        action.secondNatureTrace={at=Clock.wallMs(),needs=Describe.needs(player)}
    end
    Actions.watch(action,{name="autopilot",start=function(self)
        self.secondNatureTrace={at=Clock.wallMs(),needs=Describe.needs(player)}
        log:detail("action.start", {"action", Describe.action(self), "phase", state.phase, "intent", state.message}, player)
    end,stop=function(self)
        local trace=self.secondNatureTrace
        Controller.count(state,"stopped")
        log:event("action.stopped", {"action", Describe.action(self), "phase", state.phase, "by", state.pending==nil and "secondnature-release" or player:pressedMovement(false) and "movement-input"
                or player:pressedCancelAction() and "cancel-input" or player:isAiming() and "aim" or "game", "ranMs", trace and Clock.wallMs()-trace.at, "needsAtStart", trace and trace.needs}, player)
    end,perform=function(self)
        local trace=self.secondNatureTrace
        Controller.count(state,"done")
        log:detail("action.done", {"action", Describe.action(self), "phase", state.phase, "ranMs", trace and Clock.wallMs()-trace.at, "needsAtStart", trace and trace.needs, "needsNow", Describe.needs(player)}, player)
    end})
end

-- Stamped as Autopilot's (Core/Body/Actions), counted in the batch and handled by this session, once per session.
local function ownAction(player, state, action)
    if action.secondNatureSession == state then return end
    action.secondNatureSession = state
    Actions.claim(action, "autopilot", state.phase)
    state.pending[#state.pending + 1] = action
    if state.excursion and state.excursion.stage == "outbound" then RouteOutcome.observe(action) end
    local finishTiming=timeScoutLeg(player,state,action)
    local work=state.practiceWork
    local yogaAction=isPractice(action,"yoga")
    if yogaAction and action:isStarted() then action.secondNatureYogaStartedAt=Clock.wallMs() end
    local yoga=work and not state.backgroundPractice and work.kind=="yoga" and yogaAction
    if yoga then
        -- These instance-local hooks only observe Lifestyle's mutation. Stock
        -- base:perform can start another producer before perform() returns.
        for _,name in ipairs({"grantBonusXP","reduceXP"}) do
            local native=action[name]
            if native then
                action[name]=function(self,...)
                    local result=native(self,...)
                    if work.closing and queueFor(player)[1]==self then work.terminalXP=Progress.yoga(player) end
                    return result
                end
            end
        end
    end
    for _, method in ipairs({"start", "perform", "stop"}) do
        local original = action[method]
        if original then
            if yoga and method~="start" then original=yogaReceipt(player,state,work,method,original) end
            action[method] = function(self, ...)
                if method=="start" and yogaAction then
                    self.secondNatureYogaStartedAt=Clock.wallMs()
                    if yoga then work.entry=Progress.yoga(player) end
                end
                if finishTiming then finishTiming(method,self) end
                if method == "perform" then self.secondNatureFinished = true end
                local pending, queue = state.pending, queueFor(player)
                if method == "stop" then
                    self.secondNatureStopped = true
                    if state.supplyBaseline and state.supplyBaseline.action==self then
                        local before = state.supplyBaseline
                        before.started = self:isStarted()
                        if self.secondNatureMeteredDrink and before.worldStoppedAt == nil then
                            -- A second callback must not grant a new interval or undo a cancelled stop.
                            before.worldStoppedAt = before.started and pending and state.active and queue[1] == self
                                and self.waterObject == self.secondNatureMeteredDrink and not state.trainingStopReason
                                and not player:pressedCancelAction() and not player:pressedMovement(true)
                                and not Actions.foreign(Body.of(player),"autopilot") and Clock.wallMs() or false
                        end
                    end
                    local yogaStarted=self.secondNatureYogaStartedAt
                    if pending and state.active and queue[1]==self and yogaStarted
                            and Clock.wallMs()-yogaStarted<1000 and self:isStarted()
                            and player:isSitOnGround() and not player:getVehicle()
                            and not player:pressedMovement(false) and not player:pressedCancelAction() then
                        self.secondNaturePostureBounced=true
                        state.yogaPostureBounces=1+(state.yogaPostureBounces or 0)
                        state.standStableSince=nil
                        log:event("posture.bounce", {"practice", "yoga", "count", state.yogaPostureBounces, "afterMs", Clock.wallMs()-yogaStarted}, player)
                    end
                    if pending and state.active and state.recovery and queue[1]==self then
                        return Controller.recoveryNativeStop(player,state,queue,self,original,...)
                    end
                    -- Native cancellation can happen and the input be released
                    -- between polls. Latch real hard stops; never invent intent
                    -- for an unexpected cancellation. Even a plain stop can
                    -- append foreign work inside Lifestyle's callback, before
                    -- stock base:stop resets the entire queue. Defer handoff
                    -- until the original Java head drains in either case.
                    -- Our own Stop/care/yield clears pending before calling stop.
                    if pending and state.active and queue[1] == self and (trainingPhase(state.phase) or state.practiceCare) then
                        local stoppedAt = Clock.wallMs()
                        self.secondNatureNativeStoppedAt = stoppedAt
                        if self.Type == Registry.practiceClass("yoga") and state.actionStarted and stoppedAt-state.actionStarted < 1000 then
                            log:event("practice.startup-stop", {"practice", "yoga", "afterMs", stoppedAt-state.actionStarted, "started", self:isStarted()}, player)
                        end
                        sampleInspection(player, state, queue, stoppedAt)
                        if player:pressedMovement(false) then state.walkTakenOver=true end
                        state.trainingStopReason = state.trainingStopReason or unsafeReason(player, state)
                        return Actions.nativeStop(Body.of(player), "autopilot", self, original, ...)
                    end
                    -- The stock walk invokes the base stop/reset on a native
                    -- failure. Reuse the deferred handoff only for a real
                    -- foreign successor, never start it over a draining Java head.
                    if recordHomeStop(player, state, self) and Actions.foreign(Body.of(player), "autopilot") then
                        self.secondNatureHandoffTimeout = homeSettleTimeout
                        return Actions.nativeStop(Body.of(player), "autopilot", self, original, ...)
                    end
                    -- Outbound pathing and masked care can stop between polls
                    -- too. A stock base stop resets its entire Lua queue.
                    -- Preserve even a successor appended within the callback.
                    local trip, mask = state.excursion, state.maskRestore
                    local outbound = state.active and state.phase=="travelling" and trip and trip.stage=="outbound"
                    if pending and queue[1]==self and (outbound or mask or state.lifestyleCourse and state.lifestyleCourse.before.preparation) then
                        local stoppedAt = Clock.wallMs()
                        self.secondNatureNativeStoppedAt = stoppedAt
                        MaskRestore.observe(player,mask,queue)
                        if outbound then
                            if routeAction(self) and RouteOutcome.failed(self)
                                    and not player:pressedMovement(false) and not player:pressedCancelAction() then
                                trip.outboundFailed=true
                            end
                        end
                        if state.active then
                            sampleInspection(player,state,queue,stoppedAt)
                            if player:pressedMovement(false) then state.walkTakenOver=true end
                            state.trainingStopReason = state.trainingStopReason or unsafeReason(player,state)
                        end
                        return Actions.nativeStop(Body.of(player),"autopilot",self,original,...)
                    end
                end
                -- A foreign successor may begin and append its own children
                -- inside stock perform(). Those children are never ours.
                if not pending or Actions.foreign(Body.of(player), "autopilot") then return original(self, ...) end
                local before = {}
                for _, queued in ipairs(queue) do before[queued] = true end
                local result, args = nil, {n = select("#", ...), ...}
                local ok, err = Actions.own(Body.of(player), "autopilot", function() result = original(self, unpack(args, 1, args.n)) end, state.phase)
                if not ok then error(err, 0) end
                if state.pending == pending and method=="perform" and self.secondNatureYogaStand then
                    local now=Clock.wallMs()
                    state.yogaStandCompletedAt=now
                    state.standStableSince=not player:isSitting() and not player:isSitOnGround()
                        and not (player.isGettingUp and player:isGettingUp()) and now or nil
                end
                if state.pending == pending then
                    for _, queued in ipairs(queueFor(player)) do
                        if not before[queued] then ownAction(player, state, queued) end
                    end
                    if method=="perform" then Controller.restroomBoundary(player,state,self) end
                end
                return result
            end
        end
    end
    Controller.traceAction(player,state,action)
end

function Controller.canShareMindfulnessWatch(state,phase)
    local watch=state.mindfulnessWatch
    return watch and ((watch.target=="hunger" and (trainingPhase(phase) or phase=="standing"))
        or (watch.target=="pain" and phase=="meditation"))
end

-- The survivor is one body with one owner at a time (Core/Body/Control): a batch is queued only as its owner, at the care
-- priority, so one Defense holds (it outranks care) is never driven by this module, and Defense's own queue clear is not
-- followed by another batch of ours. The claim is short-lived: it lapses by itself when the batches stop.
Controller.CLAIM_MS = 20000
function Controller.holdsBody(player, phase)
    local Control = require "SecondNature/Core/Body/Control"
    local ok, holder = Control.claim(Body.of(player), "autopilot", "care", phase, { ttlMs = Controller.CLAIM_MS })
    -- (Another automation mod driving the survivor is Autopilot's own Coexist rules to weigh, urgent needs included: only a
    -- Second Nature module holding it is a refusal here.)
    if not ok and holder and holder.module == "external" then return true end
    return ok, holder
end

local function ownBatch(player, state, phase, message, addActions)
    local held, holder = Controller.holdsBody(player, phase)
    if not held then
        log:event("queue.refused", {"phase", phase, "intent", message, "why", "the survivor is held by " .. tostring(holder and holder.module or "another")}, player)
        return false
    end
    -- What a receipt covers is on the disk before the action that changes it is queued (Receipt.durable): when the write
    -- failed, nothing is queued and the next try writes it again.
    Controller.planPoll(player, state)
    if not Receipt.durable(player) then
        log:event("queue.refused", {"phase", phase, "intent", message, "why", "the receipt could not be written"}, player)
        return false
    end
    local before = {}
    for _, action in ipairs(queueFor(player)) do before[action] = true end
    local mask = (phase=="drinking" or phase=="eating") and MaskRestore.capture(player) or nil
    local batch = {}
    state.pending = batch
    if not Controller.canShareMindfulnessWatch(state,phase) then
        if state.mindfulnessWatch and state.mindfulnessWatch.target=="hunger" then state.hungerAid=nil end
        state.mindfulnessWatch=nil
    end
    -- Each action is Autopilot's as the game gets it (Core/Body/Actions.own): no transfer of ours merges into anyone else's.
    local ok, err = Actions.own(Body.of(player), "autopilot", addActions, phase)
    if not ok then error(err, 0) end
    -- A synchronous callback may already have stopped or yielded this
    -- session. Never claim a replacement queue or reinstate its old phase.
    if state.pending ~= batch then return false end
    for _, action in ipairs(queueFor(player)) do
        if not before[action] then ownAction(player, state, action) end
    end
    if mask then
        local tracked = MaskRestore.track(mask,batch)
        if tracked then state.maskRestore,state.maskNotice=tracked,nil end
    end
    state.actionStarted = Clock.wallMs()
    local queued=#state.pending>0
    if queued then Controller.count(state,"queued") end
    if log:enabled() then
        local names={}
        for _,action in ipairs(state.pending) do names[#names+1]=Describe.action(action) end
        log:event(queued and "queue" or "queue.refused", {"phase", phase, "intent", message, "actions", table.concat(names," > ")}, player)
    end
    setPhase(state, phase, message, not queued and trainingPhase(phase) and "admission-retry" or nil)
    -- Autopilot's own actions are not the player coming back: Presence still
    -- reads every input meanwhile, so the hands-off clock carries on.
    if queued and state.recovery then state.idleCarry=true end
    return queued
end

function Controller.observeMaskRestore(player,state,queue)
    MaskRestore.observe(player,state.maskRestore,queue)
end

function Controller.restoreMask(player, state, now)
    if not state.maskRestore then return false end
    if player:pressedMovement(false) or #queueFor(player)>0 or Actions.nativeBusy(Body.of(player)) then return true end
    local status, action = MaskRestore.next(player,state.maskRestore,now)
    if status=="wait" then return true end
    if status=="wear" then
        if ownBatch(player,state,"restoring-mask","Putting the mask back on.",function() ISTimedActionQueue.add(action) end) then
            return true
        end
        status="manual"
    end
    state.maskRestore=nil
    if status=="manual" then state.maskNotice="Second Nature could not safely restore the mask. Check your equipment." end
    return false
end

-- Bags a practice took off go back on once the practice is over even though Autopilot
-- stays active, whichever job opened the receipt (the receipt is saved and reloaded
-- with the survivor, and a job's receipt may be handed to Autopilot).
function Controller.markCareBags(state)
    local receipt = state.bagPark
    if receipt then receipt.careAt, receipt.release = Clock.wallMs(), nil end
end

-- Autopilot walking off from bags lying on the floor would leave them behind: they
-- go back on first. True when a walk must wait for that. Every walk away goes through
-- here (trips, first aid, the kitchen, the way to a bed). The bags go back on at once,
-- the wait for another Yoga session of the hunger bridge included; the bridge itself
-- stays open, so that a look into a container that held nothing does not end it.
function Controller.bagsHold(state)
    local receipt = state.bagPark
    if not receipt or not state.recovery then return false end
    receipt.careAt = 0
    receipt.release = true
    return true
end

-- Whether Autopilot's care practice is over and its bags may go back on while the
-- job carries on: no practice, no pending batch, no trip, and a quiet spell with
-- nothing of ours in the queue (the next session of a repeated practice starts
-- within it and takes the bags off no more than once).
local function careBagsDue(state, receipt, now)
    if receipt.restoring then return true end
    if not (state.recovery and state.mode ~= "treat") then return false end
    if state.practiceCare or state.pending or state.excursion or state.collectingItem or state.guard or state.yielding then return false end
    -- The next Yoga session of the hunger bridge needs them off: not between two of them
    -- (unless a walk is waiting for them).
    if not receipt.release and Controller.hungerBridgeWaiting(state) then return false end
    if not receipt.careAt or now < receipt.careAt then receipt.careAt = now end
    return now - receipt.careAt >= Tune.careBagsQuietMs
end

-- Once the job has ended, the bags its sessions took off go back on, picked
-- up first from where they were set down.
function Controller.restoreBags(player, state, now)
    local receipt = state.bagPark
    if not receipt then return false end
    -- Bags Carry set down for an activity's room: that activity's restore picks them up (after its parts are back); here once
    -- nothing is owed and, in a plan, the work they made room for has not begun within 15 seconds (a car given up, a tool gone).
    if receipt.carry and (Receipt.owed(player) or (state.active and now - (receipt.parkedAt or 0) < 15000)) then return false end
    if state.active then
        if not receipt.carry and not careBagsDue(state, receipt, now) then return false end
        if player:pressedMovement(false) or #queueFor(player)>0 or Actions.nativeBusy(Body.of(player)) then return false end
    elseif player:pressedMovement(false) or #queueFor(player)>0 or Actions.nativeBusy(Body.of(player)) then return true end
    if not receipt.restoring then BagPark.restart(receipt); receipt.restoring = true end
    local kind, queue = BagPark.next(player, receipt)
    if kind ~= "done" then
        local message = kind == "wear" and "Putting your bag back on." or kind == "walk" and "Walking to the bag you set down."
            or "Picking up the bag you set down."
        -- A refused step is tried again next time; each bag's steps are counted.
        ownBatch(player,state,"restoring-bags",message,queue)
        return true
    end
    -- How putting them back on went: any notice it raised, or that they are back on.
    if not Controller.logBagNotices(state, "bags-not-restored") then
        local placed = false
        for _, entry in ipairs(receipt.bags) do if not entry.kept then placed = true end end
        Decisions.note(state, "bags-restored", placed and "The bags Second Nature set down are back on." or "Your bags are back on.")
    end
    state.bagPark, state.bagNotice = nil, receipt.notice
    BagPark.close(player, receipt)
    log:event("bags.restored", {"notice", receipt.notice}, player)
    return false
end

local function loanFor(player, state, item)
    for _, loan in ipairs(state.loans) do
        for _, candidate in ipairs(loan.items) do if candidate:getID() == item:getID() then return loan end end
    end
    local loan = Supplies.loan(player, item)
    if loan then
        state.loans[#state.loans + 1] = loan
        log:event("loan.borrow", {"item", Describe.item(item), "from", Describe.container(loan.origin), "floor", loan.floor and Describe.square(loan.floor.square), "open", #state.loans}, player)
    end
    return loan
end

local function returnBorrowed(player, state)
    state.returnNotice = nil
    -- What a plan borrowed goes back after Auto All's job, not during it (it holds the survivor between its own batches).
    local paused = Recovery.otherAutomation(player)
    for index = #state.loans, 1, -1 do
        local loan = state.loans[index]
        local action, notice, complete, more
        if not loan.defer and not (loan.plan and paused) then action, notice, complete, more = Supplies.returnAction(player, loan) end
        if complete then
            -- (A book read outside a plan is no part of its card.)
            if loan.plan and not loan.quiet then
                state.planReturned = state.planReturned or {}
                local fullType = loan.fullType or (loan.original and loan.original:getFullType()) or "item"
                state.planReturned[fullType] = (state.planReturned[fullType] or 0) + (loan.returnedTotal or (loan.fungible and 0 or 1))
                if (state.planReturned[fullType] or 0) == 0 then state.planReturned[fullType] = nil end
                -- Given up on after its tries: it stays with the survivor, and the card says so by name.
                if loan.notice and (loan.count or 0) > 0 then
                    state.planStays = state.planStays or {}
                    state.planStays[fullType] = (state.planStays[fullType] or 0) + loan.count
                end
            end
            log:event("loan.settled", {"item", Describe.item(loan.original), "notice", loan.notice, "left", #state.loans-1}, player)
            state.returnNotice = state.returnNotice or loan.notice
            table.remove(state.loans, index)
            Runner.keep(player, state)
        elseif action then
            return ownBatch(player, state, "returning", "Returning borrowed supplies to their original source.", function()
                ISTimedActionQueue.add(action)
                for _, further in ipairs(more or {}) do ISTimedActionQueue.add(further) end
            end)
        else
            if notice and loan.loggedNotice~=notice then
                loan.loggedNotice=notice
                log:event("loan.blocked", {"item", Describe.item(loan.original), "to", Describe.container(loan.origin), "reason", notice}, player)
            end
            state.returnNotice = state.returnNotice or notice
        end
    end
    return false
end

local function needSleep(player)
    if isClient() and not getServerOptions():getBoolean("SleepNeeded") then return false end
    return stat(player, "FATIGUE") >= 0.6
end

-- Match the current stock floor Sleep menu, not raw panic or a presumed
-- animation state. The outer update already handles threats and foreign work.
local function sleepReadiness(player,state)
    if not needSleep(player) then return nil end
    if isClient() and not getServerOptions():getBoolean("SleepAllowed") then return "server" end
    if player:getHoursSurvived()-player:getLastHourSleeped()<=1 then return "cooldown" end
    if player:getSleepingTabletEffect()<2000 then
        local moodles=player:getMoodles()
        if moodles:getMoodleLevel(MoodleType.PAIN)>=2 and stat(player,"FATIGUE")<=0.85 then return "pain" end
        if moodles:getMoodleLevel(MoodleType.PANIC)>=1 then return "panic" end
        if MoodleType.NOXIOUS_SMELL and moodles:getMoodleLevel(MoodleType.NOXIOUS_SMELL)>=1 then return "smell" end
    end
    if player:getVariableBoolean("ExerciseStarted") or (FitnessState and player:isCurrentState(FitnessState.instance())) then
        return "exercise"
    end
    if ISWorldObjectContextMenu.sleepDialog then return "dialog" end
    if state.sleepDeclined then return "refused" end
    if player:getVariableBoolean("ExerciseEnded") then return "ready" end
    -- A fresh survivor can have no flag at all. The game's *outer* floor
    -- confirmation is its normal entry there; only stock owns initialization.
    if FitnessState and player:getVariableString("ExerciseEnded")==""
            and type(ISWorldObjectContextMenu.onConfirmSleep)=="function" then return "confirm" end
    return "exercise"
end

local function sleepAdmitted(reason)
    return reason=="ready" or reason=="confirm"
end

-- Lifestyle's toilet and washing routines step up to the fixture themselves.
local fixtureCare = {restroom = true, hygiene = true}

local function excursionMotion(player, state)
    if not state then return false end
    if player:pressedMovement(false) or player:pressedCancelAction() then return false end
    local current = queueFor(player)[1]
    -- Our own care action moving the survivor is not the player walking off.
    if current and Actions.mine(current,"autopilot") and (fixtureCare[state.phase] or Runner.ownWalk(state)) then return true end
    -- The kitchen walks to the stove and back without a trip of its own, and
    -- first aid to a first aid kit and back to its shelf.
    if not (state.excursion or state.phase == "kitchen" or state.phase == "firstaid" or state.closing or state.shelter and state.shelter.walked) then return false end
    -- A stop on the way out is part of the walk: the door shut behind the survivor, a car's door opened
    -- or put back. The survivor may still be moving for a frame as it arrives.
    if current then return Actions.mine(current,"autopilot") and (routeAction(current) or Outdoors.stopAction(current)) end
    -- Native motion can outlive the queued walk by a frame at completion or path failure.
    if state.phase == "travelling" or state.phase == "bed" or state.phase == "kitchen" or state.phase == "firstaid" then
        for _, action in ipairs(state.pending or {}) do
            if routeAction(action) and (action.secondNatureFinished or action.secondNatureStopped) then return true end
        end
    end
    return false
end

-- Nearby danger passes. It suspends a job; it does not end it. This is the
-- strict reading, for starting to train: nothing at all may be wrong.
function Controller.threat(player)
    local level,reason=Recovery.danger(player)
    if level~="clear" then return reason end
    if player:getBodyDamage():getNumPartsBleeding()>0 then return "the survivor is bleeding" end
end

local function threatened(player)
    local threat=Controller.threat(player)
    return threat and ("Not while "..threat..".") or nil
end

-- For a menu being built: what would still be true after the click. Opening
-- that menu holds the aim button, so momentary input says nothing.
function Controller.lastingDanger(player)
    if player:isDead() then return "The survivor is dead." end
    if player:getVehicle() then return "Leave the vehicle first." end
    if not player:getSquare() then return "The survivor's area is not loaded." end
    if player:isDraggingCorpse() then return "Put the corpse down first." end
    return threatened(player)
end

unsafeReason = function(player, state)
    if state and state.trainingStopReason then return state.trainingStopReason end
    if player:isDead() then return "Stopped because the survivor died." end
    if player:getVehicle() then return "Stopped because you entered a vehicle." end
    if not player:getSquare() then return "Stopped because the survivor has no loaded square." end
    if playerRunIntent(player) then return "Cancelled because you started running." end
    if player:pressedCancelAction() and not (state and state.uiCancelHeld) then return "Cancelled by your input." end
    if player:isAttacking() then return "Stopped because you started attacking." end
    if state and state.active then
        local Yield=require "SecondNature/Autopilot/ActionYield"
        local walked=state.walkTakenOver or player:pressedMovement(false)
        local foreignMove=Yield.foreignMoving(player,queueFor(player))
        if walked or foreignMove then
            Yield.rememberPosition(state,player)
            state.parkedTrip=nil
            if state.excursion then
                -- The player or a real foreign job took over movement. Do
                -- not pull them back to an old location after it finishes.
                state.excursion=nil
                state.walkTakenOver=true
            end
        elseif Yield.leftArea(state, player, excursionMotion(player, state)) then
            return "Cancelled because you moved unexpectedly or changed floor."
        end
    elseif player:isPlayerMoving() and (player:pressedMovement(false) or not Actions.nativeBusy(Body.of(player))) then
        return "Stop moving before training."
    end
    -- The right button both aims and opens every menu. A click is not combat,
    -- whichever of the two the game reports first; holding it is.
    local inspecting = Presence.attending(Body.of(player)) and Presence.menuOpen(Body.of(player))
    if state then state.contextVisible = inspecting end
    if (player:isAiming() and not Runner.ownWalk(state)) or (player:pressedAim() and not inspecting and not (state and state.inspectingUI)) then
        if not state then return "Stop aiming before starting training." end
        local now = Clock.wallMs()
        if not state.aimStarted or now < state.aimStarted then state.aimStarted = now end
        if now - state.aimStarted >= 500 then return aimStopMessage end
    elseif state then state.aimStarted = nil end
    if player:isDraggingCorpse() then return "Stop dragging the corpse before training." end
    if not (state and state.active) then return threatened(player) end
end

-- A glimpse of a zombie through a window used to end a run that takes days.
-- Training now waits it out, exactly as Recovery always did.
local threatQuietMs = 10000
function Controller.threatYields(player,state,now)
    local level,reason=Recovery.readGuard(player,state)
    if level~="clear" then
        state.threatAt=level~="bleeding" and now or nil
        if level=="engaged" or Recovery.optionalWork(player,state) or Actions.foreign(Body.of(player),"autopilot") then
            Controller.pauseRecovery(player,state,"Paused: "..reason..". Continues when it is safe.","recovery-danger")
            return true
        end
        -- Holding still is no reason to starve: survival care goes on from here.
        return false
    end
    if state.threatAt and now>=state.threatAt and now-state.threatAt<threatQuietMs then
        state.guard={level="settling",reason="danger has only just passed"}
    else state.threatAt=nil end
    return false
end

-- Recovery is ordinarily background help, not a claim on the character.
-- Separate a real request to end it from a temporary reason not to act.
function Controller.recoveryInterruption(player,state,queue)
    if state.trainingStopReason then return state.trainingStopReason,"stop" end
    if player:isDead() then return "Stopped because the survivor died.","stop" end
    local priorContext=state.contextVisible
    state.contextVisible=Presence.attending(Body.of(player)) and Presence.menuOpen(Body.of(player))
    local now=Clock.wallMs()
    local unattended=state.mode=="recovery" and Recovery.away(player) and Presence.quietMs(Body.of(player))>=Tune.takeOverQuietMs
    if unattended or (state.mode=="treat" and (state.contextVisible or state.inspectingUI) and Recovery.away(player)
            and (Needs.level(player,"water")>=3 or Needs.level(player,"food")>=3 or state.guard and state.guard.level=="bleeding")) then
        state.contextVisible,state.inspectingUI=false,nil
    end
    if player:pressedCancelAction() then
        if priorContext or state.contextVisible or Presence.menuOpen(Body.of(player)) then state.uiCancelHeld=true end
        -- Escape also opens the game's own menu. It means "not now", never
        -- "stop looking after this survivor".
        if not state.uiCancelHeld then return "Cancelled by your input. Autopilot stays on.","manual-input" end
    end

    local square=player:getSquare()
    local walking
    if square then
        local Yield=require "SecondNature/Autopilot/ActionYield"
        local ownWalk=excursionMotion(player,state)
        local queuedWalk=unattended and Yield.foreignMoving(player,queue)
        walking=player:pressedMovement(true) or state.walkTakenOver or (player:isPlayerMoving() and not ownWalk and not queuedWalk)
            or Yield.leftArea(state,player,ownWalk or queuedWalk)
        if walking then
            Yield.rememberPosition(state,player)
            state.excursion,state.walkTakenOver,state.parkedTrip,state.closing=nil,nil,nil,nil
        end
    else
        state.motionZ=nil
    end

    state.guard=nil
    local level,unsafe
    if not square then level,unsafe="engaged","the survivor's area is not loaded"
    else level,unsafe=Recovery.readGuard(player,state) end
    local clock=Clock.wallMs()
    -- Chased on the way back in with nobody at the controls: the way in is the way out of it (and the door shut behind
    -- is the best the survivor has). Not on fire, and not while the player is here to take over.
    local trip=state.excursion or state.parkedTrip
    local fleeing=level=="engaged" and trip and trip.outdoor and (trip.stage=="homebound" or trip.stage=="resume-home")
        and Recovery.away(player) and not player:isOnFire()
    local windowTrip=state.guard and state.guard.window and state.excursion and not state.excursion.outdoor
    if (level=="engaged" and not fleeing) or state.guard and not windowTrip and Recovery.optionalWork(player,state) then
        Recovery.parkTrip(state)
        -- Held briefly: a chase reads engaged on one tick and clear on the next.
        state.dangerHeld={untilMs=clock+3000,text="Autopilot paused: "..unsafe.."."}
        return state.dangerHeld.text, "recovery-danger"
    end
    local held=state.dangerHeld
    if held and (not walking or clock>=held.untilMs or clock<held.untilMs-3000) then state.dangerHeld,held=nil,nil end
    if walking and held then return held.text,"recovery-danger" end
    if walking then return "Autopilot is waiting for your movement to settle.","walking" end
    if (player:isAiming() and not Runner.ownWalk(state)) or (player:pressedAim() and not state.contextVisible and not state.inspectingUI) then
        return "Autopilot is waiting for you to stop aiming.","manual-input"
    end
    if player:isAttacking() then return "Autopilot is waiting for your attacks to finish.","manual-input" end
    if player:isDraggingCorpse() then return "Autopilot is waiting for you to finish moving the corpse.","manual-input" end
    if state.uiCancelHeld then return "Autopilot is waiting while you close the map, menu or dialog.","inspection-open" end
end

function Controller.recoveryNativeStop(player,state,queue,action,original,...)
    local now=Clock.wallMs()
    action.secondNatureNativeStoppedAt=now
    MaskRestore.observe(player,state.maskRestore,queue)
    sampleInspection(player,state,queue,now)
    local reason,cause=Controller.recoveryInterruption(player,state,queue)
    if cause=="stop" then state.trainingStopReason=reason
    elseif reason then state.recoveryInterrupted={reason=reason,cause=cause}
    else
        local trip=state.excursion
        if trip and state.phase=="travelling" then
            if routeAction(action) and RouteOutcome.failed(action) then
                if trip.homeWalk==action then recordHomeStop(player,state,action)
                elseif trip.stage=="outbound" then trip.outboundFailed=true end
            else
                -- No known path failure or intentional Stop. Do not restart a
                -- walk we can't account for, but keep Recovery available.
                state.excursion=nil
                state.recoveryInterrupted={reason="Autopilot is waiting for the interrupted walk to settle.",cause="settling-action"}
            end
        end
    end
    -- Diet, paperwork, and posture actions can also receive native stops.
    -- Preserve other work, including a successor appended inside stock stop.
    return Actions.nativeStop(Body.of(player),"autopilot",action,original,...)
end

local wellnessDisabled = "Lifestyle Wellness is disabled in this world."
local function available(player, mode)
    if mode == "treat" then return true end
    -- Autopilot needs nothing from Lifestyle; without it there is nothing more to wait for.
    if mode == "recovery" and not Tiers.lifestylePresent() then return true end
    if not Tiers.wellnessEnabled() and mode ~= "recovery" then
        return false, wellnessDisabled
    end
    local data = player:getModData()
    local options = ZenWellnessContextMenu and ZenWellnessContextMenu.Options
    if not options or not options.Meditation or not options.Meditation.canPerform or not options.Meditation.onAction
            or not options.Yoga or not options.Yoga.canPerform or not options.Yoga.onAction
            or not HiddenSkills or not HiddenSkills.getSkill or not Perks or not Perks.Meditation then
        return false, "Yoga and Meditation need Lifestyle: Hobbies with Wellness enabled."
    end
    if not data.LSMoodles or not data.LSMoodles.Embarrassed or not data.LSMoodles.MindfulState
            or not data.LSMoodles.WasTaughtSkill or not data.LSMoodles.Zen then
        return false, "Waiting for Lifestyle to initialize this survivor. Try starting again in a moment."
    end
    return true
end

local lifestyleMissing = "Yoga and Meditation need Lifestyle: Hobbies."
local function yogaGate(player)
    if not Tiers.lifestylePresent() then return false, lifestyleMissing end
    if not Tiers.wellnessEnabled() then return false, wellnessDisabled end
    local blocked, message = ZenWellnessContextMenu.Options.Yoga.canPerform(player, "", nil)
    return not blocked, message
end

local function meditationGate(player)
    if not Tiers.lifestylePresent() then return {ready=false, kind="blocked", reason=lifestyleMissing} end
    if not Tiers.wellnessEnabled() then return {ready=false, kind="blocked", reason=wellnessDisabled} end
    local blocked, message = ZenWellnessContextMenu.Options.Meditation.canPerform(player, "", nil)
    if not blocked then return {ready=true, kind="ready"} end
    local bored=getText("ContextMenu_Meditate_Bored")
    return {ready=false,reason=message,kind=(message==bored or message==" <RED>"..bored) and "boredom" or "blocked"}
end

local function yogaAdmission(player)
    local ready, message=yogaGate(player)
    if ready then return {ready=true,kind="ready"} end
    local kind=message==getText("Tooltip_Action_Exhausted") and "endurance"
        or message==getText("ContextMenu_Embarrassed") and "embarrassment"
        or message==getText("Tooltip_Yoga_MissingMat") and "mat" or "blocked"
    return {ready=false,reason=message,kind=kind,temporary=kind=="endurance" or kind=="embarrassment"}
end

local function leaveFurniture(player, state)
    if player:getModData().IsSittingOnSeat then
        setPhase(state, "seated", "Waiting for your seat activity to end. Stand up normally if needed.")
        return false
    end
    if not player:isSittingOnFurniture() then return true end
    if state.furnitureAttempted then
        Controller.giveUp(player, "Could not get up from the furniture. Stand up normally and try again.")
    else
        state.furnitureAttempted = true
        ownBatch(player, state, "standing", "Getting up from the furniture before training.", function()
            ISTimedActionQueue.add(ISWaitWhileGettingUp:new(player))
        end)
    end
    return false
end

local function sit(player, state)
    if not leaveFurniture(player, state) then return false end
    state.furnitureAttempted = nil
    if player:isSitOnGround() then return true end
    if state.phase ~= "sitting" then
        player:reportEvent("EventSitOnGround")
        state.postureStarted = Clock.wallMs()
        setPhase(state, "sitting", "Sitting down for recovery or meditation.")
    elseif Clock.wallMs() - state.postureStarted > 15000 then
        Controller.postureFailed(player, state, "Could not sit down here. Choose clear ground and start again.")
    end
    return false
end

-- A tile that will not take a posture ends a training run, which has a spot of
-- its own. Recovery has none: it keeps watching and tries again later.
function Controller.postureFailed(player,state,message)
    if not state.recovery then Controller.stop(player,message); return end
    log:event("posture.failed", {"reason", message}, player)
    local now=Clock.wallMs()
    state.practiceCare,state.practiceCareNext,state.postureRetryAt=nil,now+120000,now+60000
    local goal=state.recoveryTier
    -- Built ahead of need: it rests like any refusal, or it would sit and fail again at once.
    if goal and goal.prepare then Controller.endRecoveryTier(state,goal,now,"failed",message) end
    state.recoveryTier=nil
    setPhase(state,"recovery-idle","Could not change posture here. Autopilot keeps watching.")
end

local function stand(player, state, message)
    local now = Clock.wallMs()
    local gettingUp = player.isGettingUp and player:isGettingUp()
    if gettingUp then
        -- The stock stand action can complete before PlayerGetUpState exits.
        -- Lifestyle's timed action must not contend with that animation.
        state.standTransitionSince = state.standTransitionSince or now
        state.standStableSince = nil
        if now - state.standTransitionSince > 15000 then
            Controller.postureFailed(player, state, "Could not finish standing up. Move to clear ground and start again.")
        else
            setPhase(state, "standing", "Waiting for the game to finish standing up.")
        end
        state.postureSettling=now
        return false
    end
    if state.standTransitionSince then
        if not player:isSitting() then
            state.standStableSince = state.standStableSince or now
            if now - state.standStableSince < 120 then state.postureSettling=now; return false end
        end
        state.standTransitionSince, state.standStableSince = nil, nil
    end
    if not message then
        local seated=player:isSitting() or player:isSitOnGround() or player:isSittingOnFurniture()
        local recent=state.yogaStandCompletedAt
        if recent and seated and now-recent>=750 then
            state.yogaStandCompletedAt=nil
            recent=nil
            state.yogaPostureBounces=1+(state.yogaPostureBounces or 0)
        end
        local repeated=(state.yogaPostureBounces or 0)>=2
        if recent or repeated then
            if seated then state.standStableSince=nil
            else state.standStableSince=state.standStableSince or now end
            local settled=state.standStableSince and now-state.standStableSince>=(repeated and 500 or 180)
            if not settled and (not seated or repeated or now-recent<750) then
                setPhase(state,repeated and "recovering" or "standing",
                    repeated and "Yoga is waiting for a stable standing posture. Stand normally when ready."
                    or "Waiting for the standing posture to settle before Yoga.")
                -- A settling moment holds the tick; waiting for the player to stand does not.
                if not repeated then state.postureSettling=now end
                return false
            end
            state.yogaStandCompletedAt,state.standStableSince=nil,nil
        end
        if player:isSitOnGround() and not player:isSitting() then
            setPhase(state,"recovering","Waiting for the game's floor-sitting and standing states to agree before Yoga.")
            return false
        end
    end
    if not leaveFurniture(player, state) then return false end
    state.furnitureAttempted = nil
    if not player:isSitting() and (message or not player:isSitOnGround()) then return true end
    ownBatch(player, state, "standing", message or "Standing up for yoga.", function()
        local action=ISWaitWhileGettingUp:new(player)
        if not message then action.secondNatureYogaStand=true end
        ISTimedActionQueue.add(action)
    end)
    return false
end

local function restForYoga(player, state, reason)
    if sit(player, state) then
        setPhase(state, "resting", "Resting until Lifestyle's endurance requirement for yoga is met.", gateCode("yoga"), reason)
    end
end

local function resetSupply(state)
    if state.fluidSupply then
        for _, loan in ipairs(state.fluidSupply.loans) do loan.defer = nil end
    end
    state.fluidSupply = nil
    state.supplyItem, state.supplyKind, state.supplyLoan, state.supplySource = nil, nil, nil, nil
    state.supplyStop = nil
    state.supplyBaseline, state.awaitSupplyUntil, state.preparation, state.supplyGoal = nil, nil, nil, nil
    state.dietEating = nil
end

local function yieldToPlayer(player, state, unexplained, walking, settling, pauseReason, pauseCause)
    local cause=pauseCause or walking and "walking" or state.inspectingUI and "inspection-open"
        or unexplained and "interrupted" or settling and "settling-action" or "current-action"
    -- The player or danger took over: their time is not Autopilot's to carry on.
    state.idleCarry=nil
    local entering = not state.yielding
    if entering then
        Controller.count(state,"yields")
        state.yieldedAt=Clock.wallMs()
        if cause=="walking" or cause=="manual-input" then Controller.noteTakeover(state,state.yieldedAt) end
        log:event("yield", {"cause", cause, "reason", pauseReason, "phase", state.phase, "unexplained", unexplained or nil, "walking", walking or nil, "trip", state.excursion and state.excursion.stage, "practice", state.trainingKind, "lostCount", state.unknownPauses, "queue", Describe.queue(player)}, player)
        local tier=state.tierGoal or state.turnTier
        if tier then tier.head,tier.sampleAt,tier.waitAt=nil,nil,nil end
        local strict=state.recoveryTier
        if strict then strict.head,strict.sampleAt,strict.launchAt=nil,nil,nil end
        if not unexplained and not walking and state.cooperativePending then
            countOpportunity(player,state,state.cooperativePending.opportunity)
        end
        yieldPractice(player,state,not unexplained and not walking)
        state.yielding = true
        if state.practiceCare then state.practiceCareNext=Clock.wallMs()+120000 end
        Controller.closeStudy(player,state,Clock.wallMs(),"yield")
        for _, loan in ipairs(state.loans) do loan.interference = true; if not loan.held then loan.defer = nil end end
        Supplies.finishLoan(player, state.supplyLoan)
        PainCare.detach(player, state, Clock.wallMs())
        resetSupply(state)
        state.collectingItem, state.contextInterrupted, state.travelScan = nil, nil, nil
        Controller.refundBridgeSession(player,state,state.practiceCare)
        state.lifestyleCourse, state.lifestylePickup, state.lifestyleScan, state.practiceCare, state.mindfulnessWatch = nil, nil, nil, nil, nil
        state.utilityTierRetry=nil
        if state.hungerAid and not state.hungerAid.failed then state.hungerAid=nil end -- discard ambiguous player-work baselines
        state.furnitureAttempted, state.cycleUntil, state.cooperativePending = nil, nil, nil
        state.standTransitionSince, state.standStableSince = nil, nil
        state.careNeeds = {}
        -- Keep the exact way home and any real failure budget, never the old
        -- care target, item or portion. A failed walk is retained as read-only
        -- evidence of the draining Java handle, not an action to replay.
        local trip = state.excursion
        state.bedTry, state.aidTry, state.dressTry = nil, nil, nil
        if trip and trip.egressPlan then
            state.excursion=nil
        elseif trip then
            if trip.outboundFailed then
                Controller.forgetScoutStop(state,trip.target)
                Controller.rejectScoutPath(state,trip,Clock.wallMs(),"native-failed-before-yield")
            end
            Controller.scoutTrace(player,state,trip,"yield",cause or "other-action")
            state.excursion = {origin=trip.origin, stage="resume-home", homeFailures=trip.homeFailures,
                homeRetrySince=trip.homeRetrySince, homeFailedWalk=trip.homeFailedWalk,
                homeStopRecorded=trip.homeStopRecorded, traceId=trip.traceId,
                traceSource=trip.traceSource, traceStock=trip.traceStock, traceKey=trip.traceKey,
                traceKind=trip.kind or trip.traceKind}
        end
        Nearby.invalidate(player)
        if state.active then
            if state.recovery then
                setPhase(state,cause=="recovery-danger" and "recovery-paused" or "manual",
                    pauseReason or "Waiting for your action. Autopilot stays on in the background.",cause)
            else
                setPhase(state, cause=="recovery-danger" and "recovery-paused" or "manual", pauseReason
                    or unexplained and "Training was interrupted. Checking before resuming."
                    or "Waiting for your action. Training will resume when you are ready.", cause)
            end
        end
    elseif state.active and (pauseReason or state.phase=="recovery-paused" or state.recovery and state.pauseNotice) then
        setPhase(state,cause=="recovery-danger" and "recovery-paused" or "manual", pauseReason
            or state.recovery and "Waiting for your action. Autopilot stays on in the background."
            or "Waiting for your action. Training will resume when you are ready.",cause)
    elseif state.active and state.phase=="manual" then
        Decisions.transition(state,"manual",cause)
    end
    state.pauseNotice=pauseReason
    state.idleSince = nil
    if entering or state.pending or state.releasePending then clearOwned(player, state) end
end

-- A player who keeps taking over is busy. Coming back three quarters of a second
-- later each time fights them; wait longer the more often it happens.
local takeoverWindowMs = 30000
function Controller.noteTakeover(state,now)
    local recent={}
    for _,at in ipairs(state.takeovers or {}) do if now>=at and now-at<takeoverWindowMs then recent[#recent+1]=at end end
    recent[#recent+1]=now
    state.takeovers=recent
end

function Controller.takeoverQuietMs(state,now)
    local count=0
    for _,at in ipairs(state.takeovers or {}) do if now>=at and now-at<takeoverWindowMs then count=count+1 end end
    return count>=5 and 8000 or count>=3 and 3000 or 0
end

function Controller.pauseRecovery(player,state,reason,cause)
    -- The normal poll's dose observation is below this early return. Apply
    -- the same foreign-pill veto before yielding can detach a dose receipt.
    local now=Clock.wallMs()
    PainCare.observeForeign(player,state,queueFor(player),now)
    PainCare.observe(player,state,now)
    state.careHandoff,state.careWait,state.careReleaseSince=nil,nil,nil
    state.closing=nil -- a cleanup walk is not carried on after the player stepped in (it is begun afresh later)
    yieldToPlayer(player,state,false,cause=="walking",false,reason,cause)
end

function Controller.recoveryYields(player,state,queue)
    local reason,cause=Controller.recoveryInterruption(player,state,queue)
    local interrupted=state.recoveryInterrupted
    state.recoveryInterrupted=nil
    if not reason and interrupted then reason,cause=interrupted.reason,interrupted.cause end
    if not reason then return false end
    if state.mode=="treat" then
        -- A one-off First aid job ends when the player takes over. Danger close
        -- by, or a game window open, it waits like Autopilot, but not for long.
        local now=Clock.wallMs()
        if cause=="stop" then Controller.stop(player,reason)
        elseif cause=="manual-input" or cause=="walking" then Controller.stop(player,"First aid stopped: you took over.","manual")
        else
            state.treatHeld=state.treatHeld or now
            if now<state.treatHeld or now-state.treatHeld>=60000 then
                Controller.stop(player,"First aid stopped: "..((reason or ""):gsub("^Autopilot[^:]*:%s*","")),cause)
            else Controller.pauseRecovery(player,state,(reason or ""):gsub("Autopilot","First aid"),cause) end
        end
        return true
    end
    if cause=="stop" then Controller.stop(player,reason)
    else Controller.pauseRecovery(player,state,reason,cause) end
    return true
end

local function fluidSourceKey(source)
    return source.worldSource and source.worldSource.object or source.item:getID()
end

local function abandonFluid(state, message, rejectedKey)
    local flow = state.fluidSupply
    if flow then state.rejected[rejectedKey or fluidSourceKey(flow.source)] = Clock.wallMs() + 60000 end
    state.fluidNotice = message
    state.supplyMissingReason = message
    state.pending = nil
    resetSupply(state)
    return false
end

local function currentFluidSource(player, source)
    if source.worldSource then
        local world, reason = WaterSources.inspect(player, source.worldSource.object, source.worldSource.part)
        if not world then return nil, reason or "The bulk liquid is no longer safe or reachable." end
        return {worldSource = world, item = world.item, owned = false, description = world.description}
    end
    local item = Supplies.inventoryItem(player, source.item)
    if not item or item:getContainer() ~= player:getInventory() then return nil, "The bulk liquid could not be collected." end
    return {item = item, owned = true, description = Consumables.inspect(player, item)}
end

local function queueFluidTransfer(player, state)
    local flow = state.fluidSupply
    if flow.source.worldSource and not (state.collectNearby or Options.searchNearby() or state.excursion ~= nil) then
        return abandonFluid(state, "Nearby collection was disabled before the liquid transfer.")
    end
    local source, reason = currentFluidSource(player, flow.source)
    if not source then return abandonFluid(state, reason) end
    local vessel = Supplies.inventoryItem(player, flow.vessel.item)
    if not vessel or vessel:getContainer() ~= player:getInventory() then
        return abandonFluid(state, "The drinking vessel could not be collected.", flow.vessel.item:getID())
    end
    local candidate, unavailable = Supplies.transferPlan(player, source, {item = vessel, owned = true}, flow.kind)
    if not candidate then return abandonFluid(state, unavailable or "The liquid can no longer be transferred into this vessel.") end
    local sourceFluid = source.description.fluid
    local targetFluid = Fluids.container(vessel)
    flow.source, flow.vessel.item = source, vessel
    if state.supplyStop then
        flow.sourceAmountBefore, flow.vesselAmountBefore = sourceFluid:getAmount(), targetFluid:getAmount()
    end
    flow.before = {hunger = stat(player, "HUNGER"), thirst = stat(player, "THIRST")}
    flow.phase = "transferring"
    local queued = ownBatch(player, state, "transferring", "Pouring the needed liquid into a drinking vessel.", function()
        local used, failure = Fluids.transfer(player, sourceFluid, targetFluid, candidate.transfer.amount, function()
            if source.worldSource and not (state.collectNearby or Options.searchNearby() or state.excursion ~= nil) then return false end
            local target = Supplies.inventoryItem(player, vessel)
            if not target or target:getContainer() ~= player:getInventory() or Fluids.container(target) ~= targetFluid then return false end
            local current = currentFluidSource(player, source)
            return current and current.description.fluid == sourceFluid
        end)
        if not used then reason = failure end
    end)
    if not queued then return abandonFluid(state, reason or "The native liquid transfer could not start.") end
    return true
end

local function beginFluidSupply(player, state, transfer)
    local flow = {source = transfer.source, vessel = transfer.vessel, kind = transfer.kind,
        loans = {}, phase = "collecting"}
    state.fluidSupply, state.fluidNotice = flow, nil
    state.supplyItem, state.supplyLoan, state.supplySource, state.collectingItem = nil, nil, nil, nil
    state.supplyKind, state.supplyBaseline = flow.kind, nil
    local items = {}
    if not flow.source.worldSource then items[#items + 1] = flow.source.item end
    items[#items + 1] = flow.vessel.item
    local collecting, guardedSource = {}
    for _, item in ipairs(items) do
        local loan = loanFor(player, state, item)
        if loan then
            loan.defer = true
            flow.loans[#flow.loans + 1] = loan
            if item:getID() == flow.vessel.item:getID() then flow.vesselLoan = loan end
            if state.supplyStop and item==flow.source.item then guardedSource=loan end
        end
        if item:getContainer() ~= player:getInventory() then collecting[#collecting + 1] = item end
    end
    if #collecting == 0 then return queueFluidTransfer(player, state) end
    if not ownBatch(player, state, "collecting", "Collecting the bulk liquid and empty drinking vessel as needed.", function()
        for _, item in ipairs(collecting) do
            Supplies.transfer(player,item,item==flow.source.item and guardedSource or nil)
        end
    end) then return abandonFluid(state, "Make room to collect the liquid or its drinking vessel.") end
    return true
end

local function finishFluidPreparation(player, state, failed, now)
    local flow = state.fluidSupply
    if flow.phase == "collecting" then
        if queueFluidTransfer(player, state) then return "pending" end
        return "finished"
    end
    local vessel = Supplies.inventoryItem(player, flow.vessel.item)
    if not vessel then
        abandonFluid(state, "The filled drinking vessel is no longer in your inventory.", flow.vessel.item:getID())
        return "finished"
    end
    local fluid = Fluids.container(vessel)
    local safe, reason
    if fluid then safe, reason = Fluids.safe(fluid) end
    if not safe then
        abandonFluid(state, reason or "The filled vessel is unsafe; its contents were preserved instead of consumed.", vessel:getID())
        return "finished"
    end
    local need = stat(player, flow.kind == "food" and "HUNGER" or "THIRST")
    if need <= Consumables.restoredThreshold then
        state.failures = 0
        state.pending = nil
        resetSupply(state)
        return "finished"
    end
    if fluid:isEmpty() then
        local before = flow.kind == "food" and flow.before.hunger or flow.before.thirst
        if need < before then
            state.failures = 0
            state.pending = nil
            resetSupply(state)
        elseif not failed and now < (flow.awaitUntil or now + 3000) then
            flow.awaitUntil = flow.awaitUntil or now + 3000
            return "pending"
        else abandonFluid(state, "The game did not confirm usable liquid in the drinking vessel.") end
        return state.fluidSupply and "pending" or "finished"
    end
    local description = Consumables.inspect(player, vessel)
    if not description[flow.kind] or description.needsOpening or description.needsVessel then
        abandonFluid(state, description.reason or "The filled vessel cannot restore the required need.", vessel:getID())
        return "finished"
    end
    if state.supplyStop and not failed and flow.sourceAmountBefore and flow.vesselAmountBefore then
        local donor=flow.source.description.fluid
        flow.verifiedStop=donor and donor:getAmount()<flow.sourceAmountBefore
            and fluid:getAmount()>flow.vesselAmountBefore
    end
    flow.phase, state.pending = "using", nil
    return "consume", vessel, flow.vesselLoan
end

local function wantsPainCare(player, state, now)
    local wanted, reason = PainCare.wanted(player, state, now)
    if reason then
        state.painNotice, state.painNoticeUntil = reason, nil
    elseif not wanted and (not state.painNoticeUntil or now >= state.painNoticeUntil) then
        state.painNotice = nil
    end
    return wanted
end

local function usePainkiller(player, state, item, loan)
    local now = Clock.wallMs()
    local permitted = Supplies.painLoanAllowed(player, loan, state.collectNearby or Options.searchNearby())
    if not wantsPainCare(player, state, now) or not PainCare.eligible(item) or not permitted then
        if not permitted then state.painNotice = "Borrowed Painkillers are no longer permitted; returning them if possible." end
        if loan then loan.defer = nil end
        resetSupply(state)
        return false
    end
    state.supplyItem, state.supplyKind, state.supplyLoan = item, "pain", loan
    if loan then loan.defer = true end
    Supplies.watchLoan(player, loan, item)
    local started, reason
    local queued = ownBatch(player, state, "paincare", "Taking one dose of stock Painkillers.", function()
        started, reason = PainCare.queue(player, state, item, now)
    end)
    if not started then state.painNotice = reason or "The game did not start pain relief." end
    if queued then return true end
    -- No native action was added. Never claim a dose, or retry an ambiguous
    -- submission: PainCare keeps a distinct guard for each survivor.
    state.painNextScan, state.pending = now + 5000, nil
    if loan then loan.defer = nil end
    resetSupply(state)
    return false
end

-- The scouted original gets a state-sensitive veto when the leg settles.
-- Do not leave a separate unconditional item-ID rejection that defeats refill.
function Controller.scoutIntakeTrace(player,state,event,reason,detail)
    local trip=state.excursion
    local intake=trip and trip.intake
    log:event("supply."..event, {"kind", state.supplyKind or intake and intake.kind, "reason", reason, "leg", trip and trip.traceId, "item", Describe.item(state.supplyItem or intake and intake.item), "detail", detail}, player)
end

-- The candidates that were weighed, the winner, and why the rest lost.
function Controller.traceChoice(player,state,kind,entry,explain,collect)
    if not explain then return end
    local item=entry and (entry.item or entry.transfer and entry.transfer.source.item)
    local chosen=entry and (item and Describe.item(item) or entry.source and Describe.object(entry.source.object)) or "none"
    local considered=table.concat(explain,"; ")
    log:change("supply.choice."..kind, chosen..considered, {"kind", kind, "collect", collect, "trip", state.excursion and state.excursion.stage, "chosen", chosen, "via", entry and (entry.source and "drink-in-place" or entry.transfer and "pour-into-vessel" or "carry-and-use"), "utility", entry and entry.plan and entry.plan.utility, "portion", entry and entry.plan and entry.plan.fraction, "candidates", #explain, "considered", considered~="" and considered or nil}, player)
end

function Controller.scoutOwnsIntake(state,item)
    local intake=state.excursion and state.excursion.intake
    return intake and item and intake.item:getID()==item:getID()
end

local function useSupply(player, state, kind, item, loan)
    if kind == "pain" then return usePainkiller(player, state, item, loan) end
    local descriptor = Consumables.inspect(player, item, not state.carriedOnly and (state.collectNearby or Options.searchNearby() or state.excursion ~= nil))
    if kind ~= "literature" and not descriptor[kind] then
        if not Controller.scoutOwnsIntake(state,item) then state.rejected[item:getID()] = Clock.wallMs() + 60000 end
        state.supplyMissingReason = descriptor.reason or "This supply is no longer usable."
        Controller.scoutIntakeTrace(player,state,"stock-invalid","ineligible-after-pickup",Supplies.scoutIntakeDetails(item))
        if loan then loan.defer = nil end
        resetSupply(state)
        return false
    end
    state.supplyItem, state.supplyKind, state.supplyLoan = item, kind, loan
    if loan then loan.defer = true end
    local queued
    if kind ~= "literature" and descriptor.needsVessel and not descriptor.needsOpening then
        local candidate, reason = Supplies.chooseTransfer(player, {item = item, owned = true, description = descriptor}, kind,
            state.collectNearby or Options.searchNearby() or state.excursion ~= nil, state.rejected)
        if candidate then return beginFluidSupply(player, state, candidate.transfer) end
        state.fluidNotice = reason or "Bring a clean empty drinking vessel for the bulk liquid."
        if not Controller.scoutOwnsIntake(state,item) then state.rejected[item:getID()] = Clock.wallMs() + 60000 end
        Controller.scoutIntakeTrace(player,state,"stock-invalid","no-compatible-drinking-vessel")
        if loan then loan.defer = nil end
        resetSupply(state)
        return false
    elseif kind ~= "literature" and descriptor.needsOpening then
        local tools = {}
        for _, tool in ipairs(descriptor.returnItems) do
            local borrowed = loanFor(player, state, tool)
            if borrowed then borrowed.defer = true; tools[#tools + 1] = borrowed end
        end
        state.preparation = {item = item, descriptor = descriptor, before = Supplies.inventoryIDs(player), loan = loan, kind = kind, tools = tools}
        queued = ownBatch(player, state, "preparing", "Opening " .. Name.of(item, "item") .. " with the game's available tools.", function()
            Consumables.prepare(player, item, descriptor)
        end)
    else
        local baseline = {hunger = stat(player, "HUNGER"), calories = player:getNutrition():getCalories(),
            thirst = stat(player, "THIRST"), boredom = stat(player, "BOREDOM")}
        state.supplyBaseline = baseline
        Supplies.watchLoan(player, loan, item)
        if kind == "literature" then
            queued = ownBatch(player, state, "reading", "Reading " .. Name.of(item, "item") .. " to relieve boredom.", function()
                local action=ISReadABook:new(player, item)
                baseline.action=action
                ISTimedActionQueue.add(action)
            end)
        else
            Controller.scoutIntakeTrace(player,state,"intake-requested","native-action",
                Supplies.scoutIntakeDetails(item).." thirstBefore="..state.supplyBaseline.thirst.." hungerBefore="..state.supplyBaseline.hunger)
            queued = ownBatch(player, state, kind == "food" and "eating" or "drinking", "Using " .. Name.of(item, "item") .. ".", function()
                local _, goal, action = Consumables.consume(player, item, kind)
                if state.supplyBaseline==baseline and type(goal) == "table" then
                    state.supplyGoal, baseline.action = goal, action
                end
            end)
        end
    end
    if not queued then
        Controller.scoutIntakeTrace(player,state,"intake-not-started","no-native-action-queued")
        if state.excursion and state.excursion.intake then
            if loan then loan.defer=nil end
            for _, tool in ipairs(state.preparation and state.preparation.tools or {}) do tool.defer=nil end
            state.pending=nil
            resetSupply(state)
            return false
        end
        state.rejected[item:getID()]=Clock.wallMs()+60000
        if kind=="food" or kind=="water" then Supplies.rejectScoutIntake(state.rejected,item,kind,true) end
        Controller.giveUp(player, "The game could not start using " .. Name.of(item, "item") .. ". Check its tools and action requirements.")
    end
    return true
end

local function sameSquare(a, b)
    return a and b and a:getX() == b:getX() and a:getY() == b:getY() and a:getZ() == b:getZ()
end

local function atOrigin(square, origin)
    return square and origin and square:getX() == origin.x and square:getY() == origin.y and square:getZ() == origin.z
end

local function rememberOrigin(player, square)
    local origin = {x=square:getX(), y=square:getY(), z=square:getZ()}
    -- Preserve only a real foot position strictly inside this same tile.
    -- A furniture pose or stair elevation is not known walkable ground.
    if not player:isSittingOnFurniture() and not player:getModData().IsSittingOnSeat
            and player:getZ() == origin.z then
        local x, y = player:getX(), player:getY()
        if x > origin.x and x < origin.x + 1 and y > origin.y and y < origin.y + 1
                and (math.abs(x - origin.x - 0.5) > 0.001 or math.abs(y - origin.y - 0.5) > 0.001) then
            origin.pointX, origin.pointY = x, y
        end
    end
    return origin
end

local function resolveOrigin(origin)
    local cell = getCell()
    local square = origin and cell and cell:getGridSquare(origin.x, origin.y, origin.z)
    return atOrigin(square, origin) and square or nil
end

-- Log once per route transition, not on the update tick. All values are
-- observations; an unreplicated list still does not prove a container empty.
function Controller.scoutTrace(player,state,trip,event,reason)
    local target,origin=trip.target,trip.origin
    local now=Clock.wallMs()
    if not trip.traceId then
        state.scoutTraceSerial=(state.scoutTraceSerial or 0)+1
        trip.traceId=state.scoutTraceSerial
        trip.traceAt=now
        Controller.count(state,"trips")
    end
    if event=="outbound-failed" or event=="inspect-ended" or event=="care-unconfirmed" then
        Controller.count(state,"tripsFailed")
        Controller.noteBlindTrip(player,state,trip,now)
    end
    local stock=target and (target.unknown and "unconfirmed" or target.remembered and "remembered"
        or target.container and "observed" or "fixture") or trip.traceStock or "none"
    local source=target and (target.part and "vehicle" or target.container and "container"
        or target.item and "ground" or "world") or trip.traceSource or "none"
    trip.traceSource,trip.traceStock,trip.traceKey=source,stock,target and target.key or trip.traceKey
    local x,y=player:getX(),player:getY()
    log:event("trip."..event, {"leg", trip.traceId, "stage", trip.stage, "mode", state.mode, "need", trip.kind or trip.traceKind, "needLevel", (trip.kind=="water" or trip.kind=="food") and Needs.level(player,trip.kind) or nil, "source", source, "stock", stock, "key", trip.traceKey, "reason", reason, "elapsedMs", trip.traceAt and now-trip.traceAt, "home", origin and origin.x..":"..origin.y..":"..origin.z or "unknown", "homeTiles", origin and x and y and string.format("%.1f",require("SecondNature/Core/Lang/Geom").hypot(x-origin.x-.5,y-origin.y-.5)) or nil, "target", target and Describe.target(target) or nil}, player)
end

local function vehicleTargetAvailable(player, target)
    if not target.part then return true end
    local vehicle, area = Storage.vehiclePart(target.part, target.opening ~= nil)
    return vehicle and sameSquare(area, target.square) and Find.permitted(player, area)
        and Find.permitted(player, vehicle:getSquare())
end

local function prepareScoutWalk(state)
    -- Build 42 refuses to start a native walking action above speed 2.
    if not isClient() and getGameSpeed() > 2 then
        local controls = UIManager.getSpeedControls()
        if controls then
            -- The trip's own, so a pause, danger or another trip forgets it.
            if state.excursion then state.excursion.resumeSpeed = getGameSpeed() end
            controls:SetCurrentGameSpeed(1)
        end
    end
end

-- Give back the fast-forward the walk had to interrupt, unless the player has
-- chosen a speed since. The game's rate is its multiplier; the control only
-- labels it, and setting one without the other leaves them disagreeing.
local speedMultipliers = {[2]=5, [3]=20, [4]=40}
function Controller.restoreSpeed(trip)
    local speed = trip.resumeSpeed
    local multiplier = speedMultipliers[speed]
    if not multiplier or isClient() or getGameSpeed() ~= 1 then return end
    local controls = UIManager.getSpeedControls()
    if not controls then return end
    controls:SetCurrentGameSpeed(speed)
    getGameTime():setMultiplier(multiplier)
end

function Controller.scoutedStorageAllowed(player,target)
    return Hints.liveStorage(target) and Find.permitted(player, target.square)
        and (not instanceof(target.object,"IsoThumpable") or not target.object:isLockedToCharacter(player))
end

function Controller.rejectScoutPath(state,trip,now,reason)
    state.travelRejected=state.travelRejected or {}
    if reason=="native-path-failed" then Recovery.notePath(state,trip.target,true) end
    local policy=SurvivalRoute.reject(state.travelRejected,trip.target,trip.kind,now)
    local room=(not reason or reason:find("path-failed",1,true) or reason:find("native-failed",1,true))
        and SurvivalRoute.rejectRoom(state.travelRejected,trip.target,resolveOrigin(trip.origin),now)
    log:event("trip.reject", {"need", trip.kind, "source", trip.target.key, "reason", reason or "native-path-failed", "retry", policy, "wholeRoom", room or nil}, state.player)
end

-- Reached, but no use. For an unknown container that is all there is to learn
-- until something is seen in it, which is a different candidate. A known source
-- may simply recover (a tap, a late packet), so only time is held against it.
function Controller.rejectScoutInspection(state,trip,now)
    local target=trip.target
    if not target.unknown then
        target={key=target.key,container=target.container,object=target.object,item=target.item,routeScope=target.routeScope}
    end
    return SurvivalRoute.reject(state.travelRejected,target,trip.kind,now)
end

function Controller.forgetScoutStop(state,target)
    Hints.forget(state.hints,target)
end

function Controller.abandonVehicle(player,state,now)
    local trip=state.excursion
    Controller.scoutTrace(player,state,trip,"outbound-failed","vehicle-moved-or-inaccessible")
    Controller.rejectScoutPath(state,trip,now,"vehicle-moved-or-inaccessible")
    trip.stage="care"
    state.travelScan=nil
    state.careNotice="That vehicle moved or closed. Checking other care options."
    clearOwned(player,state)
end

-- The walk to a radius-chosen target went past twice the radius: out of reach, with the reason shown.
-- On the way out: the door of the building shut behind it (decided when the survivor is out and beside it), and a car's
-- door opened from beside it (decided when the survivor is there, with the key in the pack if the alarm needs it).
-- True when it queued something or settled the trip.
function Controller.outboundStep(player,state,trip,now,failedPath)
    if failedPath then return false end
    -- Each step of the way out is taken only while the trip is still admitted (a dying survivor's yard trip is asked
    -- again here: a zombie in view or close since it was planned turns it back).
    if trip.urgent and not Outdoors.admitted(player,now,trip) then
        Controller.scoutTrace(player,state,trip,"outbound-failed","outdoors-closed")
        trip.exitStep,trip.queueRoute=nil,nil
        trip.stage="care"
        state.travelScan=nil
        state.careNotice="A zombie is close: the trip outside is called off."
        clearOwned(player,state)
        return true
    end
    if trip.exitStep then
        local step=trip.exitStep
        trip.exitStep=nil
        if step=="walk" then
            local door=Outdoors.doorBeside(player,trip.exitDoor)
            local close=door and Outdoors.closeAction(player,door)
            if close then
                trip.exitStep="close"
                if ownBatch(player,state,"travelling","Shutting the door behind it.",function() ISTimedActionQueue.add(close) end) then return true end
                trip.exitStep=nil
            end
        end
        local queueRoute=trip.queueRoute
        trip.queueRoute=nil
        if queueRoute and queueRoute() then return true end
        Controller.scoutTrace(player,state,trip,"outbound-failed","no-legal-approach")
        Controller.rejectScoutPath(state,trip,now,"no-legal-approach")
        trip.stage="care"
        state.travelScan=nil
        return true
    end
    local target=trip.target
    if target and target.part and target.opening and not trip.openTried then
        trip.openTried=true
        local vehicle=Storage.vehiclePart(target.part,true)
        if vehicle and not Storage.vehicleAccessible(player, target.part) then
            local door=target.opening.door
            local actions=Outdoors.openActions(player,vehicle,door)
            if actions and #actions>0 then
                trip.opened=trip.opened or {}
                trip.opened[#trip.opened+1]=door
                Outdoors.noteCar(player,vehicle,door)
                if ownBatch(player,state,"travelling","Opening the car from beside it.",function()
                    for _,action in ipairs(actions) do ISTimedActionQueue.add(action) end end) then return true end
            end
        end
    end
    return false
end

function Controller.abandonLongRoute(player,state,now,walked,limit)
    local trip=state.excursion
    if not trip or trip.stage~="outbound" or trip.egressPlan then return false end
    Controller.forgetScoutStop(state,trip.target)
    Controller.scoutTrace(player,state,trip,"outbound-failed",string.format("route-longer-than-its-limit walked=%.0f limit=%.0f",walked,limit))
    Controller.rejectScoutPath(state,trip,now,"route-too-long")
    trip.stage="care"
    state.travelScan=nil
    local what=trip.reachBound=="vehicle" and "the vehicle distance" or trip.reachBound=="building" and "the nearby building distance"
        or "twice the search radius"
    state.careNotice=string.format("That supply is farther than %s allows by the way there (%d tiles). Skipping it.",what,math.floor(walked))
    clearOwned(player,state)
    return true
end

-- Every update, before anything else: remember the last zombie seen or heard, crouch or stand, and
-- watch a radius-bound walk against its limit. Stands up again (only a crouch it set) when the trip ends.
function Controller.outdoorTick(player,state)
    local now=Clock.wallMs()
    -- Watching starts and stops with the job: what is not watched is not known to be quiet (Safety/Danger.quietFor).
    if state.active then require("SecondNature/Core/Safety/Danger").quietFor(require("SecondNature/Core/Body/Body").of(player),now) end
    Outdoors.quietly(player,state,now)
    local trip=state.active and state.excursion
    -- A round out in the roaming area notes the doors it opens as a trip does, so the walk home shuts them.
    local round=state.active and not trip and Roam.walk(state)
    if round then Outdoors.watchDoors(player,round) end
    if trip and trip.outdoor then
        Outdoors.watchDoors(player,trip)
        -- Where there is no door to shut (a gap in the wall), the check is made at the first step inside.
        if trip.wasOut and not trip.entryChecked and (trip.stage=="homebound" or trip.stage=="resume-home") and not trip.doorLeg then
            local at=player:getSquare()
            if at and Places.holds(at,trip.origin) and not Outdoors.nextDoor(player,trip.doorsDone,trip) then Controller.entryCheck(player,state,trip,now) end
        end
        trip=state.active and state.excursion
    end
    if trip and trip.urgent and trip.stage=="outbound" and not trip.egressPlan and not Outdoors.admitted(player,now,trip) then
        -- A zombie found only by the fresh look (not in view, so nothing guards): the queued walk out is dropped now.
        Controller.scoutTrace(player,state,trip,"outbound-failed","outdoors-closed")
        trip.exitStep,trip.queueRoute=nil,nil
        trip.stage="care"
        state.travelScan=nil
        state.careNotice="A zombie is close: the trip outside is called off."
        clearOwned(player,state)
        return
    end
    if trip and trip.routeLimit and trip.stage=="outbound" and not trip.egressPlan then
        local over,walked,limit=Outdoors.overBudget(player,trip)
        if over then Controller.abandonLongRoute(player,state,now,walked,limit) end
    end
end

-- Something followed the survivor in (Recovery.followed): shut in a room with a door when the player is
-- here (held five minutes), hold still out of sight when not: that one is the safety ladder's, held until the
-- danger has passed, and if it keeps coming the ladder logs off (Shelter.lua). True when it took this update.
function Controller.shelter(player,state,now)
    local shelter=state.shelter
    if not shelter then return false end
    if Recovery.shelterOver(shelter,player,now) or Needs.critical(player,"food") or Needs.critical(player,"water")
            or player:isAsleep() then
        state.shelter=nil
        Alerts.clear(player,"followed")
        return false
    end
    if state.pending or #queueFor(player)>0 or Actions.nativeBusy(Body.of(player)) then return false end
    local here=player:getSquare()
    -- Only from inside: a survivor still outside gets in first (the way home is not held for danger), and is checked
    -- where it comes in. The door of the room is shut only when it is open this moment and the survivor stands beside it.
    local inside=here and Places.at(here)~=nil
    if inside and shelter.present and not shelter.walked then
        shelter.walked=true
        local plan=Outdoors.shelterPlan(player,shelter.origin)
        local actions=plan and Outdoors.shelterActions(player,plan)
        if actions and #actions>0 then
            shelter.plan=plan
            log:event("outdoors.shelter", {"room", plan.room and plan.room.name, "crossing", plan.crosses}, player)
            if ownBatch(player,state,"travelling","Shutting itself in a room with a door: something followed the survivor in.",function()
                for _,action in ipairs(actions) do ISTimedActionQueue.add(action) end
            end) then return true end
        end
    end
    if shelter.plan and not shelter.closed then
        shelter.closed=true
        local door=Outdoors.shelterDoor(player,shelter.plan)
        local close=door and Outdoors.closeAction(player,door)
        if close and ownBatch(player,state,"travelling","Shutting the door of the room.",function() ISTimedActionQueue.add(close) end) then return true end
    end
    -- A survivor that was followed may well be hurt: a wound is still seen to while it keeps still.
    if Recovery.firstAid(player,state,now) then return true end
    setPhase(state,"recovery-paused","Keeping still: something followed the survivor in. Outdoor trips are paused for a while.","recovery-danger")
    return true
end

-- The safety ladder's hide step: shut itself in a room with a door, from wherever it stands (Shelter.canHide
-- checked the way is clear). True when the walk is queued.
function Controller.hide(player,state,origin)
    local plan=Outdoors.shelterPlan(player,origin)
    local actions=plan and Outdoors.shelterActions(player,plan)
    if not actions or #actions==0 then return false end
    state.shelter={at=Clock.wallMs(),present=false,hide=true,origin=origin,walked=true,plan=plan}
    log:event("outdoors.shelter", {"room", plan.room and plan.room.name, "crossing", plan.crosses, "hide", true}, player)
    local queued=ownBatch(player,state,"travelling","Hiding in a room with a door: zombies are in view.",function()
        for _,action in ipairs(actions) do ISTimedActionQueue.add(action) end
    end)
    if not queued then state.shelter=nil end
    return queued and true or false
end

-- Back in from outside, the doors shut: did anything follow it in? Then it shelters here rather than lead it on to its
-- resting spot. Made where it comes in (after the last door, or at the first step inside when there is none to shut),
-- not only at the resting spot, which a zombie beside the entrance may be out of sight of. True when it ended the trip.
function Controller.entryCheck(player,state,trip,now)
    trip.entryChecked=true
    Outdoors.settle(player)
    if Recovery.followed(player,state,now,trip) then
        clearOwned(player,state)
        Controller.restoreSpeed(trip)
        state.excursion,state.travelScan,state.parkedTrip=nil,nil,nil
        Nearby.invalidate(player)
        return true
    end
    return false
end

-- The way back through what the trip opened, one thing at a time, each decided from live state just before it is
-- queued (on a server the stock action is rebuilt there and run as it stands, so nothing on the client's copy of an
-- action protects a toggle): a car's door first, then the doors on the ledger nearest the survivor first, each by a walk
-- to its home-side tile and, once the survivor stands beside it, a single close queued only if it is open then.
-- A parked trip resumes when it is safe; one that went outside also with a zombie only in view, or (nobody at the
-- controls) a chase: the way in is not optional work.
function Controller.mayUnpark(player,state,now)
    if not state.guard then return true end
    return state.parkedTrip.outdoor and (state.guard.level=="wary" or Recovery.away(player)) or false
end

function Controller.doorStep(player,state,trip,now)
    trip.doorSteps=trip.doorSteps or 0
    if trip.doorSteps>=14 then trip.legFailed=true; return false end
    local function leg(action) if action then action.secondNatureLeg=true end; return action end
    local function batch(message,fill)
        trip.stage,trip.homeRetrySince,trip.homeFailedWalk,trip.homeStopRecorded="homebound",nil,nil,nil
        trip.doorSteps=trip.doorSteps+1
        trip.doorLeg=true
        return ownBatch(player,state,"travelling",message,function() prepareScoutWalk(state); fill() end)
    end
    local parts,seen={},{}
    for _,part in ipairs(trip.opened or {}) do if not seen[part] then seen[part]=true; parts[#parts+1]=part end end
    trip.opened=nil
    for _,part in ipairs(Outdoors.openCarsNear(player,4)) do if not seen[part] then seen[part]=true; parts[#parts+1]=part end end
    local closers=Outdoors.closeActions(player,parts)
    if #closers>0 then
        trip.carClosing=true
        if batch("Shutting the car's door again.",function() for _,action in ipairs(closers) do ISTimedActionQueue.add(leg(action)) end end) then return true end
        trip.carClosing=nil; trip.legFailed=true
        return false
    end
    trip.doorsDone=trip.doorsDone or {}
    local entry=Outdoors.nextDoor(player,trip.doorsDone,trip)
    if not entry then
        local here=player:getSquare()
        if trip.outdoor and trip.wasOut and not trip.entryChecked and here and Places.holds(here,trip.origin) then return Controller.entryCheck(player,state,trip,now) end
        return false
    end
    trip.doorEntry=entry
    local spec=Outdoors.doorSpec(entry)
    local at=player:getSquare()
    -- Arrived only on the home-side tile: on the far tile of a door that is shut the way home goes through it first
    -- (the walk opens it), and it is shut from the home side.
    local onHome=at and at:getZ()==entry.z and at:getX()==entry.hx and at:getY()==entry.hy
    if onHome then Controller.doorArrived(player,state,trip,now); return true end
    local tile=getCell():getGridSquare(entry.hx,entry.hy,entry.z)
    if not tile then trip.doorsDone[entry.key]=true; trip.doorEntry=nil; return Controller.doorStep(player,state,trip,now) end
    if batch("Going back through the door the trip opened.",function() ISTimedActionQueue.add(leg(ISWalkToTimedAction:new(player,tile))) end) then return true end
    trip.legFailed=true
    return false
end

-- A door batch finished (the walk to the door's tile, or the close): shut it now if it is open with the survivor
-- beside it, else it is done.
function Controller.doorArrived(player,state,trip,now)
    local function done(entry)
        -- The record goes only once the door is read shut (or gone): a close that did not take leaves it for later.
        if entry then
            trip.doorsDone[entry.key]=true
            local status=Outdoors.doorStatus(entry)
            if status=="shut" or status=="gone" then Outdoors.dropDoor(player,entry.key) end
        end
        trip.doorEntry,trip.doorLeg,trip.doorClosing,trip.carClosing=nil,nil,nil,nil
        trip.stage="resume-home"
    end
    if trip.carClosing then done(nil); Outdoors.settle(player,true); return end
    local entry=trip.doorEntry
    if not entry then done(nil); return end
    if trip.doorClosing then done(entry); return end
    local door=Outdoors.doorBeside(player,Outdoors.doorSpec(entry))
    local close=door and Outdoors.closeAction(player,door)
    if close then
        close.secondNatureLeg=true
        trip.doorClosing=true
        if ownBatch(player,state,"travelling","Shutting the door behind it.",function() ISTimedActionQueue.add(close) end) then return end
        trip.doorClosing=nil
    end
    done(entry)
end

-- What a trip left open that nothing is shutting now (a Stop, a danger, a load in the middle): doors of the survivor's
-- own building, shut from inside once nothing else is going on, it is safe and the controls have been left alone
-- (Recovery.permit). It goes out for nothing: a car, another building's door or anything outside waits for the next trip
-- that passes, which shuts what is on the ledger on its way back. Entries already shut are dropped first, each door is
-- tried once (walk, close if open and beside it), and the survivor ends where it began, indoors.
function Controller.closeLeftOpen(player,state,now)
    local closing=state.closing
    if closing and closing.stage=="home" then
        if not state.pending then state.closing=nil end
        return state.closing~=nil
    end
    if closing and not state.pending then
        local entry=closing.entry
        local door=closing.stage=="walk" and Outdoors.doorBeside(player,Outdoors.doorSpec(entry))
        local close=door and Outdoors.closeAction(player,door)
        if close then
            closing.stage="close"
            if ownBatch(player,state,"travelling","Shutting a door the last trip left open.",function() ISTimedActionQueue.add(close) end) then return true end
        end
        -- The record goes only when the door is seen shut or is gone. One still open that the walk did not reach (it was
        -- blocked) keeps its record and is tried again later, a few times at most.
        local status=Outdoors.doorStatus(entry)
        if status=="shut" or status=="gone" then Outdoors.dropDoor(player,entry.key)
        else
            state.closeTries=state.closeTries or {}
            state.closeTries[entry.key]=(state.closeTries[entry.key] or 0)+1
            state.leftOpenAt=now+120000
        end
        state.closing=nil
        local back=closing.back and getCell():getGridSquare(closing.back.x,closing.back.y,closing.back.z)
        if back and back~=player:getSquare() and ownBatch(player,state,"travelling","Back to where it was.",function()
            ISTimedActionQueue.add(ISWalkToTimedAction:new(player,back)) end) then state.closing={stage="home"}; return true end
        return false
    end
    if state.closing then return true end
    if not state.recovery or state.pending or state.excursion or state.shelter or state.guard or #queueFor(player)>0
            or player:isAsleep() or Recovery.danger(player)~="clear" or not Recovery.permit(player,state,"explore",now) then return false end
    if state.leftOpenAt and now<state.leftOpenAt then return false end
    state.leftOpenAt=now+30000
    if Outdoors.settle(player)==0 then return false end
    local entry=Outdoors.nextHomeDoor(player,state.closeTries)
    local here=player:getSquare()
    if not entry or not here then return false end
    local tile=getCell():getGridSquare(entry.hx,entry.hy,entry.z)
    if not tile then return false end
    state.closing={entry=entry,stage="walk",back={x=here:getX(),y=here:getY(),z=here:getZ()}}
    local queued
    if here==tile then queued=false
    else queued=ownBatch(player,state,"travelling","Going to shut a door the last trip left open.",function()
        ISTimedActionQueue.add(ISWalkToTimedAction:new(player,tile)) end) end
    if not queued then state.closing.stage="walk" end
    return queued
end

function Controller.abandonStalledSupply(player,state,now)
    local trip=state.excursion
    if not trip or trip.stage~="outbound" or trip.egressPlan then return false end
    Controller.forgetScoutStop(state,trip.target)
    if trip.careTarget then LifestyleCare.reject(state,trip.careTarget,now) end
    Controller.rejectScoutPath(state,trip,now,"no-movement-progress")
    trip.stage="care" -- settle this owned walk; use the ordinary safe home/idle boundary
    state.travelScan=nil
    state.careNotice="The supply walk made no progress. Checking other care options."
    clearOwned(player,state)
    return true
end

local function routeDrinkMaster(player,target)
    if target and not target.unknown and not target.container and target.object then
        return Nearby.waterObject(player,target)
    end
end
local function learnedStop(player,state,kind,square,radius,now,onlyWorldWater,forRefill,olderThan)
    if not state.hints then return end
    local prefer
    if kind=="water" and not forRefill and Needs.hasDrinkSweep(state.rejected) then
        prefer=function(a,b) return Needs.drinkFirst(state.rejected,routeDrinkMaster(player,a),routeDrinkMaster(player,b),now) end
    end
    return Hints.choose(state.hints,kind,square,radius,now,function(_,object,sourceSquare,container,fixture)
        local key=kind..":"..(fixture or Grid.key(sourceSquare))
        local target={kind=kind,object=object,square=sourceSquare,key=key,container=container,remembered=true,storageScoped=fixture~=nil}
        -- What is remembered outside the building still waits on the outdoor rules, as what is found by looking does.
        local purpose=Outdoors.classify(square,sourceSquare)
        if purpose=="forbidden" then return end
        if purpose then
            local urgent=purpose=="yard" and (kind=="food" or kind=="water") and Needs.critical(player,kind)
            if not Outdoors.gate(player,now,purpose,urgent) then return end
            target.outdoor=true
            -- Another building's stop is held to the building distance, not the radius.
            if purpose=="building" then
                if not Outdoors.buildingQualifies(player,square,sourceSquare) then return end
                target.building,target.reachBound=true,"building"
            else target.radiusBound=true end
        end
        if SurvivalRoute.roomBlocked(state.travelRejected,sourceSquare,square,nil,now) then return end
        if state.travelRejected[key] then
            local layout=SurvivalRoute.known(target,kind) and Nearby.routeEvidence
                and Nearby.routeEvidence(player,square,radius)
            if SurvivalRoute.blocked(state.travelRejected,key,target,layout,now) then return end
        end
        if container then
            if onlyWorldWater or not Find.permitted(player, sourceSquare)
                    or (instanceof(object,"IsoThumpable") and object:isLockedToCharacter(player)) then return end
            local usable, obsolete=Supplies.scoutedStock(player,kind,container,state.rejected)
            if usable then return target end
            return nil,obsolete
        elseif kind=="water" then
            local sourceRejection=Needs.supplyRejected(state.rejected,object,now)
            if not sourceRejection and Nearby.waterObject(player,target)==object
                    and Needs.allowDrinkRoute(state.rejected,object,now,forRefill,olderThan) then return target end
        end
    end,prefer)
end

-- A confirmed local interaction is enough; for an excursion, remember the
-- facility only after a successful exact return to this training position.
local function learnFacility(state,target,now)
    if not target or not target.object then return end
    if state.excursion then
        local trip=state.excursion
        if trip.careTarget==target or trip.waterObject==target.object
                or (target.container and trip.target and trip.target.container==target.container and trip.kind==target.kind) then
            trip.verifiedFixture=target
        end
        if trip.verifiedFixture==target or trip.localErrand then trip.outing.learned[target.kind]=target end
    else Hints.remember(state.hints,target,now) end
end

-- A walk or a queued action is not success. Open the next stop only after
-- native relief; interrupted/failed attempts fall through to the way home.
function Controller.scoutRelief(state,kind,partial)
    if state.scoutBackoff then state.scoutBackoff[kind]=nil end
    local trip=state.excursion
    if trip and trip.stage=="care" then
        if trip.intake and trip.intake.kind==kind then trip.intake=nil end
        if not partial then trip.outing.served[kind]=true
        elseif kind=="food" or kind=="water" then state.careNeeds[kind]=true end
        trip.outing.turns=trip.outing.turns+1
        trip.stage,trip.openedWindow="errands",nil
    end
end

local function arrivedHome(player,state,trip,now,reason)
    Controller.scoutTrace(player,state,trip,"home",reason)
    -- Back in from outside: did anything follow? (Recovery.followed pauses outdoor trips, warns and
    -- shelters or holds.)
    if trip.outdoor then
        Outdoors.settle(player)
        if trip.wasOut and not trip.entryChecked then Recovery.followed(player,state,now,trip) end
    end
    Controller.restoreSpeed(trip)
    state.parkedTrip=nil
    if trip.outing then
        local t,origin=trip.walkTiming,trip.origin
        local sample
        if t and not t.invalid and not trip.homeFailures and t.outbound and t.outbound.ms and t.homebound and t.homebound.ms then
            sample={x=origin.x,y=origin.y,z=origin.z,ms=t.outbound.ms+t.homebound.ms}
        end
        for _,target in pairs(trip.outing.learned) do
            Hints.remember(state.hints,target,now,not trip.indirect and target==trip.verifiedFixture and sample or nil)
        end
    end
    state.excursion=nil
end

-- An empty/unreplicated MP list is a possibility, not a usable supply.
-- It may still be inspected when the requested practice is genuinely blocked.
-- Run this after looking up the target: a live gate may change during the
-- short radius cache without the actual stock changing.
function Controller.yieldUnknownScout(player,state,target,kind)
    if not target or not target.unknown or not isClient() or state.desperate then return false end
    if (kind=="water" or kind=="food") and Needs.level(player,kind)>=1 and Needs.due(player,kind)
            and not state.lowHealth and not Needs.critical(player,"water") and not Needs.critical(player,"food") then
        -- A first moodle permits one normal, time-bounded loot inspection
        -- ahead of optional practice. Don't displace a usable hunger fallback.
        -- Mindfulness can ease hunger but never thirst.
        return kind=="food" and Controller.hungerOpportunity(player,state)
    end
    if state.practiceCare then return true end
    local head=queueFor(player)[1]
    if head and Actions.mine(head,"autopilot") and not head.secondNatureStopped
            and (isPractice(head,"meditation") or isPractice(head,"yoga")) then return true end
    if state.tierGoal then
        return (state.tierGoal.kind=="meditation" and meditationGate(player) or yogaAdmission(player)).ready
    end
    if state.recovery then
        -- A player-selected plan asks for a registered want only when its next step lacks it.
        -- That request is not speculative care; the ordinary travel, danger and search gates still apply.
        local planned = state.plan and state.plan.explicit ~= false and Wants.get(kind) ~= nil
        return not state.recoveryUnknown and not planned
    end
    -- The scheduler has just considered the selected modes, caps, pins and
    -- native gates. An admissible alternate (including a bridge) counts too.
    return state.cycle and state.cycle.nextKind~=nil
end

local function nearbyTarget(player, state, kind, onlyWorldWater, skipRemembered, forRefill, olderThan)
    local trip=state.excursion
    if (trip and trip.stage~="errands") or not Options.searchNearby() then return nil end
    if not trip and not state.travelPeek and not Recovery.mayTravel(player,state,kind,Clock.wallMs()) then return nil end
    onlyWorldWater=onlyWorldWater==true
    state.travelRejected = state.travelRejected or {}
    local now, square, radius = Clock.wallMs(), player:getSquare(), Options.searchRadius()
    if trip then
        square,radius=resolveOrigin(trip.origin), math.min(radius,trip.outing.radius)
        if not square then return nil end
        skipRemembered=true -- rank confirmed stock from our feet, inside the original circle
    end
    local critical = (kind == "food" or kind == "water") and Needs.critical(player,kind)
    state.travelScan = state.travelScan or {}
    local cached = state.travelScan[kind]
    local target
    if not skipRemembered and cached and cached.square == square and cached.radius == radius
            and cached.onlyWorldWater == onlyWorldWater and cached.critical == critical and cached.forRefill==forRefill and cached.olderThan==olderThan
            and now>=cached.time and (now==cached.time or not cached.target and now-cached.time<1000) then
        target=cached.target
    else
        target = not skipRemembered and learnedStop(player,state,kind,square,radius,now,onlyWorldWater,forRefill,olderThan)
        -- Indoors first: a remembered stop outside does not jump what the building has to offer (unless the need is critical).
        -- At critical need only what is known to be there beats it.
        local fair=kind=="water" and not forRefill and Needs.hasDrinkSweep(state.rejected)
        if not target or target.outdoor or fair then
            local scanned=Nearby.find(player,kind,square,radius,state.travelRejected,onlyWorldWater,state.rejected,state.hints,forRefill,olderThan)
            local first
            if fair and target and scanned and not scanned.unknown then
                first=Needs.drinkFirst(state.rejected,routeDrinkMaster(player,scanned),routeDrinkMaster(player,target),now)
            end
            if not target or first==true or (first==nil and target.outdoor and scanned and not scanned.outdoor
                    and (not critical or not scanned.unknown)) then target=scanned end
        end
        if target and target.remembered and SurvivalRoute.known(target,kind) and Nearby.routeEvidence then
            target.routeLayout,target.routeScope=Nearby.routeEvidence(player,square,radius)
        end
        state.travelScan[kind] = {square=square, radius=radius, onlyWorldWater=onlyWorldWater,
            critical=critical, time=now, target=target, forRefill=forRefill, olderThan=olderThan}
    end
    local continuingSearch=trip and trip.kind==kind and trip.target and trip.target.unknown
    if target and target.unknown and (not Recovery.mayExplore(player,state,kind,now) or Controller.scoutCooling(player,state,kind,now)
            -- A walk already admitted keeps its admission for every waypoint after the first.
            or not continuingSearch and (critical and not state.desperate or Controller.yieldUnknownScout(player,state,target,kind))) then return nil end
    return target
end

-- Opening unknown containers one after another is bounded per need, not only
-- per container. Relief, a worse need, or a new place starts over.
-- From the third food moodle the wait never grows past a minute, and a container
-- that ended unconfirmed twice in a row is set aside for a while instead of
-- counting as one more blind trip, so other sources are tried meanwhile.
local blindTrips, blindWaitMs, blindWaitLimitMs = 3, 60000, 600000
function Controller.scoutCooling(player,state,kind,now)
    local record=state.scoutBackoff and state.scoutBackoff[kind]
    if not record then return false end
    local here=not state.excursion and player:getSquare() -- an errand is not a move
    local level=(kind=="water" or kind=="food") and Needs.level(player,kind) or 0
    if level>record.level or (here and (here:getZ()~=record.z or math.abs(here:getX()-record.x)>5 or math.abs(here:getY()-record.y)>5)) then
        state.scoutBackoff[kind]=nil
        return false
    end
    if record.count<blindTrips then return false end
    local nextAt=record.nextAt or 0
    if (kind=="food" or kind=="water") and level>=Tune.severeLevel and record.at then nextAt=math.min(nextAt,record.at+Tune.severeWaitMs) end
    return now<nextAt
end

function Controller.noteBlindTrip(player,state,trip,now)
    -- A step of the walk through the place's rooms is not a blind look into a container.
    if not trip.target or not trip.target.unknown or trip.target.explore then return end
    state.scoutBackoff=state.scoutBackoff or {}
    local here=state.excursion and state.excursion.origin or player:getSquare()
    local record=state.scoutBackoff[trip.kind]
    if not record then
        record={count=0,level=(trip.kind=="water" or trip.kind=="food") and Needs.level(player,trip.kind) or 0,
            x=here.x or here:getX(),y=here.y or here:getY(),z=here.z or here:getZ(),seen={}}
        state.scoutBackoff[trip.kind]=record
    end
    record.seen=record.seen or {}
    -- Distinct containers tried are what the back-off counts: one tried again, or rejected
    -- and then picked again, is not one more.
    local key=trip.target.key
    local repeated=key~=nil and record.seen[key]==true
    if key~=nil then record.seen[key]=true end
    -- The same container ending unconfirmed again, with no other trip between.
    if not trip.streakNoted then
        trip.streakNoted=true
        record.streak=key~=nil and record.lastKey==key and (record.streak or 1)+1 or 1
        record.lastKey=key
    end
    if (record.streak or 0)>=2 and key~=nil then
        -- Set aside for a while. It is not counted again, so it starts no wait of its own.
        state.travelRejected=state.travelRejected or {}
        SurvivalRoute.aside(state.travelRejected,trip.target,now,Tune.asideMs)
        record.at=now
        log:event("trip.aside", {"need", trip.kind, "key", key, "inARow", record.streak, "waitS", Tune.asideMs/1000}, player)
        return
    end
    if repeated then return end
    record.count=record.count+1
    record.at=now
    if record.count>=blindTrips then
        local wait=math.min(blindWaitLimitMs,blindWaitMs*2^(record.count-blindTrips))
        if (trip.kind=="food" or trip.kind=="water") and Needs.level(player,trip.kind)>=Tune.severeLevel then wait=math.min(wait,Tune.severeWaitMs) end
        record.nextAt=now+wait
        log:event("trip.backoff", {"need", trip.kind, "failedTrips", record.count, "waitS", wait/1000}, player)
    end
end

-- A valid supply across the room may still be unreachable from the square
-- occupied by a crate. First offer a native step onto clear floor; never
-- teleport, climb an edge, or stand on that same occupied tile again.
function Controller.scoutEgress(player,state,kind,target,here)
    if state.excursion or target.unknown or (kind~="water" and kind~="food") or Controller.bagsHold(state)
            or not ISPathFindAction or not ISPathFindAction.pathToNearest then return false end
    -- A tile can look clear and still have no way out; several failed walks in a
    -- row from one spot say so better than its flags do.
    local plan=ScoutEgress.options(player,here,state.boxedIn)
    if not plan then return false end
    local signature=plan.signature..(state.boxedIn and ":boxed:"..math.floor(Clock.wallMs()/600000) or "")
    if state.scoutEgressSignature==signature then return false end
    if not stand(player,state,"Standing up to move off the blocked training tile.") then return true end
    if player:getSquare()~=here then return false end
    state.scoutEgressSignature=signature
    local walk=ISPathFindAction:pathToNearest(player,plan.goals)
    if not walk then return false end
    local trip={origin=rememberOrigin(player,here),target=target,kind=kind,stage="outbound",egressPlan=plan,egressWalk=walk}
    state.excursion,state.travelScan=trip,nil
    Controller.scoutTrace(player,state,trip,"egress","trying-clear-adjacent-floor")
    if ownBatch(player,state,"travelling","Trying a clear adjacent floor tile before scouting.",function()
        prepareScoutWalk(state)
        ISTimedActionQueue.add(walk)
    end) then return true end
    if not state.active or state.excursion~=trip then return true end
    state.excursion=nil
    return false
end

function Controller.settleScoutEgress(player,state,trip,failedPath)
    state.excursion,state.travelScan=nil,nil
    Nearby.invalidate(player)
    if not failedPath and trip.egressWalk.secondNatureFinished and ScoutEgress.arrived(player,resolveOrigin(trip.origin),trip.egressPlan) then
        Controller.scoutTrace(player,state,trip,"egress-ended","clear-floor-reached")
        state.scoutEgressSignature=nil
        state.careNotice="Moved off the blocked training tile. Checking supplies from clear ground."
    else
        Controller.scoutTrace(player,state,trip,"egress-ended","clear-floor-not-reached")
        state.careNotice="No clear path off the blocked training tile. Checking other care options."
    end
end

local function tryExcursion(player,state,kind,onlyWorldWater,selectedCare,target)
    -- Bags set down for a practice go back on before Autopilot walks away from them.
    if Controller.bagsHold(state) then return false end
    local worldWater = kind == "water" and target.object ~= nil and not target.container
    local waterObject = worldWater and Nearby.waterObject(player, target) or nil
    local exact=target.container and (target.remembered and target
        or (not target.unknown and not target.part and Hints.storageTarget(kind,target.container)))
    if (worldWater and not waterObject) or not vehicleTargetAvailable(player, target)
            or (exact and not Controller.scoutedStorageAllowed(player,exact)) then
        state.travelScan=nil
        if target.remembered then Hints.forget(state.hints,target) end
        SurvivalRoute.reject(state.travelRejected,target,kind,Clock.wallMs())
        return false
    end
    local here = player:getSquare()
    if not here then return false end
    local prior=state.excursion
    if Controller.scoutEgress(player,state,kind,target,here) then return true end
    -- Supply stops come from Nearby.find inside the original building or outdoor radius.
    -- Lifestyle fixtures have their own search and a separate square to stand on.
    if prior and selectedCare then
        local origin,radius=prior.origin,math.min(prior.outing.radius,Options.searchRadius())
        local dx,dy=target.square:getX()-origin.x,target.square:getY()-origin.y
        if target.square:getZ()~=origin.z or dx*dx+dy*dy>radius*radius
                or not LifestyleCare.frontInRange(selectedCare,origin.x,origin.y,origin.z,radius) then return false end
    end
    -- While a plan roams, a care trip comes back to the roaming origin, wherever its round left the survivor.
    local roaming = state.plan and state.plan.roam and state.plan.roam.origin
    state.excursion = {origin = prior and prior.origin or state.parkedTrip and state.parkedTrip.origin or roaming or rememberOrigin(player, here), target = target, kind = kind,
        resumeSpeed = prior and prior.resumeSpeed, outing = prior and prior.outing or {served={},learned={},turns=0,radius=Options.searchRadius()}, indirect=prior~=nil,
        onlyWorldWater = onlyWorldWater, waterObject = waterObject, careTarget = selectedCare, exactStorage = exact, stage = "outbound",
        desperate = prior and prior.kind==kind and prior.desperate or nil, roaming = prior and prior.roaming or (not prior and roaming ~= nil) or nil}
    -- Going outside: crouched both ways, the door shut behind it, the way back remembered, and the walk
    -- watched against the radius the target was chosen by (up to twice it, through the building's own doors).
    local outing=state.excursion
    outing.outdoor=(prior and prior.outdoor) or target.outdoor or nil
    if outing.outdoor then
        outing.purpose=prior and prior.purpose or (target.building and "building" or target.vehicle and "vehicle" or "yard")
        outing.urgent=prior and prior.urgent
        if outing.urgent==nil and not prior then
            outing.urgent=outing.purpose=="yard" and (kind=="food" or kind=="water") and Needs.critical(player,kind) or nil
        end
    end
    outing.radius=outing.outing.radius
    outing.opened=prior and prior.opened or nil
    -- What the trip has done so far goes with it from one leg to the next.
    if prior then outing.tag,outing.path,outing.wasOut,outing.doorsDone=prior.tag,prior.path,prior.wasOut,prior.doorsDone end
    local exitLeg=target.outdoor and not (prior and prior.outdoor) and Outdoors.exitLeg(player,target) or nil
    -- The longest way it may walk to this target: twice the radius for what the radius chose, and for a car or another
    -- building, the walk to the door plus twice its own distance setting.
    -- (Measured from the first step outside: what is walked indoors to the door is not charged to it.)
    if target.radiusBound then outing.routeLimit=2*outing.radius
    elseif target.reachBound then
        local s=Outdoors.settings()
        outing.reachBound=target.reachBound
        outing.routeLimit=2*(target.reachBound=="vehicle" and s.vehicles or s.buildingDistance)
    end
    if outing.outdoor then Outdoors.sneak(player,true) end
    state.travelScan = nil
    if target.unknown and not target.explore and ((target.part and Storage.vehicleAccessible(player, target.part))
            or (not target.part and here and Find.reach(player, target.square, {from = here}))) then
        state.excursion.stage, state.excursion.inspectUntil = "inspect", Clock.wallMs() + 3000
        Controller.scoutTrace(player,state,state.excursion,"inspect","already-within-reach")
        setPhase(state, "scouting", "Inspecting a nearby container through the normal loot interface.")
        return true
    end
    local route
    Controller.scoutTrace(player,state,state.excursion,"outbound","selected-supply")
    local message = waterObject and (target.remembered and "Walking to a known clean-water source; returning here after care."
            or "Walking to a clean-water source; returning here after care.")
        or (selectedCare and (kind == "restroom" and (target.remembered and "Walking to a known toilet; returning here after care."
            or "Walking to a nearby toilet; returning here after care.") or (target.remembered
            and "Walking to a known place to wash; returning here after care." or "Walking to a place to wash; returning here after care.")))
        or (target.explore and "Looking through the rooms of this building for supplies; returning here after care.")
        or (target.remembered and "Walking to a known supply container; returning here after care."
            or "Walking to a supply container; returning here after care.")
    -- The walk to the target (also what comes after the door of the building is shut behind it).
    local function addRoute()
        local result
        if target.part then
            local vehicle = Storage.vehiclePart(target.part, target.opening ~= nil)
            if vehicle then
                ISTimedActionQueue.add(ISPathFindAction:pathToVehicleArea(player, vehicle, target.part:getArea()))
                result = true
            end
        elseif selectedCare then
            local front=type(selectedCare.care)=="table" and selectedCare.care.front
            if front then
                ISTimedActionQueue.add(ISWalkToTimedAction:new(player,front)); result=true
            else result=luautils.walkAdjObject(player, selectedCare.object, true, true) end
        elseif target.explore then
            -- A tile of the place's own rooms, on any floor: the game's path crosses its stairs.
            ISTimedActionQueue.add(ISWalkToTimedAction:new(player, target.square)); result = true
        elseif SurvivalRoute.known(target,kind) then
            result = SurvivalRoute.walk(player,target.square,waterObject)
        else
            result = luautils.walkAdj(player, target.square, true)
        end
        return result
    end
    local queued = ownBatch(player, state, "travelling", message, function()
        prepareScoutWalk(state)
        if player:isSitOnGround() or (kind=="restroom" and player:isSitting()) then
            ISTimedActionQueue.add(ISWaitWhileGettingUp:new(player))
        end
        if exitLeg then
            -- Out of the building by its nearest door first; the door is shut behind it when it is out and beside it,
            -- and only then is the walk to the target queued (outboundStep).
            ISTimedActionQueue.add(ISWalkToTimedAction:new(player, exitLeg.outside))
            route = true
        else route = addRoute() end
    end)
    if exitLeg and state.excursion and state.excursion.target==target then
        local trip=state.excursion
        trip.exitStep,trip.exitDoor="walk",{ax=exitLeg.x,ay=exitLeg.y,bx=exitLeg.ox,by=exitLeg.oy,z=exitLeg.z}
        trip.queueRoute=function()
            local routed
            local ok=ownBatch(player,state,"travelling",message,function() prepareScoutWalk(state); routed=addRoute() end)
            return ok and routed
        end
        -- Whatever happens next, this door is on the ledger: the way back goes through it.
        if exitLeg.door then
            Outdoors.noteDoor(player,{x=exitLeg.x,y=exitLeg.y,z=exitLeg.z},{x=exitLeg.ox,y=exitLeg.oy,z=exitLeg.z},trip.origin,Outdoors.tagOf(trip))
        end
    end
    -- A synchronous callback may already have yielded or stopped us.
    if not state.active or not state.excursion or state.excursion.target~=target then return true end
    if not route then
        local leg=state.excursion
        clearOwned(player,state)
        if not state.active or state.excursion~=leg then return true end
        queued=false
    end
    if not queued then
        Controller.scoutTrace(player,state,state.excursion,"outbound-failed",route and "no-native-action-queued" or "no-legal-approach")
        Controller.rejectScoutPath(state,state.excursion,Clock.wallMs(),
            route and "no-native-action-queued" or "no-legal-approach")
        state.pending,state.excursion,state.travelScan=nil,prior,nil
        if target.remembered then Hints.forget(state.hints,target) end
        if state.releasePending or #queueFor(player)>0 or Actions.nativeBusy(Body.of(player)) then return true end
    end
    return queued
end

local function beginExcursion(player,state,kind,onlyWorldWater,selectedCare,skipRemembered,confirmedOnly,forRefill,olderThan)
    local trip=state.excursion
    if (trip and trip.stage~="errands") or not Options.searchNearby() then return false end
    if not trip and not state.travelPeek and not Recovery.mayTravel(player,state,kind,Clock.wallMs()) then return false end
    state.travelRejected=state.travelRejected or {}
    if trip then
        local target=selectedCare or nearbyTarget(player,state,kind,onlyWorldWater,true,forRefill,olderThan)
        return target and (not confirmedOnly or not target.unknown) and tryExcursion(player,state,kind,onlyWorldWater,selectedCare,target) or false
    end
    -- Bound native admissions per update. A single rejected ordinary source
    -- must not be reported as “no water” while another known source exists.
    local tried={}
    for i=1,4 do
        local target=selectedCare or nearbyTarget(player,state,kind,onlyWorldWater,skipRemembered,forRefill,olderThan)
        if not target or (confirmedOnly and target.unknown) then return false end
        local id=SurvivalRoute.known(target,kind) and SurvivalRoute.identity(target) or target.key
        if tried[id] then return false end
        tried[id]=true
        if tryExcursion(player,state,kind,onlyWorldWater,selectedCare,target) then return true end
        if selectedCare or target.unknown then return false end
        skipRemembered=true
    end
    local nextTarget=nearbyTarget(player,state,kind,onlyWorldWater,true,forRefill,olderThan)
    if nextTarget and not nextTarget.unknown and not tried[SurvivalRoute.known(nextTarget,kind) and SurvivalRoute.identity(nextTarget) or nextTarget.key] then
        setPhase(state,"scouting","Checking the remaining known supply routes.")
        return true -- more known routes at the next normal idle update
    end
    return false
end

local function homeWalk(player, square, trip)
    local action = ISWalkToTimedAction:new(player, square)
    local stockStart = action.start
    local origin = trip.origin
    local useSavedPoint = trip.homeFailures == homeAttemptLimit - 1 and origin.pointX ~= nil
    function action:start(...)
        self.secondNatureHomeStartX, self.secondNatureHomeStartY = player:getX(), player:getY()
        self.secondNatureHomeAim = "stock-tile"
        local result = stockStart and stockStart(self, ...)
        local here = useSavedPoint and player:getSquare()
        if stockStart and here and here:getZ() == origin.z and queueFor(player)[1] == self
                and not player:pressedMovement(false) and not player:pressedCancelAction() then
            local path = player:getPathFindBehavior2()
            -- Stock start sets, but does not submit, the center request. Before
            -- the first update, retarget it only if that exact center remains
            -- its native target. Preserve stock start/flags and other hooks.
            if path and path.pathToLocationF and path.getTargetX and path.getTargetY and path.getTargetZ
                    and path:getTargetX() == origin.x + 0.5 and path:getTargetY() == origin.y + 0.5
                    and path:getTargetZ() == origin.z then
                path:pathToLocationF(origin.pointX, origin.pointY, origin.z)
                self.secondNatureHomeAim = "saved-point"
            end
        end
        return result
    end
    return action
end

local function returnToOrigin(player, state, now)
    local trip = state.excursion
    if not trip then return false end
    if trip.stage=="care" and trip.intake then
        local intake=trip.intake
        Supplies.rejectScoutIntake(state.rejected,intake.item,intake.kind)
        trip.intake=nil
        state.travelScan=nil
        Controller.scoutTrace(player,state,trip,"care-unconfirmed",
            "no-relief-receipt "..Supplies.scoutIntakeDetails(intake.item).." retry=when-stock-changes")
    end
    local here = player:getSquare()
    -- From outside: back through what the trip opened (a car's door, each door on the ledger), one decided at a time.
    -- (A car opened in the survivor's own garage is shut again too, though nothing went outside.)
    if (trip.outdoor or trip.opened) and not trip.legFailed and not trip.homeFailures and Controller.doorStep(player,state,trip,now) then return true end
    if atOrigin(here, trip.origin) then
        arrivedHome(player,state,trip,now,"already-at-original-training-tile")
        return false
    end
    if trip.homeRetrySince then
        if now < trip.homeRetrySince then trip.homeRetrySince = now end
        if now - trip.homeRetrySince < homeRetryDelay then
            setPhase(state, "return-wait", "Waiting briefly before retrying the walk to the original training spot.")
            return true
        end
    end
    -- Do not retain an IsoGridSquare across an outing. The native route uses
    -- XYZ, but current loading, permissions, and floor still need validation.
    local origin = resolveOrigin(trip.origin)
    -- Ground that has streamed out is not ground that is gone: while it lies in a room of the
    -- building the survivor is in, walk toward its coordinates (the path loads it). So does the
    -- roaming origin, which a wide circle leaves out of the loaded ground at its far edge.
    local unloaded = false
    if not origin and here and (Places.holds(here, trip.origin) or trip.roaming) then
        local o = trip.origin
        unloaded, origin = true, {getX=function() return o.x end, getY=function() return o.y end, getZ=function() return o.z end}
    end
    -- Another floor of the same place is a walk by its stairs, not a refusal.
    -- (A trip that went outside comes back through its doors and up its stairs, whatever floor the car or the next
    -- building's loft was on.)
    if not origin or not here or (not unloaded and not trip.outdoor and not (origin:getZ() == here:getZ() or Places.together(origin, here)))
            or (not unloaded and not Find.permitted(player, origin)) then
        Controller.giveUp(player, "The original training spot is no longer accessible. Stopped without forcing movement.")
        return true
    end
    if not unloaded and ScoutEgress.obstructed(origin) then
        Controller.scoutTrace(player,state,trip,"return-blocked","original-tile-obstructed")
        if here.canStand and here:canStand() and Find.permitted(player, here) then
            state.excursion,state.travelScan=nil,nil
            state.careNotice="The original training tile is blocked. Resuming at the current clear tile."
            Nearby.invalidate(player)
            return false
        end
        Controller.giveUp(player, "The original training tile is blocked. Choose clear ground and start again.")
        return true
    end
    trip.stage, trip.homeRetrySince, trip.homeFailedWalk, trip.homeStopRecorded = "homebound", nil, nil, nil
    Controller.scoutTrace(player,state,trip,"return","walk-attempt-"..((trip.homeFailures or 0)+1))
    trip.doorLeg=nil
    local queued = ownBatch(player, state, "travelling", "Returning to the original training spot.", function()
        prepareScoutWalk(state)
        if player:isSitOnGround() then ISTimedActionQueue.add(ISWaitWhileGettingUp:new(player)) end
        trip.homeWalk = homeWalk(player, origin, trip)
        ISTimedActionQueue.add(trip.homeWalk)
    end)
    if not queued then Controller.giveUp(player, "Could not start the walk back to the original training spot.") end
    return true
end

-- Work that roams comes back to its origin between turns, for care, at the end of the plan and after danger (plan 4.9): when
-- Roam.home says so, the way back is a trip home from here, walked by returnToOrigin like any other (its retries, blocked tile,
-- permission and stairs), shutting on the way in the doors the round went out through. True when it acted.
function Controller.roamHome(player,state,now)
    local plan=state.plan
    if state.excursion or state.pending or not (plan and plan.roam) then return false end
    local square=player:getSquare()
    if not square or Roam.at(square,plan.roam.origin) then return false end
    local need=Controller.planNeed(player,state,now,Needs.critical(player,"water") or Needs.critical(player,"food"),sleepReadiness(player,state))
    local origin,walk=Roam.home(player,state,now,need)
    if not origin then return false end
    local outside=require("SecondNature/Core/Lang/Safe").call(square,"isOutside")
    walk=walk or {}
    state.excursion={origin={x=origin.x,y=origin.y,z=origin.z,pointX=origin.pointX,pointY=origin.pointY},stage="resume-home",kind="roam",roaming=true,
        outdoor=(outside==true) or walk.wasOut or nil,tag=walk.tag,path=walk.path,wasOut=walk.wasOut,doorSeen=walk.doorSeen}
    log:event("roam.home", {"need", need, "x", origin.x, "y", origin.y, "z", origin.z}, player)
    return returnToOrigin(player,state,now)
end

-- The world menu's roaming origin: here, or back to where the plan starts.
-- The square is snapped to ground a survivor can stand on beside it (a crate's or a tree's square gives the one next to it).
-- A batch of roaming work under way is cut, so the next one (a load being carried home) goes to the new origin.
function Controller.roamMoved(player,state)
    local work=state and state.active and state.plan and state.plan.current
    local def=work and Registry.get(work.id)
    if def and def.roams and state.pending then clearOwned(player,state) end
end
function Controller.setRoamOrigin(player,square)
    local ground=Roam.standable(square)
    if not ground then return false end
    Roam.set(player,states[player],ground)
    Controller.roamMoved(player,states[player])
    return true
end
function Controller.resetRoamOrigin(player) Roam.reset(player,states[player]); Controller.roamMoved(player,states[player]) end
function Controller.roamChosen(player) return Roam.chosen(player,states[player]) end

local function checkHomeRecovery(player, state, queue, now)
    local trip = state.excursion
    if not trip then return false end
    if trip.homeCancelled then
        Controller.giveUp(player, trip.homeCancelled)
        return true
    end
    if trip.homeStopRecorded and trip.homeStopRecorded.secondNatureHandoffExpired then
        Controller.giveUp(player, "The return walk did not settle. Stopped without forcing movement.")
        return true
    end
    if not trip.homeFailures then return false end
    if not atOrigin(player:getSquare(), trip.origin) then
        if not Options.searchNearby() then
            Controller.giveUp(player, "Scouting is off. Stopped without retrying the return to the training spot.")
            return true
        end
        if trip.homeFailures >= homeAttemptLimit then
            Controller.giveUp(player, homeNoRoute)
            return true
        end
    end
    if not trip.homeRetrySince or state.contextVisible or state.inspectingUI or player:isAsleep() then return false end
    if now < trip.homeRetrySince then trip.homeRetrySince = now end
    if now - trip.homeRetrySince < homeSettleTimeout then return false end
    -- A genuine foreign action is allowed to finish without a timer. A dead
    -- owned handle or an engine busy flag with no action is not such a pause.
    local native, failed = player:getCharacterActions(), trip.homeFailedWalk
    local staleOwned = (not queue[1] or queue[1] == failed) and failed and failed.action
        and native:size() == 1 and native:contains(failed.action)
    local staleFlag = (not queue[1] or queue[1] == failed) and native:isEmpty()
        and (queue[1] ~= nil or Actions.nativeBusy(Body.of(player)) or state.releasePending)
    if staleOwned or staleFlag then
        Controller.giveUp(player, "The return walk did not settle. Stopped without forcing movement.")
        return true
    end
    return false
end

local function supply(player, state, kind, onlyWorldWater, waterObject, exactContainer, confirmedOnly, localOnly, freshLocalPass)
    -- Something a plan asked for (a want's id is its kind): its own collecting, the trips are ours.
    if Wants.get(kind) then return Runner.supply(player, state, kind, exactContainer, confirmedOnly, localOnly) end
    if kind == "pain" and not wantsPainCare(player, state, Clock.wallMs()) then return false end
    -- Nothing worth a sip or a bite left: never queue one (it would only be
    -- the game's own creep since the last, and the next would follow it).
    if (kind == "water" or kind == "food") and stat(player, kind == "water" and "THIRST" or "HUNGER") <= Needs.residualThreshold
            and not (kind == "food" and Consumables.dietFor == player and Needs.diet(player) > 0) then
        state.careNeeds[kind] = nil
        return false
    end
    if kind == "literature" and player:tooDarkToRead() then return not localOnly and beginExcursion(player,state,kind,onlyWorldWater,nil,nil,confirmedOnly) end
    state.supplyMissingReason = nil
    local collect = not state.carriedOnly and (state.collectNearby or Options.searchNearby() or state.excursion ~= nil)
    local entry, retryWaiting
    if waterObject then
        local source = WaterSources.choose(player, state.rejected, waterObject)
        if not source then return false end
        if Needs.worldDrinkDeferred(state.rejected,source.object) then
            state.supplyMissingReason=Tune.drinkRetryNotice
            return false
        end
        entry = {source=source}
    else
        local explain = log:enabled() and {} or nil
        entry, retryWaiting = Supplies.choose(player, kind, collect, state.rejected, onlyWorldWater, exactContainer, explain)
        Controller.traceChoice(player,state,kind,entry,explain,collect)
    end
    while entry and entry.source do
        local source = entry.source
        local rank=Needs.worldDrinkRank(state.rejected,source.object)
        -- This is only the first pass when BOTH needs are due, not a no-travel
        -- command. Keep local food and genuinely new water ahead of any trip.
        local overflow=Needs.drinkOverflow(state.rejected)
        if freshLocalPass and rank>0 then return false end
        if rank==0 and overflow and not (waterObject or exactContainer) and (freshLocalPass or not localOnly) then
            local target=nearbyTarget(player,state,kind,onlyWorldWater,nil,nil,1)
            local other=target and not target.unknown and routeDrinkMaster(player,target)
            if other and Needs.drinkFirst(state.rejected,other,source.object) then
                if freshLocalPass then return false end
                if beginExcursion(player,state,kind,onlyWorldWater,nil,nil,true,nil,1) then return true end
            end
        end
        if rank>0 and not (waterObject or exactContainer or localOnly) then
            -- Exhaust confirmed, ordinarily allowed alternatives before retrying
            -- the same local tap. Never rummage blind or broaden travel permission.
            if beginExcursion(player,state,kind,onlyWorldWater,nil,nil,true,nil,1)
                    or (rank>1 and beginExcursion(player,state,kind,onlyWorldWater,nil,nil,true,nil,rank)) then return true end
        end
        state.supplyItem, state.supplyLoan, state.collectingItem = nil, nil, nil
        state.supplyKind, state.supplySource = "water", source
        state.supplyStop = nil
        local before = {thirst = stat(player, "THIRST")}
        state.supplyBaseline = before
        local queued = ownBatch(player, state, "drinking", "Drinking from a nearby clean-water source.", function()
            local needed = stat(player, "THIRST") * 2
            local amount = source.object:getFluidAmount()
            state.supplyGoal = {fullyCovered=amount >= needed, world=source.object, worldAmount=amount, baselineNeed=needed/2,
                expectedRemaining=math.max(0, amount-needed)}
            local used, reason, action = WaterSources.drink(player, source)
            if state.supplyBaseline == before then before.action = action end
            if not used then state.supplyMissingReason = reason end
        end)
        if not queued then
            state.rejected[source.object] = Clock.wallMs() + 60000
            state.supplyKind, state.supplySource, state.supplyBaseline = nil, nil, nil
            state.pending = nil
        end
        if queued then return true end
        if waterObject then return false end
        entry, retryWaiting = Supplies.choose(player, kind, collect, state.rejected, onlyWorldWater)
    end
    local excursion=state.excursion
    local source=entry and (entry.transfer and entry.transfer.source or entry)
    if excursion and (kind=="water" or kind=="food") and source and source.item then
        excursion.intake={kind=kind,item=source.item}
        Controller.scoutTrace(player,state,excursion,"stock-selected",Supplies.scoutIntakeDetails(source.item)
            .." thirst="..stat(player,"THIRST").." hunger="..stat(player,"HUNGER"))
    end
    if entry and entry.transfer then
        if entry.transfer.source.description.needsOpening then entry = entry.transfer.source
        else
            state.supplyStop=not entry.transfer.source.worldSource and Hints.supplyTarget(kind,entry.transfer.source.item) or nil
            return beginFluidSupply(player,state,entry.transfer)
        end
    end
    if not entry then
        if retryWaiting then state.supplyMissingReason=Tune.drinkRetryNotice end
        if exactContainer or localOnly then return false end
        if kind=="water" and Needs.hasDrinkSweep(state.rejected)
                and beginExcursion(player,state,kind,onlyWorldWater,nil,nil,true,nil,1) then return true end
        if beginExcursion(player, state, kind, onlyWorldWater,nil,nil,confirmedOnly) then return true end
        if (kind == "water" or kind == "food") and not state.excursion then
            local report = Supplies.report(player, state.collectNearby or Options.searchNearby())
            state.supplyMissingReason = state.supplyMissingReason
                or (kind == "water" and (report.fluidReason or report.waterSourceReason) or kind == "food" and report.foodReason or nil)
        end
        return false
    end
    local item = entry.item
    state.supplyStop=Hints.supplyTarget(kind,item)
    local loan = loanFor(player, state, item)
    if kind == "pain" and loan then loan.pain = true end
    state.supplyItem, state.supplyKind, state.supplyLoan = item, kind, loan
    if item:getContainer() ~= player:getInventory() then
        state.collectingItem = item
        return ownBatch(player, state, "collecting", "Collecting " .. Name.of(item, "item") .. ".", function()
            Supplies.transfer(player, item, (kind=="pain" or state.supplyStop) and loan or nil)
        end)
    end
    state.collectingItem = nil
    return useSupply(player, state, kind, item, loan)
end

-- Optional cross-practice may not surprise the player by dropping equipment.
-- Unknown equipment state is not permission. Worn bags are not a reason to
-- refuse: the practice sets down the fewest the game's rules need and puts them
-- all back on afterwards (BagPark), as a training job does.
local function careGearSafe(player,kind,rank)
    if not player.getPrimaryHandItem or not player.getSecondaryHandItem then return false end
    local function safe(item)
        return not item or (item.isForceDropHeavyItem and item:isForceDropHeavyItem()==false)
    end
    if not safe(player:getPrimaryHandItem()) or not safe(player:getSecondaryHandItem()) then return false end
    if not BagPark.stripsAt(kind,rank) then return true end
    if not player.getWornItems or not instanceof then return false end
    local worn=player:getWornItems()
    if not worn then return false end
    for i=0,worn:size()-1 do
        local item=worn:get(i):getItem()
        if item and instanceof(item,"InventoryContainer") then
            -- Only when the fewest bags can really be set down somewhere.
            local plan=BagPark.plan(player,kind)
            return plan~=nil and BagPark.canPlace(player,plan)
        end
    end
    return true
end

function Controller.suspendTurnTier(state,goal,reason)
    state.tierSuppressed=state.tierSuppressed or {}
    state.tierSuppressed[goal.kind]={group=goal.group,chosen=goal.chosen}
    state.turnTier=nil
    if goal.addedDebt and state.cycle.owed==goal.kind then setCycleDebt(state.cycle,nil) end
    state.tierNotice=reason.." Continuing normal "..modeTitle(goal.kind).." without this minimum for now."
    state.tierNoticeUntil=Clock.wallMs()+15000
end

local function train(player, state, kind, bridge, course)
    if not Tiers.wellnessEnabled() then return false end
    if state.cycleUntil then
        local remaining = state.cycleUntil - Clock.wallMs()
        if remaining > 0 and remaining <= Controller.cooperativeWindowMs then
            setPhase(state, "between", "Waiting briefly before the next training action.")
            return
        end
        state.cycleUntil = nil
    end
    -- Keep the selected *leg*, not a timed-action object. Stand/sit, supplies,
    -- and foreign work may all intervene before native practice can begin.
    if not course then state.trainingKind = kind end
    if kind == "meditation" then
        if not sit(player, state) then return end
        if bridge == yogaEnduranceBridge then
            -- Sitting can span multiple updates. Sample the live native
            -- admission again; the old exhaustion reason isn't permission.
            local gate=yogaAdmission(player)
            state.cycle.gates.yoga=gate
            if gate.kind ~= "endurance" or not careGearSafe(player,kind,levels(player)) then
                state.trainingKind=nil
                noteCycle(state,"recheck","yoga",nil)
                return false
            end
        end
        local gate=meditationGate(player)
        if not gate.ready then
            if course then return false end
            if state.cycle then
                state.cycle.gates.meditation=gate
                noteCycle(state,"recheck","meditation",nil)
                Decisions.transition(state,state.phase,gateCode("meditation"),gate.reason)
                return
            end
            Controller.giveUp(player,gate.reason,gateCode("meditation"),gate.reason)
            return
        end
    else
        if not stand(player,state) then return end
        -- The native menu onAction doesn't repeat its tool-tip gate. A
        -- completed stand is not permission to start stale Yoga.
        local gate=yogaAdmission(player)
        if state.cycle then state.cycle.gates.yoga=gate end
        if not gate.ready then
            if not course then
                noteCycle(state,"recheck","yoga",nil)
                Decisions.transition(state,state.phase,gateCode("yoga"),gate.reason)
            end
            return false
        end
    end
    local option = kind == "meditation" and ZenWellnessContextMenu.Options.Meditation or ZenWellnessContextMenu.Options.Yoga
    -- Lifestyle's onAction clears the stock queue. Check at admission too,
    -- not just at the beginning of the controller tick.
    if #queueFor(player) > 0 or Actions.nativeBusy(Body.of(player)) then yieldToPlayer(player, state); return end
    -- Lifestyle is about to take the worn bags off. Too heavy to carry off the
    -- body, they are set down first, in a batch of their own: Lifestyle's
    -- onAction clears the queue. The session starts at the next boundary.
    -- A bag the game dropped as it came off is picked up and placed first.
    local fix = BagPark.settle(player, state.bagPark)
    if state.bagPark and state.bagPark.notice then state.bagNotice = state.bagPark.notice end
    Controller.logBagNotices(state, "bags-failed")
    for _, placed in ipairs(state.bagPark and state.bagPark.placed or {}) do
        local floor = Controller.floorText(placed.z)
        Decisions.note(state, "bags-placed", "Your " .. placed.name .. " is placed on the floor at " .. placed.at .. floor .. ".")
        log:event("bags.settled", {"item", placed.name, "at", placed.at, "z", placed.z}, player)
    end
    if state.bagPark then state.bagPark.placed = nil end
    if fix then return ownBatch(player, state, "parking-bags", "Placing the bag the game dropped.", fix) end
    local bags = BagPark.plan(player, kind)
    -- Nothing to set down: Lifestyle takes the bags off, and they go back on after the job.
    if bags and #bags.bags == 0 then
        state.bagPark = BagPark.keep(player, bags, state.bagPark) or state.bagPark
        bags = nil
    end
    if bags then
        local receipt
        local names = {}
        for _, bag in ipairs(bags.bags) do names[#names + 1] = "your " .. tostring(Name.of(bag.item, "item")) end
        local which = table.concat(names, " and ")
        local why = bags.why == "room" and "taken off, it would not all fit in your inventory and the game would drop what does not"
            or "carried off your back, the weight would stop your endurance coming back while you stand to train"
        local queued = ownBatch(player, state, "parking-bags", "Setting " .. which .. " down first: " .. why .. ".",
            function() receipt = BagPark.queuePlace(player, bags, state.bagPark) end)
        if receipt then
            state.bagPark = receipt
            log:event("bags.placed", {"count", #bags.bags, "why", bags.why, "weight", bags.after, "limit", bags.limit}, player)
            Controller.markCareBags(state)
            return queued
        end
        -- Lifestyle would take them off and the game might drop them: not this session.
        -- An optional relief practice just does not start.
        if course then
            state.careNotice = "There is no floor space nearby to set " .. which .. " down for " .. (course.need or "relief") .. ". Practice skipped."
            return false
        end
        Controller.giveUp(player, "There is no floor space nearby to set " .. which .. " down, and " .. why .. ". "
            .. "Move somewhere with room, or take a bag off yourself.", "bags")
        return false
    end
    Controller.markCareBags(state)
    local cycle=state.cycle
    local target=not course and not bridge and (state.tierGoal or state.turnTier)
    if target and target.kind==kind then
        local current=Tiers.current(player,kind)
        if current==nil then
            local reason="Could not read the current Lifestyle tier."
            if state.tierGoal then Controller.giveUp(player,reason); return false end
            Controller.suspendTurnTier(state,target,reason)
            target=nil
        else
            target.belowAtAdmission=current<target.target
            target.waitAt,target.waitMs=nil,nil
        end
    else target=nil end
    if course then
        if not careGearSafe(player,kind,course.rank) then return false end
        state.practiceCare=course
        if course.hungerPrerequisite then
            course.bridgePrior=state.hungerBridge and {sessions=state.hungerBridge.sessions,last=state.hungerBridge.last} or false
            Controller.noteBridgeSession(state,course.before and course.before.BOREDOM)
        end
        if course.target=="hunger" then
            state.hungerAid={tried=true,best=state.hungerAid and state.hungerAid.best}
        end
        state.practiceCareRelieved=nil
        state.practiceCareNext=course.startedAt+120000
    elseif cycle then
        local entry=Progress.snapshot(player)[kind]
        state.practiceWork={kind=kind,bridge=bridge or nil,progress=entry,entry=entry}
        if bridge then cycle.bridge=true end
        if bridge == true then cycle.bridgeUsed=true end
        noteCycle(state,bridge and "bridge" or cycle.reason or "ready",cycle.preferred or kind,kind)
    end
    local strict=course and course.strictTier
    local queued=ownBatch(player, state, course and "practice-care" or kind,
        strict and ((kind=="yoga" and "Practicing Yoga" or "Meditating").." toward "
            ..(Tiers.label(kind,strict.target) or "the selected tier").."; other actions still take priority.")
            or course and course.target=="hunger" and ("Meditating toward "
                ..(Tiers.label(kind,course.targetTier) or "Strong Mindfulness").." for hunger relief.")
            or course and course.need=="training" and ((kind=="yoga" and "Practicing Yoga" or "Meditating").." to train it; other actions can take over.")
            or course and ((kind=="yoga" and "Practicing Yoga" or "Meditating").." for "..course.need..(state.recovery and "; other actions can take over." or "; training resumes afterward."))
            or target and ((kind=="yoga" and "Practicing Yoga" or "Meditating").." toward "
                ..(Tiers.label(kind,target.target) or "the selected tier")..".")
            or kind == "yoga" and "Practicing yoga. Poses may fail normally; completed sessions restart automatically."
            or bridge == yogaEnduranceBridge and "Meditating only while Lifestyle blocks Yoga for low endurance."
            or bridge and "Meditating briefly while waiting for Yoga's native recovery requirement."
            or "Meditating. Second Nature will take care breaks and resume.", function()
        option.onAction({}, option, player)
    end)
    if course then return queued end
    if not queued then
        -- The native menu may return without a timed action during a posture
        -- or animation transition. Its empty batch is a loss, not success.
        -- Use the same bounded recovery as a disappeared training action.
        if state.active and not state.yielding and state.pending then
            setPhase(state, kind, "Lifestyle did not queue training. Checking before retrying.", "admission-retry")
        end
    elseif cycle then
        observePractice(player,state,queueFor(player),Clock.wallMs(),false)
    end
end

function Controller.trainForCare(player,state,course)
    local previous=state.pending
    local queued=train(player,state,course.kind,false,course)
    if state.pending and state.pending~=previous then
        state.pending.reliefNeed=course.hungerPrerequisite and "hunger" or course.target or course.need
    end
    return queued
end

local criticalNeed=Needs.critical

local function comfortSupplyAvailable(player, state, kind, confirmedOnly, localOnly)
    if kind == "literature" then
        if player:tooDarkToRead() then
            if localOnly then return false end
            local target=nearbyTarget(player,state,kind,false)
            return target~=nil and not (confirmedOnly and target.unknown)
        end
    end
    local full = kind ~= "literature" and player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN) >= 3
    if full and kind == "food" then return false end
    local chosen,waiting=Supplies.choose(player,kind,state.collectNearby or Options.searchNearby(),state.rejected,full)
    if chosen then return true end
    if localOnly then return false,waiting end
    local target=nearbyTarget(player,state,kind,full)
    return target~=nil and not (confirmedOnly and target.unknown),waiting
end

-- While a practice runs the answer is usually still no. Do not rebuild the whole
-- supply picture four times a second to hear it again.
local pollMs = 1000
function Controller.polled(player,state,kind,localOnly)
    local now=Clock.wallMs()
    state.polls=state.polls or {}
    local last,here=state.polls[kind],player:getSquare()
    if last and last.square==here and last.rejected==state.rejected and now>=last.at and now-last.at<pollMs then return false end
    if comfortSupplyAvailable(player,state,kind,true,localOnly) then state.polls[kind]=nil; return true end
    state.polls[kind]={at=now,square=here,rejected=state.rejected}
    return false
end

-- Mild pain is optional care: only interrupt our own meditation for a known,
-- usable treatment. Don't disturb a Yoga action; its successful poses can
-- already ease pain and Lifestyle penalizes stopping early.
local function painAvailable(player, state, now)
    if not wantsPainCare(player, state, now) then return false end
    if state.painNextScan and now < state.painNextScan and state.painNextScan - now <= 5000 then return false end
    if Supplies.choose(player, "pain", state.collectNearby or Options.searchNearby(), state.rejected)
            or nearbyTarget(player, state, "pain", false) then
        state.painNotice = nil
        return true
    end
    state.painNextScan = now + 5000
    state.painNotice = "Pain needs attention. No usable stock Painkillers found within the permitted supply range."
    return false
end

local function lifestyleReady(player, state, now)
    if state.guard or not Recovery.permit(player, state, "posture", now) then return nil end
    return not state.excursion and LifestyleCare.ready(player, state, now,
        state.collectNearby, Options.searchNearby() and Recovery.mayTravel(player,state,"hygiene",now) and Options.searchRadius() or nil)
end

local function queueLifestyle(player, state, target, now, useOnly)
    local name=target.kind=="restroom" and (not useOnly and target.care and target.care.plungerId
        and "Unclogging the toilet." or "Using the restroom.") or target.item and "Using a hygiene item." or "Washing yourself."
    local course
    local queued=ownBatch(player,state,target.kind,name,function()
        course=LifestyleCare.begin(player,target,state,useOnly)
    end)
    log:event("lifestyle.begin", {"kind", target.kind, "queued", queued, "accepted", course~=nil, "key", target.key, "object", target.object and Describe.object(target.object), "item", target.item and Describe.item(target.item), "ground", target.ground}, player)
    if queued and course then
        state.lifestyleCourse=course
        if target.kind=="restroom" then
            setPhase(state,target.kind,course.before.preparation and "Unclogging the toilet." or "Using the restroom.")
        end
        return true
    end
    LifestyleCare.reject(state,target,now)
    if queued then clearOwned(player,state) end
    state.pending=nil
    return false
end

local function lifestyleCare(player,state,target,now)
    if not target then return false end
    if target.object and not LifestyleCare.accessible(player,target) then
        if not target.close and LifestyleCare.validTarget(player,target)
                and beginExcursion(player,state,target.kind,false,target) then return true end
        LifestyleCare.reject(state,target,now)
        return false
    end
    if not stand(player,state,"Standing up for a care break.") then return true end
    if target.item and target.item:getContainer()~=player:getInventory() then
        local loan=loanFor(player,state,target.item)
        if not loan or not Supplies.careLoanAllowed(player,loan,state.collectNearby or Options.searchNearby()) then
            if loan then loan.defer=nil end
            LifestyleCare.reject(state,target,now)
            return false
        end
        local queued=ownBatch(player,state,"collecting","Collecting a hygiene item.",function()
            Supplies.transfer(player,target.item,loan)
        end)
        if queued then
            state.lifestylePickup={target=target,loan=loan,id=target.item:getID(),fullType=target.item:getFullType()}
            state.supplyLoan=loan
            return true
        end
        loan.defer=nil
        state.pending=nil
        LifestyleCare.reject(state,target,now)
        return false
    end
    return queueLifestyle(player,state,target,now)
end

-- Yoga that brings boredom under Meditation's gate, so Mindfulness can ease
-- hunger when no food is at hand, repeats while each session measurably lowers
-- boredom (Lifestyle takes about 5 off per pose) and stops at the first that did
-- not, or after a bounded number of sessions.
function Controller.noteBridgeSession(state,boredom)
    local bridge=state.hungerBridge or {sessions=0}
    bridge.sessions=bridge.sessions+1
    bridge.last=boredom
    state.hungerBridge=bridge
end

-- A session that ended before one pose lowered boredom, because food turned up or the
-- player took over, is no evidence that Yoga does not work: it does not count toward the
-- bridge's no-progress stall (nor toward its limit), the way it stood before the session.
function Controller.refundBridgeSession(player,state,course)
    if not course or not course.hungerPrerequisite or course.bridgePrior==nil or not state.hungerBridge then return end
    local before=course.before and course.before.BOREDOM
    if before and stat(player,"BOREDOM")<=before-Tune.bridgeProgress then return end
    state.hungerBridge=course.bridgePrior or nil
    course.bridgePrior=nil
end

function Controller.hungerBridgeOpen(player,state)
    local bridge=state.hungerBridge
    if not bridge then return true end
    if bridge.stalled or bridge.sessions>=Tune.bridgeSessions then return false end
    if bridge.last and stat(player,"BOREDOM")>bridge.last-Tune.bridgeProgress then
        bridge.stalled=true
        return false
    end
    return true
end

-- A real book comes before Yoga: it lowers boredom for nothing but time.
function Controller.bookFirst(player,state)
    return not state.prerequisiteReadAttempted and not player:tooDarkToRead()
        and comfortSupplyAvailable(player,state,"literature",true,true)
end

-- Only undo a known native blocker with bounded, ordinary care. Never
-- treat Yoga or a lower boredom reading as a hunger receipt.
function Controller.hungerPrerequisite(player,state)
    if not Controller.mindfulnessEnabled() or not WellnessInfo.supported()
            or not Tiers.wellnessEnabled() or (Options.practiceCare and not Options.practiceCare()) then
        return false,"Lifestyle hunger relief is disabled or unavailable."
    end
    local med,yoga=levels(player)
    local tier=Tiers.current(player,"meditation")
    if not PracticeCare.hungerUnlocked(med) then return false,"Strong Mindfulness requires Meditation rank 6." end
    if tier==nil then return false,"Lifestyle's Mindfulness state could not be read." end
    if state.hungerAid and state.hungerAid.failed then return false,"Native Mindfulness did not confirm hunger relief." end
    if player:isSittingOnFurniture() or player:getModData().IsSittingOnSeat or not careGearSafe(player,"meditation",med) then
        return false,"Meditation for hunger is blocked by seating or carried equipment."
    end
    local gate=meditationGate(player)
    if gate.ready then return false end
    if gate.kind~="boredom" then
        return false,"Lifestyle blocked Meditation: "..(gate.reason and gate.reason:gsub("<[^>]*>",""):gsub("^%s+","") or "native requirements not met").."."
    end
    if criticalNeed(player,"water") then return false,"Critical thirst takes priority over Meditation." end
    -- A real book may unlock Meditation without the exertion of Yoga.
    if not state.prerequisiteReadAttempted and not player:tooDarkToRead()
            and comfortSupplyAvailable(player,state,"literature",true,true)
            and supply(player,state,"literature",false,nil,nil,true,true) then
        state.prerequisiteReadAttempted=true
        return true
    end
    if Needs.lowHealth(player) then
        return false,"Boredom blocks Meditation. Read eligible literature; low health rules out optional Yoga."
    end
    if state.prerequisiteYogaAttempted or not Controller.hungerBridgeOpen(player,state) then
        return false,"Boredom still blocks Meditation after a bounded Yoga attempt. Read eligible literature or find safe food."
    end
    local y=yogaAdmission(player)
    if not y.ready or not careGearSafe(player,"yoga",yoga) then
        return false,"Boredom blocks Meditation. Yoga cannot start here; read eligible literature or find safe food."
    end
    local now=Clock.wallMs()
    local readings={BOREDOM=stat(player,"BOREDOM")}
    local course={kind="yoga",need="boredom",rank=yoga,startedAt=now,before=readings,
        hungerPrerequisite=true,maxMs=math.min(450000,240000+math.floor(yoga/4)*90000)}
    if Controller.trainForCare(player,state,course) then return true end
    if state.pending and #state.pending>0 or state.phase=="standing" or state.phase=="between" and state.cycleUntil then return true end
    if state.practiceCare==course then state.practiceCare,state.pending=nil,nil end
    state.prerequisiteYogaAttempted=true
    return false,"Lifestyle did not start Yoga. Boredom still blocks Meditation; read eligible literature or find safe food."
end

-- Ask whether native relief is a real alternative *before* rummaging through
-- unreplicated MP storage. Always run the ordinary supply/known-route path first.
function Controller.hungerOpportunity(player,state)
    local course,passive,watching=Controller.hungerPlan(player,state)
    return course~=nil or passive~=nil or watching==true
end

-- The practice that would ease hunger now (a Meditation course to start), or the
-- native relief already running (passive, or a watch still open).
function Controller.hungerPlan(player,state)
    if not Controller.mindfulnessEnabled() or not WellnessInfo.supported()
            or (Options.practiceCare and not Options.practiceCare()) then return nil end
    local aid,watch=state.hungerAid,state.mindfulnessWatch
    if aid and aid.failed then return nil end
    if watch and watch.target=="hunger" then return nil,nil,true end -- a late native flush may outlive the badge
    local med=levels(player)
    local tier=Tiers.current(player,"meditation")
    local ready=PracticeCare.hungerUnlocked(med) and not (aid and aid.tried and not aid.helped) and not player:isSittingOnFurniture()
        and not player:getModData().IsSittingOnSeat and meditationGate(player).ready and careGearSafe(player,"meditation",med)
    return PracticeCare.hungerPlan(stat(player,"HUNGER"),med,tier,ready,Needs.level(player,"food"))
end

-- What practiceCare itself refuses before it chooses anything: a trip under way, the
-- setting, Lifestyle's wellness gate, a posture retry. Takeover asks the same, so that
-- it never clears work for a practice that would not start.
function Controller.practiceBlocked(state,now)
    return state.excursion~=nil or not Tiers.wellnessEnabled() or (Options.practiceCare and not Options.practiceCare())
        or (state.postureRetryAt~=nil and now<state.postureRetryAt and now>=state.postureRetryAt-60000)
end

-- A container nobody has looked into, within reach of a look: real food comes
-- before any practice, so the bridge waits for that look.
function Controller.unexploredInReach(player,state)
    local target=nearbyTarget(player,state,"food",false)
    return target~=nil and target.unknown==true
end

-- The settings and the state in which the hunger bridge can run at all: the practice
-- admission, Lifestyle's Mindfulness, Meditation's rank and tier, and no real hunger
-- aid tried and failed. Takeover, the practice choice and the wait for another session
-- all ask this one question.
function Controller.bridgeOn(player,state,now)
    if Controller.practiceBlocked(state,now) or not Controller.mindfulnessEnabled() or not WellnessInfo.supported() then return false end
    local med=levels(player)
    local tier=Tiers.current(player,"meditation")
    local aid=state.hungerAid
    return tier~=nil and tier<2 and PracticeCare.hungerUnlocked(med) and PracticeCare.hungry(stat(player,"HUNGER"),Needs.level(player,"food"))
        and not (aid and aid.tried and not aid.helped) and not Needs.lowHealth(player)
end

-- Food comes before the bridge: it needs a bridge still open, no book to read first and
-- no container within reach to look into.
function Controller.bridgeWanted(player,state)
    return Needs.due(player,"food") and Controller.hungerBridgeOpen(player,state)
        and not Controller.bookFirst(player,state) and not Controller.unexploredInReach(player,state)
end

-- Whether Yoga would now be the free step that lets Meditation ease hunger.
function Controller.hungerBridgeable(player,state,now)
    now=now or Clock.wallMs()
    if not Controller.bridgeOn(player,state,now) or player:isSittingOnFurniture() or player:getModData().IsSittingOnSeat then return false end
    local gate=meditationGate(player)
    if gate.ready or gate.kind~="boredom" then return false end
    local _,yoga=levels(player)
    return yogaAdmission(player).ready and careGearSafe(player,"yoga",yoga) and Controller.bridgeWanted(player,state)
end

-- Another Yoga session of the bridge is expected (bags stay off until then): only while
-- the bridge could really run, so a setting turned off afterwards does not keep them off.
function Controller.hungerBridgeWaiting(state)
    local bridge,player=state.hungerBridge,state.player
    if not bridge or bridge.stalled or bridge.sessions>=Tune.bridgeSessions or not player or not Needs.due(player,"food") then return false end
    if bridge.last and stat(player,"BOREDOM")>bridge.last-Tune.bridgeProgress then return false end
    if not Controller.bridgeOn(player,state,Clock.wallMs()) then return false end
    local gate=meditationGate(player)
    return not gate.ready and gate.kind=="boredom"
end

function Controller.firstHungerCourse(player,state)
    if Needs.level(player,"food")<1 or not Needs.due(player,"food") or state.mindfulnessWatch
            or (state.hungerAid and state.hungerAid.tried and not state.hungerAid.helped) then return false end
    local tier=Tiers.current(player,"meditation")
    return tier~=nil and tier<2 and Controller.hungerOpportunity(player,state)
end

local function chooseCare(player, state)
    state.careNotice,state.sleepBlock,state.noConfirmedFood,state.recoveryStockWaiting=nil,nil,nil,nil
    if not Needs.due(player,"food") then
        state.hungerAid,state.prerequisiteReadAttempted,state.prerequisiteYogaAttempted,state.hungerBridge=nil,nil,nil,nil
    elseif state.hungerAid and not criticalNeed(player,"food") then state.hungerAid.best=nil end
    local criticalFood,criticalWater=criticalNeed(player,"food"),criticalNeed(player,"water")
    local emergency=criticalFood or criticalWater
    state.noEmergencyDrink=nil
    local full=player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN)>=3
    local remainder=state.recovery and recoveryPolicy.remainder or Needs.residualThreshold
    local order=criticalFood and not criticalWater and {"food","water"} or {"water","food"}
    for _,kind in ipairs(order) do
        local value=stat(player,kind=="water" and "THIRST" or "HUNGER")
        if value<=remainder then state.careNeeds[kind]=nil end
        if Needs.due(player,kind) or criticalNeed(player,kind) then state.careNeeds[kind]=true end
    end
    -- A route is only a candidate. With two needs, use a suitable supply at
    -- our feet before spending either need's time on that speculative walk.
    if state.careNeeds.food and state.careNeeds.water then
        for _,kind in ipairs(order) do
            if (kind=="water" or not full) and supply(player,state,kind,kind=="water" and full,nil,nil,true,true,true) then
                state.mindfulnessWatch=nil
                return true
            end
        end
    end
    for _,kind in ipairs(order) do
        if state.careNeeds[kind] then
            local fallback=kind=="food" and not full and Controller.hungerOpportunity(player,state)
            local confirmedOnly=emergency or fallback or state.lowHealth
            -- First moodle authorizes the normal bounded scout now. The quiet
            -- gap still protects preventive raw-stat Recovery trips below it.
            local now=Clock.wallMs()
            local localOnly=state.recovery and not emergency and not Recovery.mayTravel(player,state,kind,now)
            local worldOnly=kind=="water" and full
            if (kind=="water" or not full) and supply(player,state,kind,worldOnly,nil,nil,confirmedOnly,localOnly) then
                state.mindfulnessWatch=nil
                return true
            end
            -- Not time to walk yet; is there something worth waiting for?
            state.travelPeek=true
            local later=localOnly and not Recovery.backingOff(state,now) and (kind=="water" or not full) and nearbyTarget(player,state,kind,worldOnly)
            state.travelPeek=nil
            if later and not later.unknown then state.recoveryStockWaiting=true
            elseif kind=="food" and not full then state.noConfirmedFood=true end
            state.careNeeds[kind]=nil
            if not emergency then
                state.careNotice=state.supplyMissingReason and (state.supplyMissingReason.." Checking other needs.")
                    or (kind=="water" and "No safe drink confirmed." or "No suitable food confirmed.")
            end
        end
    end
    -- Nothing known is left and it is serious: now looking into a nearby
    -- container is the best option, not a gamble. Bounded like any blind trip.
    if not state.excursion and (criticalWater or criticalFood and not full or state.lowHealth) then
        for _,kind in ipairs(order) do
            if Needs.level(player,kind)>=(emergency and 4 or 2) and (kind=="water" or not full) then
                state.desperate=true
                local going=beginExcursion(player,state,kind,kind=="water" and full)
                state.desperate=nil
                if going then
                    if state.excursion then state.excursion.desperate=true end
                    state.mindfulnessWatch=nil
                    return true
                end
            end
        end
    end
    if emergency then
        -- Neither an unavailable drink nor the absence of a meal makes
        -- sleeping safe. A bounded in-place hunger benefit is still possible;
        -- a newly available drink takes the queue back immediately.
        state.noEmergencyDrink=criticalWater or nil
        state.careNotice=nil
        local reason
        if criticalFood and state.noConfirmedFood then
            if Controller.hungerOpportunity(player,state) and Controller.criticalHungerRelief(player,state) then return true end
            local started
            started,reason=Controller.hungerPrerequisite(player,state)
            if started then return true end
            -- Starving with raw food and a stove: cook now, not after the moodle passes.
            if Recovery.kitchenMeal(player,state,Clock.wallMs()) then return true end
            if not reason and state.hungerAid and state.hungerAid.tried then reason="Native hunger relief was not confirmed." end
        end
        local message=criticalWater and (full and "Dying of Thirst. No usable water found while the game restricts drinking."
            or "Dying of Thirst. Waiting for safe water.")
            or (full and "Starving to Death. Waiting for the game's eating restriction to end." or "Starving to Death. Waiting for suitable food.")
        if criticalWater and criticalFood then message=message.." Also waiting for suitable food." end
        setPhase(state,"recovering",message..(reason and (" "..reason) or ""),
            criticalWater and (full and "water-restricted" or "water-unavailable") or (full and "food-restricted" or "food-unavailable"))
        return true
    end
    local bedtime=sleepReadiness(player,state)
    if bedtime~="refused" then state.sleepDeclined=nil end
    if sleepAdmitted(bedtime) and Recovery.permit(player,state,"sleep",Clock.wallMs()) then
        -- Both native entry points clear the queue, even with a non-player
        -- successor. Never pass a queued or draining action to either.
        if #queueFor(player)>0 or Actions.nativeBusy(Body.of(player)) then yieldToPlayer(player,state); return true end
        if Recovery.beforeSleep(player,state,Clock.wallMs()) then return true end
        if bedtime=="confirm" then
            ISWorldObjectContextMenu.onConfirmSleep(nil,{internal="YES"},player:getPlayerNum(),nil)
        else ISWorldObjectContextMenu.onSleepWalkToComplete(player:getPlayerNum(),nil) end
        if player:isAsleep() then
            setPhase(state,"sleeping","Sleeping on the ground. Training resumes after waking.")
            return true
        end
        -- The menu/server remains authoritative. A declined submission
        -- leaves care available; don't make the same request every poll.
        state.sleepDeclined,bedtime=true,"refused"
    end
    state.sleepBlock=bedtime
    if bedtime=="dialog" then return true end
    -- A fallback is not reason to skip an actionable treatment or reading,
    -- even in Yoga-only mode. Never mistake an unexplored crate for a book.
    if state.noConfirmedFood and not state.lowHealth then
        if painAvailable(player,state,Clock.wallMs()) and supply(player,state,"pain") then return true end
        if stat(player,"BOREDOM")>=(state.recovery and recoveryPolicy.readAt or 20)
                and comfortSupplyAvailable(player,state,"literature",true)
                and supply(player,state,"literature",false,nil,nil,true,state.recovery and not state.recoveryReadyToScout) then return true end
    end
    return false
end

local function care(player,state)
    Recovery.prepareCare(player,state,Clock.wallMs())
    local acted=chooseCare(player,state)
    if log:enabled() then
        local water,food=Needs.level(player,"water"),Needs.level(player,"food")
        local outcome=acted and state.phase or "nothing-to-do"
        log:change("care", table.concat({water,food,outcome,tostring(state.sleepBlock),tostring(state.noConfirmedFood),
            tostring(state.supplyMissingReason),tostring(state.careNotice)},"|"), {"outcome", outcome, "waterDue", Needs.due(player,"water"), "waterLevel", water, "foodDue", Needs.due(player,"food"), "foodLevel", food, "lowHealth", state.lowHealth, "sleepBlock", state.sleepBlock, "noConfirmedFood", state.noConfirmedFood, "missing", state.supplyMissingReason, "notice", state.careNotice}, player)
    end
    return acted
end

local sleepWaitMessages={
    server="Sleep is needed, but this server does not allow it.",
    cooldown="Waiting for the normal one-hour sleep cooldown to end.",
    pain="The game is blocking sleep because of pain. Waiting for pain to ease.",
    panic="The game is blocking sleep because of panic. Waiting for panic to ease.",
    smell="The game is blocking sleep because of a noxious smell. Move to a suitable spot.",
    exercise="The game has not marked exercise finished. Waiting for it, or use the normal in-game Sleep action.",
    refused="The game refused sleep. Other care is still available; use the normal in-game Sleep action.",
}

-- Sleep not admitted isn't a care action. Report/stop only *after* checking
-- supplies, suitable medicine and useful bounded relief.
local function waitForSleep(player,state)
    local reason=state.sleepBlock
    local message=sleepWaitMessages[reason]
    if not message then return false end
    if reason=="server" and not state.recovery then
        Controller.giveUp(player,"Sleep is needed but this server does not allow it. Recover fatigue before restarting.")
    else setPhase(state,"recovering",message) end
    return true
end

local function practiceReadings(player, meditation, skipStiffness)
    local stats=player:getStats()
    local function read(name)
        local key=CharacterStat[name]
        return key and stats:get(key) or nil
    end
    local body=player:getBodyDamage()
    local parts=not skipStiffness and body and body.getBodyParts and body:getBodyParts()
    local stiff
    if parts then
        for i=0,parts:size()-1 do
            local part=parts:get(i)
            local value=part and part.getStiffness and part:getStiffness()
            if type(value)=="number" then stiff=math.max(stiff or 0,value) end
        end
    end
    local moodles=player:getModData().LSMoodles
    local mindful=type(moodles)=="table" and moodles.MindfulState
    local tier=PracticeCare.nativeTier(type(mindful)=="table" and mindful.Value,meditation or levels(player))
    local smoking=CharacterTrait and CharacterTrait.SMOKER and player.hasTrait and player:hasTrait(CharacterTrait.SMOKER)
    local health=body and body:getOverallBodyHealth()
    local healthSafe=type(health)=="number" and health>0 and health<95 and body.isInfected
        and body:isInfected()==false and body:getNumPartsBleeding()==0 and body.getNumPartsBitten
        and body:getNumPartsBitten()==0 and read("POISON")==0 and read("SICKNESS")==0 and read("FOOD_SICKNESS")==0
        and read("ZOMBIE_INFECTION")==0 and read("ZOMBIE_FEVER")==0
    local painEffect=player.getPainEffect and player:getPainEffect()
    local painDelta=player.getPainDelta and player:getPainDelta()
    local painReliefActive=(type(painEffect)=="number" and painEffect>0) or (type(painDelta)=="number" and painDelta>0)
    return {BOREDOM=read("BOREDOM"),PAIN=read("PAIN"),STRESS=read("STRESS"),stiffness=stiff,painReliefActive=painReliefActive,
        HUNGER=read("HUNGER"),hungerLevel=Needs.level(player,"food"),PANIC=read("PANIC"),UNHAPPINESS=read("UNHAPPINESS"),HEALTH=health,healthSafe=healthSafe,
        healFactor=SandboxVars and SandboxVars.Meditation and SandboxVars.Meditation.HealFactor,
        withdrawal=smoking and read("NICOTINE_WITHDRAWAL") or nil,mindTier=tier}
end

function Controller.mindfulnessEnabled()
    return SandboxVars and SandboxVars.Text and SandboxVars.Text.DividerMeditationNew==true
end

function Controller.mindfulnessClock()
    local hours=Clock.worldHours()
    return hours and hours>=0 and hours*60 or nil,Clock.dayMinutes(120)
end

function Controller.armMindfulnessWatch(player,state,now,plan,readings,fresh)
    if not Controller.mindfulnessEnabled() or not WellnessInfo.supported()
            or (Options.practiceCare and not Options.practiceCare()) then return end
    if not fresh and (state.mindfulnessWatch or (state.mindfulnessWatchNext and now<state.mindfulnessWatchNext)) then return end
    local watch=PracticeCare.watch(plan,readings or practiceReadings(player,nil,true))
    if not watch then return end
    local world,day=Controller.mindfulnessClock()
    local minutes=PracticeCare.receiptMinutes(watch.target,SandboxVars.LS and SandboxVars.LS.MoodUpdate,SandboxVars.DayLength)
    local settle=isClient() and 10000 or 2500
    watch.worldExpires=world and world+minutes
    watch.notBefore=now+settle
    -- Passive only: permit a Lua/server flush even if the tier expires first.
    -- A bounded wall deadline still wins with a missing or frozen clock.
    watch.expires=now+math.max(15000,minutes*math.min(day,1440)*60000/1440+settle)
    state.mindfulnessWatch,state.mindfulnessWatchNext=watch,now+120000
    if watch.target=="hunger" then
        state.hungerAid=state.hungerAid or {tried=true}
        if criticalNeed(player,"food") and state.hungerAid.best then
            -- Within one starvation episode, oscillations above the previous low are not net progress.
            watch.before=math.min(watch.before,state.hungerAid.best)
        end
    end
end

function Controller.observeMindfulness(player,state,head,now)
    local watch=state.mindfulnessWatch
    if not watch then return end
    local world=Controller.mindfulnessClock()
    local expired=(watch.worldExpires and world and world>=watch.worldExpires and now>=watch.notBefore) or now>=watch.expires
    if expired or not Controller.mindfulnessEnabled()
            or (Options.practiceCare and not Options.practiceCare())
            or (criticalNeed(player,"water") and (watch.target~="hunger" or not state.noEmergencyDrink
                or comfortSupplyAvailable(player,state,"water",true))) or (criticalNeed(player,"food") and watch.target~="hunger") then
        if watch.target=="hunger" and state.hungerAid then
            if not expired then state.hungerAid=nil -- displaced by a real priority, not a failed attempt
            elseif not state.hungerAid.helped or (criticalNeed(player,"food")
                    and (Tiers.current(player,"meditation") or watch.targetTier)>=watch.targetTier) then
                state.hungerAid.failed=true
            end
        end
        state.mindfulnessWatch=nil
        return
    end
    -- Ordinary training may coexist only with no direct matching benefit.
    if head and (not Actions.mine(head,"autopilot") or not Controller.canShareMindfulnessWatch(state,state.phase)) then
        state.mindfulnessWatch=nil
        return
    end
    local readings=practiceReadings(player,nil,true)
    if (watch.target=="pain" and readings.painReliefActive) or (watch.target=="health" and not PracticeCare.healingEnabled(readings.healFactor)) then
        state.mindfulnessWatch=nil; return
    end
    if PracticeCare.observed(watch,readings) then
        if watch.target=="hunger" and state.hungerAid then
            state.hungerAid.helped=true
            if criticalNeed(player,"food") then state.hungerAid.best=readings.HUNGER end
        end
        state.mindfulnessWatch=nil
        log:event("relief.observed", {"target", watch.target, "before", watch.before, "tier", readings.mindTier}, player)
        state.practiceCareNotice="Observed " .. (watch.target=="health" and "health improve" or watch.target .. " ease")
            .. " after native Mindfulness became active."
        state.practiceCareNoticeUntil=now+5000
    end
end

-- A plan entry's native practice (Meditation, Yoga). Without strict, only whether Lifestyle has it at all:
-- enough to admit a plan. With strict, whether it could start now: Lifestyle's own gate, the seat and the gear.
function Controller.entryGate(player,kind,strict,handsOwed)
    if kind~="meditation" and kind~="yoga" then return false,"This activity cannot be started yet." end
    local ok,reason=available(player,kind)
    if not ok or not strict then return ok,reason end
    local gate=kind=="meditation" and meditationGate(player) or yogaAdmission(player)
    if not gate.ready then return false,gate.reason or "Lifestyle's requirements are not met."end
    if player:isSittingOnFurniture() or player:getModData().IsSittingOnSeat then return false,"Sitting on furniture." end
    local med,yoga=levels(player)
    -- Hands held by another entry's practice are put back first, so they are not a reason to wait.
    if not handsOwed and not careGearSafe(player,kind,kind=="meditation" and med or yoga) then return false,"Hands or bags need clearing first." end
    return true
end

-- Starts one session of a plan entry as a care course, so every need can still break it off (updateCarePractice).
-- Returns the course once it runs, true while it is still getting ready (standing or sitting), false when it did not start.
function Controller.trainEntry(player,state,kind,idle)
    local now=Clock.wallMs()
    local med,yoga=levels(player)
    local rank=kind=="yoga" and yoga or med
    -- A session ends on its own; maxMs is only a watchdog, the same cap Autopilot's Yoga bridge has.
    local course={kind=kind,need="training",idle=idle or nil,maxMs=math.min(450000,240000+math.floor(rank/4)*90000),
        startedAt=now,rank=rank,before=practiceReadings(player,med),earlierRecovery=true}
    state.postureSettling=nil
    if Controller.trainForCare(player,state,course) then return course end
    if state.pending and #state.pending>0 then return true end
    if state.postureSettling or state.phase=="sitting" or state.phase=="between" and state.cycleUntil then return true end
    if state.practiceCare==course then state.pending,state.practiceCare=nil,nil end
    return false
end

local function practiceCare(player,state,now,m,y,meditation,yoga,training,reading,pain,hungerOnly,healthOnly,preview)
    local retry=state.utilityTierRetry
    if retry and (now<retry.startedAt or now>=retry.expires) then state.utilityTierRetry=nil; retry=nil end
    local cooling=state.practiceCareNext and now<state.practiceCareNext
    local sleepForRelief=state.sleepBlock=="pain" or state.sleepBlock=="panic"
    if (cooling and not healthOnly and not retry and not state.recovery and not state.noConfirmedFood and not sleepForRelief)
            or Controller.practiceBlocked(state,now) then return false end
    local seated=state.recovery and player:isSittingOnFurniture()
    local readings=practiceReadings(player,meditation)
    local nextAt=state.practiceCareNext
    if retry and not healthOnly then nextAt=nil end
    if healthOnly then
        local sample=state.healSample
        local hp=readings.HEALTH
        -- With little HP left, don't spend several world minutes building a
        -- tier while health is dropping. Require a continuously watched
        -- quiet interval before starting; pre-existing Perfect can passively heal.
        local continuous=sample and now>=sample.at and now-sample.at<=1000
        local stable=continuous and hp and hp>=sample.health-0.01
        if not readings.healthSafe then state.healSample=nil; return false end
        state.healSample={health=hp,at=now,since=stable and sample.since or now}
        if (readings.mindTier or 0)<3 and now-state.healSample.since<1000 then return false end
        retry=nil
    end
    local meditationReady=not seated and m.ready and careGearSafe(player,"meditation",meditation)
    local yogaReady=not seated and y.ready and careGearSafe(player,"yoga",yoga)
    local course,passive=PracticeCare.choose({now=now,nextAt=nextAt,
        meditationRank=meditation,yogaRank=yoga,
        meditationReady=meditationReady,
        yogaReady=yogaReady,
        boredom=readings.BOREDOM,pain=readings.PAIN,stress=readings.STRESS,stiffness=readings.stiffness,
        reading=reading,painTreatment=pain,painReliefActive=readings.painReliefActive,
        preferTraining=not state.sleepBlock and training or nil,recovery=state.recovery,sleepRelief=sleepForRelief,
        hunger=readings.HUNGER,hungerLevel=readings.hungerLevel,withdrawal=readings.withdrawal,mindTier=readings.mindTier,
        panic=readings.PANIC,health=readings.HEALTH,healthSafe=readings.healthSafe,healFactor=readings.healFactor,
        unhappiness=readings.UNHAPPINESS,unhappinessReady=WellnessInfo.supported(),
        sleepBlocked=state.sleepBlock=="panic",confirmedFood=not state.noConfirmedFood,
        mindfulEnabled=Controller.mindfulnessEnabled() and WellnessInfo.supported(),
        hungerOnly=hungerOnly,healthOnly=healthOnly,renewHunger=not state.hungerAid or state.hungerAid.helped,
        hungerBridge=not healthOnly and state.noConfirmedFood and Controller.bridgeWanted(player,state) or nil,
        acquireHunger=not (state.hungerAid and state.hungerAid.tried and not state.hungerAid.helped)})
    if preview then return course end
    -- What chooses is the combined readiness: Lifestyle's own gate and the gear
    -- (hands, bags) the practice needs; the raw gates are kept beside it.
    log:change("relief", (course and course.kind.."|"..course.need or "none")..(passive and "|passive" or "")
            ..tostring(m.ready)..tostring(y.ready)..tostring(meditationReady)..tostring(yogaReady)..tostring(reading)..tostring(pain), {"chosen", course and course.kind or "none", "need", course and course.need, "effect", course and course.target, "passive", passive and passive.target, "meditationReady", meditationReady, "yogaReady", yogaReady, "meditationNative", m.ready, "yogaNative", y.ready, "reading", reading, "painkillers", pain, "hungerOnly", hungerOnly, "healthOnly", healthOnly, "mindTier", readings.mindTier, "withdrawal", readings.withdrawal, "stiffness", readings.stiffness}, player)
    if passive then Controller.armMindfulnessWatch(player,state,now,passive,readings,
        hungerOnly and not (state.mindfulnessWatch and state.mindfulnessWatch.target=="hunger")) end
    if not course then
        if retry then state.utilityTierRetry=nil end
        return false
    end
    if course.target=="hunger" and (readings.BOREDOM or 0)>=10 and not player:tooDarkToRead()
            and comfortSupplyAvailable(player,state,"literature",true,true)
            and supply(player,state,"literature",false,nil,nil,true,true) then return true end
    course.startedAt,course.before=now,readings
    course.rank=course.kind=="yoga" and yoga or meditation
    course.earlierRecovery=state.recovery==true
    course.lowHealthHeal=healthOnly or nil
    if not healthOnly and Options.minimumTier and course.need~="unhappiness" and not course.hungerPrerequisite then
        local desired=Tiers.clamp(course.kind,Options.minimumTier("recovery",course.kind),course.rank)
        if desired>0 and Tiers.current(player,course.kind)~=nil then
            course.tierMinimum={kind=course.kind,target=desired}
            course.tierMaxMs=math.max(course.maxMs,course.kind=="meditation" and recoveryTierMs[desired] or 0)
            course.tierSleepBlocked=state.sleepBlock=="panic"
        end
    end
    if retry then
        local tier=course.tierMinimum
        if not tier or course.kind~=retry.kind or course.need~=retry.need or course.target~=retry.effect
                or tier.target~=retry.tier then
            state.utilityTierRetry=nil
            if cooling then return false end
        else course.tierRetry=true end
    end
    if not hungerOnly and not healthOnly and not course.hungerPrerequisite and Controller.pinRecoveryTier(player,state,course) then
        state.utilityTierRetry=nil
        return Controller.runRecoveryTierCourse(player,state,course,now)
    end
    state.postureSettling=nil
    if Controller.trainForCare(player,state,course) then state.utilityTierRetry=nil; return true end
    -- Posture changes are their own native batches and must settle before
    -- choosing again. Failed admission is not a successful care attempt.
    if state.pending and #state.pending>0 then return true end
    -- Standing up for this practice and waiting for the posture to settle: the
    -- tick stops here, or resting would sit the survivor straight back down.
    if state.recovery and state.postureSettling then return true end
    if (course.target=="hunger" or sleepForRelief or state.recovery)
            and (state.phase=="sitting" or state.phase=="between" and state.cycleUntil) then return true end
    if state.practiceCare then
        state.pending,state.practiceCare=nil,nil
    end
    state.utilityTierRetry=nil
    return false
end

-- The shared survival scheduler calls this only after intake and its
-- competing safety gates. Do not run unrelated practice at very low HP.
function Controller.lowHealthHealing(player,state,now)
    local med,yoga=levels(player)
    return practiceCare(player,state,now,meditationGate(player),{ready=false},med,yoga,nil,nil,nil,false,true)
end

-- No training while critically hungry: either a single bounded own practice
-- or a queue-free, time-limited wait for an actual change in the hunger stat.
function Controller.criticalHungerRelief(player,state)
    local msg=state.noEmergencyDrink and "Critical thirst and hunger. Watching for native hunger relief while rechecking for safe water or food."
        or "Critical hunger. Watching for native hunger relief; suitable food still comes first."
    local watch=state.mindfulnessWatch
    if watch and watch.target=="hunger" then
        local tier=Tiers.current(player,"meditation")
        if state.hungerAid and state.hungerAid.helped and tier and tier<watch.targetTier then
            state.mindfulnessWatch=nil -- the last badge helped and is spent; allow renewal now
        else
            setPhase(state,"recovering",msg,state.noEmergencyDrink and "water-unavailable" or "food-unavailable")
            return true
        end
    end
    local now=Clock.wallMs()
    local med,yoga=levels(player)
    if practiceCare(player,state,now,meditationGate(player),yogaAdmission(player),med,yoga,nil,nil,nil,true) then return true end
    if state.mindfulnessWatch and state.mindfulnessWatch.target=="hunger" then
        setPhase(state,"recovering",msg,state.noEmergencyDrink and "water-unavailable" or "food-unavailable")
        return true
    end
    return false
end

local function waitForYoga(player,state,gate,bored)
    if gate.kind=="endurance" then
        restForYoga(player,state,gate.reason)
    elseif gate.kind=="embarrassment" and sit(player,state) then
        setPhase(state,"recovering",bored and "Waiting for embarrassment to fade so yoga can relieve boredom."
            or "Waiting for Lifestyle embarrassment to fade before the next yoga session.", gateCode("yoga"),gate.reason)
    end
end

-- Only continuously sampled empty admission time earns a distance/posture
-- request. A queued action, inspection, or an unobserved pause doesn't.
local function sampleRecoveryIdle(state,now)
    local previous=state.recoveryIdleLast
    if not previous or now<previous or now-previous>=recoveryPolicy.quietGapMs then
        -- The pause was one of Autopilot's own actions (standing up, a practice,
        -- a bite): the player was no more present than before, so the clock
        -- carries on. A takeover clears idleCarry; a very long gap does not count.
        if state.idleCarry and state.recoveryIdleAt and now>=state.recoveryIdleAt and previous and now>=previous and now-previous<900000 then
            state.recoverySitAttempted=nil
        else
            state.recoveryIdleAt,state.recoverySitAttempted=now,nil
        end
    end
    state.idleCarry=nil
    state.recoveryIdleLast=now
    state.recoveryReadyToScout=Recovery.permit(state.player,state,"early",now)
end

local function restNaturally(player,state,endurance)
    if endurance==nil or Endurance.full(endurance) then
        state.recoverySitAttempted=nil
        return false
    end
    -- Standing still already allows native recovery near full; don't
    -- toggle posture for the last fraction. Never unseat or hold a queue.
    local stoodAt=state.yogaStandCompletedAt
    local justStood=stoodAt and Clock.wallMs()-stoodAt>=0 and Clock.wallMs()-stoodAt<5000
    if not state.recoverySitAttempted and not justStood
            and endurance<recoveryPolicy.sitBelow
            and not player:isSitting() and not player:isSitOnGround() and not player:isSittingOnFurniture()
            and not player:getModData().IsSittingOnSeat and not (player.isGettingUp and player:isGettingUp()) then
        state.recoverySitAttempted=true
        player:reportEvent("EventSitOnGround")
    end
    setPhase(state,"resting","Letting endurance recover naturally. Other actions can start.")
    return true
end

-- These preventive bites/sips are idle opportunities, not a reason to
-- interrupt an action or to delay sleep, pain treatment, or other normal care.
local function earlyRecoverySupply(player,state,localOnly)
    local full=player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN)>=3
    for _,kind in ipairs({"water","food"}) do
        local need=stat(player,kind=="water" and "THIRST" or "HUNGER")
        if kind=="water" or not full then
            if need>=recoveryPolicy.supplyAt and need<Consumables.careThreshold then
                if supply(player,state,kind,kind=="water" and full,nil,nil,true,localOnly) then return true end
            elseif kind=="food" and Needs.diet(player)>0 then
                -- The optional diet meal: looked for at most every 30 s, never favourite food.
                local now=Clock.wallMs()
                if not (state.dietNext and now<state.dietNext) then
                    state.dietEating=true
                    Consumables.dietFor=player
                    local ok,went=pcall(supply,player,state,kind,false,nil,nil,true,localOnly)
                    if not ok or not went then state.dietEating=nil end
                    Consumables.dietFor=state.dietEating and player or nil
                    if not ok then error(went,0) end
                    if went then return true end
                    state.dietNext=now+30000
                end
            end
        end
    end
    return false
end

-- Reading a tall building is the one costly thing the place search does: say what it cost,
-- when it was worth noticing (at most once in twenty seconds).
function Nearby.onScan(info,player)
    local now=Clock.wallMs()
    if (info.scanMs or 0)<20 and (info.tiles or 0)<1500 then return end
    if Controller.scanLogAt and now>=Controller.scanLogAt and now-Controller.scanLogAt<20000 then return end
    Controller.scanLogAt=now
    log:event("scout.scan", {"ms", info.scanMs, "tiles", info.tiles, "rooms", info.scope and #info.scope.rooms, "floors", info.scope and #info.scope.floors, "unloaded", info.unloadedSquares, "containers", info.containerCount, "truncated", info.truncated or nil}, player)
end

-- Looked into a container that was not explored, waited the bounded time, and it is explored
-- with nothing in it. The game never says a multiplayer container is empty, so this is a
-- decision with a time to look once more (Hints), not a proof; it never makes the
-- container unknown again in between.
function Controller.noteLookedEmpty(player,state,trip,now)
    local target=trip.target
    local container=target and target.container
    if not container or not target.key then return end
    local ok,explored,size=pcall(function() return container:isExplored(),container:getItems():size() end)
    if not ok or not explored or size>0 then return end
    -- A container taken out of the world on the way (its tile still there) gets no look.
    if not target.part then
        local ok2,index=pcall(function()
            local parent=container.getParent and container:getParent()
            if parent==nil and container.getParent then return -1 end
            return parent and parent.getObjectIndex and parent:getObjectIndex() or 0
        end)
        if ok2 and (require("SecondNature/Core/Lang/Num").of(index, 0))<0 then return end
    end
    local key=target.key:gsub("^unknown:","")
    if Hints.lookedEmpty(state.hints,key,container,now) then
        local _,record=Hints.verdict(state.hints,key,container,now)
        log:event("trip.looked-empty", {"need", trip.kind, "key", key, "looks", record and record.looks, "recheckInS", record and record.recheckAt and math.floor((record.recheckAt-now)/1000) or nil}, player)
        return true
    end
end

-- A stop on the walk through the place's rooms was reached. Look around from here (the loaded
-- rooms are already in the scan; arriving loads the ground beyond), use what is usable, drain what
-- is known and open what is unopened nearby, then go on to the nearest room section still unvisited,
-- one floor per hop; when nothing is left, or danger, a need or the permission says stop, come home.
-- True when another leg was queued.
local exploreLegLimit=60
function Controller.exploreSettle(player,state,trip,now)
    local origin=resolveOrigin(trip.origin)
    -- The walk's progress belongs to the building the stop is in: another building's own, when it is next door.
    local Explore=require "SecondNature/Autopilot/Explore"
    local scope=trip.target.exploreScope or Places.scope(origin or player:getSquare(),Outdoors.placeSettings())
    local progress=scope and Explore.progress(state.hints,scope)
    if progress then Explore.arrived(progress,trip.target.explore) end
    Nearby.invalidate(player)
    Supplies.refreshNearby(player)
    state.travelScan=nil
    if supply(player,state,trip.kind,trip.onlyWorldWater,nil,nil) then
        Controller.scoutTrace(player,state,trip,"care-queued","usable-supply-selected")
        trip.stage="care"
        Nearby.invalidate(player)
        return true
    end
    local outing=trip.outing
    outing.exploreLegs=(outing.exploreLegs or 0)+1
    local why
    if not scope then why="the-place-could-not-be-read"
    elseif Recovery.danger(player)~="clear" then why="danger"
    elseif outing.exploreLegs>=exploreLegLimit then why="leg-limit"
    else
        trip.stage="errands"
        local nextTarget=nearbyTarget(player,state,trip.kind,trip.onlyWorldWater,true)
        trip.stage="inspect"
        if nextTarget then
            Controller.scoutTrace(player,state,trip,"explore-next",nextTarget.explore and "next-section" or "found-in-place")
            if tryExcursion(player,state,trip.kind,trip.onlyWorldWater,nil,nextTarget) then return true end
            why="no-route-to-next-stop"
        else why="nothing-left-to-look-at" end
    end
    if scope then
        local summary=Explore.summary(scope,progress)
        local list={}
        for index,room in ipairs(summary.unreached) do
            if index>6 then list[#list+1]="..."; break end
            list[#list+1]=tostring(room.name~="" and room.name or room.id).."@"..room.z..": "..room.reason
        end
        log:event("explore.done", {"need", trip.kind, "why", why, "rooms", summary.rooms, "floors", summary.floors, "sections", summary.sections, "visited", summary.visited, "legs", summary.legs, "unreached", #summary.unreached, "reasons", #list>0 and table.concat(list," | ") or nil}, player)
    end
    if why=="nothing-left-to-look-at" then
        trip.stage,trip.openedWindow="errands",true
        outing.turns=outing.turns+1
    else
        trip.stage="care"
    end
    state.careNotice="Finished looking through the rooms for this supply."
    return false
end

-- At a witnessed stop, share the same owned supply/fixture admission as
-- normal care. Choose known supplies before looking into another container.
-- Reopen a need only for measurably incomplete portions. Eight witnessed turns
-- bound a pantry of tiny snacks or needs fluctuating in multiplayer.
function Controller.continueErrands(player,state,now)
    local trip=state.excursion
    if not trip or (trip.stage~="errands" and trip.stage~="urgent") or not Options.searchNearby()
            or atOrigin(player:getSquare(),trip.origin) or trip.outing.turns>=8 then return false end
    local origin=resolveOrigin(trip.origin)
    if not origin or not Find.permitted(player, origin) then return false end
    local served=trip.outing.served
    local full=player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN)>=3
    local function admitted(queued)
        if queued and state.excursion==trip and (state.supplyKind or state.fluidSupply or state.lifestyleCourse or state.lifestylePickup) then
            trip.stage,trip.localErrand="care",true
            if trip.walkTiming then trip.walkTiming.invalid=true end
        end
        return queued and (state.phase~="seated" or state.pending~=nil)
    end
    local function stock(kind,urgent,localOnly)
        local renewed=urgent and Needs.due(player,kind)
        -- Outside, only what is within reach of here: one visit, then straight back.
        return (not served[kind] or renewed) and (kind~="food" or not full)
            and admitted(supply(player,state,kind,kind=="water" and full,nil,nil,true,localOnly or trip.stage=="urgent" or trip.outdoor))
    end
    local function needs(kind)
        local value=stat(player,kind=="water" and "THIRST" or "HUNGER")
        return Needs.due(player,kind) or (state.careNeeds[kind] and value>(state.recovery and recoveryPolicy.remainder or Needs.residualThreshold))
    end
    local function intake(water,food,urgent)
        if water and food and (stock("water",urgent,true) or stock("food",urgent,true)) then return true end
        return water and stock("water",urgent) or food and stock("food",urgent) or false
    end
    local urgentWater,urgentFood=criticalNeed(player,"water"),criticalNeed(player,"food")
    if urgentWater or urgentFood then
        if intake(urgentWater,urgentFood,true) then return true end
        -- Only continue a blind search already admitted for the critical need.
        if trip.stage=="errands" and trip.target and trip.target.unknown and Recovery.danger(player)=="clear" and not trip.outdoor
                and ((trip.kind=="food" and urgentFood and not full) or (trip.kind=="water" and urgentWater)) then
            return beginExcursion(player,state,trip.kind,trip.kind=="water" and full)
        end
        return false
    end
    if state.lowHealth then
        return intake(needs("water"),needs("food"))
    end
    if trip.stage=="urgent" then return false end
    if trip.outdoor then return intake(needs("water"),needs("food")) end
    if (state.recovery or state.backgroundPractice) and not trip.openedWindow then
        trip.openedWindow=true
        state.cooperativePending={}
        if Controller.waitCooperativeWindow(player,state,now) then return true end
    end
    local bedtime=sleepReadiness(player,state)
    if sleepAdmitted(bedtime) or bedtime=="dialog"
            or state.cycle and atSkillGoal(player,state) then return false end
    if intake(needs("water"),needs("food")) then return true end
    if Recovery.refill(player,state,now) then
        trip.stage,trip.localErrand="care",true
        if trip.walkTiming then trip.walkTiming.invalid=true end
        return true
    end
    local radius=math.min(Options.searchRadius(),trip.outing.radius)
    local target=LifestyleCare.ready(player,state,now,state.collectNearby,radius,origin,served)
    if target and admitted(lifestyleCare(player,state,target,now)) then return true end
    if stock("pain") then return true end
    if state.recovery then
        for _,kind in ipairs({"water","food"}) do
            local value=stat(player,kind=="water" and "THIRST" or "HUNGER")
            if value>=recoveryPolicy.supplyAt and value<Consumables.careThreshold and stock(kind) then return true end
        end
    end
    local meditation=state.tierGoal and state.tierGoal.kind=="meditation"
        or state.cycle and state.mode~="yoga" and (state.backgroundPractice or levels(player)<10)
        and not (state.cycle.owed=="yoga" and yogaAdmission(player).ready and meditationGate(player).kind~="boredom")
    local boredom=(state.recovery or meditation or bedtime) and not served.literature and not player:tooDarkToRead()
        and stat(player,"BOREDOM") or 0
    if boredom>=(state.recovery and recoveryPolicy.readAt or 20) and stock("literature") then return true end
    return Recovery.danger(player)=="clear" and Controller.lookInside(player,state,boredom)
end

-- Use an unopened container or an unvisited room only for an outstanding need.
function Controller.lookInside(player,state,boredom)
    if not Options.searchNearby()
            or state.noConfirmedFood and Controller.hungerOpportunity(player,state) then return false end
    state.recoveryUnknown=true
    local started=false
    local served=state.excursion and state.excursion.outing.served
    for _,kind in ipairs({"water","food","literature"}) do
        local wanted=kind=="literature" and boredom>=20
            or kind=="water" and Needs.due(player,"water")
            or kind=="food" and Needs.due(player,"food")
                and player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN)<3
        local worldOnly=kind=="water" and player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN)>=3
        if wanted and not (served and served[kind]) then
            local target=nearbyTarget(player,state,kind,worldOnly)
            if target and target.unknown then started=tryExcursion(player,state,kind,worldOnly,nil,target); if started then break end end
        end
    end
    state.recoveryUnknown=nil
    return started
end

function Controller.fetchWater(player,state)
    state.travelPeek=true
    local target=nearbyTarget(player,state,"water",true,nil,true)
    local started=target and not target.unknown and beginExcursion(player,state,"water",true,nil,nil,true,true) or false
    state.travelPeek=nil
    if started and state.excursion then state.excursion.refill=true end
    return started
end

-- ------------------------------------------------------------- idle study

-- Read a skill book Supplies.skillBook chose (or Runner.supply found on the shelf a trip came to).
-- One out of reach of the hands is borrowed and goes back once the reading ends, however it ends;
-- the loan is saved with the survivor's other plan loans, so a quit in the middle puts it back too.
-- opts.source says what it is for: "plan" (training waits for it, or has nothing else to do) or "idle".
function Controller.readBook(player,state,now,book,opts)
    opts=opts or {}
    if player:tooDarkToRead() then return false,"too-dark" end
    local item=book.item
    local loan=not book.inHand and loanFor(player,state,item) or nil
    if loan then
        loan.defer,loan.plan,loan.activity,loan.held=true,true,"books",true
        -- Idle reading is not part of any plan's card.
        loan.quiet=opts.source~="plan"
        state.loanActivities=state.loanActivities or {}
        state.loanActivities.books=true
        Runner.saveLoans(player,state)
    end
    state.study={item=item,loan=loan,read=book.read,pages=book.pages,skill=book.skill,startedAt=now,source=opts.source or "idle",
        perk=book.perk,perkId=book.perkId,fullType=book.fullType,multiplier=book.current}
    local purpose=opts.source=="plan" and (opts.waiting and " while training waits." or " before training it.") or " while nothing needs doing."
    local queued=ownBatch(player,state,"studying","Reading "..Name.of(item, "item").." for "..book.skill..purpose,function()
        if item:getContainer()~=player:getInventory() then ISInventoryPaneContextMenu.transferIfNeeded(player,item) end
        ISTimedActionQueue.add(ISReadABook:new(player,item))
    end)
    log:event("idle.study", {"book", Describe.item(item), "skill", book.skill, "level", book.level, "levels", book.from.."-"..book.to, "pagesRead", book.read, "pages", book.pages, "multiplier", book.current, "sets", book.multiplier, "for", state.study.source, "borrowed", loan~=nil, "queued", queued}, player)
    if not queued then
        if loan then loan.defer,loan.held=nil,nil end
        state.study=nil
        return false,"not-queued"
    end
    return true
end

-- However the reading ended: the book may go back, and what it gave is logged, by pages and by the multiplier.
function Controller.closeStudy(player,state,now,cause)
    local study=state.study
    if not study then return end
    state.study=nil
    if study.loan then study.loan.defer,study.loan.held=nil,nil end
    local Books=require "SecondNature/Autopilot/Books"
    local result=Books.receipt(player,study)
    log:event("idle.study.end", {"book", Describe.item(study.item), "skill", study.skill, "cause", cause, "pagesBefore", study.read, "pagesAfter", result.pagesAfter, "pages", study.pages, "multBefore", result.multBefore, "multAfter", result.multAfter, "finished", result.finished, "progressed", result.progressed, "ranMs", now-study.startedAt}, player)
    state.idleStudyEnd={at=now,cause=cause,progressed=result.progressed}
    Books.noted(player,state,study,result,cause,now)
end

-- What puts the book down, checked on every tick while reading. Idle reading gives way to the same
-- needs that keep idle work from starting, so it never starts again at once; reading for the plan, to
-- what the plan's own work gives way to.
function Controller.studyBreak(player,state,now,urgent,bedtime)
    if state.study and state.study.source=="plan" then
        if state.contextVisible then return urgent and "critical-food-or-water" or nil end
        return Controller.planNeed(player,state,now,urgent,bedtime) or Recovery.otherAutomation(player) and "other-automation" or nil
    end
    local held=Controller.idleHeld(player,state,now)
    return urgent and "critical-food-or-water"
        or held~="tired" and held
        or not state.contextVisible and painAvailable(player,state,now) and "painkillers-available"
        or not state.contextVisible and lifestyleReady(player,state,now) and "lifestyle-care"
        or stat(player,"BOREDOM")>=interruptBoredom and Controller.polled(player,state,"literature",true) and "boredom-reading"
        or Recovery.otherAutomation(player) and "other-automation"
        or (not Options.idleStudy or not Options.idleStudy()) and "turned-off"
        -- Mindfulness lapsed while reading: renewing it comes first, by the
        -- very test that starts it, so the book is picked up again after.
        or Controller.prepareReady(player,state,now) and "prepare-mindfulness"
        or nil
end

function Controller.finishTierGoal(player,state)
    local goal=state.tierGoal
    state.active,state.trainingKind=false,nil
    closePractice(state)
    if state.pending then clearOwned(player,state) end
    -- Reached: nothing to carry on with after loading.
    Recovery.rememberJob(player,nil)
    state.endPhase,state.endMessage="complete","Reached "..(Tiers.label(goal.kind,goal.target) or "the selected tier")..". Practice finished."
    setPhase(state,state.endPhase,state.endMessage)
    showSessionEnd(player,state)
end

-- Count only observed idle time at the native gate, and only elapsed time
-- with the same owned practice. Human work and pauses aren't failed attempts.
local function budget(goal,now,key,elapsed)
    local before=goal[key]
    if before and now>=before and now-before<=2500 then goal[elapsed]=(goal[elapsed] or 0)+now-before end
    goal[key]=now
    return goal[elapsed] or 0
end

-- Strict Recovery is a single objective anchored to a practice Recovery chose
-- for a real need. It is neither a training turn nor a buff maintenance loop.
function Controller.strictRecoveryEnabled(state)
    return state.mode=="recovery" and Options.strictRecoveryTier and Options.strictRecoveryTier()==true
        and (not Options.practiceCare or Options.practiceCare())
end

function Controller.pinRecoveryTier(player,state,course)
    local minimum=course.tierMinimum
    if state.recoveryTier or not minimum or not Controller.strictRecoveryEnabled(state)
            or not WellnessInfo.supported() or player:getModData().IsSittingOnSeat then return false end
    local selected=Options.minimumTier("recovery",course.kind)
    local suppressed=state.recoveryTierSuppressed and state.recoveryTierSuppressed[course.kind]
    if suppressed==selected then return false end
    local current=Tiers.current(player,course.kind)
    local floor=course.need=="mindfulness" and course.targetTier or 0
    local target=math.max(minimum.target,floor)
    -- No reason to hold the queue for a badge already active. The useful
    -- ordinary action may still proceed under the usual relief rules.
    if current==nil or current>=target or Tiers.clamp(course.kind,target,course.rank)~=target then return false end
    local goal={kind=course.kind,target=target,selected=selected,floor=floor,best=current}
    state.recoveryTier,course.strictTier=goal,goal
    return true
end

function Controller.endRecoveryTier(state,goal,now,result,reason)
    state.recoveryTier,goal.result=nil,result
    if goal.prepare then
        -- Built ahead of need, never for one: nothing to suppress. Reached, it
        -- rests a while; refused, much longer. A cancel needs no rest: the idle
        -- permit and Lifestyle's gate already keep it from starting again.
        state.idlePrepareNext=result=="failed" and now+1800000 or result=="met" and now+300000 or nil
        log:event("idle.prepare.end", {"result", result, "reason", reason, "target", goal.target, "best", goal.best}, state.player)
    elseif result=="failed" then
        -- Don't immediately reseed the same failed minimum from the same
        -- lingering symptom. Ordinary Recovery keeps looking after needs.
        state.recoveryTierSuppressed=state.recoveryTierSuppressed or {}
        state.recoveryTierSuppressed[goal.kind]=goal.selected
    end
    state.tierNotice,state.tierNoticeUntil=reason,now+15000
end

function Controller.missRecoveryTier(state,goal,now,finished)
    local key=finished and "attempts" or "launchMisses"
    goal[key]=(goal[key] or 0)+1
    if goal[key]>=tierAttempts then
        Controller.endRecoveryTier(state,goal,now,"failed",finished
            and "Lifestyle did not reach the Autopilot tier after four completed practices."
            or "Lifestyle repeatedly could not start or finish the Autopilot practice.")
    else
        goal.nextAt=now+Controller.cooperativeWindowMs
    end
end

function Controller.runRecoveryTierCourse(player,state,course,now)
    if Controller.trainForCare(player,state,course) then return true end
    if state.practiceCare==course then
        -- A native menu call with no admitted timed action is not a practice.
        state.practiceCare,state.pending=nil,nil
        if course.target=="hunger" then state.hungerAid=nil end
        if state.recoveryTier==course.strictTier then Controller.missRecoveryTier(state,course.strictTier,now,false) end
    end
    -- Posture preparation and a newly occupied queue keep the same objective.
    return true
end

function Controller.resumeRecoveryTier(player,state,now,med,yoga)
    local goal=state.recoveryTier
    if not goal then return false end
    if state.excursion or state.contextVisible or state.inspectingUI or (getGameSpeed and getGameSpeed()==0) then return false end
    if goal.nextAt and now<goal.nextAt then return true end
    local rank=goal.kind=="meditation" and med or yoga
    local gate=goal.kind=="meditation" and meditationGate(player) or yogaAdmission(player)
    local blocked=not gate.ready or player:isSittingOnFurniture() or player:getModData().IsSittingOnSeat
        or not careGearSafe(player,goal.kind,rank)
    local held=goal.prepare and Controller.idleHeld(player,state,now)
    if goal.prepare and (blocked or held) then
        -- Optional work holds nothing: it gives way rather than waits, so a
        -- tier a real need calls for is never kept out by this one.
        Controller.endRecoveryTier(state,goal,now,"cancelled",blocked
            and "Lifestyle does not allow Meditation here now. Building Mindfulness ahead waits."
            or Controller.heldText(held))
        return false
    end
    if blocked then
        goal.waiting="Autopilot tier pending: "..(Tiers.label(goal.kind,goal.target) or "selected tier")
            ..". Waiting for Lifestyle's requirements or safe equipment."
        -- Normal care may remove the blocker, including a different useful
        -- practice. It cannot create another strict objective while this waits.
        return false
    end
    goal.waiting=nil
    return Controller.runRecoveryTierCourse(player,state,{kind=goal.kind,need="tier",strictTier=goal,
        earlierRecovery=true,rank=rank,startedAt=now,before=practiceReadings(player,med,true)},now)
end

function Controller.preparingEnabled(state)
    return state.mode=="recovery" and Options.idlePrepare~=nil and Options.idlePrepare()==true
        and (not Options.practiceCare or Options.practiceCare())
end

-- Why optional idle work must stop or may not start: someone at the controls,
-- a need, sleep, low health or low endurance. One rule for starting, carrying
-- on and resuming, so what stops it never lets it start straight away again.
function Controller.idleHeld(player,state,now)
    if state.guard then return "danger" end
    -- A zombie that slips out of view has not gone: the same quiet wait as
    -- after the player, even while away.
    local seen=state.dangerSeenAt
    if seen and now>=seen and now-seen<Recovery.dangerQuietMs then return "after-danger" end
    if not Recovery.permit(player,state,"idle",now) then return "player-present" end
    if Needs.due(player,"water") then return "thirst" end
    if Needs.due(player,"food") then return "hunger" end
    if state.lowHealth then return "low-health" end
    if sleepAdmitted(sleepReadiness(player,state)) then return "sleep" end
    local endurance=Endurance.read(player)
    if endurance~=nil and not Endurance.full(endurance) and endurance<recoveryPolicy.sitBelow then return "tired" end
    return nil
end

function Controller.heldText(held)
    if held=="player-present" then return "You are at the controls. Building Mindfulness ahead waits until you step away." end
    if held=="danger" or held=="after-danger" then return "Danger nearby. Building Mindfulness ahead waits until it has been quiet a while." end
    return "Something needs doing ("..held.."). Building Mindfulness ahead waits."
end

-- Whether prepareTier would start now: the goal it would set, or why not.
function Controller.prepareReady(player,state,now)
    if not Controller.preparingEnabled(state) then return nil,"off" end
    if not Tiers.lifestylePresent() or not Tiers.wellnessEnabled() or not Controller.mindfulnessEnabled()
            or not WellnessInfo.supported() then return nil,"no-mindfulness" end
    if state.recoveryTier then return nil,"tier-pending" end
    if state.idlePrepareNext and now<state.idlePrepareNext and state.idlePrepareNext-now<=1800000 then return nil,"resting" end
    if state.postureRetryAt and now<state.postureRetryAt and now>=state.postureRetryAt-60000 then return nil,"posture-failed" end
    local med=levels(player)
    local selected=Options.minimumTier("recovery","meditation")
    if selected==0 then return nil,"no-relief-tier" end
    local target=Tiers.clamp("meditation",selected,med)
    if target==0 then return nil,"meditation-locked" end
    local current=Tiers.current(player,"meditation")
    if current==nil then return nil,"tier-unreadable" end
    if current>=target then return nil,"active" end
    if not meditationGate(player).ready then return nil,"lifestyle-gate" end
    if player:isSittingOnFurniture() or player:getModData().IsSittingOnSeat or not careGearSafe(player,"meditation",med) then
        return nil,"seat-or-gear"
    end
    return {kind="meditation",target=target,selected=selected,floor=0,best=current,prepare=true}
end

-- Idle time: meditate until the relief Mindfulness tier is active, so it is
-- already easing stress, panic, pain or hunger when they come. The same goal
-- strict Autopilot tiers use, marked prepare: it never waits and never blocks.
-- Returns whether it started, or why not.
function Controller.prepareTier(player,state,now)
    local goal,why=Controller.prepareReady(player,state,now)
    if not goal then return false,why end
    local med,yoga=levels(player)
    local current=goal.best
    local target=goal.target
    state.recoveryTier=goal
    log:event("idle.prepare", {"target", target, "current", current, "rank", med}, player)
    if Controller.resumeRecoveryTier(player,state,now,med,yoga) then return true end
    if state.recoveryTier==goal then Controller.endRecoveryTier(state,goal,now,"failed","Meditation did not start.") end
    return false,"not-started"
end

-- Read even during foreign work: observing that the badge is genuinely active
-- can satisfy the objective without claiming credit for somebody else's action.
function Controller.observeRecoveryTier(player,state,queue,now,paused)
    local goal=state.recoveryTier
    if not goal and not state.recoveryTierSuppressed then return end
    if goal and goal.prepare and not Controller.preparingEnabled(state) then
        Controller.endRecoveryTier(state,goal,now,"cancelled","Building Mindfulness ahead was turned off.")
        return
    end
    if not (goal and goal.prepare) and not Controller.strictRecoveryEnabled(state) then
        state.recoveryTierSuppressed=nil
        if goal then Controller.endRecoveryTier(state,goal,now,"cancelled","Strict Autopilot tier target was turned off.") end
        return
    end
    if state.recoveryTierSuppressed then
        local stillSuppressed=false
        for kind,chosen in pairs(state.recoveryTierSuppressed) do
            if not Options.minimumTier or Options.minimumTier("recovery",kind)~=chosen then
                state.recoveryTierSuppressed[kind]=nil
            else stillSuppressed=true end
        end
        if not stillSuppressed then state.recoveryTierSuppressed=nil end
    end
    if not goal then return end
    local med,yoga=levels(player)
    local rank=goal.kind=="meditation" and med or yoga
    local selected=Options.minimumTier and Options.minimumTier("recovery",goal.kind)
    local current=WellnessInfo.supported() and Tiers.current(player,goal.kind) or nil
    goal.current=current
    local reachable=selected==goal.selected and goal.target or Tiers.clamp(goal.kind,selected,rank)
    local target=math.max(reachable,goal.floor)
    if current==nil or reachable==0 or Tiers.clamp(goal.kind,target,rank)~=target then
        Controller.endRecoveryTier(state,goal,now,"cancelled","The Autopilot tier is no longer selected, unlocked, or available.")
        return
    end
    if selected~=goal.selected then
        goal.target,goal.selected,goal.best=target,selected,current
        goal.attempts,goal.launchMisses,goal.workMs,goal.launchMs,goal.nextAt=nil,nil,nil,nil,nil
        goal.head,goal.sampleAt,goal.launchAt,goal.waiting=nil,nil,nil,nil
    end
    local course,head=state.practiceCare,queue[1]
    local ownCourse=course and course.strictTier==goal
    local running=ownCourse and head and Actions.mine(head,"autopilot") and isPractice(head,goal.kind)
        and not head.secondNatureFinished and not head.secondNatureStopped
    local held=goal.prepare and Controller.idleHeld(player,state,now)
    if held then
        -- Running or not: the practice gives way at once, with or without
        -- anything at hand for the need (unlike a tier a need called for).
        Controller.endRecoveryTier(state,goal,now,"cancelled",Controller.heldText(held))
        return
    end
    local yogaMayForfeit=running and goal.kind=="yoga" and head:isStarted()
        and (type(head.skillLevel)=="number" and head.skillLevel or course.rank)<10 and head.gainedXP~=0
    if current>=goal.target and not yogaMayForfeit then
        -- Stock Yoga's early stop can remove Zen. If it might, use the
        -- genuine post-action Value instead of paying a penalty for success.
        Controller.endRecoveryTier(state,goal,now,"met",(Tiers.label(goal.kind,goal.target) or "The selected tier")
            .." is active. Autopilot will continue watching for needs.")
        return
    end
    if paused or not running then goal.sampleAt,goal.launchAt=nil,nil end
    if not ownCourse or not state.pending or course.strictReceipt or (head and Actions.mine(head,"autopilot")) then return end
    local finished, found=false,false
    for _,action in ipairs(state.pending) do
        if Actions.mine(action,"autopilot") and isPractice(action,goal.kind) then
            found=true
            if action.secondNatureFinished and not action.secondNatureStopped then finished=true end
        end
    end
    if finished or (not paused and not state.contextInterrupted and (found or #state.pending>0)) then
        course.strictReceipt=true
        Controller.missRecoveryTier(state,goal,now,finished)
    end
end

function Controller.waitTierGate(player,state,goal,gate)
    if (not state.tierGoal and not gate.temporary)
            or budget(goal,Clock.wallMs(),"waitAt","waitMs")>=tierWaitingMs then
        local reason="Lifestyle kept blocking the selected tier practice."
        if state.tierGoal then Controller.giveUp(player,reason.." Check its requirements, then start again.",
            gateCode(goal.kind),gate.reason)
        else Controller.suspendTurnTier(state,goal,reason) end
        return
    end
    if goal.kind=="yoga" and gate.temporary then waitForYoga(player,state,gate,false)
    else setPhase(state,"recovering","Waiting for Lifestyle to allow the tier practice. Other actions can take over.",
        gateCode(goal.kind),gate.reason) end
end

local function advanceTierGoal(player,state)
    local goal=state.tierGoal
    local now=Clock.wallMs()
    local current=Tiers.current(player,goal.kind)
    if (goal.met or current and current>=goal.target)
            and not (criticalNeed(player,"water") or criticalNeed(player,"food") or sleepAdmitted(sleepReadiness(player,state))) then
        Controller.finishTierGoal(player,state)
        return
    end
    if care(player,state) then return end
    if lifestyleCare(player,state,lifestyleReady(player,state,now),now) then return end
    if painAvailable(player,state,now) and supply(player,state,"pain") then return end
    if (goal.kind=="meditation" or state.sleepBlock) and stat(player,"BOREDOM")>=20
            and (not state.sleepBlock or comfortSupplyAvailable(player,state,"literature",true))
            and supply(player,state,"literature",false,nil,nil,state.sleepBlock~=nil) then return end
    local med,yoga=levels(player)
    if state.sleepBlock then
        local m,y=meditationGate(player),yogaAdmission(player)
        if practiceCare(player,state,now,m,y,med,yoga,nil,nil,false) or waitForSleep(player,state) then return end
    end
    local rank=goal.kind=="meditation" and med or yoga
    if goal.met or current and current>=goal.target then Controller.finishTierGoal(player,state); return end
    if Tiers.clamp(goal.kind,goal.target,rank)~=goal.target or current==nil then
        Controller.giveUp(player,"The selected tier is no longer available. Check the current skill and Lifestyle settings.")
        return
    end
    if goal.failure then Controller.giveUp(player,goal.failure); return end
    local gate=goal.kind=="meditation" and meditationGate(player) or yogaAdmission(player)
    if gate.ready then train(player,state,goal.kind); return end
    if gate.temporary then Controller.waitTierGate(player,state,goal,gate); return end
    Controller.giveUp(player,gate.reason or "Lifestyle blocked the selected practice.",gateCode(goal.kind),gate.reason)
end

local function configuredTierGroup(state)
    if state.backgroundPractice then return "capped" end
    if state.mode=="both" then return "rotation" end
end

local function pinTurnTier(player,state,kind,rank)
    if state.turnTier or not Options.minimumTier then return end
    local group=configuredTierGroup(state)
    if not group then return end
    local chosen=Options.minimumTier(group,kind)
    local suppressed=state.tierSuppressed and state.tierSuppressed[kind]
    if suppressed and suppressed.group==group and suppressed.chosen==chosen then return end
    if suppressed then state.tierSuppressed[kind]=nil end
    local minimum=Tiers.clamp(kind,chosen,rank)
    if minimum<=0 then return end
    local goal={kind=kind,target=minimum,chosen=chosen,group=group}
    if Tiers.current(player,kind)==nil then
        Controller.suspendTurnTier(state,goal,"Could not read the current Lifestyle tier.")
        return
    end
    state.turnTier=goal
    if not state.cycle.owed then
        goal.addedDebt=true
        setCycleDebt(state.cycle,kind)
    end
end

local function recheckTurnTier(state,meditation,yoga)
    local goal=state.turnTier
    if not goal then return end
    local rank=goal.kind=="meditation" and meditation or yoga
    -- Level 10 is still the end of an XP session, not a reason to keep
    -- practicing the finished skill. A level gain otherwise affects the
    -- next turn, not an already pinned reachable target.
    if (not state.backgroundPractice and rank>=10) or Tiers.clamp(goal.kind,goal.target,rank)~=goal.target
            or Options.minimumTier(goal.group,goal.kind)~=goal.chosen then
        state.turnTier=nil
        return
    end
    return goal
end

-- Low HP pauses *training objectives*, not the care that might reverse the
-- loss. This admission is shared by Recovery, normal training and tier goals.
-- It never treats health loss as proof of starvation or a healable injury.
function Controller.lowHealthCare(player,state,now)
    if state.recovery then sampleRecoveryIdle(state,now) end
    if care(player,state) or not state.active then return end
    if state.noConfirmedFood and Controller.hungerOpportunity(player,state) then
        local med,yoga=levels(player)
        if practiceCare(player,state,now,meditationGate(player),{ready=false},med,yoga,nil,nil,nil,true) then return end
    end
    if wantsPainCare(player,state,now) and supply(player,state,"pain",false,nil,nil,true,true) then return end
    if not Needs.due(player,"food") and not Needs.due(player,"water")
            and Controller.lowHealthHealing(player,state,now) then return end
    setPhase(state,"recovering","Health is low. Training is paused; watching for food, safe water and eligible recovery.")
end

-- Stop only a genuinely optional owned operation. An already-started sip,
-- portion, or native hunger/healing course must keep its real action/receipt.
function Controller.lowHealthTransition(player,state)
    state.lowHealth=state.active and Needs.lowHealth(player) or nil
    if not state.lowHealth then state.healSample=nil; return false end
    local trip,kind,course=state.excursion,state.supplyKind,state.practiceCare
    local useful=course and (course.target=="hunger" or course.lowHealthHeal)
    local tripSafe=trip and (trip.kind=="food" or trip.kind=="water") and trip.target and (not trip.target.unknown or trip.desperate)
    -- Name what is optional. Returning a loan, putting a mask back on or
    -- standing up for a drink is part of care; cancelling those repeats them.
    local optional=state.pending and (trainingPhase(state.phase) or Controller.planWorking(state) or course and not useful
        or kind=="literature" and not state.prerequisiteReadAttempted)
    if not (trip and not tripSafe or optional) then return false end
    state.excursion=nil
    yieldToPlayer(player,state,false,false,false,"Health is low. Pausing optional work to check survival needs.","recovery-danger")
    return true
end

local function advance(player, state)
    local now=Clock.wallMs()
    if state.mode=="treat" then Controller.advanceTreat(player,state,now); return end
    if Recovery.firstAid(player,state,now) then return end
    if state.lowHealth then Controller.lowHealthCare(player,state,now); return end
    if state.recovery then
        Recovery.advance(player,state,now)
        if state.cooking and state.active and state.cookingEnd then Controller.cookingDone(player,state) end
        return
    end
    if state.tierGoal then advanceTierGoal(player,state); return end
    local cycle=state.cycle
    local meditation,yoga=levels(player)
    local needsMeditation=state.mode~="yoga" and (state.backgroundPractice or meditation<10)
    local needsYoga=state.mode~="meditation" and (state.backgroundPractice or yoga<10)
    if not needsMeditation and not needsYoga then
        state.turnTier=nil
        setCycleDebt(cycle,nil)
        noteCycle(state,"complete",nil,nil)
        -- XP is complete, not the shared care session. Preserve the native
        -- hunger watch, route failures, loans and all other care observations.
        state.endPhase = "complete"
        showSessionEnd(player, state)
        state.endPhase, state.endMessage = nil, nil
        state.mode, state.recovery, state.cycle, state.trainingKind = "recovery", true, nil, nil
        state.recoveryHandoffArmed = nil
        Recovery.remember(player,true)
        setPhase(state, "recovering", "Selected skills reached level 10. Autopilot stays on.")
        return
    end
    local policy=state.backgroundPractice and "alternate" or currentCyclePolicy(player)
    if policy~=cycle.policy then
        cycle.policy=policy
        cycle.cooperativeKind,cycle.cooperativeTurns=nil,nil
        setCycleDebt(cycle,nil)
        state.trainingKind=nil
    end
    if state.tierSuppressed then
        for kind,blocked in pairs(state.tierSuppressed) do
            if Options.minimumTier(blocked.group,kind)~=blocked.chosen then state.tierSuppressed[kind]=nil end
        end
    end
    local pinned=recheckTurnTier(state,meditation,yoga)
    local m,y=meditationGate(player),yogaAdmission(player)
    cycle.gates.meditation,cycle.gates.yoga=m,y
    local progress=Progress.snapshot(player)
    local medInput={needed=needsMeditation,eligible=m.ready,progress=progress.meditation,allowCapped=state.backgroundPractice}
    local yogaInput={needed=needsYoga,eligible=y.ready,progress=progress.yoga,allowCapped=state.backgroundPractice}
    local choice=TrainingCycle.choose(cycle.policy,cycle.lastCompleted,cycle.owed,medInput,yogaInput)
    setCycleDebt(cycle,choice.owed)
    local retained=state.trainingKind
    local owedReady=cycle.owed and ((cycle.owed=="meditation" and medInput.needed and medInput.eligible)
        or (cycle.owed=="yoga" and yogaInput.needed and yogaInput.eligible))
    local kind,preferred,reason=choice.kind,choice.preferred,choice.reason
    if not owedReady then
        if (retained=="meditation" and medInput.needed and medInput.eligible)
                or (retained=="yoga" and yogaInput.needed and yogaInput.eligible) then
            kind,reason=retained,"retained"
        elseif cycle.policy=="alternate" and not cycle.lastCompleted and not cycle.owed
                and needsMeditation and needsYoga and y.ready
                and (stat(player,"BOREDOM")>=10 or stat(player,"PAIN")>=15) then
            -- With no history, Yoga can be the useful opener for an
            -- uncomfortable survivor; established turns are never overridden.
            kind,preferred,reason="yoga","yoga","ready"
        end
    end
    if pinned then
        local input=pinned.kind=="meditation" and medInput or yogaInput
        preferred=pinned.kind
        kind=input.eligible and preferred or nil
        reason=kind and "retained" or "blocked"
    end
    local recovering=(pinned and pinned.kind=="yoga" or not pinned and cycle.owed=="yoga") and needsYoga and y.temporary
    local useBridge
    if recovering and m.ready then
        if state.mode=="yoga" and y.kind=="endurance" and careGearSafe(player,"meditation",meditation) then
            useBridge=yogaEnduranceBridge
        elseif (kind=="meditation" or pinned and needsMeditation) and not cycle.bridgeUsed then
            useBridge=true -- Preserve Train Both's one bounded fallback.
        end
    end
    if recovering then
        reason,preferred=useBridge and "bridge" or "recovery","yoga"
        kind=useBridge and "meditation" or nil
    end
    noteCycle(state,reason,preferred,kind)
    if care(player,state) then return end
    if lifestyleCare(player,state,lifestyleReady(player,state,now),now) then return end
    local pain=painAvailable(player,state,now)
    if pain and supply(player,state,"pain") then state.mindfulnessWatch=nil;return end
    if not pain and wantsPainCare(player,state,now) then
        Controller.armMindfulnessWatch(player,state,now,{target="pain",targetTier=2})
    end
    local boredBlock=needsMeditation and m.kind=="boredom"
    local wantsReading=not state.sleepBlock and needsMeditation and (boredBlock or stat(player,"BOREDOM")>=20)
        and not (cycle.owed=="yoga" and y.ready and kind=="yoga" and not boredBlock)
        or state.sleepBlock and stat(player,"BOREDOM")>=20 and comfortSupplyAvailable(player,state,"literature",true)
    local reading
    if wantsReading then
        local atHand=not player:tooDarkToRead()
            and Supplies.choose(player,"literature",state.collectNearby or Options.searchNearby(),state.rejected)
        if atHand then
            if supply(player,state,"literature") then return end
        elseif nearbyTarget(player,state,"literature",false) then
            reading="speculative"
        end
    end
    -- Let a scheduled, admissible practice provide its normal benefits; a
    -- separate optional care course must never consume the owed turn.
    if practiceCare(player,state,now,m,y,meditation,yoga,kind,reading,pain) then return end
    if wantsReading then
        if supply(player,state,"literature",false,nil,nil,state.sleepBlock~=nil) then return end
        if not boredBlock then state.careNotice="No eligible literature found; meditation is still allowed." end
    end
    if waitForSleep(player,state) then return end
    if recovering then
        if useBridge then train(player,state,"meditation",useBridge)
        else
            -- One bounded native Meditation is enough during a single owed
            -- Yoga turn; further waits use ordinary seated recovery.
            state.trainingKind=nil
            if pinned then Controller.waitTierGate(player,state,pinned,y)
            else waitForYoga(player,state,y,boredBlock) end
        end
        return
    end
    if kind then
        pinTurnTier(player,state,kind,kind=="meditation" and meditation or yoga)
        train(player,state,kind)
        return
    end
    if pinned then
        Controller.waitTierGate(player,state,pinned,pinned.kind=="yoga" and y or m)
        return
    end
    if needsYoga and y.temporary then waitForYoga(player,state,y,boredBlock);return end
    if state.backgroundPractice then
        local gate=preferred=="yoga" and y or m
        setPhase(state,"recovering","Waiting until the selected practice is available. Other actions can take over.",
            gateCode(preferred=="yoga" and "yoga" or "meditation"),gate.reason)
        return
    end
    if boredBlock then
        if state.practiceCareRelieved and y.ready and state.practiceCareNext and now<state.practiceCareNext
                and (not Options.practiceCare or Options.practiceCare()) then
            setPhase(state,"recovering","Yoga eased boredom but Meditation is still blocked. Waiting briefly before trying care again.",
                gateCode("meditation"),m.reason)
            return
        end
        Controller.giveUp(player,"Lifestyle blocked meditation because boredom is too high. "
            ..(player:tooDarkToRead() and "Move to a lit spot to read. " or "Bring eligible leisure literature. ")
            ..(state.mode=="both" and "Yoga is currently unavailable." or "Select Train both if you also want yoga."),
            gateCode("meditation"),m.reason)
    else
        local reason=needsYoga and y.reason or m.reason
        Controller.giveUp(player,reason or "The selected practice is unavailable. Check Lifestyle's requirements.",
            gateCode(needsYoga and "yoga" or "meditation"),reason)
    end
end

local function finishPending(player, state, now)
    -- What the plan collected, worked at or put back is read from the world, never from how the queue ended.
    if state.wantFetch then return Runner.collected(player, state, now) end
    if Registry.isPlanned(state.phase) and state.plan then
        -- Only the real actions say how it ended. The terminal link of a chain adds nothing and is stopped by the game
        -- (ISQueueActionsAction:start): that is the end of the chain, not a cut. One taken off the queue without being
        -- performed (the game drains a stalled head that way) is a skip, a failure; one stopped is a cut from outside.
        -- A stopped head leaves its unstarted siblings unperformed too: any real action stopped makes it a cut.
        local cut, undone=false,false
        for _, action in ipairs(state.pending) do
            if action.Type~="ISQueueActionsAction" then
                if action.secondNatureStopped then cut=true
                elseif not action.secondNatureFinished then undone=true end
            end
        end
        local skipped=undone and not cut
        return Runner.settle(player, state, now, cut, skipped)
    end
    if Registry.isRestorePhase(state.phase) or state.phase=="reloading-reseat" then return Runner.restored(player, state, now) end
    if state.phase=="studying" then
        local cut=false
        for _, action in ipairs(state.pending) do
            if not action.secondNatureFinished or action.secondNatureStopped then cut=true end
        end
        Controller.closeStudy(player,state,now,cut and "cut" or "finished")
        state.pending=nil
        return false
    end
    if state.phase=="kitchen" then
        local cut=false
        for _, action in ipairs(state.pending) do
            if not action.secondNatureFinished or action.secondNatureStopped then cut=true end
        end
        Recovery.kitchenSettled(player, state, now, cut)
        state.pending=nil
        return false
    end
    if state.phase=="firstaid" or state.phase=="refilling" then
        -- Judged by what changed on the survivor, not by how the action ended.
        for _, action in ipairs(state.pending) do
            if not action.secondNatureFinished or action.secondNatureStopped then
                if state.aidTry then state.aidTry.cut=true end
                if state.dressTry then state.dressTry.cut=true end
            end
        end
        local trip=state.excursion
        if state.phase=="refilling" and trip and trip.stage=="care" and trip.outing then
            trip.stage="errands"
            trip.outing.turns=trip.outing.turns+1
        end
        state.pending=nil
        return false
    end
    if state.phase=="restoring-mask" or state.phase=="restoring-bags" or state.phase=="parking-bags" then
        -- A canceled cleanup doesn't invalidate a supply or count as a
        -- failed training action. Only the observed worn slot is its receipt.
        state.pending=nil
        return false
    end
    local failed = false
    for _, action in ipairs(state.pending) do
        if not action.secondNatureFinished or action.secondNatureStopped then failed = true end
    end
    if state.practiceCare then
        local course=state.practiceCare
        local realPractice=false
        for _,action in ipairs(state.pending) do
            if isPractice(action,course.kind) and action.secondNatureFinished and not action.secondNatureStopped then
                realPractice=true
            end
        end
        if course.need=="training" then
            -- A plan's session: the plan reads the result from the course.
            course.finished=realPractice and not failed
            state.practiceCare,state.pending=nil,nil
            return false
        end
        local readings=practiceReadings(player)
        if course.strictTier then
            if realPractice and not failed and PracticeCare.acquired(course,readings) then
                Controller.armMindfulnessWatch(player,state,now,course,readings,true)
            elseif course.target=="hunger" then
                state.hungerAid=nil
            end
            state.practiceCare,state.pending=nil,nil
            return false
        end
        local minimum=course.tierMinimum
        local current=minimum and Tiers.current(player,minimum.kind)
        local acquired=not failed and realPractice and course.need=="mindfulness" and PracticeCare.acquired(course,readings)
        if acquired then Controller.armMindfulnessWatch(player,state,now,course,readings,true) end
        local improved=not failed and realPractice and course.need~="mindfulness" and PracticeCare.improved(course,readings)
        log:change("relief.result", tostring(course.startedAt)..tostring(improved)..tostring(acquired), {"practice", course.kind, "need", course.need, "improved", improved, "tierAcquired", acquired, "nativeCompleted", not failed, "realPractice", realPractice, "ranMs", now-course.startedAt}, player)
        if course.need~="mindfulness" and not improved and not failed and realPractice and isClient()
                and not criticalNeed(player,"water") and (course.hungerPrerequisite or not criticalNeed(player,"food"))
                and not sleepAdmitted(sleepReadiness(player,state)) then
            course.receiptUntil=course.receiptUntil or now+2500
            if now<course.receiptUntil then return true end
        end
        state.practiceCare,state.pending=nil,nil
        state.practiceCareNext=now+120000
        if minimum and current and current<minimum.target and not failed and realPractice and not course.tierRetry
                and Controller.tierCareNeed(course,readings) then
            -- At most one retry, reselected through normal care after the
            -- queue and higher-priority needs have been checked again.
            state.utilityTierRetry={kind=course.kind,need=course.need,effect=course.target,tier=minimum.target,
                startedAt=now,expires=now+15000}
        end
        state.practiceCareRelieved=improved and course.need=="boredom" or nil
        state.practiceCareNotice=acquired and "Mindfulness is active. Checking for the matching effect."
            or improved and "The game showed relief after the care practice."
            or (state.recovery and "The care practice did not confirm relief; continuing to monitor needs."
                or "The care practice did not confirm relief; returning to training.")
        if minimum and not (current and current>=minimum.target) then
            state.practiceCareNotice=state.practiceCareNotice.." The selected tier was not confirmed."
        end
        state.practiceCareNoticeUntil=now+5000
        return false
    elseif state.lifestylePickup then
        local pickup=state.lifestylePickup
        state.lifestylePickup,state.pending=nil,nil
        local item=not failed and Supplies.inventoryItem(player,pickup.target.item)
        if item and item:getContainer()==player:getInventory() and item:getID()==pickup.id and item:getFullType()==pickup.fullType
                and Supplies.careLoanAllowed(player,pickup.loan,state.collectNearby or Options.searchNearby()) then
            pickup.target.item=item
            if queueLifestyle(player,state,pickup.target,now) then return true end
        end
        LifestyleCare.reject(state,pickup.target,now)
        pickup.loan.defer=nil
        resetSupply(state)
        return false
    elseif state.lifestyleCourse then
        local course=state.lifestyleCourse
        local repair=course.before.preparation=="unclog"
        local prepared=repair and not failed and LifestyleCare.prepared(player,course)
        local received=not repair and not failed and (course.received or LifestyleCare.receipt(player,course))
        if not received and not prepared and not failed then
            course.waitUntil=course.waitUntil or now+2500
            if now<course.waitUntil then
                setPhase(state,course.target.kind,"Waiting for the game to confirm care.")
                return true
            end
        end
        -- Completing Unclog only prepares the fixture. Once the native
        -- equip/repair/flush batch drained, rebuild the exact Use option.
        -- A new clog, changed need, revoked access or dry fixture cannot
        -- trigger a second repair or manufacture restroom credit.
        if prepared and not criticalNeed(player,"water") and not criticalNeed(player,"food")
                and not sleepAdmitted(sleepReadiness(player,state)) and (Options.searchNearby() or not state.excursion and state.collectNearby)
                and LifestyleCare.accessible(player,course.target) then
            state.lifestyleCourse,state.pending=nil,nil
            if queueLifestyle(player,state,course.target,now,true) then return true end
        end
        LifestyleCare.reject(state,course.target,now)
        if state.supplyLoan then state.supplyLoan.defer=nil end
        state.lifestyleCourse,state.pending=nil,nil
        state.lifestyleNotice=repair and (prepared and "Toilet cleared, but using it is no longer available. Rechecking needs."
            or "Unclogging was not confirmed. Skipping this toilet.") or
            (not received and "The care action was not confirmed. Continuing without repeating it immediately." or nil)
        log:event("lifestyle.result", {"kind", course.target.kind, "received", received or false, "prepared", prepared or false, "nativeCompleted", not failed, "key", course.target.key}, player)
        if received then
            if state.lifestyleMisses then state.lifestyleMisses[course.target.key]=nil end
            if course.target.kind=="restroom" then state.restroomToolsTried=nil end
            learnFacility(state,course.target,now)
            Controller.scoutRelief(state,course.target.kind)
        end
        resetSupply(state)
        return false
    elseif state.fluidSupply and state.fluidSupply.phase ~= "using" then
        local kind = state.fluidSupply.kind
        local result, vessel, loan = finishFluidPreparation(player, state, failed, now)
        if result == "consume" then return useSupply(player, state, kind, vessel, loan) end
        return result == "pending"
    elseif state.collectingItem then
        local collected = Supplies.inventoryItem(player, state.collectingItem)
        if not collected then
            Controller.scoutIntakeTrace(player,state,"pickup-result","original-item-missing-after-native-transfer")
            if not Controller.scoutOwnsIntake(state,state.collectingItem) then
                state.rejected[state.collectingItem:getID()] = now+60000
            end
            failed = true
            if state.supplyLoan then state.supplyLoan.defer = nil end
        else
            local item, kind, loan = collected, state.supplyKind, state.supplyLoan
            Controller.scoutIntakeTrace(player,state,"pickup-result","original-item-present",
                Supplies.scoutIntakeDetails(item))
            state.pending, state.collectingItem = nil, nil
            return useSupply(player, state, kind, item, loan)
        end
    elseif state.supplyKind == "pain" then
        -- A completed client animation is not an authoritative medicine receipt.
        local status, note = PainCare.receipt(player, state, now)
        log:change("pain.receipt", tostring(status), {"status", status, "note", note}, player)
        state.painNotice, state.painNoticeUntil = note, now + 8000
        if status == "pending" then
            setPhase(state, "paincare", "Waiting for the game to confirm pain relief.")
            return true
        end
        if status=="confirmed" then
            if state.supplyStop then learnFacility(state,state.supplyStop,now); state.supplyStop=nil end
            Controller.scoutRelief(state,"pain")
        end
        if not Supplies.finishLoan(player, state.supplyLoan, now) then return true end
        if state.supplyLoan then state.supplyLoan.defer = nil end
        state.pending = nil
        resetSupply(state)
        return false
    elseif state.preparation then
        local preparation = state.preparation
        local candidates = {}
        local current = Supplies.inventoryItem(player, preparation.item)
        if current then
            local descriptor = Consumables.inspect(player, current)
            if descriptor[preparation.kind] and not descriptor.needsOpening then candidates[1] = current end
        end
        if #candidates == 0 then
            for _, item in ipairs(Supplies.newOutputs(player, preparation.before, preparation.descriptor.outputTypes)) do
                local descriptor = Consumables.inspect(player, item)
                if descriptor[preparation.kind] and not descriptor.needsOpening then candidates[#candidates + 1] = item end
            end
        end
        if #candidates == 1 then
            if preparation.loan and not preparation.loan.interference then
                for _, output in ipairs(Supplies.newOutputs(player, preparation.before, preparation.descriptor.outputTypes)) do
                    preparation.loan.items[#preparation.loan.items + 1] = output
                end
            end
            for _, tool in ipairs(preparation.tools) do tool.defer = nil end
            state.pending, state.preparation = nil, nil
            return useSupply(player, state, preparation.kind, candidates[1], preparation.loan)
        end
        if #candidates == 0 and not failed then
            state.awaitSupplyUntil = state.awaitSupplyUntil or now + 2000
            if now < state.awaitSupplyUntil then return true end
        end
        failed = true
        for _, tool in ipairs(preparation.tools) do tool.defer = nil end
        state.returnNotice = #candidates > 1 and "Opening created several matching items; they stay in your inventory for you to choose." or nil
    elseif state.supplyBaseline then
        local before = state.supplyBaseline
        local receiptWait = 2000
        local stoppedAt, action, source = before.worldStoppedAt, before.action, state.supplySource
        if failed and stoppedAt and action.secondNatureStopped and source
                and action.waterObject == source.object and action.secondNatureMeteredDrink == source.object
                and not action.secondNatureDrinkInvalid and not action.secondNatureIntakeBlocked then
            -- The tap's amount and our thirst can change independently in multiplayer.
            -- Allow the game to update thirst, but never learn or reject a source from this stop.
            local age, thirst = now - stoppedAt, stat(player,"THIRST")
            local stillThirsty = thirst > Needs.residualThreshold
            if stoppedAt > 0 and age >= 0 and age < receiptWait and stillThirsty then return true end
            local deferred = stillThirsty and Needs.deferWorldDrink(state.rejected,source.object,now)
            if deferred and state.travelScan then state.travelScan.water=nil end
            log:event("supply.world-drink", {"result", "stopped-unconfirmed", "retryDeferred", deferred,
                "source", Describe.object(source.object), "thirst", thirst}, player)
            state.pending = nil
            resetSupply(state)
            return false -- ordinary care rechecks current needs and sources
        end
        local nativeCompleted=not failed
        local improved = (state.supplyKind == "food" and (stat(player, "HUNGER") < before.hunger
                or player:getNutrition():getCalories() > before.calories))
            or (state.supplyKind == "water" and stat(player, "THIRST") < before.thirst)
            or (state.supplyKind == "literature" and stat(player, "BOREDOM") < before.boredom)
        local kind,item=state.supplyKind,state.supplyItem
        local stopped=failed and before.started and item and state.excursion
        local received=nativeCompleted
        if stopped and improved then
            if kind=="literature" then
                local data=item:hasModData() and item:getModData()
                local titled=data and (data.literatureTitle or data.printMedia)
                received=data and ((data.literatureTitle and player:isLiteratureRead(data.literatureTitle))
                    or (data.printMedia and player:getReadPrintMedia():contains(data.printMedia.id)))
                if not received and not titled then
                    -- Without a title to look up (a crossword, a word search), the server's own finish
                    -- shows as the item consumed on read. Boredom alone proves nothing: panic resets it.
                    received=not Supplies.inventoryItem(player,item) and not item:getContainer() and not item:getWorldItem()
                end
            else
                local current=Supplies.inventoryItem(player,item)
                local needFell=(kind=="food" and stat(player,"HUNGER")<before.hunger-Consumables.restoredThreshold)
                    or (kind=="water" and stat(player,"THIRST")<before.thirst-Consumables.restoredThreshold)
                received=needFell and (current==item or not current and not item:getContainer() and not item:getWorldItem())
                    and Consumables.portionUsed(item,state.supplyGoal)
            end
        end
        -- B42 may stop the client action before the server's item and stat changes both arrive.
        if (stopped and not received) or (nativeCompleted and not improved) then
            state.awaitSupplyUntil = state.awaitSupplyUntil or now + receiptWait
            if now < state.awaitSupplyUntil then return true end
            failed = true
        end
        if improved and (not stopped or received) then
            if state.supplySource then state.rejected[state.supplySource.object]=nil end
            local completed = not failed
            local verifiedGoal = state.supplyKind~="literature" and Consumables.goalSatisfied(
                player,state.supplyItem,state.supplyKind,state.supplyGoal,completed)
            if completed and verifiedGoal and state.supplyKind=="water" and state.supplySource and state.supplySource.directDrink then
                local source=state.supplySource
                local object,square=source.object,source.square
                if object and square and object:getSquare()==square and not source.item then
                    learnFacility(state,{kind="water",object=object,square=square,part=source.part},now)
                end
            end
            if completed and state.supplyStop and (state.supplyKind=="literature" or verifiedGoal)
                    and (not state.fluidSupply or state.fluidSupply.verifiedStop) then
                learnFacility(state,state.supplyStop,now)
                state.supplyStop=nil
            end
            if received then
                local partial=kind=="literature" and (state.recovery or meditationGate(player).kind=="boredom")
                    or not verifiedGoal and ((kind=="food" and stat(player,"HUNGER")<before.hunger-Consumables.restoredThreshold)
                        or (kind=="water" and stat(player,"THIRST")<before.thirst-Consumables.restoredThreshold))
                Controller.scoutRelief(state,kind,partial)
                -- Read as it completes, before the game adds any back: drunk
                -- or eaten down to (next to) nothing is the need met, whatever
                -- the goal check made of the source (a sink the mains refill
                -- never shows the debit).
                local left=(kind=="food" and stat(player,"HUNGER")) or (kind=="water" and stat(player,"THIRST")) or nil
                if left and left<=Needs.residualThreshold then state.careNeeds[kind]=nil end
            end
            failed = false
            if state.supplyKind == "literature" then Supplies.markRead(player, state.supplyItem)
            elseif verifiedGoal then
                state.careNeeds[state.supplyKind] = nil
            end
        end
        if not before.traceSettled and (state.supplyKind=="water" or state.supplyKind=="food") then
            before.traceSettled=true
            Controller.scoutIntakeTrace(player,state,"intake-result",improved and "stat-improved" or "no-stat-relief",
                "nativeCompleted="..tostring(nativeCompleted)
                .." thirstBefore="..tostring(before.thirst).." thirstAfter="..stat(player,"THIRST")
                .." hungerBefore="..tostring(before.hunger).." hungerAfter="..stat(player,"HUNGER")
                ..(state.supplyItem and " "..Supplies.scoutIntakeDetails(state.supplyItem) or ""))
        end
        if not Supplies.finishLoan(player, state.supplyLoan, now) then return true end
        if state.supplyLoan then state.supplyLoan.defer = nil end
    end
    if state.supplyLoan then state.supplyLoan.defer = nil end
    state.pending, state.collectingItem = nil, nil
    if failed then
        if state.supplyStop and state.excursion then Hints.forget(state.hints,state.excursion.target) end
        -- Rejection belongs to the exact source, not the survivor. Three
        -- refused meals/sips do not make the next distinct option unsafe.
        local intake=(state.supplyKind=="food" or state.supplyKind=="water") and (state.supplyItem or state.supplySource)
        if not intake then state.failures=state.failures+1 end
        if state.supplyItem and not Controller.scoutOwnsIntake(state,state.supplyItem) then
            if intake then Supplies.rejectScoutIntake(state.rejected,state.supplyItem,state.supplyKind,true)
            else state.rejected[state.supplyItem:getID()] = now + 60000 end
        end
        if state.supplySource then Needs.rejectDryReceipt(state.rejected,state.supplySource.object,now) end
        if intake then
            setPhase(state,"recovering","No intake confirmed from this source. Checking the remaining food and water.")
        elseif state.failures >= 3 then
            resetSupply(state)
            Controller.giveUp(player, "Actions were interrupted repeatedly. Resolve the disturbance or blocked supplies, then start again.")
            return true
        end
    else state.failures = 0 end
    resetSupply(state)
    return false
end

local function missedTier(goal)
    goal.attempts=(goal.attempts or 0)+1
    if goal.attempts>=tierAttempts then
        goal.failure="Lifestyle did not reach "..(Tiers.label(goal.kind,goal.target) or "the selected tier")
            .." after four completed practices."
    end
end

function Controller.observeTierHead(player,state,head,now)
    local goal=state.tierGoal or state.turnTier
    if not goal or not head or state.phase~=goal.kind or not Actions.mine(head,"autopilot")
            or not isPractice(head,goal.kind) or head.secondNatureStopped
            or (state.practiceWork and state.practiceWork.bridge) then return false end
    if state.turnTier and recheckTurnTier(state,levels(player))~=goal then return false end
    if state.tierGoal then
        local med,yoga=levels(player)
        local rank=goal.kind=="meditation" and med or yoga
        if Tiers.clamp(goal.kind,goal.target,rank)~=goal.target then
            Controller.giveUp(player,"The selected tier is no longer unlocked for this survivor.")
            return true
        end
    end
    local current=Tiers.current(player,goal.kind)
    if current==nil then
        local reason="Could not read the current Lifestyle tier."
        if state.tierGoal then Controller.giveUp(player,reason); return true end
        Controller.suspendTurnTier(state,goal,reason)
        return false
    end
    if goal.head~=head then goal.head,goal.sampleAt,goal.launchAt,goal.launchMs=head,nil,nil,nil end
    if not head:isStarted() then
        if budget(goal,now,"launchAt","launchMs")<30000 then return false end
        local reason="Lifestyle did not start the selected tier practice."
        if state.tierGoal then Controller.giveUp(player,reason); return true end
        Controller.suspendTurnTier(state,goal,reason)
        return false
    end
    -- Yoga's success writes Zen in native perform, never cut it short for
    -- a pre-existing badge or merely a pose/XP gain.
    if goal.kind=="meditation" and current>=goal.target and (state.tierGoal or goal.belowAtAdmission) then
        if state.tierGoal then Controller.finishTierGoal(player,state)
        else
            completeTurn(player,state,goal.kind)
            state.turnTier,state.trainingKind=nil,nil
            closePractice(state)
            state.unknownPauses,state.quietMs,state.lostWithoutAction=nil,nil,nil
            state.cooperativePending={}
            state.careHandoff=true
            clearOwned(player,state)
            setPhase(state,"between",(Tiers.label(goal.kind,goal.target) or "The selected tier")
                .." is active. Leaving a short opening for other actions.")
        end
        return true
    end
    if not goal.best or current>goal.best then goal.best,goal.workMs=current,0 end
    if budget(goal,now,"sampleAt","workMs")>=tierWorkMs then
        local reason="Lifestyle did not make tier progress during eight minutes of practice."
        if state.tierGoal then Controller.giveUp(player,reason); return true end
        Controller.suspendTurnTier(state,goal,reason)
    end
    return false
end

-- Consume a receipt before yielding to a foreign successor. A queued or
-- stopped action, an empty admission or an individual finished prep action
-- does not advance Both's turn or reset its interruption budget.
local function observeTrainingBatch(player, state, queue, now)
    local batch = state.pending
    if not state.active or not state.trainingKind or not trainingPhase(state.phase) or not batch then return false end
    if queue[1] and Actions.mine(queue[1],"autopilot") then return false end
    -- The upstream menu may enqueue gear preparation before deciding not
    -- to enqueue practice. Its bag action alone is not a training receipt.
    local practiced = false
    for _, action in ipairs(batch) do
        if action.secondNaturePostureBounced and not queue[1] then
            state.pending=nil
            closePractice(state)
            return false -- Keep the selected leg; this is not an unexplained interruption.
        end
        if action.secondNatureStopped or not action.secondNatureFinished then return not queue[1] end
        if isPractice(action,state.trainingKind) then practiced = true end
    end
    if not practiced then return not queue[1] end
    local cycle,kind=state.cycle,state.trainingKind
    if kind=="yoga" then state.yogaPostureBounces,state.yogaStandCompletedAt=nil,nil end
    local bridge=state.practiceWork and state.practiceWork.bridge
    local goal=state.tierGoal
    if not goal and state.turnTier then goal=recheckTurnTier(state,levels(player)) end
    local reached
    if not bridge and goal and goal.kind==kind then
        local current=Tiers.current(player,kind)
        reached=current and current>=goal.target
        goal.head,goal.sampleAt=nil,nil
        if reached and state.tierGoal then goal.met=true end
        if not reached then
            missedTier(goal)
            if state.turnTier and (current==nil or goal.failure) then
                Controller.suspendTurnTier(state,goal,current==nil and "Could not read the current Lifestyle tier." or goal.failure)
                goal=nil
            end
        end
    end
    if cycle then
        state.stalledSkill=state.stalledSkill or observePractice(player,state,queue,now,true)
        -- A native completion may leave a requested tier turn unserved.
        -- Record the real action, but only a live tier receipt can spend it.
        if not bridge then
            cycle.skills[kind].completed=cycle.skills[kind].completed+1
            if not goal or goal.kind~=kind or reached then
                completeTurn(player,state,kind)
                if goal and goal.kind==kind then state.turnTier=nil end
            end
        end
    end
    state.trainingKind=nil
    closePractice(state)
    if not bridge then state.unknownPauses, state.quietMs, state.lostWithoutAction = nil, nil, nil end
    return false
end

-- Stock owns the Java handle. Never interrupt an unrelated native action,
-- start a successor over a draining head or replace the player's queue tick.
-- If our *own stopped* handle alone refuses to drain, disarm this session
-- once; Actions still preserves waiting foreign work until stock drains.
local function nativeDrainStuck(player, state, queue, now)
    local head = queue[1]
    if not head or not Actions.mine(head,"autopilot") or not head.secondNatureNativeStoppedAt then return false end
    local hold = ISTimedActionQueue.getTimedActionQueue(player).secondNatureHandoff
    if not hold or hold.inStop or hold.head ~= head then return false end
    local native = player:getCharacterActions()
    if native:size() ~= 1 or not head.action or not native:contains(head.action) or now < head.secondNatureNativeStoppedAt then
        head.secondNatureNativeStoppedAt = now
        return false
    end
    return now - head.secondNatureNativeStoppedAt >= unconfirmedSettleTimeout
end

-- A long seated action can hide a recovered survivor behind the queue.
-- Give other schedulers one idle window per observed recovery, not one
-- per retry. This is not a completed practice or a workout-specific hook.
function Controller.offerRecoveryHandoff(player,state,head,now)
    local recovery = Endurance.read(player)
    if recovery and recovery <= 0.75 then state.recoveryHandoffArmed = true end
    if not state.recoveryHandoffArmed or not recovery or recovery < 0.95
            or now-state.actionStarted < minRecoveryPracticeMs
            or not state.pending or not head or not Actions.mine(head,"autopilot") or not isPractice(head,"meditation")
            or not head:isStarted() or head.secondNatureStopped then return end
    state.recoveryHandoffArmed=nil
    -- Keep the actual started opportunity until someone claims this opening.
    -- If nobody does, retry the leg normally; an idle window is not a turn.
    state.cooperativePending={opportunity=state.practiceWork}
    closePractice(state)
    state.careHandoff=true
    clearOwned(player,state)
    setPhase(state,"between","Endurance recovered. Leaving a short opening for other actions.")
end

-- Count the work opportunity from the first observable empty queue,
-- after Java has drained. Do not claim it for collecting or posture.
function Controller.waitCooperativeWindow(player,state,now)
    local pending=state.cooperativePending
    if not pending then return false end
    if criticalNeed(player,"water") or criticalNeed(player,"food") or sleepAdmitted(sleepReadiness(player,state)) then
        state.cooperativePending=nil
        return false
    end
    if not pending.started or now<pending.started then pending.started=now end
    if now-pending.started<Controller.cooperativeWindowMs then
        setPhase(state,"between",(state.recovery or state.backgroundPractice) and "Leaving a short opening for other actions."
            or "Endurance recovered. Leaving a short opening for other actions.")
        return true
    end
    state.cooperativePending=nil
    return false
end

-- A configured minimum can extend an active care practice only while its
-- original need is still actionable. A badge is neither a need nor relief.
function Controller.tierCareNeed(course,readings)
    local need=course.need=="mindfulness" and course.target or course.need
    if need=="boredom" or need=="stiffness" or need=="stress" or need=="withdrawal" or need=="panic" or need=="unhappiness" then
        local value=need=="withdrawal" and readings.withdrawal or need=="stiffness" and readings.stiffness or readings[need:upper()]
        return PracticeCare.needsRelief(need,course.kind,course.rank,value,course.earlierRecovery,course.tierSleepBlocked)
            and (need~="unhappiness" or PracticeCare.unhappinessContext(readings.BOREDOM,readings.PAIN))
    end
    if course.kind=="yoga" and need=="pain" then
        return not readings.painReliefActive and (readings.PAIN or 0)>=(course.rank>=3 and 15 or 25)
    end
    if need=="pain" then return not readings.painReliefActive and (readings.PAIN or 0)>=10 and readings.PAIN<20 end
    if need=="hunger" then return PracticeCare.hungry(readings.HUNGER,readings.hungerLevel) end
    if need=="health" then
        return PracticeCare.healingEnabled(readings.healFactor) and readings.healthSafe and (readings.HUNGER or 1)<0.15
            and (readings.PAIN or 100)<=5 and (readings.PANIC or 100)<5
    end
    return false
end

function Controller.updateStrictRecoveryPractice(player,state,course,head,now,priority)
    local goal=course.strictTier
    local reading=goal.current
    local pause=state.contextVisible or state.inspectingUI or (getGameSpeed and getGameSpeed()==0)
    local matching=head and Actions.mine(head,"autopilot") and isPractice(head,goal.kind)
        and not head.secondNatureFinished and not head.secondNatureStopped
    if not priority and not goal.result and not pause and matching then
        if goal.head~=head then goal.head,goal.sampleAt,goal.launchAt,goal.launchMs=head,nil,nil,nil end
        local native=player:getCharacterActions()
        if head:isStarted() and head.action and native:size()==1 and native:contains(head.action) then
            goal.launchAt=nil
            if reading and reading>goal.best then goal.best,goal.workMs,goal.sampleAt=reading,0,nil end
            if budget(goal,now,"sampleAt","workMs")>=tierWorkMs then
                Controller.endRecoveryTier(state,goal,now,"failed","Lifestyle did not make Autopilot tier progress during eight minutes of practice.")
            end
        elseif budget(goal,now,"launchAt","launchMs")>=30000 then
            Controller.endRecoveryTier(state,goal,now,"failed","Lifestyle did not start the queued Autopilot tier practice.")
        end
    end
    if not priority and not goal.result then return end
    if pause and not priority then return end
    goal.head,goal.sampleAt,goal.launchAt=nil,nil,nil
    if course.target=="hunger" and (priority or goal.result~="met") then state.hungerAid=nil end
    if goal.result=="met" and not priority and matching and head:isStarted() and course.need=="mindfulness" then
        local readings=practiceReadings(player,nil,true)
        if PracticeCare.acquired(course,readings) then Controller.armMindfulnessWatch(player,state,now,course,readings,true) end
    end
    state.practiceCare=nil
    state.practiceCareNext=now+120000
    breakForCare(player,state,priority and (state.recoveryTier and (state.recoveryTier.prepare
            and "Prioritizing care. Mindfulness is built ahead again once nothing needs doing."
            or "Prioritizing care. The Autopilot tier will resume when safe.")
        or "Prioritizing a more urgent need.") or goal.result=="met" and "Autopilot tier reached. Leaving room for other actions."
        or "Ending the Autopilot tier practice and checking other needs.")
    state.cooperativePending={}
end

function Controller.updateCarePractice(player,state,head,now,urgent,bedtime)
    local course=state.practiceCare
    if course.hungerPrerequisite then
        -- Starvation is why this bounded Yoga was admitted. It must not
        -- interrupt itself; newly usable food, water or hard danger still win.
        -- Real food or water anywhere reachable (known stock at hand, or a known way to it)
        -- ends the bridge; a session can run for minutes, so the look is not limited to
        -- what is within immediate reach. Peeking: the walk itself is decided afterwards.
        state.travelPeek=true
        local water=criticalNeed(player,"water")
            or (Needs.due(player,"water") and comfortSupplyAvailable(player,state,"water",true))
        local food=Needs.due(player,"food") and comfortSupplyAvailable(player,state,"food",true)
        state.travelPeek=nil
        -- Sleep only once Autopilot would really go to bed: the bedtime path waits for the sleep permit too.
        local priority=water or food or (not urgent and (sleepAdmitted(bedtime) and (not state.recovery or Recovery.permit(player,state,"sleep",now)))) or Needs.lowHealth(player)
        local unblocked=meditationGate(player).ready
        if priority then Controller.refundBridgeSession(player,state,course) end
        if priority or unblocked or not Tiers.wellnessEnabled() or not Controller.mindfulnessEnabled()
                or (Options.practiceCare and not Options.practiceCare()) or now-course.startedAt>=course.maxMs then
            state.practiceCare=nil
            breakForCare(player,state,priority and "Prioritizing a more urgent need."
                or unblocked and "Lifestyle now allows Meditation. Checking hunger again."
                or "Ending the bounded Yoga attempt to unblock Meditation.")
        end
        return
    end
    if course.strictTier then
        -- A committed tier stays behind real care, not speculative loot.
        local priority=urgent or (sleepAdmitted(bedtime) and (not state.recovery or Recovery.permit(player,state,"sleep",now))) or (course.target~="hunger" and Controller.firstHungerCourse(player,state))
            or (Needs.due(player,"food") and comfortSupplyAvailable(player,state,"food",true))
            or (Needs.due(player,"water") and comfortSupplyAvailable(player,state,"water",true))
            or (not state.contextVisible and (painAvailable(player,state,now) or lifestyleReady(player,state,now)
                or (stat(player,"BOREDOM")>=20 and not player:tooDarkToRead()
                    and Supplies.choose(player,"literature",state.collectNearby or Options.searchNearby(),state.rejected))))
        Controller.updateStrictRecoveryPractice(player,state,course,head,now,priority)
        return
    end
    local minimum=course.tierMinimum
    local configured=minimum and Options.minimumTier and Options.minimumTier("recovery",course.kind)
    local target=minimum and Tiers.clamp(course.kind,configured,course.rank)
    local current=target and target>0 and Tiers.current(player,course.kind)
    local minimumActive=current~=nil and current~=false
    local hungerCare=course.target=="hunger"
    local ordinaryCare=state.recovery or minimumActive or hungerCare or bedtime~=nil
    local priority=(urgent and (not hungerCare or criticalNeed(player,"water") and (not state.noEmergencyDrink
            or comfortSupplyAvailable(player,state,"water",true)))) and "critical-food-or-water"
        -- Another automation took the survivor: a relief practice gives way, or its queue never empties.
        or (state.recovery and not urgent and not hungerCare and Recovery.otherAutomation(player)
            and not Recovery.awayMoodCare(player,now)) and "other-automation"
        or (not urgent and (sleepAdmitted(bedtime) and (not state.recovery or Recovery.permit(player,state,"sleep",now)))) and "sleep"
        or (not hungerCare and Controller.firstHungerCourse(player,state)) and "hunger-care"
        or (((hungerCare or state.recovery) and Needs.due(player,"food") or Needs.pressing(player,"food")) and comfortSupplyAvailable(player,state,"food",true)) and "food"
        or ((hungerCare or state.recovery) and Needs.due(player,"water") or Needs.pressing(player,"water")) and (comfortSupplyAvailable(player,state,"water",true)) and "water"
        or (ordinaryCare and not urgent and not state.contextVisible and (painAvailable(player,state,now) and "painkillers-available"
            or (not hungerCare and stat(player,"BOREDOM")>=interruptBoredom and comfortSupplyAvailable(player,state,"literature",true,true)) and "boredom-reading"
            -- A full bladder or a wash does not wait behind a relief practice.
            or lifestyleReady(player,state,now) and "lifestyle-care"))
        -- Idle training gives way to whatever keeps idle work from starting, the player's input first.
        or (course.idle and Controller.idleHeld(player,state,now))
    local relief, drawback, acquired, readings, waitingForTier, careResolved
    if course.kind=="meditation" and Actions.mine(head,"autopilot") and isPractice(head,course.kind)
            and head:isStarted() and not head.secondNatureStopped then
        readings=practiceReadings(player,nil,true)
        if minimumActive then
            careResolved=not Controller.tierCareNeed(course,readings)
            waitingForTier=not careResolved and current<math.min(minimum.target,target)
        end
        if course.need=="mindfulness" then
            acquired=PracticeCare.acquired(course,readings)
            -- Lifestyle's boredom limit governs starting. Ending a hunger course
            -- over boredom throws away the build-up it exists for.
            drawback=not Controller.mindfulnessEnabled() or (hungerCare and (not PracticeCare.hungry(readings.HUNGER,readings.hungerLevel)
                    or not PracticeCare.hungerUnlocked(levels(player)))
                or not hungerCare and (readings.BOREDOM or 0)>20)
                or (readings.PAIN or 0)>(course.before.PAIN or 0)+10
                or (course.target=="health" and (not PracticeCare.healingEnabled(readings.healFactor)
                    or not readings.healthSafe or readings.HEALTH<course.before.HEALTH-(course.lowHealthHeal and 0.01 or 2)))
                or (course.target=="panic" and readings.PANIC and readings.PANIC<5)
                or (course.target=="pain" and readings.painReliefActive)
        elseif course.need~="training" then
            relief=PracticeCare.improved(course,readings)
            drawback=(readings.BOREDOM or 0)>10 or (readings.PAIN or 0)>=10
                or (course.need=="unhappiness" and not PracticeCare.unhappinessContext(readings.BOREDOM,readings.PAIN))
        end
        if state.recovery and course.need~="mindfulness" and course.need~="training" and not (priority or relief or drawback or waitingForTier) then
            Controller.offerRecoveryHandoff(player,state,head,now)
            if not state.pending then
                state.practiceCare=nil
                state.practiceCareNext=now+120000
                return
            end
        end
    end
    if careResolved==nil and head and Actions.mine(head,"autopilot") and isPractice(head,course.kind)
            and head:isStarted() and not head.secondNatureStopped
            -- Lifestyle's early stop costs Yoga XP below level 10, once the session has gained some.
            and PracticeCare.endsWhenMet(course,
                (type(head.skillLevel)=="number" and head.skillLevel or course.rank)<10 and head.gainedXP~=0) then
        readings=practiceReadings(player,nil,course.need~="stiffness")
        careResolved=not Controller.tierCareNeed(course,readings)
    end
    if not Tiers.wellnessEnabled() or priority or drawback or careResolved or (relief or acquired) and not waitingForTier
            or (course.restOver and course.restOver(now))
            or now-course.startedAt>=(waitingForTier and course.tierMaxMs or course.maxMs)
            or (course.need~="training" and Options.practiceCare and not Options.practiceCare()) then
        state.practiceCare=nil
        state.practiceCareNext=now+120000
        if course.need=="training" then course.cut=priority end -- a plan's session: ended by a need, or by its time
        if hungerCare and priority then state.hungerAid=nil end -- a meal, drink or player need interrupted; no failure
        if waitingForTier and not priority and not drawback then
            state.practiceCareNotice="The selected tier was not confirmed before the care practice ended."
            state.practiceCareNoticeUntil=now+5000
        end
        if acquired and not priority and not drawback then
            Controller.armMindfulnessWatch(player,state,now,course,readings,true)
        elseif relief and not priority and not waitingForTier then
            state.practiceCareNotice="The game showed relief after the care practice."
            state.practiceCareNoticeUntil=now+5000
        end
        breakForCare(player,state,priority and "Prioritizing a more urgent need."
            or acquired and not drawback and "Mindfulness is active. Checking for the matching effect with the queue free."
            or relief and (state.recovery and "The care practice helped; monitoring other needs." or "Stress eased; returning to training.")
            or (state.recovery and "Ending the optional care break and checking needs again."
                or "Ending the optional care break and rechecking training and supplies."),
            priority or (drawback and "practice-drawback") or (careResolved and "need-resolved")
                or (acquired and "moodle-acquired") or (relief and "relief-observed") or "practice-window-ended")
        if state.recovery or state.backgroundPractice then state.cooperativePending={} end
    end
end

-- A wall timestamp cannot tell a paused game from a failed operation. Count
-- only neighboring observations of the same native head. A new batch step,
-- meaningful walking displacement, or forward job progress resets its stall.
-- Whether a plan's receipt or loans are still owed (an activity changed something, or borrowed it).
-- (A glass round counts: its own way out runs from Controller.update, even after a Stop.)
function Controller.planOwes(player,state)
    return (state.waitingLoans and #state.waitingLoans > 0) or Runner.owes(player,state)
        or require("SecondNature/Autopilot/GlassLoop").round(player)~=nil
end
function Controller.planPoll(player,state) if state.loans and #state.loans>0 then Runner.keep(player,state) end end

-- Every update: loans the plan holds are saved as they change, and what a stopped or loaded
-- survivor is owed is put back, one step at a time. True while a step is under way.
function Controller.planTick(player,state,now,careFirst)
    Runner.retryLoans(player,state)
    Runner.keep(player,state)
    Runner.settleNotice(player,state)
    -- Loans a chore made with nothing changed (a bottle of alcohol, a needle) have no receipt: they are let go all the same.
    if careFirst or not (Receipt.owed(player) or Runner.owes(player,state)) then return false end
    -- Autopilot's plan slot puts things back after its care; any other job (Yoga after a switch) or none (stopped, loaded) here.
    if state.active and state.recovery and state.mode~="treat" then return false end
    -- True when it acted; "wait" when it is only waiting (Auto All holds the survivor, or the rounds set down are out of reach).
    local acted,waiting=Runner.restore(player,state,now)
    if not acted then return false end
    return waiting and "wait" or true
end

-- Whether a plan's own work (an entry's phase, "reloading", "fitness") is what the queue is doing.
function Controller.planWorking(state) return state.plan ~= nil and Registry.isPlanned(state.phase) end

-- While one of the plan's actions runs: its progress, how long it has stood still, and the
-- needs that break it off. Returns the care reason, or nil. A stall ends the batch here and is
-- judged by Runner.settle when the plan next looks.
function Controller.watchPlan(player,state,queue,now,urgent,bedtime)
    local work=state.plan and state.plan.current
    if not work then return nil end
    local head=queue[1]
    Runner.sample(player,state,head,now)
    local ms=head and Actions.mine(head,"autopilot") and Controller.stallTime(player,state,work,head,now,false) or 0
    if ms>=Runner.stallBudget(work) then
        work.stalled=true
        log:event("plan.stalled", {"method", work.method, "stillMs", ms, "budgetMs", Runner.stallBudget(work), "progress", work.last}, player)
        clearOwned(player,state)
        return nil
    end
    -- A safety stop (pain, Endurance) and urgent care hold even with a menu or map open: it pauses only new work.
    local def=Registry.get(work.id)
    if def and def.holds and def.holds(player,state.plan) then return "work-held" end
    if state.contextVisible then return urgent and Controller.planNeed(player,state,now,urgent,bedtime) or nil end
    -- Idle training ends the moment the player is back at the controls.
    if state.plan.explicit==false and not Recovery.permit(player,state,"idle",now) then return "player-present" end
    return Controller.planNeed(player,state,now,urgent,bedtime)
end

-- What the plan's work gives way to: a critical need, a pressing one with a confirmed answer, pain,
-- Lifestyle's care, sleep. Reading for the plan gives way to the same.
function Controller.planNeed(player,state,now,urgent,bedtime)
    -- A glass round waits out anything short of critical; a critical need ends the round first (GlassLoop.tick).
    if require("SecondNature/Autopilot/GlassLoop").round(player) then return nil end
    return urgent and "critical-food-or-water"
        or Needs.pressing(player,"water") and Controller.polled(player,state,"water") and "water"
        or Needs.pressing(player,"food") and Controller.polled(player,state,"food") and "food"
        or painAvailable(player,state,now) and "painkillers-available"
        or lifestyleReady(player,state,now) and "lifestyle-care"
        or sleepAdmitted(bedtime) and Recovery.permit(player,state,"sleep",now) and "sleep"
        or nil
end

function Controller.stallTime(player,state,operation,head,now,walking)
    local w=operation.stallWatch
    if not w or w.head~=head then
        w={head=head,ms=0}
        operation.stallWatch=w
    end
    local native=player:getCharacterActions()
    if not head or not Actions.mine(head,"autopilot") or head.secondNatureStopped or head.secondNatureFinished
            or not state.pending or ISTimedActionQueue.getTimedActionQueue(player).current~=head
            or not head.action or native:size()~=1 or not native:contains(head.action) or not head:isStarted()
            or state.contextVisible or state.inspectingUI or state.aimStarted
            or (getGameSpeed and getGameSpeed()==0) then
        w.at=nil
        return 0
    end
    local changed=false
    if walking and routeAction(head) then
        local x,y=player:getX(),player:getY()
        if not w.x or (x-w.x)^2+(y-w.y)^2>=0.01 then w.x,w.y,changed=x,y,true end
    elseif head.action.getJobDelta then
        local delta=head.action:getJobDelta()
        if type(delta)=="number" and delta>=0 and delta<=1 and (not w.delta or delta>w.delta+0.00001) then
            w.delta,changed=delta,true
        end
    end
    if changed then w.ms=0
    elseif w.at and now>=w.at and now-w.at<=2000 then w.ms=w.ms+now-w.at end
    w.at=now
    return w.ms
end

function Controller.abandonCare(player,state,course,now)
    log:event("lifestyle.stalled", {"kind", course.target.kind, "key", course.target.key}, player)
    LifestyleCare.reject(state,course.target,now)
    state.lifestyleCourse=nil
    state.lifestyleNotice="A care action stopped making progress. Carrying on without it."
    clearOwned(player,state)
end

-- A job is one trace in the log: begun at its start, finished with how it ended.
function Controller.endJobTrace(state, outcome)
    local trace = state.jobTrace
    if trace then
        state.jobTrace = nil
        trace:finish(tostring(outcome))
    end
end

function Controller.traceBeat(player,state)
    if not log:heartbeatDue("heartbeat", player) then return end
    local trip,course=state.excursion,state.practiceCare
    log:heartbeat("heartbeat", {"mode", state.mode, "phase", state.phase, "practice", state.trainingKind, "relief", course and course.need, "trip", trip and (tostring(trip.traceId)..":"..tostring(trip.stage)), "supply", state.supplyKind, "loans", #state.loans, "tally", Controller.tally(state), "me", Describe.player(player)}, player)
end

function Controller.traceResume(player,state,now,quietMs)
    log:event("resume", {"waitedMs", state.yieldedAt and now-state.yieldedAt, "quietMs", quietMs, "trip", state.excursion and state.excursion.stage}, player)
end

function Controller.traceWalkStop(player,trip,action,nativeFailure)
    log:event("trip.walk-stopped", {"leg", trip.traceId, "stage", trip.stage, "action", tostring(action.Type), "path", nativeFailure and "Failed" or tostring(action.result), "need", trip.kind, "from", trip.origin.x..":"..trip.origin.y..":"..trip.origin.z, "to", trip.target and Describe.square(trip.target.square) or nil, "approaches", action.secondNatureApproaches or "stock"}, player)
end

local function takeOverPlan(player,state,now)
    for _,kind in ipairs({"food","water"}) do
        local level=Needs.level(player,kind)
        if Needs.due(player,kind) then
            local full=player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN)>=3
            if not (kind=="food" and full) then
                if comfortSupplyAvailable(player,state,kind,true) then return kind end
                -- One admission for every practice plan: the one the runner asks (a posture retry included).
                if kind=="food" and not Controller.practiceBlocked(state,now)
                        and (Controller.hungerPlan(player,state) or Controller.hungerBridgeable(player,state,now)) then return "practice" end
                -- At Critical Autopilot looks into unknown containers as a last resort.
                state.desperate=level>=4 or nil
                local target=nearbyTarget(player,state,kind,kind=="water" and full)
                state.desperate=nil
                if target and target.unknown then return "inspect" end
            end
        end
    end
    if not Needs.critical(player,"food") and not Needs.critical(player,"water") and Recovery.moodSevere(player) then
        if stat(player,"BOREDOM")>=recoveryPolicy.readAt and comfortSupplyAvailable(player,state,"literature",true) then return "literature" end
        local med,yoga=levels(player)
        if practiceCare(player,state,now,meditationGate(player),yogaAdmission(player),med,yoga,nil,nil,nil,nil,nil,true) then return "relief" end
    end
end

function Controller.takeOverBlocked(player,state,now)
    return player:isAsleep() or Presence.quietMs(Body.of(player))<Tune.takeOverQuietMs or player:pressedMovement(true)
        or (player:isPlayerMoving() and not require("SecondNature/Autopilot/ActionYield").foreignMoving(player,queueFor(player))) or state.walkTakenOver
        or state.aimStarted or player:isAiming() or player:pressedAim() or player:isAttacking() or player:isDraggingCorpse()
        or Recovery.danger(player)=="engaged"
end

-- After a takeover that freed the queue: a mod that queues its next action whenever the
-- queue empties must not win the race against Autopilot's care. For a short, bounded time
-- (a few seconds, a few clears) what the foreign work adds is cleared again, until Second
-- Nature's own action is at the head; the update that clears carries straight on into
-- care, so the care is queued before that work can return. It ends at once when the
-- player touches anything, or when the care it cleared for is no longer possible.
-- True when it cleared.
function Controller.holdQueue(player,state,queue,now)
    local hold=state.takeOverHold
    if not hold then return false end
    local head=queue[1]
    -- Over once our action is at the head, or on any deliberate input since it began.
    if (head and Actions.mine(head,"autopilot")) or Presence.quietMs(Body.of(player))<now-hold.at
            or now<hold.at or now-hold.at>=Tune.takeOverHoldMs
            or hold.clears>=Tune.takeOverHoldClears or state.guard or not state.takeOver
            or not Recovery.away(player) or Controller.takeOverBlocked(player,state,now)
            or not takeOverPlan(player,state,now) then
        state.takeOverHold=nil
        return false
    end
    -- Intake, whoever queued it, is never cleared; nor a handoff still draining.
    local Yield=require "SecondNature/Autopilot/ActionYield"
    if not head or Yield.caring(player,head)
            or not Actions.canClear(Body.of(player),head) or not Actions.foreign(Body.of(player),"autopilot") or Yield.firstIntake(queue)
            or ISTimedActionQueue.getTimedActionQueue(player).secondNatureHandoff then return false end
    hold.clears=hold.clears+1
    local cleared=#queue
    ISTimedActionQueue.clear(player)
    state.pending=nil
    log:event("takeover.hold", {"cleared", cleared, "head", Describe.action(head), "clears", hold.clears}, player)
    return true
end

-- Care while somebody else's actions keep the queue busy: a carried bite or sip
-- after the running action (always, with Eat and drink between actions on; for
-- severe needs only, with that off), then taking over for actionable needs while away.
-- True when it took the queue over.
function Controller.betweenActions(player,state,queue,now)
    state.takeOver=Options.takeOver and Options.takeOver() or false
    if Controller.holdQueue(player,state,queue,now) then return true end
    if state.takeOver and require("SecondNature/Autopilot/Coexist").reloading(player,queue) and Controller.takeOver(player,state,queue,now) then return true end
    local between=Options.careBetween()
    local severe=Interject.severe(player,state)
    local placed=(between or severe) and Recovery.between(player,state,queue,now,not between and 3 or nil)
    return Controller.takeOver(player,state,queue,now,placed)
end

function Controller.takeOver(player,state,queue,now,placed)
    local bleeding=state.guard and state.guard.level=="bleeding"
    if not state.takeOver or (state.guard and not bleeding) then return false end
    local watch=state.takeOverWatch
    if watch and now>=watch.at and now<watch.at+watch.waitMs then return false end
    if Controller.takeOverBlocked(player,state,now) then return false end
    local head=queue[1]
    local Yield,Coexist=require "SecondNature/Autopilot/ActionYield",require "SecondNature/Autopilot/Coexist"
    -- Only somebody else's work: never our own bite or sip.
    if not head or Actions.mine(head,"autopilot") or Yield.caring(player,head)
            or ISTimedActionQueue.getTimedActionQueue(player).secondNatureHandoff then return false end
    -- A bite or sip placed this very tick is on its way.
    if placed then return false end
    if not Recovery.away(player) then state.takeOverStall=nil; return false end
    if not bleeding and not Needs.due(player,"food") and not Needs.due(player,"water") and not Recovery.moodSevere(player) then return false end
    local food,water=Needs.level(player,"food"),Needs.level(player,"water")
    local intake,at=Yield.firstIntake(queue)
    -- Being eaten or drunk right now: left to finish.
    if intake and (at==1 or intake:isStarted()) then state.takeOverStall=nil; return false end
    for _,action in ipairs(state.interject and state.interject.actions or {}) do
        if action:isStarted() and not action.secondNatureFinished then state.takeOverStall=nil; return false end
    end
    if intake or state.interject then
        -- A prerequisite finishing brings the meal closer. A producer inserting its
        -- successor ahead of the same meal has made no progress toward feeding the survivor.
        local key=intake or state.interject
        local stall=state.takeOverStall
        if not stall or stall.key~=key or (at and stall.at and at<stall.at) or now<stall.since then
            state.takeOverStall={key=key,at=at,since=now}
            return false
        end
        if now-stall.since<Tune.biteStallMs then return false end
    else state.takeOverStall=nil end
    -- Only with something to do instead.
    if state.takeOverPlanAt and now>=state.takeOverPlanAt and now-state.takeOverPlanAt<1000 then return false end
    state.takeOverPlanAt=now
    if not Actions.canClear(Body.of(player),head) then return false end
    local plan=bleeding and "firstaid" or takeOverPlan(player,state,now)
    if not plan then return false end
    local cleared=0
    local function clearWork()
        if cleared>0 then return end
        cleared=#queue
        if not Coexist.pauseReload(player,state,queue,plan) then ISTimedActionQueue.clear(player) end
        state.interject,state.interjectNext=nil,nil
    end
    if bleeding and not Recovery.firstAid(player,state,now,clearWork) then
        -- A missing dressing need not hold up the carried meal or drink already waiting,
        -- nor a meal or drink within reach: whatever else care can do now still goes ahead.
        local bite=state.interject
        if bite and intake and intake==bite.action and Needs.due(player,bite.kind)
                and Interject.supply(player,bite.kind,state.rejected) then plan=bite.kind
        else
            -- Only what the bleeding guard still allows: eating or drinking, not reading or practice.
            plan=takeOverPlan(player,state,now)
            if plan~="food" and plan~="water" then return false end
        end
    end
    if cleared==0 and intake and intake.secondNatureInterject and at==2 and not Coexist.reloading(player,queue) then
        cleared=Yield.stopHeadForBite(player)
    end
    if cleared==0 then
        clearWork()
        state.pending=nil
        state.takeOverHold={at=now,clears=0}
    end
    state.takeOverStall=nil
    -- A takeover that led to no care at all waits longer the next time.
    local queued=state.tally and state.tally.queued or 0
    local waitMs=Tune.takeOverRetryMs
    if watch and watch.queued==queued then waitMs=math.min(Tune.takeOverLimitMs,watch.waitMs*2) end
    state.takeOverWatch={at=now,waitMs=waitMs,queued=queued}
    Controller.count(state,"takeovers")
    local reason=plan=="firstaid" and "away-bleeding" or (food>=4 or water>=4) and "away-critical" or (food>=3 or water>=3) and "away-severe" or "away-need"
    log:event("takeover", {"reason", reason, "plan", plan, "food", food, "water", water, "head", Describe.action(head), "cleared", cleared, "intakeCleared", intake~=nil and not intake.secondNatureInterject, "nextWaitS", waitMs/1000}, player)
    Decisions.note(state,"takeover","Autopilot interrupted work to address a need while you are away.")
    return true
end

function Controller.finishAwayCare(player,state,queue,now)
    local head=queue[1]
    if state.mode~="recovery" or not queue[2] or not Actions.mine(head,"autopilot") or not Recovery.away(player) then return false end
    local Yield=require "SecondNature/Autopilot/ActionYield"
    if Yield.caring(player,head) then return true end
    if not (Options.takeOver and Options.takeOver()) or Presence.quietMs(Body.of(player))<Tune.takeOverQuietMs then return false end
    local trip=state.excursion
    local need=(state.pending and state.pending.reliefNeed) or state.supplyKind or (trip and trip.stage=="outbound" and trip.kind)
    if need=="hunger" then need="food" elseif need=="literature" then need="boredom" end
    if not (state.aidTry and state.aidTry.step.urgent or (need=="food" or need=="water") and Needs.due(player,need)
            or (need=="boredom" or need=="unhappiness") and Recovery.moodDue(player,need)) then return false end
    for index=2,#queue do
        local waiter=queue[index]
        if not Actions.mine(waiter,"autopilot") and Yield.caring(player,waiter) then return false end
    end
    return true
end

function Controller.owesAidReturn(state)
    if state.aidOrigin then return true end
    for _,loan in ipairs(state.loans) do
        if loan.aidReturn and (loan.aidWalks or 0)<2 then return true end
    end
    return false
end

function Controller.handBackReload(player,state,now,attempted)
    if state.pending or state.excursion or state.interject or state.practiceCare or state.guard
            or state.inspectingUI or state.contextVisible or player:isAsleep() or queueFor(player)[1]
            or Actions.nativeBusy(Body.of(player)) or Controller.takeOverBlocked(player,state,now) then return false end
    if state.active and (state.aidLoans or state.aidTry or Controller.owesAidReturn(state)) then return false end
    if state.active and state.mode=="recovery" and Options.takeOver() and takeOverPlan(player,state,now)
            and not (attempted and now-state.pausedReload.at>=Tune.takeOverHoldMs) then return false end
    return require("SecondNature/Autopilot/Coexist").finishReload(player,state,true)
end

-- Only the optional diet meal plans portions for calories (Consumables.dietFor).
function Controller.syncDiet(player,state)
    Consumables.dietFor = state and state.dietEating and player or nil
end

function Controller.update(player)
    local state = states[player]
    Controller.syncDiet(player,state)
    if not state or not player:isLocalPlayer() then return end
    Controller.outdoorTick(player,state)
    Actions.handoff(state.body)
    if state.switchTo and Controller.continueSwitch(player,state) then return end
    if not state.active and #state.loans == 0 and not state.releasePending and not state.maskRestore and not state.bagPark and not state.pausedReload
            and not Controller.planOwes(player, state) then return end
    if Needs.hasDrinkSweep(state.rejected) and stat(player,"THIRST")<=Needs.residualThreshold then
        Needs.endDrinkSweep(state.rejected)
        if state.travelScan then state.travelScan.water=nil end
    end
    local now = Controller.wallMs()
    local queue = queueFor(player)
    -- A glass round that must end owns the survivor until its shoes are back on, it is off the glass and first aid is asked: no
    -- guard, low-health pause, danger pause or care break comes first (GlassLoop.lua).
    if require("SecondNature/Autopilot/GlassLoop").tick(player,state,queue,now) then return end
    Controller.observeMaskRestore(player,state,queue)
    sampleInspection(player, state, queue, now)
    Recovery.allowTainted(state)
    if state.active and state.recovery then
        if Recovery.observe(player,state,now) then return end -- the safety ladder is leaving the game
        if Controller.recoveryYields(player,state,queue) then return end
    else
        local danger = unsafeReason(player, state)
        if danger then
            if state.active then Controller.stop(player, danger)
            elseif state.pending or state.releasePending then clearOwned(player, state) end
            return
        end
        if state.active and Controller.threatYields(player,state,now) then return end
    end
    if Controller.lowHealthTransition(player,state) then return end
    local outbound=state.active and state.excursion
    if outbound and outbound.stage=="outbound" and not Options.searchNearby() then
        -- Retain only the way home. Release the exact owned batch, never the
        -- player's queue. The normal idle/drain gates decide when a return is safe.
        outbound.stage="resume-home"
        clearOwned(player,state)
        return
    end
    if state.active and nativeDrainStuck(player, state, queue, now) then
        if state.recovery then
            Controller.pauseRecovery(player,state,"Autopilot is waiting for its canceled action to settle.","settling-action")
        else
            Controller.giveUp(player, "Training stopped because its canceled action did not settle. No other action was interrupted.")
        end
        return
    end
    if state.active and checkHomeRecovery(player, state, queue, now) then return end
    if state.active then
        -- A possibly analgesic foreign pill invalidates attribution before sampling effects.
        PainCare.observeForeign(player, state, queue, now)
        PainCare.observe(player, state, now)
    end
    local drain=state.restroomDrain
    if drain then
        local native=player:getCharacterActions()
        if state.pending==drain.batch and not queue[1] and not state.contextVisible and not state.inspectingUI
                and not state.aimStarted and not state.walkTakenOver and not player:pressedMovement(false)
                and now>=drain.at and now-drain.at<750 and ((native:size()==1 and native:contains(drain.handle))
                    or (native:isEmpty() and Actions.nativeBusy(state.body))) then
            return -- a trailing handle/animation flag, never a different action
        end
        state.restroomDrain=nil
    end
    local finishCare=Controller.finishAwayCare(player,state,queue,now)
    local occupied = Actions.occupied(state.body, "autopilot", finishCare) or state.inspectingUI
    local lost = observeTrainingBatch(player, state, queue, now)
    if state.stalledSkill then
        Controller.giveUp(player,stalledMessage(state.stalledSkill))
        return
    end
    if lost and atSkillGoal(player, state) then
        -- XP may arrive before the missing action's receipt. Settle loans and
        -- complete normally; there is no fourth loss or restart after the goal.
        state.pending, state.trainingKind, lost = nil, nil, false
        closePractice(state)
    end
    local moving = state.active and (player:pressedMovement(false) or state.walkTakenOver)
    state.walkTakenOver=nil
    if state.active then
        Controller.observeRecoveryTier(player,state,queue,now,
            occupied or moving or player:isAsleep() or state.contextVisible or state.aimStarted or (getGameSpeed and getGameSpeed()==0))
    end
    local busy = occupied or lost or moving
    local careHandoff = state.active and state.careHandoff
    local careUIWait = careHandoff and (state.contextVisible and careMenuWait or state.inspectingUI and careWindowWait)
    -- Real actions and recognized game/UI states have no time limit. The
    -- animation flag can outlive either a lost action or our own care break.
    -- A bare flag with no Lua/Java or other evidence cannot arm us forever.
    local unconfirmed = occupied and state.active and (lost or state.lostWithoutAction or careHandoff)
        and not queue[1] and player:getCharacterActions():isEmpty() and not ISTimedActionQueue.isPlayerDoingAction(player)
        and not state.inspectingUI and not state.contextVisible and not player:isAsleep() and not moving and not state.aimStarted
    if unconfirmed then
        if not state.unconfirmedSince or now < state.unconfirmedSince then state.unconfirmedSince = now end
        if now - state.unconfirmedSince >= unconfirmedSettleTimeout then
            Controller.giveUp(player, careHandoff
                and "Care could not start: the game still reported activity without a current action. Start again when ready."
                or "Training stopped; the game reported activity without a current action. Start again when ready.")
            return
        end
    else
        state.unconfirmedSince = nil
    end
    if (occupied and not unconfirmed) or state.contextVisible or moving then
        -- A genuine takeover is not an unexplained loss, but also isn't a
        -- successful training action. Keep any pre-existing retry budget.
        state.lostWithoutAction = nil
    elseif lost and not state.yielding then
        state.lostWithoutAction = true
        state.unknownPauses = 1 + (state.unknownPauses or 0)
        if state.unknownPauses >= 4 then
            Controller.giveUp(player, "Training was interrupted repeatedly without another action. Start again when ready.")
            return
        end
        state.quietMs = 750 * 2 ^ (state.unknownPauses - 1)
    end
    local quietMs = math.max(state.recovery and Controller.cooperativeWindowMs or state.quietMs or 750,
        Controller.takeoverQuietMs(state,now))
    if state.active then
        local ready, reason = available(player, state.mode)
        if not ready and state.recovery then
            setPhase(state,"recovering",reason)
            Recovery.unready(player,state,reason,now)
            return
        end
        Recovery.ready(player,state)
        if not ready then Controller.stop(player, reason); return end
    end
    if state.releasePending then
        if clearOwned(player, state) then
            state.careReleaseSince = nil
        elseif careHandoff then
            noteCareWait(state, careUIWait or "Waiting for the previous action to settle before care.")
            -- A real Java/foreign action owns its time. Only disarm the mod
            -- when the release is stuck with no evidence of actual player work.
            local orphaned = not careUIWait and not moving and not state.aimStarted and not player:isAsleep()
                and player:getCharacterActions():isEmpty() and not ISTimedActionQueue.isPlayerDoingAction(player)
                and not Actions.foreign(state.body, "autopilot")
            if orphaned then
                if not state.careReleaseSince or now < state.careReleaseSince then state.careReleaseSince = now end
                if now - state.careReleaseSince >= unconfirmedSettleTimeout then
                    Controller.giveUp(player, "Care stopped: Second Nature could not release its previous action. Start again when ready.")
                end
            else
                state.careReleaseSince = nil
            end
        end
        return
    end
    if not state.active and #state.loans == 0 and not state.maskRestore and not state.bagPark and not state.pausedReload
            and not Controller.planOwes(player, state) then return end
    if state.aimStarted then state.idleSince = nil; return end
    -- A takeover that left nothing queued and nothing running goes straight on into care in
    -- this update: the queue stays empty only until the foreign work puts something back.
    local freed
    if busy then
        state.mindfulnessWatch=nil
        local took=state.recovery and state.mode~="treat" and state.active and occupied and not moving
            and Controller.betweenActions(player,state,queue,now)
        if took then queue=queueFor(player) end
        freed=took and #queue==0 and not Actions.nativeBusy(state.body)
        if not freed then
            if took then return end
            yieldToPlayer(player, state, lost and not occupied and not state.contextVisible and not moving, moving, unconfirmed)
            if careHandoff then
                noteCareWait(state, careUIWait or (unconfirmed and "Waiting for the game's animation flag to settle before care.")
                    or "Waiting for your current action before care.")
            end
            return
        end
    end
    if player:isAsleep() then
        -- Asleep mid-read: the game cleared the queue, so the book goes back on waking.
        if state.study then Controller.closeStudy(player,state,now,"asleep"); state.pending=nil end
        state.idleSince,state.sleepDeclined=nil,nil
        if state.bedTry then state.bedTry.slept=true end
        if state.active then setPhase(state, "sleeping", state.recovery and "Sleeping. Continues after waking." or "Sleeping. Training resumes after waking.") end
        return
    end
    if state.yielding then
        if state.contextVisible then
            if careHandoff then noteCareWait(state, careMenuWait) end
            state.idleSince = nil
            return
        end
        if not state.idleSince or now < state.idleSince then state.idleSince = now end
        if now - state.idleSince < quietMs and not freed then return end
        Controller.traceResume(player,state,now,quietMs)
        state.yielding, state.idleSince, state.lostWithoutAction, state.pauseNotice = nil, nil, nil, nil
        if state.active then setPhase(state, "resuming", state.recovery and "Checking recovery needs now that the queue is free."
            or "Checking your current needs and training spot.") end
    end
    if state.lastUpdate and now >= state.lastUpdate and now - state.lastUpdate < 250 and not freed then return end
    state.lastUpdate = now
    Controller.traceBeat(player,state)
    Controller.observeMindfulness(player,state,queue[1],now)
    local trip = state.excursion
    if trip and trip.indirect and (trip.stage=="outbound" or trip.stage=="inspect") then
        local urgent=Needs.critical(player,"water") and "water" or Needs.critical(player,"food") and "food"
        if urgent and trip.kind~=urgent then
            -- Don't spend the return walk thirsty if a ready drink is in hand.
            -- Only disarm this optional leg; ordinary native drain/yield gates
            -- run before re-admitting an urgent action on the next idle tick.
            trip.stage="urgent"
            clearOwned(player,state)
            return
        end
    end
    if trip and trip.stage == "outbound" and trip.careTarget
            and (not Options.searchNearby() or Needs.critical(player,"water") or Needs.critical(player,"food")
                or not LifestyleCare.need(player,trip.kind)) then
        trip.stage="resume-home"
        clearOwned(player,state)
        if not state.releasePending then returnToOrigin(player,state,now) end
        return
    end
    if trip and trip.kind == "pain" and (trip.stage == "outbound" or trip.stage == "inspect")
            and (not Options.searchNearby() or Needs.critical(player, "water") or Needs.critical(player, "food")
                or not wantsPainCare(player, state, now)) then
        -- The need, treatment or permission can change while walking. Never
        -- borrow or dose just because a previously valid trip reached its target.
        trip.stage = "resume-home"
        clearOwned(player, state)
        if not state.releasePending then returnToOrigin(player, state, now) end
        return
    end
    if trip and trip.egressPlan and not Options.searchNearby() then
        state.excursion=nil
        clearOwned(player,state)
        return
    end
    if state.excursion and state.excursion.stage == "outbound" and not state.excursion.egressPlan and state.excursion.target.part
            and not vehicleTargetAvailable(player, state.excursion.target) then
        Controller.abandonVehicle(player,state,now)
        return
    end
    if state.active and state.cycle and not state.contextVisible then
        local stalled=observePractice(player,state,queue,now,false)
        if stalled then
            Controller.giveUp(player,stalledMessage(stalled))
            return
        end
    end
    if #queue > 0 then
        -- A batch the plan queued moves what is owed one transfer at a time: the saved count follows each.
        Controller.planPoll(player, state)
        if state.bagPark then state.bagPark.careAt = now end
        if state.lifestyleCourse then
            local course=state.lifestyleCourse
            if not course.received and LifestyleCare.receipt(player,course) then
                course.received,course.stallWatch=true,nil
            end
            if Controller.stallTime(player,state,course,queue[1],now,false)>=60000 then
                Controller.abandonCare(player,state,course,now)
                return
            end
        end
        if state.excursion and (state.phase=="travelling" or state.phase=="bed")
                and Controller.stallTime(player,state,state.excursion,queue[1],now,true)>=30000 then
            if state.phase=="bed" then
                state.excursion.stage="resume-home"
                Recovery.bedFailed(player,state,now)
                clearOwned(player,state)
            elseif state.excursion.egressPlan then
                state.excursion=nil
                clearOwned(player,state)
                state.careNotice="The path off the blocked tile did not finish. Checking other care options."
            elseif not Controller.abandonStalledSupply(player,state,now) then
                Controller.giveUp(player, "The supply route was blocked or took too long. Stopped without forcing movement.")
            end
            return
        end
        local urgent = Needs.critical(player, "water") or Needs.critical(player, "food")
        local bedtime=sleepReadiness(player,state)
        if state.practiceCare then
            Controller.updateCarePractice(player,state,queue[1],now,urgent,bedtime)
        elseif state.phase == "studying" then
            local reason=Controller.studyBreak(player,state,now,urgent,bedtime)
            if reason then
                Controller.closeStudy(player,state,now,"care:"..reason)
                breakForCare(player,state,"Putting the book down: something needs doing.",reason)
            end
        elseif state.phase == "meditation" then
            local meditation, yoga = levels(player)
            local work,cycle=state.practiceWork,state.cycle
            local enduranceOnly=work and work.bridge==yogaEnduranceBridge
            local boredom = stat(player, "BOREDOM")
            -- Breaking off resets Lifestyle's focus and Mindfulness build-up, so
            -- only a pressing need with a confirmed answer is worth it. The rest
            -- waits for this practice to end on its own.
            local reading = boredom >= interruptBoredom and Controller.polled(player,state,"literature",true)
            local eating=Needs.pressing(player,"food") and Controller.polled(player,state,"food")
            local drinking = Needs.pressing(player,"water") and Controller.polled(player,state,"water")
            local pain = not state.contextVisible and painAvailable(player, state, now)
            local lifestyle = not state.contextVisible and lifestyleReady(player,state,now)
            local reason=urgent and "critical-food-or-water" or drinking and "water" or eating and "food"
                -- A meditation tier goal is the practice a hunger course would be, whatever its target: care inside a goal
                -- does not start that course (the goal's own practice resumes), so breaking off for it flapped care and
                -- practice every tick and never built a tier. Food at hand and critical hunger still break it off (above);
                -- once the goal ends, the ordinary flow offers the course.
                or not (state.tierGoal and state.tierGoal.kind=="meditation")
                    and Needs.pressing(player,"food") and Controller.firstHungerCourse(player,state) and "hunger-care"
                or pain and "painkillers-available" or reading and "boredom-reading" or lifestyle and "lifestyle-care"
                or (sleepAdmitted(bedtime) and (not state.recovery or Recovery.permit(player,state,"sleep",now))) and "sleep" or (meditation >= 10 and not state.backgroundPractice
                    and not state.tierGoal and not enduranceOnly) and "meditation-rank-cap"
            if reason then
                breakForCare(player, state, "Taking a care break before resuming training.", reason)
            elseif not state.contextVisible or enduranceOnly then
                local head=queue[1]
                if Controller.observeTierHead(player,state,head,now) then return end
                if cycle and work and work.bridge and Actions.mine(head,"autopilot") and isPractice(head,"meditation")
                        and not head.secondNatureStopped and (enduranceOnly or work.bridgeStartedAt and head:isStarted()) then
                    local gate=yogaAdmission(player)
                    cycle.gates.yoga=gate
                    local done=enduranceOnly and (gate.kind~="endurance" or (yoga>=10 and not state.backgroundPractice))
                        or not enduranceOnly and (gate.ready or now-work.bridgeStartedAt>=yogaBridgeMs)
                    if done then
                        state.trainingKind=nil
                        closePractice(state)
                        -- Intentional switch or recovery bound, never an
                        -- unexplained loss and never a completed Meditation.
                        -- Keep the same native idle/release guards as a care break.
                        state.careHandoff=true
                        clearOwned(player,state)
                        noteCycle(state,gate.ready and "handoff" or "recovery","yoga",nil)
                        setPhase(state,"cycling",enduranceOnly and yoga>=10 and not state.backgroundPractice and "Yoga has reached its training goal."
                            or gate.ready and "Yoga is now available. Finishing the current training handoff."
                            or enduranceOnly and "Endurance no longer blocks Yoga. Checking its other requirements."
                            or "Meditation recovery interval ended. Waiting for Yoga's native requirement.")
                    end
                end
                if not enduranceOnly then Controller.offerRecoveryHandoff(player,state,head,now) end
            end
        elseif state.phase == "yoga" then
            -- An early stop costs XP and the Zen a finished session grants.
            local reason=urgent and "critical-food-or-water"
                or Needs.pressing(player,"water") and Controller.polled(player,state,"water") and "water"
                or Needs.pressing(player,"food") and (Controller.polled(player,state,"food") and "food"
                    or Controller.firstHungerCourse(player,state) and "hunger-care")
            if reason then
                breakForCare(player, state, "Taking an urgent care break. Lifestyle may apply its normal early-stop yoga penalty.", reason)
            elseif not state.contextVisible then Controller.observeTierHead(player,state,queue[1],now) end
        elseif state.phase == "standing" and now - state.actionStarted > 15000 then
            Controller.giveUp(player, "Could not stand up here. Move to clear ground and start again.")
        elseif Controller.planWorking(state) then
            local reason = Controller.watchPlan(player, state, queue, now, urgent, bedtime)
            if reason then breakForCare(player, state, "Taking a care break before resuming training.", reason) end
        end
        return
    end
    if state.contextVisible then
        if careHandoff then noteCareWait(state, careMenuWait) end
        if state.pending then
            for _, action in ipairs(state.pending) do
                if not action.secondNatureFinished then state.contextInterrupted = true end
            end
        end
        return
    end
    if state.active and Controller.waitCooperativeWindow(player,state,now) then return end
    if careHandoff then state.careHandoff, state.careWait, state.careReleaseSince = nil, nil, nil end
    if state.contextInterrupted then
        state.contextInterrupted = nil
        local interrupted = false
        for _, action in ipairs(state.pending or {}) do if not action.secondNatureFinished then interrupted = true end end
        if interrupted then
            Controller.closeStudy(player,state,now,"context-menu")
            Supplies.finishLoan(player, state.supplyLoan)
            for _, loan in ipairs(state.loans) do if not loan.held then loan.defer = nil end end
            PainCare.detach(player, state, now)
            state.pending = nil
            closePractice(state)
            state.lifestyleCourse, state.lifestylePickup, state.lifestyleScan, state.practiceCare, state.mindfulnessWatch = nil, nil, nil, nil, nil
            resetSupply(state)
        end
    end
    if state.excursion and state.excursion.stage == "bed" and state.pending then
        -- The bed itself is the goal. Asleep is handled above; anything else
        -- means it did not work, and the way back is an ordinary return.
        state.pending = nil
        state.excursion.stage = "resume-home"
        Recovery.bedFailed(player,state,now)
    elseif state.excursion and state.pending and state.phase == "travelling" then
        local trip = state.excursion
        local failedPath = false
        for _, action in ipairs(state.pending) do
            if action.secondNatureStopped then
                local nativeFailure = routeAction(action) and RouteOutcome.failed(action)
                if trip.homeFailedWalk ~= action then
                    Controller.traceWalkStop(player,trip,action,nativeFailure)
                end
                if not isClient() and getGameSpeed() > 2 and not nativeFailure
                        and not player:pressedMovement(false) and not player:pressedCancelAction() then
                    -- Fast-forward invalidates a native walk. Nothing was cancelled.
                    state.pending, trip.homeCancelled, trip.stage = nil, nil, "resume-home"
                    if trip.egressPlan then state.excursion = nil end
                    return
                end
                if action.secondNatureLeg and trip.stage == "homebound" and not player:pressedMovement(false)
                        and not player:pressedCancelAction() then
                    -- A walk to a door to shut did not finish: leave the doors, go home by the plain walk.
                    failedPath, trip.legFailed = true, true
                elseif (trip.stage == "homebound" and trip.homeFailedWalk == action)
                        or (trip.stage ~= "homebound" and (nativeFailure or action.secondNatureVetoed) and not player:pressedMovement(false)
                            and not player:pressedCancelAction()) then
                    failedPath = true
                else
                    Controller.giveUp(player, trip.stage == "homebound" and homeCancel
                        or "The supply walk was cancelled. Stopped without forcing a return.")
                    return
                end
            end
        end
        state.pending = nil
        if trip.egressPlan then
            Controller.settleScoutEgress(player,state,trip,failedPath)
        elseif trip.stage == "homebound" then
            -- A door leg first, even when it ended on the resting spot (the door's inside tile): the door is shut before the
            -- outing is over.
            if trip.doorLeg and not failedPath then
                Controller.doorArrived(player,state,trip,now)
            elseif atOrigin(player:getSquare(), trip.origin) then
                arrivedHome(player,state,trip,now,"original-training-tile-reached")
            elseif failedPath and (trip.homeRetrySince or trip.legFailed) then
                trip.stage = "resume-home"
                -- Wait below after loan settlement, even if stock has already
                -- drained the failed walk from both queues in the same frame.
            else
                Controller.giveUp(player, "Could not return to the original training spot. Clear the route and start again.")
                return
            end
        else
            if Controller.outboundStep(player,state,trip,now,failedPath) then return end
            local here, target = player:getSquare(), trip.target.square
            local arrived = here and here:getZ() == target:getZ()
                and math.abs(here:getX()-target:getX()) <= 1 and math.abs(here:getY()-target:getY()) <= 1
                and Find.reach(player, target, {from = here})
            if trip.careTarget then
                arrived = LifestyleCare.accessible(player,trip.careTarget)
            elseif trip.waterObject then
                -- Object paths may arrive at another part of a multi-tile fixture.
                -- The inspection below still requires this exact adjacent, usable source.
                arrived = not failedPath or WaterSources.choose(player, state.rejected, trip.waterObject) ~= nil
            elseif trip.target.part then
                arrived = vehicleTargetAvailable(player, trip.target) and Storage.vehicleAccessible(player, trip.target.part)
            end
            if arrived and Options.searchNearby() then
                trip.stage, trip.inspectUntil = "inspect", now + 3000
                Recovery.notePath(state,trip.target,false)
                Controller.scoutTrace(player,state,trip,"inspect","within-reach-after-walk")
            else
                Controller.scoutTrace(player,state,trip,"outbound-failed",failedPath and "native-path-failed"
                    or not Options.searchNearby() and "scouting-disabled" or "not-within-native-reach")
                trip.stage = "care"
                Controller.forgetScoutStop(state,trip.target)
                Controller.rejectScoutPath(state,trip,now,failedPath and "native-path-failed" or "not-within-native-reach")
                if trip.careTarget then LifestyleCare.reject(state,trip.careTarget,now) end
                state.travelScan = nil
                if failedPath then state.careNotice = "No route to this supply. Skipping it and returning to the training spot." end
                -- Already out here: a known alternative is closer from here
                -- than from home. Bounded like any other errand.
                if trip.outing and not trip.target.unknown and Options.searchNearby() then
                    trip.stage,trip.openedWindow = "errands",true
                    trip.outing.turns = trip.outing.turns+1
                end
            end
        end
    end
    trip = state.excursion
    if trip and trip.stage == "inspect" and trip.careTarget then
        local target=trip.careTarget
        if Options.searchNearby() and LifestyleCare.accessible(player,target) then
            if not stand(player,state,"Standing up for a care break.") then return end
            if queueLifestyle(player,state,target,now) then trip.stage="care"; return end
        end
        LifestyleCare.reject(state,target,now)
        Controller.forgetScoutStop(state,target)
        trip.stage="care"
    elseif trip and trip.stage == "inspect" and trip.target.explore then
        if Controller.exploreSettle(player,state,trip,now) then return end
    elseif trip and trip.stage == "inspect" then
        local exact=trip.exactStorage
        local inspectReason
        if not Options.searchNearby() then inspectReason="scouting-disabled"
        elseif exact and not Controller.scoutedStorageAllowed(player,exact) then inspectReason="storage-no-longer-accessible"
        elseif trip.target.part and not (vehicleTargetAvailable(player,trip.target) and Storage.vehicleAccessible(player, trip.target.part)) then
            inspectReason="vehicle-storage-no-longer-accessible"
        end
        if not inspectReason then
            Supplies.refreshNearby(player)
            if trip.refill and Recovery.refill(player,state,now,trip.waterObject) then
                trip.stage = "care"
                Nearby.invalidate(player)
                return
            end
            if trip.waterObject and Needs.worldDrinkDeferred(state.rejected,trip.waterObject,now) then
                -- The original route may have been to refill. A drink
                -- waiting its turn is not proof that this inspected source failed.
                Controller.scoutTrace(player,state,trip,"inspect-deferred","stopped-drink-retry-delay")
                state.travelScan,trip.stage=nil,"care"
                return
            end
            if supply(player, state, trip.kind, trip.onlyWorldWater, trip.waterObject, exact and exact.container) then
                Controller.scoutTrace(player,state,trip,"care-queued","usable-supply-selected")
                trip.stage = "care"
                Nearby.invalidate(player)
                return
            end
            if not (exact and trip.target.remembered) and now < trip.inspectUntil then
                setPhase(state, "scouting", trip.waterObject and "Checking the selected water source is still usable."
                    or "Waiting for this container's contents; unknown is not empty.")
                return
            end
        end
        -- A container that looked empty is decided by its verdict (a recheck is scheduled in
        -- Hints), so it is not also rejected until the navigation changes.
        local decided=trip.target.unknown and not inspectReason and Controller.noteLookedEmpty(player,state,trip,now)
        Controller.forgetScoutStop(state,trip.target)
        local reject=not decided and (not exact or not trip.target.remembered or trip.target.storageScoped)
        local retry=decided and "looked-empty-verdict" or reject and Controller.rejectScoutInspection(state,trip,now) or "forget-remembered-source"
        Controller.scoutTrace(player,state,trip,"inspect-ended",(inspectReason or (trip.target.unknown
            and "no-usable-stock-confirmed-before-timeout" or "selected-supply-unusable"))
            .." retry="..retry)
        state.travelScan = nil
        state.careNotice = trip.waterObject and "The selected water source was not usable."
            or "This container did not confirm a usable supply."
        trip.stage = "care"
        if trip.target.unknown and not inspectReason then
            trip.stage,trip.openedWindow="errands",true
            trip.outing.turns=trip.outing.turns+1
        end
        Nearby.invalidate(player)
    end
    local endedTraining = state.pending and trainingPhase(state.phase)
    -- Standing is preparation, not a completed practice or care turn.
    -- At this point the normal foreign-action and native drain checks have
    -- passed; advance can recheck care and Lifestyle's gate immediately.
    local endedRecovery = (state.recovery or state.backgroundPractice) and state.pending and state.phase ~= "standing"
        and not state.excursion and not state.collectingItem and not state.preparation
    if state.pending and finishPending(player, state, now) then return end
    if Controller.restoreMask(player,state,now) then return end
    if Controller.restoreBags(player,state,now) then return end
    if state.active and endedRecovery and not state.pending then
        state.cooperativePending={}
        if Controller.waitCooperativeWindow(player,state,now) then return end
    end
    if endedTraining and state.active and not state.backgroundPractice and not atSkillGoal(player, state) then
        state.cycleUntil = now + Controller.cooperativeWindowMs
    end
    -- Out in the open with a zombie only in view, the way home goes on at once (the way back in is not optional work);
    -- any other trip waits until it is safe. Before the shelter hold: a trip still on its way in is finished first.
    if state.parkedTrip and not state.excursion and Controller.mayUnpark(player,state,now) then
        Recovery.unparkTrip(player,state)
    end
    if state.active and state.shelter and not state.excursion and not state.pending and returnBorrowed(player, state) then return end
    if state.active and state.shelter and not state.excursion and Controller.shelter(player,state,now) then return end
    -- The way back in from outside is never held for a zombie in view (it is not optional work): on from one batch of
    -- it to the next, not parked in the yard.
    local comingIn=state.excursion and state.excursion.outdoor and (state.excursion.stage=="resume-home" or state.excursion.stage=="homebound")
    if state.active and state.guard and not state.pending and not comingIn
            and not (state.guard.window and state.excursion and not state.excursion.outdoor) then
        if state.mode=="treat" then Controller.advanceTreat(player,state,now) else Recovery.guarded(player,state,now) end
        return
    end

    local careFirst = state.active and state.lowHealth and not state.excursion
        and (Needs.due(player,"water") or Needs.due(player,"food"))
    -- Stopped, or loaded: what was changed goes back first (rounds leave the magazine before they go back to the shelf).
    local tick = Controller.planTick(player, state, now, careFirst)
    if tick == true then return end
    -- Waiting holds what the plan owes, not the other returns: a care loan still goes back meanwhile.
    if not careFirst and returnBorrowed(player, state) then return end
    if tick then return end
    if state.active and Controller.continueErrands(player,state,now) then return end
    if state.active and Controller.roamHome(player,state,now) then return end
    if state.active and returnToOrigin(player, state, now) then return end
    if state.active and Controller.closeLeftOpen(player,state,now) then return end
    if state.pausedReload and Controller.handBackReload(player,state,now) then return end
    if not state.active then
        if state.endPhase then setPhase(state, state.endPhase, state.endMessage, state.endCause, state.endNativeReason) end
        return
    end
    advance(player, state)
    if state.pausedReload then Controller.handBackReload(player,state,now,true) end
    if careFirst and state.active and not state.pending then returnBorrowed(player, state) end
end

-- Whether this survivor could start a mode now, and why not. Reads only, so a
-- menu or window can ask before offering it.
-- The activities a start would run as a plan (Autopilot with chosen activities), or nil: an
-- entry that declares methods, or the remembered "plan" with its list.
local function plannedIds(mode, tier, player)
    if mode == "plan" then return Runner.parse(tier) end
    -- A preset (Body and mind) is a plan its entry names, by what this survivor has.
    local preset = Registry.preset(mode, player)
    if preset then return Runner.parse(preset) end
    if Registry.isPlanned(mode) then return {mode} end
end
Controller.plannedIds = plannedIds

local function admission(player, mode, tier, asking)
    if not player or not player:isLocalPlayer() then return false, "Choose a local survivor." end
    local ids = plannedIds(mode, tier, player)
    if ids then
        -- An entry already at its top level does not hold the rest back; a plan of only such entries is refused.
        local capped, usable
        for _, id in ipairs(ids) do
            local ok, why, kind = Runner.admit(player, id, not asking)
            if kind == "capped" then capped = capped or why
            elseif not ok then return false, why
            else usable = true end
        end
        if not usable then return false, capped end
        if player:isDead() then return false, "Stopped because the survivor died." end
        if player:isAsleep() then return false, "Wait until the survivor wakes up." end
        return true
    end
    if not Registry.isMode(mode) then return false, Registry.get(mode) and "This activity cannot be started yet." or "Unknown training mode." end
    -- Cooking is Autopilot with its cooking practice asked for: it needs what Autopilot needs, and cooking on.
    if mode=="cooking" then
        if not Options.cookMeals() then return false, "Turn on Autopilot: cook raw food on a stove in Settings first." end
        local skill=Progress.perk(player, Perks and Perks.Cooking)
        if skill and skill.capped then return false, "Cooking is already level 10." end
        mode="recovery"
    end
    local ready, message = available(player, mode)
    if not ready then return false, message end
    local tierKind=Registry.tierKind(mode)
    if tierKind then
        if not Tiers.providerCompatible() then return false,"Numeric tier goals are not verified for this Lifestyle version." end
        local med,yoga=levels(player)
        local rank=tierKind=="meditation" and med or yoga
        if type(tier)~="number" or tier<1 or Tiers.clamp(tierKind,tier,rank)~=tier then
            return false, "That tier is not unlocked for this survivor."
        end
        local current=Tiers.current(player,tierKind)
        if current==nil then return false,"The Lifestyle tier is unavailable or could not be read." end
        if current>=tier then return false,(Tiers.label(tierKind,tier) or "That tier").." is already active." end
    end
    local danger
    if mode=="recovery" or mode=="treat" then
        if player:isDead() then danger="Stopped because the survivor died." end
    elseif asking then danger=Controller.lastingDanger(player)
    else danger=unsafeReason(player) end
    if danger then return false, danger end
    if player:isAsleep() then return false, "Wait until the survivor wakes up." end
    return true
end

function Controller.check(player, mode, tier)
    return admission(player, mode, tier, true)
end

-- Lifestyle's own current verdict for each practice, or nothing while it is
-- missing or still initializing this survivor.
function Controller.gates(player)
    if not available(player, "both") then return nil end
    return {meditation=meditationGate(player), yoga=yogaAdmission(player)}
end

local function begin(player, mode, collectNearby, tier, switching, options)
    if not player or not player:isLocalPlayer() then return false, "Choose a local survivor." end
    local planIds, planPolicy, planPin, planGoals = plannedIds(mode, tier, player)
    if not planIds and not Registry.isMode(mode) then return false, Registry.get(mode) and "This activity cannot be started yet." or "Unknown training mode." end
    local old = stateFor(player)
    if not old.active then Controller.endJobTrace(old, "replaced") end
    if old.active and old.trainingStopReason then Controller.stop(player, old.trainingStopReason) end
    if old.active then return false, "Training is already active. Stop before changing the mode." end
    if old.releasePending and not clearOwned(player, old) then return false, "Waiting for the previous action to settle." end
    -- Taking over from a running job: passing input pauses the new one like any
    -- other moment would, instead of leaving the player with neither.
    -- Carrying on after loading asks only about lasting danger: walking about
    -- or an action under way is the job's own to wait out, as when switching.
    local ready, message = admission(player, mode, tier, switching or Controller.resuming)
    if not ready then return false, message end
    -- A plan is Autopilot looking after the survivor with chosen activities in its idle slot.
    local plan = planIds and Runner.new(planIds, planPolicy, {pin = options and options.pin or planPin, goals = planGoals})
    if plan then mode, tier = "recovery", nil end
    -- Cooking runs as Autopilot, so every care step stays ahead of it; the flag asks for the practice.
    local cooking, remembered = mode == "cooking", mode
    if cooking then mode = "recovery" end
    local tierKind=Registry.tierKind(mode)
    local recovery=mode=="recovery" or mode=="treat"
    local medLevel, yogaLevel = levels(player)
    local state = {player = player, body = Body.of(player), active = true, startedAt = Clock.wallMs(), mode = mode, collectNearby = collectNearby == true, phase = "starting",
        message = "Checking supplies and training requirements.", rejected = {}, careNeeds = {}, failures = 0}
    if player:getSquare() then require("SecondNature/Autopilot/ActionYield").rememberPosition(state, player) end
    -- Work that roams does so around where the plan starts (or the origin the player chose).
    if plan and player:getSquare() then Roam.begin(player, plan, rememberOrigin(player, player:getSquare()), Controller.resuming) end
    -- A one-off First aid job leaves a remembered Autopilot to resume.
    -- First aid leaves a remembered Autopilot to resume, nothing else: a
    -- training it replaced is not running any more.
    if Controller.keepJob then -- (Autopilot standing in: the job left running stays the one to carry on with)
    elseif plan then Recovery.rememberJob(player,"plan",Runner.spec(plan))
    elseif mode~="treat" then Recovery.rememberJob(player,remembered,tier)
    elseif Recovery.rememberedJob(player)~="recovery" then Recovery.rememberJob(player,nil) end
    -- A job the player starts settles what was waiting to carry on after loading.
    if not Controller.resuming and Controller.settleResume then Controller.settleResume(player) end
    -- A job the player just chose starts at once: the opening left for other
    -- actions is for the gaps between them, not for this first choice.
    if mode=="treat" then
        state.recovery=true
        state.message="Seeing to the wounds you asked about."
    elseif recovery then
        state.recovery=true
        state.cooperativePending={}
        state.message="Watching for recovery needs and leaving room for other actions."
    elseif tierKind then
        state.tierGoal={kind=tierKind,target=tier}
        state.message="Checking the requirements for "..(Tiers.label(tierKind,tier) or "the selected Lifestyle tier").."."
    else
        state.cycle=newCycle(player)
        if atSkillGoal(player,state) then
            state.backgroundPractice=true
            state.cycle.policy="alternate"
            state.message="Practicing at max rank when idle. Other actions take priority."
        end
    end
    if state.tierGoal or plan or (not state.recovery
            and ((mode ~= "yoga" and medLevel < 10) or (mode ~= "meditation" and yogaLevel < 10))) then
        state.session = {startedAt=Clock.wallMs(), progress=Progress.snapshot(player)}
    end
    state.plan = plan
    state.cooking = cooking or nil
    state.loanActivities, state.restoreNotes, state.waitingLoans = old.loanActivities, old.restoreNotes, old.waitingLoans
    state.resumedReceipts, state.planReturned, state.restoreDone, state.planStays = old.resumedReceipts, old.planReturned, old.restoreDone, old.planStays
    state.loans, state.returnNotice = old.loans or {}, old.returnNotice
    state.maskRestore, state.maskNotice = old.maskRestore, old.maskNotice
    state.pausedReload = old.pausedReload
    state.bagPark = old.bagPark
    -- A restore the new job interrupts starts counting afresh when it resumes.
    if state.bagPark then state.bagPark.restoring = nil end
    state.hints = old.hints or {}
    state.decisionLog,state.scoutTraceSerial=old.decisionLog,old.scoutTraceSerial
    Decisions.transition(state,"starting")
    states[player] = state
    state.startProgress=Progress.snapshot(player)
    local med,yogaRank=levels(player)
    state.shelter,state.leftOpenAt=nil,nil -- a new job is not held in a room by the last one's follower
    state.jobTrace = log:begin("job", nil, player)
    log:headline("job.start", {"mode", mode, "tier", tier, "collect", collectNearby==true, "scout", Options.searchNearby(), "radius", Options.searchRadius(), "outdoor", Outdoors.settings().trips, "quietly", Outdoors.settings().quietly, "vehicles", Outdoors.settings().vehicles, "buildings", Outdoors.settings().buildings, "area", Outdoors.settings().area, "practiceCare", not Options.practiceCare or Options.practiceCare(), "policy", currentCyclePolicy(player), "strictTier", Options.strictRecoveryTier and Options.strictRecoveryTier() or false, "meditation", med, "yoga", yogaRank, "background", state.backgroundPractice==true, "loans", #state.loans, "training", Describe.square(player:getSquare()), "me", Describe.player(player)}, player)
    if #queueFor(player) > 0 or Actions.nativeBusy(Body.of(player)) then yieldToPlayer(player, state) end
    return true, state.message
end

-- Change jobs without a separate Stop. The previous job is only given up once
-- the new one is admissible; its own action may still need a moment to drain.
local switchTimeout = 10000
function Controller.launch(player, mode, collectNearby, tier, options)
    if not player then return false, "Choose a local survivor." end
    local state=stateFor(player)
    if not state.active then return Controller.start(player,mode,collectNearby,tier,options) end
    local ids,policy,_,goals=plannedIds(mode,tier,player)
    local running=state.plan and Runner.spec(state.plan,true)
    if ids and running==Runner.spec(Runner.new(ids,policy,{goals=goals}),true) then
        -- Idle training the player asks for by name becomes their plan, and is remembered as one.
        if state.plan.explicit==false then
            state.plan.explicit=true
            if options and options.pin then state.plan.pin=options.pin end
            state.session=state.session or {startedAt=Clock.wallMs(),progress=Progress.snapshot(player)}
            Recovery.rememberJob(player,"plan",Runner.spec(state.plan))
            return true,"Training with that."
        end
        -- Already on it: "Train with this" only changes which gun or magazine.
        if options and options.pin then
            state.plan.pin=options.pin
            Recovery.rememberJob(player,"plan",Runner.spec(state.plan))
            return true,"Training with that."
        end
        return false, "That is already running."
    end
    if mode=="cooking" and state.cooking then return false, "That is already running." end
    if not ids and state.mode==mode and not tier and not (mode=="recovery" and (state.plan or state.cooking)) then return false, "That is already running." end
    local ready,reason=admission(player,mode,tier,true)
    if not ready then
        log:headline("job.refused", {"mode", mode, "tier", tier, "reason", reason, "running", state.mode}, player)
        return false,reason
    end
    state.session=nil -- one continuous sitting, not a completed session card
    -- The job to carry on with is the one being switched to, even if the
    -- connection drops before it has started.
    if ids then Recovery.rememberJob(player,"plan",Runner.spec(Runner.new(ids,policy,{pin=options and options.pin,goals=goals})))
    else Recovery.rememberJob(player,mode,tier) end
    Controller.stop(player,"Switching to "..modeTitle(mode)..".","switch")
    state.switchTo={mode=mode,collect=collectNearby,tier=tier,options=options,expires=Clock.wallMs()+switchTimeout}
    local started,message=Controller.continueSwitch(player,state)
    return started~=false,message
end

-- nil while waiting, true once running, false when it could not start.
function Controller.continueSwitch(player,state)
    local want=state.switchTo
    if not want then return end
    local started,message=begin(player,want.mode,want.collect,want.tier,true,want.options)
    if started then return true,message end
    if Clock.wallMs()<want.expires then return nil,"Finishing the current action before switching." end
    state.switchTo=nil
    Recovery.remember(player,false)
    log:headline("job.refused", {"mode", want.mode, "tier", want.tier, "reason", message, "during", "switch"}, player)
    setPhase(state,"stopped",message)
    return false,message
end

function Controller.start(player, mode, collectNearby, tier, options)
    stateFor(player).switchTo=nil
    local started,message=begin(player,mode,collectNearby,tier,nil,options)
    if not started then log:headline("job.refused", {"mode", mode, "tier", tier, "reason", message}, player) end
    return started,message
end

-- Every entry of the plan reached its goal and everything is back: the card, then Autopilot carries on.
function Controller.planDone(player,state)
    state.endPhase, state.endMessage = "complete", "Selected skills reached their targets."
    showSessionEnd(player,state)
    state.endPhase, state.endMessage = nil, nil
    state.plan, state.session = nil, nil
    Recovery.remember(player,true)
    setPhase(state,"recovering","Selected skills reached their targets. Autopilot stays on.")
end

-- The Cooking job has nothing left to cook: Autopilot carries on, as after a plan.
function Controller.cookingDone(player,state)
    local why=state.cookingEnd
    state.cooking,state.cookingEnd=nil,nil
    Recovery.remember(player,true)
    -- A notice, not a phase: Autopilot may have started a book or other care this very update.
    Alerts.notice(player,"Cooking is done",why.." Autopilot stays on.")
end

-- The one-off First aid job: only the wounds asked for (and any that bleeds),
-- nothing else of Autopilot's. It ends once they are seen to and borrowed
-- things are on their way back, when Auto All takes charge, or after a
-- minute of waiting on danger.
function Controller.advanceTreat(player,state,now)
    state.treatHeld=nil
    if Recovery.otherAutomation(player) then Controller.stop(player,"First aid stopped: Auto All is looking after the survivor.","coexist"); return end
    if Recovery.firstAid(player,state,now) then state.treatQuiet,state.treatGuard=nil,nil; return end
    if state.guard and state.aidFocus then
        state.treatGuard=state.treatGuard or now
        if now<state.treatGuard or now-state.treatGuard>=60000 then
            Controller.stop(player,"First aid stopped: "..(state.guard.reason or "danger is near")..".","guard")
            return
        end
    else state.treatGuard=nil end
    -- The last borrowed things go back after it stops, as after any job; a
    -- walk back that cannot be made is not waited for long.
    local owed=Controller.owesAidReturn(state)
    if state.aidFocus or state.aidLoans then state.treatQuiet=nil
    elseif not owed or (state.treatQuiet and now>=state.treatQuiet and now-state.treatQuiet>=10000) then
        local done=state.aidFinished
        Controller.stop(player,done and done.message or "Wounds seen to.","treated")
        return
    else state.treatQuiet=state.treatQuiet or now end
    setPhase(state,"recovering",state.aidNotice or "Seeing to the wounds you asked about.")
end

-- One wound (part) or every wound (nil), at the player's word: the running
-- job takes it into its own first aid; otherwise a First aid job starts and
-- stops once that care is done.
-- choice: {change=true, prefer=item}: a fresh dressing on that part, and which.
function Controller.treat(player, part, choice)
    if not player then return false, "Choose a local survivor." end
    local state=stateFor(player)
    -- A second request adds to the first: nothing asked for is dropped.
    local focus=state.active and state.aidFocus or {parts={},choices={}}
    if not part then focus.parts=nil elseif focus.parts then focus.parts[part]=true end
    if part and choice and choice.change then focus.choices[part]={change=true,prefer=choice.prefer} end
    if state.active then
        if state.aidHeld then if part then state.aidHeld[part]=nil else state.aidHeld=nil end end
        state.aidFocus,state.aidNext,state.aidFinished=focus,nil,nil
        log:event("firstaid.asked", {"part", part and Recovery.partName(part) or "all", "running", state.mode}, player)
        return true,"First aid is next."
    end
    local started,message=Controller.start(player,"treat",Recovery.collectNearby(player))
    if started then
        states[player].aidFocus=focus
        log:event("firstaid.asked", {"part", part and Recovery.partName(part) or "all", "running", "treat"}, player)
    end
    return started,message
end

-- The controller's per-survivor state, for tests that need to read or seed it.
function Controller.stateFor(player) return stateFor(player) end

function Controller.status(player)
    if not player then return {active = false, phase = "idle", message = "No local survivor.", meditation = 0, yoga = 0} end
    local state = stateFor(player)
    local meditation, yoga = levels(player)
    local cycle=state.cycle
    local cycleStatus=cycle and {policy=cycle.policy,due=cycle.owed,nextKind=cycle.nextKind,reason=cycle.reason,bridge=cycle.bridge,
        preferred=cycle.preferred,lastCompleted=cycle.lastCompleted,gates=cycle.gates,skills=cycle.skills} or nil
    local decisionCode,decisionLabel,decisionDetail=Decisions.current(state)
    local goal=state.active and (state.tierGoal or state.turnTier or state.recoveryTier
        or (state.practiceCare and not state.practiceCare.strictTier and state.practiceCare.tierMinimum))
    local tierGoal=goal and {kind=goal.kind,target=goal.target,current=Tiers.current(player,goal.kind)} or nil
    local tierNotice=state.active and state.tierNoticeUntil and Clock.wallMs()<state.tierNoticeUntil and state.tierNotice or nil
    return {active = state.active, phase = state.phase, message = state.careWait or state.message,
        decisionCode=decisionCode, decisionLabel=decisionLabel, decisionDetail=decisionDetail, decisionRevision=Decisions.revision(state),
        careWaiting = state.careWait ~= nil, meditation = meditation, yoga = yoga, cycle=cycleStatus,tierGoal=tierGoal,tierNotice=tierNotice,
        progress = Progress.snapshot(player), mode = state.mode, backgroundPractice=state.backgroundPractice, collectNearby = state.collectNearby,
        endurance = state.recovery and Endurance.read(player) or nil,
        elapsed = state.active and state.startedAt and Clock.wallMs()-state.startedAt or nil, startProgress=state.startProgress,
        switching = state.switchTo ~= nil, cooking = state.active and state.cooking or nil, plan = state.active and Runner.status(player, state) or nil,
        away = state.active and state.recovery and Recovery.away(player,Clock.wallMs()) or false, guard = state.active and state.guard or nil,
        alerts = state.active and state.recovery and Recovery.alerts(player) or nil, aidNotice = state.active and state.aidNotice or nil, aidFocus = state.active and state.aidFocus or nil, kitchen = state.active and Recovery.kitchen(player, state) or nil, boxedIn = state.active and state.boxedIn or nil,
        restoreWaiting = state.restoreWaiting, returnNotice = state.maskNotice or state.bagNotice or state.returnNotice or state.fluidNotice, careNotice = (state.practiceCareNoticeUntil and Clock.wallMs()<state.practiceCareNoticeUntil and state.practiceCareNotice) or tierNotice or state.careNotice or state.lifestyleNotice, painNotice = state.painNotice, pendingReturns = #state.loans}
end

-- "I am going AFK": full care from now, not after the waiting time.
function Controller.setAway(player,away)
    local state=states[player]
    if not state or not state.active or not state.recovery then return false end
    Recovery.setAway(player,state,away==true)
    return true
end

-- How long supplies last and what would go wrong first. Reads only.
function Controller.outlook(player)
    local state=states[player]
    if not state or not state.active or not state.recovery then return nil end
    return Recovery.outlook(player,state,Clock.wallMs())
end

-- What is still borrowed, where it belongs, and what is stopping its return.
function Controller.loans(player)
    local result,state={},states[player]
    for _,loan in ipairs(state and state.loans or {}) do
        local item=loan.original
        local name=item and Name.of(item)
        if loan.fungible then name=tostring(loan.count).." "..tostring(Name.ofType(loan.fullType)) end
        result[#result+1]={name=name or "item",
            from=loan.floor and "the ground" or loan.origin and loan.origin.getType and loan.origin:getType() or "its container"}
    end
    return result
end

function Controller.recentDecisions(player)
    return Decisions.snapshot(states[player])
end

function Controller.prepare(player, collectNearby, showNearby, force)
    if not player then return {message = "No local survivor."} end
    local state = states[player]
    local area
    if showNearby then
        local trip = state and state.excursion
        local origin = trip and resolveOrigin(trip.origin) or player:getSquare()
        if force then Supplies.refreshNearby(player) end
        -- What the survivor would actually fetch under the settings and the outdoor rules, not the raw scan.
        area = Nearby.fetchable(player, Nearby.scan(player, origin, Options.searchRadius(), force), state and state.travelRejected)
    end
    local walking = Options.searchNearby()
    local report = Supplies.report(player, showNearby == true or collectNearby == true,
        collectNearby == true or walking, area, walking)
    report.walkingEnabled = walking
    return report
end

-- The job left running when the survivor was last played (Autopilot, training,
-- practice or a tier) goes on after loading. After an automatic rejoin with no
-- job left running, Autopilot takes over: nobody is at the keyboard.
local resumed={}
local handBacks={}
local resumeAfterMs=5000

-- Whether this load came from an automatic rejoin; read once.
local function takeRejoin()
    local ok, Rejoin = pcall(require, "SecondNature/Autopilot/Rejoin")
    if not ok or type(Rejoin) ~= "table" or not Rejoin.takeAutomaticJoin then return false end
    local read, rejoined = pcall(Rejoin.takeAutomaticJoin)
    return read and rejoined == true
end

-- mode, tier, why: what to start after this load, or nil.
local function resumeChoice(player)
    local rejoined = takeRejoin()
    local mode, tier = Recovery.rememberedJob(player)
    if mode and Options.resumeRecovery() then return mode, tier, "resume" end
    if not mode and rejoined and Options.rejoinAutopilot() then return "recovery", nil, "rejoin" end
end

-- The player started or stopped a job themselves: nothing is carried on after
-- loading any more, and an automatic rejoin's word is used up.
function Controller.settleResume(player)
    handBacks[player]=nil
    if resumed[player]==true then return end
    resumed[player]=true
    takeRejoin()
end

function Controller.resumeAfterLoad(player, waiting)
    local now=Clock.wallMs()
    local at=resumed[player]
    if at==true then return end
    if not at then resumed[player]={at=now,tries=0}; return end
    if waiting then return end
    if now>=at.at and now-at.at<resumeAfterMs*2^at.tries then return end
    if player:isAsleep() then at.at=now; return end
    if player:isDead() then resumed[player]=true; return end
    -- Chosen once: the rejoin's word is used up when read.
    if not at.chosen then at.mode, at.tier, at.why = resumeChoice(player); at.chosen=true end
    if not at.mode then resumed[player]=true; return end
    Controller.resuming, Controller.keepJob = true, at.keep
    local ok,started,message=pcall(Controller.start,player,at.mode,Recovery.collectNearby(player),at.tier)
    Controller.resuming, Controller.keepJob = nil, nil
    if not ok then started,message=false,tostring(started) end
    log:headline("job.resumed", {"mode", at.mode, "tier", at.tier, "why", at.why, "started", started, "message", message, "try", at.tries+1, "from", at.from}, player)
    if started then
        resumed[player]=true
        if at.from then
            -- Autopilot keeps the survivor going and hands back to the job as
            -- soon as it can start (Controller.handBack).
            handBacks[player]={mode=at.from,tier=at.fromTier,next=now+Controller.handBackMs}
            Alerts.notice(player,"Autopilot took over","Could not carry on with "..modeTitle(at.from)
                ..(at.fromReason and (" yet: "..tostring(at.fromReason):gsub("%.%s*$","")) or " yet")
                ..". Back to "..modeTitle(at.from).." as soon as it can start.")
        end
        return
    end
    -- Lifestyle may still be loading, or the survivor is busy, so a job is tried
    -- a few times. One that still will not start hands over to Autopilot (when
    -- Autopilot after a rejoin is on), which keeps the survivor going and gives
    -- the job back once it can start; the job stays the one to carry on with.
    -- Autopilot itself, and a job with no fallback, are tried for ten minutes in all.
    local fallback=at.mode~="recovery" and not at.from and Options.rejoinAutopilot()
    local limit=fallback and Controller.resumeFallbackTries or 6
    if at.tries<limit then at.at, at.tries = now, at.tries+1; return end
    if fallback then
        at.from, at.fromTier, at.fromReason = at.mode, at.tier, message
        -- A job this version no longer knows is not carried on again.
        if not Registry.isMode(at.from) and at.from~="plan" then Recovery.rememberJob(player,nil); at.from=nil end
        -- At once, not after another wait; Autopilot does not become the job to carry on with.
        at.mode, at.tier, at.why, at.at, at.tries, at.keep = "recovery", nil, "fallback", now-resumeAfterMs, 0, at.from~=nil
        return
    end
    resumed[player]=true
    if at.why=="resume" and at.mode~="recovery" then Recovery.rememberJob(player,nil) end
end
-- A job that will not start hands over to Autopilot after its third try,
-- about half a minute in (the tries come 5, 10 and 20 seconds apart); then
-- every 15 seconds Autopilot checks whether the job can start yet.
Controller.resumeFallbackTries=2
Controller.handBackMs=15000

-- Autopilot standing in for a job that could not start after loading: once
-- the job can start, it takes over again. The player starting or stopping
-- anything themselves ends the wait.
function Controller.handBack(player,state,now)
    local back=handBacks[player]
    if not back then return end
    if not state or not state.active or state.mode~="recovery" then handBacks[player]=nil; return end
    if now<back.next then return end
    back.next=now+Controller.handBackMs
    if not admission(player,back.mode,back.tier,true) then return end
    handBacks[player]=nil
    Controller.resuming=true
    local ok,started,message=pcall(Controller.launch,player,back.mode,Recovery.collectNearby(player),back.tier)
    Controller.resuming=nil
    log:headline("job.handback", {"mode", back.mode, "tier", back.tier, "started", ok and started, "message", ok and message or tostring(started)}, player)
end

local bagsLoaded, receiptsLoaded = {}, {}

-- The Controller's events, subscribed when the module installs (never at load), each under its own id.
function Controller.install()
    local Follow = require "SecondNature/Autopilot/Follow"

    local function onPlayerUpdate(player)
        -- What was kept in the client file comes back first, before anything reads it (Core/Data/State). On a server the account
        -- name can arrive after the player: until the file is in, the mod data (the server's copy) is what is read, and what is
        -- owed is looked at again the moment the file comes.
        local owedCheck = false
        if receiptsLoaded[player] ~= true and player:isLocalPlayer() then
            local ready = Recovery.restore(player)
            -- Reconciling a stale care loan writes the whole receipt. Let the client file win first.
            owedCheck = ready or (receiptsLoaded[player] == nil and not Receipt.owed(player, Receipt.CARE))
            receiptsLoaded[player] = ready and true or receiptsLoaded[player] or Clock.wallMs()
        end
        -- A server's world key can take longer to settle than the resume delay. Do not
        -- consume the one-shot rejoin or act on an older bag receipt in the meantime.
        local waiting = receiptsLoaded[player] ~= true and require("SecondNature/Autopilot/Keys").waiting(player)
        if not waiting and not bagsLoaded[player] and player:isLocalPlayer() then
            bagsLoaded[player] = true
            local receipt = not (states[player] and states[player].bagPark) and BagPark.load(player)
            if receipt then stateFor(player).bagPark = receipt end
        end
        -- What an activity changed before a load is owed first, before any job resumes.
        if owedCheck and (Receipt.owed(player) or Receipt.owed(player, Receipt.CARE)) then Runner.resume(player, stateFor(player)) end
        local state = states[player]
        if resumed[player]~=true and (not state or not state.active) and player:isLocalPlayer() then Controller.resumeAfterLoad(player, waiting) end
        -- (Read again: carrying on may have just made the state.)
        if handBacks[player] then Controller.handBack(player,states[player],Clock.wallMs()) end
        local current = states[player]
        Follow.update(player, current and (current.active or current.switchTo or current.releasePending))
        if not state or (not state.active and #state.loans == 0 and not state.releasePending and not state.maskRestore
                and not state.bagPark and not state.switchTo and not state.pausedReload and not Controller.planOwes(player, state)) then return end
        if state.errorUntil and state.active and state.recovery and Clock.wallMs()<state.errorUntil then return end
        local ok, message, trace = pcall(Controller.update, player)
        if not ok then
            log:error("error", {"where", "Controller.update", "message", message, "trace", trace, "me", Describe.player(player)}, player)
            local now=Clock.wallMs()
            if not state.recovery or state.mode=="treat" or player:isDead() then
                Controller.stop(player,"Second Nature stopped after an error. Use Copy report in the Log tab, or see console.txt.","error")
                return
            end
            -- A survivor left in our hands is not dropped over a bug. Wait longer
            -- each time, say so, and try again.
            local errors=state.errors
            if not errors or now-errors.at>900000 then errors={count=0}; state.errors=errors end
            errors.count,errors.at=errors.count+1,now
            state.errorUntil=now+math.min(60000,1000*2^math.min(errors.count-1,6))
            -- Said in red even though Autopilot carries on after it.
            Decisions.note(state, "error-logged", "Autopilot waits a while and tries again. Copy report in the Log tab has the details.")
            pcall(Controller.giveUp,player,"An internal error was logged.","error")
            pcall(Recovery.errorAlert,player,now,errors.count)
        end
    end

    local function releasePausedReloads()
        Follow.clear()
        for player,state in pairs(states) do
            if state.pausedReload then require("SecondNature/Autopilot/Coexist").finishReload(player,state,false) end
        end
    end

    local Hooks = require "SecondNature/Core/Runtime/Hooks"
    Hooks.on("autopilot","OnTickEvenPaused",function()
        -- A native inspection panel can open and pause single-player before
        -- the next player update. Observe UI only; never queue while paused.
        if getGameSpeed() ~= 0 then return end
        local now=Clock.wallMs()
        for player,state in pairs(states) do
            if state.active and player:isLocalPlayer() then
                sampleInspection(player,state,queueFor(player),now)
                Presence.paused(Body.of(player))
                if state.excursion and state.excursion.stallWatch then state.excursion.stallWatch.at=nil end
                if state.lifestyleCourse and state.lifestyleCourse.stallWatch then state.lifestyleCourse.stallWatch.at=nil end
                local strict=state.recoveryTier
                if strict then strict.sampleAt,strict.launchAt=nil,nil end
            end
        end
    end,"controller.paused",{rest=false})
    Hooks.lifecycle("autopilot", "follow", Follow.clear)
    Hooks.on("autopilot","OnPlayerUpdate",onPlayerUpdate,"controller.update",{rest=false})
    Hooks.on("autopilot","OnPlayerDeath",function(player)
        Follow.stop(player)
        -- What was borrowed or changed cannot be put back for the dead.
        Receipt.forget(player)
        if states[player] then
            states[player].hints=nil
            states[player].maskRestore=nil
            BagPark.forget(player, states[player].bagPark)
            states[player].bagPark=nil
            Controller.stop(player, "Stopped because the survivor died.", "died")
        end
    end,"controller.death")
    Hooks.on("autopilot","OnDisconnect",releasePausedReloads,"controller.disconnect")
    Hooks.on("autopilot","OnMainMenuEnter",releasePausedReloads,"controller.menu")
    Hooks.on("autopilot","OnGameStart",function()
        releasePausedReloads()
        states, resumed, bagsLoaded, receiptsLoaded = {}, {}, {}, {}
    end,"controller.start")
end

-- An action a running action made (the insert set) becomes this session's own, as if it had been queued with the batch.
local function adopt(player, state, action)
    if not state.active or not state.pending then return false end
    ownAction(player, state, action)
    return true
end

Controller.ownBatch = ownBatch
Runner.bind({ownBatch=ownBatch, loanFor=loanFor, supply=supply, beginExcursion=beginExcursion, planDone=Controller.planDone, adopt=adopt,
    readBook=Controller.readBook, entryGate=Controller.entryGate, trainEntry=Controller.trainEntry, idleHeld=Controller.idleHeld,
    permitIdle=function(player,state,now) return Recovery.permit(player,state,"idle",now) end})

Recovery.bind({policy=recoveryPolicy, stat=stat, levels=levels, queueFor=queueFor, setPhase=setPhase, ownBatch=ownBatch, supply=supply, loanFor=loanFor,
    care=care, lifestyleCare=lifestyleCare, lifestyleReady=lifestyleReady, painAvailable=painAvailable, earlySupply=earlyRecoverySupply,
    practiceCare=practiceCare, meditationGate=meditationGate, yogaAdmission=yogaAdmission, waitForSleep=waitForSleep,
    restNaturally=restNaturally, sampleIdle=sampleRecoveryIdle, rememberOrigin=rememberOrigin, endurance=Endurance.read,
    resumeTier=Controller.resumeRecoveryTier, lookInside=Controller.lookInside, fetchWater=Controller.fetchWater,
    prepareTier=Controller.prepareTier,
    idleHeld=Controller.idleHeld, bagsHold=Controller.bagsHold,
    painReady=function(player,state,now) return wantsPainCare(player,state,now) end,
    prepareWalk=prepareScoutWalk,
    plan=function(player,state,now) return Runner.advance(player,state,now) end,
    planNotice=function(player,state) return Runner.stateNotice(player,state) end,
    planGuard=function(player,state,now) return Runner.reseat(player,state,now) end,
    -- Borrow a tool for the kitchen: it goes back where it came from once lent=false.
    lend=function(player,state,item,lent)
        local loan=loanFor(player,state,item)
        if loan then loan.defer=lent~=false or nil end
        return loan
    end,
    available=function(player,state,kind)
        local before=state.travelPeek
        state.travelPeek=true
        local found,waiting=comfortSupplyAvailable(player,state,kind,true)
        state.travelPeek=before
        return found,waiting
    end,
    pause=function(player,state,reason,cause) Controller.pauseRecovery(player,state,reason,cause) end,
    hide=function(player,state,origin) return Controller.hide(player,state,origin) end})

return Controller
