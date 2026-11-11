local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Memory=require "KnoxAtlas/Memory"
local Learning=require "KnoxAtlas/Learning"
local Json=require "KnoxAtlas/Json"
local Fixture=dofile(root.."/tests/support/learning_fixture.lua")

local rules={signature="utility-rules",inspectionPolicy="ordinary_gameplay"}
local function observed(hours,extra)
    local value={visible=true,scopeId="utility-world",identityQuality="composed",origin="unknown",containerKind="fixture",
        containerClass="crate",buildingId="B",gameHours=hours,sessionMs=hours*3600000,sessionId="session-a",
        inspectionId="visit-"..hours,sync="verified",runtimeMode="singleplayer",settled=true,pendingTransfers=0,
        counts={["Base.Hammer"]=1,["Base.Nails"]=hours>1 and 1 or nil},countSemantics="direct_item_entries",
        countsComplete=true,countSource="native_direct_entries",contamination={},locator={x=100,y=200,z=0,
            mapId="utility-map",objectIndex=0,containerIndex=0,objectType="crate",sprite="crate-sprite",
            continuitySession="session-a",replacementToken="tile-epoch-a"}}
    value=Fixture.fullSample(value)
    value.nativeIdentityToken="SYNTHETIC-exact-continuity-session-a-tile-epoch-a"
    value.continuityPolicy="42.22.2_exact_base_IsoObject_v1"
    for name,item in pairs(extra or {}) do value[name]=item end
    if value.runtimeMode=="multiplayer" then value.runtimeLane="mp"
    elseif value.runtimeMode~="singleplayer" then value.runtimeLane="unknown" end
    return value
end
local function pair(first,second,firstRules,secondRules,options)
    local memory=Memory.new(nil,options or {contamination="balanced"})
    local initial=Fixture.accept(memory,first or observed(1),firstRules or rules)
    local result=Fixture.accept(memory,second or observed(25),secondRules or firstRules or rules)
    return result,memory,initial
