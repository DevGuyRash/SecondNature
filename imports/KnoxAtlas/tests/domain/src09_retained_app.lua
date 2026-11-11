local root = arg and arg[1] or arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$") or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Catalog=require "KnoxAtlas/Catalog"
local Candidates=require "KnoxAtlas/LocationCandidates"
local App = require "KnoxAtlas/App"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Json = require "KnoxAtlas/Json"
local Storage = require "KnoxAtlas/Storage"
local passed, failed = 0, 0

local function equal(actual, expected, reason)
    assert(actual == expected, (reason or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function test(name, run)
    local ok, failure = pcall(run)
    if ok then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(failure)) end
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end

local function point(x, y)
    return {x=x, y=y or 0, z=0, mapId="fixture-map"}
end

local function entity(id, name, x, evidence)
    return {id=id, kind=x and "place" or "item", name=name, properties={category="fixture"},
        claims={{id=id .. ":claim", sourceId="local_game", lineageId="fixture-native-data", evidence=evidence or "definition",
            applicability="matched", certainty=x and "static_location" or "definition_only", point=x and point(x) or nil}}}
end

local function defaultRecords()
    return {entity("place:depot", "Depot", 20, "placement"), entity("place:clinic", "Clinic", 80, "placement"),
        entity("item:Tool.Tool", "Tool definition", nil, "definition")}
end

local function completedJob(key, result, delay)
    local cancelled, remaining = false, delay or 0
    return {key=key, priority=5, signature=key,
        cancel=function() cancelled=true end,
        step=function()
            if cancelled then return {done=true, error="cancelled"} end
            if remaining > 0 then remaining=remaining-1; return {done=false, progress=0} end
            return {done=true, result=copy(result), progress=1}
        end}
end

local function fixtureIO()
    local fixture = {files={}}
    fixture.api = {
        read=function(path)
            if fixture.files[path] == nil then return nil, "not_found" end
            return fixture.files[path]
        end,
        write=function(path, text)
            assert(type(text) == "string", "storage boundary accepts text only")
            fixture.files[path]=text
            return true
        end,
        remove=function(path) fixture.files[path]=nil; return true end
    }
    return fixture
end

local function bridgeFixture(records, profile)
    local bridge = {mods={}, build="fixture-build", mapRevision=0, sessionMs=0, wallMs=100000,
        gameHours=10, records=copy(records or defaultRecords()), files={}, position=point(0), requestedProfiles={},
        identity={id=profile or "fixture-profile", world="fixture-world", generation="fixture-generation", character="fixture-character",
            maps="fixture-map", mods="fixture-mods", rules="fixture-rules", identityQuality="verified"}}
    function bridge:scope(requested)
        self.requestedProfiles[#self.requestedProfiles+1]=requested or "default"
        local result=copy(self.identity)
        if requested and requested~="default" then result.id=result.id .. ":" .. requested end
        return result
    end
    function bridge:clock() return {sessionMs=self.sessionMs, wallMs=self.wallMs, gameHours=self.gameHours} end
    function bridge:wallNow() return self.wallMs end
    function bridge:advance() self.sessionMs=self.sessionMs+50; self.wallMs=self.wallMs+50 end
    function bridge:capabilities() return {registry=true, streets=true} end
    function bridge:telemetry() return {position=copy(self.position), vehicle=copy(self.vehicle), sessionMs=self.sessionMs, gameHours=self.gameHours} end
    function bridge:visibleInventorySample() return nil end
    function bridge:rules() return {} end
    function bridge:isExplored() return true end
    function bridge:explorationGrid() return 1,"fixture-unit-grid" end
    function bridge:readModFile(mod, path) return self.files[mod .. "/" .. path], self.files[mod .. "/" .. path] == nil and "not_found" or nil end
    function bridge:catalogJob()
        return completedJob("local-catalog", {sourceId="local_game", signature="native-" .. self.mapRevision,
            manifest={providerId="local_game", lineageId="fixture-native-data", sourceClass="local", enabled=true},
            records=copy(self.records), relations={}, coverage={state="fixture"}}, self.catalogDelay)
    end
    function bridge:mapJob()
        local road={id="road:main", name="Fixture road", sourceId="local_streets", mapSignature="fixture-map", width=10,
            points={point(0),point(100)}}
        return completedJob("local-roads", {roads={road}, roadsById={[road.id]=road},
            spatial={cellSize=100,cells={}}, coverage={state="fixture_street_geometry"}})
    end
    function bridge:inventoryObservation() return {events={}} end
    function bridge:takeInspectionEvents() return {} end
    function bridge:releaseInspectionBindings() end
    function bridge:endInspection() end
    function bridge:shutdown() end
    return bridge
end

local function store(ioFixture, identity)
    local result, failure=Storage.new(ioFixture.api, identity)
    assert(result, tostring(failure))
    return result
end

local function settle(app)
    local started=app:view().clock.sessionMs
    for _=1,10000 do
        app:tick()
        local view=app:view()
        if view.clock.sessionMs>=started+200 and #view.diagnostics.jobs.queued == 0 then return view end
    end
    error("application did not settle within the fixture work limit")
end

local function action(app, value)
    local accepted, failure=app:dispatch(value)
    assert(accepted, value.type .. " was rejected: " .. tostring(failure))
    return app:view()
end

local detailRequest=0
local function preparedRow(app,id)
    detailRequest=detailRequest+1
    action(app,{type="prepareSelectionDetails",ids={id},requestId="workflow-details-"..detailRequest})
    settle(app)
    local details=app:view().selection.details
    equal(details.status,"ready");equal(details.preparedCount,1)
    return details.rows[1]
end

local function rejected(app, value)
    local accepted, failure=app:dispatch(value)
    equal(accepted, false, value.type .. " must reject the request")
    assert(type(failure)=="string" and #failure>0, "rejection must explain the failure")
    return failure
end

local function world(options)
    options=options or {}
    local ioFixture=options.io or fixtureIO()
    local bridge=options.bridge or bridgeFixture(options.records, options.profile)
    local storage=store(ioFixture, bridge:scope(options.global and options.global["privacy.profile"]))
    local app=App.new(bridge, storage, {global=options.global or {}, globalStore=options.globalStore,publicStore=options.publicStore})
    action(app,{type="searchVisibility",visible=true})
    settle(app)
    return {app=app, bridge=bridge, io=ioFixture, storage=storage}
end

local function withRoads(state)
    state.app:attachMap({width=100,height=100})
    settle(state.app)
    return state
end

local function createPlan(state, ids)
    action(state.app, {type="createPlan", ids=ids or {"place:depot", "place:clinic"}, origin={mode="current"}})
    local view=settle(state.app)
    assert(view.plan and view.plan.calculation and view.plan.calculation.feasible, "straight-road fixture route must calculate")
    return view.plan
end

local function findPlan(view, id)
    for _,plan in ipairs(view.library) do if plan.id==id then return plan end end
end

local function flush(state)
    state.app:flush()
    settle(state.app)
end

local function installPack(state, records, version)
    state.bridge.mods={"FixturePack"}
    state.bridge.files["FixturePack/media/knoxatlas/manifest.json"]=assert(Json.encode({schema=1, providerId="fixture_pack",
        lineageId="fixture-independent-snapshot", datasetVersion=version or "1", attribution="Synthetic workflow fixture",
        coordinateSpec={frame="pz-world-tiles"}, accessStatus="approved", license="Synthetic test data only",
        cache={retentionAllowed=true}, compatibility={builds={"fixture-build"}}, records=records}))
end

local function installSource(bridge, modId, providerId, records, relations)
    bridge.mods[#bridge.mods+1]=modId
    local path="media/knoxatlas/"..providerId..".json"
    bridge.files[modId.."/media/knoxatlas/manifest.json"]=assert(Json.encode({schema=1,providerId=providerId,
        lineageId="fictional:"..providerId,datasetVersion="fixture-1",attribution="Synthetic App workflow fixture",
        coordinateSpec={frame="pz-world-tiles"},accessStatus="approved",license="Synthetic test data only",
        cache={retentionAllowed=true},compatibility={builds={"fixture-build"},maps={"fixture-map"}},
        domains={"definitions","distributions","locations","labels"},segments={path}}))
    bridge.files[modId.."/"..path]=assert(Json.encode({records=records,relations=relations or Json.array()}))
end

local function source(view, id)
    for _,value in ipairs(view.sources) do if value.id==id then return value end end
    error("Installed fixture source is missing: "..id)
end

local manifestFile="FixturePack/media/knoxatlas/manifest.json"
local segmentFile="FixturePack/media/knoxatlas/fixture.json"
local function packFixture()
    local io=fixtureIO();local publicIO=fixtureIO()
    local public=store(publicIO,{id="src09-public"})
    local bridge=bridgeFixture({})
    bridge.mods={"FixturePack"};bridge.maps={"fixture-map"}
    local m={schema=1,providerId="fixture_pack",lineageId="retained-lineage",datasetVersion="valid-v1",
        attribution="Retained author",license="Retained permission",effectiveDate="2026-11-01",accessStatus="approved",
        cache={retentionAllowed=true},coordinateSpec={frame="pz-world-tiles",mapId="fixture-map"},
        compatibility={builds={"fixture-build"},maps={"fixture-map"},verified=true},
        domains={"definitions","labels","locations","references","roads"},segments={"media/knoxatlas/fixture.json"}}
    bridge.files[manifestFile]=assert(Json.encode(m))
    bridge.files[segmentFile]=assert(Json.encode({records={
        {id="item:Retained.North",kind="item",name="Retained north",domain="definitions",properties={regionId="north"},point=point(10)},
        {id="item:Retained.South",kind="item",name="Retained south",domain="definitions",properties={regionId="south"},point=point(20)}},
        roads={{id="main",kind="road",name="Retained road",properties={regionId="north"},points={point(10),point(20)},width=4}}}))
    local state=world({bridge=bridge,io=io,publicStore=public})
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=true});settle(state.app);flush(state)
    state.public=public;state.publicIO=publicIO;state.manifest=m
    state.prior=assert(public:load("public_packs")).cache.fixture_pack
    assert(state.prior and state.app.packPartitions.fixture_pack)
    return state
end
local function malformed(state,patch)
    local attempted=copy(state.manifest)
    attempted.schema=2;attempted.lineageId="rejected-lineage";attempted.datasetVersion="rejected-v2"
    attempted.attribution="Rejected author";attempted.license="Rejected permission";attempted.effectiveDate="2026-11-10"
    for key,value in pairs(patch or {}) do attempted[key]=value end
    state.bridge.files[manifestFile]=assert(Json.encode(attempted))
    state.bridge.files[segmentFile]='{"records":[{"id":"item:Bad.New","kind":"item","name":"Unvalidated replacement"}]}'
    local reads=0;local read=state.bridge.readModFile
    state.bridge.readModFile=function(self,mod,path,maximum)
        if path=="media/knoxatlas/fixture.json" then reads=reads+1 end
        return read(self,mod,path,maximum)
    end
    action(state.app,{type="refreshSources",sourceIds={"fixture_pack"},revalidate=true});settle(state.app)
    state.segmentReads=function() return reads end
    return source(state.app:view(),"fixture_pack")
end
local function queryCount(state,text)
    action(state.app,{type="query",text=text});settle(state.app)
    return state.app:view().results.total
end
local function retainedIdentity(state)
    flush(state)
    local cached=assert(state.public:load("public_packs")).cache.fixture_pack
    assert(cached)
    equal(cached.signature,state.prior.signature,"a failed update cannot promote the content hash")
    equal(cached.manifest.datasetVersion,"valid-v1")
    equal(cached.manifest.effectiveDate,"2026-11-01")
    equal(cached.checkedAtMs,state.prior.checkedAtMs,"the old successful check time remains old")
end

test("malformed installed update keeps searchable last-valid data and exact rejected metadata",function()
    local state=packFixture();local row=malformed(state)
    equal(queryCount(state,"Retained"),2,"old records remain searchable")
    equal(queryCount(state,"Unvalidated replacement"),0)
    equal(row.enabled,true);equal(row.status,"stale");equal(row.stale,true)
    equal(row.reason,"Unsupported provider manifest schema")
    equal(row.retainedSnapshot.contributionState,"active")
    equal(row.retainedSnapshot.datasetVersion,"valid-v1");equal(row.retainedSnapshot.lineageId,"retained-lineage")
    equal(row.retainedSnapshot.license,"Retained permission");equal(row.retainedSnapshot.attribution,"Retained author")
    equal(row.rejectedSource.datasetVersion,"rejected-v2");equal(row.rejectedSource.lineageId,"rejected-lineage")
    equal(row.rejectedSource.license,"Rejected permission");equal(row.rejectedSource.attribution,"Rejected author")
    equal(row.rejectedSource.datasetDate,"2026-11-10");equal(row.rejectedSource.status,"invalid")
    equal(row.rejectedSource.reason,row.reason);equal(row.rejectedSource.manifest.schema,2)
    equal(state.segmentReads(),0,"rejected manifests cannot authorize segment reads")
    assert(state.app.packPartitions.fixture_pack and #state.app.packRoads==1)
    retainedIdentity(state)
    state.app:shutdown()
    local restartedBridge=bridgeFixture({});restartedBridge.mods=copy(state.bridge.mods);restartedBridge.maps={"fixture-map"};restartedBridge.files=copy(state.bridge.files)
    local restored=world({bridge=restartedBridge,io=state.io,publicStore=store(state.publicIO,{id="src09-public"})})
    equal(queryCount(restored,"Retained"),2,"Storage reload restores the permitted snapshot after restart")
    equal(source(restored.app:view(),"fixture_pack").retainedSnapshot.contributionState,"active")
    restored.app:shutdown()
end)

test("retained fallback obeys disable, domains, regions, precedence, and stale hide controls",function()
    local state=packFixture();malformed(state)
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=false});settle(state.app)
    equal(queryCount(state,"Retained"),0);equal(#state.app.packRoads,0)
    equal(source(state.app:view(),"fixture_pack").retainedSnapshot.contributionState,"inspection")
    retainedIdentity(state)
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=true,domains={"definitions"},regions={"north"},precedence="fallback",fieldPrecedence={labels="preferred"}});settle(state.app)
    equal(queryCount(state,"Retained north"),1);equal(queryCount(state,"Retained south"),0);equal(#state.app.packRoads,0)
    local partition=assert(state.app.packPartitions.fixture_pack)
    equal(partition.precedence,"fallback");equal(partition.manifest.fieldPrecedence.definition,500);equal(partition.manifest.fieldPrecedence.labels,2500)
    equal(partition.records[1].point,nil,"current selected domains suppress placement")
    action(state.app,{type="setSource",sourceId="fixture_pack",allDomains=true,allRegions=true,precedence="supplementary"});settle(state.app)
    equal(queryCount(state,"Retained"),2);equal(#state.app.packRoads,1)
    action(state.app,{type="setSource",sourceId="fixture_pack",regions={}});settle(state.app)
    equal(queryCount(state,"Retained"),0);equal(#state.app.packRoads,0)
    action(state.app,{type="setSource",sourceId="fixture_pack",allRegions=true,domains={}});settle(state.app)
    equal(queryCount(state,"Retained"),0);equal(#state.app.packRoads,0)
    action(state.app,{type="setSource",sourceId="fixture_pack",allDomains=true});settle(state.app)
    equal(queryCount(state,"Retained"),2)
    action(state.app,{type="setSetting",key="providers.stalePolicy",value="hide",scope="world"});settle(state.app)
    action(state.app,{type="refreshSources"});settle(state.app)
    equal(queryCount(state,"Retained"),0);equal(state.app.packPartitions.fixture_pack,nil)
    equal(source(state.app:view(),"fixture_pack").retainedSnapshot.contributionState,"inspection")
    equal(source(state.app:view(),"fixture_pack").retainedSnapshot.reason,"The current stale-data policy hides this snapshot.")
    retainedIdentity(state)
    action(state.app,{type="setSetting",key="providers.stalePolicy",value="label",scope="world"});settle(state.app)
    action(state.app,{type="refreshSources"});settle(state.app)
    equal(queryCount(state,"Retained"),2)
    action(state.app,{type="setSetting",key="providers.enabled",value=false,scope="world"});settle(state.app)
    action(state.app,{type="refreshSources"});settle(state.app)
    equal(queryCount(state,"Retained"),0);equal(source(state.app:view(),"fixture_pack").enabled,false)
    state.app:shutdown()
end)

test("changed active build and map quarantine the old snapshot without masking the update error",function()
    for _,change in ipairs({"build","map"}) do
        local state=packFixture()
        if change=="build" then state.bridge.build="other-build"
        else state.bridge.identity.maps="other-map";state.app.scope.maps="other-map";state.bridge.maps={"other-map"} end
        local row=malformed(state)
        equal(queryCount(state,"Retained"),0);equal(#state.app.packRoads,0)
        equal(row.retainedSnapshot.contributionState,"inspection")
        assert(row.retainedSnapshot.reason:find(change=="build" and "build" or "map",1,true))
        equal(row.reason,"Unsupported provider manifest schema")
        retainedIdentity(state);state.app:shutdown()
    end
end)

test("explicit rights failures purge even when malformed schema precedes them",function()
    for _,patch in ipairs({{accessStatus="revoked"},{cache={retentionAllowed=false}},{license=""},{attribution=""}}) do
        local state=packFixture();malformed(state,patch);flush(state)
        equal(queryCount(state,"Retained"),0);equal(state.app.packCache.fixture_pack,nil);equal(state.app.packChecks.fixture_pack,nil)
        equal(assert(state.public:load("public_packs")).cache.fixture_pack,nil)
        equal(source(state.app:view(),"fixture_pack").retainedSnapshot,nil)
        state.app:shutdown()
    end
end)

test("single and all cache purges remove retained contributions and restore rejected cards",function()
    for _,single in ipairs({true,false}) do
        local state=packFixture();malformed(state)
        action(state.app,{type="purgePublic",sourceId=single and "fixture_pack" or nil});settle(state.app);flush(state)
        equal(queryCount(state,"Retained"),0);equal(#state.app.packRoads,0)
        equal(state.app.packCache.fixture_pack,nil);equal(state.app.packChecks.fixture_pack,nil)
        local row=source(state.app:view(),"fixture_pack")
        equal(row.retainedSnapshot,nil);equal(row.rejectedSource,nil);equal(row.datasetVersion,"rejected-v2")
        equal(row.reason,"Unsupported provider manifest schema");equal(row.status,"invalid")
        action(state.app,{type="refreshSources"});settle(state.app)
        equal(queryCount(state,"Retained"),0,"purged data cannot return from an invalid update")
        state.app:shutdown()
    end
end)

test("partial segments and then a valid update retain and finally promote atomically",function()
    local state=packFixture()
    local m=copy(state.manifest);m.datasetVersion="partial-v2";m.effectiveDate="2026-11-10";m.segments[#m.segments+1]="media/knoxatlas/missing.json"
    state.bridge.files[manifestFile]=assert(Json.encode(m))
    state.bridge.files[segmentFile]='{"records":[{"id":"item:Partial.New","kind":"item","name":"Partial replacement"}]}'
    action(state.app,{type="refreshSources"});settle(state.app)
    equal(queryCount(state,"Retained"),2);equal(queryCount(state,"Partial replacement"),0)
    equal(source(state.app:view(),"fixture_pack").status,"error");equal(source(state.app:view(),"fixture_pack").stale,true)
    retainedIdentity(state)
    m.segments[2]=nil;m.datasetVersion="valid-v3"
    state.bridge.files[manifestFile]=assert(Json.encode(m))
    action(state.app,{type="refreshSources"});settle(state.app);flush(state)
    equal(queryCount(state,"Retained"),0);equal(queryCount(state,"Partial replacement"),1)
    equal(source(state.app:view(),"fixture_pack").retainedSnapshot,nil)
    equal(assert(state.public:load("public_packs")).cache.fixture_pack.manifest.datasetVersion,"valid-v3")
    action(state.app,{type="refreshSources"});settle(state.app)
    equal(source(state.app:view(),"fixture_pack").status,"not_modified")
    equal(queryCount(state,"Partial replacement"),1)
    state.app:shutdown()
end)

test("duplicate identities keep the old revision and expose every original rejection",function()
    local state=packFixture();malformed(state)
    local first=copy(state.manifest);first.datasetVersion="duplicate-approved-v2";first.lineageId="duplicate-first-lineage"
    local second=copy(state.manifest);second.schema=2;second.datasetVersion="duplicate-rejected-v3";second.lineageId="duplicate-second-lineage"
    state.bridge.files[manifestFile]=assert(Json.encode({providers={first,second}}))
    action(state.app,{type="refreshSources"});settle(state.app)
    equal(queryCount(state,"Retained"),2);equal(queryCount(state,"Unvalidated replacement"),0)
    local rows=state.app:view().sources;equal(#rows,2)
    for _,row in ipairs(rows) do
        equal(row.reason,"Duplicate provider identity in active packs")
        equal(row.retainedSnapshot.datasetVersion,"valid-v1");equal(row.retainedSnapshot.contributionState,"active")
    end
    equal(rows[1].rejectedSource.datasetVersion,"duplicate-approved-v2")
    equal(rows[2].rejectedSource.datasetVersion,"duplicate-rejected-v3")
    equal(rows[2].rejectedSource.reason,"Duplicate provider identity in active packs")
    equal(state.segmentReads(),0);retainedIdentity(state);state.app:shutdown()
end)

print(string.format("SRC-09 public App and Storage. %d passed, %d failed",passed,failed))
if failed>0 then error("SRC-09 public App and Storage failures") end
