-- Autocook: an oven or microwave set for what is inside, switched on, watched,
-- and switched off once everything is cooked, or just before anything would
-- burn. The game's oven never switches itself off (its timer only rings), and
-- a microwave's timer is a guess; this watches every item instead.
--
-- From its right-click menu, or by itself when the player turns on a stove
-- with food inside (the "guard"), as long as the setting allows. Settings
-- are the game's own knob values, read from its oven and microwave windows,
-- so a mod that changes the knobs is followed.
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Capacity = require "SecondNature/Core/Items/Capacity"
local Find = require "SecondNature/Core/Items/Find"
local Transfer = require "SecondNature/Core/Items/Transfer"
local Danger = require "SecondNature/Core/Safety/Danger"
local Body = require "SecondNature/Core/Body/Body"
local Kitchen = require "SecondNature/Autopilot/Kitchen"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Options = require "SecondNature/Autopilot/Options"
local Safe = require "SecondNature/Core/Lang/Safe"
local Tables = require "SecondNature/Core/Lang/Tables"
local Storage = require "SecondNature/Autopilot/Storage"
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"
local colors = Theme.colors

local Autocook = {}
-- Watched appliances: key -> {stove, kind, player, mode = "auto"|"guard", rates = {}}.
local jobs = {}
-- Every tick while something is watched: at fast-forward a game minute can pass
-- between two looks, and food burns in minutes.
local checkMs, lastCheck = 0, {}
-- How long a job waits for its appliance to come on: a walk to it and the switch.
local startGraceMs = 30000

function Autocook.kindOf(stove)
    if not instanceof(stove, "IsoStove") then return nil end
    local container = stove:getContainer()
    local kind = container and container:getType()
    if kind == "stove" then return "oven" elseif kind == "microwave" then return "microwave" end
end

-- An oven and a microwave can share a square: the kind is part of the key.
local function keyOf(stove)
    return stove:getX() .. "," .. stove:getY() .. "," .. stove:getZ() .. "," .. tostring(Autocook.kindOf(stove))
end

local function worldMinutes() return getGameTime():getWorldAgeHours() * 60 end

-- In multiplayer the switch is a toggle on the server: two players watching one
-- appliance would switch it off and straight back on. The watcher marks it in
-- the appliance's mod data (kept fresh while it watches); others leave it be.
local claimMinutes = 15
local function claimedByOther(player, stove)
    if not isClient() then return false end
    local data = Safe.read(function() return stove:getModData() end, nil)
    local by, at = data and data.secondNatureCookBy, data and data.secondNatureCookAt
    if not by or by == Safe.read(function() return player:getUsername() end, nil) then return false end
    return at ~= nil and worldMinutes() - at < claimMinutes
end
local function claim(player, stove, mine)
    if not isClient() then return end
    pcall(function()
        local data = stove:getModData()
        data.secondNatureCookBy = mine and player:getUsername() or nil
        data.secondNatureCookAt = mine and worldMinutes() or nil
        stove:transmitModData()
    end)
end

