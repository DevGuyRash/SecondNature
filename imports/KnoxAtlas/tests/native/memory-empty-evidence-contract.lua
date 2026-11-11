if package and package.path then
    package.path="./Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
end

local Memory=require "KnoxAtlas/Memory"
local App=require "KnoxAtlas/App"
local Bridge=require "KnoxAtlas/Bridge"
local transaction="pending"
function isClient() return true end
function isItemTransactionDone() return transaction=="done" end
function isItemTransactionRejected() return false end
function getTimestampMs() return 2000 end
function isGamePaused() return false end
function getGameTime() return {getWorldAgeHours=function() return 2 end} end

local Native={Type="ISInventoryTransferAction"}
function Native:start() self.started=true;self.transactionId=-128 end
function Native:perform() self.queueList={};self.started=false;return "native-return" end
function Native:stop() self.started=false end
ISInventoryTransferAction=Native
ISTimedActionQueue={}
local realRequire=require
require=function(name)
    if name=="TimedActions/ISInventoryTransferAction" then return Native end
    if name=="TimedActions/ISTimedActionQueue" then return ISTimedActionQueue end
    return realRequire(name)
end
local TransferObserver=require "KnoxAtlas/TransferObserver"
local actor={getPlayerNum=function() return 0 end}
local crate={items={}}
local player={items={}}
local locator={id="crate-one",x=100,y=200,z=0,mapId="fixture-map",objectIndex=1,containerIndex=0,
    objectType="crate",sprite="fixture-crate",replacementToken="original"}
local function item(id,identity,owner)
    local value={id=id,identity=identity,container=owner}
    function value:getFullType() return self.id end
    function value:getID() return self.identity end
    function value:getContainer() return self.container end
    owner.items[#owner.items+1]=value
    return value
end
for _,owner in ipairs({crate,player}) do
    function owner:getItemWithID(identity)
        for _,value in ipairs(self.items) do if value.identity==identity then return value end end
    end
    function owner:containsID(identity) return self:getItemWithID(identity)~=nil end
end
local bridge=Bridge.new(0)
bridge.sessionId="fixture-session";bridge.sessionMs=2000
function bridge:clock() return {sessionId=self.sessionId,sessionMs=self.sessionMs,gameHours=2} end
function bridge:containerLocator(owner) if owner==crate then return locator end end
local inventoryReads=0
function bridge:containerCounts() inventoryReads=inventoryReads+1;return {} end
local app=setmetatable({actor=actor,scope={id="fixture-world"},memory=Memory.new(),bridge=bridge,
    recovery={},running=true,dirtyKinds={},transfers={},results={},publications=0},App)
function app:_privatePartitions() end
function app:_queueIndex() end
function app:publish() self.publications=self.publications+1;self.published=self.memory:records() end
function app:observeTransfer(record)
    self.transfers[#self.transfers+1]=record
    local result=App.observeTransfer(self,record)
    self.results[#self.results+1]=result
    return result
end
local observed=app.memory:accept({visible=true,scopeId=app.scope.id,locator=locator,identityQuality="verified",
    origin="natural",containerClass="crate",buildingId="B",gameHours=1,sessionMs=1000,
    sessionId="fixture-session",inspectionId="inspection-one",sync="verified",settled=true,
    counts={A=1},countSemanticsVerified=true})
local a=item("A",1,crate)
local detach=TransferObserver.install(function() return app end)
local action=setmetatable({Type=Native.Type,character=actor,srcContainer=crate,destContainer=player,
    transactionId=0,queueList={{items={a}}}}, {__index=Native})
action:start()
item("C",2,crate)
table.remove(crate.items,1);a.container=nil
item("A",1,player)
transaction="done"
assert(action:perform()=="native-return","Observation must preserve the native action return")
assert(crate.items[1].id=="C" and #crate.items==1,"The foreign C addition remains in the world")
assert(#app.transfers==1 and app.results[1].changed,"The acknowledged own removal reaches Memory through App")
assert(app.transfers[1].afterCounts==nil and app.transfers[1].beforeCounts==nil,
    "A confirmed item transaction does not authorize a container snapshot")
assert(inventoryReads==0,"The observer cannot read unseen contents to decide whether a container is empty")
assert(app.publications==1 and app.dirtyKinds.memory,"App must publish the changed own-action memory")
local public
for _,record in ipairs(app.published) do
    if record.kind=="memory_container" then public=record.properties end
    assert(record.kind~="remembered_item","Unobserved C cannot enter remembered contents")
end
assert(public and public.inspected and public.contentsRemembered and public.observedEmpty==false,
    "A zero derived count must not claim an observed-empty container")
assert(public.observedEmptyKnownContainers==0 and app.memory:summary().observedEmptyKnownContainers==0,
    "Building and global empty counts cannot include the derived zero")
local saved=app.memory:serialize()
local remembered=saved.containers[observed.containerId]
assert(remembered.baseline.count==0 and remembered.baseline.counts.A==nil and remembered.baseline.counts.C==nil,
    "The remembered baseline must apply the known removal without inventing unseen contents")
assert(remembered.baseline.awaitingOwnReconciliation and #saved.actionOrder==1 and #remembered.journal==1,
    "The confirmed receipt and journal remain available for ordinary reconciliation")
assert(App.observeTransfer(app,app.transfers[1]).changed==false and app.publications==1,
    "The confirmed transaction must remain idempotent")
detach()
require=realRequire
print("PASS acknowledged own removal preserves derived memory without a false empty observation or inventory read")
