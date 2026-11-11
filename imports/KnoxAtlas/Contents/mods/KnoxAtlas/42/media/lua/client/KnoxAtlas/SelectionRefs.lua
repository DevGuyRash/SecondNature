local Ids=require "KnoxAtlas/RecordIds"
local Refs={}

function Refs.new() return {parts={},singleParts={},bulkParts={},nextOrder=0,count=0,revision=0} end

local function indexPart(refs,part)
    if part.ids.count==1 then
        local id=Ids.at(part.ids,1)
        local parts=refs.singleParts[id] or {};refs.singleParts[id]=parts
        parts[#parts+1]=part
    else refs.bulkParts[#refs.bulkParts+1]=part end
end

local function matchingPart(refs,id)
    local singles=refs.singleParts[id]
    local first=singles and singles[1]
    for _,part in ipairs(refs.bulkParts) do
        if first and part.order>first.order then break end
        if not part.excluded[id] and Ids.has(part.ids,id) then return part end
    end
    return first
end

function Refs.context(refs,id)
    local part=matchingPart(refs,id)
    if part then return part.context end
end

function Refs.contains(refs,id) return Refs.context(refs,id)~=nil end

function Refs.append(refs,ids,context)
    if ids.count==0 then return end
    refs.nextOrder=refs.nextOrder+1
    local part={ids=ids,context=context,excluded={},count=ids.count,order=refs.nextOrder}
    refs.parts[#refs.parts+1]=part;indexPart(refs,part)
    refs.count=refs.count+ids.count;refs.revision=refs.revision+1
end

local function lowbit(value)
    local bit=1
    while value%(bit*2)==0 do bit=bit*2 end
    return bit
end

local function excludedPrefix(part,position)
    local count=0
    local word=math.floor(position/24)
    local offset=position%24
    local current=word
    while current>0 do count=count+(part.removedTree[current] or 0);current=current-lowbit(current) end
    local mask=part.removedWords[word+1] or 0
    for bit=0,offset-1 do local flag=2^bit;if mask%(flag*2)>=flag then count=count+1 end end
    return count
end

local function seek(part,skip)
    if skip==0 then return 0 end
    if not part.removedTree then return skip end
    local low,high=skip,part.ids.count
    while low<high do
        local middle=math.floor((low+high)/2)
        if middle-excludedPrefix(part,middle)>=skip then high=middle else low=middle+1 end
    end
    return low
end

function Refs.remove(refs,id)
    local chosen=matchingPart(refs,id)
    if not chosen then return false end
    for index,part in ipairs(refs.parts) do
        if part==chosen then
            local position=Ids.indexOf(part.ids,id)
            if not position then return false end
            part.excluded[id]=true;part.count=part.count-1;refs.count=refs.count-1;refs.revision=refs.revision+1
            if part.count==0 then
                table.remove(refs.parts,index)
                if part.ids.count==1 then
                    local singles=refs.singleParts[id]
                    table.remove(singles,1)
                    if #singles==0 then refs.singleParts[id]=nil end
                else
                    for at,value in ipairs(refs.bulkParts) do if value==part then table.remove(refs.bulkParts,at);break end end
                end
            else
                part.removedTree=part.removedTree or {};part.removedWords=part.removedWords or {}
                local word=math.floor((position-1)/24)+1
                part.removedWords[word]=(part.removedWords[word] or 0)+2^((position-1)%24)
                local maximum=math.ceil(part.ids.count/24)
                while word<=maximum do part.removedTree[word]=(part.removedTree[word] or 0)+1;word=word+lowbit(word) end
            end
            return true
        end
    end
    return false
end

function Refs.clone(refs,pulse)
    local out=Refs.new()
    for _,part in ipairs(refs.parts) do
        local excluded={}
        for id,value in pairs(part.excluded) do excluded[id]=value;if pulse then pulse() end end
        local words,tree
        if part.removedWords then
            words,tree={},{}
            for key,value in pairs(part.removedWords) do words[key]=value;if pulse then pulse() end end
            for key,value in pairs(part.removedTree) do tree[key]=value;if pulse then pulse() end end
        end
        local copied={ids=part.ids,context=part.context,excluded=excluded,count=part.count,removedWords=words,removedTree=tree,order=part.order}
        out.parts[#out.parts+1]=copied;indexPart(out,copied)
        out.count=out.count+part.count
        if pulse then pulse() end
    end
    out.revision=refs.revision;out.nextOrder=refs.nextOrder
    return out
end

function Refs.each(refs,offset,limit)
    local partIndex,index=1,0
    local skip=offset or 0
    local remaining=limit or refs.count
    while refs.parts[partIndex] and skip>=refs.parts[partIndex].count do skip=skip-refs.parts[partIndex].count;partIndex=partIndex+1 end
    local part=refs.parts[partIndex]
    if part then index=seek(part,skip);skip=0 end
    return function()
        while remaining>0 do
            part=refs.parts[partIndex]
            if not part then return end
            index=index+1
            if index>part.ids.count then partIndex=partIndex+1;index=0
            else
                local id=Ids.at(part.ids,index)
                if not part.excluded[id] then
                    if skip>0 then skip=skip-1
                    else remaining=remaining-1;return id,part.context end
                end
            end
        end
    end
end

function Refs.batch(refs,offset,limit)
    local out={}
    local read=Refs.each(refs,offset,limit)
    while true do local id=read();if not id then break end;out[#out+1]=id end
    return out
end

return Refs
