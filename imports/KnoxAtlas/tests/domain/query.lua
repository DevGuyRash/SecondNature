if package and debug then
    local source = debug.getinfo(1, "S").source:sub(2)
    local root = source:match("^(.*)/tests/domain/query%.lua$") or "."
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Query = require "KnoxAtlas/Query"
local Catalog = require "KnoxAtlas/Catalog"
local Regex = require "KnoxAtlas/Regex"
local passed, failures = 0, {}

local function equal(actual, expected, label)
    assert(actual == expected, (label or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function ids(actual, expected)
    local copy = {}
    for i = 1, #actual do copy[i] = actual[i] end
    table.sort(copy)
    local wanted = {}
    for i = 1, #expected do wanted[i] = expected[i] end
    table.sort(wanted)
    equal(table.concat(copy, "|"), table.concat(wanted, "|"), "matching IDs")
end

local function same(actual, expected, path)
    path = path or "AST"
    equal(type(actual), type(expected), path .. " type")
    if type(expected) ~= "table" then equal(actual, expected, path); return end
    for key, value in pairs(expected) do same(actual[key], value, path .. "." .. tostring(key)) end
    for key in pairs(actual) do assert(expected[key] ~= nil, path .. " has unexpected key " .. tostring(key)) end
end

local function run(job)
    for _ = 1, 200000 do
        local update = job.step(97)
        assert(not update.error, update.error)
        if update.done then return assert(update.result, "completed job must return a result") end
    end
    error("job did not finish within the test's operation allowance")
end

local function catalog(records, relations, coverage)
    local snapshot = run(Catalog.buildJob({{
        sourceId = "fixture", signature = "hand-written-fixture",
        manifest = {lineageId = "fixture", sourceClass = "local", evidence = "definition", applicability = "matched"},
        records = records, relations = relations or {}, coverage = coverage or {}
    }}))
    equal(#snapshot.ids, #records, "fixture entities retained")
    return snapshot
end

local function search(snapshot, expression, scope, limits)
    local ast, err = type(expression) == "table" and expression or Query.parse(expression)
    assert(ast, err)
    return run(Query.searchJob(snapshot, ast, scope, limits))
end

local function record(id, kind, name, properties, claims)
    return {id = id, kind = kind, name = name, aliases = {}, properties = properties or {}, claims = claims}
end

local function point(z, x, y)
    return {x = x or 10, y = y or 20, z = z, mapId = "fixture-map"}
end

local function claim(id, evidence, locationId, coordinates)
    return {id = id, evidence = evidence, applicability = "matched", locationId = locationId, point = coordinates}
end

local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1; print("PASS: " .. name)
    else failures[#failures + 1] = name .. ": " .. tostring(err); print("FAIL: " .. failures[#failures]) end
end

local arbitrary = {
    record("item:Addon.Ceramic", "item", "Ceramic compass", {canonicalId = "Addon.TrueNorth", displayNames = {fr = "Boussole bleue"}}),
    record("vehicle:Other.Sled", "vehicle", "Snow sled", {fuel = 0, units = {fuel = "l"}}),
    record("recipe:Weird.Make", "recipe", "Assemble a moon dial", {fuel = 5, units = {fuel = "l"}}),
    record("tool:Other.Gauge", "tool", "Caf\195\169 gauge", {fuel = {known = false}}),
    record("item:Unknown.Location", "item", "Unlocated astrolabe", {distance = 100}),
    record("waypoint:Private.Camp", "waypoint", "Private camp", {distance = 100, units = {distance = "m"}})
}
arbitrary[1].aliases = {"Needle of dawn", "northern finder"}
local names = catalog(arbitrary)

test("arbitrary entity kinds, aliases, localized names and canonical IDs remain searchable", function()
    ids(search(names, "needle dawn").entityIds, {"item:Addon.Ceramic"})
    ids(search(names, "boussole").entityIds, {"item:Addon.Ceramic"})
    ids(search(names, "truenorth").entityIds, {"item:Addon.Ceramic"})
    ids(search(names, "moon dial").entityIds, {"recipe:Weird.Make"})
    ids(search(names, "CAf\195\169").entityIds, {"tool:Other.Gauge"})
    ids(search(names, "caf\195\137").entityIds, {})
    ids(search(names, "kind IN (recipe, tool)").entityIds, {"recipe:Weird.Make", "tool:Other.Gauge"})
end)

test("definitions without location evidence remain findable", function()
    local result = search(names, "astrolabe")
    ids(result.entityIds, {"item:Unknown.Location"})
    equal(result.rows[1].point, nil)
    equal(#result.rows[1].locations, 0)
    equal(result.rows[1].requiresLocationChoice, false)
end)

test("NOT preserves unknown fuel instead of treating it as zero", function()
    local result = search(names, "NOT (fuel > 0 l)")
    ids(result.entityIds, {"vehicle:Other.Sled"})
    equal(result.unknown, 4)
    ids(search(names, "fuel IS UNKNOWN").entityIds,
        {"item:Addon.Ceramic", "tool:Other.Gauge", "item:Unknown.Location", "waypoint:Private.Camp"})
    ids(search(names, "fuel IS KNOWN").entityIds, {"vehicle:Other.Sled", "recipe:Weird.Make"})
    ids(search(names, "fuel > 0 l OR kind = item").entityIds,
        {"recipe:Weird.Make", "item:Addon.Ceramic", "item:Unknown.Location"})
    ids(search(names, "fuel > 0 l AND kind = item").entityIds, {})
end)

test("game days convert to 24 game hours and physical meters never imply tiles", function()
    local snapshot = catalog({
        record("memory:Recent", "remembered_item", "Recent", {observed = {age = 23}}),
        record("memory:Day", "remembered_item", "One day", {observed = {age = 24}}),
        record("memory:Older", "remembered_item", "Older", {observed = {age = 25}})
    })
    ids(search(snapshot, "observed.age = 1 game_day").entityIds, {"memory:Day"})
    ids(search(snapshot, "observed.age < 1 game_day").entityIds, {"memory:Recent"})
    local meters = search(names, "distance = 0.1 km")
    ids(meters.entityIds, {"waypoint:Private.Camp"})
    equal(meters.unknown, 5)
    ids(search(names, "distance = 100 tiles").entityIds, {"item:Unknown.Location"})
end)

test("observation ages use the supplied game clock", function()
    local seen = claim("claim:seen", "observation", nil, point(0))
    seen.observedGameHours = 72
    local snapshot = catalog({record("item:Seen", "item", "Seen", {}, {seen})})
    ids(search(snapshot, "observed.age = 1 game_day", {nowGameHours = 96}).entityIds, {"item:Seen"})
    equal(search(snapshot, "NOT (observed.age > 0 game_hours)", {nowGameHours = 60}).unknown, 1)
end)

test("typed nested AST round-trips through the public formatter and parser", function()
    local ast = {type = "and", children = {
        {type = "or", children = {
            {type = "predicate", field = "kind", op = "in", values = {{type = "string", value = "item"}, {type = "string", value = "vehicle"}}},
            {type = "text", value = "blue compass", phrase = true}
        }},
        {type = "not", child = {type = "predicate", field = "fuel", op = "unknown"}},
        {type = "group", mode = "all", within = "building", children = {
            {type = "predicate", field = "weight", op = "<=", value = {type = "number", value = 2.5, unit = "kg"}},
            {type = "predicate", field = "enabled", op = "=", value = {type = "boolean", value = false}},
            {type = "predicate", field = "name", op = "matches", value = {type = "string", value = "a[0-9]+"}, flags = "i"}
        }}
    }}
    local text, formatError = Query.format(ast)
    assert(text, formatError)
    local parsed, parseError = Query.parse(text)
    assert(parsed, parseError)
    same(parsed, ast)
    equal(Query.format(parsed), text)
    for _, example in ipairs({
        {"NOT fuel = 0 l OR fuel = 5 l AND kind = recipe", {"recipe:Weird.Make"}},
        {"TEXT(\"needle dawn\") AND kind = item", {"item:Addon.Ceramic"}},
        {"name MATCHES /[a-z]+/i", {"item:Addon.Ceramic", "vehicle:Other.Sled", "recipe:Weird.Make", "tool:Other.Gauge", "item:Unknown.Location", "waypoint:Private.Camp"}}
    }) do
        local original = assert(Query.parse(example[1]))
        local restored = assert(Query.parse(assert(Query.format(original))))
        same(restored, original)
        ids(search(names, restored).entityIds, example[2])
    end
end)

local grouped = catalog({
    record("building:Split", "building", "Split building"),
    record("building:Together", "building", "Together building"),
    record("building:OnlyA", "building", "Only A building"),
    record("container:Left", "container", "Left", {buildingId = "building:Split"}),
    record("container:Right", "container", "Right", {buildingId = "building:Split"}),
    record("container:Both", "container", "Both", {buildingId = "building:Together"}),
    record("container:Last", "container", "Last", {buildingId = "building:OnlyA"}),
    record("item:A1", "item", "Apple", {containerId = "container:Left"}),
    record("item:B1", "item", "Banana", {containerId = "container:Right"}),
    record("item:A2", "item", "Apple"), record("item:B2", "item", "Banana"),
    record("item:A3", "item", "Apple", {containerId = "container:Last"})
}, {
    {id = "relation:A2", from = "item:A2", to = "container:Both", kind = "in_container", claim = claim("relation:A2:claim", "observation")},
    {id = "relation:B2", from = "container:Both", to = "item:B2", kind = "contains", claim = claim("relation:B2:claim", "observation")}
})

test("AND uses one entity while ALL WITHIN building may use separate containers", function()
    ids(search(grouped, 'name = "Apple" AND name = "Banana"').entityIds, {})
    ids(search(grouped, 'ALL(name = "Apple", name = "Banana") WITHIN container').entityIds, {"container:Both"})
    ids(search(grouped, 'ALL(name = "Apple", name = "Banana") WITHIN building').entityIds,
        {"building:Split", "building:Together"})
    ids(search(grouped, 'ANY(name = "Banana") WITHIN building').entityIds,
        {"building:Split", "building:Together"})
    ids(search(grouped, 'ALL(id = "item:A1", id = "item:B1") WITHIN building').entityIds, {"building:Split"})
    ids(search(grouped, 'ALL(id = "item:A1", id = "item:B1") WITHIN container').entityIds, {})
end)

test("possible source membership never inherits observation evidence from its parent", function()
    local seen = claim("claim:container-seen", "observation", nil, point(0))
    seen.observedGameHours = 10
    local possible = catalog({
        record("container:Observed", "container", "Observed container", {}, {seen}),
        record("item:Possible", "item", "Possible item", {}, {claim("claim:possible", "possible_source", "container:Observed")})
    })
    ids(search(possible, 'ALL(id = "item:Possible" AND evidence = observation) WITHIN container').entityIds, {})
    local result = search(possible, 'ALL(id = "item:Possible" AND evidence = possible_source) WITHIN container')
    ids(result.entityIds, {"container:Observed"})
    local memberProof = result.rows[1].matchedBy[1]
    equal(memberProof.entityId, "item:Possible")
    equal(memberProof.evidence[1].evidence, "possible_source")
end)

test("multiple floors require a location choice instead of a synthetic point", function()
    local snapshot = catalog({record("fixture:TwoFloors", "fixture", "Two floors", {}, {
        claim("claim:ground", "placement", nil, point(0)), claim("claim:upstairs", "placement", nil, point(1))
    })})
    local result = search(snapshot, "two floors")
    ids(result.entityIds, {"fixture:TwoFloors"})
    equal(result.rows[1].point, nil)
    equal(result.rows[1].requiresLocationChoice, true)
    equal(#result.rows[1].locations, 2)
    ids(search(snapshot, "floor = 1").entityIds, {"fixture:TwoFloors"})
    equal(search(snapshot, "x = 10").unknown, 1)
end)

test("display caps preserve complete matching IDs and selection caps disclose truncation", function()
    local result = search(names, "", nil, {maxResults = 2})
    equal(#result.rows, 2)
    equal(result.total, 6)
    ids(result.entityIds, {"item:Addon.Ceramic", "vehicle:Other.Sled", "recipe:Weird.Make", "tool:Other.Gauge", "item:Unknown.Location", "waypoint:Private.Camp"})
    equal(result.countExact, true)
    equal(result.selectionComplete, true)
    equal(result.partial, true)
    local capped = search(names, "", nil, {maxMatches = 2})
    equal(capped.total, 6)
    equal(#capped.entityIds, 2)
    equal(capped.selectionComplete, false)
    equal(capped.selectionTruncated, true)
end)

test("candidate and operation limits return partial resumable work", function()
    local capped = search(names, "", nil, {maxCandidates = 2})
    equal(capped.examined, 2)
    equal(capped.total, 2)
    equal(capped.partial, true)
    equal(capped.countExact, false)
    equal(capped.selectionComplete, false)
    equal(capped.resume.startIndex, 3)
    local limited = search(names, "", nil, {maxOps = 2})
    equal(limited.partial, true)
    equal(limited.countExact, false)
    equal(limited.selectionComplete, false)
    assert(limited.resume, "operation-limited work must disclose its cursor")
end)

test("field and regex limits report unknown partial results instead of false negatives", function()
    local snapshot = catalog({record("item:Long", "item", "abcdefghijklmnop")})
    local fieldLimited = search(snapshot, 'name = "abcdefghijklmnop"', nil, {maxFieldBytes = 4})
    equal(fieldLimited.total, 0)
    equal(fieldLimited.unknown, 1)
    equal(fieldLimited.partial, true)
    assert(#fieldLimited.reasons > 0)
    local regexLimited = search(snapshot, "name MATCHES /./", nil, {regex = {maxInput = 4}})
    equal(regexLimited.total, 0)
    equal(regexLimited.unknown, 1)
    equal(regexLimited.partial, true)
    assert(#regexLimited.reasons > 0)
end)

test("cancellation preserves an honest incomplete result", function()
    local job = Query.searchJob(names, assert(Query.parse("")))
    local first = job.step(1)
    equal(first.done, false)
    job.cancel()
    local update = job.step(1)
    equal(update.done, true)
    equal(update.result.canceled, true)
    equal(update.result.pending, false)
    equal(update.result.countExact, false)
    equal(update.result.selectionComplete, false)
    equal(update.result.partial, true)
end)

test("partial catalog coverage and partial indexes cannot fabricate complete matches", function()
    local snapshot = catalog({record("item:A", "item", "A"), record("vehicle:B", "vehicle", "B")}, nil, {partial = true})
    snapshot.postings = {partial = true, facets = {kind = {item = {"item:A"}}}, tokens = {}}
    local result = search(snapshot, "kind = vehicle")
    ids(result.entityIds, {"vehicle:B"})
    equal(result.partial, true)
    equal(result.countExact, true)
    local localized = catalog({record("item:Translated", "item", "English", {displayNames = {fr = "Boussole"}})})
    localized.postings.tokens = {}
    ids(search(localized, "Boussole").entityIds, {"item:Translated"})
end)

test("search scope and AST boundary failures return errors", function()
    for _, expression in ipairs({"fuel >", "name MATCHES /(a)\\1/", string.rep("a", 8193), string.rep("NOT ", 70) .. "kind = item"}) do
        local ast, err = Query.parse(expression)
        equal(ast, nil)
        assert(type(err) == "string" and #err > 0)
    end
    local cyclic = {type = "not"}
    cyclic.child = cyclic
    equal(Query.format(cyclic), nil)
    local bad = Query.searchJob(names, assert(Query.parse("")), {area = {radius = 1}}).step(1)
    equal(bad.done, true)
    assert(bad.error and not bad.result)
end)

test("regex byte semantics, cancellation and limits remain explicit", function()
    local utf8 = "\195\169"
    equal(Regex.match(assert(Regex.compile("^.$")), utf8), false)
    equal(Regex.match(assert(Regex.compile("^..$")), utf8), true)
    equal(Regex.match(assert(Regex.compile("^" .. utf8 .. "$", "i")), "\195\137"), false)
    equal(Regex.match(assert(Regex.compile("^a$", "i")), "A"), true)
    local limited = assert(Regex.compile("a", "", {maxInput = 1}))
    local matched, errorText = Regex.match(limited, "aa")
    equal(matched, nil)
    assert(errorText)
    local matcher = assert(Regex.newMatcher(assert(Regex.compile("(a|aa)*b")), string.rep("a", 100)))
    equal(matcher.step(1).done, false)
    matcher.cancel()
    assert(matcher.step(1).error)
    local exhausted, budgetError = Regex.match(assert(Regex.compile("a")), "a", 1)
    equal(exhausted, nil)
    assert(budgetError)
    for _, pattern in ipairs({"(a)\\1", "(?=a)", "(?<=a)b", "\\p{L}", "[z-a]", "a{129}", "a**"}) do
        local program, err = Regex.compile(pattern)
        equal(program, nil, pattern)
        assert(err)
    end
    equal(Regex.compile("a", "g"), nil)
    equal(Regex.compile("a", "ii"), nil)
    equal(Regex.compile("aa", "", {maxPattern = 1}), nil)
end)

print(string.format("Lua 5.1 domain checks: %d passed, %d failed. Native Kahlua and real-game behavior are separate checks.", passed, #failures))
if #failures > 0 then os.exit(1) end
