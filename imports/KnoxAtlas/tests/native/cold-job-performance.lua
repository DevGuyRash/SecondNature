local Scheduler=require "KnoxAtlas/Scheduler"
local Bridge=require "KnoxAtlas/Bridge"
local BeforeScheduler=require "Before/Scheduler"
local BeforeBridge=require "Before/Bridge"
assert(type(probeNanos)=="function","the installed-engine probe must expose its monotonic clock")

local function clock() return math.floor(probeNanos()/1000000) end
local function list(count,read)
    return {size=function() return count end,get=function(_,index) return read(index+1) end}
end
local item={getFullName=function() return "Base.Book" end,getDisplayName=function() return "Book" end,
    getDisplayCategory=function() return "Literature" end,getActualWeight=function() return 0.5 end}
local buildingCount,roomCount=11999,4
local function building(index)
    return {getX=function() return index*10 end,getY=function() return 20 end,
        getW=function() return 10 end,getH=function() return 10 end,getIDString=function() return "B"..index end,
        getRooms=function() return list(roomCount,function(room)
            return {getName=function() return "library" end,getX=function() return index*10+room end,
                getY=function() return 20 end,getW=function() return 2 end,getH=function() return 6 end,
                getZ=function() return 0 end,getIDString=function() return "B"..index.."R"..room end}
        end) end}
end
getScriptManager=function() return {getAllItems=function() return list(1,function() return item end) end,
    getAllVehicleScripts=function() return list(0) end,getAllRecipes=function() return list(0) end,
    getAllCraftRecipes=function() return list(0) end,FindItem=function() return item end} end
getWorld=function() return {getMetaGrid=function() return {getBuildings=function() return list(buildingCount,building) end} end} end
getTimestampMs=clock
getGameVersion=function() return "42-native-synthetic" end
SuburbsDistributions={library={shelves={rolls=1,items={"Book",1}}}}

local function measure(side)
    local module=side=="before" and BeforeScheduler or Scheduler
    local bridge=(side=="before" and BeforeBridge or Bridge).new(0)
    local scheduler=module.new(clock)
    local counts={persist=0,snapshot=0}
    local checksum=0
    for _,entry in ipairs({{key="persist",priority=4},{key="snapshot",priority=6}}) do
        local key=entry.key
        scheduler:submit(module.job(key,entry.priority,"fixture",function(pulse)
            while true do
                for i=1,96 do checksum=(checksum+i)%65521 end
                counts[key]=counts[key]+1
                pulse()
            end
        end))
    end
    local source,failure
    scheduler:submit(bridge:catalogJob(),function(value,error) source,failure=value,error end)
    local started=probeNanos()
    local ticks,maximum,over5=0,0,0
    while not source and not failure and ticks<200000 do
        local before=probeNanos()
        scheduler:tick(1,64)
        local elapsed=(probeNanos()-before)/1000000
        maximum=math.max(maximum,elapsed)
        if elapsed>5 then over5=over5+1 end
        ticks=ticks+1
    end
    local total=(probeNanos()-started)/1000000
    assert(not failure,failure)
    assert(source and #source.records==59998 and #source.relations==95994,
        "timed acquisition must retain one item,59995 locations,two loot nodes,and all95994 joins")
    local rooms,buildings,book,sumX,sumY=0,0,0,0,0
    for _,record in ipairs(source.records) do
        if record.kind=="room" then rooms=rooms+1
        elseif record.kind=="building" then buildings=buildings+1
        elseif record.id=="item:Base.Book" then book=book+1 end
        if record.point then sumX=sumX+record.point.x; sumY=sumY+record.point.y end
    end
    assert(rooms==47996 and buildings==11999 and book==1 and not source.coverage.recordLimit,
        "timed work must enumerate every hand-counted synthetic location without reaching the cap")
    assert(sumX==3599927981 and sumY==1403883,"timed output must retain the hand-calculated location coordinate totals")
    scheduler:shutdown()
    return {side=side,totalMs=total,maxTickMs=maximum,over5=over5,ticks=ticks,
        persist=counts.persist,snapshot=counts.snapshot,checksum=checksum,records=#source.records,relations=#source.relations}
end

local samples={}
for pair=1,5 do
    local order=pair%2==1 and {"before","after"} or {"after","before"}
    for _,side in ipairs(order) do
        local result=measure(side)
        samples[#samples+1]=result
        print("SAMPLE pair="..pair.." side="..side.." totalMs="..result.totalMs.." maxTickMs="..result.maxTickMs
            .." over5="..result.over5.." ticks="..result.ticks.." persist="..result.persist.." snapshot="..result.snapshot
            .." checksum="..result.checksum.." records="..result.records.." relations="..result.relations)
    end
end
for _,side in ipairs({"before","after"}) do
    for _,metric in ipairs({"totalMs","maxTickMs","ticks","over5"}) do
        local values={}
        for _,sample in ipairs(samples) do if sample.side==side then values[#values+1]=sample[metric] end end
        table.sort(values)
        print("SUMMARY side="..side.." metric="..metric.." min="..values[1].." median="..values[3].." max="..values[5])
    end
end
return "PASS five alternating native-engine synthetic cold-job pairs; not live frame or startup timing"
