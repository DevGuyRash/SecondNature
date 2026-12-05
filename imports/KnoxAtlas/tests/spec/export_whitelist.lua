-- What an export holds and what an import keeps: a route or collection is rebuilt from the fields the mod uses, so a field from
-- someone else's file is neither kept nor written again, and every field a saved route has survives a round trip. The route is built
-- through the Route API (every rule, every kind of road choice, an area, the way back) and compared with hand-written rows; the unknown fields are planted by hand.
--   lua5.1 tests/run.lua [path to the game's media folder] export_whitelist
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
local Roads = require "KnoxAtlas/Roads"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Places = require "KnoxAtlas/Places"
local Store = require "KnoxAtlas/Store"
T.quietLog()

local files, worldName = {}, "Test"
T.installGame({ files = function() return files end, worldName = function() return worldName end })
T.index()
local px, py = 100, 10
Route.env = { position = function() return px, py end, driving = function() return true end }
Trip.env = { now = function() return 0 end, arrive = function() return 15 end }

-- The names of a table's fields, sorted and joined: what a record holds, without its values.
local function names(t)
    local out = {}
    for k in pairs(t) do out[#out + 1] = tostring(k) end
    table.sort(out)
    return table.concat(out, ",")
end
-- Two values that say the same, by field, deeply.
local function same(a, b, path)
    path = path or "value"
    if type(a) ~= "table" or type(b) ~= "table" then eq(a, b, path) return end
    eq(names(a), names(b), path .. " fields")
    for k, v in pairs(a) do same(v, b[k], path .. "." .. tostring(k)) end
end

-- A plan made the way the player makes one: stops with every rule, the way back, every kind of road choice (a road to use with a heading,
-- with a part, one to avoid, to avoid if possible, to prefer), an area of each kind, an objective and the highways. One stop is
-- reached and one road driven, which a saved route does not keep.
local function made()
    Route.clear() Route.resetUndo()
    local depot = Route.goTo({ name = "Depot", x = 100, y = 40, z = 1, box = { 98, 38, 104, 44 }, building = "98:38:b0" })
    local farm = Route.addStop({ name = "Farm", x = 300, y = 40 }, "last")
    local shop = Route.addStop({ name = "Shop", x = 10, y = 100 }, "last")
    assert(Route.setRule(depot, "locked", true) and Route.setRule(depot, "dwell", 15) and Route.setRule(depot, "z", 1))
    assert(Route.setRule(farm, "approach", { x = 300, y = 10 }) and Route.setRule(farm, "optional", true) and Route.setRule(farm, "after", depot.id))
    assert(Route.setReturn(true), "the way back")
    local main = Roads.at(200, 100, 10)
    assert(Route.chooseRoad(main, "use", "E", { x1 = 190, y1 = 100, x2 = 196, y2 = 100 }, farm))
    assert(Route.chooseRoad(Roads.at(100, 20, 10), "use", nil, nil, depot))
    assert(Route.chooseRoad(Roads.at(300, 20, 10), "avoid"))
    assert(Route.chooseRoad(Roads.at(200, 0, 10), "soft"))
    assert(Route.chooseRoad(Roads.at(950, 900, 10), "prefer"))
    assert(Route.addArea(500, 500, 60, true) and Route.addArea(600, 600, 30, false))
    Route.setObjective("quiet") Route.setHighways(true)
    Route.setDone(shop, true)
    for _, v in ipairs(Route.plan.vias) do v.passed = true v.lost = nil end
    return Route.plan
end

-- From made(): stop ids 1..4; the return is at the fixture's position (100,10).
-- Road keys are the midpoints between junctions: Main 100..300; A/B 0..100 (the end at 96 joins Main at 100); Back 100..300.
-- The railroad is excluded from the road graph.
local function expectedRoute()
    return { name = "Run", objective = "quiet", avoidHighways = true, nextId = 5, floorsKnown = true,
        stops = {
            { id = 1, name = "Depot", x = 100, y = 40, z = 1, box = { 98, 38, 104, 44 }, building = "98:38:b0", locked = true, dwell = 15 },
            { id = 2, name = "Farm", x = 300, y = 40, approach = { x = 300, y = 10 }, optional = true, after = 1 },
            { id = 3, name = "Shop", x = 10, y = 100 },
            { id = 4, name = "Back", x = 100, y = 10, back = true, locked = true },
        },
        vias = {
            { key = { street = "Main St", x = 200, y = 100 }, stop = 2, heading = "E", part = { x1 = 190, y1 = 100, x2 = 196, y2 = 100 } },
            { key = { street = "A St", x = 100, y = 50 }, stop = 1 },
        },
        avoid = { { street = "B St", x = 300, y = 50 }, { street = "Back St", x = 200, y = 0, soft = true } },
        prefer = { { street = "Island Rd", x = 950, y = 900 } },
        areas = { { x = 500, y = 500, r = 60, hard = true }, { x = 600, y = 600, r = 30 } },
    }
end

local function route(rows) for _, r in ipairs(rows) do if r.t == "route" then return r end end end
local function collectionOf(rows) for _, r in ipairs(rows) do if r.t == "collection" then return r end end end
local function collection()
    return { name = "Tools", query = "kind:item cat:tool", total = 12, t = "collection",
        members = { { key = "item:Base.Hammer", kind = "item", id = "Base.Hammer", title = "Hammer", x = 10, y = 20 },
            { key = "saved:3", kind = "saved", id = 3, title = "Stash", x = 11, y = 21 } } }
end

-- The file as written and read back, in another world.
local function throughAFile(rows)
    files = {}
    worldName = "Written"
    Store.open(1) Places.load()
    assert(Store.writeFile("export.txt", rows), "written")
    local written = files["KnoxAtlas/export.txt"]
    files = {}
    worldName = "Read"
    Store.open(1) Places.load()
    files["KnoxAtlas/import.txt"] = written
    return Places.importPlan((Store.readFile("import.txt"))), written
end

test("a route made through the Route API goes through a file and back as the mod saves it", function()
    T.town2()
    px, py = 100, 10
    local plan = made()
    plan.trip = "fixture-trip"
    files = {} worldName = "One" Store.open(1) Places.load()
    Places.saveRoute("Run", plan)
    eq(Places.tagRoute("Run", { "food", "north" }), true)
    -- What the plan has that a saved route has not is left out by the mod's own template; check it is there to be left out.
    assert(plan.stops[#plan.stops - 1].done, "a reached stop") assert(plan.vias[1].passed, "a road driven")
    local saved = Places.routes[1]
    local want = expectedRoute()
    -- The saving id is opaque; check its preservation separately from the literal row.
    assert(type(saved.rid) == "string" and saved.rid ~= "", "a saving id")
    want.trip, want.tags = "fixture-trip", { "food", "north" }
    local rows = Places.exportRows(true)
    local exported = route(rows)
    eq(exported.rid, saved.rid, "the saving id is preserved")
    exported.rid, exported.t = nil, nil
    same(exported, want, "the route as exported")
    exported.rid, exported.t = saved.rid, "route"
    local imported, written = throughAFile(rows)
    eq(imported.bad, 0) eq(#imported.routes, 1)
    Places.importApply(imported)
    local back = Places.routes[1]
    -- The saving's ids are the importing world's own: new saving, no trip on it.
    assert(back.rid and back.rid ~= saved.rid, "a new saving id") eq(back.trip, nil) eq(back.from, nil)
    back.rid, want.rid, want.trip, want.from = nil, nil, nil, nil
    same(back, want, "the route imported")
    assert(string.find(written, "Main St", 1, true) and string.find(written, "98:38:b0", 1, true), "the file holds the fields")
    worldName = "Test"
end)

test("a plain export of the same route keeps every field but its tags and the ids of its saving and trip", function()
    T.town2()
    px, py = 100, 10
    local plan = made()
    plan.trip = "fixture-trip"
    files = {} worldName = "One" Store.open(1) Places.load()
    Places.saveRoute("Run", plan)
    Places.tagRoute("Run", { "food" })
    local plain = route(Places.exportRows(false))
    local want = expectedRoute()
    plain.t = nil
    same(plain, want, "the plain route")
    worldName = "Test"
end)

test("a collection goes through a file and back as made, with its search in a full export only", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    Places.saveCollection("Tools", collection().members, "kind:item cat:tool", 12)
    local rows = Places.exportRows(true)
    same(collectionOf(rows), collection(), "the exported collection")
    local plan = throughAFile(rows)
    local c = collection()
    c.t = nil
    same(plan.collections[1], c, "the imported collection")
    -- A saved place that is not among the places exported (this one is not) is not given away by a collection either.
    files = {} worldName = "One" Store.open(1) Places.load()
    Places.saveCollection("Tools", collection().members, "kind:item cat:tool", 12)
    local plain = collectionOf(Places.exportRows(false))
    -- The count is of what a plain export carries (the Opus review: the search's total of 12 told how many were held back):
    -- one member goes, so the total is 1.
    c.query, c.members, c.t, c.total = nil, { c.members[1] }, "collection", 1
    same(plain, c, "the plain collection")
    worldName = "Test"
end)

test("a road is found again after a round trip, whatever the length of its street's name", function()
    -- A modded street with a name of 250 bytes: Roads.keyOf keeps it whole and Roads.fromKey needs it exactly.
    local long = string.rep("Long Street ", 21)
    eq(#long > 200, true)
    Roads.build({ T.street(long, 8, 0, 100, 400, 100), T.street("A St", 6, 100, 0, 100, 96) })
    px, py = 100, 10
    Route.clear() Route.resetUndo()
    local goal = Route.goTo({ name = "Goal", x = 300, y = 100 })
    local edge = Roads.at(200, 100, 10)
    assert(edge and edge.street.name == long, "the long street")
    assert(Route.chooseRoad(edge, "use", nil, nil, goal))
    files = {} worldName = "One" Store.open(1) Places.load()
    Places.saveRoute("Long", Route.plan)
    local plan = throughAFile(Places.exportRows(true))
    local key = plan.routes[1].vias[1].key
    eq(key.street, long) eq(#key.street, #long)
    assert(Roads.fromKey(key), "the road resolves")
    worldName = "Test"
end)

test("a field the mod does not use, in a route or collection read from another file, is neither kept nor exported", function()
    T.town2()
    px, py = 100, 10
    local foreign = Places.template(made())
    foreign.name, foreign.t, foreign.rid = "Theirs", "route", "THEIR-RID"
    foreign.secret = "SECRET-ROUTE"
    foreign.account = "SECRET-ACCOUNT"
    foreign.active = true
    foreign.draftWhy = "SECRET-DRAFT"
    foreign.stops[1].extra = "SECRET-STOP"
    foreign.stops[1].done = true
    foreign.stops[2].approach.note = "SECRET-APPROACH"
    foreign.stops[3].owner = "SECRET-OWNER"
    foreign.vias[1].extra = "SECRET-VIA"
    foreign.vias[1].lost = true
    foreign.vias[1].passed = true
    foreign.vias[1].key.extra = "SECRET-KEY"
    foreign.vias[1].part.extra = "SECRET-PART"
    foreign.avoid[1].extra = "SECRET-AVOID"
    foreign.prefer[1].extra = "SECRET-PREFER"
    foreign.areas[1].extra = "SECRET-AREA"
    local theirs = collection()
    theirs.name = "Theirs"
    theirs.secret = "SECRET-COLLECTION"
    theirs.members[1].extra = "SECRET-MEMBER"
    local plan, written = throughAFile({ { t = "knoxatlas", format = 1 }, foreign, theirs })
    assert(string.find(written, "SECRET-ROUTE", 1, true), "the foreign file does carry the fields")
    eq(plan.bad, 0) eq(#plan.routes, 1) eq(#plan.collections, 1)
    -- Only what a saved route has: no active, no draft, nothing reached or driven, no road's `lost`.
    local kept = plan.routes[1]
    eq(names(kept), "areas,avoid,avoidHighways,floorsKnown,name,nextId,objective,prefer,rid,stops,trip,vias")
    for _, s in ipairs(kept.stops) do
        assert(not string.find(names(s), "done", 1, true) and not string.find(names(s), "skipped", 1, true) and not string.find(names(s), "withoutRoad", 1, true), names(s))
        assert(not string.find(names(s), "extra", 1, true) and not string.find(names(s), "owner", 1, true), names(s))
    end
    for _, v in ipairs(kept.vias) do eq(names(v):find("passed", 1, true), nil) eq(names(v):find("lost", 1, true), nil) eq(names(v):find("extra", 1, true), nil) end
    eq(names(kept.stops[2].approach), "x,y")
    eq(names(kept.vias[1].key), "street,x,y") eq(names(kept.vias[1].part), "x1,x2,y1,y2")
    eq(names(kept.avoid[1]):find("extra", 1, true), nil) eq(names(kept.prefer[1]):find("extra", 1, true), nil) eq(names(kept.areas[1]):find("extra", 1, true), nil)
    eq(names(plan.collections[1]), "members,name,query,total")
    eq(names(plan.collections[1].members[1]), "id,key,kind,title,x,y")
    -- Applied, the route is a saving of its own, and exported again nothing of the file is in it.
    Places.importApply(plan)
    assert(Places.routes[1].rid ~= "THEIR-RID", "the other person's saving id is not kept")
    local out = Json.encode(Places.exportRows(true))
    assert(not string.find(out, "SECRET", 1, true), "an unknown field was exported again: " .. out)
    assert(not string.find(out, "THEIR-RID", 1, true), "the other person's id was exported again")
    local saved = Json.encode(Places.routes) .. Json.encode(Places.collections)
    assert(not string.find(saved, "SECRET", 1, true), "an unknown field was kept: " .. saved)
    worldName = "Test"
end)

test("a field a newer version wrote to the player's own routes is kept for them and is not exported", function()
    T.town2()
    px, py = 100, 10
    files = {} worldName = "One" Store.open(1) Places.load()
    Places.saveRoute("Run", made())
    Places.saveCollection("Tools", collection().members, nil, 2)
    -- As if read from a file a newer version wrote.
    Places.routes[1].future = "FUTURE-ROUTE"
    Places.routes[1].stops[1].future = "FUTURE-STOP"
    Places.collections[1].future = "FUTURE-COLLECTION"
    Places.collections[1].members[1].future = "FUTURE-MEMBER"
    assert(string.find(Json.encode(Places.routes), "FUTURE-STOP", 1, true), "kept in memory, as the player's data")
    for _, full in ipairs({ true, false }) do
        local out = Json.encode(Places.exportRows(full))
        assert(not string.find(out, "FUTURE", 1, true), "exported (full = " .. tostring(full) .. "): " .. out)
    end
    worldName = "Test"
end)

test("a value of the wrong type in a field the mod uses is left out, not turned into something else", function()
    T.town2()
    px, py = 100, 10
    local row = Places.template(made())
    row.name, row.t = "Odd", "route"
    row.stops[1].building = 7
    row.stops[1].box = { 1, 2, "x", 4 }
    row.vias[1].key.street = { "table" }
    local plan = throughAFile({ { t = "knoxatlas", format = 1 }, row })
    local kept = plan.routes[1]
    eq(kept.stops[1].building, nil) eq(kept.stops[1].box, nil) eq(kept.vias[1].key.street, nil)
    eq(kept.stops[1].name, "Depot") eq(kept.stops[1].dwell, 15)
    worldName = "Test"
end)

test("a picked result's key is kept whole through an import, as the same search result gives it", function()
    local key = "container:" .. string.rep("Warehouse/", 40) .. "x"
    eq(#key > 200, true)
    local c = collection()
    c.members[1].key, c.members[1].id = key, key
    local plan = throughAFile({ { t = "knoxatlas", format = 1 }, c })
    eq(plan.bad, 0)
    eq(plan.collections[1].members[1].key, key) eq(plan.collections[1].members[1].id, key)
    worldName = "Test"
end)

test("a route written by hand with foreign fields at every level is exported as exactly the fields this version knows", function()
    -- Expected by hand from the list of a saved route's fields (Places.cleanRoute): nothing else, at any depth.
    local theirs = { t = "route", name = "Hand", objective = "fast", avoidHighways = false, nextId = 3, floorsKnown = true, token = "SECRET-TOKEN",
        stops = { { id = 1, name = "A", x = 10, y = 20, owner = "SECRET-OWNER", approach = { x = 11, y = 21, who = "SECRET-WHO" } },
                  { id = 2, name = "B", x = 30, y = 40, z = 1, dwell = 5, box = { 1, 2, 3, 4, 5 }, mood = "SECRET-MOOD" } },
        vias = {}, avoid = { { x = 50, y = 60, soft = true, why = "SECRET-WHY" } }, prefer = {}, areas = { { x = 70, y = 80, r = 30, who = "SECRET-AREA" } },
        telemetry = { "SECRET-TELEMETRY" } }
    local plan = throughAFile({ { t = "knoxatlas", format = 1 }, theirs })
    eq(plan.bad, 0) eq(#plan.routes, 1)
    Places.importApply(plan)
    for _, full in ipairs({ true, false }) do
        local out = route(Places.exportRows(full))
        out.t, out.rid = nil, nil
        same(out, { name = "Hand", objective = "fast", avoidHighways = false, nextId = 3, floorsKnown = true,
            stops = { { id = 1, name = "A", x = 10, y = 20, approach = { x = 11, y = 21 } },
                      { id = 2, name = "B", x = 30, y = 40, z = 1, dwell = 5, box = { 1, 2, 3, 4 } } },
            vias = {}, avoid = { { x = 50, y = 60, soft = true } }, prefer = {}, areas = { { x = 70, y = 80, r = 30 } } }, "exported (full = " .. tostring(full) .. ")")
        assert(not string.find(Json.encode(Places.exportRows(full)), "SECRET", 1, true), "a foreign field was exported")
    end
    worldName = "Test"
end)

test("a plain export keeps only kinds of member it knows to be names and positions; the question counts what only a full export carries", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    Places.saveCollection("Mixed", {
        { key = "item:Base.Nails", kind = "item", id = "Base.Nails", title = "Nails", x = 1, y = 1 },
        { key = "container:k1", kind = "container", id = "k1", title = "Crate", x = 2, y = 2 },
        { key = "future:z", kind = "future", id = "z", title = "From a later version", x = 3, y = 3 } }, nil, 3)
    local plain = collectionOf(Places.exportRows(false))
    eq(#plain.members, 1) eq(plain.members[1].kind, "item") eq(plain.total, 1)
    eq(#collectionOf(Places.exportRows(true)).members, 3, "a full export keeps them all")
    local _, left = Places.exportRowsCounted(false)
    eq(left.unknownKinds, 1, "the kind a plain export does not know, counted for the log")
    eq(left.rememberedMembers, 1, "the crate, counted for the log")
    eq(select(2, Places.exportRowsCounted(true)), nil, "a full export leaves nothing out")
    worldName = "Test"
end)

test("remembered members are counted by kind and id, not by the key a file gave them; each without an id counts", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    -- By hand: crate k1 and car k1 share the key "same" but are two things; crate k1 again under another key is the same crate;
    -- two crates with no id cannot be told apart from anything, so they are two more. 1 + 1 + 0 + 2 = 4.
    Places.saveCollection("Imported", {
        { key = "same", kind = "container", id = "k1", title = "Crate", x = 1, y = 1 },
        { key = "same", kind = "vehicle", id = "k1", title = "Car", x = 2, y = 2 },
        { key = "nameless-a", kind = "container", title = "Box", x = 3, y = 3 },
        { key = "nameless-a", kind = "container", title = "Box", x = 3, y = 3 } }, nil, 4)
    Places.saveCollection("Again", { { key = "other", kind = "container", id = "k1", title = "Crate", x = 1, y = 1 } }, nil, 1)
    local _, left = Places.exportRowsCounted(false)
    eq(left.rememberedMembers, 4)
    local carried = 0
    for _, r in ipairs(Places.exportRows(true)) do if r.t == "collection" then carried = carried + #r.members end end
    eq(carried, 5, "the full export carries every member of both")
    worldName = "Test"
end)

-- Every write to a file whose path holds `part` is lost while `fn` runs (the file keeps what it had), as a full disk would.
local function losing(part, fn)
    local real = getFileWriter
    getFileWriter = function(path, ...)
        if path:find(part, 1, true) then return { write = function() end, close = function() end } end
        return real(path, ...)
    end
    local ok, why = pcall(fn)
    getFileWriter = real
    assert(ok, why)
end

test("an imported saved-place member whose place the file did not bring names no place here, and is held back", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local garage = Places.add("Garage", 50, 60, 0)
    -- A collection-only file from another world: its members' ids are that world's, one of them the shown Garage's id and
    -- name one tile east. Nothing in the file says which place here they are, so none is any.
    local plan = Places.importPlan({ { t = "knoxatlas", format = 1 }, { t = "collection", name = "Theirs", total = 2, members = {
        { key = "foreign-snapshot-key", kind = "saved", id = garage.id, title = "Garage", x = 51, y = 60 },
        { key = "foreign-2", kind = "saved", id = 999, title = "Nowhere", x = 1, y = 1 } } } })
    assert(Places.importApply(plan))
    local theirs = Places.collections[1].members
    eq(theirs[1].id, nil) eq(theirs[2].id, nil)
    local rows, left = Places.exportRowsCounted(false)
    eq(#collectionOf(rows).members, 0) eq(left.savedMembers, 2)
    local text = Json.encode(rows)
    for _, foreign in ipairs({ "foreign-snapshot-key", "foreign-2", "Nowhere", "51" }) do eq(text:find(foreign, 1, true), nil, foreign) end
    eq(#collectionOf(Places.exportRows(true)).members, 2, "a full export carries them as imported")
    worldName = "Test"
end)

test("a member whose place the same file brings is that place, and goes in a plain export as this world has it", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    Places.add("Mine", 5, 5, 0)
    local plan = Places.importPlan({ { t = "knoxatlas", format = 1 }, { t = "place", id = 7, name = "Depot", x = 300, y = 400 },
        { t = "collection", name = "Theirs", total = 1, members = { { key = "saved:7", kind = "saved", id = 7, title = "Depot", x = 300, y = 400 } } } })
    assert(Places.importApply(plan))
    local depot = Places.list[2]
    eq(depot.name, "Depot") eq(depot.id, 2, "the next id here")
    same(collectionOf(Places.exportRows(false)).members, { { key = "saved:2", kind = "saved", id = 2, title = "Depot", x = 300, y = 400 } })
    worldName = "Test"
end)

test("a rename whose collections write was lost before a crash keeps the member in a plain export, as the place is now", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local shed = Places.add("Shed", 10, 10, 0)
    Places.saveCollection("Mine", { { key = "saved:" .. shed.id, kind = "saved", id = shed.id, title = "Shed", x = 10, y = 10 } }, nil, 1)
    losing("/collections.", function() eq(Places.change(shed, "name", "Barn"), false) end)
    -- The game ends here: the places file says Barn, the collections file Shed.
    local saved = files["KnoxAtlas/" .. Store.world .. "/collections.txt"]
    assert(saved and saved:find('"title":"Shed"', 1, true), "the collections file holds the old name")
    Places.load()
    -- Loaded, the member is the place of its id as it is now, and the next save writes it so.
    eq(Places.list[1].name, "Barn") eq(Places.collections[1].members[1].title, "Barn")
    local rows, left = Places.exportRowsCounted(false)
    same(collectionOf(rows).members, { { key = "saved:" .. shed.id, kind = "saved", id = shed.id, title = "Barn", x = 10, y = 10 } })
    eq(left.savedMembers, 0)
    eq(Places.save(), true)
    assert(files["KnoxAtlas/" .. Store.world .. "/collections.txt"]:find('"title":"Barn"', 1, true), "written")
    worldName = "Test"
end)

test("a place picked, then renamed and moved, is saved in a collection as it is now", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local Picked = require "KnoxAtlas/Picked"
    Picked.clear()
    local home = Places.add("Home", 10, 10, 0)
    Picked.toggle(assert(Picked.entry({ kind = "saved", title = "Home", place = home, x = 10, y = 10 })))
    assert(Places.change(home, "name", "Base"))
    assert(Places.change(home, "y", 30))
    Places.saveCollection("Mine", Picked.copy(), nil, 1)
    local m = Places.collections[1].members[1]
    eq(m.title, "Base") eq(m.x, 10) eq(m.y, 30) eq(m.key, "saved:" .. home.id)
    Picked.clear()
    assert(Places.change(home, "name", "Camp"))
    eq(Picked.bringBack(), 1)
    eq(Picked.list[1].title, "Camp", "a cleared pick brought back is the place as it is now")
    Picked.clear()
    worldName = "Test"
end)

-- Places.lua as the commit `rev` has it, a module of its own over the same Store and files, or nil when git cannot give it.
local function placesAt(rev)
    local pipe = io.popen("git show " .. rev .. ":Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Places.lua 2>/dev/null")
    local text = pipe and pipe:read("*a") or ""
    if pipe then pipe:close() end
    if text == "" then return nil end
    local Route = require "KnoxAtlas/Route"
    local onLeave = Route.onLeave
    local module = assert(loadstring(text, "@Places.lua@" .. rev))()
    -- It hooks the live route on load: the hook stays this version's.
    Route.onLeave = onLeave
    return module
end

test("a collection imported by 2.6.1 (47b92c8, the base of this branch) with another world's id is kept as it was, held back and said", function()
    local old = placesAt("47b92c8")
    if not old then T.skip("git cannot show 47b92c8 (a shallow clone?)") end
    files = {} worldName = "One" Store.open(1) Places.load()
    local garage = Places.add("Local Garage", 50, 60, 0)
    eq(garage.id, 1)
    -- 2.6.1 itself: the Garage picked into a collection, then renamed (2.6.1 never made members follow).
    old.load()
    local g = old.list[1]
    assert(old.saveCollection("Mine", { { key = "saved:1", kind = "saved", id = 1, title = "Local Garage", x = 50, y = 60 } }, nil, 1))
    assert(old.change(g, "name", "Workshop"))
    -- 2.6.1's own importer, over this world's files: a collection-only file whose member is another world's place 1.
    -- And two more like it: another world's place 1 with the local name elsewhere, and one with another name at the same position.
    local plan = old.importPlan({ { t = "knoxatlas", format = 1 }, { t = "collection", name = "Theirs", total = 3, members = {
        { key = "saved:1", kind = "saved", id = 1, title = "Foreign Stash", x = 900, y = 800 },
        { key = "saved:1", kind = "saved", id = 1, title = "Workshop", x = 900, y = 800 },
        { key = "saved:1", kind = "saved", id = 1, title = "Their shed", x = 50, y = 60 } } } })
    assert(old.importApply(plan))
    local Log = require "KnoxAtlas/Log"
    local sink, said, detailed = Log.sink, {}, Log.detailed
    Log.sink, Log.detailed = function(text) said[#said + 1] = text end, false
    Places.load()
    Log.sink = sink
    local function member() for _, c in ipairs(Places.collections) do if c.name == "Theirs" then return c.members[1] end end end
    local function mine() for _, c in ipairs(Places.collections) do if c.name == "Mine" then return c.members[1] end end end
    -- By hand (no version ever moved a place, only renamed it): a member at the place's position with another name is taken for a
    -- rename 2.6.1 did not follow, brought up with the name it had kept as `formerly`: Mine's (Local Garage at 50,60), and Their
    -- shed at 50,60 too, though it is another world's place: a foreign member on exactly the same tile under another name is linked
    -- to the local place (nothing of it leaves in a plain export: it goes as the Workshop; its own name stays as `formerly`).
    -- Foreign Stash at 900,800 (another name and position) and Workshop at 900,800 (the name, far away) are kept as they are and
    -- held back.
    eq(mine().title, "Workshop") eq(mine().x, 50) eq(mine().formerly, "Local Garage")
    eq(member().id, 1, "2.6.1 kept the foreign id")
    eq(member().title, "Foreign Stash") eq(member().x, 900) eq(member().y, 800)
    -- One line says what the load did, every load; the members kept are named only in the detailed log (they are kept every load).
    local summary, detail = nil, 0
    for _, text in ipairs(said) do
        if text:find('"what":"collection members read"', 1, true) then summary = assert(Json.decode(text)) end
        if text:find("kept as it is", 1, true) then detail = detail + 1 end
    end
    eq(summary and summary.broughtUp, 2) eq(summary.keptAsTheyAre, 2) eq(detail, 0, "not named at the usual level")
    Log.detailed, said = true, {}
    Log.sink = function(text) said[#said + 1] = text end
    -- Read again from the files as they are (the brought-up members are not written yet: brought up again, from the same files).
    Places.load()
    Log.sink, Log.detailed = sink, detailed
    local found = false
    for _, text in ipairs(said) do
        if text:find("kept as it is", 1, true) and text:find('"collection":"Theirs"', 1, true) and text:find("Foreign Stash", 1, true) then found = true end
    end
    eq(found, true, "the detailed log names the collection and the member kept")
    local rows, left = Places.exportRowsCounted(false)
    local carried = {}
    for _, r in ipairs(rows) do if r.t == "collection" then carried[r.name] = #r.members end end
    eq(carried.Theirs, 1) eq(carried.Mine, 1) eq(left.savedMembers, 2) eq(left.unsavedPlaces, 2)
    -- The former name goes in a full export, not a plain one.
    eq(Json.encode(rows):find("formerly", 1, true), nil)
    local full = Json.encode(Places.exportRows(true))
    assert(full:find('"formerly":"Their shed"', 1, true) and full:find('"formerly":"Local Garage"', 1, true), "kept in a full export")
    -- Saved (the place edited) and read again: the foreign member is as it was.
    assert(Places.change(Places.list[1], "note", "a note"))
    Places.load()
    eq(member().title, "Foreign Stash", "never rewritten") eq(member().x, 900)
    eq(mine().title, "Workshop") eq(mine().formerly, "Local Garage", "kept on disk")
    local theirs
    for _, c in ipairs(Places.collections) do if c.name == "Theirs" then theirs = c.members end end
    eq(theirs[2].title, "Workshop") eq(theirs[2].x, 900, "the name, far away: kept")
    eq(theirs[3].title, "Workshop") eq(theirs[3].x, 50) eq(theirs[3].formerly, "Their shed")
    worldName = "Test"
end)

test("a move whose collections write was lost before a crash is brought up from the recorded position, and nothing else is", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local shed = Places.add("Shed", 10, 10, 0)
    Places.saveCollection("Mine", {
        { key = "saved:" .. shed.id, kind = "saved", id = shed.id, title = "Shed", x = 10, y = 10 },
        -- The same id, another name and another position: not what this version wrote for Shed.
        { key = "other", kind = "saved", id = shed.id, title = "Their shed", x = 70, y = 70 } }, nil, 2)
    losing("/collections.", function() eq(Places.change(shed, "x", 40), false) end)
    Places.load()
    local m = Places.collections[1].members
    eq(m[1].x, 40, "brought up from the position recorded with the place")
    eq(m[2].x, 70, "kept as it is")
    eq(select(2, Places.exportRowsCounted(false)).savedMembers, 1)
    -- Written, the record goes with the next save of the places.
    eq(Places.save(), true) eq(Places.save(), true)
    assert(not files["KnoxAtlas/" .. Store.world .. "/places.txt"]:find('"was"', 1, true), "the record is let go")
    worldName = "Test"
end)

test("an id given again after ids.txt was lost does not make an old member the new place", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local old = Places.add("Old cabin", 10, 10, 0)
    Places.saveCollection("Mine", { { key = "saved:" .. old.id, kind = "saved", id = old.id, title = "Old cabin", x = 10, y = 10 } }, nil, 1)
    assert(Places.remove(old))
    -- Both copies of ids.txt lost.
    files["KnoxAtlas/" .. Store.world .. "/ids.txt"], files["KnoxAtlas/" .. Store.world .. "/ids.new.txt"] = nil, nil
    Places.load()
    local new = Places.add("New farm", 500, 500, 0)
    eq(new.id, old.id, "the id is given again")
    Places.load()
    -- By hand: another name and another position: kept, held back.
    local m = Places.collections[1].members[1]
    eq(m.title, "Old cabin") eq(m.x, 10)
    local rows, left = Places.exportRowsCounted(false)
    eq(#collectionOf(rows).members, 0) eq(left.savedMembers, 1)
    worldName = "Test"
end)

test("an imported member that names another world's place takes no key a pick here could have", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local garage = Places.add("Garage", 50, 60, 0)
    local plan = Places.importPlan({ { t = "knoxatlas", format = 1 }, { t = "collection", name = "Theirs", total = 1, members = {
        { key = "saved:" .. garage.id, kind = "saved", id = garage.id, title = "Stash", x = 1, y = 1 } } } })
    assert(Places.importApply(plan))
    local m = Places.collections[1].members[1]
    local Picked = require "KnoxAtlas/Picked"
    local mine = Picked.entry({ kind = "saved", title = "Garage", place = garage, x = 50, y = 60 })
    eq(mine.key, "saved:" .. garage.id)
    eq(m.id, nil)
    eq(m.key ~= mine.key, true, "the imported member's key is not the Garage's")
    -- By hand: the other world's id, name and position, under a prefix no pick makes (a pick's key is its kind and id).
    eq(m.key, "saved:elsewhere:" .. garage.id .. ":Stash@1,1")
    -- Two of that world's places with the same id and name at two positions keep two keys.
    plan = Places.importPlan({ { t = "knoxatlas", format = 1 }, { t = "collection", name = "Twins", total = 2, members = {
        { key = "x", kind = "saved", id = 9, title = "Cache", x = 1, y = 1 }, { key = "y", kind = "saved", id = 9, title = "Cache", x = 2, y = 2 } } } })
    assert(Places.importApply(plan))
    local twins
    for _, c in ipairs(Places.collections) do if c.name == "Twins" then twins = c.members end end
    eq(twins[1].key, "saved:elsewhere:9:Cache@1,1") eq(twins[2].key, "saved:elsewhere:9:Cache@2,2")
    worldName = "Test"
end)

test("members with no id are counted once for each name and position", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    -- By hand: two with the same name and position are one place; a third elsewhere is another.
    local plan = Places.importPlan({ { t = "knoxatlas", format = 1 }, { t = "collection", name = "Theirs", total = 3, members = {
        { key = "a", kind = "saved", id = 5, title = "Stash", x = 1, y = 1 },
        { key = "b", kind = "saved", id = 6, title = "Stash", x = 1, y = 1 },
        { key = "c", kind = "saved", id = 7, title = "Stash", x = 9, y = 9 } } } })
    assert(Places.importApply(plan))
    local _, left = Places.exportRowsCounted(false)
    eq(left.savedMembers, 3) eq(left.unsavedPlaces, 2)
    worldName = "Test"
end)

test("the record of what the collections said is let go once they agree, even read back from an older places file", function()
    -- GPT's repro: a rename written whole, a reload, then a move and a rename whose collections writes are lost.
    files = {} worldName = "One" Store.open(1) Places.load()
    local g = Places.add("Garage", 50, 60, 0)
    Places.saveCollection("C1", { { key = "saved:" .. g.id, kind = "saved", id = g.id, title = "Garage", x = 50, y = 60 } }, nil, 1)
    assert(Places.change(g, "name", "Workshop"))
    Places.load()
    g = Places.list[1]
    losing("/collections.", function()
        eq(Places.change(g, "x", 100), false)
        eq(Places.change(g, "name", "New Base"), false)
    end)
    Places.load()
    local m = Places.collections[1].members[1]
    -- By hand: the collections say Workshop at 50,60, what the place was before the move: brought up to New Base at 100,60.
    eq(m.title, "New Base") eq(m.x, 100) eq(m.y, 60)
    eq(select(2, Places.exportRowsCounted(false)).savedMembers, 0)
    worldName = "Test"
end)

test("a collection saved between a lost collections write and the next change brings the record up to date", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local g = Places.add("Garage", 50, 60, 0)
    Places.saveCollection("C1", { { key = "saved:" .. g.id, kind = "saved", id = g.id, title = "Garage", x = 50, y = 60 } }, nil, 1)
    losing("/collections.", function() eq(Places.change(g, "name", "Workshop"), false) end)
    -- Another collection saved: every collection is written, C1's member as Workshop.
    assert(Places.saveCollection("C2", {}, nil, 0))
    losing("/collections.", function()
        eq(Places.change(g, "x", 100), false)
        eq(Places.change(g, "name", "New Base"), false)
    end)
    Places.load()
    local c1
    for _, c in ipairs(Places.collections) do if c.name == "C1" then c1 = c.members[1] end end
    eq(c1.title, "New Base") eq(c1.x, 100)
    worldName = "Test"
end)

test("a collection saved while the places file could not be written does not write members ahead of it", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local g = Places.add("Garage", 50, 60, 0)
    Places.saveCollection("C1", { { key = "saved:" .. g.id, kind = "saved", id = g.id, title = "Garage", x = 50, y = 60 } }, nil, 1)
    losing("/places.", function()
        eq(Places.change(g, "name", "Workshop"), false)
        -- The members of C1 follow the rename, which the places file does not have: the collection is not saved.
        eq(Places.saveCollection("C2", {}, nil, 0), nil)
    end)
    Places.load()
    eq(Places.list[1].name, "Garage") eq(Places.collections[1].members[1].title, "Garage")
    worldName = "Test"
end)

test("thirty members kept every load are counted in one line, and only the first three named, even in the detailed log", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local g = Places.add("Garage", 50, 60, 0)
    local members = {}
    for i = 1, 30 do members[i] = { key = "k" .. i, kind = "saved", id = g.id, title = "Stash " .. i, x = 900 + i, y = 800 } end
    Places.saveCollection("Theirs", members, nil, 30)
    local Log = require "KnoxAtlas/Log"
    local sink, detailed, said = Log.sink, Log.detailed, {}
    Log.sink, Log.detailed = function(text) said[#said + 1] = text end, true
    Places.load()
    Log.sink, Log.detailed = sink, detailed
    local named, summaries, summary = 0, 0, nil
    for _, text in ipairs(said) do
        if text:find("kept as it is", 1, true) then named = named + 1 end
        if text:find('"what":"collection members read"', 1, true) then summaries, summary = summaries + 1, assert(Json.decode(text)) end
    end
    eq(named, 3) eq(summaries, 1) eq(summary.keptAsTheyAre, 30) eq(summary.broughtUp, 0)
    worldName = "Test"
end)

test("a former name goes nowhere in a plain export, and is kept only on a saved place's member", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local plan = Places.importPlan({ { t = "knoxatlas", format = 1 }, { t = "collection", name = "Theirs", total = 2, members = {
        { key = "item:Base.Hammer", kind = "item", id = "Base.Hammer", title = "Hammer", x = 1, y = 1, formerly = "PRIVATE_OLD_NAME" },
        { key = "container:k", kind = "container", id = "k", title = "Crate", x = 2, y = 2, formerly = "PRIVATE_CRATE_NAME" } } } })
    assert(Places.importApply(plan))
    local plain = Json.encode(Places.exportRows(false))
    eq(plain:find("PRIVATE_", 1, true), nil, "no former name in a plain export")
    eq(plain:find("formerly", 1, true), nil)
    -- Kept only on a saved place's member: not on the item or the crate, here or in a full export.
    for _, m in ipairs(Places.collections[1].members) do eq(m.formerly, nil, m.kind) end
    eq(Json.encode(Places.exportRows(true)):find("PRIVATE_", 1, true), nil)
    -- The player's own collections file keeps what it holds (a field a newer version wrote stays): read back, the item keeps
    -- its former name in the file and in memory, and neither export carries it.
    Store.save("collections", { { name = "Old", total = 1, members = {
        { key = "item:Base.Saw", kind = "item", id = "Base.Saw", title = "Saw", formerly = "PRIVATE_SAW" } } } })
    Places.load()
    eq(Places.collections[1].members[1].formerly, "PRIVATE_SAW")
    eq(Json.encode(Places.exportRows(false)):find("PRIVATE_", 1, true), nil)
    eq(Json.encode(Places.exportRows(true)):find("PRIVATE_", 1, true), nil)
    worldName = "Test"
end)

test("a collection saved from a copy taken before a rename is written as the place is now", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local g = Places.add("Garage", 50, 60, 0)
    Places.saveCollection("C1", { { key = "saved:" .. g.id, kind = "saved", id = g.id, title = "Garage", x = 50, y = 60 } }, nil, 1)
    -- A copy of what is picked, taken before the rename (the save-collection action takes it before asking for a name).
    local snapshot = { { key = "saved:" .. g.id, kind = "saved", id = g.id, title = "Garage", x = 50, y = 60 } }
    losing("/collections.", function() eq(Places.change(g, "name", "Workshop"), false) end)
    assert(Places.saveCollection("C1", snapshot, nil, 1))
    assert(Places.saveCollection("C2", {}, nil, 0))
    losing("/collections.", function()
        eq(Places.change(g, "x", 100), false)
        eq(Places.change(g, "name", "New Base"), false)
    end)
    Places.load()
    local c1
    for _, c in ipairs(Places.collections) do if c.name == "C1" then c1 = c.members[1] end end
    -- By hand: C1 was written as Workshop at 50,60 (the copy brought up to the place), what the place was before the move.
    eq(c1.title, "New Base") eq(c1.x, 100) eq(c1.y, 60) eq(c1.formerly, nil)
    eq(select(2, Places.exportRowsCounted(false)).savedMembers, 0)
    worldName = "Test"
end)

test("members kept as they are take keys of their own, so picking them keeps them apart from each other and from the place", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local w = Places.add("Workshop", 50, 60, 0)
    -- As 2.6.1 kept an import: both with the key of the local place 1.
    Places.saveCollection("Theirs", {
        { key = "saved:" .. w.id, kind = "saved", id = w.id, title = "Foreign Stash", x = 900, y = 800 },
        { key = "saved:" .. w.id, kind = "saved", id = w.id, title = "Workshop", x = 900, y = 800 } }, nil, 2)
    Places.load()
    local m = Places.collections[1].members
    -- By hand: the other world's id, name and position, as an import now keys them.
    eq(m[1].key, "saved:elsewhere:1:Foreign Stash@900,800") eq(m[2].key, "saved:elsewhere:1:Workshop@900,800")
    eq(m[1].title, "Foreign Stash") eq(m[1].x, 900)
    local Picked = require "KnoxAtlas/Picked"
    Picked.clear()
    eq(Picked.addAll(Places.collections[1].members), 2, "both picked")
    local mine = Picked.entry({ kind = "saved", title = "Workshop", place = w, x = 50, y = 60 })
    eq(Picked.has(mine.key), false, "the Workshop itself is not picked")
    eq(Picked.toggle(mine), true, "ticking it adds it") eq(#Picked.list, 3)
    Picked.clear()
    -- Marked to be written, and written by the next save of the places: the file holds the new keys.
    eq(Places.membersChanged, true)
    assert(Places.change(w, "note", "a note"))
    local text = files["KnoxAtlas/" .. Store.world .. "/collections.txt"]
    assert(text:find("saved:elsewhere:1:Foreign Stash@900,800", 1, true) and text:find("saved:elsewhere:1:Workshop@900,800", 1, true), text)
    eq(text:find('"key":"saved:1"', 1, true), nil, "the old key is gone from the file")
    worldName = "Test"
end)

test("a re-key is charged a unit of the step", function()
    -- 100 members kept as they are, all alike: keyed as the place here (each re-keyed), or each with a key of its own (none is).
    -- By hand: a re-keyed member costs two units, one that is not one, so the first takes more steps of 50 than the second.
    local function memberSteps(keyed)
        files = {} worldName = "One" Store.open(1) Places.load()
        local w = Places.add("Workshop", 50, 60, 0)
        local members = {}
        for i = 1, 100 do members[i] = { key = keyed and ("saved:" .. w.id) or ("own" .. i), kind = "saved", id = w.id, title = "Far", x = 900, y = 800 } end
        Places.saveCollection("Theirs", members, nil, 100)
        local loadJob, reading = Store.loadJob, false
        Store.loadJob = function(...)
            local inner, out = loadJob(...)
            return function() reading = true return inner() end, out
        end
        local step, steps, done = Places.loadJob(), 0, false
        repeat
            reading = false
            done = step()
            if not reading then steps = steps + 1 end
        until done
        Store.loadJob = loadJob
        return steps
    end
    local rekeyed, plain = memberSteps(true), memberSteps(false)
    eq(rekeyed > plain, true, rekeyed .. " steps re-keying, " .. plain .. " not")
    worldName = "Test"
end)

test("a line of members brought up is written after more than three kept, whatever the next collection holds", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local w = Places.add("Workshop", 50, 60, 0)
    -- C1: five kept (five names far away), then one at the Workshop's tile under another name (brought up). C2: the Workshop.
    local c1 = {}
    for i = 1, 5 do c1[i] = { key = "k" .. i, kind = "saved", id = w.id, title = "Far " .. i, x = 900 + i, y = 800 } end
    c1[6] = { key = "k6", kind = "saved", id = w.id, title = "Old name", x = 50, y = 60 }
    Places.saveCollection("C1", c1, nil, 6)
    Places.saveCollection("C2", { { key = "saved:" .. w.id, kind = "saved", id = w.id, title = "Workshop", x = 50, y = 60 } }, nil, 1)
    local Log = require "KnoxAtlas/Log"
    local sink, said = Log.sink, {}
    Log.sink = function(text) said[#said + 1] = text end
    Places.load()
    Log.sink = sink
    local brought, summary = 0, nil
    for _, text in ipairs(said) do
        if text:find('"what":"collection members brought up to their place"', 1, true) then brought = brought + 1 end
        if text:find('"what":"collection members read"', 1, true) then summary = assert(Json.decode(text)) end
    end
    eq(summary.broughtUp, 1) eq(summary.keptAsTheyAre, 5)
    eq(brought, 1, "the line of the member brought up")
    worldName = "Test"
end)

test("a change says which files were not written", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local shed = Places.add("Shed", 10, 10, 0)
    Places.saveCollection("Mine", { { key = "saved:" .. shed.id, kind = "saved", id = shed.id, title = "Shed", x = 10, y = 10 } }, nil, 1)
    local ok, failed
    losing("/collections.", function() ok, failed = Places.change(shed, "name", "Barn") end)
    eq(ok, false) eq(table.concat(failed, ","), "collections", "the place was written, the collections not")
    losing("/places.", function() ok, failed = Places.change(shed, "name", "Hut") end)
    -- The collections wait for the places (still pending from before), so they are not written either.
    eq(ok, false) eq(table.concat(failed, ","), "places,collections")
    ok, failed = Places.change(shed, "name", "Cabin")
    eq(ok, true) eq(#failed, 0)
    worldName = "Test"
end)

test("collections are not written over places that could not be", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local shed = Places.add("Shed", 10, 10, 0)
    Places.saveCollection("Mine", { { key = "saved:" .. shed.id, kind = "saved", id = shed.id, title = "Shed", x = 10, y = 10 } }, nil, 1)
    losing("/places.", function() eq(Places.change(shed, "name", "Barn"), false) end)
    -- Both files still say Shed: read back, the pair agrees.
    Places.load()
    eq(Places.list[1].name, "Shed") eq(Places.collections[1].members[1].title, "Shed")
    worldName = "Test"
end)

-- What the step test below measured, printed at the end of this file.
local busiestMembers, readHundred, readThousand = 0, nil, nil

-- Loads the places as the game does, a step at a time, and returns the instructions of the busiest step that read members against
-- the places (standard Lua 5.1), and of the busiest that read a file (a line a step, as the load did before).
local function busiestLoad()
    local loadJob, reading = Store.loadJob, false
    Store.loadJob = function(...)
        local inner, out = loadJob(...)
        return function() reading = true return inner() end, out
    end
    local step, most, files, count, done = Places.loadJob(), 0, 0, 0, false
    debug.sethook(function() count = count + 1 end, "", 1)
    repeat
        count, reading = 0, false
        done = step()
        if reading then files = math.max(files, count) else most = math.max(most, count) end
    until done
    debug.sethook()
    Store.loadJob = loadJob
    return most, files
end

test("the load brings members up to their places in steps under 8,000 instructions, at the shipped batch", function()
    -- A rename whose collections write was lost, of a place in ten collections of 100 members each, and in one of 1,000; 200
    -- members with its id at 200 other positions, each kept as it is with a line of its own; 90 alike kept as they are (one line,
    -- after a step's worth of members); one kept whose name is 200 characters, all quotes (each one escaped in the line); and
    -- twenty collections of 1, 25 and 48 members brought up (a line at each collection's end, sizes that do not fill a step), the
    -- 48 also under 48 other names at the place's position (a line for each).
    local quotes = string.rep('"', 200)
    for _, shape in ipairs({ { 10, 100 }, { 1, 1000 }, { 1, 200, "spread" }, { 1, 90, "alike" }, { 1, 1, "long" },
        { 20, 1 }, { 20, 25 }, { 20, 48 }, { 20, 48, "named" } }) do
        files = {} worldName = "One" Store.open(1) Places.load()
        local shed = Places.add("Shed", 10, 10, 0)
        for c = 1, shape[1] do
            local members = {}
            for i = 1, shape[2] do
                local x = shape[3] == "spread" and 100 + i or (shape[3] and 500 or 10)
                local title = (shape[3] == "long" and quotes) or (shape[3] == "named" and ("Shed " .. i)) or "Shed"
                if shape[3] == "named" then x = 10 end
                members[i] = { key = "saved:" .. shed.id, kind = "saved", id = shed.id, title = title, x = x, y = 10 }
            end
            Places.saveCollection("C" .. c, members, nil, shape[2])
        end
        -- Kept members do not follow the rename, so the save has no collections to fail; the others do.
        local kept = shape[3] == "spread" or shape[3] == "alike" or shape[3] == "long"
        -- Only members that are Shed as it is follow the rename: with none, there are no collections to fail.
        losing("/collections.", function() eq(Places.change(shed, "name", "Barn"), kept or shape[3] == "named") end)
        local most, reading = busiestLoad()
        local brought = 0
        for _, c in ipairs(Places.collections) do for _, m in ipairs(c.members) do if m.title == "Barn" then brought = brought + 1 end end end
        local what = shape[1] .. " x " .. shape[2] .. (shape[3] and (" " .. shape[3]) or "")
        eq(brought, kept and 0 or shape[1] * shape[2], what .. ": every member brought up, or none kept as it is")
        eq(most <= 8000, true, what .. ": busiest step reading members " .. most)
        -- Reading a file is a line a step, as before this change, and a line of a collection holds all its members: not bounded
        -- here (docs/developing.md says so); what it cost is printed with the rest.
        eq(reading > 0, true)
        busiestMembers = math.max(busiestMembers, most)
        if shape[1] == 10 and shape[2] == 100 then readHundred = reading end
        if shape[1] == 1 and shape[2] == 1000 then readThousand = reading end
    end
    worldName = "Test"
end)

test("a saved place renamed or moved stays in its collections, there and in a plain export", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local shed = Places.add("Shed", 10, 10, 0)
    Places.saveCollection("Mine", { { key = "saved:" .. shed.id, kind = "saved", id = shed.id, title = "Shed", x = 10, y = 10 } }, nil, 1)
    assert(Places.change(shed, "name", "Barn"))
    assert(Places.change(shed, "x", 20))
    local m = Places.collections[1].members[1]
    eq(m.title, "Barn") eq(m.x, 20) eq(m.y, 10)
    local rows, left = Places.exportRowsCounted(false)
    same(collectionOf(rows).members[1], { key = "saved:" .. shed.id, kind = "saved", id = shed.id, title = "Barn", x = 20, y = 10 })
    eq(left.savedMembers, 0)
    -- Written: read back from the file, the member is the place as it is now.
    Places.load()
    m = Places.collections[1].members[1]
    eq(m.title, "Barn") eq(m.x, 20)
    worldName = "Test"
end)

test("a member update whose collections write failed is written by the next save", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local shed = Places.add("Shed", 10, 10, 0)
    Places.saveCollection("Mine", { { key = "saved:" .. shed.id, kind = "saved", id = shed.id, title = "Shed", x = 10, y = 10 } }, nil, 1)
    losing("/collections.", function() eq(Places.change(shed, "name", "Barn"), false, "said not saved") end)
    eq(Places.save(), true)
    Places.load()
    eq(Places.list[1].name, "Barn")
    eq(Places.collections[1].members[1].title, "Barn", "the member written by the retry")
    eq(select(2, Places.exportRowsCounted(false)).savedMembers, 0)
    worldName = "Test"
end)

test("plain collections omit remembered container and vehicle members while full exports keep them", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    local Picked = require "KnoxAtlas/Picked"
    local item = assert(Picked.entry({ kind = "item", title = "Hammer", group = { types = { "Base.Hammer" } } }))
    local container = assert(Picked.entry({ kind = "container", title = "Remembered crate", x = 123, y = 456, record = { key = "private-crate" } }))
    local vehicle = assert(Picked.entry({ kind = "vehicle", title = "Remembered car", x = 789, y = 987, vehicle = { key = "private-car" } }))
    Places.saveCollection("Tools", { item, container, vehicle }, "kind:container", 3)
    local full = collectionOf(Places.exportRows(true))
    same(full.members, { item, container, vehicle }, "full export keeps all selected members")
    eq(full.query, "kind:container") eq(full.total, 3)
    local plain = collectionOf(Places.exportRows(false))
    same(plain.members, { { key = "item:Base.Hammer", kind = "item", title = "Hammer", id = "Base.Hammer" } }, "plain exports only the non-observation member")
    eq(plain.query, nil)
    assert(Store.writeFile("plain.txt", Places.exportRows(false)))
    for _, secret in ipairs({ "private-crate", "private-car", "Remembered crate", "Remembered car", "123", "456", "789", "987" }) do
        eq(files["KnoxAtlas/plain.txt"]:find(secret, 1, true), nil, secret .. " in plain export")
    end
    same(Places.collections[1].members, { item, container, vehicle }, "export leaves local collection intact")
    worldName = "Test"
end)

test("turn rules that cannot be read go through a file and back as they were read, so the route stays flagged", function()
    -- GPT's re-review: a ban of "yes" was dropped on import (0 bad rows) and the route worked out with U-turns allowed.
    local foreign = { t = "route", name = "Odd", objective = "fast", avoidHighways = false, nextId = 2, floorsKnown = true,
        stops = { { id = 1, name = "a", x = 100, y = 40 } }, vias = {}, avoid = {}, prefer = {}, areas = {}, turns = { turn = 30, noUturn = "yes" } }
    local plan = throughAFile({ { t = "knoxatlas", format = 1 }, foreign })
    eq(plan.bad, 0) eq(#plan.routes, 1)
    local kept = plan.routes[1]
    eq(kept.turns.turn, 30) eq(kept.turns.noUturn, "yes", "kept as read, not dropped")
    -- Loaded, it is not worked out: no leg rather than one with U-turns allowed.
    Route.clear() Route.resetUndo()
    Route.load(kept)
    eq(Route.plan.turns.noUturn, "yes") eq(#Route.legs, 0)
    eq(Route.planTurns(), nil)
    -- The full export writes them as they are, too.
    Places.saveRoute("Odd", Route.plan)
    local exported
    for _, row in ipairs(Places.exportRows(true)) do if row.t == "route" and row.name == "Odd" then exported = row end end
    eq(assert(exported).turns.noUturn, "yes") eq(exported.turns.turn, 30)
    Route.clear() Route.resetUndo()
end)

test("turn rules that cannot be read are never made into weaker rules that can, through import or export and back", function()
    -- Opus's re-review: { noUturn = "yes", uturn = 120 } lost its ban, and { turn = false, noUturn = true } became all zero
    -- with the ban, both readable, when cleaned. Copied exactly as read, each stays unreadable both ways.
    for _, turns in ipairs({ { noUturn = "yes", uturn = 120 }, { turn = false, noUturn = true } }) do
        local foreign = { t = "route", name = "Odd", objective = "fast", avoidHighways = false, nextId = 2, floorsKnown = true,
            stops = { { id = 1, name = "a", x = 100, y = 40 } }, vias = {}, avoid = {}, prefer = {}, areas = {}, turns = turns }
        local plan = throughAFile({ { t = "knoxatlas", format = 1 }, foreign })
        eq(plan.bad, 0)
        local kept = plan.routes[1]
        for k, v in pairs(turns) do eq(kept.turns[k], v, k) end
        eq(Roads.checkTurns(kept.turns), nil, "still unreadable")
        -- Exported in full and read back.
        Places.routes = {}
        Places.saveRoute("Odd", kept)
        local rows = { { t = "knoxatlas", format = 1 } }
        for _, row in ipairs(Places.exportRows(true)) do if row.t == "route" then rows[#rows + 1] = row end end
        local again = throughAFile(rows)
        eq(again.bad, 0)
        for k, v in pairs(turns) do eq(again.routes[1].turns[k], v, "again " .. k) end
        eq(Roads.checkTurns(again.routes[1].turns), nil)
    end
end)

test("a turn cost that is not finite stays unreadable through import, saving, reloading, export and the prefs plan", function()
    -- Opus's round 3: 1e999 in a file is infinite; the writer writes it as null, so after saving and reading back the cost was
    -- gone and the rules read as weaker ones (sharp 0, the ban kept). Kept as the text "inf", it is written and read as it is.
    local foreign = { t = "route", name = "Inf", objective = "fast", avoidHighways = false, nextId = 2, floorsKnown = true,
        stops = { { id = 1, name = "a", x = 100, y = 40 } }, vias = {}, avoid = {}, prefer = {}, areas = {}, turns = { sharp = 12345, noUturn = true } }
    files = {} worldName = "Written" Store.open(1) Places.load()
    assert(Store.writeFile("export.txt", { { t = "knoxatlas", format = 1 }, foreign }))
    local written = files["KnoxAtlas/export.txt"]:gsub("12345", "1e999")
    files = {} worldName = "Read" Store.open(1) Places.load()
    files["KnoxAtlas/import.txt"] = written
    local plan = Places.importPlan((Store.readFile("import.txt")))
    eq(plan.bad, 0)
    eq(plan.routes[1].turns.sharp, "inf") eq(plan.routes[1].turns.noUturn, true) eq(Roads.checkTurns(plan.routes[1].turns), nil)
    Places.importApply(plan)
    Store.open(1) Places.load()
    local back
    for _, r in ipairs(Places.routes) do if r.name == "Inf" then back = r end end
    eq(assert(back).turns.sharp, "inf", "saved and read back") eq(Roads.checkTurns(back.turns), nil)
    local rows = { { t = "knoxatlas", format = 1 } }
    for _, row in ipairs(Places.exportRows(true)) do if row.t == "route" and row.name == "Inf" then rows[#rows + 1] = row end end
    local again = throughAFile(rows)
    eq(again.routes[1].turns.sharp, "inf", "exported and imported again")
    -- The prefs plan is read with Places.aRoute and written as JSON: a plan read with 1e999 keeps the marker.
    local inPrefs = assert(Places.aRoute({ stops = { { id = 1, name = "a", x = 1, y = 2 } }, turns = { uturn = math.huge, slight = -math.huge, turn = 0 / 0 } }))
    local reread = Json.decode(Json.encode(inPrefs))
    eq(reread.turns.uturn, "inf") eq(reread.turns.slight, "-inf") eq(reread.turns.turn, "nan")
    eq(Roads.checkTurns(reread.turns), nil)
end)

if readHundred then
    io.write(string.format("export_whitelist: busiest step reading collection members %d; one step reading a collection line of 100 members %d, of 1,000 %d\n",
        busiestMembers, readHundred, readThousand or 0))
end
T.finish()
