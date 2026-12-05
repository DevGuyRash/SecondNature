-- How the runtime is wired to the game's start events. The entry file calls `Boot.install()` at load, which only
-- subscribes (through Hooks, under the module id "core"); the work happens when the game says so:
--   OnGameBoot     the modules' Feature.lua are declared, and each module that works on the main menu (it has a
--                  `boot` function, as Autopilot's Rejoin does) registers those hooks; a module whose switch is off has
--                  its hooks taken out instead
--   OnInitWorld    the world starts (before OnCreatePlayer and OnGameStart: IsoWorld.init fires it, the player is made
--                  at the end of loading): Features.boot reads the switches and installs each module that is on
--   OnGameStart    a new log session; OnSave / OnDisconnect / OnMainMenuEnter flush it; EveryOneMinute writes what is due
--   OnTickEvenPaused, OnPostUIDraw   the work scheduler's frame (the clock's tick is subscribed by Features.boot)
-- Modules are declared by path; one whose Feature.lua is not in this build is skipped.
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Features = require "SecondNature/Core/Runtime/Features"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Work = require "SecondNature/Core/Runtime/Work"
local Log = require "SecondNature/Core/Runtime/Log"

local Boot = {}

-- In the fixed install order. Logistics, Defense and Map join when their slices land.
local PATHS = { "SecondNature/Autopilot/Feature", "SecondNature/Logistics/Feature", "SecondNature/Defense/Feature",
    "SecondNature/Map/Feature" }

-- The settings page and the former-mod check come in later slices: every module is on, none in conflict.
function Boot.switch(id) return true end
function Boot.conflict(id) return nil end

local declared = {}
local core = { Hooks = Hooks, Features = Features, Clock = Clock, Work = Work, Log = Log }

-- What `require` says of a file that is not there (plain Lua, the game, the test interpreter word it differently).
local function absent(message)
    local text = string.lower(tostring(message))
    return text:find("not found", 1, true) ~= nil or text:find("no such", 1, true) ~= nil
        or text:find("nosuchfile", 1, true) ~= nil or text:find("could not find", 1, true) ~= nil
        or text:find("cannot load", 1, true) ~= nil
end

-- Each path is tried once per Lua state: a module that is absent or fails to load stays out (false) and is not logged again.
function Boot.declare()
    for _, path in ipairs(PATHS) do
        if declared[path] == nil then
            declared[path] = false
            local ok, decl = pcall(require, path)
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

function Boot.gameBoot()
    Boot.declare()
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

function Boot.initWorld()
    Boot.declare()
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

-- Frame budgets for the work scheduler, in milliseconds: what jobs the player waits on may take, and what
-- background jobs may take when none of those waits.
Boot.FRONT_MS, Boot.BACK_MS = 10, 4

function Boot.install()
    Hooks.on("core", "OnGameBoot", Boot.gameBoot, "boot")
    Hooks.on("core", "OnInitWorld", Boot.initWorld, "world")
    Hooks.on("core", "OnGameStart", Boot.session, "log.session")
    Hooks.on("core", "OnSave", Log.flush, "log.save")
    Hooks.on("core", "OnDisconnect", Log.flush, "log.disconnect")
    Hooks.on("core", "OnMainMenuEnter", Log.flush, "log.menu")
    Hooks.on("core", "EveryOneMinute", Log.flushDue, "log.due")
    Hooks.on("core", "OnTickEvenPaused", function() Work.tick(Boot.FRONT_MS, Boot.BACK_MS) end, "work.tick")
    Hooks.on("core", "OnPostUIDraw", Work.endFrame, "work.frame")
    -- A loader that brings the mod in after the game has booted and a world is running (a server that does not list
    -- it) will not see those events again: boot now.
    local ok, player = pcall(function() return getSpecificPlayer and getSpecificPlayer(0) end)
    if ok and player then
        Boot.gameBoot()
        Boot.initWorld()
    end
end

return Boot
