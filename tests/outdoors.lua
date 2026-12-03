-- Going outside, in pieces: the quiet rules, the ways out of a place, the places next to it, what is
-- searched from inside (indoors first, then what is out there), cars and nearby buildings, the search
-- area, and the route bound. Over the several-floor building double; the game's loot, fluid and supply
-- policy are explicit doubles, as in tests/nearby.lua.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
package.loaded["AutoMindful/Consumables"] = {inspect = function(_, item)
    return {food = item.food == true, water = item.water == true}
end}
package.loaded["AutoMindful/Supplies"] = {scoutProbe = function()
    return function(entry) return entry.item and not entry.item.unsafe end
end, literatureInfo = function() return false end}
package.loaded["AutoMindful/Fluids"] = {inspect = function() return {} end}
local away = true
package.loaded["AutoMindful/Presence"] = {away = function() return away end}
local setting = {trips = "quiet", quietly = true, vehicles = 10, buildings = false, distance = 15, area = "rooms",
    scope = "building", up = nil, down = nil}
package.loaded["AutoMindful/Options"] = {
    outdoorTrips = function() return setting.trips end, moveQuietly = function() return setting.quietly end,
    vehicleDistance = function() return setting.vehicles end, searchBuildings = function() return setting.buildings end,
    buildingDistance = function() return setting.distance end, searchArea = function() return setting.area end,
    searchScope = function() return setting.scope end, searchFloorsUp = function() return setting.up end,
    searchFloorsDown = function() return setting.down end}
local now, client = 100000, false
function getTimestampMs() return now end
function isClient() return client end
function instanceof(object, kind) return object and object.kind == kind end
SafeHouse = {isSafehouseAllowInteract = function() return true end, isSafehouseAllowLoot = function() return true end}
Fluid = {Water = "water"}
local W = loadTest and loadTest("place_world.lua") or assert(loadfile("tests/place_world.lua"))()
local Nearby, Places, Outdoors = require "AutoMindful/Nearby", require "AutoMindful/Places", require "AutoMindful/Outdoors"
local ScoutMemory = require "AutoMindful/ScoutMemory"

