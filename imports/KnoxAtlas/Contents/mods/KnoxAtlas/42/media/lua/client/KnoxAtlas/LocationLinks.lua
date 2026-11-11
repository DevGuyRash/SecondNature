local Data=require "KnoxAtlas/CatalogData"
local Ids=require "KnoxAtlas/RecordIds"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Links={}
local owned={}
local fields={"containerId","roomId","buildingId","areaId","routeId"}

local function append(map,key,value)
    local chunks=map[key]
    if not chunks then chunks={};map[key]=chunks end
    local last=#chunks
    if last==0 or #chunks[last]>=256 then chunks[last+1]=value else chunks[last]=chunks[last]..value end
end

local function packed(values,width)
    local chunk,offset=1,1
    return function()
        local value=values and values[chunk]
        while value and offset>#value do chunk=chunk+1;offset=1;value=values[chunk] end
        if not value then return end
        local first=Data.number(value,offset)
        local second=width==8 and Data.number(value,offset+4) or nil
        offset=offset+width
        return first,second
    end
end

function Links.owns(index) return type(index)=="table" and index._tag==owned end

local function relation(index,segment)
    if not Links.owns(index) then return end
    local own=index.relations[segment]
    if own then return own end
    for _,layer in ipairs(index.layers or {}) do local value=relation(layer.index,segment);if value then return value end end
end

local function reusable(index,segment)
    if not Links.owns(index) then return end
    for candidate,value in pairs(index.relations) do
        if value.version==2 and value.limit==segment.limit and candidate.kind==segment.kind
            and (not segment.kind and candidate.data==segment.data and candidate.filter==segment.filter
                or segment.kind=="plain" and candidate.records==segment.records) then return value end
    end
    for _,layer in ipairs(index.layers or {}) do local value=reusable(layer.index,segment);if value then return value end end
end

