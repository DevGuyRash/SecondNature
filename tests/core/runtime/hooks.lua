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
eq(Hooks.on("alpha", "OnNoSuchEvent", function() end), nil, "an event this build lacks is skipped")
eq(count("alpha", " W hook.skipped ", Log), 1, "and said once, as a warning")
Hooks.on("alpha", "OnNoSuchEvent", function() end)
eq(count("alpha", " W hook.skipped ", Log), 1, "not again for the same module and event")
eq(faults(Log, "alpha", "alpha:OnNoSuchEvent"), 0, "and it is not a fault")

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
eq(count("gamma", " W hook.skipped ", Log), 1, "and says so once")
Hooks.wrap("gamma", Map, "onKey", function() end)
eq(count("gamma", " W hook.skipped ", Log), 1, "not again for the same target")
-- opts.add: a method the game leaves undefined gets a no-op inside, so the wrapper can still add behaviour.
local Menu = {}
Hooks.wrap("gamma", Menu, "onKeyPress", function(nextFn, key)
    if key == 1 then return true end
    return nextFn(key)
end, { add = true })
eq(type(Menu.onKeyPress), "function", "the missing method now exists")
eq(Menu.onKeyPress(1), true, "the wrapper's behaviour works")
eq(Menu.onKeyPress(2), nil, "and a call it passes on reaches the no-op")
eq(Hooks.original(Menu, "onKeyPress"), nil, "the game has no original of it")
local Swallow = { f = function() return 5 end }
Hooks.wrap("gamma", Swallow, "f", function() end)
eq(select("#", Swallow.f()), 0, "a wrapper that consumes and returns nothing returns nothing")

-- wrap: a fault never swallows the game's behaviour --------------------------------------------------------------------
local ran, got = 0, nil
local Fault = { f = function(...) ran = ran + 1; got = table.concat({ ... }, ","); return "game" end }
local faultyRuns = 0
Hooks.wrap("delta", Fault, "f", function(nextFn, ...) faultyRuns = faultyRuns + 1; error("wrapper bug") end)
eq(Fault.f(7, 8), "game", "a throwing wrapper falls back to the game's function")
eq(got, "7,8", "with the same arguments")
eq(ran, 1, "once")
eq(faults(Log, "delta", "delta:f"), 1, "and the fault is logged against the module and function")
-- Rested: after eight failures in a row the guard stops calling the wrapper; the game still works.
for i = 1, 10 do Fault.f(i) end
eq(faultyRuns, 8, "the wrapper stopped being called after eight failures")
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
-- Errors that are the game's are not the wrapper's: twelve of them never rest a wrapper that does nothing wrong.
local wrapperRuns = 0
local Vanilla = {}
function Vanilla.f() error("vanilla bug", 0) end
Hooks.wrap("quiet", Vanilla, "f", function(nextFn) wrapperRuns = wrapperRuns + 1; return nextFn() end)
for _ = 1, 12 do
    local okV, errV = pcall(Vanilla.f)
    eq(errV, "vanilla bug", "the game's error reaches the caller unchanged")
end
eq(wrapperRuns, 12, "the wrapper ran every time: it was never rested")
eq(faults(Log, "quiet", "quiet:f"), 0, "and no fault was logged against it")
check(not Log.resting("quiet:f"), "its site is not resting")
-- The same holds for an error from the next layer down.
local layered = 0
local Stack = {}
function Stack.f() error("bottom", 0) end
Hooks.wrap("lower", Stack, "f", function(nextFn) return nextFn() end)
Hooks.wrap("upper", Stack, "f", function(nextFn) layered = layered + 1; return nextFn() end)
for _ = 1, 10 do eq(select(2, pcall(Stack.f)), "bottom", "propagates through both layers") end
eq(layered, 10, "the upper wrapper is not rested by the error below it")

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
eq(count("watch", " W hook.skipped ", Log), 1, "and said once")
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
local seenMax
local fieldOk = Hooks.swap(Pane, "MAX", 1000, function() seenMax = Pane.MAX end)
eq(fieldOk, true, "the call succeeded")
eq(seenMax, 1000, "the field was swapped during the call")
eq(Pane.MAX, 50, "field restored")

-- Guard state is per registration -------------------------------------------------------------------------------------
for _, id in ipairs({ "mine" }) do Log.module(id) end
local badRuns, goodRuns = 0, 0
Hooks.on("mine", "OnPlayerUpdate", function() badRuns = badRuns + 1; error("always") end, "bad")
Hooks.on("mine", "OnPlayerUpdate", function() goodRuns = goodRuns + 1 end, "good")
for _ = 1, 12 do game.fire("OnPlayerUpdate") end
eq(goodRuns, 12, "the healthy handler runs every time")
eq(badRuns, 8, "the failing one rests after eight failures in a row, however healthy its neighbour is")
-- A same-named wrapper on another owner has its own state.
local ownerA, ownerB = {}, {}
function ownerA.onRightMouseUp() return "a" end
function ownerB.onRightMouseUp() return "b" end
local runsA, runsB = 0, 0
Hooks.wrap("pair", ownerA, "onRightMouseUp", function(nextFn) runsA = runsA + 1; error("A bug") end)
Hooks.wrap("pair", ownerB, "onRightMouseUp", function(nextFn) runsB = runsB + 1; return nextFn() .. "!" end)
for _ = 1, 12 do ownerA.onRightMouseUp(); ownerB.onRightMouseUp() end
eq(runsA, 8, "the failing owner's wrapper rests")
eq(runsB, 12, "the healthy owner's wrapper never does")
eq(ownerB.onRightMouseUp(), "b!", "and still works")

