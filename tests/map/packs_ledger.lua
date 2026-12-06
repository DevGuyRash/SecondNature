-- Snapshot packs and the access ledger. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/map/packs_ledger.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

local Json = require "SecondNature/Core/Lang/Json"
local Search = require "SecondNature/Map/Search"
T.quietLog()

local index = T.index

-- Snapshot packs ---------------------------------------------------------------------------
local Packs = require "SecondNature/Map/Packs"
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
local function readAll(list)
    local step, out = Packs.readJob(lines(list))
    for _ = 1, 1000 do if step() then break end end
    return out
end
test("a pack is taken whole, or refused with the reason and the line", function()
    local good = { manifestLine("a", "la", 1), '{"id":"p1","name":"Gas station","x":10650,"y":9800,"z":0,"cat":"Fuel"}', '{"id":"p2","name":"Pond","x":10700,"y":9850}', '{"end":2}' }
    local out = readAll(good)
    eq(out.problem, nil) eq(out.cols.n, 2) eq(out.cols.cat[1], "fuel", "categories are compared in lower case")
    eq(out.cols.z[2], false, "no floor given is not the ground floor")
    local function refused(list, why, line)
        local o = readAll(list)
        eq(o.cols, nil, why) eq(o.problem, why) if line then eq(o.line, line, why) end
    end
    refused({ good[1], good[2], good[3] }, "cut short", 4)
    refused({ good[1], good[2], '{"end":2}' }, "count")
    refused({ good[1], '{"end":0}' }, "empty")
    refused({ manifestLine("a", "la", 1, { license = "" }), good[2], '{"end":1}' }, "manifest: license", 1)
    refused({ good[1], '{"id":"p1","name":"X","x":10.5,"y":3}', '{"end":1}' }, "place: position", 2)
    refused({ good[1], good[2], good[2], '{"end":2}' }, "place: same id twice", 3)
    refused({ good[1], '{"id":"p1","name":"' .. string.rep("x", 2100) .. '","x":1,"y":1}', '{"end":1}' }, "line too long")
    refused({ good[1], 'print("hi")', '{"end":1}' }, "not JSON")
end)
test("a pack is for a build and maps; one for another is not used", function()
    local m = Packs.manifest(Json.decode(manifestLine("a", "la", 1)))
    eq(Packs.misfit(m, "42.22.2", { "Muldraugh, KY" }), nil)
    eq(Packs.misfit(m, "41.78", { "Muldraugh, KY" }), "build")
    eq(Packs.misfit(m, "420.1", { "Muldraugh, KY" }), "build", "42 is not the start of 420")
    eq(Packs.misfit(m, "42.22.2", { "Other" }), "map")
    local any = Packs.manifest(Json.decode(manifestLine("b", "lb", 1, { maps = { "*" }, domains = { "places", "loot" } })))
    eq(Packs.misfit(any, "42.1", { "Other" }), nil) eq(any.unsupported[1], "loot", "a domain this version cannot read is named")
end)
test("a newer good pack replaces the kept copy; a bad, older or missing one does not", function()
    local function fresh(v) return { manifest = { version = v }, cols = { n = 1 } } end
    local kept = { manifest = { version = 2 }, cols = { n = 1 } }
    eq(Packs.decide(fresh(3), kept), "pack")
    local use, state = Packs.decide(fresh(1), kept) eq(use, "cache") eq(state, "older")
    use, state = Packs.decide({ problem = "count", line = 9 }, kept) eq(use, "cache") eq(state, "stale")
    use, state = Packs.decide({ problem = "count", line = 9 }, nil) eq(use, nil) eq(state, "error")
    use, state = Packs.decide(nil, kept) eq(use, nil, "an uninstalled pack gives nothing") eq(state, "absent")
end)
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
test("places several providers list are one; each field from the provider first for it; mirrors are not corroboration", function()
    loadPacks({
        A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Corner Gas","x":100,"y":200,"cat":"fuel","key":"g1"}', '{"end":1}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"9","name":"Gas Station","x":104,"y":200,"cat":"fuel","key":"g1"}', '{"end":1}' },
        C = { manifestLine("mirror", "up-a", 1), '{"id":"1","name":"Corner Gas","x":100,"y":200,"key":"g1"}', '{"end":1}' },
    }, {}, {})
    eq(#Packs.list, 3)
    local v = Packs.view("alpha", 1)
    eq(v.name, "Corner Gas", "the first provider found comes first") eq(v.x, 100) eq(#v.sources, 3)
    eq(v.independent, 1, "alpha and its mirror are one upstream")
    local other = nil
    for _, o in ipairs(v.others) do if o.field == "name" then other = o end end
    eq(other.value, "Gas Station", "a disagreement is kept") eq(other.from, "beta")
    Packs.prefer("beta", "name")
    v = Packs.view("alpha", 1) eq(v.name, "Gas Station") eq(v.x, 100, "the position still comes from the first for positions")
    Packs.setOn("beta", false)
    v = Packs.view("alpha", 1) eq(v.name, "Corner Gas", "turning a source off takes away only what it gave") eq(#v.sources, 2)
    eq(Packs.find(v.key).name, "Corner Gas", "found again by its key")
    Packs.setOn("beta", true)
end)
test("a bad pack keeps the copy kept of it; one for another map or no longer installed is listed but not used", function()
    local keptRows = { Json.decode(manifestLine("alpha", "up-a", 1, { n = 1 })), { "1", "Kept", 5, 6, false, false, false } }
    loadPacks({
        A = { manifestLine("alpha", "up-a", 2), '{"id":"1","name":"New","x":1,"y":1}', '{"end":5}' },
        M = { manifestLine("elsewhere", "up-e", 1, { maps = { "Other Map" } }), '{"id":"1","name":"Far","x":1,"y":1}', '{"end":1}' },
    }, { alpha = keptRows }, { { id = "gone" } })
    local a = Packs.providers.alpha
    eq(a.state, "stale") eq(a.from, "cache") eq(a.cols.name[1], "Kept") eq(a.why, "count at line 3")
    eq(Packs.providers.elsewhere.state, "quarantined") eq(Packs.providers.elsewhere.cols, nil)
    eq(Packs.providers.gone.state, "absent")
    eq(#Packs.problems(), 3, "every source not giving what it has is reported")
end)
test("the copy kept of a pack reads back as it was", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 4), '{"id":"1","name":"Shop","x":7,"y":8,"z":1,"cat":"food","key":"k"}', '{"id":"2","name":"Hut","x":9,"y":9}', '{"end":2}' } }, {}, {})
    local p = Packs.providers.alpha
    eq(p.save, true, "a pack not kept before is kept")
    local rows, encode = Packs.cacheRows(p)
    local decoded = {}
    for i, r in ipairs(rows) do decoded[i] = Json.decode(Json.encode(encode(r))) end
    local function back(rowsIn)
        local step, out = Packs.fromCacheJob(rowsIn)
        while not step() do end
        return out
    end
    local out = back(decoded)
    local m, c = out.manifest, out.cols
    eq(m.version, 4) eq(c.n, 2) eq(c.z[1], 1) eq(c.z[2], false) eq(c.cat[1], "food") eq(c.key[2], false) eq(out.sum, p.sum, "with its fingerprint")
    local dup = { decoded[1], decoded[2], decoded[2] }
    eq(back(dup).cols, nil, "a kept copy with an id twice is not used")
    decoded[3] = nil
    eq(back(decoded).cols, nil, "a kept copy missing a place is not used")
end)
test("a pack with text after its end, or one key twice, is refused", function()
    local o = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"A","x":1,"y":1}', '{"end":1}', '{"id":"2","name":"B","x":1,"y":1}' })
    eq(o.cols, nil) eq(o.problem, "text after the end")
    o = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"A","x":1,"y":1}', '{"end":1}', '   ' })
    eq(o.problem, nil, "blank lines after the end are fine") eq(o.cols.n, 1)
    o = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"A","x":1,"y":1,"key":"k"}', '{"id":"2","name":"B","x":500,"y":500,"key":"k"}', '{"end":2}' })
    eq(o.problem, "place: same key twice")
