getGameVersion=function()return '42.22.2'end
ISWorldMap={IsAllowed=function()return true end}
getWorld=function()return {getMetaGrid=function()return nativeGrid end}end
local maps={'Rosewood, KY','Fallas Lake, KY','West Point, KY','Echo Creek, KY','Irvington, KY','Valley Station, KY','Riverside, KY','Brandenburg, KY','Ekron, KY','March Ridge, KY','Muldraugh, KY'}
getLotDirectories=function()return maps end
getActivatedMods=function()return {}end
getStreets=function(data)return data:getStreets()end
getTimestampMs=function()return probeNanos()/1000000 end
local Bridge=require 'KnoxAtlas/Bridge'
local Scheduler=require 'KnoxAtlas/Scheduler'
local Source=require 'KnoxAtlas/NativeRoadSource'
local Verifier=require 'KnoxAtlas/NativeRoadVerifier'
local builtin=require 'KnoxAtlas/BuiltinNativeRoads'
local store=require 'KnoxAtlas/NativeRoadCacheData/Metadata'
local api={getStreetDataCount=function()return 1 end,getStreetDataByIndex=function()return nativeStreetData end}
local map={mapAPI={getStreetsAPI=function()return api end}}
local scheduler=Scheduler.new(function()return probeNanos()/1000000 end)
local function run(job,expectedFailure,steer)
 local result,failure;local ticks,maxCpu,maxWall=0,0,0;local phase,previousCpu;local stageCpu={}
 local cpu,wall=probeCpuNanos(),probeNanos()
 scheduler:submit(job,function(value,err)result=value;failure=err end,function(_,state)
  if state.phase and state.phase~=phase then
   local now=probeCpuNanos();if phase then stageCpu[phase]=(stageCpu[phase] or 0)+(now-previousCpu)/1000000 end;phase,previousCpu=state.phase,now
  end
 end)
 while #scheduler.jobs>0 do
  local before=probeCpuNanos();scheduler:tick(1,1000);local elapsed=(probeCpuNanos()-before)/1000000
  maxCpu=math.max(maxCpu,elapsed);maxWall=math.max(maxWall,scheduler.lastMs);ticks=ticks+1;if steer then steer(job,ticks,scheduler:status())end
  if elapsed>2 then print('VERIFIER_LARGE_SLICE',elapsed,phase)end
 end
 for name,value in pairs(stageCpu) do print('VERIFIER_STAGE_TOTAL_CPU',name,value)end
 print('VERIFIER_JOB',job.key,ticks,(probeCpuNanos()-cpu)/1000000,(probeNanos()-wall)/1000000,maxCpu,maxWall,failure or 'none')
 if expectedFailure then assert(failure and failure:find(expectedFailure,1,true),tostring(failure)) else assert(not failure,failure)end
 return result,failure
end
local bridge=Bridge.new(0)
local record=run(Source.job(bridge,map,false))
assert(record.available and record.complete and record.rawSignature==store.source.rawSignature)
local window=assert(Source.observationWindow(record,bridge:mapSourceIdentity()))
assert(window.clock=='wall_ms' and window.fromMs>0 and window.toMs>=window.fromMs,'Owned native observation interval')
window.fromMs=-1
assert(Source.observationWindow(record,bridge:mapSourceIdentity()).fromMs>0,'Observation interval must be a defensive copy')
local decision=run(Verifier.job(record,bridge:mapSourceIdentity(),store,{}))
assert(decision.sourceCurrency.state=='observation_window' and decision.sourceCurrency.observedBetween.clock=='wall_ms')
assert(decision.state=='verified_snapshot_derivation' and decision.available==false and decision.roads==12214 and decision.nodes==11821 and decision.edges==26070 and decision.candidates==110574)
print('NATIVE_NONPUBLISHING_VERIFIER_STOCK_OK',decision.sourceSignature,decision.roads,decision.nodes,decision.edges,decision.candidates,probeHeapBytes()-probeNativeBaselineHeap)

