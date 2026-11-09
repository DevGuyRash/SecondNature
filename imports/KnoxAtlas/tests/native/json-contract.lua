local Json = require "KnoxAtlas/Json"
local expected = '{"character":"character","generation":"generation","id":"probe","world":"world"}'
local identity = {id = "probe", world = "world", generation = "generation", character = "character"}
local encoded, failure = Json.encode(identity)
assert(encoded == expected and failure == nil, "identity encoding must use canonical key order")

local job = Json.encodeJob({id = string.rep("a", 256)})
local yielded = false
local result
for _ = 1, 1000 do
    result = job.step(1)
    if result.done then break end
    yielded = true
end
assert(yielded and result.done and result.error == nil, "large strings must yield and complete")
assert(result.result == '{"id":"' .. string.rep("a", 256) .. '"}', "yielded encoding must retain every byte")

local decoded, decodeFailure = Json.decode(expected)
assert(decoded and decoded.id == "probe" and decodeFailure == nil, "canonical JSON must round trip")
local unsupported, unsupportedFailure = Json.encode(function() end)
assert(unsupported == nil and unsupportedFailure:find("unsupported JSON type", 1, true), "unsupported values must report a failure")
local malformed, malformedFailure = Json.decode('{"id":}')
assert(malformed == nil and malformedFailure:find("expected JSON value", 1, true), "malformed input must report its parse failure")
local invalidUtf8, utf8Failure = Json.encode(string.char(55296))
assert(invalidUtf8 == nil and utf8Failure:find("surrogate", 1, true), "invalid native Unicode must report its surrogate failure")
local cyclic = {}; cyclic.self = cyclic
local cyclicJob = Json.encodeJob(cyclic)
local cyclicStatus = cyclicJob.step(1000)
assert(cyclicStatus.done and cyclicStatus.result == nil and cyclicStatus.error:find("cyclic JSON data", 1, true), "cyclic input must fail")
local repeated = cyclicJob.step(1)
assert(repeated.done and repeated.error == cyclicStatus.error, "failed encoding must remain terminal")
local limited, limitFailure = Json.encode({id = "probe"}, {maxNodes = 1})
assert(limited == nil and limitFailure:find("JSON node limit exceeded", 1, true), "node limits must report a terminal failure")
local badLimit, badLimitFailure = Json.encode({}, {maxBytes = 0})
assert(badLimit == nil and badLimitFailure:find("invalid JSON limit", 1, true), "invalid configuration must fail")
local healthy, healthyFailure = Json.encode({healthy = true})
assert(healthy == '{"healthy":true}' and healthyFailure == nil, "failed jobs must leave later encoding usable")
return "PASS JSON contract"
