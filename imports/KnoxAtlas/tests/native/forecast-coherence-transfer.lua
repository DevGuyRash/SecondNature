local Bridge=require "KnoxAtlas/Bridge"
local Memory=require "KnoxAtlas/Memory"
local Continuity=require "KnoxAtlas/ContainerContinuity"
local bridge=Bridge.new(0)
bridge.sessionId="transfer-conflict-session"
bridge.scopeId="transfer-conflict-world"
bridge.mapSignature="transfer-conflict-map"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
local loot={isCollapsed=false,inventoryPane={inventory=nativeContainer,isVisible=function() return true end,isReallyVisible=function() return true end},isVisible=function() return true end,isReallyVisible=function() return true end}
getPlayerLoot=function() return loot end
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
nativeClearItems()
nativeAddItem("Base.Hammer")
local memory=Memory.new(nil,{contamination="balanced"})
local rules=bridge:rules()
local first=accept(memory,observed(1,true),rules)
for visit=1,5 do
    nativeAddItem("Base.Nails")
    assert(accept(memory,observed(1+visit*24,true),rules).interval.learning.accepted)
end
local function estimated()
    local count=0
    for _,record in ipairs(memory:records()) do
        for _,forecast in pairs(record.properties.forecasts or {}) do
            if forecast.status=="estimated" then count=count+1 end
        end
    end
    return count
end
local beforeForecasts=estimated()
assert(beforeForecasts>0)
nativeAddItem("Base.Nails")
local before=assert(bridge:containerCounts(nativeContainer))
nativeAddItem("Base.Nails")
local after=assert(bridge:containerCounts(nativeContainer))
local result=memory:transfer({id="confirmed-transfer-conflicting-baseline",confirmed=true,containerId=first.containerId,
    scopeId=bridge.scopeId,sessionId=bridge.sessionId,gameHours=122,sessionMs=122*3600000,
    deltas={["Base.Nails"]=1},beforeCounts=before,afterCounts=after,playerOrigin=true})
assert(result.stateChanged and result.reason=="transfer_snapshot_does_not_match_baseline")
loot.inventoryPane.inventory=nil
local sample=sampleObservation(settings)
memory:observeInspection(pendingEvents,rules);pendingEvents={}
assert(sample==nil,"the next poll cannot reconcile a closed loot pane")
local saved=memory:serialize()
local summary="reason="..result.reason.." unresolved="..tostring(saved.containers[first.containerId].unresolvedOwnAction)
    .." publicEstimatedBefore="..beforeForecasts.." publicEstimatedAfter="..estimated().." validNextSample="..tostring(sample~=nil)
bridge:shutdown()
assert(estimated()==0,"a confirmed transfer conflict must withdraw forecasts derived from its unverified baseline before App publishes the changed state\n"..summary)
return "PASS "..summary
