local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path end

local Memory = require "KnoxAtlas/Memory"
local Learning = require "KnoxAtlas/Learning"
local Fixture = dofile(root .. "/tests/support/learning_fixture.lua")
local passed, failed = 0, 0

local function equal(actual, expected, message)
    assert(actual == expected, (message or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function near(actual, expected, message)
    assert(type(actual) == "number" and math.abs(actual - expected) <= 1e-10,
        (message or "number") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function test(name, run)
    local ok, err = pcall(run)
    if ok then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; io.stderr:write("FAIL " .. name .. ": " .. tostring(err) .. "\n") end
end

local function contains(values, wanted)
    for _, value in ipairs(values or {}) do if value == wanted then return true end end
    return false
end

local function sample(id, inspection, hours, counts, extra)
    local result = {visible=true, scopeId="fixture-world", locator={id=id, x=100, y=200, z=0,
        mapId="fixture-map", objectIndex=1, containerIndex=0, objectType="crate", sprite="crate-original",
        generation="generation-one", replacementToken="original"}, identityQuality="verified", origin="natural",
        containerClass="crate", buildingId="B", gameHours=hours, sessionMs=hours * 3600000,
        sessionId="fixture-session", inspectionId=inspection, sync="verified", settled=true,
        counts=counts, countSemanticsVerified=true}
    for key, value in pairs(extra or {}) do result[key] = value end
    return result
end

local function interval(id, window, outcome, extra)
    local value = {id=id, scopeId="fixture-world", rulesSignature="fixture-rules", containerClass="crate",
        buildingId="B", windowId=window, lowerHours=0, upperHours=12, elapsedHours=12,
        outcome=outcome, sync="verified", identityQuality="verified", origin="natural", contamination={}}
    for key, item in pairs(extra or {}) do value[key] = item end
    return Fixture.fullContext(value)
end

local function context(extra)
    local value = {scopeId="fixture-world", rulesSignature="fixture-rules", containerClass="crate",
        elapsedHours=12, buildingId="B", gameHours=0, sessionMs=0, baselineId="baseline-one"}
    for key, item in pairs(extra or {}) do value[key] = item end
    return Fixture.fullContext(value)
end

local function container(memory, memoryId)
    for _, record in ipairs(memory:records()) do
        if record.kind == "memory_container" and record.properties.memoryId == memoryId then return record end
    end
    error("container record missing")
end

local function rememberedCount(memory, itemId)
    local total = 0
    for _, record in ipairs(memory:records()) do
        if record.kind == "remembered_item" and record.properties.itemId == itemId then
            total = total + record.properties.count
            equal(record.properties.currentContents, "last_observed_not_live", "remembered content age meaning")
        end
    end
    return total
end

test("PRD net changes are one addition and one removal with unknown cause", function()
    local change = Memory.netChanges({A=2, B=1}, {A=1, B=1, C=1})
    equal(change.added, 1); equal(change.removed, 1)
    equal(change.addedById.C, 1); equal(change.removedById.A, 1)
    equal(change.cause, "uncertain")
    local identical = Memory.netChanges({A=2}, {A=2})
    equal(identical.added, 0); equal(identical.removed, 0)
    equal(identical.cause, "uncertain", "same type counts cannot establish replacement cause")
end)

test("entered, inspected, empty, and manual completion remain separate", function()
    local memory = Memory.new()
    local visit = memory:observeVisit({x=100, y=200, z=0, buildingId="B"},
        {scopeId="fixture-world", gameHours=1, sessionMs=1000})
    assert(visit.changed); equal(visit.inspected, false)
    equal(memory:summary().knownContainers, 0)
    local accepted = memory:accept(sample("crate-one", "visit-one", 1, {A=2}))
    assert(accepted.changed)
    local properties = container(memory, accepted.containerId).properties
    equal(properties.inspected, true); equal(properties.observedEmpty, false)
    equal(properties.manualComplete, false); equal(properties.completeContainerInventory, false)
    assert(memory:setManual(accepted.containerId, true))
    equal(container(memory, accepted.containerId).properties.observedEmpty, false)
    memory:accept(sample("crate-one", "visit-two", 13, {}))
    properties = container(memory, accepted.containerId).properties
    equal(properties.observedEmpty, true); equal(properties.manualComplete, true)
    equal(properties.knownContainers, 1); equal(properties.inspectedKnownContainers, 1)
    equal(properties.completeContainerInventory, false)
end)

test("incomplete inventory and unsettled transfers cannot create an inspection", function()
    local memory = Memory.new()
    local invisible = sample("crate-one", "visit-one", 1, {}, {visible=false})
    equal(memory:accept(invisible).changed, false); equal(memory:summary().knownContainers, 0)
    local pending = memory:accept(sample("crate-one", "visit-one", 1, {}, {sync="incomplete"}))
    equal(pending.changed, false); equal(memory:summary().inspectedKnownContainers, 0)
    local transferring = memory:accept(sample("crate-one", "visit-one", 1, {}, {pendingTransfers=1}))
    equal(transferring.changed, false); equal(memory:summary().observedEmptyKnownContainers, 0)
    assert(memory:accept(sample("crate-one", "visit-one", 1, {A=2})).changed)
    equal(rememberedCount(memory, "A"), 2)
end)

test("duplicate UI updates do not become independent revisit trials", function()
    local memory = Memory.new()
    Fixture.accept(memory, Fixture.fullSample(sample("crate-one", "visit-one", 1, {A=1})))
    local revisited = Fixture.accept(memory, Fixture.fullSample(sample("crate-one", "visit-two", 13, {A=1, B=1})))
    assert(revisited.interval.learning.accepted)
    local revision = memory:summary().learning.revision
    for _=1, 20 do
        local duplicate = memory:accept(Fixture.fullSample(sample("crate-one", "visit-two", 13, {A=1, B=1})))
        equal(duplicate.changed, false); equal(duplicate.interval, nil)
    end
    equal(memory:summary().learning.revision, revision)
end)

test("confirmed own removal adjusts the baseline exactly once", function()
    local memory = Memory.new()
    local initial = memory:accept(sample("crate-one", "visit-one", 1, {A=3, B=1}))
    local action = {id="take-one", confirmed=true, containerId=initial.containerId, playerOrigin=true,
        scopeId="fixture-world", sessionId="fixture-session", gameHours=2, sessionMs=7200000,
        deltas={A=-1}, beforeCounts={A=3, B=1}, afterCounts={A=2, B=1}}
    assert(memory:transfer(action).changed)
    equal(rememberedCount(memory, "A"), 2)
    equal(memory:transfer(action).changed, false)
    equal(rememberedCount(memory, "A"), 2)
    local revisit = memory:accept(sample("crate-one", "visit-two", 14, {A=2, B=1}))
    equal(revisit.interval.added, 0); equal(revisit.interval.removed, 0)
    equal(revisit.interval.eventTime.lower, 2); equal(revisit.interval.eventTime.upper, 14)
end)

test("confirmed own deltas preserve remembered counts without claiming an empty observation", function()
    local memory = Memory.new()
    local initial = memory:accept(sample("crate-one", "visit-one", 1, {A=1}))
    local action = {id="take-last-known-A", confirmed=true, playerOrigin=true, containerId=initial.containerId,
        scopeId="fixture-world", sessionId="fixture-session", gameHours=2, sessionMs=7200000, deltas={A=-1}}
    assert(memory:transfer(action).changed)
    local properties = container(memory, initial.containerId).properties
    equal(properties.inspected, true); equal(properties.contentsRemembered, true)
    equal(properties.observedEmpty, false, "own arithmetic is not an empty observation")
    equal(properties.observedEmptyKnownContainers, 0)
    equal(memory:summary().observedEmptyKnownContainers, 0)
    equal(rememberedCount(memory, "A"), 0)
    local saved = memory:serialize()
    local record = saved.containers[initial.containerId]
    equal(record.baseline.count, 0); equal(record.baseline.awaitingOwnReconciliation, true)
    equal(#record.journal, 1); equal(record.journal[1].deltas.A, -1)
    equal(#saved.actionOrder, 1)
    equal(memory:transfer(action).changed, false)
    equal(#memory:serialize().actionOrder, 1)
    memory = Memory.new(memory:serialize())
    equal(container(memory, initial.containerId).properties.observedEmpty, false)
    assert(memory:accept(sample("crate-one", "visit-one", 3, {C=1})).changed)
    equal(container(memory, initial.containerId).properties.observedEmpty, false)
    equal(rememberedCount(memory, "C"), 1)
end)

test("only actual post-transfer contents can establish an empty observation", function()
    local memory = Memory.new()
    local initial = memory:accept(sample("crate-one", "visit-one", 1, {A=1}))
    assert(memory:transfer({id="take-with-snapshot", confirmed=true, containerId=initial.containerId,
        gameHours=2, sessionMs=7200000, sessionId="fixture-session", deltas={A=-1}, afterCounts={}}).changed)
    equal(container(memory, initial.containerId).properties.observedEmpty, true)
    equal(memory:summary().observedEmptyKnownContainers, 1)
    memory = Memory.new(memory:serialize())
    equal(container(memory, initial.containerId).properties.observedEmpty, true, "confirmed snapshot survives restore")
    assert(memory:transfer({id="add-with-snapshot", confirmed=true, containerId=initial.containerId,
        gameHours=3, sessionMs=10800000, sessionId="fixture-session", deltas={A=1}, afterCounts={A=1}}).changed)
    equal(container(memory, initial.containerId).properties.observedEmpty, false)
    assert(memory:transfer({id="take-without-snapshot", confirmed=true, containerId=initial.containerId,
        gameHours=4, sessionMs=14400000, sessionId="fixture-session", deltas={A=-1}}).changed)
    equal(container(memory, initial.containerId).properties.observedEmpty, false)
    assert(memory:accept(sample("crate-one", "visit-one", 5, {})).changed)
    equal(container(memory, initial.containerId).properties.observedEmpty, true)
    assert(memory:transfer({id="add-without-snapshot", confirmed=true, containerId=initial.containerId,
        gameHours=6, sessionMs=21600000, sessionId="fixture-session", deltas={A=1}}).changed)
    equal(container(memory, initial.containerId).properties.observedEmpty, false)
    equal(memory:summary().observedEmptyKnownContainers, 0)
    equal(rememberedCount(memory, "A"), 1)
end)

test("restore withdraws legacy derived empty claims while preserving observations and authored state", function()
    local Json = require "KnoxAtlas/Json"
    local memory = Memory.new()
    local initial = memory:accept(sample("crate-one", "visit-one", 1, {A=1}))
    assert(memory:annotate(initial.containerId, {note="Private shelf", bookmark=true, reminderGameHours=10}))
    assert(memory:setManual(initial.containerId, true))
    assert(memory:transfer({id="legacy-take-last-A", confirmed=true, containerId=initial.containerId,
        gameHours=2, sessionMs=7200000, sessionId="fixture-session", deltas={A=-1}}).changed)
    local saved = memory:serialize()
    saved.containers[initial.containerId].observedEmpty = true
    local old = saved.containers[initial.containerId]
    equal(old.baseline.countSource, "confirmed_own_transfer_adjustment")
    equal(old.baseline.awaitingOwnReconciliation, true)
    memory = Memory.new(saved)
    local properties = container(memory, initial.containerId).properties
    equal(properties.observedEmpty, false); equal(memory:summary().observedEmptyKnownContainers, 0)
    equal(properties.inspected, true); equal(properties.contentsRemembered, true)
    equal(properties.manualComplete, true); equal(properties.bookmark, true)
    equal(properties.note, "Private shelf")
    local restored = memory:serialize()
    local record = restored.containers[initial.containerId]
    equal(record.reminderGameHours, 10)
    for _, field in ipairs({"pre", "baseline", "journal", "changes", "locator", "point"}) do
        equal(Json.encode(record[field]), Json.encode(old[field]), "restore preserves " .. field)
    end
    equal(Json.encode(restored.actionIds), Json.encode(saved.actionIds))
    equal(Json.encode(restored.actionOrder), Json.encode(saved.actionOrder))
    equal(saved.containers[initial.containerId].observedEmpty, true, "restore does not mutate its caller's saved state")
    memory = Memory.new(restored)
    equal(container(memory, initial.containerId).properties.observedEmpty, false)
    assert(memory:accept(sample("crate-one", "visit-one", 3, {})).changed)
    equal(container(memory, initial.containerId).properties.observedEmpty, true)
    memory = Memory.new(memory:serialize())
    equal(container(memory, initial.containerId).properties.observedEmpty, true, "ordinary empty observation survives restore")
end)

test("own transfer confirmation after a UI snapshot does not apply the delta twice", function()
    local memory = Memory.new()
    local initial = memory:accept(sample("crate-one", "visit-one", 1, {A=3}))
    memory:accept(sample("crate-one", "visit-one", 2, {A=2}))
    local changed = memory:transfer({id="late-take", confirmed=true, containerId=initial.containerId,
        gameHours=2, sessionMs=7200000, sessionId="fixture-session", deltas={A=-1},
        beforeCounts={A=3}, afterCounts={A=2}})
    assert(changed.changed); equal(rememberedCount(memory, "A"), 2)
    local revisit = memory:accept(sample("crate-one", "visit-two", 14, {A=2}))
    equal(revisit.interval.added, 0); equal(revisit.interval.removed, 0)
end)

test("container replacement quarantines old history and converges on the replacement", function()
    local memory = Memory.new()
    local old = memory:accept(sample("crate-one", "visit-one", 1, {A=2}))
    local replacement = sample("crate-one", "visit-two", 13, {B=3})
    replacement.locator.sprite, replacement.locator.replacementToken = "crate-new", "replacement"
    local changed = memory:accept(replacement)
    assert(changed.containerId ~= old.containerId)
    equal(container(memory, old.containerId).properties.quarantined, true)
    equal(changed.interval, nil, "replacement must not train against old contents")
    equal(rememberedCount(memory, "A"), 0); equal(rememberedCount(memory, "B"), 3)
    equal(memory:accept(replacement).containerId, changed.containerId)
    equal(memory:summary().quarantined, 1)
end)

test("stabilized snapshots are remembered with uncertainty and do not train verified inference", function()
    local memory = Memory.new()
    local first = memory:accept(sample("crate-one", "visit-one", 1, {A=1}, {sync="stabilized"}))
    equal(rememberedCount(memory, "A"), 1)
    equal(container(memory, first.containerId).properties.uncertainty, "bounded_stabilization_not_verified_sync")
    local later = memory:accept(sample("crate-one", "visit-two", 13, {A=2}, {sync="stabilized"}))
    equal(later.interval.learning.accepted, false)
    assert(contains(later.interval.contamination, "synchronization_unverified"))
    for _, forecast in pairs(later.forecasts) do equal(forecast.probability, nil) end
end)

test("reconnect preserves baseline and rejects foreign scope", function()
    local original = Memory.new()
    original:accept(sample("crate-one", "visit-one", 1, {A=2}))
    local restored = Memory.new(original:serialize())
    local nextSample = sample("crate-one", "visit-two", 13, {A=1, C=1}, {sessionId="reconnected", sessionMs=1000})
    local result = restored:accept(nextSample)
    equal(result.interval.added, 1); equal(result.interval.removed, 1)
    local rejected = restored:accept(sample("crate-other", "visit-three", 14, {}, {scopeId="foreign-world"}))
    equal(rejected.changed, false); equal(restored:summary().knownContainers, 1)
end)

test("strict threshold evidence provides a lower bound rather than equality", function()
    local model, report, ledger = Fixture.updateRevisit(nil, interval("strict-event", "window-one", true,
        {naturalConfirmed=true, preCountKnownUntouched=true, countSemanticsVerified=true, preCount=4,
            rules={strictPredicateVerified=true, comparator="<"}}))
    assert(report.accepted)
    local mechanics = Learning.revisitSummary(model, context(), ledger).mechanics
    equal(mechanics.bounds.thresholdAtLeast, 5)
    equal(mechanics.properties.threshold, nil, "five observed items are not a known threshold setting")
    equal(report.mechanism, "cause_uncertain")
end)

test("unconfirmed additions cannot identify a threshold or a natural restock cause", function()
    local model, report, ledger = Fixture.updateRevisit(nil, interval("unknown-event", "window-one", true,
        {preCount=4, countSemanticsVerified=true, rules={strictPredicateVerified=true, comparator="<"}}))
    assert(report.accepted); equal(report.mechanism, "cause_uncertain")
    local mechanics = Learning.revisitSummary(model, context(), ledger).mechanics
    equal(mechanics.bounds.thresholdAtLeast, nil); equal(mechanics.coverage, "nuisance_causes_unidentified")
    local forecast
    forecast, model, ledger = Learning.forecast(model, context(), ledger)
    equal(forecast.probability, nil); equal(forecast.currentContents, "unverified")
end)

test("verified settings survive contradictory inferred events", function()
    local rules = {strictPredicateVerified=true, comparator="<", properties={threshold={value=4,
        source="verified_session_property", verified=true}}}
    local model, _, ledger = Fixture.updateRevisit(nil, interval("contradiction", "window-one", true,
        {naturalConfirmed=true, preCountKnownUntouched=true, countSemanticsVerified=true, preCount=4, rules=rules}))
    local mechanics = Learning.revisitSummary(model, context(), ledger).mechanics
    equal(mechanics.properties.threshold.value, 4)
    equal(mechanics.contradictions, 1)
    equal(mechanics.diagnostic, "custom_behavior_or_incomplete_rule_coverage")
    local status = Learning.ruleStatus(rules, {currentCount=4, currentCountKnownUntouched=true})
    equal(status.status, "ineligible_under_verified_count_predicate")
end)

test("unverified local defaults cannot claim session rules and visits can delay a verified window", function()
    local unverified = Learning.ruleStatus({properties={threshold={value=4,
        source="locally_exposed_sync_unverified", verified=true}}, strictPredicateVerified=true, comparator="<"},
        {currentCount=99, currentCountKnownUntouched=true})
    equal(unverified.status, "unknown"); equal(unverified.properties.threshold.verified, false)
    local known = Learning.ruleStatus({properties={
        intervalHours={value=12,source="verified_session_property",verified=true},
        visitBlockHours={value=20,source="verified_session_property",verified=true}},
        schedule={verified=true,family="periodic",timeBasis="game_hours",phaseHours=0}},
        {gameHours=5,lastVisitGameHours=4})
    equal(known.status, "known_conditional_schedule"); equal(known.firstPossibleGameHours, 24)
    equal(known.currentContents, "unverified")
    equal(known.inspectionFeedback, "revisiting_may_postpone_visit_block")
end)

test("periodic PRD fixture preserves conditional opportunities and signal probability", function()
    equal(Learning.periodicOpportunities(5, 29, 12, 0), 2)
    near(Learning.periodicSignal(2, 0.5), 0.75)
    near(Learning.periodicSignal(2, {0.25, 0.5}), 0.625)
    equal(Learning.periodicOpportunities(12, 24, 12, 0), 1)
    equal(Learning.periodicSignal(0, 0.5), 0)
    equal(Learning.periodicOpportunities(29, 5, 12, 0), nil)
end)

test("weighted moments and independent batch merge match hand calculations", function()
    local all = Learning.momentsUpdate(nil, 1)
    all = Learning.momentsUpdate(all, 2); all = Learning.momentsUpdate(all, 3)
    near(all.W, 3); near(all.Q, 3); near(all.mu, 2); near(all.M2, 2)
    local merged = Learning.momentsMerge(Learning.momentsUpdate(nil, 1),
        Learning.momentsUpdate(Learning.momentsUpdate(nil, 2), 3))
    for _, field in ipairs({"W", "Q", "mu", "M2"}) do near(merged[field], all[field], field) end
    local weighted = Learning.momentsUpdate(Learning.momentsUpdate(nil, 1, 2), 3, 1)
    near(weighted.W, 3); near(weighted.Q, 5); near(weighted.mu, 5/3); near(weighted.M2, 8/3)
    local summary = Learning.momentsSummary(weighted)
    near(summary.effectiveWeight, 9/5); near(summary.variance, 8/9)
    equal(Learning.momentsSummary(nil).mean, nil)
    near(Learning.momentsMerge(nil, all).mu, 2)
    equal(Learning.momentsMerge({W=1, Q=1, mu=1, M2=0, unit="tile"},
        {W=1, Q=1, mu=1, M2=0, unit="metre"}), nil)
end)

test("decayed moments match hand weighted samples and reset safely", function()
    local moments = Learning.momentsUpdate(Learning.momentsUpdate(nil, 1), 3)
    moments = Learning.momentsUpdate(moments, 5, 1, 0.5)
    near(moments.W, 2); near(moments.Q, 1.5); near(moments.mu, 3.5); near(moments.M2, 5.5)
    moments = Learning.momentsUpdate(moments, 99, 0, 0)
    near(moments.W, 0); near(moments.Q, 0); near(moments.mu, 0); near(moments.M2, 0)
    local reset = Learning.momentsUpdate(moments, 7)
    near(reset.mu, 7); near(reset.M2, 0)
end)

test("same building and opportunity window cannot multiply independent evidence", function()
    local model, first, ledger = Fixture.updateRevisit(nil, interval("crate-one", "same-window", true))
    assert(first.accepted)
    local prior
    prior, model, ledger = Learning.forecast(model, context(), ledger)
    local before = prior.observations
    local second
    model, second, ledger = Fixture.updateRevisit(model, interval("crate-two", "same-window", false), ledger)
    equal(second.accepted, false); equal(second.reason, "opportunity_already_consumed")
    local unchanged
    unchanged, model, ledger = Learning.forecast(model, context(), ledger)
    equal(unchanged.observations, before)
    local accepted
    model, accepted, ledger = Fixture.updateRevisit(model, interval("crate-three", "later-window", false,
        {lowerHours=24,upperHours=36}), ledger)
    assert(accepted.accepted)
    local later
    later, model, ledger = Learning.forecast(model, context(), ledger)
    equal(later.observations, before + 1)
end)

test("forecast must precede its outcome and score only once", function()
    local model, ledger
    for index=1, 6 do
        local ignored
        model, ignored, ledger = Fixture.updateRevisit(model, interval("training-" .. index, "train-window-" .. index,
            index <= 3, {lowerHours=(index-1)*24,upperHours=(index-1)*24+12}), ledger)
    end
    local forecast
    forecast, model, ledger = Learning.forecast(model, context({id="prospective", buildingId="A",gameHours=144}), ledger)
    equal(forecast.probability, nil, "small sample must stay qualitative")
    local outcome = interval("holdout", "holdout-window", true, {buildingId="A", forecastId=forecast.id,
        baselineId=forecast.baselineId,lowerHours=144,upperHours=156})
    local report
    model, report, ledger = Fixture.updateRevisit(model, outcome, ledger)
    equal(report.forecastScored, true); equal(report.heldOut, true)
    local calibration = Learning.revisitSummary(model, context(), ledger).calibration
    equal(calibration.prospectiveOutcomes, 1); near(calibration.brier, 0.25)
    model, report, ledger = Fixture.updateRevisit(model, outcome, ledger)
    equal(Learning.revisitSummary(model, context(), ledger).calibration.prospectiveOutcomes, 1)
    local late
    late, model, ledger = Learning.forecast(model, context({id="retrospective", buildingId="A", gameHours=181}), ledger)
    model, report, ledger = Fixture.updateRevisit(model, interval("late-outcome", "late-window", true,
        {buildingId="A", forecastId=late.id, baselineId=late.baselineId,lowerHours=168,upperHours=180}), ledger)
    equal(report.accepted, false); equal(report.reason, "forecast_not_stored_before_selection")
    equal(report.forecastScored == true, false)
    equal(Learning.revisitSummary(model, context(), ledger).calibration.prospectiveOutcomes, 1)
end)

local travelContext = {vehicleClass="car", vehicleDefinition="Base.FixtureCar", roadClass="paved",
    towClass="none", rulesSignature="fixture-rules", distanceUnit="tile"}

local function trip(index, extra)
    local result = {id="trip-" .. index, clusterId="trip-" .. index, scopeId="fixture-world", context=travelContext,
        completed=true, clockBasis="active_wall", mapMatch="verified", activeSeconds=10, distanceTiles=100,
        sessionId="driving-session", sessionStartMs=(index - 1) * 10000, sessionEndMs=index * 10000,
        contamination={}}
    for key, item in pairs(extra or {}) do result[key] = item end
    return result
end

local function prediction(model)
    return Learning.predictTravel(model, {scopeId="fixture-world", sessionMs=30000,
        segments={{distanceTiles=250, context=travelContext}}})
end

test("three independent 100 tile ten second trips predict 25 active seconds for 250 tiles", function()
    local model
    for index=1, 3 do
        local report
        model, report = Learning.updateTravel(model, trip(index))
        assert(report.accepted)
    end
    local forecast = prediction(model)
    equal(forecast.status, "estimated"); near(forecast.expectedSeconds, 25)
    equal(forecast.expectedFuel, nil); equal(forecast.clockBasis, "active_wall")
    equal(forecast.uncertainty, nil, "three trips cannot create measured residual precision")
    equal(Learning.predictTravel(model, {scopeId="foreign-world", segments={}}).status, "unknown")
end)

test("overlap, repeated clusters, clock discontinuities, and contamination cannot train speed", function()
    local model = Learning.updateTravel(nil, trip(1))
    local report
    model, report = Learning.updateTravel(model, trip(2, {sessionStartMs=9000, sessionEndMs=19000}))
    equal(report.accepted, false)
    model, report = Learning.updateTravel(model, trip(2, {clusterId="trip-1"}))
    equal(report.accepted, false)
    model, report = Learning.updateTravel(model, trip(2, {sessionStartMs=5000, sessionEndMs=4000}))
    equal(report.accepted, false)
    model, report = Learning.updateTravel(model, trip(2, {contamination={"collision_recovery"}}))
    equal(report.accepted, false)
    equal(prediction(model).status, "unknown")
    model = Learning.updateTravel(model, trip(2))
    model = Learning.updateTravel(model, trip(3))
    near(prediction(model).expectedSeconds, 25)
end)

test("fuel below quantization, missing units, and tank swaps stay unknown", function()
    for _, variant in ipairs({"quantized", "units", "tank"}) do
        local model
        for index=1, 6 do
            local fuel = {stable=true, start=10, finish=9.9, quantum=1,
                tankIdStart="tank-one", tankIdEnd="tank-one", units="litre"}
            if variant == "units" then fuel.quantum=0.01; fuel.units=nil end
            if variant == "tank" then fuel.quantum=0.01; fuel.tankIdEnd="tank-two" end
            local report
            model, report = Learning.updateTravel(model, trip(index, {fuel=fuel}))
            assert(report.accepted); equal(report.fuelPerTile, nil, variant)
        end
        local forecast = prediction(model)
        equal(forecast.expectedFuel, nil, variant); near(forecast.expectedSeconds, 25)
    end
end)

test("contiguous fuel intervals aggregate until the gauge change is identifiable", function()
    local model
    for index=1, 4 do
        local report
        model, report = Learning.updateTravel(model, trip(index, {fuel={stable=true,
            start=10-(index-1)/8, finish=10-index/8, quantum=0.25,
            tankIdStart="tank-one", tankIdEnd="tank-one", units="litre"}}))
        assert(report.accepted)
        if index < 4 then equal(report.fuelPerTile, nil)
        else near(report.fuelPerTile, 0.00125) end
    end
    equal(prediction(model).expectedFuel, nil, "one aggregate does not supply adequate route fuel coverage")
end)

test("known refuel and manual removal preserve the hand calculated fuel balance", function()
    local model
    for index=1, 5 do
        local report
        model, report = Learning.updateTravel(model, trip(index, {fuel={stable=true, start=10, finish=10,
            refueled=2, removed=1, quantum=0.01, tankIdStart="tank-one", tankIdEnd="tank-one", units="litre"}}))
        assert(report.accepted); near(report.fuelPerTile, 0.01)
    end
    local forecast = prediction(model)
    near(forecast.expectedFuel, 2.5); equal(forecast.fuelUnits, "litre")
end)

test("retention preserves notes and labels evicted memory as not retained", function()
    local memory = Memory.new()
    local first = memory:accept(sample("protected-crate", "protected-visit", 1, {A=1}))
    assert(memory:annotate(first.containerId, {note="Private fixture note", bookmark=true}))
    local limit = memory:summary().limits.containers
    local evictedId
    for index=1, limit do
        local nextSample = sample("retention-" .. index, "visit-" .. index, index + 1, {B=1})
        nextSample.locator.x = 100 + index
        local accepted = memory:accept(nextSample)
        assert(accepted.changed)
        if index == 1 then evictedId = accepted.containerId end
    end
    equal(container(memory, first.containerId).properties.note, "Private fixture note")
    local evicted = container(memory, evictedId).properties
    equal(evicted.retention, "not_retained"); equal(evicted.inspected, true)
    equal(evicted.observedEmpty, nil); equal(evicted.contentsRemembered, nil)
    assert(memory:summary().retention.evictedContainers >= 1)
end)

print(string.format("Memory and learning domain checks: %d passed, %d failed. Native gameplay remains unverified.", passed, failed))
assert(failed == 0, tostring(failed) .. " memory/learning domain checks failed")
