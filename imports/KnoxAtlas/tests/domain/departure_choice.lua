local root=(arg and arg[0] or ""):match("^(.*)/tests/domain/departure_choice.lua$") or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local App=require "KnoxAtlas/App"
local Routing=require "KnoxAtlas/Routing"
local Storage=require "KnoxAtlas/Storage"
local Json=require "KnoxAtlas/Json"
local classes={}
ISPanelJoypad={derive=function(self,name) local class=setmetatable({},{__index=self}); classes[name]=class; return class end}
getTextOrNull=function() return nil end
local originalRequire=require
require=function(name) if name:sub(1,5)=="ISUI/" then return true end; return originalRequire(name) end
require "KnoxAtlas/UI"
require=originalRequire
local passed=0
local function test(name,run) run(); passed=passed+1; print("PASS "..name) end
local function copy(value)
    if type(value)~="table" then return value end
    local result={}; for key,item in pairs(value) do result[key]=copy(item) end; return result
end
local function p(x,y,z) return {x=x,y=y,z=z==nil and 0 or z,mapId="fixture-map"} end
local function road(id,points,properties)
    return {id="road:"..id,name=id,sourceId="fixture",mapSignature="fixture-map",width=1,points=points,properties=properties or {}}
end
local function parallel()
    return {road("lower",{p(0,-1),p(20,-1)}),road("upper",{p(0,1),p(20,1)}),road("connector",{p(20,-1),p(20,1)})}
end
local function completed(key,result)
    return {key=key,priority=5,signature=key,cancel=function() end,step=function() return {done=true,result=copy(result),progress=1} end}
end
local function bridge(roads)
    local value={position=p(0,0),roads=roads or parallel(),mods={},build="fixture",mapRevision=0,sessionMs=0,wallMs=100000,gameHours=10,files={}}
    function value:scope() return {id="departure-fixture",world="fixture-world",generation="fixture-generation",character="fixture-character",
        maps="fixture-map",mods="fixture-mods",rules="fixture-rules",identityQuality="verified"} end
    function value:clock() return {sessionMs=self.sessionMs,wallMs=self.wallMs,gameHours=self.gameHours} end
    function value:wallNow() return self.wallMs end
    function value:advance() self.sessionMs=self.sessionMs+50; self.wallMs=self.wallMs+50 end
    function value:capabilities() return {registry=true,streets=true} end
    function value:telemetry() return {position=copy(self.position),vehicle=copy(self.vehicle),sessionMs=self.sessionMs,gameHours=self.gameHours} end
    function value:inventoryObservation() return {events={}} end
    function value:takeInspectionEvents() return {} end
    function value:endInspection() end
    function value:releaseInspectionBindings() end
    function value:rules() return {} end
    function value:isExplored() return true end
    function value:explorationGrid() return 1,"fixture-unit-grid" end
    function value:readModFile(mod,path) return self.files[mod.."/"..path],"not_found" end
    function value:catalogJob() return completed("local-catalog",{sourceId="local_game",signature="fixture-catalog",records={},relations={},coverage={}}) end
    function value:mapJob() return completed("local-roads",{roads=self.roads,roadsById={},spatial={cellSize=100,cells={}},coverage={state="fixture"}}) end
    function value:shutdown() end
    return value
end
local function action(app,value)
    local ok,why=app:dispatch(value); assert(ok,value.type..". "..tostring(why)); return app:view()
end
local function reject(app,value)
    local ok,why=app:dispatch(value); assert(ok==false and type(why)=="string",value.type.." must explain its refusal"); return why
end
local function settle(app)
    local started=app:view().clock.sessionMs
    for _=1,10000 do
        app:tick()
        local view=app:view()
        assert(view.diagnostics.jobs.failed==0,Json.encode(view.diagnostics))
        if view.clock.sessionMs>=started+200 and #view.diagnostics.jobs.queued==0 then return view end
    end
    error("The public fixture did not settle within its work limit")
