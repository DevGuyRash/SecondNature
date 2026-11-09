local Json = require "KnoxAtlas/Json"
local BeforeJson = require "Before/Json"
local Packs = require "KnoxAtlas/Packs"
local BeforePacks = require "Before/Packs"
local pairCount = 5
assert(type(probeNanos) == "function" and type(readFixture) == "function", "the native probe must expose its clock and fixture reader")

local function finish(job)
    for _ = 1, 2000000 do
        local state = job.step(128)
        if state.done then assert(not state.error, state.error); return state.result end
    end
    error("the shipped source corpus exceeded its job bound")
end
local function same(a, b)
    if a == BeforeJson.null or b == Json.null then assert(a == BeforeJson.null and b == Json.null); return end
    assert(type(a) == type(b), "before and after must retain the same value types")
    if type(a) ~= "table" then assert(a == b, "before and after must retain exact scalar values"); return end
    assert(BeforeJson.isArray(a) == Json.isArray(b), "before and after must retain JSON array tags")
    for key, value in pairs(a) do assert(b[key] ~= nil, "after must retain every key"); same(value, b[key]) end
    for key in pairs(b) do assert(a[key] ~= nil, "after must not add keys") end
end
local function read(_, path, maximum)
    local filename = path:match("^media/knoxatlas/([A-Za-z0-9_.-]+)$")
    if not filename then return nil, "not_found" end
    local text = readFixture(filename)
    if #text > maximum then return nil, "oversized" end
    return text
end
local files, bytes = {}, 0
for index = 1, 10 do
    local text = readFixture(string.format("vanilla-sources-%03d.json", index))
    files[index], bytes = text, bytes + #text
end
assert(bytes == 20576699, "the timed corpus must contain all 20,576,699 shipped source bytes")
local samples = {}
for pair = 1, pairCount do
    local order = pair % 2 == 1 and {"before", "after"} or {"after", "before"}
    local direct = {before = 0, after = 0}
    local counts = {records = 0, relations = 0}
    for _, text in ipairs(files) do
        local values = {}
        for _, side in ipairs(order) do
            local module = side == "before" and BeforeJson or Json
            local started = probeNanos()
            values[side] = assert(module.decode(text, {maxDepth = 32, maxNodes = 250000, maxString = 16384}))
            direct[side] = direct[side] + (probeNanos() - started) / 1000000
        end
        same(values.before, values.after)
        counts.records = counts.records + #values.after.records
        counts.relations = counts.relations + #values.after.relations
    end
    assert(counts.records == 2452 and counts.relations == 40592, "direct decode must retain all ordered records and relations")
    for _, side in ipairs(order) do
        local sample = {path = "decode", side = side, ms = direct[side]}
        samples[#samples + 1] = sample
        print("SAMPLE pair=" .. pair .. " path=decode side=" .. side .. " ms=" .. sample.ms .. " bytes=" .. bytes
            .. " records=" .. counts.records .. " relations=" .. counts.relations .. " errors=0 equivalent=true")
    end
    local refreshed = {}
    for _, side in ipairs(order) do
        local module = side == "before" and BeforePacks or Packs
        local started = probeNanos()
        local discovery = finish(module.discoverJob({"KnoxAtlas"}, read, "42.22.2"))
        local manifest
        for _, value in ipairs(discovery.manifests) do if value.providerId == "pz_base_42_21" then manifest = value end end
        assert(manifest, "the actual source provider must pass discovery")
        local result = finish(module.refreshJob({manifest}, {}, {enabled = true, reason = "manual", nowMs = 1000,
            build = "42.22.2", mapId = "fixture-active", activeMaps = {"FixtureMap"}, readModFile = read,
            config = {pz_base_42_21 = {enabled = true, policy = "manual"}}}))
        local elapsed = (probeNanos() - started) / 1000000
        assert(result.ledger[1].status == "ready", tostring(result.ledger[1].reason))
        local cache = assert(result.cache.pz_base_42_21)
        assert(#cache.records == 2452 and #cache.relations == 40592, "refresh must retain all actual records and relations")
        refreshed[side] = result
        samples[#samples + 1] = {path = "packs", side = side, ms = elapsed}
        print("SAMPLE pair=" .. pair .. " path=packs side=" .. side .. " ms=" .. elapsed .. " bytes=" .. bytes
            .. " records=" .. #cache.records .. " relations=" .. #cache.relations .. " errors=0")
    end
    same(refreshed.before, refreshed.after)
    print("EQUIVALENT pair=" .. pair .. " path=packs allOrderedRecords=true allOrderedRelations=true allMetadata=true")
end
for _, path in ipairs({"decode", "packs"}) do
    for _, side in ipairs({"before", "after"}) do
        local values = {}
        for _, sample in ipairs(samples) do if sample.path == path and sample.side == side then values[#values + 1] = sample.ms end end
        table.sort(values)
        print("SUMMARY path=" .. path .. " side=" .. side .. " count=" .. #values .. " minMs=" .. values[1]
            .. " medianMs=" .. values[math.floor(#values / 2) + 1] .. " maxMs=" .. values[#values])
    end
end
return "PASS alternating installed-engine shipped source decode and actual Packs discovery/refresh; not live game timing"
