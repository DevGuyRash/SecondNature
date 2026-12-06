-- Going outside, in pieces: the quiet rules, the ways out of a place, the places next to it, what is
-- searched from inside (indoors first, then what is out there), cars and nearby buildings, the search
-- area, and the route bound. Over the several-floor building double; the game's loot, fluid and supply
-- policy are explicit doubles, as in tests/autopilot/nearby.lua.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
package.loaded["SecondNature/Autopilot/Consumables"] = {inspect = function(_, item)
    return {food = item.food == true, water = item.water == true, reason = item.reason}
end}
package.loaded["SecondNature/Autopilot/Supplies"] = {scoutProbe = function()
    return function(entry) return entry.item and not entry.item.unsafe end
end, literatureInfo = function() return false end}
package.loaded["SecondNature/Autopilot/Fluids"] = {inspect = function() return {} end}
local away = true
package.loaded["SecondNature/Core/Body/Presence"] = {level = function() return away and "away" or "present" end}
local setting = {trips = "quiet", quietly = true, vehicles = 10, buildings = false, distance = 15, area = "rooms",
    scope = "building", up = nil, down = nil}
package.loaded["SecondNature/Autopilot/Options"] = {
    outdoorTrips = function() return setting.trips end, moveQuietly = function() return setting.quietly end,
    vehicleDistance = function() return setting.vehicles end, searchBuildings = function() return setting.buildings end,
    buildingDistance = function() return setting.distance end, searchArea = function() return setting.area end,
    searchScope = function() return setting.scope end, searchFloorsUp = function() return setting.up end,
    searchFloorsDown = function() return setting.down end}
local now, client = 100000, false
function getTimestampMs() return now end
-- What Core/Data/Owner reads to key a survivor: the world's name and saved id, an account-less single player.
local modData = {}
ModData = {getOrCreate = function(name) modData[name] = modData[name] or {} return modData[name] end}
local worldName = "Save"
function getServerOptions() return {getOptionByName = function() return nil end} end
function isClient() return client end
function instanceof(object, kind) return object and object.kind == kind end
SafeHouse = {isSafehouseAllowInteract = function() return true end, isSafehouseAllowLoot = function() return true end}
Fluid = {Water = "water"}
local W = loadTest and loadTest("autopilot/place_world.lua") or assert(loadfile("tests/autopilot/place_world.lua"))()
local Nearby, Places, Outdoors = require "SecondNature/Autopilot/Nearby", require "SecondNature/Core/World/Places", require "SecondNature/Autopilot/Outdoors"
local Hints = require "SecondNature/Core/World/Memory/Hints"
local Danger, Body = require "SecondNature/Core/Safety/Danger", require "SecondNature/Core/Body/Body"