-- The game's knob values for this kind, as its own settings window adds them.
local knobCache = {}
function Autocook.knobs(kind)
    if knobCache[kind] then return knobCache[kind].temps, knobCache[kind].timers end
    local class = kind == "oven" and ISOvenUI or ISMicrowaveUI
    local temps, timers = {}, {}
    if class and class.addKnobValues then
        local fake = {tempKnob = {addValue = function(_, _, value) temps[#temps + 1] = value end},
            timerKnob = {addValue = function(_, _, value) timers[#timers + 1] = value end}}
        pcall(class.addKnobValues, fake)
    end
    table.sort(temps); table.sort(timers)
    if #temps > 0 and #timers > 0 then knobCache[kind] = {temps = temps, timers = timers} end
    return temps, timers
end

-- The food inside that still cooks: cookable, not burnt.
function Autocook.foods(stove)
    local list = {}
    local items = Safe.read(function() local box = stove:getContainer(); return box and box:getItems() end, nil)
    for index = 0, items and items:size() - 1 or -1 do
        local item = items:get(index)
        if instanceof(item, "Food") and Safe.read(function() return item:isCookable() end, false) and not Safe.read(function() return item:isBurnt() end, false) then
            list[#list + 1] = item
        end
    end
    return list
end

local function aloneOnSquare(stove)
    local objects, count = stove:getSquare():getObjects(), 0
    for index = 0, objects:size() - 1 do if instanceof(objects:get(index), "IsoStove") then count = count + 1 end end
    return count == 1
end

-- How fast food cooks at a heat, as the game counts it (cooking time grows by
-- heat / 1.5 a minute, and food never gets hotter than 3). An estimate for
-- the menu; while it cooks, each item's own pace is measured.
local function paceAt(temperature)
    local heat = math.min(3, (temperature + 100) / 100)
    return heat > 1.6 and heat / 1.5 or 0
end

-- What Autocook would do: the setting, the timer, when it is ready and when the
-- first thing would burn. Nil and a reason when it cannot.
function Autocook.plan(player, stove)
    local kind = Autocook.kindOf(stove)
    if not kind then return nil, "Not an oven or microwave." end
    local container = stove:getContainer()
    if not Safe.read(function() return container:isPowered() end, false) then return nil, "No power." end
    if not Find.permitted(player, stove:getSquare(), "interact") then return nil, "Not yours to use here." end
    if claimedByOther(player, stove) then return nil, "Someone else's Autocook is watching it." end
    if kind == "microwave" then
        local items = container:getItems()
        for index = 0, items:size() - 1 do
            if Kitchen.metal(items:get(index)) then return nil, "Something metal is inside: it would start a fire." end
        end
    end
    local foods = Autocook.foods(stove)
    if #foods == 0 then return nil, "Nothing inside that cooks." end
    local anyRaw = false
    for _, item in ipairs(foods) do if not item:isCooked() then anyRaw = true end end
    if not anyRaw then return nil, "Everything inside is cooked already." end
    local temps, timers = Autocook.knobs(kind)
    if #temps == 0 then return nil, "The game's settings window could not be read." end
    -- The hottest setting: food heats no further than 3, but the appliance gets there sooner.
    local temperature = temps[#temps]
    local pace = paceAt(temperature)
    if pace <= 0 then return nil, "This appliance does not get hot enough to cook." end
    local need, firstBurn, uncooked, bad = 0, math.huge, 0, false
    for _, item in ipairs(foods) do
        local cooking, cook, burn = item:getCookingTime(), item:getMinutesToCook(), item:getMinutesToBurn()
        if not item:isCooked() then
            need = math.max(need, cook - cooking)
            uncooked = uncooked + 1
        end
        -- Leftovers already cooked come out before they burn: they do not set the timer.
        if burn > cooking and not item:isCooked() then firstBurn = math.min(firstBurn, burn - cooking) end
        bad = bad or Safe.read(function() return item:isBadInMicrowave() end, false)
    end
    local ready, burns = need / pace, firstBurn / pace
    -- The timer is only a safety net: Autocook switches it off itself once
    -- everything is cooked. An oven's timer just rings: the first setting past
    -- ready. A microwave stops at its timer, and warming up takes a few minutes
    -- the estimate cannot see: the longest setting still short of the first burn.
    local timer = 0
    if kind == "microwave" then
        for _, value in ipairs(timers) do if value > 0 and value < burns then timer = value end end
    else
        for _, value in ipairs(timers) do if value >= ready and timer == 0 then timer = value end end
    end
    -- Nothing fits: an oven's longest (it only rings), a microwave's shortest (it stops).
    if timer == 0 then
        if kind == "microwave" then
            for _, value in ipairs(timers) do if value > 0 and timer == 0 then timer = value end end
        else timer = timers[#timers] end
    end
    return {kind = kind, foods = foods, uncooked = uncooked, temperature = temperature, timer = timer, ready = ready, burns = burns,
        allCook = need < firstBurn, badInMicrowave = kind == "microwave" and bad}
end

-- The menu's tooltip: what cooks, when it is ready, and what to watch for.
function Autocook.tip(plan)
    local Clock = require "SecondNature/Autopilot/Clock"
    local function when(minutes)
        local game, realTime = Clock.parts(minutes)
        return {game, colors.text}, {" (" .. realTime .. " real)", colors.faint}
    end
    local lines = {}
    local names = {}
    for index, item in ipairs(plan.foods) do if index <= 4 then names[#names + 1] = Safe.read(function() return item:getDisplayName() end, "food") end end
    lines[#lines + 1] = {{"Cooks ", colors.dim}, {table.concat(names, ", ") .. (#plan.foods > 4 and (" and " .. (#plan.foods - 4) .. " more") or ""), colors.text}}
    lines[#lines + 1] = {{"Highest heat", colors.text}, {", timer ", colors.dim}, {plan.timer .. " min", colors.text}, {".", colors.dim}}
    lines[#lines + 1] = {{"Each item comes out once cooked ", colors.dim}, {"(it would keep cooking in the heat)", colors.faint},
        {"; off once nothing uncooked is left.", colors.dim}}
    if plan.uncooked > 0 then
        local a, b = when(plan.ready)
        lines[#lines + 1] = {{"Cooked in about ", colors.dim}, a, b}
    end
    if plan.burns < math.huge then
        local a, b = when(plan.burns)
        lines[#lines + 1] = {{"First thing burns in ", colors.dim}, a, b, {": it is off before that.", colors.dim}}
    end
    if not plan.allCook then
        lines[#lines + 1] = {{"Something burns before it cooks: ", colors.warn}, {"it comes out before then, not cooked.", colors.text}}
    end
    if plan.badInMicrowave then lines[#lines + 1] = {{"Some of it tastes worse from a microwave.", colors.warn}} end
    return Theme.rich(lines)
end

local function say(player, text, good)
    if HaloTextHelper then
        if good then HaloTextHelper.addGoodText(player, text) else HaloTextHelper.addBadText(player, text) end
    end
    log:event("autocook", {"say", text}, player)
end

-- The game will not walk anyone on fast-forward (ISWalkToTimedAction:isValid:
-- game speed 2 at most), and a walk that fails clears what was queued after it.
-- In single player, back to normal speed first; in multiplayer the speed is the server's.
local function walkSpeed()
    if not isClient() and getGameSpeed and setGameSpeed and getGameSpeed() > 2 then setGameSpeed(1) end
    return not getGameSpeed or getGameSpeed() <= 2
end

-- Switch it, as the game does: by its own command when it stands alone on its
-- square (that command switches every appliance there), else by walking to it.
local function toggle(player, stove, temperature, timerMinutes)
    if aloneOnSquare(stove) then
        sendClientCommand(player, "stove", "setOvenParamsAndToggle", {x = stove:getX(), y = stove:getY(), z = stove:getZ(),
            timer = math.floor((timerMinutes or 0) * 60), maxTemperature = temperature or stove:getMaxTemperature()})
        return "command"
    end
    -- Walked to only when close by and not busy; else the player is told.
    local queue = ISTimedActionQueue.getTimedActionQueue(player).queue
    if player:DistTo(stove:getX(), stove:getY()) > 12 or #queue > 0 then return false end
    if not walkSpeed() then return false end
    if luautils and luautils.walkAdj(player, stove:getSquare(), true) then
        ISTimedActionQueue.add(ISToggleStoveAction:new(player, stove))
        return "walk"
    end
    return false
end

-- Settings as the game's settings window sets them (ISOvenUI:ChangeKnob).
local function setKnobs(stove, temperature, timerMinutes)
    stove:setMaxTemperature(temperature)
    stove:setTimer(math.floor(timerMinutes * 60))
    stove:sync()
    if stove.syncSpriteGridObjects then pcall(function() stove:syncSpriteGridObjects(false, true) end) end
end

-- Water (or any liquid) inside that is not food: a pot or kettle heating.
function Autocook.liquidInside(stove)
    local items = Safe.read(function() local box = stove:getContainer(); return box and box:getItems() end, nil)
    for index = 0, items and items:size() - 1 or -1 do
        local item = items:get(index)
        if not instanceof(item, "Food") then
            local fluid = Safe.read(function() return item:getFluidContainer() end, nil)
            if fluid and not Safe.read(function() return fluid:isEmpty() end, true) then return true end
        end
    end
    return false
end

-- Switched on with a plan's settings: by the game's command when alone on its
-- square (it sets them too), else set here and switched by walking over.
local function switchOn(player, stove, plan)
    if aloneOnSquare(stove) then return toggle(player, stove, plan.temperature, plan.timer) end
    setKnobs(stove, plan.temperature, plan.timer)
    return toggle(player, stove)
end

function Autocook.watching(stove) return stove and jobs[keyOf(stove)] ~= nil end

function Autocook.start(player, stove)
    local plan, why = Autocook.plan(player, stove)
    if not plan then say(player, why, false); return false end
    local key = keyOf(stove)
    local names = {}
    for _, item in ipairs(plan.foods) do names[item:getID()] = Safe.read(function() return item:getDisplayName() end, "food") end
    local switched = true
    if stove:Activated() then setKnobs(stove, plan.temperature, plan.timer) else switched = switchOn(player, stove, plan) end
    if not switched then
        say(player, "Autocook: set; switch the " .. plan.kind .. " on (too far, or busy).", false)
        return false
    end
    jobs[key] = {stove = stove, kind = plan.kind, player = player, mode = "auto", rates = {}, names = names,
        cookedAtStart = Autocook.cookedNow(plan.foods), startedAt = getTimestampMs()}
    claim(player, stove, true)
    log:event("autocook.start", {"kind", plan.kind, "items", #plan.foods, "temperature", plan.temperature, "timer", plan.timer, "ready", plan.ready, "burns", plan.burns}, player)
    say(player, "Autocook: " .. #plan.foods .. (#plan.foods == 1 and " item" or " items") .. ", off when done.", true)
    return true
end

local function finish(player, key, job)
    jobs[key] = nil
    claim(player, job.stove, false)
end

function Autocook.stop(player, stove, why)
    local key = keyOf(stove)
    if jobs[key] then finish(player, key, jobs[key]); log:event("autocook.stop", {"why", why}, player) end
end

-- What was cooked already when the watch began (leftovers being warmed):
-- left in to warm, out only before they would burn.
function Autocook.cookedNow(foods)
    local set = {}
    for _, item in ipairs(foods) do if item:isCooked() then set[item:getID()] = true end end
    return set
end

-- The guard: the player switched a stove on with raw food inside.
function Autocook.guard(player, stove)
    if not (Options.autocookGuard and Options.autocookGuard()) then return end
    if not Autocook.kindOf(stove) or jobs[keyOf(stove)] or claimedByOther(player, stove) then return end
    local foods, raw, names = Autocook.foods(stove), false, {}
    for _, item in ipairs(foods) do
        if not item:isCooked() then raw = true end
        names[item:getID()] = Safe.read(function() return item:getDisplayName() end, "food")
    end
    -- Only warming leftovers: nothing to guard.
    if not raw then return end
    jobs[keyOf(stove)] = {stove = stove, kind = Autocook.kindOf(stove), player = player, mode = "guard", rates = {}, names = names,
        cookedAtStart = Autocook.cookedNow(foods), startedAt = getTimestampMs()}
    claim(player, stove, true)
    log:event("autocook.guard", {"kind", Autocook.kindOf(stove), "items", #Autocook.foods(stove)}, player)
end

-- Walks to a free tile beside the square from which it can be reached (not
-- through a wall), the nearest to the survivor. False when there is none.
function Autocook.walkBeside(player, square, job)
    local best, bestDistance
    for dx = -1, 1 do
        for dy = -1, 1 do
            local tile = (dx ~= 0 or dy ~= 0) and getCell():getGridSquare(square:getX() + dx, square:getY() + dy, square:getZ())
            if tile and Safe.read(function() return tile:isFree(false) end, false) and Safe.read(function() return tile:canReachTo(square) end, false) then
                local distance = player:DistTo(tile:getX() + 0.5, tile:getY() + 0.5)
                if not bestDistance or distance < bestDistance then best, bestDistance = tile, distance end
            end
        end
    end
    if not best then return false end
    if best ~= player:getCurrentSquare() then
        if not walkSpeed() then return false end
        local walk = ISWalkToTimedAction:new(player, best)
        if job then job.walk = walk end
        ISTimedActionQueue.add(walk)
    end
    return true
end

-- Takes cooked food out: still in the appliance it keeps cooking in the heat
-- left after it is switched off, and burns. The survivor walks over when close
-- and not busy; otherwise the player is told. Returns the items that cannot
-- come out (each judged on its own: one on its way out does not cover another).
local function takeOut(player, stove, items, job, now)
    local result = Autocook.tryTakeOut(player, stove, items, job, now)
    -- Tried before and still inside 10 seconds on (no way to walk there, the walk or
    -- transfer cancelled): it cannot come out, whatever this try does.
    local seen = {}
    for _, item in ipairs(result) do seen[item:getID()] = true end
    for _, item in ipairs(items) do
        local id = item:getID()
        if job.failed and job.failed[id] and not seen[id] then result[#result + 1] = item; seen[id] = true end
    end
    return result
end

function Autocook.tryTakeOut(player, stove, items, job, now)
    local pending = {}
    job.failed = job.failed or {}
    -- Ours still in the queue: its transfer, or the walk there (however long it takes).
    local queue = ISTimedActionQueue.getTimedActionQueue(player).queue
    local queuedIds, walking = {}, false
    for _, action in ipairs(queue) do
        if action == job.walk then walking = true end
        local item = action.item
        if item then
            local id = Safe.read(function() return item:getID() end, nil)
            if id then queuedIds[id] = true end
        end
    end
    -- One already on its way out is under way; one tried and neither queued nor out
    -- after 10 seconds failed (cancelled, or the walk dropped).
    for _, item in ipairs(items) do
        local id = item:getID()
        local tried = job.takenOut[id]
        if tried and (queuedIds[id] or walking) then
            -- under way
        elseif not (tried and now - tried <= 10000) then
            pending[#pending + 1] = item
            if tried then job.failed[id] = true end
        end
    end
    if #pending == 0 then return pending end
    -- Someone else's to take? (A safehouse may allow using it, not looting it.)
    if not Find.permitted(player, stove:getSquare()) then return pending end
    -- Not while the player's hands are needed.
    local danger = Safe.read(function() return Danger.read(Body.of(player)) end, "clear")
    if danger == "engaged" then return pending end
    local here, square = player:getCurrentSquare(), stove:getSquare()
    local container = stove:getContainer()
    local level = Safe.read(function() return player:getZ() end, 0) == Safe.read(function() return stove:getZ() end, 0)
    -- In reach as the game's loot window counts it: its square, or one beside the
    -- survivor's that can be reached from there, not through a wall
    -- (ISInventoryPage: "stop grabbing thru walls").
    local beside = level and here ~= nil and (here == square
        or (Safe.read(function() return square:DistToProper(here) end, 99) < 2 and Safe.read(function() return here:canReachTo(square) end, false)))
    local inventory = player:getInventory()
    -- Our transfers already queued: the survivor is busy with ours, not something else.
    -- Only what is in the queue now: a transfer that already finished is not.
    local underWay = false
    for _, action in ipairs(queue) do
        local item = action.item
        if action == job.walk or (item and Safe.read(function() return job.takenOut[item:getID()] ~= nil end, false)) then underWay = true end
    end
    -- Busy with something else: a transfer would wait behind it while the food burns.
    if beside and #queue > 0 and not underWay then return pending end
    if not beside then
        -- A take-out of ours already on its way (the walk there, the transfer): the
        -- rest wait for it, except what could not be carried anyway.
        if underWay then
            local blocked = {}
            for _, item in ipairs(pending) do if not Capacity.room(player, inventory, item) then blocked[#blocked + 1] = item end end
            return blocked
        end
        -- Walked to only when it is clear, on this floor, close, and nothing else is queued.
        if danger ~= "clear" or not level or player:DistTo(stove:getX(), stove:getY()) > 12 or #queue > 0 then return pending end
    end
    local blocked, walked = {}, beside
    for _, item in ipairs(pending) do
        local id = item:getID()
        if Capacity.room(player, inventory, item) then
            if not walked then
                walked = Autocook.walkBeside(player, square, job)
                if not walked then return pending end
            end
            -- Taking anything out of a running microwave switches it off (the game's
            -- transfer does, like opening its door): back on afterwards for the rest.
            -- Read before queuing: on an empty queue the transfer starts at once.
            if container:getType() == "microwave" and stove:Activated() and not job.protected then
                job.resume = true
                job.resumeFor = job.resumeFor or {}
                job.resumeFor[id] = true
            end
            ISTimedActionQueue.add(Transfer.move(player, item, container, inventory))
            job.takenOut[id] = now
            log:event("autocook.takeout", {"item", job.names[id] or "food", "resume", job.resume == true}, player)
        else
            blocked[#blocked + 1] = item
        end
    end
    return blocked
end

-- Switching off, latched only once a switch was actually sent or queued (a
-- toggle sent twice switches it back on).
local function switchOff(player, stove, job, now)
    local how = toggle(player, stove)
    if how then job.turningOff, job.switchedBy = now, how end
    return how
end

-- One look at a watched appliance: take out what is cooked, switch it off once
-- nothing uncooked is left inside, and never let anything burn.
local function watch(player, key, job, now)
    local stove = job.stove
    if not stove:getSquare() or not stove:getContainer() then finish(player, key, job); return end
    job.takenOut = job.takenOut or {}
    job.names = job.names or {}
    local foods = Autocook.foods(stove)
    -- In multiplayer, only what was inside when the watch began: what another
    -- player puts in later is theirs.
    if isClient() then
        local mine = {}
        for _, item in ipairs(foods) do if job.names[item:getID()] then mine[#mine + 1] = item end end
        foods = mine
    end
    job.cookedAtStart = job.cookedAtStart or {}
    local on = stove:Activated()
    -- A switch lands once: the next one waits until it has (a toggle sent
    -- twice would switch it back on).
    if not on then job.turningOff = nil end
    if not on then
        -- Not on yet: the switch lands a moment after it is sent (or after the walk).
        if not job.wasOn and not job.turningOff and now - job.startedAt < startGraceMs then return end
    else job.wasOn = true end
    local minutes = worldMinutes()
    -- Game minutes since the last look: the margin grows with fast-forward.
    local step = job.lastMinutes and math.max(0, minutes - job.lastMinutes) or 0
    job.lastMinutes = minutes
    -- Two players who started at once each see the other's mark: the one whose
    -- name sorts first keeps watching (the same answer on both clients); the
    -- other yields before it touches the switch.
    if claimedByOther(player, stove) then
        local other = Safe.read(function() return stove:getModData().secondNatureCookBy end, "")
        if tostring(other) < tostring(Safe.read(function() return player:getUsername() end, "")) then
            jobs[key] = nil
            say(player, "Autocook: another player is watching the " .. (Autocook.kindOf(stove) or "stove") .. ".", true)
            return
        end
        job.claimedAt = nil
    end
    if isClient() and (not job.claimedAt or minutes - job.claimedAt >= claimMinutes / 3) then
        job.claimedAt = minutes
        claim(player, stove, true)
    end
    -- hot: anything still hot enough to cook, so still worth watching once it is off.
    -- soonest: how soon each item ready to come out would burn.
    local ready, uncooked, names, untilAll, firstBurn, hot, soonest = {}, 0, {}, 0, math.huge, false, {}
    for _, item in ipairs(foods) do
        local id = item:getID()
        local cooking = item:getCookingTime()
        local seen = job.rates[id]
        local pace = seen and seen.pace or math.max(0.05, Safe.read(function() return item:getHeat() end, 1) / 1.5)
        -- Over three game minutes or more (cooking grows in steps), blended with the last reading.
        if seen and minutes - seen.at >= 3 then
            local measured = math.max(0, (cooking - seen.cooking) / (minutes - seen.at))
            pace = seen.pace and measured > 0 and (seen.pace + measured) / 2 or measured
            job.rates[id] = {at = minutes, cooking = cooking, pace = pace}
        elseif not seen then job.rates[id] = {at = minutes, cooking = cooking} end
        job.names[id] = job.names[id] or Safe.read(function() return item:getDisplayName() end, "food")
        local burn = item:getMinutesToBurn()
        -- Out once cooked, or (an odd item that burns before it cooks) a little before it burns.
        if Safe.read(function() return item:getHeat() end, 1) > 1.6 then hot = true end
        local nearBurn = cooking + pace * (2 + step * 2) >= burn
        -- A leftover comes out with time to walk over and take it: 15 minutes ahead.
        if job.cookedAtStart[id] then nearBurn = cooking + pace * math.max(15, step * 8) >= burn end
        if job.cookedAtStart[id] and not nearBurn then
            -- A leftover warming up: left in, and not waited for.
        elseif item:isCooked() or nearBurn then
            ready[#ready + 1] = item
            soonest[id] = pace > 0 and (burn - cooking) / pace or math.huge
        else
            uncooked = uncooked + 1
            names[#names + 1] = job.names[id]
            -- Still warming up (no pace yet): not near, whatever else is.
            untilAll = math.max(untilAll, pace > 0 and (item:getMinutesToCook() - cooking) / pace or math.huge)
        end
        if pace > 0 then firstBurn = math.min(firstBurn, (burn - cooking) / pace) end
    end
    -- On fast-forward in single player, back to normal speed when everything is
    -- nearly cooked or something nears burning.
    local nearest = math.min(uncooked > 0 and untilAll or math.huge, firstBurn)
    if not isClient() and getGameSpeed and setGameSpeed and getGameSpeed() > 1 and nearest < math.max(5, step * 6) then
        setGameSpeed(1)
        if not job.slowed then job.slowed = true; say(player, "Autocook: normal speed while the food finishes.", true) end
    end
    local what = Autocook.kindOf(stove) or "stove"
    local blocked = #ready > 0 and takeOut(player, stove, ready, job, now) or {}
    local readyBurn, readyName = math.huge, nil
    for _, item in ipairs(blocked) do
        local left = soonest[item:getID()] or math.huge
        if left < readyBurn then readyBurn, readyName = left, job.names[item:getID()] end
    end
    if #blocked > 0 then
        if not job.toldTakeOut then
            job.toldTakeOut = now
            say(player, "Take the food out of the " .. what .. ": cooked food keeps cooking in the heat.", false)
        end
        -- It cannot come out and would burn soon: off now, whatever else still
        -- cooks (it cooks on a while in the heat left; the rest is the player's).
        if stove:Activated() and not job.turningOff and readyBurn < math.max(10, step * 6) then
            local food = readyName or "food"
            -- Off for safety: never back on by itself (the food could not come out).
            job.protected, job.resume = true, nil
            if switchOff(player, stove, job, now) then
                say(player, "Autocook: the " .. what .. " is off before the " .. food .. " burns.", false)
                log:event("autocook.protect", {"left", uncooked}, player)
            elseif not job.toldProtect then
                job.toldProtect = true
                say(player, "Turn the " .. what .. " off: the " .. food .. " is about to burn.", false)
            end
        end
    end
    -- Nothing uncooked left inside: off, unless water still heats in it (a pot
    -- being boiled clean is the player's to finish).
    if uncooked == 0 and on and not job.turningOff and Autocook.liquidInside(stove) then
        if not job.toldLiquid then
            job.toldLiquid = true
            say(player, "Autocook: the food is done; the " .. what .. " stays on for the water inside.", true)
        end
        -- Ended once no watched food is left inside (a leftover warming there
        -- still needs taking out before it burns).
        if #foods == 0 then finish(player, key, job) end
        return
    end
    if on and job.turningOff and now - job.turningOff > startGraceMs then
        if job.switchedBy == "walk" then
            -- The walk to the switch was cancelled: free to try again.
            job.turningOff = nil
        elseif not job.toldStillOn then
            -- The server's toggle has not landed: another would switch it back on.
            job.toldStillOn = true
            say(player, "Turn the " .. what .. " off: it did not switch.", false)
        end
    end
    -- Read again, not from the start of this look: a take-out just queued may
    -- have switched a microwave off already, and a toggle now would turn it on.
    if uncooked == 0 and stove:Activated() and not job.turningOff then
        if switchOff(player, stove, job, now) then
            say(player, "Autocook: everything is cooked; the " .. what .. " is off.", true)
            job.saidDone = true
            log:event("autocook.done", {"taken", #ready}, player)
        elseif not job.toldOff then
            -- Busy (the food on its way out) or too far: tried again next look.
            job.toldOff = true
            say(player, "Turn the " .. what .. " off: everything inside is cooked.", false)
        end
    end
    -- A microwave our take-out switched off, with raw food still inside: on again
    -- for what is left, set anew for it, once the cooked food is out.
    -- Only once what was taken out has really left (a take-out that failed leaves it in).
    -- Every item inside, burnt ones too (the watched list leaves those out).
    local stillIn = false
    local inside = Safe.read(function() local box = stove:getContainer(); return box and box:getItems() end, nil)
    for index = 0, inside and inside:size() - 1 or -1 do
        local item = inside:get(index)
        if job.resumeFor and job.resumeFor[item:getID()] then stillIn = true end
    end
    if not on and job.resume and #ready == 0 and not stillIn then
        local plan, why = nil, nil
        if uncooked > 0 then plan, why = Autocook.plan(player, stove) end
        if not plan then
            -- Nothing left to cook, or it cannot be planned: no restart.
            job.resume = nil
            if why then log:event("autocook.resume", {"failed", why}, player) end
        else
            job.resumeSince = job.resumeSince or now
            if switchOn(player, stove, plan) then
                job.resume, job.resumeSince = nil, nil
                job.wasOn, job.startedAt, job.turningOff = false, now, nil
                say(player, "Autocook: the " .. what .. " is back on for the rest.", true)
                log:event("autocook.resume", {"left", uncooked, "timer", plan.timer}, player)
            elseif now - job.resumeSince > 60000 then
                -- Busy for a minute: the player is told, and the watch ends as the food cools.
                job.resume, job.resumeSince = nil, nil
                say(player, "Switch the " .. what .. " on again: " .. table.concat(names, ", ") .. " not cooked yet.", false)
            end
            -- Switched, or busy (a walk to the switch cannot be queued yet): either
            -- way the watch waits; it tries again next look.
            return
        end
    end
    -- Off (by Autocook, the player or its own timer): watched on while anything
    -- inside is still hot enough to cook, since food keeps cooking in the heat
    -- left, and cooked food comes out meanwhile. Once nothing is hot, it ends.
    if not on and not hot then
        -- Anything that burnt anyway (the game ran faster than it could be watched) is said by name.
        local burnt = {}
        local items = stove:getContainer():getItems()
        for index = 0, items:size() - 1 do
            local item = items:get(index)
            if job.names[item:getID()] and Safe.read(function() return item:isBurnt() end, false) then burnt[#burnt + 1] = job.names[item:getID()] end
        end
        if #burnt > 0 then say(player, "Autocook: burnt: " .. table.concat(burnt, ", "), false) end
        -- Off with food still raw (its own timer, or the player): said, not left to find.
        if uncooked > 0 and #burnt == 0 then
            say(player, "Autocook: the " .. what .. " is off with " .. table.concat(names, ", ") .. " not cooked yet.", false)
        elseif uncooked == 0 and #burnt == 0 and not job.saidDone then
            -- Off already (a microwave switches off as its last dish comes out).
            say(player, "Autocook: everything is cooked.", true)
        end
        log:event("autocook.end", {"burnt", #burnt, "left", uncooked, "wasOn", job.wasOn == true}, player)
        finish(player, key, job)
    end
end

function Autocook.update(player)
    if not player or not player:isLocalPlayer() then return end
    local now = getTimestampMs()
    if lastCheck[player] and now >= lastCheck[player] and now - lastCheck[player] < checkMs then return end
    lastCheck[player] = now
    for key, job in pairs(jobs) do
        if job.player == player then
            local ok, failure = pcall(watch, player, key, job, now)
            if not ok then finish(player, key, job); log:error("error", {"where", "Autocook.watch", "message", failure}, player) end
        end
    end
end

-- The right-click menu on an oven or microwave.
function Autocook.fill(playerIndex, context, worldobjects)
    local Menu = require "SecondNature/Core/UI/Menu"
    local player = getSpecificPlayer(playerIndex)
    if not player or player:isDead() then return end
    local stove
    for _, object in ipairs(worldobjects or {}) do
        if Autocook.kindOf(object) then stove = object; break end
        local square = object.getSquare and object:getSquare()
        local objects = square and square:getObjects()
        for index = 0, objects and objects:size() - 1 or -1 do
            if Autocook.kindOf(objects:get(index)) then stove = objects:get(index); break end
        end
        if stove then break end
    end
    if not stove then return end
    if Autocook.watching(stove) then
        Menu.give(context, context:addOption(Theme.brand .. ": stop watching the " .. Autocook.kindOf(stove), player, function() Autocook.stop(player, stove, "menu") end), "stop")
        return
    end
    local plan, why = Autocook.plan(player, stove)
    local option = context:addOption(Theme.brand .. ": Autocook", player, function() Autocook.start(player, stove) end)
    if not option then return end
    Menu.give(context, option, Look.menuIcon("autocook"))
    local tooltip = ISToolTip:new()
    tooltip:initialise()
    tooltip:setName("Autocook")
    tooltip.description = plan and Autocook.tip(plan) or Theme.rich({{{why, colors.warn}}})
    option.toolTip = tooltip
    option.notAvailable = plan == nil
end

-- The player switching a stove on themselves: from its menu or its settings window. Put in again at game start,
-- so what another mod has put over these goes under ours again.
function Autocook.hookManual()
    if ISToggleStoveAction then
        Hooks.wrap("autopilot", ISToggleStoveAction, "perform", function(perform, self, ...)
            local wasOn = self.object and self.object.Activated and self.object:Activated()
            local result = perform(self, ...)
            if self.object and not wasOn and self.character and self.character:isLocalPlayer() then
                -- The switch may land a moment later on a server: look again then.
                Autocook.pending = Autocook.pending or {}
                Autocook.pending[#Autocook.pending + 1] = {player = self.character, stove = self.object, at = getTimestampMs()}
            end
            return result
        end, {id = "autocook.toggle"})
    end
    local function watchOk(class, id)
        if not class then return end
        Hooks.wrap("autopilot", class, "onClick", function(onClick, self, button, ...)
            local result = onClick(self, button, ...)
            if button and button.internal == "OK" and self.oven and not self.oven:Activated() then
                Autocook.pending = Autocook.pending or {}
                Autocook.pending[#Autocook.pending + 1] = {player = self.character, stove = self.oven, at = getTimestampMs()}
            end
            return result
        end, {id = id})
    end
    watchOk(ISOvenUI, "autocook.oven")
    watchOk(ISMicrowaveUI, "autocook.microwave")
end

-- Stoves switched on by the player a moment ago: guarded once they are on.
function Autocook.settlePending(player)
    local list = Autocook.pending
    if not list or #list == 0 then return end
    local now, keep = getTimestampMs(), {}
    for _, entry in ipairs(list) do
        if entry.player == player then
            if entry.stove:Activated() then Autocook.guard(player, entry.stove)
            elseif now - entry.at < 5000 then keep[#keep + 1] = entry end
        else keep[#keep + 1] = entry end
    end
    Autocook.pending = keep
end

function Autocook.onPlayerUpdate(player)
    Autocook.settlePending(player)
    if not Tables.isEmpty(jobs) then Autocook.update(player) end
end

return Autocook
