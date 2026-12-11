-- What a save may leave behind, and what it may not hold up: a save stopped after a new cell's file was written still finds the
-- cell at the next load; a places write that was refused stays pending and is told; no whole save, import or file read runs in
-- one frame. Expected values are worked out by hand from the requirement, never from the code under test.
--   lua5.1 tests/map/save_followup.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
T.quietLog()
T.S.load("core/ui/doubles.lua")

local game = T.installGame()
local function wipe() game.files = {} end

local Memory = require "SecondNature/Core/World/Memory"
local Files = require "SecondNature/Map/Files"
local Places = require "SecondNature/Map/Places"
local Packs = require "SecondNature/Map/Packs"
local Work = require "SecondNature/Core/Runtime/Work"
local Kit = require "SecondNature/Core/UI/Kit"
local Game = T.loadKeepingEnv("SecondNature/Map/Game")

local function crate(n, x, y)
    return { key = "world:" .. tostring(x) .. ":" .. tostring(y) .. ":0:#0:furn_c:" .. tostring(n) .. ":crate", x = x, y = y, z = 0, type = "crate", items = {}, count = 0, at = 1 }
end

-- Memory -------------------------------------------------------------------------------------------------------------
test("a save stopped after a new cell's file was written (read back) still finds the cell's containers at the next load", function()
    wipe() Memory.reset()
    -- Two cells: 0_0 and 1_0 (a cell is 300 squares).
    Memory.observe(crate(1, 5, 5), true)
    Memory.observe(crate(2, 305, 5), true)
    local step, result = Memory.saveJob(Memory.cutBegin())
    local guard = 0
    while result.written < 1 do
        guard = guard + 1
        assert(guard < 100000, "the first cell file was never written")
        assert(not step(), "the save ended before a cell file was written")
    end
    result.abandon()
    -- The game ends here: the second cell file and whatever else was left is not on disk.
    Memory.reset()
    Memory.load()
    local found = 0
    for _, cell in pairs(Memory.cells) do for _ in pairs(cell) do found = found + 1 end end
    assert(found >= 1, "the cell whose file was written is found at the next load: " .. found)
    eq(Memory.cells["0_0"] ~= nil or Memory.cells["1_0"] ~= nil, true)
end)

test("no cell file is written when the catalog of cells could not be written: no cell is hidden from the next load", function()
    wipe() Memory.reset()
    Memory.observe(crate(1, 5, 5), true)
    local real = getFileWriter
    getFileWriter = function(path, ...)
        if string.find(path, "/cells.", 1, true) then return nil end
        return real(path, ...)
    end
    local step, result = Memory.saveJob(Memory.cutBegin())
    Work.finish(step)
    getFileWriter = real
    eq(result.written, 0, "no cell file")
    assert(result.failed > 0, "said not whole")
    eq(Files.exists("seen-0_0"), false)
    eq(Memory.dirtyCells["0_0"], true, "the cell waits for the next round")
    eq(Memory.dirty, true)
end)

