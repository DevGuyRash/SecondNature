local JobBoundary=require "KnoxAtlas/JobBoundary"
local Links=require "KnoxAtlas/LocationLinks"
local Json = require "KnoxAtlas/Json"
local Text = require "KnoxAtlas/Text"
local Data = require "KnoxAtlas/CatalogData"
local RecordIds=require "KnoxAtlas/RecordIds"
local NativeLocations=require "KnoxAtlas/NativeLocations"
local Catalog = {}
local recordSourceTag={}
local relationGroupTag={}
local locationClaimTag={}

local LIMITS = {entities = 80000, records = 160000, relations = 400000, sources = 128,
    claims = 128, aliases = 64, postings = 2000000, points = 240000,
    textPostings = 2000000, textGrams = 8192, textValues = 256, textBytes = 16384}
local evidenceTypes = {definition = true, placement = true, possible_source = true,
    conditional_spawn = true, observation = true, annotation = true, inference = true}
local applicabilityTypes = {matched = true, unknown = true, incompatible = true}

local function finite(n) return type(n) == "number" and n == n and math.abs(n) < math.huge end
local function identifierCharacters(value)
    return not value:find("[%z\1-\31]")
end

local function identifier(value)
    if type(value) ~= "string" or #value == 0 or #value > 256 then return false end
    local ok, valid = coroutine.resume(coroutine.create(identifierCharacters), value)
    if not ok then error(valid, 0) end
    return valid
end

local function foldAscii(value)
    return (value:gsub("[A-Z]", function(char) return string.char(char:byte() + 32) end))
end

local function lower(value)
    local ok, folded = coroutine.resume(coroutine.create(foldAscii), value)
    if not ok then error(folded, 0) end
    return folded
end

local function arraySize(value, label, work)
    if not Json.isDataTable(value) then JobBoundary.fail(label .. " must be an array", 0) end
    local count, largest = 0, 0
    for key in pairs(value) do
        if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then JobBoundary.fail(label .. " must be an array", 0) end
        count, largest = count + 1, math.max(largest, key)
        if work then work() end
    end
    if count ~= largest then JobBoundary.fail(label .. " cannot be sparse", 0) end
    return count
end

local function point(value)
    if type(value) ~= "table" or not finite(value.x) or not finite(value.y)
        or math.abs(value.x) > 10000000 or math.abs(value.y) > 10000000
        or not finite(value.z) or value.z ~= math.floor(value.z) or value.z < -32 or value.z > 64
        or not identifier(value.mapId) then return nil end
    return {x = value.x, y = value.y, z = value.z, mapId = value.mapId}
end

local EMPTY_OBJECT,EMPTY_ARRAY={},Json.array()

local function intern(value,strings)
    if type(value)~="string" or not strings then return value end
    local shared=strings[value]
    if not shared then strings[value]=value;shared=value end
    return shared
end

local function copyData(value, work, depth, seen, budget)
    if value == Json.null then return Json.null end
    local kind = type(value)
    budget.count = budget.count + 1
    if budget.count > (budget.limit or 100000) or depth > 24 then JobBoundary.fail("catalog record data limit exceeded", 0) end
    work()
    if kind == "nil" or kind == "boolean" then return value end
    if kind == "number" then
        if not finite(value) then JobBoundary.fail("non-finite catalog value", 0) end
        return value
    end
    if kind == "string" then
        if #value > 262144 then JobBoundary.fail("catalog string limit exceeded", 0) end
        return intern(value,budget.strings)
    end
    if not Json.isDataTable(value) then JobBoundary.fail("catalog records must contain data only", 0) end
    if seen[value] then JobBoundary.fail("cyclic catalog record", 0) end
    seen[value] = true
    local out = Json.isArray(value) and Json.array() or {}
    for key, item in pairs(value) do
        if type(key) ~= "string" and (type(key) ~= "number" or key < 1 or key ~= math.floor(key)) then
            JobBoundary.fail("invalid catalog data key", 0)
        end
        out[intern(key,budget.strings)] = copyData(item, work, depth + 1, seen, budget)
    end
    seen[value] = nil
    local empty=true
    for _ in pairs(out) do empty=false;break end
    if empty then return Json.isArray(out) and EMPTY_ARRAY or EMPTY_OBJECT end
    return out
end

local function copy(value, work, strings)
    local out=copyData(value,work,1,{}, {count=0,strings=strings})
    if out==EMPTY_OBJECT then return {} end
    if out==EMPTY_ARRAY then return Json.array() end
    return out
end

local function normalizeClaim(raw, sourceId, lineageId, fallbackId, work, budget)
    if type(raw) ~= "table" then JobBoundary.fail("claim must be a record", 0) end
    local evidence = raw.evidence or raw.evidenceClass
    if not evidenceTypes[evidence] then JobBoundary.fail("unsupported evidence class", 0) end
    local applicability = raw.applicability or "unknown"
    if not applicabilityTypes[applicability] then JobBoundary.fail("invalid claim applicability", 0) end
    local id = raw.id or raw.claimId or fallbackId
    if not identifier(id) then JobBoundary.fail("invalid claim ID", 0) end
    lineageId = raw.lineageId or lineageId
    if not identifier(lineageId) then JobBoundary.fail("invalid claim lineage ID", 0) end
    local strings=budget and budget.strings
    local out = {id = intern(id,strings), sourceId = intern(sourceId,strings), lineageId = intern(lineageId,strings),
        evidence = intern(evidence,strings), applicability = intern(applicability,strings), certainty = intern(raw.certainty or "unknown",strings),
        conditions = copyData(raw.conditions or {}, work, 1, {}, budget or {count = 0})}
    if type(out.certainty) ~= "string" or #out.certainty > 128 then JobBoundary.fail("invalid claim certainty", 0) end
    local locationId = raw.locationId or raw.locationRef
    if locationId ~= nil and locationId ~= Json.null then
        if not identifier(locationId) then JobBoundary.fail("invalid location ID", 0) end
        out.locationId = intern(locationId,strings)
    end
    if raw.point ~= nil and raw.point ~= Json.null then
        out.point = point(raw.point)
        if not out.point then JobBoundary.fail("unsupported claim coordinates", 0) end
    end
    for _, key in ipairs({"observedGameHours", "effectiveDate", "fetchedAtUtc", "ageSeconds", "scopeId"}) do
        local value = raw[key]
        if value ~= nil and value ~= Json.null then
            if type(value) ~= "string" and not finite(value) then JobBoundary.fail("invalid claim " .. key, 0) end
            out[key] = intern(value,strings)
        end
    end
    if out.observedGameHours == nil and finite(raw.observedAtGameHours) then out.observedGameHours = raw.observedAtGameHours end
    return out
end

local function sourceRank(manifest, domain)
    local class = manifest.sourceClass or manifest.kind or manifest.type
    local native = class == "local" or class == "game" or class == "runtime" or class == "local_game"
        or manifest.localGame == true
    local explicit = type(manifest.fieldPrecedence) == "table" and manifest.fieldPrecedence[domain]
    if finite(explicit) and math.abs(explicit) <= 100000 then return explicit end
    if domain == "definition" then return native and 3000 or 1000 end
    if domain == "placement" then return native and 3000 or 1000 end
    if domain == "labels" then return native and 2000 or 1000 end
    return native and 2000 or 1000
end

