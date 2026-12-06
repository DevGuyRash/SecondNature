-- Items/ContainerKey: one identity for a container that survives unloading. Expected values are the key grammar of the
-- service's header (what Logistics' saved labels already use) and the rules of the game's containers: an object's slot is its
-- container index, identical objects on a tile are told apart by their order, a car is told by its key id and model, and a
-- shelf an older save named by {x, y, z, suffix} is the same shelf by its sprite, slot and type.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local Key = S.fresh "SecondNature/Core/Items/ContainerKey"

local squares, vehicles = {}, {}
local function list(values)
    return {size = function() return #values end, get = function(_, i) return values[i + 1] end,
        contains = function(_, v) for _, x in ipairs(values) do if x == v then return true end end return false end,
        iterator = function() local i = 0; return {hasNext = function() return i < #values end, next = function() i = i + 1; return values[i] end} end}
end
function getCell()
    return {getGridSquare = function(_, x, y, z) return squares[x .. ":" .. y .. ":" .. z] end, getVehicles = function() return list(vehicles) end}
end
function instanceof(object, kind) return object ~= nil and type(object) == "table" and object.kind == kind end

local function square(x, y, z)
    local sq = {x = x, y = y, z = z, objects = {}, bodies = {}, ground = {}}
    function sq:getX() return self.x end
    function sq:getY() return self.y end
    function sq:getZ() return self.z end
    function sq:getObjects() return list(self.objects) end
    function sq:getStaticMovingObjects() return list(self.bodies) end
    function sq:getWorldObjects() return list(self.ground) end
    squares[x .. ":" .. y .. ":" .. z] = sq
    return sq
end
-- An object with containers of the given types, in order.
local function fixture(sq, sprite, types)
    local object = {kind = "IsoObject", sq = sq, sprite = sprite, containers = {}}
    function object:getSquare() return self.sq end
    function object:getMasterObject() return self end
    function object:getSpriteName() return self.sprite end
    function object:getObjectName() return self.class or "IsoObject" end
    function object:getSprite() return {getProperties = function() return {get = function(_, name) return ({GroupName = "Fancy", Facing = "S"})[name] end} end} end
    function object:getContainerCount() return #self.containers end
    function object:getContainerByIndex(i) return self.containers[i + 1] end
    function object:getContainerIndex(c) for i, x in ipairs(self.containers) do if x == c then return i - 1 end end return -1 end
    function object:getObjectIndex() for i, x in ipairs(self.sq.objects) do if x == self then return i - 1 end end return -1 end
    for _, kind in ipairs(types) do
        local c = {kind = kind, parent = object, items = {}}
        function c:getType() return self.kind end
        function c:getParent() return self.parent end
        function c:getSourceGrid() return self.parent.sq end
        function c:getItems() return list(self.items) end
        function c:getOutermostContainer() return self end
        object.containers[#object.containers + 1] = c
    end
    sq.objects[#sq.objects + 1] = object
    return object
end
local player = {inventory = {}}
function player:getInventory() return self.inventory end
function player:getPlayerNum() return 0 end
function player:getCurrentSquare() return squares["0:0:0"] end
player.inventory.getItems = function() return list(player.items or {}) end
player.inventory.getOutermostContainer = function(self) return self end
player.inventory.getType = function() return "none" end

-- A fixed container: its square, the rank among objects of its sprite, the slot and the type.
local sq = square(3, 4, 0)
local first = fixture(sq, "furniture_a", {"counter", "crate"})
S.eq(Key.of(player, first.containers[2]), "world:3:4:0:#0:furniture_a:1:crate", "a fixture's key")
local twin = fixture(sq, "furniture_a", {"crate"})
S.eq(Key.of(player, twin.containers[1]), "world:3:4:0:#1:furniture_a:0:crate", "the twin is told by its order")
local other = fixture(sq, "furniture_b", {"crate"})
S.eq(Key.of(player, other.containers[1]), "world:3:4:0:#0:furniture_b:0:crate", "another sprite counts from 0 again")
-- unique: a twin on the square means no key, a lone fixture has the same key as before.
local key, why = Key.of(player, first.containers[2], {unique = true})
S.eq(key, nil, "a fixture with a twin has no unique key")
S.eq(why, "Another object on the square looks the same", "and says why")
S.eq(Key.fixture(other.containers[1]), "world:3:4:0:#0:furniture_b:0:crate|IsoObject|Fancy|S", "a lone fixture's unique key is its key and its class, group and facing")
S.eq(Key.fixture(player.inventory), nil, "the inventory is no fixture")

-- A corpse, a bag, the inventory, the floor.
local body = {kind = "IsoDeadBody", sq = sq, sprite = "corpse_sprite"}
function body:getSquare() return self.sq end
function body:getSpriteName() return self.sprite end
function body:getContainerIndex() return 0 end
function body:getStaticMovingObjectIndex() return 0 end
body.container = {getType = function() return "inventoryfemale" end, getParent = function() return body end, getSourceGrid = function() return sq end}
sq.bodies[1] = body
S.eq(Key.of(player, body.container), "corpse:3:4:0:#0:corpse_sprite:0:inventoryfemale", "a corpse's key")
S.eq(Key.of(player, body.container, {unique = true}), nil, "a corpse is no fixture")
local bagItem = {getID = function() return 4242 end}
local bag = {getContainingItem = function() return bagItem end, getType = function() return "bag" end}
S.eq(Key.of(player, bag), "bag:4242", "a bag is told by its item id")
S.eq(Key.of(player, player.inventory), "player:0", "the main inventory")
S.eq(Key.of(player, {getType = function() return "floor" end}), nil, "the floor has no key")
local _, floorWhy = Key.of(player, {getType = function() return "floor" end})
S.eq(floorWhy, "Floor locations cannot carry container labels", "and says why")
local _, none = Key.of(player, nil)
S.eq(none, "No container selected", "no container, no key")

-- A car's storage: its key id and model and the part, only while one loaded car has them.
local function car(id, keyId, script)
    local v = {id = id, keyId = keyId, script = script}
    function v:getKeyId() return self.keyId end
    function v:getScriptName() return self.script end
    function v:getSquare() return sq end
    function v:isRemovedFromWorld() return false end
    v.part = {getId = function() return "TruckBed" end, getVehicle = function() return v end}
    v.cargo = {getVehiclePart = function() return v.part end, getContainingItem = function() end, getType = function() return "TruckBed" end}
    return v
end
local pickup = car(1, 77, "Base.PickUp")
vehicles[1] = pickup
S.eq(Key.of(player, pickup.cargo), "vehicle:77:Base.PickUp:TruckBed", "a car's storage")
vehicles[2] = car(2, 77, "Base.PickUp")
local ambiguous, reason = Key.of(player, pickup.cargo)
S.eq(ambiguous, nil, "two loaded cars with one key id and model have no key")
S.eq(reason, "Multiple loaded vehicles share this key and model; select a vehicle explicitly", "and say why")
vehicles[2] = nil
local identities = require("SecondNature/Core/World/Vehicles").identities()
S.eq(identities["77:Base.PickUp"], pickup, "a whole pass resolves every car once")
S.eq(Key.of(player, pickup.cargo, {identities = identities}), "vehicle:77:Base.PickUp:TruckBed", "and keys from that")
local noKey = car(3, -1, "Base.Van")
S.eq(Key.of(player, noKey.cargo), nil, "a car with no key id has no key")

-- parse is the grammar's inverse.
local p = Key.parse("world:3:4:0:#1:furniture_a:0:crate")
S.eq(p.kind, "world", "kind"); S.eq(p.point.x, 3, "x"); S.eq(p.point.z, 0, "z"); S.eq(p.rank, 1, "rank")
S.eq(p.sprite, "furniture_a", "sprite"); S.eq(p.slot, 0, "slot"); S.eq(p.containerType, "crate", "type")
S.eq(Key.parse("corpse:-3:4:-1:#0::2:inventorymale").point.x, -3, "negative coordinates")
S.eq(Key.parse("corpse:-3:4:-1:#0::2:inventorymale").sprite, "", "an empty sprite")
S.eq(Key.parse("bag:4242").itemId, "4242", "a bag")
S.eq(Key.parse("player:1").playerNum, 1, "a player")
local v = Key.parse("vehicle:77:Base.PickUp:TruckBed")
S.eq(v.keyId, 77, "car key id"); S.eq(v.model, "Base.PickUp", "car model"); S.eq(v.partId, "TruckBed", "car part")
S.eq(Key.parse("nonsense"), nil, "no grammar, no key")
S.eq(Key.parse(5), nil, "not text")

-- The older saved identity of a shelf: ":storage:" slot, then type, sprite, class, group and facing each as <length>:<text>.
S.eq(Key.fromLegacy(3, 4, 0, ":storage:1:5:crate11:furniture_a9:IsoObject5:Fancy1:S"), "world:3:4:0:#0:furniture_a:1:crate|IsoObject|Fancy|S",
    "an older shelf identity names the same shelf")
S.eq(Key.fromLegacy(3, 4, 0, ":storage:0:x"), nil, "a malformed one names nothing")
S.eq(Key.fromLegacy(3, 4, 0, nil), nil, "no identity, no key")

-- resolve: loaded and there; the rank among twins; not at all with `unique`; unloaded; replaced; missing.
S.eq(Key.resolve(player, "world:3:4:0:#0:furniture_b:0:crate"), other.containers[1], "a key finds its container")
S.eq(Key.resolve(player, "world:3:4:0:#1:furniture_a:0:crate"), twin.containers[1], "a twin by its order")
local missing, whyNot = Key.resolve(player, "world:3:4:0:#0:furniture_a:1:crate", {unique = true})
S.eq(missing, nil, "twins are never guessed between")
S.eq(whyNot, "missing", "and are missing")
S.eq(Key.resolve(player, "world:3:4:0:#0:furniture_b:0:crate|IsoObject|Fancy|S", {unique = true}), other.containers[1], "a lone fixture resolves unique")
-- A replacement of another class with the same sprite, slot and type is not the shelf (the old identity said so too): the
-- original is still found while both stand, and the replacement alone is missing.
local replacement = fixture(sq, "furniture_b", {"crate"})
replacement.class = "IsoThumpable"
local before = replacement
S.eq(Key.resolve(player, "world:3:4:0:#0:furniture_b:0:crate|IsoObject|Fancy|S", {unique = true}), other.containers[1], "the original, with the other class beside it")
S.eq(Key.fixture(replacement.containers[1]), "world:3:4:0:#1:furniture_b:0:crate|IsoThumpable|Fancy|S", "which is a shelf of its own")
local gone = table.remove(sq.objects, #sq.objects - 1)
local _, lost = Key.resolve(player, "world:3:4:0:#0:furniture_b:0:crate|IsoObject|Fancy|S", {unique = true})
S.eq(lost, "missing", "the original removed, the replacement is not it")
table.insert(sq.objects, #sq.objects, gone)
table.remove(sq.objects)
local _, away = Key.resolve(player, "world:90:90:0:#0:furniture_b:0:crate")
S.eq(away, "unloaded", "a square that is not in the world")
local _, gone = Key.resolve(player, "world:3:4:0:#0:furniture_b:0:cabinet")
S.eq(gone, "missing", "a different type is not it")
S.eq(Key.resolve(player, "player:0"), player.inventory, "the inventory")
S.eq(Key.resolve(player, "vehicle:77:Base.PickUp:TruckBed"), nil, "a car whose part is not found")

-- anchors keep the live objects and, in a receipt, the object's index; both find the container.
local anchor = Key.anchor(player, other.containers[1])
S.eq(anchor.kind, "world", "anchor kind"); S.eq(anchor.sprite, "furniture_b", "anchor sprite"); S.eq(anchor.rank, 0, "anchor rank")
S.eq(Key.resolve(player, anchor), other.containers[1], "an anchor finds its container")
local saved = {kind = "world", point = {x = 3, y = 4, z = 0}, sprite = "furniture_b", index = 2, slot = 0, containerType = "crate"}
S.eq(Key.resolve(player, saved), other.containers[1], "a saved anchor names the object's index")
saved.containerType = "counter"
local _, replaced = Key.resolve(player, saved)
S.eq(replaced, "That storage was replaced or removed", "a replaced one says so")

-- valid: a fixture at its index on its loaded square; the character's own; nothing else.
S.check(Key.valid(player, player.inventory), "the character's own inventory is valid")
S.check(Key.valid(player, other.containers[1]), "a fixture at its index")
squares["3:4:0"] = nil
S.check(not Key.valid(player, other.containers[1]), "a fixture on a square the world no longer has")
S.eq(Key.square(other.containers[1]), sq, "the square a container is on")
S.pass("items/container_key")
