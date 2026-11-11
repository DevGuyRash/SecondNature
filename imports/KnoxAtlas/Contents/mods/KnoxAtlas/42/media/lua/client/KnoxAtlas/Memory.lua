local Tables=require "KnoxAtlas/Tables"
local Learning = require "KnoxAtlas/Learning"

local Memory = {}
Memory.__index = Memory

local MAX_CONTAINERS = 2048
local MAX_VISITS = 2048
local MAX_ITEMS = 2048
local MAX_JOURNAL = 8
local MAX_QUARANTINE = 64
local MAX_ACTIONS = 256
local MAX_TOMBSTONES = 512
local MAX_RETAINED_ITEM_TYPES = 16384
local MAX_CHANGE_TYPES = 16
local MAX_EXACT_FORECAST_SEQUENCE = 9007199254740992
local MIB = 1048576
local EMPTY = {}
local FORECAST_BUCKETS = {["0_6h"]=true, ["6_24h"]=true, ["24_72h"]=true, ["72_168h"]=true, ["168h_plus"]=true}
local FORECAST_REASONS = {baseline_invalidated=true, rules_generation_changed=true, model_policy_changed=true,
    restoration_ended_native_continuity=true, first_attempt_consumed=true, first_attempt_terminal=true,
    fresh_baseline_admitted=true, settings_changed=true, known_own_action=true, same_open_selection_changed=true,
    model_generation_retired=true, physical_lineage_suspended=true, unresolved_own_action=true,
    container_excluded_or_quarantined=true, inference_or_learning_disabled=true, container_type_excluded=true,
    incompatible_scope_or_rules=true, input_snapshot_changed=true, historical_forecast=true,
    forecast_already_evaluated=true, character_context_changed_or_unverified=true, game_clock_discontinuity=true,
    shutdown=true, own_storage_changed=true, container_excluded=true, container_capacity=true,
    detail_capacity=true, aggregate_capacity=true, explicit_private_learning_reset=true}
local MODEL_POLICY_OPTIONS = {"directProperties", "contamination", "dwellMs", "includeNatural",
    "includeVehicles", "includeCorpses", "includeBags", "excludeOwnStorage"}

local function forecastReason(reason)
    return FORECAST_REASONS[reason] and reason or "baseline_invalidated"
end

local function historicalReferences(forecasts, reason)
    local references = {}
    for bucket, reference in pairs(forecasts or EMPTY) do
        references[bucket] = {id=reference.id, baselineId=reference.baselineId, applicability="historical",
            inactiveReason=reference.inactiveReason or forecastReason(reason)}
    end
    return references
end
local OBSERVATION_FIELDS = {"selectionPolicy","runtimeLane", "definitionSignature","containerKind", "claimed", "constructed", "sessionId", "worldClockGeneration", "countSource", "runtimeMode"}
local DEFAULT_OPTIONS = {itemDetail=true, observationLog=true, learning=true, inference=true,
    retentionDays=90, aggregateDays=365, dwellMs=0, reminders=false, includeNatural=true,
    includeVehicles=true, includeCorpses=false, includeBags=false, excludeOwnStorage=true,
    contamination="strict", maxHypotheses=128, observationMiB=32, aggregateMiB=16,
    directProperties=true, estimateDisplay="qualitative", notificationHours=12}

local function finite(value)
    return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for name, item in pairs(value) do result[name] = copy(item) end
    return result
end

local function dataBytes(value, limit, cache, nextCache)
    local kind = type(value)
    if kind == "string" then return #value * 6 + 2 end
    if kind == "number" then return 32 end
    if kind == "boolean" then return 5 end
    if kind ~= "table" then return 4 end
    if cache and cache[value] then
        nextCache[value] = cache[value]
        return cache[value]
    end
    local bytes = 2
    for key, item in pairs(value) do
        bytes = bytes + #tostring(key) * 6 + 4 + dataBytes(item, limit - bytes, cache, nextCache)
        if bytes > limit then return bytes end
    end
    if nextCache then nextCache[value] = bytes end
    return bytes
end

local function detailBytes(record, limit)
    local bytes = 0
    for _, name in ipairs({"baseline", "pre", "pending", "journal", "changes", "lastFingerprint", "instanceIds", "detectionBaseline", "detectionOwnExpected"}) do
        local value = record[name]
        if value ~= nil and (type(value) ~= "table" or Tables.any(value)) then
            bytes = bytes + #name * 6 + 4 + dataBytes(value, limit - bytes)
            if bytes > limit then return bytes end
        end
    end
    return bytes
end

local function displayedForecasts(forecasts, options)
    local result = copy(forecasts or {})
    if options.estimateDisplay == "qualitative" then
        for _, forecast in pairs(result) do forecast.probability = nil end
    end
    return result
end

local function effectiveRules(rules, options)
    if options.directProperties then return rules end
    local result = {}
    for name, value in pairs(rules) do result[name] = value end
    result.properties, result.schedule, result.locationEligibility = nil, nil, nil
    result.strictPredicateVerified, result.comparator = nil, nil
    result.eligibilityEvidence = "unknown"
    result.signature = (rules.signature or rules.rulesSignature or "unknown") .. "|direct-properties-disabled"
    return result
end

