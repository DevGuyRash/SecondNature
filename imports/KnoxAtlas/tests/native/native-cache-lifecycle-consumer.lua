nativeRoadSetup()
WorldMapVisited=nil
local nativeAllowed=true
ISWorldMap={IsAllowed=function() return nativeAllowed end}
getLotDirectories=function() return {"native-lifecycle-fixture"} end
getActivatedMods=function() return {} end
local Cache=require "KnoxAtlas/NativeRoadCache"
local Scheduler=require "KnoxAtlas/Scheduler"
local function verified(graph)
    local job=Scheduler.job("cache-currentness",1,"fixture",function(_,budget) return Cache.verify(graph,budget) end)
    for _=1,10000 do local state=job.step(1024);if state.done then assert(not state.error,state.error);return state.result end end
    error("native cache currentness work budget exceeded")
end
local Bridge=require "KnoxAtlas/Bridge"
local Storage=require "KnoxAtlas/Storage"
local Navigation=require "KnoxAtlas/Navigation"
local Memory=require "KnoxAtlas/Memory"
local Json=require "KnoxAtlas/Json"
local Routing=require "KnoxAtlas/Routing"
local function finish(job,clock)
    for _=1,10000 do local result=job.step(1024,clock and {clock=clock,deadline=clock()+1000000000});if result.done then assert(not result.error,result.error);return result.result end end
    error("native lifecycle fixture work budget exceeded")
end
local first=nativeReplacePlayer(0,36)
local other=nativeReplacePlayer(1,71)
assert(first:getDescriptor():getID()==36 and first:getPlayerNum()==0)
local files={}
local io={read=function(path) return files[path],files[path] and nil or "not_found" end,
    write=function(path,text) files[path]=text;return true end,remove=function(path) files[path]=nil;return true end}
Bridge.storageIO=function() return io end
local initialBridge=Bridge.new(0)
initialBridge:advance()
local initialScope=initialBridge:scope("default")
assert(initialScope.character=="36" and initialScope.characterIdentityQuality=="native_saved_descriptor")
assert(initialScope.account~=initialScope.character and initialScope.identityQuality=="native_save")
local legacyScope={id=initialScope.id,world=initialScope.world,generation="native-save-identity",character=Bridge.hash(first:getUsername())}
local legacy=assert(Storage.new(io,legacyScope))
finish(legacy:saveJob("waypoints",{schema=1,records={{id="authored",name="My remembered place",x=100,y=200,z=0}}}))
initialBridge:shutdown()
local installed,detached={},{}
local stockBackpack=function() end
ISInventoryPage={onBackpackClick=stockBackpack,onJoypadDown=function() end}
local NativeQueue={queues={}}
function NativeQueue:indexOf(action)
    for index,value in ipairs(self.queue) do if value==action then return index end end
    return -1
