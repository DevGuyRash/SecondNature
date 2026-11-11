local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Memory = require "KnoxAtlas/Memory"
local Json = require "KnoxAtlas/Json"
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

local function sample(id, visit, hours, counts, extra)
    local value = {visible=true, scopeId="private-fixture-world", locator={id=id, x=100, y=200, z=0,
        objectIndex=1, containerIndex=0, objectType="crate", sprite="fixture-crate", generation="one"},
        identityQuality="verified", origin="natural", containerKind="fixture", containerClass="crate",
        buildingId="B", gameHours=hours, sessionMs=hours * 3600000, sessionId="fixture-session",
        inspectionId=visit, sync="verified", settled=true, counts=counts, countSemanticsVerified=true}
    for name, item in pairs(extra or {}) do value[name] = item end
    return Fixture.fullSample(value)
end

local function properties(memory, id)
    for _, record in ipairs(memory:records()) do
        if record.kind == "memory_container" and record.properties.memoryId == id then return record.properties end
    end
    error("Container history was lost")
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

local function readyReferences(state,id)
    local ready,retained=0,0
    for _,reference in pairs(state.containers[id].forecasts) do
        local stored=assert(state.learning.forecasts[reference.id],"every retained reference joins a real forecast")
        assert(stored.id==reference.id and stored.baselineId==reference.baselineId)
        retained=retained+1
        if reference.applicability~="historical" and not stored.evaluated then ready=ready+1 end
    end
    assert(retained<=5,"one container retains at most five historical or ready IDs")
    return ready,retained
end

local function restoredHistory(memory,before,id)
    local after=memory:serialize()
    local ready,retained=readyReferences(after,id)
    equal(ready,0,"restoration retires every ready reference")
    equal(retained,5,"the five original IDs remain historical")
    for bucket,originalReference in pairs(before.containers[id].forecasts) do
        local original=assert(before.learning.forecasts[originalReference.id])
        local forecast,stored,reference=resolvedForecast(memory,after,id,bucket)
        equal(reference.id,originalReference.id)
        equal(reference.baselineId,originalReference.baselineId)
        equal(reference.applicability,"historical")
        equal(reference.inactiveReason,"restoration_ended_native_continuity")
        equal(Json.encode(stored.public),Json.encode(original.public),"restoration preserves the original public payload")
        equal(forecast.status,"unknown")
        equal(forecast.historicalStatus,original.public.status)
        equal(forecast.applicability,"historical")
        equal(forecast.inactiveReason,"restoration_ended_native_continuity")
        equal(forecast.probability,nil)
        equal(forecast.historicalProbability,original.public.probability)
        equal(stored.evaluated,true,"every restored retained forecast is terminal")
        equal(Json.encode(forecast.evaluation),Json.encode(stored.evaluation),"public history exposes the real terminal receipt")
        if original.evaluated then
            equal(Json.encode(stored.evaluation),Json.encode(original.evaluation),"completed receipts remain unchanged")
        else
            equal(stored.evaluation.status,"expired")
            equal(stored.evaluation.reason,"restoration_ended_native_continuity")
        end
    end
    return after
end

local function stock(memory, item)
    local count = 0
    for _, record in ipairs(memory:records()) do
        if record.kind == "remembered_item" and record.properties.itemId == item then count = count + record.properties.count end
    end
    return count
end

local function noItems(memory)
    for _, record in ipairs(memory:records()) do assert(record.kind ~= "remembered_item", "An item identity remained visible") end
end

local function noPrivateItemIds(value)
    local encoded = Json.encode(value)
    assert(not encoded:find("SecretModule", 1, true), "An item identity remained in retained data")
end

local function empty(values)
    for _ in pairs(values) do return false end
    return true
end

