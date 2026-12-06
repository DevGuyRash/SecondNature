-- The watch list, doors and windows the player went through, and progress toward a revisit or restock
-- claim. Self-contained: its own helpers and stand-ins for the game. Expected values are worked
-- out by hand from the request, from the game's code as read with javap, or from the
-- thresholds the model itself states (Revisit.GATE, Revisit.LEAST, Hypotheses.LEAST), never from the
-- output of the code under test.
--   lua5.1 tests/map/watch_doors_progress.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near
local function has(text, part, what)
    if not string.find(text, part, 1, true) then error((what or "text") .. ": " .. tostring(part) .. " not in " .. tostring(text), 2) end
end

-- Stand-ins for what the game provides, as little as these modules read.
T.quietLog()
T.installGame()
local clock = 0
function getTimestampMs() return clock end
function isClient() return false end
local hours = 100
function getGameTime() return { getWorldAgeHours = function() return hours end } end
function instanceof(o, cls) return type(o) == "table" and o.classes ~= nil and o.classes[cls] == true end
local function java(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end, isEmpty = function() return #rows == 0 end } end

local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Body = require "SecondNature/Core/Body/Body"
local Access = require "SecondNature/Map/Access"
local Watched = require "SecondNature/Map/Watched"
local Revisit = require "SecondNature/Map/Revisit"
local Hypotheses = require "SecondNature/Map/Hypotheses"
local Why = require "SecondNature/Map/Why"
local Json = require "SecondNature/Core/Lang/Json"
local Tables = require "SecondNature/Core/Lang/Tables"

-- What the map's log has written since `recording()`: its lines, in memory (the core keeps them). The core lets a name write only so many
-- lines in a stretch of time, so the clock of the log is moved on.
local mark = 0
local function recording() mark = mark + 1 clock = clock + 100000 log:setLevel("detailed") log:event("mark", { n = mark }) end
local function said(part)
    local seenMark = false
    for _, line in ipairs(log:recent(2000)) do
        if seenMark and string.find(line, part, 1, true) then return line end
        if string.find(line, " mark n=" .. mark, 1, true) then seenMark = true end
    end
    return nil
end

-- The texts as the game would show them: the real file, %1 .. %9 filled in (read in plain Lua; the game's Lua cannot read a file).
local strings
if T.isPlain then
    local f = assert(io.open("mods/SecondNature/common/media/lua/shared/Translate/EN/UI.json", "rb"))
    strings = assert(Json.decode(f:read("*a")))
    f:close()
end
local function say(key, ...)
    if not strings then T.skip("the translation file is read in plain Lua only") end
    local s = assert(strings["UI_SecondNature_map_" .. key], "no text for " .. key)
    for i, v in ipairs({ ... }) do s = string.gsub(s, "%%" .. i, (string.gsub(tostring(v), "%%", "%%%%"))) end
    return s
end

-- Which edges a step crosses (the game keeps a door or window on the west or north side of a square, the
-- one with the greater coordinate of the two: IsoGridSquare.getEdgeElementTo checks `this` WEST and the
-- other's EAST when this.x > other.x, and the same for north and south) ----------------------------------
test("steps: one edge for a step, on the square with the greater coordinate", function()
    local function one(x0, y0, x1, y1)
        local s = Access.steps(x0, y0, 0, x1, y1, 0)
        eq(#s, 1)
        return s[1]
    end
    local s = one(10, 10, 11, 10) -- east: the west edge of the square 11
    eq(s.ex, 11) eq(s.ey, 10) eq(s.north, false) eq(s.tx, 11)
    s = one(10, 10, 9, 10) -- west: the west edge of the square 10
    eq(s.ex, 10) eq(s.ey, 10) eq(s.north, false) eq(s.tx, 9)
    s = one(10, 10, 10, 11) -- south: the north edge of the square (10, 11)
    eq(s.ex, 10) eq(s.ey, 11) eq(s.north, true)
    s = one(10, 10, 10, 9) -- north: the north edge of the square (10, 10)
    eq(s.ex, 10) eq(s.ey, 10) eq(s.north, true) eq(s.ty, 9)
end)
test("steps: a run between two looks crosses each edge in order; what is not a straight short run crossed nothing known", function()
    local s = Access.steps(10, 10, 0, 12, 10, 0)
    eq(#s, 2) eq(s[1].ex, 11) eq(s[2].ex, 12) eq(s[1].tx, 11) eq(s[2].fx, 11)
    s = Access.steps(10, 10, 0, 8, 10, 0)
    eq(#s, 2) eq(s[1].ex, 10) eq(s[2].ex, 9)
    eq(#Access.steps(10, 10, 0, 10, 13, 0), 3, "three squares is the longest run")
    eq(Access.steps(10, 10, 0, 10, 14, 0), nil, "four is a teleport or a fall")
    eq(Access.steps(10, 10, 0, 11, 11, 0), nil, "a diagonal crosses no edge a door can be on")
    eq(Access.steps(10, 10, 0, 10, 10, 0), nil, "no move")
    eq(Access.steps(10, 10, 0, 11, 10, 1), nil, "another level")
end)

-- The passage kept with the ways of a building --------------------------------------------------------
local SHOP = "100,200,110,210"
local function way(x, y, edge, code) return { x = x, y = y, z = 0, edge = edge, code = code } end

test("a passage makes a building open, says in or out and when, and outlives the sweeps that find the door shut", function()
    Access.reset()
    eq(Access.passed(SHOP, way(105, 200, "N", "O"), "d", "i", 50.25), true)
    local s = Access.summary(SHOP)
    eq(s.value, "open") eq(s.used.kind, "d") eq(s.used.dir, "i")
    near(s.used.t, 50.2, 1e-9, "50.25 hours is 502 tenths, 50.2 kept") eq(s.used.shut, nil)
    eq(Access.value(SHOP), "open")
    -- The way itself was seen as the player went through: open.
    eq(s.n, 1) eq(s.codes.O, 1) eq(s.open, 1)
    -- A later sweep finds the same door closed: still open to the player, and says it was seen shut since.
    Access.see(SHOP, { way(105, 200, "N", "C") }, 52)
    s = Access.summary(SHOP)
    eq(s.open, 0) eq(s.shut, 1) eq(s.value, "open", "gone through, not taken back by a closed door seen later") eq(s.used.shut, true)
    near(s.since, 50.2, 1e-9, "what the value rests on is the passage")
    eq(Access.value(SHOP), "open")
    -- Seen shut in the same tenth of an hour as the passage: the passage left it open, so that was after it.
    Access.reset()
    Access.passed(SHOP, way(105, 200, "N", "O"), "d", "i", 50.25)
    Access.see(SHOP, { way(105, 200, "N", "C") }, 50.29)
    eq(Access.summary(SHOP).used.shut, true)
    eq(Access.value(SHOP), "open", "closing it behind you does not take the passage back")
end)
test("a way barricaded after the passage no longer makes the building open on that account", function()
    Access.reset()
    Access.passed(SHOP, way(105, 200, "N", "O"), "d", "i", 50.25)
    Access.see(SHOP, { way(105, 200, "N", "B") }, 52)
    local s = Access.summary(SHOP)
    eq(s.used.barred, true) eq(s.used.shut, nil) eq(s.value, "closed", "its only way seen is barricaded") eq(Access.value(SHOP), "closed")
    -- Another way seen open still makes it open, the passage or not.
    Access.see(SHOP, { way(100, 205, "W", "o") }, 53)
    eq(Access.value(SHOP), "open")
    -- Barricaded and then taken down: open again, as the passage says (it is the latest state of that way).
    Access.reset()
    Access.passed(SHOP, way(105, 200, "N", "O"), "d", "i", 50.25)
    Access.see(SHOP, { way(105, 200, "N", "B") }, 52)
    Access.see(SHOP, { way(105, 200, "N", "C") }, 54)
    s = Access.summary(SHOP)
    eq(s.used.barred, nil) eq(s.used.shut, true) eq(s.value, "open")
end)
test("what an open way rests on is the sighting, not the passage, while one was seen open", function()
    Access.reset()
    Access.see(SHOP, { way(100, 205, "W", "s") }, 20)
    Access.passed(SHOP, way(105, 200, "N", "O"), "d", "i", 80)
    Access.see(SHOP, { way(105, 200, "N", "C") }, 81)
    local s = Access.summary(SHOP)
    eq(s.open, 1) near(s.since, 20, 1e-9, "the broken window, seen at hour 20; the passage is its own line")
    -- With none seen open now, it rests on the passage.
    Access.see(SHOP, { way(100, 205, "W", "c") }, 82)
    s = Access.summary(SHOP)
    eq(s.open, 0) near(s.since, 80, 1e-9)
end)
test("a passage through another door does not count as the closed one being used", function()
    Access.reset()
    Access.passed(SHOP, way(105, 200, "N", "O"), "d", "o", 10)
    Access.see(SHOP, { way(107, 200, "N", "C") }, 11)
    eq(Access.summary(SHOP).used.shut, nil, "the door gone through was not seen again")
end)
test("only a way through can have been gone through; nothing else is kept", function()
    Access.reset()
    eq(Access.passed(SHOP, way(105, 200, "N", "C"), "d", "i", 5), false) -- closed
    eq(Access.passed(SHOP, way(105, 200, "N", "B"), "d", "i", 5), false) -- barricaded
    eq(Access.passed(SHOP, way(105, 200, "N", "O"), "x", "i", 5), false) -- not a door or window
    eq(Access.passed(SHOP, way(105, 200, "N", "O"), "d", "up", 5), false)
    eq(Access.passed(SHOP, way(105, 200, "E", "O"), "d", "i", 5), false) -- no such edge
    eq(Access.passed("nonsense", way(105, 200, "N", "O"), "d", "i", 5), false)
    eq(Access.count, 0) eq(Access.summary(SHOP), nil, "nothing was kept for any of them")
    -- Broken, cleared and gone are ways through.
    for i, code in ipairs({ "s", "g", "o", "X", "x" }) do
        Access.reset()
        eq(Access.passed(SHOP, way(105, 200, "W", code), "w", "i", i), true, code)
    end
end)
test("the latest passage of a building is kept; an earlier one does not replace it", function()
    Access.reset()
    Access.passed(SHOP, way(105, 200, "N", "O"), "d", "i", 60)
    Access.passed(SHOP, way(100, 205, "W", "g"), "w", "o", 55)
    local s = Access.summary(SHOP)
    near(s.used.t, 60, 1e-9) eq(s.used.kind, "d") eq(s.used.dir, "i")
    eq(s.n, 2, "both ways were seen as they were gone through")
    Access.passed(SHOP, way(100, 205, "W", "g"), "w", "o", 70)
    s = Access.summary(SHOP)
    near(s.used.t, 70, 1e-9) eq(s.used.kind, "w") eq(s.used.dir, "o")
end)
test("a closed building seen with every way shut is open once the player went through one", function()
    Access.reset()
    Access.see(SHOP, { way(105, 200, "N", "C"), way(100, 205, "W", "c") }, 40)
    eq(Access.value(SHOP), "closed")
    Access.passed(SHOP, way(100, 205, "W", "o"), "w", "i", 41)
    eq(Access.value(SHOP), "open", "the facet follows")
    eq(Access.summary(SHOP).open, 1)
end)
test("the passage is saved with the building's row, read back whole, and refused when damaged; a row without one is as before", function()
    Access.reset()
    Access.passed(SHOP, way(105, 200, "N", "O"), "d", "i", 50.25)
    local rows = Access.rows()
    eq(#rows, 1)
    -- 105 - 100, 200 - 200, level 0, north; a door; in; 502 tenths of an hour.
    eq(rows[1].u, "5,0,0Ndi502")
    -- Through the file and back.
    local back = Json.decode(Json.encode(rows[1]))
    assert(Access.accept(back))
    Access.reset()
    Access.load({ back })
    local s = Access.summary(SHOP)
    eq(s.value, "open") eq(s.used.kind, "d") eq(s.used.dir, "i") near(s.used.t, 50.2, 1e-9)
    eq(Access.rows()[1].u, "5,0,0Ndi502", "and written the same again")
    for _, bad in ipairs({ "5,0,0Ndi", "5,0,0Nxi502", "5,0,0Ndx502", "5,0,0Edi502", "junk", "" }) do
        local row = Json.decode(Json.encode(rows[1]))
        row.u = bad
        eq(Access.accept(row), nil, "u = " .. bad)
    end
    local row = Json.decode(Json.encode(rows[1]))
    row.u = 5
    eq(Access.accept(row), nil)
    row.u = nil
    assert(Access.accept(row), "a row from before has no u")
    Access.reset()
    Access.load({ row })
    eq(Access.summary(SHOP).used, nil) eq(Access.value(SHOP), "open", "the way it holds was open")
end)
test("a building let go to make room takes its passage with it", function()
    Access.reset()
    local most = Access.MOST
    Access.MOST = 2
    Access.passed("0,0,10,10", way(5, 0, "N", "O"), "d", "i", 1)
    Access.passed("20,0,30,10", way(25, 0, "N", "O"), "d", "i", 2)
    Access.passed("40,0,50,10", way(45, 0, "N", "O"), "d", "i", 3)
    eq(Access.summary("0,0,10,10"), nil) eq(Access.used["0,0,10,10"], nil, "the one seen longest ago")
    eq(Access.summary("40,0,50,10").used.dir, "i")
    Access.MOST = most
    Access.reset()
    eq(Tables.isEmpty(Access.used), true, "reset lets them all go")
end)
test("Why this result says the passage, says it was seen shut since, and does not call a passage a sighting", function()
    Access.reset()
    Access.passed(SHOP, way(105, 200, "N", "O"), "d", "i", 50.25)
    local function ago(h) return "ago" .. tostring(h) end
    local function lines2(result) return Why.access(result, function(k, ...) return k .. "(" .. table.concat({ ... }, "|") .. ")" end, ago) end
    local out = lines2({ access = { title = "Shop", summary = Access.summary(SHOP) } })
    eq(#out, 2)
    eq(out[1], "why_accessOpen(Shop|way_doorOpen(1)|ago50.2)")
    eq(out[2], "why_accessUsed(Shop|way_usedDoor()|way_usedIn()|ago50.2)")
    -- Seen shut since: open on the passage alone.
    Access.see(SHOP, { way(105, 200, "N", "C") }, 52)
    out = lines2({ access = { title = "Shop", summary = Access.summary(SHOP) } })
    eq(#out, 3)
    eq(out[1], "why_accessOpenUsed(Shop|way_doorClosed(1))")
    eq(out[3], "why_accessUsedShut()")
    -- Barricaded since: the building is no longer open on the passage, and that is said.
    Access.see(SHOP, { way(105, 200, "N", "B") }, 53)
    out = lines2({ access = { title = "Shop", summary = Access.summary(SHOP) } })
    eq(#out, 3)
    assert(string.find(out[1], "why_accessClosed(", 1, true), out[1])
    eq(out[3], "why_accessUsedBarred()")
    -- A window out.
    Access.reset()
    Access.passed(SHOP, way(100, 205, "W", "o"), "w", "o", 7)
    eq(lines2({ access = { title = "Shop", summary = Access.summary(SHOP) } })[2], "why_accessUsed(Shop|way_usedWindow()|way_usedOut()|ago7)")
    -- The real texts read as sentences (what the player sees; the file is read in plain Lua only).
    if strings then
        eq(say("why_accessUsed", "Shop", say("way_usedDoor"), say("way_usedIn"), "3 h ago"),
            "You went into Shop through a door, 3 h ago: the strongest sign it is open to you, stronger than seeing it open")
        eq(say("why_accessUsed", "Shop", say("way_usedWindow"), say("way_usedOut"), "3 h ago"),
            "You went out of Shop through a window, 3 h ago: the strongest sign it is open to you, stronger than seeing it open")
    end
end)

-- The watch list -----------------------------------------------------------------------------------
test("the watch list: add, undo, a limit that keeps what is there, no duplicates", function()
    Watched.reset()
    eq(Watched.add("Base.Sledgehammer", 5), true) eq(Watched.has("Base.Sledgehammer"), true) eq(Watched.count, 1)
    local ok, why = Watched.add("Base.Sledgehammer", 6)
    eq(ok, false) eq(why, "have") eq(Watched.count, 1)
    eq(Watched.add("", 1), false) eq(Watched.add(nil, 1), false)
    local bad, why2 = Watched.add("Base. Axe", 1)
    eq(bad, false) eq(why2, "bad", "an ID that would be set aside as unreadable when the world is read again is not added")
    eq(Watched.count, 1)
    eq(Watched.remove("Base.Axe"), false, "not on the list")
    eq(Watched.remove("Base.Sledgehammer"), true) eq(Watched.has("Base.Sledgehammer"), false) eq(Watched.count, 0)
    for i = 1, Watched.MOST do eq(Watched.add("Base.Item" .. i, i), true) end
    eq(Watched.MOST, 50)
    ok, why = Watched.add("Base.One", 99)
    eq(ok, false) eq(why, "full", "the 51st") eq(Watched.count, 50) eq(Watched.has("Base.Item1"), true, "nothing was let go to make room")
    eq(Watched.remove("Base.Item7"), true)
    eq(Watched.add("Base.One", 99), true, "room again")
    eq(Watched.entries()[#Watched.entries()].id, "Base.One", "the newest last")
end)
test("what a container holds that is on the list, counted over the item's whole group, in list order", function()
    Watched.reset()
    Watched.add("Base.Sledgehammer", 1) Watched.add("Base.Axe", 2) Watched.add("Base.Saw", 3)
    local groups = { ["Base.Sledgehammer"] = { "Base.Sledgehammer", "Base.Sledgehammer2" }, ["Base.Axe"] = { "Base.Axe" } }
    local function typesOf(id) return groups[id] end
    local hits = Watched.hits({ ["Base.Sledgehammer"] = 1, ["Base.Sledgehammer2"] = 1, ["Base.Axe"] = 1, ["Base.Nails"] = 40, ["Base.Saw"] = 1 }, typesOf)
    eq(#hits, 3)
    eq(hits[1].id, "Base.Sledgehammer") eq(hits[1].n, 2, "both items of the name") eq(hits[2].id, "Base.Axe") eq(hits[2].n, 1)
    eq(hits[3].id, "Base.Saw") eq(hits[3].n, 1, "an item the game does not list is looked for by its ID")
    eq(#Watched.hits({ ["Base.Nails"] = 5 }, typesOf), 0)
    eq(#Watched.hits({}, typesOf), 0) eq(#Watched.hits(nil, typesOf), 0)
    local names, more = Watched.names(hits, function(id) return string.match(id, "%.(.*)$") end, 2)
    eq(table.concat(names, ","), "Sledgehammer x2,Axe") eq(more, 1)
    names, more = Watched.names(hits, function(id) return id end, 5)
    eq(#names, 3) eq(more, 0)
end)
test("the list is saved as rows, read back, and a row that makes no sense is refused", function()
    Watched.reset()
    Watched.add("Base.Sledgehammer", 12.5) Watched.add("Base.Axe", 13)
    local rows = Watched.rows()
    eq(#rows, 2) eq(rows[1].t, "item") eq(rows[1].id, "Base.Sledgehammer") eq(rows[1].at, 12.5) eq(rows[2].id, "Base.Axe")
    local decoded = {}
    for i, r in ipairs(rows) do decoded[i] = assert(Watched.accept(Json.decode(Json.encode(r)))) end
    Watched.reset()
    Watched.load(decoded)
    eq(Watched.count, 2) eq(Watched.entries()[1].id, "Base.Sledgehammer") eq(Watched.entries()[1].at, 12.5) eq(Watched.dirty, false)
    for _, bad in ipairs({ { t = "item" }, { t = "item", id = 4 }, { t = "item", id = "Sledgehammer" }, { t = "item", id = "Base.Axe", at = "x" },
        { t = "item", id = "Base.Axe", at = -1 }, { t = "other", id = "Base.Axe" }, { t = "item", id = "Base. Axe" }, { t = "item", id = string.rep("a", 101) .. ".b" } }) do
        eq(Watched.accept(bad), nil)
    end
    assert(Watched.accept({ t = "item", id = "mymod.Big-Axe_2" }), "a mod's item")
    Watched.load({ { t = "item", id = "Base.Axe" }, { t = "item", id = "Base.Axe" }, { t = "item", id = "bad" } })
    eq(Watched.count, 1, "twice is once")
end)

-- Progress toward a claim ---------------------------------------------------------------------------
-- The model's own thresholds, as its code states them: a group speaks for itself at 10 revisits
-- (Revisit.advice), a range of the respawn interval at 10 revisits weighed (Hypotheses.range's `least`), a
-- percentage after 100 outcomes in 20 buildings on 5 days (Revisit.GATE) and forecasts that beat a coin toss.
test("the thresholds said are the model's own: 10 revisits of a kind, 10 weighed, 100 outcomes in 20 buildings on 5 days", function()
    eq(Revisit.LEAST, 10) eq(Hypotheses.LEAST, 10)
    eq(Revisit.GATE.outcomes, 100) eq(Revisit.GATE.buildings, 20) eq(Revisit.GATE.windows, 5)
    -- The rules still hold at those numbers: 9 revisits of a kind say nothing, the 10th does.
    Revisit.reset()
    local key = Revisit.groupKey("1/1/1", false, "kitchen", 30)
    for i = 1, 9 do Revisit.observe(key, "b" .. i, i * 30, i % 2 == 0, "c" .. i, i * 30 - 30) end
    local a = Revisit.advice(key)
    eq(a.text, "revisit_sparse") eq(a.n, 9) eq(a.need, 10)
    Revisit.observe(key, "b10", 300, true, "c10", 270)
    a = Revisit.advice(key)
    eq(a.n, 10) assert(a.text ~= "revisit_sparse", "ten is enough to speak")
    eq(a.need, nil)
    -- Nine weighed revisits give no range; the tenth does (or says why it cannot): not "sparse".
    local h = Hypotheses.new()
    for i = 1, 9 do Hypotheses.observe(h, 100, true) end
    local range, why = Hypotheses.range(h, 0.8, Hypotheses.LEAST)
    eq(range, nil) eq(why, "sparse")
    Hypotheses.observe(h, 100, true)
    range, why = Hypotheses.range(h, 0.8, Hypotheses.LEAST)
    assert(range ~= nil or why ~= "sparse", "ten weighed revisits are enough to answer")
end)
test("progress toward a percentage counts the scope's outcomes, buildings and days against the gate, then the forecasts", function()
    Revisit.reset()
    local key = Revisit.groupKey("1/1/1", false, "kitchen", 30)
    local p = Revisit.progress(key)
    eq(p.outcomes, 0) eq(p.buildings, 0) eq(p.windows, 0) eq(p.counts, false) eq(p.done, false) eq(p.need, Revisit.GATE)
    -- 12 outcomes in 12 buildings on 3 days (a day is a window of 24 hours): 12 of 100, 12 of 20, 3 of 5.
    for i = 1, 12 do Revisit.observe(key, "b" .. i, 24 * ((i - 1) % 3) + 1, i % 2 == 0, "c" .. i, 0) end
    p = Revisit.progress(key)
    eq(p.outcomes, 12) eq(p.buildings, 12) eq(p.windows, 3) eq(p.counts, false) eq(p.done, false)
    eq(Revisit.calibrated(key), false)
    local a = Revisit.advice(key)
    assert(a.progress, "ten or more and no percentage: how far it is is given") eq(a.progress.outcomes, 12) eq(a.p, nil)
    -- (The sentences are the real texts, read from the translation file in plain Lua only; the nothing-missing answers need none.)
    eq(Why.revisitProgress({ counts = true, beats = true, done = true, outcomes = 100, buildings = 20, windows = 5, need = Revisit.GATE }, function() return "" end), nil, "nothing missing")
    eq(Why.revisitProgress(nil, function() return "" end), nil)
    if not strings then return end
    eq(Why.revisitProgress(a.progress, say),
        "No percentage yet: 12 of 100 revisits counted under these rules, in 12 of 20 buildings and on 3 of 5 days")
    -- Counts past the gate are the real counts (here the buildings are what is short).
    eq(Why.revisitProgress({ counts = false, done = false, outcomes = 150, buildings = 12, windows = 3, need = Revisit.GATE }, say),
        "No percentage yet: 150 of 100 revisits counted under these rules, in 12 of 20 buildings and on 3 of 5 days")
    -- The counts met but the forecasts no better than a half: said, not a count.
    eq(Why.revisitProgress({ counts = true, beats = false, done = false, outcomes = 100, buildings = 20, windows = 5, need = Revisit.GATE }, say),
        "No percentage yet: the forecasts have not yet done better than a coin toss")
end)
test("the counts for the gate come as the gate asks: enough of each, and forecasts better than a half", function()
    Revisit.reset()
    local key = Revisit.groupKey("1/1/1", false, "kitchen", 30)
    -- A scope whose counts are met by construction, forecasts better than a half (brier below base).
    local sc = Revisit.scope(key)
    sc.n, sc.nb, sc.nw, sc.brier, sc.base = 100, 20, 5, 10, 25
    local p = Revisit.progress(key)
    eq(p.counts, true) eq(p.beats, true) eq(p.done, true) eq(Revisit.calibrated(key), true, "the same question")
    sc.brier = 25
    p = Revisit.progress(key)
    eq(p.counts, true) eq(p.beats, false) eq(p.done, false) eq(Revisit.calibrated(key), false)
    sc.n = 99
    p = Revisit.progress(key)
    eq(p.counts, false) eq(p.beats, nil) eq(p.done, false)
    sc.n, sc.nb = 100, 19
    eq(Revisit.progress(key).counts, false, "19 buildings")
    sc.nb, sc.nw = 20, 4
    eq(Revisit.progress(key).counts, false, "4 days")
end)
test("the texts for the sparse claims say how many of how many", function()
    eq(say("revisit_sparse", 3, 10), "Not enough revisits like this one to say (3 of 10 needed so far)")
    eq(say("restockSparse", 4, 10), "Restock rule not readable here; not enough revisits to say (4 of 10 needed so far)")
end)

-- Going through a door or window, end to end through Watch.passage with stand-ins for the game's squares
-- and objects (what the game's objects answer was read from its code, not run) --------
local World = require "SecondNature/Core/World/Buildings"
local realFromDef = World.fromDef
local Watch = require "SecondNature/Map/Watch"
local Options = require "SecondNature/Map/Options"
local Memory = require "SecondNature/Core/World/Memory"
local Items = require "SecondNature/Map/Items"

local squares, cellCalls = {}, 0
local function key(x, y, z) return x .. "," .. y .. "," .. z end
local HOUSE = { getDef = function() return { id = "0,0,10,10" } end }
World.fromDef = function(def) return def and { id = def.id, title = "Shop" } or nil end
World.ready = true
function getCell()
    cellCalls = cellCalls + 1
    return { getGridSquare = function(_, x, y, z) return squares[key(x, y, z)] end }
end
-- A square, inside the house (its 10 by 10 box at 0,0) or out.
local function square(x, y, z)
    local inside = x >= 0 and x <= 10 and y >= 0 and y <= 10
    local s = { objects = {}, frames = false }
    s.getX, s.getY, s.getZ = function() return x end, function() return y end, function() return z end
    s.getBuilding = function() return inside and HOUSE or nil end
    s.isInARoom = function() return inside end
    s.getRoom = function() return nil end
    s.isCanSee = function() return false end -- nothing here is seen: a passage does not ask
    s.getSpecialObjects = function() return java(s.objects) end
    s.getObjects = function() return java(s.objects) end
    s.hasWindowFrame = function() return s.frames end
    squares[key(x, y, z)] = s
    return s
end
local function at(x, y, z) return squares[key(x, y, z or 0)] or square(x, y, z or 0) end
local function put(x, y, o)
    local s = at(x, y)
    o.getSquare = function() return s end
    s.objects[#s.objects + 1] = o
    return o
end
local function door(t)
    return { classes = { IsoObject = true, IsoDoor = true }, isNorth = function() return t.north == true end, isOpen = function() return t.open ~= false end,
        isBarricaded = function() return t.barricaded == true end, isExterior = function() return t.exterior ~= false end }
end
local function window(t)
    return { classes = { IsoObject = true, IsoWindow = true }, isNorth = function() return t.north == true end, isOpen = function() return t.open ~= false end,
        isSmashed = function() return t.smashed == true end, isGlassRemoved = function() return false end,
        isBarricaded = function() return t.barricaded == true end, isExterior = function() return t.exterior ~= false end }
end
local function built(t)
    return { classes = { IsoObject = true, IsoThumpable = true }, isDoor = function() return true end, isWindow = function() return false end,
        isNorth = function() return t.north == true end, isOpen = function() return t.open ~= false end, isBarricaded = function() return false end }
end
local function frame(t)
    return { classes = { IsoObject = true, IsoWindowFrame = true }, isNorth = function() return t.north == true end, hasWindow = function() return false end,
        isBarricaded = function() return false end }
end
local vehicle, dead = nil, false
local standing
local player = { getPlayerNum = function() return 0 end, isLocalPlayer = function() return true end, isDead = function() return dead end, getVehicle = function() return vehicle end,
    getCurrentSquare = function() return standing end }
local body = Body.of(player)
local function stand(x, y, z) standing = at(x, y, z or 0) Watch.passage(body) end

-- The house, 10 by 10 at 0,0: doors on the north wall (y 0, across is y -1), a window on the west wall.
put(5, 0, door({ north = true }))                             -- an open front door
put(8, 0, door({ north = true, open = false }))              -- a closed door
put(2, 0, door({ north = true, barricaded = true }))         -- an open door behind a barricade
put(7, 0, door({ north = true, exterior = false }))          -- a door between two rooms
put(0, 7, window({}))                                         -- an open window on the west wall
put(0, 3, window({ smashed = true, open = false }))          -- a broken window
put(9, 0, built({ north = true }))                           -- a door the player built, open
put(3, 0, frame({ north = true })) at(3, 0).frames = true     -- an empty window frame
-- A gate in the yard, no building on either side.
put(30, 30, built({ north = true }))
at(30, 29)
local ID = "0,0,10,10"

local function used()
    local s = Access.summary(ID)
    return s and s.used or nil
end

test("through the front door, in and out: kept as the strongest evidence with in or out and when", function()
    Access.reset() Watch.reset()
    recording()
    hours = 100.04
    stand(5, -1)
    eq(used(), nil, "the first look has nothing to compare with")
    hours = 100.54
    stand(5, 0)
    local u = used()
    assert(u, "went in") eq(u.kind, "d") eq(u.dir, "i") near(u.t, 100.5, 1e-9)
    eq(Access.value(ID), "open")
    local s = Access.summary(ID)
    eq(s.codes.O, 1, "the door was open as the player went through") eq(s.n, 1)
    local w = Access.ways(ID)[1]
    eq(w.x, 5) eq(w.y, 0) eq(w.edge, "N") eq(w.code, "O")
    local line = said('what="went through a way in"')
    assert(line, "logged")
    has(line, "dir=in") has(line, "kind=door") has(line, "after=open")
    stand(5, 1) stand(5, 2)
    near(used().t, 100.5, 1e-9, "walking on inside is no new passage")
    hours = 103.02
    stand(5, 1) stand(5, 0)
    near(used().t, 100.5, 1e-9)
    stand(5, -1)
    u = used()
    eq(u.dir, "o") near(u.t, 103.0, 1e-9) eq(u.kind, "d")
    has(said("dir=out") or "", 'what="went through a way in"')
end)
test("a climb through an open or broken window, and an empty frame, counts as a window", function()
    Access.reset() Watch.reset()
    hours = 110.0
    stand(-1, 7) stand(0, 7)
    local u = used()
    eq(u.kind, "w") eq(u.dir, "i")
    local w = Access.ways(ID)[1]
    eq(w.x, 0) eq(w.y, 7) eq(w.edge, "W") eq(w.code, "o")
    hours = 111.0
    stand(-1, 3) stand(0, 3)
    u = used()
    eq(u.kind, "w") near(u.t, 111.0, 1e-9)
    local codes = {}
    for _, way2 in ipairs(Access.ways(ID)) do codes[way2.x .. "," .. way2.y] = way2.code end
    eq(codes["0,3"], "s", "a broken window, the glass in the frame")
    Access.reset() Watch.reset()
    hours = 112.0
    stand(3, -1) stand(3, 0)
    u = used()
    eq(u.kind, "w", "an empty frame is a window") eq(u.dir, "i")
    eq(Access.ways(ID)[1].code, "o")
end)
test("a door the player built counts when one side is in a building and the other is not", function()
    Access.reset() Watch.reset()
    hours = 120.0
    stand(9, -1) stand(9, 0)
    eq(used().kind, "d") eq(used().dir, "i")
end)
test("a closed or barricaded way cannot have been gone through: the square changed some other way, nothing is kept", function()
    Access.reset() Watch.reset()
    recording()
    stand(8, -1) stand(8, 0)
    eq(used(), nil) eq(Access.summary(ID), nil, "not even the way is kept from this")
    has(said('what="went through a way in, not counted"') or "", "seen closed or barricaded")
    stand(2, -1) stand(2, 0)
    eq(used(), nil) eq(Access.count, 0)
end)
test("a door between two rooms, or a gate in the yard, is no way into a building", function()
    Access.reset() Watch.reset()
    stand(7, -1) stand(7, 0)
    eq(Access.count, 0, "the door's own isExterior says it is inside")
    stand(30, 28) stand(30, 29) stand(30, 30)
    eq(Access.count, 0, "no building on either side")
end)
test("two squares between looks cross both edges; more than three, a diagonal, another level or standing still cross nothing", function()
    Access.reset() Watch.reset()
    hours = 130.0
    stand(5, -2) stand(5, 0)
    eq(used() and used().dir, "i", "a runner a square or two on")
    Access.reset() Watch.reset()
    stand(5, -30) stand(5, 0)
    eq(Access.count, 0, "a teleport")
    stand(4, -1) stand(5, 0)
    eq(Access.count, 0, "a diagonal, with the door beside both squares")
    -- A door on the first floor (a balcony's), the same way along: not a way in.
    local upstairs = at(5, 0, 1)
    local balcony = door({ north = true })
    balcony.getSquare = function() return upstairs end
    upstairs.objects[1] = balcony
    stand(4, 0, 1) stand(5, -1, 1) stand(5, 0, 1)
    eq(Access.count, 0, "the first floor: ways in are on the ground floor")
    eq(standing:getZ(), 1)
    -- Coming down by the stairs: a change of level, whatever is beside.
    stand(5, 0, 0)
    eq(Access.count, 0, "another level is crossed no edge")
    Access.reset() Watch.reset()
    stand(5, -1) stand(5, -1) stand(5, -1)
    eq(Access.count, 0, "standing still")
end)
test("in a vehicle nothing counts, and the first look after leaving it has no square to compare with", function()
    Access.reset() Watch.reset()
    stand(5, -1)
    vehicle = {}
    stand(5, 0)
    eq(Access.count, 0, "a vehicle through a doorway")
    vehicle = nil
    stand(5, -1)
    eq(Access.count, 0, "getting out is a new first look")
    stand(5, 0)
    eq(used() and used().dir, "i", "and the next step through the door counts")
end)
test("with the memory off, or the player dead, nothing is read and nothing counts", function()
    Access.reset() Watch.reset()
    local get = Options.get
    Options.get = function(id) if id == "remember" then return false end return get(id) end
    stand(5, -1) stand(5, 0)
    Options.get = get
    eq(Access.count, 0)
    stand(5, -1)
    dead = true
    stand(5, 0)
    dead = false
    eq(Access.count, 0)
    stand(5, -1) stand(5, 0)
    eq(used() and used().dir, "i", "alive and remembering again")
end)
test("while the player stands on the same square a look reads one square and compares, nothing more", function()
    Access.reset() Watch.reset()
    stand(5, 5)
    local before = cellCalls
    for _ = 1, 100 do Watch.passage(body) end
    eq(cellCalls, before, "no call into the game's cell")
    stand(5, 6)
    eq(cellCalls, before + 1, "a step asks for the cell once and finds nothing")
end)

-- Telling the player when a container they look into holds something on the list -----------------------
do
    local function holder(types)
        local o = { classes = { IsoObject = true }, containers = {} }
        local s = at(60, 60)
        o.getContainerCount = function() return #o.containers end
        o.getContainerByIndex = function(_, i) return o.containers[i + 1] end
        o.getSquare = function() return s end
        o.getSpriteName = function() return "furn_crate" end
        o.getContainerIndex = function(_, c2) for i, x in ipairs(o.containers) do if x == c2 then return i - 1 end end return -1 end
        o.getObjectIndex = function() return 0 end
        local c = { list = {} }
        for _, kind in ipairs(types) do c.list[#c.list + 1] = { getFullType = function() return kind end } end
        c.getType = function() return "crate" end
        c.getParent = function() return o end
        c.getContainingItem, c.getVehiclePart = function() return nil end, function() return nil end
        c.getItems = function() return java(c.list) end
        c.contains = function() return false end
        c.isExplored, c.isHasBeenLooted, c.getCustomName = function() return true end, function() return false end, function() return nil end
        c.getContentsWeight, c.getCapacity, c.getSourceGrid = function() return 0 end, function() return 50 end, function() return nil end
        o.containers[1] = c
        s.objects = { o }
        return c
    end
    local function script(name, full)
        return { getDisplayName = function() return name end, getFullName = function() return full end, getDisplayCategory = function() return "Tool" end,
            getObsolete = function() return false end, isHidden = function() return false end, getTags = function() return { toArray = function() return {} end } end }
    end
    local step = Items.builder(java({ script("Sledgehammer", "Base.Sledgehammer"), script("Sledgehammer", "Base.Sledgehammer2"), script("Axe", "Base.Axe"),
        script("Nails", "Base.Nails") }))
    while not step() do end
    local shownTo = {}
    getPlayerLoot = function(n) return { isReallyVisible = function() return true end, isCollapsed = false, inventoryPane = { inventory = shownTo[n] } } end
    local function person(n)
        return { classes = { IsoPlayer = true }, isLocalPlayer = function() return true end, getPlayerNum = function() return n end,
            isDead = function() return false end, isAsleep = function() return false end }
    end
    local looker, second = person(0), person(1)
    local told = {}
    Watch.onWatched = function(hits, record, pn) told[#told + 1] = { hits = hits, key = record.key, pn = pn } end
    -- A look: shown, then past the settling time, then looked at again some while later.
    local function look(container, ticks, who)
        who = who or looker
        shownTo[who:getPlayerNum()] = container
        for _ = 1, ticks or 3 do clock = clock + 200 Watch.tick(Body.of(who)) end
    end
    test("split screen: the notice goes to the player whose window it was", function()
        Memory.reset() Watch.reset() Watched.reset() told = {}
        Watched.add("Base.Axe", 1)
        look(holder({ "Base.Axe" }), 4, second)
        eq(#told, 1) eq(told[1].pn, 1, "player two's window")
        look(nil, 1, second)
    end)
    test("a watched item in a container told once a visit, not every frame, naming every item of its name", function()
        Memory.reset() Watch.reset() Watched.reset() told = {}
        Watched.add("Base.Sledgehammer", 1)
        local crate = holder({ "Base.Sledgehammer", "Base.Sledgehammer2", "Base.Nails" })
        recording()
        look(crate, 10)
        eq(#told, 1, "ten looks, one notice")
        eq(told[1].hits[1].id, "Base.Sledgehammer") eq(told[1].hits[1].n, 2, "both Sledgehammers") eq(#told[1].hits, 1)
        eq(told[1].key, "world:60:60:0:#0:furn_crate:0:crate") eq(told[1].pn, 0)
        local line = said('what="on the list, seen here"')
        assert(line, "logged") has(line, "told=true")
        -- The contents change while it is open: not a new visit.
        crate.list[#crate.list + 1] = { getFullType = function() return "Base.Axe" end }
        look(crate, 4)
        eq(#told, 1, "the same visit")
        -- Closed and opened again: another visit.
        look(nil, 1)
        look(crate, 3)
        eq(#told, 2, "a visit again")
    end)
    test("nothing told for a container with nothing on the list, or when the list is empty", function()
        Memory.reset() Watch.reset() Watched.reset()
        told = {}
        Watched.add("Base.Axe", 1)
        look(holder({ "Base.Nails", "Base.Nails" }), 4)
        eq(#told, 0)
        look(nil, 1)
        Watched.reset()
        look(holder({ "Base.Axe" }), 4)
        eq(#told, 0, "an empty list is never asked")
    end)
    test("an item taken off the list is not told again; two items are told together", function()
        Memory.reset() Watch.reset() Watched.reset()
        told = {}
        Watched.add("Base.Sledgehammer", 1) Watched.add("Base.Axe", 2)
        local crate = holder({ "Base.Axe", "Base.Sledgehammer" })
        look(crate, 4)
        eq(#told, 1) eq(#told[1].hits, 2) eq(told[1].hits[1].id, "Base.Sledgehammer", "in the order the list is in") eq(told[1].hits[2].id, "Base.Axe")
        Watched.remove("Base.Sledgehammer")
        look(nil, 1)
        look(crate, 4)
        eq(#told, 2) eq(#told[2].hits, 1) eq(told[2].hits[1].id, "Base.Axe")
    end)
    test("the notice is one short line naming the first items and counting the rest", function()
        local names, more = Watched.names({ { id = "Base.Sledgehammer", n = 2 }, { id = "Base.Axe", n = 1 }, { id = "Base.Nails", n = 1 }, { id = "Base.Saw", n = 1 } }, Items.name, 3)
        eq(say("watchedHere", table.concat(names, ", ") .. " " .. say("andMore", more)), "On your watch list: Sledgehammer x2, Axe, Nails and 1 more")
    end)
end

-- The access facet and Why this result, through a search over saved places in two buildings ------------------
do
    World.fromDef = realFromDef
    local Search = require "SecondNature/Map/Search"
    local Places = require "SecondNature/Map/Places"
    local function room(name) return { getName = function() return name end, getZ = function() return 0 end } end
    local function building(x, y, name)
        return { getRooms = function() return java({ room(name) }) end, getX = function() return x end, getY = function() return y end,
            getX2 = function() return x + 10 end, getY2 = function() return y + 10 end }
    end
    local function names(q)
        local out = {}
        for _, r in ipairs((Search.run(q, 0, 0, 20, { now = 10 }))) do out[#out + 1] = r.title end
        table.sort(out)
        return table.concat(out, ",")
    end
    test("the access facet follows a passage: a building seen shut is open once the player went through it", function()
        local step = World.builder(java({ building(0, 0, "kitchen"), building(1000, 0, "kitchen") }))
        while not step() do end
        Memory.reset()
        Places.list, Places.routes = { { name = "Front", x = 5, y = 5, id = 1 }, { name = "Shop", x = 1005, y = 5, id = 2 } }, {}
        Access.reset()
        Access.see("0,0,10,10", { way(5, 0, "N", "C") }, 5)
        Access.see("1000,0,1010,10", { way(1005, 0, "N", "C") }, 5)
        eq(names("kind:saved access:closed"), "Front,Shop") eq(names("kind:saved access:open"), "")
        Access.passed("0,0,10,10", way(5, 0, "N", "O"), "d", "i", 6)
        eq(names("kind:saved access:open"), "Front", "the one gone through") eq(names("kind:saved access:closed"), "Shop")
        -- Why this result says it (its line comes from the building's summary, as Search gives it).
        local r = Search.run("kind:saved front", 0, 0, 20, { now = 10 })[1]
        local out = Why.lines(r, { say = function(k, ...) return k .. "(" .. table.concat({ ... }, "|") .. ")" end, ago = function(h) return "ago" .. tostring(10 - h) end, chance = function() return "" end })
        local all = table.concat(out, "\n")
        has(all, "why_accessOpen(", "the open line") has(all, "why_accessUsed(", "and the passage")
        has(all, "way_usedDoor()|way_usedIn()|ago4)", "a door, in, 4 hours before hour 10")
        Places.list = {}
        Access.reset()
    end)
end

-- What the player does with the list: the menu entries, the file, the "What I remember" list --------------
do
    -- Game pulls in the windows' modules, which ask the game for its ISUI classes: the core's doubles stand in for them.
    T.S.load("core/ui/doubles.lua")
    -- The words of the game: the real file in plain Lua (the game's Lua cannot read it); in the game's lane the keys stand for themselves.
    getTextOrNull = function(k) return strings and strings[k] or k end
    function getText(k, ...)
        if not strings then return k end
        local s = assert(strings[k], k)
        for i, v in ipairs({ ... }) do s = string.gsub(s, "%%" .. i, (string.gsub(tostring(v), "%%", "%%%%"))) end
        return s
    end
    function getSandboxOptions() return { getOptionByName = function() return nil end } end
    function getSpecificPlayer() return nil end
    local Files = require "SecondNature/Map/Files"
    local Menu = require "SecondNature/Core/UI/Menu"
    local Game = T.loadKeepingEnv("SecondNature/Map/Game")
    local Actions = require "SecondNature/Map/UI/Actions"
    local Navigate = require "SecondNature/Map/UI/Navigate"
    local Dock = require "SecondNature/Map/UI/Dock"
    Game.loaded = true
    local told = {}
    Game.told = function(key, ...) told[#told + 1] = "good:" .. key .. ":" .. table.concat({ ... }, ",") end
    Game.tell = function(key, ...) told[#told + 1] = "bad:" .. key .. ":" .. table.concat({ ... }, ",") end
    local watch, unwatch = Actions.item[1], Actions.item[2]
    local group = { name = "Sledgehammer", types = { "Base.Sledgehammer", "Base.Sledgehammer2" } }
    local function saved()
        local rows = Files.load("watched", Watched.accept) or {}
        local out = {}
        for _, r in ipairs(rows) do out[#out + 1] = r.id end
        return table.concat(out, ",")
    end
    -- An entry chosen as the menu does: whether it did what it was asked (a failure answers false and a reason).
    local function chosen(entry, ctx)
        local result = Menu.run(entry, ctx)
        return result ~= nil and result ~= false
    end

    test("Tell me when I see this: offered once, kept in the world's own file at once, and Stop telling me undoes it", function()
        Watched.reset() told = {}
        hours = 100
        local ctx = { surface = "results", group = group }
        eq(watch.when(ctx), true) eq(unwatch.when(ctx), false, "nothing to stop yet")
        recording()
        eq(chosen(watch, ctx), true)
        eq(Watched.has("Base.Sledgehammer"), true)
        eq(saved(), "Base.Sledgehammer", "on disk without waiting for the game to save")
        eq(Watched.dirty, false)
        eq(told[1], "good:watchAdded:Sledgehammer")
        -- What was asked and what changed, in the log.
        has(said('what=added') or "", "item=Base.Sledgehammer")
        eq(watch.when(ctx), false, "already on the list") eq(unwatch.when(ctx), true)
        -- Any ID of the name's group counts as the item being on the list.
        Watched.remove("Base.Sledgehammer") Watched.add("Base.Sledgehammer2", 1)
        eq(watch.when(ctx), false) eq(unwatch.when(ctx), true)
        eq(chosen(unwatch, ctx), true)
        eq(Watched.count, 0) eq(saved(), "", "gone from the file too")
        has(said("what=removed") or "", "item=Base.Sledgehammer2")
        eq(unwatch.when(ctx), false)
        eq(watch.when({ surface = "results" }), false, "an answer that is not an item")
        Game.loaded = false
        eq(watch.when(ctx), false, "not while the world is loading")
        Game.loaded = true
    end)
    test("a full list refuses and says so, keeping everything on it", function()
        Watched.reset() told = {}
        for i = 1, Watched.MOST do Watched.add("Base.Item" .. i, 1) end
        recording()
        eq(chosen(watch, { surface = "results", group = group }), false)
        eq(Watched.count, 50) eq(Watched.has("Base.Item1"), true) eq(Watched.has("Base.Sledgehammer"), false)
        eq(told[1], "bad:watchFull:50")
        has(said("what=\"not added\"") or "", "why=full")
        if strings then eq(say("watchFull", 50), "The watch list is full (50 items). Stop telling you about one first.") end
    end)
    test("the notice is said above the head of the player whose window it was, with the first three names and the rest counted", function()
        if not strings then T.skip("the texts are read from the translation file in plain Lua only") end
        local halo, players = {}, { [0] = { id = "first" }, [1] = { id = "second" } }
        local savedPlayer, savedHalo, savedBody = getSpecificPlayer, HaloTextHelper, Game.told
        getSpecificPlayer = function(n) return players[n] end
        HaloTextHelper = { addGoodText = function(p, text) halo[#halo + 1] = p.id .. ": " .. text end }
        -- Game.told is the notice's route to the head of the player it names: the real one, here.
        Game.told, Game.toldTo = savedBody, Game.toldTo
        local ok, why = pcall(function()
            local hits = { { id = "Base.Sledgehammer", n = 2 }, { id = "Base.Axe", n = 1 }, { id = "Base.Nails", n = 1 }, { id = "Base.Sledgehammer2", n = 1 } }
            Watch.onWatched(hits, { key = "k" }, 1)
            Watch.onWatched({ hits[2] }, { key = "k" }, 0)
        end)
        getSpecificPlayer, HaloTextHelper = savedPlayer, savedHalo
        if not ok then error(why, 0) end
        eq(halo[1], "second: On your watch list: Sledgehammer x2, Axe, Nails and 1 more")
        eq(halo[2], "first: On your watch list: Axe")
    end)
    test("the list is shown in What I remember, each entry with a way to stop, and a change redraws it", function()
        Watched.reset() told = {}
        local step = Items.builder(java({ { getDisplayName = function() return "Axe" end, getFullName = function() return "Base.Axe" end, getDisplayCategory = function() return "Tool" end,
            getObsolete = function() return false end, isHidden = function() return false end, getTags = function() return { toArray = function() return {} end } end } }))
        while not step() do end
        Watched.add("Base.Axe", 97) Watched.add("mod.Unknown", 99.5)
        hours = 100
        local opened = nil
        local realOpen = Navigate.openMenu
        Navigate.openMenu = function(list, entries, ctx) opened = { entries = entries, ctx = ctx } return true end
        local view = Dock.memoryView({ memory = { changed = {}, changedAll = 0, restock = {}, nearest = {}, containers = 0, entered = 0, searched = 0 } })
        local at = nil
        local head = strings and "Telling you when you see (2 of 50)" or "UI_SecondNature_map_watchList"
        for i, r in ipairs(view.rows) do if r.kind == "head" and r.text == head then at = i end end
        assert(at, "a header counting them")
        local axe, unknown = view.rows[at + 1], view.rows[at + 2]
        eq(axe.title, "Axe") eq(unknown.title, "mod.Unknown", "an item the game does not list is shown by its ID")
        if strings then eq(axe.sub, "added 3 h ago") eq(unknown.sub, "added just now") end
        axe.menu(nil, 0, 0, nil)
        eq(#opened.entries, 1) eq(opened.entries[1].label(), strings and "Stop telling me" or "UI_SecondNature_map_watchStop") eq(opened.entries[1].when(), true)
        Game.loaded = false
        eq(opened.entries[1].when(), false, "not while the world is loading")
        Game.loaded = true
        local before = Watched.version
        eq(chosen(opened.entries[1], opened.ctx), true)
        eq(Watched.has("Base.Axe"), false) eq(Watched.has("mod.Unknown"), true)
        assert(Watched.version > before, "the dock sees the change and builds the view again")
        eq(saved(), "mod.Unknown")
        view = Dock.memoryView({ memory = { changed = {}, changedAll = 0, restock = {}, nearest = {}, containers = 0, entered = 0, searched = 0 } })
        local titles = {}
        for _, r in ipairs(view.rows) do if r.title then titles[r.title] = true end end
        eq(titles.Axe, nil, "the one stopped is no longer listed") eq(titles["mod.Unknown"], true)
        Watched.reset()
        view = Dock.memoryView({ memory = { changed = {}, changedAll = 0, restock = {}, nearest = {}, containers = 0, entered = 0, searched = 0 } })
        for _, r in ipairs(view.rows) do assert(not (r.kind == "head" and r.text == head), "an empty list shows nothing") end
        Navigate.openMenu = realOpen
    end)

    -- Progress, as the player reads it ---------------------------------------------------------------
    local Restock = require "SecondNature/Map/Restock"
    test("a restock claim that cannot be made yet says how many revisits of how many; at ten it answers", function()
        if not strings then T.skip("the texts are read from the translation file in plain Lua only") end
        -- The game does not give the respawn rule (no option is readable): the interval is guessed from revisits.
        Revisit.reset()
        Revisit.hypo = Hypotheses.new()
        local record = { x = 5, y = 5, z = 0, at = 90, count = 2, looted = true, items = {}, key = "5,5,0:crate:0" }
        for i = 1, 4 do Revisit.weigh(100, true) end
        local text = Actions.restockText(record)
        eq(text, "Restock rule not readable here; not enough revisits to say (4 of 10 needed so far)")
        for i = 5, 9 do Revisit.weigh(100, true) end
        eq((Actions.restockText(record)), "Restock rule not readable here; not enough revisits to say (9 of 10 needed so far)")
        Revisit.weigh(100, true)
        text = Actions.restockText(record)
        assert(not string.find(text, "needed so far", 1, true), "ten is the number: " .. tostring(text))
    end)
    test("a revisit claim says how many of ten revisits of its kind, then how far the percentage is", function()
        if not strings then T.skip("the texts are read from the translation file in plain Lua only") end
        Revisit.reset()
        local record = { x = 5, y = 5, z = 0, at = 70, count = 2, looted = true, items = {}, key = "5,5,0:crate:0" }
        hours = 100
        local key = Revisit.groupKey(Revisit.generation(Restock.rules()), false, nil, 30)
        for i = 1, 3 do Revisit.observe(key, "b" .. i, 24 * (i - 1) + 1, i % 2 == 0, "c" .. i, 0) end
        local text, progress = Actions.revisitText(record)
        eq(string.sub(text, 1, 66), "Not enough revisits like this one to say (3 of 10 needed so far)  ")
        eq(progress, nil, "under ten, the count of ten is the one to say")
        for i = 4, 12 do Revisit.observe(key, "b" .. i, 24 * ((i - 1) % 3) + 1, i % 2 == 0, "c" .. i, 0) end
        text, progress = Actions.revisitText(record)
        assert(not string.find(text, "needed so far", 1, true), text)
        eq(progress, "No percentage yet: 12 of 100 revisits counted under these rules, in 12 of 20 buildings and on 3 of 5 days")
        -- Once the gate is passed and the forecasts beat a half, no progress line (the percentage is shown).
        local sc = Revisit.scope(key)
        sc.n, sc.nb, sc.nw, sc.brier, sc.base = 100, 20, 5, 10, 25
        text, progress = Actions.revisitText(record)
        eq(progress, nil)
        has(text, "new contents on ")
    end)
end

T.finish()
