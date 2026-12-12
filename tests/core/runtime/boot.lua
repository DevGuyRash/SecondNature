-- Runtime/Boot: how the entry file wires the runtime to the game's start events, over the real Hooks, Features, Work,
-- Clock and Log and a recording `Events`. The order of the game's events is read from its Java (IsoWorld.init fires
-- OnInitWorld during loading; GameLoadingState.exit fires OnCreatePlayer; IngameState.enter fires OnGameStart).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
S.game()
local UI = S.load("core/ui/doubles.lua")  -- the game's ISUI classes: Hud (configured by Boot) is made of them; Banner too
local eq, check = S.eq, S.check
local EVENTS = { "OnGameBoot", "OnInitWorld", "OnGameStart", "OnCreatePlayer", "OnSave", "OnDisconnect", "OnMainMenuEnter",
    "OnInitGlobalModData", "EveryOneMinute", "OnTickEvenPaused", "OnPostUIDraw", "OnPlayerUpdate", "OnPlayerDeath" }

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
    S.fresh "SecondNature/Core/UI/Theme"
    -- (Hud and Menu are loaded when Boot first needs them.)
    package.loaded["SecondNature/Core/UI/Hud"], package.loaded["SecondNature/Core/UI/Menu"] = nil, nil
    for _, name in ipairs({ "Store", "Owner", "State", "Settings" }) do S.fresh("SecondNature/Core/Data/" .. name) end
    S.fresh "SecondNature/Core/Runtime/Boot"
    for _, path in ipairs({ "Autopilot", "Logistics", "Defense", "Map" }) do
        package.loaded["SecondNature/" .. path .. "/Feature"] = nil
        -- A module this test does not offer is absent from the build, whatever files the tree has.
        package.preload["SecondNature/" .. path .. "/Feature"] = offered[path] or function()
            error("module 'SecondNature/" .. path .. "/Feature' not found")
        end
    end
    getSpecificPlayer = world and function() return {} end or nil
    SecondNature, package.loaded["SecondNature"] = nil, nil
    return game, Log, calls
end

local booted, installed, started = 0, 0, 0
local function feature(id)
    return function()
        return { id = id, title = id, boot = function(core) booted = booted + 1 check(core.Hooks and core.Work, "boot gets the core") end,
            install = function(core) installed = installed + 1 check(core.Features, "install gets the core") end,
            gameStart = function(core) started = started + 1 check(core.Hooks, "gameStart gets the core") end }
    end
end

-- Loading the entry file subscribes the runtime's own events and nothing else, and loads no module.
local game, Log, calls = runtime({ Autopilot = feature("autopilot") })
require "SecondNature"
local once = { OnGameBoot = 1, OnInitWorld = 1, OnInitGlobalModData = 1, OnGameStart = 1, OnSave = 1, OnDisconnect = 1, OnMainMenuEnter = 1,
    EveryOneMinute = 1, OnPlayerDeath = 1 }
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
eq(game.count("OnTickEvenPaused"), 2, "one tick handler for the clock (which also checks the look) and one for the work scheduler, once each")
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
-- A character that died is forgotten by the body adapter; leaving the world forgets them all.
do
    local Body = require "SecondNature/Core/Body/Body"
    local function character(num) return { getPlayerNum = function() return num end, isLocalPlayer = function() return true end } end
    local one, two = character(0), character(1)
    local first, second = Body.of(one), Body.of(two)
    eq(Body.of(one), first, "a character keeps its body record")
    game.fire("OnPlayerDeath", one)
    check(Body.of(one) ~= first, "a death drops that character's record")
    eq(Body.of(two), second, "and no other")
    game.fire("OnMainMenuEnter")
    check(Body.of(two) ~= second, "going back to the main menu drops them all")
    local third = Body.of(two)
    game.fire("OnDisconnect")
    check(Body.of(two) ~= third, "so does a disconnect")
