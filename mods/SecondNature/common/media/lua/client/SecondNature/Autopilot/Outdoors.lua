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
local Danger = require "SecondNature/Autopilot/Danger"
local Places = require "SecondNature/Autopilot/Places"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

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

local function log(player, name, ...)
    local ok, Log = pcall(require, "SecondNature/Autopilot/Log")
    if ok and type(Log) == "table" and Log.event then pcall(Log.event, player, name, ...) end
end

-- Is the player away? Presence needs the game's option screen, so it is read when asked for; if it cannot
-- be, nobody is trusted to be watching.
local function awayNow(player, now)
    local ok, Presence = pcall(require, "SecondNature/Autopilot/Presence")
    if not ok or type(Presence) ~= "table" or type(Presence.away) ~= "function" then return true end
    local good, value = pcall(Presence.away, player, now)
    return not good or value == true
end

local function option(name, default)
    if not optionsModule then
        local ok, loaded = pcall(require, "SecondNature/Autopilot/Options")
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

-- Forgets what was watched. The pause after a follower is kept (a Stop is not a way round it) unless `all`.
function Outdoors.forget(player, all)
    -- A crouch this set ends with the job (a Stop, a Finish): the survivor is stood up, not left on its knees.
    if watch[player] and watch[player].set then Outdoors.sneak(player, false) end
    local old = watch[player]
    watch[player] = (not all and old and old.pausedUntil) and {noted = {}, pausedUntil = old.pausedUntil} or nil
end

-- ---------------------------------------------------------------- what is near

-- Awake zombies within `tiles` of the survivor, on this floor or next to it (the game's own list of the
-- zombies it has loaded: the nearest a survivor could hear).
local function zombiesWithin(player, tiles)
    local cell = getCell and getCell()
    local list = Safe.call(cell, "getZombieList")
    local size = list and Num.of(Safe.call(list, "size")) or 0
    local px, py, pz = Num.of(Safe.call(player, "getX")), Num.of(Safe.call(player, "getY")), Num.of(Safe.call(player, "getZ"))
    if not px or not py then return 0 end
    local count = 0
    for index = 0, math.min(size, 600) - 1 do
        local zombie = Safe.call(list, "get", index)
        if zombie and Safe.call(zombie, "isDead") ~= true then
            local x, y, z = Num.of(Safe.call(zombie, "getX")), Num.of(Safe.call(zombie, "getY")), Num.of(Safe.call(zombie, "getZ"))
            if x and y and (not pz or not z or math.abs(z - pz) <= 1)
                    and (x - px) ^ 2 + (y - py) ^ 2 <= tiles * tiles then
                count = count + 1
            end
        end
    end
    return count
end
Outdoors.zombiesWithin = zombiesWithin

-- A zombie only in view from a window, the street or the building next door: the survivor is inside a place, the game
-- lists zombies, and none of them stands in that place or close to it (however far the others are: a zombie far off
-- is no more reason to stop than one that is near). False when the game lists none
-- (nothing says what is in view), so a zombie of unknown whereabouts still counts as one that may be in the room.
function Outdoors.sightedFromInside(player)
    local here = Safe.call(player, "getSquare")
    if not here or not Places.at(here) then return false end
    local cell = getCell and getCell()
    local list = Safe.call(cell, "getZombieList")
    local size = list and Num.of(Safe.call(list, "size")) or 0
    local px, py = Num.of(Safe.call(player, "getX")), Num.of(Safe.call(player, "getY"))
    if not px or not py then return false end
    local listed = 0
    for index = 0, math.min(size, 600) - 1 do
        local zombie = Safe.call(list, "get", index)
        if zombie and Safe.call(zombie, "isDead") ~= true then
            local x, y, z = Num.of(Safe.call(zombie, "getX")), Num.of(Safe.call(zombie, "getY")), Num.of(Safe.call(zombie, "getZ"))
            if x and y then
                listed = listed + 1
                local at = Safe.call(cell, "getGridSquare", math.floor(x), math.floor(y), math.floor(z or 0))
                -- (A square that is not loaded is not in this building.)
                if (at and Places.together(here, at)) or (x - px) ^ 2 + (y - py) ^ 2 <= Outdoors.followTiles * Outdoors.followTiles then
                    return false
                end
            end
        end
    end
    return listed > 0
end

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
    -- Nothing is credited from before the watching began again (a gap in it says nothing about quiet).
    local last = math.max(m.seenAt or -math.huge, m.heardAt or -math.huge, m.since or now)
    if now < last then return 0 end
    return now - last
end

function Outdoors.near(player) return mine(player).near == true end

