local SourcePolicy=require "KnoxAtlas/SourcePolicy"
local Json=require "KnoxAtlas/Json"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Scheduler=require "KnoxAtlas/Scheduler"
local Text=require "KnoxAtlas/Text"
local Packs={schema=1,manifestPath="media/knoxatlas/manifest.json"}

local function finite(v) return type(v)=="number" and v==v and math.abs(v)<math.huge end
local function text(v,n) return type(v)=="string" and #v>0 and #v<=(n or 256) and not v:find("[%z\1-\31]") end
local function object(v) return Json.isDataTable(v) and not Json.isArray(v) end
local function array(v,limit)
    if not Json.isDataTable(v) or getmetatable(v)~=nil and not Json.isArray(v) then return nil end
    local count,largest=0,0
    for key in pairs(v) do
        if not finite(key) or key<1 or key%1~=0 then return nil end
        count=count+1; largest=math.max(largest,key)
        if count>(limit or 100000) then return nil end
    end
    if count~=largest then return nil end
    return count
end
local function copy(v,pulse,seen,depth,budget)
    if v==Json.null then return v end
    seen,depth,budget=seen or {},depth or 0,budget or {count=0}
    budget.count=budget.count+1
    if budget.count>2000000 or depth>32 then JobBoundary.fail("Snapshot data limit exceeded") end
    if pulse then pulse() end
    local kind=type(v)
    if kind=="nil" or kind=="boolean" then return v end
    if kind=="number" and finite(v) then return v end
    if kind=="string" and #v<=16384 then return v end
    if not Json.isDataTable(v) or seen[v] then JobBoundary.fail("Snapshots require bounded data-only values") end
    seen[v]=true
    local out=Json.isArray(v) and Json.array() or {}
    for key,item in pairs(v) do
        if type(key)~="string" and (not finite(key) or key<1 or key%1~=0) then JobBoundary.fail("Invalid snapshot data key") end
        out[key]=copy(item,pulse,seen,depth+1,budget)
    end
    seen[v]=nil
    return out
end
local function decode(v,maximum,currentBudget)
    local job=Json.decodeJob(v,{maxBytes=maximum or 8388608,maxDepth=32,maxNodes=250000,maxString=16384})
    while true do
        local state=job.step(64,currentBudget and currentBudget())
        if state.done then return state.result,state.error end
        coroutine.yield()
    end
end
local function contains(values,id)
    if type(values)~="table" then return false end
    if values[id]~=nil then return values[id]~=false end
    for _,v in ipairs(values) do if v==id then return true end end
    return false
end
local function sourceId(id)
    return text(id,128) and id:match("^[%w_:%-%.]+$") and not id:match("^local[_:]") and not id:match("^knoxatlas:")
end
local function validate(m,build)
    if not object(m) or m.schema~=1 then return nil,"Unsupported provider manifest schema" end
    if not sourceId(m.providerId) then return nil,"Invalid or reserved local source identity" end
    if m.accessStatus~="approved" then return nil,"Provider access and reuse rights are not approved","revoked" end
    if not object(m.cache) or m.cache.retentionAllowed~=true then return nil,"Provider local retention is not permitted","revoked" end
    if m.cache.maxBytes~=nil and (not finite(m.cache.maxBytes) or m.cache.maxBytes<1 or m.cache.maxBytes%1~=0) then return nil,"Invalid provider cache byte limit" end
    for _,key in ipairs({"lineageId","datasetVersion","attribution","license"}) do
        if not text(m[key],2048) then return nil,"Missing or invalid "..key,(key=="license" or key=="attribution") and "revoked" or nil end
    end
    if not text(m.lineageId) then return nil,"Provider lineage exceeds the canonical ID limit" end
    if m.name~=nil and not text(m.name,4096) then return nil,"Invalid provider name" end
    if m.effectiveDate~=nil and m.effectiveDate~=Json.null and not text(m.effectiveDate,2048) then return nil,"Invalid provider effective date" end
    if not object(m.coordinateSpec) or m.coordinateSpec.frame~="pz-world-tiles" then return nil,"Provider coordinates are not validated world tiles" end
    local bounds=m.coordinateSpec.bounds
    if bounds~=nil and (not object(bounds) or not finite(bounds.minX) or not finite(bounds.maxX) or not finite(bounds.minY)
        or not finite(bounds.maxY) or bounds.minX>bounds.maxX or bounds.minY>bounds.maxY) then return nil,"Invalid snapshot coordinate bounds" end
    if m.adapter and not ({canonical=true,geojson=true,wiki_export=true})[m.adapter] then return nil,"Unsupported data adapter" end
    if m.compatibility~=nil and not object(m.compatibility) then return nil,"Invalid compatibility declaration" end
    local compatibility=m.compatibility or {}
    for _,key in ipairs({"builds","maps"}) do
        local values=compatibility[key]
        if values~=nil then
            if not array(values,256) then return nil,"Invalid compatible "..key end
            for _,v in ipairs(values) do if not text(v) then return nil,"Invalid compatible "..key end end
        end
    end
    if build and #(compatibility.builds or {})>0 and not contains(compatibility.builds,build) then return nil,"Snapshot build does not match the active game" end
    if m.domains~=nil then
        if not array(m.domains,64) then return nil,"Invalid provider domain declaration" end
        for _,v in ipairs(m.domains) do if not text(v,64) then return nil,"Invalid provider domain" end end
    end
    if m.refresh~=nil and not object(m.refresh) then return nil,"Invalid refresh policy" end
    for _,v in ipairs({m.minimumIntervalSeconds or 0,(m.refresh or {}).minimumIntervalSeconds or 0,(m.refresh or {}).minIntervalSeconds or 0}) do
        if not finite(v) or v<0 or v>315360000 then return nil,"Invalid provider interval" end
    end
    if m.segments~=nil and not array(m.segments,128) then return nil,"Snapshot segment count or shape exceeds limit" end
    return true