local zombies, daylight = {}, 0.9
local function world()
    W.newWorld(); W.house()
    local meta = getWorld()
    function getWorld() return {getMetaGrid = function() return meta:getMetaGrid() end, getWorld = function() return worldName end} end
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
-- The next frame: what the core keeps for one frame (Danger.first's zombie walk) is asked afresh.
local function frame() require("SecondNature/Core/Runtime/Work").endFrame() end
local function zombie(x, y)
    frame()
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
    p.data = {}
    function p:getModData() return self.data end
    function p:getUsername() return "" end
    function p:getPlayerNum() return self.slot or 0 end
    function p:getDescriptor()
        local me = self
        return {getForename = function() return me.forename or "Ann" end, getSurname = function() return "Doe" end}
    end
    function p:getStats()
        local me = self
        return {getNumChasingZombies = function() return me.chasing end, getNumVeryCloseZombies = function() return 0 end,
            getNumVisibleZombies = function() return me.zombiesSeen end}
    end
    function p:getInventory() return {haveThisKeyId = function() return nil end} end
    Danger.quietFor(Body.of(p),now)     -- watched from here on
    return p
end
local function find(p, kind, radius, memory)
    return Nearby.find(p, kind, p:getSquare(), radius or 10, {}, nil, nil, memory)
end
-- Quiet seconds pass the way they do in the game: watched every few seconds, not in one jump.
local function quiet(p, seconds)
    local left = seconds
    while left > 0 do
        local step = math.min(left, 10)
        now = now + step * 1000; Danger.quietFor(Body.of(p),now); left = left - step
    end
end

-- ---------------------------------------------------------------------- quiet or not
do
    world()
    local p = person(7, 7)
    -- This survivor was only just watched: a fresh load is not known to be quiet.
    Danger.quietFor(Body.of(p),now)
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
    Outdoors.forget(p, true); away = false
    Danger.quietFor(Body.of(p),now); assert(not Outdoors.gate(p, now, "yard")); quiet(p, 31); assert(Outdoors.gate(p, now, "yard"))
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
    W.edge("door", 14, 7, 15, 7, 0)
    local rec = W.record(15, 4, 5, 5)
    local shop = W.room(rec, "shop", 15, 4, 5, 5, 0)
    local loft = W.room(rec, "loft", 15, 4, 5, 5, 1)
    W.stairs(17, 8, 0)
    W.yard(39, 7, 39, 7, 0); W.edge("door", 39, 7, 40, 7, 0)
    local far = W.room(W.record(40, 4, 5, 5), "farshop", 40, 4, 5, 5, 0)
    local scope = Places.scope(W.square(7, 7, 0))
    local list = Places.neighbours(scope, 15)
    assert(#list == 1 and list[1].scope.rooms[1].building == rec, "the building whose door is 4 tiles from ours, not the one 29 away")
    assert(math.abs(list[1].distance - 4) < 1e-9, tostring(list[1].distance))
    assert(#Places.neighbours(scope, 3) == 0, "not within 3")
    assert(#Places.neighbours(scope, 40) == 2, "both within 40")
    -- A wall near is no entrance: a shop whose only door is on its far side does not qualify by the near wall.
    local back = W.record(15, 12, 5, 5)
    W.room(back, "backshop", 15, 12, 5, 5, 0)
    W.yard(10, 10, 19, 20, 0); W.edge("door", 17, 17, 17, 18, 0)         -- its door faces away, 11 tiles down
    local fronts = Places.neighbours(scope, 6)
    for _, entry in ipairs(fronts) do assert(entry.scope.rooms[1].building ~= back, "its wall is 3 tiles off but its door 11") end
    -- The settings carry over: a floors cap applies to each building searched.
    local near = Places.neighbours(scope, 15, {mode = "building", up = nil, down = nil})[1].scope
    assert(#near.floors == 2, "the whole building: both floors")
    near = Places.neighbours(scope, 15, {mode = "floor"})[1].scope
    assert(#near.floors == 1 and near.floors[1] == 0, "this floor only: the ground floor of each")
    near = Places.neighbours(scope, 15, {mode = "building", up = 0, down = 0})[1].scope
    assert(#near.floors == 1, "no floors up or down")
    near = Places.neighbours(scope, 15, {mode = "room"})[1].scope
    assert(near.mode == "room" and #near.floors == 1 and near.home.name == "shop", "this room: the room it is entered by, and what is open to it")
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
    assert(target.reachBound == "vehicle" and not target.radiusBound, "a car's way is bounded by the vehicle distance, not by the radius")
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
    assert(find(p, "food"), "exact tiles: its trunk is within the distance, so it is read")
    -- With the trunk past the distance (11 tiles) the car's other tiles do not bring it in, in either mode.
    vehicle.center, vehicle.area = W.square(18, 7, 0), W.square(21, 7, 0); c.square = vehicle.area
    Nearby.invalidate(p)
    assert(not find(p, "food"), "exact tiles: a trunk outside the limit does not count because the car's middle is inside")
    setting.area = "rooms"; Nearby.invalidate(p)
    assert(find(p, "food"), "whole vehicles: any tile of the car within, and all of it is read")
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
    W.yard(10, 0, 14, 9, 0); W.edge("door", 14, 7, 15, 7, 0)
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
    assert(Hints.lookedEmpty(memory, t.key:gsub("^unknown:", ""), unopened, now))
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
    local trip = {routeLimit = 2 * 10}      -- twice a radius of 10, exactly
    local p = person(0, 0)
    local over = false
    local function walk(x, y) p.sq = W.square(x, y, 0); return Outdoors.overBudget(p, trip) end
    assert(not walk(0, 0))
    for x = 5, 20, 5 do over = walk(x, 0) end
    assert(not over, "20 tiles of walking is twice a radius of 10, and no more")
    over = walk(21, 0); assert(over, "21 is past it: the target is out of reach")
    -- A floor is climbed, not walked: only the ground covered counts.
    trip = {routeLimit = 20}
    local q = person(0, 0, 0)
    Outdoors.overBudget(q, trip)
    q.sq = W.square(0, 0, 1)
    local _, walked = Outdoors.overBudget(q, trip)
    assert(walked == 0, tostring(walked))
    -- A trip with no limit (what is inside the building) is never cut short.
    assert(not Outdoors.overBudget(person(0, 0), {}))
end
print("PASS a walk may run to twice the radius, then the target is out of reach")

-- ======================================================================= second round
-- A watching gap is not quiet: a zombie seen, then 200 seconds nobody looked, then the first clear look.
do
    world()
    local p = person(7, 7)
    p.zombiesSeen = 1
    Danger.quietFor(Body.of(p),now + 1000)
    p.zombiesSeen = 0
    now = now + 201000                 -- no job running, nothing watched
    Danger.quietFor(Body.of(p),now)
    assert(not Outdoors.gate(p, now, "vehicle") and not Outdoors.gate(p, now, "yard"), "nothing is credited for time nobody was watching")
    quiet(p, 125)
    assert(Outdoors.gate(p, now, "yard"), "two watched quiet minutes are")
end
print("PASS quiet is not credited across a gap in the watching")

-- Stop is not a way round the pause after a follower; nor is being very hungry or the dark.
do
    world()
    local p = person(7, 7)
    quiet(p, 200)
    Outdoors.pause(p, now, nil, "followed")
    Outdoors.forget(p)                  -- what Recovery.ended does
    assert(Outdoors.paused(p, now) and not Outdoors.gate(p, now, "yard"), "the pause survives a Stop")
    assert(Outdoors.paused(p, now) and not Outdoors.gate(p, now, "yard", true), "and a critical need does not lift it")
    Outdoors.forget(p, true)
    assert(not Outdoors.paused(p, now), "(a full reset does)")
end
print("PASS the follower pause survives a Stop and a critical need")

-- The ledger: a door whose ground is not loaded is kept for later, not dropped.
do
    world()
    local p = person(9, 7)
    local door = W.square(9, 7, 0):getDoorTo(W.square(10, 7, 0))
    door.open = true
    Outdoors.noteDoor(p, {x = 9, y = 7, z = 0}, {x = 10, y = 7, z = 0}, {x = 7, y = 7, z = 0})
    local hidden = W.world().cells["10:7:0"]
    W.world().cells["10:7:0"] = nil
    assert(Outdoors.settle(p) == 1, "out of sight: the record is kept")
    assert(Outdoors.nextDoor(p, nil, {path = {["9:7:0"] = true}}) == nil, "and not acted on while it cannot be seen")
    W.world().cells["10:7:0"] = hidden
    assert(Outdoors.settle(p) == 1 and Outdoors.nextDoor(p, nil, {path = {["9:7:0"] = true}}), "back in sight, still there to shut")
    door.open = false
    assert(Outdoors.settle(p) == 0, "seen shut: dropped")
end
print("PASS a ledger record whose ground is not loaded is kept")

-- Which ledger doors a trip goes back to: its own (shut ones too, the way in opens them), and an older one only when it
-- is open and right on this trip's path; an old one elsewhere waits for a trip that passes it.
do
    world()
    local p = person(9, 7)
    local door = W.square(9, 7, 0):getDoorTo(W.square(10, 7, 0))
    door.open = true
    Outdoors.noteDoor(p, {x = 9, y = 7, z = 0}, {x = 10, y = 7, z = 0}, {x = 7, y = 7, z = 0}, "earlier")
    assert(Outdoors.nextDoor(p, nil, {tag = "now", path = {["30:30:0"] = true}}) == nil, "an old open door far from the path: left")
    assert(Outdoors.nextDoor(p, nil, {tag = "now"}) == nil, "no path, no detour")
    assert(Outdoors.nextDoor(p, nil, {tag = "now", path = {["8:8:0"] = true}}), "an old open door within three tiles of the path")
    door.open = false
    assert(Outdoors.nextDoor(p, nil, {tag = "now", path = {["9:7:0"] = true}}) == nil, "an old door that is shut is not gone back for")
    assert(Outdoors.nextDoor(p, nil, {tag = "earlier"}), "this trip's own, shut as it is (the way in opens it)")
end
print("PASS a trip goes back only to its own doors and to old open ones on its path")

-- A car is found again by its script and place, not by the game's short runtime number.
do
    world()
    local p = person(7, 7)
    local one, partOne = car(12, 7)
    function one:getScriptName() return "Base.CarNormal" end
    local leafOne = {open = true}
    function leafOne:isOpen() return self.open end
    local doorPart = {leaf = leafOne}
    function doorPart:getId() return "TrunkDoor" end
    function doorPart:getDoor() return self.leaf end
    one.doors.TrunkDoor = doorPart
    function one:getId() return 41 end
    Outdoors.noteCar(p, one, doorPart)
    local other = car(30, 7)                       -- the same script, elsewhere, with the id the first one had
    function other:getScriptName() return "Base.CarNormal" end
    function other:getId() return 41 end
    other.doors.TrunkDoor = doorPart
    function one:getId() return 99 end            -- the first one has a new number after a load
    local part, vehicle = Outdoors.carPart(Outdoors.ledger(p).cars[1])
    assert(part == doorPart and vehicle == one, "the car that stands where it was, whatever its number")
    one.center, one.area = W.square(20, 7, 0), W.square(21, 7, 0)    -- it was driven away
    local gone, _, loaded = Outdoors.carPart(Outdoors.ledger(p).cars[1])
    assert(gone == nil and loaded == true, "where it stood is loaded and it is not there")
    assert(Outdoors.settle(p) == 0, "so the record goes")
    Outdoors.noteCar(p, other, doorPart)
    W.world().cells["30:7:0"] = nil
    assert(Outdoors.settle(p) == 1, "a car out of sight is kept")
end
print("PASS a car on the ledger is found by script and place, and kept while out of sight")

-- A neighbour's garage obeys the vehicle distance; exact tiles from outdoors read a trunk inside the circle.
do
    world()
    setting.buildings = true
    W.edge("door", 14, 7, 15, 7, 0)
    local rec = W.record(15, 4, 5, 5)
    local shop = W.room(rec, "garage", 15, 4, 5, 5, 0)
    local p = person(7, 7)
    local vehicle = car(17, 6)
    vehicle.center.def, vehicle.area.def = shop, shop
    vehicle.center.getVehicleContainer = function() return vehicle end
    vehicle.area.getVehicleContainer = function() return vehicle end
    setting.vehicles = 0
    quiet(p, 200)
    assert(not find(p, "food"), "the neighbour's garage trunk is a car: vehicle distance 0 leaves it alone")
    setting.vehicles = 10; Nearby.invalidate(p)
    local t = find(p, "food")
    assert(t and t.vehicle, "with the distance on it is read, as a car")
    setting.buildings = false
    -- From outside: the trunk is in the circle, the car's middle is not.
    W.world().cells = W.world().cells
    local q = person(24, 7)
    local far = car(28, 7)                          -- middle 4 tiles off, trunk (29,7) 5 tiles
    setting.area = "tiles"
    local list = Outdoors.vehiclesNear(q, 24, 7, 0, 5, "tiles")
    local found
    for _, entry in ipairs(list) do if entry.vehicle == far then found = entry end end
    assert(found and found.within(far.area) and not found.within(W.square(40, 7, 0)), "exact tiles: the trunk inside the circle")
    setting.area = "rooms"
end
print("PASS a neighbour's garage obeys the vehicle distance, and exact tiles read what is inside the circle")

-- The way out is charged only from the first step outside.
do
    world()
    local trip = {routeLimit = 20, reachBound = "vehicle"}
    local p = person(1, 1)                          -- in the kitchen
    p.sq = W.square(1, 1, 0)
    assert(not Outdoors.overBudget(p, trip))
    for _, x in ipairs({3, 5, 7}) do p.sq = W.square(x, 1, 0); assert(not Outdoors.overBudget(p, trip), "indoors is not charged") end
    p.sq = W.square(9, 7, 0)
    assert(not Outdoors.overBudget(p, trip))
    assert(not trip.outsideSeen)
    p.sq = W.square(10, 7, 0)
    Outdoors.overBudget(p, trip)
    assert(trip.outsideSeen, "outside from here")
    p.sq = W.square(30, 7, 0)
    assert(not Outdoors.overBudget(p, trip), "20 tiles from the door is the limit")
    p.sq = W.square(31, 7, 0)
    assert(Outdoors.overBudget(p, trip), "21 is not")
end
print("PASS the route limit for a car or building is measured from the door, not from where the survivor began")

-- Walking the rooms of the next building is bounded like going to it: the stop carries the building's own limit.
do
    world()
    setting.buildings = true
    W.edge("door", 14, 7, 15, 7, 0)
    local rec = W.record(15, 4, 10, 5)
    W.room(rec, "front", 15, 4, 5, 5, 0)
    W.room(rec, "back", 20, 4, 5, 5, 0, true)                 -- its ground has not loaded
    for y = 4, 8 do W.edge("open", 19, y, 20, y, 0) end
    local p = person(7, 7)
    quiet(p, 200)
    local t = find(p, "food")
    assert(t and t.explore and t.outdoor and t.building and t.reachBound == "building", "a walk toward the back room: " .. tostring(t and t.reachBound))
    setting.buildings = false
end
print("PASS exploring the next building carries the building's own route limit")

-- ... and, with exact tiles, only toward what is within that distance of the door: the rear room is nine tiles on.
do
    world()
    setting.buildings, setting.area, setting.distance = true, "tiles", 7
    W.edge("door", 14, 7, 15, 7, 0)
    local rec = W.record(15, 4, 10, 5)
    W.room(rec, "front", 15, 4, 5, 5, 0)
    W.room(rec, "back", 20, 4, 5, 5, 0, true)
    for y = 4, 8 do W.edge("open", 19, y, 20, y, 0) end
    local p = person(7, 7)
    quiet(p, 200)
    local t = find(p, "food")
    assert(not (t and t.explore), "no waypoint toward a room that is out of the distance: " .. tostring(t and t.square:getX()))
    setting.buildings, setting.area, setting.distance = false, "rooms", 15
end
print("PASS exact tiles: no waypoint next door beyond the building distance")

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

-- ======================================================================= after the reviews
MoodleType = {THIRST = "thirst", HUNGRY = "hungry"}
local function dying(p, level)
    p.hunger = level
    function p:getMoodles() return {getMoodleLevel = function(_, kind) return kind == "hungry" and self.hunger or 0 end} end
end

-- A car is not found again as a piece of the yard: with the vehicle distance off it is not a target, and with it
-- on it keeps the cars' own, longer quiet, however the tile scan reads the square it stands on.
do
    world()
    local p = person(7, 7)
    local vehicle = car(12, 7)
    vehicle.center.getVehicleContainer = function() return vehicle end
    vehicle.area.getVehicleContainer = function() return vehicle end
    setting.vehicles = 0
    quiet(p, 125)
    assert(not find(p, "food"), "vehicle distance off: the car five tiles away is not rediscovered as yard stock")
    setting.vehicles = 10; Nearby.invalidate(p)
    assert(not find(p, "food"), "125 quiet seconds are enough for the yard, not for a car")
    quiet(p, 60); Nearby.invalidate(p)
    local t = find(p, "food")
    assert(t and t.vehicle and t.outdoor, "three minutes: the car, as a car")
end
print("PASS a car is never rediscovered as yard stock")

-- A car in a garage of the building is an indoor target: no quiet spell, no outdoor setting, no way out.
do
    world()
    local p = person(7, 7)
    local garage = W.room(W.houseData().rec, "garage", 10, 0, 4, 4, 0)       -- on the yard's ground, part of the record
    W.edge("door", 9, 2, 10, 2, 0)
    local vehicle = car(11, 1)
    vehicle.center.def, vehicle.area.def = garage, garage
    vehicle.center.getVehicleContainer = function() return vehicle end
    vehicle.area.getVehicleContainer = function() return vehicle end
    Places.forget()
    setting.trips = "never"
    local scope = Places.scope(W.square(7, 7, 0))
    assert(Places.contains(scope, vehicle.center), "the garage is a room of this place")
    local t = find(p, "food")
    assert(t and t.part and not t.outdoor and not t.vehicle, "a car inside the building is an indoor target even with outdoor trips never")
end
print("PASS a car inside the building is an indoor target")

-- Dying: the yard may not wait; nothing else about the rules gives.
do
    world()
    local p = person(7, 7)
    dying(p, 4)
    W.furniture(12, 7, 0, {W.item({food = true})})
    assert(find(p, "food").outdoor, "dying of hunger, nothing in view: the crate, with no quiet spell")
    daylight = 0.05
    Nearby.invalidate(p)
    assert(find(p, "food"), "and no light either")
    p.zombiesSeen = 1; Nearby.invalidate(p)
    assert(not find(p, "food"), "never with a zombie in view")
    p.zombiesSeen = 0
    setting.trips = "never"; Nearby.invalidate(p)
    assert(not find(p, "food"), "never means never, even then")
    setting.trips = "quiet"; dying(p, 3); Nearby.invalidate(p)
    assert(not find(p, "food"), "merely very hungry still waits for a quiet spell")
    -- Cars and other buildings are not part of that.
    dying(p, 4); W.vehicles = {}
    local vehicle = car(14, 7)
    Nearby.invalidate(p)
    local t = find(p, "food")
    assert(t and not t.vehicle, "the crate, not the car")
    Outdoors.pause(p, now, nil, "test")
    assert(not find(p, "food"), "the pause after a follower holds even for a dying survivor: it is a zombie just behind the door")
    Outdoors.forget(p, true); Danger.quietFor(Body.of(p),now)
    Nearby.invalidate(p)
    zombie(13, 7); Danger.quietFor(Body.of(p),now + 1000)
    assert(not find(p, "food"), "and a zombie close by that is not in view keeps even a dying survivor in")
end
print("PASS a survivor dying of hunger may step into the yard when nothing is in view, and only the yard")

-- Indoor unopened containers come before outdoor known stock, unless the need is critical.
do
    world()
    local p = person(7, 7)
    W.furniture(12, 7, 0, {W.item({food = true})})                  -- known food in the yard
    local cupboard = W.furniture(6, 1, 0, {}, false)                 -- an unopened cupboard indoors
    quiet(p, 130)
    local t = find(p, "food")
    assert(t and t.unknown and t.container == cupboard and not t.outdoor, "the cupboard first, though the crate is known")
    dying(p, 4); Nearby.invalidate(p)
    t = find(p, "food")
    assert(t and t.outdoor and not t.unknown, "dying: the known food outside before opening cupboards")
end
print("PASS indoor unopened containers come before known stock outside unless the need is critical")

-- What the survivor would fetch is what the forecast and the Supplies tab count.
do
    world()
    local p = person(7, 7)
    local vehicle, part, c = car(12, 7)
    local leaf = {open = false, locked = true}
    function leaf:isOpen() return self.open end
    function leaf:isLocked() return self.locked end
    local door = {}
    function door:getDoor() return leaf end
    function door:getId() return "TrunkDoor" end
    function door:getInventoryItem() return {} end
    function door:getVehicle() return vehicle end
    vehicle.doors.TrunkDoor = door
    local yard = W.furniture(13, 8, 0, {W.item({food = true})})
    quiet(p, 200)
    local scan = Nearby.scan(p, p:getSquare(), 10)
    assert(#scan.food == 2, "the raw scan sees both: " .. #scan.food)
    local seen = Nearby.fetchable(p, scan)
    assert(#seen.food == 1 and not seen.food[1].vehicle, "the locked car without its key is not fetched; the yard crate is")
    setting.trips = "never"
    seen = Nearby.fetchable(p, scan)
    assert(#seen.food == 0, "never: nothing outside counts")
    setting.trips = "quiet"; zombie(15, 7); quiet(p, 1)
    seen = Nearby.fetchable(p, scan)
    assert(#seen.food == 1, "a quiet spell is only about when: the crate still counts, so a survivor leaving is not told it has no food")
    p.zombiesSeen = 1
    seen = Nearby.fetchable(p, scan)
    assert(#seen.food == 0, "a zombie in view now: nothing outside counts")
    p.zombiesSeen = 0
    -- What a failed approach has put aside does not count either.
    local rejected = {}
    local SurvivalRoute = require "SecondNature/Autopilot/SurvivalRoute"
    for _, entry in ipairs(scan.food) do
        if not entry.vehicle then
            local target = {}
            for field, value in pairs(entry) do target[field] = value end
            target.key = "food:" .. entry.key
            SurvivalRoute.reject(rejected, target, "food", now)
        end
    end
    seen = Nearby.fetchable(p, scan, rejected)
    assert(#seen.food == 0, "the crate the survivor could not reach is not food it counts on")
    -- Another building the survivor will not walk to is no part of what is searched.
    setting.buildings = true
    W.edge("door", 14, 7, 15, 7, 0)
    local rec = W.record(15, 4, 5, 5); W.room(rec, "shop", 15, 4, 5, 5, 0); W.furniture(17, 7, 0, {W.item({food = true})})
    Places.forget(); Nearby.invalidate(p)
    zombies[1].x = 70; quiet(p, 200)
    scan = Nearby.scan(p, p:getSquare(), 10)
    assert(#scan.neighbours == 1 and #Nearby.fetchable(p, scan).neighbours == 1)
    setting.trips = "never"
    assert(#Nearby.fetchable(p, scan).neighbours == 0, "going out is never: the next building is not searched")
    local label = require("SecondNature/Autopilot/Supplies").place
    setting.trips = "quiet"
    local named = label and label(Nearby.fetchable(p, scan))
    setting.buildings = false
end
print("PASS the forecast and the Supplies tab count only what the survivor would fetch")

-- A building next door too big to read in one scan: exploring it reads the rest by sections, without error.
do
    world()
    setting.buildings = true
    local p = person(7, 7)
    W.edge("door", 14, 1, 15, 1, 0)
    local rec = W.record(15, 0, 130, 125)
    W.room(rec, "warehouse", 15, 0, 130, 125, 0)               -- 16,250 tiles: past the 16,000 the scan reads
    W.furniture(16, 1, 0, {}, true)                            -- an opened, empty container in its first section
    quiet(p, 200)
    local ok, result = pcall(find, p, "food")
    assert(ok, tostring(result))
    -- (A few sections are read per look, nearest first; nothing to eat there yet, so nothing is chosen yet.)
    assert(result == nil or result.building, "and nothing outside the next building is chosen")
    setting.buildings = false
end
print("PASS a warehouse next door past the scan budget is explored by sections")

-- A gap with no wall is a way out of the building, with no door to shut.
do
    world()
    W.edge("open", 9, 3, 10, 3, 0)
    local scope = Places.scope(W.square(7, 7, 0))
    local gap
    for _, d in ipairs(Places.doors(scope.place)) do if d.gap then gap = d end end
    assert(gap and gap.y == 3, "the open frame is a way out")
end
print("PASS an opening with no wall counts as a way out")

-- A door is only ever queued to be shut when it is open this moment and the survivor stands beside it; whatever the
-- action does on a server, nothing is queued otherwise.
do
    world()
    local p = person(9, 7)
    local door = W.square(9, 7, 0):getDoorTo(W.square(10, 7, 0))
    local spec = {ax = 9, ay = 7, bx = 10, by = 7, z = 0}
    assert(Outdoors.doorBeside(p, spec) == nil, "a shut door is not queued")
    door.open = true
    assert(Outdoors.doorBeside(p, spec) == door, "open, with the survivor on its tile: queued")
    p.sq = W.square(10, 7, 0)
    assert(Outdoors.doorBeside(p, spec) == door, "from the other side too")
    p.sq = W.square(10, 8, 0)
    assert(Outdoors.doorBeside(p, spec) == nil, "not from a tile that only touches it")
    p.sq = W.square(8, 7, 0)
    assert(Outdoors.doorBeside(p, spec) == nil, "nor from a step away")
    p.sq = W.square(9, 7, 1)
    assert(Outdoors.doorBeside(p, spec) == nil, "nor from another floor")
end
print("PASS a door is only queued to be shut when it is open now and the survivor is beside it")

-- ======================================================================= third round
-- The mod's own actions are the ones queued where they exist (they check again when they complete, on the server too);
-- the stock ones where they do not.
do
    world()
    local p = person(7, 7)
    local door = W.square(9, 7, 0):getDoorTo(W.square(10, 7, 0))
    local function class(name) return {new = function() return {name = name} end} end
    ISOpenCloseDoor, ISOpenVehicleDoor, ISUnlockVehicleDoor = class("stock close"), class("stock open"), class("stock unlock")
    SNCloseDoor, SNOpenVehicleDoor, SNUnlockVehicleDoor = class("sn close"), class("sn open"), class("sn unlock")
    assert(Outdoors.closeAction(p, door).name == "sn close", "a door is shut by the mod's action")
    local vehicle = car(12, 7)
    local leaf = {open = false, locked = true}
    function leaf:isOpen() return self.open end
    function leaf:isLocked() return self.locked end
    local part = {}
    function part:getDoor() return leaf end
    function part:getId() return "TrunkDoor" end
    p.getInventory = function() return {haveThisKeyId = function() return {} end} end
    local actions = Outdoors.openActions(p, vehicle, part)
    assert(#actions == 2 and actions[1].name == "sn unlock" and actions[2].name == "sn open", "a locked trunk with its key: the mod's unlock, then its open")
    SNCloseDoor, SNOpenVehicleDoor, SNUnlockVehicleDoor = nil, nil, nil
    assert(Outdoors.closeAction(p, door).name == "stock close", "where the mod's class is not there, the stock one")
    actions = Outdoors.openActions(p, vehicle, part)
    assert(actions[1].name == "stock unlock" and actions[2].name == "stock open")
    ISOpenCloseDoor, ISOpenVehicleDoor, ISUnlockVehicleDoor = nil, nil, nil
end
print("PASS the mod's own door and car actions are queued where they exist")

-- A zombie that came close a moment ago counts for a dying survivor's yard trip: read fresh, not from the last second's look.
do
    world()
    local p = person(7, 7)
    quiet(p, 10)
    assert(Outdoors.gate(p, now, "yard", true), "nothing close: the yard, dying")
    zombie(11, 7)                                 -- four tiles away, in no list the last look had
    now = now + 100
    assert(not Outdoors.gate(p, now, "yard", true), "a zombie four tiles away 100 ms after a clear look stops it")
end
print("PASS the dying survivor's yard gate reads proximity fresh")

-- Two cars of one model close together: the ledger finds the one it saved, by its key id, and by being nearest when
-- no key id was saved.
do
    world()
    local p = person(7, 7)
    local a, b = car(12, 7), car(14, 7)
    local function trunk(vehicle, key)
        local leaf = {open = true}
        function leaf:isOpen() return self.open end
        local part = {leaf = leaf}
        function part:getId() return "TrunkDoor" end
        function part:getDoor() return self.leaf end
        vehicle.doors.TrunkDoor = part
        function vehicle:getScriptName() return "Base.CarNormal" end
        function vehicle:getKeyId() return key end
        return part
    end
    trunk(a, 11); local partB = trunk(b, 22)
    Outdoors.noteCar(p, b, partB)
    local entry = Outdoors.ledger(p).cars[1]
    local part, vehicle = Outdoors.carPart(entry)
    assert(vehicle == b and part == partB, "the second car, though the first is listed first")
    entry.keyId = nil
    part, vehicle = Outdoors.carPart(entry)
    assert(vehicle == b, "without a key id, the nearest to where it stood")
end
print("PASS two cars of one model are told apart on the ledger")

-- The ledger is kept in a file (Core/Data/Store, one per survivor and world), never sent with the survivor's data, and
-- written only when it changes. An old record whose door is loaded and open is never dropped.
do
    world()
    local p = person(9, 7)
    local sent, writes, files = 0, 0, {}
    modData = {SecondNature = {world = "77"}}
    function p:transmitModData() sent = sent + 1 end
    getFileWriter = function(name)
        local buf = {}
        return {write = function(_, t) buf[#buf + 1] = t end, close = function() files[name] = table.concat(buf); writes = writes + 1 end}
    end
    getFileReader = function(name)
        local text = files[name]
        if not text then return nil end
        local lines = {}
        for l in text:gmatch("[^\n]+") do lines[#lines + 1] = l end
        local i = 0
        return {readLine = function() i = i + 1; return lines[i] end, close = function() end}
    end
    local Store = require "SecondNature/Core/Data/Store"
    local key = "autopilot/sp-Save-" .. modData.SecondNature.world .. "/-Ann-Doe-0/opened"
    local door = W.square(9, 7, 0):getDoorTo(W.square(10, 7, 0))
    door.open = true
    Outdoors.noteDoor(p, {x = 9, y = 7, z = 0}, {x = 10, y = 7, z = 0}, {x = 7, y = 7, z = 0})
    local written = writes
    assert(written >= 2 and sent == 0 and p.data.SecondNatureOpened == nil, "written, not sent, and nothing put in the survivor's data")
    assert(Store.load(key).doors[1].key == "9:7|10:7|0", "in the survivor's own file")
    for _ = 1, 5 do assert(Outdoors.settle(p) == 1) end
    Outdoors.dropDoor(p, "no such door")
    assert(writes == written, "a settle or a drop that changes nothing writes nothing")
    Outdoors.reloadLedger(p)
    assert(#Outdoors.ledger(p).doors == 1 and Outdoors.ledger(p).doors[1].key == "9:7|10:7|0", "read back from the file")
    door.open = false
    assert(Outdoors.settle(p) == 0 and writes > written, "one that drops a record writes it")
    -- Old and open and loaded: kept. Old and out of sight: let go.
    local hours = 0
    getGameTime = function() return {getWorldAgeHours = function() return hours end} end
    door.open = true
    Outdoors.noteDoor(p, {x = 9, y = 7, z = 0}, {x = 10, y = 7, z = 0}, {x = 7, y = 7, z = 0})
    hours = 40
    assert(Outdoors.settle(p) == 1, "a loaded door that is open is never let go, however old")
    local hidden = W.world().cells["10:7:0"]
    W.world().cells["10:7:0"] = nil
    assert(Outdoors.settle(p) == 0, "one that cannot be checked any more is")
    W.world().cells["10:7:0"] = hidden
    getGameTime, getFileWriter, getFileReader = nil, nil, nil
    client = false
end
print("PASS the ledger is kept in a file, written only on change, and an open loaded door is never let go")

-- A zombie in view only through a window or in the street is not a zombie in the room.
do
    world()
    local p = person(7, 7)
    assert(not Outdoors.sightedFromInside(p), "none listed: nothing says where the one in view is")
    zombie(20, 7)
    assert(Outdoors.sightedFromInside(p), "one in the street, 13 tiles off: seen from inside")
    zombies[1].x = 60; frame()
    assert(Outdoors.sightedFromInside(p), "a far one is no more reason to stop than a near one")
    zombies[1].x = 11; frame()
    assert(not Outdoors.sightedFromInside(p), "four tiles from the survivor, at the door: close")
    zombies[1].x, zombies[1].y = 6, 7; frame()
    assert(not Outdoors.sightedFromInside(p), "in the house with it: not a window")
    zombies[1].x = 20; frame()
    local q = person(12, 7)
    assert(not Outdoors.sightedFromInside(q), "a survivor outside is not looking out of a window")
    -- Every loaded zombie counts: 700 far off in the street, and the 650th is in the house with the survivor.
    zombies = {}
    for i = 1, 700 do zombie(i == 650 and 6 or 100 + i, 7) end
    assert(not Outdoors.sightedFromInside(p), "the 650th loaded zombie, in the house: not a window")
end
print("PASS a zombie in the street is told from one in the building")

-- A building at the end of a long street: every building near a door is searched until the tile budget is spent, not the
-- first twelve.
do
    world()
    setting.buildings, setting.distance = true, 30
    W.yard(11, 0, 14, 40, 0)
    for k = 0, 12 do
        local y = 4 + 2 * k
        local rec = W.record(15, y, 2, 2)
        W.room(rec, "shop" .. k, 15, y, 2, 2, 0)
        W.edge("door", 14, y, 15, y, 0)
    end
    W.furniture(16, 28, 0, {W.item({food = true})})           -- in the thirteenth, the farthest
    local p = person(7, 7)
    Places.forget(); Nearby.invalidate(p)
    quiet(p, 200)
    local list = Places.neighbours(Places.scope(W.square(7, 7, 0)), 30)
    assert(#list == 13, "all thirteen are found: " .. #list)
    local t = find(p, "food")
    assert(t and t.building and t.square:getY() == 28, "and the only food is in the last of them")
    setting.buildings, setting.distance = false, 15
end
print("PASS no building near a door is left out by a fixed cap")

-- Exact tiles next door: a waypoint is held to the distance of the home door, not only the tiles read.
do
    world()
    setting.buildings, setting.distance, setting.area = true, 7, "tiles"
    W.edge("door", 14, 7, 15, 7, 0)
    local rec = W.record(15, 4, 10, 5)
    W.room(rec, "shop", 15, 4, 10, 5, 0)
    local p = person(7, 7)
    Places.forget(); Nearby.invalidate(p)
    quiet(p, 200)
    local scan = Nearby.scan(p, p:getSquare(), 10)
    assert(scan.neighbourSection, "exact tiles carry the section test")
    assert(scan.neighbourSection({x1 = 15, y1 = 4, x2 = 23, y2 = 12}), "the front of the shop is within seven tiles of the door at (9,7)")
    assert(not scan.neighbourSection({x1 = 18, y1 = 4, x2 = 26, y2 = 12}), "the rear of it is not: nine tiles")
    setting.buildings, setting.distance, setting.area = false, 15, "rooms"
end
print("PASS exact tiles hold a neighbour's waypoints to the building distance")

-- The forecast asks the same questions of a food it cannot use as of the food it would fetch.
do
    world()
    local p = person(7, 7)
    local vehicle, part, c = car(12, 7)
    c.items = {{kind = "Food", reason = "needs a can opener"}}
    local leaf = {open = false, locked = true}
    function leaf:isOpen() return self.open end
    function leaf:isLocked() return self.locked end
    local door = {}
    function door:getDoor() return leaf end
    function door:getId() return "TrunkDoor" end
    function door:getInventoryItem() return {} end
    function door:getVehicle() return vehicle end
    vehicle.doors.TrunkDoor = door
    quiet(p, 200)
    local scan = Nearby.scan(p, p:getSquare(), 10)
    assert(scan.unusable, "the raw scan sees food it cannot use")
    local seen = Nearby.fetchable(p, scan)
    assert(seen.unusable == nil and #seen.unusables == 0, "in a locked trunk with no key it is not said to be the trouble: " .. tostring(seen.unusable))
    p.getInventory = function() return {haveThisKeyId = function() return {} end} end
    seen = Nearby.fetchable(p, scan)
    assert(seen.unusable == "needs a can opener", "with the key it is")
    p.getInventory = function() return {haveThisKeyId = function() return nil end} end
    -- A room that approaches failed on is left alone by the forecast as by the search.
    local SurvivalRoute = require "SecondNature/Autopilot/SurvivalRoute"
    world()
    p = person(7, 7)
    local a = W.furniture(6, 1, 0, {W.item({food = true})})
    local b = W.furniture(7, 1, 0, {W.item({food = true})})
    local d = W.furniture(8, 1, 0, {W.item({food = true})})
    -- (One room object per room, as the game has: the rejections are kept by it.)
    local pantryRoom, hallRoom = W.square(6, 1, 0):getRoom(), p:getSquare():getRoom()
    for _, x in ipairs({6, 7, 8}) do local sq = W.square(x, 1, 0); function sq:getRoom() return pantryRoom end end
    function p:getSquare() local sq = self.sq; function sq:getRoom() return hallRoom end; return sq end
    scan = Nearby.scan(p, p:getSquare(), 10)
    assert(#scan.food == 3)
    local rejected = {}
    local count = 0
    for _, entry in ipairs(scan.food) do
        if count < 2 then
            count = count + 1
            local target = {}
            for field, value in pairs(entry) do target[field] = value end
            target.key = "food:" .. entry.key
            SurvivalRoute.reject(rejected, target, "food", now)
            SurvivalRoute.rejectRoom(rejected, target, p:getSquare(), now)
        end
    end
    local kept = Nearby.fetchable(p, scan, rejected)
    assert(#kept.food == 0, "two failed approaches in the pantry put the whole room aside: " .. #kept.food)
end
print("PASS the forecast honours the part, the lock and the whole-room rejection")

-- ======================================================================= fourth round
-- Unloaded squares are counted apart: the pantry tile is inside, a tile of the yard is outside.
do
    world()
    local p = person(7, 7)
    local before = Nearby.scan(p, p:getSquare(), 10)
    W.world().cells["6:1:0"] = nil
    Nearby.invalidate(p)
    local scan = Nearby.scan(p, p:getSquare(), 10)
    assert(scan.unloadedSquares > before.unloadedSquares and scan.unloadedOutside == before.unloadedOutside,
        "an indoor tile: unloaded, not outside")
    W.world().cells["11:5:0"] = nil
    Nearby.invalidate(p)
    local again = Nearby.scan(p, p:getSquare(), 10)
    assert(again.unloadedOutside == scan.unloadedOutside + 1, "a tile of the yard is outside")
end
print("PASS unloaded squares inside and outside the building are counted apart")

-- Which actions: the mod's own where the server has them, the stock ones where it does not (a client that loads the
-- mod through LuaBuddy, whose server has not listed it).
do
    world()
    local p = person(7, 7)
    local door = W.square(9, 7, 0):getDoorTo(W.square(10, 7, 0))
    local function class(name) return {new = function() return {name = name} end} end
    ISOpenCloseDoor, SNCloseDoor = class("stock"), class("sn")
    local before = {isClient, getActivatedMods}
    isClient = function() return false end
    assert(Outdoors.closeAction(p, door).name == "sn", "single player has the mod")
    isClient = function() return true end
    local listed = {}
    getActivatedMods = function() return {contains = function(_, id) return listed[id] == true end} end
    assert(Outdoors.closeAction(p, door).name == "stock", "a server that does not list the mod cannot build the mod's action")
    listed.SecondNature = true
    assert(Outdoors.closeAction(p, door).name == "sn", "one that lists it can")
    getActivatedMods = nil
    assert(Outdoors.closeAction(p, door).name == "stock", "no list to read: the stock action")
    isClient, getActivatedMods = before[1], before[2]
    ISOpenCloseDoor, SNCloseDoor = nil, nil
end
print("PASS the mod's own actions are queued only where the server lists the mod")

-- Two same-model cars: both trunks are recorded, and a car is shut only from beside it.
do
    world()
    local p = person(7, 7)
    local a, b = car(12, 7), car(14, 7)
    local parts = {}
    for index, vehicle in ipairs({a, b}) do
        local leaf = {open = true}
        function leaf:isOpen() return self.open end
        local part = {leaf = leaf}
        function part:getId() return "TrunkDoor" end
        function part:getDoor() return self.leaf end
        function part:getVehicle() return vehicle end
        function part:getArea() return "TruckBed" end
        vehicle.doors.TrunkDoor = part
        function vehicle:getScriptName() return "Base.CarNormal" end
        local key = index * 11
        function vehicle:getKeyId() return key end
        parts[index] = part
    end
    Outdoors.noteCar(p, a, parts[1]); Outdoors.noteCar(p, b, parts[2])
    assert(#Outdoors.ledger(p).cars == 2, "each trunk has its record: " .. #Outdoors.ledger(p).cars)
    Outdoors.noteCar(p, b, parts[2])
    assert(#Outdoors.ledger(p).cars == 2, "the same trunk is not recorded twice")
    p.sq = W.square(13, 7, 0)
    assert(#Outdoors.openCarsNear(p, 4) == 1 and Outdoors.openCarsNear(p, 4)[1] == parts[1], "on the first car's access tile: that car")
    p.sq = W.square(15, 7, 0)
    assert(#Outdoors.openCarsNear(p, 4) == 1 and Outdoors.openCarsNear(p, 4)[1] == parts[2], "on the second's: that one")
    p.sq = W.square(12, 6, 0)
    assert(#Outdoors.openCarsNear(p, 4) == 0, "a tile beside the access tile, a clear diagonal away: not shut from there")
    p.sq = W.square(7, 7, 0)
    assert(#Outdoors.openCarsNear(p, 4) == 0, "from the hall, far off: neither")
end
print("PASS both trunks of two close cars are recorded, and cars are shut only from beside them")

-- A remembered stop in a building that no longer qualifies at the distance now set is not walked to.
do
    world()
    setting.buildings, setting.distance = true, 15
    W.edge("door", 14, 7, 15, 7, 0)
    local rec = W.record(15, 4, 5, 5)
    local shop = W.room(rec, "shop", 15, 4, 5, 5, 0)
    local p = person(7, 7)
    Places.forget()
    W.furniture(17, 7, 0, {W.item({food = true})})
    local source = W.square(17, 7, 0)
    assert(Outdoors.buildingQualifies(p, p:getSquare(), source), "within 15 tiles of the door")
    setting.distance = 3
    assert(not Outdoors.buildingQualifies(p, p:getSquare(), source), "not within 3: the door is four tiles from ours")
    setting.buildings, setting.distance = false, 15
end
print("PASS a remembered building is asked again whether it is near enough")

-- Exact tiles: the tile chosen to walk to is itself inside the circle, not only its section: the test the walk is given
-- for a tile refuses one nine tiles from the door and accepts one seven tiles from it.
do
    world()
    setting.buildings, setting.area, setting.distance = true, "tiles", 7
    W.edge("door", 14, 7, 15, 7, 0)
    local rec = W.record(15, 4, 10, 5)
    W.room(rec, "front", 15, 4, 5, 5, 0)
    W.room(rec, "back", 20, 4, 5, 5, 0, true)
    for y = 4, 8 do W.edge("open", 19, y, 20, y, 0) end
    local p = person(7, 7)
    Places.forget(); Nearby.invalidate(p)
    quiet(p, 200)
    local seen = {}
    local Explore = require "SecondNature/Autopilot/Explore"
    local original = Explore.next
    Explore.next = function(scope, here, progress, options) seen[#seen + 1] = options; return original(scope, here, progress, options) end
    find(p, "food")
    Explore.next = original
    local theirs
    for _, options in ipairs(seen) do if options.within then theirs = options end end    -- the next building's walk (exact tiles)
    assert(theirs and theirs.permitted, "the next building is walked")
    assert(theirs.permitted(W.square(18, 6, 0)) == false, "a tile nine tiles from the door at (9,7) is not one to walk to")
    assert(theirs.permitted(W.square(16, 7, 0)) == true, "one seven tiles from it is")
    setting.buildings, setting.area, setting.distance = false, "rooms", 15
end
print("PASS exact tiles: the waypoint tile itself is inside the circle")

-- A locked way out stays a way out; a locked door between rooms is a wall.
do
    world()
    W.edge("locked", 9, 7, 10, 7, 0); Places.forget()
    local doors = Places.doors(Places.scope(W.square(7, 7, 0)).place)
    assert(#doors == 1 and doors[1].x == 9, "the survivor's own locked front door is still its way out")
end
print("PASS a locked way out of the building is still a way out")

-- ======================================================================= fifth round
-- A courtyard: the door between the left wing and the courtyard, with the resting spot in the right wing. The tile in
-- the courtyard is nearer the resting spot than the tile inside the door; the home side is still the one inside.
do
    world()
    local rec = W.record(20, 0, 9, 12)
    W.room(rec, "left", 20, 0, 3, 9, 0)
    W.room(rec, "right", 26, 0, 3, 9, 0)
    W.room(rec, "bottom", 20, 9, 9, 3, 0)
    for x = 20, 22 do W.edge("open", x, 8, x, 9, 0) end
    for x = 26, 28 do W.edge("open", x, 8, x, 9, 0) end
    W.yard(23, 0, 25, 8, 0)
    W.edge("door", 22, 4, 23, 4, 0)
    Places.forget()
    local p = person(28, 4)
    Outdoors.noteDoor(p, {x = 22, y = 4, z = 0}, {x = 23, y = 4, z = 0}, {x = 28, y = 4, z = 0})
    local entry = Outdoors.ledger(p).doors[1]
    assert(entry.hx == 22 and entry.hy == 4, "the home side is the tile inside the building, not the courtyard's: " .. entry.hx)
end
print("PASS the home side of a door is the tile inside the origin's building")

-- A shop whose only street door is locked: it is no entrance from outside (it opens from inside, which is another
-- matter), unless the survivor carries its key.
do
    world()
    setting.buildings, setting.distance = true, 15
    W.edge("locked", 14, 7, 15, 7, 0)
    local door = W.square(14, 7, 0):getDoorTo(W.square(15, 7, 0))
    function door:getKeyId() return 5 end
    local rec = W.record(15, 4, 5, 5)
    W.room(rec, "shop", 15, 4, 5, 5, 0)
    W.furniture(17, 7, 0, {W.item({food = true})})
    Places.forget()
    local p = person(7, 7)
    local keys = {}
    p.getInventory = function() return {haveThisKeyId = function(_, id) return keys[id] and {} or nil end} end
    Nearby.invalidate(p)
    quiet(p, 200)
    assert(#Places.neighbours(Places.scope(W.square(7, 7, 0)), 15) == 0, "no entrance from outside without the key")
    assert(not find(p, "food"), "so the shelf in the shop is not walked to")
    keys[5] = true
    Nearby.invalidate(p)
    local t = find(p, "food")
    assert(t and t.building, "with its key it is")
    setting.buildings = false
end
print("PASS a neighbour's locked street door is an entrance only for the survivor with its key")

-- ======================================================================= sixth round
local function fileDoubles()
    local fs = {files = {}, writes = 0, failRead = false, failWrite = false}
    getFileWriter = function(name)
        if fs.failWrite == true then return nil end
        local buf = {}
        return {write = function(_, t) if fs.failWrite == "throw" then error("disk full") end buf[#buf + 1] = t end,
            close = function() fs.files[name] = table.concat(buf); fs.writes = fs.writes + 1 end}
    end
    getFileReader = function(name)
        if fs.failRead then error("cannot read") end
        if not fs.files[name] then return nil end
        local lines = {}
        for l in fs.files[name]:gmatch("[^\n]+") do lines[#lines + 1] = l end
        local i = 0
        return {readLine = function() i = i + 1; return lines[i] end, close = function() end}
    end
    return fs
end
local function noFiles() getFileWriter, getFileReader, getTimestamp, getCore, getGameTime = nil, nil, nil, nil, nil end

-- Every field is checked as a record is read: one with a coordinate that is not a number is skipped, not trusted.
do
    world()
    modData = {SecondNature = {world = "5"}}
    local p = person(9, 7)
    local fs = fileDoubles()
    local Store = require "SecondNature/Core/Data/Store"
    local path = "autopilot/sp-Save-5/-Ann-Doe-0/opened"
    Store.save(path, {
        doors = {
            {key = "9:7|10:7|0", ax = 9, ay = 7, bx = 10, by = 7, z = 0, hx = 9, hy = 7, hours = 1, tag = "t"},
            {key = "bad", ax = 1, ay = 2, bx = "x", by = 4, z = 0, hx = 1, hy = 1},
        },
        cars = {{script = "Base.CarNormal", door = "TrunkDoor", x = "abc", y = 7, z = 0}},
    })
    Outdoors.reloadLedger(p)
    local ledger = Outdoors.ledger(p)
    assert(#ledger.doors == 1 and #ledger.cars == 0, "the records with a bad coordinate are skipped: " .. #ledger.doors .. "," .. #ledger.cars)
    noFiles()
end
print("PASS a record with a field that is not a number is skipped")

-- Survivors are told apart by world and character (Core/Data/Owner): the same names in another save, another forename.
do
    world()
    modData = {SecondNature = {world = "5"}}
    local fs = fileDoubles()
    local p = person(9, 7)
    local door = W.square(9, 7, 0):getDoorTo(W.square(10, 7, 0)); door.open = true
    Outdoors.noteDoor(p, {x = 9, y = 7, z = 0}, {x = 10, y = 7, z = 0}, {x = 7, y = 7, z = 0})
    Outdoors.reloadLedger(p)
    assert(#Outdoors.ledger(p).doors == 1, "the same survivor finds its record")
    worldName = "Other"; modData = {SecondNature = {world = "6"}}
    require("SecondNature/Core/Data/Owner").begin()
    Outdoors.reloadLedger(p)
    assert(#Outdoors.ledger(p).doors == 0, "another save, same names: not its record")
    worldName = "Save"; modData = {SecondNature = {world = "5"}}
    require("SecondNature/Core/Data/Owner").begin()
    p.forename = "Ben"; Outdoors.reloadLedger(p)
    assert(#Outdoors.ledger(p).doors == 0, "another survivor in the same world: not its record")
    p.forename = "Ann"; p.slot = 1; Outdoors.reloadLedger(p)
    assert(#Outdoors.ledger(p).doors == 0, "the second local player: not its record")
    noFiles()
end
print("PASS survivors are told apart by world, survivor and local player slot")

-- A file that could not be read is not rewritten (that would drop what was in it) and what was noted meanwhile joins it once
-- it can be; a write that failed is tried again at the next change.
do
    world()
    modData = {SecondNature = {world = "5"}}
    local p = person(9, 7)
    local fs = fileDoubles()
    local Store = require "SecondNature/Core/Data/Store"
    local path = "autopilot/sp-Save-5/-Ann-Doe-0/opened"
    Store.save(path, {doors = {{key = "1:1|2:1|0", ax = 1, ay = 1, bx = 2, by = 1, z = 0, hx = 1, hy = 1, hours = 1}}, cars = {}})
    local door = W.square(9, 7, 0):getDoorTo(W.square(10, 7, 0)); door.open = true
    local writes = fs.writes
    fs.failRead = true
    Outdoors.noteDoor(p, {x = 9, y = 7, z = 0}, {x = 10, y = 7, z = 0}, {x = 7, y = 7, z = 0})
    fs.failRead = false
    assert(fs.writes == writes, "the file could not be read: it is left as it was")
    Outdoors.noteDoor(p, {x = 3, y = 3, z = 0}, {x = 4, y = 3, z = 0}, {x = 3, y = 3, z = 0})
    local keys = {}
    for _, d in ipairs(Store.load(path).doors) do keys[d.key] = true end
    assert(keys["1:1|2:1|0"] and keys["9:7|10:7|0"] and keys["3:3|4:3|0"],
        "the next change writes everything: what the file held and what was noted while it could not be read")
    -- a failed write: not counted as written
    fs.failWrite = true
    Outdoors.noteDoor(p, {x = 5, y = 5, z = 0}, {x = 6, y = 5, z = 0}, {x = 5, y = 5, z = 0})
    fs.failWrite = "throw"                       -- opened, but the write itself fails
    Outdoors.noteDoor(p, {x = 9, y = 5, z = 0}, {x = 10, y = 5, z = 0}, {x = 9, y = 5, z = 0})
    fs.failWrite = false
    keys = {}
    for _, d in ipairs(Store.load(path).doors) do keys[d.key] = true end
    assert(not keys["5:5|6:5|0"], "nothing of the failed writes is on disk yet")
    Outdoors.dropDoor(p, "no such door")                -- the next time the ledger is looked at, with nothing new in it
    keys = {}
    for _, d in ipairs(Store.load(path).doors) do keys[d.key] = true end
    assert(keys["5:5|6:5|0"] and keys["9:5|10:5|0"], "the write that failed is tried again, not counted as done")
    noFiles()
end
print("PASS the ledger file survives a failed read or write and keeps what was noted meanwhile")

-- Past the cap the oldest record that is not an open door in sight goes, not the oldest.
do
    world()
    local p = person(9, 7)
    local door = W.square(9, 7, 0):getDoorTo(W.square(10, 7, 0)); door.open = true
    Outdoors.noteDoor(p, {x = 9, y = 7, z = 0}, {x = 10, y = 7, z = 0}, {x = 7, y = 7, z = 0})   -- the oldest, open and loaded
    for index = 1, 60 do
        Outdoors.noteDoor(p, {x = 100 + index, y = 1, z = 0}, {x = 101 + index, y = 1, z = 0}, {x = 100, y = 1, z = 0})   -- ground not loaded
    end
    local ledger = Outdoors.ledger(p)
    local found
    for _, entry in ipairs(ledger.doors) do if entry.key == "9:7|10:7|0" then found = true end end
    assert(found, "the open door that is in sight is still owed after the 61st record")
    assert(#ledger.doors == 60, "and one of the others went: " .. #ledger.doors)
end
print("PASS the ledger cap never lets go of an open door in sight")

-- A shop door locked after the scan: the next choice reads the door again.
do
    world()
    setting.buildings, setting.distance = true, 15
    W.edge("door", 14, 7, 15, 7, 0)
    local door = W.square(14, 7, 0):getDoorTo(W.square(15, 7, 0))
    function door:getKeyId() return 5 end
    local rec = W.record(15, 4, 5, 5)
    W.room(rec, "shop", 15, 4, 5, 5, 0)
    W.furniture(17, 7, 0, {W.item({food = true})})
    Places.forget()
    local p = person(7, 7)
    p.getInventory = function() return {haveThisKeyId = function() return nil end} end
    Nearby.invalidate(p)
    quiet(p, 200)
    local t = find(p, "food")
    assert(t and t.building, "unlocked: the shop's shelf")
    W.edge("locked", 14, 7, 15, 7, 0)                      -- locked behind the scan's back
    local locked = W.square(14, 7, 0):getDoorTo(W.square(15, 7, 0))
    function locked:getKeyId() return 5 end
    assert(not find(p, "food"), "locked now: the cached scan is not trusted for the door")
    local source = W.square(17, 7, 0)
    assert(not Outdoors.buildingQualifies(p, p:getSquare(), source), "nor is a remembered stop there")
    setting.buildings = false
end
print("PASS a neighbour's entrance is read live when a target is chosen")