local function append(list, value, maximum)
    list[#list + 1] = value
    if #list > maximum then return table.remove(list, 1) end
end

local function join(parts)
    local values = {}
    for index, part in ipairs(parts) do
        local value = tostring(part)
        values[index] = #value .. ":" .. value
    end
    return table.concat(values, "|")
end

local function pointOf(locator)
    if not finite(locator.x) or not finite(locator.y) or not finite(locator.z or 0) then return nil end
    return {x=locator.x, y=locator.y, z=locator.z or 0, mapId=locator.mapId or "world"}
end

local function slotKey(scopeId, locator)
    local point = pointOf(locator)
    if not point then return nil end
    return join({scopeId, point.mapId, point.x, point.y, point.z, locator.objectIndex or "unknown",
        locator.containerIndex or "unknown"})
end

local function identityKey(scopeId, locator, quality, origin)
    if locator.id and quality == "verified" then return join({scopeId, "stable", locator.id}) end
    local slot = slotKey(scopeId, locator)
    if not slot or not locator.objectType or not locator.sprite then return nil end
    return join({slot, locator.objectType, locator.sprite, locator.generation or "unknown",
        locator.replacementToken or "unknown", origin or "unknown"})
end

local function learningLineage(sample)
    local point = pointOf(sample.locator)
    if point then return join({sample.scopeId, "physical-tile", point.mapId, point.x, point.y, point.z}) end
    if sample.identityQuality == "verified" and sample.locator.id then
        return join({sample.scopeId, "verified-container", sample.locator.id})
    end
end

local function identitySignature(sample)
    local locator = sample.locator
    return join({locator.id or "unknown", locator.generation or "unknown", locator.replacementToken or "unknown",
        locator.objectType or "unknown", locator.sprite or "unknown", sample.origin or "unknown",
        sample.containerClass or "unknown"})
end

local function normalizedCounts(counts)
    if type(counts) ~= "table" then return nil, "missing_direct_item_counts" end
    local result, keys, total = {}, {}, 0
    for id, count in pairs(counts) do
        if type(id) ~= "string" or #id == 0 or #id > 512 or not finite(count) or count < 0
            or count ~= math.floor(count) or count > 1000000 then return nil, "invalid_direct_item_count" end
        if count > 0 then
            if #keys >= MAX_ITEMS then return nil, "item_snapshot_limit" end
            result[id], keys[#keys + 1], total = count, id, total + count
        end
    end
    table.sort(keys)
    local signature = {}
    for index, id in ipairs(keys) do signature[index] = #id .. ":" .. id .. "=" .. result[id] end
    return result, table.concat(signature, "|"), total, #keys
end

local function diff(before, after)
    local result = {added=0, removed=0, addedById={}, removedById={},
        meaning="net_detectable_type_count_change", cause="uncertain"}
    local detailedTypes = 0
    for id, count in pairs(after) do
        local increase = count - (before[id] or 0)
        if increase > 0 then
            result.added = result.added + increase
            detailedTypes = detailedTypes + 1
            if detailedTypes <= MAX_CHANGE_TYPES then result.addedById[id] = increase else result.detailsNotRetained = true end
        end
    end
    for id, count in pairs(before) do
        local decrease = count - (after[id] or 0)
        if decrease > 0 then
            result.removed = result.removed + decrease
            detailedTypes = detailedTypes + 1
            if detailedTypes <= MAX_CHANGE_TYPES then result.removedById[id] = decrease else result.detailsNotRetained = true end
        end
    end
    return result
end

local function addReason(reasons, reason)
    for _, existing in ipairs(reasons) do if existing == reason then return end end
    reasons[#reasons + 1] = reason
end

local function sortedKeys(values)
    local result = {}
    for name in pairs(values) do result[#result + 1] = name end
    table.sort(result)
    return result
end

local function opaqueFingerprint(value)
    if not value then return nil end
    local hash = 0
    for index=1, #value do hash = (hash * 65599 + string.byte(value, index)) % 2147483647 end
    return "opaque-" .. tostring(hash)
end

local function forgetDetails(state, record, reason, preserveEmpty)
    state.retainedItemTypes = math.max(0, state.retainedItemTypes - (record.itemTypes or 0) - (record.detectionItemTypes or 0) - (record.detectionOwnItemTypes or 0))
    record.itemTypes, record.baseline, record.pre, record.pending = 0, nil, nil, nil
    local confirmed=record.detectionOwnExpected and not Tables.any(record.detectionActions)
    for _,action in pairs(record.detectionActions or {}) do if action.phase=="confirmed" then confirmed=true end end
    if record.detectionOwnExpected and confirmed then
        record.detectionActionBlock="own_action_expectation_not_retained";record.unresolvedDetectionAction=true
    end
    record.detectionBaseline,record.detectionOwnExpected=nil,nil
    record.detectionItemTypes,record.detectionOwnItemTypes=0,0
    record.journal, record.changes, record.forecasts = {}, {}, {}
    record.needsForecast = true
    record.lastFingerprint, record.instanceIds = nil, nil
    record.contentsRemembered, record.changedSinceObservation = false, false
    if not preserveEmpty then record.observedEmpty = nil end
    record.retention, record.detailRetention = "not_retained", reason
    record.uncertainty = "contents_not_retained_historical_inspection_preserved"
end

local function boundedRules(rules, maximum)
    local result = {}
    for name, value in pairs(rules) do result[name] = value end
    result.hypothesisLimit = maximum
    if type(rules.hypotheses) ~= "table" then return result end
    result.hypotheses = {}
    for index, candidate in ipairs(rules.hypotheses) do
        if index > maximum then result.hypothesisBoundaryReached = true; break end
        result.hypotheses[index] = candidate
    end
    return result
end

local function included(sample, options)
    local kind = sample.containerKind or sample.origin
    if kind == "natural" or kind == "fixture" then return options.includeNatural end
    if kind == "vehicle" then return options.includeVehicles end
    if kind == "corpse" then return options.includeCorpses end
    if kind == "bag" then return options.includeBags end
    if kind == "mobile" then
        return options.includeVehicles and options.includeCorpses and options.includeBags
    end
    return true
end

local function expireModel(state, options, gameHours)
    if not state.learning then return false end
    local reason
    if not finite(state.learningCreatedGameHours) then reason = "aggregate_age_unavailable"
    elseif gameHours - state.learningCreatedGameHours >= options.aggregateDays * 24 then
        reason = "aggregate_game_day_lifetime"
    end
    if not reason then return false end
    state.learning, state.learningCreatedGameHours = nil, nil
    state.forecastGeneration = state.forecastGeneration + 1
    state.retention.aggregateExpiryReason = reason
    return true
end

local function snapshot(sample, counts, fingerprint, total, revision)
    return {id="snapshot-" .. revision, scopeId=sample.scopeId, locator=copy(sample.locator),
        identityQuality=sample.identityQuality or "ambiguous", origin=sample.origin or "unknown",
        containerKind=sample.containerKind, ownStorage=sample.ownStorage, claimed=sample.claimed, constructed=sample.constructed,
        role=sample.role or "pre", counts=counts, count=total, fingerprint=fingerprint,
        gameHours=sample.gameHours, sessionMs=sample.sessionMs, sessionId=sample.sessionId,worldClockGeneration=sample.worldClockGeneration,
        sync=sample.sync or "incomplete", countSemantics=sample.countSemantics or "direct_canonical_type_count",
        countSemanticsVerified=sample.countSemanticsVerified == true,
        countsComplete=sample.countsComplete == true, countsCompleteSupplied=sample.countsComplete ~= nil,
        countSource=sample.countSource, runtimeMode=sample.runtimeMode,runtimeLane=sample.runtimeLane,definitionSignature=sample.definitionSignature,selectionPolicy=sample.selectionPolicy,capture=copy(sample.capture),nativeIdentityToken=sample.nativeIdentityToken,continuityPolicy=sample.continuityPolicy,
        naturalConfirmed=sample.naturalConfirmed == true, preCountKnownUntouched=sample.preCountKnownUntouched == true,
        transformationsObserved=Tables.any(sample.transformations),
        ownTransfers={}, contamination=copy(sample.contamination or {}),
        transformations=copy(sample.transformations or {}), instanceIds=sample.instanceIdsVerified and copy(sample.instanceIds) or nil}
end

local function learningLineageSuspended(model)
    return model and model.version ~= 2
end

local function retainLearningModel(self, model, ledger)
    if ledger then self.state.revisitLineages=ledger end
    if learningLineageSuspended(model) and not learningLineageSuspended(self.state.learning) then
        self.state.forecastGeneration = self.state.forecastGeneration + 1
    end
    self.state.learning = model
end

local function compatibleRules(self, record)
    return record.scopeId == self.state.scopeId and record.rulesSignature == self.state.rulesSignature
end

local function currentRuleStatus(self, record)
    if not self.options.directProperties then
        return {status="disabled", reason="direct_properties_disabled", currentContents="unverified"}
    end
    if not record.ruleStatus then return nil end
    if not compatibleRules(self, record) then
        return {status="unknown", reason="incompatible_scope_or_rules", currentContents="unverified"}
    end
    return record.ruleStatus
end

local function forecastInvalidationReason(self, record)
    local state, options = self.state, self.options
    if state.revisitLineages and (state.revisitLineages.suspended or state.revisitLineages.conflict or state.revisitLineages.legacyUnverified) then return "physical_lineage_suspended" end
    local baseline = record.detectionBaseline or record.baseline
    if record.unresolvedOwnAction then return "unresolved_own_action" end
    if record.excluded or record.quarantined then return "container_excluded_or_quarantined" end
    if not options.inference or not options.learning then return "inference_or_learning_disabled" end
    if options.excludeOwnStorage and record.ownStorage or not included(record, options) then return "container_type_excluded" end
    if not baseline or record.needsForecast or Tables.any(baseline.intervalExclusions) then return "baseline_invalidated" end
    if record.forecastGeneration ~= state.forecastGeneration then
        return state.forecastInvalidationGeneration and (record.forecastGeneration or 0)<state.forecastInvalidationGeneration
            and state.forecastInvalidationReason or "model_generation_retired"
    end
    if not compatibleRules(self, record) or not state.learning
        or record.scopeId ~= state.learning.scopeId or record.rulesSignature ~= state.learning.rulesSignature then
        return "incompatible_scope_or_rules"
    end
    for _, forecast in pairs(record.forecasts or EMPTY) do
        if forecast.applicability == "historical" then return forecast.inactiveReason or "historical_forecast" end
        if forecast.baselineId ~= baseline.id then return "input_snapshot_changed" end
    end
end

local function historicalForecasts(forecasts, reason)
    local result = copy(forecasts or {})
    for _, forecast in pairs(result) do
        forecast.historicalStatus = forecast.status
        forecast.historicalProbability = forecast.probability
        forecast.status, forecast.probability = "unknown", nil
        forecast.applicability, forecast.inactiveReason = "historical", forecastReason(reason)
        forecast.currentContents = "unverified"
        forecast.message = "Historical forecast; current contents unverified."
    end
    return result
end

local function publicForecasts(self, record)
    local reason = forecastInvalidationReason(self, record)
    local result = {}
    for bucket, reference in pairs(record.forecasts or EMPTY) do
        local forecast = self.state.learning and self.state.learning.forecasts[reference.id]
        local inactive = reference.inactiveReason or reason or forecast and forecast.evaluated and "forecast_already_evaluated"
        if forecast then
            local view = inactive and historicalForecasts({forecast.public}, inactive)[1] or copy(forecast.public)
            if forecast.evaluated then view.evaluation = copy(forecast.evaluation) end
            result[bucket] = view
        else
            result[bucket] = {id=reference.id, baselineId=reference.baselineId, status="not_retained",
                message="Forecast not retained.", currentContents="unverified",
                applicability=inactive and "historical" or nil, inactiveReason=inactive and forecastReason(inactive) or nil}
        end
    end
    return result
end

local function fresh()
    return {schema=2, kind="knoxatlas_memory_state", detectionVersion=1, revisitLineages={entries={},aliases={},count=0,aliasCount=0},
        detectionCounters={baselineAttempts=0,baselineAdmissions=0,baselineRejections=0,attempts=0,completed=0,positive=0,negative=0,unknown=0,eligible=0,numerical=0,scored=0,abstentions=0,expiredUnvisited=0,notRetained=0,reasons={}}, revision=0, sequence=0, retainedItemTypes=0, containers={}, order={}, slots={}, identities={}, visits={}, visitOrder={},
        quarantine={}, actionIds={}, actionOrder={}, tombstones={}, tombstoneOrder={}, forecastGeneration=0,
        retention={evictedContainers=0, evictedVisits=0, details="bounded_recent_history",
            missingMeaning="not_retained_never_empty_or_never_visited"}, learning=nil}
end

local function countDetectionState(state,cohort,name,reason,learning)
    local counters=state.detectionCounters
    counters[name]=(counters[name] or 0)+1
    if cohort and learning then state.learning=Learning.countCoverage(state.learning,cohort,name,reason) end
    if reason then
        local reasons=counters.reasons
        if reasons[reason] or #sortedKeys(reasons)<64 then reasons[reason]=(reasons[reason] or 0)+1
        else reasons.other=(reasons.other or 0)+1 end
    end
end

local function validStoredRecords(saved)
    local function indexed(records,order,maximum)
        if type(records)~="table" or type(order)~="table" or #order>maximum then return false end
        local seen,count={},0
        for index,id in pairs(order) do
            if not finite(index) or index%1~=0 or index<1 or index>#order or type(id)~="string" or id=="" or seen[id] then return false end
            local record=records[id]
            if type(record)~="table" or record.id~=id then return false end
            seen[id]=true;count=count+1
        end
        if count~=#order then return false end
        for id,record in pairs(records) do
            if not seen[id] or type(record)~="table" or record.id~=id then return false end
            for _,name in ipairs({"forecasts","baseline","pre","pending","journal","changes","locator","point",
                "instanceIds","detectionBaseline","detectionOwnExpected","detectionActions","detectionTerminal","fullAttempt","fullAttemptTerminal"}) do
                if record[name]~=nil and type(record[name])~="table" then return false end
            end
            for _,name in ipairs({"itemTypes","detectionItemTypes","detectionOwnItemTypes","lastGameHours","lastSeenSessionMs",
                "forecastGeneration","firstGameHours","lastSessionMs","reminderGameHours","lastReminderGameHours"}) do
                if record[name]~=nil and not finite(record[name]) then return false end
            end
            for _,name in ipairs({"baseline","pre","pending","detectionBaseline"}) do
                local snapshot=record[name]
                if snapshot then
                    if snapshot.counts~=nil and not normalizedCounts(snapshot.counts) then return false end
                    for _,field in ipairs({"gameHours","sessionMs","worldClockGeneration","total","itemTypes"}) do
                        if snapshot[field]~=nil and not finite(snapshot[field]) then return false end
                    end
                    for _,field in ipairs({"locator","ownTransfers","contamination","transformations","intervalExclusions","cohortBase","endCapture"}) do
                        if snapshot[field]~=nil and type(snapshot[field])~="table" then return false end
                    end
                end
            end
            if record.detectionOwnExpected and not normalizedCounts(record.detectionOwnExpected) then return false end
            local forecastCount, forecastIds = 0, {}
            for bucket, forecast in pairs(record.forecasts or {}) do
                if type(forecast) ~= "table" then return false end
                if saved.schema == 2 then
                    forecastCount = forecastCount + 1
                    if not FORECAST_BUCKETS[bucket] or forecastCount > 5
                        or type(forecast.id) ~= "string" or #forecast.id == 0 or #forecast.id > 4096 or forecastIds[forecast.id]
                        or type(forecast.baselineId) ~= "string" or #forecast.baselineId == 0 or #forecast.baselineId > 512
                        or record.scopeId ~= saved.scopeId then return false end
                    forecastIds[forecast.id] = true
                    if forecast.applicability ~= nil and forecast.applicability ~= "historical" then return false end
                    if forecast.applicability == "historical" then
                        if not FORECAST_REASONS[forecast.inactiveReason] then return false end
                    elseif forecast.inactiveReason ~= nil then return false end
                    for field in pairs(forecast) do
                        if field ~= "id" and field ~= "baselineId" and field ~= "applicability" and field ~= "inactiveReason" then return false end
                    end
                    local retained = saved.learning and saved.learning.forecasts and saved.learning.forecasts[forecast.id]
                    if retained and (retained.baselineId ~= forecast.baselineId or type(retained.public) ~= "table"
                        or retained.public.scopeId ~= saved.scopeId or retained.public.timeBucket ~= bucket) then return false end
                end
            end
            for _,action in pairs(record.detectionActions or {}) do
                if type(action)~="table" or action.startedCapture~=nil and type(action.startedCapture)~="table" then return false end
            end
        end
        return true
    end
    if not indexed(saved.containers,saved.order,MAX_CONTAINERS) then return false end
    for _,pair in ipairs({{"visits","visitOrder",MAX_VISITS},{"tombstones","tombstoneOrder",MAX_TOMBSTONES}}) do
        if not indexed(saved[pair[1]] or {},saved[pair[2]] or {},pair[3]) then return false end
    end
    for _,name in ipairs({"slots","identities"}) do
        for key,id in pairs(saved[name] or {}) do
            if type(key)~="string" or type(id)~="string" or not saved.containers[id] then return false end
        end
    end
    local actions,count={},0
    for index,id in pairs(saved.actionOrder or {}) do
        if not finite(index) or index%1~=0 or index<1 or index>#saved.actionOrder or type(id)~="string"
            or actions[id] or (saved.actionIds or {})[id]~=true then return false end
        actions[id]=true;count=count+1
    end
    if count~=#(saved.actionOrder or {}) or count>MAX_ACTIONS then return false end
    for id in pairs(saved.actionIds or {}) do if not actions[id] then return false end end
    for _,name in ipairs({"revision","sequence","forecastGeneration","retainedItemTypes","learningCreatedGameHours"}) do
        if saved[name]~=nil and (not finite(saved[name]) or saved[name]<0) then return false end
    end
    if saved.options~=nil and type(saved.options)~="table" then return false end
    for _,name in ipairs({"evictedContainers","evictedVisits","evictedDetails","evictedAggregateGenerations"}) do
        local value=saved.retention and saved.retention[name]
        if value~=nil and (not finite(value) or value<0) then return false end
    end
    for _,name in ipairs({"retention","detectionCounters"}) do
        for key,value in pairs(saved[name] or {}) do
            if name=="detectionCounters" and key~="reasons" and (not finite(value) or value<0) then return false end
        end
    end
    if saved.detectionCounters then
        if type(saved.detectionCounters.reasons)~="table" then return false end
        for key,value in pairs(saved.detectionCounters.reasons) do
            if type(key)~="string" or not finite(value) or value<0 then return false end
        end
    end
    return true
end

local function migrate(saved)
    if saved==nil then return fresh() end
    if type(saved)~="table" then return nil,"invalid_memory_state" end
    if saved.schema==2 then
        if saved.kind~="knoxatlas_memory_state" or saved.detectionVersion~=1 then return nil,"future_or_invalid_memory_owner" end
        if saved.learning and (type(saved.learning)~="table" or saved.learning.schema~=2 or saved.learning.kind~="revisit" or saved.learning.version~=2) then return nil,"future_or_invalid_learning_owner" end
    elseif saved.schema==1 then
        if saved.learning and (type(saved.learning)~="table" or saved.learning.kind~="revisit" or saved.learning.version~=1) then return nil,"future_or_invalid_legacy_learning" end
    else return nil,"future_memory_schema" end
    if type(saved.containers)~="table" or type(saved.order)~="table" then return nil,"invalid_memory_records" end
    if #saved.order>MAX_CONTAINERS then return nil,"memory_record_capacity" end
    for _,name in ipairs({"slots","identities","visits","visitOrder","retention","actionIds","actionOrder","tombstones","tombstoneOrder","detectionCounters","quarantine"}) do
        if saved[name]~=nil and type(saved[name])~="table" then return nil,"invalid_memory_"..name end
    end
    if not validStoredRecords(saved) then return nil,"invalid_memory_records_or_references" end
    if saved.learning and saved.schema==2 then
        for _,name in ipairs({"groups","groupOrder","forecasts","forecastOrder","seen","seenOrder","calibration","mechanics"}) do
            if type(saved.learning[name])~="table" then return nil,"invalid_learning_"..name end
        end
        if type(saved.learning.calibration.byGroup)~="table" or type(saved.learning.calibration.groupOrder)~="table"
            or type(saved.learning.mechanics.hypotheses)~="table" then return nil,"invalid_learning_state" end
        if #saved.learning.groupOrder>128 or #saved.learning.forecastOrder>256 or #saved.learning.seenOrder>512 then return nil,"learning_capacity" end
    end
    local lineageEvidence=saved.legacyLearning
    if saved.learning and saved.schema==2 then
        local model=saved.learning
        lineageEvidence=lineageEvidence or Tables.any(model.seen)
        if model.scopeId ~= saved.scopeId or not finite(model.forecastSequence) or model.forecastSequence < 0
            or model.forecastSequence > MAX_EXACT_FORECAST_SEQUENCE or model.forecastSequence % 1 ~= 0 or not finite(model.revision) or model.revision < 0
            or model.revision % 1 ~= 0 then return nil,"invalid_learning_generation" end
        local function references(records,order,maximum,tableEntries)
            if #order>maximum then return false end
            local seen,count={},0
            for index,id in pairs(order) do
                if not finite(index) or index%1~=0 or index<1 or index>#order or type(id)~="string" or seen[id]
                    or records[id]==nil or tableEntries and type(records[id])~="table" then return false end
                seen[id]=true;count=count+1
            end
            if count~=#order then return false end
            for id in pairs(records) do if not seen[id] then return false end end
            return true
        end
        if not references(model.groups,model.groupOrder,128,true) or not references(model.forecasts,model.forecastOrder,256,true)
            or not references(model.seen,model.seenOrder,512,false)
            or not references(model.calibration.byGroup,model.calibration.groupOrder,128,true) then return nil,"invalid_learning_references" end
        for _,group in pairs(model.groups) do
            if (group.successes or 0)>0 or (group.failures or 0)>0 or Tables.any(group.cohort) then lineageEvidence=true end
            if type(group.cohort)~="table" or #group.cohort>128 then return nil,"invalid_learning_cohort" end
            for _,name in ipairs({"alpha0","beta0","successes","failures"}) do
                if not finite(group[name]) or group[name]<0 then return nil,"invalid_learning_group" end
            end
            if group.coverage then
                if type(group.coverage)~="table" or type(group.coverage.reasons)~="table" then return nil,"invalid_learning_coverage" end
                for name,count in pairs(group.coverage) do
                    if name~="reasons" and (not finite(count) or count<0) then return nil,"invalid_learning_coverage" end
                end
            end
        end
        local calibrations={model.calibration}
        for _,calibration in pairs(model.calibration.byGroup) do calibrations[#calibrations+1]=calibration end
        for _,calibration in ipairs(calibrations) do
            if (calibration.count or 0)>0 or (calibration.abstentions or 0)>0 then lineageEvidence=true end
            for _,name in ipairs({"count","sumBrier","baselineBrier","buildingCount","windowCount"}) do
                if not finite(calibration[name]) or calibration[name]<0 then return nil,"invalid_learning_calibration" end
            end
            for _,name in ipairs({"bins","buildings","windows","recent"}) do
                if type(calibration[name])~="table" then return nil,"invalid_learning_calibration" end
            end
            for _,bin in pairs(calibration.bins) do
                if type(bin)~="table" or not finite(bin.count) or bin.count<0 or not finite(bin.sumPredicted)
                    or not finite(bin.sumObserved) then return nil,"invalid_learning_bin" end
            end
        end
        for id,forecast in pairs(model.forecasts) do
            if forecast.dependenceClusterId~=nil then lineageEvidence=true end
            if forecast.id ~= id or #id == 0 or #id > 4096 or type(forecast.public) ~= "table"
                or forecast.public.id ~= id or forecast.public.scopeId ~= saved.scopeId
                or type(forecast.cohort) ~= "table" or forecast.cohort.scopeId ~= saved.scopeId
                or type(forecast.evaluated) ~= "boolean"
                or forecast.requestedId ~= nil and (type(forecast.requestedId) ~= "string"
                    or #forecast.requestedId == 0 or #forecast.requestedId > 4096) then return nil,"invalid_learning_forecast" end
        end
    end
    if saved.schema==2 and saved.revisitLineages==nil then
        local evidence=saved.learning or saved.legacyLearning or Tables.any(saved.containers)
            or (saved.sequence or 0)>0 or (saved.forecastGeneration or 0)>0
        for name,value in pairs(saved.detectionCounters or {}) do
            if name=="reasons" and Tables.any(value) or type(value)=="number" and value>0 then evidence=true end
        end
        if evidence then return nil,"missing_physical_lineage" end
    end
    if saved.revisitLineages~=nil and (type(saved.revisitLineages)~="table" or type(saved.revisitLineages.entries)~="table"
        or type(saved.revisitLineages.aliases)~="table") then return nil,"invalid_physical_lineage" end
    if saved.revisitLineages then
        local ledger=saved.revisitLineages
        local count,aliases=0,0
        local clusters={}
        for id,lineage in pairs(ledger.entries) do
            count=count+1
            if type(id)~="string" or type(lineage)~="table" or type(lineage.clusterId)~="string" then return nil,"invalid_physical_lineage_entry" end
            clusters[lineage.clusterId]=true
            if lineage.opportunityEnds~=nil and type(lineage.opportunityEnds)~="table" then return nil,"invalid_physical_opportunity" end
            for target,ending in pairs(lineage.opportunityEnds or {}) do
                if (target~="local_inspection_signal_v1" and target~="full_count_net_change_v1") or not finite(ending) then return nil,"invalid_physical_opportunity" end
            end
        end
        for proposed,cluster in pairs(ledger.aliases) do
            aliases=aliases+1
            if type(proposed)~="string" or type(cluster)~="string"
                or not (ledger.suspended or ledger.conflict or ledger.legacyUnverified or clusters[cluster]) then return nil,"invalid_physical_alias" end
        end
        if count>2048 or aliases>2048 or ledger.count~=count or ledger.aliasCount~=aliases then return nil,"invalid_physical_lineage_counts" end
        if ledger.opportunities~=nil and type(ledger.opportunities)~="table" then return nil,"invalid_physical_opportunities" end
        for cluster,targets in pairs(ledger.opportunities or {}) do
            if not clusters[cluster] or type(targets)~="table" then return nil,"invalid_physical_opportunities" end
            for target,ending in pairs(targets) do
                if (target~="local_inspection_signal_v1" and target~="full_count_net_change_v1") or not finite(ending) then return nil,"invalid_physical_opportunity" end
            end
        end
    end
    local ledger=saved.revisitLineages
    if saved.schema==2 and ledger and ledger.count==0 and ledger.aliasCount==0
        and not ledger.suspended and not ledger.conflict and not ledger.legacyUnverified then
        for _,name in ipairs({"eligible","numerical","scored"}) do
            if (saved.detectionCounters and saved.detectionCounters[name] or 0)>0 then lineageEvidence=true end
        end
        for _,record in pairs(saved.containers) do
            for _,attempt in pairs({record.fullAttempt,record.fullAttemptTerminal,record.detectionTerminal}) do
                if attempt.opportunityReserved or attempt.cohort and attempt.cohort.opportunityReserved then lineageEvidence=true end
            end
        end
        if lineageEvidence then return nil,"missing_physical_lineage" end
    end
    local state=copy(saved)
    state.detectionCounters=state.detectionCounters or fresh().detectionCounters
    state.retention=state.retention or {}
    for name,value in pairs(fresh().retention) do if state.retention[name]==nil then state.retention[name]=value end end
    if state.schema==1 then
        state.schema,state.kind,state.detectionVersion=2,"knoxatlas_memory_state",1
        state.legacyLearning=state.learning
        state.revisitLineages=state.learning and copy(state.learning.lineages) or {entries={},aliases={},count=0,aliasCount=0}
        if state.legacyLearning then
            state.revisitLineages.legacyUnverified=true
            state.legacyLearning.lineages=nil
        end
        state.learning=nil
        state.migration={from=1,status="staged",legacyMeaning="historical_full_count_qualifiers_preserved_no_local_windows"}
    end
    for _,id in ipairs(state.order) do
        local record=state.containers[id]
        if type(record)~="table" then return nil,"invalid_memory_record" end
        if record.observedEmpty and record.baseline and record.baseline.awaitingOwnReconciliation
            and record.baseline.countSource=="confirmed_own_transfer_adjustment" then record.observedEmpty=nil end
        local terminal=record.detectionTerminal
        if terminal and terminal.reason=="interrupted_on_restoration" and not terminal.coverageRecorded then
            countDetectionState(state,terminal.cohort,terminal.phase=="revisit" and "unknown" or "baselineRejections",
                terminal.reason,not state.options or state.options.learning~=false and state.options.inference~=false)
            terminal.coverageRecorded=true
        end
        if saved.schema == 1 then
            if Tables.any(record.forecasts) then
                record.legacyForecastSummary={status="historical",reason="restoration_ended_native_continuity",count=0}
                for _ in pairs(record.forecasts) do record.legacyForecastSummary.count=record.legacyForecastSummary.count+1 end
            end
            record.forecasts={}
        else record.forecasts=historicalReferences(record.forecasts,"restoration_ended_native_continuity") end
        record.detectionBaseline=nil;record.detectionItemTypes=0
        record.fullAttempt=nil
        record.needsForecast=true
    end
    if state.learning then
        state.learning=Learning.retireForecasts(state.learning,state.learning.forecasts,"restoration_ended_native_continuity")
    end
    state.retainedItemTypes=0
    for _,record in pairs(state.containers) do
        state.retainedItemTypes=state.retainedItemTypes+(record.itemTypes or 0)+(record.detectionOwnItemTypes or 0)
    end
    return state
end

function Memory.migrate(saved)
    local ok,state,reason=pcall(migrate,saved)
    if not ok then return nil,"invalid_memory_state" end
    return state,reason
end

local function newMemory(saved, options)
    local state,reason=Memory.migrate(saved)
    if not state then return nil,reason end
    local defaults = fresh()
    for name, value in pairs(defaults) do if state[name] == nil then state[name] = value end end
    state.rulesSignature = state.rulesSignature or state.learning and state.learning.rulesSignature
    if learningLineageSuspended(state.learning) then state.forecastGeneration = state.forecastGeneration + 1 end
    local memory = setmetatable({state=state, options=copy(DEFAULT_OPTIONS), maintenanceIndex=1,
        reminderIndex=1, detailByteCounts={}, observationBytes=0, aggregateBytes=0, aggregateByteCache={},
        forecastByteCounts={}, aggregateForecastBytes=0}, Memory)
    local _,configureReason=memory:configure(state.options or {})
    if configureReason then return nil,configureReason end
    if options then
        _,configureReason=memory:configure(options)
        if configureReason then return nil,configureReason end
    end
    return memory
end

function Memory.new(saved,options)
    local ok,memory,reason=pcall(newMemory,saved,options)
    if not ok then return nil,"invalid_memory_state" end
    return memory,reason
end

function Memory:invalidateForecasts(reason)
    if self.detectionWindow then self:_finishDetection(self.detectionWindow.lastCapture or self.detectionWindow.startCapture,reason) end
    for _,id in ipairs(self.state.order) do self:_dropDetection(self.state.containers[id],reason) end
    self.state.forecastGeneration=self.state.forecastGeneration+1
    self.state.forecastInvalidationReason=reason
    self.state.forecastInvalidationGeneration=self.state.forecastGeneration
    self.state.revision=self.state.revision+1
    self.forecastAccountingDirty=true
end

function Memory:configure(options)
    if type(options) ~= "table" then return false, "invalid_memory_options" end
    local nextOptions = copy(self.options)
    for name, default in pairs(DEFAULT_OPTIONS) do
        local value = options[name]
        if value ~= nil then
            if type(default) == "boolean" then
                if type(value) ~= "boolean" then return false, "invalid_memory_option_" .. name end
            elseif type(default) == "number" then
                if not finite(value) or value < 0 then return false, "invalid_memory_option_" .. name end
                if name == "notificationHours" and value < 1 then return false, "invalid_memory_option_" .. name end
                if name == "maxHypotheses" then value = math.max(1, math.min(128, math.floor(value))) end
            elseif name == "estimateDisplay" then
                if value ~= "qualitative" and value ~= "validated_percent" then return false, "invalid_memory_option_" .. name end
            elseif value ~= "strict" and value ~= "balanced" then
                return false, "invalid_memory_option_" .. name
            end
            nextOptions[name] = value
        end
    end
    local changed = false
    for name, value in pairs(nextOptions) do if value ~= self.options[name] then changed = true end end
    local wasConfigured = self.configured == true
    local policyChanged, readinessChanged = false, false
    if wasConfigured then
        for _, name in ipairs(MODEL_POLICY_OPTIONS) do
            if self.options[name] ~= nextOptions[name] then policyChanged = true end
        end
        readinessChanged = policyChanged or self.options.inference ~= nextOptions.inference
            or self.options.learning ~= nextOptions.learning or self.options.itemDetail ~= nextOptions.itemDetail
    end
    if readinessChanged and self.detectionWindow then
        self:_finishDetection(self.latestInspectionCapture or self.detectionWindow.lastCapture,"settings_changed")
    end
    if readinessChanged then self:_endFullAttempt("settings_changed",self.latestInspectionCapture) end
    self.options, self.state.options = nextOptions, copy(nextOptions)
    self.state.retention.timeBasis = "game_days_24_game_hours"
    self.state.retention.aggregatePolicy = "bounded_model_generation_lifetime"
    if not changed and self.configured then return false end
    self.configured = true
    for _, id in ipairs(self.state.order) do
        local record = self.state.containers[id]
        if record then
            if not nextOptions.itemDetail then forgetDetails(self.state, record, "item_detail_disabled", true) end
            if not nextOptions.observationLog then
                record.journal, record.changes = {}, {}
                if record.pre then record.pre.ownTransfers = {} end
                if record.baseline then record.baseline.ownTransfers = {} end
            end
            if readinessChanged then self:_dropDetection(record,policyChanged and "model_policy_changed" or "settings_changed") end
        end
    end
    if not nextOptions.learning then
        self:resetLearning()
    elseif policyChanged then
        self.state.learning = Learning.revisitGeneration(self.state.learning,self.state.scopeId,self.state.rulesSignature,"model_policy_changed")
        self.state.forecastGeneration = self.state.forecastGeneration + 1
    elseif self.state.learning and self.state.learning.mechanics then
        local mechanics = self.state.learning.mechanics
        while #mechanics.hypotheses > nextOptions.maxHypotheses do
            table.remove(mechanics.hypotheses)
            mechanics.boundaryReached = true
        end
    end
    self.aggregateByteCache = {}
    self.detailByteCounts, self.observationBytes = {}, 0
    for _, id in ipairs(self.state.order) do
        local record = self.state.containers[id]
        if record then self:_refreshDetailBytes(record) end
    end
    self:_boundDetails()
    self:_boundAggregates(nil, true)
    if changed then self.state.revision = self.state.revision + 1 end
    return changed
end

local function protected(record)
    return (record.note and record.note ~= "") or record.bookmark == true or record.reminderGameHours ~= nil
        or record.manualComplete == true or record.excluded == true or record.ownStorage == true
end

function Memory:_retain()
    local state = self.state
    if #state.order < MAX_CONTAINERS then return true end
    local evictIndex
    for index, id in ipairs(state.order) do
        local candidate = state.containers[id]
        if candidate and not protected(candidate) and not candidate.pending then evictIndex = index; break end
    end
    if not evictIndex then return false, "protected_memory_capacity_export_or_raise_limit" end
    local id = table.remove(state.order, evictIndex)
    local old = state.containers[id]
    if old.detectionOwnExpected or old.unresolvedDetectionAction or old.detectionActionBlock then state.detectionSafetySuspended=true end
    if old.detectionBaseline then self:_detectionCount("notRetained","container_capacity");self:_dropDetection(old,"container_capacity") end
    state.learning=Learning.retireForecasts(state.learning,old.forecasts,"container_capacity")
    state.containers[id] = nil
    self.observationBytes = self.observationBytes - (self.detailByteCounts[id] or 0)
    self.detailByteCounts[id] = nil
    self.aggregateForecastBytes = self.aggregateForecastBytes - (self.forecastByteCounts[id] or 0)
    self.forecastByteCounts[id] = nil
    state.retainedItemTypes = math.max(0, state.retainedItemTypes - (old.itemTypes or 0) - (old.detectionItemTypes or 0) - (old.detectionOwnItemTypes or 0))
    if old.slot and state.slots[old.slot] == id then state.slots[old.slot] = nil end
    if old.identityKey and state.identities[old.identityKey] == id then state.identities[old.identityKey] = nil end
    state.retention.evictedContainers = state.retention.evictedContainers + 1
    state.tombstones[id] = {id=id, point=copy(old.point), buildingId=old.buildingId,
        lastGameHours=old.lastGameHours, entered=old.entered, inspected=old.inspected,
        retention="not_retained", detailRetention="container_budget", origin=old.origin, containerClass=old.containerClass,
        containerKind=old.containerKind,
        identitySignature=old.identitySignature}
    state.tombstoneOrder[#state.tombstoneOrder + 1] = id
    if #state.tombstoneOrder > MAX_TOMBSTONES then
        for index, candidateId in ipairs(state.tombstoneOrder) do
            if not protected(state.tombstones[candidateId]) then
                table.remove(state.tombstoneOrder, index)
                state.tombstones[candidateId] = nil
                break
            end
        end
    end
    return true
end

function Memory:_quarantine(record, reason)
    self:_dropDetection(record,reason)
    local state = self.state
    record.quarantined, record.quarantineReason = true, reason
    record.inspectionId, record.pending, record.forecasts = nil, nil, nil
    self:_refreshDetailBytes(record)
    self.forecastAccountingDirty = true
    append(state.quarantine, {memoryId=record.id, reason=reason, identitySignature=record.identitySignature,
        observedGameHours=record.lastGameHours}, MAX_QUARANTINE)
end

function Memory:_resolve(sample)
    local state, locator = self.state, sample.locator
    local quality, origin = sample.identityQuality or "ambiguous", sample.origin or "unknown"
    local identity = identityKey(sample.scopeId, locator, quality, origin)
    if not identity then return nil, "insufficient_container_locator" end
    local key = state.identities[identity] or identity
    local slot, signature = slotKey(sample.scopeId, locator), identitySignature(sample)
    local historical = state.tombstones[key]
    if historical and historical.identitySignature ~= signature then
        state.sequence = state.sequence + 1
        key, historical = key .. "|replacement-" .. state.sequence, nil
    end
    local existing = state.containers[key]
    local atSlot = slot and state.slots[slot] and state.containers[state.slots[slot]]
    if atSlot and atSlot.id ~= key and not atSlot.quarantined then
        local reason=locator.continuityReason or "replacement_or_identity_changed"
        if locator.continuitySession and (atSlot.locator or {}).continuitySession~=locator.continuitySession then reason="continuity_unverified_after_session" end
        self:_quarantine(atSlot,reason)
    end
    if existing and (existing.identitySignature ~= signature or existing.quarantined) then
        self:_quarantine(existing, "replacement_or_generation_changed")
        state.sequence = state.sequence + 1
        key = key .. "|generation-" .. state.sequence
        existing = nil
    end
    if existing and origin == "natural" and existing.slot and slot and existing.slot ~= slot then
        self:_quarantine(existing, "natural_fixture_moved")
        state.sequence = state.sequence + 1
        key, existing = key .. "|moved-" .. state.sequence, nil
    end
    if not existing then
        local retained, reason = self:_retain()
        if not retained then return nil, reason end
        existing = {id=key, identityKey=identity, scopeId=sample.scopeId, locator=copy(locator), identitySignature=signature,
            identityQuality=quality, origin=origin, containerClass=sample.containerClass or "unknown",
            point=pointOf(locator), slot=slot, buildingId=sample.buildingId,
            entered=false, inspected=false, contentsRemembered=false,
            changedSinceObservation=false, manualComplete=false, excluded=false, retention="retained",
            journal={}, changes={}, forecasts={}, note="", completeContainerInventory=false}
        state.containers[key], state.order[#state.order + 1] = existing, key
        state.identities[identity] = key
        if historical then
            for _, name in ipairs({"entered", "inspected", "note", "bookmark", "reminderGameHours",
                "lastReminderGameHours", "reminderNotifiedFor", "manualComplete", "excluded", "ownStorage"}) do
                if historical[name] ~= nil then existing[name] = historical[name] end
            end
            state.tombstones[historical.id] = nil
            for index, id in ipairs(state.tombstoneOrder) do
                if id == historical.id then table.remove(state.tombstoneOrder, index); break end
            end
        end
    end
    if existing.slot and existing.slot ~= slot and state.slots[existing.slot] == existing.id then state.slots[existing.slot] = nil end
    existing.slot, existing.point, existing.locator = slot, pointOf(locator), copy(locator)
    if slot then state.slots[slot] = existing.id end
    existing.buildingId = sample.buildingId or existing.buildingId
    existing.learningLineageId = existing.learningLineageId or learningLineage(sample)
    existing.learningClusterId = existing.learningClusterId or sample.buildingClusterId or sample.buildingId
    existing.learningClusterCandidateId = sample.buildingClusterId or existing.learningClusterId
    existing.learningClusterGeometry = existing.learningClusterGeometry or sample.buildingClusterId ~= nil
    existing.claimed, existing.constructed = sample.claimed, sample.constructed
    existing.containerKind = sample.containerKind or existing.containerKind
    if type(sample.ownStorage) == "boolean" then existing.ownStorage = sample.ownStorage end
    return existing
end

function Memory:_refreshDetailBytes(record)
    local bytes = detailBytes(record, self.options.observationMiB * MIB)
    self.observationBytes = self.observationBytes - (self.detailByteCounts[record.id] or 0) + bytes
    self.detailByteCounts[record.id] = bytes
end

function Memory:_boundDetails(currentId)
    local state = self.state
    if currentId then self:_refreshDetailBytes(state.containers[currentId]) end
    local limit = self.options.observationMiB * MIB
    local function withinBudget()
        return state.retainedItemTypes <= MAX_RETAINED_ITEM_TYPES and self.observationBytes+dataBytes(self.finishedDetection,limit)+dataBytes(self.detectionWindow and self.detectionWindow.finalCounts,limit) <= limit
    end
    if withinBudget() then return false end
    for _, id in ipairs(self.state.order) do
        if id ~= currentId then
            local record = self.state.containers[id]
            if (self.detailByteCounts[id] or 0) > 0 then
                if self.detectionWindow and self.detectionWindow.containerId==id then
                    self:_finishDetection(self.detectionWindow.lastCapture,"detail_capacity")
                end
                forgetDetails(state, record, "detail_budget", false)
                self:_refreshDetailBytes(record)
                state.retention.evictedDetails = (state.retention.evictedDetails or 0) + 1
                if withinBudget() then break end
            end
        end
    end
    if not withinBudget() and self.finishedDetection then self:_clearFinishedDetection() end
    if not withinBudget() and currentId then
        if self.detectionWindow and self.detectionWindow.containerId==currentId then
            self:_finishDetection(self.detectionWindow.lastCapture,"detail_capacity")
        end
        forgetDetails(state, state.containers[currentId], "detail_budget", false)
        self:_refreshDetailBytes(state.containers[currentId])
        state.retention.evictedDetails = (state.retention.evictedDetails or 0) + 1
    end
    self.forecastAccountingDirty = true
    return true
end

function Memory:_boundAggregates(currentId, recount)
    local state, limit = self.state, self.options.aggregateMiB * MIB
    recount = recount or self.forecastAccountingDirty
    self.forecastAccountingDirty = nil
    if recount then
        self.forecastByteCounts, self.aggregateForecastBytes = {}, 0
    end
    local function countForecasts(id)
        local record = state.containers[id]
        local count = 0
        if record and Tables.any(record.forecasts) then
            count = math.max(dataBytes(record.forecasts, limit),
                dataBytes(historicalReferences(record.forecasts,"character_context_changed_or_unverified"), limit))
        end
        self.aggregateForecastBytes = self.aggregateForecastBytes - (self.forecastByteCounts[id] or 0) + count
        self.forecastByteCounts[id] = count
    end
    if recount then for _, id in ipairs(state.order) do countForecasts(id) end
    elseif currentId then countForecasts(currentId) end
    local function aggregateBytes()
        local bytes=dataBytes(state.learning,math.huge)+self.aggregateForecastBytes+dataBytes(state.revisitLineages,math.huge)
            +dataBytes(state.detectionCounters,math.huge)+dataBytes(state.legacyLearning,math.huge)+dataBytes(self.detectionWindow,math.huge)
            +dataBytes(state.detectionSafetySuspended,math.huge)
            +dataBytes(self.selectedDetectionCohort,math.huge)+dataBytes(self.openDetectionSelection,math.huge)
            +dataBytes(self.latestInspectionCapture,math.huge)
        for _,id in ipairs(state.order) do
            local record=state.containers[id]
            bytes=bytes+dataBytes(record.detectionTerminal,math.huge)+dataBytes(record.detectionActions,math.huge)
                +dataBytes(record.legacyForecastSummary,math.huge)+dataBytes(record.fullAttempt,math.huge)+dataBytes(record.fullAttemptTerminal,math.huge)
                +dataBytes(record.detectionActionBlock,math.huge)+dataBytes(record.unresolvedDetectionAction,math.huge)
                +dataBytes(record.detectionActionWatermark,math.huge)
        end
        return bytes
    end
    local bytes=aggregateBytes()
    if bytes>limit and self.options.learning then
        self.suppressDetectionCoverage=true
        if self.detectionWindow then self:_finishDetection(self.detectionWindow.lastCapture or self.detectionWindow.startCapture,"aggregate_capacity") end
        self:_endFullAttempt("aggregate_capacity",self.latestInspectionCapture)
        self.suppressDetectionCoverage=nil
        self:_clearFinishedDetection()
        state.learning,state.learningCreatedGameHours,state.legacyLearning=nil,nil,nil
        state.revisitLineages={suspended=true,reason="aggregate_budget_cannot_retain_physical_ledger",entries={},aliases={},count=0,aliasCount=0}
        for _,id in ipairs(state.order) do
            local record=state.containers[id]
            if record.detectionOwnExpected or record.unresolvedDetectionAction or record.detectionActionBlock or Tables.any(record.detectionActions) then state.detectionSafetySuspended=true end
            self.state.retainedItemTypes=math.max(0,self.state.retainedItemTypes-(record.detectionOwnItemTypes or 0))
            record.detectionOwnExpected=nil;record.detectionOwnItemTypes=0
            if record.detectionTerminal then countDetectionState(state,nil,"terminalEvictions","aggregate_capacity",false) end
            record.detectionTerminal=nil;record.fullAttemptTerminal=nil;record.fullAttempt=nil
            record.detectionActions=nil;record.detectionActionBlock=nil;record.unresolvedDetectionAction=nil
            record.detectionActionWatermark=nil
            record.legacyForecastSummary=nil;record.forecasts={};record.needsForecast=true
            self:_refreshDetailBytes(record)
        end
        state.forecastGeneration=state.forecastGeneration+1
        state.retention.aggregateExpiryReason="aggregate_data_byte_budget"
        state.retention.evictedAggregateGenerations=(state.retention.evictedAggregateGenerations or 0)+1
        self.forecastByteCounts,self.aggregateForecastBytes={},0
        bytes=aggregateBytes()
    end
    self.aggregateBytes,self.aggregateByteCache=bytes,{}

end

local function isNewInspection(record, sample)
    if not record.inspected then return true end
    local supplied = sample.inspectionId or sample.visitId
    if supplied then return supplied ~= record.inspectionId end
    if record.lastSessionId and sample.sessionId and record.lastSessionId ~= sample.sessionId then return true end
    if not finite(record.lastSeenSessionMs) or sample.sessionMs < record.lastSeenSessionMs then return true end
    return sample.sessionMs - record.lastSeenSessionMs >= 30000
        and sample.gameHours > (record.lastSeenGameHours or sample.gameHours)
end

local function empiricalFixtureSnapshot(record, observed, inspectionPolicy)
    local locator = observed and observed.locator or {}
    local current = record.locator or {}
    return observed and record.identityQuality == "composed" and record.origin == "unknown"
        and record.containerKind == "fixture" and observed.containerKind == "fixture"
        and not record.ownStorage and not record.claimed and not record.constructed
        and not observed.ownStorage and not observed.claimed and not observed.constructed
        and not Tables.any(observed.contamination) and not Tables.any(observed.transformations)
        and not Tables.any(observed.intervalExclusions)
        and observed.sync == "verified" and observed.runtimeMode == "singleplayer"
        and observed.countsComplete == true and observed.countSource == "native_direct_entries"
        and observed.countSemantics == "direct_item_entries" and type(observed.counts) == "table"
        and observed.inspectionPolicy == inspectionPolicy
        and observed.nativeIdentityToken~=nil and observed.continuityPolicy=="42.22.2_exact_base_IsoObject_v1"
        and type(observed.sessionId) == "string" and #observed.sessionId > 0
        and locator.continuitySession == observed.sessionId and current.continuitySession == observed.sessionId
        and type(locator.replacementToken) == "string" and #locator.replacementToken > 0
        and locator.replacementToken == current.replacementToken
end

local function sameValues(left, right)
    if type(left) ~= "table" or type(right) ~= "table" then return left == right end
    for name, value in pairs(left) do if not sameValues(value, right[name]) then return false end end
    for name in pairs(right) do if left[name] == nil then return false end end
    return true
end

local function sameObservation(record, sample, rules)
    local baseline = record.baseline
    if not baseline or record.unresolvedOwnAction or record.rulesSignature ~= (rules.signature or rules.rulesSignature or "unknown")
        or baseline.inspectionPolicy ~= (rules.inspectionPolicy or "ordinary_gameplay")
        or baseline.eligibilityEvidence ~= (rules.eligibilityEvidence or "unknown") or baseline.buildingId ~= record.buildingId
        or baseline.dependenceClusterId ~= record.learningClusterCandidateId
        or baseline.dependenceGeometry ~= record.learningClusterGeometry
        or baseline.identityQuality ~= (sample.identityQuality or "ambiguous")
        or baseline.origin ~= (sample.origin or "unknown") or baseline.ownStorage ~= record.ownStorage
        or baseline.sync ~= (sample.sync or "incomplete")
        or baseline.countSemantics ~= (sample.countSemantics or "direct_canonical_type_count")
        or baseline.countSemanticsVerified ~= (sample.countSemanticsVerified == true)
        or baseline.countsComplete ~= (sample.countsComplete == true)
        or baseline.countsCompleteSupplied ~= (sample.countsComplete ~= nil)
        or baseline.naturalConfirmed ~= (sample.naturalConfirmed == true)
        or baseline.preCountKnownUntouched ~= (sample.preCountKnownUntouched == true)
        or baseline.locator.continuitySession ~= sample.locator.continuitySession
        or baseline.locator.replacementToken ~= sample.locator.replacementToken then return false end
    for _, name in ipairs(OBSERVATION_FIELDS) do if baseline[name] ~= sample[name] then return false end end
    return sameValues(baseline.contamination or EMPTY, sample.contamination or EMPTY)
        and baseline.transformationsObserved == Tables.any(sample.transformations)
        and (not record.contentsRemembered or sameValues(baseline.transformations or EMPTY, sample.transformations or EMPTY)
            and sameValues(baseline.instanceIds, sample.instanceIdsVerified and sample.instanceIds or nil))
end

local function appendSnapshotExclusions(record, observed, options, reasons, reconciledOwnAction)
    for _, reason in ipairs(observed.contamination or EMPTY) do addReason(reasons, reason) end
    if Tables.any(observed.contamination) and observed.contamination[1] == nil then addReason(reasons, "observable_contamination") end
    for _, reason in ipairs(observed.intervalExclusions or EMPTY) do
        if (reason ~= "own_storage_excluded_from_learning" or options.excludeOwnStorage)
            and not (reconciledOwnAction and reason == "confirmed_own_adjustment_awaiting_direct_counts") then addReason(reasons, reason) end
    end
    if observed.claimed then addReason(reasons, "claim_or_protection") end
    if observed.constructed then addReason(reasons, "construction") end
    if options.excludeOwnStorage and observed.ownStorage then addReason(reasons, "own_storage_excluded_from_learning") end
    if observed.sync ~= "verified" then addReason(reasons, "synchronization_unverified") end
    if observed.countsCompleteSupplied == true and not observed.countsComplete then addReason(reasons, "incomplete_direct_item_counts") end
    if observed.countSemantics and observed.countSemantics ~= "direct_item_entries"
        and observed.countSemantics ~= "direct_canonical_type_count" then addReason(reasons, "unsupported_item_count_semantics") end
    if observed.transformationsObserved or Tables.any(observed.transformations) then addReason(reasons, "observable_transformation") end
    if observed.identityQuality == "composed" and observed.origin == "unknown"
        and not empiricalFixtureSnapshot(record, observed, observed.inspectionPolicy) then
        if (observed.countSource == "confirmed_own_transfer_adjustment" or observed.countSource == "confirmed_own_transfer_snapshot")
            and observed.awaitingOwnReconciliation then
            if not reconciledOwnAction then addReason(reasons, "confirmed_own_adjustment_awaiting_direct_counts") end
        else addReason(reasons, "empirical_fixture_evidence_unavailable") end
    end
end

local function appendClockExclusions(reasons, sample, previousMs, previousHours, previousSessionId)
    if finite(previousHours) and sample.gameHours < previousHours then addReason(reasons, "game_clock_discontinuity") end
    if previousSessionId == sample.sessionId and finite(previousMs) and sample.sessionMs < previousMs then
        addReason(reasons, "monotonic_clock_discontinuity")
    end
end

local function intervalContext(record, rules, lower, upper, options, observation)
    local rulesSignature = rules.signature or rules.rulesSignature or "unknown"
    local windowHours = finite(rules.correlationWindowHours) and math.max(1, rules.correlationWindowHours) or 24
    local window = rules.windowId or "game-window-" .. math.floor(upper / windowHours)
    local inspectionPolicy = rules.inspectionPolicy or "ordinary_gameplay"
    local empirical = options and options.contamination == "balanced"
        and empiricalFixtureSnapshot(record, record.baseline, inspectionPolicy)
        and (not observation or empiricalFixtureSnapshot(record, observation, inspectionPolicy))
    return {targetId="full_count_net_change_v1", interestId="any_canonical_item_v1",policyId="full_count_v1",
        runtimeMode=record.baseline and record.baseline.runtimeMode or "unknown",runtimeLane=record.baseline and record.baseline.runtimeLane or "unknown",
        definitionSignature=record.baseline and record.baseline.definitionSignature or "unknown",rulesGeneration=rulesSignature,
        contaminationMode=options and options.contamination or "strict",selectionPolicy=record.baseline and record.baseline.selectionPolicy or "unknown",synchronizationMethod="verified",
        scopeId=record.scopeId, rulesSignature=rulesSignature, containerClass=record.containerClass,
        buildingId=record.buildingId, elapsedHours=upper - lower, lowerHours=lower, upperHours=upper,
        lineageId=record.learningLineageId, dependenceClusterId=record.learningClusterCandidateId,
        dependenceGeometry=record.learningClusterGeometry,
        dependenceBasis=record.learningClusterGeometry and "native_building_geometry" or "retained_building_label",
        windowId=window, eligibilityEvidence=rules.eligibilityEvidence or "unknown",
        evidenceBasis=empirical and "loaded_fixture_empirical"
            or record.identityQuality == "verified" and "verified_identity" or "unverified_identity_abstention",
        contaminationContext=empirical and "unknown_origin_and_interference"
            or options and options.contamination == "balanced" and "balanced_cause_uncertain" or "clean_observation", rules=rules,
        continuity=empirical and {sessionId=record.baseline.sessionId, replacementToken=record.baseline.locator.replacementToken} or nil,
        inspectionPolicy=inspectionPolicy}
end

local function intervalReasons(record, pre, baseline, options)
    local reasons = {}
    appendSnapshotExclusions(record, pre, options, reasons)
    appendSnapshotExclusions(record, baseline, options, reasons)
    if record.origin ~= "natural" then addReason(reasons, "non_natural_or_unknown_container_origin") end
    if record.claimed then addReason(reasons, "claim_or_protection") end
    if record.constructed then addReason(reasons, "construction") end
    if options.excludeOwnStorage and record.ownStorage then addReason(reasons, "own_storage_excluded_from_learning") end
    if record.identityQuality ~= "verified" then addReason(reasons, "unverified_identity") end
    if pre.sync ~= "verified" or baseline.sync ~= "verified" then addReason(reasons, "synchronization_unverified") end
    if Tables.any(pre.transformations) or Tables.any(baseline.transformations) then addReason(reasons, "observable_transformation") end
    if record.unresolvedOwnAction then addReason(reasons, "unresolved_own_action") end
    if pre.sessionId == baseline.sessionId and pre.sessionMs < baseline.sessionMs then addReason(reasons, "monotonic_clock_discontinuity") end
    if pre.sessionId == baseline.sessionId and pre.worldClockGeneration ~= baseline.worldClockGeneration then addReason(reasons, "game_clock_discontinuity") end
    if pre.rulesSignature ~= baseline.rulesSignature then addReason(reasons, "rules_generation_changed") end
    if pre.inspectionPolicy ~= baseline.inspectionPolicy then addReason(reasons, "inspection_policy_changed") end
    return reasons
end

local function baselineForecasts(self, record, baseline, rules)
    if baseline.runtimeMode=="multiplayer" then return end
    self.state.learning=Learning.retireForecasts(self.state.learning,record.forecasts,"fresh_baseline_admitted")
    record.forecasts = {}
    record.ruleStatus = Learning.ruleStatus(rules, {gameHours=baseline.gameHours, lastVisitGameHours=baseline.gameHours})
    if record.excluded or not self.options.inference or not self.options.learning
        or self.options.excludeOwnStorage and record.ownStorage or Tables.any(baseline.intervalExclusions) then return end
    for _, elapsed in ipairs({3, 12, 48, 120, 192}) do
        local context = intervalContext(record, rules, baseline.gameHours, baseline.gameHours + elapsed, self.options)
        context.gameHours, context.sessionMs, context.baselineId = baseline.gameHours, baseline.sessionMs, baseline.id
        context.createdCapture=copy(baseline.capture);context.storedCapture=copy(baseline.capture)
        local upper=elapsed<6 and 6 or elapsed<24 and 24 or elapsed<72 and 72 or elapsed<168 and 168 or math.huge
        context.expiresGameHours=math.min(baseline.gameHours+upper,baseline.gameHours+self.options.retentionDays*24,
            (self.state.learningCreatedGameHours or baseline.gameHours)+self.options.aggregateDays*24)
        context.id = record.id .. "|" .. baseline.id .. "|" .. Learning.elapsedBucket(elapsed) .. "|" .. context.contaminationContext
        local forecast, model, ledger = Learning.forecast(self.state.learning, context, self.state.revisitLineages)
        retainLearningModel(self, model, ledger)
        self.state.learningCreatedGameHours = self.state.learningCreatedGameHours or baseline.gameHours
        record.forecastGeneration = self.state.forecastGeneration
        if not forecast.id then return forecast.reason or "forecast_not_retained" end
        record.forecasts[Learning.elapsedBucket(elapsed)] = {id=forecast.id,baselineId=baseline.id}

    end
end

local function prepareRules(self, rules)
    rules = rules or {}
    if type(rules) ~= "table" then return nil, "invalid_memory_rules" end
    local options = {}
    for _, supplied in ipairs({rules.memoryOptions or {}, rules.learningOptions or {}}) do
        if type(supplied) ~= "table" then return nil, "invalid_memory_options" end
        for name, value in pairs(supplied) do options[name] = value end
    end
    local changed, reason = self:configure(options)
    if reason then return nil, reason end
    return effectiveRules(boundedRules(rules, self.options.maxHypotheses), self.options), nil, changed
end

local function transitionRules(self, context, rules, changes)
    local state = self.state
    local signature = rules.signature or rules.rulesSignature or "unknown"
    local previous = state.rulesSignature
    local changed = previous and previous ~= signature
    if changed and self.detectionWindow then self:_finishDetection(context.capture or self.latestInspectionCapture or self.detectionWindow.lastCapture,"rules_generation_changed") end
    if changed then self:_endFullAttempt("rules_generation_changed",context.capture or self.latestInspectionCapture) end
    state.scopeId, state.rulesSignature = context.scopeId, signature
    if previous and previous ~= signature then
        state.forecastGeneration = state.forecastGeneration + 1
        for _, id in ipairs(state.order) do self:_dropDetection(state.containers[id],"rules_generation_changed") end
    end
    retainLearningModel(self, Learning.revisitGeneration(state.learning, context.scopeId, signature))
    if changed then
        state.revision = state.revision + 1
        changes.changed, changes.recordsChanged = true, true
    end
    return signature
end

function Memory:updateRules(context, rules)
    local changes = {changed=false, recordsChanged=false, diagnostics={}}
    if type(context) ~= "table" or type(context.scopeId) ~= "string" or not finite(context.gameHours) then
        changes.diagnostics[1] = "invalid_memory_rules_context"
        return changes
    end
    if self.state.scopeId and self.state.scopeId ~= context.scopeId then
        changes.diagnostics[1] = "memory_scope_mismatch_use_separate_profile"
        return changes
    end
    local prepared, reason, configured = prepareRules(self, rules)
    if not prepared then changes.diagnostics[1] = reason; return changes end
    changes.changed, changes.recordsChanged = configured, configured
    transitionRules(self, context, prepared, changes)
    return changes
end

function Memory:accept(sample, rules)
    local changes = {changed=false, recordsChanged=false, diagnostics={}}
    local prepared, reason = prepareRules(self, rules)
    if not prepared then changes.diagnostics[1] = reason; return changes end
    rules = prepared
    if type(sample) ~= "table" or sample.visible ~= true or type(sample.scopeId) ~= "string"
        or type(sample.locator) ~= "table" or not finite(sample.gameHours) or not finite(sample.sessionMs) then
        changes.diagnostics[1] = "sample_not_legitimately_visible_or_missing_clock"
        return changes
    end
    if self.state.scopeId and self.state.scopeId ~= sample.scopeId then
        changes.diagnostics[1] = "memory_scope_mismatch_use_separate_profile"
        return changes
    end
    if not included(sample, self.options) then
        changes.diagnostics[1] = "container_type_disabled"
        return changes
    end
    local counts, fingerprint, total, itemTypes = normalizedCounts(sample.counts)
    if not counts and sample.counts ~= nil then changes.diagnostics[1] = fingerprint; return changes end
    if not counts then
        fingerprint, itemTypes = "counts-unavailable", 0
        if finite(sample.directCount) and sample.directCount >= 0 and sample.directCount == math.floor(sample.directCount) then
            total = sample.directCount
            fingerprint = total == 0 and "direct-empty" or "direct-nonempty"
        end
    end
    local observedEmpty
    if total ~= nil then observedEmpty = total == 0 end
    if not self.options.itemDetail then
        counts, fingerprint, itemTypes = nil, opaqueFingerprint(fingerprint), 0
    end
    local record, reason = self:_resolve(sample)
    if not record then changes.diagnostics[1] = reason; return changes end
    local expired = expireModel(self.state, self.options, sample.gameHours)
    if record.baseline and finite(record.lastGameHours)
        and sample.gameHours - record.lastGameHours >= self.options.retentionDays * 24 then
        forgetDetails(self.state, record, "observation_game_day_lifetime", false)
        expired = true
    end
    if expired then
        self.state.revision = self.state.revision + 1
        changes.changed, changes.recordsChanged = true, true
    end
    changes.containerId = record.id
    local rulesSignature = transitionRules(self, sample, rules, changes)
    local function pendingResult()
        if self:_boundDetails(record.id) then
            self.state.revision = self.state.revision + 1
            changes.changed, changes.recordsChanged = true, true
        end
        return changes
    end
    if record.excluded then changes.diagnostics[1] = "container_excluded"; return changes end
    local newInspection = isNewInspection(record, sample) or (record.pending and record.pending.newInspection == true)
    local minimum = finite(rules.minimumInspectionMs) and math.max(0, rules.minimumInspectionMs) or self.options.dwellMs
    if newInspection and minimum > 0 then
        local token = sample.inspectionId or sample.visitId or "implicit"
        if not record.dwell or record.dwell.token ~= token or sample.sessionMs < record.dwell.firstSessionMs
            or record.dwell.sessionId ~= sample.sessionId then
            local started = sample.sessionMs
            if finite(sample.inspectionStartedSessionMs) and sample.inspectionStartedSessionMs >= 0
                and sample.inspectionStartedSessionMs <= sample.sessionMs then started = sample.inspectionStartedSessionMs end
            record.dwell = {token=token, firstSessionMs=started, sessionId=sample.sessionId}
        end
    end
    local previousSeenMs, previousSeenHours, previousSessionId = record.lastSeenSessionMs, record.lastSeenGameHours, record.lastSessionId
    record.lastSeenSessionMs, record.lastSeenGameHours, record.lastSessionId = sample.sessionMs, sample.gameHours, sample.sessionId
    local function invalidateForecasts()
        local exclusions = record.baseline and (record.baseline.intervalExclusions or {})
        local previousCount = exclusions and #exclusions or 0
        if exclusions then
            appendSnapshotExclusions(record, sample, self.options, exclusions)
            if sample.countsComplete == false then addReason(exclusions, "incomplete_direct_item_counts") end
            appendClockExclusions(exclusions, sample, previousSeenMs, previousSeenHours, previousSessionId)
            record.baseline.intervalExclusions = exclusions
        end
        if record.inspected and not record.needsForecast or exclusions and #exclusions > previousCount then
            self:_dropDetection(record,"baseline_invalidated")
            self.forecastAccountingDirty = true
            self.state.revision = self.state.revision + 1
            changes.changed, changes.recordsChanged = true, true
        end
    end
    if sample.sync ~= "verified" and sample.sync ~= "stabilized" then
        invalidateForecasts()
        record.pending = {fingerprint=fingerprint, firstSessionMs=record.pending and record.pending.fingerprint == fingerprint
            and record.pending.firstSessionMs or sample.sessionMs, samples=record.pending and record.pending.fingerprint == fingerprint
            and record.pending.samples + 1 or 1, reason="synchronization_incomplete", newInspection=newInspection}
        changes.inspection = "incomplete"
        return pendingResult()
    end
    if (sample.pendingTransfers or 0) > 0 or sample.settled == false then
        invalidateForecasts()
        record.pending = {fingerprint=fingerprint, firstSessionMs=sample.sessionMs, samples=1,
            reason="transactions_unsettled", newInspection=newInspection}
        changes.inspection = "pending_transfer"
        return pendingResult()
    end
    if newInspection and record.dwell and sample.sessionMs - record.dwell.firstSessionMs < minimum then
        invalidateForecasts()
        record.pending = {fingerprint=fingerprint, firstSessionMs=record.dwell.firstSessionMs,
            samples=1, reason="inspection_dwell_pending", newInspection=true}
        changes.inspection = "inspection_dwell_pending"
        return pendingResult()
    end
    local clockRollback = finite(previousSeenHours) and sample.gameHours < previousSeenHours
        or previousSessionId == sample.sessionId and finite(previousSeenMs) and sample.sessionMs < previousSeenMs
        or record.baseline and record.baseline.sessionId==sample.sessionId and record.baseline.worldClockGeneration~=sample.worldClockGeneration
    if record.lastFingerprint == fingerprint and sameObservation(record, sample, rules)
        and not clockRollback and not newInspection and not record.pending and not record.needsForecast
        and (record.forecastGeneration == self.state.forecastGeneration or not Tables.any(record.forecasts)) then
        changes.inspection = "coalesced"
        return changes
    end
    self.state.revision = self.state.revision + 1
    local pre = snapshot(sample, counts, fingerprint, counts and total or nil, self.state.revision)
    if not counts then
        pre.instanceIds = nil
        pre.transformations = {}
    end
    pre.rulesSignature = rulesSignature
    pre.inspectionPolicy = rules.inspectionPolicy or "ordinary_gameplay"
    pre.eligibilityEvidence, pre.buildingId = rules.eligibilityEvidence or "unknown", record.buildingId
    pre.dependenceClusterId = record.learningClusterCandidateId
    pre.dependenceGeometry = record.learningClusterGeometry
    pre.ownStorage = record.ownStorage
    pre.intervalExclusions = {}
    if not newInspection and record.baseline then
        local baseline = record.baseline
        local reconciled = baseline.awaitingOwnReconciliation and not record.unresolvedOwnAction
            and baseline.fingerprint == fingerprint and pre.gameHours >= baseline.gameHours
            and pre.sessionId == baseline.sessionId and pre.sessionMs >= baseline.sessionMs
            and pre.rulesSignature == baseline.rulesSignature and pre.inspectionPolicy == baseline.inspectionPolicy
            and pre.locator.replacementToken == baseline.locator.replacementToken
            and empiricalFixtureSnapshot(record, pre, pre.inspectionPolicy)
        appendSnapshotExclusions(record, baseline, self.options, pre.intervalExclusions, reconciled)
    end
    appendClockExclusions(pre.intervalExclusions, sample, previousSeenMs, previousSeenHours, previousSessionId)
    if record.baseline and record.baseline.sessionId==sample.sessionId and record.baseline.worldClockGeneration~=sample.worldClockGeneration then
        addReason(pre.intervalExclusions,"game_clock_discontinuity")
    end
    if record.unresolvedOwnAction then addReason(pre.contamination, "unresolved_own_action") end
    local priorBaseline = record.baseline
    record.pending, record.dwell = nil, nil
    if newInspection then
        record.inspectionId = sample.inspectionId or sample.visitId or "inspection-" .. self.state.revision
        record.pre = copy(pre)
        record.journal = {}
        record.changedSinceObservation = false
        if sample.runtimeMode~="multiplayer" and priorBaseline and type(priorBaseline.counts) == "table" and counts and pre.gameHours > priorBaseline.gameHours then
            local net = diff(priorBaseline.counts, pre.counts)
            local interval = intervalContext(record, rules, priorBaseline.gameHours, pre.gameHours, self.options, pre)
            interval.id = record.id .. "|" .. priorBaseline.id .. "|" .. pre.id
            interval.baselineId, interval.preSnapshotId = priorBaseline.id, pre.id
            interval.outcome, interval.added, interval.removed = net.added > 0, net.added, net.removed
            interval.addedById, interval.removedById = net.addedById, net.removedById
            interval.detailsNotRetained = net.detailsNotRetained
            interval.sync, interval.identityQuality, interval.origin = pre.sync, record.identityQuality, record.origin
            interval.contamination = intervalReasons(record, pre, priorBaseline, self.options)
            interval.countSemanticsVerified = pre.countSemanticsVerified and priorBaseline.countSemanticsVerified
            interval.preCount = priorBaseline.count
            interval.preCountKnownUntouched = sample.preCountKnownUntouched == true
            interval.naturalConfirmed = sample.naturalConfirmed == true
            local attempt=record.fullAttempt
            interval.forecastId=attempt and attempt.forecastId
            interval.startCapture=attempt and attempt.startCapture
            interval.opportunityReserved=attempt and attempt.opportunityReserved
            interval.windowId=attempt and attempt.windowId or interval.windowId
            if attempt and attempt.admissionReason then addReason(interval.contamination,attempt.admissionReason) end
            local learning
            if self.options.inference and self.options.learning then
                local model
                local ledger
                model, learning, ledger = Learning.updateRevisit(self.state.learning, interval, self.state.revisitLineages)
                retainLearningModel(self, model, ledger)
                self.state.learningCreatedGameHours = self.state.learningCreatedGameHours or pre.gameHours
                if model and model.mechanics and interval.evidenceBasis ~= "loaded_fixture_empirical"
                    and rules.hypothesisBoundaryReached then model.mechanics.boundaryReached = true end
            else
                learning = {accepted=false, reason=self.options.inference and "learning_disabled" or "inference_disabled"}
            end
            interval.rules = nil
            interval.learning = learning
            if record.fullAttempt then
                record.fullAttempt.result="completed";record.fullAttempt.learning=copy(learning)
                self.state.learning=Learning.finishAttempt(self.state.learning,record.fullAttempt)
                record.fullAttempt=nil;self.fullAttemptRecord=nil
            end
            interval.classification = net.added > 0 and "new_contents_observed_cause_uncertain"
                or net.removed > 0 and "net_removals_observed" or "no_detectable_type_count_change"
            interval.eventTime = {lower=priorBaseline.gameHours, upper=pre.gameHours,
                meaning="change_detected_between_observations_not_exact_event_time"}
            record.changedSinceObservation = net.added > 0 or net.removed > 0
            if self.options.observationLog then append(record.changes, interval, MAX_JOURNAL) end
            changes.interval = copy(interval)
        elseif priorBaseline and pre.gameHours < priorBaseline.gameHours then
            addReason(pre.contamination, "game_clock_discontinuity")
            changes.diagnostics[#changes.diagnostics + 1] = "game_clock_discontinuity_not_a_revisit_trial"
        elseif priorBaseline and (not counts or type(priorBaseline.counts) ~= "table") then
            changes.diagnostics[#changes.diagnostics + 1] = "baseline_contents_not_retained_not_a_revisit_trial"
        end
    elseif record.pre and fingerprint ~= record.lastFingerprint then
        local ownExpected = record.baseline and record.baseline.fingerprint == fingerprint
        if not ownExpected then
            addReason(pre.contamination, "contents_changed_during_same_inspection")
            changes.diagnostics[#changes.diagnostics + 1] = "same_inspection_change_not_an_independent_revisit"
        end
    end
    appendSnapshotExclusions(record, pre, self.options, pre.intervalExclusions)
    pre.role = "baseline"
    pre.ownTransfers = self.options.observationLog and copy(record.journal) or {}
    self.state.retainedItemTypes = self.state.retainedItemTypes - (record.itemTypes or 0) + itemTypes
    record.baseline, record.itemTypes = pre, itemTypes
    record.inspected, record.contentsRemembered, record.observedEmpty = true, counts ~= nil, observedEmpty
    record.retention = counts and "retained" or "not_retained"
    record.detailRetention = counts and "retained" or self.options.itemDetail and "direct_counts_unavailable" or "item_detail_disabled"
    record.entered = record.entered or sample.entered == true
    record.lastGameHours, record.lastSessionMs, record.lastFingerprint = sample.gameHours, sample.sessionMs, fingerprint
    record.sync, record.uncertainty = sample.sync, sample.sync == "verified" and "unseen_changes_possible" or "bounded_stabilization_not_verified_sync"
    if not counts then record.uncertainty = record.uncertainty .. ";contents_not_retained" end
    record.unresolvedOwnAction = nil
    local forecastReason = baselineForecasts(self, record, pre, rules)
    if forecastReason then changes.diagnostics[#changes.diagnostics + 1] = forecastReason end
    record.rulesSignature = rulesSignature
    record.needsForecast = nil
    self:_boundDetails(record.id)
    self:_boundAggregates(record.id)
    changes.changed, changes.recordsChanged, changes.inspection = true, true, sample.sync
    changes.forecasts, changes.sourceClass = displayedForecasts(publicForecasts(self, record), self.options), "observation"
    changes.previousSeen = {sessionMs=previousSeenMs, gameHours=previousSeenHours}
    return changes
end

local function captureClock(capture)
    return type(capture)=="table" and capture.quality=="raw_getTimestampMs"
        and finite(capture.rawMs) and finite(capture.gameHours) and finite(capture.ordinal)
end

function Memory:transfer(action)
    if type(action) ~= "table" or action.confirmed ~= true or not action.id then
        return {changed=false, reason="transfer_not_confirmed_or_missing_signed_deltas"}
    end
    local state = self.state
    local actionId = tostring(action.id)
    if action.scopeId and state.scopeId and action.scopeId ~= state.scopeId then return {changed=false, reason="transfer_scope_mismatch"} end
    if state.actionIds[actionId] then return {changed=false, reason="transfer_already_recorded"} end
    local id = action.containerId
    if not id and type(action.locator) == "table" then
        local slot = slotKey(action.scopeId or state.scopeId, action.locator)
        id = slot and state.slots[slot]
    end
    local record = id and state.containers[id]
    if not record or record.excluded or record.quarantined then return {changed=false, reason="transfer_baseline_unavailable"} end
    if action.playerOrigin == false or action.source == "foreign" then return {changed=false, reason="not_confirmed_own_transfer"} end
    if record.scopeId ~= state.scopeId or record.slot and state.slots[record.slot] ~= record.id then
        return {changed=false, reason="transfer_baseline_unavailable"}
    end
    if action.locator ~= nil and (type(action.locator) ~= "table"
        or identityKey(record.scopeId, action.locator, record.identityQuality, record.origin) ~= record.identityKey
        or slotKey(record.scopeId, action.locator) ~= record.slot) then
        return {changed=false, reason="transfer_locator_mismatch"}
    end
    local capture = type(action.capture) == "table" and action.capture or {sessionId=action.sessionId,
        rawMs=action.rawMs,ordinal=action.ordinal,gameHours=action.gameHours,sessionMs=action.sessionMs}
    for _, name in ipairs({"rawMs", "ordinal", "gameHours", "sessionMs", "worldClockGeneration"}) do
        if capture[name] ~= nil and not finite(capture[name]) then capture = {}; break end
    end
    local function endAttempts()
        if record.fullAttempt then self:_endFullAttempt("known_own_action", capture) end
        if self.detectionWindow and self.detectionWindow.containerId == record.id then
            self:_finishDetection(capture, "known_own_action")
        end
    end
    local ordered = captureClock(capture) and type(capture.sessionId) == "string" and capture.sessionId ~= ""
        and finite(capture.sessionMs) and finite(capture.worldClockGeneration) and type(capture.paused) == "boolean"
        and (capture.discontinuity == nil or type(capture.discontinuity) == "boolean")
        and (capture.worldDiscontinuity == nil or type(capture.worldDiscontinuity) == "boolean")
        and (self.inspectionEventSession ~= capture.sessionId
        or capture.ordinal > (self.lastInspectionEventOrdinal or 0))
    if ordered then
        self:observeInspection({{kind="OwnAction",phase="confirmed",actionId=action.id,locator=record.locator,
            deltas=action.deltas,capture=capture}},self.inspectionRules or {})
    else endAttempts() end
    local function unresolved(reason)
        endAttempts()
        state.learning = Learning.retireForecasts(state.learning, record.forecasts, "known_own_action")
        self:_dropDetection(record, "unresolved_own_action")
        if not record.unresolvedOwnAction then state.revision=state.revision+1 end
        record.unresolvedOwnAction, record.needsForecast = true, true
        if record.baseline then
            local exclusions = record.baseline.intervalExclusions or {}
            addReason(exclusions, "unresolved_own_action")
            record.baseline.intervalExclusions = exclusions
        end
        self:_refreshDetailBytes(record)
        return {changed=false,stateChanged=true,containerId=record.id,reason=reason}
    end
    if not record.baseline then return unresolved("transfer_baseline_unavailable") end
    if type(record.baseline.counts) ~= "table" then return unresolved("transfer_baseline_contents_not_retained") end
    if action.gameHours ~= nil and not finite(action.gameHours) then return unresolved("invalid_transfer_clock") end
    if action.sessionMs ~= nil and not finite(action.sessionMs) then return unresolved("invalid_transfer_clock") end
    if type(action.deltas) ~= "table" then return unresolved("transfer_not_confirmed_or_missing_signed_deltas") end
    local confirmedAfter, confirmedFingerprint
    if action.afterCounts then
        confirmedAfter, confirmedFingerprint = normalizedCounts(action.afterCounts)
        if not confirmedAfter then return unresolved("invalid_transfer_snapshot") end
    end
    local alreadyApplied = confirmedAfter and confirmedFingerprint == record.baseline.fingerprint
    local counts = copy(record.baseline.counts)
    for itemId, delta in pairs(action.deltas) do
        if type(itemId) ~= "string" or not finite(delta) or delta ~= math.floor(delta) then return unresolved("invalid_transfer_delta") end
        if not alreadyApplied then
            local nextCount = (counts[itemId] or 0) + delta
            if nextCount < 0 then return unresolved("transfer_delta_conflicts_with_baseline") end
            counts[itemId] = nextCount > 0 and nextCount or nil
        end
    end
    if action.sessionId and record.baseline.sessionId and action.sessionId ~= record.baseline.sessionId then
        return unresolved("transfer_clock_session_mismatch")
    end
    if finite(action.sessionMs) and action.sessionMs < record.baseline.sessionMs then
        return unresolved("transfer_older_than_baseline")
    end
    local normalized, fingerprint, total, itemTypes = normalizedCounts(counts)
    if not normalized then return unresolved(fingerprint) end
    if action.beforeCounts or action.afterCounts then
        local before, beforeFingerprint = normalizedCounts(action.beforeCounts or record.baseline.counts)
        local after, afterFingerprint, afterTotal, afterTypes
        if action.afterCounts then after, afterFingerprint, afterTotal, afterTypes = normalizedCounts(action.afterCounts) end
        if not before or (action.afterCounts and not after) then return unresolved("invalid_transfer_snapshot") end
        if action.beforeCounts and after then
            local expected = copy(before)
            for itemId, delta in pairs(action.deltas) do
                local nextCount = (expected[itemId] or 0) + delta
                if nextCount < 0 then return unresolved("confirmed_transfer_snapshots_conflict") end
                expected[itemId] = nextCount > 0 and nextCount or nil
            end
            local _, expectedFingerprint = normalizedCounts(expected)
            if expectedFingerprint ~= afterFingerprint then return unresolved("confirmed_transfer_snapshots_conflict") end
        end
        if after and record.baseline.fingerprint == afterFingerprint then
            normalized, fingerprint, total, itemTypes = after, afterFingerprint, afterTotal, afterTypes
        elseif record.baseline.fingerprint ~= beforeFingerprint then
            return unresolved("transfer_snapshot_does_not_match_baseline")
        elseif after and fingerprint ~= afterFingerprint then
            return unresolved("transfer_deltas_do_not_match_confirmed_snapshot")
        end
    end
    state.actionIds[actionId] = true
    local removed = append(state.actionOrder, actionId, MAX_ACTIONS)
    if removed then state.actionIds[removed] = nil end
    state.revision = state.revision + 1
    local journalDeltas, detailCount = {}, 0
    for itemId, delta in pairs(action.deltas) do
        detailCount = detailCount + 1
        if detailCount <= MAX_CHANGE_TYPES then journalDeltas[itemId] = delta end
    end
    local entry = {id=actionId, deltas=journalDeltas, detailsNotRetained=detailCount > MAX_CHANGE_TYPES,
        confirmed=true, playerOrigin=true,
        gameHours=action.gameHours, sessionMs=action.sessionMs, source=action.source or "confirmed_player_transfer"}
    if self.options.observationLog then append(record.journal, entry, MAX_JOURNAL) end
    local baseline = copy(record.baseline)
    baseline.id, baseline.counts, baseline.fingerprint, baseline.count = "snapshot-" .. state.revision, normalized, fingerprint, total
    baseline.role, baseline.ownTransfers = "baseline", copy(record.journal)
    baseline.countSource = confirmedAfter and "confirmed_own_transfer_snapshot" or "confirmed_own_transfer_adjustment"
    baseline.awaitingOwnReconciliation = true
    baseline.gameHours, baseline.sessionMs = action.gameHours or baseline.gameHours, action.sessionMs or baseline.sessionMs
    record.baseline, record.lastFingerprint = baseline, fingerprint
    state.retainedItemTypes = state.retainedItemTypes - (record.itemTypes or 0) + itemTypes
    record.itemTypes = itemTypes
    record.lastGameHours, record.lastSessionMs, record.observedEmpty = baseline.gameHours, baseline.sessionMs, confirmedAfter and total == 0
    self:_dropDetection(record,"known_own_action")
    self:_boundDetails(record.id)
    self:_boundAggregates(record.id)
    return {changed=true, recordsChanged=true, containerId=record.id, baselineId=baseline.id,
        meaning="confirmed_own_action_not_restock_evidence"}
end

function Memory:observeVisit(point, clock)
    if type(point) ~= "table" or not finite(point.x) or not finite(point.y) or type(clock) ~= "table"
        or not finite(clock.gameHours) then return {changed=false, reason="invalid_visit"} end
    local scopeId = clock.scopeId or self.state.scopeId
    if not scopeId then return {changed=false, reason="visit_scope_unknown"} end
    if self.state.scopeId and self.state.scopeId ~= scopeId then return {changed=false, reason="visit_scope_mismatch"} end
    self.state.scopeId = scopeId
    local buildingId = point.buildingId or clock.buildingId
    local id = buildingId and join({scopeId, "building", buildingId})
        or join({scopeId, "visited_cell", point.mapId or "world", math.floor(point.x / 10), math.floor(point.y / 10), point.z or 0})
    local visit = self.state.visits[id]
    if not visit then
        if #self.state.visitOrder >= MAX_VISITS then
            local evictIndex
            for index, candidateId in ipairs(self.state.visitOrder) do
                if not protected(self.state.visits[candidateId]) then evictIndex = index; break end
            end
            if not evictIndex then return {changed=false, reason="protected_visit_capacity_export_or_raise_limit"} end
            self.state.visits[table.remove(self.state.visitOrder, evictIndex)] = nil
            self.state.retention.evictedVisits = self.state.retention.evictedVisits + 1
        end
        visit = {id=id, point=copy(point), buildingId=buildingId, entered=true,
            firstGameHours=clock.gameHours, lastGameHours=clock.gameHours, sourceClass="observation",
            completeContainerInventory=false}
        self.state.visits[id], self.state.visitOrder[#self.state.visitOrder + 1] = visit, id
    elseif visit.lastGameHours == clock.gameHours or (finite(clock.sessionMs) and finite(visit.lastSessionMs)
        and clock.sessionMs >= visit.lastSessionMs and clock.sessionMs - visit.lastSessionMs < 30000
        and clock.gameHours - visit.lastGameHours < 1) then return {changed=false, reason="coalesced_visit"} end
    visit.lastGameHours, visit.lastSessionMs = clock.gameHours, clock.sessionMs
    self.state.revision = self.state.revision + 1
    return {changed=true, recordsChanged=true, visitId=id, entered=true, inspected=false}
end

function Memory:annotate(id, annotation)
    local record = self.state.containers[id] or self.state.tombstones[id] or self.state.visits[id]
    if not record or type(annotation) ~= "table" then return false, "memory_record_unavailable" end
    if annotation.note ~= nil and (type(annotation.note) ~= "string" or #annotation.note > 8192) then return false, "invalid_memory_note" end
    if annotation.reminderGameHours ~= nil and annotation.reminderGameHours ~= false
        and not finite(annotation.reminderGameHours) then return false, "invalid_memory_reminder" end
    if annotation.note ~= nil then
        record.note = annotation.note
    end
    if annotation.bookmark ~= nil then record.bookmark = annotation.bookmark == true end
    if annotation.ownStorage ~= nil then
        self:_dropDetection(record,"own_storage_changed")
        record.ownStorage = annotation.ownStorage == true
        record.needsForecast = true
    end
    if annotation.reminderGameHours == false then
        record.reminderGameHours, record.lastReminderGameHours, record.reminderNotifiedFor = nil, nil, nil
    elseif annotation.reminderGameHours ~= nil then
        if annotation.reminderGameHours ~= record.reminderGameHours then
            record.lastReminderGameHours, record.reminderNotifiedFor = nil, nil
        end
        record.reminderGameHours = annotation.reminderGameHours
    end
    self:_boundAggregates(record.id)
    self.state.revision = self.state.revision + 1
    return true
end

function Memory:setManual(id, complete)
    local record = self.state.containers[id] or self.state.tombstones[id] or self.state.visits[id]
    if not record then return false, "memory_record_unavailable" end
    record.manualComplete = complete == true
    self.state.revision = self.state.revision + 1
    return true
end

function Memory:exclude(id, excluded)
    local record = self.state.containers[id] or self.state.tombstones[id] or self.state.visits[id]
    if not record then return false, "memory_record_unavailable" end
    record.excluded = excluded == true
    if record.excluded then self:_dropDetection(record,"container_excluded");record.pending = nil; record.forecasts = {} end
    if self.state.containers[id] then self:_refreshDetailBytes(record); self:_boundAggregates(id) end
    self.state.revision = self.state.revision + 1
    return true
end

local function expireJournal(list, cutoff)
    local changed = false
    for index=#list, 1, -1 do
        local observed = list[index].gameHours or list[index].upperHours
        if not finite(observed) or observed <= cutoff then table.remove(list, index); changed = true end
    end
    return changed
end

function Memory:maintain(clock, maxOps)
    if type(clock) ~= "table" or not finite(clock.gameHours) or not finite(maxOps) or maxOps < 1 then
        return {changed=false, processed=0, reason="invalid_memory_maintenance_clock_or_budget"}
    end
    if clock.scopeId and self.state.scopeId and clock.scopeId ~= self.state.scopeId then
        return {changed=false, processed=0, reason="memory_maintenance_scope_mismatch"}
    end
    local state, changed, processed = self.state, false, 0
    if state.learning then
        for _,forecast in pairs(state.learning.forecasts) do
            if not forecast.evaluated and forecast.expiresGameHours and clock.gameHours>=forecast.expiresGameHours then
                forecast.evaluated=true;forecast.evaluation={status="expired",reason="unvisited_expiry"}
                self:_detectionCount("expiredUnvisited");changed=true
            end
        end
    end
    local cutoff = clock.gameHours - self.options.retentionDays * 24
    if expireModel(state, self.options, clock.gameHours) then changed = true end
    local total = #state.order + #state.visitOrder
    local budget = math.min(math.floor(maxOps), total)
    while processed < budget do
        local index = self.maintenanceIndex
        if index > total then index = 1 end
        self.maintenanceIndex, processed = index + 1, processed + 1
        local record = index <= #state.order and state.containers[state.order[index]]
            or state.visits[state.visitOrder[index - #state.order]]
        if record then
            if finite(record.lastGameHours) and record.lastGameHours <= cutoff
                and (record.retention ~= "not_retained" or record.detailRetention == "item_detail_disabled"
                    or record.detailRetention == "direct_counts_unavailable") then
                if index <= #state.order then forgetDetails(state, record, "observation_game_day_lifetime", false)
                else record.retention = "not_retained" end
                changed = true
            end
            if record.pre and record.pre.gameHours <= cutoff then record.pre = nil; changed = true end
            if record.journal then
                if expireJournal(record.journal, cutoff) then changed = true end
                if expireJournal(record.changes, cutoff) then changed = true end
                if record.baseline and expireJournal(record.baseline.ownTransfers, cutoff) then changed = true end
                if record.pre and expireJournal(record.pre.ownTransfers, cutoff) then changed = true end
            end
            if index <= #state.order then self:_refreshDetailBytes(record); self:_boundAggregates(record.id) end
        end
    end
    if changed then self:_boundAggregates() end
    if changed then state.revision = state.revision + 1 end
    return {changed=changed, recordsChanged=changed, processed=processed,
        timeBasis="game_days_24_game_hours", nextIndex=self.maintenanceIndex}
end

function Memory:dueReminders(clock, maxOps)
    local result = {changed=false, processed=0, notifications={}, timeBasis="game_hours"}
    if type(clock) ~= "table" or not finite(clock.gameHours) or not finite(maxOps) or maxOps < 1 then
        result.reason = "invalid_reminder_clock_or_budget"
        return result
    end
    local state = self.state
    if clock.scopeId and state.scopeId and clock.scopeId ~= state.scopeId then
        result.reason = "reminder_scope_mismatch"
        return result
    end
    if not self.options.reminders then result.reason = "reminders_disabled"; return result end
    local containers, tombstones = #state.order, #state.tombstoneOrder
    local total = containers + tombstones + #state.visitOrder
    while result.processed < math.min(math.floor(maxOps), total) do
        local index = self.reminderIndex
        if index > total then index = 1 end
        self.reminderIndex, result.processed = index + 1, result.processed + 1
        local record
        if index <= containers then record = state.containers[state.order[index]]
        elseif index <= containers + tombstones then record = state.tombstones[state.tombstoneOrder[index - containers]]
        else record = state.visits[state.visitOrder[index - containers - tombstones]] end
        if record and finite(record.reminderGameHours) and not record.excluded and not record.quarantined then
            local due = record.reminderGameHours
            local ruleStatus = currentRuleStatus(self, record)
            if ruleStatus and finite(ruleStatus.firstPossibleGameHours) then
                due = math.max(due, ruleStatus.firstPossibleGameHours)
            end
            local last = record.reminderNotifiedFor == record.reminderGameHours and record.lastReminderGameHours or nil
            if clock.gameHours >= due and (not finite(last) or clock.gameHours - last >= self.options.notificationHours) then
                record.lastReminderGameHours, record.reminderNotifiedFor = clock.gameHours, record.reminderGameHours
                result.notifications[#result.notifications + 1] = {memoryId=record.id, point=copy(record.point),
                    note=record.note, dueGameHours=due, scheduledGameHours=record.reminderGameHours,
                    notifiedGameHours=clock.gameHours, meaning="revisit_reminder_not_verified_contents"}
                result.changed = true
            end
        end
    end
    if result.changed then state.revision = state.revision + 1 end
    result.nextIndex = self.reminderIndex
    return result
end

local function buildingCounts(state)
    local result = {}
    local entered = {}
    for _, id in ipairs(state.visitOrder) do
        local visit = state.visits[id]
        if visit and visit.buildingId then entered[visit.buildingId] = true end
    end
    for _, id in ipairs(state.order) do
        local record = state.containers[id]
        if record and record.buildingId and not record.quarantined then
            local name = record.buildingId
            local counts = result[name] or {knownContainers=0, inspectedKnownContainers=0,
                observedEmptyKnownContainers=0, manualCompleteKnownContainers=0,
                entered=entered[name] == true, completeContainerInventory=false}
            counts.knownContainers = counts.knownContainers + 1
            if record.inspected then counts.inspectedKnownContainers = counts.inspectedKnownContainers + 1 end
            if record.observedEmpty then counts.observedEmptyKnownContainers = counts.observedEmptyKnownContainers + 1 end
            if record.manualComplete then counts.manualCompleteKnownContainers = counts.manualCompleteKnownContainers + 1 end
            result[name] = counts
        end
    end
    return result
end

local function properties(record, buildings, options)
    local result = {memoryId=record.id, entered=record.entered == true, inspected=record.inspected == true,
        observedEmpty=record.observedEmpty == true, contentsRemembered=record.contentsRemembered == true,
        changedSinceObservation=record.changedSinceObservation == true, manualComplete=record.manualComplete == true,
        excluded=record.excluded == true, note=record.note, bookmark=record.bookmark,
        reminderGameHours=options.reminders and record.reminderGameHours or nil, remindersEnabled=options.reminders,
        ownStorage=record.ownStorage, origin=record.origin, containerClass=record.containerClass, containerKind=record.containerKind,
        buildingId=record.buildingId, sync=record.sync, identityQuality=record.identityQuality,
        retention=record.retention, detailRetention=record.detailRetention, lastGameHours=record.lastGameHours, lastSessionMs=record.lastSessionMs,
        sourceClass="observation", uncertainty=record.uncertainty or "history_not_retained",
        completeContainerInventory=false, quarantined=record.quarantined, quarantineReason=record.quarantineReason}
    local counts = record.buildingId and buildings[record.buildingId]
    if counts then for name, value in pairs(counts) do result[name] = value end end
    if record.retention == "not_retained" then
        result.observedEmpty, result.contentsRemembered, result.changedSinceObservation = record.observedEmpty, nil, nil
        if record.detailRetention == "item_detail_disabled" or record.detailRetention == "direct_counts_unavailable" then
            result.contentsRemembered = false
        end
    end
    return result
end

local function claim(record, id)
    return {id=id .. "|observation", sourceId="knoxatlas:private-memory", lineageId=record.id,
        evidence="observation", applicability=record.quarantined and "unknown" or "matched",
        certainty=record.sync or "not_retained", point=copy(record.point), locationId=record.buildingId,
        observedGameHours=record.lastGameHours, conditions={identityQuality=record.identityQuality,
            origin=record.origin, retention=record.retention, uncertainty=record.uncertainty}}
end

local function claims(record, id)
    local result = {claim(record, id)}
    if protected(record) then
        result[#result + 1] = {id=id .. "|annotation", sourceId="knoxatlas:private-annotations", lineageId=record.id,
            evidence="annotation", applicability="matched", certainty="user_annotation", point=copy(record.point),
            conditions={manualComplete=record.manualComplete, note=record.note, bookmark=record.bookmark,
                reminderGameHours=record.reminderGameHours, excluded=record.excluded, ownStorage=record.ownStorage}}
    end
    return result
end

function Memory:records()
    local result, state = {}, self.state
    local buildings = buildingCounts(state)
    for _, id in ipairs(state.order) do
        local record = state.containers[id]
        if record then
            local entityId = "memory:" .. id
            local containerProperties = properties(record, buildings, self.options)
            containerProperties.forecasts = displayedForecasts(publicForecasts(self, record), self.options)
            containerProperties.ruleStatus = copy(currentRuleStatus(self, record))
            containerProperties.estimateDisplay = self.options.estimateDisplay
            containerProperties.localInspection=copy(record.detectionTerminal)
            containerProperties.lastChange = copy(record.changes and record.changes[#record.changes])
            result[#result + 1] = {id=entityId, kind="memory_container", name=record.containerClass .. " memory",
                aliases={record.containerClass}, properties=containerProperties,
                claims=claims(record, entityId), relationIds={}, definitionSignature="memory-" .. state.revision}
            if self.options.itemDetail and record.baseline and type(record.baseline.counts) == "table"
                and not record.excluded and not record.quarantined then
                for _, itemId in ipairs(sortedKeys(record.baseline.counts)) do
                    local count = record.baseline.counts[itemId]
                    local rememberedId = entityId .. "|item|" .. itemId
                    local itemProperties = properties(record, buildings, self.options)
                    itemProperties.itemId, itemProperties.count = itemId, count
                    itemProperties.containerId = entityId
                    itemProperties.countSemantics = record.baseline.countSemantics
                    itemProperties.currentContents = "last_observed_not_live"
                    result[#result + 1] = {id=rememberedId, kind="remembered_item", name=itemId,
                        aliases={itemId}, properties=itemProperties, claims=claims(record, rememberedId),
                        relationIds={}, definitionSignature="memory-" .. state.revision}
                end
            end
        end
    end
    for _, id in ipairs(state.tombstoneOrder) do
        local record = state.tombstones[id]
        if record then
            local entityId = "memory-not-retained:" .. id
            result[#result + 1] = {id=entityId, kind="memory_container", name="Container history not retained",
                aliases={}, properties=properties(record, buildings, self.options), claims=claims(record, entityId),
                relationIds={}, definitionSignature="memory-" .. state.revision}
        end
    end
    for _, id in ipairs(state.visitOrder) do
        local visit = state.visits[id]
        if visit then
            local entityId = "memory-visit:" .. id
            local value = copy(visit)
            value.remindersEnabled = self.options.reminders
            if not self.options.reminders then value.reminderGameHours = nil end
            value.inspected, value.contentsRemembered, value.observedEmpty = false, false, false
            value.manualComplete, value.memoryId = visit.manualComplete == true, id
            local counts = visit.buildingId and buildings[visit.buildingId]
            if counts then for name, count in pairs(counts) do value[name] = count end end
            result[#result + 1] = {id=entityId, kind="memory_visit", name=visit.buildingId and "Visited building" or "Visited area",
                aliases={}, properties=value, claims={{id=entityId .. "|observation", sourceId="knoxatlas:private-memory",
                    lineageId=id, evidence="observation", applicability="matched", certainty="entered_only",
                    point=copy(visit.point), observedGameHours=visit.lastGameHours, conditions={completeContainerInventory=false}}},
                relationIds={}, definitionSignature="memory-" .. state.revision}
        end
    end
    return result
end

function Memory:summary()
    local state = self.state
    local containers, inspected, empty, manual, quarantined = 0, 0, 0, 0, 0
    for _, id in ipairs(state.order) do
        local record = state.containers[id]
        if record then
            if record.quarantined then quarantined = quarantined + 1
            else
                containers = containers + 1
                if record.inspected then inspected = inspected + 1 end
                if record.observedEmpty then empty = empty + 1 end
                if record.manualComplete then manual = manual + 1 end
            end
        end
    end
    return {revision=state.revision, knownContainers=containers, inspectedKnownContainers=inspected,
        observedEmptyKnownContainers=empty, manualCompleteKnownContainers=manual,
        completeContainerInventory=false, quarantined=quarantined, buildings=buildingCounts(state),
        detection=copy(state.learning and self.selectedDetectionCohort and state.learning.groups[Learning.revisitKey(self.selectedDetectionCohort)]
            and state.learning.groups[Learning.revisitKey(self.selectedDetectionCohort)].coverage or {}),
        detectionUnattributed={attempts=state.detectionCounters.unattributedAttempts or 0,
            selections=state.detectionCounters.unattributedSelections or 0,meaning="cohort_unavailable_not_pooled"},
        detectionCohort=copy(self.selectedDetectionCohort),retention=copy(state.retention), learning=self.options.inference and self.options.learning
            and Learning.revisitSummary(state.learning,self.selectedDetectionCohort,state.revisitLineages) or {status="disabled"}, options=copy(self.options),
        storage={observationBytes=self.observationBytes+dataBytes(self.finishedDetection,self.options.observationMiB*MIB)+dataBytes(self.detectionWindow and self.detectionWindow.finalCounts,self.options.observationMiB*MIB), observationBudgetBytes=self.options.observationMiB * MIB,
            aggregateBytes=self.aggregateBytes, aggregateBudgetBytes=self.options.aggregateMiB * MIB,
            accounting="conservative_serialized_data_byte_bound_not_jvm_heap",
            protectedData="annotations_summaries_and_tombstones_outside_disposable_budgets"},
        limits={containers=MAX_CONTAINERS, visits=MAX_VISITS, itemTypesPerSnapshot=MAX_ITEMS,
            changesPerContainer=MAX_JOURNAL, confirmedActions=MAX_ACTIONS, tombstones=MAX_TOMBSTONES,
            retainedItemTypes=MAX_RETAINED_ITEM_TYPES},
        ageMeaning="last_observed_game_hours_not_current_contents"}
end

function Memory:serialize()
    local result = copy(self.state)
    for _, id in ipairs(result.order) do
        local record = result.containers[id]
        local reason = record and forecastInvalidationReason(self, record)
        if reason then record.forecasts=historicalReferences(record.forecasts,reason) end
    end
    if self.detectionWindow then
        local window=self.detectionWindow
        local record=result.containers[window.containerId]
        if record then
            local cohort=copy(window.cohort);cohort.rules=nil
            if record.detectionTerminal then
                countDetectionState(result,window.cohort,"terminalEvictions",nil,self.options.learning and self.options.inference)
            end
            record.detectionTerminal={id=window.id,targetId="local_inspection_signal_v1",recordVersion=1,
                phase=window.phase,result="unknown",reason="interrupted_on_restoration",cohort=cohort,coverageRecorded=true,
                baselineId=window.baselineId,forecastId=window.forecastId,noForecastReason=window.noForecastReason,
                startCapture=copy(window.startCapture),deadlineRawMs=window.deadlineRawMs,
                firstSignalCapture=copy(window.firstSignalWitness),observedSignalWitness=copy(window.firstSignalItem),finalReadCapture=copy(window.lastRead),
                sync="stabilized",fullInventory="unknown",eventCause="unknown",eligibility="unknown"}
        end
        countDetectionState(result,window.cohort,window.phase=="revisit" and "unknown" or "baselineRejections",
            "interrupted_on_restoration",self.options.learning and self.options.inference)
        local forecast=result.learning and window.forecastId and result.learning.forecasts[window.forecastId]
        if forecast and not forecast.evaluated then forecast.evaluated=true;forecast.evaluation={status="unknown",reason="interrupted_on_restoration",attemptId=window.id,baselineId=window.baselineId} end
    end
    result.retainedItemTypes=0
    for _,record in pairs(result.containers) do result.retainedItemTypes=result.retainedItemTypes+(record.itemTypes or 0)+(record.detectionItemTypes or 0)+(record.detectionOwnItemTypes or 0) end
    return result
end

local LOCAL_TARGET="local_inspection_signal_v1"
local LOCAL_POLICY="local_inspection_signal_v1.discrete_3000_baseline_quiet_750.probe_v51"
local INTEREST="any_canonical_item_v1"
local BUCKETS={{3,6},{12,24},{48,72},{120,168},{192}}

function Memory:observationPolicy()
    return {targetId=LOCAL_TARGET,policyId=LOCAL_POLICY,interestId=INTEREST,durationMs=3000,pollMs=200,
        firstReadGapMaxMs=250,interreadGapMaxMs=500,terminalGapMaxMs=500,finalizationDelayMaxMs=500,
        baselineQuietTailMs=750,outcomeQuietTailMs=0,fullInventory="unknown",eventCause="unknown",eligibility="unknown"}
end

function Memory:_clearFinishedDetection()
    if self.finishedDetection then
        self.state.retainedItemTypes=math.max(0,self.state.retainedItemTypes-(self.finishedDetection.itemTypes or 0))
        self.finishedDetection=nil
    end
end

function Memory:_detectionCount(name,reason)
    local cohort=self.counterCohort or self.detectionWindow and self.detectionWindow.cohort
    local learning=self.options.learning and self.options.inference and not self.suppressDetectionCoverage
    countDetectionState(self.state,cohort,name,reason,learning)
    if cohort and learning then self.state.learningCreatedGameHours=self.state.learningCreatedGameHours or cohort.gameHours end
end

function Memory:_dropDetection(record,reason)
    if not record then return end
    self.state.retainedItemTypes=math.max(0,self.state.retainedItemTypes-(record.detectionItemTypes or 0))
    record.detectionItemTypes=0;record.detectionBaseline=nil
    self.state.learning=Learning.retireForecasts(self.state.learning,record.forecasts,reason or "baseline_invalidated")
    record.forecasts=historicalReferences(record.forecasts,reason or "baseline_invalidated");record.needsForecast=true
    self.forecastAccountingDirty=true
end

function Memory:_detectionCohort(record,sample,capture,baseline,selection,rules)
    local lower=baseline and baseline.endCapture.gameHours or capture.gameHours
    return {targetId=LOCAL_TARGET,policyId=LOCAL_POLICY,interestId=INTEREST,
        definitionSignature=sample.definitionSignature or "unknown",runtimeMode=sample.runtimeMode or "unknown",
        runtimeLane=sample.runtimeLane or "unknown",scopeId=sample.scopeId,rulesGeneration=self.state.forecastGeneration,
        rulesSignature=self.state.rulesSignature,contaminationMode=self.options.contamination,containerClass=record.containerClass,
        elapsedHours=capture.gameHours-lower,timeBucket=Learning.elapsedBucket(capture.gameHours-lower),
        selectionPolicy=selection,inspectionPolicy=selection,eligibilityEvidence="unknown",
        contaminationContext="unknown_origin_and_interference",synchronizationMethod="selected_local_direct_entries",
        dependenceBasis="native_building_geometry",evidenceBasis="local_inspection_signal",
        buildingId=record.buildingId,dependenceClusterId=sample.buildingClusterId,
        dependenceGeometry=sample.buildingClusterId~=nil,lineageId=record.learningLineageId,
        gameHours=capture.gameHours,sessionMs=capture.sessionMs,correlationWindowHours=24,
        lowerHours=lower,upperHours=capture.gameHours,rules=rules}
end

local function validCapture(capture,start)
    return captureClock(capture)
        and capture.paused==false and not capture.discontinuity and not capture.worldDiscontinuity
        and (not start or capture.sessionId==start.sessionId and capture.rawMs>=start.rawMs
            and capture.gameHours>=start.gameHours and capture.worldClockGeneration==start.worldClockGeneration)
end

function Memory:_admitDetectionBaseline(window,capture)
    local record=self.state.containers[window.containerId]
    if not record or not self.options.itemDetail then return false,"baseline_not_retained" end
    if window.nextBlocked or record.unresolvedDetectionAction or record.detectionActionBlock or self.state.detectionSafetySuspended then return false,"own_action_echo_unresolved" end
    if record.detectionOwnExpected and not sameValues(record.detectionOwnExpected,window.finalCounts) then return false,"own_action_echo_unresolved" end
    if not window.lastObservedChange or window.deadlineRawMs-window.lastObservedChange.rawMs<750 then return false,"baseline_not_sampled_quiet" end
    self:_dropDetection(record,"fresh_baseline_admitted")
    local counts,_,_,types=normalizedCounts(window.finalCounts)
    if not counts then return false,"baseline_counts_unavailable" end
    self.state.sequence=self.state.sequence+1
    local baseline={id="local-baseline-"..self.state.sequence,recordVersion=1,counts=counts,
        endCapture=copy(window.lastRead),identityToken=window.identityToken,cohortBase=copy(window.cohort),
        selectionPolicy=window.selectionPolicy,admittedSampledQuiet=true,ownActionWatermark=record.detectionActionWatermark}
    baseline.cohortBase.rules=nil
    record.detectionBaseline=baseline;record.detectionItemTypes=types
    self.state.retainedItemTypes=self.state.retainedItemTypes+types
    self.state.retainedItemTypes=math.max(0,self.state.retainedItemTypes-(record.detectionOwnItemTypes or 0))
    record.detectionOwnExpected=nil;record.detectionOwnItemTypes=0;record.detectionActions=nil
    record.forecasts={};record.needsForecast=nil;record.forecastGeneration=self.state.forecastGeneration
    self.state.learningCreatedGameHours=self.state.learningCreatedGameHours or capture.gameHours
    for _,bounds in ipairs(BUCKETS) do
        local context=copy(window.cohort)
        context.rules=nil;context.timeBucket=Learning.elapsedBucket(bounds[1]);context.elapsedHours=bounds[1]
        context.baselineId=baseline.id;context.gameHours=baseline.endCapture.gameHours
        context.sessionMs=capture.sessionMs;context.gameHours=capture.gameHours;context.createdCapture=copy(capture);context.storedCapture=copy(capture)
        context.expiresGameHours=math.min(bounds[2] and baseline.endCapture.gameHours+bounds[2] or math.huge,
            baseline.endCapture.gameHours+self.options.retentionDays*24,
            self.state.learningCreatedGameHours+self.options.aggregateDays*24)
        context.id=join({record.id,baseline.id,LOCAL_TARGET,context.timeBucket,context.selectionPolicy})
        local public,model,ledger=Learning.forecast(self.state.learning,context,self.state.revisitLineages)
        retainLearningModel(self,model,ledger)
        if not public.id then
            self:_detectionCount("abstentions",public.reason or "forecast_not_retained")
            break
        end
        record.forecasts[context.timeBucket]={id=public.id,baselineId=baseline.id}
    end
    self:_refreshDetailBytes(record);self:_boundDetails(record.id);self:_boundAggregates(record.id,true)
    if record.detectionBaseline then return true end
    return false,"baseline_capacity"
end

function Memory:_finishDetection(capture,forcedReason)
    local window=self.detectionWindow
    if not window then return end
    self.counterCohort=window.cohort
    self.detectionWindow=nil
    self.state.retainedItemTypes=math.max(0,self.state.retainedItemTypes-(window.currentItemTypes or 0))
    self:_clearFinishedDetection()
    if window.baselineCounts then
        local types=0;for _ in pairs(window.baselineCounts) do types=types+1 end
        self.finishedDetection={counts=window.baselineCounts,attemptId=window.id,containerId=window.containerId,
            deadlineRawMs=window.deadlineRawMs,itemTypes=types}
        self.state.retainedItemTypes=self.state.retainedItemTypes+types
    end
    local record=self.state.containers[window.containerId]
    if forcedReason then addReason(window.invalidReasons,forcedReason) end
    if not window.confirmed then addReason(window.invalidReasons,"selection_not_confirmed") end
    if not window.firstRead then addReason(window.invalidReasons,"first_read_missing")
    elseif window.firstRead.rawMs-window.startCapture.rawMs>250 then addReason(window.invalidReasons,"first_read_gap") end
    if not window.lastRead or window.deadlineRawMs-window.lastRead.rawMs>500 then addReason(window.invalidReasons,"terminal_read_gap") end
    if not forcedReason and (not finite(capture.rawMs) or capture.rawMs-window.deadlineRawMs>500) then addReason(window.invalidReasons,"finalization_delay") end
    local completed=#window.invalidReasons==0
    local terminal={id=window.id,recordVersion=1,targetId=LOCAL_TARGET,interestId=INTEREST,policyId=LOCAL_POLICY,
        baselineId=window.baselineId,forecastId=window.forecastId,noForecastReason=window.noForecastReason,
        cohort=copy(window.cohort),startCapture=copy(window.startCapture),deadlineRawMs=window.deadlineRawMs,
        finalReadCapture=copy(window.lastRead),finalizedCapture=copy(capture),firstSignalCapture=copy(window.firstSignalWitness),observedSignalWitness=copy(window.firstSignalItem),
        result=completed and "completed" or "unknown",reasons=copy(window.invalidReasons),reason=window.invalidReasons[1],
        fullInventory="unknown",eventCause="unknown",eligibility="unknown",sync="stabilized",
        storedProbability=window.storedProbability,constantProbability=0.5,storedModelRevision=window.storedModelRevision,
        phase=window.phase,coverageRecorded=true}
    terminal.cohort.rules=nil
    if window.phase=="revisit" then
        self:_detectionCount(completed and "completed" or "unknown",terminal.reason)
        if completed then
            terminal.y=window.firstSignalWitness~=nil
            self:_detectionCount(terminal.y and "positive" or "negative")
            local interval=copy(window.cohort)
            interval.id=window.id;interval.baselineId=window.baselineId;interval.forecastId=window.forecastId
            interval.lowerHours=window.baselineCapture.gameHours;interval.upperHours=window.lastRead.gameHours
            interval.startCapture=copy(window.startCapture);interval.outcome=terminal.y;interval.windowCompleted=true
            interval.identityChecks=true;interval.continuityPolicy="42.22.2_exact_base_IsoObject_v1"
            interval.contamination={};interval.sync="stabilized";interval.fullInventory="unknown";interval.eventCause="unknown"
            interval.origin="unknown";interval.identityQuality="composed"
            if self.options.learning and self.options.inference and not window.admissionReason then
                local model,receipt,ledger=Learning.updateRevisit(self.state.learning,interval,self.state.revisitLineages)
                retainLearningModel(self,model,ledger);terminal.learning=receipt
                if receipt.accepted then
                    self:_detectionCount("eligible")
                    if receipt.forecastScored then self:_detectionCount("scored")
                    elseif receipt.heldOut and receipt.scoreReason=="forecast_abstained" then self:_detectionCount("abstentions") end
                end
            else terminal.learning={accepted=false,reason=window.admissionReason or "learning_disabled"} end
        end
        local model,evaluation=Learning.finishAttempt(self.state.learning,terminal)
        self.state.learning=model;terminal.evaluation=evaluation
    end
    if record then
        self:_dropDetection(record,"first_attempt_terminal")
        if record.detectionTerminal then self:_detectionCount("terminalEvictions") end
        record.detectionTerminal=terminal
    end
    if completed and not window.nextBlocked and not window.admissionReason then
        local admitted,reason=self:_admitDetectionBaseline(window,capture)
        if window.phase=="baseline" then
            self:_detectionCount(admitted and "baselineAdmissions" or "baselineRejections",reason)
        end
        terminal.baselineAdmission=admitted;terminal.baselineRejectionReason=reason
    elseif window.phase=="baseline" then self:_detectionCount("baselineRejections",terminal.reason or window.admissionReason) end
    self.counterCohort=nil
    self.state.revision=self.state.revision+1
end

function Memory:_startDetection(event,rules)
    self:_clearFinishedDetection()
    local capture=event.capture
    if self.detectionWindow then self:_finishDetection(capture,"selection_switched") end
    self.openDetectionSelection=event.attemptId
    if not self.options.learning then return end
    local sample=event.sample
    if not sample or not validCapture(capture) then
        self:_unknownSelection(event,"selection_context_or_clock_unavailable")
        return
    end
    if sample.runtimeMode=="singleplayer" then
        self:_startFullAttempt(event,rules)
        return
    end
    if sample.runtimeMode~="multiplayer" then return end
    sample=copy(sample);sample.gameHours=capture.gameHours;sample.sessionMs=capture.sessionMs;sample.sessionId=capture.sessionId
    local changes={}
    transitionRules(self,sample,rules,changes)
    local record=self:_resolve(sample)
    if not record then self:_detectionCount("notRetained","container_capacity");return end
    local baseline=record.detectionBaseline
    local context=self:_detectionCohort(record,sample,capture,baseline,event.selectionPolicy,rules)
    local window={id=event.attemptId,containerId=record.id,phase=baseline and "revisit" or "baseline",
        baselineId=baseline and baseline.id,baselineCapture=baseline and copy(baseline.endCapture),
        baselineCounts=baseline and baseline.counts,cohort=context,startCapture=copy(capture),
        deadlineRawMs=capture.rawMs+3000,identityToken=event.identityToken,selectionPolicy=event.selectionPolicy,
        invalidReasons={},lastCapture=copy(capture),admissionReason=nil}
    self.detectionWindow=window;self.selectedDetectionCohort=copy(context);self.selectedDetectionCohort.rules=nil
    if self.options.contamination~="balanced" then window.admissionReason="strict_mode_abstains" end
    if not self.options.inference or not self.options.learning then window.admissionReason="learning_disabled" end
    if record.excluded or record.quarantined or record.ownStorage or record.claimed or record.constructed or not included(record,self.options) then window.admissionReason="container_excluded" end
    if not sample.buildingClusterId then window.admissionReason="physical_building_geometry_unavailable" end
    if not event.identityToken then addReason(window.invalidReasons,event.identityReason or "identity_unavailable") end
    if record.unresolvedDetectionAction or record.detectionActionBlock or self.state.detectionSafetySuspended then addReason(window.invalidReasons,"own_action_unresolved") end
    if baseline then
        self:_detectionCount("attempts")
        local reference=record.forecasts[context.timeBucket]
        local forecast=reference and self.state.learning and self.state.learning.forecasts[reference.id]
        if baseline.identityToken~=event.identityToken then addReason(window.invalidReasons,"baseline_identity_changed") end
        local ledger,bound,reason=Learning.reserveOpportunity(self.state.revisitLineages,context)
        self.state.revisitLineages=ledger
        if bound then window.cohort=bound else window.admissionReason=reason end
        if reason then window.admissionReason=reason end
        if reference and reference.applicability ~= "historical" and forecast and forecast.groupKey==Learning.revisitKey(window.cohort) and forecast.baselineId==baseline.id
            and forecast.createdCapture and forecast.storedCapture and forecast.createdCapture.sessionId==capture.sessionId
            and forecast.storedCapture.sessionId==capture.sessionId and forecast.createdCapture.ordinal<capture.ordinal
            and forecast.storedCapture.ordinal<capture.ordinal and forecast.createdCapture.rawMs<=capture.rawMs
            and forecast.storedCapture.rawMs<=capture.rawMs and forecast.createdGameHours<=capture.gameHours
            and forecast.expiresGameHours and capture.gameHours<forecast.expiresGameHours and not forecast.evaluated then
            window.forecastId=forecast.id;window.storedProbability=forecast.probability;window.storedModelRevision=forecast.createdRevision
            if finite(forecast.probability) then self:_detectionCount("numerical") end
        else window.noForecastReason=forecast and "forecast_context_timing_or_expiry_mismatch" or "no_retained_prospective_forecast" end
        self.state.learning=Learning.retireForecasts(self.state.learning,record.forecasts,"first_attempt_consumed",window.forecastId)
        record.forecasts=historicalReferences(record.forecasts,"first_attempt_consumed")
        self.forecastAccountingDirty=true
        record.detectionBaseline=baseline
    else self:_detectionCount("baselineAttempts") end
    self.state.revision=self.state.revision+1
end

function Memory:_detectionOwnAction(event)
    local record
    if event.locator then
        local slot=slotKey(self.state.scopeId,event.locator)
        record=slot and self.state.containers[self.state.slots[slot]]
    end
    if not record then return end
    if record.fullAttempt then self:_endFullAttempt("known_own_action",event.capture) end
    local capture=event.capture
    local window=self.detectionWindow
    if not self.options.learning then return end
    if window and window.containerId==record.id then
        if finite(capture.rawMs) and capture.rawMs<=window.deadlineRawMs then addReason(window.invalidReasons,"own_action_in_window")
        else window.nextBlocked=true end
    end
    if not record.detectionOwnExpected then
        local counts=window and window.containerId==record.id and window.finalCounts
            or record.detectionBaseline and record.detectionBaseline.counts or record.baseline and record.baseline.counts
        if counts then
            local normalized,_,_,types=normalizedCounts(counts)
            record.detectionOwnExpected=normalized;record.detectionOwnItemTypes=types or 0
            self.state.retainedItemTypes=self.state.retainedItemTypes+(types or 0)
        end
    end
    record.detectionActions=record.detectionActions or {}
    local id=tostring(event.actionId or "unattributed")
    local fact=record.detectionActions[id]
    if event.phase=="coalesced" then
        local mergedId=event.mergedActionId
        local merged=record.detectionActions[mergedId]
        if merged and merged.phase=="pending" and (not fact or fact.phase=="pending") and mergedId~=id then
            local started=fact and fact.startedCapture
            if not started or merged.startedCapture and merged.startedCapture.ordinal<started.ordinal then started=merged.startedCapture end
            record.detectionActions[id]={phase="pending",startedCapture=started}
            record.detectionActions[mergedId]=nil
        else record.detectionActionBlock="own_action_coalescence_unresolved" end
    elseif not fact and #sortedKeys(record.detectionActions)>=16 then
        record.detectionActionBlock="own_action_capacity";record.unresolvedDetectionAction=true
    elseif event.phase=="started" or event.phase=="pending" then
        record.detectionActions[id]={phase="pending",startedCapture=fact and fact.startedCapture or copy(capture)};record.unresolvedDetectionAction=true
    elseif event.phase=="confirmed" then
        if not fact or fact.phase~="confirmed" then
            if record.detectionOwnExpected and type(event.deltas)=="table" then
                for item,delta in pairs(event.deltas) do
                    if type(item)~="string" or not finite(delta) or delta%1~=0 or (record.detectionOwnExpected[item] or 0)+delta<0 then
                        record.detectionOwnExpected=nil;record.detectionActionBlock="own_action_delta_unresolved";record.unresolvedDetectionAction=true;break
                    end
                    local n=(record.detectionOwnExpected[item] or 0)+delta
                    record.detectionOwnExpected[item]=n>0 and n or nil
                end
            else record.detectionActionBlock="own_action_delta_unresolved";record.unresolvedDetectionAction=true end
        end
        record.detectionActions[id]={phase="confirmed",startedCapture=fact and fact.startedCapture}
        local terminal=record.detectionTerminal
        local started=fact and fact.startedCapture
        if terminal and terminal.result=="completed" and terminal.phase=="revisit" and started and fact.phase~="confirmed"
            and terminal.finalizedCapture and finite(started.rawMs) and started.sessionId==terminal.finalizedCapture.sessionId
            and started.rawMs>terminal.finalizedCapture.rawMs and type(event.deltas)=="table" then
            terminal.acquisitionAnnotations=terminal.acquisitionAnnotations or {}
            if #terminal.acquisitionAnnotations<16 then
                for item,delta in pairs(event.deltas) do
                    if finite(delta) and delta<0 and #terminal.acquisitionAnnotations<16 then
                        terminal.acquisitionAnnotations[#terminal.acquisitionAnnotations+1]={itemId=item,count=-delta,actionId=id,
                            startedCapture=copy(started),confirmedCapture=copy(capture),meaning="confirmed_acquisition_of_this_item_only"}
                    end
                end
            end
        end
    elseif event.phase=="cancelled" then record.detectionActions[id]={phase="cancelled",startedCapture=fact and fact.startedCapture} end
    local pending,confirmed=false,false
    for _,action in pairs(record.detectionActions) do
        if action.phase=="pending" then pending=true end
        if action.phase=="confirmed" then confirmed=true end
    end
    record.unresolvedDetectionAction=record.detectionActionBlock~=nil or pending
        or confirmed and not record.detectionOwnExpected or nil
    if not pending and not confirmed and not record.detectionActionBlock then
        record.detectionActions=nil
        record.detectionOwnExpected=nil
    end
    local _,_,_,types=normalizedCounts(record.detectionOwnExpected)
    self.state.retainedItemTypes=math.max(0,self.state.retainedItemTypes-(record.detectionOwnItemTypes or 0)+(types or 0))
    record.detectionOwnItemTypes=types or 0
    record.detectionActionWatermark=id
    self:_dropDetection(record,"known_own_action")
    self:_refreshDetailBytes(record);self:_boundDetails(record.id)
    self.state.revision=self.state.revision+1
end

function Memory:observeInspection(events,rules)
    local changes={changed=false,recordsChanged=false}
    local prepared,reason=prepareRules(self,rules)
    if not prepared then return {changed=false,reason=reason} end
    self.inspectionRules=prepared
    local before=self.state.revision
    local readReceived=false
    for _,event in ipairs(events or {}) do
        local capture=event.capture
        if event.kind=="Read" then readReceived=true end
        if type(capture)=="table" and finite(capture.ordinal) and
            (self.inspectionEventSession~=capture.sessionId or capture.ordinal>(self.lastInspectionEventOrdinal or 0)) then
            self.inspectionEventSession=capture.sessionId;self.lastInspectionEventOrdinal=capture.ordinal
            self.latestInspectionCapture=copy(capture)
            local window=self.detectionWindow
            if window and not validCapture(capture,window.startCapture) then
                addReason(window.invalidReasons,"inspection_clock_invalid")
            end
            local fullRecord=self.fullAttemptRecord and self.state.containers[self.fullAttemptRecord]
            if fullRecord and fullRecord.fullAttempt and not validCapture(capture,fullRecord.fullAttempt.startCapture) then
                self:_endFullAttempt("inspection_clock_invalid",capture)
            end
            if event.kind=="SelectionAttempt" then self:_startDetection(event,prepared)
            elseif event.kind=="OwnAction" then self:_detectionOwnAction(event)
            elseif event.kind=="Invalidated" then
                self:_endFullAttempt(event.reason or "continuity_invalidated",capture)
                if window and (not event.identityToken or window.identityToken==event.identityToken) then
                    if finite(capture.rawMs) and capture.rawMs>window.deadlineRawMs then window.nextBlocked=true
                    else self:_finishDetection(capture,event.reason or "continuity_invalidated") end
                end
                for _,id in ipairs(self.state.order) do
                    local record=self.state.containers[id]
                    if record.detectionBaseline and (not event.identityToken or record.detectionBaseline.identityToken==event.identityToken) then
                        self:_dropDetection(record,event.reason);self.state.revision=self.state.revision+1
                    end
                end
            elseif event.kind=="Ended" then
                self:_endFullAttempt(event.reason or "inspection_ended",capture)
                if window and (not event.attemptId or event.attemptId==window.id) then
                    if finite(capture.rawMs) and capture.rawMs>window.deadlineRawMs then window.nextBlocked=true
                    else self:_finishDetection(capture,event.reason or "inspection_ended") end
                end
                self.openDetectionSelection=nil
                self:_clearFinishedDetection()
            elseif event.kind=="SelectionConfirmed" then
                if window and event.attemptId==window.id then window.confirmed=true end
            elseif event.kind=="Read" and window and event.attemptId==window.id then
                window.lastCapture=copy(capture)
                if validCapture(capture,window.startCapture) and validCapture(event.beginCapture,window.startCapture)
                    and event.beginCapture.rawMs<=capture.rawMs and capture.rawMs<=window.deadlineRawMs then
                    if not event.counts or not event.selectedAndVisible or event.identityToken~=window.identityToken
                        or (event.pendingActions or 0)>0 then addReason(window.invalidReasons,event.failure or event.identityReason or "invalid_selected_read")
                    else
                        local counts,fingerprint,_,types=normalizedCounts(event.counts)
                        if not counts then addReason(window.invalidReasons,"invalid_direct_counts")
                        else
                            if window.lastRead and capture.rawMs<window.lastRead.rawMs then addReason(window.invalidReasons,"inspection_clock_invalid") end
                            if window.lastRead and capture.rawMs-window.lastRead.rawMs>500 then addReason(window.invalidReasons,"interread_gap") end
                            window.firstRead=window.firstRead or copy(capture)
                            window.lastRead=copy(capture)
                            if not window.lastFingerprint or window.lastFingerprint~=fingerprint then window.lastObservedChange=copy(capture) end
                            self.state.retainedItemTypes=math.max(0,self.state.retainedItemTypes-(window.currentItemTypes or 0)+types)
                            window.currentItemTypes=types
                            window.lastFingerprint=fingerprint;window.finalCounts=counts
                            if window.baselineCounts and not window.firstSignalWitness then
                                for item,count in pairs(counts) do
                                    if count>(window.baselineCounts[item] or 0) then window.firstSignalWitness=copy(capture);window.firstSignalItem={itemId=item,baselineCount=window.baselineCounts[item] or 0,observedCount=count};break end
                                end
                            end
                        end
                    end
                elseif not validCapture(capture,window.startCapture) or not validCapture(event.beginCapture,window.startCapture) then
                    addReason(window.invalidReasons,"inspection_clock_invalid")
                end
            elseif event.kind=="Read" and not window then
                local finished=self.finishedDetection
                if finished and event.attemptId==finished.attemptId and event.counts and validCapture(capture)
                    and capture.rawMs>finished.deadlineRawMs then
                    local remembered=self.state.containers[finished.containerId]
                    local terminal=remembered and remembered.detectionTerminal
                    if terminal and not terminal.postDeadlineSignalCapture then
                        for item,count in pairs(event.counts) do
                            if count>(finished.counts[item] or 0) then
                                terminal.postDeadlineSignalCapture=copy(capture)
                                terminal.postDeadlineSignalWitness={itemId=item,baselineCount=finished.counts[item] or 0,observedCount=count}
                                self.state.revision=self.state.revision+1;break
                            end
                        end
                    end
                end
                local record
                for _,id in ipairs(self.state.order) do
                    local candidate=self.state.containers[id]
                    if candidate.detectionBaseline and candidate.detectionBaseline.identityToken==event.identityToken then record=candidate;break end
                end
                if record and event.counts and not sameValues(record.detectionBaseline.counts,event.counts) then
                    self:_dropDetection(record,"same_open_selection_changed")

                    self.state.revision=self.state.revision+1
                end
            elseif event.kind=="Tick" and window then
                if finite(capture.rawMs) and capture.rawMs>window.deadlineRawMs and
                    (not event.selectedAndVisible or not event.identityToken or event.identityToken~=window.identityToken) then
                    addReason(window.invalidReasons,event.identityReason or "finalization_identity_or_visibility_unavailable")
                end
                if not validCapture(capture,window.startCapture) or window.lastRead and capture.rawMs<window.lastRead.rawMs then
                    addReason(window.invalidReasons,"inspection_clock_invalid")
                end
                if not finite(capture.rawMs) then self:_finishDetection(capture,"inspection_clock_unavailable")
                elseif capture.rawMs>window.deadlineRawMs then self:_finishDetection(capture) end
            end
        end
    end
    if readReceived and self.detectionWindow and self:_boundDetails(self.detectionWindow.containerId) then self.state.revision=self.state.revision+1 end
    if self.state.revision~=before then self:_boundAggregates(nil,true) end
    changes.changed=self.state.revision~=before;changes.recordsChanged=changes.changed
    return changes
end

function Memory:_unknownSelection(event,reason)
    local record
    if event.sample and event.sample.locator then
        local slot=slotKey(event.sample.scopeId,event.sample.locator)
        record=slot and self.state.containers[self.state.slots[slot]]
    elseif event.retainedIdentityToken then
        for _,id in ipairs(self.state.order) do
            local candidate=self.state.containers[id]
            if candidate.detectionBaseline and candidate.detectionBaseline.identityToken==event.retainedIdentityToken then record=candidate;break end
        end
    end
    local baseline=record and record.detectionBaseline
    if not baseline then
        self:_detectionCount("unattributedSelections",reason)
        self.state.revision=self.state.revision+1
        return
    end
    local capture=event.capture or {}
    local cohort,attribution
    if finite(capture.gameHours) and capture.gameHours>=baseline.endCapture.gameHours then
        local sample=copy(event.sample or baseline.cohortBase)
        sample.scopeId=record.scopeId
        sample.buildingClusterId=sample.buildingClusterId or baseline.cohortBase.dependenceClusterId
        cohort=self:_detectionCohort(record,sample,capture,baseline,event.selectionPolicy or "unknown",self.inspectionRules)
        cohort.rulesSignature=self.inspectionRules.signature or self.inspectionRules.rulesSignature or cohort.rulesSignature
        local bound,reservationReason
        self.state.revisitLineages,bound,reservationReason=Learning.reserveOpportunity(self.state.revisitLineages,cohort)
        if bound then cohort=bound end
        attribution=reservationReason
    else
        attribution="attempt_cohort_clock_unavailable"
        self.state.revisitLineages.suspended=true;self.state.revisitLineages.reason=attribution
    end
    self.counterCohort=cohort
    self.selectedDetectionCohort=copy(cohort)
    if self.selectedDetectionCohort then self.selectedDetectionCohort.rules=nil end
    self:_detectionCount("attempts");self:_detectionCount("unknown",reason)
    if not cohort then self:_detectionCount("unattributedAttempts",attribution) end
    self.counterCohort=nil
    local reference=cohort and record.forecasts[cohort.timeBucket]
    local forecast=reference and self.state.learning and self.state.learning.forecasts[reference.id]
    local chosen
    if reference and reference.applicability ~= "historical" and forecast and forecast.groupKey==Learning.revisitKey(cohort) and forecast.baselineId==baseline.id
        and forecast.createdCapture and forecast.storedCapture and finite(capture.rawMs) and finite(capture.ordinal)
        and forecast.createdCapture.sessionId==capture.sessionId and forecast.storedCapture.sessionId==capture.sessionId
        and forecast.createdCapture.ordinal<capture.ordinal and forecast.storedCapture.ordinal<capture.ordinal
        and forecast.createdCapture.rawMs<=capture.rawMs and forecast.storedCapture.rawMs<=capture.rawMs
        and forecast.createdGameHours<=capture.gameHours and forecast.expiresGameHours
        and capture.gameHours<forecast.expiresGameHours and not forecast.evaluated then chosen=forecast end
    record.detectionTerminal={id=event.attemptId,targetId=LOCAL_TARGET,interestId=INTEREST,policyId=LOCAL_POLICY,
        recordVersion=1,phase="revisit",baselineId=baseline.id,startCapture=copy(capture),result="unknown",reason=reason,
        cohort=copy(cohort),cohortAttributionReason=attribution,coverageRecorded=true,
        forecastId=chosen and chosen.id,storedProbability=chosen and chosen.probability,
        storedModelRevision=chosen and chosen.createdRevision,noForecastReason=not chosen and reason or nil,
        sync="stabilized",fullInventory="unknown",eventCause="unknown",eligibility="unknown"}
    if record.detectionTerminal.cohort then record.detectionTerminal.cohort.rules=nil end
    self.state.learning=Learning.retireForecasts(self.state.learning,record.forecasts,"first_attempt_consumed",chosen and chosen.id)
    self.state.learning=Learning.finishAttempt(self.state.learning,record.detectionTerminal)
    if chosen and finite(chosen.probability) then
        self.counterCohort=cohort;self:_detectionCount("numerical");self.counterCohort=nil
    end
    self:_dropDetection(record,reason);self.state.revision=self.state.revision+1
end

function Memory:_startFullAttempt(event,rules)
    self:_endFullAttempt("selection_switched",event.capture)
    local sample=copy(event.sample);local capture=event.capture
    sample.gameHours=capture.gameHours;sample.sessionMs=capture.sessionMs;sample.sessionId=capture.sessionId
    transitionRules(self,sample,rules,{})
    local record=self:_resolve(sample)
    local baseline=record and record.baseline
    if not baseline or not self.options.learning then return end
    local context=intervalContext(record,rules,baseline.gameHours,capture.gameHours,self.options)
    context.gameHours=capture.gameHours;context.selectionPolicy=event.selectionPolicy
    local ledger,bound,reason=Learning.reserveOpportunity(self.state.revisitLineages,context)
    self.state.revisitLineages=ledger
    local reference=record.forecasts[Learning.elapsedBucket(capture.gameHours-baseline.gameHours)]
    local forecast=reference and self.state.learning and self.state.learning.forecasts[reference.id]
    if baseline.nativeIdentityToken~=event.identityToken or not event.identityToken then reason="full_count_continuity_unavailable" end
    local attempt={id=event.attemptId,result="unknown",baselineId=baseline.id,startCapture=copy(capture),
        opportunityReserved=bound and bound.opportunityReserved,windowId=bound and bound.windowId,admissionReason=reason,
        targetId="full_count_net_change_v1"}
    if reference and reference.applicability ~= "historical" and forecast and forecast.groupKey==Learning.revisitKey(context) and forecast.createdCapture and forecast.storedCapture
        and forecast.createdCapture.sessionId==capture.sessionId and forecast.storedCapture.sessionId==capture.sessionId
        and forecast.createdCapture.ordinal<capture.ordinal and forecast.storedCapture.ordinal<capture.ordinal
        and forecast.expiresGameHours and capture.gameHours<forecast.expiresGameHours and not forecast.evaluated then attempt.forecastId=forecast.id
    else attempt.noForecastReason="no_matching_forecast_before_selection" end
    self.state.learning=Learning.retireForecasts(self.state.learning,record.forecasts,"first_attempt_consumed",attempt.forecastId)
    record.forecasts=historicalReferences(record.forecasts,"first_attempt_consumed");self.forecastAccountingDirty=true
    record.fullAttempt=attempt;self.fullAttemptRecord=record.id
    self.state.revision=self.state.revision+1
end

function Memory:_endFullAttempt(reason,capture)
    local record=self.fullAttemptRecord and self.state.containers[self.fullAttemptRecord]
    if record and record.fullAttempt then
        local terminal=record.fullAttempt
        terminal.result="unknown";terminal.reason=reason;terminal.finalizedCapture=copy(capture)
        self.state.learning=Learning.finishAttempt(self.state.learning,terminal)
        record.fullAttempt=nil;record.fullAttemptTerminal=terminal
        self.state.revision=self.state.revision+1
    end
    self.fullAttemptRecord=nil
end

function Memory:resetLearning()
    if self.detectionWindow then
        self.state.retainedItemTypes=math.max(0,self.state.retainedItemTypes-(self.detectionWindow.currentItemTypes or 0))
    end
    self.detectionWindow=nil;self:_clearFinishedDetection();self.fullAttemptRecord=nil;self.selectedDetectionCohort=nil
    for _,id in ipairs(self.state.order) do
        local record=self.state.containers[id]
        self:_dropDetection(record,"explicit_private_learning_reset")
        record.forecasts={};record.needsForecast=true
        record.detectionTerminal=nil;record.fullAttempt=nil;record.fullAttemptTerminal=nil;record.legacyForecastSummary=nil
        self.state.retainedItemTypes=math.max(0,self.state.retainedItemTypes-(record.detectionOwnItemTypes or 0))
        record.detectionOwnExpected=nil;record.detectionOwnItemTypes=0;record.detectionActions=nil
        record.unresolvedDetectionAction=nil;record.detectionActionBlock=nil;record.detectionActionWatermark=nil
        self:_refreshDetailBytes(record)
    end
    self.state.learning=nil;self.state.legacyLearning=nil;self.state.learningCreatedGameHours=nil
    self.state.revisitLineages={entries={},aliases={},count=0,aliasCount=0}
    self.state.detectionSafetySuspended=nil
    self.state.detectionCounters=fresh().detectionCounters
    self.state.forecastGeneration=self.state.forecastGeneration+1;self.state.revision=self.state.revision+1
    self:_boundAggregates(nil,true)
end

function Memory:inspectionBindingTokens()
    local retained={}
    for _,id in ipairs(self.state.order) do
        local baseline=self.state.containers[id].detectionBaseline
        if baseline then retained[baseline.identityToken]=true end
        local full=self.state.containers[id].baseline
        if full and full.runtimeMode=="singleplayer" and full.nativeIdentityToken then retained[full.nativeIdentityToken]=true end
    end
    if self.detectionWindow and self.detectionWindow.identityToken then retained[self.detectionWindow.identityToken]=true end
    return retained
end

Memory.netChanges = diff

return Memory
