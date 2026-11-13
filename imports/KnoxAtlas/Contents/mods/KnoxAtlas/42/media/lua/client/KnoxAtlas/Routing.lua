local JobBoundary=require "KnoxAtlas/JobBoundary"
local Json=require "KnoxAtlas/Json"
local Text=require "KnoxAtlas/Text"
local NativeRoadCache=require "KnoxAtlas/NativeRoadCache"
local GeometryVersions=require "KnoxAtlas/GeometryVersions"
local Numbers=require "KnoxAtlas/Numbers"
local Routing = {}
local abs, sqrt, floor, min, max = math.abs, math.sqrt, math.floor, math.min, math.max
local huge, EPS = math.huge, 0.000001
local distanceSnapshotKey={}
local nativeCompilerKey={}
local distanceSnapshots={}
local function retainDistanceSnapshot(graph,snapshot)
    table.insert(distanceSnapshots,1,{graph=graph,nodes=graph.nodes,edges=graph.edges,roads=graph.roads,
        segments=graph.segments,spatial=graph.spatial,signature=graph.signature,snapshot=snapshot})
    if #distanceSnapshots>4 then table.remove(distanceSnapshots) end
end
local function retainedDistanceSnapshot(graph)
    for index,entry in ipairs(distanceSnapshots) do
        if entry.graph==graph and entry.nodes==graph.nodes and entry.edges==graph.edges and entry.roads==graph.roads
            and entry.segments==graph.segments and entry.spatial==graph.spatial and entry.signature==graph.signature then
            table.remove(distanceSnapshots,index); table.insert(distanceSnapshots,1,entry)
            return entry.snapshot
        end
    end
end

function Routing.releaseGraph(graph)
    local removed=NativeRoadCache.releaseGraph(graph)
    for index=#distanceSnapshots,1,-1 do
        if distanceSnapshots[index].graph==graph then table.remove(distanceSnapshots,index); removed=true end
    end
    return removed
end
function Routing.canReuseGraph(graph)
    return type(graph)=="table" and type(graph.signature)=="string" and NativeRoadCache.fence(graph)
end
local function finite(n) return type(n) == 'number' and n == n and n ~= huge and n ~= -huge end
local function copy(value, seen)
    if type(value) ~= 'table' then return value end
    value=NativeRoadCache.unwrap(value)
    seen = seen or {}
    if seen[value] then return seen[value] end
    local out = {}; seen[value] = out
    for k,v in pairs(value) do if coroutine.running() then coroutine.yield() end; out[copy(k,seen)] = copy(v,seen) end
    return out
