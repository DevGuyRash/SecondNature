local Json=require "KnoxAtlas/Json"
local SourcePolicy={}
SourcePolicy.fieldKeys={"definition","placement","labels","classifications"}
SourcePolicy.fieldChoices={"fallback","supplementary","preferred"}
local ranks={fallback=500,supplementary=1000,preferred=2500}
local fields={definition=true,placement=true,labels=true,classifications=true}
local function identifier(value)
    return type(value)=="string" and #value>0 and #value<=256 and not value:find("[%z\1-\31]")
end
local function list(value,label,maximum)
    if not Json.isDataTable(value) or value==Json.null then return nil,"Invalid "..label end
    local count,seen,out=0,{},Json.array()
    for key in pairs(value) do
        if type(key)~="number" or key%1~=0 or key<1 or key>maximum then return nil,"Invalid "..label end
        count=count+1
    end
    if count~=#value then return nil,"Invalid "..label end
    for _,id in ipairs(value) do
        if not identifier(id) or seen[id] then return nil,"Invalid "..label end
        seen[id]=true;out[#out+1]=id
    end
    table.sort(out)
    return out
end
function SourcePolicy.normalize(config,globalPrecedence)
    if not Json.isDataTable(config) or config==Json.null or Json.isArray(config) then return nil,"Invalid source policy" end
    local out={}
    if config.enabled~=nil then
        if type(config.enabled)~="boolean" then return nil,"Source enabled must be on or off" end
        out.enabled=config.enabled
    end
    for _,key in ipairs({"domains","regions"}) do
        if config[key]~=nil then
            local values,error=list(config[key],"selected source "..key,key=="domains" and 64 or 512)
            if not values then return nil,error end
            out[key]=values
        end
    end
    if config.policy~=nil then
        if not ({manual=true,on_load=true,interval=true,combined=true})[config.policy] then return nil,"Invalid source refresh policy" end
        out.policy=config.policy
    end
    if config.intervalHours~=nil then
        local hours=config.intervalHours
        if type(hours)~="number" or hours~=hours or hours<1 or hours>87600 then return nil,"Source interval must be from 1 to 87600 hours" end
        out.intervalHours=hours
    end
    local precedence=config.precedence or globalPrecedence or "fallback"
    if precedence=="local_first" then precedence="fallback" end
    if precedence~="fallback" and precedence~="supplementary" then return nil,"Invalid source precedence" end
    if config.precedence~=nil then out.precedence=precedence end
    if config.fieldPrecedence~=nil then
        if not Json.isDataTable(config.fieldPrecedence) or config.fieldPrecedence==Json.null or Json.isArray(config.fieldPrecedence) then return nil,"Invalid field precedence" end
        out.fieldPrecedence={}
        for key,value in pairs(config.fieldPrecedence) do
            if not fields[key] or not ranks[value] then return nil,"Invalid source field precedence" end
            out.fieldPrecedence[key]=value
        end
    end
    return out
end
function SourcePolicy.effective(config,globalPrecedence)
    local normalized,error=SourcePolicy.normalize(config,globalPrecedence)
    if not normalized then return nil,error end
    local precedence=normalized.precedence or globalPrecedence or "fallback"
    if precedence=="local_first" then precedence="fallback" end
    local values,origins,modes={},{},{}
    for _,key in ipairs(SourcePolicy.fieldKeys) do
        local selected=(normalized.fieldPrecedence or {})[key]
        local mode=selected or (precedence=="supplementary" and (key=="labels" and "preferred" or "supplementary") or "fallback")
        values[key]=ranks[mode];modes[key]=mode;origins[key]=selected and "field" or normalized.precedence and "source" or "global"
    end
    return {config=normalized,precedence=precedence,fieldPrecedence=values,fieldModes=modes,fieldOrigins=origins}
end
function SourcePolicy.region(record)
    local properties=type(record.properties)=="table" and record.properties or {}
    local found
    for _,field in ipairs({{record,"regionId"},{properties,"regionId"},{properties,"region"}}) do
        local value=field[1][field[2]]
        if value~=nil then
            if not identifier(value) or found and value~=found then return nil,"ambiguous_or_invalid" end
            found=value
        end
    end
    return found
end
function SourcePolicy.allowsRegion(regions,record)
    if regions==nil then return true end
    local id=SourcePolicy.region(record)
    if not id then return false end
    for _,allowed in ipairs(regions) do if allowed==id then return true end end
    return false
end
function SourcePolicy.knownRegions(partition,pulse)
    local seen,out={},Json.array()
    for _,values in ipairs({partition.records or {},partition.roads or {}}) do
        for _,record in ipairs(values) do
            local id=SourcePolicy.region(record)
            if id and not seen[id] then
                if #out>=512 then table.sort(out);return out,{partial=true,reason="Only the first 512 distinct declared regions are listed. Other records remain governed by their exact declared region."} end
                seen[id]=true;out[#out+1]=id
            end
            if pulse then pulse() end
        end
    end
    table.sort(out)
    return out,{partial=false}
end
return SourcePolicy
