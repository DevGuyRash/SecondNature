getGameVersion=function()return '42.22.2'end
local permitted=true
ISWorldMap={IsAllowed=function()return permitted end}
getWorld=function()return {getMetaGrid=function()return nativeGrid end}end
local maps={'Rosewood, KY','Fallas Lake, KY','West Point, KY','Echo Creek, KY','Irvington, KY','Valley Station, KY','Riverside, KY','Brandenburg, KY','Ekron, KY','March Ridge, KY','Muldraugh, KY'}
local mods={}
getLotDirectories=function()return maps end
getActivatedMods=function()return mods end
getStreets=function(data)return data:getStreets()end
getTimestampMs=function()return probeNanos()/1000000 end
local Bridge=require 'KnoxAtlas/Bridge'
local Cache=require 'KnoxAtlas/NativeRoadCache'
local Data=require 'KnoxAtlas/NativeRoadData'
local Source=require 'KnoxAtlas/NativeRoadSource'
local Scheduler=require 'KnoxAtlas/Scheduler'
local Routing=require 'KnoxAtlas/Routing'
local api={getStreetDataCount=function()return 1 end,getStreetDataByIndex=function()return nativeStreetData end}
local map={mapAPI={getStreetsAPI=function()return api end}}
local scheduler=Scheduler.new(function()return probeNanos()/1000000 end)
local function run(job)
    local phases={}
    local result,failure,done
    scheduler:submit(job,function(value,err)result=value;failure=err;done=true end,function(_,state)if state.phase then phases[state.phase]=true end end)
    local ticks=0
    local startedCpu=probeCpuNanos()
    while #scheduler.jobs>0 do scheduler:tick(1,1000);ticks=ticks+1;assert(ticks<1000000,'bounded refresh completion') end
    print("REFRESH_DIAGNOSTIC",job.key,"schedulerTicks",ticks,"threadCpuMs",(probeCpuNanos()-startedCpu)/1000000,"error",failure or "none","sourceCapture",phases.native_source_nav==true)
    assert(done and not failure,tostring(failure))
    return result,phases,ticks
end
local function verify(graph)
    return run(Scheduler.job('refresh-authority',1,'fixture',function(_,budget)return Cache.verify(graph,budget)end))
end
local function primed(bridge)
    return run(Scheduler.job('refresh-primed',1,'fixture',function(_,budget)return Cache.verifyPrimed(bridge,budget)end))
end
local bridge=Bridge.new(0)
bridge:configureRoadCache({},scheduler)
local initial=run(Cache.sourceJob(bridge,nil,true))
assert(initial.available and initial.labelsVerified==false and #initial.roads==12214,'geometry-only bootstrap accepts the stock 12214 native roads without claiming street labels')
local source,phases=run(bridge:mapJob(map))
assert(not phases.native_source_nav and not phases.native_source_streets,'first map attachment verifies primed geometry without full source reacquisition')
assert(source.labelsVerified==false and bridge.nativeRoadLabelJobPending and bridge.nativeRoadPendingLabels,'geometry-only attachment requests one full street-label upgrade')
local labelsJob=bridge.nativeRoadPendingLabels.job
for iteration=1,3 do
    local refreshed,seen=run(bridge:mapJob(map))
    assert(refreshed.signature==source.signature and refreshed.labelsVerified==false,'unchanged geometry remains available while labels are pending')
    assert(not seen.native_source_nav and not seen.native_source_streets,'pending labels cannot force native geometry reacquisition')
    assert(bridge.nativeRoadPendingLabels.job==labelsJob,'repeated geometry refresh cannot replace or duplicate the pending label job')
end
local graph=run(Routing.graphJob(source.roads,{contentSignature=source.signature,spatialCellSize=128}))
assert(Cache.fence(graph) and verify(graph),'geometry-only graph retains current owned native authority')
bridge:submitRoadCacheJobs(scheduler)
while #scheduler.jobs>0 do scheduler:tick(1,1000)end
assert(not bridge.nativeRoadLabelJobPending and bridge.nativeRoadLabelsPendingPublication,'full label upgrade queues exactly one publication')
local completed,seen=run(bridge:mapJob(map))
assert(completed.labelsVerified==true and not bridge.nativeRoadLabelsPendingPublication,'map attachment publishes complete verified street labels once')
assert(completed.geometrySignature==source.geometrySignature and Cache.fence(graph) and verify(graph),'label completion preserves accepted geometry and its current graph authority')
assert(not seen.native_source_nav and not seen.native_source_streets,'publishing completed labels reuses their verified source lease')
local named=0
for _,road in ipairs(completed.roads)do if road.name then named=named+1 end end
assert(named>0,'actual native street labels remain visible after the upgrade')
local signature,revision=completed.signature,completed.revision
for iteration=1,4 do
    local repeated,observed=run(bridge:mapJob(map))
    assert(repeated.signature==signature and repeated.revision==revision and repeated.labelsVerified==true,'repeated complete refresh preserves source identity and labels')
    assert(not observed.native_source_nav and not observed.native_source_streets and not bridge.nativeRoadLabelJobPending,'complete refresh avoids source reacquisition and label resubmission')
end
local other=Bridge.new(1);other:configureRoadCache({},scheduler)
local otherSource=run(other:mapJob(map))
local otherGraph=run(Routing.graphJob(otherSource.roads,{contentSignature=otherSource.signature,spatialCellSize=128}))
bridge:releaseRoadCache()
assert(Cache.fence(otherGraph) and verify(otherGraph),'one owner release preserves the other owner after the label upgrade')
local interrupted=other:mapJob(map)
assert(not interrupted.step(1).done,'native verification can yield before no-op publication')
interrupted.cancel()
assert(interrupted.step(1).error=='Cancelled' and Cache.fence(otherGraph) and verify(otherGraph),'cancelled refresh cannot revoke an unchanged accepted graph')
local forged=Data.open(require 'KnoxAtlas/NativeRoadCacheData/Metadata').source()
assert(Cache.graph(forged.roads,{contentSignature=forged.signature},function()end)==false,'unowned copied columns cannot gain native graph authority')
permitted=false
assert(not Cache.fence(otherGraph) and primed(other)==nil,'permission loss rejects primed reuse')
permitted=true
assert(Cache.fence(otherGraph) and verify(otherGraph),'permission restoration still checks current native facts')
mods[1]='changed-mod'
assert(not Cache.fence(otherGraph) and primed(other)==nil,'active mod changes reject primed reuse')
mods[1]=nil
maps[1]='changed-map'
assert(not Cache.fence(otherGraph) and primed(other)==nil,'active map changes reject primed reuse')
maps[1]='Rosewood, KY'
assert(Cache.fence(otherGraph) and verify(otherGraph),'restoring context requires unchanged native facts')
local zone=nativeGrid:getZones():get(0)
local oldName=zone:getName();zone:setName(oldName..' changed')
assert(primed(other)==nil and not Cache.fence(otherGraph),'same-size native field edits revoke primed authority')
zone:setName(oldName)
Cache.invalidate()
print('PASS native stock road refresh geometryOnlyUpgrade labels named='..named..' repeatedGeometry=3 repeatedComplete=4 owners=2 cancelled=1 copyRejected=1 permissionModMapFieldRevoked=4 schedulerFailures='..scheduler.failed)
