-- The plan: what the registry's activities do when Autopilot has nothing more pressing. It
-- chooses the entry and the method that earns most, fetches what is missing through the same
-- trips and loans everything else uses, writes down how things were before changing them,
-- queues the work as owned actions, and judges it by what the world shows: progress and XP, not
-- timers. Whatever it changed is put back on every stop (Runner.restore), after a load too.
--
-- Nothing here owns the queue, the trips or the loans: the Controller does, through the parts
-- it binds (Runner.bind). The activities say what is wanted and how, in Activities/<Name>.lua.
local Registry = require "SecondNature/Autopilot/Registry"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Wants = require "SecondNature/Core/Items/Wants"
local Supplies = require "SecondNature/Autopilot/Supplies"
local Options = require "SecondNature/Autopilot/Options"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Body = require "SecondNature/Core/Body/Body"
local Control = require "SecondNature/Core/Body/Control"
local Alerts = require "SecondNature/Autopilot/Alerts"
local Books = require "SecondNature/Autopilot/Books"
local Shelter = require "SecondNature/Autopilot/Shelter"
local TrainingCycle = require "SecondNature/Autopilot/TrainingCycle"
local Chain = require "SecondNature/Autopilot/Chain"
local Roam = require "SecondNature/Autopilot/Roam"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Name = require "SecondNature/Core/Items/Name"

local Runner = {}
local P -- the Controller's parts, bound once it has loaded

function Runner.bind(parts) P = parts; Books.bind(parts) end

-- A method set aside stays aside this long; a step that failed three times in a row is set aside.
local blockMs, strikeLimit, retryFetchMs = 600000, 3, 15000
local minMeasureMs = 60000

local now = require("SecondNature/Core/Runtime/Clock").wallMs

-- Units in a row without XP that chance alone would produce less than once in a thousand:
-- the XP watch's threshold. A method that always pays is set aside after one miss.
function Runner.watchLimit(chance)
    if chance >= 1 then return 1 end
    if chance <= 0 then return math.huge end
    return math.floor(math.log(0.001) / math.log(1 - chance)) + 1
end

-- A step is stalled after max(15 s, 4 x the time a progress change usually takes) without one:
-- a 100-round drum changes every round, so it never stalls; a false stall is what stops large
-- magazines in other mods.
function Runner.stallBudgetFor(gapMs) return math.max(15000, 4 * (gapMs or 0)) end

-- Method code is the activity's, not ours: an error in it is an unavailable method, not a stopped Autopilot.
local function guarded(player, name, fn, ...)
    local ok, a, b, c = pcall(fn, ...)
    if ok then return a, b, c end
    log:error("error", {"where", "Runner." .. name, "message", tostring(a), "trace", ""}, player)
    return nil, "an error was logged"
end

-- ------------------------------------------------------------------ plans

-- "reloading=7,meditation|alternate": entries (with a goal level when it is not 10) then policy. Entries that
-- cannot run in a plan are dropped.
local policies = {alternate = true, lowest = true, closest = true, sequential = true}

