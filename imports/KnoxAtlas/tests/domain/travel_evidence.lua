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


local Bridge=require "KnoxAtlas/Bridge"
local Tracker=require "KnoxAtlas/TravelTracker"
local Learning=require "KnoxAtlas/Learning"

test("App cold-start vehicle route context stays empty without walking graph roads",function()
    local state=withRoads(world())
    state.bridge.vehicle={id="car",definition="Base.Car",mass=1000,towing=false,towed=false}
    state.app.graph.roads=setmetatable({},{__index=function() error("cold-start traversed roads") end})
    local context=state.app:context(nil,state.bridge:telemetry())
    local count=0; for _ in pairs(context.edgeCosts) do count=count+1 end; equal(count,0); equal(context.travelModel,nil); equal(context.fuelModel,nil)
end)

test("compatible sparse history keeps the routing consumer on distance costs",function()
    local tracker=Tracker.new({kind="travel",scopeId="world",revision=1,parents={},groups={}})
    local graph={signature="graph",roads=setmetatable({},{__index=function() error("sparse history traversed roads") end})}
    local context=tracker:routeContext(graph,{vehicle={definition="Base.Car",id="car"}},
        {scopeId="world",rulesSignature="rules",mapSignature="map"})
    local count=0; for _ in pairs(context.edgeCosts) do count=count+1 end; equal(count,0); equal(context.travelModel,nil); equal(context.fuelModel,nil)
end)

test("actual vehicle reads cache script definitions and keep absent values unknown",function()
    local massReads,definitionVersion=0,1
    local script={getScriptVersion=function() return definitionVersion end,getMass=function() massReads=massReads+1; return 1100 end,
        getExtents=function() return {x=function() return 2 end,y=function() return 1 end,z=function() return 4 end} end}
    local vehicle={getScript=function() return script end,getScriptName=function() return "Base.Car" end,
        getId=function() return 1 end,getPartCount=function() return 0 end,getMass=function() return 1234 end,
        getMaxSpeed=function() return 90 end,getEnginePower=function() return 4000 end}
    local bridge=Bridge.new()
    function bridge:player() return {getVehicle=function() return vehicle end,getX=function() return 0 end,getY=function() return 0 end,getZ=function() return 0 end} end
    local first=bridge:telemetry().vehicle
    local second=bridge:telemetry().vehicle
    equal(massReads,1); equal(first.scriptMass,1100); equal(first.mass,1234)
    equal(first.maxSpeed,90); equal(first.enginePower,4000); equal(first.engineForce,nil)
    equal(second.dimensions.length,4)
    definitionVersion=2
    bridge:telemetry();equal(massReads,2)
    bridge.modSignature="changed-definitions"
    bridge:telemetry(); equal(massReads,3)
    script={}; local absent=bridge:telemetry().vehicle
    equal(absent.scriptMass,nil); equal(absent.dimensions.width,nil)
end)


local Navigation=require "KnoxAtlas/Navigation"
local function near(a,b) assert(type(a)=="number" and math.abs(a-b)<0.00001,tostring(a).." != "..tostring(b)) end
local calibrationContext={vehicleClass="vehicle",vehicleDefinition="Base.Car",roadClass="road",towClass="none",
    rulesSignature="rules",mapSignature="map",vehicleSignature="healthy-car",loadSignature="unknown",distanceUnit="tile"}
local function forecast(model,id,seconds)
    return Learning.forecastRoute(model,{routeId=id or "route-A",scopeId="world",context=copy(calibrationContext),
        distanceTiles=100,expectedSeconds=seconds or 100,expectedFuel=1,fuelUnits="l",sessionMs=0,sessionId="held-out-session"})
end

