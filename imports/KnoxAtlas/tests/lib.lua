-- The harness every spec file starts from, and the few stand-ins for the game that many
-- areas need. A stand-in is a function that puts a fresh copy in place: nothing here keeps
-- state of its own between specs (each spec runs in a Lua process of its own) or between
-- calls. Expected values never come from here.
package.path = "Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path

local T = { failed = 0, passed = 0 }

-- With KA_TEST_NAMES set to a file, each test's name is appended to it as it starts.
local namesFile = os.getenv("KA_TEST_NAMES")
-- With KA_TEST_ONLY set, only the tests whose name holds that text run (the others are not counted): for working on one
-- test of a long spec by hand. tools/check.py never sets it, and a test that relies on one before it may fail alone.
local only = os.getenv("KA_TEST_ONLY")

local matched = 0
function T.test(name, fn)
    if only and not name:find(only, 1, true) then return end
    matched = matched + 1
    if namesFile then
        local out = io.open(namesFile, "a")
        if out then out:write(name, "\n") out:close() end
    end
    local ok, why = xpcall(fn, function(e) if type(e) == "table" and e.skip then return e end return debug.traceback(e) end)
    if ok then
        T.passed = T.passed + 1
    elseif type(why) == "table" and why.skip then
        -- Not run, so not passed: said here, and again by tests/run.lua at the end.
        io.write("SKIP " .. name .. ": " .. why.skip .. "\n")
    else
        T.failed = T.failed + 1
        io.write("FAIL " .. name .. "\n     " .. tostring(why) .. "\n")
    end
end

function T.eq(got, want, what)
    if got ~= want then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

function T.near(got, want, tolerance, what)
    if tolerance == nil then tolerance = 1e-6 end
    if type(got) ~= "number" or type(want) ~= "number" or got ~= got or want ~= want
        or type(tolerance) ~= "number" or tolerance ~= tolerance
        or not (math.abs(got - want) <= tolerance) then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

