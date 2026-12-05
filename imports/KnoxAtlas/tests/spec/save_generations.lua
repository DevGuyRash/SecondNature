-- Save rounds (Rounds, Game.save, Game.saveSoon): what is on disk after a crash at every write of a round, and
-- after files that could not be written at all, read back as Game reads a world, against what the requirement
-- says: the container memory on disk may be newer than the journal, the revisit counts or the sightings of other
-- players only if the span is known after the next load. Expected values are worked out by hand from the scenario
-- (hours below), never taken from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] save_generations
--
-- The scenario (a multiplayer client, so there are sightings of other players): a full save at hour 100 holds two
-- containers, each looked into once at hour 100 (crate C1 in map cell 0_0, crate C2 in cell 3_3), journal, revisit
-- counts and sightings empty. Then C1 is looked into at 100.5 with a new item (a change since 100, entered in
-- the journal and counted as a revisit) and another player is seen near it at 100.6. A round takes the rows at
-- 100.7 and the world is read again at 100.9.
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq
T.quietLog()

-- A disk that can be cut. Every open of a file for writing (which empties it) and every write is one event; from
-- the event a crash is set at, nothing more reaches the disk (`half` lets half of that write through, as a line
-- cut in two). A path in `failing` takes nothing: its files are emptied when opened and every write to them is lost
-- (what a full disk does, since the writer hides the error).
local disk, events, crashAt, crashed, failing, during = {}, 0, nil, false, {}, nil
-- Something to do when a file whose path holds `pattern` is first written to: { pattern, fn }.
local watch = nil
T.installGame({ files = function() return disk end })
function isClient() return true end
local function takes(path)
    for part in pairs(failing) do if string.find(path, part, 1, true) then return false end end
    return true
end
local function event()
    if crashed then return false end
    events = events + 1
    if crashAt and events == crashAt.n then crashed = true return false, true end
    return true
