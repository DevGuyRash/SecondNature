-- Autocook: set an oven or microwave from the game's own knobs, watch every
-- item, take each out once cooked, and switch off once nothing uncooked is
-- left. Expected values are worked by hand from the game's cooking rules:
-- cooking time grows by heat / 1.5 a minute, food heats to at most 3, and a
-- setting's heat is (temperature + 100) / 100.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
for _, name in ipairs({"SecondNature/Autopilot/Kitchen", "SecondNature/Autopilot/Storage"}) do package.loaded[name] = nil end
local now, worldHours, speed = 1000, 100, 1
function getTimestampMs() return now end
function getGameTime() return {getWorldAgeHours = function() return worldHours end} end
function getGameSpeed() return speed end
function setGameSpeed(value) speed = value end
function isClient() return false end
function instanceof(value, kind) return type(value) == "table" and value.kind == kind end
UIFont = {Small = 1}
function getTextManager() return {getFontHeight = function() return 16 end, MeasureStringX = function(_, _, t) return #t * 7 end} end
package.loaded["SecondNature/Autopilot/Kitchen"] = {metal = function(item) return item.metal == true end}
local logged = {}
local logger = require("SecondNature/Core/Runtime/Log").module("autopilot")
logger.event = function(_, name) logged[#logged + 1] = name end
logger.error = function(_, _, fields) error(fields[4]) end
package.loaded["SecondNature/Autopilot/Storage"] = {permitted = function() return true end}
local guardOn = true
package.loaded["SecondNature/Autopilot/Options"] = {autocookGuard = function() return guardOn end}
local said = {}
HaloTextHelper = {addGoodText = function(_, text) said[#said + 1] = text end, addBadText = function(_, text) said[#said + 1] = text end}
-- The game's settings windows, as they add their knob values.
ISOvenUI = {addKnobValues = function(self)
    for index, value in ipairs({0, 50, 100, 150, 200, 250, 300}) do self.tempKnob:addValue(index * 45, value) end
    for index, value in ipairs({0, 1, 2, 3, 4, 5, 10, 15, 20, 25, 30, 40, 50, 60, 90, 120}) do self.timerKnob:addValue(index * 18, value) end
end}
ISMicrowaveUI = {addKnobValues = function(self)
    for index, value in ipairs({90, 110, 130, 50, 70}) do self.tempKnob:addValue(index * 45, value) end
    for index, value in ipairs({0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 15, 20, 25, 30, 45, 60}) do self.timerKnob:addValue(index * 18, value) end
end}
local commands, queued = {}, {}
function sendClientCommand(_, module, command, args) commands[#commands + 1] = {module = module, command = command, args = args} end
ISTimedActionQueue = {getTimedActionQueue = function() return {queue = queued} end, add = function(action) queued[#queued + 1] = action end}
ISInventoryTransferUtil = {newInventoryTransferAction = function(_, item, from, to) return {item = item, transfer = item, from = from, to = to} end}
ISToggleStoveAction = {new = function(_, _, stove) return {toggle = stove} end}
luautils = {walkAdj = function() return true end, walkToContainer = function() return true end}

local Autocook = require "SecondNature/Autopilot/Autocook"

local function list(values) return {size = function() return #values end, get = function(_, i) return values[i + 1] end} end
local id = 0
local function food(name, cook, burn, fields)
    id = id + 1
    local f = {kind = "Food", id = id, name = name, cook = cook, burn = burn, cooking = 0, heat = 1, cooked = false, burnt = false}
    for k, v in pairs(fields or {}) do f[k] = v end
    function f:getID() return self.id end
    function f:getDisplayName() return self.name end
    function f:isCookable() return true end
    function f:isBurnt() return self.burnt end
    function f:isCooked() return self.cooked end
    function f:getCookingTime() return self.cooking end
    function f:getMinutesToCook() return self.cook end
    function f:getMinutesToBurn() return self.burn end
    function f:getHeat() return self.heat end
    function f:isBadInMicrowave() return self.bad == true end
    return f
end
local spot = 0
local beside = true
local lastX = 10
local function appliance(kind, items, shared)
    -- Each in its own place, unless it shares a square with another.
    spot = spot + 1
    local x = shared and shared.x or 10 + spot
    lastX = x
    local square = shared or {x = x, y = 10, objects = {}}
    function square:getObjects() return list(self.objects) end
    function square:isAdjacentTo() return true end
    function square:getX() return self.x end
    function square:getY() return self.y end
    function square:getZ() return 0 end
    -- Under 2 tiles from the survivor while "beside", else 5.
    function square:DistToProper() return beside and 1 or 5 end
    local container = {items = items, powered = true}
    function container:getType() return kind end
    function container:getItems() return list(self.items) end
    function container:isPowered() return self.powered end
    local stove = {kind = "IsoStove", on = false, temperature = 0, timer = 0, square = square, container = container}
    function stove:getContainer() return self.container end
    function stove:getSquare() return self.square end
    function stove:getX() return x end
    function stove:getY() return 10 end
    function stove:getZ() return 0 end
    function stove:Activated() return self.on end
    function stove:getMaxTemperature() return self.temperature end
    function stove:setMaxTemperature(value) self.temperature = value end
    function stove:setTimer(value) self.timer = value end
    function stove:sync() end
    stove.modData = {}
    function stove:getModData() return self.modData end
    function stove:transmitModData() self.transmitted = (self.transmitted or 0) + 1 end
    square.objects[#square.objects + 1] = stove
    return stove
end
local player = {inventory = {room = true}}
function player:getUsername() return "me" end
function player:getInventory() return self.inventory end
function player.inventory:hasRoomFor() return self.room end
function player:isLocalPlayer() return true end
function player:getPlayerNum() return 0 end
-- Where the survivor stands: on the square of the appliance made last while "beside", five tiles off when not.
local near = {isAdjacentTo = function() return beside end, canReachTo = function() return beside end,
    getX = function() return beside and lastX or lastX + 5 end, getY = function() return 10 end, getZ = function() return 0 end}
-- Tiles around an appliance, free and reaching it unless walls say otherwise.
local walls = false
function getCell() return {getGridSquare = function(_, x, y, z)
    return {getX = function() return x end, getY = function() return y end, getZ = function() return z end,
        isFree = function() return not walls end, canReachTo = function() return not walls end}
end} end
ISWalkToTimedAction = {new = function(_, _, tile) return {walk = tile} end}
function player:getCurrentSquare() return near end
function player:DistTo() return 1 end

do
    -- The knobs are the game's: read from its windows, sorted.
    local temps, timers = Autocook.knobs("oven")
    assert(table.concat(temps, ",") == "0,50,100,150,200,250,300" and timers[#timers] == 120)
    temps = Autocook.knobs("microwave")
    assert(table.concat(temps, ",") == "50,70,90,110,130", table.concat(temps, ","))
end
print("PASS the knob values come from the game's own settings windows")

do
    -- An oven at 300: heat 4, but food never above 3, so 2 a minute. A chicken
    -- leg (30 to cook, 60 to burn) and a steak (50, 70): the steak decides,
    -- 50 / 2 = 25 minutes; the first burn is the leg's, 60 / 2 = 30. The oven's
    -- timer only rings: the first setting from 25 is 25.
    local oven = appliance("stove", {food("Chicken Leg", 30, 60), food("Steak", 50, 70)})
    local plan = Autocook.plan(player, oven)
    assert(plan.kind == "oven" and plan.temperature == 300 and plan.ready == 25 and plan.burns == 30 and plan.allCook and plan.timer == 25)
    -- A microwave at 130: heat 2.3, 2.3 / 1.5 a minute: the leg in 30 / 1.533 = 19.6, burning
    -- at 39.1. It stops at its timer and warms up first, so: the longest setting before 39, 30.
    local microwave = appliance("microwave", {food("Chicken Leg", 30, 60)})
    plan = Autocook.plan(player, microwave)
    assert(plan.kind == "microwave" and plan.temperature == 130 and plan.timer == 30 and math.abs(plan.ready - 30 / (2.3 / 1.5)) < 1e-6)
    -- Never with metal inside a microwave; never unpowered; nothing to cook, nothing planned.
    table.insert(microwave.container.items, {kind = "Normal", metal = true})
    local none, why = Autocook.plan(player, microwave)
    assert(none == nil and why:find("metal", 1, true))
    oven.container.powered = false
    assert(Autocook.plan(player, oven) == nil)
    assert(select(2, Autocook.plan(player, appliance("stove", {}))):find("Nothing inside", 1, true))
end
print("PASS the plan: the hottest setting, ready when the slowest is cooked, a timer that is only a safety net")

do
    -- Start: alone on its square, switched on by the game's own command with the plan's settings.
    local leg, steak = food("Chicken Leg", 30, 60), food("Steak", 50, 70)
    local oven = appliance("stove", {leg, steak})
    commands, queued, said = {}, {}, {}
    assert(Autocook.start(player, oven))
    assert(#commands == 1 and commands[1].command == "setOvenParamsAndToggle" and commands[1].args.maxTemperature == 300 and commands[1].args.timer == 25 * 60)
    -- Not on yet (the switch lands a moment later): still watched.
    Autocook.onPlayerUpdate(player)
    assert(Autocook.watching(oven), "waits for the switch to land")
    oven.on = true
    -- At full heat: 2 a minute. The leg cooks first and comes out at once: in the
    -- heat left after the oven is off it would keep cooking and burn.
    leg.heat, steak.heat = 3, 3
    worldHours = worldHours + 0.25; leg.cooking, steak.cooking, leg.cooked = 31, 31, true; now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#queued == 1 and queued[1].transfer == leg and oven.on, "the leg out, the steak still cooking")
    -- The steak cooked: out too, and the oven off (its command again, now switching off).
    worldHours = worldHours + 0.2; steak.cooking, steak.cooked = 50, true; leg.cooking = 31; now = now + 11000
    oven.container.items = {steak}
    Autocook.onPlayerUpdate(player)
    assert(queued[#queued].transfer == steak and #commands == 2, "the steak out and the oven switched off")
    oven.on, oven.container.items = false, {}
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(not Autocook.watching(oven) and said[#said]:find("everything is cooked", 1, true), said[#said])
end
print("PASS each item comes out once cooked, and the oven goes off once nothing uncooked is left")

do
    -- On fast-forward in single player, back to normal speed as the end nears.
    local pie = food("Pie", 20, 40, {heat = 3})
    local oven = appliance("stove", {pie})
    oven.on, speed, said, commands = true, 4, {}, {}
    Autocook.guard(player, oven)
    assert(Autocook.watching(oven), "the player switched it on with food inside: guarded")
    pie.cooking = 18
    now, worldHours = now + 1000, worldHours + 0.1
    Autocook.onPlayerUpdate(player)
    assert(speed == 1 and said[#said]:find("normal speed", 1, true), "two cooking minutes from done: normal speed")
    -- Still warming up (no pace yet): not near, so the speed is left alone.
    Autocook.stop(player, oven, "test")
    local cold = food("Stew", 40, 80, {heat = 1})
    local other = appliance("stove", {cold})
    other.on, speed = true, 4
    Autocook.guard(player, other)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(speed == 4, "a cold pot is not about to be done")
    Autocook.stop(player, other, "test")
    -- The guard is a setting.
    guardOn = false
    local third = appliance("stove", {food("Bread", 10, 30)})
    third.on = true
    Autocook.guard(player, third)
    assert(not Autocook.watching(third))
    guardOn = true
end
print("PASS the guard watches stoves the player turns on, and fast-forward eases off near the end")

do
    -- Out of reach and busy: the player is told to take the food out, once.
    local leg = food("Chicken Leg", 30, 60, {heat = 3, cooking = 29})
    local oven = appliance("stove", {leg})
    oven.on, queued, said = true, {{busy = true}}, {}
    player.DistTo, beside = function() return 30 end, false
    Autocook.guard(player, oven)
    leg.cooking, leg.cooked = 31, true
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    local told = 0
    for _, text in ipairs(said) do if text:find("Take the food out", 1, true) then told = told + 1 end end
    assert(told == 1, "told once")
    player.DistTo, beside = function() return 1 end, true
    Autocook.stop(player, oven, "test")
end
print("PASS out of reach, the player is told to take the food out")

do
    -- A cooked leg that cannot come out (far away, busy) and will burn in a minute,
    -- while a steak still cooks: the oven goes off anyway, the leg is said by name,
    -- and the watch stays on while the food is still hot.
    local leg = food("Chicken Leg", 30, 60, {heat = 3, cooking = 58, cooked = true})
    local steak = food("Steak", 50, 70, {heat = 3, cooking = 10})
    local oven = appliance("stove", {leg, steak})
    oven.on, queued, said, commands = true, {{busy = true}}, {}, {}
    player.DistTo, beside = function() return 30 end, false
    Autocook.guard(player, oven)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#commands == 1 and commands[1].command == "setOvenParamsAndToggle", "switched off to save the leg")
    assert(said[#said]:find("before the Chicken Leg burns", 1, true), said[#said])
    oven.on = false
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(Autocook.watching(oven) and #commands == 1, "still hot: still watched, and not switched back on")
    -- Cooled down: nothing cooks any more, the watch ends.
    leg.heat, steak.heat = 1, 1
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(not Autocook.watching(oven))
    player.DistTo, beside, queued = function() return 1 end, true, {}
end
print("PASS cooked food that cannot come out: the appliance goes off before it burns")

do
    -- The player switches the oven off with a steak nearly cooked: it cooks on in the
    -- heat left, so the watch stays, takes it out once cooked, and ends once cool.
    local steak = food("Steak", 50, 70, {heat = 3, cooking = 48})
    local oven = appliance("stove", {steak})
    oven.on, queued, said, commands = true, {}, {}, {}
    Autocook.guard(player, oven)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    oven.on = false
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(Autocook.watching(oven), "hot food in a switched-off oven is still watched")
    steak.cooking, steak.cooked = 50, true
    now, worldHours = now + 1000, worldHours + 0.05
    Autocook.onPlayerUpdate(player)
    assert(#queued == 1 and queued[1].transfer == steak and #commands == 0, "out once cooked; nothing switched " .. #queued .. " " .. #commands .. " " .. table.concat(said, "/"))
    oven.container.items, steak.heat = {}, 1
    now = now + 11000
    Autocook.onPlayerUpdate(player)
    assert(not Autocook.watching(oven))
end
print("PASS switched off with food still hot: watched until it is out or cool")

do
    -- Started, but the appliance never came on: after the wait, the watch ends.
    local oven = appliance("stove", {food("Bread", 10, 30)})
    commands = {}
    assert(Autocook.start(player, oven) and Autocook.watching(oven))
    now = now + 31000
    Autocook.onPlayerUpdate(player)
    assert(not Autocook.watching(oven), "never switched on: not watched for ever")
    -- An oven and a microwave on one square are two appliances.
    local oven2 = appliance("stove", {food("Pie", 20, 40)})
    local microwave = appliance("microwave", {food("Soup", 10, 30)}, oven2.square)
    oven2.on, microwave.on = true, true
    Autocook.guard(player, oven2)
    assert(Autocook.watching(oven2) and not Autocook.watching(microwave), "watching the oven is not watching the microwave")
    Autocook.guard(player, microwave)
    Autocook.stop(player, oven2, "test")
    assert(not Autocook.watching(oven2) and Autocook.watching(microwave))
    Autocook.stop(player, microwave, "test")
end
print("PASS a watch that never starts ends, and appliances sharing a square are told apart")

do
    -- Multiplayer: the switch is a toggle, so one watcher per appliance, marked on it. (A client has the game's safehouse rules:
    -- this is no safehouse.)
    SafeHouse = {isSafehouseAllowInteract = function() return true end, isSafehouseAllowLoot = function() return true end}
    isClient = function() return true end
    local oven = appliance("stove", {food("Pie", 20, 40)})
    oven.modData.secondNatureCookBy, oven.modData.secondNatureCookAt = "alice", worldHours * 60 - 5
    local none, why = Autocook.plan(player, oven)
    assert(none == nil and why:find("Someone else", 1, true), why)
    oven.on = true
    Autocook.guard(player, oven)
    assert(not Autocook.watching(oven), "not guarded while another player watches it")
    -- An old mark (no longer kept fresh) is free to take; taking it marks it as ours.
    oven.modData.secondNatureCookAt = worldHours * 60 - 20
    commands = {}
    assert(Autocook.start(player, oven))
    assert(oven.modData.secondNatureCookBy == "me" and oven.transmitted >= 1)
    Autocook.stop(player, oven, "test")
    assert(oven.modData.secondNatureCookBy == nil, "the mark goes with the watch")
    isClient = function() return false end
end
print("PASS in multiplayer one player watches an appliance")

do
    -- The game's own switches: the power toggle and the settings window's OK.
    function ISToggleStoveAction.perform(self) self.object.on = not self.object.on end
    ISOvenUI.onClick = function() end
    Autocook.hookManual()
    local oven = appliance("stove", {food("Pie", 20, 40)})
    ISToggleStoveAction.perform({object = oven, character = player})
    Autocook.onPlayerUpdate(player)
    assert(Autocook.watching(oven), "switched on by the player's toggle: guarded")
    Autocook.stop(player, oven, "test")
    local other = appliance("stove", {food("Stew", 40, 80)})
    ISOvenUI.onClick({oven = other, character = player}, {internal = "OK"})
    other.on = true
    Autocook.onPlayerUpdate(player)
    assert(Autocook.watching(other), "switched on from the settings window: guarded")
    Autocook.stop(player, other, "test")
end
print("PASS the guard hooks the game's own power toggle and settings window")

do
    -- Leftovers being warmed: the guard leaves an oven of only cooked food alone,
    -- Autocook says so, and beside a raw steak the cooked stew stays in to warm.
    local stew = food("Stew", 20, 120, {heat = 3, cooking = 25, cooked = true})
    local oven = appliance("stove", {stew})
    oven.on = true
    Autocook.guard(player, oven)
    assert(not Autocook.watching(oven), "warming leftovers is not cooking")
    assert(select(2, Autocook.plan(player, oven)):find("cooked already", 1, true))
    local steak = food("Steak", 50, 70, {heat = 3, cooking = 40})
    oven.container.items = {stew, steak}
    queued, commands, said = {}, {}, {}
    Autocook.guard(player, oven)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#queued == 0 and #commands == 0, "the stew stays in; the steak still cooks")
    steak.cooking, steak.cooked = 50, true
    now, worldHours = now + 1000, worldHours + 0.05
    Autocook.onPlayerUpdate(player)
    assert(#queued == 1 and queued[1].transfer == steak and #commands == 1, "the steak out, the oven off, the stew left warm " .. #queued .. "/" .. #commands .. " " .. table.concat(said, "/"))
    -- The off switch is a toggle: never sent twice while it has not landed.
    now = now + 6000
    Autocook.onPlayerUpdate(player)
    assert(#commands == 1, "no second toggle")
    now = now + 30000
    Autocook.onPlayerUpdate(player)
    assert(said[#said]:find("did not switch", 1, true), said[#said])
    Autocook.stop(player, oven, "test")
end
print("PASS leftovers stay in to warm, and the off switch is sent once")

do
    -- A microwave with something about to burn: its shortest setting, never its longest.
    local edge = food("Burrito", 10.4, 10.5, {cooking = 10.3})
    local raw = food("Soup", 30, 60)
    local plan = Autocook.plan(player, appliance("microwave", {edge, raw}))
    assert(plan.timer == 1, "the shortest setting, not an hour: " .. plan.timer)
    -- A leftover already cooked comes out before it burns: it does not cut the soup's timer.
    local warm = food("Stew", 10, 11, {cooking = 10.5, cooked = true})
    plan = Autocook.plan(player, appliance("microwave", {warm, food("Soup", 30, 60)}))
    assert(plan.timer == 30, "the soup's own timer: " .. plan.timer)
    -- Its timer stopped it with the soup still raw: said, by name.
    local microwave = appliance("microwave", {food("Soup", 30, 60, {heat = 2, cooking = 20})})
    microwave.on, said = true, {}
    Autocook.guard(player, microwave)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    microwave.on, microwave.container.items[1].heat = false, 1
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(not Autocook.watching(microwave) and said[#said]:find("Soup not cooked yet", 1, true), said[#said])
end
print("PASS a microwave never runs long, and stopping early is said")

do
    -- Water boiling beside the food: the food is done, the stove stays on for the pot.
    local pie = food("Pie", 20, 40, {heat = 3, cooking = 15})
    local pot = {kind = "Normal", getFluidContainer = function() return {isEmpty = function() return false end} end}
    function pot:getID() return 999 end
    local oven = appliance("stove", {pie, pot})
    oven.on, queued, commands, said = true, {}, {}, {}
    Autocook.guard(player, oven)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    pie.cooking, pie.cooked = 20, true
    oven.container.items = {pot}
    now = now + 11000
    Autocook.onPlayerUpdate(player)
    assert(#commands == 0 and said[#said]:find("stays on for the water", 1, true) and not Autocook.watching(oven))
end
print("PASS a pot of water keeps the stove on")

do
    -- Taking out: never while zombies are on the survivor, never if the walk is
    -- impossible, and in multiplayer never what someone else put in later.
    local leg = food("Chicken Leg", 30, 60, {heat = 3, cooking = 29})
    local oven = appliance("stove", {leg})
    oven.on, queued = true, {}
    Autocook.guard(player, oven)
    leg.cooking, leg.cooked = 31, true
    player.getStats = function() return {getNumChasingZombies = function() return 1 end} end
    player.isOnFire = function() return false end
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#queued == 0, "zombies after the survivor: hands off")
    player.getStats = nil
    beside, player.DistTo = false, function() return 5 end
    walls = true
    now = now + 11000
    Autocook.onPlayerUpdate(player)
    assert(#queued == 0, "no way to walk there: nothing taken from afar")
    walls, beside, player.DistTo = false, true, function() return 1 end
    Autocook.stop(player, oven, "test")
    isClient = function() return false end
    -- Multiplayer: an egg another player put in later is not taken.
    isClient = function() return true end
    local steak = food("Steak", 50, 70, {heat = 3, cooking = 40})
    local shared = appliance("stove", {steak})
    shared.on, queued = true, {}
    Autocook.guard(player, shared)
    local theirs = food("Egg", 5, 30, {heat = 3, cooking = 6, cooked = true})
    table.insert(shared.container.items, theirs)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    for _, action in ipairs(queued) do assert(action.transfer ~= theirs, "someone else's egg stays") end
    Autocook.stop(player, shared, "test")
    isClient = function() return false end
    -- Start that cannot switch it (sharing its square, too far): said, not watched.
    local first = appliance("stove", {food("Bread", 10, 30)})
    local second = appliance("stove", {food("Bun", 10, 30)}, first.square)
    player.DistTo, said = function() return 30 end, {}
    assert(not Autocook.start(player, second) and not Autocook.watching(second) and said[#said]:find("switch the oven on", 1, true))
    player.DistTo = function() return 1 end
end
print("PASS taking food out is safe, and a start that cannot switch is said")

do
    -- A pot of water keeps the stove on, but a leftover warming beside it is still
    -- watched and comes out before it burns; then the watch ends, the stove still on.
    local stew = food("Stew", 20, 90, {heat = 3, cooking = 25, cooked = true})
    local pie = food("Pie", 20, 40, {heat = 3, cooking = 15})
    local pot = {kind = "Normal", getFluidContainer = function() return {isEmpty = function() return false end} end}
    function pot:getID() return 998 end
    local oven = appliance("stove", {stew, pie, pot})
    oven.on, queued, commands = true, {}, {}
    Autocook.guard(player, oven)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    pie.cooking, pie.cooked = 20, true
    now, worldHours = now + 1000, worldHours + 0.02
    Autocook.onPlayerUpdate(player)
    oven.container.items = {stew, pot}
    now = now + 11000
    Autocook.onPlayerUpdate(player)
    assert(Autocook.watching(oven), "the stew is still inside: still watched")
    stew.cooking = 88
    now, worldHours = now + 1000, worldHours + 0.02
    Autocook.onPlayerUpdate(player)
    assert(queued[#queued].transfer == stew, "the stew out before it burns")
    oven.container.items = {pot}
    now = now + 11000
    Autocook.onPlayerUpdate(player)
    assert(not Autocook.watching(oven) and #commands == 0, "done, and the stove left on for the water")
end
print("PASS a leftover beside a pot of water is still taken out before it burns")

do
    -- One item on its way out does not cover another that cannot come out: a roast
    -- too heavy to carry, a minute from burning, switches the oven off.
    local bun = food("Bun", 10, 40, {heat = 3, cooking = 9})
    local roast = food("Roast", 30, 32, {heat = 3, cooking = 29, heavy = true})
    local raw = food("Potato", 60, 90, {heat = 3, cooking = 10})
    local oven = appliance("stove", {bun, roast, raw})
    oven.on, queued, commands, said = true, {}, {}, {}
    player.inventory.hasRoomFor = function(_, _, item) return not item.heavy end
    Autocook.guard(player, oven)
    bun.cooking, bun.cooked, roast.cooking, roast.cooked = 11, true, 31, true
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#queued == 1 and queued[1].transfer == bun, "the bun comes out")
    assert(#commands == 1 and said[#said]:find("before the Roast burns", 1, true), "and the oven goes off for the roast")
    player.inventory.hasRoomFor = function(self) return self.room end
    Autocook.stop(player, oven, "test")
end
print("PASS each item that cannot come out is protected on its own")

do
    -- Two players started at once and each sees the other's mark: the name that sorts
    -- first keeps watching, the same answer on both clients.
    isClient = function() return true end
    local oven = appliance("stove", {food("Pie", 20, 40, {heat = 3})})
    oven.on, commands, said = true, {}, {}
    Autocook.guard(player, oven)
    assert(Autocook.watching(oven) and oven.modData.secondNatureCookBy == "me")
    oven.modData.secondNatureCookBy, oven.modData.secondNatureCookAt = "zed", worldHours * 60
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(Autocook.watching(oven) and oven.modData.secondNatureCookBy == "me", "\"me\" sorts before \"zed\": keeps it, marks it again")
    oven.modData.secondNatureCookBy, oven.modData.secondNatureCookAt = "alice", worldHours * 60
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(not Autocook.watching(oven) and #commands == 0 and oven.modData.secondNatureCookBy == "alice", "yields to alice, switch untouched")
    isClient = function() return false end
end
print("PASS of two players who started together, one yields")

do
    -- Sharing its square, it is switched by walking over; with the food's take-out
    -- queued first, the switch waits for the next look instead of being given up.
    local first = appliance("stove", {})
    local steak = food("Steak", 50, 70, {heat = 3, cooking = 45})
    local second = appliance("stove", {steak}, first.square)
    second.on, queued, commands, said = true, {}, {}, {}
    Autocook.guard(player, second)
    steak.cooking, steak.cooked = 50, true
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#queued == 1 and queued[1].transfer == steak, "the steak on its way out first")
    queued, second.container.items = {}, {}
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#queued == 1 and queued[1].toggle == second, "then the walk to switch it off")
    Autocook.stop(player, second, "test")
end
print("PASS a switch that has to wait is tried again, not given up")

do
    -- Taking food out of a running microwave switches it off (the game's transfer does):
    -- once it is out, the microwave goes back on for the raw food left, set for it.
    local warm = food("Stew", 10, 30, {heat = 2, cooking = 25, cooked = true})
    local leg = food("Chicken Leg", 30, 60, {heat = 2, cooking = 12})
    local microwave = appliance("microwave", {warm, leg})
    microwave.on, queued, commands, said = true, {}, {}, {}
    -- As in the game: on an empty queue the transfer starts at once, and its start
    -- switches the microwave off.
    local add = ISTimedActionQueue.add
    ISTimedActionQueue.add = function(action)
        if action.transfer and action.from:getType() == "microwave" then microwave.on = false end
        add(action)
    end
    Autocook.guard(player, microwave)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    ISTimedActionQueue.add = add
    assert(#queued == 1 and queued[1].transfer == warm and not microwave.on, "the stew out before it burns; the microwave off")
    microwave.container.items = {leg}
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#commands == 1 and commands[1].command == "setOvenParamsAndToggle" and commands[1].args.maxTemperature == 130,
        "back on, at the hottest setting")
    assert(Autocook.watching(microwave) and said[#said]:find("back on for the rest", 1, true))
    -- The leg cooked: its take-out switches the microwave off, so no toggle (it would turn it back on).
    microwave.on = true
    leg.cooking, leg.cooked = 30, true
    ISTimedActionQueue.add = function(action)
        if action.transfer and action.from:getType() == "microwave" then microwave.on = false end
        add(action)
    end
    queued = {}
    now = now + 31000
    Autocook.onPlayerUpdate(player)
    ISTimedActionQueue.add = add
    assert(queued[#queued].transfer == leg and #commands == 1, "taken out, and no second toggle: " .. #commands)
    microwave.container.items, leg.heat = {}, 1
    now = now + 11000
    Autocook.onPlayerUpdate(player)
    assert(not Autocook.watching(microwave) and said[#said] == "Autocook: everything is cooked.", said[#said])
end
print("PASS a microwave switched off by a take-out goes back on for the rest")

do
    -- While the survivor walks over for one item, another that could not be carried
    -- anyway, about to burn, still switches the oven off.
    local bun = food("Bun", 10, 40, {heat = 3, cooking = 9})
    local roast = food("Roast", 30, 32, {heat = 3, cooking = 20, heavy = true})
    local raw = food("Potato", 60, 90, {heat = 3, cooking = 10})
    local oven = appliance("stove", {bun, roast, raw})
    oven.on, queued, commands, said = true, {}, {}, {}
    beside = false
    Autocook.guard(player, oven)
    bun.cooking, bun.cooked = 11, true
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(queued[1].walk and queued[2].transfer == bun and #commands == 0, "walking over for the bun")
    player.inventory.hasRoomFor = function(_, _, item) return not item.heavy end
    roast.cooking, roast.cooked = 31, true
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#commands == 1 and said[#said]:find("before the Roast burns", 1, true), "the roast protected while the walk is on")
    player.inventory.hasRoomFor = function(self) return self.room end
    beside = true
    Autocook.stop(player, oven, "test")
end
print("PASS a walk under way does not hide food that cannot come out")

do
    -- A microwave sharing its square: the restart waits while the survivor is busy,
    -- then is set to the new plan (130) before the walk to switch it.
    local other = appliance("stove", {})
    local warm = food("Stew", 10, 30, {heat = 2, cooking = 25, cooked = true})
    local leg = food("Chicken Leg", 30, 60, {heat = 2, cooking = 12})
    local microwave = appliance("microwave", {warm, leg}, other.square)
    microwave.on, microwave.temperature, queued, commands, said = true, 70, {}, {}, {}
    local add = ISTimedActionQueue.add
    ISTimedActionQueue.add = function(action)
        if action.transfer and action.from:getType() == "microwave" then microwave.on = false end
        add(action)
    end
    Autocook.guard(player, microwave)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    ISTimedActionQueue.add = add
    assert(queued[1].transfer == warm and not microwave.on)
    -- Still busy (the transfer queued): no walk to the switch yet, and the restart is kept.
    microwave.container.items = {leg}
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#queued == 1 and Autocook.watching(microwave), "busy: waits")
    queued = {}
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(queued[1] and queued[1].toggle == microwave and microwave.temperature == 130, "then set to 130 and switched")
    Autocook.stop(player, microwave, "test")
end
print("PASS a microwave restart waits while busy and keeps its new settings")

do
    -- Close, but behind a wall (not reachable from here): never taken through it; the
    -- survivor walks to a tile beside it that reaches it. Busy with something else
    -- beside it: the food counts as unable to come out.
    local leg = food("Chicken Leg", 30, 60, {heat = 3, cooking = 29})
    local oven = appliance("stove", {leg})
    oven.on, queued = true, {}
    near.canReachTo = function() return false end
    Autocook.guard(player, oven)
    leg.cooking, leg.cooked = 31, true
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(queued[1] and queued[1].walk and queued[2].transfer == leg, "walks round, then takes it")
    -- The game walks no one on fast-forward: back to normal speed for the walk.
    near.canReachTo, queued, speed = function() return false end, {}, 4
    leg.cooked, leg.cooking = false, 29
    Autocook.stop(player, oven, "test")
    Autocook.guard(player, oven)
    leg.cooking, leg.cooked = 31, true
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(speed == 1 and queued[1].walk, "normal speed, then the walk")
    near.canReachTo = function() return beside end
    Autocook.stop(player, oven, "test")
    local pie = food("Pie", 20, 22, {heat = 3, cooking = 19})
    local busy = appliance("stove", {pie, food("Stew", 60, 90, {heat = 3})})
    busy.on, queued, commands, said = true, {{reading = true}}, {}, {}
    Autocook.guard(player, busy)
    pie.cooking, pie.cooked = 21, true
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#queued == 1 and #commands == 1, "busy reading: the oven goes off rather than the pie wait behind it")
    Autocook.stop(player, busy, "test")
    queued = {}
end
print("PASS never through a wall, and never behind another action")

do
    -- A take-out that never happens (no path there: the game drops the walk at once)
    -- counts, ten seconds on, as food that cannot come out: the oven goes off.
    local leg = food("Chicken Leg", 30, 60, {heat = 3, cooking = 29})
    local raw = food("Potato", 60, 90, {heat = 3, cooking = 10})
    local oven = appliance("stove", {leg, raw})
    oven.on, queued, commands, said = true, {}, {}, {}
    Autocook.guard(player, oven)
    leg.cooking, leg.cooked = 50, true
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(queued[1].transfer == leg and #commands == 0, "tried")
    queued = {}
    now = now + 11000
    Autocook.onPlayerUpdate(player)
    assert(#commands == 1 and said[#said]:find("before the Chicken Leg burns", 1, true), "still inside: the oven off")
    Autocook.stop(player, oven, "test")
end
print("PASS a take-out that never happens switches the appliance off")

do
    -- A microwave switched off for safety (the leftover could not come out) stays off:
    -- no restart while the leftover is still inside.
    local warm = food("Stew", 10, 30, {heat = 2, cooking = 25, cooked = true})
    local leg = food("Chicken Leg", 30, 60, {heat = 2, cooking = 12})
    local microwave = appliance("microwave", {warm, leg})
    microwave.on, queued, commands, said = true, {}, {}, {}
    Autocook.guard(player, microwave)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(queued[1].transfer == warm, "tried")
    queued = {}
    now = now + 11000
    Autocook.onPlayerUpdate(player)
    assert(#commands == 1, "off for safety")
    microwave.on, warm.heat, leg.heat = false, 2, 2
    for _ = 1, 3 do now = now + 11000; Autocook.onPlayerUpdate(player) end
    assert(#commands == 1, "and not switched back on: " .. #commands)
    Autocook.stop(player, microwave, "test")
end
print("PASS a microwave switched off for safety stays off")

do
    -- One dish taken out a moment ago (its transfer done), then the survivor starts
    -- reading: a second dish about to burn does not wait behind the book.
    local bun = food("Bun", 10, 40, {heat = 3, cooking = 9})
    local pie = food("Pie", 20, 30, {heat = 3, cooking = 15})
    local raw = food("Potato", 60, 90, {heat = 3, cooking = 10})
    local oven = appliance("stove", {bun, pie, raw})
    oven.on, queued, commands, said = true, {}, {}, {}
    Autocook.guard(player, oven)
    bun.cooking, bun.cooked = 11, true
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(queued[1].transfer == bun)
    oven.container.items, queued = {pie, raw}, {{reading = true}}
    pie.cooking, pie.cooked = 29, true
    now = now + 2000
    Autocook.onPlayerUpdate(player)
    assert(#queued == 1 and #commands == 1, "the pie not queued behind the book; the oven off")
    Autocook.stop(player, oven, "test")
    queued = {}
end
print("PASS a finished take-out does not hide another action in the queue")

do
    -- The leftover's take-out was cancelled and it burnt inside: no restart, it is still in.
    local warm = food("Stew", 10, 30, {heat = 2, cooking = 25, cooked = true})
    local leg = food("Chicken Leg", 30, 60, {heat = 2, cooking = 12})
    local microwave = appliance("microwave", {warm, leg})
    microwave.on, queued, commands = true, {}, {}
    local add = ISTimedActionQueue.add
    ISTimedActionQueue.add = function(action)
        if action.transfer and action.from:getType() == "microwave" then microwave.on = false end
        add(action)
    end
    Autocook.guard(player, microwave)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    ISTimedActionQueue.add = add
    queued, warm.burnt = {}, true
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#commands == 0, "the burnt stew is still inside: no restart")
    Autocook.stop(player, microwave, "test")
end
print("PASS a burnt item still inside stops a microwave restart")

do
    -- A long walk round to the appliance: still queued after 10 seconds, so not a
    -- failure, and the microwave is neither switched off for safety nor left off.
    local warm = food("Stew", 10, 30, {heat = 2, cooking = 12, cooked = true})
    local leg = food("Chicken Leg", 30, 60, {heat = 2, cooking = 12})
    local microwave = appliance("microwave", {warm, leg})
    microwave.on, queued, commands, said = true, {}, {}, {}
    near.canReachTo = function() return false end
    Autocook.guard(player, microwave)
    warm.cooking = 20
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(queued[1].walk and queued[2].transfer == warm, "walking round")
    now = now + 11000
    Autocook.onPlayerUpdate(player)
    assert(#commands == 0, "still on its way: no safety switch-off")
    -- Arrived: the transfer starts (the microwave off), the stew leaves, the microwave back on.
    microwave.on, microwave.container.items, queued = false, {leg}, {}
    near.canReachTo = function() return beside end
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    assert(#commands == 1 and said[#said]:find("back on for the rest", 1, true), "restarted: " .. #commands)
    microwave.on = true
    Autocook.stop(player, microwave, "test")
end
print("PASS a long walk is not a failed take-out")
print("Autocook PASS")
