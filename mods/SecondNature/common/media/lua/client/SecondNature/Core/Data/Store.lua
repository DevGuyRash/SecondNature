-- Files under Zomboid/Lua/SecondNature/. One engine, two codecs.
--
--   Store.load(path[, codec])              value (nil when there is none), info
--   Store.save(path, value[, codec])       true, or nil and why
--   Store.loadJob / Store.saveJob          the same as step functions for Runtime/Work: `step, out`; `out` holds the result
--                                          (`value`, `info` / `ok`, `error`) once the step has returned true, and
--                                          `out.stop()` lets go of open files when a job is given up half way
--   Store.queueLoad(path, codec, done) / Store.queueSave(path, value, codec, done)
--                                          run a job in the background through Work; `done(out)` at its end. A save queued
--                                          for a path replaces an unfinished one for the same path.
--   Store.tagged                           the tagged-value codec itself: encode(value), decode(body, sum), checksum(text)
--
-- A logical file `<path>` is two copies, `<path>.a.txt` and `<path>.b.txt`, written one at a time: a save goes to the copy
-- that is not the newest, so the newest whole copy is never the one at risk. A copy is
--   SN|<format>|<revision>|<lines>|<checksum or ->      header
--   <lines>                                             the body, one line each
--   #end                                                end marker
-- and is whole when its end marker is there, its line count is right and (tagged) its checksum matches. The newest whole
-- copy is used. Every write is read back and compared, because the game's writer says nothing when a disk is full.
-- A copy that cannot be used is kept in `<path>.damaged.txt` (then `.damaged2.txt` ... `.damaged50.txt`; 50 are kept, and
-- when those are full nothing is written over the file) before anything replaces it, unless the other copy is whole: an
-- interrupted write is then simply written over.
-- A copy whose format number is newer than Store.FORMAT was written by a newer Second Nature: it is never written over
-- (`Store.readOnly[path]`); a load still gives the older whole copy, if there is one.
--
-- Codecs. The default (nil or "tagged") stores a table of strings, numbers, booleans and tables, whole, as one line
-- (LootBox's tagged value format: strings with unusual bytes are hex, numbers keep 17 digits, tables are in key order).
-- A row codec is a table `{ encodeRow = function(row) -> line, decodeRow = function(line) -> row or nil }`: the value is an
-- array of rows, encoded and written a few lines per step. A line must have no line break and not be "#end". A line that
-- decodeRow does not accept is not lost: it is counted in `info.bad` and kept in a damaged file before the next save.
--
-- `info` of a load: `revision`; `missing` (no copy at all); `damaged` (a copy or a row was unusable; with a value it
-- says one was set aside or will be); `recovered` (the newest copy was unusable and the older one was used);
-- `readOnly` and `format` (a newer version's copy exists); `bad` (rows not accepted); `error` (a copy could not be read).
--
-- Built from LootBox's Store (two copies, revision, checksum, tagged codec, read-back, limits, the cache of what is on
-- disk) and KnoxAtlas's Store (rows written in steps, end marker, damaged lines set aside up to 50 times, read-only when
-- a newer format is found, a damaged set-aside that cannot be made blocks the file). KnoxAtlas's `.new` copy and its
-- `broken` flag are not needed: a half written copy is never whole, and the other one is the newest.
local Log = require "SecondNature/Core/Runtime/Log"
local Work = require "SecondNature/Core/Runtime/Work"
local Tables = require "SecondNature/Core/Lang/Tables"

local Store = { FORMAT = 1, root = "SecondNature/", readOnly = {}, blocked = {} }

-- Read at every use. `rowBytes` is the most a row file may hold in all; `chunk` the most lines a step reads or writes.
Store.limits = { bytes = 8 * 1024 * 1024, depth = 64, entries = 200000, rowBytes = 32 * 1024 * 1024 }
Store.chunk = 100
Store.damagedCopies = 50

local END = "#end"
local MAX_REVISION = 9007199254740990
local wide, character = pcall(string.char, 256)
local UNIT_WIDTH = wide and #character == 1 and character:byte() == 256 and 4 or 2

