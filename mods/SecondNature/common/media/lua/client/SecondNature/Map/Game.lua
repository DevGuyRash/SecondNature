-- The one place that knows how the pieces meet the running game: building the
-- index, per-player ticks, saving, and the options the engine gives us.
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Work = require "SecondNature/Core/Runtime/Work"
local Format = require "SecondNature/Map/Format"
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Items = require "SecondNature/Map/Items"
local Search = require "SecondNature/Map/Search"
local Recipes = require "SecondNature/Map/Recipes"
local Models = require "SecondNature/Map/Models"
local Defs = require "SecondNature/Map/Defs"
local Loot = require "SecondNature/Map/Loot"
local World = require "SecondNature/Map/World"
local Roads = require "SecondNature/Map/Roads"
local Index = require "SecondNature/Map/Index"
local Store = require "SecondNature/Map/Store"
local Places = require "SecondNature/Map/Places"
local Memory = require "SecondNature/Map/Memory"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Sightings = require "SecondNature/Map/Sightings"
local Watch = require "SecondNature/Map/Watch"
local Vehicles = require "SecondNature/Map/Vehicles"
local Options = require "SecondNature/Map/Options"
local Restock = require "SecondNature/Map/Restock"
local Revisit = require "SecondNature/Map/Revisit"
local Journal = require "SecondNature/Map/Journal"
local Others = require "SecondNature/Map/Others"
local Watched = require "SecondNature/Map/Watched"
local Dusk = require "SecondNature/Map/Dusk"
local Gas = require "SecondNature/Map/Gas"
local Rounds = require "SecondNature/Map/Rounds"
local Game = { ready = false }

-- Plain modules receive live reads through these functions; none requires an adapter.
function Game.revealAllowed()
    -- Revealing the whole map is the server's to allow. In multiplayer only where the
    -- server already makes the whole map known.
    if not isClient() then return true end
    local o = getSandboxOptions():getOptionByName("Map.MapAllKnown")
    if o and o:getValue() == true then return true end
    return false, "server"
end

function Game.buildingAt(x, y)
    if not getWorld then return nil end
    return getWorld():getMetaGrid():getBuildingAt(x, y)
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

World.env = { buildingAt = Game.buildingAt }
Options.env = { revealAllowed = Game.revealAllowed }
Recipes.env = { resourceKind = Game.resourceKind }
Search.env = { itemWeight = Game.itemWeight }
Restock.env = { options = Game.restockOptions, safehouseRule = Game.restockSafehouseRule,
    verification = Game.restockVerification, place = Game.restockPlace }

function Game.player() return getSpecificPlayer(0) end

function Game.position()
    local p = Game.player()
    if not p then return 0, 0, 0 end
    return p:getX(), p:getY(), p:getZ()
end

-- The vehicle's speed over the last few seconds, in tiles a second, when it has been
-- steady (within a fifth of its average, never stopped); nil otherwise. Paused time is
-- not driving time, so samples taken while paused are left out.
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
-- reversed out of a driveway is not taken to be heading backwards (Opus review). Only if the facing cannot be read, the
-- way it moved over the last two seconds (eight looks a quarter of a second apart, paused time left out), once that is
-- HEADING_MOVE tiles or more, kept while the player stays in that vehicle (another vehicle starts again). Nil on foot,
-- and when neither is known.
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
function Game.heading()
    local player = Game.player()
    local vehicle = player and player:getVehicle()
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
-- when it began, for the travel statistics.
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
            log:event("leg timed", { stop = finished.name, trip = trip, expected = Num.round(legWatch.expected), actual = Num.round(actual), trips = s and s.n, over = over })
        end
        legWatch = nil
    end
    if v and not legWatch and player:getVehicle() then
        -- Turns counted as the route panel counts them: the roads on the leg.
        local turns = #((Route.legs[1] and Route.legs[1].roads) or {})
        legWatch = { stop = stopId, start = Game.activeMs, expected = (Route.estimates(v.remaining, turns, nil, Route.legs[1] and Route.timeOf(Route.legs[1], v.remaining))), driven = true,
            seeded = Route.pace.prior > Route.PRIOR_MAX }
    end
    -- A leg partly walked is not a driving time.

end

function Game.driving()
    local p = Game.player()
    return p ~= nil and p:getVehicle() ~= nil
end

function Game.imperial()
    return getCore():getOptionMeasurementFormat() == "Imperial"
end

function Game.distance(tiles) return Format.distance(tiles, Game.imperial()) end

-- Same rule the map itself uses to hide what has not been discovered.
function Game.known(x, y)
    if Options.get("unexplored") then return true end
    return WorldMapVisited.getInstance():isKnown(math.floor(x), math.floor(y))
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

local function sandbox(name, fallback)
    local o = getSandboxOptions():getOptionByName(name)
    local v = o and o:getValue()
    if v == nil then return fallback end
    return v
end