end
function NativeQueue:addToQueue(action)
    local empty=#self.queue==0
    self.queue[#self.queue+1]=action
    if empty then self.current=action;action:begin() end
end
function NativeQueue:removeFromQueue(action)
    local index=self:indexOf(action)
    if index~=-1 then table.remove(self.queue,index) end
end
function NativeQueue:onCompleted(action)
    self:removeFromQueue(action)
    self.current=self.queue[1]
    if self.current then self.current:begin() end
end
function NativeQueue.getTimedActionQueue(character)
    local queue=NativeQueue.queues[character]
    if not queue then
        queue=setmetatable({character=character,queue={}},{__index=NativeQueue})
        NativeQueue.queues[character]=queue
    end
    return queue
end
function NativeQueue.add(action)
    local queue=NativeQueue.getTimedActionQueue(action.character)
    queue:addToQueue(action)
    return queue
end
function NativeQueue.addAfter(previous,action)
    local queue=NativeQueue.getTimedActionQueue(action.character)
    local index=queue:indexOf(previous)
    if index~=-1 then table.insert(queue.queue,index+1,action);return queue,action end
end
ISTimedActionQueue=NativeQueue
local begun={}
local queueFirst={character=first,begin=function(self) begun[#begun+1]=self end}
local queueSecond={character=first,begin=function(self) begun[#begun+1]=self end}
local stockQueue=NativeQueue.add(queueFirst)
assert(stockQueue.queue[1]==queueFirst and begun[1]==queueFirst,"The native queue contract begins its first nonempty action")
local inserted,insertedAction=NativeQueue.addAfter(queueFirst,queueSecond)
assert(inserted==stockQueue and insertedAction==queueSecond and stockQueue.queue[2]==queueSecond and #begun==1,
    "The native queue contract inserts after an existing action without beginning it early")
stockQueue:onCompleted(queueFirst)
assert(stockQueue.queue[1]==queueSecond and begun[2]==queueSecond,"Native queue completion advances to the next action")
stockQueue:onCompleted(queueSecond)
assert(#stockQueue.queue==0 and stockQueue.current==nil,"Completed native queue actions release their actor queue")
ISInventoryTransferAction={start=function() end,perform=function() end,stop=function() end,checkQueueList=function() end}
ISServerDisconnectUI_OnServerDisconnectUI=function() end
local stockRequire=require
require=function(name)
    if name=="KnoxAtlas/UI" then return {install=function(app)
        installed[#installed+1]=app
        return function() detached[#detached+1]=app end
    end,open=function(app) return app end,update=function() end} end
    if name=="TimedActions/ISInventoryTransferAction" then return ISInventoryTransferAction end
    if name=="TimedActions/ISTimedActionQueue" then return NativeQueue end
    return stockRequire(name)
end
local atlas=require "KnoxAtlas"
local function tick() nativeEvent("OnTickEvenPaused") end
nativeEvent("OnCreatePlayer",0); tick()
local app=assert(atlas.getApp(0))
assert(app.actor==first and app.waypoints[1].name=="My remembered place","legacy physical profile remains readable")
assert(app.storage.scopeText==legacy.scopeText,"legacy envelope and path identity stays byte-identical")
assert(app.scope.character=="36")
local backpack=ISInventoryPage.onBackpackClick
local transferStart=ISInventoryTransferAction.start
nativeEvent("OnCreatePlayer",0); tick()
assert(atlas.getApp(0)==app and #installed==1 and #detached==0,"repeated native actor creation is a no-op")
nativeEvent("OnCreatePlayer",1); tick()
local split=assert(atlas.getApp(1))
assert(split.actor==other and #installed==2)
local streets={getStreetDataCount=function() return 0 end}
local mapUI={mapAPI={getStreetsAPI=function() return streets end}}
local splitMapUI={mapAPI={getStreetsAPI=function() return streets end}}
local source=finish(app.bridge:mapJob(mapUI),app.scheduler.clock)
assert(#source.roads>0 and source.sourceState=="verified_native_source","native public map job must produce owned geometry")
local splitSource=finish(split.bridge:mapJob(splitMapUI))
nativeEvent("OnCreatePlayer",2);tick()
assert(atlas.pending[2] and not atlas.getApp(2),"missing player remains pending without owning world geometry")
app.bridge:releaseRoadCache()
local prepared=finish(Routing.graphJob(splitSource.roads,{contentSignature=splitSource.signature,spatialCellSize=128}))
assert(Cache.fence(prepared) and verified(prepared),"one player's preparation cleanup must preserve another player's prepared source")
Routing.releaseGraph(prepared)
Cache.invalidate()
source=finish(app.bridge:mapJob(mapUI),app.scheduler.clock)
app.graph=finish(Routing.graphJob(source.roads,{contentSignature=source.signature,spatialCellSize=128}))
splitSource=finish(split.bridge:mapJob(splitMapUI))
split.graph=finish(Routing.graphJob(splitSource.roads,{contentSignature=splitSource.signature,spatialCellSize=128}))
assert(app.graph~=split.graph and Cache.fence(app.graph) and Cache.fence(split.graph))
assert(verified(split.graph),"second player's graph must begin with current native authority")
local function refreshNoop(target,map,expected)
    local phases={}
    local job=target.bridge:mapJob(map)
    local refreshed
    for _=1,10000 do
        local state=job.step(1)
        if state.phase then phases[state.phase]=true end
        if state.done then assert(not state.error,state.error);refreshed=state.result;break end
    end
    assert(refreshed and refreshed.signature==expected.signature and refreshed.labelsVerified==true,"no-op native map refresh preserves complete source and labels")
    assert(not phases.native_source_nav and not phases.native_source_streets,"unchanged native refresh verifies its lease without reacquiring source geometry")
    return refreshed
end
for _=1,3 do source=refreshNoop(app,mapUI,source);splitSource=refreshNoop(split,splitMapUI,splitSource) end
local refreshBridge=Bridge.new(1)
refreshBridge:advance()
local refreshFiles={}
local refreshIO={read=function(path)return refreshFiles[path],refreshFiles[path] and nil or "not_found" end,
    write=function(path,value)refreshFiles[path]=value;return true end,remove=function(path)refreshFiles[path]=nil;return true end}
local refreshApp=(require "KnoxAtlas/App").new(refreshBridge,assert(Storage.new(refreshIO,refreshBridge:scope("default"))))
local refreshEpoch=refreshApp.roadLoadEpoch or 0
refreshApp:attachMap(mapUI,true)
for _=1,10000 do refreshApp.scheduler:tick(1,1000);if not refreshApp.roadLoadPending and #refreshApp.scheduler.jobs==0 then break end end
assert(not refreshApp.roadLoadPending and #refreshApp.roads>0,"public App forced no-op refresh returns to accepted geometry")
assert(refreshApp.roadLoadEpoch==refreshEpoch+1 and refreshApp.nativeRoadSourceState=="verified_native_source")
assert(not refreshApp.bridge.nativeRoadLabelsPendingPublication,"complete source does not repeatedly notify the App of unchanged labels")
for _=1,3 do refreshApp:tick() end
assert(refreshApp.roadLoadEpoch==refreshEpoch+1,"complete labels cannot cause a refresh every App update")
print("PASS public App forced refresh returns accepted geometry and complete label publication is consumed once")
local previousPlan,previousReveal=refreshApp.plan,refreshApp.settings["map.reveal"]
refreshApp.settings["map.reveal"]="full"
refreshApp.plan=assert(Routing.newPlan({{target={x=180,y=205,z=0,mapId=refreshApp.scope.maps}}},
    {mode="fixed",point={x=120,y=205,z=0,mapId=refreshApp.scope.maps}},{maxSnapDistance=0.01,alternativeCount=0},refreshApp.scope))
refreshApp.plan.id="native-noop-refresh-plan"
refreshApp:attachMap(mapUI,true)
assert(refreshApp:calculate(nil,true),"a route request waits for its current no-op native refresh")
local promoted=false
for _,entry in ipairs(refreshApp.scheduler.jobs) do if entry.job.key=="native-roads" then promoted=entry.job.priority==2 end end
assert(promoted,"a requested route retains interactive native refresh priority")
for _=1,10000 do refreshApp.scheduler:tick(1,1000);if #refreshApp.scheduler.jobs==0 then break end end
assert(refreshApp.preview and refreshApp.preview.status=="ready" and math.abs(refreshApp.preview.calculation.distanceTiles-60)<0.000001,"route waiting on native refresh returns the independently authored 60-tile corridor")
assert(refreshApp.scheduler.failed==0,"native refresh and queued route publish without errors")
refreshApp.plan,refreshApp.preview,refreshApp.settings["map.reveal"]=previousPlan,nil,previousReveal
local publicationEpoch=refreshApp.roadLoadEpoch
refreshApp.bridge.nativeRoadLabelsPendingPublication=true
for _=1,10 do refreshApp:tick() end
assert(refreshApp.roadLoadEpoch==publicationEpoch+1 and not refreshApp.roadLoadPending and not refreshApp.bridge.nativeRoadLabelsPendingPublication,"public App consumes one native label publication without a refresh loop")
assert(refreshApp.scheduler.failed==0,"native label publication completes without scheduler errors")
refreshApp:shutdown()
assert(Cache.fence(app.graph) and verified(app.graph) and Cache.fence(split.graph) and verified(split.graph),"isolated App refresh cleanup preserves both original owners")
print("PASS native no-op refresh preserves route priority and completes a 60-tile preview; one label publication produces one App refresh")
local stockBridgeNew,stockIngameState=Bridge.new,isIngameState
local bootstrapOwners={}
Bridge.new=function(...)
    local temporary=stockBridgeNew(...)
    bootstrapOwners[#bootstrapOwners+1]=temporary.nativeRoadCacheOwner
    return temporary
end
isIngameState=function() return false end
for iteration=1,1000 do
    nativeEvent("OnCreatePlayer",0)
    assert(atlas.getApp(0)==app and atlas.getApp(1)==split and #installed==2 and #detached==0,"repeated preplay actor creation preserves both real apps")
    if iteration==100 or iteration==1000 then
        tick()
        local retained=0
        for _,owner in ipairs(bootstrapOwners) do if nativeOwnershipPath(Cache,owner)~=false then retained=retained+1 end end
        assert(retained==1,"repeated preplay events retain only their latest temporary cache owner, events="..iteration.." retained="..retained)
        assert(Cache.fence(app.graph) and verified(app.graph) and Cache.fence(split.graph) and verified(split.graph),"bootstrap handoff preserves both real players' native geometry")
    end
end
Bridge.new=stockBridgeNew
local temporary=Bridge.new(0)
bootstrapOwners[#bootstrapOwners+1]=temporary.nativeRoadCacheOwner
assert(temporary:bootstrapRoadCache() and temporary:bootstrapRoadCache(),"repeated preparation on one bridge reuses verified geometry")
assert(nativeOwnershipPath(Cache,temporary.nativeRoadCacheOwner)~=false,"repeated preparation on one bridge preserves its latest temporary owner")
assert(nativeOwnershipPath(Cache,temporary)==false,"temporary bootstrap ownership must not retain its Bridge")
assert(Cache.peek(app.bridge),"a real app adopts the prepared cache")
for _,owner in ipairs(bootstrapOwners) do assert(nativeOwnershipPath(Cache,owner)==false,"real app adoption releases every temporary bootstrap token") end
temporary:shutdown()
app.bridge:releaseRoadCache()
assert(Cache.fence(split.graph) and verified(split.graph),"real app release after bootstrap adoption preserves the other player's geometry")
assert(Cache.peek(app.bridge),"the released app may reacquire the shared geometry")
isIngameState=stockIngameState
local oldBridge=app.bridge
oldBridge.inspectionIntent={container=first:getInventory()}
oldBridge.fuelObserver.state={vehicle=first}
app.plan=assert(Routing.newPlan({{point={x=120,y=200,z=0,mapId=app.scope.maps}}},{mode="current"},{objective="shortest"},app.scope))
app.plan.id="authored-plan"
local stopId=app.plan.stops[1].id
local calculation={feasible=true,planRevision=1,signature="lifecycle-calculation",legs={},points={}}
app.execution=assert(Navigation.start(app.plan,calculation,app.scope,"new"))
app.execution.reached[stopId]={kind="arrival"}
app.dirtyKinds.execution=true;app.dirtyKinds.draft=true
assert(nativeOwnershipPath({active=app},app)=="root.active","ownership diagnostic must follow a real table reference")
local replaced=nativeReplacePlayer(0,37)
nativeEvent("OnCreatePlayer",0);tick()
local changed=assert(atlas.getApp(0))
assert(changed~=app and changed.actor==replaced and not app.running and app.actor==nil)
assert(oldBridge.inspectionIntent==nil and oldBridge.fuelObserver.state==nil and oldBridge.containerContinuity.count==0)
assert(changed.scope.id==app.scope.id and changed.scope.world==app.scope.world and changed.storage.scopeText==legacy.scopeText)
assert(changed.scope.character=="37" and changed.waypoints[1].id=="authored" and changed.plan.id=="authored-plan")
assert(changed.execution and changed.execution.status=="paused" and changed.execution.reached[stopId],"previous trip stays historical")
assert(not Navigation.compatible(changed.execution,changed.plan,changed.scope),"another character cannot resume old progress")
assert(not Navigation.reconcile(changed.execution,changed.plan,changed.scope),"reconciliation cannot transfer old progress")
assert(atlas.getApp(1)==split and split.running and #detached==1,"replacement closes only its player slot")
local retiredBridgeQueries=0
oldBridge.mapSourceIdentity=function() retiredBridgeQueries=retiredBridgeQueries+1;return split.bridge:mapSourceIdentity() end
assert(Cache.fence(split.graph) and verified(split.graph),"single actor replacement must retain the other player's native geometry")
assert(retiredBridgeQueries==0,"shared geometry must not retain or call a released player Bridge")
local retainedApp=nativeOwnershipPath(Cache,app)
assert(retainedApp==false,"shared cache retains a retired App through "..tostring(retainedApp))
local retainedBridge=nativeOwnershipPath(Cache,oldBridge)
assert(retainedBridge==false,"shared cache retains a retired Bridge through "..tostring(retainedBridge))
local retainedMap=nativeOwnershipPath(Cache,mapUI)
assert(retainedMap==false,"shared cache retains a retired map UI through "..tostring(retainedMap))
nativeAllowed=false
assert(not Cache.fence(split.graph) and not verified(split.graph),"permission revocation must invalidate a surviving player's cached graph")
nativeAllowed=true
assert(Cache.fence(split.graph) and verified(split.graph),"restored permission must still require current native metadata")
assert(ISInventoryPage.onBackpackClick==backpack and ISInventoryTransferAction.start==transferStart,"shared observers remain installed once")
local fresh=assert(Navigation.start(changed.plan,calculation,changed.scope,"new"))
assert(not fresh.reached[stopId] and Navigation.compatible(fresh,changed.plan,changed.scope))
changed.execution=fresh;changed.dirtyKinds.execution=true
local reconnected=nativeReplacePlayer(0,37)
nativeEvent("OnCreatePlayer",0);tick()
local same=assert(atlas.getApp(0))
assert(same~=changed and same.actor==reconnected and same.scope.character=="37")
assert(same.bridge.sessionId~=changed.bridge.sessionId,"new native object gets fresh transient continuity even within the same wall tick")
assert(Navigation.compatible(same.execution,same.plan,same.scope) and same.execution.status=="paused","same saved character reconnect keeps eligible paused trip")
assert(not same.bridge.inspectionIntent and not same.guidance)
for replacement=1,6 do
    local previous=assert(atlas.getApp(0))
    local previousBridge=previous.bridge
    local previousMap={mapAPI={getStreetsAPI=function() return streets end}}
    local sharedSource=finish(previousBridge:mapJob(previousMap),previous.scheduler.clock)
    previous.graph=finish(Routing.graphJob(sharedSource.roads,{contentSignature=sharedSource.signature,spatialCellSize=128}))
    assert(Cache.fence(previous.graph) and verified(previous.graph))
    nativeReplacePlayer(0,37)
    nativeEvent("OnCreatePlayer",0);tick()
    assert(atlas.getApp(0)~=previous and not previous.running and previous.actor==nil)
    assert(Cache.fence(split.graph) and verified(split.graph),"repeated replacement preserves the other player's graph")
    for _,root in ipairs({Cache,require "KnoxAtlas/NativeRoadSource",split.graph}) do
        for _,target in ipairs({previous,previousBridge,previousMap}) do
            local retained=nativeOwnershipPath(root,target)
            assert(retained==false,"shared world geometry retains retired private state through "..tostring(retained))
        end
    end
end
print("PASS six actor replacements leave no retired App, Bridge or map UI reachable from shared Source, Cache or Graph")
nativePlayerAbsent(0)
nativeEvent("OnCreatePlayer",0);tick()
assert(atlas.pending[0] and atlas.getApp(0)==nil,"creation queued before the native player exists is retried")
nativeReplacePlayer(0,37);tick()
assert(atlas.getApp(0) and not atlas.pending[0])
local unknown=Bridge.new(0)
unknown.player=function() return {getUsername=function() return "native-lifecycle-account-0" end} end
local unknownScope=unknown:scope()
assert(unknownScope.character==nil and unknownScope.characterIdentityQuality=="unknown")
local unknownTrip=assert(Navigation.start(app.plan,calculation,unknownScope,"new"))
assert(Navigation.compatible(unknownTrip,app.plan,unknownScope),"unknown identity may guide a newly started live trip")
local nextUnknown=Bridge.new(0);nextUnknown.player=unknown.player
assert(not Navigation.compatible(unknownTrip,app.plan,nextUnknown:scope()),"unknown character cannot cold-resume through account identity")
unknown:shutdown();nextUnknown:shutdown()
local clockBridge=atlas.getApp(0).bridge
nativeWorldHours(13.7);clockBridge:advance()
local before=clockBridge:clock()
nativeWorldHours(13.5);clockBridge:advance()
local rollback=clockBridge:clock()
assert(rollback.gameHours<before.gameHours and rollback.worldDiscontinuity and rollback.worldClockGeneration==before.worldClockGeneration+1)
clockBridge:advance()
assert(not clockBridge:clock().worldDiscontinuity and clockBridge:clock().worldClockGeneration==rollback.worldClockGeneration,"epoch survives a missed observation tick")
nativeWorldHours(13.8);clockBridge:advance()
assert(not clockBridge:clock().worldDiscontinuity and clockBridge:clock().worldClockGeneration==rollback.worldClockGeneration)
assert(Cache.fence(split.graph) and verified(split.graph))
local barrierPlan=assert(Routing.newPlan({{target={x=180,y=205,z=0,mapId=split.scope.maps}}},
    {mode="fixed",point={x=120,y=205,z=0,mapId=split.scope.maps}},{maxSnapDistance=0.01,alternativeCount=0}))
local validRoute=finish(Routing.calculateJob(split.graph,barrierPlan,{}))
assert(validRoute.feasible and math.abs(validRoute.distanceTiles-60)<0.000001,"native rectangle route must span the authored 60 tiles")
local pendingRoute=Routing.calculateJob(split.graph,barrierPlan,{})
assert(not pendingRoute.step(1).done,"route must begin before its currentness check")
nativeRoadMutate()
assert(Cache.fence(split.graph),"cheap fences do not substitute for native fact comparison")
local obsoleteRoute=finish(pendingRoute)
assert(not obsoleteRoute.feasible and obsoleteRoute.conflicts[1].code=="native_source_unavailable","final native witness barrier must reject an in-flight route after a same-size Nav edit")
assert(not verified(split.graph) and not Cache.fence(split.graph),"same-size native metadata edits must fail the full witness check")
local current=finish(split.bridge:mapJob(splitMapUI))
split.graph=finish(Routing.graphJob(current.roads,{contentSignature=current.signature,spatialCellSize=128}))
assert(Cache.fence(split.graph) and verified(split.graph))
nativeRoadChange()
assert(not Cache.fence(split.graph) and not verified(split.graph),"native world metadata changes revoke every player's old cache")
current=finish(split.bridge:mapJob(splitMapUI))
split.graph=finish(Routing.graphJob(current.roads,{contentSignature=current.signature,spatialCellSize=128}))
assert(Cache.fence(split.graph) and verified(split.graph))
local disconnectedGraph=split.graph
nativeEvent("OnConnected")
assert(atlas.sessionSynchronized)
nativeEvent("OnDisconnect")
assert(not atlas.sessionSynchronized and atlas.getApp(0)==nil and atlas.getApp(1)==nil)
assert(not Cache.fence(disconnectedGraph),"global disconnect revokes all surviving world geometry")
for _,owner in ipairs(bootstrapOwners) do assert(nativeOwnershipPath(Cache,owner)==false,"global disconnect releases every temporary bootstrap token") end
assert(ISInventoryPage.onBackpackClick==stockBackpack and #detached==#installed)
require=stockRequire
print("PASS native player objects, native events, public startup, exact legacy storage, replacement, reconnect, split-screen, retry, unknown identity and world clock epochs")
return "PASS native cache lifecycle"
