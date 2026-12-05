-- Streets from every loaded map, read in steps for the road network (Game/Build runs it as the "streets" job).
-- A part of the game adapter (Map/Game.lua): it knows the engine's street files; nothing else does.
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Work = require "SecondNature/Core/Runtime/Work"
local Clock = require "SecondNature/Core/Runtime/Clock"

local Streets = {}

-- Streets from every loaded map, mod maps included, as the game's own map reads them. The engine's call for it (WorldMap.addStreetData,
-- which parses the whole file: 93 to 104 ms in one call in the game, lab batch 3, against the 2 ms a step should take; javap, 42.22.2)
-- cannot be split. It keeps what it parsed (WorldMapStreets.s_fileNameToData, by file), so a second read of a file is a lookup, but Lua
-- cannot ask whether a file was read already, and at load the player's own map has not been opened (ISWorldMap reads the same files
-- when it first is), so the first read is the whole parse. So the file is read here, a few tags a step, by StreetsXml, which
-- follows the engine's parser field for field (getGameFilesInput gives the file the engine would read: the lookup that finds a mod's map;
-- it is a DataInputStream over an unbuffered file, so a byte is a system call there: not timed in the game).
-- A line is read with one call (readLine), whose cost is its length, so the first line is read a byte at a time, 256 bytes a step, and a file
-- whose first line is over 1,024 bytes (a minified file), that is over 4 MiB (available), or that has a line over 4,096 bytes later, is read by the
-- engine, with the file named in the log. (A long line after a short first line is still one call for that line: not bounded, not measured.)
-- The engine reads a file, as it did before, wherever this cannot: no stream for it, anything that is not the one shape the game's own file has
-- (StreetsXml is strict: its header says the shape; it does not say what is wrong with a file, the engine does), an error from the stream (it is a
-- static one shared with every mod that reads a file: another mod's endFileInput() closes it), a file over those bounds. That read is the old one in steps of its own, one call that can take long to a step (the map object, its
-- interface, the streets interface, the editor's, the file's streets read, the editor's copy and their count; then 16 points of a street a step).
-- The first use of an engine call can cost far more than the next (lab batch 7: the busiest step was 9 to 11 ms in cold loads, 2 ms warm), and no code of the mod
-- can split a call, so each is alone in its step: the file is opened (stage open), its size asked (size), one byte of its first line read (probe1), then up to
-- Streets.PROBE of them a step (probe), one line (lines1), then up to Streets.TAGS lines a step (lines). The probe and the lines also end when 1 ms has
-- passed (Work.slice). Not timed in the game since.
-- A cancelled job closes the stream it holds. Each stage's time is in the log ("streets", what "read": the ms of each stage and the slowest
-- step), and a step over 10 ms is said as it happens, so that the next game log names the slow one.
Streets.POINTS = 16
-- Tags and lines a step of reading a file reads, bytes of the first line a step, the longest first line, line and file.
Streets.TAGS = 20
Streets.PROBE = 256
Streets.FIRST_LINE = 1024
Streets.LINE = 4096
Streets.FILE = 4 * 1024 * 1024

