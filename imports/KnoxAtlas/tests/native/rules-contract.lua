local Rules = require "KnoxAtlas/Rules"
local Learning = require "KnoxAtlas/Learning"

local function options(threshold, interval, visit, construction)
    return {MaxItemsForLootRespawn=threshold, HoursForLootRespawn=interval,
        SeenHoursPreventLootRespawn=visit, ConstructionPreventsLootRespawn=construction}
end

local function info(multiplayer, values, safehouse)
    return {build="42.22.2", multiplayer=multiplayer, sessionReady=true,
        sandboxSynchronized=true, publicOptionsSynchronized=true, definitionSignature="native-test-definitions",
        readSandbox=function(name)
            assert(name == "MaxItemsForLootRespawn" or name == "HoursForLootRespawn"
                or name == "SeenHoursPreventLootRespawn" or name == "ConstructionPreventsLootRespawn",
                "the adapter must read only the four verified native sandbox names")
            return values[name]
        end,
        readPublicOption=function(name)
            assert(name == "SafehousePreventsLootRespawn", "the adapter must read only the relevant public option")
            assert(multiplayer == true, "singleplayer must not read irrelevant server options")
            return safehouse
        end}
end

local localInfo = info(false, options(11, 36, 8, true))
local localRules = Rules.snapshot(localInfo)
assert(localRules.properties.threshold.value == 11 and localRules.properties.threshold.verified,
    "a supported local session must expose the native threshold without a historical default")
assert(localRules.properties.intervalHours.value == 36 and localRules.properties.visitBlockHours.value == 8,
    "direct game-hour settings must survive normalization without an enum conversion")
assert(localRules.properties.constructionPreventsLootRespawn.value == true
    and localRules.properties.safehousePreventsLootRespawn.value == false
    and localRules.properties.safehousePreventsLootRespawn.verified,
    "singleplayer must retain construction checks and the absent native server safehouse branch")
assert(localRules.countSemanticsVerified and localRules.comparator == "<"
    and localRules.countSemantics.units == "direct_item_list_entries"
    and localRules.countSemantics.recursive == false and localRules.countSemantics.uiStacks == false,
    "the native predicate must use direct item list entries rather than displayed stacks or bag contents")
assert(localRules.schedule.verified and localRules.schedule.enabled
    and localRules.schedule.family == "world_age_buckets_with_chunk_load"
    and localRules.schedule.phaseHours == 0 and localRules.schedule.bucketMarkerOffsetHours == 7
    and localRules.schedule.catchUpOnChunkLoad and not localRules.schedule.unloadedChunksProcessed,
    "the native bucket marker offset must not become a periodic phase or promise unloaded processing")
assert(localRules.visitPredicate.verified and localRules.visitPredicate.comparator == ">"
    and not localRules.locationEligibility.verified and not localRules.coverage.fullEligibilityVerified,
    "known visit settings must retain the strict visit comparison and unknown dynamic conditions")

local below = Rules.countEligibility(localRules, 10)
local equal = Rules.countEligibility(localRules, 11)
local above = Rules.countEligibility(localRules, 12)
assert(below.passes == true and equal.passes == false and above.passes == false,
    "the native count gate must pass only values strictly below the threshold")
assert(below.overallEligibility == "unknown" and below.currentContents == "unverified",
    "passing one necessary count condition must not establish eligibility or current stock")
assert(Learning.ruleStatus(localRules, {currentCount=11, currentCountKnownUntouched=true}).status
    == "ineligible_under_verified_count_predicate", "learning must use the verified count gate to reject a current threshold count")
assert(Learning.ruleStatus(localRules, {currentCount=10, currentCountKnownUntouched=true, gameHours=37}).status
    == "unknown", "learning must not claim a per-container next opportunity from the global sweep period")

local remoteInfo = info(true, options(13, 17, 4, false), "false")
local remoteRules = Rules.snapshot(remoteInfo)
assert(remoteRules.properties.threshold.value == 13 and remoteRules.properties.threshold.verified
    and remoteRules.properties.intervalHours.value == 17 and remoteRules.properties.intervalHours.verified,
    "verified native connection synchronization must permit nondefault remote sandbox values")
assert(remoteRules.properties.constructionPreventsLootRespawn.value == false
    and remoteRules.properties.constructionPreventsLootRespawn.verified
    and remoteRules.properties.safehousePreventsLootRespawn.value == false
    and remoteRules.properties.safehousePreventsLootRespawn.verified,
    "false native boolean values must remain verified values")