end
-- The event each ledger copy was opened at in the run being made (when `opens` is a list), for the crash points.
local opens = nil
function getFileWriter(path)
    if event() then disk[path] = "" end
    if opens and string.find(path, "/rounds.", 1, true) then opens[#opens + 1] = events end
    local hooked = false
    return {
        write = function(_, s)
            if during and not hooked then hooked = true during() end
            if watch and not watch.done and string.find(path, watch.pattern, 1, true) then
                watch.done = true
                watch.fn()
            end
            local whole, cut = event()
            if not takes(path) then return end
            if whole then disk[path] = (disk[path] or "") .. s
            elseif cut and crashAt.half then disk[path] = (disk[path] or "") .. string.sub(s, 1, math.floor(#s / 2)) end
        end,
        close = function() end,
    }
end
function getFileReader(path)
    local text = disk[path]
    if not text then return nil end
    local lines, i = {}, 0
    for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    return { readLine = function() i = i + 1 return lines[i] end, close = function() end }
end
local hour, clock = 100, 0
function getGameTime() return { getWorldAgeHours = function() return hour end } end
function isGamePaused() return false end
function getSpecificPlayer() return nil end
function getTimestampMs() clock = clock + 0.01 return clock end

T.installFonts()
local Store = require "KnoxAtlas/Store"
local Memory = require "KnoxAtlas/Memory"
local Journal = require "KnoxAtlas/Journal"
local Revisit = require "KnoxAtlas/Revisit"
local Others = require "KnoxAtlas/Others"
local Rounds = require "KnoxAtlas/Rounds"
local Work = require "KnoxAtlas/Work"
local Json = require "KnoxAtlas/Json"
local Game = T.loadKeepingEnv("KnoxAtlas/Game")

local function copy(t) local o = {} for k, v in pairs(t) do o[k] = v end return o end
local function path(name) return Store.root .. Store.world .. "/" .. name .. ".txt" end

-- A world read back as Game.load reads the kept files and the container memory.
local function reload(at)
    hour = at
    Work.queue, Work.front = {}, {}
    Store.open(at)
    local step = Game.keptJob()
    while not step() do end
    Memory.load()
    Game.loaded = true
end
local function settle() for _ = 1, 5000 do if not Work.busy() then return end Work.tick(5, 5) end error("work did not finish") end
local function periodic() Game.saveSoon() settle() end
local function full() Game.save("test") end

local C1, C2 = "1,1,0:crate:0", "900,900,0:crate:0"
local KIND = "168/5/0"
-- A fresh look at a container as Watch.see makes it: what it holds now against the baseline, the journal entry
-- and the revisit made from that baseline (each marking the cell's new baseline as waiting for them), and in
-- multiplayer what was seen of other players between the two looks.
local function look(key, x, y, items, at)
    local n = 0
    for _, c in pairs(items) do n = n + c end
    local record, change, old, rebased = Memory.observe({ key = key, x = x, y = y, z = 0, type = "crate", items = items, count = n, at = at }, true)
    local others = nil
    if old and not rebased then
        others = Others.near(record.x, record.y, record.building, old.at, record.at)
        if change then change.others = others end
    end
    if change then
        Journal.add(record, change, at, nil)
    end
    if old and not rebased and others ~= "seen" and others ~= "lost" then
        Revisit.observe(Revisit.groupKey(KIND, true, "kitchen", record.at - old.at), record.building, record.at, change ~= nil, record.key, old.at)
    end
end

-- The world before the round: a full save at hour 100.
local function emptyWorld()
    disk, failing, during, crashAt, crashed = {}, {}, nil, nil, false
    Store.newGame = nil
    reload(99)
    look(C1, 1, 1, { A = 1 }, 100)
    look(C2, 900, 900, { A = 1 }, 100)
    hour = 100
    full()
    return copy(disk)
end
local S0 = emptyWorld()

local function play()
    look(C1, 1, 1, { A = 1, B = 2 }, 100.5)
    Others.saw(1, 1, nil, 100.6)
end

-- What was on disk, read back at hour `at`: the first container's baseline, how many journal entries and gaps there
-- are, how many revisits were counted (all scores), and whether a player was seen near it between its looks.
local function facts()
    local f = { gaps = {}, changes = 0, changes2 = 0, counted = 0 }
    f.at = Memory.cells["0_0"][C1].at
    f.at2 = Memory.cells["3_3"][C2].at
    for _, e in ipairs(Journal.entries) do
        if e.kind == "change" and e.key == C1 then f.changes = f.changes + 1 end
        if e.kind == "change" and e.key == C2 then f.changes2 = f.changes2 + 1 end
        if e.kind == "gap" then f.gaps[#f.gaps + 1] = e end
    end
    for _, sc in pairs(Revisit.scores) do f.counted = f.counted + sc.n end
    f.others = Others.near(1, 1, nil, 100.55, 100.9)
    return f
end

local function dropLedger(d) d[path("rounds")], d[path("rounds.new")] = nil, nil end
-- A world that an older version rewrote world.txt of: the field that says it had a ledger is gone, the ledger stays.
local function dropField(d)
    for _, name in ipairs({ "world", "world.new" }) do
        if d[path(name)] then d[path(name)] = (string.gsub(d[path(name)], ',"rounds":%d+', "")) end
    end
end

-- Rounds ---------------------------------------------------------------------------------------------------------

test("rounds: what the ledger says is read back, and what a round would leave is worked out without changing it", function()
    Rounds.reset()
    eq(Rounds.known, false) eq(#Rounds.stale(), 0, "no ledger: nothing is known stale") eq(Rounds.next(), 1)
    local row = { t = "rounds", memory = 5, files = { others = { r = 5, at = 10 }, journal = { r = 3, at = 7.5 }, revisit = { r = 4, at = 9 } } }
    eq(Rounds.accept(row), row)
    Rounds.load({ row })
    eq(Rounds.known, true) eq(Rounds.memory, 5) eq(Rounds.next(), 6, "past every round on record")
    local stale = Rounds.stale()
    eq(#stale, 2) eq(stale[1].name, "journal") eq(stale[1].since, 7.5) eq(stale[2].name, "revisit") eq(stale[2].since, 9)
    -- A round that wrote the journal whole and the memory: the ledger it would leave, the state as it was.
    local after = Rounds.row(6, { journal = { r = 6, at = 11 } }, true)
    eq(after.memory, 6) eq(after.files.journal.r, 6) eq(after.files.journal.at, 11) eq(after.files.revisit.r, 4) eq(after.files.revisit.at, 9) eq(after.files.others.r, 5)
    eq(Rounds.memory, 5) eq(Rounds.files.journal.r, 3)
    -- One that does not write the memory leaves its stamp where it was.
    eq(Rounds.row(6, {}, false).memory, 5)
    Rounds.set(after)
    eq(#Rounds.stale(), 2, "the sightings and the revisits are still older than the memory") eq(Rounds.stale()[1].name, "others") eq(Rounds.stale()[1].since, 10) eq(Rounds.stale()[2].name, "revisit")
    Rounds.reset()
end)

test("rounds: a ledger that makes no sense is not read", function()
    local good = { memory = 2, files = { journal = { r = 2, at = 1 } } }
    local bad = {
        { t = "other", memory = 2, files = {} }, { t = "rounds", memory = -1, files = {} }, { t = "rounds", memory = 1.5, files = {} },
        { t = "rounds", memory = 2 }, { t = "rounds", memory = 2, files = { journal = { r = 2 } } }, { t = "rounds", memory = 2, files = { journal = { r = "2", at = 1 } } },
        { t = "rounds", memory = 2, files = { revisit = { r = 1, at = 0 / 0 } } },
    }
    for i, row in ipairs(bad) do eq(Rounds.accept(row), nil, "bad row " .. i) end
    good.t = "rounds"
    eq(Rounds.accept(good), good)
    Rounds.load(bad)
    eq(Rounds.known, false)
    Rounds.reset()
end)

-- A crash at every write -------------------------------------------------------------------------------------------

-- Runs the round `kind` ("periodic" or "full") from S0 with the crash at event `n` (no crash when nil), and
-- reads what is left back at 100.9. Returns the events the round made and what was found.
local rounds = { periodic = periodic, full = full }
local function trial(kind, n, half, busy, fail)
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    play()
    for _, name in ipairs(fail or {}) do failing["/" .. name .. "."] = true end
    hour = 100.7
    -- A change found while the rows are being written: after they were taken (the journal's rows were).
    if busy then during = function() look(C2, 900, 900, { A = 1, B = 1 }, 100.66) end end
    events, crashed, crashAt = 0, false, n and { n = n, half = half } or nil
    opens = {}
    rounds[kind]()
    local count = events
    crashAt, crashed, during = nil, false, nil
    local left = copy(disk)
    reload(100.9)
    return count, facts(), left
end

for _, kind in ipairs({ "periodic", "full" }) do
    for _, busy in ipairs({ false, true }) do
        if not (kind == "full" and busy) then
            local name = kind .. (busy and ", a change found while the rows are written" or "")
            test("crash points, " .. name .. ": at every write, each file, each copy, each line cut, the memory is never newer than a file it may outrun", function()
                local total, whole = trial(kind, nil, false, busy)
                -- The ledger is written twice in a round that writes the memory (before it, and once it is on disk to its last
                -- cell), each time as two copies, `.new` and then the main one: events opens[1], opens[2], opens[3], opens[4].
                -- A load reads the main copy when it is whole, else the other; the main copy is emptied by its open. So the
                -- first ledger is read once the main copy's open happened (n > opens[2]) and the second likewise (n > opens[4]):
                -- the memory is cut short for a crash at n with opens[2] < n <= opens[4].
                local o = opens
                eq(#o, 4, "the ledger is written twice, two copies each")
                -- Without a crash: everything of the first container is on disk and nothing is a gap.
                eq(whole.at, 100.5) eq(whole.changes, 1) eq(whole.counted, 1) eq(whole.others, "seen") eq(#whole.gaps, 0) eq(#Others.gaps, 0)
                assert(total > 30, "a round makes dozens of writes: " .. total)
                local newer, older, equal = 0, 0, 0
                for n = 1, total do
                    for _, half in ipairs({ false, true }) do
                        local _, f = trial(kind, n, half, busy)
                        local what = name .. ", write " .. n .. (half and " cut in two" or " not made")
                        -- No file failed: a crash alone never leaves the memory newer than a file, so no span is lost.
                        local cut = n > o[2] and n <= o[4]
                        eq(#f.gaps, cut and 1 or 0, what .. ": gaps in the journal") eq(#Others.gaps, 0, what .. ": gaps in the sightings") eq(#Rounds.stale(), 0, what .. ": stale files")
                        if cut then
                            -- From the hour the memory was last written whole (the full save at 100) to the hour the round took its rows at.
                            eq(f.gaps[1].why, "unrecorded", what) eq(f.gaps[1].cause, "unsaved", what) eq(f.gaps[1].since, 100, what) eq(f.gaps[1].at, 100.7, what)
                        end
                        if f.at == 100.5 then
                            -- The memory holds the new baseline: the entry, the count and the sighting made from or after it are there.
                            newer = newer + 1
                            eq(f.changes, 1, what .. ": the journal lacks the entry the memory's baseline came from")
                            eq(f.counted, 1, what .. ": the revisit was not counted")
                            eq(f.others, "seen", what .. ": the sighting is not there")
                        elseif f.at == 100 then
                            older = older + 1
                        else
                            error(what .. ": a baseline from nowhere: " .. tostring(f.at))
                        end
                        -- The second container's change was found after the rows were taken: its baseline is not on disk unless its entry is.
                        if f.at2 ~= 100 then eq(f.changes2, 1, what .. ": the second container's new baseline without its entry") end
                        -- Looked at again after the restart with what it holds now: the change is entered and counted once, from either baseline.
                        look(C1, 1, 1, { A = 1, B = 2 }, 100.95)
                        local g = facts()
                        eq(g.changes, 1, what .. ": entered once")
                        -- Counted once, not twice. Not at all when the revisit file lost it and a sighting that survived (a file cut
                        -- short is read as far as it goes) says another player was near: that pair is evidence of nothing.
                        if f.counted == 1 then eq(g.counted, 1, what .. ": counted once") else assert(g.counted <= 1, what .. ": counted twice") end
                        if f.at == 100 and f.changes == 1 then equal = equal + 1 end
                    end
                end
                assert(newer > 0 and older > 0, "the crashes reach both states")
                assert(equal > 0, "and the one where the journal has the entry and the memory the old baseline")
            end)
        end
    end
end

-- A crash at every write of a round in which a file cannot be written: the memory may be on disk newer than the file
-- only with the span said (in the ledger, and in the marker file 2.3.x reads, before the memory is written).
for _, kind in ipairs({ "periodic", "full" }) do
    for _, which in ipairs({ "journal", "others" }) do
        test("crash points with the " .. which .. " failing, " .. kind .. ": the memory is newer than it only with the span said, for this version and for 2.3.x", function()
            local total = trial(kind, nil, false, false, { which })
            local newer = 0
            for n = 1, total do
                for _, half in ipairs({ false, true }) do
                    local _, f, left = trial(kind, n, half, false, { which })
                    local what = which .. " failing, " .. kind .. ", write " .. n .. (half and " cut in two" or " not made")
                    if which == "journal" then
                        eq(f.changes, 0, what .. ": the journal never held the entry")
                        -- A stale journal and a memory cut short are two incidents: two gaps from the same hour when both happened.
                        assert(#f.gaps <= 2, what)
                    end
                    if f.at == 100.5 then
                        newer = newer + 1
                        if which == "journal" then
                            assert(#f.gaps >= 1 and #f.gaps <= 2, what .. ": the memory is newer than the journal and no gap is said")
                            for _, g in ipairs(f.gaps) do eq(g.since, 100, what) eq(g.cause, "unsaved", what) end
                            local marker = left[path("unsaved")]
                            assert(marker and string.find(marker, '"by":"rounds"', 1, true) and string.find(marker, '"since":100', 1, true), what .. ": 2.3.x's marker lacks the span: " .. tostring(marker))
                        else
                            eq(f.others, "lost", what .. ": the memory is newer than the sightings and a pair is taken as none seen")
                            eq(f.changes, 1, what)
                            local marker = left[path("otherslost")]
                            assert(marker and string.find(marker, '"by":"rounds"', 1, true), what .. ": 2.3.x's marker lacks the span: " .. tostring(marker))
                        end
                    end
                end
            end
            assert(newer > 0, "the crashes reach the state with the new memory")
        end)
    end
end

-- A file that cannot be written ------------------------------------------------------------------------------------

local function failed(which, kind, rounds_)
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    play()
    for _, name in ipairs(which) do failing["/" .. name .. "."] = true end
    for i = 1, rounds_ or 1 do
        hour = 100.7 + i / 100
        if i > 1 then look(C1, 1, 1, { A = 1, B = 1 + i }, hour - 0.001) end
        rounds[kind]()
    end
    local before = facts()
    local left = copy(disk)
    failing = {}
    return before, left
end
local function memoryHolds(text) return string.find(disk[path("seen-0_0")] or "", text, 1, true) ~= nil end

for _, kind in ipairs({ "periodic", "full" }) do
    test("a journal that cannot be written (" .. kind .. "): the memory is written all the same, and after a restart the span is a gap in the journal", function()
        failed({ "journal" }, kind)
        eq(memoryHolds("B=2"), true, "the memory was not held back")
        reload(100.9)
        local f = facts()
        eq(f.at, 100.5) eq(f.changes, 0, "the entry is not in the journal")
        eq(#f.gaps, 1, "but the span is said") eq(f.gaps[1].why, "unrecorded") eq(f.gaps[1].cause, "unsaved", "in words of its own") eq(f.gaps[1].since, 100, "from the journal's last whole write") eq(f.gaps[1].at, 100.9, "to the restart")
        eq(f.counted, 1, "the revisit file was written") eq(f.others, "seen")
        -- And in the file 2.3.x reads, written before the memory: its own words for the span, marked as this version's.
        assert(string.find(disk[path("unsaved")] or "", '"by":"rounds"', 1, true) and string.find(disk[path("unsaved")], '"since":100', 1, true), tostring(disk[path("unsaved")]))
        eq(disk[path("otherslost")], nil)
        -- Looked at again, nothing differs from the baseline: no entry appears, none is made up.
        look(C1, 1, 1, { A = 1, B = 2 }, 100.95)
        eq(facts().changes, 0)
        eq(#Rounds.stale(), 1) eq(Rounds.stale()[1].name, "journal")
    end)
    test("a journal that cannot be written five rounds running (" .. kind .. ") never holds the memory back, and one gap covers it", function()
        failed({ "journal" }, kind, 5)
        eq(memoryHolds("B=6"), true, "the newest baseline is on disk")
        reload(100.9)
        local f = facts()
        T.near(f.at, 100.749, 1e-6, "the newest baseline")
        eq(f.changes, 0) eq(#f.gaps, 1) eq(f.gaps[1].since, 100) eq(f.gaps[1].at, 100.9)
    end)
    test("sightings that cannot be written (" .. kind .. "): in this session they are whole; after a restart a pair over the span is not known, never none seen", function()
        local before = failed({ "others" }, kind)
        eq(before.others, "seen", "this session still has them")
        eq(memoryHolds("B=2"), true)
        reload(100.9)
        local f = facts()
        eq(f.at, 100.5) eq(f.changes, 1) eq(f.counted, 1)
        eq(f.others, "lost", "the sighting is gone, and the pair over its span is not known")
        eq(Others.near(1, 1, nil, 100.5, 100.55), "lost", "from the sightings' last whole write (100)")
        eq(Others.near(1, 1, nil, 99, 99.5), "unseen", "before it, as it was")
        eq(#f.gaps, 0, "the journal is whole")
        eq(Others.gaps[1], 100) eq(Others.gaps[2], 100.9)
    end)
    test("revisit counts that cannot be written (" .. kind .. "): the pairs are not counted, none twice, and no gap is made up", function()
        failed({ "revisit" }, kind)
        eq(memoryHolds("B=2"), true)
        reload(100.9)
        local f = facts()
        eq(f.at, 100.5) eq(f.changes, 1) eq(f.counted, 0, "that pair is not counted") eq(#f.gaps, 0) eq(#Others.gaps, 0)
        look(C1, 1, 1, { A = 1, B = 2 }, 100.95)
        eq(facts().counted, 0, "nor counted later from a baseline it never had")
        eq(Rounds.stale()[1].name, "revisit")
    end)
    test("a file this session cannot write at all holds nothing back (" .. kind .. ")", function()
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        play()
        -- Rows it could not put aside: the journal is not written, but the memory is.
        Store.blocked.journal = true
        hour = 100.7
        rounds[kind]()
        eq(memoryHolds("B=2"), true, "the memory was written")
        eq(Journal.dirty, true, "and the journal is still to write")
        reload(100.9)
        local f = facts()
        eq(f.changes, 0) eq(#f.gaps, 1) eq(f.gaps[1].since, 100)
    end)
    test("a ledger that cannot be written, every file whole (" .. kind .. "): the memory waits, since no cell is rewritten before a ledger says the round is begun", function()
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        play()
        failing["/rounds."] = true
        hour = 100.7
        rounds[kind]()
        eq(memoryHolds("B=2"), false, "a crash in the memory's write would read as a whole memory with the old ledger")
        reload(100.9)
        local f = facts()
        -- The journal and the revisit counts are on disk, the memory is the round before: the same baseline is found again, and entered once.
        eq(f.at, 100) eq(f.changes, 1, "the journal has the entry") eq(f.counted, 1) eq(#f.gaps, 0) eq(f.others, "seen")
        look(C1, 1, 1, { A = 1, B = 2 }, 100.95)
        eq(facts().changes, 1, "nothing entered twice")
        eq(facts().counted, 1)
    end)
    test("a ledger that cannot be written and a file that is not whole (" .. kind .. "): the memory waits, then goes when the file is whole", function()
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        play()
        failing["/rounds."], failing["/journal."] = true, true
        hour = 100.7
        rounds[kind]()
        eq(memoryHolds("B=2"), false, "the memory would outrun a journal with no record of it")
        reload(100.9)
        local f = facts()
        eq(f.at, 100) eq(f.changes, 0) eq(#f.gaps, 0, "nothing newer than the journal is on disk")
        look(C1, 1, 1, { A = 1, B = 2 }, 100.95)
        eq(facts().changes, 1, "found again, entered once")
        failing = {}
        hour = 101
        rounds[kind]()
        eq(memoryHolds("B=2"), true, "the next round writes it")
    end)
    test("a ledger whose rows could not be put aside (" .. kind .. "): the memory is written, and the next load reads it as lost, so the journal that was not whole is a gap", function()
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        -- A ledger with a line that cannot be read, and nowhere to put it aside.
        disk[path("rounds")], disk[path("rounds.new")] = "not json\n#end", nil
        failing["/rounds.damaged"] = true
        reload(100)
        eq(Store.blocked.rounds, true, "it cannot be written either")
        play()
        failing["/journal."] = true
        hour = 100.7
        rounds[kind]()
        eq(memoryHolds("B=2"), true, "the memory is not held back all session by a ledger that cannot be written")
        failing = {}
        reload(100.9)
        local f = facts()
        eq(f.at, 100.5) eq(f.changes, 0)
        local span = nil
        for _, e in ipairs(f.gaps) do if e.cause == "unsaved" then span = e end end
        assert(span and span.since <= 100.5 and span.at >= 100.9, "the journal is older than the memory from what its own rows prove (none: hour 0)")
    end)
    test("a ledger this session cannot mark in world.txt is written all the same (" .. kind .. ")", function()
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        dropField(disk)
        reload(100)
        play()
        failing["/world."] = true
        hour = 100.7
        rounds[kind]()
        eq(memoryHolds("B=2"), true)
        assert(disk[path("rounds")] and string.find(disk[path("rounds")], '"memory":', 1, true), "the ledger is there")
    end)
    test("a blocked ledger with every file whole (" .. kind .. "): the old ledger can only say too much, so the memory goes", function()
        disk, failing = copy(S0), {}
        reload(100)
        play()
        Store.blocked.rounds = true
        hour = 100.7
        rounds[kind]()
        eq(memoryHolds("B=2"), true)
        reload(100.9)
        eq(facts().at, 100.5) eq(facts().changes, 1) eq(#facts().gaps, 0)
    end)
end

test("a gap ends at the later of the load and the hour the memory was written up to, when the clock went back", function()
    failed({ "journal", "others" }, "periodic")
    -- Read again at hour 100.3, earlier than the round that wrote the memory (taken at 100.71): its entries are in the span.
    reload(100.3)
    local f = facts()
    eq(#f.gaps, 1) eq(f.gaps[1].since, 100) eq(f.gaps[1].at, 100.71)
    eq(Others.gaps[1], 100) eq(Others.gaps[2], 100.71)
    eq(Others.near(1, 1, nil, 100.5, 100.55), "lost")
end)

test("a read-only store writes nothing, and the ledger is not what stops it", function()
    for _, kind in ipairs({ "periodic", "full" }) do
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        play()
        Store.readOnly = true
        hour = 100.7
        rounds[kind]()
        for p, text in pairs(S0) do eq(disk[p], text, kind .. ": " .. p) end
        for p in pairs(disk) do eq(S0[p] ~= nil, true, kind .. ": " .. p .. " was added") end
    end
end)

-- The stamps ------------------------------------------------------------------------------------------------------

test("a gap found at a restart is written with the next save and is there once, with nothing stale left", function()
    failed({ "journal" }, "periodic")
    reload(100.9)
    eq(#Rounds.stale(), 1)
    -- Read again before anything was written: still one gap (the same span, the same start).
    reload(101)
    eq(#facts().gaps, 1) eq(facts().gaps[1].since, 100) eq(facts().gaps[1].at, 101)
    hour = 101.1
    full()
    reload(101.5)
    local f = facts()
    eq(#f.gaps, 1, "written, and read back once") eq(f.gaps[1].since, 100) eq(f.gaps[1].at, 101)
    eq(#Rounds.stale(), 0, "the journal is stamped whole again")
    assert(Rounds.files.journal.r >= Rounds.memory)
end)

-- A world of 2.3.x: no ledger, and none ever seen (world.txt does not say so).
local function legacyDisk()
    local d = copy(S0)
    d[path("rounds")], d[path("rounds.new")] = nil, nil
    for _, name in ipairs({ "world", "world.new" }) do
        if d[path(name)] then d[path(name)] = (string.gsub(d[path(name)], ',"rounds":%d+', "")) end
    end
    return d
end

-- The world after a whole round at 100.7: the journal holds the change (at 100.5), the sightings 100.6.
local function wholeWorld()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    play()
    hour = 100.7
    full()
    return copy(disk)
end
for _, how in ipairs({ "unreadable", "deleted" }) do
    test("a ledger that is " .. how .. " after it existed is not taken as every file whole: each file is older than the memory from the newest hour its own rows prove", function()
        disk = wholeWorld()
        if how == "unreadable" then disk[path("rounds")], disk[path("rounds.new")] = "not json\n#end", "also not\n#end"
        else disk[path("rounds")], disk[path("rounds.new")] = nil, nil end
        reload(100.9)
        local f = facts()
        eq(#f.gaps, 1) eq(f.gaps[1].since, 100.5, "the journal's newest entry") eq(f.gaps[1].cause, "unsaved") eq(f.gaps[1].at, 100.9)
        eq(Others.gaps[1], 100.6, "the sightings' newest") eq(Others.gaps[2], 100.9)
        eq(Others.near(1, 1, nil, 100.65, 100.8), "lost")
        eq(#Rounds.stale(), 3, "every file")
        if how == "unreadable" then
            local aside = false
            for p in pairs(disk) do if string.find(p, "rounds.damaged", 1, true) then aside = true end end
            eq(aside, true, "the unreadable lines are kept")
        end
        -- The next save makes a ledger, and the files are whole again.
        hour = 101
        full()
        reload(101.5)
        eq(#Rounds.stale(), 0) eq(#facts().gaps, 1, "and the gap is written, once")
    end)
end

test("a world of 2.3.x has no ledger, and that is not a lost one: its files are taken as whole up to the load, and a stale sightings file is a gap from then on", function()
    disk = legacyDisk()
    reload(100)
    eq(Rounds.memory, 0) eq(#Rounds.stale(), 0) eq(#facts().gaps, 0) eq(#Others.gaps, 0)
    play()
    failing["/others."] = true
    hour = 100.7
    periodic()
    failing = {}
    reload(100.9)
    eq(facts().at, 100.5) eq(facts().changes, 1)
    eq(Others.gaps[1], 100, "from the hour the world was read") eq(Others.gaps[2], 100.9)
    eq(Others.near(1, 1, nil, 100.5, 100.8), "lost", "a pair over it is not known, never none seen")
end)

test("rounds are numbered past every one on disk, and the stamp of a file is the hour its rows were taken", function()
    disk = copy(S0)
    reload(100)
    local round1 = Rounds.memory
    play()
    hour = 100.7
    periodic()
    reload(100.9)
    eq(Rounds.memory, round1 + 1) eq(Rounds.files.journal.r, round1 + 1) eq(Rounds.files.journal.at, 100.7)
    eq(Rounds.files.others.r, round1 + 1) eq(Rounds.files.revisit.r, round1 + 1)
    -- Nothing to write: nothing recorded.
    local text = disk[path("rounds")]
    hour = 100.95
    periodic()
    eq(disk[path("rounds")], text, "the ledger is not rewritten when nothing changed")
end)

test("a world with no ledger takes its files as whole up to the load; a file its first round cannot write is a gap from then on", function()
    disk = legacyDisk()
    reload(100)
    play()
    failing["/journal."] = true
    hour = 100.7
    periodic()
    failing = {}
    reload(100.9)
    local f = facts()
    eq(f.at, 100.5, "the memory was written") eq(f.changes, 0)
    eq(#f.gaps, 1) eq(f.gaps[1].since, 100, "from the hour the world was read") eq(f.gaps[1].at, 100.9)
end)

-- 2.3.x's marker files ---------------------------------------------------------------------------------------------

test("a world saved by 2.3.x with unsaved.txt and otherslost.txt keeps those spans on its first load, and 2.3.x finds them as they were", function()
    disk = legacyDisk()
    local unsaved = Json.encode({ t = "gap", since = 80, at = 90 }) .. "\n#end"
    local lost = Json.encode({ t = "gaps", s = { 50, 60, 70, 75 } }) .. "\n#end"
    disk[path("unsaved")], disk[path("otherslost")] = unsaved, lost
    reload(100)
    eq(Rounds.memory, 0) eq(#Rounds.stale(), 0, "no ledger: nothing stale")
    local f = facts()
    eq(#f.gaps, 1) eq(f.gaps[1].since, 80) eq(f.gaps[1].at, 90) eq(f.gaps[1].why, "unsaved") eq(f.gaps[1].transient, true, "shown, not an entry of the journal")
    eq(Others.near(1, 1, nil, 55, 58), "lost") eq(Others.near(1, 1, nil, 72, 73), "lost") eq(Others.near(1, 1, nil, 61, 69), "unseen", "between the two spans")
    eq(Journal.dirty, false, "nothing new to write in the journal") eq(Others.dirty, true, "the sightings' spans are written with the next save")
    hour = 100.5
    full()
    eq(disk[path("unsaved")], unsaved) eq(disk[path("otherslost")], lost, "2.3.x's own files are not touched")
    assert(not string.find(disk[path("journal")] or "", '"since":80', 1, true), "and the journal, which 2.3.0 reads, holds no kind it does not know")
    assert(string.find(disk[path("others")], '"t":"gaps"', 1, true) and string.find(disk[path("others")], "50", 1, true), disk[path("others")])
    -- Read again (the markers are still there): the same spans, once each.
    reload(101)
    f = facts()
    eq(#f.gaps, 1, "not added twice") eq(#Others.gaps, 4)
    -- Past the journal's retention (28 days, 672 hours) a span of the journal is let go at load, as 2.3.x did.
    disk = legacyDisk()
    disk[path("unsaved")] = Json.encode({ t = "gap", since = 1, at = 2 }) .. "\n#end"
    reload(1000)
    local kept = 0
    for _, e in ipairs(facts().gaps) do if e.why == "unsaved" then kept = kept + 1 end end
    eq(kept, 0, "let go at load")
end)

test("2.3.x's gaps never push a real entry out of the journal nor mark it changed, session after session", function()
    disk = legacyDisk()
    disk[path("unsaved")] = Json.encode({ t = "gap", since = 600, at = 610 }) .. "\n" .. Json.encode({ t = "gap", since = 620, at = 630 }) .. "\n#end"
    reload(100)
    for session = 1, 3 do
        Journal.reset()
        for i = 1, Journal.MOST do Journal.entries[i] = { kind = "change", at = 80 + i / 10, since = 70, key = "k" .. i, added = { a = 1 } } end
        Journal.dirty = false
        local k = nil
        for _, entry in ipairs(Game.KEPT) do if entry.name == "unsaved" then k = entry end end
        k.module.load({ { t = "gap", since = 600, at = 610 }, { t = "gap", since = 620, at = 630 } })
        local real, gaps = 0, 0
        for _, e in ipairs(Journal.entries) do
            if e.kind == "gap" then gaps = gaps + 1 else real = real + 1 end
        end
        eq(real, Journal.MOST, "session " .. session .. ": every real entry kept") eq(gaps, 2) eq(Journal.dirty, false) eq(#Journal.rows(), Journal.MOST)
    end
end)

-- A look at a container that finds what it held and enters or counts nothing (the revisit is not evidence, say): the
-- baseline moves, and no derived entry holds its cell back.
local function moved(key, x, y, items, at)
    local n = 0
    for _, c in pairs(items) do n = n + c end
    Memory.observe({ key = key, x = x, y = y, z = 0, type = "crate", items = items, count = n, at = at }, true)
end

test("a round that moves a baseline after taking the rows, with nothing to enter, does not write it over sightings that were not written", function()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    -- Only a sighting is waiting; the memory has nothing to write when the round takes its rows.
    Others.saw(1, 1, nil, 100.6)
    failing["/others."] = true
    hour = 100.7
    -- While the files are written, the second container is looked at again with what it held: its baseline moves, nothing is entered.
    during = function() moved(C2, 900, 900, { A = 1 }, 100.66) end
    periodic()
    during, failing = nil, {}
    eq(facts().changes2, 0)
    reload(100.9)
    eq(facts().at2, 100, "the new baseline waits for the next round")
    -- The next round: the memory is written with its ledger, and the sightings are older than it.
    disk, failing = copy(S0), {}
    reload(100)
    Others.saw(1, 1, nil, 100.6)
    failing["/others."] = true
    hour = 100.7
    during = function() moved(C2, 900, 900, { A = 1 }, 100.66) end
    periodic()
    during = nil
    hour = 100.8
    periodic()
    failing = {}
    reload(100.9)
    eq(facts().at2, 100.66)
    eq(Others.near(900, 900, nil, 100.66, 100.95), "lost", "a pair from that baseline is not known, never none seen")
end)

-- Holes found when the first fixes were checked ----------------------------------------------------------------------

test("a lost ledger, read long after: the span a failed round handed to 2.3.x bounds it, and a session's gap does not stand in for the proof", function()
    -- A round at 100.71 in which the journal and the sightings could not be written; the memory holds C1's 100.5 baseline.
    failed({ "journal", "others" }, "periodic")
    dropLedger(disk)
    -- Read more than an hour after the world was last stamped (100.71): the gap of the session is added to the journal at once.
    reload(103)
    local f = facts()
    local span = nil
    for _, e in ipairs(f.gaps) do if e.cause == "unsaved" then span = e end end
    assert(span, "a gap for what could not be saved")
    eq(span.since, 100, "from where the marker the round wrote says (the journal on disk proves nothing)") eq(span.at, 103)
    eq(Others.near(1, 1, nil, 100.5, 100.55), "lost") eq(Others.gaps[1], 100) eq(Others.gaps[2], 103)
end)

test("a lost ledger, read long after a whole round: each file is older than the memory from the newest hour its rows prove, not from the session's gap", function()
    disk = wholeWorld()
    dropLedger(disk)
    reload(103)
    local span = nil
    for _, e in ipairs(facts().gaps) do if e.cause == "unsaved" then span = e end end
    assert(span, "a gap for the lost ledger")
    eq(span.since, 100.5, "the newest entry of the journal as read, 100.5 (not the 103 of the session's own gap)")
    eq(Others.gaps[1], 100.6) eq(Others.gaps[2], 103)
end)

for _, kind in ipairs({ "periodic", "full" }) do
    test("a clock that goes back never shortens a span that is not resolved (" .. kind .. ")", function()
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        play()
        failing["/others."] = true
        hour = 100.7
        rounds[kind]()
        -- The clock went back; the sightings still cannot be written, and the memory is written again.
        hour = 100.4
        look(C1, 1, 1, { A = 1, B = 5 }, 100.35)
        rounds[kind]()
        failing = {}
        reload(100.45)
        eq(Others.gaps[1], 100) eq(Others.gaps[2], 100.7, "to the hour the memory was first written up to")
        eq(Others.near(1, 1, nil, 100.55, 100.65), "lost", "a sighting at 100.6 is not 'none seen'")
        local marker = disk[path("otherslost")]
        assert(marker and string.find(marker, "100.7", 1, true), "nor for 2.3.x: " .. tostring(marker))
    end)
end

test("a cell that was already waiting writes the baselines of the round's rows, not one moved after them", function()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    play()
    hour = 100.7
    -- While the files are written the first container, whose cell is waiting already, is looked at again: nothing to enter.
    during = function() moved(C1, 1, 1, { A = 1, B = 2 }, 100.8) end
    periodic()
    during = nil
    reload(100.9)
    eq(facts().at, 100.5, "the baseline of the round's rows")
    -- The next round writes it.
    reload(100.9)
    moved(C1, 1, 1, { A = 1, B = 2 }, 100.8)
    hour = 101
    periodic()
    reload(101.1)
    eq(facts().at, 100.8)
end)

test("a world an older version ran in since the ledger was written: the span ends where the memory did, not now", function()
    failed({ "journal", "others" }, "periodic")
    dropField(disk)
    reload(150)
    local f = facts()
    local span = nil
    for _, e in ipairs(f.gaps) do if e.cause == "unsaved" then span = e end end
    assert(span, "the span is said")
    eq(span.since, 100) eq(span.at, 100.71, "what 2.3.x was handed, not the 49 hours it ran")
    eq(Others.gaps[1], 100) eq(Others.gaps[2], 100.71)
    eq(Others.near(1, 1, nil, 120, 130), "unseen", "what it saw is in the files it wrote")
    -- Written, and the files are stamped whole again.
    hour = 150.1
    full()
    reload(150.5)
    eq(#Rounds.stale(), 0)
end)

for _, kind in ipairs({ "periodic", "full" }) do
    test("the world says it has a ledger before the first one is written, at every crash point of a world's first round (" .. kind .. ")", function()
        local base = legacyDisk()
        local function run(n, half)
            disk, failing, crashAt, crashed, during = copy(base), {}, nil, false, nil
            reload(100)
            play()
            hour = 100.7
            events, crashed, crashAt = 0, false, n and { n = n, half = half } or nil
            rounds[kind]()
            local count = events
            crashAt, crashed = nil, false
            return count
        end
        local total = run(nil)
        for n = 1, total do
            for _, half in ipairs({ false, true }) do
                run(n, half)
                local ledger = disk[path("rounds")] or disk[path("rounds.new")]
                if ledger then
                    local says = string.find(disk[path("world")] or "", '"rounds":', 1, true) or string.find(disk[path("world.new")] or "", '"rounds":', 1, true)
                    assert(says, kind .. ", write " .. n .. ": a ledger on disk and a world that does not say so")
                end
            end
        end
    end)
end

for _, kind in ipairs({ "periodic", "full" }) do
    for _, which in ipairs({ "unsaved", "otherslost" }) do
        test("a marker for 2.3.x that cannot be written (" .. which .. ", " .. kind .. ") does not hold the memory back for good; the ledger holds the span", function()
            disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
            reload(100)
            play()
            failing["/journal."], failing["/others."] = true, true
            if which == "unsaved" then failing["/unsaved."] = true else Store.blocked.otherslost = true end
            hour = 100.7
            for i = 1, 3 do
                rounds[kind]()
                hour = hour + 0.01
            end
            eq(memoryHolds("B=2"), true, "written, round after round")
            failing = {}
            reload(100.9)
            local f = facts()
            eq(f.at, 100.5)
            eq(f.gaps[#f.gaps].cause, "unsaved") eq(f.others, "lost")
        end)
    end
end

test("in single player the sightings are left out: a lost ledger writes no sightings file, and the span of the journal starts where the marker says, never at 0", function()
    local wasClient = isClient
    isClient = function() return false end
    local ok, why = pcall(function()
        local single = emptyWorld()
        disk = copy(single)
        reload(100)
        look(C1, 1, 1, { A = 1, B = 2 }, 100.5)
        failing["/journal."] = true
        hour = 100.7
        full()
        failing = {}
        dropLedger(disk)
        reload(103)
        local span = nil
        for _, e in ipairs(facts().gaps) do if e.cause == "unsaved" then span = e end end
        assert(span, "a gap for what could not be saved")
        eq(span.since, 100, "bounded by the marker, not hour 0")
        eq(#Others.gaps, 0) eq(Others.dirty, false, "nothing of other players to write")
        hour = 103.2
        full()
        eq(disk[path("others")], nil, "no sightings file in single player")
        eq(disk[path("otherslost")], nil)
    end)
    isClient = wasClient
    if not ok then error(why, 0) end
end)

test("a gap from a file that was older than the memory is not merged with a gap of a session that starts at the same hour", function()
    Journal.reset()
    Journal.gap({ why = "unrecorded", cause = "unsaved", since = 5, at = 6 }, 6, nil)
    Journal.gap({ why = "unrecorded", since = 5, at = 9 }, 9, nil)
    eq(#Journal.entries, 2) eq(Journal.entries[1].cause, "unsaved") eq(Journal.entries[1].at, 6) eq(Journal.entries[2].cause, nil) eq(Journal.entries[2].at, 9)
    -- The same cause is still one gap that goes on.
    Journal.gap({ why = "unrecorded", cause = "unsaved", since = 5, at = 12 }, 12, nil)
    eq(#Journal.entries, 2) eq(Journal.entries[1].at, 12)
    Journal.reset()
end)

for _, kind in ipairs({ "periodic", "full" }) do
    test("a clock found earlier than a file's stamp: the file is whole only up to the load, so what is observed on the earlier timeline is a gap if it fails (" .. kind .. ")", function()
        -- Sightings: the world was saved whole at 100 and is read at 99; the baseline moves to 99.1 and 99.3 with a player seen
        -- at 99.2 between, the sightings cannot be written, the round is at 99.4, read again at 99.5.
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(99)
        moved(C1, 1, 1, { A = 1 }, 99.1)
        Others.saw(1, 1, nil, 99.2)
        moved(C1, 1, 1, { A = 1 }, 99.3)
        failing["/others."] = true
        hour = 99.4
        rounds[kind]()
        failing = {}
        reload(99.5)
        eq(facts().at, 99.3)
        eq(Others.near(1, 1, nil, 99.1, 99.3), "lost", "the player seen at 99.2 is not 'none seen'")
        eq(Others.gaps[1], 99, "from the hour it was read, the file being whole only to there")
        local marker = disk[path("otherslost")]
        assert(marker and string.find(marker, '"s":[99,', 1, true), "and so for 2.3.x: " .. tostring(marker))
        -- The journal: a change found between 99.1 and 99.3, the journal cannot be written.
        disk, failing = copy(S0), {}
        reload(99)
        moved(C1, 1, 1, { A = 1, B = 2 }, 99.1)
        look(C1, 1, 1, { A = 1, B = 3 }, 99.3)
        failing["/journal."] = true
        hour = 99.4
        rounds[kind]()
        failing = {}
        reload(99.5)
        local span = nil
        for _, e in ipairs(facts().gaps) do if e.cause == "unsaved" then span = e end end
        assert(span, "a gap for the change that was not saved")
        eq(span.since, 99, "from the hour it was read") eq(facts().changes, 0)
    end)
end

test("a ledger deleted in a world whose world.txt no longer says it had one is still a lost ledger when a marker of this version is there", function()
    failed({ "journal", "others" }, "periodic")
    dropLedger(disk)
    dropField(disk)
    reload(103)
    local span = nil
    for _, e in ipairs(facts().gaps) do if e.cause == "unsaved" then span = e end end
    assert(span, "a gap: the marker says a ledger handed 2.3.x a span")
    eq(span.since, 100) eq(span.at, 103) eq(Others.gaps[1], 100) eq(Others.gaps[2], 103)
end)

-- The memory cut into lines by a save job, with the files stood in for: the lines each was given, and the units of work of
-- each step.
local function cutting(frozen)
    local given, saved = {}, Store.saveJob
    Store.saveJob = function(name, lines) return function() given[name] = lines return true end, { ok = true, stop = function() end } end
    local job, result = Memory.saveJob(frozen)
    return job, result, given, function() Store.saveJob = saved end
end

test("the memory is cut in steps, a step does no more than its budget, and the parts are written one at a time", function()
    Memory.reset()
    local per, cellsN = 400, 4
    for c = 0, cellsN - 1 do
        for n = 1, per do
            Memory.observe({ key = c * 300 + n .. ",5,0:crate:0", x = c * 300 + (n % 290) + 1, y = 5, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
        end
    end
    Memory.FREEZE_STEP = 500
    local job, result, given, restore = cutting()
    local calls, worst, last = 0, 0, 0
    repeat
        local done = job()
        calls = calls + 1
        worst, last = math.max(worst, result.work - last), result.work
    until done
    restore()
    -- A container with no items costs 3; a part ends with one unit for the rows and one for what was changed; the cells' names
    -- cost 2 a row: four cells of 400 rows (1,202 each), the names (4 x 2 + 2) and the two empty files (2 each): 4,822.
    eq(result.work, 4822) assert(worst <= 500, "a step did " .. worst) assert(calls >= 10, "at 500 a step: " .. calls)
    local n = 0
    for name, lines in pairs(given) do
        if string.sub(name, 1, 5) == "seen-" then n = n + #lines end
    end
    eq(n, per * cellsN) eq(#given["cells"], cellsN)
    -- At once, the same (the full save): written, and nothing left marked.
    Memory.reset()
    for c = 0, cellsN - 1 do
        Memory.observe({ key = c * 300 + 1 .. ",5,0:crate:0", x = c * 300 + 1, y = 5, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
    end
    Store.saveJob = function(name, lines) return function() return true end, { ok = true, stop = function() end } end
    local m = Memory.save()
    restore()
    eq(m, cellsN) eq(Memory.dirty, false)
    Memory.FREEZE_STEP = 60
    Memory.reset()
end)

test("one dense cell is cut a few rows a step, and one that gains a container meanwhile is walked again, as it was", function()
    Memory.reset()
    Memory.FREEZE_STEP = 500
    for n = 1, 1200 do
        Memory.observe({ key = n .. ",5,0:crate:0", x = (n % 290) + 1, y = 5, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
    end
    local job, result, given, restore = cutting()
    local calls = 0
    repeat calls = calls + 1 until job()
    -- 1,200 rows of 3 and two ends, the cells' name (2 and two ends), the two empty files: 3,610 units at 500: eight calls
    -- and some (before: the cell in one).
    eq(result.work, 3610) assert(calls >= 8, "calls: " .. calls) eq(#given["seen-0_0"], 1200)
    restore()
    -- A container is first seen in the cell after the first step: the walk cannot go on over a table that grew, so it begins
    -- again, without doing the rows it did twice, and the new container is not in the cell as it was.
    Memory.reset()
    for n = 1, 1200 do
        Memory.observe({ key = n .. ",5,0:crate:0", x = (n % 290) + 1, y = 5, z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
    end
    job, result, given, restore = cutting()
    calls = 0
    local added = false
    while true do
        if job() then break end
        calls = calls + 1
        if not added then
            added = true
            Memory.observe({ key = "new,5,0:crate:0", x = 3, y = 5, z = 0, type = "crate", items = {}, count = 0, at = 2 }, true)
        end
    end
    restore()
    local seen, n = {}, 0
    for _, text in ipairs(given["seen-0_0"]) do
        assert(not seen[text], "a row twice")
        seen[text] = true
        n = n + 1
        assert(not string.find(text, '"key":"new,5', 1, true), "the container first seen since")
    end
    eq(n, 1200)
    Memory.FREEZE_STEP = 60
    Memory.reset()
end)

test("the rows are taken when the round is asked for, and a container looked at while the memory is being frozen waits whole for the next round, with its entries", function()
    for _, journalFails in ipairs({ false, true }) do
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        -- Cells waiting, so that the freeze takes more than a step.
        moved(C2, 900, 900, { A = 1 }, 100.1)
        moved("600,600,0:crate:0", 600, 600, { A = 1 }, 100.1)
        Memory.FREEZE_STEP = 1
        if journalFails then
            look(C2, 900, 900, { A = 1, B = 1 }, 100.15) -- an entry in the journal this round writes
            failing["/journal."] = true
        end
        hour = 100.7
        Game.saveSoon()
        eq(Journal.dirty, false, "the rows were taken at the call")
        Work.tick(0, 0)
        -- The freeze is not over: the first container is looked at twice, with a change each time.
        look(C1, 1, 1, { A = 1, B = 1 }, 100.2)
        look(C1, 1, 1, { A = 1, B = 1, C = 1 }, 100.3)
        Memory.FREEZE_STEP = 500
        settle()
        failing = {}
        reload(100.6)
        local f = facts()
        eq(f.at, 100, "its baseline is the one the rows hold: its cell waited whole") eq(f.changes, 0, "and so are its entries")
        look(C1, 1, 1, { A = 1, B = 1, C = 1 }, 100.65)
        local entries, gained = 0, 0
        for _, e in ipairs(Journal.entries) do
            if e.kind == "change" and e.key == C1 then entries, gained = entries + 1, gained + e.gained end
        end
        eq(entries, 1, "one entry") eq(gained, 2, "B and C, once each")
    end
end)

test("a blocked ledger with the journal and the sightings failing: the span is still handed to 2.3.x before the memory goes", function()
    for _, kind in ipairs({ "periodic", "full" }) do
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        disk[path("rounds")], disk[path("rounds.new")] = "not json\n#end", nil
        failing["/rounds.damaged"] = true
        reload(100)
        eq(Store.blocked.rounds, true)
        play()
        failing["/journal."], failing["/others."] = true, true
        hour = 100.7
        rounds[kind]()
        eq(memoryHolds("B=2"), true, kind .. ": the memory goes")
        local unsaved, lost = disk[path("unsaved")], disk[path("otherslost")]
        assert(unsaved and string.find(unsaved, '"by":"rounds"', 1, true), kind .. ": the journal's span for 2.3.x: " .. tostring(unsaved))
        assert(lost and string.find(lost, '"by":"rounds"', 1, true), kind .. ": the sightings' span for 2.3.x: " .. tostring(lost))
    end
end)

test("a container looked at again while the memory is frozen, with a player seen meanwhile, is never on disk newer than the rows hold, at every write", function()
    local function run(n, half)
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        Others.saw(1, 1, nil, 100.5)
        moved(C1, 1, 1, { A = 1 }, 100) -- its cell is waiting
        hour = 100.7
        Game.saveSoon()
        -- The rows were taken. Before the freeze copies anything: another player is seen near it, and it is looked at again
        -- with what it held, which moves its baseline and enters nothing.
        Others.saw(1, 1, nil, 100.75)
        moved(C1, 1, 1, { A = 1 }, 100.8)
        events, crashed, crashAt = 0, false, n and { n = n, half = half } or nil
        settle()
        local count = events
        crashAt, crashed = nil, false
        reload(100.9)
        return count, facts()
    end
    local total, whole = run(nil)
    eq(whole.at, 100, "the baseline of the moment the rows were taken, not 100.8")
    for n = 1, total do
        for _, half in ipairs({ false, true }) do
            local _, f = run(n, half)
            eq(f.at, 100, "write " .. n .. (half and " cut in two" or " not made") .. ": a baseline newer than the sightings the round wrote")
        end
    end
end)

test("a container held with a count saved from a baseline newer than the one on disk is written as of the rows' moment, so nothing is counted twice", function()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    moved(C1, 1, 1, { A = 1 }, 100.1) -- looked at again, nothing differs: its baseline moves
    look(C1, 1, 1, { A = 1, B = 1 }, 100.5) -- an entry and a count, from 100.1
    hour = 100.7
    Game.saveSoon()
    -- The rows hold them. Before the memory is copied it is visited again and finds more.
    look(C1, 1, 1, { A = 1, B = 1, C = 1 }, 100.8)
    settle()
    reload(130)
    local f = facts()
    eq(f.at, 100.5, "the baseline the saved entry was made into, not the 100 that was on disk before")
    eq(f.changes, 1, "the entry from 100.1")
    look(C1, 1, 1, { A = 1, B = 1, C = 1 }, 130)
    local second = nil
    for _, e in ipairs(Journal.entries) do
        if e.kind == "change" and e.key == C1 and e.since == 100.5 then second = e end
    end
    assert(second, "a change from the baseline on disk")
    eq(second.added.C, 1) eq(second.added.B, nil, "B was entered once, with the first")
    local entries = 0
    for _, e in ipairs(Journal.entries) do if e.kind == "change" and e.key == C1 then entries = entries + 1 end end
    eq(entries, 2)
end)

-- State that sits beside the records is in the cut too ---------------------------------------------------------------

test("the buildings' counts are in the cut: a container let go while the round is frozen leaves its building as it was at the cut", function()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    Memory.markBuilding("b1", "known", 2)
    Memory.observe({ key = "5,5,0:crate:0", x = 5, y = 5, z = 0, type = "crate", building = "b1", items = {}, count = 0, at = 100.05 }, true)
    Memory.observe({ key = "7,5,0:crate:0", x = 7, y = 5, z = 0, type = "crate", building = "b1", items = {}, count = 0, at = 100.05 }, true)
    hour = 100.7
    Game.saveSoon()
    -- Before the copy gets to it, the tidy lets one go: the building counts it as looked into, and its record is out of the cell.
    Memory.forget(Memory.cells["0_0"]["7,5,0:crate:0"], true)
    settle()
    reload(100.9)
    local state = Memory.buildings["b1"]
    assert(Memory.cells["0_0"]["7,5,0:crate:0"] and Memory.cells["0_0"]["5,5,0:crate:0"], "both containers, as at the cut")
    eq(state.forgotten, nil, "none let go, as at the cut") eq(Memory.looked(state), 2, "two looked into: one of two known is not 'searched', nor three of two")
end)

test("the vehicles are in the cut: a part of one seen while the round is frozen is not in what it writes", function()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    local v = Memory.rememberVehicle({ key = "v1", script = "Base.Van", name = "Van", x = 5, y = 5, fuel = 1, capacity = 2, at = 100 })
    Memory.observeCargo(v, "trunk", { key = "vv1:trunk", x = 5, y = 5, z = 0, type = "trunk", vehicle = "v1", items = { A = 1 }, count = 1, at = 100 })
    hour = 100.7
    Game.saveSoon()
    Memory.observeCargo(v, "seat", { key = "vv1:seat", x = 5, y = 5, z = 0, type = "seat", vehicle = "v1", items = { B = 1 }, count = 1, at = 100.8 })
    Memory.renameVehicle(v, "My van")
    settle()
    eq(Memory.dirty, true, "what was seen after the cut waits for the next round")
    reload(100.9)
    local cargo = Memory.vehicles["v1"].cargo
    assert(cargo and cargo.trunk, "the trunk, as at the cut") eq(cargo.seat, nil, "not the seat seen at 100.8") eq(Memory.vehicles["v1"].name, "Van")
    -- The next round writes them.
    Memory.rememberVehicle({ key = "v1", script = "Base.Van", name = "Van", x = 5, y = 5, fuel = 1, capacity = 2, at = 101 })
    Memory.observeCargo(Memory.vehicles["v1"], "seat", { key = "vv1:seat", x = 5, y = 5, z = 0, type = "seat", vehicle = "v1", items = { B = 1 }, count = 1, at = 100.8 })
    hour = 101
    periodic()
    reload(101.1)
    assert(Memory.vehicles["v1"].cargo.seat, "the seat, written by the next round")
end)

test("a vehicle renamed after the cut is not in it", function()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    local v = Memory.rememberVehicle({ key = "v2", script = "Base.Van", name = "Van", x = 5, y = 5, fuel = 1, capacity = 2, at = 100 })
    hour = 100.7
    Game.saveSoon()
    Memory.renameVehicle(v, "My van")
    settle()
    eq(Memory.dirty, true)
    reload(100.9)
    eq(Memory.vehicles["v2"].name, "Van")
end)

test("a record changed in place after the cut (a flag, gone) is not in the cut, and its cell stays marked", function()
    for _, how in ipairs({ "flag", "gone" }) do
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        moved(C1, 1, 1, { A = 1 }, 100) -- its cell is waiting
        hour = 100.7
        Game.saveSoon()
        local record = Memory.cells["0_0"][C1]
        if how == "flag" then Memory.setFlag(record, "mine", true) else Memory.setGone(record) end
        settle()
        local text = disk[path("seen-0_0")]
        eq(string.find(text, how == "flag" and '"mine"' or '"gone"', 1, true), nil, how .. ": the cut is as it was")
        eq(Memory.dirtyCells["0_0"], true, how .. ": and the cell waits for the next round, as it changed after the cut")
        hour = 101
        periodic()
        assert(string.find(disk[path("seen-0_0")], how == "flag" and '"mine"' or '"gone"', 1, true), how .. ": the next round writes it")
        eq(Memory.dirtyCells["0_0"], nil)
    end
end)

test("the memory read again in the middle of a round ends the round: nothing of it is written over what was read", function()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    moved(C1, 1, 1, { A = 1 }, 100)
    moved(C2, 900, 900, { A = 1 }, 100.05) -- two cells waiting, the second not reached by the freeze yet
    Memory.FREEZE_STEP = 1
    hour = 100.7
    Game.saveSoon()
    Work.tick(0, 0)
    -- The memory is read again (what Game.load does), and a change is found after it: an entry in the journal that this round did not take.
    Memory.load()
    look(C2, 900, 900, { A = 1, B = 1 }, 100.3)
    Memory.FREEZE_STEP = 25
    settle()
    eq(Work.busy("derivedSave"), false) eq(Work.busy("save"), false)
    reload(100.9)
    eq(facts().at2, 100, "the baseline of the 100.3 look is not on disk without its entry") eq(facts().changes2, 0)
    -- The next round after that is an ordinary one.
    look(C2, 900, 900, { A = 1, B = 1 }, 101)
    hour = 101.1
    periodic()
    reload(101.2)
    eq(facts().at2, 101) eq(facts().changes2, 1)
end)

test("what a cut keeps of the rows changed before the cut got to them is walked a few at a time as well", function()
    Memory.reset()
    Memory.FREEZE_STEP = 25
    for n = 1, 3000 do
        Memory.observe({ key = n .. ",5,0:crate:0", x = (n % 290) + 1, y = math.floor(n / 290), z = 0, type = "crate", items = {}, count = 0, at = 1 }, true)
    end
    local job, result, given, restore = cutting()
    -- A tidy that lets go of half of them before the cut begins to be turned into lines.
    for n = 1, 3000, 2 do Memory.forget(Memory.cells["0_0"][n .. ",5,0:crate:0"], true) end
    local worst, last = 0, 0
    while not job() do worst, last = math.max(worst, result.work - last), result.work end
    restore()
    assert(worst <= 25, "a step did " .. worst .. " units")
    eq(#given["seen-0_0"], 3000, "every row of the cut, those let go since too")
    Memory.FREEZE_STEP = 60
    Memory.reset()
end)

test("a change of many rows of a part waiting for its cut copies them, and turns none into text in the call", function()
    Memory.reset()
    for n = 1, 300 do
        Memory.observe({ key = n .. ",5,0:crate:0", x = (n % 290) + 1, y = 5, z = 0, type = "crate", items = { A = n }, count = n, at = 1 }, true)
    end
    local job, result, given, restore = cutting()
    local Json = require "KnoxAtlas/Json"
    local encodes, real = 0, Json.encode
    -- (Counting the rows of containers: the log writes lines of its own.)
    Json.encode = function(v, ...)
        if type(v) == "table" and v.type == "crate" then encodes = encodes + 1 end
        return real(v, ...)
    end
    -- What Watch.survey does to a building whose containers are gone: one setGone each.
    for n = 1, 300 do Memory.setGone(Memory.cells["0_0"][n .. ",5,0:crate:0"]) end
    Json.encode = real
    eq(encodes, 0, "a copy of each row, which is a few fields, not a line")
    while not job() do end
    restore()
    eq(#given["seen-0_0"], 300)
    for _, text in ipairs(given["seen-0_0"]) do assert(not string.find(text, '"gone"', 1, true), "the cut as it was") end
    Memory.reset()
end)

test("the cut is written a part at a time: what is text at once is one part", function()
    Memory.reset()
    for c = 0, 2 do
        for n = 1, 50 do
            Memory.observe({ key = c * 300 + n .. ",5,0:crate:0", x = c * 300 + n, y = 5, z = 0, type = "crate", items = { A = 1 }, count = 1, at = 1 }, true)
        end
    end
    local job, result, given, restore = cutting()
    while not job() do end
    restore()
    eq(result.textPeak, 1, "a part written is let go of before the next is turned into lines")
    eq(result.text, 0)
    Memory.reset()
end)

test("the rest of the memory is clean only when every part of it was written and none changed since the cut, whichever part changed", function()
    for _, what in ipairs({ "building", "cell" }) do
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        Memory.markBuilding("b1", "known", 2)
        hour = 100.7
        -- Between the parts: the buildings are written, the vehicles are next.
        watch = { pattern = "/vehicles.new", fn = function()
            if what == "building" then Memory.markBuilding("b1", "done", true)
            else Memory.observe({ key = "1800,1800,0:crate:0", x = 1800, y = 1800, z = 0, type = "crate", items = {}, count = 0, at = 100.8 }, true) end
        end }
        periodic()
        watch = nil
        eq(Memory.dirty, true, what .. ": it changed after the cut, so it waits for the next round")
        hour = 101
        periodic()
        reload(101.1)
        if what == "building" then
            eq(Memory.buildings["b1"].done, true, "marked done, and written by the next round")
        else
            assert(Memory.cells["6_6"] and Memory.cells["6_6"]["1800,1800,0:crate:0"], "the cell seen since, in the index of the cells the next round wrote")
        end
    end
end)

test("a periodic round keeps fallback support paired with its revisit snapshot", function()
    for _, nextRound in ipairs({ false, true }) do
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        local function observe(n)
            eq(Revisit.observe(KIND .. "|mp|kitchen|1", "fallback" .. n, 100 + n / 10, true), "counted")
            Revisit.weigh(76, 100, true)
        end
        observe(1) observe(2)
        hour = 100.7
        -- The revisit cut has been taken, but keptFiles has not run yet.
        watch = { pattern = "/revisit.new", fn = function() observe(3) end }
        periodic()
        eq(watch.done, true)
        watch = nil
        eq(Revisit.hypothesis().n, 3)
        eq(Revisit.Mechanics.dirty, true, "the third observation waits for the next round")
        if nextRound then periodic() end
        reload(101)
        -- Two observations precede the first cut; exactly one more precedes the second.
        eq(Revisit.hypothesis().n, nextRound and 3 or 2)
        eq(Revisit.scores[KIND .. "|mp"].n, nextRound and 3 or 2)
        eq(#Revisit.Mechanics.entries, 1)
        eq(string.sub(Revisit.Mechanics.entries[1].id, 1, 9) == "unpaired/", false)
    end
end)

test("a save whose revisit write failed leaves the sidecar as it was: the revisit and what was learned from it are lost together", function()
    -- In a round, and in the full save the game asks for.
    for _, how in ipairs({ "round", "full save" }) do
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        eq(Revisit.observe(KIND .. "|mp|kitchen|1", "fallback", 100.5, true), "counted")
        Revisit.weigh(76, 100, true)
        failing = { ["/revisit."] = true }
        if how == "round" then periodic() else Game.save("test") end
        failing = {}
        reload(101)
        -- Neither file holds the revisit: no support to pair or set aside. (The container memory is written whatever happened to
        -- the revisit file, so in the game nothing finds the revisit again: the pair stays consistent, with less evidence.)
        eq(#Revisit.Mechanics.entries, 0, how)
        eq(Revisit.scores[KIND .. "|mp"], nil, how)
    end
end)

-- The hypothesis these worlds weigh into: no loot rules noted ("?"), no rules change (s0), no world change (w0).
local HYPO = "?/s0/w0"

test("a revisit counted in a scope no hypothesis weighs leaves the pairing intact on reload, even when the sidecar was not written", function()
    -- Another mode, and rules that can be read (another generation): neither is weighed.
    for _, other in ipairs({ KIND .. "|sp|kitchen|1", "720/5/0|mp|kitchen|1" }) do
        for _, lost in ipairs({ false, true }) do
            local what = other .. (lost and ", the sidecar's write failed" or "")
            disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
            reload(100)
            eq(Revisit.observe(KIND .. "|mp|kitchen|1", "weighed", 100.5, true), "counted")
            Revisit.weigh(76, 100, true)
            periodic()
            eq(Revisit.observe(other, "unweighed", 100.6, false), "counted")
            -- Written again for the proof an older version compares whole (every scope's count).
            eq(Revisit.Mechanics.dirty, true, what)
            if lost then failing = { ["/mechanics."] = true } end
            periodic()
            failing = {}
            reload(101)
            eq(Revisit.scores[Revisit.scopeOf(other)].n, 1, what .. ": the second revisit.txt was written")
            eq(#Revisit.Mechanics.entries, 1)
            eq(Revisit.Mechanics.entries[1].id, HYPO, what .. ": still paired")
            eq(Revisit.hypothesis().n, 1, what .. ": the support is the active hypothesis")
        end
    end
end)

test("support weighed while the interval could not be read stays paired after an ordinary revisit once it can", function()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    -- The interval unreadable: the revisit's generation is "?", and it is weighed into the fallback hypothesis "?/s0/w0".
    eq(Revisit.observe("?|mp|kitchen|1", "fallback", 100.5, true), "counted")
    Revisit.weigh(76, 100, true)
    periodic()
    -- Then the rules are read (168 hours, 5 items, 0 hours seen): an ordinary revisit, counted in that generation, not weighed.
    eq(Revisit.noteRules({ interval = 168, maxItems = 5, seenHours = 0 }), "first")
    eq(Revisit.observe("168/5/0|mp|kitchen|1", "ordinary", 100.6, false), "counted")
    periodic()
    reload(101)
    eq(Revisit.scores["168/5/0|mp"].n, 1, "the ordinary revisit was saved")
    eq(Revisit.scores["?|mp"].n, 1)
    eq(#Revisit.Mechanics.entries, 1)
    eq(Revisit.Mechanics.entries[1].id, "?/s0/w0", "still paired")
    eq(Revisit.Mechanics.entries[1].h.n, 1)
end)

test("a weighed revisit in a new fallback scope whose sidecar write failed sets the old support aside", function()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    -- The interval unreadable under two readings of the other rules (5 items, then none read): two scopes, one hypothesis
    -- (no rules noted, so "?/s0/w0" both times).
    eq(Revisit.observe("nil/5/0|mp|kitchen|1", "first", 100.5, true, "crate:a", 76), "counted")
    Revisit.weigh(76, 100.5, true)
    periodic()
    eq(Revisit.observe("nil/nil/0|mp|kitchen|1", "second", 100.6, true, "crate:b", 77), "counted")
    Revisit.weigh(77, 100.6, true)
    failing = { ["/mechanics."] = true }
    periodic()
    failing = {}
    reload(101)
    -- revisit.txt holds both, the sidecar the first only: it cannot be the support of the second, which replaying finds
    -- counted already ("again") and will never weigh, so the one-observation support is kept apart, not made current.
    eq(Revisit.scores["nil/nil/0|mp"].n, 1)
    eq(Revisit.observe("nil/nil/0|mp|kitchen|1", "second", 100.6, true, "crate:b", 77), "again")
    eq(#Revisit.Mechanics.entries, 1)
    eq(Revisit.Mechanics.entries[1].id, "unpaired/" .. HYPO)
    eq(Revisit.Mechanics.entries[1].h.n, 1, "kept, not dropped")
    eq(Revisit.hypothesis().n, 0)
end)

test("a weighed scope's count changed without weighing writes the sidecar again, and stays paired", function()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    eq(Revisit.observe(KIND .. "|mp|kitchen|1", "first", 100.5, true), "counted")
    Revisit.weigh(76, 100, true)
    periodic()
    eq(Revisit.observe(KIND .. "|mp|kitchen|1", "second", 100.6, true), "counted")
    eq(Revisit.Mechanics.dirty, true, "the count the proof holds changed")
    periodic()
    reload(101)
    eq(Revisit.scores[KIND .. "|mp"].n, 2)
    eq(Revisit.Mechanics.entries[1].id, HYPO)
    eq(Revisit.hypothesis().n, 1, "weighed once")
end)

test("an interrupted write of a weighed revisit: the sidecar's lost sets the support aside, revisit.txt's keeps both as they were", function()
    for _, lost in ipairs({ "revisit", "mechanics" }) do
        disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
        reload(100)
        eq(Revisit.observe(KIND .. "|mp|kitchen|1", "first", 100.5, true), "counted")
        Revisit.weigh(76, 100, true)
        periodic()
        -- A second weighed revisit, and one of the two files cannot be written.
        eq(Revisit.observe(KIND .. "|mp|kitchen|1", "second", 100.6, true), "counted")
        Revisit.weigh(76, 100.6, true)
        failing = { ["/" .. lost .. "."] = true }
        periodic()
        failing = {}
        reload(101)
        if lost == "mechanics" then
            -- Learned 1 against counts 2: the support is kept apart.
            eq(Revisit.scores[KIND .. "|mp"].n, 2)
            eq(Revisit.Mechanics.entries[1].id, "unpaired/" .. HYPO)
            eq(Revisit.Mechanics.entries[1].h.n, 1, "kept, not dropped")
            eq(Revisit.hypothesis().n, 0)
        else
            -- The sidecar was not written either: both hold the first round, paired; the second revisit and what was learned
            -- from it are lost together.
            eq(Revisit.scores[KIND .. "|mp"].n, 1)
            eq(Revisit.Mechanics.entries[1].id, HYPO)
            eq(Revisit.hypothesis().n, 1)
        end
    end
end)

test("a full save cancelling a round still writes its early mechanics snapshot", function()
    disk, failing, crashAt, crashed, during = copy(S0), {}, nil, false, nil
    reload(100)
    eq(Revisit.observe(KIND .. "|mp|kitchen|1", "fallback", 100.5, true), "counted")
    Revisit.weigh(76, 100, true)
    Game.saveSoon()
    eq(Work.busy("derivedSave"), true)
    eq(Revisit.Mechanics.dirty, false, "captured by the pending round")
    full()
    reload(101)
    eq(Revisit.hypothesis().n, 1, "the cancelled snapshot was made dirty and saved synchronously")
end)

T.finish()
