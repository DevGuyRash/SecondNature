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
function Outdoors.gate(player, now, purpose)
    local s = Outdoors.settings()
    local m = mine(player)
    local kind, reason
    if s.trips == "never" then kind, reason = "off", "outdoor trips are off"
    elseif m.pausedUntil and now < m.pausedUntil then
        kind, reason = "paused", "something followed the survivor in, so outdoor trips are paused"
    else
        local level, why = Danger.read(player)
        if level ~= "clear" then kind, reason = "danger", why or "zombies are close"
        else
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

-- Vehicles standing within `distance` tiles of a place's doors. "Whole rooms and vehicles": a car
-- counts when any of its tiles is that near; "exact tiles": only its own square.
function Outdoors.vehiclesByDoors(player, scope, distance, area)
    local place = scope and scope.place
    if not place or not distance or distance <= 0 or #Places.doors(place) == 0 then return {} end
    return Outdoors.vehicles(player, function(vehicle, square)
        -- A car well beyond a car's length from the reach is not worth reading the parts of.
        local _, centre = Places.nearestDoor(place, square:getX(), square:getY())
        if not centre or centre > distance + 8 then return false end
        local tiles = area == "tiles" and {square} or Outdoors.vehicleTiles(vehicle)
        for _, tile in ipairs(tiles) do
            local door, away = Places.nearestDoor(place, tile:getX(), tile:getY())
            if door and away <= distance and tile:getZ() == door.z then return true end
        end
        return false
    end)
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
    local locked = call(leaf, "isLocked") == true
        or (call(door, "getId") == "TrunkDoor" and call(vehicle, "isTrunkLocked") == true)
    if locked and not hasKey then return nil, "it is locked and the survivor has no key to it" end
    return {door = door, unlock = locked}
end

-- The actions that open that door from beside the car (unlocking first with the key).
function Outdoors.openActions(player, vehicle, opening)
    local actions = {}
    if opening.unlock and ISUnlockVehicleDoor then actions[#actions + 1] = ISUnlockVehicleDoor:new(player, opening.door) end
    if ISOpenVehicleDoor then actions[#actions + 1] = ISOpenVehicleDoor:new(player, vehicle, opening.door) end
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
    local object = inside and outside and call(inside, "getDoorTo", outside)
    if not object then return nil end
    return {outside = outside, door = object, x = door.x, y = door.y, z = door.z, ox = door.ox, oy = door.oy}
end

-- The tile inside that door and the door, for the way back in: walk to the tile, shut the door.
function Outdoors.returnLeg(exit)
    local inside, outside = squareAt(exit.x, exit.y, exit.z), squareAt(exit.ox, exit.oy, exit.z)
    local object = inside and outside and call(inside, "getDoorTo", outside)
    if not object then return nil end
    return {inside = inside, door = object}
end

-- The actions a trip outside stops to do, beside the walks.
local stops = {ISOpenCloseDoor = true, ISOpenVehicleDoor = true, ISUnlockVehicleDoor = true, ISCloseVehicleDoor = true}
function Outdoors.stopAction(action) return action ~= nil and stops[action.Type] == true end

-- A close action for a door the survivor has just walked through (open now, whether it was shut or
-- left open before): the game's own open-or-close action.
function Outdoors.closeDoor(player, door)
    if not door or not ISOpenCloseDoor then return nil end
    return ISOpenCloseDoor:new(player, door)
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
    if not x or not y or not trip.radius then return false end
    local from = trip.walkFrom
    trip.walkFrom = {x = x, y = y, z = z}
    if from then
        local step = math.sqrt((x - from.x) ^ 2 + (y - from.y) ^ 2)
        -- A flight of stairs is a change of floor, not a long way: 12 tiles a floor, as the walk ranks floors.
        if z and from.z and z ~= from.z then step = step + 12 * math.abs(z - from.z) end
        trip.walked = (trip.walked or 0) + step
    end
    local limit = 2 * trip.radius + 2
    return (trip.walked or 0) > limit, trip.walked or 0, limit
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
