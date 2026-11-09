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
local MIB = 1048576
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
    for _, name in ipairs({"baseline", "pre", "pending", "journal", "changes", "lastFingerprint", "instanceIds"}) do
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
    state.retainedItemTypes = math.max(0, state.retainedItemTypes - (record.itemTypes or 0))
    record.itemTypes, record.baseline, record.pre, record.pending = 0, nil, nil, nil
    record.journal, record.changes, record.forecasts = {}, {}, {}
    record.needsForecast = true
    record.lastFingerprint, record.instanceIds = nil, nil
    record.contentsRemembered, record.changedSinceObservation = false, false
    if not preserveEmpty then record.observedEmpty = nil end
    record.retention, record.detailRetention = "not_retained", reason
    record.uncertainty = "contents_not_retained_historical_inspection_preserved"
end

local function boundedRules(rules, maximum)
    if type(rules.hypotheses) ~= "table" then return rules end
    local result = {}
    for name, value in pairs(rules) do result[name] = value end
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
        role=sample.role or "pre", counts=counts, count=total, fingerprint=fingerprint,
        gameHours=sample.gameHours, sessionMs=sample.sessionMs, sessionId=sample.sessionId,
        sync=sample.sync or "incomplete", countSemantics=sample.countSemantics or "direct_canonical_type_count",
        countSemanticsVerified=sample.countSemanticsVerified == true,
        ownTransfers={}, contamination=copy(sample.contamination or {}),
        transformations=copy(sample.transformations or {}), instanceIds=sample.instanceIdsVerified and copy(sample.instanceIds) or nil}
end

local function fresh()
    return {schema=1, revision=0, sequence=0, retainedItemTypes=0, containers={}, order={}, slots={}, identities={}, visits={}, visitOrder={},
        quarantine={}, actionIds={}, actionOrder={}, tombstones={}, tombstoneOrder={}, forecastGeneration=0,
        retention={evictedContainers=0, evictedVisits=0, details="bounded_recent_history",
            missingMeaning="not_retained_never_empty_or_never_visited"}, learning=nil}
end

