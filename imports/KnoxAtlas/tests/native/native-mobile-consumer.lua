local print=nativeRecord
local Bridge=require "KnoxAtlas/Bridge"
local Memory=require "KnoxAtlas/Memory"
local Json=require "KnoxAtlas/Json"
local bridge=Bridge.new(0)
bridge.mapSignature="native-mobile-map"
bridge.scopeId="native-mobile-world"
bridge.gameHours=1
local loot={isCollapsed=false,inventoryPane={isVisible=function() return true end,isReallyVisible=function() return true end},isVisible=function(self) return self.visible~=false end,isReallyVisible=function(self) return self.visible~=false end}
local previousLoot=getPlayerLoot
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
local memory=Memory.new(nil,{includeCorpses=true,includeBags=true,contamination="balanced"})
local rules=bridge:rules()
Events.OnObjectAboutToBeRemoved.Add(function(object) bridge:containerLocationChanged(object,"observed_object_removal") end)
Events.OnObjectAdded.Add(function(object) bridge:containerLocationChanged(object,"observed_object_addition") end)
Events.LoadGridsquare.Add(function(square) bridge:containerLocationChanged(square,"loaded_tile_continuity_changed") end)
local cases={
    {kind="vehicle",container=nativeVehicleContainer,parent=nativeVehicle},
    {kind="corpse",container=nativeCorpseContainer,parent=nativeCorpse},
    {kind="bag",container=nativeBagContainer,parent=nativeWorldBag},
    {kind="fixture",container=nativeFixtureContainer,parent=nativeFixture},
}
for _,case in ipairs(cases) do
    local parent=case.parent
    print("NATIVE "..case.kind.." fixture="..tostring(parent:getObjectIndex()).." moving="..tostring(parent:getMovingObjectIndex())
        .." staticMoving="..tostring(parent:getStaticMovingObjectIndex()).." world="..tostring(parent:getWorldObjectIndex())
        .." parentMissing="..tostring(case.container:getParent()==nil).." sourceMissing="..tostring(case.container:getSourceGrid()==nil))
end
local function cleared(reason)
    assert(bridge.mobileInspection==nil and bridge.inspectionIntent==nil and bridge.inspection==nil,reason.." releases the active inspection")
end
local function observe(case)
    loot.inventoryPane.inventory=case.container
    bridge.sessionMs=bridge.sessionMs+1000
    bridge.gameHours=bridge.gameHours+1
    selectInspection(case.container)
    local sample=assert(sampleObservation(settings),"live native "..case.kind.." has a visible sample")
    assert(sample.containerKind==case.kind and sample.identityQuality=="composed")
    assert(sample.origin==(case.kind=="fixture" and "unknown" or "mobile"),"the adapter does not promote mobile origin")
    assert(sample.locator.generation==nil and sample.countsComplete and sample.countSource=="native_direct_entries")
    return sample
