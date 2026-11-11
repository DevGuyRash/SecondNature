local nativeRequire=require
if not package then package={path="",preload={}} end
require=function(name)
    if package.preload[name] then return package.preload[name]() end
    return nativeRequire(name)
end
local classes={}
ISPanelJoypad={derive=function(self,name) local class=setmetatable({},{__index=self});classes[name]=class;return class end}
for _,name in ipairs({"ISPanelJoypad","ISButton","ISTextEntryBox","ISComboBox","ISLabel","ISContextMenu","Maps/ISWorldMap","Maps/ISMiniMap"}) do
    package.preload["ISUI/"..name]=function() return true end
end
getTextOrNull=function() end
getText=function(key) assert(key=="IGUI_GamePaused");return "- Game Paused -" end
getCore=function() return {getScreenWidth=function() return 1280 end,getScreenHeight=function() return 720 end} end
Keyboard={KEY_TAB=1,KEY_RETURN=2,KEY_UP=3,KEY_DOWN=4}
keyBinding={{key="F24",value="FixtureNativeAction"}}
UIFont={Small=1,Medium=2,Large=3}
getTextManager=function() return {MeasureStringX=function(_,_,text) return #text*7 end,getFontHeight=function() return 16 end} end
local App=require "KnoxAtlas/App"
local Storage=require "KnoxAtlas/Storage"
local Json=require "KnoxAtlas/Json"
local Settings=require "KnoxAtlas/Settings"
local Tables=require "KnoxAtlas/Tables"
require "KnoxAtlas/UI"
local Workspace=classes.KnoxAtlasWorkspace
local contract=assert(SETTINGS_CONTRACT,"Run this contract with tests/acceptance/settings.py")
local function choose(condition,yes,no) if condition then return yes else return no end end
local function nullable(value) if value==nil then return Json.null else return value end end
local function equal(actual,expected,message)
    local a,b=assert(Json.encode(actual)),assert(Json.encode(expected))
    assert(a==b,message.." expected "..b..", got "..a)
end
local function fixture(files,records)
    files=files or {}
    local io={read=function(path) return files[path],files[path] and nil or "not_found" end,
        write=function(path,text) files[path]=text;return true end,remove=function(path) files[path]=nil;return true end}
    local storage=assert(Storage.new(io,{id="settings-world"}))
    local global=assert(Storage.new(io,{id="settings-global"}))
    local saved=global:load("settings")
    local bridge={mods={},build="fixture-build",maps={"settings-map"},mapRevision=0,sessionMs=0,flags={},
        identity={id="settings-world",world="settings-world",generation="settings-generation",maps="settings-map",mods="settings-mods",rules="settings-rules"}}
    function bridge:scope(profile) self.requestedProfile=profile;return self.identity end
    function bridge:clock() return {sessionMs=self.sessionMs,wallMs=100000+self.sessionMs,gameHours=10} end
    function bridge:wallNow() return 100000+self.sessionMs end
    function bridge:advance() self.sessionMs=self.sessionMs+50 end
    function bridge:capabilities() return self.flags end
    function bridge:telemetry() return {position={x=0,y=0,z=0,mapId="settings-map"},sessionMs=self.sessionMs} end
    function bridge:inventoryObservation() return {events={}} end
    function bridge:takeInspectionEvents() return {} end
    function bridge:endInspection() end
    function bridge:releaseInspectionBindings() end
    function bridge:rules() return {} end
    function bridge:isExplored() return true end
    function bridge:explorationGrid() return 1,"fixture-unit-grid" end
    function bridge:readModFile() return nil,"not_found" end
    function bridge:catalogJob()
        return {key="local-catalog",priority=3,cancel=function() end,step=function() return {done=true,result={sourceId="local_game",signature="settings-native",
            manifest={sourceClass="local",lineageId="settings-game"},records=records or {},relations={}}} end}
    end
    local app=App.new(bridge,storage,{globalStore=global,global=saved and saved.values or {}})
    return app,bridge,files,global
end
local function settle(app)
    for _=1,10000 do
        app:tick()
        if #app:view().diagnostics.jobs.queued==0 then return end
    end
    error("Settings fixture did not settle")
end
local function workFor(app)
    local work=setmetatable({app=app},{__index=Workspace})
    work.form=function(self,title,fields,actions,description)
        local sheet={actionButtons={}}
        for index in ipairs(actions) do sheet.actionButtons[index]={enable=true,setEnable=function(button,value) button.enable=value end} end
        self.dialog={title=title,fields=fields,actions=actions,description=description,sheet=sheet}
        return sheet
    end
    return work
end
local function field(work,key)
    for _,row in ipairs(work.dialog.fields) do if row.key==key then return row end end
    error("Missing setting field "..key)
end
local function activate(work,title,value,scope)
    local input={value=value,scope=scope}
    for _,action in ipairs(work.dialog.actions) do if action.label==title then return action.run(input) end end
    error("Missing setting action "..title)
end
local function state(app,key)
    local s=app:view().settings
    return {value=s.values[key],origin=s.origins[key]}
end
local function dispatch(app,action)
    local ok,reason=app:dispatch(action);assert(ok,reason)
end
local known={}
for _,spec in ipairs(contract.settings) do known[spec.key]=true end
assert(#Settings.schema==#contract.settings,"Shipped settings count drifted from the fixed contract")
for _,spec in ipairs(Settings.schema) do assert(known[spec.key],"Unspecified shipped setting "..spec.key) end
local count=0
for _,spec in ipairs(contract.settings) do
    local key=spec.key
    local app,bridge,files,global=fixture();settle(app)
    local work=workFor(app)
    local assertions=Json.array()
    local function observed(facet,name,actual,expected)
        local ok,reason=pcall(equal,actual,expected,key.." "..name)
        assertions[#assertions+1]={facet=facet,name=name,actual=actual,expected=expected,passed=ok}
        assert(ok,reason)
    end
    work:editSetting(Settings.byKey[key])
    observed("default","fresh App and settings form preserve the fixed initial preference",
        {state=state(app,key),fieldValue=field(work,"value").value,schemaDefault=Settings.byKey[key].default},
        {state={value=spec.default,origin="default"},fieldValue=spec.default,schemaDefault=spec.default})
    observed("default","declared scopes match independent layer ownership",Settings.allowedScopes(key),spec.scopes)
    local unavailable=spec.unsupported.capability~=false
    observed("unsupported","settings form with all game capabilities absent",
        {readOnly=field(work,"value").readOnly,enabled=work.dialog.sheet.actionButtons[1].enable,
            hasReason=unavailable and work.dialog.description:find(spec.unsupported.reason,1,true)~=nil or false},
        {readOnly=unavailable,enabled=not unavailable,hasReason=unavailable})
    if unavailable then
        local accepted=activate(work,"Apply",spec.change,spec.scopes[1])
        observed("unsupported","unavailable Apply preserves the effective preference",{accepted=accepted,state=state(app,key)},
            {accepted=false,state={value=spec.default,origin="default"}})
        bridge.flags[spec.unsupported.capability]=true;app:publish();work:editSetting(Settings.byKey[key])
        observed("unsupported","a provided capability enables the same form",
            {readOnly=field(work,"value").readOnly,enabled=work.dialog.sheet.actionButtons[1].enable},{readOnly=false,enabled=true})
    end
    for _,scope in ipairs(spec.scopes) do
        work:editSetting(Settings.byKey[key])
        local value=choose(scope=="world",spec.default,spec.change)
        assert(activate(work,"Apply",value,scope)~=false,work.status);settle(app)
        observed("change","Apply changes the "..scope.." preference through the real form callback",state(app,key),{value=value,origin=scope})
    end
    for _,scope in ipairs(spec.scopes) do
        for _,invalid in ipairs(spec.invalid) do
            local value=invalid.value
            if invalid.special=="nan" then value=0/0 elseif invalid.special=="infinity" then value=math.huge
            elseif invalid.special=="control" then value="bad"..string.char(0)
            elseif invalid["repeat"] then value=string.rep("x",invalid["repeat"]) end
            local before=state(app,key);local prefs=assert(Json.encode(app.prefs))
            local ok,reason=app:dispatch({type="setSetting",key=key,value=value,scope=scope})
            observed("invalid","public App rejects "..invalid.name.." at "..scope,
                {accepted=ok,hasReason=type(reason)=="string" and #reason>0,state=state(app,key),layersUnchanged=Json.encode(app.prefs)==prefs},
                {accepted=false,hasReason=true,state=before,layersUnchanged=true})
            work:editSetting(Settings.byKey[key])
            local accepted=activate(work,"Apply",value,scope)
            observed("invalid","settings form rejects "..invalid.name.." at "..scope,
                {accepted=accepted,state=state(app,key),layersUnchanged=Json.encode(app.prefs)==prefs},
                {accepted=false,state=before,layersUnchanged=true})
        end
    end
    for _,scope in ipairs({"unknown","world","session"}) do
        local allowed=false;for _,s in ipairs(spec.scopes) do allowed=allowed or scope==s end
        if not allowed then
            local before=state(app,key);local prefs=Json.encode(app.prefs)
            for _,kind in ipairs({"setSetting","resetSetting"}) do
                local ok,reason=app:dispatch({type=kind,key=key,value=spec.change,scope=scope})
                observed("invalid",kind.." rejects unsupported scope "..scope,
                    {accepted=ok,hasReason=type(reason)=="string",state=state(app,key),layersUnchanged=Json.encode(app.prefs)==prefs},
                    {accepted=false,hasReason=true,state=before,layersUnchanged=true})
            end
        end
    end
    app:flush();settle(app)
    local persisted=global:load("settings")
    local world=app.storage:load("settings")
    local restored,restoredBridge=fixture(files);settle(restored)
    local worldEnabled=#spec.scopes>1
    observed("persist","new App loads global and world but drops temporary session choices",
        {state=state(restored,key),global=persisted.values[key],world=nullable(world and world.values[key]),
            sessionEmpty=not Tables.any(restored.prefs.session),requestedProfile=restoredBridge.requestedProfile or Json.null},
        {state={value=choose(worldEnabled,spec.default,spec.change),origin=worldEnabled and "world" or "global"},global=spec.change,
            world=choose(worldEnabled,spec.default,Json.null),sessionEmpty=true,requestedProfile=key=="privacy.profile" and spec.change or "default"})
    for index=#spec.scopes,1,-1 do
        local scope=spec.scopes[index]
        work:editSetting(Settings.byKey[key]);assert(activate(work,"Reset",nil,scope)~=false,work.status);settle(app)
        local origin=spec.scopes[index-1] or "default"
        local value=choose(origin=="global",spec.change,spec.default)
        observed("reset","Reset removes only the "..scope.." layer",{state=state(app,key),removed=app.prefs[scope][key]==nil},
            {state={value=value,origin=origin},removed=true})
    end
    app:flush();settle(app)
    local reset=fixture(files);settle(reset)
    observed("reset","reset persists across construction of a new App",state(reset,key),{value=spec.default,origin="default"})
    dispatch(reset,{type="import",kind="settings",text=assert(Json.encode({schema=1,kind="settings",values={[key]=spec.change}}))})
    observed("change","settings preset import requires an explicit ready preview",
        {state=state(reset,key),ready=reset:view().importPreview.status=="ready"},{state={value=spec.default,origin="default"},ready=true})
    dispatch(reset,{type="import",kind="settings",apply=true,previewId=reset:view().importPreview.id})
    observed("change","explicit preset Apply uses declared persistent ownership",state(reset,key),
        {value=spec.change,origin=key=="privacy.profile" and "global" or "world"})
    local damaged,_,damagedFiles,damagedGlobal=fixture();settle(damaged)
    local function storeSettings(store,values)
        local job=store:saveJob("settings",{schema=1,values=values})
        for _=1,10000 do local result=job.step(64);assert(not result.error,result.error);if result.done then return end end
        error("Invalid saved settings setup did not finish")
    end
    local invalidValue=spec.invalid[1].value
    if worldEnabled then
        storeSettings(damagedGlobal,{[key]=spec.change});storeSettings(damaged.storage,{[key]=invalidValue})
    else storeSettings(damagedGlobal,{[key]=invalidValue}) end
    local fallback=fixture(damagedFiles);settle(fallback)
    local fallbackWork=workFor(fallback);fallbackWork:editSetting(Settings.byKey[key])
    local rejectedLayer=false
    for _,failure in ipairs(fallback:view().settings.errors) do
        if failure.key==key and failure.scope==choose(worldEnabled,"world","global") then rejectedLayer=true end
    end
    observed("invalid","invalid saved override falls back to the valid lower layer and is explained in the form",
        {state=state(fallback,key),rejectedLayer=rejectedLayer,formExplainsRejection=fallbackWork.dialog.description:find("Rejected override",1,true)~=nil},
        {state={value=choose(worldEnabled,spec.change,spec.default),origin=choose(worldEnabled,"global","default")},rejectedLayer=true,formExplainsRejection=true})
    local rejected=spec.invalid[1].value
    local before=state(reset,key)
    local accepted,reason=reset:dispatch({type="import",kind="settings",text=assert(Json.encode({schema=1,kind="settings",values={[key]=rejected}}))})
    observed("invalid","invalid settings import preserves the accepted preference",
        {accepted=accepted,hasReason=type(reason)=="string",state=state(reset,key),noPreview=reset:view().importPreview==nil},
        {accepted=false,hasReason=true,state=before,noPreview=true})
    local receipt={status="pass",assertions=assertions,defaultProvenance=spec.defaultProvenance,
        limitations={physicalPersistence="Storage adapter uses disposable in-memory files. Native filesystem and reconnect remain pending.",
            controls="Actual Workspace callbacks run with form-widget doubles. Mouse, keyboard, controller and rendered UI remain pending.",
            consumerEffect="This setting's downstream game effect is not qualified by its value and layer assertions.",
            unsupported=spec.unsupported.reason},requiredContexts={sp="pending",dedicated_mp="pending",hosted_mp="pending"}}
    print("SETTINGS_RECEIPT "..assert(Json.encode({key=key,result=receipt},{maxBytes=262144,maxNodes=30000,maxString=16384})))
    count=count+1
end
print("PASS settings fixed expectations and App/UI contract for "..count.." entries")
