-- Search, the query model, picking and keeping, and filters by clicking. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] search_query
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near

local Memory = require "KnoxAtlas/Memory"
local World = require "KnoxAtlas/World"
local Items = require "KnoxAtlas/Items"
local Search = require "KnoxAtlas/Search"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Names = require "KnoxAtlas/Names"
local Places = require "KnoxAtlas/Places"
local Store = require "KnoxAtlas/Store"
T.quietLog()

-- The stand-ins for the game that the Store and the modules over it need.
local files, resetId, worldName = {}, "7", "Test"
T.installGame({ files = function() return files end, resetId = function() return resetId end, worldName = function() return worldName end })

local list, item, town2, build, index = T.list, T.item, T.town2, T.build, T.index

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
local function names()
    local out = {}
    for _, s in ipairs(Route.plan and Route.plan.stops or {}) do out[#out + 1] = s.name end
    return table.concat(out, ",")
end

-- Search -----------------------------------------------------------------------------
local function titles(text)
    local out = {}
    for _, r in ipairs((Search.run(text, 0, 0, 20))) do out[#out + 1] = r.title end
    return out
end
test("exact beats prefix beats inside a word", function()
    index()
    local r = titles("hammer")
    eq(r[1], "Hammer") eq(r[2], "Claw Hammer") eq(r[3], "Sledgehammer")
end)
test("words, exclusions, alternatives, categories and rooms narrow it down", function()
    index()
    eq(#titles("claw hammer"), 1) eq(titles("hammer -claw")[2], "Sledgehammer") eq(#titles("nails | sledge"), 2)
    eq(titles("cat:material")[1], "Nails") eq(#titles("cat:material"), 1)
    local r = titles("in:toolstore") eq(#r, 2)
    eq(#titles("hammer is:seen"), 0)
end)
test("a typo still finds it, but only when nothing else does", function()
    index()
    eq(titles("sledgehamer")[1], "Sledgehammer") eq(titles("nials")[1], "Nails")
    eq(#titles("qwertyuiop"), 0)
end)
test("places, streets and saved places are found too", function()
    index() Places.list = { { name = "Hammer stash", x = 5, y = 5 } }
    eq(titles("hammer st")[1], "Hammer stash") eq(titles("hammer")[1], "Hammer", "exact name first") eq(titles("hardware")[1], "Hardware store") eq(titles("main st")[1], "Main St")
end)
test("a broken pattern or filter is reported, not run", function()
    index()
    for _, bad in ipairs({ "/[/", "/a(/", "/*a/", "/a{99}/", "/(?=a)/", "/\\1/", "hammer /a[/" }) do
        local rows, problem = Search.run(bad, 0, 0, 5)
        eq(#rows, 0, bad) eq(problem, "pattern", bad)
    end
    local rows, problem = Search.run("is:bogus", 0, 0, 5) eq(#rows, 0) eq(problem, "value")
    eq(select(2, Search.run("hammer is:se", 0, 0, 5)), "unfinished")
    eq(titles("/^nail/")[1], "Nails")
end)
test("patterns are regular expressions, case ignored, classes kept apart", function()
    index()
    eq(titles("/CLAW\\shammer/")[1], "Claw Hammer") eq(#titles("/claw\\Shammer/"), 0)
    eq(#titles("/^(nails|hammer)$/"), 2) eq(titles("/sl.dge|xyz/")[1], "Sledgehammer") eq(#titles("/a{3}/"), 0) eq(#titles("/a$^/"), 0)
end)
test("a pattern too slow for some names gives no answer rather than half of one", function()
    local Regex = require "KnoxAtlas/Regex"
    eq(Regex.compile("\\b(\\w*\\w*){10}!"):matches(string.rep("abc def ", 8)), nil)
    index()
    local step = Items.builder(list({ item(string.rep("abc def ", 8), "Base.Long", "Tool"), item("Hammer", "Base.HammerX", "Tool") }))
    while not step() do end
    local rows, problem = Search.run("/\\b(\\w*\\w*){10}!/", 0, 0, 5)
    eq(problem, "slow") eq(#rows, 0)
end)
test("a pattern built to explode is still quick", function()
    local Regex = require "KnoxAtlas/Regex"
    local began = os.clock()
    for _, p in ipairs({ "(a*)*b", "(a|aa)+$b", ".*.*.*.*.*z", "(a?){30}a{30}", "(((((){50}){50}){50}){50})", "[aeiou][a-z ]{24}q", "(.*)(.*)(.*)(.*)[^ab]c", "\\b(a*)*\\bz" }) do
        local r = Regex.compile(p) -- too complex is an answer too
        if r then r:matches(string.rep("a", 60)) end
    end
    assert(os.clock() - began < 2, "took " .. (os.clock() - began))
end)
-- Found by tools/fuzz_regex.py; every answer below is Python's re.search with
-- re.IGNORECASE | re.ASCII on the same pattern and text.
test("fuzz find: a range keeps the case it was written in", function()
    local Regex = require "KnoxAtlas/Regex"
    local function m(p, t) return assert(Regex.compile(p), p):matches(string.lower(t)) end
    -- It was lower-cased at both ends: [@-Z] became @ to z and took in [ \ ] ^ _ and `.
    eq(m("[@-Z]", "_"), false) eq(m("[@-Z]", "["), false) eq(m("[@-Z]", "q"), true, "a capital in the range")
    eq(m("[^@-Z]", "_"), true)
    -- And [Z-h] was refused as backwards (z to h).
    eq(m("[Z-h]", "_"), true) eq(m("[Z-h]", "z"), true) eq(m("[Z-h]", "i"), false)
    -- A capital is a word character: \W in a set does not take it in.
    eq(m("[\\WN]", "D"), false) eq(m("[\\WN]", "n"), true) eq(m("EB\\[?D?[\\WN]", "WNWNEBD"), false)
end)
test("fuzz find: what other engines read differently is refused, not guessed", function()
    local Regex = require "KnoxAtlas/Regex"
    -- a*+ is possessive in Java and Python (no match for a*+a on aaa); a** and a??? are errors there.
    for _, p in ipairs({ "a*+", "a**", "a{2}{3}", "a???" }) do
        local r, why = Regex.compile(p)
        eq(r, nil, p) eq(why, "a repeat cannot be repeated (put it in brackets)", p)
    end
    eq(Regex.compile("(a*)+a"):matches("aaa"), true) eq(Regex.compile("a*?b"):matches("aab"), true, "a shortest repeat is still one")
    -- {,3} is a count in Python, text in JavaScript; a brace is written \{.
    eq(select(2, Regex.compile("x{,3}")), "{ that is not a repeat count (write \\{ for a brace)")
    eq(Regex.compile("\\{"):matches("{"), true)
    -- A range from a class: an error in Python and PCRE2, a hyphen in JavaScript.
    eq(select(2, Regex.compile("[\\s-z]")), "bad range")
    eq(Regex.compile("[a-z\\s-]"):matches("-"), true, "a hyphen last is a hyphen")
end)
test("fuzz find: every character costs, so a long text cannot take longer", function()
    local Regex = require "KnoxAtlas/Regex"
    -- No match is possible before the end, and each character costs at least one of the
    -- BUDGET units: twice as many characters as units is too slow to answer, by either path.
    local long = string.rep("q", 2 * Regex.BUDGET)
    eq(Regex.compile("[a-z]+x"):matches(long), nil)
    eq(Regex.compile("\\bq+x"):matches(long), nil)
    eq(Regex.compile("[a-z]+x"):matches("qqqx"), true)
end)
test("streets and counts follow what has been discovered", function()
    index()
    local function run(text, known) return (Search.run(text, 0, 0, 20, { known = function(x) return known and x < 150 end, knownBuilding = function(b) return known and b.x < 100 end })) end
    eq((Search.run("main st", 0, 0, 20, { known = function(x) return x > 60 and x < 110 end })[1] or {}).title, "Main St", "only a stretch between its ends discovered")
    eq(#run("island", true), 0) eq(run("main st", true)[1].title, "Main St") eq(#run("main st", false), 0)
    eq(run("hardware", true)[1].count, 1, "one of two discovered") eq(run("hardware", false)[1].count, 0)
end)
test("where: likely buildings by chance and distance, seen ones first", function()
    index()
    Memory.observe({ key = "k", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.NailsBox"] = 2 }, count = 2, at = 1 }, true)
    local w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
    eq(w.seen[1].count, 2) eq(w.total, 3)
    eq(w.likely[1].building.x, 50, "near shop") eq(w.likely[2].building.x, 1000, "far shop at 40% beats a near kitchen at 1%")
    local hidden = Search.where(Items.byName["Nails"], 0, 0, function(b) return b.x == 0 end, 10)
    eq(#hidden.likely, 1) eq(hidden.hidden, 2)
end)
test("buildings are named for what they are", function()
    index()
    eq(World.title(World.buildings[1]), "House") eq(World.title(World.buildings[2]), "Hardware store") eq(World.title(World.buildings[3]), "Grocery store")
    eq(World.nearest({ "toolstore" }, 0, 0).x, 50)
    eq(Names.room("jewelrystorage"), "Jewelry storage") eq(Names.room("bedroom"), "Bedroom") eq(Names.room("guestbedroom"), "Guestbedroom") eq(Names.room("Some_mod_room"), "Some mod room")
end)

-- Query model -------------------------------------------------------------------------
local Query = require "KnoxAtlas/Query"
local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if k ~= "regex" and not same(v, b[k]) then return false end end
    for k in pairs(b) do if k ~= "regex" and a[k] == nil then return false end end
    return true
end
test("text and tree turn into each other without loss", function()
    for _, text in ipairs({ "claw hammer", "hammer -claw", "a | b c", "(a | b) c", "NOT (a b)", "-(a | b)", 'cat:tool,weapon age<48 "big axe"', "seen>=2 weight<=1.5 has:age", "age:? kind:item",
        "/^a(b|c)$/ x", "a (b c)", "ALL_OF(axe, saw) WITHIN building", "ALL_OF(cat:tool hammer, nails) WITHIN container", '"cat:tool"', "in:kitchen | in:garage" }) do
        local tree = assert(Query.parse(text), text)
        local printed = Query.print(tree)
        assert(same(Query.parse(printed), tree), text .. " -> " .. printed)
        eq(Query.print(Query.parse(printed)), printed, "printing is stable for " .. text)
    end
    eq(Query.print(Query.parse("a AND b OR c")), "a b | c")
    eq(Query.print(Query.parse("age<2d")), "age<48", "days are hours")
end)
test("a wrong query says what is wrong and is not run", function()
    local cases = { ["has:"] = "unfinished", ["ALL_OF(a, b) WITH"] = "unfinished", ["("] = "unfinished", ["a )"] = "syntax", ["colour:red"] = "field", ["age:old"] = "value", ["cat<3"] = "value", ["is:bogus"] = "value", ["is:se"] = "unfinished",
        ['"open'] = "unfinished", ["/a(/"] = "pattern", ["ALL_OF(a) WITHIN building"] = "syntax", ["ALL_OF(a, b) WITHIN town"] = "value", ["x ALL_OF(a, b) WITHIN building"] = "syntax", ["age<"] = "unfinished" }
    for text, want in pairs(cases) do
        local tree, problem = Query.parse(text)
        eq(tree, nil, text) eq(problem, want, text)
    end
end)
test("unknown is neither yes nor no", function()
    local function record(age) return { text = "axe", field = function(f) if f == "age" then return age end end } end
    eq(Query.eval(Query.parse("age<10"), record(5)), true)
    eq(Query.eval(Query.parse("age<10"), record(20)), false)
    eq(Query.eval(Query.parse("age<10"), record(nil)), nil, "a comparison with nothing")
    eq(Query.eval(Query.parse("-age<10"), record(nil)), nil, "and its opposite")
    eq(Query.eval(Query.parse("age<10 | axe"), record(nil)), true, "either: the other side is enough")
    eq(Query.eval(Query.parse("age<10 hammer"), record(nil)), false, "both: one definite no is enough")
    eq(Query.eval(Query.parse("age:?"), record(nil)), true) eq(Query.eval(Query.parse("has:age"), record(nil)), false)
end)
test("filters picked from a list edit the same tree", function()
    local tree = Query.parse("hammer")
    tree = Query.toggle(tree, "cat", "tool") eq(Query.print(tree), "hammer cat:tool")
    tree = Query.toggle(tree, "cat", "weapon") eq(Query.print(tree), "hammer cat:tool,weapon")
    eq(Query.hasFilter(tree, "cat", "weapon"), true)
    tree = Query.toggle(tree, "cat", "tool") eq(Query.print(tree), "hammer cat:weapon")
    eq(#Query.filters(tree), 1) eq(Query.print(Query.without(tree, Query.filters(tree)[1].index)), "hammer")
end)
test("searching by ID, module, unknown values and with counts per filter", function()
    index()
    eq(titles("base.hammerx")[1], "Hammer", "an item's ID") eq(#titles("mod:base cat:material"), 1)
    local rows, _, total, job = Search.run("cat:tool", 0, 0, 20, { now = 10 })
    eq(total, 3) eq(job.facets.kind.item, 3) eq(job.facets.cat.Tool, 3)
    rows, _, total, job = Search.run("age<5", 0, 0, 20, { now = 10 }) eq(total, 0) eq(job.unknown, 4, "four kinds of item, none seen, so none known")
    Memory.observe({ key = "k", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.Nails"] = 2 }, count = 2, at = 8 }, true)
    rows, _, total = Search.run("age<5", 0, 0, 20, { now = 10 }) eq(rows[1].title, "Nails") eq(rows[1].why[1], "age=2", "seen at hour 8, now hour 10")
    eq(titles("kind:item hammer")[1], "Hammer") eq(#titles("kind:street main"), 1) eq(#titles("-kind:item hammer"), 0)
    eq(titles("claw | /^sledge/")[1], "Claw Hammer")
end)
test("found again after the review of the query model", function()
    index() Places.list = { { name = "Stash", x = 5, y = 5, id = 1 } }
    eq(#titles("kind:item | stash"), 5, "four kinds of item, and the stash: a kind inside OR limits nothing") eq(titles("kind:item | stash")[1], "Stash")
    eq(titles("base.sledge | claw")[1], "Claw Hammer") eq(#titles("base.sledge | claw"), 2, "an ID is found next to a name")
    for _, text in ipairs({ "NOT /^nails$/", 'NOT "claw hammer"', '"nials"', "weight<0.0004", "cat:survival_gear" }) do
        local tree = Query.parse(text)
        assert(same(Query.parse(Query.print(tree)), tree), text .. " -> " .. Query.print(tree))
    end
    eq(#titles("NOT /^nails$/ kind:item"), 3) eq(#titles('"nials"'), 0, "quoted means as written")
    eq(#titles("kind:place count>0"), 8, "eight kinds of room, each counted before it is judged") eq(#titles("kind:place count>1"), 1, "only the hardware store is in two buildings")
    eq(titles("toolstore")[1], "Hardware store", "room IDs as well as names")
    eq(select(2, Query.parse("has:in")), "value") eq(select(2, Query.parse("ALL_OF(ALL_OF(a, b) WITHIN building, c) WITHIN building")), "syntax")
    local rows, _, _, job = Search.run("-age<5", 0, 0, 20, { now = 10 }) eq(#rows, 0, "a street has no age to be young or old")
    rows = Search.run("ALL_OF(in:toolstore, nails) WITHIN building", 0, 0, 10) assert(#rows > 0, "in: is worked out for ALL_OF too")
    eq(#Search.run("ALL_OF(cat:tool, nails) WITHIN building", 0, 0, 10), 2, "a part is every item it matches, not the first")
    eq(#Search.run("ALL_OF(claw | hammer, nails) WITHIN building", 0, 0, 10), 2)
    rows, _, _, job = Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 10) eq(job.facets.kind.fixture, #rows)
    local step = Items.builder(list({ item(string.rep("abc def ", 8), "Base.Long", "Tool"), item("Hammer", "Base.HammerX", "Tool") }))
    while not step() do end
    eq(select(2, Search.run("ALL_OF(/\\b(\\w*\\w*){10}!/, hammer) WITHIN container", 0, 0, 10)), "slow")
end)
test("a container drawing on two lists is one row, with the chances combined", function()
    index()
    build({ procedural = { A = { rolls = 1, items = { "Nails", 50, "HammerX", 50 } }, B = { rolls = 1, items = { "Nails", 50, "HammerX", 50 } } },
        suburbs = { toolstore = { crate = { procedural = true, procList = { { name = "A", weightChance = 10 }, { name = "B", weightChance = 10 } } } } } })
    local rows = Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 10)
    eq(#rows, 1) near(rows[1].chance, 1 - (1 - 0.25 * 0.5) ^ 2, 1e-6, "each list: half of the draws, then a quarter for both")
end)
test("ALL_OF over thousands of remembered containers stays in small steps", function()
    index()
    for i = 1, 3000 do Memory.observe({ key = "k" .. i, x = i % 900, y = math.floor(i / 900), z = 0, type = "crate", building = World.buildings[i % 4 + 1].id, items = { ["Base.Nails"] = 1, ["Base.HammerX"] = 1 }, count = 2, at = 1 }, true) end
    for _, scope in ipairs({ "building", "container" }) do
        local job = Search.job("ALL_OF(nails, hammer) WITHIN " .. scope, 0, 0, 10, {})
        local worst = 0
        repeat
            local began = os.clock()
            local done = job.step()
            worst = math.max(worst, os.clock() - began)
        until done
        assert(worst < 0.01, scope .. " step took " .. worst)
        assert(#job.results > 0)
    end
end)
test("ALL_OF finds buildings where each could be, and remembered containers holding each", function()
    index()
    local rows, problem = Search.run("ALL_OF(nails, hammer) WITHIN building", 0, 0, 10)
    eq(problem, nil) eq(#rows, 2, "the two tool stores, not the kitchen with nails only") eq(rows[1].building.x, 50)
    near(rows[1].chance, 0.4 * 0.2, 1e-6, "both rolled in its one shelf list: 40% nails times 20% hammer")
    Memory.observe({ key = "k", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.Nails"] = 2, ["Base.HammerX"] = 1 }, count = 3, at = 8 }, true)
    rows = Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 10)
    eq(rows[1].kind, "container") eq(rows[1].record.key, "k") eq(rows[2].kind, "fixture") eq(#rows, 2, "one row per kind of container")
    eq(select(2, Search.run("ALL_OF(nails, zzzz) WITHIN building", 0, 0, 10)), "nothing")
end)

-- Picking and keeping ------------------------------------------------------------------
local Picked = require "KnoxAtlas/Picked"
test("picks survive other searches, and say how many a search hides", function()
    index() Picked.clear()
    local hammers = Search.run("hammer", 0, 0, 20)
    Picked.toggle(Picked.entry(hammers[1])) Picked.toggle(Picked.entry(hammers[2]))
    eq(Picked.count(), 2)
    local nails = Search.run("nails", 0, 0, 20)
    eq(Picked.hiddenBy(nails), 2, "both are hidden by a search for nails") eq(Picked.hiddenBy(hammers), 0)
    Picked.toggle(Picked.entry(hammers[1])) eq(Picked.count(), 1, "ticking again lets it go")
    eq(Picked.addAll({ Picked.entry(nails[1]), Picked.entry(hammers[2]) }, { query = "x", total = 2 }), 1, "no doubles")
    eq(Picked.snapshot, nil, "added to picks made by hand, they are not one search's results")
    Picked.clear() eq(Picked.count(), 0) eq(Picked.bringBack(), 2, "a clear can be taken back") Picked.clear() Picked.cleared = nil
    Picked.addAll({ Picked.entry(nails[1]) }, { query = "nails", total = 1 }) eq(Picked.snapshot.query, "nails")
    Picked.toggle(Picked.entry(hammers[1])) eq(Picked.snapshot, nil, "and stop being them once changed by hand")
    Picked.clear() eq(Picked.snapshot, nil)
end)
test("collections and saved searches are kept, found and replaced by name", function()
    index() files = {} Store.open(1) Places.load() Picked.clear()
    local rows = Search.run("hammer", 0, 0, 20)
    for i = 1, 3 do Picked.toggle(Picked.entry(rows[i])) end
    Places.saveCollection("Tools", Picked.copy(), "hammer") Places.saveSearch("Hammers", "hammer cat:tool", { "A", "B" })
    Places.saveSearch("Hammers", "hammer", { "A" })
    Places.load()
    eq(#Places.collections, 1) eq(#Places.collections[1].members, 3) eq(Places.collections[1].members[1].kind, "item")
    eq(#Places.searches, 1) eq(Places.searches[1].query, "hammer", "the newer one replaced it")
    eq(Search.run("tools", 0, 0, 20)[1].kind, "collection") eq(Search.run("kind:search hammers", 0, 0, 20)[1].search.query, "hammer")
    Places.removeCollection("Tools") Places.removeSearch("Hammers") Places.load() eq(#Places.collections, 0) eq(#Places.searches, 0)
end)

test("a save that fails changes nothing and says so", function()
    index() files = {} Store.open(1) Places.load()
    local realWriter, realPrint = getFileWriter, print
    getFileWriter, print = function() return nil end, function() end
    eq(Places.saveSearch("x", "hammer", {}), nil) eq(#Places.searches, 0, "not kept in memory either")
    getFileWriter, print = realWriter, realPrint
    eq(Places.saveSearch("x", "hammer", {}).name, "x")
end)
test("a route made from many is planned, not started, and one undo brings back the old one", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "Old", x = 100, y = 100 }) Route.start()
    local targets = {}
    for i = 1, 30 do targets[i] = { name = "S" .. i, x = 10 * i, y = 100 } end
    eq(Route.addMany(targets, true), 30) eq(#Route.plan.stops, 30) eq(Route.plan.active, false, "planned only")
    Route.undoLast() eq(names(), "Old") eq(Route.plan.active, true)
    local many = {}
    for i = 1, 150 do many[i] = { name = "M" .. i, x = i, y = 100 } end
    eq(Route.addMany(many, false), 99, "a route holds at most 100 stops")
end)
test("a picked saved place is not mistaken for another made since with the same id", function()
    index() files = {} Store.open(1) Places.load() Picked.clear()
    Places.add("A", 1, 1) local b = Places.add("B", 2, 2)
    local e = Picked.entry({ kind = "saved", title = "B", place = b, x = 2, y = 2 })
    Places.remove(b) Places.load() local c = Places.add("C far away", 900, 900)
    assert(c.id ~= e.id, "ids are not given twice")
end)
test("a picked item is kept by its ID, not its name, which changes with the language", function()
    index() eq(Picked.entry(Search.run("sledgehammer", 0, 0, 5)[1]).key, "item:Base.Sledge")
end)


-- Filters by clicking ---------------------------------------------------------------------------
test("clicked edits say what typing would: leave out, either, add, all in one place, and back", function()
    local tree = Query.parse("hammer cat:tool")
    eq(Query.print(Query.negate(tree, 2)), "hammer -cat:tool")
    eq(Query.print(Query.negate(Query.negate(tree, 2), 2)), "hammer cat:tool", "and back")
    eq(Query.print(Query.orPrevious(tree, 2)), "hammer | cat:tool")
    eq(Query.print(Query.splitOr(Query.orPrevious(tree, 2), 1)), "hammer cat:tool")
    eq(Query.print(Query.add(tree, "age<48")), "hammer cat:tool age<48")
    eq(Query.add(tree, "cat:"), nil, "what does not read as a filter is not added")
    eq(Query.print(Query.allOf(tree, "building")), "ALL_OF(hammer, cat:tool) WITHIN building")
    eq(Query.print(Query.unAllOf(Query.allOf(tree, "building"))), "hammer cat:tool")
    eq(Query.allOf(Query.parse("hammer"), "building"), nil, "one condition is not all of several")
    eq(Query.print(Query.without(Query.parse("axe"), 1)), "", "the last one removed leaves an empty search")
    eq(#Query.parts(tree), 2) eq(Query.parts(tree)[1].text, "hammer")
end)
test("every choice in the + Filter menu adds a filter the search reads", function()
    -- The menu module loads Theme, which asks the game for fonts.
    UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
    getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
    getText = getText or function(k) return k end
    -- Loading the menu loads Game, which sets the game's own Route.env and Trip.env; the
    -- tests' ones are put back.
    local routeEnv, tripEnv = Route.env, Trip.env
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    Route.env, Trip.env = routeEnv, tripEnv
    local tree = Query.parse("axe")
    local job = { facets = { cat = { tool = 3, weapon = 1 }, mod = { base = 4 } }, labels = { tool = "Tools" } }
    local applied, current = {}, nil
    -- Every prompt answered with a sample: two numbers for a range, else "5".
    local Ask = require "KnoxAtlas/ui/Ask"
    local realText = Ask.text
    Ask.text = function(_, _, _, fn) fn(string.find(current, "Between") and "1 to 5" or "5") end
    local Game = require "KnoxAtlas/Game"
    local realTell, told = Game.tell, 0
    Game.tell = function() told = told + 1 end
    local rows = FilterMenu.add(tree, job, function(t2) applied[#applied + 1] = Query.print(t2) end)
    local function run(rs)
        for _, r in ipairs(rs) do
            local ok = (not r.when) or r.when()
            if ok and r.children then run(r.children())
            elseif ok and r.run and not string.find(r.id, "allof") then
                current = r.id
                r.run()
            end
        end
    end
    run(rows)
    Ask.text, Game.tell = realText, realTell
    eq(told, 0, "no choice was refused")
    eq(#applied > 60, true, "every choice ran, typed ones too")
    local seenText = {}
    for _, text in ipairs(applied) do seenText[text] = true end
    eq(seenText["axe (age>=1 age<=5)"], true, "a range is one group") eq(seenText["axe /5/"], true) eq(seenText["axe in:5"], true)
    for _, text in ipairs(applied) do
        local parsed, why = Query.parse(text)
        eq(parsed ~= nil, true, text .. " " .. tostring(why))
    end
    local found = {}
    for _, text in ipairs(applied) do found[text] = true end
    eq(found["axe cat:tool"], true) eq(found["axe age<24"], true) eq(found["axe weight>10"], true) eq(found["axe seen>=2"], true)
    eq(found["axe kind:listed"], true) eq(found["axe cat:?"], true) eq(found["axe has:weight"], true) eq(found["axe is:seen"], true)
end)

test("menu values are one condition each, whatever they hold; a second kind widens", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    local function one(text) local tree = Query.parse(text) return tree and tree.op == "has" end
    eq(one(FilterMenu.term("folder", "Base (north)")), true, "brackets stay inside the value")
    eq(one(FilterMenu.term("folder", "my_stuff")), true)
    eq(Query.parse(FilterMenu.term("folder", "my_stuff")).values[1], "my_stuff", "an underscore of its own is kept")
    eq(one(FilterMenu.term("source", "Alpha,Atlas")), true, "a comma does not make a list")
    local record = { field = function(f) if f == "folder" then return "base (north)" end return false end }
    eq((Query.eval(Query.parse(FilterMenu.term("folder", "Base (north)")), record)), true, "and it matches the folder")
    eq(Query.print(Query.toggle(Query.parse("axe kind:item"), "kind", "place")), "axe kind:item,place")
    local t2 = Query.parse("axe NOT \"baseball bat\"")
    eq(t2 ~= nil, true) eq(Query.print(t2), 'axe NOT "baseball bat"', "a phrase is left out whole")
end)

-- Remaining features, batch 2 ---------------------------------------------------------------

T.finish()