end
local function world(options)
    options=options or {}
    local b=options.bridge or bridge(options.roads)
    local files=options.files or {}
    local store=assert(Storage.new({read=function(path) return files[path],files[path] and nil or "not_found" end,
        write=function(path,text) files[path]=text; return true end,remove=function(path) files[path]=nil; return true end},b:scope()))
    local app=App.new(b,store,{global={["navigation.arrivalRadius"]=2,["route.objective"]="shortest",["route.inferConnectivity"]=options.infer==true}})
    settle(app); app:attachMap({width=100,height=100}); settle(app)
    return {app=app,bridge=b,files=files,storage=store}
end
local function create(state,origin,targets)
    action(state.app,{type="createPlan",origin=origin or {mode="current"},targets=targets or {{name="A",point=p(10,-1)}}})
    return settle(state.app)
end
local function candidate(departure,id)
    assert(departure,"The ambiguous departure must be answerable")
    for _,row in ipairs(departure.candidates) do if row.roadId=="road:"..id then return row end end
    error("The actual road is absent. "..id)
end
local function choose(app,id,preview)
    local view=app:view(); local departure=preview and view.previewDeparture or view.departure
    local row=candidate(departure,id)
    action(app,{type="chooseDeparture",requestId=departure.id,candidateId=row.id})
    return settle(app)
end
local function workspace(app)
    local work=setmetatable({app=app},{__index=classes.KnoxAtlasWorkspace})
    function work:form(title,fields,actions,description)
        local sheet={}; self.sheet=sheet; self.dialog={title=title,fields=fields,actions=actions,description=description}; return sheet
    end
    function work:browser(title,rows,activate,description,back)
        local sheet={}; self.sheet=sheet; self.browserView={title=title,rows=rows,activate=activate,description=description,back=back}; return sheet
    end
    function work:closeSheet() self.sheet=nil end
    return work
end
local function click(work,label,values)
    for _,entry in ipairs(work.dialog.actions) do if entry.label==label then return entry.run(values or {}) end end
    error("The public control is absent. "..label)
end
local function inspect(work,id,previewId)
    work:departureChoice(previewId)
    for _,row in ipairs(work.browserView.rows) do
        if row.candidate and row.candidate.roadId=="road:"..id then work.browserView.activate(row); return end
    end
    error("The candidate browser omitted "..id)
end
local function close(actual,expected) assert(type(actual)=="number" and math.abs(actual-expected)<0.000001,"Expected "..expected.." tiles, got "..tostring(actual)) end

test("public chooser inspects then confirms the ten-tile lower road with inference off and on",function()
    for _,inference in ipairs({false,true}) do
        local state=world({infer=inference}); local view=create(state); local app=state.app
        assert(view.plan.calculation.feasible==false and view.departure and not view.departure.overflow)
        local before=assert(Json.encode(app.plan)); local work=workspace(app)
        inspect(work,"lower")
        assert(app.execution==nil and app.calculation.feasible==false,"Inspection cannot activate or resolve the route")
        assert(app:view().inspector.road.geometry[1].y==-1,"The actual local segment must be highlighted")
        assert(click(work,"Show on map")==false and app.execution==nil)
        inspect(work,"lower"); assert(click(work,"Use for this departure")); view=settle(app)
        assert(view.plan.calculation.feasible and view.departure==nil and app.execution==nil)
        close(view.plan.calculation.distanceTiles,10)
        assert(view.plan.calculation.legs[1].edges[1].roadId=="road:lower")
        assert(assert(Json.encode(app.plan))==before,"The chooser must preserve reusable plan intent")
        assert(app.telemetry.roadId==nil and app.telemetry.roadIdentityVerified==nil)
        action(app,{type="calculate"}); view=settle(app)
        close(view.plan.calculation.distanceTiles,10); assert(view.departure==nil)
        work:changeDeparture(); settle(app); inspect(work,"upper"); assert(click(work,"Use for this departure")); view=settle(app)
        close(view.plan.calculation.distanceTiles,32)
        assert(view.plan.calculation.legs[1].edges[1].roadId=="road:upper","A different road at the same point cannot reuse the old first leg")
        app:shutdown()
    end
end)

