local Catalog=require "KnoxAtlas/Catalog"
local Data=require "KnoxAtlas/CatalogData"
local Native=require "KnoxAtlas/NativeLocations"
local Links=require "KnoxAtlas/LocationLinks"
local Membership={}
local forward={in_container=true,in_room=true,in_building=true,in_area=true,in_route=true,located_at=true,at=true,
    part_of=true,member_of=true,possible_source=true,spawns_in=true,distribution=true,source=true,location=true,
    observed_in=true,stored_in=true,spawn=true,within=true}
local reverse={contains=true,has_room=true,has_container=true,has_member=true}

function Membership.new(catalog,resolve,pulse,limits,gap,visible,scope,virtualEntities,locationClaim)
    local incoming,outgoing,propertyLinks={},{},{}
    local nativeSources,groups,directions={},{ },{}
    local function noLinks() end
    local initialized=false
    local indexed=false
    local shared=catalog.locationLinks
    local partial=false
    local function issue(message) partial=true;gap(message) end
    local function claimEntries(seen,claim)
        local key,owner=false,nil
        if claim then key,owner=Catalog.locationClaimIdentity(claim) end
        local claims=seen[owner or false]
        if not claims then claims={};seen[owner or false]=claims end
        return claims,key
    end
    local function rememberClaim(seen,claim)
        local claims,key=claimEntries(seen,claim)
        if claims[key] then return false end
        claims[key]=true
        return true
    end
    local function rememberVisit(seen,visit)
        local visits=seen[visit.id]
        if not visits then visits={};seen[visit.id]=visits end
        local entries,key=claimEntries(visits,visit.claims[1])
        local state=entries[key]
        local changed=not state or visit.depth<state.depth
        if not state then state={depth=visit.depth,pathClaims={}};entries[key]=state
        elseif changed then state.depth=visit.depth end
        for _,claim in ipairs(visit.pathClaims) do
            local claims,pathKey=claimEntries(state.pathClaims,claim)
            if not claims[pathKey] or visit.depth<claims[pathKey] then
                claims[pathKey]=visit.depth
                changed=true
            end
        end
        return changed
    end
    local function append(map,key,value)
        local list=map[key]
        if not list then list={};map[key]=list end
        local last=#list
        if last==0 or #list[last]>=256 then list[last+1]=value else list[last]=list[last]..value end
    end
    local function property(child,parent,claim)
        if type(parent)~="string" or child==parent then return end
        propertyLinks[#propertyLinks+1]={from=child,to=parent,claim=claim}
        local value=Data.ordinal(0)..Data.ordinal(#propertyLinks)
        append(incoming,parent,value);append(outgoing,child,value)
    end
    local function initialize()
        if initialized then return end
        initialized=true
        indexed=Links.owns(shared)
        local flatCount=0
        for _,segment in ipairs(catalog.relationSources or {}) do
            if segment.kind=="plain" or not segment.kind then
                flatCount=flatCount+segment.limit
                if not Links.hasSegment(shared,segment) then indexed=false end
            end
        end
        if flatCount>limits.maxRelations then indexed=false end
        for _,source in ipairs(catalog.recordSources or {}) do
            local data=source.recordSource.nativeLocations
            if data then nativeSources[#nativeSources+1]=data end
        end
        local relationCount=0
        for segmentIndex,segment in ipairs(catalog.relationSources or {}) do
            if segment.kind=="room-groups" then
                local byType,byTarget,counts={},{},{}
                local remaining=segment.limit
                for _,group in ipairs(segment.groups.groups) do
                    local count=math.min(group.count,remaining);remaining=remaining-count;counts[group]=count
                    if group.targets then
                        for index=1,count do
                            local target=group.targets[index]
                            byTarget[target]=byTarget[target] or {};byTarget[target][#byTarget[target]+1]={group=group,index=index}
                            pulse()
                        end
                    elseif count>0 then
                        local list=byType[group.roomType] or {};byType[group.roomType]=list
                        list[#list+1]={group=group,count=count}
                    end
                    pulse()
                    if remaining<=0 then break end
                end
                groups[#groups+1]={segment=segment,byType=byType,byTarget=byTarget,counts=counts}
            elseif segment.kind~="native-within" and indexed then
                directions[segment]={forward=Links.hasKinds(shared,segment,forward),reverse=Links.hasKinds(shared,segment,reverse)}
                local known={}
                for kind in pairs(forward) do known[kind]=true end
                for kind in pairs(reverse) do known[kind]=true end
                local nextUnknown=Links.unknown(shared,segment,known)
                local read=Catalog.relationReader(segment,pulse)
                while true do
                    local position=nextUnknown();if not position then break end
                    local relation=read(position)
                    if relation and (not relation.claim or relation.claim.applicability~="incompatible") then
                        local target=resolve(relation.to)
                        local kind=target and target.kind
                        if kind=="container" or kind=="memory_container" or kind=="room" or kind=="building" or kind=="area" or kind=="route" then issue("An unsupported location relation cannot establish group membership") end
                    end
                    pulse()
                end
            elseif segment.kind~="native-within" then
                for index=1,segment.limit do
                    relationCount=relationCount+1
                    if relationCount>limits.maxRelations then issue("Location joins exceed the relation limit");break end
                    local relation=Catalog.relationAt(segment,index,pulse)
                    if relation and (not relation.claim or relation.claim.applicability~="incompatible") then
                        local parent,child
                        if forward[relation.kind] then child,parent=relation.from,relation.to
                        elseif reverse[relation.kind] then child,parent=relation.to,relation.from
                        else
                            local target=resolve(relation.to)
                            local kind=target and target.kind
                            if kind=="container" or kind=="memory_container" or kind=="room" or kind=="building" or kind=="area" or kind=="route" then issue("An unsupported location relation cannot establish group membership") end
                        end
                        if parent and child and parent~=child then
                            local value=Data.ordinal(segmentIndex)..Data.ordinal(index)
                            append(incoming,parent,value);append(outgoing,child,value)
                        end
                    end
                    pulse()
                end
            end
            pulse()
        end
        if indexed then return end
        local nextRecord=Catalog.explicitRecords(catalog,pulse)
        while true do
            local entity=nextRecord();if not entity then break end
            local id=entity.id
            local properties=entity.properties or {}
            for _,kind in ipairs({"container","room","building","area","route"}) do property(id,properties[kind.."Id"]) end
            for _,claim in ipairs(entity.claims or {}) do
                if claim.applicability~="incompatible" then property(id,claim.locationId,claim) end
            end
            pulse()
        end
    end
    local function references(values,compact)
        local chunk,offset=1,1
        local readers=compact and {}
        return function()
            local value=values and values[chunk]
            while value and offset>#value do chunk=chunk+1;offset=1;value=values[chunk] end
            if not value then return end
            local segment,index=Data.number(value,offset),Data.number(value,offset+4);offset=offset+8
            if segment==0 then return propertyLinks[index] end
            local source=catalog.relationSources[segment]
            if not compact then return Catalog.relationAt(source,index,pulse) end
            local read=readers[source]
            if not read then read=Catalog.locationReader(source,pulse);readers[source]=read end
            return read(index)
        end
    end
    local function explicitLinks(id,up,compact)
        if not indexed then return references((up and outgoing or incoming)[id],compact) end
        local segmentIndex,first,second,read,left,right=0,nil,nil,nil,nil,nil
        local properties=Links.properties(shared,id,not up,resolve,pulse)
        local function nextSegment()
            while segmentIndex<#(catalog.relationSources or {}) do
                segmentIndex=segmentIndex+1
                local segment=catalog.relationSources[segmentIndex]
                local kinds=directions[segment]
                if kinds and (kinds.forward or kinds.reverse) then
                    first=kinds.forward and Links.rows(shared,segment,id,not up) or noLinks
                    second=kinds.reverse and Links.rows(shared,segment,id,up) or noLinks
                    read=compact and Catalog.locationReader(segment,pulse,Links.claims(shared,segment)) or Catalog.relationReader(segment,pulse)
                    left,right=first(),second()
                    return true
                end
            end
            return false
        end
        return function()
            while true do
                while left or right do
                    local position,isForward
                    if left and (not right or left<=right) then position,isForward=left,true;left=first()
                    else position,isForward=right,false;right=second() end
                    local relation=read(position)
                    if relation and relation.from~=relation.to and (not relation.claim or relation.claim.applicability~="incompatible")
                        and (isForward and forward[relation.kind] or not isForward and reverse[relation.kind]) then return relation end
                    pulse()
                end
                if not nextSegment() then
                    while true do
                        local relation=properties();if not relation then return end
                        if not relation.claim or relation.claim.applicability~="incompatible" then return relation end
                        pulse()
                    end
                end
            end
        end
    end

    local function links(id,up)
        initialize()
        local read=explicitLinks(id,up,true)
        local nativeIndex,room,roomEnd=0,0,0
        local current,used
        local groupIndex,entryIndex=1,0
        local target=not up and resolve(id)
        local entries
        local relationRead=up and Catalog.relations(catalog,id,pulse)
        return function()
            while true do
                local relation=read()
                if not relation then break end
                local from,to=relation.from,relation.to
                if reverse[relation.kind] then from,to=to,from end
                return up and to or from,relation.claim
            end
            if up then
                while true do
                    local relation=relationRead()
                    if not relation then break end
                    if relation.kind=="within" or relation.kind=="possible_source" then return relation.to,relation.claim end
                    pulse()
                end
                return
            end
            while true do
                if current and room<=roomEnd then
                    local child=Native.roomId(current,room);room=room+1
                    return child,{id=child..":building:claim",sourceId="local_game",lineageId=current.mapId,evidence="placement",
                        applicability="matched",certainty="static_metadata",conditions={}}
                end
                nativeIndex=nativeIndex+1;current=nativeSources[nativeIndex]
                if not current then break end
                local ordinal=Native.source(current).indexOf(id,pulse)
                if ordinal and ordinal<=current.buildingCount then
                    local first,count=Native.buildingRooms(current,ordinal);room,roomEnd=first,first+count-1
                else current=nil end
            end
            while groupIndex<=#groups do
                local source=groups[groupIndex]
                if not entries then
                    entries={}
                    for _,entry in ipairs(source.byTarget[id] or {}) do entries[#entries+1]=entry end
                    if target and target.kind=="room" then
                        for _,entry in ipairs(source.byType[target.name] or {}) do
                            local data
                            for _,candidate in ipairs(nativeSources) do
                                if candidate.signature==source.segment.groups.nativeSignature then data=candidate;break end
                            end
                            local ordinal=data and Native.source(data).indexOf(id)
                            if ordinal then
                                local count=Native.roomTypeCount(data,entry.group.roomType)
                                local low,high=1,count
                                local found
                                while low<=high do
                                    local middle=math.floor((low+high)/2)
                                    local candidate=Native.roomTypeId(data,entry.group.roomType,middle)
                                    local reference=Native.source(data).indexOf(candidate)
                                    if reference==ordinal then found=middle;break elseif reference<ordinal then low=middle+1 else high=middle-1 end
                                    pulse()
                                end
                                if found and found<=entry.count then entries[#entries+1]={group=entry.group,index=found} end
                            end
                            pulse()
                        end
                    end
                end
                entryIndex=entryIndex+1
                local entry=entries[entryIndex]
                if entry then
                    local group=entry.group
                    local relationId=group.overrides and group.overrides[entry.index] or group.prefix..entry.index
                    return group.from,{id=relationId..":claim",sourceId=source.segment.sourceId,lineageId=source.segment.lineageId,
                        evidence="possible_source",certainty=group.certainty or "class_match_not_container_presence",
                        applicability=group.applicability,conditions=group.conditions}
                end
                groupIndex=groupIndex+1;entryIndex=0;entries=nil
            end
            if target and virtualEntities[id] and not used then
                used=true
                local index=0
                read=function()
                    while index<Catalog.count(catalog) do
                        index=index+1
                        local child=resolve(Catalog.idAt(catalog,index))
                        local point=child and (child.point or child.properties and child.properties.point)
                        pulse()
                        if point and visible(child) then
                            if target.kind=="area" then
                                local center=scope.area.center
                                if point.mapId==center.mapId and point.z==center.z and (point.x-center.x)^2+(point.y-center.y)^2<=scope.area.radius^2 then return {from=child.id,to=id} end
                            elseif target.kind=="route" then
                                local points=scope.route.points or scope.route.geometry
                                for at=2,#points do
                                    local a,b=points[at-1],points[at]
                                    local dx,dy=b.x-a.x,b.y-a.y
                                    local t=dx*dx+dy*dy==0 and 0 or math.max(0,math.min(1,((point.x-a.x)*dx+(point.y-a.y)*dy)/(dx*dx+dy*dy)))
                                    if point.mapId==a.mapId and point.z==a.z and (point.x-a.x-t*dx)^2+(point.y-a.y-t*dy)^2<=(scope.route.width or 30)^2 then return {from=child.id,to=id} end
                                    pulse()
                                end
                            end
                        end
                    end
                end
                local relation=read();if relation then return relation.from end
            end
        end
    end
    local function members(group)
        initialize()
        local queue={{id=group.id,depth=0,claims=group.claims or {},pathClaims={}}}
        local head,seen,byId,values,claimSets=1,{},{},{},{}
        local incomplete=partial
        while head<=#queue do
            pulse()
            if head>limits.maxJoinVisits then incomplete=true;issue("A location join exceeds the visit limit");break end
            local visit=queue[head];head=head+1
            if rememberVisit(seen,visit) then
                local entity=resolve(visit.id)
                if entity and visible(entity) then
                    local member=byId[visit.id]
                    if not member then
                        if #values>=limits.maxMembers then incomplete=true;issue("Location groups exceed the membership limit");break end
                        member={id=visit.id,claims={},pathClaims={}};byId[visit.id]=member;values[#values+1]=member
                        claimSets[visit.id]={claims={},pathClaims={}}
                    end
                    for _,field in ipairs({"claims","pathClaims"}) do
                        local existing=claimSets[visit.id][field]
                        for _,claim in ipairs(visit[field]) do
                            if rememberClaim(existing,claim) then
                                if #member[field]>=256 then incomplete=true;issue("Location evidence exceeds the per-member limit");break end
                                member[field][#member[field]+1]=locationClaim(claim)
                            end
                        end
                    end
                end
                local nextLink=links(visit.id,false)
                while true do
                    local id,claim=nextLink()
                    if not id then break end
                    if visit.depth>=limits.maxJoinDepth then incomplete=true;issue("A location join exceeds the depth limit");break end
                    if #queue>=limits.maxJoinVisits then incomplete=true;issue("A location join exceeds the visit limit");break end
                    local child=resolve(id)
                    if child then
                        local path={};if claim then path[1]=claim end
                        for _,value in ipairs(visit.pathClaims) do path[#path+1]=value end
                        local claims=claim and {claim} or child.claims or {}
                        queue[#queue+1]={id=id,depth=visit.depth+1,claims=claims,pathClaims=path}
                    end
                    pulse()
                end
            end
        end
        local coverage=catalog.coverage or {}
        values.partial=incomplete or coverage.partial or coverage.complete==false or coverage.locationComplete==false or coverage.relationsComplete==false
        return values
    end
    local function ancestors(entity,kind)
        local result,queue,seen={},{{id=entity.id,depth=0}},{}
        local head=1
        while head<=#queue and head<=limits.maxJoinVisits do
            local visit=queue[head];head=head+1
            if not seen[visit.id] then
                seen[visit.id]=true
                local target=resolve(visit.id)
                if target and (target.kind==kind or kind=="container" and target.kind=="memory_container") then result[visit.id]=true end
                local read=links(visit.id,true)
                while visit.depth<limits.maxJoinDepth and #queue<limits.maxJoinVisits do
                    local id=read();if not id then break end
                    queue[#queue+1]={id=id,depth=visit.depth+1};pulse()
                end
            end
            pulse()
        end
        local incomplete=head<=#queue
        if incomplete then issue("A location join exceeds the visit limit") end
        return result,incomplete or partial
    end
    local patterns={}
    local function memberPatterns(entity)
        if patterns[entity.id] then return patterns[entity.id] end
        initialize()
        local out={direct={},selectors={},byType={},flatSelectors={},partial=false}
        local queue={{id=entity.id,depth=0,claims=entity.claims or {},pathClaims={}}}
        local head,seen=1,{}
        while head<=#queue do
            if head>limits.maxJoinVisits then out.partial=true;issue("A location join exceeds the visit limit");break end
            local visit=queue[head];head=head+1
            if rememberVisit(seen,visit) then
                local existing=out.direct[visit.id] or {};out.direct[visit.id]=existing;existing[#existing+1]=visit
                for _,source in ipairs(groups) do
                    local indices=source.segment.groups.byFrom[visit.id] or {}
                    for _,index in ipairs(indices) do
                        local group=source.segment.groups.groups[index]
                        if (source.counts[group] or 0)>0 then
                            local selector={source=source,group=group,visit=visit}
                            out.selectors[#out.selectors+1]=selector
                            if group.targets then out.flatSelectors[#out.flatSelectors+1]=selector
                            else
                                local list=out.byType[group.roomType] or {};out.byType[group.roomType]=list;list[#list+1]=selector
                            end
                        end
                        pulse()
                    end
                end
                local nextLink=explicitLinks(visit.id,true,true)
                local extra={}
                for _,data in ipairs(nativeSources) do
                    local ordinal=Native.source(data).indexOf(visit.id)
                    if ordinal and ordinal>data.buildingCount then
                        extra[#extra+1]={from=visit.id,to=Native.roomParent(data,ordinal-data.buildingCount),kind="within",
                            claim={id=visit.id..":building:claim",sourceId="local_game",lineageId=data.mapId,evidence="placement",applicability="matched",certainty="static_metadata",conditions={}}}
                    end
                end
                local extraIndex=0
                while true do
                    local relation=nextLink()
                    if not relation then extraIndex=extraIndex+1;relation=extra[extraIndex] end
                    if not relation then break end
                    local target=reverse[relation.kind] and relation.from or relation.to
                    if visit.depth>=limits.maxJoinDepth or #queue>=limits.maxJoinVisits then out.partial=true;issue("A location join exceeds its bounded depth or visit limit");break end
                    local path={}
                    for _,claim in ipairs(visit.pathClaims) do path[#path+1]=claim end
                    if relation.claim then path[#path+1]=relation.claim end
                    local claims=visit.claims
                    if visit.depth==0 then claims=relation.claim and {relation.claim} or entity.claims or {} end
                    queue[#queue+1]={id=target,depth=visit.depth+1,claims=claims,pathClaims=path}
                    pulse()
                end
            end
            pulse()
        end
        patterns[entity.id]=out
        return out
    end
    local function match(entity,group)
        if group.kind=="area" or group.kind=="route" then return nil,nil end
        local pattern=memberPatterns(entity)
        local value={id=entity.id,claims={},pathClaims={}}
        local seenClaims,seenPath={},{}
        local matched=false
        local function add(claims,path)
            matched=true
            for _,entry in ipairs({{values=claims,target=value.claims,seen=seenClaims},{values=path,target=value.pathClaims,seen=seenPath}}) do
                for _,claim in ipairs(entry.values) do
                    if rememberClaim(entry.seen,claim) then
                        if #entry.target>=256 then pattern.partial=true;issue("Location evidence exceeds the per-member limit");break end
                        entry.target[#entry.target+1]=locationClaim(claim)
                    end
                end
            end
        end
        for _,visit in ipairs(pattern.direct[group.id] or {}) do add(visit.claims,visit.pathClaims) end
        local selectors=pattern.selectors
        if group.kind=="room" then
            selectors={}
            for _,selector in ipairs(pattern.byType[group.name] or {}) do selectors[#selectors+1]=selector end
            for _,selector in ipairs(pattern.flatSelectors) do selectors[#selectors+1]=selector end
        end
        local nativeData,nativeOrdinal
        for _,data in ipairs(nativeSources) do
            local ordinal=Native.source(data).indexOf(group.id)
            if ordinal then nativeData,nativeOrdinal=data,ordinal;break end
        end
        for _,selector in ipairs(selectors) do
            local source,binding,visit=selector.source,selector.group,selector.visit
            local position,roomId,data
            if binding.targets then
                for _,entry in ipairs(source.byTarget[group.id] or {}) do if entry.group==binding then position=entry.index;roomId=group.id;break end end
                if not position and group.kind=="building" then
                    for index,id in ipairs(binding.targets) do
                        local target=resolve(id)
                        if target and target.properties and target.properties.buildingId==group.id then position=index;roomId=id;break end
                        pulse()
                    end
                end
            else
                data=nativeData and nativeData.signature==source.segment.groups.nativeSignature and nativeData or nil
                local ordinal=data and nativeOrdinal
                if ordinal and group.kind=="room" and ordinal>data.buildingCount then
                    position=Native.roomTypePosition(data,binding.roomType,ordinal-data.buildingCount);roomId=group.id
                elseif ordinal and group.kind=="building" and ordinal<=data.buildingCount then
                    local first,count=Native.buildingRooms(data,ordinal)
                    for room=first,first+count-1 do
                        position=Native.roomTypePosition(data,binding.roomType,room)
                        if position then roomId=Native.roomId(data,room);break end
                        pulse()
                    end
                end
            end
            if position and position<=(source.counts[binding] or 0) then
                local relationId=binding.overrides and binding.overrides[position] or binding.prefix..position
                local claim={id=relationId..":claim",sourceId=source.segment.sourceId,lineageId=source.segment.lineageId,
                    evidence="possible_source",certainty=binding.certainty or "class_match_not_container_presence",applicability=binding.applicability,conditions=binding.conditions}
                local path={}
                for _,existing in ipairs(visit.pathClaims) do path[#path+1]=existing end
                path[#path+1]=claim
                if group.kind=="building" and data then path[#path+1]={id=roomId..":building:claim",sourceId="local_game",lineageId=data.mapId,
                    evidence="placement",applicability="matched",certainty="static_metadata",conditions={}} end
                add(visit.depth==0 and {claim} or visit.claims,path)
            end
            pulse()
        end
        local coverage=catalog.coverage or {}
        local incomplete=pattern.partial or partial or coverage.partial or coverage.complete==false or coverage.locationComplete==false or coverage.relationsComplete==false
        return matched and value or false,incomplete
    end
    return {members=members,ancestors=ancestors,match=match}
end

return Membership
