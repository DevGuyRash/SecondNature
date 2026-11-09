local Json=require "KnoxAtlas/Json"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Scheduler=require "KnoxAtlas/Scheduler"
local LocationBindings={}

local function finite(value)
    return type(value)=="number" and value==value and math.abs(value)<math.huge
end

local function identifier(value)
    return type(value)=="string" and #value>0 and #value<=256 and not value:find("[%z\1-\31]")
end

local function limit(value,maximum)
    return finite(value) and value>=0 and math.min(maximum,math.floor(value)) or maximum
end

local function framed(value)
    value=type(value)=="string" and value or ""
    return tostring(#value)..":"..value
end

local function selected(partition,domain)
    local domains=(partition.manifest or {}).selectedDomains
    if domains==nil then return true end
    for _,value in ipairs(domains) do if value==domain then return true end end
    return false
end

local function signature(partitions,native,mapSignature,maximum)
    local parts={"location-bindings-v1",framed(mapSignature),framed(native and native.sourceId),
        framed(native and native.signature),tostring(#partitions),tostring(maximum)}
    for index=1,math.min(#partitions,128) do
        local partition=partitions[index]
        parts[#parts+1]=framed(partition.sourceId)
        parts[#parts+1]=framed(partition.signature)
        local manifest=partition.manifest or {}
        local policy,error=Json.encode({selectedDomains=manifest.selectedDomains,fieldPrecedence=manifest.fieldPrecedence,
            sourceClass=manifest.sourceClass,precedence=partition.precedence},{maxBytes=16384,maxNodes=4096,maxString=4096})
        if not policy then JobBoundary.fail(error) end
        parts[#parts+1]=framed(policy)
    end
    return table.concat(parts,"|")
end

local function hash(value,pulse)
    local number=5381
    for index=1,#value do
        number=(number*33+value:byte(index))%4294967296
        if index%256==0 then pulse() end
    end
    return string.format("%08x",number)
end

local function copy(value,pulse,seen,depth,budget)
    if value==Json.null then return value end
    seen,depth,budget=seen or {},depth or 0,budget or {count=0}
    budget.count=budget.count+1
    if budget.count>100000 or depth>24 then JobBoundary.fail("Location binding condition limit exceeded") end
    pulse()
    local kind=type(value)
    if kind=="nil" or kind=="boolean" then return value end
    if kind=="number" and finite(value) then return value end
    if kind=="string" and #value<=16384 then return value end
    if not Json.isDataTable(value) or seen[value] then JobBoundary.fail("Location binding conditions require data-only values") end
    seen[value]=true
    local out=Json.isArray(value) and Json.array() or {}
    for key,item in pairs(value) do
        if type(key)~="string" and (not finite(key) or key<1 or key%1~=0) then JobBoundary.fail("Invalid location binding condition key") end
        out[key]=copy(item,pulse,seen,depth+1,budget)
    end
    seen[value]=nil
    return out
end

local function nativeRoom(record,mapSignature,pulse)
    if record.kind~="room" or not identifier(record.id) then return end
    local properties=record.properties or {}
    local roomType=properties.roomType or properties.category
    if not identifier(roomType) or roomType=="all" then return end
    for index,claim in ipairs(record.claims or {}) do
        if index>128 then return end
        local point=claim.point
        if claim.sourceId=="local_game" and claim.evidence=="placement" and claim.applicability=="matched"
            and type(point)=="table" and point.mapId==mapSignature and finite(point.x) and finite(point.y)
            and math.abs(point.x)<=10000000 and math.abs(point.y)<=10000000
            and finite(point.z) and point.z%1==0 and point.z>=-32 and point.z<=64 then return roomType end
        pulse()
    end
end

function LocationBindings.job(partitions,nativePartition,mapSignature,options)
    partitions,options=partitions or {},options or {}
    local maximum=limit(options.maxRelations,250000)
    local version=signature(partitions,nativePartition,mapSignature,maximum)
    return Scheduler.job("location-bindings",5,version,function(pulse)
        local coverage={state="possible_room_matches",complete=false,partial=false,classes=0,matchedClasses=0,
            unmatchedClasses=0,unsupportedClasses=0,globalClasses=0,rooms=0,relations=0,limit=maximum,
            reason="Room-type matches do not establish container presence, loot availability, or server distribution overrides."}
        local output,rooms,roomIds=Json.array(),{},{}
        local prefix="location-binding:"..hash(version,pulse)..":"
        if #partitions>128 then coverage.partial=true; coverage.partitionLimit=128 end
        local native=nativePartition or {}
        if native.sourceId=="local_game" and identifier(mapSignature) then
            for index,record in ipairs(native.records or {}) do
                if index>80000 then coverage.partial=true; coverage.nativeRecordLimit=80000; break end
                local roomType=nativeRoom(record,mapSignature,pulse)
                if roomType and not roomIds[record.id] then
                    roomIds[record.id]=true
                    local values=rooms[roomType] or {}; rooms[roomType]=values
                    values[#values+1]=record.id; coverage.rooms=coverage.rooms+1
                end
                pulse()
            end
            if native.coverage and native.coverage.recordLimit then coverage.partial=true; coverage.nativeIncomplete=true end
        else coverage.partial=true; coverage.nativeUnavailable=true end
        for pi=1,math.min(#partitions,128) do
            local partition=partitions[pi]
            local bound={}
            for key,value in pairs(partition) do bound[key]=value; pulse() end
            bound.relations=Json.array()
            local used={}
            for _,relation in ipairs(partition.relations or {}) do
                bound.relations[#bound.relations+1]=relation; used[relation.id]=true; pulse()
            end
            local stats={classes=0,matchedClasses=0,unmatchedClasses=0,unsupportedClasses=0,globalClasses=0,relations=0}
            local seen={}
            if selected(partition,"locations") then
                for ri,record in ipairs(partition.records or {}) do
                    if ri>100000 then coverage.partial=true; stats.recordLimit=100000; break end
                    if record.kind=="location_class" and not seen[record.id] then
                        seen[record.id]=true; stats.classes=stats.classes+1
                        local properties=record.properties or {}
                        if not identifier(record.id) or properties.selector~="room_type" or properties.targetKind~="room"
                            or not identifier(properties.roomType) then stats.unsupportedClasses=stats.unsupportedClasses+1
                        elseif properties.roomType=="all" then stats.globalClasses=stats.globalClasses+1
                        else
                            local matches=rooms[properties.roomType] or {}
                            if #matches==0 then stats.unmatchedClasses=stats.unmatchedClasses+1
                            else stats.matchedClasses=stats.matchedClasses+1 end
                            for ci,claim in ipairs(record.claims or {}) do
                                if ci>128 then coverage.partial=true; stats.claimLimit=128; break end
                                if claim.applicability~="incompatible" then
                                    for mi,roomId in ipairs(matches) do
                                        if coverage.relations>=maximum then coverage.partial=true; stats.relationLimit=true; break end
                                        local id=prefix..pi..":"..ri..":"..ci..":"..mi
                                        while used[id] do id=id.."x"; pulse() end
                                        if #id>240 then JobBoundary.fail("Location binding relation identity collision limit exceeded") end
                                        used[id]=true
                                        local conditions=copy(claim.conditions or {},pulse)
                                        conditions.selector="room_type"; conditions.roomType=properties.roomType
                                        conditions.containerPresence="unverified"; conditions.eligibility="unverified"
                                        bound.relations[#bound.relations+1]={id=id,from=record.id,to=roomId,kind="possible_source",domain="locations",
                                            sourceId=partition.sourceId,lineageId=(partition.manifest or {}).lineageId,conditions=conditions,
                                            claim={id=id..":claim",sourceId=partition.sourceId,lineageId=(partition.manifest or {}).lineageId,
                                                evidence="possible_source",certainty="class_match_not_container_presence",
                                                applicability=claim.applicability=="matched" and "matched" or "unknown",conditions=conditions}}
                                        coverage.relations=coverage.relations+1; stats.relations=stats.relations+1
                                        pulse()
                                    end
                                end
                                pulse()
                            end
                        end
                    end
                    pulse()
                end
            end
            for _,field in ipairs({"classes","matchedClasses","unmatchedClasses","unsupportedClasses","globalClasses"}) do
                coverage[field]=coverage[field]+stats[field]
            end
            bound.signature=(type(partition.signature)=="string" and partition.signature or "")..":"..version
            bound.coverage={}
            for key,value in pairs(partition.coverage or {}) do bound.coverage[key]=value; pulse() end
            stats.partial=coverage.partial; stats.complete=false; stats.state=coverage.state; stats.reason=coverage.reason
            bound.coverage.locationBindings=stats
            if coverage.partial then bound.coverage.partial=true end
            output[#output+1]=bound
            pulse(pi/math.max(1,#partitions))
        end
        return {partitions=output,signature=version,coverage=coverage}
    end)
end

return LocationBindings
