-- Map's files: JSON lines, one row per line, kept through Core/Data/Store (two checked copies, read back, damaged rows
-- kept) under the world's key (Core/Data/Owner), in a folder of this module: `<world key>/map/<name>`. Map's data belongs
-- to the world, not to a survivor. The core's row codec reads and writes a few lines a step through Runtime/Work.
--   Files.loadJob(name, accept)        step, out: `out.rows` is nil when there is no file, `out.damaged` says a row or a
--                                      copy was unusable; `accept(row, false, line)` gives the row to keep or nil
--   Files.saveJob(name, rows, encode, raw)  step, out: `out.ok`; `encode(row)` may give a different table to write; with
--                                      `raw` the rows are the lines already
--   Files.load / Files.save            the same, run to the end now
--   Files.rowsJob(parts, less)         rows made from tables in steps (a table is walked once, in its own step)
--   Files.exists(name)                 whether a file of the world (or a shared one) has a copy on the disk
-- The plain files a player moves around (exports and imports, `Zomboid/Lua/SecondNature/map/<name>`), not the module's own
-- data: one copy, written once, ending with `#end`, through the game's file API directly:
--   Files.writeFile(name, rows)        a NEW file only, never over one there, read back and compared: whether it was written
--   Files.readFileJob(name, most)      step, out: `out.rows`, or `out.why` ("missing", "too long", "cut short"), and `out.bad`,
--                                      the count of lines that were not rows, in steps; a file is whole only when it ends with `#end`
--   Files.readFile(name, most)         the same run to its end now: rows, or nil and why, and the count of bad lines
--   Files.plainExists(name)            whether such a file is there
-- A name is letters, digits, `-`, `_` and `.` (never `..`: the core Store refuses the path); the world key is unknown until Owner has settled it (`Files.ready()`).
-- A file a newer version wrote is never written over: its save fails with `out.error` and `out.readOnly`.
local Json = require "SecondNature/Map/Json"
local Owner = require "SecondNature/Core/Data/Owner"
local Store = require "SecondNature/Core/Data/Store"
local Sort = require "SecondNature/Core/Lang/Sort"
local Work = require "SecondNature/Core/Runtime/Work"

local Files = { ROWS_STEP = 100 }

-- The folder under the world key that holds this module's files.
Files.FOLDER = "map"

function Files.ready() return Owner.world() ~= nil end

-- The path the core Store is given for a file (nil while the world is unknown).
-- A file every world shares (the settings profiles): under the Store folder, not under a world key. A name that starts with
-- `shared/` is one, so the jobs below take it like any other.
function Files.sharedPath(name) return "shared/" .. Files.FOLDER .. "/" .. name end

function Files.path(name)
    if name:sub(1, 7) == "shared/" then return Files.sharedPath(name:sub(8)) end
    local world = Owner.world()
    if not world then return nil end
    return world .. "/" .. Files.FOLDER .. "/" .. name
end

local function codec(accept, encode, raw)
    return {
        encodeRow = function(row)
            if raw then return row end
            return Json.encode(encode and encode(row) or row)
        end,
        decodeRow = function(line)
            local value = Json.decode(line)
            if type(value) ~= "table" then return nil end
            if accept then return accept(value, false, line) end
            return value
        end,
    }
end

local function never() return true end

-- The accept function each file was last read with. The core Store looks at the copies it is about to write over with the
-- codec it is given, and keeps a row that codec refuses in the file of damaged rows; a save with no accept function of its own
-- would not know a refused row for one, and the next write would lose it.
local accepting = {}

-- Whether a file of the world has a copy on the disk.
function Files.exists(name)
    local path = Files.path(name)
    if not path then return false end
    for _, which in ipairs({ "a", "b" }) do
        local ok, reader = pcall(getFileReader, Store.root .. path .. "." .. which .. ".txt", false)
        if ok and reader then
            pcall(function() reader:close() end)
            return true
        end
    end
    return false
end