function Memory.new(saved, options)
    local state = type(saved) == "table" and saved.schema == 1 and copy(saved) or fresh()
    local defaults = fresh()
    for name, value in pairs(defaults) do if state[name] == nil then state[name] = value end end
    local memory = setmetatable({state=state, options=copy(DEFAULT_OPTIONS), maintenanceIndex=1,
        reminderIndex=1, detailByteCounts={}, observationBytes=0, aggregateBytes=0, aggregateByteCache={},
        forecastByteCounts={}, aggregateForecastBytes=0}, Memory)
    memory:configure(state.options or {})
    if options then memory:configure(options) end
    return memory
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
    local directChanged = wasConfigured and self.options.directProperties ~= nextOptions.directProperties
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
            if changed and wasConfigured then record.forecasts, record.needsForecast = {}, nextOptions.inference end
        end
    end
    if not nextOptions.learning or directChanged then
        self.state.learning, self.state.learningCreatedGameHours = nil, nil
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
    state.containers[id] = nil
    self.observationBytes = self.observationBytes - (self.detailByteCounts[id] or 0)
    self.detailByteCounts[id] = nil
    self.aggregateForecastBytes = self.aggregateForecastBytes - (self.forecastByteCounts[id] or 0)
    self.forecastByteCounts[id] = nil
    state.retainedItemTypes = math.max(0, state.retainedItemTypes - (old.itemTypes or 0))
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
    if atSlot and atSlot.id ~= key and not atSlot.quarantined then self:_quarantine(atSlot, "replacement_or_identity_changed") end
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
            entered=false, inspected=false, observedEmpty=false, contentsRemembered=false,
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
        return state.retainedItemTypes <= MAX_RETAINED_ITEM_TYPES and self.observationBytes <= limit
    end
    if withinBudget() then return false end
    for _, id in ipairs(self.state.order) do
        if id ~= currentId then
            local record = self.state.containers[id]
            if (self.detailByteCounts[id] or 0) > 0 then
                forgetDetails(state, record, "detail_budget", false)
                self:_refreshDetailBytes(record)
                state.retention.evictedDetails = (state.retention.evictedDetails or 0) + 1
                if withinBudget() then break end
            end
        end
    end
    if not withinBudget() and currentId then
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
    if recount or self.accountedForecastGeneration ~= state.forecastGeneration then
        self.forecastByteCounts, self.aggregateForecastBytes = {}, 0
    end
    local function countForecasts(id)
        local record = state.containers[id]
        local count = record and record.forecastGeneration == state.forecastGeneration
            and record.forecasts and Tables.any(record.forecasts) and dataBytes(record.forecasts, limit) or 0
        self.aggregateForecastBytes = self.aggregateForecastBytes - (self.forecastByteCounts[id] or 0) + count
        self.forecastByteCounts[id] = count
    end
    if recount then for _, id in ipairs(state.order) do countForecasts(id) end
    elseif currentId then countForecasts(currentId) end
    self.accountedForecastGeneration = state.forecastGeneration
    local nextCache = {}
    local bytes = state.learning and dataBytes(state.learning, limit, self.aggregateByteCache, nextCache) or 0
    bytes = bytes + self.aggregateForecastBytes
    if bytes > limit then
        state.learning, state.learningCreatedGameHours = nil, nil
        state.forecastGeneration = state.forecastGeneration + 1
        state.retention.aggregateExpiryReason = "aggregate_data_byte_budget"
        state.retention.evictedAggregateGenerations = (state.retention.evictedAggregateGenerations or 0) + 1
        for _, id in ipairs(state.order) do
            local record = state.containers[id]
            if record then record.forecasts, record.needsForecast = {}, true end
        end
        self.forecastByteCounts, self.aggregateForecastBytes = {}, 0
        self.accountedForecastGeneration = state.forecastGeneration
        bytes, nextCache = 0, {}
    end
    self.aggregateBytes, self.aggregateByteCache = bytes, nextCache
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

local function intervalContext(record, rules, lower, upper, options)
    local rulesSignature = rules.signature or rules.rulesSignature or "unknown"
    local windowHours = finite(rules.correlationWindowHours) and math.max(1, rules.correlationWindowHours) or 24
    local window = rules.windowId or "game-window-" .. math.floor(upper / windowHours)
    return {scopeId=record.scopeId, rulesSignature=rulesSignature, containerClass=record.containerClass,
        buildingId=record.buildingId, elapsedHours=upper - lower, lowerHours=lower, upperHours=upper,
        windowId=window, eligibilityEvidence=rules.eligibilityEvidence or "unknown",
        contaminationContext=options and options.contamination == "balanced" and "balanced_cause_uncertain" or "clean_observation", rules=rules,
        inspectionPolicy=rules.inspectionPolicy or "ordinary_gameplay"}
end

local function intervalReasons(record, pre, baseline, options)
    local reasons = copy(pre.contamination or {})
    for _, reason in ipairs(baseline.contamination or {}) do addReason(reasons, reason) end
    if record.origin ~= "natural" then addReason(reasons, "non_natural_or_unknown_container_origin") end
    if record.claimed then addReason(reasons, "claim_or_protection") end
    if record.constructed then addReason(reasons, "construction") end
    if options.excludeOwnStorage and record.ownStorage then addReason(reasons, "own_storage_excluded_from_learning") end
    if record.identityQuality ~= "verified" then addReason(reasons, "unverified_identity") end
    if pre.sync ~= "verified" or baseline.sync ~= "verified" then addReason(reasons, "synchronization_unverified") end
    if Tables.any(pre.transformations) or Tables.any(baseline.transformations) then addReason(reasons, "observable_transformation") end
    if record.unresolvedOwnAction then addReason(reasons, "unresolved_own_action") end
    if pre.sessionId == baseline.sessionId and pre.sessionMs < baseline.sessionMs then addReason(reasons, "monotonic_clock_discontinuity") end
    if pre.rulesSignature ~= baseline.rulesSignature then addReason(reasons, "rules_generation_changed") end
    return reasons
