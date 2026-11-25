local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Source={}
function Source.owns(record,identity) return record.current and record.identity==identity end
function Source.context(record) return record end
function Source.sameContext(context,record) return context==record end
function Source.invalidate() end
local normalRequire=require
require=function(name)
    if name=="KnoxAtlas/NativeRoadSource" then return Source end
    return normalRequire(name)
end
ISWorldMap={IsAllowed=function() return true end}
local Cache=require "KnoxAtlas/NativeRoadCache"
require=normalRequire
local owner={nativeRoadCacheOwner={},nativeRoadCacheStore={},nativeRoadCacheScheduler={}}
local function source(index)
    local name="road-"..index
    local record={signature=string.format("%016x",index),mapSignature="fixture",registeredZones=1,
        identity="scope",current=true,complete=true}
    local row={id=name,z=0,sourceId="local_game",mapSignature="fixture",properties={},
        points={{x=1,y=index,z=0},{x=3,y=index,z=0}}}
    return {signature=record.signature,mapSignature="fixture",coverage={},unlabelledSuffix={power1=1,power2=1,tail1=index,tail2=index},
        roads={row},spatial={cellSize=128,entries=1,cells={["0,0"]={ids={name}}}}},record
end
local function run(job)
    for _=1,100 do
        local step=job.step(1000)
        if step.done then return step.result,step.error end
    end
    error("probe did not finish")
end
local function compile(sourceValue)
    return Cache.compiler(sourceValue.roads,{contentSignature=sourceValue.signature},function()end)
end
local retained={}
for n=1,6 do
    local input,record=source(n)
    local value,err
    if n==4 then
        Cache.rememberLive(owner,input,record,"scope")
        value=input
    else
        value,err=run(Cache.compactSourceJob(owner,input,record,"scope"))
    end
    assert(value,err)
    retained[n]=value
    assert(compile(value),"The newest source must be usable")
end
for n=1,2 do assert(not compile(retained[n]),"Old normalized road sources must be evicted at the shared cap") end
for n=3,6 do assert(compile(retained[n]),"The four latest eligible inputs stay available") end
assert(retained[1].roads[1].id=="road-1","Eviction must not erase immutable views already displayed")
assert(Cache.graph(retained[1].roads,{contentSignature=retained[1].signature},function()end)==false,
    "Held evicted views cannot assert current graph authority")

local input,record=source(7)
local candidate=Cache.compactSourceJob(owner,input,record,"scope")
local started=candidate.step(1)
assert(not started.done)
record.current=false
local value,err=run(candidate)
assert(not value and err and err:find("Native source changed",1,true),"Revocation during encoding must not publish")
assert(compile(retained[3]),"A revoked candidate must not evict a valid source")
Cache.release(owner)
for n=3,6 do assert(not compile(retained[n]),"Last scope owner releases uncompiled inputs") end
print("PASS shared compact/raw road-source cap, held views, revoked normalization, and owner release")