end
-- Before a record goes, its safety ladder is let go: the countdown's banner (the real UI/Banner) leaves the UI manager, and
-- a rung holding the survivor is told (release "forget"), on a death, on going back to the main menu and on a disconnect.
do
    local Body = require "SecondNature/Core/Body/Body"
    local Ladder = S.fresh "SecondNature/Core/Safety/Ladder"
    local Banner = S.fresh "SecondNature/Core/UI/Banner"
    local told = {}
    Ladder.rung({ id = "test.logoff", owner = "test", order = 400, ask = true, words = "log off",
        applies = function(r) return r.level ~= "clear" end, act = function() return true end,
        release = function(_, why) told[#told + 1] = why end })
    -- A survivor a zombie is after (getNumChasingZombies 1: engaged).
    local function chased(num)
        local stats = { getNumChasingZombies = function() return 1 end, getNumVeryCloseZombies = function() return 0 end,
            getNumVisibleZombies = function() return 0 end }
        return { getPlayerNum = function() return num end, isLocalPlayer = function() return true end,
            isOnFire = function() return false end, getStats = function() return stats end }
    end
    local function onShow(panel)
        for _, element in ipairs(UI.ui) do if element == panel then return true end end
        return false
    end
    for _, case in ipairs({ { "OnPlayerDeath", "a death" }, { "OnMainMenuEnter", "the main menu" }, { "OnDisconnect", "a disconnect" } }) do
        local character = chased(0)
        local body = Body.of(character)
        local helper = Body.of(chased(1))
        Ladder.tick(helper, getTimestampMs(), { presence = "away", pinned = true })
        eq(Ladder.current(helper), "test.logoff", "the other survivor's rung holds it")
        Ladder.tick(body, getTimestampMs(), { presence = "unsure" })
        eq(Banner.kind(), "countdown", "a countdown on the banner before " .. case[2])
        local panel = UI.ui[#UI.ui]
        check(onShow(panel), "in the UI manager")
        told = {}
        game.fire(case[1], character)
        eq(Banner.kind(), nil, case[2] .. " takes the countdown down")
        check(not onShow(panel), "and out of the UI manager after " .. case[2])
        if case[1] == "OnPlayerDeath" then
            eq(#told, 0, "a death lets go of that survivor's ladder only")
            eq(Ladder.current(helper), "test.logoff", "the other survivor's rung still holds it")
            game.fire("OnMainMenuEnter")
        end
        eq(table.concat(told, " "), "forget", "the rung holding the other survivor is told, once")
        eq(Ladder.current(helper), nil, "and lets go")
    end
    Ladder.unrung("test.logoff")
end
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

-- ... and runs each module's gameStart itself, once: the real OnGameStart of that world (a loader that listed the mod
-- early enough) does not run it again, and the next world's does.
game, Log, calls = runtime({ Autopilot = feature("autopilot"), Logistics = feature("logistics") }, true)
started = 0
require "SecondNature"
eq(started, 2, "late load: each installed module's gameStart ran once")
game.fire("OnGameStart")
eq(started, 2, "the same world's OnGameStart does not run them again")
game.fire("OnInitWorld")
game.fire("OnGameStart")
eq(started, 4, "the next world runs them once more")
game.fire("OnGameStart")
eq(started, 4, "and once only")
-- A module that is off has no gameStart run.
game, Log, calls = runtime({ Autopilot = feature("autopilot"), Logistics = feature("logistics") }, true)
started = 0
require("SecondNature/Core/Runtime/Boot").switch = function(id) return id == "logistics" end
require "SecondNature"
eq(started, 1, "late load: only the module that is on has its gameStart run")
getSpecificPlayer = nil
-- The look is the whole mod's: core.size and core.contrast (on the page above the modules' sections) reach Theme at the world's
-- start and when they change, checked each second, whatever modules are on.
do
    game = runtime({ Autopilot = feature("autopilot") })
    local clock = S.clock(5000)
    require("SecondNature/Core/Runtime/Boot").switch = function() return false end
    require "SecondNature"
    local Theme = require "SecondNature/Core/UI/Theme"
    local Settings = require "SecondNature/Core/Data/Settings"
    game.fire("OnGameBoot")
    eq(Settings.get("core.size"), "normal", "the page has the core's size, normal by default")
    eq(Settings.get("core.contrast"), "normal", "and contrast")
    Settings.set("core.size", "large")
    game.fire("OnInitWorld")
    eq(Theme.size(), "large", "the world's start applies the look (with every module off)")
    eq(Theme.contrast(), "normal", "contrast too")
    -- (a frame counts for at most 250 ms in the clock: frames of 100)
    local function frames(ms)
        for _ = 1, ms / 100 do
            clock.ms = clock.ms + 100
            game.fire("OnTickEvenPaused")
        end
    end
    game.fire("OnTickEvenPaused")
    Settings.set("core.contrast", "high")
    frames(500)
    eq(Theme.contrast(), "normal", "a change is not looked for before a second has passed")
    frames(600)
    eq(Theme.contrast(), "high", "and applied by the next check")
    eq(Theme.size(), "large", "the size stays")
    local version = Theme.version
    frames(1100)
    eq(Theme.version, version, "a check that finds no change does not apply again")
end

-- The HUD's frame settings are kept by the core: one Data/Store file per local player, `hud/<number>`, unless a caller
-- configured Hud first.
do
    local function settle(game, clock)
        for _ = 1, 40 do
            clock.ms = clock.ms + 50
            game.fire("OnTickEvenPaused")
        end
    end
    game = runtime({ Autopilot = feature("autopilot") })
    local clock = S.clock(5000)
    require "SecondNature"
    game.fire("OnGameBoot")
    game.fire("OnInitWorld")
    local Hud = require "SecondNature/Core/UI/Hud"
    check(Hud.configured, "Boot configures the HUD's persistence at the world's start")
    Hud.set(0, "lock", true)
    Hud.set(1, "opacity", 0.5)
    settle(game, clock)
    -- A later session: a fresh Hud reads what was saved, each player's own file.
    package.loaded["SecondNature/Core/UI/Hud"] = nil
    local again = require "SecondNature/Core/UI/Hud"
    check(not again.configured, "(a fresh Hud)")
    require("SecondNature/Core/Runtime/Boot").hud()
    eq(again.get(0, "lock"), true, "player 0's frame settings come back")
    eq(again.get(1, "lock"), false, "another player's lock is its own")
    eq(again.get(1, "opacity"), 0.5, "and its own opacity")
    eq(again.get(0, "opacity"), 0.72, "player 0 kept the default opacity")
    -- A caller that configured the HUD itself keeps its own; Boot leaves it.
    game = runtime({ Autopilot = feature("autopilot") })
    clock = S.clock(5000)
    require "SecondNature"
    local own = {}
    local mine = require "SecondNature/Core/UI/Hud"
    mine.configure({ load = function(num) own[#own + 1] = num return { lock = true } end })
    game.fire("OnGameBoot")
    game.fire("OnInitWorld")
    eq(mine.get(0, "lock"), true, "the caller's load is the one used")
    eq(own[1], 0, "and was asked for the player")
    mine.set(0, "lock", false)
    settle(game, clock)
    package.loaded["SecondNature/Core/UI/Hud"] = nil
    again = require "SecondNature/Core/UI/Hud"
    require("SecondNature/Core/Runtime/Boot").hud()
    eq(again.get(0, "lock"), false, "nothing of it was written to the core's file")
end

-- A mod loaded into a running world: the modules install at once, and Autopilot's HUD pieces read its settings then. What an
-- older version kept with them for the frames (a width of 350, a locked panel) moves to the core's file, which Boot has
-- configured by then; it stays in the old file until the core's save of it has ended.
do
    local function settle(game, clock)
        for _ = 1, 40 do
            clock.ms = clock.ms + 50
            game.fire("OnTickEvenPaused")
        end
    end
    local settings = "SecondNature/Autopilot/Hud/HudSettings"
    game = runtime({ Autopilot = function()
        return { id = "autopilot", title = "autopilot", install = function() require(settings).store(0) end }
    end }, true)
    local clock = S.clock(5000)
    local Store = require "SecondNature/Core/Data/Store"
    Store.save("autopilot/hud-0", { settings = 2, width = 350, lock = true, theme = "ember" })
    package.loaded[settings] = nil
    require "SecondNature"
    local HudSettings = require(settings)
    eq(HudSettings.get(0, "width"), 350, "late load: the saved width is read")
    eq(HudSettings.get(0, "lock"), true, "and the lock")
    eq(Store.load("autopilot/hud-0").width, 350, "the old file keeps it while the core's save is under way")
    settle(game, clock)
    local old = Store.load("autopilot/hud-0")
    eq(old.width, nil, "once the core's file has it, the old one lets it go")
    eq(old.lock, nil, "the lock too")
    eq(old.theme, "ember", "what is Autopilot's own stays")
    -- The next session: a fresh core HUD and fresh settings read the core's file.
    package.loaded["SecondNature/Core/UI/Hud"], package.loaded[settings] = nil, nil
    require("SecondNature/Core/Runtime/Boot").hud()
    HudSettings = require(settings)
    eq(HudSettings.get(0, "width"), 350, "the width of 350 survives")
    eq(HudSettings.get(0, "lock"), true, "and the panel stays locked")
    getSpecificPlayer = nil
end
-- A loader can replace all Lua modules without clearing Events or the entry
-- table. Keep another mod on the same event throughout the replacement.
do
    local events = runtime({})
    local oldCalls, freshCalls, otherCalls = 0, 0, 0
    Events.OnPlayerUpdate.Add(function() otherCalls = otherCalls + 1 end)
    require "SecondNature"
    local old = require "SecondNature/Core/Runtime/Hooks"
    -- A module temporarily owns a foreign listener and has to give it back
    -- when the new runtime no longer installs that module.
    local restored, forwarded = 0, 0
    local function foreign() forwarded = forwarded + 1 end
    old.on("owner", "OnSave", foreign, "dispatch")
    old.lifecycle("owner", "listener", function()
        restored = restored + 1
        Events.OnSave.Add(foreign)
    end)
    local previous = old.on("autopilot", "OnPlayerUpdate", function() oldCalls = oldCalls + 1 end, "controller.update")
    events.fire("OnPlayerUpdate")
    eq(oldCalls, 1, "old subscription is live before reload")
    local function reload()
        local current = S.fresh("SecondNature/Core/Runtime/Hooks")
        S.fresh("SecondNature/Core/Runtime/Boot")
        S.fresh("SecondNature")
        current.on("autopilot", "OnPlayerUpdate", function() freshCalls = freshCalls + 1 end, "controller.update")
        return current
    end
    local current = reload()
    eq(restored, 1, "the owner gives back a listener after reload")
    events.fire("OnSave")
    eq(forwarded, 1, "the foreign listener receives the first event exactly once")
    previous()
    events.fire("OnPlayerUpdate")
    eq(oldCalls, 1, "old callbacks are inert, even in a dispatch already in progress")
    eq(freshCalls, 1, "one new delivery")
    eq(otherCalls, 2, "the other mod kept its registration")
    eq(events.count("OnPlayerUpdate"), 2, "only the other mod and current callback remain")
    eq(events.count("OnGameStart"), 1, "one core start handler survives reload")
    for i = 1, 2 do
        current.off("autopilot")
        eq(events.count("OnPlayerUpdate"), 1, "only the other mod remains when off")
        current.enable("autopilot")
        eq(events.count("OnPlayerUpdate"), 2, "one handler returns when on")
    end
    current.off("autopilot")
    current.lifecycle("owner", "listener", function() Events.OnSave.Add(foreign) end)
    local freshEvents = S.events(EVENTS)
    Events.OnSave.Add(foreign)
    reload()
    freshEvents.fire("OnSave")
    eq(forwarded, 2, "fresh events already have their own listener")
    current.enable("autopilot")
    freshEvents.fire("OnPlayerUpdate")
    eq(freshCalls, 2, "an old, disabled handler cannot return on fresh Events")
    eq(freshEvents.count("OnGameStart"), 1, "the new start handler stays installed")
    eq(events.count("OnGameStart"), 0, "old subscriptions detached from their original event")
end
S.pass("runtime/boot")