end

local function baselineForecasts(self, record, baseline, rules)
    record.forecasts = {}
    record.ruleStatus = Learning.ruleStatus(rules, {gameHours=baseline.gameHours, lastVisitGameHours=baseline.gameHours})
    if record.excluded or not self.options.inference or not self.options.learning
        or self.options.excludeOwnStorage and record.ownStorage then return end
    for _, elapsed in ipairs({3, 12, 48, 120, 192}) do
        local context = intervalContext(record, rules, baseline.gameHours, baseline.gameHours + elapsed, self.options)
        context.gameHours, context.sessionMs, context.baselineId = baseline.gameHours, baseline.sessionMs, baseline.id
        context.id = record.id .. "|" .. baseline.id .. "|" .. Learning.elapsedBucket(elapsed) .. "|" .. context.contaminationContext
        local forecast, model = Learning.forecast(self.state.learning, context)
        self.state.learning = model
        self.state.learningCreatedGameHours = self.state.learningCreatedGameHours or baseline.gameHours
        record.forecastGeneration = self.state.forecastGeneration
        record.forecasts[Learning.elapsedBucket(elapsed)] = {id=forecast.id, status=forecast.status,
            message=forecast.message, timeBucket=forecast.timeBucket, evidence=forecast.evidence,
            createdGameHours=forecast.createdGameHours, baselineId=forecast.baselineId,
            modelRevision=forecast.modelRevision, probability=forecast.probability,
            ruleStatus=copy(forecast.ruleStatus), uncertainty=forecast.uncertainty}
    end
end