-- Places -------------------------------------------------------------------------------------------------------------
test("a places write that was refused stays pending, is returned to the caller, and is written again by the next save", function()
    wipe() Places.load()
    Game.loaded = true
    game.refuse = true
    local place, saved = Places.add("Home", 5, 5, 0)
    eq(place.name, "Home", "the place is kept in memory")
    eq(saved, false, "the refused write is returned")
    eq(Places.dirty, true, "and stays pending")
    eq(Places.saveRoute("Run", { stops = { { id = 1, name = "Home", x = 5, y = 5 } }, vias = {}, avoid = {} }), false, "a route that was not written says so")
    local removed, wrote = Places.remove(place)
    eq(removed, true) eq(wrote, false, "a removal that was not written says so") eq(Places.dirty, true)
    Places.add("Shed", 9, 9, 0)
    -- The disk is back: the next save round finds the pending edits and writes them.
    game.refuse = false
    T.fullSave(Game, "test")
    eq(Places.dirty, false, "written, so no longer pending")
    Places.load()
    eq(#Places.list, 1) eq(Places.list[1].name, "Shed") eq(#Places.routes, 1) eq(Places.routes[1].name, "Run")
    Game.loaded = false
end)

test("an edit left to the caller's one write is pending until that write is made", function()
    wipe() Places.load()
    local place = Places.add("Home", 5, 5, 0)
    eq(Places.dirty, false)
    local ok = Places.change(place, "tags", { "a" }, true)
    eq(ok, true) eq(Places.dirty, true, "pending until saved")
    eq(Places.save(), true) eq(Places.dirty, false)
end)

-- Saves in frames -----------------------------------------------------------------------------------------------------
-- The game's clock moves by a millisecond every time it is read, so the time a frame spends is counted by what the steps ask
-- of it, the same in both lanes.
local function ticking()
    local saved = getTimestampMs
    getTimestampMs = function() game.now = game.now + 1 return game.now end
    return function() getTimestampMs = saved end
end
local function manyCells(cells, per)
    Memory.reset()
    for c = 0, cells - 1 do
        for n = 1, per do Memory.observe(crate(c * 1000 + n, c * 300 + (n % 290) + 1, 5), true) end
    end
end
local function rowsOnDisk()
    Memory.reset() Memory.load()
    local n = 0
    for _, cell in pairs(Memory.cells) do for _ in pairs(cell) do n = n + 1 end end
    return n
end

test("the save of the game of many dirty cells never spends more than the frame's budget in one Work.tick, and is done by the end", function()
    wipe() Places.load() Game.loaded = true
    manyCells(60, 30)
    local restore = ticking()
    local run = Game.save("game saved")
    local frames, worst = 0, 0
    while not run.finished do
        frames = frames + 1
        assert(frames < 20000, "the save never ended")
        local before = game.now
        Work.tick(10, 4)
        if game.now - before > worst then worst = game.now - before end
    end
    restore()
    -- The front budget is 10 ms; a step in progress may end past it, never a second job begun.
    assert(worst <= 10 + 12, "a frame spent " .. worst .. " ms")
    assert(frames >= 10, "spread over frames: " .. frames)
    eq(Work.busy("map.fullSave"), false)
    eq(rowsOnDisk(), 60 * 30, "every container is on disk")
    Game.loaded = false
end)

test("the save of the game is a job that Work.finish can run to its end", function()
    wipe() Places.load() Game.loaded = true
    manyCells(5, 20)
    local run = Game.save("game saved")
    eq(type(run.step), "function") eq(run.finished, false, "not whole inside the call")
    Work.cancel("map.fullSave")
    Work.finish(run.step)
    eq(run.finished, true)
    eq(rowsOnDisk(), 100)
    Game.loaded = false
end)

test("a death and a disconnect are saved before the call returns, from what changed since the last round", function()
    for _, why in ipairs({ "death", "disconnected" }) do
        wipe() Places.load() Game.loaded = true
        manyCells(3, 10)
        local run = Game.save(why)
        eq(run.finished, true, why)
        eq(Work.busy("map.fullSave"), false)
        eq(rowsOnDisk(), 30, why)
        -- Nothing changed since: the next one has no cell to write.
        Memory.reset() Memory.load()
        local again = Game.save(why)
        eq(again.finished, true) eq(again.cells, 0, "no cell file is written again")
        Game.loaded = false
    end
end)

-- Files and imports in steps ----------------------------------------------------------------------------------------
local function importFile(n)
    local lines = { '{"t":"secondnature.map","format":1}' }
    for i = 1, n do lines[#lines + 1] = '{"t":"place","name":"P' .. i .. '","x":' .. i .. ',"y":' .. (i % 97) .. ',"z":0}' end
    lines[#lines + 1] = "#end"
    return table.concat(lines, "\n")
end

test("a plain file is read a hundred lines a step, and a file too long, cut short or missing says so", function()
    wipe()
    game.files["SecondNature/map/import.txt"] = importFile(1000)
    local step, out = Files.readFileJob("import.txt", 20000)
    local steps = 0
    repeat steps = steps + 1 until step()
    assert(steps >= 20, "steps: " .. steps)
    eq(#out.rows, 1001) eq(out.bad, 0) eq(out.why, nil)
    eq(select(2, Files.readFile("nothing.txt")), "missing")
    eq(select(2, Files.readFile("import.txt", 500)), "too long")
    game.files["SecondNature/map/cut.txt"] = '{"t":"a"}\n{"t":"b"}'
    eq(select(2, Files.readFile("cut.txt")), "cut short")
    game.files["SecondNature/map/bad.txt"] = '{"t":"a"}\nnot json\n#end'
    local rows, why, bad = Files.readFile("bad.txt")
    eq(#rows, 1) eq(why, nil) eq(bad, 1)
end)

test("Everything checks the encoded line without its newline before opening an export", function()
    wipe() Places.load()
    local members = {}
    -- Each quote takes two characters on the wire. With the query the last row is exactly 20,000, then 20,001.
    for i = 1, 100 do members[i] = { key = "item:" .. i, kind = "item", id = i, title = string.rep('"', 74) } end
    local function export(stamp)
        local clock, choose, tell, told = getTimestamp, Kit.choose, Game.tell, Game.told
        local ok, notice
        getTimestamp = function() return stamp end
        Kit.choose = function(spec) ok = spec.second.run() end
        Game.tell = function(key) notice = key end
        Game.told = Game.tell
        Game.exportPlaces()
        getTimestamp, Kit.choose, Game.tell, Game.told = clock, choose, tell, told
        return ok, notice
    end
    assert(Places.saveCollection("Test", members, string.rep("q", 49), 100))
    eq(export(1), true)
    local previous = game.files["SecondNature/map/export-1.txt"]
    eq(#game.lines("SecondNature/map/export-1.txt")[2], 20000)
    local rows, why, bad = Files.readFile("export-1.txt")
    eq(why, nil) eq(bad, 0) eq(#rows[2].members, 100)
    assert(Places.saveCollection("Test", members, string.rep("q", 50), 100))
    local opens = game.opens
    local ok, notice = export(2)
    eq(ok, false) eq(notice, "exportTooLong") eq(game.opens, opens)
    eq(game.files["SecondNature/map/export-2.txt"], nil)
    eq(export(1), false) eq(game.files["SecondNature/map/export-1.txt"], previous)
    Places.load()
    eq(#Places.collections[1].members, 100) eq(#Places.collections[1].query, 50)
end)

test("a bounded export counts the header but not the end marker against the reader's row limit", function()
    wipe()
    local rows = { { t = "secondnature.map", format = 2, preserveTiles = true }, { t = "place", name = "Here", x = 5, y = 6 } }
    eq(Files.writeFile("fits.txt", rows, 2), true)
    eq(#Files.readFile("fits.txt", 2), 2)
    local opens = game.opens
    eq(Files.writeFile("over.txt", rows, 1), false)
    eq(game.opens, opens)
end)

test("Everything refuses dropped lines and invalid records before confirmation or saving, unlike a legacy share", function()
    wipe() Places.load()
    Places.add("Home", 2, 3, 0)
    local opens = game.opens
    local function preview(header, damaged)
        game.files["SecondNature/map/import.txt"] = header .. '\n{"t":"place","name":"New","x":5,"y":6}\n' .. damaged .. '\n#end'
        local ask, tell = Kit.confirm, Kit.tell
        local asked, reason
        Kit.confirm = function(spec) asked = spec end
        Kit.tell = function(spec) reason = spec.text end
        Game.importPlaces()
        for _ = 1, 1000 do if not Work.busy("map.import") then break end Work.tick(10, 4) end
        Kit.confirm, Kit.tell = ask, tell
        eq(Work.busy("map.import"), false)
        local rows, why, bad = Files.readFile("import.txt")
        eq(why, nil)
        local plan = Places.importPlan(rows, bad)
        eq(plan.bad, 1)
        return asked, reason, plan
    end
    local full = '{"t":"secondnature.map","format":2,"preserveTiles":true}'
    for _, bad in ipairs({ "not json", '{"t":"collection","name":"C","members":[{}]}', '{"t":"folder","folder":"' .. string.rep("x", 20000) .. '"}' }) do
        local asked, reason, plan = preview(full, bad)
        eq(asked, nil) eq(reason, "UI_SecondNature_map_importInvalid")
        eq(Places.importApply(plan), false)
        eq(game.opens, opens)
    end
    Places.load()
    eq(#Places.list, 1) eq(Places.list[1].name, "Home")
    local asked, reason, plan = preview('{"t":"secondnature.map","format":1}', "not json")
    assert(asked) eq(reason, nil)
    eq(Places.importApply(plan), true)
    Places.load()
    eq(#Places.list, 2) eq(Places.list[2].name, "New")
end)

test("a dismissed preview cannot lend a current place to a later collection-only file", function()
    wipe() Places.load() Game.loaded = true
    Places.add("Garage", 50, 60, 0)
    local restore = ticking()
    local function preview(row)
        game.files["SecondNature/map/import.txt"] = '{"t":"secondnature.map","format":1}\n' .. row .. '\n#end'
        local asked, ask = nil, Kit.confirm
        Kit.confirm = function(spec) asked = spec end
        Game.importPlaces()
        for i = 1, 1000 do if asked then break end Work.tick(10, 4) end
        Kit.confirm = ask
        return assert(asked, "no preview")
    end
    -- The first file's #17 is already here; decline it. Only the second file is accepted.
    preview('{"t":"place","id":17,"name":"Garage","x":50,"y":60,"z":0}')
    local before = Places.exportRows(false)
    local second = preview('{"t":"collection","name":"Theirs","total":1,"members":[{"kind":"saved","key":"saved:17","id":17,"title":"Cabin","x":450,"y":470}]}')
    second.yes()
    for i = 1, 1000 do if not Work.busy("map.importApply") then break end Work.tick(10, 4) end
    restore() Game.loaded = false
    eq(Work.busy("map.importApply"), false)
    Places.load()
    eq(#Places.list, 1)
    local m = Places.collections[1].members[1]
    eq(m.title, "Cabin") eq(m.x, 450) eq(m.y, 470) eq(m.id, nil)
    eq(before[2].from, nil, "a preview leaves no file id on the place we export")
end)

test("an import of 10,000 rows takes many frames to read, plan and write, and is put in place once, at the end", function()
    wipe() Places.load() Game.loaded = true
    Places.add("Mine", 1, 1, 0)
    game.files["SecondNature/map/import.txt"] = importFile(10000)
    local asked = nil
    local ask = Kit.confirm
    Kit.confirm = function(spec) asked = spec end
    local restore = ticking()
    local frames = 0
    local function frame()
        frames = frames + 1
        assert(frames < 100000, "never ended")
        Work.tick(10, 4)
    end
    Game.importPlaces()
    while not asked do
        eq(#Places.list, 1, "nothing is put in place while it is read and planned")
        frame()
    end
    local reading = frames
    assert(reading >= 20, "read and planned over frames: " .. reading)
    eq(#Places.list, 1)
    asked.yes()
    local seen = {}
    while Work.busy("map.importApply") do
        seen[#seen + 1] = #Places.list
        frame()
    end
    restore()
    Kit.confirm = ask
    assert(frames - reading >= 20, "applied over frames: " .. (frames - reading))
    for _, n in ipairs(seen) do eq(n, 1, "the list is the old one until the end") end
    eq(#Places.list, 10001, "applied once")
    Places.load()
    eq(#Places.list, 10001, "and on disk")
    Game.loaded = false
end)

test("an import's plan and its writing are many steps of a hundred rows, and the places are replaced by the last", function()
    wipe() Places.load()
    Places.add("Mine", 1, 1, 0)
    game.files["SecondNature/map/import.txt"] = importFile(10000)
    local rows = Files.readFile("import.txt", 20000)
    eq(#rows, 10001)
    local plan, steps = nil, 0
    local step, out = Places.importPlanJob(rows, 0)
    repeat steps = steps + 1 until step()
    plan = out.plan
    assert(steps >= 100, "plan steps: " .. steps)
    eq(#plan.places, 10000)
    local apply, aout = Places.importApplyJob(plan)
    steps = 0
    repeat
        steps = steps + 1
        local last = apply()
        if not last then eq(#Places.list, 1, "step " .. steps) else break end
    until false
    assert(steps >= 100, "apply steps: " .. steps)
    eq(aout.ok, true) eq(#Places.list, 10001)
end)

-- Empty, longer than two full steps, and short: the member cursor restarts for every collection.
local function collectionPlan()
    local rows, members = { { t = "secondnature.map", format = 1 } }, {}
    for i = 1, 201 do
        local id, x = 10000 + i, i * 3
        rows[#rows + 1] = { t = "place", id = id, name = "Depot", x = x, y = 10, z = 0 }
        members[i] = { key = "saved:" .. id, kind = "saved", id = id, title = "Depot", x = x, y = 10 }
    end
    rows[#rows + 1] = { t = "collection", name = "A", members = {} }
    rows[#rows + 1] = { t = "collection", name = "B", members = members }
    rows[#rows + 1] = { t = "collection", name = "C", members = { members[201] } }
    return Places.importPlan(rows)
end

test("one long collection yields even on a stopped clock; all collections appear once at the end", function()
    wipe() Places.load()
    local plan = collectionPlan()
    local step, result = Places.importApplyJob(plan)
    local members, done = plan.collections[2].members, 0
    for _ = 1, 10000 do
        if step() then break end
        eq(#Places.list, 0) eq(#Places.collections, 0)
        local before = done
        while done < 201 and members[done + 1].id == done + 1 do done = done + 1 end
        assert(done - before <= 100, "members in one step: " .. (done - before))
    end
    eq(result.ok, true) eq(done, 201)
    eq(#Places.collections, 3)
    Places.load()
    eq(#Places.collections, 3) eq(#Places.collections[1].members, 0)
    eq(#Places.collections[2].members, 201)
    for i, m in ipairs(Places.collections[2].members) do eq(m.id, i) eq(m.x, i * 3) end
    eq(#Places.collections[3].members, 1) eq(Places.collections[3].members[1].id, 201)
end)

test("a clock-limited member step can be cancelled before writing or publishing anything", function()
    wipe() Places.load()
    Places.add("Home", 1, 1, 0)
    local plan, opens = collectionPlan(), game.opens
    local members = plan.collections[2].members
    local step, result = Places.importApplyJob(plan)
    local restore = ticking()
    Work.now("map.importApply", step)
    for _ = 1, 1000 do
        if members[1].id ~= 10001 then break end
        Work.tick(0, 0)
    end
    Work.cancel("map.importApply")
    restore()
    eq(members[1].id, 2) eq(members[9].id, 10009, "yield by the first clock check")
    eq(Work.busy("map.importApply"), false) eq(result.ok, false) eq(game.opens, opens)
    eq(#Places.list, 1) eq(#Places.collections, 0) eq(Places.nextId, 2)
    Places.load()
    eq(#Places.list, 1) eq(Places.list[1].name, "Home") eq(#Places.collections, 0) eq(Places.nextId, 2)
end)

test("a source is forgotten by a job: its kept copy emptied in steps, the answer told when it ends", function()
    wipe() Game.loaded = true
    Files.save("pack-x", { { t = "kept", n = 1 } })
    local done = nil
    eq(Game.forgetSource("x", function(ok) done = ok end), true, "begun")
    for _ = 1, 2000 do if done ~= nil then break end Work.tick(10, 4) end
    eq(done, true)
    eq(#(Files.load("pack-x")), 0, "its kept copy is emptied")
    Game.loaded = false
end)

T.finish()
