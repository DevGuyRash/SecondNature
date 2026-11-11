local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local App=require "KnoxAtlas/App"
local Bridge=require "KnoxAtlas/Bridge"
local Exploration=require "KnoxAtlas/Exploration"
local MapOverlay=require "KnoxAtlas/MapOverlay"
local Routing=require "KnoxAtlas/Routing"
local Storage=require "KnoxAtlas/Storage"

local allKnown=false
local hiddenCell
local reads=0
local native=type(nativeKnown)=="function"
local function known(x,y)
    reads=reads+1
    if native then return nativeKnown(x,y) end
    if hiddenCell and math.floor(x/32)==hiddenCell.x and math.floor(y/32)==hiddenCell.y then return false end
    return allKnown or math.floor(y/32)==1 and (math.floor(x/32)==1 or math.floor(x/32)==4)
end
local function fill(value)
    allKnown=value
    hiddenCell=nil
    if native then nativeFillKnown(value) end
end
WorldMapVisited={getInstance=function() return {isKnown=function(_,x,y) return known(x,y) end} end}
local bridge=setmetatable({build="42.22.2",mods={},sessionMs=0,mapRevision=0},Bridge)
function bridge:scope() return {id="exploration-fixture",maps="fixture-map",rules="fixture-rules",mods="fixture-mods"} end
function bridge:clock() return {sessionMs=self.sessionMs,wallMs=100000+self.sessionMs,gameHours=1} end
function bridge:wallNow() return 100000+self.sessionMs end
function bridge:capabilities() return {} end
function bridge:readModFile() return nil,"not_found" end
function bridge:rules() return {} end
function bridge:catalogJob()
    return {key="local-catalog",step=function() return {done=true,result={sourceId="local_game",signature="empty",records={},relations={},manifest={}}} end}
end
local files={}
local store=assert(Storage.new({read=function(path) return files[path],files[path] and nil or "not_found" end,
    write=function(path,value) files[path]=value;return true end,remove=function(path) files[path]=nil;return true end},bridge:scope()))
local app=App.new(bridge,store,{})
local function settle()
    for _=1,10000 do
        app.scheduler:tick(100,1000)
        if #app.scheduler.jobs==0 then assert(app.scheduler.failed==0,"Production job failed");return end
    end
    error("Production jobs did not finish")
end
settle()
local road={id="road:known-ends",sourceId="independent",mapSignature="fixture-map",width=4,
    points={{x=48,y=48,z=0},{x=148,y=48,z=0}},properties={paved=true,surface="paved"}}
app.nativeRoads={road};app.nativeRoadSignature="independent-canonical-geometry";app:_mergeRoads();settle()
assert(bridge:isExplored(road.points[1]) and bridge:isExplored(road.points[2]))
assert(not bridge:isExplored({x=98,y=48}),"Independent native fixture must have an unknown interior")
assert(app.graph.coverage.roads==0 and not app.graph.roadsById[road.id],"Unknown road interiors must not enter routing")
app.calculation={legs={{id="active",geometry=road.points}}}
app.preview={calculation={legs={{id="preview",geometry=road.points}}}}
app.inspector={road={geometry=road.points}}
app:publish()
local view=app:view()
assert(#view.map.roads==0 and #view.map.route==0 and #view.map.previewRoute==0 and #view.map.highlight==0,
    "Road picking, active routes, previews, and inspector highlights must hide the unknown interior")
local drawn=0
local map={width=200,height=200,mapAPI={worldToUIX=function(_,x) return x end,worldToUIY=function(_,_,y) return y end},
    drawLine2=function() drawn=drawn+1 end}
MapOverlay.draw(map,view)
assert(drawn==0 and #MapOverlay.roadCandidates(map,98,48,view)==0 and not MapOverlay.routeHit(map,98,48,view),
    "Actual overlay consumers must neither draw nor pick the hidden road")
local hiddenGraph=app.graph
fill(true);app:buildGraph();settle()
assert(app.graph~=hiddenGraph and app.graph.roadsById[road.id],"Learning the interior must admit the canonical road")
local graph=app.graph
app:buildGraph();settle()
assert(app.graph==graph,"Unchanged complete membership must retain the graph")
local originalGrid=bridge.explorationGrid
bridge.explorationGrid=function() return 32,"independent-new-membership-basis" end
app:buildGraph();settle()
assert(app.graph~=graph and app.graph.roadsById[road.id] and app.graph.signature~=graph.signature,
    "A new visibility basis must invalidate graph reuse even with the same road membership")
