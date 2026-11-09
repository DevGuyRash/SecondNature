if package and package.path then
    local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/native/[^/]+$")) or "."
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Json = require "KnoxAtlas/Json"
local Storage = require "KnoxAtlas/Storage"
local files, reads, writes = {}, 0, 0
local scope = '{"id":"private-capacity-fixture"}'
local root = "KnoxAtlas/private/" .. Json.checksum(scope) .. "-" .. #scope .. "/memory."
local io = {
    read = function(path)
        reads = reads + 1
        return files[path], files[path] == nil and "missing" or nil
    end,
    write = function(path, text) files[path] = text; writes = writes + 1; return true end,
}
local function store() return assert(Storage.new(io, {id="private-capacity-fixture"})) end
local function finish(job)
    for _ = 1, 100000 do
        local update = job.step(2048)
        if update.done then return update end
    end
    error("private capacity check exceeded its work bound")
end
local function legacy(slot, generation, title)
    local payload = '{"schema":1,"title":"' .. title .. '"}'
    local path = root .. slot .. ".001.part.txt"
    files[path] = payload
    files[root .. slot .. ".json"] = assert(Json.encode({format="knoxatlas-store", formatVersion=1,
        kind="memory", scope=scope, generation=generation, bytes=#payload, checksum=Json.checksum(payload),
        segments={{path=path, bytes=#payload, checksum=Json.checksum(payload)}}}))
end

legacy("a", 1, "Old first generation")
legacy("b", 2, "Old second generation")
local writer = store()
local beforeReads = reads
local old, oldStatus = writer:load("memory")
assert(old.title == "Old second generation" and oldStatus.generation == 2 and oldStatus.state == "loaded",
    "Both existing format 1 generations remain readable")
assert(reads - beforeReads == 4, "A private load reads its two manifests and only their declared segments")
print("PASS prior format 1 generations load without a private orphan scan")

local payload, chunk = {}, string.rep("a", 65536)
for index = 1, 144 do payload[index] = chunk end
assert(#payload * #chunk == 9 * 1048576, "The fixture contains exactly 9 MiB of ASCII payload")
local record = {schema=1, title="Larger private memory", payload=payload}
local privateCapacity = Storage.limits.private.maxBytes
Storage.limits.private.maxBytes = 1
local cancelled = writer:saveJob("memory", record)
assert(not cancelled.step(1).done, "The large private save starts cooperatively")
local beforeCancel = writes
cancelled.cancel()
assert(cancelled.step(2048).error == "cancelled" and writes == beforeCancel,
    "Cancellation writes no later private data")
local saved = finish(writer:saveJob("memory", record))
assert(not saved.error and saved.result and saved.result.generation == 3, saved.error)
assert(saved.result.bytes > 9 * 1048576 and saved.result.bytes < 10 * 1048576,
    "The complete serialized record exceeds the old 8 MiB capacity")
assert(saved.result.segments == 145, "Nine MiB of strings plus JSON framing needs 145 segments")
Storage.limits.private.maxBytes = privateCapacity
print("PASS a cancelled save releases ownership and a 9 MiB private payload publishes")

beforeReads = reads
local restored, state = store():load("memory")
assert(restored and state.state == "loaded" and state.generation == 3, state.error)
assert(restored.title == "Larger private memory" and #restored.payload == 144,
    "The large private record reloads with its full payload")
for index = 1, 144 do assert(restored.payload[index] == chunk, "Every persisted ASCII chunk is exact") end
assert(reads - beforeReads == 148, "The large load reads 145 new segments and one prior segment")
print("PASS exact private reload across 145 segments")

local private = {}
for path, text in pairs(files) do private[path] = text end
local publicCapacity = Storage.limits.public.maxBytes
Storage.limits.public.maxBytes = 67108864
local public = finish(writer:saveJob("public_catalog", record))
Storage.limits.public.maxBytes = publicCapacity
assert(public.error and not public.result, "The same 9 MiB record must exceed the public 8 MiB format limit")
for path, text in pairs(private) do assert(files[path] == text, "Public rejection preserves every private byte") end
for path in pairs(files) do assert(private[path], "An oversized public payload publishes no files") end
print("PASS public payload capacity remains 8 MiB and preserves private generations")

files[root .. "a.001.part.txt"] = "damaged"
local recovered, recovery = store():load("memory")
assert(recovered and recovered.title == "Old second generation" and recovery.state == "recovered" and recovery.generation == 2,
    "A damaged large generation recovers the prior valid format 1 generation")
files[root .. "a.001.part.txt"] = private[root .. "a.001.part.txt"]
local futureSegments = {}
for index = 1, 1024 do
    futureSegments[index] = {path=root .. "a." .. string.format("%03d", index) .. ".part.txt",
        bytes=65536, checksum="00000000", futureField=string.rep("f", 64)}
end
files[root .. "a.json"] = assert(Json.encode({formatVersion=999, generation=4,
    futureField="retain", segments=futureSegments}, {maxBytes=1048576, maxNodes=16384, maxString=4096, maxContainer=1024}))
assert(#files[root .. "a.json"] > 131072 and #files[root .. "a.json"] < 1048576,
    "The future manifest exceeds the former private manifest byte and node limits")
local futureStore = store()
local future, futureStatus = futureStore:load("memory")
assert(futureStatus.state == "future" and futureStatus.readOnly and future.futureField == "retain",
    "A future private manifest retains its read-only classification")
local beforeFuture = writes
assert(finish(futureStore:saveJob("memory", {schema=1})).error and writes == beforeFuture,
    "A future private generation cannot be overwritten")
print("PASS private recovery and future-format protection after a large generation")
return "PASS private 64 MiB format capacity with 9 MiB payload; file IO is simulated"
