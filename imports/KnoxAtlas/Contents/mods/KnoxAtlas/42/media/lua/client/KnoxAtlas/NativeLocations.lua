local Data=require "KnoxAtlas/CatalogData"
local NativeIds=require "KnoxAtlas/NativeIds"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Native={}
local alphabet="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local digits={}
for index=1,#alphabet do digits[alphabet:byte(index)]=index-1 end
local empty={}
local approachReason="Static building metadata does not establish a reachable ground approach."

local function integer(value)
    return type(value)=="number" and value==value and value%1==0 and math.abs(value)<17179869184
end

local function encode(value)
    if not integer(value) then JobBoundary.fail("Invalid native geometry integer") end
    value=value<0 and -value*2+1 or value*2
    local high=math.floor(value/16777216)
    local a,b=math.floor(high/64)+1,high%64+1
    return alphabet:sub(a,a)..alphabet:sub(b,b)..Data.ordinal(value%16777216)
end

local function decode(value,offset)
    local a,b=value:byte(offset,offset+1)
    a,b=digits[a],digits[b]
    if a==nil or b==nil then JobBoundary.fail("Invalid native geometry column") end
    local number=(a*64+b)*16777216+Data.number(value,offset+2)
    return number%2==1 and -(number-1)/2 or number/2
end

local function row(chunks,index,width)
    return chunks[math.floor((index-1)/128)+1],((index-1)%128)*width+1
end