-- Hooks.on with an id replaces the earlier registration ------------------------------------------------------------
local firstRuns, secondRuns = 0, 0
Hooks.on("again", "OnGameStart", function() firstRuns = firstRuns + 1 end, "books")
local before = game.count("OnGameStart")
Hooks.on("again", "OnGameStart", function() secondRuns = secondRuns + 1 end, "books")
eq(game.count("OnGameStart"), before, "a repeated id does not add a second handler")
game.fire("OnGameStart")
eq(firstRuns, 0, "the old one is gone")
eq(secondRuns, 1, "the new one runs")
Hooks.off("again")
Hooks.enable("again")
game.fire("OnGameStart")
eq(secondRuns, 2, "off and on brings back the current one only")
eq(firstRuns, 0, "never the replaced one")

-- A wrapper another mod has displaced is put on top again when asked for again ------------------------------------------
local Lifestyle = {}
function Lifestyle.doBuildMenu() return "stock" end
local menuWrapper = function(nextFn) return nextFn() .. "+ours" end
Hooks.wrap("menu", Lifestyle, "doBuildMenu", menuWrapper)
eq(Lifestyle.doBuildMenu(), "stock+ours", "wrapped")
local ours = Lifestyle.doBuildMenu
Lifestyle.doBuildMenu = function() return "replaced" end     -- another mod replaces it outright
Hooks.wrap("menu", Lifestyle, "doBuildMenu", menuWrapper)
eq(Lifestyle.doBuildMenu(), "replaced+ours", "asked again: it goes on top of what replaced it")
local top = Lifestyle.doBuildMenu
Hooks.wrap("menu", Lifestyle, "doBuildMenu", menuWrapper)
eq(Lifestyle.doBuildMenu, top, "asked once more with nothing in the way: nothing changes")
-- A new closure under the same id replaces the wrapper instead of stacking (a hook rebuilt at each world start).
local Tool = {}
function Tool.render() return "tip" end
Hooks.wrap("card", Tool, "render", function(nextFn) return nextFn() .. "1" end, { id = "card" })
Hooks.wrap("card", Tool, "render", function(nextFn) return nextFn() .. "2" end, { id = "card" })
eq(Tool.render(), "tip2", "one layer, the newer closure")

