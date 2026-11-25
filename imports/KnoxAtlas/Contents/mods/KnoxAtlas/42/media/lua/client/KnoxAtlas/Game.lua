-- The one place that knows how the pieces meet the running game: building the
-- index, per-player ticks, saving, and the options the engine gives us.
local Log = require "KnoxAtlas/Log"
local Snap = require "KnoxAtlas/Snap"
local Work = require "KnoxAtlas/Work"
local Util = require "KnoxAtlas/Util"
local Items = require "KnoxAtlas/Items"
local Loot = require "KnoxAtlas/Loot"
local World = require "KnoxAtlas/World"
local Roads = require "KnoxAtlas/Roads"
local Store = require "KnoxAtlas/Store"
local Places = require "KnoxAtlas/Places"
local Memory = require "KnoxAtlas/Memory"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Watch = require "KnoxAtlas/Watch"
local Vehicles = require "KnoxAtlas/Vehicles"
local Options = require "KnoxAtlas/Options"
local Game = { ready = false }

function Game.player() return getSpecificPlayer(0) end

function Game.position()
    local p = Game.player()
    if not p then return 0, 0, 0 end
    return p:getX(), p:getY(), p:getZ()
end

function Game.driving()
    local p = Game.player()
    return p ~= nil and p:getVehicle() ~= nil
end

function Game.imperial()
    return getCore():getOptionMeasurementFormat() == "Imperial"
end

function Game.distance(tiles) return Util.distance(tiles, Game.imperial()) end

-- Same rule the map itself uses to hide what has not been discovered.
function Game.known(x, y)
    if Options.get("unexplored") then return true end
    return WorldMapVisited.getInstance():isKnown(math.floor(x), math.floor(y))
end

function Game.knownBuilding(b)
    if Options.get("unexplored") then return true end
    local visited = WorldMapVisited.getInstance()
    return visited:isKnown(math.floor(b.cx), math.floor(b.cy)) or Memory.buildings[b.id] ~= nil
end

local function sandbox(name, fallback)
    local o = getSandboxOptions():getOptionByName(name)
    local v = o and o:getValue()
    if v == nil then return fallback end
    return v
end