test("Disabled item details preserve inspection, direct emptiness, age and manual notes", function()
    local memory = Memory.new(nil, {itemDetail=false})
    local first = memory:accept(sample("private-crate", "first", 1, {["SecretModule.Tool"]=3},
        {instanceIdsVerified=true, instanceIds={"SecretModule.Instance"},
            transformations={{from="SecretModule.Old", to="SecretModule.New"}}}))
    assert(first.changed)
    assert(memory:annotate(first.containerId, {note="Keep this private note", bookmark=true}))
    assert(memory:setManual(first.containerId, true))
    local record = properties(memory, first.containerId)
    equal(record.inspected, true); equal(record.observedEmpty, false)
    equal(record.contentsRemembered, false); equal(record.lastGameHours, 1)
    equal(record.manualComplete, true); equal(record.note, "Keep this private note")
    noItems(memory); noPrivateItemIds(memory:serialize()); noPrivateItemIds(memory:records())
    local nextVisit = memory:accept(sample("private-crate", "second", 13, {}))
    equal(nextVisit.interval, nil)
    equal(properties(memory, first.containerId).observedEmpty, true)
    local restored = Memory.new(memory:serialize())
    equal(properties(restored, first.containerId).observedEmpty, true)
    equal(properties(restored, first.containerId).note, "Keep this private note")
    equal(properties(restored, first.containerId).manualComplete, true)
    equal(restored:serialize().options.itemDetail, false)
    noItems(restored); noPrivateItemIds(restored:serialize())
end)

test("Turning detail retention off removes previous snapshot and change identities", function()
    local memory = Memory.new()
    local first = Fixture.accept(memory, sample("transition", "first", 1, {["SecretModule.Tool"]=2}))
    assert(memory:transfer({id="take-one", confirmed=true, containerId=first.containerId,
        deltas={["SecretModule.Tool"]=-1}, gameHours=2, sessionMs=7200000}).changed)
    Fixture.accept(memory, sample("transition", "second", 13, {["SecretModule.Tool"]=1, ["SecretModule.Food"]=1}))
    assert(memory:configure({itemDetail=false}))
    noItems(memory); noPrivateItemIds(memory:serialize()); noPrivateItemIds(memory:records())
    local hidden = Fixture.accept(memory, sample("transition", "third", 25, {["SecretModule.Tool"]=4}))
    equal(hidden.interval, nil)
    assert(memory:configure({itemDetail=true}))
    local restoredDetail = Fixture.accept(memory, sample("transition", "fourth", 37, {A=1}))
    equal(restoredDetail.interval, nil, "Discarded counts cannot become an empty learning baseline")
    local nextVisit = Fixture.accept(memory, sample("transition", "fifth", 49, {A=2}))
    equal(nextVisit.interval.added, 1); equal(nextVisit.interval.removed, 0)
    equal(nextVisit.interval.learning.accepted, true)
    equal(stock(memory, "A"), 2)
end)

test("Missing counts stay unknown and never create phantom items or empty containers", function()
    local memory = Memory.new()
    local first = memory:accept(sample("missing", "first", 1, nil))
    assert(first.changed)
    local record = properties(memory, first.containerId)
    equal(record.inspected, true); equal(record.observedEmpty, nil)
    equal(record.contentsRemembered, false); equal(record.retention, "not_retained")
    noItems(memory)
    local directEmpty = memory:accept(sample("missing", "second", 13, nil, {directCount=0}))
    equal(directEmpty.interval, nil)
    equal(properties(memory, first.containerId).observedEmpty, true)
    memory:accept(sample("missing", "third", 25, nil, {directCount=2}))
    equal(properties(memory, first.containerId).observedEmpty, false)
    local detailed = memory:accept(sample("missing", "fourth", 37, {A=1}))
    equal(detailed.interval, nil)
    equal(stock(memory, "A"), 1)
end)

test("Hidden pending snapshots cannot retain item identities or claim inspection", function()
    local memory = Memory.new(nil, {itemDetail=false})
    local pending = memory:accept(sample("pending", "first", 1, {["SecretModule.Tool"]=1}, {sync="incomplete"}))
    equal(pending.changed, false)
    equal(memory:summary().inspectedKnownContainers, 0)
    equal(properties(memory, pending.containerId).ruleStatus, nil)
    noPrivateItemIds(memory:serialize())
    local unsettled = memory:accept(sample("pending", "first", 1, {}, {pendingTransfers=1}))
    equal(unsettled.changed, false)
    equal(memory:summary().observedEmptyKnownContainers, 0)
    noPrivateItemIds(memory:serialize())
end)

