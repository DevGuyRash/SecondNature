local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Json = require "KnoxAtlas/Json"
local Storage = require "KnoxAtlas/Storage"
local Catalog = require "KnoxAtlas/Catalog"
local Settings = require "KnoxAtlas/Settings"
local Text = require "KnoxAtlas/Text"
local passed, failed = 0, 0

local function equal(actual, expected, message)
    assert(actual == expected, (message or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function test(name, run)
    local ok, err = pcall(run)
    if ok then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end

local function finish(job)
    for _=1, 100000 do
        local status = job.step(128)
        if status.done then return status end
    end
    error("job did not terminate within the fixture work limit")
end

local function completed(job)
    local status = finish(job)
    assert(not status.error, tostring(status.error))
    assert(status.result ~= nil, "completed job returned no result")
    return status.result
end

local function fixtureIO()
    local fixture = {files={}, writes={}, writeCount=0}
    fixture.api = {
        read=function(path, maximum)
            local bytes = fixture.files[path]
            if bytes == nil then return nil, "not_found" end
            assert(type(bytes) == "string", "fixture IO only stores text")
            return bytes
        end,
        write=function(path, bytes)
            assert(type(bytes) == "string", "fixture IO only accepts text")
            if fixture.failAfter and fixture.writeCount >= fixture.failAfter then return nil, "fixture disk interruption" end
            fixture.writeCount = fixture.writeCount + 1
            fixture.writes[#fixture.writes + 1] = path
            fixture.files[path] = bytes
            return true
        end,
        remove=function(path) fixture.files[path] = nil; return true end
    }
    return fixture
end

local scope = {id="fixture-profile", world="fixture-world", generation="generation-one", character="fixture-character"}

local function store(fixture, identity)
    local result, err = Storage.new(fixture.api, identity or scope)
    assert(result, tostring(err))
    return result
end

local function generationManifest(fixture, generation)
    for path, bytes in pairs(fixture.files) do
        if path:match("%.json$") then
            local envelope = Json.decode(bytes)
            if envelope and envelope.generation == generation and envelope.kind == "routes" then return path, envelope end
        end
    end
    error("fixture generation manifest missing")
end

test("public cache preserves explicit unknown floors and rejects invalid numeric floors", function()
    local fixture=fixtureIO()
    local writer=store(fixture)
    local function payload(floor)
        return {schema=1,cache={publisher={records={{id="historical",properties={publishedCoordinate={
            x=10618,y=10561,z=floor,mapId="publisher_reference_unvalidated",floorStatus="unknown"}}}}}}}
    end
    completed(writer:saveJob("public_packs",payload(Json.null)))
    local restored,status=store(fixture):load("public_packs")
    equal(status.state,"loaded")
    local coordinate=restored.cache.publisher.records[1].properties.publishedCoordinate
    equal(coordinate.z,Json.null);equal(coordinate.floorStatus,"unknown")
    equal(restored.cache.publisher.records[1].point,nil)
    for _,floor in ipairs({-33,65,0.5,math.huge,-math.huge,0/0}) do
        local rejected=finish(writer:saveJob("public_packs",payload(floor)))
        assert(rejected.error and not rejected.result,"invalid numeric floor must reject")
    end
    local unchanged=store(fixture):load("public_packs")
    equal(unchanged.cache.publisher.records[1].properties.publishedCoordinate.z,Json.null)
end)

test("JSON preserves empty arrays, objects, nulls, and valid Unicode", function()
    equal(Json.encode(Json.array()), "[]"); equal(Json.encode(Json.object()), "{}")
    local arrays = assert(Json.decode("[]")); local objects = assert(Json.decode("{}"))
    equal(Json.isArray(arrays), true); equal(Json.isArray(objects), false)
    equal(Json.encode(arrays), "[]"); equal(Json.encode(objects), "{}")
    local decoded = assert(Json.decode('{"array":[],"object":{},"nothing":null,"text":"\\uD83D\\uDE00"}'))
    equal(decoded.nothing, Json.null); equal(decoded.text, "\240\159\152\128")
    local again = assert(Json.decode(assert(Json.encode(decoded))))
    equal(Json.isArray(again.array), true); equal(Json.isArray(again.object), false)
    equal(again.nothing, Json.null); equal(again.text, decoded.text)
end)

test("JSON rejects invalid Unicode, duplicate keys, and malformed finite numbers", function()
    local invalid = {'"\\uD800"', '"\\uDC00"', '"\\uD800\\u0041"',
        '{"same":null,"same":1}', '{"a":1,"\\u0061":2}', '[01]', '[-01]', '[1.]', '[.1]',
        '[1e]', '[1e9999]', '[NaN]', '[Infinity]', '[' .. string.rep("1",129) .. ']'}
    local invalidText = Text.nativeUtf16 and {string.char(55296), string.char(56320), string.char(55296,65)}
        or {string.char(192,175), string.char(237,160,128), string.char(244,144,128,128), string.char(226,130)}
    for _,text in ipairs(invalidText) do invalid[#invalid+1]='"'..text..'"' end
    for index, text in ipairs(invalid) do
        local value, err = Json.decode(text)
        equal(value, nil, "invalid JSON fixture " .. index); assert(type(err) == "string")
    end
    equal(Json.decode("-1.25e2"), -125)
    equal(Json.encode(math.huge), nil); equal(Json.encode(0/0), nil)
    equal(Json.encode(Text.nativeUtf16 and string.char(55296) or string.char(255)), nil)
end)

test("JSON byte, depth, node, container, and string limits reject excess data", function()
    local fixtures = {
        {text='"long"', options={maxBytes=3}},
        {text='[[[0]]]', options={maxDepth=3}},
        {text='[1,2]', options={maxNodes=2}},
        {text='[1,2]', options={maxContainer=1}},
        {text='"long"', options={maxString=3}}
    }
    for _, fixture in ipairs(fixtures) do
        local value, err = Json.decode(fixture.text, fixture.options)
        equal(value, nil); assert(type(err) == "string")
    end
    local cycle = {}; cycle.self = cycle
    equal(Json.encode(cycle), nil)
    equal(Json.encode({[1]="one", [3]="three"}), nil)
    equal(Json.encode(setmetatable({}, {__index=function() error("must not execute") end})), nil)
    local job = Json.decodeJob(string.rep(" ",10000) .. "{}")
    job.cancel(); equal(finish(job).result, nil)
end)

test("storage round trips private records and distinguishes empty arrays", function()
    local fixture = fixtureIO()
    local writer = store(fixture)
    local saved = completed(writer:saveJob("routes", {schema=1, title="Fixture route", point={x=100,y=200,z=0},
        stops=Json.array(), roads=Json.array(), options=Json.object()}))
    equal(saved.generation, 1)
    local loaded, status = store(fixture):load("routes")
    equal(status.state, "loaded"); equal(loaded.title, "Fixture route")
    equal(loaded.point.x, 100); equal(loaded.point.y, 200)
    equal(Json.isArray(loaded.stops), true); equal(Json.isArray(loaded.options), false)
    for path in pairs(fixture.files) do
        assert(path:match("^KnoxAtlas/private/"), "private data must use its private profile namespace")
    end
end)

test("every interrupted multisegment replacement recovers the prior generation", function()
    for writesBeforeFailure=0, 3 do
        local fixture = fixtureIO()
        local writer = store(fixture)
        completed(writer:saveJob("routes", {schema=1, title="Prior valid route"}))
        fixture.writeCount, fixture.failAfter = 0, writesBeforeFailure
        local interrupted = finish(writer:saveJob("routes", {schema=1, title="Incomplete replacement", payload=string.rep("x",140000)}))
        assert(interrupted.error, "fixture must interrupt a segment or final manifest write")
        fixture.failAfter = nil
        local loaded, status = store(fixture):load("routes")
        equal(loaded.title, "Prior valid route", "recovery after " .. writesBeforeFailure .. " writes")
        equal(status.generation, 1)
    end
end)

test("truncating a committed manifest or segment recovers the previous valid data", function()
    for _, damaged in ipairs({"manifest", "segment"}) do
        local fixture = fixtureIO()
        local writer = store(fixture)
        completed(writer:saveJob("routes", {schema=1, title="Prior valid route"}))
        completed(writer:saveJob("routes", {schema=1, title="New route", payload=string.rep("x",70000)}))
        local path, envelope = generationManifest(fixture, 2)
        if damaged == "segment" then path = envelope.segments[1].path end
        fixture.files[path] = fixture.files[path]:sub(1,-2)
        local loaded, status = store(fixture):load("routes")
        equal(loaded.title, "Prior valid route", damaged); equal(status.generation, 1)
        equal(status.state, "recovered"); equal(status.recovered, true)
    end
end)

test("both corrupt generations return an explicit error and cannot be silently overwritten", function()
    local fixture = fixtureIO()
    local writer = store(fixture)
    completed(writer:saveJob("routes", {schema=1, title="First"}))
    completed(writer:saveJob("routes", {schema=1, title="Second"}))
    for path in pairs(fixture.files) do if path:match("%.json$") then fixture.files[path] = "{truncated" end end
    local reader = store(fixture)
    local loaded, status = reader:load("routes")
    equal(loaded, nil); equal(status.state, "corrupt"); assert(status.error)
    local writes = #fixture.writes
    local result = finish(reader:saveJob("routes", {schema=1, title="Must not replace corrupt evidence"}))
    assert(result.error); equal(#fixture.writes, writes)
end)

test("zero byte manifests are corruption rather than a fresh empty profile", function()
    local fixture = fixtureIO()
    local writer = store(fixture)
    completed(writer:saveJob("routes", {schema=1, title="First"}))
    completed(writer:saveJob("routes", {schema=1, title="Second"}))
    for path in pairs(fixture.files) do if path:match("%.json$") then fixture.files[path] = "" end end
    local reader = store(fixture)
    local loaded, status = reader:load("routes")
    equal(loaded, nil); equal(status.state, "corrupt"); assert(status.error)
    local writes = #fixture.writes
    assert(finish(reader:saveJob("routes", {schema=1, title="Must retain corruption evidence"})).error)
    equal(#fixture.writes, writes)
end)

test("future storage formats remain read only and retain exportable bytes", function()
    local fixture = fixtureIO()
    local writer = store(fixture)
    completed(writer:saveJob("routes", {schema=1, title="Original"}))
    local path = generationManifest(fixture, 1)
    fixture.files[path] = '{"formatVersion":999,"generation":9,"futureField":"preserve me"}'
    local reader = store(fixture)
    local loaded, status = reader:load("routes")
    equal(status.state, "future"); equal(status.readOnly, true)
    equal(loaded.futureField, "preserve me"); equal(status.raw, fixture.files[path])
    local writes = #fixture.writes
    assert(finish(reader:saveJob("routes", {schema=1})).error)
    equal(#fixture.writes, writes)
    assert(reader:export(loaded))
end)

test("future data schemas remain read only on import and persisted reload", function()
    local fixture = fixtureIO()
    local writer = store(fixture)
    local future, err, imported = writer:import('{"schema":2,"title":"Future route"}', "routes")
    equal(err, nil); equal(imported.readOnly, true); equal(imported.state, "future")
    equal(finish(writer:saveJob("routes", future)).result, nil)
    equal(#fixture.writes, 0)
    completed(writer:saveJob("routes", {schema=1, title="Original"}))
    local path, envelope = generationManifest(fixture, 1)
    local payload = '{"schema":2,"title":"Future route"}'
    envelope.bytes, envelope.checksum = #payload, Json.checksum(payload)
    envelope.segments[1].bytes, envelope.segments[1].checksum = #payload, Json.checksum(payload)
    fixture.files[envelope.segments[1].path], fixture.files[path] = payload, assert(Json.encode(envelope))
    local reader = store(fixture)
    local loaded, status = reader:load("routes")
    equal(status.state, "future"); equal(status.readOnly, true); equal(loaded.schema, 2)
    local writes = #fixture.writes
    assert(finish(reader:saveJob("routes", {schema=1, title="Downgraded"})).error)
    equal(#fixture.writes, writes)
end)

test("world, character, and manual profile scopes isolate private data", function()
    local fixture = fixtureIO()
    completed(store(fixture):saveJob("routes", {schema=1, title="Private to original scope"}))
    for _, changed in ipairs({{id="another-profile", world=scope.world, generation=scope.generation, character=scope.character},
        {id=scope.id, world="another-world", generation=scope.generation, character=scope.character},
        {id=scope.id, world=scope.world, generation="new-generation", character=scope.character},
        {id=scope.id, world=scope.world, generation=scope.generation, character="another-character"}}) do
        local loaded, status = store(fixture, changed):load("routes")
        equal(loaded, nil); equal(status.state, "missing")
    end
    equal(store(fixture):load("routes").title, "Private to original scope")
end)

test("purging public caches preserves every private byte", function()
    local fixture = fixtureIO()
    local writer = store(fixture)
    completed(writer:saveJob("routes", {schema=1, title="Private route", note="Private note"}))
    completed(writer:saveJob("observations", {schema=1, contents={A=2}}))
    completed(writer:saveJob("public_catalog", {schema=1, label="Reloadable public data"}))
    local private = {}
    for path, bytes in pairs(fixture.files) do if path:match("^KnoxAtlas/private/") then private[path] = bytes end end
    equal(writer:purgePublic().state, "purged")
    for path, bytes in pairs(private) do equal(fixture.files[path], bytes, "private file survived cache purge") end
    equal(store(fixture):load("routes").title, "Private route")
    local public, status = store(fixture):load("public_catalog")
    equal(public, nil); equal(status.state, "purged")
end)

test("export redacts requested private fields and preserves coordinates unless requested", function()
    local writer = store(fixtureIO())
    local original = {scopeId="private-profile", serverAddress="private-address", name="Private label", note="Private note",
        point={x=100,y=200,z=1,mapId="fixture-map"}, nested={character="private-character", value=3}}
    local redacted = assert(Json.decode(assert(writer:export(original, {profile=true, names=true}))))
    equal(redacted.scopeId, nil); equal(redacted.serverAddress, nil); equal(redacted.name, nil)
    equal(redacted.note, nil); equal(redacted.nested.character, nil)
    equal(redacted.point.x, 100); equal(redacted.point.y, 200); equal(redacted.point.z, 1)
    local hidden = assert(Json.decode(assert(writer:export(original, {coordinates=true}))))
    equal(hidden.point, nil); equal(hidden.scopeId, "private-profile")
    equal(original.point.x, 100); equal(original.name, "Private label", "redaction cannot mutate private state")
end)

test("imports treat text as data and reject unsafe structure", function()
    local writer = store(fixtureIO())
    _G.KnoxAtlasDomainExecutionSentinel = nil
    local value = assert(writer:import('{"schema":1,"note":"_G.KnoxAtlasDomainExecutionSentinel=true"}', "routes"))
    equal(value.note, "_G.KnoxAtlasDomainExecutionSentinel=true")
    equal(writer:import('_G.KnoxAtlasDomainExecutionSentinel=true; return {}', "routes"), nil)
    equal(_G.KnoxAtlasDomainExecutionSentinel, nil)
    equal(writer:import('{"schema":1,"point":{"x":10000001,"y":0}}', "routes"), nil)
    equal(writer:import('{"schema":1,"stops":[{"id":"a","dependsOn":["b"]},{"id":"b","dependsOn":["a"]}]}', "routes"), nil)
    equal(writer:import('{"schema":1,"stops":[{"id":"a"},{"id":"a"}]}', "routes"), nil)
    equal(writer:import('{"schema":1}', "../escape"), nil)
end)

local function partition(id, records, manifest)
    local metadata = {lineageId=id, sourceClass="provider", applicability="matched", evidence="definition"}
    for key, value in pairs(manifest or {}) do metadata[key] = value end
    return {sourceId=id, signature="fixture-v1-" .. id, manifest=metadata, records=records, relations={}}
end

local function record(id, extra)
    local value = {id=id, kind="item", name="Fixture item", properties={}, claims={}}
    for key, item in pairs(extra or {}) do value[key] = item end
    return value
end

test("native definitions win their domain while external evidence and enrichment survive", function()
    local native = partition("native", {record("item:Base.A", {name="Native item", properties={weight=2},
        definitionSignature="native-definition", claims={{id="native-claim", evidence="definition", applicability="matched", certainty="defined"}}})},
        {sourceClass="local_game"})
    local external = partition("provider", {record("item:Base.A", {name="Supplementary name", properties={weight=99, description="Useful enrichment"},
        definitionSignature="external-definition", claims={{id="external-claim", evidence="possible_source", applicability="matched", certainty="conditional"}}})})
    for _, order in ipairs({{native, external}, {external, native}}) do
        local entity = Catalog.resolve(completed(Catalog.buildJob(order)), "item:Base.A")
        equal(entity.name, "Native item"); equal(entity.properties.weight, 2)
        equal(entity.definitionSignature, "native-definition"); equal(entity.properties.description, "Useful enrichment")
        equal(#entity.claims, 2)
        local evidence = {}
        for _, claim in ipairs(entity.claims) do evidence[claim.evidence] = claim.certainty end
        equal(evidence.definition, "defined"); equal(evidence.possible_source, "conditional")
    end
end)

test("mirrored providers preserve claims without manufacturing independent support", function()
    local first = partition("mirror-one", {record("item:Base.A", {claims={{id="source-claim", evidence="possible_source", certainty="conditional"}}})},
        {lineageId="shared-upstream"})
    local second = partition("mirror-two", {record("item:Base.A", {claims={{id="source-claim", evidence="possible_source", certainty="conditional"}}})},
        {lineageId="shared-upstream"})
    local entity = Catalog.resolve(completed(Catalog.buildJob({first,second})), "item:Base.A")
    equal(#entity.sourceIds, 2); equal(#entity.claims, 2); equal(entity.independentLineageCount, 1)
    equal(entity.claims[1].certainty, "conditional"); equal(entity.claims[2].certainty, "conditional")
    equal(entity.confidence, nil, "source count must not become an arbitrary confidence score")
end)

test("conflicting source locations remain separate claims and spatial candidates", function()
    local catalog = completed(Catalog.buildJob({partition("one", {record("item:Base.A", {claims={
        {id="location-one", evidence="possible_source", point={x=10,y=20,z=0,mapId="fixture-map"}, applicability="matched"},
        {id="location-two", evidence="possible_source", point={x=90,y=80,z=0,mapId="fixture-map"}, applicability="matched"},
        {id="wrong-world", evidence="possible_source", point={x=400,y=400,z=0,mapId="other-map"}, applicability="incompatible"}}})})}))
    local entity = Catalog.resolve(catalog, "item:Base.A")
    equal(#entity.claims, 3); equal(entity.point, nil, "conflicting claims cannot invent one certain location")
    local first = Catalog.pointCandidates(catalog, {minX=0,minY=0,maxX=30,maxY=30,mapId="fixture-map"}, 0, 10)
    local second = Catalog.pointCandidates(catalog, {minX=70,minY=70,maxX=100,maxY=100,mapId="fixture-map"}, 0, 10)
    equal(first[1], "item:Base.A"); equal(second[1], "item:Base.A")
    equal(#Catalog.pointCandidates(catalog, {minX=390,minY=390,maxX=410,maxY=410,mapId="other-map"},0,10), 0)
end)

test("remembered items inherit active names while retaining count and observation evidence", function()
    local catalog = completed(Catalog.buildJob({
        partition("native", {record("item:Base.A", {name="Localized fixture item", aliases={"Useful alias"}})}, {sourceClass="local_game"}),
        partition("private-memory", {record("memory:container-one|item|Base.A", {kind="remembered_item", name="Base.A",
            properties={itemId="Base.A", count=2, currentContents="last_observed_not_live"},
            claims={{id="memory-observation", evidence="observation", observedGameHours=12, certainty="verified"}}})})}))
    local entity = Catalog.resolve(catalog, "memory:container-one|item|Base.A")
    equal(entity.name, "Localized fixture item"); equal(entity.aliases[1], "Useful alias")
    equal(entity.properties.count, 2); equal(entity.properties.currentContents, "last_observed_not_live")
    equal(entity.claims[1].evidence, "observation"); equal(entity.claims[1].observedGameHours, 12)
end)

test("catalog text retains tail terms while spatial result limits remain explicit", function()
    local words = {}
    for index=1, 150 do words[index] = "word" .. index end
    local catalog = completed(Catalog.buildJob({partition("source", {
        record("item:Base.A", {name=table.concat(words," "), point={x=10,y=10,z=0,mapId="fixture-map"}}),
        record("item:Base.B", {point={x=11,y=11,z=0,mapId="fixture-map"}})})}))
    local query=require "KnoxAtlas/Query"
    local matches=completed(query.searchJob(catalog,assert(query.parse("word150")),nil,{fuzzy=false}))
    equal(matches.total,1);equal(matches.entityIds[1],"item:Base.A")
    local ids, partial = Catalog.pointCandidates(catalog, {minX=0,minY=0,maxX=20,maxY=20,mapId="fixture-map"},0,1)
    equal(#ids, 1); equal(partial, true)
    local cancelled = Catalog.buildJob({partition("source", {record("item:Base.A")})})
    cancelled.cancel(); equal(finish(cancelled).result, nil)
end)

test("settings defaults protect native exploration, opt in providers, and qualitative privacy", function()
    local defaults = Settings.defaults()
    equal(defaults["map.reveal"], "explored"); equal(defaults["map.orientation"], "native")
    equal(defaults["providers.enabled"], false); equal(defaults["respawn.display"], "qualitative")
    equal(defaults["privacy.redactExport"], true); equal(defaults["privacy.includePrivateNames"], false)
    equal(defaults["route.order"], "manual"); equal(defaults["navigation.recenterSeconds"], 0)
    equal(defaults["vehicle.cruiseSpeed"], 0)
    defaults["map.reveal"] = "full"
    equal(Settings.defaults()["map.reveal"], "explored", "reset defaults must be independent values")
end)

test("settings layer session over world over global and reject invalid overrides", function()
    local values, origins, errors = Settings.resolve({["map.reveal"]="full", ["map.opacity"]=0.4},
        {["map.reveal"]="explored", ["map.opacity"]=0.5},
        {["map.reveal"]="full", ["map.opacity"]=99, ["unknown.setting"]=true})
    equal(values["map.reveal"], "full"); equal(origins["map.reveal"], "session")
    equal(values["map.opacity"], 0.5); equal(origins["map.opacity"], "world")
    equal(#errors, 2)
    for _, err in ipairs(errors) do equal(err.scope, "session") end
    equal(Settings.resolve()["map.reveal"], "explored", "reset removes overrides")
    equal(Settings.validate("map.opacity", 0.5), true)
    equal(Settings.validate("map.opacity", -1), false); equal(Settings.validate("map.opacity", 2), false)
    equal(Settings.validate("map.opacity", 0/0), false); equal(Settings.validate("map.opacity", math.huge), false)
    equal(Settings.validate("providers.enabled", "false"), false)
    equal(Settings.validate("respawn.display", "guaranteed_percent"), false)
    equal(Settings.validate("privacy.profile", "unsafe" .. string.char(0)), false)
    equal(Settings.validate("unknown.setting", true), false)
end)

print(string.format("Data and storage domain checks: %d passed, %d failed. Native gameplay remains a separate check.", passed, failed))
assert(failed == 0, tostring(failed) .. " data/storage domain checks failed")
