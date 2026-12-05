-- The pure parts of the lab's ground-truth oracle (lab/oracle.lua, REL-03), run outside the game. Expected values are worked
-- out by hand. What the oracle reads in a game, and that the mod's state is the same before and after, is checked in the
-- running game (lab/oracle_run.py); that the oracle may touch only the mod's read-only surface and that no shipped Lua names it
-- is tools/check.py (check_oracle).
--   lua5.1 tests/run.lua [path to the game's media folder] lab_oracle
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

ORACLE_EXPORT = true
local O = dofile("lab/oracle.lua")

test("counts by type", function()
    local c = O.counts({ "Base.Nails", "Base.Hammer", "Base.Nails" })
    eq(c["Base.Nails"], 2) eq(c["Base.Hammer"], 1) eq(c["Base.Saw"], nil)
end)

test("a difference is a count that is not the engine's, a type the mod lacks, or one the engine does not have", function()
    local out = O.diff({ A = 2, B = 1 }, { A = 1, C = 3 })
    eq(#out, 3)
    eq(out[1], "A 1 seen, 2 there") eq(out[2], "missing B x1") eq(out[3], "phantom C x3")
    eq(#O.diff({ A = 2 }, { A = 2 }), 0) eq(#O.diff({}, nil), 0)
end)

test("a container: no record is not seen, ungenerated contents are not compared, the rest match or differ", function()
    local truth = { explored = true, items = { A = 2 }, building = "0,0,10,10", type = "fridge" }
    eq(O.judge(truth, nil), "not seen")
    eq(O.judge({ explored = false, items = {}, building = "x", type = "fridge" }, { items = { Z = 1 }, building = "y", type = "fridge" }), "not generated", "nothing is said of what is not there yet, even against a record")
    eq(O.judge(truth, { items = { A = 2 }, building = "0,0,10,10", type = "fridge" }), "match")
    local verdict, problems = O.judge(truth, { items = { A = 1 }, building = "0,0,10,10", type = "fridge" })
    eq(verdict, "differs") eq(problems[1], "A 1 seen, 2 there")
    verdict, problems = O.judge(truth, { items = { A = 2 }, building = "1,1,2,2", type = "fridge" })
    eq(verdict, "differs") eq(problems[1], "building 1,1,2,2 seen, 0,0,10,10 there")
    verdict, problems = O.judge(truth, { items = { A = 2 }, building = "0,0,10,10", type = "crate" })
    eq(verdict, "differs") eq(problems[1], "type crate seen, fridge there")
end)

test("a building: id, rooms by name and room count", function()
    local truth = { id = "0,0,10,10", rooms = { kitchen = 1, bedroom = 2 }, roomCount = 3 }
    eq(O.judgeBuilding(truth, { id = "0,0,10,10", rooms = { kitchen = 1, bedroom = 2 }, roomCount = 3 }), "match")
    eq(O.judgeBuilding(truth, nil), "missing")
    local verdict, problems = O.judgeBuilding(truth, { id = "0,0,10,10:b-1", rooms = { kitchen = 1, bar = 2 }, roomCount = 3 })
    eq(verdict, "differs") eq(problems[1], "id 0,0,10,10:b-1 against 0,0,10,10") eq(problems[2], "rooms: missing bedroom x2") eq(problems[3], "rooms: phantom bar x2")
end)

test("the respawn rules: the engine's options against what the mod reads; an absent rule is unknown, not zero", function()
    local truth = { HoursForLootRespawn = 0, MaxItemsForLootRespawn = 5, SeenHoursPreventLootRespawn = 0, ConstructionPreventsLootRespawn = true }
    eq(O.judgeRules(truth, { interval = 0, maxItems = 5, seenHours = 0, construction = true }), "match")
    local verdict, problems = O.judgeRules(truth, { interval = 168, maxItems = 5, seenHours = 0, construction = true })
    eq(verdict, "differs") eq(problems[1], "HoursForLootRespawn: 168 read, 0 set")
    -- A game without the rule: the engine has none (nil) and the mod must not make one up (0 would be "respawn at once").
    eq((O.judgeRules({ MaxItemsForLootRespawn = 5 }, { maxItems = 5, seenHours = 0 })), "match")
    eq((O.judgeRules({ MaxItemsForLootRespawn = 5 }, { interval = 0, maxItems = 5, seenHours = 0 })), "differs")
end)

test("a fingerprint is the same for the same contents in any order, and changes with any change", function()
    local a = { x = 1, y = { 2, 3, name = "n" }, flag = true }
    local b = { flag = true, y = { name = "n", 2, 3 }, x = 1 }
    local fa, fb = O.fingerprint({ m = a }), O.fingerprint({ m = b })
    eq(fa, fb)
    b.y[2] = 4
    eq(O.fingerprint({ m = b }) ~= fa, true, "a number changed")
    b.y[2] = 3 b.extra = false
    eq(O.fingerprint({ m = b }) ~= fa, true, "a key added")
    b.extra = nil
    eq(O.fingerprint({ m = b }), fa, "and back")
    a.y.name = "m"
    eq(O.fingerprint({ m = a }) ~= fa, true, "a string changed")
end)

test("a fingerprint follows a cycle once, sees a shared table as its contents, and says where it stopped", function()
    local a = { n = 1 }
    a.self = a
    local fp, nodes, cut = O.fingerprint({ m = a })
    eq(type(fp), "string") eq(nodes, 1) eq(cut, 0)
    -- A chain 200 deep: cut off where it is deeper than 150, and said.
    local chain = {}
    local at = chain
    for _ = 1, 200 do at.next = {} at = at.next end
    local _, n2, cut2 = O.fingerprint({ m = chain })
    eq(cut2, 1) eq(n2, 151)
    -- Functions are not contents.
    eq(O.fingerprint({ m = { f = function() end } }), O.fingerprint({ m = { f = function() return 1 end } }))
end)

test("records and buildings the real modules made are judged through their accessors (a record keeps its items, a building its rooms, as one string)", function()
    local Memory, World = require "KnoxAtlas/Memory", require "KnoxAtlas/World"
    local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end
    local function room(name) return { getName = function() return name end, getZ = function() return 0 end } end
    local def = { getRooms = function() return list({ room("kitchen"), room("bedroom"), room("kitchen") }) end,
        getX = function() return 0 end, getY = function() return 0 end, getX2 = function() return 10 end, getY2 = function() return 10 end }
    local step = World.builder(list({ def }))
    while not step() do end
    Memory.reset()
    Memory.observe({ key = "c1", x = 3, y = 3, z = 0, type = "counter", building = World.buildings[1].id, room = "kitchen", rid = "0,0,5,5,0",
        items = { ["Base.Nails"] = 2, ["Base.Hammer"] = 1 }, count = 3, at = 8 }, true)
    local record, b = Memory.find("c1", 3, 3), World.buildings[1]
    eq(record.items, nil, "the record holds no items table")
    eq(type(b.rooms), "string", "the building holds its rooms as a string")
    local read = { items = Memory.itemsOf, rooms = World.roomsOf, roomTotal = World.roomTotal }
    -- Two kitchens and a bedroom make three rooms; two nails and a hammer.
    eq(O.judge({ explored = true, items = { ["Base.Nails"] = 2, ["Base.Hammer"] = 1 }, building = b.id, type = "counter" }, record, read), "match")
    local verdict, problems = O.judge({ explored = true, items = { ["Base.Nails"] = 3, ["Base.Hammer"] = 1 }, building = b.id, type = "counter" }, record, read)
    eq(verdict, "differs") eq(problems[1], "Base.Nails 2 seen, 3 there")
    eq(O.judgeBuilding({ id = b.id, rooms = { kitchen = 2, bedroom = 1 }, roomCount = 3 }, b, read), "match")
    local bv, bp = O.judgeBuilding({ id = b.id, rooms = { kitchen = 1, bedroom = 1 }, roomCount = 2 }, b, read)
    eq(bv, "differs") eq(bp[1], "rooms: kitchen 2 seen, 1 there") eq(bp[2], "room count 3 against 2")
end)

T.finish()
