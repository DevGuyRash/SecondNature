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
    -- Active wall-clock time: paused time is left out; at another game speed a leg is not timed.
    if lastTick and not isGamePaused() then Game.activeMs = Game.activeMs + math.min(now - lastTick, 1000) end
    lastTick = now
    if legWatch and getGameSpeed() ~= 1 then legWatch.driven = false end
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
            local s = require("KnoxAtlas/Travel").addLeg(legWatch.expected, actual)
            Log.info("leg timed", { stop = finished.name, expected = Util.round(legWatch.expected), actual = Util.round(actual), samples = s and s.n })
        end
        legWatch = nil
    end
    if v and not legWatch and player:getVehicle() then
        -- Turns counted as the route panel counts them: the roads on the leg.
        local turns = #((Route.legs[1] and Route.legs[1].roads) or {})
        legWatch = { stop = stopId, start = Game.activeMs, expected = (Route.estimates(v.remaining, turns, nil)), driven = true }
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

function Game.distance(tiles) return Util.distance(tiles, Game.imperial()) end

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

-- Streets from every loaded map, mod maps included, read through a private map object
-- so the player's own map is never touched. The engine reads a file in one go; copying
-- it out is a street per step.
local function streetReader(raw)
    local api, editor, dirs, d, i, count = nil, nil, nil, 0, 0, 0
    return function()
        if not api then
            api = UIWorldMap.new({}):getAPIv3():getStreetsAPI()
            editor = api:getEditorAPI()
            dirs = getLotDirectories()
            return false
        end
        if i < count then
            local street = editor:getStreetByIndex(i)
            i = i + 1
            local pts = {}
            for p = 0, street:getNumPoints() - 1 do
                pts[#pts + 1] = street:getPointX(p)
                pts[#pts + 1] = street:getPointY(p)
            end
            raw[#raw + 1] = { name = street:getTranslatedText(), width = street:getWidth(), pts = pts }
            return false
        end
        if d >= dirs:size() then return true end
        local file = "media/maps/" .. dirs:get(d) .. "/streets.xml"
        d, i, count = d + 1, 0, 0
        if fileExists(file) then
            api:addStreetData(file)
            editor:setStreetData(file)
            count = editor:getStreetCount()
        end
        return false
    end
end

function Game.buildIndex()
    Game.ready = false
    local modifiers = {}
    -- Set up one step at a time: even finding what there is to read takes a moment.
    local function lazily(make)
        local step = nil
        return function()
            if not step then step = make() return false end
            return step()
        end
    end
    Work.add("items", lazily(function() return Items.builder(getScriptManager():getAllItems()) end))
    Work.add("buildings", lazily(function() return World.builder(getWorld():getMetaGrid():getBuildings()) end))
    Work.add("loot", lazily(function()
        return Loot.builder({ suburbs = SuburbsDistributions, procedural = ProceduralDistributions and ProceduralDistributions.list, vehicles = VehicleDistributions,
            modifier = function(item)
                local m = modifiers[item]
                if not m then m = ItemPickerJava.getLootModifier(item) modifiers[item] = m end
                return m
            end,
            multiplier = getSandboxOptions():getCurrentLootMultiplier(), rollsMultiplier = sandbox("RollsMultiplier", 1) })
    end))
    local raw = {}
    Work.add("streets", streetReader(raw))
    Work.add("roads", lazily(function() return Roads.builder(raw) end), function()
        raw = nil
        Game.ready = true
        Log.info("index", { items = #Items.groups, buildings = World.count, streets = #Roads.streets, junctions = #Roads.nodes, roadParts = #Roads.parts,
            lootLists = #Loot.order, lootItems = Util.count(Loot.byItem) })
        if Route.exists() then Route.calculate("index ready") end
    end)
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
    return Util.clamp(sum / read / 4, 0, 1)
end

-- What was kept for this world, as a job. Nothing is recorded or saved until it is all
-- back: half a history must not be written over a whole one.
-- Data kept with the world by modules of their own, each read and written the same way:
-- the file name and the module, which has accept(row), load(rows), rows(), dirty and
-- reset(). `after` runs once its rows are in. Add a module here and it is loaded in
-- steps, saved when dirty and cleared when the player starts over.
Game.KEPT = {
    { name = "journal", module = require "KnoxAtlas/Journal",
        after = function(m) m.prune(getGameTime():getWorldAgeHours(), Options.get("journal")) end },
    { name = "revisit", module = require "KnoxAtlas/Revisit" },
    { name = "travel", module = require "KnoxAtlas/Travel" },
    { name = "drafts", module = Route.Drafts },
}
Route.Drafts.valid = function(row) return Places.aRoute(row) ~= nil end

local function loader()
    local stage, step = 1, nil
    -- The journal, revisits and travel statistics, each read a line a step, one after the
    -- other: read all at once they held up a frame on load.
    local files = Game.KEPT
    local f, fileStep, fileOut = 1, nil, nil
    return function()
        if stage == 1 then
            Store.open(getGameTime():getWorldAgeHours())
            Options.loadWorld()
            stage = 1.2
        elseif stage == 1.2 then
            Game.checkManifest()
            stage = 1.5
        elseif stage == 1.5 then
            -- Saved places, a line a step.
            step = step or Places.loadJob()
            if step() then stage, step = 1.7, nil end
        elseif stage == 1.7 then
            local file = files[f]
            if not file then
                stage, step = 2, Memory.loadJob()
                return false
            end
            if not fileStep then fileStep, fileOut = Store.loadJob(file.name, file.module.accept) end
            if fileStep() then
                file.module.load(fileOut.rows or {})
                if file.after then file.after(file.module) end
                f, fileStep = f + 1, nil
            end
        elseif stage == 2 then
            if step() then stage, step = 3, Game.packsJob() end
        elseif stage == 3 then
            if step() then stage = 4 end
        else
            local prefs = (Store.load("prefs") or {})[1] or {}
            if prefs.drive then Route.pace.drive = prefs.drive end
            if prefs.walk then Route.pace.walk = prefs.walk end
            Vehicles.fuel = prefs.fuel or {}
            Route.objective, Route.avoidHighways = prefs.objective or "fast", prefs.avoidHighways or false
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
                Log.info("drafts", { what = "moved from prefs", kept = #Route.drafts, dropped = dropped })
            end
            if type(prefs.plan) == "table" and Places.aRoute(prefs.plan) and #prefs.plan.stops > 0 then
                Route.plan = prefs.plan
                Route.plan.vias, Route.plan.avoid = Route.plan.vias or {}, Route.plan.avoid or {}
                -- A plan saved before trips had marks gets one, so its progress and times hold.
                Route.plan.trip = Route.plan.trip or Route.newTrip()
                Log.info("route", { what = "restored", route = Route.summary() })
            end
            Log.info("loaded", { places = #Places.list, routes = #Places.routes, containers = Memory.total, buildings = Util.count(Memory.buildings), vehicles = Util.count(Memory.vehicles) })
            return true
        end
        return false
    end
end

-- Something the player needs to know about, above their head.
-- Good news, above the player's head.
function Game.told(key, ...)
    local player = Game.player()
    if player then HaloTextHelper.addGoodText(player, getText("UI_KnoxAtlas_" .. key, ...)) end
end

function Game.tell(key, ...)
    local player = Game.player()
    if player then HaloTextHelper.addBadText(player, getText("UI_KnoxAtlas_" .. key, ...)) end
end

function Game.load(done)
    Game.loaded, Game.loading = false, true
    Work.now("load", loader(), function()
        Game.loaded, Game.loading = true, false
        if Memory.total > Memory.LIMIT then Work.add("tidy", Memory.tidyJob()) end
        if Store.readOnly then Game.tell("readOnly") end
        if Game.ready and Route.exists() then Route.calculate("loaded") end
        Log.info("player", { state = Snap.state() })
        if done then done() end
    end, function()
        Game.loading = false
        Game.tell("loadFailed")
    end)
end

local function savePrefs()
    if not (Route.dirty or Route.paceDirty) then return end
    local ok = Store.save("prefs", { { drive = Route.pace.drive, walk = Route.pace.walk, fuel = Vehicles.fuel, objective = Route.objective, avoidHighways = Route.avoidHighways, hud = Options.hud, plan = Route.plan, drafts = Route.Drafts.fromPrefs and Route.drafts or nil } })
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
local function saveSoon()
    if not Store.world or not Game.loaded or Work.busy("save") then return end
    local step, result = Memory.saveJob()
    saving = result
    Work.add("save", step, function()
        saving = nil
        savePrefs()
        -- Recent plans, in steps, when they changed: a crash loses at most a couple of minutes.
        if Route.Drafts.dirty and not Work.busy("draftsSave") then
            local dstep, dout = Store.saveJob("drafts", Route.Drafts.rows())
            Route.Drafts.dirty, draftsSaving = false, dout
            Work.add("draftsSave", dstep, function()
                draftsSaving = nil
                if not dout.ok then Route.Drafts.dirty = true return end
                if Route.Drafts.fromPrefs then Route.Drafts.fromPrefs = nil end
            end, function()
                draftsSaving = nil
                dout.stop()
                Route.Drafts.dirty = true
            end)
        end
        Log.debug("save", { why = "periodic", cells = result.written })
    end, function()
        saving = nil
        result.abandon()
    end)
    if (Memory.total > Memory.LIMIT + 200 or Util.count(Memory.vehicles) > Memory.OTHERS + 50) and not Work.busy("tidy") then Work.add("tidy", Memory.tidyJob()) end
end

local function stopSaving()
    if not saving then return end
    Work.cancel("save")
    saving.abandon()
    saving = nil
end

-- When the game saves or closes: everything, now.
function Game.save(why)
    if not Store.world or not Game.loaded then return end
    local began = getTimestampMs()
    stopSaving()
    stopDrafts()
    local cells = Memory.save()
    savePrefs()
    for _, k in ipairs(Game.KEPT) do
        if k.module.dirty and Store.save(k.name, k.module.rows()) then k.module.dirty = false end
    end
    -- Drafts now in their own file: prefs can let go of them from the next save on.
    if Route.Drafts.fromPrefs and not Route.Drafts.dirty then Route.Drafts.fromPrefs = nil end
    Store.stamp(getGameTime():getWorldAgeHours())
    Log.debug("save", { why = why, cells = cells, ms = getTimestampMs() - began })
end

-- Writes what the player made to a new file, after asking what to put in: names and
-- positions always; notes, tags, folders, hidden places and the searches behind
-- collections only if they say so, since a file can be passed on.
local IMPORT = "import.txt"
function Game.exportPlaces()
    local Ask = require "KnoxAtlas/ui/Ask"
    local name = string.format("export-%d.txt", getTimestamp())
    local function count(rows)
        local places, routes, collections = 0, 0, 0
        for _, r in ipairs(rows) do
            if r.t == "place" then places = places + 1 elseif r.t == "route" then routes = routes + 1 elseif r.t == "collection" then collections = collections + 1 end
        end
        return places, routes, collections
    end
    local function write(full)
        local rows = Places.exportRows(full)
        local ok = Store.writeFile(name, rows)
        Log.info("store", { what = "exported", ok = ok, rows = #rows, full = full })
        if ok then Game.told("exported", "Zomboid/Lua/KnoxAtlas/" .. name) else Game.tell("exportFailed") end
        return ok
    end
    local places, routes, collections = count(Places.exportRows(false))
    local all = count(Places.exportRows(true))
    Ask.choose("places.export", getText("UI_KnoxAtlas_exportAsk", tostring(places), tostring(routes), tostring(collections), tostring(all - places)),
        getText("UI_KnoxAtlas_exportPlain"), function() return write(false) end, getText("UI_KnoxAtlas_exportFull"), function() return write(true) end)
end

-- Reads Zomboid/Lua/KnoxAtlas/import.txt, says what it would add, and adds it on yes.
function Game.importPlaces()
    local Ask = require "KnoxAtlas/ui/Ask"
    local rows, why, unreadable = Store.readFile(IMPORT, 20000)
    local where = "Zomboid/Lua/KnoxAtlas/" .. IMPORT
    if not rows then
        local key = why == "missing" and "UI_KnoxAtlas_importMissing" or (why == "cut short" and "UI_KnoxAtlas_importCut" or "UI_KnoxAtlas_importTooLong")
        Ask.tell("places.import", getText(key, where))
        return
    end
    local plan = Places.importPlan(rows, unreadable)
    if plan.notOurs then Ask.tell("places.import", getText("UI_KnoxAtlas_importNotOurs")) return end
    if plan.newer then Ask.tell("places.import", getText("UI_KnoxAtlas_importNewer")) return end
    Ask.confirm("places.import", getText("UI_KnoxAtlas_importAsk", tostring(#plan.places), tostring(#plan.routes), tostring(#plan.collections), tostring(plan.already), tostring(plan.bad)), function()
        local ok = Places.importApply(plan)
        if not ok then Game.tell("saveFailed") end
        return ok
    end)
end

-- Puts the history of this world away and begins an empty one.
-- Snapshot packs among the active mods, with the copies kept of them and the player's
-- choices about them, as a job. A newer good pack is kept as the new copy.
function Game.packsJob(again)
    local Packs = require "KnoxAtlas/Packs"
    -- Read again, the choices made this session stay, saved or not.
    if not again then
        Packs.reset()
        Packs.applySettings(Store.load("sources"))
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
        load = function(id) return Store.loadJob("pack-" .. id) end,
    })
    return function()
        if not inner() then return false end
        for _, id in ipairs(Packs.list) do
            local p = Packs.providers[id]
            if p.save then
                p.save = nil
                local rows, encode = Packs.cacheRows(p)
                local step, out = Store.saveJob("pack-" .. id, rows, encode)
                Work.add("packSave", step, function()
                    Log.info("packs", { what = "kept", provider = id, version = p.manifest.version, places = p.cols.n, ok = out.ok })
                    -- Shown with the source: the next damaged pack has nothing newer to fall back on.
                    if not out.ok then p.keptFailed = true Packs.version = Packs.version + 1 end
                end, function() p.keptFailed = true end)
            end
        end
        Game.saveSources()
        return true
    end
end

-- What the index was built from: the game's version, KnoxAtlas's, and the active mods in
-- order. Compared with the last session's on load; what changed is logged and the player
-- told once, since saved searches and remembered "could be here" may mean other things.
function Game.manifest()
    return { game = tostring(getCore():getVersion()), atlas = KnoxAtlas.version, mods = table.concat(KnoxAtlas.activeMods(), ";") }
end

function Game.checkManifest()
    local now = Game.manifest()
    local before = (Store.load("manifest", function(row)
        return type(row.game) == "string" and type(row.atlas) == "string" and type(row.mods) == "string" and row or nil
    end) or {})[1]
    local changed = {}
    if before then
        for _, k in ipairs({ "game", "atlas", "mods" }) do if before[k] ~= now[k] then changed[#changed + 1] = k end end
    end
    if #changed > 0 then
        Log.info("manifest", { what = "changed since last session", changed = changed, before = before, now = now })
        if before.game ~= now.game or before.mods ~= now.mods then Game.tell("indexChanged") end
    end
    -- Written in the background: a first write creates files, which takes a while.
    if not before or #changed > 0 then
        local step, out = Store.saveJob("manifest", { now })
        Work.add("manifestSave", step, function() if not out.ok then Log.warn("manifest", { what = "not saved" }) end end)
    end
    return changed
end

-- Forgets what is kept of a source: its copy emptied, its choices dropped.
function Game.forgetSource(id)
    local Packs = require "KnoxAtlas/Packs"
    if Work.busy("packs") then
        Log.info("packs", { what = "not forgotten", provider = id, why = "packs are being read" })
        return false
    end
    -- The kept copy is emptied first; if that fails nothing else changes. A pack that was
    -- refused ("?mod") has no kept copy, and its name is no file name.
    local hasFile = string.find(id, "^[%w_%-%.]+$") ~= nil and Store.exists("pack-" .. id)
    if hasFile and not Store.save("pack-" .. id, {}) then
        Log.error("packs", { what = "not forgotten", provider = id, why = "its kept copy could not be written" })
        return false
    end
    Packs.forget(id)
    Work.now("packsIndex", Packs.reindexJob())
    local saved = Game.saveSources()
    Log.info("packs", { what = "forgotten", provider = id, file = hasFile, sources = saved })
    return saved
end

function Game.saveSources()
    local Packs = require "KnoxAtlas/Packs"
    return Store.save("sources", Packs.settingsRows())
end

-- Reads every pack again, as if the world had just been loaded.
function Game.reloadPacks()
    if not Game.loaded then return false end
    Work.add("packs", Game.packsJob(true), function()
        local Packs = require "KnoxAtlas/Packs"
        Game.told("sourcesReloaded", tostring(#Packs.list))
    end)
    return true
end

function Game.startOver()
    if not Game.loaded then return false end
    Game.save("starting over")
    if not Store.startOver(getGameTime():getWorldAgeHours()) then return false end
    -- Nothing begun in the old history may end in the new one.
    stopDrafts()
    for _, key in ipairs({ "survey", "tidy", "save", "select", "search", "route", "pickAll", "packs", "packSave" }) do Work.cancel(key) end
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

Route.env = { position = Game.position, driving = Game.driving, risk = Game.risk, later = function(step, done, failed) Work.now("route", step, done, failed) end,
    background = function(step, done, failed, key) Work.now(key or "routePreview", step, done, failed) end }
Trip.env = { now = function() return getTimestampMs() end, arrive = function() return Options.get("arrive") end, offMs = function() return Options.get("reroute") * 1000 end }

Snap.extra.route = function() return Route.summary() end
Snap.extra.trip = function()
    local v = Trip.view
    return v and { to = v.stop.name, remaining = Util.round(v.remaining), off = v.off, offBy = Util.round(v.offBy), turn = v.turn and v.turn.kind, turnIn = v.turnIn and Util.round(v.turnIn) }
end
Snap.extra.memory = function() return { containers = Memory.total, visit = Watch.visit and Watch.visit.key, inside = Watch.inside and Watch.inside.id } end
Snap.extra.index = function() return { ready = Game.ready, jobs = #Work.queue + #Work.front } end

-- A server sends its clock every ten seconds (GameTime.sendTimeSync), and the clock
-- helps decide which history belongs to the world.
local SETTLE_MS = 12000

function Game.start()
    Game.loadAt = getTimestampMs() + (isClient() and SETTLE_MS or 0)
    Game.loaded, Game.loading = false, false
    Game.buildIndex()
end

-- How many milliseconds of a frame jobs may use: about a fifth of however long frames
-- already take for something the player asked for (3 at 60 frames a second), and about
-- a twelfth for the rest (1).
local SHARE = { 24, 12, 6 } -- of a frame, for the background: low, normal, high
local function budgets()
    if Game.hurry and getTimestampMs() - Game.hurry < 500 then return 8, 8 end
    local frame = 1000 / math.max(getAverageFPS(), 1)
    return Util.clamp(math.floor(frame / 5), 3, 15), Util.clamp(math.floor(frame / SHARE[Options.get("budget")]), 1, 6)
end

local fast, slow, minute, autosave = 0, 0, 0, 0
function Game.tick()
    local now = getTimestampMs()
    if Game.loadAt and now >= Game.loadAt and Game.player() then
        Game.loadAt = nil
        minute, autosave = now, now
        Game.load()
    end
    Work.tick(budgets())
    if not Game.loaded then return end
    local player = Game.player()
    if not player then return end
    if now - fast >= 250 then
        fast = now
        Log.guard("trip", Trip.update, player:getX(), player:getY(), player:getZ())
        Log.guard("speed", Game.sampleSpeed, player, now)
        Log.guard("legs", Game.timeLegs, player, now)
        -- The minimap follows speed even with the world map closed.
        if Game.onFastTick then Log.guard("fast", Game.onFastTick) end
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
        -- Reminders that have come due, told once each, above the player's head.
        Log.guard("reminders", function()
            for _, r in ipairs(require("KnoxAtlas/Journal").due(getGameTime():getWorldAgeHours())) do
                Game.told("reminderDue", r.name)
                Log.info("reminder", { what = "due", name = r.name, x = r.x, y = r.y, due = r.due })
            end
        end)
    end
    if now - autosave >= 120000 then
        autosave = now
        Log.guard("save", saveSoon)
    end
end

return Game
