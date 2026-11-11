local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Memory=require "KnoxAtlas/Memory"
local Fixture=dofile(root.."/tests/support/remaining_fixture.lua")
local Json=require "KnoxAtlas/Json"
local rules={signature="rules-before",inspectionPolicy="ordinary_gameplay",
    properties={intervalHours={value=12,source="verified_session_property",verified=true}},
    schedule={verified=true,family="periodic",timeBasis="game_hours",phaseHours=0}}
local nextRules={signature="rules-after",inspectionPolicy="ordinary_gameplay"}
local context={scopeId="rules-world",gameHours=123}

local function encode(value)
    if value==nil then return "nil" end
    return assert(Json.encode(value))
end
local function restored(memory) return Memory.new(assert(Json.decode(encode(memory:serialize())))) end
local function observed(hours,visit,nails,fixture)
    fixture=fixture or 0
    return Fixture.fullSample({visible=true,nativeIdentityToken="synthetic-rules-binding-"..fixture,scopeId="rules-world",identityQuality="verified",origin="natural",containerKind="fixture",
        containerClass="crate",buildingId=fixture==0 and "B" or "C",ownStorage=false,
        gameHours=hours,sessionMs=hours*3600000,sessionId="rules-session",inspectionId=visit,
        sync="verified",worldClockGeneration=1,runtimeMode="singleplayer",settled=true,pendingTransfers=0,countsComplete=true,
        counts={["Base.Hammer"]=1,["Base.Nails"]=nails>0 and nails or nil},
        countSemantics="direct_item_entries",countSemanticsVerified=true,countSource="native_direct_entries",contamination={},
        locator={id="crate-"..fixture,x=100+fixture*10,y=200,z=0,mapId="rules-map",objectIndex=0,containerIndex=0,
            objectType="crate",sprite="crate-sprite",continuitySession="rules-session",replacementToken="rules-epoch"}})
end
local function properties(memory,id)
    for _,record in ipairs(memory:records()) do if record.id=="memory:"..id then return record.properties end end
    error("missing public memory record")
end
local function resolvedForecast(memory, state, id, bucket)
    local reference=assert(state.containers[id].forecasts[bucket],"the actual saved reference remains present")
    local stored=assert(state.learning.forecasts[reference.id],"the saved reference joins the sole forecast store")
    for _,record in ipairs(memory:records()) do
        if record.kind=="memory_container" and record.properties.memoryId==id then
            local forecast=assert(record.properties.forecasts[bucket],"the actual public forecast remains present")
            assert(stored.id==reference.id and forecast.id==reference.id and forecast.baselineId==reference.baselineId,
                "the public forecast resolves the saved reference ID and baseline")
            assert(type(forecast.status)=="string","a public status assertion cannot pass on a missing reference field")
            return forecast,stored,reference
        end
    end
    error("the public Memory records must contain the observed container")
end

local function noCurrentEstimate(memory)
    for _,record in ipairs(memory:records()) do
        for _,forecast in pairs(record.properties.forecasts or {}) do
            assert(forecast.status~="estimated" and forecast.probability==nil,"incompatible forecasts must be inactive in every public record")
        end
    end
end
local function trained(options)
    options=options or {}
    options.contamination,options.reminders="balanced",true
    local memory=Memory.new(nil,options)
    local first=Fixture.accept(memory,observed(1,"first",0),rules)
    for visit=1,5 do
        local result=Fixture.accept(memory,observed(1+24*visit,"visit-"..visit,visit),rules)
        if options.inference~=false and options.learning~=false then assert(result.interval.learning.accepted) end
    end
    memory:annotate(first.containerId,{note="Keep remembered contents",bookmark=true,reminderGameHours=123})
    return memory,first.containerId
end

