local root=(arg and arg[0] or ""):match("^(.*)/tests/domain/native_road_bootstrap.lua$") or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local originalRequire=require
require=function(name)
    if name=="KnoxAtlas/BuiltinNativeRoads" then return {lookup=function() return nil end} end
    if name=="KnoxAtlas/BuiltinSnapshots" then return {} end
    return originalRequire(name)
end
local Scheduler=require "KnoxAtlas/Scheduler"
local Cache=require "KnoxAtlas/NativeRoadCache"
local Bridge=require "KnoxAtlas/Bridge"
local App=require "KnoxAtlas/App"
local Routing=require "KnoxAtlas/Routing"
require=originalRequire

ISWorldMap={IsAllowed=function() return true end}
isIngameState=function() return false end
getLotDirectories=function() return {"fixture-map"} end
getActivatedMods=function() return {} end
local zone={getType=function() return "Nav" end,isRectangle=function() return true end,
    getZ=function() return 0 end,getX=function() return 0 end,getY=function() return 0 end,
    getWidth=function() return 10 end,getHeight=function() return 100 end,
    getName=function() return "" end,getOriginalName=function() return "" end}
local zones={zone}
function zones:size() return #self end
function zones:get(index) return self[index+1] end
local grid={getZones=function() return zones end}
getWorld=function() return {getMetaGrid=function() return grid end} end
local streets={getStreetDataCount=function() return 0 end}
local mapUI={mapAPI={getStreetsAPI=function() return streets end}}

local function fixture(deferred)
    local wall=0
    local bridge=setmetatable({build="42.22.2",mapSignature="fixture-map",modSignature="fixture-mods",
        mapRevision=0,nativeRoadCacheOwner={}},Bridge)
    function bridge:wallNow() wall=wall+(deferred and 700 or 0);return wall end
    function bridge:mapSourceIdentity() return "fixture-road-source" end
    function bridge:roadSourceContext()
        return {grid=grid,zones=zones,streets=streets,maps={"fixture-map"},mods={},
            mapSignature="fixture-map",build="42.22.2",allowed=true}
    end
    function bridge:clock() return {sessionMs=0} end
    local scheduler=Scheduler.new(function() return 0 end)
    local app=setmetatable({bridge=bridge,scheduler=scheduler,roads={},scope={maps="fixture-map"},
        packPartitions={},partitions={},routeRequests={}},App)
    function app:publish() end
    function app:_queueIndex() end
    function app:buildGraph() end
    function app:_error(domain,message) error(domain.." "..tostring(message)) end
    function app:_failGraphRequests(message) error(tostring(message)) end
    return bridge,scheduler,app
end

local function settled(bridge,scheduler,app)
    for _=1,128 do scheduler:tick(1,128) end
    assert(not Cache.preparing(bridge),"Finite startup preparation must finish while its map consumer is queued")
    assert(app.roadLoadPending==false,"The map request must receive its native road result")
    assert(app.nativeRoadSignature and #app.roads>0,"The application must publish usable native roads")
    local state=scheduler:status()
    assert(state.failed==0 and #state.queued==0,"Finite native road work must settle without failed or stranded jobs")
end

local function complete(job)
    for _=1,512 do
        local state=job.step(64)
        if state.done then assert(not state.error,state.error);return state.result end
    end
    error("The one-corridor route must finish within its finite work bound")
end

local function route(app)
    local graph=complete(Routing.graphJob(app.roads,{spatialCellSize=32}))
    local plan=assert(Routing.newPlan({{target={x=5,y=90,z=0}}},
        {mode="fixed",point={x=5,y=10,z=0}},{alternativeCount=0,maxSnapDistance=0.01}))
    local result=complete(Routing.calculateJob(graph,plan,{}))
    assert(result.feasible and math.abs(result.distanceTiles-80)<0.000001,
        "The straight native corridor from y=10 to y=90 must route for 80 tiles")
    Routing.releaseGraph(graph)
end

for _,deferred in ipairs({true,false}) do
    Cache.invalidate()
    local bridge,scheduler,app=fixture(deferred)
    assert(Cache.bootstrap(bridge)==false,"The fixture has no compatible bundled geometry cache")
    assert(bridge.roadCacheBootstrapStatus.state==(deferred and "pending" or "unavailable"),
        "The fixture must exercise both deferred and already-complete startup preparation")
    bridge:configureRoadCache(nil,scheduler)
    bridge:configureRoadCache(nil,scheduler)
    assert(Cache.preparing(bridge)==deferred,"Repeated binding must preserve the pending preparation state")
    app:attachMap(mapUI)
    app:attachMap(mapUI,true)
    settled(bridge,scheduler,app)
    route(app)
    local signature=app.nativeRoadSignature
    app:attachMap(mapUI,true)
    settled(bridge,scheduler,app)
    assert(app.nativeRoadSignature==signature,"A completed no-op refresh must retain its road result")
    route(app)
    scheduler:shutdown()
    bridge:releaseRoadCache()
    print("PASS "..(deferred and "deferred" or "already-complete").." road bootstrap, replaced consumer, repeated bind, refresh and 80-tile route")
end

Cache.invalidate()
local interrupted,scheduler,app=fixture(true)
Cache.bootstrap(interrupted)
interrupted:configureRoadCache(nil,scheduler)
app:attachMap(mapUI)
scheduler:shutdown()
interrupted:releaseRoadCache()
Cache.invalidate()
local replacement,rebound,reboundApp=fixture(true)
Cache.bootstrap(replacement)
replacement:configureRoadCache(nil,rebound)
reboundApp:attachMap(mapUI)
settled(replacement,rebound,reboundApp)
route(reboundApp)
rebound:shutdown()
replacement:releaseRoadCache()
Cache.invalidate()
print("PASS cancelled startup releases scheduler work and a fresh binding completes its native route")
