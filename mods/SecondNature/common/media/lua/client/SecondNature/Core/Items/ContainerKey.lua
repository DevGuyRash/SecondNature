-- ContainerKey: one identity for a container that survives unloading. A container object does not: the game makes new ones when
-- a chunk loads, a bag is moved, a car is loaded again. What stays is what the container is and where: so a label, a receipt
-- or a remembered shelf names it by a key, and the key finds the container again when its square is loaded.
--
--   player:<n>                                         the main inventory of local player n
--   bag:<item id>                                      a bag, carried or lying down, by its item id
--   vehicle:<key id>:<script>:<part id>                a vehicle's storage, by the car's key id and model (a car with
--                                                      no key id has no key)
--   world:<x>:<y>:<z>:#<rank>:<sprite>:<slot>:<type>   a fixed container: its square, which of the objects there with that
--   corpse:<x>:<y>:<z>:#<rank>:<sprite>:<slot>:<type>  sprite it belongs to (identical objects are told apart by their
--                                                      order, rank counting from 0), the container's slot in the object
--                                                      and its type. A corpse's is the same with a body for the object.
-- A key made with `unique` (a loan, a remembered shelf) ends `|<class>|<group>|<facing>` after the type: what else the game says
-- the object is, so a replacement of another class with the same sprite, slot and type is not taken for the shelf.
-- The floor has no key: it is where the character stands. This is the grammar Logistics saved its labels under, kept as it
-- was, so every saved label still resolves.
--
--   ContainerKey.of(character, container, opts)    -> key, or nil and why. opts.unique: only a fixture nobody could be
--                                                     mistaken for (no twin of its sprite on the square, a real fixed
--                                                     object, its slot found exactly once): what a loan or a remembered
--                                                     shelf needs, where a guess between twins would put things in the wrong
--                                                     place. opts.identities: the vehicle identities of a whole pass
--                                                     (ContainerKey.vehicles()), so that a pass over many containers looks
--                                                     at every loaded car once
--   ContainerKey.fixture(container)                -> the key of a unique fixture, or nil
--   ContainerKey.parse(key)                        -> {kind, x, y, z, rank, sprite, slot, type, ...}, or nil
--   ContainerKey.resolve(character, key, opts)     -> the container the key names, or nil and why: "unloaded" while its square
--                                                     is not in the world (it may be there again), "missing" when it is
--                                                     loaded and nothing there matches. A key can also be an anchor, the
--                                                     table form (ContainerKey.anchor) a receipt keeps with the live objects
--                                                     it was made from; opts.unique refuses twins as it does in `of`
--   ContainerKey.anchor(character, container)      -> the anchor of a container, or nil
--   ContainerKey.square(container, character)      -> the square the container is on (a carried one: the character's)
--   ContainerKey.valid(character, container)       -> whether the container is still where it says it is
--   ContainerKey.owns(character, container)        -> whether the character carries it
--   ContainerKey.loaded(square)                    -> whether the square is the world's current one at its place
--   ContainerKey.fromLegacy(x, y, z, suffix)       -> the key a shelf's old saved identity ("x, y, z" and a suffix of the form
--                                                     ":storage:<slot>:" followed by five length-prefixed texts: container
--                                                     type, sprite, class, group, facing) names now, or nil
-- Vehicle helpers (the identity is the car's key id and model, never its object):
--   ContainerKey.vehicleIdentity(vehicle) -> key id, script; ContainerKey.liveVehicles(hint) -> the loaded cars; ContainerKey.vehicle(keyId, script, hint) -> the one loaded car
--   with them, or nil and why; ContainerKey.vehicles() -> {["keyId:script"] = vehicle or false for twins}
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Tables = require "SecondNature/Core/Lang/Tables"

local call = Safe.call
local size = Tables.size
local ContainerKey = {}

local function nativeInteger(value) return Num.integer(value, Num.INT_MIN, Num.INT_MAX) end

local function at(list, index)
    if type(list) == "table" and not list.get then return list[index + 1] end
    return call(list, "get", index)
end

local function instance(object, class)
    return object and instanceof and instanceof(object, class) or false
end

local function squareKey(square)
    local x, y, z = call(square, "getX"), call(square, "getY"), call(square, "getZ")
    if not x or not y or not z then return nil end
    return tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z)