local zombies, daylight = {}, 0.9
local function world()
    W.newWorld(); W.house()
    local h = W.houseData()
    h.pantryShelf.items, h.kitchenShelf.items, h.bathCabinet.items, h.atticBox.items = {}, {}, {}, {}
    W.edge("door", 9, 7, 10, 7, 0)          -- the front door, from the hall to the yard
    local base = getCell
    function getCell()
        local cell = base()
        cell.getZombieList = function() return {size = function() return #zombies end, get = function(_, i) return zombies[i + 1] end} end
        cell.getVehicles = function() return {iterator = function()
            local i = 0
            return {hasNext = function() return i < #(W.vehicles or {}) end, next = function() i = i + 1; return W.vehicles[i] end}
        end} end
        return cell
    end
    zombies, W.vehicles = {}, {}
    getClimateManager = function() return {getDayLightStrength = function() return daylight end} end
    daylight, away = 0.9, true
    setting.trips, setting.vehicles, setting.buildings, setting.area, setting.scope = "quiet", 10, false, "rooms", "building"
    setting.up, setting.down = nil, nil
    Outdoors.forget(W)
    return h
end
local function zombie(x, y)
    local z = {x = x, y = y, z = 0}
    function z:getX() return self.x end
    function z:getY() return self.y end
    function z:getZ() return self.z end
    function z:isDead() return false end
    zombies[#zombies + 1] = z
    return z
end
local function person(x, y, z)
    local p = {sq = W.square(x, y, z or 0), zombiesSeen = 0, chasing = 0}
    function p:getSquare() return self.sq end
    function p:getX() return self.sq:getX() + .5 end
    function p:getY() return self.sq:getY() + .5 end
    function p:getZ() return self.sq:getZ() end
    function p:isOnFire() return false end
    function p:getStats()
        local me = self
        return {getNumChasingZombies = function() return me.chasing end, getNumVeryCloseZombies = function() return 0 end,
            getNumVisibleZombies = function() return me.zombiesSeen end}
    end
    function p:getInventory() return {haveThisKeyId = function() return nil end} end
    Outdoors.observe(p, now)     -- watched from here on
    return p
end
local function find(p, kind, radius, memory)
    return Nearby.find(p, kind, p:getSquare(), radius or 10, {}, nil, nil, memory)
end
local function quiet(p, seconds) now = now + seconds * 1000; Outdoors.observe(p, now) end

-- ---------------------------------------------------------------------- quiet or not
do
    world()
    local p = person(7, 7)
    -- This survivor was only just watched: a fresh load is not known to be quiet.
    Outdoors.observe(p, now)
    local ok, why = Outdoors.gate(p, now, "yard")
    assert(not ok and why:find("seen or heard", 1, true), "a fresh load is not known to be quiet: " .. tostring(why))
    quiet(p, 119); assert(not Outdoors.gate(p, now, "yard"), "119 quiet seconds are not two minutes")
    quiet(p, 2);   assert(Outdoors.gate(p, now, "yard"), "two quiet minutes, away: the yard")
    assert(not Outdoors.gate(p, now, "vehicle"), "a car wants a wider quiet: three minutes")
    quiet(p, 58);  assert(not Outdoors.gate(p, now, "building"), "so does another building")
    quiet(p, 2);   assert(Outdoors.gate(p, now, "vehicle") and Outdoors.gate(p, now, "building"))
    -- Heard: a zombie within 15 tiles, seen or not, starts the wait again; one farther off does not.
    local far = zombie(40, 7); quiet(p, 1)
    assert(Outdoors.gate(p, now, "vehicle"), "one far away was never heard")
    far.x = 20; quiet(p, 1)
    assert(not Outdoors.gate(p, now, "yard"), "one within 15 tiles is heard")
    far.x = 40; quiet(p, 121)
    assert(Outdoors.gate(p, now, "yard") and not Outdoors.gate(p, now, "vehicle"), "heard 121 seconds ago: the yard, not yet a car")
    -- The player here: a short quiet is enough, and the light is the player's own.
    away = false; daylight = 0.1
    assert(Outdoors.gate(p, now, "yard"), "present, even in the dark")
    away = true
    local dark, reason = Outdoors.gate(p, now, "yard")
    assert(not dark and reason:find("dark", 1, true), "away in the dark: " .. tostring(reason))
    daylight = 0.9
    getClimateManager = nil
    assert(not Outdoors.gate(p, now, "yard"), "light that cannot be read is not good light while nobody watches")
    getClimateManager = function() return {getDayLightStrength = function() return daylight end} end
    -- Never while chased or with one in view.
    p.zombiesSeen = 1
    assert(not Outdoors.gate(p, now, "yard"), "never with a zombie in view")
    p.zombiesSeen, p.chasing = 0, 1
    assert(not Outdoors.gate(p, now, "yard"), "never while chased")
    p.chasing = 0
    -- The setting.
    setting.trips = "never"; assert(not Outdoors.gate(p, now, "yard"))
    setting.trips = "always"; far.x = 20; quiet(p, 1)
    assert(Outdoors.gate(p, now, "vehicle"), "always does not wait for quiet")
    daylight = 0.1; assert(not Outdoors.gate(p, now, "vehicle"), "but away in the dark it still waits")
    daylight = 0.9; p.chasing = 1; assert(not Outdoors.gate(p, now, "vehicle"), "and never while chased"); p.chasing = 0
    setting.trips = "quiet"
    -- After something followed it in, outdoor trips pause for twenty minutes.
    far.x = 40; quiet(p, 400)
    assert(Outdoors.gate(p, now, "yard"))
    Outdoors.pause(p, now, nil, "test")
    assert(not Outdoors.gate(p, now, "yard") and Outdoors.paused(p, now + 1199000) and not Outdoors.paused(p, now + 1201000))
    -- The present player's quiet is thirty seconds.
    Outdoors.forget(p); away = false
    Outdoors.observe(p, now); assert(not Outdoors.gate(p, now, "yard")); quiet(p, 31); assert(Outdoors.gate(p, now, "yard"))
end
print("PASS quiet means nothing seen or heard for two minutes (three for a car or another building); light, chase and the setting are respected")

-- ------------------------------------------------------------- the ways out, the places beside
do
    world()
    local scope = Places.scope(W.square(7, 7, 0))
    local doors = Places.doors(scope.place)
    assert(#doors == 1 and doors[1].x == 9 and doors[1].y == 7 and doors[1].ox == 10 and doors[1].oy == 7, "the front door, hall to yard")
    local door, away2 = Places.nearestDoor(scope.place, 12, 7)
    assert(door == doors[1] and math.abs(away2 - 3) < 1e-9)
    -- A barricaded door is no way out; a tile that is not loaded shows no door.
    W.edge("barricaded", 9, 7, 10, 7, 0); Places.forget()
    assert(#Places.doors(Places.scope(W.square(7, 7, 0)).place) == 0, "a barricaded door is a wall")
    W.edge("door", 9, 7, 10, 7, 0); W.world().cells["10:7:0"] = nil; Places.forget()
    assert(#Places.doors(Places.scope(W.square(7, 7, 0)).place) == 0, "an outside tile that is not loaded shows no door")
end
print("PASS the ways out of a place are its unsealed doors to loaded open ground")

do
    world()
    -- A second building 5 tiles past the door, with two floors; and a third 25 away.
    local rec = W.record(15, 4, 5, 5)
    local shop = W.room(rec, "shop", 15, 4, 5, 5, 0)
    local loft = W.room(rec, "loft", 15, 4, 5, 5, 1)
    W.stairs(17, 8, 0)
    local far = W.room(W.record(40, 4, 5, 5), "farshop", 40, 4, 5, 5, 0)
    local scope = Places.scope(W.square(7, 7, 0))
    local list = Places.neighbours(scope, 15)
    assert(#list == 1 and list[1].scope.rooms[1].building == rec, "the building 5 tiles from the door, not the one 25 away")
    assert(math.abs(list[1].distance - 5) < 1e-9, tostring(list[1].distance))
    assert(#Places.neighbours(scope, 4) == 0, "not within 4")
    assert(#Places.neighbours(scope, 40) == 2, "both within 40")
    -- The settings carry over: a floors cap applies to each building searched.
    local near = Places.neighbours(scope, 15, {mode = "building", up = nil, down = nil})[1].scope
    assert(#near.floors == 2, "the whole building: both floors")
    near = Places.neighbours(scope, 15, {mode = "floor"})[1].scope
    assert(#near.floors == 1 and near.floors[1] == 0, "this floor only: the ground floor of each")
    near = Places.neighbours(scope, 15, {mode = "building", up = 0, down = 0})[1].scope
    assert(#near.floors == 1, "no floors up or down")
    near = Places.neighbours(scope, 15, {mode = "room"})[1].scope
    assert(near.mode == "floor", "a room scope has no room to stand in next door: the floor")
end
print("PASS other buildings near the doors are found by distance, scoped by the same settings")

do
    -- Where one building ends and another begins is decided by walking: two shops of one record with only
    -- doors to the street are two places, an inside door makes one.
    world()
    local rec = W.record(0, 20, 12, 6)
    local a, b = W.room(rec, "gunshop", 0, 20, 6, 6, 0), W.room(rec, "campstore", 6, 20, 6, 6, 0)
    W.edge("door", 3, 25, 3, 26, 0); W.yard(0, 26, 12, 27, 0)
    W.edge("door", 9, 25, 9, 26, 0)
    local scope = Places.scope(W.square(2, 22, 0))
    assert(not Places.contains(scope, W.square(8, 22, 0)), "the camp store is not part of the gun shop")
    local list = Places.neighbours(scope, 12)
    assert(#list == 1 and list[1].scope.byDef[b] ~= nil, "it is the next building: a place of its own")
    W.edge("door", 5, 22, 6, 22, 0); Places.forget()
    scope = Places.scope(W.square(2, 22, 0))
    assert(Places.contains(scope, W.square(8, 22, 0)) and #Places.neighbours(scope, 12) == 0, "an inside door makes them one place")
end
print("PASS joined stores are one place, stores that only open to the street are two")

-- ------------------------------------------------- indoors first, outdoors only when it may
do
    local h = world()
    local p = person(7, 7)
    local crate = W.furniture(12, 7, 0, {W.item({food = true})})      -- in the yard
    quiet(p, 1)
    local yard = find(p, "food")
    assert(not yard, "not quiet yet: the yard waits, and there is nothing else to eat")
    quiet(p, 130)
    yard = find(p, "food")
    assert(yard and yard.square:getX() == 12 and yard.outdoor and yard.radiusBound, "two quiet minutes: the crate in the yard")
    -- Indoors comes first, however far.
    local pantry = W.furniture(6, 1, 0, {W.item({food = true})})
    Nearby.invalidate(p)
    local first = find(p, "food")
    assert(first and first.square:getX() == 6 and not first.outdoor, "the pantry first, though the crate is nearer")
    pantry.items = {}; Nearby.invalidate(p)
    assert(find(p, "food").outdoor, "then the crate")
    -- What is outside waits for the rules; the building is read the same either way.
    zombie(15, 7); quiet(p, 1)
    assert(not find(p, "food"), "a zombie heard: outdoor targets wait, indoor routes carry on")
    local indoorFood = W.furniture(1, 1, 1, {W.item({food = true})})
    Nearby.invalidate(p)
    assert(find(p, "food").square:getZ() == 1, "indoor routes carry on while outdoor targets wait")
    indoorFood.items = {}
end
print("PASS indoor targets come first; outdoor ones wait while it is not quiet")

-- ------------------------------------------------------------------------------- cars
local function car(x, y, opts)
    opts = opts or {}
    local center, area = W.square(x, y, 0), W.square(x + 1, y, 0)
    local vehicle = {parts = {}, doors = {}}
    function vehicle:getId() return 5 end
    function vehicle:getSquare() return self.center end
    function vehicle:getCurrentAbsoluteSpeedKmHour() return 0 end
    function vehicle:getPartCount() return #self.parts end
    function vehicle:getPartByIndex(i) return self.parts[i + 1] end
    function vehicle:getPartById(id) return self.doors[id] end
    function vehicle:getPassengerDoor() return nil end
    function vehicle:getSquareForArea() return self.area end
    function vehicle:canAccessContainer() return true end
    function vehicle:getKeyId() return 77 end
    vehicle.center, vehicle.area = center, area
    local c = W.container({W.item({food = true})})
    c.square = area
    local part = {id = "TruckBed", inventory = c}
    function part:getVehicle() return vehicle end
    function part:getId() return self.id end
    function part:getArea() return "TruckBed" end
    function part:getIndex() return 0 end
    function part:getItemContainer() return self.inventory end
    function part:isInventoryItemUninstalled() return false end
    function part:getContainerCapacity() return 50 end
    function part:getContainerSeatNumber() return 0 end
    function part:getInventoryItem() return {} end
    vehicle.parts = {part}
    W.vehicles[#W.vehicles + 1] = vehicle
    return vehicle, part, c
end
do
    world()
    local p = person(7, 7)
    local vehicle, part, c = car(12, 7)
    quiet(p, 150)
    assert(not find(p, "food"), "150 quiet seconds: a car wants three minutes")
    quiet(p, 40)
    local target = find(p, "food")
    assert(target and target.vehicle and target.outdoor and target.part == part, "a car within 10 tiles of the door, when it is quiet")
    assert(target.radiusBound, "the radius bounds where it is, not the way")
    -- Within the distance setting of the doors, not of the survivor.
    local out = person(7, 7)
    vehicle.center, vehicle.area = W.square(24, 7, 0), W.square(25, 7, 0); c.square = vehicle.area
    Nearby.invalidate(p)
    assert(not find(p, "food"), "15 tiles from the door is out of scope at 10")
    setting.vehicles = 20; Nearby.invalidate(p)
    assert(find(p, "food"), "and in scope at 20")
    setting.vehicles = 0; Nearby.invalidate(p)
    assert(not find(p, "food"), "0 leaves cars alone")
    setting.vehicles = 10
    -- Whole vehicles, or exact tiles: a car whose trunk is 9 tiles from the door but whose centre is 12.
    vehicle.center, vehicle.area = W.square(22, 7, 0), W.square(19, 7, 0); c.square = vehicle.area
    Nearby.invalidate(p)
    assert(find(p, "food"), "whole rooms and vehicles: a car counts when any tile of it is within")
    setting.area = "tiles"; Nearby.invalidate(p)
    assert(not find(p, "food"), "exact tiles: only the car's own square counts")
    setting.area = "rooms"
    -- Away and not quiet because something was seen: the car waits. The player here: the shorter quiet.
    zombie(15, 7); quiet(p, 1)
    Nearby.invalidate(p)
    assert(not find(p, "food"))
end
print("PASS cars: within the vehicle distance of the doors, whole or by exact tiles, only when it is quiet enough for a car")

-- ------------------------------------------------------------------- nearby buildings
do
    world()
    local p = person(7, 7)
    local rec = W.record(15, 4, 5, 5)
    local shop = W.room(rec, "shop", 15, 4, 5, 5, 0)
    W.yard(10, 0, 14, 9, 0)
    local shelf = W.furniture(17, 6, 0, {W.item({food = true})})
    quiet(p, 200)
    assert(not find(p, "food"), "off by default: only the building the survivor is in")
    setting.buildings = true; Nearby.invalidate(p)
    local target = find(p, "food")
    assert(target and target.building and target.outdoor and target.square:getX() == 17, "on: the next building, by going outside")
    -- Going out must be allowed: never, or not quiet, and it is never searched.
    setting.trips = "never"; Nearby.invalidate(p)
    assert(not find(p, "food"), "never goes out, so never searches another building")
    setting.trips = "quiet"; zombie(14, 7); quiet(p, 1); Nearby.invalidate(p)
    assert(not find(p, "food"), "not while a zombie was just heard")
    zombies[1].x = 60; quiet(p, 200); Nearby.invalidate(p)
    assert(find(p, "food"), "quiet again")
    -- The same scope rules: a loft the caps leave out is not searched.
    local loft = W.room(rec, "loft", 15, 4, 5, 5, 1)
    W.stairs(17, 8, 0)
    local upstairs = W.furniture(16, 5, 1, {W.item({food = true})})
    shelf.items = {}
    Places.forget(); Nearby.invalidate(p)
    assert(find(p, "food").square:getZ() == 1, "the whole building: the loft too")
    setting.scope = "floor"; Nearby.invalidate(p); Places.forget()
    assert(not find(p, "food"), "this floor only: the loft is left out of the next building as well")
    setting.scope = "building"
    -- Remembered verdicts are per container, in whichever building.
    Places.forget(); Nearby.invalidate(p)
    local memory = {}
    local unopened = W.furniture(18, 5, 0, {}, false)
    upstairs.items = {}
    local t = find(p, "food", 10, memory)
    assert(t and t.unknown and t.container == unopened, "an unopened container next door is looked into")
    unopened.explored = true
    assert(ScoutMemory.lookedEmpty(memory, t.key:gsub("^unknown:", ""), unopened, now))
    Nearby.invalidate(p)
    local again = find(p, "food", 10, memory)
    assert(not (again and again.container == unopened), "a container that looked empty is not asked again until its recheck")
    assert(next == nil)
end
print("PASS nearby buildings: off by default; on, they are searched by the same scope, only when going out is allowed; verdicts stay per container")

-- ------------------------------------------------------- whole rooms, or the exact tiles
do
    local h = world()
    local p = person(7, 7)
    local far = W.furniture(1, 1, 0, {W.item({food = true})})        -- the kitchen, 8.5 tiles away
    local up = W.furniture(6, 1, 1, {W.item({food = true})})         -- the bathroom upstairs, 6 tiles and a floor
    local t = find(p, "food", 3)
    assert(t and t.square:getX() == 1 and t.square:getZ() == 0, "whole building: a radius of 3 does not stop it reaching the far rooms (the nearest, a floor counting 12 tiles)")
    setting.area = "tiles"; Nearby.invalidate(p)
    assert(not find(p, "food", 3), "exact tiles: nothing within 3 tiles of the survivor on any floor")
    local near = W.furniture(9, 9, 0, {W.item({food = true})})
    Nearby.invalidate(p)
    local t2 = find(p, "food", 3)
    assert(t2 and t2.square:getX() == 9 and t2.square:getY() == 9, "exact tiles: the shelf inside the circle")
    -- And the walk through the rooms: only the sections the circle touches.
    near.items = {}; Nearby.invalidate(p)
    local snapshot = Nearby.scan(p, p:getSquare(), 3)
    assert(snapshot.exact == true)
    setting.area = "rooms"
end
print("PASS search area: whole rooms and vehicles reach across the building; exact tiles only inside the circle")

-- ---------------------------------------------------------- the walk, up to twice the radius
do
    local trip = {radius = 10}
    local p = person(0, 0)
    local over = false
    local function walk(x, y) p.sq = W.square(x, y, 0); return Outdoors.overBudget(p, trip) end
    assert(not walk(0, 0))
    for x = 5, 20, 5 do over = walk(x, 0) end
    assert(not over, "20 tiles of walking is within twice a radius of 10")
    over = walk(21, 0); assert(not over, "22 is the limit: 2 x 10, and a little for the doorway")
    over = walk(23, 0); assert(over, "past it the target is out of reach")
    -- A floor is 12 tiles of walking, as the walk's sections are ranked.
    trip = {radius = 10}
    local q = person(0, 0, 0)
    Outdoors.overBudget(q, trip)
    q.sq = W.square(0, 0, 1)
    local _, walked = Outdoors.overBudget(q, trip)
    assert(walked == 12, tostring(walked))
end
print("PASS a walk may run to twice the radius, then the target is out of reach")

-- ------------------------------------------------------------------- crouching, unit
do
    zombies = {}
    local p = person(7, 7)
    p.sneaking = false
    function p:isSneaking() return self.sneaking end
    function p:setSneaking(value) self.sneaking = value end
    local state = {active = true, excursion = nil}
    quiet(p, 1)
    assert(not Outdoors.quietly(p, state, now) and not p.sneaking, "no trip, no crouch")
    -- On the move for care without a trip (to the stove, a bed): the same.
    state.phase = "kitchen"; p.zombiesSeen = 1; quiet(p, 2)
    assert(Outdoors.quietly(p, state, now) and p.sneaking, "walking to the stove with a zombie in view")
    state.phase = "eating"; quiet(p, 2)
    assert(not Outdoors.quietly(p, state, now) and not p.sneaking, "sitting down to eat is not walking")
    p.zombiesSeen = 0; state.phase = nil; quiet(p, 2)
    state.excursion = {}
    p.zombiesSeen = 1; quiet(p, 2)
    assert(Outdoors.quietly(p, state, now) and p.sneaking, "a zombie in view on a trip, indoors too")
    p.zombiesSeen = 0; quiet(p, 2); zombie(12, 7); quiet(p, 2)
    assert(Outdoors.quietly(p, state, now) and p.sneaking, "or close (within 8 tiles)")
    zombies[1].x = 30; quiet(p, 2)
    assert(not Outdoors.quietly(p, state, now) and not p.sneaking, "stood up again when none is near")
    setting.quietly = false
    zombies[1].x = 9; p.zombiesSeen = 1; quiet(p, 2)
    assert(not Outdoors.quietly(p, state, now) and not p.sneaking, "the setting off: never for zombies")
    state.excursion = {outdoor = true}
    assert(Outdoors.quietly(p, state, now) and p.sneaking, "outside, always, whatever the setting")
    state.excursion = nil
    assert(not Outdoors.quietly(p, state, now) and not p.sneaking)
    -- A crouch the player chose is the player's.
    p.sneaking = true
    assert(not Outdoors.quietly(p, state, now) and p.sneaking, "left alone when it was not set here")
    setting.quietly = true
end
print("PASS crouch while a zombie is in view or close, always outside, and stand up only from a crouch it set")
