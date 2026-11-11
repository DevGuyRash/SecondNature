local Bridge=require "KnoxAtlas/Bridge"
local Routing=require "KnoxAtlas/Routing"
local Navigation=require "KnoxAtlas/Navigation"
local Tracker=require "KnoxAtlas/TravelTracker"
local Catalog=require "KnoxAtlas/Catalog"
local function finish(task)
    for _=1,2000000 do local state=task.step(23); if state.done then assert(not state.error,state.error); return state.result end end
    error("native route association consumer did not finish")
end
getWorld=function() return {getMetaGrid=function() return nativeGrid end} end
getLotDirectories=function() return {"fixture active map"} end
getActivatedMods=function() return {} end
getTimestampMs=function() return 1 end
nativeAddAssociationFixtures()
local bridge=Bridge.new(0)
local position={x=406,y=30,z=0}
function bridge:player()
    return {getX=function() return position.x end,getY=function() return position.y end,getZ=function() return position.z end}
end
local native=finish(bridge:mapJob(nil))
local graph=finish(Routing.graphJob(native.roads,{}))
local function p(x,y,z) return {x=x,y=y,z=z or 0,mapId=bridge.mapSignature} end
local plan=assert(Routing.newPlan({{target=p(405,190)}},{mode="fixed",point=p(405,30)},
    {maxSnapDistance=0.1,alternativeCount=0,arrivalRadiusTiles=0.5}))
plan=assert(Routing.edit(plan,{type="addRoad",road={id="required",mode="must",direction="forward",
    fromStopId="origin",toStopId=plan.stops[1].id,anchor={sourceId="local_game",mapSignature=bridge.mapSignature,z=0,
        entry=p(405,40),exit=p(405,160),geometry={p(405,40),p(405,160)},tolerance=0.01}}}))
local calculation=finish(Routing.calculateJob(graph,plan,{}))
assert(calculation.feasible,"actual native corridor route must be feasible")
assert(math.abs(calculation.distanceTiles-160)<0.000001,"route distance must be 190 minus 30")
local execution=assert(Navigation.start(plan,calculation,{id="native-association"},"new"))
local tracker=Tracker.new()
local completed
for step=0,12 do
    position=p(406,30+step*10)
    local sample=bridge:telemetry()
    assert(sample.roadId==nil and sample.roadIdentityVerified==nil,"native membership must not invent an exact road identity")
    sample.sessionId="native-association"
    sample.vehicle={id="qualified-fixture-car",definition="Base.FixtureCar",engineRunning=true,speedKmHour=36,
        mass=1000,towing=false,towed=false,fuel=50-step*0.01,fuelUnits="litre",fuelSynchronization="local",tankId="controlled-tank"}
    execution=Navigation.update(execution,calculation,sample,{sessionMs=step*1000,activeSeconds=step,multiplier=1,quality="verified_active_wall"})
    local match=execution.match
    assert(match and match.confidence=="validated" and match.association=="native_nav_footprint","unambiguous actual native containment must validate association despite unknown clearance")
    local road=graph.roadsById[match.roadId]
    assert(road.width==nil and road.properties.widthConfidence=="unknown" and road.properties.vehicleSuitability=="unknown","association must not certify vehicle clearance")
    local tracked=tracker:sample(sample,{sessionMs=step*1000,activeSeconds=step,multiplier=1,quality="verified_active_wall"},
        {scopeId="native-association",rulesSignature="rules",mapSignature=bridge.mapSignature,roadId=match.roadId,
            roadClass="unclassified",roadPositionTiles=match.s,mapMatchVerified=match.confidence=="validated",ambiguous=false,
            fuelUnitsVerified=true,fuelQuantum=0.001,fuelActionsKnown=true,refueled=0,removed=0,completed=step==12})
    completed=tracked.completed or completed
end
assert(completed and completed.distanceTiles==120 and completed.activeSeconds==12,"native association must reach the real tracker consumer as one completed 120-tile traversal")
assert(completed.fuel and completed.fuel.stable and math.abs(completed.fuel.start-completed.fuel.finish-0.12)<0.000001,
    "the controlled fuel fixture must reach learning as 0.12 litre over 120 tiles")
