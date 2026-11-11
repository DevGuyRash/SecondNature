local JobBoundary=require 'KnoxAtlas/JobBoundary'
local check=JobBoundary.check
local Scheduler=require 'KnoxAtlas/Scheduler'
local Json=require 'KnoxAtlas/Json'
local Source=require 'KnoxAtlas/NativeRoadSource'
local Data=require 'KnoxAtlas/NativeRoadData'
local RoadZones=require 'KnoxAtlas/RoadZones'
local Routing=require 'KnoxAtlas/Routing'
local Verifier={}
local abs,floor,min,max=math.abs,math.floor,math.min,math.max
local EPS=0.000001
local common={clearanceConfidence='unknown',coverage='native_nav_corridor',directionConfidence='unknown',dynamicObstructions='unknown',level='explicit_native_metadata',physicalGrade='unverified',sourceResolution='native_registry_only',vehicleSuitability='unknown',widthConfidence='unknown'}
local function permitted()
    if not ISWorldMap or type(ISWorldMap.IsAllowed)~='function' then return false end
    local ok,value=pcall(ISWorldMap.IsAllowed)
    return ok and value==true
end
local function exact(a,b)return a==b and (a~=0 or 1/a==1/b)end
local function same(a,b,pulse)
    if type(a)~='table' or type(b)~='table' then return exact(a,b) end
    for key,value in pairs(a) do if not same(value,b[key],pulse) then return false end;pulse() end
    for key in pairs(b) do if a[key]==nil then return false end;pulse() end
    return true
end
local function await(job,pulse,budget)
    while true do
        local state=job.step(64,budget())
        check(not state.error,state.error)
        if state.done then return state.result end
        pulse(state);coroutine.yield(state)
    end
