local Bridge=require "KnoxAtlas/Bridge"
local Memory=require "KnoxAtlas/Memory"
local Json=require "KnoxAtlas/Json"
local Continuity=require "KnoxAtlas/ContainerContinuity"

local bridge=Bridge.new(0)
local previousLoot=getPlayerLoot
getPlayerLoot=function()
    return {isCollapsed=false,inventoryPane={inventory=nativeContainer,isVisible=function() return true end,
        isReallyVisible=function() return true end},isVisible=function() return true end,isReallyVisible=function() return true end}
end
bridge.sessionId="native-container-session-one"
bridge.mapSignature="native-container-map"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
Events.OnObjectAboutToBeRemoved.Add(function(object) bridge:containerLocationChanged(object,"observed_object_removal") end)
Events.OnObjectAdded.Add(function(object) bridge:containerLocationChanged(object,"observed_object_addition") end)
Events.LoadGridsquare.Add(function(square) bridge:containerLocationChanged(square,"loaded_tile_continuity_changed") end)

local function sample(visit,counts)
    return {scopeId="native-container-world",locator=assert(bridge:containerLocator(nativeContainer)),
        identityQuality="composed",origin="unknown",containerKind="fixture",containerClass="crate",
        counts=counts,gameHours=visit,sessionMs=visit*3600000,sessionId=bridge.sessionId,
        sync="verified",visible=true,inspectionId="visit-"..visit,visitId="visit-"..visit,
        settled=true,pendingTransfers=0,countSemantics="direct_item_entries",contamination={}}
end

local memory=Memory.new()
local firstSample=sample(1,{["Base.Hammer"]=2})
local first=memory:accept(firstSample)
assert(first.changed and first.containerId,"native fixture establishes remembered observations")
assert(memory:setManual(first.containerId,true))
local same=sample(2,{["Base.Hammer"]=2})
assert(same.locator.replacementToken==firstSample.locator.replacementToken,"no invalidation preserves only composed continuity")
assert(memory:accept(same).containerId==first.containerId)
bridge:beginInspection(nativeContainer)
assert(bridge.inspectionIntent,"native inspection intent exists before replacement")
nativeUnrelatedObjectEvents()
assert(bridge:containerLocator(nativeContainer).replacementToken==firstSample.locator.replacementToken,"an unrelated appended object does not invalidate the inspected fixture")
assert(bridge.inspectionIntent,"unrelated object events preserve deliberate inspection")
local oldObject=nativeFixture
nativeReplaceFixture()
local changed=sample(3,{["Base.Nails"]=1})
assert(changed.locator.id==firstSample.locator.id and changed.locator.sprite==firstSample.locator.sprite,"replacement has the same native slot and sprite")
assert(changed.locator.replacementToken~=firstSample.locator.replacementToken,"native object events distinguish the replacement")
assert(bridge.inspectionIntent==nil,"observed replacement requires another deliberate inspection")
assert(bridge:containerLocator(oldObject:getContainer())==nil,"removed native fixture cannot remain inspectable")
local second=memory:accept(changed)
assert(second.containerId~=first.containerId,"replacement cannot inherit the former identity")
local old=memory.state.containers[first.containerId]
local fresh=memory.state.containers[second.containerId]
assert(old.quarantined and old.manualComplete and old.baseline.counts["Base.Hammer"]==2,"historical authored completion and observations remain retained")
assert(not fresh.manualComplete and fresh.baseline.counts["Base.Nails"]==1 and fresh.baseline.counts["Base.Hammer"]==nil,"replacement has its own baseline and no inherited completion")
assert(fresh.identityQuality=="composed" and fresh.origin=="unknown","events do not establish a durable identity or natural origin")
nativeReloadTile()
local reloaded=memory:accept(sample(4,{["Base.Nails"]=1}))
assert(reloaded.containerId~=second.containerId and memory.state.containers[second.containerId].quarantined,"a reloaded tile cannot certify physical continuity")
local restored=Memory.new(assert(Json.decode(Json.encode(memory:serialize()))))
bridge.sessionId="native-container-session-two"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
local afterRestart=restored:accept(sample(5,{["Base.Nails"]=1}))
assert(afterRestart.containerId~=reloaded.containerId,"a new native session cannot inherit an unverified fixture baseline")
assert(restored.state.containers[reloaded.containerId].quarantineReason=="continuity_unverified_after_session")
assert(not restored.state.containers[afterRestart.containerId].manualComplete)
getPlayerLoot=previousLoot
bridge:shutdown()
assert(bridge.containerContinuity.count==0 and bridge.inspectionIntent==nil)
print("PASS native object/slot identity, event-bus replacement, deliberate inspection, reload, restart and historical quarantine")
