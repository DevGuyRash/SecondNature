local Bridge=require "KnoxAtlas/Bridge"
local Memory=require "KnoxAtlas/Memory"
local Continuity=require "KnoxAtlas/ContainerContinuity"
local Json=require "KnoxAtlas/Json"
local bridge=Bridge.new(0)
bridge.sessionId="rules-generation-session"
bridge.scopeId="rules-generation-world"
bridge.mapSignature="rules-generation-map"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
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
nativeSelectFixture(0)
nativeClearItems()
nativeAddItem("Base.Hammer")
local memory=Memory.new(nil,{contamination="balanced"})
local rules=bridge:rules()
local first=accept(memory,observed(1,true),rules)
for visit=1,5 do
    nativeAddItem("Base.Nails")
    assert(accept(memory,observed(1+visit*24,true),rules).interval.learning.accepted)
end
nativeSelectFixture(1)
nativeClearItems()
nativeAddItem("Base.Hammer")
local second=accept(memory,observed(122,true),rules)
assert(second.forecasts["24_72h"].status=="estimated")
local changedRules={signature="different-visible-rules-generation",inspectionPolicy="ordinary_gameplay"}
local refreshed=accept(memory,observed(123,false),changedRules)
assert(refreshed.forecasts["24_72h"].status=="unknown")
local saved=memory:serialize()
local oldReference=assert(saved.containers[first.containerId].forecasts["24_72h"])
local oldStored=assert(saved.learning.forecasts[oldReference.id])
local old
for _,record in ipairs(memory:records()) do
    if record.kind=="memory_container" and record.properties.memoryId==first.containerId then
        old=record.properties.forecasts["24_72h"]
    end
end
assert(old and old.id==oldReference.id and old.baselineId==oldReference.baselineId,
    "The historical public payload resolves the exact saved forecast reference")
assert(old.historicalStatus==oldStored.public.status,"The historical status belongs to that saved forecast payload")
local publicStatus
for _,record in ipairs(memory:records()) do
    if record.id=="memory:"..first.containerId then
        publicStatus=(record.properties.forecasts["24_72h"] or {}).status
    end
end
local summary="oldRules="..saved.containers[first.containerId].rulesSignature
    .." activeRules="..saved.learning.rulesSignature.." refreshedStatus="..refreshed.forecasts["24_72h"].status
    .." otherSavedStatus="..tostring(old and old.status).." otherPublicStatus="..tostring(publicStatus)
assert(old and old.status=="unknown" and old.historicalStatus=="estimated" and old.applicability=="historical")
assert(old.inactiveReason=="rules_generation_changed",tostring(old.inactiveReason))
assert(old.baselineId==saved.containers[first.containerId].baseline.id)
assert(publicStatus~="estimated","a direct rules-generation change must withdraw public forecasts from the incompatible generation\n"..summary)
for _,mode in ipairs({{}, {learning=false}, {inference=false}}) do
    mode.contamination,mode.reminders="balanced",true
    local direct=Memory.new(nil,mode)
    local oldRules={signature="old-direct-rules",properties={intervalHours={value=12,source="verified_session_property",verified=true}},
        schedule={verified=true,family="periodic",timeBasis="game_hours",phaseHours=0}}
    local nextRules={signature="new-direct-rules",properties={intervalHours={value=24,source="verified_session_property",verified=true}},
        schedule={verified=true,family="periodic",timeBasis="game_hours",phaseHours=0}}
    nativeSelectFixture(0)
    local firstDirect=accept(direct,observed(1,true),oldRules)
    direct:annotate(firstDirect.containerId,{reminderGameHours=3})
    nativeSelectFixture(1)
    accept(direct,observed(2,true),nextRules)
    direct=Memory.new(assert(Json.decode(Json.encode(direct:serialize()))))
    for _,record in ipairs(direct:records()) do
        if record.id=="memory:"..firstDirect.containerId then
            assert(record.properties.ruleStatus.firstPossibleGameHours==nil)
            assert(record.properties.ruleStatus.reason=="incompatible_scope_or_rules")
        end
    end
    assert(direct:serialize().containers[firstDirect.containerId].ruleStatus.firstPossibleGameHours==12)
    local due=direct:dueReminders({gameHours=3},2)
    assert(#due.notifications==1 and due.notifications[1].dueGameHours==3)
end
bridge:shutdown()
return "PASS "..summary.."; incompatible direct windows stay historical and cannot postpone reminders with learning enabled or disabled"
