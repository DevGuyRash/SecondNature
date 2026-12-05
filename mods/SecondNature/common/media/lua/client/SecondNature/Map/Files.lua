-- Map's files: JSON lines, one row per line, kept through Core/Data/Store (two checked copies, read back, damaged rows
-- kept) under the world's key (Core/Data/Owner), in a folder of this module: `<world key>/map/<name>`. Map's data belongs
-- to the world, not to a survivor. The core's row codec reads and writes a few lines a step through Runtime/Work.
--   Files.loadJob(name, accept)        step, out: `out.rows` is nil when there is no file, `out.damaged` says a row or a
--                                      copy was unusable; `accept(row, false, line)` gives the row to keep or nil
--   Files.saveJob(name, rows, encode, raw)  step, out: `out.ok`; `encode(row)` may give a different table to write; with
--                                      `raw` the rows are the lines already
--   Files.load / Files.save            the same, run to the end now
--   Files.rowsJob(parts, less)         rows made from tables in steps (a table is walked once, in its own step)
-- A name is nothing but letters, digits, `-` and `_`; the world key is unknown until Owner has settled it (`Files.ready()`).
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
function Files.path(name)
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

function Files.loadJob(name, accept)
    local out = { damaged = false }
    local path = Files.path(name)
    if not path then
        out.unknown = true
        return never, out
    end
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
    local step, inner = Store.saveJob(path, rows, codec(nil, encode, raw))
    out.stop = function() if inner.stop then inner.stop() end end
    return function()
        if not step() then return false end
        out.ok, out.error = inner.ok == true, inner.error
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
-- (Sort.job), so the order is the one Sort.sort(rows, less) gives when `less` is a total order, which a pair of keys makes of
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