end)
test("a pack whose manifest broke falls back to its kept copy, found by the mod it came in", function()
    local keptRows = { Json.decode(manifestLine("alpha", "up-a", 2, { n = 1 })), { "1", "Kept", 5, 6, false, false, false } }
    loadPacks({ A = { manifestLine("alpha", "up-a", 3, { license = "" }), '{"id":"1","name":"New","x":1,"y":1}', '{"end":1}' } },
        { alpha = keptRows }, { { id = "alpha", mod = "A" } })
    local a = Packs.providers.alpha
    eq(a.state, "stale") eq(a.from, "cache") eq(a.cols.name[1], "Kept") eq(a.why, "manifest: license at line 1")
    eq(Packs.providers["?A"], nil, "not listed a second time under no name")
end)
test("a newer pack for another map does not replace a kept copy for this one; a damaged copy is not used", function()
    local keptRows = { Json.decode(manifestLine("alpha", "up-a", 1, { n = 1 })), { "1", "Kept", 5, 6, false, false, false } }
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { maps = { "Elsewhere" } }), '{"id":"1","name":"New","x":1,"y":1}', '{"end":1}' } }, { alpha = keptRows }, {})
    eq(Packs.providers.alpha.state, "stale") eq(Packs.providers.alpha.cols.name[1], "Kept") eq(Packs.providers.alpha.why, "the pack is for another map")
    loadPacks({ A = { manifestLine("alpha", "up-a", 2), '{"id":"1","name":"New","x":1,"y":1}', '{"end":3}' } }, { alpha = keptRows }, {}, { alpha = true })
    eq(Packs.providers.alpha.state, "error", "a kept copy pieced together from what could be read is not a fallback")
