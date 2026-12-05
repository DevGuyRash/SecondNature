-- The save files (Store), saved places and settings. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] store_files
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
local Memory = require "KnoxAtlas/Memory"
local Search = require "KnoxAtlas/Search"
local Places = require "KnoxAtlas/Places"
local Store = require "KnoxAtlas/Store"
local Picked = require "KnoxAtlas/Picked"
T.quietLog()

-- The stand-ins for the game that the Store and the modules over it need.
local files, resetId, worldName = {}, "7", "Test"
T.installGame({ files = function() return files end, resetId = function() return resetId end, worldName = function() return worldName end })

local index = T.index

local function titles(text)
    local out = {}
    for _, r in ipairs((Search.run(text, 0, 0, 20))) do out[#out + 1] = r.title end
    return out
end

-- Files --------------------------------------------------------------------------
local files = {}
function getFileWriter(path) local buf = {} return { write = function(_, s) buf[#buf + 1] = s end, close = function() files[path] = table.concat(buf) end } end
function getFileReader(path)
    local text = files[path]
    if not text then return nil end
    local lines, i = {}, 0
    for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    return { readLine = function() i = i + 1 return lines[i] end, close = function() end }
end
function isClient() return false end
local resetId = "7"
function getServerOptions() return { getOptionByName = function(_, name) return name == "ResetID" and { getValue = function() return resetId end } or nil end } end
local worldName = "Test"
modData = {}
ModData = { getOrCreate = function(tag) modData[tag] = modData[tag] or {} return modData[tag] end }
function getTimestamp() return 1700000000 + math.random(1e6) end
function ZombRand(n) return math.random(n) - 1 end
function getWorld() return { getGameMode = function() return "Sandbox" end, getWorld = function() return worldName end } end

test("a save cut short falls back to the other copy", function()
    files = {} Store.open(10)
    Store.save("places", { { name = "one" }, { name = "two" } })
    local path = "KnoxAtlas/" .. Store.world .. "/places.txt"
    files[path] = files[path]:sub(1, 20)
    local rows = Store.load("places")
    eq(#rows, 2) eq(rows[2].name, "two")
end)
test("saving again after a cut-off save never risks the only good copy", function()
    local realWriter = getFileWriter
    local cut = nil -- characters that still reach the disk
    getFileWriter = function(path)
        files[path] = ""
        return { write = function(_, s)
            if cut then s = s:sub(1, cut) cut = cut - #s end
            files[path] = files[path] .. s
        end, close = function() end }
    end
    local realPrint = print print = function() end
    for first = 0, 60, 3 do
        for second = 0, 60, 3 do
            files = {} cut = nil Store.open(1)
            Store.save("places", { { name = "kept" } })
            cut = first Store.save("places", { { name = "kept" }, { name = "b" } })
            -- The game is restarted, and the next save is cut off as well.
            cut = nil Store.open(1) Store.load("places")
            cut = second Store.save("places", { { name = "kept" }, { name = "c" } })
            cut = nil Store.open(1)
            local rows = Store.load("places")
            eq(rows and rows[1] and rows[1].name, "kept", "cut at " .. first .. " then " .. second)
        end
    end
    getFileWriter, print = realWriter, realPrint
end)
test("a save that cannot be written stays pending and keeps the old copy", function()
    files = {} Store.open(1) Memory.reset()
    Memory.observe({ key = "k", x = 1, y = 1, z = 0, type = "crate", items = { Axe = 1 }, count = 1, at = 1 }, true) Memory.save()
    Memory.observe({ key = "k", x = 1, y = 1, z = 0, type = "crate", items = { Axe = 2 }, count = 2, at = 2 }, true)
    local realWriter, realPrint = getFileWriter, print
    print = function() end
    getFileWriter = function() return { write = function() end, close = function() end } end
    Memory.save()
    getFileWriter = function() return nil end
    Memory.save()
    getFileWriter, print = realWriter, realPrint
    local rows = Store.load("seen-0_0") eq(rows[1].count, 1, "old copy intact")
    Memory.save() eq(Store.load("seen-0_0")[1].count, 2, "written once possible")
end)
test("a wiped server starts a separate history; a restored backup does not", function()
    isClient = function() return true end
    files = {} Store.open(500) Store.save("places", { { name = "old", x = 1, y = 1 } })
    Store.open(300) eq(Store.load("places")[1].name, "old", "older backup")
    Store.open(90)
    eq(Store.load("places"), nil)
    Store.save("places", { { name = "new" } })
    Store.open(91)
    eq(Store.load("places")[1].name, "new")
    isClient = function() return false end
end)
test("a server's reset number tells worlds apart whatever the clock says", function()
    isClient = function() return true end
    local realPrint = print print = function() end
    files = {} resetId = "7" Store.open(500) Store.save("places", { { name = "old" } })
    Store.open(501) eq(Store.load("places")[1].name, "old")
    resetId = "8" Store.open(502) eq(Store.load("places"), nil, "reset, with a clock that looks fine")
    Store.open(503) eq(Store.load("places"), nil, "and only once")
    Store.save("places", { { name = "new" } }) Store.startOver(504) eq(Store.load("places"), nil) Store.open(505) eq(Store.load("places"), nil)
    print = realPrint resetId = "7" isClient = function() return false end
end)
test("in singleplayer the id kept in the save decides, not its name or clock", function()
    files = {} modData = {} Store.open(500) Store.save("places", { { name = "mine" } })
    Store.open(1) eq(Store.load("places")[1].name, "mine", "backup")
    modData = {} Store.newGame = true Store.open(400) eq(Store.load("places"), nil, "new world, same name")
    Store.newGame = nil
end)
test("a crash before the first full save keeps the history", function()
    files = {} modData = {} Store.newGame = true Store.open(2) Store.save("places", { { name = "mine" } })
    modData = {} Store.newGame = nil Store.open(2) eq(Store.load("places")[1].name, "mine")
end)


-- Saved places ---------------------------------------------------------------------------
test("saved places keep notes, tags, folders and floors, and are found by them", function()
    index() files = {} Store.open(1) Places.load()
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
test("an export can be imported elsewhere, says what it adds, and adds nothing twice", function()
    index() files = {} Store.open(1) Places.load()
    Places.add("Stash", 10, 10, 0) Places.saveRoute("Run", { stops = { { id = 1, name = "Stash", x = 10, y = 10 } }, vias = {}, avoid = {} })
    Places.saveCollection("Tools", { { key = "item:Hammer", kind = "item", id = "Hammer", title = "Hammer" } })
    eq(Store.writeFile("export.txt", Places.exportRows()), true)
    worldName = "Other" files["KnoxAtlas/import.txt"] = string.gsub(files["KnoxAtlas/export.txt"], "#end$", '{"t":"place","name":"broken"}\n#end')
    Store.open(1) Places.load() eq(#Places.list, 0)
    local plan = Places.importPlan((Store.readFile("import.txt")))
    eq(#plan.places, 1) eq(#plan.routes, 1) eq(#plan.collections, 1) eq(plan.bad, 1)
    eq(Store.writeFile("export.txt", {}), false, "an export is never written over")
    Places.importApply(plan) Places.load()
    eq(#Places.list, 1) eq(#Places.routes, 1) eq(#Places.collections, 1)
    plan = Places.importPlan((Store.readFile("import.txt"))) eq(plan.already, 3) eq(#plan.places, 0, "nothing twice")
    eq(Places.importPlan({ { name = "x" } }).notOurs, true) eq(Places.importPlan({ { t = "knoxatlas", format = 2 } }).newer, true)
    files["KnoxAtlas/cut.txt"] = '{"t":"knoxatlas","format":1}\n{"t":"place","name":"a","x":1,"y":1}'
    eq(select(2, Store.readFile("cut.txt")), "cut short", "a file without its end is not used")
    worldName = "Test"
end)
test("an imported collection points at the imported places, under their new ids", function()
    index() files = {} worldName = "One" Store.open(1) Places.load()
    local p = Places.add("Stash", 10, 10, 0)
    Places.saveCollection("Mine", { Picked.entry({ kind = "saved", title = "Stash", place = p, x = 10, y = 10 }) })
    Store.writeFile("export.txt", Places.exportRows(true))
    worldName = "Two" Store.open(1) Places.load()
    Places.add("Other", 50, 50, 0) Places.add("Another", 60, 60, 0)
    files["KnoxAtlas/import.txt"] = files["KnoxAtlas/export.txt"]
    Places.importApply(Places.importPlan((Store.readFile("import.txt"))))
    local member = Places.collections[1].members[1]
    local stash = Places.list[3]
    eq(stash.name, "Stash") eq(member.id, stash.id) eq(member.key, "saved:" .. tostring(stash.id))
    worldName = "Test"
end)
test("a plain export leaves out notes, tags, folders, hidden places and searches", function()
    index() files = {} Store.open(1) Places.load()
    local a = Places.add("Open", 1, 1) Places.change(a, "note", "secret") Places.change(a, "tags", { "x" })
    local b = Places.add("Hidden", 2, 2) Places.change(b, "hidden", true)
    Places.saveCollection("C", { Picked.entry({ kind = "saved", title = "Hidden", place = b, x = 2, y = 2 }) }, "secret query")
    local rows = Places.exportRows(false)
    local text = require("KnoxAtlas/Json").encode(rows)
    eq(string.find(text, "secret", 1, true), nil) eq(string.find(text, "Hidden", 1, true), nil, "neither the place nor its pick")
    assert(string.find(require("KnoxAtlas/Json").encode(Places.exportRows(true)), "secret", 1, true), "everything means everything")
end)
test("a plain export leaves out a route's tags and the ids that hold when it was made", function()
    index() files = {} Store.open(1) Places.load()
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
    eq(Store.writeFile("plain.txt", Places.exportRows(false)), true)
    local written = files["KnoxAtlas/plain.txt"]
    files = {} Store.open(1) Places.load()
    files["KnoxAtlas/import.txt"] = written
    local rows = Store.readFile("import.txt")
    local plan = Places.importPlan(rows)
    eq(#plan.routes, 1) eq(plan.routes[1].stops[1].name, "Depot")
end)

-- Settings ---------------------------------------------------------------------------------
local Options = require "KnoxAtlas/Options"
test("a setting is this world's value, else the page's, else its default; bad values are refused", function()
    files = {} Store.open(1) Options.world = {} Options.worldLoaded = true
    eq(Options.get("arrive"), 15) eq(Options.source("arrive"), "default")
    eq(Options.set("arrive", 30, "world"), true) eq(Options.get("arrive"), 30) eq(Options.source("arrive"), "world")
    eq(Options.set("arrive", 31, "world"), false, "between the steps") eq(Options.set("arrive", 99, "world"), false, "past the end")
    eq(Options.set("delay", 200, "world"), true) eq(Options.world.delay, nil, "a setting for every world is never kept for one")
    Options.loadWorld() eq(Options.get("arrive"), 30, "kept with the world")
    files["KnoxAtlas/" .. Store.world .. "/settings.txt"] = '{"id":"arrive","value":"x"}\n{"id":"nope","value":1}\n{"id":"voice","value":false}\n#end'
    Options.loadWorld() eq(Options.get("arrive"), 15, "a bad value is ignored") eq(Options.get("voice"), false)
    Options.reset("voice") eq(Options.get("voice"), true) eq(Options.source("voice"), "world", "a value kept for this world is reset for this world only")
    eq(Options.unsetWorld("voice"), true) eq(Options.source("voice"), "default", "and it can follow the shared value again")
    Options.world = {}
end)
test("every default is a value its setting can hold, so each can be reset", function()
    for _, s in ipairs(Options.schema) do eq(Options.valid(s, s.default), true, s.id) end
end)
test("a value for this world that could not be saved is not taken", function()
    files = {} Store.open(1) Options.world = {} Options.worldLoaded = true
    Store.readOnly = true
    eq(Options.set("arrive", 30, "world"), false, "the write failed") eq(Options.get("arrive"), 15) eq(Options.source("arrive"), "default")
    Store.readOnly = false Options.world = {}
end)
test("a setting, a saved search or a collection cannot be picked", function()
    local Picked = require "KnoxAtlas/Picked"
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
