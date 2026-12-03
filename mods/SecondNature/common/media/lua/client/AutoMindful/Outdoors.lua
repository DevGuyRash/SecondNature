-- Going outside from a building, and what makes it safe enough: cars beside the doors, rain
-- collectors, sheds and other buildings. "Quiet" is a memory of when a zombie was last seen or
-- heard nearby, kept from the moment this survivor is first watched (a fresh load is not known to
-- be quiet). The rules, from the user's words: "if a hiding zombie sees the player it will just
-- follow them back in and eventually get in".
--
-- Never opens, enters or starts a vehicle: trunks and seats are searched from beside the car,
-- an alarmed car that has never been entered is left alone unless the survivor holds its key (the
-- game sounds the alarm on opening it, ISOpenVehicleDoor), and a locked one is opened only with its
-- key (ISUnlockVehicleDoor). Everything reads the game through pcall: a missing value is "not known".
local Danger = require "AutoMindful/Danger"
local Places = require "AutoMindful/Places"

local Outdoors = {}

-- No zombie seen or heard for this long, in real milliseconds. Cars and other buildings are
-- farther and more exposed than the yard: a wider window.
Outdoors.quietMs = {away = 120000, present = 30000, wide = 180000}
Outdoors.heardTiles, Outdoors.nearTiles, Outdoors.followTiles = 15, 8, 6
Outdoors.pauseMs = 20 * 60 * 1000
-- A day light strength below this is too dark to leave a building while nobody is watching.
Outdoors.goodLight = 0.35

local watch = {}
local optionsModule

local function call(object, method, ...)
    local fn = object and object[method]
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, object, ...)
    if ok then return value end
end

local function num(value)
    if type(value) == "number" then return value end
    if value == nil then return nil end
    return tonumber(tostring(value))
end

local function log(player, name, ...)
    local ok, Log = pcall(require, "AutoMindful/Log")
    if ok and type(Log) == "table" and Log.event then pcall(Log.event, player, name, ...) end
end

-- Is the player away? Presence needs the game's option screen, so it is read when asked for; if it cannot
-- be, nobody is trusted to be watching.
local function awayNow(player, now)
    local ok, Presence = pcall(require, "AutoMindful/Presence")
    if not ok or type(Presence) ~= "table" or type(Presence.away) ~= "function" then return true end
    local good, value = pcall(Presence.away, player, now)
    return not good or value == true
end

local function option(name, default)
    if not optionsModule then
        local ok, loaded = pcall(require, "AutoMindful/Options")
        if ok and type(loaded) == "table" then optionsModule = loaded end
    end
    local fn = optionsModule and optionsModule[name]
    if type(fn) ~= "function" then return default end
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return default
end

function Outdoors.settings()
    return {trips = option("outdoorTrips", "quiet"), quietly = option("moveQuietly", true) == true,
        vehicles = option("vehicleDistance", 10), buildings = option("searchBuildings", false) == true,
        buildingDistance = option("buildingDistance", 15), area = option("searchArea", "rooms")}
end

local function mine(player)
    local entry = watch[player]
    if not entry then entry = {noted = {}}; watch[player] = entry end
    return entry
end

function Outdoors.forget(player) watch[player] = nil end

-- ---------------------------------------------------------------- what is near

-- Awake zombies within `tiles` of the survivor, on this floor or next to it (the game's own list of the
-- zombies it has loaded: the nearest a survivor could hear).
local function zombiesWithin(player, tiles)
    local cell = getCell and getCell()
    local list = call(cell, "getZombieList")
    local size = list and num(call(list, "size")) or 0
    local px, py, pz = num(call(player, "getX")), num(call(player, "getY")), num(call(player, "getZ"))
    if not px or not py then return 0 end
    local count = 0
    for index = 0, math.min(size, 600) - 1 do
        local zombie = call(list, "get", index)
        if zombie and call(zombie, "isDead") ~= true then
            local x, y, z = num(call(zombie, "getX")), num(call(zombie, "getY")), num(call(zombie, "getZ"))
            if x and y and (not pz or not z or math.abs(z - pz) <= 1)
                    and (x - px) ^ 2 + (y - py) ^ 2 <= tiles * tiles then
                count = count + 1
            end
        end
    end
    return count