-- Good light: nil when the game cannot say (the caller fails closed while nobody is watching).
function Outdoors.light()
    local climate = getClimateManager and getClimateManager()
    local strength = Num.of(Safe.call(climate, "getDayLightStrength"))
    if strength == nil then return nil end
    return strength >= Outdoors.goodLight
end

-- ----------------------------------------------------------------- the gate

-- Said once per change of answer, not once per question: the log is bounded.
local function note(player, purpose, kind, reason, urgent)
    local m = mine(player)
    purpose = purpose .. (urgent and "!" or "")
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
    -- view or close: no quiet spell, no light. Never against "Never" or the pause after a follower, and cars and
    -- other buildings still wait.
    local urgent = critical == true and purpose == "yard"
    if s.trips == "never" then kind, reason = "off", "outdoor trips are off"
    elseif m.pausedUntil and now < m.pausedUntil then
        kind, reason = "paused", "something followed the survivor in, so outdoor trips are paused"
    else
        local level, why = Danger.read(player)
        if level ~= "clear" then kind, reason = "danger", why or "zombies are close"
        elseif urgent then
            -- Read fresh, not from the once-a-second watch: a zombie that came close a moment ago counts.
            Outdoors.observe(player, now)
            if zombiesWithin(player, Outdoors.nearTiles) > 0 then
                mine(player).near = true
                kind, reason = "near", "a zombie is close"
            end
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
    note(player, purpose, kind, reason, urgent)
    return kind == nil, reason
end

-- Does a trip already under way still pass its gate? Only the dying-of-thirst-or-hunger yard trip needs asking again
-- (it has no quiet spell to have been waited out): with a zombie in view or close it no longer does.
function Outdoors.admitted(player, now, trip)
    if not trip or not trip.urgent then return true end
    -- The zombie scan runs at most four times a second however often this is asked.
    local last = trip.admitCheck
    if last and now >= last.at and now - last.at < 250 then return last.ok end
    local ok = Outdoors.gate(player, now, trip.purpose or "yard", true)
    trip.admitCheck = {at = now, ok = ok}
    return ok
end

-- The conditions that do not run on a clock: the setting and the danger right now. What the forecast and the Supplies
-- tab count is what would be fetched under these; the quiet spell and the light only decide when.
function Outdoors.static(player)
    if Outdoors.settings().trips == "never" then return false, "outdoor trips are off" end
    local level, why = Danger.read(player)
    if level ~= "clear" then return false, why end
    return true
end

-- Where a source stands relative to the building the survivor is in: nil (in it, or the survivor is outdoors
-- already), "yard" (in the open), "building" (in another place), or "forbidden" (another building while that
-- option is off).
function Outdoors.classify(here, source)
    if not here or not source or not Places.at(here) then return nil end
    if Places.together(here, source) then return nil end
    local room = Safe.call(source, "getRoom")
    if not (room and Safe.call(room, "getRoomDef")) then return "yard" end
    if not Outdoors.settings().buildings then return "forbidden" end
    return "building"
end

-- Whether the building a remembered stop is in is one of those near the survivor's doors at the distance set now.
function Outdoors.buildingQualifies(player, here, source)
    local scope = Places.scope(here)
    local room = Safe.call(source, "getRoom")
    local def = room and Safe.call(room, "getRoomDef")
    if not scope or not def then return false end
    for _, near in ipairs(Places.neighbours(scope, Outdoors.settings().buildingDistance, nil, nil, Outdoors.keyCheck(player))) do
        if near.scope.byDef[def] then return true end
    end
    return false
end

-- Whether the survivor may come in by a locked street door: it carries the door's key.
function Outdoors.keyCheck(player)
    return function(door)
        local id = door.keyId
        local inventory = Safe.call(player, "getInventory")
        return id ~= nil and inventory ~= nil and Safe.call(inventory, "haveThisKeyId", id) ~= nil
    end
end

