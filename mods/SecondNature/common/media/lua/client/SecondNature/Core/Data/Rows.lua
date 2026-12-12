-- Rows of the world's data: JSON lines, one row per line, kept through Core/Data/Store (two checked copies, read back, damaged
-- rows kept) under the world's key (Core/Data/Owner), in a folder of one module or service: `<world key>/<folder>/<name>`.
-- Data of this kind belongs to the world, not to a survivor. The row codec reads and writes a few lines a step through
-- Runtime/Work. `Rows.at(folder)` gives the one set of functions for a folder (the same table each time, so that every user of
-- a folder shares what it remembers about the files it read):
--   files.loadJob(name, accept)        step, out: `out.rows` is nil when there is no file, `out.damaged` says a row or a
--                                      copy was unusable. `accept(row, false, line)` gives the row to keep or nil,
--                                      or a validation step returning false until done, then true and the row or nil.
--   files.saveJob(name, rows, encode, raw)  step, out: `out.ok`; `encode(row)` may give a different table to write; with
--                                      `raw` the rows are the lines already
--   files.load / files.save            the same, run to the end now
--   files.rowsJob(parts, less)         rows made from tables in steps (a table is walked once, in its own step)
--   files.exists(name)                 whether a file of the world (or a shared one) has a copy on the disk
--   files.refused(name)                whether the Store will not write the file in this session
--   files.path(name), files.ready()    the Store path of a file (nil while the world is unknown), and whether the world is known
-- A name is letters, digits, `-`, `_` and `.` (never `..`: the Store refuses the path); the world key is unknown until Owner has
-- settled it. A name that starts with `shared/` is a file every world shares, under the Store folder. A file a newer version
-- wrote is never written over: its save fails with `out.error` and `out.readOnly`.
local Json = require "SecondNature/Core/Lang/Json"
local Owner = require "SecondNature/Core/Data/Owner"
local Store = require "SecondNature/Core/Data/Store"
local Sort = require "SecondNature/Core/Lang/Sort"
local Work = require "SecondNature/Core/Runtime/Work"

local Rows = { ROWS_STEP = 100 }
local folders = {}

local function build(folder)
    local Files = { ROWS_STEP = Rows.ROWS_STEP, FOLDER = folder }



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
            decodeRowJob = function(line)
                local decode, validate = Json.decoder(line), nil
                return function()
                    if validate then return validate() end
                    local done, value = decode(40)
                    if not done then return false end
                    if type(value) ~= "table" then return true, nil end
                    if accept then value = accept(value, false, line) end
                    if type(value) ~= "function" then return true, value end
                    validate = value
                    return false
                end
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
end

function Rows.at(folder)
    local files = folders[folder]
    if not files then
        files = build(folder)
        folders[folder] = files
    end
    return files
end

return Rows
