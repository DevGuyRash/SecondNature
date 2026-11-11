local Memory = require "KnoxAtlas/Memory"
local Learning = require "KnoxAtlas/Learning"
local Fixture = {}
local ordinal = 0

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end

function Fixture.fullSample(value)
    local sample = copy(value)
    sample.runtimeMode, sample.runtimeLane = "singleplayer", "sp"
    sample.selectionPolicy = "ordinary_gameplay"
    sample.definitionSignature = sample.definitionSignature or "fixture-definitions-v194"
    sample.buildingClusterId = sample.buildingClusterId or "ui-building-1"
    sample.nativeIdentityToken = sample.nativeIdentityToken or "fixture-native-" .. tostring(sample.locator.id or sample.buildingId)
    sample.worldClockGeneration = 1
    ordinal = ordinal + 2
    sample.capture = {quality="raw_getTimestampMs",rawMs=sample.sessionMs+1000,gameHours=sample.gameHours,
        ordinal=ordinal,paused=false,sessionId=sample.sessionId,sessionMs=sample.sessionMs,worldClockGeneration=1}
    return sample
end

function Fixture.reserve(consumer, sample, rules)
    local capture = copy(sample.capture)
    capture.rawMs, capture.ordinal = capture.rawMs-1, capture.ordinal-1
    local selected = copy(sample)
    selected.counts = nil
    return consumer:observeInspection({{kind="SelectionAttempt",capture=capture,
        attemptId="fixture-selection-" .. capture.ordinal,identityToken=sample.nativeIdentityToken,
        selectionPolicy="ordinary_gameplay",sample=selected}}, rules)
end

function Fixture.accept(memory, sample, rules)
    Fixture.reserve(memory, sample, rules)
    return memory:accept(sample, rules)
end

function Fixture.directCapture(hours)
    ordinal = ordinal + 2
    return {quality="raw_getTimestampMs",rawMs=hours*3600000+1000,gameHours=hours,
        ordinal=hours*3600000+ordinal,paused=false,sessionId="SYNTHETIC-direct-learning-session-v238",
        sessionMs=hours*3600000,worldClockGeneration=1}
end

function Fixture.fullContext(value)
    local context = copy(value)
    local defaults = {targetId="full_count_net_change_v1",interestId="any_canonical_item_v1",policyId="full_count_v1",
        definitionSignature="SYNTHETIC-fixture-definitions-v238",runtimeMode="singleplayer",runtimeLane="sp",
        contaminationMode="strict",selectionPolicy="ordinary_gameplay",inspectionPolicy="ordinary_gameplay",
        synchronizationMethod="verified",eligibilityEvidence="unknown",contaminationContext="clean_observation",
        evidenceBasis="verified_identity",dependenceBasis="reported_building_identity"}
    for name, item in pairs(defaults) do if context[name] == nil then context[name] = item end end
    context.rulesGeneration = context.rulesGeneration or context.rulesSignature
    if context.gameHours ~= nil and context.createdCapture == nil then
        context.createdCapture = Fixture.directCapture(context.gameHours)
        context.storedCapture = copy(context.createdCapture)
        context.sessionId, context.sessionMs = context.createdCapture.sessionId, context.createdCapture.sessionMs
    end
    return context
end

function Fixture.updateRevisit(model, value, ledger)
    local interval = Fixture.fullContext(value)
    local selected = copy(interval)
    selected.gameHours = interval.upperHours
    selected.startCapture = Fixture.directCapture(selected.gameHours)
    selected.sessionId, selected.sessionMs = selected.startCapture.sessionId, selected.startCapture.sessionMs
    local bound, reason
    ledger, bound, reason = Learning.reserveOpportunity(ledger, selected)
    if reason then return model, {accepted=false,reason=reason}, ledger end
    return Learning.updateRevisit(model, bound, ledger)
end

local heldouts = {"ui-building-4","ui-building-9","ui-building-12","ui-building-17","ui-building-21",
    "ui-building-26","ui-building-30","ui-building-35","ui-building-44","ui-building-49",
    "ui-building-53","ui-building-58","ui-building-62","ui-building-67","ui-building-71",
    "ui-building-76","ui-building-80","ui-building-85","ui-building-94","ui-building-99"}

local function observed(id, visit, hours, count, geometry, x)
    return Fixture.fullSample({visible=true,scopeId="private-fixture-world",
        locator={id=id,x=x,y=200,z=0,objectIndex=1,containerIndex=0,objectType="crate",sprite="fixture-crate",generation="one"},
        identityQuality="verified",origin="natural",containerKind="fixture",containerClass="crate",buildingId="B",
        buildingClusterId=geometry,gameHours=hours,sessionMs=hours*3600000,sessionId="fixture-session",
        inspectionId=visit,sync="verified",settled=true,counts={A=count},countSemanticsVerified=true})
end

function Fixture.calibratedMemory(early, options)
    local memory = assert(Memory.new(nil, options))
    for index=1,20 do
        local id, lower = "fixture-training-" .. index, index*24+1
        Fixture.accept(memory, observed(id, "baseline", lower, 1, "ui-building-1", 1000+index))
        local result = Fixture.accept(memory, observed(id, "outcome", lower+12, index%2==0 and 2 or 1, "ui-building-1", 1000+index))
        assert(result.interval.learning.accepted and not result.interval.learning.heldOut, "A reserved training window must train")
    end
    local sparse = Fixture.accept(memory, observed("fixture-sparse", "baseline", 505, 1, heldouts[1], 2000))
    if early then early(sparse.forecasts["6_24h"]) end
    local last
    for index=1,100 do
        local window = math.floor((index-1)/20)+21
        local id, lower = "fixture-heldout-" .. index, window*24+1
        local geometry = heldouts[(index-1)%20+1]
        Fixture.accept(memory, observed(id, "baseline", lower, 1, geometry, 3000+index))
        local result = Fixture.accept(memory, observed(id, "outcome", lower+12, index%2==0 and 2 or 1, geometry, 3000+index))
        assert(result.interval.learning.accepted and result.interval.learning.heldOut, "A reserved held-out window cannot train")
        assert(result.interval.learning.forecastScored, "The forecast stored before selection must score exactly this outcome")
        last = result.interval.learning.calibration
    end
    assert(last.prospectiveOutcomes == 100 and last.buildings == 20 and last.windows == 5,
        "The synthetic arithmetic covers exactly 100 prospective outcomes, 20 buildings, and five windows")
    assert(last.brier == 0.25 and last.constantBaselineBrier == 0.25 and last.maximumReliabilityGap == 0,
        "A one-half forecast on 50 positive and 50 negative outcomes has Brier one-quarter and zero bin gap")
    return memory
end

return Fixture
