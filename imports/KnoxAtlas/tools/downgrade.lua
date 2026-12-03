-- Driver for tools/downgrade.py: one session of a KnoxAtlas tree over a folder on disk,
-- through its own Game.load and Game.save, with the engine replaced by stand-ins.
--   lua5.1 tools/downgrade.lua TREE ZOMBOID MODE [sp|mp]
-- TREE is a folder holding the mod's media/lua/client; ZOMBOID stands for the player's
-- Zomboid folder (files are under ZOMBOID/Lua/, the save's ModData in ZOMBOID/moddata.txt).
-- MODE "write" plays a session that makes something of every kind and saves; "fail" plays the same with the journal
-- and the sightings files taking nothing (a disk that will not take them: they are emptied when opened, every write
-- is lost), so the container memory is saved over files that are older than it; "reread"
-- loads, changes things as a player would, and saves. "mp" plays it as a client of a server
-- (isClient() true): the server's options hold its ResetID, and the server's clock arrives
-- ten seconds in, so loading waits twelve as Game.start and Game.tick make it wait (before
-- then the world's age reads 0). Prints one line per thing to note:
--   OPEN <path>          a file opened for writing (getFileWriter truncates it then, as the
--                        engine's does: java.io.FileWriter with append false)
--   TOLD <key>           something said to the player (Game.tell, Game.told)
--   READONLY <bool>      Store.readOnly once loaded
--   GLOBAL <name>        a global read that no stand-in provides (it reads nil)
--   LOADED <bool> / SAVED
--   JOURNALGAPS <n>      "reread": gaps of the kind "unsaved" (changes that could not be saved) the journal shows once
--                        loaded (a tree without a journal prints none)
--   JOURNALGAPEND <hour> where each of those gaps ends
--   OTHERSNEAR <state>   "reread": what the tree answers for another player near the first session's crate
--                        between its two looks (a tree without sightings prints none)
local tree, zomboid, mode, mp = arg[1], arg[2], arg[3], arg[4] == "mp"
package.path = tree .. "/?.lua;" .. package.path

local function note(...) io.write(table.concat({ ... }, " "), "\n") io.flush() end

-- Files: the engine's getFileReader(path, createIfNull) and getFileWriter(path, createIfNull, append),
-- relative to Zomboid/Lua.
local function full(path) return zomboid .. "/Lua/" .. path end
local function mkdirs(path)
    local dir = string.match(path, "^(.*)/[^/]*$")
    if dir then os.execute("mkdir -p '" .. dir .. "'") end
end
function getFileReader(path, create)
    local f = io.open(full(path), "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    local lines, i = {}, 0
    for line in string.gmatch(text, "([^\n]*)\n") do lines[#lines + 1] = line end
    local rest = string.match(text, "([^\n]+)$")
    if rest then lines[#lines + 1] = rest end
    return { readLine = function() i = i + 1 return lines[i] end, close = function() end }
end
function getFileWriter(path, create, append)
    note("OPEN", path)
    mkdirs(full(path))
    local f = assert(io.open(full(path), append and "ab" or "wb"))
    local lost = mode == "fail" and (string.find(path, "/journal%.") or string.find(path, "/others%."))
    return { write = function(_, s) if not lost then f:write(s) end end, close = function() f:close() end }
end
function fileExists(path) local f = io.open(full(path), "rb") if f then f:close() return true end return false end

-- The save's ModData, kept between sessions as a real save keeps it.
local moddata = {}
do
    local f = io.open(zomboid .. "/moddata.txt", "rb")
    if f then
        for k, v in string.gmatch(f:read("*a"), "([%w_]+)=([^\n]*)\n") do moddata[k] = v end
        f:close()
    end
end
local atlasData = setmetatable({}, { __index = moddata, __newindex = function(_, k, v) moddata[k] = v end })
ModData = { getOrCreate = function(tag) return tag == "KnoxAtlas" and atlasData or {} end }
local function saveModData()
    local f = assert(io.open(zomboid .. "/moddata.txt", "wb"))
    for k, v in pairs(moddata) do f:write(k, "=", tostring(v), "\n") end
    f:close()
end

-- The rest of the engine, as little as loading and saving reach.
local now = 1764300000000
function getTimestampMs() now = now + 1 return now end
function getTimestamp() return math.floor(now / 1000) end
local age = (mode == "write" or mode == "fail") and 200 or 230
-- On a server the clock is the server's, sent every ten seconds (GameTime.sendTimeSync): until the
-- first one arrives the world's age reads 0.
local joined = now
local function worldAge() if mp and now < joined + 10000 then return 0 end return age end
local gameTime = { getWorldAgeHours = function() return worldAge() end, getYear = function() return 1993 end, getMonth = function() return 6 end,
    getDay = function() return 10 end, getHour = function() return 9 end, getMinutes = function() return 0 end }
function getGameTime() return gameTime end
function isClient() return mp end
function isServer() return false end
local list = function(t) return { size = function() return #t end, get = function(_, i) return t[i + 1] end } end
function getActivatedMods() return list({ "KnoxAtlas" }) end
-- getVersionDir is absolute, under the player's home folder.
function getModInfoByID(id) return { getVersionDir = function() return "/home/player/Zomboid/mods/" .. id .. "/42" end, getModVersion = function() return "x" end, getWorkshopID = function() return "" end, getId = function() return id end } end
function getOnlinePlayers() return list({}) end
function getModFileReader() return nil end
local option = function(v) return { getValue = function() return v end } end
-- Typed as the game's are: the two read as yes or no are booleans, the rest numbers.
local BOOLEAN = { ConstructionPreventsLootRespawn = true, ["Map.MapAllKnown"] = true }
function getSandboxOptions()
    return { getOptionByName = function(_, name) if BOOLEAN[name] then return option(false) end return option(1) end, getCurrentLootMultiplier = function() return 1 end }
end
-- A server's options: its ResetID (what the game itself goes by to tell a reset server). None in single player.
function getServerOptions() return { getOptionByName = function(_, name) if mp and name == "ResetID" then return option(4242) end return nil end } end
local metaGrid = { getBuildings = function() return list({}) end, getZonesAt = function() return list({}) end, getBuildingAt = function() return nil end }
function getWorld() return { getWorld = function() return "Downgrade" end, getMap = function() return "Muldraugh, KY" end, getGameMode = function() return "Sandbox" end, getMetaGrid = function() return metaGrid end } end
function getCore() return { getVersion = function() return "42.22.2 test" end, getScreenWidth = function() return 1920 end, getScreenHeight = function() return 1080 end, getOptionMeasurementFormat = function() return "Metric" end, getGameVersion = function() return nil end } end
function getDebug() return false end
function getText(k) return k end
function getTextOrNull() return nil end
function getSpecificPlayer() return nil end
function getPlayer() return nil end
function ZombRand(n) return 7 % n end
function instanceof() return false end
function isGamePaused() return false end
function writeLog() end
WorldGenParams = { INSTANCE = { getSeedString = function() return "seed" end, getMinXCell = function() return 0 end, getMinYCell = function() return 0 end, getMaxXCell = function() return 1 end, getMaxYCell = function() return 1 end } }
SuburbsDistributions, ProceduralDistributions, VehicleDistributions = {}, { list = {} }, {}
KnoxAtlas = { version = "test", loaded = true, activeMods = function() return { "KnoxAtlas" } end }

-- Any other global reads nil, as a missing one would, and is said.
local seen = {}
setmetatable(_G, { __index = function(_, k)
    if not seen[k] then seen[k] = true note("GLOBAL", tostring(k)) end
    return nil
end })

local Log = require "KnoxAtlas/Log"
Log.sink = function() end
local Work = require "KnoxAtlas/Work"
local Store = require "KnoxAtlas/Store"
local Game = require "KnoxAtlas/Game"
Game.tell = function(key) note("TOLD", key) end
Game.told = function(key) note("TOLD", key) end

local function settle()
    for _ = 1, 100000 do
        if not (Work.front[1] or Work.queue[1]) then return end
        Work.tick(50, 50)
    end
    error("work did not finish")
end

-- Game.start sets Game.loadAt twelve seconds ahead on a client, and Game.tick loads once it has passed.
local loadAt = getTimestampMs() + (mp and 12000 or 0)
while getTimestampMs() < loadAt do end
local loaded = false
Game.load(function() loaded = true end)
settle()
note("LOADED", tostring(loaded))
note("READONLY", tostring(Store.readOnly))
-- The pace this version drives with, as it was read (a tree that has no road pace says nothing).
do
    local okRoute, R = pcall(require, "KnoxAtlas/Route")
    if okRoute and R.pace and R.pace.prior then note("PACE", tostring(R.pace.prior)) end
    -- A trip waiting in the road estimate's file, and whether it ends as no sample.
    local okTravel, Tv = pcall(require, "KnoxAtlas/Travel")
    if okTravel and Tv.Road and Tv.pending then note("PENDING", tostring(Tv.pending.seeded), tostring(Tv.Road.dirty)) end
end
-- What the tree shows of the world it was given, before it changes anything.
if mode == "reread" then
    local okJournal, J = pcall(require, "KnoxAtlas/Journal")
    if okJournal and J.entries then
        local gaps = 0
        for _, e in ipairs(J.entries) do if e.kind == "gap" and (e.why == "unsaved" or e.cause == "unsaved") then
            gaps = gaps + 1
            note("JOURNALGAPEND", tostring(e.at))
        end end
        note("JOURNALGAPS", tostring(gaps))
    end
    local okOthers, O = pcall(require, "KnoxAtlas/Others")
    if okOthers and O.near then note("OTHERSNEAR", tostring((O.near(100, 100, nil, 200.2, 200.8)))) end
end

local Places = require "KnoxAtlas/Places"
local Memory = require "KnoxAtlas/Memory"
local Route = require "KnoxAtlas/Route"
-- Something of every kind the player makes, as a player would make it.
local tag = (mode == "write" or mode == "fail") and "first" or "later"
Places.add("Place " .. tag, 100, 200, 0)
Places.saveRoute("Route " .. tag, { stops = { { id = 1, name = "Depot", x = 10, y = 20 }, { id = 2, name = "Farm", x = 400, y = 90 } }, vias = {}, avoid = {} })
if Places.saveCollection then Places.saveCollection("Collection " .. tag, {}, "axe", 0) end
local crate = Memory.observe({ key = "crate:" .. tag, x = 3, y = 3, z = 0, type = "crate", items = { ["Base.NailsBox"] = 2 }, count = 2, at = age }, true)
Route.plan = { stops = { { id = 1, name = "Depot", x = 10, y = 20 } }, vias = {}, avoid = {}, prefer = {}, areas = {}, objective = "fast", avoidHighways = false, nextId = 2, active = false, trip = "t", floorsKnown = true }
Route.dirty = true
-- Sightings came with format 3; an older tree has none. Each session sees its own place.
local hasSightings, Sightings = pcall(require, "KnoxAtlas/Sightings")
if hasSightings and Sightings.see then Sightings.see((mode == "write" or mode == "fail") and { 50, 60 } or { 5000, 6000 }, age) end
-- A change between two looks into the crate, in the journal, and the revisit it was, as Watch.see makes them
-- (in multiplayer with what was seen of other players; the container and baseline of a revisit came with 2.3.1:
-- older trees take four arguments and leave the rest).
local Journal, Revisit = require "KnoxAtlas/Journal", require "KnoxAtlas/Revisit"
Journal.add(crate, { at = age, since = age - 24.5, added = { ["Base.NailsBox"] = 2 }, removed = {}, others = mp and "unseen" or nil }, age, nil)
Revisit.observe(Revisit.groupKey("1/1/1", mp, "kitchen", 24.5), "b-" .. tag, age, true, crate.key, age - 24.5)
-- Exercise the fallback file too; older trees do not have this API.
if Revisit.Mechanics then Revisit.weigh(age - 24.5, age, true) end
-- And a revisit under rules that were read, another scope, not weighed: the proof an older version compares whole holds it too.
Revisit.observe(Revisit.groupKey("2/2/2", mp, "kitchen", 24.5), "b2-" .. tag, age, false, crate.key .. "/2", age - 24.5)
-- Other players seen came with format 4, in multiplayer only.
local hasOthers, Others = pcall(require, "KnoxAtlas/Others")
if mp and hasOthers and Others.saw then Others.saw((mode == "write" or mode == "fail") and 100 or 7000, 100, nil, age) end
-- The watch list and the way into a building the player went through came with 2.4.0; an older tree has neither
-- (a row of the access file with a passage, `u`, is read by an older tree without it and written back, if it is
-- written at all, without it: nothing here makes an older tree write that file).
local hasWatched, Watched = pcall(require, "KnoxAtlas/Watched")
if hasWatched and Watched.add then Watched.add((mode == "write" or mode == "fail") and "Base.Sledgehammer" or "Base.Axe", age) end
local hasAccess, Access = pcall(require, "KnoxAtlas/Access")
if hasAccess and Access.passed then Access.passed("100,200,110,210", { x = 102, y = 200, z = 0, edge = "N", code = "O" }, "d", "i", age) end
-- Trips timed, as the travel statistics learn from them: seven trips (an interval needs five, and its coverage is judged by
-- the trips after it) and one left waiting. Every tree has addLeg(expected, actual, trip) and finishTrip; this version's
-- road pace is taken as learned, so its trips count.
-- (A tree from before trips were told apart from legs has no finishTrip; it is given the legs and left to count them.)
local Travel = require "KnoxAtlas/Travel"
if Route.pace and Route.pace.prior then Route.pace.prior = 0 end
for i = 1, 7 do
    Travel.addLeg(100, 100 + 10 * i, Travel.finishTrip and (tag .. i) or nil)
    if Travel.finishTrip then Travel.finishTrip() end
end
if Travel.finishTrip then Travel.addLeg(100, 130, tag .. "waiting") end
-- Fuel learned for a vehicle context and, with this version (TEL-05), on a class of road: the road rows are a file of their own,
-- "roadfuel", which an older tree does not know and leaves alone; the context row is in travel.txt as it always was.
Travel.addFuel("Base.CarNormal", 0.002)
if Travel.RoadFuel then Travel.RoadFuel.add("Base.CarNormal", "wide", 0.0021 * 250, 250, 1) end
age = age + 1
Game.save("test")
settle()
note("SAVED")
saveModData()
