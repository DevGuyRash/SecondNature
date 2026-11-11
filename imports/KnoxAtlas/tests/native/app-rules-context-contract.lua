local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local App = require "KnoxAtlas/App"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Json = require "KnoxAtlas/Json"
local Storage = require "KnoxAtlas/Storage"
local Fixture = dofile(root .. "/tests/support/learning_fixture.lua")
local passed, failed = 0, 0

local function equal(actual, expected, reason)
    assert(actual == expected, (reason or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function test(name, run)
    local ok, failure = pcall(run)
    if ok then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(failure)) end
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end

local function historicalForecast(memory, state, id, bucket)
    local reference=assert(state.containers[id].forecasts[bucket],"the actual saved reference remains present")
    local stored=assert(state.learning.forecasts[reference.id],"the saved reference joins the sole forecast store")
    for _,record in ipairs(memory:records()) do
        if record.kind=="memory_container" and record.properties.memoryId==id then
            local forecast=assert(record.properties.forecasts[bucket],"the actual public history remains present")
            assert(stored.id==reference.id and forecast.id==reference.id and forecast.baselineId==reference.baselineId,
                "the public history resolves the saved reference ID and baseline")
            assert(forecast.historicalStatus==stored.public.status,"the historical status resolves the original stored payload")
            return forecast
        end
    end
    error("the public Memory records must contain the observed container")
end

local function point(x, y)
    return {x=x, y=y or 0, z=0, mapId="fixture-map"}
end

local function entity(id, name, x, evidence)
    return {id=id, kind=x and "place" or "item", name=name, properties={category="fixture"},
        claims={{id=id .. ":claim", sourceId="local_game", lineageId="fixture-native-data", evidence=evidence or "definition",
            applicability="matched", certainty=x and "static_location" or "definition_only", point=x and point(x) or nil}}}
end

local function defaultRecords()
    return {entity("place:depot", "Depot", 20, "placement"), entity("place:clinic", "Clinic", 80, "placement"),
        entity("item:Tool.Tool", "Tool definition", nil, "definition")}
end

local function completedJob(key, result, delay)
    local cancelled, remaining = false, delay or 0
    return {key=key, priority=5, signature=key,
        cancel=function() cancelled=true end,
        step=function()
            if cancelled then return {done=true, error="cancelled"} end
            if remaining > 0 then remaining=remaining-1; return {done=false, progress=0} end
            return {done=true, result=copy(result), progress=1}
        end}
end

local function fixtureIO()
    local fixture = {files={}}
    fixture.api = {
        read=function(path)
            if fixture.files[path] == nil then return nil, "not_found" end
            return fixture.files[path]
        end,
        write=function(path, text)
            assert(type(text) == "string", "storage boundary accepts text only")
            fixture.files[path]=text
            return true
        end,
        remove=function(path) fixture.files[path]=nil; return true end
    }
    return fixture
end

local function bridgeFixture(records, profile)
    local bridge = {mods={}, build="fixture-build", mapRevision=0, sessionMs=0, wallMs=100000,
        gameHours=10, records=copy(records or defaultRecords()), files={}, position=point(0), requestedProfiles={},
        identity={id=profile or "fixture-profile", world="fixture-world", generation="fixture-generation", character="fixture-character",
            maps="fixture-map", mods="fixture-mods", rules="fixture-rules", identityQuality="verified"}}
    function bridge:scope(requested)
        self.requestedProfiles[#self.requestedProfiles+1]=requested or "default"
        local result=copy(self.identity)
        if requested and requested~="default" then result.id=result.id .. ":" .. requested end
        return result
    end
    function bridge:clock() return {sessionMs=self.sessionMs, wallMs=self.wallMs, gameHours=self.gameHours} end
    function bridge:wallNow() return self.wallMs end
    function bridge:advance() self.sessionMs=self.sessionMs+50; self.wallMs=self.wallMs+50 end
    function bridge:capabilities() return {registry=true, streets=true} end
    function bridge:telemetry() return {position=copy(self.position), vehicle=copy(self.vehicle), sessionMs=self.sessionMs, gameHours=self.gameHours} end
    function bridge:inventoryObservation() return {events={}} end
    function bridge:takeInspectionEvents() return {} end
    function bridge:endInspection() end
    function bridge:releaseInspectionBindings() end
    function bridge:rules() return {} end
    function bridge:isExplored() return true end
    function bridge:explorationGrid() return 1,"fixture-unit-grid" end
    function bridge:readModFile(mod, path) return self.files[mod .. "/" .. path], self.files[mod .. "/" .. path] == nil and "not_found" or nil end
    function bridge:catalogJob()
        return completedJob("local-catalog", {sourceId="local_game", signature="native-" .. self.mapRevision,
            manifest={providerId="local_game", lineageId="fixture-native-data", sourceClass="local", enabled=true},
            records=copy(self.records), relations={}, coverage={state="fixture"}}, self.catalogDelay)
    end
    function bridge:mapJob()
        local road={id="road:main", name="Fixture road", sourceId="local_streets", mapSignature="fixture-map", width=10,
            points={point(0),point(100)}}
        return completedJob("local-roads", {roads={road}, roadsById={[road.id]=road},
            spatial={cellSize=100,cells={}}, coverage={state="fixture_street_geometry"}})
    end
    function bridge:shutdown() end
    return bridge
end

local function store(ioFixture, identity)
    local result, failure=Storage.new(ioFixture.api, identity)
    assert(result, tostring(failure))
    return result
end

local function settle(app)
    local started=app:view().clock.sessionMs
    for _=1,10000 do
        app:tick()
        local view=app:view()
        if view.clock.sessionMs>=started+200 and #view.diagnostics.jobs.queued == 0 then return view end
    end
    error("application did not settle within the fixture work limit")
end


local currentRules={signature="old-rule-generation",inspectionPolicy="ordinary_gameplay",
    properties={intervalHours={value=12,source="verified_session_property",verified=true}},
    schedule={verified=true,family="periodic",timeBasis="game_hours",phaseHours=0}}
local bridge=bridgeFixture({})
bridge.identity.rules=currentRules.signature
function bridge:rules() return copy(currentRules) end
local ioFixture=fixtureIO()
local app=App.new(bridge,store(ioFixture,bridge:scope()),{global={
    ["respawn.contamination"]="balanced",["memory.dwellSeconds"]=0,["memory.reminders"]=true}})
settle(app)
local sampleBridge
local sampleRawMs=0
if nativeContainer then
    local Bridge=require "KnoxAtlas/Bridge"
    local Continuity=require "KnoxAtlas/ContainerContinuity"
    getTimestampMs=function() return sampleRawMs end
    getGameTime=function() return {getWorldAgeHours=function() return sampleBridge and sampleBridge.gameHours or 0 end} end
    isGamePaused=function() return false end
    sampleBridge=Bridge.new(0)
    sampleBridge.sessionId="app-native-session"
    sampleBridge.scopeId=app.scope.id
    sampleBridge.mapSignature=app.scope.maps
    sampleBridge.containerContinuity=Continuity.new(sampleBridge.sessionId)
    getPlayerLoot=function() return {isCollapsed=false,inventoryPane={inventory=nativeContainer,isVisible=function() return true end,isReallyVisible=function() return true end},isVisible=function() return true end,isReallyVisible=function() return true end} end
    nativeClearItems();nativeAddItem("Base.Hammer")
end
local function observed(hours,nails)
    if sampleBridge then
        if nails>0 then nativeAddItem("Base.Nails") end
        sampleBridge.gameHours,sampleBridge.sessionMs=hours,hours*3600000
        sampleRawMs=sampleBridge.sessionMs
        sampleBridge:endInspection("test_revisit")
        local request=sampleBridge:inspectionSelectionAttempt(nativeContainer,"mouse")
        sampleBridge:inspectionSelectionResult(request,nativeContainer,true,"mouse")
        local observation=sampleBridge:inventoryObservation({["memory.dwellSeconds"]=0,["memory.settleMs"]=0})
        app:observeInspection(observation.events)
        return assert(observation.derivedSettledSample)
    end
    return Fixture.fullSample({visible=true,scopeId=app.scope.id,identityQuality="verified",origin="natural",containerKind="fixture",
        containerClass="crate",buildingId="B",ownStorage=false,gameHours=hours,sessionMs=hours*3600000,
        sessionId="app-native-session",inspectionId="visit-"..hours,sync="verified",runtimeMode="singleplayer",
        settled=true,pendingTransfers=0,countsComplete=true,counts={["Base.Hammer"]=1,["Base.Nails"]=nails>0 and nails or nil},
        countSemantics="direct_item_entries",countSource="native_direct_entries",contamination={},
        locator={x=100,y=200,z=0,mapId=app.scope.maps,objectIndex=0,containerIndex=0,objectType="crate",
            sprite="crate",continuitySession="app-native-session",replacementToken="app-native-epoch"}})
end
for visit=0,5 do
    local value=observed(1+visit*24,visit)
    if not sampleBridge then Fixture.reserve(app,value,currentRules) end
    app:observe(value)
end
app:publish()
local id=app.memory:serialize().order[1]
local function estimates(records)
    local count=0
    for _,record in ipairs(records) do
        for _,forecast in pairs(record.properties.forecasts or {}) do
            if forecast.status=="estimated" then count=count+1 end
        end
    end
    return count
end
assert(estimates(app.memory:records())>0,"training must establish the forecast before testing invalidation")
app.memory:annotate(id,{reminderGameHours=123,note="Keep my private reminder"})
local oldSaved=app.memory:serialize()
local oldWindow=oldSaved.containers[id].ruleStatus.firstPossibleGameHours
bridge.gameHours=123
currentRules={signature="new-rule-generation",inspectionPolicy="ordinary_gameplay"}
if sampleBridge then getPlayerLoot=function() return nil end end
for _=1,60 do app:tick() end
assert(app.scope.rules==currentRules.signature,"App must have detected the changed rules during this check")
local live=app.memory:serialize()
local public=estimates(app.memory:records())
local visible=estimates(app:view().memory.records)
local due=app.memory:dueReminders({gameHours=123,scopeId=app.scope.id},2048)
local delivered=#due.notifications+#(app.reminders or {})
local summary="appRules="..app.scope.rules.." memoryRules="..tostring(live.rulesSignature)
    .." publicEstimated="..public.." viewEstimated="..visible.." oldRuleWindow="..tostring(oldWindow)
    .." manualReminderDue=123 delivered="..delivered
print(summary)
if sampleBridge then sampleBridge:shutdown() end
app:shutdown()
assert(public==0 and visible==0 and delivered==1,"App's confirmed rules transition must withdraw incompatible current estimates without another inspection\n"..summary)
local storage=store(ioFixture,bridge:scope())
local job=storage:saveJob("memory",{schema=2,kind="knoxatlas_memory",state=oldSaved})
local complete
for _=1,10000 do
    local result=job.step(128)
    if result.done then assert(not result.error,result.error); complete=true; break end
end
assert(complete,"saved old rules memory must reach ordinary storage")
bridge.identity.rules=currentRules.signature
local restored=App.new(bridge,storage,{global={
    ["respawn.contamination"]="balanced",["memory.dwellSeconds"]=0,["memory.reminders"]=true}})
assert(restored.scope.rules==currentRules.signature,"startup scope already contains the current rules")
assert(estimates(restored.memory:records())==0,"startup retires saved old forecasts before another inventory inspection")
assert(estimates(restored:view().memory.records)==0,"the first public App view cannot expose incompatible saved forecasts")
local historical=historicalForecast(restored.memory,restored.memory:serialize(),id,"24_72h")
assert(historical.historicalStatus=="estimated" and historical.applicability=="historical")
assert(restored.memory:serialize().containers[id].note=="Keep my private reminder")
settle(restored)
assert(#(restored.reminders or {})==1,"startup on current rules delivers the saved manual reminder")
restored:flush()
settle(restored)
local saved=assert(storage:load("memory")).state
assert(saved.rulesSignature==currentRules.signature,"the standalone transition persists without a private observation")
local savedHistorical=historicalForecast(restored.memory,saved,id,"24_72h")
assert(savedHistorical.historicalStatus=="estimated","bounded maintenance preserves inactive prediction history")
local revision=restored.memory:serialize().revision
for _=1,60 do restored:tick() end
assert(restored.memory:serialize().revision==revision,"repeated unchanged rules cannot mutate memory or train outcomes")
restored:shutdown()
return "PASS "..summary.."; startup with an already-current App scope retires and persists saved old Memory rules"