end)
test("a changed pack with the same version is kept again; floors that differ are disagreements", function()
    local first = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Shop","x":7,"y":8,"key":"s"}', '{"end":1}' }
    loadPacks({ A = first }, {}, {})
    local p = Packs.providers.alpha
    local rows, encode = Packs.cacheRows(p)
    local kept = {}
    for i, r in ipairs(rows) do kept[i] = Json.decode(Json.encode(encode(r))) end
    loadPacks({ A = first }, { alpha = kept }, {})
    eq(Packs.providers.alpha.save, nil, "the same pack is not written again")
    loadPacks({ A = { first[1], '{"id":"1","name":"Shop!","x":7,"y":8,"key":"s"}', '{"end":1}' } }, { alpha = kept }, {})
    eq(Packs.providers.alpha.save, true, "a pack changed under the same version is kept again")
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Shop","x":7,"y":8,"key":"s"}', '{"end":1}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"9","name":"Shop","x":7,"y":8,"z":2,"key":"s"}', '{"end":1}' } }, {}, {})
    local v = Packs.view("alpha", 1)
    eq(v.z, nil, "the first for positions gave no floor") eq(v.others[1] and v.others[1].field, "place", "the floor beta gives is a disagreement")
end)
test("a merged place is searched on what its providers say together; a missing category is unknown", function()
    index()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Corner Gas","x":100,"y":200,"key":"g"}', '{"id":"2","name":"Hut","x":120,"y":200}', '{"end":2}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"9","name":"Fuel Stop","x":100,"y":200,"cat":"fuel","key":"g"}', '{"end":1}' } }, {}, {})
    local rows = Search.run("kind:listed fuel stop", 0, 0, 10, {})
    eq(#rows, 1, "found by the name beta gives") eq(rows[1].title, "Corner Gas", "shown by the name first for names")
    rows = Search.run("kind:listed source:alpha source:beta", 0, 0, 10, {}) eq(#rows, 1, "listed by both")
    rows = Search.run("kind:listed cat:fuel", 0, 0, 10, {}) eq(#rows, 1, "the category beta gives")
    local step, rowsOut = nil, nil
    local job = Search.job("kind:listed cat:fuel", 0, 0, 10, {})
    while not job.step() do end
    eq(job.unknown, 1, "Hut has no category: not known, not none")
    rows = Search.run("kind:listed", 0, 0, 10, { known = function(x) return x < 110 end })
    eq(#rows, 1, "a listed place where the player has not been is not shown")
    eq(Packs.find("p:alpha:2").name, "Hut", "a place without a key is found again by provider and id")
    eq(Packs.find("k:g").name, "Corner Gas")
    Packs.reset()
end)
test("turning a source off takes it out of the shared keys once the index is rebuilt", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"A","x":1,"y":1,"key":"g"}', '{"end":1}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"1","name":"B","x":1,"y":1,"key":"g"}', '{"end":1}' } }, {}, {})
    local step = Packs.setOn("alpha", false)
    eq(Packs.first("name"), "beta", "the first in use for names")
    while not step() do end
    eq(Packs.byKey.g, "beta\t1", "only beta holds the key") eq(Packs.indexing, nil)
    Packs.reset()
end)
test("listed places are found by name and by source; sources by name", function()
    index()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { name = "Alpha Charts" }), '{"id":"1","name":"Corner Gas","x":100,"y":200,"cat":"fuel"}', '{"end":1}' } }, {}, {})
    local rows = Search.run("corner gas", 0, 0, 10, {})
    local found = nil
    for _, r in ipairs(rows) do if r.kind == "listed" then found = r end end
    eq(found and found.title, "Corner Gas") eq(found.x, 100)
    rows = Search.run("kind:listed source:alpha", 0, 0, 10, {}) eq(#rows, 1)
    rows = Search.run("kind:listed source:beta", 0, 0, 10, {}) eq(#rows, 0)
    rows = Search.run("kind:source charts", 0, 0, 10, {}) eq(rows[1] and rows[1].source, "alpha")
    Packs.reset()
end)

test("review: a pack changed in one character has another fingerprint", function()
    local a = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"ABCD","x":1,"y":1}', '{"end":1}' })
    local b = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"ABCE","x":1,"y":1}', '{"end":1}' })
    eq(a.sum ~= b.sum, true)