-- outermost is checked again when a repeat wrap finds its wrapper displaced -------------------------------------------
local Tip2 = {}
local order2 = {}
function Tip2.render() order2[#order2 + 1] = "game" end
local cardWrap = function(nextFn) order2[#order2 + 1] = "card"; return nextFn() end
Hooks.wrap("card2", Tip2, "render", cardWrap, { outermost = true })
game.fire("OnTick")
local inner2 = Tip2.render
Tip2.render = function(...) order2[#order2 + 1] = "foreign"; return inner2(...) end   -- the next world: another mod wraps
Hooks.wrap("card2", Tip2, "render", cardWrap, { outermost = true })      -- OnGameStart runs the hook again
local mid = Tip2.render
Tip2.render = function(...) order2[#order2 + 1] = "late"; return mid(...) end        -- and wraps again before the tick
game.fire("OnTick")
order2 = {}
Tip2.render()
eq(table.concat(order2, ","), "card,late,foreign,game", "after the next tick the card is outermost and runs once; its older layers pass through")

-- Per-instance wraps keep their chain on the instance ---------------------------------------------------------------------
local Pane2 = {}
function Pane2.onMouseDown() return "class" end
local paneA, paneB = setmetatable({}, { __index = Pane2 }), setmetatable({}, { __index = Pane2 })
for _, pane in ipairs({ paneA, paneB }) do
    Hooks.wrap("panes", pane, "onMouseDown", function(nextFn) return nextFn() .. "+wrapped" end, { instance = true })
end
eq(paneA.onMouseDown(), "class+wrapped", "an instance is wrapped")
eq(paneB.onMouseDown(), "class+wrapped", "each instance has its own")
eq(Pane2.onMouseDown(), "class", "the class is untouched")
eq(Hooks.original(paneA, "onMouseDown"), Pane2.onMouseDown, "original() of an instance is the class's function")
check(rawget(paneA, "_secondNatureHooks") ~= nil, "the chain lives on the instance")
check(rawget(Pane2, "_secondNatureHooks") == nil, "and not on its class")
-- rest = false: a handler that keeps failing is logged (once per message) and runs again next time, never rested;
-- an ordinary handler rests after restAfter failures in a row.
do
    S.clock(9000)
    local ran = { steady = 0, ordinary = 0 }
    Hooks.on("alpha", "OnPlayerUpdate", function() ran.steady = ran.steady + 1 error("bad frame") end, "steady", { rest = false })
    Hooks.on("alpha", "OnPlayerUpdate", function() ran.ordinary = ran.ordinary + 1 error("bad frame") end, "ordinary")
    for _ = 1, 30 do game.fire("OnPlayerUpdate") end
    eq(ran.steady, 30, "a handler registered with rest = false runs every time")
    eq(ran.ordinary, Log.config.restAfter, "an ordinary one rests after restAfter failures")
    eq(faults(Log, "alpha", "alpha:OnPlayerUpdate:steady"), 1, "the steady one's failure is logged once, not every frame")
    -- A frame that works again after failures needs no wait.
    local broken = true
    local worked = 0
    Hooks.on("alpha", "OnTick", function() if broken then error("not yet") end worked = worked + 1 end, "recovering", { rest = false })
    for _ = 1, 20 do game.fire("OnTick") end
    broken = false
    game.fire("OnTick")
    eq(worked, 1, "and it works on the next frame once the state is right")
end
-- outermost is checked again when a repeat wrap finds its wrapper already on top ---------------------------------------
-- (A second world: the wrapper is outside at game start, and a mod then wraps over it with something that never calls it.)
do
    local Tip3 = { render = function() return "game" end }
    local cardWrap = function(nextFn) return "card+" .. tostring(nextFn()) end
    Hooks.wrap("card3", Tip3, "render", cardWrap, { outermost = true })
    game.fire("OnTick")
    Hooks.wrap("card3", Tip3, "render", cardWrap, { outermost = true })      -- the next world's game start: already on top
    local inner = Tip3.render
    Tip3.render = function() return "mod's own" end
    game.fire("OnTick")
    check(Tip3.render ~= inner and Tip3.render() == "card+mod's own", "put outside the mod that wrapped after the second start")
    -- A wrapper that is not outermost is left where it is.
    local Tip4 = { render = function() return "game" end }
    local plain = function(nextFn) return nextFn() end
    Hooks.wrap("card4", Tip4, "render", plain)
    Hooks.wrap("card4", Tip4, "render", plain)
    local own = Tip4.render
    Tip4.render = function() return "mod's own" end
    game.fire("OnTick")
    eq(Tip4.render(), "mod's own", "an ordinary wrapper is not put back on top")
end
-- isOff and quiet ------------------------------------------------------------------------------------------------------
do
    eq(Hooks.isOff("never named"), false, "a module nobody named is on")
    Hooks.off("beta")
    eq(Hooks.isOff("beta"), true, "off")
    Hooks.enable("beta")
    eq(Hooks.isOff("beta"), false, "on again")
    local Tip5 = { render = function() return "game" end }
    Hooks.wrap("core", Tip5, "render", function(nextFn) return "core+" .. tostring(nextFn()) end)
    Hooks.wrap("autopilot", Tip5, "render", function(nextFn) return "food+" .. tostring(nextFn()) end)
    eq(Tip5.render(), "food+core+game", "both wrappers run")
    local ok, seen = Hooks.quiet("core", Tip5.render)
    check(ok and seen == "core+game", "quiet for the core: the other module's wrapper passes through, its own runs: " .. tostring(seen))
    eq(Tip5.render(), "food+core+game", "and everything is as it was afterwards")
    local failed, why = Hooks.quiet("core", function() error("inside") end)
    check(not failed and tostring(why):find("inside", 1, true), "a failure inside comes back as pcall's")
    eq(Tip5.render(), "food+core+game", "also after a failure")
end
-- lifecycle -----------------------------------------------------------------------------------------------------------
do
    local log = {}
    check(Hooks.lifecycle("life", "other.mod", function() log[#log + 1] = "off1" end, function() log[#log + 1] = "on1" end), "a pair is registered")
    Hooks.lifecycle("life", "other.mod", function() log[#log + 1] = "off2" end, function() log[#log + 1] = "on2" end)
    Hooks.lifecycle("life", "second", function() log[#log + 1] = "offB" end)
    local ticks = 0
    Hooks.on("life", "OnTick", function() ticks = ticks + 1 end, "t")
    Hooks.off("life")
    eq(table.concat(log, ","), "off2,offB", "switching off tells each pair once (the same id replaced the first), after the handlers are out")
    game.fire("OnTick")
    eq(ticks, 0, "and the handler is out")
    Hooks.enable("life")
    eq(table.concat(log, ","), "off2,offB,on2", "switching on tells the pairs that have an on")
    game.fire("OnTick")
    eq(ticks, 1, "with the handler back")
    Hooks.off("life")
    eq(Hooks.lifecycle("life", "late", function() log[#log + 1] = "late" end), false, "nothing is registered for a module that is off")
    Hooks.enable("life")
    eq(log[#log], "on2", "so it never runs")
    Hooks.on("life", "OnTick", function() end, "t")
    Hooks.lifecycle("bad", "fails", function() error("boom") end)
    Hooks.off("bad")
    check(Hooks.isOff("bad"), "a failing off does not stop the switching off")
end
S.pass("runtime/hooks")
