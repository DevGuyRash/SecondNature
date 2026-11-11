if package and package.path then
    package.path="./Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
end

local realRequire=require
local multiplayer=true
local transactions={}
local nextTransaction=-128
local nativeCalls=0
local observerContainerReads=0
local itemSequence=0

function isClient() return multiplayer end
function isItemTransactionDone(id)
    return transactions[id]=="done" or transactions[id]==nil
end
function isItemTransactionRejected(id)
    return transactions[id]=="rejected" or transactions[id]==nil
end

local function counts(container)
    local result={}
    for _,item in ipairs(container.items) do result[item.id]=(result[item.id] or 0)+1 end
    return result
end

local function move(item,source,destination)
    if item.container~=source then return end
    for index,value in ipairs(source.items) do
        if value==item then table.remove(source.items,index); break end
    end
    destination.items[#destination.items+1]=item
    item.container=destination
end

local function create(action)
    action.transactionId=nextTransaction
    transactions[nextTransaction]="pending"
    nextTransaction=nextTransaction+1
    if nextTransaction==128 then nextTransaction=-128 end
    if nextTransaction==0 then nextTransaction=1 end
end

local Native={Type="ISInventoryTransferAction"}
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
function Native:begin() self.begun=true end
function Native:checkQueueList()
    for _,item in ipairs(self.merge or {}) do
        self.queueList[1].items[#self.queueList[1].items+1]=item
    end
    self.merge=nil
end
function Native:start()
    self.started=true
    if multiplayer then self:checkQueueList(); create(self) end
end
function Native:perform()
    nativeCalls=nativeCalls+1
    if not multiplayer then self:checkQueueList() end
    local batch=table.remove(self.queueList,1)
    if batch and not multiplayer then
        for _,item in ipairs(batch.items) do move(item,self.srcContainer,self.destContainer) end
    end
    if multiplayer then
        self:checkQueueList()
        transactions[self.transactionId]=nil
        self.transactionId=0
        if #self.queueList>0 then create(self) end
    end
    if #self.queueList==0 then self.started=false;NativeQueue.getTimedActionQueue(self.character):onCompleted(self) end
    return nil,"native-return",nil
end
function Native:stop()
    transactions[self.transactionId]=nil
    self.started=false
    NativeQueue.getTimedActionQueue(self.character):onCompleted(self)
end
function Native:forceCancel()
    self.started=false
    NativeQueue.getTimedActionQueue(self.character):removeFromQueue(self)
end

ISInventoryTransferAction=Native
require=function(name)
    if name=="TimedActions/ISInventoryTransferAction" then return Native end
    if name=="TimedActions/ISTimedActionQueue" then return NativeQueue end
    return realRequire(name)
end

local captureRawMs=2000
function getTimestampMs() captureRawMs=captureRawMs+1;return captureRawMs end
function getGameTime() return {getWorldAgeHours=function() return 2 end} end
function isGamePaused() return false end
local TransferObserver=require "KnoxAtlas/TransferObserver"
local Bridge=require "KnoxAtlas/Bridge"
local Memory=require "KnoxAtlas/Memory"
local Json=require "KnoxAtlas/Json"
local function container(id,x)
    local value={id=id,x=x or 100,items={}}
    function value:getItemWithID(identity)
        for _,entry in ipairs(self.items) do
            if entry.identity==identity then return entry end
        end
    end
    function value:containsID(identity) return self:getItemWithID(identity)~=nil end
    return value
end
local function item(id,owner)
    itemSequence=itemSequence+1
    local value={id=id,identity=itemSequence,container=owner}
    function value:getFullType() return self.id end
    function value:getID() return self.identity end
    function value:getContainer() return self.container end
    owner.items[#owner.items+1]=value
    return value
end
local actor={getPlayerNum=function() return 0 end}
local function action(source,destination,batches)
    local value=setmetatable({srcContainer=source,destContainer=destination,transactionId=0,
        character=actor,queueList=batches},{__index=Native})
    NativeQueue.add(value)
    return value
end
local function acknowledge(value)
    for _,entry in ipairs(value.queueList[1].items) do
        for index,sourceItem in ipairs(value.srcContainer.items) do
            if sourceItem==entry then table.remove(value.srcContainer.items,index); break end
        end
        entry.container=nil
        local replacement=item(entry.id,value.destContainer)
        replacement.identity=entry.identity
    end
    transactions[value.transactionId]="done"
end
local function locator(value)
    if value.id=="player" then return nil end
    return {id=value.id,x=value.x,y=200,z=0,mapId="fixture-map",objectIndex=1,containerIndex=0,
        objectType="crate",sprite="fixture-crate",replacementToken="original"}
end
local function app(scope)
    local value={actor=actor,scope={id=scope or "fixture-world"},memory=Memory.new(),records={},results={},
        bridge=Bridge.new(0)}
    value.bridge.sessionId="fixture-session"
    value.bridge.sessionMs,value.bridge.gameHours=2000,2
    value.bridge.scopeId=value.scope.id
    value.bridge.worldClockGeneration=1
    value.bridge.inspectionSink=function()
        value.memory:observeInspection(value.bridge:takeInspectionEvents())
    end
    function value.bridge:clock() return {sessionId=self.sessionId,sessionMs=2000,gameHours=2} end
    function value.bridge:containerLocator(value) return locator(value) end
    function value.bridge:containerCounts(value) observerContainerReads=observerContainerReads+1;return counts(value) end
    function value:observeTransfer(record)
        self.records[#self.records+1]=record
        self.results[#self.results+1]=self.memory:transfer(record)
    end
    return value
end
local function inspect(value,owner,items,hours)
    hours=hours or 1
    return value.memory:accept({visible=true,scopeId=value.scope.id,locator=locator(owner),
        identityQuality="verified",origin="natural",containerClass="crate",gameHours=hours,sessionMs=hours*1000,
        sessionId="fixture-session",inspectionId="inspection-"..owner.id.."-"..hours,
        runtimeMode=multiplayer and "multiplayer" or "singleplayer",sync=multiplayer and "stabilized" or "verified",
        settled=true,counts=items or counts(owner),countSemanticsVerified=true})
end
local function baseline(value,id)
    return value.memory:serialize().containers[id].baseline.counts
end
local function containerProperties(value,id)
    for _,record in ipairs(value.memory:records()) do
        if record.kind=="memory_container" and record.properties.memoryId==id then return record.properties end
    end
    error("The remembered container must remain publicly available")
end
local function primitive(value)
    local kind=type(value)
    assert(kind=="nil" or kind=="boolean" or kind=="number" or kind=="string" or kind=="table",
        "Transfer records must contain only persistable values")
    if kind=="table" then
        assert(getmetatable(value)==nil,"A transfer record retained a native object")
        for key,entry in pairs(value) do primitive(key); primitive(entry) end
    end
end

local current=app()
local detach,forgetPlayer=TransferObserver.install(function(playerNum)
    assert(playerNum==0,"An action must retain its local player identity")
    return current
end)
local crate,player=container("cupboard"),container("player",101)
local a1,a2,c1=item("A",crate),item("A",crate),item("C",player)
local initial=inspect(current,crate)
local beforeTake=baseline(current,initial.containerId)
local take=action(crate,player,{{items={a1}}})
assert(take.begun and NativeQueue.getTimedActionQueue(actor).queue[1]==take,"The stock queue contract begins its first nonempty action")
take:start()
assert(take.transactionId==-128 and #current.records==0,"Starting a signed-byte transaction cannot journal an unconfirmed transfer")
acknowledge(take)
assert(a1:getContainer()==nil and player:getItemWithID(a1:getID())~=a1 and take.queueList[1].items[1]==a1,
    "Native MP remove/add packets replace the destination item without replacing nested queue references")
local first,second,third=take:perform()
assert(NativeQueue.getTimedActionQueue(actor):indexOf(take)==-1,"Completed native actions leave their actual actor queue")
assert(first==nil and second=="native-return" and third==nil,"Observation must preserve native return values")
assert(#current.records==1 and current.results[1].changed,"A completed negative transaction must enter the own-action journal")
assert(current.records[1].nativeTransactionId==-128 and current.records[1].deltas.A==-1,
    "The journal must identify the confirmed signed transaction and removal")
assert(beforeTake.A==2 and baseline(current,initial.containerId).A==1,
    "The pre-interaction snapshot must precede server movement")
local deposit=action(player,crate,{{items={c1}}})
deposit:start(); acknowledge(deposit); deposit:perform()
local stock=baseline(current,initial.containerId)
assert(stock.A==1 and stock.C==1 and #current.memory:serialize().actionOrder==2,
    "Taking one A and adding one C must leave remembered contents of one A and one C")
assert(current.memory:serialize().containers[initial.containerId].sync=="stabilized",
    "A confirmed own transfer cannot promote an MP inspection to verified synchronization")
for _,record in ipairs(current.records) do primitive(record) end
local duplicateCount=#current.records
take:perform()
assert(#current.records==duplicateCount,"Repeating a cleared transaction cannot produce another journal entry")

current=app()
local bulk,bag=container("bulk"),container("player")
local values={}
for _=1,20 do values[#values+1]=item("A",bulk) end
local last=item("C",bulk)
local bulkInitial=inspect(current,bulk)
local batched=action(bulk,bag,{{items=values},{items={last}}})
batched:start(); acknowledge(batched); batched:perform()
assert(#current.records==1 and current.records[1].deltas.A==-20 and baseline(current,bulkInitial.containerId).C==1,
    "A native merged batch must journal all twenty items before the action starts its next batch")
acknowledge(batched); batched:perform()
assert(#current.records==2 and current.records[2].deltas.C==-1 and counts(bulk).A==nil and counts(bulk).C==nil,
    "The next transaction on the same action must have an independent confirmed batch")
assert(current.records[1].id~=current.records[2].id,"A reused timed action needs distinct journal identifiers")

current=app()
local from,to=container("from"),container("to",101)
local between=item("A",from)
local fromInitial,toInitial=inspect(current,from),inspect(current,to)
local crossing=action(from,to,{{items={between}}})
crossing:start(); acknowledge(crossing); crossing:perform()
assert(#current.records==2 and baseline(current,fromInitial.containerId).A==nil and baseline(current,toInitial.containerId).A==1,
    "Moving between known containers must journal one removal and one addition")

for _,state in ipairs({"pending","rejected","missing","zero"}) do
    current=app()
    local source,destination=container("unconfirmed"),container("player")
    local value=item("A",source)
    inspect(current,source)
    local unconfirmed=action(source,destination,{{items={value}}})
    unconfirmed:start()
    move(value,source,destination)
    if state=="missing" then transactions[unconfirmed.transactionId]=nil
    elseif state=="zero" then unconfirmed.transactionId=0
    else transactions[unconfirmed.transactionId]=state end
    unconfirmed:perform()
    assert(#current.records==0,"Inventory count changes without a live accepted acknowledgement cannot establish player origin")
end

current=app()
local cancelledSource,cancelledDest=container("cancelled"),container("player")
local cancelled=action(cancelledSource,cancelledDest,{{items={item("A",cancelledSource)}}})
cancelled:start(); cancelled:stop()
assert(NativeQueue.getTimedActionQueue(actor):indexOf(cancelled)==-1,"Cancelled native actions leave their actual actor queue")
assert(#current.records==0,"Cancelling an action must not create a confirmed transfer")

for _,failure in ipairs({"wrong-instance","wrong-type","still-in-source"}) do
    current=app()
    local source,destination=container("invalid-arrival"),container("player")
    local intended=item("A",source)
    inspect(current,source)
    local invalid=action(source,destination,{{items={intended}}})
    invalid:start(); acknowledge(invalid)
    local arrived=destination:getItemWithID(intended:getID())
    if failure=="wrong-instance" then arrived.identity=arrived.identity+10000
    elseif failure=="wrong-type" then arrived.id="C"
    else source.items[#source.items+1]=intended; intended.container=source end
    invalid:perform()
    assert(#current.records==0,"An accepted acknowledgement must match the moved item's ID, type and source removal")
end

current=app()
local staleSource,staleDest=container("stale"),container("player")
local stale=action(staleSource,staleDest,{{items={item("A",staleSource)}}})
stale:start(); acknowledge(stale)
current=app("another-profile")
stale:perform()
assert(#current.records==0,"A completed action cannot cross a profile boundary")

current=app()
local lateSource,lateDest=container("late"),container("player")
local lateFirst=item("A",lateSource)
item("A",lateSource)
local lateInitial=inspect(current,lateSource)
local late=action(lateSource,lateDest,{{items={lateFirst}}})
create(late); acknowledge(late); late:perform()
assert(#current.records==1 and current.records[1].beforeCounts==nil and current.results[1].changed
    and baseline(current,lateInitial.containerId).A==1,
    "Attaching after native start may apply only an acknowledged delta consistent with the remembered baseline")

current=app()
local changedSource,changedDest=container("changed-batch"),container("player")
local intended,foreign=item("A",changedSource),item("C",changedSource)
inspect(current,changedSource)
local changedBatch=action(changedSource,changedDest,{{items={intended}}})
changedBatch:start(); acknowledge(changedBatch)
move(foreign,changedSource,changedDest)
changedBatch.queueList[1].items={foreign}
changedBatch:perform()
assert(#current.records==0,"An acknowledged transaction cannot confirm a different item substituted into its batch")

current=app()
local mixedSource,mixedDest=container("interference"),container("player")
local own=item("A",mixedSource)
item("A",mixedSource)
local mixedInitial=inspect(current,mixedSource)
local mixed=action(mixedSource,mixedDest,{{items={own}}})
mixed:start(); acknowledge(mixed)
item("C",mixedSource)
mixed:perform()
assert(#current.records==1 and current.records[1].deltas.A==-1 and current.records[1].deltas.C==nil
    and current.results[1].changed and baseline(current,mixedInitial.containerId).A==2-1
    and baseline(current,mixedInitial.containerId).C==nil,
    "Only the acknowledged own removal adjusts remembered counts before another legitimate inspection")
local adjusted=current.memory:serialize().containers[mixedInitial.containerId].baseline
assert(adjusted.awaitingOwnReconciliation==true and observerContainerReads==0,
    "An own-action adjustment remains unreconciled without reading hidden container contents")
local public=containerProperties(current,mixedInitial.containerId)
assert(public.completeContainerInventory==false and public.uncertainty=="bounded_stabilization_not_verified_sync",
    "The public MP record retains incomplete inventory and synchronization uncertainty")
local learning=current.memory:summary().learning
local learningRevision=learning.revision
local mechanics=Json.encode(learning.mechanics)
local reconciliation=inspect(current,mixedSource,nil,3)
assert(reconciliation.changed and baseline(current,mixedInitial.containerId).A==1
    and baseline(current,mixedInitial.containerId).C==1,
    "Only a subsequent ordinary inspection may reconcile the actual foreign addition")
assert(not current.memory:serialize().containers[mixedInitial.containerId].baseline.awaitingOwnReconciliation,
    "The later observed snapshot replaces the derived own-action adjustment")
public=containerProperties(current,mixedInitial.containerId)
assert(public.completeContainerInventory==false and public.uncertainty=="bounded_stabilization_not_verified_sync"
    and reconciliation.interval==nil and current.memory:summary().learning.revision==learningRevision
    and Json.encode(current.memory:summary().learning.mechanics)==mechanics,
    "A bounded MP inspection retains causal uncertainty and cannot promote unseen interference into restock learning")

multiplayer=false
current=app()
local localSource,localDest=container("local"),container("player")
local localFirst,localSecond,localThird=item("A",localSource),item("A",localSource),item("A",localSource)
local localInitial=inspect(current,localSource)
local localAction=action(localSource,localDest,{{items={localFirst}}})
localAction.merge={localSecond,localThird}
localAction:start(); localAction:perform()
assert(#current.records==1 and current.records[1].deltas.A==-3 and baseline(current,localInitial.containerId).A==nil,
    "Singleplayer must capture the entire batch merged inside perform before any item moves")

local pendingActions={}
for index=1,16 do
    local source,destination=container("old-actor-"..index),container("player")
    pendingActions[index]=action(source,destination,{{items={item("A",source)}}})
    pendingActions[index]:start()
end
forgetPlayer(0)
actor={getPlayerNum=function() return 0 end}
current=app()
pendingActions[1]:perform()
assert(#current.records==0,"A late action from the replaced actor cannot be attributed to the new actor in the same slot")
local newSource,newDest=container("replacement-actor"),container("player")
local replacementAction=action(newSource,newDest,{{items={item("A",newSource)}}})
inspect(current,newSource)
replacementAction:start();replacementAction:perform()
assert(#current.records==1 and current.results[1].changed,"Per-player cleanup releases pending capacity for the replacement actor")

local ours=Native.perform
local foreignCalls=0
local foreign=function(self,...)
    foreignCalls=foreignCalls+1
    return ours(self,...)
end
Native.perform=foreign
detach(); detach()
assert(Native.perform==foreign,"Detach must preserve a wrapper installed by another mod")
local source,destination=container("detached"),container("player")
local detached=action(source,destination,{{items={item("A",source)}}})
local before=#current.records
detached:start(); detached:perform()
assert(foreignCalls==1 and #current.records==before and #destination.items==1,
    "Detached observation must preserve native movement and foreign wrappers without reporting")
assert(nativeCalls>0,"The protocol fixture must exercise native action callbacks")
assert(observerContainerReads==0,"The observer never performs an extra full-container read")

return "PASS Kahlua transfer observer protocol contract with simulated native action and inventory boundaries; live gameplay is a separate check"