function Memory:accept(sample, rules)
    rules = rules or {}
    local changes = {changed=false, recordsChanged=false, diagnostics={}}
    local options = {}
    for _, supplied in ipairs({rules.memoryOptions or {}, rules.learningOptions or {}}) do
        if type(supplied) ~= "table" then changes.diagnostics[1] = "invalid_memory_options"; return changes end
        for name, value in pairs(supplied) do options[name] = value end
    end
    local _, optionReason = self:configure(options)
    if optionReason then changes.diagnostics[1] = optionReason; return changes end
    rules = effectiveRules(boundedRules(rules, self.options.maxHypotheses), self.options)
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
    self.state.scopeId = sample.scopeId
    changes.containerId = record.id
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
    local previousSeenMs, previousSeenHours = record.lastSeenSessionMs, record.lastSeenGameHours
    record.lastSeenSessionMs, record.lastSeenGameHours, record.lastSessionId = sample.sessionMs, sample.gameHours, sample.sessionId
    if sample.sync ~= "verified" and sample.sync ~= "stabilized" then
        record.pending = {fingerprint=fingerprint, firstSessionMs=record.pending and record.pending.fingerprint == fingerprint
            and record.pending.firstSessionMs or sample.sessionMs, samples=record.pending and record.pending.fingerprint == fingerprint
            and record.pending.samples + 1 or 1, reason="synchronization_incomplete", newInspection=newInspection}
        changes.inspection = "incomplete"
        return pendingResult()
    end
    if (sample.pendingTransfers or 0) > 0 or sample.settled == false then
        record.pending = {fingerprint=fingerprint, firstSessionMs=sample.sessionMs, samples=1,
            reason="transactions_unsettled", newInspection=newInspection}
        changes.inspection = "pending_transfer"
        return pendingResult()
    end
    if newInspection and record.dwell and sample.sessionMs - record.dwell.firstSessionMs < minimum then
        record.pending = {fingerprint=fingerprint, firstSessionMs=record.dwell.firstSessionMs,
            samples=1, reason="inspection_dwell_pending", newInspection=true}
        changes.inspection = "inspection_dwell_pending"
        return pendingResult()
    end
    local rulesSignature = rules.signature or rules.rulesSignature or "unknown"
    if record.lastFingerprint == fingerprint and record.sync == sample.sync and record.rulesSignature == rulesSignature and not newInspection
        and not record.pending and not record.needsForecast then
        changes.inspection = "coalesced"
        return changes
    end
    self.state.revision = self.state.revision + 1
    local pre = snapshot(sample, counts, fingerprint, counts and total or nil, self.state.revision)
    if not counts then
        pre.instanceIds = nil
        if Tables.any(pre.transformations) then addReason(pre.contamination, "observable_transformation") end
        pre.transformations = {}
    end
    pre.rulesSignature = rulesSignature
    if record.unresolvedOwnAction then addReason(pre.contamination, "unresolved_own_action") end
    local priorBaseline = record.baseline
    record.pending, record.dwell = nil, nil
    if newInspection then
        record.inspectionId = sample.inspectionId or sample.visitId or "inspection-" .. self.state.revision
        record.pre = copy(pre)
        record.journal = {}
        record.changedSinceObservation = false
        if priorBaseline and type(priorBaseline.counts) == "table" and counts and pre.gameHours > priorBaseline.gameHours then
            local net = diff(priorBaseline.counts, pre.counts)
            local interval = intervalContext(record, rules, priorBaseline.gameHours, pre.gameHours, self.options)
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
            local prediction = record.forecastGeneration == self.state.forecastGeneration
                and record.forecasts[Learning.elapsedBucket(interval.elapsedHours)]
            interval.forecastId = prediction and prediction.id
            local learning
            if self.options.inference and self.options.learning then
                local model
                model, learning = Learning.updateRevisit(self.state.learning, interval)
                self.state.learning = model
                self.state.learningCreatedGameHours = self.state.learningCreatedGameHours or pre.gameHours
                if model and model.mechanics and rules.hypothesisBoundaryReached then model.mechanics.boundaryReached = true end
            else
                learning = {accepted=false, reason=self.options.inference and "learning_disabled" or "inference_disabled"}
            end
            interval.rules = nil
            interval.learning = learning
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
    if newInspection or record.needsForecast or record.rulesSignature ~= rulesSignature
        or (priorBaseline and priorBaseline.fingerprint ~= fingerprint) then
        baselineForecasts(self, record, pre, rules)
    end
    record.rulesSignature = rulesSignature
    record.needsForecast = nil
    self:_boundDetails(record.id)
    self:_boundAggregates(record.id)
    changes.changed, changes.recordsChanged, changes.inspection = true, true, sample.sync
    changes.forecasts, changes.sourceClass = displayedForecasts(record.forecasts, self.options), "observation"
    changes.previousSeen = {sessionMs=previousSeenMs, gameHours=previousSeenHours}
    return changes
end

