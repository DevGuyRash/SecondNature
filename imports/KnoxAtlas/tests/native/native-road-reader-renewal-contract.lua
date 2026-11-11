local Scheduler=require "KnoxAtlas/Scheduler"
local store=require "KnoxAtlas/NativeRoadCacheData/Metadata"
local contextVersion=1
local nativeIdentity="fixture-native-identity"
local presentationAllowed=true
local owned={}
local grid={}
local watchContexts=false
local Source={}
function Source.owns(record,identity) return owned[record] and record.contextVersion==contextVersion and identity==nativeIdentity end
function Source.release(record) owned[record]=nil end
function Source.context(record)
    local context={version=record.contextVersion,grid=owned[record].grid}
    if watchContexts then probeWatch(context) end
    return context
end
function Source.sameContext(context,record) return context and owned[record] and context.version==record.contextVersion and context.grid==owned[record].grid end
function Source.invalidate() owned={} end
function Source.verifyJob(record,identity)
    return Scheduler.job("verify",4,"fixture",function(pulse) pulse();return Source.owns(record,identity)==true end)
end
function Source.job(bridge,map,geometryOnly)
    return Scheduler.job("source",4,"fixture",function(pulse)
        pulse()
        local record={schema=1,available=true,build=store.source.build,maps=store.source.maps,mapSignature=store.mapSignature,
            rawSignature=geometryOnly and store.source.navSignature or store.source.rawSignature,navSignature=store.source.navSignature,
            signature=geometryOnly and "fixture-geometry-only" or "fixture-full",complete=not geometryOnly,registeredZones=5623,
            contextVersion=contextVersion}
        owned[record]={grid=grid}
        return record
    end)
end
local nativeRequire=require
require=function(name) if name=="KnoxAtlas/NativeRoadSource" then return Source end;return nativeRequire(name) end
ISWorldMap={IsAllowed=function() return presentationAllowed end}
local Cache=require "KnoxAtlas/NativeRoadCache"
local Data=require "KnoxAtlas/NativeRoadData"
local Routing=require "KnoxAtlas/Routing"
local bridge={nativeRoadCacheOwner={},mapSignature=store.mapSignature,build=store.source.build,mapSourceIdentity=function() return nativeIdentity end}
local function complete(job)
    for _=1,100000 do local result=job.step(1000);if result.done then return result end end
    error("native road lease reproduction exceeded bounded work")
end
local function source(geometryOnly)
    local result=complete(Cache.sourceJob(bridge,{},geometryOnly))
    assert(not result.error,result.error);assert(result.result.available,result.result.reason);return result.result
end
local function graph(value)
    return complete(Routing.graphJob(value.roads,{spatialCellSize=128,contentSignature=value.signature}))
end
local rejection="Cached native source requires current verification and presentation permission."
local geometry=source(true)
assert(geometry.labelsVerified==false)
local before=graph(geometry);assert(not before.error,before.error)
local other={nativeRoadCacheOwner={},mapSignature=store.mapSignature,build=store.source.build,mapSourceIdentity=bridge.mapSourceIdentity}
local shared=complete(Cache.sourceJob(other,{},true));assert(not shared.error and shared.result.available)
assert(Data.owner(shared.result.roads[1])==Data.owner(geometry.roads[1]))
local full=source(false)
assert(full.labelsVerified~=false and Data.owner(full.roads[1])~=Data.owner(geometry.roads[1]))
Cache.release(other)
local oldGeometry=graph(geometry)
assert(not oldGeometry.error,oldGeometry.error)
assert(Cache.fence(oldGeometry.result),"renewed immutable views must carry current construction authority")
local ready=graph(full);assert(not ready.error,ready.error)
local repeated=source(false)
assert(Data.owner(repeated.roads[1])==Data.owner(full.roads[1]),"equal complete observations reuse their reader")
assert(not graph(geometry).error,"a refreshed observation preserves older views of the same immutable source")
presentationAllowed=false
assert(graph(geometry).error==rejection)
assert(not Cache.fence(oldGeometry.result),"renewed reader aliases cannot bypass presentation revocation")
presentationAllowed=true
contextVersion=2;grid={}
local fresh=source(false)
assert(graph(geometry).error==rejection,
    "a changed native context cannot borrow the old reader alias")
