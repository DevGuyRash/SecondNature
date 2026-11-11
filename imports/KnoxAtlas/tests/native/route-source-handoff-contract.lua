local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/native/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local App = require "KnoxAtlas/App"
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

local function completedJob(key, result, delay, published)
    local cancelled, remaining = false, delay or 0
    return {key=key, priority=5, signature=key,
        cancel=function() cancelled=true end,
        step=function()
            if cancelled then return {done=true, error="cancelled"} end
            if remaining > 0 then remaining=remaining-1; return {done=false, progress=0} end
            if published then published();published=nil end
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
        gameHours=10, records=copy(records or {}), files={}, position=point(0), requestedProfiles={},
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


local function pending(app,key)
    for _,entry in ipairs(app.scheduler.jobs) do if entry.job.key==key then return entry end end
end

local function advance(app,predicate,reason)
    for _=1,10000 do
        if predicate() then return end
        app.scheduler:tick(100,1)
    end
    error("fixture work limit exceeded: "..reason)
end

local function fixture()
    local bridge=bridgeFixture()
    bridge.generation=1
    function bridge:mapJob()
        local points=self.detour and {point(20),point(20,30),point(80,30),point(80)} or {point(0),point(100)}
        local road={id="road:main",name=self.generation==1 and nil or "Main Street",sourceId="local_streets",mapSignature="fixture-map",width=10,points=points}
        local generation=self.generation
        return completedJob("native-roads",{roads={road},signature="source-"..generation,
            geometrySignature=self.detour and "detour-corridor" or "straight-corridor",sourceState=generation==1 and "verified_nav_labels_pending" or "verified_native_source",coverage={state="fixture"}},0,function()
                if self.publishedGeneration~=generation then self.mapRevision=self.mapRevision+1;self.publishedGeneration=generation end
            end)
    end
    local io=fixtureIO()
    local app=App.new(bridge,store(io,bridge:scope()),{global={["map.reveal"]="full",["route.order"]="preserve"}})
    settle(app);app:attachMap({width=100,height=100});settle(app)
    action(app,{type="createPlan",targets={{id="finish",point=point(80)}},origin={mode="fixed",point=point(20)}})
    settle(app)
    equal(app.calculation.distanceTiles,60,"the initial independent straight corridor is sixty tiles")
    return app,bridge
end

local function hold(app,key)
    advance(app,function() return app.routeRequests[key] and app.routeRequests[key].phase=="calculation" end,"requested calculation")
    local entry=assert(pending(app,key))
    for index,value in ipairs(app.scheduler.jobs) do if value==entry then table.remove(app.scheduler.jobs,index);break end end
    local result
    for _=1,10000 do
        local state=entry.job.step(128)
        if state.done then assert(not state.error,state.error);result=state.result;break end
    end
    assert(result,"the held real calculation must complete")
    return entry,result
end

local function upgrade(app,bridge,detour)
    bridge.generation=bridge.generation+1;bridge.detour=detour
    local before=app.roadRequest
    app:attachMap(app.mapUI,true)
    advance(app,function() return app.roadRequest~=before end,"new source publication before road index")
    assert(app.roadInputs~=app.roadGeometrySignature,"the source is new while the road index still belongs to the previous snapshot")
end

local function finish(app)
    local view=settle(app)
    equal(app.scheduler.failed,0,"all real App publications succeed")
    return view
end

test("an active route retains requested priority through a label publication and rejects its older completion",function()
    local app,bridge=fixture()
    local previous=app.calculation
    action(app,{type="calculate"})
    local entry,result=hold(app,"route-calculate")
    local oldRequest=app.routeRequests["route-calculate"]
    upgrade(app,bridge,false)
    local replacement=assert(app.routeRequests["route-calculate"])
    assert(replacement~=oldRequest,"the new snapshot owns a new completion identity")
    equal(replacement.phase,"graph");equal(pending(app,"road-map-index").job.priority,2)
    equal(app.calculation,previous,"previous guidance remains visible during current indexing")
    entry.completed(result,nil)
    equal(app.routeRequests["route-calculate"],replacement,"an obsolete completion cannot clear the current intent")
    equal(app.calculation,previous,"an obsolete completion cannot publish during the index gap")
    advance(app,function() return app.roadInputs==app.roadGeometrySignature end,"current road index")
    equal(pending(app,"route-graph").job.priority,2,"the current graph retains requested priority")
    equal(app.graphBuild.requested,true)
    finish(app)
    equal(app.calculation.distanceTiles,60);equal(app.calculation.graphSignature,app.graph.signature)
    assert(app:view().status~="Route requested; waiting for street data" and app:view().status~="Route requested; building the street graph","finished work cannot report a street-data wait")
    app:shutdown()
end)

test("a candidate preview retains its identity and scoped intent until explicit Apply",function()
    local app,bridge=fixture()
    local previous=app.calculation
    local original=app.plan.stops[1].label
    action(app,{type="previewEdit",scope={kind="all"},
        edit={type="updateStop",stopId=app.plan.stops[1].id,changes={label="Label upgrade candidate"}}})
    local entry,result=hold(app,"route-preview")
    local before=app.routeRequests["route-preview"]
    local previewId=app.preview.id
    upgrade(app,bridge,false)
    local current=app.routeRequests["route-preview"]
    assert(current~=before);equal(current.previewId,previewId);equal(current.scope.kind,"all")
    equal(current.candidate,before.candidate);equal(app.preview.id,previewId)
    equal(app.plan.stops[1].label,original);equal(app.calculation,previous)
    entry.completed(result,nil)
    equal(app.routeRequests["route-preview"],current)
    finish(app)
    equal(app.preview.status,"ready");equal(app.preview.id,previewId)
    equal(app.preview.plan.stops[1].label,"Label upgrade candidate")
    equal(app.plan.stops[1].label,original);equal(app.calculation,previous)
    equal(app.preview.calculation.graphSignature,app.graph.signature)
    assert(app:view().status~="Route requested; waiting for street data","finished preview cannot report a street-data wait")
    action(app,{type="applyPreview",previewId=previewId})
    equal(app.plan.stops[1].label,"Label upgrade candidate")
    app:shutdown()
end)

test("a retained-leg preview keeps its requested scope and reports the incompatible source",function()
    local app,bridge=fixture()
    local original=app.plan.stops[1].label
    action(app,{type="previewEdit",scope={kind="selectedLeg",legId="leg-1"},
        edit={type="updateStop",stopId=app.plan.stops[1].id,changes={label="Scoped candidate"}}})
    local entry,result=hold(app,"route-preview")
    local previewId=app.preview.id
    upgrade(app,bridge,false)
    equal(app.routeRequests["route-preview"].scope.kind,"selectedLeg")
    equal(app.routeRequests["route-preview"].scope.legId,"leg-1")
    entry.completed(result,nil);finish(app)
    equal(app.preview.id,previewId);equal(app.preview.status,"conflict")
    local incompatible=false
    for _,conflict in ipairs(app.preview.conflicts or {}) do if conflict.code=="stale_retained_graph" then incompatible=true end end
    assert(incompatible,"a new source cannot silently reuse incompatible retained geometry or widen the requested scope")
    equal(app.plan.stops[1].label,original)
    app:shutdown()
end)

test("an optimization preview remains an explicit preview through a label publication",function()
    local app,bridge=fixture()
    local previous=app.calculation
    action(app,{type="optimize"})
    local entry,result=hold(app,"route-preview")
    local previewId=app.preview.id
    upgrade(app,bridge,false)
    equal(app.routeRequests["route-preview"].optimize,true)
    entry.completed(result,nil);finish(app)
    equal(app.preview.id,previewId);equal(app.preview.kind,"optimization");equal(app.preview.status,"ready")
    equal(app.calculation,previous)
    app:shutdown()
end)

test("a material road change waits for current geometry and never republishes the straight result",function()
    local app,bridge=fixture()
    action(app,{type="calculate"})
    local entry,result=hold(app,"route-calculate")
    upgrade(app,bridge,true)
    entry.completed(result,nil)
    equal(app.calculation.distanceTiles,60,"previous guidance remains visible until current output exists")
    finish(app)
    equal(app.calculation.distanceTiles,120,"the independent detour adds two thirty-tile vertical sections")
    equal(app.calculation.graphSignature,app.graph.signature)
    equal(app.nativeRoadGeometrySignature,"detour-corridor")
    app:shutdown()
end)

test("cancelled previews and changed vehicle intent cannot be revived by a source publication",function()
    for _,change in ipairs({"cancel","vehicle","plan","rebuild"}) do
        local app,bridge=fixture()
        action(app,{type="previewEdit",edit={type="updateStop",stopId=app.plan.stops[1].id,changes={label="Obsolete candidate"}}})
        local entry,result=hold(app,"route-preview")
        local previewId=app.preview.id
        if change=="cancel" then action(app,{type="cancelPreview"})
        elseif change=="vehicle" then bridge.vehicle={id="new-vehicle",definition="new-vehicle",minWidth=4}
        elseif change=="rebuild" then action(app,{type="rebuildLocal"})
        else action(app,{type="editPlan",edit={type="updateStop",stopId=app.plan.stops[1].id,changes={label="New current intent"}}}) end
        upgrade(app,bridge,false)
        assert(not app.routeRequests["route-preview"] or app.routeRequests["route-preview"].previewId==previewId and not app:_routeRequestCurrent(app.routeRequests["route-preview"]),"changed intent cannot acquire a new source-bound preview request")
        entry.completed(result,nil)
        finish(app)
        assert(not app.preview or app.preview.status~="ready","an old candidate cannot become applicable")
        if change=="plan" then equal(app.plan.stops[1].label,"New current intent") end
        equal(app.execution,nil)
        app:shutdown()
    end
end)

test("a queued trip survives the label upgrade but pause still cancels it",function()
    for _,cancel in ipairs({false,true}) do
        local app,bridge=fixture()
        app.calculation=nil
        action(app,{type="startTrip",mode="new"})
        local entry,result=hold(app,"route-calculate")
        assert(app.routeRequests["route-calculate"].startTrip)
        upgrade(app,bridge,false)
        if cancel then action(app,{type="pauseTrip"}) end
        entry.completed(result,nil)
        finish(app)
        if cancel then equal(app.execution,nil)
        else assert(app.execution and app.execution.status=="active","the same requested first trip starts after current route publication") end
        app:shutdown()
    end
end)

test("requests waiting for native data or a graph continue with the matching source",function()
    for _,phase in ipairs({"native","graph"}) do
        local app,bridge=fixture()
        if phase=="native" then
            bridge.generation=2;app:attachMap(app.mapUI,true)
        else
            app.graph=nil;app:buildGraph()
        end
        action(app,{type="calculate",preview=true})
        if phase=="native" then
            advance(app,function() return app.roadRequest==2 end,"requested native publication")
        else upgrade(app,bridge,false) end
        equal(app.routeRequests["route-preview"].phase,"graph")
        equal(pending(app,"road-map-index").job.priority,2)
        finish(app)
        equal(app.preview.status,"ready");equal(app.preview.calculation.distanceTiles,60)
        app:shutdown()
    end
end)

assert(failed==0,tostring(failed).." source handoff contract checks failed")
return "PASS "..passed.." native App source handoff contracts"
