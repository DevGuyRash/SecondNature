local Data=require "KnoxAtlas/CatalogData"
local Native=require "KnoxAtlas/NativeLocations"
local Catalog=require "KnoxAtlas/Catalog"
local Candidates={}
local viewType={}
local evidenceType={}

local function path(parent,edge,claim,relation,pulse)
    local ancestors={}
    while parent and parent.edge do ancestors[#ancestors+1]=parent.edge;parent=parent.parent end
    for index=#ancestors,0,-1 do
        local value=index==0 and edge or ancestors[index]
        if value then
            if value.claim and claim(value.claim)==false then return false end
            if value.id and relation(value.id)==false then return false end
            if pulse then pulse() end
        end
    end
    return true
end

local function provenance(first,more,existing,pulse)
    local evidence,relations,claims,ids={},{},{},{}
    local limited=false
    local function claim(value)
        local key=value.id or value
        if not claims[key] then
            if #evidence>=256 then limited=true;return false end
            claims[key]=true;evidence[#evidence+1]=value
        end
    end
    local function relation(value)
        if not ids[value] then
            if #relations>=256 then limited=true;return false end
            ids[value]=true;relations[#relations+1]=value
        end
    end
    if existing then
        for _,value in ipairs(existing.evidence) do claim(value) end
        for _,value in ipairs(existing.relationIds) do relation(value) end
    end
    path(first.parent,first.edge,claim,relation,pulse)
    for _,value in ipairs(more or {}) do
        if limited then break end
        path(value.parent,value.edge,claim,relation,pulse)
    end
    return {evidence=evidence,relationIds=relations},limited
end

function Candidates.count(values)
    return values and getmetatable(values)==viewType and values.count or #(values or {})
end

local function winningNative(source,id,pulse)
    if source.parts then
        for _,part in ipairs(source.parts) do
            if part.indexOf(id,pulse) then return winningNative(part,id,pulse) end
            if pulse then pulse() end
        end
    elseif source.kind=="native-locations" and source.normalized and type(source.pointAt)=="function" and type(source.resolveAt)=="function" then return source end
end

local function nativeTarget(shared,catalog,target,pulse)
    if not catalog or catalog.entitiesById[target.id] then return end
    for _,layer in ipairs(catalog.entityLayers or {}) do if layer[target.id] then return end end
    for _,owner in ipairs(catalog.recordSources or {}) do
        local spec=owner.recordSource
        if spec.indexOf(target.id,pulse) then
            local source=winningNative(spec,target.id,pulse)
            if not source then return end
            local ordinal=source.indexOf(target.id,pulse)
            if not ordinal then return end
            local keys=shared.nativeKeys[owner]
            if not keys then keys={};shared.nativeKeys[owner]=keys end
            local index=keys[source]
            if not index then
                index=#shared.nativeSources+1;keys[source]=index
                shared.nativeSources[index]={source=source,owner=owner}
            end
            return Data.ordinal(index)..Data.ordinal(ordinal)
        end
    end
end

local function groupReference(shared,catalog,edge,pulse)
    if not catalog then return end
    for _,segment in ipairs(catalog.relationSources or {}) do
        if segment.kind=="room-groups" then
            local groups=segment.groups
            for _,ordinal in ipairs(groups.byFrom[edge.from] or {}) do
                local group=groups.groups[ordinal]
                local position=edge.id:sub(1,#group.prefix)==group.prefix and tonumber(edge.id:sub(#group.prefix+1))
                if not position and group.overrides then for at,id in pairs(group.overrides) do if id==edge.id then position=at;break end end end
                if position and position%1==0 and position>=1 and position<=group.count then
                    local native
                    if not group.targets then
                        for _,owner in ipairs(catalog.recordSources or {}) do
                            local data=owner.recordSource.nativeLocations
                            if data and data.signature==groups.nativeSignature and owner.id==groups.nativeSourceId then native=data;break end
                        end
                    end
                    local expected=Catalog.groupRelation(segment,group,position,native)
                    local claim=edge.claim or {}
                    local same=expected and expected.id==edge.id and expected.to==edge.to and expected.kind==edge.kind
                        and expected.domain==edge.domain and expected.conditions==edge.conditions
                    if same then
                        for key,value in pairs(expected.claim) do if claim[key]~=value then same=false;break end end
                        for key,value in pairs(claim) do if expected.claim[key]~=value then same=false;break end end
                    end
                    if same then
                        local keys=shared.groupKeys[segment]
                        if not keys then keys={};shared.groupKeys[segment]=keys end
                        local index=keys[group]
                        if not index then
                            index=#shared.groups+1;keys[group]=index
                            shared.groups[index]={segment=segment,group=group,native=native}
                        end
                        return Data.ordinal(index)..Data.ordinal(position)
                    end
                end
                if pulse then pulse() end
            end
        end
        if pulse then pulse() end
    end
end

local function edgeValue(shared,value)
    if type(value)~="string" then return value end
    local source=shared.groups[Data.number(value,1)]
    return Catalog.groupRelation(source.segment,source.group,Data.number(value,5),source.native)
end

local function entry(values,index)
    local chunk=values.data[math.floor((index-1)/64)+1]
    local offset=((index-1)%64)*12+1
    return values.shared.facts[Data.number(chunk,offset)],values.prefixes[Data.number(chunk,offset+4)],values.shared.edges[Data.number(chunk,offset+8)]
end

local candidateType={__index=function(value,key)
    if key~="evidence" and key~="relationIds" then
        if type(value._fact)~="string" then return value._fact[key] end
        local native=value._view.shared.nativeSources[Data.number(value._fact,1)]
        local ordinal=Data.number(value._fact,5)
        if key=="point" then
            local point=rawget(value,"_point")
            if not point then point=native.source.pointAt(ordinal);value._point=point end
            return point
        end
        if key=="locationId" then return native.source.idAt(ordinal) end
        if key=="possible" or key=="approachRequired" then return true end
        if key~="placementEvidence" and key~="approachStatus" and key~="approachReason" then return nil end
        local target=native.source.resolveAt(ordinal,native.owner)
        if key=="placementEvidence" then return target.claims end
        return (target.properties or {})[key]
    end
    local values,index=value._view,value._index
    local proofs=values.overrides[index]
    if not proofs then
        local more={}
        local packed=values.more[index]
        for offset=1,#(packed or ""),8 do
            more[#more+1]={parent=values.prefixes[Data.number(packed,offset)],edge=edgeValue(values.shared,values.shared.edges[Data.number(packed,offset+4)])}
        end
        proofs=provenance({parent=value._parent,edge=edgeValue(values.shared,value._edge)},more)
    end
    return proofs[key]
end}

function Candidates.at(values,index)
    if not values or getmetatable(values)~=viewType then return values and values[index] end
    if index<1 or index>values.count or index%1~=0 then return end
    local fact,parent,edge=entry(values,index)
    return setmetatable({_fact=fact,_parent=parent,_edge=edge,_view=values,_index=index},candidateType)
end

function Candidates.iter(values)
    local index=0
    return function()
        index=index+1
        local value=Candidates.at(values,index)
        if value then return index,value end
    end
end

function Candidates.eachEvidence(values,collect,pulse)
    if getmetatable(values)~=viewType then
        for _,candidate in ipairs(values or {}) do for _,claim in ipairs(candidate.evidence or {}) do collect(claim);if pulse then pulse() end end end
        return
    end
    local function relation() end
    for index=1,values.count do
        local override=values.overrides[index]
        if override then for _,claim in ipairs(override.evidence) do collect(claim);if pulse then pulse() end end
        else
            local _,parent,edge=entry(values,index)
            path(parent,edgeValue(values.shared,edge),collect,relation,pulse)
            local packed=values.more[index]
            for offset=1,#(packed or ""),8 do
                path(values.prefixes[Data.number(packed,offset)],edgeValue(values.shared,values.shared.edges[Data.number(packed,offset+4)]),collect,relation,pulse)
            end
        end
    end
end

function Candidates.evidenceView(direct,candidates)
    if Candidates.count(candidates)==0 then return direct end
    return setmetatable({direct=direct,candidates=candidates},evidenceType)
end

function Candidates.evidence(value)
    if getmetatable(value)~=evidenceType then return value end
    local evidence,seen={},{ }
    local function collect(claim)
        local key=claim.id or claim
        if not seen[key] then seen[key]=true;evidence[#evidence+1]=claim end
    end
    for _,claim in ipairs(value.direct) do collect(claim) end
    Candidates.eachEvidence(value.candidates,collect)
    return evidence
end

function Candidates.seal(shared)
    if not shared then return end
    shared.factKeys=nil;shared.edgeKeys=nil;shared.nativeKeys=nil;shared.groupKeys=nil
end

function Candidates.builder(shared,maximum,gap,pulse,catalog)
    shared.facts=shared.facts or {};shared.factKeys=shared.factKeys or {};shared.edges=shared.edges or {};shared.edgeKeys=shared.edgeKeys or {}
    shared.nativeSources=shared.nativeSources or {};shared.nativeKeys=shared.nativeKeys or {}
    shared.groups=shared.groups or {};shared.groupKeys=shared.groupKeys or {}
    local items,byKey={},{ }
    local function fact(target,point,key)
        local index=shared.factKeys[key]
        if not index then
            local properties=target.properties or {}
            index=#shared.facts+1;shared.factKeys[key]=index
            shared.facts[index]=nativeTarget(shared,catalog,target,pulse) or {point=point,locationId=target.id,possible=true,placementEvidence=target.claims or {},
                approach=target.approach,approachRequired=target.kind=="room" or target.kind=="building" or properties.approachRequired==true,
                approachStatus=properties.approachStatus,approachReason=properties.approachReason}
        end
        return index
    end
    local function edgeIndex(edge)
        local key=edge.claim and not edge.claim.id and edge or (edge.claim and edge.claim.sourceId or "").."\0"..(edge.claim and edge.claim.id or "").."\0"..edge.id.."\0"..edge.from.."\0"..edge.to
        local index=shared.edgeKeys[key]
        if not index then index=#shared.edges+1;shared.edgeKeys[key]=index;shared.edges[index]=groupReference(shared,catalog,edge,pulse) or edge end
        return index
    end
    return {add=function(target,point,visit,key)
        local value=byKey[key]
        if not value then
            if #items>=maximum then gap("Location candidates exceed the per-entity limit");return false end
            value={fact=fact(target,point,key),parent=visit.parent,edge=visit.edge};byKey[key]=value;items[#items+1]=value
        elseif value.parent~=visit.parent or value.edge~=visit.edge then
            local last=value.more and value.more[#value.more]
            if not last or last.parent~=visit.parent or last.edge~=visit.edge then
                local addition={parent=visit.parent,edge=visit.edge}
                local proofs,limited=provenance(value.override and addition or value,value.override and nil or value.more,value.override,pulse)
                if not value.override and not limited then proofs,limited=provenance(addition,nil,proofs,pulse) end
                if limited then value.override=proofs;gap("Location candidate evidence exceeds the per-location limit")
                elseif value.override then value.override=proofs
                else value.more=value.more or {};value.more[#value.more+1]=addition end
            end
        end
        return true
    end,finish=function()
        local result=setmetatable({count=#items,shared=shared,prefixes={},data={},more={},overrides={}},viewType)
        local prefixes,parts={},{ }
        local function prefix(value)
            local index=prefixes[value]
            if not index then index=#result.prefixes+1;prefixes[value]=index;result.prefixes[index]=value end
            return index
        end
        for index,value in ipairs(items) do
            parts[#parts+1]=Data.ordinal(value.fact)..Data.ordinal(prefix(value.parent))..Data.ordinal(edgeIndex(value.edge))
            if #parts==64 then result.data[#result.data+1]=table.concat(parts);parts={} end
            if value.override then result.overrides[index]=value.override
            elseif value.more then
                local more={}
                for _,proof in ipairs(value.more) do more[#more+1]=Data.ordinal(prefix(proof.parent))..Data.ordinal(edgeIndex(proof.edge));if pulse then pulse() end end
                result.more[index]=table.concat(more)
            end
            if pulse then pulse() end
        end
        if #parts>0 then result.data[#result.data+1]=table.concat(parts) end
        return result
    end}
end

return Candidates