end)

-- The access ledger, schema and retention of a source (SRC-03) ------------------------------------------------------
local function keptOf(id)
    -- What Game keeps of a provider read well, as the rows the file would hold.
    local p = Packs.providers[id]
    local rows, encode = Packs.cacheRows(p)
    local out = {}
    for i, r in ipairs(rows) do out[i] = Json.decode(Json.encode(encode(r))) end
    return out
end
local DAY = 86400
local place = '{"id":"1","name":"Shop","x":7,"y":8}'
test("a manifest's schema, access statement and retention are checked, never guessed", function()
    local function parse(extra) return Packs.manifest(Json.decode(manifestLine("a", "la", 1, extra))) end
    local m = parse({ schema = 1, retention = 30 })
    eq(m.schema, 1) eq(m.retention, 30) eq(m.access, "owner-published test data")
    m = parse({}) eq(m.schema, 1, "no schema stated is the one this version reads") eq(m.retention, nil, "no retention stated is not zero") eq(Packs.keepDays(m), Packs.KEEP_DAYS)
    eq(Packs.keepDays(parse({ retention = 0 })), 0)
    eq(select(2, parse({ schema = 0 })), "schema") eq(select(2, parse({ schema = 1.5 })), "schema")
    eq(select(2, parse({ retention = -1 })), "retention") eq(select(2, parse({ retention = 4000 })), "retention") eq(select(2, parse({ access = "  " })), "access")
    eq(parse({ access = false }).access, nil, "an access statement may be left out")
end)
test("a source is refused for a schema this version cannot read, or without a basis for using its data", function()
    local function m(extra) return Packs.manifest(Json.decode(manifestLine("a", "la", 1, extra))) end
    eq(Packs.refuse(m({}), nil), nil)
    local state, why = Packs.refuse(m({ schema = Packs.SCHEMA + 1 }), nil)
    eq(state, "incompatible") assert(why:find("schema 2", 1, true), why)
    eq(Packs.refuse(m({ schema = Packs.SCHEMA + 1, access = false }), { approved = 5 }), "incompatible", "allowing a source does not make its data readable")
    state = Packs.refuse(m({ access = false }), nil) eq(state, "unapproved")
    eq(Packs.refuse(m({ access = false }), {}), "unapproved")
    eq(Packs.refuse(m({ access = false }), { approved = 123 }), nil, "allowed by the player")
    eq(Packs.refuse(m({ access = false }), { approved = "earlier" }), nil)
end)
test("a pack in a newer schema is not used, and the kept copy of its older one is", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { schema = 1 }), place, '{"end":1}' } }, {}, {})
    local kept = keptOf("alpha")
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { schema = 2 }), place, '{"end":1}' } }, { alpha = kept }, {})
    local p = Packs.providers.alpha
    eq(p.state, "stale") eq(p.from, "cache") eq(p.manifest.version, 1) assert(p.why:find("schema 2", 1, true), p.why)
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { schema = 2 }), place, '{"end":1}' } }, {}, {})
    p = Packs.providers.alpha
    eq(p.state, "incompatible") eq(p.cols, nil) eq(Packs.usable("alpha"), false) eq(#Packs.problems(), 1, "said among the sources not giving what they have")
end)
test("a source whose provider does not say how its data may be used waits for the player, and the choice is kept", function()
    local pack = { A = { manifestLine("alpha", "up-a", 1, { access = false }), place, '{"end":1}' } }
    loadPacks(pack, {}, {}, nil, { now = 1000, workshop = function() return 777 end })
    local p = Packs.providers.alpha
    eq(p.state, "unapproved") eq(p.cols, nil) eq(Packs.usable("alpha"), false)
    eq(Packs.ledger.alpha.approved, nil)
    -- The player allows it; it is read again with the choice and the ledger as saved.
    Packs.approve("alpha", 1500)
    local rows = Packs.settingsRows()
    local saved
    for _, r in ipairs(rows) do if r.id == "alpha" then saved = r end end
    eq(saved.approved, 1500) eq(saved.since, 1000) eq(saved.workshop, "777") eq(saved.mod, "A")
    eq(Packs.acceptSetting(saved), saved, "what is saved reads back as valid")
    loadPacks(pack, {}, rows, nil, { now = 2000 })
    eq(Packs.providers.alpha.state, "ok") eq(Packs.usable("alpha"), true)
    eq(Packs.ledger.alpha.since, 1000, "first seen stays first seen") eq(Packs.ledger.alpha.read, 2000, "last read moves") eq(Packs.ledger.alpha.firstVersion, 1)
end)
test("a source with no ledger and no access statement is not counted as allowed (the port has no allowance for use before a ledger)", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { access = false }), place, '{"end":1}' } }, {}, { { id = "alpha", mod = "A", version = 1 } }, nil, { now = 5000 })
    eq(Packs.providers.alpha.state, "unapproved") eq(Packs.ledger.alpha.approved, nil) eq(Packs.ledger.alpha.since, 5000)
    eq(Packs.acceptSetting({ id = "x", approved = "earlier" }), nil, "no such word is kept")
    eq(Packs.acceptSetting({ id = "x", approved = "later" }), nil) eq(Packs.acceptSetting({ id = 5 }), nil) eq(Packs.acceptSetting({ id = "x", schema = 0 }), nil)
    eq(Packs.acceptSetting({ id = "x", retention = 5000 }), nil) eq(Packs.acceptSetting({ first = "name", ids = { "a", 3 } }), nil)
    eq(Packs.acceptSetting({ first = "name", ids = { "a", "b" } }) ~= nil, true)
