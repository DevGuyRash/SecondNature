local Bridge = require "KnoxAtlas/Bridge"
local Storage = require "KnoxAtlas/Storage"
local Json = require "KnoxAtlas/Json"
local io = Bridge.storageIO({})
assert(type(io.remove) ~= "function", "The native production adapter uses overwrite rather than a fabricated delete API")
local reads, readNanos, maxReadNanos = 0, 0, 0
local suffixReads, suffixNanos, maxSuffixNanos = 0, 0, 0
local nativeRead = io.read
io.read = function(path, limit)
    local started = probeNanos()
    local value, err = nativeRead(path, limit)
    local elapsed = probeNanos() - started
    reads, readNanos, maxReadNanos = reads + 1, readNanos + elapsed, math.max(maxReadNanos, elapsed)
    local index = tonumber(path:match("%.(%d+)%.part%.txt$"))
    if index and index > 3 then
        suffixReads, suffixNanos = suffixReads + 1, suffixNanos + elapsed
        maxSuffixNanos = math.max(maxSuffixNanos, elapsed)
    end
    return value, err
end
local function finish(job)
    for _ = 1, 200000 do
        local update = job.step(128)
        if update.done then return update end
    end
    error("Native private persistence exceeded its work bound")
end
local function save(store, payload)
    local update = finish(store:saveJob("memory", {schema=1, payload=payload}))
    assert(not update.error, update.error)
    assert(update.result.cleanup.state == "complete", "Native suffix cleanup completes")
    return update.result
end
local scope = {id="native-physical-storage"}
local store = assert(Storage.new(io, scope))
local large = string.rep("a", 140000)
save(store, large)
save(store, large)
local before = probePhysical()
assert(before.files == 8 and before.bytes > 280000, "Two native generations physically contain six segments and two manifests")
save(store, "tiny-one")
save(store, "tiny-two")
local small = probePhysical()
assert(small.files == 8 and small.bytes < 2000, "Fixed native paths retain bounded empty files and reclaim surplus payload bytes")
local restart = assert(Storage.new(io, scope))
local restored, status = restart:load("memory")
assert(restored.payload == "tiny-two" and status.state == "loaded", "A new store reads the latest native generation")
local beforeReads = reads
local steadyStart = probeNanos()
save(store, "tiny-three")
local steadyNanos = probeNanos() - steadyStart
local steadyReads = reads - beforeReads
assert(steadyReads == 6, "A reconciled tiny save reads only two manifests, their two segments, and two write verifications")
print("PASS native large-to-small compaction files=" .. small.files .. " bytes=" .. small.bytes .. " steadySaveReads=" .. steadyReads)

local encoded = assert(Json.encode(scope))
local prefix = "KnoxAtlas/private/" .. Json.checksum(encoded) .. "-" .. #encoded .. "/memory."
local interrupted = store:saveJob("memory", {schema=1, payload=large})
local wroteSecond = false
for _ = 1, 200000 do
    local update = interrupted.step(1)
    assert(not update.done, "Interrupt after segment IO and before manifest commit")
    local part = io.read(prefix .. "b.002.part.txt", 65536)
    if part and #part > 0 then wroteSecond = true; break end
end
assert(wroteSecond, "The interrupted native save actually wrote its second segment")
interrupted.cancel()
local recovered, recovery = assert(Storage.new(io, scope)):load("memory")
assert(recovered.payload == "tiny-three" and recovery.state == "recovered", "Interrupted inactive writes preserve the committed current generation")
save(store, "after-interruption")
assert(probePhysical().bytes < 2000, "Same-process retry reclaims the interrupted larger suffix")
print("PASS native interruption preserves recovery and retry reclaims abandoned segments")

probeWriteLimit(128)
local failed = finish(store:saveJob("memory", {schema=1, payload=large}))
probeWriteLimit(-1)
assert(failed.error and not failed.result, "The real native writer cannot publish a file beyond the process file quota")
local quotaRecovered = assert(Storage.new(io, scope)):load("memory")
assert(quotaRecovered.payload == "after-interruption", "Native quota failure preserves the previous valid generation")
save(store, "after-quota")
assert(probePhysical().bytes < 2000, "Quota recovery leaves bounded private payload")
print("PASS native file-size quota failure preserves valid recovery")

save(store, large)
local secondLarge = save(store, large)
local shrinkingSlot = secondLarge.slot == "a" and "b" or "a"
local shrinkingGeneration = secondLarge.generation + 1
local cleaning = store:saveJob("memory", {schema=1, payload="committed-before-cleanup-interruption"})
local committed = false
for _ = 1, 200000 do
    local update = cleaning.step(1)
    assert(not update.done, "Pause compaction while cleanup still has a surplus segment")
    local manifest = io.read(prefix .. shrinkingSlot .. ".json", 1048576)
    local envelope = manifest and Json.decode(manifest)
    if envelope and envelope.generation == shrinkingGeneration then committed = true; break end
end
assert(committed and probePhysical().bytes > 140000, "The new manifest commits while some old suffix bytes remain")
cleaning.cancel()
local afterCleanupCrash = assert(Storage.new(io, scope))
assert(afterCleanupCrash:load("memory").payload == "committed-before-cleanup-interruption",
    "Interrupted cleanup preserves the new committed generation")
save(afterCleanupCrash, "reconcile-other-slot")
save(afterCleanupCrash, "reconcile-interrupted-cleanup")
assert(probePhysical().files == 8 and probePhysical().bytes < 2000,
    "A restarted store reclaims suffix bytes after interruption during cleanup")
print("PASS native interruption after manifest commit preserves new data and restart reconciliation")
print("NATIVE_IO reads=" .. reads .. " totalReadMs=" .. readNanos / 1000000 .. " maxReadMs=" .. maxReadNanos / 1000000)
print("NATIVE_SUFFIX reads=" .. suffixReads .. " totalReadMs=" .. suffixNanos / 1000000
    .. " maxReadMs=" .. maxSuffixNanos / 1000000 .. " steadySaveMs=" .. steadyNanos / 1000000)
return "PASS actual 42.22.2 native file bindings and physical private persistence; no running game or server"