end

-- Whether the square is the one the world has now at its place (a square kept from before an unload is not).
function ContainerKey.loaded(square)
    if not square or not getCell then return false end
    return call(getCell(), "getGridSquare", call(square, "getX"), call(square, "getY"), call(square, "getZ")) == square
end
local loaded = ContainerKey.loaded

function ContainerKey.spriteName(object)
    return tostring(call(object, "getSpriteName") or call(call(object, "getSprite"), "getName") or "")
end
local spriteName = ContainerKey.spriteName

function ContainerKey.isBag(item)
    return call(item, "getCategory") == "Container" or instance(item, "InventoryContainer")
end
local isBag = ContainerKey.isBag

-- What else the game says an object is, beyond its sprite: its class, and the group and facing of its sprite's properties
-- (empty when it has none). Two objects with one sprite that differ here are not twins for a loan.
local function signatureOf(object)
    local props = call(call(object, "getSprite"), "getProperties")
    local function property(name)
        local value = call(props, "get", name)
        return type(value) == "string" and value or ""
    end
    local class = call(object, "getObjectName")
    return {type(class) == "string" and class or "", property("GroupName"), property("Facing")}
end

local function sameSignature(a, b) return a[1] == b[1] and a[2] == b[2] and a[3] == b[3] end

-- ------------------------------------------------------------------ vehicles

function ContainerKey.vehicleIdentity(vehicle)
    local keyId, script = call(vehicle, "getKeyId"), call(vehicle, "getScriptName")
    if not nativeInteger(keyId) or keyId < 0 or type(script) ~= "string" or script == "" then return nil end
    return keyId, script
end
local vehicleIdentity = ContainerKey.vehicleIdentity

function ContainerKey.liveVehicles(hint)
    local iterator = call(call(getCell and getCell(), "getVehicles"), "iterator")
    if not iterator then return nil, "Loaded vehicle registry is unavailable" end
    local result, seen = {}, {}
    local function add(vehicle)
        if vehicle and not seen[vehicle] and loaded(call(vehicle, "getSquare"))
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

-- The one loaded car with this key id and model, or nil and why. `hint` is a car known to be loaded.
function ContainerKey.vehicle(keyId, script, hint)
    local vehicles, err = ContainerKey.liveVehicles(hint)
    if not vehicles then return nil, err end
    local found
    for _, vehicle in ipairs(vehicles) do
        local candidateKey, candidateScript = vehicleIdentity(vehicle)
        if candidateKey == keyId and candidateScript == script then
            if found then return nil, "Multiple loaded vehicles share this key and model; select a vehicle explicitly" end
            found = vehicle
        end
    end
    if found then return found end
    return nil, "Remembered vehicle is not loaded or its key or model changed"
end

-- Looking up one compartment scans every loaded vehicle, so a pass over many containers resolves all identities once.
-- false marks an ambiguous key.
function ContainerKey.vehicles()
    local result = {}
    for _, vehicle in ipairs(ContainerKey.liveVehicles() or {}) do
        local keyId, script = vehicleIdentity(vehicle)
        if keyId then
            local id = keyId .. ":" .. script
            if result[id] == nil then result[id] = vehicle else result[id] = false end
        end
    end
    return result
end

-- ---------------------------------------------------------- where a container is

function ContainerKey.owns(character, container)
    local inventory = call(character, "getInventory")
    return inventory ~= nil and (container == inventory or call(container, "getOutermostContainer") == inventory)
end

local function sourceSquare(container, parent)
    return call(container, "getSourceGrid") or call(container, "getSquare") or call(parent or call(container, "getParent"), "getSquare")
end

-- The square a container is on: its own, the one its bag lies on (however many bags deep), or, carried, the character's.
function ContainerKey.square(container, character)
    local visited
    while container and not (visited and visited[container]) do
        if character and ContainerKey.owns(character, container) then
            return call(character, "getCurrentSquare") or call(character, "getSquare")
        end
        local item = call(container, "getContainingItem")
        if item then
            local square = call(call(item, "getWorldItem"), "getSquare") or call(item, "getSquare")
            if square then return square end
            visited = visited or {}
            visited[container] = true
            container = call(item, "getContainer")
        else
            return sourceSquare(container)
        end
    end
