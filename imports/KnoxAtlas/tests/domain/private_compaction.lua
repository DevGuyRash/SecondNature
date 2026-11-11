if package and package.path then
    local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end
local Storage = require "KnoxAtlas/Storage"
local files, failCleanup, reads = {}, false, 0
local io = {read=function(path)
    reads = reads + 1
    return files[path], files[path] == nil and "missing" or nil
end, write=function(path, text)
    if failCleanup and text == "" then return nil, "cleanup unavailable" end
    files[path] = text
    return true
end}
local function finish(job)
    for _ = 1, 100000 do
        local state = job.step(128)
        if state.done then assert(not state.error, state.error); return assert(state.result) end
    end
    error("Private compaction exceeded the work bound")
end
local store = assert(Storage.new(io, {id="private-compaction"}))
local large = {schema=1, payload=string.rep("a", 140000)}
finish(store:saveJob("memory", large))
finish(store:saveJob("memory", large))
failCleanup = true
local saved = finish(store:saveJob("memory", {schema=1, payload="committed"}))
assert(saved.state == "saved" and saved.cleanup.state == "partial" and saved.cleanup.failedPaths == 2,
    "Cleanup failure reports a committed save and the two unreclaimed segments")
assert(store:load("memory").payload == "committed", "Post-commit cleanup errors do not hide the valid new value")
failCleanup = false
finish(store:saveJob("memory", {schema=1, payload="other-slot"}))
local retried = finish(store:saveJob("memory", {schema=1, payload="retried"}))
assert(retried.cleanup.state == "complete" and retried.cleanup.reclaimedSegments == 2,
    "Retry retains the failed cleanup watermark until all abandoned bytes are reclaimed")
local before = reads
finish(store:saveJob("memory", {schema=1, payload="steady"}))
assert(reads - before == 6, "A reconciled tiny save avoids the full legacy suffix probe")
local paths, bytes = 0, 0
for _, text in pairs(files) do paths, bytes = paths + 1, bytes + #text end
assert(paths == 8 and bytes < 2000, "Stable reused slots bound file count and reclaim old private payload")
print("PASS private compaction reports cleanup errors, retries retained watermarks, and bounds steady native calls")
return "PASS private compaction lifecycle; IO is simulated"