end
local function signature(value)
    local hash,length,seen=7,0,{}
    local function emit(text)
        for i=1,#text do
            hash=(hash*65599+text:byte(i))%2147483647; length=length+1
            if length%512==0 and coroutine.running() then coroutine.yield() end
        end
    end
    local visit
    visit=function(v)
        local kind=type(v)
        if kind=='nil' then emit('n')
        elseif kind=='number' then
            if not finite(v) then emit(v~=v and 'nan' or v==huge and '+inf' or '-inf')
            else
                local text,failure=Numbers.text(v)
                if not text then JobBoundary.fail(failure) end
                emit(text)
            end
        elseif kind=='boolean' then emit(v and 't' or 'f')
        elseif kind=='string' then emit(tostring(#v)..':'..v)
        elseif kind=='table' then
            if seen[v] then emit('cycle'); return end
            seen[v]=true; emit('{')
            local count=#v
            for i=1,count do visit(i); visit(v[i]) end
            local keys={}
            for k in pairs(v) do
                if type(k)~='number' or k<1 or k>count or k~=floor(k) then keys[#keys+1]=k end
                if coroutine.running() then coroutine.yield() end
            end
            table.sort(keys,function(a,b) return type(a)..tostring(a)<type(b)..tostring(b) end)
            for _,k in ipairs(keys) do visit(k); visit(v[k]) end
            emit('}'); seen[v]=nil
        else emit('?') end
    end
    emit('number-text-v2;'); visit(value); return tostring(hash)..'-'..length
end
local function point(p) return type(p)=='table' and finite(p.x) and finite(p.y) and (p.z==nil or finite(p.z) and p.z==floor(p.z)) end
local function distance(a,b) return sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function lerp(a,b,t)
    return {x=a.x+(b.x-a.x)*t,y=a.y+(b.y-a.y)*t,z=t<=EPS and a.z or t>=1-EPS and b.z or a.z==b.z and a.z or nil,mapId=a.mapId or b.mapId}
end
local function project(p,a,b)
    local dx,dy=b.x-a.x,b.y-a.y; local den=dx*dx+dy*dy
    local t=den>0 and max(0,min(1,((p.x-a.x)*dx+(p.y-a.y)*dy)/den)) or 0
    local q=lerp(a,b,t); return t,distance(p,q),q
end
local function work(progress) coroutine.yield(progress) end
local function checkpoint() if coroutine.running() then work() end end
local function job(key,priority,sig,fn,onCancel,fence)
    local cancelled, result, failure, done, ticks=false,nil,nil,false,0
    local report
    local limit
    local co=JobBoundary.create(function()return fn(function()return limit end)end)
    local out={key=key,priority=priority,signature=sig}
    function out.cancel() cancelled=true end
    function out.step(maxOps,frameBudget)
        limit=frameBudget
        if done then return {done=true,progress=1,result=result,error=failure} end
        if cancelled then done=true; if onCancel then result=onCancel() else failure='cancelled' end; return {done=true,progress=1,result=result,error=failure} end
        if fence then local denied=fence();if denied then done=true;result=denied;return {done=true,progress=1,result=result} end end
        local requested=tonumber(maxOps); local budget=finite(requested) and min(100000,max(1,floor(requested))) or 1000
        for _=1,budget do
            local ok,value=JobBoundary.resume(co)
            ticks=ticks+1
            if not ok then done=true; failure=tostring(value); break end
            if coroutine.status(co)=='dead' then done=true; result=value; break end
            if type(value)=='table' then report=value end
            if cancelled then done=true; if onCancel then result=onCancel() else failure='cancelled' end; break end
            if frameBudget and frameBudget.clock()>=frameBudget.deadline then break end
        end
        local state={done=done,progress=done and 1 or ticks/(ticks+1000),result=result,error=failure}
        for _,field in ipairs({'phase','domain','processed','total','compared'}) do state[field]=report and report[field] end
        return state
    end
    return out
end
local function fail(code,message,extra)
    local c=extra or {}; c.code=code; c.message=message
    c.resolutions=c.resolutions or {'Change the selected road or stop.','Explicitly change the conflicting restriction.'}
    return c
end
local function roadLevel(road)
    local z=road.z or road.properties and road.properties.z
    if z~=nil then return z end
    z=road.points[1] and road.points[1].z
    if z==nil then return nil end
    for _,p in ipairs(road.points) do if p.z~=z then return nil end end
    return z
end
local function cross(a,b,c,d)
    local rx,ry,sx,sy=b.x-a.x,b.y-a.y,d.x-c.x,d.y-c.y
    local den=rx*sy-ry*sx
    if abs(den)<EPS then return nil end
    local qx,qy=c.x-a.x,c.y-a.y
    local t,u=(qx*sy-qy*sx)/den,(qx*ry-qy*rx)/den
    if t>=-EPS and t<=1+EPS and u>=-EPS and u<=1+EPS then return max(0,min(1,t)),max(0,min(1,u)) end
end
local function overlap(a,b,c,d)
    local dx,dy=b.x-a.x,b.y-a.y; local den=dx*dx+dy*dy
    if den<EPS or abs((c.x-a.x)*dy-(c.y-a.y)*dx)>EPS or abs((d.x-a.x)*dy-(d.y-a.y)*dx)>EPS then return nil end
    local first=((c.x-a.x)*dx+(c.y-a.y)*dy)/den; local last=((d.x-a.x)*dx+(d.y-a.y)*dy)/den
    local low,high=max(0,min(first,last)),min(1,max(first,last))
    if low>high+EPS then return nil end
    local u=project(lerp(a,b,low),c,d); local v=project(lerp(a,b,high),c,d)
    return low,high,u,v
end
function Routing.nativeSample(a,b,t,s0,s1)
    local p=lerp(a,b,t)
    return p,s0+(s1-s0)*t,string.format('%.6f,%.6f,%s,%s',p.x,p.y,tostring(p.z or 'inferred'),tostring(p.mapId or ''))
end
function Routing.nativeIntersection(a,b,c,d)
    local t,u=cross(a,b,c,d)
    if t then return t,u end
    local t1,t2,u1,u2=overlap(a,b,c,d)
    return t1,u1,t2,u2
end
local function gridKey(x,y) return tostring(x)..','..tostring(y) end
local function cells(a,b,size)
    return floor(min(a.x,b.x)/size),floor(min(a.y,b.y)/size),floor(max(a.x,b.x)/size),floor(max(a.y,b.y)/size)
end
local function addSplit(segment,t) segment.splits[#segment.splits+1]=t end
local function addNode(graph,p,key)
    local id=key and graph.nodeKeys[key]
    if id then return id end
    id='n'..(#graph.nodeIds+1); graph.nodeIds[#graph.nodeIds+1]=id
    local compiler=graph[nativeCompilerKey]
    graph.nodes[id]=compiler and {pointRef=compiler.writer.point(p,key),out={},incoming={}} or {id=id,point=copy(p),out={},incoming={}}
    if key then graph.nodeKeys[key]=id end
    return id
end
local function addEdge(graph,road,from,to,s0,s1,a,b,suffix)
    if abs(s1-s0)<EPS then return end
    local id='e'..(#graph.edgeIds+1)..(suffix or '')
    local compiler=graph[nativeCompilerKey]
    if compiler then
        compiler.writer.edge(#graph.edgeIds+1,from,to,road.id,s0,s1,a,b)
        graph.edgeIds[#graph.edgeIds+1]=id
        graph.nodes[from].out[#graph.nodes[from].out+1]=id;graph.nodes[to].incoming[#graph.nodes[to].incoming+1]=id
        if road.nativeEdgeCount==0 then road.nativeEdgeFirst=#graph.edgeIds end
        road.nativeEdgeCount=road.nativeEdgeCount+1
        local snapshot=graph[distanceSnapshotKey]
        if snapshot then snapshot.edges=snapshot.edges+1;snapshot.highway=snapshot.highway+1;snapshot.surface=snapshot.surface+1 end
        return
    end
    local edge={id=id,from=from,to=to,roadId=road.id,sourceId=road.sourceId,mapSignature=road.mapSignature,
        a=copy(a),b=copy(b),distance=distance(a,b),s0=s0,s1=s1,forward=s1>s0,
        width=road.width,name=road.name,properties=road.properties or {}}
    local snapshot=graph[distanceSnapshotKey]
    if snapshot then
        snapshot.edges=snapshot.edges+1
        if edge.properties.highway==nil then snapshot.highway=snapshot.highway+1 end
        if edge.properties.surface==nil and edge.properties.paved==nil then snapshot.surface=snapshot.surface+1 end
    end
    graph.edges[id]=edge; graph.edgeIds[#graph.edgeIds+1]=id
    graph.nodes[from].out[#graph.nodes[from].out+1]=id; graph.nodes[to].incoming[#graph.nodes[to].incoming+1]=id
    road.edges[#road.edges+1]=id
    return edge
end
local function directions(road)
    local p=road.properties or {}; local direction=p.direction or p.oneway
    if direction=='forward' or direction==1 then return true,false end
    if direction=='reverse' or direction==-1 then return false,true end
    return true,true
end

local function graphIdentity(roads,settings,size,maxSegments)
    return settings.contentSignature and signature({algorithm=GeometryVersions.graph,content=settings.contentSignature,settings=settings,
        resolved={spatialCellSize=size,maxSegments=maxSegments,maxSpatialCells=settings.maxSpatialCells or 2000000,
            maxIntersectionCandidates=settings.maxIntersectionCandidates or 3000000,inferCrossings=settings.inferCrossings==true}}) or signature({roads=roads,settings=settings})
end

function Routing.graphJob(roads,settings)
    settings=copy(settings or {}); roads=roads or {}
    local inputSignature=settings.inputSignature or tostring(roads)..'-'..signature(settings)
    return job('route-graph',30,inputSignature,function()
        if settings.contentSignature~=nil and (type(settings.contentSignature)~='string' or settings.contentSignature=='') then JobBoundary.fail('Invalid immutable road content signature') end
        local size=tonumber(settings.spatialCellSize) or 128
        if not finite(size) or size<=0 then JobBoundary.fail('Invalid spatial cell size') end
        local graph={nodes={},nodeIds={},nodeKeys={},edges={},edgeIds={},roads={},roadsById={},segments={},spatial={},cellSize=size,warnings={},coverage={}}
        if settings.contentSignature then graph[distanceSnapshotKey]={eligible=true,edges=0,highway=0,surface=0} end
        local maxSegments=min(250000,settings.maxSegments or 250000)
        local cached,summary,authority=NativeRoadCache.graph(roads,settings,work)
        if cached==false then JobBoundary.fail(summary) end
        if cached then
            cached.settings=settings;cached.signature=graphIdentity(roads,settings,size,maxSegments)
            NativeRoadCache.publishGraph(cached,authority)
            retainDistanceSnapshot(cached,summary)
            return cached
        end
        local compiler=NativeRoadCache.compiler(roads,settings,work)
        if compiler then graph[nativeCompilerKey]=compiler end
        local ids={}
        for ri,raw in ipairs(roads) do
            work();if not compiler then raw=NativeRoadCache.unwrap(raw) end
            if type(raw)=='table' and type(raw.points)=='table' and #raw.points>=2 then
                local road
                if compiler then
                    local points=raw.points
                    road={points=points,z=raw.z,properties=compiler.properties,edges={},cumulative={0},length=0,nativeEdgeCount=0}
                elseif settings.contentSignature then
                    road={}; for k,v in pairs(raw) do road[k]=v; work() end
                else road=copy(raw) end
                road.id=tostring(raw.id or ('road-'..ri)); road.properties=road.properties or {}; road.edges={}; road.cumulative={0}; road.length=0
                if ids[road.id] then JobBoundary.fail('Duplicate road ID '..road.id) end
                ids[road.id]=true
                for _,p in ipairs(road.points) do if not point(p) then JobBoundary.fail('Invalid road point '..road.id) end end
                road.z=roadLevel(road)
                if road.z~=nil and (not finite(road.z) or road.z~=floor(road.z)) then JobBoundary.fail('Invalid road floor '..road.id) end
                if road.width~=nil and (not finite(road.width) or road.width<=0) then JobBoundary.fail('Invalid road width '..road.id) end
                if road.z~=nil then
                    for i,p in ipairs(road.points) do
                        if p.z==nil then
                            if settings.contentSignature then
                                if road.points==raw.points then
                                    road.points={}; for j,v in ipairs(raw.points) do road.points[j]=v; work() end
                                    if road.geometry==raw.points then road.geometry=road.points end
                                end
                                local normalized={}; for k,v in pairs(p) do normalized[k]=v; work() end
                                normalized.z=road.z; road.points[i]=normalized
                            else p.z=road.z end
                        end
                    end
                end
                local snapshot=graph[distanceSnapshotKey]
                if snapshot then
                    local p=road.properties
                    if getmetatable(p)~=nil or road.width~=nil or p.closed==true or p.access==false
                        or p.clearance~=nil or p.maxMass~=nil or p.noTrailers==true
                        or p.secondsPerTile~=nil or p.fuelPerTile~=nil or p.riskPerTile~=nil then snapshot.eligible=false end
                end
                graph.roads[#graph.roads+1]=road; graph.roadsById[road.id]=road
                for i=1,#road.points-1 do
                    work(); local a,b=road.points[i],road.points[i+1]; local len=distance(a,b)
                    road.cumulative[i]=road.length; road.length=road.length+len; road.cumulative[i+1]=road.length
                    if len>EPS then
                        if #graph.segments>=maxSegments then JobBoundary.fail('Road segment limit exceeded') end
                        graph.segments[#graph.segments+1]={id=#graph.segments+1,roadId=road.id,index=i,a=a,b=b,s0=road.cumulative[i],s1=road.length,splits={0,1},z=road.z}
                    end
                end
                if compiler then road.points=nil;road.geometry=nil;road.edges=nil;road.cumulative=nil end
            else graph.warnings[#graph.warnings+1]='A road without two valid points was omitted.' end
        end
        local unknownCrossings=0; local pairCount,cellCount=0,0
        for _,segment in ipairs(graph.segments) do
            local pairsSeen={}
            local x0,y0,x1,y1=cells(segment.a,segment.b,size)
            for gx=x0,x1 do for gy=y0,y1 do
                work(); cellCount=cellCount+1; if cellCount>(settings.maxSpatialCells or 2000000) then JobBoundary.fail('Spatial cell work limit exceeded') end; local key=gridKey(gx,gy); local bucket=graph.spatial[key] or {}; graph.spatial[key]=bucket
                for _,otherId in ipairs(bucket) do
                    work(); local other=graph.segments[otherId]
                    local pair=otherId
                    if not pairsSeen[pair] then
                        pairsSeen[pair]=true; pairCount=pairCount+1; if pairCount>(settings.maxIntersectionCandidates or 3000000) then JobBoundary.fail('Indexed intersection candidate limit exceeded') end
                        local t,u=cross(segment.a,segment.b,other.a,other.b)
                        local t2,u2
                        if not t then t,t2,u,u2=overlap(segment.a,segment.b,other.a,other.b) end
                        if compiler then
                            local allowed=t and segment.z~=nil and other.z~=nil and segment.z==other.z and (not segment.a.mapId or not other.a.mapId or segment.a.mapId==other.a.mapId)
                            compiler.writer.pair(otherId,segment.id,t,u,t2,u2,allowed==true,function(index,value)
                                local source=graph.segments[index];local p=lerp(source.a,source.b,value)
                                local position=source.s0+(source.s1-source.s0)*value
                                local key=string.format('%.6f,%.6f,%s,%s',p.x,p.y,tostring(p.z or 'inferred'),tostring(p.mapId or ''))
                                return p,position,key
                            end)
                        end
                        if t then
                            local same=segment.roadId==other.roadId
                            local known=segment.z~=nil and other.z~=nil and segment.z==other.z
                            local compatibleMap=not segment.a.mapId or not other.a.mapId or segment.a.mapId==other.a.mapId
                            if compatibleMap and (known or settings.inferCrossings==true and segment.z==nil and other.z==nil) then
                                addSplit(segment,t); addSplit(other,u)
                                if t2 then addSplit(segment,t2); addSplit(other,u2) end
                            elseif (not same or abs(segment.index-other.index)>1) and (segment.z==nil or other.z==nil) then unknownCrossings=unknownCrossings+1 end
                        end
                    end
                end
                bucket[#bucket+1]=segment.id
            end end
        end
        for _,segment in ipairs(graph.segments) do
            work(); local road=graph.roadsById[segment.roadId]
            table.sort(segment.splits)
            local splits={}
            for _,t in ipairs(segment.splits) do if not splits[#splits] or abs(t-splits[#splits])>EPS then splits[#splits+1]=t end end
            local previous,previousPoint,previousS
            for _,t in ipairs(splits) do
                work(); local p=lerp(segment.a,segment.b,t); local s=segment.s0+(segment.s1-segment.s0)*t
                local known=p.z~=nil or settings.inferCrossings==true
                local key
                if known then key=string.format('%.6f,%.6f,%s,%s',p.x,p.y,tostring(p.z or 'inferred'),tostring(p.mapId or ''))
                else key=road.id..':'..string.format('%.6f',s) end
                if compiler then compiler.writer.split(segment.id,t,p,s,key) end
                local node=addNode(graph,p,key)
                if previous then
                    local forward,reverse=directions(road)
                    if forward then addEdge(graph,road,previous,node,previousS,s,previousPoint,p) end
                    if reverse then addEdge(graph,road,node,previous,s,previousS,p,previousPoint) end
                end
                previous,previousPoint,previousS=node,p,s
            end
        end
        if unknownCrossings>0 then graph.warnings[#graph.warnings+1]=tostring(unknownCrossings)..' crossings with unknown grade were not connected.' end
        if settings.inferCrossings then graph.warnings[#graph.warnings+1]='Crossing connectivity includes opt-in geometric inference. Grade is unverified.' end
        graph.coverage={roads=#graph.roads,segments=#graph.segments,nodes=#graph.nodeIds,directedEdges=#graph.edgeIds,
            grade=settings.inferCrossings and 'includes_inference' or 'known_levels_only',drivability='street geometry is not certified drivable coverage',unknownCrossings=unknownCrossings,indexedCandidatePairs=pairCount,indexedCellVisits=cellCount}
        graph.signature=graphIdentity(roads,settings,size,maxSegments); graph.settings=settings
        local snapshot=graph[distanceSnapshotKey]; graph[distanceSnapshotKey]=nil
        if compiler then
            graph[nativeCompilerKey]=nil
            graph,authority=NativeRoadCache.compiled(compiler,graph,settings,work)
            NativeRoadCache.publishGraph(graph,authority)
        end
        if snapshot then retainDistanceSnapshot(graph,snapshot) end
        return graph
    end)
end

local function nearestOnRoad(road,p)
    local best
    for i=1,#road.points-1 do
        checkpoint(); local a,b=road.points[i],road.points[i+1]
        if (not p.mapId or not a.mapId or p.mapId==a.mapId) and (p.z==nil or a.z==nil or p.z==a.z) then
            local t,d,q=project(p,a,b)
            if not best or d<best.distance then best={roadId=road.id,s=road.cumulative[i]+t*(road.cumulative[i+1]-road.cumulative[i]),point=q,distance=d} end
        end
    end
    return best
end
local function roadMatches(road,anchor,tolerance)
    if anchor.mapSignature and anchor.mapSignature~=road.mapSignature then return false end
    if anchor.sourceId and anchor.sourceId~=road.sourceId then return false end
    if anchor.z~=nil and road.z~=anchor.z then return false end
    if anchor.contextSignature and road.contextSignature and anchor.contextSignature~=road.contextSignature then return false end
    for _,p in ipairs(anchor.geometry or {}) do
        local n=nearestOnRoad(road,p); if not n or n.distance>tolerance then return false end
    end
    return true
end
function Routing.bindChoices(graph,choices)
    local bound,warnings={},{}
    for _,raw in ipairs(choices or {}) do
        checkpoint(); local choice=copy(raw); local a=choice.anchor or {}; local candidates={}; local tolerance=a.tolerance==nil and 0.5 or a.tolerance
        local validPoints=point(a.entry) and point(a.exit)
        if a.z==nil and validPoints and a.entry.z~=nil and a.entry.z==a.exit.z then a.z=a.entry.z end
        local knownFloor=validPoints and finite(a.z) and a.z==floor(a.z)
            and (a.entry.z==nil or a.entry.z==a.z) and (a.exit.z==nil or a.exit.z==a.z)
        if finite(tolerance) and tolerance>=0 and tolerance<=10 and knownFloor then
            local nearby={}
            local radius=max(0.01,tolerance); local x0,y0,x1,y1=cells({x=a.entry.x-radius,y=a.entry.y-radius},{x=a.entry.x+radius,y=a.entry.y+radius},graph.cellSize)
            for x=x0,x1 do for y=y0,y1 do for _,segmentId in ipairs(graph.spatial[gridKey(x,y)] or {}) do nearby[graph.segments[segmentId].roadId]=true end end end
            for roadId in pairs(nearby) do
                checkpoint(); local road=graph.roadsById[roadId]
                if roadMatches(road,a,tolerance) then
                    local entry,exit=nearestOnRoad(road,a.entry),nearestOnRoad(road,a.exit)
                    if entry and exit and entry.distance<=tolerance and exit.distance<=tolerance and abs(entry.s-exit.s)>EPS then candidates[#candidates+1]={roadId=road.id,startS=entry.s,endS=exit.s,entry=entry.point,exit=exit.point} end
                end
            end
        end
        if #candidates==1 then choice.binding='matched'; choice.bound=candidates[1]; choice.bound.graphSignature=graph.signature
        else
            choice.binding='needs_review'; choice.bound=nil
            warnings[#warnings+1]={choiceId=choice.id,code=#candidates>1 and 'ambiguous_road' or 'missing_road',message=#candidates>1 and 'Several roads match this saved interval.' or 'The saved road interval is unavailable or changed.'}
        end
        bound[#bound+1]=choice
    end
    return bound,warnings
end

local aliases={objective='route.objective',avoidHighways='route.highways',surfaceRule='route.surface',
    turnPenaltyCost='route.turnPenalty',uTurnPenaltyCost='route.uTurnPenalty',allowUTurns='route.allowUTurns',
    respectManualBlocks='route.manualBlocks',enforceRegions='route.enforceRegions',optimizeSweeps='route.optimizeSweeps'}
local function normalizedSettings(raw)
    local settings=copy(raw or {})
    for canonicalKey,flat in pairs(aliases) do if settings[canonicalKey]==nil then settings[canonicalKey]=settings[flat] end end
    if settings.avoidHighways=='prefer_avoid' then settings.avoidHighways='prefer' end
    if not settings.weights then settings.weights={distance=settings['route.distanceWeight'] or 1,time=settings['route.timeWeight'] or 1,fuel=settings['route.fuelWeight'] or 1,risk=settings['route.riskWeight'] or 1} end
    return settings
end
local function stopIds(plan)
    local out={}; for i,s in ipairs(plan.stops or {}) do out[s.id]=i end; return out
end
local function sequence(checkpoint,value,limit)
    if checkpoint then checkpoint() end
    if not Json.isDataTable(value) or #value>limit then return false end
    local count=0
    for k in pairs(value) do
        if checkpoint then checkpoint() end
        if not finite(k) or k~=floor(k) or k<1 or k>#value then return false end
        count=count+1
    end
    return count==#value
end
local function text(checkpoint,value,limit,required)
    if checkpoint then checkpoint() end
    return type(value)=='string' and (not required or #value>0) and Text.toBytes(value,limit,checkpoint)~=nil
end
local function identifier(checkpoint,value)
    if checkpoint then checkpoint() end
    return text(checkpoint,value,256,true) and not value:find('[%z\1-\31]')
end
local function object(checkpoint,value)
    if checkpoint then checkpoint() end
    if not Json.isDataTable(value) or Json.isArray(value) then return false end
    for key in pairs(value) do if checkpoint then checkpoint() end; if type(key)~='string' then return false end end
    return true
end
local function integer(value,low,high)
    return finite(value) and value==floor(value) and value>=low and value<=high
end
local function planPoint(checkpoint,value)
    if checkpoint then checkpoint() end
    return point(value) and abs(value.x)<=10000000 and abs(value.y)<=10000000
        and (value.z==nil or integer(value.z,-32,64))
        and (value.mapId==nil or identifier(checkpoint,value.mapId)) and (value.roadId==nil or identifier(checkpoint,value.roadId))
end
local function dataOnly(checkpoint,value)
    if checkpoint then checkpoint() end
    local active,nodes={},0
    local visit
    visit=function(item,depth)
        if checkpoint then checkpoint() end
        nodes=nodes+1
        if nodes>500000 or depth>48 then return false end
        if item==Json.null then return true end
        local kind=type(item)
        if kind=='number' then return finite(item) end
        if kind=='string' then return text(checkpoint,item,262144) end
        if kind=='nil' or kind=='boolean' then return true end
        if not Json.isDataTable(item) or active[item] then return false end
        active[item]=true
        for key,entry in pairs(item) do
            if type(key)~='string' and not finite(key) or not visit(key,depth+1) or not visit(entry,depth+1) then return false end
        end
        active[item]=nil
        return true
    end
    return visit(value,1)
end
local function tags(checkpoint,value)
    if checkpoint then checkpoint() end
    if value==nil then return true end
    if not sequence(checkpoint,value,256) then return false end
    for _,tag in ipairs(value) do if not text(checkpoint,tag,256) then return false end end
    return true
end
local function stringSet(checkpoint,value)
    if checkpoint then checkpoint() end
    if not Json.isDataTable(value) then return false end
    if sequence(checkpoint,value,256) then
        for _,entry in ipairs(value) do if not identifier(checkpoint,entry) then return false end end
        return true
    end
    if not object(checkpoint,value) then return false end
    local count=0
    for key,enabled in pairs(value) do
        count=count+1
        if count>256 or not identifier(checkpoint,key) or type(enabled)~='boolean' then return false end
    end
    return true
end
local function oneOf(checkpoint,value,options)
    if checkpoint then checkpoint() end
    for _,option in ipairs(options) do if value==option then return true end end
    return false
end
local preferenceRules={
    ['route.objective']={'shortest','fastest','fuel','exposure','balanced'},
    ['route.highways']={'off','prefer_avoid','exclude'},['route.surface']={'any','prefer_paved','paved_only'},
    ['route.order']={'manual','preview_optimization'},['route.recalculationScope']={'approach','selectedLeg','fromStop','remaining'},
    ['route.roadMode']={'must','prefer','avoid'},['route.roadDirection']={'either','forward','reverse'},
    objective={'distance','time','fuel','risk','balanced','shortest','fastest','exposure'},
    avoidHighways={'off','prefer','prefer_avoid','exclude'},surfaceRule={'any','prefer_paved','paved_only'},
    ['vehicle.trailer']={'detect','none','manual'},['navigation.follow']={'follow','browse'},
    ['navigation.maneuverSize']={'normal','large','extra_large'},['navigation.units']={'tiles','metric','imperial'}
}
local booleanPreferences={
    'route.enforceRegions','route.allowUTurns','route.staticRisk','route.observedRisk','route.manualBlocks','route.inferConnectivity',
    'vehicle.autoDetect','vehicle.learnTime','vehicle.learnFuel','navigation.autoZoom','navigation.sound','navigation.drivingFirst','navigation.compact',
    'allowUTurns','respectManualBlocks','enforceRegions','requireKnownClearance','returnToOrigin','inferCrossings'
}
for _,key in ipairs(booleanPreferences) do preferenceRules[key]='boolean' end
local numberPreferences={
    ['route.turnPenalty']={0,300},['route.uTurnPenalty']={0,1000},['route.riskLifetime']={1,720},['route.unknownRiskPrior']={0,10},
    ['route.roadSectionLength']={5,1000},['route.maxStops']={2,300},['route.optimizeSweeps']={1,20,true},
    ['route.distanceWeight']={0,10},['route.timeWeight']={0,10},['route.fuelWeight']={0,10},['route.riskWeight']={0,10},
    ['vehicle.cruiseSpeed']={0,200},['vehicle.fuelReserve']={0,100},['navigation.recenterSeconds']={0,120},
    ['navigation.arrivalRadius']={2,100},['navigation.rerouteDistance']={5,200},['navigation.rerouteDelay']={0.5,15},
    turnPenaltyCost={0},uTurnPenaltyCost={0},turnSeconds={0},uTurnSeconds={0},turnFuel={0},uTurnFuel={0},
    highwayPenaltyFactor={0},unpavedPenaltyFactor={0},preferredRoadFactor={0,1},avoidRoadPenaltyPerTile={0},unknownRiskPerTile={0},
    maxSnapDistance={0},arrivalRadiusTiles={0},alternativeCount={0,2,true},maxRouteStates={1,500000,true},
    maxOptimizeStops={1,300,true},maxOptimizeAttempts={1,50000,true},optimizeSweeps={0,20,true},
    maxMatchedEdgeJump={0,nil,true},maxPathToMotionRatio={0},maxPlausibleTilesPerSecond={0},maxTelemetryGapSeconds={0},
    teleportDistanceTiles={0},matchRadiusTiles={0},deviationDistanceTiles={0},deviationDebounceMs={0},rerouteCooldownMs={0},arrivalDebounceMs={0}
}
local function validSettings(checkpoint,settings)
    if checkpoint then checkpoint() end
    if not object(checkpoint,settings) then return nil,'Route preferences must be a named object' end
    for key,value in pairs(settings) do
        if checkpoint then checkpoint() end
        local rule=preferenceRules[key]; local numeric=numberPreferences[key]
        if numeric then
            if not finite(value) or value<numeric[1] or numeric[2] and value>numeric[2] or numeric[3] and value~=floor(value) then return nil,'Invalid numeric route preference '..key end
        elseif rule=='boolean' then
            if type(value)~='boolean' then return nil,'Invalid boolean route preference '..key end
        elseif rule then
            if not oneOf(checkpoint,value,rule) then return nil,'Invalid route preference '..key end
        elseif key=='vehicle.manualProfile' then
            if not text(checkpoint,value,128) then return nil,'Invalid manual vehicle profile' end
        elseif key=='excludedRegions' or key=='excludedSurfaces' then
            if not stringSet(checkpoint,value) then return nil,'Invalid route exclusion set' end
        elseif key=='weights' or key=='normalizers' then
            if not object(checkpoint,value) then return nil,'Invalid balanced route components' end
            for component,amount in pairs(value) do
                if not oneOf(checkpoint,component,{'distance','time','fuel','risk'}) or not finite(amount) or amount<0 or key=='normalizers' and amount==0 then return nil,'Invalid balanced route component' end
            end
        else return nil,'Unsupported route preference '..key end
    end
    local objective=settings.objective or settings['route.objective']
    if objective=='balanced' then
        local weights=settings.weights or {distance=settings['route.distanceWeight'] or 1,time=settings['route.timeWeight'] or 1,fuel=settings['route.fuelWeight'] or 1,risk=settings['route.riskWeight'] or 1}
        if (weights.distance or 0)+(weights.time or 0)+(weights.fuel or 0)+(weights.risk or 0)==0 then return nil,'Balanced routing needs a positive weight' end
    end
    return true
end
local function validBlocks(checkpoint,blocks)
    if checkpoint then checkpoint() end
    if blocks==nil then return true end
    if not sequence(checkpoint,blocks,256) then return false end
    local ids={}
    for _,block in ipairs(blocks) do
        if not object(checkpoint,block) or block.id~=nil and (not identifier(checkpoint,block.id) or ids[block.id])
            or block.z~=nil and not integer(block.z,-32,64)
            or block.label~=nil and not text(checkpoint,block.label,256) or block.note~=nil and not text(checkpoint,block.note,8192) then return false end
        if block.id then ids[block.id]=true end
        local circle=block.radius~=nil
        local rectangle=block.x1~=nil or block.y1~=nil or block.x2~=nil or block.y2~=nil
        local polygon=block.points~=nil or block.polygon~=nil
        if (circle and 1 or 0)+(rectangle and 1 or 0)+(polygon and 1 or 0)~=1 or block.points~=nil and block.polygon~=nil then return false end
        if circle then
            if not planPoint(checkpoint,block) or not finite(block.radius) or block.radius<0 then return false end
        elseif rectangle then
            if not planPoint(checkpoint,{x=block.x1,y=block.y1}) or not planPoint(checkpoint,{x=block.x2,y=block.y2}) then return false end
        else
            local points=block.points or block.polygon
            if not sequence(checkpoint,points,4096) or #points<3 then return false end
            for _,p in ipairs(points) do if not planPoint(checkpoint,p) or block.z~=nil and p.z~=nil and p.z~=block.z then return false end end
        end
    end
    return true
end
local function validVehicle(checkpoint,profile)
    if checkpoint then checkpoint() end
    if profile==nil then return true end
    if not object(checkpoint,profile) then return false end
    for _,key in ipairs({'id','definition','preference','fuelUnits','massUnits','heightUnits','widthUnits'}) do
        if profile[key]~=nil and not text(checkpoint,profile[key],256) then return false end
    end
    for _,key in ipairs({'minWidth','height','mass','length','fuel','fuelCapacity'}) do
        if profile[key]~=nil and (not finite(profile[key]) or profile[key]<0) then return false end
    end
    if profile.towing~=nil and type(profile.towing)~='boolean' then return false end
    if profile.dimensions~=nil then
        if not object(checkpoint,profile.dimensions) then return false end
        for _,key in ipairs({'width','height','length'}) do
            if profile.dimensions[key]~=nil and (not finite(profile.dimensions[key]) or profile.dimensions[key]<0) then return false end
        end
        if profile.dimensions.units~=nil and not text(checkpoint,profile.dimensions.units,128,true) then return false end
    end
    return true
end
function Routing.validatePlan(plan,checkpoint)
    if not dataOnly(checkpoint,plan) or not object(checkpoint,plan) or plan.schema~=1 or not identifier(checkpoint,plan.id) or type(plan.stops)~='table' or type(plan.roads)~='table' then return nil,'Invalid route plan schema' end
    local preferences,preferenceError=validSettings(checkpoint,plan.settings)
    if not preferences then return nil,preferenceError end
    if not validVehicle(checkpoint,plan.vehicleProfile) then return nil,'Invalid route vehicle profile' end
    if not validBlocks(checkpoint,plan.blocks) then return nil,'Invalid route closure geometry' end
    if not sequence(checkpoint,plan.stops,300) or not sequence(checkpoint,plan.roads,256) then return nil,'Route stops and road choices must be bounded arrays' end
    if plan.name~=nil and not text(checkpoint,plan.name,256)
        or plan.notes~=nil and not text(checkpoint,plan.notes,8192) or not tags(checkpoint,plan.tags)
        or plan.favorite~=nil and type(plan.favorite)~='boolean' then return nil,'Invalid route metadata' end
    if plan.created~=nil and (not finite(plan.created) or plan.created<0)
        or plan.modified~=nil and (not finite(plan.modified) or plan.modified<0)
        or plan.scope~=nil and not object(checkpoint,plan.scope) then return nil,'Invalid route applicability metadata' end
    for _,key in ipairs({'id','world','generation','character','maps','mods','rules','profile','identityQuality','warning'}) do
        if plan.scope and plan.scope[key]~=nil and not text(checkpoint,plan.scope[key],4096) then return nil,'Invalid route scope identity' end
    end
    if not finite(plan.revision) or plan.revision<1 or plan.revision~=floor(plan.revision) then return nil,'Invalid plan revision' end
    if not object(checkpoint,plan.origin) or (plan.origin.mode~='current' and plan.origin.mode~='fixed') then return nil,'Invalid origin policy' end
    if plan.origin.point~=nil and not planPoint(checkpoint,plan.origin.point) or plan.origin.mode=='fixed' and not planPoint(checkpoint,plan.origin.point) then return nil,'A fixed origin needs valid coordinates' end
    local ids={}
    for i,s in ipairs(plan.stops) do
        if not object(checkpoint,s) or not identifier(checkpoint,s.id) or ids[s.id] or not planPoint(checkpoint,s.target) or s.approach~=nil and not planPoint(checkpoint,s.approach) then return nil,'Invalid or duplicate stop' end
        if s.label~=nil and not text(checkpoint,s.label,256) or s.note~=nil and not text(checkpoint,s.note,8192) or not tags(checkpoint,s.tags)
            or s.targetId~=nil and not identifier(checkpoint,s.targetId) or s.locationId~=nil and not identifier(checkpoint,s.locationId)
            or s.approachReason~=nil and not text(checkpoint,s.approachReason,8192) then return nil,'Invalid stop metadata' end
        if s.optional~=nil and type(s.optional)~='boolean' or s.locked~=nil and type(s.locked)~='boolean'
            or s.originReturn~=nil and type(s.originReturn)~='boolean'
            or s.approachRequired~=nil and type(s.approachRequired)~='boolean'
            or s.approachReviewed~=nil and type(s.approachReviewed)~='boolean' then return nil,'Invalid stop state' end
        if s.priority~=nil and (not finite(s.priority) or s.priority%1~=0 or s.priority<0 or s.priority>100) then return nil,'Stop priority must be an integer from 0 to 100' end
        if s.durationSeconds~=nil and (not finite(s.durationSeconds) or s.durationSeconds<0) then return nil,'Invalid stop duration' end
        ids[s.id]=i
    end
    for i,s in ipairs(plan.stops) do
        if s.dependsOn~=nil and not sequence(checkpoint,s.dependsOn,300) then return nil,'Invalid stop dependencies' end
        for _,dependency in ipairs(s.dependsOn or {}) do if not identifier(checkpoint,dependency) or not ids[dependency] or ids[dependency]>=i then return nil,'Dependencies must precede their stop and cannot form a cycle' end end
    end
    local roadIds={}
    for _,r in ipairs(plan.roads or {}) do
        if not object(checkpoint,r) or not identifier(checkpoint,r.id) or roadIds[r.id] then return nil,'Invalid or duplicate road choice' end
        roadIds[r.id]=true
        if r.mode~='must' and r.mode~='prefer' and r.mode~='avoid' then return nil,'Invalid road choice mode' end
        if r.direction~='forward' and r.direction~='reverse' and r.direction~='either' then return nil,'Invalid road choice direction' end
        if not object(checkpoint,r.anchor) or not planPoint(checkpoint,r.anchor.entry) or not planPoint(checkpoint,r.anchor.exit) then return nil,'Invalid road interval anchors' end
        for _,key in ipairs({'sourceId','mapSignature','contextSignature'}) do if r.anchor[key]~=nil and not identifier(checkpoint,r.anchor[key]) then return nil,'Invalid road anchor identity' end end
        if r.anchor.z~=nil and not integer(r.anchor.z,-32,64) or r.anchor.width~=nil and (not finite(r.anchor.width) or r.anchor.width<0) then return nil,'Invalid road anchor floor or width' end
        if r.anchor.z~=nil and (r.anchor.entry.z~=nil and r.anchor.entry.z~=r.anchor.z or r.anchor.exit.z~=nil and r.anchor.exit.z~=r.anchor.z) then return nil,'Road interval anchor floors disagree' end
        if r.fromStopId~=nil and not identifier(checkpoint,r.fromStopId) or r.toStopId~=nil and not identifier(checkpoint,r.toStopId)
            or r.label~=nil and not text(checkpoint,r.label,256) or r.note~=nil and not text(checkpoint,r.note,8192)
            or r.reviewReason~=nil and not text(checkpoint,r.reviewReason,8192)
            or r.binding~=nil and not oneOf(checkpoint,r.binding,{'matched','needs_review'}) then return nil,'Invalid road choice metadata' end
        if distance(r.anchor.entry,r.anchor.exit)<=EPS then return nil,'A road interval needs distinct entry and exit anchors' end
        if r.hard~=nil and type(r.hard)~='boolean' then return nil,'Invalid hard road restriction' end
        if r.exception~=nil then
            if not object(checkpoint,r.exception) or r.exception.approved~=nil and type(r.exception.approved)~='boolean'
                or r.exception.reasons~=nil and not object(checkpoint,r.exception.reasons) then return nil,'Invalid road restriction exception' end
            local count=0
            for reason,approved in pairs(r.exception.reasons or {}) do
                count=count+1
                if count>256 or not identifier(checkpoint,reason) or type(approved)~='boolean' then return nil,'Invalid road restriction exception reason' end
            end
        end
        if r.anchor.tolerance~=nil and (not finite(r.anchor.tolerance) or r.anchor.tolerance<0 or r.anchor.tolerance>10) then return nil,'Road reattachment tolerance must be between zero and ten tiles' end
        if r.anchor.geometry~=nil and not sequence(checkpoint,r.anchor.geometry,4096) then return nil,'Road anchor geometry must be a bounded array' end
        for _,p in ipairs(r.anchor.geometry or {}) do if not planPoint(checkpoint,p) then return nil,'Invalid road anchor geometry' end end
        if r.order~=nil and (not finite(r.order) or r.order~=floor(r.order)) then return nil,'Invalid road choice order' end
    end
    return true
end
local function uniqueId(plan,prefix)
    local used={[plan.id]=true}
    for _,s in ipairs(plan.stops or {}) do used[s.id]=true end
    for _,r in ipairs(plan.roads or {}) do used[r.id]=true end
    local i=1; while used[prefix..i] do i=i+1 end
    return prefix..i
end
function Routing.newPlan(targets,origin,settings,scope)
    if targets~=nil and not sequence(nil,targets,300) then return nil,'Selected targets must be a bounded array' end
    if origin~=nil and not object(nil,origin) or settings~=nil and not object(nil,settings) or scope~=nil and not object(nil,scope)
        or not dataOnly(nil,{targets,origin,settings,scope}) then return nil,'Invalid route plan input' end
    local plan={schema=1,id='plan-'..signature({targets,origin,scope}),revision=1,name='New route',notes='',tags={},created=0,modified=0,
        scope=copy(scope or {}),origin=copy(origin or {mode='current'}),stops={},roads={},settings=copy(settings or {}),vehicleProfile={},blocks={}}
    for _,target in ipairs(targets or {}) do
        if not object(nil,target) then return nil,'A selected target must be a record' end
        if target.optional~=nil and type(target.optional)~='boolean' or target.locked~=nil and type(target.locked)~='boolean'
            or target.durationSeconds~=nil and (not finite(target.durationSeconds) or target.durationSeconds<0) then return nil,'Invalid selected stop state' end
        local p=target.target or target.point or target
        if not point(p) then return nil,'A selected target has no routable coordinates' end
        local stop={id=uniqueId(plan,'stop-'),targetId=target.targetId or target.id,target=copy(p),approach=copy(target.approach),
            locationId=target.locationId,approachRequired=target.approachRequired,approachReason=target.approachReason,approachReviewed=target.approachReviewed,
            durationSeconds=target.durationSeconds or 0,optional=target.optional==true,locked=target.locked==true,dependsOn=copy(target.dependsOn or {}),
            label=target.label or target.name or '',note=target.note or '',tags=copy(target.tags or {}),priority=target.priority}
        if stop.label=='' then stop.label=stop.id end; plan.stops[#plan.stops+1]=stop
    end
    local ok,err=Routing.validatePlan(plan); if not ok then return nil,err end
    return plan
end
local function relationValid(plan,r)
    local ids=stopIds(plan); local from=r.fromStopId or 'origin'; local to=r.toStopId
    if to=='return-origin' and plan.settings.returnToOrigin and not ids[to] then return from==(plan.stops[#plan.stops] or {}).id end
    if not to or not ids[to] then return false end
    local fi=from=='origin' and 0 or ids[from]
    return fi~=nil and ids[to]==fi+1
end
local function interiorReference(id)
    return type(id)=='string' and (id:match('^room:')~=nil or id:match('^building:')~=nil)
end
function Routing.edit(plan,edit)
    local ok,err=Routing.validatePlan(plan); if not ok then return nil,err end
    if not dataOnly(nil,edit) or not object(nil,edit) then return nil,'Invalid edit' end
    for _,field in ipairs({'changes','values','settings','stop','road','choice','origin','vehicleProfile'}) do
        if edit[field]~=nil and not object(nil,edit[field]) then return nil,'Invalid edit '..field end
    end
    if edit.blocks~=nil and not validBlocks(nil,edit.blocks) then return nil,'Invalid edit closure geometry' end
    local nextPlan=copy(plan); local ids=stopIds(nextPlan); local kind=edit.type
    if kind=='addStop' then
        local s=copy(edit.stop or {}); s.id=s.id or uniqueId(nextPlan,'stop-'); s.target=s.target or edit.point; s.durationSeconds=s.durationSeconds or 0; s.dependsOn=s.dependsOn or {}; s.label=s.label or s.id
        local at=edit.index or #nextPlan.stops+1
        if not finite(at) or at~=floor(at) or at<1 or at>#nextPlan.stops+1 then return nil,'Invalid stop insertion position' end
        table.insert(nextPlan.stops,at,s)
    elseif kind=='removeStop' then
        local i=ids[edit.stopId]; if not i then return nil,'Stop not found' end
        for _,s in ipairs(nextPlan.stops) do for _,d in ipairs(s.dependsOn or {}) do if d==edit.stopId then return nil,'A remaining stop depends on this stop' end end end
        table.remove(nextPlan.stops,i)
    elseif kind=='moveStop' then
        local i=ids[edit.stopId]; local to=edit.index or edit.toIndex
        if not i or not finite(to) or to~=floor(to) or to<1 or to>#nextPlan.stops then return nil,'Invalid stop move' end
        if nextPlan.stops[i].locked then return nil,'The stop position is locked' end
        local low,high=min(i,to),max(i,to)
        for p=low,high do if nextPlan.stops[p].locked then return nil,'The move would change a locked stop position' end end
        local s=table.remove(nextPlan.stops,i); table.insert(nextPlan.stops,to,s)
    elseif kind=='updateStop' then
        local i=ids[edit.stopId]; if not i then return nil,'Stop not found' end
        local allowed={target=true,approach=true,label=true,note=true,durationSeconds=true,optional=true,locked=true,dependsOn=true,tags=true,priority=true}
        for k,v in pairs(edit.changes or edit.values or {}) do if allowed[k] then nextPlan.stops[i][k]=copy(v) else return nil,'Unsupported stop field '..tostring(k) end end
        local changes=edit.changes or edit.values or {}
        if changes.target and not changes.approach then nextPlan.stops[i].approachReviewed=nil end
        if changes.approach then nextPlan.stops[i].approachReviewed=true end
        if edit.clearApproach then nextPlan.stops[i].approach=nil; nextPlan.stops[i].approachReviewed=nil end
    elseif kind=='reverse' then
        local reversed={}; for i=#nextPlan.stops,1,-1 do if nextPlan.stops[i].locked then return nil,'Reverse would change a locked stop' end; reversed[#reversed+1]=nextPlan.stops[i] end
        nextPlan.stops=reversed
        for _,r in ipairs(nextPlan.roads) do r.binding='needs_review'; r.bound=nil; r.reviewReason='Reverse requires direction and approach review' end
    elseif kind=='settings' then
        for k,v in pairs(edit.settings or edit.changes or {}) do
            nextPlan.settings[k]=copy(v)
            for canonicalKey,flat in pairs(aliases) do if k==flat then nextPlan.settings[canonicalKey]=copy(v) end end
            for _,component in ipairs({'distance','time','fuel','risk'}) do
                if k=='route.'..component..'Weight' then nextPlan.settings.weights=nextPlan.settings.weights or {}; nextPlan.settings.weights[component]=v end
            end
        end
        if edit.vehicleProfile then nextPlan.vehicleProfile=copy(edit.vehicleProfile) end
        if edit.blocks then nextPlan.blocks=copy(edit.blocks) end
        if edit.origin then nextPlan.origin=copy(edit.origin) end
    elseif kind=='addRoad' or kind=='requireRoad' then
        local r=copy(edit.road or edit.choice or edit); r.type=nil; r.id=r.id or uniqueId(nextPlan,'road-'); r.mode=r.mode or 'must'; r.direction=r.direction or 'either'; r.order=r.order or #nextPlan.roads+1
        r.binding=r.binding or 'needs_review'; r.scope=nil; nextPlan.roads[#nextPlan.roads+1]=r
    elseif kind=='updateRoad' then
        local changes=edit.changes
        if changes==nil then changes=edit.values end
        if changes==nil then changes=edit.road end
        if changes==nil then changes=edit.choice end
        if changes==nil then changes={} end
        if type(changes)~='table' then return nil,'Invalid road choice changes' end
        local id=edit.roadId or edit.choiceId or changes.id
        local found
        for _,r in ipairs(nextPlan.roads) do if r.id==id then found=r; break end end
        if not found then return nil,'Road choice not found' end
        local allowed={mode=true,direction=true,fromStopId=true,toStopId=true,order=true,anchor=true,hard=true,exception=true,label=true,note=true}
        for k,v in pairs(changes) do
            if k=='id' then if v~=id then return nil,'A road choice keeps its stable identity' end
            elseif allowed[k] then found[k]=copy(v)
            elseif k~='binding' and k~='bound' and k~='reviewReason' then return nil,'Unsupported road field '..tostring(k) end
        end
        if not relationValid(nextPlan,found) then return nil,'Choose an existing neighboring stop relation for the road choice' end
        found.binding='needs_review'; found.bound=nil; found.reviewReason=nil
    elseif kind=='removeRoad' then
        local found=false
        for i=#nextPlan.roads,1,-1 do if nextPlan.roads[i].id==(edit.roadId or edit.choiceId) then table.remove(nextPlan.roads,i); found=true end end
        if not found then return nil,'Road choice not found' end
    else return nil,'Unsupported plan edit '..tostring(kind) end
    for _,r in ipairs(nextPlan.roads) do if not relationValid(nextPlan,r) then r.binding='needs_review'; r.bound=nil; r.reviewReason='The owning stop relation changed; intent was retained' end end
    nextPlan.revision=plan.revision+1; nextPlan.modified=edit.modified or plan.modified
    ok,err=Routing.validatePlan(nextPlan); if not ok then return nil,err end
    return nextPlan
end

local function indexedNearest(graph,p,radius,departure)
    local best,candidates,seen=nil,{},{}
    local size=graph.cellSize; local x0,y0,x1,y1=cells({x=p.x-radius,y=p.y-radius},{x=p.x+radius,y=p.y+radius},size)
    for gx=x0,x1 do for gy=y0,y1 do
        work()
        for _,id in ipairs(graph.spatial[gridKey(gx,gy)] or {}) do
            if not seen[id] then
                work(); seen[id]=true; local s=graph.segments[id]
                if (not p.roadId or p.roadId==s.roadId) and (p.z==nil or s.z==nil or p.z==s.z) and (not p.mapId or not s.a.mapId or p.mapId==s.a.mapId) then
                    local t,d,q=project(p,s.a,s.b)
                    if d<=radius then
                        local candidate={roadId=s.roadId,s=s.s0+t*(s.s1-s.s0),point=q,distance=d,z=s.z,segmentId=s.id}
                        candidates[#candidates+1]=candidate
                        if not best or d<best.distance then best=candidate end
                    end
                end
            end
        end
    end end
    if best then
        for _,c in ipairs(candidates) do
            if abs(c.distance-best.distance)<0.1 and (c.roadId~=best.roadId) and (distance(c.point,best.point)>0.1 or c.z==nil or best.z==nil or c.z~=best.z) then return nil,'Several nearby roads need an explicit approach selection',departure and candidates end
            if p.z~=nil and c==best and c.z==nil then
                if graph.settings.inferCrossings==true and p.z==0 then best.inferredLevel=true else return nil,'The nearest road level is unknown; choose a verified approach or explicitly enable inferred connectivity' end
            end
            if p.z==nil and abs(c.distance-best.distance)<0.1 and c.z~=best.z then return nil,'Overlapping floors need an explicit approach selection',departure and candidates end
        end
    end
    return best,best and nil or 'No road coverage within the configured approach distance'
end
local function augment(graph,locations)
    local query={nodes=setmetatable({},{__index=graph.nodes}),nodeIds={},nodeKeys={},
        edges=setmetatable({},{__index=graph.edges}),edgeIds={},roads=graph.roads,
        roadsById=setmetatable({},{__index=graph.roadsById}),signature=graph.signature}
    local source=retainedDistanceSnapshot(graph)
    if source then query[distanceSnapshotKey]={eligible=source.eligible,edges=source.edges,highway=source.highway,surface=source.surface} end
    local function queryNode(p)
        local id='q:n'..(#query.nodeIds+1)
        query.nodeIds[#query.nodeIds+1]=id
        query.nodes[id]={id=id,point=copy(p),out={},incoming={}}
        return id
    end
    local byRoad,roadIds={},{}
    for _,loc in ipairs(locations) do
        local list=byRoad[loc.roadId]
        if not list then list={}; byRoad[loc.roadId]=list; roadIds[#roadIds+1]=loc.roadId end
        list[#list+1]=loc
    end
    local locationNodes={}
    for _,roadId in ipairs(roadIds) do local list=byRoad[roadId]
        table.sort(list,function(a,b) return a.s<b.s end)
        for _,loc in ipairs(list) do
            work(); local key=roadId..':'..string.format('%.6f',loc.s); local node=locationNodes[key]
            if not node then
                for _,id in ipairs(graph.roadsById[roadId] and graph.roadsById[roadId].edges or {}) do
                    local e=graph.edges[id]
                    if abs(e.s0-loc.s)<EPS then node=e.from; break end
                    if abs(e.s1-loc.s)<EPS then node=e.to; break end
                end
                if not node then node=queryNode(loc.point) end
                locationNodes[key]=node
            end
            loc.node=node
        end
    end
    local cutsById,removed,splitOrder={},{},{}
    query.baseGraph=graph; query.removedEdges=removed
    for _,roadId in ipairs(roadIds) do local list=byRoad[roadId]
        for _,id in ipairs(graph.roadsById[roadId].edges) do
            local e=graph.edges[id]
            local cuts={{s=e.s0,node=e.from,point=e.a},{s=e.s1,node=e.to,point=e.b}}
            for _,loc in ipairs(list) do
                if loc.s>min(e.s0,e.s1)+EPS and loc.s<max(e.s0,e.s1)-EPS then cuts[#cuts+1]={s=loc.s,node=loc.node,point=loc.point} end
                work()
            end
            if #cuts>2 then
                table.sort(cuts,function(a,b) if e.forward then return a.s<b.s else return a.s>b.s end end)
                cutsById[id]=cuts; removed[id]=true; query.edges[id]=false; splitOrder[#splitOrder+1]=id
                local snapshot=query[distanceSnapshotKey]
                if snapshot then
                    snapshot.edges=snapshot.edges-1
                    if e.properties.highway==nil then snapshot.highway=snapshot.highway-1 end
                    if e.properties.surface==nil and e.properties.paved==nil then snapshot.surface=snapshot.surface-1 end
                end
            end
        end
    end
    local function writableNode(id)
        if rawget(query.nodes,id) then return end
        local source=graph.nodes[id]
        local node={id=id,point=source.point,out={},incoming={}}
        for _,edge in ipairs(source.out) do if not removed[edge] then node.out[#node.out+1]=edge end; work() end
        for _,edge in ipairs(source.incoming) do if not removed[edge] then node.incoming[#node.incoming+1]=edge end; work() end
        query.nodes[id]=node
    end
    local function writableRoad(id)
        local road=rawget(query.roadsById,id)
        if road then return road end
        road={}; for k,v in pairs(graph.roadsById[id]) do road[k]=v; work() end
        road.edges={}
        for _,edge in ipairs(graph.roadsById[id].edges) do if not removed[edge] then road.edges[#road.edges+1]=edge end; work() end
        query.roadsById[id]=road
        return road
    end
    local originalMap={}
    for _,id in ipairs(splitOrder) do
        work()
        local cuts=cutsById[id]
        do
            local edge=graph.edges[id]; local road=writableRoad(edge.roadId); originalMap[id]={}
            for i=1,#cuts-1 do
                local a,b=cuts[i],cuts[i+1]
                writableNode(a.node); writableNode(b.node)
                local created=addEdge(query,road,a.node,b.node,a.s,b.s,a.point,b.point,':q')
                if created then created.originalId=id; originalMap[id][#originalMap[id]+1]=created.id end
            end
        end
    end
    query.originalMap=originalMap
    return query
end
local function intervalEdges(graph,bound,reverse)
    local fromS,toS=bound.startS,bound.endS
    if reverse then fromS,toS=toS,fromS end
    local forward=toS>fromS; local out={}
    for _,id in ipairs(graph.roadsById[bound.roadId].edges) do
        local e=graph.edges[id]
        if e.forward==forward and min(e.s0,e.s1)>=min(fromS,toS)-EPS and max(e.s0,e.s1)<=max(fromS,toS)+EPS then out[#out+1]=id end
    end
    table.sort(out,function(a,b) if forward then return graph.edges[a].s0<graph.edges[b].s0 else return graph.edges[a].s0>graph.edges[b].s0 end end)
    local previous=fromS
    for _,id in ipairs(out) do if abs(graph.edges[id].s0-previous)>EPS then return nil end; previous=graph.edges[id].s1 end
    if #out==0 or abs(previous-toS)>EPS then return nil end
    return out
end
local function asSet(values)
    local out={}
    for k,v in pairs(values or {}) do if type(k)=='number' then out[v]=true elseif v then out[k]=true end end
    return out
end
local function segmentBlocked(a,b,block)
    if block.z~=nil and a.z~=block.z then return false end
    if block.radius and point(block) then local _,d=project(block,a,b); return d<=block.radius end
    local points=block.points or block.polygon
    if not points and finite(block.x1) and finite(block.y1) and finite(block.x2) and finite(block.y2) then points={{x=block.x1,y=block.y1},{x=block.x2,y=block.y1},{x=block.x2,y=block.y2},{x=block.x1,y=block.y2}} end
    if not points or #points<3 then return false end
    local function inside(p)
        local yes=false; local j=#points
        for i=1,#points do
            local c,d=points[i],points[j]
            if (c.y>p.y)~=(d.y>p.y) and p.x<(d.x-c.x)*(p.y-c.y)/(d.y-c.y)+c.x then yes=not yes end
            j=i
        end
        return yes
    end
    if inside(a) or inside(b) then return true end
    for i=1,#points do if cross(a,b,points[i],points[i%#points+1]) or overlap(a,b,points[i],points[i%#points+1]) then return true end end
    return false
end
local function nonnegative(v) return finite(v) and v>=0 end
local function angle(incoming,outgoing)
    if not incoming then return 0 end
    local ax,ay=incoming.b.x-incoming.a.x,incoming.b.y-incoming.a.y
    local bx,by=outgoing.b.x-outgoing.a.x,outgoing.b.y-outgoing.a.y
    local dot=ax*bx+ay*by; local det=ax*by-ay*bx
    local a
    if math.atan2 then a=math.atan2(det,dot)
    elseif dot>0 then a=math.atan(det/dot)
    elseif dot<0 then a=math.atan(det/dot)+(det>=0 and math.pi or -math.pi)
    elseif det>0 then a=math.pi/2 elseif det<0 then a=-math.pi/2 else a=0 end
    return a*180/math.pi
end
local function riskRate(edge,cost,propertyRate,unknownRate)
    if cost.riskSegments==nil then
        local rate=cost.riskPerTile or propertyRate
        return rate==nil and unknownRate or rate,rate~=nil and cost.riskKnown~=false,true
    end
    local segments=cost.riskSegments
    if type(segments)~='table' or #segments>4096 or not finite(cost.sourceS0) or not finite(cost.sourceS1)
        or abs(cost.sourceS1-cost.sourceS0)<EPS then return nil,false,false end
    local start=(edge.s0-cost.sourceS0)/(cost.sourceS1-cost.sourceS0)
    local finish=(edge.s1-cost.sourceS0)/(cost.sourceS1-cost.sourceS0)
    local low,high=min(start,finish),max(start,finish)
    if low < -EPS or high > 1+EPS or high-low<EPS then return nil,false,false end
    low,high=max(0,low),min(1,high)
    local total,covered,known,available=0,0,true,true
    local previous=0
    for _,segment in ipairs(segments) do
        if type(segment)~='table' or not finite(segment.t0) or not finite(segment.t1)
            or segment.t0<previous-EPS or segment.t1<=segment.t0 or segment.t1>1+EPS
            or segment.riskPerTile~=nil and not nonnegative(segment.riskPerTile) then return nil,false,false end
        previous=segment.t1
        local overlap=max(0,min(high,segment.t1)-max(low,segment.t0))
        if overlap>0 then
            local rate=segment.riskPerTile
            if rate==nil then rate=propertyRate or unknownRate; known=false end
            if segment.assumed then known=false end
            if rate==nil then available=false else total=total+overlap*rate end
            covered=covered+overlap
        end
    end
    if abs(covered-(high-low))>EPS then return nil,false,true end
    if not available then return nil,false,true end
    return total/(high-low),known,true
end
local function noValues(value)
    if value==nil then return true end
    if type(value)~='table' or getmetatable(value)~=nil then return false end
    for _ in pairs(value) do return false end
    return true
end
local function distanceCosts(graph,plan,context,choices)
    local snapshot=graph[distanceSnapshotKey]
    local settings=plan.settings or {}; local objective=settings.objective or 'distance'
    if not snapshot or not snapshot.eligible or objective~='distance' and objective~='shortest'
        or not noValues(context.edgeCosts) or not noValues(context.travelModel) or not noValues(context.fuelModel)
        or not noValues(context.riskModel) or not noValues(context.restrictions) or not noValues(context.turnRestrictions)
        or context.secondsPerTile~=nil or not noValues(choices)
        or settings.respectManualBlocks~=false and not noValues(plan.blocks)
        or not noValues(settings.excludedSurfaces) or not noValues(settings.excludedRegions)
        or settings.avoidHighways~=nil and settings.avoidHighways~='off'
        or settings.surfaceRule~=nil and settings.surfaceRule~='any'
        or settings.requireKnownClearance and (context.vehicle or plan.vehicleProfile or {}).minWidth then return nil end
    local factor=settings.preferredRoadFactor or 0.8
    if not finite(factor) or factor<0 or factor>1 or not nonnegative(settings.avoidRoadPenaltyPerTile or 1)
        or settings.unknownRiskPerTile~=nil and not nonnegative(settings.unknownRiskPerTile) then return nil end
    local costs=setmetatable({},{__index=function(values,id)
        local edge=graph.edges[id]
        local rate=settings.unknownRiskPerTile
        local value={distance=edge.distance,cost=edge.distance,time=nil,fuel=nil,risk=rate and edge.distance*rate or nil,
            riskKnown=false,timeIncludesOrdinaryTurns=false,fuelIncludesOrdinaryManeuvers=false}
        rawset(values,id,value); return value
    end})
    return {edges=costs,blocked={},modifiers={},runtimeHard={},objective='distance',
        unknown={time=snapshot.edges,fuel=snapshot.edges,risk=settings.unknownRiskPerTile==nil and snapshot.edges or 0,
            width=snapshot.edges,highway=snapshot.highway,surface=snapshot.surface},weights=settings.weights or {distance=1,time=1,fuel=1,risk=1},
        scales=settings.normalizers or {},settings=settings,context=context}
end
local function completeQueryEdges(graph)
    if not graph.baseGraph then return end
    local ids={}
    for _,id in ipairs(graph.baseGraph.edgeIds) do if not graph.removedEdges[id] then ids[#ids+1]=id end; work() end
    for _,id in ipairs(graph.edgeIds) do ids[#ids+1]=id; work() end
    graph.edgeIds=ids; graph.baseGraph=nil
end
local function prepareCosts(graph,plan,context,choices)
    local lazy=distanceCosts(graph,plan,context,choices)
    if lazy then return lazy end
    completeQueryEdges(graph)
    local settings=plan.settings or {}; local restrictions=context.restrictions or {}; local vehicle=context.vehicle or plan.vehicleProfile or {}
    local costs,blocked,unknown={}, {}, {time=0,fuel=0,risk=0,width=0,highway=0,surface=0}
    local runtimeSurfaces=asSet(restrictions.excludedSurfaces); local runtimeRegions=asSet(restrictions.excludedRegions)
    local excludedSurface=asSet(settings.excludedSurfaces or restrictions.excludedSurfaces)
    local excludedRegions=asSet(settings.enforceRegions==false and {} or settings.excludedRegions or restrictions.excludedRegions)
    for k in pairs(asSet(restrictions.excludedSurfaces)) do excludedSurface[k]=true end
    for k in pairs(asSet(restrictions.excludedRegions)) do excludedRegions[k]=true end
    local closed=asSet(restrictions.closedRoads); local modifiers,runtimeHard={},{}; local indices=stopIds(plan)
    for _,choice in ipairs(choices) do
        if choice.bound then
            local legIndex=indices[choice.toStopId]; local own=modifiers[legIndex] or {}; modifiers[legIndex]=own
            for _,id in ipairs(graph.roadsById[choice.bound.roadId].edges) do
                local e=graph.edges[id]
                local anchorForward=choice.bound.endS>choice.bound.startS
                local permittedDirection=choice.direction=='either' or choice.direction=='forward' and e.forward==anchorForward or choice.direction=='reverse' and e.forward~=anchorForward
                if permittedDirection and min(e.s0,e.s1)>=min(choice.bound.startS,choice.bound.endS)-EPS and max(e.s0,e.s1)<=max(choice.bound.startS,choice.bound.endS)+EPS then
                    local modifier=own[id] or {}; own[id]=modifier
                    if choice.mode=='prefer' then modifier.prefer=true elseif choice.mode=='avoid' then modifier.avoid=choice end
                    if choice.exception and choice.exception.approved==true then modifier.exception=choice.exception end
                end
            end
        end
    end
    local objective=settings.objective or 'distance'
    if objective=='shortest' then objective='distance' elseif objective=='fastest' then objective='time' elseif objective=='exposure' then objective='risk' end
    local weights=settings.weights or {distance=1,time=1,fuel=1,risk=1}; local scales=settings.normalizers or {}
    if objective~='distance' and objective~='time' and objective~='fuel' and objective~='risk' and objective~='balanced' then return nil,fail('invalid_objective','Unknown routing objective') end
    if objective=='balanced' then
        local sum=0
        for _,k in ipairs({'distance','time','fuel','risk'}) do
            local w=weights[k] or 0; if not nonnegative(w) or scales[k]~=nil and (not finite(scales[k]) or scales[k]<=0) then return nil,fail('invalid_weights','Balanced weights and normalization scales must be nonnegative and positive respectively') end
            sum=sum+w
        end
        if sum==0 then return nil,fail('invalid_weights','Balanced routing needs at least one positive weight') end
    end
    for _,id in ipairs(graph.edgeIds) do
        work(); local e=graph.edges[id]; local p=e.properties or {}; local ec=(context.edgeCosts or {})[e.originalId or id] or (context.edgeCosts or {})[e.roadId] or {}
        local reason
        local highway=settings.avoidHighways or 'off'
        if p.closed==true or p.access==false or closed[e.roadId] or closed[e.originalId or id] then reason='closed' end
        if (highway=='exclude' or restrictions.excludeHighways) and p.highway==true then reason='highway_excluded' end
        if excludedSurface[p.surface] then reason='surface_excluded' end
        if excludedRegions[p.regionId] then reason='region_excluded' end
        if p.highway==nil then unknown.highway=unknown.highway+1 end
        if p.surface==nil and p.paved==nil then unknown.surface=unknown.surface+1 end
        if settings.surfaceRule=='paved_only' and p.paved~=true and p.surface~='paved' then reason=p.paved==nil and p.surface==nil and 'surface_unknown' or 'surface_excluded' end
        if vehicle.minWidth and e.width and e.width<vehicle.minWidth then reason='vehicle_width' end
        if vehicle.height and p.clearance and p.clearance<vehicle.height then reason='vehicle_clearance' end
        if vehicle.mass and p.maxMass and p.maxMass<vehicle.mass then reason='vehicle_mass' end
        if vehicle.towing and p.noTrailers then reason='trailer_restriction' end
        if not e.width then unknown.width=unknown.width+1; if settings.requireKnownClearance and vehicle.minWidth then reason='unknown_width' end end
        for _,block in ipairs(settings.respectManualBlocks==false and {} or plan.blocks or {}) do if segmentBlocked(e.a,e.b,block) then reason='manual_block' end end
        for _,block in ipairs(restrictions.blocks or {}) do if segmentBlocked(e.a,e.b,block) then reason='runtime_block' end end
        runtimeHard[id]=p.closed==true or p.access==false or closed[e.roadId] or closed[e.originalId or id] or restrictions.excludeHighways and p.highway==true or runtimeSurfaces[p.surface] or runtimeRegions[p.regionId]
        blocked[id]=reason
        local tr=context.travelModel or {}; local fm=context.fuelModel or {}; local rm=context.riskModel or {}
        local sr=ec.secondsPerTile or p.secondsPerTile or tr.secondsPerTile or context.secondsPerTile
        local fr=ec.fuelPerTile or p.fuelPerTile or fm.fuelPerTile
        local rr,riskKnown,riskValid=riskRate(e,ec,p.riskPerTile,rm.unknownPerTile or settings.unknownRiskPerTile)
        if not riskValid then return nil,fail('invalid_risk_model','Risk segments do not match their source road edge',{edgeId=id}) end
        if sr~=nil and not nonnegative(sr) or fr~=nil and not nonnegative(fr) or rr~=nil and not nonnegative(rr) then return nil,fail('negative_cost','Invalid or negative travel, fuel or risk rate',{edgeId=id}) end
        local c={distance=e.distance,time=sr and e.distance*sr or nil,fuel=fr and e.distance*fr or nil,risk=rr and e.distance*rr or nil,riskKnown=riskKnown,
            timeIncludesOrdinaryTurns=ec.secondsPerTile~=nil and ec.timeIncludesOrdinaryTurns==true
                or ec.secondsPerTile==nil and p.secondsPerTile==nil and tr.includesTurns==true,
            fuelIncludesOrdinaryManeuvers=ec.fuelPerTile~=nil and ec.fuelIncludesOrdinaryManeuvers==true
                or ec.fuelPerTile==nil and p.fuelPerTile==nil and fm.includesManeuvers==true}
        if not reason then
            for _,k in ipairs({'time','fuel','risk'}) do if c[k]==nil then unknown[k]=unknown[k]+1 end end
        end
        local sum=0
        if objective=='balanced' then
            for _,k in ipairs({'distance','time','fuel','risk'}) do local w=weights[k] or 0; if w>0 and c[k]~=nil then sum=sum+w*c[k]/(scales[k] or 1) end end
        else sum=c[objective] or 0 end
        if highway=='prefer' and p.highway then sum=sum*(settings.highwayPenaltyFactor or 2) end
        if settings.surfaceRule=='prefer_paved' and p.paved==false then sum=sum*(settings.unpavedPenaltyFactor or 1.5) end
        if not nonnegative(sum) then return nil,fail('negative_cost','Every effective route cost must be nonnegative') end
        c.cost=sum; costs[id]=c
    end
    for _,k in ipairs({'time','fuel','risk'}) do
        if unknown[k]>0 and (objective==k or objective=='balanced' and (weights[k] or 0)>0) then return nil,fail('objective_unavailable','The '..k..' objective has incomplete cost coverage. Supply a meaningful compatible model or select another objective.',{component=k,unknownEdges=unknown[k]}) end
    end
    if settings.avoidHighways=='exclude' and unknown.highway>0 then return nil,fail('restriction_unavailable','Highway exclusion cannot be verified because road classifications are missing',{unknownEdges=unknown.highway}) end
    local factor=settings.preferredRoadFactor or 0.8
    if not finite(factor) or factor<0 or factor>1 or not nonnegative(settings.avoidRoadPenaltyPerTile or 1) then return nil,fail('invalid_preference','Road preference factors and penalties must be nonnegative, with discounts at most one') end
    return {edges=costs,blocked=blocked,modifiers=modifiers,runtimeHard=runtimeHard,objective=objective,unknown=unknown,weights=weights,scales=scales,settings=settings,context=context}
end
local function effectiveCost(model,id,legIndex)
    local reason=model.blocked[id]; local modifier=(model.modifiers[legIndex] or {})[id]
    if modifier and modifier.avoid and modifier.avoid.hard~=false then reason='road_avoided' end
    local exception=modifier and modifier.exception
    if exception and not model.runtimeHard[id] and ({highway_excluded=true,surface_excluded=true,region_excluded=true,road_avoided=true})[reason] and (exception.reasons or {})[reason]==true then reason=nil end
    if reason then return nil,reason end
    local components=model.edges[id]
    for _,component in ipairs({'time','fuel','risk'}) do
        if components[component]==nil and (model.objective==component or model.objective=='balanced' and (model.weights[component] or 0)>0) then return nil,'objective_unavailable' end
    end
    local cost=components.cost
    if modifier then
        if modifier.prefer then cost=cost*(model.settings.preferredRoadFactor or 0.8) end
        if modifier.avoid and modifier.avoid.hard==false then cost=cost+(model.settings.avoidRoadPenaltyPerTile or 1)*components.distance end
    end
    return cost
end
local function turnCost(graph,model,incomingId,outgoingId)
    if not incomingId then return 0,0,0 end
    local incoming=graph.edges[incomingId]; local outgoing=graph.edges[outgoingId]
    if not incoming then return nil end
    local raw=(model.context.turnRestrictions or {})[incoming.originalId or incoming.id]
    local rule=raw and raw[outgoing.originalId or outgoing.id]
    if rule==false or type(rule)=='table' and rule.forbidden then return nil end
    local a=abs(angle(incoming,outgoing)); local settings=model.settings
    if a>165 and settings.allowUTurns==false then return nil end
    local base=type(rule)=='table' and rule.cost or (a>165 and settings.uTurnPenaltyCost or a>30 and settings.turnPenaltyCost) or 0
    local components=model.edges[outgoingId]
    local seconds
    if type(rule)=='table' then seconds=rule.seconds end
    if seconds==nil then seconds=components.timeIncludesOrdinaryTurns and 0 or (a>165 and settings.uTurnSeconds or a>30 and settings.turnSeconds) or 0 end
    local fuel
    if type(rule)=='table' then fuel=rule.fuel end
    if fuel==nil then fuel=components.fuelIncludesOrdinaryManeuvers and 0 or (a>165 and settings.uTurnFuel or a>30 and settings.turnFuel) or 0 end
    if not nonnegative(base) or not nonnegative(seconds) or not nonnegative(fuel) then JobBoundary.fail('Negative turn cost is forbidden') end
    if model.objective=='time' then base=base+seconds
    elseif model.objective=='fuel' then base=base+fuel
    elseif model.objective=='balanced' then base=base+seconds*(model.weights.time or 0)/(model.scales.time or 1)+fuel*(model.weights.fuel or 0)/(model.scales.fuel or 1) end
    return base,seconds,fuel
end
local function heapPush(heap,item)
    local i=#heap+1
    while i>1 do local p=floor(i/2); if heap[p].cost<=item.cost then break end; heap[i]=heap[p]; i=p end
    heap[i]=item
end
local function heapPop(heap)
    local root=heap[1]; local tail=table.remove(heap)
    if #heap>0 then
        local i=1
        while i*2<=#heap do
            local c=i*2; if c<#heap and heap[c+1].cost<heap[c].cost then c=c+1 end
            if tail.cost<=heap[c].cost then break end
            heap[i]=heap[c]; i=c
        end
        heap[i]=tail
    end
    return root
end
local function stateKey(node,incoming,stage,alternative,progress)
    return node..'|'..tostring(incoming or '')..'|'..stage..'|'..(alternative or 0)..'|'..(progress or 0)
end
local function advanceRoad(stage,alternative,progress,edgeId)
    if alternative>0 then
        local sequence=stage.alternatives[alternative]
        if sequence[progress+1]==edgeId then
            progress=progress+1
            return progress==#sequence,alternative,progress,true
        end
    end
    for ai,sequence in ipairs(stage.alternatives) do
        if sequence[1]==edgeId then return #sequence==1,ai,1,false end
    end
    return false,0,0,false
end
local function search(graph,model,startNode,incoming,stages,goalIncoming,maxStates,goalOutgoing,retainedBoundary)
    local heap,dist,states,parents={},{},{},{}
    local initial={node=startNode,incoming=incoming,stage=1,alternative=0,progress=0,cost=0}
    initial.key=stateKey(initial.node,initial.incoming,1,0,0); dist[initial.key]=0; states[initial.key]=initial; heapPush(heap,initial)
    local expanded,transitions=0,0
    local function offer(state,previous,edgeId,turnSeconds,turnFuel,turnObjectiveCost)
        state.key=stateKey(state.node,state.incoming,state.stage,state.alternative,state.progress)
        if dist[state.key]==nil or state.cost<dist[state.key] then
            if not dist[state.key] then expanded=expanded+1; if expanded>maxStates then JobBoundary.fail('Expanded route-state limit exceeded') end end
            dist[state.key]=state.cost; states[state.key]=state; parents[state.key]={previous=previous,edgeId=edgeId,turnSeconds=turnSeconds or 0,turnFuel=turnFuel or 0,turnObjectiveCost=turnObjectiveCost or 0}; heapPush(heap,state)
        end
    end
    local function finish(current)
        local path={}; local cursor=current.key
        while parents[cursor] do
            local p=parents[cursor]
            if p.edgeId then path[#path+1]={edgeId=p.edgeId,stage=states[p.previous].stage,turnSeconds=p.turnSeconds,turnFuel=p.turnFuel,turnObjectiveCost=p.turnObjectiveCost} end
            cursor=p.previous
        end
        local ordered={}; for i=#path,1,-1 do ordered[#ordered+1]=path[i] end
        return {path=ordered,cost=current.cost,lastIncoming=current.incoming,states=expanded,transitions=transitions,boundary=current.boundary}
    end
    local function completesRetainedTail(current)
        local index,alternative,progress,node=current.stage,current.alternative,current.progress,current.node
        for _,edgeId in ipairs(retainedBoundary.edges) do
            work()
            local stage=stages[index]
            if stage and stage.kind=='road' then
                local complete
                complete,alternative,progress=advanceRoad(stage,alternative,progress,edgeId)
                if complete then index=index+1; alternative=0; progress=0 end
            end
            node=graph.edges[edgeId].to
            stage=stages[index]
            if stage and stage.kind=='stop' and node==stage.node then index=index+1 end
        end
        local stage=stages[index]
        if stage and stage.kind=='stop' and node==stage.node then index=index+1 end
        return not stages[index] and node==stages[#stages].node
    end
    while #heap>0 do
        work(); local current=heapPop(heap)
        if current.cost==dist[current.key] then
            if retainedBoundary and current.node==retainedBoundary.node and current.incoming==goalIncoming and completesRetainedTail(current) then return finish(current) end
            local stage=stages[current.stage]
            if not stage and not retainedBoundary then
                if current.stage==#stages+2 then return finish(current) end
                if not goalIncoming or current.incoming==goalIncoming then
                    if goalOutgoing then
                        local tc,ts,tf=turnCost(graph,model,current.incoming,goalOutgoing)
                        if tc then offer({node=current.node,incoming=current.incoming,stage=current.stage+1,alternative=0,progress=0,cost=current.cost+tc,boundary={cost=tc,seconds=ts,fuel=tf,outgoing=goalOutgoing}},current.key) end
                    else return finish(current) end
                end
            elseif stage and stage.kind=='stop' and current.node==stage.node then
                offer({node=current.node,incoming=current.incoming,stage=current.stage+1,alternative=0,progress=0,cost=current.cost},current.key)
            end
            if stage and stage.kind=='retained' then
                local edgeId=stage.edges[current.progress+1]
                if not edgeId then
                    offer({node=current.node,incoming=current.incoming,stage=current.stage+1,alternative=0,progress=0,cost=current.cost},current.key)
                else
                    work(); transitions=transitions+1
                    local edge=graph.edges[edgeId]; local edgeCost=effectiveCost(model,edgeId,stage.legIndex)
                    local tc,ts,tf=turnCost(graph,model,current.incoming,edgeId)
                    if edge.from==current.node and edgeCost and tc then
                        local done=current.progress+1==#stage.edges
                        offer({node=edge.to,incoming=edgeId,stage=done and current.stage+1 or current.stage,alternative=0,
                            progress=done and 0 or current.progress+1,cost=current.cost+edgeCost+tc},current.key,edgeId,ts,tf,tc)
                    end
                end
            elseif stage then
                for _,edgeId in ipairs(graph.nodes[current.node].out) do
                    work(); transitions=transitions+1
                    local edgeCost=effectiveCost(model,edgeId,stage.legIndex)
                    if edgeCost then
                        local tc,ts,tf=turnCost(graph,model,current.incoming,edgeId)
                        if tc then
                            local e=graph.edges[edgeId]; local cost=current.cost+edgeCost+tc
                            local nextStage,alt,progress=current.stage,0,0
                            if stage.kind=='road' then
                                local complete,continued
                                complete,alt,progress,continued=advanceRoad(stage,current.alternative,current.progress,edgeId)
                                if continued then
                                    if complete then nextStage=current.stage+1; alt=0; progress=0 end
                                elseif complete or alt>0 then
                                    offer({node=e.to,incoming=edgeId,stage=complete and current.stage+1 or current.stage,alternative=complete and 0 or alt,progress=complete and 0 or progress,cost=cost},current.key,edgeId,ts,tf,tc)
                                    alt=0; progress=0
                                end
                            end
                            offer({node=e.to,incoming=edgeId,stage=nextStage,alternative=alt,progress=progress,cost=cost},current.key,edgeId,ts,tf,tc)
                        end
                    end
                end
            end
        end
    end
    return nil,{states=expanded,transitions=transitions}
end

local function legId(from,to) return 'leg-'..tostring(from or 'origin')..'>'..to end
local function pending(context,id,kind)
    local e=context.execution or {}; local values=kind=='road' and e.roadProgress or e.reached
    local value=values and values[id]
    if kind=='road' then return not (value==true or type(value)=='table' and (value.satisfied==true or value.skipped==true)) end
    return not value and not (e.skipped or {})[id]
end
local function mapIncoming(graph,id,node)
    if not id then return nil end
    if type(id)=='table' then
        for _,candidate in ipairs(graph.nodes[node].incoming) do
            local edge=graph.edges[candidate]
            if edge.roadId==id.roadId and edge.forward==id.forward and (not id.originalId or (edge.originalId or edge.id)==id.originalId) then return candidate end
        end
        return nil
    end
    if graph.edges[id] and graph.edges[id].to==node then return id end
    for _,candidate in ipairs(graph.originalMap[id] or {}) do if graph.edges[candidate].to==node then return candidate end end
end
local function edgeParts(graph,old)
    if not old then return nil end
    local parts={}
    for _,id in ipairs(graph.roadsById[old.roadId] and graph.roadsById[old.roadId].edges or {}) do
        local edge=graph.edges[id]
        if edge.forward==old.forward and min(edge.s0,edge.s1)>=min(old.s0,old.s1)-EPS and max(edge.s0,edge.s1)<=max(old.s0,old.s1)+EPS then parts[#parts+1]=id end
    end
    table.sort(parts,function(a,b) if old.forward then return graph.edges[a].s0<graph.edges[b].s0 else return graph.edges[a].s0>graph.edges[b].s0 end end)
    local expected=old.s0
    for _,id in ipairs(parts) do if abs(graph.edges[id].s0-expected)>EPS then return nil end; expected=graph.edges[id].s1 end
    if #parts==0 or abs(expected-old.s1)>EPS then return nil end
    return parts
end
local function matchEdge(graph,old)
    local parts=edgeParts(graph,old); return parts and parts[#parts]
end
local function sequenceInPath(edges,bound,direction,startIndex)
    local expected=direction=='reverse' and bound.endS or bound.startS
    local finish=direction=='reverse' and bound.startS or bound.endS
    local forward=finish>expected; local started=false; local first
    for i=startIndex or 1,#edges do
        local e=edges[i]
        if e.roadId==bound.roadId and e.forward==forward and abs(e.s0-expected)<EPS then
            if not started then first=i end
            started=true; expected=e.s1
            if abs(expected-finish)<EPS then return first,i end
            if (forward and expected>finish+EPS) or (not forward and expected<finish-EPS) then started=false; expected=direction=='reverse' and bound.endS or bound.startS end
        elseif started then started=false; expected=direction=='reverse' and bound.endS or bound.startS end
    end
end
local function addMetrics(total,c,ts,tf)
    total.distance=total.distance+c.distance
    for _,k in ipairs({'time','fuel','risk'}) do
        if total[k]~=nil then if c[k]==nil then total[k]=nil else total[k]=total[k]+c[k] end end
    end
    if total.time~=nil then total.time=total.time+(ts or 0) end
    if total.fuel~=nil then total.fuel=total.fuel+(tf or 0) end
    total.cost=total.cost+c.cost
end
local function emptyMetrics() return {distance=0,time=0,fuel=0,risk=0,cost=0} end
local function pathLeg(graph,model,path,from,to,stop,index,incoming)
    local leg={id=legId(from,to),index=index,fromStopId=from,toStopId=to,edges={},edgeIds={},geometry={},costBreakdown=emptyMetrics(),obligations={},incomingEdge=incoming}
    for _,step in ipairs(path) do
        local e=graph.edges[step.edgeId]; local c=copy(model.edges[step.edgeId]); c.cost=effectiveCost(model,step.edgeId,index)
        local edge=copy(e); edge.originalId=e.originalId or e.id; edge.cost=copy(c); edge.turnSeconds=step.turnSeconds or 0; edge.turnFuel=step.turnFuel or 0; edge.turnObjectiveCost=step.turnObjectiveCost or 0
        leg.edges[#leg.edges+1]=edge; leg.edgeIds[#leg.edgeIds+1]=edge.id
        if #leg.geometry==0 then leg.geometry[1]=copy(e.a) end
        leg.geometry[#leg.geometry+1]=copy(e.b)
        addMetrics(leg.costBreakdown,c,step.turnSeconds,step.turnFuel); leg.costBreakdown.cost=leg.costBreakdown.cost+(step.turnObjectiveCost or 0)
    end
    leg.distanceTiles=leg.costBreakdown.distance; leg.expectedSeconds=leg.costBreakdown.time; leg.fuel=leg.costBreakdown.fuel; leg.risk=leg.costBreakdown.risk; leg.cost=leg.costBreakdown.cost
    leg.startPoint=leg.edges[1] and copy(leg.edges[1].a); leg.endPoint=leg.edges[#leg.edges] and copy(leg.edges[#leg.edges].b)
    leg.lastIncoming=leg.edgeIds[#leg.edgeIds] or incoming
    leg.target=copy(stop.target); leg.approach=copy(stop.approach); leg.durationSeconds=stop.durationSeconds or 0
    leg.offNetwork=leg.endPoint and distance(leg.endPoint,stop.approach or stop.target)>0.5 or false
    if leg.offNetwork then leg.finalGuidance={kind='off_network_bearing',from=copy(leg.endPoint),to=copy(stop.target),drivable=false} end
    return leg
end
local function revalueBoundary(legs,index,boundary,incoming)
    if not index or not boundary then return end
    local suffix=copy(legs[index]); legs[index]=suffix
    local edge=suffix.edges[1]
    local secondsDelta=boundary.seconds-(edge.turnSeconds or 0); local fuelDelta=boundary.fuel-(edge.turnFuel or 0); local costDelta=boundary.cost-(edge.turnObjectiveCost or 0)
    if suffix.expectedSeconds~=nil then suffix.expectedSeconds=suffix.expectedSeconds+secondsDelta; suffix.costBreakdown.time=suffix.expectedSeconds end
    if suffix.fuel~=nil then suffix.fuel=suffix.fuel+fuelDelta; suffix.costBreakdown.fuel=suffix.fuel end
    suffix.cost=suffix.cost+costDelta; suffix.costBreakdown.cost=suffix.cost
    edge.turnSeconds=boundary.seconds; edge.turnFuel=boundary.fuel; edge.turnObjectiveCost=boundary.cost
    suffix.incomingEdge=incoming; suffix.boundaryRevalidated=true
    suffix.boundaryChanged=abs(secondsDelta)>EPS or abs(fuelDelta)>EPS or abs(costDelta)>EPS
    suffix.signature=signature({suffix.signature,incoming,boundary})
end
local function maneuvers(legs)
    local out={}; local accumulated=0; local previous
    for _,leg in ipairs(legs) do
        for i,e in ipairs(leg.edges or {}) do
            if previous then
                local a=angle(previous,e); local kind=abs(a)>165 and 'u_turn' or abs(a)>30 and (a>0 and 'right' or 'left') or nil
                if kind then out[#out+1]={kind=kind,angleDegrees=a,point=copy(e.a),distanceFromStart=accumulated,legId=leg.id,edgeId=e.id,roadName=e.name or '',incomingEdge=previous.id} end
            end
            accumulated=accumulated+e.distance; previous=e
        end
        out[#out+1]={kind='arrive',point=copy(leg.endPoint or leg.target),distanceFromStart=accumulated,legId=leg.id,stopId=leg.toStopId,offNetwork=leg.offNetwork}
    end
    return out
end
local function modelSignature(plan,context,graph)
    local actual=context.vehicle or {}
    return signature({graph=graph.signature,settings=plan.settings,vehicle=plan.vehicleProfile,blocks=plan.blocks,
        actualVehicle={minWidth=actual.minWidth,height=actual.height,mass=actual.mass,towing=actual.towing},
        travel=context.travelModel,fuel=context.fuelModel,risk=context.riskModel,
        costs=context.edgeCosts,turns=context.turnRestrictions,restrictions=context.restrictions,material=context.materialSignature})
end
function Routing.effectiveOrigin(plan,context)
    context=context or {}
    if plan.origin.mode=='fixed' and not context.execution then return plan.origin.point,'fixed' end
    return context.position or context.currentPosition or plan.origin.point,'current'
end
local function departureContext(graph,plan,context)
    return context.departureSignature or signature({scope=context.scopeId,model=modelSignature(plan,context,graph)})
end
local function sameDeparturePoint(a,b)
    return type(a)=='table' and type(b)=='table' and a.x==b.x and a.y==b.y and a.z==b.z and a.mapId==b.mapId and a.roadId==b.roadId
end
function Routing.departureCurrent(graph,plan,context,departure)
    if not departure or not Routing.canReuseGraph(graph) then return false end
    local origin,kind=Routing.effectiveOrigin(plan,context)
    return departure.planId==plan.id and departure.planRevision==plan.revision
        and departure.graphSignature==graph.signature and departure.contextSignature==departureContext(graph,plan,context)
        and departure.originKind==kind and sameDeparturePoint(departure.origin,origin)
end
local function departureOptions(graph,plan,context,origin,kind,candidates)
    local out={origin=copy(origin),originKind=kind,planId=plan.id,planRevision=plan.revision,
        graphSignature=graph.signature,contextSignature=departureContext(graph,plan,context),candidates={},overflow=false}
    if origin.z==nil then out.reason='The departure floor is unknown. Review the origin coordinates before choosing a road.'; return out end
    table.sort(candidates,function(a,b)
        if a.distance~=b.distance then return a.distance<b.distance end
        if a.roadId~=b.roadId then return a.roadId<b.roadId end
        return a.s<b.s
    end)
    local seen={}
    for _,candidate in ipairs(candidates) do
        work()
        local inferred=candidate.z==nil and graph.settings.inferCrossings==true and origin.z==0
        if candidate.z==origin.z or inferred then
            local projections=seen[candidate.roadId] or {}; seen[candidate.roadId]=projections
            local duplicate=false
            for _,s in ipairs(projections) do if abs(s-candidate.s)<EPS then duplicate=true; break end end
            if not duplicate then
                projections[#projections+1]=candidate.s
                if #out.candidates==8 then out.overflow=true; break end
                local road=graph.roadsById[candidate.roadId]; local segment=graph.segments[candidate.segmentId]
                local row={roadId=candidate.roadId,sourceId=road.sourceId,mapSignature=road.mapSignature,
                    z=candidate.z,inferredLevel=inferred or nil,point=copy(candidate.point),s=candidate.s,distance=candidate.distance,
                    label=tostring(road.name or candidate.roadId):sub(1,256),
                    direction=(road.properties or {}).direction or (road.properties or {}).oneway,
                    segment={copy(segment.a),copy(segment.b)}}
                row.id=tostring(#out.candidates+1)..':'..signature({graph.signature,row.roadId,row.sourceId,row.mapSignature,row.z,row.s,row.point})
                out.candidates[#out.candidates+1]=row
            end
        end
    end
    if out.overflow then out.reason='More than eight nearby departure projections are available. Move closer to the intended road or review a fixed origin.' end
    if #out.candidates==0 then out.reason=out.reason or 'No nearby road has a compatible departure floor under the current inference policy.' end
    return out
end
local function legIntent(plan,index,choices,context)
    local stop=plan.stops[index]; local previous=plan.stops[index-1]
    local own={}
    for _,r in ipairs(choices) do
        if r.toStopId==stop.id and (r.fromStopId or 'origin')==(previous and previous.id or 'origin') then
            own[#own+1]={id=r.id,mode=r.mode,direction=r.direction,order=r.order,anchor=r.anchor,hard=r.hard,exception=r.exception,bound=r.bound,
                pending=r.mode=='must' and pending(context,r.id,'road') or nil}
        end
    end
    return signature({from=previous and {id=previous.id,target=previous.target,approach=previous.approach} or plan.origin,
        to={id=stop.id,target=stop.target,approach=stop.approach},roads=own})
end
local function calculationConflict(plan,graph,conflicts,inputSignature)
    return {planRevision=plan.revision,signature=inputSignature,graphSignature=graph and graph.signature,legs={},maneuvers={},geometry={},distanceTiles=0,
        coverage=graph and copy(graph.coverage) or {},exactness='unavailable',conflicts=conflicts,feasible=false,alternatives={}}
end
function Routing.calculateJob(graph,plan,context,editScope,previous)
    local automatic=editScope==nil
    context=context or {}; editScope=copy(editScope or {kind='all'})
    local inputSignature=signature({graph and graph.signature,plan and plan.id,plan and plan.revision,context.materialSignature,context.position,context.departureReceipt,editScope})..'-'..tostring(context)
    return job('route-calculate',50,inputSignature,function(budget)
        local departureReceipt
        local function rejected(value,source,conflicts,sig)
            local result=calculationConflict(value,source,conflicts,sig)
            if departureReceipt then
                if not NativeRoadCache.verify(source,budget) then return calculationConflict(value,source,{fail('native_source_unavailable','The cached native source or map permission changed. Refresh native roads before calculating.')},sig) end
                result.departureReceipt=copy(departureReceipt)
            end
            return result
        end
        if not NativeRoadCache.fence(graph) then return rejected(plan or {},graph,{fail('native_source_unavailable','The cached native source or map permission changed. Refresh native roads before calculating.')},inputSignature) end
        local valid,why=Routing.validatePlan(plan,work)
        if not valid then return rejected(plan or {},graph,{fail('invalid_plan',why)},inputSignature) end
        if not graph or not graph.signature then return rejected(plan,graph,{fail('missing_graph','No usable road graph is available')},inputSignature) end
        plan=copy(plan); plan.settings=normalizedSettings(plan.settings)
        if #plan.stops==0 then return rejected(plan,graph,{fail('empty_plan','Add a destination before calculating')},inputSignature) end
        local origin,originKind=Routing.effectiveOrigin(plan,context)
        if not point(origin) then return rejected(plan,graph,{fail('missing_origin','Current player position is unavailable')},inputSignature) end
        local returnStop
        if plan.settings.returnToOrigin==true then
            local returnOrigin=(context.execution or {}).tripOrigin or origin
            returnStop={id='return-origin',target=copy(returnOrigin),label='Return to origin',note='',durationSeconds=0,optional=false,locked=true,dependsOn={},originReturn=true}
            plan=copy(plan); plan.stops[#plan.stops+1]=returnStop
        end
        local choices,warnings=Routing.bindChoices(graph,plan.roads)
        local conflicts={}
        for _,r in ipairs(choices) do
            if not relationValid(plan,r) then conflicts[#conflicts+1]=fail('road_relation_needs_review','A road choice no longer has its original neighboring stops',{choiceId=r.id})
            elseif r.binding~='matched' then conflicts[#conflicts+1]=fail('road_needs_review','The saved road choice has no unique compatible binding',{choiceId=r.id}) end
        end
        if #conflicts>0 then return rejected(plan,graph,conflicts,inputSignature) end
        local maxSnap=(plan.settings or {}).maxSnapDistance or 35
        if not finite(maxSnap) or maxSnap<=0 or maxSnap>10000 then return rejected(plan,graph,{fail('invalid_snap','Approach distance is outside the supported bounds')},inputSignature) end
        local locations,stops={},{}
        local originLocation,err,candidates=indexedNearest(graph,origin,maxSnap,true)
        if candidates then
            local departure=departureOptions(graph,plan,context,origin,originKind,candidates)
            local receipt=context.departureReceipt
            if not departure.overflow and Routing.departureCurrent(graph,plan,context,receipt) then
                for _,candidate in ipairs(departure.candidates) do
                    if candidate.id==receipt.candidateId and candidate.roadId==receipt.roadId and candidate.s==receipt.s
                        and sameDeparturePoint(candidate.point,receipt.point) and candidate.z==receipt.z
                        and candidate.sourceId==receipt.sourceId and candidate.mapSignature==receipt.mapSignature then
                        originLocation={roadId=candidate.roadId,s=candidate.s,point=copy(candidate.point),distance=candidate.distance,
                            z=candidate.z,inferredLevel=candidate.inferredLevel}
                        departureReceipt=copy(candidate); departureReceipt.candidateId=candidate.id; departureReceipt.id=nil; departureReceipt.segment=nil
                        for _,field in ipairs({'origin','originKind','planId','planRevision','graphSignature','contextSignature'}) do departureReceipt[field]=copy(departure[field]) end
                        break
                    end
                end
            end
            if not originLocation then
                if not NativeRoadCache.verify(graph,budget) then return rejected(plan,graph,{fail('native_source_unavailable','The cached native source or map permission changed. Refresh native roads before choosing a departure.')},inputSignature) end
                local result=calculationConflict(plan,graph,{fail('origin_selection_required',departure.reason or 'Choose the actual road for this departure. Directions and hard restrictions still apply.',
                    {point=copy(origin),resolutions={'Choose departure road.','Move closer to the intended road or review the fixed origin.'}})},inputSignature)
                result.departure=departure; return result
            end
        end
        if not originLocation then return rejected(plan,graph,{fail('off_network_origin',err,{point=origin,offNetwork=true})},inputSignature) end
        local resolvedDeparture={roadId=originLocation.roadId,s=originLocation.s,z=originLocation.z,inferredLevel=originLocation.inferredLevel}
        locations[#locations+1]=originLocation
        for i,s in ipairs(plan.stops) do
            work()
            if editScope.kind~='remaining' or pending(context,s.id,'stop') then
            local approach=s.approach or s.target
            local review=s.approachRequired==true or interiorReference(s.targetId) or interiorReference(s.locationId)
            if review and (not s.approach or s.approachReviewed~=true) or s.target.z~=nil and s.target.z~=0 and not s.approach then
                conflicts[#conflicts+1]=fail('approach_required','Choose or review the separate approach for this interior or floor target. Physical vehicle access remains unverified.',{stopId=s.id,point=s.target})
            else
                local loc,reason=indexedNearest(graph,approach,maxSnap)
                if not loc then conflicts[#conflicts+1]=fail('off_network_stop',reason,{stopId=s.id,point=approach,offNetwork=true}) else loc.stopId=s.id; stops[i]=loc; locations[#locations+1]=loc end
            end
            end
        end
        for _,choice in ipairs(choices) do
            if choice.bound then
                locations[#locations+1]={roadId=choice.bound.roadId,s=choice.bound.startS,point=choice.bound.entry}
                locations[#locations+1]={roadId=choice.bound.roadId,s=choice.bound.endS,point=choice.bound.exit}
            end
        end
        local ids=stopIds(plan); local first,last=1,#plan.stops; local selected
        if editScope.legId then for i,s in ipairs(plan.stops) do if legId(plan.stops[i-1] and plan.stops[i-1].id,s.id)==editScope.legId or editScope.legId=='leg-'..i then selected=i end end end
        selected=selected or ids[editScope.stopId]
        if not selected and editScope.kind=='fromStop' and editScope.stopId=='origin' then selected=0 end
        if editScope.kind=='selectedLeg' or editScope.kind=='approach' then first=selected or 0; last=first
        elseif editScope.kind=='fromStop' then first=(selected or -1)+1
        elseif editScope.kind=='remaining' then
            first=#plan.stops+1
            for i,s in ipairs(plan.stops) do if pending(context,s.id,'stop') then first=i; break end end
        end
        if first<1 or first>#plan.stops and not (editScope.kind=='remaining' and first==#plan.stops+1) then conflicts[#conflicts+1]=fail('invalid_scope','The selected recalculation boundary is unavailable') end
        local modelSig=modelSignature(plan,context,graph)
        local reusable,affected={},{}; local automaticReuse=false; local retainedCount=0
        if automatic and previous and previous.feasible and previous.graphSignature==graph.signature
            and previous.dependencies and previous.dependencies.modelSignature==modelSig then
            automaticReuse=true; first=#plan.stops+1; last=0
            for _,leg in ipairs(previous.legs or {}) do reusable[leg.id]=leg end
            for i,stop in ipairs(plan.stops) do
                local id=legId(plan.stops[i-1] and plan.stops[i-1].id,stop.id)
                local old=reusable[id]
                if not old or old.completed or old.intentSignature~=legIntent(plan,i,choices,context)
                    or i==1 and (signature(previous.resolvedOrigin)~=signature(origin) or signature(previous.dependencies.departure)~=signature(resolvedDeparture)
                        or signature(previous.dependencies.incomingEdge)~=signature(context.incomingEdge)) then
                    first=min(first,i); last=max(last,i)
                    affected[i]=true
                else retainedCount=retainedCount+1 end
            end
            editScope={kind='affected',firstLeg=first<=last and first or nil,lastLeg=first<=last and last or nil,
                reason=first<=last and 'Changed endpoints or ordered road obligations; compatible geometry is retained.' or 'Only route presentation or dwell changed; no path search is needed.'}
        end
        local retained=editScope.kind~='all' and editScope.kind~='remaining' and editScope.kind~='fromStop' and editScope.kind~=nil
            and (not automaticReuse or retainedCount>0)
        local hasPrefix=first>1 and first<=last and editScope.kind~='remaining'
        if hasPrefix and previous and departureReceipt and signature(previous.dependencies and previous.dependencies.departure)~=signature(resolvedDeparture) then
            conflicts[#conflicts+1]=fail('stale_retained_departure','The retained first leg starts on a different departure projection. Recalculate the entire route.')
        end
        if (retained or hasPrefix) and not previous then conflicts[#conflicts+1]=fail('retained_route_required','This scope needs a compatible previously calculated route') end
        if previous and previous.graphSignature~=graph.signature and (retained or hasPrefix) then conflicts[#conflicts+1]=fail('stale_retained_graph','Retained route geometry belongs to a changed graph') end
        if previous and previous.dependencies and previous.dependencies.modelSignature~=modelSig and (retained or hasPrefix) then conflicts[#conflicts+1]=fail('stale_retained_costs','Material costs or restrictions changed; recalculate the wider route') end
        local joinLocation,joinIndex,joinLeg,retainedTail
        if editScope.kind=='approach' then
            local join=editScope.retainedJoin
            joinLeg=previous and previous.legs and previous.legs[first]
            if not join or not point(join.point) or not join.incomingEdge or not join.suffixSignature or not joinLeg then conflicts[#conflicts+1]=fail('retained_join_required','Approach-only needs a named retained point, arrival edge and suffix signature')
            else
                if join.suffixSignature~=joinLeg.signature and join.suffixSignature~=(previous and previous.signature) then conflicts[#conflicts+1]=fail('stale_suffix','The retained suffix signature no longer matches') end
                for i,e in ipairs(joinLeg.edges or {}) do
                    if distance(e.b,join.point)<EPS and (e.id==join.incomingEdge or e.originalId==join.incomingEdge) then joinIndex=i; joinLocation={roadId=e.roadId,s=e.s1,point=copy(e.b)}; break end
                end
                if not joinLocation then conflicts[#conflicts+1]=fail('missing_join','The retained arrival state is not a boundary on the previous leg')
                else locations[#locations+1]=joinLocation; retainedTail={}; for i=joinIndex+1,#joinLeg.edges do retainedTail[#retainedTail+1]=joinLeg.edges[i] end end
            end
        end
        if #conflicts>0 then return rejected(plan,graph,conflicts,inputSignature) end
        if automaticReuse then
            for i,stop in ipairs(plan.stops) do
                if not affected[i] then
                    local old=reusable[legId(plan.stops[i-1] and plan.stops[i-1].id,stop.id)]
                    for _,edge in ipairs(old.edges or {}) do
                        locations[#locations+1]={roadId=edge.roadId,s=edge.s0,point=edge.a}
                        locations[#locations+1]={roadId=edge.roadId,s=edge.s1,point=edge.b}
                    end
                end
            end
        end
        local query=augment(graph,locations)
        local model,costError=prepareCosts(query,plan,context,choices)
        if not model then return rejected(plan,graph,{costError},inputSignature) end
        local stages,byLeg={},{}
        local obligations={}
        for i=1,#plan.stops do
            local from=plan.stops[i-1] and plan.stops[i-1].id or 'origin'; local to=plan.stops[i].id; local own={}
            for _,r in ipairs(choices) do if (r.fromStopId or 'origin')==from and r.toStopId==to then own[#own+1]=r end end
            table.sort(own,function(a,b) if (a.order or 0)==(b.order or 0) then return a.id<b.id end; return (a.order or 0)<(b.order or 0) end)
            for _,r in ipairs(own) do
                work(); local alternatives={}; local directionsToTry=r.direction=='either' and {'forward','reverse'} or {r.direction}
                for _,direction in ipairs(directionsToTry) do
                    local sequence=intervalEdges(query,r.bound,direction=='reverse')
                    if sequence then alternatives[#alternatives+1]=sequence end
                end
                local obligation={id=r.id,choiceId=r.id,mode=r.mode,direction=r.direction,bound=copy(r.bound),alternatives=alternatives,legId=legId(from,to)}
                obligations[#obligations+1]=obligation
                if r.mode=='must' and pending(context,r.id,'road') and i>=first and i<=last and (not automaticReuse or affected[i]) then
                    if #alternatives==0 then conflicts[#conflicts+1]=fail('required_direction_unavailable','A required interval has no legal permitted direction',{choiceId=r.id}) end
                    local legal=false; local blocking={}
                    for _,sequence in ipairs(alternatives) do
                        local permitted=true
                        for _,id in ipairs(sequence) do local edgeCost,reason=effectiveCost(model,id,i); if not edgeCost then permitted=false; blocking[reason]=true end end
                        if permitted then legal=true end
                    end
                    if not legal then conflicts[#conflicts+1]=fail('required_road_conflict','A required road conflicts with a hard exclusion or vehicle restriction',{choiceId=r.id,reasons=blocking}) end
                    stages[#stages+1]={kind='road',choiceId=r.id,alternatives=alternatives,legIndex=i}
                end
            end
            if automaticReuse and not affected[i] and i>=first and i<=last then
                local old=reusable[legId(from,to)]; local fixed={}
                for _,edge in ipairs(old.edges or {}) do
                    local parts=edgeParts(query,edge)
                    if not parts then return rejected(plan,graph,{fail('retained_path_invalid','A retained edge cannot be rebound',{legId=old.id})},inputSignature) end
                    for _,id in ipairs(parts) do fixed[#fixed+1]=id end
                end
                stages[#stages+1]={kind='retained',edges=fixed,legIndex=i}
            end
            if i>=first and i<=last and (editScope.kind~='remaining' or pending(context,to,'stop')) then stages[#stages+1]={kind='stop',node=stops[i].node,stopId=to,legIndex=i} end
            byLeg[i]=own
        end
        if #conflicts>0 then return rejected(plan,graph,conflicts,inputSignature) end
        local startNode=originLocation.node; local startIncoming=context.incomingEdge and mapIncoming(query,context.incomingEdge,startNode)
        if first>1 and first<=last and editScope.kind~='remaining' then
            startNode=stops[first-1].node
            local arrival=context.incomingEdge
            for i=first-1,1,-1 do
                local old=reusable[legId(plan.stops[i-1] and plan.stops[i-1].id,plan.stops[i].id)] or previous.legs[i]
                local edge=old and old.edges and old.edges[#old.edges]
                if edge then arrival=edge; break end
            end
            startIncoming=arrival and mapIncoming(query,arrival,startNode)
            if arrival and not startIncoming then return rejected(plan,graph,{fail('retained_arrival_unavailable','The retained arrival edge cannot be rebound; select a wider scope')},inputSignature) end
        end
        local goalIncoming,goalOutgoing,suffixLegIndex
        if joinLocation then goalIncoming=matchEdge(query,joinLeg.edges[joinIndex])
        elseif first<=last and last<#plan.stops then
            for i=last+1,#plan.stops do
                local old=reusable[legId(plan.stops[i-1] and plan.stops[i-1].id,plan.stops[i].id)] or previous.legs[i]
                local edge=old and old.edges and old.edges[1]
                if edge then local parts=edgeParts(query,edge); goalOutgoing=parts and parts[1]; suffixLegIndex=i; break end
            end
        end
        if joinLocation and not goalIncoming or suffixLegIndex and not goalOutgoing then return rejected(plan,graph,{fail('retained_arrival_unavailable','The retained boundary edge cannot be rebound; select a wider scope')},inputSignature) end
        local retainedBoundary
        if retainedTail then
            retainedBoundary={node=joinLocation.node,edges={}}
            for _,edge in ipairs(retainedTail) do
                local parts=edgeParts(query,edge)
                if not parts then return rejected(plan,graph,{fail('retained_suffix_invalid','A retained suffix edge changed')},inputSignature) end
                for _,id in ipairs(parts) do retainedBoundary.edges[#retainedBoundary.edges+1]=id end
            end
        end
        local found,statistics
        if first>last then found={path={},states=0,transitions=0}
        else found,statistics=search(query,model,startNode,startIncoming,stages,goalIncoming,min(500000,(plan.settings or {}).maxRouteStates or 500000),goalOutgoing,retainedBoundary) end
        if not found then return rejected(plan,graph,{fail('no_route','No route satisfies the ordered roads, turn rules, and hard restrictions',{search=statistics})},inputSignature) end
        local legs={}; local priorIncoming=startIncoming
        for i=1,#plan.stops do
            work()
            if editScope.kind=='remaining' and not pending(context,plan.stops[i].id,'stop') then
                local from=plan.stops[i-1] and plan.stops[i-1].id or 'origin'
                legs[i]=pathLeg(query,model,{},from,plan.stops[i].id,plan.stops[i],i,nil)
                legs[i].completed=true; legs[i].durationSeconds=0
                legs[i].intentSignature=legIntent(plan,i,choices,context)
                legs[i].signature=signature({modelSig,legs[i].intentSignature,'completed'})
            elseif i<first or i>last then
                local old=reusable[legId(plan.stops[i-1] and plan.stops[i-1].id,plan.stops[i].id)] or previous and previous.legs and previous.legs[i]
                if not old or old.intentSignature~=legIntent(plan,i,choices,context) then return rejected(plan,graph,{fail('unaffected_leg_changed','The requested retained leg has changed intent; select a wider scope',{stopId=plan.stops[i].id})},inputSignature) end
                legs[i]=copy(old); legs[i].reused=true
                legs[i].index=i; legs[i].target=copy(plan.stops[i].target); legs[i].approach=copy(plan.stops[i].approach)
                legs[i].durationSeconds=plan.stops[i].durationSeconds or 0; legs[i].boundaryRevalidated=nil; legs[i].boundaryChanged=nil
                for _,e in ipairs(legs[i].edges or {}) do
                    local parts=edgeParts(query,e)
                    if not parts then return rejected(plan,graph,{fail('retained_path_invalid','A retained edge is unavailable under current topology',{legId=old.id})},inputSignature) end
                    for _,newId in ipairs(parts) do if not effectiveCost(model,newId,i) then return rejected(plan,graph,{fail('retained_path_invalid','A retained edge is unavailable under current restrictions',{legId=old.id})},inputSignature) end end
                end
            else
                local path={}
                for _,step in ipairs(found.path) do if stages[step.stage].legIndex==i then path[#path+1]=step end end
                if retainedTail then
                    for _,e in ipairs(retainedTail) do
                        local parts=edgeParts(query,e)
                        if not parts then return rejected(plan,graph,{fail('retained_suffix_invalid','A retained suffix edge changed')},inputSignature) end
                        for _,newId in ipairs(parts) do
                            if not effectiveCost(model,newId,i) then return rejected(plan,graph,{fail('retained_suffix_invalid','A retained suffix edge became prohibited')},inputSignature) end
                            local incoming=path[#path] and path[#path].edgeId or startIncoming; local tc,ts,tf=turnCost(query,model,incoming,newId)
                            if not tc then return rejected(plan,graph,{fail('retained_turn_invalid','The retained suffix cannot be entered legally')},inputSignature) end
                            path[#path+1]={edgeId=newId,turnSeconds=ts,turnFuel=tf,turnObjectiveCost=tc}
                        end
                    end
                end
                local from=plan.stops[i-1] and plan.stops[i-1].id or 'origin'
                legs[i]=pathLeg(query,model,path,from,plan.stops[i].id,plan.stops[i],i,priorIncoming)
                legs[i].intentSignature=legIntent(plan,i,choices,context)
                legs[i].signature=signature({modelSig,legs[i].intentSignature,legs[i].edgeIds})
                legs[i].reused=automaticReuse and not affected[i] or false
                if legs[i].reused then
                    local old=reusable[legs[i].id]
                    legs[i].boundaryRevalidated=true
                    legs[i].boundaryChanged=abs((legs[i].expectedSeconds or 0)-(old.expectedSeconds or 0))>EPS
                        or abs((legs[i].fuel or 0)-(old.fuel or 0))>EPS or abs(legs[i].cost-old.cost)>EPS
                end
                priorIncoming=legs[i].lastIncoming
            end
        end
        revalueBoundary(legs,suffixLegIndex,found.boundary,found.lastIncoming)
        local total=emptyMetrics(); local geometry={}; local changed={}; local plannedSeconds=0
        for i,leg in ipairs(legs) do
            addMetrics(total,{distance=leg.distanceTiles or 0,time=leg.expectedSeconds,fuel=leg.fuel,risk=leg.risk,cost=leg.cost or 0})
            if not leg.completed then plannedSeconds=plannedSeconds+(plan.stops[i].durationSeconds or 0) end
            if not leg.reused or leg.boundaryChanged then changed[#changed+1]=leg.id end
            for _,p in ipairs(leg.geometry or {}) do if #geometry==0 or distance(geometry[#geometry],p)>EPS then geometry[#geometry+1]=copy(p) end end
        end
        local softOmitted={}
        for _,r in ipairs(choices) do
            if r.mode=='prefer' then
                local used=false
                for _,leg in ipairs(legs) do
                    if leg.toStopId==r.toStopId and (sequenceInPath(leg.edges,r.bound,'forward') or sequenceInPath(leg.edges,r.bound,'reverse')) then used=true end
                end
                if not used then softOmitted[#softOmitted+1]={choiceId=r.id,message='The preference was outweighed by the effective objective and hard constraints.'} end
            end
        end
        local calc={planRevision=plan.revision,signature=inputSignature,graphSignature=graph.signature,modelSignature=modelSig,
            dependencies={modelSignature=modelSig,graphSignature=graph.signature,incomingEdge=copy(context.incomingEdge),departure=resolvedDeparture},departureReceipt=departureReceipt,legs=legs,maneuvers=maneuvers(legs),geometry=geometry,
            distanceTiles=total.distance,expectedSeconds=total.time,fuel=total.fuel,risk=total.risk,cost=total.cost,costBreakdown=total,
            plannedDwellSeconds=plannedSeconds,includingDwellSeconds=total.time and total.time+plannedSeconds,
            matchNetwork={segments=graph.segments,spatial=graph.spatial,roadsById=graph.roadsById,cellSize=graph.cellSize,signature=graph.signature},coverage=copy(graph.coverage),exactness=automaticReuse and first>last and previous.exactness or (retained or first>1) and 'best_within_retained_route' or 'optimal_within_graph_for_fixed_stop_order',
            conflicts={},warnings=warnings,feasible=true,choices=choices,obligations=obligations,changedLegIds=changed,softPreferencesOmitted=softOmitted,
            returnStop=returnStop and copy(returnStop),resolvedOrigin=copy(origin),scope=copy(editScope),boundaries={start=copy(query.nodes[startNode].point),startIncoming=startIncoming,join=copy(joinLocation and joinLocation.point or goalOutgoing and query.nodes[query.edges[goalOutgoing].from].point),joinIncoming=goalIncoming,retainedOutgoing=goalOutgoing},
            search={states=found.states,transitions=found.transitions},alternatives={}}
        calc.coverage.costUnknown=model.unknown; calc.coverage.exactnessScope='Explicit graph, frozen nonnegative costs, fixed stop order and declared retained boundaries.'
        calc.coverage.timeAccounting='Per-edge inclusive learned rates omit ordinary turn delay. Explicit turn costs remain additive.'
        calc.coverage.fuelAccounting='Per-edge inclusive learned rates omit ordinary maneuver fuel. Explicit turn fuel remains additive.'
        calc.coverage.risk='Unknown exposure remains unknown unless an explicit unknown-area prior was supplied. No safety claim.'
        for _,leg in ipairs(legs) do leg.obligations={} end
        for _,o in ipairs(obligations) do
            for _,leg in ipairs(legs) do if leg.id==o.legId then leg.obligations[#leg.obligations+1]=copy(o) end end
        end
        local cruise=context.cruiseTilesPerSecond
        if finite(cruise) and cruise>0 then calc.steadyMotionSeconds=total.distance/cruise; calc.steadyMotionAssumptions='Chosen cruise speed; ignores future stops and hazards.' end
        local alternativeCount=not context.suppressAlternatives and min(2,max(0,floor((plan.settings or {}).alternativeCount or 1))) or 0
        local seenPaths={[signature(found.path)]=true}
        for attempt=1,min(3,#found.path) do
            if #calc.alternatives>=alternativeCount then break end
            work()
            local pivot=found.path[max(1,floor(#found.path*attempt/4))].edgeId
            local priorBlock=model.blocked[pivot]; model.blocked[pivot]='declared_alternative_exclusion'
            local candidate=search(query,model,startNode,startIncoming,stages,goalIncoming,min(500000,(plan.settings or {}).maxRouteStates or 500000),goalOutgoing,retainedBoundary)
            model.blocked[pivot]=priorBlock
            if candidate and not seenPaths[signature(candidate.path)] then
                seenPaths[signature(candidate.path)]=true
                local alternateLegs={}; local alternateTotal=emptyMetrics(); local alternateGeometry={}; local arrival=startIncoming
                for i,original in ipairs(legs) do
                    local leg=original
                    if i>=first and i<=last then
                        local path={}
                        for _,step in ipairs(candidate.path) do if stages[step.stage].legIndex==i then path[#path+1]=step end end
                        for _,e in ipairs(retainedTail or {}) do
                            for _,eid in ipairs(edgeParts(query,e) or {}) do
                                local incoming=path[#path] and path[#path].edgeId or arrival; local tc,ts,tf=turnCost(query,model,incoming,eid)
                                path[#path+1]={edgeId=eid,turnSeconds=ts,turnFuel=tf,turnObjectiveCost=tc}
                            end
                        end
                        leg=pathLeg(query,model,path,original.fromStopId,original.toStopId,plan.stops[i],i,arrival)
                        leg.obligations=copy(original.obligations); leg.intentSignature=original.intentSignature; leg.signature=signature({modelSig,leg.intentSignature,leg.edgeIds}); arrival=leg.lastIncoming
                    end
                    alternateLegs[i]=leg
                    addMetrics(alternateTotal,{distance=leg.distanceTiles,time=leg.expectedSeconds,fuel=leg.fuel,risk=leg.risk,cost=leg.cost})
                    for _,p in ipairs(leg.geometry) do if #alternateGeometry==0 or distance(alternateGeometry[#alternateGeometry],p)>EPS then alternateGeometry[#alternateGeometry+1]=copy(p) end end
                end
                revalueBoundary(alternateLegs,suffixLegIndex,candidate.boundary,candidate.lastIncoming)
                alternateTotal=emptyMetrics()
                for _,leg in ipairs(alternateLegs) do addMetrics(alternateTotal,{distance=leg.distanceTiles,time=leg.expectedSeconds,fuel=leg.fuel,risk=leg.risk,cost=leg.cost}) end
                local excluded=query.edges[pivot]
                calc.alternatives[#calc.alternatives+1]={id='alternative-'..(#calc.alternatives+1),planRevision=plan.revision,graphSignature=graph.signature,
                    legs=alternateLegs,geometry=alternateGeometry,maneuvers=maneuvers(alternateLegs),costBreakdown=alternateTotal,cost=alternateTotal.cost,
                    distanceTiles=alternateTotal.distance,expectedSeconds=alternateTotal.time,fuel=alternateTotal.fuel,risk=alternateTotal.risk,
                    exactness='optimal_candidate_under_declared_additional_exclusion',provenSecondBest=false,feasible=true,
                    additionalExclusion={scope='recalculated_path',edgeId=pivot,roadId=excluded.roadId,from=copy(excluded.a),to=copy(excluded.b)},
                    explanation='A distinct feasible candidate found by additionally excluding the displayed directed edge. This is not a proof of second-best rank.'}
            end
        end
        calc.alternativeSearchLimit=3
        if automaticReuse and first>last then
            calc.alternatives=copy(previous.alternatives or {})
            for _,alternative in ipairs(calc.alternatives) do
                alternative.planRevision=plan.revision
                for i,leg in ipairs(alternative.legs or {}) do leg.durationSeconds=plan.stops[i].durationSeconds or 0 end
            end
        end
        if not NativeRoadCache.verify(graph,budget) then return rejected(plan,graph,{fail('native_source_unavailable','The cached native source or map permission changed during calculation. Refresh native roads before calculating.')},inputSignature) end
        return calc
    end,nil,function()
        if not NativeRoadCache.fence(graph) then return calculationConflict(plan or {},graph,{fail('native_source_unavailable','The cached native source, world or map permission changed during calculation.')},inputSignature) end
    end)
end

local function stopPriorityScore(stops)
    local total=0
    for index,stop in ipairs(stops) do if not stop.skipped then total=total+index*(stop.priority or 0) end end
    return total
end
local priorityPolicy='The bounded Optimize heuristic compares the sum of priority times stop position before route cost. Higher priorities prefer earlier visits. Locks, dependencies and hard feasibility remain required. Manual order changes only when the preview is applied.'

function Routing.optimizeJob(graph,plan,context)
    plan=copy(plan); local supplied=context or {}; context={}; for k,v in pairs(supplied) do context[k]=v end; context.suppressAlternatives=true
    local bestCancelled={plan=plan,feasible=nil,exactness='unchanged',cancelled=true,originalOrder=copy(plan.stops)}
    return job('route-optimize',40,signature({graph and graph.signature,plan,context,'optimize'}),function()
        local valid,err=Routing.validatePlan(plan,work)
        if valid then plan.settings=normalizedSettings(plan.settings) end
        if not valid then return {plan=plan,feasible=false,conflicts={fail('invalid_plan',err)},exactness='heuristic'} end
        local function calculate(candidate,arcContext)
            local task=Routing.calculateJob(graph,candidate,arcContext or context)
            while true do local state=task.step(1); if state.done then if state.error then JobBoundary.fail(state.error) end; return state.result end; work() end
        end
        local bestPlan=plan; local best=calculate(plan); local attempts=0
        local bestPriority=stopPriorityScore(bestPlan.stops)
        best.priorityScore=bestPriority;best.priorityPolicy=priorityPolicy
        if best.feasible then bestCancelled={plan=copy(bestPlan),calculation=copy(best),feasible=true,exactness='heuristic_relocation',cancelled=true,originalOrder=copy(plan.stops)} end
        if not best.feasible then return {plan=plan,calculation=best,feasible=false,conflicts=best.conflicts,exactness='heuristic',originalOrder=copy(plan.stops)} end
        local maxStops=(plan.settings or {}).maxOptimizeStops or 40
        if #plan.stops>maxStops then return {plan=plan,calculation=best,feasible=true,exactness='unchanged',warning='Stop count exceeds the declared optimization cap.',originalOrder=copy(plan.stops)} end
        local maxAttempts=(plan.settings or {}).maxOptimizeAttempts or 100
        local sweeps=(plan.settings or {}).optimizeSweeps or 2
        local protected={}
        for _,r in ipairs(plan.roads or {}) do protected[r.fromStopId or 'origin']=true; protected[r.toStopId]=true end
        for id in pairs((context.execution or {}).reached or {}) do protected[id]=true end
        for id in pairs((context.execution or {}).skipped or {}) do protected[id]=true end
        local arcCache,arcSearches={},0
        local origin=Routing.effectiveOrigin(plan,context)
        local arcContext=copy(context); arcContext.execution=nil; arcContext.position=nil; arcContext.currentPosition=nil; arcContext.incomingEdge=nil; arcContext.departureReceipt=nil
        local function arc(from,to)
            local cacheKey=(from and from.id or 'origin')..'>'..to.id
            if arcCache[cacheKey]~=nil then return arcCache[cacheKey] end
            local destination=copy(to); destination.dependsOn={}
            local request={schema=1,id=plan.id..'-optimization-arc',revision=plan.revision,
                origin={mode='fixed',point=copy(from and (from.approach or from.target) or origin)},
                stops={destination},roads={},settings=copy(plan.settings),blocks=plan.blocks,vehicleProfile=plan.vehicleProfile,scope=plan.scope}
            request.settings.alternativeCount=0; request.settings.returnToOrigin=false
            local requestContext=arcContext
            if not from and best.departureReceipt then
                requestContext=copy(arcContext)
                local selected=copy(best.departureReceipt)
                selected.planId=request.id; selected.planRevision=request.revision; selected.originKind='fixed'
                selected.origin=copy(request.origin.point); selected.contextSignature=departureContext(graph,request,requestContext)
                requestContext.departureReceipt=selected
            end
            local result=calculate(request,requestContext); arcSearches=arcSearches+1
            arcCache[cacheKey]=result.feasible and result.cost or huge
            return arcCache[cacheKey]
        end
        local function score(candidate)
            local total=0
            for i,to in ipairs(candidate.stops) do total=total+arc(candidate.stops[i-1],to); work() end
            if candidate.settings.returnToOrigin and #candidate.stops>0 then total=total+arc(candidate.stops[#candidate.stops],{id='optimization-return-origin',target=origin,dependsOn={}}) end
            return total
        end
        local bestScore=score(bestPlan)
        for _=1,sweeps do
            local improved=false
            for i=1,#bestPlan.stops do
                for j=1,#bestPlan.stops do
                    work()
                    if attempts>=maxAttempts then break end
                    if i~=j and not bestPlan.stops[i].locked and not protected[bestPlan.stops[i].id] then
                        local candidate=copy(bestPlan); local locked=false
                        for k=min(i,j),max(i,j) do if candidate.stops[k].locked or protected[candidate.stops[k].id] then locked=true end end
                        if not locked then
                            local moved=table.remove(candidate.stops,i); table.insert(candidate.stops,j,moved)
                            local ok=Routing.validatePlan(candidate,work)
                            if ok then
                                attempts=attempts+1; local candidatePriority=stopPriorityScore(candidate.stops);local estimate=score(candidate)
                                local preferred=candidatePriority<bestPriority or candidatePriority==bestPriority and estimate<bestScore
                                local result=preferred and calculate(candidate) or nil
                                if result and result.feasible and (candidatePriority<bestPriority or candidatePriority==bestPriority and result.cost<best.cost-EPS) then
                                    bestScore,bestPriority=estimate,candidatePriority;bestPlan,best=candidate,result;improved=true
                                    best.priorityScore=bestPriority;best.priorityPolicy=priorityPolicy
                                    bestCancelled={plan=copy(bestPlan),calculation=copy(best),feasible=true,exactness='heuristic_relocation',cancelled=true,originalOrder=copy(plan.stops)}
                                end
                            end
                        end
                    end
                end
                if attempts>=maxAttempts then break end
            end
            if not improved or attempts>=maxAttempts then break end
        end
        bestPlan.revision=plan.revision+1
        if best.departureReceipt then
            context.departureReceipt=copy(best.departureReceipt); context.departureReceipt.planRevision=bestPlan.revision
            best=calculate(bestPlan)
            if not best.feasible then return {plan=bestPlan,calculation=best,feasible=false,conflicts=best.conflicts,exactness='heuristic',originalOrder=copy(plan.stops)} end
            best.priorityScore=bestPriority; best.priorityPolicy=priorityPolicy
        else best.planRevision=bestPlan.revision end
        return {plan=bestPlan,calculation=best,feasible=true,exactness='heuristic_relocation',provenOptimal=false,attempts=attempts,originalOrder=copy(plan.stops),priorityScore=bestPriority,priorityPolicy=priorityPolicy,label='Heuristic stop order. Higher priorities prefer earlier visits; route cost breaks equal priority scores.',constraintsPreserved=true,arcSearches=arcSearches,arcCostCache='directed graph costs without incoming boundary state; heuristic ranking only, every accepted itinerary fully validated'}
    end,function() return bestCancelled end)
end

function Routing.chooseAlternative(plan,calculation,index,selectedLegId)
    local valid,err=Routing.validatePlan(plan); if not valid then return nil,err end
    if not calculation or calculation.planRevision~=plan.revision or calculation.feasible==false then return nil,'The alternative belongs to a stale or invalid route' end
    local alternative=(calculation.alternatives or {})[index]
    if not alternative or not alternative.feasible or alternative.graphSignature~=calculation.graphSignature then return nil,'The selected alternative is unavailable' end
    local nextPlan=copy(plan); local affected={}; local chosen={}
    for _,leg in ipairs(alternative.legs or {}) do
        if not selectedLegId or leg.id==selectedLegId then affected[leg.toStopId]=true; chosen[#chosen+1]=leg end
    end
    if #chosen==0 then return nil,'The selected leg is unavailable in this alternative' end
    for i=#nextPlan.roads,1,-1 do if nextPlan.roads[i].alternativeSelection and affected[nextPlan.roads[i].toStopId] then table.remove(nextPlan.roads,i) end end
    local bindings={}; for _,choice in ipairs(calculation.choices or {}) do bindings[choice.id]=choice end
    for _,leg in ipairs(chosen) do
        local required={}
        for _,choice in ipairs(nextPlan.roads) do
            if choice.mode=='must' and choice.toStopId==leg.toStopId and (choice.fromStopId or 'origin')==(leg.fromStopId or 'origin') then required[#required+1]=choice end
        end
        table.sort(required,function(a,b) if (a.order or 0)==(b.order or 0) then return a.id<b.id end; return (a.order or 0)<(b.order or 0) end)
        local spanAt,cursor={},1
        for _,choice in ipairs(required) do
            local binding=bindings[choice.id]; local bestFirst,bestLast
            if not binding or not binding.bound then return nil,'An existing road obligation needs review before selecting an alternative' end
            for _,direction in ipairs(choice.direction=='either' and {'forward','reverse'} or {choice.direction}) do
                local first,last=sequenceInPath(leg.edges,binding.bound,direction,cursor)
                if first and (not bestFirst or first<bestFirst) then bestFirst,bestLast=first,last end
            end
            if not bestFirst then return nil,'The alternative does not preserve an existing ordered road obligation' end
            local span={first=bestFirst,last=bestLast,choice=choice}; spanAt[bestFirst]=span; cursor=bestLast+1
        end
        local position,order=1,0
        while position<=#leg.edges do
            local existing=spanAt[position]
            if existing then order=order+1; existing.choice.order=order; position=existing.last+1
            else
                local first=leg.edges[position]; local last=position
                while last<#leg.edges do
                    local a,b=leg.edges[last],leg.edges[last+1]
                    if spanAt[last+1] or b.roadId~=first.roadId or b.forward~=first.forward or abs(a.s1-b.s0)>EPS then break end
                    last=last+1
                end
                if last>position and distance(first.a,leg.edges[last].b)<EPS then last=last-1 end
                local geometry={copy(first.a)}
                for i=position,last do geometry[#geometry+1]=copy(leg.edges[i].b) end
                order=order+1
                nextPlan.roads[#nextPlan.roads+1]={id=uniqueId(nextPlan,'road-'),fromStopId=leg.fromStopId or 'origin',toStopId=leg.toStopId,
                    order=order,direction='forward',mode='must',binding='matched',alternativeSelection=true,
                    anchor={mapSignature=first.mapSignature,sourceId=first.sourceId,z=first.a.z,
                        geometry=geometry,entry=copy(first.a),exit=copy(leg.edges[last].b),width=first.width,
                        contextSignature=(first.properties or {}).contextSignature}}
                position=last+1
            end
        end
    end
    nextPlan.revision=plan.revision+1
    valid,err=Routing.validatePlan(nextPlan); if not valid then return nil,err end
    return nextPlan
end

Routing.signature=signature
return Routing
