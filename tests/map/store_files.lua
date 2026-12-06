-- What Map keeps in files, through Map/Files over the core Store (two checked copies, the damaged set aside, the newer-format
-- guard and the world's key are the core's: tests/core/data/store.lua, owner.lua): that each module's rows come back from a
-- save and a load, that a torn or unwritable save leaves what was there, and that the saved places, settings, exports and imports
-- are read the way Map needs. Expected values are worked out by hand from the request or from the game's own rules, never
-- from the code under test.
--   lua5.1 tests/map/store_files.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
T.quietLog()
-- Options reach the game's Mod Options page through the core's Settings, and the windows' modules ask for ISUI.
T.S.load("core/ui/doubles.lua")

-- The stand-ins for the game the core Store and the modules over it need.
local worldName = "Test"
local game = T.installGame({ worldName = function() return worldName end })
local P = T.S.load("core/data/pzapi.lua")
P.install(game)
-- The world's key is the core's to settle (tests/core/data/owner.lua); here it is the name given.
local Owner = require "SecondNature/Core/Data/Owner"
Owner.world = function() return "sp-" .. worldName end

local Json = require "SecondNature/Core/Lang/Json"
local Files = require "SecondNature/Map/Files"
local Memory = require "SecondNature/Core/World/Memory"
local Search = require "SecondNature/Map/Search"
local Places = require "SecondNature/Map/Places"
local Picked = require "SecondNature/Map/Picked"
local Options = require "SecondNature/Map/Options"
local Store = require "SecondNature/Core/Data/Store"

local index = T.index

