local Inventory = require "SecondNature/Logistics/NeedsInventory"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Holder = require "SecondNature/Logistics/Holder"
local TillFull = require "SecondNature/Logistics/TillFull"
local Options = require "SecondNature/Logistics/Options"
local Log = require "SecondNature/Core/Runtime/Log"
local Num = require "SecondNature/Core/Lang/Num"
local Body = require "SecondNature/Core/Body/Body"
local Presence = require "SecondNature/Core/Body/Presence"
local Actions = require "SecondNature/Core/Body/Actions"

-- Something is queued or running on the survivor: the player's own, ours, or the engine's beyond the head.
local function occupied(player)
    local body = Body.of(player)
    return Actions.busy(body) or Actions.occupied(body, "logistics")
end
local Danger = require "SecondNature/Core/Safety/Danger"
local log = Log.module("logistics")

local Auto = {}
local SCAN, COOLDOWN, STALL = 4000, 12000, 20000
local thresholds = {food = 0.25, fluid = 0.20}
local EQUIPPED_ONLY = {autoDrinkEquipped=true}
local finite = Num.finite
local function need(player, kind)
    return player:getStats():get(kind == "food" and CharacterStat.HUNGER or CharacterStat.THIRST)
end

-- Nothing the player or a zombie is doing calls for the survivor's attention: the player is not acting (Body/Presence),
-- the engine is not moving the survivor, no mask is being worn for a bite, and no zombie is in sight (Safety/Danger).
local function safe(player)
    local body = Body.of(player)
    if not body or not body.isLocal then return false end
    if Presence.acting(body) or Presence.activity(body) == "moving" then return false end
    if ISInventoryPaneContextMenu.getEatingMask(player, false) then return false end
    return Danger.read(body) == "clear"
end

local function free(instance)
    if instance.error or instance.replacement or instance.recovery:status().pending then return false end
    local jobs = instance.jobs:status()
    return jobs.canStart == true and jobs.hasJob ~= true and jobs.recoveryRequired ~= true
end

local function waterEnabled(player)
    return getCore():getOptionAutoDrink() == true and (not isClient() or player:getAutoDrink() == true)
end
local function waterSource(player) return player:getWaterSource(player:getInventory():getItems()) end

-- A selectable stock vessel does not prove that any water was delivered. Watch
-- the same vessel without interfering with normal sips, including on a server.
local function stockWater(s, p, opts, world, src, thirst, now)
    local component = src:getFluidContainer()
    if not component then s.stock = nil; return end
    local amount = component:getAmount()
    if not finite(amount) or amount <= 0 then s.stock = nil; return end
    local w = s.stock
    if not w or w.item ~= src or w.component ~= component or w.amount ~= amount or thirst < w.lastThirst - 0.0001 then
        s.stock = {item=src, component=component, amount=amount, thirst=thirst, lastThirst=thirst, started=now}
        return
    end
    w.lastThirst = thirst
    if s.nativeAttempt and s.nativeAttempt.item == src and s.nativeAttempt.amount == amount then return end
    if now - w.started < STALL or thirst <= w.thirst + 0.0001 then return end
    if opts.autoDrinkEquipped and not isClient() and src:getContainer() == p:getInventory()
        and Inventory.eligible(p,EQUIPPED_ONLY,"fluid",world,src)
        and waterSource(p) == src and p.autoDrink then
        s.nativeAttempt = {item=src, amount=amount}
        -- Use stock's own selection, quantity, authority and AutoDrink hook once.
        -- No additional timed drink, hook registration or stat/fluid write.
        p:autoDrink()
        w.confirmed = component:getAmount() < w.amount and need(p,"fluid") < thirst
        s.notBefore = now + COOLDOWN
        return true
    end
end

