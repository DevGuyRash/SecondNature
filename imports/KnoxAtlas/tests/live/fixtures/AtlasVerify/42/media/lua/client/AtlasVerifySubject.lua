local Subject={}
local function call(object,name,...)
    if not object or type(object[name])~="function" then return nil end
    local ok,value=pcall(object[name],object,...)
    if ok then return value end
end
local function global(name,...)
    if type(_G[name])~="function" then return nil end
    local ok,value=pcall(_G[name],...)
    if ok then return value,true end
end
local function boolean(value)
    if type(value)=="boolean" then return value end
    return "unknown"
end
function Subject.capture()
    local player,playerKnown=global("getSpecificPlayer",0)
    local playerPresent="unknown"
    if playerKnown then playerPresent=player~=nil end
    local client,server=global("isClient"),global("isServer")
    local mode="unknown"
    if client==false and server==false then mode="sp"
    elseif client==true then mode="mp" end
    local role=call(player,"getRole")
    local active=global("getActivatedMods")
    local count=call(active,"size")
    local mods,complete={},false
    if type(count)=="number" and count>=0 and count<=1024 and count==math.floor(count) then
        complete=true
        for index=0,count-1 do
            local id=call(active,"get",index)
            if type(id)~="string" then complete=false; break end
            mods[#mods+1]=id
        end
    end
    return {capturedAtMs=global("getTimestampMs"),readOnly=true,mode=mode,
        isClient=boolean(client),isServer=boolean(server),playerPresent=playerPresent,
        world=call(global("getWorld"),"getWorld"),roleName=call(role,"getName") or "unknown",
        privileges={godMode=boolean(call(player,"isGodMod")),invisible=boolean(call(player,"isInvisible"))},
        privilegeQualification="partial",activeMods={complete=complete,ids=mods}}
end
return Subject
