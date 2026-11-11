local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end
local Learning = require "KnoxAtlas/Learning"
local Fixture = dofile(root .. "/tests/support/learning_fixture.lua")
local ignored
local Memory = require "KnoxAtlas/Memory"
local Storage = require "KnoxAtlas/Storage"
local function interval(id, building, window, outcome, extra)
    local value = {id=id, scopeId="adaptation-world", rulesSignature="rules", containerClass="crate",
        buildingId=building, windowId=window, lowerHours=5, upperHours=29, elapsedHours=12,
        outcome=outcome, sync="verified", identityQuality="verified", origin="natural", contamination={}}
    for name, entry in pairs(extra or {}) do value[name] = entry end
    return Fixture.fullContext(value)
end
local function context(id, building, hours)
    return Fixture.fullContext({id=id, scopeId="adaptation-world", rulesSignature="rules", containerClass="crate",
        buildingId=building, elapsedHours=12, gameHours=hours or 0, baselineId=id .. "-baseline"})
end
local function nuisance()
    return {validated=true, eligibleOpportunity=0.5, replenishment=1, detectability=1, alternative=0}
end
local rules = {hypothesisLimit=2, hypotheses={
    {id="period12", schedule="periodic", scheduleValidated=true, periodHours=12, phaseHours=0, nuisance=nuisance()},
    {id="period24", schedule="periodic", scheduleValidated=true, periodHours=24, phaseHours=0, nuisance=nuisance()}}}
local model, ignored, ledger = Fixture.updateRevisit(nil, interval("period-event", "B", "period-window", true, {rules=rules}), nil)
local mechanics = Learning.revisitSummary(model, context("selected-cohort", "B"), ledger).mechanics
assert(#mechanics.hypotheses == 2 and mechanics.search.refinements == 1,
    "A full candidate budget still refines one candidate instead of treating its limit as a setting")
local parent, child
for _, candidate in ipairs(mechanics.hypotheses) do
    if candidate.periodHours == 12 then parent = candidate end
    if candidate.periodHours == 6 then child = candidate end
end
assert(parent and child and child.parentId == "period12", "A preferred period on the lower boundary expands below twelve hours")
assert(math.abs(parent.logSupport - math.log(0.75)) < 1e-10,
    "Ticks at twelve and twenty-four produce a conditional signal probability of three quarters")
assert(math.abs(child.logSupport - math.log(0.9375)) < 1e-10,
    "Four six-hour ticks produce fifteen sixteenths and the new candidate replays the same evidence")
assert(mechanics.residualLogSupport == 0 and mechanics.scoreMeaning == "tempered_support_not_probability",
    "Conditional support never becomes a posterior and keeps residual unknown support")
for index = 2, 60 do
    model, ignored, ledger = Fixture.updateRevisit(model, interval("period-event-" .. index, "B", "period-window-" .. index, index % 2 == 0, {rules=rules,lowerHours=5+(index-1)*24,upperHours=29+(index-1)*24}), ledger)
end
mechanics = Learning.revisitSummary(model, context("selected-cohort", "B"), ledger).mechanics
assert(#mechanics.hypotheses <= 2 and #mechanics.cohort == 32 and #mechanics.search.lineage <= 16,
    "Candidate replay, evidence retention, and lineage remain bounded across repeated expansion")
assert(mechanics.search.refinements > 1 and mechanics.alternatives.custom and mechanics.alternatives.disabled,
    "Repeated evidence refines the search while retaining custom and disabled alternatives")
local public
public, model, ledger = Learning.forecast(model, context("conditional-support", "B", 1464), ledger)
assert(public.probability == nil, "Conditional mechanics support cannot bypass prospective calibration")
print("PASS bounded hypothesis expansion, replayed independent likelihood oracle, residual alternatives and no cap-as-answer")

local thresholdRules = {strictPredicateVerified=true, comparator="<", hypothesisLimit=1,
    hypotheses={{id="threshold4", threshold=4, nuisance=nuisance()}}}
local threshold, ignored, thresholdLedger = Fixture.updateRevisit(nil, interval("threshold-event", "B", "threshold-window", true,
    {rules=thresholdRules, naturalConfirmed=true, preCountKnownUntouched=true, countSemanticsVerified=true, preCount=4}), nil)
local thresholdMechanics = Learning.revisitSummary(threshold, context("selected-cohort", "B"), thresholdLedger).mechanics
assert(thresholdMechanics.bounds.thresholdAtLeast == 5 and #thresholdMechanics.hypotheses == 1
    and thresholdMechanics.hypotheses[1].threshold == 5,
    "A confirmed untouched pre-count of four expands beyond a threshold-four search boundary")