-- Streets from every loaded map, mod maps included, as the game's own map reads them. The engine's call for it (WorldMap.addStreetData,
-- which parses the whole file: 93 to 104 ms in one call in the game, lab batch 3, against the 2 ms a step should take; javap, 42.22.2)
-- cannot be split. It keeps what it parsed (WorldMapStreets.s_fileNameToData, by file), so a second read of a file is a lookup, but Lua
-- cannot ask whether a file was read already, and at load the player's own map has not been opened (ISWorldMap reads the same files
-- when it first is), so the first read is the whole parse. So the file is read here, a few tags a step, by StreetsXml, which
-- follows the engine's parser field for field (getGameFilesInput gives the file the engine would read: the lookup that finds a mod's map;
-- it is a DataInputStream over an unbuffered file, so a byte is a system call there: not timed in the game).
-- A line is read with one call (readLine), whose cost is its length, so the first line is read a byte at a time, 256 bytes a step, and a file
-- whose first line is over 1,024 bytes (a minified file), that is over 4 MiB (available), or that has a line over 4,096 bytes later, is read by the
-- engine, with the file named in the log. (A long line after a short first line is still one call for that line: not bounded, not measured.)
-- The engine reads a file, as it did before, wherever this cannot: no stream for it, anything that is not the one shape the game's own file has
-- (StreetsXml is strict: its header says the shape; it does not say what is wrong with a file, the engine does), an error from the stream (it is a
-- static one shared with every mod that reads a file: another mod's endFileInput() closes it), a file over those bounds. That read is the old one in steps of its own, one call that can take long to a step (the map object, its
-- interface, the streets interface, the editor's, the file's streets read, the editor's copy and their count; then 16 points of a street a step).
-- The first use of an engine call can cost far more than the next (lab batch 7: the busiest step was 9 to 11 ms in cold loads, 2 ms warm), and no code of the mod
-- can split a call, so each is alone in its step: the file is opened (stage open), its size asked (size), one byte of its first line read (probe1), then up to
-- Game.STREET_PROBE of them a step (probe), one line (lines1), then up to Game.STREET_TAGS lines a step (lines). The probe and the lines also end when 1 ms has
-- passed (Work.slice). Not timed in the game since.
-- A cancelled job closes the stream it holds. Each stage's time is in the log ("streets", what "read": the ms of each stage and the slowest
-- step), and a step over 10 ms is said as it happens, so that the next game log names the slow one.
Game.STREET_POINTS = 16
-- Tags and lines a step of reading a file reads, bytes of the first line a step, the longest first line, line and file.
Game.STREET_TAGS = 20
Game.STREET_PROBE = 256
Game.STREET_FIRST_LINE = 1024
Game.STREET_LINE = 4096
Game.STREET_FILE = 4 * 1024 * 1024
local function streetReader(raw)
    local StreetsXml = require "SecondNature/Map/StreetsXml"
    local ui, v3, api, editor, dirs, d, i, count = nil, nil, nil, nil, nil, 0, 0, 0
    local file, stage = nil, "dirs"
    -- The street being copied from the engine's editor: its handle, how many points it has and the ones copied.
    local street, n, p, pts = nil, 0, 0, nil
    -- The file being read here: its stream, its parser, how many streets were in `raw` before it, and the bytes of its first line so far.
    local stream, parser, before, first = nil, nil, 0, nil
    local times, counts, own, engine, slow, fallbacks = {}, {}, 0, 0, nil, {}
    local function clock() return getTimestampMs and getTimestampMs() or 0 end
    local function closeStream()
        if stream then pcall(stream.close, stream) end
        stream = nil
    end
    local function drop(why)
        -- Nothing of this file is kept: the engine reads it whole instead.
        log:event("streets", { what = "read by the engine", file = file, why = why })
        fallbacks[#fallbacks + 1] = tostring(file)
        for k = #raw, before + 1, -1 do raw[k] = nil end
        closeStream()
        parser, first, stage = nil, nil, "engine"
    end
    -- Up to Game.STREET_TAGS lines a step, each given to the parser on its own (it is strict: whatever is not the shape of the game's own file it gives
    -- up on, and the engine reads the file). An error from the stream (another mod's endFileInput() closes the one shared static stream) is the same.
    -- A line is the unit and the clock is looked at after each one: a line of the real file is read a byte at a time from an
    -- unbuffered stream (a call into the game for each), so looking at every 4th was up to three lines past the millisecond, which
    -- was a step of 2 ms in 37 of 452 in lab batch 8 (a step then took 1.05 ms on average).
    local function lines(budget)
        local over = Work.slice(1)
        local ok, why = pcall(function()
            while budget > 0 and not parser.fallback do
                local text = stream:readLine()
                budget = budget - 1
                if text == nil then
                    parser:finish()
                    if not parser.fallback then
                        closeStream()
                        parser, stage, own = nil, "next", own + 1
                    end
                    return
                end
                if #text > Game.STREET_LINE then
                    parser:giveUp("a line of " .. #text .. " bytes (over " .. Game.STREET_LINE .. ")")
                    return
                end
                parser:line(text)
                if over() then return end
            end
        end)
        if not ok then drop("the stream failed: " .. tostring(why))
        elseif parser and parser.fallback then drop(parser.why or "text it cannot read as the engine would")
        elseif parser and stage == "lines1" then stage = "lines" end
    end
    -- The first line, a byte at a time (the stream is not buffered): up to Game.STREET_PROBE bytes a step, Game.STREET_FIRST_LINE in all.
    local function probe(budget)
        local over = Work.slice(16)
        local ok, why = pcall(function()
            first = first or {}
            for _ = 1, budget do
                local byte = stream:read()
                if byte == nil or byte < 0 or byte == 10 then
                    parser:line(table.concat(first))
                    first = nil
                    stage = "lines1"
                    return
                end
                if byte > 127 then
                    parser:giveUp("a byte above 127 (UTF-8 or a byte order mark)")
                    return
                end
                first[#first + 1] = string.char(byte)
                if #first > Game.STREET_FIRST_LINE then
                    parser:giveUp("a first line over " .. Game.STREET_FIRST_LINE .. " bytes (a file with no line breaks)")
                    return
                end
                if over() then return end
            end
        end)
        if not ok then drop("the stream failed: " .. tostring(why))
        elseif parser.fallback then drop(parser.why)
        elseif stage == "probe1" then stage = "probe" end
    end
    local function step()
        if street then
            local last = math.min(n, p + Game.STREET_POINTS)
            while p < last do
                pts[#pts + 1] = street:getPointX(p)
                pts[#pts + 1] = street:getPointY(p)
                p = p + 1
            end
            if p >= n then
                raw[#raw + 1] = { name = street:getTranslatedText(), width = street:getWidth(), pts = pts, map = d }
                street, pts = nil, nil
            end
            return false
        end
        if stage == "lines" then lines(Game.STREET_TAGS)
        elseif stage == "lines1" then lines(1)
        elseif stage == "probe" then probe(Game.STREET_PROBE)
        elseif stage == "probe1" then probe(1)
        elseif stage == "dirs" then dirs, stage = getLotDirectories(), "next" raw.maps = {}
        elseif stage == "open" then
            local ok, opened = pcall(getGameFilesInput, file)
            if ok and opened then
                before, stream = #raw, opened
                stage = "size"
            else
                log:event("streets", { what = "read by the engine", file = file, why = ok and "no stream for the file" or tostring(opened) })
                fallbacks[#fallbacks + 1] = tostring(file)
                stage = "engine"
            end
        elseif stage == "size" then
            -- The size of the file, to say no to one too large to be what this is for.
            local size = select(2, pcall(stream.available, stream))
            if type(size) == "number" and size > Game.STREET_FILE then
                stage = "engine"
                log:event("streets", { what = "read by the engine", file = file, why = "a file of " .. size .. " bytes (over " .. Game.STREET_FILE .. ")" })
                fallbacks[#fallbacks + 1] = tostring(file)
                closeStream()
            else
                parser = StreetsXml.new(function(name, width, points) raw[#raw + 1] = { name = getText(name), width = width, pts = points, map = d } end)
                stage = "probe1"
            end
        elseif stage == "engine" then stage, engine = editor and "add" or "map", engine + 1
        elseif stage == "map" then ui, stage = UIWorldMap.new({}), "v3"
        elseif stage == "v3" then v3, stage = ui:getAPIv3(), "api"
        elseif stage == "api" then api, stage = v3:getStreetsAPI(), "editor"
        elseif stage == "editor" then editor, stage = api:getEditorAPI(), "add"
        elseif stage == "add" then api:addStreetData(file) stage = "set"
        elseif stage == "set" then editor:setStreetData(file) stage = "count"
        elseif stage == "count" then count, i, stage = editor:getStreetCount(), 0, "copy"
        elseif stage == "copy" and i < count then
            street = editor:getStreetByIndex(i)
            i = i + 1
            n, p, pts = street:getNumPoints(), 0, {}
        elseif stage == "next" or stage == "copy" then
            if d >= dirs:size() then return true end
            local directory = dirs:get(d)
            d = d + 1
            raw.maps[d] = directory
            file = "media/maps/" .. directory .. "/streets.xml"
            stage = fileExists(file) and "open" or "next"
        end
        return false
    end
    local ended = false
    -- "read" when it ended (or failed), "cancelled" when the job was stopped before it did: the ms and steps are of what was done.
    local function report(what)
        if ended then return end
        ended = true
        log:event("streets", { what = what or "read", streets = #raw, filesHere = own, filesByEngine = engine, byEngine = fallbacks, ms = times, steps = counts, slowest = slow })
    end
    local function stop()
        closeStream()
        stream, parser = nil, nil
        report("cancelled")
    end
    return function()
        local was = street and "copy" or stage
        local from = clock()
        local ok, done = pcall(step)
        local spent = clock() - from
        times[was], counts[was] = (times[was] or 0) + spent, (counts[was] or 0) + 1
        if not slow or spent > slow.ms then slow = { stage = was, ms = spent } end
        if spent >= 10 then log:warn("streets", { what = "a step took long", stage = was, ms = spent, file = file }) end
        if not ok then closeStream() report() error(done, 0) end
        if done then report() end
        return done
    end, stop
end

-- The sandbox options the loot index is read under (every loot option 42.22.2's SandboxOptions has
-- that ItemPickerJava.InitSandboxLootSettings or the loot multiplier reads, found with javap). The
-- multiplier itself is apart (Game.lootScale): diminishing loot lowers it as whole days pass, with no
-- option changed. An option this build lacks reads "?": unknown, not zero. Whether the engine
-- itself takes up a changed option mid-session was not established (InitSandboxLootSettings is
-- called by IsoWorld when the world starts, and nothing else was found calling it), so a rebuild
-- may find the same modifiers; it never finds fewer than the options say. RuralLooted is not read
-- by the tables but by the factor applied building by building (Search.lootAt), so it is a
-- fingerprint of its own (`lootRule`, Game.lootRuleFingerprint): a change of it builds no table
-- again but stops and asks again what is on show (Index.PARTS, the partition `lootRule`).
local LOOT_OPTIONS = { "FoodLootNew", "LiteratureLootNew", "SkillBookLoot", "RecipeResourceLoot", "MedicalLootNew", "SurvivalGearsLootNew", "CannedFoodLootNew",
    "WeaponLootNew", "RangedWeaponLootNew", "AmmoLootNew", "MechanicsLootNew", "OtherLootNew", "ClothingLootNew", "ContainerLootNew", "KeyLootNew", "MediaLootNew",
    "MementoLootNew", "CookwareLootNew", "MaterialLootNew", "FarmingLootNew", "ToolLootNew", "RollsMultiplier", "LootItemRemovalList", "ZombiePopLootEffect",
    "InsaneLootFactor", "ExtremeLootFactor", "RareLootFactor", "NormalLootFactor", "CommonLootFactor", "AbundantLootFactor",
    "MaximumDiminishedLoot", "DaysUntilMaximumDiminishedLoot" }
local LOOT_RULE_OPTIONS = { "RuralLooted" }
local function optionsText(names)
    local options = getSandboxOptions()
    local parts = {}
    for _, name in ipairs(names) do
        local o = options:getOptionByName(name)
        local v = o and o:getValue()
        parts[#parts + 1] = name .. "=" .. (v == nil and "?" or tostring(v))
    end
    return table.concat(parts, ";")
end
function Game.lootFingerprint() return optionsText(LOOT_OPTIONS) end
function Game.lootRuleFingerprint() return optionsText(LOOT_RULE_OPTIONS) end

-- The loot multiplier now (42.22.2 SandboxOptions.getCurrentLootMultiplier, javap -c: the float
-- 1 - pct / 100f, pct the int getCurrentDiminishedLootPercentage(), MaximumDiminishedLoot * days /
-- DaysUntil... in ints, the days whole, at least 1 and at most DaysUntil..., kept to 0..100), as
-- the text the loot tables are read at (Game.lootScaleOf). Nil where it cannot be read.
--
-- The rule: diminishing loot moves the multiplier a whole percent at a time, some days, and the
-- tables are read again only when it moves by about a twentieth of itself: to the nearest 0.05
-- from 0.5 up, to the nearest 0.02 from 0.2 up, and below 0.2 as it is (each whole percent there
-- is a twentieth or more). So the tables are at most 0.025 off the game's multiplier and at most
-- 5% of it; a run from no diminishing to 99% reads them again 44 times. A multiplier above 0 is
-- never taken as 0 (at 98% diminished the game still spawns at 0.02); one of exactly 0 is
-- loot off (every roll's chance is multiplied by it, ItemPickerJava.getActualSpawnChance), and
-- the tables then hold nothing, which is said as that (Search.lootOff), not as nothing found.
-- The game asks for it per square (with the container's square), and the per-square percentage
-- differs only under a Region zone with no name, where RuralLooted multiplies it
-- (Loot.namelessPercent); a square with no Region zone has the region "General", not null, and
-- gets the same value as with no square. So the tables are at this value, and a building under
-- such a zone is scaled where its chance is worked out (Search.lootAt, Game.readLootRule).
-- The same text for the same value (format %.3g: 0.2 whether it came as 0.20 or 0.19999999), so
-- the fingerprint does not change when the value does not.
function Game.lootScaleOf(m)
    if m == nil then return nil end
    if m <= 0 then return "0" end
    if m < 0.2 then return string.format("%.3g", m) end
    local step = m >= 0.5 and 5 or 2
    return string.format("%.3g", math.floor(m * 100 / step + 0.5) * step / 100)
end
function Game.lootScale()
    return Game.lootScaleOf(getSandboxOptions():getCurrentLootMultiplier())
end
-- The multiplier the loot tables are read at: the fingerprint's, so they are as far from the
-- game's as the rule above says until they are read again.
function Game.tablesMultiplier()
    local m = getSandboxOptions():getCurrentLootMultiplier()
    return tonumber(Game.lootScaleOf(m)) or m
end

-- What the game's diminishing loot is now, with no square and under a Region zone with no name,
-- for Search.lootAt: Loot.rule = { pct, nameless, rural } (Loot.namelessPercent). Read on load and
-- with every check of the index; the percentage moves as whole days pass.
-- A build without the method leaves the percentage not known (pct nil): not the same everywhere.
function Game.readLootRule()
    local options = getSandboxOptions()
    local read = options.getCurrentDiminishedLootPercentage
    local pct = read and read(options) or nil
    local max, untilDays, rural = sandbox("MaximumDiminishedLoot", nil), sandbox("DaysUntilMaximumDiminishedLoot", nil), sandbox("RuralLooted", nil)
    Loot.rule = { pct = pct, nameless = Loot.namelessPercent(max, untilDays, pct, rural), rural = rural }
    return Loot.rule
end

-- What each partition of the index is built from (Index.PARTS says which reads which). The loot
-- options are a few dozen reads; the rest (the version, the active mods and the map) cannot change
-- without a restart as far as is known, so they are read on load and now and then, not every check.
-- (Game.manifest is defined further down; this runs long after the file is loaded.)
function Game.fingerprints(full)
    local f = { loot = Game.lootFingerprint(), lootScale = Game.lootScale(), lootRule = Game.lootRuleFingerprint() }
    if full then
        local m = Game.manifest()
        f.game, f.mods, f.map = m.game, m.mods .. "|" .. m.layout, tostring(getWorld():getMap())
    end
    return f
end

-- Set up one step at a time: even finding what there is to read takes a moment.
local function lazily(make)
    local step = nil
    return function()
        if not step then step = make() return false end
        return step()
    end
end

-- How each partition is built, for Index.rebuild: queue its jobs, and say when the last is done
-- (or failed). A job builds aside and puts its result in place in its last step.
local function registerPartitions()
    local S = Index.starters
    S.items = function(done, failed)
        Work.add("items", lazily(function() return Items.builder(getScriptManager():getAllItems()) end), done, failed)
    end
    -- After the items: a recipe lists the items it makes and needs by name.
    S.recipes = function(done, failed)
        Work.add("recipes", lazily(function() return Recipes.builder(getScriptManager():getAllCraftRecipes(), getScriptManager():getAllBuildableRecipes()) end), done, failed)
    end
    -- The vehicle models (the game's vehicle scripts), a few scripts a step.
    S.models = function(done, failed)
        Work.add("models", lazily(function() return Models.builder(getScriptManager():getAllVehicleScripts()) end), done, failed)
    end
    -- Fluids, traits, professions and skills: the lists the game's own screens read (Defs says which), a few a step. A
    -- registry that cannot be read is a kind not read, said in a search, and does not fail the partition.
    S.definitions = function(done, failed)
        Work.add("definitions", lazily(function()
            local function read(what, fn)
                local ok, got = pcall(fn)
                if not ok or not got then log:warn("defs", { what = "could not get the list", kind = what, why = ok and "none given" or tostring(got) }) return nil end
                return got
            end
            return Defs.builder({
                fluid = read("fluid", function() return Fluid.getAllFluids() end),
                trait = read("trait", function() return CharacterTraitDefinition.getTraits() end),
                profession = read("profession", function() return CharacterProfessionDefinition.getProfessions() end),
                skill = read("skill", function() return PerkFactory.PerkList end) })
        end), done, failed)
    end
    S.buildings = function(done, failed)
        Work.add("buildings", lazily(function() return World.builder(getWorld():getMetaGrid():getBuildings()) end), function()
            -- New buildings have no basements linked: until the linking is done (or if it fails) a
            -- building's totals are not complete (Memory.underKnown).
            Memory.underKnown, Memory.under = false, {}
            Memory.version = Memory.version + 1
            done()
        end, failed)
    end
    -- Which building each basement lies under, so a building's totals can say a basement was not counted.
    S.basements = function(done, failed)
        Memory.underKnown = false
        Work.add("basements", lazily(function() return World.linker(function(x, y) return getWorld():getMetaGrid():getBuildingAt(x, y, 0) end) end), function()
            Memory.under = World.under
            Memory.underKnown = true
            Memory.version = Memory.version + 1
            local linked = 0
            for _, list in pairs(World.under) do linked = linked + #list end
            log:event("basements", { found = World.basements, linked = linked })
            done()
        end, failed)
    end
    S.loot = function(done, failed)
        -- The game's modifiers are asked again for each build: they follow the options.
        local modifiers = {}
        Work.add("loot", lazily(function()
            return Loot.builder({ suburbs = SuburbsDistributions, procedural = ProceduralDistributions and ProceduralDistributions.list, vehicles = VehicleDistributions,
                modifier = function(item)
                    local m = modifiers[item]
                    if not m then m = ItemPickerJava.getLootModifier(item) modifiers[item] = m end
                    return m
                end,
                -- The multiplier the fingerprint holds (Game.lootScaleOf says how far off it can be).
                multiplier = Game.tablesMultiplier(), rollsMultiplier = sandbox("RollsMultiplier", 1) })
        end), done, failed)
    end
    -- RuralLooted changed: no table reads it, so nothing is built; the rule is read again and what
    -- reads it was stopped by Index.rebuild and asks again when this is done. One step, so the
    -- index is not ready for a frame at least, as for any other partition (the search field
    -- notices that, or the changed epoch, and searches again).
    S.lootRule = function(done, failed)
        Work.add("lootRule", function() Game.readLootRule() return true end, done, failed)
    end
    -- The zones of type Region, for where the game's diminishing loot differs (World.lootZoneOf).
    S.regions = function(done, failed)
        Work.add("regions", lazily(function() return World.regionsBuilder(getWorld():getMetaGrid():getZones()) end), function()
            local R = World.regions
            -- partial: the game's list kept changing while it was read (World.REGION_RESTARTS).
            log:event("regions", { known = R ~= nil, zones = R and R.n or 0, nameless = R and #R.nameless or 0, partial = R and R.partial or nil, restarts = R and R.restarts or nil })
            done()
        end, failed)
    end
    S.roads = function(done, failed)
        local raw = {}
        local step, stop = streetReader(raw)
        Work.add("streets", step, nil, failed, stop)
        Work.add("roads", lazily(function() return Roads.builder(raw) end), function()
            raw = nil
            done()
        end, failed)
    end
end

-- For tests: the starters as the game has them.
Game.registerPartitions = registerPartitions

-- What the index being ready means for the rest of the mod. A search, the selection, a route and
-- a menu being filled are cancelled by Index.rebuild before the data under them is replaced; the
-- ones that can ask again do so when it is ready.
Index.stale[#Index.stale + 1] = function(names, epoch, interrupted)
    Game.ready = false
    -- What the player asked for and was stopped is said, not dropped: a before and after being
    -- worked out, and picking all that match. A route being worked out is asked again when ready.
    for _, key in ipairs(interrupted or {}) do
        if key == "route" then Game.routeInterrupted = true
        elseif key == "routePreview" then Game.tell("previewStopped")
        elseif key == "pickAll" then Game.tell("pickAllStopped") end
    end
    if Game.onIndexStale then Game.onIndexStale(names) end
end
-- A partition that failed is said in searches (Index.failedNames) and tried again by itself
-- (Game.checkIndex); without roads searches wait and say so (Game.ready false), and routes go on
-- with the roads read before, kept whole (on a first load there are none: each leg says the
-- roads are not ready); otherwise what was built is used.
Index.fresh[#Index.fresh + 1] = function(names, epoch, failed)
    local roadsFailed = false
    for _, n in ipairs(failed or {}) do if n == "roads" then roadsFailed = true end end
    Game.ready = not roadsFailed
    if failed and #failed > 0 then log:warn("index", { what = "ready without", failed = failed, ready = Game.ready }) end
    local roads = false
    for _, n in ipairs(names) do if n == "roads" or n == "buildings" then roads = true end end
    log:event("index", { what = "ready", rebuilt = names, items = #Items.groups, recipes = #Recipes.list, models = #Models.list, fluids = #Defs.list.fluid, traits = #Defs.list.trait, professions = #Defs.list.profession, skills = #Defs.list.skill, buildings = World.count, streets = #Roads.streets, junctions = #Roads.nodes,
        roadParts = #(Roads.parts or {}), lootLists = #Loot.order, lootItems = Tables.count(Loot.byItem) })
    -- A route being worked out that the rebuild cancelled is asked again as it was asked (only
    -- the way in, say); one the rebuild left running (the loot is not read by it) goes on. Not on
    -- roads that failed to read.
    local interrupted = Game.routeInterrupted
    Game.routeInterrupted = nil
    if not roadsFailed and (roads or interrupted) and Route.exists() then
        Route.calculate("index ready", interrupted and Route.runningScope or nil)
    end
    if Game.onIndexFresh then Game.onIndexFresh(names) end
end

function Game.buildIndex()
    Game.ready = false
    -- The metagrid zones at a point, for the map's regions (World.regionAt).
    World.zonesAt = function(x, y) return getWorld():getMetaGrid():getZonesAt(math.floor(x), math.floor(y), 0) end
    Game.readLootRule()
    registerPartitions()
    Index.clock = getTimestampMs
    Memory.underKnown = false
    Index.seen = {}
    Index.remember(Game.fingerprints(true))
    Index.rebuild(Index.names(), "load")
end

-- The fingerprints against those the index was built under; what a changed one affects is built
-- again, in steps, and the player is told. `full` also reads the version, mods and map.
function Game.checkIndex(why, full)
    Game.readLootRule()
    local changed, names = Index.check(Game.fingerprints(full), why)
    if #changed > 0 then
        log:warn("index", { what = "fingerprint changed", changed = changed, partitions = names, why = why })
        -- Only the multiplier moved: the days passed, nothing was changed.
        if #changed == 1 and changed[1] == "lootScale" then Game.tell("lootThinning") else Game.tell("indexRebuilding") end
    elseif getTimestampMs and Index.retryDue(getTimestampMs()) then
        log:warn("index", { what = "trying again", partitions = Index.failedNames(), retries = Index.retries })
    end
    return changed
end

-- What identifies how this world was generated, as far as this client can read it: the maps and,
-- in single player, the saved generation seed and the bounds of the generated area
-- (WorldGenParams is not loaded on a multiplayer client). Compared with the last session's by
-- Revisit.noteWorld, which keeps evidence from one generation apart from another's.
function Game.worldProfile()
    local profile = { maps = tostring(getWorld():getMap()) }
    local params = (not isClient() and WorldGenParams) and WorldGenParams.INSTANCE or nil
    if params then
        local seed = params:getSeedString()
        if seed ~= nil then profile.seed = tostring(seed) end
        profile.cells = tostring(math.floor(params:getMinXCell())) .. "," .. tostring(math.floor(params:getMinYCell())) .. "," .. tostring(math.floor(params:getMaxXCell())) .. "," .. tostring(math.floor(params:getMaxYCell()))
    end
    return profile
end

function Game.checkWorld(why)
    local profile = Game.worldProfile()
    local result, changed = Revisit.noteWorld(profile)
    if result == "changed" then
        local now = getGameTime():getWorldAgeHours()
        -- Nothing is deleted: the evidence of the earlier generation stays, apart, and so do the
        -- player's places and routes. Containers seen before are compared with from their next look.
        Journal.gap({ why = "world", since = math.min(Store.lastAge or now, now), at = now }, now, Options.get("journal"))
        log:warn("world", { what = "generated differently", changed = changed, why = why, epoch = Revisit.worldEpoch, profile = profile })
        Game.tell("worldChanged", table.concat(changed, ", "))
    else
        log:detail("world", { what = result, why = why, profile = profile, epoch = Revisit.worldEpoch })
    end
    return result
end

-- The loot rules as the game says they are now, against those last seen. Checked on load and a few
-- times a minute (an admin can change sandbox options while the game runs; there is no event for
-- it): each check is a handful of option reads. A change starts a new generation of revisit evidence
-- and is said.
function Game.checkRules(why)
    local rules = Restock.rules()
    local result, changed = Revisit.noteRules(rules)
    if result == "changed" then
        log:warn("rules", { what = "loot rules changed", changed = changed, why = why, generation = Revisit.generation(rules), interval = rules.interval, maxItems = rules.maxItems,
            seenHours = rules.seenHours, construction = rules.construction, safehouse = rules.safehouse })
        Game.tell("rulesChanged")
    end
    return result
end

-- Zombie population baked into the map (0..1), not live zombies. The map stores a
-- byte per chunk; IsoMetaChunk turns it into 0.06 + 11.94 * (byte * 0.5 * population
-- factor / 255). Undone here, real bytes are 0 in the wild and 1 to 10 in towns, and
-- noisy from chunk to chunk, so a few chunks around the point are averaged. nil where
-- none of them can be read: unknown is not the same as empty.
local POPULATION = { 4, 3, 2, 1, 0.35 }
local AROUND = { 0, 0, 24, 0, -24, 0, 0, 24, 0, -24 }
function Game.risk(x, y)
    local factor = POPULATION[sandbox("Zombies", 4)]
    if not factor then return 0 end
    local world, sum, read = getWorld(), 0, 0
    for i = 1, #AROUND, 2 do
        local chunk = world:getMetaChunk(math.floor((x + AROUND[i]) / 8), math.floor((y + AROUND[i + 1]) / 8))
        if chunk then
            sum = sum + (chunk:getZombieIntensity(false) - 0.06) / 11.94 * 255 / (0.5 * factor)
            read = read + 1
        end
    end
    if read == 0 then return nil end
    return Num.clamp(sum / read / 4, 0, 1)
end

-- The zombies the player can see right now, as the engine works out what the player sees
-- (IsoPlayer.updateLOS fills getSpottedList every frame, from the squares the player could
-- see and can see): only what is in sight, never a look at zombies that are loaded but not
-- seen, and nothing is asked of the server. A zombie playing dead, a dead one, and one on
-- another floor than the road are not sightings. Called every quarter second.
function Game.sight(player)
    if not Options.get("sightings") or isGamePaused() then return end
    local list = player:getSpottedList()
    local n = list and list:size() or 0
    if n == 0 then return end
    local points = {}
    for i = 0, n - 1 do
        local o = list:get(i)
        if o ~= player and instanceof(o, "IsoZombie") and not o:isDead() and not o:isFakeDead() and math.floor(o:getZ()) == 0 then
            points[#points + 1], points[#points + 2] = o:getX(), o:getY()
        end
    end
    if #points == 0 then return end
    local before = Sightings.count
    local gained = Sightings.see(points, getGameTime():getWorldAgeHours())
    if gained > 0 then log:detail("sighting", { zombies = #points / 2, areas = Sightings.count, new = Sightings.count - before, x = math.floor(player:getX()), y = math.floor(player:getY()) }) end
end

-- The ways into buildings near the player (Access), looked at again when the player has moved
-- AGAIN_TILES since the last look began, or AGAIN_MS have passed (a door opened, a window
-- broken: no event gives these cheaply, IsoDoor.ToggleDoorActual fires only OnContainerUpdate
-- with nothing to say which). One look at a time, in steps (Watch.waysJob).
Game.AGAIN_TILES, Game.AGAIN_MS = 6, 10000
local lastLook = nil
function Game.lookAtWays(player, now)
    if not Options.get("remember") or not World.ready or Work.busy("access") or player:isDead() then return end
    local x, y = player:getX(), player:getY()
    if lastLook and Geom.dist(x, y, lastLook.x, lastLook.y) < Game.AGAIN_TILES and now - lastLook.at < Game.AGAIN_MS then return end
    lastLook = { x = x, y = y, at = now }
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
-- second; nothing in single player.
function Game.others(player)
    if not isClient() or isGamePaused() or not Options.get("remember") then return end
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
            and sq and sq:isCanSee(player:getPlayerNum()) and player:checkCanSeeClient(p) then
            local building = sq and sq:getBuilding()
            local b = building and World.fromDef(building:getDef()) or nil
            started = started + Others.saw(p:getX(), p:getY(), b and b.id or nil, now)
            seen = seen + 1
        end
    end
    if started > 0 then log:detail("others", { what = "another player seen", players = seen, started = started, places = Others.size(), x = math.floor(player:getX()), y = math.floor(player:getY()) }) end
end

-- 2.3.x's two marker files, "unsaved" (spans whose journal entries could not be written) and "otherslost" (spans
-- whose sightings of other players could not), which the save rounds (Rounds) replace. 2.3.x knows nothing of the
-- ledger, so it would take a journal or sightings file that is older than the container memory as whole and write
-- entries and "none seen" counts over the span. So, in both directions:
--   * what 2.3.x wrote is read at each load and kept as it was: spans of the sightings become gaps in them (written
--     with the next save), spans of the journal are shown as transient gaps, never entries of it (they would take
--     its places and push real entries out each session, and 2.3.0 would not know the kind). Reading again changes
--     nothing: a span already said is not added twice. The rows are written back as they were, never emptied;
--   * a round that writes the memory over a file that is older than it writes that span in the file 2.3.x reads,
--     in its words, before the memory (Game's mirrorsFor), and takes the span out again when the file is whole.
--     Its rows carry `by = "rounds"`: this version does not read them as 2.3.x's while it has its ledger (it says the
--     same), and a 2.3.x session that rewrites the file makes them its own. Without the ledger they are what is
--     left of it: a span that was handed to 2.3.x (Game.KEPT's "rounds").
--     A span written is never shorter than the one already there, whatever the clock says.
local function legacyFile(accept, migrate, span, bounds)
    local file = { foreign = {}, ours = false, dirty = false, accept = accept }
    function file.load(rows)
        file.foreign, file.ours, file.oursSince, file.oursAt = {}, false, nil, nil
        for _, row in ipairs(rows or {}) do
            if row.by == "rounds" then
                local since, at = bounds(row)
                file.ours = true
                if not file.oursSince or since < file.oursSince then file.oursSince = since end
                if not file.oursAt or at > file.oursAt then file.oursAt = at end
            else
                file.foreign[#file.foreign + 1] = row
            end
        end
        migrate(file.foreign)
    end
    function file.rows() return {} end
    function file.reset() file.foreign, file.ours, file.oursSince, file.oursAt = {}, false, nil, nil end
    -- What the file holds: 2.3.x's rows as they were, and the span of a round (since .. at, taken in with the one
    -- there) when there is one.
    function file.mirror(since, at)
        local rows = {}
        for _, row in ipairs(file.foreign) do rows[#rows + 1] = row end
        if since then
            file.pendingSince, file.pendingAt = math.min(since, file.oursSince or since), math.max(at, file.oursAt or at)
            rows[#rows + 1] = span(file.pendingSince, file.pendingAt)
        end
        return rows
    end
    -- What mirror made is on disk (`ours`), or the span was taken out.
    function file.wrote(ours)
        file.ours = ours
        if ours then file.oursSince, file.oursAt = file.pendingSince, file.pendingAt else file.oursSince, file.oursAt = nil, nil end
    end
    return file
end
local legacyUnsaved = legacyFile(function(row)
    if row.t == "gap" and Num.finite(row.since) and Num.finite(row.at) and row.since <= row.at then return row end
    return nil
end, function(rows)
    -- Showing these gaps changes nothing to write in the journal.
    local wasDirty = Journal.dirty
    local now = getGameTime and getGameTime():getWorldAgeHours() or 0
    local days = Options.get("journal")
    for _, row in ipairs(rows) do
        -- Kept as long as the journal keeps entries (its retention, in days).
        if not (days and row.at < now - days * 24) then
            Journal.gap({ why = "unsaved", since = row.since, at = row.at, transient = true }, now, days)
        end
    end
    Journal.dirty = wasDirty
end, function(since, at) return { t = "gap", since = since, at = at, by = "rounds" } end,
    function(row) return row.since, row.at end)
local legacyLost = legacyFile(function(row)
    if row.t == "gaps" then return Others.accept(row) end
    return nil
end, function(rows)
    -- In single player nothing is said of other players, and the sightings file is not written there.
    if not isClient() then return end
    for _, row in ipairs(rows) do
        for i = 1, #row.s, 2 do Others.loseSince(row.s[i], row.s[i + 1]) end
    end
end, function(since, at) return { t = "gaps", s = { since, at }, by = "rounds" } end,
    function(row) return row.s[1], row.s[#row.s] end)

-- What was kept for this world, as a job. Nothing is recorded or saved until it is all
-- back: half a history must not be written over a whole one.
-- Data kept with the world by modules of their own, each read and written the same way:
-- the file name and the module, which has accept(row), load(rows), rows(), dirty and
-- reset(). `after` runs once its rows are in. Add a module here and it is loaded in
-- steps, saved when dirty and cleared when the player starts over.
-- The newest hour the journal's rows say something about, as they were read (before the gap of a session is added
-- to them): what the journal proves of itself if its ledger is lost.
local journalProof = nil
Game.KEPT = {
    { name = "journal", module = require "SecondNature/Map/Journal",
        after = function(m)
            local now = getGameTime():getWorldAgeHours()
            journalProof = nil
            for _, e in ipairs(m.entries) do if not e.transient and (not journalProof or e.at > journalProof) then journalProof = e.at end end
            m.prune(now, Options.get("journal"))
            -- Time this client was not in the world, or the game ended without a save, is a gap.
            local gap = m.session(Store.lastAge, now, isClient())
            if gap then log:event("journal", { what = "gap since last session", why = gap.why, since = gap.since, now = now }) end
        end },
    { name = "revisit", module = require "SecondNature/Map/Revisit" },
    { name = "mechanics", module = Revisit.Mechanics },
    { name = "travel", module = require "SecondNature/Map/Travel" },
    -- The statistics of the estimate that counts road speed: a file an older version does not know (Travel.Road).
    { name = "roadtravel", module = require("SecondNature/Map/Travel").Road },
    -- Fuel per tile on each class of road (Travel.RoadFuel): a file an older version does not know either.
    { name = "roadfuel", module = require("SecondNature/Map/Travel").RoadFuel },
    { name = "drafts", module = Route.Drafts },
    { name = "sightings", module = Sightings,
        after = function(m) m.prune(getGameTime():getWorldAgeHours(), Options.get("sightingLife")) end },
    { name = "access", module = require "SecondNature/Map/Access" },
    -- What the player asked to be told about when they see it (the watch list).
    { name = "watched", module = Watched },
    -- Where other players were seen; a file only a multiplayer world has.
    { name = "others", module = Others },
    -- 2.3.x's marker files (see legacyFile), before the ledger, whose loss they help to bound.
    { name = "unsaved", module = legacyUnsaved },
    { name = "otherslost", module = legacyLost },
    -- After the journal and the sightings: what their stamps say they lack (Rounds) becomes a gap in each.
    -- Written with them and in the order the save rounds say, not by the loop that writes the rest.
    { name = "rounds", module = Rounds,
        after = function(m, out)
            local now = getGameTime():getWorldAgeHours()
            local mp = isClient()
            local damaged = out and out.damaged
            local readFromDisk = m.known and not damaged
            -- A ledger with a line that cannot be read is taken as lost (what is left of it is not trusted), so one that
            -- could not be set aside, and so cannot be written, is read as lost at the next load too.
            if damaged or not m.known then
                if damaged or Store.ledgerSeen ~= nil or legacyUnsaved.ours or legacyLost.ours then
                    -- There was a ledger (world.txt says so, or a span it handed to 2.3.x is in a marker) and it cannot be
                    -- read, or it is gone: nothing says what the files hold. Each is
                    -- older than the memory from the newest hour its own rows prove, or from the start of a span a round
                    -- handed to 2.3.x if that is earlier, to the end of the latest such span.
                    local journal = journalProof
                    if legacyUnsaved.oursSince and (not journal or legacyUnsaved.oursSince < journal) then journal = legacyUnsaved.oursSince end
                    local others = Others.newest()
                    if legacyLost.oursSince and (not others or legacyLost.oursSince < others) then others = legacyLost.oursSince end
                    -- The sightings are for a multiplayer world only (single player writes nothing format 3 does not know).
                    m.lost({ journal = journal or 0, revisit = 0, others = mp and (others or 0) or nil }, math.max(legacyUnsaved.oursAt or 0, legacyLost.oursAt or 0))
                    log:error("save", { what = "the ledger of save rounds is lost; the files are taken as older than the memory", journal = journal, others = others })
                else
                    -- A world of 2.3.x, which has none.
                    m.assume(now)
                end
            end
            -- A clock found earlier than a file's stamp (a rollback): what is observed from now is on an earlier timeline
            -- than the one the stamp is on, so the file is whole only up to now. The ledger carries it from the next round.
            m.rollback(now)
            -- A ledger that reads in a world that does not say it has one: an older version ran since it was written
            -- (and rewrote world.txt without the field). It wrote its own files in its own way, and the span the last
            -- round handed it is all that is in doubt: it ends where the memory did, not now.
            local older = readFromDisk and Store.ledgerSeen == nil
            local stale = m.stale()
            for _, file in ipairs(stale) do
                -- From the hour its rows were taken to the later of now and the hour the memory was written up to
                -- (the clock may have gone back): what happened after the last write until the game ended is in no
                -- file either.
                local to = math.max(file.since, file.to or 0)
                if not older then to = math.max(to, now) end
                if file.name == "journal" then
                    -- The same rule as for a memory cut short: from where the file was whole (never after now) to where the memory
                    -- was written up to, one gap of that file's round wherever it is in the journal.
                    Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = string.format("file:journal:%d@%.4f", file.r, file.to or 0), since = math.min(file.since, now), at = to }, now, Options.get("journal"))
                elseif file.name == "others" and mp then
                    Others.loseSince(file.since, math.max(to, file.since + 1e-3))
                end
                -- Revisit counts that were not written are pairs not counted: less evidence, never a wrong one.
                log:warn("save", { what = "file older than the container memory; the span is a gap", file = file.name, since = file.since, to = to, older = older or nil })
            end
            -- Stamped again by the next round, once what it holds is written.
            if #stale > 0 then m.dirty = true end
            -- A memory cut short: the ledger says a round of the container memory was begun and not finished, so some of
            -- its cells hold that round and the rest the one before (a crash in the middle of its write: how many is not
            -- known). The journal and the revisit counts of that round were made from the cells as they were when its rows
            -- were taken, so a cell of the older round holds a baseline the entries were already made from: the next look
            -- finds the same change again from it, and the journal's and the revisit's own knowledge of a baseline
            -- (Journal.add, Revisit.observe) enters and counts it once. What cannot be told is which of the span's changes
            -- a look compares with which baseline, so the span is a gap, never "no change": from the hour the memory was
            -- last written whole to the hour the cut round took its rows at. Settled from here: the cells are the memory,
            -- and the next ledger says it whole (after the file that holds the gap).
            local partial = m.partial()
            if partial then
                -- From the hour the memory was last whole, never after now (a clock found earlier than the ledger's hours: a
                -- rollback), to the hour the cut round took its rows at, so that a change found later overlaps it as before the rollback.
                -- It is one gap of the interrupted round wherever it is in the journal, widened to this span if it is there already.
                local since = math.min(partial.since, now)
                local to = math.max(since, partial.to or 0)
                Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = string.format("cut:%d@%.4f", partial.round, partial.to or 0), since = since, at = to }, now, Options.get("journal"))
                log:warn("save", { what = "the container memory was cut short in its write; the span is a gap", since = since, to = to, round = partial.round, whole = partial.from })
                -- Said whole by the ledger of the round that writes the journal holding the gap, not before.
                m.recover()
            end
        end },
}
Route.Drafts.valid = function(row) return Places.aRoute(row) ~= nil end

-- Every kept file, a row a step: the file's rows to its module, then its `after`. Also what the tests read
-- a world back with.
local function keptJob()
    local f, fileStep, fileOut = 1, nil, nil
    return function()
        local file = Game.KEPT[f]
        if not file then return true end
        if not fileStep then fileStep, fileOut = Store.loadJob(file.name, file.module.accept) end
        if fileStep() then
            file.module.load(fileOut.rows or {})
            if file.after then file.after(file.module, fileOut) end
            f, fileStep = f + 1, nil
        end
        return false
    end
end
Game.keptJob = keptJob

local function loader()
    local stage, step = 1, nil
    return function()
        if stage == 1 then
            Store.open(getGameTime():getWorldAgeHours())
            Options.loadWorld(tostring(getWorld():getWorld()))
            if not Options.profilesLoaded then Options.loadProfiles() end
            stage = 1.2
        elseif stage == 1.2 then
            Game.checkManifest()
            stage = 1.5
        elseif stage == 1.5 then
            -- Saved places, a line a step.
            step = step or Places.loadJob()
            if step() then stage, step = 1.7, nil end
        elseif stage == 1.7 then
            -- The journal, revisits and travel statistics, each read a line a step, one after the
            -- other: read all at once they held up a frame on load.
            step = step or keptJob()
            if step() then stage, step = 2, Memory.loadJob() end
        elseif stage == 2 then
            if step() then stage, step = 3, Game.packsJob() end
        elseif stage == 3 then
            if step() then stage = 4 end
        else
            local prefs = (Store.load("prefs") or {})[1] or {}
            -- `drive` is the plain pace an older version reads and writes as its own (tiles a second), kept as saved and
            -- learned as before. The pace the estimate divides by counts road speed and is `driveRoad`, a key an older
            -- version ignores; without it (the first time) it starts as the plain pace, a prior, with no samples.
            if prefs.drive then Route.pace.plain = prefs.drive end
            Route.pace.drive = type(prefs.driveRoad) == "number" and prefs.driveRoad or prefs.drive or Route.pace.drive
            Route.pace.prior = type(prefs.driveRoadPrior) == "number" and Num.clamp(prefs.driveRoadPrior, 0, 1) or 1
            if prefs.driveRoad == nil and prefs.drive then log:event("pace", { what = "road pace seeded from the plain pace", pace = prefs.drive, why = "a prior until it has learned from driving; trips expected with it are not counted in the statistics" }) end
            -- A trip waiting in the road estimate's file when the road pace was not saved with it: an older version ran in
            -- between and may have driven some of the trip, which this version never saw. It is not known to be whole, so it
            -- ends without becoming a sample.
            if prefs.driveRoad == nil then
                local trip = require("SecondNature/Map/Travel").Road.olderRan()
                if trip then log:event("travel", { what = "a trip waiting is not counted", trip = trip, why = "an older version ran since it was saved, so it is not known to be whole" }) end
            end
            if prefs.walk then Route.pace.walk = prefs.walk end
            Vehicles.fuel = prefs.fuel or {}
            Route.objective, Route.avoidHighways = prefs.objective or "fast", prefs.avoidHighways or false
            -- The turn rules a new plan starts with (Route.setTurns): none when never chosen; rules that cannot be read are
            -- not used, and said (the next save writes the rules in force, none).
            local turns, bad = Roads.checkTurns(prefs.turns)
            if not turns then log:event("prefs", { what = "turn rules not read", why = bad, turns = prefs.turns, using = "none" }) end
            Route.turns = turns or Roads.checkTurns(nil)
            Options.hud = prefs.hud
            Route.plan, Route.dirty = nil, false
            Route.resetUndo()
            -- Recent plans are a file of their own (Game.KEPT); a save from before that has
            -- them in prefs, each checked like a saved route.
            if #Route.drafts == 0 and type(prefs.drafts) == "table" then
                local dropped = 0
                for _, d in ipairs(prefs.drafts) do
                    if type(d) == "table" and Places.aRoute(d) and #Route.drafts < Route.DRAFTS then Route.drafts[#Route.drafts + 1] = d
                    else dropped = dropped + 1 end
                end
                Route.Drafts.dirty = #Route.drafts > 0
                -- Still written into prefs until their own file has been written once, so
                -- a crash before that loses nothing.
                Route.Drafts.fromPrefs = Route.Drafts.dirty or nil
                log:event("drafts", { what = "moved from prefs", kept = #Route.drafts, dropped = dropped })
            end
            if type(prefs.plan) == "table" and Places.aRoute(prefs.plan) and #prefs.plan.stops > 0 then
                Route.plan = prefs.plan
                Route.plan.vias, Route.plan.avoid = Route.plan.vias or {}, Route.plan.avoid or {}
                -- A plan saved before trips had marks gets one, so its progress and times hold.
                Route.plan.trip = Route.plan.trip or Route.newTrip()
                log:event("route", { what = "restored", route = Route.summary() })
            end
            Game.checkWorld("load")
            Game.checkRules("load")
            log:event("loaded", { places = #Places.list, routes = #Places.routes, containers = Memory.total, buildings = Tables.count(Memory.buildings), vehicles = Tables.count(Memory.vehicles) })
            return true
        end
        return false
    end
end

-- Something the player needs to know about, above their head.
-- Good news, above the player's head.
function Game.told(key, ...)
    local player = Game.player()
    if player then HaloTextHelper.addGoodText(player, getText("UI_SecondNature_map_" .. key, ...)) end
end

function Game.tell(key, ...)
    local player = Game.player()
    if player then HaloTextHelper.addBadText(player, getText("UI_SecondNature_map_" .. key, ...)) end
end

-- The watch list, said above the player's head when a container they look into holds something on it
-- (Watch.watchedHere): the first few names, the rest counted.
Watch.onWatched = function(hits, record, pn)
    local names, more = Watched.names(hits, Items.name, 3)
    local text = table.concat(names, ", ")
    if more > 0 then text = text .. " " .. getText("UI_SecondNature_map_andMore", tostring(more)) end
    -- Over the head of the player who looked (split screen has up to four), not always the first.
    local player = getSpecificPlayer(pn or 0)
    if player then HaloTextHelper.addGoodText(player, getText("UI_SecondNature_map_watchedHere", text)) end
end

-- The list is the player's own choice and a few rows: written as soon as it changes, not left for the
-- next save of the game. Returns whether it is on disk (a world that is not loaded, or that this
-- version may not write, keeps it in memory until it can be).
function Game.saveWatched()
    if not Watched.dirty then return true end
    if not (Game.loaded and Store.world) then return false end
    if Store.save("watched", Watched.rows()) then
        Watched.dirty = false
        return true
    end
    return false
end

function Game.load(done)
    Game.loaded, Game.loading = false, true
    Work.now("load", loader(), function()
        Game.loaded, Game.loading = true, false
        if Memory.total > Memory.LIMIT then Work.add("tidy", Memory.tidyJob()) end
        if Store.readOnly then Game.tell("readOnly") end
        if Restock.verdict and Restock.verdict.state ~= "verified" then Game.tell("restockUnverified") end
        if Game.ready and Route.exists() then Route.calculate("loaded") end
        log:event("player", { state = Snap.state() })
        if done then done() end
    end, function()
        Game.loading = false
        Game.tell("loadFailed")
    end)
end

local function savePrefs()
    if not (Route.dirty or Route.paceDirty) then return end
    local ok = Store.save("prefs", { { drive = Route.pace.plain, driveRoad = Route.pace.drive, driveRoadPrior = Route.pace.prior, walk = Route.pace.walk, fuel = Vehicles.fuel, objective = Route.objective, avoidHighways = Route.avoidHighways, turns = Route.turns, hud = Options.hud, plan = Route.plan, drafts = Route.Drafts.fromPrefs and Route.drafts or nil } })
    if ok then Route.dirty, Route.paceDirty = false, false end
end

-- Every couple of minutes: spread over frames.
local saving = nil
-- The drafts file being written in the background, so it can be let go of properly
-- (its writer closed) when the game saves everything at once or the world starts over.
local draftsSaving = nil
local function stopDrafts()
    if not draftsSaving then return end
    Work.cancel("draftsSave")
    draftsSaving.stop()
    draftsSaving = nil
    Route.Drafts.dirty = true
end

-- The files made from what the container memory found (Watch.see and Others.saw): the sightings of other
-- players, the journal's entries and the revisit counts (Rounds.FILES). A save round writes them, then the
-- ledger that says which round each is whole in (Rounds), then what 2.3.x needs to see (mirrorsFor, best effort), then the
-- container memory; the full save (Game.save) and the periodic one (saveSoon, in steps) follow the same rule:
--   * the memory is written whatever became of the files before it. A file that could not be written keeps
--     its older stamp, and after a restart the memory is known to be newer than it, by the span from its
--     stamp's hour (Game.KEPT's "rounds"): a gap in the journal, a gap in the sightings (a pair over it is
--     "not known"), revisit pairs not counted. Nothing is held back for good by a file that keeps failing,
--     nor by one this session cannot write at all (read-only, or rows it could not put aside);
--   * the ledger is written after the files, with the stamps of those that were written whole (and of those
--     that had nothing to write), and before the memory, and says that the memory is about to be written in
--     this round, and up to what hour. A crash before it leaves the memory older than the files, which is not a
--     gap but a change found again (below); a crash after it, with a file that failed, leaves that file older
--     than the memory, which is the gap. The ledger can only claim more of the memory than is on disk, never
--     less: what the round writes of the memory is what was waiting when it took the rows (Memory.cutBegin), so
--     a baseline moved later waits for the next round and its ledger;
--   * the memory waits when the ledger could not be written (a crash then would leave it newer than a file with no
--     record of it), unless every file that had something to write was written whole this round: then the old
--     ledger and whole files can only say more is missing than is. A ledger that cannot be written at all holds it
--     back like any other failure of the ledger, and a file that is not whole holds it back with it. The span for
--     2.3.x (mirrorsFor) is not waited for: it serves a downgrade only;
--   * a journal entry or a revisit count is made from a container's old baseline as the new one replaces it,
--     so the memory goes last: a crash between them keeps the entry and the old baseline, the same change is
--     found again, and Journal.add and Revisit.observe know it by container and baseline and enter or count it
--     once. The rows are taken at one moment and the memory written is the memory as it was at that moment
--     (Memory.cutBegin: a row is copied before it changes, and each part is cut when it is written): what was looked at since,
--     in a cell waiting or not, waits for the next round, with its entries. So what is on disk is one cut, the
--     memory never holds a baseline newer than the entries the rows hold, and none older than the one the newest
--     of them was made from.
local derivedSaving = nil
local function stopDerived()
    if not derivedSaving then return end
    Work.cancel("derivedSave")
    derivedSaving.stop()
    derivedSaving = nil
end
Game.DERIVED = Rounds.FILES

local function keptModule(name)
    for _, k in ipairs(Game.KEPT) do if k.name == name then return k.module end end
    return nil
end
-- What the rest of a full save does not write again: the round writes them, in its order.
local OWN = { rounds = true, unsaved = true, otherslost = true }
for _, name in ipairs(Rounds.FILES) do OWN[name] = true end

-- The files of what the player and the drives taught the mod that the container memory has no part in (the travel statistics, fuel by road
-- class, the sightings of the cells watched, the ways in), written by every round right after its own files and before its ledger: a crash then loses a
-- couple of minutes of them, not what was learned since the game last saved, and a crash among them is not one between the ledger that says the memory is begun
-- and the memory (a false gap, and the cut held longer). They are not in the ledger (no entry or count is made from a container's baseline for them, so no crash
-- point leaves one newer or older than the memory in a way that has to be said), and are written the way every file is (Store.saveJob: a copy beside the old one, read back, then the other; none of it where
-- the store is read-only or the file is blocked, which is left dirty and not asked again every round). The drafts have a routine of their own, and the watch list
-- is written by Game.saveWatched as soon as it changes, and by the round calling that same function when it is still dirty (one writer, synchronous: no snapshot that can be older than the list).
local function keptFiles(early)
    local list = {}
    for _, k in ipairs(Game.KEPT) do
        if (k.name == "mechanics") == early and not OWN[k.name] and k.name ~= "drafts" and k.name ~= "watched" and k.module.dirty and not Store.readOnly and not Store.blocked[k.name] then
            local file = { name = k.name, module = k.module }
            if k.module.rowsJob then
                file.rowsStep, file.rowsOut = k.module.rowsJob()
            else
                file.rows = k.module.rows()
            end
            k.module.dirty = false
            list[#list + 1] = file
        end
    end
    return list
end

-- Whether the container memory has anything to write (Kahlua has no next()).
local function frozenDirty(frozen)
    return #frozen.names > 0
end
-- A marker for 2.3.x that could not be written.
local function markerFailed(name)
    log:error("save", { what = "could not write the span for 2.3.x; a downgrade would not see it (this version's ledger does)", file = name })
end
-- world.txt says this history has a ledger before the first one is written, so a ledger that is gone, or one a
-- crash left unread, is told from a world that never had one. If world.txt cannot be written the ledger is written
-- all the same: the next load reads it as one an older version may have outlived, which ends a span where the
-- memory was written up to, and the memory on disk is never newer than that.
local function markLedger(hour)
    if Store.ledgerSeen ~= nil then return end
    Store.ledgerSeen = Store.generation
    if not Store.stamp(hour) then Store.ledgerSeen = nil end
end
-- Whether the memory may go after the round's records were tried: the ledger that says the round is begun is on disk
-- and read back, or nothing can be written (read-only), or the ledger is one this session cannot write because its rows
-- could not be put aside (a ledger like that is read as lost at the next load, which takes each file as older than the
-- memory from its own rows, so waiting would not help). Otherwise no cell is rewritten: with the old ledger saying the
-- memory whole, a crash in the memory's write would read as whole. That costs, for a ledger that never writes (a read-only
-- attribute, a lock by a sync tool, a disk that reads back wrong), every container looked at this session: none is saved,
-- the files made from them still are, and a load finds the containers as they were when it began, the changes found since
-- found again. `holdMemory` says so.
local function mayWriteMemory(recorded) return recorded or Store.readOnly or Store.blocked["rounds"] == true end
-- The memory is held back this round: said at error level with what waits and for how many rounds, and once a session to the
-- player.
local held = { rounds = 0, told = false }
-- For the tests: a new session has not been told yet.
Game.held = held
local function holdMemory(frozen, round, why)
    held.rounds = held.rounds + 1
    log:error("save", { what = "remembered containers are not being saved: the save record (the ledger) cannot be written, so no cell is rewritten", round = round,
        parts = #frozen.names, rounds_held = held.rounds, why = why })
    -- Said to the player when something waits and the hold has lasted two rounds in a row: not for a first failure of a ledger with nothing to save.
    if not held.told and #frozen.names > 0 and held.rounds >= 2 then
        held.told = true
        Game.tell("memoryNotSaved")
    end
end

-- Which files a round stamped, for the log.
local function stampedList(stamped)
    local out = {}
    for _, name in ipairs(Rounds.FILES) do if stamped[name] then out[#out + 1] = name end end
    return table.concat(out, ",")
end

-- What 2.3.x reads, which knows nothing of the ledger: for the files its markers stand for, a file older than the
-- memory the round is writing gets its span written in the marker before the memory is, and one that is whole again
-- gets its span taken out. As { module, name, rows, ours }. This is for a downgrade only: this version's record is
-- the ledger, so a marker that cannot be written does not hold the memory back (that would hold the player's data
-- back for good for a thing that may never happen); it is said, loudly, and tried again with the next round.
local MIRRORS = { { "journal", "unsaved" }, { "others", "otherslost" } }
local function mirrorsFor(row, round, takenAt)
    local out = {}
    for _, pair in ipairs(MIRRORS) do
        local f, marker = row.files[pair[1]], keptModule(pair[2])
        local stale = f ~= nil and f.r < row.memory and (pair[1] ~= "others" or isClient())
        if stale and row.memory == round then
            out[#out + 1] = { module = marker, name = pair[2], rows = marker.mirror(f.at, math.max(takenAt, f.at)), ours = true }
        elseif not stale and marker.ours then
            out[#out + 1] = { module = marker, name = pair[2], rows = marker.mirror(nil), ours = false }
        end
    end
    return out
end

local saveMemory
-- One round's files, ledger and marker spans, in steps, then the memory.
local function saveDerived()
    if Work.busy("derivedSave") then return end
    -- What the round covers, taken at once, at this call: the number, the hour its rows are taken at (a change after it
    -- is in the next round's), the rows (a rowsJob takes what was counted in its first step, run here, and the rest of
    -- what it holds up to then in steps after), and the cut of the memory that waits (Memory.cutBegin): from here a row
    -- is copied before it changes, and the parts are turned into lines and written, one at a time, when the round gets
    -- to the memory, each as it is at this call.
    local round, takenAt = Rounds.next(), getGameTime():getWorldAgeHours()
    local files, stamped = {}, {}
    for _, name in ipairs(Rounds.FILES) do
        local module = keptModule(name)
        if module.dirty then
            local file = { name = name, module = module }
            if module.rowsJob then
                file.rowsStep, file.rowsOut = module.rowsJob()
                if file.rowsStep() then file.rows, file.rowsStep = file.rowsOut.rows, nil end
            else
                file.rows = module.rows()
            end
            files[#files + 1] = file
            module.dirty = false
        else
            -- Nothing to write: as whole as the rows of the others.
            stamped[name] = { r = round, at = takenAt }
        end
    end
    -- Mechanics learned from these revisit counts must carry the same cut and proof.
    local earlyKept = keptFiles(true)
    local frozen = Memory.cutBegin()
    local memory = frozenDirty(frozen)
    -- Nothing of the memory waits to be written: what the cells hold is the memory (a round that was cut short and
    -- whose cells are all on disk by now, or a load that found it so and said it).
    if not memory and Rounds.partial() then Rounds.settle() end
    local needed = #files > 0 or memory or Rounds.dirty
    -- Reading the memory again (Memory.reset, a load) ends the round: what it holds of the old memory is not to be
    -- written, nor the memory it would go on to write.
    local epoch, aborted = Memory.epoch, false
    local phase, i, step, out = "files", 1, nil, nil
    local row, ledgerStep, ledger = nil, nil, nil
    local mirrors, mi, mstep, mout = {}, 1, nil, nil
    local kept, ki, kstep, kout, keptWaits = nil, 1, nil, nil, {}
    local waits = {}
    -- Given up halfway (the full save, the world starting over, a fault): the files not written are kept to write.
    local function release()
        if out then out.stop() end
        if ledger then ledger.stop() end
        if mout then mout.stop() end
        if kout then kout.stop() end
        frozen.stop()
        for j = i, #files do files[j].module.dirty = true end
        if not kept then for _, file in ipairs(earlyKept) do file.module.dirty = true end end
        if kept then for j = ki, #kept do kept[j].module.dirty = true end end
    end
    derivedSaving = { stop = release }
    Work.routine("derivedSave", function()
        if Memory.epoch ~= epoch then
            aborted = true
            return true
        end
        if phase == "files" then
            local file = files[i]
            if not file then
                phase = "kept"
                return false
            end
            if file.rowsStep then
                if file.rowsStep() then file.rows, file.rowsStep = file.rowsOut.rows, nil end
                return false
            end
            if not step then
                step, out = Store.saveJob(file.name, file.rows)
                return false
            end
            if not step() then return false end
            if out.ok then
                stamped[file.name] = { r = round, at = takenAt }
            else
                file.module.dirty = true
                waits[#waits + 1] = file.name
            end
            i, step, out = i + 1, nil, nil
            return false
        elseif phase == "ledger" then
            if not ledgerStep then
                markLedger(takenAt)
                row = Rounds.row(round, stamped, memory, takenAt)
                ledgerStep, ledger = Store.saveJob("rounds", { row })
                return false
            end
            if not ledgerStep() then return false end
            if ledger.ok then
                Rounds.set(row)
                Store.ledgerSeen = Store.generation
                log:detail("save", { what = "round recorded", round = round, at = takenAt, whole = stampedList(stamped), memory = memory })
            end
            -- The span for 2.3.x whenever the memory may go over files that are not whole, a ledger that could not be
            -- written (blocked) included.
            mirrors = mirrorsFor(row, round, takenAt)
            phase = "mirrors"
            return false
        elseif phase == "mirrors" then
            local m = mirrors[mi]
            if not m then
                phase = "done"
                return false
            end
            if not mstep then
                mstep, mout = Store.saveJob(m.name, m.rows)
                return false
            end
            if not mstep() then return false end
            if mout.ok then m.module.wrote(m.ours) else markerFailed(m.name) end
            mstep, mout, mi = nil, nil, mi + 1
            return false
        elseif phase == "kept" then
            if not kept then
                -- The watch list has one writer, Game.saveWatched, called here too so that a write that failed is tried again (it is called
                -- only when the list changes): synchronous, at most 50 rows, and always the list as it is now.
                if Watched.dirty then Game.saveWatched() end
                kept = earlyKept
                for _, file in ipairs(keptFiles(false)) do kept[#kept + 1] = file end
                return false
            end
            local file = kept[ki]
            if not file then
                phase = needed and "ledger" or "done"
                return false
            end
            if file.rowsStep then
                if file.rowsStep() then file.rows, file.rowsStep = file.rowsOut.rows, nil end
                return false
            end
            -- The mechanics carry a proof of the revisit counts: in a round whose revisit.txt was not written they would be
            -- newer than it, so they wait too and the pair stays as it was on disk: the revisits of the round and what was learned
            -- from them are lost together (the container memory is written all the same, so nothing finds them again).
            if file.name == "mechanics" and not kstep then
                local revisitFailed = false
                for _, name in ipairs(waits) do if name == "revisit" then revisitFailed = true end end
                if revisitFailed then
                    file.module.dirty = true
                    keptWaits[#keptWaits + 1] = file.name
                    ki = ki + 1
                    return false
                end
            end
            if not kstep then
                kstep, kout = Store.saveJob(file.name, file.rows)
                return false
            end
            if not kstep() then return false end
            if kout.ok then
                log:detail("save", { what = "kept file written", file = file.name, rows = #file.rows, round = round })
            else
                file.module.dirty = true
                keptWaits[#keptWaits + 1] = file.name
            end
            kstep, kout, ki = nil, nil, ki + 1
            return false
        end
        return true
    end, function()
        derivedSaving = nil
        if aborted then
            if out then out.stop() end
            if ledger then ledger.stop() end
            if mout then mout.stop() end
            if kout then kout.stop() end
            frozen.stop()
            log:warn("save", { what = "the memory was read again during a save round; the round is over", round = round })
            return
        end
        local whole = #waits == 0
        if whole == false then
            log:warn("save", { what = "not written; they are older than the container memory until they are", files = waits, round = round })
        end
        if #keptWaits > 0 then
            log:warn("save", { what = "not written; they are written again with the next round", files = keptWaits, round = round })
        end
        local recorded = not ledger or ledger.ok
        if not mayWriteMemory(recorded) then
            holdMemory(frozen, round, "round")
            frozen.stop()
            return
        end
        held.rounds = 0
        saveMemory(frozen, memory and round or nil)
    end, function()
        derivedSaving = nil
        release()
    end)
end
-- `round` is the round whose ledger said the memory was about to be written (nil: none did); once the memory is on disk
-- to its last cell a second ledger says so (Rounds.finished), in the same job, a row a step.
saveMemory = function(frozen, round)
    if Work.busy("save") then return end
    local memoryStep, result = Memory.saveJob(frozen)
    saving = result
    local doneStep, doneOut, doneRow = nil, nil, nil
    local function step()
        if not doneStep then
            if not memoryStep() then return false end
            if not (round and result.whole and Rounds.memory == round) then return true end
            doneRow = Rounds.finished()
            doneStep, doneOut = Store.saveJob("rounds", { doneRow })
            return false
        end
        if not doneStep() then return false end
        if doneOut.ok then
            Rounds.set(doneRow)
            Store.ledgerSeen = Store.generation
            log:detail("save", { what = "memory recorded whole", round = round, at = doneRow.memoryAt })
        else
            -- The memory is whole in this session; the next ledger written says so.
            Rounds.settle()
            log:warn("save", { what = "the ledger could not say the memory whole; it will with the next round", round = round })
        end
        return true
    end
    local abandoned = result.abandon
    result.abandon = function()
        abandoned()
        if doneOut then doneOut.stop() end
    end
    Work.routine("save", step, function()
        saving = nil
        savePrefs()
        -- The world's age, so a crash after this loses at most a couple of minutes of what the
        -- journal takes to have been seen (not the whole session since it began).
        Store.stamp(getGameTime():getWorldAgeHours())
        -- Recent plans, in steps, when they changed: a crash loses at most a couple of minutes.
        if Route.Drafts.dirty and not Work.busy("draftsSave") then
            local dstep, dout = Store.saveJob("drafts", Route.Drafts.rows())
            Route.Drafts.dirty, draftsSaving = false, dout
            Work.routine("draftsSave", dstep, function()
                draftsSaving = nil
                if not dout.ok then Route.Drafts.dirty = true return end
                if Route.Drafts.fromPrefs then Route.Drafts.fromPrefs = nil end
            end, function()
                draftsSaving = nil
                dout.stop()
                Route.Drafts.dirty = true
            end)
        end
        log:detail("save", { why = "periodic", cells = result.written })
    end, function()
        saving = nil
        result.abandon()
    end)
    if (Memory.total > Memory.LIMIT + 200 or Tables.count(Memory.vehicles) > Memory.OTHERS + 50) and not Work.busy("tidy") then Work.add("tidy", Memory.tidyJob()) end
end

local function saveSoon()
    if not Store.world or not Game.loaded or Work.busy("save") or Work.busy("derivedSave") then return end
    saveDerived()
end

-- For the tests: the periodic save, as the tick calls it.
Game.saveSoon = function() return saveSoon() end

local function stopSaving()
    if not saving then return end
    Work.cancel("save")
    saving.abandon()
    saving = nil
end

-- When the game saves or closes: everything, now, by the rule above.
function Game.save(why)
    if not Store.world or not Game.loaded then return end
    local began = getTimestampMs()
    stopSaving()
    stopDrafts()
    stopDerived()
    local round, takenAt = Rounds.next(), getGameTime():getWorldAgeHours()
    local stamped, wrote, whole = {}, false, true
    for _, name in ipairs(Rounds.FILES) do
        local module = keptModule(name)
        if module.dirty then
            wrote = true
            if Store.save(name, module.rows()) then
                module.dirty = false
                stamped[name] = { r = round, at = takenAt }
            else
                whole = false
            end
        else
            stamped[name] = { r = round, at = takenAt }
        end
    end
    local frozen = Memory.cutBegin()
    local memory = frozenDirty(frozen)
    if not memory and Rounds.partial() then Rounds.settle() end
    local recorded = true
    if wrote or memory or Rounds.dirty then
        local row = Rounds.row(round, stamped, memory, takenAt)
        markLedger(takenAt)
        if Store.save("rounds", { row }) then
            Rounds.set(row)
            Store.ledgerSeen = Store.generation
            log:detail("save", { what = "round recorded", round = round, at = takenAt, whole = stampedList(stamped), memory = memory, why = why })
        else
            recorded = false
        end
        -- The span for 2.3.x whenever the memory may go over files that are not whole, a ledger that could not be
        -- written (blocked) included.
        for _, m in ipairs(mirrorsFor(row, round, takenAt)) do
            if Store.save(m.name, m.rows) then m.module.wrote(m.ours) else markerFailed(m.name) end
        end
    end
    local cells = 0
    if mayWriteMemory(recorded) then
        local complete = nil
        held.rounds = 0
        cells, complete = Memory.save(frozen)
        -- The memory is on disk to its last cell: said by a second ledger (a crash before it reads as a memory cut short).
        if memory and complete and recorded then
            local row = Rounds.finished()
            if Store.save("rounds", { row }) then
                Rounds.set(row)
                Store.ledgerSeen = Store.generation
            else
                Rounds.settle()
                log:warn("save", { what = "the ledger could not say the memory whole; it will with the next round", round = round })
            end
        end
    else
        holdMemory(frozen, round, why)
        frozen.stop()
    end
    savePrefs()
    for _, k in ipairs(Game.KEPT) do
        -- The mechanics wait for a revisit.txt that could not be written, as in a round.
        local waitsForRevisit = k.name == "mechanics" and keptModule("revisit").dirty
        if not OWN[k.name] and not waitsForRevisit and k.module.dirty and Store.save(k.name, k.module.rows()) then k.module.dirty = false end
    end
    -- Drafts now in their own file: prefs can let go of them from the next save on.
    if Route.Drafts.fromPrefs and not Route.Drafts.dirty then Route.Drafts.fromPrefs = nil end
    Store.stamp(getGameTime():getWorldAgeHours())
    log:detail("save", { why = why, cells = cells, ms = getTimestampMs() - began })
end

-- Writes what the player made to a new file, after asking what to put in: names and
-- positions always; notes, tags, folders, hidden places and the searches behind
-- collections only if they say so, since a file can be passed on.
local IMPORT = "import.txt"
-- A count with its noun, as the words for that number (UI_SecondNature_map_<one> for 1, UI_SecondNature_map_<many> for any other), each with the number in it.
local function counted(n, one, many) return getText("UI_SecondNature_map_" .. (n == 1 and one or many), tostring(n)) end
function Game.exportPlaces()
    local Ask = require "SecondNature/Map/UI/Ask"
    local name = string.format("export-%d.txt", getTimestamp())
    local function count(rows)
        local places, routes, collections = 0, 0, 0
        for _, r in ipairs(rows) do
            if r.t == "place" then places = places + 1 elseif r.t == "route" then routes = routes + 1 elseif r.t == "collection" then collections = collections + 1 end
        end
        return places, routes, collections
    end
    -- Both kinds are made now, from what the question counts: a place saved, hidden or changed while it is open is not what the
    -- player said yes to, and the answer writes these. A plain export counts what it leaves out as it goes
    -- (Places.exportRowsCounted).
    local plain, heldBack = Places.exportRowsCounted(false)
    local full = Places.exportRowsCounted(true)
    local function write(isFull)
        local rows = isFull and full or plain
        local ok = Store.writeFile(name, rows)
        log:event("store", { what = "exported", ok = ok, rows = #rows, full = isFull, heldBack = not isFull and heldBack or nil })
        if ok then Game.told("exported", "Zomboid/Lua/KnoxAtlas/" .. name) else Game.tell("exportFailed") end
        return ok
    end
    local places, routes, collections = count(plain)
    Ask.choose("places.export", getText("UI_SecondNature_map_exportAsk", counted(places, "placesCountOne", "placesCount"), counted(routes, "routesCountOne", "routesCount"), counted(collections, "collectionsCountOne", "collectionsCount"), counted(heldBack.hiddenPlaces, "hiddenPlacesCountOne", "hiddenPlacesCount"), counted(heldBack.rememberedMembers, "rememberedMembersCountOne", "rememberedMembersCount"), counted(heldBack.unsavedPlaces, "unsavedPlacesCountOne", "unsavedPlacesCount")),
        getText("UI_SecondNature_map_exportPlain"), function() return write(false) end, getText("UI_SecondNature_map_exportFull"), function() return write(true) end)
end

-- Reads Zomboid/Lua/SecondNature/Map/import.txt, says what it would add, and adds it on yes.
function Game.importPlaces()
    local Ask = require "SecondNature/Map/UI/Ask"
    local rows, why, unreadable = Store.readFile(IMPORT, 20000)
    local where = "Zomboid/Lua/KnoxAtlas/" .. IMPORT
    if not rows then
        local key = why == "missing" and "UI_SecondNature_map_importMissing" or (why == "cut short" and "UI_SecondNature_map_importCut" or "UI_SecondNature_map_importTooLong")
        Ask.tell("places.import", getText(key, where))
        return
    end
    local plan = Places.importPlan(rows, unreadable)
    if plan.notOurs then Ask.tell("places.import", getText("UI_SecondNature_map_importNotOurs")) return end
    if plan.newer then Ask.tell("places.import", getText("UI_SecondNature_map_importNewer")) return end
    Ask.confirm("places.import", getText("UI_SecondNature_map_importAsk", counted(#plan.places, "placesCountOne", "placesCount"), counted(#plan.routes, "routesCountOne", "routesCount"), counted(#plan.collections, "collectionsCountOne", "collectionsCount"), counted(plan.already, "importAlreadyOne", "importAlready"), counted(plan.bad, "importBadOne", "importBad")), function()
        local ok = Places.importApply(plan)
        if not ok then Game.tell("saveFailed") end
        return ok
    end)
end

-- The settings profiles, in a file of their own: settings only, apart from places and
-- anything seen (PRD section 13: presets exported separately from private observations).
local PROFILES_IN = "import-profiles.txt"
function Game.exportProfiles()
    local Ask = require "SecondNature/Map/UI/Ask"
    if #Options.profiles == 0 then Ask.tell("profiles.export", getText("UI_SecondNature_map_profilesNone")) return false end
    -- Asked first, as an export of places is (PRD section 13: exports reviewable): what goes, and whether the dates go too.
    -- The rows are made now, from the profiles the question counts: a profile saved, imported, changed or deleted while it is
    -- open is not what the player said yes to, and the answer writes these.
    local version = Options.profilesVersion
    local plain, plainLeft = Options.exportRowsCounted(false)
    local dated, datedLeft = Options.exportRowsCounted(true)
    Ask.choose("profiles.export", counted(#plain - 1, "profilesExportAskOne", "profilesExportAsk"),
        getText("UI_SecondNature_map_profilesExportPlain"), function() return Game.writeProfiles(false, plain, plainLeft, version) end,
        getText("UI_SecondNature_map_profilesExportDates"), function() return Game.writeProfiles(true, dated, datedLeft, version) end)
    return true
end

-- Writes profiles to a new file, with or without the dates they were saved: `rows` and `left` as Options.exportRowsCounted made
-- them when the question was asked (`version`, Options.profilesVersion then), or the profiles as they are now.
function Game.writeProfiles(withDates, rows, left, version)
    if not rows then rows, left = Options.exportRowsCounted(withDates) end
    -- A new file, never over one there: a second export in the same second takes the next free name.
    local stamp, name, ok = getTimestamp(), nil, false
    for n = 1, 20 do
        name = n == 1 and string.format("profiles-%d.txt", stamp) or string.format("profiles-%d-%d.txt", stamp, n)
        -- A name taken by a file (whole or not) is passed over; a write to a free name that fails stops the export, so a
        -- failing disk is not left holding a broken file for every name tried.
        local _, why = Store.readFile(name, 1000)
        if why == "missing" then
            ok = Store.writeFile(name, rows)
            break
        end
    end
    -- What was written is what was asked about; whether the profiles changed while the question was open is said.
    log:event("store", { what = "profiles exported", ok = ok, profiles = #rows - 1, dates = withDates, file = name, leftOut = left,
        changedSinceAsked = version ~= nil and version ~= Options.profilesVersion or nil })
    if ok then Game.told("exported", "Zomboid/Lua/KnoxAtlas/" .. name) else Game.tell("exportFailed") end
    return ok
end

-- The values in force, saved as a profile under a name the player gives; one of the same name is
-- replaced only on yes. Asked from a setting's menu or the Mod Options page.
function Game.saveProfile()
    local Ask = require "SecondNature/Map/UI/Ask"
    Ask.text("profile.save", getText("UI_SecondNature_map_profileSaveAsk"), "", function(name)
        local function save(replace)
            local profile, why = Options.saveProfile(name, replace)
            if not profile then
                Ask.tell("profile.save", getText("UI_SecondNature_map_profileRefused_" .. string.gsub(why or "not saved", " ", "_")))
                return false
            end
            Game.told("profileSaved", profile.name)
            return true
        end
        local there = Options.findProfile(Options.profileName(name) or "")
        if there then Ask.confirm("profile.replace", getText("UI_SecondNature_map_profileReplaceAsk", there.name), function() return save(true) end) else return save(false) end
    end, false, Options.LONGEST_NAME)
end

-- Reads Zomboid/Lua/SecondNature/Map/import-profiles.txt, says what it would add, and adds it on yes.
function Game.importProfiles()
    local Ask = require "SecondNature/Map/UI/Ask"
    local where = "Zomboid/Lua/KnoxAtlas/" .. PROFILES_IN
    local rows, why, unreadable = Store.readFile(PROFILES_IN, Options.MOST_PROFILES + 100)
    if not rows then
        local key = why == "missing" and "UI_SecondNature_map_importMissing" or (why == "cut short" and "UI_SecondNature_map_importCut" or "UI_SecondNature_map_importTooLong")
        log:event("store", { what = "profiles not imported", why = why, file = where })
        Ask.tell("profiles.import", getText(key, where))
        return
    end
    local plan, refused = Options.importPlan(rows, unreadable)
    if not plan then
        log:event("store", { what = "profiles not imported", why = refused, file = where })
        Ask.tell("profiles.import", getText(refused == "newer" and "UI_SecondNature_map_profilesImportNewer" or "UI_SecondNature_map_profilesImportNotOurs"))
        return
    end
    if #plan.add == 0 then
        Ask.tell("profiles.import", getText("UI_SecondNature_map_profilesImportNothing", tostring(plan.bad), tostring(plan.over)))
        return
    end
    Ask.confirm("profiles.import", getText("UI_SecondNature_map_profilesImportAsk", tostring(#plan.add), tostring(plan.renamed), tostring(plan.bad), tostring(plan.over)), function()
        local ok, why = Options.importApply(plan)
        if not ok then Ask.tell("profiles.import", getText("UI_SecondNature_map_profileRefused_" .. string.gsub(why or "not saved", " ", "_"))) end
        return ok
    end)
end

-- Puts the history of this world away and begins an empty one.
-- Snapshot packs among the active mods, with the copies kept of them and the player's
-- choices about them, as a job. A newer good pack is kept as the new copy.
function Game.packsJob(again)
    local Packs = require "SecondNature/Map/Packs"
    -- Read again, the choices made this session stay, saved or not.
    if not again then
        Packs.reset()
        Packs.applySettings(Store.load("sources", Packs.acceptSetting))
    end
    local maps = {}
    for name in string.gmatch(tostring(getWorld():getMap()), "[^;]+") do maps[#maps + 1] = name end
    local mods = {}
    for _, id in ipairs(KnoxAtlas.activeMods()) do if id ~= "KnoxAtlas" then mods[#mods + 1] = id end end
    local inner = Packs.loadJob({
        mods = mods, maps = maps, build = string.match(tostring(getCore():getVersion()), "^[%d%.]+") or "?",
        open = function(mod)
            local ok, reader = pcall(getModFileReader, mod, Packs.FILE, false)
            return ok and reader or nil
        end,
        -- The clock the ledger and the retention of kept copies go by, and the Workshop item a mod is.
        now = getTimestamp(),
        workshop = function(mod)
            local info = getModInfoByID(mod)
            return info and info:getWorkshopID() or nil
        end,
        load = function(id) return Store.loadJob("pack-" .. id) end,
    })
    return function()
        if not inner() then return false end
        for _, id in ipairs(Packs.list) do
            local p = Packs.providers[id]
            -- A kept copy the provider does not allow, or allows no longer: emptied. The source stays.
            if p.purge and string.find(id, "^[%w_%-%.]+$") then
                p.purge = nil
                local step, out = Store.saveJob("pack-" .. id, {})
                Work.add("packPurge", step, function()
                    log:event("packs", { what = "kept copy emptied", provider = id, why = p.why, ok = out.ok })
                end)
            end
            if p.save then
                p.save = nil
                local rows, encode = Packs.cacheRows(p)
                local step, out = Store.saveJob("pack-" .. id, rows, encode)
                Work.add("packSave", step, function()
                    log:event("packs", { what = "kept", provider = id, version = p.manifest.version, places = p.cols.n, ok = out.ok })
                    -- Shown with the source: the next damaged pack has nothing newer to fall back on.
                    if not out.ok then p.keptFailed = true Packs.version = Packs.version + 1 end
                end, function() p.keptFailed = true end)
            end
        end
        Game.saveSources()
        return true
    end
end

-- A mod's version folder as the manifest keeps it: without whatever leads to the mods folder it is in
-- (getVersionDir is absolute, so that part holds the home folder, and a Steam library's place). Kept:
-- "workshop/<item>/mods/<folder>/<version>" for one from the Workshop, "Zomboid/mods/..." for one in
-- the player's own mods folder, "mods/..." for any other mods folder (the game's own, a -cachedir), so a
-- mod read from another version folder, another Workshop item or a local copy is still a change. A
-- folder with no "mods" in it keeps its last two parts, cut by Log.redact. One already in this form is
-- given back as it is, so a manifest written by this version compares with itself.
function Game.modFolder(dir)
    if type(dir) ~= "string" then return "?" end
    local parts = {}
    for p in string.gmatch((string.gsub(dir, "\\", "/")), "[^/]+") do parts[#parts + 1] = p end
    local at = nil
    for i = #parts - 1, 1, -1 do
        if string.lower(parts[i]) == "mods" then at = i break end
    end
    if not at then
        local tail = {}
        for p in string.gmatch((string.gsub(Log.redact(dir), "\\", "/")), "[^/]+") do tail[#tail + 1] = p end
        return #tail > 0 and table.concat(tail, "/", math.max(1, #tail - 1)) or "?"
    end
    local rest = table.concat(parts, "/", at + 1)
    local above = parts[at - 1]
    if above and string.match(above, "^%d+$") and (parts[at - 2] == "108600" or (at == 3 and parts[1] == "workshop")) then
        return "workshop/" .. above .. "/mods/" .. rest
    end
    if above == "Zomboid" then return "Zomboid/mods/" .. rest end
    return "mods/" .. rest
end

-- A manifest's layout with each mod's folder as Game.modFolder has it. An entry is id:folder:version,
-- the id up to the first colon and the version after the last (a Windows folder has a colon in it).
function Game.portableLayout(layout)
    if type(layout) ~= "string" then return layout end
    local out = {}
    for entry in string.gmatch(layout, "[^;]+") do
        local id, dir, version = string.match(entry, "^([^:]*):(.*):([^:]*)$")
        out[#out + 1] = id and (id .. ":" .. Game.modFolder(dir) .. ":" .. version) or entry
    end
    return table.concat(out, ";")
end

-- What the index was built from: the game's version, KnoxAtlas's, and the active mods in
-- order. Compared with the last session's on load; what changed is logged and the player
-- told once, since saved searches and remembered "could be here" may mean other things.
function Game.manifest()
    -- `mods` is the active mods in load order (getActivatedMods: what the game loaded, not what is
    -- subscribed); `layout` is each one's version folder (Game.modFolder) and version as the game resolved them.
    local layout = {}
    for _, id in ipairs(KnoxAtlas.activeMods()) do
        local info = getModInfoByID(id)
        layout[#layout + 1] = id .. ":" .. Game.modFolder(info and info:getVersionDir() or nil) .. ":" .. tostring(info and info:getModVersion() or "?")
    end
    return { game = tostring(getCore():getVersion()), atlas = KnoxAtlas.version, mods = table.concat(KnoxAtlas.activeMods(), ";"), layout = table.concat(layout, ";") }
end

-- What differs between the manifest of the last session and this one, as the names of the parts. A
-- part the last one did not record (the layout, in a manifest from before it was kept) is not a change.
-- A layout written with absolute folders (before 2.3.1) is compared as Game.modFolder has them.
function Game.manifestChanges(before, now)
    local changed = {}
    if before then
        for _, k in ipairs({ "game", "atlas", "mods", "layout" }) do
            local was, is = before[k], now[k]
            if k == "layout" then was, is = Game.portableLayout(was), Game.portableLayout(is) end
            if was ~= nil and was ~= is then changed[#changed + 1] = k end
        end
    end
    return changed
end

function Game.checkManifest()
    local now = Game.manifest()
    local before = (Store.load("manifest", function(row)
        return type(row.game) == "string" and type(row.atlas) == "string" and type(row.mods) == "string" and (row.layout == nil or type(row.layout) == "string") and row or nil
    end) or {})[1]
    local changed = Game.manifestChanges(before, now)
    local tell = false
    for _, k in ipairs(changed) do if k ~= "atlas" then tell = true end end
    if #changed > 0 then
        log:event("manifest", { what = "changed since last session", changed = changed, before = before, now = now })
        if tell then Game.tell("indexChanged") end
    end
    -- Written in the background: a first write creates files, which takes a while.
    -- (Also once for a manifest from before the layout of the mods was kept, and once for one that holds
    -- the mods' absolute folders: the same layout, written again without what leads to the mods folders.)
    if before and #changed == 0 and before.layout ~= nil and before.layout ~= now.layout then
        log:event("manifest", { what = "the same mods, written again without the folders above the mods folders" })
    end
    if not before or #changed > 0 or before.layout == nil or before.layout ~= now.layout then
        local step, out = Store.saveJob("manifest", { now })
        Work.add("manifestSave", step, function() if not out.ok then log:warn("manifest", { what = "not saved" }) end end)
    end
    return changed
end

-- Forgets what is kept of a source: its copy emptied, its choices dropped.
function Game.forgetSource(id)
    local Packs = require "SecondNature/Map/Packs"
    if Work.busy("packs") then
        log:event("packs", { what = "not forgotten", provider = id, why = "packs are being read" })
        return false
    end
    -- The kept copy is emptied first; if that fails nothing else changes. A pack that was
    -- refused ("?mod") has no kept copy, and its name is no file name.
    local hasFile = string.find(id, "^[%w_%-%.]+$") ~= nil and Store.exists("pack-" .. id)
    if hasFile and not Store.save("pack-" .. id, {}) then
        log:error("packs", { what = "not forgotten", provider = id, why = "its kept copy could not be written" })
        return false
    end
    Packs.forget(id)
    Work.now("packsIndex", Packs.reindexJob())
    local saved = Game.saveSources()
    log:event("packs", { what = "forgotten", provider = id, file = hasFile, sources = saved })
    return saved
end

function Game.saveSources()
    local Packs = require "SecondNature/Map/Packs"
    return Store.save("sources", Packs.settingsRows())
end

-- Reads every pack again, as if the world had just been loaded.
function Game.reloadPacks()
    if not Game.loaded then return false end
    Work.add("packs", Game.packsJob(true), function()
        local Packs = require "SecondNature/Map/Packs"
        Game.told(#Packs.list == 1 and "sourcesReloadedOne" or "sourcesReloaded", tostring(#Packs.list))
    end)
    return true
end

function Game.startOver()
    if not Game.loaded then return false end
    Game.save("starting over")
    if not Store.startOver(getGameTime():getWorldAgeHours()) then return false end
    -- Nothing begun in the old history may end in the new one.
    stopDrafts()
    stopDerived()
    for _, key in ipairs({ "survey", "tidy", "save", "select", "search", "route", "pickAll", "packs", "packSave", "access" }) do Work.cancel(key) end
    -- The new history is looked at at once, not when the old look's AGAIN_MS is up.
    lastLook = nil
    if Game.onStartOver then Game.onStartOver() end
    for _, k in ipairs(Game.KEPT) do k.module.reset() end
    Watch.reset()
    Route.clear()
    Route.resetUndo()
    -- Clearing kept the old world's plan as a recent plan: not in the new history.
    Route.Drafts.reset()
    Game.load()
    return true
end

-- The zombies the player saw, for the quiet objective when the setting is on and there are
-- any: how dangerous each place is by them, and a mark of what that was made from (the
-- evidence as it stands and the hour, since it ages).
local function sightedNow()
    if not Options.get("sightings") or Sightings.count == 0 then return nil end
    local now, life = getGameTime():getWorldAgeHours(), Options.get("sightingLife")
    return function(x, y) return Sightings.risk(x, y, now, life) end, "s" .. tostring(Sightings.version) .. ":" .. tostring(math.floor(now)) .. ":" .. tostring(life)
end

Route.env = { position = Game.position, driving = Game.driving, heading = Game.heading, risk = Game.risk, priorOn = function() return Options.get("riskMap") end, sightings = sightedNow, later = function(step, done, failed) Work.now("route", step, done, failed) end,
    background = function(step, done, failed, key) Work.now(key or "routePreview", step, done, failed) end }
Trip.env = { now = function() return getTimestampMs() end, arrive = function() return Options.get("arrive") end, offMs = function() return Options.get("reroute") * 1000 end }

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
    lineStepper = Route.lineStepper, progress = Route.progress, busy = Route.working, position = Game.position,
    -- The route and its legs: a leg finished by Route.calculate bumps only legSerial.
    version = function() return tostring(Route.version) .. ":" .. tostring(Route.legSerial or 0) end }

Snap.extra.route = function() return Route.summary() end
Snap.extra.trip = function()
    local v = Trip.view
    return v and { to = v.stop.name, remaining = Num.round(v.remaining), off = v.off, offBy = Num.round(v.offBy), turn = v.turn and v.turn.kind, turnIn = v.turnIn and Num.round(v.turnIn) }
end
Snap.extra.memory = function() return { containers = Memory.total, visit = Watch.visit and Watch.visit.key, inside = Watch.inside and Watch.inside.id } end
Snap.extra.index = function() return { ready = Game.ready, jobs = #Work.queue + #Work.front } end

-- A server sends its clock every ten seconds (GameTime.sendTimeSync), and the clock
-- helps decide which history belongs to the world.
local SETTLE_MS = 12000

function Game.start()
    Game.loadAt = getTimestampMs() + (isClient() and SETTLE_MS or 0)
    Game.loaded, Game.loading = false, false
    -- The restock rules in Restock.MECHANICS were read from one build; this is the one running.
    local verdict = Restock.check()
    log:event("restock", { what = "rules checked against this build", state = verdict.state, why = verdict.why, build = verdict.build, table = Restock.MECHANICS.build })
    Game.buildIndex()
end

-- How many milliseconds of a frame jobs may use: about a fifth of however long frames
-- already take for something the player asked for (3 at 60 frames a second), and about
-- a twelfth for the rest (1).
local SHARE = { 24, 12, 6 } -- of a frame, for the background: low, normal, high
local function budgets()
    if Game.hurry and getTimestampMs() - Game.hurry < 500 then return 8, 8 end
    local frame = 1000 / math.max(getAverageFPS(), 1)
    return Num.clamp(math.floor(frame / 5), 3, 15), Num.clamp(math.floor(frame / SHARE[Options.get("budget")]), 1, 6)
end

local fast, slow, minute, autosave, ruleCheck = 0, 0, 0, 0, 0
-- What runs four times a second for the player. The vehicle's heading is read before the trip is: reaching a stop starts
-- the next leg's calculation, which starts with that heading (GPT's review: read after, the next leg began with the look
-- before, a corner short).
function Game.fastTick(player, now)
    Log.guard("heading", Game.sampleHeading, player)
    Log.guard("trip", Trip.update, player:getX(), player:getY(), player:getZ())
    Log.guard("speed", Game.sampleSpeed, player, now)
    Log.guard("sightings", Game.sight, player)
    Log.guard("legs", Game.timeLegs, player, now)
end
function Game.tick()
    local now = getTimestampMs()
    if Game.loadAt and now >= Game.loadAt and Game.player() then
        Game.loadAt = nil
        minute, autosave, ruleCheck = now, now, now
        Game.load()
    end
    Work.tick(budgets())
    if not Game.loaded then return end
    local player = Game.player()
    if not player then return end
    if now - fast >= 250 then
        fast = now
        Game.fastTick(player, now)
        -- The minimap follows speed even with the world map closed.
        if Game.onFastTick then Log.guard("fast", Game.onFastTick) end
        if not isGamePaused() then
            -- Every player on this machine (split screen) has a loot window of their own.
            for i = 0, getNumActivePlayers() - 1 do
                local p = getSpecificPlayer(i)
                if p then
                    Log.guard("watch", Watch.tick, p)
                    -- Which doors and windows the player goes through, from where they stand and stood a look ago.
                    Log.guard("passage", Watch.passage, p)
                end
            end
            Log.guard("rechecks", Watch.rechecks)
        end
    end
    if now - slow >= 1000 then
        slow = now
        if not isGamePaused() and World.ready then
            Log.guard("position", Watch.position, player)
            Log.guard("access", Game.lookAtWays, player, now)
            Log.guard("vehicles", Vehicles.tick, player, now)
            Log.guard("others", Game.others, player)
        end
        if Trip.view then
            local v = Trip.view
            log:detail("trip", { x = math.floor(player:getX()), y = math.floor(player:getY()), to = v.stop.name, left = Num.round(v.remaining), off = Num.round(v.offBy),
                street = v.street, turn = v.turn and v.turn.kind, turnIn = v.turnIn and Num.round(v.turnIn), kmh = player:getVehicle() and Num.round(player:getVehicle():getCurrentSpeedKmHour()) or nil })
        end
    end
    if now - ruleCheck >= 10000 then
        ruleCheck = now
        Log.guard("rules", Game.checkRules, "play")
        Log.guard("index", Game.checkIndex, "play", false)
    end
    if now - minute >= 60000 then
        minute = now
        Log.guard("index", Game.checkIndex, "play", true)
        Log.guard("perf", Log.flushPerf)
        Log.guard("sightings prune", function() Sightings.prune(getGameTime():getWorldAgeHours(), Options.get("sightingLife")) end)
        -- Reminders that have come due, told once each, above the player's head.
        Log.guard("reminders", function()
            for _, r in ipairs(require("SecondNature/Map/Journal").due(getGameTime():getWorldAgeHours())) do
                Game.told("reminderDue", r.name)
                log:event("reminder", { what = "due", name = r.name, x = r.x, y = r.y, due = r.due })
            end
        end)
    end
    if now - autosave >= 120000 then
        autosave = now
        Log.guard("save", saveSoon)
    end
end

return Game
