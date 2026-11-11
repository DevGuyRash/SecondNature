local JobBoundary=require "KnoxAtlas/JobBoundary"
local check=JobBoundary.check
local Checksum={}
local MOD=4294967296
local function unsigned(value)
    value=value%MOD
    return value<0 and value+MOD or value
end
local function slow(text,reverse,pulse)
    local value=0
    if reverse then for i=#text,1,-1 do value=(value*31+text:byte(i))%MOD;if pulse and i%512==0 then pulse() end end
    else for i=1,#text do value=(value*31+text:byte(i))%MOD;if pulse and i%512==0 then pulse() end end end
    return value
end
function Checksum.new(pulse)
    local list
    if type(ArrayList)=="table" and type(ArrayList.new)=="function" then
        local ok,value=pcall(ArrayList.new)
        if ok and value then
            local ready=pcall(function()value:add("");return value:hashCode()end)
            if ready then list=value end
        end
    end
    local first,second,bytes,count=7,17,0,0
    local function pair(text)
        check(type(text)=="string" and #text<=65536,"Native cache checksum block exceeds its bound")
        if not list then return slow(text,false,pulse),slow(text,true,pulse) end
        list:set(0,text);local forward=unsigned(list:hashCode()-31)
        list:set(0,text:reverse());local reverse=unsigned(list:hashCode()-31)
        list:set(0,"")
        return forward,reverse
    end
    return {block=function(text)
        local a,b=pair(text)
        return string.format("%08x%08x",a,b)
    end,add=function(text)
        local a,b=pair(text)
        first=(first*65599+a+#text)%2147483647
        second=(second*33+b+#text)%MOD
        bytes=bytes+#text;count=count+1
    end,finish=function()return string.format("%08x%08x",first,second),bytes,count end}
end
return Checksum