local function titles(text)
    local out = {}
    for _, r in ipairs((Search.run(text, 0, 0, 20))) do out[#out + 1] = r.title end
    return out
end
-- The disk's name of one copy (a or b) of a file of the world.
local function copyPath(name, which) return Store.root .. Files.path(name) .. "." .. which .. ".txt" end
local function fresh() game.files = {} end

-- Files --------------------------------------------------------------------------
test("a save cut short falls back to the other copy", function()
    fresh()
    eq(Files.save("places", { { name = "one" } }), true)
    eq(Files.save("places", { { name = "one" }, { name = "two" } }), true)
    -- The newest copy is the one written last (b); a crash in its write leaves its start.
    game.files[copyPath("places", "b")] = game.files[copyPath("places", "b")]:sub(1, 20)
    local rows, damaged = Files.load("places")
    eq(#rows, 1) eq(rows[1].name, "one") eq(damaged, true, "the torn copy is said")
end)
test("saving again after a cut-off save never risks the only good copy", function()
    local realWriter = getFileWriter
    local cut = nil -- characters that still reach the disk
    getFileWriter = function(path)
        game.files[path] = ""
        return { write = function(_, s)
            if cut then s = s:sub(1, cut) cut = cut - #s end
            game.files[path] = game.files[path] .. s
        end, close = function() end }
    end
    for first = 0, 60, 3 do
        for second = 0, 60, 3 do
            fresh() cut = nil
            Files.save("places", { { name = "kept" } })
            cut = first Files.save("places", { { name = "kept" }, { name = "b" } })
            -- The game is restarted, and the next save is cut off as well.
            cut = nil Files.load("places")
            cut = second Files.save("places", { { name = "kept" }, { name = "c" } })
            cut = nil
            local rows = Files.load("places")
            eq(rows and rows[1] and rows[1].name, "kept", "cut at " .. first .. " then " .. second)
        end
    end
    getFileWriter = realWriter
end)
test("a save that cannot be written stays pending and keeps the old copy", function()
    fresh() Memory.reset()
    Memory.observe({ key = "k", x = 1, y = 1, z = 0, type = "crate", items = { Axe = 1 }, count = 1, at = 1 }, true) Memory.save()
    Memory.observe({ key = "k", x = 1, y = 1, z = 0, type = "crate", items = { Axe = 2 }, count = 2, at = 2 }, true)
    local realWriter = getFileWriter
    -- A full disk: the writer says nothing and nothing is kept.
    getFileWriter = function() return { write = function() end, close = function() end } end
    local ok, why = pcall(function()
        Memory.save()
        eq(Memory.dirtyCells["0_0"], true, "still to write")
        getFileWriter = function() return nil end
        Memory.save()
        eq(Memory.dirtyCells["0_0"], true, "still to write")
    end)
    getFileWriter = realWriter
    assert(ok, why)
    eq(Files.load("seen-0_0")[1].count, 1, "old copy intact")
    Memory.save() eq(Files.load("seen-0_0")[1].count, 2, "written once possible")
    eq(Memory.dirtyCells["0_0"], nil)
end)

-- Every module's rows ------------------------------------------------------------------
-- A module's rows saved and read back the way a load does (the module's own accept), then given to the module again: the same
-- rows come out. Rows are compared as their text, in order.
local function texts(rows)
    local out = {}
    for i, row in ipairs(rows) do out[i] = Json.encode(row) end
    table.sort(out)
    return out
end
local function survives(name, module, what)
    local before = module.rows()
    assert(#before > 0, what .. ": nothing to save")
    eq(Files.save(name, before), true, what .. ": saved")
    local back, damaged = Files.load(name, module.accept)
    eq(damaged, false, what .. ": nothing set aside")
    eq(#back, #before, what .. ": every row is read back")
    module.load(back)
    local want, got = texts(before), texts(module.rows())
    eq(#got, #want, what .. ": rows after the load")
    for i = 1, #want do eq(got[i], want[i], what .. ": row " .. i) end
end

test("the watch list, the sightings and the ways in survive a save and a load through Files", function()
    fresh()
    local Watched, Sightings, Access = require "SecondNature/Map/Watched", require "SecondNature/Map/Sightings", require "SecondNature/Map/Access"
    Watched.reset()
    eq(Watched.add("Base.Hammer", 12.5), true) eq(Watched.add("Base.Nails", 13), true)
    survives("watched", Watched, "watched")
    eq(#Watched.entries(), 2) eq(Watched.entries()[1].id, "Base.Hammer") eq(Watched.entries()[1].at, 12.5)
    Sightings.reset()
    Sightings.see({ 10, 10, 12, 12, 700, 20 }, 50)
    survives("sightings", Sightings, "sightings")
    eq(Sightings.count, 2, "two areas, 300 tiles a side")
    Access.reset()
    Access.see("100,200,110,210", { { x = 103, y = 200, z = 0, edge = "N", code = "C" }, { x = 100, y = 205, z = 0, edge = "W", code = "b" } }, 5)
    survives("access", Access, "access")
    eq(#Access.ways("100,200,110,210"), 2)
end)

test("the travel statistics survive a save and a load through Files", function()
    fresh()
    local Travel = require "SecondNature/Map/Travel"
    Travel.load({})
    Travel.fuel["Van|towing:0"] = { n = 3, mean = 0.5, m2 = 0.125 }
    Travel.offs["Main St"] = { n = 2, x = 40, y = 50 }
    survives("travel", Travel, "travel")
    eq(Travel.fuel["Van|towing:0"].n, 3) eq(Travel.fuel["Van|towing:0"].mean, 0.5) eq(Travel.offs["Main St"].x, 40)
    Travel.Road.load({})
    Travel.addLeg(100, 120, "trip-1")
    Travel.addLeg(100, 90, "trip-1")
    Travel.finishTrip()
    Travel.addLeg(50, 60, "trip-2")
    survives("roadtravel", Travel.Road, "roadtravel")
    eq(Travel.eta.n, 1, "one trip is one sample") eq(Travel.pending.trip, "trip-2")
    T.near(Travel.eta.mean, math.log(210 / 200), 1e-7, "the log of what the trip took against what it was expected to (the file keeps eight decimals)")
end)

test("the sources of the packs survive a save and a load through Files", function()
    fresh()
    local Packs = require "SecondNature/Map/Packs"
    Packs.applySettings({ { id = "pack.a", off = true, mod = "ModA", firstVersion = 3 }, { id = "pack.b", mod = "ModB", read = 5 }, { first = "name", ids = { "pack.b", "pack.a" } } })
    Packs.providers["pack.a"], Packs.providers["pack.b"] = { mod = "ModA" }, { mod = "ModB" }
    Packs.list = { "pack.a", "pack.b" }
    local rows = Packs.settingsRows()
    eq(#rows, 3)
    eq(Files.save("sources", rows), true)
    local back, damaged = Files.load("sources", Packs.acceptSetting)
    eq(damaged, false) eq(#back, 3)
    Packs.applySettings(back)
    eq(Packs.settings.off["pack.a"], true) eq(Packs.settings.off["pack.b"], nil) eq(Packs.ledger["pack.b"].read, 5)
    eq(table.concat(Packs.settings.first.name, ","), "pack.b,pack.a", "which comes first is kept in order")
    Packs.list, Packs.providers = {}, {}
end)

test("a row that makes no sense is counted as damaged, and the rest of the file still loads", function()
    fresh()
    local Watched = require "SecondNature/Map/Watched"
    Watched.reset()
    Watched.add("Base.Hammer", 1) Watched.add("Base.Nails", 2)
    local rows = Watched.rows()
    rows[#rows + 1] = { t = "item", id = "not an item id", at = 3 }
    eq(Files.save("watched", rows), true)
    local back, damaged = Files.load("watched", Watched.accept)
    eq(#back, 2, "the two good rows") eq(damaged, true, "and the third is said") eq(back[2].id, "Base.Nails")
    Watched.load(back)
    eq(#Watched.entries(), 2)
end)

-- Saved places ---------------------------------------------------------------------------
test("saved places keep notes, tags, folders and floors, and are found by them", function()
    index() fresh() Places.load()
    local p = Places.add("Main base", 10, 10, 0)
    Places.change(p, "note", "Generator in the shed") Places.change(p, "tags", Places.tagsFrom(" Base, food ,base,  ")) Places.change(p, "folder", "Homes") Places.change(p, "z", 1)
    eq(table.concat(p.tags, ","), "base,food", "lower case, trimmed, each once")
    Places.load() local q = Places.list[1]
    eq(q.note, "Generator in the shed") eq(q.folder, "Homes") eq(q.z, 1) eq(#q.tags, 2)
    eq(titles("tag:food")[1], "Main base") eq(titles("folder:homes")[1], "Main base") eq(titles("generator")[1], "Main base")
    eq(Search.run("generator", 0, 0, 5)[1].why[1], "note=generator")
    Places.setFolderShown("Homes", false) eq(Places.shown(q), false) Places.load() eq(Places.shown(Places.list[1]), false, "remembered")
    Places.setFolderShown("Homes", true) Places.change(Places.list[1], "hidden", true) eq(Places.shown(Places.list[1]), false)
    Places.setFolderShown("Homes", false) Places.change(Places.list[1], "folder", nil)
    eq(Places.hiddenFolders.Homes, nil, "an emptied folder is not kept hidden for the next one of that name")
end)
test("a saved place that makes no sense is left out; one with a bad extra keeps the rest", function()
    eq(Places.aPlace({ name = "x" }), nil) eq(Places.aPlace({ name = "", x = 1, y = 1 }), nil) eq(Places.aPlace({ name = "x", x = -5, y = 1 }), nil)
    local p = Places.aPlace({ name = string.rep("n", 300), x = 1, y = 2, z = 99, tags = { "a", 7, "b" }, note = 5, folder = "" })
    eq(#p.name, 200) eq(p.z, nil, "a floor that makes no sense is not known, not the ground floor") eq(table.concat(p.tags, ","), "a,b") eq(p.note, nil) eq(p.folder, nil)
    local q = Places.aPlace({ name = "x", x = 1, y = 1, z = 4.5, tags = { "Food", " " }, icon = "../../../../x", extra = string.rep("y", 1000) })
    eq(q.z, 4) eq(table.concat(q.tags, ","), "food") eq(q.icon, "map_star") eq(q.extra, nil, "nothing that a saved place does not have")
    local r = Places.aRoute({ name = "R", stops = { { id = 3, name = "s", x = 1, y = 1 } } })
    eq(r.objective, "fast") eq(r.nextId, 4) eq(#r.vias, 0)
end)
test("a places file torn in its newest copy is read from the older copy, and the next save writes the whole", function()
    index() fresh() Places.load()
    Places.add("One", 10, 10, 0) Places.add("Two", 20, 20, 0)
    -- The end of the newest copy is lost (a crash in its write): the older copy (one place) is read.
    local newest = copyPath("places", "b")
    local text = game.files[newest]
    assert(text, "two saves wrote two copies")
    game.files[newest] = text:sub(1, #text - 12)
    Places.load()
    eq(#Places.list, 1) eq(Places.list[1].name, "One")
    Places.add("Three", 30, 30, 0)
    Places.load()
    eq(#Places.list, 2) eq(Places.list[2].name, "Three")
end)
test("an export can be imported elsewhere, says what it adds, and adds nothing twice", function()
    index() fresh() Places.load()
    Places.add("Stash", 10, 10, 0) Places.saveRoute("Run", { stops = { { id = 1, name = "Stash", x = 10, y = 10 } }, vias = {}, avoid = {} })
    Places.saveCollection("Tools", { { key = "item:Hammer", kind = "item", id = "Hammer", title = "Hammer" } })
    eq(Files.writeFile("export.txt", Places.exportRows()), true)
    worldName = "Other"
    game.files["SecondNature/map/import.txt"] = string.gsub(game.files["SecondNature/map/export.txt"], "#end$", '{"t":"place","name":"broken"}\n#end')
    Places.load() eq(#Places.list, 0)
    local plan = Places.importPlan((Files.readFile("import.txt")))
    eq(#plan.places, 1) eq(#plan.routes, 1) eq(#plan.collections, 1) eq(plan.bad, 1)
    eq(Files.writeFile("export.txt", {}), false, "an export is never written over")
    Places.importApply(plan) Places.load()
    eq(#Places.list, 1) eq(#Places.routes, 1) eq(#Places.collections, 1)
    plan = Places.importPlan((Files.readFile("import.txt"))) eq(plan.already, 3) eq(#plan.places, 0, "nothing twice")
    eq(Places.importPlan({ { name = "x" } }).notOurs, true) eq(Places.importPlan({ { t = "secondnature.map", format = 2 } }).newer, true)
    game.files["SecondNature/map/cut.txt"] = '{"t":"secondnature.map","format":1}\n{"t":"place","name":"a","x":1,"y":1}'
    eq(select(2, Files.readFile("cut.txt")), "cut short", "a file without its end is not used")
    worldName = "Test"
end)
test("an imported collection points at the imported places, under their new ids", function()
    index() fresh() worldName = "One" Places.load()
    local p = Places.add("Stash", 10, 10, 0)
    Places.saveCollection("Mine", { Picked.entry({ kind = "saved", title = "Stash", place = p, x = 10, y = 10 }) })
    Files.writeFile("export.txt", Places.exportRows(true))
    worldName = "Two" Places.load()
    Places.add("Other", 50, 50, 0) Places.add("Another", 60, 60, 0)
    game.files["SecondNature/map/import.txt"] = game.files["SecondNature/map/export.txt"]
    Places.importApply(Places.importPlan((Files.readFile("import.txt"))))
    local member = Places.collections[1].members[1]
    local stash = Places.list[3]
    eq(stash.name, "Stash") eq(member.id, stash.id) eq(member.key, "saved:" .. tostring(stash.id))
    worldName = "Test"
end)
test("a plain export leaves out notes, tags, folders, hidden places and searches", function()
    index() fresh() Places.load()
    local a = Places.add("Open", 1, 1) Places.change(a, "note", "secret") Places.change(a, "tags", { "x" })
    local b = Places.add("Hidden", 2, 2) Places.change(b, "hidden", true)
    Places.saveCollection("C", { Picked.entry({ kind = "saved", title = "Hidden", place = b, x = 2, y = 2 }) }, "secret query")
    local rows = Places.exportRows(false)
    local text = Json.encode(rows)
    eq(string.find(text, "secret", 1, true), nil) eq(string.find(text, "Hidden", 1, true), nil, "neither the place nor its pick")
    assert(string.find(Json.encode(Places.exportRows(true)), "secret", 1, true), "everything means everything")
end)
test("a plain export leaves out a route's tags and the ids that hold when it was made", function()
    index() fresh() Places.load()
    Places.saveRoute("Run", { stops = { { id = 1, name = "Depot", x = 10, y = 20 } }, vias = {}, avoid = {}, trip = "1700000000123-1-42", from = "1700000000000-1-7" })
    eq(Places.tagRoute("Run", { "private" }), true)
    local function route(full)
        for _, r in ipairs(Places.exportRows(full)) do if r.t == "route" then return r end end
    end
    local plain = route(false)
    eq(plain.name, "Run") eq(plain.stops[1].name, "Depot") eq(plain.stops[1].x, 10) eq(plain.stops[1].y, 20)
    eq(plain.tags, nil) eq(plain.rid, nil) eq(plain.trip, nil) eq(plain.from, nil)
    local full = route(true)
    eq(full.tags[1], "private", "everything means everything") eq(full.trip, "1700000000123-1-42") assert(full.rid, "the saving's id")
    -- A plain export still imports as a route.
    eq(Files.writeFile("plain.txt", Places.exportRows(false)), true)
    local written = game.files["SecondNature/map/plain.txt"]
    fresh() Places.load()
    game.files["SecondNature/map/import.txt"] = written
    local rows = Files.readFile("import.txt")
    local plan = Places.importPlan(rows)
    eq(#plan.routes, 1) eq(plan.routes[1].stops[1].name, "Depot")
end)

-- Settings ---------------------------------------------------------------------------------
test("a setting is this world's value, else the page's, else its default; bad values are refused", function()
    fresh() Options.world = {} Options.worldLoaded = true
    eq(Options.get("arrive"), 15) eq(Options.source("arrive"), "default")
    eq(Options.set("arrive", 30, "world"), true) eq(Options.get("arrive"), 30) eq(Options.source("arrive"), "world")
    eq(Options.set("arrive", 31, "world"), false, "between the steps") eq(Options.set("arrive", 99, "world"), false, "past the end")
    eq(Options.set("delay", 200, "world"), true) eq(Options.world.delay, nil, "a setting for every world is never kept for one")
    Options.loadWorld() eq(Options.get("arrive"), 30, "kept with the world")
    game.files[copyPath("settings", "a")] = nil game.files[copyPath("settings", "b")] = nil
    Files.save("settings", { { id = "arrive", value = "x" }, { id = "nope", value = 1 }, { id = "voice", value = false } })
    Options.loadWorld() eq(Options.get("arrive"), 15, "a bad value is ignored") eq(Options.get("voice"), false)
    Options.reset("voice") eq(Options.get("voice"), true) eq(Options.source("voice"), "world", "a value kept for this world is reset for this world only")
    eq(Options.unsetWorld("voice"), true) eq(Options.source("voice"), "default", "and it can follow the shared value again")
    Options.world = {}
end)
test("every default is a value its setting can hold, so each can be reset", function()
    for _, s in ipairs(Options.schema) do
        if s.kind ~= "button" then eq(Options.valid(s, s.default), true, s.id) end
    end
end)
test("a value for this world that could not be saved is not taken", function()
    fresh() Options.world = {} Options.worldLoaded = true
    Store.readOnly[Files.path("settings")] = 99
    eq(Options.set("arrive", 30, "world"), false, "the write failed") eq(Options.get("arrive"), 15) eq(Options.source("arrive"), "default")
    Store.readOnly[Files.path("settings")] = nil Options.world = {}
end)
test("a setting, a saved search or a collection cannot be picked", function()
    eq(Picked.entry({ kind = "setting", title = "Chime", setting = "voice" }), nil)
    eq(Picked.entry({ kind = "search", title = "x" }), nil)
end)
test("settings are found by their names and the words that explain them", function()
    index()
    local env = { settings = { { id = "voice", name = "Chime before turns", tip = "A short sound when a turn is coming up." }, { id = "arrive", name = "Arrival distance", tip = "How close counts as arriving." } } }
    local rows = Search.run("chime", 0, 0, 10, env) eq(rows[1].kind, "setting") eq(rows[1].setting, "voice")
    rows = Search.run("sound", 0, 0, 10, env) eq(rows[1].setting, "voice") eq(rows[1].why[1], "explanation=sound")
    eq(#Search.run("kind:setting", 0, 0, 10, env), 2)
end)

T.finish()