end

-- Identical objects on one tile are told apart by their order among themselves.
local function rankOf(objects, object, sprite)
    local rank = 0
    for index = 0, size(objects) - 1 do
        local other = at(objects, index)
        if other == object then return rank end
        if spriteName(other) == sprite then rank = rank + 1 end
    end
    return 0
end

local function objectsOf(square, corpse) return call(square, corpse and "getStaticMovingObjects" or "getObjects") end

-- Whether the container is still where it says it is: the character's own, the floor beside the character, a bag still in
-- the place it was found, a car's storage in a loaded car, or a fixture or body still at its index on its loaded square.
function ContainerKey.valid(character, container)
    if not container then return false end
    if ContainerKey.owns(character, container) then return true end
    if call(container, "getType") == "floor" then
        local number = call(character, "getPlayerNum")
        return ISInventoryPage and ISInventoryPage.GetFloorContainer
            and container == ISInventoryPage.GetFloorContainer(number)
    end
    local item = call(container, "getContainingItem")
    if item then
        if not isBag(item) or call(item, "getInventory") ~= container then return false end
        local parent = call(item, "getContainer")
        if parent and parent ~= container and ContainerKey.valid(character, parent) and call(parent, "contains", item) == true then return true end
        local worldItem = call(item, "getWorldItem")
        local square = call(worldItem, "getSquare")
        local index = call(worldItem, "getWorldObjectIndex") or -1
        return worldItem ~= nil and loaded(square) and index >= 0 and call(worldItem, "getItem") == item
            and at(call(square, "getWorldObjects"), index) == worldItem
    end
    local part = call(container, "getVehiclePart")
    if part then
        local vehicle = call(part, "getVehicle")
        return vehicle ~= nil and loaded(call(vehicle, "getSquare")) and call(vehicle, "isRemovedFromWorld") ~= true
            and call(part, "getItemContainer") == container
            and call(vehicle, "getPartByIndex", call(part, "getIndex")) == part
    end
    local parent = call(container, "getParent")
    if not parent then return false end
    local square = sourceSquare(container, parent)
    if not loaded(square) then return false end
    local slot = call(parent, "getContainerIndex", container)
    if slot == nil or slot < 0 or call(parent, "getContainerByIndex", slot) ~= container then return false end
    if instance(parent, "IsoDeadBody") then return (call(parent, "getStaticMovingObjectIndex") or -1) >= 0 end
    local index = call(parent, "getObjectIndex")
    return index ~= nil and index >= 0 and at(call(square, "getObjects"), index) == parent
end

-- ------------------------------------------------------------------------ keys

-- A fixed object a loan may be sure of: a real object (not a creature or a dropped item), on its own square, its own master.
local function fixtureObject(object, square)
    return object ~= nil and instance(object, "IsoObject") and not instance(object, "IsoMovingObject")
        and not instance(object, "IsoWorldInventoryObject") and call(object, "getSquare") == square
        and call(object, "getMasterObject") == object
end

-- The slot of a container among its fixed object's containers, found exactly once, or nil.
local function uniqueSlot(object, square, container)
    if call(container, "getParent") ~= object or call(container, "getSourceGrid") ~= square
        or call(container, "getContainingItem") or call(container, "getVehiclePart") then return nil end
    local count = call(object, "getContainerCount")
    local kind = call(container, "getType")
    if type(kind) ~= "string" or kind == "" or kind == "floor" or not nativeInteger(count) or count <= 0 or count > 16 then return nil end
    local slot
    for index = 0, count - 1 do
        if call(object, "getContainerByIndex", index) == container then
            if slot ~= nil then return nil end
            slot = index
        end
    end
    return slot
end

