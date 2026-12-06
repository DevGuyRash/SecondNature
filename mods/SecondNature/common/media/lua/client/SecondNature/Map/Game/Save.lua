-- Saving what is kept for this world: the periodic save round, in steps, and the save when the game saves or closes,
-- and starting over. A part of the game adapter (Map/Game.lua): `install(Game)` puts its functions on it. Every file is
-- written through Map/Files (the core Store: two checked copies, read back), and every write runs in steps through Work.
-- The save of the game (Game.save) is the same round, run as one job at the front of the queue (Work.now, inside the frame's
-- budget); only a death and a disconnect finish it before they return (see Game.save).
--
-- A round writes the files made from what the container memory found (the sightings of other players, the journal's
-- entries and the revisit counts: Rounds.FILES), then the ledger that says which round each is whole in (Rounds), then
-- the files of what was learned that the container memory has no part in, then the container memory itself. The full
-- save (Game.save) and the periodic one (saveSoon, in steps) follow the same rule:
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
--     ledger and whole files can only say more is missing than is;
--   * a journal entry or a revisit count is made from a container's old baseline as the new one replaces it,
--     so the memory goes last: a crash between them keeps the entry and the old baseline, the same change is
--     found again, and Journal.add and Revisit.observe know it by container and baseline and enter or count it
--     once. The rows are taken at one moment and the memory written is the memory as it was at that moment
--     (Memory.cutBegin: a row is copied before it changes, and each part is cut when it is written): what was looked at since,
--     in a cell waiting or not, waits for the next round, with its entries. So what is on disk is one cut, the
--     memory never holds a baseline newer than the entries the rows hold, and none older than the one the newest
--     of them was made from.
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Work = require "SecondNature/Core/Runtime/Work"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Tables = require "SecondNature/Core/Lang/Tables"
local Files = require "SecondNature/Map/Files"
local Options = require "SecondNature/Map/Options"
local Memory = require "SecondNature/Core/World/Memory"
local Route = require "SecondNature/Map/Route"
local Vehicles = require "SecondNature/Map/Vehicles"
local Watched = require "SecondNature/Map/Watched"
local Watch = require "SecondNature/Map/Watch"
local Rounds = require "SecondNature/Map/Rounds"
local Places = require "SecondNature/Map/Places"

return function(Game)

-- Every periodic round is spread over frames.
local saving = nil
-- The drafts file being written in the background, so it can be let go of properly
-- (its writer closed) when the game saves everything at once or the world starts over.
local draftsSaving = nil
local derivedSaving = nil
local saveMemory
-- The save of the game being run (Game.save), until it has ended.
local full = nil
local FULL = "map.fullSave"

