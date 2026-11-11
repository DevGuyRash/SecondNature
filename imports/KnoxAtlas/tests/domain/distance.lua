local root=(arg and arg[0] or ""):match("^(.*)/tests/domain/distance.lua$") or "."
if package then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Distance=require "KnoxAtlas/Distance"
for _,row in ipairs({{12.6,"tiles","13","tiles"},{0,"metric","0","m"},{999,"metric","999","m"},
    {999.9999,"metric","1000","m"},{1000,"metric","1.0","km"},{1000.0001,"metric","1.0","km"},
    {1249.9999,"metric","1.2","km"},{1250,"metric","1.3","km"},{1250.0001,"metric","1.3","km"},
    {0.15239999,"imperial","0","ft"},{0.1524,"imperial","1","ft"},{0.15240001,"imperial","1","ft"},
    {0.3048,"imperial","1","ft"},{1609.3439,"imperial","5280","ft"},
    {1609.344,"imperial","1.0","mi"},{1609.3441,"imperial","1.0","mi"},
    {2011.6799999999998,"imperial","1.2","mi"},{2011.68,"imperial","1.3","mi"},
    {2011.6800000000003,"imperial","1.3","mi"},{2333.5487999999996,"imperial","1.4","mi"},
    {2333.5488,"imperial","1.5","mi"},{2333.5488000000005,"imperial","1.5","mi"},
    {3218.688,"imperial","2.0","mi"}}) do
    local number,unit=Distance.format(row[1],row[2],true)
    assert(number==row[3] and unit==row[4],"Independent standard distance conversion failed for "..tostring(row[1]).." "..row[2])
end
local number,unit=Distance.format(2011.68,"tiles",true)
assert(number=="2012" and unit=="tiles","Default tiles must retain whole-tile rounding")
number,unit=Distance.format(2011.68,"unknown",true)
assert(number=="2012" and unit=="tiles","Unknown preferences must retain tile presentation")
number,unit=Distance.format(1250,"metric",false)
assert(number=="1250" and unit=="tiles","An unverified build must keep native tile presentation")
number,unit=Distance.format(2011.68,"imperial",false)
assert(number=="2012" and unit=="tiles","An unverified build cannot convert an imperial tie")
for _,value in ipairs({false,"12",-1,0/0,math.huge,-math.huge}) do assert(Distance.format(value,"metric",true)==nil,"Unknown or invalid distances must stay unavailable") end
assert(Distance.format(nil,"metric",true)==nil)
local Bridge=require "KnoxAtlas/Bridge"
local originalVersion,originalCore=getGameVersion,getCore
getCore=nil
for _,row in ipairs({{"42.22.2",true},{"42.22.3",false},{"unknown",false}}) do
    getGameVersion=function() return row[1] end
    assert(Bridge.new():capabilities().distanceConversion==row[2],"Distance conversion must retain its reviewed-build gate")
end
getGameVersion,getCore=originalVersion,originalCore
print("PASS distance presentation with native meter contract and exact international foot/mile definitions")
print("PASS 2011.68 m is 1.25 international miles and rounds to 1.3 mi; 2333.5488 m is 1.45 miles and rounds to 1.5 mi")