test("an explicitly requested Start survives the second remaining calculation without manufacturing progress",function()
    local state=world(); create(state); local app=state.app
    local before=assert(Json.encode(app.plan))
    action(app,{type="startTrip",mode="new"})
    assert(app:view().departure.continuation=="start" and app.execution==nil)
    local work=workspace(app); inspect(work,"lower")
    assert(click(work,"Use and start requested trip")); local view=settle(app)
    assert(view.execution.status=="active" and view.plan.calculation.feasible and view.departure==nil)
    close(view.plan.calculation.distanceTiles,10)
    assert(view.plan.calculation.departureReceipt.roadId=="road:lower")
    assert(assert(Json.encode(app.plan))==before and not view.execution.reached[app.plan.stops[1].id])
    assert(view.execution.match==nil or view.execution.match.confidence~="validated")
    assert(Json.encode(view.execution.objectives)=="{}")
    assert(app.telemetry.roadId==nil and app.telemetry.roadIdentityVerified==nil)
    app:shutdown()
end)

test("cancelling a queued Start clears continuation and never activates guidance",function()
    local state=world(); create(state); local app=state.app
    action(app,{type="startTrip",mode="new"}); local departure=app:view().departure
    action(app,{type="cancelDeparture",requestId=departure.id}); settle(app)
    assert(app.execution==nil and app.pendingTrip==nil and app:view().departure==nil)
    reject(app,{type="chooseDeparture",requestId=departure.id,candidateId=candidate(departure,"lower").id})
    action(app,{type="calculate"}); settle(app); local view=choose(app,"lower")
    assert(view.execution==nil,"A later ordinary calculation must not inherit a cancelled Start")
    app:shutdown()
end)

test("fixed planning choices cannot authorize the live Start departure and cancellation leaves its trip paused",function()
    local state=world(); create(state,{mode="fixed",point=p(0,0)}); local app=state.app
    choose(app,"lower"); action(app,{type="startTrip",mode="new"}); local view=settle(app)
    assert(view.execution.status=="paused" and view.departure.originKind=="current" and view.departure.continuation=="start")
    action(app,{type="cancelDeparture",requestId=view.departure.id}); view=settle(app)
    assert(view.execution.status=="paused" and app.pendingTrip==nil and view.departure==nil)
    action(app,{type="calculate"}); settle(app); view=choose(app,"lower")
    assert(view.execution.status=="paused","Cancellation clears the second-stage activation")
    app:shutdown()
end)

test("movement before confirmation and during a selected job rejects stale activation",function()
    for _,during in ipairs({false,true}) do
        local state=world(); create(state); local app=state.app
        action(app,{type="startTrip",mode="new"}); local departure=app:view().departure
        local request={type="chooseDeparture",requestId=departure.id,candidateId=candidate(departure,"lower").id}
        if during then action(app,request) end
        state.bridge.position=p(0,0.01)
        if not during then reject(app,request) end
        local view=settle(app)
        assert(view.execution==nil and app.pendingTrip==nil and view.departure==nil)
        assert(not view.plan.calculation.feasible,"A selected result cannot publish after movement on the same floor")
        app:shutdown()
    end
end)

