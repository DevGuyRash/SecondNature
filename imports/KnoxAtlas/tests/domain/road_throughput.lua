local root=(arg and arg[0] or ''):match('^(.*)/tests/domain/road_throughput.lua$') or '.'
if package and package.path then package.path=root..'/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;'..package.path end
local Routing=require 'KnoxAtlas/Routing'
local Json=require 'KnoxAtlas/Json'
local digest=probeDigest or function(value) return assert(Json.encode(value)) end
local function finish(job)
    for _=1,2000000 do local state=job.step(17); if state.done then assert(not state.error,state.error); return state.result end end
    error('Job never completed')
end
local function source()
    return {{id='near',z=0,points={{x=0,y=0,z=0},{x=100,y=0,z=0}},properties={}},
        {id='far',z=0,points={{x=1000,y=0,z=0},{x=1100,y=0,z=0}},properties={}}}
end
local function graph(roads,version,extra)
    local options={inputSignature='same-untrusted-token',contentSignature=version}
    for k,v in pairs(extra or {}) do options[k]=v end
    return finish(Routing.graphJob(roads,options))
end
local function route(g,context,settings)
    local own={alternativeCount=0,maxSnapDistance=0.01}
    for k,v in pairs(settings or {}) do own[k]=v end
    local plan=assert(Routing.newPlan({{target={x=80,y=0,z=0}}},{mode='fixed',point={x=20,y=0,z=0}},own))
    return finish(Routing.calculateJob(g,plan,context or {}))
end
local function errorCode(result,wanted)
    assert(result.feasible==false,'Invalid global inputs must fail closed')
    for _,entry in ipairs(result.conflicts or {}) do if entry.code==wanted then return end end
    error('Missing expected failure '..wanted)
end
local roads=source(); local before=digest(roads)
local g=graph(roads,'native-content-A')
assert(Json.encode(g),'A published graph must remain primitive JSON data')
local graphBefore=digest({nodes=g.nodes,edges=g.edges,roads=g.roads,segments=g.segments,spatial=g.spatial})
local result=route(g)
assert(result.feasible and math.abs(result.distanceTiles-60)<0.000001,'A straight interval from20to80 must cost60tiles')
for _,name in ipairs({'time','fuel','risk','width','highway','surface'}) do assert(result.coverage.costUnknown[name]==8,'Every logical query edge must retain global unknown accounting') end
assert(digest(roads)==before,'Graph and query must preserve every source field')
assert(digest({nodes=g.nodes,edges=g.edges,roads=g.roads,segments=g.segments,spatial=g.spatial})==graphBefore,'Query overlays must preserve the complete base graph')
assert(roads[1].edges==nil and roads[1].cumulative==nil and roads[1].length==nil,'Derived sidecars must not write into source records')
local repeated=graph(roads,'native-content-A')
assert(repeated.signature==g.signature,'Repeated equivalent immutable content must keep graph identity')
local inferred=graph(roads,'native-content-A',{inferCrossings=true})
assert(inferred.signature~=g.signature,'Graph settings remain part of identity')
local reversed=graph({roads[2],roads[1]},'native-content-reordered')
assert(reversed.signature~=g.signature and route(reversed).distanceTiles==60,'Source membership order changes receive a distinct content version and preserve route geometry')
local changed=source(); changed[1].points[2].x=200
assert(graph(changed,'native-content-B').signature~=g.signature,'A geometry update receives a distinct content identity despite the same scheduling token')
errorCode(route(g,{edgeCosts={far={secondsPerTile=-1}}}),'negative_cost')
errorCode(route(g,{edgeCosts=setmetatable({},{__index=function() return {secondsPerTile=-1} end})}),'negative_cost')
local negative=source(); negative[2].properties.fuelPerTile=-1
errorCode(route(graph(negative,'native-negative-content')),'negative_cost')
local fallback=source(); local isolated=graph(fallback,nil)
fallback[1].points[1].x=-999; fallback[1].properties.closed=true
assert(isolated.roads[1].points[1].x==0 and isolated.roads[1].properties.closed==nil,'Unversioned callers retain full detached snapshots')
assert(route(isolated).feasible,'Mutating an unversioned input after construction cannot change its published graph')
local unmapped={{id='normalized',z=0,points={{x=0,y=0},{x=100,y=0}},properties={}}}
unmapped[1].geometry=unmapped[1].points
local original=digest(unmapped); local normalized=graph(unmapped,'native-normalized')
assert(unmapped[1].points[1].z==nil and normalized.roads[1].points[1].z==0,'Floor normalization must use an owned point sidecar')
assert(digest(unmapped)==original,'Floor normalization must preserve source bytes')
assert(normalized.roads[1].geometry[1].z==0,'A shared source geometry alias must receive the same owned floor normalization')
local assumed=route(g,{}, {unknownRiskPerTile=0.1})
assert(assumed.feasible and math.abs(assumed.risk-6)<0.000001 and assumed.coverage.costUnknown.risk==0,'An explicit risk assumption preserves its quantitative cost and global coverage')
local imported=assert(Json.decode(assert(Json.encode(g))))
for _,edge in pairs(imported.edges) do if edge.roadId=='far' then edge.properties.secondsPerTile=-1 end end
imported.distanceSnapshot={eligible=true,edges=4,highway=4,surface=4}
errorCode(route(imported),'negative_cost')
local released=graph(source(),'released-content')
assert(Routing.releaseGraph(released),'The owner must be able to release an exact graph capability')
assert(not Routing.releaseGraph(released),'Repeated release must be idempotent')
assert(route(released).distanceTiles==60,'A released graph must remain usable through full validation')
if type(probeWatch)=='function' and type(probeLive)=='function' then
    local beforeLive=probeLive()
    local function retire()
        local ownedGraph=graph(source(),'retired-content')
        probeWatch(ownedGraph)
        assert(probeLive()==beforeLive+1,'The native reference probe must observe the owned graph')
        assert(Routing.releaseGraph(ownedGraph),'The native graph owner must release its capability')
        ownedGraph=nil
    end
    retire()
    -- Retire Kahlua's last completed coroutine frame without evicting a capability.
    finish(Routing.graphJob({},{}))
    assert(probeLive()==beforeLive,'Released native graphs must be collectible after their owner drops them')
    print('NATIVE_GRAPH_RELEASE_GC_OK')
end
print('OWNERSHIP_AND_COST_CONTRACT_OK')
