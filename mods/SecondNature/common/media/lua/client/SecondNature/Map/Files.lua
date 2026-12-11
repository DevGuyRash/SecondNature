-- Map's files: its rows in the world's `map` folder (Core/Data/Rows) and the plain files a player moves around.
-- The rows' functions are the core's (`Files.loadJob`, `saveJob`, `load`, `save`, `rowsJob`, `exists`, `refused`, `path`,
-- `ready`: see Core/Data/Rows); the plain files, `Zomboid/Lua/SecondNature/map/<name>` (exports and imports), are not the
-- module's own data: one copy, written once, ending with `#end`, through the game's file API directly:
--   Files.writeFile(name, rows, most)  a NEW file only, never over one there, read back and compared: whether it was written.
--                                      With a row limit, refuse "too long" before writing if the reader would drop a long line or reject the file.
--   Files.readFileJob(name, most)      step, out: `out.rows`, or `out.why` ("missing", "too long", "cut short"), and `out.bad`,
--                                      the count of lines that were not rows, in steps; a file is whole only when it ends with `#end`
--   Files.readFile(name, most)         the same run to its end now: rows, or nil and why, and the count of bad lines
--   Files.plainExists(name)            whether such a file is there
local Json = require "SecondNature/Core/Lang/Json"
local Rows = require "SecondNature/Core/Data/Rows"
local Store = require "SecondNature/Core/Data/Store"
local Work = require "SecondNature/Core/Runtime/Work"

-- The folder under the world key that holds this module's files.
local Files = Rows.at("map")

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

function Files.writeFile(name, rows, most)
    if most and #rows > most then return false, "too long" end
    local path = plainPath(name)
    if readLines(path, 0) then return false end
    local lines = {}
    for i, row in ipairs(rows) do
        local line = Json.encode(row)
        -- As readLine sees it: after escaping, without the newline.
        if most and #line > Files.LONGEST_LINE then return false, "too long" end
        lines[i] = line
    end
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

return Files
