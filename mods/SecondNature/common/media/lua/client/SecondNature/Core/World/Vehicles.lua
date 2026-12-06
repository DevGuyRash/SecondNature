-- World/Vehicles: the loaded vehicles around a character, who each one is, where its storage is reached from and which door
-- stands in front of it. Read live from the game's own list each time (a car is a new object each time its chunk loads); what
-- stays between loads is the identity, the car's key id and model.
--
--   Vehicles.identity(vehicle)            -> key id, script: who a car is, or nil when it has no key id
--   Vehicles.loaded(hint)                 -> the loaded cars (`hint`: one known to be loaded), or nil and why
--   Vehicles.find(keyId, script, hint)    -> the one loaded car with this identity, or nil and why (twins are refused)
--   Vehicles.identities()                 -> { ["keyId:script"] = car, false for twins }: a pass over many containers resolves
--                                            every identity once
--   Vehicles.near(near)                   -> { {vehicle, square} } for the loaded cars `near(vehicle, square)` says yes to
--   Vehicles.storage(vehicle)             -> { {part, container, index} } for the parts of the car with an item container, in order
--   Vehicles.tiles(vehicle)               -> the squares its storage is reached from: its own and one per storage area
--   Vehicles.trunkDoor(vehicle)           -> the door part of its trunk
--   Vehicles.accessDoor(vehicle, part)    -> the door part a storage part is reached through (its seat's door, the glove box's, the
--                                            trunk's, or the part itself when it has a door), or nil
--   Vehicles.hasKey(character, vehicle)   -> whether the character carries a key to it
--   Vehicles.passengerDoor(vehicle, seat) -> the door part of a seat
--   Vehicles.opening(character, vehicle, doorPart, policy) -> { door, unlock, open } (what stands between a character beside the car and
--                                            the storage behind that door: unlock it first, open it), or nil and why. The sequence is
--                                            the game's: a door that is locked is unlocked, one that is shut is opened. Policy, which is
--                                            each module's own: `policy.unlockable(vehicle, doorPart, character)` -> true, or false and
--                                            why (default: the game's rule, vehicle:canUnlockDoor; Autopilot's is a carried key), and
--                                            `policy.refuseAlarm` (an alarmed car not entered before would sound when opened without
--                                            its key: Autopilot gives up there, Logistics goes on)
--   Vehicles.openActions(character, vehicle, opening, classes) -> the timed actions of that opening, in order (`classes.unlock`,
--                                            `classes.open`: the stock classes, or the mod's own where the server builds them too)
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Places = require "SecondNature/Core/World/Places"
local Access = require "SecondNature/Core/World/Access"

local Vehicles = {}
local call = Safe.call

local function nativeInteger(value) return Num.integer(value, Num.INT_MIN, Num.INT_MAX) end

function Vehicles.identity(vehicle)
    local keyId, script = call(vehicle, "getKeyId"), call(vehicle, "getScriptName")
    if not nativeInteger(keyId) or keyId < 0 or type(script) ~= "string" or script == "" then return nil end
    return keyId, script
end

function Vehicles.loaded(hint)
    local iterator = call(call(getCell and getCell(), "getVehicles"), "iterator")
    if not iterator then return nil, "Loaded vehicle registry is unavailable" end
    local result, seen = {}, {}
    local function add(vehicle)
        if vehicle and not seen[vehicle] and Places.loaded(call(vehicle, "getSquare"))
            and call(vehicle, "isRemovedFromWorld") ~= true then
            seen[vehicle] = true
            result[#result + 1] = vehicle
        end
    end
    while true do
        local more = call(iterator, "hasNext")
        if more == false then break end
        if more ~= true then return nil, "Loaded vehicle registry changed during lookup" end
        local vehicle = call(iterator, "next")
        if not vehicle then return nil, "Loaded vehicle registry changed during lookup" end
        add(vehicle)
    end
    add(hint)
    return result
end

function Vehicles.find(keyId, script, hint)
    local vehicles, err = Vehicles.loaded(hint)
    if not vehicles then return nil, err end
    local found
    for _, vehicle in ipairs(vehicles) do
        local candidateKey, candidateScript = Vehicles.identity(vehicle)
        if candidateKey == keyId and candidateScript == script then
            if found then return nil, "Multiple loaded vehicles share this key and model; select a vehicle explicitly" end
            found = vehicle
        end
    end
    if found then return found end
    return nil, "Remembered vehicle is not loaded or its key or model changed"
end

function Vehicles.identities()
    local result = {}
    for _, vehicle in ipairs(Vehicles.loaded() or {}) do
        local keyId, script = Vehicles.identity(vehicle)
        if keyId then
            local id = keyId .. ":" .. script
            if result[id] == nil then result[id] = vehicle else result[id] = false end
        end
    end
    return result
end

-- The game's own list, at most 400 cars looked at.
function Vehicles.near(near)
    local cell = getCell and getCell()
    local iterator = call(call(cell, "getVehicles"), "iterator")
    local found, seen = {}, 0
    while iterator and call(iterator, "hasNext") == true and seen < 400 do
        seen = seen + 1
        local vehicle = call(iterator, "next")
        local square = vehicle and call(vehicle, "getSquare")
        if square and near(vehicle, square) then found[#found + 1] = {vehicle = vehicle, square = square} end
    end
    return found
end

function Vehicles.storage(vehicle)
    local parts = {}
    for index = 0, (Num.of(call(vehicle, "getPartCount")) or 0) - 1 do
        local part = call(vehicle, "getPartByIndex", index)
        local container = part and call(part, "getItemContainer")
        if container then parts[#parts + 1] = {part = part, container = container, index = index} end
    end
    return parts
end

function Vehicles.tiles(vehicle)
    local tiles = {call(vehicle, "getSquare")}
    for _, entry in ipairs(Vehicles.storage(vehicle)) do
        local area = call(entry.part, "getArea")
        local square = area and call(vehicle, "getSquareForArea", area)
        if square then tiles[#tiles + 1] = square end
    end
    return tiles
end

function Vehicles.trunkDoor(vehicle)
    return vehicle:getPartById("TrunkDoor") or vehicle:getPartById("DoorRear") or vehicle:getPartById("TrunkDoorOpened")
end

function Vehicles.accessDoor(vehicle, part)
    local seat = part:getContainerSeatNumber()
    if seat >= 0 then return Vehicles.passengerDoor(vehicle, seat) end
    local id = part:getId()
    if id == "GloveBox" then return vehicle:getPartById("DoorFrontRight") end
    if id == "TruckBed" then return Vehicles.trunkDoor(vehicle) end
    if part:getDoor() then return part end
    return nil
end

function Vehicles.hasKey(character, vehicle)
    local id = Num.of(call(vehicle, "getKeyId"))
    local inventory = call(character, "getInventory")
    return id ~= nil and call(inventory, "haveThisKeyId", id) ~= nil
end

function Vehicles.passengerDoor(vehicle, seat) return vehicle:getPassengerDoor(seat) end

function Vehicles.alarmWouldSound(character, vehicle)
    return call(vehicle, "isAlarmed") == true and call(vehicle, "isPreviouslyEntered") ~= true
        and not Vehicles.hasKey(character, vehicle) and call(vehicle, "isKeysInIgnition") ~= true
end

local function gameRule(vehicle, doorPart, character)
    if call(vehicle, "canUnlockDoor", doorPart, character) == true then return true end
    return false, "locked"
end

function Vehicles.opening(character, vehicle, doorPart, policy)
    policy = policy or {}
    local leaf = call(doorPart, "getDoor")
    if not leaf then return nil, "it has no door" end
    if policy.refuseAlarm and Vehicles.alarmWouldSound(character, vehicle) then return nil, "its alarm would sound" end
    -- The game locks a trunk through its door part (ISVehicleMenu.onToggleTrunkLocked): the part's own state.
    local locked = Access.locked(leaf)
    if locked then
        local can, why = (policy.unlockable or gameRule)(vehicle, doorPart, character)
        if not can then return nil, why or "locked" end
    end
    return { door = doorPart, unlock = locked, open = not Access.open(leaf) }
end

function Vehicles.openActions(character, vehicle, opening, classes)
    local actions = {}
    if opening.unlock and classes.unlock then actions[#actions + 1] = classes.unlock:new(character, opening.door) end
    if classes.open then actions[#actions + 1] = classes.open:new(character, vehicle, opening.door) end
    return actions
end

return Vehicles