end
for _,case in ipairs(cases) do
    local first=observe(case)
    assert(first.counts["Base.Hammer"]==1 and first.counts["Base.NestedBag"]==1 and first.counts["Base.Secret"]==nil,
        "only directly visible native entries are remembered")
    local accepted=accept(memory,first,rules)
    assert(accepted.changed and accepted.containerId and not accepted.interval,"a native visible container establishes its own baseline")
    assert(memory:serialize().containers[accepted.containerId].baseline.counts["Base.Hammer"]==1)
    if case.kind~="fixture" then
        assert(bridge.mobileInspection.container==case.container,"only the current mobile container has an active native reference")
        assert(memory:setManual(accepted.containerId,true))
        assert(bridge:containerLocator(nativeUnrelatedMobileContainer)==nil,"an unrelated mobile query cannot acquire visible identity")
        local afterUnrelated=assert(sampleObservation(settings),"an unrelated query preserves the current visible inspection")
        assert(afterUnrelated.visitId==first.visitId and afterUnrelated.locator.replacementToken==first.locator.replacementToken)
        for repeatIndex=1,5 do
            bridge:beginInspection(case.container)
            local duplicate=assert(sampleObservation(settings))
            assert(duplicate.visitId==first.visitId and duplicate.locator.replacementToken==first.locator.replacementToken,
                "repeated callbacks preserve one active deliberate inspection")
            assert(accept(memory,duplicate,rules).inspection=="coalesced","repeated visible callbacks do not train")
        end
        loot.isCollapsed=true
        assert(sampleObservation(settings)==nil)
        cleared("collapse")
        loot.isCollapsed=false
        assert(sampleObservation(settings)==nil,"reopening requires a new deliberate inspection")
        local reopened=observe(case)
        local nextRecord=accept(memory,reopened,rules)
        assert(reopened.locator.replacementToken~=first.locator.replacementToken and nextRecord.containerId~=accepted.containerId
            and nextRecord.interval==nil,"unverified mobile continuity cannot merge history across reopening")
        local old=memory:serialize().containers[accepted.containerId]
        assert(old.quarantined and old.manualComplete and old.baseline.counts["Base.Hammer"]==1,"the former qualified history and authored completion remain retained")
        for _,forecast in pairs(nextRecord.forecasts or {}) do
            assert(forecast.status~="estimated","mobile observations cannot train fixture revisit estimates")
        end
        loot.visible=false
        assert(sampleObservation(settings)==nil)
        cleared("hide")
        loot.visible=true
        observe(case)
        loot.inventoryPane.inventory=nativeFixtureContainer
        assert(sampleObservation(settings)==nil)
        cleared("container change")
        observe(case)
        nativeMobileMembership(false)
        assert(bridge:containerLocator(case.container)==nil,"a stale parent square does not prove live membership")
        cleared("membership removal")
        nativeMobileMembership(true)
        observe(case)
        nativeReloadMobileSquare()
        cleared("tile reload event")
    end
    print("PASS native "..case.kind.." deliberate visibility, direct counts and qualified history")
end
local corpseCase={kind="corpse",container=nativeCorpseContainer,parent=nativeCorpse}
local before=observe(corpseCase)
local remembered=accept(memory,before,rules)
assert(memory:setManual(remembered.containerId,true))
local oldCorpse=nativeCorpse
nativeReplaceCorpse()
cleared("native corpse replacement event")
assert(bridge:containerLocator(oldCorpse:getContainer())==nil,"a removed corpse cannot remain inspectable through its old source square")
corpseCase.container,corpseCase.parent=nativeCorpseContainer,nativeCorpse
local replacement=observe(corpseCase)
local fresh=accept(memory,replacement,rules)
assert(replacement.locator.id==before.locator.id and replacement.locator.replacementToken~=before.locator.replacementToken)
assert(fresh.containerId~=remembered.containerId and fresh.interval==nil,"a same-slot native corpse starts separate remembered history")
assert(memory:serialize().containers[remembered.containerId].quarantined and memory:serialize().containers[remembered.containerId].manualComplete)
assert(memory:serialize().containers[fresh.containerId].baseline.counts["Base.Nails"]==1)
assert(not memory:serialize().containers[fresh.containerId].manualComplete)
nativeMobileMembership(false)
assert(bridge:containerLocator(nativeFixtureContainer)==nil,"removed static fixtures remain rejected")
nativeMobileMembership(true)
observe(corpseCase)
getPlayerLoot=function() return nil end
assert(sampleObservation(settings)==nil)
cleared("loot pane loss")
getPlayerLoot=function() return loot end
observe(corpseCase)
local nativeActor=bridge:player()
assert(nativeActor,"the native actor exists before temporary loss")
nativePlayerAvailable(false)
assert(bridge:player()==nil,"the native fixture run has no gameplay player")
bridge:advance()
cleared("player loss")
nativePlayerAvailable(true)
assert(bridge:player()==nativeActor,"player restoration reuses the existing native actor")
observe(corpseCase)
bridge:shutdown()
cleared("shutdown")
assert(bridge.containerContinuity.count==0)
assert(Json.encode(memory:serialize()),"remembered observations contain no native references")
getPlayerLoot=previousLoot
print("PASS native same-slot replacement, removed static rejection, player loss, shutdown and serializable mobile memory")
