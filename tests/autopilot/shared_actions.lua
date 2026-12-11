-- The timed actions Second Nature adds for doors and cars (common/media/lua/shared/SecondNature/Actions.lua), against
-- the game's own, whose Lua is copied here as it ships (Build 42.22.2, media/lua/shared):
--   TimedActions/ISOpenCloseDoor.lua:30            complete: self.item:ToggleDoor(self.character)  (a toggle)
--   Vehicles/TimedActions/ISOpenVehicleDoor.lua:61 complete: opens when not locked; then, for a car never entered, the
--                                                  alarm sounds when the key is neither in the pack nor in the ignition
--   Vehicles/TimedActions/ISUnlockVehicleDoor.lua  complete: toggleLockedDoor(part, character, false)
-- and the server's way of building an action (zombie.core.NetTimedAction.parse): the global named by the class's Type,
-- its own `new` (parameters read by name from the instance), then `complete`. What the stock completions do with a
-- door shut meanwhile or a key gone meanwhile is the "before" these tests keep.
local function loadShared(name)
    if loadSharedLua then return loadSharedLua(name) end
    return assert(loadfile("mods/SecondNature/common/media/lua/shared/" .. name))()
end

-- The game's own files where they can be read (the installed game's media folder: argument 1 of a plain run, the
-- reference of the installed interpreter), else the copies below.
local function upstream(rel)
    if loadUpstream then loadUpstream("shared/" .. rel); return true end
    if arg and arg[1] then dofile(arg[1] .. "/lua/shared/" .. rel); return true end
    return false
end
local alarms = 0
triggerEvent = function() end
for _, name in ipairs({"ISBaseObject", "TimedActions/ISBaseTimedAction"}) do package.loaded[name] = true end
local real = upstream("ISBaseObject.lua") and upstream("TimedActions/ISBaseTimedAction.lua")
    and upstream("TimedActions/ISOpenCloseDoor.lua") and upstream("Vehicles/TimedActions/ISOpenVehicleDoor.lua")
    and upstream("Vehicles/TimedActions/ISUnlockVehicleDoor.lua")
if not real then
ISBaseObject = {Type = "ISBaseObject"}
function ISBaseObject:derive(type)
    local o = {}
    setmetatable(o, self)
    self.__index = self
    o.Type = type
    o.SuperType = self
    return o
end
ISBaseTimedAction = ISBaseObject:derive("ISBaseTimedAction")
function ISBaseTimedAction:new(character)
    local o = {}
    setmetatable(o, self)
    self.__index = self
    o.character = character
    return o
end

ISOpenCloseDoor = ISBaseTimedAction:derive("ISOpenCloseDoor")
function ISOpenCloseDoor:complete() self.item:ToggleDoor(self.character); return true end
function ISOpenCloseDoor:new(character, item)
    local o = ISBaseTimedAction.new(self, character)
    o.item = item
    return o
end

ISOpenVehicleDoor = ISBaseTimedAction:derive("ISOpenVehicleDoor")
function ISOpenVehicleDoor:complete()
    if not self.part:getDoor():isLocked() then self.part:getDoor():setOpen(true) end
    if not self.vehicle:isPreviouslyEntered() then
        if not (self.character:getInventory():haveThisKeyId(self.vehicle:getKeyId()) or self.vehicle:isKeysInIgnition()) then
            if self.vehicle:isAlarmed() then alarms = alarms + 1 end
        end
        self.vehicle:setPreviouslyEntered(true)
    end
    return true
end
function ISOpenVehicleDoor:new(character, vehicle, part)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle = vehicle
    o.part = part
    return o
end

ISUnlockVehicleDoor = ISBaseTimedAction:derive("ISUnlockVehicleDoor")
function ISUnlockVehicleDoor:complete() self.part:getDoor():setLocked(false); return true end
function ISUnlockVehicleDoor:new(character, part)
    local o = ISBaseTimedAction.new(self, character)
    o.part = part
    o.vehicle = part:getVehicle()
    return o
end

end
local function door(open)
    local d = {open = open}
    function d:IsOpen() return self.open end
    function d:ToggleDoor() self.open = not self.open end
    return d
