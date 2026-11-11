local root=(arg and arg[0] or ""):match("^(.*)/tests/domain/road_zones.lua$") or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local RoadZones=require "KnoxAtlas/RoadZones"
local Routing=require "KnoxAtlas/Routing"
local cases=0
local function check(value,message) if not value then error(message or "assertion failed",2) end end
local function finish(task)
    for _=1,2000000 do local state=task.step(19); if state.done then check(not state.error,state.error); return state.result end end
    error("geometry consumer did not finish")
end
local function rect(x,y,w,h,z) return {kind="rectangle",x=x,y=y,width=w,height=h,z=z or 0} end
local function p(x,y,z) return {x=x,y=y,z=z or 0} end
local function route(roads,origin,target)
    local graph=finish(Routing.graphJob(roads,{spatialCellSize=32}))
    local plan,err=Routing.newPlan({{id="destination",target=target,approach=target.z~=0 and target or nil}},{mode="fixed",point=origin},{alternativeCount=0,maxSnapDistance=0.01})
    check(plan,err)
    return finish(Routing.calculateJob(graph,plan,{vehicle={height=4,minWidth=2,mass=1000}})),graph
end
local function test(name,body) cases=cases+1; body(); print("PASS "..name) end

test("default known-floor native corridor routes without inference",function()
    local value=RoadZones.build({rect(0,0,10,100)}, {}, "map")
    local result=route(value.roads,p(5,10),p(5,90))
    check(result.feasible,"native floor must bind under default crossing policy")
    check(math.abs(result.distanceTiles-80)<0.000001,"straight corridor distance is 90 minus 10")
    for _,road in ipairs(value.roads) do
        check(road.z==0 and road.width==nil,"metadata preserves floor and abstains on physical width")
        check(road.properties.nativeCorridorWidth==10 and road.properties.physicalGrade=="unverified","native extent and physical grade have distinct meanings")
    end
end)

test("same XY crossing on different explicit floors stays disconnected",function()
    local value=RoadZones.build({rect(0,0,10,100,0),rect(-45,45,100,10,2)}, {}, "map")
    local result=route(value.roads,p(5,10,0),p(40,50,2))
    check(result.feasible==false,"an overpass must not acquire a floor transition")
end)

