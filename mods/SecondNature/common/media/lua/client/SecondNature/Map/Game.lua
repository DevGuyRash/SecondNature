-- The one place that knows how the pieces meet the running game: live reads for the pure modules (the `env` tables),
-- the route follower's per-tick looks, the per-player ticks, what the player is told, and the clocks of the periodic work.
-- The rest of the adapter is in Map/Game/: Build (the index of the world), Load (what is kept, read back and checked),
-- Save (the rounds and the full save, start over), Packs (snapshot packs), Exchange (export and import), Streets (the
-- engine's street files). Each part's `install(Game)` puts its functions on this table, so every `Game.*` name keeps
-- meeting the world here.
--
-- Whose is whose: a function that acts for a player takes that player's Body (or the character, which Body.of turns
-- into one); with none given it speaks for the route follower, else for the player at the controls (Body.fromInput).
-- The route has one follower, the player who set it going (`Trip.playerNum`, kept by the wiring): Game.follower().
-- Per-player ticks go over Body.locals().
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Work = require "SecondNature/Core/Runtime/Work"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Body = require "SecondNature/Core/Body/Body"
local Spotted = require "SecondNature/Core/Safety/Spotted"
local Files = require "SecondNature/Map/Files"
local Format = require "SecondNature/Map/Format"
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Items = require "SecondNature/Map/Items"
local Search = require "SecondNature/Map/Search"
local Recipes = require "SecondNature/Map/Recipes"
local World = require "SecondNature/Core/World/Buildings"
local Memory = require "SecondNature/Core/World/Memory"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Sightings = require "SecondNature/Map/Sightings"
local Watch = require "SecondNature/Map/Watch"
local Vehicles = require "SecondNature/Map/Vehicles"
local Options = require "SecondNature/Map/Options"
local Restock = require "SecondNature/Map/Restock"
local Journal = require "SecondNature/Map/Journal"
local Others = require "SecondNature/Map/Others"
local Watched = require "SecondNature/Map/Watched"
local Dusk = require "SecondNature/Map/Dusk"
local Gas = require "SecondNature/Map/Gas"

local Game = { ready = false, loaded = false, loading = false, readOnly = false, unwritable = {}, lastLook = {} }

-- Who a call is for: a Body, a character (made into its Body), or nobody given: the route follower, else the player at
-- the controls. Nil when there is no one (no local player yet).
local function bodyOf(who)
    if who == nil then return Game.follower() or Body.fromInput() end
    if type(who) == "table" and who.character ~= nil then return who end
    return Body.of(who)
end

-- The player who set the route going, as a Body; nil when no one follows it. A plan that is in hand with no player named
-- (a trip restored from the save) belongs to the player at the controls.
function Game.follower()
    local num = Trip.playerNum
    if num ~= nil then
        local player = getSpecificPlayer(num)
        return player and Body.of(player) or nil
    end
    if Route.plan and Route.plan.active then return Body.fromInput() end
    return nil
end