end
local function car(opts)
    local leaf = {open = false, locked = opts.locked or false}
    function leaf:isOpen() return self.open end
    function leaf:setOpen(value) self.open = value end
    function leaf:isLocked() return self.locked end
    function leaf:setLocked(value) self.locked = value end
    local part = {door = leaf}
    function part:getDoor() return leaf end
    local vehicle = {alarmed = opts.alarmed, entered = opts.entered or false, keyId = 77}
    function vehicle:isAlarmed() return self.alarmed end
    function vehicle:isPreviouslyEntered() return self.entered end
    function vehicle:setPreviouslyEntered(value) self.entered = value end
    function vehicle:getKeyId() return self.keyId end
    function vehicle:isKeysInIgnition() return false end
    function vehicle:transmitPartDoor() end
    function vehicle:triggerAlarm() alarms = alarms + 1 end
    function vehicle:toggleLockedDoor(part, character, locked) part:getDoor():setLocked(locked) end
    function part:getVehicle() return vehicle end
    function part:getContainerSeatNumber() return -1 end
    local pack = {key = opts.key ~= false}
    function pack:haveThisKeyId(id) return self.key and id == 77 and {} or nil end
    local character = {}
    function character:getInventory() return pack end
    return {vehicle = vehicle, part = part, leaf = leaf, character = character, pack = pack}
end

isClient, isServer = function() return false end, function() return true end   -- the server runs it
loadShared("SecondNature/Actions.lua")
assert(SNCloseDoor and SNOpenVehicleDoor and SNUnlockVehicleDoor, "the three classes exist as globals (a server finds them by name)")

-- What a server needs to rebuild an action: a global class of that Type with its own `new`, whose parameters are fields.
for name, fields in pairs({SNCloseDoor = {"character", "item"}, SNOpenVehicleDoor = {"character", "vehicle", "part"},
        SNUnlockVehicleDoor = {"character", "part"}}) do
    local class = _G[name]
    assert(class.Type == name and rawget(class, "new"), name .. " is found by its Type and has its own new")
    local c = car({})
    local args = {name == "SNCloseDoor" and door(true) or nil}
    local made
    if name == "SNCloseDoor" then made = class:new(c.character, args[1])
    elseif name == "SNOpenVehicleDoor" then made = class:new(c.character, c.vehicle, c.part)
    else made = class:new(c.character, c.part) end
    for _, field in ipairs(fields) do assert(rawget(made, field) ~= nil, name .. " sends its " .. field) end
    assert(getmetatable(made) == class and made.Type == name)
end
print("PASS the actions are rebuilt by class name from the fields of their constructors")

-- The door: the stock toggle opens a door that was shut between queueing and completing; ours leaves it shut.
do
    local d = door(false)
    ISOpenCloseDoor:new({}, d):complete()
    assert(d.open == true, "the stock action toggled a shut door open (the race)")
    d = door(false)
    SNCloseDoor:new({}, d):complete()
    assert(d.open == false, "ours leaves a door that is shut as it is")
    d = door(true)
    assert(SNCloseDoor:new({}, d):complete() == true and d.open == false, "and shuts one that is open")
end
print("PASS shutting a door that was shut meanwhile does nothing")

-- The car: a key that left the pack between queueing and completing no longer lets an alarmed car be opened.
do
    local c = car({alarmed = true})
    local action = SNOpenVehicleDoor:new(c.character, c.vehicle, c.part)
    c.pack.key = false -- the key leaves the pack after the action was queued
    alarms = 0
    action:complete()
    assert(alarms == 0 and not c.leaf.open and not c.vehicle.entered, "no alarm, nothing opened, not marked entered")
    local stock = car({alarmed = true})
    local plain = ISOpenVehicleDoor:new(stock.character, stock.vehicle, stock.part)
    stock.pack.key = false
    alarms = 0
    plain:complete()
    assert(alarms == 1, "the stock action sounded the alarm (the race)")

    c = car({alarmed = true})
    alarms = 0
    SNOpenVehicleDoor:new(c.character, c.vehicle, c.part):complete()
    assert(c.leaf.open and alarms == 0, "with the key still there it opens, no alarm")

    c = car({alarmed = true, key = false, entered = true})
    alarms = 0
    SNOpenVehicleDoor:new(c.character, c.vehicle, c.part):complete()
    assert(c.leaf.open and alarms == 0, "a car already entered sounds no alarm")

    c = car({alarmed = false, key = false})
    SNOpenVehicleDoor:new(c.character, c.vehicle, c.part):complete()
    assert(c.leaf.open, "a quiet car opens without a key")

    c = car({alarmed = true, locked = true, key = false})
    alarms = 0
    SNOpenVehicleDoor:new(c.character, c.vehicle, c.part):complete()
    assert(not c.leaf.open and alarms == 0, "a locked door opens only to the unlock, and never sounds the alarm")
end
print("PASS opening a car checks the key and the lock when it completes")

-- The unlock: only while it is locked and the key is still there.
do
    local c = car({locked = true})
    local action = SNUnlockVehicleDoor:new(c.character, c.part)
    c.pack.key = false
    action:complete()
    assert(c.leaf.locked == true, "no key, still locked")
    c = car({locked = true})
    SNUnlockVehicleDoor:new(c.character, c.part):complete()
    assert(c.leaf.locked == false, "with the key it unlocks")
end
print("PASS unlocking a car checks the key when it completes")