test("App forwards qualified fuel observations to the actual traversal consumer",function()
    local state=world()
    function state.bridge:clock() return {sessionMs=self.sessionMs,wallMs=self.wallMs,gameHours=self.gameHours,
        activeSeconds=self.sessionMs/1000,multiplier=1,quality="verified_active_wall"} end
    function state.bridge:telemetry() return {position=copy(self.position),vehicle=copy(self.vehicle),sessionMs=self.sessionMs,
        sessionId="consumer-fuel-session",fuelObservation={fuelUnitsVerified=true,fuelQuantum=0.00001,
            fuelActionsKnown=true,refueled=0,removed=0},gameHours=self.gameHours} end
    function state.bridge:mapJob()
        local road={id="road:main",width=10,points={point(0),point(1000)},properties={class="road"}}
        return completedJob("local-roads",{roads={road},roadsById={[road.id]=road}})
    end
    state.bridge.vehicle={id="car",definition="Base.Car",mass=1000,engineCondition=100,engineRunning=true,
        speedKmHour=30,parts={Engine=100,GasTank=100},fuel=50,fuelCapacity=60,tankId="actual-item-generation",
        fuelUnits="l",fuelSynchronization="local",towing=false,towed=false}
    withRoads(state)
    action(state.app,{type="createPlan",targets={{point=point(900)}},origin={mode="current"}});settle(state.app)
    action(state.app,{type="startTrip"});settle(state.app)
    for tick=1,1300 do
        state.bridge.position=point(tick*0.4);state.bridge.vehicle.fuel=50-tick*0.004;state.app:tick()
    end
    local model=state.app.travel:serialize();local group
    for _,value in pairs(model and model.groups or {}) do group=value;break end
    assert(group and group.time.W>=1 and group.fuel.W>=1,"qualified App consumption must train fuel")
    near(group.fuel.mu,0.01)
    local view=state.app:view()
    assert(view.travelEstimate and view.travelEstimate.steadyMotion)
    equal(view.travelEstimate.uncertainty,nil)
    state.app:shutdown()
end)

test("App records a stored-before-departure forecast only after a complete valid route",function()
    local state=world()
    function state.bridge:clock() return {sessionMs=self.sessionMs,wallMs=self.wallMs,gameHours=self.gameHours,
        activeSeconds=self.sessionMs/1000,multiplier=1,quality="verified_active_wall"} end
    function state.bridge:telemetry() return {position=copy(self.position),vehicle=copy(self.vehicle),sessionMs=self.sessionMs,
        sessionId="route-evaluation-session",gameHours=self.gameHours} end
    function state.bridge:mapJob()
        local road={id="road:main",width=10,points={point(0),point(100)},properties={class="road"}}
        return completedJob("local-roads",{roads={road},roadsById={[road.id]=road}})
    end
    state.bridge.vehicle={id="car",definition="Base.Car",mass=1000,engineCondition=100,engineRunning=true,
        speedKmHour=30,parts={Engine=100,GasTank=100},towing=false,towed=false}
    withRoads(state)
    local diagnostic=state.app.travel:sample(state.bridge:telemetry(),state.bridge:clock(),
        {scopeId=state.app.scope.id,rulesSignature=state.app.scope.rules,mapSignature=state.app.scope.maps,
            roadId="road:main",roadClass="road",mapMatchVerified=true,ambiguous=false,learnFuel=false})
    local model
    for i=1,3 do
        model=Learning.updateTravel(model,{id="seed"..i,clusterId="seed"..i,scopeId=state.app.scope.id,
            sessionId="historical-seed",context=diagnostic.diagnostics.modelContext,completed=true,
            clockBasis="active_wall",mapMatch="verified",activeSeconds=20,distanceTiles=100,
            sessionStartMs=(i-1)*20000,sessionEndMs=i*20000,learnFuel=false})
    end
    state.app.travel.model=model;state.app.travelModel=model
    action(state.app,{type="createPlan",targets={{point=point(100)}},origin={mode="current"}});settle(state.app)
    near(state.app.calculation.expectedSeconds,20)
    action(state.app,{type="startTrip"});settle(state.app)
    for tick=1,400 do state.bridge.position=point(tick*0.25);state.app:tick() end
    equal(state.app.execution.status,"finished")
    assert(state.app.travel.routeDiagnostics and state.app.travel.routeDiagnostics.accepted)
    local saved=state.app.travel:serialize();local count=0
    for _,group in pairs(saved.routeEvaluation.groups) do count=count+#group.timeErrors end
    equal(count,1)
    equal(state.app:view().travelEstimate.uncertainty,nil)
    state.app:shutdown()
end)

