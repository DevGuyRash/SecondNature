-- SYS-09: what leaves the player's machine in a log line or an export holds no home path and no
-- account name. The review of what each file holds is in docs/developing.md (Privacy and export).
--   lua5.1 tests/spec/privacy.lua
--
-- Expected results are written by hand: what the redaction must turn a path into, and which
-- planted strings (an account name, a character name, a Steam ID, a server address) may appear
-- nowhere in what the mod writes. The stand-ins for the game give those strings wherever the real
-- game would (the player's name, the Steam ID, the server's address, the world's folder name),
-- so a path from the game to a file or a log line would carry them.
package.path = "Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
local failed, passed = 0, 0
local function test(name, fn)
    local ok, why = xpcall(fn, debug.traceback)
    if ok then passed = passed + 1 else failed = failed + 1 io.write("FAIL " .. name .. "\n     " .. tostring(why) .. "\n") end
end
local function eq(got, want, what)
    if got ~= want then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

local PLANTED = { "AliceAccount", "Alice Smith", "76561198012345678", "198.51.100.7", "alice-pc" }
local HOMES = { "/home/alice", "/Users/alice", "\\Users\\alice", "C:\\Users", "/home/", "userdata/7656" }

-- The game's side -------------------------------------------------------------------
local files, sunk, mp = {}, {}, false
function getFileWriter(path) local buf = {} return { write = function(_, s) buf[#buf + 1] = s end, close = function() files[path] = table.concat(buf) end } end
function getFileReader(path)
    local text = files[path]
    if not text then return nil end
    local lines, i = {}, 0
    for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    return { readLine = function() i = i + 1 return lines[i] end, close = function() end }
end
function isClient() return mp end
function getServerOptions() return { getOptionByName = function(_, name) return name == "ResetID" and { getValue = function() return "7" end } or nil end } end
local modData = {}
ModData = { getOrCreate = function(tag) modData[tag] = modData[tag] or {} return modData[tag] end }
function getTimestamp() return 1700000000 end
function getText(key, ...) return key end
function getSpecificPlayer() return nil end
-- Where the real game would name the person: none of these is read by the mod.
function getPlayer() return { getUsername = function() return "AliceAccount" end, getDescriptor = function() return { getForename = function() return "Alice" end, getSurname = function() return "Smith" end } end } end
function getCurrentUserSteamID() return "76561198012345678" end
function getServerIP() return "198.51.100.7" end
function getWorld()
    return { getGameMode = function() return "Sandbox" end, getMap = function() return "Muldraugh, KY" end,
        getWorld = function() return mp and "198.51.100.7_16261_AliceAccountHash" or "My Save" end }
end

local Log = require "KnoxAtlas/Log"
Log.sink = function(text) sunk[#sunk + 1] = text end
local Json = require "KnoxAtlas/Json"
local Store = require "KnoxAtlas/Store"
local Places = require "KnoxAtlas/Places"
local Memory = require "KnoxAtlas/Memory"
local Journal = require "KnoxAtlas/Journal"
local Util = require "KnoxAtlas/Util"
-- The native question box: the export asks which kind, and the test answers with each.
local answer = "plain"
local asked = nil
package.loaded["KnoxAtlas/ui/Ask"] = { choose = function(_, text, _, plain, _, full) asked = text return (answer == "full" and full or plain)() end, confirm = function(_, _, fn) return fn() end, tell = function() end }
local Game = require "KnoxAtlas/Game"
Game.told, Game.tell = function() end, function() end

-- Log.redact ----------------------------------------------------------------------------
test("a home folder in a path becomes ~ in every form the game runs on, and the rest of the path is kept", function()
    local cases = {
        { "/home/alice/.local/share/Steam/steamapps/workshop/content/108600/1/mods/KnoxAtlas/Items.lua:17: boom", "/home/~/.local/share/Steam/steamapps/workshop/content/108600/1/mods/KnoxAtlas/Items.lua:17: boom" },
        { "/Users/alice/Zomboid/Lua/x.lua", "/Users/~/Zomboid/Lua/x.lua" },
        { "C:\\Users\\Alice Smith\\Zomboid\\mods\\X", "C:\\Users\\~\\Zomboid\\mods\\X" },
        { "c:/users/alice/Zomboid", "c:/users/~/Zomboid" },
        { "D:\\Documents and Settings\\alice\\Zomboid", "D:\\Documents and Settings\\~\\Zomboid" },
        { "/mnt/c/Users/alice/Zomboid", "/mnt/c/Users/~/Zomboid" },
        { "/var/home/alice/x", "/var/home/~/x" },
        { "userdata/76561198012345678/108600", "userdata/~/108600" },
        { "\\\\fileserver\\share\\Users\\alice\\Zomboid", "\\\\fileserver\\share\\Users\\~\\Zomboid" },
        { "/home/alice", "/home/~" },
    }
    for _, c in ipairs(cases) do
        -- As the log writes it: inside JSON text, where a backslash is doubled.
        local out = Log.redact(Json.encode({ message = c[1] }))
        eq(out, Json.encode({ message = c[2] }), c[1])
        eq(Log.redact(out), out, "redacting twice changes nothing: " .. c[1])
    end
    eq(Log.redact('{"what":"no path here","n":3}'), '{"what":"no path here","n":3}', "a line without a path is as it was")
end)

test("a log line, a fault and the lines kept for a report hold no home path or account name", function()
    sunk = {}
    Log.recent = {}
    Log.info("test", { path = "/home/alice/Zomboid/Lua/KnoxAtlas/places.txt", more = { "C:\\Users\\Alice Smith\\Zomboid", "x" } })
    Log.snapshot = function() return { where = "/Users/alice/Zomboid", player = { x = 1, y = 2 } } end
    Log.guard("privacy", function() error("/home/alice/.steam/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Game.lua:5: boom", 0) end)
    local realPrint = print
    print = function() end
    Log.warn("test", { file = "D:\\Documents and Settings\\alice\\x" })
    print = realPrint
    eq(#sunk, 3, "an info line, the fault and a warning")
    eq(sunk[2]:find('"ev":"fault"', 1, true) ~= nil, true, "the second is the fault")
    for _, text in ipairs(sunk) do
        for _, home in ipairs({ "/home/alice", "/Users/alice", "\\\\Users\\\\alice", "\\\\Users\\\\Alice Smith", "Settings\\\\alice" }) do eq(text:find(home, 1, true), nil, home .. " in " .. text) end
    end
    for _, text in ipairs(Log.recent) do eq(text:find("alice", 1, true), nil, "the lines kept for a report: " .. text) end
    Log.snapshot = nil
end)

-- The game's own console takes what the mod prints and what it hands to writeLog; the mod cannot redact the
-- rest of what the engine writes there, but these two are redacted, and only warnings and errors are printed.
test("what the mod prints to the game's console and hands to its log file holds no home path, account name or Steam folder", function()
    local printed, logged, realPrint, realWriteLog, realSink = {}, {}, print, writeLog, Log.sink
    print = function(text) printed[#printed + 1] = text end
    writeLog = function(name, text) logged[#logged + 1] = { name, text } end
    Log.sink = nil
    Log.snapshot = function() return { where = "/Users/alice/Zomboid", steam = "C:\\Program Files (x86)\\Steam\\userdata\\76561198012345678\\108600" } end
    Log.info("test", { path = "/home/alice/Zomboid/x" })
    Log.warn("test", { file = "/home/alice/Zomboid/Lua/KnoxAtlas/places.txt" })
    Log.error("test", { file = "C:\\Users\\Alice Smith\\Zomboid\\Lua" })
    Log.guard("console", function() error("/home/alice/.steam/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Game.lua:5: boom", 0) end)
    print, writeLog, Log.sink, Log.snapshot = realPrint, realWriteLog, realSink, nil
    -- Planted by hand: one info line (file only), one warning, one error, one fault (an error): 4 lines in the file, 3 on the console.
    eq(#logged, 4, "lines handed to the log file")
    eq(#printed, 3, "lines printed: the warning, the error and the fault, not the info line")
    for _, text in ipairs(printed) do
        eq(text:sub(1, 12), "[KnoxAtlas] ", "a printed line says whose it is")
        for _, secret in ipairs({ "alice", "Alice Smith", "76561198012345678" }) do eq(text:find(secret, 1, true), nil, secret .. " in the console: " .. text) end
    end
    for _, row in ipairs(logged) do
        eq(row[1], "KnoxAtlas")
        for _, secret in ipairs({ "alice", "Alice Smith", "76561198012345678" }) do eq(row[2]:find(secret, 1, true), nil, secret .. " in the log file: " .. row[2]) end
    end
    eq(printed[1]:find("/home/~/Zomboid/Lua/KnoxAtlas/places.txt", 1, true) ~= nil, true, "the path is kept with the home folder cut: " .. printed[1])
end)

-- What the mod writes, with the person's name wherever the game would give it ---------------
local function scan(what, text)
    for _, planted in ipairs(PLANTED) do eq(text:find(planted, 1, true), nil, what .. " holds " .. planted) end
    for _, home in ipairs(HOMES) do eq(text:find(home, 1, true), nil, what .. " holds " .. home) end
end
local function everythingWritten(skipNames)
    -- Contents of every file, and every log line; the names of files are the world's folder, below.
    for path, text in pairs(files) do scan("file " .. path:gsub("^.*/", ""), text) end
    for _, text in ipairs(sunk) do scan("log line", text) end
end

local function session(multiplayer)
    mp = multiplayer
    files, sunk, modData = {}, {}, {}
    Log.recent = {}
    Store.root = "KnoxAtlas/"
    Store.open(100)
    Memory.reset() Places.list, Places.routes, Places.collections, Places.searches, Places.nextId = {}, {}, {}, {}, 1
    Journal.reset()
    Memory.observe({ key = "c1", x = 3, y = 3, z = 0, type = "crate", building = "0,0,10,10", room = "kitchen", rid = "0,0,5,5,0", items = { ["Base.Nails"] = 2 }, count = 2, at = 8 }, true)
    Memory.observe({ key = "c1", x = 3, y = 3, z = 0, type = "crate", building = "0,0,10,10", room = "kitchen", rid = "0,0,5,5,0", items = { ["Base.Nails"] = 5 }, count = 5, at = 20 }, true)
    Memory.save()
    Places.add("Gas station", 10650, 9800, 0, "map_fuel")
    Places.list[1].note, Places.list[1].tags, Places.list[1].folder = "mine, reached by the back road", { "fuel" }, "Trip one"
    Places.saveRoute("To the gas station", { stops = { { id = 1, name = "Gas station", x = 10650, y = 9800 } }, vias = {}, avoid = {} })
    Places.saveCollection("Hardware", { { key = "saved:1", kind = "saved", id = 1, title = "Gas station", x = 10650, y = 9800 } }, "kind:item nails", 3)
    for _, mode in ipairs({ "plain", "full" }) do
        answer = mode
        Game.exportPlaces()
    end
    Places.save()
    Store.stamp(120)
end

for _, multiplayer in ipairs({ false, true }) do
    local label = multiplayer and "on a server" or "in single player"
    test("nothing written " .. label .. " holds a home path or a planted account name: saves, exports, log", function()
        session(multiplayer)
        local exported = 0
        for path, text in pairs(files) do if path:find("export-", 1, true) then exported = exported + 1 end end
        -- The two exports share a clock, so the second finds the first's file and writes none: the
        -- test makes the name differ.
        eq(exported >= 1, true, "an export was written")
        everythingWritten()
    end)
end

test("the player's own words are exported as typed, and only the full export carries them", function()
    session(false)
    files = {}
    answer = "plain"
    Game.exportPlaces()
    local plain
    for path, text in pairs(files) do if path:find("export-", 1, true) then plain = text end end
    assert(plain, "a plain export")
    eq(plain:find("back road", 1, true), nil, "the note stays out of a plain export")
    eq(plain:find("Trip one", 1, true), nil, "the folder stays out")
    eq(plain:find("nails", 1, true), nil, "the search a collection came from stays out")
    eq(plain:find("Gas station", 1, true) ~= nil, true, "the name is in")
    getTimestamp = function() return 1700000001 end
    answer = "full"
    Game.exportPlaces()
    getTimestamp = function() return 1700000000 end
    local full
    for path, text in pairs(files) do if path:find("export-1700000001", 1, true) then full = text end end
    assert(full, "a full export")
    eq(full:find("back road", 1, true) ~= nil, true, "the note is in the full export, as typed")
    eq(full:find("kind:item nails", 1, true) ~= nil, true, "so is the search behind a collection")
end)

test("a saved place keeps only the fields a saved place has: what a file carries beside them is not exported again", function()
    session(false)
    local rows = { { t = "knoxatlas", format = 1 },
        { t = "place", name = "Cabin", x = 100, y = 200, account = "AliceAccount", owner = "Alice Smith", path = "/home/alice/Zomboid", steam = "76561198012345678" } }
    local plan = Places.importPlan(rows)
    eq(#plan.places, 1)
    assert(Places.importApply(plan))
    for _, row in ipairs(Places.exportRows(true)) do scan("an exported row", Json.encode(row)) end
    for _, row in ipairs(Places.exportRows(false)) do scan("an exported row", Json.encode(row)) end
end)

test("the world's folder holds the address on a server and the save's name in single player; neither is logged or written inside a file", function()
    session(true)
    local folder
    for path in pairs(files) do if path:find("198_51_100_7", 1, true) then folder = path end end
    eq(folder ~= nil, true, "the folder name holds the address, its dots as underscores (it stays on this machine, under Zomboid/Lua/KnoxAtlas)")
    for _, text in ipairs(sunk) do eq(text:find("198.51.100.7", 1, true), nil, "log: " .. text) end
    local opened
    for _, text in ipairs(sunk) do if text:find('"what":"open"', 1, true) then opened = text end end
    assert(opened, "the store logged that it opened a world")
    eq(opened:find('"world"', 1, true), nil, "on a server the folder's name is not logged")
    session(false)
    sunk = {}
    Store.open(130)
    local single
    for _, text in ipairs(sunk) do if text:find('"what":"open"', 1, true) then single = text end end
    eq(single:find("sp-My_Save-", 1, true) ~= nil, true, "in single player the save's name, which the player chose, is what is logged")
end)

test("a mod's folder is kept in the manifest without the home folder above it", function()
    local cases = {
        { "/home/alice/.local/share/Steam/steamapps/workshop/content/108600/3000/mods/Mod/42", "workshop/3000/mods/Mod/42" },
        { "C:\\Users\\Alice Smith\\Zomboid\\mods\\Local\\42", "Zomboid/mods/Local/42" },
        { "/home/alice/pz/mods/Other/42", "mods/Other/42" },
        { "/home/alice/somewhere/Mod/42", "Mod/42" },
        { "/home/alice/x", "~/x" },
    }
    for _, c in ipairs(cases) do
        local folder = Game.modFolder(c[1])
        eq(folder, c[2], c[1])
        scan("a manifest folder", folder)
    end
end)

test("a renamed item is logged by canonical type without its private display name", function()
    sunk = {}
    local Snap = require "KnoxAtlas/Snap"
    local ActionLog = require "KnoxAtlas/ActionLog"
    local item = newproxy(true)
    getmetatable(item).__index = {
        getFullType = function() return "Base.Hammer" end,
        getDisplayName = function() return "Alice Smith at 123 Private Street" end,
        getID = function() return 42 end,
        getUnequippedWeight = function() return 1 end,
    }
    local oldInstanceof, oldQueue, oldBase = instanceof, ISTimedActionQueue, ISBaseTimedAction
    instanceof = function(o, class) return o == item and class == "InventoryItem" end
    ISTimedActionQueue = { addToQueue = function() return "queued" end, resetQueue = function() end }
    ISBaseTimedAction = {}
    ActionLog.install()
    Log.enabled, Log.detailed = true, true
    local result = ISTimedActionQueue.addToQueue({}, { Type = "ISGrabItemAction", item = item,
        character = { isLocalPlayer = function() return true end } })
    instanceof, ISTimedActionQueue, ISBaseTimedAction = oldInstanceof, oldQueue, oldBase
    eq(result, "queued", "the action still reaches the original queue")
    eq(#sunk, 1, "one queued action log line")
    local line = assert(Json.decode(sunk[1]))
    eq(line.ev, "action") eq(line.what, "queued") eq(line.type, "ISGrabItemAction")
    eq(line.on.item.type, "Base.Hammer") eq(line.on.item.id, 42) eq(line.on.item.kg, 1)
    eq(line.on.item.name, nil)
    eq(sunk[1]:find("Alice Smith", 1, true), nil)
    eq(sunk[1]:find("123 Private Street", 1, true), nil)
    eq(Snap.item(item).name, nil)
end)

test("the export question counts what a full export adds, and the plain export's log line says what it held back", function()
    session(false)
    -- By hand: one shown place (the gas station), one route, two collections (Hardware, and Seen below); no hidden place;
    -- one remembered crate, in both collections, counted once.
    Places.saveCollection("Seen", { { key = "container:c1", kind = "container", id = "c1", title = "Crate", x = 3, y = 3 } }, nil, 1)
    table.insert(Places.collections[1].members, { key = "container:c1", kind = "container", id = "c1", title = "Crate", x = 3, y = 3 })
    -- And a saved place no longer here (id 99), twice, and a hidden place: a plain export holds back all three members. By
    -- hand the question counts the hidden place once among the hidden places, and the place no longer here once.
    table.insert(Places.collections[1].members, { key = "saved:99", kind = "saved", id = 99, title = "Gone", x = 9, y = 9 })
    table.insert(Places.collections[1].members, { key = "saved:99", kind = "saved", id = 99, title = "Gone", x = 9, y = 9 })
    local secret = Places.add("Secret", 20, 20, 0)
    secret.hidden = true
    table.insert(Places.collections[1].members, { key = "saved:" .. secret.id, kind = "saved", id = secret.id, title = "Secret", x = 20, y = 20 })
    sunk = {}
    answer = "plain"
    -- The texts the question is made of, in the order the game's getText gets them.
    local said, real = {}, getText
    getText = function(key, ...) said[#said + 1] = { key = key, ... } return real(key, ...) end
    getTimestamp = function() return 1700000002 end
    Game.exportPlaces()
    getTimestamp = function() return 1700000000 end
    getText = real
    local parts
    for _, c in ipairs(said) do if c.key == "UI_KnoxAtlas_exportAsk" then parts = c end end
    assert(parts, "the question was asked")
    local want = { "placesCountOne", "routesCountOne", "collectionsCount", "hiddenPlacesCountOne", "rememberedMembersCountOne", "unsavedPlacesCountOne" }
    local counts = { "1", "1", "2", "1", "1", "1" }
    local k = 0
    for _, c in ipairs(said) do
        if c.key ~= "UI_KnoxAtlas_exportAsk" and c.key:find("Count") and k < #want then
            k = k + 1
            eq(c.key, "UI_KnoxAtlas_" .. want[k], "phrase " .. k) eq(c[1], counts[k], "count " .. k)
        end
    end
    eq(k, 6, "six phrases, in the question's order")
    local line
    for _, text in ipairs(sunk) do if text:find('"what":"exported"', 1, true) then line = text end end
    assert(line, "the export's log line")
    assert(line:find('"rememberedMembers":1', 1, true), line)
    assert(line:find('"hiddenPlaces":1', 1, true), line)
    assert(line:find('"savedMembers":3', 1, true), line)
    assert(line:find('"unsavedPlaces":1', 1, true), line)
end)

test("the plain export's log line counts each thing it left out, and a full export's counts nothing", function()
    session(false)
    Places.list, Places.routes, Places.collections, Places.searches, Places.nextId, Places.hiddenFolders = {}, {}, {}, {}, 1, {}
    -- Built by hand. Places: 1 shown, with a note, a tag and the folder "Trips"; 2 hidden itself (its note goes with it,
    -- not counted as a note); 3 in the hidden folder "Private"; 4 shown, with an empty note and no tags.
    local shown = Places.add("Shown", 10, 10, 0)
    shown.note, shown.tags, shown.folder = "by the river", { "fuel" }, "Trips"
    local hidden = Places.add("Hidden", 20, 20, 0)
    hidden.hidden, hidden.note = true, "secret"
    local private = Places.add("Private one", 30, 30, 0)
    private.folder = "Private"
    Places.hiddenFolders["Private"] = true
    local bare = Places.add("Bare", 40, 40, 0)
    bare.note, bare.tags = "", {}
    -- Routes: one with a tag, one without.
    Places.saveRoute("Tagged", { stops = { { id = 1, name = "A", x = 1, y = 1 } }, vias = {}, avoid = {} })
    Places.saveRoute("Untagged", { stops = { { id = 1, name = "B", x = 2, y = 2 } }, vias = {}, avoid = {} })
    Places.routes[1].tags = { "night" }
    -- Collections: one from a search, holding saved places 1 (goes), 2 and 3 (hidden: left out), a crate, a car, an item and
    -- a kind from a later version; one from no search, holding the same crate again and the later kind again.
    Places.saveCollection("From a search", {
        { key = "saved:1", kind = "saved", id = shown.id, title = "Shown", x = 10, y = 10 },
        { key = "saved:2", kind = "saved", id = hidden.id, title = "Hidden", x = 20, y = 20 },
        { key = "saved:3", kind = "saved", id = private.id, title = "Private one", x = 30, y = 30 },
        { key = "container:c1", kind = "container", id = "c1", title = "Crate", x = 3, y = 3 },
        { key = "vehicle:v1", kind = "vehicle", id = "v1", title = "Car", x = 4, y = 4 },
        { key = "item:Base.Axe", kind = "item", id = "Base.Axe", title = "Axe", x = 5, y = 5 },
        { key = "future:z", kind = "future", id = "z", title = "Later", x = 6, y = 6 } }, "kind:item axe", 7)
    Places.saveCollection("Picked", {
        { key = "container:c1", kind = "container", id = "c1", title = "Crate", x = 3, y = 3 },
        { key = "future:y", kind = "future", id = "y", title = "Later too", x = 7, y = 7 } }, nil, 2)
    local function logged()
        for _, text in ipairs(sunk) do
            if text:find('"what":"exported"', 1, true) then return assert(Json.decode(text)) end
        end
    end
    sunk = {}
    answer = "plain"
    getTimestamp = function() return 1700000003 end
    Game.exportPlaces()
    local line = assert(logged(), "the plain export's log line")
    eq(line.ok, true) eq(line.full, false)
    -- 1 header, 2 places (1 and 4), 2 routes, 2 collections.
    eq(line.rows, 7)
    -- The two saved-place members held back are of the two hidden places: no place that is not saved here (unsavedPlaces 0).
    local want = { hiddenPlaces = 2, savedMembers = 2, unsavedPlaces = 0, rememberedMembers = 2, unknownKinds = 2, notes = 1, tags = 2, folders = 2, searches = 1 }
    for k, v in pairs(want) do eq(line.heldBack[k], v, k) end
    for k in pairs(line.heldBack) do eq(want[k] ~= nil, true, "a field the test does not know: " .. k) end
    sunk = {}
    answer = "full"
    getTimestamp = function() return 1700000004 end
    Game.exportPlaces()
    getTimestamp = function() return 1700000000 end
    line = assert(logged(), "the full export's log line")
    -- 1 header, 4 places, 2 routes, 2 collections, 1 hidden folder.
    eq(line.full, true) eq(line.rows, 10) eq(line.heldBack, nil)
end)

test("the export writes what the question counted: a place added and hidden while it is open does not go", function()
    session(false)
    local Ask = package.loaded["KnoxAtlas/ui/Ask"]
    local choose, later = Ask.choose, nil
    Ask.choose = function(_, text, _, plain, _, full) later = { text = text, plain = plain, full = full } end
    getTimestamp = function() return 1700000005 end
    Game.exportPlaces()
    Ask.choose = choose
    assert(later, "asked")
    -- While the question is open the player saves a place and hides it.
    local cache = Places.add("PrivateCache", 500, 500, 0)
    cache.hidden = true
    eq(later.full(), true)
    local written = files["KnoxAtlas/export-1700000005.txt"]
    assert(written, "the full export")
    eq(written:find("PrivateCache", 1, true), nil, "not in what the question counted")
    -- By hand: the session's one place (the gas station), its route and its collection.
    local places = 0
    for line in written:gmatch("[^\n]+") do if line:find('"t":"place"', 1, true) then places = places + 1 end end
    eq(places, 1)
    getTimestamp = function() return 1700000000 end
end)

io.write(string.format("%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
