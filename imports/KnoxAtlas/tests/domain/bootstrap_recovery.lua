local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local originalRequire=require
local previousEvents,previousAtlas,previousDisconnect,previousPlayer=Events,KnoxAtlas,ISServerDisconnectUI_OnServerDisconnectUI,getPlayer
local events={}
for _,name in ipairs({"OnCreatePlayer","OnConnected","OnGameStart","OnTickEvenPaused","OnMainMenuEnter","OnSave","OnPostSave","OnDisconnect"}) do
    events[name]={Add=function() end}
end
Events=events; KnoxAtlas=nil; getPlayer=nil; ISServerDisconnectUI_OnServerDisconnectUI=function() end
local selectedProfile,scopes,forwarded=nil,{},nil
local future={schema=1,values={["privacy.profile"]="future-profile",["route.objective"]="fuel"},nested={schema=2}}
local futureStatus={readOnly=true,state="future",raw=' {"schema":1,"nested":{"schema":2}} '}
local bridge={build="fixture"}
bridge.player=function() return {} end
bridge.advance=function() end
bridge.storageIO=function() return {} end
bridge.scope=function(_,profile) selectedProfile=profile; return {id=profile or "default-profile",maps="fixture-map",mods="fixture-mods"} end
require=function(name)
    if name=="KnoxAtlas/Bridge" then return {new=function() return bridge end} end
    if name=="KnoxAtlas/Storage" then return {new=function(_,scope)
        scopes[#scopes+1]=scope.id
        if scope.id=="global" then return {load=function() return future,futureStatus end} end
        return {}
    end} end
    if name=="KnoxAtlas/App" then return {new=function(_,_,options) forwarded=options; return {} end} end
    if name=="KnoxAtlas/UI" then return {install=function() return function() end end,open=function(app) return app end} end
    if name=="KnoxAtlas/TransferObserver" then return {install=function() return function() end end} end
    return originalRequire(name)
end
local atlas=originalRequire("KnoxAtlas")
local app=atlas.open(0)
require=originalRequire; Events=previousEvents; KnoxAtlas=previousAtlas; ISServerDisconnectUI_OnServerDisconnectUI=previousDisconnect; getPlayer=previousPlayer
assert(app and forwarded,"The public bootstrap must construct the App")
assert(selectedProfile=="default" and scopes[2]=="default","A nested future global schema cannot choose the private store profile")
assert(not forwarded.global["privacy.profile"] and not forwarded.global["route.objective"],"Recognized future preference fields remain inactive")
assert(forwarded.globalRecovery.value==future and forwarded.globalRecovery.status==futureStatus,"The unmodified recovery record reaches App")
print("PASS public bootstrap quarantines future global settings before profile and storage selection")
return "PASS bootstrap recovery"
