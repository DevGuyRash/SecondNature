local Bridge=require "KnoxAtlas/Bridge"
local Memory=require "KnoxAtlas/Memory"
local Continuity=require "KnoxAtlas/ContainerContinuity"
local Json=require "KnoxAtlas/Json"

local bridge=Bridge.new(0)
bridge.sessionId="lineage-native-session"
bridge.scopeId="lineage-native-world"
bridge.mapSignature="lineage-native-map"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
Events.OnObjectAboutToBeRemoved.Add(function(object) bridge:containerLocationChanged(object,"observed_object_removal") end)
Events.OnObjectAdded.Add(function(object) bridge:containerLocationChanged(object,"observed_object_addition") end)
getPlayerLoot=function() return {isCollapsed=false,inventoryPane={inventory=nativeContainer,isVisible=function() return true end,isReallyVisible=function() return true end},isVisible=function() return true end,isReallyVisible=function() return true end} end
local observationRawMs=0
getTimestampMs=function() return observationRawMs end
getGameTime=function() return {getWorldAgeHours=function() return bridge.gameHours end} end
isGamePaused=function() return false end
local sampleEvents=setmetatable({},{__mode="k"})
local pendingEvents={}
local inspectionObservers=setmetatable({},{__mode="k"})
bridge.inspectionSink=function()
    local events=bridge:takeInspectionEvents()
    for memory,rules in pairs(inspectionObservers) do memory:observeInspection(events,rules) end
end
local function selectInspection(container)
    observationRawMs=math.max(observationRawMs,bridge.sessionMs)
    bridge:endInspection("test_revisit")
    local request=bridge:inspectionSelectionAttempt(container,"mouse")
    bridge:inspectionSelectionResult(request,container,true,"mouse")
