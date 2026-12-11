-- How the runtime is wired to the game's start events. The entry file calls `Boot.install()` at load, which only
-- subscribes (through Hooks, under the module id "core"); the work happens when the game says so:
--   OnGameBoot     the modules' Feature.lua are declared, and each module that works on the main menu (it has a
--                  `boot` function, as Autopilot's Rejoin does) registers those hooks; a module whose switch is off has
--                  its hooks taken out instead
--   OnInitWorld    the world starts (before OnCreatePlayer and OnGameStart: IsoWorld.init fires it, the player is made
--                  at the end of loading): the HUD's persistence is given to UI/Hud (a Data/Store file per local player,
--                  `hud/<number>`) unless a caller did; then Features.boot reads the switches and installs each module that
--                  is on, and the look (`core.size`, `core.contrast`) is applied to Theme, and checked again each second
--   OnInitGlobalModData  the world's mod data is loaded (after OnInitWorld): Data/Owner learns whether this is a new game
--   OnGameStart    a new log session and each module's `gameStart` (its re-wraps, in the place this handler has), once per
--                  module and world: a mod loaded into a running world runs them itself, right after installing; OnSave / OnDisconnect / OnMainMenuEnter flush it; EveryOneMinute writes what is due
--   the clock's tick and the work scheduler's frame (OnTickEvenPaused, OnPostUIDraw) are subscribed by Features.boot
-- Modules are declared by path; one whose Feature.lua is not in this build is skipped.
local Num = require "SecondNature/Core/Lang/Num"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Features = require "SecondNature/Core/Runtime/Features"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Work = require "SecondNature/Core/Runtime/Work"
local Log = require "SecondNature/Core/Runtime/Log"
local Settings = require "SecondNature/Core/Data/Settings"
local Owner = require "SecondNature/Core/Data/Owner"
local State = require "SecondNature/Core/Data/State"
local Store = require "SecondNature/Core/Data/Store"
local Body = require "SecondNature/Core/Body/Body"
local Theme = require "SecondNature/Core/UI/Theme"
local Tables = require "SecondNature/Core/Lang/Tables"

local Boot = {}

-- In the fixed install order. Logistics, Defense and Map join when their slices land.
local PATHS = { "SecondNature/Autopilot/Feature", "SecondNature/Logistics/Feature", "SecondNature/Defense/Feature",
    "SecondNature/Map/Feature" }

-- A module is on unless its switch on the settings page (`modules.<id>`) says otherwise.
function Boot.switch(id) return Settings.get("modules." .. tostring(id)) ~= false end

local declared = {}
Boot.lookTimer = Clock.every(1000)
local core = { Hooks = Hooks, Features = Features, Clock = Clock, Work = Work, Log = Log }

-- What `require` says of a file that is not there (plain Lua, the game, the test interpreter word it differently).
local function absent(message)
    local text = string.lower(tostring(message))
    return text:find("not found", 1, true) ~= nil or text:find("no such", 1, true) ~= nil
        or text:find("nosuchfile", 1, true) ~= nil or text:find("could not find", 1, true) ~= nil
        or text:find("cannot load", 1, true) ~= nil
end

