-- Loading what was kept for this world, and checking it against the game as it is now: the kept files, the places, the
-- container memory, the packs, the preferences, the manifest of mods, the world's own profile and the loot rules. A part of
-- the game adapter (Map/Game.lua): `install(Game)` puts its functions on it. Files are the module's own (Map/Files, over
-- the core Store, under the world's key); the world is known once `Files.ready()`.
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Work = require "SecondNature/Core/Runtime/Work"
local Owner = require "SecondNature/Core/Data/Owner"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Files = require "SecondNature/Map/Files"
local Options = require "SecondNature/Map/Options"
local Restock = require "SecondNature/Map/Restock"
local Revisit = require "SecondNature/Map/Revisit"
local Journal = require "SecondNature/Map/Journal"
local Others = require "SecondNature/Map/Others"
local Watched = require "SecondNature/Map/Watched"
local Sightings = require "SecondNature/Map/Sightings"
local Rounds = require "SecondNature/Map/Rounds"
local Places = require "SecondNature/Map/Places"
local Memory = require "SecondNature/Core/World/Memory"
local Route = require "SecondNature/Map/Route"
local Roads = require "SecondNature/Map/Roads"
local Vehicles = require "SecondNature/Map/Vehicles"

return function(Game)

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
        Journal.gap({ why = "world", since = math.min(Game.lastAge or now, now), at = now }, now, Options.get("journal"))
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
    { name = "journal", module = Journal,
        after = function(m)
            local now = getGameTime():getWorldAgeHours()
            journalProof = nil
            for _, e in ipairs(m.entries) do if not e.transient and (not journalProof or e.at > journalProof) then journalProof = e.at end end
            m.prune(now, Options.get("journal"))
            -- Time this client was not in the world, or the game ended without a save, is a gap.
            local gap = m.session(Game.lastAge, now, isClient())
            if gap then log:event("journal", { what = "gap since last session", why = gap.why, since = gap.since, now = now }) end
        end },
    { name = "revisit", module = Revisit },
    { name = "mechanics", module = Revisit.Mechanics },
    { name = "travel", module = require "SecondNature/Map/Travel" },
    -- The statistics of the estimate that counts road speed (Travel.Road).
    { name = "roadtravel", module = require("SecondNature/Map/Travel").Road },
    -- Fuel per tile on each class of road (Travel.RoadFuel).
    { name = "roadfuel", module = require("SecondNature/Map/Travel").RoadFuel },
    { name = "drafts", module = Route.Drafts },
    { name = "sightings", module = Sightings,
        after = function(m) m.prune(getGameTime():getWorldAgeHours(), Options.get("sightingLife")) end },
    { name = "access", module = require "SecondNature/Map/Access" },
    -- What the player asked to be told about when they see it (the watch list).
    { name = "watched", module = Watched },
    -- Where other players were seen; a file only a multiplayer world has.
    { name = "others", module = Others },
    -- After the journal and the others: what their stamps say they lack (Rounds) becomes a gap in each.
    -- Written with them and in the order the save rounds say, not by the loop that writes the rest.
    { name = "rounds", module = Rounds,
        after = function(m, out)
            local now = getGameTime():getWorldAgeHours()
            local mp = isClient()
            -- A torn copy beside a whole one (a crash in the write of the ledger) is not that: the whole copy is the ledger.
            if out and out.damaged and not (out.rows and out.rows[1]) then
                -- There was a ledger and a line of it cannot be read: nothing says what the files hold. Each is older than the
                -- memory from the newest hour its own rows prove, to now.
                m.lost({ journal = journalProof or 0, revisit = 0, others = mp and (Others.newest() or 0) or nil }, 0)
                log:error("save", { what = "the ledger of save rounds is lost; the files are taken as older than the memory", journal = journalProof })
            elseif not m.known then
                -- A world with no ledger yet (nothing was written whole before): every file is as whole as the memory.
                m.assume(now)
            end
            -- A clock found earlier than a file's stamp (a rollback): what is observed from now is on an earlier timeline
            -- than the one the stamp is on, so the file is whole only up to now. The ledger carries it from the next round.
            m.rollback(now)
            local stale = m.stale()
            for _, file in ipairs(stale) do
                -- From the hour its rows were taken to the later of now and the hour the memory was written up to
                -- (the clock may have gone back): what happened after the last write until the game ended is in no
                -- file either.
                local to = math.max(file.since, file.to or 0, now)
                if file.name == "journal" then
                    -- A memory written beyond a file is a gap of that file's round wherever it is in the journal: from where the
                    -- file was whole (never after now) to where the memory was written up to.
                    Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = string.format("file:journal:%d@%.4f", file.r, file.to or 0), since = math.min(file.since, now), at = to }, now, Options.get("journal"))
                elseif file.name == "others" and mp then
                    Others.loseSince(file.since, math.max(to, file.since + 1e-3))
                end
                -- Revisit counts that were not written are pairs not counted: less evidence, never a wrong one.
                log:warn("save", { what = "file older than the container memory; the span is a gap", file = file.name, since = file.since, to = to })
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
                -- Never after now (a clock found earlier than the ledger's hours: a rollback), so that a change found later
                -- overlaps the gap as before the rollback. One gap of the interrupted round wherever it is in the journal,
                -- widened to this span if it is there already.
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
-- a world back with. A file the core Store would not write over (a newer format, a copy it cannot keep) is
-- left alone by the saves: `Game.unwritable[name]`.
local function keptJob()
    local f, fileStep, fileOut = 1, nil, nil
    return function()
        local file = Game.KEPT[f]
        if not file then return true end
        if not fileStep then fileStep, fileOut = Files.loadJob(file.name, file.module.accept) end
        if fileStep() then
            if fileOut.readOnly or fileOut.error then
                Game.unwritable[file.name] = true
                if fileOut.readOnly then Game.readOnly = true end
            end
            file.module.load(fileOut.rows or {})
            if file.after then file.after(file.module, fileOut) end
            f, fileStep = f + 1, nil
        end
        return false
    end
end
Game.keptJob = keptJob

-- The preferences: the pace learned, the fuel use, the objective and the plan in hand.
local function applyPrefs(prefs)
    if type(prefs.drive) == "number" then Route.pace.plain = prefs.drive end
    if type(prefs.driveRoad) == "number" then Route.pace.drive = prefs.driveRoad end
    -- The prior the road pace starts as: how much of it is a guess, with no samples (1) to learned (0).
    Route.pace.prior = type(prefs.driveRoadPrior) == "number" and Num.clamp(prefs.driveRoadPrior, 0, 1) or 1
    if type(prefs.walk) == "number" then Route.pace.walk = prefs.walk end
    Vehicles.fuel = type(prefs.fuel) == "table" and prefs.fuel or {}
    Route.objective, Route.avoidHighways = prefs.objective or "fast", prefs.avoidHighways or false
    -- The turn rules a new plan starts with (Route.setTurns): none when never chosen; rules that cannot be read are
    -- not used, and said (the next save writes the rules in force, none).
    local turns, bad = Roads.checkTurns(prefs.turns)
    if not turns then log:event("prefs", { what = "turn rules not read", why = bad, turns = prefs.turns, using = "none" }) end
    Route.turns = turns or Roads.checkTurns(nil)
    Options.hud = prefs.hud
    Route.plan, Route.dirty = nil, false
    Route.resetUndo()
    if type(prefs.plan) == "table" and Places.aRoute(prefs.plan) and #prefs.plan.stops > 0 then
        Route.plan = prefs.plan
        Route.plan.vias, Route.plan.avoid = Route.plan.vias or {}, Route.plan.avoid or {}
        Route.plan.trip = Route.plan.trip or Route.newTrip()
        log:event("route", { what = "restored", route = Route.summary() })
    end
end

local function loader()
    local stage, step, out = "age", nil, nil
    return function()
        if stage == "age" then
            -- The world age the last session stamped: what lies between it and now was not seen.
            step, out = Files.loadJob("age", function(row) return Num.finite(row.age) and row or nil end)
            stage = "aged"
        elseif stage == "aged" then
            if step() then
                local row = out.rows and out.rows[1]
                Game.lastAge = row and row.age or nil
                stage, step = "options", nil
            end
        elseif stage == "options" then
            Options.loadWorld(Owner.world())
            if not Options.profilesLoaded then Options.loadProfiles() end
            stage = "manifest"
        elseif stage == "manifest" then
            Game.checkManifest()
            stage = "places"
        elseif stage == "places" then
            -- Saved places, a line a step.
            step = step or Places.loadJob()
            if step() then stage, step = "kept", nil end
        elseif stage == "kept" then
            -- The journal, revisits and travel statistics, each read a line a step, one after the
            -- other: read all at once they held up a frame on load.
            step = step or keptJob()
            if step() then stage, step = "memory", Memory.loadJob() end
        elseif stage == "memory" then
            if step() then stage, step = "packs", Game.packsJob() end
        elseif stage == "packs" then
            if step() then stage = "prefs" end
        else
            applyPrefs((Files.load("prefs") or {})[1] or {})
            Game.checkWorld("load")
            Game.checkRules("load")
            log:event("loaded", { places = #Places.list, routes = #Places.routes, containers = Memory.total, buildings = Tables.count(Memory.buildings), vehicles = Tables.count(Memory.vehicles) })
            return true
        end
        return false
    end
end

function Game.load(done)
    Game.loaded, Game.loading, Game.readOnly = false, true, false
    Game.unwritable = {}
    Work.now("map.load", loader(), function()
        Game.loaded, Game.loading = true, false
        if Memory.total > Memory.LIMIT then Work.add("map.tidy", Memory.tidyJob()) end
        if Game.readOnly then Game.tell("readOnly") end
        if Restock.verdict and Restock.verdict.state ~= "verified" then Game.tell("restockUnverified") end
        if Game.ready and Route.exists() then Route.calculate("loaded") end
        if done then done() end
    end, function()
        Game.loading = false
        Game.tell("loadFailed")
    end)
end

-- A mod's version folder as the manifest keeps it: without whatever leads to the mods folder it is in
-- (getVersionDir is absolute, so that part holds the home folder, and a Steam library's place). Kept:
-- "workshop/<item>/mods/<folder>/<version>" for one from the Workshop, "Zomboid/mods/..." for one in
-- the player's own mods folder, "mods/..." for any other mods folder (the game's own, a -cachedir), so a
-- mod read from another version folder, another Workshop item or a local copy is still a change. A
-- folder with no "mods" in it keeps its last two parts, cut by Log.redact.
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

-- What the index was built from: the game's version, this mod's, and the active mods in order. Compared with the last
-- session's on load; what changed is logged and the player told once, since saved searches and remembered "could be
-- here" may mean other things.
function Game.manifest()
    -- `mods` is the active mods in load order (getActivatedMods: what the game loaded, not what is
    -- subscribed); `layout` is each one's version folder (Game.modFolder) and version as the game resolved them.
    local layout, mods = {}, Game.activeMods()
    for _, id in ipairs(mods) do
        local info = getModInfoByID(id)
        layout[#layout + 1] = id .. ":" .. Game.modFolder(info and info:getVersionDir() or nil) .. ":" .. tostring(info and info:getModVersion() or "?")
    end
    local own = getModInfoByID("SecondNature")
    return { game = tostring(getCore():getVersion()), mod = tostring(own and own:getModVersion() or "?"), mods = table.concat(mods, ";"), layout = table.concat(layout, ";") }
end

-- What differs between the manifest of the last session and this one, as the names of the parts.
function Game.manifestChanges(before, now)
    local changed = {}
    if before then
        for _, k in ipairs({ "game", "mod", "mods", "layout" }) do
            if before[k] ~= nil and before[k] ~= now[k] then changed[#changed + 1] = k end
        end
    end
    return changed
end

function Game.checkManifest()
    local now = Game.manifest()
    local before = (Files.load("manifest", function(row)
        return type(row.game) == "string" and type(row.mod) == "string" and type(row.mods) == "string" and type(row.layout) == "string" and row or nil
    end) or {})[1]
    local changed = Game.manifestChanges(before, now)
    local tell = false
    -- This mod's own version changing is logged, not told.
    for _, k in ipairs(changed) do if k ~= "mod" then tell = true end end
    if #changed > 0 then
        log:event("manifest", { what = "changed since last session", changed = changed, before = before, now = now })
        if tell then Game.tell("indexChanged") end
    end
    -- Written in the background: a first write creates files, which takes a while.
    if not before or #changed > 0 then
        local step, out = Files.saveJob("manifest", { now })
        Work.add("map.manifestSave", step, function() if not out.ok then log:warn("manifest", { what = "not saved" }) end end)
    end
    return changed
end

end
