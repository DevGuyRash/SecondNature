local RoadZones=require 'KnoxAtlas/RoadZones'
local Scheduler=require 'KnoxAtlas/Scheduler'
local reference=probeReferenceSource()
local function copy(value)
 if type(value)~='table'then return value end
 local result={};for key,item in pairs(value)do result[key]=copy(item)end;return result
end
local function run(work)
 local job=Scheduler.job('source-event-oracle',4,'frozen-v4',work)
 while true do local state=job.step(1000);assert(not state.error,state.error);if state.done then return state.result end end
end
local function plain(road)
 local p=road.properties
 return {id=road.id,points=road.points,z=road.z,name=road.name,connector=p.connector,nativeZoneId=p.nativeZoneId,nativeShape=p.nativeShape,nativeName=p.nativeName,nativeCorridorWidth=p.nativeCorridorWidth,provenance=p.provenance,nameEvidence=p.nameEvidence}
end
local rectangle={kind='rectangle',x=0,y=0,z=0,width=8,height=100,name='first',originalName='native first'}
local zones={rectangle,{kind='rectangle',x=0,y=0,z=0,width=8,height=100,name='duplicate',originalName='native duplicate'},
 {kind='rectangle',x=0,y=90,z=0,width=30,height=8,name='overlap',originalName='native overlap'},
 {kind='rectangle',x=0,y=0,z=2,width=8,height=100,name='upper',originalName='native upper'},
 {kind='polygon',z=0,points={{x=50,y=0},{x=90,y=0},{x=90,y=10},{x=60,y=10},{x=60,y=40},{x=50,y=40}},name='concave',originalName='native concave'},
 {kind='polygon',z=0,points={{x=100,y=0},{x=120,y=20},{x=100,y=20},{x=120,y=0}},name='crossed',originalName='native crossed'},
 {kind='polyline',z=0,points={{x=4,y=50},{x=4,y=120},{x=40,y=120}},hasFootprint=true,name='line',originalName='native line'},
 {kind='polyline',z=0,points={{x=200,y=0},{x=200,y=50}},hasFootprint=false,name='unknown',originalName='native unknown'},
 {kind='rectangle',x=200,y=0,z=0,width=0,height=50,name='invalid',originalName='native invalid'}}
local street={id='s1',name='Main Street',nativeNavWidth=8,points={{x=4,y=0},{x=4,y=150}}}
for _,streets in ipairs({{}, {street}, {street,{id='s2',name='Conflicting Street',nativeNavWidth=8,points={{x=4,y=0},{x=4,y=150}}}}})do
 local expected=run(function(pulse)return reference.build(copy(zones),copy(streets),'native-fixture',pulse)end)
 local regular=run(function(pulse)return RoadZones.build(copy(zones),copy(streets),'native-fixture',pulse)end)
 local function canonical(value)return {roads=value.roads,roadsById=value.roadsById,spatial=value.spatial,signature=value.signature,coverage=value.coverage}end
 assert(probeDigest(canonical(regular))==probeDigest(canonical(expected)),'Default source generation must preserve every frozen V4 field')
 local observed={}
 local actual=run(function(pulse)return RoadZones.build(copy(zones),copy(streets),'native-fixture',pulse,{road=function(index,road)observed[index]=copy(plain(road))end})end)
 assert(actual.roads==nil and actual.roadsById==nil and actual.spatial==nil,'Scalar source comparison must not publish rich source data')
 assert(#observed==#expected.roads and actual.signature==expected.signature and probeDigest(actual.coverage)==probeDigest(expected.coverage),'Scalar source sequence and coverage must match frozen V4')
 for i,road in ipairs(expected.roads)do assert(probeDigest(observed[i])==probeDigest(plain(road)),'Every scalar source property and provenance row must match frozen V4')end
 assert(actual.coverage.duplicates==1 and actual.coverage.polygons==1 and actual.coverage.invalid==3 and actual.coverage.polylines==1,'Independent fixture source-shape counts')
 print('NATIVE_FROZEN_SOURCE_EVENT_ORACLE_OK',#streets,#observed,actual.coverage.duplicates,actual.coverage.invalid)
end
