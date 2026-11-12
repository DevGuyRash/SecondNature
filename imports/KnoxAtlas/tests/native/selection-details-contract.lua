local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local App = require "KnoxAtlas/App"
local Candidates=require "KnoxAtlas/LocationCandidates"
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
    equal(state.app.results.rows[1].detailsPending,true);equal(state.app.results.rows[1].locationsComplete,nil)
    equal(state.app.results.facets.map.partialReason,"joined_locations_not_prepared")
    equal(state.app.results.facets.map.unpreparedCount,305)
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

test("Off-page location preparation retains old query witnesses and colocated location identities",function()
    local state=scenario()
    action(state.app,{type="inspect",id="item:detail-300"})
    equal(state.app.inspector.detailsPending,true)
    local details=prepare(state,{"item:detail-301"},"old-query")
    equal(state.app.inspector.entity.id,"item:detail-300");equal(state.app.inspector.detailsPending,nil)
    equal(Candidates.count(state.app.inspector.entity.locationCandidates),2,"Concurrent preparation must not abandon the inspector detail request")
    local row=details.rows[1]
    equal(row.id,"item:detail-301");equal(row.locationCount,1);equal(Candidates.count(row.locationCandidates),2);equal(row.requiresLocationChoice,true)
    local candidates={};for _,candidate in Candidates.iter(row.locationCandidates) do candidates[candidate.locationId]=candidate end
    equal(candidates["room:detail-a"].approachRequired,true);equal(candidates["room:detail-a"].approachStatus,"requires_review")
    equal(candidates["room:detail-a"].approachReason,"Fixture requires review")
    equal(candidates["room:detail-b"].approach.x,18);equal(candidates["room:detail-b"].approachStatus,"available")
    assert(#row.matchedBy>0 and assert(Json.encode(row.matchedBy)):find('"value":"item"',1,true),"The held query witness must remain kind=item after current query becomes kind=room")
    action(state.app,{type="pinSelection",ids={row.id},locations={{id=row.id,point=point(20),locationId="room:detail-a"}},selectionContextToken=details.contextToken})
    equal(state.app.annotations[row.id].point.x,20);equal(state.app.annotations[row.id].locationId,"room:detail-a")
    rejected(state.app,{type="pinSelection",ids={row.id},locations={{id=row.id,point=point(20),locationId="room:unrelated"}},selectionContextToken=details.contextToken})
    rejected(state.app,{type="pinSelection",ids={"item:detail-302"},locations={{id="item:detail-302",point=point(20),locationId="room:detail-a"}}})
    equal(state.app.annotations["item:detail-302"],nil,"An unprepared item cannot borrow an unrelated supplied location identity")
    local nextDetails=prepare(state,{"item:detail-302"},"next-slice")
    equal(nextDetails.contextToken,details.contextToken,"Slices of one held selection share a stable context token")
    action(state.app,{type="showSelection",ids={"item:detail-302"},selectionContextToken=nextDetails.contextToken})
    equal(#state.app.shownIds,1);equal(state.app.shownIds[1],"item:detail-302")
    state.app:shutdown()
end)

test("Detail preflight is bounded and invalidation preserves the request error",function()
    local state=scenario()
    local ids={};for index=1,101 do ids[index]=string.format("item:detail-%03d",index) end
    rejected(state.app,{type="prepareSelectionDetails",ids=ids,requestId="too-many"})
    equal(state.app:view().selection.details.status,"error");equal(state.app:view().selection.details.requestId,"too-many")
    action(state.app,{type="prepareSelectionDetails",ids={"item:detail-305"},requestId="invalidated"})
    action(state.app,{type="select",ids={"item:detail-001"},selected=false})
    local details=state.app:view().selection.details
    equal(details.requestId,"invalidated");equal(details.status,"error");equal(#details.rows,0)
    settle(state.app);equal(state.app:view().selection.details.status,"error","Canceled completion must not restore ready details")
    local ready=prepare(state,{"item:detail-305"},"profile-fence")
    action(state.app,{type="setSetting",key="privacy.profile",value="detail-other-profile",layer="global"})
    equal(state.app:view().selection.details.requestId,"profile-fence");equal(state.app:view().selection.details.status,"error")
    rejected(state.app,{type="showSelection",ids={"item:detail-305"},selectionContextToken=ready.contextToken})
    state.app:shutdown()
end)

test("Bounded slices retain at most one route-sized detail cache",function()
    local state=scenario()
    local token
    for first=1,305,100 do
        local ids={};for index=first,math.min(first+99,305) do ids[#ids+1]=string.format("item:detail-%03d",index) end
        local details=prepare(state,ids,"slice-"..first)
        token=token or details.contextToken;equal(details.contextToken,token)
        assert(#state.app._preparedOrder<=300)
    end
    equal(#state.app._preparedOrder,300);equal(state.app._preparedRows["item:detail-001"],nil)
    equal(#state.app:view().selection.details.rows,5)
    rejected(state.app,{type="pinSelection"})
    state.app:shutdown()
end)
test("Settings changes cancel explicit preparation before captured visibility can run",function()
    local state=scenario()
    local samples=0
    function state.bridge:isExplored() samples=samples+1;return true end
    local token=state.app:view().selection.token
    action(state.app,{type="prepareSelectionDetails",ids={"item:detail-305"},requestId="settings-window",selectionToken=token})
    equal(state.app:view().selection.details.status,"pending")
    action(state.app,{type="setSetting",key="map.reveal",value="full",scope="session"})
    equal(state.app:view().selection.details.requestId,"settings-window");equal(state.app:view().selection.details.status,"error")
    assert(state.app:view().selection.token~=token)
    settle(state.app);equal(state.app:view().selection.details.status,"error");equal(samples,0)
    equal(state.app._preparedRows["item:detail-305"],nil)
    rejected(state.app,{type="showSelection",ids={"item:detail-305"},selectionToken=token})
    state.app:shutdown()
end)

test("Inspector requests cancel on settings changes and can be explicitly retried",function()
    local state=scenario()
    action(state.app,{type="inspect",id="item:detail-305"})
    equal(state.app.inspector.detailsPending,true)
    action(state.app,{type="setSetting",key="map.reveal",value="full",scope="session"})
    equal(state.app.inspector.entity.id,"item:detail-305");equal(state.app.inspector.detailsPending,nil)
    assert(state.app.inspector.detailsError)
    settle(state.app);equal(state.app.inspector.detailsPending,nil)
    action(state.app,{type="inspect",id="item:detail-305"});settle(state.app)
    equal(state.app.inspector.locationsPrepared,true);equal(Candidates.count(state.app.inspector.entity.locationCandidates),2)
    state.app:shutdown()
end)

test("Clear selection drops references and pending mutations while keeping authored state",function()
    local state=withRoads(scenario())
    action(state.app,{type="addWaypoint",name="Keep this pin",point=point(50)});settle(state.app)
    local waypoint=state.app.waypoints[1]
    action(state.app,{type="createPlan",targets={{id="room:detail-a",locationId="room:detail-a",target=point(20),approach=point(18)}},origin={mode="current"}});settle(state.app)
    local plan=state.app.plan
    action(state.app,{type="showSelection",ids={"room:detail-a"}})
    local shown=state.app.shownIds
    action(state.app,{type="inspect",id="item:detail-300"})
    local inspector=state.app.inspector
    action(state.app,{type="prepareSelectionDetails",ids={"item:detail-305"},requestId="clear-window"})
    action(state.app,{type="selectAll"})
    action(state.app,{type="batchTag",tags={"cancelled"}})
    action(state.app,{type="saveCollection",name="Cancelled collection"})
    local query=state.app.results
    local token=state.app:view().selection.token
    action(state.app,{type="clearSelection"})
    equal(state.app:view().selection.count,0);equal(state.app.pendingSelection,nil)
    equal(#state.app.selectionRefs.parts,0);equal(#state.app._preparedOrder,0)
    equal(state.app.results,query);equal(state.app.inspector,inspector);equal(state.app.shownIds,shown)
    equal(state.app.plan,plan);equal(state.app.waypoints[1],waypoint)
    assert(state.app:view().selection.token~=token)
    equal(state.app:view().selection.details.requestId,"clear-window");equal(state.app:view().selection.details.status,"error")
    settle(state.app);equal(state.app:view().selection.count,0);equal(#state.app.collections,0)
    equal(state.app.annotations["item:detail-305"],nil)
    rejected(state.app,{type="showSelection",ids={"item:detail-305"},selectionToken=token})
    action(state.app,{type="inspect",id="item:detail-300"});settle(state.app)
    equal(state.app.inspector.locationsPrepared,true);equal(Candidates.count(state.app.inspector.entity.locationCandidates),2)
    state.app:shutdown()
end)
test("Native heavy definitions prepare one hundred rows and retain three hundred",function()
    local Catalog=require "KnoxAtlas/Catalog"
    local Native=require "KnoxAtlas/NativeLocations"
    local Scheduler=require "KnoxAtlas/Scheduler"
    local geometry=Native.builder("fixture-map","fixture-native",nil,10001)
    geometry.beginBuilding("building:fixture-map:1",0,0,30000,30)
    for index=1,10000 do geometry.addRoom("room:fixture-map:"..index,"kitchen",index*2,20,0,1) end
    geometry.endBuilding({"kitchen"})
    local recordSource=Catalog.recordSource(geometry.finish("heavy-native-geometry"))
    local records,relations,ids={},{},{}
    for index=1,300 do
        local id="item:heavy:"..index
        ids[index]=id;records[#records+1]=entity(id,"Heavy definition "..index,nil,"definition")
        relations[#relations+1]={id=id..":class",from=id,to="location_class:heavy",kind="possible_source"}
    end
    records[#records+1]={id="location_class:heavy",kind="location_class",name="Kitchen selector",
        properties={selector="room_type",targetKind="room",roomType="kitchen"}}
    local groups=Catalog.relationGroups({version=1,count=10000,nativeSourceId="local_game",nativeSignature="heavy-native-geometry",
        byFrom={["location_class:heavy"]={1}},groups={{from="location_class:heavy",roomType="kitchen",count=10000,
            prefix="fixture-class-room:",applicability="matched",certainty="class_match_not_container_presence",conditions={}}}})
    local bridge=bridgeFixture()
    bridge.telemetry=function() return nil end
    function bridge:catalogJob()
        return Scheduler.job("local-catalog",5,"heavy-native-fixture",function()
            return {sourceId="local_game",signature="heavy-native-fixture",manifest={sourceClass="local",lineageId="fixture-native"},
                recordSource=recordSource,records=records,relations=relations,relationGroups=groups,
                coverage={state="complete",definitions="complete",locations="complete"}}
        end)
    end
    local state=world({bridge=bridge,global={["library.autosaveSeconds"]=3600}})
    local app=state.app
    local function settled()
        for _=1,500000 do
            app:tick()
            if #app.scheduler.jobs==0 and not app.nativePending and not app.searchPending then return end
        end
        error("The native heavy fixture did not settle")
    end
    action(app,{type="query",text="kind = item"});settled()
    equal(app.results.total,300);equal(app.results.selectionComplete,true)
    action(app,{type="selectAll"});settled()
    for first=1,300,100 do
        local batch={}
        for index=first,first+99 do batch[#batch+1]=ids[index] end
        action(app,{type="prepareSelectionDetails",ids=batch,requestId="heavy-"..first});settled()
        local details=app:view().selection.details
        equal(details.status,"ready");equal(details.preparedCount,100)
        for index,row in ipairs(details.rows) do
            equal(row.id,batch[index]);equal(row.locationCount,256);equal(Candidates.count(row.locationCandidates),256)
            equal(row.locationsComplete,false);equal(row.requiresLocationChoice,true);equal(row.point,nil)
            for number,candidate in Candidates.iter(row.locationCandidates) do
                equal(candidate.locationId,"room:fixture-map:"..number)
                equal(candidate.point.x,number);equal(candidate.point.y,10);equal(candidate.point.z,0)
                equal(candidate.point.mapId,"fixture-map");equal(candidate.possible,true);equal(candidate.approachRequired,true)
                equal(candidate.category,nil)
                equal(#candidate.placementEvidence,1);equal(candidate.placementEvidence[1].evidence,"placement")
                equal(#candidate.relationIds,2);equal(candidate.relationIds[1],row.id..":class")
                equal(candidate.relationIds[2],"fixture-class-room:"..number)
            end
        end
        equal(#app._preparedOrder,first+99)
    end
    equal(app:view().selection.count,300)
    action(app,{type="clearSelection"});equal(app:view().selection.count,0);equal(#app._preparedOrder,0)
    app:shutdown()
end)

assert(failed==0,failed.." selection detail consumer failures")
return "PASS actual App bounded selection detail preflight, old witnesses, identity binding and invalidation"
