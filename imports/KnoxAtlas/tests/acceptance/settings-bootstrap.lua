local previousEvents,previousAtlas,previousDisconnect,previousPlayer=Events,KnoxAtlas,ISServerDisconnectUI_OnServerDisconnectUI,getPlayer
local events,callbacks={},{}
for _,name in ipairs({"OnCreatePlayer","OnConnected","OnGameStart","OnTickEvenPaused","OnMainMenuEnter","OnSave","OnPostSave","OnDisconnect"}) do
    local eventName=name
    events[name]={Add=function(callback) callbacks[eventName]=callback end}
end
Events=events;KnoxAtlas=nil;getPlayer=nil;ISServerDisconnectUI_OnServerDisconnectUI=function() end
local scenarios={}
local scopedRequire=require
local function writeSettings(store,values)
    local job=store:saveJob("settings",{schema=1,values=values})
    for _=1,10000 do local state=job.step(64);assert(not state.error,state.error);if state.done then return end end
    error("Profile test preferences did not save")
end
local function profileScenario(value,future,readOverride)
    local _,bridge,files=fixture()
    local io={read=function(path) return files[path],files[path] and nil or "not_found" end,
        write=function(path,text) files[path]=text;return true end,remove=function(path) files[path]=nil;return true end}
    local scenario={bridge=bridge,files=files,io=io,future=future,readOverride=readOverride,scopes={}}
    bridge.build="fixture-build"
    function bridge:player() return {} end
    function bridge:storageIO() return io end
    function bridge:scope(profile)
        self.selectedProfile=profile
        return {id="profile:"..profile,profile=profile,world="settings-world",generation="settings-generation",maps="settings-map",mods="settings-mods",rules="settings-rules"}
    end
    function bridge:shutdown() end
    scenario.global=assert(Storage.new(io,{id="global"}))
    if value~=nil then writeSettings(scenario.global,{["privacy.profile"]=value}) end
    scenarios[#scenarios+1]=scenario
    return scenario,#scenarios
end
require=function(name)
    if name=="KnoxAtlas/Bridge" then return {new=function(player) return scenarios[player].bridge end} end
    if name=="KnoxAtlas/Storage" then return {new=function(io,scope)
        local scenario
        for _,candidate in ipairs(scenarios) do if candidate.io==io then scenario=candidate;break end end
        assert(scenario,"Unknown disposable profile I/O")
        scenario.scopes[#scenario.scopes+1]=scope.id
        local store=assert(Storage.new(io,scope))
        if scope.id=="global" and (scenario.future or scenario.readOverride) then
            local load=store.load
            store.load=function(self,kind)
                if kind=="settings" then
                    if scenario.future then return scenario.future.value,scenario.future.status end
                    return {schema=1,values={["privacy.profile"]=scenario.readOverride}},{state="ready"}
                end
                return load(self,kind)
            end
        end
        return store
    end} end
    if name=="KnoxAtlas/UI" then return {install=function() return function() end end,open=function(app) return app end,update=function() end} end
    if name=="KnoxAtlas/TransferObserver" then return {install=function() return function() end end} end
    return scopedRequire(name)
end
local atlas=scopedRequire("KnoxAtlas")
for _,invalid in ipairs({42,true,false,Json.null,{},string.rep("x",129),"bad"..string.char(0)}) do
    local scenario,player=profileScenario(invalid)
    local before=assert(Json.encode(scenario.global:load("settings")))
    local app=atlas.open(player)
    local rejected=false
    for _,row in ipairs(app:view().settings.errors) do if row.key=="privacy.profile" then rejected=true end end
    effect("privacy.profile","invalid stored profile cannot select a private namespace "..type(invalid),
        {profile=app:view().diagnostics.scope.profile,store=scenario.scopes[2],effective=app:view().settings.values["privacy.profile"],
            rejected=rejected,rawUnchanged=Json.encode(scenario.global:load("settings"))==before},
        {profile="default",store="profile:default",effective="default",rejected=true,rawUnchanged=true})
    callbacks.OnMainMenuEnter()
end
local future={value={schema=1,values={["privacy.profile"]="future-profile"},nested={schema=2}},
    status={readOnly=true,state="future",raw='{"schema":1,"values":{"privacy.profile":"future-profile"},"nested":{"schema":2}}'}}
local scenario,player=profileScenario(nil,future)
local app=atlas.open(player)
effect("privacy.profile","future-schema global recovery cannot select its embedded profile",
    {profile=app:view().diagnostics.scope.profile,store=scenario.scopes[2],readOnly=app.recovery["global:settings"]~=nil,
        recoveryUnchanged=app.recovery["global:settings"].value==future.value,effective=app:view().settings.values["privacy.profile"]},
    {profile="default",store="profile:default",readOnly=true,recoveryUnchanged=true,effective="default"})
callbacks.OnMainMenuEnter()
local explicit,explicitPlayer=profileScenario("expedition")
local selected=atlas.open(explicitPlayer)
effect("privacy.profile","a valid explicit global profile selects its matching store",
    {profile=selected:view().diagnostics.scope.profile,store=explicit.scopes[2],effective=selected:view().settings.values["privacy.profile"]},
    {profile="expedition",store="profile:expedition",effective="expedition"})
dispatch(selected,{type="addWaypoint",name="Original profile note",point={x=10,y=20,z=0,mapId="settings-map"}})
set(selected,"privacy.profile","separate")
callbacks.OnTickEvenPaused()
local separate=atlas.getApp(explicitPlayer)
effect("privacy.profile","normal profile switching starts the selected namespace without old waypoints",
    {replaced=separate~=selected,profile=separate:view().diagnostics.scope.profile,waypoints=#separate:view().waypoints},
    {replaced=true,profile="separate",waypoints=0})
set(separate,"privacy.profile","expedition");callbacks.OnTickEvenPaused()
local returned=atlas.getApp(explicitPlayer)
effect("privacy.profile","switching back restores the authored profile records",
    {profile=returned:view().diagnostics.scope.profile,waypoints=#returned:view().waypoints,name=returned:view().waypoints[1].name},
    {profile="expedition",waypoints=1,name="Original profile note"})
callbacks.OnMainMenuEnter()
local overridden,overridePlayer=profileScenario("saved-old",nil,"saved-old")
local old=atlas.open(overridePlayer)
set(old,"privacy.profile","active-override");callbacks.OnTickEvenPaused()
local current=atlas.getApp(overridePlayer)
effect("privacy.profile","valid explicit globalOverride wins while the old disk value is still readable",
    {diskProfile=overridden.readOverride,profile=current:view().diagnostics.scope.profile,effective=current:view().settings.values["privacy.profile"]},
    {diskProfile="saved-old",profile="active-override",effective="active-override"})
callbacks.OnMainMenuEnter()
require=scopedRequire;Events=previousEvents;KnoxAtlas=previousAtlas;ISServerDisconnectUI_OnServerDisconnectUI=previousDisconnect;getPlayer=previousPlayer
print("PASS public profile bootstrap and switching preserve validated namespace ownership")