function Outdoors.insidePlace(square) return square ~= nil and Places.at(square) ~= nil end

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
    local iterator = Safe.call(Safe.call(cell, "getVehicles"), "iterator")
    local found, seen = {}, 0
    while iterator and Safe.call(iterator, "hasNext") == true and seen < 400 do
        seen = seen + 1
        local vehicle = Safe.call(iterator, "next")
        local square = vehicle and Safe.call(vehicle, "getSquare")
        if square and near(vehicle, square) then found[#found + 1] = {vehicle = vehicle, square = square} end
    end
    return found
end

-- The squares a vehicle's storage is reached from: one per storage area, and its own.
function Outdoors.vehicleTiles(vehicle)
    local tiles = {Safe.call(vehicle, "getSquare")}
    local count = Num.of(Safe.call(vehicle, "getPartCount")) or 0
    for index = 0, count - 1 do
        local part = Safe.call(vehicle, "getPartByIndex", index)
        if part and Safe.call(part, "getItemContainer") then
            local area = Safe.call(part, "getArea")
            local square = area and Safe.call(vehicle, "getSquareForArea", area)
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
        local room = Safe.call(square, "getRoom")
        local def = room and Safe.call(room, "getRoomDef")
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

-- Vehicles that have any storage tile within `radius` of a point, on its floor. Exact tiles read only the storage
-- that is inside the circle (car.within), whatever the car's middle is.
function Outdoors.vehiclesNear(player, x, y, z, radius, area)
    local function inside(tile) return tile:getZ() == z and (tile:getX() - x) ^ 2 + (tile:getY() - y) ^ 2 <= radius * radius end
    local found = Outdoors.vehicles(player, function(vehicle, square)
        for _, tile in ipairs(Outdoors.vehicleTiles(vehicle)) do
            if inside(tile) then return true end
        end
        return false
    end)
    if area == "tiles" then for _, car in ipairs(found) do car.within = inside end end
    return found
end

local function keyFor(player, vehicle)
    local id = Num.of(Safe.call(vehicle, "getKeyId"))
    local inventory = Safe.call(player, "getInventory")
    return id ~= nil and Safe.call(inventory, "haveThisKeyId", id) ~= nil
end

-- May the closed door in front of a vehicle's storage be opened, from beside the car? {door, unlock}, or
-- nil and why. No engine, no entering; the game's alarm sounds when an alarmed car that has not been
-- entered is opened without its key, and a locked door opens only to the key.
function Outdoors.vehicleOpening(player, vehicle, door)
    local leaf = Safe.call(door, "getDoor")
    if not leaf then return nil, "it has no door" end
    local hasKey = keyFor(player, vehicle)
    if Safe.call(vehicle, "isAlarmed") == true and Safe.call(vehicle, "isPreviouslyEntered") ~= true
            and not hasKey and Safe.call(vehicle, "isKeysInIgnition") ~= true then
        return nil, "its alarm would sound"
    end
    -- The game locks a trunk through its door part (ISVehicleMenu.onToggleTrunkLocked): the part's own state.
    local locked = Safe.call(leaf, "isLocked") == true
    if locked and not hasKey then return nil, "it is locked and the survivor has no key to it" end
    return {door = door, unlock = locked}
end

-- Whether the mod's own door and car actions may be queued: only where whatever builds them has them. A single-player
-- game (or the host of one) has the mod. On a client in multiplayer the server builds the action from its class name,
-- so the server must list the mod: the game's list of active mods (getActivatedMods, which on a client is the server's
-- list and is not what a loader such as LuaBuddy restores on its own) says so. Unknown counts as not.
function Outdoors.sharedActions()
    if not (isClient and isClient()) then return true end
    local mods = getActivatedMods and getActivatedMods()
    return mods ~= nil and Safe.call(mods, "contains", "SecondNature") == true
end

local function actionClass(mine, stock) return Outdoors.sharedActions() and mine or stock end

