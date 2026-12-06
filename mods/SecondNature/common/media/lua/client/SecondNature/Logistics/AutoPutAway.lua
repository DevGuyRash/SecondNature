-- Puts away what the player brought home. What left with them stays with them:
-- only what they did not have when they left, carried or in the vehicle they came
-- back in, is ever moved, and the first sign of the player doing something stops it.
local Actions = require "SecondNature/Core/Body/Actions"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Body = require "SecondNature/Core/Body/Body"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Danger = require "SecondNature/Core/Safety/Danger"
local Log = require "SecondNature/Core/Runtime/Log"
local Options = require "SecondNature/Logistics/Options"
local Presence = require "SecondNature/Core/Body/Presence"
local Watch = require "SecondNature/Core/Items/Watch"
local Tables = require "SecondNature/Core/Lang/Tables"

local log = Log.module("logistics")
local Auto = { TITLE = "Put away what I brought home" }
-- Two distances, so that standing on the edge of home is not coming and going.
local ARRIVE, LEAVE, CALM_MS, LOOK_MS = 15, 25, 3000, 1000

local function carriedIds(player, only)
    local ids = {}
    Watch.eachCarried(player, function(item)
        local id = tostring(item:getID())
        if not only or only[id] then ids[id] = true end
    end)
    return ids
end

-- A new character in the same save never left home with what the last one had.
local function whoami(player)
    local descriptor = player:getDescriptor()
    return tostring(descriptor:getForename()) .. " " .. tostring(descriptor:getSurname())
end

-- Nothing queued and nothing running, the player's own or ours.
local function idle(body)
    return Actions.foreign(body) == nil and not Actions.busy(body) and not Actions.occupied(body, "logistics", true)
end

-- The player moving, fighting, resting, or busy with a menu, a drag or a text box, or in the middle of a click (a click on
-- Stop must reach its button). Ordinary windows never count.
local function acting(body)
    return Presence.acting(body) ~= nil or Presence.menuOpen(body) or Presence.clicking(body)
end

local function busy(body)
    return acting(body) or Danger.read(body) ~= "clear"
end

local function free(instance)
    if instance.takeover or instance.borrowed or instance.error or instance.recovery:status().pending then return false end
    if instance.consumption and instance.consumption:isBusy() then return false end
    local jobs = instance.jobs:status()
    return jobs.canStart == true and jobs.hasJob ~= true and jobs.recoveryRequired ~= true
end

local function stateOf(instance)
    if not instance.homecoming then instance.homecoming = { pending = {}, cargo = {}, calmAt = 0, lookAt = 0 } end
    return instance.homecoming
end

local function stop(instance, s, why)
    local runner = s.runner
    s.runner = nil
    if not runner or instance.jobs ~= runner or not runner:status().hasJob then return end
    log:event("autoputaway.stopped", { why = why }, instance.player)
    runner:cancel(true)
end

-- Anything the player asks for comes first.
function Auto.yield(instance, why)
    local s = instance.homecoming
    if not s or not s.runner then return end
    stop(instance, s, why or "the player asked for something else")
    s.pending, s.cargo = {}, {}
end

-- Turned off: nothing noted so far counts when it is turned on again.
function Auto.forget(instance)
    Auto.yield(instance, "turned off")
    instance.homecoming = nil
    if instance.state.trip ~= nil then instance.state.trip = nil; instance:persist() end
end

local function watch(instance, s, now)
    local runner = s.runner
    local status = runner:status()
    if instance.jobs ~= runner or not status.hasJob then
        s.runner, s.pending, s.cargo = nil, {}, {}
        return
    end
    local why
    -- Danger puts it off; anything the player does themself ends it.
    local body = Body.of(instance.player)
    if acting(body) then why, s.pending, s.cargo = "the player moved or acted", {}, {}
    elseif status.waiting then why, s.pending, s.cargo = "the player started something", {}, {}
    elseif Danger.read(body) ~= "clear" then why, s.calmAt = "danger", now + CALM_MS
    -- It ran into something only the player can settle, which would happen again.
    elseif status.canResume then why, s.pending = "it could not go on: " .. tostring(status.reason), {} end
    if why then stop(instance, s, why) end
end