-- The player this adapter speaks to when a call names none: the player an action is being run for (`Game.seatNum`, set by the
-- UI's actions), else the follower, else the player at the controls.
function Game.speaker()
    if Game.seatNum ~= nil then
        for body in Body.locals() do
            if body.num == Game.seatNum then return body end
        end
    end
    return Game.follower() or Body.fromInput()
end

-- The active mods in load order (getActivatedMods: what the game loaded, not what is subscribed).
function Game.activeMods()
    local list, out = getActivatedMods(), {}
    for i = 0, list:size() - 1 do out[#out + 1] = tostring(list:get(i)) end
    return out
end

-- Plain modules receive live reads through these functions; none requires an adapter.
function Game.revealAllowed()
    -- Revealing the whole map is the server's to allow. In multiplayer only where the
    -- server already makes the whole map known.
    if not isClient() then return true end
    local o = getSandboxOptions():getOptionByName("Map.MapAllKnown")
    if o and o:getValue() == true then return true end
    return false, "server"
end

function Game.itemWeight(script) return script:getActualWeight() end

function Game.resourceKind(resource)
    if resource == ResourceType.Item then return "item" end
    if resource == ResourceType.Fluid then return "fluid" end
end

-- Keep one sandbox-options lookup per rules read, and preserve absent values (nil or false).
function Game.restockOptions()
    local options = getSandboxOptions()
    return function(name)
        local o = options:getOptionByName(name)
        return o and o:getValue()
    end
end

-- A server option, so it only exists on one.
-- Single player has no server rule (false); a client that cannot read the option does not know (nil).
function Game.restockSafehouseRule()
    if not isClient() then return false end
    local o = getServerOptions():getOptionByName("SafehousePreventsLootRespawn")
    if o == nil then return nil end
    return o:getValue() == true
end

local function inSafehouse(x, y)
    if not isClient() then return false end
    local list = SafeHouse.getSafehouseList()
    for i = 0, list:size() - 1 do
        local s = list:get(i)
        if x >= s:getX() and x < s:getX2() and y >= s:getY() and y < s:getY2() then return true end
    end
    return false
end

function Game.restockVerification()
    local function option(name)
        local o = getSandboxOptions():getOptionByName(name)
        return o and o:getValue()
    end
    local function serverOption(name)
        local o = getServerOptions():getOptionByName(name)
        return o and o:getValue()
    end
    return { build = getCore():getVersion(), client = isClient(), option = option, serverOption = serverOption }
end

function Game.restockPlace(x, y)
    local ok, zone = pcall(function()
        local world = getWorld()
        local grid = world and world:getMetaGrid()
        if not grid then error("no meta grid") end
        return grid:getZoneAt(math.floor(x), math.floor(y), 0)
    end)
    if not ok then return nil end
    if not zone then return { zone = nil } end
    return { zone = zone:getType(), built = zone:haveCons(), safehouse = inSafehouse(math.floor(x), math.floor(y)) }
end

Options.env = { revealAllowed = Game.revealAllowed }
Recipes.env = { resourceKind = Game.resourceKind }
Search.env = { itemWeight = Game.itemWeight }
Restock.env = { options = Game.restockOptions, safehouseRule = Game.restockSafehouseRule,
    verification = Game.restockVerification, place = Game.restockPlace }

-- Where a player stands: x, y, floor; zeros when there is no one. (The optional player is read as the call's own
-- arguments, never a parameter, so a call that names none cannot meet a value an earlier call left.)
function Game.position(...)
    local body = bodyOf((...))
    local p = body and body.character
    if not p then return 0, 0, 0 end
    return p:getX(), p:getY(), p:getZ()
end

function Game.driving(...)
    local body = bodyOf((...))
    return body ~= nil and body.character:getVehicle() ~= nil
end

-- The vehicle's speed over the last few seconds, in tiles a second, when it has been
-- steady (within a fifth of its average, never stopped); nil otherwise. Paused time is
-- not driving time, so samples taken while paused are left out. Of the route follower.
local speeds = {}
function Game.sampleSpeed(player, now)
    local v = player:getVehicle()
    if not v or isGamePaused() then speeds = {} return end
    local kmh = v:getCurrentSpeedKmHour()
    -- Reversing is not a speed to promise an arrival at.
    if kmh < 0 then speeds = {} return end
    speeds[#speeds + 1] = kmh / 3.6
    if #speeds > 16 then table.remove(speeds, 1) end
end
-- The way the vehicle faces, on the map: `BaseVehicle:getForwardVector(Vector3f)` is the third column of its physics
-- rotation (javap, 42.22.2), and the game's own `isPointLeftOfCenter` and `isInvalidChunkAhead` read its x and z as the
-- map's x and y, ahead of the vehicle; the vanilla Lua makes a `Vector3f.new()` and reads it with `:x()` and `:z()`
-- (DebugUIs). Read from the bytecode and the vanilla Lua; not yet run in the game. Nil, said once, if the call fails.
local forward, facingFailed = nil, false
function Game.facing(vehicle)
    local ok, fx, fy = pcall(function()
        forward = forward or Vector3f.new()
        local v = vehicle:getForwardVector(forward)
        return v:x(), v:z()
    end)
    if not ok then
        if not facingFailed then log:warn("heading", { what = "the vehicle's facing not read", why = tostring(fx), using = "the way it moved" }) end
        facingFailed = true
        return nil
    end
    if type(fx) ~= "number" or type(fy) ~= "number" or (fx == 0 and fy == 0) then return nil end
    return fx, fy
end
-- The way the vehicle is going to drive, for the first leg (Route.env.heading): the way it faces, so that a vehicle
-- reversed out of a driveway is not taken to be heading backwards. Only if the facing cannot be read, the
-- way it moved over the last two seconds (eight looks a quarter of a second apart, paused time left out), once that is
-- HEADING_MOVE tiles or more, kept while the player stays in that vehicle (another vehicle starts again). Nil on foot,
-- and when neither is known. Of the route follower.
local tracks, lastHeading, tracked, HEADING_MOVE = {}, nil, nil, 2
function Game.sampleHeading(player)
    local vehicle = player:getVehicle()
    -- Another vehicle (or none) is another heading: a vehicle standing still has not moved any way yet.
    if vehicle ~= tracked then tracks, lastHeading, tracked = {}, nil, vehicle end
    if not vehicle then return end
    if isGamePaused() then return end
    tracks[#tracks + 1] = { player:getX(), player:getY() }
    if #tracks > 8 then table.remove(tracks, 1) end
    local a, b = tracks[1], tracks[#tracks]
    local dx, dy = b[1] - a[1], b[2] - a[2]
    if dx * dx + dy * dy >= HEADING_MOVE * HEADING_MOVE then lastHeading = { dx, dy } end
end
function Game.heading(...)
    local body = bodyOf((...))
    local vehicle = body and body.character:getVehicle()
    if not vehicle then return nil end
    local fx, fy = Game.facing(vehicle)
    if fx then return fx, fy end
    if not lastHeading or tracked ~= vehicle then return nil end
    return lastHeading[1], lastHeading[2]
end

function Game.steadySpeed()
    if #speeds < 8 then return nil end
    local sum, lo, hi = 0, nil, nil
    for _, s in ipairs(speeds) do
        sum = sum + s
        if not lo or s < lo then lo = s end
        if not hi or s > hi then hi = s end
    end
    local mean = sum / #speeds
    if mean < 2 or (hi - lo) > mean * 0.4 then return nil end
    return mean
end

-- Active time (not paused) and how long each driven leg took against what was expected
-- when it began, for the travel statistics. Of the route follower.
Game.activeMs = 0
local lastTick, legWatch = nil, nil
function Game.timeLegs(player, now)
    -- Active wall-clock time: paused time is left out; at a faster game speed a leg is not timed. A pause is not another speed
    -- (getGameSpeed() is 0 while paused, found in lab batch 7: the leg was dropped for the pause it had just left out of the
    -- clock), so a leg with a pause in it is timed by the active clock, which did not move over the pause.
    if lastTick and not isGamePaused() then Game.activeMs = Game.activeMs + math.min(now - lastTick, 1000) end
    lastTick = now
    if legWatch and getGameSpeed() > 1 then legWatch.driven = false end
    -- A leg partly walked is not a driving time: checked before any arrival is recorded.
    if legWatch and not player:getVehicle() then legWatch.driven = false end
    local v = Trip.view
    -- A leg is the trip's and the stop's: another trip's stop with the same number is not it.
    local stopId = v and ((Route.plan and Route.plan.trip or "?") .. ":" .. v.stop.id) or nil
    if legWatch and legWatch.stop ~= stopId then
        local trip, id = string.match(legWatch.stop, "^(.*):(%d+)$")
        local sameTrip = Route.plan and Route.plan.trip ~= nil and trip == Route.plan.trip
        local finished = sameTrip and Route.plan.stops[Route.indexOf({ id = tonumber(id) }) or 0] or nil
        if finished and finished.done and not finished.skipped and legWatch.driven then
            local actual = (Game.activeMs - legWatch.start) / 1000
            -- The legs of a trip are added up and count once, when it ends (Travel.addLeg).
            local Travel = require "SecondNature/Map/Travel"
            local s = Travel.addLeg(legWatch.expected, actual, trip, legWatch.seeded)
            local over = true
            for _, stop in ipairs(Route.plan.stops) do if not stop.done then over = false break end end
            if over then s = Travel.finishTrip() or s end
            log:event("leg.timed", { stop = finished.name, trip = trip, expected = Num.round(legWatch.expected), actual = Num.round(actual), trips = s and s.n, over = over })
        end
        legWatch = nil
    end
    if v and not legWatch and player:getVehicle() then
        -- Turns counted as the route panel counts them: the roads on the leg.
        local turns = #((Route.legs[1] and Route.legs[1].roads) or {})
        legWatch = { stop = stopId, start = Game.activeMs, expected = (Route.estimates(v.remaining, turns, nil, Route.legs[1] and Route.timeOf(Route.legs[1], v.remaining))), driven = true,
            seeded = Route.pace.prior > Route.PRIOR_MAX }
    end
end

function Game.imperial()
    return getCore():getOptionMeasurementFormat() == "Imperial"
end

function Game.distance(tiles) return Format.distance(tiles, Game.imperial()) end

-- Build 42 WorldMapVisited.isKnown asks whether ANY 32-square unit in [x-1,x+1) by
-- [y-1,y+1) is known. At a multiple of 32 it sees both neighbours. Along a line
-- the answer can turn false only when a unit drops out: one square past a boundary
-- going forward, just below the boundary going back. Check those exits on each axis.
local UNIT = 32
local function gapOnAxis(visited, a, b, c, d, vertical, probes)
    if a == b then return false, probes end
    local forward = a < b
    local edge = forward and (math.floor((a - 1) / UNIT) + 1) * UNIT + 1 or math.floor(a / UNIT) * UNIT
    while (forward and edge < b) or (not forward and edge > b) do
        local along = forward and edge or edge - 1
        local cross = c + (edge - a) * (d - c) / (b - a)
        -- A forward exit happens at the edge itself (even a single corner).
        -- A reverse exit happens just past it, so advance the other axis too.
        local other = not forward and d < c and math.ceil(cross) - 1 or math.floor(cross)
        local x, y = along, other
        if vertical then x, y = other, along end
        probes = probes + 1
        if not visited:isKnown(x, y) then return true, probes end
        edge = edge + (forward and UNIT or -UNIT)
    end
    return false, probes
end

-- A point on its own, or the end of a route piece starting at a known point.
-- In the latter case also report any hidden country between two known ends and the extra calls made.
function Game.known(x, y, ...)
    if Options.get("unexplored") then return true end
    local visited = WorldMapVisited.getInstance()
    if not visited:isKnown(math.floor(x), math.floor(y)) then return false end
    local ax, ay = ...
    if ax then
        local gap, probes = gapOnAxis(visited, ax, x, ay, y, false, 0)
        if not gap then gap, probes = gapOnAxis(visited, ay, y, ax, x, true, probes) end
        return true, gap, probes
    end
    return true
end

-- What is discovered stays discovered, so a yes is only asked for once. Returns a
-- function for many buildings in a row: the answer needs the setting and the map's own
-- record, which are looked up once.
function Game.discovered()
    if Options.get("unexplored") then return function() return true end end
    local visited = WorldMapVisited.getInstance()
    return function(b)
        if b.discovered then return true end
        if visited:isKnown(math.floor(b.cx), math.floor(b.cy)) or Memory.buildings[b.id] ~= nil then
            b.discovered = true
            return true
        end
        return false
    end
end

-- The zombies a player can see right now, as the engine works out what the player sees (the core's Spotted: the
-- engine's own list of what is in sight, filled every frame by IsoPlayer.updateLOS): only what is in sight, never a
-- look at zombies that are loaded but not seen, and nothing is asked of the server. A zombie playing dead, a dead
-- one, and one on another floor than the road are not sightings (Sightings.points). Called every quarter second for
-- each local player: what one sees is evidence of the world.
function Game.sight(body)
    if not Options.get("sightings") or isGamePaused() then return end
    local points = Sightings.points(Spotted.entries(body.character))
    if #points == 0 then return end
    local before = Sightings.count
    local gained = Sightings.see(points, getGameTime():getWorldAgeHours())
    if gained > 0 then log:detail("sighting", { zombies = #points / 2, areas = Sightings.count, new = Sightings.count - before, x = math.floor(body.character:getX()), y = math.floor(body.character:getY()) }) end
end

-- The ways into buildings near a player (Access), looked at again when the player has moved
-- AGAIN_TILES since the last look began, or AGAIN_MS have passed (a door opened, a window
-- broken: no event gives these cheaply, IsoDoor.ToggleDoorActual fires only OnContainerUpdate
-- with nothing to say which). One look at a time, in steps (Watch.waysJob).
Game.AGAIN_TILES, Game.AGAIN_MS = 6, 10000
function Game.lookAtWays(body, now)
    local player = body.character
    if not Options.get("remember") or not World.ready or Work.busy("access") or player:isDead() then return end
    local x, y = player:getX(), player:getY()
    local last = Game.lastLook[body.num]
    if last and Geom.dist(x, y, last.x, last.y) < Game.AGAIN_TILES and now - last.at < Game.AGAIN_MS then return end
    Game.lastLook[body.num] = { x = x, y = y, at = now }
    Work.routine("access", Watch.waysJob(player), nil, function() log:warn("access", { what = "look at ways in failed", x = math.floor(x), y = math.floor(y) }) end)
end

-- Other players this client has loaded (RSP-05), noted as where and when someone else was
-- (Others): a container that changed while one was in or near its building is not taken for the
-- game's doing. getOnlinePlayers() on a client is GameClient.getPlayers(), the IDToPlayerMap the
-- server fills: every player at connect, but a remote one that has sent nothing for 5 s is taken out
-- (GameClient.timeoutRemotePlayers), and the server sends a player's moves only to the clients it is
-- relevant to (UdpConnection.isRelevantTo: their loaded area), so what is left is the players near
-- enough to be loaded. Local players (this client's, split screen included) are not others. A player
-- in a vehicle is not noted: the loot window then offers only that vehicle's containers
-- (ISInventoryPage.refreshBackpacks). Only players in sight are noted (see below). Called once a
-- second for each local player; nothing in single player.
function Game.others(body)
    if not isClient() or isGamePaused() or not Options.get("remember") then return end
    local player = body.character
    local list = getOnlinePlayers()
    local n = list and list:size() or 0
    if n == 0 then return end
    local now = getGameTime():getWorldAgeHours()
    local seen, started = 0, 0
    for i = 0, n - 1 do
        local p = list:get(i)
        -- Only a player this one can see, as the map's fog has it: on a square in sight now
        -- (IsoGridSquare.isCanSee) and seen by the engine's own test (IsoPlayer.checkCanSeeClient:
        -- the facing cone and the server's options), never one invisible or in ghost mode. One out
        -- of sight is not noted, which is "not known", never "no one" (Others.near).
        local sq = p and p:getSquare()
        if p and p ~= player and not p:isLocalPlayer() and not p:isDead() and not p:getVehicle() and not p:isInvisible() and not p:isGhostMode()
            and sq and sq:isCanSee(body.num) and player:checkCanSeeClient(p) then
            local building = sq and sq:getBuilding()
            local b = building and World.fromDef(building:getDef()) or nil
            started = started + Others.saw(p:getX(), p:getY(), b and b.id or nil, now)
            seen = seen + 1
        end
    end
    if started > 0 then log:detail("others", { what = "another player seen", players = seen, started = started, places = Others.size(), x = math.floor(player:getX()), y = math.floor(player:getY()) }) end
end

-- What the player is told, above their head: `told` is good news, `tell` is not. Said to the player a call names
-- (toldTo, tellTo), else the one the adapter speaks to (Game.speaker).
local function say(body, good, key, ...)
    local player = body and body.character
    if not player then return end
    local text = getText("UI_SecondNature_map_" .. key, ...)
    if good then HaloTextHelper.addGoodText(player, text) else HaloTextHelper.addBadText(player, text) end
end
function Game.toldTo(body, key, ...) say(body, true, key, ...) end
function Game.tellTo(body, key, ...) say(body, false, key, ...) end
function Game.told(key, ...) say(Game.speaker(), true, key, ...) end
function Game.tell(key, ...) say(Game.speaker(), false, key, ...) end

-- The watch list, said above the head of the player who looked into a container that holds something on it
-- (Watch.watchedHere): the first few names, the rest counted. `pn` is that player's number (split screen has up to four).
Watch.onWatched = function(hits, record, pn)
    local names, more = Watched.names(hits, Items.name, 3)
    local text = table.concat(names, ", ")
    if more > 0 then text = text .. " " .. getText("UI_SecondNature_map_andMore", tostring(more)) end
    local player = pn ~= nil and getSpecificPlayer(pn) or nil
    say(player and Body.of(player) or Game.speaker(), true, "watchedHere", text)
end

-- The parts of the adapter, each putting its functions on this table.
require("SecondNature/Map/Game/Build")(Game)
require("SecondNature/Map/Game/Load")(Game)
require("SecondNature/Map/Game/Save")(Game)
require("SecondNature/Map/Game/Packs")(Game)
require("SecondNature/Map/Game/Exchange")(Game)

-- The zombies the player saw, for the quiet objective when the setting is on and there are
-- any: how dangerous each place is by them, and a mark of what that was made from (the
-- evidence as it stands and the hour, since it ages).
local function sightedNow()
    if not Options.get("sightings") or Sightings.count == 0 then return nil end
    local now, life = getGameTime():getWorldAgeHours(), Options.get("sightingLife")
    return function(x, y) return Sightings.risk(x, y, now, life) end, "s" .. tostring(Sightings.version) .. ":" .. tostring(math.floor(now)) .. ":" .. tostring(life)
end

Route.env = { position = function() return Game.position(nil) end, driving = function() return Game.driving(nil) end, heading = function() return Game.heading(nil) end,
    risk = Game.risk, priorOn = function() return Options.get("riskMap") end, sightings = sightedNow, later = function(step, done, failed) Work.now("route", step, done, failed) end,
    background = function(step, done, failed, key) Work.now(key or "routePreview", step, done, failed) end }
Trip.env = { now = Clock.wallMs, arrive = function() return Options.get("arrive") end, offMs = function() return Options.get("reroute") * 1000 end }

-- Today's dawn and dusk and the time now, as the game's own foraging code reads them
-- (forageSystem.getTimeOfDay: getClimateManager():getSeason():getDawn() / :getDusk(), against
-- getGameTime():getTimeOfDay()). Nil, with why, where any of it cannot be read: a day that never ends
-- or never begins is said as such, and a clock or length of day that is not a sane number is not used.
function Game.daylight()
    local time, climate = getGameTime(), getClimateManager()
    local season = climate and climate:getSeason()
    if not (time and season) then return nil, "noDusk" end
    -- A world where the sun never sets (or never rises) is read as that, not as unknown.
    if season:isEndlessDay() then return { endless = "day" } end
    if season:isEndlessNight() then return { endless = "night" } end
    local tod, dawn, dusk, perDay = time:getTimeOfDay(), season:getDawn(), season:getDusk(), time:getMinutesPerDay()
    if not (Num.finite(tod, 0, 24) and Num.finite(dawn, 0, 24) and Num.finite(dusk, 0, 24) and dawn < dusk and Num.finite(perDay, 1e-3, 1e6) and perDay > 0) then return nil, "noDusk" end
    -- minutesPerDay is the real minutes in a game day at normal speed: a game day is 24 hours.
    return { tod = tod, dawn = dawn, dusk = dusk, perSecond = 24 / (perDay * 60) }
end
Dusk.env = { read = function() return Game.daylight() end }
Gas.env = {
    square = function(x, y, z) local cell = getCell() return cell and cell:getGridSquare(x, y, z) or nil end,
    infinite = function() return SandboxVars ~= nil and SandboxVars.FuelStationGasInfinite == true end,
    lineStepper = Route.lineStepper, progress = Route.progress, busy = Route.working, position = function() return Game.position(nil) end,
    -- The route and its legs: a leg finished by Route.calculate bumps only legSerial.
    version = function() return tostring(Route.version) .. ":" .. tostring(Route.legSerial or 0) end }

-- A server sends its clock every ten seconds (GameTime.sendTimeSync), and the clock
-- helps decide which history belongs to the world: the core's Owner settles the world's key then, and the load waits
-- for that as well as this long.
local SETTLE_MS = 12000

function Game.start()
    Game.loadAt = Clock.wallMs() + (isClient() and SETTLE_MS or 0)
    Game.loaded, Game.loading = false, false
    log:event("map.start", { client = isClient(), game = tostring(getCore():getVersion()), mods = #Game.activeMods() })
    -- The restock rules in Restock.MECHANICS were read from one build; this is the one running.
    local verdict = Restock.check()
    log:event("restock", { what = "rules checked against this build", state = verdict.state, why = verdict.why, build = verdict.build, table = Restock.MECHANICS.build })
    Game.buildIndex()
end

-- The cadences. The quarter second runs on the wall clock, paused or not (the minimap follows speed even with the
-- world map closed, and what the player reads while paused is kept current); the others are what the game does while it
-- runs, so they count the clock that stops with the game (Clock.every).
local FAST_MS = 250
local fastAt = 0
local slow, ruleCheck, minute, autosave = Clock.every(1000), Clock.every(10000), Clock.every(60000), Clock.every(120000)

-- What runs four times a second for the route follower. The vehicle's heading is read before the trip is: reaching a stop
-- starts the next leg's calculation, which starts with that heading (read after, the next leg began with the look before,
-- a corner short).
local following = nil
function Game.fastTick(body, now)
    local player = body.character
    -- Another player following starts the samples again.
    if following ~= body.num then speeds, tracks, lastHeading, tracked, following = {}, {}, nil, nil, body.num end
    Log.guard("map.heading", Game.sampleHeading, player)
    Log.guard("map.trip", Trip.update, player:getX(), player:getY(), player:getZ())
    Log.guard("map.speed", Game.sampleSpeed, player, now)
    Log.guard("map.legs", Game.timeLegs, player, now)
end

local function anyLocal() return Body.locals()() ~= nil end

function Game.tick()
    local now = Clock.wallMs()
    if Game.loadAt and now >= Game.loadAt and Files.ready() and anyLocal() then
        Game.loadAt = nil
        slow:reset() ruleCheck:reset() minute:reset() autosave:reset()
        Game.load()
    end
    if not Game.loaded then return end
    local followed = Game.follower()
    if now - fastAt >= FAST_MS then
        fastAt = now
        if followed then Game.fastTick(followed, now) end
        for body in Body.locals() do Log.guard("map.sightings", Game.sight, body) end
        -- The minimap follows speed even with the world map closed.
        if Game.onFastTick then Log.guard("map.fast", Game.onFastTick) end
        if not isGamePaused() then
            -- Every player on this machine (split screen) has a loot window of their own.
            for body in Body.locals() do
                Log.guard("map.watch", Watch.tick, body.character)
                -- Which doors and windows the player goes through, from where they stand and stood a look ago.
                Log.guard("map.passage", Watch.passage, body.character)
            end
            Log.guard("map.rechecks", Watch.rechecks)
        end
    end
    if slow:due() then
        if not isGamePaused() and World.ready then
            for body in Body.locals() do
                Log.guard("map.position", Watch.position, body.character)
                Log.guard("map.access", Game.lookAtWays, body, now)
                Log.guard("map.vehicles", Vehicles.tick, body.character, now)
                Log.guard("map.others", Game.others, body)
            end
        end
        local v = Trip.view
        if v and followed then
            local player = followed.character
            log:detail("trip", { x = math.floor(player:getX()), y = math.floor(player:getY()), to = v.stop.name, left = Num.round(v.remaining), off = Num.round(v.offBy),
                street = v.street, turn = v.turn and v.turn.kind, turnIn = v.turnIn and Num.round(v.turnIn), kmh = player:getVehicle() and Num.round(player:getVehicle():getCurrentSpeedKmHour()) or nil })
        end
    end
    if ruleCheck:due() then
        Log.guard("map.rules", Game.checkRules, "play")
        Log.guard("map.index", Game.checkIndex, "play", false)
    end
    if minute:due() then
        Log.guard("map.index", Game.checkIndex, "play", true)
        Log.guard("map.sightings.prune", function() Sightings.prune(getGameTime():getWorldAgeHours(), Options.get("sightingLife")) end)
        -- Reminders that have come due, told once each, above the player's head.
        Log.guard("map.reminders", function()
            for _, r in ipairs(Journal.due(getGameTime():getWorldAgeHours())) do
                Game.told("reminderDue", r.name)
                log:event("reminder", { what = "due", name = r.name, x = r.x, y = r.y, due = r.due })
            end
        end)
    end
    if autosave:due() then Log.guard("map.save", Game.saveSoon) end
end

return Game