end
local function passive(value,pulse)
    local path={};local count=0
    local function visit(own,depth)
        count=count+1;check(count<=65536 and depth<=16,'Native derivation metadata capacity exceeded')
        local kind=type(own)
        if kind=='table' then
            check(Json.isDataTable(own) and not path[own],'Native derivation requires plain acyclic data')
            path[own]=true
            for key,item in pairs(own) do
                check(type(key)=='string' or type(key)=='number' and key==floor(key) and key>=1 and key<=262143,'Invalid native derivation data key')
                visit(item,depth+1);pulse()
            end
            path[own]=nil
        elseif kind=='number' then check(own==own and abs(own)<math.huge,'Invalid native derivation scalar')
        elseif kind=='string' then check(#own<=32768,'Native derivation string capacity exceeded')
        else check(kind=='boolean' or kind=='nil','Native derivation cannot execute code') end
    end
    visit(value,0)
end
local function layout(reader,pulse)
    local sections=reader.storage.sections
    local known={numbers=true,strings=true,points=true,claims=true,claimLists=true,roads=true,nodes=true,edges=true,edgeLists=true,numberLists=true,segmentLists=true,roadLists=true,spatial=true,roadSpatial=true,nodeKeys=true,extraCuts=true,cutPatterns=true,earlierPairs=true,roadOrder=true}
    for kind,section in pairs(sections) do
        check(known[kind],'Unknown native cache section')
        if section.width>0 then
            for page,block in ipairs(section.blocks) do
                local rows=min(64,section.count-(page-1)*64)
                check(#block==rows*section.width,'Invalid native fixed page length')
                check(not block:find('[^A-Za-z0-9+/]'),'Invalid native fixed ordinal');pulse()
            end
        else
            if section.count>0 then check(section.starts[1]==1,'Invalid first native variable row') end
            for page,block in ipairs(section.blocks) do
                local first,nextStart=section.starts[page],section.starts[page+1]
                check(type(first)=='number' and first%1==0 and first>=1 and first<=section.count,'Invalid native variable start')
                check(nextStart==nil or type(nextStart)=='number' and nextStart%1==0 and nextStart>first and nextStart<=section.count,'Invalid native variable start')
                local rows=(nextStart or section.count+1)-first
                check(rows>=1 and rows<=64 and #block>=(rows+1)*3,'Invalid native variable page')
                local previous=0
                for row=0,rows do
                    local offset=reader.ordinal(block,row*3+1)
                    check(offset>=previous and offset<=#block-(rows+1)*3 and (row~=0 or offset==0),'Invalid native variable offset')
                    previous=offset;pulse()
                end
                check(previous==#block-(rows+1)*3,'Invalid native variable tail')
            end
        end
        pulse()
    end
    check(sections.roads.count>0 and sections.nodes.count>0 and sections.edges.count>0,'Empty native derivation')
    check(sections.earlierPairs.count==sections.roads.count and sections.roadOrder.count==sections.roads.count and sections.nodeKeys.count==sections.nodes.count,'Incomplete native derivation directory')
end
local function sourceProof(reader,zones,streets,record,pulse)
    local store=reader.storage
    local column,number,text,point,variable,ordinal=reader.column,reader.number,reader.text,reader.point,reader.variable,reader.ordinal
    check(store.mapSignature==record.mapSignature and store.cellSize==128 and store.roadSpatialCellSize==1024,'Native derivation frame or grid mismatch')
    check(same(store.commonProperties,common,pulse),'Native derivation property template mismatch')
    local rows,signatureBytes=0,0
    local function samePoint(id,expected,key)
        local actual=point(id)
        check(exact(actual.x,expected.x) and exact(actual.y,expected.y) and exact(actual.z,expected.z),'Native derivation point mismatch')
        if key then check(text(column('points',id,4))==key,'Native derivation point key mismatch') end
    end
    local derived=RoadZones.build(zones,streets,record.mapSignature,pulse,{road=function(index,road)
        rows=rows+1
        check(index<=store.sections.roads.count and text(column('roads',index,1))==road.id,'Native derivation source order mismatch')
        samePoint(column('roads',index,2),road.points[1]);samePoint(column('roads',index,3),road.points[2])
        check(exact(number(column('roads',index,4)),road.z),'Native derivation source floor mismatch')
        local properties=road.properties
        check(text(column('roads',index,5))==properties.connector and text(column('roads',index,6))==properties.nativeZoneId and text(column('roads',index,7))==properties.nativeShape and text(column('roads',index,8))==properties.nativeName,'Native derivation source property mismatch')
        local width=column('roads',index,9)
        check(properties.nativeCorridorWidth==nil and width==0 or width~=0 and exact(number(width),properties.nativeCorridorWidth),'Native derivation corridor width mismatch')
        check(text(column('roads',index,11))==road.name,'Native derivation street label mismatch')
        local claims=variable('claimLists',column('roads',index,10))
        check(#claims==#properties.provenance*3,'Native derivation provenance count mismatch')
        local bytes=#road.id+1+#tostring(road.name)+1
        for i,claim in ipairs(properties.provenance) do
            local own=ordinal(claims,(i-1)*3+1)
            check(text(column('claims',own,1))==claim.zoneId and text(column('claims',own,2))==claim.shape and text(column('claims',own,3))==claim.nativeName and text(column('claims',own,4))==claim.originalName and exact(number(column('claims',own,5)),claim.z),'Native derivation provenance mismatch')
            bytes=bytes+#claim.zoneId+1+#tostring(claim.nativeName)+1+#tostring(claim.originalName);pulse()
        end
        signatureBytes=signatureBytes+bytes+max(0,#properties.provenance-1)
        pulse({phase='native_derivation_source',processed=index,total=store.sections.roads.count,progress=index/store.sections.roads.count})
    end})
    check(rows==store.sections.roads.count and derived.signature==store.sourceSignature,'Native derivation source completeness or signature mismatch')
    check(same(derived.unlabelledSuffix,store.unlabelledSuffix,pulse),'Native derivation geometry signature mismatch')
    local coverage=derived.coverage
    coverage.registeredZones=record.registeredZones;coverage.registryAvailable=true;coverage.namedStreets=#streets
    coverage.lineage='Registered Nav zones from the active native metagrid. In 42.22.2 native street registration creates floor-zero Nav footprints; physical crossing grade remains unverified.'
    check(same(coverage,store.sourceCoverage,pulse),'Native derivation source coverage mismatch')
    local function multiply(a,b,modulus)
        return ((a*(b%65536))%modulus+((a*floor(b/65536))%modulus)*65536)%modulus
    end
    local function power(base,exponent,modulus)
        local result=1
        while exponent>0 do if exponent%2==1 then result=multiply(result,base,modulus) end;base=multiply(base,base,modulus);exponent=floor(exponent/2);pulse() end
        return result
    end
    local suffix=store.sourceSuffix
    local length=signatureBytes+max(0,rows-1)
    check(type(suffix)=='table' and suffix.length==length and suffix.power1==power(33,length,4294967296) and suffix.power2==power(65599,length,2147483647),'Native derivation source suffix mismatch')
    check(type(suffix.tail1)=='number' and suffix.tail1%1==0 and suffix.tail1>=0 and suffix.tail1<4294967296 and type(suffix.tail2)=='number' and suffix.tail2%1==0 and suffix.tail2>=0 and suffix.tail2<2147483647,'Invalid native source suffix scalar')
    local first,second=5381,7
    local prefix=record.mapSignature..'|'
    for i=1,#prefix do first=(first*33+prefix:byte(i))%4294967296;second=(second*65599+prefix:byte(i))%2147483647 end
    first=(multiply(first,suffix.power1,4294967296)+suffix.tail1)%4294967296
    second=(multiply(second,suffix.power2,2147483647)+suffix.tail2)%2147483647
    check(string.format('%08x%08x',first,second)==derived.signature,'Native derivation source suffix binding mismatch')
    return samePoint,derived.signature
end
local function topologyProof(reader,settings,samePoint,pulse)
    local store=reader.storage
    local column,number,text,point,variable,ordinal=reader.column,reader.number,reader.text,reader.point,reader.variable,reader.ordinal
    check((settings.spatialCellSize or 128)==128,'Unsupported native derivation spatial size')
    local count=store.sections.roads.count
    check(count<=min(250000,settings.maxSegments or 250000),'Road segment limit exceeded')
    check(exact(number(store.zeroNumber),0) and exact(number(store.oneNumber),1),'Native derivation endpoint constants mismatch')
    local segments,buckets={},{}
    local pairsCount,cellCount=0,0
    for i=1,count do
        local a,b=point(column('roads',i,2)),point(column('roads',i,3))
        local length=math.sqrt((b.x-a.x)^2+(b.y-a.y)^2)
        check(length>EPS and exact(number(column('roads',i,14)),0+length),'Native derivation source length mismatch')
        segments[i]={a=a,b=b,length=length,splits={0,1}}
        pulse()
    end
    local usedCuts,usedPatterns={},{}
    local function sample(segment,t)
        return Routing.nativeSample(segment.a,segment.b,t,0,segment.length)
    end
    local function tokenValue(token,expected,segment)
        if expected==nil then check(token==0,'Unexpected native derivation split');return end
        if expected==0 then check(token==1,'Native derivation zero split mismatch')
        elseif expected==1 then check(token==2,'Native derivation unit split mismatch')
        else
            check(token>=3 and token-2<=store.sections.extraCuts.count,'Native derivation split outside bounds')
            local own=token-2;usedCuts[own]=true
            check(exact(number(column('extraCuts',own,1)),expected),'Native derivation split parameter mismatch')
            local p,s,key=sample(segment,expected)
            samePoint(column('extraCuts',own,2),p,key)
            check(exact(number(column('extraCuts',own,3)),s),'Native derivation split position mismatch')
        end
        check(#segment.splits<256,'Dense native split row requires bounded canonical sorting')
        segment.splits[#segment.splits+1]=expected
    end
    for i,segment in ipairs(segments) do
        local a,b=segment.a,segment.b
        local packed=variable('earlierPairs',i);check(#packed%6==0,'Invalid native derivation pair row')
        local offset=1;local visited={}
        for x=floor(min(a.x,b.x)/128),floor(max(a.x,b.x)/128) do
            for y=floor(min(a.y,b.y)/128),floor(max(a.y,b.y)/128) do
                cellCount=cellCount+1;check(cellCount<=(settings.maxSpatialCells or 2000000),'Spatial cell work limit exceeded')
                local key=tostring(x)..','..tostring(y);local bucket=buckets[key] or {};buckets[key]=bucket
                for _,earlier in ipairs(bucket) do
                    if not visited[earlier] then
                        visited[earlier]=true;pairsCount=pairsCount+1
                        check(pairsCount<=(settings.maxIntersectionCandidates or 3000000),'Indexed intersection candidate limit exceeded')
                        check(offset<=#packed and ordinal(packed,offset)==earlier,'Native derivation missing or reordered candidate')
                        local pattern=ordinal(packed,offset+3);offset=offset+6
                        check(pattern<=store.sections.cutPatterns.count,'Native derivation pattern outside bounds')
                        local other=segments[earlier]
                        local t,u,t2,u2=Routing.nativeIntersection(a,b,other.a,other.b)
                        local allowed=t~=nil and a.z==other.a.z
                        check((pattern==0)==not allowed,'Native derivation pattern presence mismatch')
                        if pattern~=0 then usedPatterns[pattern]=true end
                        tokenValue(pattern==0 and 0 or column('cutPatterns',pattern,1),allowed and t or nil,segment)
                        tokenValue(pattern==0 and 0 or column('cutPatterns',pattern,2),allowed and u or nil,other)
                        tokenValue(pattern==0 and 0 or column('cutPatterns',pattern,3),allowed and t2 or nil,segment)
                        tokenValue(pattern==0 and 0 or column('cutPatterns',pattern,4),allowed and u2 or nil,other)
                    end
                    pulse()
                end
                bucket[#bucket+1]=i;pulse()
            end
        end
        check(offset==#packed+1,'Native derivation extra candidate')
        pulse({phase='native_derivation_candidates',processed=i,total=count,progress=i/count})
    end
    for i=1,store.sections.extraCuts.count do check(usedCuts[i],'Unused native derivation cut');pulse() end
    for i=1,store.sections.cutPatterns.count do check(usedPatterns[i],'Unused native derivation pattern');pulse() end
    local nodeKeys,nodes={},{}
    local edgeCount=0
    local function node(p,key)
        local found=nodeKeys[key]
        if found then return found end
        found=#nodes+1;check(found<=store.sections.nodes.count,'Native derivation omitted node')
        samePoint(column('nodes',found,1),p,key)
        local out=variable('edgeLists',column('nodes',found,2));local incoming=variable('edgeLists',column('nodes',found,3))
        check(#out%3==0 and #incoming%3==0,'Invalid native derivation adjacency row')
        nodes[found]={out=out,incoming=incoming,outAt=1,inAt=1};nodeKeys[key]=found
        return found
    end
    local function edge(from,to,road,a,b,s0,s1)
        if abs(s1-s0)<EPS then return end
        edgeCount=edgeCount+1;check(edgeCount<=store.sections.edges.count,'Native derivation omitted edge')
        check(column('edges',edgeCount,1)==from and column('edges',edgeCount,2)==to and column('edges',edgeCount,3)==road,'Native derivation edge order or membership mismatch')
        samePoint(column('edges',edgeCount,4),a);samePoint(column('edges',edgeCount,5),b)
        check(exact(number(column('edges',edgeCount,6)),s0) and exact(number(column('edges',edgeCount,7)),s1) and exact(number(column('edges',edgeCount,8)),math.sqrt((b.x-a.x)^2+(b.y-a.y)^2)),'Native derivation edge metric mismatch')
        local first,last=nodes[from],nodes[to]
        check(first.outAt<=#first.out and ordinal(first.out,first.outAt)==edgeCount and last.inAt<=#last.incoming and ordinal(last.incoming,last.inAt)==edgeCount,'Native derivation adjacency order mismatch')
        first.outAt=first.outAt+3;last.inAt=last.inAt+3;pulse()
    end
    for i,segment in ipairs(segments) do
        table.sort(segment.splits)
        local raw=variable('numberLists',column('roads',i,15))
        check(#raw==#segment.splits*3,'Native derivation raw split count mismatch')
        local unique,last={},nil
        for j,t in ipairs(segment.splits) do
            check(exact(number(ordinal(raw,(j-1)*3+1)),t),'Native derivation raw split order mismatch')
            if last==nil or abs(t-last)>EPS then unique[#unique+1]=t;last=t end
            pulse()
        end
        local first=edgeCount+1;local previous,previousPoint,previousS
        for _,t in ipairs(unique) do
            local p,s,key=sample(segment,t);local current=node(p,key)
            if previous then edge(previous,current,i,previousPoint,p,previousS,s);edge(current,previous,i,p,previousPoint,s,previousS) end
            previous,previousPoint,previousS=current,p,s;pulse()
        end
        check(column('roads',i,12)==first and column('roads',i,13)==edgeCount-first+1,'Native derivation source edge range mismatch')
        for _,entry in ipairs({{0,16},{1,17}}) do local p,_,key=sample(segment,entry[1]);samePoint(column('roads',i,entry[2]),p,key) end
        segment.splits=nil
        pulse({phase='native_derivation_topology',processed=i,total=count,progress=i/count})
    end
    check(#nodes==store.sections.nodes.count and edgeCount==store.sections.edges.count,'Native derivation extra topology')
    for _,value in ipairs(nodes) do check(value.outAt==#value.out+1 and value.inAt==#value.incoming+1,'Native derivation extra adjacency');pulse() end
    local previousKey
    for i=1,store.sections.nodeKeys.count do
        local key=text(column('nodeKeys',i,1));local own=column('nodeKeys',i,2)
        check(type(key)=='string' and (not previousKey or previousKey<key) and nodeKeys[key]==own,'Native derivation node key index mismatch')
        previousKey=key;pulse()
    end
    local priorId;local ordered={}
    for i=1,count do
        local own=column('roadOrder',i,1);local id=text(column('roads',own,1))
        check(not ordered[own] and (not priorId or priorId<id),'Native derivation source lookup mismatch')
        ordered[own]=true;priorId=id;pulse()
    end
    local function spatial(kind,listKind,expected)
        local previous;local visits=0;local rows=0
        for _ in pairs(expected) do rows=rows+1;pulse() end
        check(rows==store.sections[kind].count,'Native derivation spatial coverage mismatch')
        for i=1,rows do
            local key=text(column(kind,i,1));local ids=expected[key]
            check(type(key)=='string' and (not previous or previous<key) and ids,'Native derivation spatial key mismatch')
            local raw=variable(listKind,column(kind,i,2))
            check(#raw==#ids*3,'Native derivation spatial membership count mismatch')
            for j,id in ipairs(ids) do check(ordinal(raw,(j-1)*3+1)==id,'Native derivation spatial membership order mismatch');visits=visits+1;pulse() end
            previous=key;pulse()
        end
        return visits
    end
    check(spatial('spatial','segmentLists',buckets)==cellCount,'Native derivation spatial visit mismatch')
    buckets={}
    for i,segment in ipairs(segments) do
        local a,b=segment.a,segment.b
        for x=floor(min(a.x,b.x)/1024),floor(max(a.x,b.x)/1024) do for y=floor(min(a.y,b.y)/1024),floor(max(a.y,b.y)/1024) do
            local key=tostring(x)..','..tostring(y);local bucket=buckets[key] or {};buckets[key]=bucket;bucket[#bucket+1]=i;pulse()
        end end
    end
    check(spatial('roadSpatial','roadLists',buckets)==store.roadSpatialEntries,'Native derivation source spatial visit mismatch')
    local coverage={roads=count,segments=count,nodes=#nodes,directedEdges=edgeCount,grade='known_levels_only',drivability='street geometry is not certified drivable coverage',unknownCrossings=0,indexedCandidatePairs=pairsCount,indexedCellVisits=cellCount}
    check(same(coverage,store.graphCoverage,pulse),'Native derivation graph coverage mismatch')
    return coverage
end
function Verifier.job(record,identity,value,settings)
    settings=settings or {}
    settings={spatialCellSize=settings.spatialCellSize,maxSegments=settings.maxSegments,maxSpatialCells=settings.maxSpatialCells,maxIntersectionCandidates=settings.maxIntersectionCandidates,inferCrossings=settings.inferCrossings}
    local inner=Scheduler.job('native-road-derivation',4,record and record.signature,function(pulse,budget)
        if not permitted() or not Source.owns(record,identity) or record.complete~=true then return {state='unavailable',available=false,reason='Current complete native source required.'} end
        check(await(Source.verifyJob(record,identity),pulse,budget),'Native source changed before derivation')
        passive(value,pulse)
        for _,limit in ipairs({{'maxSegments',250000},{'maxSpatialCells',2000000},{'maxIntersectionCandidates',3000000}}) do
            local own=settings[limit[1]]
            check(own==nil or type(own)=='number' and own%1==0 and own>=0 and own<=limit[2],'Native derivation work limit outside bounds')
        end
        local reader=Data.scalars(value,{mapSignature=record.mapSignature,numberCache=32768,pulse=pulse})
        layout(reader,pulse)
        local native=check(value.source,'Native source header missing')
        for _,key in ipairs({'schema','format','rawSignature','navSignature','build','maps','nav','rectangles','polygons','polylines','unsupported','streets','datasets','pointValues'}) do check(same(native[key],record[key],pulse),'Native source header mismatch');pulse() end
        local zones,streets=Source.derivationFacts(record,identity,pulse)
        local samePoint,signature=sourceProof(reader,zones,streets,record,pulse)
        zones,streets=nil,nil
        local coverage=topologyProof(reader,settings,samePoint,pulse)
        check(await(Source.verifyJob(record,identity),pulse,budget) and Source.owns(record,identity),'Native source changed before derivation decision')
        local observedBetween=check(Source.observationWindow(record,identity),'Native source authority changed before snapshot decision')
        reader.clear()
        return {state='verified_snapshot_derivation',available=false,sourceSignature=signature,roads=coverage.roads,nodes=coverage.nodes,edges=coverage.directedEdges,candidates=coverage.indexedCandidatePairs,sourceCurrency={state='observation_window',observedBetween=observedBetween},admission='disabled_pending_runtime_and_memory_qualification'}
    end)
    local finished
    return {key=inner.key,priority=inner.priority,signature=inner.signature,
        cancel=function()
            if inner then inner.cancel();inner=nil end
            finished={done=true,error='Cancelled'}
        end,
        step=function(maxOps,budget)
            if finished then return finished end
            if not permitted() or not Source.owns(record,identity) then
                inner=nil;finished={done=true,result={state='revoked',available=false,reason='Native source authority was revoked.'}}
                return finished
            end
            local result=inner.step(maxOps,budget)
            if result.done then inner=nil;finished=result end
            return result
        end}
end
return Verifier
