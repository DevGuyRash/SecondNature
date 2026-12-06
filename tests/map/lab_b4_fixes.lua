-- Fixes for what lab batch 4 found in the game: (1) a crash in the middle of the container memory's own write is recorded;
-- (2) steps are bounded by time as well as by units, and the rows that made single units dear are split; (3) a setting the
-- server does not allow is refused. Expected values are worked out by hand from the reports and the design, never taken from
-- the code under test.
--   lua5.1 tests/map/lab_b4_fixes

local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
local logger = T.quietLog()

-- A disk that can be cut: every open of a file for writing (which empties it) and every write is one event, and from the
-- event `crashAt` nothing more reaches it. `ledgerOpens` lists the event each ledger copy and `cellOpens` each memory cell copy
-- was opened at (the core Store writes one of a file's two copies a save, the one that is not the newest).
local game = T.installGame()
local disk, events, crashAt = {}, 0, nil
-- Paths (parts of them) that take nothing: opened they are emptied, and every write to them is lost, as a full disk does.
local failing = {}
local function takes(path)
    for part in pairs(failing) do if string.find(path, part, 1, true) then return false end end
    return true
end
local ledgerOpens, cellOpens = {}, {}
local function event()
    events = events + 1
    return not (crashAt and events >= crashAt)
end
-- The game's file API at its boundary, as core support has it (a name with ".." or an extension outside txt and ini is
-- refused; a reader of a missing file is nil), over this disk.
local function usable(name)
    if type(name) ~= "string" or name:find("..", 1, true) then return false end
    local extension = name:match("%.([%w]+)$")
    return extension == "txt" or extension == "ini"
