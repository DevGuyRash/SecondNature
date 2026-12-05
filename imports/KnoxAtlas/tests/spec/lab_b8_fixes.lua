-- Found by game test batch 8 (tools/trace.py rows SYS-03, QRY-08 and DAT-09): steps still over the 2 ms aim with the 1 ms clock (a search for "a" up to 4 ms,
-- 46 of 2,003 steps at 2 ms or more; the look at the ways in 3 to 4 ms; the streets 2 ms at 37 steps; worse in the first minute), and the frame's total.
-- The game's clock has whole milliseconds and its calls cost what they cost, so each test gives the stand-in game a cost model written out here and a
-- clock that is the floor of the time it has spent; every expected value is worked out by hand from the model, never taken from the code under test.
--   A step ends at the first look at the clock after it has moved on a millisecond (Util.slice), the look is made after every unit (every 2nd for a search:
--   Search's meter), and a step does a unit before its first look. So a step takes less than 1 ms from its start until the clock has moved
--   (the start can be anywhere in a millisecond), the units between that and the look, and the unit it was in.
--   lua5.1 tests/run.lua [path to the game's media folder] lab_b8_fixes
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near

local Util = require "KnoxAtlas/Util"
local Work = require "KnoxAtlas/Work"
local Items = require "KnoxAtlas/Items"
local World = require "KnoxAtlas/World"
local Memory = require "KnoxAtlas/Memory"
local Access = require "KnoxAtlas/Access"
local Search = require "KnoxAtlas/Search"
local Query = require "KnoxAtlas/Query"
local Log = T.quietLog()
T.installFonts()
T.loadKeepingEnv("KnoxAtlas/Game")
local Watch = require "KnoxAtlas/Watch"

-- The time the stand-in game has spent, in milliseconds (a fraction of one), and the clock it gives: whole milliseconds.
local spent = 0
getTimestampMs = function() return math.floor(spent) end

-- The longest a step took, by the time spent (not by the clock, which is whole milliseconds), of a step function run to its end.
local function longest(step, limit)
    local most, steps = 0, 0
    repeat
        local from = spent
        local done = step()
        steps = steps + 1
        if spent - from > most then most = spent - from end
        if steps > (limit or 100000) then error("a job that does not end") end
    until done
    return most, steps
end

-- What a frame spends on jobs ------------------------------------------------------------------------------------------------
-- A step of these jobs takes a millisecond. The game's loop does a frame in this order (GameWindow.logic, javap): keys and clicks (the first slices of Work.now), then the tick
-- (Work.tick), then the frame is drawn (panels' prerender: more first slices) and OnPostUIDraw ends it (Work.endFrame). Work.tick(6, 1) says the front budget is 6 ms.
-- Every run of jobs in the frame is counted once; the first slice of Work.now is 3 ms at the most and what is left of the frame, the tick's slice is what is left of its budget,
-- and each call gets a step at least.
test("a frame's jobs together stay within its budget, to a step of each call that has none left, in the order the game does them", function()
    local steps = { a = 0, b = 0, c = 0 }
    local function job(key) return function() steps[key] = steps[key] + 1 spent = spent + 1 return false end end
    Work.tick(6, 1) -- says the budget; the frame ends
    Work.endFrame()
    -- A key and a click ask for two jobs before the tick: 3 ms, and the 3 ms that are left.
    Work.now("a", job("a"))
    eq(steps.a, 3, "the first slice: 3 ms")
    Work.now("b", job("b"))
    eq(steps.b, 3, "what is left of 6 ms")
    -- The tick of that frame has nothing left: a step (of the first job in its list), where it was 6 ms on top of the 6.
    local total = steps.a + steps.b
    Work.tick(6, 1)
    eq(steps.a + steps.b - total, 1, "a step")
    -- The drawing asks for another: none left, a step.
    Work.now("c", job("c"))
    eq(steps.c, 1, "a step, so that it starts at once")
    Work.endFrame()
    -- The next frame has nothing before its tick: all 6 ms (the first job in the list takes its slice); what was asked for after the last tick was that frame's.
    local before = steps.a
    Work.tick(6, 1)
    eq(steps.a - before, 6, "a whole frame's budget")
    -- A key and a click first, then the tick: 3 ms and 3 ms (not 3 and 6).
    Work.endFrame()
    local c = steps.c
    Work.now("c", job("c"))
    eq(steps.c - c, 3, "3 ms of the frame's 6")
    local mark = steps.a + steps.b + steps.c
    Work.tick(6, 1)
    eq(steps.a + steps.b + steps.c - mark, 3, "the tick has the 3 ms left")
    Work.cancel("a") Work.cancel("b") Work.cancel("c")
end)

test("where the end of a frame is never said, the tick begins one", function()
    local ran = 0
    Work.tick(6, 1)
    Work.now("d", function() ran = ran + 1 spent = spent + 1 return false end)
    eq(ran, 3)
    Work.tick(6, 1)
    eq(ran, 9, "the tick has its whole 6 ms: the frame was begun by the tick, as it was before the end of frames was said")
    Work.cancel("d")
end)

test("a job asked for by the callback of a job the tick finishes has what is left of the tick's budget, not 3 ms of its own", function()
    local finish, nested = false, 0
    Work.tick(3, 1)
    Work.endFrame()
    Work.now("t", function() spent = spent + 1 return finish end, function()
        Work.now("n", function() nested = nested + 1 spent = spent + 1 return false end)
    end)
    -- The first slice of "t" was the 3 ms of its frame (it was not finished).
    Work.endFrame()
    -- A frame of 3 ms: "t" finishes in its first step (1 ms), its callback asks for "n", which gets the 2 ms left: 3 ms in all, where it was 1 + 3 = 4 ms.
    finish = true
    local from = spent
    Work.tick(3, 1)
    eq(nested, 2, "2 ms left of 3")
    eq(spent - from, 3, "the tick took its 3 ms and no more")
    Work.cancel("n")
end)

test("an error that gets out of a run does not leave the accounting raised", function()
    local ran = 0
    Work.tick(6, 1)
    Work.endFrame()
    -- A job that is not a job (outside the guard of a step: its name is read to make the guard's): the tick fails.
    Work.front[1] = "not a job"
    eq(pcall(Work.tick, 6, 1), false)
    Work.front[1] = nil
    spent = spent + 40
    -- The next frame is as any other: a first slice of 3 ms of its 6.
    Work.endFrame()
    Work.tick(6, 1)
    Work.now("e", function() ran = ran + 1 spent = spent + 1 return false end)
    eq(ran, 3, "3 ms, not a step left by a count of time since the error")
    Work.cancel("e")
end)

-- A search for "a" ---------------------------------------------------------------------------------------------------------------------
-- 400 items, every name with an "a", so that the one-letter anchor is in every entry of every block (200 an entry). The stand-in game costs: each entry of a
-- block 0.05 ms (its text is joined from the ID list with " "), the join of a block 0.5 ms (the "\n" join), a find in a block's text 0.3 ms (a text of more
-- than 1,000 bytes), and the look at what has been seen of an item 0.2 ms (Memory.seenOf, one for each ID).
local realConcat, realFind, realSeen = table.concat, string.find, Memory.seenOf
local function model()
    table.concat = function(t, sep, ...)
        if sep == " " then spent = spent + 0.05 elseif sep == "\n" then spent = spent + 0.5 end
        return realConcat(t, sep, ...)
    end
    string.find = function(s, ...)
        if type(s) == "string" and #s > 1000 then spent = spent + 0.3 end
        return realFind(s, ...)
    end
    Memory.seenOf = function(item) spent = spent + 0.2 return realSeen(item) end
end
local function unmodel() table.concat, string.find, Memory.seenOf = realConcat, realFind, realSeen end

local function items(n)
    local rows = {}
    for i = 1, n do rows[i] = T.item("Pack " .. i .. " a", "Base.Pack" .. i, "Tool") end
    local step = Items.builder(T.list(rows))
    while not step() do end
end

test("a block of names made in steps is the block written out by hand", function()
    -- Three items in two groups: "Hand Axe", and "Nails" (two IDs). An entry is the name, a tab, the IDs in lower case with a space between, a tab and the tags (none: they
    -- are not readable in this stand-in game); the text is a line break, the entries each followed by one. By hand: "hand axe", tab, "base.handaxe" (12), tab is 8 + 1 + 12 + 1 = 22
    -- characters, so the second entry starts at 2 + 22 + 1 = 25.
    local step = Items.builder(T.list({ T.item("Hand Axe", "Base.HandAxe", "Tool"), T.item("Nails", "Base.Nails", "Material"), T.item("Nails", "Base.NailsBox", "Material") }))
    while not step() do end
    local block, steps = nil, 0
    repeat
        block = Items.blockStep(1, function() return true end)
        steps = steps + 1
    until block
    eq(steps, 2, "an entry a step (the look says stop at once): the first, then the second and the join")
    eq(block.text, "\nhand axe\tbase.handaxe\t\nnails\tbase.nails base.nailsbox\t\n")
    eq(block.count, 2) eq(block.first, 1) eq(block.starts[1], 2) eq(block.starts[2], 25)
    local none, past = Items.blockStep(2)
    eq(none, nil) eq(past, true, "no second block")
end)

test("a block of names is made in steps, each under what a look lets by", function()
    items(400)
    spent = 0
    model()
    local block, steps, most = nil, 0, 0
    repeat
        local from = spent
        block = Items.blockStep(1, Util.slice(2))
        steps = steps + 1
        if spent - from > most then most = spent - from end
    until block
    unmodel()
    -- 200 entries at 0.05 ms are 10 ms, and the join 0.5 ms. A step ends at the first look after the clock moves on: at most 1 ms (a look every 2nd entry,
    -- so up to one entry more), and the join. The block was one step of 10.5 ms.
    eq(most <= 1 + 0.05 + 0.5 + 1e-9, true, "the longest step was " .. most .. " ms")
    eq(steps >= 10, true, "10 ms of entries in " .. steps .. " steps")
    -- 200 entries, and the 200 more of the second block; no third. Every entry of the first is "pack N a", N from 1 to 200.
    eq(block.count, 200) eq(block.first, 1) eq(block.starts[1], 2)
    eq(string.sub(block.text, 1, 22), "\npack 1 a\tbase.pack1\t\n")
    eq(Items.block(2).count, 200) eq(Items.block(2).first, 201)
    local _, past = Items.blockStep(3)
    eq(past, true)
end)

test("a search for one letter: no step takes more than the millisecond and what a look between two units lets by", function()
    items(400)
    spent = 0
    local env = { now = 10, typos = false, knownBuilding = function() return false end }
    -- Every item has an "a", so every entry of both blocks is a hit and every item is tried.
    model()
    local job = Search.job("kind:item a", 0, 0, 20, env)
    local most, steps = longest(job.step)
    unmodel()
    -- A unit is a find (0.3 ms) or an item (0.2 ms, one ID); a look follows every 2nd, so a step is under 1 ms and the clock's wait, then 2 units: 1.6 ms. Before,
    -- the 200 hits of a block were 60 ms in one step, and the 200 entries 10.5.
    io.write(string.format("lab_b8_fixes: search for a letter, %d steps, the longest %.2f ms\n", steps, most))
    eq(most <= 1 + 2 * 0.3 + 1e-9, true, "the longest step was " .. most .. " ms")
    eq(job.total, 400, "every item matched")
    eq(#job.results, 20)
    -- By hand, the best 20 are the shortest names, and of equal length the first found: "Pack 1 a" to "Pack 9 a" (8 characters), then "Pack 10 a" to "Pack 20 a" (9);
    -- the same list the step before this change gave.
    for i = 1, 20 do eq(job.results[i].title, "Pack " .. i .. " a", "result " .. i) end
end)

test("the buildings of a kind are tried a few at a time by the clock as well as by their number", function()
    items(8)
    World.builder = World.builder
    local rows = {}
    local list = T.list
    local step = World.builder(list({ T.building(0, 0, "kitchen"), T.building(20, 0, "kitchen"), T.building(40, 0, "kitchen"), T.building(60, 0, "kitchen"),
        T.building(80, 0, "kitchen"), T.building(100, 0, "kitchen"), T.building(120, 0, "kitchen"), T.building(140, 0, "kitchen") }))
    while not step() do end
    -- Asking whether a building is discovered is a call into the game: 0.4 ms each. Eight in a step was 3.2 ms.
    spent = 0
    local env = { now = 10, knownBuilding = function() spent = spent + 0.4 return true end }
    local job = Search.job("kind:place kitchen", 0, 0, 20, env)
    local most = longest(job.step)
    eq(most <= 1 + 2 * 0.4 + 1e-9, true, "the longest step was " .. most .. " ms")
    eq(job.total >= 1, true)
end)

-- The look at the ways in -----------------------------------------------------------------------------------------------------------
-- A building of 35 by 35 tiles at (85, 85) with all 64 ways it may keep, doors seen closed on its north wall and its west wall, within reach of a player at
-- (100, 100) (the same building as the memory spec's look). Every square is loaded and in sight and holds no door or window now, so every way kept is seen
-- removed. Each call into the game costs 0.05 ms in the stand-in. By hand, a square of the scan is getGridSquare, getSpecialObjects and hasWindowFrame: 3 calls,
-- 0.15 ms (41 by 41 squares, 48 a step: 7.2 ms in a step before); the edge of a probe is getGridSquare for the way's square and for the one across, isCanSee, and
-- the way's own getSpecialObjects and hasWindowFrame: 5 calls, 0.25 ms; each square of the band round a door is getGridSquare and getSpecialObjects, 0.1 ms, and
-- there are 7 by 3 of them (21, 2.1 ms: the unit that was a probe's), so a probe of a door is 2.35 ms.
local function java(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end, isEmpty = function() return #rows == 0 end } end
local gameCalls = 0 -- calls into the stand-in game since it was last set to 0
local function lookAt()
    Access.reset()
    local id = "85,85,120,120"
    local ways = {}
    for i = 0, 31 do
        ways[#ways + 1] = { x = 85 + i, y = 85, z = 0, edge = "N", code = "C" }
        ways[#ways + 1] = { x = 85, y = 86 + i, z = 0, edge = "W", code = "C" }
    end
    eq((Access.see(id, ways, 10)), 64)
    World.buildings = { { index = 1, id = id, x = 85, y = 85, x2 = 120, y2 = 120, title = "Shop", rooms = {} } }
    World.cells = { ["0,0"] = { 1 }, ["1,0"] = { 1 }, ["0,1"] = { 1 }, ["1,1"] = { 1 } }
    local function call() spent = spent + 0.05 gameCalls = gameCalls + 1 end
    local cell = { getGridSquare = function(_, x, y, z)
        call()
        local sq = { getX = function() return x end, getY = function() return y end, getZ = function() return z end }
        sq.isCanSee = function() call() return true end
        sq.getSpecialObjects = function() call() return java({}) end
        sq.hasWindowFrame = function() call() return false end
        return sq
    end }
    getCell = function() return cell end
    getGameTime = function() return { getWorldAgeHours = function() return 20 end } end
    return id, { getPlayerNum = function() return 0 end, getX = function() return 100.5 end, getY = function() return 100.5 end }
end

test("a look at the ways in: no step takes more than the millisecond and one unit, a probe of a door is many units, and the building's stages are steps of their own", function()
    local id, who = lookAt()
    spent = 0
    -- The look's stages, and the step each was done in.
    local step, at = 0, {}
    local wrapped = { ways = Access.ways, seeBegin = Access.seeBegin, seeSome = Access.seeSome, seeEnd = Access.seeEnd }
    local function note(name, cost)
        local fn = wrapped[name]
        Access[name] = function(...)
            at[#at + 1] = { name = name, step = step }
            spent = spent + (cost or 0)
            return fn(...)
        end
    end
    -- A way put into the list costs 0.6 ms in the stand-in (a unit of the stage that does it).
    note("ways") note("seeBegin") note("seeSome", 0.6) note("seeEnd")
    local job = Watch.waysJob(who)
    local most, steps = longest(function() step = step + 1 return job() end)
    for k, v in pairs(wrapped) do Access[k] = v end
    -- The longest unit is the 0.6 ms way put into the list: a step is under 1 ms and that.
    io.write(string.format("lab_b8_fixes: access look, %d steps, the longest %.2f ms\n", steps, most))
    eq(most <= 1 + 0.6 + 1e-9, true, "the longest step was " .. most .. " ms")
    -- Loaded, in sight, nothing on the edge: every way seen removed, so the building has ways through (as before the change).
    local s = Access.summary(id)
    eq(s.n, 64) eq(s.codes.X, 64) eq(Access.value(id), "open")
    -- Each stage of the building was a step of its own: the ways read once, the look begun once, ended once, and the 64 ways seen removed put in one at a time.
    local count, firstSome, lastSome, ends, begins, readAt = { ways = 0, seeBegin = 0, seeSome = 0, seeEnd = 0 }, nil, nil, nil, nil, nil
    local doneIn = {}
    for _, c in ipairs(at) do
        count[c.name] = count[c.name] + 1
        if c.name == "seeSome" then firstSome = firstSome or c.step lastSome = c.step doneIn[c.step] = true end
        if c.name == "seeEnd" then ends = c.step end
        if c.name == "seeBegin" then begins = c.step end
        if c.name == "ways" then readAt = c.step end
    end
    eq(count.ways, 1) eq(count.seeBegin, 1) eq(count.seeEnd, 1) eq(count.seeSome, 64)
    eq(readAt < begins, true, "the ways are read in a step before the look is begun")
    eq(begins < firstSome, true, "begun in a step before the first way goes in")
    eq(lastSome < ends, true, "and ended in a step after the last")
    local n = 0
    for _ in pairs(doneIn) do n = n + 1 end
    -- 64 ways at 0.6 ms: the clock moves on within 1 ms, so at most 2 ways a step (1 + 0.6 is under 3 units), 32 steps or more.
    eq(n >= 32, true, "64 ways went in over " .. n .. " steps")
    -- The squares: 41 by 41 at 0.15 ms, and a step ends within 1 ms and a square: at most 7 a step, so 1,681 squares are 240 steps or more.
    eq(steps > 240, true, steps .. " steps in all")
end)

test("a look at the ways in with no clock keeps its bound by units: 48 squares a step", function()
    local id, who = lookAt()
    getTimestampMs = function() return 0 end
    local calls, was = 0, getCell()
    getCell = function() return { getGridSquare = function(_, x, y, z) calls = calls + 1 return was:getGridSquare(x, y, z) end } end
    local job = Watch.waysJob(who)
    local most = 0
    repeat
        calls = 0
        local done = job()
        if calls > most then most = calls end
    until done
    getTimestampMs = function() return math.floor(spent) end
    -- A scan step is 48 squares, a call each here; a probe's step is the cost 2 * 48 - 46 = 50 at most (3 for the edge, which asks for 2 squares, 2 for each square of the band).
    eq(most <= Watch.STEP, true, "a step asked for " .. most .. " squares")
    eq(Access.summary(id).codes.X, 64)
end)

-- Access.see in three parts ------------------------------------------------------------------------------------------------------------
local function way(x, y, edge, code) return { x = x, y = y, z = 0, edge = edge, code = code } end
local function kept(id)
    local out = {}
    for _, w in ipairs(Access.ways(id)) do out[w.x .. "," .. w.y .. w.edge] = { code = w.code, at = w.at } end
    return out
end

test("a look put in a way at a time gives what Access.see gives", function()
    Access.reset()
    local id = "100,200,110,210"
    Access.see(id, { way(103, 200, "N", "C") }, 5)
    -- A look in parts: the door opened, a window new and barricaded.
    local s = Access.seeBegin(id, { way(103, 200, "N", "O"), way(100, 205, "W", "b") }, 7)
    Access.seeSome(s, 1, 1) Access.seeSome(s, 2, 2)
    local changed, let = Access.seeEnd(s)
    eq(changed, 2) eq(let, nil)
    local one = Access.summary(id)
    eq(one.n, 2) eq(one.open, 1) eq(one.shut, 1) eq(one.value, "open")
    -- Nothing to look at: no state.
    eq(Access.seeBegin(id, {}, 8), nil) eq(Access.seeBegin("not an id", { way(1, 1, "N", "C") }, 8), nil)
end)

test("a look overtaken between its parts does not write its older sight over a newer one, and says nothing was written", function()
    Access.reset()
    local id = "100,200,110,210"
    Access.see(id, { way(103, 200, "N", "C"), way(104, 200, "N", "C") }, 7)
    -- The look at 8.0 sees both doors closed. Before it ends the player goes through the door at 103 (seen open at 8.5) and the one at 104 is seen removed at 8.6.
    local ways = { way(103, 200, "N", "C"), way(104, 200, "N", "C") }
    local s = Access.seeBegin(id, ways, 8.0)
    Access.seeSome(s, 1, 2)
    Access.see(id, { way(103, 200, "N", "O") }, 8.5)
    Access.see(id, { way(104, 200, "N", "X") }, 8.6)
    eq(Access.seeEnd(s), nil, "overtaken: nothing written")
    local k = kept(id)
    eq(k["103,200N"].code, "O") eq(k["104,200N"].code, "X")
    -- The look again from what is kept now, as the job does it (begun at the same write count): both ways were written after the look began, so neither is taken over.
    local again = Access.seeBegin(id, ways, 8.0, s.began)
    Access.seeSome(again, 1, 2)
    eq(Access.seeEnd(again), 0, "no way changed")
    k = kept(id)
    eq(k["103,200N"].code, "O") near(k["103,200N"].at, 8.5) eq(k["104,200N"].code, "X") near(k["104,200N"].at, 8.6)
end)

test("a way written in the look's own tenth of an hour still wins over the look that began before it", function()
    Access.reset()
    local id = "100,200,110,210"
    Access.see(id, { way(103, 200, "N", "C") }, 7)
    -- The look at 8.00 sees the door closed; the door is seen removed at 8.03 (the same tenth: 80) before it ends. The time cannot tell them apart; the order does.
    local ways = { way(103, 200, "N", "C") }
    local s = Access.seeBegin(id, ways, 8.00)
    Access.seeSome(s, 1, 1)
    Access.see(id, { way(103, 200, "N", "X") }, 8.03)
    eq(Access.seeEnd(s), nil)
    s = Access.seeBegin(id, ways, 8.00, s.began)
    Access.seeSome(s, 1, 1)
    eq(Access.seeEnd(s), 0)
    eq(kept(id)["103,200N"].code, "X", "the removal stands")
end)

test("after the clock goes back, what is seen is written as it was: the order of writes counts, not the time", function()
    Access.reset()
    local id = "100,200,110,210"
    -- Kept at 50.3 (a world restored from an older save, or the game ended after a periodic save: the clock is behind what is kept).
    Access.see(id, { way(103, 200, "N", "O") }, 50.3)
    eq((Access.see(id, { way(103, 200, "N", "c") }, 49.0)), 1, "a sweep at 49.0 sees it closed: changed")
    eq(kept(id)["103,200N"].code, "c") near(kept(id)["103,200N"].at, 49.0)
    -- And by the stepped look, begun and not overtaken.
    local s = Access.seeBegin(id, { way(103, 200, "N", "O") }, 49.5)
    Access.seeSome(s, 1, 1)
    eq(Access.seeEnd(s), 1)
    eq(kept(id)["103,200N"].code, "O")
end)

test("a way left out because the building keeps 64 marks the building only when the look is written", function()
    Access.reset()
    local id = "85,85,120,120"
    local full = {}
    for i = 0, 31 do full[#full + 1] = way(85 + i, 85, "N", "C") full[#full + 1] = way(85, 86 + i, "W", "C") end
    Access.see(id, full, 10)
    -- A shut way that is the 65th is left out: the building is marked `more`, but not by seeSome, by the seeEnd that writes.
    local s = Access.seeBegin(id, { way(100, 100, "N", "C") }, 11)
    Access.seeSome(s, 1, 1)
    eq(Access.more[id], nil, "not marked while the look is not written")
    eq(Access.seeEnd(s), 0)
    eq(Access.more[id], true, "marked when it is")
    -- Overtaken instead: the mark of the stale look is not made.
    Access.reset()
    Access.see(id, full, 10)
    s = Access.seeBegin(id, { way(100, 100, "N", "C") }, 11)
    Access.seeSome(s, 1, 1)
    Access.see(id, { way(85, 85, "N", "O") }, 11.5)
    eq(Access.seeEnd(s), nil)
    eq(Access.more[id], nil, "nothing of a look that was not written")
end)

test("a look at the ways in overtaken between its parts goes on from the kept ways a way at a time, and does not write the older sight over the newer", function()
    local id, who = lookAt()
    spent = 0
    local calls = { seeBegin = 0, seeSome = 0, seeEnd = 0 }
    local wrapped = { seeBegin = Access.seeBegin, seeSome = Access.seeSome, seeEnd = Access.seeEnd }
    local overtook = false
    for name, fn in pairs(wrapped) do
        Access[name] = function(...)
            calls[name] = calls[name] + 1
            if name == "seeSome" and not overtook then
                -- The first way is being put in: the door at (85, 85) is seen open at 20.5 (the look is at 20, in tenths of an hour 200).
                overtook = true
                Access.see(id, { { x = 85, y = 85, z = 0, edge = "N", code = "O" } }, 20.5)
            end
            return fn(...)
        end
    end
    local job = Watch.waysJob(who)
    local most = longest(job)
    for k, v in pairs(wrapped) do Access[k] = v end
    -- 64 ways put in, overtaken in the first, so 64 again from what is kept: 128 in all, the look begun and ended twice; and the overtaking Access.see (one more
    -- begin, way and end, made through the same names here).
    eq(calls.seeBegin, 3) eq(calls.seeEnd, 3) eq(calls.seeSome, 129)
    -- 63 ways seen removed at 20; the one seen open at 20.5 is kept as it was, not written over by the look at 20.
    local s = Access.summary(id)
    eq(s.n, 64) eq(s.codes.X, 63) eq(s.codes.O, 1)
    eq(kept(id)["85,85N"].code, "O") near(kept(id)["85,85N"].at, 20.5)
end)

-- The scan does not hold a square across steps -----------------------------------------------------------------------------------------------
test("a way queued by the scan is taken from the square asked for again, and left out when it was taken off or is on another square", function()
    Access.reset()
    local fetched, taken = 0, {}
    local o1, o2, o3 = {}, {}, {}
    local function square(x, y)
        fetched = fetched + 1
        local sq = { n = fetched, getX = function() return x end, getY = function() return y end, getZ = function() return 0 end }
        sq.getSpecialObjects = function() return java({ o1, o2, o3 }) end
        sq.hasWindowFrame = function() return false end
        return sq
    end
    -- o1 is on (5, 5) as the scan found it; o2 is on (6, 5) by the time it is taken (it was moved off the square).
    -- As the game keeps them: an object taken off a square (RemoveTileObject) keeps its square field and its index among the square's objects is -1 (javap, 42.22.2).
    o1.getSquare = function() return { getX = function() return 5 end, getY = function() return 5 end } end
    o1.getObjectIndex = function() return 0 end
    o2.getSquare = function() return { getX = function() return 5 end, getY = function() return 5 end } end
    o2.getObjectIndex = function() return -1 end
    o3.getSquare = function() return { getX = function() return 6 end, getY = function() return 5 end } end
    o3.getObjectIndex = function() return 0 end
    getCell = function() return { getGridSquare = function(_, x, y, z) if x == 5 and y == 5 and z == 0 then return square(x, y) end return nil end } end
    getGameTime = function() return { getWorldAgeHours = function() return 20 end } end
    local realWayOf = Watch.wayOf
    Watch.wayOf = function(o, here) taken[#taken + 1] = { o = o, n = here.n } return nil, nil end
    World.cells, World.buildings = {}, {}
    getTimestampMs = function() return 0 end
    local who = { getPlayerNum = function() return 0 end, getX = function() return 10.5 end, getY = function() return 10.5 end }
    local job = Watch.waysJob(who)
    repeat until job()
    Watch.wayOf = realWayOf
    getTimestampMs = function() return math.floor(spent) end
    -- The scan read the square once (n 1); the first way was taken with the square asked for again (n 2); the second (destroyed: index -1, its square unchanged) and the
    -- third (on another square) were dropped, each after the square was asked for again (n 3 and 4).
    eq(#taken, 1) eq(taken[1].o, o1) eq(taken[1].n, 2)
    eq(fetched, 4)
end)

-- The figures in the documents ---------------------------------------------------------------------------------------------------------------
-- What docs/developing.md and the CHANGELOG say of instructions and calls into the game, counted here with a hook on the VM (plain Lua: Kahlua costs more a unit)
-- from the test's stand-in game, and printed. The bounds are what the documents quote, rounded up.
local function instructions(fn, ...)
    local n = 0
    debug.sethook(function() n = n + 1 end, "", 1)
    local a, b = fn(...)
    debug.sethook()
    return n, a, b
end

test("the instruction counts of the units, as the documents give them", function()
    items(400)
    -- An entry of a block, as the first step of a block with a look that says stop at once.
    Items.blocks, Items.building = {}, {}
    local entry = instructions(Items.blockStep, 1, function() return true end)
    io.write(string.format("lab_b8_fixes: a block entry %d instructions\n", entry))
    eq(entry <= 100, true, "an entry: " .. entry)
    -- A search for "a" with a clock that moves on at every look: a step is the first unit and one more, so the busiest step is two units.
    Items.blocks, Items.building = {}, {}
    local t = 0
    getTimestampMs = function() t = t + 1 return t end
    local job = Search.job("kind:item a", 0, 0, 20, { now = 10, typos = false })
    local most = 0
    repeat
        local n, done = instructions(job.step)
        if n > most then most = n end
    until done
    io.write(string.format("lab_b8_fixes: search for a letter, the busiest step of two units %d instructions\n", most))
    eq(most <= 1600, true, "a step: " .. most)
    getTimestampMs = function() return math.floor(spent) end
    -- The access look: every unit of a building of 64 ways, and the busiest scan or probe step with its calls into the game.
    local id, who = lookAt()
    spent = 0
    local names, ran = { "value", "ways", "seeBegin", "seeSome", "seeEnd", "summary" }, nil
    local wrapped = {}
    for _, name in ipairs(names) do
        wrapped[name] = Access[name]
        Access[name] = function(...) ran[#ran + 1] = name return wrapped[name](...) end
    end
    local job2 = Watch.waysJob(who)
    local stage, mostCalls, mostGame = {}, 0, 0
    repeat
        ran, gameCalls = {}, 0
        local n, done = instructions(job2)
        local key = table.concat(ran, ",")
        if #ran == 0 then
            if n > mostGame then mostGame = n end
            if gameCalls > mostCalls then mostCalls = gameCalls end
        elseif not key:find("seeSome", 1, true) and (stage[key] or 0) < n then stage[key] = n end
    until done
    for _, name in ipairs(names) do Access[name] = wrapped[name] end
    local lines = {}
    for key, n in pairs(stage) do lines[#lines + 1] = string.format("%s %d", key, n) end
    table.sort(lines)
    io.write("lab_b8_fixes: access look, a building's stages (the Access calls of the step, its instructions): " .. table.concat(lines, "; ") .. "\n")
    io.write(string.format("lab_b8_fixes: access look, the busiest scan or probe step %d instructions, %d calls into the game\n", mostGame, mostCalls))
    -- value is the same parse as summary (value calls summary): the dearest stage is the one that asks for the summary and logs it.
    -- Logging now sorts JSON keys with the mod's merge sort, which the hook counts. In the game table.sort is Lua too (the
    -- game's stdlib.lua, a first-element quicksort); only plain Lua's is native and so not counted: the limit follows the test.
    for key, n in pairs(stage) do eq(n <= 9000, true, key .. ": " .. n) end
    eq(mostCalls <= 25, true, "calls into the game a step: " .. mostCalls)
end)

-- The text size and the open answer -------------------------------------------------------------------------------------------------------
-- A font that is taller in the large setting: the game's Small is 12 px here and its Medium 16, as the stand-in says. By hand, Theme.row is the larger of two lines and
-- 8, and 38: 38 at 12 px and 40 at 16; a row with no subtitle is a line and 12, 24 and 28; a header a line and 10, 22 and 26.
test("rows laid out again after a change of text size have the heights of the new font, with the scroll kept", function()
    package.preload["ISUI/ISPanelJoypad"] = function() return true end
    ISPanelJoypad = { derive = function(self) return setmetatable({}, { __index = self }) end,
        new = function(self, x, y, w, h) return setmetatable({ x = x, y = y, width = w, height = h }, { __index = self }) end,
        setWidth = function(o, w) o.width = w end, noBackground = function() end }
    local realText = getTextManager
    getTextManager = function() return { getFontHeight = function(_, font) return font == UIFont.Small and 12 or 16 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
    local Theme = require "KnoxAtlas/ui/Theme"
    local Rows = require "KnoxAtlas/ui/Rows"
    Theme.apply(false, false)
    local list = Rows:new(0, 0, 300, 60)
    local rows = { { title = "Axe" }, { title = "Hammer", sub = "in a garage" }, { header = true, title = "More" } }
    list:setRows(rows)
    eq(rows[1].height, 24) eq(rows[2].height, 38) eq(rows[3].height, 22)
    eq(list.total, 84)
    list.scroll = 20
    -- The size is changed: nothing is laid out until the list is asked to.
    Theme.apply(true, false)
    eq(rows[2].height, 38, "still the old heights")
    list:setRows(list.rows, true)
    eq(rows[1].height, 28) eq(rows[2].height, 40) eq(rows[3].height, 26)
    eq(rows[2].top, 28) eq(rows[3].top, 68)
    eq(list.total, 94)
    eq(list.scroll, 20, "the scroll is kept (it is 20 of at most 94 - 60)")
    Theme.apply(false, false)
    getTextManager = realText
end)

-- One and more than one ----------------------------------------------------------------------------------------------------------------
-- "1 sources are off, out of date or not read" (the search's sources row) was said for one source. A count of a thing says it as the thing is said for that number: a
-- text for exactly one beside the text for any other number (its key and "One"), chosen where the count is known; and where a sentence holds several counts, each is a
-- phrase of its own (places, routes, collections) put in.
local Json = require "KnoxAtlas/Json"
local strings
do
    local f = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json"))
    strings = assert(Json.decode(f:read("*a")))
    f:close()
end
local function said(key, ...)
    local text = assert(strings["UI_KnoxAtlas_" .. key], key)
    for i, v in ipairs({ ... }) do text = string.gsub(text, "%%" .. i, (string.gsub(v, "%%", "%%%%"))) end
    return text
end

test("the sources row says one source, or several, as it is said for that number", function()
    eq(said("sourcesProblemOne", "1"), "1 source is off, out of date or not read")
    eq(said("sourcesProblem", "3"), "3 sources are off, out of date or not read")
    eq(said("sourcesReloadedOne", "1"), "1 source read") eq(said("sourcesReloaded", "2"), "2 sources read")
end)

test("a sentence with several counts takes each as a phrase of its own", function()
    eq(said("exportAsk", said("placesCountOne", "1"), said("routesCount", "0"), said("collectionsCount", "2"), said("hiddenPlacesCountOne", "1"), said("rememberedMembersCount", "3"), said("unsavedPlacesCountOne", "1")),
        "Export 1 place, 0 routes and 2 collections to a new file?\\nNames and positions only, or with notes, tags, folders,\\nthe searches behind collections, 1 hidden place, 3 remembered containers and vehicles in collections and 1 place in a collection that is not saved here too.")
    eq(said("importAsk", said("placesCount", "4"), said("routesCountOne", "1"), said("collectionsCount", "0"), said("importAlreadyOne", "1"), said("importBad", "2")),
        "Add 4 places, 1 route and 0 collections?\\n1 is already here and 2 make no sense; those are left out.")
    eq(said("memorySummary", said("containersCountOne", "1"), said("buildingsCount", "3"), "1"), "1 container, 3 buildings entered, 1 searched")
    eq(said("source_ledgerFrom", "Mod", "42", said("daysAgoOne", "1"), said("daysAgo", "5")), "From the mod Mod (Workshop item 42); first seen 1 day ago, pack last read 5 days ago")
    eq(string.find(said("source_keepStated", said("daysCountOne", "1")), "^Kept: a copy for 1 day after its pack was last read, as") ~= nil, true)
end)

test("every text for one has a text for other numbers beside it with the same blanks, and says it differently", function()
    local n = 0
    for key, one in pairs(strings) do
        local base = key:match("^(.*)One$")
        if base and strings[base] and key ~= "UI_KnoxAtlas_pickedNotOne" then
            n = n + 1
            local function blanks(text)
                local out = {}
                for d in text:gmatch("%%(%d)") do out[#out + 1] = d end
                table.sort(out)
                return table.concat(out)
            end
            eq(blanks(one), blanks(strings[base]), key .. ": the blanks")
            eq(one ~= strings[base], true, key .. ": says it as it is said for one")
        end
    end
    -- By hand: the keys of this fix that have one (see tools/check.py, which reads them too).
    eq(n, 42, "texts for one: 32 beside a text for any number, and 10 phrases (2.6: profilesExportAskOne, rememberedMembersCountOne; then unsavedPlacesCountOne)")
end)

T.finish()