-- Streets from every loaded map, mod maps included, read through a private map
-- object so the player's own map is never touched.
local function readStreets()
    local api = UIWorldMap.new({}):getAPIv3():getStreetsAPI()
    local editor = api:getEditorAPI()
    local dirs, raw = getLotDirectories(), {}
    for i = 0, dirs:size() - 1 do
        local file = "media/maps/" .. dirs:get(i) .. "/streets.xml"
        if fileExists(file) then
            api:addStreetData(file)
            editor:setStreetData(file)
            for s = 0, editor:getStreetCount() - 1 do
                local street = editor:getStreetByIndex(s)
                local pts = {}
                for p = 0, street:getNumPoints() - 1 do
                    pts[#pts + 1] = street:getPointX(p)
                    pts[#pts + 1] = street:getPointY(p)
                end
                raw[#raw + 1] = { name = street:getTranslatedText(), width = street:getWidth(), pts = pts }
            end
        end
    end
    return raw
end

function Game.buildIndex()
    Game.ready = false
    Work.add("items", Items.builder(getScriptManager():getAllItems()))
    Work.add("buildings", World.builder(getWorld():getMetaGrid():getBuildings()))
    local modifiers = {}
    Work.add("loot", Loot.builder({ suburbs = SuburbsDistributions, procedural = ProceduralDistributions and ProceduralDistributions.list, vehicles = VehicleDistributions,
        modifier = function(item)
            local m = modifiers[item]
            if not m then m = ItemPickerJava.getLootModifier(item) modifiers[item] = m end
            return m
        end,
        multiplier = getSandboxOptions():getCurrentLootMultiplier(), rollsMultiplier = sandbox("RollsMultiplier", 1) }))
    local build
    Work.add("streets", function()
        if not build then build = Roads.builder(readStreets()) return false end
        return build()
    end, function()
        Game.ready = true
        Log.info("index", { items = #Items.groups, buildings = World.count, streets = #Roads.streets, junctions = #Roads.nodes, roadParts = #Roads.parts,
            lootLists = Util.count(Loot.lists), lootItems = Util.count(Loot.byItem) })
        if Route.exists() then Route.calculate("index ready") end
    end)
end

-- Zombie population baked into the map (0..1), not live zombies. The map stores a
-- byte per chunk; IsoMetaChunk turns it into 0.06 + 11.94 * (byte * 0.5 * population
-- factor / 255). Undone here, real bytes are 0 in the wild and 1 to 10 in towns, and
-- noisy from chunk to chunk, so a few chunks around the point are averaged.
local POPULATION = { 4, 3, 2, 1, 0.35 }
local AROUND = { 0, 0, 24, 0, -24, 0, 0, 24, 0, -24 }
function Game.risk(x, y)
    local factor = POPULATION[sandbox("Zombies", 4)]
    if not factor then return 0 end
    local world, sum = getWorld(), 0
    for i = 1, #AROUND, 2 do
        local chunk = world:getMetaChunk(math.floor((x + AROUND[i]) / 8), math.floor((y + AROUND[i + 1]) / 8))
        if chunk then sum = sum + (chunk:getZombieIntensity(false) - 0.06) / 11.94 * 255 / (0.5 * factor) end
    end
    return Util.clamp(sum / (#AROUND / 2) / 4, 0, 1)
end

function Game.load()
    Store.open(getGameTime():getWorldAgeHours())
    Places.load()
    Memory.load()
    local prefs = (Store.load("prefs") or {})[1] or {}
    if prefs.drive then Route.pace.drive = prefs.drive end
    if prefs.walk then Route.pace.walk = prefs.walk end
    Vehicles.fuel = prefs.fuel or {}
    Route.objective, Route.avoidHighways = prefs.objective or "fast", prefs.avoidHighways or false
    Options.hud = prefs.hud
    Route.plan, Route.undo, Route.dirty = nil, {}, false
    if prefs.plan and prefs.plan.stops and #prefs.plan.stops > 0 then
        Route.plan = prefs.plan
        Route.plan.vias, Route.plan.avoid = Route.plan.vias or {}, Route.plan.avoid or {}
        Log.info("route", { what = "restored", route = Route.summary() })
    end
    Log.info("loaded", { places = #Places.list, routes = #Places.routes, containers = Memory.total, buildings = Util.count(Memory.buildings), vehicles = Util.count(Memory.vehicles) })
end

function Game.save(why)
    if not Store.world or not Game.loaded then return end
    local began = getTimestampMs()
    local cells = Memory.save()
    if Route.dirty or Route.paceDirty then
        local ok = Store.save("prefs", { { drive = Route.pace.drive, walk = Route.pace.walk, fuel = Vehicles.fuel, objective = Route.objective, avoidHighways = Route.avoidHighways, hud = Options.hud, plan = Route.plan } })
        if ok then Route.dirty, Route.paceDirty = false, false end
    end
    if why ~= "periodic" then Store.stamp(getGameTime():getWorldAgeHours()) end
    Log.debug("save", { why = why, cells = cells, ms = getTimestampMs() - began })
end

Route.env = { position = Game.position, driving = Game.driving, risk = Game.risk }
Trip.env = { now = function() return getTimestampMs() end, arrive = function() return Options.get("arrive") end }

Snap.extra.route = function() return Route.summary() end
Snap.extra.trip = function()
    local v = Trip.view
    return v and { to = v.stop.name, remaining = Util.round(v.remaining), off = v.off, offBy = Util.round(v.offBy), turn = v.turn and v.turn.kind, turnIn = v.turnIn and Util.round(v.turnIn) }
end
Snap.extra.memory = function() return { containers = Memory.total, visit = Watch.visit and Watch.visit.key, inside = Watch.inside and Watch.inside.id } end
Snap.extra.index = function() return { ready = Game.ready, jobs = #Work.queue } end

-- A server sends its clock every ten seconds (GameTime.sendTimeSync), and the clock
-- helps decide which history belongs to the world.
local SETTLE_MS = 12000

function Game.start()
    Game.loadAt = getTimestampMs() + (isClient() and SETTLE_MS or 0)
    Game.loaded = false
    Game.buildIndex()
end

local fast, slow, minute, autosave = 0, 0, 0, 0
function Game.tick()
    local now = getTimestampMs()
    if Game.loadAt and now >= Game.loadAt and Game.player() then
        Game.loadAt = nil
        minute, autosave = now, now
        -- After a failed load nothing is recorded or saved: half a history must not
        -- be written over a whole one.
        Game.loaded = Log.guard("load", Game.load)
        if Game.ready and Route.exists() then Route.calculate("loaded") end
        Log.info("player", { state = Snap.state() })
    end
    if not Game.loaded then
        Log.guard("work", Work.tick, 8)
        return
    end
    -- Building the index may use more of a frame while the map covers the world.
    Log.guard("work", Work.tick, (ISWorldMap_instance and ISWorldMap_instance:isVisible()) and 12 or 4)
    local player = Game.player()
    if not player then return end
    if now - fast >= 250 then
        fast = now
        Log.guard("trip", Trip.update, player:getX(), player:getY())
        if not isGamePaused() then
            Log.guard("watch", Watch.tick, player)
            Log.guard("rechecks", Watch.rechecks)
        end
    end
    if now - slow >= 1000 then
        slow = now
        if not isGamePaused() and World.ready then
            Log.guard("position", Watch.position, player)
            Log.guard("vehicles", Vehicles.tick, player, now)
        end
        if Trip.view then
            local v = Trip.view
            Log.debug("trip", { x = math.floor(player:getX()), y = math.floor(player:getY()), to = v.stop.name, left = Util.round(v.remaining), off = Util.round(v.offBy),
                street = v.street, turn = v.turn and v.turn.kind, turnIn = v.turnIn and Util.round(v.turnIn), kmh = player:getVehicle() and Util.round(player:getVehicle():getCurrentSpeedKmHour()) or nil })
        end
    end
    if now - minute >= 60000 then
        minute = now
        Log.guard("perf", Log.flushPerf)
    end
    if now - autosave >= 120000 then
        autosave = now
        Log.guard("save", Game.save, "periodic")
    end
end

return Game
