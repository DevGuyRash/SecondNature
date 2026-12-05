-- Runtime/Boot: how the entry file wires the runtime to the game's start events, over the real Hooks, Features, Work,
-- Clock and Log and a recording `Events`. The order of the game's events is read from its Java (IsoWorld.init fires
-- OnInitWorld during loading; GameLoadingState.exit fires OnCreatePlayer; IngameState.enter fires OnGameStart).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
S.game()
local eq, check = S.eq, S.check
local EVENTS = { "OnGameBoot", "OnInitWorld", "OnGameStart", "OnCreatePlayer", "OnSave", "OnDisconnect", "OnMainMenuEnter",
    "OnInitGlobalModData", "EveryOneMinute", "OnTickEvenPaused", "OnPostUIDraw", "OnPlayerUpdate" }

-- A fresh runtime, an optional world already running, and the declarations the test offers by path.
local function runtime(offered, world)
    S.game()
    S.clock(5000)
    local game = S.events(EVENTS)
    local Log = S.fresh "SecondNature/Core/Runtime/Log"
    local calls = { flush = 0, due = 0, session = {} }
    local flush, due, session = Log.flush, Log.flushDue, Log.session
    Log.flush = function(...) calls.flush = calls.flush + 1 return flush(...) end
    Log.flushDue = function(...) calls.due = calls.due + 1 return due(...) end
    Log.session = function(text, ...) calls.session[#calls.session + 1] = text return session(text, ...) end
    for _, name in ipairs({ "Hooks", "Clock", "Work", "Features" }) do S.fresh("SecondNature/Core/Runtime/" .. name) end
    for _, name in ipairs({ "Store", "Owner", "State", "Settings", "Legacy" }) do S.fresh("SecondNature/Core/Data/" .. name) end
    S.fresh "SecondNature/Core/Runtime/Boot"
    for _, path in ipairs({ "Autopilot", "Logistics", "Defense", "Map" }) do
        package.loaded["SecondNature/" .. path .. "/Feature"] = nil
        package.preload["SecondNature/" .. path .. "/Feature"] = offered[path]
    end
    getSpecificPlayer = world and function() return {} end or nil
    SecondNature, package.loaded["SecondNature"] = nil, nil
    return game, Log, calls
end

local booted, installed = 0, 0
local function feature(id)
    return function()
        return { id = id, title = id, boot = function(core) booted = booted + 1 check(core.Hooks and core.Work, "boot gets the core") end,
            install = function(core) installed = installed + 1 check(core.Features, "install gets the core") end }
    end
end

-- Loading the entry file subscribes the runtime's own events and nothing else, and loads no module.
local game, Log, calls = runtime({ Autopilot = feature("autopilot") })
require "SecondNature"
local once = { OnGameBoot = 1, OnInitWorld = 1, OnInitGlobalModData = 1, OnGameStart = 1, OnSave = 1, OnDisconnect = 1, OnMainMenuEnter = 1,
    EveryOneMinute = 1 }
for _, name in ipairs(EVENTS) do eq(game.count(name), once[name] or 0, "the entry file subscribes " .. name) end
eq(package.loaded["SecondNature/Autopilot/Feature"], nil, "no module is loaded at load")
eq(booted + installed, 0, "and none started")

-- The game boots: modules are declared and the one that works on the main menu boots; absent modules are skipped.
game.fire("OnGameBoot")
eq(booted, 1, "the module boots at OnGameBoot")
eq(installed, 0, "but is not installed before a world")
local Features = require "SecondNature/Core/Runtime/Features"
eq(#Features.status(), 1, "only the module that exists is declared")
eq(#Log.module("boot"):recent(100, "feature.load.failed"), 0, "an absent Feature.lua is not a failure")
game.fire("OnGameBoot")
eq(booted, 2, "each boot of the game boots the menu hooks again")

-- A world starts: the module installs once, the clock runs from the runtime's tick, the work scheduler from the same.
game.fire("OnInitWorld")
eq(installed, 1, "installed when the world starts")
check(Features.on("autopilot"), "and on")
local Clock, Work = require "SecondNature/Core/Runtime/Clock", require "SecondNature/Core/Runtime/Work"
local steps, finished = 0, false
Work.add("test.background", function() steps = steps + 1 return true end, function() finished = true end)
eq(steps, 0, "a background job waits for the frame")
game.fire("OnTickEvenPaused")
check(steps >= 1 and finished, "the frame's tick runs it")
eq(game.count("OnTickEvenPaused"), 2, "one tick handler for the clock and one for the work scheduler, once each")
eq(game.count("OnPostUIDraw"), 1, "and one end of frame")
local frame = Work.frame
game.fire("OnPostUIDraw")
eq(Work.frame, frame + 1, "the end of drawing ends the frame")
frame = Work.frame
game.fire("OnTickEvenPaused")
game.fire("OnPostUIDraw")
eq(Work.frame, frame + 1, "one tick of the scheduler per frame, not two")
local at = Clock.now()
S.clock(5000 + 40)
game.fire("OnTickEvenPaused")
eq(Clock.now(), at + 40, "the clock advances from the same tick")
game.fire("OnInitWorld")
eq(installed, 1, "the next world does not install again")

-- The game's start, save, disconnect and menu entry write the log.
game.fire("OnGameStart")
eq(#calls.session, 1, "a new log session at game start")
check(calls.session[1]:find("^Second Nature "), "headed with the mod's name")
-- What the survivors keep is written on save and disconnect and retried every minute; the world's key learns of a new game.
local State, Owner = require "SecondNature/Core/Data/State", require "SecondNature/Core/Data/Owner"
local kept = { flush = 0, tick = 0, stamp = 0, began = {} }
local flush, tick, stamp, begin = State.flush, State.tick, Owner.stamp, Owner.begin
State.flush = function(...) kept.flush = kept.flush + 1 return flush(...) end
State.tick = function(...) kept.tick = kept.tick + 1 return tick(...) end
Owner.stamp = function(...) kept.stamp = kept.stamp + 1 return stamp(...) end
Owner.begin = function(new) kept.began[#kept.began + 1] = tostring(new) return begin(new) end
game.fire("OnInitGlobalModData", true)
eq(kept.began[#kept.began], "true", "the world's mod data loaded: Owner is told it is a new game")
game.fire("OnInitGlobalModData", false)
eq(kept.began[#kept.began], "false", "or not")
game.fire("OnInitWorld")
eq(kept.began[#kept.began], "nil", "a world starting makes it forget what it learned")
local before = calls.flush
game.fire("OnSave")
eq(kept.flush + kept.stamp, 2, "save writes the survivors' file and stamps the server clock")
game.fire("OnDisconnect")
eq(kept.flush + kept.stamp, 4, "so does disconnecting")
kept.flush, kept.stamp = 0, 0
before = calls.flush
game.fire("OnSave")
game.fire("OnDisconnect")
game.fire("OnMainMenuEnter")
eq(calls.flush - before, 3, "flushed on save, disconnect and the main menu")
game.fire("EveryOneMinute")
eq(calls.due, 1, "what is due is written every minute")
eq(kept.tick, 1, "and the survivors' files are looked after")

-- A switch that says off keeps the module from booting and installing; the menu hooks are taken out.
game, Log, calls = runtime({ Autopilot = feature("autopilot") })
booted, installed = 0, 0
local Boot = require "SecondNature/Core/Runtime/Boot"
Boot.switch = function() return false end
require "SecondNature"
game.fire("OnGameBoot")
game.fire("OnInitWorld")
eq(booted + installed, 0, "a module that is off neither boots nor installs")

-- The switch is the settings page's `modules.<id>`: the page is built at OnGameBoot from the declarations (the module's own
-- options in its section), and a world whose switch says off installs nothing.
PZAPI = nil
game, Log, calls = runtime({ Autopilot = function()
    return { id = "autopilot", title = "Autopilot", settings = { { id = "x", kind = "tick", default = true, label = "X" } },
        boot = function() booted = booted + 1 end, install = function() installed = installed + 1 end }
end })
booted, installed = 0, 0
require "SecondNature"
local Settings = require "SecondNature/Core/Data/Settings"
eq(Settings.get("modules.autopilot"), nil, "no page before the game boots")
game.fire("OnGameBoot")
eq(Settings.get("modules.autopilot"), true, "the module's switch is on the page, on by default")
eq(Settings.get("autopilot.x"), true, "and its own option, declared by its Feature.lua")
eq(booted, 1, "booted while the switch is on")
Settings.set("modules.autopilot", false)
game.fire("OnGameBoot")
eq(booted, 1, "a menu boot after the switch went off does not boot it")
game.fire("OnInitWorld")
eq(installed, 0, "a world with the switch off installs nothing")
Settings.set("modules.autopilot", true)
game.fire("OnInitWorld")
eq(installed, 1, "and the next world with it on installs it")

-- A module whose former mod is enabled stays off and says why (Data/Legacy); Autopilot's former id is never a conflict.
local formerMods = { LootBox = true }
getActivatedMods = function() return { contains = function(_, id) return formerMods[id] == true end } end
game, Log, calls = runtime({ Autopilot = feature("autopilot"), Logistics = feature("logistics") })
booted, installed = 0, 0
require "SecondNature"
game.fire("OnGameBoot")
game.fire("OnInitWorld")
eq(installed, 1, "only the module with no former mod enabled installs")
local status = require("SecondNature/Core/Runtime/Features").status()
check(not status[2].on and status[2].why:find("LootBox", 1, true), "the other says which former mod is the reason")
formerMods.LootBox = nil
game.fire("OnInitWorld")
check(require("SecondNature/Core/Runtime/Features").on("logistics"), "and installs at the next world once that mod is gone")

-- The mod's first publication, under the mod id AutoMindful, still installed beside this one: Autopilot stays off, its menu hooks too.
formerMods = { AutoMindful = true }
game, Log, calls = runtime({ Autopilot = feature("autopilot") })
booted, installed = 0, 0
require "SecondNature"
game.fire("OnGameBoot")
game.fire("OnInitWorld")
eq(booted + installed, 0, "the separately installed first release keeps Autopilot off, at the menu and in the world")
formerMods = {}
getActivatedMods = nil

-- The former Rejoin settings are in force before its menu hooks run: a first launch honours a player who turned auto-rejoin off.
do
    local P = S.load("core/data/pzapi.lua")
    local seen
    game, Log, calls = runtime({ Autopilot = function()
        return { id = "autopilot", title = "Autopilot", settings = {
            { id = "autoRejoin", kind = "tick", default = true, label = "Rejoin" },
            { id = "rejoinDelay", kind = "combo", default = "10 seconds", label = "Delay",
                choices = { "At once (0 seconds)", "5 seconds", "10 seconds", "15 seconds", "30 seconds", "60 seconds" } } },
            boot = function()
                local Settings = require "SecondNature/Core/Data/Settings"
                seen = { Settings.get("autopilot.autoRejoin"), Settings.get("autopilot.rejoinDelay") }
            end, install = function() end }
    end })
    local files = S.game()
    P.install(files)
    files.files["ModOptions.ini"] = "tickbox|AutoMindful|autoRejoin|false\r\ncombobox|AutoMindful|rejoinDelay|5\r\n"
    function ZombRand(n) return 4242 end
    local modData = { SecondNature = { world = "5" } }
    ModData = { getOrCreate = function(name) modData[name] = modData[name] or {} return modData[name] end,
        exists = function(name) return modData[name] ~= nil end, get = function(name) return modData[name] end }
    local saveName = "Save"
    function getWorld() return { getWorld = function() return saveName end } end
    function isClient() return false end
    function getServerOptions() return { getOptionByName = function() return nil end } end
    require "SecondNature"
    game.fire("OnGameBoot")
    eq(seen[1], false, "the module's menu boot already sees auto-rejoin switched off")
    eq(seen[2], "30 seconds", "and the delay the player chose (position 5)")

    -- KnoxAtlas's saved world id is taken up when the world's mod data is loaded (OnInitWorld comes before that), before any key
    -- is made from it; the files of the world are carried over once its key is known.
    local imported
    local Legacy = require "SecondNature/Core/Data/Legacy"
    local Owner = require "SecondNature/Core/Data/Owner"
    Legacy.register("map", "world", function(_, ctx) imported = ctx.world return true end)
    modData = { KnoxAtlas = { world = "1234" } }
    game.fire("OnInitWorld")
    game.fire("OnInitGlobalModData", false)
    eq(Owner.world(), "sp-Save-1234", "the world's key is made from the id KnoxAtlas gave it")
    game.fire("OnGameStart")
    eq(imported, "sp-Save-1234", "and a world-scoped file is imported under it when the game starts")
    -- With KnoxAtlas itself enabled Map is off and the id is not taken.
    saveName, modData = "Another", { KnoxAtlas = { world = "1234" } }
    getActivatedMods = function() return { contains = function(_, id) return id == "KnoxAtlas" end } end
    Owner.begin()
    game.fire("OnInitGlobalModData", false)
    check(Owner.world() ~= "sp-Another-1234", "not while KnoxAtlas is enabled")
    getActivatedMods = nil
end

-- The game lists the Lua files it has loaded: a module whose file is not among them is not asked for (a require of a file that is
-- not there prints a warning in the game's console), and one that is, is declared.
do
    game, Log, calls = runtime({ Autopilot = feature("autopilot"), Logistics = feature("logistics") })
    booted, installed = 0, 0
    getLoadedLuaCount = function() return 2 end
    getLoadedLua = function(index)
        return ({ [0] = "C:\\mods\\SecondNature\\common\\media\\lua\\client\\SecondNature\\Autopilot\\Feature.lua",
            [1] = "/x/media/lua/client/SecondNature/Core/Runtime/Boot.lua" })[index]
    end
    require "SecondNature"
    game.fire("OnGameBoot")
    eq(#require("SecondNature/Core/Runtime/Features").status(), 1, "only the module whose file the game loaded is declared")
    eq(package.loaded["SecondNature/Logistics/Feature"], nil, "the absent one is not required at all")
    eq(booted, 1, "and the present one boots")
    getLoadedLuaCount, getLoadedLua = nil, nil
end

-- A Feature.lua that fails to load is logged; the others still start.
game, Log, calls = runtime({ Autopilot = function() error("broken feature") end, Logistics = feature("logistics") })
booted, installed = 0, 0
require "SecondNature"
game.fire("OnGameBoot")
game.fire("OnInitWorld")
eq(installed, 1, "the working module installs")
eq(#Log.module("boot"):recent(100, "feature.load.failed"), 1, "the broken one is logged")

-- A loader that brings the mod in after a world is running boots and installs at once.
game, Log, calls = runtime({ Autopilot = feature("autopilot") }, true)
booted, installed = 0, 0
require "SecondNature"
eq(booted, 1, "late load: boot")
eq(installed, 1, "late load: install")
getSpecificPlayer = nil
S.pass("runtime/boot")