test("main and preview choices stay independent and moving before Apply invalidates only the reviewed candidate",function()
    local state=world(); create(state); local app=state.app
    local main=app:view().departure
    action(app,{type="previewEdit",edit={type="updateStop",stopId=app.plan.stops[1].id,changes={label="Reviewed A"}}}); local view=settle(app)
    local previewId=view.preview.id
    assert(view.departure.id==main.id and view.previewDeparture.id~=main.id)
    local work=workspace(app); work:previewActions()
    assert(click(work,"Choose departure road")==false); inspect(work,"lower",previewId)
    assert(click(work,"Use for this departure")==false); view=settle(app)
    assert(view.preview.status=="ready" and not view.plan.calculation.feasible and view.departure.id==main.id)
    close(view.preview.calculation.distanceTiles,10)
    state.bridge.position=p(0,0.01)
    reject(app,{type="applyPreview",previewId=previewId}); view=settle(app)
    assert(view.preview.status=="stale" and app.plan.stops[1].label=="A" and view.execution==nil)
    app:shutdown()
end)

test("changed candidate revisions, graph inputs, maps and context expire chooser identities",function()
    for _,change in ipairs({"candidate","plan","graph","maps","vehicle"}) do
        local state=world(); create(state); local app=state.app
        if change=="candidate" then action(app,{type="previewEdit",edit={type="updateStop",stopId=app.plan.stops[1].id,changes={label="Candidate A"}}}); settle(app) end
        local departure=change=="candidate" and app:view().previewDeparture or app:view().departure
        if change=="candidate" then app.preview.plan.revision=app.preview.plan.revision+1
        elseif change=="plan" then app.plan.revision=app.plan.revision+1
        elseif change=="graph" then app.graph.signature=app.graph.signature.."-changed"
        elseif change=="maps" then app.scope.maps="another-map"
        else state.bridge.vehicle={id="different",definition="different",minWidth=2} end
        reject(app,{type="chooseDeparture",requestId=departure.id,candidateId=candidate(departure,"lower").id})
        if change=="candidate" then assert(app:view().departure and app:view().previewDeparture==nil)
        else assert(app:view().departure==nil) end
        app:shutdown()
    end
end)

test("save, export and reconnect preserve current origin intent without a temporary road selection",function()
    local state=world(); create(state); choose(state.app,"lower"); local app=state.app
    action(app,{type="savePlan",name="Fixture"}); settle(app)
    local draft=assert(state.storage:load("draft")); local library=assert(state.storage:load("library"))
    assert(draft.plan.origin.mode=="current" and draft.plan.origin.point.roadId==nil)
    assert(assert(Json.encode(draft.plan))==assert(Json.encode(library.plans[1])))
    assert(draft.plan.departureReceipt==nil and draft.plan.departure==nil)
    action(app,{type="export",kind="plan",id=app.plan.id,target="draft",includePrivate=true}); settle(app)
    assert(app:view().exportText and not app:view().exportText:find('"departureReceipt"',1,true))
    app:shutdown()
    local restored=world({files=state.files}); local view=restored.app:view()
    assert(view.plan and view.plan.origin.mode=="current" and view.departure and not view.plan.calculation.feasible)
    assert(view.plan.calculation.departureReceipt==nil)
    restored.app:shutdown()
end)

test("a second projection on the same road has its own confirmation and first-leg calculation",function()
    local roads={road("loop",{p(0,-1),p(20,-1),p(20,1),p(0,1)}),road("nearby",{p(0,1.05),p(20,1.05)})}
    local state=world({roads=roads}); create(state,nil,{{name="A",point=p(10,1)}}); local app=state.app
    local work=workspace(app)
    local function selectProjection(y)
        work:departureChoice()
        for _,row in ipairs(work.browserView.rows) do
            local c=row.candidate
            if c and c.roadId=="road:loop" and c.point.x==0 and c.point.y==y then
                work.browserView.activate(row); assert(click(work,"Use for this departure")); return settle(app)
            end
        end
        error("The loop projection was omitted")
    end
    close(selectProjection(-1).plan.calculation.distanceTiles,32)
    work:changeDeparture(); settle(app)
    local view=selectProjection(1)
    close(view.plan.calculation.distanceTiles,10)
    assert(view.plan.calculation.departureReceipt.s==42 and view.plan.calculation.legs[1].edges[1].s0==42)
    app:shutdown()
end)