-- The actions that open that door, from beside the car (unlocking first with the key). Decided from live state at the
-- moment they are queued, one visit, and the actions themselves look again when they complete (SecondNature/Actions, under
-- `shared` so that the server builds the same class): the key still in the pack, the door still locked or shut. Where
-- the mod's own classes are not there (a server without the mod) the stock ones are queued and the few milliseconds
-- between the check and the completion are the one race that cannot be closed from here.
function Outdoors.openActions(player, vehicle, door)
    local opening = Outdoors.vehicleOpening(player, vehicle, door)
    if not opening then return nil end
    local actions = {}
    local unlock = actionClass(SNUnlockVehicleDoor, ISUnlockVehicleDoor) or ISUnlockVehicleDoor
    local open = actionClass(SNOpenVehicleDoor, ISOpenVehicleDoor) or ISOpenVehicleDoor
    if opening.unlock and unlock then actions[#actions + 1] = unlock:new(player, door) end
    if open then actions[#actions + 1] = open:new(player, vehicle, door) end
    return actions
end

-- ----------------------------------------------------------------- the doors

local function squareAt(x, y, z)
    local cell = getCell and getCell()
    return cell and Safe.call(cell, "getGridSquare", x, y, z) or nil
end

-- The way out of the building a trip takes, by the door nearest its target: the tile just outside to
-- walk to, and the door to shut behind. nil when the survivor is not in a building or no way out is seen.
function Outdoors.exitLeg(player, target)
    local here = player:getSquare()
    local place = Places.at(here)
    if not place or not target or not target.square then return nil end
    local door = Places.nearestDoor(place, target.square:getX(), target.square:getY())
    if not door then return nil end
    local inside, outside = squareAt(door.x, door.y, door.z), squareAt(door.ox, door.oy, door.z)
    if not outside then return nil end
    -- A gap with no wall has no door to shut; the walk out is the same.
    local object = inside and Safe.call(inside, "getDoorTo", outside) or nil
    return {outside = outside, door = object, x = door.x, y = door.y, z = door.z, ox = door.ox, oy = door.oy}
end

-- The actions a trip outside stops to do, beside the walks.
local stops = {ISOpenCloseDoor = true, ISOpenVehicleDoor = true, ISUnlockVehicleDoor = true, ISCloseVehicleDoor = true,
    SNCloseDoor = true, SNOpenVehicleDoor = true, SNUnlockVehicleDoor = true}
function Outdoors.stopAction(action) return action ~= nil and stops[action.Type] == true end

-- Shuts a door: the mod's own action, which does nothing to a door that is shut by the time it completes (the stock one
-- toggles, and on a server is rebuilt there and run as it stands). It is only queued by Controller after
-- Outdoors.doorBeside found the door open this moment with the survivor beside it, one door at a time.
function Outdoors.closeAction(player, door)
    local class = actionClass(SNCloseDoor, ISOpenCloseDoor) or ISOpenCloseDoor
    if not door or not class then return nil end
    return class:new(player, door)
end

-- The door between the two tiles of `spec` ({ax, ay, bx, by, z}) when the survivor stands on one of them and it is
-- open right now; otherwise nil.
function Outdoors.doorBeside(player, spec)
    local sq = Safe.call(player, "getSquare")
    if not sq or not spec then return nil end
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    if z ~= spec.z or not ((x == spec.ax and y == spec.ay) or (x == spec.bx and y == spec.by)) then return nil end
    local a, b = squareAt(spec.ax, spec.ay, spec.z), squareAt(spec.bx, spec.by, spec.z)
    local door = a and b and Safe.call(a, "getDoorTo", b)
    if door and Safe.call(door, "IsOpen") == true then return door end
    return nil
end

-- ---------------------------------------------------------- what a trip opened
-- Every door the survivor opens on the way (the way out, the way into another building, the doors between rooms)
-- is told apart by watching: a door seen shut beside the survivor, then seen open (the pathfinder opens it a step
-- before the crossing) or crossed. The ledger is kept with the survivor the way the rest of what a survivor keeps
-- is (a client file, never sent), so a Stop, a danger that parks the walk home, or a load in the middle does
-- not forget what is open. A door is the two tiles either side; a car its place, script and door part. A record whose
-- ground is not loaded is kept for later, not dropped.

local function worldHours()
    local ok, hours = pcall(function() return getGameTime():getWorldAgeHours() end)
    return ok and Num.of(hours) or nil
end

-- The ledger is kept in a file on this computer (Core/Data/Store), one per survivor and world:
-- autopilot/<world key>/<character key>/opened (Core/Data/Owner), not in the survivor's mod data: sending that table to a
-- server replaces everything in it, other mods' keys included. It is read when the survivor's keys are settled (on a
-- server the account name can come after the player); what was noted before that is kept and joined to it.
local Store = require "SecondNature/Core/Data/Store"
local Owner = require "SecondNature/Core/Data/Owner"
local ledgers = setmetatable({}, {__mode = "k"})
local loaded = setmetatable({}, {__mode = "k"})
local lastWritten = setmetatable({}, {__mode = "k"})
local MAX_DOORS, MAX_CARS = 60, 20

local function ledgerPath(player)
    local world, who = Owner.world(), Owner.character(player)
    if not (world and who) then return nil end
    return "autopilot/" .. world .. "/" .. who .. "/opened"
end

-- A record is used only when every field it is read by is the kind it should be.
local function integer(value) return type(value) == "number" and value == math.floor(value) and value or nil end
local function parseDoor(d)
    if type(d) ~= "table" then return nil end
    local ax, ay, bx, by, z, hx, hy = integer(d.ax), integer(d.ay), integer(d.bx), integer(d.by), integer(d.z), integer(d.hx), integer(d.hy)
    if not (type(d.key) == "string" and d.key ~= "" and ax and ay and bx and by and z and hx and hy) then return nil end
    return {key = d.key, ax = ax, ay = ay, bx = bx, by = by, z = z, hx = hx, hy = hy, hours = tonumber(d.hours),
        tag = d.tag ~= nil and tostring(d.tag) or nil}
end
local function parseCar(c)
    if type(c) ~= "table" then return nil end
    local x, y, z = integer(c.x), integer(c.y), integer(c.z)
    if not (type(c.script) == "string" and c.script ~= "" and type(c.door) == "string" and c.door ~= "" and x and y and z) then return nil end
    return {script = c.script, door = c.door, x = x, y = y, z = z, hours = tonumber(c.hours), keyId = tonumber(c.keyId)}
end

-- What the file holds, and whether it could be read (a file that is not there reads as empty and fine).
local function readFile(player)
    local ledger = {doors = {}, cars = {}}
    local path = ledgerPath(player)
    if not path then return ledger, false end
    local ok, value, info = pcall(Store.load, path)
    if not ok or type(info) ~= "table" or info.error or info.readOnly then return ledger, false end
    if type(value) == "table" then
        for _, d in ipairs(type(value.doors) == "table" and value.doors or {}) do
            local entry = parseDoor(d)
            if entry then ledger.doors[#ledger.doors + 1] = entry end
        end
        for _, c in ipairs(type(value.cars) == "table" and value.cars or {}) do
            local entry = parseCar(c)
            if entry then ledger.cars[#ledger.cars + 1] = entry end
        end
    end
    return ledger, true
end

-- What was noted while the file could not be read joins what it holds.
local function join(ledger, from)
    local have = {}
    for _, d in ipairs(ledger.doors) do have[d.key] = true end
    for _, d in ipairs(from.doors) do
        if not have[d.key] then ledger.doors[#ledger.doors + 1] = d end
    end
    for _, c in ipairs(from.cars) do
        local same
        for _, e in ipairs(ledger.cars) do
            if e.script == c.script and e.door == c.door and math.abs(e.x - c.x) <= 3 and math.abs(e.y - c.y) <= 3 then same = true end
        end
        if not same then ledger.cars[#ledger.cars + 1] = c end
    end
end

function Outdoors.ledger(player)
    local ledger = ledgers[player]
    if not ledger then ledger = {doors = {}, cars = {}}; ledgers[player] = ledger end
    if not loaded[player] then
        local stored, readable = readFile(player)
        if readable then
            join(stored, ledger)
            ledger = stored
            ledgers[player], loaded[player] = ledger, true
        end
    end
    return ledger
end

-- Forgets what is held in memory, so the next look reads the file again (a new session does).
function Outdoors.reloadLedger(player) ledgers[player], loaded[player], lastWritten[player] = nil, nil, nil end

local function digest(ledger)
    local parts = {}
    for _, d in ipairs(ledger.doors) do parts[#parts + 1] = "d" .. d.key end
    for _, c in ipairs(ledger.cars) do parts[#parts + 1] = "c" .. c.script .. c.door .. c.x .. ":" .. c.y .. ":" .. c.z .. ":" .. tostring(c.keyId) end
    return table.concat(parts, "|")
end

-- Past the cap the oldest record goes, but never one whose door is loaded and seen open: that one is still owed.
local function trim(ledger)
    local function owed(entry, isCar)
        if isCar then
            local part, _, loaded = Outdoors.carPart(entry)
            return loaded and part ~= nil and Safe.call(Safe.call(part, "getDoor"), "isOpen") == true
        end
        return Outdoors.doorStatus(entry) == "open"
    end
    for _, spec in ipairs({{ledger.doors, MAX_DOORS, false}, {ledger.cars, MAX_CARS, true}}) do
        local list, cap, isCar = spec[1], spec[2], spec[3]
        while #list > cap do
            local gone
            for index, entry in ipairs(list) do if not owed(entry, isCar) then gone = index; break end end
            if not gone then break end
            table.remove(list, gone)
        end
    end
end

-- Written only when the record changed. A file that could not be read is not rewritten (that would drop what was in it),
-- and a write that failed is tried again at the next change rather than counted as done.
local function commit(player)
    local ledger = Outdoors.ledger(player)
    local ok = pcall(trim, ledger)
    local now = select(2, pcall(digest, ledger))
    if lastWritten[player] == now or not loaded[player] then return end
    local path = ledgerPath(player)
    if not path then return end
    local saved, done = pcall(Store.save, path, {doors = ledger.doors, cars = ledger.cars})
    if saved and done == true then lastWritten[player] = now end
end

local function doorKey(ax, ay, bx, by, z)
    if ax > bx or (ax == bx and ay > by) then ax, ay, bx, by = bx, by, ax, ay end
    return ax .. ":" .. ay .. "|" .. bx .. ":" .. by .. "|" .. z
end

-- The mark of a trip on what it opened: told apart from what an earlier trip left.
function Outdoors.tagOf(trip)
    if not trip.tag then trip.tag = tostring(getTimestampMs and getTimestampMs() or 0) .. ":" .. tostring(trip.origin and trip.origin.x or 0) end
    return trip.tag
end

function Outdoors.noteDoor(player, a, b, home, tag)
    local ledger = Outdoors.ledger(player)
    local key = doorKey(a.x, a.y, b.x, b.y, a.z)
    for _, entry in ipairs(ledger.doors) do if entry.key == key then return end end
    local da = home and ((a.x - home.x) ^ 2 + (a.y - home.y) ^ 2) or 0
    local db = home and ((b.x - home.x) ^ 2 + (b.y - home.y) ^ 2) or 1
    local near = da <= db and a or b
    -- The home side is the tile inside the building the trip began in, when one of the two is (a courtyard tile can be
    -- nearer the resting spot, across the building, than the tile inside the door).
    if home then
        local sa, sb = squareAt(a.x, a.y, a.z), squareAt(b.x, b.y, b.z)
        local ina, inb = sa and Places.holds(sa, home), sb and Places.holds(sb, home)
        if ina and not inb then near = a elseif inb and not ina then near = b end
    end
    ledger.doors[#ledger.doors + 1] = {key = key, ax = a.x, ay = a.y, bx = b.x, by = b.y, z = a.z, hx = near.x, hy = near.y,
        hours = worldHours(), tag = tag}
    commit(player)
end

function Outdoors.noteCar(player, vehicle, part)
    local ledger = Outdoors.ledger(player)
    local square, door = Safe.call(vehicle, "getSquare"), Safe.call(part, "getId")
    local script = Safe.call(vehicle, "getScriptName")
    local keyId = Num.of(Safe.call(vehicle, "getKeyId"))
    if not square or not door or type(script) ~= "string" then return end
    local x, y, z = square:getX(), square:getY(), square:getZ()
    for _, entry in ipairs(ledger.cars) do
        if entry.script == script and entry.door == door and math.abs(entry.x - x) <= 3 and math.abs(entry.y - y) <= 3
                and (entry.keyId == nil or keyId == nil or entry.keyId == keyId) then return end
    end
    ledger.cars[#ledger.cars + 1] = {script = script, door = door, x = x, y = y, z = z, hours = worldHours(),
        keyId = keyId}
    commit(player)
end

-- Called every update during a trip outside: the doors beside the survivor, and the one just crossed.
function Outdoors.watchDoors(player, trip)
    local sq = Safe.call(player, "getSquare")
    if not sq then return end
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    local last = trip.lastSq
    trip.doorSeen = trip.doorSeen or {}
    -- Out of its own building at some point of this trip (the yard, a car, the next building).
    if not trip.wasOut and trip.origin and not Places.holds(sq, trip.origin) then trip.wasOut = true end
    trip.path = trip.path or {}
    trip.path[x .. ":" .. y .. ":" .. z] = true
    if last and (last.x ~= x or last.y ~= y) and last.z == z and math.abs(last.x - x) + math.abs(last.y - y) == 1 then
        local prev = squareAt(last.x, last.y, z)
        if prev and Safe.call(prev, "isDoorTo", sq) == true and trip.doorSeen[doorKey(last.x, last.y, x, y, z)] == false then
            Outdoors.noteDoor(player, last, {x = x, y = y, z = z}, trip.origin, Outdoors.tagOf(trip))
        end
    end
    trip.lastSq = {x = x, y = y, z = z}
    for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
        local other = squareAt(x + d[1], y + d[2], z)
        if other and Safe.call(sq, "isDoorTo", other) == true then
            local door = Safe.call(sq, "getDoorTo", other)
            if door then
                local key, open = doorKey(x, y, x + d[1], y + d[2], z), Safe.call(door, "IsOpen") == true
                -- Seen shut, now open and not yet crossed: the pathfinder opened it a step ahead.
                if open and trip.doorSeen[key] == false then
                    Outdoors.noteDoor(player, {x = x, y = y, z = z}, {x = x + d[1], y = y + d[2], z = z}, trip.origin, Outdoors.tagOf(trip))
                end
                trip.doorSeen[key] = open
            end
        end
    end
end

-- The door of an entry and whether its ground is loaded.
local function doorOf(entry)
    local a, b = squareAt(entry.ax, entry.ay, entry.z), squareAt(entry.bx, entry.by, entry.z)
    if not a or not b then return nil, false end
    return Safe.call(a, "getDoorTo", b), true
end

-- "open", "shut", "gone" (no door between the tiles any more) or "unknown" (the ground is not loaded).
function Outdoors.doorStatus(entry)
    local door, loaded = doorOf(entry)
    if not loaded then return "unknown" end
    if not door then return "gone" end
    return Safe.call(door, "IsOpen") == true and "open" or "shut"
end

function Outdoors.doorSpec(entry) return {ax = entry.ax, ay = entry.ay, bx = entry.bx, by = entry.by, z = entry.z} end

function Outdoors.dropDoor(player, key)
    local ledger = Outdoors.ledger(player)
    for index = #ledger.doors, 1, -1 do if ledger.doors[index].key == key then table.remove(ledger.doors, index) end end
    commit(player)
end

-- A car by what was saved of it: its script and where it stood (the game's short runtime id is not kept through a
-- save), with the door part there. nil, and whether the ground it stood on is loaded.
local function findCar(entry)
    local found, best
    Outdoors.vehicles(nil, function(vehicle, square)
        if Safe.call(vehicle, "getScriptName") == entry.script and square:getZ() == entry.z
                and math.abs(square:getX() - entry.x) <= 4 and math.abs(square:getY() - entry.y) <= 4
                and Safe.call(vehicle, "getPartById", entry.door) then
            -- Told apart from a car of the same model beside it by its own key id when it was saved, and otherwise by
            -- standing nearest to where it was.
            local keyId = Num.of(Safe.call(vehicle, "getKeyId"))
            local away = (square:getX() - entry.x) ^ 2 + (square:getY() - entry.y) ^ 2
            local same = entry.keyId == nil or keyId == nil or entry.keyId == keyId
            if same and (not best or away < best) then found, best = vehicle, away end
        end
        return false
    end)
    return found, squareAt(entry.x, entry.y, entry.z) ~= nil
end

function Outdoors.carPart(entry)
    local vehicle, loaded = findCar(entry)
    if not vehicle then return nil, nil, loaded end
    return Safe.call(vehicle, "getPartById", entry.door), vehicle, loaded
end

-- Entries that are certainly done are dropped (a door seen shut, a car whose door is shut, a door that is gone);
-- what is out of sight (ground not loaded) is kept. Returns what is left.
function Outdoors.settle(player, carsOnly)
    local ledger = Outdoors.ledger(player)
    local hours = worldHours()
    local changed = false
    for index = #ledger.doors, 1, -1 do
        if carsOnly then break end
        local entry = ledger.doors[index]
        local door, loaded = doorOf(entry)
        local old = hours and entry.hours and hours - entry.hours > 12
        if loaded and (not door or Safe.call(door, "IsOpen") ~= true) or (not loaded and old) then table.remove(ledger.doors, index); changed = true end
    end
    for index = #ledger.cars, 1, -1 do
        local entry = ledger.cars[index]
        local part, _, loaded = Outdoors.carPart(entry)
        local old = hours and entry.hours and hours - entry.hours > 12
        if loaded and (not part or Safe.call(Safe.call(part, "getDoor"), "isOpen") ~= true) or (not loaded and old) then table.remove(ledger.cars, index); changed = true end
    end
    if changed then commit(player) end
    return #ledger.doors + #ledger.cars
end

-- The next door to go back through and shut on this trip's way home (done: a set of keys): one this trip opened (a
-- shut one counts: the way back opens it again), or one an earlier trip left open that is right on this trip's own
-- path (within three tiles of where it walked). Its home-side tile must be loaded. Nothing further afield: an old door
-- elsewhere waits for a trip that passes it.
function Outdoors.nextDoor(player, done, trip)
    local ledger = Outdoors.ledger(player)
    local hx, hy = Num.of(Safe.call(player, "getX")), Num.of(Safe.call(player, "getY"))
    local tag, path = trip and trip.tag, trip and trip.path
    local function nearPath(entry)
        if not path then return false end
        for dx = -3, 3 do
            for dy = -3, 3 do if path[(entry.hx + dx) .. ":" .. (entry.hy + dy) .. ":" .. entry.z] then return true end end
        end
        return false
    end
    local best, bestAway
    for _, entry in ipairs(ledger.doors) do
        if not (done and done[entry.key]) and squareAt(entry.hx, entry.hy, entry.z) then
            local door = doorOf(entry)
            local mine = tag ~= nil and entry.tag == tag
            if door and (mine or (Safe.call(door, "IsOpen") == true and nearPath(entry))) then
                local away = hx and ((entry.hx - hx) ^ 2 + (entry.hy - hy) ^ 2) or 0
                if away <= 1600 and (not bestAway or away < bestAway) then best, bestAway = entry, away end
            end
        end
    end
    return best
end

-- A door left open in the survivor's own building that can be shut without going out: the home-side tile is in the
-- place the survivor stands in, and the door is open now.
function Outdoors.nextHomeDoor(player, tries)
    local ledger = Outdoors.ledger(player)
    local here = Safe.call(player, "getSquare")
    local best, bestAway
    for _, entry in ipairs(ledger.doors) do
        local tile = squareAt(entry.hx, entry.hy, entry.z)
        local door = doorOf(entry)
        if tile and door and Safe.call(door, "IsOpen") == true and here and Places.together(here, tile)
                and not (tries and (tries[entry.key] or 0) >= 3) then
            local away = (entry.hx - here:getX()) ^ 2 + (entry.hy - here:getY()) ^ 2
            if not bestAway or away < bestAway then best, bestAway = entry, away end
        end
    end
    return best
end

-- Puts back what a trip opened, from beside the car: only the doors open this moment.
function Outdoors.closeActions(player, parts)
    local actions = {}
    for _, part in ipairs(parts or {}) do
        local vehicle, leaf = Safe.call(part, "getVehicle"), Safe.call(part, "getDoor")
        if vehicle and leaf and Safe.call(leaf, "isOpen") == true and ISCloseVehicleDoor then
            actions[#actions + 1] = ISCloseVehicleDoor:new(player, vehicle, part)
        end
    end
    return actions
end

-- The open door parts of the cars on the ledger within `tiles` of the survivor.
function Outdoors.openCarsNear(player, tiles)
    local ledger = Outdoors.ledger(player)
    local here = Safe.call(player, "getSquare")
    local parts = {}
    for _, entry in ipairs(ledger.cars) do
        local part, vehicle = Outdoors.carPart(entry)
        if part and here and Safe.call(Safe.call(part, "getDoor"), "isOpen") == true then
            -- On the car's access tile itself: where the open was made from (the stock close does not look at distance).
            local area = Safe.call(part, "getArea")
            local access = area and Safe.call(vehicle, "getSquareForArea", area)
            if access and access:getZ() == here:getZ() and access:getX() == here:getX() and access:getY() == here:getY() then
                parts[#parts + 1] = part
            end
        end
    end
    return parts
end

-- ---------------------------------------------------------------- walking

-- Crouch while walking: always on a trip outside, and (setting) whenever a zombie is in view or
-- close. Only an unset crouch is set, and only the one this set is cleared.
function Outdoors.sneak(player, want)
    local m = mine(player)
    local sneaking = Safe.call(player, "isSneaking") == true
    if want then
        if not sneaking then Safe.call(player, "setSneaking", true); m.set = true end
    elseif m.set then
        if sneaking then Safe.call(player, "setSneaking", false) end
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
    local parked = state.active and state.parkedTrip and state.parkedTrip.outdoor
    if trip and trip.outdoor or parked or state.active and (state.shelter or state.closing) then want = true
    elseif moving and Outdoors.settings().quietly then
        Outdoors.observe(player, now)
        want = Outdoors.near(player)
    end
    Outdoors.sneak(player, want)
    return want
end

-- The path walked since the trip began, to compare with its limit. For a car or another building the limit is for the
-- walk outdoors, so the count starts at the first step out of the building (what is walked indoors to get to the
-- door is the building's own business). Returns true, how far and the limit when the walk is longer than a route may be.
function Outdoors.overBudget(player, trip)
    local x, y, z = Num.of(Safe.call(player, "getX")), Num.of(Safe.call(player, "getY")), Num.of(Safe.call(player, "getZ"))
    if not x or not y or not trip.routeLimit then return false end
    if trip.reachBound and not trip.outsideSeen then
        local sq = Safe.call(player, "getSquare")
        local room = sq and Safe.call(sq, "getRoom")
        if sq and not (room and Safe.call(room, "getRoomDef")) then trip.outsideSeen, trip.walkFrom = true, nil end
        if not trip.outsideSeen then return false end
    end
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
    local stats = Safe.call(player, "getStats")
    local chasing = Num.of(Safe.call(stats, "getNumChasingZombies")) or 0
    local close = Num.of(Safe.call(stats, "getNumVeryCloseZombies")) or 0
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
                -- already stands in is the last choice; from outside, the origin's own room is the first.
                if not door.interior then away = away + 400 end
                if home and room == home then away = away + (inside and 10000 or -10000) end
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
    if not inside or not ISWalkToTimedAction then return nil end
    return {ISWalkToTimedAction:new(player, inside)}
end

-- The door of a shelter plan when it can be shut now: open, with the survivor beside it.
function Outdoors.shelterDoor(player, plan)
    local d = plan.door
    return Outdoors.doorBeside(player, {ax = d.x, ay = d.y, bx = d.ox, by = d.oy, z = d.z})
end

return Outdoors
