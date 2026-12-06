-- SYS-09: what leaves the player's machine in a file, a log line or an export holds no home path and no account name. The
-- redaction itself (Log.redact: a home folder, a Steam account folder, the console) and the log's lines are the core's and
-- tested there (tests/core/runtime/log.lua); the scans of Map's source for a call that would read a name (a character's
-- name, an account, a Steam id, a server address, chat) are tools/map_checks.py and tools/worldcalls.py. Here Map is run:
-- the modules, the full save, the exports, the manifest, with the person's name wherever the game would give it, and what
-- they wrote is read back.
--
-- Expected results are written by hand: which planted strings (an account name, a character name, a Steam ID, a server
-- address) may appear nowhere in what the mod writes. The stand-ins for the game give those strings wherever the real
-- game would (the player's name, the Steam ID, the server's address, the world's folder name), so a path from the game to a
-- file or a log line would carry them.
--   lua5.1 tests/map/privacy.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
local logger = T.quietLog()
T.S.load("core/ui/doubles.lua")

local PLANTED = { "AliceAccount", "Alice Smith", "Alice", "76561198012345678", "198.51.100.7", "alice-pc" }
local HOMES = { "/home/alice", "/Users/alice", "\\Users\\alice", "C:\\Users", "/home/", "userdata/7656" }

-- The game's side -------------------------------------------------------------------
local mp, stamp = false, 1700000000
local game = T.installGame({ worldName = function() return mp and "198.51.100.7_16261_AliceAccountHash" or "My Save" end })
function isClient() return mp end
function getTimestamp() return stamp end
function getSpecificPlayer() return nil end
-- Where the real game would name the person: none of these is read by the mod.
function getPlayer() return { getUsername = function() return "AliceAccount" end, getDescriptor = function() return { getForename = function() return "Alice" end, getSurname = function() return "Smith" end } end } end
function getCurrentUserSteamID() return "76561198012345678" end
function getServerIP() return "198.51.100.7" end
function getWorld()
    return { getGameMode = function() return "Sandbox" end, getMap = function() return "Muldraugh, KY" end,
        getWorld = function() return mp and "198.51.100.7_16261_AliceAccountHash" or "My Save" end }
end
-- The mods the manifest names, in a folder under the person's home.
local mods = { "ModA" }
function getActivatedMods() return T.list(mods) end
function getModInfoByID(id)
    return { getVersionDir = function() return "/home/alice/.local/share/Steam/steamapps/workshop/content/108600/3000/mods/" .. id .. "/42" end,
        getModVersion = function() return "1.0" end }
end
local doublesCore = getCore
function getCore()
    local core = doublesCore()
    core.getVersion = function() return "42.22.2" end
    return core
end

local Log = require "SecondNature/Core/Runtime/Log"
local Json = require "SecondNature/Core/Lang/Json"
local Owner = require "SecondNature/Core/Data/Owner"
local Kit = require "SecondNature/Core/UI/Kit"
local Files = require "SecondNature/Map/Files"
local Places = require "SecondNature/Map/Places"
local Memory = require "SecondNature/Core/World/Memory"
local Journal = require "SecondNature/Map/Journal"
local Game = require "SecondNature/Map/Game"
Game.told, Game.tell = function() end, function() end
-- The native question box: the export asks which kind, and the test answers with each.
local answer = "plain"
Kit.choose = function(opts) return (answer == "full" and opts.second or opts.first).run() end

-- What the module's logger was given, as fields, besides what it wrote (a line of text is the core's).
local told = {}
for _, level in ipairs({ "event", "detail", "warn", "error" }) do
    local real = logger[level]
    logger[level] = function(self, name, fields, ...)
        told[#told + 1] = { name = name, level = level, fields = fields }
        return real(self, name, fields, ...)
    end
end
local function said(name, what)
    for _, t in ipairs(told) do if t.name == name and (what == nil or (t.fields and t.fields.what == what)) then return t.fields end end
end

-- What the mod writes, with the person's name wherever the game would give it ---------------
local function scan(what, text)
    for _, planted in ipairs(PLANTED) do eq(text:find(planted, 1, true), nil, what .. " holds " .. planted) end
    for _, home in ipairs(HOMES) do eq(text:find(home, 1, true), nil, what .. " holds " .. home) end
end
-- Contents of every file Map or the core wrote for the world, every log line of Map's and every line to the console. The
-- names of the files are the world's folder (on a server the engine's own name for it, which stays on this machine) below: a
-- path is checked with the world's key taken out of it. The core's own log of the store names the files it writes by their
-- paths, key and all, and is not Map's.
local function everythingWritten()
    Log.flush()
    local key = Owner.world()
    local checked = 0
    for path, text in pairs(game.files) do
        if not path:find("/log/core/", 1, true) then
            checked = checked + 1
            scan("file " .. path, text)
            if key then
                local at = path:find(key, 1, true)
                scan("the name of " .. path, at and (path:sub(1, at - 1) .. path:sub(at + #key)) or path)
            end
        end
    end
    for _, line in ipairs(game.console) do scan("console line", line) end
    return checked
end
local function mapLogLines()
    local out = {}
    for path, text in pairs(game.files) do
        if path:find("/log/map/", 1, true) then out[#out + 1] = text end
    end
    return table.concat(out, "\n")
end

local function session(multiplayer)
    mp = multiplayer
    game.files, game.console, game.modData = {}, {}, {}
    told = {}
    Owner.begin(false)
    Log.session("test")
    logger:setLevel("detailed")
    Game.loaded = false
    -- The world's key: a server's is known once its clock is, twelve seconds on.
    Owner.world()
    game.now = game.now + 61000
    assert(Owner.world(), "the world's key is settled")
    Game.loaded = true
    Memory.reset() Places.list, Places.routes, Places.collections, Places.searches, Places.nextId = {}, {}, {}, {}, 1
    Journal.reset()
    Memory.observe({ key = "c1", x = 3, y = 3, z = 0, type = "crate", building = "0,0,10,10", room = "kitchen", rid = "0,0,5,5,0", items = { ["Base.Nails"] = 2 }, count = 2, at = 8 }, true)
    Memory.observe({ key = "c1", x = 3, y = 3, z = 0, type = "crate", building = "0,0,10,10", room = "kitchen", rid = "0,0,5,5,0", items = { ["Base.Nails"] = 5 }, count = 5, at = 20 }, true)
    Places.add("Gas station", 10650, 9800, 0, "map_fuel")
    Places.list[1].note, Places.list[1].tags, Places.list[1].folder = "mine, reached by the back road", { "fuel" }, "Trip one"
    Places.saveRoute("To the gas station", { stops = { { id = 1, name = "Gas station", x = 10650, y = 9800 } }, vias = {}, avoid = {} })
    Places.saveCollection("Hardware", { { key = "saved:1", kind = "saved", id = 1, title = "Gas station", x = 10650, y = 9800 } }, "kind:item nails", 3)
    for _, mode in ipairs({ "plain", "full" }) do
        answer = mode
        stamp = stamp + 1
        Game.exportPlaces()
    end
    Game.checkManifest()
    local Work = require "SecondNature/Core/Runtime/Work"
    for _ = 1, 50 do if not Work.busy() then break end Work.tick(5, 5) end
    T.fullSave(Game, "privacy")
end

for _, multiplayer in ipairs({ false, true }) do
    local label = multiplayer and "on a server" or "in single player"
    test("nothing written " .. label .. " holds a home path or a planted account name: saves, exports, manifest, log", function()
        session(multiplayer)
        local exported = 0
        for path in pairs(game.files) do if path:find("/map/export-", 1, true) then exported = exported + 1 end end
        eq(exported, 2, "a plain and a full export were written")
        local seen = everythingWritten()
        assert(seen > 10, "files were checked: " .. seen)
        local manifest
        for path, text in pairs(game.files) do if path:find("/map/manifest.", 1, true) then manifest = text end end
        assert(manifest and manifest:find("workshop/3000/mods/ModA/42", 1, true), "the manifest keeps the mod's folder from the workshop on: " .. tostring(manifest))
        assert(#mapLogLines() > 0, "Map's log lines were written and read")
    end)
end

test("the world's folder is the only place a server's name appears, and it is not logged by Map or written inside a file", function()
    session(true)
    local key = Owner.world()
    assert(key and key:find("AliceAccountHash", 1, true), "the folder name carries the engine's name for the server: " .. tostring(key))
    for path in pairs(game.files) do
        -- (The plain files the player moves around, exports and imports, are in the map folder of the store itself.)
        if path:find("/map/", 1, true) and not path:find("^SecondNature/map/") and not path:find("/log/", 1, true) then eq(path:find(key, 1, true) ~= nil, true, "Map's file is under the world's folder: " .. path) end
    end
    eq(mapLogLines():find("AliceAccount", 1, true), nil, "Map's own log lines do not name the folder")
    eq(mapLogLines():find("198.51.100.7", 1, true), nil)
    session(false)
    key = Owner.world()
    eq(key:find("sp-My_20Save-", 1, true) ~= nil, true, "in single player the save's name, which the player chose, is in the folder's name: " .. tostring(key))
    for path in pairs(game.files) do
        -- (The plain files the player moves around, exports and imports, are in the map folder of the store itself.)
        if path:find("/map/", 1, true) and not path:find("^SecondNature/map/") and not path:find("/log/", 1, true) then eq(path:find(key, 1, true) ~= nil, true, "Map's file is under the world's folder: " .. path) end
    end
end)

test("the player's own words are exported as typed, and only the full export carries them", function()
    session(false)
    local function exported(n)
        for path, text in pairs(game.files) do if path:find("/map/export-" .. n, 1, true) then return text end end
    end
    stamp = stamp + 10
    local plainStamp = stamp
    answer = "plain"
    Game.exportPlaces()
    local plain = exported(plainStamp)
    assert(plain, "a plain export")
    eq(plain:find("back road", 1, true), nil, "the note stays out of a plain export")
    eq(plain:find("Trip one", 1, true), nil, "the folder stays out")
    eq(plain:find("nails", 1, true), nil, "the search a collection came from stays out")
    eq(plain:find("Gas station", 1, true) ~= nil, true, "the name is in")
    stamp = stamp + 1
    local fullStamp = stamp
    answer = "full"
    Game.exportPlaces()
    local full = exported(fullStamp)
    assert(full, "a full export")
    eq(full:find("back road", 1, true) ~= nil, true, "the note is in the full export, as typed")
    eq(full:find("kind:item nails", 1, true) ~= nil, true, "so is the search behind a collection")
end)

test("a saved place keeps only the fields a saved place has: what a file carries beside them is not exported again", function()
    session(false)
    local rows = { { t = "secondnature.map", format = 1 },
        { t = "place", name = "Cabin", x = 100, y = 200, account = "AliceAccount", owner = "Alice Smith", path = "/home/alice/Zomboid", steam = "76561198012345678" } }
    local plan = Places.importPlan(rows)
    eq(#plan.places, 1)
    assert(Places.importApply(plan))
    for _, row in ipairs(Places.exportRows(true)) do scan("an exported row", Json.encode(row)) end
    for _, row in ipairs(Places.exportRows(false)) do scan("an exported row", Json.encode(row)) end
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
    told = {}
    answer = "plain"
    -- The texts the question is made of, in the order the game's getText gets them.
    local asked, real = {}, getText
    getText = function(key, ...) asked[#asked + 1] = { key = key, ... } return real(key, ...) end
    stamp = stamp + 10
    Game.exportPlaces()
    getText = real
    local parts
    for _, c in ipairs(asked) do if c.key == "UI_SecondNature_map_exportAsk" then parts = c end end
    assert(parts, "the question was asked")
    local want = { "placesCountOne", "routesCountOne", "collectionsCount", "hiddenPlacesCountOne", "rememberedMembersCountOne", "unsavedPlacesCountOne" }
    local counts = { "1", "1", "2", "1", "1", "1" }
    local k = 0
    for _, c in ipairs(asked) do
        if c.key ~= "UI_SecondNature_map_exportAsk" and c.key:find("Count") and k < #want then
            k = k + 1
            eq(c.key, "UI_SecondNature_map_" .. want[k], "phrase " .. k) eq(c[1], counts[k], "count " .. k)
        end
    end
    eq(k, 6, "six phrases, in the question's order")
    local line = said("export", "places exported")
    assert(line, "the export's log event")
    eq(line.heldBack.rememberedMembers, 1) eq(line.heldBack.hiddenPlaces, 1) eq(line.heldBack.savedMembers, 3) eq(line.heldBack.unsavedPlaces, 1)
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
    told = {}
    answer = "plain"
    stamp = stamp + 10
    Game.exportPlaces()
    local line = assert(said("export", "places exported"), "the plain export's log line")
    eq(line.ok, true) eq(line.full, false)
    -- 1 header, 2 places (1 and 4), 2 routes, 2 collections.
    eq(line.rows, 7)
    -- The two saved-place members held back are of the two hidden places: no place that is not saved here (unsavedPlaces 0).
    local want = { hiddenPlaces = 2, savedMembers = 2, unsavedPlaces = 0, rememberedMembers = 2, unknownKinds = 2, notes = 1, tags = 2, folders = 2, searches = 1 }
    for k, v in pairs(want) do eq(line.heldBack[k], v, k) end
    for k in pairs(line.heldBack) do eq(want[k] ~= nil, true, "a field the test does not know: " .. k) end
    told = {}
    answer = "full"
    stamp = stamp + 1
    Game.exportPlaces()
    line = assert(said("export", "places exported"), "the full export's log line")
    -- 1 header, 4 places, 2 routes, 2 collections, 1 hidden folder.
    eq(line.full, true) eq(line.rows, 10) eq(line.heldBack, nil)
end)

test("the export writes what the question counted: a place added and hidden while it is open does not go", function()
    session(false)
    local choose, later = Kit.choose, nil
    Kit.choose = function(opts) later = { text = opts.text, plain = opts.first.run, full = opts.second.run } end
    stamp = stamp + 10
    local askedStamp = stamp
    Game.exportPlaces()
    Kit.choose = choose
    assert(later, "asked")
    -- While the question is open the player saves a place and hides it.
    local cache = Places.add("PrivateCache", 500, 500, 0)
    cache.hidden = true
    eq(later.full(), true)
    local written
    for path, text in pairs(game.files) do if path:find("/map/export-" .. askedStamp, 1, true) then written = text end end
    assert(written, "the full export")
    eq(written:find("PrivateCache", 1, true), nil, "not in what the question counted")
    -- By hand: the session's one place (the gas station), its route and its collection.
    local places = 0
    for line in written:gmatch("[^\n]+") do if line:find('"t":"place"', 1, true) then places = places + 1 end end
    eq(places, 1)
end)

T.finish()