end
local function sampleObservation(settings)
    observationRawMs=math.max(observationRawMs+200,bridge.sessionMs)
    local observation=bridge:inventoryObservation(settings)
    for _,event in ipairs(observation.events) do pendingEvents[#pendingEvents+1]=event end
    local sample=observation.derivedSettledSample
    if sample then sampleEvents[sample]=pendingEvents end
    return sample
end
local function accept(memory,sample,rules)
    inspectionObservers[memory]=rules
    memory:observeInspection(sampleEvents[sample] or {},rules)
    if sampleEvents[sample]==pendingEvents then pendingEvents={} end
    return memory:accept(sample,rules)
end
local settings={["memory.dwellSeconds"]=0,["memory.settleMs"]=0}
local function observed(hours,newInspection)
    bridge.gameHours,bridge.sessionMs=hours,hours*3600000
    if newInspection then selectInspection(nativeContainer) end
    return assert(sampleObservation(settings))
end
local rules=bridge:rules()
nativeClearItems()
nativeAddItem("Base.Hammer")
local first=observed(1,true)
assert(first.buildingClusterId=="native-building|lineage-native-map|98|198|150|205")
assert(first.identityQuality=="composed" and first.origin=="unknown")
local memory=Memory.new(nil,{contamination="balanced"})
local accepted=accept(memory,first,rules)
for visit=1,5 do
    nativeAddItem("Base.Nails")
    assert(accept(memory,observed(1+24*visit,true),rules).interval.learning.accepted)
end
local mechanics=Json.encode(memory:summary().learning.mechanics)
local cluster=memory:serialize().containers[accepted.containerId].learningClusterId
for alias=1,20 do
    nativeSetBuildingId(alias)
    local sample=observed(121+alias,false)
    assert(sample.buildingId==tostring(alias) and sample.buildingClusterId==cluster)
    accept(memory,sample,rules)
end
nativeAddItem("Base.Nails")
local relabeled=accept(memory,observed(169,true),rules)
assert(relabeled.interval.learning.accepted and not relabeled.interval.learning.heldOut
    and not relabeled.interval.learning.forecastScored)
assert(relabeled.interval.learning.calibration.prospectiveOutcomes==0)
assert(memory:summary().learning.calibration.noPooling==true,"An unselected global summary cannot pool cohort outcomes")
memory=Memory.new(assert(Json.decode(Json.encode(memory:serialize()))))
local before=memory:serialize().containers[accepted.containerId].baseline.counts
nativeAddItem("Base.Nails")
local direct=observed(170,false)
local own=memory:transfer({id="lineage-own-addition",confirmed=true,containerId=accepted.containerId,
    gameHours=170,sessionMs=170*3600000,sessionId=bridge.sessionId,deltas={["Base.Nails"]=1},
    beforeCounts=before,afterCounts=direct.counts})
assert(own.changed)
local revision=memory:summary().learning.revision
accept(memory,direct,rules)
local baseline=memory:serialize().containers[accepted.containerId].baseline
assert(baseline.countSource=="native_direct_entries" and #baseline.intervalExclusions==0)
assert(memory:summary().learning.revision==revision,"confirmed own actions and reconciliation are not revisit trials")
local afterOwn=accept(memory,observed(193,true),rules)
assert(afterOwn.interval.learning.accepted and afterOwn.interval.added==0 and afterOwn.interval.removed==0
    and afterOwn.interval.outcome==false,"the next revisit compares the direct post-action baseline")
nativeSetBuildingBounds(98,198,152,205)
local changedBounds=observed(194,false)
assert(changedBounds.buildingClusterId~=cluster)
accept(memory,changedBounds,rules)
nativeSelectFixture(1)
nativeAddItem("Base.Hammer")
local other=accept(memory,observed(195,true),rules)
nativeAddItem("Base.Nails")
local shared=accept(memory,observed(217,true),rules)
assert(shared.interval.learning.accepted and not shared.interval.learning.heldOut,
    "a new fixture follows the retained physical building alias after bounds change")
local stored=memory:serialize()
local aliasEntry=stored.revisitLineages.entries[stored.containers[other.containerId].learningLineageId]
assert(aliasEntry.clusterId==cluster and shared.interval.learning.calibration.buildings==0)
assert(Json.encode(memory:summary().learning.mechanics)==mechanics)
local reloaded=Memory.new(assert(Json.decode(Json.encode(stored))))
nativeSelectFixture(0)
nativeReplaceFixture()
accept(reloaded,observed(241,true),rules)
nativeAddItem("Base.Nails")
local replaced=accept(reloaded,observed(265,true),rules)
assert(replaced.interval.learning.accepted and not replaced.interval.learning.heldOut,
    "observed fixture replacement cannot move a physical tile to a different fold")
bridge.sessionId="lineage-native-next-session"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
local nextSession=Memory.new(assert(Json.decode(Json.encode(reloaded:serialize()))))
accept(nextSession,observed(289,true),rules)
nativeAddItem("Base.Nails")
local continued=accept(nextSession,observed(313,true),rules)
assert(continued.interval.learning.accepted and not continued.interval.learning.heldOut,
    "a new continuity session preserves the persisted physical building fold")
nativeSetBuildingBounds(0,0,0,0)
local noGeometry=Memory.new(nil,{contamination="balanced"})
nativeSelectFixture(3)
nativeSetBuildingId(1)
accept(noGeometry,observed(337,true),rules)
for visit=1,5 do
    nativeAddItem("Base.Nails")
    assert(accept(noGeometry,observed(337+24*visit,true),rules).interval.learning.accepted)
end
nativeSelectFixture(2)
nativeSetBuildingId(2)
accept(noGeometry,observed(481,true),rules)
nativeAddItem("Base.Nails")
local unlabeled=accept(noGeometry,observed(505,true),rules)
assert(unlabeled.interval.learning.heldOut and not unlabeled.interval.learning.forecastScored
    and unlabeled.interval.learning.scoreReason=="independent_building_geometry_unavailable",
    "a previously unseen native building ID cannot prove independent geometry")
assert(unlabeled.interval.learning.calibration.prospectiveOutcomes==0)
bridge:shutdown()
return "PASS native geometry, twenty metadata aliases, distinct fixtures, persisted aliases, bounds corrections, replacement and session lineage, missing-geometry abstention, confirmed own-action reconciliation, unchanged mechanics, and zero fabricated calibration"