function ContainerKey.of(character, container, opts)
    opts = opts or {}
    if not container then return nil, "No container selected" end
    local bag = call(container, "getContainingItem")
    if bag then
        if opts.unique then return nil, "A bag has no fixed place" end
        local id = call(bag, "getID")
        if id == nil then return nil, "Bag has no stable item ID" end
        return "bag:" .. tostring(id)
    end
    if character and container == call(character, "getInventory") then
        if opts.unique then return nil, "The inventory is no fixture" end
        return "player:" .. tostring(call(character, "getPlayerNum") or 0)
    end
    local part = call(container, "getVehiclePart")
    if part then
        if opts.unique then return nil, "A vehicle has no fixed place" end
        local vehicle = call(part, "getVehicle")
        if not vehicle then return nil, "Vehicle no longer exists" end
        local keyId, script = vehicleIdentity(vehicle)
        if not keyId then return nil, "Vehicle has no usable native key identity" end
        local resolved, err
        if opts.identities then
            resolved, err = opts.identities[keyId .. ":" .. script], "Vehicle key is ambiguous or no longer loaded"
        else resolved, err = ContainerKey.vehicle(keyId, script, vehicle) end
        if resolved ~= vehicle then return nil, err end
        return "vehicle:" .. tostring(keyId) .. ":" .. script .. ":" .. tostring(call(part, "getId"))
    end
    local kind = call(container, "getType")
    if kind == "floor" then return nil, "Floor locations cannot carry container labels" end
    local parent = call(container, "getParent")
    local square = ContainerKey.square(container, character)
    local point = square and squareKey(square)
    if not parent or not point then return nil, "Container has no loaded world anchor" end
    local corpse = instance(parent, "IsoDeadBody")
    local sprite = spriteName(parent)
    local slot, signature = nil, ""
    if opts.unique then
        -- A fixed object, its slot found exactly once and no twin of its sprite on the square.
        if corpse or not fixtureObject(parent, square) then return nil, "Not a fixed container" end
        slot = uniqueSlot(parent, square, container)
        if sprite == "" or slot == nil then return nil, "Container is not found once in its object" end
        local mine = signatureOf(parent)
        signature = "|" .. table.concat(mine, "|")
        local objects, same = objectsOf(square), 0
        for position = 0, size(objects) - 1 do
            local other = at(objects, position)
            if spriteName(other) == sprite and sameSignature(signatureOf(other), mine) then same = same + 1 end
        end
        if same ~= 1 then return nil, "Another object on the square looks the same" end
    else
        slot = call(parent, "getContainerIndex", container)
        local index = call(parent, corpse and "getStaticMovingObjectIndex" or "getObjectIndex")
        if slot == nil or index == nil or slot < 0 or index < 0 then return nil, "Container is no longer in the world" end
    end
    return (corpse and "corpse:" or "world:") .. point .. ":#" .. rankOf(objectsOf(square, corpse), parent, sprite) .. ":" .. sprite
        .. ":" .. tostring(slot) .. ":" .. tostring(kind) .. signature
end

function ContainerKey.fixture(container)
    local key = ContainerKey.of(nil, container, {unique = true})
    return key
end

function ContainerKey.parse(key)
    if type(key) ~= "string" then return nil end
    local number = key:match("^player:(%d+)$")
    if number then return {kind = "player", playerNum = tonumber(number)} end
    local id = key:match("^bag:(.+)$")
    if id then return {kind = "bag", itemId = id} end
    local keyId, script, partId = key:match("^vehicle:(%d+):([^:]+):(.+)$")
    if keyId then return {kind = "vehicle", keyId = tonumber(keyId), model = script, partId = partId} end
    local kind, x, y, z, rank, sprite, slot, containerType, tail = key:match("^(%a+):(-?%d+):(-?%d+):(-?%d+):#(%d+):(.*):(%d+):([^:|]*)(.*)$")
    if kind == "world" or kind == "corpse" then
        local class, group, facing = (tail or ""):match("^|([^|]*)|([^|]*)|([^|]*)$")
        return {kind = kind, point = {x = tonumber(x), y = tonumber(y), z = tonumber(z)}, rank = tonumber(rank), sprite = sprite,
            slot = tonumber(slot), containerType = containerType, signature = class and {class, group, facing} or nil}
    end