assert(thresholdMechanics.properties.threshold == nil
    and math.abs(thresholdMechanics.hypotheses[1].logSupport - math.log(0.5)) < 1e-10,
    "Five remains a conditional candidate and lower bound rather than a discovered exact setting")
local unvalidated, ignored, unvalidatedLedger = Fixture.updateRevisit(nil, interval("unvalidated-event", "B", "unvalidated-window", true,
    {rules={hypotheses={{id="unverified-period", schedule="periodic", periodHours=12, phaseHours=0, nuisance=nuisance()}}}}), nil)
local unvalidatedMechanics = Learning.revisitSummary(unvalidated, context("selected-cohort", "B"), unvalidatedLedger).mechanics
assert(#unvalidatedMechanics.hypotheses == 1 and unvalidatedMechanics.search.refinements == 0
    and unvalidatedMechanics.coverage == "nuisance_causes_unidentified",
    "A supplied period without validated schedule applicability stays unscored and unrefined")
local qualitative, ignored, qualitativeLedger = Fixture.updateRevisit(nil, interval("unknown-event", "B", "unknown-window", true), nil)
assert(Learning.revisitSummary(qualitative, context("selected-cohort", "B"), qualitativeLedger).mechanics.hypothesisSource == "qualitative_defaults",
    "The ordinary adapter begins with qualitative custom and disabled alternatives")
qualitative, ignored, qualitativeLedger = Fixture.updateRevisit(qualitative, interval("later-adapter", "B", "later-window", true, {rules=rules,lowerHours=29,upperHours=53}), qualitativeLedger)
assert(Learning.revisitSummary(qualitative, context("selected-cohort", "B"), qualitativeLedger).mechanics.search.refinements == 1,
    "Validated conditional candidates can replace qualitative defaults without inventing applicability")
local otherClass, ignored, otherLedger = Fixture.updateRevisit(threshold, interval("other-class", "B", "other-class-window", false,
    {containerClass="wardrobe", rules=thresholdRules, countSemanticsVerified=true, preCountKnownUntouched=true, preCount=0,lowerHours=29,upperHours=53}), thresholdLedger)
local otherMechanics = Learning.revisitSummary(otherClass, context("selected-cohort", "B"), otherLedger).mechanics
assert(otherMechanics.bounds.thresholdAtLeast == nil and otherMechanics.boundsScope.containerClass == "wardrobe",
    "A crate threshold lower bound cannot become evidence about a different container class")
for _, candidate in ipairs(otherMechanics.hypotheses) do
    assert(candidate.ruleScope.containerClass == "wardrobe" and candidate.scoredIntervals == 1,
        "A new container class scores only its own compatible evidence rather than replaying the crate event")
end
print("PASS threshold-bound expansion and strict unvalidated-schedule abstention")

local function holdout(id)
    local hash = 0
    for index = 1, #id do hash = (hash * 31 + string.byte(id, index)) % 104729 end
    return hash % 5 == 0
end
local heldout
for index = 1, 100 do local id = "heldout-" .. index; if holdout(id) then heldout = id; break end end
assert(not holdout("B") and not holdout("C"), "The two independently observed buildings are training groups")
local conflictModel, conflictLedger
for index = 1, 24 do
    conflictModel, ignored, conflictLedger = Fixture.updateRevisit(conflictModel, interval("low-" .. index, "B", "low-window-" .. index, false, {lowerHours=5+(index-1)*24,upperHours=29+(index-1)*24}), conflictLedger)
end
local before, after
before, conflictModel, conflictLedger = Learning.forecast(conflictModel, context("before-conflict", heldout, 600), conflictLedger)
for index = 1, 24 do
    conflictModel, ignored, conflictLedger = Fixture.updateRevisit(conflictModel, interval("high-" .. index, "C", "high-window-" .. index, true, {lowerHours=5+(index+24)*24,upperHours=29+(index+24)*24}), conflictLedger)
end
local summary = Learning.revisitSummary(conflictModel, context("selected-cohort", "B"), conflictLedger)
assert(summary.pooling.widenedGroups == 1 and #summary.pooling.conflicts == 1,
    "Opposing outcomes across independently observed buildings widen the compatible group")
local conflict = summary.pooling.conflicts[1]
assert(conflict.reason == "comparable_buildings_disagree" and conflict.lower == 0 and conflict.upper == 1
    and conflict.evidence[1].count == 24 and conflict.evidence[2].count == 24,
    "The conflict retains both 24-cluster lineages and widens to their full uncertainty range")
