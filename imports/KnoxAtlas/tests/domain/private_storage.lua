if package and package.path then
    local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Storage = require "KnoxAtlas/Storage"
local files, reads, writes, failWrite = {}, 0, 0, false
local store = assert(Storage.new({
    read=function(path) reads=reads+1; return files[path], files[path] == nil and "missing" or nil end,
    write=function(path,text)
        if failWrite then return nil,"fixture write failure" end
        writes=writes+1; files[path]=text; return true
    end,
}, {id="private-frame-budget"}))
local function finish(job)
    for _ = 1, 10000 do
        local state = job.step(128)
        if state.done then assert(not state.error, state.error); return assert(state.result) end
    end
    error("private storage budget fixture exceeded its work bound")
end
local expired = {deadline=0, clock=function() return 1 end}
local pending = store:saveJob("memory", {schema=1,payload=string.rep("a",5000)})
local state = pending.step(100000, expired)
assert(not state.done and reads == 0 and writes == 0, "An elapsed frame yields before private storage IO")
local competing = store:saveJob("memory", {schema=1})
assert(competing.step(100000, expired).error, "The first checkpoint still claims the private partition")
pending.cancel()
assert(pending.step(128).error == "cancelled", "A paused save still supports cancellation")
local published = finish(store:saveJob("memory", {schema=1,payload="Stored after cancellation"}))
assert(published.generation == 1 and store:load("memory").payload == "Stored after cancellation",
    "Cancellation releases ownership for the next successful save")
print("PASS private save honors frame deadlines, makes progress, and releases cancelled ownership")

local inventory = store:enforcePublicJob()
local before = reads
state = inventory.step(100000, expired)
assert(not state.done and reads - before == 1, "A public inventory performs exactly one checkpoint after an elapsed deadline")
local report = finish(inventory)
assert(report.measured and report.bytes == 0 and report.withinBudget,
    "A paused public inventory resumes to an exact empty-cache report")
assert(store:load("memory").payload == "Stored after cancellation", "Public inventory preserves private storage")
print("PASS public storage inventory resumes after a shared frame deadline")

local beforePurge = writes
assert(store:purgePrivate().state == "purged", "Private deletion completes across the complete path bound")
assert(writes - beforePurge == 29, "Private deletion writes 28 partition tombstones and truncates one present segment")
local emptyParts = 0
for path, text in pairs(files) do
    if path:match("%.part%.txt$") then
        emptyParts = emptyParts + 1
        assert(text == "", "All existing private segment bytes are removed")
    end
end
assert(emptyParts == 1, "Private deletion does not create files for absent segments")
print("PASS private purge covers generated paths without creating missing segment files")

finish(store:saveJob("memory", {schema=1,payload="Private data for asynchronous deletion"}))
finish(store:saveJob("public_graph", {schema=1,payload="Preserved public graph"}))
local privateRoot
for path in pairs(files) do privateRoot=privateRoot or path:match("^(KnoxAtlas/private/[^/]+/)") end
local orphan = privateRoot .. "risk.b.1024.part.txt"
files[orphan] = "Cancelled private segment at the capacity ceiling"
local deletion = store:purgePrivateJob()
assert(deletion.key == "private-purge", "Private deletion has a stable scheduler key")
before = reads
state = deletion.step(100000, expired)
assert(not state.done and state.progress > 0 and state.progress < 1 and reads - before == 1,
    "An elapsed frame still makes one deletion checkpoint and reports progress")
local blocked = store:saveJob("memory", {schema=1,payload="Must not race deletion"}).step(128)
assert(blocked.done and blocked.error, "New private saves cannot race asynchronous deletion")
local competingDeletion = store:purgePrivateJob().step(128)
assert(competingDeletion.done and competingDeletion.error, "Only one private deletion owns the store")
assert(store:purgePrivate().state == "partial", "Synchronous deletion cannot race an active asynchronous deletion")
finish(store:saveJob("public_catalog", {schema=1,payload="Public save during private deletion"}))
local deleted = finish(deletion)
assert(deleted.state == "purged" and deleted.physicalRemoval == "truncated" and #deleted.errors == 0,
    "Asynchronous deletion returns the existing successful purge result")
assert(files[orphan] == "" and select(2,store:load("memory")).state == "purged",
    "Asynchronous deletion clears both declared private data and the last generated orphan path")
assert(store:load("public_graph").payload == "Preserved public graph"
    and store:load("public_catalog").payload == "Public save during private deletion",
    "Private deletion preserves existing and concurrent public data")
assert(deletion.step(128).progress == 1, "Completed deletion reports complete progress")
print("PASS asynchronous private deletion yields, blocks private races, and preserves public data")

local cancelledDeletion = store:purgePrivateJob()
assert(not cancelledDeletion.step(1,expired).done, "Cancellable deletion starts with one bounded checkpoint")
cancelledDeletion.cancel()
assert(cancelledDeletion.step(128).error == "cancelled", "Private deletion reports cancellation")
finish(store:saveJob("memory", {schema=1,payload="Stored after cancelled deletion"}))
failWrite = true
local partial = finish(store:purgePrivateJob())
assert(partial.state == "partial" and #partial.errors > 0, "Deletion reports failed disk writes in its result")
failWrite = false
finish(store:saveJob("memory", {schema=1,payload="Stored after failed deletion"}))
assert(store:load("memory").payload == "Stored after failed deletion",
    "Cancellation and disk errors release private deletion ownership")
print("PASS asynchronous private deletion releases ownership after cancellation and disk failures")

local Json=require "KnoxAtlas/Json"
local private={schema=1,values={["privacy.profile"]="PRIVATE PROFILE",["privacy.redactExport"]=true,["route.maxStops"]=100},
    scope={id="PRIVATE SCOPE"},records={{claims={{sourceId="knoxatlas:private",lineageId="PRIVATE SCOPE"},
        {sourceId="permissioned_pack",lineageId="PUBLISHED LINEAGE"}}}}}
local redacted=assert(Json.decode(assert(store:export(private,{profile=true}))))
assert(redacted.values["privacy.profile"]==nil and redacted.scope==nil and redacted.records[1].claims[1].lineageId==nil,
    "Profile redaction removes dotted settings and private claim identity")
assert(redacted.values["privacy.redactExport"]==true and redacted.values["route.maxStops"]==100
    and redacted.records[1].claims[2].lineageId=="PUBLISHED LINEAGE",
    "Profile redaction preserves ordinary preferences and published source provenance")
local retained=assert(Json.decode(assert(store:export(private,{profile=false}))))
assert(retained.values["privacy.profile"]=="PRIVATE PROFILE" and retained.scope.id=="PRIVATE SCOPE"
    and retained.records[1].claims[1].lineageId=="PRIVATE SCOPE",
    "The export review can explicitly retain profile identity")
assert(private.values["privacy.profile"]=="PRIVATE PROFILE" and private.records[1].claims[1].lineageId=="PRIVATE SCOPE",
    "Export redaction cannot erase the stored private identity")
local future,importError,status=store:import('{"schema":2,"kind":"waypoints","records":[false]}',"waypoints")
assert(future and not importError and status.readOnly and status.state=="future",
    "Future schemas remain available as read-only data")
assert(assert(Json.decode(assert(store:export(future)))).schema==2,"Future data can still be exported without migration")
assert(not store:import('return function() end',"waypoints"),"Imports never execute Lua input")
print("PASS private exports redact profile identity, preserve public provenance, and retain data-only future-schema export")
return "PASS private storage frame budgets; file IO is simulated"
