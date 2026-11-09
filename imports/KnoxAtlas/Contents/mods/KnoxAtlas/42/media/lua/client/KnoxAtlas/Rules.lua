local Rules = {}

local ADAPTER_VERSION = "native-loot-42.22.2-v1"
local SUPPORTED_BUILD = "42.22.2"
local MAX_NATIVE_INTEGER = 2147483647
local PROPERTIES = {
    {name="threshold", option="MaxItemsForLootRespawn", units="direct_item_list_entries", kind="integer"},
    {name="intervalHours", option="HoursForLootRespawn", units="game_hours", kind="integer"},
    {name="visitBlockHours", option="SeenHoursPreventLootRespawn", units="game_hours", kind="integer"},
    {name="constructionPreventsLootRespawn", option="ConstructionPreventsLootRespawn", units="boolean", kind="boolean"},
    {name="safehousePreventsLootRespawn", option="SafehousePreventsLootRespawn", units="boolean", kind="public_boolean"},
}

local function integer(value)
    return type(value) == "number" and value >= 0 and value <= MAX_NATIVE_INTEGER
        and value == math.floor(value)
end

local function normalize(value, kind)
    if kind == "integer" then
        if integer(value) then return value, true end
    elseif type(value) == "boolean" then
        return value, true
    elseif kind == "public_boolean" then
        if value == "true" then return true, true end
        if value == "false" then return false, true end
    end
    return nil, false
end

local function property(info, descriptor, supported)
    local result = {source="unverified", verified=false, units=descriptor.units,
        adapterVersion=ADAPTER_VERSION, applicability=supported and "native_42.22.2" or "unsupported_build",
        nativeOption=descriptor.option}
    if not supported then result.reason="unsupported_build"; return result end
    local public = descriptor.kind == "public_boolean"
    local value
    if public and info.multiplayer == false then
        value = false
        result.readFrom = "native_singleplayer_rule"
    else
        local reader = info.readSandbox
        if public then reader=info.readPublicOption end
        if type(reader) == "function" then value = reader(descriptor.option) end
        result.readFrom = public and "ServerOptions" or "SandboxOptions"
    end
    local valid
    result.value, valid = normalize(value, descriptor.kind)
    if not valid then result.reason="missing_or_invalid_native_value"; return result end
    if info.sessionReady ~= true then result.reason="session_not_ready"; return result end
    if type(info.multiplayer) ~= "boolean" then result.reason="session_mode_unverified"; return result end
    if info.multiplayer == true then
        local synchronized = info.sandboxSynchronized
        if public then synchronized=info.publicOptionsSynchronized end
        if synchronized ~= true then result.reason="synchronization_unverified"; return result end
    end
    result.source, result.verified = "verified_session_property", true
    result.verification = info.multiplayer == true and "native_connection_sync" or "native_local_session"
    return result
end

function Rules.snapshot(info)
    info = info or {}
    local supported = info.build == SUPPORTED_BUILD
    local rules = {adapterVersion=ADAPTER_VERSION, build=info.build or "unknown", properties={},
        status="partial", strictPredicateVerified=false, countSemanticsVerified=false,
        locationEligibility={verified=false, reason="native_dynamic_conditions_not_observed"},
        coverage={state="partial", nativeImplementationVerified=supported, fullEligibilityVerified=false},
        gaps={"hidden_chunk_respawn_bucket", "zone_last_seen_including_other_players",
            "zone_construction_state", "safehouse_membership", "container_explored_and_looted_state",
            "object_class_and_zone_eligibility", "unseen_contents_and_custom_loot_behavior"}}
    if not supported then rules.status="unavailable"; rules.gaps[#rules.gaps+1]="unsupported_build" end
    local tokens = {ADAPTER_VERSION, tostring(rules.build), tostring(info.multiplayer == true),
        tostring(info.definitionSignature or "unknown_definitions")}
    local verified = 0
    for _, descriptor in ipairs(PROPERTIES) do
        local value = property(info, descriptor, supported)
        rules.properties[descriptor.name] = value
        tokens[#tokens+1] = descriptor.name .. "=" .. tostring(value.value) .. ":" .. value.source
        if value.verified then verified=verified+1 else rules.gaps[#rules.gaps+1]=descriptor.name .. "_unverified" end
    end
    rules.signature = table.concat(tokens, "|")
    rules.coverage.verifiedPropertyCount, rules.coverage.propertyCount = verified, #PROPERTIES
    rules.coverage.sessionProperties = verified == #PROPERTIES and "verified" or "partial_or_unavailable"
    rules.comparator = supported and "<" or nil
    rules.strictPredicateVerified = rules.properties.threshold.verified
    rules.countSemanticsVerified = rules.strictPredicateVerified
    rules.countSemantics = {verified=rules.countSemanticsVerified, units="direct_item_list_entries",
        nativeMethod="ItemContainer.getItems().size", recursive=false, uiStacks=false}
    local interval = rules.properties.intervalHours
    rules.schedule = {verified=interval.verified, family="world_age_buckets_with_chunk_load",
        timeBasis="game_hours", phaseHours=0, bucketMarkerOffsetHours=7,
        catchUpOnChunkLoad=true, unloadedChunksProcessed=false,
        meaning="conditional_native_checks_not_confirmed_refill_or_current_stock"}
    if interval.verified then
        rules.schedule.enabled = interval.value > 0
        rules.schedule.minimumWorldAgeHours = interval.value
        rules.schedule.intervalHours = interval.value
    end
    rules.visitPredicate = {verified=rules.properties.visitBlockHours.verified,
        comparator=">", meaning="zone_hours_since_last_seen_must_exceed_positive_block_hours"}
    return rules
end

function Rules.countEligibility(rules, count)
    local result = {status="unknown", overallEligibility="unknown", currentContents="unverified",
        meaning="count_predicate_only_conditional_on_supplied_direct_item_list_size"}
    local threshold = rules and rules.properties and rules.properties.threshold
    if not integer(count) then result.reason="invalid_direct_item_list_size"; return result end
    if not threshold or threshold.verified ~= true or threshold.source ~= "verified_session_property"
        or rules.strictPredicateVerified ~= true or rules.countSemanticsVerified ~= true
        or rules.comparator ~= "<" or not integer(threshold.value) then
        result.reason="count_predicate_unverified"; return result
    end
    result.count, result.threshold, result.passes = count, threshold.value, count < threshold.value
    result.status = result.passes and "passes_verified_count_predicate" or "fails_verified_count_predicate"
    return result
end

return Rules