after, conflictModel, conflictLedger = Learning.forecast(conflictModel, context("after-conflict", heldout, 1200), conflictLedger)
assert(after.probability == nil and after.uncertainty == "conflicting_comparable_cohort"
    and after.calibration.suspendedBy == "conflicting_comparable_cohort",
    "The public conflict forecast abstains with an explicit reason")
local scored
conflictModel, scored, conflictLedger = Fixture.updateRevisit(conflictModel, interval("old-heldout", heldout, "heldout-before", true,
    {lowerHours=600, upperHours=612, forecastId=before.id, baselineId=before.baselineId}), conflictLedger)
assert(scored.forecastScored and math.abs(Learning.revisitSummary(conflictModel, context("selected-cohort", "B"), conflictLedger).calibration.brier - (25 / 26)^2) < 1e-10,
    "A forecast stored before conflict still scores its original one-in-twenty-six probability against the later positive outcome")
conflictModel, scored, conflictLedger = Fixture.updateRevisit(conflictModel, interval("new-heldout", heldout, "heldout-after", false,
    {lowerHours=1200, upperHours=1212, forecastId=after.id, baselineId=after.baselineId}), conflictLedger)
assert(scored.scoreReason == "forecast_abstained" and Learning.revisitSummary(conflictModel, context("selected-cohort", "B"), conflictLedger).calibration.abstentions == 1,
    "A forecast stored after conflict is counted as an abstention rather than a retroactive probability")
local only, onlyLedger
for index = 1, 24 do only, ignored, onlyLedger = Fixture.updateRevisit(only, interval("stable-" .. index, "B", "stable-window-" .. index, false, {lowerHours=5+(index-1)*24,upperHours=29+(index-1)*24}), onlyLedger) end
only, ignored, onlyLedger = Fixture.updateRevisit(only, interval("single-deposit", "C", "single-deposit-window", true), onlyLedger)
assert(Learning.revisitSummary(only, context("selected-cohort", "B"), onlyLedger).pooling.widenedGroups == 0,
    "A single conflicting deposit cannot retune or widen the whole compatible model")
local temporal, temporalLedger
for index = 1, 48 do
    temporal, ignored, temporalLedger = Fixture.updateRevisit(temporal, interval("temporal-" .. index, "B", "temporal-window-" .. index, index > 24, {lowerHours=5+(index-1)*24,upperHours=29+(index-1)*24}), temporalLedger)
end
assert(Learning.revisitSummary(temporal, context("selected-cohort", "B"), temporalLedger).pooling.conflicts[1].reason == "comparable_time_windows_disagree",
    "Separated early and recent windows detect drift even within one building")
local qualifiedModel, qualifiedLedger, heldoutBuildings = nil, nil, {}
for index = 1, 1000 do
    local id = "qualified-building-" .. index
    if holdout(id) and #heldoutBuildings < 20 then heldoutBuildings[#heldoutBuildings + 1] = id end
end
for index = 1, 20 do
    qualifiedModel, ignored, qualifiedLedger = Fixture.updateRevisit(qualifiedModel, interval("balanced-" .. index, "B", "balanced-window-" .. index, index % 2 == 0, {lowerHours=5+(index-1)*24,upperHours=29+(index-1)*24}), qualifiedLedger)
end
for index = 1, 100 do
    local building = heldoutBuildings[(index - 1) % 20 + 1]
    local window = math.floor((index - 1) / 20) + 21
    local id = "qualified-forecast-" .. index
    local forecast
    forecast, qualifiedModel, qualifiedLedger = Learning.forecast(qualifiedModel, context(id, building, window * 24), qualifiedLedger)
    qualifiedModel, ignored, qualifiedLedger = Fixture.updateRevisit(qualifiedModel, interval(id .. "-outcome", building, "qualified-window-" .. window,
        index % 2 == 0, {lowerHours=window * 24, upperHours=window * 24 + 12, forecastId=forecast.id, baselineId=forecast.baselineId}), qualifiedLedger)
end
local percentageBefore
percentageBefore, qualifiedModel, qualifiedLedger = Learning.forecast(qualifiedModel, context("percentage-before", heldoutBuildings[1], 648), qualifiedLedger)
assert(percentageBefore.probability == 0.5,
    "One hundred prospective outcomes across twenty buildings and five windows enable the qualified half-probability")