end)
test("a provider that allows no copy has none kept, and one that exists is not used and is emptied", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 0 }), place, '{"end":1}' } }, {}, {}, nil, { now = 100 })
    local p = Packs.providers.alpha
    eq(p.state, "ok") eq(p.save, nil, "nothing is written") eq(p.purge, nil)
    -- A copy from before the provider said so: not used while the pack is broken, and let go.
    local kept = keptOf("alpha")
    kept[1].retention = nil
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { retention = 0 }), place, '{"end":9}' } }, { alpha = kept }, {}, nil, { now = 100 })
    p = Packs.providers.alpha
    eq(p.purge, true) eq(p.state, "error", "the pack is broken and the copy may not be used") eq(p.cols, nil)
end)
test("a kept copy is let go once its pack has been away longer than the provider allows, the source and the choices stay", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 10 }), place, '{"end":1}' } }, {}, {}, nil, { now = 1000 })
    local kept = keptOf("alpha")
    eq(kept[1].retention, 10, "the copy carries the provider's retention")
    local rows = Packs.settingsRows()
    -- Ten days and a second later: past it. The pack is not installed any more.
    loadPacks({}, { alpha = kept }, rows, nil, { now = 1000 + 10 * DAY + 1 })
    local p = Packs.providers.alpha
    eq(p.state, "absent") eq(p.purge, true) eq(p.cols, nil) assert(p.why:find("dropped after 10 days", 1, true), p.why)
    eq(Packs.ledger.alpha.expired, 1000 + 10 * DAY + 1)
    -- On the tenth day exactly it is still kept.
    loadPacks({}, { alpha = kept }, rows, nil, { now = 1000 + 10 * DAY })
    eq(Packs.providers.alpha.purge, nil)
    -- With nothing stated the limit is the default; a copy kept before the ledger starts its clock at the ledger.
    loadPacks({ A = { manifestLine("beta", "up-b", 1), place, '{"end":1}' } }, {}, {}, nil, { now = 0 })
    local keptBeta = keptOf("beta")
    loadPacks({}, { beta = keptBeta }, { { id = "beta", mod = "A", version = 1 } }, nil, { now = 50 * DAY })
    eq(Packs.providers.beta.purge, nil, "a ledger that begins now has not run out")
    eq(Packs.ledger.beta.read, 50 * DAY)
    loadPacks({}, { beta = keptBeta }, { { id = "beta", mod = "A", version = 1, since = 0, read = 0 } }, nil, { now = Packs.KEEP_DAYS * DAY + 1 })
    eq(Packs.providers.beta.purge, true)