test("Resume resolves its current departure while retaining an arrival earned through navigation",function()
    local state=world(); create(state,nil,{{name="A",point=p(10,-1)},{name="B",point=p(15,1)}}); local app=state.app
    choose(app,"lower"); action(app,{type="startTrip",mode="new"}); settle(app)
    state.bridge.position=p(5,-1); for _=1,8 do app:tick() end
    state.bridge.position=p(10,-1); for _=1,24 do app:tick() end
    local first=app.plan.stops[1].id
    assert(app.execution.reached[first],"Ordinary arrival must earn the first stop")
    local earned=assert(Json.encode(app.execution.reached[first]))
    action(app,{type="pauseTrip"}); state.bridge.position=p(5,0); settle(app)
    action(app,{type="resumeTrip"}); local view=settle(app)
    assert(view.departure and view.departure.continuation=="resume" and view.execution.status=="paused")
    local work=workspace(app); inspect(work,"upper"); assert(click(work,"Use and resume requested trip")); view=settle(app)
    assert(view.execution.status=="active" and assert(Json.encode(view.execution.reached[first]))==earned)
    close(view.plan.calculation.distanceTiles,10)
    assert(Json.encode(view.execution.objectives)=="{}")
    app:shutdown()
end)

test("selected-stop Start resolves the departure while keeping its explicit skip semantics",function()
    local state=world(); create(state,nil,{{name="A",point=p(10,-1)},{name="B",point=p(15,1)}}); local app=state.app
    local first,second=app.plan.stops[1].id,app.plan.stops[2].id
    action(app,{type="startTrip",mode="selected",stopId=second}); local view=choose(app,"upper")
    assert(view.execution.status=="active" and view.execution.currentStopId==second and view.execution.skipped[first].explicit)
    assert(view.execution.reached[first]==nil and Json.encode(view.execution.objectives)=="{}")
    close(view.plan.calculation.distanceTiles,15)
    app:shutdown()
end)

test("cancelling a preview departure preserves eligible active guidance and the applied plan",function()
    local state=world(); create(state); local app=state.app
    choose(app,"lower"); action(app,{type="startTrip",mode="new"}); settle(app)
    local before=assert(Json.encode(app.plan)); local signature=app.calculation.signature; local executionId=app.execution.id
    action(app,{type="previewEdit",edit={type="updateStop",stopId=app.plan.stops[1].id,changes={label="Unapplied A"}}}); local view=settle(app)
    assert(view.previewDeparture and view.execution.status=="active")
    action(app,{type="cancelDeparture",requestId=view.previewDeparture.id}); view=settle(app)
    assert(view.preview==nil and view.previewDeparture==nil and view.execution.status=="active" and view.execution.id==executionId)
    assert(assert(Json.encode(app.plan))==before and app.calculation.signature==signature)
    app:shutdown()
end)

test("Undo and Redo discard temporary receipts and require fresh review at the actual departure",function()
    local state=world(); create(state); local app=state.app
    choose(app,"lower")
    action(app,{type="previewEdit",edit={type="updateStop",stopId=app.plan.stops[1].id,changes={label="Edited A"}}}); local view=settle(app)
    choose(app,"lower",true); action(app,{type="applyPreview",previewId=view.preview.id})
    assert(app.calculation.departureReceipt)
    action(app,{type="undo"}); view=settle(app)
    assert(view.departure and not view.plan.calculation.feasible and app.plan.stops[1].label=="A")
    action(app,{type="redo"}); view=settle(app)
    assert(view.departure and not view.plan.calculation.feasible and app.plan.stops[1].label=="Edited A")
    app:shutdown()
end)

local function finish(job)
    for _=1,100000 do local state=job.step(128); if state.done then assert(not state.error,state.error); return state.result end end
    error("The routing fixture did not finish")