local log
local function logger()
    if not log then log = Log.module("core") end
    return log
end

-- path -> what is known of the newest whole copy this session: { which, revision, header, body, bad }
local known = {}
local hex = {}

-- The tagged codec -------------------------------------------------------------------------------------------------

local function checksum(value)
    local first, second = 1, 0
    for index = 1, #value do
        first = (first + value:byte(index)) % 65521
        second = (second + first) % 65521
    end
    return string.format("%08x", second * 65536 + first)
end

local function tooBig() error("Saved data exceeds the local storage limit") end

local function append(output, budget, part)
    budget.bytes = budget.bytes + #part
    if budget.bytes > Store.limits.bytes then tooBig() end
    output[#output + 1] = part
end

local function validKey(key)
    return type(key) == "string" or (type(key) == "number" and key >= 1 and key % 1 == 0)
end

local function encodeValue(value, output, visiting, depth, budget)
    local kind = type(value)
    if kind == "string" then
        if #value * UNIT_WIDTH > Store.limits.bytes - budget.bytes then tooBig() end
        if not value:find("[^ -~]") then append(output, budget, "r" .. #value .. ":" .. value); return end
        local parts, format = {}, UNIT_WIDTH == 4 and "%04x" or "%02x"
        for index = 1, #value do
            local unit = value:byte(index)
            if not hex[unit] then hex[unit] = string.format(format, unit) end
            parts[index] = hex[unit]
        end
        append(output, budget, (UNIT_WIDTH == 4 and "u" or "s") .. #value .. ":" .. table.concat(parts))
    elseif kind == "boolean" then
        append(output, budget, value and "y" or "n")
    elseif kind == "number" then
        if value ~= value or value == math.huge or value == -math.huge then error("Saved numbers must be finite") end
        append(output, budget, "d" .. string.format("%.17g", value) .. ";")
    elseif kind == "table" then
        if depth >= Store.limits.depth then error("Saved data is nested too deeply") end
        if visiting[value] then error("Saved data contains a table cycle") end
        visiting[value] = true
        local count = 0
        for key in pairs(value) do
            if not validKey(key) then error("Saved table keys must be strings or positive integers") end
            count = count + 1
        end
        budget.count = budget.count + count
        if budget.count > Store.limits.entries then error("Saved data has too many entries") end
        append(output, budget, "m" .. count .. ":")
        for _, key in ipairs(Tables.sortedKeys(value)) do
            encodeValue(key, output, visiting, depth + 1, budget)
            encodeValue(value[key], output, visiting, depth + 1, budget)
        end
        visiting[value] = nil
    else
        error("Saved data cannot contain " .. kind)
    end
end

-- The body of a table, or nil and why.
local function encodeBody(value)
    if type(value) ~= "table" then return nil, "Saved data must be a table" end
    local output = {}
    local ok, err = pcall(encodeValue, value, output, {}, 0, { count = 0, bytes = 0 })
    if not ok then return nil, tostring(err) end
    return table.concat(output)
end

-- The table a body holds, or nil and why. `sum` is the checksum the body must have (nil: not checked).
local function decodeBody(body, sum)
    if type(body) ~= "string" or #body > Store.limits.bytes then return nil, "Invalid saved data length" end
    if sum and checksum(body) ~= sum then return nil, "Saved data checksum does not match" end
    local position, entries = 1, 0
    local function natural(delimiter)
        local ending = body:find(delimiter, position, true)
        if not ending then error("Truncated saved data") end
        local text = body:sub(position, ending - 1)
        if not text:match("^%d+$") or #text > 10 then error("Invalid saved length") end
        local number = tonumber(text)
        if number > Store.limits.bytes then error("Saved length exceeds storage limit") end
        position = ending + 1
        return number
    end
    local function parse(depth)
        local tag = body:sub(position, position)
        position = position + 1
        if tag == "s" or tag == "u" then
            local width = tag == "u" and 4 or 2
            local length = natural(":") * width
            local text = body:sub(position, position + length - 1)
            if #text ~= length or text:find("[^%x]") then error("Invalid saved string") end
            position = position + length
            local parts = {}
            for index = 1, length, width do
                parts[#parts + 1] = string.char(tonumber(text:sub(index, index + width - 1), 16))
            end
            return table.concat(parts)
        elseif tag == "r" then
            local length = natural(":")
            local text = body:sub(position, position + length - 1)
            if #text ~= length then error("Invalid saved string") end
            position = position + length
            return text
        elseif tag == "y" then return true
        elseif tag == "n" then return false
        elseif tag == "d" then
            local ending = body:find(";", position, true)
            if not ending then error("Truncated saved number") end
            local text = body:sub(position, ending - 1)
            if #text > 32 or text:find("[^0-9%.%+%-eE]") then error("Invalid saved number") end
            local number = tonumber(text)
            if not number or number ~= number or number == math.huge or number == -math.huge then error("Invalid saved number") end
            position = ending + 1
            return number
        elseif tag == "m" then
            if depth >= Store.limits.depth then error("Saved data is nested too deeply") end
            local count, result = natural(":"), {}
            entries = entries + count
            if entries > Store.limits.entries then error("Saved data has too many entries") end
            for _ = 1, count do
                local key = parse(depth + 1)
                if not validKey(key) then error("Invalid saved table key") end
                if result[key] ~= nil then error("Duplicate saved table key") end
                result[key] = parse(depth + 1)
            end
            return result
        end
        error("Invalid saved data tag")
    end
    local ok, result = pcall(parse, 0)
    if not ok then return nil, tostring(result) end
    if position ~= #body + 1 then return nil, "Unexpected data after saved value" end
    if type(result) ~= "table" then return nil, "Saved data must be a table" end
    return result
end

Store.tagged = { encode = encodeBody, decode = decodeBody, checksum = checksum }

-- Copies on disk -----------------------------------------------------------------------------------------------------

local function validPath(path)
    return type(path) == "string" and #path > 0
        and path:match("^[%w_./%-]+$") ~= nil and path:sub(1, 1) ~= "/" and path:sub(-1) ~= "/"
        and not path:find("..", 1, true) and not path:find("//", 1, true)
end

local function fileName(path, which) return Store.root .. path .. "." .. which .. ".txt" end

local function num(value) return string.format("%.0f", value) end

local function headerOf(revision, count, sum)
    return "SN|" .. Store.FORMAT .. "|" .. num(revision) .. "|" .. num(count) .. "|" .. sum
end

local function parseHeader(text)
    local format = text:match("^SN|(%d+)|")
    if not format then return nil end
    format = tonumber(format)
    if format > Store.FORMAT then return { newer = format } end
    local revision, count, sum = text:match("^SN|%d+|(%d+)|(%d+)|([%x%-]+)$")
    if not revision or #revision > 16 or #count > 10 then return nil end
    revision, count = tonumber(revision), tonumber(count)
    if revision < 1 or revision > MAX_REVISION then return nil end
    return { revision = revision, count = count, sum = sum }
end

-- Reads a file a few lines a step: `step, out`; `out.lines` is then every line but the end marker (nil when there is no
-- file or it cannot be opened: `out.error` says which), `out.whole` whether the marker was there, `out.over` that the
-- file went past the limits and what is in `lines` is only its start.
local function reading(name, maxLines, maxBytes)
    local out, reader, lines, bytes = {}, nil, {}, 0
    out.stop = function()
        if reader then
            local r = reader
            reader = nil
            pcall(function() r:close() end)
        end
    end
    return function()
        if not reader then
            local ok, opened = pcall(getFileReader, name, false)
            if not ok then out.error = "Cannot open " .. name .. ": " .. tostring(opened); return true end
            if not opened then return true end
            reader = opened
            return false
        end
        local over = Work.slice(8)
        for _ = 1, Store.chunk do
            local ok, line = pcall(function() return reader:readLine() end)
            if not ok then
                out.error = "Cannot read " .. name .. ": " .. tostring(line)
                out.stop()
                out.lines = lines
                return true
            end
            if line == nil then
                out.stop()
                out.whole = lines[#lines] == END
                if out.whole then lines[#lines] = nil end
                out.lines = lines
                return true
            end
            line = tostring(line)
            lines[#lines + 1] = line
            bytes = bytes + #line + 1
            if #lines > maxLines or bytes > maxBytes then
                out.stop()
                out.over, out.lines = true, lines
                return true
            end
            if over() then return false end
        end
        return false
    end, out
end

-- Writes `header` (when there is one), `lines` and the end marker a few lines a step, then reads the file back and
-- compares it: `step, out`; `out.ok` once the step has returned true, else `out.error`.
local function writing(name, header, lines)
    local out = { ok = false }
    local total = #lines + (header and 1 or 0)
    local writer, written, back, backStep, k = nil, 0, nil, nil, 0
    local function at(n)
        if header then return n == 1 and header or lines[n - 1] end
        return lines[n]
    end
    out.stop = function()
        if writer then
            local w = writer
            writer = nil
            pcall(function() w:close() end)
        end
        if back then back.stop() end
    end
    local function fail(message)
        out.error = message
        out.stop()
        return true
    end
    return function()
        if backStep then
            if not backStep() then return false end
            local got = back.lines
            if not got or not back.whole or #got ~= total then return fail("Read-back of " .. name .. " does not match") end
            local over = Work.slice(64)
            while k < total do
                k = k + 1
                if got[k] ~= at(k) then return fail("Read-back of " .. name .. " does not match") end
                if over() then return false end
            end
            out.ok = true
            return true
        end
        if not writer then
            local ok, opened = pcall(getFileWriter, name, true, false)
            if not ok or not opened then return fail("Cannot open " .. name) end
            writer = opened
            return false
        end
        local parts, over = {}, Work.slice(8)
        while written < total and #parts < Store.chunk do
            written = written + 1
            parts[#parts + 1] = at(written) .. "\n"
            if over() then break end
        end
        if written >= total then parts[#parts + 1] = END end
        local ok, err = pcall(function() writer:write(table.concat(parts)) end)
        if not ok then return fail("Cannot write " .. name .. ": " .. tostring(err)) end
        if written >= total then
            local w = writer
            writer = nil
            local closed, closeError = pcall(function() w:close() end)
            if not closed then return fail("Cannot close " .. name .. ": " .. tostring(closeError)) end
            backStep, back = reading(name, total + 2, Store.limits.rowBytes + 1024)
        end
        return false
    end, out
end

-- What one copy turned out to be: `lines` and `revision` when whole, `damaged` (why) when it is there but not usable,
-- `newer` for a newer format, `missing`, or `error` when it could not be read.
local function analyse(which, read, codec)
    local slot = { which = which }
    if not read.lines then
        slot.missing = read.error == nil
        slot.error = read.error
        return slot
    end
    slot.raw = read.lines
    local head = parseHeader(read.lines[1] or "")
    if not head then slot.damaged = "no valid header"; return slot end
    if head.newer then slot.newer = head.newer; return slot end
    slot.revision, slot.count, slot.sum, slot.lines = head.revision, head.count, head.sum, read.lines
    if read.over then slot.damaged = "too large"
    elseif read.error then slot.damaged = read.error
    elseif not read.whole then slot.damaged = "no end marker"
    elseif #read.lines - 1 ~= head.count then slot.damaged = "line count differs"
    elseif codec.tagged and head.count ~= 1 then slot.damaged = "not one line"
    end
    if slot.damaged then slot.whole = false else slot.whole = true end
    return slot
end

-- A job built from phases ---------------------------------------------------------------------------------------------

-- Each phase is a function(state) that returns a step function, or nil to skip itself. The job is over when the phases
-- are used up, when one sets `state.error` or `state.done`, or when a step throws. `finish(state)` runs once at the end.
local function sequence(state, phases, finish)
    local index, step, ended = 1, nil, false
    local function over()
        ended = true
        state.stopper = nil
        finish(state)
        return true
    end
    local out = state.out
    out.stop = function()
        local stopper = state.stopper
        state.stopper = nil
        if stopper then stopper() end
    end
    return function()
        if ended then return true end
        local ok, result = pcall(function()
            if not step then
                if state.error or state.done then return over() end
                local make = phases[index]
                if not make then return over() end
                index = index + 1
                step = make(state)
                return false
            end
            if step() then step, state.stopper = nil, nil end
            return false
        end)
        if not ok then
            state.error = tostring(result)
            out.stop()
            return over()
        end
        return result
    end, out
end

local function codecOf(codec)
    if codec == nil or codec == "tagged" then return { tagged = true } end
    if type(codec) == "table" and type(codec.encodeRow) == "function" and type(codec.decodeRow) == "function" then return codec end
    return nil
end

local function limitsFor(state)
    if state.codec.tagged then return 4, Store.limits.bytes + 1024 end
    return Store.limits.entries + 4, Store.limits.rowBytes + 1024
end

local function readCopy(which)
    return function(state)
        if state.current then return nil end
        local lines, bytes = limitsFor(state)
        local step, read = reading(fileName(state.path, which), lines, bytes)
        state.stopper = read.stop
        return function()
            if not step() then return false end
            state.slots[which] = analyse(which, read, state.codec)
            return true
        end
    end
end

-- Which whole copies there are, newest first, and what else was found.
local function choose(state)
    if state.current then return nil end
    local a, b = state.slots.a, state.slots.b
    state.candidates = {}
    for _, slot in ipairs({ a, b }) do
        if slot.whole then state.candidates[#state.candidates + 1] = slot end
        if slot.newer then state.newer = math.max(state.newer or 0, slot.newer) end
        if slot.error then state.unreadable = slot.error end
    end
    if #state.candidates == 2 and b.revision > a.revision then state.candidates = { b, a } end
    return nil
end

-- The value of the newest copy that decodes; a copy that does not is damaged.
local function decoder(state)
    if state.current then return nil end
    local codec, candidates = state.codec, state.candidates
    local at, slot, i, rows, bad = 0, nil, 0, nil, nil
    local function adopt(value, badLines)
        state.current = { which = slot.which, revision = slot.revision, header = slot.lines[1], bad = badLines,
            value = value, body = codec.tagged and slot.lines[2] or nil }
    end
    return function()
        if not slot then
            at = at + 1
            slot = candidates[at]
            if not slot then return true end
            i, rows, bad = 0, {}, {}
            if codec.tagged then
                local value, err = decodeBody(slot.lines[2], slot.sum)
                if value then adopt(value, nil); return true end
                slot.damaged, slot.whole = err, false
                slot = nil
            end
            return false
        end
        local over = Work.slice(16)
        while i < slot.count do
            i = i + 1
            local line = slot.lines[i + 1]
            local ok, row = pcall(codec.decodeRow, line)
            if ok and row ~= nil then rows[#rows + 1] = row else bad[#bad + 1] = line end
            if over() then return false end
        end
        adopt(rows, #bad > 0 and bad or nil)
        return true
    end
end

local function damagedLines(state)
    local lines = {}
    if state.current then
        for _, line in ipairs(state.current.bad or {}) do lines[#lines + 1] = line end
    else
        for _, which in ipairs({ "a", "b" }) do
            local slot = state.slots[which]
            if slot and slot.damaged then
                for _, line in ipairs(slot.raw or {}) do lines[#lines + 1] = line end
            end
        end
    end
    return lines
end

local function asideName(path, n)
    return Store.root .. path .. ".damaged" .. (n == 1 and "" or tostring(n)) .. ".txt"
end

local function sameLines(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
end

-- Keeps what cannot be used where the player (or a later version) can get at it.
local function setAside(state)
    local lines = damagedLines(state)
    if #lines == 0 then return nil end
    local path, n, phase, step, sub = state.path, 1, "probe", nil, nil
    state.stopper = function() if sub then sub.stop() end end
    return function()
        if not step then
            if n > Store.damagedCopies then
                Store.blocked[path] = true
                state.error = "Damaged data in " .. path .. " cannot be kept: " .. Store.damagedCopies
                    .. " copies exist already; nothing will be written over it"
                return true
            end
            if phase == "probe" then
                step, sub = reading(asideName(path, n), #lines + 1, Store.limits.rowBytes + 1024)
            else
                step, sub = writing(asideName(path, n), nil, lines)
            end
            return false
        end
        if not step() then return false end
        step = nil
        if phase == "probe" then
            if not sub.lines and not sub.error then phase = "write"
            elseif sub.lines and sameLines(sub.lines, lines) then return true
            else n = n + 1 end
            return false
        end
        if not sub.ok then
            Store.blocked[path] = true
            state.error = "Damaged data in " .. path .. " could not be kept: " .. tostring(sub.error)
            return true
        end
        logger():warn("store.damaged", { file = path, lines = #lines, keptIn = asideName(path, n) })
        return true
    end
end

-- Load ------------------------------------------------------------------------------------------------------------------

local function loadResult(state)
    local path, info = state.path, {}
    local out = state.out
    if state.error then
        info.error = state.error
        out.info = info
        return
    end
    local a, b = state.slots.a, state.slots.b
    local current = state.current
    if state.newer then
        Store.readOnly[path] = state.newer
        info.readOnly, info.format = true, state.newer
        logger():warn("store.readonly", { file = path, format = state.newer, mine = Store.FORMAT })
    end
    if current then
        known[path] = current
        out.value = current.value
        info.revision = current.revision
        info.bad = current.bad and #current.bad or nil
        for _, slot in ipairs({ a, b }) do
            if slot.damaged then info.damaged, info.recovered = true, true end
        end
        if current.bad then info.damaged = true end
        if info.recovered then
            logger():warn("store.recovered", { file = path, revision = current.revision })
        end
    else
        known[path] = nil
        if state.unreadable then info.error = state.unreadable
        elseif a.damaged or b.damaged then
            info.damaged = true
            logger():warn("store.damaged", { file = path, a = a.damaged, b = b.damaged })
        elseif not state.newer then info.missing = true end
    end
    out.info = info
end

function Store.loadJob(path, codec)
    local state = { path = path, out = { stop = function() end }, slots = {} }
    state.codec = codecOf(codec)
    local out = state.out
    if not validPath(path) then
        out.info = { error = "Invalid local storage path" }
        return function() return true end, out
    end
    if not state.codec then
        out.info = { error = "Unknown codec" }
        return function() return true end, out
    end
    if type(getFileReader) ~= "function" then
        out.info = { error = "Native local file reading is unavailable" }
        return function() return true end, out
    end
    return sequence(state, { readCopy("a"), readCopy("b"), choose, decoder }, loadResult)
end

function Store.load(path, codec)
    local step, out = Store.loadJob(path, codec)
    Work.finish(step)
    return out.value, out.info
end

-- Save ------------------------------------------------------------------------------------------------------------------

local function encoder(state)
    local codec = state.codec
    if codec.tagged then
        return function()
            local body, err = encodeBody(state.value)
            if not body then state.error = err else state.lines, state.sum = { body }, checksum(body) end
            return true
        end
    end
    local rows = state.value
    if type(rows) ~= "table" then state.error = "Saved rows must be an array"; return nil end
    local n, lines, bytes, i = #rows, {}, 0, 0
    if n > Store.limits.entries then state.error = "Saved data has too many entries"; return nil end
    return function()
        local over = Work.slice(16)
        while i < n do
            i = i + 1
            local ok, line = pcall(codec.encodeRow, rows[i])
            if not ok or type(line) ~= "string" or line:find("[\r\n]") or line == END then
                state.error = "Row " .. i .. " cannot be encoded: " .. (ok and "not one line of text" or tostring(line))
                return true
            end
            lines[i] = line
            bytes = bytes + #line + 1
            if bytes > Store.limits.rowBytes then state.error = "Saved data exceeds the local storage limit"; return true end
            if over() then return false end
        end
        state.lines, state.sum = lines, "-"
        return true
    end
end

-- What is on disk is the copy already remembered, when its header still says so.
local function remembered(state)
    local current = known[state.path]
    if not current then return nil end
    local ok, line = pcall(function()
        local reader = getFileReader(fileName(state.path, current.which), false)
        if not reader then return nil end
        local first = reader:readLine()
        reader:close()
        return first
    end)
    if ok and line ~= nil and tostring(line) == current.header then state.current = current else known[state.path] = nil end
    return nil
end

local function guardNewer(state)
    if state.newer then
        Store.readOnly[state.path] = state.newer
        state.error = "Saved by a newer version (format " .. state.newer .. "); nothing will be written"
        logger():warn("store.readonly", { file = state.path, format = state.newer, mine = Store.FORMAT })
    elseif not state.current and state.unreadable then
        state.error = state.unreadable
    end
    return nil
end

-- Nothing to write when the newest copy already says the same.
local function unchanged(state)
    local current = state.current
    if current and current.body and state.lines and current.body == state.lines[1] and not current.bad then
        state.done, state.ok, state.skipped = true, true, true
    end
    return nil
end

local function write(state)
    local current = state.current
    local target = (current and current.which == "a") and "b" or "a"
    local revision = (current and current.revision) or 0
    if not current then
        for _, which in ipairs({ "a", "b" }) do
            local slot = state.slots[which]
            if slot and slot.revision then revision = math.max(revision, slot.revision) end
        end
    end
    revision = revision + 1
    if revision > MAX_REVISION then state.error = "Saved generation limit reached"; return nil end
    local header = headerOf(revision, #state.lines, state.sum)
    local step, sub = writing(fileName(state.path, target), header, state.lines)
    state.stopper = sub.stop
    return function()
        if not step() then return false end
        if not sub.ok then
            state.error = sub.error
            return true
        end
        known[state.path] = { which = target, revision = revision, header = header,
            body = state.codec.tagged and state.lines[1] or nil }
        state.ok, state.revision = true, revision
        return true
    end
end

local function saveResult(state)
    local out = state.out
    out.ok = state.ok == true
    if state.error then
        known[state.path] = nil
        out.ok, out.error = false, state.error
        logger():warn("store.failed", { file = state.path, error = state.error })
    elseif out.ok and not state.skipped then
        logger():detail("store.saved", { file = state.path, revision = state.revision, lines = state.lines and #state.lines })
    end
end

function Store.saveJob(path, value, codec)
    local state = { path = path, value = value, out = { stop = function() end }, slots = {} }
    state.codec = codecOf(codec)
    local out = state.out
    local function refuse(message)
        out.ok, out.error = false, message
        return function() return true end, out
    end
    if not validPath(path) then return refuse("Invalid local storage path") end
    if not state.codec then return refuse("Unknown codec") end
    if type(getFileReader) ~= "function" or type(getFileWriter) ~= "function" then
        return refuse("Native local file storage is unavailable")
    end
    if Store.readOnly[path] then
        return refuse("Saved by a newer version (format " .. Store.readOnly[path] .. "); nothing will be written")
    end
    if Store.blocked[path] then return refuse("Damaged data in " .. path .. " could not be kept; nothing will be written over it") end
    return sequence(state, { encoder, remembered, readCopy("a"), readCopy("b"), choose, decoder, guardNewer, unchanged,
        setAside, write }, saveResult)
end

function Store.save(path, value, codec)
    local step, out = Store.saveJob(path, value, codec)
    Work.finish(step)
    if out.ok then return true end
    return nil, out.error
end

-- In the background ---------------------------------------------------------------------------------------------------

function Store.queueLoad(path, codec, done)
    local step, out = Store.loadJob(path, codec)
    local name = "store:load:" .. tostring(path)
    Work.cancel(name)
    local function ended() if done then done(out) end end
    Work.add(name, step, ended, ended, out.stop)
    return out
end

function Store.queueSave(path, value, codec, done)
    local step, out = Store.saveJob(path, value, codec)
    local name = "store:save:" .. tostring(path)
    Work.cancel(name)
    local function ended() if done then done(out) end end
    Work.add(name, step, ended, ended, out.stop)
    return out
end

return Store
