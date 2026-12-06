-- World/Vehicles: who a car is, the loaded cars, the squares its storage is reached from and the door in front of it. Expected
-- values are worked out by hand from the game's vehicle parts: a trunk is reached through TrunkDoor, else DoorRear, else
-- TrunkDoorOpened; a seat's storage through that seat's passenger door; the glove box through the front right door.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
S.fresh "SecondNature/Core/World/Places"
local Vehicles = S.fresh "SecondNature/Core/World/Vehicles"

local squares, cars = {}, {}
local function list(values)
    return { iterator = function() local i = 0; return { hasNext = function() return i < #values end, next = function() i = i + 1; return values[i] end } end }
end
function getCell()
    return { getGridSquare = function(_, x, y, z) return squares[x .. ":" .. y .. ":" .. z] end, getVehicles = function() return list(cars) end }
end
local function square(x, y)
    local sq = { getX = function() return x end, getY = function() return y end, getZ = function() return 0 end }
    squares[x .. ":" .. y .. ":0"] = sq
    return sq
end
local function part(id, opts)
    opts = opts or {}
    return { getId = function() return id end, getItemContainer = function() return opts.container end,
        getArea = function() return opts.area end, getContainerSeatNumber = function() return opts.seat or -1 end,
        getDoor = function() return opts.door end }
end
local function car(keyId, script, x, parts)
    local sq = square(x, 0)
    local byId = {}
    for _, p in ipairs(parts or {}) do byId[p:getId()] = p end
    return { getKeyId = function() return keyId end, getScriptName = function() return script end, getSquare = function() return sq end,
        isRemovedFromWorld = function() return false end, getPartCount = function() return #(parts or {}) end,
        getPartByIndex = function(_, i) return parts[i + 1] end, getPartById = function(_, id) return byId[id] end,
        getPassengerDoor = function(_, seat) return byId["Door" .. seat] end,
        getSquareForArea = function(_, area) return area == "bed" and square(x + 3, 0) or nil end }
end

-- Identity: a key id and a model, or none (a car with no key id has no identity).
local pickup = car(77, "Base.PickUp", 10)
local k, s = Vehicles.identity(pickup)
eq(k, 77, "the key id") eq(s, "Base.PickUp", "and the model")
eq(Vehicles.identity(car(-1, "Base.Van", 20)), nil, "a car with no key id is nobody")
eq(Vehicles.identity(car(5, "", 30)), nil, "nor one with no model")

-- The loaded cars, and the one a key and model name; twins are refused.
cars = { pickup }
eq(#Vehicles.loaded(), 1, "one car loaded")
eq(Vehicles.find(77, "Base.PickUp"), pickup, "found by its identity")
local none, why = Vehicles.find(77, "Base.Van")
eq(none, nil, "a model that is not there is not found") check(why:find("not loaded"), "and says why")
local twin = car(77, "Base.PickUp", 40)
cars = { pickup, twin }
local refused, twinWhy = Vehicles.find(77, "Base.PickUp")
eq(refused, nil, "two cars with one identity are refused") check(twinWhy:find("Multiple"), "and says why")
eq(Vehicles.identities()["77:Base.PickUp"], false, "a pass marks the twins")
cars = { pickup }
eq(Vehicles.identities()["77:Base.PickUp"], pickup, "and a lone car by its identity")

-- Storage: the parts with a container, in order, with their index; the squares they are reached from.
local bedContainer, seatContainer = { name = "bed" }, { name = "seat" }
local bed, seat = part("TruckBed", { container = bedContainer, area = "bed" }), part("SeatFrontLeft", { container = seatContainer, seat = 0 })
local wheel = part("TireFrontLeft")
local van = car(9, "Base.Van", 50, { wheel, bed, seat })
local storage = Vehicles.storage(van)
eq(#storage, 2, "two parts hold things") eq(storage[1].part, bed, "the bed first") eq(storage[1].index, 1, "at index 1")
eq(storage[2].container, seatContainer, "then the seat") eq(storage[2].index, 2, "at index 2")
local tiles = Vehicles.tiles(van)
eq(#tiles, 2, "the car's own square and the bed's area")
eq(tiles[2]:getX(), 53, "three tiles behind the car's middle")

-- Near: the loaded cars a question says yes to.
cars = { pickup, van }
local near = Vehicles.near(function(vehicle, sq) return sq:getX() > 20 end)
eq(#near, 1, "one car is that far") eq(near[1].vehicle, van, "the van")

-- The door in front of a storage part.
local trunk, rear = part("TrunkDoor"), part("DoorRear")
local withTrunk = car(1, "A", 60, { trunk, rear })
eq(Vehicles.trunkDoor(withTrunk), trunk, "TrunkDoor first")
eq(Vehicles.trunkDoor(car(1, "A", 61, { rear })), rear, "else DoorRear")
local front, passenger = part("DoorFrontRight"), part("Door0")
local sedan = car(2, "B", 70, { front, passenger })
eq(Vehicles.accessDoor(sedan, part("GloveBox")), front, "the glove box through the front right door")
eq(Vehicles.accessDoor(sedan, part("SeatFrontLeft", { seat = 0 })), passenger, "a seat through its own door")
eq(Vehicles.accessDoor(withTrunk, part("TruckBed")), trunk, "the bed through the trunk door")
local own = part("Hood", { door = {} })
eq(Vehicles.accessDoor(sedan, own), own, "a part with a door of its own is its own door")
eq(Vehicles.accessDoor(sedan, part("TruckBedOpen")), nil, "an open bed has none")

-- Keys: the character's pack knows the key id.
local pack = { haveThisKeyId = function(_, id) if id == 77 then return {} end end }
local who = { getInventory = function() return pack end }
check(Vehicles.hasKey(who, pickup), "the key to the pickup is carried")
check(not Vehicles.hasKey(who, van), "the van's is not")
-- Opening: a locked door is unlocked first, a shut one opened; who may unlock and whether an alarm stops it are the caller's policy.
local function leaf(opts) return { isLocked = function() return opts.locked == true end, IsOpen = function() return opts.open == true end } end
local function doorPart(opts) local l = leaf(opts) return { getDoor = function() return l end } end
local function rig(opts)
    return { canUnlockDoor = function() return opts.canUnlock == true end, isAlarmed = function() return opts.alarmed == true end,
        isPreviouslyEntered = function() return opts.entered == true end, isKeysInIgnition = function() return false end,
        getKeyId = function() return 77 end }
end
local o = Vehicles.opening(who, rig({}), doorPart({}))
check(o and not o.unlock and o.open, "a shut, unlocked door is opened")
o = Vehicles.opening(who, rig({}), doorPart({ open = true }))
check(o and not o.unlock and not o.open, "an open one needs nothing")
local none, why = Vehicles.opening(who, rig({ canUnlock = false }), doorPart({ locked = true }))
eq(none, nil, "a locked door the game's rule will not unlock") eq(why, "locked", "says so")
o = Vehicles.opening(who, rig({ canUnlock = true }), doorPart({ locked = true }))
check(o.unlock and o.open, "a locked one the game lets us unlock: unlock, then open")
local keyOnly = { unlockable = function(car, part, character) return Vehicles.hasKey(character, car), "no key" end }
check(Vehicles.opening(who, rig({ canUnlock = false }), doorPart({ locked = true }), keyOnly).unlock, "the caller's rule: the key we carry is enough")
eq(select(2, Vehicles.opening({ getInventory = function() return { haveThisKeyId = function() end } end }, rig({}), doorPart({ locked = true }), keyOnly)), "no key", "and its own words when there is none")
eq(select(2, Vehicles.opening(who, rig({ alarmed = true }), doorPart({}), { refuseAlarm = true })), nil, "(with the key at hand an alarm is no bar)")
local noKey = { getInventory = function() return { haveThisKeyId = function() end } end }
eq(select(2, Vehicles.opening(noKey, rig({ alarmed = true }), doorPart({}), { refuseAlarm = true })), "its alarm would sound", "an alarmed car not entered before, no key: the caller that refuses gives up")
check(Vehicles.opening(noKey, rig({ alarmed = true }), doorPart({})), "and one that does not goes on")
eq(Vehicles.opening(who, rig({}), {}), nil, "a part with no door")
local made = {}
local function class(name) return { new = function(_, ...) made[#made + 1] = { name, ... } return name end } end
local acts = Vehicles.openActions(who, "car", { door = "part", unlock = true, open = true }, { unlock = class("unlock"), open = class("open") })
eq(table.concat(acts, ","), "unlock,open", "unlock then open") eq(made[1][3], "part", "the unlock is made for the door part") eq(made[2][3], "car", "the open for the car")
eq(#Vehicles.openActions(who, "car", { door = "part", unlock = false, open = true }, { unlock = class("unlock"), open = class("open") }), 1, "no unlock when it is not locked")
S.pass("core/world/vehicles")
