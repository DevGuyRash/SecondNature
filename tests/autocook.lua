-- Autocook: set an oven or microwave from the game's own knobs, watch every
-- item, take each out once cooked, and switch off once nothing uncooked is
-- left. Expected values are worked by hand from the game's cooking rules:
-- cooking time grows by heat / 1.5 a minute, food heats to at most 3, and a
-- setting's heat is (temperature + 100) / 100.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
for _, name in ipairs({"AutoMindful/Kitchen", "AutoMindful/Log", "AutoMindful/Storage"}) do package.loaded[name] = nil end
local now, worldHours, speed = 1000, 100, 1
function getTimestampMs() return now end
function getGameTime() return {getWorldAgeHours = function() return worldHours end} end
function getGameSpeed() return speed end
function setGameSpeed(value) speed = value end
function isClient() return false end
function instanceof(value, kind) return type(value) == "table" and value.kind == kind end
UIFont = {Small = 1}
function getTextManager() return {getFontHeight = function() return 16 end, MeasureStringX = function(_, _, t) return #t * 7 end} end
package.loaded["AutoMindful/Kitchen"] = {metal = function(item) return item.metal == true end}
local logged = {}
package.loaded["AutoMindful/Log"] = {event = function(_, name) logged[#logged + 1] = name end, error = function(_, _, failure) error(failure) end}
package.loaded["AutoMindful/Storage"] = {permitted = function() return true end}
local guardOn = true
package.loaded["AutoMindful/Options"] = {autocookGuard = function() return guardOn end}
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
ISInventoryTransferUtil = {newInventoryTransferAction = function(_, item, from, to) return {transfer = item, from = from, to = to} end}
ISToggleStoveAction = {new = function(_, _, stove) return {toggle = stove} end}
luautils = {walkAdj = function() return true end}

local Autocook = require "AutoMindful/Autocook"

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
local function appliance(kind, items)
    -- Each in its own place: an appliance is known by where it stands.
    spot = spot + 1
    local x = 10 + spot
    local square = {x = x, y = 10, objects = {}}
    function square:getObjects() return list(self.objects) end
    function square:isAdjacentTo() return true end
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
    square.objects = {stove}
    return stove
end
local player = {inventory = {room = true}}
function player:getInventory() return self.inventory end
function player.inventory:hasRoomFor() return self.room end
function player:isLocalPlayer() return true end
local beside = true
local near = {isAdjacentTo = function() return beside end}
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
    local leg = food("Chicken Leg", 30, 60, {heat = 3, cooking = 31, cooked = true})
    local oven = appliance("stove", {leg})
    oven.on, queued, said = true, {{busy = true}}, {}
    player.DistTo, beside = function() return 30 end, false
    Autocook.guard(player, oven)
    now = now + 1000
    Autocook.onPlayerUpdate(player)
    local told = 0
    for _, text in ipairs(said) do if text:find("Take the food out", 1, true) then told = told + 1 end end
    assert(told == 1, "told once")
    player.DistTo, beside = function() return 1 end, true
end
print("PASS out of reach, the player is told to take the food out")
print("Autocook PASS")
