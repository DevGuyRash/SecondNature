local Catalog=require "KnoxAtlas/Catalog"
local Scheduler=require "KnoxAtlas/Scheduler"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Composition={}

function Composition.allowance(private,totalBytes)
    local privateBytes=private and private.resources.accountedBytes or 4096
    return math.max(0,math.floor(totalBytes-privateBytes-privateBytes-totalBytes/6-8192))
end

local function sortedKeys(value,pulse)
    local out={}
    for key in pairs(value) do out[#out+1]=key; pulse() end
    local width,scratch=1,{}
    while width<#out do
        for first=1,#out,width*2 do
            local a,b=first,first+width
            local aEnd,bEnd=math.min(first+width-1,#out),math.min(first+width*2-1,#out)
            for target=first,bEnd do
                if a<=aEnd and (b>bEnd or out[a]<out[b]) then scratch[target]=out[a]; a=a+1
                else scratch[target]=out[b]; b=b+1 end
                pulse()
            end
        end
        out,scratch,width=scratch,out,width*2
    end
    return out
end

function Composition.job(private,public,options)
    local pair=private.signature.."|"..(public and public.signature or "none")
    return Scheduler.job("catalog-compose",3,pair,function(pulse)
        if not public then
            if not options.budgetLimited then return {catalog=private,compositionBytes=0} end
            local bytes=4096
            local function clone(value)
                local out={}; bytes=bytes+96
                for key,item in pairs(value) do out[key]=item; bytes=bytes+80; pulse() end
                return out
            end
            local out=clone(private)
            out.signature=private.signature..":public-budget-limited"
            out.coverage=clone(private.coverage)
            out.coverage.partial=true; out.coverage.gaps=clone(private.coverage.gaps)
            out.coverage.gaps[#out.coverage.gaps+1]={reason="public metadata accounting budget reached"}
            bytes=bytes+512
            out.resources=clone(private.resources)
            out.resources.accountedBytes=out.resources.accountedBytes+bytes
            out.resources.budgetBytes=options.metadataMiB*1048576; out.resources.exhausted=true
            out.resources.components={private=private.resources.accountedBytes,public=0,composition=bytes}
            return {catalog=out,compositionBytes=bytes}
        end
        local bytes=8192
        local function clone(value)
            local out={}; bytes=bytes+96
            for key,item in pairs(value or {}) do out[key]=item; bytes=bytes+80; pulse() end
            return out
        end
        local out={revision=math.max(private.revision,public.revision)+1,signature="composed:"..pair,
            entitiesById=clone(public.entitiesById),ids={},sources=clone(public.sources),
            relationsByFrom=public.relationsByFrom,relationsById=public.relationsById,
            postings={tokens=public.postings.tokens,facets=public.postings.facets,partial=true},
            spatial={cellSize=public.spatial.cellSize,cells=clone(public.spatial.cells),
                pointsById=clone(public.spatial.pointsById),maps=clone(public.spatial.maps),floors=clone(public.spatial.floors),
                partial=private.spatial.partial or public.spatial.partial},coverage=clone(public.coverage)}
        local coverage=out.coverage
        coverage.gaps={}; coverage.partial=false
        local function gap(reason,sourceId)
            coverage.partial=true
            if #coverage.gaps<256 then coverage.gaps[#coverage.gaps+1]={reason=reason,sourceId=sourceId}; bytes=bytes+336 end
        end
        for _,entry in ipairs(public.coverage.gaps) do
            if entry.reason~="unresolved relation endpoints" then gap(entry.reason,entry.sourceId) end
            pulse()
        end
        for _,entry in ipairs(private.coverage.gaps) do gap(entry.reason,entry.sourceId); pulse() end
        for _,name in ipairs({"droppedEntities","droppedRelations","truncatedTokens","truncatedAliases","changedPartitions","reusedPartitions"}) do
            coverage[name]=(coverage[name] or 0)+(private.coverage[name] or 0)
        end
        for id,source in pairs(private.sources) do out.sources[id]=source; bytes=bytes+80; pulse() end
        local touched={}
        for _,id in ipairs(private.ids) do touched[id]=true; pulse() end
        for _,id in ipairs(public.ids) do out.ids[#out.ids+1]=id; bytes=bytes+64; pulse() end
        for _,id in ipairs(private.ids) do
            if not public.entitiesById[id] then out.ids[#out.ids+1]=id; bytes=bytes+64 end
            out.entitiesById[id]=nil
            pulse()
        end
        local limits=private.coverage.limits
        for _,catalog in ipairs({private,public}) do
            for _,sourceId in ipairs(sortedKeys(catalog._partitions,pulse)) do
                local source=catalog._partitions[sourceId]
                if #source.relations>0 and catalog==private then JobBoundary.fail("private catalog relations require composition support") end
                for _,record in ipairs(source.records) do
                    if touched[record.id] then
                        local entity=out.entitiesById[record.id]
                        if not entity then entity=Catalog.newEntity(record); out.entitiesById[record.id]=entity; bytes=bytes+80 end
                        Catalog.mergeRecord(entity,record,source,limits,coverage,gap,pulse)
                    end
                    pulse()
                end
            end
        end
        if coverage.truncatedAliases>0 then gap("merged entity alias limit exceeded") end
        local text=public.postings.text
        out.postings.text={grams=text.grams,chunkSize=text.chunkSize,maxValues=text.maxValues,maxBytes=text.maxBytes,
            complete=text.complete,fallbackIds=clone(text.fallbackIds)}
        local fallbackSeen={}
        for _,id in ipairs(out.postings.text.fallbackIds) do fallbackSeen[id]=true; pulse() end
        local copiedCells={}
        for _,id in ipairs(private.ids) do
            local entity=out.entitiesById[id]
            if entity.kind=="remembered_item" and type(entity.properties.itemId)=="string" then
                local definition=out.entitiesById["item:"..entity.properties.itemId]
                if definition then
                    entity.name=definition.name
                    for _,alias in ipairs(definition.aliases) do
                        if not entity._aliasSet[alias] and #entity.aliases<limits.aliases then
                            entity.aliases[#entity.aliases+1]=alias; entity._aliasSet[alias]=true
                        end
                        pulse()
                    end
                end
            end
            for _,relation in ipairs(out.relationsByFrom[id] or {}) do
                if not entity._relationSet[relation.id] then
                    entity.relationIds[#entity.relationIds+1]=relation.id; entity._relationSet[relation.id]=true
                end
                pulse()
            end
            Catalog.finishEntity(entity)
            bytes=bytes+96
            for _ in pairs(entity) do bytes=bytes+80; pulse() end
            for _,name in ipairs({"aliases","properties","claims","relationIds","sourceIds","lineageIds"}) do
                bytes=bytes+96
                for _ in pairs(entity[name]) do bytes=bytes+80; pulse() end
            end
            if not fallbackSeen[id] then fallbackSeen[id]=true; bytes=bytes+64 end
            local points,seen={},{}
            bytes=bytes+96
            local function addPoint(p)
                if not p then return end
                local identity=p.mapId.."|"..p.z.."|"..p.x.."|"..p.y
                if seen[identity] then return end
                seen[identity]=true; points[#points+1]=p; bytes=bytes+64
                local key=p.mapId.."|"..p.z.."|"..math.floor(p.x/out.spatial.cellSize).."|"..math.floor(p.y/out.spatial.cellSize)
                if not copiedCells[key] then out.spatial.cells[key]=clone(out.spatial.cells[key]); copiedCells[key]=true; bytes=bytes+80+48+#key*2 end
                local bucket=out.spatial.cells[key]
                if bucket[#bucket]~=id then bucket[#bucket+1]=id; bytes=bytes+64 end
                out.spatial.maps[p.mapId],out.spatial.floors[p.z]=true,true; bytes=bytes+160
                pulse()
            end
            addPoint(entity.point)
            for _,claim in ipairs(entity.claims) do if claim.applicability~="incompatible" then addPoint(claim.point) end; pulse() end
            out.spatial.pointsById[id]=#points>0 and points or nil; bytes=bytes+80
            pulse()
        end
        out.postings.text.fallbackIds=sortedKeys(fallbackSeen,pulse)
        coverage.entityCount=#out.ids
        coverage.textFallbackCount=#out.postings.text.fallbackIds
        coverage.textPostingCount=public.coverage.textPostingCount
        coverage.relationCount=public.coverage.relationCount
        coverage.pointCount=0
        for _,points in pairs(out.spatial.pointsById) do coverage.pointCount=coverage.pointCount+#points; pulse() end
        coverage.unresolvedRelations=0
        for from,relations in pairs(out.relationsByFrom) do
            for _,relation in ipairs(relations) do
                if not out.entitiesById[from] or not out.entitiesById[relation.to] then coverage.unresolvedRelations=coverage.unresolvedRelations+1 end
                pulse()
            end
        end
        if coverage.unresolvedRelations>0 then gap("unresolved relation endpoints") end
        local privateBytes,publicBytes=private.resources.accountedBytes,public.resources.accountedBytes
        local total=options.metadataMiB*1048576
        if privateBytes+publicBytes+bytes>total then return {compositionBytes=bytes,budgetLimited=true} end
        out.resources={model="retained-metadata-v1",metadataMiB=options.metadataMiB,budgetBytes=total,
            accountedBytes=privateBytes+publicBytes+bytes,exhausted=private.resources.exhausted or public.resources.exhausted,
            accounting=public.resources.accounting.."; composition tables 96, shared-key entries 80, array slots 64, and new cell strings charged separately",
            excludes=public.resources.excludes,components={private=privateBytes,public=publicBytes,composition=bytes}}
        return {catalog=out,compositionBytes=bytes}
    end)
end

return Composition
