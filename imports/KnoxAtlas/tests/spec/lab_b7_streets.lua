-- Found by game test batch 7 (tools/trace.py rows SYS-03 and SYS-07): the streets read's busiest step was 9 to 11 ms in four cold loads (2 ms warm), over the
-- 2 ms aim. A cold step is the first use of an engine call (opening the file, its first read, its first line), whose cost no code of the mod can split, so the
-- reader now gives each such first call a step of its own with nothing else in it, and ends every other step by the clock too. Expected values are worked out
-- by hand from the two files below, never taken from the code under test:
--   the first file is 23 lines; its first line, the declaration `<?xml version="1.0" encoding="UTF-8"?>`, is 38 bytes and a line break (39 reads);
--   the second is 8 lines, its first line `<streets version="1">` 21 bytes and a line break (22 reads).
--   A file is read as: a step that opens it, one that asks its size, one byte of its first line, the rest of that line (up to 256 bytes a step), one line,
--   then 20 lines a step, the last of them the one that finds the end of the file.
--   lua5.1 tests/run.lua [path to the game's media folder] lab_b7_streets
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Util = require "KnoxAtlas/Util"
local Roads = require "KnoxAtlas/Roads"
local Work = require "KnoxAtlas/Work"
local Index = require "KnoxAtlas/Index"
T.quietLog()

local files = {}
T.installGame({ files = function() return files end })
T.installFonts()
package.preload["ISUI/ISPanelJoypad"] = function() return true end
package.preload["ISUI/ISButton"] = function() return true end
package.preload["ISUI/ISPanel"] = function() return true end
ISPanelJoypad = { derive = function(self) return setmetatable({}, { __index = self }) end, setWidth = function(o, w) o.width = w end }
ISPanel = ISPanelJoypad
getTexture = function() return {} end
local Game = T.loadKeepingEnv("KnoxAtlas/Game")

local FIRST, SECOND = "media/maps/Muldraugh, KY/streets.xml", "media/maps/Mod Map/streets.xml"
local XML = {
    [FIRST] = table.concat({
        '<?xml version="1.0" encoding="UTF-8"?>', '<!-- the first map -->', '<streets version="1">',
        '    <street name="Oak St" width="8">', '        <points>', '            <point x="10961.0" y="6635.0"/>', '            <point x="10961.0" y="6734.5"/>', '        </points>', '    </street>',
        '    <street name="Ohio Dr">', '        <!-- no width: 5 -->', '        <points>', '            <point x="1.5" y="2.5"/>', '            <point x="3" y="4" />', '        </points>', '    </street>',
        '    <street name="Smith Sons Rd" width="99999999999">', '        <points>', '            <point x="7" y="8"/>', '            <point x="9"/>', '        </points>', '    </street>',
        '</streets>',
    }, "\n"),
    [SECOND] = table.concat({
        '<streets version="1">',
        '  <street name="Mod Rd" width="6">', '    <points>', '      <point x="500.0" y="500.0"/>', '      <point x="600.0" y="500.0"/>', '    </points>', '  </street>',
        '</streets>',
    }, "\n"),
}
local ORDER = { "Muldraugh, KY", "Mod Map" }

-- What each step asked of the engine, in order: "open", "size", "read:<n>" (single bytes), "line:<n>".
local trace, current
local function note(kind)
    local last = current[#current]
    if last and last.kind == kind then last.n = last.n + 1 else current[#current + 1] = { kind = kind, n = 1 } end
end
local function install()
    -- The expanded lot directories, not the world map string (which may be DEFAULT).
    getWorld = function() return { getMap = function() return "DEFAULT" end } end
    getLotDirectories = function() return { size = function() return #ORDER end, get = function(_, i) return ORDER[i + 1] end } end
    fileExists = function() return true end
    getGameFilesInput = function(file)
        note("open")
        local text = XML[file]
        local pos = 1
        return {
            readLine = function()
                note("line")
                if pos > #text then return nil end
                local e = text:find("\n", pos, true)
                local line
                if e then line, pos = text:sub(pos, e - 1), e + 1 else line, pos = text:sub(pos), #text + 1 end
                return line
            end,
            read = function()
                note("read")
                if pos > #text then return -1 end
                local byte = text:byte(pos)
                pos = pos + 1
                return byte
            end,
            available = function() note("size") return #text - pos + 1 end,
            close = function() end,
        }
    end
end
-- Runs the reader to its end, a step at a time; returns what each step did, as "kind:n" joined by "+", one string for each step that did any call.
local function run()
    install()
    Index.starters = {}
    Game.registerPartitions()
    Work.queue = {}
    Index.starters.roads(function() end, function() end)
    local job = Work.queue[1]
    local steps, out = 0, {}
    while true do
        current = {}
        local ok, done = pcall(job.step)
        if not ok then break end
        steps = steps + 1
        if #current > 0 then
            local parts = {}
            for _, c in ipairs(current) do parts[#parts + 1] = c.kind .. ":" .. c.n end
            out[#out + 1] = table.concat(parts, "+")
        end
        if done then break end
        if steps > 100000 then error("a job that does not end") end
    end
    local roads = Work.queue[2]
    if roads then while not roads.step() do end end
    return out, Roads.streets
end

test("streets: the first call of each kind into the engine is a step of its own, with nothing else in it", function()
    local out, streets = run()
    -- First file: open; its size; one byte; the other 38 bytes of the first line (the break included); one line; 20 lines; the last 2 (the 22nd line and the end).
    -- Second file: open; size; one byte; the other 21 bytes (the break included); one line; the 6 other lines and the end (7 lines of 8, and the end: 7 reads in all).
    local want = { "open:1", "size:1", "read:1", "read:38", "line:1", "line:20", "line:2",
        "open:1", "size:1", "read:1", "read:21", "line:1", "line:7" }
    eq(table.concat(out, " "), table.concat(want, " "))
    eq(Roads.maps[streets[1].map], "Muldraugh, KY") eq(Roads.maps[streets[4].map], "Mod Map")
    eq(#streets, 4) eq(streets[1].name, "Oak St") eq(streets[4].name, "Mod Rd")
end)

test("streets: a step also ends when the clock says a millisecond has gone, and the streets are the same", function()
    local clock, real = 0, getTimestampMs
    -- Every look at the clock is a millisecond: a step looks at it after every line (the first look never says stop, so a step does a line before it asks, and then asks after each), so it reads 2 lines at most (lab batch 8: it was every 4th line, so 4).
    getTimestampMs = function() clock = clock + 1 return clock end
    local out, streets = run()
    getTimestampMs = real
    local most = 0
    for _, step in ipairs(out) do
        local n = step:match("^line:(%d+)")
        if n and tonumber(n) > most then most = tonumber(n) end
    end
    eq(most <= 2, true, "a step read " .. most .. " lines")
    eq(#streets, 4) eq(streets[2].name, "Ohio Dr") eq(table.concat(streets[2].pts, ","), "1.5,2.5,3,4") eq(streets[3].width, 5)
    eq(streets[1].width, 8) eq(table.concat(streets[1].pts, ","), "10961,6635,10961,6734.5") eq(streets[4].width, 6)
end)

test("streets: a file over the size bound is the engine's, and the size is asked alone", function()
    local real = Game.STREET_FILE
    Game.STREET_FILE = 10
    local out = run()
    Game.STREET_FILE = real
    -- Nothing was read here: the file was opened, asked its size and given to the engine (which this stand-in game does not have: no map object, so the job
    -- stops with an error there, as it would with no engine).
    eq(out[1], "open:1") eq(out[2], "size:1") eq(out[3], nil)
end)

T.finish()