end
local accepted,memory,first=pair()
assert(accepted.interval.learning.accepted and not accepted.interval.learning.mechanicsUpdated)
assert(accepted.interval.outcome and accepted.interval.added==1 and accepted.interval.removed==0)
assert(accepted.interval.origin=="unknown" and accepted.interval.identityQuality=="composed")
assert(#accepted.interval.contamination==2 and accepted.interval.evidenceBasis=="loaded_fixture_empirical")
assert(accepted.interval.contaminationContext=="unknown_origin_and_interference")
local unchanged=pair(observed(1),observed(25,{counts={["Base.Hammer"]=1}}))
assert(unchanged.interval.learning.accepted and unchanged.interval.outcome==false,"an unchanged complete revisit is an observed negative outcome")
local strict=pair(nil,nil,nil,nil,{contamination="strict"})
assert(not strict.interval.learning.accepted,"strict identity remains required by default")
local exclusions={
    {name="stabilization is not verified sync",values={sync="stabilized"}},
    {name="unknown mode is not singleplayer",values={runtimeMode="unknown"}},
    {name="multiplayer uncertainty does not become verified sync",values={runtimeMode="multiplayer"}},
    {name="partial counts",values={countsComplete=false}},
    {name="derived counts",values={countSource="confirmed_own_transfer_adjustment"}},
    {name="different count semantics",values={countSemantics="recursive_contents"}},
    {name="vehicle lifecycle",values={containerKind="vehicle"}},
    {name="corpse lifecycle",values={containerKind="corpse"}},
    {name="bag lifecycle",values={containerKind="bag"}},
    {name="floor lifecycle",values={containerKind="floor"}},
    {name="known player creation",values={constructed=true}},
    {name="known protected fixture",values={claimed=true}},
    {name="own storage stays excluded when its display preference changes",values={ownStorage=true}},
    {name="known deposit",values={contamination={"known_other_player_deposit"}}},
    {name="transformation",values={transformations={"recognized_conversion"}}},
}
for _,case in ipairs(exclusions) do
    local result=pair(observed(1),observed(25,case.values),nil,nil,{contamination="balanced",excludeOwnStorage=false})
    if result.interval then assert(not result.interval.learning.accepted,case.name)
    elseif case.values.runtimeMode=="multiplayer" then
        assert(result.interval==nil,case.name)
        for _,forecast in pairs(result.forecasts or {}) do
            assert(forecast.targetId~="full_count_net_change_v1" or forecast.probability==nil,case.name)
        end
    else assert(result.diagnostics[1]=="container_type_disabled",case.name) end
    local prior,_,priorFirst=pair(observed(1,case.values),observed(25),nil,nil,{contamination="balanced",excludeOwnStorage=false})
    if prior.interval then assert(not prior.interval.learning.accepted,"baseline "..case.name) end
    if priorFirst.forecasts and priorFirst.forecasts["24_72h"] then
        assert(priorFirst.forecasts["24_72h"].evidenceBasis~="loaded_fixture_empirical","forecast baseline "..case.name)
    end
end
for _,field in ipairs({"countsComplete","countSource","runtimeMode","sessionId"}) do
    local missing=observed(25);missing[field]=nil
    local result=pair(observed(1),missing)
    assert(not result.interval.learning.accepted,"missing "..field.." cannot authorize empirical learning")
end
local changedPolicy={signature=rules.signature,inspectionPolicy="atlas_recommended_visit"}
local policyChange=pair(nil,nil,rules,changedPolicy)
assert(not policyChange.interval.learning.accepted,"different inspection policies cannot become comparable trials")
local policyMemory=Memory.new(nil,{contamination="balanced"})
Fixture.accept(policyMemory,observed(1),rules)
local policyRefresh=policyMemory:accept(observed(1),changedPolicy)
assert(policyRefresh.inspection~="coalesced" and policyRefresh.forecasts["24_72h"].inspectionPolicy=="atlas_recommended_visit",
    "an inspection-policy edit invalidates a coalesced forecast before another revisit")
assert(Fixture.accept(policyMemory,observed(25),changedPolicy).interval.learning.accepted,
    "matching observations after the policy edit can form a new comparable cohort")
local missingCounts=observed(25);missingCounts.counts=nil;missingCounts.directCount=0
local countResult=pair(observed(1),missingCounts)
assert(countResult.interval==nil,"missing canonical counts cannot become a utility outcome")
local moved=observed(25);moved.locator.replacementToken="tile-epoch-b"
local replacement=pair(observed(1),moved)
assert(replacement.interval==nil,"changed continuity starts a separate baseline")
local session=observed(25);session.sessionId="session-b";session.locator.continuitySession="session-b"
session.locator.replacementToken="session-b:tile-epoch-a"
session.capture.sessionId="session-b"
session.nativeIdentityToken="SYNTHETIC-exact-continuity-session-b-tile-epoch-a"
local reconnected=pair(observed(1),session)
assert(reconnected.interval==nil,"session continuity cannot be inherited")
local transferMemory=Memory.new(nil,{contamination="balanced",observationLog=false})
local transferFirst=Fixture.accept(transferMemory,observed(1),rules)
assert(transferMemory:transfer({id="own-deposit",confirmed=true,containerId=transferFirst.containerId,
    deltas={["Base.Nails"]=1},sessionId="session-a",sessionMs=2*3600000,gameHours=2}).changed)
local transferRevisit=Fixture.accept(transferMemory,observed(25),rules)
assert(transferRevisit.interval.added==0 and not transferRevisit.interval.learning.accepted,
    "known own actions adjust counts and cannot train a native-direct cohort even when journals are disabled")
local afterTransfer=Fixture.accept(transferMemory,observed(49,{counts={["Base.Hammer"]=1,["Base.Nails"]=2}}),rules)
assert(afterTransfer.interval.added==1 and afterTransfer.interval.learning.accepted,
    "a new direct baseline restores empirical eligibility after the own action")
local causalRules={signature=rules.signature,inspectionPolicy="ordinary_gameplay",strictPredicateVerified=true,comparator="<",
    properties={threshold={value=1,verified=true,source="verified_session_property"}},
    hypotheses={{id="periodic",threshold=2,schedule="periodic",periodHours=24,phaseHours=0,scheduleValidated=true,
        naturalChance=1,detectability=1,alternativeCause=0},{id="unretained-candidate"}}}
local causalMemory=Memory.new(nil,{contamination="balanced",maxHypotheses=1})
Fixture.accept(causalMemory,observed(1),causalRules)
local beforeMechanics=Json.encode(causalMemory:summary().learning.mechanics)
local causal=Fixture.accept(causalMemory,observed(25,{naturalConfirmed=true,preCountKnownUntouched=true,countSemanticsVerified=true}),causalRules)
assert(causal.interval.learning.accepted and not causal.interval.learning.mechanicsUpdated)
assert(Json.encode(causalMemory:summary().learning.mechanics)==beforeMechanics,
    "weaker empirical evidence cannot change hypotheses, properties, threshold bounds, or contradictions even with causal annotations")
local weak=accepted.interval
weak.rules=rules
local function clone(value) return assert(Json.decode(Json.encode(value))) end
local invalid=clone(weak);invalid.continuity=nil;invalid.forecastId=nil;invalid.baselineId=nil
local _,invalidResult=Fixture.updateRevisit(nil,invalid)
assert(not invalidResult.accepted and invalidResult.reason=="contaminated_or_unverified_interval",
    "a basis label without continuity cannot authorize learning")
invalid=clone(weak);invalid.forecastId=nil;invalid.baselineId=nil;invalid.identityQuality="verified";invalid.origin="natural";invalid.contamination={}
_,invalidResult=Fixture.updateRevisit(nil,invalid)
assert(not invalidResult.accepted and invalidResult.reason=="contaminated_or_unverified_interval",
    "an invalid empirical label cannot fall through to mechanics learning")
local context=Fixture.fullContext({id="weak-prospective",scopeId=weak.scopeId,rulesSignature=weak.rulesSignature,containerClass=weak.containerClass,
    elapsedHours=24,buildingId="A",lineageId="heldout-fixture",dependenceClusterId="A",
    gameHours=504,baselineId="heldout-baseline",inspectionPolicy="ordinary_gameplay",
    dependenceGeometry=true,dependenceBasis="native_building_geometry",
    contaminationContext=weak.contaminationContext,evidenceBasis=weak.evidenceBasis,
    targetId=weak.targetId,interestId=weak.interestId,policyId=weak.policyId,definitionSignature=weak.definitionSignature,
    runtimeMode=weak.runtimeMode,runtimeLane=weak.runtimeLane,rulesGeneration=weak.rulesGeneration,
    contaminationMode=weak.contaminationMode,selectionPolicy=weak.selectionPolicy,
    synchronizationMethod=weak.synchronizationMethod,eligibilityEvidence=weak.eligibilityEvidence})
local model,ledger,receipt
for index=1,20 do
    local interval=clone(weak)
    interval.id="training-"..index;interval.windowId="training-window-"..index
    interval.forecastId=nil;interval.baselineId=nil
    interval.buildingId="B";interval.outcome=index%2==0
    interval.dependenceGeometry=true;interval.dependenceBasis="native_building_geometry"
    interval.lowerHours=(index-1)*24;interval.upperHours=index*24
    model,receipt,ledger=Fixture.updateRevisit(model,interval,ledger)
    assert(receipt.accepted and not receipt.heldOut,"each separate synthetic training opportunity trains once")
end
local forecast
forecast,model,ledger=Learning.forecast(model,context,ledger)
assert(forecast.observations==20 and forecast.probability==nil and not forecast.calibration.percentageEnabled)
assert(forecast.uncertainty=="unknown_origin_and_interference_observational_and_interval_censored")
local heldout=clone(weak)
heldout.id="heldout-outcome";heldout.lowerHours=504;heldout.upperHours=528;heldout.buildingId="A"
heldout.lineageId=context.lineageId;heldout.dependenceClusterId=context.dependenceClusterId
heldout.dependenceGeometry=context.dependenceGeometry;heldout.dependenceBasis=context.dependenceBasis
heldout.windowId="heldout-window";heldout.baselineId=forecast.baselineId;heldout.forecastId=forecast.id
local evaluated
model,evaluated,ledger=Fixture.updateRevisit(model,heldout,ledger)
assert(evaluated.heldOut and evaluated.forecastScored and not evaluated.modelUpdated)
assert(evaluated.calibration.prospectiveOutcomes==1,"only a stored prior forecast on an independent held-out building is scored")
local later=clone(context);later.id="weak-after-holdout";later.gameHours=528
later.createdCapture=nil;later.storedCapture=nil;later=Fixture.fullContext(later)
local after
after,model,ledger=Learning.forecast(model,later,ledger)
assert(after.observations==20 and after.calibration.prospectiveOutcomes==1 and after.probability==nil)
local alternate=clone(later);alternate.id="different-inspection-policy";alternate.inspectionPolicy="atlas_recommended_visit"
local policyForecast
policyForecast,model,ledger=Learning.forecast(model,alternate,ledger)
assert(policyForecast.observations==0,"inspection policies have separate comparable cohorts and calibration")
alternate=clone(later);alternate.id="different-evidence-basis";alternate.evidenceBasis="verified_identity"
alternate.contaminationContext="clean_observation"
local clean
clean,model,ledger=Learning.forecast(model,alternate,ledger)
assert(clean.observations==0 and clean.calibration.prospectiveOutcomes==0 and clean.probability==nil,
    "empirical unknown-interference evidence cannot calibrate a clean causal cohort")
print("PASS balanced empirical fixture outcomes, exclusions, own-action recovery, no causal promotion, matched policy, prospective heldout scoring, and cohort-local calibration")
