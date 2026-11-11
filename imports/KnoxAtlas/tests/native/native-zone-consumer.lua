local Bridge=require "KnoxAtlas/Bridge"
local Routing=require "KnoxAtlas/Routing"
local function finish(task)
    for _=1,2000000 do local state=task.step(23); if state.done then assert(not state.error,state.error); return state.result end end
    error("native zone consumer failed to finish")
end
local function route(roads,origin,target)
    local graph=finish(Routing.graphJob(roads,{}))
    local plan=assert(Routing.newPlan({{target=target,approach=target.z~=0 and target or nil}},{mode="fixed",point=origin},{maxSnapDistance=0.01,alternativeCount=0}))
    return finish(Routing.calculateJob(graph,plan,{}))
end
getWorld=function() return {getMetaGrid=function() return nativeGrid end} end
getLotDirectories=function() return {"fixture active map"} end
getActivatedMods=function() return {} end
getTimestampMs=function() return 1 end
local bridge=Bridge.new(0)
local result=finish(bridge:mapJob(nil))
assert(result.coverage.accepted==5 and result.coverage.rectangles==3 and result.coverage.polylines==1 and result.coverage.polygons==1,"actual native rectangle, polygon and positive-width polyline must be acquired")
assert(result.coverage.registeredZones==6,"non-Nav native zone must stay outside road acquisition")
local direct=route(result.roads,{x=15,y=20,z=0},{x=15,y=100,z=0})
assert(direct.feasible and math.abs(direct.distanceTiles-80)<0.000001,"actual native rectangle must support an 80-tile default route")
local bent=route(result.roads,{x=100,y=10,z=0},{x=130,y=50,z=0})
assert(bent.feasible and math.abs(bent.distanceTiles-70)<0.000001,"actual native bent polyline must cost 30 plus 40")
local overpass=route(result.roads,{x=15,y=20,z=0},{x=40,y=55,z=2})
assert(overpass.feasible==false,"actual distinct native floors must never connect at their XY crossing")
for _,road in ipairs(result.roads) do
    assert(road.width==nil and road.properties.vehicleSuitability=="unknown","native Nav metadata does not certify vehicle fit")
    if road.properties.nativeShape=="polygon" then
        local a,b=road.points[1],road.points[2]
        for i=0,100 do
            local t=i/100; local x,y=a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t
            assert(x>=200-0.000001 and x<=240.000001 and y>=10-0.000001 and y<=50.000001 and (x<=210.000001 or y<=20.000001),"native concave corridor has an exterior shortcut")
        end
    end
end
local repeatResult=finish(bridge:mapJob(nil))
assert(repeatResult.signature==result.signature and repeatResult.revision==result.revision,"repeated native no-op refresh must preserve graph identity")
local points=nativeGrid:getZones():get(2):getPointsToLua()
assert(points:size()==6 and points:get(2)==130,"getPointsToLua is an actual native Java list")
local triangles=nativeGrid:getZones():get(2):getPolylineOutlineTriangles()
assert(type(triangles)=="userdata" and getmetatable(triangles)==nil,"native triangle arrays lack exposed Lua element access")
assert(nativeGrid:getZonesAt(260,205,0):size()>0 and nativeGrid:getZonesAt(320,205,0):size()>0,"original cross-cell corridor must cover both native cells")
nativeReplaceMap()
assert(nativeGrid:getZonesAt(260,205,0):size()==0,"native map replacement removes the replaced-cell corridor")
assert(nativeGrid:getZonesAt(320,205,0):size()>0,"native map replacement preserves the original outside replacement bounds")
local replacement=finish(bridge:mapJob(nil))
assert(replacement.signature~=result.signature and replacement.revision>result.revision,"actual map replacement must change geometry identity")
local oldRoad=route(replacement.roads,{x=15,y=20,z=0},{x=15,y=100,z=0})
assert(oldRoad.feasible==false,"replaced native roads must not survive in the consumer graph")
print("NATIVE_ZONE_CONSUMER_OK",#result.roads,#replacement.roads,result.coverage.registeredZones,replacement.coverage.registeredZones)