function Memory:transfer(action)
    if type(action) ~= "table" or action.confirmed ~= true or not action.id or type(action.deltas) ~= "table" then
        return {changed=false, reason="transfer_not_confirmed_or_missing_signed_deltas"}
    end
    local state = self.state
    local actionId = tostring(action.id)
    if action.gameHours ~= nil and not finite(action.gameHours) then return {changed=false, reason="invalid_transfer_clock"} end
    if action.sessionMs ~= nil and not finite(action.sessionMs) then return {changed=false, reason="invalid_transfer_clock"} end
    if action.scopeId and state.scopeId and action.scopeId ~= state.scopeId then return {changed=false, reason="transfer_scope_mismatch"} end
    if state.actionIds[actionId] then return {changed=false, reason="transfer_already_recorded"} end
    local id = action.containerId
    if not id and type(action.locator) == "table" then
        local slot = slotKey(action.scopeId or state.scopeId, action.locator)
        id = slot and state.slots[slot]
    end
    local record = id and state.containers[id]
    if not record or record.excluded or record.quarantined or not record.baseline then return {changed=false, reason="transfer_baseline_unavailable"} end
    if type(record.baseline.counts) ~= "table" then return {changed=false, reason="transfer_baseline_contents_not_retained"} end
    if action.playerOrigin == false or action.source == "foreign" then return {changed=false, reason="not_confirmed_own_transfer"} end
    local confirmedAfter, confirmedFingerprint
    if action.afterCounts then
        confirmedAfter, confirmedFingerprint = normalizedCounts(action.afterCounts)
        if not confirmedAfter then return {changed=false, reason="invalid_transfer_snapshot"} end
    end
    local function unresolved(reason)
        if not record.unresolvedOwnAction then state.revision=state.revision+1 end
        record.unresolvedOwnAction=true
        return {changed=false,stateChanged=true,containerId=record.id,reason=reason}
    end
    local alreadyApplied = confirmedAfter and confirmedFingerprint == record.baseline.fingerprint
    local counts = copy(record.baseline.counts)
    for itemId, delta in pairs(action.deltas) do
        if type(itemId) ~= "string" or not finite(delta) or delta ~= math.floor(delta) then return {changed=false, reason="invalid_transfer_delta"} end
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
    if not normalized then return {changed=false, reason=fingerprint} end
    if action.beforeCounts or action.afterCounts then
        local before, beforeFingerprint = normalizedCounts(action.beforeCounts or record.baseline.counts)
        local after, afterFingerprint, afterTotal, afterTypes
        if action.afterCounts then after, afterFingerprint, afterTotal, afterTypes = normalizedCounts(action.afterCounts) end
        if not before or (action.afterCounts and not after) then return {changed=false, reason="invalid_transfer_snapshot"} end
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
    baseline.gameHours, baseline.sessionMs = action.gameHours or baseline.gameHours, action.sessionMs or baseline.sessionMs
    record.baseline, record.lastFingerprint = baseline, fingerprint
    state.retainedItemTypes = state.retainedItemTypes - (record.itemTypes or 0) + itemTypes
    record.itemTypes = itemTypes
    record.lastGameHours, record.lastSessionMs, record.observedEmpty = baseline.gameHours, baseline.sessionMs, total == 0
    record.forecasts, record.needsForecast = {}, true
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
        record.ownStorage = annotation.ownStorage == true
        record.forecasts, record.needsForecast = {}, true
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
    if record.excluded then record.pending = nil; record.forecasts = {} end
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
            if record.forecasts and record.forecastGeneration ~= state.forecastGeneration and Tables.any(record.forecasts) then
                record.forecasts, record.needsForecast = {}, true
                changed = true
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
            if self.options.directProperties and record.ruleStatus
                and finite(record.ruleStatus.firstPossibleGameHours) then
                due = math.max(due, record.ruleStatus.firstPossibleGameHours)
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
            containerProperties.forecasts = self.options.inference and self.options.learning
                and record.forecastGeneration == state.forecastGeneration and displayedForecasts(record.forecasts, self.options) or {}
            if self.options.directProperties then containerProperties.ruleStatus = copy(record.ruleStatus)
            else containerProperties.ruleStatus = {status="disabled", reason="direct_properties_disabled", currentContents="unverified"} end
            containerProperties.estimateDisplay = self.options.estimateDisplay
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
        retention=copy(state.retention), learning=self.options.inference and self.options.learning
            and Learning.revisitSummary(state.learning) or {status="disabled"}, options=copy(self.options),
        storage={observationBytes=self.observationBytes, observationBudgetBytes=self.options.observationMiB * MIB,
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
        if record and record.forecastGeneration ~= result.forecastGeneration then record.forecasts = {} end
    end
    return result
end

Memory.netChanges = diff

return Memory