local memory,id=trained()
assert(properties(memory,id).forecasts["24_72h"].status=="estimated","the fixture must establish a real estimate")
local second=Fixture.accept(memory,observed(122,"second",0,1),rules).containerId
assert(properties(memory,second).forecasts["24_72h"].status=="estimated")
memory:exclude(second,true)
Fixture.accept(memory,observed(122.2,"third",0,2),rules)
local pending=observed(122.5,"pending",0,2)
pending.sync="incomplete"
assert(Fixture.accept(memory,pending,rules).inspection=="incomplete")
local before=memory:serialize()
local update=memory:updateRules(context,nextRules)
assert(update.changed and update.recordsChanged and #update.diagnostics==0)
noCurrentEstimate(memory)
local saved=memory:serialize()
for _,key in ipairs(before.order) do
    local old,current=before.containers[key],saved.containers[key]
    for _,field in ipairs({"baseline","pre","pending","journal","changes","note","bookmark","reminderGameHours","excluded"}) do
        assert(encode(current[field])==encode(old[field]),"a rules-only transition preserves "..field)
    end
end
assert(saved.learning.rulesSignature==nextRules.signature and saved.learning.revision==0)
assert(saved.learning.calibration.count==0 and #saved.learning.groupOrder==0 and #saved.learning.seenOrder==0,
    "notification of rules is not an observed mechanics update or a prospective outcome")
local history=resolvedForecast(memory,saved,id,"24_72h")
assert(history.historicalStatus=="estimated" and history.status=="unknown" and history.applicability=="historical")
assert(history.baselineId==before.containers[id].baseline.id)
assert(history.inactiveReason=="rules_generation_changed")
assert(properties(memory,id).ruleStatus.firstPossibleGameHours==nil,"an old direct schedule is no longer applicable")
local after=encode(memory:serialize())
assert(not memory:updateRules(context,nextRules).changed)
assert(encode(memory:serialize())==after,"the same effective rules context is a no-op")
local due=memory:dueReminders(context,8)
assert(#due.notifications==1 and due.notifications[1].dueGameHours==123,
    "the user's hour-123 reminder cannot inherit the retired hour-132 direct schedule")
assert(#memory:dueReminders(context,8).notifications==0,"the same due reminder is delivered only once")
for _=1,3 do memory:maintain(context,1) end
memory=restored(memory)
noCurrentEstimate(memory)
assert(resolvedForecast(memory,memory:serialize(),id,"24_72h").historicalStatus=="estimated")
assert(encode(memory:serialize().containers[id].baseline)==encode(before.containers[id].baseline))
for generation=1,20 do
    local current=generation%2==0 and nextRules or rules
    assert(memory:updateRules({scopeId=context.scopeId,gameHours=123+generation},current).changed)
    memory=restored(memory)
    noCurrentEstimate(memory)
    local state=memory:serialize()
    assert(state.learning.previousGeneration.previousGeneration==nil,"rules transitions do not archive recursive models")
    assert(state.learning.revision==0 and state.learning.calibration.count==0)
    for _,record in pairs(state.containers) do
        local count=0
        for _ in pairs(record.forecasts or {}) do count=count+1 end
        assert(count<=5,"inactive forecasts stay in their original bounded slots")
    end
end
local unchanged=encode(memory:serialize())
local rejected=memory:updateRules({scopeId="foreign-world",gameHours=999},rules)
assert(not rejected.changed and rejected.diagnostics[1]=="memory_scope_mismatch_use_separate_profile")
assert(encode(memory:serialize())==unchanged,"a foreign context cannot change scope, forecasts, or learning")
assert(not memory:updateRules({scopeId=context.scopeId},rules).changed)
assert(encode(memory:serialize())==unchanged,"a missing clock cannot change memory")

for _,mode in ipairs({{}, {inference=false}, {learning=false}, {directProperties=false}}) do
    local value,key=trained(mode)
    local expectedSignature=mode.directProperties==false and rules.signature.."|direct-properties-disabled" or rules.signature
    assert(value:serialize().rulesSignature==expectedSignature,"accept normalizes the direct-property policy once")
    assert(not value:updateRules(context,rules).changed)
    assert(value:serialize().rulesSignature==expectedSignature,"a notification cannot append another policy suffix")
    assert(value:updateRules(context,nextRules).changed)
    noCurrentEstimate(value)
    value=restored(value)
    noCurrentEstimate(value)
    assert(not value:updateRules(context,nextRules).changed,"a persisted context remains idempotent with disabled controls")
    local reminders=value:dueReminders(context,8)
    assert(#reminders.notifications==1 and reminders.notifications[1].dueGameHours==123)
    local state=value:serialize()
    assert(state.containers[key].baseline.counts["Base.Hammer"]==1)
    assert(state.containers[key].note=="Keep remembered contents")
    assert(not state.learning or state.learning.revision==0 and state.learning.calibration.count==0)
    local fresh=Fixture.accept(value,observed(145,"fresh-current-generation",6),nextRules)
    assert(#fresh.diagnostics==0,"the notification API and accept share the same effective rule generation")
    assert(value:serialize().rulesSignature==state.rulesSignature)
end

print("PASS rules-context transitions without observations across multiple containers, pending and excluded state, reminders, persistence, scope rejection, repeated generations, and disabled direct properties, inference, or learning")
return "PASS public Memory rules context"