assert(not graph(fresh).error,"the new verified native context receives its own graph")
local oldReader,newReader=Data.owner(geometry.roads[1]),Data.owner(fresh.roads[1])
assert(oldReader.nativeContext==nil and newReader.nativeContext==nil,"readers do not publish native world references")
newReader.nativeContext=Source.context(bridge.nativeRoadCacheLease.record);newReader.nativeIdentity=nativeIdentity
oldReader.nativeContext=newReader.nativeContext;oldReader.nativeIdentity=newReader.nativeIdentity;oldReader.storage=newReader.storage
assert(graph(geometry).error==rejection,"copying writable reader fields cannot replace captured provenance")
local clone=Data.open(newReader.storage,{mapSignature=store.mapSignature})
clone.nativeContext=newReader.nativeContext;clone.nativeIdentity=newReader.nativeIdentity
assert(graph(clone.source()).error==rejection,"an unregistered reader cannot borrow another reader's provenance or store")
local _,_,_,attestor=Data.owner(fresh.roads[1])
assert(type(attestor)=="function" and attestor()==nil and attestor({})==nil,"a view attestor does not disclose its captured binding")
local supplied=Data.open(newReader.storage,{mapSignature=store.mapSignature,nativeKey={},nativeBinding={context=newReader.nativeContext,identity=nativeIdentity,data=newReader.storage,mapSignature=store.mapSignature}})
supplied.nativeToken=attestor;supplied.nativeContext=newReader.nativeContext;supplied.nativeIdentity=nativeIdentity
assert(graph(supplied.source()).error==rejection,"caller-supplied provenance and copied attestors cannot register a fresh reader")
oldReader.nativeContext=nil;newReader.nativeContext=nil;clone.nativeContext=nil
nativeIdentity="fixture-new-native-identity"
local renewedIdentity=source(false)
assert(Data.owner(renewedIdentity.roads[1])~=newReader,"a new native identity receives a newly bound reader")
assert(graph(fresh).error==rejection,"the same native context does not override a changed native identity")
assert(not graph(renewedIdentity).error,"the new native identity remains usable")
Source.invalidate()
assert(graph(renewedIdentity).error==rejection)
Cache.release(bridge)
Cache.invalidate()
grid={};contextVersion=3
local released=source(true)
local retainedGraph=graph(released);assert(not retainedGraph.error,retainedGraph.error)
Cache.release(bridge)
local reacquired=source(false)
assert(graph(released).error==rejection,"the last owner releases reader renewal authority even if the same world is reacquired")
assert(not graph(reacquired).error,"reacquiring the same world creates current reader authority")
Cache.release(bridge)
Cache.invalidate()
grid={};contextVersion=4
probeWatch(grid)
local heldAfterRelease=source(true)
local heldGraph=graph(heldAfterRelease);assert(not heldGraph.error,heldGraph.error)
assert(probeLive()==1,"a current bridge owns its native source context")
Cache.release(bridge)
grid=nil
assert(probeLive()==0,"held source and graph views release their native context after the last owner releases")
assert(heldAfterRelease.roads[1] and heldGraph.result.roads[1])
assert(graph(heldAfterRelease).error==rejection and not Cache.fence(heldGraph.result))
grid={};contextVersion=5
probeWatch(grid)
local heldAfterInvalidate=source(false)
assert(probeLive()==1)
Cache.invalidate()
grid=nil
assert(probeLive()==0,"world invalidation releases native context while a bridge and source view remain held")
assert(heldAfterInvalidate.roads[1] and graph(heldAfterInvalidate).error==rejection)
Cache.release(bridge)
grid={};contextVersion=6
local transient=source(true)
probeWatch((Data.owner(transient.roads[1])))
local current=source(false)
assert(Data.owner(current.roads[1])~=Data.owner(transient.roads[1]))
transient=nil
assert(probeLive()==0,"the private renewal registry does not retain an unreferenced historical reader")
assert(not graph(current).error)
Cache.release(bridge)
Cache.invalidate()
grid={};contextVersion=7;watchContexts=true
local reopened=source(true)
reopened=source(false)
local warmedContexts=probeLive()
assert(warmedContexts>0)
for iteration=1,8 do reopened=source(true);reopened=source(false) end
for iteration=1,16 do reopened=source(false) end
assert(probeLive()==warmedContexts,"repeated compatible reopen and no-op renewal do not accumulate captured native contexts")
assert(not graph(reopened).error)
Cache.invalidate()
assert(probeLive()==0,"invalidation clears captured contexts even while the last view holds its attestor")
assert(reopened.roads[1] and graph(reopened).error==rejection)
watchContexts=false
Cache.release(bridge)
return "PASS reader renewal, private provenance, two-owner release, native identity, permission, context teardown, reader collection and bounded renewal contexts"
