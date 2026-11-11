local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local App=require "KnoxAtlas/App"
local Memory=require "KnoxAtlas/Memory"
local Fixture=dofile(root.."/tests/support/remaining_fixture.lua")
local Storage=require "KnoxAtlas/Storage"
local Settings=require "KnoxAtlas/Settings"
local Json=require "KnoxAtlas/Json"
local preferences={["respawn.contamination"]="balanced",["memory.dwellSeconds"]=0}
local rules={signature="character-rules",inspectionPolicy="ordinary_gameplay"}
local options=App._memoryOptions({settings=Settings.resolve(preferences)})
local memory=Memory.new(nil,options)
local id
local function observed(hours,visit,nails,session,ms)
    session=session or "old-native-session"
    return Fixture.fullSample({visible=true,scopeId="character-world",identityQuality="composed",origin="unknown",containerKind="fixture",
        nativeIdentityToken="synthetic-character-binding-"..session,continuityPolicy="42.22.2_exact_base_IsoObject_v1",worldClockGeneration=1,
        containerClass="crate",buildingId="B",ownStorage=false,gameHours=hours,sessionMs=ms,
        sessionId=session,inspectionId=visit,sync="verified",runtimeMode="singleplayer",settled=true,
        pendingTransfers=0,countsComplete=true,counts={["Base.Hammer"]=1,["Base.Nails"]=nails},
        countSemantics="direct_item_entries",countSource="native_direct_entries",contamination={},
        locator={x=100,y=200,z=0,mapId="character-map",objectIndex=0,containerIndex=0,
            objectType="crate",sprite="crate-sprite",continuitySession=session,replacementToken="fixture-one"}})
end
for visit=0,5 do
    local result=Fixture.accept(memory,observed(1+24*visit,"visit-"..visit,visit,nil,(visit+1)*3600000),rules)
    if visit>0 then assert(result.interval.learning.accepted,"the original five clean composed intervals train through reserved public attempts") end
    id=result.containerId
end
local saved=assert(Json.decode(Json.encode(memory:serialize())))
local function finish(job)
    for _=1,10000 do local result=job.step(1024);if result.done then assert(not result.error,result.error);return result.result end end
    error("character context fixture work budget exceeded")
end
local function scope(character,quality)
    return {id="character-world",world="one-world",maps="character-map",rules="character-rules",mods="none",profile="default",
        character=character,characterIdentityQuality=quality,actorSession="current-native-session",identityQuality="ambiguous"}
end
local function start(current,previous)
    local files={}
    local io={read=function(path) return files[path],files[path] and nil or "not_found" end,
        write=function(path,text) files[path]=text;return true end,remove=function(path) files[path]=nil;return true end}
    local store=assert(Storage.new(io,{id="legacy-character-private-store"}))
    finish(store:saveJob("memory",{schema=2,kind="knoxatlas_memory",state=saved}))
    if previous then finish(store:saveJob("profile",{schema=1,lastGameHours=121,scope=previous})) end
    finish(store:saveJob("waypoints",{schema=1,records={{id="authored",name="My place",x=100,y=200,z=0}}}))
    local bridge={mods={},build="fixture-build",mapRevision=0}
    function bridge:scope() return current end
    function bridge:clock() return {wallMs=1000,sessionMs=0,gameHours=121} end
    function bridge:wallNow() return 1000 end
    function bridge:rules() return rules end
    function bridge:capabilities() return {} end
    function bridge:explorationGrid() return 1,"fixture-unit-grid" end
    function bridge:catalogJob() return {key="local",signature="empty",step=function() return {done=true,result={sourceId="local_game",signature="empty",records={},relations={}}} end} end
    function bridge:readModFile() return nil,"not_found" end
    function bridge:inventoryObservation() return {events={}} end
    function bridge:takeInspectionEvents() return {} end
    function bridge:endInspection() end
    function bridge:releaseInspectionBindings() end
    function bridge:shutdown() end
    return App.new(bridge,store,{global=preferences})
end
local function estimate(app)
    for _,record in ipairs(app.memory:records()) do
        if record.id=="memory:"..id then return record.properties.forecasts["24_72h"] end
    end
end
local function noCurrentEstimate(app)
    local forecast=estimate(app)
    return not forecast or forecast.status~="estimated" and forecast.probability==nil
end
local function retainedHistory(app)
    local state=app.memory:serialize()
    local reference=assert(state.containers[id].forecasts["24_72h"])
    local stored=assert(state.learning.forecasts[reference.id],"restored character history resolves its actual saved ID")
    local public=assert(estimate(app))
    assert(public.id==reference.id and public.baselineId==reference.baselineId)
    assert(stored.public.status=="estimated" and public.historicalStatus==stored.public.status)
    assert(public.applicability=="historical" and public.probability==nil)
    assert(public.inactiveReason=="restoration_ended_native_continuity")
    for forecastId,previous in pairs(saved.learning.forecasts) do
        local current=assert(state.learning.forecasts[forecastId])
        assert(Json.encode(current.public)==Json.encode(previous.public),"restoration preserves original public payloads")
        if previous.evaluated then assert(Json.encode(current.evaluation)==Json.encode(previous.evaluation),"restoration preserves completed receipts") end
    end
end
local original=scope("36","native_saved_descriptor")
local same=start(scope("36","native_saved_descriptor"),original)
assert(noCurrentEstimate(same),"same proven native character keeps compatible learning while native-ready estimates await a fresh baseline")
retainedHistory(same)
for _,field in ipairs({"groups","groupOrder","calibration","mechanics","revision"}) do
    assert(Json.encode(same.memory:serialize().learning[field])==Json.encode(saved.learning[field]),"same-character restoration preserves compatible "..field)
end
local fresh=Fixture.accept(same.memory,observed(145,"current-baseline",6,"current-native-session",3600000),rules)
assert(fresh.changed and estimate(same).status=="estimated","a fresh legitimate baseline restores an estimate from compatible learned history")
same:shutdown()
for _,case in ipairs({{scope("37","native_saved_descriptor"),original},
    {scope(nil,"unknown"),original},{scope(nil,"unknown")},{scope("36","native_saved_descriptor")},
    {scope("36","native_saved_descriptor"),scope("legacy-account-hash",nil)}}) do
    local app=start(case[1],case[2])
    assert(noCurrentEstimate(app),"changed or unverified character context withdraws retained current predictions")
    retainedHistory(app)
    local historical=app.memory:serialize().containers[id]
    assert(historical.baseline.counts["Base.Nails"]==5 and historical.forecasts["24_72h"].applicability=="historical")
    assert(historical.forecasts["24_72h"].inactiveReason=="restoration_ended_native_continuity")
    local qualified=false
    for _,message in ipairs(app:view().diagnostics.messages) do if message:sub(1,10)=="Character:" then qualified=true end end
    assert(qualified,"changed or unverified character invokes the existing App character invalidation path")
    assert(app.waypoints[1].id=="authored" and not app.profileNeedsReview,"character qualification preserves authored data and permits new observations")
    local accepted=Fixture.accept(app.memory,observed(145,"new-character-baseline",6,"current-native-session",3600000),rules)
    assert(accepted.changed and #accepted.diagnostics==0,"a changed or unverified character may record a fresh legitimate observation")
    app:shutdown()
end
print("PASS App character-context qualification with durable memory, exact identity continuity, absent profile metadata, unknown identity, legacy account metadata and preserved authored waypoints")
return "PASS character context"