function Runner.parse(spec)
    if type(spec) ~= "string" or spec == "" then return nil end
    local list, policy, pin = spec:match("^([^|]*)|?([^|]*)|?(.*)$")
    local ids, goals, seen = {}, {}, {}
    for item in (list or ""):gmatch("[^,]+") do
        local id, goal = item:match("^([^=]+)=?(%d*)$")
        if id and Registry.isPlannable(id) and not seen[id] then
            seen[id] = true -- an activity is in a plan once
            ids[#ids + 1] = id
            goal = tonumber(goal)
            if goal and goal >= 1 and goal <= 10 then goals[id] = goal end
        end
    end
    if #ids == 0 then return nil end
    -- What it chose to train with is kept by type: an item id is not promised to last a load.
    local kind, rest = (pin or ""):match("^(%a+)=(.+)$")
    local fullType, id = (rest or ""):match("^(.-):(%d+)$")
    fullType = fullType or rest
    local chosen = kind and fullType and ((kind == "gun" and {gunType = fullType, gunId = tonumber(id)})
        or (kind == "magazine" and {magazineType = fullType, magazineId = tonumber(id)})) or nil
    return ids, policies[policy] and policy or "alternate", chosen, goals
end

function Runner.new(ids, policy, options)
    options = options or {}
    local plan = {entries = {}, policy = policy or "alternate", rates = {}, blocked = {}, strikes = {}, zero = {},
        explicit = options.explicit ~= false, pin = options.pin or {}, stage = "run", notes = {}}
    for _, id in ipairs(ids) do plan.entries[#plan.entries + 1] = {id = id, goal = options.goals and options.goals[id] or 10, status = "ready"} end
    -- Crafting skills that use what the plan's crafts made ride in its gaps (Chain.riders, found as things are made); not in its spec.
    plan.riders = {}
    return plan
end

-- What is remembered across a load: "plan:reloading|alternate".
function Runner.spec(plan, bare)
    local ids = {}
    for _, entry in ipairs(plan.entries) do ids[#ids + 1] = entry.id .. (entry.goal ~= 10 and ("=" .. entry.goal) or "") end
    local pin = not bare and plan.pin or {}
    local chosen = pin.gunType and ("|gun=" .. pin.gunType .. (pin.gunId and (":" .. pin.gunId) or ""))
        or pin.magazineType and ("|magazine=" .. pin.magazineType .. (pin.magazineId and (":" .. pin.magazineId) or "")) or ""
    return table.concat(ids, ",") .. "|" .. (plan.policy or "alternate") .. chosen
end

function Runner.ids(plan)
    local ids = {}
    for _, entry in ipairs(plan and plan.entries or {}) do ids[#ids + 1] = entry.id end
    return ids
end

-- The native practice an entry runs: Nimble has none of its own, Yoga trains it.
local function nativeOf(def) return def.via or def.id end

-- Whether the survivor is moving or aimed because the plan's own walk (Sprinting, Aim-walk) is making it so:
-- the Controller does not take that for the player walking off or aiming.
function Runner.ownWalk(state)
    local work = state and state.plan and state.plan.current
    local id = work and work.id
    -- Putting back what such an entry changed walks too (a part goes back on the far side of the car).
    if not id and state and Registry.isRestorePhase(state.phase) then id = state.phase:sub(1, -9) end
    local def = id and Registry.get(id)
    return def ~= nil and def.walks == true
end

-- Whether it could be started now and why not: the skill has to exist and have levels left.
function Runner.admit(player, id, fresh)
    local def = Registry.get(id)
    if not def or not Registry.isPlannable(id) then return false, "This activity cannot be started yet." end
    if def.work then
        local ok, reason = P.entryGate(player, nativeOf(def), false)
        if not ok then return false, reason end
    else
        local perk = def.skills and Perks and Perks[def.skills[1]]
        if def.skills and not perk and not def.progress then return false, "This skill is not in this version of the game." end
        if def.admit then
            local ok, reason = guarded(player, "admit", def.admit, player, fresh)
            if ok == false then return false, reason end
        end
    end
    local level = Runner.levelOf(player, def)
    if level and level >= 10 and not def.idleAtMax then
        return false, Registry.skillName(id) .. " is already at level 10.", "capped"
    end
    return true
end

local function perkOf(def) return def.skills and Perks and Perks[def.skills[1]] or nil end

-- The skill's level, from the game's perk or the entry's own reader (Yoga is a hidden skill).
function Runner.levelOf(player, def)
    local perk = perkOf(def)
    if perk then return player:getPerkLevel(perk) end
    local progress = Registry.progress(player, def)
    return progress and progress.level or nil
end

local function xpOf(player, perk) return perk and player:getXp():getXP(perk) or 0 end

local function multiplier(player, perk)
    local value = Num.of(Safe.read(function() return player:getXp():getMultiplier(perk) end), 1)
    return value > 1 and value or 1
end

local function context(player, state, plan, def, at)
    local perk = perkOf(def)
    local panic = 0
    pcall(function() panic = player:getMoodles():getMoodleLevel(MoodleType.PANIC) end)
    return {player = player, state = state, plan = plan, entry = def, now = at, perk = perk,
        level = Runner.levelOf(player, def) or 0, panic = panic, cache = {},
        -- An action made inside a running action (the insert set) is made the plan's own, so Stop reaches it.
        adopt = function(action) return P.adopt(player, state, action) end,
        -- A chain of actions that makes its next link inside the game's queue asks first: Auto All's own job may have
        -- taken the survivor in the meantime, and this plan then queues nothing beside it.
        mayContinue = function() return not Control.external(Body.of(player)) end}
end

-- ------------------------------------------------------------------ choosing

local function rankOf(plan, def, method, ctx, setup)
    local seed = method.rate and guarded(ctx.player, "rate", method.rate, ctx, setup) or {xp = 1, ms = 1000}
    local factor = ctx.perk and multiplier(ctx.player, ctx.perk) or 1
    -- A measured rate is the XP the game really awarded, which has its points-in-the-skill boost in it (x0.25 with none);
    -- the seed gets the same factor, or a method with a measured rate ranks 4 times below one with none.
    local boost = ctx.perk and Books.seedFactor(ctx.player, ctx.perk) or 1
    local rate = seed.xp * factor * boost / math.max(1, seed.ms)
    local measured = plan.rates[def.id .. ":" .. method.id .. ":" .. ctx.level]
    if measured and measured.ms >= minMeasureMs then return measured.xp / measured.ms, true end
    return rate, false
end

-- The method that earns most among those that can run now: its setup, or nil with the reason
-- and, when something could be fetched that would let one run, its want id.
local function chooseMethod(ctx, plan, def)
    local best, bestRank, why
    local at = ctx.now
    for _, method in ipairs(def.methods or {}) do
        local levels = method.levels
        local blocked = plan.blocked[def.id .. ":" .. method.id]
        if levels and (ctx.level < levels[1] or ctx.level > levels[2]) then
            why = why or (method.label .. " does not suit this level")
        elseif blocked and at < blocked.untilMs then
            why = why or blocked.reason
        else
            local setup, reason = guarded(ctx.player, "choose", method.choose, ctx)
            if setup then
                local safe, unsafe = true, nil
                if method.safe then safe, unsafe = guarded(ctx.player, "safe", method.safe, ctx, setup) end
                if safe == false then why = why or unsafe
                else
                    local rank, measured = rankOf(plan, def, method, ctx, setup)
                    -- A tie goes to the method that touches no ammunition.
                    local better = not best or rank > bestRank * 1.01 or (rank >= bestRank * 0.99 and method.ammo == false and best.method.ammo ~= false)
                    if better then best, bestRank = {method = method, setup = setup, rate = rank, measured = measured}, rank end
                end
            else
                why = why or reason
            end
        end
    end
    if best then return best end
    return nil, why
end

local function setStatus(entry, status, reason)
    if entry.status ~= status or entry.reason ~= reason then
        entry.status, entry.reason = status, reason
    end
end

local function note(player, plan, text)
    if not text then return end
    for _, existing in ipairs(plan.notes) do if existing == text then return end end
    plan.notes[#plan.notes + 1] = text
    log:event("plan.note", {"text", text}, player)
end

-- ------------------------------------------------------------------ fetching

-- The loans of every activity that has any, with the records not yet turned into loans (their shelf is not in
-- the world): all of it, every time, so nothing written earlier is lost by what is written later.
local function saveLoans(player, state)
    state.loanActivities = state.loanActivities or {}
    for _, held in ipairs(state.waitingLoans or {}) do state.loanActivities[held.record.activity or "reloading"] = true end
    for activity in pairs(state.loanActivities) do Receipt.syncLoans(player, activity, state.loans, state.waitingLoans) end
end
Runner.saveLoans = saveLoans

-- Queues the moves that bring entries (carried bags, a shelf in reach) into the main inventory,
-- each with a loan that goes back where it came from. Entries are what Supplies.chooseWant
-- returns: {item, items, count, container, owned, want}.
function Runner.collect(player, state, entries, message, activity)
    local fetch = {loans = {}, items = {}, before = {}}
    for _, entry in ipairs(entries) do
        local want = Wants.get(entry.want)
        local loan
        -- A magazine is stock whichever way it was asked for (the game makes a new one when it is ejected).
        local single = entry.item
        local magazine = single and type(single.getMaxAmmo) == "function" and Num.of(single:getMaxAmmo(), 0) > 0
            and not instanceof(single, "HandWeapon")
        if want and (want.bulk or want.stock or magazine) then
            -- Rounds an earlier loan of the type still holds are not the survivor's own.
            local held = 0
            for _, existing in ipairs(state.loans) do
                if existing.fungible and existing.fullType == entry.items[1]:getFullType() then held = held + (existing.count or 0) end
            end
            loan = Supplies.loanStock(player, entry.items, entry.container, held)
            loan.fetching = loan.ids
        else
            loan = P.loanFor(player, state, entry.item)
            if loan and entry.item:getContainer() == player:getInventory() then loan = nil end
        end
        if loan then
            loan.want, loan.plan, loan.activity, loan.held, loan.defer = entry.want, true, activity or "plan", true, true
            state.loanActivities = state.loanActivities or {}
            state.loanActivities[loan.activity] = true
            if loan.fungible then state.loans[#state.loans + 1] = loan end
            fetch.loans[#fetch.loans + 1] = {loan = loan, entry = entry}
        end
        for _, item in ipairs(entry.items) do fetch.items[#fetch.items + 1] = item end
        fetch.before[entry.want] = 0
    end
    state.wantFetch = fetch
    -- Written down before anything moves: a save in the middle returns only what came on top of the survivor's own.
    saveLoans(player, state)
    local queued = P.ownBatch(player, state, "collecting", message or "Collecting what the plan needs.", function()
        Supplies.transferMany(player, fetch.items)
    end)
    if not queued then
        state.wantFetch = nil
        for _, held in ipairs(fetch.loans) do held.loan.held, held.loan.defer = nil, nil end
        for _, item in ipairs(fetch.items) do state.rejected[item:getID()] = now() + 60000 end
        return false
    end
    return true
end

-- The batch is over: loans are trimmed to what actually arrived, and what did not is not asked
-- for again for a while.
function Runner.collected(player, state, at)
    local fetch = state.wantFetch
    state.wantFetch, state.pending = nil, nil
    if not fetch then return false end
    local inventory = player:getInventory()
    local failed = false
    for _, held in ipairs(fetch.loans) do
        local loan, entry = held.loan, held.entry
        if loan.fungible then
            local arrived = 0
            for _, item in ipairs(entry.items) do
                local current = Supplies.inventoryItem(player, item)
                if current and current:getContainer() == inventory then arrived = arrived + 1 end
            end
            loan.count, loan.fetching = arrived, nil
            if arrived == 0 then
                for index = #state.loans, 1, -1 do if state.loans[index] == loan then table.remove(state.loans, index) end end
                for _, item in ipairs(entry.items) do state.rejected[item:getID()] = at + 60000 end
                failed = true
            end
        else
            local current = Supplies.inventoryItem(player, entry.item)
            if not current or current:getContainer() ~= inventory then
                loan.held, loan.defer = nil, nil
                state.rejected[entry.item:getID()] = at + 60000
                failed = true
            end
        end
    end
    saveLoans(player, state)
    -- A move that did not arrive (the main inventory is full) is a failed attempt of the work: three in a row end it.
    if state.plan then state.plan.gatherFails = failed and (state.plan.gatherFails or 0) + 1 or nil end
    log:event("plan.collected", {"loans", #fetch.loans}, player)
    return false
end

-- Collecting a want for the plan: from a bag or shelf in reach now, else a trip to where one is
-- known or may be (the trip, its permission, its back-off and its walk home are the Controller's).
function Runner.supply(player, state, kind, exactContainer, confirmedOnly, localOnly)
    local want = Wants.get(kind)
    if not want then return false end
    local collect = state.collectNearby or Options.searchNearby() or state.excursion ~= nil
    local entry = Supplies.chooseWant(player, kind, collect, state.rejected, exactContainer, state.plan and state.plan.fetchLimit or 100)
    if not entry then
        if exactContainer or localOnly then return false end
        return P.beginExcursion(player, state, kind, false, nil, nil, confirmedOnly) == true
    end
    -- A skill book is read where it lies (at the shelf a trip came to, or beside the survivor) and put back
    -- there, not carried about: the one reader borrows it through its loan.
    if want.base == "book" then
        local info = Supplies.skillBookInfo(player, entry.item)
        if not info then return false end
        info.owned, info.inHand = entry.owned, entry.item:getContainer() == player:getInventory()
        return P.readBook(player, state, now(), info, {source = Books.tripSource(state)}) == true
    end
    local activity = state.plan and state.plan.focus or "reloading"
    return Runner.collect(player, state, {entry}, "Collecting " .. want.label .. ".", activity)
end

-- ------------------------------------------------------------------ the unit of work

local function startWork(player, state, plan, ctx, def, choice, at)
    local method, setup = choice.method, choice.setup
    local receipt = def.capture and def.capture(ctx, setup, Receipt.get(player, def.id))
    if receipt then
        receipt.stage = "work"
        Receipt.save(player, def.id, receipt)
        saveLoans(player, state)
    end
    local step = method.step(ctx, setup)
    local before = step.progress and step.progress() or 0
    -- Work that roams goes on from where each batch leaves the survivor until its round is over (Roam.home).
    Roam.going(plan, def)
    local queued = P.ownBatch(player, state, step.phase, step.message, step.queue)
    plan.current = {id = def.id, activity = def.id, method = method.id, label = setup.label, step = step, startedAt = at,
        xpBefore = xpOf(player, ctx.perk), last = before, changedAt = at, gap = step.unitMs or 1000, stalls = 0, level = ctx.level,
        queued = queued, active = 0, mark = at}
    if step.sample then step.sample(before) end
    if not queued then
        plan.current.refused = true
        return false, step
    end
    log:event("plan.step", {"activity", def.id, "method", method.id, "label", setup.label, "level", ctx.level, "progress", before, "unitMs", step.unitMs}, player)
    return true
end

-- Called every tick while one of our actions is the head of the queue: reads the progress
-- signal and says how long it has stood still, in time that counts (not paused, not while
-- something else holds the queue). The Controller supplies the clock.
function Runner.sample(player, state, head, at)
    local plan = state.plan
    local work = plan and plan.current
    if not work or not work.step then return 0 end
    local value = work.step.progress and work.step.progress() or 0
    -- Time the head of the queue was ours and running (capped per look, so a pause adds nothing).
    if work.mark and at >= work.mark then work.active = work.active + math.min(2000, at - work.mark) end
    work.mark = at
    if value ~= work.last then
        local gap = at - work.changedAt
        -- How long a change usually takes, smoothed, so that the budget follows the survivor's speed.
        if gap > 0 and gap < 120000 then work.gap = work.gap * 0.7 + gap * 0.3 end
        work.last, work.changedAt = value, at
        if work.step.sample then work.step.sample(value) end
        -- Standing still starts over (the Controller's clock for it lives on the work).
        work.stallWatch = nil
    end
    return value
end

function Runner.stallBudget(work) return Runner.stallBudgetFor(work and work.gap) end

-- What the batch did, judged by the world: rounds loaded, XP gained, whether the step's own
-- check held. Feeds the rates and the zero-XP watch. cut: the batch was stopped from outside
-- (a need, danger, the player), which is not a failure of the method.
function Runner.settle(player, state, at, cut, skipped)
    local plan = state.plan
    local work = plan and plan.current
    state.pending = nil
    if not work or not work.step then return false end
    plan.current = nil
    local def = Registry.get(work.id)
    plan.putBack = def and def.restoreAfter and work.id or nil
    local ctx = def and context(player, state, plan, def, at)
    local method
    for _, candidate in ipairs(def and def.methods or {}) do if candidate.id == work.method then method = candidate end end
    local step = work.step
    if step.sample and step.progress then step.sample(step.progress()) end
    local units = step.units and step.units() or 0
    if step.done then guarded(player, "done", step.done, cut) end
    Roam.left(player, plan, def)
    for _, entry in ipairs(plan.entries) do if entry.id == work.id then entry.lookedAt = nil end end
    local gained = xpOf(player, ctx and ctx.perk) - work.xpBefore
    for _, rider in ipairs(plan.riders or {}) do
        if rider.id == work.id and gained > 0 then
            plan.riderGain = plan.riderGain or {}
            plan.riderGain[rider.id] = (plan.riderGain[rider.id] or 0) + gained
        end
    end
    local ranMs = math.max(0, (work.active or 0))
    local key = work.id .. ":" .. work.method .. ":" .. work.level
    local rate = plan.rates[key] or {xp = 0, ms = 0, units = 0}
    rate.xp, rate.ms, rate.units = rate.xp + math.max(0, gained), rate.ms + ranMs, rate.units + units
    -- What a chore got done is told on the card: only units of work that the step's own check accepted.
    local accepted = true
    if step.settled then accepted = step.settled(work) end
    if accepted and not work.refused and not work.stalled and not work.skipped and units > 0 then
        plan.done = plan.done or {}
        plan.done[work.id] = (plan.done[work.id] or 0) + units
    end
    -- A turn is time spent working: care breaks and waits are not part of it.
    if plan.turn and plan.turn.id == work.id then plan.turn.ran = (plan.turn.ran or 0) + ranMs end
    plan.rates[key] = rate
    local blockKey = work.id .. ":" .. work.method
    local ok, reason = true, nil
    if step.settled then ok, reason = step.settled(work) end
    if skipped then work.skipped = true end
    if work.refused or work.stalled or work.skipped then
        ok, reason = false, work.refused and (step.refusal and step.refusal() or "the game would not start it") or work.skipped and "the game skipped part of the work" or "it stopped making progress"
    end
    -- The XP watch: a run of units with no XP that chance alone would give less than once in a thousand.
    if method and method.odds and units > 0 and ctx then
        local chance = method.odds(ctx)
        if gained > 0.0001 then plan.zero[blockKey] = 0
        else
            plan.zero[blockKey] = (plan.zero[blockKey] or 0) + units
            -- On a client the XP comes from the server a moment after the action ends: a few misses before it counts.
            local limit = Runner.watchLimit(chance)
            if isClient() then limit = math.max(limit, 3) end
            if plan.zero[blockKey] >= limit then
                plan.blocked[blockKey] = {untilMs = at + blockMs * 6, reason = (method.noXp or "this gun") .. " never awards " .. (Registry.skillName(work.id) or "skill") .. " XP"}
                note(player, plan, "Set aside " .. (method.label or method.id) .. ": " .. plan.blocked[blockKey].reason .. ".")
                plan.zero[blockKey] = 0
            end
        end
    end
    if cut and not work.stalled and not work.refused and not work.skipped then
        -- Stopped from outside: neither a strike nor a success.
    elseif ok then
        plan.strikes[blockKey] = 0
    else
        plan.strikes[blockKey] = (plan.strikes[blockKey] or 0) + 1
        log:event("plan.strike", {"method", work.method, "count", plan.strikes[blockKey], "reason", reason}, player)
        if plan.strikes[blockKey] >= strikeLimit then
            plan.blocked[blockKey] = {untilMs = at + blockMs, reason = reason or "it did not work three times in a row"}
            note(player, plan, "Set aside " .. (method and method.label or work.method) .. ": " .. plan.blocked[blockKey].reason .. ".")
            plan.strikes[blockKey] = 0
        end
    end
    log:event("plan.settled", {"method", work.method, "units", units, "xp", gained, "ms", ranMs, "ok", ok, "cut", cut, "reason", reason}, player)
    return false
end

-- ------------------------------------------------------------------ restoring

local restoreLimit = {rack = 5, park = 6, unpark = 6}
-- Steps that only put counts right (rounds in a magazine or a gun, set aside and carried back). When one cannot be
-- done, the rest of the restore (the magazine seated, the hands, the hotbar) still is, and the card says what differs.
local countWork = {park = true, unpark = true, ["load-mag"] = true, ["unload-mag"] = true, ["load-gun"] = true, short = true}

-- Everything an activity changed goes back, one owned and verified step at a time, until its
-- restore has nothing left to do; then loans may return. True while it is acting or waiting.
-- keep: an activity about to work, whose own receipt and loans stay as they are.
-- only: put back that activity's changes and nothing else.
function Runner.restore(player, state, at, keep, only)
    -- Another automation holds the survivor (Auto All's trainer between two batches): put things back after it.
    -- That is waiting, not having nothing to do: the caller holds everything else meanwhile.
    local receipts = Receipt.read(player).receipts
    if Control.external(Body.of(player)) then
        local owed = not Tables.isEmpty(receipts)
        for _, loan in ipairs(state.loans) do if loan.plan and loan.held then owed = true end end
        state.restoreWaiting = owed and "Auto All's own job has the survivor: what was changed goes back when it lets go." or nil
        return owed, owed or nil
    end
    local ids = {}
    for id in pairs(receipts) do if id ~= keep and (not only or id == only) then ids[#ids + 1] = id end end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local def, record = Registry.get(id), receipts[id]
        local ctx = def and context(player, state, state.plan, def, at)
        local step
        if def and def.restore then step = def.restore(ctx, record, {done = record.done, skipCounts = record.skipCounts}) end
        local tries = state.restoreTries or {}
        state.restoreTries = tries
        if not step then
            state.restoreWaitSince, state.restoreWaiting = nil, nil
            Runner.finishRestore(player, state, id, def, record, ctx)
            return false
        end
        -- Out of reach of what was set down: wait for it, with the receipt kept, up to ten minutes.
        if step.wait then
            state.restoreWaitSince = state.restoreWaitSince or at
            state.restoreWaiting = (step.message or "waiting") .. " (it waits up to ten minutes; the receipt is kept)."
            if at - state.restoreWaitSince > 600000 then
                state.restoreWaitSince, state.restoreWaiting = nil, nil
                Runner.giveUpRestore(player, state, id, def, record, ctx, step.message)
                return false
            end
            return true, true
        end
        state.restoreWaitSince, state.restoreWaiting = nil, nil
        -- Every step is counted for the whole restore, not only while it repeats: one that comes back after another
        -- (a magazine seated, ejected, seated) is the same loop. The whole restore is capped as well.
        local tryKey = tostring(step.kind) .. "|" .. tostring(step.key)
        state.restoreLast = step.key
        state.restoreSteps = (state.restoreSteps or 0) + 1
        if state.restoreSteps > 150 then
            Runner.giveUpRestore(player, state, id, def, record, ctx, "it kept going without finishing")
            return false
        end
        local limit = step.limit or restoreLimit[step.kind] or strikeLimit
        if step.blocked or not step.queue or (tries[tryKey] or 0) >= limit then
            local why = step.blocked or ("the step to " .. tostring(step.message or step.kind) .. " did not work")
            if countWork[step.kind] and not record.skipCounts then
                record.skipCounts = true
                state.restoreLast = nil
                state.restoreNotes = state.restoreNotes or {}
                state.restoreNotes[#state.restoreNotes + 1] = "The rounds could not be put back exactly (" .. tostring(why) .. "); the rest was."
                if state.plan then note(player, state.plan, state.restoreNotes[#state.restoreNotes]) end
                Receipt.save(player, id, record)
                return true
            end
            Runner.giveUpRestore(player, state, id, def, record, ctx, why)
            return false
        end
        tries[tryKey] = (tries[tryKey] or 0) + 1
        state.restoreStep = {id = id, step = step}
        local queued = P.ownBatch(player, state, step.phase, step.message, step.queue)
        if step.once and queued then
            record.done = record.done or {}
            record.done[step.key] = true
        end
        -- Written before the batch runs: a step that records what it is about to do (rounds set down) is on disk.
        if queued then Receipt.save(player, id, record) end
        if not queued then
            -- The game refused the action now; the same step is asked for again next time, up to its limit.
            state.restoreStep = nil
        end
        return true
    end
    if only then return false end
    -- Nothing changed that needs putting back: what was only borrowed may go back now.
    for _, loan in ipairs(state.loans) do
        if loan.plan and loan.held and (not keep or loan.activity ~= keep) then loan.held, loan.defer = nil, nil end
    end
    return false
end

function Runner.finishRestore(player, state, id, def, record, ctx)
    local notes = def and def.differences and def.differences(record, def.liveState and def.liveState(ctx, record) or nil) or {}
    state.restoreTries, state.restoreStep, state.restoreSteps = nil, nil, nil
    Receipt.clear(player, id)
    for _, loan in ipairs(state.loans) do
        if loan.activity == id then loan.held, loan.defer = nil, nil end
    end
    local plan = state.plan
    for _, text in ipairs(notes) do
        state.restoreNotes = state.restoreNotes or {}
        state.restoreNotes[#state.restoreNotes + 1] = text
        if plan then note(player, plan, text) end
    end
    log:headline("plan.restored", {"activity", id, "notes", table.concat(notes, " ")}, player)
    state.restoreLast = nil
    -- Said when the loans are back too (Runner.settleNotice): after a Stop the card came first, so the result is its own notice.
    state.restoreDone = {title = def and def.title or "Reloading", notes = notes}
end

-- What came back, in words: the rounds and magazines returned, and what is still borrowed.
function Runner.returnedText(state)
    local parts = {}
    local names = {}
    for fullType in pairs(state.planReturned or {}) do names[#names + 1] = fullType end
    table.sort(names)
    for _, fullType in ipairs(names) do
        local name = Name.ofType(fullType)
        parts[#parts + 1] = state.planReturned[fullType] .. " " .. name
    end
    local text = #parts > 0 and ("Returned: " .. table.concat(parts, ", ") .. ".") or nil
    local stays = {}
    for fullType, n in pairs(state.planStays or {}) do
        local name = Name.ofType(fullType)
        stays[#stays + 1] = n .. " " .. name
    end
    table.sort(stays)
    if #stays > 0 then
        text = (text and (text .. " ") or "") .. "Still with you, not taken back by their source: " .. table.concat(stays, ", ") .. "."
    end
    return text
end

local function pendingLoans(state)
    local count, blocked = 0, 0
    for _, loan in ipairs(state.loans or {}) do
        if loan.plan then
            count = count + 1
            if loan.loggedNotice then blocked = blocked + 1 end
        end
    end
    -- A record whose shelf is not in the world yet is unresolved too: not waited for, but never called done.
    local waiting = 0
    for _, held in ipairs(state.waitingLoans or {}) do
        if held.record.activity ~= Receipt.CARE then waiting = waiting + 1 end
    end
    return count, blocked, waiting
end

-- Once the receipt is cleared and every loan is back (or stays, with its reason), the one honest sentence about it.
function Runner.settleNotice(player, state)
    local done = state.restoreDone
    if not done or state.plan then return end
    local count, blocked, waiting = pendingLoans(state)
    if count > blocked then return end
    state.restoreDone = nil
    local text = {}
    for _, line in ipairs(done.notes) do text[#text + 1] = line end
    local returned = Runner.returnedText(state)
    if returned then text[#text + 1] = returned end
    if blocked > 0 then text[#text + 1] = "Still borrowed: " .. blocked .. " (their shelf is out of reach)." end
    if waiting > 0 then text[#text + 1] = "Still borrowed: " .. waiting .. " could not be found yet; they go back when their shelf is in reach." end
    if #text == 0 then text[1] = "Everything is back as it was." end
    state.planReturned, state.planStays = nil, nil
    pcall(Alerts.notice, player, done.title .. ": put back", table.concat(text, " "))
end

function Runner.giveUpRestore(player, state, id, def, record, ctx, why)
    state.restoreTries, state.restoreStep, state.restoreWaiting, state.restoreSteps = nil, nil, nil, nil
    local text = "Could not put everything back (" .. tostring(why) .. ")."
    state.restoreNotes = state.restoreNotes or {}
    state.restoreNotes[#state.restoreNotes + 1] = text
    if state.plan then note(player, state.plan, text) end
    Receipt.clear(player, id)
    for _, loan in ipairs(state.loans) do
        if loan.activity == id then loan.held, loan.defer = nil, nil end
    end
    log:headline("plan.restore-failed", {"activity", id, "reason", why}, player)
    state.restoreLast = nil
    if not state.plan then pcall(Alerts.notice, player, (def and def.title or "Reloading") .. ": not all put back", text) end
end

-- A batch of restore steps ended: let the activity update its receipt from what the world shows.
function Runner.restored(player, state, at)
    state.pending = nil
    local last = state.restoreStep
    state.restoreStep = nil
    if not last then return false end
    local def = Registry.get(last.id)
    local record = Receipt.get(player, last.id)
    if def and def.settleRestore and record then
        def.settleRestore(context(player, state, state.plan, def, at), record, last.step)
        Receipt.save(player, last.id, record)
    end
    return false
end

-- Whether anything is still owed (a receipt, or loans the plan keeps).
function Runner.owes(player, state)
    if Receipt.owed(player) then return true end
    -- A restore that finished with nothing borrowed still has its notice to say (Runner.settleNotice).
    if state and state.restoreDone then return true end
    for _, loan in ipairs(state and state.loans or {}) do if loan.plan then return true end end
    return false
end

-- In place and quiet: only what makes a gun ready again in a second or two (the original
-- magazine back in), for when a zombie comes into view. True when it queued something.
function Runner.reseat(player, state, at)
    if Control.external(Body.of(player)) then return false end
    local receipts = Receipt.read(player).receipts
    for id, record in pairs(receipts) do
        local def = Registry.get(id)
        if def and def.restore and not def.restoreAfter then
            local step = def.restore(context(player, state, state.plan, def, at), record, {quick = true, done = record.done})
            if step and step.queue and not step.blocked then
                local queued = P.ownBatch(player, state, "reloading-reseat", "Putting the magazine back in the gun.", step.queue)
                log:event("plan.reseat", {"activity", id, "queued", queued}, player)
                return queued
            end
        end
    end
    return false
end

-- Danger has gone past keeping still: what the practice has left out of place, in a sentence for the alert.
function Runner.stateNotice(player, state)
    for id, record in pairs(Receipt.read(player).receipts) do
        local def = Registry.get(id)
        if def and def.differences and def.liveState then
            local ctx = context(player, state, state.plan, def, now())
            local ok, notes = pcall(function() return def.differences(record, def.liveState(ctx, record)) end)
            if ok and notes and #notes > 0 then return "Mid-practice: " .. notes[1] end
        end
    end
end

-- After a load: what the receipts and loans saved are put back into the Controller's lists, so
-- the restore runs before any job resumes. Returns whether anything is owed.
function Runner.resume(player, state)
    if not Receipt.owed(player) and not Receipt.owed(player, Receipt.CARE) then return false end
    local receipts, live, waiting = Receipt.resume(player, Supplies)
    for _, loan in ipairs(live) do
        if loan.plan then loan.held, loan.defer = true, true end
        state.loans[#state.loans + 1] = loan
        state.loanActivities = state.loanActivities or {}
        state.loanActivities[loan.activity or "reloading"] = true
    end
    state.waitingLoans = waiting
    for _, held in ipairs(waiting) do
        state.loanActivities = state.loanActivities or {}
        state.loanActivities[held.record.activity or "reloading"] = true
    end
    state.resumedReceipts = Receipt.owed(player)
    log:event("plan.resume", {"loans", #live, "waiting", #waiting}, player)
    return true
end

-- Records of loans that were not found yet (their shelf was not in the world) are tried again.
function Runner.retryLoans(player, state)
    local waiting = state.waitingLoans
    if not waiting or #waiting == 0 then return end
    local left = {}
    for _, held in ipairs(waiting) do
        local loan, why = Receipt.liveLoan(player, held.record, Supplies)
        -- A carried bag or its contents may arrive after the survivor. Give the inventory
        -- the same three seconds as a replacement item before treating it as absent.
        if why == "missing" and held.record.activity == Receipt.CARE then
            held.untilMs = held.untilMs or now() + 3000
            if now() < held.untilMs then why = "waiting" end
        end
        if loan then
            if loan.plan and Receipt.owed(player, held.record.activity) then loan.held, loan.defer = true, true end
            state.loans[#state.loans + 1] = loan
        elseif why == "missing" then
            if held.record.activity ~= Receipt.CARE then
                state.restoreNotes = state.restoreNotes or {}
                state.restoreNotes[#state.restoreNotes + 1] = "Borrowed items stay with you: their shelf could not be found."
            end
            -- Said once; it is not owed any more, so it is no longer kept.
            state.loansSaved = nil
            state.loanActivities = state.loanActivities or {}
            state.loanActivities[held.record.activity or "reloading"] = true
        else
            left[#left + 1] = held
        end
    end
    state.waitingLoans = left
end

-- Save before a transfer, when a replacement is identified, and when a loan settles.
function Runner.keep(player, state)
    local signature = ""
    for _, loan in ipairs(state.loans) do
        if loan.plan then
            Supplies.pollStock(player, loan)
            local gone = Tables.count(loan.sentGone or {})
            signature = signature .. (loan.count or 0) .. "/" .. #(loan.sent or {}) .. "/" .. gone .. "/" .. #(loan.fetching or {}) .. ";"
        else
            state.loanActivities = state.loanActivities or {}
            state.loanActivities[Receipt.CARE] = true
            signature = signature .. (loan.pain and "p" or "c")
            for _, item in ipairs(loan.items) do signature = signature .. "/" .. tostring(item:getID()) end
            signature = signature .. ";"
        end
    end
    signature = signature .. #(state.waitingLoans or {})
    if signature ~= state.loansSaved then
        state.loansSaved = signature
        for activity in pairs(state.loanActivities or {}) do Receipt.syncLoans(player, activity, state.loans, state.waitingLoans) end
    end
end

-- ------------------------------------------------------------------ the plan slot

-- The turn an entry gets before the plan looks at the others again, and what idle training waits after a plan that found nothing to do.
local defaultTurnMs, idleRestMs = 300000, 600000

local function entryOf(plan, id)
    for _, entry in ipairs(plan.entries) do if entry.id == id then return entry end end
end

-- Whether an entry could do work right now, from what is carried and at hand (nothing is fetched).
local function entryReady(player, state, plan, def, at)
    if def.work then
        local blocked = plan.blocked[def.id .. ":session"]
        if blocked and at < blocked.untilMs then return false, blocked.reason end
        return P.entryGate(player, nativeOf(def), true, Receipt.owed(player))
    end
    local ctx = context(player, state, plan, def, at)
    if def.ready then
        local ok, reason = guarded(player, "ready", def.ready, ctx)
        if not ok then return false, reason end
    end
    local choice, why = chooseMethod(ctx, plan, def)
    return choice ~= nil, why
end

-- Whether idle training could start this entry now: it can be admitted and something is at hand to train with.
function Runner.startable(player, state, id)
    local def = Registry.get(id)
    if not def or not Runner.admit(player, id) then return false end
    return entryReady(player, state, Runner.new({id}), def, now()) == true
end

-- How often a chore is asked how much it has left (it looks through the bags).
local choreLookMs = 1500

-- Marks the entries that reached their goal; false when none is left. A chore has no level to reach: it is done when it
-- has nothing left to do.
local function refreshEntries(player, state, plan, at)
    local left = false
    for _, entry in ipairs(plan.entries) do
        local def = Registry.get(entry.id)
        if def and entry.status ~= "done" then
            if def.kind == "chore" and def.remaining then
                if plan.current or (entry.lookedAt and at >= entry.lookedAt and at - entry.lookedAt < choreLookMs) then
                    left = true
                else
                    entry.lookedAt = at
                    local ok, remaining, why = pcall(def.remaining, context(player, state, plan, def, at))
                    if ok and tonumber(remaining) == 0 then setStatus(entry, "done", type(why) == "string" and why or nil) else left = true end
                end
            else
                local level = Runner.levelOf(player, def)
                if level and level >= entry.goal and not def.idleAtMax then setStatus(entry, "done")
                else left = true end
            end
        end
    end
    return left
end

-- What the chores of a plan did, in words for the card, and why one gave up.
local function results(plan)
    local lines = {}
    for _, entry in ipairs(plan.entries) do
        local def = Registry.get(entry.id)
        local units = plan.done and plan.done[entry.id] or 0
        if def and def.tally and units > 0 then lines[#lines + 1] = def.tally(units) end
        if def and def.kind == "chore" and entry.status == "done" and entry.reason then
            lines[#lines + 1] = (def.title or entry.id) .. ": " .. entry.reason .. "."
        end
    end
    for _, rider in ipairs(plan.riders or {}) do
        local gain = plan.riderGain and plan.riderGain[rider.id]
        if gain and gain > 0 then
            lines[#lines + 1] = "Also trained: " .. (Registry.skillName(rider.id) or rider.id) .. " +" .. math.floor(gain + 0.5)
                .. " XP, from what " .. (Registry.skillName(rider.producer) or rider.producer) .. " made."
        end
    end
    return lines
end

-- Where the plan stands for the window: one line per entry.
function Runner.status(player, state)
    local plan = state.plan
    if not plan then return nil end
    local result = {ids = Runner.ids(plan), entries = {}, notes = plan.notes, stage = plan.stage, pin = plan.pin,
        explicit = plan.explicit ~= false, policy = plan.policy, turn = plan.turn and plan.turn.id}
    for _, entry in ipairs(plan.entries) do
        local def = Registry.get(entry.id)
        result.entries[#result.entries + 1] = {id = entry.id, status = entry.status, reason = entry.reason, goal = entry.goal,
            book = def and def.skills and Books.line(player, def.skills[1]) or nil}
    end
    local current = plan.current
    if current then
        result.current = {id = current.id, method = current.method, label = current.label}
        local key = current.id .. ":" .. current.method .. ":" .. (current.level or 0)
        local rate = plan.rates[key]
        local elapsed = (now() - current.startedAt)
        if rate and rate.ms >= minMeasureMs and rate.xp > 0 then result.current.perMinute = rate.xp / rate.ms * 60000 end
        result.current.elapsed = elapsed
    end
    result.riders = {}
    for _, rider in ipairs(plan.riders or {}) do
        result.riders[#result.riders + 1] = {id = rider.id, producer = rider.producer, status = rider.status, reason = rider.reason}
    end
    result.restoring = state.restoreStep ~= nil
    return result
end

-- Skill books for the plan's perks. Before the entry trains, when reading pays (the benefit test,
-- from the rate training would earn: measured, else the game's own timings with the perk's boost
-- factor); at any wait, when nothing can train, whatever the plan's perks have. True when it started
-- reading or walking to a book.
local function readBooks(player, state, plan, entry, ctx, choice, at)
    -- First aid that was asked for (the player's, or the end of a glass round) comes first: no book is read on an open wound.
    if state.aidFocus then return false end
    local walks = Options.searchNearby()
    local started
    if choice then
        local rate = choice.rate
        started = Books.advance(player, state, at, {source = "plan", plan = ctx.perk and {ctx.perk} or {}, trips = walks,
            worth = function(info) return Books.worth(player, info, rate, entry.goal) end})
    else
        started = Books.advance(player, state, at, {source = "plan", plan = Books.planPerks(state), trips = walks, waiting = true})
    end
    if started then setStatus(entry, "running", choice and "Reading a skill book first" or "Reading a skill book while it waits") end
    return started
end

-- A chore that cannot go on is done, with the reason for the card.
local function endChore(player, plan, entry, def, reason)
    reason = tostring(reason or "nothing it can do"):gsub("%.$", "")
    setStatus(entry, "done", reason)
    note(player, plan, (def.title or entry.id) .. ": " .. reason .. ".")
    plan.fetchMisses = nil
    return false
end

-- One more unit of work for a method entry (Reloading): its readiness, what to fetch, a book first, then a batch.
-- fetchOnly: its turn came while its gate is closed; it may ask for what it lacks, but must not fill the wait
-- with reading, because another entry runs instead.
local function runMethodEntry(player, state, plan, entry, def, at, fetchOnly)
    -- Idle training uses only what is at hand: it never fetches, walks or reads for a wait.
    -- A rider, like idle training, uses only what is at hand: it never fetches, walks or reads.
    local idle = plan.explicit == false or entry.rider == true
    fetchOnly = fetchOnly or idle
    local ctx = context(player, state, plan, def, at)
    ctx.rider = entry.rider == true
    if def.ready then
        local ok, reason = def.ready(ctx)
        if not ok then
            setStatus(entry, "waiting", reason)
            -- Its gate is closed: the wait is the time to read.
            if fetchOnly then return false end
            return readBooks(player, state, plan, entry, ctx, nil, at)
        end
    end
    ctx.lastRequested = entry.lastRequested
    local choice, why = chooseMethod(ctx, plan, def)
    if not choice then
        -- Nothing carried will do: ask for what is missing, from a bag, a shelf, a trip.
        local need, reason = nil, why
        if def.need then
            local wanted, why2, limit = guarded(player, "need", def.need, ctx)
            -- A want says what to fetch; with nothing to fetch, the reason a method refused is the better one.
            if wanted then need, reason, plan.fetchLimit = wanted, why2, limit else reason = why or why2 end
        end
        setStatus(entry, "waiting", reason or why)
        if idle then return false end
        -- A chore with nothing it can do and nothing to fetch for it is over, and says why.
        local chore = def.kind == "chore"
        if chore and not need then return endChore(player, plan, entry, def, reason or why) end
        if need and (not plan.fetchAt or at < plan.fetchAt or at - plan.fetchAt >= retryFetchMs) then
            plan.fetchAt = at
            -- Remember the request per entry, not each poll. An accepted trip is not proof anything arrived.
            entry.lastRequested = Options.searchNearby() and need or nil
            if P.supply(player, state, need) then
                plan.fetchMisses = nil
                setStatus(entry, "running", "Fetching " .. (Wants.get(need) and Wants.get(need).label or need))
                return true
            end
            -- Asked three times, nothing came: the chore is over.
            if chore then
                plan.fetchMisses = (plan.fetchMisses or 0) + 1
                if plan.fetchMisses >= 3 then return endChore(player, plan, entry, def, reason or why) end
            end
            -- The item the player chose, asked for twice and not found: another of its type may stand in for it.
            if need:find("^item:") then
                plan.pinMisses = (plan.pinMisses or 0) + 1
                if plan.pinMisses >= 2 then
                    plan.pin.lost = true
                    note(player, plan, "The item you chose could not be found; training with another of its kind.")
                end
            end
        end
        -- Nothing to train with and nothing to fetch for it: reading fills the wait (a chore only waits).
        if fetchOnly or chore then return false end
        return readBooks(player, state, plan, entry, ctx, nil, at)
    end
    entry.lastRequested = nil
    -- Training can run: first, the volume that would speed it up, if it pays.
    -- (A setup in the middle of something that must not be broken off, the glass loop's round, says noBook.)
    if not idle and def.kind ~= "chore" and not choice.setup.noBook and readBooks(player, state, plan, entry, ctx, choice, at) then return true end
    -- What another entry changed goes back first, so that two receipts never overlap (a gun in hand is not exercised with).
    if def.capture then
        for other in pairs(Receipt.read(player).receipts) do
            if other ~= def.id then
                if Runner.restore(player, state, at, def.id) then
                    setStatus(entry, "running", "Putting back what " .. (Registry.title(other) or other) .. " changed")
                    return true
                end
                break
            end
        end
    end
    local setup = choice.setup
    if (plan.gatherFails or 0) >= strikeLimit then
        plan.gatherFails = nil
        local why = "it could not bring " .. tostring(setup.label) .. " into the main inventory (is it full?)"
        if def.kind == "chore" then return endChore(player, plan, entry, def, why) end
        plan.blocked[def.id .. ":" .. choice.method.id] = {untilMs = at + blockMs, reason = why}
        setStatus(entry, "waiting", why)
        return false
    end
    if setup.gather and #setup.gather > 0 then
        local activity = def.id
        plan.current = nil
        setStatus(entry, "running", "Bringing what it needs into the main inventory")
        if Runner.collect(player, state, setup.gather, "Bringing what the " .. (def.title or "plan") .. " needs into the main inventory.", activity) then
            return true
        end
        setStatus(entry, "waiting", "Could not bring " .. tostring(setup.label) .. " into the main inventory")
        return false
    end
    -- What must happen in a batch of its own before the work (bags set down for room: on a server the client's place action is
    -- stopped once the server has placed the bag, which would reset whatever was queued after it). The work is chosen afresh after.
    if setup.prepare then
        plan.current = nil
        plan.prepared = (plan.prepared or 0) + 1
        if plan.prepared > strikeLimit then
            plan.prepared = nil
            plan.blocked[def.id .. ":" .. choice.method.id] = {untilMs = at + blockMs, reason = "it could not make room for " .. tostring(setup.label)}
            setStatus(entry, "waiting", plan.blocked[def.id .. ":" .. choice.method.id].reason)
            return false
        end
        setStatus(entry, "running", setup.prepare.message)
        if P.ownBatch(player, state, setup.prepare.phase, setup.prepare.message, setup.prepare.queue) then return true end
        setStatus(entry, "waiting", "Could not make room for " .. tostring(setup.label))
        return false
    end
    plan.prepared = nil
    setStatus(entry, "running", setup.label)
    local started, refused = startWork(player, state, plan, ctx, def, choice, at)
    if not started then
        plan.refusals = (plan.refusals or 0) + 1
        local key = def.id .. ":" .. choice.method.id
        plan.strikes[key] = (plan.strikes[key] or 0) + 1
        if plan.strikes[key] >= strikeLimit then
            -- A step may say why it queued nothing (a craft whose output would not fit).
            plan.blocked[key] = {untilMs = at + blockMs, reason = refused and refused.refusal and refused.refusal() or "the game would not start it"}
            plan.strikes[key] = 0
        end
        plan.current = nil
        return false
    end
    return true
end

-- Whether an exercise of the plan waits only for Endurance (the rest Meditation fills, and ends when it is over).
local function recovering(player, plan)
    for _, entry in ipairs(plan.entries) do
        local def = Registry.get(entry.id)
        if def and entry.status ~= "done" and def.recovers and guarded(player, "recovers", def.recovers, player, plan) then return true end
    end
    return false
end

-- One session of a native practice (Meditation, Yoga), run as a care course: every need can break it off.
local function runNativeEntry(player, state, plan, entry, def, at, rest)
    local ok, reason = entryReady(player, state, plan, def, at)
    if not ok then
        setStatus(entry, "waiting", reason)
        return false
    end
    -- What another entry changed goes back first (a gun in hand is not set down for sitting).
    if Receipt.owed(player) and Runner.restore(player, state, at) then return true end
    ok, reason = entryReady(player, state, plan, def, at)
    if not ok then
        setStatus(entry, "waiting", reason)
        return false
    end
    -- What it borrowed goes back to its shelf before the next entry starts.
    local count, blocked = pendingLoans(state)
    if count > blocked then
        plan.loanGate = plan.loanGate or at
        if at - plan.loanGate < 120000 then
            setStatus(entry, "waiting", "Waiting for borrowed items to go back")
            return true
        end
    end
    plan.loanGate = nil
    local started = P.trainEntry(player, state, nativeOf(def), plan.explicit == false)
    if type(started) == "table" then
        -- entry: whose turn it is (Nimble's session is Yoga's); rest: filling a wait, a turn of no entry.
        started.entry, started.rest = def.id, rest or nil
        -- A rest ends when the player is back at the controls or Endurance is back (the Controller reads this).
        if rest then
            started.restOver = function(now) return not P.permitIdle(player, state, now) or not recovering(player, plan) end
        end
        plan.course = started
        plan.current = {id = def.id, method = "session", label = def.title or def.id, startedAt = at,
            level = Runner.levelOf(player, def) or 0}
        setStatus(entry, "running", def.title)
        return true
    elseif started == true then
        setStatus(entry, "running", "Getting ready")
        return true
    end
    -- The game would not start it: three times in a row sets it aside for a while.
    local key = def.id .. ":session"
    plan.refusals = (plan.refusals or 0) + 1
    plan.strikes[key] = (plan.strikes[key] or 0) + 1
    if plan.strikes[key] >= strikeLimit then
        plan.blocked[key] = {untilMs = at + blockMs, reason = "the game would not start it"}
        plan.strikes[key] = 0
    end
    setStatus(entry, "waiting", "The game did not start it")
    return false
end

-- A session that ended (finished, or broken off by a need or the player): read what it was. A finished one,
-- or one that ran its time, spends the entry's turn; one a need cut short leaves it to resume.
local function settleNative(player, state, plan, at)
    local course = plan.course
    if not course or state.practiceCare == course then return end
    plan.course, plan.current = nil, nil
    local completed = course.finished or (not course.cut and at - course.startedAt >= course.maxMs)
    log:event("plan.session", {"entry", course.kind, "finished", course.finished, "cut", course.cut, "completed", completed, "ranMs", at - course.startedAt, "rest", course.rest}, player)
    if completed then
        -- A rest is no entry's turn. A Yoga session is the turn of every entry it trains (Yoga, and Nimble): their debts are
        -- settled, and the cursor moves past the entry whose turn it was and those right after it that the session trained,
        -- so an entry between them (Reloading) still has its turn next.
        if not course.rest then
            local served, cursor = {}, nil
            for index, entry in ipairs(plan.entries) do
                local def = Registry.get(entry.id)
                served[index] = def ~= nil and nativeOf(def) == course.kind
                if served[index] then plan.lastCompleted, plan.owed = TrainingCycle.settle(plan.lastCompleted, plan.owed, entry.id) end
                if entry.id == course.entry then cursor = index end
            end
            if cursor then
                while served[cursor + 1] do cursor = cursor + 1 end
                plan.lastCompleted = plan.entries[cursor].id
            end
        end
        plan.turn = nil
    end
end

-- Dispatches one unit of work to the kind of entry it is.
local function runEntry(player, state, plan, entry, at, fetchOnly)
    local def = Registry.get(entry.id)
    if not def then return false end
    -- The safety ladder holds back work on the move or outdoors while the player is away and keeping still is chosen.
    local held = Shelter.entryHeld(player, def, at)
    if held then setStatus(entry, "waiting", held); return false end
    if def.work then
        -- A native practice has nothing to fetch: waiting is not its turn's business.
        if fetchOnly then return false end
        return runNativeEntry(player, state, plan, entry, def, at)
    end
    return runMethodEntry(player, state, plan, entry, def, at, fetchOnly)
end

-- Which entry takes the next unit of work: the one whose turn is on, else the policy's choice among those
-- that can run now. Returns the chosen id (nil when none can run), the entry the policy preferred, and why.
local function choose(player, state, plan, at, skip)
    local turn = plan.turn
    if turn and not skip[turn.id] then
        local entry = entryOf(plan, turn.id)
        local def = entry and Registry.get(turn.id)
        if entry and def and entry.status ~= "done" then
            -- A native session ends on its own (settleNative); a method entry's turn is its minutes of work.
            if def.work or (turn.ran or 0) < (def.minTurnMs or defaultTurnMs) then return turn.id, turn.id, "retained" end
            plan.lastCompleted, plan.owed = TrainingCycle.settle(plan.lastCompleted, plan.owed, turn.id)
            -- Its turn is over: the window says what it waits for, not that it is still running.
            local ok, why = entryReady(player, state, plan, def, at)
            setStatus(entry, ok and "ready" or "waiting", not ok and why or nil)
        end
        plan.turn = nil
    end
    -- One entry left to train: nothing to choose between, and it keeps asking for what it lacks.
    local only
    for _, entry in ipairs(plan.entries) do
        if entry.status ~= "done" and Registry.get(entry.id) then
            if only then only = false; break end
            only = entry.id
        end
    end
    if only and not skip[only] then return only, only, "only" end
    local entries = {}
    for _, entry in ipairs(plan.entries) do
        local def = Registry.get(entry.id)
        entries[#entries + 1] = {id = entry.id, needed = def ~= nil and entry.status ~= "done",
            progress = def and Registry.progress(player, def), allowCapped = def and def.idleAtMax == true,
            eligible = function() return not skip[entry.id] and def ~= nil and entryReady(player, state, plan, def, at) == true end}
    end
    local picked = TrainingCycle.pick(plan.policy, plan.lastCompleted, plan.owed, entries)
    plan.owed = picked.owed
    return picked.id, picked.preferred, picked.reason
end

-- When the exercise waits for Endurance and nothing else in the plan can run (target, the entry the plan came to, is not
-- ready), Meditation fills the wait: it costs no Endurance, and sitting recovers it five times as fast as standing
-- (IsoPlayer.updateEnduranceWhileSitting). Needs Lifestyle, the setting (on by default), the player away as for other idle
-- work, and Meditation below the plan's own goal for it (10 when the plan has none); otherwise the wait is filled as before
-- (Reloading, a book). It ends when Endurance is back or the player is (restOver).
local function restFill(player, state, plan, target, at)
    if plan.explicit == false or not Options.restMeditation() or not recovering(player, plan) then return false end
    local med, def = Registry.get("meditation"), Registry.get(target)
    if not med or not def or Shelter.entryHeld(player, med, at) or not P.permitIdle(player, state, at) then return false end
    -- Any entry that can run is the wait's work (a retained Yoga turn or the only entry left may be what the plan came to).
    for _, entry in ipairs(plan.entries) do
        local other = Registry.get(entry.id)
        if other and entry.status ~= "done" and entryReady(player, state, plan, other, at) then return false end
    end
    local own = entryOf(plan, "meditation")
    local level = Runner.levelOf(player, med)
    if not level or level >= (own and own.goal or 10) or not entryReady(player, state, plan, med, at) then return false end
    return runNativeEntry(player, state, plan, own or {id = "meditation"}, med, at, true)
end

-- Idle training that has nothing left to do ends quietly and rests; the caller finishes it after the restore.
local function endPlan(player, plan, at, reason)
    if plan.ending then return end
    plan.ending, plan.stage, plan.endingAt = true, "restore", at
    log:event("plan.ending", {"reason", reason}, player)
end

-- The slot Recovery gives the plan, after every care step: a pending restore first, then one
-- more unit of work. True when it acted or is waiting on something it asked for.
function Runner.advance(player, state, at)
    local plan = state.plan
    -- Loaded with something still owed: it goes back before anything new starts.
    if state.resumedReceipts then
        if Runner.restore(player, state, at) then return true end
        -- The borrowed rounds come back too before practice starts: it would train on what is not yet returned.
        local count, blocked = pendingLoans(state)
        state.resumedGate = state.resumedGate or at
        if count > blocked and at - state.resumedGate < 120000 then return true end
        state.resumedReceipts, state.resumedGate = nil, nil
    end
    if not plan then
        -- A plan that is gone leaves what it changed; it goes back all the same.
        if Receipt.owed(player) then return Runner.restore(player, state, at) end
        return false
    end
    Runner.keep(player, state)
    -- (The end of a plan is below: its card waits for what it borrowed to come back.)
    if plan.stage == "restore" and not plan.ending then plan.stage = "run" end
    -- A batch that was cleared from outside (a stall, a care break, danger) has no end of its own: read it now.
    if plan.current and plan.current.step then Runner.settle(player, state, at, not plan.current.stalled) end
    settleNative(player, state, plan, at)
    if plan.course then return true end
    -- An exercise's changes go back after each set (the hands), not only when the plan ends.
    if plan.putBack then
        if Receipt.owed(player, plan.putBack) and Runner.restore(player, state, at, nil, plan.putBack) then return true end
        plan.putBack = nil
    end
    -- Idle training gives way to whatever keeps idle work from starting (someone at the controls, a need).
    if plan.explicit == false and not plan.ending then
        local held = P.idleHeld(player, state, at)
        if held then endPlan(player, plan, at, "idle held: " .. held) end
    end
    if plan.ending or not refreshEntries(player, state, plan, at) then
        if not plan.ending then endPlan(player, plan, at, "targets reached") end
        if Runner.restore(player, state, at) then return true end
        -- The card says what came back, so it waits for the loans to come back (or to be said to stay).
        local count, blocked, waiting = pendingLoans(state)
        -- The time given to the loans starts when the restore is over, not when the plan ended: a wait for rounds set
        -- down is not spent from it.
        plan.loanWaitSince = plan.loanWaitSince or at
        if count > blocked and at - plan.loanWaitSince < 120000 then return true end
        plan.loanWaitSince = nil
        -- Work that roamed ends at its origin: the Controller's walk home comes first (once; a walk that cannot be made is not waited for).
        if Roam.away(player, plan) and not plan.endHome then
            plan.endHome, plan.out = true, nil
            return true
        end
        -- Idle training leaves no card: what it put back is told by Runner.settleNotice once the plan is gone.
        if plan.explicit == false then
            state.plan = nil
            return false
        end
        plan.stage, plan.ending = "run", nil
        state.restoreDone = nil
        local notes = state.restoreNotes or {}
        for _, line in ipairs(results(plan)) do table.insert(notes, #notes + 1, line) end
        local returned = Runner.returnedText(state)
        if returned then notes[#notes + 1] = returned end
        if blocked > 0 then notes[#notes + 1] = "Still borrowed: " .. blocked .. " (their shelf is out of reach)." end
        if waiting > 0 then notes[#notes + 1] = "Still borrowed: " .. waiting .. " could not be found yet; they go back when their shelf is in reach." end
        if count > blocked then
            -- Still owed after the time given: said by name, never as everything being back.
            local names = {}
            for _, loan in ipairs(state.loans or {}) do
                if loan.plan and not loan.loggedNotice then
                    local kind = loan.fullType or (loan.original and loan.original:getFullType())
                    local name = kind and Name.ofType(kind) or "an item"
                    names[#names + 1] = name
                end
            end
            notes[#notes + 1] = "Still to be returned: " .. table.concat(names, ", ") .. "."
        end
        if #notes == 0 then notes[1] = "Everything is back as it was." end
        state.restoreNotes = notes
        state.planReturned, state.planStays = nil, nil
        P.planDone(player, state)
        return true
    end
    local skip = {}
    for _ = 1, #plan.entries + 1 do
        local id, preferred, why = choose(player, state, plan, at, skip)
        if not id and not preferred then break end
        -- The preferred entry's gate is closed and another runs: it still asks for what it lacks, so a gun
        -- on a shelf is fetched while Meditation has its turn.
        if id and preferred and id ~= preferred and not skip[preferred] and plan.explicit ~= false then
            local waiting = entryOf(plan, preferred)
            if runEntry(player, state, plan, waiting, at, true) then return true end
            skip[preferred] = true
        end
        local target = id or preferred
        local entry = entryOf(plan, target)
        if not id and skip[target] then break end
        plan.focus = target
        -- A round out in the roaming area is over when something else runs: that runs at the origin, so the walk home comes first.
        if plan.out and plan.out ~= target and Roam.away(player, plan) then
            plan.out = nil
            return true
        end
        if restFill(player, state, plan, target, at) then return true end
        if runEntry(player, state, plan, entry, at, false) then
            if id and (not plan.turn or plan.turn.id ~= id) then
                plan.turn = {id = id, startedAt = at}
                log:event("plan.turn", {"entry", id, "reason", why, "preferred", preferred, "owed", plan.owed}, player)
            end
            return true
        end
        -- It could not act after all: it keeps no turn, and the next look picks again without it.
        skip[target] = true
        if plan.turn and plan.turn.id == target then plan.turn = nil end
        if not id then break end
    end
    -- Nothing in the plan could run: a round out in the roaming area is over, and the survivor walks home (Roam.home).
    if plan.out then
        plan.out = nil
        if Roam.away(player, plan) then return true end
    end
    -- A rider takes the gap, from what the plan made and what can be spared (at the origin, where the tools are).
    if plan.explicit ~= false and not plan.ending and type(Options.chainedTraining) == "function" and Options.chainedTraining() then
        for _, found in ipairs(Chain.riders(plan)) do
            local known
            for _, rider in ipairs(plan.riders) do if rider.id == found.id then known = true end end
            if not known then
                plan.riders[#plan.riders + 1] = {id = found.id, producer = found.producer or "?", goal = 10, status = "ready", rider = true}
            end
        end
        for _, rider in ipairs(plan.riders or {}) do
            local def = Registry.get(rider.id)
            local level = def and Runner.levelOf(player, def)
            if def and level and level < rider.goal and not Shelter.entryHeld(player, def, at) then
                plan.focus = rider.id
                if runMethodEntry(player, state, plan, rider, def, at, false) then return true end
            end
        end
    end
    -- Nothing could run. Idle training does not wait for something to turn up: it ends and rests.
    if plan.explicit == false then
        state.idleTrainNext = at + idleRestMs
        endPlan(player, plan, at, "nothing ready")
    end
    return false
end

-- Stop or Switch: the plan is over; what it changed goes back (the Controller keeps ticking for it).
function Runner.drop(player, state, why)
    -- A batch with its own hook is read before the plan goes, so what it made is counted (and goes back with the rest).
    local current = state.plan and state.plan.current
    if current and current.step and current.step.done then guarded(player, "settle", Runner.settle, player, state, now(), true) end
    if state.plan then log:headline("plan.drop", {"reason", why, "entries", Runner.spec(state.plan)}, player) end
    state.plan = nil
end

return Runner