end

-- The key of a shelf as Autopilot used to save it: the square, and ":storage:<slot>:" with five length-prefixed texts (the
-- container's type, the sprite, the object's class, its group and facing). A shelf saved so had no twin on its square: rank 0,
-- and the class, group and facing stay in the key (after the type, as `|class|group|facing`), because a replacement of another
-- class with the same sprite, slot and type is not the shelf.
function ContainerKey.fromLegacy(x, y, z, suffix)
    if type(suffix) ~= "string" or not nativeInteger(x) or not nativeInteger(y) or not nativeInteger(z) then return nil end
    local slot, rest = suffix:match("^:storage:(%d+):(.*)$")
    if not slot then return nil end
    local texts = {}
    for _ = 1, 5 do
        local length, after = rest:match("^(%d+):(.*)$")
        length = tonumber(length)
        if not length or #after < length then return nil end
        texts[#texts + 1], rest = after:sub(1, length), after:sub(length + 1)
    end
    return "world:" .. x .. ":" .. y .. ":" .. z .. ":#0:" .. texts[2] .. ":" .. slot .. ":" .. texts[1]
        .. "|" .. texts[3] .. "|" .. texts[4] .. "|" .. texts[5]
end

-- ----------------------------------------------------------------- anchors

-- The table form of a container's identity, with the live objects it was made from where there are any (a receipt keeps the
-- plain fields, Logistics' recovery keeps `world` anchors).
function ContainerKey.anchor(character, container, visited)
    visited = visited or {}
    if not container or visited[container] then return nil end
    visited[container] = true
    if ContainerKey.owns(character, container) then
        local bag = call(container, "getContainingItem")
        return {kind = "carried", bagId = bag and tostring(call(bag, "getID") or "") ~= "" and tostring(call(bag, "getID")) or nil}
    end
    local bag = call(container, "getContainingItem")
    local function point(square)
        if not square then return nil end
        return {x = call(square, "getX"), y = call(square, "getY"), z = call(square, "getZ")}
    end
    if bag then
        local world = call(bag, "getWorldItem")
        local anchor = {kind = world and "groundBag" or "bag", itemId = call(bag, "getID"),
            fullType = tostring(call(bag, "getFullType")), point = point(ContainerKey.square(container, character))}
        if not world then anchor.parent = ContainerKey.anchor(character, call(bag, "getContainer"), visited) end
        return (world or anchor.parent) and anchor or nil
    end
    local part = call(container, "getVehiclePart")
    if part then
        local vehicle = call(part, "getVehicle")
        local keyId, model = vehicleIdentity(vehicle)
        if not keyId then return {kind = "live", container = container, point = point(call(vehicle, "getSquare"))} end
        return {kind = "vehicle", keyId = keyId, model = model, partId = call(part, "getId"),
            vehicleId = call(vehicle, "getId"), point = point(call(vehicle, "getSquare"))}
    end
    local parent, square = call(container, "getParent"), ContainerKey.square(container, character)
    if not parent or not square then return nil end
    local corpse, sprite = instance(parent, "IsoDeadBody"), spriteName(parent)
    return {kind = corpse and "corpse" or "world", point = point(square), sprite = sprite, parent = parent, square = square,
        index = call(parent, corpse and "getStaticMovingObjectIndex" or "getObjectIndex"),
        rank = rankOf(objectsOf(square, corpse), parent, sprite),
        slot = call(parent, "getContainerIndex", container), containerType = call(container, "getType")}
end

-- The object on a square an anchor names: by index for a receipt that names one, else the one of its rank among those with its
-- sprite, or (unique) the only one.
local function findObject(square, anchor, unique)
    local objects, same = objectsOf(square, anchor.kind == "corpse"), {}
    for index = 0, size(objects) - 1 do
        local object = at(objects, index)
        if spriteName(object) == anchor.sprite and not (unique and anchor.signature and not sameSignature(signatureOf(object), anchor.signature)) then
            -- Saved receipts name the index.
            if not anchor.rank and index == anchor.index and not unique then return object end
            same[#same + 1] = object
        end
    end
    if unique then return #same == 1 and same[1] or nil end
    if anchor.rank then return same[anchor.rank + 1] end
    return #same == 1 and same[1] or nil
end

-- A carried bag by its item id, in whatever bag it is.
local function carriedBag(character, id)
    local pending, seen, cursor = {call(character, "getInventory")}, {}, 1
    while pending[cursor] do
        local container = pending[cursor]
        cursor = cursor + 1
        if container and not seen[container] then
            seen[container] = true
            local items = call(container, "getItems")
            for index = 0, size(items) - 1 do
                local item = at(items, index)
                if isBag(item) then
                    if tostring(call(item, "getID")) == tostring(id) then return call(item, "getInventory") end
                    pending[#pending + 1] = call(item, "getInventory")
                end
            end
        end
    end
end

-- The container a key or an anchor names right now, or nil and why ("unloaded", "missing", or what changed).
function ContainerKey.resolve(character, descriptor, opts)
    opts = opts or {}
    local anchor = descriptor
    if type(descriptor) == "string" then
        anchor = ContainerKey.parse(descriptor)
        if not anchor then return nil, "missing" end
    end
    if type(anchor) ~= "table" then return nil, "Source has no stable location" end
    if anchor.kind == "player" then return call(character, "getInventory") end
    if anchor.kind == "live" then
        if ContainerKey.valid(character, anchor.container) then return anchor.container end
        return nil, "The unkeyed source vehicle changed or unloaded; select it again"
    end
    if anchor.kind == "carried" then
        local inventory = call(character, "getInventory")
        if not anchor.bagId then return inventory end
        return carriedBag(character, anchor.bagId) or nil, "Carried source bag is no longer present"
    end
    if anchor.kind == "bag" then
        if not anchor.parent then
            local found = carriedBag(character, anchor.itemId)
            if found then return found end
            return nil, "missing"
        end
        local parent, reason = ContainerKey.resolve(character, anchor.parent, opts)
        if not parent then return nil, reason end
        local item = call(parent, "getItemWithID", anchor.itemId)
        if item and tostring(call(item, "getFullType")) == anchor.fullType and isBag(item) then return call(item, "getInventory") end
        return nil, "Source bag changed after preview"
    end
    if anchor.kind == "vehicle" then
        local hint = getVehicleById and anchor.vehicleId and getVehicleById(anchor.vehicleId)
        local vehicle, reason = ContainerKey.vehicle(anchor.keyId, anchor.model, hint)
        if vehicle then
            local container = call(call(vehicle, "getPartById", anchor.partId), "getItemContainer")
            if container and ContainerKey.valid(character, container) then return container end
        end
        local point = anchor.point
        if point and getCell and not call(getCell(), "getGridSquare", point.x, point.y, point.z) then return nil, "unloaded" end
        return nil, reason or "Source vehicle storage is unavailable"
    end
    local point = anchor.point
    local square = point and getCell and call(getCell(), "getGridSquare", point.x, point.y, point.z)
    if not square then return nil, "unloaded" end
    if anchor.kind == "groundBag" then
        local objects = call(square, "getWorldObjects")
        for index = 0, size(objects) - 1 do
            local item = call(at(objects, index), "getItem")
            if call(item, "getID") == anchor.itemId and tostring(call(item, "getFullType")) == anchor.fullType and isBag(item) then
                return call(item, "getInventory")
            end
        end
        return nil, "Ground source bag changed after preview"
    end
    local object = anchor.square == square and anchor.parent or findObject(square, anchor, opts.unique)
    local container = object and nativeInteger(anchor.slot) and call(object, "getContainerByIndex", anchor.slot)
    if container and spriteName(object) == anchor.sprite and call(container, "getType") == anchor.containerType then
        -- A fixture a loan names is the one only if nothing else could be taken for it (the key's own test); any other is
        -- still where the game says it is.
        if opts.unique then
            if ContainerKey.fixture(container) then return container end
        elseif ContainerKey.valid(character, container) then return container end
    end
    return nil, (type(descriptor) == "table" and not opts.unique) and "That storage was replaced or removed" or "missing"
end

return ContainerKey
