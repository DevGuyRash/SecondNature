-- The harness every Map spec starts from, in both lanes (plain Lua 5.1 and the game's Kahlua):
--   local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
-- A spec file runs in a Lua process of its own (plain: tests/map/run.lua; verify runs each one as a check), so what it
-- puts in place (stand-ins for the game, loaded modules, globals) cannot reach another. A spec ends with T.finish(), which
-- prints "N passed, M failed" and fails the process when a test failed. A stand-in is a function that puts a fresh copy in
-- place; nothing here keeps state between specs. Expected values never come from the code under test.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")

if package and package.path and package.path ~= "" then
    package.path = "tests/?.lua;mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
end

local T = { failed = 0, passed = 0, S = S }
local say = print

-- Plain Lua can read the environment, the file system and the debugger; the game's Kahlua has none of them. A spec that
-- needs one says so with T.plain(why) at the top: in Kahlua it is reported as skipped (not as passed), and verify lists it.
T.isPlain = (io ~= nil and io.open ~= nil and debug ~= nil and debug.sethook ~= nil and os ~= nil and os.getenv ~= nil) and true or false

-- With SN_MAP_TEST_ONLY set, only the tests whose name holds that text run (plain Lua): for working on one test of a long spec
-- by hand. verify never sets it, and a test that relies on one before it may fail alone.
local only = T.isPlain and os.getenv("SN_MAP_TEST_ONLY") or nil
local matched = 0

local function describe(e)
    if type(e) == "table" and e.skip then return e end
    if debug and debug.traceback then return debug.traceback(tostring(e)) end
    return tostring(e)
end

function T.test(name, fn)
    if only and not name:find(only, 1, true) then return end
    matched = matched + 1
    -- Kahlua has no xpcall: a failure there says its message only.
    local ok, why
    if xpcall then ok, why = xpcall(fn, describe) else ok, why = pcall(fn) end
    if ok then
        T.passed = T.passed + 1
    elseif type(why) == "table" and why.skip then
        T.skipped = (T.skipped or 0) + 1
        say("SKIP " .. name .. ": " .. why.skip)
    else
        T.failed = T.failed + 1
        say("FAIL " .. name .. "\n     " .. tostring(why))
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

-- A test that cannot run here calls this: it is reported as skipped, not as passed.
function T.skip(why) error({ skip = why }, 0) end

-- A spec that needs plain Lua (io, os, the debugger) as a whole: in Kahlua it ends here as skipped.
function T.plain(why)
    if T.isPlain then return end
    say("SKIP the whole spec: " .. why .. " (plain Lua only)")
    say("0 passed, 0 failed")
    return false
end

-- The last line a spec prints, and its exit status.
function T.finish()
    say(string.format("%d passed, %d failed", T.passed, T.failed))
    if only and matched == 0 then
        say("FAIL no test's name holds SN_MAP_TEST_ONLY (" .. only .. ")")
        if os and os.exit then os.exit(1) end
        error("no test matched")
    end
    if T.failed > 0 then
        if os and os.exit then os.exit(1) end
        error(T.failed .. " test(s) failed")
    end
end

-- Puts the module's logging out of the way, as every spec wants: it returns the module's logger.
function T.quietLog()
    local Log = require "SecondNature/Core/Runtime/Log"
    local logger = Log.module("map")
    logger:setLevel("off")
    return logger
end

-- The game's file API and clock (core support's S.game), a world with a name and a server with a reset number, and the game's
-- mod data, as Core/Data/Owner and Core/Data/Store see them. Returns the game table (`game.files`, `game.now`, ...); `get`
-- may give `resetId()` and `worldName()` to change them during a test. The world key a spec then gets is `Owner.world()`.
function T.installGame(get)
    get = get or {}
    local game = S.game()
    game.now = 1700000000000
    function isClient() return false end
    function getServerOptions()
        return { getOptionByName = function(_, name)
            return name == "ResetID" and { getValue = function() return get.resetId and get.resetId() or "7" end } or nil
        end }
    end
    game.modData = {}
    ModData = { getOrCreate = function(tag) game.modData[tag] = game.modData[tag] or {} return game.modData[tag] end }
    function ZombRand(n) return 0 end
    function getWorld()
        return { getGameMode = function() return "Sandbox" end, getWorld = function() return get.worldName and get.worldName() or "Test" end }
    end
    function getGameTime() return { getWorldAgeHours = function() return 100 end } end
    return game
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
    local Roads = require "SecondNature/Map/Roads"
    Roads.build({ street("Main St", 8, 0, 100, 400, 100), street("A St", 6, 100, 0, 100, 96), street("B St", 6, 300, 0, 300, 96), street("Back St", 6, 97, 0, 303, 0),
        street("Old Railroad", 4, 0, 50, 400, 50), street("Island Rd", 4, 900, 900, 1000, 900) })
