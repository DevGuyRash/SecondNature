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
    eq(Places.observedMembers(), 1, "the remembered crate: the phrase names containers and vehicles only")
    eq(Places.unknownMembers(), 1, "the kind a plain export does not know, counted for the log")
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

T.finish()
