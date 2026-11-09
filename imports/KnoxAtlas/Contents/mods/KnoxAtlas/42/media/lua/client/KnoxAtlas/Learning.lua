local Tables=require "KnoxAtlas/Tables"
local Learning = {}

local MAX_GROUPS = 128
local MAX_COHORT = 128
local MAX_FORECASTS = 256
local MAX_SEEN = 512
local MAX_RESIDUALS = 64
local MAX_HYPOTHESES = 128

local function finite(x)
    return type(x) == "number" and x == x and x > -math.huge and x < math.huge
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end

local function shallow(value)
    local result = {}
    for name, item in pairs(value or {}) do result[name] = item end
    return result
end

local function text(value)
    if value == nil then return "unknown" end
    return tostring(value)
end

local function key(parts)
    local result = {}
    for index, part in ipairs(parts) do
        local value = text(part)
        result[index] = #value .. ":" .. value
    end
    return table.concat(result, "|")
end

local function appendBounded(list, value, maximum)
    list[#list + 1] = value
    if #list > maximum then return table.remove(list, 1) end
end

local function remember(state, id)
    if state.seen[id] then return false end
    state.seen[id] = true
    local removed = appendBounded(state.seenOrder, id, MAX_SEEN)
    if removed then state.seen[removed] = nil end
    return true
end

local function boundedGroup(model, name, make)
    local group = model.groups[name]
    if group then
        group = copy(group)
        model.groups[name] = group
        return group
    end
    if #model.groupOrder >= MAX_GROUPS then
        local oldest = table.remove(model.groupOrder, 1)
        model.groups[oldest] = nil
        model.notRetainedGroups = (model.notRetainedGroups or 0) + 1
    end
    group = make()
    model.groups[name] = group
    model.groupOrder[#model.groupOrder + 1] = name
    return group
end

local function contaminated(reasons)
    if type(reasons) ~= "table" then return reasons == true end
    return Tables.any(reasons)
end

local function bucket(hours)
    if not finite(hours) or hours < 0 then return "unknown" end
    if hours < 6 then return "0_6h" end
    if hours < 24 then return "6_24h" end
    if hours < 72 then return "24_72h" end
    if hours < 168 then return "72_168h" end
    return "168h_plus"
end

local function revisitKey(context)
    return key({context.scopeId, context.rulesSignature, context.containerClass,
        context.timeBucket or bucket(context.elapsedHours),
        context.eligibilityEvidence or "unknown", context.contaminationContext or "clean_observation"})
end

local function clusterKey(context)
    if context.clusterId then return text(context.clusterId) end
    if not context.buildingId or not context.windowId then return nil end
    return key({context.scopeId, context.rulesSignature, context.buildingId, context.windowId})
end

local function buildingHoldout(buildingId)
    if not buildingId then return false end
    local hash = 0
    local value = tostring(buildingId)
    for index=1, #value do hash = (hash * 31 + string.byte(value, index)) % 104729 end
    return hash % 5 == 0
end

local function emptyCalibration()
    return {count=0, sumBrier=0, baselineBrier=0, bins={}, buildings={}, windows={},
        buildingCount=0, windowCount=0, abstentions=0, recent={},
        policy="prospective_temporal_and_stable_one_in_five_building_holdout"}
end

local function copyCalibration(value)
    local result = shallow(value)
    result.bins, result.buildings, result.windows = copy(value.bins), shallow(value.buildings), shallow(value.windows)
    result.recent = copy(value.recent)
    if value.byGroup then
        result.byGroup, result.groupOrder = shallow(value.byGroup), copy(value.groupOrder)
    end
    return result
end

local function emptyRevisit(scopeId, rulesSignature)
    local calibration = emptyCalibration()
    calibration.byGroup, calibration.groupOrder = {}, {}
    return {schema=1, kind="revisit", version=1, revision=0, scopeId=scopeId,
        rulesSignature=rulesSignature, groups={}, groupOrder={}, seen={}, seenOrder={},
        forecasts={}, forecastOrder={}, forecastSequence=0, notRetainedGroups=0,
        calibration=calibration,
        mechanics={hypotheses={}, residualLogSupport=0, scoreMeaning="tempered_support_not_probability",
            bounds={}, contradictions=0, coverage="unknown", boundaryReached=false}}
end

local function revisitState(model, context, forecasting)
    if type(model) ~= "table" or model.kind ~= "revisit" then
        return emptyRevisit(context.scopeId, context.rulesSignature)
    end
    if model.scopeId ~= context.scopeId or model.rulesSignature ~= context.rulesSignature then
        local result = emptyRevisit(context.scopeId, context.rulesSignature)
        result.previousGeneration = {scopeId=model.scopeId, rulesSignature=model.rulesSignature,
            revision=model.revision, reason="incompatible_scope_or_rules"}
        return result
    end
    local result = shallow(model)
    result.forecasts, result.forecastOrder = shallow(model.forecasts), copy(model.forecastOrder)
    if not forecasting then
        result.groups, result.groupOrder = shallow(model.groups), copy(model.groupOrder)
        result.seen, result.seenOrder = shallow(model.seen), copy(model.seenOrder)
        result.calibration, result.mechanics = copyCalibration(model.calibration), copy(model.mechanics)
    end
    return result
end

function Learning.momentsUpdate(state, x, w, rho)
    w = w == nil and 1 or w
    rho = rho == nil and 1 or rho
    if not finite(x) or not finite(w) or w < 0 or not finite(rho) or rho < 0 or rho > 1 then
        return nil, "invalid_moment_input"
    end
    if state ~= nil and type(state) ~= "table" then return nil, "invalid_moment_state" end
    local result = copy(state or {})
    local W, Q, mu, M2 = result.W or 0, result.Q or 0, result.mu or 0, result.M2 or 0
    if not finite(W) or not finite(Q) or not finite(mu) or not finite(M2) or W < 0 or Q < 0 or M2 < 0
        or (result.n ~= nil and (not finite(result.n) or result.n < 0)) then
        return nil, "invalid_moment_state"
    end
    local W1 = rho * W + w
    if not finite(W1) then return nil, "moment_numeric_overflow" end
    result.n = (result.n or 0) + (w > 0 and 1 or 0)
    if W1 <= 0 then
        result.W, result.Q, result.mu, result.M2 = 0, 0, 0, 0
        return result
    end
    local delta = x - mu
    local mu1 = mu + w / W1 * delta
    result.W, result.Q, result.mu = W1, rho * rho * Q + w * w, mu1
    result.M2 = math.max(0, rho * M2 + w * delta * (x - mu1))
    if not finite(result.Q) or not finite(result.mu) or not finite(result.M2) then return nil, "moment_numeric_overflow" end
    return result
end

function Learning.momentsMerge(a, b)
    a, b = a or {}, b or {}
    if type(a) ~= "table" or type(b) ~= "table" then return nil, "invalid_moment_state" end
    for _, state in ipairs({a, b}) do
        for _, name in ipairs({"W", "Q", "mu", "M2", "n"}) do
            if state[name] ~= nil and not finite(state[name]) then return nil, "invalid_moment_state" end
            if name ~= "mu" and (state[name] or 0) < 0 then return nil, "invalid_moment_state" end
        end
    end
    if a.unit and b.unit and a.unit ~= b.unit then return nil, "incompatible_units" end
    if a.signature and b.signature and a.signature ~= b.signature then return nil, "incompatible_moments" end
    local W1, W2 = a.W or 0, b.W or 0
    if not finite(W1) or not finite(W2) or W1 < 0 or W2 < 0 then return nil, "invalid_moment_weight" end
    if W1 == 0 then return copy(b) end
    if W2 == 0 then return copy(a) end
    local W, delta = W1 + W2, (b.mu or 0) - (a.mu or 0)
    local result = {W=W, Q=(a.Q or 0) + (b.Q or 0), mu=(a.mu or 0) + delta * W2 / W,
        M2=(a.M2 or 0) + (b.M2 or 0) + delta * delta * (W1 / W) * W2,
        n=(a.n or 0) + (b.n or 0), unit=a.unit or b.unit, signature=a.signature or b.signature}
    if not finite(result.W) or not finite(result.Q) or not finite(result.mu) or not finite(result.M2) then
        return nil, "moment_numeric_overflow"
    end
    return result
end

function Learning.momentsSummary(state)
    state = state or {}
    local W, Q = state.W or 0, state.Q or 0
    return {mean=W > 0 and state.mu or nil, variance=W > 0 and (state.M2 or 0) / W or nil,
        effectiveWeight=Q > 0 and W * W / Q or 0, observations=state.n or 0,
        interpretation="weight_diagnostic_not_independent_trip_count"}
end

function Learning.periodicOpportunities(lower, upper, period, phase)
    phase = phase or 0
    if not finite(lower) or not finite(upper) or upper < lower or not finite(period) or period <= 0
        or not finite(phase) then return nil, "invalid_periodic_interval" end
    return math.floor((upper - phase) / period) - math.floor((lower - phase) / period)
end

function Learning.periodicSignal(opportunities, q)
    if not finite(opportunities) or opportunities < 0 or opportunities ~= math.floor(opportunities) then
        return nil, "invalid_opportunity_count"
    end
    if type(q) == "table" then
        if #q ~= opportunities then return nil, "missing_tick_probabilities" end
        local remaining = 1
        for _, probability in ipairs(q) do
            if not finite(probability) or probability < 0 or probability > 1 then return nil, "invalid_probability" end
            remaining = remaining * (1 - probability)
        end
        return 1 - remaining
    end
    if not finite(q) or q < 0 or q > 1 then return nil, "invalid_probability" end
    if opportunities == 0 then return 0 end
    if q == 1 then return 1 end
    return 1 - math.exp(opportunities * math.log(1 - q))
end

local function ruleProperties(rules)
    local result = {}
    for name, value in pairs((rules or {}).properties or {}) do
        if type(value) == "table" then
            result[name] = {value=copy(value.value), source=value.source or "unavailable",
                verified=value.source == "verified_session_property" and value.verified == true,
                adapterVersion=value.adapterVersion, applicability=value.applicability or "unknown"}
        end
    end
    return result
end

function Learning.ruleStatus(rules, context)
    rules, context = rules or {}, context or {}
    local properties = ruleProperties(rules)
    local result = {properties=properties, status="unknown", currentContents="unverified",
        adapterVersion=rules.adapterVersion, uncertainty="unknown_current_eligibility_and_unseen_changes"}
    local interval = properties.intervalHours
    local schedule = rules.schedule
    if interval and interval.verified and finite(interval.value) and interval.value > 0
        and type(schedule) == "table" and schedule.verified == true and schedule.family == "periodic"
        and schedule.timeBasis == "game_hours" and finite(schedule.phaseHours) and finite(context.gameHours) then
        local notBefore = context.gameHours
        local blocking = properties.visitBlockHours
        if blocking and blocking.verified and finite(blocking.value) and finite(context.lastVisitGameHours) then
            notBefore = math.max(notBefore, context.lastVisitGameHours + blocking.value)
        end
        local tick = math.max(math.floor((context.gameHours - schedule.phaseHours) / interval.value) + 1,
            math.ceil((notBefore - schedule.phaseHours) / interval.value))
        result.status, result.firstPossibleGameHours = "known_conditional_schedule", schedule.phaseHours + tick * interval.value
        result.windowMeaning = "possible_eligible_opportunity_not_confirmed_restock_or_current_stock"
        result.inspectionFeedback = blocking and blocking.verified and "revisiting_may_postpone_visit_block" or "unknown"
    end
    local threshold = properties.threshold
    if threshold and threshold.verified and rules.strictPredicateVerified == true and rules.comparator == "<"
        and context.currentCountKnownUntouched == true and finite(context.currentCount)
        and finite(threshold.value) and context.currentCount >= threshold.value then
        result.status = "ineligible_under_verified_count_predicate"
        result.firstPossibleGameHours = nil
    end
    if type(rules.locationEligibility) == "table" and rules.locationEligibility.verified == true
        and rules.locationEligibility.eligible == false then
        result.status, result.reason = "ineligible_under_verified_location_rule", rules.locationEligibility.reason
        result.firstPossibleGameHours = nil
    end
    return result
end

local function updateMechanics(model, interval)
    local mechanics, rules = model.mechanics, interval.rules or {}
    mechanics.properties = ruleProperties(rules)
    mechanics.lastEventInterval = {lower=interval.lowerHours, upper=interval.upperHours,
        meaning="detectable_change_interval_not_insertion_time"}
    if #mechanics.hypotheses == 0 and type(rules.hypotheses) == "table" then
        for index, candidate in ipairs(rules.hypotheses) do
            if index > MAX_HYPOTHESES then mechanics.boundaryReached = true; break end
            local hypothesis = copy(candidate)
            hypothesis.id = hypothesis.id or "hypothesis-" .. index
            hypothesis.logSupport = finite(hypothesis.logSupport) and hypothesis.logSupport or 0
            mechanics.hypotheses[#mechanics.hypotheses + 1] = hypothesis
        end
    end
    local clean = interval.sync == "verified" and interval.identityQuality == "verified"
        and interval.origin == "natural" and not contaminated(interval.contamination)
    if not clean then mechanics.coverage = "contaminated_or_unverified"; return end
    if interval.outcome and interval.naturalConfirmed == true and interval.preCountKnownUntouched == true
        and interval.countSemanticsVerified == true and finite(interval.preCount)
        and rules.strictPredicateVerified == true and rules.comparator == "<" then
        local lowerBound = math.floor(interval.preCount) + 1
        mechanics.bounds.thresholdAtLeast = math.max(mechanics.bounds.thresholdAtLeast or 0, lowerBound)
        mechanics.bounds.condition = "confirmed_natural_event_with_known_untouched_precount_and_verified_strict_predicate"
    end
    local updated = false
    for _, hypothesis in ipairs(mechanics.hypotheses) do
        local nuisance = hypothesis.nuisance
        if type(nuisance) == "table" and nuisance.validated == true then
            local e, r, d, a = nuisance.eligibleOpportunity, nuisance.replenishment, nuisance.detectability, nuisance.alternative
            local valid = true
            for _, value in ipairs({e or -1, r or -1, d or -1, a or -1}) do
                if not finite(value) or value < 0 or value > 1 then valid = false end
            end
            if valid and hypothesis.schedule == "periodic" and hypothesis.scheduleValidated == true then
                local count = Learning.periodicOpportunities(interval.lowerHours, interval.upperHours,
                    hypothesis.periodHours, hypothesis.phaseHours)
                if count then e = Learning.periodicSignal(count, e) else valid = false end
            end
            if valid then
                local natural = e * r * d
                local probability = natural + (1 - natural) * a
                local likelihood = interval.outcome and probability or 1 - probability
                local quality = math.min(1, math.max(0, interval.qualityWeight or 1))
                hypothesis.logSupport = hypothesis.logSupport + quality * math.log(math.max(1e-12, likelihood))
                updated = true
            end
        end
    end
    if updated then
        local maximum = mechanics.residualLogSupport
        for _, hypothesis in ipairs(mechanics.hypotheses) do maximum = math.max(maximum, hypothesis.logSupport) end
        mechanics.residualLogSupport = mechanics.residualLogSupport - maximum
        for _, hypothesis in ipairs(mechanics.hypotheses) do hypothesis.logSupport = hypothesis.logSupport - maximum end
        mechanics.coverage = "conditional_support_only"
    else
        mechanics.coverage = "nuisance_causes_unidentified"
    end
    local threshold = mechanics.properties.threshold
    if threshold and threshold.verified and interval.naturalConfirmed == true and interval.preCountKnownUntouched == true
        and rules.strictPredicateVerified == true and rules.comparator == "<" and finite(interval.preCount)
        and finite(threshold.value) and interval.preCount >= threshold.value and interval.outcome then
        mechanics.contradictions = mechanics.contradictions + 1
        mechanics.diagnostic = "custom_behavior_or_incomplete_rule_coverage"
    end
end

local function accumulateCalibration(calibration, forecast, interval, y)
    local errorValue = (forecast.probability - y) ^ 2
    calibration.count = calibration.count + 1
    calibration.sumBrier = calibration.sumBrier + errorValue
    calibration.baselineBrier = calibration.baselineBrier + (forecast.baselineProbability - y) ^ 2
    local index = tostring(math.min(9, math.floor(forecast.probability * 10)) + 1)
    local bin = calibration.bins[index] or {count=0, sumPredicted=0, sumObserved=0}
    bin.count, bin.sumPredicted, bin.sumObserved = bin.count + 1,
        bin.sumPredicted + forecast.probability, bin.sumObserved + y
    calibration.bins[index] = bin
    local buildingId, windowId = text(interval.buildingId), text(interval.windowId)
    if not calibration.buildings[buildingId] and calibration.buildingCount < MAX_SEEN then
        calibration.buildings[buildingId] = true
        calibration.buildingCount = calibration.buildingCount + 1
    end
    if not calibration.windows[windowId] and calibration.windowCount < MAX_SEEN then
        calibration.windows[windowId] = true
        calibration.windowCount = calibration.windowCount + 1
    end
    appendBounded(calibration.recent, {forecastId=forecast.id, outcome=y, probability=forecast.probability,
        brier=errorValue, buildingId=interval.buildingId, windowId=interval.windowId}, MAX_COHORT)
    return errorValue
end

local function scoreForecast(model, interval, name)
    local forecast = interval.forecastId and model.forecasts[interval.forecastId]
    if not forecast then return false, "no_prospective_forecast" end
    if forecast.evaluated then return false, "forecast_already_evaluated" end
    if forecast.groupKey ~= name or forecast.baselineId ~= interval.baselineId then return false, "forecast_context_mismatch" end
    if not finite(forecast.createdGameHours) or forecast.createdGameHours > interval.lowerHours then
        return false, "forecast_not_before_outcome_interval"
    end
    if forecast.createdRevision > model.revision then return false, "forecast_revision_mismatch" end
    forecast = copy(forecast)
    model.forecasts[interval.forecastId] = forecast
    if not buildingHoldout(interval.buildingId) then
        forecast.evaluated, forecast.evaluation = true, "training_building_not_holdout"
        return false, "training_building_not_holdout"
    end
    if not finite(forecast.probability) then
        model.calibration.abstentions = model.calibration.abstentions + 1
        forecast.evaluated = true
        forecast.evaluation = "abstained"
        return false, "forecast_abstained"
    end
    local calibration, y = model.calibration, interval.outcome and 1 or 0
    local errorValue = accumulateCalibration(calibration, forecast, interval, y)
    local localCalibration = calibration.byGroup[name]
    if localCalibration then
        localCalibration = copyCalibration(localCalibration)
        calibration.byGroup[name] = localCalibration
    else
        if #calibration.groupOrder >= MAX_GROUPS then calibration.byGroup[table.remove(calibration.groupOrder, 1)] = nil end
        localCalibration = emptyCalibration()
        calibration.byGroup[name] = localCalibration
        calibration.groupOrder[#calibration.groupOrder + 1] = name
    end
    accumulateCalibration(localCalibration, forecast, interval, y)
    forecast.evaluated = true
    forecast.evaluation = {outcome=y, brier=errorValue, observedGameHours=interval.upperHours}
    return true
end

local function calibrationStatus(calibration)
    local count = calibration.count
    local enough = count >= 100 and calibration.buildingCount >= 20 and calibration.windowCount >= 5
    local maximumGap, populated = 0, 0
    for _, bin in pairs(calibration.bins) do
        if bin.count >= 10 then
            populated = populated + 1
            maximumGap = math.max(maximumGap, math.abs(bin.sumPredicted / bin.count - bin.sumObserved / bin.count))
        end
    end
    local brier = count > 0 and calibration.sumBrier / count or nil
    local baseline = count > 0 and calibration.baselineBrier / count or nil
    local calibrated = enough and populated >= 1 and maximumGap <= 0.1 and brier <= baseline
    return {prospectiveOutcomes=count, buildings=calibration.buildingCount, windows=calibration.windowCount,
        brier=brier, constantBaselineBrier=baseline, maximumReliabilityGap=maximumGap,
        populatedBins=populated, percentageEnabled=calibrated,
        meaning="detectable_new_contents_on_comparable_revisits", policy=calibration.policy,
        thresholds={outcomes=100, buildings=20, windows=5, binCount=10, maxGap=0.1}}
end

function Learning.updateRevisit(model, interval)
    if type(interval) ~= "table" or not interval.scopeId or not interval.rulesSignature
        or type(interval.outcome) ~= "boolean" or not finite(interval.lowerHours)
        or not finite(interval.upperHours) or interval.upperHours <= interval.lowerHours then
        return model, {accepted=false, reason="invalid_revisit_interval"}
    end
    local result = revisitState(model, interval)
    local cluster = clusterKey(interval)
    if not cluster then return result, {accepted=false, reason="missing_independence_cluster"} end
    if interval.sync ~= "verified" or interval.identityQuality ~= "verified"
        or contaminated(interval.contamination) then
        return result, {accepted=false, reason="contaminated_or_unverified_interval"}
    end
    if not remember(result, cluster) then return result, {accepted=false, reason="correlated_cluster"} end
    local name = revisitKey(interval)
    local scored, scoreReason = scoreForecast(result, interval, name)
    if buildingHoldout(interval.buildingId) then
        result.revision = result.revision + 1
        return result, {accepted=true, heldOut=true, groupKey=name, independentCluster=cluster,
            forecastScored=scored, scoreReason=scoreReason, calibration=calibrationStatus(result.calibration),
            mechanism="cause_uncertain", meaning="detectable_new_contents", modelUpdated=false}
    end
    local group = boundedGroup(result, name, function()
        return {alpha0=1, beta0=1, successes=0, failures=0, cohort={},
            prior="Beta(1,1)_no_borrowed_observations", outcome="detectable_new_contents",
            scopeId=interval.scopeId, rulesSignature=interval.rulesSignature,
            containerClass=interval.containerClass, timeBucket=interval.timeBucket or bucket(interval.elapsedHours),
            eligibilityEvidence=interval.eligibilityEvidence or "unknown", notRetained=0}
    end)
    local entry = {id=interval.id, clusterId=cluster, outcome=interval.outcome,
        buildingId=interval.buildingId, windowId=interval.windowId, lowerHours=interval.lowerHours,
        upperHours=interval.upperHours, inspectionPolicy=interval.inspectionPolicy or "ordinary_gameplay"}
    local removed = appendBounded(group.cohort, entry, MAX_COHORT)
    if removed then
        if removed.outcome then group.successes = group.successes - 1 else group.failures = group.failures - 1 end
        group.notRetained = group.notRetained + 1
    end
    if entry.outcome then group.successes = group.successes + 1 else group.failures = group.failures + 1 end
    group.lastGameHours = interval.upperHours
    updateMechanics(result, interval)
    result.revision = result.revision + 1
    return result, {accepted=true, groupKey=name, independentCluster=cluster, forecastScored=scored,
        scoreReason=scoreReason, calibration=calibrationStatus(result.calibration),
        mechanism="cause_uncertain", meaning="detectable_new_contents"}
end

function Learning.forecast(model, context)
    if type(context) ~= "table" or not context.scopeId or not context.rulesSignature then
        return {status="unknown", evidence="insufficient", message="Insufficient evidence to estimate."}, model
    end
    local result = revisitState(model, context, true)
    local name = revisitKey(context)
    local group = result.groups[name]
    local observations = group and group.successes + group.failures or 0
    local mean = group and (group.alpha0 + group.successes) /
        (group.alpha0 + group.beta0 + observations) or 0.5
    local localCalibration = result.calibration.byGroup[name] or emptyCalibration()
    local calibration = calibrationStatus(localCalibration)
    local probabilityBin = localCalibration.bins[tostring(math.min(9, math.floor(mean * 10)) + 1)]
    calibration.probabilityBinOutcomes = probabilityBin and probabilityBin.count or 0
    calibration.percentageEnabled = calibration.percentageEnabled and calibration.probabilityBinOutcomes >= 10
    result.forecastSequence = result.forecastSequence + 1
    local id = context.id or "revisit-forecast-" .. result.forecastSequence
    if result.forecasts[id] then return copy(result.forecasts[id].public), result end
    local rules = ruleProperties(context.rules)
    local ruleStatus = Learning.ruleStatus(context.rules, context)
    local status, message = "unknown", "Insufficient evidence to estimate."
    if observations >= 5 then
        status = "estimated"
        message = mean >= 0.6 and "Likely worth revisiting; based on comparable visits."
            or "Comparable visits have not consistently revealed new contents."
    end
    if status == "unknown" and ruleStatus.firstPossibleGameHours then
        status, message = "rule_window", "Next eligible restock window is conditional; current contents unverified."
    end
    local threshold = rules.threshold
    if threshold and threshold.verified and context.rules.strictPredicateVerified == true
        and context.rules.comparator == "<" and context.currentCountKnownUntouched == true
        and finite(context.currentCount) and finite(threshold.value) and context.currentCount >= threshold.value then
        status, message = "ineligible", "Not eligible under the known rule; current contents unverified."
    end
    local public = {id=id, version=1, scopeId=context.scopeId, rulesSignature=context.rulesSignature,
        status=status, sourceClass="inference", evidence=observations >= 20 and "medium" or "low",
        meaning="detectable_new_contents_on_comparable_revisits", message=message,
        observations=observations, timeBucket=context.timeBucket or bucket(context.elapsedHours),
        createdGameHours=context.gameHours, createdSessionMs=context.sessionMs,
        baselineId=context.baselineId, modelRevision=result.revision, calibration=calibration,
        currentContents="unverified", ruleProperties=rules, ruleStatus=ruleStatus,
        buildingHoldout=buildingHoldout(context.buildingId),
        inspectionPolicy=context.inspectionPolicy or "ordinary_gameplay",
        uncertainty=observations < 5 and "sparse_comparable_visits" or "observational_and_interval_censored"}
    if calibration.percentageEnabled and observations >= 20 and status ~= "ineligible" then public.probability = mean end
    if finite(context.expiresGameHours) then public.expiresGameHours = context.expiresGameHours end
    result.forecasts[id] = {id=id, groupKey=name, baselineId=context.baselineId,
        probability=observations >= 5 and mean or nil, baselineProbability=0.5,
        createdGameHours=context.gameHours, createdSessionMs=context.sessionMs,
        createdRevision=result.revision, public=copy(public), evaluated=false}
    local removed = appendBounded(result.forecastOrder, id, MAX_FORECASTS)
    if removed then result.forecasts[removed] = nil end
    return public, result
end

function Learning.revisitSummary(model)
    if type(model) ~= "table" or model.kind ~= "revisit" then return {status="unknown"} end
    return {scopeId=model.scopeId, rulesSignature=model.rulesSignature, revision=model.revision,
        calibration=calibrationStatus(model.calibration), mechanics=copy(model.mechanics),
        retainedGroups=#model.groupOrder, notRetainedGroups=model.notRetainedGroups}
end

local function travelKey(context, parent)
    return key({context.vehicleClass, context.vehicleDefinition, parent and "all_roads" or context.roadClass,
        context.towClass or "unknown", context.rulesSignature, context.distanceUnit or "tile",
        context.mapSignature or "unknown", context.vehicleSignature or "unknown", context.loadSignature or "unknown"})
end

local function emptyTravel(scopeId)
    return {schema=1, kind="travel", version=1, revision=0, scopeId=scopeId,
        groups={}, groupOrder={}, parents={}, parentOrder={}, seen={}, seenOrder={}, notRetainedGroups=0,
        sessions={}, sessionOrder={},
        featureAccounting="inclusive_traversal_seconds_and_fuel_no_added_turn_or_idle_cost",
        evaluation={count=0, timeErrors={}, fuelErrors={},
            policy="stored_before_trip_cluster_holdout_no_segment_variance_sum"}, diagnostics={}}
end

local function residualBounds(values)
    if #values < 5 then return nil end
    local ordered = copy(values)
    table.sort(ordered)
    return {lower=ordered[math.max(1, math.floor(#ordered * 0.1))],
        upper=ordered[math.min(#ordered, math.ceil(#ordered * 0.9))], count=#ordered,
        meaning="recent_completed_route_residual_quantiles_not_independent_segment_variances"}
end

local function travelGroup(model, name, parent)
    if parent then
        local group = model.parents[name]
        if not group then
            if #model.parentOrder >= MAX_GROUPS then
                model.parents[table.remove(model.parentOrder, 1)] = nil
                model.notRetainedGroups = model.notRetainedGroups + 1
            end
            group = {time={}, fuel={}, trips=0, fuelTrips=0, pendingFuel=nil}
            model.parents[name] = group
            model.parentOrder[#model.parentOrder + 1] = name
        end
        return group
    end
    return boundedGroup(model, name, function() return {time={}, fuel={}, trips=0, fuelTrips=0, pendingFuel=nil} end)
end

local function fuelObservation(trip, group)
    local fuel = trip.fuel
    if type(fuel) ~= "table" then return nil, "fuel_unavailable" end
    if fuel.stable ~= true or not finite(fuel.start) or not finite(fuel.finish)
        or not finite(fuel.quantum) or fuel.quantum < 0 or fuel.leak == true or fuel.unknownExternalChange == true
        or fuel.tankIdStart == nil or fuel.tankIdStart ~= fuel.tankIdEnd
        or not fuel.units or contaminated(fuel.contamination) then
        group.pendingFuel = nil
        return nil, "fuel_interval_contaminated_or_unverified"
    end
    local refueled, removed = fuel.refueled or 0, fuel.removed or 0
    if not finite(refueled) or not finite(removed) or refueled < 0 or removed < 0 then
        group.pendingFuel = nil
        return nil, "invalid_known_fuel_actions"
    end
    local consumption = fuel.start + refueled - removed - fuel.finish
    if consumption < -fuel.quantum then group.pendingFuel = nil; return nil, "unexplained_fuel_increase" end
    consumption = math.max(0, consumption)
    local pending = group.pendingFuel
    if pending and (pending.tankId ~= fuel.tankIdStart or pending.units ~= fuel.units
        or pending.endSessionMs ~= trip.sessionStartMs or math.abs(pending.finish - fuel.start) > fuel.quantum) then
        pending = nil
    end
    pending = pending or {consumption=0, distance=0, tankId=fuel.tankIdStart, units=fuel.units, trips=0}
    pending.consumption, pending.distance = pending.consumption + consumption, pending.distance + trip.distanceTiles
    pending.trips, pending.endSessionMs, pending.finish = pending.trips + 1, trip.sessionEndMs, fuel.finish
    if pending.consumption < math.max(0.001, 2 * fuel.quantum) then
        group.pendingFuel = pending
        return nil, "below_fuel_quantization"
    end
    group.pendingFuel = nil
    return {rate=pending.consumption / pending.distance, consumption=pending.consumption,
        units=fuel.units, contributingTrips=pending.trips}
end

function Learning.updateTravel(model, trip)
    if type(trip) ~= "table" or not trip.scopeId or not trip.id or type(trip.context) ~= "table"
        or not trip.context.vehicleClass or not trip.context.vehicleDefinition or not trip.context.roadClass
        or trip.completed ~= true or trip.clockBasis ~= "active_wall" or trip.mapMatch ~= "verified"
        or not finite(trip.activeSeconds) or trip.activeSeconds <= 0 or not finite(trip.distanceTiles)
        or trip.distanceTiles <= 0 or not finite(trip.sessionStartMs) or not finite(trip.sessionEndMs)
        or not finite(trip.activeSeconds / trip.distanceTiles)
        or trip.sessionEndMs <= trip.sessionStartMs or trip.activeSeconds > (trip.sessionEndMs - trip.sessionStartMs) / 1000 + 0.01
        or contaminated(trip.contamination) or trip.teleport == true or trip.accelerationUnsupported == true then
        return model, {accepted=false, reason="invalid_or_contaminated_traversal"}
    end
    if ((trip.pausedSeconds or 0) > 0 or (trip.voluntaryStopSeconds or 0) > 0)
        and trip.activeTimeCorrected ~= true then return model, {accepted=false, reason="unresolved_pause_or_voluntary_stop"} end
    local learnTime, learnFuel = trip.learnTime ~= false, trip.learnFuel ~= false
    if not learnTime and not learnFuel then return model, {accepted=false, reason="travel_learning_disabled"} end
    local result = type(model) == "table" and model.kind == "travel" and model.scopeId == trip.scopeId
        and copy(model) or emptyTravel(trip.scopeId)
    local sessionId = text(trip.sessionId or "unspecified_session")
    local previous = result.sessions[sessionId]
    if previous and trip.sessionStartMs < previous.endSessionMs then
        return result, {accepted=false, reason="overlapping_traversal_or_clock_reset_requires_session_id"}
    end
    local cluster = text(trip.clusterId or trip.id)
    if not remember(result, cluster) then return result, {accepted=false, reason="duplicate_trip_cluster"} end
    if not previous then
        local removed = appendBounded(result.sessionOrder, sessionId, 16)
        if removed then result.sessions[removed] = nil end
    end
    result.sessions[sessionId] = {endSessionMs=trip.sessionEndMs, tripId=trip.id}
    local child = travelGroup(result, travelKey(trip.context, false), false)
    local parent = travelGroup(result, travelKey(trip.context, true), true)
    local rate = trip.activeSeconds / trip.distanceTiles
    local prediction = trip.prediction
    if type(prediction) == "table" and finite(prediction.createdSessionMs)
        and prediction.createdSessionMs <= trip.sessionStartMs and prediction.modelRevision
        and prediction.modelRevision <= result.revision and prediction.scopeId == trip.scopeId then
        if learnTime and finite(prediction.expectedSeconds) then
            appendBounded(result.evaluation.timeErrors, trip.activeSeconds - prediction.expectedSeconds, MAX_RESIDUALS)
            result.evaluation.count = result.evaluation.count + 1
        end
    end
    local rho = finite(trip.rho) and math.max(0, math.min(1, trip.rho)) or 1
    if learnTime then
        local childTime, timeError = Learning.momentsUpdate(child.time, rate, 1, rho)
        local parentTime = Learning.momentsUpdate(parent.time, rate, 1, rho)
        if not childTime or not parentTime then return model, {accepted=false, reason=timeError or "moment_numeric_overflow"} end
        child.time, parent.time = childTime, parentTime
        child.trips, parent.trips = child.trips + 1, parent.trips + 1
    end
    local fuel, fuelReason
    if learnFuel then fuel, fuelReason = fuelObservation(trip, child)
    else child.pendingFuel, fuelReason = nil, "fuel_learning_disabled" end
    if fuel then
        local compatible = (child.fuel.unit == nil or child.fuel.unit == fuel.units)
            and (parent.fuel.unit == nil or parent.fuel.unit == fuel.units)
        if compatible then
            child.fuel.unit, parent.fuel.unit = fuel.units, fuel.units
            local childFuel = Learning.momentsUpdate(child.fuel, fuel.rate, 1, rho)
            local parentFuel = Learning.momentsUpdate(parent.fuel, fuel.rate, 1, rho)
            if childFuel and parentFuel then
                child.fuel, parent.fuel = childFuel, parentFuel
                child.fuelTrips, parent.fuelTrips = child.fuelTrips + 1, parent.fuelTrips + 1
            else fuelReason = "fuel_moment_numeric_overflow" end
            if childFuel and parentFuel and prediction and prediction.scopeId == trip.scopeId and finite(prediction.createdSessionMs)
                and prediction.createdSessionMs <= trip.sessionStartMs and finite(prediction.expectedFuel)
                and fuel.contributingTrips == 1 then
                appendBounded(result.evaluation.fuelErrors, fuel.consumption - prediction.expectedFuel, MAX_RESIDUALS)
            end
        else fuelReason = "incompatible_fuel_units" end
    end
    result.revision = result.revision + 1
    result.diagnostics = {fuel=fuelReason, clockBasis="active_wall", causeOfDelays="unspecified"}
    return result, {accepted=true, secondsPerTile=learnTime and rate or nil, fuelPerTile=fuel and fuel.rate,
        fuelReason=fuelReason, featureAccounting=result.featureAccounting, independentTripCluster=cluster}
end

local function shrunkRate(child, parent, field)
    local own = child and child[field]
    local broader = parent and parent[field]
    local minimum = field == "fuel" and 5 or 3
    if not own or (own.W or 0) == 0 then
        if broader and (broader.W or 0) >= minimum then return broader.mu, "parent_class_prior", broader.unit end
        return nil
    end
    local strength = math.min(1, (own.W or 0) / 5)
    if broader and (broader.W or 0) > (own.W or 0) then
        local siblingWeight = broader.W - own.W
        local siblingMean = (broader.mu * broader.W - own.mu * own.W) / siblingWeight
        return strength * own.mu + (1 - strength) * siblingMean, "coarse_class_shrinkage", own.unit
    end
    if (own.W or 0) >= minimum then return own.mu, "comparable_completed_trips", own.unit end
    return nil
end

function Learning.predictTravel(model, route)
    if type(model) ~= "table" or model.kind ~= "travel" or type(route) ~= "table"
        or model.scopeId ~= route.scopeId then return {status="unknown", reason="compatible_travel_history_unavailable"} end
    local seconds, fuel, distance, timeCovered, fuelCovered = 0, 0, 0, 0, 0
    local fuelUnit, coverage = nil, {}
    for _, segment in ipairs(route.segments or {}) do
        if finite(segment.distanceTiles) and segment.distanceTiles > 0 and type(segment.context) == "table" then
            local length, context = segment.distanceTiles, segment.context
            local child = model.groups[travelKey(context, false)]
            local parent = model.parents[travelKey(context, true)]
            local timeRate, timeSource = shrunkRate(child, parent, "time")
            local fuelRate, fuelSource, unit = shrunkRate(child, parent, "fuel")
            distance = distance + length
            if timeRate then seconds, timeCovered = seconds + length * timeRate, timeCovered + length end
            if fuelRate and (fuelUnit == nil or fuelUnit == unit) then
                fuel, fuelCovered, fuelUnit = fuel + length * fuelRate, fuelCovered + length, unit
            end
            coverage[#coverage + 1] = {distanceTiles=length, timeSource=timeSource or "unavailable",
                fuelSource=fuelSource or "unavailable"}
        end
    end
    local complete = distance > 0 and timeCovered == distance
    return {status=complete and "estimated" or "unknown", expectedSeconds=complete and seconds or nil,
        expectedFuel=distance > 0 and fuelCovered == distance and fuel or nil, fuelUnits=fuelUnit,
        timeCoverage=distance > 0 and timeCovered / distance or 0,
        fuelCoverage=distance > 0 and fuelCovered / distance or 0, coverage=coverage,
        scopeId=model.scopeId, modelRevision=model.revision, createdSessionMs=route.sessionMs,
        featureAccounting=model.featureAccounting, uncertainty=residualBounds(model.evaluation.timeErrors),
        fuelUncertainty=residualBounds(model.evaluation.fuelErrors),
        evidence="observed_completed_trips", clockBasis="active_wall", currentConditions="unverified"}
end

Learning.elapsedBucket = bucket

return Learning
