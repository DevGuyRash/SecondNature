local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Learning=require "KnoxAtlas/Learning"
local Memory=require "KnoxAtlas/Memory"
local Json=require "KnoxAtlas/Json"
local Fixture=dofile(root.."/tests/support/learning_fixture.lua")

local orphan=Memory.new():serialize()
orphan.revisitLineages.aliases.old="orphan-cluster"
orphan.revisitLineages.aliasCount=1
local originalOrphan=Json.encode(orphan)
local refused,orphanReason=Memory.new(orphan)
assert(not refused and orphanReason=="invalid_physical_alias",
    "an unmarked alias cannot bind a cluster absent from the retained physical owner")
assert(Json.encode(orphan)==originalOrphan,"restore rejection preserves the original malformed input")
orphan.revisitLineages.suspended=true
local suspended=assert(Memory.new(orphan))
assert(suspended:serialize().revisitLineages.suspended,
    "a fixed capacity suspension remains restorable with its orphan alias")

local function context(id,lineage,cluster,hours)
    return Fixture.fullContext({id=id,scopeId="lineage-world",rulesSignature="rules",containerClass="crate",
        lineageId=lineage,dependenceClusterId=cluster,buildingId=cluster,elapsedHours=24,
        gameHours=hours or 0,baselineId=id.."-baseline"})
end
local function outcome(id,lineage,cluster,window,forecast,hours)
    local value=context(id,lineage,cluster)
    value.windowId,value.lowerHours,value.upperHours=window,hours or 0,(hours or 0)+24
    value.outcome,value.sync,value.identityQuality,value.origin=true,"verified","verified","natural"
    value.contamination={}
    if forecast then value.forecastId,value.baselineId=forecast.id,forecast.baselineId end
    return value
end
local model,ledger,receipt
for index=1,5 do
    model,receipt,ledger=Fixture.updateRevisit(model,outcome("train-"..index,"fixture-one","B","window-"..index,nil,(index-1)*24),ledger)
    assert(receipt.accepted)
end
local before=Json.encode(model.groups)
local forecast
forecast,model,ledger=Learning.forecast(model,context("changed-label","fixture-one","A",120),ledger)
assert(not forecast.buildingHoldout,"a physical fixture retains its training fold when its reported label changes")
local scored
model,scored,ledger=Fixture.updateRevisit(model,outcome("reclassified","fixture-one","A","shared-window",forecast,120),ledger)
assert(scored.accepted and not scored.heldOut and not scored.forecastScored)
local revision=model.revision
local aliasCalibration
for index=1,20 do
    local alias="alias-"..index
    local current
    current,model,ledger=Learning.forecast(model,context("alias-forecast-"..index,"fixture-one",alias,120),ledger)
    assert(not current.buildingHoldout)
    aliasCalibration=current.calibration
    local duplicate
    model,duplicate,ledger=Fixture.updateRevisit(model,outcome("alias-outcome-"..index,"other-fixture-"..index,alias,"shared-window",nil,120),ledger)
    assert(not duplicate.accepted and duplicate.reason=="opportunity_already_consumed",
        "new fixtures using a known alias cannot multiply one building opportunity")
end
assert(model.revision==revision and aliasCalibration.buildings==0)
local saved=assert(Json.decode(Json.encode({model=model,ledger=ledger})))
model,ledger=saved.model,saved.ledger
local restored
restored,model,ledger=Learning.forecast(model,context("restored","other-fixture-1","alias-1",144),ledger)
assert(not restored.buildingHoldout,"serialized aliases preserve the same building fold")

local independent
local independentContext=context("independent-forecast","heldout-fixture","F",168)
independent,model,ledger=Learning.forecast(model,independentContext,ledger)
assert(independent.buildingHoldout)
model,scored,ledger=Fixture.updateRevisit(model,outcome("independent-outcome","heldout-fixture","F","heldout-window",independent,168),ledger)
assert(scored.forecastScored and Learning.revisitSummary(model,independentContext,ledger).calibration.prospectiveOutcomes==1)
local retainedGroups=Json.encode(model.groups)
local retainedCalibration=Json.encode(model.calibration)
local conflicted
model,conflicted,ledger=Fixture.updateRevisit(model,outcome("merge-conflict","fixture-one","F","merge-window",nil,216),ledger)
assert(not conflicted.accepted and conflicted.reason=="dependence_lineage_merge_requires_model_retirement")
assert(Json.encode(model.groups)==retainedGroups and Json.encode(model.calibration)==retainedCalibration,
    "a newly discovered dependence preserves the forecasts and bad outcomes already recorded")
local summary=Learning.revisitSummary(model,independentContext,ledger)
assert(summary.calibration.prospectiveOutcomes==1 and not summary.calibration.percentageEnabled
    and summary.calibration.suspendedBy=="dependence_lineage_merge_requires_model_retirement")