test("concave polygon connectors stay inside the hand-specified L",function()
    local zone={kind="polygon",z=0,points={p(0,0),p(40,0),p(40,10),p(10,10),p(10,40),p(0,40)}}
    local value=RoadZones.build({zone}, {}, "map")
    check(value.coverage.polygons==1 and #value.roads>0,"concave polygon is acquired")
    for _,road in ipairs(value.roads) do
        local a,b=road.points[1],road.points[2]
        for step=0,100 do
            local t=step/100; local x,y=a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t
            check(x>=-0.000001 and y>=-0.000001 and x<=40.000001 and y<=40.000001 and (x<=10.000001 or y<=10.000001),"connector crosses the absent upper-right square")
        end
    end
end)

test("overlapping corridors connect through contained portals",function()
    local value=RoadZones.build({rect(0,0,10,100),rect(5,45,100,10)}, {}, "map")
    local result=route(value.roads,p(5,10),p(95,50))
    check(result.feasible,"overlap must connect a turning corridor")
    for _,road in ipairs(value.roads) do
        local a,b=road.points[1],road.points[2]
        for step=0,20 do
            local t=step/20; local x,y=a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t
            check((x>=0 and x<=10 and y>=0 and y<=100) or (x>=5 and x<=105 and y>=45 and y<=55),"portal leaves the corridor union")
        end
    end
end)

test("native polyline preserves each bend and rejects unknown footprint",function()
    local zone={kind="polyline",z=2,hasFootprint=true,points={p(0,0),p(30,0),p(30,40)}}
    local value=RoadZones.build({zone}, {}, "map")
    local result=route(value.roads,p(0,0,2),p(30,40,2))
    check(result.feasible and math.abs(result.distanceTiles-70)<0.000001,"bent centerline must cost 30 plus 40, not the 50-tile diagonal")
    zone.hasFootprint=false
    local unknown=RoadZones.build({zone}, {}, "map")
    check(#unknown.roads==0 and unknown.coverage.omissions.unavailable_polyline_footprint==1,"unknown or zero native width must not become a corridor")
end)

test("close roads and point-only area contact do not invent portals",function()
    for _,zones in ipairs({{rect(0,0,10,10),rect(10.5,0,10,10)},{rect(0,0,10,10),rect(10,10,10,10)}}) do
        local value=RoadZones.build(zones, {}, "map")
        local result=route(value.roads,p(5,5),p(zones[2].x+5,zones[2].y+5))
        check(result.feasible==false,"proximity or zero-aperture contact must not create a junction")
    end
end)

test("registry reorder and no-op refresh preserve signature and native labels remain conditional",function()
    local a,b=rect(0,0,10,100),rect(5,45,100,10)
    local streets={{id="a",name="Main",points={p(5,0),p(5,100)}}}
    local first=RoadZones.build({a,b},streets,"map")
    local second=RoadZones.build({b,a},streets,"map")
    check(first.signature==second.signature,"registry iteration order cannot invalidate unchanged geometry")
    local named=0
    for _,road in ipairs(first.roads) do if road.name then check(road.name=="Main","only correlated native label is allowed"); named=named+1 end end
    check(named>0,"unique collinear native street supplies its name")
    streets[2]={id="b",name="Other",points={p(5,0),p(5,100)}}
    local ambiguous=RoadZones.build({a,b},streets,"map")
    for _,road in ipairs(ambiguous.roads) do check(road.name==nil,"ambiguous labels must remain unnamed") end
    a.height=101
    check(RoadZones.build({a,b}, {}, "map").signature~=first.signature,"geometry edits invalidate the published snapshot")
end)

test("invalid native shapes and duplicate metadata report their scope",function()
    local a,b=rect(0,0,10,100),rect(0,0,10,100); a.name="first source"; b.name="second source"
    local value=RoadZones.build({a,b,{kind="rectangle",x=0,y=0,width=5,height=5},
        {kind="polygon",z=0,points={p(0,0),p(10,10),p(0,10),p(10,0)}}}, {}, "map")
    check(value.coverage.duplicates==1 and value.coverage.invalid==2,"invalid and duplicated source scope must be visible")
    check(value.coverage.omissions.unknown_floor==1,"unknown floor is not changed to zero")
    for _,road in ipairs(value.roads) do check(#road.properties.provenance==2 and road.properties.nativeName==nil,"deduplication must preserve both native source claims") end
    local reordered=RoadZones.build({b,a}, {}, "map")
    check(value.signature==reordered.signature,"equivalent native claims keep order-independent identity")
end)

test("odd native street widths can label offset rectangle spines without certifying clearance",function()
    local value=RoadZones.build({rect(1,0,9,100)},{{id="odd",name="Odd Street",nativeNavWidth=9,points={p(5,0),p(5,100)}}},"map")
    local names=0
    for _,road in ipairs(value.roads) do
        if road.name then check(road.name=="Odd Street" and road.width==nil,"native registration width is label lineage, not physical clearance"); names=names+1 end
    end
    check(names>0,"integer-width native registration offsets must not lose the unique street label")
end)

test("geometry work yields and indexed candidates exclude distant pairs",function()
    local zones={}; for i=1,100 do zones[i]=rect(i*1000,0,10,100) end
    local pulses=0
    local value=RoadZones.build(zones, {}, "map",function() pulses=pulses+1 end)
    check(pulses>100 and value.coverage.indexedCandidates==0,"sliced spatial work must not compare every distant corridor pair")
    local task=Routing.graphJob(value.roads,{spatialCellSize=32}); local first=task.step(1)
    check(not first.done,"graph construction must be resumable"); task.cancel(); check(task.step(1).error=="cancelled","superseded graph work cancels")
end)

print("ROAD_ZONES_CASES "..cases)
