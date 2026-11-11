local Data=require "KnoxAtlas/CatalogData"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Ids={}

function Ids.array(values,lookup)
    return {kind="array",values=values,lookup=lookup,count=#values}
end

function Ids.source(source,count)
    return {kind="source",source=source,count=count or source.count}
end

function Ids.concat(parts)
    local kept,ends,count={},{},0
    for _,part in ipairs(parts) do
        if part.count>0 then count=count+part.count;kept[#kept+1]=part;ends[#ends+1]=count end
    end
    if #kept==1 then return kept[1] end
    return {kind="concat",parts=kept,ends=ends,count=count}
end

function Ids.postings(bucket,source,offset)
    if bucket.count==nil then return Ids.array(bucket) end
    return {kind="postings",bucket=bucket,base=source,count=bucket.count,offset=offset}
end

local function postingOrdinal(series,index)
    local value=series.bucket[math.floor((index-1)/64)+1]
    local offset=((index-1)%64)*3+1
    local a,b,c=value:byte(offset,offset+2)
    return a*65536+b*256+c+1
end

function Ids.at(series,index)
    if not series or index<1 or index>series.count then return nil end
    if series.kind=="array" then return series.values[index] end
    if series.kind=="postings" then return Ids.at(series.base,postingOrdinal(series,index)) end
    if series.kind=="source" then return series.source.idAt(index) end
    if series.kind=="concat" then
        local low,high=1,#series.parts
        while low<high do
            local middle=math.floor((low+high)/2)
            if index<=series.ends[middle] then high=middle else low=middle+1 end
        end
        return Ids.at(series.parts[low],index-(series.ends[low-1] or 0))
    end
    if series.kind=="subset" then
        local chunk=series.chunks[math.floor((index-1)/64)+1]
        local ordinal=Data.number(chunk,((index-1)%64)*4+1)
        return ordinal==0 and series.virtual[index] or Ids.at(series.base,ordinal)
    end
    JobBoundary.fail("Invalid immutable ID sequence")
end

function Ids.locate(series,index)
    if not series or index<1 or index>series.count then return nil end
    if series.kind=="source" then return series.source,index end
    if series.kind=="postings" then return Ids.locate(series.base,postingOrdinal(series,index)) end
    if series.kind=="concat" then
        local offset=0
        for _,part in ipairs(series.parts) do
            if index<=offset+part.count then return Ids.locate(part,index-offset) end
            offset=offset+part.count
        end
    elseif series.kind=="subset" then
        local value=series.chunks[math.floor((index-1)/64)+1]
        local ordinal=Data.number(value,((index-1)%64)*4+1)
        if ordinal>0 then return Ids.locate(series.base,ordinal) end
    end
end

function Ids.indexOf(series,id)
    if series.kind=="subset" then
        if series.virtualSet[id] then return series.virtualSet[id] end
        local target=Ids.indexOf(series.base,id)
        if not target then return nil end
        if series.positions then
            local chunk=series.positions[math.floor((target-1)/64)+1]
            if not chunk then return nil end
            local position=Data.number(chunk,((target-1)%64)*4+1)
            return position>0 and position or nil
        end
        if series.ordered then
            local low,high=1,series.count
            while low<=high do
                local middle=math.floor((low+high)/2)
                local chunk=series.chunks[math.floor((middle-1)/64)+1]
                local ordinal=Data.number(chunk,((middle-1)%64)*4+1)
                if ordinal==target then return middle elseif ordinal==0 or ordinal>target then high=middle-1 else low=middle+1 end
            end
            return nil
        end
    end
    if series.kind=="postings" then
        local target=Ids.indexOf(series.base,id)
        if not target then return nil end
        local low,high=1,series.count
        while low<=high do
            local middle=math.floor((low+high)/2)
            local ordinal=postingOrdinal(series,middle)
            if ordinal==target then return middle elseif ordinal<target then low=middle+1 else high=middle-1 end
        end
        return nil
    end
    if series.kind=="source" then
        local index=series.source.indexOf(id)
        return index and index<=series.count and index or nil
    end
    if series.kind=="concat" then
        local offset=0
        for _,part in ipairs(series.parts) do
            local index=Ids.indexOf(part,id)
            if index then return offset+index end
            offset=offset+part.count
        end
        return nil
    end
    if series.kind=="array" and series.lookup then
        local index=series.lookup[id]
        if type(index)=="number" then return index end
        if not index then return nil end
    end
    for index=1,series.count do if Ids.at(series,index)==id then return index end end
end

function Ids.has(series,id)
    if not series then return false end
    if series.kind=="array" and series.lookup then return not not series.lookup[id] end
    if series.kind=="concat" then
        for _,part in ipairs(series.parts) do if Ids.has(part,id) then return true end end
        return false
    end
    if series.kind=="subset" then
        if series.virtualSet[id] then return true end
        local index=Ids.indexOf(series.base,id)
        if not index then return false end
        local word=math.floor((index-1)/24)+1
        if series.maskWords then
            local value=series.maskWords[word] or 0
            local flag=2^((index-1)%24)
            return value%(flag*2)>=flag
        end
        local chunk=series.mask[math.floor((word-1)/128)+1]
        if not chunk then return false end
        local offset=((word-1)%128)*4+1
        if offset>#chunk then return false end
        local value=Data.number(chunk,offset)
        local flag=2^((index-1)%24)
        return value%(flag*2)>=flag
    end
    return Ids.indexOf(series,id)~=nil
end

function Ids.each(series,first,last)
    local index=(first or 1)-1
    local maximum=math.min(last or series.count,series.count)
    return function() index=index+1;if index<=maximum then return Ids.at(series,index),index end end
end

function Ids.baseOrdinal(series,index)
    if series.kind=="postings" and series.offset~=nil then return postingOrdinal(series,index)+series.offset end
end

function Ids.builder(base,pulse,ordered)
    local chunks,parts,words,virtual,virtualSet={},{},{},{},{}
    local count,highest,finished,lastOrdinal,monotonic=0,0,false,0,true
    local virtualOrder={}
    local function step() if pulse then pulse() end end
    local function add(ordinal,id)
        if finished then JobBoundary.fail("Immutable ID sequence is already complete") end
        if ordinal then
            if ordinal%1~=0 or ordinal<1 or ordinal>base.count then JobBoundary.fail("Invalid matching record ordinal") end
            local word=math.floor((ordinal-1)/24)+1
            local flag=2^((ordinal-1)%24)
            local value=words[word] or 0
            if value%(flag*2)>=flag then return false end
            words[word]=value+flag;highest=math.max(highest,word)
            if ordinal<=lastOrdinal or #virtualOrder>0 then monotonic=false end
            lastOrdinal=ordinal
        else
            if type(id)~="string" then JobBoundary.fail("A virtual result requires an ID") end
            if virtualSet[id] then return false end
            virtualSet[id]=count+1;virtualOrder[#virtualOrder+1]=id
        end
        count=count+1
        if not ordinal then virtual[count]=id end
        if not ordered then
            parts[#parts+1]=Data.ordinal(ordinal or 0)
            if #parts==64 then chunks[#chunks+1]=table.concat(parts);parts={} end
        end
        step();return true
    end
    local function finish(finalizationPulse)
        local function step() if finalizationPulse then finalizationPulse() elseif pulse then pulse() end end
        if finished then JobBoundary.fail("Immutable ID sequence is already complete") end
        if not ordered then
            if #parts>0 then chunks[#chunks+1]=table.concat(parts) end
            local positions
            if not monotonic then
                local values={}
                for position=1,count do
                    local value=chunks[math.floor((position-1)/64)+1]
                    local ordinal=Data.number(value,((position-1)%64)*4+1)
                    if ordinal>0 then values[ordinal]=position end
                    step()
                end
                positions={}
                for first=1,base.count,64 do
                    local entries,any={},false
                    for ordinal=first,math.min(first+63,base.count) do entries[#entries+1]=Data.ordinal(values[ordinal] or 0);any=any or values[ordinal]~=nil;step() end
                    if any then positions[math.floor((first-1)/64)+1]=table.concat(entries) end
                end
            end
            local result={kind="subset",base=base,chunks=chunks,count=count,maskWords=words,virtual=virtual,virtualSet=virtualSet,ordered=monotonic,positions=positions}
            finished=true;chunks,parts,words,virtual,virtualSet,virtualOrder=nil,nil,nil,nil,nil,nil
            return result
        end
        local indices,scratch={},{}
        for word in pairs(words) do indices[#indices+1]=word;step() end
        local width=1
        while width<#indices do
            for first=1,#indices,width*2 do
                local a,b=first,first+width
                local aEnd,bEnd=math.min(first+width-1,#indices),math.min(first+width*2-1,#indices)
                for target=first,bEnd do
                    if a<=aEnd and (b>bEnd or indices[a]<indices[b]) then scratch[target]=indices[a];a=a+1
                    else scratch[target]=indices[b];b=b+1 end
                    step()
                end
            end
            indices,scratch,width=scratch,indices,width*2
        end
        local function append(ordinal)
            parts[#parts+1]=Data.ordinal(ordinal)
            if #parts==64 then chunks[#chunks+1]=table.concat(parts);parts={} end
        end
        if ordered then
            virtual={}
            local position=0
            for _,word in ipairs(indices) do
                local value=words[word]
                for bit=0,23 do
                    local flag=2^bit
                    if value%(flag*2)>=flag then append((word-1)*24+bit+1);position=position+1 end
                    step()
                end
            end
            for _,id in ipairs(virtualOrder) do position=position+1;virtual[position]=id;virtualSet[id]=position;append(0);step() end
        end
        if #parts>0 then chunks[#chunks+1]=table.concat(parts) end
        local mask,blocks={},{ }
        for _,word in ipairs(indices) do blocks[math.floor((word-1)/128)+1]=true;step() end
        for block in pairs(blocks) do
            local values={}
            for at=1,128 do values[at]=Data.ordinal(words[(block-1)*128+at] or 0);step() end
            mask[block]=table.concat(values)
        end
        local result={kind="subset",base=base,chunks=chunks,count=count,mask=mask,virtual=virtual,virtualSet=virtualSet,ordered=true}
        finished=true;chunks,parts,words,virtual,virtualSet,virtualOrder=nil,nil,nil,nil,nil,nil
        return result
    end
    return {add=add,finish=finish,count=function() return count end,has=function(id)
        if virtualSet[id] then return true end
        local ordinal=Ids.indexOf(base,id)
        if not ordinal then return false end
        local value=words[math.floor((ordinal-1)/24)+1] or 0
        local flag=2^((ordinal-1)%24)
        return value%(flag*2)>=flag
    end}
end

return Ids