test("held-out errors stay scoped to whole routes and compatible vehicle contexts",function()
    local model
    for index,actual in ipairs({90,100,110,120,130}) do
        local f=forecast(model)
        local report
        model,report=Learning.recordRoute(model,{id="trip"..index,scopeId="world",sessionId="held-out-session",forecast=f,completed=true,valid=true,
            sessionStartMs=0,sessionEndMs=200000,activeSeconds=actual,distanceTiles=100,
            fuelVerified=true,fuel=actual/100,fuelUnits="l"})
        assert(report.accepted)
    end
    local f=forecast(model)
    near(f.uncertainty.lower,90);near(f.uncertainty.upper,130);equal(f.uncertainty.count,5)
    near(f.fuelUncertainty.lower,0.9);near(f.fuelUncertainty.upper,1.3)
    equal(forecast(model,"route-B").uncertainty,nil)
    local changed=copy(calibrationContext);changed.mapSignature="other-map"
    equal(Learning.forecastRoute(model,{routeId="route-A",scopeId="world",context=changed,expectedSeconds=100}).uncertainty,nil)
    local duplicate,report=Learning.recordRoute(model,{id="trip1",scopeId="world",sessionId="held-out-session",forecast=f,completed=true,valid=true,
        sessionStartMs=0,sessionEndMs=200000,activeSeconds=100,distanceTiles=100})
    equal(report.accepted,false);equal(forecast(duplicate).uncertainty.count,5)
    local invalid=copy(f);invalid.createdSessionMs=1
    local _,rejected=Learning.recordRoute(model,{id="future",scopeId="world",sessionId="held-out-session",forecast=invalid,completed=true,valid=true,
        sessionStartMs=0,sessionEndMs=200000,activeSeconds=100,distanceTiles=100})
    equal(rejected.accepted,false)
end)

test("route forecasts exclude planned dwell and separate chosen steady cruise",function()
    local tracker=Tracker.new()
    local calc={signature="route",graphSignature="graph",feasible=true,distanceTiles=100,expectedSeconds=50,
        fuel=1,fuelUnits="l",plannedDwellSeconds=30,legs={}}
    local telemetry={sessionMs=0,chosenCruiseTilesPerSecond=10,vehicle={id="car",definition="Base.Car"}}
    local result=tracker:calculationEstimate(calc,telemetry,{scopeId="world",rulesSignature="rules",mapSignature="map"})
    near(result.expectedSeconds,50);near(result.steadyMotion.seconds,10)
    near(result.plannedDwellSeconds,30);near(result.includingDwellSeconds,80)
    equal(result.uncertainty,nil)
end)

