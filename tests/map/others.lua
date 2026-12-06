-- Other players as a source of change (RSP-05). Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/map/others.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near

local Tables = require "SecondNature/Core/Lang/Tables"
local Body = require "SecondNature/Core/Body/Body"
local Json = require "SecondNature/Core/Lang/Json"
local Memory = require "SecondNature/Core/World/Memory"
local World = require "SecondNature/Core/World/Buildings"
local Sightings = require "SecondNature/Map/Sightings"
local Journal = require "SecondNature/Map/Journal"
local Revisit = require "SecondNature/Map/Revisit"
T.quietLog()

-- The stand-ins for the game that the core's Store and the modules over it need.
T.installGame()

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for its ISUI classes.
T.S.load("core/ui/doubles.lua")
T.loadKeepingEnv("SecondNature/Map/Game")

-- Other players as a source of change (RSP-05) ------------------------------------------------------
-- Expected values from the request: in multiplayer a change between two visits while another player was
-- seen in or near that building is possibly theirs (kept out of the revisit evidence, said so); none
-- seen is "not known", never "no one"; in single player nothing changes. Cells and spans worked by hand.
local Others = require "SecondNature/Map/Others"
do
    local Watch = require "SecondNature/Map/Watch"
    local Game = require "SecondNature/Map/Game"
    local Actions = require "SecondNature/Map/UI/Actions"
    local Revisit = require "SecondNature/Map/Revisit"
    local Journal = require "SecondNature/Map/Journal"
    local saved = { isClient = isClient, getGameTime = getGameTime, instanceof = instanceof, getOnlinePlayers = getOnlinePlayers, isGamePaused = isGamePaused,
        getSandboxOptions = getSandboxOptions, getServerOptions = getServerOptions, getText = getText, getTextOrNull = getTextOrNull, fromDef = World.fromDef }
    local hour, client, online = 0, true, {}
    local function java(list) return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end
    local function building(id) return id and { getDef = function() return { id = id } end } or nil end
    local function square(x, y, b)
        local sq = { objects = {} }
        sq.getX, sq.getY, sq.getZ = function() return x end, function() return y end, function() return 0 end
        sq.getObjects = function() return java(sq.objects) end
        sq.getRoom, sq.getBuilding = function() return nil end, function() return building(b) end
        return sq
    end
    local function item(kind) return { getFullType = function() return kind end } end
    -- A crate on a square, holding the given items; `looted` is what the game would say of it.
    local function crate(sq, kinds, looted)
        local o = { classes = { IsoObject = true } }
        local c = { list = {} }
        for _, k in ipairs(kinds) do c.list[#c.list + 1] = item(k) end
        c.getType = function() return "crate" end
        c.getParent = function() return o end
        c.getContainingItem, c.getVehiclePart = function() return nil end, function() return nil end
        c.getItems = function() return java(c.list) end
        c.isExplored, c.isHasBeenLooted, c.getCustomName = function() return true end, function() return looted end, function() return nil end
        c.getContentsWeight, c.getCapacity, c.getSourceGrid = function() return 0 end, function() return 50 end, function() return nil end
        o.getContainerCount = function() return 1 end
        o.getContainerByIndex = function() return c end
        o.getSquare = function() return sq end
        o.getContainerIndex, o.getObjectIndex = function() return 0 end, function() return 0 end
        table.insert(sq.objects, o)
        return c
    end
    -- A character as the engine's list gives it.
    local function character(x, y, b, opts)
        opts = opts or {}
        local p = {}
        p.getX, p.getY = function() return x end, function() return y end
        p.isLocalPlayer = function() return opts.isLocal == true end
        p.isDead = function() return opts.dead == true end
        p.getVehicle = function() return opts.vehicle end
        p.isInvisible = function() return opts.invisible == true end
        p.isGhostMode = function() return opts.ghost == true end
        p.hidden = opts.hidden -- behind a wall or outside the facing cone: not seen by this player
        p.getSquare = function()
            local sq = square(math.floor(x), math.floor(y), b)
            sq.isCanSee = function() return opts.dark ~= true end -- the square in sight now
            return sq
        end
        return p
    end
    local me = character(100, 100, "b7", { isLocal = true })
    me.getPlayerNum = function() return 0 end
    me.checkCanSeeClient = function(_, other) return other.hidden ~= true end
    local function setup()
        isClient = function() return client end
        getGameTime = function() return { getWorldAgeHours = function() return hour end } end
        instanceof = function(o, cls) return type(o) == "table" and o.classes ~= nil and o.classes[cls] == true end
        getOnlinePlayers = function() return java(online) end
        isGamePaused = function() return false end
        getSandboxOptions = function() return { getOptionByName = function() return nil end } end
        getServerOptions = function() return { getOptionByName = function() return nil end } end
        getTextOrNull = function(k) return k end
        getText = function(k, ...) return string.gsub(k, "^UI_SecondNature_map_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
        World.fromDef = function(def) return def and { id = def.id } or nil end
        Memory.reset() Watch.reset() Journal.reset() Revisit.reset() Others.reset()
    end
    local function restore()
        for k, v in pairs(saved) do if k ~= "fromDef" then _G[k] = v end end
        World.fromDef = saved.fromDef
        Memory.reset() Watch.reset() Journal.reset() Revisit.reset() Others.reset()
    end
    local function run(name, fn)
        test(name, function()
            setup()
            local ok, why = pcall(fn)
            restore()
            if not ok then error(why, 0) end
        end)
    end
    local function has(text, part) return text ~= nil and string.find(text, part, 1, true) ~= nil end

    run("multiplayer: a container that changed while another player was near is possibly theirs, said so and kept out of the revisit evidence", function()
        client = true
        -- Two crates looked into at hour 10: one in building b7 at (100, 100), one far off in b8 at (1000, 1000).
        local near = crate(square(100, 100, "b7"), { "Base.Axe" }, false)
        local far = crate(square(1000, 1000, "b8"), { "Base.Axe" }, false)
        hour = 10
        Watch.see(near, "test", true) Watch.see(far, "test", true)
        -- Hour 11: another player stands at (105, 102), inside b7; this client's own player is in the list too.
        hour = 11
        online = { me, character(105, 102, "b7") }
        Game.others(Body.of(me))
        -- Hour 12: both crates gained nails.
        hour = 12
        online = {}
        near.list[#near.list + 1] = item("Base.Nails")
        far.list[#far.list + 1] = item("Base.Nails")
        local rNear, cNear = Watch.see(near, "test", true)
        local rFar, cFar = Watch.see(far, "test", true)
        eq(cNear.others, "seen", "another player was in that building between hour 10 and hour 12")
        eq(cFar.others, "unseen", "none seen near the far one: not known, not no one")
        -- The journal says so, and never that the game restocked it.
        eq(#Journal.entries, 2)
        local eNear, eFar = Journal.entries[1], Journal.entries[2]
        eq(eNear.others, "seen") eq(eFar.others, "unseen")
        local wNear, wFar = Actions.journalWhat(eNear) .. Actions.journalOthers(eNear), Actions.journalWhat(eFar) .. Actions.journalOthers(eFar)
        eq(Actions.journalOthers(eNear), "journalOthersSeen()") assert(has(wNear, "journalCounts(1,0)"), wNear)
        eq(Actions.journalOthers(eFar), "journalOthersUnseen()")
        assert(not has(wNear, "restock") and not has(wFar, "restock"), "not said as restocking")
        assert(has(Actions.changeText(rNear), "changeOthers"), "the container's own change says possibly another player")
        assert(not has(Actions.changeText(rFar), "changeOthers"))
        -- Revisit evidence: only the far one counts (one outcome, new contents found); the near one is in no group.
        local outcomes, groups = 0, 0
        for _, g in pairs(Revisit.groups) do groups = groups + 1 outcomes = outcomes + g.s + g.f end
        eq(groups, 1) eq(outcomes, 1, "the pair with another player near is neither counted nor pooled")
        eq(Revisit.hypo.n, 1, "and not weighed against the respawn interval: only the far pair was")
        -- Saved and read back, the entries still say it.
        Journal.load(Json.decode(Json.encode(Journal.rows())))
        eq(Journal.entries[1].others, "seen") eq(Journal.entries[2].others, "unseen")
    end)

    run("multiplayer: a revisit with nothing new while another player was near is not counted either", function()
        client = true
        local c = crate(square(100, 100, "b7"), { "Base.Axe" }, false)
        hour = 10 Watch.see(c, "test", true)
        hour = 10.5 online = { character(90, 110, nil) } Game.others(Body.of(me))
        hour = 12 online = {}
        local _, change = Watch.see(c, "test", true)
        eq(change, nil, "nothing changed")
        eq(Tables.count(Revisit.groups), 0, "another player 10 tiles off could have taken new loot first")
        eq(#Journal.entries, 0)
    end)

    run("multiplayer: the container says when another player was near since the last look, and nothing when none was seen", function()
        client = true
        local c = crate(square(100, 100, "b7"), { "Base.Axe" }, false)
        hour = 10 local r = Watch.see(c, "test", true)
        hour = 11
        local before = Actions.othersSince(r)
        eq(before, nil, "none seen: nothing said either way")
        online = { character(101, 101, "b7") } Game.others(Body.of(me))
        hour = 12
        local after = Actions.othersSince(r)
        assert(has(after, "revisitOthers"), after)
    end)

    run("single player: nothing is noted of other players and nothing changes in the journal or the revisits", function()
        client = false
        -- Looted is known in single player: the game says this crate was taken from.
        local c = crate(square(100, 100, "b7"), { "Base.Axe" }, true)
        hour = 10 Watch.see(c, "test", true)
        hour = 11 online = { me, character(101, 101, "b7") } Game.others(Body.of(me))
        eq(Others.size(), 0, "nothing read in single player")
        hour = 12
        c.list[#c.list + 1] = item("Base.Nails")
        local r, change = Watch.see(c, "test", true)
        eq(change.others, nil)
        eq(Journal.entries[1].others, nil)
        eq(Actions.journalWhat(Journal.entries[1]), "journalCounts(1,0)", "as before")
        -- A gap of a session keeps its words; one from a file older than the container memory has its own.
        eq(Actions.journalWhat({ kind = "gap", why = "unrecorded" }), "journalGapUnrecorded()")
        eq(Actions.journalWhat({ kind = "gap", why = "unrecorded", cause = "unsaved" }), "journalGapUnsaved()")
        eq(Actions.journalWhat({ kind = "gap", why = "unsaved" }), "journalGapUnsaved()")
        eq(Actions.journalOthers(Journal.entries[1]), nil, "no word about other players")
        eq(Actions.changeText(r), "changeAdded(1)")
        eq(Actions.othersSince(r), nil, "and the container says nothing of other players")
        local outcomes = 0
        for _, g in pairs(Revisit.groups) do outcomes = outcomes + g.s + g.f end
        eq(outcomes, 1, "counted as before")
        eq(Others.dirty, false, "no file of other players is written in single player")
    end)

    run("only other players on foot and alive are noted; this client's own players are not others", function()
        client = true
        hour = 5
        online = { me, character(10, 10, nil, { isLocal = true }), character(200, 200, nil, { dead = true }),
            character(300, 300, nil, { vehicle = {} }), character(40, 40, "b3"), character(500, 520, nil),
            -- Players this one cannot see, as the map's fog has it: none of them is noted.
            character(600, 600, nil, { dark = true }), character(700, 700, nil, { hidden = true }),
            character(800, 800, nil, { invisible = true }), character(900, 900, nil, { ghost = true }) }
        Game.others(Body.of(me))
        -- (40, 40) is cell 2,2 and building b3; (500, 520) is cell 31,32. Nothing else.
        eq(Others.size(), 3, "not the one on a square out of sight, behind a wall or out of the cone, invisible or in ghost mode")
        assert(Others.fine.places["c2,2"] and Others.fine.places["bb3"] and Others.fine.places["c31,32"], "the cells and the building")
        eq(Others.fine.places["c0,0"], nil, "a second local player (split screen) is not another player")
        eq(Others.fine.places["c12,12"], nil, "dead") eq(Others.fine.places["c18,18"], nil, "in a vehicle")
        -- Paused, or memory switched off: nothing read.
        Others.reset() isGamePaused = function() return true end Game.others(Body.of(me)) eq(Others.size(), 0)
    end)

    run("a crash after the journal and revisits were written but before the container memory: what is found again is not entered or counted twice", function()
        client = false
        local c = crate(square(100, 100, "b7"), { "Base.Axe" }, true)
        hour = 10 Watch.see(c, "test", true)
        hour = 40 c.list[#c.list + 1] = item("Base.Nails")
        local _, change = Watch.see(c, "test", true)
        assert(change, "a change from the baseline of hour 10")
        local function outcomes() local n = 0 for _, g in pairs(Revisit.groups) do n = n + g.s + g.f end return n end
        eq(#Journal.entries, 1) eq(outcomes(), 1)
        -- On disk: the journal and revisits as of hour 40, the container memory as of hour 10.
        local journal, revisit = Json.decode(Json.encode(Journal.rows())), Json.decode(Json.encode(Revisit.rows()))
        Memory.reset() Watch.reset() Journal.reset() Revisit.reset()
        c.list = { item("Base.Axe") } hour = 10 Watch.see(c, "test", true)
        Journal.load(journal) Revisit.load(revisit)
        -- The player comes back the next day and finds the same.
        hour = 50 c.list = { item("Base.Axe"), item("Base.Nails") }
        Watch.see(c, "test", true)
        eq(#Journal.entries, 1, "one entry for the one change") eq(Journal.entries[1].since, 10) eq(Journal.entries[1].at, 40)
        eq(outcomes(), 1, "one revisit counted")
    end)
end

test("other players: a place keeps spans of when someone was seen, merged within a quarter hour; near is within 24 tiles or the same building", function()
    Others.reset()
    eq(Others.saw(100, 100, nil, 10), 1) eq(Others.saw(101, 100, nil, 10.2), 0, "same cell 6,6, 0.2 h later: the same span")
    local s = Others.fine.places["c6,6"]
    eq(s[1], 10) eq(s[2], 10.2)
    eq(Others.saw(100, 100, nil, 10.5), 1, "0.3 h after the last: a span of its own")
    eq(#s, 4)
    -- The player was in cell 6 (x 96 to 111). A container at (120, 100) reaches x 96 to 144, cells 6 to 9:
    -- near. One at (140, 100) reaches 116 to 164, cells 7 to 10: not (the player was 40 tiles off).
    eq((Others.near(120, 100, nil, 9, 11)), "seen")
    eq((Others.near(140, 100, nil, 9, 11)), "unseen")
    -- The interval has to touch a span: seen at 10.2 counts for an interval starting at 10.2, not at 10.21.
    local state, at = Others.near(100, 100, nil, 10.2, 10.4)
    eq(state, "seen") eq(at, 10.2)
    eq((Others.near(100, 100, nil, 10.21, 10.4)), "unseen")
    -- 17 tiles east of a container at the far edge of its cell is near: (127, 100) reaches 151, cell 9 holds 144.
    Others.reset() Others.saw(144, 100, nil, 1)
    eq((Others.near(127, 100, nil, 0, 2)), "seen")
    -- A big building is one place however far its rooms are apart.
    Others.saw(300, 300, "b9", 20)
    eq((Others.near(1000, 1000, "b9", 19, 21)), "seen")
    eq((Others.near(1000, 1000, "b8", 19, 21)), "unseen")
    eq((Others.near(100, 100, nil, nil, 21)), "unseen", "an interval that is not known is not cleared")
    Others.reset()
end)

test("other players: what has to go is kept as let go, near where it was, and never turns into seen", function()
    Others.reset()
    -- Sightings in one cell at hours 1, 5, 6, 20, 40, 60, 80, 100 and 120: nine spans, one more than kept.
    for _, h in ipairs({ 1, 5, 6, 20, 40, 60, 80, 100, 120 }) do Others.saw(0, 0, nil, h) end
    eq(#Others.fine.places["c0,0"], 16, "eight spans kept")
    eq((Others.near(0, 0, nil, 5.4, 5.6)), "unseen", "nothing was seen between 5.4 and 5.6, and nothing says it was")
    eq((Others.near(0, 0, nil, 0.5, 1.5)), "lost", "the span at hour 1 was let go: not known")
    eq((Others.near(0, 0, nil, 4.5, 5.5)), "seen")
    -- Past the most places, the one seen longest ago goes, to its region of 128 tiles.
    local most, regions = Others.MOST, Others.MOST_REGIONS
    Others.MOST = 2
    Others.reset()
    Others.saw(0, 0, nil, 1) Others.saw(1000, 0, nil, 2)
    -- The first seen again (a new span at hour 3): it is no longer the one seen longest ago.
    Others.saw(0, 0, nil, 3)
    Others.saw(2000, 0, nil, 4)
    eq(Others.size(), 2) assert(Others.fine.places["c0,0"], "renewed, kept") eq(Others.fine.places["c62,0"], nil, "seen last at hour 2: let go")
    eq((Others.near(1000, 0, nil, 1.5, 2.5)), "lost", "where it was")
    eq((Others.near(5000, 5000, nil, 1.5, 2.5)), "unseen", "far from it nothing is affected")
    eq((Others.near(1000, 0, nil, 2.5, 3.5)), "unseen", "nor a later interval")
    -- Renewed after the other, then again: A at 1, B at 2, B at 3, A at 4, then C at 5. B (last seen at 3)
    -- is the one seen longest ago, not A (at 4).
    Others.reset()
    Others.saw(0, 0, nil, 1) Others.saw(1000, 0, nil, 2) Others.saw(1000, 0, nil, 3) Others.saw(0, 0, nil, 4) Others.saw(2000, 0, nil, 5)
    assert(Others.fine.places["c0,0"], "A, seen at 4, kept") eq(Others.fine.places["c62,0"], nil, "B, seen at 3, let go")
    -- A building place let go is let go for the whole building: a container in it 300 tiles from where the
    -- player stood. Building "big" at (0, 0), hour 1 (two places: the cell and the building); two more places push both out.
    Others.reset()
    Others.saw(0, 0, "big", 1)
    eq((Others.near(300, 0, "big", 0.5, 1.5)), "seen")
    Others.saw(5000, 5000, nil, 2) Others.saw(6000, 6000, nil, 3)
    eq(Others.fine.places["bbig"], nil, "let go")
    eq((Others.near(300, 0, "big", 0.5, 1.5)), "lost", "still not known, not none seen")
    eq((Others.near(300, 0, "other", 0.5, 1.5)), "unseen", "another building 300 tiles off is not affected")
    -- Regions past their most go to wide areas of 1024 tiles, and those past theirs to the whole world. With one
    -- place, one region and one wide area kept, places at x 0, 1000, 2000, 3000, 4000 at hours 1 to 5:
    -- hour 1 goes to region 0,0, then to wide 0,0; hour 2 to region 7,0, then wide 0,0; hour 3 to region 15,0,
    -- then wide 1,0, which pushes wide 0,0 (hours 1 and 2) out to the whole world.
    Others.MOST, Others.MOST_REGIONS = 1, 1
    Others.reset()
    for h = 1, 5 do Others.saw((h - 1) * 1000, 0, nil, h) end
    eq((Others.near(0, 0, nil, 0.5, 1.5)), "lost", "in its wide area")
    eq((Others.near(9000, 9000, nil, 0.5, 1.5)), "unseen", "with room for wide areas, far away is not affected")
    local wide = Others.MOST_WIDE
    Others.MOST_WIDE = 1
    Others.reset()
    for h = 1, 5 do Others.saw((h - 1) * 1000, 0, nil, h) end
    eq((Others.near(9000, 9000, nil, 0.5, 1.5)), "lost", "past every limit: not known anywhere for that time")
    eq((Others.near(9000, 9000, nil, 2.5, 3.5)), "unseen", "hour 3 is still in wide area 1,0, far from here")
    eq((Others.near(2000, 0, nil, 2.5, 3.5)), "lost")
    Others.MOST, Others.MOST_REGIONS, Others.MOST_WIDE = most, regions, wide
    Others.reset()
end)

test("other players: kept with the world, in steps as in one go, read back the same; damaged rows are set aside", function()
    local most, rowsStep = Others.MOST, Others.ROWS_STEP
    Others.MOST = 2
    Others.reset()
    Others.saw(0, 0, "b1", 1) Others.saw(1000, 0, nil, 2) Others.saw(2000, 0, nil, 3)
    local rows = Json.decode(Json.encode(Others.rows()))
    local step, out = Others.rowsJob()
    while not step() do end
    eq(#out.rows, #rows, "the same rows")
    Others.reset() Others.load(rows)
    eq(Others.dirty, false, "what was just read is not to be written again")
    eq((Others.near(2000, 0, nil, 2.5, 3.5)), "seen") eq((Others.near(1000, 0, nil, 1.5, 2.5)), "seen")
    -- The cell and building seen at hour 1 were let go before the save, and are still let go after.
    eq((Others.near(0, 0, nil, 0.5, 1.5)), "lost")
    eq((Others.near(0, 0, "b1", 0.5, 1.5)), "lost")
    -- Let go while the job runs: two places, a row a step; after the keys and one row, a third place pushes
    -- the one seen at hour 1 out. Read back, hour 1 is seen or let go there, never none seen.
    Others.ROWS_STEP = 1
    Others.reset()
    Others.saw(0, 0, nil, 1) Others.saw(1000, 0, nil, 2)
    step, out = Others.rowsJob()
    step() step()
    Others.saw(2000, 0, nil, 3)
    while not step() do end
    Others.reset() Others.load(Json.decode(Json.encode(out.rows)))
    assert(Others.near(0, 0, nil, 0.5, 1.5) ~= "unseen", "what was seen at hour 1 is not lost by the save")
    Others.ROWS_STEP = rowsStep
    -- The same place twice (a file edited by hand): both are read.
    Others.MOST = most
    Others.load({ { t = "place", k = "c5,5", s = { 1, 2 }, l = "r0,0", w = "w0,0" }, { t = "place", k = "c5,5", s = { 7, 8 }, l = "r0,0", w = "w0,0" } })
    eq((Others.near(80, 80, nil, 1, 1.5)), "seen") eq((Others.near(80, 80, nil, 7.5, 9)), "seen")
    local function place(k, s, l, w) return { t = "place", k = k, s = s, l = l, w = w } end
    for _, bad in ipairs({ place("c1,1", { 1 }, "r0,0", "w0,0"), place("c1,1", { 3, 2 }, "r0,0", "w0,0"), place("x", { 1, 2 }, "r0,0", "w0,0"),
        place("c1,1", { 1, 2 }, nil, "w0,0"), place("c1,1", { 1, 2 }, "r0,0", nil), place("c1,1", { 1, "2" }, "r0,0", "w0,0"),
        place("c1,1", { 1, 2 }, "bhouse", "w0,0"), place("bhouse", { 1, 2 }, "r0,0", "w0,0"), place("bhouse", { 1, 2 }, "bshed", "w0,0"),
        { t = "region", k = "c1,1", s = { 1, 2 }, w = "w0,0" }, { t = "region", k = "r1,1", s = { 1, 2 } }, { t = "wide", k = "r1,1", s = { 1, 2 } }, { t = "gaps", s = {} },
        -- Nine spans, past the eight kept.
        place("c1,1", { 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9 }, "r0,0", "w0,0") }) do
        eq(Others.accept(bad), nil, Json.encode(bad))
    end
    assert(Others.accept(place("bsome building", { 1, 2 }, "bsome building", "w-1,3")), "a building id is any text")
    assert(Others.accept({ t = "region", k = "bsome building", s = { 1, 2 }, w = "w0,0" }), "what was let go of a building")
    Others.reset()
end)

test("journal: what an entry says of other players is kept, and one it does not know is set aside", function()
    local Journal = require "SecondNature/Map/Journal"
    Journal.reset()
    local rec = { key = "1,1,0:crate:0", x = 1, y = 1, z = 0, type = "crate" }
    Journal.add(rec, { at = 5, since = 1, added = { ["Base.Axe"] = 1 }, removed = {}, others = "lost" }, 5, nil)
    eq(Journal.entries[1].others, "lost")
    local rows = Journal.rows()
    eq(Journal.accept(rows[1]), rows[1])
    rows[1].others = "maybe"
    eq(Journal.accept(rows[1]), nil, "a row from something newer is set aside, not read as saying nothing")
    Journal.reset()
end)

test("other players: a saved span ending exactly at the saved-data limit sets its place aside", function()
    Others.reset()
    Others.load({ { t = "place", k = "c0,0", l = "r0,0", w = "w0,0", s = { 1, 1e12 } } })
    eq(Others.fine.places["c0,0"], nil, "a span at 1e12")
    Others.reset()
    Others.load({ { t = "place", k = "c0,0", l = "r0,0", w = "w0,0", s = { 1, 999999999999 } } })
    eq(Others.fine.places["c0,0"] ~= nil, true, "one just inside")
end)

T.finish()