end
function getFileWriter(path, createFolders, append)
    if not usable(path) then return nil end
    if event() and not (append and disk[path]) then disk[path] = "" end
    if string.find(path, "/rounds.", 1, true) then ledgerOpens[#ledgerOpens + 1] = events end
    if string.find(path, "/seen-", 1, true) then cellOpens[#cellOpens + 1] = events end
    return {
        write = function(_, s) if event() and takes(path) then disk[path] = (disk[path] or "") .. s end end,
        close = function() end,
    }
end
function getFileReader(path)
    if not usable(path) or disk[path] == nil then return nil end
    local position, text = 1, disk[path]
    return {
        readLine = function()
            if position > #text then return nil end
            local stop = text:find("\n", position, true)
            local line = text:sub(position, (stop or #text + 1) - 1)
            position = (stop or #text) + 1
            return line
        end,
        close = function() end,
    }
end
local hour = 100
-- The game's clock, as the game's code and every step's own clock ask for it: it moves a hundredth of a millisecond a look.
local ms = 0
function getTimestampMs() ms = ms + 0.01 return ms end
function getGameTime() return { getWorldAgeHours = function() return hour end } end
function isGamePaused() return false end
function getSpecificPlayer() return nil end

T.installUI()
local Json = require "SecondNature/Core/Lang/Json"
local Files = require "SecondNature/Map/Files"
local Memory = require "SecondNature/Core/World/Memory"
local Journal = require "SecondNature/Map/Journal"
local Revisit = require "SecondNature/Map/Revisit"
local Rounds = require "SecondNature/Map/Rounds"
local Work = require "SecondNature/Core/Runtime/Work"
local Store = require "SecondNature/Core/Data/Store"
local Owner = require "SecondNature/Core/Data/Owner"
local Loot = require "SecondNature/Map/Loot"
local Gas = require "SecondNature/Map/Gas"
local World = require "SecondNature/Core/World/Buildings"
local Search = require "SecondNature/Map/Search"
local Items = require "SecondNature/Map/Items"
local Options = require "SecondNature/Map/Options"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")

-- A multiplayer client, as the game is in the tests below: the world's key is given out once the server's clock is known
-- to be live (Owner: twelve seconds on, and the world age has moved).
function isClient() return true end
Owner.world()
ms = ms + 13000
hour = hour + 1
assert(Owner.world(), "the world is known")
hour = 100

-- A clock that moves only as the test says: it is what every step asks for the time (Work.slice, through Clock.wallMs).
local now = 0
local clockWas = getTimestampMs
local function clock(f) getTimestampMs = f end
local function realClock() getTimestampMs = clockWas end

-- What the module logs while `fn` runs (the log keeps the last 200 lines of the session): the lines after a marker of this helper's own.
local function logged(fn)
    logger:setLevel("normal")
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

-- Json.encoder ---------------------------------------------------------------------------------------------------------

test("Json.encoder gives the text Json.encode gives, a few entries a step", function()
    local step, text = Json.encoder({ a = 1, b = { 1, 2, 3 }, c = "x" })
    -- Entries: the object (1), its keys (3), and b's elements (3), plus two merge passes of three moves (6): 13 units, seven steps of two.
    local steps = 1
    while not step(2) do steps = steps + 1 end
    eq(steps, 7) eq(text(), '{"a":1,"b":[1,2,3],"c":"x"}')
    -- The same as Json.encode, whatever is in it: keys that are not strings (an array with a hole), nested empty tables,
    -- booleans, text that needs escaping, a function (left out).
    local samples = {
        { [1] = "a", [3] = "b" }, { x = {}, y = { {} }, z = { n = { m = true } } }, "plain", 12, { s = 'q"\n\\', f = function() end, t = false }, {},
        { held = "A=1|B=2", change = { added = { A = 1, B = 2 }, removed = { C = 3 }, since = 99.5, at = 100 }, key = "world:1:2:0:#0:furn_crate:0:crate" },
    }
    local wants = {
        '{"1":"a","3":"b"}', '{"x":{},"y":[{}],"z":{"n":{"m":true}}}', '"plain"', "12", '{"s":"q\\"\\n\\\\","t":false}', "{}",
        '{"change":{"added":{"A":1,"B":2},"at":100,"removed":{"C":3},"since":99.5},"held":"A=1|B=2","key":"world:1:2:0:#0:furn_crate:0:crate"}',
    }
    for i, sample in ipairs(samples) do
        for _, per in ipairs({ 1, 2, 7, 1000 }) do
            local s, t = Json.encoder(sample)
            while not s(per) do end
            eq(t(), wants[i], "sample " .. i .. ", " .. per .. " a step")
        end
        eq(Json.encode(sample), wants[i], "Json.encode, sample " .. i)
    end
end)

-- The loot tables ------------------------------------------------------------------------------------------------------

test("loot tables: a step reads a few items of a list and ends when its time is up, and the index is what the whole read gave", function()
    -- One list of 400 items of weight 10 each (a chance of 10 / 100 = 0.1 with a modifier of 1 and one roll), asked of the
    -- game one by one. The stand-in clock moves 0.25 ms for each item asked: a step looks at the clock on every 8th item, 2 ms
    -- after it began, so ends after 8 items: 400 / 8 = 50 steps to read them, and one more to write the list's text.
    local items = {}
    for i = 1, 400 do items[#items + 1] = "Item" .. i items[#items + 1] = 10 end
    now = 0
    clock(function() return now end)
    local asked, worst, perStep = 0, 0, 0
    local step = Loot.builder({ procedural = { Big = { items = items } }, modifier = function() asked = asked + 1 now = now + 0.25 return 1 end })
    local steps = 0
    repeat
        local before = asked
        local done = step()
        steps = steps + 1
        if asked - before > worst then worst = asked - before end
        perStep = perStep + (asked - before)
    until done or steps > 1000
    realClock()
    eq(worst, 8, "never more than 8 items a step") eq(perStep, 400)
    eq(steps, 50 + 3, "50 steps of items, then the list's text, its uses (none), and the end")
    eq(Loot.ready, true)
    local list = Loot.lists.Big
    local n, first = 0, nil
    for item, chance in string.gmatch(list.items, "|([^|=]+)=([%d%.]+)") do
        n = n + 1
        eq(chance, "0.10000000", item)
        first = first or item
    end
    eq(n, 400, "every item is in the list")
    eq(Loot.chance(list, "Base.Item7"), 0.1) eq(Loot.chance(list, "Base.Item400"), 0.1)
end)

test("loot tables: Loot.some ends when its clock says so, and says where to go on from", function()
    local list = { items = "|A=0.5|B=0.25|C=0.125|D=0.0625|" }
    local seen, calls = {}, 0
    local at = Loot.some(list, 1, 25, function(item) seen[#seen + 1] = item end, function() calls = calls + 1 return calls == 2 end)
    eq(table.concat(seen, ","), "A,B", "two items, then over") eq(at, 14, "the position after the second: the bar ending B's chance")
    seen = {}
    at = Loot.some(list, at, 25, function(item) seen[#seen + 1] = item end)
    eq(table.concat(seen, ","), "C,D") eq(at, nil, "the end")
end)

-- The search ------------------------------------------------------------------------------------------------------------

test("search: a step ends when its time is up as well as at its units, and finds the same", function()
    -- 100 items named "Thing n". The stand-in clock moves 1 ms for each look at it. A step's meter looks at it on every 4th call of
    -- full(), after it began: begin reads it once (1 ms past the last), the 4th call reads it again, 1 ms later: over. So a step
    -- tries 4 records, against 40 units a step without the clock.
    local list = {}
    for i = 1, 100 do list[i] = T.item("Thing " .. i, "Base.Thing" .. i, "Tool") end
    local step = Items.builder(T.list(list))
    while not step() do end
    local function steps(withClock)
        if withClock then
            now = 0
            clock(function() now = now + 1 return now end)
        end
        local job = Search.job("thing", 0, 0, 200, {})
        local n = 0
        repeat n = n + 1 until job.step() or n > 10000
        realClock()
        return n, job.total
    end
    local plain, total = steps(false)
    local timed, total2 = steps(true)
    eq(total, 100) eq(total2, 100, "the same answer")
    assert(timed >= 25, "100 records at 4 a step is 25 steps at least: " .. timed)
    assert(plain < timed, "without the clock the units alone bound a step: " .. plain .. " against " .. timed)
end)

-- The gas stations --------------------------------------------------------------------------------------------------------

test("gas: a step ends when its time is up, so a station's squares are asked a few at a time, and the answer is the same", function()
    local function station(id, x, y, w, h) return { id = id, x = x, y = y, x2 = x + w, y2 = y + h, cx = x + w / 2, cy = y + h / 2, title = "Gas station", kind = "gasstore", rooms = { gasstore = 1 } } end
    World.buildings, World.byId, World.byRoom = { station("s1", 400, 40, 10, 10) }, {}, { gasstore = { 1 } }
    World.byId.s1 = World.buildings[1]
    local asked = 0
    local loaded = { getX = function() return 0 end, getY = function() return 0 end, getObjects = function() return { size = function() return 0 end, get = function() return nil end } end }
    Gas.env.lineStepper = function()
        local given = false
        return function() if given then return nil end given = true return { 0, 0, 1000, 0 } end
    end
    Gas.env.version, Gas.env.progress, Gas.env.busy, Gas.env.position, Gas.env.infinite = function() return 1 end, function() return 0 end, function() return false end, function() return 0, 0 end, function() return false end
    Gas.env.square = function() asked = asked + 1 now = now + 1 return loaded end
    local function run(withClock)
        asked = 0
        if withClock then now = 0 clock(function() return now end) end
        local step, out = Gas.job(nil)
        local worst, steps = 0, 0
        repeat
            local before = asked
            local done = step()
            steps = steps + 1
            if asked - before > worst then worst = asked - before end
        until done or steps > 5000
        realClock()
        return worst, steps, out
    end
    -- The building is 10 by 10 with Gas.SCAN (6) tiles round it: 22 by 22 squares, and the one at its middle first (23 asked).
    local worst, _, out = run(false)
    eq(out.list[1].squares, 22 * 22) eq(out.list[1].building.id, "s1")
    -- A square costs a unit and a step is 40 units: 40 asked in one step without the clock (the first unit asks the middle).
    eq(worst, 40, "the units alone")
    -- With the clock a square moves it 1 ms. The step's clock is looked at after a unit, on every 2nd time: never before the first
    -- unit is done, and after the second, 2 ms on, it says over. So two squares a step, and the same squares in all.
    local timedWorst, steps, timed = run(true)
    eq(timedWorst, 2, "two squares a step") eq(timed.list[1].squares, 22 * 22, "the same squares")
    assert(steps >= 22 * 22 / 2, "at least 242 steps for the 484 squares: " .. steps)
end)

-- Options -------------------------------------------------------------------------------------------------------------

test("a setting the server does not allow is refused, with the reason, in the log; the default is always accepted", function()
    local allKnown = false
    function getSandboxOptions() return { getOptionByName = function(_, name) return name == "Map.MapAllKnown" and { getValue = function() return allKnown end } or nil end } end
    Options.world, Options.worldLoaded = {}, false
    -- A multiplayer server that does not make the whole map known: Options.get ignores a stored value there.
    local ok, why
    local lines = logged(function() ok, why = Options.set("unexplored", true) end)
    eq(ok, false, "refused") eq(why, "server", "and why")
    eq(Options.get("unexplored"), false) eq(Options.allowed("unexplored"), false)
    local said = false
    for _, line in ipairs(lines) do
        if string.find(line, "options.refused", 1, true) and string.find(line, "setting refused", 1, true) and string.find(line, "id=unexplored", 1, true) and string.find(line, "why=server", 1, true) then said = true end
    end
    eq(said, true, "the refusal is logged with what was asked and why")
    -- Not for one world either.
    eq((Options.set("unexplored", true, "world")), false)
    eq(Options.world.unexplored, nil, "nothing is kept")
    -- Turning it off (the default) is always allowed, so a value kept before the server changed can be cleared.
    eq((Options.set("unexplored", false)), true)
    -- Where the server shows the whole map it is accepted, and a setting with no condition is not touched.
    allKnown = true
    eq((Options.set("unexplored", true)), true)
    eq((Options.set("voice", false)), true)
    -- A value that is not one the setting holds is still refused, as before.
    eq((Options.set("unexplored", "yes")), false)
    allKnown = false
    -- Single player allows it.
    function isClient() return false end
    eq((Options.set("unexplored", true)), true)
    function isClient() return true end
end)

-- The ledger -------------------------------------------------------------------------------------------------------------

test("rounds: what the ledger says of the memory's write is read back; a ledger from before it says the memory whole", function()
    Rounds.reset()
    -- Written by this version: round 5 was begun (its rows taken at hour 12) and the last memory written whole was round 4, up to hour 9.
    local cut = { t = "rounds", memory = 5, memoryAt = 12, whole = 4, wholeAt = 9, files = { journal = { r = 5, at = 12 } } }
    eq(Rounds.accept(cut), cut)
    Rounds.load({ cut })
    eq(Rounds.whole, 4) eq(Rounds.wholeAt, 9)
    local p = Rounds.partial()
    eq(p.since, 9, "from the last memory written whole") eq(p.to, 12, "to the hour of the round that was cut") eq(p.round, 5) eq(p.from, 4)
    -- The next ledger written says it whole once a load has said so.
    Rounds.settle()
    eq(Rounds.partial(), nil) eq(Rounds.dirty, true, "and a ledger is due")
    local row = Rounds.row(6, {}, false)
    eq(row.whole, 5) eq(row.wholeAt, 12) eq(row.memory, 5)
    -- Read back: whole.
    Rounds.set(row)
    eq(Rounds.partial(), nil)
    -- A round that is about to write the memory: begun, not whole.
    local begun = Rounds.row(6, {}, true, 13)
    eq(begun.memory, 6) eq(begun.whole, 5, "still the last one written whole") eq(begun.wholeAt, 12)
    Rounds.set(begun)
    eq(Rounds.partial().round, 6)
    -- Written to its last cell: whole catches up.
    local done = Rounds.finished()
    eq(done.memory, 6) eq(done.whole, 6) eq(done.wholeAt, 13)
    Rounds.set(done)
    eq(Rounds.partial(), nil)
    -- A ledger from the version before: no `whole`; the memory was whole, as it always said.
    local old = { t = "rounds", memory = 3, memoryAt = 7, files = { journal = { r = 3, at = 7 } } }
    eq(Rounds.accept(old), old)
    Rounds.load({ old })
    eq(Rounds.partial(), nil) eq(Rounds.whole, 3) eq(Rounds.wholeAt, 7)
    -- Rows that make no sense are not read: a whole past the memory, a fraction, a time that is not a number.
    for i, bad in ipairs({ { whole = 6 }, { whole = 1.5 }, { whole = -1 }, { whole = 2, wholeAt = "x" }, { whole = "2" } }) do
        local row2 = { t = "rounds", memory = 5, files = {}, whole = bad.whole, wholeAt = bad.wholeAt }
        eq(Rounds.accept(row2), nil, "bad row " .. i)
    end
    Rounds.reset()
end)

-- The container memory's own write -----------------------------------------------------------------------------------------

-- 82 containers in 82 map cells of 300 by 300 tiles (10 columns, the last row of two): container j is in cell (j mod 10)_(j div 10).
local N = 82
local function keyOf(j) return "world:" .. j .. ":0:0:#0:furn_c:0:crate" end
local function spot(j) return (j % 10) * 300 + 1, math.floor(j / 10) * 300 + 1 end
local function cellOf(j) return (j % 10) .. "_" .. math.floor(j / 10) end
local KIND = "168/5/0"
local function look(j, items, at)
    local x, y = spot(j)
    local count = 0
    for _, c in pairs(items) do count = count + c end
    local record, change, old, rebased = Memory.observe({ key = keyOf(j), x = x, y = y, z = 0, type = "crate", items = items, count = count, at = at, building = "b" .. j }, true)
    if change then Journal.add(record, change, at, nil) end
    if old and not rebased then
        Revisit.observe(Revisit.groupKey(KIND, true, "kitchen", record.at - old.at), record.building, record.at, change ~= nil, record.key, old.at)
    end
end

local function copy(t) local o = {} for k, v in pairs(t) do o[k] = v end return o end
-- The ledger's row as it is on disk now (the newest whole copy of its file).
local function ledgerRow() return (Files.load("rounds") or {})[1] end
local function reload(at)
    hour = at
    Work.queue, Work.front = {}, {}
    -- A new session: what the store refused to write over in the last one is looked at again.
    Store.blocked, Store.readOnly = {}, {}
    local step = Game.keptJob()
    while not step() do end
    Memory.load()
    Game.loaded = true
end
local function settle() for _ = 1, 20000 do if not Work.busy() then return end Work.tick(5, 5) end error("work did not finish") end

-- A full save at hour 100 with every container looked into once (the round before).
disk, crashAt = {}, nil
reload(99)
for j = 0, N - 1 do look(j, { A = 1 }, 100) end
hour = 100
T.fullSave(Game, "test")
local S0 = copy(disk)

-- The round that follows: every container changed at 100.5, the rows taken at 100.7. Returns what was found after a crash at event `n`.
local function round(n, reloadAt)
    disk, crashAt = copy(S0), nil
    reload(100)
    for j = 0, N - 1 do look(j, { A = 1, B = 2 }, 100.5) end
    hour = 100.7
    events, crashAt = 0, n
    ledgerOpens, cellOpens = {}, {}
    Game.saveSoon()
    settle()
    local total, ledgers, cells = events, ledgerOpens, cellOpens
    crashAt = nil
    local left = copy(disk)
    reload(reloadAt or 100.9)
    local f = { newer = 0, gaps = {}, changes = 0, counted = 0, total = total, ledgers = ledgers, cells = cells, left = left }
    for j = 0, N - 1 do
        local record = Memory.cells[cellOf(j)][keyOf(j)]
        if record.at == 100.5 then f.newer = f.newer + 1 elseif record.at ~= 100 then error("a baseline from nowhere: " .. tostring(record.at)) end
    end
    for _, e in ipairs(Journal.entries) do
        if e.kind == "change" then f.changes = f.changes + 1 end
        if e.kind == "gap" then f.gaps[#f.gaps + 1] = e end
    end
    for _, sc in pairs(Revisit.scores) do f.counted = f.counted + sc.n end
    return f
end

local control = round(nil)
test("a memory written to its last cell: nothing lost, no gap, and the ledger says it whole", function()
    eq(control.newer, N, "every cell is the new round") eq(#control.gaps, 0) eq(control.changes, N) eq(control.counted, N)
    eq(#control.ledgers, 2, "the ledger is written twice, a copy each (before the memory, and when it is whole)")
    eq(#control.cells, N, "a copy of each of the 82 cells")
    eq(Rounds.partial(), nil)
end)

-- A crash after `k` cells have been written whole (in the order the cells are written: by name), with the
-- rows of the journal and the revisit counts already on disk and the ledger saying the round was begun. By the design: a load
-- tells the memory was cut short (the ledger's `memory` is past its `whole`), says the span from the last memory written whole (hour
-- 100, the full save) to the hour the cut round took its rows at (100.7) as a gap in the journal, and takes what the cells hold as
-- the memory. Which cells are the new round is the first k by name, cells being written in the order of their names.
local function crashAfter(k)
    local at
    if k >= N then at = control.ledgers[2] else at = control.cells[k + 1] end
    return round(at)
end
local function sortedCells()
    local names = {}
    for j = 0, N - 1 do names[#names + 1] = "seen-" .. cellOf(j) end
    table.sort(names)
    return names
end
for _, k in ipairs({ 0, 30, N }) do
    test("a crash after " .. k .. " of " .. N .. " cells: the memory is said cut short, the span is a gap, and nothing is entered twice", function()
        local f = crashAfter(k)
        eq(f.newer, k, "the cells written are the new round, the rest the one before")
        local names = sortedCells()
        for i = 1, k do
            local name = string.sub(names[i], 6)
            for j = 0, N - 1 do
                if cellOf(j) == name then eq(Memory.cells[name][keyOf(j)].at, 100.5, names[i] .. " was written") end
            end
        end
        eq(f.changes, N, "the entries of the round are on disk once") eq(f.counted, N, "and so are the revisits")
        eq(#f.gaps, 1, "the cut is a gap, not a silence") eq(f.gaps[1].why, "unrecorded") eq(f.gaps[1].cause, "unsaved")
        eq(f.gaps[1].since, 100, "from the last memory written whole") eq(f.gaps[1].at, 100.7, "to the hour the cut round took its rows at")
        -- Looked at again with what each holds now: the change the older cells find again is the one entered, once.
        for j = 0, N - 1 do look(j, { A = 1, B = 2 }, 100.95) end
        local changes, counted = 0, 0
        for _, e in ipairs(Journal.entries) do if e.kind == "change" then changes = changes + 1 end end
        for _, sc in pairs(Revisit.scores) do counted = counted + sc.n end
        eq(changes, N, "no container is entered twice") eq(counted, N, "no revisit is counted twice")
    end)
end

test("a memory cut short is said once: the next round writes the gap with the journal, then says the memory whole", function()
    local f = crashAfter(30)
    eq(#f.gaps, 1)
    -- The load has said it; the next round writes the file that holds the gap and then the ledger that says the memory whole.
    eq(Rounds.partial(), nil, "settled in this session") eq(Rounds.dirty, true)
    hour = 101
    Game.saveSoon()
    settle()
    local row = ledgerRow()
    eq(row.whole, row.memory, "the ledger says the memory whole")
    reload(101.2)
    local gaps = 0
    for _, e in ipairs(Journal.entries) do if e.kind == "gap" and e.cause == "unsaved" then gaps = gaps + 1 end end
    eq(gaps, 1, "the gap is kept once, not said again") eq(Rounds.partial(), nil)
    -- And a crash before that round's ledger is whole leaves the gap in the journal that was written first, and says it again, once.
end)

test("a crash between the file that holds the gap and the ledger that says the memory whole leaves the gap said, not doubled", function()
    local f = crashAfter(0)
    eq(#f.gaps, 1)
    -- The next round, with 25 entries after the gap (Journal.gap looks at the newest 21 only), cut at its ledger: the journal with the
    -- gap is written first, the ledger not.
    local before = copy(disk)
    local function next(crash)
        disk, failing = copy(before), {}
        reload(101)
        for j = 0, 24 do look(j, { A = 1, B = 3 }, 101) end
        ledgerOpens = {}
        events, crashAt = 0, crash
        Game.saveSoon()
        settle()
        crashAt = nil
    end
    next(nil)
    local first = ledgerOpens[1]
    next(first)
    reload(101.2)
    local gaps = 0
    for _, e in ipairs(Journal.entries) do if e.kind == "gap" and e.cause == "unsaved" then gaps = gaps + 1 end end
    eq(gaps, 1, "one gap, said again by the load and known by its beginning wherever it is in the journal")
end)

test("a journal that cannot be written in the round after a cut memory keeps the gap: the ledger does not say the memory whole until it is", function()
    crashAfter(30)
    local before = copy(disk)
    -- The round after: the journal takes nothing, the ledger is written.
    hour = 101
    failing = { ["/journal."] = true }
    Game.saveSoon()
    settle()
    failing = {}
    local row = ledgerRow()
    assert(row.whole < row.memory, "the ledger still says the memory cut short: " .. row.whole .. " of " .. row.memory)
    reload(101.2)
    local gaps = 0
    for _, e in ipairs(Journal.entries) do if e.kind == "gap" and e.cause == "unsaved" then gaps = gaps + 1 end end
    eq(gaps, 1, "the gap is said again, not lost")
    -- A round that writes the journal says it whole.
    hour = 101.5
    Game.saveSoon()
    settle()
    row = ledgerRow()
    eq(row.whole, row.memory, "now whole")
    reload(101.7)
    gaps = 0
    for _, e in ipairs(Journal.entries) do if e.kind == "gap" and e.cause == "unsaved" then gaps = gaps + 1 end end
    eq(gaps, 1) eq(Rounds.partial(), nil)
    disk = before
end)

test("a first ledger that cannot be written holds the memory back: no cell is rewritten, nothing is cut short", function()
    disk, crashAt, failing = copy(S0), nil, {}
    reload(100)
    for j = 0, N - 1 do look(j, { A = 1, B = 2 }, 100.5) end
    hour = 100.7
    failing = { ["/rounds."] = true }
    events, crashAt = 0, nil
    Game.saveSoon()
    settle()
    failing = {}
    for name, text in pairs(S0) do
        if string.find(name, "/seen-", 1, true) then eq(disk[name], text, name .. " is as it was") end
    end
    reload(100.9)
    local changes, gaps = 0, 0
    for _, e in ipairs(Journal.entries) do
        if e.kind == "change" then changes = changes + 1 elseif e.kind == "gap" then gaps = gaps + 1 end
    end
    eq(changes, N, "the journal has the entries") eq(gaps, 0, "the ledger said the memory whole and it is the round before") eq(Rounds.partial(), nil)
    for j = 0, N - 1 do eq(Memory.cells[cellOf(j)][keyOf(j)].at, 100, "the cells are the round before") end
    -- The full save refuses too.
    disk = copy(S0)
    reload(100)
    for j = 0, N - 1 do look(j, { A = 1, B = 2 }, 100.5) end
    hour = 100.7
    failing = { ["/rounds."] = true }
    T.fullSave(Game, "test")
    failing = {}
    for name, text in pairs(S0) do
        if string.find(name, "/seen-", 1, true) then eq(disk[name], text, name .. " is as it was after the full save") end
    end
end)

test("a cell that may not be written (blocked: said once by the store) is not a memory cut short at every load", function()
    disk, crashAt, failing = copy(S0), nil, {}
    reload(100)
    for j = 0, N - 1 do look(j, { A = 1, B = 2 }, 100.5) end
    Store.blocked[Files.path("seen-0_0")] = true
    hour = 100.7
    Game.saveSoon()
    settle()
    local row = ledgerRow()
    eq(row.whole, row.memory, "the cut reached the disk as far as it may")
    reload(100.9)
    local gaps = 0
    for _, e in ipairs(Journal.entries) do if e.kind == "gap" then gaps = gaps + 1 end end
    eq(gaps, 0) eq(Rounds.partial(), nil)
end)

test("a clock found earlier than the ledger's hours: the gap begins no later than now and ends where the cut round did, so intervals after it see it", function()
    -- The cut round took its rows at 100.7 and the last whole memory is 100; the world is read again at 99.95.
    local f = round(control.cells[1], 99.95)
    eq(#f.gaps, 1)
    eq(f.gaps[1].since, 99.95, "not after now") eq(f.gaps[1].at, 100.7, "to where the cut round took its rows")
    eq(#Journal.gapsWithin(99.96, 100.2), 1, "a change found between now and the end of it overlaps it")
end)

test("a clock found earlier, with the gap already on disk and the ledger that settles it not: the gap is widened by the same rule, once", function()
    local f = crashAfter(0)
    eq(#f.gaps, 1) eq(f.gaps[1].since, 100) eq(f.gaps[1].at, 100.7)
    local before = copy(disk)
    local function nextRound(crash)
        disk, failing = copy(before), {}
        reload(101)
        ledgerOpens = {}
        events, crashAt = 0, crash
        Game.saveSoon()
        settle()
        crashAt = nil
    end
    nextRound(nil)
    local first = ledgerOpens[1]
    nextRound(first)
    -- The journal with the gap is on disk and the ledger still says the memory cut short; the clock is now found at 99.95.
    reload(99.95)
    local gaps = {}
    for _, e in ipairs(Journal.entries) do if e.kind == "gap" and e.cause == "unsaved" then gaps[#gaps + 1] = e end end
    eq(#gaps, 1, "one gap") eq(gaps[1].since, 99.95, "begins no later than now") eq(gaps[1].at, 100.7, "ends where the cut round did")
    eq(Journal.dirty, true, "and the journal is to be written again")
end)

test("a recovery ends at the round it found cut short, not at a later one that never finished", function()
    crashAfter(30)
    -- Round 3: the journal and a cell cannot be written (the ledger is). Round 4: the journal is, the cell still not.
    look(0, { A = 1, B = 5 }, 101)
    hour = 101
    failing = { ["/journal."] = true, ["/seen-0_0."] = true }
    Game.saveSoon()
    settle()
    hour = 101.1
    failing = { ["/seen-0_0."] = true }
    Game.saveSoon()
    settle()
    failing = {}
    local row = ledgerRow()
    eq(row.memory, 4) eq(row.whole, 2, "whole at the round that was found cut short, not at round 3") eq(row.wholeAt, 100.7)
    reload(101.3)
    local span = nil
    for _, e in ipairs(Journal.entries) do
        if e.kind == "gap" and e.cause == "unsaved" and e.since == 100.7 then span = e end
    end
    assert(span, "the span of the round that never finished is said")
    eq(span.at, 101.1, "to the hour round 4 took its rows at")
end)

test("a ledger that keeps failing holds the container memory back, and says so: at error level, and to the player once", function()
    disk, crashAt, failing = copy(S0), nil, {}
    reload(100)
    for j = 0, N - 1 do look(j, { A = 1, B = 2 }, 100.5) end
    local told, tell = 0, Game.tell
    Game.held.told, Game.held.rounds = false, 0
    Game.tell = function(key) if key == "memoryNotSaved" then told = told + 1 end end
    failing = { ["/rounds."] = true }
    local lines = logged(function()
        for i = 1, 2 do
            hour = 100.7 + i / 10
            Game.saveSoon()
            settle()
            if i == 1 then eq(told, 0, "not told at the first round held back") end
        end
    end)
    failing = {}
    Game.tell = tell
    local said, last = 0, nil
    for _, line in ipairs(lines) do
        if string.find(line, "remembered containers are not being saved", 1, true) then said = said + 1 last = line end
    end
    eq(said, 2, "each round held back is said at error level") eq(told, 1, "the player is told once, at the second round in a row")
    assert(string.find(last, "rounds_held=2", 1, true), "how many rounds: " .. tostring(last))
    local parts = tonumber(string.match(last, "parts=(%d+)"))
    assert(parts and parts >= N, "how many parts wait: " .. tostring(parts))
    for name, text in pairs(S0) do
        if string.find(name, "/seen-", 1, true) then eq(disk[name], text, name .. " was not rewritten") end
    end
end)

test("a ledger that keeps failing with nothing waiting is logged each round and never told to the player", function()
    disk, crashAt, failing = copy(S0), nil, {}
    reload(100)
    Rounds.dirty = true
    local told, tell = 0, Game.tell
    Game.held.told, Game.held.rounds = false, 0
    Game.tell = function() told = told + 1 end
    local said = 0
    failing = { ["/rounds."] = true }
    local lines = logged(function()
        for i = 1, 3 do
            hour = 100.1 * i + 10
            Game.saveSoon()
            settle()
        end
    end)
    failing = {}
    for _, line in ipairs(lines) do if string.find(line, "remembered containers are not being saved", 1, true) then said = said + 1 end end
    Game.tell = tell
    eq(told, 0, "no container waits") assert(said >= 1, "but it is said in the log")
end)

test("a gap of one name is one gap wherever it is in the journal, widened to the span asked for, and the name is kept with the file", function()
    Journal.reset()
    local first = Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = "cut:2@11.0000", since = 10, at = 11 }, 12, nil)
    for i = 1, 30 do Journal.add({ key = "k" .. i, x = 1, y = 1, z = 0, name = "n" }, { added = { A = 1 }, removed = {}, since = 11 + i / 100, at = 11.5 + i / 100 }, 12, nil) end
    eq(#Journal.entries, 31)
    local again = Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = "cut:2@11.0000", since = 9, at = 11.2 }, 12, nil)
    eq(again, first, "the same entry") eq(#Journal.entries, 31, "not added again, though 30 entries follow it")
    eq(first.since, 9) eq(first.at, 11.2)
    -- Another name is another gap.
    Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = "file:journal:1@6.0000", since = 5, at = 6 }, 12, nil)
    eq(#Journal.entries, 32)
    -- Written and read back with its name.
    local rows = Journal.rows()
    Journal.load(rows)
    local named = 0
    for _, e in ipairs(Journal.entries) do if e.kind == "gap" and e.of then named = named + 1 end end
    eq(named, 2)
    Journal.reset()
end)

test("two incidents with the same round number, hours apart, stay two gaps", function()
    Journal.reset()
    -- A ledger lost starts the rounds again: round 2 was cut at 105 and, much later, round 2 again at 410.
    local a = Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = string.format("cut:%d@%.4f", 2, 105), since = 100, at = 105 }, 106, nil)
    local b = Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = string.format("cut:%d@%.4f", 2, 410), since = 400, at = 410 }, 411, nil)
    eq(#Journal.entries, 2) eq(a.since, 100) eq(a.at, 105) eq(b.since, 400) eq(b.at, 410)
    Journal.reset()
end)

test("a gap of another name is never renamed or taken over, even from the same hour, with entries after it", function()
    Journal.reset()
    local cut = Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = "cut:5@20.0000", since = 10, at = 20 }, 30, nil)
    for i = 1, 30 do Journal.add({ key = "k" .. i, x = 1, y = 1, z = 0, name = "n" }, { added = { A = 1 }, removed = {}, since = 20 + i / 100, at = 20.5 + i / 100 }, 30, nil) end
    -- A stale journal file's gap from the same hour, ending later: its own entry, and the first is as it was.
    local file = Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = "file:journal:4@22.0000", since = 10, at = 22 }, 30, nil)
    assert(file ~= cut, "another entry") eq(cut.of, "cut:5@20.0000") eq(cut.at, 20) eq(file.of, "file:journal:4@22.0000") eq(file.at, 22)
    eq(#Journal.entries, 32)
    -- Asked again, each finds its own, and nothing is added.
    eq(Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = "cut:5@20.0000", since = 10, at = 20 }, 30, nil), cut)
    eq(Journal.gapOf({ why = "unrecorded", cause = "unsaved", of = "file:journal:4@22.0000", since = 10, at = 22 }, 30, nil), file)
    eq(#Journal.entries, 32)
    Journal.reset()
end)

-- The steps of the memory's write -----------------------------------------------------------------------------------------

test("the memory's write: a step ends when its time is up, and the rows written are the same", function()
    -- 30 containers in one cell, each of weight 3 (no items). Without a clock a step is 60 units: 20 rows. With a stand-in clock that
    -- moves 0.5 ms a look at it, a step looks on every 2nd call: the slice was made at t, the second call reads t + 0.5 (over only at 1 ms),
    -- the fourth t + 1: over. Three rows are done by then, 9 units, against 20 rows and 60 units.
    local function written(withClock)
        disk = copy(S0)
        reload(100)
        Memory.reset()
        for j = 0, 29 do
            Memory.observe({ key = keyOf(1000 + j), x = 1, y = 1, z = 0, type = "crate", items = {}, count = 0, at = 100 + j / 100 }, true)
        end
        local frozen = Memory.cutBegin()
        if withClock then
            now = 0
            clock(function() now = now + 0.5 return now end)
        end
        local step, result = Memory.saveJob(frozen)
        local worst, last = 0, 0
        repeat
            local done = step()
            if result.work - last > worst then worst = result.work - last end
            last = result.work
            if not done and last > 100000 then error("never ends") end
        until done
        realClock()
        return worst, result
    end
    local plain = written(false)
    eq(plain, 60, "the units alone: 20 rows of 3")
    local worst, result = written(true)
    eq(worst, 9, "three rows of 3 a step")
    eq(result.whole, true) eq(result.failed, 0)
    reload(100)
    local n = 0
    for _ in pairs(Memory.cells["0_0"]) do n = n + 1 end
    eq(n, 30, "the thirty rows")
end)

test("a row dearer than the split is turned into its line a piece at a time, and reads back whole", function()
    -- A container with 40 kinds of item and a last change of 70 added and 20 removed: 3 + 40 + 70 + 20 = 133 units, over the 60 of a split.
    local items, added = {}, {}
    for i = 1, 40 do items["Item" .. i] = 1 end
    for i = 1, 70 do added["Added" .. i] = i end
    local old = {}
    for i = 1, 40 do old["Item" .. i] = 1 end
    for i = 1, 20 do old["Gone" .. i] = 2 end
    local now2 = {}
    for k, v in pairs(items) do now2[k] = v end
    for k, v in pairs(added) do now2[k] = v end
    local function written(withClock)
        disk, failing = copy(S0), {}
        reload(100)
        Memory.reset()
        Memory.observe({ key = keyOf(2000), x = 5, y = 5, z = 0, type = "crate", items = old, count = 60, at = 100 }, true)
        local record, change = Memory.observe({ key = keyOf(2000), x = 5, y = 5, z = 0, type = "crate", items = now2, count = 110, at = 101 }, true)
        assert(change, "the change was found")
        eq(Memory.rowKinds(record), 40 + 70 + 70 + 20, "what a row costs counts the maps of its last change as well as its items")
        local frozen = Memory.cutBegin()
        -- The entries each step of the encoder did, as it reports them.
        local counts, encoder = {}, Json.encoder
        Json.encoder = function(...)
            local s, text = encoder(...)
            return function(n, over)
                local finished, did = s(n, over)
                counts[#counts + 1] = did
                return finished, did
            end, text
        end
        if withClock then
            now = 0
            clock(function() now = now + 1 return now end)
        end
        local step, result = Memory.saveJob(frozen)
        local steps = 0
        repeat steps = steps + 1 until step() or steps > 100000
        realClock()
        Json.encoder = encoder
        return counts
    end
    local plain = written(false)
    local total, most = 0, 0
    for _, n in ipairs(plain) do total = total + n if n > most then most = n end end
    eq(plain[1], 60, "the first piece is 60 entries, the split") eq(most, 60)
    assert(total >= 90 + 3, "the line holds the 70 added and the 20 removed and its fields: " .. total)
    -- With a clock that moves 1 ms a look, a piece looks at it on every 8th entry: 8 entries a step at most, and the same line.
    local timed = written(true)
    local sum, worst = 0, 0
    for _, n in ipairs(timed) do sum = sum + n if n > worst then worst = n end end
    assert(worst >= 8 and worst <= 9, "the clock ends a piece after 8 looks (the first step also opens the row): " .. worst)
    eq(sum, total, "the same entries in all")
    assert(#timed >= total / 8, "as many steps as 8 an entry allows: " .. #timed)
    reload(100)
    local back = Memory.cells["0_0"][keyOf(2000)]
    eq(Memory.itemCount(back), 110, "40 kept and 70 added")
    local c = Memory.changeOf(back)
    local nAdded, nRemoved = 0, 0
    for k, v in pairs(c.added) do nAdded = nAdded + 1 eq(v, tonumber(string.sub(k, 6)), k) end
    for k, v in pairs(c.removed) do nRemoved = nRemoved + 1 eq(v, 2, k) end
    eq(nAdded, 70) eq(nRemoved, 20)
end)

T.finish()