local function streetReader(raw)
    local StreetsXml = require "SecondNature/Map/StreetsXml"
    local ui, v3, api, editor, dirs, d, i, count = nil, nil, nil, nil, nil, 0, 0, 0
    local file, stage = nil, "dirs"
    -- The street being copied from the engine's editor: its handle, how many points it has and the ones copied.
    local street, n, p, pts = nil, 0, 0, nil
    -- The file being read here: its stream, its parser, how many streets were in `raw` before it, and the bytes of its first line so far.
    local stream, parser, before, first = nil, nil, 0, nil
    local times, counts, own, engine, slow, fallbacks = {}, {}, 0, 0, nil, {}
    local function clock() return Clock.wallMs() end
    local function closeStream()
        if stream then pcall(stream.close, stream) end
        stream = nil
    end
    local function drop(why)
        -- Nothing of this file is kept: the engine reads it whole instead.
        log:event("streets", { what = "read by the engine", file = file, why = why })
        fallbacks[#fallbacks + 1] = tostring(file)
        for k = #raw, before + 1, -1 do raw[k] = nil end
        closeStream()
        parser, first, stage = nil, nil, "engine"
    end
    -- Up to Streets.TAGS lines a step, each given to the parser on its own (it is strict: whatever is not the shape of the game's own file it gives
    -- up on, and the engine reads the file). An error from the stream (another mod's endFileInput() closes the one shared static stream) is the same.
    -- A line is the unit and the clock is looked at after each one: a line of the real file is read a byte at a time from an
    -- unbuffered stream (a call into the game for each), so looking at every 4th was up to three lines past the millisecond, which
    -- was a step of 2 ms in 37 of 452 in lab batch 8 (a step then took 1.05 ms on average).
    local function lines(budget)
        local over = Work.slice(1)
        local ok, why = pcall(function()
            while budget > 0 and not parser.fallback do
                local text = stream:readLine()
                budget = budget - 1
                if text == nil then
                    parser:finish()
                    if not parser.fallback then
                        closeStream()
                        parser, stage, own = nil, "next", own + 1
                    end
                    return
                end
                if #text > Streets.LINE then
                    parser:giveUp("a line of " .. #text .. " bytes (over " .. Streets.LINE .. ")")
                    return
                end
                parser:line(text)
                if over() then return end
            end
        end)
        if not ok then drop("the stream failed: " .. tostring(why))
        elseif parser and parser.fallback then drop(parser.why or "text it cannot read as the engine would")
        elseif parser and stage == "lines1" then stage = "lines" end
    end
    -- The first line, a byte at a time (the stream is not buffered): up to Streets.PROBE bytes a step, Streets.FIRST_LINE in all.
    local function probe(budget)
        local over = Work.slice(16)
        local ok, why = pcall(function()
            first = first or {}
            for _ = 1, budget do
                local byte = stream:read()
                if byte == nil or byte < 0 or byte == 10 then
                    parser:line(table.concat(first))
                    first = nil
                    stage = "lines1"
                    return
                end
                if byte > 127 then
                    parser:giveUp("a byte above 127 (UTF-8 or a byte order mark)")
                    return
                end
                first[#first + 1] = string.char(byte)
                if #first > Streets.FIRST_LINE then
                    parser:giveUp("a first line over " .. Streets.FIRST_LINE .. " bytes (a file with no line breaks)")
                    return
                end
                if over() then return end
            end
        end)
        if not ok then drop("the stream failed: " .. tostring(why))
        elseif parser.fallback then drop(parser.why)
        elseif stage == "probe1" then stage = "probe" end
    end
    local function step()
        if street then
            local last = math.min(n, p + Streets.POINTS)
            while p < last do
                pts[#pts + 1] = street:getPointX(p)
                pts[#pts + 1] = street:getPointY(p)
                p = p + 1
            end
            if p >= n then
                raw[#raw + 1] = { name = street:getTranslatedText(), width = street:getWidth(), pts = pts, map = d }
                street, pts = nil, nil
            end
            return false
        end
        if stage == "lines" then lines(Streets.TAGS)
        elseif stage == "lines1" then lines(1)
        elseif stage == "probe" then probe(Streets.PROBE)
        elseif stage == "probe1" then probe(1)
        elseif stage == "dirs" then dirs, stage = getLotDirectories(), "next" raw.maps = {}
        elseif stage == "open" then
            local ok, opened = pcall(getGameFilesInput, file)
            if ok and opened then
                before, stream = #raw, opened
                stage = "size"
            else
                log:event("streets", { what = "read by the engine", file = file, why = ok and "no stream for the file" or tostring(opened) })
                fallbacks[#fallbacks + 1] = tostring(file)
                stage = "engine"
            end
        elseif stage == "size" then
            -- The size of the file, to say no to one too large to be what this is for.
            local size = select(2, pcall(stream.available, stream))
            if type(size) == "number" and size > Streets.FILE then
                stage = "engine"
                log:event("streets", { what = "read by the engine", file = file, why = "a file of " .. size .. " bytes (over " .. Streets.FILE .. ")" })
                fallbacks[#fallbacks + 1] = tostring(file)
                closeStream()
            else
                parser = StreetsXml.new(function(name, width, points) raw[#raw + 1] = { name = getText(name), width = width, pts = points, map = d } end)
                stage = "probe1"
            end
        elseif stage == "engine" then stage, engine = editor and "add" or "map", engine + 1
        elseif stage == "map" then ui, stage = UIWorldMap.new({}), "v3"
        elseif stage == "v3" then v3, stage = ui:getAPIv3(), "api"
        elseif stage == "api" then api, stage = v3:getStreetsAPI(), "editor"
        elseif stage == "editor" then editor, stage = api:getEditorAPI(), "add"
        elseif stage == "add" then api:addStreetData(file) stage = "set"
        elseif stage == "set" then editor:setStreetData(file) stage = "count"
        elseif stage == "count" then count, i, stage = editor:getStreetCount(), 0, "copy"
        elseif stage == "copy" and i < count then
            street = editor:getStreetByIndex(i)
            i = i + 1
            n, p, pts = street:getNumPoints(), 0, {}
        elseif stage == "next" or stage == "copy" then
            if d >= dirs:size() then return true end
            local directory = dirs:get(d)
            d = d + 1
            raw.maps[d] = directory
            file = "media/maps/" .. directory .. "/streets.xml"
            stage = fileExists(file) and "open" or "next"
        end
        return false
    end
    local ended = false
    -- "read" when it ended (or failed), "cancelled" when the job was stopped before it did: the ms and steps are of what was done.
    local function report(what)
        if ended then return end
        ended = true
        log:event("streets", { what = what or "read", streets = #raw, filesHere = own, filesByEngine = engine, byEngine = fallbacks, ms = times, steps = counts, slowest = slow })
    end
    local function stop()
        closeStream()
        stream, parser = nil, nil
        report("cancelled")
    end
    return function()
        local was = street and "copy" or stage
        local from = clock()
        local ok, done = pcall(step)
        local spent = clock() - from
        times[was], counts[was] = (times[was] or 0) + spent, (counts[was] or 0) + 1
        if not slow or spent > slow.ms then slow = { stage = was, ms = spent } end
        if spent >= 10 then log:warn("streets", { what = "a step took long", stage = was, ms = spent, file = file }) end
        if not ok then closeStream() report() error(done, 0) end
        if done then report() end
        return done
    end, stop

end

Streets.reader = streetReader

return Streets