end
local function route(roads,origin,target,settings,infer,context,previous)
    local graph=finish(Routing.graphJob(roads,{inferCrossings=infer==true}))
    local plan=assert(Routing.newPlan({{point=target or p(10,-1)}},{mode="fixed",point=origin or p(0,0)},settings or {maxSnapDistance=2,alternativeCount=0}))
    return finish(Routing.calculateJob(graph,plan,context or {},nil,previous)),graph,plan
end
local function receipt(departure,id)
    local row=copy(candidate(departure,id)); row.candidateId=row.id; row.id=nil; row.segment=nil
    for _,key in ipairs({"origin","originKind","planId","planRevision","graphSignature","contextSignature"}) do row[key]=copy(departure[key]) end
    return row
end

test("candidate bounds disclose overflow and cannot authorize a partial choice",function()
    local roads={}
    for i=1,9 do roads[#roads+1]=road("road-"..i,{p(0,i%2==0 and -1 or 1),p(20,i%2==0 and -1 or 1)}) end
    local result,graph,plan=route(roads)
    assert(result.departure and result.departure.overflow and #result.departure.candidates==8)
    local selected=receipt(result.departure,"road-1")
    local refused=finish(Routing.calculateJob(graph,plan,{departureReceipt=selected}))
    assert(not refused.feasible and refused.departure.overflow and refused.departureReceipt==nil)
    Routing.releaseGraph(graph)
end)

test("known floor and map mismatches stay excluded while explicit inferred connectivity keeps unknown grades honest",function()
    local roads=parallel(); roads[3]=nil
    roads[#roads+1]=road("other-floor",{p(0,-1,1),p(20,-1,1)})
    local wrongA,wrongB=p(0,1),p(20,1); wrongA.mapId="other-map"; wrongB.mapId="other-map"
    roads[#roads+1]=road("other-map",{wrongA,wrongB})
    local result,graph=route(roads)
    assert(#result.departure.candidates==2)
    for _,row in ipairs(result.departure.candidates) do assert(row.z==0 and row.roadId~="road:other-map" and row.roadId~="road:other-floor") end
    Routing.releaseGraph(graph)
    local unknown=parallel(); unknown[3]=nil
    for _,r in ipairs(unknown) do for _,point in ipairs(r.points) do point.z=nil end end
    local refused,g=route(unknown,nil,nil,nil,false)
    assert(not refused.feasible)
    if refused.departure then assert(#refused.departure.candidates==0) end
    Routing.releaseGraph(g)
    local allowed,owned,plan=route(unknown,nil,p(10,-1),nil,true)
    assert(allowed.departure and #allowed.departure.candidates==2)
    local chosen=receipt(allowed.departure,"lower")
    local inferred=finish(Routing.calculateJob(owned,plan,{departureReceipt=chosen}))
    assert(inferred.feasible and inferred.departureReceipt.inferredLevel and inferred.departureReceipt.z==nil)
    assert(inferred.coverage.grade=="includes_inference"); close(inferred.distanceTiles,10)
    Routing.releaseGraph(owned)
    local origin=p(0,0); origin.z=nil
    local missing,missingGraph=route(roads,origin)
    assert(not missing.feasible and missing.departure and #missing.departure.candidates==0)
    Routing.releaseGraph(missingGraph)
end)

test("a receipt must retain its exact origin, projection, source and floor and uses current candidate facts",function()
    local result,graph,plan=route(parallel())
    local selected=receipt(result.departure,"lower")
    for _,change in ipairs({function(value) value.origin.x=value.origin.x+0.000001 end,
        function(value) value.point.x=value.point.x+0.000001 end,function(value) value.s=value.s+0.000001 end,
        function(value) value.roadId="road:upper" end,function(value) value.sourceId="another-source" end,
        function(value) value.mapSignature="another-map" end,function(value) value.z=1 end}) do
        local altered=copy(selected); change(altered)
        local refused=finish(Routing.calculateJob(graph,plan,{departureReceipt=altered}))
        assert(not refused.feasible and refused.departure and refused.departureReceipt==nil)
    end
    selected.label="Changed outside the road snapshot"
    local accepted=finish(Routing.calculateJob(graph,plan,{departureReceipt=selected}))
    assert(accepted.feasible and accepted.departureReceipt.label=="lower")
    close(accepted.distanceTiles,10)
    Routing.releaseGraph(graph)
end)

test("choosing a closed departure does not relax route restrictions and remains changeable",function()
    local roads=parallel(); roads[1].properties.closed=true
    local result,graph,plan=route(roads)
    local selected=receipt(result.departure,"lower")
    local refused=finish(Routing.calculateJob(graph,plan,{departureReceipt=selected}))
    assert(not refused.feasible and refused.departureReceipt.roadId=="road:lower")
    assert(refused.conflicts[1].code=="no_route")
    Routing.releaseGraph(graph)
end)

test("a narrow recalculation cannot retain a first leg from a different departure projection",function()
    local first,graph,plan=route(parallel())
    plan=assert(Routing.edit(plan,{type="addStop",stop={target=p(15,-1),label="B"}}))
    first=finish(Routing.calculateJob(graph,plan,{}))
    local lower=finish(Routing.calculateJob(graph,plan,{departureReceipt=receipt(first.departure,"lower")}))
    assert(lower.feasible); close(lower.distanceTiles,15)
    local revised=assert(Routing.edit(plan,{type="updateStop",stopId=plan.stops[2].id,changes={label="Revised B"}}))
    local scope={kind="selectedLeg",stopId=plan.stops[2].id}
    local pending=finish(Routing.calculateJob(graph,revised,{},scope,lower))
    local upper=finish(Routing.calculateJob(graph,revised,{departureReceipt=receipt(pending.departure,"upper")},scope,lower))
    assert(not upper.feasible or upper.legs[1].edges[1].roadId=="road:upper","A reviewed upper departure cannot retain the old lower first leg")
    Routing.releaseGraph(graph)
end)

test("optimization uses the selected real origin without passing its receipt to stop arcs",function()
    local state=world(); create(state,nil,{{name="A",point=p(10,-1)},{name="B",point=p(15,-1)}}); local app=state.app
    choose(app,"lower"); action(app,{type="optimize"}); local view=settle(app)
    assert(view.preview.status=="ready" and view.preview.calculation.feasible)
    close(view.preview.calculation.distanceTiles,15)
    assert(view.preview.calculation.departureReceipt.planRevision==view.preview.plan.revision)
    action(app,{type="applyPreview",previewId=view.preview.id})
    assert(app.calculation.departureReceipt and app.plan.origin.mode=="current")
    app:shutdown()
end)

test("Optimize ranks the real origin from its selected repeated-road projection",function()
    local roads={road("U",{p(-1,0),p(-1,10),p(1,10),p(1,0)}),road("other",{p(-10,-1),p(10,-1)})}
    local state=world({roads=roads}); create(state,nil,{{name="B",point=p(-1,5)},{name="A",point=p(1,5)}}); local app=state.app
    local departure=app:view().departure; local right
    for _,row in ipairs(departure.candidates) do if row.roadId=="road:U" and row.s==22 then right=row end end
    assert(right,"The right-hand U projection must be offered")
    action(app,{type="chooseDeparture",requestId=departure.id,candidateId=right.id}); local view=settle(app)
    close(view.plan.calculation.distanceTiles,29)
    local before=assert(Json.encode(app.plan))
    action(app,{type="optimize"}); view=settle(app)
    assert(view.preview.status=="ready" and view.preview.plan.stops[1].label=="A" and view.preview.plan.stops[2].label=="B")
    close(view.preview.calculation.distanceTiles,17)
    assert(view.preview.calculation.departureReceipt.s==22 and assert(Json.encode(app.plan))==before)
    app:shutdown()
end)

test("owned native source verification precedes candidate publication and permission revocation clears an open chooser",function()
    local Cache=require "KnoxAtlas/NativeRoadCache"
    local Source=require "KnoxAtlas/NativeRoadSource"
    local Scheduler=require "KnoxAtlas/Scheduler"
    local RoadZones=require "KnoxAtlas/RoadZones"
    local previousWorld,previousMaps,previousMods,previousMap=getWorld,getLotDirectories,getActivatedMods,ISWorldMap
    for _,mutation in ipairs({"permission","source"}) do
        local allowed=true
        ISWorldMap={IsAllowed=function() return allowed end}
        getLotDirectories=function() return {"fixture-map"} end
        getActivatedMods=function() return {} end
        local function zone(y,name)
            local value={name=name}
            function value:getType() return "Nav" end
            function value:isRectangle() return true end
            function value:getZ() return 0 end
            function value:getX() return 0 end
            function value:getY() return y end
            function value:getWidth() return 20 end
            function value:getHeight() return 1 end
            function value:getName() return self.name end
            function value:getOriginalName() return self.name end
            return value
        end
        local zones={zone(-2,"lower"),zone(1,"upper")}
        function zones:size() return #self end
        function zones:get(index) return self[index+1] end
        local grid={getZones=function() return zones end}
        getWorld=function() return {getMetaGrid=function() return grid end} end
        local b=bridge(); b.mapSignature="fixture-map"; b.nativeRoadCacheOwner={}
        local scheduler=Scheduler.new(function() return b:wallNow() end)
        b.nativeRoadCacheScheduler=scheduler
        b.nativeRoadCacheStore={saveJob=function() return completed("save-columns",{state="saved"}) end}
        function b:mapSourceIdentity() return "departure-native-fixture" end
        function b:roadSourceContext()
            return {grid=grid,zones=zones,streets={getStreetDataCount=function() return 0 end},maps={"fixture-map"},mods={},
                mapSignature="fixture-map",build="42.22.2",allowed=allowed}
        end
        local record=finish(Source.job(b,{},false))
        assert(record.available and record.complete)
        local source=finish(Scheduler.job("derive-roads",4,record.signature,function(pulse)
            local rawZones,streets=Source.derivationFacts(record,b:mapSourceIdentity(),pulse)
            local result=RoadZones.build(rawZones,streets,record.mapSignature,pulse)
            result.mapSignature=record.mapSignature
            return result
        end))
        Cache.rememberLive(b,source,record,b:mapSourceIdentity())
        function b:mapJob() return {key="local-roads",priority=5,signature=source.signature,cancel=function() end,
            step=function() return {done=true,result=source,progress=1} end} end
        local state=world({bridge=b}); local app=state.app
        assert(Routing.canReuseGraph(app.graph),"The test must use an owned native graph")
        if mutation=="source" then
            zones[1].name="changed after capture"
            assert(Routing.canReuseGraph(app.graph),"Full source verification must detect a field mutation beyond the ownership fence")
            local view=create(state)
            assert(not view.plan.calculation.feasible and view.departure==nil)
            assert(view.plan.calculation.conflicts[1].code=="native_source_unavailable")
        else
            local view=create(state); local departure=assert(view.departure)
            local row=departure.candidates[1]
            action(app,{type="inspectDeparture",requestId=departure.id,candidateId=row.id})
            allowed=false
            reject(app,{type="chooseDeparture",requestId=departure.id,candidateId=row.id})
            view=app:view()
            assert(view.departure==nil and view.inspector==nil and view.plan.calculation.departure==nil)
        end
        app:shutdown(); Cache.release(b); scheduler:shutdown(); Source.release(record)
    end
    getWorld,getLotDirectories,getActivatedMods,ISWorldMap=previousWorld,previousMaps,previousMods,previousMap
end)

print("Departure choice: "..passed.." passed")
return "PASS departure choice"