local suspended
suspended,model,ledger=Learning.forecast(model,context("suspended","fixture-one","B",240),ledger)
assert(suspended.status=="unknown" and suspended.probability==nil)
local cached
cached,model,ledger=Learning.forecast(model,independentContext,ledger)
assert(cached.status=="unknown" and cached.probability==nil,
    "requesting a retained forecast cannot recover its old confidence after a lineage conflict")
local legacyOk,legacyError=pcall(function()
    local legacy=assert(Json.decode(Json.encode(model)))
    legacy.lineages=nil
    local legacyForecast,legacyModel,legacyLedger=Learning.forecast(legacy,context("legacy-forecast","heldout-fixture","F",264))
    assert(legacyForecast.calibration.suspendedBy=="legacy_training_lineage_unverified")
    legacyModel,scored,legacyLedger=Learning.updateRevisit(legacyModel,outcome("legacy-outcome","heldout-fixture","F","legacy-window",
        {id=legacyForecast.id,baselineId=legacyForecast.baselineId},264),legacyLedger)
    assert(not scored.accepted and not scored.forecastScored and scored.reason=="legacy_training_lineage_unverified",
        "missing physical ownership refuses scoring before a calibration receipt can be created")
    local calibration=Learning.revisitSummary(legacyModel,independentContext,legacyLedger).calibration
    assert(calibration.suspendedBy=="legacy_training_lineage_unverified" and not calibration.percentageEnabled
        and calibration.prospectiveOutcomes==1)
    assert(Json.encode(legacyModel.groups)==retainedGroups)
    assert(Json.encode(legacyModel.calibration)==retainedCalibration)
end)
if not legacyOk then io.stderr:write("FAIL preserved missing-ledger safety case: "..tostring(legacyError).."\n") end

local bounded,boundedLedger
for index=1,2048 do
    local ignored
    ignored,bounded,boundedLedger=Learning.forecast(bounded,context("capacity-"..index,"capacity-fixture-"..index,"B"),boundedLedger)
    if index==1 then
        local bound,reason
        boundedLedger,bound,reason=Learning.reserveOpportunity(boundedLedger,context("capacity-reservation","capacity-fixture-1","B"))
        assert(bound and not reason and bound.windowId=="game-window-0-24")
    end
end
local rejected
bounded,rejected,boundedLedger=Fixture.updateRevisit(bounded,outcome("overflow","overflow-fixture","B","overflow-window"),boundedLedger)
assert(not rejected.accepted and rejected.reason=="revisit_lineage_capacity_reached")
assert(Learning.revisitSummary(bounded,context("capacity-summary","capacity-fixture-1","B"),boundedLedger).lineage.retained==2048)
local earlier,afterEarlier
local afterEarlierLedger
earlier,afterEarlier,afterEarlierLedger=Learning.forecast(bounded,context("retained-first","capacity-fixture-1","B"),boundedLedger)
assert(not earlier.buildingHoldout and Learning.revisitSummary(afterEarlier,context("capacity-summary","capacity-fixture-1","B"),afterEarlierLedger).lineage.retained==2048,
    "capacity cannot evict the first physical identity to admit a new one")
local nextRules=context("new-generation","new-fixture","A",24)
nextRules.rulesSignature,nextRules.rulesGeneration="new-rules","new-rules"
local retainedLedger=Json.encode(boundedLedger)
local fresh,newGeneration,newLedger=Learning.forecast(bounded,nextRules,boundedLedger)
assert(fresh.observations==0 and fresh.probability==nil and not fresh.calibration.percentageEnabled
    and Json.encode(newLedger)==retainedLedger and newLedger.count==2048 and newLedger.suspended
    and newLedger.opportunities.B.full_count_net_change_v1==24
    and Learning.revisitSummary(bounded,nextRules,boundedLedger).lineage.retained==2048,
    "rules generation retires active evidence while preserving the physical ledger, high-water mark, and suspension")
local policyGeneration=Learning.revisitGeneration(newGeneration,nextRules.scopeId,nextRules.rulesSignature,"model_policy_changed")
local nextTarget=Fixture.fullContext(nextRules)
nextTarget.id,nextTarget.targetId,nextTarget.policyId="new-target","local_inspection_signal_v1","local_window_v1"
local policyForecast,policyModel,policyLedger=Learning.forecast(policyGeneration,nextTarget,newLedger)
assert(policyForecast.probability==nil and not policyForecast.calibration.percentageEnabled
    and Json.encode(policyLedger)==retainedLedger and policyLedger.opportunities.B.full_count_net_change_v1==24,
    "policy and target changes cannot clear a physical ledger suspension or revive numerical confidence")
assert(before~=retainedGroups,"the independent test exercised model updates before checking preservation")
assert(legacyOk,legacyError)
print("PASS retained physical and building aliases, independent holdout scoring, correlated opportunity suppression, conflict preservation, legacy abstention, bounded admission, and generation preservation")
return "PASS revisit lineage"