test("Disabled observation logging keeps the latest useful baseline without a change journal", function()
    local memory = Memory.new()
    local first = memory:accept(sample("unlogged", "first", 1, {A=3}))
    memory:accept(sample("unlogged", "second", 13, {A=4}))
    assert(memory:configure({observationLog=false}))
    local transfer = memory:transfer({id="unlogged-take", confirmed=true, containerId=first.containerId,
        deltas={A=-1}, beforeCounts={A=4}, afterCounts={A=3}, gameHours=14, sessionMs=50400000})
    assert(transfer.changed)
    equal(stock(memory, "A"), 3)
    equal(memory:transfer({id="unlogged-take", confirmed=true, containerId=first.containerId, deltas={A=-1}}).changed, false)
    local revisit = memory:accept(sample("unlogged", "third", 26, {A=3}))
    equal(revisit.interval.added, 0); equal(revisit.interval.removed, 0)
    local saved = memory:serialize().containers[first.containerId]
    assert(empty(saved.journal)); assert(empty(saved.changes))
    assert(empty(saved.baseline.ownTransfers)); assert(empty(saved.pre.ownTransfers))
    equal(properties(memory, first.containerId).lastChange, nil)
    local restored = Memory.new(memory:serialize())
    equal(stock(restored, "A"), 3)
    equal(restored:serialize().options.observationLog, false)
end)

test("Disabling private learning removes aggregates and preserves user annotations", function()
    local memory = Memory.new()
    local first = memory:accept(sample("no-learning", "first", 1, {A=1}))
    memory:accept(sample("no-learning", "second", 13, {A=2}))
    assert(memory:serialize().learning)
    assert(memory:annotate(first.containerId, {note="User-authored annotation", bookmark=true, reminderGameHours=80}))
    assert(memory:configure({learning=false}))
    local revisit = memory:accept(sample("no-learning", "third", 25, {A=3}))
    equal(revisit.interval.learning.accepted, false)
    equal(revisit.interval.learning.reason, "learning_disabled")
    equal(memory:serialize().learning, nil)
    equal(memory:summary().learning.status, "disabled")
    equal(properties(memory, first.containerId).note, "User-authored annotation")
    assert(empty(properties(memory, first.containerId).forecasts))
    equal(memory:serialize().containers[first.containerId].reminderGameHours, 80)
end)

test("Inference off keeps prior aggregates inactive while verified rules remain visible", function()
    local memory = Memory.new()
    local first = memory:accept(sample("no-inference", "first", 1, {A=1}))
    memory:accept(sample("no-inference", "second", 13, {A=2}))
    local revision = memory:serialize().learning.revision
    assert(memory:configure({inference=false}))
    local rules = {properties={intervalHours={value=12, source="verified_session_property", verified=true}},
        schedule={verified=true, family="periodic", timeBasis="game_hours", phaseHours=0}}
    local revisit = memory:accept(sample("no-inference", "third", 25, {A=3}), rules)
    equal(revisit.interval.learning.reason, "inference_disabled")
    equal(memory:serialize().learning.revision, revision)
    assert(empty(revisit.forecasts)); assert(empty(properties(memory, first.containerId).forecasts))
    equal(properties(memory, first.containerId).ruleStatus.firstPossibleGameHours, 36)
    equal(properties(memory, first.containerId).ruleStatus.currentContents, "unverified")
    local restored = Memory.new(memory:serialize())
    equal(restored:serialize().options.inference, false)
    equal(restored:serialize().learning.revision, revision)
end)

test("Configured dwell requires the full deliberate inspection interval", function()
    local memory = Memory.new()
    local rules = {memoryOptions={dwellMs=1000}}
    local first = memory:accept(sample("dwell", "first", 1, {A=1}, {sessionMs=0}), rules)
    equal(first.inspection, "inspection_dwell_pending")
    equal(memory:summary().inspectedKnownContainers, 0)
    equal(memory:accept(sample("dwell", "first", 1, {A=1}, {sessionMs=999}), rules).changed, false)
    local complete = memory:accept(sample("dwell", "first", 1, {A=1}, {sessionMs=1000}), rules)
    equal(complete.changed, true); equal(stock(memory, "A"), 1)
end)

test("A measured native inspection start avoids charging dwell twice", function()
    local memory = Memory.new(nil, {dwellMs=1000})
    local complete = memory:accept(sample("native-dwell", "first", 1, {A=1},
        {sessionMs=1000, inspectionStartedSessionMs=0}))
    equal(complete.changed, true); equal(stock(memory, "A"), 1)
    local future = Memory.new(nil, {dwellMs=1000})
    local pending = future:accept(sample("future-dwell", "first", 1, {},
        {sessionMs=1000, inspectionStartedSessionMs=2000}))
    equal(pending.changed, false)
    equal(future:summary().observedEmptyKnownContainers, 0)
end)

