-- Plan edits, recent plans, previews and the reviews that followed. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/map/plan_reviews.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

local Format = require "SecondNature/Map/Format"
local Json = require "SecondNature/Core/Lang/Json"
local Roads = require "SecondNature/Map/Roads"
local Search = require "SecondNature/Map/Search"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Places = require "SecondNature/Map/Places"
local Query = require "SecondNature/Map/Query"
local Options = require "SecondNature/Map/Options"
local Packs = require "SecondNature/Map/Packs"
local Revisit = require "SecondNature/Map/Revisit"
T.quietLog()

-- The stand-ins for the game that Files and the modules over it need.
local game = T.installGame()

local town2, index = T.town2, T.index

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
local function stopNamed(name) for _, s in ipairs(Route.plan.stops) do if s.name == name then return s end end end
local function titles(text)
    local out = {}
    for _, r in ipairs((Search.run(text, 0, 0, 20))) do out[#out + 1] = r.title end
    return out
end
local function lines(list)
    local i = 0
    return { readLine = function() i = i + 1 return list[i] end, close = function() end }
end
local function manifestLine(id, lineage, version, extra)
    local m = { pack = 1, providerId = id, lineageId = lineage, version = version, license = "CC-BY-4.0", attribution = "Mapped by " .. id,
        domains = { "places" }, builds = { "42" }, maps = { "Muldraugh, KY" }, access = "owner-published test data" }
    for k, v in pairs(extra or {}) do m[k] = v end
    -- `access = false` leaves the statement out.
    if m.access == false then m.access = nil end
    return Json.encode(m)
end
local function loadPacks(packs, kept, known, damaged, extra)
    Packs.reset()
    Packs.applySettings(known)
    local mods = {}
    for mod in pairs(packs) do mods[#mods + 1] = mod end
    table.sort(mods)
    local env = { mods = mods, build = "42.22.2", maps = { "Muldraugh, KY" },
        open = function(mod) return packs[mod] and lines(packs[mod]) end,
        load = function(id)
            local out = { rows = kept[id], damaged = damaged and damaged[id] or false }
            return function() return true end, out
        end }
    for k, v in pairs(extra or {}) do env[k] = v end
    local step = Packs.loadJob(env)
    for _ = 1, 10000 do if step() then break end end
end

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for fonts.
T.installUI()
T.loadKeepingEnv("SecondNature/Map/Game")

test("a stop on a floor is reached only on that floor; reaching it without its chosen road is said", function()
    town2() px, py = 100, 10
    local stop = Route.goTo({ name = "Upstairs", x = 300, y = 10, z = 2 })
    Trip.update(300, 10, 0)
    eq(Route.plan.stops[1].done, nil, "the right spot on the wrong floor is not arrival")
    Trip.update(300, 10, 2)
    eq(Route.plan.stops[1].done, true)
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start()
    Trip.update(300, 10, nil)
    eq(Route.plan.stops[1].done, true) eq(Route.plan.stops[1].withoutRoad, true, "Main St was never driven")
end)
test("planned stays add to the time, and are checked when saved", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("A"), "dwell", 15) Route.setRule(stopNamed("B"), "dwell", 30)
    eq(Route.dwellSeconds(), 45 * 60)
    Route.setDone(stopNamed("A"), true)
    eq(Route.dwellSeconds(), 30 * 60, "stays at stops reached are over")
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1, dwell = 0 } } }), nil, "a stay of nothing is not a stay")
end)
test("a plan replaced or cleared can be taken back from recent plans", function()
    town2() px, py = 0, 100
    Route.clear()
    Route.drafts = {}
    Route.goTo({ name = "First", x = 100, y = 100 })
    Route.goTo({ name = "Second", x = 200, y = 100 })
    eq(#Route.drafts, 1) eq(Route.drafts[1].stops[1].name, "First")
    Route.clear()
    eq(#Route.drafts, 2) eq(Route.drafts[1].stops[1].name, "Second", "newest first")
    eq(Route.restoreDraft(2), true) eq(Route.plan.stops[1].name, "First")
    for k = 1, 10 do Route.goTo({ name = "p" .. k, x = k, y = 1 }) end
    eq(#Route.drafts, Route.DRAFTS, "only the last few")
end)
test("revisit forecasts are scored in fifths, with what was found in each", function()
    Revisit.reset()
    local key = "g|sp|kitchen|2"
    for i = 1, 40 do Revisit.observe(key, "b" .. i, i * 24, i % 4 ~= 0) end
    local r = Revisit.reliability(key)
    eq(r.n, 40) eq(#r.bins > 0, true)
    local total = 0
    for _, b in ipairs(r.bins) do total = total + b.n eq(b.forecast >= b.from and b.forecast <= b.to, true, "each forecast falls in its fifth") end
    eq(total, 40, "every outcome is in one fifth")
    Revisit.load(Revisit.rows())
    eq(Revisit.reliability(key).n, 40, "kept")
    Revisit.reset()
end)
test("floor is a field: a saved place on a floor is found by it", function()
    game.files = {}
    Places.load()
    Places.add("Attic", 5, 5, 2, "map_star") Places.add("Porch", 6, 6, 0, "map_star")
    local rows = Search.run("kind:saved floor=2", 0, 0, 10, {}) eq(#rows, 1) eq(rows[1].title, "Attic")
    rows = Search.run("kind:saved floor<1", 0, 0, 10, {}) eq(#rows, 1) eq(rows[1].title, "Porch")
end)
test("forgetting a source drops it and the choices about it", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"A","x":1,"y":1}', '{"end":1}' } }, {}, { { id = "alpha" } })
    Packs.prefer("alpha", "name")
    Packs.forget("alpha")
    eq(Packs.providers.alpha, nil) eq(#Packs.list, 0) eq(#Packs.settings.first.name, 0) eq(#(Packs.known or {}), 0)
    Packs.reset()
end)

test("second review: values, patterns and numbers read back exactly as they were built", function()
    local FilterMenu = require "SecondNature/Map/UI/FilterMenu"
    local function back(text) local t1 = Query.parse(text) return t1 and Query.print(Query.parse(Query.print(t1))) end
    local q = Query.parse(FilterMenu.term("name", "?"))
    eq(q.op, "has", "a value of ? is a value, not 'unknown'") eq(Query.parse(Query.print(q)).op, "has")
    eq(Query.parse(Query.print(Query.parse(FilterMenu.term("name", ":foo")))).values[1], ":foo")
    eq(Query.parse("weight:,,"), nil, "an empty list is unfinished, not an error")
    eq(Query.parse("/" .. FilterMenu.pattern([[a\\/,b]]) .. "/").op, "regex", "two backslashes then a slash: the slash is escaped")
    eq(Query.parse("/" .. FilterMenu.pattern([[a\/b]]) .. "/").op, "regex")
    local tiny = Query.parse("weight=0.00000000001")
    eq(tiny ~= nil, true) eq(Query.parse(Query.print(tiny)).value, tiny.value, "a tiny number reads back the same")
    local big = Query.parse("count=123456789012345678901")
    eq(Query.parse(Query.print(big)).value, big.value, "and a huge one")
    eq(back('name:a,"b"'), 'name:a,b', "a quoted value in a list stands for itself")
    local g = Query.addGroup(Query.parse(""), "weight>=1 weight<=5")
    eq(#Query.parts(g), 1, "a range added to an empty search is one chip")
    eq(Format.parseCoords("10835,10144][1"), nil, "stray brackets")
    local r = { Format.parseCoords("(10835, 10144)") } eq(r[1], 10835, "one pair around the whole is fine")
end)

test("third review: quoted lists stay one filter; ranges read dashes; ranges and groups can be changed back", function()
    local FilterMenu = require "SecondNature/Map/UI/FilterMenu"
    -- Mod ids with an underscore: picking two and then the first again leaves the second only.
    local q = Query.toggle(Query.parse(""), "mod", "brita_2")
    q = Query.parse(Query.print(Query.toggle(q, "mod", "authenticz")))
    eq(Query.print(q), 'mod:"brita_2",authenticz', "one filter with two values")
    eq(Query.hasFilter(q, "mod", "brita_2"), true, "the first is still ticked")
    eq(Query.print(Query.toggle(q, "mod", "brita_2")), "mod:authenticz", "clicking it again takes it away")
    eq(Query.parse('mod:"a,b",c').values[1], "a,b", "a comma inside quotes is part of the value")
    eq(#Query.parse('mod:"a,b",c').values, 2)
    eq(Query.parse('mod:"a" x').op, "and", "a quoted value then a word")
    eq(Query.parse('mod:"a",'), nil, "a list ending in a comma is unfinished")
    eq(Query.print(Query.parse('cat:a"b')), 'cat:a"b', "a quote inside a plain value stays")
    -- Ranges: a dash is a separator; a unit written once counts for both ends.
    eq(FilterMenu.rangeText("weight", "1-5"), "weight>=1 weight<=5")
    eq(FilterMenu.rangeText("weight", "5 to 1"), "weight>=1 weight<=5", "smaller end first")
    eq(FilterMenu.rangeText("age", "1d-12"), "age>=1d age<=12d", "a unit written once is the unit of both ends")
    eq(FilterMenu.rangeText("age", "30h-1d"), "age>=1d age<=30h", "30 hours is more than 1 day: smaller first")
    eq(FilterMenu.rangeText("age", "2-5d"), "age>=2d age<=5d")
    eq(FilterMenu.rangeText("weight", "2-5kg"), "weight>=2kg weight<=5kg")
    eq(FilterMenu.rangeText("weight", "1--5"), nil, "two dashes are not a range")
    eq(FilterMenu.rangeText("weight", "1 5 9"), nil)
    eq(FilterMenu.rangeText("weight", "a to b"), nil)
    -- A range chip offers to change the range; a group chip offers to take it apart.
    local Kit = require "SecondNature/Core/UI/Kit"
    local saved = Kit.ask
    Kit.ask = function(opts) opts.ok("3-7") end
    local tree = Query.addGroup(Query.parse("axe"), "weight>=1 weight<=5")
    local out
    local rows = FilterMenu.part(tree, Query.parts(tree)[2], function(t2) out = Query.print(t2) end)
    local function find(id) for _, r in ipairs(rows) do if r.id == id then return r end end end
    find("changeRange").run()
    eq(out, "axe (weight>=3 weight<=7)", "the range replaced in its place")
    find("ungroup").run()
    eq(out, "axe weight>=1 weight<=5", "taken apart into its conditions")
    Kit.ask = saved
    eq(Query.replace(Query.parse("axe saw"), 1, "ALL_OF(a, b) WITHIN building"), nil, "ALL_OF cannot replace one part")
end)

test("best order is worked out in steps and previewed only if the route did not change", function()
    Route.clear()
    px, py = 0, 0
    -- On a line east of the player, listed out of order: the shortest order is by distance.
    local xs = { 50, 10, 90, 30, 70, 20, 80, 40, 60, 100 }
    local stops = {}
    for k, x in ipairs(xs) do stops[k] = { name = "s" .. x, x = x, y = 0 } end
    Route.addMany(stops, true)
    local step, out = Route.orderJob(Route.plan.stops, { x = 0, y = 0 })
    local steps = 1
    while not step() do steps = steps + 1 end
    local got = {}
    for k, s in ipairs(out.order) do got[k] = s.name end
    eq(table.concat(got, ","), "s10,s20,s30,s40,s50,s60,s70,s80,s90,s100")
    eq(out.after, 100, "100 m out along the line") eq(steps > 1, true, "more than one step")
    -- 100 stops: no step compares more pairs than allowed.
    local many = {}
    for k = 1, 100 do many[k] = { name = "m" .. k, x = (k * 37) % 101, y = (k * 53) % 97 } end
    Route.addMany(many, true)
    local calls, most, count = 0, 0, 0
    local real = math.sqrt
    math.sqrt = function(v) count = count + 1 return real(v) end
    local step2 = Route.orderJob(Route.plan.stops, { x = 0, y = 0 })
    local finished = false
    while not finished do
        count = 0
        finished = step2()
        calls = calls + 1
        if count > most then most = count end
    end
    math.sqrt = real
    -- Each pair compared asks for at most four new distances.
    eq(most <= 4 * Route.ORDER_PAIRS + 100, true, "bounded step: " .. most) eq(calls > 10, true)
    -- Already in order: nothing shorter.
    Route.addMany({ { name = "a", x = 10, y = 0 }, { name = "b", x = 20, y = 0 }, { name = "c", x = 30, y = 0 } }, true)
    local s3, o3 = Route.orderJob(Route.plan.stops, { x = 0, y = 0 })
    while not s3() do end
    eq(o3.why, "same") eq(o3.order, nil)
    -- In the background: the route changed before the job ended, so nothing is shown.
    Route.addMany(stops, true)
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got2, why2 = "none", nil
    Route.previewOrder(function(p, why) got2, why2 = p, why end)
    Route.setReturn(true)
    while not pending() do end
    finish()
    eq(got2, nil) eq(why2, "changed")
    -- Unchanged: the preview comes, and the route is not touched until it is applied.
    Route.setReturn(false)
    local before = Route.plan.stops[1].name
    got2 = "none"
    Route.previewOrder(function(p, why) got2, why2 = p, why end)
    -- Two jobs: the order, then the preview's legs.
    for _ = 1, 2 do
        if got2 == "none" then while not pending() do end finish() end
    end
    Route.env.background = nil
    eq(type(got2), "table") eq(Route.plan.stops[1].name, before, "a preview changes nothing")
    eq(Route.apply(got2), true) eq(Route.plan.stops[1].name, "s10")
    Route.clear()
end)


-- Fourth review (Claude and GPT) -----------------------------------------------------------
test("fourth review: the ground floor is a floor; a floor not known is any floor", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Ground", x = 300, y = 10, z = 0 }) Route.start()
    Trip.update(300, 10, 2)
    eq(Route.plan.stops[1].done, nil, "upstairs is not the ground floor")
    Trip.update(300, 10, 0)
    eq(Route.plan.stops[1].done, true)
    Route.goTo({ name = "Anywhere", x = 300, y = 10 }) Route.start()
    Trip.update(300, 10, 2)
    eq(Route.plan.stops[1].done, true, "no floor known: reached on any")
end)
test("fourth review: driving the chosen road to a stop just past its end is driving it", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "End", x = 300, y = 110 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start()
    Route.calculate("test")
    for _, p in ipairs({ { 100, 60 }, { 100, 99 }, { 130, 100 }, { 160, 100 }, { 190, 100 }, { 220, 100 }, { 250, 100 }, { 280, 100 }, { 289, 100 } }) do
        now = now + 1000 px, py = p[1], p[2] Trip.update(px, py, 0)
    end
    eq(Route.plan.stops[1].done, true, "reached at (289, 100), 14.9 tiles away")
    eq(Route.plan.vias[1].passed, true) eq(Route.plan.stops[1].withoutRoad, nil)
end)
test("fourth review: 'reached without its road' belongs to one trip", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start()
    Trip.update(300, 10, nil)
    eq(Route.plan.stops[1].withoutRoad, true)
    local saved = Places.template(Route.export())
    eq(saved.stops[1].withoutRoad, nil, "not in a saved route")
    Route.start()
    eq(Route.plan.stops[1].done, nil) eq(Route.plan.stops[1].withoutRoad, nil, "a new trip starts clean")
end)
test("fourth review: recent plans keep a plan once, and come back as they were", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "A", x = 100, y = 100 })
    Route.goTo({ name = "B", x = 200, y = 100 })
    Route.undoLast()
    eq(Route.plan.stops[1].name, "A")
    Route.goTo({ name = "B", x = 200, y = 100 })
    local count = 0
    for _, d in ipairs(Route.drafts) do if d.stops[1].name == "A" then count = count + 1 end end
    eq(count, 1, "A once, after go to, undo and go to again")
    Route.goTo({ name = "C", x = 300, y = 100 }) Route.addStop({ name = "D", x = 350, y = 100 }, "last")
    Route.setDone(stopNamed("C"), true)
    Route.clear()
    eq(Route.drafts[1].stops[1].name, "C")
    eq(Route.restoreDraft(1), true)
    eq(Route.plan.stops[1].name, "C") eq(Route.plan.stops[1].done, true, "a reached stop stays reached")
    -- Kept as a file of their own, a line per draft and per stop, each draft put together
    -- and checked like a saved route.
    local before, names = #Route.drafts, {}
    for i, d in ipairs(Route.drafts) do names[i] = #d.stops .. ":" .. d.stops[1].name end
    local rows = Route.Drafts.rows()
    local back = {}
    for _, r in ipairs(rows) do back[#back + 1] = Route.Drafts.accept(r) end
    eq(#back, #rows) eq(Route.Drafts.accept({ stops = "nonsense" }), nil)
    eq(#rows > before, true, "a stop a line")
    Route.Drafts.load(back) eq(#Route.drafts, before)
    for i, d in ipairs(Route.drafts) do eq(#d.stops .. ":" .. d.stops[1].name, names[i]) end
    -- A draft whose stops do not read as a route is left out, not loaded half.
    Route.Drafts.load({ { t = "draft", i = 1, plan = {} }, { t = "stop", i = 1, s = { name = "x" } } })
    eq(#Route.drafts, 0)
    Route.clear() Route.drafts = {}
end)
test("fourth review: a range on its own stays a range; ranges with signs and dots; numbers that read back", function()
    local FilterMenu = require "SecondNature/Map/UI/FilterMenu"
    local alone = Query.parse(Query.print(Query.addGroup(Query.parse(""), "weight>=1 weight<=5")))
    eq(#Query.parts(alone), 1, "one chip after printing and reading back")
    local rows = FilterMenu.part(alone, Query.parts(alone)[1], function() end)
    local ids = {}
    for _, r in ipairs(rows) do ids[r.id] = true end
    eq(ids.changeRange, true) eq(ids.ungroup, true)
    eq(Query.print(alone), "(weight>=1 weight<=5)")
    eq(FilterMenu.rangeText("floor", "1 to -1"), "floor>=-1 floor<=1", "a basement is below zero")
    eq(FilterMenu.rangeText("floor", "-2 to 0"), "floor>=-2 floor<=0")
    eq(FilterMenu.rangeText("floor", "1-3"), "floor>=1 floor<=3", "a dash between numbers is still a separator")
    eq(FilterMenu.rangeText("weight", "1..5"), "weight>=1 weight<=5")
    eq(FilterMenu.rangeText("weight", "1 to -1"), nil, "a weight is never below zero: two dashes or a sign is refused")
    eq(Query.parse("weight=1e999"), nil, "too big to compare with")
    eq(FilterMenu.term("cat", ""), nil) eq(FilterMenu.term("cat", '""'), nil)
    eq(Format.parseCoords("(10835,10144]"), nil, "brackets that do not match")
    eq(Format.parseCoords("[10835, 10144]"), 10835)
end)

test("fifth review: distinct plans stay distinct; a preview made stale while its legs are worked out is dropped; a route holds 100 stops", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.keepDraft(Route.plan, "test")
    Route.setRule(stopNamed("A"), "approach", { x = 110, y = 100 })
    Route.keepDraft(Route.plan, "test")
    eq(#Route.drafts, 2, "a changed place to leave the vehicle is another plan")
    Route.keepDraft(Route.plan, "test")
    eq(#Route.drafts, 2, "the same plan again is kept once")
    -- The order is worked out, then the route changes while the preview's legs are.
    local xs = { 50, 10, 90, 30, 70 }
    local stops = {}
    for k, x in ipairs(xs) do stops[k] = { name = "s" .. x, x = x, y = 0 } end
    Route.addMany(stops, true)
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got, why = "none", nil
    Route.previewOrder(function(p, w) got, why = p, w end)
    while not pending() do end
    finish()
    Route.setReturn(true)
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(got, nil) eq(why, "changed")
    Route.setReturn(false)
    local many = {}
    for k = 1, 100 do many[k] = { name = "m" .. k, x = k, y = 0 } end
    Route.addMany(many, true)
    local ok, full = Route.addStop({ name = "one more", x = 5, y = 5 }, "last")
    eq(ok, false) eq(full, "full") eq(#Route.plan.stops, 100)
    -- A thousand stops: the nearest-first part looks at a bounded number of stops a step.
    local big = {}
    for k = 1, 1000 do big[k] = { id = k, name = "b" .. k, x = (k * 37) % 1009, y = (k * 53) % 997 } end
    local real, count, most = math.sqrt, 0, 0
    math.sqrt = function(v) count = count + 1 return real(v) end
    local step = Route.orderJob(big, { x = 0, y = 0 })
    for _ = 1, 50 do count = 0 step() if count > most then most = count end end
    math.sqrt = real
    eq(most <= 4 * Route.ORDER_PAIRS, true, "bounded: " .. most)
    Route.clear() Route.drafts = {}
end)
test("fifth review: signs after a dash, numbers too long to be numbers, one pair of brackets", function()
    local FilterMenu = require "SecondNature/Map/UI/FilterMenu"
    eq(FilterMenu.rangeText("floor", "-2--1"), "floor>=-2 floor<=-1")
    eq(FilterMenu.rangeText("weight", "1--5"), nil)
    eq(Query.parse("weight=" .. string.rep("9", 309)), nil, "infinity is not a weight")
    eq(Format.parseCoords("([10835,10144])"), nil, "brackets inside brackets")
end)

test("sixth review: coming from beside the road is not driving it; old plans' floor 0; the newest preview wins; blank phrases", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "End", x = 300, y = 110 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start() Route.calculate("test")
    for _, p in ipairs({ { 292, 135 }, { 292, 116 } }) do now = now + 1000 px, py = p[1], p[2] Trip.update(px, py, 0) end
    eq(Route.plan.stops[1].done, true) eq(Route.plan.vias[1].passed, nil, "came from the south, off any road")
    eq(Route.plan.stops[1].withoutRoad, true)
    local old = Places.aRoute({ name = "Old", stops = { { id = 1, name = "a", x = 1, y = 1, z = 0 }, { id = 2, name = "b", x = 2, y = 2, z = 2 } } })
    eq(old.stops[1].z, nil, "an old plan's 0 was the default for not known") eq(old.stops[2].z, 2)
    local new = Places.aRoute({ name = "New", floorsKnown = true, stops = { { id = 1, name = "a", x = 1, y = 1, z = 0 } } })
    eq(new.stops[1].z, 0, "a plan made since: 0 is the ground floor")
    -- Shorter order asked for, then Reverse: the order's preview is dropped, Reverse is shown.
    local xs = { 50, 10, 90, 30, 70 }
    local stops = {}
    for k, x in ipairs(xs) do stops[k] = { name = "s" .. x, x = x, y = 0 } end
    Route.addMany(stops, true)
    local jobs = {}
    Route.env.background = function(st, fin) jobs[#jobs + 1] = { st, fin } end
    local orderGot, orderWhy, revGot = "none", nil, "none"
    Route.previewOrder(function(p, w) orderGot, orderWhy = p, w end)
    Route.preview(Route.reverse, function(p) revGot = p end)
    local function run(j) while not j[1]() do end j[2]() end
    run(jobs[2]) run(jobs[1])
    if jobs[3] then run(jobs[3]) end
    Route.env.background = nil
    eq(type(revGot), "table", "the newer question is answered") eq(orderGot, nil) eq(orderWhy, "superseded")
    local FilterMenu = require "SecondNature/Map/UI/FilterMenu"
    eq(FilterMenu.rangeText("floor", "-3--1"), "floor>=-3 floor<=-1")
    eq(FilterMenu.rangeText("floor", "2--1"), "floor>=-1 floor<=2")
    local Kit = require "SecondNature/Core/UI/Kit"
    local saved, Game, told = Kit.ask, require "SecondNature/Map/Game", {}
    local savedTell = Game.tell
    Game.tell = function(k) told[#told + 1] = k end
    Kit.ask = function(opts) opts.ok("   ") end
    local applied = 0
    local rows = FilterMenu.add(Query.parse("axe"), { facets = {}, labels = {} }, function() applied = applied + 1 end)
    for _, r in ipairs(rows) do
        if r.id == "words" then for _, c in ipairs(r.children()) do if c.id == "exact" or c.id == "leaveOut" or c.id == "word" then c.run() end end end
    end
    Kit.ask, Game.tell = saved, savedTell
    eq(applied, 0, "nothing but spaces is not a phrase") eq(told[1], "filterBad", "and the player is told")
    Route.clear()
end)

test("noticed: a whole query in brackets keeps its kind and filters for menus and search", function()
    local q = Query.parse("(kind:item axe)")
    eq(#Query.kinds(q), 1) eq(table.concat(Query.kinds(q)[1], ","), "item", "the search still looks at items only")
    eq(Query.hasFilter(q, "kind", "item"), true, "and the menu shows it ticked")
    eq(Query.print(Query.toggle(q, "kind", "place")), "(kind:item,place axe)", "another kind widens it where it is")
    eq(Query.print(Query.toggle(q, "kind", "item")), "(axe)", "clicking it again takes it out of the group")
    eq(#Query.kinds(Query.parse("kind:item (kind:item,place axe)")), 2, "both conditions must hold")
    eq(Query.kinds(Query.parse("kind:item | axe")), nil, "an either does not restrict the kind")
    -- Through a real search: values match as parts of the kind, as when a result is judged.
    index()
    local found = titles("(kind:item kind:it) hammer")
    eq(found[1], "Hammer", "kind:it is items too")
    eq(#titles("(kind:item hammer)"), #titles("kind:item hammer"), "brackets around the whole change nothing")
    eq(#titles("kind:item kind:place hammer"), 0, "nothing is both an item and a place")
    eq(Query.hasFilter(Query.parse("NOT (kind:item axe)"), "kind", "item"), false, "left out is not asked for")
end)
test("noticed: undoing a restored draft keeps the draft; applying a preview keeps roads driven meanwhile", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "A", x = 100, y = 100 })
    Route.goTo({ name = "B", x = 200, y = 100 })
    eq(Route.drafts[1].stops[1].name, "A")
    Route.restoreDraft(1)
    eq(Route.plan.stops[1].name, "A")
    Route.undoLast()
    eq(Route.plan.stops[1].name, "B")
    local kept = false
    for _, d in ipairs(Route.drafts) do if d.stops[1].name == "A" then kept = true end end
    eq(kept, true, "A is still a recent plan after the undo")
    -- A road ticked off while a preview is worked out stays ticked off once it is applied.
    px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 60 }, "last")
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got
    Route.preview(Route.reverse, function(p) got = p end)
    Route.plan.vias[1].passed = true
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(type(got), "table") eq(Route.apply(got), true)
    eq(Route.plan.vias[1].passed, true, "driven before the preview was applied")
    Route.clear() Route.drafts = {}
end)

test("noticed, review: a preview's reused legs tick off the plan's roads; the oldest draft restored survives an undo; off-screen lines do not thin the dashes", function()
    town2() px, py = 100, 10 now = 0
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.calculate("test")
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got
    Route.preview(function() return Route.addStop({ name = "Later", x = 10, y = 100 }, "last") end, function(p) got = p end)
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(Route.apply(got), true)
    local leg = Route.legs[1]
    eq(leg.vias and leg.vias[1], Route.plan.vias[1], "the reused leg's road is the plan's own")
    -- Five drafts and a plan of its own: the fifth restored, then undone, is still a draft.
    Route.clear() Route.drafts = {}
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    eq(#Route.drafts, 5) eq(Route.drafts[5].stops[1].name, "P1")
    Route.restoreDraft(5)
    eq(Route.plan.stops[1].name, "P1")
    Route.undoLast()
    local kept = false
    for _, d in ipairs(Route.drafts) do if d.stops[1].name == "P1" then kept = true end end
    eq(kept, true, "P1 is still a recent plan")
    Route.clear() Route.drafts = {}
end)

test("noticed, second review: restoring a draft loses none, undo and redo move it back and forth; a road driven after a preview is applied is ticked off", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    local function names()
        local out = {}
        for i, d in ipairs(Route.drafts) do out[i] = d.stops[1].name end
        return table.concat(out, ",")
    end
    eq(names(), "P5,P4,P3,P2,P1")
    local at
    for i, d in ipairs(Route.drafts) do if d.stops[1].name == "P3" then at = i end end
    Route.restoreDraft(at)
    eq(Route.plan.stops[1].name, "P3") eq(names(), "P6,P5,P4,P2,P1", "none lost, and the plan on show is not listed")
    Route.undoLast()
    eq(Route.plan.stops[1].name, "P6") eq(names(), "P5,P4,P3,P2,P1", "the list exactly as before the restore")
    Route.redoLast()
    eq(Route.plan.stops[1].name, "P3") eq(names(), "P6,P5,P4,P2,P1")
    -- Drive the chosen road after a detour preview was applied.
    Route.clear() Route.drafts = {}
    px, py = 100, 10 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start() Route.calculate("test")
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got
    Route.preview(function() return Route.addStop({ name = "Later", x = 10, y = 100 }, "last") end, function(p) got = p end)
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(Route.apply(got), true)
    for _, p in ipairs({ { 100, 60 }, { 100, 99 }, { 200, 100 }, { 298, 100 }, { 300, 90 }, { 300, 12 } }) do now = now + 1000 px, py = p[1], p[2] Trip.update(px, py, 0) end
    eq(stopNamed("Goal").done, true) eq(Route.plan.vias[1].passed, true) eq(stopNamed("Goal").withoutRoad, nil)
    Route.clear() Route.drafts = {}
end)

test("noticed, third review: restores undone one after another; dashes kept to a budget for the view on show, off-screen lines not counted, none past the end", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {} Route.resetUndo()
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    local function names()
        local out = {}
        for i, d in ipairs(Route.drafts) do out[i] = d.stops[1].name end
        return table.concat(out, ",")
    end
    local function restore(name) for i, d in ipairs(Route.drafts) do if d.stops[1].name == name then return Route.restoreDraft(i) end end end
    restore("P5") restore("P4")
    eq(Route.plan.stops[1].name, "P4") eq(names(), "P5,P6,P3,P2,P1")
    Route.undoLast() Route.undoLast()
    eq(Route.plan.stops[1].name, "P6") eq(names(), "P5,P4,P3,P2,P1", "as before both restores")
    Route.redoLast()
    eq(Route.plan.stops[1].name, "P5") eq(names(), "P6,P4,P3,P2,P1")
    Route.clear() Route.drafts = {} Route.resetUndo()
    -- The map layer's route drawing, on a panel that records what reaches the game.
    local MapLayer = require "SecondNature/Map/UI/MapLayer"
    local Game = require "SecondNature/Map/Game"
    local savedPos, savedLegs, savedClock = Game.position, Route.legs, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    local function panel(w, h)
        local calls = {}
        local jo = { DrawLine = function(_, _, x1, y1, x2, y2) calls[#calls + 1] = { x1, y1, x2, y2 } end, DrawTextureScaledColor = function() end }
        return { width = w, height = h, javaObject = jo }, calls
    end
    local function to(x, y) return x, y end
    local function straight(x1, y1, x2, y2) return { direct = true, pts = { x1, y1, x2, y2 }, stop = { x = x2, y = y2 } } end
    -- A hundred 500-pixel dashed lines in view: about DASHES dashes on the first frame, not 3,600.
    local legs = {}
    for k = 1, 100 do legs[k] = straight(10, k * 7, 510, k * 7) end
    Route.legs = legs
    local map, calls = panel(1600, 900)
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls <= 600 + 100, true, "bounded on the first frame: " .. #calls)
    -- One 140-pixel line: 11 dashes 14 apart, with or without lines passing outside.
    Route.legs = { straight(100, 100, 240, 100) }
    map, calls = panel(400, 400)
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls, 11)
    local many = { straight(100, 100, 240, 100) }
    for k = 1, 100 do many[#many + 1] = straight(-500, -10 * k, -100, -10 * k) end
    Route.legs = many
    map, calls = panel(400, 400)
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls, 11, "lines off the panel do not thin the dashes on it")
    -- No dash goes past the end of its line.
    Route.legs = { straight(50, 200, 1436, 200) }
    map, calls = panel(1700, 400)
    MapLayer.drawRoute(map, to, 1, false, nil)
    local furthest = 0
    for _, c in ipairs(calls) do furthest = math.max(furthest, c[1], c[3]) end
    eq(furthest <= 1436, true, "ends at " .. furthest)
    -- The same view again: kept from its second frame (the first may be a moving view's),
    -- then drawn from what was kept.
    map, calls = panel(1700, 400)
    MapLayer.drawRoute(map, to, 1, false, "view")
    local first = #calls
    eq(map.mapRouteKey, nil, "not kept on the first frame of a view")
    MapLayer.drawRoute(map, to, 1, false, "view")
    eq(map.mapRouteKey ~= nil, true, "kept on the second")
    MapLayer.drawRoute(map, to, 1, false, "view")
    eq(#calls, first * 3, "and replayed on the third: the same calls")
    Game.position, Route.legs, getTimestampMs = savedPos, savedLegs, savedClock
end)

test("noticed, fourth review: undo gives back the list of recent plans exactly; a refused change keeps redo", function()
    town2() px, py = 0, 100
    local function names()
        local out = {}
        for i, d in ipairs(Route.drafts) do out[i] = d.stops[1].name end
        return table.concat(out, ",")
    end
    local function restore(name) for i, d in ipairs(Route.drafts) do if d.stops[1].name == name then return Route.restoreDraft(i) end end end
    Route.clear() Route.drafts = {} Route.resetUndo()
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    restore("P3") Route.clear()
    Route.undoLast() Route.undoLast()
    eq(Route.plan.stops[1].name, "P6") eq(names(), "P5,P4,P3,P2,P1", "P1, pushed out by the clear, is back")
    -- No plan on show and a full list.
    Route.clear() Route.drafts = {} Route.resetUndo()
    for k = 2, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    Route.clear()
    eq(Route.plan, nil) eq(names(), "P6,P5,P4,P3,P2")
    restore("P4") Route.goTo({ name = "X", x = 5, y = 100 })
    Route.undoLast() Route.undoLast()
    eq(Route.plan, nil) eq(names(), "P6,P5,P4,P3,P2", "as before, none twice, none pushed out")
    -- A change refused after all leaves redo as it was.
    Route.clear() Route.drafts = {} Route.resetUndo()
    Route.goTo({ name = "A", x = 10, y = 100 }) Route.addStop({ name = "B", x = 20, y = 100 }, "last")
    Route.undoLast()
    eq(#Route.redo, 1)
    eq(Route.setRule(Route.plan.stops[1], "nonsense", true), false)
    eq(#Route.redo, 1, "still there") eq(Route.redoLast(), true) eq(#Route.plan.stops, 2)
    Route.clear() Route.drafts = {} Route.resetUndo()
end)

test("noticed, final review: a preview's origin goes in with its legs; a leg off the panel costs no drawing; a change in what is known of a leg is never replayed over", function()
    town2() px, py = 100, 10
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 60 }, "last")
    Route.calculate("test")
    px, py = 120, 10
    local got
    Route.preview(Route.reverse, function(p) got = p end)
    eq(Route.apply(got), true)
    eq(Route.originX, 120, "the connector starts where the preview measured it from") eq(Route.originY, 10)
    Route.clear() Route.resetUndo()
    local MapLayer = require "SecondNature/Map/UI/MapLayer"
    local Game = require "SecondNature/Map/Game"
    local savedPos, savedLegs, savedClock, savedKnown = Game.position, Route.legs, getTimestampMs, Game.known
    local savedAll = Options.get("unexplored")
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    local calls = {}
    local map = { width = 400, height = 400, javaObject = { DrawLine = function(_, _, x1, y1, x2, y2) calls[#calls + 1] = { x1, y1 } end, DrawTextureScaledColor = function() end } }
    local function to(x, y) return x, y end
    -- A road leg wholly to the left of the panel: nothing drawn, and its stretches are
    -- not worked out while it is out of sight.
    Game.known = function() return true end
    local road = { pts = { -900, 50, -700, 50, -500, 80 }, stop = { x = -500, y = 80 }, startGap = 0, endGap = 0 }
    Route.legs = { road }
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls, 0)
    -- A leg partly undiscovered, kept and replayed; once its refresh is due and the rest
    -- has been found, the next frames draw it as road rather than replaying the dashes.
    local widths = {}
    map.javaObject.DrawLine = function(_, _, x1, y1, x2, y2, width) widths[#widths + 1] = width end
    Game.known = function(x) return x < 150 end
    local visible = { pts = { 50, 50, 200, 50, 350, 80 }, stop = { x = 350, y = 80 }, startGap = 0, endGap = 0 }
    Route.legs = { visible }
    for _ = 1, 3 do MapLayer.drawRoute(map, to, 1, false, "view") end
    eq(map.mapRouteKey ~= nil, true, "kept") eq(visible.runsDone, false)
    local function dashes() local n = 0 for _, wd in ipairs(widths) do if wd == 3 then n = n + 1 end end return n end
    eq(dashes() > 0, true, "the undiscovered part is dashed")
    local rev = MapLayer.runsRev
    Game.known = function() return true end
    getTimestampMs = function() return 5000 + 4000 + 350 + 1 end
    -- The refresh is asked for by this drawing and worked out in the next frame's tick (MapLayer's background job).
    MapLayer.drawRoute(map, to, 1, false, "view")
    require("SecondNature/Core/Runtime/Work").tick(3, 3)
    eq(MapLayer.runsRev > rev, true, "what is known of it changed")
    widths = {}
    MapLayer.drawRoute(map, to, 1, false, "view")
    eq(dashes(), 0, "drawn as road now, not replayed as before")
    Game.position, Route.legs, getTimestampMs, Game.known = savedPos, savedLegs, savedClock, savedKnown
end)

test("noticed, last review: widening honours every condition on the field; a refused road choice changes nothing; two maps never replay a leg the other has learned more of", function()
    eq(Query.print(Query.toggle(Query.parse("kind:item (kind:item axe)"), "kind", "building")), "kind:item,building (kind:item,building axe)")
    -- "Use this road" on a route with no leg to give it to: refused, and the road's other
    -- choice stays as it was.
    town2() px, py = 100, 10
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "avoid")
    eq(#Route.plan.avoid, 1)
    local savedLegs, savedNext = Route.legs, Route.nextStop
    Route.legs, Route.nextStop = {}, function() return nil end
    local undos = #Route.undo
    eq(Route.chooseRoad(Roads.at(200, 100, 10), "use"), false)
    Route.legs, Route.nextStop = savedLegs, savedNext
    eq(#Route.plan.avoid, 1, "still avoided") eq(#Route.undo, undos, "and no undo step")
    Route.clear() Route.resetUndo()
    -- Two maps drawing the same legs: what one learns of a leg makes the other draw afresh.
    local MapLayer = require "SecondNature/Map/UI/MapLayer"
    local Game = require "SecondNature/Map/Game"
    local sp, sl, sc, sk = Game.position, Route.legs, getTimestampMs, Game.known
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    Game.known = function(x) return x < 150 end
    local function panel() return { width = 400, height = 400, javaObject = { DrawLine = function() end, DrawTextureScaledColor = function() end } } end
    local leg = { pts = { 50, 50, 200, 50, 350, 80 }, stop = { x = 350, y = 80 }, startGap = 0, endGap = 0 }
    Route.legs = { leg }
    local big, mini = panel(), panel()
    local function to(x, y) return x, y end
    for _ = 1, 3 do MapLayer.drawRoute(big, to, 1, false, "big") end
    local keyBefore = big.mapRouteKey
    eq(keyBefore ~= nil, true)
    -- Within the same second: the leg is due, the rest of it has been found, and the
    -- minimap is the one that works it out.
    Game.known = function() return true end
    leg.runsAt = 5000 - 4000 - 350 - 1
    MapLayer.drawRoute(mini, to, 1, true, "mini")
    -- The refresh the minimap asked for, worked out in the next frame's tick (MapLayer's background job).
    require("SecondNature/Core/Runtime/Work").tick(3, 3)
    MapLayer.drawRoute(big, to, 1, false, "big")
    eq(big.mapRouteKey == keyBefore, false, "the big map did not replay its old drawing")
    Game.position, Route.legs, getTimestampMs, Game.known = sp, sl, sc, sk
end)

test("noticed, last delta: legs off the panel are not even looked at; an either whose every branch asks for a kind is widened in each branch", function()
    local q = Query.toggle(Query.parse("(kind:item axe) | (kind:item hammer)"), "kind", "building")
    eq(Query.print(q), "kind:item,building axe | kind:item,building hammer", "each branch widened, nothing added beside")
    eq(Query.hasFilter(q, "kind", "building"), true, "and shown ticked")
    eq(Query.print(Query.toggle(q, "kind", "building")), "kind:item axe | kind:item hammer", "clicked again: back")
    eq(Query.hasFilter(Query.parse("kind:item axe | hammer"), "kind", "item"), false, "a branch without it: not asked for")
    local MapLayer = require "SecondNature/Map/UI/MapLayer"
    local Game = require "SecondNature/Map/Game"
    local sp, sl, sc, sk = Game.position, Route.legs, getTimestampMs, Game.known
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    local asked = 0
    Game.known = function() asked = asked + 1 return true end
    local map = { width = 400, height = 400, javaObject = { DrawLine = function() end, DrawTextureScaledColor = function() end } }
    Route.legs = { { pts = { -900, 50, -700, 50, -500, 80 }, stop = { x = -500, y = 80 }, startGap = 0, endGap = 0 } }
    for _ = 1, 3 do MapLayer.drawRoute(map, function(x, y) return x, y end, 1, false, "v") end
    eq(asked, 0, "nothing worked out for a leg out of sight")
    Game.position, Route.legs, getTimestampMs, Game.known = sp, sl, sc, sk
end)

T.finish()