-- guard() asks whether the player still allows it; with an item, also whether
-- that exact item is still theirs to take.
local function guardFor(instance, kind, read)
    local p, world = instance.player, instance.world
    local function allowed(item, source, plan)
        local opts, err = read()
        if err or not opts or not free(instance) or not safe(p) then return false end
        if kind == "food" and not opts.autoConsumeCarried then return false end
        if kind == "fluid" and (not (opts.autoDrinkEquipped or opts.autoConsumeCarried) or not waterEnabled(p)) then return false end
        if not item then return true end
        -- What automatic intake itself opened is in the main inventory, whatever opened it.
        if item:getContainer() ~= p:getInventory() and not Inventory.sourceAccessible(p, opts, world, source) then return false end
        return Inventory.eligible(p, opts, kind, world, item, plan)
    end
    return function(item, source, plan)
        local ok, result = pcall(allowed, item, source, plan)
        if not ok then log:warn("auto.needs.guard", { error = result }) end
        return ok and result == true
    end
end

local function start(instance, s, opts, read, kind, before, now)
    local p, w = instance.player, instance.world
    -- Not while a higher claim or another mod's driver has the survivor.
    if not Holder.free(p) then return false end
    local item, plan = Inventory.select(p, opts, kind, w)
    if not item then
        if not s.nothing[kind] then
            log:detail("auto.needs.scan", { kind = kind, found = "nothing eligible", need = before, player = Log.describe.player(p) }, p)
        end
        s.nothing[kind] = true
        return false
    end
    s.nothing[kind] = nil
    local trace = log:begin("auto", { ask = kind == "food" and "eat" or "drink", hunger = need(p, "food"), thirst = need(p, "fluid"),
        item = Log.describe.item(item, p), source = Log.describe.container(item:getContainer(), p), opening = plan ~= nil }, p)
    local active, why = TillFull.new(p, w, { item }, { kind = kind, trace = trace,
        automatic = { guard = guardFor(instance, kind, read), plan = plan } })
    if not active then
        log:warn("auto.needs.refused", { at = "start", reason = why }, p)
        return false
    end
    s.pending, s.notBefore = { controller = active, before = before, kind = kind }, now + COOLDOWN
    instance.consumption = active
    active:tick()
    return true
end

local function step(instance, opts, read, now)
    if not opts or not (opts.autoConsumeCarried or opts.autoDrinkEquipped) or isServer() then return end
    local s = instance.autoNeeds
    if not s then s = {blocked={},nothing={}}; instance.autoNeeds = s end
    if s.last and now >= s.last and now - s.last < SCAN then return end
    s.last = now
    local p, pending = instance.player, s.pending
    if pending then
        local c = pending.controller
        if c:isBusy() then return end
        if instance.consumption == c then instance.consumption = nil end
        local after = need(p,pending.kind)
        if c.state ~= "cancelled" and (c.state ~= "finished" or c.count < 1 or not finite(after) or after >= pending.before - 0.0001) then
            -- It did not help: do not repeat it until the need has been met some other way.
            s.blocked[pending.kind] = true
            log:warn("auto.needs.blocked", { kind = pending.kind, state = c.state, reason = c.reason,
                portions = c.count, needBefore = pending.before, needNow = after }, p)
        end
        -- What was refused before it even started is refused again in seconds.
        local refused = c.state == "cancelled" and c.goal and not c.launched
        s.pending, s.notBefore = nil, math.max(s.notBefore, now + (refused and 5 * COOLDOWN or COOLDOWN))
    end
    if (instance.consumption and instance.consumption:isBusy()) or not free(instance) or not safe(p) then s.stock=nil;return end
    local q = ISTimedActionQueue.getTimedActionQueue(p)
    if not q or q.current or not q.queue or #q.queue ~= 0 or occupied(p) then s.stock=nil;return end
    local hunger, thirst = need(p,"food"), need(p,"fluid")
    if not finite(hunger) or not finite(thirst) then s.stock=nil;return end
    if hunger < thresholds.food then s.blocked.food = nil end
    if thirst < thresholds.fluid then s.blocked.fluid, s.nativeAttempt = nil, nil end
    if s.notBefore and now < s.notBefore then return end
    local knownSetting, enabled = pcall(waterEnabled,p)
    if thirst >= thresholds.fluid and not s.blocked.fluid and knownSetting and enabled then
        -- Treat unknown native methods/results as no authorization, not
        -- "there must be no vanilla source". Hunger remains independent.
        local known, src = pcall(waterSource,p)
        if known and src then
            local checked, retried = pcall(stockWater,s,p,opts,instance.world,src,thirst,now)
            if not checked then log:warn("auto.needs.stock.water", { error = retried }, p) end
            if not checked then s.stock = nil elseif retried then return end
        else
            s.stock = nil
            if known then
                if start(instance,s,opts,read,"fluid",thirst,now) then return end
                s.notBefore = now + COOLDOWN -- an empty search walks the whole inventory too
            end
        end
    else s.stock = nil end
    if opts.autoConsumeCarried and hunger >= thresholds.food and not s.blocked.food
        and not start(instance,s,opts,read,"food",hunger,now) then s.notBefore = now + COOLDOWN end
