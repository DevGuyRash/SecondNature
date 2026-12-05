-- Private files under Zomboid/Lua/KnoxAtlas/<world>/. A file is written twice,
-- first beside the old copy and then over it, and ends with a marker, so a crash
-- while saving loses at most the newest change. Reading and writing long files are jobs,
-- a row per step. Lines that cannot be read are set aside in a .damaged file before
-- anything is written over them.
local Json = require "KnoxAtlas/Json"
local Log = require "KnoxAtlas/Log"
local Util = require "KnoxAtlas/Util"
local Store = { root = "KnoxAtlas/", world = nil, FORMAT = 4, readOnly = false, broken = {}, blocked = {} }

local END = "#end"

-- Reads a file a piece at a time: step, and a table that then holds `lines` (nil when
-- there is no file) and whether it is `whole`, which takes the end marker.
local CHUNK = 100
local function reading(path)
    local out, reader, lines = {}, nil, {}
    out.stop = function()
        if reader then reader:close() end
        reader = nil
    end
    return function()
        if not reader then
            reader = getFileReader(path, false)
            return reader == nil
        end
        -- CHUNK lines at most, fewer once the step has had its time (a line of a cell of containers is a few kilobytes).
        local over = Util.slice(8)
        for _ = 1, CHUNK do
            local line = reader:readLine()
            if line == nil then
                out.stop()
                out.whole = lines[#lines] == END
                if out.whole then lines[#lines] = nil end
                out.lines = lines
                return true
            end
            lines[#lines + 1] = line
            if over() then return false end
        end
        return false
    end, out
end

local function finish(step, out)
    while not step() do end
    return out
end

local function readAll(path) return finish(reading(path)) end

local function readLines(path)
    local file = readAll(path)
    return file.whole and file.lines or nil
end

-- Writes a file a piece at a time and reads it back, because PrintWriter hides write
-- errors (a full disk, say): step, and a table that then holds `ok`.
local function writing(path, lines)
    local out, writer, i, check, back = { ok = false }, nil, 1, nil, nil
    -- The read-back: whether it is read, and how far it has been compared with what was written.
    local readDone, k, n = false, 1, 0
    out.stop = function()
        if writer then writer:close() end
        writer = nil
        if back then back.stop() end
    end
    return function()
        if check then
            if not readDone then
                if not check() then return false end
                readDone, k, n = true, 1, back.whole and #back.lines or -1
                if n ~= #lines then return true end
            end
            -- Compared a few hundred lines at a time at most: a file of thousands of lines is one pass of compares.
            local over = Util.slice(64)
            while k <= n do
                if back.lines[k] ~= lines[k] then return true end
                k = k + 1
                if over() then return false end
            end
            out.ok = true
            return true
        end
        if not writer then
            writer = getFileWriter(path, true, false)
            return writer == nil
        end
        -- CHUNK lines at most, fewer once the step has had its time.
        local over = Util.slice(8)
        for _ = 1, CHUNK do
            local line = lines[i]
            if not line then
                writer:write(END)
                out.stop()
                check, back = reading(path)
                return false
            end
            writer:write(line .. "\n")
            i = i + 1
            if over() then return false end
        end
        return false
    end, out
end

local function writeChecked(path, lines) return finish(writing(path, lines)).ok end

local function safe(s)
    return (string.gsub(tostring(s), "[^%w%-_]", "_"))
end

-- Identifies the save. In singleplayer an id is kept inside the save itself, so a
-- restored backup finds its history and a new world with an old name does not. The
-- game writes that only on a full save, so a copy is kept beside it: after a crash in
-- a world's first session it is the copy that still knows the id. On a server the
-- game's own folder name holds the address, port and a hash of the account.
function Store.worldKey()
    if isClient() then return safe("mp-" .. tostring(getWorld():getWorld())) end
    local data = ModData.getOrCreate("KnoxAtlas")
    local name = safe("sp-" .. tostring(getWorld():getWorld()))
    local copy = Store.root .. "ids/" .. name .. ".txt"
    local known = readLines(copy)
    if not data.world then
        data.world = not Store.newGame and known and known[1] or string.format("%d%04d", getTimestamp(), Util.random(10000))
    end
    -- Written only when it does not already say so: this runs before the world's format is
    -- known, and opening a file for writing empties it (an older version must write nothing).
    if not (known and known[1] == data.world) then writeChecked(copy, { data.world }) end
    return name .. "-" .. data.world
end

-- A file every world shares (the settings profiles) is named "shared/<name>" and kept outside any world's folder: a newer
-- version having written this world does not make it read-only, since it is not this world's.
local function shared(name) return string.sub(name, 1, 7) == "shared/" end
Store.shared = shared
local function path(name)
    if shared(name) then return Store.root .. name .. ".txt" end
    return Store.root .. Store.world .. "/" .. name .. ".txt"
end

-- Keeps unreadable lines where the player (or a later version) can get at them, and
-- says whether that worked. An earlier damaged copy is never written over.
local function setAside(name, lines)
    if #lines == 0 then return true end
    local at, n = path(name .. ".damaged"), 1
    while true do
        local there = readAll(at).lines
        if not there then break end
        -- Already kept.
        if table.concat(there, "\n") == table.concat(lines, "\n") then return true end
        n = n + 1
        if n > 50 then
            Log.error("store", { what = "damaged lines cannot be set aside: 50 copies of this file are kept already; nothing will be written over it", file = name, lines = #lines })
            return false
        end
        at = path(name .. ".damaged" .. tostring(n))
    end
    local ok = writeChecked(at, lines)
    Log.error("store", { what = "damaged lines set aside", file = name, lines = #lines, ok = ok })
    return ok
end

-- A file outside any world's folder (exports and imports), as JSON lines: the rows, or
-- nil and why. Rows that cannot be read are counted, not guessed.
-- A file outside any world's folder (exports and imports), as JSON lines: the rows, or
-- nil and why ("missing", "too long", "cut short"). A file without its end marker was
-- not written to the end and is not used; lines that cannot be read are counted.
local LONGEST_LINE = 20000
function Store.readFile(name, most)
    local file = readAll(Store.root .. name)
    if not file.lines then return nil, "missing" end
    if #file.lines > (most or 10000) then return nil, "too long" end
    if not file.whole then return nil, "cut short" end
    local rows, bad = {}, 0
    for _, line in ipairs(file.lines) do
        local value = #line <= LONGEST_LINE and Json.decode(line) or nil
        if type(value) == "table" then rows[#rows + 1] = value else bad = bad + 1 end
    end
    return rows, nil, bad
end

-- Writes a new file; never over one that is there. Returns whether it was written.
function Store.writeFile(name, rows)
    if readAll(Store.root .. name).lines then return false end
    local lines = {}
    for i, row in ipairs(rows) do lines[i] = Json.encode(row) end
    return writeChecked(Store.root .. name, lines)
end

function Store.exists(name)
    return readAll(path(name)).lines ~= nil or readAll(path(name .. ".new")).lines ~= nil
end

-- A list of JSON lines as a job: step, and a table that then holds `rows` (nil when
-- there is no file) and whether anything was `damaged`. `accept(row, false, line)` (the second argument is false, not
-- absent: Kahlua keeps a stale value for a parameter not passed; `line` is the text the row was read from) returns the row to
-- use, or nil for one that makes no sense; those are kept aside like unreadable lines.
function Store.loadJob(name, accept)
    local out = { damaged = false }
    local step, main = reading(path(name))
    local spareStep, spare = reading(path(name .. ".new"))
    local lines, used, i, bad, rows = nil, "main", 1, {}, {}
    local function keep(text)
        out.damaged = true
        -- Written by a newer version: rows this one cannot read are its, and stay where they
        -- are, since nothing is written over them.
        if Store.readOnly and not shared(name) then
            Store.blocked[name] = true
            Log.warn("store", { what = "rows not read, left where they are (newer version)", file = name, lines = #text })
            return
        end
        if not setAside(name, text) then Store.blocked[name] = true end
    end
    return function()
        if step then
            if step() then step = nil end
            if step == nil and main.whole then lines, spareStep = main.lines, nil end
            return false
        end
        if spareStep then
            if not spareStep() then return false end
            spareStep = nil
            if spare.whole then
                lines, used = spare.lines, "backup"
                -- The next save has to mend this one before it touches the good copy.
                Store.broken[name] = "main"
            elseif main.lines or spare.lines then
                -- Neither copy is complete. Each line stands alone, so whatever can
                -- still be read is used and the rest is kept.
                lines, used = main.lines or spare.lines, "partial"
                if spare.lines and #spare.lines > #lines then lines = spare.lines end
                keep(lines)
            end
            return false
        end
        if not lines then return true end
        local line = lines[i]
        if line then
            i = i + 1
            local value = Json.decode(line)
            if type(value) ~= "table" then value = nil
            elseif accept then value = accept(value, false, line) end
            if value ~= nil then rows[#rows + 1] = value elseif line ~= END then bad[#bad + 1] = line end
            return false
        end
        if #bad > 0 and not out.damaged then keep(bad) end
        out.rows = rows
        Log.info("store", { what = "loaded", file = name, rows = #rows, bad = #bad, copy = used })
        return true
    end, out
end

function Store.load(name, accept)
    local out = finish(Store.loadJob(name, accept))
    return out.rows, out.damaged
end

-- Writes rows as a job: step, and a table that then holds `ok`; its stop() lets go of
-- files when it is given up halfway. `encode(row)` may give a different table to store.
-- There are two copies. Store.broken says which of them cannot be trusted, from the moment
-- it is opened for writing until it has been read back, and that one is written first, so
-- the good one is never the one at risk.
function Store.saveJob(name, rows, encode, raw)
    -- `raw`: the rows are the lines already.
    local out, lines, stage, step, file = { ok = false }, raw and rows or {}, 0, nil, nil
    local which = nil
    out.stop = function() if file then file.stop() end end
    return function()
        -- Written by a newer version, or what is there could not be put safely aside.
        if (Store.readOnly and not shared(name)) or Store.blocked[name] then return true end
        if #lines < #rows then
            local row = rows[#lines + 1]
            lines[#lines + 1] = Json.encode(encode and encode(row) or row)
            return false
        end
        if not step then
            stage = stage + 1
            if stage == 1 then which = Store.broken[name] or "new" else which = which == "new" and "main" or "new" end
            Store.broken[name] = which
            step, file = writing(path(which == "new" and name .. ".new" or name), lines)
            return false
        end
        if not step() then return false end
        step = nil
        if not file.ok then
            Log.error("store", { what = "could not save", file = name, copy = which, rows = #rows })
            return true
        end
        Store.broken[name] = nil
        if stage == 1 then return false end
        out.ok = true
        Log.debug("store", { what = "saved", file = name, rows = #rows })
        return true
    end, out
end

function Store.save(name, rows, encode)
    return finish(Store.saveJob(name, rows, encode)).ok
end

-- The number by which the game itself decides that a server was reset and clears the
-- player's own map of it (GameClient.setResetID). nil when not on a server.
function Store.resetId()
    if not isClient() then return nil end
    local o = getServerOptions():getOptionByName("ResetID")
    local v = o and o:getValue()
    return v ~= nil and tostring(v) or nil
end

-- A wiped server keeps its address. A different reset number is a different world.
-- Failing that its clock is the tell: less than half the age it had is taken as a wipe
-- and gets a separate history, anything closer as a restored backup. A server wiped
-- without either changing cannot be told apart; Store.startOver is for that.
function Store.open(worldAgeHours)
    -- What is known of a shared file (a copy not to trust, a file whose unreadable lines could not be set aside) is not
    -- this world's, so it outlives the world being opened again (Start over opens it again without reading them again).
    local broken, blocked = {}, {}
    for name, v in pairs(Store.broken) do if shared(name) then broken[name] = v end end
    for name, v in pairs(Store.blocked) do if shared(name) then blocked[name] = v end end
    Store.readOnly, Store.broken, Store.blocked, Store.ledgerSeen = false, broken, blocked, nil
    local base = Store.worldKey()
    Store.world = base
    local meta = Store.load("world")
    meta = meta and meta[1]
    local generation = meta and meta.generation or 0
    local reset = Store.resetId()
    if meta and (meta.format or 1) > Store.FORMAT then
        Store.readOnly = true
        Log.error("store", { what = "saved by a newer version; nothing will be written", format = meta.format })
    end
    if isClient() and meta and not Store.readOnly then
        local why = nil
        if reset and meta.reset and reset ~= meta.reset then why = "reset number"
        elseif meta.age and worldAgeHours < meta.age - 24 and worldAgeHours < meta.age / 2 then why = "clock" end
        if why then
            generation = generation + 1
            Log.warn("store", { what = "world restarted", by = why, before = meta.age, now = worldAgeHours, generation = generation })
        end
    end
    Store.base, Store.generation, Store.reset = base, generation, reset
    -- Whether this history ever had a ledger of save rounds (Rounds), as the number of the history: one that is
    -- not there then was lost. (world.txt is shared by every history of a world.)
    Store.ledgerSeen = meta and meta.rounds ~= nil and meta.rounds == generation and generation or nil
    -- The world age this client last stamped on the world: what lies between it and now was not seen.
    -- A history that has just been begun anew has none.
    Store.lastAge = (generation == (meta and meta.generation or 0)) and meta and meta.age or nil
    -- A new history that is not on record would be taken for the old one next time.
    if not Store.stamp(worldAgeHours) and generation > (meta and meta.generation or 0) then
        Store.readOnly = true
        Log.error("store", { what = "could not begin a new history; nothing will be written" })
    end
    if generation > 0 then Store.world = base .. "-" .. tostring(generation) end
    -- On a server the folder name holds the address, which does not belong in a log.
    Log.info("store", { what = "open", world = not isClient() and Store.world or nil, generation = generation })
end

-- Puts this world's history away and begins an empty one. The old files stay.
function Store.startOver(worldAgeHours)
    if not Store.base or Store.readOnly then return false end
    Store.generation = Store.generation + 1
    local seen = Store.ledgerSeen
    Store.ledgerSeen = nil
    if not Store.stamp(worldAgeHours) then
        Store.generation, Store.ledgerSeen = Store.generation - 1, seen
        return false
    end
    Store.world = Store.base .. "-" .. tostring(Store.generation)
    Store.lastAge = nil
    Log.info("store", { what = "started over", generation = Store.generation })
    return true
end

-- The format a world is marked with: what its files may hold. Format 4 added what was seen of other
-- players (the "others" file, and the `others` of journal entries and remembered changes), which only
-- a multiplayer world ever has; a single player world holds nothing format 3 did not, and stays 3, so
-- an older KnoxAtlas goes on writing it.
Store.FORMAT_SP = 3
function Store.formatWritten() return isClient() and Store.FORMAT or Store.FORMAT_SP end

function Store.stamp(worldAgeHours)
    if not Store.base then return false end
    local active = Store.world
    Store.world = Store.base
    local ok = Store.save("world", { { age = worldAgeHours, generation = Store.generation, reset = Store.reset, format = Store.formatWritten(), rounds = Store.ledgerSeen } })
    Store.world = active
    return ok
end

return Store
