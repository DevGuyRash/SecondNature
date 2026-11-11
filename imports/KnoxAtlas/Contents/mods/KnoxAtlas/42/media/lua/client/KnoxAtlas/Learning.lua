local Tables=require "KnoxAtlas/Tables"
local Learning = {}

local MAX_GROUPS = 128
local MAX_COHORT = 128
local MAX_FORECASTS = 256
local MAX_SEEN = 512
local MAX_RESIDUALS = 64
local MAX_HYPOTHESES = 128
local MAX_MECHANICS_INTERVALS = 32
local MAX_REVISIT_LINEAGES = 2048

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
        if model.calibration and model.calibration.byGroup[oldest] then
            model.calibration.byGroup[oldest]=nil
            for index,name in ipairs(model.calibration.groupOrder) do if name==oldest then table.remove(model.calibration.groupOrder,index);break end end
        end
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
    return key({context.targetId or "full_count_net_change_v1", context.interestId or "any_canonical_item_v1",
        context.policyId or "full_count_v1", context.definitionSignature or "unknown",
        context.runtimeMode or "unknown", context.runtimeLane or "unknown", context.rulesGeneration or context.rulesSignature,
        context.contaminationMode or "strict", context.selectionPolicy or context.inspectionPolicy or "ordinary_gameplay",
        context.synchronizationMethod or "verified", context.scopeId, context.rulesSignature, context.containerClass,
        context.timeBucket or bucket(context.elapsedHours),
        context.eligibilityEvidence or "unknown", context.contaminationContext or "clean_observation",
        context.evidenceBasis or "verified_identity", context.inspectionPolicy or "ordinary_gameplay",
        context.dependenceBasis or "reported_building_identity"})
end

local function clusterKey(context)
    if not context.dependenceClusterId or not context.windowId then return nil end
    return key({revisitKey(context), context.dependenceClusterId, context.windowId})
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
        policy="prospective_temporal_and_retained_physical_building_cluster_holdout"}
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
    return {schema=2, kind="revisit", version=2, revision=0, scopeId=scopeId,
        rulesSignature=rulesSignature, groups={}, groupOrder={}, seen={}, seenOrder={},
        forecasts={}, forecastOrder={}, forecastSequence=0, notRetainedGroups=0,
        lineages={entries={}, aliases={}, count=0, aliasCount=0,
            policy="fixed_assignment_until_model_generation_retires_no_identity_eviction"},
        calibration=calibration,
        mechanics={hypotheses={}, residualLogSupport=0, scoreMeaning="tempered_support_not_probability",
            bounds={}, contradictions=0, coverage="unknown", boundaryReached=false}}
end

local function retirePending(model, reason)
    local forecasts = shallow(model.forecasts)
    for id, record in pairs(forecasts) do
        if not record.evaluated then
            record = copy(record)
            forecasts[id] = record
            record.evaluated, record.evaluation = true, {status="expired", reason=reason}
        end
    end
    return forecasts
end

local function revisitState(model, context, forecasting, retirementReason)
    if type(model) ~= "table" or model.kind ~= "revisit" or model.version ~= 2 then
        return emptyRevisit(context.scopeId, context.rulesSignature)
    end
    if model.scopeId ~= context.scopeId then return emptyRevisit(context.scopeId, context.rulesSignature) end
    if model.rulesSignature ~= context.rulesSignature or retirementReason then
        local result = emptyRevisit(context.scopeId, context.rulesSignature)
        local reason = retirementReason or "rules_generation_changed"
        result.forecasts, result.forecastOrder = retirePending(model, reason), copy(model.forecastOrder)
        result.forecastSequence = model.forecastSequence
        result.previousGeneration = {scopeId=model.scopeId, rulesSignature=model.rulesSignature,
            revision=model.revision, reason=reason}
        return result
    end
    local result = shallow(model)
    result.forecasts, result.forecastOrder = shallow(model.forecasts), copy(model.forecastOrder)
    result.lineages = model.lineages and shallow(model.lineages)
        or {entries={}, aliases={}, count=0, aliasCount=0, legacyUnverified=(model.revision or 0)>0,
            policy="fixed_assignment_until_model_generation_retires_no_identity_eviction"}
    result.lineages.entries = shallow(result.lineages.entries)
    result.lineages.aliases = shallow(result.lineages.aliases)
    if not forecasting then
        result.groups, result.groupOrder = shallow(model.groups), copy(model.groupOrder)
        result.seen, result.seenOrder = shallow(model.seen), copy(model.seenOrder)
        result.calibration, result.mechanics = copyCalibration(model.calibration), copy(model.mechanics)
    end
    return result
end

function Learning.revisitGeneration(model, scopeId, rulesSignature, reason)
    if not model or not reason and model.scopeId == scopeId and model.rulesSignature == rulesSignature then return model end
    local result=revisitState(model, {scopeId=scopeId, rulesSignature=rulesSignature}, true, reason)
    result.lineages=nil
    return result
end

local function bindRevisitLineage(model, context)
    if model.lineages.suspended then return nil, "physical_lineage_not_retained" end
    if model.lineages.legacyUnverified then return nil, "legacy_training_lineage_unverified" end
    if model.lineages.conflict then return nil, "dependence_lineage_merge_requires_model_retirement" end
    local proposed = context.dependenceClusterId or context.buildingId
    if not proposed then return nil, "missing_independence_cluster" end
    local id = context.lineageId or key({context.scopeId, "reported-building", proposed})
    local lineage = model.lineages.entries[id]
    local alias = model.lineages.aliases[proposed]
    if lineage and alias and lineage.clusterId ~= alias then
        model.lineages.conflict = {lineageId=id, retainedClusterId=lineage.clusterId, proposedClusterId=proposed,
            otherClusterId=alias, revision=model.revision, meaning="prior_dependence_cannot_be_proven_independent"}
        return nil, "dependence_lineage_merge_requires_model_retirement"
    end
    if not alias then
        if model.lineages.aliasCount >= MAX_REVISIT_LINEAGES then model.lineages.suspended=true;return nil, "revisit_cluster_alias_capacity_reached" end
        alias = lineage and lineage.clusterId or proposed
        model.lineages.aliases[proposed] = alias
        model.lineages.aliasCount = model.lineages.aliasCount + 1
    end
    if not lineage then
        if model.lineages.count >= MAX_REVISIT_LINEAGES then
            model.lineages.suspended=true
            return nil, "revisit_lineage_capacity_reached"
        end
        lineage = {clusterId=alias, holdout=buildingHoldout(alias), opportunityEnds={}}
        model.lineages.entries[id] = lineage
        model.lineages.count = model.lineages.count + 1
    end
    local result = shallow(context)
    result.lineageId, result.dependenceClusterId = id, lineage.clusterId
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

local function mechanicsLikelihood(hypothesis, interval)
    local nuisance = hypothesis.nuisance
    if type(nuisance) ~= "table" or nuisance.validated ~= true then return nil end
    local e, r, d, a = nuisance.eligibleOpportunity, nuisance.replenishment, nuisance.detectability, nuisance.alternative
    for _, value in ipairs({e or -1, r or -1, d or -1, a or -1}) do
        if not finite(value) or value < 0 or value > 1 then return nil end
    end
    if finite(hypothesis.threshold) and interval.strictCountPredicate and interval.preCountKnownUntouched
        and interval.countSemanticsVerified and finite(interval.preCount) and interval.preCount >= hypothesis.threshold then e = 0 end
    if hypothesis.schedule == "periodic" then
        if hypothesis.scheduleValidated ~= true then return nil end
        local count = Learning.periodicOpportunities(interval.lowerHours, interval.upperHours,
            hypothesis.periodHours, hypothesis.phaseHours)
        if not count then return nil end
        e = Learning.periodicSignal(count, e)
    end
    local natural = e * r * d
    local probability = natural + (1 - natural) * a
    return interval.outcome and probability or 1 - probability
