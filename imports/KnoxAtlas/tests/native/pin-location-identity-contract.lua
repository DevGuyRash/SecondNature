local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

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
    function bridge:inventoryObservation() return {events={}} end
    function bridge:takeInspectionEvents() return {} end
    function bridge:endInspection() end
    function bridge:releaseInspectionBindings() end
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

local function queued(view, key)
    for _,job in ipairs(view.diagnostics.jobs.queued) do if job.key==key then return true end end
    return false
end

local function visibleInspection(state, id, item)
    return {visible=true,scopeId=state.bridge.identity.id,locator={id=id,x=30,y=0,z=0,mapId="fixture-map",
        objectIndex=1,containerIndex=0,objectType="crate",sprite="fixture-crate",generation="one"},
        identityQuality="verified",origin="natural",containerKind="fixture",containerClass="crate",buildingId="fixture-building",
        gameHours=10,sessionMs=state.bridge.sessionMs+2000,inspectionStartedSessionMs=0,sessionId="fixture-session",
        inspectionId=id,sync="verified",settled=true,counts={[item]=1}}
end

local function scenario()
    local records,relations={},{}
    for index=1,305 do
        local id=string.format("item:detail-%03d",index)
        records[#records+1]=entity(id,"Detail item "..index)
        for _,suffix in ipairs({"a","b"}) do relations[#relations+1]={id=id..":source:"..suffix,from=id,to="room:detail-"..suffix,kind="possible_source"} end
    end
    local a=entity("room:detail-a","Room A",20,"placement");a.kind="room";a.properties={category="office",approachRequired=true,approachStatus="requires_review",approachReason="Fixture requires review"}
    local b=entity("room:detail-b","Room B",20,"placement");b.kind="room";b.approach=point(18);b.properties={category="office",approachRequired=true,approachStatus="available"}
    records[#records+1]=a;records[#records+1]=b
    local unrelated=entity("room:unrelated","Unrelated room",20,"placement");unrelated.kind="room";records[#records+1]=unrelated
    local bridge=bridgeFixture(records)
    function bridge:catalogJob()
        return completedJob("local-catalog",{sourceId="local_game",signature="detail-native",manifest={sourceClass="local",lineageId="fixture-native-data"},records=copy(records),relations=copy(relations),coverage={state="fixture"}})
    end
    local state=world({bridge=bridge,global={["search.pageSize"]=10}})
    action(state.app,{type="query",text="kind = item"});settle(state.app)
    equal(state.app.results.total,305);equal(#state.app.results.rows,10)
    action(state.app,{type="selectAll"});settle(state.app);equal(state.app:view().selection.count,305)
    action(state.app,{type="query",text="kind = room"});settle(state.app);equal(state.app.results.total,3)
    return state
end
local function prepare(state,ids,requestId)
    action(state.app,{type="prepareSelectionDetails",ids=ids,requestId=requestId});settle(state.app)
    local details=state.app:view().selection.details
    equal(details.requestId,requestId);equal(details.status,"ready");equal(details.preparedCount,#ids)
    return details
end

local state=scenario()
local details=prepare(state,{"item:detail-301"},"pin-location")
action(state.app,{type="pinSelection",ids={"item:detail-301"},locations={{id="item:detail-301",point=point(20),locationId="room:detail-a"}},selectionContextToken=details.contextToken})
settle(state.app)
state.app:shutdown()
local restored=withRoads(world({bridge=state.bridge,io=state.io,global={["search.pageSize"]=10}}))
equal(restored.app.annotations["item:detail-301"].locationId,"room:detail-a")
action(restored.app,{type="query",text='"Detail item 301"'});settle(restored.app)
equal(restored.app.results.total,1)
local privateClaim
for _,claim in ipairs(restored.app.results.rows[1].entity.claims) do if claim.sourceId=="knoxatlas:private" then privateClaim=claim end end
equal(assert(privateClaim).locationId,"room:detail-a");equal(privateClaim.evidence,"annotation");equal(privateClaim.point.x,20)
action(restored.app,{type="select",ids={"item:detail-301"}})
action(restored.app,{type="createPlan",ids={"item:detail-301"}})
local view=settle(restored.app)
equal(view.plan.stops[1].targetId,"item:detail-301");equal(view.plan.stops[1].locationId,"room:detail-a")
equal(view.plan.stops[1].approachRequired,true);equal(view.plan.calculation.feasible,false);equal(view.plan.calculation.conflicts[1].code,"approach_required")
rejected(restored.app,{type="createPlan",targets={{id="item:detail-301",locationId="room:unrelated",target=point(20)}}})
rejected(restored.app,{type="createPlan",targets={{id="item:detail-302",locationId="room:detail-a",target=point(20)}}})
restored.app:shutdown()
return "PASS public pin storage restoration retains native source identity and implicit route approach requirements"