-- Starts one job of a round: on the Work queue, or, in a save of the game, in the list that save runs in order.
local function launch(run, name, step, done, failed)
    if run then run.pending[#run.pending + 1] = { name = name, step = step, done = done, failed = failed }
    else Work.routine(name, step, done, failed) end
end

local function stopDrafts()
    if not draftsSaving then return end
    Work.cancel("map.draftsSave")
    draftsSaving.stop()
    draftsSaving = nil
    Route.Drafts.dirty = true
end

local function stopDerived()
    if not derivedSaving then return end
    Work.cancel("map.derivedSave")
    derivedSaving.stop()
    derivedSaving = nil
end

local function stopSaving()
    if not saving then return end
    Work.cancel("map.save")
    saving.abandon()
    saving = nil
end

Game.DERIVED = Rounds.FILES

local function keptModule(name)
    for _, k in ipairs(Game.KEPT) do if k.name == name then return k.module end end
    return nil
end
-- What the rest of a full save does not write again: the round writes them, in its order.
local OWN = { rounds = true }
for _, name in ipairs(Rounds.FILES) do OWN[name] = true end

local function hour() return getGameTime():getWorldAgeHours() end

-- The world age this session reached, so that what lies between it and the next session's start is known not to have
-- been seen (Game.lastAge). A step job, or nothing to run.
local function ageJob() return Files.saveJob("age", { { age = hour() } }) end

local function savePrefs()
    if not (Route.dirty or Route.paceDirty) then return end
    local ok = Files.save("prefs", { { drive = Route.pace.plain, driveRoad = Route.pace.drive, driveRoadPrior = Route.pace.prior, walk = Route.pace.walk, fuel = Vehicles.fuel,
        objective = Route.objective, avoidHighways = Route.avoidHighways, turns = Route.turns, hud = Options.hud, plan = Route.plan } })
    if ok then Route.dirty, Route.paceDirty = false, false end
end

-- The list is the player's own choice and a few rows: written as soon as it changes, not left for the
-- next save of the game. Returns whether it is on disk (a world that is not loaded, or that this
-- version may not write, keeps it in memory until it can be).
function Game.saveWatched()
    if not Watched.dirty then return true end
    if not (Game.loaded and Files.ready()) then return false end
    if Files.save("watched", Watched.rows()) then
        Watched.dirty = false
        return true
    end
    return false
end

-- The files of what the player and the drives taught the mod that the container memory has no part in (the travel statistics, fuel by road
-- class, the sightings of the cells watched, the ways in), written by every round right after its own files and before its ledger: a crash then loses a
-- couple of minutes of them, not what was learned since the game last saved, and a crash among them is not one between the ledger that says the memory is begun
-- and the memory (a false gap, and the cut held longer). They are not in the ledger (no entry or count is made from a container's baseline for them, so no crash
-- point leaves one newer or older than the memory in a way that has to be said), and are written the way every file is (a copy beside the old one, read back, then the other;
-- none of it where the file is one the store would not write, which is left dirty and not asked again every round). The drafts have a routine of their own, and the watch list
-- is written by Game.saveWatched as soon as it changes, and by the round calling that same function when it is still dirty (one writer, synchronous: no snapshot that can be older than the list).
local function keptFiles(early)
    local list = {}
    for _, k in ipairs(Game.KEPT) do
        if (k.name == "mechanics") == early and not OWN[k.name] and k.name ~= "drafts" and k.name ~= "watched" and k.module.dirty and not Game.unwritable[k.name] and not Files.refused(k.name) then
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

-- Whether the memory may go after the round's records were tried: the ledger that says the round is begun is on disk
-- and read back, or nothing can be written (the store would not write over what it read), or the ledger is one this
-- session cannot write. Otherwise no cell is rewritten: with the old ledger saying the memory whole, a crash in the
-- memory's write would read as whole. That costs, for a ledger that never writes (a lock by a sync tool, a disk that reads
-- back wrong), every container looked at this session: none is saved, the files made from them still are, and a load finds
-- the containers as they were when it began, the changes found since found again. `holdMemory` says so.
local function mayWriteMemory(recorded) return recorded or Game.readOnly == true or Game.unwritable["rounds"] == true or Files.refused("rounds") end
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

-- One round's files and ledger, in steps, then the memory.
local function saveDerived(run)
    if not run and Work.busy("map.derivedSave") then return end
    -- What the round covers, taken at once, at this call: the number, the hour its rows are taken at (a change after it
    -- is in the next round's), the rows (a rowsJob takes what was counted in its first step, run here, and the rest of
    -- what it holds up to then in steps after), and the cut of the memory that waits (Memory.cutBegin): from here a row
    -- is copied before it changes, and the parts are turned into lines and written, one at a time, when the round gets
    -- to the memory, each as it is at this call.
    local round, takenAt = Rounds.next(), hour()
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
    local kept, ki, kstep, kout, keptWaits = nil, 1, nil, nil, {}
    local waits = {}
    -- Given up halfway (the full save, the world starting over, a fault): the files not written are kept to write.
    local function release()
        if out then out.stop() end
        if ledger then ledger.stop() end
        if kout then kout.stop() end
        frozen.stop()
        for j = i, #files do files[j].module.dirty = true end
        if not kept then for _, file in ipairs(earlyKept) do file.module.dirty = true end end
        if kept then for j = ki, #kept do kept[j].module.dirty = true end end
    end
    derivedSaving = { stop = release }
    launch(run, "map.derivedSave", function()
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
                step, out = Files.saveJob(file.name, file.rows)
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
                row = Rounds.row(round, stamped, memory, takenAt)
                ledgerStep, ledger = Files.saveJob("rounds", { row })
                return false
            end
            if not ledgerStep() then return false end
            if ledger.ok then
                Rounds.set(row)
                log:detail("save", { what = "round recorded", round = round, at = takenAt, whole = stampedList(stamped), memory = memory })
            end
            phase = "done"
            return false
        elseif phase == "kept" then
            if not kept then
                -- The watch list has one writer, Game.saveWatched, called here too so that a write that failed is tried again (it is called
                -- only when the list changes): synchronous, at most 50 rows, and always the list as it is now.
                if Watched.dirty then Game.saveWatched() end
                -- And the places a refused write left pending (Places.dirty): a few files, only when one did not reach the disk.
                Game.savePlaces()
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
            -- The mechanics carry a proof of the revisit counts: in a round whose revisit file was not written they would be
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
                kstep, kout = Files.saveJob(file.name, file.rows)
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
            if kout then kout.stop() end
            frozen.stop()
            log:warn("save", { what = "the memory was read again during a save round; the round is over", round = round })
            return
        end
        if #waits > 0 then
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
        saveMemory(frozen, memory and round or nil, run)
    end, function()
        derivedSaving = nil
        release()
    end)
