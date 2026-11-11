local Bridge=require "KnoxAtlas/Bridge"
local Storage=require "KnoxAtlas/Storage"
local Navigation=require "KnoxAtlas/Navigation"
local Memory=require "KnoxAtlas/Memory"
local Json=require "KnoxAtlas/Json"
local Routing=require "KnoxAtlas/Routing"
local function finish(job)
    for _=1,10000 do local result=job.step(1024);if result.done then assert(not result.error,result.error);return result.result end end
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
nativeEvent("OnConnected")
assert(atlas.sessionSynchronized)
nativeEvent("OnDisconnect")
assert(not atlas.sessionSynchronized and atlas.getApp(0)==nil and atlas.getApp(1)==nil)
assert(ISInventoryPage.onBackpackClick==stockBackpack and #detached==#installed)
require=stockRequire
print("PASS native player objects, native events, public startup, exact legacy storage, replacement, reconnect, split-screen, retry, unknown identity and world clock epochs")
return "PASS native lifecycle"