end
function Packs.discoverJob(activeMods,readModFile,build)
    return Scheduler.job("snapshot-manifests",6,"installed-packs",function(pulse,currentBudget)
        local manifests,ledger,seen,revoked,quarantined=Json.array(),Json.array(),{},{},{}
        for i,modId in ipairs(activeMods or {}) do
            local bytes,failure=readModFile(modId,Packs.manifestPath,65536)
            if bytes then
                local registry,parseError=decode(bytes,65536,currentBudget)
                local candidates=object(registry) and registry.providers or {registry}
                if not array(candidates,128) then candidates={}; parseError="Invalid provider registry" end
                if parseError then ledger[#ledger+1]={id="invalid:"..modId,name=modId,status="invalid",accessStatus="blocked",reason=parseError} end
                for ci,m in ipairs(candidates) do
                    local ok,reason,category=validate(m,build)
                    local id=object(m) and type(m.providerId)=="string" and m.providerId or "invalid:"..modId..":"..ci
                    if seen[id] then ok=nil; reason="Duplicate provider identity in active packs"; category="quarantined" end
                    seen[id]=true
                    local descriptor=object(m) and m or {}
                    if not ok and sourceId(id) then
                        if category=="revoked" or descriptor.accessStatus~="approved" or not object(descriptor.cache) or descriptor.cache.retentionAllowed~=true
                            or not text(descriptor.attribution,2048) or not text(descriptor.license,2048) then revoked[id]=reason else quarantined[id]=reason end
                    end
                    ledger[#ledger+1]={id=id,modId=modId,name=object(m) and (m.name or id) or modId,
                        accessStatus=ok and "approved" or "blocked",status=ok and "available" or "invalid",reason=reason,enabled=false,
                        manifest=m,lineageId=text(descriptor.lineageId) and descriptor.lineageId or nil,
                        datasetVersion=text(descriptor.datasetVersion,2048) and descriptor.datasetVersion or nil,
                        attribution=text(descriptor.attribution,2048) and descriptor.attribution or nil,
                        license=text(descriptor.license,2048) and descriptor.license or nil,
                        datasetDate=text(descriptor.effectiveDate,2048) and descriptor.effectiveDate or nil}
                    if ok then
                        m=copy(m,pulse); m.modId=modId; m.sourceId=id
                        local encoder=Json.encodeJob(m,{maxBytes=131072,maxNodes=8192})
                        local encoded
                        while true do
                            local result=encoder.step(64,currentBudget())
                            if result.done then if result.error then JobBoundary.fail(result.error) end; encoded=result.result; break end
                            coroutine.yield()
                        end
                        m.manifestChecksum=Json.checksum(encoded,pulse); manifests[#manifests+1]=m
                    end
                    pulse()
                end
            elseif failure and failure~="not_found" and not tostring(failure):find("unavailable",1,true) then
                ledger[#ledger+1]={id="invalid:"..modId,modId=modId,status="unavailable",reason=failure,enabled=false}
            end
            pulse(i/math.max(1,#(activeMods or {})))
        end
        return {manifests=manifests,ledger=ledger,revoked=revoked,quarantined=quarantined}
    end)
end
local kindDomains={item="definitions",vehicle="definitions",recipe="definitions",tool="definitions",place="locations",location="locations",
    building="locations",room="locations",fixture="locations",road="roads",street="roads",reference="references"}
local function recordDomains(record,m)
    local domains,seen=Json.array(),{}
    local function add(domain)
        if text(domain,64) and not seen[domain] and (not m.domains or contains(m.domains,domain)) then domains[#domains+1]=domain; seen[domain]=true end
    end
    add(record.domain or kindDomains[record.kind] or record.kind)
    if record.name then add("labels") end
    if record.point then add("locations") end
    for _,claim in ipairs(record.claims or {}) do if claim.point or claim.locationId or claim.locationRef then add("locations") end end
    local p=record.properties or {}
    if p.category or p.class or p.tags or p.classification then add("classifications"); add(p.category) end
    return domains
end
local function mapState(m,policy)
    local c=m.compatibility or {}; local matched=false
    for _,id in ipairs(c.maps or {}) do if id==policy.mapId or contains(policy.activeMaps,id) then matched=true end end
    if #(c.maps or {})>0 and not matched then return nil,"Snapshot maps do not match the active map configuration" end
    local verified=c.verified==true and policy.build~=nil and contains(c.builds,policy.build) and matched
    return {verified=verified,applicability=verified and "matched" or "unknown"}
end
local function point(raw,m,policy,maps,unknownFloor)
    if not object(raw) or not finite(raw.x) or not finite(raw.y) or math.abs(raw.x)>10000000 or math.abs(raw.y)>10000000 then return nil,"Invalid snapshot world coordinates" end
    local z=raw.z; if z==Json.null then z=nil end
    if z~=nil and (not finite(z) or z%1~=0 or z < -32 or z>64) or z==nil and not unknownFloor then return nil,"Snapshot coordinates require an explicit valid floor" end
    local id=raw.mapId or m.coordinateSpec.mapId
    local declared=id
    local layer
    if id=="active_world" then
        if m.coordinateSpec.mapId~="active_world" or not maps.verified or not text(policy.mapId) then return nil,"The active_world alias requires verified active build and map compatibility" end
        id=policy.mapId
    elseif not text(id) or id~=policy.mapId and not contains(policy.activeMaps,id) then return nil,"Snapshot coordinates are outside known active map space" end
    local bounds=policy.mapBounds and (policy.mapBounds[id] or policy.mapBounds) or m.coordinateSpec.bounds
    if bounds and finite(bounds.minX) and (raw.x<bounds.minX or raw.x>bounds.maxX or raw.y<bounds.minY or raw.y>bounds.maxY) then
        return nil,"Snapshot geometry exceeds known map bounds"
    end
    if id~=policy.mapId then
        if not text(policy.mapId) then return nil,"The current world tile frame is unavailable" end
        layer=id;id=policy.mapId
    end
    return {x=raw.x,y=raw.y,z=z,mapId=id,sourceMapId=declared,sourceLayerId=layer}
end
local function coordinateOrigin(conditions,p)
    if not p then return end
    local derived={sourceMapId=p.sourceMapId,sourceLayerId=p.sourceLayerId,coordinateFrame="pz-world-tiles",
        canonicalMapId=p.mapId,layerApplicability="unverified"}
    for _,key in ipairs({"sourceMapId","sourceLayerId","coordinateFrame","canonicalMapId","layerApplicability"}) do
        if conditions[key]~=nil and conditions[key]~=derived[key] then
            conditions["reported"..key:sub(1,1):upper()..key:sub(2)]=conditions[key]
        end
        conditions[key]=derived[key]
    end
end
local function claims(asserted,m,index,maps,p,pulse,policy)
    if not array(asserted or {},64) then return nil,"Provider claim limit or shape is invalid" end
    local out=Json.array()
    for ci,reported in ipairs(asserted or {}) do
        if not object(reported) then return nil,"Provider claim is not an object" end
        local c=copy(reported,pulse)
        if c.conditions~=nil and not Json.isDataTable(c.conditions) then return nil,"Provider claim conditions require data" end
        if c.conditions and (Json.isArray(c.conditions) or array(c.conditions,10000) and #c.conditions>0) then c.conditions={reportedConditions=c.conditions} end
        c.conditions=c.conditions or {}
        local evidence=c.evidence or c.evidenceClass or "unspecified"
        if c.certainty==Json.null then c.certainty=nil end
        if not text(evidence,128) or c.certainty~=nil and not text(c.certainty,128) then return nil,"Invalid provider evidence metadata" end
        c.conditions.reportedEvidence=evidence
        c.id="provider:"..m.providerId..":"..index..":"..ci; c.sourceId=m.providerId; c.lineageId=m.lineageId
        c.evidence="annotation"; c.evidenceClass=nil; c.applicability=maps.applicability
        local cp=p
        if c.point and c.point~=Json.null then local error; cp,error=point(c.point,m,policy,maps,false); if not cp then return nil,error end end
        c.point=copy(cp,pulse)
        coordinateOrigin(c.conditions,cp)
        for _,key in ipairs({"effectiveDate","fetchedAtUtc","ageSeconds"}) do
            if c[key]~=nil and c[key]~=Json.null and not text(c[key],2048) and not finite(c[key]) then return nil,"Invalid provider claim "..key end
        end
        for _,key in ipairs({"locationId","locationRef"}) do if c[key]~=nil and c[key]~=Json.null and not text(c[key]) then return nil,"Invalid provider location reference" end end
        c.observedGameHours=nil; c.observedAtGameHours=nil; c.scopeId=nil; out[#out+1]=c
    end
    local summary={id="provider:"..m.providerId..":"..index,sourceId=m.providerId,lineageId=m.lineageId,evidence="annotation",
        applicability=maps.applicability,certainty="provider_snapshot",point=copy(p,pulse),effectiveDate=m.effectiveDate,conditions={datasetVersion=m.datasetVersion}}
    coordinateOrigin(summary.conditions,p)
    out[#out+1]=summary
    return out
end
local function normalizedRecord(raw,m,index,policy,maps,pulse)
    if not object(raw) then return nil,"Provider record is not an object" end
    local v=copy(raw,pulse)
    if m.adapter=="geojson" then
        if v.type~="Feature" or not object(v.geometry) or not object(v.properties or {}) then return nil,"Expected a data-only GeoJSON Feature" end
        local g,p=v.geometry,v.properties or {}
        if g.type~="Point" or not array(g.coordinates,3) or #g.coordinates<2 then return nil,"Expected a world-tile GeoJSON point" end
        v={id=p.entityId or ("place:"..m.providerId..":"..tostring(raw.id or index)),kind=p.kind or "place",name=p.name or p.label or "Provider location",
            domain=p.domain,properties=p,claims=p.claims,point={x=g.coordinates[1],y=g.coordinates[2],z=g.coordinates[3] or p.z,mapId=p.mapId}}
    elseif m.adapter=="wiki_export" then
        v={id=raw.entityId or ("reference:"..m.providerId..":"..tostring(raw.pageid or index)),kind=raw.kind or "reference",name=raw.title or "Wiki reference",
            domain=raw.domain,aliases=raw.aliases or {},claims=raw.claims,properties={description=raw.description,url=raw.url,revision=raw.revid,
                canonicalId=raw.canonicalId,regionId=raw.regionId,revisionTimestamp=raw.revisionTimestamp,upstreamBuild=raw.upstreamBuild,license=raw.license,
                historyUrl=raw.historyUrl,contentSha256=raw.contentSha256,changes=raw.changes}}
    end
    v.id=v.id or v.entityId; v.name=v.name or object(v.displayNames) and v.displayNames.en
    if not text(v.id) or not v.id:match("^[%w_%-]+:") or not text(v.kind,64) then return nil,"Provider entity lacks a namespaced ID or bounded kind" end
    if v.domain~=nil and not text(v.domain,64) then return nil,"Invalid provider record domain" end
    if not text(v.name,4096) or not object(v.properties or {}) then return nil,"Provider entity has no bounded display name or valid properties" end
    if not array(v.aliases or {},64) then return nil,"Invalid provider aliases" end
    v.aliases=Json.array(v.aliases or {})
    for _,alias in ipairs(v.aliases or {}) do if not text(alias,4096) then return nil,"Invalid provider alias" end end
    for _,key in ipairs({"point","approach"}) do
        if v[key] and v[key]~=Json.null then local p,error=point(v[key],m,policy,maps,false); if not p then return nil,error end; v[key]=p
        else v[key]=nil end
    end
    local cs,error=claims(v.claims,m,index,maps,v.point,pulse,policy)
    if not cs then return nil,error end
    if v.approach then
        local origin={}
        coordinateOrigin(origin,v.approach)
        for _,claim in ipairs(cs) do
            if claim.conditions.sourceApproach~=nil then claim.conditions.reportedSourceApproach=claim.conditions.sourceApproach end
            claim.conditions.sourceApproach=origin
        end
    end
    v.claims=cs; v.sourceId=m.providerId; v.lineageId=m.lineageId; v.definitionSignature=m.manifestChecksum; v.domains=recordDomains(v,m)
    return v
end
local function normalizedRoad(raw,m,index,policy,maps,pulse)
    if not object(raw) then return nil,"Snapshot road is not an object" end
    local p=copy(raw.properties or {},pulse)
    if not object(p) then return nil,"Snapshot road properties require an object" end
    local geometry=raw.points or raw.geometry; local coordinates=false
    if object(geometry) and geometry.type then
        if geometry.type~="LineString" then return nil,"Snapshot roads require LineString geometry" end
        geometry=geometry.coordinates; coordinates=true
    end
    if not array(geometry,16384) or #geometry<2 then return nil,"Snapshot road requires 2 to 16384 points" end
    local mapId=raw.mapId or p.mapId or m.coordinateSpec.mapId; local points=Json.array()
    local layerId
    for _,rp in ipairs(geometry) do
        if not Json.isDataTable(rp) then return nil,"Invalid snapshot road point" end
        local candidate=coordinates and {x=rp[1],y=rp[2],z=rp[3],mapId=mapId} or copy(rp,pulse)
        candidate.mapId=candidate.mapId or mapId; candidate.z=candidate.z or raw.z
        local value,error=point(candidate,m,policy,maps,true)
        if not value then return nil,error end
        if points[1] and (points[1].mapId~=value.mapId or points[1].z~=value.z
            or layerId and value.sourceLayerId and layerId~=value.sourceLayerId) then
            return nil,"A snapshot road cannot join different maps, declared layers, or floors"
        end
        layerId=layerId or value.sourceLayerId
        points[#points+1]=value; pulse()
    end
    local direction=raw.direction or p.direction or p.oneway or "unknown"
    if not ({forward=true,reverse=true,both=true,unknown=true})[direction] then return nil,"Invalid snapshot road direction" end
    local width=raw.width or p.width
    if width~=nil and (not finite(width) or width<=0 or width>1024) then return nil,"Invalid snapshot road width" end
    for _,key in ipairs({"secondsPerTile","fuelPerTile","riskPerTile","cost","time","fuel","risk","speed","maxSpeed"}) do
        if p[key]~=nil and (not finite(p[key]) or p[key]<0) then return nil,"Negative or invalid snapshot road cost" end
    end
    p.regionId=p.regionId or raw.regionId
    p.surface=p.surface or raw.surface or "unknown"; p.class=p.class or p.roadClass or raw.class or "unknown"
    for _,key in ipairs({"surface","class","roadClass"}) do if p[key]~=nil and not text(p[key],128) then return nil,"Invalid snapshot road classification" end end
    for _,key in ipairs({"paved","highway","closed","access"}) do if p[key]~=nil and type(p[key])~="boolean" then return nil,"Invalid snapshot road flag" end end
    for _,key in ipairs({"widthConfidence","directionConfidence","gradeConfidence"}) do
        local v=raw[key] or p[key] or "unknown"
        if not (finite(v) and v>=0 and v<=1) and not ({unknown=true,declared=true,verified=true,measured=true,inferred=true})[v] then return nil,"Invalid snapshot road confidence" end
        p[key]=v
    end
    p.direction=direction; p.oneway=nil; p.level=points[1].z~=nil and "declared" or "unknown"
    local originalId=raw.id or raw.entityId or p.entityId or index
    if not finite(originalId) and not text(originalId) then return nil,"Invalid snapshot road ID" end
    local id="road:"..m.providerId..":"..tostring(originalId); local name=raw.name or p.name or p.label or "Snapshot road"
    if #id>256 or not text(name,4096) then return nil,"Invalid snapshot road identity" end
    return {id=id,name=name,label=name,kind="road",domain="roads",sourceId=m.providerId,lineageId=m.lineageId,
        mapSignature=policy.mapId or points[1].mapId,points=points,geometry=points,z=points[1].z,width=width,properties=p,
        provenance={sourceId=m.providerId,lineageId=m.lineageId,evidence="annotation",applicability=maps.applicability,
            effectiveDate=m.effectiveDate,datasetVersion=m.datasetVersion,sourceMapId=points[1].sourceMapId,
            sourceLayerId=layerId,coordinateFrame="pz-world-tiles",canonicalMapId=points[1].mapId,
            layerApplicability="unverified"},domains=recordDomains({kind="road",name=name},m)}
end
local function due(m,history,policy,config,id,now)
    local r=m.refresh or {}; local minimum=math.max(m.minimumIntervalSeconds or 0,r.minimumIntervalSeconds or 0,r.minIntervalSeconds or 0)*1000
    local hours=config.intervalHours or policy.intervalHours or 24
    if not finite(hours) or hours<=0 or hours>87600 then hours=24 end
    local interval=math.max(hours*3600000,minimum); local mode=config.policy or policy.refreshPolicy or "manual"
    local reason=policy.reason or "manual"; local last=history and (history.lastAttemptAtMs or history.checkedAtMs)
    if not finite(last) then last=nil end
    local nextAllowed=last and last+minimum or now; local checked=history and history.checkedAtMs
    if not finite(checked) then checked=nil end
    local nextCheck=checked and checked+interval or now; local stale=not checked or now>=nextCheck or now<checked
    local selected=not policy.selectedSourceIds or contains(policy.selectedSourceIds,id)
    local eligible=selected and (reason=="manual" or reason=="revalidate" or reason=="on_load" and (mode=="on_load" or mode=="combined") and stale
        or reason=="interval" and (mode=="interval" or mode=="combined") and stale)
    local clockRollback=last and now<last or false
    local backoff=reason~="manual" and reason~="revalidate" and history and finite(history.retryAtMs) and now<history.retryAtMs or false
    if clockRollback or backoff then eligible=false end
    return eligible and now>=nextAllowed,{policy=mode,effectiveIntervalHours=interval/3600000,minimumIntervalSeconds=minimum/1000,
        nextAllowedAtMs=nextAllowed,nextCheckAtMs=nextCheck,stale=stale,cooldown=eligible and now<nextAllowed,clockRollback=clockRollback,backoff=backoff}
end
local builtinViews={}
local function builtinSnapshot(policy,manifest,partition)
    if type(policy.builtinSnapshot)~="function" then return nil end
    local builtin=policy.builtinSnapshot(manifest)
    if not builtin or partition and (partition.records~=builtin.records or partition.relationData~=builtin.relationData) then return nil end
    return builtin
end
local function cacheDescriptor(partition,pulse)
    local out={}
    for key,value in pairs(partition) do
        if key=="records" or key=="relations" or key=="relationData" or key=="roads" or key=="domains" then out[key]=value
        else out[key]=copy(value,pulse) end
    end
    return out
end
local function activePartition(partition,config,policy,pulse,maps,builtin)
    local effective,error=SourcePolicy.effective(config,policy.globalPrecedence)
    if not effective then return nil,error end
    config=effective.config
    local domains,regions=config.domains,config.regions
    local function allowed(domain) return domains==nil or contains(domains,domain) end
    local active={sourceId=partition.sourceId,signature=partition.signature,manifest=copy(partition.manifest,pulse),records=Json.array(),relations=Json.array(),roads=Json.array(),coverage=copy(partition.coverage,pulse)}
    local precedence=effective.precedence
    active.precedence=precedence; active.manifest.sourceClass="external_snapshot"; active.manifest.localGame=false
    active.manifest.enabled=true
    active.manifest.evidence="annotation"; active.manifest.applicability="unknown"
    active.manifest.fieldPrecedence=effective.fieldPrecedence
    active.manifest.selectedRegions=copy(regions,pulse)
    active.manifest.domains=copy(partition.domains,pulse); active.manifest.selectedDomains=copy(domains or partition.domains,pulse)
    local complete=builtin~=nil and regions==nil
    if builtin then active.relationDataSignature=partition.signature end
    if complete then
        for _,domain in ipairs(partition.domains or {}) do if not allowed(domain) then complete=false; break end end
        local view=builtinViews[builtin]
        if complete and view then
            active.records=view; active.recordSignature=partition.signature; active.relationData=builtin.relationData; active.roads=builtin.roads
            return active
        end
    end
    local ids,ownedIds={},{}
    for _,record in ipairs(partition.records or {}) do
        ownedIds[record.id]=true
        local selected={}; for _,domain in ipairs(record.domains or recordDomains(record,partition.manifest)) do if allowed(domain) then selected[domain]=true end end
        local any,full=false,false
        for domain in pairs(selected) do any=true; if domain~="labels" and domain~="classifications" and domain~="locations" then full=true end end
        if any and SourcePolicy.allowsRegion(regions,record) then
            local v
            if builtin then
                if full then v=record else v={}; for key,value in pairs(record) do v[key]=value end end
            else v=copy(record,pulse) end
            if v~=record then
                if not full then
                    local p=v.properties or {}; v.properties={}
                    if selected.classifications then for _,key in ipairs({"category","class","tags","classification"}) do v.properties[key]=p[key] end end
                    if selected.labels then v.properties.displayNames=p.displayNames end
                    if selected.locations then for _,key in ipairs({"regionId","region","address","buildingId","roomId"}) do v.properties[key]=p[key] end end
                    if selected.locations and v.kind=="location_class" then
                        for _,key in ipairs({"selector","targetKind","roomType"}) do v.properties[key]=p[key] end
                    end
                end
                if not selected.labels and not full then v.name=v.id; v.aliases=Json.array() end
                if not selected.locations and not selected.roads then
                    v.point=nil; v.approach=nil
                    if not builtin then for _,c in ipairs(v.claims or {}) do c.point=nil; c.locationId=nil; c.locationRef=nil end end
                end
                if not builtin then
                    for _,c in ipairs(v.claims or {}) do
                        c.sourceId=partition.sourceId; c.lineageId=partition.manifest.lineageId; c.evidence="annotation"; c.applicability=maps.applicability
                        if c.point then local value,error=point(c.point,partition.manifest,policy,maps,false); if not value then return nil,error end; c.point=value end
                    end
                    for _,key in ipairs({"point","approach"}) do if v[key] then
                        local value,error=point(v[key],partition.manifest,policy,maps,false)
                        if not value then return nil,error end
                        v[key]=value
                    end end
                end
            end
            active.records[#active.records+1]=v; ids[v.id]=true
        end
        pulse()
    end
    if complete then
        builtinViews[builtin]=active.records
        active.recordSignature=partition.signature
        active.relationData=builtin.relationData; active.roads=builtin.roads
        return active
    end
    if builtin then
        local selected={}
        for _,domain in ipairs(domains or partition.domains or {}) do selected[domain]=true end
        active.relationData=builtin.relationData
        active.relationFilter={owned=ownedIds,selected=ids,domains=selected,regionsRestricted=regions~=nil}
    end
    for _,relation in ipairs(partition.relations or {}) do
        if (ids[relation.from] or regions==nil and not ownedIds[relation.from]) and (ids[relation.to] or regions==nil and not ownedIds[relation.to])
            and (not relation.domain or allowed(relation.domain)) then active.relations[#active.relations+1]=builtin and relation or copy(relation,pulse) end
        pulse()
    end
    if allowed("roads") then for _,road in ipairs(partition.roads or {}) do
        if contains(road.domains,"roads") and SourcePolicy.allowsRegion(regions,road) then
            for _,p in ipairs(road.points or {}) do local value,error=point(p,partition.manifest,policy,maps,true); if not value then return nil,error end; pulse() end
            active.roads[#active.roads+1]=copy(road,pulse)
        end
        pulse()
    end end
    return active
end
function Packs.refreshJob(manifests,previous,policy)
    policy=policy or {}; previous=previous or {}
    local reading
    local job=Scheduler.job("snapshot-records",6,"installed-packs",function(pulse,currentBudget)
        local partitions,cache,ledger,roads,checks=Json.array(),{},Json.array(),Json.array(),copy(policy.checks or {},pulse)
        local cacheChanges={}
        local totalBytes=0; local now=finite(policy.nowMs) and policy.nowMs or 0; local maxBytes=math.min(policy.maxBytes or 8388608,8388608)
        local function read(m,path)
            local sourceMaximum=math.min(maxBytes,m.cache.maxBytes or maxBytes)
            if policy.readModFileJob then
                reading=policy.readModFileJob(m.modId,path,sourceMaximum)
                while true do
                    local result=reading.step(64,currentBudget())
                    if result.done then reading=nil; if result.error then return nil,result.error end; return result.result and result.result.text,result.result and result.result.error end
                    coroutine.yield()
                end
            end
            if not policy.readModFile then return nil,"Installed snapshot reader is unavailable" end
            return policy.readModFile(m.modId,path,sourceMaximum)
        end
        local candidates,listed={},{}
        for _,m in ipairs(manifests or {}) do candidates[#candidates+1]=m; listed[m.providerId]=true end
        for id,partition in pairs(previous) do
            local m=object(partition) and partition.manifest
            if sourceId(id) and object(m) and m.providerId==id and object(m.cache) and m.cache.retentionAllowed==true
                and m.accessStatus=="approved" and not contains(policy.revoked,id) then
                cache[id]=builtinSnapshot(policy,m,partition) and cacheDescriptor(partition,pulse) or copy(partition,pulse)
                if not listed[id] then candidates[#candidates+1]=m end
            end
            if contains(policy.revoked,id) then checks[id]=nil end
        end
        local seen={}
        for mi,m in ipairs(candidates) do
            local id=m.providerId; local config=policy.config and policy.config[id] or {}
            local rejected=(policy.quarantined or {})[id]
            local old=cache[id]
            if rejected and old then m=old.manifest end
            local effective,policyError=SourcePolicy.effective(config,policy.globalPrecedence)
            local enabled=policy.enabled==true and config.enabled==true or type(policy.enabled)=="table" and policy.enabled[id]==true
            if policy.enabled==nil then enabled=config.enabled==true end
            if config.enabled==false then enabled=false end
            local valid,validationError,category=validate(m,policy.build); local maps,mapError
            if valid then maps,mapError=mapState(m,policy) end
            if seen[id] then valid=nil; validationError="Duplicate provider identity in refresh" end
            seen[id]=true
            if category=="revoked" or contains(policy.revoked,id) then
                if cache[id]~=nil or checks[id]~=nil then cacheChanges[id]=true end
                cache[id]=nil; checks[id]=nil
            end
            old=cache[id]
            local entry={id=id,name=m.name or id,enabled=enabled,status=enabled and (old and "cached" or "not_loaded") or "disabled",accessStatus=valid and "approved" or "blocked",
                knownRegions=Json.array(),regionRestrictionReason="Region identifiers are available after a valid snapshot is loaded.",
                lineageId=m.lineageId,datasetVersion=old and old.manifest.datasetVersion or m.datasetVersion,datasetDate=old and old.manifest.effectiveDate or m.effectiveDate,
                attribution=m.attribution,license=m.license,manifest=m,availableDomains=copy(m.domains or old and old.domains or {},pulse),domains=copy(config.domains or m.domains or old and old.domains or {},pulse)}
            entry.fieldKeys=copy(SourcePolicy.fieldKeys,pulse);entry.fieldChoices=copy(SourcePolicy.fieldChoices,pulse)
            if effective then
                entry.effectiveFieldPrecedence=effective.fieldModes;entry.fieldRanks=effective.fieldPrecedence;entry.fieldPolicyOrigins=effective.fieldOrigins
                entry.regionsRestricted=effective.config.regions~=nil;entry.effectiveAllowedRegions=copy(effective.config.regions,pulse)
            end
            ledger[#ledger+1]=entry
            local shouldRead,state=due(valid and m or {},checks[id] or old,policy,config,id,now)
            if config.domains and array(config.domains,64)==0 then shouldRead=false end
            for key,value in pairs(state) do entry[key]=value end
            local blocked=not valid or not maps or policyError~=nil or rejected and (not old or old.validated~=true) or contains(policy.revoked,id)
            if blocked then entry.status="quarantined"; entry.reason=validationError or mapError or policyError or rejected and old and old.validated~=true and "The retained snapshot has not passed validation." or rejected or (policy.revoked or {})[id] or "Snapshot is quarantined"
            elseif rejected then
                entry.status=enabled and "stale" or "disabled"; entry.reason=rejected
            elseif enabled and shouldRead then
                cacheChanges[id]=true
                local records,relations,sourceRoads,hashes,recordIds,roadIds=Json.array(),Json.array(),Json.array(),{},{},{}
                local failure
                local builtin=builtinSnapshot(policy,m)
                if builtin then records,sourceRoads=builtin.records,builtin.roads end
                local function add(inputs,isRoads)
                    if not array(inputs,100000) then failure="Snapshot records must be a bounded array"; return end
                    for _,raw in ipairs(inputs) do
                        if #records+#sourceRoads>=100000 then failure="Snapshot record limit exceeded"; return end
                        local isRoad=isRoads or object(raw) and (raw.kind=="road" or raw.kind=="street" or raw.type=="Feature" and object(raw.geometry) and raw.geometry.type=="LineString")
                        local v,error
                        if isRoad then v,error=normalizedRoad(raw,m,#sourceRoads+1,policy,maps,pulse) else v,error=normalizedRecord(raw,m,#records+1,policy,maps,pulse) end
                        if not v then failure=error; return end
                        local ids=isRoad and roadIds or recordIds
                        if ids[v.id] then failure="Duplicate snapshot entity ID"; return end
                        ids[v.id]=true
                        if isRoad then sourceRoads[#sourceRoads+1]=v else records[#records+1]=v end
                        pulse()
                    end
                end
                if not builtin then
                    if m.records then add(m.records) end
                    if m.roads then add(m.roads,true) end
                    for _,segment in ipairs(m.segments or {}) do
                        if failure then break end
                        local path=object(segment) and segment.path or segment
                        if type(path)~="string" or not path:match("^media/knoxatlas/[%w_/%-%.]+%.json$") or path:find("..",1,true) then failure="Unsafe snapshot segment path"; break end
                        local bytes,error=read(m,path)
                        if type(bytes)~="string" then failure=error or "Snapshot segment missing"; break end
                        local sourceMaximum=math.min(maxBytes,m.cache.maxBytes or maxBytes)
                        local encoded,encodingError=Text.toBytes(bytes,sourceMaximum,pulse)
                        if not encoded then failure=encodingError; break end
                        totalBytes=totalBytes+#encoded
                        if totalBytes>(policy.totalBytes or 33554432) then failure="Snapshot read budget exceeded"; break end
                        local checksum=Json.checksum(bytes,pulse); hashes[#hashes+1]=checksum
                        if object(segment) and segment.checksum and checksum~=segment.checksum then failure="Snapshot checksum mismatch"; break end
                        local data,decodeError=decode(bytes,sourceMaximum,currentBudget)
                        if not data then failure=decodeError; break end
                        if object(data) and (data.records or data.features or data.pages or data.roads or data.relations) then
                            local values=data.records or data.features or data.pages
                            if values then add(values) end
                            if data.roads then add(data.roads,true) end
                            if not array(data.relations or {},100000) then failure="Invalid snapshot relations"; break end
                            for ri,raw in ipairs(data.relations or {}) do
                                if not object(raw) or not text(raw.id) or not text(raw.from) or not text(raw.to) or not text(raw.kind,64) then failure="Invalid snapshot relation"; break end
                                local relation=copy(raw,pulse)
                                local cs,error=claims(relation.claim and {relation.claim} or {},m,"relation:"..ri,maps,nil,pulse,policy)
                                if not cs then failure=error; break end
                                relation.claim=cs[1]; relation.sourceId=id; relation.lineageId=m.lineageId; relations[#relations+1]=relation; pulse()
                            end
                        else add(data) end
                    end
                end
                if not failure and #records+#sourceRoads==0 then failure="Empty snapshot is not a valid replacement" end
                if not failure and old and text(old.manifest.effectiveDate,2048) and text(m.effectiveDate,2048) and m.effectiveDate<old.manifest.effectiveDate then failure="Older effective dataset rejected; retained the newer valid snapshot" end
                local attempts=math.min(7,((checks[id] or {}).failureCount or 0)+1)
                checks[id]={checkedAtMs=old and old.checkedAtMs,lastAttemptAtMs=now,lastError=failure,
                    failureCount=failure and attempts or 0,retryAtMs=failure and now+math.min(3600000,60000*2^(attempts-1)) or nil}
                if failure then
                    entry.status="error"; entry.reason=failure; entry.stale=old~=nil
                    if old then old.lastAttemptAtMs=now; old.lastError=failure end
                else
                    local domains,known,unclassified=builtin and builtin.domains or Json.array(),{},0
                    if not builtin then
                        for _,values in ipairs({records,sourceRoads}) do for _,record in ipairs(values) do
                            if #record.domains==0 then unclassified=unclassified+1 end
                            for _,domain in ipairs(record.domains) do
                            if not known[domain] then domains[#domains+1]=domain; known[domain]=true end
                        end; pulse() end end
                    end
                    local coverage=builtin and copy(builtin.coverage,pulse) or {state="snapshot",effectiveDate=m.effectiveDate,domains=domains,complete=false,unclassifiedRecords=unclassified}
                    if not m.domains then coverage.reason="Manifest domain coverage is undeclared; domains were derived from records" end
                    if unclassified>0 then coverage.domainGap="Records outside declared domain coverage are retained but do not contribute" end
                    cache[id]={sourceId=id,signature=builtin and builtin.signature or tostring(m.manifestChecksum or "manifest")..":"..m.datasetVersion..":"..table.concat(hashes,":"),manifest=copy(m,pulse),
                        records=records,relations=relations,relationData=builtin and builtin.relationData or nil,roads=sourceRoads,domains=domains,coverage=coverage,checkedAtMs=now,lastAttemptAtMs=now,validated=true}
                    checks[id].checkedAtMs=now
                    entry.status=old and cache[id].signature==old.signature and "not_modified" or "ready"; entry.stale=false
                    entry.datasetVersion=m.datasetVersion; entry.datasetDate=m.effectiveDate; entry.availableDomains=copy(domains,pulse)
                end
            elseif enabled and entry.cooldown then entry.status="cooldown"; entry.reason="Provider minimum check interval has not elapsed"
            elseif enabled and entry.clockRollback then entry.status="clock_wait"; entry.reason="Clock is earlier than the last provider check; check is deferred"
            elseif enabled and entry.backoff then entry.status="backoff"; entry.reason="Automatic snapshot retry is deferred after a failed check" end
            local retained=cache[id]
            if rejected and retained then
                local attempts=math.min(7,((checks[id] or {}).failureCount or 0)+1)
                checks[id]={checkedAtMs=retained.checkedAtMs,lastAttemptAtMs=now,lastError=rejected,
                    failureCount=attempts,retryAtMs=now+math.min(3600000,60000*2^(attempts-1))}
                cacheChanges[id]=true; entry.stale=true
            end
            if retained then
                for _,key in ipairs({"lineageId","datasetVersion","attribution","license"}) do entry[key]=retained.manifest[key]; pulse() end
                entry.datasetDate=retained.manifest.effectiveDate
                entry.coverage=copy(retained.coverage,pulse)
                local regionCoverage
                entry.knownRegions,regionCoverage=SourcePolicy.knownRegions(retained,pulse)
                entry.knownRegionsPartial=regionCoverage.partial
                entry.regionRestrictionReason=regionCoverage.reason or (#entry.knownRegions==0 and "This source declares no unambiguous record region identifiers. Restricted policies exclude unknown regions." or nil)
                entry.regionIdentityReason="regionId, properties.regionId and properties.region are exact aliases. Conflicting or invalid aliases leave the record region unknown."
                entry.checkedAtMs=retained.checkedAtMs; entry.lastAttemptAtMs=retained.lastAttemptAtMs
                entry.recordCount=#(retained.records or {}); entry.relationCount=#(retained.relations or {})+(retained.relationData and retained.relationData.count or 0); entry.roadCount=#(retained.roads or {}); entry.contentHash=retained.signature
                local _,retainedError=validate(retained.manifest,policy.build); local retainedMaps,retainedMapError=mapState(retained.manifest,policy)
                local activeSnapshot,contributionError
                if enabled and not blocked and not retainedError and retainedMaps then
                    local active,error=activePartition(retained,config,policy,pulse,retainedMaps,builtinSnapshot(policy,retained.manifest,retained))
                    if active then
                        entry.coverage=copy(active.coverage,pulse); activeSnapshot=true
                        partitions[#partitions+1]=active; for _,road in ipairs(active.roads) do roads[#roads+1]=road; pulse() end
                    else entry.status="error"; entry.reason=error; contributionError=error end
                elseif enabled and not blocked then entry.status="quarantined"; entry.reason=retainedError or retainedMapError end
                if rejected then
                    entry.retainedSnapshot={lineageId=retained.manifest.lineageId,datasetVersion=retained.manifest.datasetVersion,
                        attribution=retained.manifest.attribution,license=retained.manifest.license,datasetDate=retained.manifest.effectiveDate,
                        coverage=copy(entry.coverage,pulse),contentHash=retained.signature,checkedAtMs=retained.checkedAtMs,
                        contributionState=activeSnapshot and "active" or "inspection",
                        reason=not activeSnapshot and (not enabled and "This source is disabled." or contributionError or retainedError or retainedMapError or entry.reason) or nil}
                end
            end
            if checks[id] then entry.lastAttemptAtMs=checks[id].lastAttemptAtMs end
            local history=checks[id] or retained
            if history then
                entry.nextAllowedAtMs=(history.lastAttemptAtMs or now)+entry.minimumIntervalSeconds*1000
                entry.nextCheckAtMs=(history.checkedAtMs or now)+entry.effectiveIntervalHours*3600000
                entry.lastError=history.lastError
                entry.retryAtMs=history.retryAtMs
                if history.lastError and entry.status=="cached" then entry.stale=true; entry.status="stale"; entry.reason=history.lastError end
            end
            pulse(mi/math.max(1,#candidates))
        end
        for id in pairs(previous) do if cache[id]==nil then cacheChanges[id]=true end end
        return {partitions=partitions,cache=cache,ledger=ledger,bytesRead=totalBytes,roads=roads,checks=checks,cacheChanges=cacheChanges}
    end)
    local cancel=job.cancel
    job.cancel=function() if reading and reading.cancel then reading.cancel(); reading=nil end; cancel() end
    return job
end
return Packs