test("Container switches use known native kinds without asserting natural origin", function()
    for _, entry in ipairs({{"fixture", "includeNatural"}, {"vehicle", "includeVehicles"},
        {"corpse", "includeCorpses"}, {"bag", "includeBags"}}) do
        local options = {includeNatural=true, includeVehicles=true, includeCorpses=true, includeBags=true}
        options[entry[2]] = false
        local memory = Memory.new(nil, options)
        local skipped = memory:accept(sample(entry[1], "first", 1, {A=1}, {origin="unknown", containerKind=entry[1]}))
        equal(skipped.changed, false); equal(skipped.diagnostics[1], "container_type_disabled")
        equal(memory:summary().knownContainers, 0)
        assert(memory:configure({[entry[2]]=true}))
        local accepted = memory:accept(sample(entry[1], "first", 1, {A=1}, {origin="unknown", containerKind=entry[1]}))
        equal(accepted.changed, true); equal(properties(memory, accepted.containerId).origin, "unknown")
    end
    local memory = Memory.new(nil, {includeNatural=false, includeBags=false})
    local floor = memory:accept(sample("floor", "first", 1, {A=1}, {origin="unknown", containerKind="floor"}))
    assert(floor.changed); equal(properties(memory, floor.containerId).origin, "unknown")
end)

test("Own-storage annotation suppresses learning without removing remembered stock or notes", function()
    local memory = Memory.new()
    local first = Fixture.accept(memory, sample("own-storage", "first", 1, {A=1}))
    assert(memory:annotate(first.containerId, {ownStorage=true, note="My labelled storage"}))
    local revisit = Fixture.accept(memory, sample("own-storage", "second", 13, {A=2}))
    equal(revisit.interval.learning.accepted, false)
    equal(revisit.interval.classification, "new_contents_observed_cause_uncertain")
    equal(stock(memory, "A"), 2)
    equal(properties(memory, first.containerId).note, "My labelled storage")
    equal(properties(memory, first.containerId).ownStorage, true)
    assert(empty(revisit.forecasts))
    assert(memory:configure({excludeOwnStorage=false}))
    local enabled = Fixture.accept(memory, sample("own-storage", "third", 25, {A=3}))
    equal(enabled.interval.learning.accepted, true)
    equal(enabled.interval.learning.mechanism, "cause_uncertain")
end)

test("Balanced sensitivity changes compatible groups and never removes interference uncertainty", function()
    local strict, balanced = Memory.new(), Memory.new(nil, {contamination="balanced"})
    Fixture.accept(strict, sample("strict", "first", 1, {A=1}))
    Fixture.accept(balanced, sample("balanced", "first", 1, {A=1}))
    local a = Fixture.accept(strict, sample("strict", "second", 13, {A=2}))
    local b = Fixture.accept(balanced, sample("balanced", "second", 13, {A=2}))
    assert(a.interval.learning.groupKey ~= b.interval.learning.groupKey)
    equal(b.interval.contaminationContext, "balanced_cause_uncertain")
    local interference = Fixture.accept(balanced, sample("balanced", "third", 25, {A=3}, {contamination={"other_player_action"}}))
    equal(interference.interval.learning.accepted, false)
    equal(interference.interval.classification, "new_contents_observed_cause_uncertain")
    equal(interference.interval.contamination[1], "other_player_action")
    equal(interference.interval.learning.reason, "contaminated_or_unverified_interval")
end)

