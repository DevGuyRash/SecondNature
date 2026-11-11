local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Storage=require "KnoxAtlas/Storage"
local Json=require "KnoxAtlas/Json"
local files,writes={},0
local store=assert(Storage.new({read=function(path) return files[path],files[path] and nil or "not_found" end,
    write=function(path,text) files[path]=text; writes=writes+1; return true end,remove=function(path) files[path]=nil; return true end},{id="import-budget-fixture"}))
local rows=Json.array()
for i=1,300 do rows[i]={name="Imported "..i,note=string.rep("n",64),point={x=i,y=0,z=0}} end
local text=assert(Json.encode({schema=1,kind="waypoints",records=rows}))
local job=store:importJob(text,"waypoints")
assert(not job.step(1).done,"A small budget must leave a large import pending")
local function finish(task)
    for i=1,200000 do
        local state=task.step(17)
        if state.done then return state end
    end
    error("Import exceeded the fixture work limit")
end
local result=finish(job)
assert(not result.error and #result.result.value.records==300 and not result.result.status.readOnly)
assert(writes==0,"Validation never persists imported data")
local cancelled=store:importJob(text,"waypoints"); cancelled.step(1); cancelled.cancel()
assert(cancelled.step(10000).error=="cancelled" and writes==0,"Cancellation cannot activate imported data")
local future=finish(store:importJob('{"schema":1,"nested":{"schema":2},"records":[false]}',"waypoints"))
assert(not future.error and future.result.status.readOnly,"Nested future schemas are data for recovery only")
assert(finish(store:importJob(text:sub(1,#text-1),"waypoints")).error,"Truncated data fails without writes")
local save=store:saveJob("settings",{schema=1,values={["route.objective"]="shortest"}})
assert(not finish(save).error)
local path=store:_path("settings","a",1)
local original=' { "schema":1, "values":{"route.objective":"fuel"}, "nested":{"schema":2} } '
files[path]=original
local manifestPath=store:_path("settings","a")
local manifest=assert(Json.decode(files[manifestPath])); manifest.bytes=#original; manifest.checksum=Json.checksum(original)
manifest.segments[1].bytes=#original; manifest.segments[1].checksum=Json.checksum(original)
files[manifestPath]=assert(Json.encode(manifest))
local value,status=store:load("settings")
assert(status.readOnly and value.nested.schema==2 and status.raw==original,"Future payload recovery retains original text bytes")
assert(finish(store:saveJob("settings",{schema=1,values={}})).error,"Future storage remains read-only")
assert(files[path]==original,"Rejected writes preserve the future payload")
print("PASS budgeted import decode validation cancellation and original-text future recovery")
return "PASS import jobs"