end
Outdoors.zombiesWithin = zombiesWithin

-- Remembers the last zombie seen or heard, once a second at most.
function Outdoors.observe(player, now)
    local m = mine(player)
    if m.at and now >= m.at and now - m.at < 1000 then return end
    -- Not watched for a while (no job running, a long pause): that stretch says nothing about quiet.
    if m.at and (now < m.at or now - m.at > 15000) then m.since = now end
    m.at = now
    if not m.since or now < m.since then m.since = now end
    local level = Danger.read(player)
    if level ~= "clear" then m.seenAt = now end
    if zombiesWithin(player, Outdoors.heardTiles) > 0 then m.heardAt = now end
    m.near = level ~= "clear" or zombiesWithin(player, Outdoors.nearTiles) > 0
    if m.pausedUntil and now >= m.pausedUntil then m.pausedUntil = nil end
end

-- Milliseconds with no zombie seen or heard, or since this survivor was first watched.
function Outdoors.quietFor(player, now)
    Outdoors.observe(player, now)
    local m = mine(player)
    local last = math.max(m.seenAt or -math.huge, m.heardAt or -math.huge)
    if last == -math.huge then last = m.since or now end
    if now < last then return 0 end
    return now - last
end

function Outdoors.near(player) return mine(player).near == true end

-- Good light: nil when the game cannot say (the caller fails closed while nobody is watching).
function Outdoors.light()
    local climate = getClimateManager and getClimateManager()
    local strength = num(call(climate, "getDayLightStrength"))
    if strength == nil then return nil end
    return strength >= Outdoors.goodLight
end

-- ----------------------------------------------------------------- the gate

-- Said once per change of answer, not once per question: the log is bounded.
local function note(player, purpose, kind, reason)
    local m = mine(player)
    if m.noted[purpose] == (kind or true) then return end
    m.noted[purpose] = kind or true
    log(player, kind and "outdoors.wait" or "outdoors.go", "purpose", purpose, "why", reason)
end

-- May a trip go outside now, for this purpose ("yard", "vehicle" or "building")? True, or false and
-- why. Never while chased or with zombies in view; the rest is the "Outdoor trips" setting:
-- never | when quiet | always (always still never without light while the player is away).
function Outdoors.gate(player, now, purpose, critical)
    local s = Outdoors.settings()
    local m = mine(player)
    local kind, reason
    -- A survivor dying of thirst or hunger may step into the yard (a rain barrel, a crate) the moment nothing is in
    -- view: no quiet spell, no light, not even a pause after a follower. Never against "Never", and cars and other
    -- buildings still wait.
    local urgent = critical == true and purpose == "yard"
    if s.trips == "never" then kind, reason = "off", "outdoor trips are off"
    elseif m.pausedUntil and now < m.pausedUntil and not urgent then
        kind, reason = "paused", "something followed the survivor in, so outdoor trips are paused"
    else
        local level, why = Danger.read(player)
        if level ~= "clear" then kind, reason = "danger", why or "zombies are close"
        elseif not urgent then
            local away = awayNow(player, now)
            -- The player's own eyes are the light while the player is here.
            if away and Outdoors.light() ~= true then kind, reason = "dark", "it is too dark to go out while nobody is watching"
            elseif s.trips == "quiet" then
                local need = (purpose == "vehicle" or purpose == "building") and Outdoors.quietMs.wide
                    or away and Outdoors.quietMs.away or Outdoors.quietMs.present
                local quiet = Outdoors.quietFor(player, now)
                if quiet < need then
                    kind = "noisy"
                    reason = string.format("a zombie was seen or heard %d seconds ago; %d quiet seconds come first",
                        math.floor(quiet / 1000), math.floor(need / 1000))
                end
            end
        end
    end
    note(player, purpose, kind, reason)
    return kind == nil, reason
end