local Data=require 'KnoxAtlas/NativeRoadData'
local R=require 'KnoxAtlas/Routing'
local Cache=require 'KnoxAtlas/NativeRoadCache'
local Codec=require 'KnoxAtlas/NativeRoadCodec'
local Boundary=require 'KnoxAtlas/JobBoundary'
local function clone(value)local copy={};for key,item in pairs(value)do copy[key]=item end;return copy end
local function graphDigest(graph)
 graph=Cache.exportGraph(graph)
 return probeDigest({nodes=graph.nodes,nodeIds=graph.nodeIds,nodeKeys=graph.nodeKeys,edges=graph.edges,edgeIds=graph.edgeIds,roads=graph.roads,roadsById=graph.roadsById,segments=graph.segments,spatial=graph.spatial,coverage=graph.coverage})
end
local reader=Data.open(store)
local exported=reader.exportGraph()
assert(graphDigest(exported)=='4e8f965aa1ebd0bdc0bc8db21352c78dae54c92348e4f037887dd5d6e8f756e0','Frozen native V4 full-graph oracle')
exported=nil
local reference=probeReferenceRouting()
local selected={reader.roadViews[9],reader.roadViews[45]}
local projected=reader.project(selected,{})
local canonical=run(reference.graphJob({reader.road(9),reader.road(45)},{contentSignature='two-native-road-oracle'}))
assert(#canonical.nodeIds==5 and #canonical.edgeIds==8 and graphDigest(projected)==graphDigest(canonical),'Frozen V4 selected topology and all fields')
projected,canonical,selected=nil,nil,nil
local fake=clone(record)
assert(Source.observationWindow(fake,bridge:mapSourceIdentity())==nil,'Copied record cannot create an observation window')
assert(run(Verifier.job(fake,bridge:mapSourceIdentity(),store,{})).state=='revoked','Copied native record must not create authority')
local job=Verifier.job(record,bridge:mapSourceIdentity(),store,{})
job.step(16);ISWorldMap.IsAllowed=function()return false end
assert(job.step(16).result.state=='revoked','Permission loss must revoke suspended proof')
ISWorldMap.IsAllowed=function()return true end
job=Verifier.job(record,bridge:mapSourceIdentity(),store,{})
job.step(16);Source.release(record)
assert(job.step(16).result.state=='revoked','Release must revoke suspended proof')
record=run(Source.job(bridge,map,false))
job=Verifier.job(record,bridge:mapSourceIdentity(),store,{})
job.step(16);local originalMap=maps[1];maps[1]='unsupported-changed-map'
assert(job.step(16).result.state=='revoked','Map changes must revoke suspended proof');maps[1]=originalMap
job=Verifier.job(record,bridge:mapSourceIdentity(),store,{})
job.step(16);getActivatedMods=function()return {'changed-mod'}end
assert(job.step(16).result.state=='revoked','Mod changes must revoke suspended proof');getActivatedMods=function()return {}end
job=Verifier.job(record,bridge:mapSourceIdentity(),store,{})
job.step(16);getWorld=function()return {getMetaGrid=function()return {}end}end
assert(job.step(16).result.state=='revoked','World identity changes must revoke suspended proof')
getWorld=function()return {getMetaGrid=function()return nativeGrid end}end
job=Verifier.job(record,bridge:mapSourceIdentity(),store,{})
job.step(16);job.cancel();assert(job.step(16).error=='Cancelled','Cancellation must release suspended proof ownership')
local malformed=clone(store);malformed.sections=clone(store.sections);malformed.sections.roads=clone(store.sections.roads);malformed.sections.roads.count=1000000000
run(Verifier.job(record,bridge:mapSourceIdentity(),malformed,{}),'Invalid native cache section directory')
local starts=clone(store);starts.sections=clone(store.sections);starts.sections.numbers=clone(store.sections.numbers);starts.sections.numbers.starts=clone(store.sections.numbers.starts);starts.sections.numbers.starts[2]=true
run(Verifier.job(record,bridge:mapSourceIdentity(),starts,{}),'Invalid native variable start')
local executable=clone(store);executable.execute=function()error('must remain inert')end
run(Verifier.job(record,bridge:mapSourceIdentity(),executable,{}),'Native derivation cannot execute code')
local future=clone(store);future.schema=2
run(Verifier.job(record,bridge:mapSourceIdentity(),future,{}),'Unsupported road columns')
local properties=clone(store);properties.commonProperties=clone(store.commonProperties);properties.commonProperties.highway='motorway'
run(Verifier.job(record,bridge:mapSourceIdentity(),properties,{}),'Native derivation property template mismatch')
local alphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local function word(value)
 local a,b,c=math.floor(value/4096)%64+1,math.floor(value/64)%64+1,value%64+1
 return alphabet:sub(a,a)..alphabet:sub(b,b)..alphabet:sub(c,c)
end
local omitted=clone(store);omitted.sections=clone(store.sections)
local section=clone(store.sections.earlierPairs);section.blocks=clone(section.blocks);omitted.sections.earlierPairs=section
local page=1
while section.starts[page+1] and section.starts[page+1]<=45 do page=page+1 end
local first=section.starts[page];local rows=(section.starts[page+1] or section.count+1)-first
local own=45-first;local block=section.blocks[page];local header=(rows+1)*3
local raw=reader.variable('earlierPairs',45);local removal
local ordinal=Data.scalars(store).ordinal
for offset=1,#raw,6 do if ordinal(raw,offset)==9 then removal=offset;break end end
assert(removal)
local headers={}
for i=0,rows do headers[#headers+1]=word(ordinal(block,i*3+1)-(i>own and 6 or 0))end
local at=header+ordinal(block,own*3+1)+removal
section.blocks[page]=table.concat(headers)..block:sub(header+1,at-1)..block:sub(at+6)
assert(Data.open(omitted).validate().eligible,'Omission must still pass the old positive row validator')
run(Verifier.job(record,bridge:mapSourceIdentity(),omitted,{}),'Native derivation missing or reordered candidate')
assert(reader.variable('earlierPairs',45)==raw,'Sealed stock data must remain unchanged')
print('NATIVE_ADVERSARIAL_CACHE_BOUNDARIES_OK')
local narrow
local zones=nativeGrid:getZones()
for i=0,zones:size()-1 do local zone=zones:get(i);if zone:isRectangle() and zone:getX()==10521 and zone:getY()==9274 and zone:getWidth()==8 and zone:getHeight()==512 then narrow=zone;break end end
assert(narrow,'Actual native width fixture must exist')
local changed=false
run(Verifier.job(record,bridge:mapSourceIdentity(),store,{}),'Native source changed before derivation decision',function(_,_,status)
 local head=status.queued[1]
 if not changed and head and head.phase=='native_derivation_candidates' then narrow:setW(2);changed=true end
end)
assert(changed,'Native width must change while the proof is suspended')
record=run(Source.job(bridge,map,false))
local copiedHeader=clone(store);copiedHeader.source=clone(store.source)
for key in pairs(copiedHeader.source) do if record[key]~=nil then copiedHeader.source[key]=record[key] end end
run(Verifier.job(record,bridge:mapSourceIdentity(),copiedHeader,{}),'Native derivation')
narrow:setW(8);Source.invalidate();reader=nil
print('NATIVE_CHANGED_WIDTH_AND_MIDPROOF_MUTATION_REJECTED')

local nativeClock=getTimestampMs
Source.invalidate();getTimestampMs=nil
record=run(Source.job(bridge,map,false))
assert(Source.observationWindow(record,bridge:mapSourceIdentity()).clock=='unavailable','A missing clock must not receive a fabricated observation interval')
getTimestampMs=nativeClock;Source.invalidate()
print('NATIVE_SNAPSHOT_CONTEXT_FENCES_AND_WINDOW_API_OK')
