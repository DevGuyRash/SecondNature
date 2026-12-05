-- Runtime/Log as its users meet it: the text of the files the game would hold after real calls.
-- Expected lines, lengths and counts are worked out by hand from the contract, not read from the code.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local check, eq = S.check, S.eq
local MODULE = "SecondNature/Core/Runtime/Log"

-- A line without its wall-clock time, which depends on when the suite runs.
local function bare(line) return (line:gsub("^%d%d:%d%d:%d%d%.%d%d%d ", "")) end
local function file(game, id, slot) return game.lines("SecondNature/log/" .. id .. "/log-" .. slot .. ".txt") end
local function bareLines(lines) local out = {} for i, l in ipairs(lines) do out[i] = bare(l) end return out end
local function setup()
    local game = S.game()
    getGameTime = nil
    return game, S.fresh(MODULE)
end
local HEADER = "Second Nature log alpha | game ? | singleplayer"

-- Nothing happens at load: no event is subscribed, no file is opened.
do
    local game = S.game()
    Events = setmetatable({}, { __index = function() error("Events touched at load") end })
    local Log = S.fresh(MODULE)
    Events = nil
    eq(game.opens, 0, "no file opened at load")
    eq(#game.console, 0, "nothing printed at load")
    S.pass("loading the module has no side effects")
end

-- One line per event: time, world, module, sequence, level, event, key=value.
do
    local game, Log = setup()
    game.now = 1234567
    getGameTime = function() return { getNightsSurvived = function() return 9 end, getTimeOfDay = function() return 8.7 end } end
    local alpha = Log.module("alpha")
    alpha:event("trip.outbound", { need = "water", item = "Water Bottle" })
    local line = alpha:recent(1)[1]
    check(line:match("^%d%d:%d%d:%d%d%.567 "), "time with milliseconds from the game's clock: " .. line)
    eq(bare(line), 'w9d08:42 alpha #1 I trip.outbound item="Water Bottle" need=water', "keys sorted, spaced values quoted")
    getGameTime = nil
    alpha:event("v", { n = 3, half = 0.5, third = 1 / 3, yes = true, no = false, gone = nil, empty = "", pipe = "a|b", eqs = "a=b" })
    eq(bare(alpha:recent(1)[1]), 'w? alpha #2 I v empty="" eqs="a=b" half=0.5 n=3 no=false pipe="a|b" third=0.3333 yes=true')
    alpha:event("ordered", { "zeta", 1, "alpha", 2, "skipped", nil, "last", "x" })
    eq(bare(alpha:recent(1)[1]), "w? alpha #3 I ordered zeta=1 alpha=2 last=x", "an ordered list keeps its order and skips nil")
    alpha:event("tables", { list = { 1, 2, 3 }, map = { b = 2, a = "x y" } })
    eq(bare(alpha:recent(1)[1]), 'w? alpha #4 I tables list=[1,2,3] map={a="x y",b=2}')
    alpha:event("clean", { text = "one\ntwo\ttab", quote = 'say "hi"' })
    eq(bare(alpha:recent(1)[1]), 'w? alpha #5 I clean quote="say \'hi\'" text="one two tab"')
    alpha:event("bare")
    eq(bare(alpha:recent(1)[1]), "w? alpha #6 I bare", "no fields, no trailing space")
    alpha:event("long", { text = string.rep("x", 3000) })
    eq(#alpha:recent(1)[1], #"00:00:00.000 w? alpha #7 I long text=" + 2000 + 3, "a value is cut at 2000 characters and marked")
    S.pass("a line reads time, world, module, sequence, level, event and key=value fields")
end

-- Levels: off, normal, detailed; warnings and errors always; a level source is read at every line.
do
    local game, Log = setup()
    local alpha = Log.module("alpha")
    eq(alpha:levelName(), "normal", "default level")
    alpha:detail("d"); alpha:event("e")
    eq(#alpha:recent(10), 1, "normal writes events, not details")
    alpha:setLevel("detailed"); alpha:detail("d2")
    eq(#alpha:recent(10), 2)
    alpha:setLevel("off"); alpha:event("e2"); alpha:detail("d3"); alpha:warn("w"); alpha:error("x")
    eq(#alpha:recent(10), 4, "off still writes warnings and errors")
    local source = 3
    alpha:setLevel(function() return source end)
    alpha:detail("d4")
    eq(#alpha:recent(10), 5)
    source = 1
    alpha:detail("d5"); eq(#alpha:recent(10), 5, "the source is read again")
    check(not alpha:enabled("normal") and not alpha:enabled(), "enabled follows the source")
    source = "Detailed"; check(alpha:enabled("detailed"), "names are case-blind")
    alpha:setLevel(function() error("settings not ready") end)
    check(alpha:enabled("normal") and not alpha:enabled("detailed"), "a failing source means normal")
    S.pass("levels filter events and details, never warnings or errors")
end

-- The console only gets warnings and errors, prefixed.
do
    local game, Log = setup()
    local alpha = Log.module("alpha")
    alpha:event("quiet", { a = 1 }); alpha:detail("quiet")
    eq(#game.console, 0, "events stay out of console.txt")
    alpha:warn("careful", { why = "low" }); alpha:error("broke", { code = 7 })
    eq(game.console[1], "[SecondNature] alpha WARN careful why=low")
    eq(game.console[2], "[SecondNature] alpha ERROR broke code=7")
    S.pass("only warnings and errors are printed, prefixed [SecondNature]")
end

-- Writes are batches: nothing before a threshold, one open per flush, warnings at once.
do
    local game, Log = setup()
    local alpha = Log.module("alpha")
    for i = 1, 199 do alpha:event("e" .. i) end
    eq(game.opens, 0, "199 lines are still buffered (threshold 200)")
    alpha:event("e200")
    eq(game.opens, 3, "the 200th flushes: check file, log file, index")
    eq(#file(game, "alpha", 1), 201, "header plus 200 lines in one slot")
    eq(file(game, "alpha", 1)[1], HEADER)
    eq(game.files["SecondNature/log/alpha/index.txt"], "1\n")
    local opens = game.opens
    for i = 1, 5 do alpha:event("f" .. i) end
    eq(game.opens, opens, "five more lines wait")
    check(Log.flush(), "flush reports success")
    eq(game.opens, opens + 1, "a later batch is one append")
    eq(#file(game, "alpha", 1), 206)
    Log.flush(); eq(game.opens, opens + 1, "an empty flush opens nothing")
    alpha:event("g1"); eq(game.opens, opens + 1)
    alpha:warn("w1"); eq(game.opens, opens + 2, "a warning is written at once with what was pending")
    eq(bare(file(game, "alpha", 1)[207]), "w? alpha #206 I g1")
    eq(bare(file(game, "alpha", 1)[208]), "w? alpha #207 W w1")
    -- time threshold: 15 s after the first buffered line, the next line flushes
    alpha:event("h1"); game.now = game.now + 14999; alpha:event("h2")
    eq(game.opens, opens + 2, "14.999 s is not yet due")
    game.now = game.now + 1; alpha:event("h3")
    eq(game.opens, opens + 3, "15 s after the first buffered line")
    -- Log.flushDue is for a quiet module: due by time without a new line
    alpha:event("i1"); game.now = game.now + 15000; Log.flushDue()
    eq(game.opens, opens + 4)
    -- size threshold
    Log.config.flushChars = 100
    local before = game.opens
    alpha:event("j1", { text = string.rep("y", 120) })
    eq(game.opens, before + 1, "128K-style character threshold flushes")
    -- all modules flush together
    local beta = Log.module("beta")
    alpha:event("k1"); beta:event("k1")
    Log.flush()
    eq(#file(game, "beta", 1), 2, "beta has its own folder: header and one line")
    S.pass("lines are written in batches on count, size, time, warning and Log.flush")
end

-- Rotation: slots and size bound the files; the boundary is the byte.
do
    -- one line "HH:MM:SS.mmm w? alpha #N I e" is 28 characters (#1..#9) plus a newline: 29. The header is 47 plus a newline: 48.
    local function run(slotBytes, count)
        local game, Log = setup()
        Log.config.slots, Log.config.slotBytes = 3, slotBytes
        local alpha = Log.module("alpha")
        for i = 1, count do alpha:event("e") end
        Log.flush()
        return game, Log
    end
    local game = run(48 + 29 * 2, 5)
    eq(#file(game, "alpha", 1), 3, "header and two lines exactly fill a slot")
    eq(bare(file(game, "alpha", 1)[3]), "w? alpha #2 I e")
    eq(bare(file(game, "alpha", 2)[2]), "w? alpha #3 I e")
    eq(#file(game, "alpha", 2), 3)
    eq(#file(game, "alpha", 3), 2, "the fifth line starts the third file")
    eq(game.files["SecondNature/log/alpha/index.txt"], "3\n")
    game = run(48 + 29 * 2 - 1, 3)
    eq(#file(game, "alpha", 1), 2, "one byte short: only one line fits after the header")
    eq(bare(file(game, "alpha", 2)[2]), "w? alpha #2 I e")
    check(#table.concat(game.lines("SecondNature/log/alpha/log-1.txt"), "\n") + 1 <= 48 + 29 * 2 - 1, "file within the limit")
    -- a line alone over the limit is still written, in a file of its own
    game = run(40, 2)
    eq(#file(game, "alpha", 1), 2, "header and the first line, though over the limit")
    eq(#file(game, "alpha", 2), 2)
    -- wrapping: the sixth..seventh lines reuse slot one, truncating it
    game = run(48 + 29 * 2, 7)
    eq(#file(game, "alpha", 1), 2, "slot one was overwritten by line 7")
    eq(bare(file(game, "alpha", 1)[2]), "w? alpha #7 I e")
    eq(bare(file(game, "alpha", 2)[3]), "w? alpha #4 I e", "the other slots are untouched")
    eq(bare(file(game, "alpha", 3)[3]), "w? alpha #6 I e")
    eq(game.files["SecondNature/log/alpha/index.txt"], "1\n")
    S.pass("files rotate at the byte and wrap over the oldest slot")
end

-- A busy module cannot rotate away another's lines; a new session starts in the next slot.
do
    local game, Log = setup()
    Log.config.slots, Log.config.slotBytes = 2, 48 + 29 * 2
    local alpha, beta = Log.module("alpha"), Log.module("beta")
    beta:event("keep")
    Log.flush()
    for i = 1, 9 do alpha:event("e") end
    Log.flush()
    eq(bare(file(game, "beta", 1)[2]), "w? beta #1 I keep", "beta's file is untouched by alpha's rotation")
    -- restart: a fresh service continues after the slot the index names
    local again = S.fresh(MODULE)
    again.config.slots, again.config.slotBytes = 2, 48 + 29 * 2
    local a2 = again.module("alpha")
    a2:event("after-restart")
    again.flush()
    eq(game.files["SecondNature/log/alpha/index.txt"], "2\n", "9 lines used slots 1,2,1,2,1; index named 1, the next session uses 2")
    eq(bare(file(game, "alpha", 2)[2]), "w? alpha #1 I after-restart")
    -- Log.session: the next write starts a fresh file with the session text in its header
    again.session("Second Nature 9.9 | Lifestyle none")
    a2:event("new-world")
    again.flush()
    eq(game.files["SecondNature/log/alpha/index.txt"], "1\n")
    eq(file(game, "alpha", 1)[1], "Second Nature log alpha | game ? | singleplayer | Second Nature 9.9 | Lifestyle none")
    eq(bare(file(game, "alpha", 1)[2]), "w? alpha #1 I new-world", "the sequence restarts with the session")
    eq(#a2:recent(10), 1, "the in-game view starts empty too")
    S.pass("each module has its own files and a restart or new session moves to the next slot")
end

-- A folder the game cannot write is noticed; failed writes keep the newest lines and retry.
do
    local game, Log = setup()
    game.silent = true
    local alpha = Log.module("alpha")
    alpha:event("lost"); Log.flush()
    eq(game.console[1], "[SecondNature] log folder Zomboid/Lua/SecondNature/log/alpha/ is not writable; alpha lines stay in memory")
    game.silent = false

    game, Log = setup()
    game.refuse = true
    alpha = Log.module("alpha")
    alpha:event("first")
    check(not Log.flush(), "refused: flush reports failure")
    eq(#game.console, 1, "said once, as the folder check already said it")
    for i = 1, 1000 do alpha:event("n" .. i) end
    eq(#game.console, 1, "not repeated for every line or retry")
    game.refuse = false
    game.now = game.now + 15000
    alpha:event("last")
    local lines = bareLines(file(game, "alpha", 1))
    eq(lines[1], HEADER)
    eq(lines[2], "w? alpha #1003 W log.dropped lines=602", "1002 lines written, 400 kept")
    eq(lines[3], "w? alpha #603 I n602", "the newest 400 survive, oldest first")
    eq(lines[#lines], "w? alpha #1002 I last")
    eq(#lines, 402, "header, notice, 400 lines")
    S.pass("an unwritable folder is reported once, evidence is capped to the newest lines, and writing resumes")
end

-- Home folders and Steam account folders are cut from every value, the way KnoxAtlas cut them.
do
    local game, Log = setup()
    local cases = {
        { "/home/alice/.local/share/x.lua:3", "/home/~/.local/share/x.lua:3" },
        { "C:\\Users\\Bob Smith\\Zomboid\\Lua", "C:\\Users\\~\\Zomboid\\Lua" },
        { "d:/users/dave/x", "d:/users/~/x" },
        { "/Users/carol/Library/z", "/Users/~/Library/z" },
        { "\\\\srv\\share\\Users\\erin\\a", "\\\\srv\\share\\Users\\~\\a" },
        { "C:\\Documents and Settings\\Frank\\x", "C:\\Documents and Settings\\~\\x" },
        { "Steam/userdata/76561198000000000/108600", "Steam/userdata/~/108600" },
        { "mods/SecondNature/Log.lua:12: boom", "mods/SecondNature/Log.lua:12: boom" },
        { "the users of /homestead", "the users of /homestead" },
    }
    for _, case in ipairs(cases) do eq(Log.redact(case[1]), case[2], case[1]) end
    local alpha = Log.module("alpha")
    alpha:event("path", { file = "/home/alice/x" })
    alpha:warn("path", { file = "/home/alice/x" })
    eq(bare(alpha:recent(2)[1]), "w? alpha #1 I path file=/home/~/x", "in the log")
    eq(game.console[1], "[SecondNature] alpha WARN path file=/home/~/x", "and in the console")
    S.pass("home folders and Steam account ids are redacted")
end

-- Traces: one id ties an intent to its steps and its outcome; nesting names the parent.
do
    local game, Log = setup()
    local alpha, beta = Log.module("alpha"), Log.module("beta")
    local outer = alpha:begin("take", { from = "shelf" })
    eq(outer.id, "i1")
    outer:step("scan", { found = 3 })
    alpha:event("inside")
    local inner = alpha:begin("walk")
    eq(inner.id, "i2")
    alpha:event("deeper")
    inner:finish("arrived", { ms2 = 1 })
    alpha:event("back-in-outer")
    eq(beta:begin("other").id, "i1", "ids are per module")
    game.now = game.now + 250
    outer:finish("done", { moved = 2 })
    outer:finish("done-again")
    outer:step("late")
    alpha:event("after")
    local lines = bareLines(alpha:recent(20))
    eq(lines[1], "w? alpha #1 I trace.begin trace=i1 intent=take from=shelf")
    eq(lines[2], "w? alpha #2 I trace.step trace=i1 step=scan found=3")
    eq(lines[3], "w? alpha #3 I inside trace=i1", "events inside an open trace belong to it")
    eq(lines[4], "w? alpha #4 I trace.begin trace=i2 intent=walk parent=i1")
    eq(lines[5], "w? alpha #5 I deeper trace=i2")
    eq(lines[6], "w? alpha #6 I trace.finish trace=i2 intent=walk outcome=arrived ms=0 ms2=1")
    eq(lines[7], "w? alpha #7 I back-in-outer trace=i1", "finishing the inner trace goes back to the outer")
    eq(lines[8], "w? alpha #8 I trace.finish trace=i1 intent=take outcome=done ms=250 moved=2")
    eq(lines[9], "w? alpha #9 I after", "after the outer finished, no trace")
    eq(#lines, 9, "finishing twice and stepping a finished trace write nothing")
    -- the parent finishing first: the child's finish does not go back to a finished parent
    local a = alpha:begin("a"); local b = alpha:begin("b")
    a:finish("x"); b:finish("y")
    alpha:event("clear")
    eq(bare(alpha:recent(1)[1]), "w? alpha #14 I clear")
    -- an explicit trace field wins; level off keeps ids and writes nothing
    alpha:setLevel("off")
    local quiet = alpha:begin("quiet")
    eq(quiet.id, "i5", "traces still count with logging off")
    S.pass("trace ids tie an intent to its steps and outcome, with a parent chain")
end

-- recent: the in-game view, newest n, oldest first, filtered by plain text.
do
    local game, Log = setup()
    local alpha = Log.module("alpha")
    Log.config.ringLines = 5
    for i = 1, 8 do alpha:event("e" .. i, { p = i % 2 }) end
    local last3 = bareLines(alpha:recent(3))
    eq(#last3, 3)
    eq(last3[1], "w? alpha #6 I e6 p=0"); eq(last3[3], "w? alpha #8 I e8 p=0")
    eq(#alpha:recent(), 5, "the ring holds ringLines")
    local odd = alpha:recent(10, "p=1")
    eq(#odd, 2, "filtered: e5 and e7 remain of the last five"); eq(bare(odd[1]), "w? alpha #5 I e5 p=1")
    S.pass("recent returns the newest lines of this session, optionally filtered")
end

-- Log.guard
do
    local game, Log = setup()
    Log.config.repeatEvery, Log.config.restAfter, Log.config.restMs = 3, 4, 60000
    local told = {}
    Log.onRest = function(site) told[#told + 1] = site end
    local alpha = Log.module("alpha")

    -- all results come back, nil holes included, and arguments pass through
    local function many(a, b) return a, nil, b, nil, "e" end
    eq(select("#", Log.guard("alpha.many", many, 1, 3)), 5, "every result, not three")
    local r1, r2, r3, r4, r5 = Log.guard("alpha.many", many, 1, 3)
    eq(r1, 1); eq(r2, nil); eq(r3, 3); eq(r5, "e")
    eq(select("#", Log.guard("alpha.none", function() end)), 0)
    local wrapped = Log.guarded("alpha.wrapped", function(x, y) return y, x end)
    local w1, w2 = wrapped("a", "b")
    eq(w1, "b"); eq(w2, "a")
    eq(select("#", alpha:recent(5)) and #alpha:recent(5), 0, "success writes nothing")

    -- one error line per site and message, then every third; failures return nothing
    local calls = 0
    local function bad() calls = calls + 1; error("boom", 0) end
    eq(select("#", Log.guard("alpha.bad", bad)), 0)
    local errors = bareLines(alpha:recent(10))
    eq(#errors, 1)
    eq(errors[1], "w? alpha #1 E guard.fault consecutive=1 message=boom site=alpha.bad")
    Log.guard("alpha.bad", bad)
    eq(#alpha:recent(10), 1, "the same message is not logged again")
    Log.guard("alpha.bad", bad)
    eq(bare(alpha:recent(1)[1]), "w? alpha #2 W guard.fault.repeat count=3 message=boom site=alpha.bad", "every third time")
    check(#told == 0, "not resting yet (3 of 4)")

    -- the fourth failure in a row rests the site: calls are skipped and the player is told once
    Log.guard("alpha.bad", bad)
    eq(calls, 4)
    eq(#told, 1); eq(told[1], "alpha.bad")
    eq(bare(alpha:recent(1)[1]), "w? alpha #3 W guard.rest failures=4 restMs=60000 site=alpha.bad")
    check(Log.resting("alpha.bad"), "resting")
    eq(select("#", Log.guard("alpha.bad", bad)), 0)
    eq(calls, 4, "a resting site does not call its function")
    game.now = game.now + 59999
    Log.guard("alpha.bad", bad); eq(calls, 4, "still resting 1 ms early")
    game.now = game.now + 1
    check(not Log.resting("alpha.bad"), "rest is over")
    Log.guard("alpha.bad", bad)
    eq(calls, 5, "tried once more after the rest")
    check(Log.resting("alpha.bad"), "one more failure rests it again at once")
    eq(#told, 1, "the player is told once per site")

    -- a success clears the count: the next failures start from one again
    game.now = game.now + 60000
    local ok = Log.guard("alpha.bad", function() return "fine" end)
    eq(ok, "fine"); check(not Log.resting("alpha.bad"))
    Log.guard("alpha.bad", bad); Log.guard("alpha.bad", bad); Log.guard("alpha.bad", bad)
    check(not Log.resting("alpha.bad"), "three failures after a success do not rest (limit 4)")

    -- a different message at the same site is logged; another site has its own count
    local before = #alpha:recent(50)
    Log.guard("alpha.bad", function() error("other message", 0) end)
    eq(#alpha:recent(50), before + 1 + 1, "new message: one error line (and this was the 4th in a row: a rest notice)")
    Log.guard("alpha.second", bad)
    check(not Log.resting("alpha.second"))

    -- a site's first word picks its module's log; an unknown one goes to core
    local core = Log.module("core")
    Log.guard("zeta.thing", function() error("lost", 0) end)
    eq(bare(core:recent(1)[1]), "w? core #1 E guard.fault consecutive=1 message=lost site=zeta.thing")

    -- errors are written even with logging off, and paths in them are redacted
    alpha:setLevel("off")
    Log.guard("alpha.path", function() error("/home/bob/mod/x.lua:3: nil value", 0) end)
    check(bare(alpha:recent(1)[1]):find('^w%? alpha #%d+ E guard.fault consecutive=1 message="/home/~/mod/x.lua:3: nil value" site=alpha.path$'),
        "error written at level off, path redacted: " .. alpha:recent(1)[1])
    S.pass("guard returns every result, logs once per site and message, rests and recovers a failing site")
end

-- A failed guarded call ends the traces it left open.
do
    local game, Log = setup()
    local alpha = Log.module("alpha")
    local outer = alpha:begin("outer")
    Log.guard("alpha.work", function()
        alpha:begin("inner"):step("s")
        error("died", 0)
    end)
    eq(alpha.current, outer, "back at the trace that was open before the call")
    local lines = bareLines(alpha:recent(10))
    eq(lines[4], "w? alpha #4 E guard.fault trace=i2 consecutive=1 message=died site=alpha.work", "the fault is tied to the trace that died")
    eq(lines[5], "w? alpha #5 I trace.finish trace=i2 intent=inner outcome=fault ms=0 message=died")
    S.pass("a failing guarded call closes the traces it opened")
end

-- change and heartbeat
do
    local game, Log = setup()
    local alpha = Log.module("alpha")
    game.now = 1000
    check(alpha:change("care", "water", { why = "thirst" }), "first signature is logged")
    check(not alpha:change("care", "water"), "the same signature is not")
    check(not alpha:change("care", "water"))
    game.now = 1500
    check(alpha:change("care", "food", { why = "hunger" }))
    local lines = bareLines(alpha:recent(5))
    eq(#lines, 2)
    eq(lines[1], "w? alpha #1 I care why=thirst")
    eq(lines[2], "w? alpha #2 I care heldMs=500 evaluations=3 why=hunger")
    check(not alpha:heartbeatDue("beat"), "heartbeats are detailed lines")
    alpha:setLevel("detailed")
    check(alpha:heartbeatDue("beat")); alpha:heartbeat("beat", { n = 1 })
    check(not alpha:heartbeatDue("beat")); alpha:heartbeat("beat", { n = 2 })
    game.now = game.now + 30000
    check(alpha:heartbeatDue("beat")); alpha:heartbeat("beat", { n = 3 })
    local beats = alpha:recent(10, " beat ")
    eq(#beats, 2); check(beats[1]:find("n=1", 1, true) and beats[2]:find("n=3", 1, true), "every 30 s")
    S.pass("change logs only a new signature and heartbeat is rate-limited")
end

-- A runaway event name is counted, not written.
do
    local game, Log = setup()
    local alpha = Log.module("alpha")
    for _ = 1, 70 do alpha:event("spin") end
    eq(#alpha:recent(200), 60, "60 lines in a 10 s window")
    game.now = game.now + 10000
    alpha:event("spin")
    local lines = bareLines(alpha:recent(2))
    eq(lines[1], "w? alpha #61 W log.suppressed event=spin lines=10 windowMs=10000")
    eq(lines[2], "w? alpha #62 I spin", "a new window admits the event again")
    alpha:event("other"); eq(#alpha:recent(200), 63, "other events were never limited")
    S.pass("a runaway event is counted and reported when its window closes")
end

-- A failed append moves the pending lines to a fresh slot, with its header.
do
    local game, Log = setup()
    local alpha = Log.module("alpha")
    alpha:event("one"); Log.flush()
    game.broken = "SecondNature/log/alpha/log-1.txt"
    alpha:event("two")
    check(not Log.flush(), "the append is refused")
    game.broken = nil
    game.now = game.now + 15000
    Log.flushDue()
    eq(bare(file(game, "alpha", 2)[2]), "w? alpha #2 I two", "the retry lands in the next slot")
    eq(file(game, "alpha", 2)[1], HEADER)
    eq(#file(game, "alpha", 1), 2, "slot one keeps what it had")
    eq(game.files["SecondNature/log/alpha/index.txt"], "2\n")
    S.pass("a failed append retries in a fresh slot")
end

-- Describers: text for game objects, built from methods that may be missing or throw.
do
    local game, Log = setup()
    local D = Log.describe
    local function object(methods) return setmetatable({}, { __index = function(_, key) return methods[key] end }) end
    local function const(v) return function() return v end end
    local function list(...) local items = { ... } return object({ size = const(#items), get = function(_, i) return items[i + 1] end }) end
    instanceof = function(o, name) return o ~= nil and o.kind == name end
    local square = object({ getX = const(10.7), getY = const(20), getZ = const(1), getRoom = const(object({ getName = const("kitchen") })), canStand = const(false) })
    eq(D.point(square), "10,20,1"); eq(D.point({ x = 1, y = 2, z = 3 }), "1,2,3"); eq(D.point(nil), "-")
    eq(D.square(square), "{10,20,1 room=kitchen cannot-stand}"); eq(D.square(nil), "{none}")
    local bag = object({ getFullType = const("Base.Bag"), getID = const(7) })
    local shelf = object({ getType = const("shelves"), getSourceGrid = const(square) })
    local inBag = object({ getContainingItem = const(bag) })
    eq(D.where(inBag), "bag:Base.Bag#7"); eq(D.where(shelf), "shelves@10,20,1"); eq(D.where(nil), "nowhere")
    local axe = object({ getFullType = const("Base.Axe"), getID = const(42), getName = const("Axe"), getContainer = const(inBag),
        getUnequippedWeight = const(1.5), isFavorite = const(true), isBroken = const(false) })
    eq(D.item(axe), '{Base.Axe#42 name="Axe" in=bag:Base.Bag#7 w=1.5 [favorite]}')
    eq(D.item(nil), "{none}")
    local thrower = object({ getFullType = function() error("java exception") end })
    check(D.item(thrower):find("^{%?#%?"), "a throwing getter becomes a missing field: " .. D.item(thrower))
    local box = object({ getType = const("crate"), getSourceGrid = const(square), isExplored = const(false), getContentsWeight = const(3.3),
        getCapacity = const(50), getItems = const(list(axe, axe, object({ getFullType = const("Base.Nails") }))) })
    eq(D.container(box), "{crate@10,20,1 unexplored load=3.3/50 items=3 [Base.Axex2, Base.Nails]}")
    ISTimedActionQueue = { getTimedActionQueue = function() return { queue = { { Type = "ISEatFoodAction" }, { Type = "ISWalkToTimedAction", maxTime = 120 } } } end }
    eq(D.queue({}), "[{ISEatFoodAction} > {ISWalkToTimedAction max=120}]")
    ISTimedActionQueue = nil
    eq(D.queue({}), "?")
    local player = object({ getX = const(1), getY = const(2), getZ = const(0), isPlayerMoving = const(true), getInventoryWeight = const(4.5), getMaxWeight = const(10) })
    eq(D.player(player), "{at=1,2,0 pose=moving carry=4.5/10 queue=?}")
    eq(D.player(nil), "{none}")
    eq(D.vehicle(object({ getScriptName = const("Base.CarNormal"), getKeyId = const(9), getX = const(5), getY = const(6) })), "{Base.CarNormal key=9 at=5,6,0}")
    -- a describer that fails outright never throws
    local hostile = setmetatable({}, { __index = function() error("no") end })
    eq(D.item(hostile), "{unreadable}")
    -- braced results are one log value
    local alpha = Log.module("alpha")
    alpha:event("pick", { item = D.item(axe), at = D.point(square) })
    eq(bare(alpha:recent(1)[1]), 'w? alpha #1 I pick at=10,20,1 item={Base.Axe#42 name="Axe" in=bag:Base.Bag#7 w=1.5 [favorite]}')
    instanceof = nil
    S.pass("describers read game objects safely and give one grep-friendly value")
end

-- Module ids become folder names; the same id is the same logger.
do
    local game, Log = setup()
    eq(Log.module("a b/c").id, "a_b_c")
    eq(Log.module("a b/c"), Log.module("a_b_c"))
    eq(Log.module().id, "core"); eq(Log.module(nil), Log.module("core"))
    Log.module("core"):event("hello"); Log.flush()
    eq(game.lines("SecondNature/log/core/log-1.txt")[1], "Second Nature log core | game ? | singleplayer")
    S.pass("each module id is one logger with its own folder")
end