-- Everything in a vehicle's compartments.
local function cargoIds(vehicle, ids)
    for index = 0, vehicle:getPartCount() - 1 do
        local container = vehicle:getPartByIndex(index):getItemContainer()
        local items = container and container:getItems()
        for at = 0, (items and items:size() or 0) - 1 do ids[tostring(items:get(at):getID())] = true end
    end
    return ids
end

local function leave(instance, s, player, vehicle)
    local had = carriedIds(player)
    if vehicle then cargoIds(vehicle, had) end
    instance.state.trip = { who = whoami(player), had = had }
    s.home, s.pending, s.cargo, s.vehicle = false, {}, {}, vehicle
    log:detail("autoputaway.left", { at = Log.describe.point(player:getCurrentSquare()) }, player)
    instance:persist()
end

local function arrive(instance, s, player, now)
    local trip = instance.state.trip
    instance.state.trip, s.calmAt = nil, now + CALM_MS
    if trip and trip.who == whoami(player) then
        for id in pairs(carriedIds(player)) do if not trip.had[id] then s.pending[id] = true end end
        -- What came home in the vehicle counts once it is taken out of it.
        for id in pairs(s.vehicle and cargoIds(s.vehicle, {}) or {}) do if not trip.had[id] then s.cargo[id] = true end end
        log:detail("autoputaway.came", { new = not Tables.isEmpty(s.pending), cargo = not Tables.isEmpty(s.cargo) }, player)
        instance:persist()
    end
    s.vehicle = nil
end

local function look(instance, s, now)
    local player = instance.player
    local vehicle = player:getVehicle()
    local near = instance.world:atHome(s.home and LEAVE or ARRIVE) ~= nil
    if s.home and not near then leave(instance, s, player, vehicle) end
    -- Nobody has come home until they get out.
    if vehicle then s.vehicle = vehicle; return end
    if near and not s.home then arrive(instance, s, player, now) end
    s.home = near
    if near then s.vehicle = nil end
    if near and not Tables.isEmpty(s.cargo) then
        for id in pairs(carriedIds(player, s.cargo)) do s.cargo[id], s.pending[id] = nil, true end
    end
end

local function begin(instance, s)
    local player, world = instance.player, instance.world
    local only, count = {}, 0
    for _, entry in ipairs(world:putAway(true, s.pending)) do only[tostring(entry.item:getID())], count = true, count + 1 end
    s.pending = only
    if count == 0 then return end
    log:event("autoputaway.begin", { items = count }, player)
    local plan, why = instance:preview({ scope = "inventory", includeInventory = false, includeBags = true, sourceLabels = {},
        filter = { all = true, ids = {}, types = {} }, only = only, title = Auto.TITLE,
        destination = { kind = "labels", labels = {}, near = world:nearHere(true) } })
    local ok
    if plan and #plan.moves > 0 then ok, why = instance:start(plan, { automatic = true, reviewBins = false }) end
    if ok then s.runner = instance.jobs; return end
    s.pending = {}
    log:event("autoputaway.nothing", { reason = why or plan and plan.skipped[1] and plan.skipped[1].reason }, player)
end

local function update(instance, now)
    local s = stateOf(instance)
    if s.runner then watch(instance, s, now); return end
    local body = Body.of(instance.player)
    if busy(body) or not idle(body) then s.calmAt = now + CALM_MS end
    if now >= s.lookAt or s.lookAt - now > LOOK_MS then
        s.lookAt = now + LOOK_MS
        look(instance, s, now)
    else return end
    if s.home and not Tables.isEmpty(s.pending) and now >= s.calmAt and free(instance) then begin(instance, s) end
end

function Auto.update(instance, now) Log.guard("logistics.autoputaway.update", update, instance, now) end

-- OnPlayerUpdate, for each local player: asked every update, answered once a second unless a put-away of its own is
-- running. Defaults cost no inventory reads or session creation.
function Auto.onPlayerUpdate(player)
    if not Options.get("autoPutAway") or not player or not player:isLocalPlayer() then return end
    local index = player:getPlayerNum()
    if player ~= getSpecificPlayer(index) or not player:getCurrentSquare() then return end
    local App = require "SecondNature/Logistics/App"
    local instance = App.peek(index)
    if not instance or instance.player ~= player then instance = App.get(index) end
    if instance then Auto.update(instance, Clock.wallMs()) end
end

function Auto.install()
    Hooks.on("logistics", "OnPlayerUpdate", Auto.onPlayerUpdate, "autoputaway.update", { rest = false })
end

return Auto
