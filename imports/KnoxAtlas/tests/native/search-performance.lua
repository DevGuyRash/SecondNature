local Catalog = require "KnoxAtlas/Catalog"
local Query = require "KnoxAtlas/Query"
local Baseline = probeBaselineQuery or Query
assert(type(probeNanos) == "function", "native runner must expose its monotonic timing probe")
local budget, records = 512, {}
local function finish(job)
    for _ = 1, 200000 do
        local update = job.step(budget)
        assert(not update.error, update.error)
        if update.done then return assert(update.result) end
    end
    error("native search performance job exceeded its work bound")
end
for i = 1, 7422 do
    local name = ({"Inventory supply", "Crafted spare", "Vehicle component", "Hardware supply"})[i % 4 + 1]
    if i >= 7301 and i <= 7312 then name = "Claw hammer"
    elseif i >= 7313 and i <= 7316 then name = "Hamner"
    elseif i >= 7317 and i <= 7320 then name = "Hamme"
    elseif i >= 7321 and i <= 7324 then name = "Hammers" end
    records[i] = {id = string.format("item:Fixture.%05d", i), kind = "item", name = name .. " " .. i,
        aliases = {"Crafting part " .. i}, properties = {category = "Tools"}}
end
local buildStarted = probeNanos()
local snapshot = finish(Catalog.buildJob({{sourceId = "native-search-perf", signature = "native-search-perf-v1",
    manifest = {lineageId = "native-search-perf", sourceClass = "local", evidence = "definition", applicability = "matched"},
    records = records}}))
print("CORPUS native-engine synthetic entities=" .. Catalog.count(snapshot) .. " textPostings=" .. snapshot.coverage.textPostingCount
    .. " textFallbacks=" .. snapshot.coverage.textFallbackCount .. " buildMs=" .. (probeNanos() - buildStarted) / 1000000)
local scanned = {}
for key, value in pairs(snapshot) do scanned[key] = value end
scanned.postings = nil
local function measure(side, term, expected)
    local input = side == "indexed" and snapshot or scanned
    local module = side == "indexed" and Query or Baseline
    local started = probeNanos()
    local job = module.searchJob(input, assert(module.parse(term)), nil, {fuzzy = true})
    local first, firstStep, maxStep, steps, operations = nil, nil, 0, 0, 0
    local result
    repeat
        local before = probeNanos()
        local update = job.step(budget)
        local elapsed = (probeNanos() - before) / 1000000
        maxStep, steps = math.max(maxStep, elapsed), steps + 1
        assert(not update.error, update.error)
        result = assert(update.result)
        if not first and #result.rows > 0 then first, firstStep = (probeNanos() - started) / 1000000, steps end
        if update.done then break end
    until steps > 200000
    local total = (probeNanos() - started) / 1000000
    assert(result.pending == false and result.countExact and result.selectionComplete and not result.partial,
        "timed query must complete every requested result")
    assert(result.total == expected and #result.entityIds == expected and result.unknown == 0,
        "timed query must retain the hand-calculated matches")
    operations = result.operations
    return {side = side, term = term, firstMs = first, totalMs = total, maxStepMs = maxStep,
        firstStep = firstStep, steps = steps, operations = operations, ids = table.concat(result.entityIds, "|")}
end
local queries = {{"hammer", 24}, {"hamme", 20}}
for _, query in ipairs(queries) do
    for _ = 1, 2 do measure("scan", query[1], query[2]); measure("indexed", query[1], query[2]) end
end
local results = {}
for pair = 1, 7 do
    for _, query in ipairs(queries) do
        local order = pair % 2 == 1 and {"scan", "indexed"} or {"indexed", "scan"}
        local a = measure(order[1], query[1], query[2])
        local b = measure(order[2], query[1], query[2])
        assert(a.ids == b.ids, "paired timings must complete identical ordered matches")
        for _, sample in ipairs({a, b}) do
            results[#results + 1] = sample
            print("SAMPLE term=" .. sample.term .. " side=" .. sample.side .. " pair=" .. pair
                .. " firstMs=" .. sample.firstMs .. " totalMs=" .. sample.totalMs .. " maxStepMs=" .. sample.maxStepMs
                .. " firstStep=" .. sample.firstStep .. " steps=" .. sample.steps .. " operations=" .. sample.operations)
        end
    end
end
local function summary(term, side, key)
    local values = {}
    for _, sample in ipairs(results) do
        if sample.term == term and sample.side == side then values[#values + 1] = sample[key] end
    end
    table.sort(values)
    return " min=" .. values[1] .. " median=" .. values[math.ceil(#values / 2)]
        .. " p95=" .. values[math.ceil(#values * 0.95)] .. " max=" .. values[#values]
end
for _, query in ipairs(queries) do
    for _, side in ipairs({"scan", "indexed"}) do
        for _, key in ipairs({"firstMs", "totalMs", "maxStepMs", "operations", "steps"}) do
            print("SUMMARY term=" .. query[1] .. " side=" .. side .. " metric=" .. key .. summary(query[1], side, key))
        end
    end
end
return "PASS paired native-engine search timing; synthetic corpus; not game frame timing"