bridge.explorationGrid=originalGrid
app:publish();MapOverlay.draw(map,app:view())
assert(drawn==3 and #app:view().map.roads==1,"Known geometry must draw active, preview, and highlight lines")
fill(false);app:buildGraph();settle()
assert(app.graph~=graph and app.graph.coverage.roads==0,"A native membership refresh must remove the hidden interior")
app.settings["map.reveal"]="full";reads=0;app:buildGraph();settle();app:publish()
assert(app.graph.roadsById[road.id] and #app:view().map.roads==1 and #app:view().map.route==1 and reads==0,
    "Full Atlas must retain roads and routes without exploration reads")
app.settings["map.reveal"]="explored";bridge.build="42.22.3";app:buildGraph();settle();app:publish()
assert(app.graph.coverage.roads==0 and app:view().map.partial and app:view().map.explorationBasis=="unsupported-native-known-build:42.22.3",
    "An unreviewed native build must not claim complete geometry visibility")
bridge.build="42.22.2";fill(true)
local corner={{x=1280,y=1279+2^-42,z=0},{x=0,y=1,z=0}}
for _,points in ipairs({corner,{corner[2],corner[1]}}) do
    fill(true);hiddenCell={x=19,y=20}
    if native then nativeHideKnownCell(19,20) end
    assert(not bridge:isExplored({x=624,y=656}),"The near-corner cell must independently be unknown")
    local near={id="near-corner",sourceId="independent",mapSignature="fixture-map",width=4,points=points,
        properties={paved=true,surface="paved"}}
    app.nativeRoads={near};app.nativeRoadSignature="near-corner-"..tostring(points[1].x);app:_mergeRoads();settle()
    app.calculation={legs={{id="near-active",geometry=points}}};app.preview={calculation={legs={{id="near-preview",geometry=points}}}}
    app.inspector={road=near};app:publish();view=app:view();drawn=0;MapOverlay.draw(map,view)
    assert(not app.graph.roadsById[near.id] and #view.map.roads==0 and #view.map.route==0
        and #view.map.previewRoute==0 and #view.map.highlight==0 and drawn==0
        and #MapOverlay.roadCandidates(map,624,656,view)==0 and not MapOverlay.routeHit(map,624,656,view),
        "Both directions must hide near-corner interiors from graph admission, drawing, and picking")
    fill(true);app:buildGraph();settle();app:publish()
    assert(app.graph.roadsById[near.id] and #app:view().map.roads==1 and #app:view().map.route==1,
        "Learning the near-corner cell must restore the canonical road and route")
end
local long={id="long",points={{x=48,y=48,z=0},{x=320048,y=48,z=0}}}
app.roads={long};app.roadsById={[long.id]=long};app.roadSpatial={cellSize=1024,cells={["0,0"]={ids={long.id}}}}
app.calculation={legs={{id="long-active",geometry=long.points}}};app.preview={calculation={legs={{id="long-preview",geometry=long.points}}}}
app.inspector={road=long};reads=0;app:publish()
assert(reads<=512 and app:view().map.partial and #app:view().map.roads==0 and #app:view().map.route==0,
    "Overlay publication must bound native reads and omit an unfinished visibility proof")
local oldBasis=bridge.explorationGrid
app.roadGeometrySignature="cancel-context";app:buildGraph()
local queued=app.scheduler.jobs[#app.scheduler.jobs]
assert(queued and not queued.job.step(1).done,"A graph scan must yield")
bridge.explorationGrid=function() return nil,"native-map-disallowed" end
local before=app.graph
app.routeRequests={["route-preview"]={phase="graph",previewId="revoked-preview"}}
app.preview={id="revoked-preview",status="running"}
settle();assert(app.graph==before and not app.routeRequests["route-preview"] and app.preview.status=="conflict",
    "A revoked permission must reject pending graph publication and finish waiting requests")
bridge.explorationGrid=oldBasis
Routing.releaseGraph(app.graph)
print("PASS production graph, road picking, route drawing, previews, highlights, membership reuse, native-build gate, revocation, and fixed overlay reads"..(native and " with isolated native WorldMapVisited" or " with independent known-cell fixture"))

local calls={}
local oracle={isExplored=function(_,p) calls[#calls+1]=p;return true end}
for _,points in ipairs({{{x=0,y=32},{x=32,y=0}},{{x=32,y=0},{x=0,y=32}},{{x=-48,y=-48},{x=48,y=48}},
    {{x=48,y=48},{x=-48,y=-48}},{{x=32,y=32},{x=32,y=32}},{{x=48,y=48},{x=148,y=48},{x=48,y=48}}}) do
    local budget={remaining=100}
    assert(Exploration.known(points,32,oracle,nil,budget) and budget.remaining>0,"Grid traversal must finish in either direction")
end
local interior=false
assert(not Exploration.known({{x=48,y=48},{x=148,y=48}},32,{isExplored=function(_,p)
    if p.x==80 then interior=true;return false end;return true
end}) and interior,"A long segment must visit interior cells")
print("PASS reverse, mixed-direction, negative, zero-length, and repeated grid traversal")

local function intersects(a,b,x,y)
    local low,high=0,1
    for _,axis in ipairs({{"x",x},{"y",y}}) do
        local first,delta=a[axis[1]],b[axis[1]]-a[axis[1]]
        local lower,upper=axis[2]*32,(axis[2]+1)*32
        if delta==0 then
            if first<lower or first>=upper then return false end
        else
            local t0,t1=(lower-first)/delta,(upper-first)/delta
            low=math.max(low,math.min(t0,t1));high=math.min(high,math.max(t0,t1))
            if low>=high then return false end
        end
    end
    return low<high
end
for ax=-48,48,16 do for ay=-48,48,16 do for bx=-48,48,16 do for by=-48,48,16 do
    local a,b={x=ax,y=ay},{x=bx,y=by}
    local visited={}
    assert(Exploration.known({a,b},32,{isExplored=function(_,p)
        visited[math.floor(p.x/32)..","..math.floor(p.y/32)]=true;return true
    end}))
    for x=math.floor(math.min(ax,bx)/32),math.floor(math.max(ax,bx)/32) do
        for y=math.floor(math.min(ay,by)/32),math.floor(math.max(ay,by)/32) do
            if intersects(a,b,x,y) or x==math.floor(ax/32) and y==math.floor(ay/32)
                or x==math.floor(bx/32) and y==math.floor(by/32) then
                assert(visited[x..","..y],"Traversal missed an independently intersected cell")
            end
        end
    end
end end end end
print("PASS grid coverage for every pair of endpoints on an independent 7 by 7 lattice")

for _,case in ipairs({{points={{x=1280,y=1279+2^-42},{x=0,y=1}},x=19,y=20,budget=512},
    {points={{x=9999937,y=9999936},{x=0,y=1}},x=156248,y=156249},
    {points={{x=-2^-1074,y=16},{x=32,y=16}},x=-1,y=0,budget=512},
    {points={{x=-9*2^-1074,y=3.125},{x=11*2^-1074,y=-3.8194444444444442}},x=0,y=0,budget=512}}) do
    for _,points in ipairs({case.points,{case.points[2],case.points[1]}}) do
        local count,pulses,hits=0,0,0
        local budget=case.budget and {remaining=case.budget}
        local visible=Exploration.known(points,32,{isExplored=function(_,point)
            count=count+1
            if math.floor(point.x/32)==case.x and math.floor(point.y/32)==case.y then hits=hits+1;return false end
            return true
        end},function() pulses=pulses+1 end,budget)
        assert(not visible and hits>0 and count==pulses and count<=1250001,
            "A positive-length near-corner interval must hide the whole road in either direction and remain cooperative")
        if budget then assert(budget.remaining==case.budget-count and not budget.exhausted) end
    end
end
local small={remaining=2}
local pulseReads=0
assert(not Exploration.known({{x=0,y=0},{x=64,y=64}},32,{isExplored=function() pulseReads=pulseReads+1;return true end},nil,small)
    and small.exhausted and small.remaining==0 and pulseReads==2,"Conservative corner reads must share the fixed publication budget")
for _,size in ipairs({1,3,32,127}) do
    assert(not Exploration.known({{x=-2^-1074,y=0},{x=size,y=0}},size,{isExplored=function(_,point)
        return point.x>=0
    end}),"A positive integer grid must retain the native negative integer-square boundary")
end
for _,size in ipairs({0,-1,0.5,math.huge,0/0,"32"}) do
    assert(not Exploration.known({{x=0,y=0},{x=32,y=32}},size,{isExplored=function()
        error("Unsupported cell sizes must not query exploration")
    end}),"Unsupported cell sizes must leave visibility unproved")
end
print("PASS near-corner dyadic, large-integer, and negative-subnormal intervals in both directions, cooperative pulses, and shared corner budget")
