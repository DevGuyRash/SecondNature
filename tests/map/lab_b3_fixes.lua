-- Fixes for four defects found by game test batch 3 (tools/trace.py rows SYS-03, DAT-08 and the rows the changes touch). Expected values
-- come from the defect reports, from the figures the game measured, and from arithmetic or brute force written out here, never from running
-- the code under test:
--   1. the streets job had a step of 104 ms (budget 2 ms): the map object, the file's streets read, the editor's copy and a whole street
--      were each a step or part of one;
--   2. Roads.near projected onto every segment of each candidate stretch: about 534,000 Lua instructions for one call on a stretch of
--      3,000 segments (measured before the change: 533,879, of which Roads.onEdge was 220,519);
--   3. what a remembered container and a building hold, as tables, cost most of the game's memory (tests/map/memory.lua prices it);
--      what is saved did not change;
--   4. at large text the listed place's subtitle was cut in the middle of its last word, "landma..." (not ported: see the end).
--   lua5.1 tests/map/lab_b3_fixes.lua [path to the game's media folder]

local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near
local random = T.seeded(1) -- the game's Kahlua has no math.random

local Json = require "SecondNature/Core/Lang/Json"
local Tables = require "SecondNature/Core/Lang/Tables"
local Geom = require "SecondNature/Core/Lang/Geom"
local Roads = require "SecondNature/Map/Roads"
local Memory = require "SecondNature/Core/World/Memory"
local Files = require "SecondNature/Map/Files"
local Store = require "SecondNature/Core/Data/Store"
local World = require "SecondNature/Core/World/Buildings"
local Kinds = require "SecondNature/Map/Kinds"
local Work = require "SecondNature/Core/Runtime/Work"
local Index = require "SecondNature/Map/Index"
local logger = T.quietLog()

local game = T.installGame()
T.installUI()
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local Streets = require "SecondNature/Map/Game/Streets"

-- What the module logs while `fn` runs, as the lines of the log's ring after a marker of this helper's own (the detailed level).
local function logged(fn)
    logger:setLevel("detailed")
    logger:event("test.mark", {})
    local ok, err = pcall(fn)
    local lines = logger:recent(200)
    logger:setLevel("off")
    if not ok then error(err, 0) end
    local from = 1
    for i, line in ipairs(lines) do if line:find(" test.mark", 1, true) then from = i + 1 end end
    local out = {}
    for i = from, #lines do out[#out + 1] = lines[i] end
    return out
end

-- A field of a log line (`name=value`, the value quoted when it holds a space, or a braced or bracketed group), and a field of such a group.
local function field(line, name)
    local at = line:find(" " .. name .. "=", 1, true)
    if not at then return nil end
    local rest = line:sub(at + #name + 2)
    local first = rest:sub(1, 1)
    if first == '"' then return rest:match('^"([^"]*)"') end
    if first == "{" then return rest:match("^(%b{})") end
    if first == "[" then return rest:match("^(%b[])") end
    return rest:match("^(%S+)")
end
local function inner(group, name) return group and group:match("[{,]" .. name .. "=([^,}]*)") or nil end
-- The lines of one event name.
local function ofEvent(lines, name)
    local out = {}
    for _, line in ipairs(lines) do if line:find(" " .. name .. " ", 1, true) then out[#out + 1] = line end end
    return out
end

-- Lua VM instructions run by fn() in plain Lua (the way the former scale spec counted them); the game's Kahlua has no debug
-- library, so there the work is done and the count is 0: the ceilings are asserted in plain Lua only.
local function instructions(fn, ...)
    local n = 0
    if T.isPlain then debug.sethook(function() n = n + 1 end, "", 1) end
    local ok, a, b, c = pcall(fn, ...)
    if T.isPlain then debug.sethook() end
    if not ok then error(a, 0) end
    return n, a, b, c
end

-- 1. The streets job in bounded steps -----------------------------------------------------------------------------
-- The game's map object as the reader calls it: two map folders, the first with a street of 4,000 points among small ones. Every call is
-- counted, so that a step can be said to have made at most the calls the budget allows.
local calls
local function counted(name, fn) return function(...) calls[name] = (calls[name] or 0) + 1 return fn(...) end end
local function street(name, width, points)
    return {
        getTranslatedText = counted("name", function() return name end), getWidth = counted("width", function() return width end),
        getNumPoints = counted("count", function() return #points / 2 end),
        getPointX = counted("point", function(_, p) return points[p * 2 + 1] end), getPointY = counted("point", function(_, p) return points[p * 2 + 2] end),
    }
end
local function zigzag(n, x0, y)
    local pts = {}
    for i = 0, n - 1 do pts[#pts + 1] = x0 + i * 3 pts[#pts + 1] = y + (i % 2) * 2 end
    return pts
end
local MAPS = {
    ["Muldraugh, KY"] = { { "Main St", 8, { 0, 0, 100, 0 } }, { "Long Rd", 13, zigzag(4000, 0, 50) }, { "A St", 6, { 10, 0, 10, 90, 12, 95 } } },
    ["Mod Map"] = { { "Mod Rd", 6, { 500, 500, 600, 500, 700, 520 } }, { "Mod Ln", 4, { 600, 500, 600, 600 } } },
}
local ORDER = { "Muldraugh, KY", "Mod Map" }
local function installMap()
    local current
    local function files() return MAPS[current] end
    local editor = {
        setStreetData = counted("setStreetData", function(_, file) current = file:match("maps/(.-)/streets.xml") end),
        getStreetCount = counted("getStreetCount", function() return #files() end),
        getStreetByIndex = counted("getStreetByIndex", function(_, i) local s = files()[i + 1] return street(s[1], s[2], s[3]) end),
    }
    local api = { getEditorAPI = counted("getEditorAPI", function() return editor end), addStreetData = counted("addStreetData", function() end) }
    UIWorldMap = { new = counted("new", function() return { getAPIv3 = counted("getAPIv3", function() return { getStreetsAPI = counted("getStreetsAPI", function() return api end) } end) } end) }
    getLotDirectories = counted("getLotDirectories", function() return { size = function() return #ORDER end, get = function(_, i) return ORDER[i + 1] end } end)
    fileExists = function() return true end
end

test("streets: where the engine reads the file, every step makes one call that can take long, or a few points of one street, never the whole file or a whole street", function()
    getGameFilesInput = nil
    calls = {}
    installMap()
    Index.starters = {}
    Game.registerPartitions()
    Work.queue = {}
    Index.starters.roads(function() end, function() end)
    local job = Work.queue[1]
    eq(job.name, "streets")
    local steps, most, mostCalls, busiest = 0, 0, 0, 0
    local BULK = { new = true, getAPIv3 = true, getStreetsAPI = true, getEditorAPI = true, getLotDirectories = true, addStreetData = true, setStreetData = true, getStreetCount = true }
    while true do
        calls = {}
        local n, done = instructions(job.step)
        steps = steps + 1
        if n > most then most = n end
        local total, bulk, points = 0, 0, calls.point or 0
        for name, c in pairs(calls) do
            total = total + c
            if BULK[name] then bulk = bulk + c end
        end
        if total > mostCalls then mostCalls = total end
        -- The defect: one step that read a file's streets, built the editor's copy and counted them, or the map object and everything under it.
        eq(bulk <= 1, true, "a step made " .. bulk .. " calls that can take long: " .. n .. " instructions")
        -- 16 points a step is 32 getters; the last of a street adds its name and its width.
        eq(points <= 32, true, "a step read " .. points .. " points")
        eq(total <= 36, true, "a step made " .. total .. " calls")
        if done then break end
        if steps > 100000 then error("a job that does not end") end
    end
    -- By hand, with no stream for either file (the stand-in game has no getGameFilesInput), so the engine reads both: the folders are a step (1);
    -- each folder is a step to name it, one to find it has no stream and one to go to the engine (3 each, 6); the map object, its interface, the
    -- streets interface and the editor are a step each, once (4); each folder is a step each to add, set and count its streets (3 each, 6); a
    -- street is a step to take it and ceil(points / 16) to copy it: Main St 2 points, Long Rd 4,000, A St 3, Mod Rd 3, Mod Ln 2 are
    -- 5 + 1 + 250 + 1 + 1 + 1 = 259; and one step that finds no folder left.
    eq(steps, 1 + 6 + 4 + 6 + 259 + 1, "steps")
    while not Work.queue[2].step() do end
    eq(Roads.maps[Roads.streets[1].map], "Muldraugh, KY")
    eq(Roads.maps[Roads.streets[4].map], "Mod Map")
    -- A step is a few dozen table appends and getters: nowhere near what a file's worth of work in one step was.
    -- (Where the first file has no stream, one step says so in the log: a few thousand instructions of the log, once.)
    -- The shared merge sort is counted here. In the game table.sort is Lua too (stdlib.lua, a first-element quicksort, quadratic
    -- on ordered input); only plain Lua's is native and not counted: the limit follows the test, not a slowdown in the game.
    eq(most < 14000, true, "the busiest step ran " .. most .. " instructions")
end)

-- The file read here (StreetsXml, through getGameFilesInput), not by the engine -----------------------------------------------------
-- streets.xml in the one shape the game's own file has, and what a mod's might add that is still that shape: a declaration, comments on a line of their own,
-- a street with no width (5), one whose width is out of the range of an int (5), a point with no y (0), a self-closing tag with a space before the slash.
local XML = {
    ["media/maps/Muldraugh, KY/streets.xml"] = table.concat({
        '<?xml version="1.0" encoding="UTF-8"?>', '<!-- the first map -->', '<streets version="1">',
        '    <street name="Oak St" width="8">', '        <points>', '            <point x="10961.0" y="6635.0"/>', '            <point x="10961.0" y="6734.5"/>', '        </points>', '    </street>',
        '    <street name="Ohio Dr">', '        <!-- no width: 5 -->', '        <points>', '            <point x="1.5" y="2.5"/>', '            <point x="3" y="4" />', '        </points>', '    </street>',
        '    <street name="Smith Sons Rd" width="99999999999">', '        <points>', '            <point x="7" y="8"/>', '            <point x="9"/>', '        </points>', '    </street>',
        '</streets>',
    }, "\n"),
    ["media/maps/Mod Map/streets.xml"] = table.concat({
        '<streets version="1">',
        '  <street name="Mod Rd" width="6">', '    <points>', '      <point x="500.0" y="500.0"/>', '      <point x="600.0" y="500.0"/>', '    </points>', '  </street>',
        '</streets>',
    }, "\n"),
}
-- What the engine's reader gives for them (WorldMapStreetsXML: width an integer or 5, a point's missing x or y 0).
local WANT = {
    { "Oak St", 8, { 10961, 6635, 10961, 6734.5 } },
    { "Ohio Dr", 5, { 1.5, 2.5, 3, 4 } },
    { "Smith Sons Rd", 5, { 7, 8, 9, 0 } },
    { "Mod Rd", 6, { 500, 500, 600, 500 } },
}
local FIRST, SECOND = "media/maps/Muldraugh, KY/streets.xml", "media/maps/Mod Map/streets.xml"
local reads
local function installStreams(files, size)
    reads = { opened = {}, lines = 0, bytes = 0, closed = 0 }
    -- The game's stream: a DataInputStream over a file, read a line with readLine or a byte with read() (-1 at the end), `available` the bytes left.
    getGameFilesInput = function(file)
        local text = files[file]
        if not text then return nil end
        reads.opened[#reads.opened + 1] = file
        local pos = 1
        return {
            readLine = function()
                reads.lines = reads.lines + 1
                if pos > #text then return nil end
                local e = text:find("\n", pos, true)
                local line
                if e then line, pos = text:sub(pos, e - 1), e + 1 else line, pos = text:sub(pos), #text + 1 end
                return line
            end,
            read = function()
                reads.bytes = reads.bytes + 1
                if pos > #text then return -1 end
                local byte = text:byte(pos)
                pos = pos + 1
                return byte
            end,
            available = function() return size or (#text - pos + 1) end,
            close = function() reads.closed = reads.closed + 1 end,
        }
    end
end
-- Runs the reader to its end; returns what it read and the most the busiest step made of calls to the stream and of Lua instructions.
local function readAll()
    calls = {}
    installMap()
    Index.starters = {}
    Game.registerPartitions()
    Work.queue = {}
    Index.starters.roads(function() end, function() end)
    local job = Work.queue[1]
    local most, mostLines, steps = 0, 0, 0
    while true do
        local before = reads.lines
        local n, done = instructions(job.step)
        steps = steps + 1
        if n > most then most = n end
        if reads.lines - before > mostLines then mostLines = reads.lines - before end
        if done then break end
        if steps > 100000 then error("a job that does not end") end
    end
    local roads = Work.queue[2]
    while not roads.step() do end
    return Roads.streets, most, mostLines, steps
end


test("streets: a file is read here, a line a step at most 20 of them, and gives the streets the engine's reader gives", function()
    installStreams(XML)
    local streets, most, mostLines, steps = readAll()
    eq(#streets, #WANT)
    for i, want in ipairs(WANT) do
        eq(streets[i].name, want[1]) eq(streets[i].width, want[2], want[1] .. " width")
        eq(table.concat(streets[i].pts, ","), table.concat(want[3], ","), want[1] .. " points")
    end
    -- None of the engine's calls that read, parse or copy: the map object was never made.
    eq(calls.new, nil) eq(calls.addStreetData, nil) eq(calls.setStreetData, nil) eq(calls.getStreetCount, nil)
    eq(#reads.opened, 2) eq(reads.closed, 2, "both streams closed")
    -- The first line of each by bytes (its length and the line break), the other lines by readLine, and the read that finds the end of each: the first
    -- file has 23 lines, the second 8.
    local function firstBytes(text) return #text:match("^[^\n]*") + 1 end
    eq(reads.bytes, firstBytes(XML[FIRST]) + firstBytes(XML[SECOND]), "bytes of the two first lines")
    eq(reads.lines, (23 - 1 + 1) + (8 - 1 + 1), "the other lines of both files, and the end of each")
    eq(mostLines <= 20, true, "lines a step read: " .. mostLines)
    eq(most < 12000, true, "the busiest step ran " .. most .. " instructions")
end)

test("streets: a street of 4,000 points is 4,000 lines, read 20 at a time, never in one step", function()
    local lines = { '<streets version="1">', '<street name="Long Rd" width="13">', "<points>" }
    for i = 0, 3999 do lines[#lines + 1] = string.format('<point x="%d.0" y="%d.5"/>', i * 3, 50 + (i % 2)) end
    lines[#lines + 1] = "</points>"
    lines[#lines + 1] = "</street>"
    lines[#lines + 1] = "</streets>"
    installStreams({ [FIRST] = table.concat(lines, "\n"), [SECOND] = XML[SECOND] })
    local streets, most, mostLines, steps = readAll()
    eq(#streets, 2) eq(#streets[1].pts, 8000) eq(streets[1].pts[7999], 3999 * 3) eq(streets[1].pts[8000], 51.5) eq(streets[1].width, 13)
    eq(mostLines <= 20, true) eq(most < 12000, true, "busiest step " .. most)
    -- 4,006 lines and the end of the file in steps of 20 lines: at least 201 of them.
    eq(steps >= 201, true, "steps " .. steps)
end)

test("streets: every stage's time is in the log, so that the next game's log names the slow one", function()
    installStreams(XML)
    local clock, realClock = 0, getTimestampMs
    -- Every step takes 1 ms of this clock, and the one that opens the second file 12.
    local open = getGameFilesInput
    getGameFilesInput = function(file) if file:find("Mod Map") then clock = clock + 12 end return open(file) end
    local lines = logged(function()
        getTimestampMs = function() clock = clock + 1 return clock end
        readAll()
        getTimestampMs = realClock
    end)
    getTimestampMs = realClock
    local read, slow
    for _, l in ipairs(ofEvent(lines, "streets")) do
        if field(l, "what") == "read" then read = l end
        if field(l, "what") == "a step took long" then slow = l end
    end
    assert(read, "a line for the whole read") assert(slow, "a line for the step that took long")
    eq(field(read, "streets"), "4") eq(field(read, "filesHere"), "2") eq(field(read, "filesByEngine"), "0")
    eq(inner(field(read, "slowest"), "stage"), "open") eq(tonumber(inner(field(read, "slowest"), "ms")) >= 12, true)
    eq(type(tonumber(inner(field(read, "ms"), "lines"))), "number") eq(type(tonumber(inner(field(read, "ms"), "open"))), "number") eq(inner(field(read, "steps"), "open"), "2")
    eq(field(slow, "stage"), "open") eq(tonumber(field(slow, "ms")) >= 12, true)
end)

-- The parser alone: it is strict, and gives up on whatever is not the shape (the engine reads that file) ---------------------------------------
local StreetsXml = require "SecondNature/Map/StreetsXml"
local function parse(text)
    local got = {}
    local p = StreetsXml.new(function(name, width, pts) got[#got + 1] = { name, width, pts } end)
    for line in (text .. "\n"):gmatch("(.-)\n") do p:line(line) end
    p:finish()
    return p, got
end
local function lines(...) return table.concat({ ... }, "\n") end
local GOOD = lines('<streets version="1">', '<street name="A" width="8">', "<points>", '<point x="1" y="2"/>', "</points>", "</street>", "</streets>")
local function gives(text, why)
    local p = parse(text)
    eq(p.fallback, true, "should be the engine's: " .. text)
    eq(tostring(p.why):find(why, 1, true) ~= nil, true, tostring(p.why) .. " (wanted " .. why .. ")")
end

test("StreetsXml: the shape of the game's file is read, and what is read is what the engine gives", function()
    local p, got = parse(GOOD)
    eq(p.fallback, false) eq(#got, 1) eq(got[1][1], "A") eq(got[1][2], 8) eq(table.concat(got[1][3], ","), "1,2")
    -- Plain decimal numbers: a sign and a fraction on a point, a width out of the range of an int or missing is 5 (Java), a missing x or y is 0.
    p, got = parse(lines('<streets version="1">', '<street name="A" width="99999999999">', "<points>", '<point x="-1.5" y="+2"/>', '<point x=".5" y="3."/>', '<point y="1"/>', "</points>", "</street>", "</streets>"))
    eq(p.fallback, false) eq(got[1][2], 5) eq(table.concat(got[1][3], ","), "-1.5,2,0.5,3,0,1")
    p, got = parse(lines('<streets version="1">', '<street name="A">', "<points>", '<point x="1"/>', "</points>", "</street>", "</streets>"))
    eq(got[1][2], 5) eq(table.concat(got[1][3], ","), "1,0")
    -- A declaration first, comments and blank lines, white space before and after tags, and the end of the file with only that after the root.
    p, got = parse(lines('<?xml version="1.0"?>', "", "<!-- one -->", '  <streets version="1">  ', "\t<!-- two -->", '\t<street name="A">', "<points>", '<point x="1" y="2" />', "</points>", "</street>", "</streets>", "", "<!-- end -->", ""))
    eq(p.fallback, false) eq(#got, 1)
    -- Several streets, in order.
    p, got = parse(lines('<streets version="1">', '<street name="A">', "<points>", '<point x="1" y="1"/>', "</points>", "</street>", '<street name="B" width="3">', "<points>", '<point x="2" y="2"/>', "</points>", "</street>", "</streets>"))
    eq(#got, 2) eq(got[2][1], "B") eq(got[2][2], 3)
end)

test("StreetsXml: anything else is the engine's, and the reason is said", function()
    -- The review's two: an attribute twice that made `version="2" version="1"` read, and something after the root closed.
    gives(lines('<streets version="2" version="1">', '<street name="A">', "<points>", '<point x="1" y="2"/>', "</points>", "</street>", "</streets>"), "an attribute twice")
    gives(lines('<streets version="1">', '<street name="A">', "<points>", '<point x="1" y="2"/>', "</points>", "</street>", "</streets><street"), "a line that is not one whole tag")
    gives(lines(GOOD, '<street name="B">'), "something after the root element closes")
    gives(lines(GOOD, "<streets/>"), "something after the root element closes")
    -- A tag over lines, two tags on a line, text, a comment over lines.
    gives(lines('<streets version="1">', "<street", ' name="A">'), "a line that is not one whole tag")
    gives(lines('<streets version="1">', '<street name="A"><points>'), "a line that is not one whole tag")
    gives(lines('<streets version="1"> text'), "a line that is not one whole tag")
    gives(lines('<streets version="1">', "<!-- a", "b -->"), "a comment that is not one whole line")
    gives(lines('<streets version="1">', "<!-- a -- b -->"), "a comment that is not one whole line")
    -- XML: a comment's text may not end in "-" (`--->` is not the end of one), the declaration is from byte 1 of the file, and a NUL is not text.
    gives(lines('<streets version="1">', "<!-- --->"), "a comment that is not one whole line")
    gives(lines('<streets version="1">', "<!--a--->"), "a comment that is not one whole line")
    gives(lines(" " .. '<?xml version="1.0"?>', '<streets version="1">'), "a declaration it does not read")
    gives(lines("\t" .. '<?xml version="1.0" encoding="UTF-8"?>', '<streets version="1">'), "a declaration it does not read")
    gives(lines('<streets version="1">', "<!-- a \0 b -->"), "a control character")
    gives(lines('<streets version="1\0">'), "a control character")
    gives(lines('<streets version="1">', "<![CDATA[ x ]]>"), "a line that is not one whole tag")
    gives(lines("<!DOCTYPE streets>", '<streets version="1">'), "a line that is not one whole tag")
    -- Elements and attributes it does not know, in any case, on any element: x_include included.
    gives(lines('<streets version="1" x_include="o.xml">'), "an attribute it does not know")
    gives(lines('<streets version="1" x_extends="o.xml">'), "an attribute it does not know")
    gives(lines('<streets version="1">', '<street name="A" note="x">'), "an attribute it does not know")
    gives(lines('<streets version="1">', "<road/>"), "an element it does not know")
    gives(lines('<streets version="1">', '<street name="A">', "<points>", '<POINT x="1" y="1"/>'), "an element it does not know")
    -- A shape that is not the file's: points not closing a street's, a street with no points, no name, a point that is not self-closing.
    gives(lines('<streets version="1">', '<street name="A">', "</street>"), "a closing tag where the file does not have one")
    gives(lines('<streets version="1">', '<street name="A">', "<points>", "</points>"), "a street with no points")
    gives(lines('<streets version="1">', '<street name="  ">'), "a street with no name")
    gives(lines('<streets version="1">', "<street>"), "a street with no name")
    gives(lines('<streets version="1">', '<street name="A">', "<points>", '<point x="1" y="1"></point>'), "a line that is not one whole tag")
    gives(lines('<streets version="1">', '<street name="A">', "<points>", '<point x="1" y="1">'), "a tag where the file does not have one")
    gives(lines('<streets version="1">', '<street name="A">', "<points/>"), "a tag where the file does not have one")
    gives(lines('<streets version="1">', '<street name="A">', "</points>"), "a closing tag where the file does not have one")
    gives(lines('<streets version="1">', "</road>"), "a closing tag where the file does not have one")
    gives(lines('<streets version="1">', "<street name=A>"), "a tag of a shape it does not read")
    gives(lines('<streets version="1">', "<street name='A'>"), "a tag of a shape it does not read")
    -- Values: an entity, a control character, a byte above 127 (a byte order mark), a tab in a value.
    gives(lines('<streets version="1">', '<street name="A &amp; B">'), "a tag of a shape it does not read")
    gives(lines('<streets version="1">', '<street name="A\tB">'), "a tag of a shape it does not read")
    gives(lines('<streets version="1">', '<street name="Caf\195\169">'), "a byte above 127")
    gives(lines('\239\187\191<streets version="1">'), "a byte above 127")
    gives(lines('<streets version="1">', '<street name="A\1B">'), "a control character")
    -- Declarations: another version or encoding, or not the first line.
    gives(lines('<?xml version="1.0" encoding="UTF-16"?>', '<streets version="1">'), "a declaration it does not read")
    gives(lines('<?xml version="1.1"?>', '<streets version="1">'), "a declaration it does not read")
    gives(lines("", '<?xml version="1.0"?>'), "a declaration it does not read")
    gives(lines('<streets version="1">', '<?xml version="1.0"?>'), "a declaration it does not read")
    -- Numbers that are not plain decimal digits: never guessed.
    for _, case in ipairs({ { ' width=" 8"', ' x="1" y="1"' }, { ' width="8.5"', ' x="1" y="1"' }, { ' width="0x10"', ' x="1" y="1"' }, { ' width="+8"', ' x="1" y="1"' }, { "", ' x="12000f" y="1"' },
        { "", ' x="1e5" y="1"' }, { "", ' x="0x10" y="1"' }, { "", ' x=" 12" y="1"' }, { "", ' x="NaN" y="1"' }, { "", ' x="oops" y="1"' } }) do
        local p = parse(lines('<streets version="1">', '<street name="A"' .. case[1] .. ">", "<points>", "<point" .. case[2] .. "/>", "</points>", "</street>", "</streets>"))
        eq(p.fallback, true, case[1] .. case[2])
        eq(tostring(p.why):find("a number it cannot be sure of", 1, true) ~= nil, true, tostring(p.why))
    end
    gives(lines('<streets version="1.0">'), "a version that is not the plain digits 1")
    gives(lines('<streets version="01">'), "a version that is not the plain digits 1")
    gives(lines("<streets>"), "a version that is not the plain digits 1")
    -- The end of the file: no root, a file cut short.
    gives("", "no root element") gives("<!-- nothing -->", "no root element")
    gives(lines('<streets version="1">', '<street name="A">'), "the file ends before the root element closes")
    gives(lines('<streets version="1">'), "the file ends before the root element closes")
end)

test("StreetsXml: a line is looked at once, whatever came before it: no search in an accumulating buffer", function()
    if not T.isPlain then T.skip("counts instructions (debug.sethook): plain Lua only") end
    -- A comment that never closes, a tag that never ends, a long run of such lines: each line costs what its own length does, so the whole is linear.
    local function cost(n)
        local p = StreetsXml.new(function() end)
        p:line('<streets version="1">')
        local total = instructions(function() for _ = 1, n do p:line('<street name="A" width="8"') end end)
        return total, p
    end
    local c1, p = cost(1)
    eq(p.fallback, true)
    local ok1 = instructions(function()
        local q = StreetsXml.new(function() end)
        q:line('<streets version="1">')
        for _ = 1, 1000 do q:line("<!-- a line of a comment") end
    end)
    -- Once it gave up on the first of them nothing is done for the rest: the 1,000 lines are 1,000 returns.
    eq(ok1 < 20000, true, "1,000 lines of an unfinished comment: " .. ok1)
    local valid = instructions(function()
        local q = StreetsXml.new(function() end)
        q:line('<streets version="1">')
        for _ = 1, 3000 do q:line("<!-- a line of comment -->") end
    end)
    eq(valid < 250000, true, "3,000 comment lines: " .. valid .. " instructions, not a growing search")
    local each = valid / 3000
    local more = instructions(function()
        local q = StreetsXml.new(function() end)
        q:line('<streets version="1">')
        for _ = 1, 12000 do q:line("<!-- a line of comment -->") end
    end) / 12000
    eq(more / each < 1.2, true, "a line costs " .. each .. " at 3,000 lines and " .. more .. " at 12,000")
end)

test("streets: a file the mod will not read goes to the engine and the file is named in the log; a cancelled job closes its stream", function()
    local function readWith(files, size)
        installStreams(files, size)
        local streets
        local out = logged(function() streets = readAll() end)
        return streets, out
    end
    local function named(lines, file, why)
        for _, l in ipairs(ofEvent(lines, "streets")) do
            if field(l, "what") == "read by the engine" and field(l, "file") == file and tostring(field(l, "why")):find(why, 1, true) then return true end
        end
        return false
    end
    local function case(first, why)
        local streets, said = readWith({ [FIRST] = first, [SECOND] = XML[SECOND] })
        -- The engine's (stand-in) streets for the first file (3), the second read here (1).
        eq(#streets, 4, why) eq(named(said, FIRST, why), true, why)
    end
    case('<streets version="1" x_include="other.xml"/>', "an attribute it does not know")
    case(lines('<streets version="2" version="1">', "</streets>"), "an attribute twice")
    case(lines('<streets version="1">', '<street name="A"><points>'), "a line that is not one whole tag")
    case(lines('<streets version="1">', '<street name="A">', "<points>", '<point x="12000f" y="1"/>'), "a number it cannot be sure of")
    case("\239\187\191" .. XML[FIRST], "a byte above 127")
    case(XML[FIRST]:gsub("Ohio Dr", "Ohio D\195\169"), "a byte above 127")
    case(lines('<streets version="1">', '<street name="A">', "<points>", '<point x="1" y="1"/>', "</points>", "</street>"), "the file ends before the root element closes")
    -- A first line over 1,024 bytes (a file with no line breaks): read a byte at a time, 1,025 of them at most, then the engine.
    case(XML[FIRST]:gsub("\n", " ") .. string.rep(" ", 1200), "a first line over 1024 bytes")
    -- A line over 4,096 bytes later in the file.
    case('<streets version="1">\n' .. string.rep(" ", 5000) .. "\n</streets>", "a line of 5000 bytes")
    -- A file over 4 MiB.
    local streets, said = readWith({ [FIRST] = XML[FIRST], [SECOND] = XML[SECOND] }, 5 * 1024 * 1024)
    eq(#streets, 3 + 2, "both by the engine") eq(named(said, FIRST, "a file of 5242880 bytes"), true) eq(named(said, SECOND, "a file of 5242880 bytes"), true)
    -- A stream that fails (another mod's endFileInput() closes the one stream every mod shares): in the first line, and later. The engine reads that file.
    for _, where in ipairs({ "read", "readLine" }) do
        installStreams(XML)
        local real = getGameFilesInput
        getGameFilesInput = function(file)
            local stream = real(file)
            if file == FIRST and stream then stream[where] = function() error("Stream closed") end end
            return stream
        end
        local ok, result
        local out = logged(function() ok, result = pcall(readAll) end)
        eq(ok, true, "the job does not fail: " .. tostring(result))
        eq(#result, 4, where) eq(named(out, FIRST, "the stream failed"), true, where)
    end
    -- A cancelled job lets go of the stream it holds.
    installStreams(XML)
    calls = {}
    installMap()
    Index.starters = {}
    Game.registerPartitions()
    Work.queue = {}
    Index.starters.roads(function() end, function() end)
    local job = Work.queue[1]
    for _ = 1, 4 do job.step() end
    eq(#reads.opened >= 1 and reads.closed == 0, true, "a stream is open")
    local said = logged(function() Work.cancel("streets") end)
    eq(reads.closed, 1, "closed when the job was cancelled")
    local what = {}
    for _, l in ipairs(ofEvent(said, "streets")) do what[#what + 1] = field(l, "what") end
    eq(table.concat(what, ","), "cancelled", "a cancelled job is logged as cancelled, not as a finished read")
    Work.queue = {}
end)

-- The real file, when the game's media folder is given: every street of Muldraugh, KY (1,098 streets, 4,537 points: counted from the file
-- by python, 5,635 "<point" less the 1,098 "<points").
test("StreetsXml: the real streets.xml of Muldraugh, KY gives its 1,098 streets and 4,537 points", function()
    -- The game's media folder is the argument in the plain lane (verify gives it), the reference folder in the native one.
    local text
    if readReference then text = readReference("maps/Muldraugh, KY/streets.xml")
    else
        local media = arg and arg[1] ~= "" and arg[1] or nil
        local f = media and io.open(media .. "/maps/Muldraugh, KY/streets.xml")
        if f then text = f:read("*a") f:close() end
    end
    if not text then T.skip("no game media folder given (it was not run)") end
    local streets, points, first, last = 0, 0, nil, nil
    local p = StreetsXml.new(function(name, width, pts) streets, points = streets + 1, points + #pts / 2 first = first or { name, width, pts } last = { name, width, pts } end)
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do p:line(line) end
    p:finish()
    eq(p.fallback, false, tostring(p.why)) eq(streets, 1098) eq(points, 4537)
    -- The first street of the file, by eye from its first lines: Oak St, 8 wide, 11 points from (10961, 6635) to (12110, 6896).
    eq(first[1], "Oak St") eq(first[2], 8) eq(#first[3], 22) eq(first[3][1], 10961) eq(first[3][2], 6635) eq(first[3][21], 12110) eq(first[3][22], 6896)
end)

test("streets: what the engine gives is every street of every folder, in order, point for point", function()
    getGameFilesInput = nil
    calls = {}
    installMap()
    Index.starters = {}
    Game.registerPartitions()
    Work.queue = {}
    local doneCalled = false
    Index.starters.roads(function() doneCalled = true end, function() end)
    local job = Work.queue[1]
    while not job.step() do end
    -- The roads job after it builds from what was read: run it to the end and see the streets the game's reader gave.
    local roads = Work.queue[2]
    while not roads.step() do end
    local names = {}
    for _, s in ipairs(Roads.streets) do names[#names + 1] = s.name .. ":" .. #s.pts end
    eq(table.concat(names, ","), "Main St:4,Long Rd:8000,A St:6,Mod Rd:6,Mod Ln:4")
    eq(Roads.streets[2].pts[7999], 3999 * 3, "the last x of the long street")
    eq(Roads.streets[2].pts[8000], 50 + 2, "the last y of the long street")
    eq(Roads.streets[2].width, 13)
end)

-- 2. Roads.near, bounded and exact ------------------------------------------------------------------------------------
-- Distance from a point to a segment, written out here (not Geom.project): the foot of the perpendicular clamped to the ends.
local function segDist(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    local t = len2 > 0 and ((px - ax) * dx + (py - ay) * dy) / len2 or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local fx, fy = ax + t * dx, ay + t * dy
    return math.sqrt((px - fx) ^ 2 + (py - fy) ^ 2), fx, fy
end
-- The nearest point of a stretch to (x, y) by looking at every segment: its distance and how far along the stretch it is.
local function brute(edge, x, y)
    local best, bi, bt
    for i = 1, #edge.pts / 2 - 1 do
        local o = i * 2
        local d, fx, fy = segDist(x, y, edge.pts[o - 1], edge.pts[o], edge.pts[o + 1], edge.pts[o + 2])
        if not best or d < best - 1e-9 then best, bi, bt = d, i, math.sqrt((fx - edge.pts[o - 1]) ^ 2 + (fy - edge.pts[o]) ^ 2) end
    end
    return best, edge.cum[bi] + bt
end

local function zig(n, step, y0, amp, x0) -- n segments, a point every `step` tiles, zigzagging by `amp`
    local pts = {}
    for i = 0, n do pts[#pts + 1] = (x0 or 0) + i * step pts[#pts + 1] = y0 + (i % 2) * amp end
    return pts
end
-- A U: n segments out along y = 0, a turn, and n back along y = 70 (so the nearest segment of a point in the middle lies in another cell
-- than most of the stretch), as one street.
local function uShape(n, step)
    local pts = {}
    for i = 0, n do pts[#pts + 1] = i * step pts[#pts + 1] = 0 end
    for i = n, 0, -1 do pts[#pts + 1] = i * step pts[#pts + 1] = 70 end
    return pts
end

local function network()
    Roads.build({
        { name = "Long Rd", width = 6, pts = zig(3000, 10, 5000, 6) },        -- 3,000 segments in one stretch
        { name = "Back Rd", width = 6, pts = uShape(120, 12) },                -- 240 segments, doubling back
        { name = "Exactly 64", width = 6, pts = zig(64, 10, 6000, 3) },       -- the most a stretch is projected onto whole
        { name = "Exactly 65", width = 6, pts = zig(65, 10, 6200, 3) },       -- the fewest that are indexed by cell
        { name = "Cross St", width = 6, pts = { 2500, 4000, 2500, 7000 } },   -- crosses the long road: it is cut in two at a junction (250 and 2,750 segments)
        { name = "Short", width = 6, pts = { 500, 5300, 560, 5300 } },
    })
end

test("a stretch of more than 64 segments is found at the cell of the point, and the answer is the one projecting onto every segment gives", function()
    network()
    local long, indexed = 0, 0
    for _, e in ipairs(Roads.edges) do
        if #e.pts / 2 - 1 > 64 then indexed = indexed + 1 eq(type(e.cellSegs), "table") else eq(e.cellSegs, nil) end
        if #e.pts / 2 - 1 > 2000 then long = long + 1 end
    end
    eq(long >= 1, true, "a stretch of thousands of segments") eq(indexed >= 3, true, "stretches over the cap")
    random = T.seeded(77)
    local checked = 0
    for _ = 1, 400 do
        local x, y = random(-900, 31000), random(3500, 7600)
        for _, e in ipairs(Roads.edges) do
            local d, _, _, at = Roads.onEdge(e, x, y)
            local want, wantAt = brute(e, x, y)
            near(d, want, 1e-6, "distance from (" .. x .. "," .. y .. ") to edge " .. e.id)
            -- Where along it only where one nearest point lies (a point equally near two is not asked: either is right).
            checked = checked + 1
            if d > 0.01 then near(at, wantAt, 1e-3, "along edge " .. e.id) end
        end
    end
    eq(checked > 1000, true)
end)

test("Roads.near gives the nearest stretches, the same as measuring every stretch of the network", function()
    network()
    random = T.seeded(78)
    for _ = 1, 150 do
        local x, y = random(-900, 31000), random(3000, 8000)
        local hits = Roads.near(x, y, 3, 1500)
        -- Brute force: every stretch's distance, the ones within reach, nearest first.
        local all = {}
        for _, e in ipairs(Roads.edges) do
            local d = brute(e, x, y)
            if d <= 1500 then all[#all + 1] = d end
        end
        table.sort(all)
        if #all == 0 then eq(#hits, 0)
        else
            eq(#hits >= 1, true)
            near(hits[1].d, all[1], 1e-6, "the nearest of (" .. x .. "," .. y .. ")")
            for _, h in ipairs(hits) do
                local want = brute(h.edge, x, y)
                near(h.d, want, 1e-6, "a hit's own distance")
            end
        end
    end
end)

test("under a car and near a point agree on the segment of a long stretch", function()
    network()
    local long
    for _, e in ipairs(Roads.edges) do if #e.pts / 2 - 1 > 2000 then long = e end end
    -- A point on the middle of segment i of the long stretch (it zigzags, 10 tiles a segment): the road is under it.
    for _, i in ipairs({ 1, 400, 1501, #long.pts / 2 - 1 }) do
        local o = i * 2
        local x, y = (long.pts[o - 1] + long.pts[o + 1]) / 2, (long.pts[o] + long.pts[o + 2]) / 2
        local edge, seg = Roads.under(x, y, 12, nil)
        eq(edge, long, "the stretch under (" .. x .. "," .. y .. ")")
        local hit = Roads.near(x, y, 1, 30)[1]
        eq(hit.edge, long)
        near(hit.d, 0, 1e-6, "on the road")
        -- The segment `under` names holds the point `near` says is nearest, as a distance along the stretch.
        eq(hit.at >= long.cum[seg] - 1e-6 and hit.at <= long.cum[seg + 1] + 1e-6, true, "at " .. hit.at .. " is within segment " .. seg)
    end
end)

test("a lookup on a stretch of 3,000 segments costs what the cells about the point hold, not what the stretch has", function()
    if not T.isPlain then T.skip("counts instructions (debug.sethook): plain Lua only") end
    local function build(n)
        Roads.build({ { name = "Long Rd", width = 6, pts = zig(n, 10, 5000, 6) } })
        return Roads.edges[1]
    end
    local e3, e12
    e3 = build(3000)
    -- Before (measured here on the code as it was): onEdge 220,519 instructions and near 533,879 for a point 3 tiles off the middle of 3,000
    -- segments. A point on the road, one 400 tiles off it, one 1,400 off, and at either end.
    local on = instructions(Roads.onEdge, e3, 15000, 5003)
    local off400 = instructions(Roads.onEdge, e3, 15000, 5400)
    local off1400 = instructions(Roads.onEdge, e3, 15000, 6400)
    local atEnd = instructions(Roads.onEdge, e3, 5, 5003)
    eq(on < 5000, true, "on the road: " .. on)
    -- Looking outwards over 400 tiles is 7 rings, over 1,400 22: the cells of the stretch's own box in each, a few hundred lookups.
    eq(off400 < 15000, true, "400 off: " .. off400)
    eq(off1400 < 40000, true, "1,400 off: " .. off1400)
    eq(atEnd < 5000, true, "at the end: " .. atEnd)
    local nearAll = instructions(Roads.near, 15000, 5003)
    eq(nearAll < 70000, true, "near: " .. nearAll .. " instructions, 533,879 before")
    -- Four times the segments, the same point: the cost of the stretch's length is not in it.
    local on12 = instructions(Roads.onEdge, build(12000), 60000, 5003)
    eq(on12 / on < 1.35 and on12 / on > 0.75, true, "3,000 segments " .. on .. ", 12,000 " .. on12 .. " instructions")
    -- And near: no more than the ring walk of the empty cells about a road that is alone on the map, and the same at four times the length.
    local near12 = instructions(Roads.near, 60000, 5003)
    eq(near12 / nearAll < 1.35 and near12 / nearAll > 0.75, true, "near: " .. nearAll .. " and " .. near12)
end)

-- A street sampled every hundredth of a tile: 3,000 segments in 30 tiles, so in one or two cells. (The review of the first version of this fix
-- measured 270,811 instructions for one call at 3,000 segments and 958,111 at 12,000, all in one step: a cell's segments were all
-- projected before the ring's stop test.) The job does at most Roads.NEAR_STEP segments' worth in a step.
local function dense(n)
    local pts = {}
    for i = 0, n do pts[#pts + 1] = 1000 + i * 30 / n pts[#pts + 1] = 1000 end
    Roads.build({ { name = "Dense", width = 6, pts = pts }, { name = "Out", width = 6, pts = { 1030, 1000, 1500, 1000 } } })
end
test("the nearest road is looked for in steps where thousands of segments are in one cell, with the answer measuring every one gives", function()
    -- (The game's Kahlua runs this about fifty times slower than plain Lua: the 12,000 there is plain only, where the ceilings are counted.)
    for _, n in ipairs(T.isPlain and { 3000, 12000 } or { 3000 }) do
        dense(n)
        local job = Roads.nearJob(1015.003, 1000.2)
        local steps, most = 0, 0
        while true do
            local cost, done = instructions(job.step)
            steps, most = steps + 1, math.max(most, cost)
            if done then break end
            if steps > 10000 then error("a job that does not end") end
        end
        -- 0.2 tiles from the line, whichever segment: the road is 3,000 (or 12,000) segments of Dense and one of Out, 2 stretches.
        near(job.hits[1].d, 0.2, 1e-9, "distance")
        near(job.hits[1].at, 15.003, 1e-6, "along")
        eq(job.hits[1].edge.street.name, "Dense")
        -- By hand: every segment of the stretch is looked at (the junction with Out takes a few hundred of the last ones off the 12,000) and a
        -- step is 120 of them: at least that many over 120 steps.
        local segments = #job.hits[1].edge.pts / 2 - 1
        eq(segments > n * 0.95, true, "segments " .. segments)
        eq(steps >= segments / 120, true, "steps " .. steps .. " for " .. segments .. " segments")
        -- A step of at most 120 projections of about 100 instructions each.
        eq(most < 20000, true, "the busiest step: " .. most .. " instructions")
        -- The same answer as one call.
        local whole = Roads.near(1015.003, 1000.2)
        eq(whole[1].edge, job.hits[1].edge) near(whole[1].at, job.hits[1].at, 1e-9)
    end
end)

test("a route's first steps look for the two nearest roads in steps of their own, and the route found is the same", function()
    dense(3000)
    local step, out = Roads.routeJob(1005.003, 1000.2, 1400, 1000.2, { objective = "short" })
    local steps, most, last = 0, 0, 0
    while true do
        local cost, done = instructions(step)
        steps = steps + 1
        -- The step that writes the route out is not one of the first: it writes a point for each of the segments driven along (a leg through a
        -- stretch of 3,000 segments), which is the route's own work and not what is looked at here.
        if done then last = cost break end
        most = math.max(most, cost)
        if steps > 10000 then error("a job that does not end") end
    end
    assert(out.route, tostring(out.why))
    -- From (1005, 1000) to (1400, 1000) along the line: 395 tiles, the start 0.2 off the road and the end 0.2.
    near(out.route.length, 395, 0.5, "length")
    -- The first look is 3,000 segments in one or two cells (at least 25 steps of 120); no step before the one that writes the route is more than
    -- the job's bound or a leg's own step.
    eq(most < 40000, true, "the busiest step of the route search before the last: " .. most .. " instructions (the last " .. last .. ")")
    eq(steps > 25, true, "steps " .. steps)
    local whole = Roads.route(1005.003, 1000.2, 1400, 1000.2, { objective = "short" })
    near(whole.length, out.route.length, 1e-9)
end)

-- What Roads.near is to give, worked out from the definition by measuring every stretch: the nearest, those among the `limit` nearest that are
-- within 12 tiles of it, and the nearest on the main network (when within reach). As distances, since two stretches equally near are either's.
local function expectedHits(x, y, limit, reach)
    local all, main = {}, nil
    for _, e in ipairs(Roads.edges) do
        local d = brute(e, x, y)
        if d <= reach then
            all[#all + 1] = { d = d, e = e }
            if e.a.part == Roads.main and (not main or d < main.d) then main = { d = d, e = e } end
        end
    end
    table.sort(all, function(a, b) return a.d < b.d end)
    local out = {}
    for i = 1, math.min(limit, #all) do
        if i == 1 or all[i].d <= all[1].d + 12 then out[#out + 1] = all[i].d end
    end
    return out, main and main.d
end
local function sameSet(hits, x, y, limit, reach, what)
    local want, wantMain = expectedHits(x, y, limit, reach)
    local got, gotMain = {}, nil
    for _, h in ipairs(hits) do
        got[#got + 1] = h.d
        if h.edge.a.part == Roads.main and (not gotMain or h.d < gotMain) then gotMain = h.d end
    end
    table.sort(got)
    -- The main network's nearest is in the answer even where it is not among the nearest: it is one more.
    local n = #want
    if wantMain then
        local present = false
        for _, d in ipairs(want) do if math.abs(d - wantMain) < 1e-9 then present = true end end
        if not present then want[#want + 1] = wantMain end
    end
    table.sort(want)
    eq(#got, #want, what .. ": " .. #got .. " roads, " .. #want .. " wanted")
    for i = 1, #want do near(got[i], want[i], 1e-6, what .. " road " .. i) end
end

test("near gives the whole answer: the nearest, those within 12 tiles of it, and the nearest on the main network", function()
    -- Four roads, 120, 129.5, 165.46 and 179.6 tiles from (1063, 1063): the 129.5 one is within 12 of the 120 one and is in the answer, the others are not.
    Roads.build({
        { name = "A", width = 6, pts = { 880, 1183, 1300, 1183 } },     -- 120 below the point; crosses D
        { name = "B", width = 6, pts = { 900, 933.5, 1300, 933.5 } },   -- 129.5 above it
        { name = "C", width = 6, pts = { 900, 1228.46, 1300, 1228.46 } }, -- 165.46
        { name = "D", width = 6, pts = { 883.4, 900, 883.4, 1300 } },   -- 179.6 to the left; crosses A and C
    })
    local hits = Roads.near(1063, 1063, 3, 1500)
    sameSet(hits, 1063, 1063, 3, 1500, "four roads")
    local ds = {}
    for _, h in ipairs(hits) do ds[#ds + 1] = string.format("%.2f", h.d) end
    table.sort(ds)
    eq(table.concat(ds, ","), "120.00,129.50", "by hand: 120 and 129.5 (within 12), not 165.46 or 179.6 (the main network's nearest is one of the two)")
    -- And over random points of a network of long stretches: the whole set, not only the nearest.
    network()
    random = T.seeded(79)
    for _ = 1, 120 do
        local x, y = random(-900, 31000), random(3000, 8000)
        local limit = random(1, 4)
        sameSet(Roads.near(x, y, limit, 1500), x, y, limit, 1500, "(" .. x .. "," .. y .. ") limit " .. limit)
    end
end)

test("with thousands of roads to look at, none of them in the answer, the last step does not sort them and no step is long", function()
    -- 3,000 isolated tracks of 3 tiles, 12 apart, around the point, and the main network (a chain of 40 roads) 1,000 tiles off: the look goes on past all of them.
    local streets = {}
    for i = 0, 2999 do
        local x, y = 1000 + (i % 55) * 12, 1000 + math.floor(i / 55) * 12
        streets[#streets + 1] = { name = "T" .. i, width = 6, pts = { x, y, x + 3, y } }
    end
    for c = 0, 39 do streets[#streets + 1] = { name = "M" .. c, width = 6, pts = { 1000 + c * 30, 2200, 1000 + (c + 1) * 30, 2200 } } end
    Roads.build(streets)
    local job = Roads.nearJob(1330, 1330, 3, 1500)
    local steps, most, last = 0, 0, 0
    while true do
        local cost, done = instructions(job.step)
        steps = steps + 1
        if done then last = cost break end
        most = math.max(most, cost)
        if steps > 100000 then error("a job that does not end") end
    end
    eq(job.hits[#job.hits].edge.street.name:sub(1, 1), "M", "the main network's nearest is in the answer")
    sameSet(job.hits, 1330, 1330, 3, 1500, "tracks")
    -- Before: 327,662 instructions in the last step (a sort of the 3,000 found); 20,055 now.
    eq(last < 25000, true, "the last step: " .. last)
    eq(most < 20000, true, "the busiest step before it: " .. most)
end)

test("a saved road choice is looked for once, until the roads are made again", function()
    Roads.build({ { name = "Long Rd", width = 6, pts = { 0, 0, 400, 0 } } })
    local k = { street = "Long Rd", x = 200, y = 1 }
    local calls = 0
    local real = Roads.near
    Roads.near = function(...) calls = calls + 1 return real(...) end
    local edge = Roads.fromKey(k)
    eq(edge ~= nil, true) eq(Roads.fromKey(k), edge) eq(Roads.fromKey({ street = "Long Rd", x = 200, y = 1 }), edge, "by what the key says, not the table")
    eq(calls, 1, "one look at the map")
    eq(Roads.fromKey({ street = "Other Rd", x = 200, y = 1 }), nil) eq(Roads.fromKey({ street = "Other Rd", x = 200, y = 1 }), nil)
    eq(calls, 2, "a road that is not there is looked for once too")
    Roads.build({ { name = "Long Rd", width = 6, pts = { 0, 0, 400, 0 } } })
    eq(Roads.fromKey(k) ~= nil, true) eq(calls, 3, "the roads made again: looked for again")
    Roads.near = real
end)

test("near on a map with no road within reach says none, and one on a road says that road", function()
    Roads.build({ { name = "Long Rd", width = 6, pts = zig(300, 10, 5000, 6) } })
    eq(#Roads.near(100000, 100000, 3, 1500), 0)
    local hits = Roads.near(1500, 5003)
    eq(#hits, 1) eq(hits[1].edge.street.name, "Long Rd")
end)

-- 3. What a remembered container and a building hold, kept as text ----------------------------------------------------
test("a remembered container holds its items as one string, in the order the file lists them; counts and finds read it", function()
    Memory.reset()
    local r = Memory.observe({ key = "world:1:1:0:#0:furn_c:0:crate", x = 10, y = 10, z = 0, type = "crate", items = { ["Base.Nails"] = 20, ["Base.Axe"] = 1 }, count = 21, at = 1 }, true)
    eq(r.held, "|Base.Axe=1|Base.Nails=20|", "names in order, a bar either side")
    eq(r.items, nil, "no table of them")
    eq(Memory.countOf(r, "Base.Axe"), 1) eq(Memory.countOf(r, "Base.Nails"), 20) eq(Memory.countOf(r, "Base.Nail"), 0, "a name is not a prefix") eq(Memory.countOf(r, "Axe"), 0)
    eq(Memory.itemCount(r), 2)
    local items = Memory.itemsOf(r)
    eq(items["Base.Axe"], 1) eq(items["Base.Nails"], 20) eq(Tables.count(items), 2)
    -- The index by item: both names point at it, and the nearest holding Nails counts 20.
    eq(Memory.holder("Base.Axe", "world:1:1:0:#0:furn_c:0:crate"), r) eq(Memory.holder("Base.Nails", "world:1:1:0:#0:furn_c:0:crate"), r)
    local best, total = Memory.holding({ "Base.Nails" }, 0, 0, 5)
    eq(total, 1) eq(best[1].count, 20) eq(best[1].record, r)
    -- Seen again with Nails gone: a change of 20 nails removed, 3 hammers added, and the indexes follow.
    local again, change = Memory.observe({ key = "world:1:1:0:#0:furn_c:0:crate", x = 10, y = 10, z = 0, type = "crate", items = { ["Base.Axe"] = 1, ["Base.Hammer"] = 3 }, count = 4, at = 5 }, true)
    eq(again.held, "|Base.Axe=1|Base.Hammer=3|")
    eq(change.removed["Base.Nails"], 20) eq(change.added["Base.Hammer"], 3)
    eq(Memory.holder("Base.Nails", "world:1:1:0:#0:furn_c:0:crate"), nil, "no longer held") eq(Memory.holder("Base.Hammer", "world:1:1:0:#0:furn_c:0:crate"), again)
    -- Nothing in it: a string with nothing in it, not a table.
    local empty = Memory.observe({ key = "world:2:2:0:#0:furn_c:0:crate", x = 20, y = 20, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
    eq(empty.held, "") eq(Memory.itemCount(empty), 0) eq(Memory.countOf(empty, "Base.Axe"), 0) eq(Tables.count(Memory.itemsOf(empty)), 0)
end)

test("a name or count that cannot be kept in a string stays a table, and works the same", function()
    Memory.reset()
    local r = Memory.observe({ key = "world:1:1:0:#0:furn_c:0:crate", x = 10, y = 10, z = 0, type = "crate", items = { ["Mod.A=B"] = 2, ["Mod.C|D"] = 1, ["Base.Axe"] = 1.5 }, count = 4, at = 1 }, true)
    eq(r.held, nil) eq(type(r.items), "table")
    eq(Memory.countOf(r, "Mod.A=B"), 2) eq(Memory.countOf(r, "Base.Axe"), 1.5) eq(Memory.itemCount(r), 3) eq(Memory.itemsOf(r), r.items)
    eq(Memory.holder("Mod.C|D", "world:1:1:0:#0:furn_c:0:crate"), r)
end)

-- The text of the newest whole copy of one of the module's files, as the core Store keeps it (a header, the rows, the end marker).
local function savedText(name)
    local best, newest = nil, -1
    for _, which in ipairs({ "a", "b" }) do
        local text = game.files[Store.root .. Files.path(name) .. "." .. which .. ".txt"]
        local revision = text and tonumber(text:match("^SN|%d+|(%d+)|"))
        if revision and revision > newest then best, newest = text, revision end
    end
    return best
end

test("what is saved is the file as before: the items one string, the bars of the memory left off, an empty one an empty object", function()
    game.files = {} Memory.reset()
    Memory.observe({ key = "world:1:1:0:#0:furn_c:0:crate", x = 1, y = 1, z = 0, type = "crate", items = { ["Base.Nails"] = 20, ["Base.Axe"] = 1 }, count = 21, at = 1 }, true)
    Memory.observe({ key = "world:2:2:0:#0:furn_c:0:crate", x = 2, y = 2, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
    Memory.observe({ key = "world:3:3:0:#0:furn_c:0:crate", x = 3, y = 3, z = 0, type = "crate", items = { ["Mod.A=B"] = 2 }, count = 2, at = 1 }, true)
    Memory.save()
    local text = savedText("seen-0_0")
    assert(text, "the cell's file was written")
    -- As the file holds it ("Base.Axe=1|Base.Nails=20", Memory.pack): one string and no table.
    eq(text:find('"held":"Base.Axe=1|Base.Nails=20"', 1, true) ~= nil, true, "held as before")
    eq(text:find("|Base.Axe", 1, true), nil, "no bar before the first name")
    eq(text:find('"items":' .. Json.encode({}), 1, true) ~= nil, true, "an empty one as an empty object, as before")
    eq(text:find('"items":' .. Json.encode({ ["Mod.A=B"] = 2 }), 1, true) ~= nil, true, "one that cannot be a string as an object, as before")
    -- And read back as they were.
    Memory.reset() Memory.load()
    local a, b, c = Memory.find("world:1:1:0:#0:furn_c:0:crate", 1, 1), Memory.find("world:2:2:0:#0:furn_c:0:crate", 2, 2), Memory.find("world:3:3:0:#0:furn_c:0:crate", 3, 3)
    eq(a.held, "|Base.Axe=1|Base.Nails=20|") eq(Memory.countOf(a, "Base.Nails"), 20)
    eq(b.held, "") eq(Memory.itemCount(b), 0)
    eq(c.held, nil) eq(Memory.countOf(c, "Mod.A=B"), 2)
    eq(Memory.holder("Base.Axe", "world:1:1:0:#0:furn_c:0:crate"), a)
end)

test("a file's rows are read: held as a string, as an object, and a count missing is worked out", function()
    game.files = {} Memory.reset()
    Files.save("seen-0_0", {
        { key = "world:1:1:0:#0:furn_c:0:crate", x = 1, y = 1, z = 0, type = "crate", held = "Base.Axe=1|Base.Nails=20", count = 21, at = 1 },
        { key = "world:2:2:0:#0:furn_c:0:crate", x = 2, y = 2, z = 0, type = "crate", items = { ["Base.Axe"] = 2, ["Base.Saw"] = 1 }, at = 1 },
    })
    Files.save("cells", { { cell = "0_0" } })
    Memory.load()
    local a, b = Memory.find("world:1:1:0:#0:furn_c:0:crate", 1, 1), Memory.find("world:2:2:0:#0:furn_c:0:crate", 2, 2)
    eq(a.held, "|Base.Axe=1|Base.Nails=20|") eq(a.count, 21)
    eq(b.held, "|Base.Axe=2|Base.Saw=1|") eq(b.count, 3, "worked out: 2 + 1")
    eq(Memory.total, 2)
end)

test("a row whose held is not a string is kept aside, and the rows after it still load", function()
    game.files = {} Memory.reset()
    local bad = { key = "world:1:1:0:#0:furn_c:0:bad", x = 1, y = 1, z = 0, type = "crate", held = true, items = { ["Base.Axe"] = 1 }, count = 1, at = 1 }
    local good = { key = "world:2:2:0:#0:furn_c:0:good", x = 2, y = 2, z = 0, type = "crate", held = "Base.Nails=20", count = 20, at = 1 }
    Files.save("seen-0_0", { bad, good })
    Files.save("cells", { { cell = "0_0" } })
    -- A vehicle whose cargo has the same fault, before one whose cargo is fine, and a container in another cell after them.
    local cargoBad = { key = "world:5:5:0:#0:furn_c:0:cb", x = 5, y = 5, z = 0, type = "trunk", held = true, items = { ["Base.Axe"] = 1 }, count = 1, at = 1 }
    local cargoGood = { key = "world:6:6:0:#0:furn_c:0:cg", x = 6, y = 6, z = 0, type = "trunk", items = { ["Base.Saw"] = 2 }, count = 2, at = 1 }
    Files.save("vehicles", { { key = "v1", x = 5, y = 5, cargo = { trunk = cargoBad } }, { key = "v2", x = 6, y = 6, cargo = { trunk = cargoGood } } })
    Files.save("seen-0_1", { { key = "world:3:400:0:#0:furn_c:0:later", x = 3, y = 400, z = 0, type = "crate", held = "Base.Saw=1", count = 1, at = 1 } })
    Files.save("cells", { { cell = "0_0" }, { cell = "0_1" } })
    local ok, why = pcall(Memory.load)
    eq(ok, true, tostring(why))
    eq(Memory.find("world:1:1:0:#0:furn_c:0:bad", 1, 1), nil) eq(Memory.countOf(Memory.find("world:2:2:0:#0:furn_c:0:good", 2, 2), "Base.Nails"), 20)
    eq(Memory.countOf(Memory.find("world:3:400:0:#0:furn_c:0:later", 3, 400), "Base.Saw"), 1, "a container after it still loaded")
    eq(Memory.vehicles.v1, nil) assert(Memory.vehicles.v2, "the vehicle whose cargo is fine") eq(Memory.countOf(Memory.vehicles.v2.cargo.trunk, "Base.Saw"), 2)
    -- Both lines are kept, as the store keeps a line it cannot read: whole in a damaged copy, before the file is next written.
    Memory.dirtyCells["0_0"], Memory.dirty = true, true
    Memory.save()
    local kept = {}
    for path, text in pairs(game.files) do if path:find(".damaged", 1, true) then kept[#kept + 1] = text end end
    local all = table.concat(kept, "\n")
    eq(all:find('"key":"world:1:1:0:#0:furn_c:0:bad"', 1, true) ~= nil, true, "the container row is kept") eq(all:find('"key":"v1"', 1, true) ~= nil, true, "the vehicle row is kept")
end)

-- 3. The readers of what is held: no walk of the containers for a total, and no string work for the ones that are not shown ---------------
local Search = require "SecondNature/Map/Search"

local function observe(key, x, y, items, at)
    local n = 0
    for _, c in pairs(items) do n = n + c end
    return Memory.observe({ key = key, x = x, y = y, z = 0, type = "crate", items = items, count = n, at = at }, true)
end

test("the by-item index keeps each item's total and newest look as containers come and go", function()
    Memory.reset()
    local a = observe("a", 10, 10, { ["Base.Nails"] = 20, ["Base.Axe"] = 1 }, 5)
    local b = observe("b", 20, 20, { ["Base.Nails"] = 5 }, 9)
    local c = observe("c", 30, 30, { ["Base.Nails"] = 1, ["Mod.A=B"] = 4 }, 7)
    local n, newest = Memory.seenOf("Base.Nails")
    eq(n, 26) eq(newest, 9)
    n, newest = Memory.seenOf("Base.Axe") eq(n, 1) eq(newest, 5)
    n, newest = Memory.seenOf("Mod.A=B") eq(n, 4) eq(newest, 7, "a name kept in a table counts too")
    n, newest = Memory.seenOf("Base.Saw") eq(n, 0) eq(newest, nil)
    -- The newest look is let go (ignored): the total drops by what it held and the newest is the next one.
    Memory.setFlag(b, "ignored", true)
    n, newest = Memory.seenOf("Base.Nails") eq(n, 21) eq(newest, 7)
    Memory.setFlag(b, "ignored", nil)
    n, newest = Memory.seenOf("Base.Nails") eq(n, 26) eq(newest, 9, "put back")
    -- A container seen again with other contents replaces what it held, and its look is the newest.
    a = observe("a", 10, 10, { ["Base.Nails"] = 2, ["Base.Saw"] = 3 }, 12)
    n, newest = Memory.seenOf("Base.Nails") eq(n, 8) eq(newest, 12)
    n, newest = Memory.seenOf("Base.Axe") eq(n, 0) eq(newest, nil)
    n, newest = Memory.seenOf("Base.Saw") eq(n, 3) eq(newest, 12)
    -- Forgotten, and gone.
    Memory.forget(c) Memory.setGone(b)
    n, newest = Memory.seenOf("Base.Nails") eq(n, 2) eq(newest, 12)
    n = Memory.seenOf("Mod.A=B") eq(n, 0)
    -- The same call twice, or taking out what is not in, changes nothing.
    Memory.setFlag(a, "mine", true) Memory.setFlag(a, "mine", true)
    n = Memory.seenOf("Base.Nails") eq(n, 2)
end)

test("a count by a name with punctuation in it is that name's, not a pattern's", function()
    Memory.reset()
    local r = observe("p1", 5, 5, { ["Mod.A-B+C(1)"] = 7, ["Mod.AxB+C(1)"] = 2, ["Base.100%"] = 3 }, 1)
    local countOf = Memory.counter("Mod.A-B+C(1)")
    eq(countOf(r), 7) eq(Memory.counter("Mod.AxB+C(1)")(r), 2) eq(Memory.counter("Base.100%")(r), 3) eq(Memory.counter("Mod.A-B")(r), 0)
    eq(Memory.countOf(r, "Mod.A-B+C(1)"), 7)
end)

-- Library calls: every function of `string`, and tonumber, called through their tables, counted.
local function libraryCalls(fn)
    local n, real = 0, {}
    for name, f in pairs(string) do
        if type(f) == "function" then real[name] = f string[name] = function(...) n = n + 1 return f(...) end end
    end
    local realNumber = tonumber
    tonumber = function(...) n = n + 1 return realNumber(...) end
    local ok, a, b, c = pcall(fn)
    for name, f in pairs(real) do string[name] = f end
    tonumber = realNumber
    if not ok then error(a, 0) end
    return n, a, b, c
end

test("at 6,000 remembered containers a search and an item's card take no more of a step than at none, and the string work is the nearest rows'", function()
    if not T.isPlain then T.skip("counts instructions (debug.sethook): plain Lua only") end
    T.index()
    local Items = require "SecondNature/Map/Items"
    -- 6,000 containers, each holding Nails (Base.Nails, the group "Nails" has two types) among twelve things, 1 to 40 of each.
    local function fill(n)
        Memory.reset()
        for i = 1, n do
            local items = { ["Base.Nails"] = 1 + i % 40, ["Base.Hammer"] = 1 }
            for k = 1, 10 do items["Base.Thing" .. ((i * 7 + k) % 300)] = k end
            observe("k" .. i, (i % 100) * 20, math.floor(i / 100) * 20, items, i / 10)
        end
    end
    local function search(text)
        local job = Search.job(text, 0, 0, 60, { now = 1000 })
        local most, mostCalls, steps = 0, 0, 0
        while true do
            local calls, done
            local cost
            calls, cost, done = libraryCalls(function()
                local n, finished = instructions(job.step)
                return n, finished
            end)
            steps = steps + 1
            if cost > most then most = cost end
            if calls > mostCalls then mostCalls = calls end
            if done then break end
            if steps > 100000 then error("a search that does not end") end
        end
        return most, mostCalls, job
    end
    fill(0)
    local most0, calls0 = search("nails")
    fill(6000)
    local most, calls, job = search("nails")
    -- The result still says how many were seen: 6,000 containers holding 1 + i % 40 nails each, i = 1 to 6,000: 150 whole cycles of 40
    -- (each adds 1 + ... + 40 = 820) = 123,000.
    local found
    for _, r in ipairs(job.results) do if r.kind == "item" and r.title == "Nails" then found = r end end
    assert(found, "Nails is a result") eq(found.seen, 123000)
    eq(most / most0 < 1.35, true, "the busiest step: " .. most0 .. " instructions with none, " .. most .. " with 6,000")
    eq(calls <= calls0 + 5, true, "library calls in the busiest step: " .. calls0 .. " with none, " .. calls .. " with 6,000")
    -- The item's card: the nearest 60 of the 6,000 in steps of 100, with no string work but at the end, for those 60 and the two types.
    local group = Items.byName["Nails"]
    local hold = Memory.holdingJob(group.types, 0, 0)
    local mostStep, mostLib, steps = 0, 0, 0
    while true do
        local lib, cost, done = libraryCalls(function() local n, finished = instructions(hold.step) return n, finished end)
        steps = steps + 1
        if cost > mostStep then mostStep = cost end
        if lib > mostLib then mostLib = lib end
        if done then break end
    end
    eq(hold.total, 6000) eq(#hold.rows, 60)
    -- Kahlua has no `next`: a type's holders are put in an array in a step of their own, which is looked at 100 a step: for the first type 1 + 60, for
    -- the second (which holds none) 1 + 1, and one to count the nearest.
    eq(steps, 64, "steps")
    -- Nearest first: the containers are 20 tiles apart on a grid from (0, 0), so the nearest is the one at the origin's corner.
    eq(hold.rows[1].d <= hold.rows[2].d and hold.rows[59].d <= hold.rows[60].d, true)
    eq(hold.rows[1].d, 20, "the nearest are (20, 0) and (0, 20)")
    -- the holders put in an array in one step (4 instructions each: 24,035 for 6,000), then 100 records a step at about 45 instructions each (4,200 a step,
    -- 10,585 in the first, where sixty go in their place); the last step counts 60 rows with two types: 120 matches and 120 tonumbers at most.
    eq(mostStep < 26000, true, "the busiest step of the card: " .. mostStep)
    eq(mostLib <= 300, true, "library calls in the busiest step of the card: " .. mostLib)
end)

test("a container's last change and what its food becomes are kept as strings, written as the tables the file has, read back the same", function()
    game.files = {} Memory.reset()
    observe("world:1:1:0:#0:furn_c:0:crate", 1, 1, { ["Base.Nails"] = 20, ["Base.Ice"] = 1 }, 5)
    local r, change = Memory.observe({ key = "world:1:1:0:#0:furn_c:0:crate", x = 1, y = 1, z = 0, type = "crate", items = { ["Base.Nails"] = 17, ["Base.Hammer"] = 3 }, count = 20, at = 9,
        becomes = { ["Base.Ice"] = "Base.Water" } }, true)
    -- What the caller gets is the tables; what the record keeps is strings, and its own.
    eq(change.added["Base.Hammer"], 3) eq(change.removed["Base.Nails"], 3) eq(change.removed["Base.Ice"], 1)
    eq(r.change.added, "|Base.Hammer=3|") eq(r.change.removed, "|Base.Ice=1|Base.Nails=3|") eq(r.change.at, 9) eq(r.change.since, 5)
    eq(r.becomes, "|Base.Ice=Base.Water|")
    local tables = Memory.changeOf(r)
    eq(tables.added["Base.Hammer"], 3) eq(tables.removed["Base.Ice"], 1) eq(tables.removed["Base.Nails"], 3) eq(Memory.becomesOf(r)["Base.Ice"], "Base.Water")
    -- The one the caller holds is changed afterwards (Watch says who else was near): the record says it too only where Watch passes it on.
    change.others = "seen"
    eq(r.change.others, nil, "a copy: Watch sets it on both")
    -- Saved as before: the maps as objects, the food's declaration as an object.
    Memory.save()
    local text = savedText("seen-0_0")
    eq(text:find('"added":' .. Json.encode({ ["Base.Hammer"] = 3 }), 1, true) ~= nil, true, text)
    eq(text:find('"becomes":' .. Json.encode({ ["Base.Ice"] = "Base.Water" }), 1, true) ~= nil, true, text)
    eq(text:find('"removed":' .. Json.encode({ ["Base.Ice"] = 1, ["Base.Nails"] = 3 }), 1, true) ~= nil or text:find('"removed":' .. Json.encode({ ["Base.Nails"] = 3, ["Base.Ice"] = 1 }), 1, true) ~= nil, true, text)
    Memory.reset() Memory.load()
    local back = Memory.find("world:1:1:0:#0:furn_c:0:crate", 1, 1)
    eq(back.change.added, "|Base.Hammer=3|") eq(back.becomes, "|Base.Ice=Base.Water|")
    eq(Memory.changeOf(back).removed["Base.Nails"], 3)
    -- A map that cannot be a string stays a table, and reads the same.
    local odd = Memory.observe({ key = "world:2:2:0:#0:furn_c:0:crate", x = 2, y = 2, z = 0, type = "crate", items = { ["Mod.A=B"] = 1 }, count = 1, at = 1 }, true)
    local again, ch = Memory.observe({ key = "world:2:2:0:#0:furn_c:0:crate", x = 2, y = 2, z = 0, type = "crate", items = { ["Mod.A=B"] = 3 }, count = 3, at = 2 }, true)
    eq(type(again.change.added), "table") eq(Memory.changeOf(again).added["Mod.A=B"], 2)
end)

test("a step of the nearest-road look is bounded where thousands of stretches share cells: every entry of a list is charged, duplicates too", function()
    -- 3,000 horizontal streets of 600 tiles, 0.05 apart: each is in the ten cells it crosses, so every cell lists thousands of them, and a ring walks
    -- the same ones again (the review measured 229,464 instructions in one step with the entries it had already seen not charged).
    local streets = {}
    -- (3,000 in plain Lua, where the work of a step is counted; the game's Kahlua is far slower, and 600 are as many as it needs.)
    local count, middle = 3000, 1075
    if not T.isPlain then count, middle = 600, 1015 end
    for i = 0, count - 1 do streets[#streets + 1] = { name = "H" .. i, width = 6, pts = { 1000, 1000 + i * 0.05, 1600, 1000 + i * 0.05 } } end
    Roads.build(streets)
    local job = Roads.nearJob(1300, middle)
    local steps, most = 0, 0
    while true do
        local cost, done = instructions(job.step)
        steps, most = steps + 1, math.max(most, cost)
        if done then break end
        if steps > 100000 then error("a job that does not end") end
    end
    eq(job.hits[1] ~= nil, true) near(job.hits[1].d, 0, 3, "the nearest is one of them")
    eq(most < 30000, true, "the busiest step: " .. most .. " instructions in " .. steps .. " steps")
end)

test("the freshest look is the newest whatever was let go before it, and nothing is looked for again", function()
    Memory.reset()
    observe("a", 10, 10, { ["Base.Nails"] = 5 }, 5)
    observe("b", 20, 20, { ["Base.Nails"] = 5 }, 9)
    -- b looked at again, later: the old b is let go (it was the newest) and the new one is newer.
    observe("b", 20, 20, { ["Base.Nails"] = 6 }, 12)
    eq(Memory.itemNewestStale["Base.Nails"], nil, "nothing is stale: the new look is the newest")
    local n, newest = Memory.seenOf("Base.Nails")
    eq(n, 11) eq(newest, 12)
    -- Looked at again at the same time stamp: still the newest.
    observe("b", 20, 20, { ["Base.Nails"] = 7 }, 12)
    eq(Memory.itemNewestStale["Base.Nails"], nil)
    -- An older one replacing the newest leaves the newest to be looked for, once.
    observe("b", 20, 20, { ["Base.Nails"] = 8 }, 7)
    eq(Memory.itemNewestStale["Base.Nails"], true)
    n, newest = Memory.seenOf("Base.Nails") eq(n, 13) eq(newest, 7)
    eq(Memory.itemNewestStale["Base.Nails"], nil)
end)

test("the by-item index is a set by key: a record is in it once, put in and taken out whatever the number of holders, found by key", function()
    Memory.reset()
    local made = {}
    for i, key in ipairs({ "k5", "k1", "k9", "k3", "k7" }) do made[key] = observe(key, i, i, { ["Base.Nails"] = i }, i) end
    for key, r in pairs(made) do eq(Memory.holder("Base.Nails", key), r, key) end
    eq(Memory.holder("Base.Nails", "k2"), nil) eq(Memory.holder("Base.Saw", "k1"), nil)
    local function keys()
        local out = {}
        for key in pairs(Memory.byItem["Base.Nails"]) do out[#out + 1] = key end
        table.sort(out)
        return table.concat(out, ",")
    end
    eq(keys(), "k1,k3,k5,k7,k9")
    -- Taken out and put back: once each.
    Memory.setFlag(made.k5, "ignored", true) Memory.setFlag(made.k1, "ignored", true) Memory.setFlag(made.k9, "ignored", true)
    eq(keys(), "k3,k7")
    eq(Memory.seenOf("Base.Nails"), 9, "k3 held 4 (it came fourth), k7 held 5")
    Memory.setFlag(made.k5, "ignored", nil) Memory.setFlag(made.k5, "mine", true) Memory.setFlag(made.k5, "mine", nil)
    eq(keys(), "k3,k5,k7", "once")
    -- Seen again: the new record is in the slot of the old one.
    local again = observe("k3", 3, 3, { ["Base.Nails"] = 40 }, 20)
    eq(Memory.holder("Base.Nails", "k3"), again) eq(Memory.seenOf("Base.Nails"), 40 + 1 + 5, "k3 40, k5 1, k7 5")
end)

test("one record seen again costs the same with 6,000 containers holding the same dozen items as with 60", function()
    if not T.isPlain then T.skip("counts instructions (debug.sethook): plain Lua only") end
    local function many(n)
        Memory.reset()
        for i = 1, n do
            local items = {}
            for k = 1, 12 do items["Base.Shared" .. k] = 1 + (i + k) % 5 end
            observe("k" .. i, i, i, items, i)
        end
        local items = {}
        for k = 1, 12 do items["Base.Shared" .. k] = 9 end
        local cost = instructions(function() observe("k" .. math.floor(n / 2), 1, 1, items, n + 1) end)
        return cost
    end
    local small, big = many(60), many(6000)
    -- A record out of 12 sets and into them: a few dozen instructions each, not a move of the holders after it (an array in key order moved 143,976 slots).
    eq(big < 20000, true, "6,000 containers: " .. big) eq(big / small < 1.5, true, small .. " with 60, " .. big .. " with 6,000")
end)


test("a building holds its rooms as one string; counts and kinds read it; one that cannot be a string stays a table", function()
    local function def(x, y, ...)
        local rooms = {}
        for _, n in ipairs({ ... }) do rooms[#rooms + 1] = T.room(n) end
        return { getRooms = function() return T.list(rooms) end, getX = function() return x end, getY = function() return y end, getX2 = function() return x + 10 end, getY2 = function() return y + 10 end }
    end
    World.reset()
    local step = World.builder(T.list({ def(0, 0, "kitchen", "bedroom", "bedroom"), def(100, 0, "weird=room", "weird=room", "hall"), def(200, 0, "bathroom") }))
    while not step() do end
    local a, b, c = World.buildings[1], World.buildings[2], World.buildings[3]
    eq(a.rooms, "|bedroom=2|kitchen=1|", "names in order")
    eq(World.roomCount(a, "bedroom"), 2) eq(World.roomCount(a, "kitchen"), 1) eq(World.roomCount(a, "bath"), 0) eq(World.roomCount(a, "bed"), 0, "not a prefix")
    eq(World.roomTotal(a), 3) eq(Tables.count(World.roomsOf(a)), 2)
    eq(type(b.rooms), "table", "a name with an equals sign stays a table")
    eq(World.roomCount(b, "weird=room"), 2) eq(World.roomTotal(b), 3)
    eq(World.roomCount(c, "bathroom"), 1)
    -- No room count, lowest level or first level on a building above ground: they were fields a building paid for and nothing read.
    eq(a.roomCount, nil) eq(a.minZ, nil) eq(a.firstZ, nil)
    -- The middle of the box is worked out where it is asked for: (0 + 10) / 2, (0 + 10) / 2 for the first (the stand-in's boxes are 10 wide), not a field.
    eq(rawget(a, "cx"), nil) eq(rawget(a, "cy"), nil) eq(a.cx, 5) eq(a.cy, 5) eq(b.cx, 105) eq(c.cx, 205)
    -- What a search reads: kinds of room by building, and the kind and title worked out from the rooms.
    eq(World.byRoom.bedroom[1], 1) eq(World.frequency.bedroom, 1)
    eq(Kinds.title(a), "UI_SecondNature_map_House", "a bedroom: a house (the stand-in game returns the key)")
end)

-- 4. The listed place's subtitle at large text: not here. The three tests that were here (the states whole and the category first, the
-- shorter wording of the kind and the age, the row drawn with it) were about the former panel rows' own subtitle fitting (Rows.subText).
-- The search rows now say the subtitle in full under the title and the core's rows break it to the room they have, so a word is never cut
-- (Map/UI/SearchBox.lua `subtitle`); the core suites (tests/core/ui) test the rows' wrapping.

T.finish()