-- Where a source stands relative to the building the survivor is in: nil (in it, or the survivor is outdoors
-- already), "yard" (in the open), "building" (in another place), or "forbidden" (another building while that
-- option is off).
function Outdoors.classify(here, source)
    if not here or not source or not Places.at(here) then return nil end
    if Places.together(here, source) then return nil end
    local room = call(source, "getRoom")
    if not (room and call(room, "getRoomDef")) then return "yard" end
    if not Outdoors.settings().buildings then return "forbidden" end
    return "building"
end

function Outdoors.pause(player, now, ms, why)
    local m = mine(player)
    m.pausedUntil = now + (ms or Outdoors.pauseMs)
    log(player, "outdoors.pause", "forS", math.floor((ms or Outdoors.pauseMs) / 1000), "why", why)
end

function Outdoors.paused(player, now)
    local m = mine(player)
    return m.pausedUntil ~= nil and now < m.pausedUntil
end

-- ------------------------------------------------------------------ vehicles

-- Every loaded vehicle for which near(vehicle, square) says yes, from the game's own list.
function Outdoors.vehicles(player, near)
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

-- The squares a vehicle's storage is reached from: one per storage area, and its own.
function Outdoors.vehicleTiles(vehicle)
    local tiles = {call(vehicle, "getSquare")}
    local count = num(call(vehicle, "getPartCount")) or 0
    for index = 0, count - 1 do
        local part = call(vehicle, "getPartByIndex", index)
        if part and call(part, "getItemContainer") then
            local area = call(part, "getArea")
            local square = area and call(vehicle, "getSquareForArea", area)
            if square then tiles[#tiles + 1] = square end
        end
    end
    return tiles
end

-- Vehicles standing outside the place, within `distance` tiles of its doors. A car inside it (a garage) is an
-- indoor target and is read with the rooms. "Whole rooms and vehicles": a car counts when any of its tiles is
-- that near and all of it is read; "exact tiles": only its storage within the distance is.
function Outdoors.vehiclesByDoors(player, scope, distance, area)
    local place = scope and scope.place
    if not place or not distance or distance <= 0 or #Places.doors(place) == 0 then return {} end
    local function near(tile)
        local door, away = Places.nearestDoor(place, tile:getX(), tile:getY())
        return door ~= nil and away <= distance and tile:getZ() == door.z
    end
    local found = Outdoors.vehicles(player, function(vehicle, square)
        local room = call(square, "getRoom")
        local def = room and call(room, "getRoomDef")
        if def and place.byDef[def] then return false end
        -- A car well beyond a car's length from the reach is not worth reading the parts of.
        local _, centre = Places.nearestDoor(place, square:getX(), square:getY())
        if not centre or centre > distance + 8 then return false end
        for _, tile in ipairs(Outdoors.vehicleTiles(vehicle)) do
            if near(tile) then return true end
        end
        return false
    end)
    if area == "tiles" then for _, car in ipairs(found) do car.within = near end end
    return found
end

-- Vehicles that have any storage tile within `radius` of a point, on its floor.
function Outdoors.vehiclesNear(player, x, y, z, radius, area)
    return Outdoors.vehicles(player, function(vehicle, square)
        local tiles = area == "tiles" and {square} or Outdoors.vehicleTiles(vehicle)
        for _, tile in ipairs(tiles) do
            if tile:getZ() == z and (tile:getX() - x) ^ 2 + (tile:getY() - y) ^ 2 <= radius * radius then return true end
        end
        return false
    end)
end

local function keyFor(player, vehicle)
    local id = num(call(vehicle, "getKeyId"))
    local inventory = call(player, "getInventory")
    return id ~= nil and call(inventory, "haveThisKeyId", id) ~= nil
end

-- May the closed door in front of a vehicle's storage be opened, from beside the car? {door, unlock}, or
-- nil and why. No engine, no entering; the game's alarm sounds when an alarmed car that has not been
-- entered is opened without its key, and a locked door opens only to the key.
function Outdoors.vehicleOpening(player, vehicle, door)
    local leaf = call(door, "getDoor")
    if not leaf then return nil, "it has no door" end
    local hasKey = keyFor(player, vehicle)
    if call(vehicle, "isAlarmed") == true and call(vehicle, "isPreviouslyEntered") ~= true
            and not hasKey and call(vehicle, "isKeysInIgnition") ~= true then
        return nil, "its alarm would sound"
    end
    -- The game locks a trunk through its door part (ISVehicleMenu.onToggleTrunkLocked): the part's own state.
    local locked = call(leaf, "isLocked") == true
    if locked and not hasKey then return nil, "it is locked and the survivor has no key to it" end
    return {door = door, unlock = locked}
end

-- The actions that open that door from beside the car (unlocking first with the key). Each looks again when it
-- begins: the key may have left the inventory since the choice, and the game sounds the alarm when its open
-- action finishes without one, even for a door that stayed locked.
function Outdoors.openActions(player, vehicle, opening)
    local actions = {}
    local function guard(action)
        local start = action.start
        function action:start(...)
            if not Outdoors.vehicleOpening(player, vehicle, opening.door) then
                -- Nothing is done, and the action ends as an ordinary one: the arrival check finds the door shut and
                -- sets the car aside. (Stopping it would read as an interrupted walk.)
                self.autoMindfulVetoed = true
                function self:complete() return true end
                if self.forceComplete then self:forceComplete() elseif self.action and self.action.forceComplete then self.action:forceComplete() end
                return
            end
            if start then return start(self, ...) end
        end
        return action
    end
    if opening.unlock and ISUnlockVehicleDoor then actions[#actions + 1] = guard(ISUnlockVehicleDoor:new(player, opening.door)) end
    if ISOpenVehicleDoor then actions[#actions + 1] = guard(ISOpenVehicleDoor:new(player, vehicle, opening.door)) end
    return actions
end

-- Puts back what a trip opened, from beside the car.
function Outdoors.closeActions(player, parts)
    local actions = {}
    for _, part in ipairs(parts or {}) do
        local vehicle, leaf = call(part, "getVehicle"), call(part, "getDoor")
        if vehicle and leaf and call(leaf, "isOpen") == true and ISCloseVehicleDoor then
            actions[#actions + 1] = ISCloseVehicleDoor:new(player, vehicle, part)
        end
    end
    return actions
end

-- ----------------------------------------------------------------- the doors

local function squareAt(x, y, z)
    local cell = getCell and getCell()
    return cell and call(cell, "getGridSquare", x, y, z) or nil
end

-- The way out of the building a trip takes, by the door nearest its target: the tile just outside to
-- walk to, and the door to shut behind. nil when the survivor is not in a building or no door is seen.
function Outdoors.exitLeg(player, target)
    local here = player:getSquare()
    local place = Places.at(here)
    if not place or not target or not target.square then return nil end
    local door = Places.nearestDoor(place, target.square:getX(), target.square:getY())
    if not door then return nil end
    local inside, outside = squareAt(door.x, door.y, door.z), squareAt(door.ox, door.oy, door.z)
    if not outside then return nil end
    -- A gap with no wall has no door to shut; the walk out is the same.
    local object = inside and call(inside, "getDoorTo", outside) or nil
    return {outside = outside, door = object, x = door.x, y = door.y, z = door.z, ox = door.ox, oy = door.oy}
end

-- The actions a trip outside stops to do, beside the walks.
local stops = {ISOpenCloseDoor = true, ISOpenVehicleDoor = true, ISUnlockVehicleDoor = true, ISCloseVehicleDoor = true}
function Outdoors.stopAction(action) return action ~= nil and stops[action.Type] == true end

-- Shuts a door, reading its state when the action begins and again when it completes: the game's own action
-- toggles, so an open door is shut and a shut one (the survivor went another way, somebody shut it first) is
-- left alone, never opened.
function Outdoors.closeDoor(player, door)
    if not door or not ISOpenCloseDoor then return nil end
    local action = ISOpenCloseDoor:new(player, door)
    local start = action.start
    function action:start(...)
        if call(self.item, "IsOpen") ~= true then
            self.autoMindfulShut = true
            if self.forceComplete then self:forceComplete()
            elseif self.action and self.action.forceComplete then self.action:forceComplete() end
            return
        end
        if start then return start(self, ...) end
    end
    function action:complete()
        if call(self.item, "IsOpen") == true then self.item:ToggleDoor(self.character) end
        return true
    end
    return action
end

-- ---------------------------------------------------------- what a trip opened
-- Every door the survivor opens on the way (the way out, the way into another building, the doors between rooms)
-- is told apart by watching: a door seen shut beside the survivor, then crossed. The ledger is kept with the
-- survivor (it is saved with them), so a Stop, a danger that parks the walk home, or a load in the middle does
-- not forget what is open. Doors are kept as the two tiles either side; cars as the vehicle and its door part.

local function worldHours()
    local ok, hours = pcall(function() return getGameTime():getWorldAgeHours() end)
    return ok and num(hours) or nil
end

function Outdoors.ledger(player)
    local data = call(player, "getModData")
    if type(data) ~= "table" then return {doors = {}, cars = {}} end
    local ledger = data.AutoMindfulOpened
    if type(ledger) ~= "table" then ledger = {doors = {}, cars = {}}; data.AutoMindfulOpened = ledger end
    ledger.doors, ledger.cars = ledger.doors or {}, ledger.cars or {}
    return ledger
end

local function doorKey(ax, ay, bx, by, z)
    if ax > bx or (ax == bx and ay > by) then ax, ay, bx, by = bx, by, ax, ay end
    return ax .. ":" .. ay .. "|" .. bx .. ":" .. by .. "|" .. z
end

function Outdoors.noteDoor(player, a, b, home)
    local ledger = Outdoors.ledger(player)
    local key = doorKey(a.x, a.y, b.x, b.y, a.z)
    for _, entry in ipairs(ledger.doors) do if entry.key == key then return end end
    local da = home and ((a.x - home.x) ^ 2 + (a.y - home.y) ^ 2) or 0
    local db = home and ((b.x - home.x) ^ 2 + (b.y - home.y) ^ 2) or 1
    local near = da <= db and a or b
    ledger.doors[#ledger.doors + 1] = {key = key, ax = a.x, ay = a.y, bx = b.x, by = b.y, z = a.z, hx = near.x, hy = near.y,
        hours = worldHours()}
end

function Outdoors.noteCar(player, vehicle, part)
    local ledger = Outdoors.ledger(player)
    local id, door = num(call(vehicle, "getId")), call(part, "getId")
    if not id or not door then return end
    for _, entry in ipairs(ledger.cars) do if entry.id == id and entry.door == door then return end end
    ledger.cars[#ledger.cars + 1] = {id = id, door = door, hours = worldHours()}
end

-- Called every update during a trip outside: sees doors beside the survivor, and the one just crossed.
function Outdoors.watchDoors(player, trip)
    local sq = call(player, "getSquare")
    if not sq then return end
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    local last = trip.lastSq
    if last and last.x == x and last.y == y and last.z == z then return end
    trip.doorSeen = trip.doorSeen or {}
    if last and last.z == z and math.abs(last.x - x) + math.abs(last.y - y) == 1 then
        local prev = squareAt(last.x, last.y, z)
        if prev and call(prev, "isDoorTo", sq) == true and trip.doorSeen[doorKey(last.x, last.y, x, y, z)] == false then
            Outdoors.noteDoor(player, last, {x = x, y = y, z = z}, trip.origin)
        end
    end
    trip.lastSq = {x = x, y = y, z = z}
    for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
        local other = squareAt(x + d[1], y + d[2], z)
        if other and call(sq, "isDoorTo", other) == true then
            local door = call(sq, "getDoorTo", other)
            if door then trip.doorSeen[doorKey(x, y, x + d[1], y + d[2], z)] = call(door, "IsOpen") == true end
        end
    end
end

local function doorOf(entry)
    local a, b = squareAt(entry.ax, entry.ay, entry.z), squareAt(entry.bx, entry.by, entry.z)
    return a and b and call(a, "getDoorTo", b) or nil
end

local function vehicleById(id)
    local found
    Outdoors.vehicles(nil, function(vehicle)
        if not found and num(call(vehicle, "getId")) == id then found = vehicle end
        return false
    end)
    return found
end

-- The actions that put back everything on the ledger within reach of the survivor, nearest first: to the tile on the
-- home side of each door and shut it (each reads the door when it begins), and a car's door from beside the car.
-- allowCars: whether the survivor may go out to a car. Entries long out of reach or old are dropped.
function Outdoors.closeLegs(player, allowCars)
    local ledger = Outdoors.ledger(player)
    local hx, hy = call(player, "getX"), call(player, "getY")
    hx, hy = num(hx), num(hy)
    local hours, list, actions = worldHours(), {}, {}
    for index = #ledger.doors, 1, -1 do
        local entry = ledger.doors[index]
        if (hours and entry.hours and hours - entry.hours > 6) or not doorOf(entry) then table.remove(ledger.doors, index)
        else list[#list + 1] = {entry = entry, away = hx and ((entry.hx - hx) ^ 2 + (entry.hy - hy) ^ 2) or 0} end
    end
    table.sort(list, function(a, b) return a.away < b.away end)
    local count = 0
    for _, item in ipairs(list) do
        local entry = item.entry
        local tile = squareAt(entry.hx, entry.hy, entry.z)
        local door = doorOf(entry)
        if tile and door and item.away <= 900 and ISWalkToTimedAction then
            local walk = ISWalkToTimedAction:new(player, tile)
            walk.autoMindfulLeg = true
            actions[#actions + 1] = walk
            actions[#actions + 1] = Outdoors.closeDoor(player, door)
            count = count + 1
        end
    end
    for index = #ledger.cars, 1, -1 do
        local entry = ledger.cars[index]
        local vehicle = vehicleById(entry.id)
        local part = vehicle and call(vehicle, "getPartById", entry.door)
        if not part or (hours and entry.hours and hours - entry.hours > 6) then table.remove(ledger.cars, index)
        elseif allowCars and call(call(part, "getDoor"), "isOpen") == true and ISPathFindAction then
            local area = call(part, "getArea")
            if area then
                local walk = ISPathFindAction:pathToVehicleArea(player, vehicle, area)
                if walk then walk.autoMindfulLeg = true; actions[#actions + 1] = walk end
                for _, close in ipairs(Outdoors.closeActions(player, {part})) do actions[#actions + 1] = close end
                count = count + 1
            end
        end
    end
    return actions, count
end

-- What is still open on the ledger, shut ones removed.
function Outdoors.settle(player)
    local ledger = Outdoors.ledger(player)
    for index = #ledger.doors, 1, -1 do
        local door = doorOf(ledger.doors[index])
        if not door or call(door, "IsOpen") ~= true then table.remove(ledger.doors, index) end
    end
    for index = #ledger.cars, 1, -1 do
        local entry = ledger.cars[index]
        local vehicle = vehicleById(entry.id)
        local part = vehicle and call(vehicle, "getPartById", entry.door)
        if not part or call(call(part, "getDoor"), "isOpen") ~= true then table.remove(ledger.cars, index) end
    end
    return #ledger.doors + #ledger.cars
end

-- ---------------------------------------------------------------- walking

-- Crouch while walking: always on a trip outside, and (setting) whenever a zombie is in view or
-- close. Only an unset crouch is set, and only the one this set is cleared.
function Outdoors.sneak(player, want)
    local m = mine(player)
    local sneaking = call(player, "isSneaking") == true
    if want then
        if not sneaking then call(player, "setSneaking", true); m.set = true end
    elseif m.set then
        if sneaking then call(player, "setSneaking", false) end
        m.set = nil
    end
end

-- Called every update: crouch or stand. trip is the survivor's supply trip, if any.
local walking = {travelling = true, bed = true, kitchen = true, firstaid = true}
function Outdoors.quietly(player, state, now)
    local trip = state.active and state.excursion or nil
    -- On the move for care: a trip, or the walk to a bed, the stove or a first aid kit.
    local moving = trip ~= nil or (state.active and walking[state.phase] == true)
    local want = false
    if trip and trip.outdoor then want = true
    elseif moving and Outdoors.settings().quietly then
        Outdoors.observe(player, now)
        want = Outdoors.near(player)
    end
    Outdoors.sneak(player, want)
    return want
end

-- The path the survivor has walked since the trip began, to compare with twice the radius the targets
-- were chosen by. Returns true, how far and the limit, when the walk is longer than a route may be.
function Outdoors.overBudget(player, trip)
    local x, y, z = num(call(player, "getX")), num(call(player, "getY")), num(call(player, "getZ"))
    if not x or not y or not trip.routeLimit then return false end
    local from = trip.walkFrom
    trip.walkFrom = {x = x, y = y, z = z}
    if from then
        trip.walked = (trip.walked or 0) + math.sqrt((x - from.x) ^ 2 + (y - from.y) ^ 2)
    end
    local limit = trip.routeLimit
    return limit ~= nil and (trip.walked or 0) > limit, trip.walked or 0, limit or 0
end

-- ---------------------------------------------------------------- followed

-- Did something follow the survivor in, or is it after them? Chased, one right behind, or close by.
function Outdoors.followed(player)
    local stats = call(player, "getStats")
    local chasing = num(call(stats, "getNumChasingZombies")) or 0
    local close = num(call(stats, "getNumVeryCloseZombies")) or 0
    if chasing > 0 then return true, "zombies are after the survivor" end
    if close > 0 then return true, "a zombie is right behind the survivor" end
    if zombiesWithin(player, Outdoors.followTiles) > 0 then return true, "a zombie is close to the door" end
    return false
end

-- After an outdoor trip (back in, or stopped by danger): whether something followed. If so, outdoor
-- trips pause for a long while, and the answer says what to do: present, shut itself in a room with a
-- door and warn; away, keep still and alert (the log-off ladder is a later release).
function Outdoors.after(player, now)
    local followed, reason = Outdoors.followed(player)
    if not followed then return nil end
    local present = not awayNow(player, now)
    Outdoors.pause(player, now, Outdoors.pauseMs, "followed")
    log(player, "outdoors.followed", "present", present, "why", reason)
    return {present = present, reason = reason, at = now}
end

-- A room to shut itself in: the nearest of the survivor's building (the one the trip left from, when outside)
-- with a door to shut behind it, rooms behind an inner door before the building's own door, and another
-- room than the one it stands in. Walk to the tile inside the door, shut it. {door = {x, y, z, ox, oy}, room,
-- crosses}: crosses is true when the survivor is not in that room yet, so the walk opens the door and shutting
-- it is right; otherwise the door is shut only if it is open.
function Outdoors.shelterPlan(player, origin)
    local here = player:getSquare()
    local place, _, home = Places.at(here)
    local inside = place ~= nil
    if not place and origin then place, _, home = Places.at(squareAt(origin.x, origin.y, origin.z)) end
    if not place or not here then return nil end
    local floor = inside and here:getZ() or origin and origin.z or here:getZ()
    local best, bestAway
    local hx, hy = here:getX(), here:getY()
    for _, room in ipairs(place.rooms) do
        if room.z == floor then
            for _, door in ipairs(Places.roomDoors(room)) do
                local away = (door.x - hx) ^ 2 + (door.y - hy) ^ 2
                -- An inner door shuts a room in; the front door only keeps the street out. The room it
                -- already stands in is the last choice.
                if not door.interior then away = away + 400 end
                if home and room == home then away = away + 10000 end
                if not bestAway or away < bestAway then
                    best, bestAway = {door = door, room = room, crosses = not (inside and room == home)}, away
                end
            end
        end
    end
    return best
end

function Outdoors.shelterActions(player, plan)
    local inside = squareAt(plan.door.x, plan.door.y, plan.door.z)
    local other = squareAt(plan.door.ox, plan.door.oy, plan.door.z)
    local door = inside and other and call(inside, "getDoorTo", other)
    if not inside then return nil end
    local actions = {}
    if ISWalkToTimedAction then actions[#actions + 1] = ISWalkToTimedAction:new(player, inside) end
    if door and ISOpenCloseDoor and (plan.crosses or call(door, "IsOpen") == true) then
        actions[#actions + 1] = ISOpenCloseDoor:new(player, door)
    end
    return actions
end

return Outdoors
