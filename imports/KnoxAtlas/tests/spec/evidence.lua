-- DAT-06: what a search result stands on is one of a few evidence classes kept apart, and a
-- revisit prediction (an inference, PRD 4) is not one of them and never enters a result.
--   lua5.1 tests/spec/evidence.lua
--
-- The expected classes come from PRD section 4 (Evidence classes), not from the code:
--   Definition            -> "definition"  (an item or recipe the game defines)
--   Static placement      -> "map"         (a building, room or street the map holds)
--   Possible source       -> "likely"      (the loot tables the game is running) and "listed" (a source's pack)
--   Conditional spawn     -> no search class: a restock rule is told in the container's own menu
--   Personal observation  -> "seen"
--   User annotation       -> "saved"
--   Inference             -> none: what Revisit.advice says is a forecast, shown in the menu of a
--                            container, worded as revisit evidence and never as stock or as seen
package.path = "Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
local failed, passed = 0, 0
local function test(name, fn)
    local ok, why = xpcall(fn, debug.traceback)
    if ok then passed = passed + 1 else failed = failed + 1 io.write("FAIL " .. name .. "\n     " .. tostring(why) .. "\n") end
end
local function eq(got, want, what)
    if got ~= want then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

local Log = require "KnoxAtlas/Log"
Log.sink = function() end
local Query = require "KnoxAtlas/Query"
local Search = require "KnoxAtlas/Search"
local Why = require "KnoxAtlas/Why"
local Memory = require "KnoxAtlas/Memory"
local Items = require "KnoxAtlas/Items"
local World = require "KnoxAtlas/World"
local Loot = require "KnoxAtlas/Loot"
local Places = require "KnoxAtlas/Places"

local CLASSES = { "definition", "map", "likely", "listed", "seen", "saved" }
local allowed = {}
for _, c in ipairs(CLASSES) do allowed[c] = true end

test("the classes a result can stand on are exactly those the PRD's table gives a place to", function()
    local have = {}
    for value in pairs(Query.FIELDS.evidence.values) do have[#have + 1] = value end
    table.sort(have)
    local want = {}
    for _, c in ipairs(CLASSES) do want[#want + 1] = c end
    table.sort(want)
    eq(table.concat(have, ","), table.concat(want, ","))
    for _, c in ipairs(CLASSES) do eq(select(2, Query.parse("evidence:" .. c)), nil, c .. " is a class") end
end)

test("a forecast is not a class: asking for one is refused, not matched to something close", function()
    for _, word in ipairs({ "inference", "revisit", "predicted", "forecast", "stock", "restock", "probable" }) do
        local tree, problem = Query.parse("evidence:" .. word)
        eq(tree, nil, word) eq(problem, "value", word)
    end
end)

-- What reads Revisit's forecasts. A result is made by Search, Query, Why, Memory and the rows
-- drawn from them; none of them may reach for a forecast.
test("the only code that reads Revisit is the code that learns from visits and the menu that says the forecast", function()
    -- Nothing loaded so far (Search, Query, Why, Memory, Items, World, Loot, Places) has pulled it in.
    eq(package.loaded["KnoxAtlas/Revisit"], nil, "Revisit loaded by a module that makes results")
    eq(package.loaded["KnoxAtlas/Hypotheses"], nil, "Hypotheses loaded by a module that makes results")
    local found = {}
    local list = io.popen("grep -rl 'KnoxAtlas/Revisit' Contents/mods/KnoxAtlas/42/media/lua/client")
    for path in list:lines() do found[#found + 1] = path:match("client/KnoxAtlas/(.*)%.lua$") end
    list:close()
    table.sort(found)
    eq(table.concat(found, ","), "Game,Watch,ui/Actions", "the files that require Revisit")
end)

-- A small world: a hammer and nails, a kitchen and a toolstore, one container seen, one place saved.
local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end
local function item(name, full, category) return { getDisplayName = function() return name end, getFullName = function() return full end, getDisplayCategory = function() return category end,
    getObsolete = function() return false end, isHidden = function() return false end } end
local function room(name) return { getName = function() return name end, getZ = function() return 0 end } end
local function building(x, y, ...)
    local rooms = {}
    for _, n in ipairs({ ... }) do rooms[#rooms + 1] = room(n) end
    return { getRooms = function() return list(rooms) end, getX = function() return x end, getY = function() return y end, getX2 = function() return x + 10 end, getY2 = function() return y + 10 end }
end
local function world()
    local step = Items.builder(list({ item("Hammer", "Base.Hammer", "Tool"), item("Nails", "Base.Nails", "Material"), item("Hand Saw", "Base.Saw", "Tool") }))
    while not step() do end
    step = World.builder(list({ building(0, 0, "kitchen", "bedroom"), building(1000, 0, "kitchen"), building(5000, 0, "toolstore") }))
    while not step() do end
    step = Loot.builder({ modifier = function() return 1 end, suburbs = { kitchen = { counter = { rolls = 1, items = { "Nails", 40 } } }, toolstore = { shelves = { rolls = 1, items = { "Nails", 50, "Hammer", 50 } } } } })
    while not step() do end
    Memory.reset()
    Places.list, Places.routes, Places.searches, Places.collections = { { name = "Hammer stash", x = 5, y = 5 } }, {}, {}, {}
    Memory.observe({ key = "c1", x = 3, y = 3, z = 0, type = "counter", building = World.buildings[1].id, room = "kitchen", rid = "0,0,5,5,0", items = { ["Base.Nails"] = 2 }, count = 2, at = 8 }, true)
end

local QUERIES = { "hammer", "nails", "saw", "kind:item", "kind:container", "kind:place", "kitchen", "toolstore", "stash", "evidence:seen", "evidence:likely", "evidence:definition", "evidence:saved",
    "evidence:map", "ALL_OF(nails, hammer) WITHIN building", "ALL_OF(nails, hammer) WITHIN room" }

-- Every row of every query: what it is, what it stands on, and the numbers that come with it.
local function snapshot()
    local out = {}
    for _, text in ipairs(QUERIES) do
        local rows = Search.run(text, 0, 0, 40, { now = 10 })
        for _, r in ipairs(rows) do
            out[#out + 1] = table.concat({ text, tostring(r.kind), tostring(r.title), table.concat(r.evidence or { "-" }, "+"), tostring(r.newest), tostring(r.chance), tostring(r.seenHere), tostring(r.count) }, "|")
        end
    end
    return out
end

test("every result stands on a class the PRD names, and a result with none says so rather than borrowing one", function()
    world()
    local checked, none = 0, 0
    for _, text in ipairs(QUERIES) do
        for _, r in ipairs((Search.run(text, 0, 0, 40, { now = 10 }))) do
            checked = checked + 1
            if r.evidence == nil then none = none + 1
            else
                eq(type(r.evidence), "table", text .. ": " .. tostring(r.title))
                eq(#r.evidence > 0, true, text .. ": " .. tostring(r.title) .. " has an empty list of evidence")
                for _, e in ipairs(r.evidence) do eq(allowed[e], true, text .. ": " .. tostring(r.title) .. " stands on '" .. tostring(e) .. "'") end
            end
        end
    end
    eq(checked > 20, true, "rows looked at: " .. checked)
    -- Seen, kept apart from what the tables say, in the same answer.
    local seen = {}
    for _, r in ipairs((Search.run("kind:item", 0, 0, 40, { now = 10 }))) do seen[r.title] = table.concat(r.evidence or {}, "+") end
    eq(seen["Nails"] ~= nil and seen["Nails"]:find("seen", 1, true) ~= nil, true, "nails were seen in a counter")
    eq(seen["Hand Saw"], "definition", "a saw nobody has seen and no table lists is only defined")
end)

test("a strong forecast of new contents changes no result: the same rows, the same evidence, the same numbers", function()
    world()
    local before = snapshot()
    eq(#before > 20, true)
    local Revisit = require "KnoxAtlas/Revisit"
    Revisit.reset()
    local key = Revisit.groupKey(Revisit.generation({ interval = 168, maxItems = 5, seenHours = 0 }), false, "kitchen", 30)
    -- Thirty days, thirty buildings, new contents every time: the forecast is as sure as it gets.
    for i = 1, 40 do Revisit.observe(key, "b" .. i, i * 30, true) end
    local p, n = Revisit.estimate(key)
    eq(p > 0.9, true, "the forecast is strong: " .. p) eq(n, 40)
    local after = snapshot()
    eq(#after, #before, "number of rows")
    for i = 1, #before do eq(after[i], before[i], "row " .. i) end
    -- The container seen is still only seen: its row names no forecast.
    for _, r in ipairs((Search.run("kind:container", 0, 0, 40, { now = 10 }))) do
        eq(table.concat(r.evidence or {}, "+"), "seen", tostring(r.title))
        for field in pairs(r) do eq(tostring(field):lower():find("revisit", 1, true), nil, "a row field named after a forecast: " .. tostring(field)) end
    end
    -- And the words for a row's evidence (Why) have no forecast among them.
    eq(Why.evidence({ evidence = { "seen" }, newest = 8 }, function(k) return k end, function() return "" end) ~= nil, true)
    Revisit.reset()
end)

io.write(string.format("%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