-- Whether the core Store will not write this file in this session: a newer version's copy is there, or damaged data it could
-- not keep (known once a load or a save found it out). What the module does not write again every round.
function Files.refused(name)
    local path = Files.path(name)
    return path ~= nil and (Store.readOnly[path] ~= nil or Store.blocked[path] ~= nil)
end

-- The plain files ----------------------------------------------------------------------------------------------------

Files.LONGEST_LINE = 20000
Files.MOST_ROWS = 10000
local END = "#end"

local function plainPath(name) return Store.root .. Files.FOLDER .. "/" .. name end

-- The lines of a plain file (at most `limit`, and one more when there are more): nil when there is no file, and whether the
-- last of them was the end marker (which is not among them).
local function readLines(path, limit)
    local ok, reader = pcall(getFileReader, path, false)
    if not ok or not reader then return nil end
    local lines, whole = {}, false
    while #lines <= limit + 1 do
        local okLine, line = pcall(function() return reader:readLine() end)
        if not okLine or line == nil then break end
        lines[#lines + 1] = line
    end
    pcall(function() reader:close() end)
    if lines[#lines] == END then
        lines[#lines] = nil
        whole = true
    end
    return lines, whole
end

function Files.plainExists(name)
    local ok, reader = pcall(getFileReader, plainPath(name), false)
    if ok and reader then
        pcall(function() reader:close() end)
        return true
    end
    return false
end

-- Reads a plain file in steps (`Files.ROWS_STEP` lines a step, fewer once a step has had its time): the lines first, then
-- each turned into its row. `out` then has `rows`, or `why` ("missing", "too long", "cut short") and, with the rows, `bad`: how
-- many lines were not rows. Nothing is made of a file that is too long, or without its end, past reading it.
function Files.readFileJob(name, most)
    most = most or Files.MOST_ROWS
    local out = {}
    local path = plainPath(name)
    local reader, lines, rows, bad, i, opened = nil, nil, nil, 0, 1, false
    local function done(rowsOut, why)
        out.rows, out.why, out.bad = rowsOut, why, why == nil and bad or nil
        return true
    end
    return function()
        if not opened then
            local ok, r = pcall(getFileReader, path, false)
            if not ok or not r then return done(nil, "missing") end
            reader, lines, opened = r, {}, true
            return false
        end
        local over = Work.slice(8)
        if rows == nil then
            local n = 0
            while n < Files.ROWS_STEP and #lines <= most + 1 do
                local okLine, line = pcall(function() return reader:readLine() end)
                if not okLine or line == nil then
                    pcall(function() reader:close() end)
                    reader = false
                    break
                end
                lines[#lines + 1] = line
                n = n + 1
                if over() then break end
            end
            if reader == false or #lines > most + 1 then
                if reader then pcall(function() reader:close() end) end
                if lines[#lines] ~= END then
                    if #lines > most then return done(nil, "too long") end
                    return done(nil, "cut short")
                end
                lines[#lines] = nil
                if #lines > most then return done(nil, "too long") end
                rows = {}
            end
            return false
        end
        local n = 0
        while i <= #lines and n < Files.ROWS_STEP do
            local line = lines[i]
            local value = #line <= Files.LONGEST_LINE and Json.decode(line) or nil
            if type(value) == "table" then rows[#rows + 1] = value else bad = bad + 1 end
            i, n = i + 1, n + 1
            if over() then break end
        end
        if i > #lines then return done(rows, nil) end
        return false
    end, out
end

-- The same, run to its end now: rows, or nil and why, and the count of lines that were not rows.
function Files.readFile(name, most)
    local step, out = Files.readFileJob(name, most)
    Work.finish(step)
    return out.rows, out.why, out.bad
end

function Files.writeFile(name, rows)
    local path = plainPath(name)
    if readLines(path, 0) then return false end
    local lines = {}
    for i, row in ipairs(rows) do lines[i] = Json.encode(row) end
    local ok, writer = pcall(getFileWriter, path, true, false)
    if not ok or not writer then return false end
    local wrote = pcall(function()
        for _, line in ipairs(lines) do writer:write(line .. "\n") end
        writer:write(END)
    end)
    pcall(function() writer:close() end)
    if not wrote then return false end
    -- The game's writer says nothing when the disk is full: read it back.
    local back, whole = readLines(path, #lines)
    if not back or not whole or #back ~= #lines then return false end
    for i = 1, #lines do
        if back[i] ~= lines[i] then return false end
    end
    return true
end

function Files.loadJob(name, accept)
    local out = { damaged = false }
    local path = Files.path(name)
    if not path then
        out.unknown = true
        return never, out
    end
    if accept then accepting[path] = accept end
    local step, inner = Store.loadJob(path, codec(accept))
    return function()
        if not step() then return false end
        local info = inner.info or {}
        out.rows = (not info.missing and inner.value ~= nil) and inner.value or nil
        out.damaged = (info.damaged or (info.bad or 0) > 0 or info.error ~= nil) and true or false
        out.info, out.error, out.readOnly = info, info.error, info.readOnly
        return true
    end, out
end

function Files.saveJob(name, rows, encode, raw)
    local out = { ok = false }
    local path = Files.path(name)
    if not path then
        out.error = "world unknown"
        return never, out
    end
    local step, inner = Store.saveJob(path, rows, codec(accepting[path], encode, raw))
    out.stop = function() if inner.stop then inner.stop() end end
    return function()
        if not step() then return false end
        out.ok, out.error = inner.ok == true, inner.error
        out.readOnly = Store.readOnly[path] ~= nil or nil
        out.blocked = Store.blocked[path] ~= nil or nil
        return true
    end, out
end

function Files.load(name, accept)
    local step, out = Files.loadJob(name, accept)
    Work.finish(step)
    return out.rows, out.damaged
end

function Files.save(name, rows, encode)
    local step, out = Files.saveJob(name, rows, encode)
    Work.finish(step)
    return out.ok
end

-- The rows of what a module keeps in tables, made in steps (a table of thousands made into rows and put in order in one
-- call is what a step must not be). Kahlua has no next(), so a table cannot be walked across steps: its keys are taken in
-- one step, the rows a few hundred at a step, and `less`, if there is one, puts them in order by a stable merge sort
-- (Sort.job), so the order is the one Sort.sort(rows, less, nil) gives when `less` is a total order, which a pair of keys makes of
-- it. A key whose value is let go before its turn, or that `make` answers nil for, is left out; what is added meanwhile is
-- not taken (the module marks itself to be written again).
--   parts: { { tbl = table, make = function(key, value) -> row or nil }, ... }, in the order of their rows before the sort
--   returns step, out; the step returns true when it is over and `out.rows` is then the rows
function Files.rowsJob(parts, less)
    local out, rows = {}, {}
    local part, keys, i = 1, nil, 1
    local phase = "rows"
    local sort
    return function()
        if phase == "rows" then
            local p = parts[part]
            if not p then
                if less and #rows > 1 then
                    sort = Sort.job(rows, less)
                    phase = "sort"
                    return false
                end
                out.rows = rows
                return true
            end
            if not keys then
                keys, i = {}, 1
                for k in pairs(p.tbl) do keys[#keys + 1] = k end
                return false
            end
            local over = Work.slice(8)
            local stop = math.min(#keys, i + Files.ROWS_STEP - 1)
            while i <= stop do
                local v = p.tbl[keys[i]]
                if v ~= nil then
                    local row = p.make(keys[i], v)
                    if row ~= nil then rows[#rows + 1] = row end
                end
                i = i + 1
                if over() then break end
            end
            if i > #keys then part, keys = part + 1, nil end
            return false
        end
        if sort(Sort.STEP, Work.slice(8)) then
            out.rows = rows
            return true
        end
        return false
    end, out
end

return Files
