local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local App = require "KnoxAtlas/App"
local Catalog = require "KnoxAtlas/Catalog"
local Composition = require "KnoxAtlas/CatalogComposition"
local Ids = require "KnoxAtlas/RecordIds"
local Json = require "KnoxAtlas/Json"
local Memory = require "KnoxAtlas/Memory"
local Query = require "KnoxAtlas/Query"
local Scheduler = require "KnoxAtlas/Scheduler"
local Storage = require "KnoxAtlas/Storage"
local kinds = {memory_container=true, remembered_item=true, memory_visit=true}
local passed = 0

local function equal(actual, expected, label)
    local a, b = assert(Json.encode(actual)), assert(Json.encode(expected))
    assert(a == b, label .. " expected " .. b .. ", got " .. a)
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end

local function test(name, run)
    run()
    passed = passed + 1
    print("PASS " .. name)
end

local function finish(job, budget)
    for _=1,200000 do
        local update = job.step(budget or 97)
        assert(not update.error, update.error)
        if update.done then return assert(update.result) end
    end
    error("Memory scope job exceeded its finite work bound")
end

local function record(id, kind, name, properties, point)
    return {id=id, kind=kind, name=name or id, aliases={}, properties=properties or {}, point=point,
        claims={{id=id .. ":claim", evidence="observation", applicability="matched", certainty="observed"}}}
end

local function build(records, label, source, relations)
    return finish(Catalog.buildJob({{sourceId=label or "fixture", signature=label or "fixture",
        manifest={lineageId="memory-scope-fixture", sourceClass="local", evidence="observation", applicability="matched"},
        records=records, recordSource=source, relations=relations or {}, coverage={}}}))
end

local function visible(entity) return kinds[entity.kind] == true end

local function search(catalog, text, hint, extra)
    local options = {includeEntity=visible, candidateKinds=hint, basicRows=true, deferDetails=true, maxResults=100}
    for key, value in pairs(extra or {}) do options[key] = value end
    return finish(Query.searchJob(catalog, assert(Query.parse(text or "")), {kind="entity"}, options))
end