local function normalizeRecord(raw, source, index, work, limits, strings)
    if type(raw) ~= "table" then JobBoundary.fail("entity must be a record", 0) end
    local id = raw.id or raw.entityId
    if not identifier(id) or not id:find(":", 1, true) then JobBoundary.fail("entity requires a namespaced strong ID", 0) end
    if not identifier(raw.kind) then JobBoundary.fail("entity requires a kind", 0) end
    local budget = {count = 0,strings=strings}
    local properties = copyData(raw.properties or {}, work, 1, {}, budget)
    if type(properties) ~= "table" or properties == Json.null then JobBoundary.fail("entity properties must be an object", 0) end
    for key, value in pairs(properties) do if value == Json.null then properties[key] = nil end end
    local name = raw.name
    if name == nil and type(raw.displayNames) == "table" then name = raw.displayNames.en end
    name = name or id
    if type(name) ~= "string" or #name > 4096 then JobBoundary.fail("invalid entity name", 0) end
    local out = {id = intern(id,strings), kind = intern(raw.kind,strings), name = intern(name,strings), aliases = {}, properties = properties,
        claims = {}, relationIds = {}, definitionSignature = intern(raw.definitionSignature or raw.definitionFingerprint,strings),
        sourceIds=source.entitySourceIds,lineageIds=source.entityLineageIds,independentLineageCount=1}
    local aliasSeen = {}
    arraySize(raw.aliases or {}, "entity aliases", work)
    for _, alias in ipairs(raw.aliases or {}) do
        if type(alias) ~= "string" or #alias > 4096 then JobBoundary.fail("invalid alias", 0) end
        if #out.aliases >= limits.aliases then JobBoundary.fail("entity alias limit exceeded", 0) end
        if not aliasSeen[alias] then out.aliases[#out.aliases + 1], aliasSeen[alias] = intern(alias,strings), true end
        work()
    end
    if raw.point ~= nil and raw.point ~= Json.null then
        out.point = point(raw.point)
        if not out.point then JobBoundary.fail("unsupported entity coordinates", 0) end
    end
    if raw.approach ~= nil and raw.approach ~= Json.null then
        out.approach = point(raw.approach)
        if not out.approach then JobBoundary.fail("unsupported approach coordinates", 0) end
    end
    arraySize(raw.claims or {}, "entity claims", work)
    for i, claim in ipairs(raw.claims or {}) do
        if i > limits.claims then JobBoundary.fail("entity claim limit exceeded", 0) end
        out.claims[#out.claims + 1] = normalizeClaim(claim, source.id, source.lineageId, id .. ":claim:" .. i, work, budget)
    end
    if #out.claims == 0 then
        out.claims[1] = {id = id .. ":claim:" .. source.id, sourceId = source.id, lineageId = source.lineageId,
            evidence = source.manifest.evidence or "definition", applicability = source.manifest.applicability or "unknown",
            certainty = "unknown", point = out.point, conditions = {}}
        if not evidenceTypes[out.claims[1].evidence] or not applicabilityTypes[out.claims[1].applicability] then
            JobBoundary.fail("invalid default evidence or applicability", 0)
        end
    end
    if raw.relationIds ~= nil then
        arraySize(raw.relationIds, "entity relation IDs", work)
        for i, relationId in ipairs(raw.relationIds) do
            if i > 1024 or not identifier(relationId) then JobBoundary.fail("invalid relation ID", 0) end
            out.relationIds[#out.relationIds + 1] = intern(relationId,strings); work()
        end
    end
    if #out.aliases==0 then out.aliases=EMPTY_OBJECT end
    if #out.relationIds==0 then out.relationIds=EMPTY_OBJECT end
    return out
end

local function normalizeRelation(raw, source, index, work, strings)
    if type(raw) ~= "table" or not identifier(raw.id) or not identifier(raw.from)
        or not identifier(raw.to) or not identifier(raw.kind) then JobBoundary.fail("invalid relation", 0) end
    return {id = intern(raw.id,strings), from = intern(raw.from,strings), to = intern(raw.to,strings), kind = intern(raw.kind,strings),
        conditions = copy(raw.conditions or {}, work,strings),
        claim = raw.claim and normalizeClaim(raw.claim, source.id, source.lineageId, raw.id .. ":claim", work,{count=0,strings=strings})
            or {id = raw.id .. ":claim", sourceId = source.id, lineageId = source.lineageId,
                evidence = "possible_source", applicability = source.manifest.applicability or "unknown",
                certainty = "conditional", conditions = {}}}
end

function Catalog.recordSource(spec)
    if type(spec)~="table" or not finite(spec.count) or spec.count<0 or spec.count%1~=0 or spec.count>=16777216
        or type(spec.storage)~="table" or type(spec.idAt)~="function" or type(spec.indexOf)~="function"
        or type(spec.resolve)~="function" or type(spec.signature)~="string" or #spec.signature>131072
        or spec.normalized~=nil and type(spec.normalized)~="boolean" then JobBoundary.fail("Invalid owned record source") end
    return {_recordSourceTag=recordSourceTag,kind=spec.kind,count=spec.count,storage=spec.storage,signature=spec.signature,
        idAt=spec.idAt,indexOf=spec.indexOf,has=spec.has,resolve=spec.resolve,resolveAt=spec.resolveAt,pointAt=spec.pointAt,fieldAt=spec.fieldAt,
        normalized=spec.normalized==true,nativeLocations=spec.nativeLocations,parts=spec.parts,ownerId=spec.ownerId,ownerLineage=spec.ownerLineage}
end

function Catalog.relationBuilder(sourceId,lineageId,pulse)
    local codec=Data.builder(pulse)
    local owner={id=sourceId,lineageId=lineageId,manifest={}}
    local strings={}
    local complete=false
    local function work() if pulse then pulse() end end
    return {count=function() return codec and codec.store.count or 0 end,
        add=function(raw)
            if complete then JobBoundary.fail("Owned relation builder is already complete") end
            codec.add(normalizeRelation(raw,owner,codec.store.count+1,work,strings))
        end,
        finish=function()
            if complete then JobBoundary.fail("Owned relation builder is already complete") end
            complete=true;strings=nil
            local store=Data.owned(codec.store)
            codec=nil
            return store
        end}
end

local function packedRecordSource(sourceId,lineageId,signature,storage)
    local store,ids,lookup=storage.data,storage.ids,storage.lookup
    local read=Data.reader(store,256)
    local function value(index,pulse)
        return pulse and Data.reader(store,256,pulse)(index) or read(index)
    end
    return Catalog.recordSource({kind="packed-records",count=#ids,signature=signature,storage=storage,
        normalized=true,ownerId=sourceId,ownerLineage=lineageId,
        idAt=function(index) return ids[index] end,indexOf=function(id) return lookup[id] end,
        has=function(id) return lookup[id]~=nil end,resolve=function(id,_,pulse) local index=lookup[id];return index and value(index,pulse) or nil end,
        resolveAt=function(index,_,_,pulse) return value(index,pulse) end})
end

function Catalog.recordBuilder(sourceId,lineageId,pulse)
    local codec=Data.builder(pulse)
    local ids,lookup,strings={},{},{}
    local owner={id=sourceId,lineageId=lineageId,manifest={},entitySourceIds={sourceId},entityLineageIds={lineageId}}
    local complete,finalCount=false,0
    local function work() if pulse then pulse() end end
    local function add(raw)
        if complete then JobBoundary.fail("Owned record builder is already complete") end
        if lookup[raw.id] then JobBoundary.fail("Owned record builder repeats a strong identity") end
        local record=normalizeRecord(raw,owner,#ids+1,work,LIMITS,strings)
        codec.add(record);ids[#ids+1]=record.id;lookup[record.id]=#ids
        return #ids
    end
    local function finish(signature,prior)
        if complete then JobBoundary.fail("Owned record builder is already complete") end
        complete,finalCount=true,#ids
        local store=codec.store
        codec,strings=nil,nil
        local storage={data=store,ids=ids,lookup=lookup}
        ids,lookup=nil,nil
        Data.freezeRecordNodes(store,pulse)
        Data.owned(store)
        if type(prior)=="table" and getmetatable(prior)==nil and prior._recordSourceTag==recordSourceTag and prior.kind=="packed-records"
            and prior.normalized==true and prior.ownerId==sourceId and prior.ownerLineage==lineageId
            and prior.signature==signature and prior.count==finalCount and prior.parts==nil and prior.nativeLocations==nil
            and prior.pointAt==nil and prior.fieldAt==nil and type(prior.idAt)=="function" and type(prior.indexOf)=="function"
            and type(prior.has)=="function" and type(prior.resolve)=="function" and type(prior.resolveAt)=="function"
            and Data.sameRecordStorage(storage,prior.storage,pulse) then
            storage=prior.storage
        end
        store,prior=nil,nil
        return packedRecordSource(sourceId,lineageId,signature,storage)
    end
    return {add=add,finish=finish,count=function() return complete and finalCount or #ids end}
end

function Catalog.combineRecordSources(parts,signature)
    local held={}
    for index,part in ipairs(parts) do held[index]=part end
    parts=held
    local ids,storage={},{}
    local normalized=true
    local ownerId,ownerLineage
    local geometry
    for _,part in ipairs(parts) do
        if part._recordSourceTag~=recordSourceTag then JobBoundary.fail("Unvalidated record source") end
        ids[#ids+1]=RecordIds.source(part);storage[#storage+1]=part.storage
        normalized=normalized and part.normalized;geometry=part.nativeLocations or geometry
        if part.ownerId then
            if ownerId and (ownerId~=part.ownerId or ownerLineage~=part.ownerLineage) then JobBoundary.fail("Owned record source lineage mismatch") end
            ownerId,ownerLineage=part.ownerId,part.ownerLineage
        end
    end
    local sequence=RecordIds.concat(ids)
    local function locate(index) return RecordIds.locate(sequence,index) end
    return Catalog.recordSource({kind="combined-records",count=sequence.count,signature=signature,storage=storage,
        normalized=normalized,nativeLocations=geometry,parts=parts,ownerId=ownerId,ownerLineage=ownerLineage,
        idAt=function(index) return RecordIds.at(sequence,index) end,indexOf=function(id) return RecordIds.indexOf(sequence,id) end,
        has=function(id) return RecordIds.has(sequence,id) end,
        resolve=function(id,owner,pulse)
            for _,part in ipairs(parts) do if part.indexOf(id,pulse) then return part.resolve(id,owner,pulse) end end
        end,
        resolveAt=function(index,owner,id,pulse)
            local part,ordinal=locate(index)
            return part and (part.resolveAt and part.resolveAt(ordinal,owner,id,pulse) or part.resolve(part.idAt(ordinal),owner,pulse)) or nil
        end,
        pointAt=function(index)
            local part,ordinal=locate(index)
            return part and part.pointAt and part.pointAt(ordinal) or nil
        end})
end

function Catalog.relationGroups(value)
    if type(value)~="table" or value.version~=1 or not finite(value.count) or value.count<0 or value.count%1~=0
        or type(value.groups)~="table" or type(value.byFrom)~="table" then JobBoundary.fail("Invalid owned relation groups") end
    value._relationGroupTag=relationGroupTag
    return value
end

local function ownedRecordSource(value)
    return type(value)=="table" and value._recordSourceTag==recordSourceTag
end

function Catalog.sourceRecordCount(partition)
    local source=partition.recordSource
    if source and not ownedRecordSource(source) then JobBoundary.fail("Unvalidated record source") end
    return #(partition.records or {})+(source and source.count or 0)
end

function Catalog.sourceRecords(partition,pulse)
    local source=partition.recordSource
    if source and not ownedRecordSource(source) then JobBoundary.fail("Unvalidated record source") end
    local owner=partition.id and partition or {id=partition.sourceId,lineageId=(partition.manifest or {}).lineageId or partition.sourceId,
        entitySourceIds={partition.sourceId},entityLineageIds={(partition.manifest or {}).lineageId or partition.sourceId}}
    local compact,plain=0,0
    return function()
        if source and compact<source.count then
            compact=compact+1
            local id=source.idAt(compact)
            local value=source.resolve(id,owner,pulse)
            if not value or value.id~=id then JobBoundary.fail("Owned record source identity mismatch") end
            return value
        end
        plain=plain+1
        return (partition.records or {})[plain]
    end
end

local function partitionSignature(partition)
    local manifest = partition.manifest or {}
    local encoded, err = Json.encode({manifest = manifest, coverage = partition.coverage or {}},
        {maxBytes = 131072, maxNodes = 8192, maxContainer = 2048})
    if not encoded then return nil, err end
    local version = partition.signature or manifest.contentHash or manifest.signature
    if version == nil then version = tostring(partition.records) .. ":" .. tostring(partition.relations) end
    if partition.recordSource then
        if not ownedRecordSource(partition.recordSource) then return nil,"Unvalidated record source" end
        version=tostring(version)..":records:"..partition.recordSource.count..":"..partition.recordSource.signature
    end
    return tostring(version) .. ":" .. #encoded .. ":" .. Json.checksum(encoded)
end

Catalog.partitionSignature=partitionSignature

local function relationAllowed(relation,filter)
    if not filter then return true end
    return (not filter.regionsRestricted or filter.selected[relation.from] and filter.selected[relation.to])
        and (not filter.owned[relation.from] or filter.selected[relation.from])
        and (not filter.owned[relation.to] or filter.selected[relation.to])
        and (not relation.domain or filter.domains[relation.domain])
end

local function endpoints(data,index,filter)
    local from,to=Data.endpoint(data,index,"from"),Data.endpoint(data,index,"to")
    local domain=data.domains and Data.endpoint(data,index,"domains")
    local allowed=not filter or (not filter.regionsRestricted or filter.selected[from] and filter.selected[to])
        and (not filter.owned[from] or filter.selected[from])
        and (not filter.owned[to] or filter.selected[to]) and (not domain or filter.domains[domain])
    return from,to,allowed
end

local function relationSegments(partition)
    if partition.relationSegments then return partition.relationSegments end
    local out={}
    if partition.relationStores then
        for _,data in ipairs(partition.relationStores) do
            if not Data.isOwned(data) then JobBoundary.fail("Unvalidated owned relation store") end
            out[#out+1]={data=data,limit=data.count}
        end
    elseif partition.relationData then out[#out+1]={data=partition.relationData,filter=partition.relationFilter,limit=partition.relationData.count} end
    if #(partition.relations or {})>0 then out[#out+1]={kind="plain",records=partition.relations,limit=#partition.relations} end
    if partition.recordSource and partition.recordSource.nativeLocations then
        local data=partition.recordSource.nativeLocations
        out[#out+1]={kind="native-within",nativeSourceId=partition.sourceId,nativeSignature=data.signature,limit=data.roomCount,
            sourceId=partition.sourceId,lineageId=data.mapId}
    end
    if partition.relationGroups then
        local data=partition.relationGroups
        if data._relationGroupTag~=relationGroupTag then JobBoundary.fail("Unvalidated relation groups") end
        out[#out+1]={kind="room-groups",groups=data,limit=data.count,sourceId=partition.sourceId,
            lineageId=(partition.manifest or {}).lineageId or partition.sourceId}
    end
    return out
end

local function nativeLocations(scope,sourceId,signature)
    if scope and scope.sourceId==sourceId and scope.recordSource then
        local data=scope.recordSource.nativeLocations
        if data and (not signature or data.signature==signature) then return data end
    end
    for _,source in ipairs(scope and scope.recordSources or {}) do
        local data=source.id==sourceId and source.recordSource.nativeLocations
        if data and (not signature or data.signature==signature) then return data end
    end
end

function Catalog.groupRelation(segment,group,position,native)
    local target=group.targets and group.targets[position] or native and NativeLocations.roomTypeId(native,group.roomType,position)
    if not target then return nil end
    local relationId=group.overrides and group.overrides[position] or group.prefix..position
    return {id=relationId,from=group.from,to=target,kind="possible_source",domain=group.domain,conditions=group.conditions,
        claim={id=relationId..":claim",sourceId=segment.sourceId,lineageId=segment.lineageId,evidence="possible_source",
            certainty=group.certainty or "class_match_not_container_presence",applicability=group.applicability,conditions=group.conditions}}
end

local function segmentReader(scope,segment,id,pulse)
    if segment.kind=="plain" then
        local index=0
        return function()
            while index<segment.limit do
                index=index+1
                local relation=segment.records[index]
                if not id or relation.from==id then return relation end
                if pulse then pulse() end
            end
        end
    end
    if not segment.kind then
        local read=Data.reader(segment.data,256,pulse)
        local positions=id and segment.data.byFrom[id]
        local index,chunk,offset=0,1,1
        return function()
            while true do
                if id then
                    local value=positions and positions[chunk]
                    if not value then return nil end
                    if offset>#value then chunk=chunk+1;offset=1
                    else index=Data.number(value,offset);offset=offset+4;break end
                else index=index+1;break end
            end
            while index<=segment.limit do
                local relation=read(index)
                if relationAllowed(relation,segment.filter) then return relation end
                if pulse then pulse() end
                if id then
                    local value=positions and positions[chunk]
                    while value and offset>#value do chunk=chunk+1;offset=1;value=positions[chunk] end
                    if not value then return nil end
                    index=Data.number(value,offset);offset=offset+4
                else index=index+1 end
            end
        end
    end
    if segment.kind=="native-within" then
        local data=nativeLocations(scope,segment.nativeSourceId,segment.nativeSignature)
        local index=0
        if id then
            local source=data and NativeLocations.source(data)
            local ordinal=source and source.indexOf(id,pulse)
            if not ordinal or ordinal<=data.buildingCount then return function() end end
            index=ordinal-data.buildingCount-1
        end
        local used=false
        return function()
            if not data or id and used then return nil end
            index=index+1;used=true
            if index>segment.limit then return nil end
            local from=NativeLocations.roomId(data,index)
            local relationId=from..":building"
            return {id=relationId,from=from,to=NativeLocations.roomParent(data,index),kind="within",conditions=EMPTY_OBJECT,
                claim={id=relationId..":claim",sourceId=segment.sourceId,lineageId=segment.lineageId,evidence="placement",
                    applicability="matched",certainty="static_metadata",conditions=EMPTY_OBJECT}}
        end
    end
    local groups=segment.groups
    local indices=id and groups.byFrom[id]
    local native=nativeLocations(scope,groups.nativeSourceId,groups.nativeSignature)
    local groupIndex,position,total=0,0,0
    return function()
        while total<segment.limit do
            local ordinal=indices and indices[groupIndex] or not id and groupIndex
            local group=ordinal and groups.groups[ordinal]
            if not group or position>=group.count then
                groupIndex=groupIndex+1;position=0
                ordinal=indices and indices[groupIndex] or not id and groupIndex
                group=ordinal and groups.groups[ordinal]
                if not group then return nil end
            end
            position=position+1;total=total+1
            local relation=Catalog.groupRelation(segment,group,position,native)
            if relation then return relation end
            if pulse then pulse() end
        end
    end
end

function Catalog.sourceRelationCount(partition,pulse)
    local count=0
    for _,segment in ipairs(relationSegments(partition)) do
        if segment.kind or not segment.filter then count=count+segment.limit
        else
            for index=1,segment.limit do
                local _,_,allowed=endpoints(segment.data,index,segment.filter)
                if allowed then count=count+1 end
                if pulse then pulse() end
            end
        end
    end
    return count
end

function Catalog.sourceRelations(partition,pulse,scope)
    local segments=relationSegments(partition)
    local index=0
    local read
    return function()
        while true do
            if read then local value=read();if value then return value end end
            index=index+1
            if not segments[index] then return nil end
            read=segmentReader(scope or partition,segments[index],nil,pulse)
        end
    end
end

function Catalog.relations(catalog,id,pulse)
    local index,read=0
    return function()
        while true do
            if read then local value=read();if value then return value end end
            index=index+1
            local segment=(catalog.relationSources or {})[index]
            if not segment then return nil end
            read=segmentReader(catalog,segment,id,pulse)
            if pulse then pulse() end
        end
    end
end

function Catalog.relationCoverage(catalog,pulse)
    local count,unresolved,missing=0,0,{}
    local function endpoint(from,to,amount)
        count=count+(amount or 1)
        if not Catalog.has(catalog,from) or not Catalog.has(catalog,to) then
            unresolved=unresolved+(amount or 1)
            if not Catalog.has(catalog,from) then missing[from]=true end
            if not Catalog.has(catalog,to) then missing[to]=true end
        end
    end
    for _,segment in ipairs(catalog.relationSources or {}) do
        if not segment.kind then
            for index=1,segment.limit do
                local from,to,allowed=endpoints(segment.data,index,segment.filter)
                if allowed then endpoint(from,to) end
                if pulse then pulse() end
            end
        elseif segment.kind=="native-within" then
            count=count+segment.limit
            local data=nativeLocations(catalog,segment.nativeSourceId,segment.nativeSignature)
            if not data or data.roomCount<segment.limit then unresolved=unresolved+segment.limit end
        else
            local data=segment.groups
            local native=nativeLocations(catalog,data.nativeSourceId,data.nativeSignature)
            local remaining=segment.limit
            for _,group in ipairs(data.groups) do
                local amount=math.min(remaining,group.count)
                if group.targets then
                    for index=1,amount do endpoint(group.from,group.targets[index]);if pulse then pulse() end end
                else
                    count=count+amount
                    if not Catalog.has(catalog,group.from) or not native or NativeLocations.roomTypeCount(native,group.roomType)<amount then
                        unresolved=unresolved+amount
                        if not Catalog.has(catalog,group.from) then missing[group.from]=true end
                    end
                end
                remaining=remaining-amount
                if remaining<=0 then break end
                if pulse then pulse() end
            end
        end
    end
    return count,unresolved,missing
end

local function sortedKeys(value, work)
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key; work() end
    local width, scratch = 1, {}
    while width < #keys do
        for first = 1, #keys, width * 2 do
            local a, b = first, first + width
            local aEnd, bEnd = math.min(first + width - 1, #keys), math.min(first + width * 2 - 1, #keys)
            for target = first, bEnd do
                if a <= aEnd and (b > bEnd or keys[a] < keys[b]) then scratch[target] = keys[a]; a = a + 1
                else scratch[target] = keys[b]; b = b + 1 end
                work()
            end
        end
        keys, scratch, width = scratch, keys, width * 2
    end
    return keys
end

function Catalog.textFits(value, maxBytes, work)
    if #value > maxBytes then return false end
    if not Text.nativeUtf16 or #value * 3 <= maxBytes then return true end
    return Text.toBytes(value, maxBytes, work) ~= nil
end

function Catalog.textValues(entity, maxValues, work, includeAliases)
    local values = {}
    maxValues = maxValues or 256
    local function append(value)
        if #values >= 256 then values.truncated, values.unknown = true, true; return end
        local kind = type(value)
        if kind == "string" or kind == "number" or kind == "boolean" then
            values[#values + 1] = {value = value}
        elseif kind == "table" and value.known ~= false then
            if value.value ~= nil then append(value.value)
            else
                for i = 1, math.min(#value, 256) do append(value[i]) end
                if #value > 256 then values.truncated, values.unknown = true, true end
            end
        end
    end
    append(entity.id); append(entity.name)
    if includeAliases ~= false then append(entity.aliases) end
    local properties = entity.properties or {}
    append(properties.canonicalId); append(properties.itemId)
    if type(properties.displayNames) == "table" then
        for _, value in pairs(properties.displayNames) do
            if work then work() end
            if #values >= maxValues then values.truncated, values.unknown = true, true; break end
            append(value)
        end
    end
    for _, key in ipairs({"contents", "counts", "rememberedContents"}) do
        if type(properties[key]) == "table" then
            for id, value in pairs(properties[key]) do
                if work then work() end
                if #values >= maxValues then
                    values.truncated, values.unknown, values.rememberedTruncated = true, true, true; break
                end
                if type(id) == "string" then append(id) end
                if type(value) == "table" then append(value.name); append(value.id)
                elseif type(value) == "string" then append(value) end
            end
        end
    end
    while #values > maxValues do
        if work then work() end
        table.remove(values); values.truncated, values.unknown = true, true
    end
    return values
end

function Catalog.postingCount(bucket) return bucket.count or #bucket end

function Catalog.postingOrdinal(catalog,bucket,position)
    if bucket.count==nil then return Catalog.indexOf(catalog,bucket[position]) end
    if position>bucket.count then return nil end
    local chunk=bucket[math.floor((position-1)/64)+1]
    local offset=((position-1)%64)*3+1
    local a,b,c=chunk:byte(offset,offset+2)
    return a*65536+b*256+c+1
end

function Catalog.postingId(catalog,bucket,position)
    if bucket.count==nil then return bucket[position] end
    local ordinal=Catalog.postingOrdinal(catalog,bucket,position)
    return ordinal and Catalog.idAt(catalog,ordinal) or nil
end

function Catalog.textGramCount(bucket) return bucket and (#bucket-4)/3 or 0 end

function Catalog.textGramFrequency(bucket)
    if not bucket then return 0 end
    local a,b,c,d=bucket:byte(1,4)
    return ((a*256+b)*256+c)*256+d
end

function Catalog.textGramOrdinal(bucket,position)
    if not bucket or position<1 or position>Catalog.textGramCount(bucket) then return nil end
    local offset=5+(position-1)*3
    local a,b,c=bucket:byte(offset,offset+2)
    return a*65536+b*256+c+1
end

local function appendOrdinal(bucket,ordinal)
    if bucket.last==ordinal then return false end
    local value=ordinal-1
    local packed=string.char(math.floor(value/65536),math.floor(value/256)%256,value%256)
    local chunk=math.floor(bucket.count/64)+1
    bucket[chunk]=(bucket[chunk] or "")..packed
    bucket.count=bucket.count+1;bucket.last=ordinal
    return true
end

local function freezeTextGram(bucket,blockCount,work)
    local count,frequency=bucket.count,bucket.frequency
    if not finite(count) or count<1 or count~=math.floor(count) or count>blockCount then
        JobBoundary.fail("invalid text gram posting count",0)
    end
    if not finite(frequency) or frequency<count or frequency~=math.floor(frequency) or frequency>4294967295 then
        JobBoundary.fail("invalid text gram frequency",0)
    end
    local chunks=math.floor((count-1)/64)+1
    if #bucket~=chunks then JobBoundary.fail("invalid text gram posting chunks",0) end
    for index=1,chunks do
        local chunk=bucket[index]
        if type(chunk)~="string" or #chunk~=math.min(64,count-(index-1)*64)*3 then
            JobBoundary.fail("invalid text gram posting chunk length",0)
        end
        work()
    end
    bucket[1]=string.char(math.floor(frequency/16777216),math.floor(frequency/65536)%256,
        math.floor(frequency/256)%256,frequency%256)..bucket[1]
    return chunks==1 and bucket[1] or table.concat(bucket)
end

function Catalog.newEntity(record)
    return {id = record.id, kind = record.kind, name = record.name, aliases = {}, properties = {},
        claims = {}, relationIds = {}, sourceIds = {}, lineageIds = {},
        _aliasSet = {}, _claimSet = {}, _relationSet = {}, _ranks = {}, _sourceSet = {}, _lineageSet = {}}
end

local classificationFields={category=true,class=true,tags=true,classification=true}

function Catalog.mergeRecord(entity, record, source, limits, coverage, gap, work)
    local sourceId=source.id
    local ranks=source.ranks
    if entity.kind ~= record.kind then gap("strong ID has conflicting entity kinds", sourceId); return end
    if not entity._sourceSet[sourceId] then
        entity.sourceIds[#entity.sourceIds + 1], entity._sourceSet[sourceId] = sourceId, true
    end
    if not entity._lineageSet[source.lineageId] then
        entity.lineageIds[#entity.lineageIds + 1], entity._lineageSet[source.lineageId] = source.lineageId, true
    end
    if not entity._ranks.name or ranks.labels > entity._ranks.name then
        entity.name, entity._ranks.name = record.name, ranks.labels
    end
    if not entity._ranks.definition or ranks.definition > entity._ranks.definition then
        entity.definitionSignature, entity._ranks.definition = record.definitionSignature, ranks.definition
    end
    for key, value in pairs(record.properties) do
        local rankKey = "property:" .. tostring(key)
        local rank=classificationFields[key] and ranks.classifications or ranks.definition
        if not entity._ranks[rankKey] or rank > entity._ranks[rankKey] then
            entity.properties[key], entity._ranks[rankKey] = value, rank
        end
        work()
    end
    if record.point and (not entity._ranks.point or ranks.placement > entity._ranks.point) then
        entity.point, entity.approach, entity._ranks.point = record.point, record.approach, ranks.placement
    end
    for _, alias in ipairs(record.aliases) do
        if not entity._aliasSet[alias] and #entity.aliases < limits.aliases then
            entity.aliases[#entity.aliases + 1], entity._aliasSet[alias] = alias, true
        elseif not entity._aliasSet[alias] then
            coverage.truncatedAliases = coverage.truncatedAliases + 1
        end
        work()
    end
    for _, claim in ipairs(record.claims) do
        local claimKey = claim.sourceId .. "\0" .. claim.id
        if not entity._claimSet[claimKey] and #entity.claims < limits.claims then
            entity.claims[#entity.claims + 1], entity._claimSet[claimKey] = claim, true
        elseif not entity._claimSet[claimKey] then gap("entity claim limit exceeded", sourceId) end
        work()
    end
    for _, id in ipairs(record.relationIds) do
        if not entity._relationSet[id] then entity.relationIds[#entity.relationIds + 1], entity._relationSet[id] = id, true end
        work()
    end
end

function Catalog.finishEntity(entity)
    entity.independentLineageCount = #entity.lineageIds
    entity._aliasSet, entity._claimSet, entity._relationSet, entity._ranks = nil, nil, nil, nil
    entity._sourceSet, entity._lineageSet = nil, nil
end

function Catalog.buildJob(partitions, previous, options)
    local metadataMiB = 96
    if type(options) == "table" and options.metadataMiB ~= nil then metadataMiB = options.metadataMiB end
    local limits = {}
    local scaled = {entities=true, records=true, relations=true, postings=true, points=true, textPostings=true}
    for name, value in pairs(LIMITS) do
        limits[name] = scaled[name] and finite(metadataMiB) and math.max(1, math.floor(value * math.min(1, metadataMiB / 96))) or value
    end
    if type(options) == "table" and options.textBytes ~= nil then limits.textBytes = options.textBytes end
    local cancelled, done, result, failure, progress = false, false, nil, nil, 0
    local frameLimit
    local job = {key = "catalog", priority = 3, signature = "catalog-pending"}
    local thread = JobBoundary.create(function()
        if options ~= nil and type(options) ~= "table" then JobBoundary.fail("catalog options must be a table", 0) end
        if not finite(metadataMiB) or metadataMiB < 32 or metadataMiB > 128 then
            JobBoundary.fail("metadata budget must be between 32 and 128 MiB", 0)
        end
        if not finite(limits.textBytes) or limits.textBytes ~= math.floor(limits.textBytes)
            or limits.textBytes < 128 or limits.textBytes > 16384 then
            JobBoundary.fail("text byte limit must be an integer between 128 and 16384", 0)
        end
        arraySize(partitions, "catalog partitions")
        local ticks = 0
        local function work()
            ticks=ticks+1
            if ticks%32==0 and (ticks>=256 or frameLimit and frameLimit.clock()>=frameLimit.deadline) then
                ticks=0;coroutine.yield()
            end
        end
        local byteAllowance=options and options.byteAllowance or math.floor(metadataMiB*1048576)
        if not finite(byteAllowance) or byteAllowance<4096 or byteAllowance>math.floor(metadataMiB*1048576) then
            JobBoundary.fail("internal catalog byte allowance is outside the metadata budget",0)
        end
        local strings={}
        local resources={model="retained-metadata-v1",representation="owned-record-sources-and-packed-relations-v3",
            accounting="96 per table, 48 per entry or string header, 2 per string unit, 16 per scalar; immutable source records are published directly, packed relation data is retained once, and collisions and indexes are charged separately",
            metadataMiB=metadataMiB,budgetBytes=math.floor(byteAllowance),accountedBytes=4096,
            components={structure=4096,sources=0,records=0,relations=0,indexes=0},exhausted=false,
            excludes="caller-owned input partitions, previous snapshots, transient work, allocator overhead, and JVM heap"}
        resources.indexReserveBytes=math.floor(resources.budgetBytes/6)
        resources.admissionBudgetBytes=resources.budgetBytes-resources.indexReserveBytes
        local seenTables,seenStrings={},{}
        local function cost(value,localTables,localStrings)
            local kind=type(value)
            if kind=="string" then
                if seenStrings[value] or localStrings[value] then return 0 end
                localStrings[value]=true
                return 48+#value*2
            end
            if kind~="table" or value==Json.null then return 16 end
            if seenTables[value] or localTables[value] then return 0 end
            localTables[value]=true
            local bytes=96
            for key,item in pairs(value) do bytes=bytes+48+cost(key,localTables,localStrings)+cost(item,localTables,localStrings);work() end
            return bytes
        end
        local function reserve(component,bytes)
            local capacity=component=="indexes" and resources.budgetBytes or resources.admissionBudgetBytes
            if resources.accountedBytes+bytes>capacity then resources.exhausted=true;return false end
            resources.accountedBytes=resources.accountedBytes+bytes
            resources.components[component]=resources.components[component]+bytes
            return true
        end
        local function retain(component,value,entry)
            local tables,texts={},{}
            local bytes=(entry or 0)+cost(value,tables,texts)
            if not reserve(component,bytes) then return false end
            for key in pairs(tables) do seenTables[key]=true;work() end
            for key in pairs(texts) do seenStrings[key]=true;work() end
            return true
        end
        local configuration=assert(Json.encode({metadataMiB=metadataMiB,limits=limits,byteAllowance=resources.budgetBytes,
            indexReserveBytes=resources.indexReserveBytes,textEncoding="ordinal24-chunks64",textGramEncoding="frequency32-ordinal24-v1",
            membershipEncoding="linkrefs-v2",representation=resources.representation}))
        resources.configuration=configuration
        local coverage={partial=false,gaps={},rejectedSources={},changedPartitions=0,reusedPartitions=0,
            unresolvedRelations=0,droppedEntities=0,droppedRelations=0,truncatedAliases=0,
            limits=limits,performance="unmeasured"}
        local function gap(reason,sourceId)
            coverage.partial=true
            if #coverage.gaps<256 then coverage.gaps[#coverage.gaps+1]={reason=intern(reason,strings),sourceId=sourceId} end
        end
        local staged,sourceIds,signatures,stagedRecords,stagedRelations={},{},{},0,0
        local ordered={}
        local function private(partition)
            return type(partition)=="table" and type(partition.manifest)=="table" and partition.manifest.sourceClass=="private"
        end
        for pass=1,2 do
            for _,partition in ipairs(partitions) do
                if private(partition)==(pass==1) then ordered[#ordered+1]=partition end
                work()
            end
        end
        for i,partition in ipairs(ordered) do
            if i>limits.sources then gap("source limit exceeded");break end
            local sourceId=intern(partition.sourceId,strings)
            if not identifier(sourceId) then JobBoundary.fail("invalid partition source ID",0) end
            if staged[sourceId] then JobBoundary.fail("duplicate partition source ID",0) end
            local signature,err=partitionSignature(partition)
            if not signature then JobBoundary.fail(err,0) end
            signature=intern(signature,strings)
            local manifest=copy(partition.manifest or {},work,strings)
            local lineage=intern(manifest.lineageId or sourceId,strings)
            if not identifier(lineage) then JobBoundary.fail("invalid source lineage ID",0) end
            sourceIds[#sourceIds+1]=sourceId;signatures[sourceId]=signature
            local old=previous and previous.resources and previous.resources.representation==resources.representation
                and previous._partitions and previous._partitions[sourceId]
            if old and old.complete and old.signature==signature and stagedRecords+Catalog.sourceRecordCount(old)<=limits.records
                and stagedRelations+old.relationCount<=limits.relations and finite(old.accountedBytes)
                and reserve("records",old.accountedBytes) then
                staged[sourceId]=old
                stagedRecords=stagedRecords+Catalog.sourceRecordCount(old);stagedRelations=stagedRelations+old.relationCount
                coverage.reusedPartitions=coverage.reusedPartitions+1
            else
                coverage.changedPartitions=coverage.changedPartitions+1
                seenTables,seenStrings={},{}
                local sourceStart=resources.accountedBytes
                local recordSignature=partition.recordSignature and sourceId..":"..lineage..":"..partition.recordSignature
                local dataSignature=partition.relationDataSignature and sourceId..":"..lineage..":"..partition.relationDataSignature
                local source={id=sourceId,lineageId=lineage,manifest=manifest,signature=signature,records={},relationSegments={},
                    coverage=copy(partition.coverage or {},work,strings),complete=true,recordsComplete=true,relationCount=0,
                    recordSignature=recordSignature,dataSignature=dataSignature,recordBytes=0,dataBytes=0,extraRelationBytes=0,
                    accountedBytes=0,ownedRelationData=false,disabled=false,
                    ranks={definition=sourceRank(manifest,"definition"),labels=sourceRank(manifest,"labels"),placement=sourceRank(manifest,"placement"),classifications=sourceRank(manifest,"classifications")},
                    entitySourceIds={sourceId},entityLineageIds={lineage}}
                if source.coverage.partial==nil then source.coverage.partial=false end
                if not retain("sources",source,64) then gap("metadata accounting budget reached",sourceId);break end
                local sourceHeaderBytes=resources.accountedBytes-sourceStart
                if manifest.enabled==false or manifest.applicability=="incompatible" then
                    source.disabled=true
                    if manifest.applicability=="incompatible" then gap("source is incompatible",sourceId) end
                else
                    arraySize(partition.records or {},"partition records",work)
                    arraySize(partition.relations or {},"partition relations",work)
                    local reusable=old and recordSignature and old.recordSignature==recordSignature and old.recordsComplete
                        and #old.records==#(partition.records or {}) and #old.records<=limits.entities
                        and stagedRecords+Catalog.sourceRecordCount(old)<=limits.records and finite(old.recordBytes)
                    if reusable and reserve("records",old.recordBytes) then
                        source.records=old.records;source.recordBytes=old.recordBytes;source.recordById=old.recordById
                        stagedRecords=stagedRecords+#old.records
                    else
                        seenTables,seenStrings={},{}
                        local recordStart=resources.accountedBytes
                        if not reserve("records",96) then source.complete=false;source.recordsComplete=false end
                        local recordIndex={}
                        if not retain("records",recordIndex,80) then source.complete=false;source.recordsComplete=false end
                        source.recordById=recordIndex
                        for n,raw in ipairs(partition.records or {}) do
                            if not source.recordsComplete or n>limits.entities or stagedRecords>=limits.records then
                                source.complete=false;source.recordsComplete=false;source.coverage.partial=true
                                gap("source or global contribution limit exceeded",sourceId);break
                            end
                            local record
                            if old and old.lineageId==lineage and old.records[n]==raw then record=raw
                            else record=normalizeRecord(raw,source,n,work,limits,strings) end
                            local existing=recordIndex[record.id]
                            local ownership=not existing and 64 or type(existing)=="table" and 80 or 240
                            if not retain("records",record,64+ownership) then
                                source.complete=false;source.recordsComplete=false;source.coverage.partial=true
                                gap("metadata accounting budget reached",sourceId);break
                            end
                            local index=#source.records+1
                            source.records[index]=record;stagedRecords=stagedRecords+1
                            if not existing then recordIndex[record.id]=index
                            elseif type(existing)=="table" then existing[#existing+1]=index
                            else recordIndex[record.id]={existing,index} end
                            work()
                        end
                        source.recordBytes=resources.accountedBytes-recordStart
                    end
                    if partition.recordSource then
                        local spec=partition.recordSource
                        if not ownedRecordSource(spec) then JobBoundary.fail("Unvalidated record source",0) end
                        if spec.ownerId and (spec.ownerId~=source.id or spec.ownerLineage~=source.lineageId) then JobBoundary.fail("Owned record source lineage mismatch",0) end
                        if stagedRecords+spec.count>limits.records then JobBoundary.fail("Owned records exceed the contribution limit",0) end
                        seenTables,seenStrings={},{}
                        local ownedStart=resources.accountedBytes
                        if not retain("records",spec,64) then JobBoundary.fail("Owned record source exceeds the retained metadata budget",0) end
                        source.recordSource=spec;source.readerCache={values={},count=0}
                        source.recordBytes=source.recordBytes+resources.accountedBytes-ownedStart
                        stagedRecords=stagedRecords+spec.count
                    end
                    if source.recordSource and source.recordSource.nativeLocations then
                        local data=source.recordSource.nativeLocations
                        local count=math.min(data.roomCount,limits.relations-stagedRelations)
                        local segment={kind="native-within",nativeSourceId=source.id,nativeSignature=data.signature,limit=count,
                            sourceId=source.id,lineageId=data.mapId}
                        local start=resources.accountedBytes
                        if not retain("relations",segment,64) then JobBoundary.fail("Native membership metadata exceeds the retained budget",0) end
                        source.relationSegments[#source.relationSegments+1]=segment;source.relationCount=source.relationCount+count
                        source.extraRelationBytes=source.extraRelationBytes+resources.accountedBytes-start;stagedRelations=stagedRelations+count
                        if count<data.roomCount then source.complete=false;source.coverage.partial=true;gap("global relation contribution limit exceeded",sourceId) end
                    end
                    if partition.relationGroups then
                        local groups=partition.relationGroups
                        if groups._relationGroupTag~=relationGroupTag then JobBoundary.fail("Unvalidated relation groups",0) end
                        local count=math.min(groups.count,limits.relations-stagedRelations)
                        local segment={kind="room-groups",groups=groups,limit=count,sourceId=source.id,lineageId=source.lineageId}
                        local start=resources.accountedBytes
                        if not retain("relations",segment,64) then JobBoundary.fail("Room binding metadata exceeds the retained budget",0) end
                        source.relationSegments[#source.relationSegments+1]=segment;source.relationCount=source.relationCount+count
                        source.extraRelationBytes=source.extraRelationBytes+resources.accountedBytes-start;stagedRelations=stagedRelations+count
                        if count<groups.count then source.complete=false;source.coverage.partial=true;gap("global relation contribution limit exceeded",sourceId) end
                    end
                    local relationStores=partition.relationStores or (partition.relationData and {partition.relationData}) or {}
                    for dataIndex,data in ipairs(relationStores) do
                        if partition.relationStores and not Data.isOwned(data) then JobBoundary.fail("Unvalidated owned relation store",0) end
                        if type(data)~="table" or data.version~=1 or not finite(data.count) or data.count<0 or data.count%1~=0
                            or data.count>400000 then JobBoundary.fail("invalid compact source relations",0) end
                        seenTables,seenStrings={},{}
                        local owned
                        if #relationStores==1 and old and dataSignature and old.dataSignature==dataSignature and old.ownedRelationData
                            and finite(old.dataBytes) and reserve("relations",old.dataBytes) then
                            owned=old.ownedRelationData;source.dataBytes=old.dataBytes;seenTables[owned]=true
                        else
                            owned=Data.isOwned(data) and data or copyData(data,work,1,{}, {count=0,strings=strings,limit=4000000})
                            local dataStart=resources.accountedBytes
                            if retain("relations",owned) then source.dataBytes=source.dataBytes+resources.accountedBytes-dataStart
                            else owned=nil end
                        end
                        if owned then
                            if #relationStores==1 then source.ownedRelationData=owned end
                            local filter=partition.relationFilter and copyData(partition.relationFilter,work,1,{}, {count=0,strings=strings,limit=4000000})
                            local segment={data=owned,filter=filter,limit=math.min(data.count,limits.relations-stagedRelations)}
                            if segment.limit<data.count then source.complete=false;source.coverage.partial=true;gap("global relation contribution limit exceeded",sourceId) end
                            local segmentStart=resources.accountedBytes
                            if retain("relations",segment,64) then
                                source.relationSegments[#source.relationSegments+1]=segment
                                source.relationCount=source.relationCount+segment.limit;stagedRelations=stagedRelations+segment.limit
                            else source.complete=false;source.coverage.partial=true;gap("metadata accounting budget reached",sourceId) end
                            source.extraRelationBytes=source.extraRelationBytes+resources.accountedBytes-segmentStart
                        else source.complete=false;source.coverage.partial=true;gap("metadata accounting budget reached",sourceId) end
                    end
                    local builder
                    for n,raw in ipairs(partition.relations or {}) do
                        if stagedRelations>=limits.relations then
                            source.complete=false;source.coverage.partial=true;gap("global relation contribution limit exceeded",sourceId);break
                        end
                        builder=builder or Data.builder(work)
                        builder.add(normalizeRelation(raw,source,n,work,strings))
                        stagedRelations=stagedRelations+1
                    end
                    if builder then
                        seenTables,seenStrings={},{}
                        local extraStart=resources.accountedBytes
                        local segment={data=builder.store,limit=builder.store.count}
                        if retain("relations",segment,64) then
                            source.relationSegments[#source.relationSegments+1]=segment
                            source.relationCount=source.relationCount+segment.limit
                        else
                            stagedRelations=stagedRelations-segment.limit
                            source.complete=false;source.coverage.partial=true;gap("metadata accounting budget reached",sourceId)
                        end
                        source.extraRelationBytes=source.extraRelationBytes+resources.accountedBytes-extraStart
                    end
                end
                if old and source.records==old.records and old.recordById then source.recordById=old.recordById
                elseif not source.recordById then
                    local recordIndex={}
                    for index,record in ipairs(source.records) do
                        local existing=recordIndex[record.id]
                        if not existing then recordIndex[record.id]=index
                        elseif type(existing)=="table" then existing[#existing+1]=index
                        else recordIndex[record.id]={existing,index} end
                        seenStrings[record.id]=true;work()
                    end
                    local indexStart=resources.accountedBytes
                    if not retain("records",recordIndex,80) then JobBoundary.fail("Record ownership index exceeds the retained budget",0) end
                    source.recordById=recordIndex;source.recordBytes=source.recordBytes+resources.accountedBytes-indexStart
                end
                source.accountedBytes=sourceHeaderBytes+source.recordBytes+source.dataBytes+source.extraRelationBytes
                staged[sourceId]=source
            end
            progress=0.3*i/math.max(1,#partitions);work()
        end
        sourceIds=sortedKeys(staged,work);ordered={}
        for pass=1,2 do
            for _,id in ipairs(sourceIds) do if private(staged[id])==(pass==1) then ordered[#ordered+1]=id end;work() end
        end
        sourceIds=ordered
        local sigParts={}
        for _,id in ipairs(sourceIds) do sigParts[#sigParts+1]=id.."="..signatures[id];work() end
        local signatureText=table.concat(sigParts,"\n")
        local signature=intern("catalog:3:"..#signatureText..":"..Json.checksum(signatureText..configuration),strings)
        job.signature=signature
        if previous and previous.signature==signature and not previous.coverage.textIndexing then result=previous;return true end
        local out={revision=(previous and previous.revision or 0)+1,signature=signature,indexSignature=signature..":indexed",entitiesById={},recordSources={},sourceOwners={},idSource=RecordIds.array({}),foldedIds={},idAliases={},identityMaxBytes=0,
            postings={facets={},text={grams={{},{},{}},fallbackIds={},complete=true,chunkSize=64,maxValues=limits.textValues,maxBytes=limits.textBytes}},
            spatial={cellSize=128,cells={},pointsById={},maps={},floors={}},relationSources={},missingEndpoints={},
            coverage=coverage,resources=resources,sources={},_partitions=staged,_sourceOrder=sourceIds}
        local entityCount,relationCount,postingCount,pointCount=0,0,0,0
        local merged={}
        local plainCount=0
        local ownedIds={}
        local function compactOwner(id)
            for _,owner in ipairs(out.recordSources) do
                if owner.recordSource.indexOf(id,work) then return owner end
                work()
            end
        end
        local function merge(record,source)
            local entity=out.entitiesById[record.id]
            local owner
            if not entity then
                owner=compactOwner(record.id)
                if owner then entity=Catalog.resolve(out,record.id,work) end
            end
            if not entity then
                if plainCount>=limits.entities then coverage.droppedEntities=coverage.droppedEntities+1;return end
                plainCount=plainCount+1;out.entitiesById[record.id]=record
            else
                if not merged[record.id] then
                    owner=owner or staged[entity.sourceIds[1]]
                    local combined=Catalog.newEntity(entity)
                    Catalog.mergeRecord(combined,entity,owner,limits,coverage,gap,work)
                    entity=combined;out.entitiesById[record.id]=entity;merged[record.id]=true
                end
                Catalog.mergeRecord(entity,record,source,limits,coverage,gap,work)
            end
        end
        for sourceIndex,sourceId in ipairs(sourceIds) do
            local source=staged[sourceId]
            out.sources[sourceId]={id=sourceId,lineageId=source.lineageId,manifest=source.manifest,signature=source.signature,
                disabled=source.disabled,coverage=source.coverage}
            if source.coverage.partial or source.coverage.state=="partial" or source.coverage.state=="unavailable"
                or source.coverage.state=="unsupported" then gap("source reports incomplete coverage",sourceId) end
            for domain,state in pairs(source.coverage) do
                if type(state)=="table" and (state.state=="unavailable" or state.state=="partial" or state.state=="unsupported") then
                    gap(tostring(domain)..": "..tostring(state.reason or state.state),sourceId)
                end
                work()
            end
            if source.recordSource then
                local spec=source.recordSource
                local duplicates={}
                if #out.recordSources==0 then
                    for id in pairs(out.entitiesById) do if spec.indexOf(id,work) then duplicates[id]=true end;work() end
                else
                    for index=1,spec.count do
                        local id=spec.idAt(index)
                        if out.entitiesById[id] or compactOwner(id) then duplicates[id]=true end
                        work()
                    end
                end
                local duplicateCount=0
                for id in pairs(duplicates) do
                    local record=spec.resolve(id,source,work)
                    if not spec.normalized then record=normalizeRecord(record,source,spec.indexOf(id),work,limits,strings) end
                    merge(record,source);duplicateCount=duplicateCount+1;work()
                end
                local ids=RecordIds.source(spec)
                if duplicateCount>0 then
                    local selected=RecordIds.builder(ids,work)
                    for index=1,spec.count do if not duplicates[spec.idAt(index)] then selected.add(index) end;work() end
                    ids=selected.finish()
                end
                ownedIds[#ownedIds+1]=ids
                out.recordSources[#out.recordSources+1]=source;out.sourceOwners[spec]=source
            end
            for _,record in ipairs(source.records) do merge(record,source);work() end
            for _,segment in ipairs(source.relationSegments) do out.relationSources[#out.relationSources+1]=segment;work() end
            progress=0.3+0.3*sourceIndex/math.max(1,#sourceIds)
        end
        for id in pairs(merged) do
            if not retain("records",out.entitiesById[id],80) then JobBoundary.fail("merged catalog exceeds the retained metadata budget",0) end
            work()
        end
        if coverage.droppedEntities>0 then gap("global entity limit exceeded") end
        if coverage.truncatedAliases>0 then gap("merged entity alias limit exceeded") end
        local ordinaryIds,positions={},{}
        for _,id in ipairs(sortedKeys(out.entitiesById,work)) do
            if not compactOwner(id) then ordinaryIds[#ordinaryIds+1]=id;positions[id]=#ordinaryIds end
            work()
        end
        ownedIds[#ownedIds+1]=RecordIds.array(ordinaryIds,positions)
        out.idSource=RecordIds.concat(ownedIds)
        entityCount=out.idSource.count
        out.postings.text.idSource=out.idSource;out.postings.text.offset=0
        local linkBuilder=Links.builder(out.idSource,work,resources.indexReserveBytes,previous and previous.locationLinks)
        for _,segment in ipairs(out.relationSources) do
            if (segment.kind=="plain" or not segment.kind) and linkBuilder.segment(segment) then
                for index=1,segment.limit do
                    local from,to,allowed,kind,claimId,applicability
                    if segment.kind=="plain" then
                        local value=segment.records[index]
                        from,to,kind,allowed=value.from,value.to,value.kind,true
                    else
                        from,to,allowed=endpoints(segment.data,index,segment.filter)
                        if allowed then
                            kind=Data.scalar(segment.data,index,"kind",work)
                            local reference=Data.field(segment.data,Data.root(segment.data,index),"claim",work)
                            if reference then
                                claimId=Data.field(segment.data,reference,"id",work)
                                if type(Data.scalarValue(segment.data,claimId))~="string" then claimId=1 end
                                applicability=Data.field(segment.data,reference,"applicability",work)
                            else claimId=0 end
                        end
                    end
                    if allowed then linkBuilder.relation(segment,index,from,to,kind,claimId,applicability) end
                    work()
                end
            end
        end
        local linkedPlain={}
        for id,entity in pairs(out.entitiesById) do
            linkBuilder.record(entity,Catalog.indexOf(out,id));linkedPlain[id]=true;work()
        end
        local postingBudgetPartial, pointBudgetPartial = false, false
        local currentOrdinal=0
        local function post(index,value,id)
            if value==nil or value==Json.null then return end
            value=intern(tostring(value):lower(),strings)
            if postingCount>=limits.postings then return end
            local bucket=index[value]
            if bucket and bucket.last==currentOrdinal then return end
            local newChunk=not bucket or bucket.count%64==0
            if not reserve("indexes",6+(newChunk and 128 or 0)+(bucket and 0 or 320+#value*2)) then postingBudgetPartial=true;return end
            if not bucket then bucket={count=0};index[value]=bucket end
            if appendOrdinal(bucket,currentOrdinal) then postingCount=postingCount+1 end
        end
        local function facet(name, value, id)
            local index = out.postings.facets[name] or {}
            out.postings.facets[name] = index
            if type(value) == "table" and value ~= Json.null then
                for _, item in ipairs(value) do post(index, item, id); work() end
            else post(index, value, id) end
        end
        local blocks={encoding="blocks-v1",blocks={},fallbackIds={},complete=true,maxValues=limits.textValues,maxBytes=limits.textBytes}
        out.postings.text=blocks
        local blockParts,blockStarts,blockOrdinals,blockBytes={},{},{},0
        local function flushBlock()
            if #blockParts==0 then return end
            local text,starts,ordinals=table.concat(blockParts),table.concat(blockStarts),table.concat(blockOrdinals)
            local bytes=768+2*(#text+#starts+#ordinals)
            if reserve("indexes",bytes) then blocks.blocks[#blocks.blocks+1]={text=text,starts=starts,ordinals=ordinals}
            else blocks.complete=false end
            blockParts,blockStarts,blockOrdinals,blockBytes={},{},{},0
            work()
        end
        local function indexBlock(entity,ordinal)
            if not blocks.complete then return end
            local values=Catalog.textValues(entity,limits.textValues,work)
            local fallback=values.unknown or false
            for _,entry in ipairs(values) do
                if type(entry.value)=="string" then
                    local value=Text.toBytes(entry.value,limits.textBytes,work)
                    if not value then fallback=true
                    else
                        value=lower(value)
                        if blockBytes+#value+1>16384 then flushBlock() end
                        if blocks.complete then
                            blockStarts[#blockStarts+1]=Data.ordinal(blockBytes+1)
                            blockOrdinals[#blockOrdinals+1]=Data.ordinal(ordinal)
                            blockParts[#blockParts+1]=value;blockParts[#blockParts+1]="\0"
                            blockBytes=blockBytes+#value+1
                        end
                    end
                end
                work()
            end
            if fallback then
                if reserve("indexes",64) then blocks.fallbackIds[#blocks.fallbackIds+1]=entity.id
                else blocks.complete=false end
            end
        end
        local textPostingCount=0
        local function identity(map,key,id)
            local value=map[key]
            if not value then map[key]=id
            elseif type(value)=="string" then if value~=id then map[key]={value,id} end
            else value[#value+1]=id end
        end
        for index=1,Catalog.count(out) do
            local entity,recordOwner=Catalog.recordAt(out,index,work)
            local id=entity.id
            local spec,ordinal=RecordIds.locate(out.idSource,index)
            while spec and spec.parts do
                local selected
                for _,part in ipairs(spec.parts) do
                    if ordinal<=part.count then selected=part;break end
                    ordinal=ordinal-part.count
                end
                spec=selected
            end
            if not linkedPlain[id] and (not spec or spec.kind~="native-locations") then linkBuilder.record(entity,index) end
            currentOrdinal=index
            if entity.kind == "remembered_item" and type(entity.properties.itemId) == "string" then
                local definition = Catalog.resolve(out,"item:"..entity.properties.itemId,work)
                if definition then
                    if not merged[id] then
                        local owner=staged[entity.sourceIds[1]]
                        local combined=Catalog.newEntity(entity)
                        Catalog.mergeRecord(combined,entity,owner,limits,coverage,gap,work)
                        entity=combined;out.entitiesById[id]=entity;merged[id]=true
                    end
                    entity.name = definition.name
                    for _, alias in ipairs(definition.aliases) do
                        if not entity._aliasSet[alias] and #entity.aliases < limits.aliases then
                            entity.aliases[#entity.aliases + 1], entity._aliasSet[alias] = alias, true
                        end
                        work()
                    end
                end
            end
            out.identityMaxBytes=math.max(out.identityMaxBytes,#id*3)
            local foldedId=lower(id)
            if foldedId~=id then identity(out.foldedIds,foldedId,id) end
            if entity.kind=="remembered_item" and type(entity.properties.itemId)=="string" then
                local alias=entity.properties.itemId
                if alias:sub(1,5)~="item:" then alias="item:"..alias end
                out.identityMaxBytes=math.max(out.identityMaxBytes,#alias*3)
                identity(out.idAliases,lower(alias),id)
            end
            indexBlock(entity,index-1)
            facet("kind", entity.kind, id)
            facet("category", entity.properties.category, id)
            facet("tags", entity.properties.tags, id)
            facet("mod", entity.properties.mod, id)
            facet("region", entity.properties.region, id)
            if type(entity.properties.memory) == "table" then facet("memory.state", entity.properties.memory.state, id) end
            facet("floor", entity.properties.floor, id)
            facet("map", entity.properties.map, id)
            for _, sourceId in ipairs(entity.sourceIds) do facet("source", sourceId, id); work() end
            local pointSeen, points = {}, {}
            local function addPoint(p)
                if not p or pointCount >= limits.points then return end
                local pkey = p.mapId .. "|" .. p.z .. "|" .. p.x .. "|" .. p.y
                if pointSeen[pkey] then return end
                local key=p.mapId.."|"..p.z.."|"..math.floor(p.x/128).."|"..math.floor(p.y/128)
                local bucket=out.spatial.cells[key]
                local newChunk=not bucket or bucket.count%64==0
                if not reserve("indexes",6+(newChunk and 128 or 0)+(bucket and 0 or 320+#key*2)) then pointBudgetPartial=true;return end
                pointSeen[pkey]=true;points[#points+1]=p;pointCount=pointCount+1
                if not bucket then bucket={count=0};out.spatial.cells[key]=bucket end
                appendOrdinal(bucket,index)
                out.spatial.maps[p.mapId], out.spatial.floors[p.z] = true, true
                facet("floor", p.z, id); facet("map", p.mapId, id)
            end
            addPoint(entity.point)
            for _, claim in ipairs(entity.claims) do
                facet("evidence", claim.evidence, id)
                facet("applicability", claim.applicability, id)
                if claim.applicability ~= "incompatible" then addPoint(claim.point) end
                work()
            end
            if #points>0 and (not recordOwner or not recordOwner.recordSource.pointAt) then
                if reserve("indexes",176+64*#points) then out.spatial.pointsById[id]=points else pointBudgetPartial=true end
            end
            Catalog.finishEntity(entity)
            if merged[id] and not retain("indexes",entity) then JobBoundary.fail("materialized entity exceeds the retained metadata budget",0) end
            progress = 0.6 + 0.15 * index / math.max(1, Catalog.count(out))
            work()
        end
        local linkIndex=linkBuilder.finish();linkBuilder=nil
        if linkIndex and retain("indexes",linkIndex.payload,1024+48*#linkIndex.payload.relations) then out.locationLinks=linkIndex end
        relationCount,coverage.unresolvedRelations,out.missingEndpoints=Catalog.relationCoverage(out,work)
        if coverage.unresolvedRelations > 0 then gap("unresolved relation endpoints") end
        if postingCount >= limits.postings then gap("posting limit reached") end
        if pointCount >= limits.points then gap("spatial point limit reached") end
        coverage.entityCount, coverage.relationCount, coverage.postingCount, coverage.pointCount = entityCount, relationCount, postingCount, pointCount
        coverage.textPostingCount, coverage.textFallbackCount = textPostingCount, #out.postings.text.fallbackIds
        if resources.exhausted then gap("metadata accounting budget reached") end
        out.postings.partial = postingBudgetPartial or postingCount >= limits.postings
        out.spatial.partial = pointBudgetPartial or pointCount >= limits.points
        flushBlock()
        if options and options.progressive then
            local savedTables,savedStrings=seenTables,seenStrings
            seenTables,seenStrings={},{}
            local retained=4096+cost(out,{}, {})
            seenTables,seenStrings=savedTables,savedStrings
            if retained>resources.budgetBytes then JobBoundary.fail("readable catalog structure exceeds the retained metadata budget",0) end
            if retained>resources.accountedBytes then
                resources.components.structure=resources.components.structure+retained-resources.accountedBytes
                resources.accountedBytes=retained
            end
            local readable={}
            for key,value in pairs(out) do readable[key]=value;work() end
            readable.indexSignature=out.signature..":readable"
            readable.postings={facets=out.postings.facets,partial=out.postings.partial,text=blocks}
            readable.coverage=copy(out.coverage,work)
            readable.coverage.textIndexing=true
            readable.coverage.textFallbackCount=#blocks.fallbackIds
            readable.resources=copy(resources,work)
            coroutine.yield({catalog=readable})
        end
        local text={encoding=blocks.encoding,blocks=blocks.blocks,fallbackIds=blocks.fallbackIds,complete=blocks.complete,
            maxValues=blocks.maxValues,maxBytes=blocks.maxBytes,gramBlocks={{},{},{}},fallbackBlocks={}}
        out.postings.text=text
        for index,block in ipairs(blocks.blocks) do
            local seen={{},{},{}}
            local incomplete=false
            local gramCount=0
            for at=1,#block.text do
                for width=1,math.min(3,#block.text-at+1) do
                    local gram=block.text:sub(at,at+width-1)
                    local existing=text.gramBlocks[width][gram]
                    if seen[width][gram] then existing.frequency=(existing.frequency or 0)+1
                    elseif not gram:find("\0",1,true) then
                        local bucket=existing
                        local nextCount=bucket and bucket.count or 0
                        local newChunk=nextCount%64==0
                        local bytes=6+(newChunk and 128 or 0)+(bucket and 0 or 320+#gram*2)
                        if gramCount>=limits.textGrams or textPostingCount>=limits.textPostings or not reserve("indexes",bytes) then incomplete=true;break end
                        if not bucket then bucket={count=0};text.gramBlocks[width][gram]=bucket end
                        bucket.frequency=(bucket.frequency or 0)+1
                        appendOrdinal(bucket,index);textPostingCount=textPostingCount+1;gramCount=gramCount+1;seen[width][gram]=true
                    end
                    work()
                end
                if incomplete then break end
            end
            if incomplete then text.fallbackBlocks[#text.fallbackBlocks+1]=index end
            progress=0.75+0.2*index/math.max(1,#blocks.blocks);work()
        end
        for width=1,3 do
            local directory=text.gramBlocks[width]
            for gram,bucket in pairs(directory) do
                directory[gram]=freezeTextGram(bucket,#blocks.blocks,work)
                bucket=nil
                work()
            end
        end
        coverage.textBlockCount=#blocks.blocks;coverage.textFallbackBlocks=#text.fallbackBlocks
        coverage.textPostingCount,coverage.textFallbackCount=textPostingCount,#out.postings.text.fallbackIds
        if resources.exhausted then gap("metadata accounting budget reached") end
        local savedTables,savedStrings=seenTables,seenStrings
        seenTables,seenStrings={},{}
        local retained=4096+cost(out,{}, {})
        seenTables,seenStrings=savedTables,savedStrings
        if retained>resources.budgetBytes then JobBoundary.fail("catalog retained graph exceeds the metadata budget",0) end
        if retained>resources.accountedBytes then
            resources.components.structure=resources.components.structure+retained-resources.accountedBytes
            resources.accountedBytes=retained
        end
        result=out
        return true
    end)
    job.cancel = function() cancelled=true;thread=nil;frameLimit=nil end
    job.step = function(maxOps, frameBudget)
        if cancelled then return {done = true, progress = progress, error = "cancelled"} end
        frameLimit=frameBudget
        local publication
        if not done then
            local ops = math.max(1, math.min(100000, math.floor(tonumber(maxOps) or 128)))
            for _ = 1, ops do
                local ok, value = JobBoundary.resume(thread)
                if not ok then done, failure = true, tostring(value); break end
                if coroutine.status(thread) == "dead" then done, progress = true, 1; break end
                if type(value)=="table" and value.catalog then publication=value.catalog;break end
                if frameBudget and frameBudget.clock() >= frameBudget.deadline then break end
            end
        end
        if done then thread=nil end
        frameLimit=nil
        return {done = done, progress = progress, result = publication or result, error = failure}
    end
    return job
end

function Catalog.explicitRecords(catalog,pulse)
    local ids,seen={},{}
    local function append(id)
        if not seen[id] then seen[id]=true;ids[#ids+1]=id end
        if pulse then pulse() end
    end
    for id in pairs(catalog.entitiesById or {}) do append(id) end
    for _,layer in ipairs(catalog.entityLayers or {}) do for id in pairs(layer) do append(id) end end
    local function source(spec)
        if spec.kind=="native-locations" then return end
        if spec.parts then for _,part in ipairs(spec.parts) do source(part) end
        else for index=1,spec.count do append(spec.idAt(index)) end end
    end
    for _,owner in ipairs(catalog.recordSources or {}) do source(owner.recordSource) end
    local index=0
    return function()
        index=index+1
        local id=ids[index]
        return id and Catalog.resolve(catalog,id,pulse) or nil
    end
end

function Catalog.matchingIds(catalog,value,pulse)
    local folded=lower(value)
    local ids,seen={},{ }
    local function add(id)
        if type(id)=="table" then for _,entry in ipairs(id) do add(entry) end
        elseif id and not seen[id] then seen[id]=true;ids[#ids+1]=id end
        if pulse then pulse() end
    end
    if Catalog.has(catalog,folded) then add(folded) end
    if value~=folded and Catalog.has(catalog,value) then add(value) end
    for _,layer in ipairs(catalog.identityLayers or {catalog}) do
        add(layer.foldedIds and layer.foldedIds[folded]);add(layer.idAliases and layer.idAliases[folded])
    end
    if not catalog.identityLayers and not catalog.foldedIds then
        for index=1,Catalog.count(catalog) do
            local id=Catalog.idAt(catalog,index)
            if lower(id)==folded then add(id) end
            if pulse then pulse() end
        end
    end
    return ids
end

function Catalog.project(catalog)
    if catalog.detailProjection then return catalog end
    return {detailProjection=true,signature=catalog.signature,revision=catalog.revision,idSource=catalog.idSource,
        entitiesById=catalog.entitiesById,entityLayers=catalog.entityLayers,recordSources=catalog.recordSources,
        sourceOwners=catalog.sourceOwners,relationSources=catalog.relationSources,coverage=catalog.coverage,
        sources=catalog.sources,_partitions=catalog._partitions,_sourceOrder=catalog._sourceOrder,
        foldedIds=catalog.foldedIds,idAliases=catalog.idAliases,identityLayers=catalog.identityLayers,identityMaxBytes=catalog.identityMaxBytes,
        locationLinks=catalog.locationLinks}
end

function Catalog.relationReader(segment,pulse)
    local read=not segment.kind and Data.reader(segment.data,256,pulse)
    return function(index)
        if index<1 or index>segment.limit then return nil end
        if segment.kind=="plain" then return segment.records[index] end
        if read then local value=read(index);return relationAllowed(value,segment.filter) and value or nil end
    end
end

function Catalog.relationAt(segment,index,pulse)
    if index<1 or index>segment.limit then return nil end
    if segment.kind=="plain" then return segment.records[index] end
    if not segment.kind then
        local value=Data.reader(segment.data,256,pulse)(index)
        return relationAllowed(value,segment.filter) and value or nil
    end
end

function Catalog.locationReader(segment,pulse,projection)
    local read
    local function original(index)
        if not read then read=Catalog.relationReader(segment,pulse) end
        return read(index)
    end
    return function(index)
        if index<1 or index>segment.limit then return nil end
        if segment.kind then return original(index) end
        local data=segment.data
        local from,to,allowed=endpoints(data,index,segment.filter)
        if not allowed then return nil end
        local claim,kind
        if projection then
            local idReference,appReference
            idReference,appReference,kind=projection(index)
            if idReference==1 then
                local value=original(index)
                if not value or type(value.claim)~="table" then return value end
                claim={id=value.claim.id,applicability=value.claim.applicability,_locationClaimTag=locationClaimTag,
                    segment=segment,position=index,reference=Data.field(data,Data.root(data,index),"claim",pulse)}
            end
            if idReference~=0 and idReference~=1 then
                claim={id=Data.scalarValue(data,idReference),applicability=Data.scalarValue(data,appReference),
                    _locationClaimTag=locationClaimTag,segment=segment,position=index}
            end
        else
            local root=Data.root(data,index)
            local reference=Data.field(data,root,"claim",pulse)
            if reference then
                local id=Data.scalarValue(data,Data.field(data,reference,"id",pulse))
                if type(id)~="string" then
                    local value=original(index)
                    if not value or type(value.claim)~="table" then return value end
                    id=value.claim.id
                end
                claim={id=id,applicability=Data.scalarValue(data,Data.field(data,reference,"applicability",pulse)),
                    _locationClaimTag=locationClaimTag,segment=segment,position=index,reference=reference}
            end
        end
        return {from=from,to=to,kind=kind or Data.scalar(data,index,"kind",pulse),claim=claim}
    end
end

function Catalog.locationClaimIdentity(claim)
    if claim.id then return claim.id end
    if claim._locationClaimTag==locationClaimTag then return claim.reference,claim.segment.data end
    return claim
end

function Catalog.locationClaim(claim,pulse)
    if type(claim)~="table" or claim._locationClaimTag~=locationClaimTag then return claim end
    if not claim.value then claim.value=Catalog.relationAt(claim.segment,claim.position,pulse).claim end
    return claim.value
end

function Catalog.count(catalog) return catalog and catalog.idSource and catalog.idSource.count or 0 end
function Catalog.idAt(catalog,index) return catalog and RecordIds.at(catalog.idSource,index) or nil end
function Catalog.indexOf(catalog,id) return catalog and RecordIds.indexOf(catalog.idSource,id) or nil end
function Catalog.has(catalog,id)
    if not catalog then return false end
    if catalog.entitiesById and catalog.entitiesById[id] then return true end
    for _,layer in ipairs(catalog.entityLayers or {}) do if layer[id] then return true end end
    for _,source in ipairs(catalog.recordSources or {}) do if source.recordSource.indexOf(id) then return true end end
    return false
end

function Catalog.resolve(catalog,id,pulse)
    if not catalog then return nil end
    local plain=catalog.entitiesById and catalog.entitiesById[id]
    if plain then return plain end
    for _,layer in ipairs(catalog.entityLayers or {}) do if layer[id] then return layer[id] end end
    for _,source in ipairs(catalog.recordSources or {}) do
        local spec=source.recordSource
        local index=spec.indexOf(id,pulse)
        if index then
            local cache=source.readerCache
            local existing=cache.values[id]
            if existing then return existing end
            local record=spec.resolve(id,source,pulse)
            if not record or record.id~=id then JobBoundary.fail("Owned record source identity mismatch") end
            if not spec.normalized then record=normalizeRecord(record,source,index,pulse or function() end,LIMITS) end
            if cache.count>=128 then cache.values={};cache.count=0 end
            cache.values[id]=record;cache.count=cache.count+1
            return record
        end
        if pulse then pulse() end
    end
end

function Catalog.recordAt(catalog,index,pulse)
    local spec,localIndex=RecordIds.locate(catalog.idSource,index)
    local id=Catalog.idAt(catalog,index)
    if not id then return nil end
    local plain=catalog.entitiesById[id]
    if plain then return plain end
    for _,layer in ipairs(catalog.entityLayers or {}) do if layer[id] then return layer[id] end end
    if not spec then return Catalog.resolve(catalog,id,pulse) end
    local source=catalog.sourceOwners[spec]
    local cache=source.readerCache
    local record=cache.values[id]
    if not record then
        record=spec.resolveAt and spec.resolveAt(localIndex,source,id,pulse) or spec.resolve(id,source,pulse)
        if not record or record.id~=id then JobBoundary.fail("Owned record source identity mismatch") end
        if not spec.normalized then record=normalizeRecord(record,source,localIndex,pulse or function() end,LIMITS) end
        if cache.count>=128 then cache.values={};cache.count=0 end
        cache.values[id]=record;cache.count=cache.count+1
    end
    return record,source,localIndex
end

function Catalog.contributions(catalog,id,pulse)
    local sourceIndex,recordIndex=0,0
    local source,records,compact
    return function()
        while true do
            if compact then local record=compact;compact=nil;return record,source end
            if records then recordIndex=recordIndex+1;if records[recordIndex] then return source.records[records[recordIndex]],source end end
            sourceIndex=sourceIndex+1
            local key=(catalog._sourceOrder or {})[sourceIndex]
            if not key then return nil end
            source=catalog._partitions[key];records=nil;recordIndex=0
            local value=source.recordById and source.recordById[id]
            if value then records=type(value)=="table" and value or {value} end
            if source.recordSource and source.recordSource.indexOf(id,pulse) then
                local spec=source.recordSource
                compact=spec.resolve(id,source,pulse)
                if not spec.normalized then compact=normalizeRecord(compact,source,spec.indexOf(id),pulse or function() end,LIMITS) end
            end
            if pulse then pulse() end
        end
    end
end

function Catalog.retainedCost(value,pulse)
    local tables,strings={},{}
    local function visit(item)
        local kind=type(item)
        if kind=="string" then if strings[item] then return 0 end;strings[item]=true;return 48+#item*2 end
        if kind~="table" or item==Json.null then return 16 end
        if tables[item] then return 0 end
        tables[item]=true
        local bytes=96
        for key,child in pairs(item) do bytes=bytes+48+visit(key)+visit(child);if pulse then pulse() end end
        return bytes
    end
    return visit(value)
end

function Catalog.points(catalog,id,pulse)
    local stored=catalog.spatial and catalog.spatial.pointsById and catalog.spatial.pointsById[id]
    if stored then return stored end
    if not (catalog.entitiesById and catalog.entitiesById[id]) then
        for _,source in ipairs(catalog.recordSources or {}) do
            local spec=source.recordSource
            local index=spec.indexOf(id,pulse)
            if index and spec.pointAt then local p=spec.pointAt(index);return p and {p} or {} end
            if pulse then pulse() end
        end
    end
    local entity=Catalog.resolve(catalog,id,pulse)
    local points,seen={},{}
    local function add(p)
        if not p then return end
        local key=p.mapId.."|"..p.z.."|"..p.x.."|"..p.y
        if not seen[key] then seen[key]=true;points[#points+1]=p end
    end
    if entity then
        add(entity.point)
        for _,claim in ipairs(entity.claims or {}) do if claim.applicability~="incompatible" then add(claim.point) end;if pulse then pulse() end end
    end
    return points
end

function Catalog.pointCandidates(catalog, rect, floor, limit)
    if not catalog or not catalog.spatial or type(rect) ~= "table" then return {}, false end
    local minX, minY = rect.minX or rect.x1, rect.minY or rect.y1
    local maxX, maxY = rect.maxX or rect.x2, rect.maxY or rect.y2
    if not finite(minX) or not finite(minY) or not finite(maxX) or not finite(maxY)
        or minX > maxX or minY > maxY then return {}, false end
    limit = math.max(1, math.min(10000, math.floor(tonumber(limit) or 1000)))
    local spatial, seen, ids, partial, visits = catalog.spatial, {}, {}, false, 0
    local x1, y1, x2, y2 = math.floor(minX / spatial.cellSize), math.floor(minY / spatial.cellSize), math.floor(maxX / spatial.cellSize), math.floor(maxY / spatial.cellSize)
    local function candidate(id)
        if seen[id] then return false end
        seen[id] = true
        for _, p in ipairs(Catalog.points(catalog,id)) do
            if (floor == nil or p.z == floor) and (rect.mapId == nil or p.mapId == rect.mapId)
                and p.x >= minX and p.x <= maxX and p.y >= minY and p.y <= maxY then
                if #ids >= limit then partial = true; return true end
                ids[#ids + 1] = id; return false
            end
        end
        return false
    end
    local maps = rect.mapId and {[rect.mapId] = true} or spatial.maps
    local floors = floor ~= nil and {[floor] = true} or spatial.floors
    local cellCount = (x2 - x1 + 1) * (y2 - y1 + 1)
    local stop = false
    if cellCount <= 4096 then
        for mapId in pairs(maps) do
            if stop then break end
            for z in pairs(floors) do
                if stop then break end
                for x = x1, x2 do
                    if stop then break end
                    for y = y1, y2 do
                        for _,layer in ipairs(spatial.layers or {{cells=spatial.cells,idSource=catalog.idSource}}) do
                            local bucket=layer.cells[mapId.."|"..z.."|"..x.."|"..y]
                            for position=1,bucket and Catalog.postingCount(bucket) or 0 do
                                local id
                                if bucket.count==nil then id=bucket[position]
                                else
                                    local value=bucket[math.floor((position-1)/64)+1]
                                    local offset=((position-1)%64)*3+1
                                    local a,b,c=value:byte(offset,offset+2)
                                    id=RecordIds.at(layer.idSource,a*65536+b*256+c+1)
                                end
                                visits=visits+1
                                if visits>50000 or candidate(id) then stop,partial=true,true;break end
                            end
                            if stop then break end
                        end
                        if stop then break end
                    end
                end
            end
        end
    else
        for index=1,Catalog.count(catalog) do
            local id=Catalog.idAt(catalog,index)
            visits = visits + 1
            if visits > 50000 or candidate(id) then partial = true; break end
        end
    end
    table.sort(ids)
    return ids, partial or spatial.partial
end

Catalog.limits = LIMITS
return Catalog