test("repeated anomalies require independent encounters and explicit App review",function()
    local state=withRoads(world())
    createPlan(state)
    local planBefore=assert(Json.encode(state.app.plan))
    local observations={}
    for i=1,3 do observations[i]={anomalyKind="missed_turn",source="validated_navigation_observation",
        encounterId="encounter"..i,sessionId="session",roadId="road:main",targetRoadId="road:turn",
        mapSignature=state.app.scope.maps,point=point(20),meaning="Deviation after a planned turn; cause unknown."} end
    local context={scopeId=state.app.scope.id,mapSignature=state.app.scope.maps}
    assert(state.app.travel:observeAnomalies({observations[1]},context))
    equal(#state.app.travel:proposals(),0)
    equal(state.app.travel:observeAnomalies({observations[1]},context),false)
    assert(state.app.travel:observeAnomalies({observations[2],observations[3]},context))
    state.app:publish()
    local proposal=state.app:view().travelProposals[1];assert(proposal and proposal.observations==3)
    equal(proposal.status,"proposed")
    action(state.app,{type="resolveTravelProposal",id=proposal.id,decision="accept"})
    equal(state.app:view().travelProposals[1].status,"accepted_for_source_review")
    equal(assert(Json.encode(state.app.plan)),planBefore)
    state.app:flush();settle(state.app)
    local restored=Tracker.new(state.app.travel:serialize())
    equal(restored:proposals()[1].explicitUserReview,true)
    state.app:shutdown()
end)

test("bounded anomaly retention preserves accepted source-review notes",function()
    local tracker=Tracker.new()
    for index=1,33 do
        local events={}
        for encounter=1,3 do events[encounter]={anomalyKind="missed_turn",source="validated_navigation_observation",
            encounterId="encounter-"..index.."-"..encounter,sessionId="session",roadId="road"..index,
            targetRoadId="turn",mapSignature="map",point=point(index*100)} end
        assert(tracker:observeAnomalies(events,{scopeId="world",mapSignature="map"}))
        local proposals=tracker:proposals()
        if index<=32 then assert(tracker:resolveProposal(proposals[#proposals].id,"accept",index)) end
    end
    equal(#tracker:proposals(),32)
    for _,proposal in ipairs(tracker:proposals()) do equal(proposal.status,"accepted_for_source_review") end
    assert(tracker:proposalStatus().notRetained>0)
end)

local Routing=require "KnoxAtlas/Routing"
local function finish(job)
    for _=1,100000 do local state=job.step(32);if state.done then assert(not state.error,state.error);return state.result end end
    error("routing fixture exceeded work limit")
end
local function navigationRoad(id,points) return {id=id,width=6,points=points,properties={class="road"}} end
local function navigationFixture(roads,target)
    local graph=finish(Routing.graphJob(roads))
    local plan=assert(Routing.newPlan({target},{mode="fixed",point=point(0)},
        {alternativeCount=0,deviationDebounceMs=1000,rerouteCooldownMs=1000},{id="world"}))
    local calc=finish(Routing.calculateJob(graph,plan,{}));assert(calc.feasible)
    return assert(Navigation.start(plan,calc,{id="world"},"new")),calc
end
local function navSample(execution,calc,p,ms,heading)
    return Navigation.update(execution,calc,{position=p,headingDegrees=heading,inVehicle=true,sessionId="session",
        mapSignature="map"},{sessionMs=ms,multiplier=1})
end

test("real navigation emits turn difficulty only after a validated planned turn approach",function()
    local execution,calc=navigationFixture({navigationRoad("incoming",{point(0),point(20)}),
        navigationRoad("outgoing",{point(20),point(20,100)})},point(20,100))
    execution=navSample(execution,calc,point(0),0,0)
    execution=navSample(execution,calc,point(10),1000,0)
    execution=navSample(execution,calc,point(18),2000,0)
    assert(execution.pendingTurnEvidence)
    execution=navSample(execution,calc,point(35),3000,0)
    local guidance,reason
    execution,guidance,reason=navSample(execution,calc,point(36),4000,0)
    equal(reason,"deviation")
    local event
    for _,value in ipairs(guidance.events or {}) do if value.kind=="navigation_anomaly" then event=value end end
    assert(event and event.anomalyKind=="missed_turn" and event.roadId=="incoming" and event.targetRoadId=="outgoing")
    equal(event.source,"validated_navigation_observation")
    equal(event.mapSignature,"map")
    local uncertain=copy(execution);uncertain.pendingTurnEvidence=nil
    uncertain.lastRerouteMs=0;uncertain.deviationSince=0
    local _,unknown=navSample(uncertain,calc,point(37),6000,0)
    for _,value in ipairs(unknown.events or {}) do assert(value.kind~="navigation_anomaly") end
end)

test("real navigation labels sustained reversing near an approach as uncertain difficulty",function()
    local execution,calc=navigationFixture({navigationRoad("main",{point(0),point(100)})},point(100))
    execution=navSample(execution,calc,point(0),0,0)
    execution=navSample(execution,calc,point(90),1000,0)
    local guidance
    for index=1,4 do execution,guidance=navSample(execution,calc,point(90-index*0.5),1000+index*1000,0) end
    local event
    for _,value in ipairs(guidance.events or {}) do if value.kind=="navigation_anomaly" then event=value end end
    assert(event and event.anomalyKind=="approach_not_reached" and event.stopId)
    assert(event.meaning:find("unverified",1,true))
end)

assert(failed==0,"travel evidence failures: "..failed)
print("Passed "..passed.." travel evidence consumer checks")