function Native.builder(mapId,lineage,pulse,expected)
    local ids=NativeIds.builder(mapId,expected,pulse)
    local data={version=2,mapId=mapId,lineageId=lineage,ids=ids.storage,names={},
        buildings={},rooms={},categories={},roomTypes={},buildingCount=0,roomCount=0}
    local names,types={},{}
    local buildingRows,roomRows={},{}
    local active,finished
    local function step() if pulse then pulse() end end
    local function name(value)
        if type(value)~="string" or #value>4096 then JobBoundary.fail("Invalid native geometry name") end
        local index=names[value]
        if not index then index=#data.names+1;names[value]=index;data.names[index]=value end
        return index
    end
    local function append(chunks,parts,value)
        parts[#parts+1]=value
        if #parts==128 then chunks[#chunks+1]=table.concat(parts);return {} end
        return parts
    end
    local function beginBuilding(id,x,y,width,height)
        if finished or active then JobBoundary.fail("Native building acquisition is not at a record boundary") end
        if not integer(x) or not integer(y) or not integer(width) or not integer(height) then JobBoundary.fail("Invalid native building bounds") end
        local x2,y2=x*2+width,y*2+height
        if math.abs(x2)>20000000 or math.abs(y2)>20000000 then JobBoundary.fail("Native building coordinates exceed the world frame") end
        data.buildingCount=data.buildingCount+1
        local index=data.buildingCount
        if ids.building(id)~=index then JobBoundary.fail("Native building ordinals diverged") end
        active={index=index,x2=x2,y2=y2,width=width,height=height,first=data.roomCount+1}
        step();return index
    end
    local function addRoom(id,label,x2,y2,z,parent)
        if finished or not active or parent~=active.index then JobBoundary.fail("Native room has no acquired building") end
        if not integer(x2) or not integer(y2) or math.abs(x2)>20000000 or math.abs(y2)>20000000
            or not integer(z) or z < -32 or z>64 then JobBoundary.fail("Native room coordinates exceed the world frame") end
        local labelIndex=name(label)
        data.roomCount=data.roomCount+1
        local index=data.roomCount
        if ids.room(id)~=index then JobBoundary.fail("Native room ordinals diverged") end
        roomRows=append(data.rooms,roomRows,encode(x2)..encode(y2)..string.char(z+33)..Data.ordinal(parent)..Data.ordinal(labelIndex))
        local bucket=types[label]
        if not bucket then bucket={chunks={},parts={}};types[label]=bucket end
        bucket.parts[#bucket.parts+1]=Data.ordinal(index)
        if #bucket.parts==64 then bucket.chunks[#bucket.chunks+1]=table.concat(bucket.parts);bucket.parts={} end
        step();return index
    end
    local function endBuilding(labels)
        if finished or not active then JobBoundary.fail("Native building acquisition has no active record") end
        local values={}
        for _,label in ipairs(labels) do values[#values+1]=Data.ordinal(name(label));step() end
        local display=#labels>0 and table.concat(labels,", ") or "Mapped building"
        local packed=encode(active.x2)..encode(active.y2)..encode(active.width)..encode(active.height)..Data.ordinal(name(display))
            ..Data.ordinal(active.first)..Data.ordinal(data.roomCount-active.first+1)
        buildingRows=append(data.buildings,buildingRows,packed)
        data.categories[active.index]=table.concat(values)
        active=nil;step()
    end
    local function finish(signature)
        if finished or active then JobBoundary.fail("Native geometry acquisition is incomplete") end
        if #buildingRows>0 then data.buildings[#data.buildings+1]=table.concat(buildingRows) end
        if #roomRows>0 then data.rooms[#data.rooms+1]=table.concat(roomRows) end
        for label,bucket in pairs(types) do
            if #bucket.parts>0 then bucket.chunks[#bucket.chunks+1]=table.concat(bucket.parts) end
            data.roomTypes[label]=bucket.chunks;step()
        end
        ids.finish();ids=nil
        finished=true;data.signature=signature
        names,types,buildingRows,roomRows=nil,nil,nil,nil
        return Native.source(data)
    end
    return {storage=data,beginBuilding=beginBuilding,addRoom=addRoom,endBuilding=endBuilding,finish=finish,
        count=function() return data.buildingCount+data.roomCount end}
end

function Native.source(data)
    local defaults={id="local_game",entitySourceIds={"local_game"},entityLineageIds={data.lineageId}}
    local source={kind="native-locations",storage=data,signature=data.signature,count=data.buildingCount+data.roomCount,
        normalized=true,nativeLocations=data}
    function source.idAt(index)
        if index<1 or index>source.count then return nil end
        if index<=data.buildingCount then return NativeIds.idAt(data.ids,false,index) end
        return NativeIds.idAt(data.ids,true,index-data.buildingCount)
    end
    function source.indexOf(id,pulse)
        local reference=NativeIds.find(data.ids,id,pulse)
        if reference then return reference%2==0 and reference/2 or data.buildingCount+(reference-1)/2 end
    end
    function source.has(id,pulse) return NativeIds.find(data.ids,id,pulse)~=nil end
    local function materialize(reference,id,owner)
        owner=owner or defaults
        local properties,point,label,kind
        if reference>0 then
            local value,at=row(data.buildings,reference,36)
            point={x=decode(value,at)/2,y=decode(value,at+6)/2,z=0,mapId=data.mapId}
            label=data.names[Data.number(value,at+24)];kind="building"
            local categories={}
            local encoded=data.categories[reference]
            for offset=1,#encoded,4 do categories[#categories+1]=data.names[Data.number(encoded,offset)] end
            properties={category="building",roomCategories=categories,width=decode(value,at+12),height=decode(value,at+18)}
        else
            local index=-reference
            local value,at=row(data.rooms,index,21)
            local z=value:byte(at+12)-33
            point={x=decode(value,at)/2,y=decode(value,at+6)/2,z=z,mapId=data.mapId}
            label=data.names[Data.number(value,at+17)];kind="room"
            properties={category=label,buildingId=NativeIds.idAt(data.ids,false,Data.number(value,at+13)),floor=z}
        end
        properties.approachRequired=true;properties.approachStatus="requires_review";properties.requiresReview=true;properties.approachReason=approachReason
        return {id=id,kind=kind,name=label,point=point,aliases=empty,properties=properties,relationIds=empty,
            sourceIds=owner.entitySourceIds,lineageIds=owner.entityLineageIds,independentLineageCount=1,
            claims={{id="placement:"..id,sourceId=owner.id,lineageId=data.mapId,evidence="placement",point=point,
                applicability="matched",certainty="static_metadata",conditions=empty}}}
    end
    function source.resolve(id,owner,pulse)
        local reference=NativeIds.find(data.ids,id,pulse)
        if not reference then return nil end
        return materialize(reference%2==0 and reference/2 or -(reference-1)/2,id,owner)
    end
    function source.resolveAt(index,owner,id)
        if index<1 or index>source.count then return nil end
        local reference=index<=data.buildingCount and index or -(index-data.buildingCount)
        return materialize(reference,id or source.idAt(index),owner)
    end
    function source.pointAt(index)
        if index<=data.buildingCount then
            local value,at=row(data.buildings,index,36)
            return {x=decode(value,at)/2,y=decode(value,at+6)/2,z=0,mapId=data.mapId}
        end
        local value,at=row(data.rooms,index-data.buildingCount,21)
        return {x=decode(value,at)/2,y=decode(value,at+6)/2,z=value:byte(at+12)-33,mapId=data.mapId}
    end
    return source
end

function Native.roomId(data,index) return NativeIds.idAt(data.ids,true,index) end
function Native.buildingId(data,index) return NativeIds.idAt(data.ids,false,index) end
function Native.roomTypeCount(data,label)
    local values=data.roomTypes[label]
    return values and (#values-1)*64+#values[#values]/4 or 0
end
function Native.roomTypeId(data,label,index)
    local values=data.roomTypes[label]
    local value=values and values[math.floor((index-1)/64)+1]
    if not value then return nil end
    local offset=((index-1)%64)*4+1
    if offset>#value then return nil end
    return Native.roomId(data,Data.number(value,offset))
end

function Native.roomTypePosition(data,label,room)
    local values=data.roomTypes[label]
    if not values then return nil end
    local low,high=1,Native.roomTypeCount(data,label)
    while low<=high do
        local middle=math.floor((low+high)/2)
        local value=values[math.floor((middle-1)/64)+1]
        local ordinal=Data.number(value,((middle-1)%64)*4+1)
        if ordinal==room then return middle elseif ordinal<room then low=middle+1 else high=middle-1 end
    end
end

function Native.roomParent(data,index)
    local value,at=row(data.rooms,index,21)
    return NativeIds.idAt(data.ids,false,Data.number(value,at+13))
end

function Native.buildingRooms(data,index)
    local value,at=row(data.buildings,index,36)
    return Data.number(value,at+28),Data.number(value,at+32)
end

return Native
