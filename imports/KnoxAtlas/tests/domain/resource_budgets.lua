if package and debug then
    local source = debug.getinfo(1, "S").source:sub(2)
    local root = source:match("^(.*)/tests/domain/resource_budgets%.lua$") or "."
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Storage = require "KnoxAtlas/Storage"
local Catalog = require "KnoxAtlas/Catalog"
local Query = require "KnoxAtlas/Query"
local Json = require "KnoxAtlas/Json"
local Text = require "KnoxAtlas/Text"
local passed = 0

local function equal(actual, expected, label)
    assert(actual == expected, (label or "value") .. " expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function status(job)
    for _ = 1, 100000 do
        local update = job.step(128)
        if update.done then return update end
    end
    error("resource check exceeded its work limit")
end

local function finish(job)
    local update = status(job)
    assert(not update.error, update.error)
    return assert(update.result)
end

local function check(name, fn)
    fn()
    passed = passed + 1
    print("PASS " .. name)
end

local function fixture()
    local out = {files={}}
    out.io = {
        read=function(path) return out.files[path], out.files[path] == nil and "not_found" or nil end,
        write=function(path, text)
            if out.failPath and path:find(out.failPath, 1, true) then return nil, "interrupted fixture write" end
            out.files[path] = text
            return true
        end}
    return out
end

local function store(out, budget)
    local value = assert(Storage.new(out.io, {id="resource-fixture"}))
    if budget then assert(value:configure({cacheMiB=budget})) end
    return value
end

local function publicBytes(out)
    local total = 0
    for path, bytes in pairs(out.files) do if path:find("KnoxAtlas/public/", 1, true) == 1 then total = total + #bytes end end
    return total
end

local function privateSnapshot(out)
    local result = {}
    for path, bytes in pairs(out.files) do if path:find("KnoxAtlas/private/", 1, true) == 1 then result[path] = bytes end end
    return result
end

local function samePrivate(out, before)
    for path, bytes in pairs(before) do equal(out.files[path], bytes, "private bytes") end
    for path, bytes in pairs(privateSnapshot(out)) do equal(before[path], bytes, "private path") end
end

local function cached(label, bytes)
    return {schema=1, label=label, payload=string.rep("x", bytes or 7000)}
end

check("shared public budgets evict the oldest derived kind and preserve private records", function()
    local out = fixture()
    local value = store(out, 20 / 1024)
    finish(value:saveJob("library", {schema=1, name="Private route"}))
    finish(value:saveJob("risk", {schema=1, sightings={{x=7,y=9}}}))
    local private = privateSnapshot(out)
    finish(value:saveJob("public_catalog", cached("oldest")))
    finish(value:saveJob("public_packs", cached("middle")))
    finish(value:saveJob("public_graph", cached("newest")))
    assert(publicBytes(out) <= 20 * 1024, "total cache files must fit 20 KiB")
    equal(select(2, value:load("public_catalog")).state, "purged")
    equal(value:load("public_packs").label, "middle")
    equal(value:load("public_graph").label, "newest")
    samePrivate(out, private)
    local restarted = store(out, 20 / 1024)
    finish(restarted:saveJob("public_calculations", cached("after restart")))
    equal(select(2, restarted:load("public_packs")).state, "purged")
    equal(restarted:load("public_graph").label, "newest")
    equal(restarted:load("public_calculations").label, "after restart")
    equal(restarted:resources().bytes, publicBytes(out))
    samePrivate(out, private)
end)

check("lowering a budget evicts existing generations through a sliced job", function()
    local out = fixture()
    local value = store(out)
    finish(value:saveJob("public_catalog", cached("old generation")))
    finish(value:saveJob("public_catalog", cached("new generation")))
    finish(value:saveJob("public_packs", cached("pack")))
    finish(value:saveJob("memory", {schema=1, private=true}))
    local private = privateSnapshot(out)
    assert(publicBytes(out) > 20 * 1024)
    equal(assert(value:configure({cacheMiB=20 / 1024})).state, "pending")
    local job = value:enforcePublicJob()
    equal(job.step(1).done, false, "measurement is cooperative")
    local report = finish(job)
    assert(publicBytes(out) <= 20 * 1024)
    equal(report.bytes, publicBytes(out)); equal(report.withinBudget, true)
    equal(select(2, value:load("public_catalog")).state, "purged")
    equal(value:load("public_packs").label, "pack")
    samePrivate(out, private)
end)

check("the 16 MiB setting accounts for orphan segments and truncates only owned public paths", function()
    local out = fixture()
    local value = store(out, 16)
    finish(value:saveJob("library", {schema=1, name="Preserved"}))
    finish(value:saveJob("public_graph", cached("kept", 1)))
    local publicRoot
    for path in pairs(out.files) do publicRoot = publicRoot or path:match("^(KnoxAtlas/public/[^/]+/)") end
    assert(publicRoot)
    for _, kind in ipairs({"public_catalog", "public_packs", "public_calculations"}) do
        for segment = 1, 90 do
            out.files[publicRoot .. kind .. ".a." .. string.format("%03d", segment) .. ".part.txt"] = string.rep("x", 65536)
        end
    end
    local foreign = "KnoxAtlas/public/foreign-scope/public_catalog.a.001.part.txt"
    out.files[foreign] = "foreign cache bytes"
    local private = privateSnapshot(out)
    assert(publicBytes(out) > 16 * 1048576)
    local report = finish(value:enforcePublicJob())
    assert(report.bytes <= 16 * 1048576)
    equal(report.bytes + #out.files[foreign], publicBytes(out))
    equal(out.files[foreign], "foreign cache bytes")
    equal(value:load("public_graph").label, "kept")
    samePrivate(out, private)
end)

check("cache accounting counts UTF-8 bytes in orphan text in both Lua runtimes", function()
    local out = fixture()
    local value = store(out)
    finish(value:saveJob("public_graph", cached("ASCII cache", 1)))
    local before, root = publicBytes(out), nil
    for path in pairs(out.files) do root = root or path:match("^(KnoxAtlas/public/[^/]+/)") end
    out.files[assert(root) .. "public_catalog.a.001.part.txt"] = string.rep(assert(Text.fromCodepoint(233)), 100)
    equal(finish(value:enforcePublicJob()).bytes, before + 200, "100 U+00E9 scalars occupy 200 UTF-8 bytes")
end)

check("interleaved public saves obey one shared budget while private saves remain independent", function()
    local out = fixture()
    local value = store(out, 20 / 1024)
    local jobs = {value:saveJob("public_catalog", cached("one")), value:saveJob("public_packs", cached("two")),
        value:saveJob("public_graph", cached("three")), value:saveJob("draft", {schema=1, name="Private draft"})}
    local remaining = #jobs
    for _ = 1, 100000 do
        for i, job in pairs(jobs) do
            local update = job.step(1)
            assert(not update.error, update.error)
            assert(publicBytes(out) <= 20 * 1024, "every public write must fit the shared budget")
            if update.done then jobs[i], remaining = nil, remaining - 1 end
        end
        if remaining == 0 then break end
    end
    equal(remaining, 0); equal(value:load("draft").name, "Private draft")
    equal(value:resources().bytes, publicBytes(out))
end)

check("a public replacement can discard its own recovery cache without hiding the new value", function()
    local out = fixture()
    local value = store(out, 20 / 1024)
    finish(value:saveJob("public_catalog", cached("first", 12000)))
    for path, bytes in pairs(out.files) do
        if path:match("public_catalog%.a%.json$") then
            local broken = assert(Json.decode(bytes))
            broken.generation = 200
            out.files[path:gsub("%.a%.json$", ".b.json")] = assert(Json.encode(broken))
        end
    end
    for _, label in ipairs({"second", "third"}) do
        finish(value:saveJob("public_catalog", cached(label, 12000)))
        equal(value:load("public_catalog").label, label)
        assert(publicBytes(out) <= 20 * 1024)
        equal(value:resources().bytes, publicBytes(out))
    end
    local before = publicBytes(out)
    assert(status(value:saveJob("public_graph", cached("too large", 30000))).error)
    equal(publicBytes(out), before, "an impossible incoming value cannot evict useful caches")
    equal(value:load("public_catalog").label, "third")
end)

check("a budget reduction during a public write converges before that job completes", function()
    local out = fixture()
    local value = store(out)
    local job = value:saveJob("public_graph", cached("in flight", 12000))
    for _ = 1, 100000 do
        local update = job.step(1)
        assert(not update.error, update.error)
        if publicBytes(out) > 10000 then break end
        assert(not update.done, "fixture must reach the write before completion")
    end
    assert(value:configure({cacheMiB=1 / 1024}))
    equal(finish(job).state, "evicted")
    assert(publicBytes(out) <= 1024)
    equal(select(2, value:load("public_graph")).state, "purged")
    equal(value:resources().bytes, publicBytes(out))
end)

check("cache failures release ownership and do not touch private data", function()
    local out = fixture()
    local value = store(out, 20 / 1024)
    finish(value:saveJob("profile", {schema=1, name="Private profile"}))
    local private = privateSnapshot(out)
    out.failPath = "public_catalog"
    assert(status(value:saveJob("public_catalog", cached("interrupted"))).error)
    out.failPath = nil
    finish(value:saveJob("public_graph", cached("next save")))
    equal(value:load("public_graph").label, "next save")
    samePrivate(out, private)
    assert(status(value:saveJob("public_unrecognized", {schema=1})).error)
    equal(value:configure({cacheMiB=0/0}), nil)
end)

check("private purge includes risk while public caches remain readable", function()
    local out = fixture()
    local value = store(out)
    finish(value:saveJob("risk", {schema=1, value="Private sightings"}))
    finish(value:saveJob("public_graph", cached("public", 1)))
    local privateRoot
    for path in pairs(out.files) do privateRoot = privateRoot or path:match("^(KnoxAtlas/private/[^/]+/)") end
    local orphan = privateRoot .. "risk.a.1024.part.txt"
    local beyond = privateRoot .. "risk.a.1025.part.txt"
    out.files[orphan], out.files[beyond] = "Cancelled private segment", "Outside the generated path bound"
    equal(value:purgePrivate().state, "purged")
    equal(out.files[orphan], "", "private purge truncates the last possible generated segment")
    equal(out.files[beyond], "Outside the generated path bound")
    equal(select(2, value:load("risk")).state, "purged")
    equal(value:load("public_graph").label, "public")
end)

check("private capacity does not enlarge public format accounting or orphan scans", function()
    local out = fixture()
    local value = store(out)
    local read, count = out.io.read, 0
    out.io.read = function(path, maximum) count = count + 1; return read(path, maximum) end
    local report = finish(value:enforcePublicJob())
    equal(count, 1032, "the four public kinds retain two 129-path slot scans")
    equal(report.formatCapacityBytes, 68157440)
    equal(report.activePayloadCapacityBytes, 33554432)
    equal(Storage.limits.maxBytes, 8388608, "legacy public capacity alias")
    equal(Storage.limits.maxSegments, 128, "legacy public segment alias")
    equal(Storage.limits.public.maxBytes, 8388608)
    equal(Storage.limits.public.maxSegments, 128)
    equal(Storage.limits.private.maxBytes, 67108864)
    equal(Storage.limits.private.maxSegments, 1024)
    equal(Storage.limits.private.maxNodes, 4000000)
    equal(Storage.limits.private.maxContainer, 800000)
    equal(Storage.limits.private.manifestMaxBytes, 1048576)
    equal(Storage.limits.private.manifestMaxNodes, 16384)
end)

local function partition(records)
    return {{sourceId="budget-source", signature="budget-fixture-v1", records=records}}
end

check("32 and 128 MiB metadata budgets change retained coverage without claiming heap usage", function()
    local records = {}
    local payload = string.rep("p", 200000)
    for i = 1, 80 do records[i] = {id="item:budget-" .. i, kind="item", name="Needle " .. i, properties={description=payload..tostring(i)}} end
    local source = partition(records)
    local large = finish(Catalog.buildJob(source, nil, {metadataMiB=128}))
    equal(Catalog.count(large), 80); equal(large.coverage.partial, false)
    local small = finish(Catalog.buildJob(source, large, {metadataMiB=32}))
    assert(Catalog.count(small) > 0 and Catalog.count(small) < 80)
    equal(small.coverage.partial, true)
    assert(small.signature ~= large.signature, "budget changes must invalidate the catalog")
    for _, snapshot in ipairs({small, large}) do
        assert(snapshot.resources.accountedBytes <= snapshot.resources.metadataMiB * 1048576)
        equal(snapshot.resources.model, "retained-metadata-v1")
        assert(snapshot.resources.excludes:find("JVM heap", 1, true))
        local result = finish(Query.searchJob(snapshot, assert(Query.parse("Needle")), nil, {fuzzy=false}))
        equal(result.total, Catalog.count(snapshot), "all retained matching definitions stay searchable")
    end
    local raised = finish(Catalog.buildJob(source, small, {metadataMiB=128}))
    equal(Catalog.count(raised), 80); equal(raised.coverage.partial, false)
    equal(status(Catalog.buildJob(source, nil, {metadataMiB=false})).result, nil)
end)

check("catalog limits belong to each job and capped text retains matcher candidates", function()
    local source = partition({{id="item:hammer", kind="item", name="Hammer"},
        {id="item:other", kind="item", name="Other", aliases={"Hammer"}}})
    local old = Catalog.limits.textGrams
    Catalog.limits.textGrams = 4
    local limited = Catalog.buildJob(source, nil, {metadataMiB=32})
    Catalog.limits.textGrams = old
    local normal = Catalog.buildJob(source, nil, {metadataMiB=128})
    local a, b = finish(limited), finish(normal)
    equal(a.coverage.limits.textGrams, 4); equal(b.coverage.limits.textGrams, old)
    equal(a.coverage.textFallbackCount, 0)
    equal(a.coverage.textFallbackBlocks, 1)
    for _, snapshot in ipairs({a,b}) do
        local result = finish(Query.searchJob(snapshot, assert(Query.parse("Hammer")), nil, {fuzzy=false}))
        equal(result.total, 2)
        equal(result.entityIds[1], "item:hammer"); equal(result.entityIds[2], "item:other")
    end
end)

check("public pressure preserves private search and leaves room for the query index", function()
    local records = {}
    local payload = string.rep("p", 200000)
    for i = 1, 80 do records[i] = {id="item:public-" .. i, kind="item", name=i == 1 and "Hammer" or "Unrelated", properties={description=payload..tostring(i)}} end
    local sources = {{sourceId="aa-public", signature="public-pressure-v1", records=records},
        {sourceId="zz-private-waypoints", signature="private-waypoints-v1", manifest={sourceClass="private"},
            records={{id="waypoint:kept", kind="waypoint", name="QA4 Walker Home"}}},
        {sourceId="zz-private-memory", signature="private-memory-v1", manifest={sourceClass="private"},
            records={{id="memory:kept", kind="memory_container", name="Counter memory", properties={contents={["Base.Hammer"]=1}}}}}}
    local snapshot = finish(Catalog.buildJob(sources, nil, {metadataMiB=32,textBytes=2048}))
    equal(snapshot.coverage.partial, true)
    assert(Catalog.count(snapshot) < #records + 2)
    assert(snapshot.resources.accountedBytes <= snapshot.resources.budgetBytes)
    assert(snapshot.resources.components.indexes > 0)
    equal(snapshot.coverage.textFallbackCount, 0)
    local function search(text)
        return finish(Query.searchJob(snapshot, assert(Query.parse(text)), nil, {fuzzy=false,maxFieldBytes=2048}))
    end
    local waypoint = search('kind = waypoint AND TEXT("QA4")')
    equal(waypoint.total, 1); equal(waypoint.entityIds[1], "waypoint:kept")
    local memory = search('kind = memory_container AND TEXT("Hammer")')
    equal(memory.total, 1); equal(memory.entityIds[1], "memory:kept")
    assert(memory.prefilter and memory.prefilter.candidates < Catalog.count(snapshot))
    local previous = Catalog.limits.entities
    Catalog.limits.entities = 6
    local limited = Catalog.buildJob(sources, nil, {metadataMiB=32,textBytes=2048})
    Catalog.limits.entities = previous
    snapshot = finish(limited)
    equal(Catalog.count(snapshot), 2)
    assert(Catalog.resolve(snapshot,"waypoint:kept") and Catalog.resolve(snapshot,"memory:kept"))
end)

print("PASS " .. passed .. " resource budget cases. File IO is simulated; live game controls are a separate check.")