for index = 1, 24 do
    qualifiedModel, ignored, qualifiedLedger = Fixture.updateRevisit(qualifiedModel, interval("qualified-low-" .. index, "B", "qualified-low-window-" .. index, false, {lowerHours=5+(index+27)*24,upperHours=29+(index+27)*24}), qualifiedLedger)
    qualifiedModel, ignored, qualifiedLedger = Fixture.updateRevisit(qualifiedModel, interval("qualified-high-" .. index, "C", "qualified-high-window-" .. index, true, {lowerHours=5+(index+27)*24,upperHours=29+(index+27)*24}), qualifiedLedger)
end
local suspended
suspended, qualifiedModel, qualifiedLedger = Learning.forecast(qualifiedModel, context("percentage-after", heldoutBuildings[1], 1320), qualifiedLedger)
assert(suspended.probability == nil and suspended.calibration.prospectiveOutcomes == 100
    and suspended.calibration.maximumReliabilityGap == 0 and suspended.calibration.brier == 0.25
    and suspended.calibration.suspendedBy == "conflicting_comparable_cohort",
    "Accumulated independent conflict revokes a previously qualified percentage even while its old held-out reliability remains acceptable")
print("PASS scoped conflict widening, retained lineage, immutable prospective scoring and rate-limited adaptation")

local memory = Memory.new()
local function sample(hours)
    return Fixture.fullSample({visible=true, scopeId="native-unknown", locator={id="unknown-crate", x=100, y=200, z=0,
        mapId="map", objectIndex=1, containerIndex=0, objectType="crate", sprite="crate"},
        identityQuality="composed", origin="unknown", containerClass="crate", buildingId="B",
        gameHours=hours, sessionMs=hours * 3600000, sessionId="session", inspectionId="inspection-" .. hours,
        sync="stabilized", settled=true, counts={A=hours}})
end
Fixture.accept(memory, sample(1), rules)
local observed = Fixture.accept(memory, sample(13), rules)
assert(observed.interval and not observed.interval.learning.accepted,
    "Native-like composed identity, unknown origin and heuristic synchronization never train verified adaptation")
for _, forecast in pairs(observed.forecasts) do assert(forecast.probability == nil, "Native unknowns strictly abstain") end
print("PASS actual Memory boundary preserves strict abstention for native unknown origin, identity and synchronization")
local verified = Memory.new(nil, {maxHypotheses=2})
local function verifiedSample(hours)
    local value = sample(hours)
    value.scopeId, value.identityQuality, value.origin, value.sync = "adaptation-world", "verified", "natural", "verified"
    value.countSemanticsVerified = true
    value.locator.generation, value.locator.replacementToken = "fixture-generation", "original"
    return value
end
local memoryRules = {signature="rules", hypotheses=rules.hypotheses}
Fixture.accept(verified, verifiedSample(1), memoryRules)
assert(Fixture.accept(verified, verifiedSample(13), memoryRules).interval.learning.accepted,
    "The supported Memory boundary drives conditional refinement through real pre/post observations")
local files = {}
local store = assert(Storage.new({read=function(path) return files[path], files[path] == nil and "missing" or nil end,
    write=function(path, text) files[path] = text; return true end}, {id="adaptation-world"}))
local saving, saved = store:saveJob("memory", {schema=2,kind="knoxatlas_memory",state=verified:serialize()}), false
for _ = 1, 100000 do
    local state = saving.step(128)
    if state.done then assert(not state.error, state.error); saved = true; break end
end
assert(saved, "Adapted memory finishes its bounded private save")
local restored = Memory.new(assert(store:load("memory")).state)
local restoredMechanics = restored:summary().learning.mechanics
assert(restoredMechanics.search.refinements == 1 and #restoredMechanics.cohort == 1
    and #restoredMechanics.hypotheses == 2 and restoredMechanics.boundsScope.containerClass == "crate",
    "Private JSON recovery preserves bounded candidate support, scope, cohort, and lineage")
local revision = restored:summary().learning.revision
local refreshed = restored:accept(verifiedSample(13), memoryRules)
assert(refreshed.changed and refreshed.interval == nil and restored:summary().learning.revision == revision,
    "Restoration refresh rebuilds public forecasts without adding an outcome or changing learning")
assert(not restored:accept(verifiedSample(13), memoryRules).changed
    and restored:summary().learning.revision == revision,
    "A repeated no-op inspection after recovery cannot manufacture another independent refinement")
print("PASS public Memory-to-private-Storage recovery retains adaptation and repeated no-op checks stay coalesced")
return "PASS bounded mechanics refinement and scoped empirical conflict adaptation"