position=p(406,160)
execution=Navigation.update(execution,calculation,bridge:telemetry(),{sessionMs=13000})
assert(execution.roadProgress.required.satisfied,"continuous native footprint traversal must credit the required interval")
local mixed={}
for _,road in ipairs(native.roads) do mixed[#mixed+1]=road end
mixed[#mixed+1]={id="external-parallel",sourceId="fixture",mapSignature=bridge.mapSignature,width=3,
    points={p(406,30),p(406,190)},properties={}}
local mixedGraph=finish(Routing.graphJob(mixed,{}))
local mixedCalculation=finish(Routing.calculateJob(mixedGraph,plan,{}))
assert(mixedCalculation.feasible)
local mixedExecution=assert(Navigation.start(plan,mixedCalculation,{id="native-association"},"new"))
position=p(405.5,50)
local _,parallel=Navigation.update(mixedExecution,mixedCalculation,bridge:telemetry(),{sessionMs=0})
assert(parallel.mapMatch.confidence=="ambiguous","native footprint membership cannot hide an unresolved external parallel road")
position=p(406,60)
local low=bridge:telemetry();low.matchConfidence="low"
local _,lowGuidance=Navigation.update(mixedExecution,mixedCalculation,low,{sessionMs=1000})
assert(lowGuidance.mapMatch.confidence~="validated","low confidence telemetry cannot receive native road credit")
position=p(415,100)
local rejected=assert(Navigation.start(plan,calculation,{id="native-association"},"new"))
local _,outside=Navigation.update(rejected,calculation,bridge:telemetry(),{sessionMs=0})
assert(outside.mapMatch.confidence~="validated","leaving the actual native footprint must not keep validated association")
position=p(406,100,2)
local _,upper=Navigation.update(rejected,calculation,bridge:telemetry(),{sessionMs=1000})
assert(not upper.mapMatch or upper.mapMatch.confidence~="validated","an actual native upper floor must not match the ground route")
position=p(130,25)
assert(bridge:telemetry().roadAssociation==nil,"opaque native polyline width must keep association estimated")
position=p(205,40)
local polygon=bridge:telemetry().roadAssociation
assert(polygon and #polygon.zoneIds==1,"actual native concave polygon containment must be acquired")
nativeAddParallelFixture()
position=p(409,100)
local overlap=bridge:telemetry().roadAssociation
assert(overlap and #overlap.zoneIds==2,"actual overlapping native footprints must expose both memberships")
local _,ambiguous=Navigation.update(rejected,calculation,bridge:telemetry(),{sessionMs=2000})
assert(ambiguous.mapMatch.confidence~="validated","overlapping native corridors cannot credit a chosen road")
local definitions=finish(bridge:catalogJob())
local buildings,rooms=0,0
local nextDefinition=Catalog.sourceRecords(definitions)
while true do
    local record=nextDefinition()
    if not record then break end
    if record.kind=="building" or record.kind=="room" then
        assert(record.approach==nil and record.properties.approachRequired==true
            and record.properties.approachStatus=="requires_review","actual static metadata cannot fabricate an approach")
        if record.kind=="building" then buildings=buildings+1; assert(record.point.x==435 and record.point.y==36)
        else rooms=rooms+1; assert(record.point.x==435 and record.point.y==36 and (record.point.z==0 or record.point.z==2)) end
    end
end
assert(buildings==1 and rooms==2,"native building and both room floors must retain exact target coordinates")
function bridge:player() return {getX=function() return 405 end,getY=function() return 100 end} end
local unknown=bridge:telemetry()
assert(unknown.position.z==nil and unknown.roadAssociation==nil,"missing native player floor must stay unknown and abstain from native road membership")
local unknownExecution=assert(Navigation.start(plan,calculation,{id="native-association"},"new"))
local _,unknownGuidance=Navigation.update(unknownExecution,calculation,unknown,{sessionMs=0})
assert(not unknownGuidance.mapMatch or unknownGuidance.mapMatch.confidence~="validated","an absent player floor cannot validate a ground route")
assert(bridge:containerLocator({getSourceGrid=function() return {getX=function() return 430 end,getY=function() return 30 end} end})==nil,
    "a source square without a native floor cannot acquire a container locator")
bridge:shutdown()
print("NATIVE_ROUTE_ASSOCIATION_OK unique footprint, required interval, tracker traversal, floor, exit, overlap, polyline abstention, native building approach review, absent-floor abstention")