end

local function stillIdle(player) return safe(player) and not occupied(player) end

-- What automatic intake reads from the settings, as the table the item rules take.
function Auto.options()
    return { autoDrinkEquipped = Options.get("autoDrinkEquipped") == true, autoConsumeCarried = Options.get("autoConsumeCarried") == true,
        autoConsumeNested = Options.get("autoConsumeNested") == true, autoConsumeRiskyOpen = Options.get("autoConsumeRiskyOpen") == true }
end

function Auto.interruptObservation(instance)
    local s = instance and instance.autoNeeds
    if not s or not s.stock then return end
    local ok, idle = pcall(stillIdle, instance.player)
    if not ok or not idle then s.stock = nil end
end

function Auto.step(instance, options, readOptions, now)
    -- Missing/changed modded or build bindings cannot make an unfamiliar supply eligible.
    local ok, err = pcall(step, instance, options, readOptions, now)
    if not ok then log:warn("auto.needs.step", { error = err }, instance.player) end
    if not ok and instance.autoNeeds then instance.autoNeeds.stock = nil end
end

-- OnPlayerUpdate also fires when the manager has never been opened. Defaults cost no inventory reads or session
-- creation; each local player has its own clock. (Feature registers this through Hooks.)
local NEEDS_QUIET_MS, NEEDS_INTERVAL_MS = 1000, 4000
local lastUpdate = {}

function Auto.onPlayerUpdate(player)
    local options = Auto.options()
    if not (options.autoDrinkEquipped or options.autoConsumeCarried) or not player or not player:isLocalPlayer() then return end
    local App = require "SecondNature/Logistics/App"
    local index, now = player:getPlayerNum(), Clock.wallMs()
    Auto.interruptObservation(App.peek(index))
    local activity = lastUpdate[index]
    if not activity or activity.player ~= player then
        activity = { player = player, quietAt = now + NEEDS_QUIET_MS }
        lastUpdate[index] = activity
    end
    -- Once quiet, activity that would settle by the next check cannot delay it.
    if activity.nextCheck and now >= activity.quietAt and now + NEEDS_QUIET_MS <= activity.nextCheck then return end
    local body = Body.of(player)
    if Presence.acting(body) or Presence.activity(body) == "moving" or occupied(player) then
        activity.quietAt = now + NEEDS_QUIET_MS
        return
    end
    if now < activity.quietAt or (activity.nextCheck and now < activity.nextCheck) then return end
    activity.nextCheck = now + NEEDS_INTERVAL_MS
    if player ~= getSpecificPlayer(index) or not player:getCurrentSquare() then return end
    local instance = App.get(index, true)
    if not instance or instance.takeover or instance.borrowed then return end
    Auto.step(instance, options, Auto.options, now)
end

-- A new world starts every player's clock again.
function Auto.forget() lastUpdate = {} end

return Auto