remoteInfo.publicOptionsSynchronized = false
local missingPublicSync = Rules.snapshot(remoteInfo)
assert(missingPublicSync.properties.threshold.verified
    and not missingPublicSync.properties.safehousePreventsLootRespawn.verified,
    "sandbox synchronization must not verify an unsynchronized public server option")
remoteInfo.publicOptionsSynchronized, remoteInfo.sandboxSynchronized = true, false
local missingSandboxSync = Rules.snapshot(remoteInfo)
assert(not missingSandboxSync.properties.threshold.verified
    and missingSandboxSync.properties.threshold.value == 13
    and missingSandboxSync.properties.threshold.source == "unverified"
    and missingSandboxSync.properties.safehousePreventsLootRespawn.verified,
    "a locally readable remote default must stay unverified without the native sandbox synchronization lifecycle")
assert(Rules.countEligibility(missingSandboxSync, 0).passes == nil,
    "an unsynchronized threshold must not produce a verified count decision")
assert(Learning.ruleStatus(missingSandboxSync, {currentCount=13, currentCountKnownUntouched=true}).status == "unknown",
    "learning must not promote a readable unsynchronized threshold to a server property")
remoteInfo.sandboxSynchronized = true
remoteInfo.readPublicOption = nil
local absentPublicReader = Rules.snapshot(remoteInfo)
assert(not absentPublicReader.properties.safehousePreventsLootRespawn.verified
    and absentPublicReader.properties.safehousePreventsLootRespawn.value == nil,
    "an absent public option reader must not fall back to a sandbox reader")

local unreadyInfo = info(true, options(7, 2, 1, false), "true")
unreadyInfo.sessionReady = false
local unready = Rules.snapshot(unreadyInfo)
assert(not unready.properties.threshold.verified and not unready.properties.safehousePreventsLootRespawn.verified,
    "a connection that has not reached the current session lifecycle must not publish verified properties")
local unknownModeInfo = info(false, options(7, 2, 1, false))
unknownModeInfo.multiplayer = nil
unknownModeInfo.readPublicOption = nil
assert(not Rules.snapshot(unknownModeInfo).properties.threshold.verified,
    "a missing session mode must not be interpreted as a verified local game")

for _, build in ipairs({"42.20", "42.21", "42.21.0", "42.22", "42.22.1", "42.22.3", "unknown"}) do
    local unknown = Rules.snapshot({build=build, multiplayer=false, sessionReady=true,
        readSandbox=function() error("unsupported builds must not read candidate properties") end,
        readPublicOption=function() error("unsupported builds must not read candidate public options") end})
    assert(unknown.status == "unavailable" and not unknown.strictPredicateVerified
        and not unknown.schedule.verified and unknown.comparator == nil
        and unknown.properties.threshold.value == nil,
        "an unverified exact build must remain unavailable rather than inherit nearby build behavior")
end

local disabled = Rules.snapshot(info(false, options(0, 0, 0, false)))
assert(disabled.properties.threshold.verified and disabled.properties.intervalHours.verified
    and disabled.schedule.enabled == false and Rules.countEligibility(disabled, 0).passes == false,
    "zero native values must retain the disabled interval and a threshold that no nonnegative count passes")
for _, invalid in ipairs({-1, 0.5, 2147483648, math.huge, "5", true}) do
    local invalidRules = Rules.snapshot(info(false, options(invalid, 1, 1, false)))
    assert(not invalidRules.properties.threshold.verified and invalidRules.properties.threshold.value == nil,
        "invalid native integer values must not become authoritative thresholds")
    assert(Rules.countEligibility(localRules, invalid).passes == nil,
        "invalid direct item list sizes must not produce count decisions")
end
local invalidBoolean = Rules.snapshot(info(true, options(5, 1, 1, "false"), "False"))
assert(not invalidBoolean.properties.constructionPreventsLootRespawn.verified
    and not invalidBoolean.properties.safehousePreventsLootRespawn.verified,
    "the adapter must not guess malformed native boolean representations")
local changedInfo = info(false, options(12, 36, 8, true))
assert(Rules.snapshot(changedInfo).signature ~= localRules.signature,
    "a direct native rule change must create another learning generation")
changedInfo = info(false, options(11, 36, 8, true))
changedInfo.definitionSignature = "other-native-definitions"
assert(Rules.snapshot(changedInfo).signature ~= localRules.signature,
    "a definition change must invalidate the prior rules fingerprint")
assert(Rules.snapshot(localInfo).signature == localRules.signature,
    "reading an unchanged native session must produce the same rule signature")
return "PASS native loot rule adapter contract"
