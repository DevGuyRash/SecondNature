-- Runtime/Hooks against doubles that behave like the game's tables: Events objects with Add/Remove, plain function
-- owners, and a class-metatable table like __classmetatables. Expected values are worked by hand from the contract.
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
-- A module has used its logger before its hooks fault, so faults are written to it (not to "core").
for _, id in ipairs({ "alpha", "delta" }) do Log.module(id) end
local game = S.events({ "OnGameStart", "OnTick", "OnPlayerUpdate" })
local Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
local eq, check = S.eq, S.check

-- on ----------------------------------------------------------------------------------------------------------------
local seen = {}
local h = Hooks.on("alpha", "OnGameStart", function(a, b) seen[#seen + 1] = tostring(a) .. tostring(b) end)
check(h ~= nil, "handler registered")
game.fire("OnGameStart", 1, 2)
eq(seen[1], "12", "handler gets the event's arguments")
eq(Hooks.on("alpha", "OnNoSuchEvent", function() end), nil, "an event this build lacks is skipped quietly")
eq(faults(Log, "alpha", "alpha:OnNoSuchEvent"), 0, "and is not a fault")

Hooks.on("alpha", "OnPlayerUpdate", function() error("boom") end)
game.fire("OnPlayerUpdate")
eq(faults(Log, "alpha", "alpha:OnPlayerUpdate"), 1, "a throwing handler is logged against module and event")
local healthy = 0
Hooks.on("beta", "OnPlayerUpdate", function() healthy = healthy + 1 end)
game.fire("OnPlayerUpdate")
eq(healthy, 1, "another module's handler on the same event still runs")

Hooks.off("alpha")
eq(game.count("OnGameStart"), 0, "off removes the module's handlers")
eq(game.count("OnPlayerUpdate"), 1, "and leaves other modules' handlers")
eq(Hooks.on("alpha", "OnGameStart", function() seen[#seen + 1] = "late" end), nil, "an off module registers nothing")
eq(game.count("OnGameStart"), 0, "not even then")
Hooks.enable("alpha")
eq(game.count("OnGameStart"), 1, "enable puts its handlers back")
eq(game.count("OnPlayerUpdate"), 2, "all of them")
seen = {}
game.fire("OnGameStart", 3, 4)
eq(seen[1], "34", "and they run again")

-- wrap: chain, consume, return propagation ---------------------------------------------------------------------------
local calls = {}
local Game = { render = function(x, y) calls[#calls + 1] = "game"; return x + y, "extra" end }
local original = Game.render
local order = {}
Hooks.wrap("alpha", Game, "render", function(nextFn, x, y)
    order[#order + 1] = "inner"
    return nextFn(x, y)
end)
Hooks.wrap("beta", Game, "render", function(nextFn, x, y)
    order[#order + 1] = "outer"
    local a, b = nextFn(x * 10, y)
    return a + 1, b
end)
local a, b = Game.render(1, 2)
eq(a, 13, "the outer wrapper changed the argument and the result: (1*10 + 2) + 1")
eq(b, "extra", "a second return value propagates through the chain")
eq(order[1] .. order[2], "outerinner", "the last wrapper added is called first")
eq(#calls, 1, "the game's function ran once")
eq(Hooks.original(Game, "render"), original, "original() is the function under every wrapper")

-- A wrapper consumes a call by not calling next.
local clicks = 0
local Map = { onMouseUp = function() clicks = clicks + 1; return "vanilla" end }
Hooks.wrap("gamma", Map, "onMouseUp", function(nextFn, x)
    if x == "pin" then return true end
    return nextFn(x)
end)
eq(Map.onMouseUp("pin"), true, "a consumed call returns the wrapper's own value")
eq(clicks, 0, "and the game's function did not run")
eq(Map.onMouseUp("ground"), "vanilla", "other calls reach the game")
eq(clicks, 1, "once")
Hooks.wrap("gamma", Map, "onKey", function() end)
eq(Map.onKey, nil, "wrapping a function that does not exist installs nothing")
local Swallow = { f = function() return 5 end }
Hooks.wrap("gamma", Swallow, "f", function() end)
eq(select("#", Swallow.f()), 0, "a wrapper that consumes and returns nothing returns nothing")

-- wrap: a fault never swallows the game's behaviour --------------------------------------------------------------------
local ran, got = 0, nil
local Fault = { f = function(...) ran = ran + 1; got = table.concat({ ... }, ","); return "game" end }
Hooks.wrap("delta", Fault, "f", function(nextFn, ...) error("wrapper bug") end)
eq(Fault.f(7, 8), "game", "a throwing wrapper falls back to the game's function")
eq(got, "7,8", "with the same arguments")
eq(ran, 1, "once")
eq(faults(Log, "delta", "delta:f"), 1, "and the fault is logged against the module and function")
-- Rested: after three failures the guard stops calling the wrapper; the game still works.
for i = 1, 10 do Fault.f(i) end
eq(Log.resting("delta:f"), true, "the site rests after repeated failures")
ran = 0
eq(Fault.f(9), "game", "a rested wrapper passes straight through")
eq(ran, 1, "and the game's function ran once")

-- A wrapper that throws after calling next must not run the game's function twice, and the game's result stands.
local twice = 0
local After = { f = function() twice = twice + 1; return "ok" end }
Hooks.wrap("delta2", After, "f", function(nextFn) nextFn(); error("late bug") end)
eq(After.f(), "ok", "the game's own result stands when the wrapper fails after it")
eq(twice, 1, "and the game ran once")
-- The game's own error is the game's: it propagates, and the function is not called again.
local failing = 0
-- Defined by name: Kahlua cannot name a function built inside a table constructor when it errors under pcall.
local Boom = {}
function Boom.f() failing = failing + 1; error("game says no", 0) end
Hooks.wrap("delta3", Boom, "f", function(nextFn) return nextFn() end)
local ok, err = pcall(Boom.f)
eq(ok, false, "an error from the game's function reaches the caller")
eq(err, "game says no", "unchanged")
eq(failing, 1, "and was not retried")

-- wrap: a module that is off ----------------------------------------------------------------------------------------
local offRan = 0
local Off = { f = function(x) return x end }
Hooks.wrap("eps", Off, "f", function(nextFn, x) offRan = offRan + 1; return nextFn(x) * 2 end)
eq(Off.f(2), 4, "on: the wrapper works")
Hooks.off("eps")
eq(Off.f(2), 2, "off: the wrapper passes straight through")
eq(offRan, 1, "and did not run")
eq(Hooks.wrap("eps", Off, "f", function() end), nil, "an off module wraps nothing")
Hooks.enable("eps")
eq(Off.f(2), 4, "on again: the wrapper works again")

-- wrap: the same wrapper asked for again is the one already there -------------------------------------------------------
local Again = { f = function() return 1 end }
local same = function(nextFn) return nextFn() + 1 end
local first = Hooks.wrap("zeta", Again, "f", same)
eq(Hooks.wrap("zeta", Again, "f", same), first, "asking twice returns the same layer")
eq(Again.f(), 2, "and wraps once")

-- outermost ------------------------------------------------------------------------------------------------------------
local log = {}
local Tip = { render = function() log[#log + 1] = "game" end }
Hooks.wrap("card", Tip, "render", function(nextFn) log[#log + 1] = "card"; return nextFn() end, { outermost = true })
local foreign = Tip.render
Tip.render = function(...) log[#log + 1] = "foreign"; return foreign(...) end   -- another mod wraps over it
Tip.render()
eq(table.concat(log, ","), "foreign,card,game", "before the first tick the other mod is outside")
log = {}
game.fire("OnTick")
eq(game.count("OnTick"), 0, "the first tick takes the settle handler out")
Tip.render()
eq(table.concat(log, ","), "card,foreign,game", "after it the card wrapper is outermost and runs once")
log = {}
game.fire("OnTick")
Tip.render()
eq(table.concat(log, ","), "card,foreign,game", "later ticks change nothing")
eq(Hooks.original(Tip, "render") ~= nil and Hooks.original(Tip, "render") ~= foreign, true, "original() is still the game's own")

-- If nothing wrapped over it there is nothing to redo, and a plain wrapper is never moved.
local Quiet = { render = function() end }
local mine = Hooks.wrap("card", Quiet, "render", function(nextFn) return nextFn() end, { outermost = true })
local plain = { render = function() end }
Hooks.wrap("card", plain, "render", function(nextFn) return nextFn() end)
local plainTop = plain.render
plain.render = (function(inner) return function(...) return inner(...) end end)(plainTop)
local plainOuter = plain.render
game.fire("OnTick")
eq(Quiet.render, mine, "an untouched outermost wrapper stays")
eq(plain.render, plainOuter, "a wrapper that did not ask is not moved")

-- wrapClass ---------------------------------------------------------------------------------------------------------------
local Container = { class = "ItemContainer.class" }
local requested = {}
__classmetatables = { [Container.class] = { __index = { requestServerItems = function(self, n) requested[#requested + 1] = n; return "sent" end } } }
local watched = {}
Hooks.wrapClass("watch", Container, "requestServerItems", function(nextFn, self, n)
    local r = nextFn(self, n)
    watched[#watched + 1] = n
    return r
end)
local methods = __classmetatables[Container.class].__index
eq(methods.requestServerItems({}, 5), "sent", "the class method's result passes through")
eq(requested[1], 5, "the game's method ran")
eq(watched[1], 5, "the wrapper saw the call")
eq(Hooks.wrapClass("watch", Container, "noSuchMethod", function() end), nil, "a method the class lacks is skipped")
eq(Hooks.wrapClass("watch", { class = "Other" }, "x", function() end), nil, "a class without a metatable is skipped")
eq(Hooks.wrapClass("watch", nil, "x", function() end), nil, "a missing class is skipped")
Hooks.off("watch")
requested = {}
methods.requestServerItems({}, 6)
eq(#watched, 1, "an off module's class wrapper passes through too")
eq(requested[1], 6, "to the game's method")
local savedMetas = __classmetatables
__classmetatables = nil
eq(Hooks.wrapClass("watch2", Container, "requestServerItems", function() end), nil, "no class metatables in this build")
__classmetatables = savedMetas

-- original ---------------------------------------------------------------------------------------------------------------
local Bare = { f = function() end }
eq(Hooks.original(Bare, "f"), Bare.f, "an unwrapped function is its own original")
eq(Hooks.original(Bare, "missing"), nil, "a missing one is nil")

-- swap -------------------------------------------------------------------------------------------------------------------
local Queue = { add = function() return "real" end }
local realAdd = Queue.add
local during
local okRun, value = Hooks.swap(Queue, "add", function() return "temp" end, function(x) during = Queue.add(); return x * 2 end, 21)
eq(okRun, true, "swap reports success like pcall")
eq(value, 42, "and returns the function's results")
eq(during, "temp", "the replacement was in place during the call")
eq(Queue.add, realAdd, "the original is back afterwards")
local okFail, why = Hooks.swap(Queue, "add", function() end, function() error("inside", 0) end)
eq(okFail, false, "an error inside is reported, not thrown")
eq(why, "inside", "with its message")
eq(Queue.add, realAdd, "and the original is back after the error")
-- Nested swaps (a menu built with several functions replaced) unwind in order.
Queue.other = function() return "o" end
local o = Queue.other
Hooks.swap(Queue, "add", function() return 1 end, function()
    Hooks.swap(Queue, "other", function() return 2 end, function() end)
    eq(Queue.other, o, "inner swap restored")
    eq(Queue.add(), 1, "outer still in place")
end)
eq(Queue.add, realAdd, "outer restored")
-- A function inherited through a metatable stays inherited rather than becoming the instance's own.
local Class = { greet = function() return "class" end }
local instance = setmetatable({}, { __index = Class })
Hooks.swap(instance, "greet", function() return "temp" end, function() end)
eq(rawget(instance, "greet"), nil, "no own field left behind")
eq(instance.greet(), "class", "the class function still answers")
-- A swapped non-function value (a class field) works too.
local Pane = { MAX = 50 }
Hooks.swap(Pane, "MAX", 1000, function() eq(Pane.MAX, 1000, "field swapped") end)
eq(Pane.MAX, 50, "field restored")
S.pass("runtime/hooks")