end
T.street, T.town2 = street, town2

-- Runs the loot builder over a table of rules, to the end.
function T.build(env)
    local Loot = require "SecondNature/Map/Loot"
    env.modifier = env.modifier or function() return 1 end
    local step = Loot.builder(env)
    while not step() do end
end

-- Items, buildings, loot rules, roads: the search index of a small world, built fresh.
function T.index()
    local Items, World, Memory, Places = require "SecondNature/Map/Items", require "SecondNature/Core/World/Buildings", require "SecondNature/Core/World/Memory", require "SecondNature/Map/Places"
    local step = Items.builder(list({ item("Claw Hammer", "Base.Hammer", "Tool"), item("Hammer", "Base.HammerX", "Tool"), item("Sledgehammer", "Base.Sledge", "Tool"), item("Nails", "Base.Nails", "Material"),
        item("Nails", "Base.NailsBox", "Material"), item("Old", "Base.Old", "Tool", true) }))
    while not step() do end
    step = World.builder(list({ building(0, 0, "bedroom", "kitchen"), building(1000, 0, "toolstore", "storage", "office"), building(100, 0, "grocerystorage", "grocery", "bathroom"), building(50, 0, "toolstore") }))
    while not step() do end
    T.build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40, "HammerX", 20 } } }, kitchen = { counter = { rolls = 1, items = { "Nails", 1 } } } } })
    town2() Memory.reset() Places.list, Places.routes = {}, {}
end

-- Loads a module that loads Game, which sets Route.env and Trip.env of its own, and puts back the ones the spec had set.
function T.loadKeepingEnv(name)
    local Route, Trip = require "SecondNature/Map/Route", require "SecondNature/Map/Trip"
    local routeEnv, tripEnv = Route.env, Trip.env
    local loaded = require(name)
    Route.env, Trip.env = routeEnv, tripEnv
    return loaded
end

