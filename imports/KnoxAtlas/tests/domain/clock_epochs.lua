local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Memory=require "KnoxAtlas/Memory"
local Fixture=dofile(root.."/tests/support/remaining_fixture.lua")
local Travel=require "KnoxAtlas/TravelTracker"
local Json=require "KnoxAtlas/Json"
local rules={signature="clock-rules",inspectionPolicy="ordinary_gameplay"}
local function observed(hours,visit,epoch,nails)
    return Fixture.fullSample({visible=true,nativeIdentityToken="synthetic-clock-binding",scopeId="clock-world",identityQuality="composed",origin="unknown",containerKind="fixture",
        containerClass="crate",buildingId="B",ownStorage=false,gameHours=hours,sessionMs=visit*3600000,
        sessionId="clock-session",worldClockGeneration=epoch,inspectionId="visit-"..visit,
        sync="verified",continuityPolicy="42.22.2_exact_base_IsoObject_v1",runtimeMode="singleplayer",settled=true,pendingTransfers=0,countsComplete=true,
        counts={["Base.Hammer"]=1,["Base.Nails"]=nails},countSemantics="direct_item_entries",countSource="native_direct_entries",contamination={},
        locator={x=100,y=200,z=0,mapId="clock-map",objectIndex=0,containerIndex=0,
            objectType="crate",sprite="crate-sprite",continuitySession="clock-session",replacementToken="fixture-one"}})
end
local memory=Memory.new(nil,{contamination="balanced"})
local initial=Fixture.accept(memory,observed(1,1,0,0),rules)
for visit=1,5 do assert(Fixture.accept(memory,observed(1+24*visit,visit+1,0,visit),rules).interval.learning.accepted) end
local function forecast()
    for _,value in ipairs(memory:records()) do
        if value.id=="memory:"..initial.containerId then return value.properties.forecasts["24_72h"] end
    end
end
assert(forecast().status=="estimated","separated compatible visits support a qualitative public estimate before correction")
local counts=memory.state.containers[initial.containerId].baseline.counts
memory:invalidateForecasts("game_clock_discontinuity")
assert(not forecast() or forecast().status~="estimated" and forecast().probability==nil,"public memory producer withdraws the prior estimate immediately")
local retained=assert(Json.decode(Json.encode(memory:serialize())))
local historical=retained.containers[initial.containerId]
local reference=historical.forecasts["24_72h"]
local stored=assert(retained.learning.forecasts[reference.id],"clock history resolves the actual retained ID")
assert(forecast().id==reference.id and forecast().baselineId==reference.baselineId)
assert(stored.public.status=="estimated" and forecast().historicalStatus==stored.public.status)
assert(forecast().inactiveReason=="game_clock_discontinuity")
assert(historical.baseline.counts["Base.Nails"]==counts["Base.Nails"] and historical.forecasts["24_72h"].applicability=="historical")
assert(historical.forecasts["24_72h"].inactiveReason=="game_clock_discontinuity","durable history names the clock qualification")
local crossed=Fixture.accept(memory,observed(130,7,1,6),rules)
assert(crossed.interval and not crossed.interval.learning.accepted,"missed immediate rollback tick cannot permit a later positive-looking interval across epochs")
assert(not forecast() or forecast().status~="estimated" and forecast().probability==nil,"the first snapshot after the gap cannot publish the old forecast")
Fixture.accept(memory,observed(154,8,1,7),rules)
local recovered=Fixture.accept(memory,observed(178,9,1,8),rules)
assert(recovered.interval.learning.accepted and forecast().status=="estimated","clean new-epoch observations recover without resetting world history or freezing the profile")
memory:updateRules({scopeId="clock-world",gameHours=178},{signature="later-rules",inspectionPolicy="ordinary_gameplay"})
local retired=memory:serialize().containers[initial.containerId].forecasts["24_72h"]
assert(retired and retired.inactiveReason~="game_clock_discontinuity","a later rules retirement cannot mislabel clean recovered forecasts as crossing the earlier clock gap")
local transfer=memory:transfer({id="fresh-own-action",confirmed=true,playerOrigin=true,scopeId="clock-world",containerId=initial.containerId,
    sessionId="clock-session",sessionMs=9*3600000+1,gameHours=178,deltas={["Base.Nails"]=-1},
    beforeCounts={["Base.Hammer"]=1,["Base.Nails"]=8},afterCounts={["Base.Hammer"]=1,["Base.Nails"]=7}})
assert(transfer.changed,"confirmed own transfers can reconcile a fresh direct baseline after the clock gap")
local travel=Travel.new()
local function travelSample(second,epoch,completed)
    return travel:sample({sessionId="clock-session",position={x=second*10,y=0,z=0},
        vehicle={id="vehicle-one",definition="Base.TestVan",engineRunning=true,towing=false,towed=false,speedKmHour=36}},
        {sessionId="clock-session",sessionMs=second*1000,activeSeconds=second,gameHours=100+second/60,
            worldClockGeneration=epoch,multiplier=1,quality="native_frame_delta"},
        {scopeId="clock-world",rulesSignature="clock-rules",mapSignature="clock-map",roadId="road-one",roadClass="residential",
            mapMatchVerified=true,ambiguous=false,roadPositionTiles=second*10,learnFuel=false,completed=completed})
end
for second=0,11 do travelSample(second,0) end
local gap=travelSample(12,1)
assert(gap.diagnostics.status=="game_clock_discontinuity" and gap.completed.activeSeconds==11 and gap.completed.distanceTiles==110,
    "the valid eleven-second prefix is retained without counting the crossing second")
for second=13,23 do travelSample(second,1) end
local clean=travelSample(24,1,true)
assert(clean.changed and clean.completed.activeSeconds==12 and clean.completed.distanceTiles==120,
    "twelve seconds and 120 tiles after the new baseline remain learnable")
local function routeOutcome(tracker,id,start,epoch,change)
    local calculation={feasible=true,signature="clock-route",graphSignature="clock-graph",legs={},distanceTiles=30,expectedSeconds=3}
    local execution={id=id,status="active",match={confidence="validated",routeDistance=0}}
    for step=0,3 do
        execution.match.routeDistance=step*10
        execution.status=step==3 and "finished" or "active"
        local second=start+step
        local telemetry={sessionId="clock-session",sessionMs=second*1000,position={x=second*10,y=0,z=0},
            vehicle={id="vehicle-one",definition="Base.TestVan",engineRunning=true,towing=false,towed=false}}
        tracker:observeRoute(execution,calculation,telemetry,
            {sessionMs=second*1000,activeSeconds=second,multiplier=1,worldClockGeneration=epoch+(change and step>=2 and 1 or 0)},
            {scopeId="clock-world",rulesSignature="clock-rules",mapSignature="clock-map",learnFuel=false})
    end
    return tracker.routeDiagnostics
end
local routeTracker=Travel.new()
assert(routeOutcome(routeTracker,"clean-trip",0,0,false).accepted,"a clean three-second held-out route can be recorded")
assert(not routeOutcome(routeTracker,"crossing-trip",4,0,true).accepted,"a route-level calibration outcome crossing the correction is rejected")
assert(routeOutcome(routeTracker,"recovered-trip",8,1,false).accepted,"a new trip wholly after the correction is eligible again")
print("PASS public forecast withdrawal, durable historical reason, missed-tick epoch rejection, fresh-baseline recovery, own actions and travel interval separation")
return "PASS clock epochs"