-- Whether the game has loaded this module's file (it runs every client file at load, and lists them). A `require` of a file
-- that is not there prints a warning in the game's console, so an absent module is not asked for. nil: the game cannot say
-- (a test, another loader), and the module is required as before.
local function present(path)
    if type(getLoadedLuaCount) ~= "function" or type(getLoadedLua) ~= "function" then return nil end
    local ok, found = pcall(function()
        local want = "/" .. path .. ".lua"
        for index = 0, Num.of(getLoadedLuaCount(), 0) - 1 do
            local name = tostring(getLoadedLua(index)):gsub("\\", "/")
            if name:sub(-#want) == want then return true end
        end
        return false
    end)
    if ok then return found end
    return nil
end

-- Each path is tried once per Lua state: a module that is absent or fails to load stays out (false) and is not logged again.
function Boot.declare()
    for _, path in ipairs(PATHS) do
        if declared[path] == nil then
            declared[path] = false
            local ok, decl = false, "not found"
            if present(path) ~= false then ok, decl = pcall(require, path) end
            if ok and type(decl) == "table" then
                local made, why = Features.declare(decl)
                if made then
                    declared[path] = made
                else
                    Log.module("boot"):warn("feature.declare.failed", { path = path, why = why })
                end
            elseif not ok and not absent(decl) then
                Log.module("boot"):warn("feature.load.failed", { path = path, why = tostring(decl) })
            end
        end
    end
end

-- The declarations of the modules this build has, in install order.
function Boot.declarations()
    local list = {}
    for _, path in ipairs(PATHS) do
        if declared[path] then list[#list + 1] = declared[path] end
    end
    return list
end

function Boot.gameBoot()
    Boot.declare()
    -- The page is built here, before the game reads the Mod Options values; the values are read now too, so the switches
    -- below see what the player chose (the game reads them again when it builds its options screen).
    Settings.register(Boot.declarations())
    Settings.load()
    -- A page saved by an older version is brought up to date before anything reads it.
    Settings.upgrade()
    for _, path in ipairs(PATHS) do
        local decl = declared[path]
        if decl and type(decl.boot) == "function" then
            -- The switch is read each time, so what the menu hooks do follows it: off takes them out, on puts them back.
            if Boot.switch(decl.id) == false then
                Hooks.off(decl.id)
            else
                Hooks.enable(decl.id)
                Log.guard("boot:" .. decl.id, decl.boot, core)
            end
        end
    end
end

-- The look is the whole mod's (core.size, core.contrast), whatever modules are on. `force` applies it even when Theme has it.
function Boot.look(force)
    local size, contrast = Settings.get("core.size"), Settings.get("core.contrast")
    if force or size ~= Theme.size() or contrast ~= Theme.contrast() then Theme.apply(size, contrast) end
end

-- Every frame, after the clock's tick: the look is read again once a second.
function Boot.frame()
    if Boot.lookTimer:due() then Boot.look() end
end

-- The HUD frames' settings: one Data/Store file per local player.
local function hudPath(num) return "hud/" .. tostring(num) end

function Boot.hud()
    local Hud = require "SecondNature/Core/UI/Hud"
    if Hud.configured then return end
    Hud.configure({
        load = function(num) return (Store.load(hudPath(num), "tagged")) end,
        save = function(num, values, done)
            local copy = {}
            Tables.assign(copy, values)
            Store.queueSave(hudPath(num), copy, "tagged", done and function(out) done(out.ok == true) end)
        end,
    })
end

local started = {}   -- module id -> true: its `gameStart` has run in this world

function Boot.initWorld()
    Owner.begin()
    Body.keys(Owner.character)
    started = {}
    Boot.declare()
    Settings.register(Boot.declarations())
    -- (Before the modules install: a piece made then, as in a world the mod is loaded into, already reads and keeps its settings.)
    Log.guard("boot:hud", Boot.hud)
    Features.boot({ switch = Boot.switch, core = core, each = Boot.frame })
    Boot.look(true)
end

local function version(id)
    local mod = getModInfoByID and getModInfoByID(id)
    return mod and mod.getModVersion and mod:getModVersion()
end

function Boot.session()
    Log.session(string.format("Second Nature %s | game %s | %s", tostring(version("SecondNature") or "?"),
        getCore and getCore().getVersionNumber and tostring(getCore():getVersionNumber()) or "?",
        isClient and isClient() and "multiplayer client" or "singleplayer"))
end

-- OnGameStart: a new log session, then each installed module's `gameStart` (what it puts in again at the world's
-- start). This handler is subscribed when the mod loads, so a module's refresh keeps the place it always had among the
-- other mods' OnGameStart handlers.
function Boot.startModules()
    for _, path in ipairs(PATHS) do
        local decl = declared[path]
        if decl and type(decl.gameStart) == "function" and Features.on(decl.id) and not started[decl.id] then
            started[decl.id] = true
            Log.guard("boot:" .. decl.id .. ":start", decl.gameStart, core)
        end
    end
end

function Boot.gameStart()
    Boot.session()
    Boot.startModules()
end

-- OnInitGlobalModData comes after OnInitWorld, when the world's mod data is loaded, and says whether this is a new game
-- (Data/Owner makes a new world id then, and keeps the saved one otherwise).
function Boot.globalModData(isNewGame) Owner.begin(isNewGame == true) end

-- Save, disconnect: the log, what the survivors keep (Data/State) and, on a server, the clock the world key is checked against.
function Boot.flush()
    Log.flush()
    State.flush()
    Owner.stamp()
end

-- A body's safety ladder, let go before its record (a failure here must not keep the record).
local function letGo(body) pcall(require("SecondNature/Core/Safety/Ladder").forget, body) end

-- A character that died is no longer a body to keep (Kahlua's weak tables are strong: a record is dropped on purpose).
-- Its safety ladder is let go first (Safety/Ladder.forget: the rung holding it is told, a countdown's banner leaves the
-- screen), or the banner would stay up attached to a record nobody can reach.
function Boot.died(character)
    local body = Body.known(character)
    if body then letGo(body) end
    Body.forget(character)
end

-- The world is going away (back to the main menu, or the server's connection ended): every body record goes with it,
-- each body's safety ladder let go first.
function Boot.disconnect()
    Boot.flush()
    for body in Body.all() do letGo(body) end
    Body.clear()
end

function Boot.menu()
    Log.flush()
    for body in Body.all() do letGo(body) end
    Body.clear()
end

-- Every minute: what the log has waiting, and the survivors' files that failed or waited too long.
function Boot.minute()
    Log.flushDue()
    State.tick()
end

function Boot.install()
    Hooks.on("core", "OnGameBoot", Boot.gameBoot, "boot")
    Hooks.on("core", "OnInitWorld", Boot.initWorld, "world")
    Hooks.on("core", "OnInitGlobalModData", Boot.globalModData, "world.data")
    Hooks.on("core", "OnGameStart", Boot.gameStart, "start")
    Hooks.on("core", "OnSave", Boot.flush, "log.save")
    Hooks.on("core", "OnDisconnect", Boot.disconnect, "log.disconnect")
    Hooks.on("core", "OnMainMenuEnter", Boot.menu, "log.menu")
    Hooks.on("core", "OnPlayerDeath", Boot.died, "body.died")
    Hooks.on("core", "EveryOneMinute", Boot.minute, "log.due")
    -- A loader that brings the mod in after the game has booted and a world is running (a server that does not list
    -- it) will not see those events again: boot now.
    local ok, player = pcall(function() return getSpecificPlayer and getSpecificPlayer(0) end)
    if ok and player then
        Boot.gameBoot()
        Boot.initWorld()
        -- Nor will OnGameStart come: what it does for each module is done here, once.
        Boot.session()
        Boot.startModules()
    end
end

return Boot