function Links.builder(idSource,pulse,maxBytes,previous)
    local properties={byFrom={},byTo={}}
    local payload={relations={},properties=properties}
    local index={_tag=owned,relations={},properties=properties,idSource=idSource,payload=payload,relationCount=0}
    local finished,aborted=false,false
    local reused={}
    local blank=string.rep("A",512)
    local allocated=512
    local function charge(bytes)
        if finished then JobBoundary.fail("Immutable location links are already complete") end
        if aborted then return false end
        if allocated+bytes>(maxBytes or math.huge) then
            aborted=true
            index.relations={};payload.relations={};properties.byFrom={};properties.byTo={};index.idSource=nil
            return false
        end
        allocated=allocated+bytes
        return true
    end
    local function add(map,key,value)
        local chunks=map[key]
        local last=chunks and #chunks or 0
        local fresh=last==0 or #chunks[last]>=256
        if not charge(#value*2+(fresh and 128 or 0)+(chunks and 0 or 512+#key*2)) then return false end
        append(map,key,value)
        return true
    end
    local function step() if pulse then pulse() end end
    local function meta(segment)
        if finished then JobBoundary.fail("Immutable location links are already complete") end
        if aborted then return end
        local value=index.relations[segment]
        if not value then
            value=reusable(previous,segment)
            if value then
                if not charge(value.estimatedBytes) then return end
                reused[segment]=true
            else
                if not charge(1536) then return end
                value={version=2,estimatedBytes=1536,byTo={},byFrom=segment.kind=="plain" and {} or nil,byKind={},limit=segment.limit,
                    claims=not segment.kind and {} or nil}
            end
            index.relations[segment]=value;payload.relations[#payload.relations+1]=value
            index.relationCount=index.relationCount+segment.limit
        end
        return value,reused[segment]
    end
    local function property(entity,ordinal,parent,slot)
        if type(parent)~="string" or parent==entity.id then return end
        local reference=Data.ordinal(ordinal)..Data.ordinal(slot)
        if add(properties.byFrom,entity.id,reference) then add(properties.byTo,parent,reference) end
        step()
    end
    return {segment=function(segment) local value,shared=meta(segment);return value~=nil and not shared end,
        relation=function(segment,position,from,to,kind,claimId,applicability)
            local value,shared=meta(segment)
            if not value or shared then return end
            local start=allocated
            local reference=Data.ordinal(position)
            if not add(value.byTo,to,reference) then return end
            if value.byFrom and not add(value.byFrom,from,reference) then return end
            if not add(value.byKind,kind or "",reference) then return end
            if value.singleKind==nil then value.singleKind=kind or ""
            elseif value.singleKind~=(kind or "") then value.singleKind=false end
            if value.claims then
                local chunk=math.floor((position-1)/64)+1
                local packed=value.claims[chunk]
                if not packed then if not charge(1152) then return end;packed=blank end
                local offset=((position-1)%64)*8+1
                value.claims[chunk]=packed:sub(1,offset-1)..Data.ordinal(claimId or 1)..Data.ordinal(applicability or 0)..packed:sub(offset+8)
            end
            value.estimatedBytes=value.estimatedBytes+allocated-start;step()
        end,
        record=function(entity,ordinal)
            if finished then JobBoundary.fail("Immutable location links are already complete") end
            if aborted then return end
            local properties=entity.properties or {}
            for slot,field in ipairs(fields) do property(entity,ordinal,properties[field],slot);step() end
            for slot,claim in ipairs(entity.claims or {}) do property(entity,ordinal,claim.locationId,#fields+slot);step() end
        end,
        finish=function()
            if finished then JobBoundary.fail("Immutable location links are already complete") end
            finished=true;previous=nil
            return not aborted and index or nil
        end}
end

function Links.hasSegment(index,segment)
    local value=relation(index,segment)
    return value and value.limit==segment.limit or false
end

function Links.hasKinds(index,segment,kinds)
    local value=relation(index,segment)
    for kind in pairs(value and value.byKind or {}) do if kinds[kind] then return true end end
    return false
end

function Links.claims(index,segment)
    local value=relation(index,segment)
    if not value or value.version~=2 or not value.claims then return nil end
    return function(position)
        local packed=value.claims[math.floor((position-1)/64)+1]
        if not packed then return 1,0,value.singleKind end
        local offset=((position-1)%64)*8+1
        return Data.number(packed,offset),Data.number(packed,offset+4),value.singleKind
    end
end

function Links.rows(index,segment,id,incoming)
    local value=relation(index,segment)
    if not value then return function() end end
    local positions
    if incoming then positions=value.byTo[id] else positions=(value.byFrom or segment.data.byFrom)[id] end
    local read=packed(positions,4)
    return function()
        local position=read()
        if position and position<=segment.limit then return position end
    end
end

function Links.unknown(index,segment,known)
    local value=relation(index,segment)
    local kinds={}
    for kind,positions in pairs(value and value.byKind or {}) do if not known[kind] then kinds[#kinds+1]=positions end end
    local at,read=0,nil
    return function()
        while true do
            if read then local position=read();if position then return position end end
            at=at+1
            if not kinds[at] then return end
            read=packed(kinds[at],4)
        end
    end
end

function Links.compose(public,private,records,idSource,ordinals,pulse,maxBytes)
    if not Links.owns(public) or not Links.owns(private) then return nil end
    local builder=Links.builder(idSource,pulse,maxBytes)
    for id,entity in pairs(records) do builder.record(entity,ordinals(id)) end
    local result=builder.finish()
    if not result then return nil end
    result.layers={{index=private,exclude=records},{index=public,exclude=records}}
    return result
end

function Links.properties(index,id,incoming,resolve,pulse)
    local pending={{index=index,filters={}}}
    local current,read,filters
    local function excluded(value)
        for _,filter in ipairs(filters) do if filter[value] then return true end end
        return false
    end
    return function()
        while true do
            if read then
                local ordinal,slot=read()
                while ordinal do
                    local child=Ids.at(current.idSource,ordinal)
                    if not excluded(child) then
                        local entity=resolve(child)
                        local claim=entity and slot>#fields and (entity.claims or {})[slot-#fields] or nil
                        local parent=entity and (slot<=#fields and (entity.properties or {})[fields[slot]] or claim and claim.locationId)
                        if type(parent)=="string" and child~=parent then return {from=child,to=parent,claim=claim} end
                    end
                    if pulse then pulse() end
                    ordinal,slot=read()
                end
            end
            local nextEntry=table.remove(pending)
            if not nextEntry then return end
            current,filters=nextEntry.index,nextEntry.filters
            if Links.owns(current) then
                for at=#(current.layers or {}),1,-1 do
                    local layer=current.layers[at]
                    local nested={}
                    for position,value in ipairs(filters) do nested[position]=value end
                    if layer.exclude then nested[#nested+1]=layer.exclude end
                    pending[#pending+1]={index=layer.index,filters=nested}
                end
                local values=(incoming and current.properties.byTo or current.properties.byFrom)[id]
                read=packed(values,8)
            else read=nil end
        end
    end
end

return Links
