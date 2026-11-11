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

local classes={}
ISPanelJoypad={derive=function(self,name) local class=setmetatable({},{__index=self});classes[name]=class;return class end}
local nativeRequire=require
local fixtureModules={}
for _,name in ipairs({"ISPanelJoypad","ISButton","ISTextEntryBox","ISComboBox","ISLabel","ISContextMenu","Maps/ISWorldMap","Maps/ISMiniMap"}) do fixtureModules["ISUI/"..name]=true end
require=function(name)
    if fixtureModules[name] then return true end
    return nativeRequire(name)
end
getTextOrNull=function() return nil end
getTimestampMs=function() return 10000000 end
UIFont={Small=1,Medium=2,Large=3}
getTextManager=function() return {MeasureStringX=function(_,_,text) return #text*7 end,getFontHeight=function() return 16 end} end
require "KnoxAtlas/UI"
local Workspace=classes.KnoxAtlasWorkspace
local captures={}

local function finish(job)
    for _=1,100000 do
        local result=job.step(100)
        if result.done then assert(not result.error,result.error);return result.result end
    end
    error("fixture serialization exceeded its work bound")
end

local function card(state,name)
    local row=source(state.app:view(),"fixture_pack")
    local work=setmetatable({app=state.app},{__index=Workspace})
    work.form=function(self,title,fields,actions,description)
        self.dialog={title=title,fields=fields,actions=actions,description=description}
        return {controls={}}
    end
    work.confirm=function(self,title,message,run) return run() end
    local jobs=state.segmentJobs
    local blocked=state.app.publicBlocked
    local partitions=state.app.packPartitions.fixture_pack
    work:editSource(row)
    equal(state.segmentJobs,jobs,"opening a card must not read source records")
    equal(state.app.publicBlocked,blocked,"opening a card cannot change source readiness")
    equal(state.app.packPartitions.fixture_pack,partitions,"opening a card cannot admit a partition")
    captures[name]={description=work.dialog.description,row=copy(row),fields=copy(work.dialog.fields),
        publicBlocked=state.app.publicBlocked,sourceLoading=state.app.sourceLoading,segmentJobs=state.segmentJobs}
    return work,work.dialog.description,row
end

local function activate(work,title,changes)
    local values={}
    for _,field in ipairs(work.dialog.fields) do values[field.key]=field.value end
    for key,value in pairs(changes or {}) do values[key]=value end
    for _,action in ipairs(work.dialog.actions) do if action.label==title then return action.run(values) end end
    error("missing source card action "..title)
end

local function containsText(description,text)
    assert(description:find(text,1,true),"source card must show "..text.."\n"..description)
end

local function lacksText(description,text)
    assert(not description:find(text,1,true),"source card must not show "..text.."\n"..description)
end

local function field(work,key)
    for _,value in ipairs(work.dialog.fields) do if value.key==key then return value end end
    error("missing field "..key)
end

local function pending(state,version,readStarted)
    for _=1,10000 do
        state.app:tick()
        local queued=false
        for _,item in ipairs(state.app.scheduler:status().queued) do if item.key=="snapshot-records" then queued=true end end
        local found
        for _,row in ipairs(state.app.sources) do if row.id=="fixture_pack" and row.datasetVersion==version then found=true end end
        if queued and found and (not readStarted or state.segmentJobs>0) then
            state.app:publish()
            assert(state.app:view().sources[1].policyPending and state.app.sourceLoading,"capture must occur during real source validation")
            return
        end
    end
    error("source did not enter the requested pending phase")
end

local function fixedFixture(options)
    options=options or {}
    local seeded=packFixture()
    local prior=copy(seeded.prior)
    prior.signature="independent-fixed-content-hash"
    prior.checkedAtMs=64000;prior.lastAttemptAtMs=65000
    prior.coverage={state="snapshot",effectiveDate="2026-11-01",domains={"references","labels"},complete=false}
    if options.unvalidated then prior.validated=false end
    if options.noRetention then prior.manifest.cache.retentionAllowed=false end
    finish(seeded.public:saveJob("public_packs",{schema=1,cache=options.noCache and {} or {fixture_pack=prior},
        checks={fixture_pack={checkedAtMs=64000,lastAttemptAtMs=65000,failureCount=0}}}))
    local bridge=bridgeFixture({})
    bridge.mods={"FixturePack"};bridge.maps={"fixture-map"};bridge.wallMs=10000000
    local attempted=copy(seeded.manifest)
    attempted.lineageId="installed-lineage";attempted.datasetVersion="installed-v2"
    attempted.attribution="Installed author";attempted.license="Installed permission";attempted.effectiveDate="2026-11-10"
    if options.undeclared then attempted.domains=nil end
    for key,value in pairs(options.manifest or {}) do attempted[key]=value end
    bridge.files[manifestFile]=assert(Json.encode(attempted))
    bridge.files[segmentFile]=assert(Json.encode({records={{id="item:Current.New",kind="item",name="Current replacement",domain="definitions"}}}))
    local state={bridge=bridge,io=seeded.io,publicIO=seeded.publicIO,prior=prior,manifest=attempted,hold=true,segmentJobs=0,cancelledReads=0}
    function bridge:readModFileJob(mod,path,maximum)
        state.segmentJobs=state.segmentJobs+1
        local text,failure=self:readModFile(mod,path,maximum)
        local cancelled=false
        return {step=function()
            if cancelled then return {done=true,error="cancelled"} end
            if state.hold then return {done=false,progress=0} end
            return {done=true,result={text=text,error=failure}}
        end,cancel=function() cancelled=true;state.cancelledReads=state.cancelledReads+1 end}
    end
    state.public=store(state.publicIO,{id="src09-public"})
    state.storage=store(state.io,bridge:scope())
    state.app=App.new(bridge,state.storage,{global={["providers.enabled"]=true,["performance.maxOps"]=50},publicStore=state.public})
    pending(state,"installed-v2")
    action(state.app,{type="refreshSources",sourceIds={"fixture_pack"},revalidate=true})
    pending(state,"installed-v2")
    return state
end

test("a pending source card preserves independent successful metadata and current installed facts",function()
    local state=fixedFixture();pending(state,"installed-v2",true)
    local work,text,row=card(state,"validated-pending")
    containsText(text,"Validation pending.")
    containsText(text,"Lineage installed-lineage")
    containsText(text,"License Installed permission")
    containsText(text,"Attribution Installed author")
    containsText(text,"Data revision installed-v2")
    containsText(text,"Dataset date 2026-11-10")
    containsText(text,"Previous snapshot lineage retained-lineage")
    containsText(text,"Previous snapshot revision valid-v1")
    containsText(text,"Previous snapshot dataset date 2026-11-01")
    containsText(text,"Previous snapshot content hash independent-fixed-content-hash")
    containsText(text,"Previous snapshot coverage")
    containsText(text,"1 references, 2 labels")
    containsText(text,"state snapshot")
    containsText(text,"complete false")
    containsText(text,"Hours since previous snapshot check 2.8")
    containsText(text,"Hours since previous snapshot attempt 2.8")
    containsText(text,"shown for inspection while this check is pending")
    containsText(text,"It does not establish current contributions.")
    lacksText(text,"The last valid snapshot remains active")
    equal(row.datasetVersion,"installed-v2");equal(row.checkedAtMs,nil);equal(row.contentHash,nil)
    equal(row.previousSnapshot.checkedAtMs,64000);equal(row.previousSnapshot.lastAttemptAtMs,65000)
    equal(row.previousSnapshot.coverage.domains[1],"references");equal(row.previousSnapshot.coverage.domains[2],"labels")
    equal(row.previousSnapshot.contributionState,nil)
    for _,key in ipairs({"records","relations","roads","manifest","enabled","status","configuredPolicy"}) do equal(row.previousSnapshot[key],nil) end
    equal(state.app.sources[1].previousSnapshot,nil,"preview metadata must not become a retained ledger owner")
    equal(field(work,"enabled").value,true)
    local stored=assert(state.public:load("public_packs")).cache.fixture_pack
    equal(stored.signature,"independent-fixed-content-hash");equal(stored.checkedAtMs,64000)
    equal(stored.previousSnapshot,nil)
end)

test("superseding a pending card check cancels its read and only the completed update replaces metadata",function()
    local state=fixedFixture();pending(state,"installed-v2",true)
    local work=card(state,"before-supersede")
    state.manifest.datasetVersion="installed-v3";state.manifest.effectiveDate="2026-11-11"
    state.bridge.files[manifestFile]=assert(Json.encode(state.manifest))
    assert(activate(work,"Check installed"))
    assert(state.cancelledReads>0,"the superseded real installed-file read must be cancelled")
    pending(state,"installed-v3",true)
    local _,text=card(state,"superseded-pending")
    containsText(text,"Data revision installed-v3");containsText(text,"Previous snapshot revision valid-v1")
    state.hold=false;settle(state.app)
    local _,finished,row=card(state,"completed-update")
    equal(row.policyPending,false);equal(row.previousSnapshot,nil);equal(row.datasetVersion,"installed-v3")
    equal(state.app.packCache.fixture_pack.manifest.datasetVersion,"installed-v3")
    assert(state.app.packCache.fixture_pack.signature~="independent-fixed-content-hash")
    lacksText(finished,"Previous snapshot revision");lacksText(finished,"Validation pending.")
    flush(state)
    equal(assert(state.public:load("public_packs")).cache.fixture_pack.manifest.datasetVersion,"installed-v3")
end)

test("uncached and unvalidated cards name declared domains without inventing validated coverage",function()
    for index,option in ipairs({{noCache=true},{unvalidated=true},{noRetention=true},{noCache=true,undeclared=true}}) do
        local state=fixedFixture(option)
        local _,text,row=card(state,"no-snapshot-"..index)
        equal(row.previousSnapshot,nil)
        containsText(text,"Coverage No validated coverage metadata is available.")
        if option.undeclared then lacksText(text,"Declared domains")
        else containsText(text,"Declared domains definitions, labels, locations, references, roads") end
        lacksText(text,"Previous snapshot coverage");lacksText(text,"state snapshot")
    end
end)

test("a disabled unchecked installed source never claims a retained revision",function()
    local bridge=bridgeFixture({})
    bridge.maps={"fixture-map"};bridge.wallMs=10000000
    installSource(bridge,"FixturePack","fixture_pack",{}, {})
    local manifest=assert(Json.decode(bridge.files[manifestFile]))
    manifest.datasetVersion="installed-2024";manifest.effectiveDate="2024-03-21"
    manifest.domains={"references","labels"}
    bridge.files[manifestFile]=assert(Json.encode(manifest))
    local public=store(fixtureIO(),{id="src09-empty-public"})
    local state=world({bridge=bridge,publicStore=public})
    for _,phase in ipairs({"before-check","after-disabled-check"}) do
        if phase=="after-disabled-check" then
            action(state.app,{type="refreshSources",sourceIds={"fixture_pack"},revalidate=true});settle(state.app)
        end
        local work,text,row=card(state,"unchecked-disabled-"..phase)
        equal(row.stale,true);equal(row.status,"disabled");equal(row.enabled,false)
        equal(row.previousSnapshot,nil);equal(row.retainedSnapshot,nil)
        equal(row.coverage,nil);equal(row.contentHash,nil);equal(row.checkedAtMs,nil)
        equal(state.app.packCache.fixture_pack,nil);equal(state.app.packPartitions.fixture_pack,nil)
        equal(field(work,"enabled").value,false)
        containsText(text,"Data revision installed-2024");containsText(text,"Dataset date 2024-03-21")
        containsText(text,"Coverage No validated coverage metadata is available.")
        containsText(text,"Declared domains references, labels")
        lacksText(text,"Retained data revision");lacksText(text,"Previous snapshot revision")
        lacksText(text,"Retained snapshot coverage");lacksText(text,"Hours since successful check")
    end
end)

test("disabled, domain and region restrictions remain accepted independently of historical coverage",function()
    for index,policy in ipairs({{enabled=false},{domains=Json.array(),regions=Json.array()},
        {domains={"references"},regions={"north"},precedence="fallback"}}) do
        local state=fixedFixture()
        local request={type="setSource",sourceId="fixture_pack"}
        for key,value in pairs(policy) do request[key]=value end
        action(state.app,request);pending(state,"installed-v2")
        local work,text,row=card(state,"restricted-"..index)
        containsText(text,"Previous snapshot coverage");containsText(text,"It does not establish current contributions.")
        equal(field(work,"enabled").value,policy.enabled~=false)
        if policy.domains then
            equal(#row.configuredPolicy.config.domains,#policy.domains)
            equal(field(work,"domainMode").value,#policy.domains==0 and "none" or "selected")
        end
        if policy.regions then equal(#row.configuredPolicy.config.regions,#policy.regions) end
        equal(state.app.packPartitions.fixture_pack,nil,"a display projection cannot restore a policy-invalidated partition")
        equal(row.previousSnapshot.contributionState,nil)
    end
end)

test("rights revocation blocks the pending preview before the records job can purge retained bytes",function()
    local cases={{accessStatus="revoked"},{cache={retentionAllowed=false}},{license=""},{attribution=""}}
    for index,patch in ipairs(cases) do
        patch.schema=2
        local state=fixedFixture({manifest=patch})
        assert(state.app.packCache.fixture_pack,"fixture must retain bytes before the records job runs")
        local _,text,row=card(state,"rights-revoked-"..index)
        equal(row.previousSnapshot,nil);lacksText(text,"independent-fixed-content-hash")
        lacksText(text,"Previous snapshot coverage")
        state.hold=false;settle(state.app);flush(state)
        equal(state.app.packCache.fixture_pack,nil)
        equal(assert(state.public:load("public_packs")).cache.fixture_pack,nil)
    end
end)

test("a rejected pending update keeps its attempted descriptor and completes with unchanged v255 separation",function()
    local state=fixedFixture({manifest={schema=2}})
    local _,text,row=card(state,"rejected-pending")
    containsText(text,"Data revision installed-v2");containsText(text,"Previous snapshot revision valid-v1")
    containsText(text,"Unsupported provider manifest schema")
    equal(row.retainedSnapshot,nil)
    state.hold=false;settle(state.app)
    local _,finished,complete=card(state,"rejected-completed")
    equal(complete.previousSnapshot,nil)
    equal(complete.retainedSnapshot.datasetVersion,"valid-v1")
    equal(complete.rejectedSource.datasetVersion,"installed-v2")
    containsText(finished,"Rejected installed manifest revision installed-v2")
    containsText(finished,"Retained data revision valid-v1")
    containsText(finished,"The installed manifest was rejected.")
end)

test("single and all purges remove pending preview, cancel checks, and preserve attempted installed metadata",function()
    for _,all in ipairs({false,true}) do
        local state=fixedFixture();pending(state,"installed-v2",true)
        local work=card(state,all and "before-all-purge" or "before-single-purge")
        if all then action(state.app,{type="purgePublic"}) else activate(work,"Purge cache") end
        local _,text,row=card(state,all and "after-all-purge" or "after-single-purge")
        equal(row.policyPending,false);equal(row.previousSnapshot,nil);equal(row.retainedSnapshot,nil)
        equal(row.datasetVersion,"installed-v2");equal(state.app.packCache.fixture_pack,nil)
        containsText(text,"Data revision installed-v2");containsText(text,"Coverage No validated coverage metadata is available.")
        lacksText(text,"independent-fixed-content-hash");lacksText(text,"Previous snapshot coverage")
        assert(state.cancelledReads>0)
        state.hold=false;settle(state.app);flush(state)
        equal(assert(state.public:load("public_packs")).cache.fixture_pack,nil)
        equal(source(state.app:view(),"fixture_pack").previousSnapshot,nil)
    end
end)

test("changed map and stale-hide policies cannot turn inspection metadata into current contributions",function()
    for _,changed in ipairs({"map","stale"}) do
        local state=fixedFixture()
        if changed=="map" then state.bridge.maps={"other-map"};state.app.scope.maps="other-map";action(state.app,{type="refreshSources",revalidate=true})
        else action(state.app,{type="setSetting",scope="world",key="providers.stalePolicy",value="hide"}) end
        pending(state,"installed-v2")
        local _,text,row=card(state,"policy-"..changed)
        containsText(text,"It does not establish current contributions.")
        equal(row.previousSnapshot.contributionState,nil)
        equal(row.policyPending,true)
    end
end)

test("purge before discovery clears ordinary completed snapshot fields without losing installed facts",function()
    local state=fixedFixture();state.hold=false;settle(state.app)
    local completed=source(state.app:view(),"fixture_pack")
    assert(completed.coverage and completed.contentHash and completed.checkedAtMs)
    action(state.app,{type="refreshSources",sourceIds={"fixture_pack"},revalidate=true})
    equal(state.app.sourceLoading,true)
    local _,text=card(state,"purge-before-discovery-preview")
    containsText(text,"Previous snapshot revision installed-v2")
    action(state.app,{type="purgePublic",sourceId="fixture_pack"})
    local _,cleared,row=card(state,"purge-before-discovery-cleared")
    equal(row.previousSnapshot,nil);equal(row.coverage,nil);equal(row.contentHash,nil);equal(row.checkedAtMs,nil);equal(row.lastAttemptAtMs,nil)
    equal(row.datasetVersion,"installed-v2");equal(row.datasetDate,"2026-11-10")
    containsText(cleared,"Data revision installed-v2");containsText(cleared,"Coverage No validated coverage metadata is available.")
    lacksText(cleared,"Retained snapshot coverage");lacksText(cleared,"Hours since successful check")
end)

test("a new pending check and purge preserve the attempted revision after an ordinary failed update",function()
    local state=fixedFixture()
    state.bridge.files[segmentFile]='{"records":[]}'
    state.hold=false;settle(state.app)
    local failedRow=source(state.app:view(),"fixture_pack")
    equal(failedRow.status,"error");equal(failedRow.datasetVersion,"valid-v1")
    equal(failedRow.manifest.datasetVersion,"installed-v2")
    action(state.app,{type="refreshSources",sourceIds={"fixture_pack"},revalidate=true})
    local _,text,row=card(state,"failed-update-before-discovery")
    equal(row.datasetVersion,"installed-v2");equal(row.datasetDate,"2026-11-10")
    containsText(text,"Data revision installed-v2");containsText(text,"Previous snapshot revision valid-v1")
    containsText(text,"Previous snapshot content hash independent-fixed-content-hash")
    lacksText(text,"Retained data revision installed-v2")
    action(state.app,{type="purgePublic",sourceId="fixture_pack"})
    local _,cleared,purged=card(state,"failed-update-purged")
    equal(purged.datasetVersion,"installed-v2");equal(purged.datasetDate,"2026-11-10")
    equal(purged.previousSnapshot,nil);equal(purged.coverage,nil);equal(purged.contentHash,nil);equal(purged.checkedAtMs,nil)
    containsText(cleared,"Data revision installed-v2");lacksText(cleared,"independent-fixed-content-hash")
end)

test("a malformed declared domain list stays an unknown installed declaration and leaves previous coverage inspectable",function()
    local state=fixedFixture({manifest={domains={"references",false}}})
    local _,text,row=card(state,"invalid-declared-domains")
    containsText(text,"Coverage No validated coverage metadata is available.")
    containsText(text,"Previous snapshot coverage");containsText(text,"1 references, 2 labels")
    lacksText(text,"Declared domains")
    equal(row.manifest.domains[2],false,"the original rejected descriptor must remain intact")
    containsText(text,"Invalid provider domain")
end)

if arg and arg[2] then
    local encoded=assert(Json.encode({captures=captures,passed=passed,failed=failed}))
    local file=assert(io.open(arg[2],"wb"));file:write(encoded);file:close()
end
print(string.format("Pending source metadata App, Storage, and UI forms. %d passed, %d failed",passed,failed))
if failed>0 then os.exit(1) end