-- A test that cannot run here (it needs the game's media folder, say) calls this: it is reported as skipped, not as passed.
function T.skip(why) error({ skip = why }, 0) end

-- The last line a spec prints, and its exit status.
function T.finish()
    io.write(string.format("%d passed, %d failed\n", T.passed, T.failed))
    -- KA_TEST_ONLY naming no test is a mistake, not a pass.
    if only and matched == 0 then
        io.write("FAIL no test's name holds KA_TEST_ONLY (" .. only .. ")\n")
        os.exit(1)
    end
    os.exit(T.failed == 0 and 0 or 1)
end

-- Puts the game's logging out of the way, as every spec wants: it returns the module.
function T.quietLog()
    local Log = require "KnoxAtlas/Log"
    Log.sink = function() end
    return Log
end

-- An in-memory file system, a server with a reset number, a world with a name, and the
-- game's mod data, as the Store and the modules over it see them. The state is kept by the
-- spec, which hands over a function for each piece it changes during a test (the others
-- are fresh and fixed): files() -> { path = text }, resetId() -> string, worldName() -> string.
-- Mod data is the global `modData`, which a test may replace.
function T.installGame(get)
    get = get or {}
    local own = {}
    local function files() return get.files and get.files() or own end
    function getFileWriter(path)
        local buf = {}
        return { write = function(_, s) buf[#buf + 1] = s end, close = function() files()[path] = table.concat(buf) end }
    end
    function getFileReader(path)
        local text = files()[path]
        if not text then return nil end
        local lines, i = {}, 0
        for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
        return { readLine = function() i = i + 1 return lines[i] end, close = function() end }
    end
    function isClient() return false end
    function getServerOptions()
        return { getOptionByName = function(_, name)
            return name == "ResetID" and { getValue = function() return get.resetId and get.resetId() or "7" end } or nil
        end }
    end
    modData = {}
    ModData = { getOrCreate = function(tag) modData[tag] = modData[tag] or {} return modData[tag] end }
    function getTimestamp() return 1700000000 + math.random(1e6) end
    function ZombRand(n) return math.random(n) - 1 end
    function getWorld()
        return { getGameMode = function() return "Sandbox" end, getWorld = function() return get.worldName and get.worldName() or "Test" end }
    end
end

-- The fonts and texts the panels' Theme asks the game for when a ui module is loaded.
function T.installFonts()
    UIFont = { Small = 1, Medium = 2, Large = 3 }
    getTextManager = function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
    getText = function(k) return k end
    -- The screen and the context menu's font option the game's core gives (a 1920 px screen; the menu's default font, Medium).
    getCore = function() return { getScreenWidth = function() return 1920 end, getScreenHeight = function() return 1080 end,
        getOptionContextMenuFont = function() return "Medium" end, getOptionMeasurementFormat = function() return "Metric" end } end
end

-- Loads a module that loads Game, which sets Route.env and Trip.env of its own, and puts back
-- the ones the spec had set.
function T.loadKeepingEnv(name)
    local Route, Trip = require "KnoxAtlas/Route", require "KnoxAtlas/Trip"
    local routeEnv, tripEnv = Route.env, Trip.env
    local loaded = require(name)
    Route.env, Trip.env = routeEnv, tripEnv
    return loaded
end

-- The game's Java lists, items, rooms and buildings, as far as the modules call them.
local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end
local function item(name, full, category, obsolete)
    return { getDisplayName = function() return name end, getFullName = function() return full end, getDisplayCategory = function() return category end,
        getObsolete = function() return obsolete or false end, isHidden = function() return false end }
end
local function room(name) return { getName = function() return name end, getZ = function() return 0 end } end
local function building(x, y, ...)
    local rooms = {}
    for _, n in ipairs({ ... }) do rooms[#rooms + 1] = room(n) end
    return { getRooms = function() return list(rooms) end, getX = function() return x end, getY = function() return y end, getX2 = function() return x + 10 end, getY2 = function() return y + 10 end }
end
T.list, T.item, T.room, T.building = list, item, room, building

-- A street as Roads.build takes it, and the small town the route specs drive on.
local function street(name, width, ...) return { name = name, width = width, pts = { ... } } end
local function town2()
    local Roads = require "KnoxAtlas/Roads"
    Roads.build({ street("Main St", 8, 0, 100, 400, 100), street("A St", 6, 100, 0, 100, 96), street("B St", 6, 300, 0, 300, 96), street("Back St", 6, 97, 0, 303, 0),
        street("Old Railroad", 4, 0, 50, 400, 50), street("Island Rd", 4, 900, 900, 1000, 900) })
end
T.street, T.town2 = street, town2

-- Runs the loot builder over a table of rules, to the end.
local function build(env)
    local Loot = require "KnoxAtlas/Loot"
    env.modifier = env.modifier or function() return 1 end
    local step = Loot.builder(env)
    while not step() do end
end
T.build = build

-- Items, buildings, loot rules, roads: the search index of a small world, built fresh.
function T.index()
    local Items, World, Memory, Places = require "KnoxAtlas/Items", require "KnoxAtlas/World", require "KnoxAtlas/Memory", require "KnoxAtlas/Places"
    local step = Items.builder(list({ item("Claw Hammer", "Base.Hammer", "Tool"), item("Hammer", "Base.HammerX", "Tool"), item("Sledgehammer", "Base.Sledge", "Tool"), item("Nails", "Base.Nails", "Material"),
        item("Nails", "Base.NailsBox", "Material"), item("Old", "Base.Old", "Tool", true) }))
    while not step() do end
    step = World.builder(list({ building(0, 0, "bedroom", "kitchen"), building(1000, 0, "toolstore", "storage", "office"), building(100, 0, "grocerystorage", "grocery", "bathroom"), building(50, 0, "toolstore") }))
    while not step() do end
    build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40, "HammerX", 20 } } }, kitchen = { counter = { rolls = 1, items = { "Nails", 1 } } } } })
    town2() Memory.reset() Places.list, Places.routes = {}, {}
end

return T