test("Mechanics hypotheses honor the configured bound and preserve residual uncertainty", function()
    local memory = Memory.new(nil, {maxHypotheses=16})
    local rules = {hypotheses={}}
    for index=1, 20 do rules.hypotheses[index] = {id="candidate-" .. index, threshold=index} end
    Fixture.accept(memory, sample("bounded", "first", 1, {A=1}), rules)
    Fixture.accept(memory, sample("bounded", "second", 13, {A=2}), rules)
    local mechanics = memory:summary().learning.mechanics
    equal(#mechanics.hypotheses, 16); equal(mechanics.boundaryReached, true)
    equal(mechanics.scoreMeaning, "tempered_support_not_probability")
    assert(mechanics.residualLogSupport ~= nil)
    assert(memory:configure({maxHypotheses=8}))
    equal(#memory:summary().learning.mechanics.hypotheses, 8)
    memory:configure({maxHypotheses=1000})
    equal(memory:serialize().options.maxHypotheses, 128)
end)

test("Observation expiry uses 24 game hours and bounded work while preserving annotations", function()
    local memory = Memory.new(nil, {retentionDays=1, inference=false})
    local ids = {}
    for index=1, 3 do
        local value = sample("expiry-" .. index, "first", 0, {A=1})
        value.locator.x = 100 + index
        ids[index] = memory:accept(value).containerId
    end
    memory:annotate(ids[1], {note="Protected after expiry", bookmark=true})
    memory:setManual(ids[1], true)
    equal(memory:maintain({gameHours=23.99}, 1).processed, 1)
    equal(stock(memory, "A"), 3)
    for _=1, 3 do equal(memory:maintain({gameHours=24}, 1).processed, 1) end
    equal(stock(memory, "A"), 0)
    local record = properties(memory, ids[1])
    equal(record.retention, "not_retained"); equal(record.observedEmpty, nil)
    equal(record.inspected, true); equal(record.manualComplete, true)
    equal(record.note, "Protected after expiry"); equal(record.bookmark, true)
    equal(record.lastGameHours, 0)
    equal(memory:summary().retention.timeBasis, "game_days_24_game_hours")
    local restored = Memory.new(memory:serialize())
    equal(properties(restored, ids[1]).note, "Protected after expiry")
    equal(properties(restored, ids[1]).observedEmpty, nil)
end)

test("Delayed maintenance cannot train against an expired observation", function()
    local memory = Memory.new(nil, {retentionDays=1})
    local first = memory:accept(sample("late-expiry", "first", 0, {A=1}))
    memory:annotate(first.containerId, {note="Do not discard"})
    local revisit = memory:accept(sample("late-expiry", "second", 24, {A=4}))
    equal(revisit.interval, nil)
    equal(stock(memory, "A"), 4)
    equal(properties(memory, first.containerId).note, "Do not discard")
end)

test("Aggregate lifetime retires the model generation without losing observations or notes", function()
    local memory = Memory.new(nil, {retentionDays=10, aggregateDays=1})
    local first = Fixture.accept(memory, sample("aggregate", "first", 0, {A=1}))
    memory:annotate(first.containerId, {note="Keep beyond model expiry"})
    Fixture.accept(memory, sample("aggregate", "second", 12, {A=2}))
    equal(memory:summary().learning.revision, 1)
    local priorForecasts = properties(memory, first.containerId).forecasts
    assert(not empty(priorForecasts), "the expiry check starts with retained forecast references")
    memory:maintain({gameHours=24}, 1)
    equal(memory:serialize().learning, nil)
    local historical = properties(memory, first.containerId).forecasts
    for bucket, forecast in pairs(priorForecasts) do
        equal(historical[bucket].id, forecast.id)
        equal(historical[bucket].status, "not_retained")
        equal(historical[bucket].applicability, "historical")
        equal(historical[bucket].probability, nil)
    end
    equal(stock(memory, "A"), 2)
    equal(properties(memory, first.containerId).note, "Keep beyond model expiry")
    equal(memory:summary().retention.aggregateExpiryReason, "aggregate_game_day_lifetime")
    local nextGeneration = Fixture.accept(memory, sample("aggregate", "third", 36, {A=3}))
    equal(nextGeneration.interval.learning.accepted, true)
    equal(memory:summary().learning.revision, 1)
end)

test("Reminder visibility does not erase the user's saved reminder", function()
    local memory = Memory.new()
    local first = memory:accept(sample("reminder", "first", 1, {}))
    memory:annotate(first.containerId, {reminderGameHours=48})
    equal(properties(memory, first.containerId).reminderGameHours, nil)
    assert(memory:configure({reminders=true}))
    equal(properties(memory, first.containerId).reminderGameHours, 48)
    assert(memory:configure({reminders=false}))
    equal(properties(memory, first.containerId).reminderGameHours, nil)
    equal(memory:serialize().containers[first.containerId].reminderGameHours, 48)
end)

test("Settings validation is atomic and scoped memory never accepts another world's stock", function()
    local memory = Memory.new()
    local first = memory:accept(sample("scope", "first", 1, {A=1}))
    local changed, reason = memory:configure({itemDetail=false, retentionDays="yesterday"})
    equal(changed, false); assert(reason)
    equal(stock(memory, "A"), 1)
    local other = memory:accept(sample("foreign", "first", 1, {B=3}, {scopeId="another-world"}))
    equal(other.changed, false); equal(stock(memory, "B"), 0)
    equal(memory:maintain({scopeId="another-world", gameHours=9999}, 32).changed, false)
    equal(properties(memory, first.containerId).contentsRemembered, true)
end)

test("Observation byte pressure discards oldest detail and preserves inspected summaries and private choices", function()
    local memory = Memory.new(nil, {inference=false})
    local first = memory:accept(sample("budget-first", "first", 1, {A=3}))
    memory:annotate(first.containerId, {note="Keep despite detail eviction", bookmark=true, reminderGameHours=90})
    memory:setManual(first.containerId, true)
    local firstBytes = memory:summary().storage.observationBytes
    assert(firstBytes > 0)
    assert(memory:configure({observationMiB=(firstBytes + 256) / 1048576}))
    local second = memory:accept(sample("budget-second", "first", 2, {A=2},
        {locator={id="budget-second", x=101, y=200, z=0}}))
    local storage = memory:summary().storage
    assert(storage.observationBytes <= storage.observationBudgetBytes)
    equal(stock(memory, "A"), 2)
    local old = properties(memory, first.containerId)
    equal(old.inspected, true); equal(old.observedEmpty, nil); equal(old.detailRetention, "detail_budget")
    equal(old.note, "Keep despite detail eviction"); equal(old.bookmark, true); equal(old.manualComplete, true)
    equal(memory:serialize().containers[first.containerId].reminderGameHours, 90)
    equal(properties(memory, second.containerId).contentsRemembered, true)
    local restored = Memory.new(memory:serialize())
    equal(stock(restored, "A"), 2); equal(properties(restored, first.containerId).observedEmpty, nil)
    assert(restored:summary().storage.observationBytes <= storage.observationBudgetBytes)
    local revisit = restored:accept(sample("budget-first", "second", 13, {A=4}))
    equal(revisit.interval, nil, "Evicted contents cannot train as an empty baseline")
end)

test("A snapshot larger than its budget cannot evict protected annotations or claim emptiness", function()
    local memory = Memory.new(nil, {inference=false})
    local counts = {}
    for index=1, 2048 do counts[string.rep("x", 504) .. string.format("%08d", index)] = 1 end
    assert(#Json.encode(counts) > 1048576, "The bounded count map alone exceeds one MiB")
    local first = memory:accept(sample("zero-budget", "first", 1, counts))
    assert(first.changed)
    memory:annotate(first.containerId, {note="Protected with no detail budget"})
    local retained = memory:serialize().containers[first.containerId]
    assert(#Json.encode({baseline=retained.baseline,pre=retained.pre,lastFingerprint=retained.lastFingerprint}, {maxString=2097152}) > 4 * 1048576,
        "The retained serialized observation exceeds the supported detail minimum")
    assert(memory:configure({observationMiB=4}))
    noItems(memory)
    equal(properties(memory, first.containerId).inspected, true)
    equal(properties(memory, first.containerId).observedEmpty, nil)
    assert(memory:summary().storage.observationBytes <= 4 * 1048576)
    equal(properties(memory, first.containerId).detailRetention, "detail_budget")
    assert(memory:summary().retention.evictedDetails > 0)
    equal(properties(Memory.new(memory:serialize()), first.containerId).note, "Protected with no detail budget")
end)

test("Configured aggregate bytes retire predictions without discarding observed stock or annotations", function()
    local memory = Memory.new()
    local first = Fixture.accept(memory, sample("aggregate-budget", "first", 1, {A=2},
        {definitionSignature=string.rep("definition-", 5000)}))
    memory:annotate(first.containerId, {note="Survive model pressure"})
    assert(memory:summary().storage.aggregateBytes > 0)
    assert(memory:summary().storage.aggregateBytes > 2 * 1048576, "The bounded definition payload exceeds the supported aggregate minimum")
    assert(memory:configure({aggregateMiB=2}))
    equal(memory:serialize().learning, nil)
    assert(memory:summary().storage.aggregateBytes <= 2 * 1048576)
    equal(memory:serialize().revisitLineages.suspended, true)
    equal(memory:serialize().revisitLineages.reason, "aggregate_budget_cannot_retain_physical_ledger")
    equal(memory:summary().retention.evictedAggregateGenerations, 1)
    equal(memory:summary().retention.aggregateExpiryReason, "aggregate_data_byte_budget")
    assert(empty(properties(memory, first.containerId).forecasts))
    equal(stock(memory, "A"), 2)
    equal(properties(memory, first.containerId).note, "Survive model pressure")
    Fixture.accept(memory, sample("aggregate-budget", "second", 13, {A=3},
        {definitionSignature=string.rep("definition-", 5000)}))
    equal(memory:serialize().revisitLineages.suspended, true)
    equal(memory:serialize().learning, nil)
    equal(stock(memory, "A"), 3)
    equal(memory:summary().storage.accounting, "conservative_serialized_data_byte_bound_not_jvm_heap")
end)

test("Data-byte accounting bounds actual serialized disposable observation and aggregate payloads", function()
    local memory = Memory.new()
    local observed = memory:accept(sample("byte-accounting", "first", 1, {["Fixture.Quote\\\"雪"]=1, B=3}))
    local saved = memory:serialize()
    local record = saved.containers[observed.containerId]
    local actualDetail = Json.encode({baseline=record.baseline, pre=record.pre, journal=record.journal,
        changes=record.changes, lastFingerprint=record.lastFingerprint})
    local actualAggregate = Json.encode({learning=saved.learning, forecasts=record.forecasts})
    local storage = memory:summary().storage
    assert(storage.observationBytes >= #actualDetail)
    assert(storage.aggregateBytes >= #actualAggregate)
end)

test("Direct-property preference stops rule use immediately and preserves observation history", function()
    local memory = Memory.new()
    local rules = {signature="verified-rules", properties={intervalHours={value=12, source="verified_session_property", verified=true}},
        schedule={verified=true, family="periodic", timeBasis="game_hours", phaseHours=0}}
    local first = memory:accept(sample("direct-toggle", "first", 1, {A=1}), rules)
    equal(properties(memory, first.containerId).ruleStatus.firstPossibleGameHours, 12)
    assert(memory:configure({directProperties=false}))
    equal(properties(memory, first.containerId).ruleStatus.status, "disabled")
    local nextVisit = memory:accept(sample("direct-toggle", "second", 13, {A=2}), rules)
    equal(nextVisit.interval.learning.accepted, false, "Changing rule-use policy starts a new comparison generation")
    for _, forecast in pairs(nextVisit.forecasts) do equal(forecast.ruleStatus.firstPossibleGameHours, nil) end
    local serialized = memory:serialize()
    equal(serialized.learning.mechanics.properties, nil)
    equal(stock(memory, "A"), 2)
    local restored = Memory.new(serialized)
    equal(restored:serialize().options.directProperties, false)
    equal(properties(restored, first.containerId).ruleStatus.status, "disabled")
end)

test("Qualitative display hides saved percentages and percent preference cannot manufacture one", function()
    local memory = Fixture.calibratedMemory()
    local first = Fixture.accept(memory, sample("display", "first", 625, {A=1}))
    assert(memory:annotate(first.containerId, {note="Preserve display history"}))
    local saved = memory:serialize()
    local readyBefore,retainedBefore=readyReferences(saved,first.containerId)
    equal(readyBefore,5,"five real ready forecasts existed before restoration")
    equal(retainedBefore,5)
    local qualitative = Memory.new(saved)
    restoredHistory(qualitative,saved,first.containerId)
    equal(properties(qualitative, first.containerId).note, "Preserve display history")
    Fixture.accept(qualitative, sample("display", "after-restoration", 626, {A=1}))
    local qualitativeCount = 0
    for _, forecast in pairs(properties(qualitative, first.containerId).forecasts) do
        qualitativeCount = qualitativeCount + 1
        equal(forecast.probability, nil)
    end
    equal(qualitativeCount, 5)
    saved.options.estimateDisplay = "validated_percent"
    local approved = Memory.new(saved)
    restoredHistory(approved,saved,first.containerId)
    equal(properties(approved, first.containerId).note, "Preserve display history")
    Fixture.accept(approved, sample("display", "after-restoration", 626, {A=1}))
    local approvedCount = 0
    local numericalCount = 0
    local expectedPercentages = {["6_24h"]=0.5}
    for bucket, forecast in pairs(properties(approved, first.containerId).forecasts) do
        approvedCount = approvedCount + 1
        equal(forecast.probability, expectedPercentages[bucket])
        if forecast.probability then numericalCount = numericalCount + 1 end
    end
    equal(approvedCount, 5)
    equal(numericalCount, 1)
    local sparse = Memory.new(nil, {estimateDisplay="validated_percent"})
    local fresh = sparse:accept(sample("sparse-display", "first", 1, {A=1}))
    local sparseCount = 0
    for _, forecast in pairs(fresh.forecasts) do sparseCount = sparseCount + 1; equal(forecast.probability, nil) end
    equal(sparseCount, 5)
    local changed, reason = sparse:configure({estimateDisplay="always_percent", itemDetail=false})
    equal(changed, false); equal(reason, "invalid_memory_option_estimateDisplay")
    equal(stock(sparse, "A"), 1)
end)

test("Reminder delivery obeys due time, bounded scans, persisted spacing and scope", function()
    local memory = Memory.new(nil, {reminders=true, notificationHours=12})
    local first = memory:accept(sample("spaced-reminder", "first", 1, {}))
    memory:annotate(first.containerId, {note="Revisit this cupboard", reminderGameHours=48})
    equal(#memory:dueReminders({gameHours=47.99}, 1).notifications, 0)
    local due = memory:dueReminders({gameHours=48}, 1)
    equal(due.changed, true); equal(due.processed, 1); equal(#due.notifications, 1)
    equal(due.notifications[1].memoryId, first.containerId)
    equal(due.notifications[1].meaning, "revisit_reminder_not_verified_contents")
    equal(due.notifications[1].dueGameHours, 48); equal(due.notifications[1].notifiedGameHours, 48)
    equal(#memory:dueReminders({gameHours=48}, 1).notifications, 0)
    local restored = Memory.new(memory:serialize())
    equal(#restored:dueReminders({gameHours=59.99}, 1).notifications, 0)
    equal(#restored:dueReminders({scopeId="foreign-world", gameHours=60}, 1).notifications, 0)
    equal(#restored:dueReminders({gameHours=60}, 1).notifications, 1)
    equal(#restored:dueReminders({gameHours=20}, 1).notifications, 0, "Clock rollback cannot bypass spacing")
    restored:configure({reminders=false})
    equal(restored:dueReminders({gameHours=100}, 1).processed, 0)
    equal(restored:serialize().containers[first.containerId].reminderGameHours, 48)
    restored:configure({reminders=true})
    restored:annotate(first.containerId, {reminderGameHours=99})
    equal(#restored:dueReminders({gameHours=100}, 1).notifications, 1, "An edited schedule starts fresh notification history")
    restored:annotate(first.containerId, {reminderGameHours=false})
    equal(#restored:dueReminders({gameHours=200}, 1).notifications, 0)
end)

test("Reminder scans include visits and respect excluded containers and verified first opportunities", function()
    local memory = Memory.new(nil, {reminders=true})
    local rules = {properties={intervalHours={value=12, source="verified_session_property", verified=true}},
        schedule={verified=true, family="periodic", timeBasis="game_hours", phaseHours=0}}
    local first = memory:accept(sample("window-reminder", "first", 1, {}), rules)
    memory:annotate(first.containerId, {reminderGameHours=2})
    equal(#memory:dueReminders({gameHours=2}, 1).notifications, 0)
    local due = memory:dueReminders({gameHours=12}, 1)
    equal(due.notifications[1].scheduledGameHours, 2); equal(due.notifications[1].dueGameHours, 12)
    memory:exclude(first.containerId, true)
    local visit = memory:observeVisit({x=10, y=10}, {gameHours=12})
    memory:annotate(visit.visitId, {reminderGameHours=12})
    local a = memory:dueReminders({gameHours=24}, 1)
    local b = memory:dueReminders({gameHours=24}, 1)
    equal(a.processed, 1); equal(b.processed, 1)
    equal(#a.notifications + #b.notifications, 1)
    equal((a.notifications[1] or b.notifications[1]).memoryId, visit.visitId)
    equal(memory:dueReminders({gameHours=24}, 0).reason, "invalid_reminder_clock_or_budget")
end)

print(string.format("Memory preference checks: %d passed, %d failed.", passed, failed))
assert(failed == 0, tostring(failed) .. " memory preference checks failed")
