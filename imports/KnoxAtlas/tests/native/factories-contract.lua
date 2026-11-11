local Catalog = require "KnoxAtlas/Catalog"
local Query = require "KnoxAtlas/Query"
local Regex = require "KnoxAtlas/Regex"
local Routing = require "KnoxAtlas/Routing"
local Scheduler = require "KnoxAtlas/Scheduler"
local Storage = require "KnoxAtlas/Storage"

local function finish(job)
    for _ = 1, 2500 do
        local status = job.step(1)
        if status.done then return status.result, status.error end
    end
    error("native factory check exceeded its operation bound")
end

local catalog, catalogFailure = finish(Catalog.buildJob({{
    sourceId = "probe", signature = "v1", manifest = {evidence = "definition", applicability = "matched"},
    records = {{id = "probe:depot", kind = "building", name = "Depot", point = {x = 0, y = 0, z = 0, mapId = "world"}}},
}}))
assert(catalog and catalogFailure == nil and Catalog.count(catalog) == 1, "a single public source must publish one entity")
assert(Catalog.resolve(catalog,"probe:depot").name == "Depot", "catalog must retain the source name")
local rejectedCatalog, rejectedCatalogFailure = finish(Catalog.buildJob({{sourceId = false}}))
assert(rejectedCatalog == nil and rejectedCatalogFailure:find("invalid partition source ID", 1, true), "invalid source must fail without corrupting the engine")
local healthyCatalog, healthyCatalogFailure = finish(Catalog.buildJob({}))
assert(healthyCatalog and Catalog.count(healthyCatalog) == 0 and healthyCatalogFailure == nil, "failed sources must leave later catalog builds usable")

local ast, parseFailure = Query.parse("Depot")
assert(ast and parseFailure == nil, "plain text must parse")
local search, searchFailure = finish(Query.searchJob(catalog, ast))
assert(search and searchFailure == nil and search.total == 1 and search.rows[1].id == "probe:depot", "plain search must return the matching entity")
local malformed, malformedFailure = Query.parse("kind =")
assert(malformed == nil and type(malformedFailure) == "string", "malformed queries must report a parse failure on the main thread")
local regexAst, regexParseFailure = Query.parse("name MATCHES /^Dep.t$/")
assert(regexAst and regexParseFailure == nil, "query regex syntax must parse")
local regexSearch, regexSearchFailure = finish(Query.searchJob(catalog, regexAst))
assert(regexSearch and regexSearch.total == 1 and regexSearchFailure == nil, "nested query and regex workers must complete")

local pattern, patternFailure = Regex.compile("^Dep.t$", "")
assert(pattern and patternFailure == nil, "bounded regex must compile")
local matcher, matcherFailure = Regex.newMatcher(pattern, "Depot")
assert(matcher and matcherFailure == nil, "compiled regex must create a matcher")
local matched, matchFailure = finish(matcher)
assert(matched == true and matchFailure == nil, "regex matching must complete through yields")

local graph, graphFailure = finish(Routing.graphJob({{
    id = "probe-road", points = {{x = 0, y = 0, z = 0}, {x = 100, y = 0, z = 0}},
}}))
assert(graph and graphFailure == nil and #graph.nodeIds == 2 and #graph.edgeIds == 2, "a two-way straight road must have two nodes and two directed edges")
assert(graph.roadsById["probe-road"].length == 100, "a 100-tile straight road must retain its geometric length")
local plan, planFailure = Routing.newPlan({{id = "probe:destination", point = {x = 100, y = 0, z = 0}}},
    {mode = "fixed", point = {x = 0, y = 0, z = 0}}, {objective = "distance"}, {id = "native-probe"})
assert(plan and planFailure == nil, "one destination and a fixed origin must create a route plan")
local calculated, calculationFailure = finish(Routing.calculateJob(graph, plan, {suppressAlternatives = true}))
assert(calculated and calculated.feasible and calculated.distanceTiles == 100 and calculationFailure == nil, "straight-road routing must return the 100-tile route")
local optimized, optimizationFailure = finish(Routing.optimizeJob(graph, plan, {}))
assert(optimized and optimized.feasible and optimized.calculation.distanceTiles == 100 and optimizationFailure == nil, "one-stop optimization must retain the only route")
local invalidGraph, invalidGraphFailure = finish(Routing.graphJob({}, {spatialCellSize = -1}))
assert(invalidGraph == nil and invalidGraphFailure:find("Invalid spatial cell size", 1, true), "invalid road configuration must report a terminal failure")
local invalidRoad, invalidRoadFailure = finish(Routing.graphJob({{id = "bad-road", points = {{x = "bad", y = 0}, {x = 1, y = 0}}}}))
assert(invalidRoad == nil and invalidRoadFailure:find("Invalid road point", 1, true), "invalid road points must fail")
local healthyGraph, healthyGraphFailure = finish(Routing.graphJob({}))
assert(healthyGraph and #healthyGraph.edgeIds == 0 and healthyGraphFailure == nil, "failed roads must leave later graph builds usable")

local yielded = false
local scheduled = Scheduler.job("probe", 1, "probe-v1", function(checkpoint)
    checkpoint(0.5)
    yielded = true
    return tostring(42)
end)
local scheduledResult, scheduledFailure = finish(scheduled)
assert(yielded and scheduledResult == "42" and scheduledFailure == nil, "scheduled work must return a Java library result after yielding")

local files = {}
local store, storeFailure = Storage.new({
    read = function(path) return files[path], files[path] == nil and "missing" or nil end,
    write = function(path, text) files[path] = text; return true end,
}, {id = "native-probe", world = "world", generation = "generation", character = "character"})
assert(store and storeFailure == nil, "storage identity must initialize")
local saved, saveFailure = finish(store:saveJob("preferences", {schema = 1, label = "private"}))
assert(saved and saved.state == "saved" and saved.generation == 1 and saveFailure == nil, "first save must publish generation one")
local loaded, loadState = store:load("preferences")
assert(loaded and loaded.label == "private" and loadState.state == "loaded", "saved private data must round trip through the storage adapter")
local rejected, rejection = finish(store:saveJob("Bad Kind", {}))
assert(rejected == nil and rejection:find("invalid storage kind", 1, true), "invalid storage kind must fail without corrupting the engine")
local future, futureFailure = finish(store:saveJob("preferences", {schema = 2}))
assert(future == nil and futureFailure:find("future schema is read-only", 1, true), "future schema must fail before changing saved data")
local cycle = {}; cycle.self = cycle
local cyclicSave = store:saveJob("preferences", cycle)
local cyclicState = cyclicSave.step(1000)
assert(cyclicState.done and cyclicState.result == nil and cyclicState.error:find("cyclic stored data", 1, true), "cyclic storage must fail")
local repeated = cyclicSave.step(1)
assert(repeated.done and repeated.error == cyclicState.error, "failed storage must remain terminal")
local healthySave, healthySaveFailure = finish(store:saveJob("preferences", {schema = 1, label = "healthy"}))
assert(healthySave and healthySave.generation == 2 and healthySaveFailure == nil, "failed saves must release ownership for the next valid save")
return "PASS pure module factory contract"
