-- Runtime/Features with the real Hooks over game-like Events and the real Log. Expected values are worked by hand from
-- the contract: fixed install order, switches, failures, and a second boot at the next world.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
S.game()
local LOG = "SecondNature/Core/Runtime/Log"
-- Lines the real Log kept in memory for a logger, counted by a needle.
local function count(id, needle, Log)
    return #Log.module(id):recent(1000, needle)
end
local function faults(Log, id, site)
    local n = 0
    for _, line in ipairs(Log.module(id):recent(1000, "site=" .. site)) do
        if line:find(" guard.fault ", 1, true) then n = n + 1 end
    end
    return n
end
local Log = S.fresh(LOG)
local game = S.events({ "OnGameStart", "OnPlayerUpdate", "OnTickEvenPaused" })
local Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
local Features = S.fresh "SecondNature/Core/Runtime/Features"
local eq, check = S.eq, S.check

-- A declaration whose install records itself and registers one handler through Hooks, as a feature does.
local installed, handled = {}, {}
local function decl(id, extra)
    local d = { id = id, title = id:sub(1, 1):upper() .. id:sub(2), settings = {},
        install = function(core)
            installed[#installed + 1] = id
            eq(core.marker, "core", "install receives the core")
            Hooks.on(id, "OnPlayerUpdate", function() handled[id] = (handled[id] or 0) + 1 end)
        end }
    for k, v in pairs(extra or {}) do d[k] = v end
    return d
end

-- declare checks what it is given.
local none, why = Features.declare({ title = "x", install = function() end })
eq(none, nil, "no id")
check(why:find("id"), "says why")
none, why = Features.declare({ id = "x" })
eq(none, nil, "no install")
check(why:find("install"), "says why")
eq(Features.declare(nil), nil, "nothing")

-- Declared out of order; installed in the fixed order, then any others in declaration order.
for _, id in ipairs({ "map", "extra", "defense", "autopilot", "logistics" }) do Features.declare(decl(id)) end
eq(#Features.status(), 5, "five declared")
eq(Features.status()[1].why, "not started", "before boot")
eq(Features.on("autopilot"), false, "nothing is on before boot")

local core = { marker = "core" }
Features.boot({ core = core })
eq(table.concat(installed, ","), "autopilot,logistics,defense,map,extra", "fixed order, then the rest")
check(Features.on("map") and Features.on("extra"), "all on by default")
eq(Features.status()[1].id, "autopilot", "status lists in install order")
eq(Features.status()[1].title, "Autopilot", "with its title")
eq(Features.status()[1].on, true, "and its state")
game.fire("OnPlayerUpdate")
eq(handled.map, 1, "an installed module's handler runs")

-- A second boot at the next world does not install again.
installed = {}
Features.boot({ core = core })
eq(#installed, 0, "no second install")

-- Switches: off between worlds takes its handlers out; back on puts them back, still one install.
local switches = { logistics = false }
local function switch(id) return switches[id] ~= false end
Features.boot({ core = core, switch = switch })
eq(Features.on("logistics"), false, "switched off")
eq(Features.status()[2].why, "switched off in the settings", "says so")
handled = {}
game.fire("OnPlayerUpdate")
eq(handled.logistics, nil, "its handler no longer runs")
eq(handled.map, 1, "the others do")
check(count("feature", " I feature.off ", Log) == 1, "the change is logged once")
Features.boot({ core = core, switch = switch })
eq(count("feature", " I feature.off ", Log), 1, "and not again while it stays off")
switches.logistics = nil
Features.boot({ core = core, switch = function(id) return true end })
eq(Features.on("logistics"), true, "switched back on")
handled = {}
game.fire("OnPlayerUpdate")
eq(handled.logistics, 1, "its handler is back")
eq(#installed, 0, "without a second install")

-- A fresh registry for first-boot cases.
S.game()
Log = S.fresh(LOG)
game = S.events({ "OnGameStart", "OnPlayerUpdate", "OnTickEvenPaused" })
Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
Features = S.fresh "SecondNature/Core/Runtime/Features"
installed, handled = {}, {}
for _, id in ipairs({ "autopilot", "logistics", "defense", "map" }) do Features.declare(decl(id)) end

-- A switched-off module never installs, and nothing of it can register afterwards.
-- The reason is logged once.
local boots = 0
local options = { core = core,
    switch = function(id) return id ~= "defense" and id ~= "map" end }
Features.boot(options)
eq(table.concat(installed, ","), "autopilot,logistics", "switched off modules are not installed")
eq(Features.on("defense"), false, "defense off")
eq(Features.on("map"), false, "map off")
eq(Features.status()[3].why, "switched off in the settings", "switch reason")
eq(Features.status()[4].why, "switched off in the settings", "switch reason")
eq(Hooks.on("map", "OnGameStart", function() end), nil, "an off module cannot subscribe")
eq(game.count("OnGameStart"), 0, "nothing is subscribed")
Features.boot(options)
eq(count("feature", " I feature.off ", Log), 2, "each reason is logged once (defense and map), not on every boot")

-- The switch goes back on at the next world: the module installs then.
options.switch = nil
Features.boot(options)
check(Features.on("map"), "map installs once its switch is on")
eq(installed[#installed], "map", "installed once")

-- An install that throws leaves its module off, removes what it had registered, and does not stop the others.
S.game()
Log = S.fresh(LOG)
game = S.events({ "OnGameStart", "OnPlayerUpdate", "OnTickEvenPaused" })
Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
Features = S.fresh "SecondNature/Core/Runtime/Features"
installed, handled = {}, {}
Features.declare(decl("autopilot"))
Features.declare(decl("logistics", { install = function()
    Hooks.on("logistics", "OnPlayerUpdate", function() handled.logistics = true end)
    error("install bug")
end }))
Features.declare(decl("map"))
Features.boot({ core = core })
check(Features.on("autopilot") and Features.on("map"), "the others installed")
eq(Features.on("logistics"), false, "the failing module is off")
eq(Features.status()[2].why, "install failed, see the log", "with a reason")
eq(faults(Log, "feature", "feature:logistics:install"), 1, "the fault is logged")
eq(count("feature", " E feature.install.failed ", Log), 1, "as an error line")
game.fire("OnPlayerUpdate")
eq(handled.logistics, nil, "its partial registrations were taken out")
Features.boot({ core = core })
eq(Features.on("logistics"), false, "it is not retried until restart")

-- Boot's switch function: nil means on, and a throw changes nothing and stops nothing.
S.game()
Log = S.fresh(LOG)
game = S.events({ "OnGameStart", "OnPlayerUpdate", "OnTickEvenPaused" })
Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
Features = S.fresh "SecondNature/Core/Runtime/Features"
installed, handled = {}, {}
for _, id in ipairs({ "autopilot", "logistics", "defense" }) do Features.declare(decl(id)) end
Features.boot({ core = core, switch = function(id) return nil end })
check(Features.on("autopilot") and Features.on("logistics"), "a switch that answers nil means on")
Features.boot({ core = core,
    switch = function(id) if id == "autopilot" then error("settings service not ready") end return true end })
check(Features.on("autopilot") and Features.on("logistics") and Features.on("defense"), "a throwing switch leaves modules on")
eq(#installed, 3, "and boot went on to every module")
check(#Log.module("feature"):recent(100, "site=feature:switch") > 0, "the throw is logged")

-- Reasons stay accurate: a failed install, switched off, then on again, still says the install failed.
S.game()
Log = S.fresh(LOG)
game = S.events({ "OnGameStart", "OnPlayerUpdate", "OnTickEvenPaused" })
Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
Features = S.fresh "SecondNature/Core/Runtime/Features"
Features.declare(decl("autopilot", { install = function() error("bad install") end }))
Features.boot({ core = core })
eq(Features.status()[1].why, "install failed, see the log", "failed")
Features.boot({ core = core, switch = function() return false end })
eq(Features.status()[1].why, "switched off in the settings", "then switched off")
Features.boot({ core = core })
eq(Features.on("autopilot"), false, "switched on again: still off")
eq(Features.status()[1].why, "install failed, see the log", "and the reason is the install, not the switch")

-- `off(core)`: called once, under a guard, when a module installed earlier is found switched off at a boot; not for a module
-- that never installed, not again while it stays off, again after it was switched on and off once more; a throw is logged
-- and goes no further.
S.game()
Log = S.fresh(LOG)
game = S.events({ "OnGameStart", "OnPlayerUpdate", "OnTickEvenPaused" })
Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
Features = S.fresh "SecondNature/Core/Runtime/Features"
installed, handled = {}, {}
local undone, offCore = {}, nil
local function withOff(id)
    return decl(id, { off = function(c) undone[#undone + 1] = id; offCore = c end })
end
Features.declare(withOff("autopilot"))
Features.declare(withOff("logistics"))
Features.declare(decl("defense", { off = function() undone[#undone + 1] = "defense"; error("restore bug") end }))
Features.declare(decl("map"))
-- Off at its first boot: it never installed, so there is nothing to put back.
local only = { logistics = false }
local function wants(id) return only[id] ~= false end
Features.boot({ core = core, switch = wants })
eq(#undone, 0, "a module that never installed is not asked to put anything back")
only.logistics = nil
Features.boot({ core = core, switch = wants })
eq(#undone, 0, "nothing is undone while modules stay on")
only.autopilot = false
Features.boot({ core = core, switch = wants })
eq(table.concat(undone, ","), "autopilot", "a module installed earlier and now off is asked once")
eq(offCore, core, "with the core, as install gets it")
Features.boot({ core = core, switch = wants })
eq(#undone, 1, "not again while it stays off")
only.autopilot = nil
Features.boot({ core = core, switch = wants })
eq(Features.on("autopilot"), true, "switched back on")
eq(#undone, 1, "and not undone by that")
only.autopilot = false
Features.boot({ core = core, switch = wants })
eq(table.concat(undone, ","), "autopilot,autopilot", "undone again after it was on again")
-- A module whose off throws: logged once, the others still handled, the module still off.
only = { autopilot = false, defense = false, map = false }
Features.boot({ core = core, switch = wants })
eq(table.concat(undone, ","), "autopilot,autopilot,defense", "a throwing off was called")
eq(Features.on("defense"), false, "its module is off all the same")
eq(Features.on("map"), false, "and a module without an off function is simply off")
eq(faults(Log, "feature", "feature:defense:off"), 1, "the fault is logged once, against the off site")
Features.boot({ core = core, switch = wants })
eq(#undone, 3, "and none of them is asked again")

-- Boot subscribes the clock's tick, once however often it runs, and the clock advances from it.
S.game()
Log = S.fresh(LOG)
game = S.events({ "OnGameStart", "OnPlayerUpdate", "OnTickEvenPaused" })
local clock = S.clock(7000)
Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
local Clock = S.fresh "SecondNature/Core/Runtime/Clock"
Features = S.fresh "SecondNature/Core/Runtime/Features"
Features.boot({ core = core })
Features.boot({ core = core })
eq(game.count("OnTickEvenPaused"), 2, "the clock and the work scheduler each have one tick handler however many boots")
game.fire("OnTickEvenPaused")
clock.ms = clock.ms + 40
game.fire("OnTickEvenPaused")
eq(Clock.now(), 40, "the clock advances from the runtime's tick")

-- The entry file: the global, and the runtime's own boot events (tests/core/runtime/boot.lua covers those); no module.
game = S.events({ "OnGameBoot", "OnInitWorld", "OnGameStart", "OnSave", "OnDisconnect", "OnMainMenuEnter",
    "EveryOneMinute", "OnTick", "OnPlayerUpdate", "OnTickEvenPaused", "OnPostUIDraw" })
SecondNature = nil
require "SecondNature"
check(type(SecondNature) == "table", "the global exists")
for _, name in ipairs({ "OnTick", "OnPlayerUpdate" }) do
    eq(game.count(name), 0, "it subscribes to nothing a module would: " .. name)
end
eq(SecondNature.status(nil), nil, "no character, no status")
eq(SecondNature.status({}).owner, nil, "a character nothing holds has no owner (Control fills status in)")
SecondNature.state.autopilot = { kept = 1 }
package.loaded["SecondNature"] = nil
require "SecondNature"
eq(SecondNature.state.autopilot.kept, 1, "feature state survives running the file again")
local list = SecondNature.features()
eq(type(list), "table", "the feature list is read on demand")
eq(#list, 0, "empty before any module is declared")
S.pass("runtime/features")

-- Boot runs the work scheduler from the frame tick: a job waiting for the tick finishes, and its frame ends with the drawing.
do
    local ev = S.events({ "OnTickEvenPaused", "OnPostUIDraw" })
    local clk = S.clock(900000)
    for _, name in ipairs({ "Clock", "Work", "Hooks", "Features" }) do package.loaded["SecondNature/Core/Runtime/" .. name] = nil end
    local W = require "SecondNature/Core/Runtime/Work"
    local F = require "SecondNature/Core/Runtime/Features"
    local steps = 0
    W.add("late", function() steps = steps + 1; return steps >= 3 end)
    eq(steps, 0, "nothing runs before boot")
    F.boot({})
    eq(ev.count("OnPostUIDraw"), 1, "the end of the frame is wired once")
    F.boot({})
    eq(ev.count("OnPostUIDraw"), 1, "however often boot runs")
    local frames = W.frame
    ev.fire("OnTickEvenPaused")
    check(steps >= 1, "a background job runs from the frame tick")
    for _ = 1, 5 do ev.fire("OnTickEvenPaused"); ev.fire("OnPostUIDraw") end
    eq(steps, 3, "and finishes")
    check(W.frame > frames, "frames are counted")
    local front = 0
    W.now("front", function() front = front + 1; clk.ms = clk.ms + 4; return front >= 3 end)
    for _ = 1, 4 do ev.fire("OnTickEvenPaused"); ev.fire("OnPostUIDraw") end
    eq(front, 3, "a job the player waits for finishes through the same tick")
end
S.pass("runtime/features: boot wires the work scheduler")
