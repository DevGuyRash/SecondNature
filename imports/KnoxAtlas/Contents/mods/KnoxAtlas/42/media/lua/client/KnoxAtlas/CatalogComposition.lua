local Catalog=require "KnoxAtlas/Catalog"
local RecordIds=require "KnoxAtlas/RecordIds"
local Scheduler=require "KnoxAtlas/Scheduler"
local Links=require "KnoxAtlas/LocationLinks"
local Composition={}

function Composition.allowance(private,totalBytes)
    local privateBytes=private and private.resources.accountedBytes or 4096
    return math.max(0,math.floor(totalBytes-privateBytes-8192-96*Catalog.count(private)))
end

function Composition.job(private,public,options)
    local pair=private.signature.."|"..(public and public.signature or "none")
    local indexPair=(private.indexSignature or private.signature).."|"..(public and (public.indexSignature or public.signature) or "none")
    return Scheduler.job("catalog-compose",3,indexPair,function(pulse)
        if not public and not options.budgetLimited then return {catalog=private,compositionBytes=0} end
        local bytes=8192
        local function clone(value)
            local out={};bytes=bytes+96
            for key,item in pairs(value or {}) do out[key]=item;bytes=bytes+80;pulse() end
            return out
        end
        if not public then
            local out=clone(private)
            out.signature=private.signature..":public-budget-limited";out.coverage=clone(private.coverage)
            out.coverage.partial=true;out.coverage.gaps=clone(private.coverage.gaps)
            out.coverage.gaps[#out.coverage.gaps+1]={reason="public metadata accounting budget reached"};bytes=bytes+512
            out.resources=clone(private.resources);out.resources.accountedBytes=out.resources.accountedBytes+bytes
            out.resources.budgetBytes=options.metadataMiB*1048576;out.resources.exhausted=true
            out.resources.components={private=private.resources.accountedBytes,public=0,composition=bytes}
            return {catalog=out,compositionBytes=bytes}
        end
        local out={revision=math.max(private.revision,public.revision)+1,signature="composed:"..pair,indexSignature="composed-index:"..indexPair,
            entitiesById={},entityLayers={private.entitiesById,public.entitiesById},recordSources={},sourceOwners={},sources=clone(public.sources),
            _partitions=clone(public._partitions),_sourceOrder={},relationSources={},missingEndpoints=public.missingEndpoints,
            identityLayers={{foldedIds=public.foldedIds,idAliases=public.idAliases},{foldedIds=private.foldedIds,idAliases=private.idAliases}},
            identityMaxBytes=math.max(public.identityMaxBytes or 768,private.identityMaxBytes or 768),
            postings={facets=public.postings.facets,partial=public.postings.partial or private.postings.partial,
                facetLayers={{idSource=public.idSource,facets=public.postings.facets,offset=0,partial=public.postings.partial},
                    {idSource=private.idSource,facets=private.postings.facets,partial=private.postings.partial}}},
            spatial={cellSize=public.spatial.cellSize,cells={},pointsById={},maps=clone(public.spatial.maps),floors=clone(public.spatial.floors),
                layers={{idSource=public.idSource,cells=public.spatial.cells},{idSource=private.idSource,cells=private.spatial.cells}},
                partial=private.spatial.partial or public.spatial.partial},coverage=clone(public.coverage)}
        bytes=bytes+4096
        for _,catalog in ipairs({private,public}) do
            for _,id in ipairs(catalog._sourceOrder or {}) do out._sourceOrder[#out._sourceOrder+1]=id;bytes=bytes+64;pulse() end
            for _,source in ipairs(catalog.recordSources or {}) do
                out.recordSources[#out.recordSources+1]=source;out.sourceOwners[source.recordSource]=source;bytes=bytes+144;pulse()
            end
            for _,segment in ipairs(catalog.relationSources or {}) do out.relationSources[#out.relationSources+1]=segment;bytes=bytes+64;pulse() end
        end
        for id,source in pairs(private._partitions) do out._partitions[id]=source;bytes=bytes+80;pulse() end
        for id,source in pairs(private.sources) do out.sources[id]=source;bytes=bytes+80;pulse() end
        for map in pairs(private.spatial.maps) do out.spatial.maps[map]=true;bytes=bytes+80;pulse() end
        for floor in pairs(private.spatial.floors) do out.spatial.floors[floor]=true;bytes=bytes+80;pulse() end
        local coverage=out.coverage
        coverage.gaps={};coverage.partial=false
        local function gap(reason,sourceId)
            coverage.partial=true
            if #coverage.gaps<256 then coverage.gaps[#coverage.gaps+1]={reason=reason,sourceId=sourceId};bytes=bytes+336 end
        end
        for _,catalog in ipairs({public,private}) do
            for _,entry in ipairs(catalog.coverage.gaps) do
                if entry.reason~="unresolved relation endpoints" then gap(entry.reason,entry.sourceId) end
                pulse()
            end
        end
        for _,name in ipairs({"droppedEntities","droppedRelations","truncatedAliases","changedPartitions","reusedPartitions"}) do
            coverage[name]=(coverage[name] or 0)+(private.coverage[name] or 0)
        end
        local extra=RecordIds.builder(private.idSource,pulse)
        local fallback={}
        local resolved=false
        for index=1,Catalog.count(private) do
            local id=Catalog.idAt(private,index)
            local entity=Catalog.resolve(private,id,pulse)
            if Catalog.has(public,id) then
                local merged
                for _,catalog in ipairs({private,public}) do
                    local nextRecord=Catalog.contributions(catalog,id,pulse)
                    while true do
                        local record,source=nextRecord()
                        if not record then break end
                        merged=merged or Catalog.newEntity(record)
                        Catalog.mergeRecord(merged,record,source,private.coverage.limits,coverage,gap,pulse)
                        pulse()
                    end
                end
                Catalog.finishEntity(merged);out.entitiesById[id]=merged;entity=merged
                bytes=bytes+80+Catalog.retainedCost(merged,pulse)
            else extra.add(index) end
            if entity.kind=="remembered_item" and type(entity.properties.itemId)=="string" then
                local definition=Catalog.resolve(public,"item:"..entity.properties.itemId,pulse)
                if definition then
                    local value=clone(entity);value.name=definition.name;value.aliases=clone(entity.aliases)
                    local seen={};for _,alias in ipairs(value.aliases) do seen[alias]=true end
                    for _,alias in ipairs(definition.aliases) do
                        if not seen[alias] and #value.aliases<private.coverage.limits.aliases then value.aliases[#value.aliases+1]=alias;seen[alias]=true;bytes=bytes+64 end
                        pulse()
                    end
                    out.entitiesById[id]=value;bytes=bytes+80
                end
            end
            fallback[#fallback+1]=id;bytes=bytes+64
            if public.missingEndpoints and public.missingEndpoints[id] then resolved=true end
            pulse()
        end
        if coverage.truncatedAliases>0 then gap("merged entity alias limit exceeded") end
        out.idSource=RecordIds.concat({public.idSource,extra.finish()})
        local text=public.postings.text
        out.postings.text={encoding=text.encoding,blocks=text.blocks,gramBlocks=text.gramBlocks,fallbackBlocks=text.fallbackBlocks,chunkSize=text.chunkSize,maxValues=text.maxValues,maxBytes=text.maxBytes,
            complete=text.complete,idSource=text.idSource or public.idSource,offset=0,fallbackIds=text.fallbackIds,fallbackLayers={text.fallbackIds,private.postings.text.fallbackIds,fallback}}
        coverage.entityCount=Catalog.count(out)
        coverage.textFallbackCount=(public.coverage.textFallbackCount or 0)+#fallback
        coverage.textPostingCount=public.coverage.textPostingCount
        coverage.relationCount=public.coverage.relationCount+(private.coverage.relationCount or 0)
        coverage.pointCount=(public.coverage.pointCount or 0)+(private.coverage.pointCount or 0)
        coverage.unresolvedRelations=public.coverage.unresolvedRelations+(private.coverage.unresolvedRelations or 0)
        if resolved then coverage.relationCount,coverage.unresolvedRelations,out.missingEndpoints=Catalog.relationCoverage(out,pulse) end
        if coverage.unresolvedRelations>0 then gap("unresolved relation endpoints") end
        out.locationLinks=Links.compose(public.locationLinks,private.locationLinks,out.entitiesById,out.idSource,
            function(id) return Catalog.indexOf(out,id) end,pulse,
            math.max(0,options.metadataMiB*1048576-private.resources.accountedBytes-public.resources.accountedBytes-bytes))
        if out.locationLinks then bytes=bytes+2048+Catalog.retainedCost(out.locationLinks.payload,pulse) end
        local privateBytes,publicBytes=private.resources.accountedBytes,public.resources.accountedBytes
        local total=options.metadataMiB*1048576
        if privateBytes+publicBytes+bytes>total then return {compositionBytes=bytes,budgetLimited=true} end
        out.resources={model="retained-metadata-v1",metadataMiB=options.metadataMiB,budgetBytes=total,
            accountedBytes=privateBytes+publicBytes+bytes,exhausted=private.resources.exhausted or public.resources.exhausted,
            accounting=public.resources.accounting.."; composition tables96, shared entries80 and array slots64, immutable public identity/index layers are shared",
            excludes=public.resources.excludes,components={private=privateBytes,public=publicBytes,composition=bytes}}
        return {catalog=out,compositionBytes=bytes}
    end)
end

return Composition