end)
test("the schema, access and retention a provider states are kept in the copy and in the ledger", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 3, { schema = 1, access = "own survey", retention = 45 }), place, '{"end":1}' } }, {}, {}, nil, { now = 9 })
    local l = Packs.ledger.alpha
    eq(l.access, "own survey") eq(l.schema, 1) eq(l.retention, 45) eq(l.since, 9) eq(l.read, 9)
    local m = Packs.manifest(keptOf("alpha")[1])
    eq(m.access, "own survey") eq(m.schema, 1) eq(m.retention, 45)
end)

test("a source whose copy was let go keeps its ledger and the player's choices, now and in later sessions", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 10 }), place, '{"end":1}' } }, {}, { { id = "alpha", mod = "A", off = true, since = 1000, read = 1000 } }, nil, { now = 1000 })
    local kept = keptOf("alpha")
    local rows = Packs.settingsRows()
    eq(rows[1].off, true)
    loadPacks({}, { alpha = kept }, rows, nil, { now = 1000 + 11 * DAY })
    eq(Packs.providers.alpha.purge, true)
    rows = Packs.settingsRows()
    local saved
    for _, r in ipairs(rows) do if r.id == "alpha" then saved = r end end
    assert(saved, "the row of the source is still saved")
    eq(saved.off, true, "turned off stays off") eq(saved.since, 1000) eq(saved.expired, 1000 + 11 * DAY) eq(saved.mod, "A") eq(Packs.acceptSetting(saved), saved)
    -- A later session: nothing kept, no pack. Still known, still off, still not forgotten.
    loadPacks({}, {}, rows, nil, { now = 1000 + 20 * DAY })
    rows = Packs.settingsRows()
    saved = nil
    for _, r in ipairs(rows) do if r.id == "alpha" then saved = r end end
    assert(saved and saved.off == true and saved.since == 1000, "kept across sessions")
    -- The pack comes back: its choices are as they were.
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { retention = 10 }), place, '{"end":1}' } }, {}, rows, nil, { now = 1000 + 30 * DAY })
    eq(Packs.settings.off.alpha, true) eq(Packs.ledger.alpha.since, 1000)
