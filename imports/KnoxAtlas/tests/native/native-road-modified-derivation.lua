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
local Data=require 'KnoxAtlas/NativeRoadData'
local R=require 'KnoxAtlas/Routing'
local Cache=require 'KnoxAtlas/NativeRoadCache'
local Codec=require 'KnoxAtlas/NativeRoadCodec'
local zones=nativeGrid:getZones();local changed=false;local modifiedZone
for i=0,zones:size()-1 do local zone=zones:get(i);if zone:isRectangle() and zone:getX()==10521 and zone:getY()==9274 and zone:getWidth()==8 and zone:getHeight()==512 then zone:setW(10);modifiedZone=zone;changed=true;break end end
assert(changed,'Actual native width mutation must run')
local function digest(graph)
 graph=Cache.exportGraph(graph)
 return probeDigest({nodes=graph.nodes,nodeIds=graph.nodeIds,nodeKeys=graph.nodeKeys,edges=graph.edges,edgeIds=graph.edgeIds,roads=graph.roads,roadsById=graph.roadsById,segments=graph.segments,spatial=graph.spatial,coverage=graph.coverage})
end
local cacheValue
local publicStore={loadPublicGraphJob=function()
 return Scheduler.job('load-derived-probe',4,'isolated',function()return {value=cacheValue,status={readOnly=false}}end)
end,saveJob=function(_,scope,value)
 assert(scope=='public_graph')
 return Scheduler.job('save-derived-probe',5,'isolated',function()cacheValue=value;return {state='saved'}end)
end}
local measurements={}
local repetitions=probeRepetitions or 5
assert(repetitions==1 or repetitions==5)
for iteration=1,repetitions do
 Cache.invalidate()
 local bridge=Bridge.new(0);bridge:configureRoadCache(publicStore,scheduler)
 local wall,cpu=probeNanos(),probeCpuNanos()
 local source=run(bridge:mapJob(map))
 assert(source.signature~='0808429f277cfe10','Modified native source must not reuse stock data')
 local graph=run(R.graphJob(source.roads,{contentSignature=source.signature,inferCrossings=false,maxSegments=100000}))
 local rebuildCpu=(probeCpuNanos()-cpu)/1000000;local rebuildWall=(probeNanos()-wall)/1000000
 bridge:submitRoadCacheJobs(scheduler)
 while #scheduler.jobs>0 do scheduler:tick(1,1000)end
 assert(cacheValue and Cache.lastWrite and Cache.lastWrite.state=='saved','Actual compact compiler must automatically produce local data')
 if iteration==1 then
  local record=run(Source.job(bridge,map,false))
  local expectedSource=run(Scheduler.job('frozen-v4-native-source',4,record.signature,function(pulse)
   local nav,streets=Source.derivationFacts(record,bridge:mapSourceIdentity(),pulse)
   return probeReferenceSource().build(nav,streets,record.mapSignature,pulse)
  end))
  local coverage=expectedSource.coverage
  coverage.registeredZones=record.registeredZones;coverage.registryAvailable=true;coverage.namedStreets=record.streets
  coverage.lineage='Registered Nav zones from the active native metagrid. In 42.22.2 native street registration creates floor-zero Nav footprints; physical crossing grade remains unverified.'
  local function sourceDigest(value)return probeDigest({roads=value.roads,roadsById=value.roadsById,spatial=value.spatial,signature=value.signature,coverage=value.coverage})end
  assert(sourceDigest(Cache.exportSource(source))==sourceDigest(expectedSource),'Every modified source field must match frozen V4')
  local expectedGraph=run(probeReferenceRouting().graphJob(expectedSource.roads,{inferCrossings=false,maxSegments=100000}))
  assert(digest(graph)==digest(expectedGraph),'Every modified graph field must match frozen V4')
  print('NATIVE_MODIFIED_FULL_FROZEN_V4_SOURCE_GRAPH_OK',digest(graph),#graph.nodeIds,#graph.edgeIds)
  expectedGraph,expectedSource=nil,nil
  local plan=assert(R.newPlan({{target={x=10526,y=9380,z=0}}},{mode='fixed',point={x=10526,y=9300,z=0}},{maxSnapDistance=0.01,alternativeCount=0}))
  local route=run(R.calculateJob(graph,plan,{}))
  assert(route.feasible and math.abs(route.distanceTiles-80)<0.000001,'Independent native 80-tile route oracle')
 end
 local expectedSignature=source.signature
 R.releaseGraph(graph);bridge:releaseRoadCache();source,graph=nil,nil;Cache.invalidate()
 local chunks=run(Codec.encodeJob(cacheValue))
 local decoded=run(Codec.decodeJob(chunks));chunks=nil
 assert(decoded.value and not decoded.readOnly,'Modified cache must survive its passive data-only codec')
 cacheValue=decoded.value;decoded=nil
 bridge=Bridge.new(0)
 local record=run(Source.job(bridge,map,false))
 wall,cpu=probeNanos(),probeCpuNanos()
 local decision=run(Verifier.job(record,bridge:mapSourceIdentity(),cacheValue,{}))
 local proofCpu=(probeCpuNanos()-cpu)/1000000;local proofWall=(probeNanos()-wall)/1000000
 assert(decision.state=='verified_snapshot_derivation' and decision.available==false and decision.sourceSignature==expectedSignature,'Current modified-native passive derivation proof must succeed without admission')
 measurements[#measurements+1]={rebuildCpu,proofCpu,rebuildWall,proofWall}
 print('NATIVE_MODIFIED_REBUILD_PROOF_PAIR',iteration,rebuildCpu,proofCpu,rebuildWall,proofWall,decision.roads,decision.nodes,decision.edges,decision.candidates)
 print('NATIVE_MODIFIED_PROOF_RETAINED_DIAGNOSTIC_BYTES',probeHeapBytes()-probeNativeBaselineHeap)
 Source.release(record)
end
local function summary(column)
 local values={};for _,row in ipairs(measurements)do values[#values+1]=row[column]end;table.sort(values)
 return values[(#values+1)/2],values[1],values[#values]
end
local rebuildMedian,rebuildLow,rebuildHigh=summary(1)
local proofMedian,proofLow,proofHigh=summary(2)
print('NATIVE_MODIFIED_REBUILD_CPU_DIAGNOSTIC_MS',#measurements,rebuildMedian,rebuildLow,rebuildHigh)
print('NATIVE_MODIFIED_PROOF_CPU_DIAGNOSTIC_MS',#measurements,proofMedian,proofLow,proofHigh)
print('NATIVE_MODIFIED_PASSIVE_DERIVATION_UNIT_OK','ADMISSION_DISABLED','ACTUAL_GAME_LATENCY_UNQUALIFIED','WHOLE_PRODUCT_MEMORY_UNQUALIFIED')

modifiedZone:setW(8);Cache.invalidate();cacheValue=nil
