local Data=require "KnoxAtlas/CatalogData"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local NativeIds={}
local blank=string.rep("A",256)

local function prefix(data,kind) return kind..":"..data.mapId..":" end

local function suffixAt(stream,index)
    if index<1 or index>stream.count then return nil end
    local chunk=math.floor((index-1)/128)+1
    local offset=Data.number(stream.offsets[chunk],((index-1)%128)*4+1)
    local value=stream.chunks[chunk]
    local length=value:byte(offset)-33
    return value:sub(offset+1,offset+length)
end

local function slotAt(data,index)
    local value=data.slots[math.floor(index/64)+1]
    return value and Data.number(value,(index%64)*4+1) or 0
end

local function setSlot(data,index,reference)
    local chunk=math.floor(index/64)+1
    local value=data.slots[chunk] or blank
    local offset=(index%64)*4+1
    data.slots[chunk]=value:sub(1,offset-1)..Data.ordinal(reference)..value:sub(offset+4)
end

local function hash(value,room,capacity)
    local tail=tonumber(value:sub(-8))
    return ((tail%65521)*257+math.floor(tail/65521)*17+(room and 131071 or 0))%capacity
end

local function parse(data,id)
    if type(id)~="string" then return nil end
    local room=id:sub(1,5)=="room:"
    local kind=room and "room" or "building"
    local expected=prefix(data,kind)
    if id:sub(1,#expected)~=expected then return nil end
    local value=id:sub(#expected+1)
    if #value<1 or #value>20 or not value:match("^%-?%d+$") then return nil end
    return value,room
end

function NativeIds.idAt(data,room,index)
    local value=suffixAt(room and data.rooms or data.buildings,index)
    return value and prefix(data,room and "room" or "building")..value or nil
end

local function find(data,value,room,get,pulse)
    local slot=hash(value,room,data.capacity)
    for probe=1,data.capacity do
        local reference=slotAt(data,slot)
        if reference==0 then return nil,slot,probe end
        local storedRoom=reference%2==1
        if storedRoom==room then
            local index=storedRoom and (reference-1)/2 or reference/2
            if get(storedRoom,index)==value then return reference,slot,probe end
        end
        slot=(slot+1)%data.capacity
        if pulse and probe%32==0 then pulse() end
    end
    JobBoundary.fail("Native identity index has no free slot")
end

function NativeIds.find(data,id,pulse)
    local value,room=parse(data,id)
    if not value then return nil end
    return find(data,value,room,function(isRoom,index) return suffixAt(isRoom and data.rooms or data.buildings,index) end,pulse)
end

function NativeIds.reuseEqualColumns(data,prior,pulse)
    if type(prior)~="table" or prior.version~=data.version or prior.mapId~=data.mapId
        or type(prior.slots)~="table" or type(prior.buildings)~="table" or type(prior.rooms)~="table"
        or type(prior.buildings.chunks)~="table" or type(prior.buildings.offsets)~="table"
        or type(prior.rooms.chunks)~="table" or type(prior.rooms.offsets)~="table" then return end
    local function reuse(current,previous)
        for key,value in pairs(current) do
            local previousValue=previous[key]
            if type(value)=="string" and type(previousValue)=="string" and value==previousValue then current[key]=previousValue end
            if pulse then pulse() end
        end
    end
    reuse(data.slots,prior.slots)
    reuse(data.buildings.chunks,prior.buildings.chunks)
    reuse(data.buildings.offsets,prior.buildings.offsets)
    reuse(data.rooms.chunks,prior.rooms.chunks)
    reuse(data.rooms.offsets,prior.rooms.offsets)
end

function NativeIds.builder(mapId,expected,pulse)
    local capacity=128
    while capacity<math.max(1,expected or 131072)*2 do capacity=capacity*2 end
    local data={version=1,mapId=mapId,capacity=capacity,slots={},buildings={count=0,chunks={},offsets={}},rooms={count=0,chunks={},offsets={}}}
    local pending={{parts={},offsets={},values={},bytes=0},{parts={},offsets={},values={},bytes=0}}
    local finished=false
    local function step() if pulse then pulse() end end
    local function live(room,index)
        local stream=room and data.rooms or data.buildings
        local buffer=pending[room and 2 or 1]
        local committed=#stream.chunks*128
        if index>committed then return buffer.values[index-committed] end
        return suffixAt(stream,index)
    end
    local function flush(room)
        local stream=room and data.rooms or data.buildings
        local number=room and 2 or 1
        local buffer=pending[number]
        if #buffer.values>0 then
            stream.chunks[#stream.chunks+1]=table.concat(buffer.parts)
            stream.offsets[#stream.offsets+1]=table.concat(buffer.offsets)
            pending[number]={parts={},offsets={},values={},bytes=0}
        end
    end
    local function grow()
        local count=data.buildings.count+data.rooms.count
        if count*2<data.capacity then return end
        data.capacity=data.capacity*2;data.slots={}
        for _,room in ipairs({false,true}) do
            local stream=room and data.rooms or data.buildings
            for index=1,stream.count do
                local value=live(room,index)
                local _,slot=find(data,value,room,live,step)
                setSlot(data,slot,room and index*2+1 or index*2);step()
            end
        end
    end
    local function add(id,room)
        if finished then JobBoundary.fail("Native identity source is already complete") end
        local value,parsedRoom=parse(data,id)
        if not value or parsedRoom~=room then JobBoundary.fail("Native metadata identity is outside its exact map frame") end
        grow()
        local existing,slot,probes=find(data,value,room,live,step)
        data.maxInsertProbes=math.max(data.maxInsertProbes or 0,probes)
        if existing then JobBoundary.fail("Native metadata repeats a strong identity") end
        local stream=room and data.rooms or data.buildings
        local buffer=pending[room and 2 or 1]
        stream.count=stream.count+1
        buffer.offsets[#buffer.offsets+1]=Data.ordinal(buffer.bytes+1)
        buffer.parts[#buffer.parts+1]=string.char(#value+33)..value
        buffer.values[#buffer.values+1]=value;buffer.bytes=buffer.bytes+#value+1
        setSlot(data,slot,room and stream.count*2+1 or stream.count*2)
        if #buffer.values==128 then flush(room) end
        step();return stream.count
    end
    local function finish()
        if finished then JobBoundary.fail("Native identity source is already complete") end
        flush(false);flush(true);finished=true;pending=nil
        return data
    end
    return {storage=data,building=function(id) return add(id,false) end,room=function(id) return add(id,true) end,finish=finish}
end

return NativeIds