end

local function scoreMechanics(hypothesis, cohort)
    local support, count = 0, 0
    for _, interval in ipairs(cohort) do
        if interval.ruleScopeKey == hypothesis.ruleScopeKey then
            local likelihood = mechanicsLikelihood(hypothesis, interval)
            if not likelihood then hypothesis.logSupport, hypothesis.scoredIntervals = 0, 0; return false end
            support = support + interval.qualityWeight * math.log(math.max(1e-12, likelihood))
            count = count + 1
        end
    end
    hypothesis.logSupport, hypothesis.scoredIntervals = support, count
    return count > 0
end

local function hypothesisKey(candidate)
    return key({text(candidate.ruleScopeKey), text(candidate.rootId or candidate.id), text(candidate.schedule), text(candidate.threshold),
        text(candidate.periodHours), text(candidate.phaseHours)})
end

local function refineMechanics(mechanics, limit, revision, scopeKey)
    local best, signatures = nil, {}
    for _, candidate in ipairs(mechanics.hypotheses) do
        signatures[hypothesisKey(candidate)] = true
        if candidate.ruleScopeKey == scopeKey and candidate.scoredIntervals and candidate.scoredIntervals > 0
            and (not best or candidate.logSupport > best.logSupport) then best = candidate end
    end
    mechanics.search = mechanics.search or {refinements=0, lineage={}}
    local search = mechanics.search
    search.limit, search.residualMeaning = limit, "unbounded_other_unknown_not_a_server_cap"
    if not best then search.state = "qualitative_only_unvalidated_nuisance_or_schedule"; return end
    local proposals = {}
    local function proposal(field, value, reason)
        if not finite(value) or value < 0 then return end
        local candidate = copy(best)
        candidate.rootId = best.rootId or best.id
        candidate[field] = value
        if signatures[hypothesisKey(candidate)] then return end
        proposals[#proposals + 1] = {candidate=candidate, reason=reason}
    end
    local lower = mechanics.bounds.thresholdAtLeast
    if finite(best.threshold) then
        if lower and best.threshold < lower then proposal("threshold", lower, "expand_beyond_observed_threshold_boundary")
        else
            local smaller, larger
            for _, candidate in ipairs(mechanics.hypotheses) do
                if candidate.ruleScopeKey == scopeKey and finite(candidate.threshold) then
                    if candidate.threshold < best.threshold then smaller = math.max(smaller or candidate.threshold, candidate.threshold) end
                    if candidate.threshold > best.threshold then larger = math.min(larger or candidate.threshold, candidate.threshold) end
                end
            end
            if not larger then proposal("threshold", math.max(best.threshold + 1, best.threshold * 2), "expand_threshold_upper_boundary") end
            if not smaller then proposal("threshold", math.max(lower or 1, math.floor(best.threshold / 2)), "expand_threshold_lower_boundary") end
            if larger and larger - best.threshold > 1 then proposal("threshold", math.floor((best.threshold + larger) / 2), "refine_threshold_cell") end
        end
    end
    if best.schedule == "periodic" and best.scheduleValidated == true and finite(best.periodHours) and best.periodHours > 0 then
        local smaller, larger
        for _, candidate in ipairs(mechanics.hypotheses) do
            if candidate.ruleScopeKey == scopeKey and candidate.schedule == "periodic" and finite(candidate.periodHours) then
                if candidate.periodHours < best.periodHours then smaller = math.max(smaller or candidate.periodHours, candidate.periodHours) end
                if candidate.periodHours > best.periodHours then larger = math.min(larger or candidate.periodHours, candidate.periodHours) end
            end
        end
        if not smaller then proposal("periodHours", best.periodHours / 2, "expand_period_lower_boundary") end
        if not larger then proposal("periodHours", best.periodHours * 2, "expand_period_upper_boundary") end
        if smaller then proposal("periodHours", (smaller + best.periodHours) / 2, "refine_period_cell") end
        if larger then proposal("periodHours", (larger + best.periodHours) / 2, "refine_period_cell") end
        if finite(best.phaseHours) then proposal("phaseHours", (best.phaseHours + best.periodHours / 2) % best.periodHours, "refine_phase_alternative") end
    end
    local selected = proposals[1]
    if not selected then search.state = "retained_alternatives_and_unknown"; return end
    local child = selected.candidate
    child.parentId, child.id = best.id, "refined-hypothesis-" .. tostring(search.refinements + 1)
    child.createdRevision = revision
    if not scoreMechanics(child, mechanics.cohort) then search.state = "unscorable_candidate_kept_unknown"; return end
    local retired
    if #mechanics.hypotheses >= limit then
        local worst
        for index, candidate in ipairs(mechanics.hypotheses) do
            if candidate.ruleScopeKey == scopeKey and candidate.scoredIntervals and candidate.scoredIntervals > 0
                and (not worst or candidate.logSupport < mechanics.hypotheses[worst].logSupport) then worst = index end
        end
        if not worst then search.state = "capacity_kept_unknown"; return end
        retired = table.remove(mechanics.hypotheses, worst)
    end
    mechanics.hypotheses[#mechanics.hypotheses + 1] = child
    search.refinements = search.refinements + 1
    search.state, search.lastReason = "expanded_or_refined", selected.reason
    mechanics.boundaryReached = true
    appendBounded(search.lineage, {revision=revision, parentId=child.parentId, candidateId=child.id,
        reason=selected.reason, retiredId=retired and retired.id, retainedIntervals=child.scoredIntervals,
        ruleScopeKey=scopeKey}, 16)
end

local function updateMechanics(model, interval)
    local mechanics, rules = model.mechanics, interval.rules or {}
    local limit = finite(rules.hypothesisLimit) and math.max(1, math.min(MAX_HYPOTHESES, math.floor(rules.hypothesisLimit))) or MAX_HYPOTHESES
    local scope = {containerClass=interval.containerClass, eligibilityEvidence=interval.eligibilityEvidence or "unknown",
        contaminationContext=interval.contaminationContext or "clean_observation"}
    local scopeKey = key({text(scope.containerClass), scope.eligibilityEvidence, scope.contaminationContext})
    mechanics.boundsByScope, mechanics.scopeOrder = mechanics.boundsByScope or {}, mechanics.scopeOrder or {}
    if not mechanics.boundsByScope[scopeKey] then
        local retired = appendBounded(mechanics.scopeOrder, scopeKey, MAX_GROUPS)
        if retired then mechanics.boundsByScope[retired] = nil end
        mechanics.boundsByScope[scopeKey] = {}
    end
    mechanics.bounds, mechanics.boundsScope = mechanics.boundsByScope[scopeKey], copy(scope)
    mechanics.properties = ruleProperties(rules)
    mechanics.lastEventInterval = {lower=interval.lowerHours, upper=interval.upperHours,
        meaning="detectable_change_interval_not_insertion_time"}
    local hasScope = false
    for _, candidate in ipairs(mechanics.hypotheses) do
        if candidate.ruleScopeKey == scopeKey then hasScope = true; break end
    end
    if not hasScope and type(rules.hypotheses) == "table" and #rules.hypotheses > 0 then
        if mechanics.hypothesisSource == "qualitative_defaults" then mechanics.hypotheses = {} end
        mechanics.hypothesisSource = "provided_conditional_candidates"
        for index, candidate in ipairs(rules.hypotheses) do
            if index > limit then mechanics.boundaryReached = true; break end
            local hypothesis = copy(candidate)
            hypothesis.id = hypothesis.id or "hypothesis-" .. index
            hypothesis.ruleScope, hypothesis.ruleScopeKey = copy(scope), scopeKey
            hypothesis.logSupport = finite(hypothesis.logSupport) and hypothesis.logSupport or 0
            if #mechanics.hypotheses >= limit then
                table.remove(mechanics.hypotheses, 1)
                mechanics.notRetainedHypotheses = (mechanics.notRetainedHypotheses or 0) + 1
            end
            mechanics.hypotheses[#mechanics.hypotheses + 1] = hypothesis
        end
    end
    if #mechanics.hypotheses == 0 then
        mechanics.hypothesisSource = "qualitative_defaults"
        mechanics.hypotheses[1] = {id="disabled", schedule="disabled", logSupport=0, meaning="qualitative_alternative"}
        if limit > 1 then mechanics.hypotheses[2] = {id="custom", schedule="custom", logSupport=0, meaning="qualitative_alternative"} end
    end
    mechanics.alternatives = {disabled="possible_unscored", custom="possible_unscored",
        otherUnknown="residual_support_without_a_finite_parameter_cap"}
    while #mechanics.hypotheses > limit do table.remove(mechanics.hypotheses); mechanics.boundaryReached = true end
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
    mechanics.cohort = mechanics.cohort or {}
    appendBounded(mechanics.cohort, {id=interval.id, buildingId=interval.buildingId, windowId=interval.windowId,
        lowerHours=interval.lowerHours, upperHours=interval.upperHours, outcome=interval.outcome,
        preCount=interval.preCount, preCountKnownUntouched=interval.preCountKnownUntouched == true,
        countSemanticsVerified=interval.countSemanticsVerified == true,
        strictCountPredicate=rules.strictPredicateVerified == true and rules.comparator == "<",
        ruleScopeKey=scopeKey,
        qualityWeight=math.min(1, math.max(0, interval.qualityWeight or 1))}, MAX_MECHANICS_INTERVALS)
    mechanics.supportPolicy = "replayed_bounded_32_independent_intervals_not_a_posterior"
    mechanics.residualLogSupport = 0
    local updated = false
    for _, hypothesis in ipairs(mechanics.hypotheses) do
        local scored = scoreMechanics(hypothesis, mechanics.cohort)
        if scored and hypothesis.ruleScopeKey == scopeKey then updated = true end
    end
    refineMechanics(mechanics, limit, model.revision + 1, scopeKey)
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
    local buildingId, windowId = text(interval.dependenceClusterId), text(interval.windowId)
    if not calibration.buildings[buildingId] and calibration.buildingCount < MAX_SEEN then
        calibration.buildings[buildingId] = true
        calibration.buildingCount = calibration.buildingCount + 1
    end
    if not calibration.windows[windowId] and calibration.windowCount < MAX_SEEN then
        calibration.windows[windowId] = true
        calibration.windowCount = calibration.windowCount + 1
    end
    appendBounded(calibration.recent, {forecastId=forecast.id, outcome=y, probability=forecast.probability,
        brier=errorValue, buildingId=interval.buildingId, dependenceClusterId=interval.dependenceClusterId,
        lineageId=interval.lineageId, windowId=interval.windowId}, MAX_COHORT)
    return errorValue
end

local function calibrationGroup(calibration, name, model)
    boundedGroup(model,name,function() return {alpha0=1,beta0=1,successes=0,failures=0,cohort={},notRetained=0} end)
    local group = calibration.byGroup[name]
    if group then
        group = copyCalibration(group)
    else
        if #calibration.groupOrder >= MAX_GROUPS then calibration.byGroup[table.remove(calibration.groupOrder, 1)] = nil end
        group = emptyCalibration()
        calibration.groupOrder[#calibration.groupOrder + 1] = name
    end
    calibration.byGroup[name] = group
    return group
end

local function scoreForecast(model, interval, name)
    local forecast = interval.forecastId and model.forecasts[interval.forecastId]
    if not forecast then
        if buildingHoldout(interval.dependenceClusterId) and interval.dependenceGeometry==true
            and not model.lineages.legacyUnverified and not model.lineages.suspended then
            local localCalibration=calibrationGroup(model.calibration,name,model)
            model.calibration.abstentions=model.calibration.abstentions+1
            localCalibration.abstentions=localCalibration.abstentions+1
            return false,"forecast_abstained"
        end
        return false,"no_prospective_forecast"
    end
    if forecast.evaluated then return false, "forecast_already_evaluated" end
    if interval.startCapture then
        local created, stored, start = forecast.createdCapture, forecast.storedCapture, interval.startCapture
        if not created or not stored or not start or created.sessionId ~= start.sessionId or stored.sessionId ~= start.sessionId
            or created.ordinal >= start.ordinal or stored.ordinal >= start.ordinal or created.rawMs > start.rawMs
            or stored.rawMs > start.rawMs or forecast.createdGameHours > start.gameHours then
            return false, "forecast_not_stored_before_selection"
        end
        if forecast.expiresGameHours and start.gameHours >= forecast.expiresGameHours then return false,"forecast_expired" end
    end
    if forecast.groupKey ~= name or forecast.baselineId ~= interval.baselineId
        or forecast.lineageId ~= interval.lineageId
        or forecast.dependenceClusterId ~= interval.dependenceClusterId then return false, "forecast_context_mismatch" end
    if not finite(forecast.createdGameHours) or interval.targetId~="local_inspection_signal_v1" and forecast.createdGameHours > interval.lowerHours then
        return false, "forecast_not_before_outcome_interval"
    end
    if forecast.createdRevision > model.revision then return false, "forecast_revision_mismatch" end
    forecast = copy(forecast)
    model.forecasts[interval.forecastId] = forecast
    if model.lineages.legacyUnverified then
        forecast.evaluated, forecast.evaluation = true, "legacy_training_lineage_unverified"
        return false, "legacy_training_lineage_unverified"
    end
    if not buildingHoldout(interval.dependenceClusterId) then
        forecast.evaluated, forecast.evaluation = true, "training_building_not_holdout"
        return false, "training_building_not_holdout"
    end
    if interval.evidenceBasis == "loaded_fixture_empirical" and interval.dependenceGeometry ~= true then
        forecast.evaluated, forecast.evaluation = true, "independent_building_geometry_unavailable"
        return false, "independent_building_geometry_unavailable"
    end
    local localCalibration = calibrationGroup(model.calibration, name, model)
    if not finite(forecast.probability) then
        model.calibration.abstentions = model.calibration.abstentions + 1
        localCalibration.abstentions = localCalibration.abstentions + 1
        forecast.evaluated = true
        forecast.evaluation = "abstained"
        return false, "forecast_abstained"
    end
    local calibration, y = model.calibration, interval.outcome and 1 or 0
    local errorValue = accumulateCalibration(calibration, forecast, interval, y)
    accumulateCalibration(localCalibration, forecast, interval, y)
    forecast.evaluated = true
    forecast.evaluation = {outcome=y, brier=errorValue, observedGameHours=interval.upperHours}
    return true
end

local function frequencyInterval(successes, count)
    if count == 0 then return {lower=0, upper=1, confidence=0.95, method="wilson_score_independent_clusters"} end
    local z2, mean = 3.8414588206941, successes / count
    local divisor = 1 + z2 / count
    local center = (mean + z2 / (2 * count)) / divisor
    local radius = math.sqrt(z2 * (mean * (1 - mean) / count + z2 / (4 * count * count))) / divisor
    return {lower=math.max(0, center - radius), upper=math.min(1, center + radius),
        confidence=0.95, method="wilson_score_independent_clusters"}
end

local function calibrationStatus(calibration, lineages)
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
    local suspended = lineages and lineages.suspended and "physical_lineage_not_retained" or not lineages and "legacy_training_lineage_unverified"
        or lineages.conflict and "dependence_lineage_merge_requires_model_retirement"
        or lineages.legacyUnverified and "legacy_training_lineage_unverified" or nil
    local calibrated = not suspended and enough and populated >= 1 and maximumGap <= 0.1 and brier <= baseline
    local bins = {}
    for index = 1, 10 do
        local bin = calibration.bins[tostring(index)] or {count=0, sumPredicted=0, sumObserved=0}
        bins[index] = {lower=(index - 1) / 10, upper=index / 10, upperInclusive=index == 10,
            count=bin.count, meanPredicted=bin.count > 0 and bin.sumPredicted / bin.count or nil,
            observedFrequency=bin.count > 0 and bin.sumObserved / bin.count or nil,
            observedFrequencyInterval=frequencyInterval(bin.sumObserved, bin.count)}
    end
    local abstentions = calibration.abstentions or 0
    local evaluated = count + abstentions
    local radius = count > 0 and math.sqrt(math.log(40) / (2 * count)) or nil
    return {prospectiveOutcomes=count, buildings=calibration.buildingCount, windows=calibration.windowCount,
        brier=brier, constantBaselineBrier=baseline, maximumReliabilityGap=maximumGap,
        brierInterval=brier and {lower=math.max(0, brier - radius), upper=math.min(1, brier + radius),
            confidence=0.95, method="hoeffding_independent_clusters"} or nil,
        reliabilityBins=bins, abstentions=abstentions,
        abstentionCoverage={evaluatedOutcomes=evaluated, scoredOutcomes=count, abstainedOutcomes=abstentions,
            forecastCoverage=evaluated > 0 and count / evaluated or nil,
            abstentionRate=evaluated > 0 and abstentions / evaluated or nil,
            forecastCoverageInterval=frequencyInterval(count, evaluated),
            noClaimBaseline={abstentions=evaluated, forecastCoverage=0, meaning="no_probability_claim_no_brier_loss"}},
        populatedBins=populated, percentageEnabled=calibrated, suspendedBy=suspended,
        uncertaintyAssumption="independent_building_window_clusters_not_guaranteed_by_holdout",
        meaning="detectable_new_contents_on_comparable_revisits", policy=calibration.policy,
        thresholds={outcomes=100, buildings=20, windows=5, binCount=10, maxGap=0.1}}
end

local function conflictRange(successes, count)
    local radius = math.sqrt(math.log(4 * MAX_COHORT / 0.05) / (2 * count))
    local mean = successes / count
    return math.max(0, mean - radius), math.min(1, mean + radius)
end

local function revisitConflict(group, revision)
    local buildings, order, halves = {}, {}, {{count=0, successes=0, windows={}}, {count=0, successes=0, windows={}}}
    for index, entry in ipairs(group.cohort) do
        local id = text(entry.dependenceClusterId or entry.buildingId)
        local building = buildings[id]
        if not building then building = {count=0, successes=0, windows={}}; buildings[id] = building; order[#order + 1] = id end
        local half = halves[index <= math.floor(#group.cohort / 2) and 1 or 2]
        for _, sample in ipairs({building, half}) do
            sample.count = sample.count + 1
            sample.successes = sample.successes + (entry.outcome and 1 or 0)
            sample.windows[text(entry.windowId)] = true
        end
    end
    local function summarize(sample, id)
        local windows = 0
        for _ in pairs(sample.windows) do windows = windows + 1 end
        if sample.count < 8 or windows < 3 then return nil end
        local lower, upper = conflictRange(sample.successes, sample.count)
        return {id=id, count=sample.count, windows=windows, lower=lower, upper=upper}
    end
    local low, high
    for _, id in ipairs(order) do
        local summary = summarize(buildings[id], id)
        if summary then
            if not low or summary.upper < low.upper then low = summary end
            if not high or summary.lower > high.lower then high = summary end
        end
    end
    local reason
    if low and high and high.lower > low.upper then reason = "comparable_buildings_disagree"
    else
        local early, recent = summarize(halves[1], "earlier_windows"), summarize(halves[2], "recent_windows")
        if early and recent and (early.upper < recent.lower or recent.upper < early.lower) then
            low, high = early, recent
            reason = "comparable_time_windows_disagree"
        end
    end
    if reason then
        local prior = group.conflict
        group.conflict = {state="widened", reason=reason,
            lower=math.min(low.lower, high.lower), upper=math.max(low.upper, high.upper),
            detectedRevision=prior and prior.detectedRevision or revision,
            updatedRevision=revision, retainedClusters=#group.cohort,
            evidence={low, high}, method="simultaneous_hoeffding_95_assuming_independent_clusters",
            confidence=0.95,
            scopeId=group.scopeId, rulesSignature=group.rulesSignature, containerClass=group.containerClass,
            timeBucket=group.timeBucket, adaptation="one_accepted_cluster_at_a_time_no_borrowed_global_prior"}
    elseif group.conflict then
        group.previousConflict = {detectedRevision=group.conflict.detectedRevision, resolvedRevision=revision,
            reason=group.conflict.reason, resolution="no_conflict_in_retained_bounded_cohort"}
        group.conflict = nil
    end
end

local function empiricalFixtureInterval(interval)
    if interval.evidenceBasis ~= "loaded_fixture_empirical" or interval.identityQuality ~= "composed"
        or interval.origin ~= "unknown" or interval.sync ~= "verified"
        or interval.contaminationContext ~= "unknown_origin_and_interference"
        or type(interval.continuity) ~= "table" or type(interval.continuity.sessionId) ~= "string"
        or #interval.continuity.sessionId == 0 or type(interval.continuity.replacementToken) ~= "string"
        or #interval.continuity.replacementToken == 0 or type(interval.contamination) ~= "table" then return false end
    for _, reason in pairs(interval.contamination) do
        if reason ~= "non_natural_or_unknown_container_origin" and reason ~= "unverified_identity" then return false end
    end
    return true
end

local function updateRevisit(model, interval)
    if type(interval) ~= "table" or not interval.scopeId or not interval.rulesSignature
        or type(interval.outcome) ~= "boolean" or not finite(interval.lowerHours)
        or not finite(interval.upperHours) or interval.upperHours <= interval.lowerHours then
        return model, {accepted=false, reason="invalid_revisit_interval"}
    end
    local result = revisitState(model, interval)
    local lineageReason
    interval, lineageReason = bindRevisitLineage(result, interval)
    if not interval then return result, {accepted=false, reason=lineageReason} end
    local cluster = clusterKey(interval)
    if not cluster then return result, {accepted=false, reason="missing_independence_cluster"} end
    local localTarget = interval.targetId == "local_inspection_signal_v1"
    if interval.targetId ~= "full_count_net_change_v1" and not localTarget then return result, {accepted=false,reason="unsupported_target"} end
    local localValid = localTarget and interval.windowCompleted == true and interval.contaminationMode == "balanced"
        and interval.sync == "stabilized" and interval.fullInventory == "unknown" and interval.eventCause == "unknown"
        and interval.interestId == "any_canonical_item_v1" and interval.identityChecks == true
        and interval.continuityPolicy == "42.22.2_exact_base_IsoObject_v1" and not contaminated(interval.contamination)
    if localTarget and not localValid then return result, {accepted=false,reason="local_window_not_admitted"} end
    local empirical = localValid or empiricalFixtureInterval(interval)
    if interval.evidenceBasis == "loaded_fixture_empirical" and not empirical
        or not empirical and (interval.sync ~= "verified" or interval.identityQuality ~= "verified"
            or contaminated(interval.contamination)) then
        return result, {accepted=false, reason="contaminated_or_unverified_interval"}
    end
    if interval.opportunityReserved ~= true then
        return result, {accepted=false, reason="opportunity_not_reserved_before_read"}
    end
    if not remember(result, cluster) then return result, {accepted=false, reason="correlated_cluster"} end
    local name = revisitKey(interval)
    local scored, scoreReason = scoreForecast(result, interval, name)
    if interval.forecastId and not scored and scoreReason ~= "training_building_not_holdout"
        and scoreReason ~= "forecast_abstained" and scoreReason ~= "legacy_training_lineage_unverified"
        and scoreReason ~= "independent_building_geometry_unavailable" then
        return result, {accepted=false, reason=scoreReason}
    end
    if buildingHoldout(interval.dependenceClusterId) then
        result.revision = result.revision + 1
        return result, {accepted=true, heldOut=true, groupKey=name, independentCluster=cluster,
            forecastScored=scored, scoreReason=scoreReason, calibration=calibrationStatus(result.calibration.byGroup[name] or emptyCalibration(), result.lineages),
            mechanism="cause_uncertain", meaning="detectable_new_contents", modelUpdated=false}
    end
    local group = boundedGroup(result, name, function()
        return {alpha0=1, beta0=1, successes=0, failures=0, cohort={},
            prior="Beta(1,1)_no_borrowed_observations", outcome="detectable_new_contents",
            scopeId=interval.scopeId, rulesSignature=interval.rulesSignature,
            containerClass=interval.containerClass, timeBucket=interval.timeBucket or bucket(interval.elapsedHours),
            eligibilityEvidence=interval.eligibilityEvidence or "unknown",
            evidenceBasis=interval.evidenceBasis or "verified_identity",
            dependenceBasis=interval.dependenceBasis or "reported_building_identity",
            contaminationContext=interval.contaminationContext or "clean_observation",
            inspectionPolicy=interval.inspectionPolicy or "ordinary_gameplay", notRetained=0}
    end)
    local entry = {id=interval.id, clusterId=cluster, outcome=interval.outcome,
        dependenceClusterId=interval.dependenceClusterId, lineageId=interval.lineageId,
        buildingId=interval.buildingId, windowId=interval.windowId, lowerHours=interval.lowerHours,
        upperHours=interval.upperHours, inspectionPolicy=interval.inspectionPolicy or "ordinary_gameplay"}
    local removed = appendBounded(group.cohort, entry, MAX_COHORT)
    if removed then
        if removed.outcome then group.successes = group.successes - 1 else group.failures = group.failures - 1 end
        group.notRetained = group.notRetained + 1
    end
    if entry.outcome then group.successes = group.successes + 1 else group.failures = group.failures + 1 end
    group.lastGameHours = interval.upperHours
    revisitConflict(group, result.revision + 1)
    if interval.targetId == "full_count_net_change_v1" and not empirical then updateMechanics(result, interval) end
    result.revision = result.revision + 1
    return result, {accepted=true, groupKey=name, independentCluster=cluster, forecastScored=scored,
        scoreReason=scoreReason, calibration=calibrationStatus(result.calibration.byGroup[name] or emptyCalibration(), result.lineages),
        mechanism="cause_uncertain", meaning="detectable_new_contents", mechanicsUpdated=not empirical,
        evidenceBasis=interval.evidenceBasis or "verified_identity"}
end

local function sameValue(left, right)
    if type(left) ~= "table" or type(right) ~= "table" then return left == right end
    for name, value in pairs(left) do if not sameValue(value, right[name]) then return false end end
    for name in pairs(right) do if left[name] == nil then return false end end
    return true
end

local function forecast(model, context)
    if type(context) ~= "table" or not context.scopeId or not context.rulesSignature then
        return {status="unknown", evidence="insufficient", message="Insufficient evidence to estimate."}, model
    end
    local result = revisitState(model, context, true)
    local bound, lineageReason = bindRevisitLineage(result, context)
    context = bound or context
    local name = revisitKey(context)
    local group = result.groups[name]
    local observations = group and group.successes + group.failures or 0
    local mean = group and (group.alpha0 + group.successes) /
        (group.alpha0 + group.beta0 + observations) or 0.5
    local localCalibration = result.calibration.byGroup[name] or emptyCalibration()
    local calibration = calibrationStatus(localCalibration, result.lineages)
    local probabilityBin = localCalibration.bins[tostring(math.min(9, math.floor(mean * 10)) + 1)]
    calibration.probabilityBinOutcomes = probabilityBin and probabilityBin.count or 0
    calibration.percentageEnabled = calibration.percentageEnabled and calibration.probabilityBinOutcomes >= 10
    if lineageReason then
        calibration.percentageEnabled, calibration.suspendedBy = false, lineageReason
    end
    if group and group.conflict then
        calibration.percentageEnabled, calibration.suspendedBy = false, "conflicting_comparable_cohort"
    end
    if context.runtimeLane == "unknown" then calibration.percentageEnabled=false; calibration.suspendedBy="runtime_lane_unknown" end
    local existing = context.id and result.forecasts[context.id]
    if context.id then
        for _, candidateId in ipairs(result.forecastOrder) do
            local candidate = result.forecasts[candidateId]
            if (candidate.requestedId or candidate.id) == context.id and not candidate.evaluated and candidate.groupKey == name
                and candidate.public.scopeId == context.scopeId and candidate.public.rulesSignature == context.rulesSignature
                and candidate.baselineId == context.baselineId and candidate.createdGameHours == context.gameHours
                and candidate.createdSessionMs == context.sessionMs and candidate.expiresGameHours == context.expiresGameHours
                and sameValue(candidate.createdCapture, context.createdCapture)
                and sameValue(candidate.storedCapture, context.storedCapture) then
                local public = copy(candidate.public)
                public.calibration = calibration
                if finite(public.probability) and public.probability >= 0 and public.probability <= 1 then
                    local bin = localCalibration.bins[tostring(math.min(9, math.floor(public.probability * 10)) + 1)]
                    calibration.probabilityBinOutcomes = bin and bin.count or 0
                    calibration.percentageEnabled = calibration.percentageEnabled and calibration.probabilityBinOutcomes >= 10
                else
                    public.probability = nil
                end
                if not calibration.percentageEnabled then public.probability = nil end
                if group and group.conflict then
                    public.status, public.probability, public.evidence = "unknown", nil, "low"
                    public.message = "Comparable visits disagree across buildings or time windows; the estimate remains broad."
                    public.uncertainty, public.conflict = "conflicting_comparable_cohort", copy(group.conflict)
                end
                if lineageReason or result.lineages.conflict then
                    public.status, public.probability, public.evidence = "unknown", nil, "low"
                    public.message = "Independent observation lineage is unavailable; the estimate remains broad."
                    public.uncertainty = lineageReason or "dependence_lineage_merge_requires_model_retirement"
                end
                return public, result
            end
        end
    end
    local id
    for attempt = 1, MAX_FORECASTS + 1 do
        local sequence = result.forecastSequence + 1
        if not finite(sequence) or sequence <= result.forecastSequence or sequence - result.forecastSequence ~= 1 then break end
        result.forecastSequence = sequence
        id = attempt == 1 and not existing and context.id or "revisit-forecast-" .. string.format("%.0f", sequence)
        if not result.forecasts[id] then break end
        id = nil
    end
    if not id then
        calibration.percentageEnabled, calibration.suspendedBy = false, "forecast_sequence_exhausted"
        return {status="unknown", reason="forecast_sequence_exhausted", evidence="insufficient",
            message="Forecast identity capacity reached; no new estimate retained.",
            currentContents="unverified", calibration=calibration}, result
    end
    local empirical = context.targetId == "local_inspection_signal_v1" or context.evidenceBasis == "loaded_fixture_empirical"
    local rules = ruleProperties(context.rules)
    local ruleStatus = Learning.ruleStatus(context.rules, context)
    local status, message = "unknown", "Insufficient evidence to estimate."
    if observations >= 5 then
        status = "estimated"
        message = mean >= 0.6 and "Likely worth revisiting; based on comparable visits."
            or "Comparable visits have not consistently revealed new contents."
    end
    if group and group.conflict then
        status, message = "unknown", "Comparable visits disagree across buildings or time windows; the estimate remains broad."
    end
    if lineageReason or result.lineages.conflict then
        status, message = "unknown", "Independent observation lineage is unavailable; the estimate remains broad."
    end
    if not empirical and status == "unknown" and ruleStatus.firstPossibleGameHours then
        status, message = "rule_window", "Next eligible restock window is conditional; current contents unverified."
    end
    local threshold = rules.threshold
    if not empirical and threshold and threshold.verified and context.rules.strictPredicateVerified == true
        and context.rules.comparator == "<" and context.currentCountKnownUntouched == true
        and finite(context.currentCount) and finite(threshold.value) and context.currentCount >= threshold.value then
        status, message = "ineligible", "Not eligible under the known rule; current contents unverified."
    end
    if empirical then message = message .. " Container origin and intervening activity remain unknown." end
    if context.targetId == "local_inspection_signal_v1" then
        message = "Chance of detecting an item-count increase over remembered local contents during your next deliberate inspection, if its 3-second window completes. Delayed or stale lists can contribute; full inventory and cause remain unknown."
    end
    local public = {id=id, version=2, targetId=context.targetId, interestId=context.interestId,
        policyId=context.policyId, runtimeMode=context.runtimeMode, runtimeLane=context.runtimeLane,
        selectionPolicy=context.selectionPolicy, cohortKey=name, scopeId=context.scopeId, rulesSignature=context.rulesSignature,
        status=status, sourceClass="inference", evidence=observations >= 20 and not (group and group.conflict) and "medium" or "low",
        meaning="detectable_new_contents_on_comparable_revisits", message=message,
        observations=observations, timeBucket=context.timeBucket or bucket(context.elapsedHours),
        createdGameHours=context.gameHours, createdSessionMs=context.sessionMs,
        baselineId=context.baselineId, modelRevision=result.revision, calibration=calibration,
        currentContents="unverified", ruleProperties=rules, ruleStatus=ruleStatus,
        buildingHoldout=not lineageReason and buildingHoldout(context.dependenceClusterId),
        inspectionPolicy=context.inspectionPolicy or "ordinary_gameplay",
        evidenceBasis=context.evidenceBasis or "verified_identity",
        contaminationContext=context.contaminationContext or "clean_observation",
        uncertainty=empirical and "unknown_origin_and_interference_observational_and_interval_censored"
            or group and group.conflict and "conflicting_comparable_cohort"
            or observations < 5 and "sparse_comparable_visits" or "observational_and_interval_censored",
        conflict=group and copy(group.conflict) or nil}
    if calibration.percentageEnabled and observations >= 20 and status ~= "ineligible" then public.probability = mean end
    if finite(context.expiresGameHours) then public.expiresGameHours = context.expiresGameHours end
    result.forecasts[id] = {id=id, requestedId=context.id, groupKey=name, baselineId=context.baselineId,
        dependenceClusterId=context.dependenceClusterId, lineageId=context.lineageId,
        probability=observations >= 5 and not lineageReason and not result.lineages.conflict and not result.lineages.legacyUnverified and not result.lineages.suspended
            and not (group and group.conflict) and mean or nil, baselineProbability=0.5,
        createdGameHours=context.gameHours, createdSessionMs=context.sessionMs,
        createdRevision=result.revision, public=public, evaluated=false, targetId=context.targetId,
        cohort=copy(context.cohort or context), createdCapture=copy(context.createdCapture), storedCapture=copy(context.storedCapture),
        expiresGameHours=context.expiresGameHours, trainingCutoff=result.revision}
    local removed = appendBounded(result.forecastOrder, id, MAX_FORECASTS)
    if removed then result.forecasts[removed] = nil end
    return copy(public), result
end

local function revisitSummary(model, selector)
    if type(model) ~= "table" or model.kind ~= "revisit" or model.version ~= 2 then return {status="unknown"} end
    local pooling = {widenedGroups=0, conflicts={}, scope="compatible_profile_rules_class_and_elapsed_bucket",
        policy="no_global_prior_borrowing_bounded_independent_cohort_conflict_widening"}
    for _, name in ipairs(model.groupOrder) do
        local group = model.groups[name]
        if group and group.conflict then
            pooling.widenedGroups = pooling.widenedGroups + 1
            if #pooling.conflicts < 8 then pooling.conflicts[#pooling.conflicts + 1] = copy(group.conflict) end
        end
    end
    local selectedKey = selector and revisitKey(selector)
    local selected = selectedKey and model.calibration.byGroup[selectedKey]
    local calibration = selected and calibrationStatus(selected, model.lineages) or
        {percentageEnabled=false, status="unknown", reason="select_a_complete_cohort", noPooling=true}
    if selector and selector.runtimeLane=="unknown" then calibration.percentageEnabled=false;calibration.suspendedBy="runtime_lane_unknown" end
    return {targetId=selector and selector.targetId,interestId=selector and selector.interestId,
        policyId=selector and selector.policyId,runtimeLane=selector and selector.runtimeLane,
        selectionPolicy=selector and selector.selectionPolicy,cohortKey=selectedKey,
        scopeId=model.scopeId, rulesSignature=model.rulesSignature, revision=model.revision,
        calibration=calibration, mechanics=copy(model.mechanics),
        lineage={retained=model.lineages and model.lineages.count or 0, limit=MAX_REVISIT_LINEAGES,
            aliases=model.lineages and model.lineages.aliasCount or 0, conflict=model.lineages and copy(model.lineages.conflict),
            policy="fixed_assignment_until_model_generation_retires_no_identity_eviction"},
        retainedGroups=#model.groupOrder, notRetainedGroups=model.notRetainedGroups, pooling=pooling}
end

local function ledgerModel(model, context, ledger)
    local result = revisitState(model, context or {}, false)
    result.lineages = copy(ledger or {entries={}, aliases={}, count=0, aliasCount=0,
        legacyUnverified=type(model)=="table" and model.scopeId==result.scopeId or nil})
    return result
end

local function detachLedger(model)
    if not model then return nil,nil end
    local ledger=model.lineages
    model.lineages=nil
    return model,ledger
end

function Learning.forecast(model, context, ledger)
    if type(context)~="table" or (context.targetId~="full_count_net_change_v1" and context.targetId~="local_inspection_signal_v1") then
        return {status="unknown",reason="unsupported_target"},model,ledger
    end
    local public,result=forecast(ledgerModel(model,context,ledger),context)
    result,ledger=detachLedger(result)
    return public,result,ledger
end

function Learning.updateRevisit(model, interval, ledger)
    if type(interval) == "table" and interval.forecastId then
        local forecast = model and model.forecasts[interval.forecastId]
        local reason = not forecast and "forecast_not_retained"
            or forecast.evaluated and "forecast_already_evaluated"
            or (model.scopeId ~= interval.scopeId or model.rulesSignature ~= interval.rulesSignature) and "forecast_context_mismatch"
            or forecast.groupKey ~= revisitKey(interval) and "forecast_context_mismatch"
            or forecast.baselineId ~= interval.baselineId and "forecast_context_mismatch"
        if reason then return model, {accepted=false, reason=reason}, ledger end
    end
    local result,receipt=updateRevisit(ledgerModel(model,interval,ledger),interval)
    result,ledger=detachLedger(result)
    return result,receipt,ledger
end

function Learning.reserveOpportunity(ledger, context)
    local model=ledgerModel(nil,context,ledger)
    local bound,reason=bindRevisitLineage(model,context)
    if not bound then return model.lineages,nil,reason end
    local opportunities=model.lineages.opportunities or {}
    model.lineages.opportunities=opportunities
    for _,lineage in pairs(model.lineages.entries) do
        local cluster=opportunities[lineage.clusterId] or {}
        opportunities[lineage.clusterId]=cluster
        for target,ending in pairs(lineage.opportunityEnds or {}) do
            cluster[target]=math.max(cluster[target] or -math.huge,ending)
        end
        lineage.opportunityEnds=nil
    end
    local cluster=opportunities[bound.dependenceClusterId] or {}
    opportunities[bound.dependenceClusterId]=cluster
    local duration=context.correlationWindowHours or 24
    local start=math.floor(context.gameHours/duration)*duration
    local ending=start+duration
    local prior=cluster[context.targetId]
    if prior and start<prior then return model.lineages,bound,"opportunity_already_consumed" end
    cluster[context.targetId]=ending
    bound.windowId="game-window-"..start.."-"..ending
    bound.opportunityReserved=true
    return model.lineages,bound
end

function Learning.finishAttempt(model, terminal)
    if not model then return model,{status="unknown",reason="no_prospective_forecast"} end
    local result=shallow(model)
    result.forecasts=shallow(model.forecasts)
    local forecast=terminal.forecastId and result.forecasts[terminal.forecastId]
    if not forecast then return result,{status="not_retained",reason=terminal.noForecastReason or "forecast_not_retained"} end
    if forecast.evaluated then return result,{status="already_terminal"} end
    forecast=copy(forecast);result.forecasts[forecast.id]=forecast
    forecast.evaluated=true
    forecast.evaluation={status=terminal.result,reason=terminal.reason,attemptId=terminal.id,
        baselineId=terminal.baselineId,finalizedCapture=copy(terminal.finalizedCapture)}
    return result,copy(forecast.evaluation)
end

function Learning.countCoverage(model,context,name,reason)
    if not context then return model end
    local result=revisitState(model,context,false)
    result.lineages=nil
    local group=boundedGroup(result,revisitKey(context),function()
        return {alpha0=1,beta0=1,successes=0,failures=0,cohort={},notRetained=0}
    end)
    group.coverage=copy(group.coverage or {reasons={}})
    group.coverage[name]=(group.coverage[name] or 0)+1
    local reasonCount=0;for _ in pairs(group.coverage.reasons) do reasonCount=reasonCount+1 end
    if reason and (group.coverage.reasons[reason] or reasonCount<64) then
        group.coverage.reasons[reason]=(group.coverage.reasons[reason] or 0)+1
    end
    group.cohortIdentity={targetId=context.targetId,interestId=context.interestId,policyId=context.policyId,
        runtimeLane=context.runtimeLane,selectionPolicy=context.selectionPolicy,groupKey=revisitKey(context)}
    return result
end

function Learning.retireForecasts(model, references, reason, chosen)
    if not model then return model end
    local result=shallow(model);result.forecasts=shallow(model.forecasts)
    for _,ref in pairs(references or {}) do
        local record=result.forecasts[ref.id]
        if record and record.id~=chosen and not record.evaluated then
            record=copy(record);result.forecasts[ref.id]=record
            record.evaluated=true;record.evaluation={status="expired",reason=reason}
        end
    end
    return result
end

function Learning.revisitSummary(model, selector, ledger)
    if not model then return {status="unknown"} end
    local view=shallow(model);view.lineages=ledger
    return revisitSummary(view,selector)
end

Learning.revisitKey=revisitKey
Learning.buildingHoldout=buildingHoldout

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
    if broader and (broader.W or 0) >= minimum and (broader.W or 0) > (own.W or 0) then
        local siblingWeight = broader.W - own.W
        local siblingMean = (broader.mu * broader.W - own.mu * own.W) / siblingWeight
        return strength * own.mu + (1 - strength) * siblingMean, "coarse_class_shrinkage", own.unit
    end
    if (own.W or 0) >= minimum then return own.mu, "comparable_completed_trips", own.unit end
    return nil
end

function Learning.hasTravelRates(model, context, scopeId, learnTime, learnFuel)
    if type(model)~="table" or model.kind~="travel" or model.scopeId~=scopeId or not context then return false end
    local parent=model.parents and model.parents[travelKey(context,true)]
    if not parent then return false end
    return learnTime~=false and parent.time and (parent.time.W or 0)>=3
        or learnFuel~=false and parent.fuel and (parent.fuel.W or 0)>=5 or false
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
        featureAccounting=model.featureAccounting, uncertainty=nil, fuelUncertainty=nil,
        uncertaintyReason="whole_route_held_out_calibration_required",
        evidence="observed_completed_trips", clockBasis="active_wall", currentConditions="unverified"}
end

local function routeCalibrationKey(route)
    if type(route)~="table" or type(route.context)~="table" or not route.routeId then return nil end
    return key({route.routeId,travelKey(route.context,true)})
end

function Learning.forecastRoute(model,route)
    local result={status=finite(route.expectedSeconds) and "estimated" or "unknown",scopeId=route.scopeId,
        routeId=route.routeId,context=copy(route.context),distanceTiles=route.distanceTiles,
        expectedSeconds=route.expectedSeconds,expectedFuel=route.expectedFuel,fuelUnits=route.fuelUnits,
        createdSessionMs=route.sessionMs,sessionId=route.sessionId,modelRevision=model and model.revision or 0,
        uncertaintyReason="comparable_held_out_routes_unavailable",clockBasis="active_wall",
        assumptions="Driving time excludes voluntary long stops, future pauses and disconnections."}
    local name=routeCalibrationKey(route)
    local group=model and model.scopeId==route.scopeId and model.routeEvaluation and model.routeEvaluation.groups[name]
    if group then
        local time=residualBounds(group.timeErrors or {})
        local fuel=residualBounds(group.fuelErrors or {})
        if time and finite(result.expectedSeconds) then
            result.uncertainty={lower=math.max(0,result.expectedSeconds+time.lower),
                upper=math.max(0,result.expectedSeconds+time.upper),count=time.count,
                meaning="empirical_same_route_context_held_out_trip_errors",nominalCoverage=0.8,
                futureCoverage="unverified",routeId=route.routeId}
            result.uncertaintyReason=nil
        end
        if fuel and finite(result.expectedFuel) then
            result.fuelUncertainty={lower=math.max(0,result.expectedFuel+fuel.lower),
                upper=math.max(0,result.expectedFuel+fuel.upper),count=fuel.count,
                meaning="empirical_same_route_context_held_out_trip_errors",nominalCoverage=0.8,
                futureCoverage="unverified",routeId=route.routeId}
        end
    end
    return result
end

function Learning.recordRoute(model,outcome)
    local forecast=type(outcome)=="table" and outcome.forecast
    local name=forecast and routeCalibrationKey(forecast)
    if not name or not outcome.id or outcome.completed~=true or outcome.valid~=true
        or outcome.scopeId~=forecast.scopeId or not outcome.sessionId or outcome.sessionId~=forecast.sessionId
        or not finite(forecast.modelRevision) or forecast.modelRevision>(model and model.revision or 0)
        or not finite(outcome.sessionStartMs)
        or not finite(forecast.createdSessionMs) or forecast.createdSessionMs>outcome.sessionStartMs
        or not finite(outcome.activeSeconds) or outcome.activeSeconds<=0
        or not finite(outcome.distanceTiles) or not finite(forecast.distanceTiles)
        or math.abs(outcome.distanceTiles-forecast.distanceTiles)>math.max(2,math.min(10,outcome.arrivalToleranceTiles or 0)+2)
        or not finite(outcome.sessionEndMs) or outcome.sessionEndMs<=outcome.sessionStartMs then
        return model,{accepted=false,reason="invalid_or_unforecast_route"}
    end
    local result=model and model.kind=="travel" and model.scopeId==outcome.scopeId and copy(model) or emptyTravel(outcome.scopeId)
    local evaluation=result.routeEvaluation or {groups={},order={},seen={},seenOrder={}}
    result.routeEvaluation=evaluation
    if evaluation.seen[outcome.id] then return result,{accepted=false,reason="duplicate_route_outcome"} end
    evaluation.seen[outcome.id]=true
    local removed=appendBounded(evaluation.seenOrder,outcome.id,128); if removed then evaluation.seen[removed]=nil end
    local group=evaluation.groups[name]
    if not group then
        removed=appendBounded(evaluation.order,name,64); if removed then evaluation.groups[removed]=nil end
        group={timeErrors={},fuelErrors={}}; evaluation.groups[name]=group
    end
    if finite(forecast.expectedSeconds) then appendBounded(group.timeErrors,outcome.activeSeconds-forecast.expectedSeconds,MAX_RESIDUALS) end
    if outcome.fuelVerified==true and finite(outcome.fuel) and finite(forecast.expectedFuel)
        and outcome.fuelUnits==forecast.fuelUnits then appendBounded(group.fuelErrors,outcome.fuel-forecast.expectedFuel,MAX_RESIDUALS) end
    result.revision=result.revision+1
    return result,{accepted=true,scope="exact_route_and_compatible_vehicle_context"}
end

function Learning.observeTravelAnomalies(model,observations,context)
    if type(context)~="table" or not context.scopeId or not context.mapSignature
        or type(observations)~="table" or #observations==0 then return model,false end
    local result=model and model.kind=="travel" and model.scopeId==context.scopeId and copy(model) or emptyTravel(context.scopeId)
    local state=result.anomalies or {groups={},order={},seen={},seenOrder={}}
    result.anomalies=state
    local changed=false
    for _,event in ipairs(observations or {}) do
        if (event.anomalyKind=="missed_turn" or event.anomalyKind=="approach_not_reached")
            and event.source=="validated_navigation_observation" and event.encounterId and event.sessionId
            and event.roadId and type(event.point)=="table" and finite(event.point.x) and finite(event.point.y)
            and finite(event.point.z) and event.mapSignature==context.mapSignature and not state.seen[event.encounterId] then
            state.seen[event.encounterId]=true
            local removed=appendBounded(state.seenOrder,event.encounterId,128); if removed then state.seen[removed]=nil end
            local name=key({event.anomalyKind,event.mapSignature,event.roadId,event.targetRoadId or event.stopId or "unknown",
                math.floor(event.point.x/10),math.floor(event.point.y/10),event.point.z})
            local proposal=state.groups[name]
            if not proposal and #state.order>=32 then
                for index,old in ipairs(state.order) do
                    if state.groups[old].status~="accepted_for_source_review" then
                        table.remove(state.order,index);state.groups[old]=nil
                        state.notRetained=(state.notRetained or 0)+1;break
                    end
                end
            end
            if not proposal and #state.order<32 then
                state.order[#state.order+1]=name
                proposal={id=name,kind=event.anomalyKind,roadId=event.roadId,targetRoadId=event.targetRoadId,
                    stopId=event.stopId,point=copy(event.point),mapSignature=event.mapSignature,status="collecting",
                    observations=0,sessions={},sessionCount=0,evidence={},summary="Repeated navigation difficulty. Geometry or access is unverified; driving choices may explain it.",
                    consequence="Acceptance saves a local source-review note. It changes no roads, constraints, risk, or plans."}
                state.groups[name]=proposal
            end
            if proposal then
            proposal.observations=proposal.observations+1
            if not proposal.sessions[event.sessionId] and proposal.sessionCount<16 then
                proposal.sessions[event.sessionId]=true; proposal.sessionCount=proposal.sessionCount+1
            end
            appendBounded(proposal.evidence,copy(event),8)
            if proposal.status=="collecting" and proposal.observations>=3 then proposal.status="proposed" end
            else state.notRetained=(state.notRetained or 0)+1 end
            changed=true
        end
    end
    if not changed then return model,false end
    result.revision=result.revision+1
    return result,true
end

function Learning.travelProposals(model)
    local result={}
    local state=model and model.anomalies
    for _,name in ipairs(state and state.order or {}) do
        local proposal=state.groups[name]
        if proposal and proposal.status~="collecting" then result[#result+1]=copy(proposal) end
    end
    return result
end

function Learning.resolveTravelProposal(model,id,decision,sessionMs)
    if decision~="accept" and decision~="reject" then return model,false,"Choose accept or reject" end
    local proposal=model and model.anomalies and model.anomalies.groups[id]
    if not proposal or proposal.status~="proposed" then return model,false,"This proposal is not awaiting review" end
    local result=copy(model)
    local reviewed=result.anomalies.groups[id]
    reviewed.status=decision=="accept" and "accepted_for_source_review" or "rejected"
    reviewed.reviewedSessionMs=sessionMs; reviewed.explicitUserReview=true
    result.revision=result.revision+1
    return result,true
end

Learning.elapsedBucket = bucket

return Learning