end)
test("a pack that is installed but cannot be read does not keep serving a copy past what the provider allows", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 10 }), place, '{"end":1}' } }, {}, {}, nil, { now = 1000 })
    local kept, rows = keptOf("alpha"), Packs.settingsRows()
    local broken = { A = { manifestLine("alpha", "up-a", 2, { retention = 10 }), place, '{"end":9}' } }
    loadPacks(broken, { alpha = kept }, rows, nil, { now = 1000 + 5 * DAY })
    eq(Packs.providers.alpha.state, "stale") eq(Packs.providers.alpha.cols ~= nil, true, "within the ten days the copy stands in")
    loadPacks(broken, { alpha = kept }, rows, nil, { now = 1000 + 11 * DAY })
    eq(Packs.providers.alpha.state, "error") eq(Packs.providers.alpha.cols, nil) eq(Packs.providers.alpha.purge, true, "past them it is not used and is emptied")
end)
test("what a source's pack stops saying is said: a copy that stands in for a pack with no access statement can still be allowed", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), place, '{"end":1}' } }, {}, {}, nil, { now = 1 })
    local kept = keptOf("alpha")
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { access = false }), place, '{"end":1}' } }, { alpha = kept }, {}, nil, { now = 2 })
    local p = Packs.providers.alpha
    eq(p.state, "stale") eq(p.refused, "unapproved", "the newer pack was refused, and the source says so")
end)

-- The packs through the game adapter: each mod's media/secondnature/pack.txt is read through the game's mod file reader, the copy
-- kept of it goes through Files (the core Store, two checked copies, under the world's key), and nothing is named after a survivor.
test("packs are read only from media/secondnature/pack.txt, kept through Files, and a damaged pack falls back to its kept copy", function()
    eq(Packs.FILE, "media/secondnature/pack.txt")
    local game = T.installGame()
    T.installUI()
    local Game = T.loadKeepingEnv("SecondNature/Map/Game")
    local Files = require "SecondNature/Map/Files"
    local Work = require "SecondNature/Core/Runtime/Work"
    local asked = {}
    local installed = { { "A" }, { "A" } }
    local pack = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Corner Gas","x":100,"y":200,"cat":"fuel"}', '{"end":1}' }
    getActivatedMods = function() return T.list({ "A", "SecondNature" }) end
    getModFileReader = function(mod, file) asked[#asked + 1] = mod .. ":" .. file return mod == "A" and lines(pack) or nil end
    getModInfoByID = function() return nil end
    getTimestamp = function() return 1000 end
    getCore = function() return { getVersion = function() return "42.22.2" end } end
    local world = getWorld
    getWorld = function() local w = world() w.getMap = function() return "Muldraugh, KY" end return w end
    local survivor = { getForname = function() return "Ada" end, getSurname = function() return "Quill" end }
    getSpecificPlayer = function() return { getPlayerNum = function() return 0 end, getDescriptor = function() return survivor end, getUsername = function() return "ada" end } end
    local function run()
        Work.finish(Game.packsJob(false))
        for _ = 1, 100 do Work.tick(10, 10) end
        eq(Work.busy(), false, "the saves have ended")
    end
    eq(Files.ready(), true)
    run()
    eq(asked[1], "A:media/secondnature/pack.txt", "the file of the mod, and only that file; the mod itself is not asked") eq(#asked, 1)
    eq(Packs.providers.alpha.state, "ok") eq(Packs.providers.alpha.from, "pack")
    eq(Files.exists("pack-alpha"), true, "the copy kept goes through Files")
    -- The pack is cut short the next time: the kept copy stands in for it.
    pack = { pack[1], pack[2] }
    run()
    eq(Packs.providers.alpha.state, "stale") eq(Packs.providers.alpha.from, "cache") eq(Packs.providers.alpha.cols.name[1], "Corner Gas")
    -- Every file written is the core's record of the world's key or under that key in the module's folder; a survivor is in the
    -- world (named Ada Quill) and none of the names holds hers.
    local names = {}
    for name in pairs(game.files) do names[#names + 1] = name end
    eq(#names > 0, true)
    for _, name in ipairs(names) do
        eq(string.find(name, "^SecondNature/ids/") ~= nil or string.find(name, "^SecondNature/sp%-[^/]+/map/") ~= nil, true, name)
        eq(string.find(name, "Ada", 1, true) == nil and string.find(name, "Quill", 1, true) == nil, true, name)
    end
    getActivatedMods, getModFileReader, getModInfoByID, getTimestamp, getWorld, getSpecificPlayer = nil, nil, nil, nil, world, nil
end)

T.finish()