local function ids(result)
    local values = {}
    for id in Ids.each(Query.ids(result)) do values[#values+1] = id end
    return values
end

local function clearReaders(catalog)
    for _, owner in ipairs(catalog.recordSources or {}) do owner.readerCache = {values={}, count=0} end
end

local function countedSource(records, signature)
    local names, lookup = {}, {}
    for index, value in ipairs(records) do names[index], lookup[value.id] = value.id, index end
    local counts = {active=false, resolves=0, visits=0, unique={}}
    local source = assert(Catalog.recordSource({kind="memory-scope-synthetic", signature=signature, count=#records,
        storage={ids=names, records=records, lookup=lookup},
        idAt=function(index)
            if counts.active then counts.visits=counts.visits+1; counts.unique[names[index]]=true end
            return names[index]
        end,
        indexOf=function(id) return lookup[id] end,
        resolve=function(id)
            if counts.active then counts.resolves=counts.resolves+1 end
            return records[lookup[id]]
        end}))
    function counts:reset(catalog)
        clearReaders(catalog)
        self.resolves, self.visits, self.unique, self.active = 0, 0, {}, true
    end
    return source, counts
end

local point = {x=10, y=20, z=0, mapId="memory-scope-fixture"}
local fixtures = {
    record("fixture:a_public", "item", "Public Apple", {containerId="fixture:d_container"}),
    record("fixture:b_building", "building", "Public building", {}, point),
    record("fixture:c_room", "room", "Public room", {buildingId="fixture:b_building"}),
    record("fixture:d_container", "memory_container", "Counter", {roomId="fixture:c_room", buildingId="fixture:b_building"}),
    record("fixture:e_item", "remembered_item", "Apple", {containerId="fixture:d_container", count=1}),
    record("fixture:f_visit", "memory_visit", "Visit", {}, point),
    record("fixture:g_waypoint", "waypoint", "Waypoint", {}, point)
}
local expected = {"fixture:d_container", "fixture:e_item", "fixture:f_visit"}
local base = build(fixtures, nil, nil,
    {{id="fixture:possible-building", from="fixture:d_container", to="fixture:b_building", kind="possible_source"}})

test("kind declaration preserves literal answers, UNKNOWN, AST, text and proof", function()
    local cases = {
        {text="", want=expected, unknown=0},
        {text="Apple", want={"fixture:e_item"}, unknown=0},
        {text="NOT kind = remembered_item", want={"fixture:d_container", "fixture:f_visit"}, unknown=0},
        {text="kind = memory_container OR kind = waypoint", want={"fixture:d_container"}, unknown=0},
        {text="missing = 1", want={}, unknown=3},
        {text="NOT missing = 1", want={}, unknown=3},
        {text="missing IS UNKNOWN", want=expected, unknown=0},
        {text="ALL_OF(id = fixture:e_item) WITHIN container", want={"fixture:d_container"}, unknown=0},
        {text="ALL_OF(id = fixture:e_item, id = fixture:a_public) WITHIN container", want={}, unknown=0}
    }
    for _, case in ipairs(cases) do
        local result, ordinary = search(base, case.text, kinds), search(base, case.text)
        equal(ids(result), case.want, case.text .. " literal IDs")
        equal(result.unknown, case.unknown, case.text .. " literal UNKNOWN")
        equal(result.rows, ordinary.rows, case.text .. " rows and proof from ordinary public search")
        equal(result.queryAst, ordinary.queryAst, case.text .. " original AST")
        equal(result.queryText, ordinary.queryText, case.text .. " original formatted expression")
        equal(result.facets, ordinary.facets, case.text .. " facets")
    end
    local result = search(base, "")
    equal(result.queryAst, {type="text", value=""}, "literal blank AST")
    equal(result.queryText, 'TEXT("")', "original blank formatter golden")
    local grouped = search(base, "ALL_OF(id = fixture:e_item) WITHIN container", kinds)
    equal(grouped.outputKind, "container", "group infers its requested output")
    equal(grouped.queryAst, {type="group", mode="all", within="container",
        children={{type="predicate", field="id", op="=", value={type="string", value="fixture:e_item"}}}},
        "original grouped AST golden")
    equal(grouped.queryText, 'ALL(id = "fixture:e_item") WITHIN container', "original grouped text golden")
    equal(grouped.rows[1].matchedBy, {{claimIds={"fixture:e_item:claim"}, entityId="fixture:e_item", field="id",
        groupId="fixture:d_container", joinEvidence={}, operator="=", value={type="string", value="fixture:e_item"},
        evidence={{applicability="matched", certainty="observed", conditions={}, evidence="observation",
            id="fixture:e_item:claim", lineageId="memory-scope-fixture", sourceId="fixture"}}}},
        "original grouped member proof golden")
end)

test("complete kind postings reject payloads and incomplete postings scan", function()
    local variants = {
        {name="complete", mutate=function() end, examined=3},
        {name="absent", mutate=function(s) s.postings=nil end, examined=7},
        {name="partial", mutate=function(s) s.postings.partial=true end, examined=7},
        {name="missing facet", mutate=function(s) s.postings.facets.kind=nil end, examined=7},
        {name="partial layer", mutate=function(s)
            s.postings.facetLayers={{facets=s.postings.facets, idSource=s.idSource, offset=0},
                {facets={}, idSource=Ids.array({}), partial=true}}
        end, examined=7},
        {name="nonempty missing layer", mutate=function(s)
            s.postings.facetLayers={{facets=s.postings.facets, idSource=s.idSource, offset=0},
                {facets={}, idSource=Ids.array({"fixture:a_public"})}}
        end, examined=7}
    }
    for _, variant in ipairs(variants) do
        local snapshot = {}
        for key, value in pairs(base) do snapshot[key] = value end
        snapshot.postings = copy(base.postings)
        variant.mutate(snapshot)
        local result = search(snapshot, "", kinds)
        equal(ids(result), expected, variant.name .. " IDs")
        equal(result.examined, variant.examined, variant.name .. " root resolutions")
    end
    local empty = search(base, "", {}, {includeEntity=function() return false end})
    equal(ids(empty), {}, "empty declaration rejects every root")
    assert(empty.examined == 0 and empty.countExact and empty.selectionComplete)
    equal(search(base, "").examined, 7, "nil declaration retains ordinary scan")
    equal(search(build({fixtures[1], fixtures[2]}), "", kinds).examined, 0,
        "complete absent allowed bucket proves empty")
end)

test("composed offsets and duplicate kinds retain one merged root", function()
    local public = build({fixtures[1], fixtures[2], fixtures[3]}, "public")
    local private = build({fixtures[4], fixtures[5], fixtures[6], fixtures[7]}, "private")
    local composed = assert(finish(Composition.job(private, public, {metadataMiB=64})).catalog)
    for _, offset in ipairs({false, 3}) do
        local snapshot = {}
        for key, value in pairs(composed) do snapshot[key] = value end
        snapshot.postings = copy(composed.postings)
        if offset then snapshot.postings.facetLayers[2].offset = offset end
        snapshot.postings.facetLayers[3] = copy(snapshot.postings.facetLayers[2])
        local result = search(snapshot, "", kinds)
        equal(ids(result), expected, "layer offsets and duplicate posting IDs")
        equal(result.examined, 3, "merged root is resolved once")
    end
    local duplicatePublic = build({fixtures[1], fixtures[2], fixtures[3], record("fixture:d_container", "item")}, "public")
    local duplicate = assert(finish(Composition.job(private, duplicatePublic, {metadataMiB=64})).catalog)
    equal(Catalog.resolve(duplicate, "fixture:d_container").kind, "memory_container", "private merged kind")
    local result = search(duplicate, "", kinds)
    equal(ids(result), expected, "different kinds sharing an ID retain the merged private root")
    equal(result.examined, 3, "duplicate kinds retain one root")
end)

test("deferred pages preserve denied versus unseen visibility and old snapshots", function()
    local blank = search(base, "", kinds, {maxResults=1})
    assert(Ids.has(blank._context.visibility.seen, "fixture:b_building"))
    assert(not Ids.has(blank._context.visibility.allowed, "fixture:b_building"))
    local narrowed = search(base, "id = fixture:d_container", kinds)
    assert(not Ids.has(narrowed._context.visibility.seen, "fixture:b_building"))
    local denied = finish(blank._pageFactory(nil, {"fixture:d_container"}, false))
    local unseen = finish(narrowed._pageFactory(nil, {"fixture:d_container"}, false))
    assert(denied.rows[1].locationsComplete, "captured denial keeps its known absence")
    assert(not unseen.rows[1].locationsComplete and unseen.partial, "uncaptured ancestor remains unknown")
    local prepared = finish(narrowed._pageFactory(nil, {"fixture:d_container"}, false,
        {includeEntity=visible, window={label="Memory"}}))
    equal(prepared.rows[1].visibilityBasis, "preparation_time", "later visibility is labelled")
    local replacement = build({record("fixture:replacement", "memory_visit")}, "replacement")
    equal(ids(search(replacement, "", kinds)), {"fixture:replacement"}, "replacement source IDs")
    for page, id in ipairs(expected) do
        local result = finish(blank._pageFactory(page, nil, true))
        equal(ids(result), {id}, "retained old page " .. page)
    end
end)

test("hint mutation, explicit selection, cancellation and continuation remain honest", function()
    local hint = copy(kinds)
    local options = {candidateKinds=hint, includeEntity=visible, basicRows=true, deferDetails=true}
    local job = Query.searchJob(base, assert(Query.parse("")), {kind="entity"}, options)
    hint.memory_container, hint.remembered_item, hint.memory_visit, hint.item = nil, nil, nil, true
    options.candidateKinds = {item=true}
    local result = finish(job, 1)
    equal(ids(result), expected, "job owns the declaration captured at creation")
    assert(result._context.options.candidateKinds == nil, "retained page options release execution hint")
    equal(ids(finish(result._pageFactory(1, nil, true))), expected, "page survives caller mutation")
    local selected = search(base, "", kinds, {selectionIds={"fixture:a_public", "fixture:d_container"}})
    equal(ids(selected), {"fixture:d_container"}, "selection still applies actual visibility")
    equal(selected.examined, 2, "explicit selection bypasses the declaration")
    for _, steps in ipairs({0, 8}) do
        local pending = Query.searchJob(base, assert(Query.parse("")), {kind="entity"},
            {candidateKinds=kinds, includeEntity=visible, basicRows=true, deferDetails=true})
        for _=1,steps do assert(not pending.step(1).done) end
        pending.cancel()
        local canceled = finish(pending, 1)
        assert(canceled.canceled and canceled.partial and not canceled.countExact and not canceled.selectionComplete)
    end
    local limited = search(base, "", kinds, {maxCandidates=1})
    equal(ids(limited), {"fixture:d_container"}, "candidate limit counts eligible roots")
    assert(not limited.countExact and not limited.selectionComplete and limited.resume.startIndex == 5)
    equal(ids(search(base, "", kinds, {startIndex=limited.resume.startIndex})),
        {"fixture:e_item", "fixture:f_visit"}, "continuation uses original positions")
end)

test("actual public resolver counts leave text and group dependencies available", function()
    local records = {fixtures[1], fixtures[2], fixtures[3], record("fixture:z_unrelated", "item", "Other")}
    local source, counts = countedSource(records, "dependency-fixture")
    local public = build({}, "public", source)
    local private = build({fixtures[4], fixtures[5], fixtures[6], fixtures[7]}, "private")
    local catalog = assert(finish(Composition.job(private, public, {metadataMiB=64})).catalog)
    for _, case in ipairs({
        {text="", want=expected, ordinary=4, hinted=0},
        {text="Apple", want={"fixture:e_item"}, ordinary=1, hinted=1},
        {text="ALL_OF(id = fixture:e_item, id = fixture:a_public) WITHIN container", want={}, ordinary=3, hinted=3}
    }) do
        for _, mode in ipairs({"ordinary", "hinted"}) do
            counts:reset(catalog)
            local result = search(catalog, case.text, mode == "hinted" and kinds or nil)
            counts.active = false
            equal(ids(result), case.want, case.text .. " " .. mode .. " dependency IDs")
            equal(counts.resolves, case[mode], case.text .. " " .. mode .. " actual public payload reads")
        end
    end
end)

test("public App Memory dispatch, mode replacement and source epochs", function()
    local identity = {id="memory-scope-profile", world="memory-scope-world", generation="fixture-generation",
        character="fixture-character", maps="memory-scope-fixture", mods="fixture-mods", rules="fixture-rules", identityQuality="verified"}
    local files = {}
    local storage = assert(Storage.new({read=function(path) return files[path], files[path] == nil and "not_found" or nil end,
        write=function(path, value) files[path]=value; return true end,
        remove=function(path) files[path]=nil; return true end}, identity))
    local memory = Memory.new()
    assert(memory:accept({visible=true, scopeId=identity.id, locator={id="synthetic-crate", x=10, y=20, z=0,
        mapId="memory-scope-fixture", objectIndex=1, containerIndex=0, objectType="crate", sprite="fixture-crate",
        generation="fixture-generation", replacementToken="fixture-original"}, identityQuality="verified", origin="natural",
        containerClass="crate", gameHours=1, sessionMs=1000, sessionId="fixture-session", inspectionId="fixture-inspection",
        sync="verified", settled=true, counts={["Fixture.Apple"]=1}, countSemanticsVerified=true}).changed)
    assert(memory:observeVisit(point, {scopeId=identity.id, gameHours=1, sessionMs=1000}).changed)
    finish(storage:saveJob("memory", {schema=2, kind="knoxatlas_memory", state=memory:serialize()}))
    finish(storage:saveJob("waypoints", {schema=1, records={record("fixture:private-waypoint", "waypoint", "Private waypoint", {}, point)}}))
    local records = {}
    for index=1,1024 do records[index] = record("synthetic-public:" .. index, "item", "Public " .. index) end
    local source, counts = countedSource(records, "public-1024")
    local bridge = {mods={}, build="fixture", sessionMs=0, wallMs=100000, gameHours=1, mapRevision=0, version="public-1024", source=source}
    function bridge:scope() return copy(identity) end
    function bridge:clock() return {sessionMs=self.sessionMs, wallMs=self.wallMs, gameHours=self.gameHours} end
    function bridge:wallNow() return self.wallMs end
    function bridge:advance() self.sessionMs=self.sessionMs+50; self.wallMs=self.wallMs+50 end
    function bridge:capabilities() return {} end
    function bridge:telemetry() return nil end
    function bridge:inventoryObservation() return {events={}} end
    function bridge:takeInspectionEvents() return {} end
    function bridge:endInspection() end
    function bridge:releaseInspectionBindings() end
    function bridge:rules() return {signature=identity.rules} end
    function bridge:isExplored() return true end
    function bridge:explorationGrid() return 1, "synthetic" end
    function bridge:readModFile() return nil, "not_found" end
    function bridge:catalogJob()
        local version, captured = self.version, self.source
        return Scheduler.job("local-catalog", 5, version, function(pulse)
            pulse()
            return {sourceId="local_game", signature=version, recordSource=captured, records={}, relations={}, coverage={},
                manifest={providerId="local_game", lineageId="memory-scope-public", sourceClass="local", enabled=true}}
        end)
    end
    function bridge:shutdown() end
    local app = App.new(bridge, storage)
    local function action(value) assert(app:dispatch(value)) end
    local function settle()
        for _=1,30000 do
            app:tick()
            local view = app:view()
            if not view.results.pending and #view.diagnostics.jobs.queued == 0 then return view end
        end
        error("Memory scope App exceeded its finite tick bound")
    end
    local function memoryRows()
        equal(app.results.total, 3, "one visit, one container and one item")
        equal(app.results.queryAst, {type="text", value=""}, "App preserves the user's blank AST")
        equal(app.results.queryText, 'TEXT("")', "App preserves the original formatted blank expression")
        equal(app.queryText, "", "App preserves the user's input")
        local actual = {}
        for _, row in ipairs(app:view().memory.rows) do
            assert(row.kind ~= "waypoint", "Memory excludes private waypoints")
            actual[#actual+1] = row.kind
            if row.kind == "remembered_item" then
                equal(row.entity.properties.itemId, "Fixture.Apple", "synthetic saved item")
                equal(row.entity.properties.count, 1, "synthetic saved count")
            end
        end
        table.sort(actual)
        equal(actual, {"memory_container", "memory_visit", "remembered_item"}, "Memory kind contract")
    end
    action({type="setMode", mode="Memory"})
    action({type="query", text="", scope={kind="entity"}})
    settle(); memoryRows()
    counts:reset(app.catalog)
    equal(ids(search(app.catalog, "")), ids(app.results), "ordinary Query controls the same Memory answer")
    counts.active = false
    equal(counts.resolves, 1024, "ordinary blank Query actually reads every public payload")
    counts:reset(app.catalog)
    action({type="query", text="", scope={kind="entity"}})
    settle(); counts.active=false; memoryRows()
    equal(counts.resolves, 0, "blank App Memory dispatch avoids public payload reads")
    equal(counts.visits, 1024, "public ID enumeration remains")
    local unique = 0
    for _ in pairs(counts.unique) do unique=unique+1 end
    equal(unique, 1024, "every public ID remains visited")
    local retained, originalIds = app.results, ids(app.results)
    action({type="setMode", mode="Explore"}); settle()
    equal(app.results.total, 1028, "Explore retains public records and private waypoint")
    action({type="setMode", mode="Memory"}); app:tick()
    action({type="query", text="kind = item", scope={kind="entity"}}); app:tick()
    action({type="query", text="", scope={kind="entity"}}); settle(); memoryRows()
    equal(ids(app.results), originalIds, "stale query cannot replace the latest blank query")
    local nextRecords = {}
    for index, value in ipairs(records) do nextRecords[index]=value end
    nextRecords[1025] = record("synthetic-public:replacement", "item", "Replacement")
    bridge.source = countedSource(nextRecords, "public-1025")
    bridge.version, bridge.mapRevision = "public-1025", 1
    local previousSignature = app.catalog.signature
    action({type="rebuildLocal"})
    action({type="setMode", mode="Explore"}); app:tick()
    action({type="setMode", mode="Memory"}); settle(); memoryRows()
    assert(app.catalog.signature ~= previousSignature, "source replacement publishes a distinct catalog")
    equal(app.results.catalogSignature, app.catalog.signature, "stale source query cannot publish")
    equal(ids(finish(retained._pageFactory(1, nil, true))), originalIds, "old App page retains its catalog")
    action({type="setMode", mode="Explore"}); settle()
    equal(app.results.total, 1029, "Explore observes replacement source")
    action({type="setMode", mode="Memory"}); settle(); memoryRows()
    app:shutdown()
end)

print("Memory scope checks passed: " .. passed)
