-- How the runtime is wired to the game's start events. The entry file calls `Boot.install()` at load, which only
-- subscribes (through Hooks, under the module id "core"); the work happens when the game says so:
--   OnGameBoot     the modules' Feature.lua are declared, and each module that works on the main menu (it has a
--                  `boot` function, as Autopilot's Rejoin does) registers those hooks; a module whose switch is off has
--                  its hooks taken out instead
--   OnInitWorld    the world starts (before OnCreatePlayer and OnGameStart: IsoWorld.init fires it, the player is made
--                  at the end of loading): Features.boot reads the switches and installs each module that is on
--   OnInitGlobalModData  the world's mod data is loaded (after OnInitWorld): Data/Owner learns whether this is a new game
--   OnGameStart    a new log session and each module's `gameStart` (its re-wraps, in the place this handler has); OnSave / OnDisconnect / OnMainMenuEnter flush it; EveryOneMinute writes what is due
--   the clock's tick and the work scheduler's frame (OnTickEvenPaused, OnPostUIDraw) are subscribed by Features.boot
-- Modules are declared by path; one whose Feature.lua is not in this build is skipped.
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Features = require "SecondNature/Core/Runtime/Features"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Work = require "SecondNature/Core/Runtime/Work"
local Log = require "SecondNature/Core/Runtime/Log"
local Settings = require "SecondNature/Core/Data/Settings"
local Legacy = require "SecondNature/Core/Data/Legacy"
local Owner = require "SecondNature/Core/Data/Owner"
local State = require "SecondNature/Core/Data/State"

local Boot = {}

-- In the fixed install order. Logistics, Defense and Map join when their slices land.
local PATHS = { "SecondNature/Autopilot/Feature", "SecondNature/Logistics/Feature", "SecondNature/Defense/Feature",
    "SecondNature/Map/Feature" }

-- A module is on unless its switch on the settings page (`modules.<id>`) says otherwise, and stays off while the former mod
-- it replaces is enabled (Data/Legacy).
function Boot.switch(id) return Settings.get("modules." .. tostring(id)) ~= false end
function Boot.conflict(id) return Legacy.conflict(id) end

local declared = {}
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
        for index = 0, tonumber(tostring(getLoadedLuaCount())) - 1 do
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
    Settings.register(Boot.declarations(), { conflict = Boot.conflict })
    Settings.load()
    -- The former mods' settings (Rejoin's among them) are carried over before any module's menu hooks run, so a first launch
    -- honours a player who turned a thing off or changed it.
    Legacy.settings()
    Legacy.machine()
    for _, path in ipairs(PATHS) do
        local decl = declared[path]
        if decl and type(decl.boot) == "function" then
            -- The switch is read each time, so what the menu hooks do follows it: off takes them out, on puts them back.
            if Boot.switch(decl.id) == false or Boot.conflict(decl.id) ~= nil then
                Hooks.off(decl.id)
            else
                Hooks.enable(decl.id)
                Log.guard("boot:" .. decl.id, decl.boot, core)
            end
        end
    end
end

function Boot.initWorld()
    Owner.begin()
    Boot.declare()
    Settings.register(Boot.declarations(), { conflict = Boot.conflict })
    -- The former mods' settings and key bindings carry over before the switches are read (what could not be written at the
    -- menu is tried again).
    Legacy.settings()
    Features.boot({ switch = Boot.switch, conflict = Boot.conflict, core = core })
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
function Boot.gameStart()
    Boot.session()
    Boot.worldDone = Legacy.world() == true
    for _, path in ipairs(PATHS) do
        local decl = declared[path]
        if decl and type(decl.gameStart) == "function" and Features.on(decl.id) then
            Log.guard("boot:" .. decl.id .. ":start", decl.gameStart, core)
        end
    end
end

-- OnInitGlobalModData comes after OnInitWorld, when the world's mod data is loaded, and says whether this is a new game
-- (Data/Owner makes a new world id then, and keeps the saved one otherwise).
function Boot.globalModData(isNewGame)
    Owner.begin(isNewGame == true)
    -- Before any key is made from the world's id: KnoxAtlas's, if the world has one (and it is not enabled beside us).
    Legacy.adoptWorld()
    if isNewGame == true then Legacy.newGame() end
end

-- Save, disconnect: the log, what the survivors keep (Data/State) and, on a server, the clock the world key is checked against.
function Boot.flush()
    Log.flush()
    State.flush()
    Owner.stamp()
end

-- Every minute: what the log has waiting, and the survivors' files that failed or waited too long.
function Boot.minute()
    Log.flushDue()
    State.tick()
    -- The files of the world itself, once its key is known (a server's takes a while).
    if not Boot.worldDone then Boot.worldDone = Legacy.world() == true end
end

function Boot.install()
    Hooks.on("core", "OnGameBoot", Boot.gameBoot, "boot")
    Hooks.on("core", "OnInitWorld", Boot.initWorld, "world")
    Hooks.on("core", "OnInitGlobalModData", Boot.globalModData, "world.data")
    Hooks.on("core", "OnGameStart", Boot.gameStart, "start")
    Hooks.on("core", "OnSave", Boot.flush, "log.save")
    Hooks.on("core", "OnDisconnect", Boot.flush, "log.disconnect")
    Hooks.on("core", "OnMainMenuEnter", Log.flush, "log.menu")
    Hooks.on("core", "EveryOneMinute", Boot.minute, "log.due")
    -- A loader that brings the mod in after the game has booted and a world is running (a server that does not list
    -- it) will not see those events again: boot now.
    local ok, player = pcall(function() return getSpecificPlayer and getSpecificPlayer(0) end)
    if ok and player then
        Boot.gameBoot()
        Boot.initWorld()
    end
end

return Boot