end

-- `round` is the round whose ledger said the memory was about to be written (nil: none did); once the memory is on disk
-- to its last cell a second ledger says so (Rounds.finished), in the same job, a row a step.
saveMemory = function(frozen, round, run)
    if not run and Work.busy("map.save") then return end
    local memoryStep, result = Memory.saveJob(frozen)
    saving = result
    local doneStep, doneOut, doneRow = nil, nil, nil
    local function step()
        if not doneStep then
            if not memoryStep() then return false end
            if not (round and result.whole and Rounds.memory == round) then return true end
            doneRow = Rounds.finished()
            doneStep, doneOut = Files.saveJob("rounds", { doneRow })
            return false
        end
        if not doneStep() then return false end
        if doneOut.ok then
            Rounds.set(doneRow)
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
    launch(run, "map.save", step, function()
        saving = nil
        if run then run.cells = result.written end
        savePrefs()
        -- The world's age, so a crash after this loses at most a couple of minutes of what the
        -- journal takes to have been seen (not the whole session since it began).
        local astep = ageJob()
        launch(run, "map.age", astep)
        -- Recent plans, in steps, when they changed: a crash loses at most a couple of minutes.
        if Route.Drafts.dirty and not Work.busy("map.draftsSave") then
            local dstep, dout = Files.saveJob("drafts", Route.Drafts.rows())
            Route.Drafts.dirty, draftsSaving = false, dout
            launch(run, "map.draftsSave", dstep, function()
                draftsSaving = nil
                if not dout.ok then Route.Drafts.dirty = true end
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
    if (Memory.total > Memory.LIMIT + 200 or Tables.count(Memory.vehicles) > Memory.OTHERS + 50) and not Work.busy("map.tidy") then Work.add("map.tidy", Memory.tidyJob()) end
end

local function saveSoon()
    if not Files.ready() or not Game.loaded or Work.busy("map.save") or Work.busy("map.derivedSave") or full then return end
    saveDerived(nil)
end

-- The periodic save, as the tick calls it every couple of minutes.
Game.saveSoon = function() return saveSoon() end

-- What the places file holds back (a write that was refused) is written again by the round that finds it pending, as the
-- watch list is: one writer, whole files, a few rows a place. Nothing is tried while the world is not loaded.
function Game.savePlaces()
    if not Places.dirty then return true end
    if not (Game.loaded and Files.ready()) then return false end
    local ok = Places.save()
    if not ok then log:warn("save", { what = "places not written; they are written again with the next round" }) end
    return ok
end

-- The saves that cannot wait for frames: a death and a disconnect (the game may close at once). They run the same round to its
-- end before returning. What that writes is bounded by what changed since the last round (a round every couple of minutes,
-- Game.tick): the cells in Memory.dirtyCells with the cells' names, buildings and vehicles when those changed, the kept files
-- marked dirty, the ledger, the preferences and the age. Never more than the cells touched since, so a session that has made
-- no round yet writes every cell it touched.
Game.SYNC_SAVES = { death = true, disconnected = true }

-- When the game saves or closes: what is waiting, by the rule above, as one job. Returns the run: `run.finished` once it has
-- ended, `run.step` (a step function: Work.finish(run.step) runs it to its end), `run.cells`. The save of the game
-- (`why` "game saved") runs as Work.now(FULL): the front of the queue, within Work.tick's frame budget, so it ends some frames
-- after the call. A death and a disconnect (Game.SYNC_SAVES) are finished before this returns. A second call while one is
-- running returns it (a death while a save of the game is running finishes it now). Returns nil when the world is not ready.
function Game.save(why)
    if not Files.ready() or not Game.loaded then return nil end
    local sync = Game.SYNC_SAVES[why] == true
    if full and not full.finished then
        if sync then
            Work.cancel(FULL)
            Work.finish(full.step)
        end
        return full
    end
    stopSaving()
    stopDrafts()
    stopDerived()
    local run = { pending = {}, why = why, finished = false, began = Clock.wallMs(), cells = 0 }
    -- One step of the next job of the save, whole jobs in order; the end of one may add jobs (the memory after the files).
    run.step = function()
        local job = run.pending[1]
        if not job then
            run.finished = true
            if full == run then full = nil end
            log:detail("save", { why = why, cells = run.cells, ms = Clock.wallMs() - run.began })
            return true
        end
        local ran, finished = false, false
        Log.guard("map.save", function()
            finished = job.step()
            ran = true
        end)
        if not ran then
            table.remove(run.pending, 1)
            if job.failed then Log.guard("map.save", job.failed) end
        elseif finished then
            table.remove(run.pending, 1)
            if job.done then Log.guard("map.save", job.done) end
        end
        return false
    end
    full = run
    -- (The places a refused write left pending are written by the round itself, in its `kept` phase.)
    saveDerived(run)
    if sync then
        Work.finish(run.step)
    else
        Work.now(FULL, run.step)
    end
    return run
end

-- Forgets this world's Map data and writes it empty: the places, routes and collections, the container memory, the
-- journal, the revisits, the travel statistics, the sightings, the watch list, the ledger and the preferences. What the
-- game is (packs, the mods' manifest, the settings) is not history and stays. There is no new generation: the world's
-- files are written empty, then read again as on a load. `names` are the files the other parts of the module keep that no
-- KEPT entry names (Places, Memory); a cell file the memory names is emptied as well, so none is found by a later load.
local EMPTIED = { "ids", "places", "routes", "collections", "trips", "searches", "folders", "buildings", "vehicles", "cells", "prefs", "age" }
function Game.startOver()
    if not Game.loaded or not Files.ready() then return false end
    if full then
        Work.cancel(FULL)
        full = nil
    end
    stopSaving()
    stopDrafts()
    stopDerived()
    for _, key in ipairs({ "survey", "map.tidy", "map.save", "select", "search", "route", "pickAll", "packs", "map.packSave", "access" }) do Work.cancel(key) end
    local names = {}
    for _, name in ipairs(EMPTIED) do names[#names + 1] = name end
    for _, k in ipairs(Game.KEPT) do names[#names + 1] = k.name end
    for cell in pairs(Memory.cellNames or {}) do names[#names + 1] = "seen-" .. tostring(cell) end
    -- The new history is looked at at once, not when the old look's AGAIN_MS is up.
    Game.lastLook = {}
    if Game.onStartOver then Game.onStartOver() end
    for _, k in ipairs(Game.KEPT) do k.module.reset() end
    Rounds.reset()
    Watch.reset()
    Memory.reset()
    Route.clear()
    Route.resetUndo()
    -- Clearing kept the old world's plan as a recent plan: not in the new history.
    Route.Drafts.reset()
    Game.lastAge = nil
    Game.loaded = false
    local i, step, out, failed = 1, nil, nil, 0
    Work.now("map.startOver", function()
        local name = names[i]
        if not name then return true end
        if not step then step, out = Files.saveJob(name, {}) return false end
        if not step() then return false end
        if not out.ok then failed = failed + 1 end
        step, out, i = nil, nil, i + 1
        return false
    end, function()
        log:event("start.over", { what = "this world's map data emptied", files = #names, failed = failed })
        Game.load()
        Game.told("startedOver")
    end, function()
        log:warn("start.over", { what = "emptying this world's map data failed", at = names[i] })
        Game.load()
    end)
    return true
end

end