-- The game's UI classes and fonts as the core's doubles give them (Kit, Theme and Menu load over them): what a module that
-- loads Game (which loads the core's Kit) needs. Returns the doubles.
function T.installUI()
    return S.load("core/ui/doubles.lua")
end

-- A seeded pseudo-random source (the game's Kahlua has no math.random or math.randomseed): the same numbers in both lanes.
-- `r()` is in [0, 1), `r(n)` a whole number in 1..n, `r(lo, hi)` a whole number in lo..hi (Lehmer's 16807 generator, exact in doubles).
function T.seeded(seed)
    local state = (seed or 1) % 2147483646 + 1
    return function(lo, hi)
        state = (state * 16807) % 2147483647
        local unit = (state - 1) / 2147483646
        if lo == nil then return unit end
        if hi == nil then lo, hi = 1, lo end
        return lo + math.floor(unit * (hi - lo + 1))
    end
end

-- The module's words as a stand-in game gives them: the id without its prefix, the arguments in brackets ("turnIn(a,b)").
-- Other texts (the game's own) come back as their key.
function T.keyWords()
    getTextOrNull = nil
    getText = function(key, ...)
        local id = string.match(key, "^UI_SecondNature_map_(.*)$")
        if not id then return key end
        local args = { ... }
        for i = 1, #args do args[i] = tostring(args[i]) end
        return id .. "(" .. table.concat(args, ",") .. ")"
    end
end

-- The mod's own English, as the game's getText gives it (%1 and %2 put in), so that what is checked is what the player reads.
-- Plain Lua only (the game's Lua has no files): returns the table of strings, or nil in Kahlua.
function T.englishWords()
    if not T.isPlain then return nil end
    local Json = require "SecondNature/Core/Lang/Json"
    local file = assert(io.open("mods/SecondNature/common/media/lua/shared/Translate/EN/UI.json", "r"))
    local strings = assert(Json.decode(file:read("*a")))
    file:close()
    getTextOrNull = function(key) return strings[key] end
    getText = function(key, ...)
        local text = strings[key]
        if text == nil then return key end
        local args = { ... }
        return (string.gsub(text, "%%(%d)", function(n) local v = args[tonumber(n)] return v ~= nil and tostring(v) or "" end))
    end
    return strings
end

-- One local player, as the Body service finds it (the character the keyboard and mouse belong to): where it stands and no vehicle,
-- unless the fields say otherwise.
function T.localPlayer(fields)
    require("SecondNature/Core/Body/Body").clear()
    local p = { x = 0, y = 0, z = 0 }
    for k, v in pairs(fields or {}) do p[k] = v end
    p.getX = p.getX or function() return p.x end
    p.getY = p.getY or function() return p.y end
    p.getZ = p.getZ or function() return p.z end
    p.getPlayerNum = p.getPlayerNum or function() return 0 end
    p.isLocalPlayer = p.isLocalPlayer or function() return true end
    p.getVehicle = p.getVehicle or function() return nil end
    p.isDead = p.isDead or function() return false end
    getNumActivePlayers = function() return 1 end
    getSpecificPlayer = function(index) if index == 0 then return p end return nil end
    return p
end

-- The core's UI doubles with what the Map panels also ask of the game: the text entry's getInternalText (the game's
-- ISTextEntryBox has it), and the words the player is told above their head (HaloTextHelper) kept in `D.told` (the bad ones in
-- `D.toldBad`, as the text the game would show). Words are the keys with their arguments ("turnIn(a,b)") until a spec asks for
-- the mod's English.
function T.ui()
    local D = S.load("core/ui/doubles.lua")
    function ISTextEntryBox:getInternalText() return self.text end
    function ISUIElement:getBottom() return self.y + self.height end
    function ISUIElement:getRight() return self.x + self.width end
    -- The game's core also knows the measurement format the player chose (Metric unless a spec says D.options.units).
    local core = getCore
    function getCore()
        local c = core()
        c.getOptionMeasurementFormat = function() return D.options.units or "Metric" end
        c.getVersion = function() return "42.0" end
        return c
    end
    D.told, D.toldBad = {}, {}
    HaloTextHelper = {
        addGoodText = function(_, text) D.told[#D.told + 1] = text end,
        addBadText = function(_, text) D.told[#D.told + 1] = text D.toldBad[#D.toldBad + 1] = text end,
    }
    T.keyWords()
    return D
end

-- The module's log written down: puts a logger that keeps what it is told in place of `logger`'s four writers (the one
-- T.quietLog gives) and returns the list of lines (each the event's name, then its fields as key="value") and a function that
-- puts the logger back. For a spec that checks what the module says about itself.
function T.captureLog(logger)
    local lines, saved, levels = {}, {}, { "detail", "event", "warn", "error" }
    for _, level in ipairs(levels) do
        saved[level] = rawget(logger, level)
        logger[level] = function(_, name, fields)
            local parts = { tostring(name) }
            local keys = {}
            for k in pairs(fields or {}) do keys[#keys + 1] = tostring(k) end
            table.sort(keys)
            for _, k in ipairs(keys) do parts[#parts + 1] = k .. '="' .. tostring(fields[k]) .. '"' end
            lines[#lines + 1] = table.concat(parts, " ")
        end
    end
    return lines, function() for _, level in ipairs(levels) do logger[level] = saved[level] end end
end

-- The save of the game (Game.save) run to its end, as a spec that looks at the disk afterwards needs it: Game.save starts it as a job
-- within the frame's budget, and this finishes the job at once (the run's own step, as Work.finish does for any step).
function T.fullSave(Game, why)
    local Work = require "SecondNature/Core/Runtime/Work"
    local run = Game.save(why)
    if run and not run.finished then
        Work.cancel("map.fullSave")
        Work.finish(run.step)
    end
    return run
end

return T
