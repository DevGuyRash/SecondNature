local Tables=require "KnoxAtlas/Tables"
local Catalog=require "KnoxAtlas/Catalog"
local CatalogComposition=require "KnoxAtlas/CatalogComposition"
local Query=require "KnoxAtlas/Query"
local Routing=require "KnoxAtlas/Routing"
local Navigation=require "KnoxAtlas/Navigation"
local Memory=require "KnoxAtlas/Memory"
local Learning=require "KnoxAtlas/Learning"
local TravelTracker=require "KnoxAtlas/TravelTracker"
local Risk=require "KnoxAtlas/Risk"
local Settings=require "KnoxAtlas/Settings"
local Scheduler=require "KnoxAtlas/Scheduler"
local Packs=require "KnoxAtlas/Packs"
local LocationBindings=require "KnoxAtlas/LocationBindings"
local BuiltinSnapshots=require "KnoxAtlas/BuiltinSnapshots"
local Json=require "KnoxAtlas/Json"
local App={}
App.__index=App

local function copy(value,seen)
    if type(value)~="table" or value==Json.null then return value end
    seen=seen or {}; if seen[value] then return seen[value] end
    local out={}; seen[value]=out
    for key,item in pairs(value) do out[key]=copy(item,seen) end
    return setmetatable(out,getmetatable(value))
end

local function embeddedGameSource(manifest)
    return manifest and manifest.modId=="KnoxAtlas" and manifest.providerId=="pz_base_42_21"
end

local function keys(map)
    local out={}; for key in pairs(map or {}) do out[#out+1]=key end; table.sort(out); return out
end

local function entityPoint(entity)
    if not entity then return nil end
    local p=entity.point
    for _,claim in ipairs(entity.claims or {}) do
        local q=claim.applicability~="incompatible" and claim.point
        if q then
            if p and (p.x~=q.x or p.y~=q.y or p.z~=q.z or p.mapId~=q.mapId) then return nil end
            p=q
        end
    end
    return p
end

local function settingSnapshot(values)
    local out={}
    for key,value in pairs(values) do
        if key:sub(1,6)=="route." or key:sub(1,8)=="vehicle." or key:sub(1,11)=="navigation." then out[key]=value end
    end
    out.objective=values["route.objective"]
    out.surfaceRule=values["route.surface"]
    out.avoidHighways=values["route.highways"]=="prefer_avoid" and "prefer" or values["route.highways"]
    return out
end

local function routeRequestSettings(app)
    local values=settingSnapshot(app.settings)
    for key,value in pairs(app.plan and app.plan.settings or {}) do values[key]=value end
    values.mapReveal=app.settings["map.reveal"]
    return assert(Json.encode(values))
end

local function queryUsesRoute(ast)
    if type(ast)~="table" then return false end
    if ast.type=="group" and ast.within=="route" then return true end
    if ast.child and queryUsesRoute(ast.child) then return true end
    for _,child in ipairs(ast.children or {}) do if queryUsesRoute(child) then return true end end
    return false
end

local function queryUsesRegex(ast)
    if type(ast)~="table" then return false end
    if ast.type=="predicate" and ast.op=="matches" then return true end
    if ast.child and queryUsesRegex(ast.child) then return true end
    for _,child in ipairs(ast.children or {}) do if queryUsesRegex(child) then return true end end
    return false
end

local function preference(app,key,plan)
    local settings=(plan or app.plan or {}).settings or {}
    if settings[key]~=nil then return settings[key] end
    return app.settings[key]
end

local function selectedList(app,ids)
    local result={}
    for _,id in ipairs(ids or app.selectionOrder) do
        local entity=app.selected[id] or app.catalog.entitiesById[id]
        if entity then result[#result+1]=entity end
    end
    return result
end

local function selectable(app,id,catalog,rows)
    local entity=(catalog or app.catalog).entitiesById[id]
    if not entity then return nil end
    local row=(rows or app.resultRowsById or {})[id]
    if not row or not row.locationCandidates then return entity end
    local value=copy(entity)
    value.locationCandidates=copy(row.locationCandidates); value.locations=copy(row.locations)
    value.locationsComplete=row.locationsComplete; value.requiresLocationChoice=row.requiresLocationChoice
    return value
end

function App.new(bridge,storage,savedSettings)
    savedSettings=savedSettings or {}
    local self=setmetatable({bridge=bridge,storage=storage,globalStore=savedSettings.globalStore,publicStore=savedSettings.publicStore,
        prefs={global=savedSettings.global or {},world={},session={}},revision=0,idCounter=0,
        partitions={},packPartitions={},packCache={},packChecks={},packRoads={},nativeRoads={},sources={},sourceConfig={},waypoints={},annotations={},library={},collections={},searches={},
        catalog={revision=0,signature="empty",entitiesById={},ids={},postings={},spatial={},relationsByFrom={},coverage={},sources={}},
        selected={},selectionOrder={},shownIds={},selectionSnapshot=nil,queryText="",results={rows={},total=0,unknown=0,facets={},entityIds={}},
        mode="Explore",undoStack={},redoStack={},dirtyKinds={},diagnosticMessages={},roads={},
        lastSampleMs=-10000,lastPublishMs=-10000,lastSaveMs=0,lastPackCheck=0,indexDirty=false,indexBusy=false,
        mapRetries=0,running=true,nativePending=true},App)
    self.scope=bridge:scope(self.prefs.global["privacy.profile"])
    bridge.scopeId=self.scope.id
    self.scheduler=Scheduler.new(function() return self.bridge:wallNow() end)
    local function load(kind)
        local value,status=storage:load(kind)
        if status and status.readOnly then self:_error("Storage",kind.." uses a newer schema and is read-only") end
        return value
    end
    local prefs=load("settings"); self.prefs.world=prefs and prefs.values or {}
    self.settings,self.settingOrigins,self.settingErrors=Settings.resolve(self.prefs.global,self.prefs.world,self.prefs.session)
    if self.publicStore and self.publicStore.configure then
        self.publicStore:configure({cacheMiB=self.settings["storage.cacheMiB"]})
        self.scheduler:submit(self.publicStore:enforcePublicJob(),function(_,error) if error then self:_error("Public cache",error) end end)
    end
    local wp=load("waypoints"); self.waypoints=wp and wp.records or {}
    local annotations=load("annotations"); self.annotations=annotations and annotations.values or {}
    local lib=load("library"); self.library=lib and lib.plans or {}
    local draft=load("draft"); self.plan=draft and draft.plan
    if self.plan and not Routing.validatePlan(self.plan) then self:_error("Draft","Invalid route draft retained on disk; not activated"); self.plan=nil end
    local execution=load("execution"); self.execution=execution and execution.execution
    if self.execution then self.execution.status="paused" end
    local memory=load("memory"); self.memory=Memory.new(memory and memory.state,self:_memoryOptions())
    local learning=load("learning"); self.revisitModel=learning and learning.revisit; self.travelModel=learning and learning.travel
    self.travel=TravelTracker.new(self.travelModel)
    local risk=load("risk"); self.risk=Risk.new(risk and risk.state)
    self:_checkRiskScope()
    local collections=load("collections"); self.collections=collections and collections.values or {}
    local searches=load("searches"); self.searches=searches and searches.values or {}
    local sources=load("sources"); self.sourceConfig=sources and sources.values or {}
    for _,config in pairs(self.sourceConfig) do
        if type(config.domains)=="table" and not Json.isArray(config.domains) and not Tables.any(config.domains) then config.domains=nil end
    end
    local queryState=load("query_state")
    if self.settings["search.rememberFilters"] and queryState then self.queryText=queryState.text or ""; self.queryScope=queryState.scope end
    if self.publicStore then
        local packs=self.publicStore:load("public_packs")
        self.packCache=packs and packs.cache or {}; self.packChecks=packs and packs.checks or {}
    end
    local profile=load("profile")
    local clock=bridge:clock()
    if profile and profile.lastGameHours and clock.gameHours and clock.gameHours+0.01<profile.lastGameHours then
        self.memory=Memory.new(); self.execution=nil; self.revisitModel=nil; self.travelModel=nil
        self.profileNeedsReview=true
        self.status="World time moved behind the saved history. Choose a separate Atlas profile before recording new observations."
    else self.status=self.scope.warning or "Indexing active game definitions" end
    self:_privatePartitions()
    self:_queueLocalCatalog()
    self:refreshSources("on_load")
    self:publish()
    return self
end

function App:_error(domain,message)
    local text=domain..": "..tostring(message)
    self.status=text
    if self.diagnosticMessages[#self.diagnosticMessages]~=text then
        self.diagnosticMessages[#self.diagnosticMessages+1]=text
        if #self.diagnosticMessages>32 then table.remove(self.diagnosticMessages,1) end
        print("KnoxAtlas "..text)
    end
end

function App:_id(prefix)
    self.idCounter=self.idCounter+1
    return prefix.."-"..tostring(self.bridge:clock().wallMs or 0).."-"..self.idCounter
end

function App:_memoryOptions()
    local values=self.settings or Settings.defaults()
    return {itemDetail=values["memory.itemDetail"],observationLog=values["privacy.observationLog"],
        learning=values["privacy.learning"],inference=values["respawn.inference"],
        retentionDays=values["storage.retentionDays"],aggregateDays=values["storage.aggregateDays"],
        observationMiB=values["storage.observationMiB"],aggregateMiB=values["storage.aggregateMiB"],
        directProperties=values["respawn.directProperties"],estimateDisplay=values["respawn.display"],notificationHours=values["respawn.notificationHours"],
        dwellMs=(values["memory.dwellSeconds"] or 1)*1000,reminders=values["memory.reminders"],
        includeNatural=values["memory.natural"],includeVehicles=values["memory.vehicles"],includeCorpses=values["memory.corpses"],
        includeBags=values["memory.bags"],excludeOwnStorage=values["memory.excludeOwnStorage"],
        contamination=values["respawn.contamination"],maxHypotheses=values["respawn.maxHypotheses"]}
end

function App:_privatePartitions(manualChanged)
    if manualChanged or not self.partitions.private then
        self.privateVersion=(self.privateVersion or 0)+1
        local privateRecords=copy(self.waypoints)
        for id,annotation in pairs(self.annotations) do
            privateRecords[#privateRecords+1]={id=id,kind=annotation.kind,name=annotation.name,properties={tags=copy(annotation.tags),pinned=annotation.pinned},
                claims={{id="annotation:"..id,sourceId="knoxatlas:private",lineageId=self.scope.id,evidence="annotation",
                    point=copy(annotation.point),applicability="matched",certainty="user_annotation"}}}
        end
        self.partitions.private={sourceId="knoxatlas:private",signature="private-"..self.privateVersion,
            manifest={providerId="knoxatlas:private",lineageId=self.scope.id,sourceClass="private",enabled=true},
            records=privateRecords,relations={},coverage={state="private_annotations"}}
    end
    local signature="memory-"..self.memory.state.revision
    if not self.partitions.memory or self.partitions.memory.signature~=signature then
        self.partitions.memory={sourceId="knoxatlas:private-memory",signature=signature,
            manifest={providerId="knoxatlas:private-memory",lineageId=self.scope.id,sourceClass="private",enabled=true},
            records=self.memory:records(),relations={},coverage={state="personal_observations"}}
    end
    self.indexDirty=true
end

function App:_queueLocalCatalog(rebuild)
    local job
    local revision=rebuild and self.bridge.mapRevision
    local function publish(partition)
        if self.nativeJob~=job then return end
        if revision then partition.signature=partition.signature..":rebuild:"..revision end
        self.partitions.local_game=partition; self.indexDirty=true
        self:_refreshLocationBindings(); self:_queueIndex()
    end
    job=self.bridge:catalogJob(publish)
    self.nativeJob=job; self.nativePending=true
    self.scheduler:submit(job,function(partition,failure)
        if self.nativeJob~=job then return end
        self.nativePending=false
        if failure then self:_error("Local atlas",failure); self:runQuery()
        else publish(partition) end
        self.nativeJob=nil; self:publish()
    end)
end

function App:_catalogPolicy()
    local providers,access={},{}
    for key,value in pairs(self.settings) do if key:sub(1,10)=="providers." then providers[key]=value end end
    for _,source in ipairs(self.sources) do access[source.id]=source.accessStatus end
    local accessPolicy=Json.checksum(assert(Json.encode({config=self.sourceConfig,providers=providers,access=access,maps=self.scope.maps})))
    return accessPolicy..":"..tostring(self.publicAvailability or 0),accessPolicy
end

local function catalogInput(partitions,configuration)
    local values={configuration}
    for _,partition in ipairs(partitions) do
        values[#values+1]=partition.sourceId.."="..tostring(partition.signature)..":"..tostring(partition)
    end
    return table.concat(values,"|")
end

function App:_publishCatalog(catalog)
    if catalog==self.catalog then return end
    self.catalog=catalog
    if self.inspector and self.inspector.kind=="entity" then
        local entity=catalog.entitiesById[self.inspector.entity.id]
        self.inspector=entity and {kind="entity",entity=entity} or nil
    end
    self.status=self.profileNeedsReview and "History recording is paused. Choose a separate Atlas profile after the world clock moved backwards."
        or self.nativePending and "Indexing active game definitions" or self.scope.warning or "Local atlas ready"
    self:runQuery()
end

function App:_queueIndex()
    if self.erasingProfile or self.purgeFailed then return end
    local configuration=tostring(self.settings["storage.ramMiB"])..":"..tostring(self.settings["search.maxFieldBytes"])
    local lanes=self.catalogLanes
    if not lanes or lanes.configuration~=configuration then
        for _,key in ipairs({"catalog-private","catalog-public","catalog-compose"}) do self.scheduler:cancel(key) end
        lanes={configuration=configuration,private={},public={}}
        self.catalogLanes=lanes; self.indexDirty=true
    end
    if not self.indexDirty then return end
    self.indexDirty=false
    local policy,accessPolicy=self:_catalogPolicy()
    if lanes.policy and lanes.policy~=policy then
        self.scheduler:cancel("catalog-public"); self.scheduler:cancel("catalog-compose")
        lanes.public={}; lanes.composeBusy=false; lanes.published=nil
        lanes.publicBlocked=lanes.publicBlocked or lanes.accessPolicy~=accessPolicy
        self.scheduler:cancel("search"); self.queryEpoch=(self.queryEpoch or 0)+1; self.searchPending=false
        self.lastValidResults=nil; self.results={rows={},entityIds={},total=0,unknown=0,facets={}}
        local safe=lanes.private.ready or {signature="policy-pending:"..policy,ids={},entitiesById={},postings={},coverage={partial=true},sources={}}
        if safe==self.catalog then self:runQuery() else self:_publishCatalog(safe) end
    end
    lanes.policy=policy; lanes.accessPolicy=accessPolicy
    local privateInputs,publicInputs={},{}
    for _,key in ipairs(keys(self.partitions)) do
        local partition=self.partitions[key]
        if key=="private" or key=="memory" then privateInputs[#privateInputs+1]=partition
        else publicInputs[#publicInputs+1]=partition end
    end
    if not lanes.publicBlocked then
        for _,key in ipairs(keys(self.packPartitions)) do publicInputs[#publicInputs+1]=self.boundPackPartitions and self.boundPackPartitions[key] or self.packPartitions[key] end
    end
    local privateInput=catalogInput(privateInputs,configuration)
    local publicInput=catalogInput(publicInputs,configuration..":"..policy)
    local total=self.settings["storage.ramMiB"]*1048576
    local private=lanes.private
    local public=lanes.public
    local ready=private.ready
    local allowance=CatalogComposition.allowance(ready,total)
    if lanes.publicAllowance then allowance=math.min(allowance,lanes.publicAllowance) end
    if public.ready and public.ready.resources.accountedBytes>allowance then
        public.ready=nil; public.input=nil; lanes.published=nil
        lanes.budgetLimited=true
    end
    local base=self.packPartitions.pz_base_42_21
    if ready and not lanes.publicBlocked and (not public.ready or #public.ready.ids==0)
        and base and (not self.sourceConfig.pz_base_42_21 or self.sourceConfig.pz_base_42_21.enabled~=false) then
        local prepared=BuiltinSnapshots.preparedCatalog(base,
            {metadataMiB=self.settings["storage.ramMiB"],textBytes=self.settings["search.maxFieldBytes"]})
        if prepared and prepared.resources.accountedBytes<=allowance then
            self.scheduler:cancel("catalog-public"); self.scheduler:cancel("catalog-compose")
            public={ready=prepared,input="prepared-seed:"..catalogInput({base},configuration..":"..policy)}
            lanes.public=public; lanes.composeBusy=false; lanes.published=nil
        end
    end
    local pair=ready and ready.signature.."|"..(public.ready and public.ready.signature or "none")..":"..tostring(lanes.budgetLimited)
    if ready and not lanes.composeBusy and pair~=lanes.published then
        lanes.composeBusy=true
        local capturedPublic=public.ready
        local job=CatalogComposition.job(ready,capturedPublic,{metadataMiB=self.settings["storage.ramMiB"],budgetLimited=lanes.budgetLimited})
        self.scheduler:submit(job,function(result,failure)
            if self.catalogLanes~=lanes or lanes.public~=public or lanes.policy~=policy then return end
            lanes.composeBusy=false
            if failure then self:_error("Index composition",failure); lanes.published=pair
            elseif private.ready==ready and public.ready==capturedPublic then
                if result.budgetLimited then
                    public.ready=nil; public.input=nil; lanes.published=nil; lanes.budgetLimited=true
                    lanes.publicAllowance=math.max(0,total-ready.resources.accountedBytes-result.compositionBytes-4096)
                else
                    lanes.published=pair; self:_publishCatalog(result.catalog)
                end
            end
            self.indexDirty=true; self:_queueIndex(); self:publish()
        end)
    end
    if not private.busy and not lanes.composeBusy and private.input~=privateInput and private.failedInput~=privateInput then
        private.busy=true
        local job=Catalog.buildJob(privateInputs,ready,{metadataMiB=self.settings["storage.ramMiB"],
            textBytes=self.settings["search.maxFieldBytes"],byteAllowance=total-65536})
        job.key="catalog-private"; job.priority=3
        self.scheduler:submit(job,function(catalog,failure)
            if self.catalogLanes~=lanes then return end
            private.busy=false
            if failure then private.failedInput=privateInput; self:_error("Private index",failure)
            else private.ready=catalog; private.input=privateInput end
            self.indexDirty=true; self:_queueIndex(); self:publish()
        end)
    end
    if ready and not public.busy and not lanes.publicBlocked and allowance>=8192
        and public.input~=publicInput and public.failedInput~=publicInput then
        public.busy=true
        local job=Catalog.buildJob(publicInputs,public.ready,{metadataMiB=self.settings["storage.ramMiB"],
            textBytes=self.settings["search.maxFieldBytes"],byteAllowance=allowance})
        job.key="catalog-public"; job.priority=5
        self.scheduler:submit(job,function(catalog,failure)
            if self.catalogLanes~=lanes or lanes.public~=public or lanes.policy~=policy then return end
            public.busy=false
            if failure then public.failedInput=publicInput; self:_error("Public index",failure)
            else public.ready=catalog; public.input=publicInput end
            self.indexDirty=true; self:_queueIndex(); self:publish()
        end)
    elseif ready and allowance<8192 then lanes.budgetLimited=true end
    self.indexBusy=private.busy or public.busy or lanes.composeBusy or false
end

function App:runQuery(text,scope)
    self.queryEpoch=(self.queryEpoch or 0)+1
    local epoch=self.queryEpoch
    self.scheduler:cancel("search")
    self.searchPending=false
    if self.lastValidResults then self.results=self.lastValidResults
    elseif self.results.pending then self.results={rows={},entityIds={},total=0,unknown=0,facets={}} end
    if text~=nil then self.queryText=text end
    if scope then self.queryScope=copy(scope) end
    local ast,error=Query.parse(self.queryText)
    if not ast then self.queryError=error; self.results=self.lastValidResults or self.results; self:publish(); return false,error end
    if not self.settings["search.regex"] and queryUsesRegex(ast) then
        self.queryError="Regular expression search is disabled in Atlas settings"; self:publish(); return false,self.queryError
    end
    self.queryError=nil; self.queryAst=ast
    self.dirtyKinds.query_state=true
    local signature=self.catalog.signature
    local scopeValue=copy(self.queryScope or {kind=self.settings["search.scope"] or "entity"})
    scopeValue.nowGameHours=self.bridge:clock().gameHours
    if self.calculation and self.plan and (scopeValue.kind=="route" or queryUsesRoute(ast)) then
        local geometry={}
        for _,leg in ipairs(self.calculation.legs or {}) do
            for _,p in ipairs(leg.geometry or {}) do geometry[#geometry+1]=p end
        end
        scopeValue.route={id=self.plan.id,name=self.plan.name,points=geometry,width=30,mode="spatial"}
    end
    local limits={signature=tostring(self.revision)..":"..tostring(self.calculation and self.calculation.signature),
        maxResults=20000,maxMatches=100000,maxPatternBytes=self.settings["search.maxRegexBytes"],
        maxFieldBytes=self.settings["search.maxFieldBytes"],fuzzy=self.settings["search.fuzzy"],aliases=self.settings["search.aliases"],
        includeEntity=function(entity)
            if self.mode=="Memory" and entity.kind~="remembered_item" and entity.kind~="memory_container" and entity.kind~="memory_visit" then return false end
            if self.settings["map.reveal"]=="full" then return true end
            local p=entityPoint(entity)
            if not p then return true end
            for _,claim in ipairs(entity.claims or {}) do
                if claim.evidence=="observation" or claim.evidence=="annotation" and claim.sourceId=="knoxatlas:private" then return true end
            end
            return self.bridge:isExplored(p)
        end}
    self.searchPending=true
    local publishedFirst=false
    local job=Query.searchJob(self.catalog,ast,scopeValue,limits); job.key="search"; job.priority=2; job.stepBudget=1000
    self.scheduler:submit(job,function(result,failure)
        if epoch~=self.queryEpoch or signature~=self.catalog.signature then return end
        self.searchPending=false
        if failure then self.queryError=failure; self.results=self.lastValidResults or self.results else
            if self.nativePending then result.partial=true; result.countExact=false; result.reasons=result.reasons or {}; result.reasons[#result.reasons+1]="Native definitions are still indexing" end
            self.results=result; self.lastValidResults=result; self.queryError=nil
            self.resultRowsById={}
            for _,row in ipairs(result.rows or {}) do self.resultRowsById[row.id]=row end
        end
        self:publish()
    end,function(result)
        if publishedFirst or epoch~=self.queryEpoch or signature~=self.catalog.signature or not result or #(result.rows or {})==0 then return end
        publishedFirst=true; self.results=result; self.queryError=nil; self.resultRowsById={}
        for _,row in ipairs(result.rows) do self.resultRowsById[row.id]=row end
        self:publish()
    end)
    return true
end

function App:_refreshLocationBindings()
    local inputs={}
    for _,id in ipairs(keys(self.packPartitions)) do inputs[#inputs+1]=self.packPartitions[id] end
    local job=LocationBindings.job(inputs,self.partitions.local_game,self.scope.maps)
    if job.signature==self.bindingsInput then return end
    self.bindingsInput=job.signature; self.boundPackPartitions=nil
    local signature=job.signature
    self.scheduler:submit(job,function(result,error)
        if self.bindingsInput~=signature then return end
        if error then self:_error("Location classes",error); return end
        self.boundPackPartitions={}
        for _,partition in ipairs(result.partitions) do self.boundPackPartitions[partition.sourceId]=partition end
        self.bindingCoverage=result.coverage
        self.indexDirty=true; self:_queueIndex(); self:publish()
    end)
end

function App:refreshSources(reason,selectedSourceIds)
    self.sourceEpoch=(self.sourceEpoch or 0)+1
    local epoch=self.sourceEpoch
    self.sourceLoading=true; self.lastPackCheck=self.bridge:clock().wallMs or 0
    self.indexDirty=true; self:_queueIndex()
    self.scheduler:cancel("snapshot-records")
    local readFile=function(mod,path,maxBytes) return self.bridge:readModFile(mod,path,maxBytes) end
    self.scheduler:submit(Packs.discoverJob(self.bridge.mods,readFile,self.bridge.build),function(discovery,error)
        if epoch~=self.sourceEpoch then return end
        if error then self.sourceLoading=false; self:_error("Snapshot packs",error); return end
        self.packManifests=discovery.manifests; self.sources=discovery.ledger
        self.indexDirty=true; self:_queueIndex()
        local config=copy(self.sourceConfig)
        local checks=copy(self.packChecks)
        local enabled,embedded={},{}
        for _,manifest in ipairs(discovery.manifests) do
            local id=manifest.providerId
            if embeddedGameSource(manifest) then
                embedded[id]=true
                enabled[id]=not config[id] or config[id].enabled~=false
                config[id]=config[id] or {}
                config[id].enabled=enabled[id]; config[id].precedence=config[id].precedence or "fallback"
                if not self.packCache[id] then config[id].policy="on_load"; checks[id]=nil end
            else enabled[id]=self.settings["providers.enabled"] and config[id] and config[id].enabled==true or false end
        end
        for _,source in ipairs(self.sources) do
            source.localData=embedded[source.id] or false
            source.enabled=enabled[source.id]==true
            if source.accessStatus=="approved" then source.status=source.enabled and "loading" or "disabled" end
        end
        local policy={enabled=enabled,config=config,checks=checks,
            builtinSnapshot=BuiltinSnapshots.lookup,
            reason=reason or "manual",selectedSourceIds=selectedSourceIds,nowMs=self.bridge:clock().wallMs or 0,
            build=self.bridge.build,mapId=self.scope.maps,activeMaps=self.bridge.maps,revoked=discovery.revoked,quarantined=discovery.quarantined,
            globalPrecedence=self.settings["providers.precedence"],refreshPolicy=self.settings["providers.refreshPolicy"],
            intervalHours=self.settings["providers.intervalHours"],readModFile=readFile,
            maxBytes=math.min(self.settings["providers.maxPackMiB"] or 8,8)*1048576}
        if self.bridge.readModFileJob then policy.readModFileJob=function(mod,path,maximum) return self.bridge:readModFileJob(mod,path,maximum) end end
        self.scheduler:submit(Packs.refreshJob(discovery.manifests,self.packCache,policy),function(refresh,failure)
            if epoch~=self.sourceEpoch then return end
            self.sourceLoading=false
            if failure then self:_error("Snapshot packs",failure); return end
            if self.catalogLanes then self.catalogLanes.publicBlocked=false end
            self.packPartitions={}; self.packRoads={}
            self.packCache=refresh.cache or {}; self.packChecks=refresh.checks or {}
            local hidden={}
            if self.settings["providers.stalePolicy"]=="hide" then
                for _,source in ipairs(refresh.ledger) do if source.stale then hidden[source.id]=true end end
            end
            for _,partition in ipairs(refresh.partitions) do
                if not hidden[partition.sourceId] then
                    if embeddedGameSource(partition.manifest) then partition.manifest.sourceClass="game_snapshot" end
                    self.packPartitions[partition.sourceId]=partition
                    for _,road in ipairs(partition.roads or {}) do self.packRoads[#self.packRoads+1]=road end
                end
            end
            local byId={}
            for _,source in ipairs(refresh.ledger) do
                local saved=self.sourceConfig[source.id] or {}
                source.localData=embedded[source.id] or false
                source.intervalHours=saved.intervalHours or self.settings["providers.intervalHours"]
                source.precedence=saved.precedence or (source.localData and "fallback" or self.settings["providers.precedence"]=="local_first" and "fallback" or "supplementary")
                source.enabledDomains=copy(saved.domains or source.availableDomains or source.domains)
                byId[source.id]=source
            end
            for i,source in ipairs(self.sources) do if byId[source.id] then self.sources[i]=byId[source.id]; byId[source.id]=nil end end
            for _,source in pairs(byId) do self.sources[#self.sources+1]=source end
            self.lastPackCheck=self.bridge:clock().wallMs or 0
            self:_savePublicPacks()
            self:_refreshLocationBindings()
            self:_mergeRoads()
            self.indexDirty=true; self:_queueIndex(); self:publish()
        end)
    end)
end

function App:_savePublicPacks()
    if not self.publicStore then return end
    local retained,checks={},{}
    for id,partition in pairs(self.packCache) do
        local manifest=type(partition)=="table" and partition.manifest
        if type(manifest)=="table" and type(manifest.cache)=="table" and not embeddedGameSource(manifest)
            and manifest.accessStatus=="approved" and manifest.cache.retentionAllowed==true then
            retained[id]=partition; checks[id]=self.packChecks[id]
        end
    end
    self:_save("public_packs",{schema=1,cache=retained,checks=checks},self.publicStore)
end

local function roadInput(app,nativeSignature)
    local inputs={nativeSignature}
    for _,id in ipairs(keys(app.packPartitions)) do
        local partition=app.packPartitions[id]
        if #(partition.roads or {})>0 then inputs[#inputs+1]=id..":"..partition.signature end
    end
    return table.concat(inputs,"|")
end

function App:_mergeRoads()
    local native,snapshot=self.nativeRoads or {},self.packRoads or {}
    local signature=roadInput(self,self.nativeRoadSignature or self.scope.maps..":no-native-roads")
    if signature==self.roadInputs then return end
    self.roadInputs=signature
    local job=Scheduler.job("road-map-index",5,signature,function(pulse)
        local roads,byId,spatial={},{},{cellSize=1024,cells={},entries=0}
        for _,list in ipairs({native,snapshot}) do for _,road in ipairs(list) do
            if not byId[road.id] then
                roads[#roads+1]=road; byId[road.id]=road
                for i=2,#road.points do
                    local a,b=road.points[i-1],road.points[i]
                    local x0,x1=math.floor(math.min(a.x,b.x)/1024),math.floor(math.max(a.x,b.x)/1024)
                    local y0,y1=math.floor(math.min(a.y,b.y)/1024),math.floor(math.max(a.y,b.y)/1024)
                    if (x1-x0+1)*(y1-y0+1)<=4096 and spatial.entries<200000 then
                        for x=x0,x1 do for y=y0,y1 do
                            local key=x..","..y
                            local bucket=spatial.cells[key] or {ids={},seen={}}; spatial.cells[key]=bucket
                            if not bucket.seen[road.id] then bucket.seen[road.id]=true; bucket.ids[#bucket.ids+1]=road.id; spatial.entries=spatial.entries+1 end
                            pulse()
                        end end
                    else spatial.partial=true end
                end
            end
            pulse()
        end end
        for _,bucket in pairs(spatial.cells) do bucket.seen=nil; pulse() end
        return {roads=roads,roadsById=byId,spatial=spatial}
    end)
    self.scheduler:submit(job,function(value,error)
        if error then self:_error("Road metadata",error); self:_failGraphRequests(error); return end
        self.roads=value.roads; self.roadsById=value.roadsById; self.roadSpatial=value.spatial; self.roadGeometrySignature=signature
        self:buildGraph(); self:publish()
    end)
end

function App:attachMap(mapUI,force)
    if self.roadLoadPending and not force then return end
    if self.mapUI==mapUI and #self.roads>0 and not force then return end
    self.mapUI=mapUI
    self.roadLoadPending=true; self.lastRoadCheck=self.bridge:clock().sessionMs
    self.roadRequest=(self.roadRequest or 0)+1
    local request=self.roadRequest
    self.scheduler:submit(self.bridge:mapJob(mapUI),function(result,error)
        if request~=self.roadRequest then return end
        self.roadLoadPending=false
        self.lastRoadCheck=self.bridge:clock().sessionMs
        if error then self:_error("Road metadata",error); self:_failGraphRequests(error); return end
        self.nativeRoads=result.roads; self.roadCoverage=result.coverage
        self.nativeRoadSignature=self.scope.maps..":"..tostring(self.bridge.mapRevision)..":"..request
        local records={}
        for _,road in ipairs(self.nativeRoads) do
            records[#records+1]={id=road.id,kind="road",name=road.name,properties={category="road",width=road.width},
                claims={{id="street:"..road.id,sourceId="local_streets",lineageId=self.scope.maps,
                    evidence="placement",applicability="matched",certainty="street_geometry"}}}
        end
        self.partitions.streets={sourceId="local_streets",signature=self.scope.maps..":"..#records,
            manifest={providerId="local_streets",lineageId=self.scope.maps,sourceClass="local",enabled=true},
            records=records,relations={},coverage=result.coverage}
        self.indexDirty=true; self:_queueIndex(); self:_mergeRoads(); self:publish()
    end)
end

function App:buildGraph(plan,priority)
    if not priority then
        for _,key in ipairs({"route-calculate","route-preview"}) do
            local request=self.routeRequests and self.routeRequests[key]
            if request and request.phase=="graph" and self:_routeRequestCurrent(request) then
                priority=2; plan=request.candidate or self.plan; break
            end
        end
    end
    local options={inferCrossings=preference(self,"route.inferConnectivity",plan),inputSignature=self.roadGeometrySignature or self.scope.maps..":"..#self.roads,
        maxSegments=100000}
    local roads=self.roads
    if self.settings["map.reveal"]~="full" then
        roads={}
        for _,road in ipairs(self.roads) do
            local visible=true
            for _,p in ipairs(road.points) do if not self.bridge:isExplored(p) then visible=false; break end end
            if visible then roads[#roads+1]=road end
        end
        options.inputSignature=options.inputSignature..":explored:"..#roads
    end
    local input=assert(Json.encode(options))
    if self.graphBuild and self.graphBuild.input==input then
        if priority then self.graphBuild.requested=true; self.scheduler:prioritize("route-graph",priority) end
        return
    end
    local build={input=input,geometry=self.roadGeometrySignature,reveal=self.settings["map.reveal"],requested=priority~=nil}
    self.graphBuild=build
    local job=Routing.graphJob(roads,options)
    if priority then job.priority=priority end
    self.scheduler:submit(job,function(graph,error)
        if self.graphBuild~=build then return end
        self.graphBuild=nil
        if error then self:_error("Road graph",error); self:_failGraphRequests(error); return end
        self.graph=graph; self.graphGeometry=build.geometry; self.graphReveal=build.reveal
        local requested=false
        for _,key in ipairs({"route-calculate","route-preview"}) do
            local request=self.routeRequests and self.routeRequests[key]
            if request and request.phase=="graph" then
                requested=true
                self:calculate(request.scope,request.preview,request.candidate,request)
            end
        end
        if not requested and not build.requested and self.plan then self:calculate(self.execution and {kind="remaining"} or nil,false) end
        self:publish()
    end)
end

function App:_releaseGraphPriority()
    for _,request in pairs(self.routeRequests or {}) do
        if request.phase=="graph" and self:_routeRequestCurrent(request) then return end
    end
    self.scheduler:prioritize("route-graph",30)
    self.scheduler:prioritize("native-roads",4)
    self.scheduler:prioritize("road-map-index",5)
end

function App:_failGraphRequests(message)
    for _,key in ipairs({"route-calculate","route-preview"}) do
        local request=self.routeRequests and self.routeRequests[key]
        if request and request.phase=="graph" then
            self.routeRequests[key]=nil
            if request.tripId and self.pendingTrip==request.tripId then self.pendingTrip=nil end
            if request.previewId and self.preview and self.preview.id==request.previewId then
                self.preview.status="conflict"; self.preview.conflicts={{message=tostring(message)}}
            end
        end
    end
    self:_releaseGraphPriority(); self:publish()
end

function App:context(plan,currentTelemetry)
    local telemetry=currentTelemetry or self.telemetry or self.bridge:telemetry() or {}
    local vehicle=telemetry.vehicle
    if not preference(self,"vehicle.autoDetect",plan) then
        vehicle=self.bridge.vehicleProfile and self.bridge:vehicleProfile(preference(self,"vehicle.manualProfile",plan))
    end
    if vehicle and preference(self,"vehicle.trailer",plan)~="detect" then
        vehicle=copy(vehicle); vehicle.towing=preference(self,"vehicle.trailer",plan)=="manual"
        vehicle.trailerProvenance="manual_planning_assumption"
    end
    local context={position=telemetry.position,currentPosition=telemetry.position,scopeId=self.scope.id,
        execution=self.execution,vehicle=vehicle,materialSignature=self.scope.rules,
        restrictions={}}
    if not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed and self.travel and self.graph and self.settings["privacy.learning"] then
        local planningTelemetry=telemetry
        if vehicle~=telemetry.vehicle then planningTelemetry=copy(telemetry); planningTelemetry.vehicle=vehicle end
        local learned=self.travel:routeContext(self.graph,planningTelemetry,{scopeId=self.scope.id,rulesSignature=self.scope.rules,
            mapSignature=self.scope.maps,learnTime=preference(self,"vehicle.learnTime",plan),learnFuel=preference(self,"vehicle.learnFuel",plan)})
        context.edgeCosts=learned.edgeCosts; context.travelModel=learned.travelModel; context.fuelModel=learned.fuelModel
        context.modelCoverage=learned.coverage; context.modelSignature=learned.signature
    end
    if telemetry.cruiseTilesPerSecond then context.cruiseTilesPerSecond=telemetry.cruiseTilesPerSecond end
    local manual=preference(self,"vehicle.cruiseSpeed",plan) or 0
    local scale=self.motionScale
    if manual>0 then
        context.cruiseTilesPerSecond=scale and telemetry.vehicle and scale.vehicleDefinition==telemetry.vehicle.definition and manual*scale.tilesPerSecondPerKmH or nil
    end
    if self.execution and self.execution.match and self.calculation then
        local match=self.execution.match
        local leg=self.calculation.legs and self.calculation.legs[match.legIndex]
        context.incomingEdge=leg and leg.edges and leg.edges[match.edgeIndex]
    end
    return context
end

function App:_calculationJob(plan,context,scope,optimize)
    local graph,previous=self.graph,self.calculation
    local riskOptions={scopeId=self.scope.id,mapSignature=self.scope.maps,rulesSignature=self.scope.rules,
        gameHours=self.bridge:clock().gameHours,cellTiles=self.bridge.riskCellTiles and self.bridge:riskCellTiles(),
        observedRisk=not self.profileNeedsReview and preference(self,"route.observedRisk",plan),staticRisk=preference(self,"route.staticRisk",plan),riskLifetime=preference(self,"route.riskLifetime",plan),
        inferGround=graph.settings and graph.settings.inferCrossings==true,unknownPerTile=(preference(self,"route.unknownRiskPrior",plan) or 0)>0 and preference(self,"route.unknownRiskPrior",plan) or nil,
        staticAt=function(x,y,z) if self.bridge.staticPopulationAt then return self.bridge:staticPopulationAt(x,y,z) end end}
    local nested
    local outer=Scheduler.job("route-calculate",2,graph.signature,function(pulse,currentBudget)
        if self.risk and (riskOptions.observedRisk or riskOptions.staticRisk) then
            nested=self.risk:edgeCostsJob(graph,riskOptions)
            local risks
            while true do
                local state=nested.step(64,currentBudget())
                if state.done then if state.error then return {feasible=false,conflicts={{message=state.error}}} end; risks=state.result; break end
                coroutine.yield()
            end
            context.edgeCosts=copy(context.edgeCosts or {})
            for id,risk in pairs(risks.edgeCosts or {}) do
                local edge=graph.edges[id]
                local values=copy(context.edgeCosts[id] or context.edgeCosts[edge and edge.roadId] or {})
                for key,value in pairs(risk) do values[key]=value end
                context.edgeCosts[id]=values; pulse()
            end
            context.riskCoverage=risks.coverage; context.riskSignature=risks.signature
        end
        nested=optimize and Routing.optimizeJob(graph,plan,context) or Routing.calculateJob(graph,plan,context,scope,previous)
        while true do
            local state=nested.step(128,currentBudget())
            if state.done then if state.error then return {feasible=false,conflicts={{message=state.error}}} end; return state.result end
            coroutine.yield()
        end
    end)
    local cancel=outer.cancel
    outer.cancel=function() if nested and nested.cancel then nested.cancel() end; cancel() end
    return outer
end

function App:_routingSignature(telemetry,plan,vehicleOnly)
    telemetry=telemetry or self.bridge:telemetry() or self.telemetry or {}
    local context=self:context(plan,telemetry)
    local vehicle=context.vehicle or {}
    local encoded=Json.encode({scope=self.scope.rules,floor=telemetry.position and telemetry.position.z,
        vehicle={id=vehicle.id,definition=vehicle.definition,minWidth=vehicle.minWidth,maxMass=vehicle.maxMass,
            height=vehicle.height,mass=vehicle.mass,towing=vehicle.towing,towed=vehicle.towed,parts=not vehicleOnly and vehicle.parts or nil},
        travelRevision=not vehicleOnly and self.travelModel and self.travelModel.revision or 0,
        riskRevision=not vehicleOnly and self.risk and self.risk.revision or 0})
    return encoded and Json.checksum(encoded) or "unknown-routing-context"
end

function App:_checkRiskScope()
    local scope=self.risk and self.risk.scope
    local cells=self.bridge.riskCellTiles and self.bridge:riskCellTiles()
    if scope and (scope.scopeId~=self.scope.id or scope.mapSignature~=self.scope.maps or scope.rulesSignature~=self.scope.rules
        or cells and self.risk.cellTiles~=cells) then
        self.risk:reset(); self.dirtyKinds.risk=true
    end
end

function App:_routeRequestCurrent(request)
    return self.routeRequests and self.routeRequests[request.key]==request and self.running
        and not self.erasingProfile and not self.purgeFailed and not self.profileChangeRequested
        and self.plan and self.plan.id==request.planId and self.plan.revision==request.revision
        and request.settings==routeRequestSettings(self)
        and request.roadRequest==self.roadRequest and (request.waitingNativeRoads or request.roadInputs==self.roadInputs)
        and request.sourceRoads==roadInput(self,"")
        and request.world==self.scope.id and request.maps==self.scope.maps and request.rules==self.scope.rules
        and request.vehicle==self:_routingSignature(nil,request.candidate or self.plan,true)
end

function App:_discardRouteRequest(request)
    if not self.routeRequests or self.routeRequests[request.key]~=request then return end
    self.routeRequests[request.key]=nil
    if request.tripId and self.pendingTrip==request.tripId then self.pendingTrip=nil end
    if request.previewId and self.preview and self.preview.id==request.previewId then
        self.preview.status="stale"; self.preview.conflicts={{message="Route inputs changed. Recalculate this preview."}}
    end
    self:_releaseGraphPriority()
end

function App:calculate(scope,preview,candidate,request)
    if self.erasingProfile or self.purgeFailed or self.profileChangeRequested then return false,"The private profile is changing" end
    if not self.plan and not candidate then return false,"Create a route first" end
    if not self.graph and not self.graphBuild and not self.mapUI then return false,"Open the native map while street data is indexed" end
    local plan=candidate or self.plan
    local key=preview and "route-preview" or "route-calculate"
    if request then
        if not self:_routeRequestCurrent(request) then
            self:_discardRouteRequest(request)
            return false,"The route request changed while street data was indexed"
        end
    else
        self.routeRequests=self.routeRequests or {}
        request={key=key,scope=copy(scope),preview=preview,candidate=candidate,planId=self.plan and self.plan.id,
            revision=self.plan and self.plan.revision,world=self.scope.id,maps=self.scope.maps,rules=self.scope.rules,
            roadRequest=self.roadRequest,roadInputs=self.roadInputs,sourceRoads=roadInput(self,""),waitingNativeRoads=self.roadLoadPending,
            tripId=self.pendingTrip,vehicle=self:_routingSignature(nil,plan,true),
            settings=routeRequestSettings(self)}
        self.routeRequests[key]=request; self.scheduler:cancel(key)
        if preview then
            self.preview={id=self:_id("preview"),inputRevision=request.revision,plan=plan,status="running",scope=scope}
            request.previewId=self.preview.id
        end
    end
    if self.roadLoadPending or self.roadInputs~=self.roadGeometrySignature then
        request.phase="graph"
        self.scheduler:prioritize("native-roads",2); self.scheduler:prioritize("road-map-index",2)
        self.status="Route requested; waiting for street data"
        self:publish(); return true
    end
    request.waitingNativeRoads=nil; request.roadInputs=self.roadInputs
    if not self.graph or self.graphGeometry~=self.roadGeometrySignature or self.graphReveal~=self.settings["map.reveal"]
        or self.graph.settings and self.graph.settings.inferCrossings~=(preference(self,"route.inferConnectivity",plan)==true) then
        request.phase="graph"; self:buildGraph(plan,2)
        self.status="Route requested; building the street graph"
        self:publish(); return true
    end
    request.phase="calculation"
    local revision=self.plan and self.plan.revision
    local graphSignature=self.graph.signature
    local contextSignature=self:_routingSignature(nil,plan)
    local vehicleSignature=self:_routingSignature(nil,plan,true)
    local context=self:context(plan,self.bridge:telemetry())
    local job=self:_calculationJob(plan,context,scope)
    job.key=preview and "route-preview" or "route-calculate"; job.priority=2; job.stepBudget=128
    if preview and self.preview and self.preview.id==request.previewId then self.preview.inputGraph=graphSignature; self.preview.inputContext=contextSignature end
    local previewId=request.previewId
    self.scheduler:submit(job,function(calculation,error)
        if not self:_routeRequestCurrent(request) or not self.graph or self.graph.signature~=graphSignature then self:_discardRouteRequest(request); return end
        self.routeRequests[key]=nil
        if self:_routingSignature(nil,plan)~=contextSignature then
            if preview and self.preview and self.preview.id==previewId then self.preview.status="stale"; self.preview.conflicts={{message="Vehicle or routing context changed. Recalculate this preview."}} end
            self:publish(); return
        end
        if error then self:_error("Route",error); if preview and self.preview and self.preview.id==previewId then self.preview.status="conflict"; self.preview.conflicts={{message=error}} end
        elseif preview then
            if not self.preview or self.preview.id~=previewId then return end
            self.preview.calculation=calculation; self.preview.status=calculation.feasible and "ready" or "conflict"
            self.preview.conflicts=calculation.conflicts; self.preview.changedLegIds=calculation.changedLegIds
        else
            calculation.contextSignature=contextSignature; calculation.vehicleSignature=vehicleSignature
            calculation.fuelUnits=context.fuelModel and context.fuelModel.units
            local vehicle=context.vehicle
            if calculation.fuel and vehicle and calculation.fuelUnits and calculation.fuelUnits==vehicle.fuelUnits and vehicle.fuel and vehicle.fuelCapacity then
                local available=math.max(0,vehicle.fuel-vehicle.fuelCapacity*(preference(self,"vehicle.fuelReserve",plan) or 10)/100)
                calculation.usableFuel=available
                calculation.reservePercent=preference(self,"vehicle.fuelReserve",plan)
                if calculation.fuel>available then
                    calculation.warnings=calculation.warnings or {}
                    calculation.warnings[#calculation.warnings+1]={code="fuel_reserve",message="Modeled route fuel exceeds the current amount after the chosen reserve. Unseen conditions may change consumption."}
                end
            end
            self.calculation=calculation
            if not calculation.feasible and self.execution then self.execution.status="paused"; self.dirtyKinds.execution=true end
            if self.pendingTrip and self.execution and self.pendingTrip==self.execution.id then
                if calculation.feasible then self.execution.status=self.execution.currentStopId and "active" or "finished" end
                self.pendingTrip=nil; self.dirtyKinds.execution=true
            end
            if self.optimizeAfterCalculation==revision then
                self.optimizeAfterCalculation=nil
                if calculation.feasible then self:dispatch({type="optimize"}) end
            end
            if request.startTrip and calculation.feasible then
                local accepted,failure=self:dispatch(request.startTrip)
                if not accepted then self:_error("Trip",failure) end
            end
        end
        self:publish()
    end)
    self:publish(); return true
end

function App:_rememberPlan()
    if self.plan then self.undoStack[#self.undoStack+1]={plan=copy(self.plan),calculation=self.calculation} end
    if #self.undoStack>32 then table.remove(self.undoStack,1) end
    self.redoStack={}
end

function App:_setExecution(execution)
    self.execution=execution; self.dirtyKinds.execution=true
end

function App:_markPlan()
    self.planDirty=true; self.dirtyKinds.draft=true; self.preview=nil
    self.pendingTrip=nil
    self.routeRequests={}
    self:_releaseGraphPriority()
    if self.execution and self.execution.planRevision~=self.plan.revision then self.execution.status="paused"; self.dirtyKinds.execution=true end
end

function App:_save(kind,value,store)
    local target=store or self.storage
    if target==self.storage and (self.erasingProfile or self.purgeFailed) then return false,"Private erasure is in progress or needs retry" end
    if target==self.storage and self.profileNeedsReview and (kind=="memory" or kind=="risk" or kind=="learning" or kind=="execution" or kind=="profile") then return false,"History recording is paused for profile review" end
    local key="persist:"..(target==self.globalStore and "global:" or target==self.publicStore and "public:" or "world:")..kind
    self.persisting=self.persisting or {}; self.pendingSaves=self.pendingSaves or {}
    local snapshot=copy(value)
    self.failedSaves=self.failedSaves or {}
    if self.persisting[key] then self.pendingSaves[key]={kind=kind,value=snapshot,store=target}; return true end
    self.persisting[key]=true
    local job=target:saveJob(kind,snapshot); job.key=key; job.priority=4; job.stepBudget=32
    self.scheduler:submit(job,function(_,error)
        self.persisting[key]=nil
        local pending=self.pendingSaves[key]; self.pendingSaves[key]=nil
        if error then
            self.failedSaves[key]=pending or {kind=kind,value=snapshot,store=target}
            self:_error("Save "..kind,error)
        else self.failedSaves[key]=nil end
        if pending then self:_save(pending.kind,pending.value,pending.store) end
    end)
    return true
end

function App:flush()
    local retries={}
    for _,pending in pairs(self.failedSaves or {}) do retries[#retries+1]=pending end
    for _,pending in ipairs(retries) do self:_save(pending.kind,pending.value,pending.store) end
    local execution=self.execution and copy(self.execution)
    if execution then execution.routeIndex=nil; execution.matchNetwork=nil; execution.events=nil; execution.match=nil; execution.lastSample=nil end
    local values={settings={schema=1,values=self.prefs.world},waypoints={schema=1,records=self.waypoints},
        library={schema=1,plans=self.library},draft={schema=1,plan=self.plan},execution={schema=1,execution=execution},
        memory={schema=1,state=self.memory:serialize()},risk={schema=1,state=self.risk and self.risk:serialize()},learning={schema=1,travel=self.travel and self.travel:serialize() or self.travelModel},
        query_state={schema=1,text=self.settings["search.rememberFilters"] and self.queryText or "",scope=self.settings["search.rememberFilters"] and self.queryScope or nil},
        collections={schema=1,values=self.collections},annotations={schema=1,values=self.annotations},searches={schema=1,values=self.searches},sources={schema=1,values=self.sourceConfig}}
    for kind in pairs(self.dirtyKinds) do if values[kind] and (kind~="draft" or self.settings["library.autosave"]) then self:_save(kind,values[kind]) end end
    self.dirtyKinds={}; self.lastSaveMs=self.bridge:clock().sessionMs
    if not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed then self:_save("profile",{schema=1,lastGameHours=self.bridge:clock().gameHours,scope=self.scope}) end
end

function App:observe(sample)
    if self.profileNeedsReview or self.erasingProfile or self.purgeFailed then return end
    local rules=self.bridge:rules()
    rules.memoryOptions=self:_memoryOptions()
    sample.countSemanticsVerified=rules.countSemanticsVerified==true
    local result=self.memory:accept(sample,rules)
    if result.changed then
        self.dirtyKinds.memory=true
        self:_privatePartitions(); self:_queueIndex()
    end
end

function App:observeTransfer(record)
    if not self.running or self.profileNeedsReview or self.erasingProfile or self.purgeFailed or record.scopeId~=self.scope.id then return false end
    local result=self.memory:transfer(record)
    if result.changed or result.stateChanged then
        self.dirtyKinds.memory=true; self:_privatePartitions(); self:_queueIndex(); self:publish()
    end
    return result
end

function App:tick()
    if not self.running then return end
    self.bridge:advance()
    local clock=self.bridge:clock()
    if clock.sessionMs-self.lastSampleMs>=200 then
        self.lastSampleMs=clock.sessionMs
        local previous=self.telemetry
        self.telemetry=self.bridge:telemetry()
        if self.telemetry and self.telemetry.position then
            self.telemetry.position.mapId=self.scope.maps
            self.telemetry.inVehicle=self.telemetry.vehicle~=nil
            self.telemetry.vehicleId=self.telemetry.vehicle and self.telemetry.vehicle.id
            if previous and previous.position then
                local dx=self.telemetry.position.x-previous.position.x; local dy=self.telemetry.position.y-previous.position.y
                local elapsed=(self.telemetry.sessionMs-previous.sessionMs)/1000
                local distance=math.sqrt(dx*dx+dy*dy)
                if elapsed>0 and distance>0.1 and distance/elapsed<100 then
                    local angle=math.atan2(dy,dx)*180/math.pi
                    if (self.telemetry.speedKmHour or 0)<0 then angle=angle+180; self.telemetry.reversing=true end
                    self.telemetry.headingDegrees=angle
                else self.telemetry.headingDegrees=previous.headingDegrees end
                if distance>100 then self.telemetry.teleported=true end
            end
            if not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed then
                local visitClock=copy(clock); visitClock.scopeId=self.scope.id
                local visit=self.memory:observeVisit(self.telemetry.position,visitClock)
                if visit.changed then self.dirtyKinds.memory=true; self:_privatePartitions() end
            end
        end
        if not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed then
            local sample,error=self.bridge:visibleInventorySample(self.settings)
            if sample then self:observe(sample) elseif error then self:_error("Inspection",error) end
        end
        if self.execution and self.execution.status=="active" and self.calculation and self.calculation.vehicleSignature
            and self.calculation.vehicleSignature~=self:_routingSignature(self.telemetry,self.plan,true) then
            self.execution.status="paused"; self.execution.pauseReason="Vehicle or routing context changed"
            self.status="Vehicle or routing context changed. Review the recalculated route and Resume."
            self.dirtyKinds.execution=true; self:calculate({kind="remaining"},false)
        end
        if self.execution and self.execution.status=="active" and self.calculation and self.calculation.feasible then
            if self.telemetry then
                self.telemetry.navigationSettings=copy(self.settings)
                for key,value in pairs(self.plan and self.plan.settings or {}) do
                    if key:sub(1,11)=="navigation." then self.telemetry.navigationSettings[key]=value end
                end
                self.telemetry.cruiseTilesPerSecond=self.travelDiagnostics and self.travelDiagnostics.cruiseTilesPerSecond
            end
            local execution,guidance,reason=Navigation.update(self.execution,self.calculation,self.telemetry,clock)
            self:_setExecution(execution); self.guidance=guidance
            if reason and not self.reroutePending then self.reroutePending=true; self:calculate({kind="remaining"},false); self.reroutePending=false end
        end
        if not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed and self.travel and self.telemetry and self.settings["privacy.learning"] then
            local match=self.execution and self.execution.match
            local road=match and self.graph and self.graph.roadsById[match.roadId]
            local properties=road and road.properties or {}
            local tracked=self.travel:sample(self.telemetry,clock,{scopeId=self.scope.id,rulesSignature=self.scope.rules,
                mapSignature=self.scope.maps,roadId=match and match.roadId,roadClass=properties.class or properties.surface or "unclassified",
                learnTime=self.settings["vehicle.learnTime"],learnFuel=self.settings["vehicle.learnFuel"],
                roadPositionTiles=match and match.s,mapMatchVerified=match and match.confidence=="validated" or false,
                ambiguous=not match or match.confidence=="ambiguous"})
            self.travelDiagnostics=tracked.diagnostics
            local cruise=tracked.diagnostics and tracked.diagnostics.cruiseTilesPerSecond
            local speed=self.telemetry and self.telemetry.speedKmHour
            if cruise and speed and speed>5 and self.telemetry.vehicle then
                self.motionScale={vehicleDefinition=self.telemetry.vehicle.definition,tilesPerSecondPerKmH=cruise/speed,observedSessionMs=clock.sessionMs}
            end
            local manual=self.settings["vehicle.cruiseSpeed"] or 0
            self.telemetry.chosenCruiseTilesPerSecond=manual>0 and self.motionScale and self.telemetry.vehicle and self.motionScale.vehicleDefinition==self.telemetry.vehicle.definition and manual*self.motionScale.tilesPerSecondPerKmH or nil
            if tracked.changed then self.travelModel=tracked.model; self.dirtyKinds.learning=true end
            if self.telemetry then self.telemetry.cruiseTilesPerSecond=tracked.diagnostics and tracked.diagnostics.cruiseTilesPerSecond end
        end
        if not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed and clock.sessionMs-(self.lastMaintenanceMs or 0)>1000 then
            self.lastMaintenanceMs=clock.sessionMs
            local rules=self.bridge:rules()
            if rules.signature and rules.signature~=self.scope.rules then
                self.scope.rules=rules.signature; self:_checkRiskScope()
                if self.execution then self.execution.status="paused"; self.dirtyKinds.execution=true end
                self.status="Session rules changed. Recalculate before resuming guidance."
            end
            local maintained=self.memory:maintain({gameHours=clock.gameHours,scopeId=self.scope.id},32)
            if maintained and maintained.changed then self.dirtyKinds.memory=true; self:_privatePartitions(); self:_queueIndex() end
            local reminders=self.memory:dueReminders({gameHours=clock.gameHours,scopeId=self.scope.id},32)
            if reminders.changed then self.dirtyKinds.memory=true end
            if #(reminders.notifications or {})>0 then
                self.reminders=reminders.notifications
                self.status="Revisit reminder due. Remembered contents may have changed."
            end
        end
        if not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed and self.risk and self.settings["route.observedRisk"] and clock.sessionMs-(self.lastRiskSampleMs or -5000)>=5000 then
            self.lastRiskSampleMs=clock.sessionMs
            local sample=self.bridge.visibleRiskSample and self.bridge:visibleRiskSample()
            if sample then local result=self.risk:observe(sample,{observedRisk=true}); if result.changed then self.dirtyKinds.risk=true end end
        end
    end
    local factor=self.settings["performance.preset"]=="low_overhead" and 0.5 or 1
    self.scheduler:tick((self.settings["performance.batchMs"] or 1)*factor,math.max(1,math.floor((self.settings["performance.maxOps"] or 1000)*factor)))
    self:_queueIndex()
    if self.mapUI and not self.roadLoadPending and #self.roads==0 and self.mapRetries<20 and clock.sessionMs-(self.lastRoadCheck or 0)>1500 then
        self.mapRetries=self.mapRetries+1; self:attachMap(self.mapUI)
    end
    if (Tables.any(self.dirtyKinds) or Tables.any(self.failedSaves or {})) and clock.sessionMs-self.lastSaveMs>=(self.settings["library.autosaveSeconds"] or 10)*1000 then self:flush() end
    if not self.sourceLoading and (self.settings["providers.enabled"] or self.packPartitions.pz_base_42_21) and clock.wallMs-self.lastPackCheck>=60000 then self:refreshSources("interval"); self.lastPackCheck=clock.wallMs end
    if clock.sessionMs-self.lastPublishMs>=200 then self.lastPublishMs=clock.sessionMs; self:publish() end
end

local function marker(entity,selected,bridge)
    if not entity or entity.visible==false then return nil end
    local p=entityPoint(entity); if not p then return nil end
    local claim=(entity.claims or {})[1] or {}
    return {id=entity.id,point=p,label=entity.name,evidence=claim.evidence or "annotation",selected=selected,memory=entity.properties and entity.properties.memoryId~=nil,
        explored=claim.evidence=="observation" or claim.evidence=="annotation" and claim.sourceId=="knoxatlas:private" or bridge:isExplored(p)}
end

function App:_viewport()
    local map=self.mapUI
    local api=map and map.mapAPI
    if api then
        local canvas=map.mapUI or map
        local w,h=canvas.width or map.width,canvas.height or map.height
        local x0= self.bridge.call(api,"uiToWorldX",0,0)
        local y0= self.bridge.call(api,"uiToWorldY",0,0)
        local x1= self.bridge.call(api,"uiToWorldX",w,h)
        local y1= self.bridge.call(api,"uiToWorldY",w,h)
        local x2= self.bridge.call(api,"uiToWorldX",w,0)
        local y2= self.bridge.call(api,"uiToWorldY",w,0)
        local x3= self.bridge.call(api,"uiToWorldX",0,h)
        local y3= self.bridge.call(api,"uiToWorldY",0,h)
        if x0 and y0 and x1 and y1 and x2 and y2 and x3 and y3 then
            return {x1=math.min(x0,x1,x2,x3),y1=math.min(y0,y1,y2,y3),x2=math.max(x0,x1,x2,x3),y2=math.max(y0,y1,y2,y3)}
        end
    end
    local p=self.telemetry and self.telemetry.position or {x=0,y=0}
    return {x1=p.x-800,y1=p.y-600,x2=p.x+800,y2=p.y+600}
end

function App:_visibleRoads(rect,cap)
    local spatial=self.roadSpatial
    if not spatial then return {} end
    local result,seen={},{}
    local size=spatial.cellSize
    local x0,x1=math.floor(rect.x1/size),math.floor(rect.x2/size)
    local y0,y1=math.floor(rect.y1/size),math.floor(rect.y2/size)
    local cells=0
    for x=x0,x1 do for y=y0,y1 do
        cells=cells+1
        if cells>4096 then return result,true end
        local bucket=spatial.cells[x..","..y]
        for _,id in ipairs(bucket and bucket.ids or {}) do
            if not seen[id] then
                seen[id]=true
                local road=self.roadsById and self.roadsById[id]
                if road then result[#result+1]=road end
                if #result>=cap then return result,true end
            end
        end
    end end
    return result,spatial.partial
end

function App:publish()
    self.revision=self.revision+1
    local results={rows=self.results.rows or {},total=self.results.total or 0,unknown=self.results.unknown or 0,
        partial=self.results.partial or self.searchPending,pending=self.searchPending,facets=self.results.facets or {},suggestions=self.results.suggestions or {},
        query=self.queryText,text=self.queryText,error=self.queryError,selectionComplete=not self.searchPending and self.results.selectionComplete}
    local ids,matching=self.selectionOrder,{}
    for _,id in ipairs(self.results.entityIds or self.results.matchedIds or {}) do matching[id]=true end
    local hidden=0; for _,id in ipairs(ids) do if not matching[id] then hidden=hidden+1 end end
    local map={markers={},roads={},route={},previewRoute={},highlight={},position=self.telemetry and copy(self.telemetry.position),
        floor=self.telemetry and self.telemetry.position and self.telemetry.position.z or 0,restrictions={}}
    if map.position then map.position.heading=self.telemetry.headingDegrees end
    local seen={}
    local cap=self.settings["search.markerCap"] or 500
    for _,waypoint in ipairs(self.waypoints) do
        local value=marker(waypoint,self.selected[waypoint.id]~=nil,self.bridge)
        if value and #map.markers<cap then map.markers[#map.markers+1]=value; seen[value.id]=true end
    end
    local visibleIds={}
    for _,id in ipairs(self.shownIds) do visibleIds[#visibleIds+1]=id end
    for _,waypoint in ipairs(self.waypoints) do if waypoint.visible~=false then visibleIds[#visibleIds+1]=waypoint.id end end
    for id,annotation in pairs(self.annotations) do if annotation.pinned then visibleIds[#visibleIds+1]=id end end
    for _,id in ipairs(visibleIds) do
        if #map.markers>=cap then break end
        local entity=self.selected[id] or selectable(self,id)
        local value=marker(entity,self.selected[id]~=nil,self.bridge)
        if value and not seen[value.id] then map.markers[#map.markers+1]=value; seen[value.id]=true end
        if entity and not value then
            for _,candidate in ipairs(entity.locationCandidates or {}) do
                local p=candidate.point
                local key=p and id..":"..p.x..":"..p.y..":"..tostring(p.z)
                if p and not seen[key] and #map.markers<cap then
                    map.markers[#map.markers+1]={id=id,point=p,label=entity.name.." (possible source)",evidence="possible_source",
                        selected=self.selected[id]~=nil,explored=self.bridge:isExplored(p),locationId=candidate.locationId}
                    seen[key]=true
                end
            end
        end
    end
    local visibleRoads,partial=self:_visibleRoads(self:_viewport(),math.min(200,self.settings["performance.overlayCap"] or 2000))
    map.partial=partial
    for _,road in ipairs(visibleRoads) do
        local visible=self.settings["map.reveal"]=="full"
        if not visible then
            visible=true; for _,p in ipairs(road.points) do if not self.bridge:isExplored(p) then visible=false; break end end
        end
        if visible then
            map.roads[#map.roads+1]={id=road.id,geometry=road.points,label=road.name,explored=visible,
                anchor={mapSignature=road.mapSignature,sourceId=road.sourceId,geometry=road.points,
                    entry=road.points[1],exit=road.points[#road.points],contextSignature=road.id}}
        end
    end
    local function lines(calculation,target)
        for _,leg in ipairs(calculation and calculation.legs or {}) do
            local explored=true
            for _,p in ipairs(leg.geometry or {}) do if not self.bridge:isExplored(p) then explored=false; break end end
            target[#target+1]={id=leg.id,geometry=leg.geometry,explored=explored}
        end
    end
    lines(self.calculation,map.route); lines(self.preview and self.preview.calculation,map.previewRoute)
    if self.inspector then
        if self.inspector.road then map.highlight={{geometry=self.inspector.road.geometry or self.inspector.road.points,explored=true}}
        elseif self.inspector.leg then lines({legs={self.inspector.leg}},map.highlight)
        elseif self.inspector.stop then
            local stop=self.inspector.stop
            for _,leg in ipairs(self.calculation and self.calculation.legs or {}) do if leg.toStopId==stop.id then lines({legs={leg}},map.highlight) end end
        end
    end
    local plan=self.plan and copy(self.plan)
    if plan then plan.calculation=self.calculation; plan.dirty=self.planDirty end
    local guidance=self.guidance
    if self.execution and self.execution.status~="active" then
        guidance={status=self.execution.status,currentStopId=self.execution.currentStopId,
            warning=self.execution.status=="paused" and "Guidance paused. Resume after reviewing the route." or "Trip finished.",
            arrivalDoesNotCompleteObjective=true}
    end
    self.cachedView={revision=self.revision,mode=self.mode,results=results,
        selection={entityIds=ids,count=#ids,hiddenCount=hidden,querySnapshot=self.selectionSnapshot},
        inspector=self.inspector,plan=plan,library=self.library,waypoints=self.waypoints,preview=self.preview,execution=self.execution,
        guidance=guidance,memory={summary=self.memory:summary(),records=self.partitions.memory.records,rows=results.rows,reminders=self.reminders},
        settings={values=self.settings,origins=self.settingOrigins,schema=Settings.schema},sources=self.sources,
        capabilities=self.bridge:capabilities(),diagnostics={messages=self.diagnosticMessages,jobs=self.scheduler:status(),
            coverage=self.catalog.coverage,scope=self.scope,roadCoverage=self.roadCoverage},map=map,
        status=self.status,collections=self.collections,searches=self.searches,exportText=self.exportText,importPreview=self.importPreview,
        comparison=self.comparison,clock=self.bridge:clock(),travel=self.travelDiagnostics}
end

function App:view() return self.cachedView end

function App:_settingsChanged(changed)
    self.settings,self.settingOrigins=Settings.resolve(self.prefs.global,self.prefs.world,self.prefs.session)
    self.memory:configure(self:_memoryOptions())
    if changed["storage.cacheMiB"] and self.publicStore and self.publicStore.configure then
        self.publicStore:configure({cacheMiB=self.settings["storage.cacheMiB"]})
        self.scheduler:submit(self.publicStore:enforcePublicJob(),function(_,error) if error then self:_error("Public cache",error) end end)
    end
    if changed["storage.ramMiB"] or changed["search.maxFieldBytes"] then self.indexDirty=true; self:_queueIndex() end
    local memory,providers,search,graph=false,false,false,false
    for key in pairs(changed) do
        memory=memory or key:sub(1,7)=="memory." or key:sub(1,8)=="privacy." or key:sub(1,8)=="respawn." or key:sub(1,8)=="storage."
        providers=providers or key:sub(1,10)=="providers."
        search=search or key:sub(1,7)=="search." or key=="map.reveal"
        graph=graph or key=="map.reveal" or key=="route.inferConnectivity"
    end
    if memory then
        self.dirtyKinds.memory=true
        if not self.settings["privacy.learning"] and self.travel then self.travel:reset(); self.travelModel=nil; self.dirtyKinds.learning=true end
        self:_privatePartitions(); self:_queueIndex()
    end
    if changed["privacy.profile"] then self.profileChangeRequested=true; self.status="Switching to the separate Atlas profile" end
    if changed["search.rememberFilters"] then self.dirtyKinds.query_state=true end
    if search then self:runQuery() end
    if graph then self:buildGraph() end
    if providers then self:refreshSources("revalidate") end
end

function App:_finishProfileErasure()
    self.erasingProfile=false; self.purgeFailed=nil
    self.memory=Memory.new(nil,self:_memoryOptions()); self.revisitModel=nil; self.travelModel=nil; self.execution=nil
    if self.travel then self.travel:reset() end
    if self.risk then self.risk:reset() end
    self.waypoints={}; self.annotations={}; self.library={}; self.plan=nil; self.collections={}; self.searches={}
    self.sourceConfig={}; self.prefs.world={}; self.prefs.session={}; self.selected={}; self.selectionOrder={}; self.shownIds={}
    self.inspector=nil; self.exportText=nil; self.comparison=nil; self.guidance=nil; self.reminders=nil; self.resultRowsById={}
    self.results={rows={},entityIds={},total=0,unknown=0,facets={}}
    self.diagnosticMessages={}; self.travelDiagnostics=nil; self.motionScale=nil
    self.queryText=""; self.queryScope=nil; self.queryAst=nil; self.queryError=nil; self.searchPending=false; self.lastValidResults=nil
    self.selectionSnapshot=nil; self.undoStack={}; self.redoStack={}; self.preview=nil; self.importPreview=nil; self.calculation=nil; self.pendingTrip=nil
    self.profileNeedsReview=nil
    self.settings,self.settingOrigins=Settings.resolve(self.prefs.global,self.prefs.world,self.prefs.session)
    for _,key in ipairs({"memory","risk","learning","execution","waypoints","annotations","library","draft","collections","searches","sources","settings","query_state"}) do self.dirtyKinds[key]=true end
    self.partitions.memory=nil
    self:_privatePartitions(true); self:_queueIndex()
    self.memory:configure(self:_memoryOptions())
    self:refreshSources("revalidate"); self:flush()
    self.status="Private Atlas profile forgotten"
end

function App:dispatch(action)
    if type(action)~="table" or type(action.type)~="string" then return false,"Invalid Atlas action" end
    local kind=action.type
    if self.erasingProfile then return false,"Private Atlas records are being removed. Wait for completion." end
    if self.purgeFailed and kind~="forgetProfile" and kind~="export" then return false,"Private erasure needs retry. Export retained data or retry forgetting the profile." end
    local accepted,error=true,nil
    if kind=="setMode" then
        local mode=action.mode or action.value
        if mode~="Explore" and mode~="Plan" and mode~="Navigate" and mode~="Memory" then return false,"Unknown Atlas view" end
        self.mode=mode
        if mode=="Memory" or mode=="Explore" then self:runQuery() end
    elseif kind=="query" then return self:runQuery(action.text or "",action.scope)
    elseif kind=="setQueryAst" then
        local text,failure=Query.format(action.ast)
        if not text then return false,failure end
        return self:runQuery(text,action.scope)
    elseif kind=="select" then
        if not self.pendingSelection then self.selectionEpoch=(self.selectionEpoch or 0)+1 end
        for _,id in ipairs(action.ids or {}) do
            if self.pendingSelection then self.pendingSelection.overrides[id]={selected=action.selected~=false,entity=selectable(self,id)} end
            if action.selected==false then
                self.selected[id]=nil
                for i=#self.selectionOrder,1,-1 do if self.selectionOrder[i]==id then table.remove(self.selectionOrder,i) end end
            else
                local entity=selectable(self,id)
                if entity then
                    if not self.selected[id] then self.selectionOrder[#self.selectionOrder+1]=id end
                    self.selected[id]=entity
                end
            end
        end
        self.selectionSnapshot={catalogSignature=self.catalog.signature,query=copy(self.queryAst)}
    elseif kind=="selectAll" or kind=="selectPage" then
        self.selectionEpoch=(self.selectionEpoch or 0)+1
        local epoch=self.selectionEpoch
        self.pendingSelection={epoch=epoch,overrides={}}
        if kind=="selectAll" and (self.searchPending or self.results.selectionComplete==false) then return false,"Matching results are truncated. Refine or continue the search before selecting all." end
        local ids=kind=="selectAll" and (self.results.entityIds or self.results.matchedIds) or action.ids
        if not ids then
            ids={}; local offset=action.offset or 0; local n=self.settings["search.pageSize"] or 100
            for i=offset+1,math.min(#(self.results.rows or {}),offset+n) do ids[#ids+1]=self.results.rows[i].id end
        end
        local catalog=self.catalog
        local rows=self.resultRowsById
        local selected=self.selected
        local oldOrder=self.selectionOrder
        self.scheduler:submit(Scheduler.job("selection",1,catalog.signature,function(pulse)
            local result,order={},{}
            for _,id in ipairs(oldOrder) do if selected[id] then result[id]=selected[id]; order[#order+1]=id end; pulse() end
            for _,id in ipairs(ids or {}) do
                if catalog.entitiesById[id] then
                    if not result[id] then order[#order+1]=id end
                    result[id]=selectable(self,id,catalog,rows)
                end
                pulse()
            end
            return {selected=result,order=order}
        end),function(result,failure)
            if epoch~=self.selectionEpoch then return end
            if failure then self:_error("Selection",failure); return end
            local overrides=self.pendingSelection and self.pendingSelection.overrides or {}
            for id,override in pairs(overrides) do
                if override.selected and override.entity then
                    if not result.selected[id] then result.order[#result.order+1]=id end
                    result.selected[id]=override.entity
                else
                    result.selected[id]=nil
                    for i=#result.order,1,-1 do if result.order[i]==id then table.remove(result.order,i) end end
                end
            end
            self.pendingSelection=nil
            self.selected=result.selected; self.selectionOrder=result.order
            self.selectionSnapshot={catalogSignature=catalog.signature,query=copy(self.queryAst),matchedCount=self.results.total}; self:publish()
        end)
    elseif kind=="showSelection" then
        self.shownIds=copy(action.ids or self.selectionOrder)
    elseif kind=="saveCollection" then
        if type(action.name)~="string" or action.name=="" or #action.name>256 then return false,"Enter a collection name" end
        self.collections[#self.collections+1]={id=self:_id("collection"),name=action.name,entityIds=copy(self.selectionOrder),query=copy(self.queryAst),catalogSignature=self.catalog.signature}
        self.dirtyKinds.collections=true
    elseif kind=="inspect" then
        local entity=self.selected[action.id] or selectable(self,action.id)
        if not entity then return false,"The selected entity is unavailable in this snapshot" end
        self.inspector={kind="entity",entity=entity,matchedBy=copy(action.matchedBy),evidence=copy(action.evidence)}
    elseif kind=="inspectRoad" then self.inspector={kind="road",road=action.road}
    elseif kind=="inspectLeg" then
        local found
        for _,leg in ipairs(self.calculation and self.calculation.legs or {}) do if leg.id==action.legId then found=leg end end
        if not found then return false,"Calculated leg unavailable" end
        self.inspector={kind="leg",leg=found}
    elseif kind=="inspectStop" then
        local found
        for _,stop in ipairs(self.plan and self.plan.stops or {}) do if stop.id==action.stopId then found=stop end end
        if not found then return false,"Route stop unavailable" end
        self.inspector={kind="stop",stop=found}
    elseif kind=="addWaypoint" or kind=="editWaypoint" then
        local p=copy(action.point or self.telemetry and self.telemetry.position)
        if type(p)~="table" or type(p.x)~="number" or type(p.y)~="number" or type(p.z)~="number" or p.z%1~=0
            or p.x~=p.x or p.y~=p.y or math.abs(p.x)>10000000 or math.abs(p.y)>10000000 or p.z < -32 or p.z>64 then
            return false,"Enter finite world coordinates and a floor from -32 to 64"
        end
        p.mapId=p.mapId or self.scope.maps
        if type(action.name)~="string" or action.name=="" or #action.name>256 then return false,"Enter a waypoint name" end
        local id=action.id or self:_id("waypoint")
        if not id:find(":",1,true) then id="waypoint:"..id end
        local value={id=id,kind="waypoint",name=action.name,note=action.note or "",point=p,tags=copy(action.tags or {}),
            collection=action.collection or "",visible=action.visible~=false,properties={category="waypoint",tags=copy(action.tags or {}),note=action.note or ""},
            claims={{id=id..":annotation",sourceId="knoxatlas:private",lineageId=self.scope.id,evidence="annotation",point=p,applicability="matched",certainty="user_annotation"}}}
        local replaced=false
        for i,old in ipairs(self.waypoints) do if old.id==id then self.waypoints[i]=value; replaced=true; break end end
        if kind=="editWaypoint" and not replaced then return false,"Waypoint unavailable" end
        if not replaced then self.waypoints[#self.waypoints+1]=value end
        self.dirtyKinds.waypoints=true; self:_privatePartitions(true); self:_queueIndex()
    elseif kind=="deleteWaypoint" then
        local found=false
        for i=#self.waypoints,1,-1 do if self.waypoints[i].id==action.id then table.remove(self.waypoints,i); found=true end end
        if not found then return false,"Waypoint unavailable" end
        if self.inspector and self.inspector.kind=="entity" and self.inspector.entity.id==action.id then self.inspector=nil end
        self.annotations[action.id]=nil; self.dirtyKinds.annotations=true
        if self.pendingSelection then self.pendingSelection.overrides[action.id]={selected=false}
        else self.selectionEpoch=(self.selectionEpoch or 0)+1 end
        self.selected[action.id]=nil; self.dirtyKinds.waypoints=true; self:_privatePartitions(true); self:_queueIndex()
        for i=#self.selectionOrder,1,-1 do if self.selectionOrder[i]==action.id then table.remove(self.selectionOrder,i) end end
    elseif kind=="createPlan" or kind=="addToPlan" then
        local targets={}
        for _,explicit in ipairs(action.targets or {}) do
            local p=copy(explicit.target or explicit.point)
            if not p or type(p.x)~="number" or type(p.y)~="number" then return false,"Choose valid location coordinates" end
            p.mapId=p.mapId or self.scope.maps
            targets[#targets+1]={targetId=explicit.id or explicit.targetId,name=explicit.label or explicit.name,point=p,approach=copy(explicit.approach)}
        end
        for _,entity in ipairs(not action.targets and selectedList(self,action.ids) or {}) do
            local p=entityPoint(entity)
            if not p then return false,"Choose a location candidate for "..tostring(entity.name).." before routing" end
            targets[#targets+1]={targetId=entity.id,name=entity.name,point=copy(p),approach=copy(entity.approach)}
        end
        if #targets==0 then return false,"Select at least one located destination" end
        if #targets+(kind=="addToPlan" and self.plan and #self.plan.stops or 0)>(self.settings["route.maxStops"] or 100) then return false,"Selection exceeds the route stop limit" end
        self:_rememberPlan()
        if kind=="addToPlan" and self.plan then
            local nextPlan=self.plan
            for _,target in ipairs(targets) do
                nextPlan,error=Routing.edit(nextPlan,{type="addStop",stop={target=target.point,targetId=target.targetId,label=target.name,approach=target.approach}})
                if not nextPlan then return false,error end
            end
            self.plan=nextPlan
        else
            local origin=copy(action.origin or {mode="current"})
            origin.point=origin.point or copy(self.telemetry and self.telemetry.position)
            if origin.point then origin.point.mapId=origin.point.mapId or self.scope.maps end
            local preferences=settingSnapshot(self.settings)
            preferences.objective=action.objective or self.settings["route.objective"]
            preferences.returnToOrigin=action.returnToOrigin==true
            self.plan,error=Routing.newPlan(targets,origin,preferences,self.scope)
            if not self.plan then return false,error end
            self.plan.id=self:_id("plan"); self.plan.created=self.bridge:clock().wallMs; self.plan.modified=self.plan.created
            self.plan.vehicleProfile={preference=action.vehicle or "current"}; self:_setExecution(nil)
        end
        self.mode="Plan"; self:_markPlan()
        if self.settings["route.order"]=="preview_optimization" then self.optimizeAfterCalculation=self.plan.revision end
        self:calculate(nil,false)
    elseif kind=="editPlan" or kind=="previewEdit" then
        if not self.plan then return false,"Create a route first" end
        local plan,failure=Routing.edit(self.plan,action.edit)
        if not plan then return false,failure end
        if kind=="previewEdit" then return self:calculate(action.scope,true,plan) end
        self:_rememberPlan(); self.plan=plan; self:_markPlan(); self:calculate(action.scope,false)
    elseif kind=="calculate" then return self:calculate(action.scope,action.preview==true)
    elseif kind=="cancelPreview" then
        self.scheduler:cancel("route-preview"); self.preview=nil
        if self.routeRequests then self.routeRequests["route-preview"]=nil end
        self:_releaseGraphPriority()
    elseif kind=="applyPreview" then
        local preview=self.preview
        if not preview or preview.id~=action.previewId or preview.status~="ready" then return false,"No ready route preview" end
        if preview.inputRevision~=(self.plan and self.plan.revision) or preview.inputGraph and (not self.graph or preview.inputGraph~=self.graph.signature) then return false,"The route changed while this preview was running" end
        if preview.inputContext and preview.inputContext~=self:_routingSignature(nil,preview.plan) then return false,"Vehicle or routing context changed. Recalculate this preview." end
        self:_rememberPlan(); self.plan=preview.plan; self.calculation=preview.calculation
        self:_markPlan()
        if preview.kind=="load" then self:_setExecution(nil); self.planDirty=false; self:calculate(nil,false) end
    elseif kind=="undo" or kind=="redo" then
        local from=kind=="undo" and self.undoStack or self.redoStack
        local to=kind=="undo" and self.redoStack or self.undoStack
        local saved=table.remove(from)
        if not saved then return false,"No route edit to "..kind end
        if self.plan then to[#to+1]={plan=copy(self.plan),calculation=self.calculation} end
        self.plan=saved.plan; self.calculation=saved.calculation; self:_markPlan()
        if not self.calculation or not self.graph or self.calculation.graphSignature~=self.graph.signature then self:calculate(nil,false) end
    elseif kind=="optimize" then
        if not self.plan or not self.graph then return false,"Create and calculate a route first" end
        local revision=self.plan.revision
        local job=self:_calculationJob(self.plan,self:context(),nil,true); job.key="route-preview"; job.priority=2
        self.preview={id=self:_id("preview"),inputRevision=revision,inputGraph=self.graph.signature,plan=self.plan,status="running"}
        local id=self.preview.id
        self.scheduler:submit(job,function(result,failure)
            if not self.preview or self.preview.id~=id or self.plan.revision~=revision then return end
            if failure then self.preview.status="conflict"; self.preview.conflicts={{message=failure}}
            else
                self.preview.plan=result.plan or self.plan; self.preview.calculation=result.calculation
                self.preview.status=result.calculation and result.calculation.feasible and "ready" or "conflict"
                self.preview.summary=result.label or "Heuristic stop-order preview"
                self.preview.conflicts=result.conflicts or result.calculation and result.calculation.conflicts
            end
            self:publish()
        end)
    elseif kind=="savePlan" or kind=="savePlanAs" then
        if not self.plan then return false,"Create a route first" end
        local name=action.name or self.plan.name
        if type(name)~="string" or name=="" or #name>256 then return false,"Enter a route name" end
        if kind=="savePlanAs" then self.plan=copy(self.plan); self.plan.id=self:_id("plan") end
        self.plan.name=name; self.plan.modified=self.bridge:clock().wallMs
        local found=false
        for i,saved in ipairs(self.library) do if saved.id==self.plan.id then self.library[i]=copy(self.plan); found=true; break end end
        if not found then self.library[#self.library+1]=copy(self.plan) end
        self.planDirty=false; self.dirtyKinds.library=true; self.dirtyKinds.draft=true; self:flush()
    elseif kind=="loadPlan" or kind=="duplicatePlan" or kind=="renamePlan" or kind=="deletePlan" or kind=="setPlanMetadata" then
        local index,saved
        for i,plan in ipairs(self.library) do if plan.id==action.planId then index=i; saved=plan; break end end
        if kind=="setPlanMetadata" and not action.planId then saved=self.plan end
        if not saved then return false,"Saved route unavailable" end
        if kind=="loadPlan" then
            if self.planDirty and not action.discardDraft then return false,"Save, discard or cancel the unsaved draft before loading" end
            local candidate=copy(saved)
            local loadSettings=action.settings or self.settings["library.loadSettings"] or "saved"
            if loadSettings=="ask" then return false,"Choose saved or current settings for this load" end
            if loadSettings=="current" then candidate.settings=settingSnapshot(self.settings) end
            local warnings={}
            if candidate.scope and candidate.scope.maps~=self.scope.maps then warnings[#warnings+1]="Map configuration differs. Road anchors require review." end
            if candidate.scope and candidate.scope.id~=self.scope.id then warnings[#warnings+1]="This is a template from another profile. Trip progress and observations are not imported." end
            candidate.scope=copy(self.scope)
            if self.graph then
                local bound,bindingWarnings=Routing.bindChoices(self.graph,candidate.roads or {})
                candidate.roads=bound
                for _,warning in ipairs(bindingWarnings or {}) do
                    warnings[#warnings+1]=type(warning)=="table" and tostring(warning.message or warning.reason or "A saved road requires review") or tostring(warning)
                end
            end
            self.preview={id=self:_id("load"),kind="load",inputRevision=self.plan and self.plan.revision,plan=candidate,status="ready",warnings=warnings,
                summary="Load saved planning intent. Navigation remains stopped."}
        elseif kind=="duplicatePlan" then
            local duplicate=copy(saved); duplicate.id=self:_id("plan"); duplicate.name=saved.name.." copy"; duplicate.modified=self.bridge:clock().wallMs
            self.library[#self.library+1]=duplicate; self.dirtyKinds.library=true
        elseif kind=="renamePlan" then
            if type(action.name)~="string" or action.name=="" or #action.name>256 then return false,"Enter a route name" end
            saved.name=action.name; saved.modified=self.bridge:clock().wallMs; self.dirtyKinds.library=true
        elseif kind=="deletePlan" then table.remove(self.library,index); self.dirtyKinds.library=true
        else
            if action.notes~=nil then saved.notes=tostring(action.notes):sub(1,8192) end
            if action.tags~=nil then saved.tags=copy(action.tags) end
            if action.favorite~=nil then saved.favorite=action.favorite==true end
            if saved==self.plan then self:_markPlan() else self.dirtyKinds.library=true end
        end
    elseif kind=="startTrip" or kind=="resumeTrip" then
        if not self.plan then return false,"Create a route first" end
        local mode=kind=="resumeTrip" and "resume" or action.mode or "new"
        if mode=="selected" then mode="fromStop" end
        if not self.calculation or not self.graph or self.graphBuild or self.roadLoadPending or self.roadInputs~=self.roadGeometrySignature then
            local queued,reason=self:calculate(nil,false)
            if not queued then return false,reason end
            self.routeRequests["route-calculate"].startTrip=copy(action)
            self.status="Trip requested; waiting for the route calculation"
            self:publish(); return true
        end
        local execution,failure=Navigation.start(self.plan,self.calculation,self.scope,{kind=mode,stopId=action.stopId,id=self:_id("trip")},self.execution)
        if not execution then return false,failure end
        self:_setExecution(execution)
        if mode~="resume" then self.execution.tripOrigin=copy(self:context(nil,self.bridge:telemetry()).position); self.execution.startedGameHours=self.bridge:clock().gameHours end
        self.execution.status="paused"; self.pendingTrip=self.execution.id
        self.mode="Navigate"
        local queued,reason=self:calculate({kind="remaining"},false)
        if not queued then self.pendingTrip=nil; return false,reason end
    elseif kind=="pauseTrip" then
        self.pendingTrip=nil
        local request=self.routeRequests and self.routeRequests["route-calculate"]
        if request then request.startTrip=nil end
        if self.execution then self.execution.status="paused"; self.dirtyKinds.execution=true end
    elseif kind=="skipStop" or kind=="completeObjective" then
        if not self.execution then return false,"Start a trip first" end
        local id=action.stopId or self.execution.currentStopId
        local found=false; for _,stop in ipairs(self.plan.stops) do if stop.id==id then found=true end end
        if not found then return false,"Trip stop unavailable" end
        if kind=="skipStop" then self.execution.skipped[id]={explicit=true,reason="Skipped by player"}
        else self.execution.objectives[id]={confirmed=true,gameHours=self.bridge:clock().gameHours} end
        self.dirtyKinds.execution=true
    elseif kind=="setSetting" or kind=="resetSetting" then
        local scope=action.key=="privacy.profile" and "global" or action.scope or "global"
        if not self.prefs[scope] then return false,"Unknown settings scope" end
        if kind=="resetSetting" then self.prefs[scope][action.key]=nil
        else
            local ok,failure=Settings.validate(action.key,action.value)
            if not ok then return false,failure end
            self.prefs[scope][action.key]=action.value
        end
        self:_settingsChanged({[action.key]=true})
        if scope=="global" and self.globalStore then self:_save("settings",{schema=1,values=self.prefs.global},self.globalStore)
        elseif scope=="world" then self.dirtyKinds.settings=true end
    elseif kind=="setSource" then
        local source
        for _,row in ipairs(self.sources) do if row.id==action.sourceId then source=row end end
        if not source or action.enabled and source.accessStatus~="approved" then return false,"This source has no approved compatible snapshot" end
        local config=copy(self.sourceConfig[action.sourceId] or {})
        if action.enabled~=nil then config.enabled=action.enabled==true end
        if action.allDomains then config.domains=nil
        elseif action.domains~=nil then config.domains=Json.array(copy(action.domains)) end
        if action.policy then config.policy=action.policy end
        if action.intervalHours then config.intervalHours=math.max(1,tonumber(action.intervalHours) or 24) end
        if action.precedence then config.precedence=action.precedence end
        self.sourceConfig[action.sourceId]=config
        if action.enabled and not source.localData then
            self.prefs.world["providers.enabled"]=true; self.settings["providers.enabled"]=true; self.dirtyKinds.settings=true
        end
        self.dirtyKinds.sources=true; self:refreshSources("manual",{action.sourceId})
    elseif kind=="refreshSources" then self:refreshSources(action.revalidate and "revalidate" or "manual",action.sourceIds or action.sourceId and {action.sourceId})
    elseif kind=="rebuildLocal" then
        self.bridge.mapRevision=self.bridge.mapRevision+1
        self:_queueLocalCatalog(true)
        if self.mapUI then self:attachMap(self.mapUI,true) end
    elseif kind=="purgePublic" then
        self.publicAvailability=(self.publicAvailability or 0)+1
        self.sourceEpoch=(self.sourceEpoch or 0)+1
        self.scheduler:cancel("snapshot-manifests"); self.scheduler:cancel("snapshot-records"); self.sourceLoading=false
        if action.sourceId then
            self.packPartitions[action.sourceId]=nil; self.packCache[action.sourceId]=nil; self.packChecks[action.sourceId]=nil
            self.status="Source derived cache cleared; the Workshop pack remains installed"
        else
            local result=(self.publicStore or self.storage):purgePublic()
            if result.state=="partial" then self:_error("Cache purge","Some corrupt cache files require manual cleanup") end
            self.packPartitions={}; self.packCache={}; self.packChecks={}
        end
        for _,source in ipairs(self.sources) do
            if source.accessStatus=="approved" and (not action.sourceId or source.id==action.sourceId or source.status=="loading") then
                source.status=not source.enabled and "disabled" or self.packCache[source.id] and "cached" or "cleared"
                source.reason="Refresh cancelled by cache purge; the Workshop source remains installed"
                source.stale=nil
            end
        end
        self:_savePublicPacks()
        self.packRoads={}
        for _,partition in pairs(self.packPartitions) do for _,road in ipairs(partition.roads or {}) do self.packRoads[#self.packRoads+1]=road end end
        self.bindingsInput=nil; self.boundPackPartitions=nil; self:_refreshLocationBindings(); self:_mergeRoads()
        self.indexDirty=true; self:_queueIndex()
    elseif kind=="saveQuery" then
        local ast,failure=Query.parse(action.text or self.queryText)
        if not ast then return false,failure end
        if type(action.name)~="string" or action.name=="" then return false,"Enter a saved search name" end
        self.searches[#self.searches+1]={id=self:_id("search"),name=action.name,text=Query.format(ast),ast=ast,scope=copy(action.scope),signature=self.catalog.signature}
        self.dirtyKinds.searches=true
    elseif kind=="manualMemoryComplete" then
        accepted,error=self.memory:setManual(action.memoryId,action.complete==true)
        if accepted then self.dirtyKinds.memory=true; self:_privatePartitions(); self:_queueIndex() end
    elseif kind=="excludeMemory" then
        accepted,error=self.memory:exclude(action.memoryId,action.excluded~=false)
        if accepted then self.dirtyKinds.memory=true; self:_privatePartitions(); self:_queueIndex() end
    elseif kind=="navigateBrowse" or kind=="recenter" then
        self.prefs.session["navigation.follow"]=kind=="recenter" and "follow" or "browse"
        self.settings["navigation.follow"]=self.prefs.session["navigation.follow"]
    elseif kind=="export" then
        local value
        if action.kind=="plan" then
            if action.target=="saved" or action.id and (not self.plan or action.id~=self.plan.id) and action.target~="draft" then
                for _,plan in ipairs(self.library) do if plan.id==action.id then value=plan; break end end
            else value=self.plan end
            if not value then return false,"No route to export" end
            value={schema=1,kind="plan",plan=value,execution=action.includeExecution and self.execution or nil}
        elseif action.kind=="waypoints" then value={schema=1,kind="waypoints",records=self.waypoints}
        elseif action.kind=="settings" then value={schema=1,kind="settings",values=self.settings}
        else return false,"Unsupported export kind" end
        local redaction=copy(action.redaction or {}); redaction.names=redaction.privateNames==true
        if redaction.profile==nil then redaction.profile=self.settings["privacy.redactExport"] end
        self.exportText,error=self.storage:export(value,redaction)
        if not self.exportText then return false,error end
    elseif kind=="import" then
        if action.cancel then self.importPreview=nil
        elseif action.apply then
            local preview=self.importPreview
            if not preview or preview.kind~=action.kind then return false,"Validate an import before applying it" end
            if preview.kind=="plan" then
                self:_rememberPlan(); self.plan=preview.value.plan or preview.value
                self.plan=copy(self.plan); self.plan.id=self:_id("plan"); self.plan.scope=copy(self.scope)
                self:_setExecution(nil); self:_markPlan(); self:calculate(nil,false)
            elseif preview.kind=="waypoints" then
                for _,value in ipairs(preview.value.records or {}) do
                    value=copy(value); value.id="waypoint:"..self:_id("imported"); self.waypoints[#self.waypoints+1]=value
                end
                self.dirtyKinds.waypoints=true; self:_privatePartitions(true); self:_queueIndex()
            else
                for key,value in pairs(preview.value.values or {}) do
                    local valid,failure=Settings.validate(key,value)
                    if not valid then return false,failure end
                end
                local changed={}
                for key,value in pairs(preview.value.values or {}) do
                    local target=key=="privacy.profile" and self.prefs.global or self.prefs.world
                    target[key]=value; changed[key]=true
                end
                self:_settingsChanged(changed)
                if changed["privacy.profile"] and self.globalStore then self:_save("settings",{schema=1,values=self.prefs.global},self.globalStore) end
                self.dirtyKinds.settings=true
            end
            self.importPreview=nil
        else
            local value,failure,status=self.storage:import(action.text,action.kind or "plan")
            if not value then return false,failure end
            if status.readOnly then return false,"This import uses a future schema and can only be exported" end
            if action.kind=="plan" then
                local valid,reason=Routing.validatePlan(value.plan or value)
                if not valid then return false,reason end
            elseif action.kind=="waypoints" then
                if type(value.records)~="table" or #value.records>10000 then return false,"Invalid waypoint import" end
            elseif action.kind=="settings" then
                if type(value.values)~="table" then return false,"Invalid settings import" end
                for key,item in pairs(value.values) do local valid,reason=Settings.validate(key,item); if not valid then return false,reason end end
            else return false,"Unsupported import kind" end
            self.importPreview={id=self:_id("import"),kind=action.kind,value=value,
                summary="Validated "..action.kind.." data. Apply explicitly to import it.",warnings={"Imported observations and trip progress are not activated."}}
        end
    elseif kind=="forgetProfile" then
        if not action.confirm then return false,"Confirm forgetting this private profile" end
        self.selectionEpoch=(self.selectionEpoch or 0)+1; self.pendingSelection=nil
        self.queryEpoch=(self.queryEpoch or 0)+1; self.searchPending=false
        self.routeRequests={}; self.pendingTrip=nil
        self:_releaseGraphPriority()
        for _,key in ipairs({"selection","search","catalog-private","catalog-public","catalog-compose","route-calculate","route-preview"}) do self.scheduler:cancel(key) end
        self.indexBusy=false; self.catalogLanes=nil
        for _,entry in ipairs(self.scheduler:status().queued) do
            if entry.key:sub(1,14)=="persist:world:" then
                self.scheduler:cancel(entry.key)
                if self.persisting then self.persisting[entry.key]=nil end
                if self.pendingSaves then self.pendingSaves[entry.key]=nil end
                if self.failedSaves then self.failedSaves[entry.key]=nil end
            end
        end
        for key in pairs(self.failedSaves or {}) do if key:sub(1,14)=="persist:world:" then self.failedSaves[key]=nil end end
        self.erasingProfile=true; self.purgeFailed=nil
        if self.execution then self.execution.status="paused" end
        self.status="Removing this profile's private records"
        self.scheduler:submit(self.storage:purgePrivateJob(),function(result,error)
            if error or not result or result.state~="purged" then
                self.erasingProfile=false; self.purgeFailed=true
                self:_error("Private erasure",error or "Some private records could not be erased. Export retained data and retry.")
            else self:_finishProfileErasure() end
            self:publish()
        end)
    elseif kind=="chooseAlternative" then
        local candidate,failure=Routing.chooseAlternative(self.plan,self.calculation,action.index,action.legId)
        if not candidate then return false,failure end
        return self:calculate(action.scope,true,candidate)
    elseif kind=="annotateMemory" then
        accepted,error=self.memory:annotate(action.memoryId,{note=action.note,bookmark=action.bookmark,ownStorage=action.ownStorage,reminderGameHours=action.reminderGameHours})
        if accepted then self.dirtyKinds.memory=true; self:_privatePartitions(); self:_queueIndex() end
    elseif kind=="resetLearning" then
        self.memory.state.learning=nil; self.travelModel=nil; self.travelRate=nil; self.revisitModel=nil
        if self.travel then self.travel:reset() end
        for _,record in pairs(self.memory.state.containers) do record.forecasts={}; record.needsForecast=true end
        self.dirtyKinds.memory=true; self.dirtyKinds.learning=true
    elseif kind=="pinSelection" or kind=="batchTag" then
        if kind=="pinSelection" then
            for _,entity in ipairs(selectedList(self)) do
                if not entityPoint(entity) then return false,"Choose a location candidate before pinning "..tostring(entity.name) end
            end
        end
        for _,entity in ipairs(selectedList(self)) do
            local value=copy(self.annotations[entity.id] or {kind=entity.kind,name=entity.name})
            if kind=="pinSelection" then value.pinned=action.pinned~=false; value.point=copy(entityPoint(entity))
            else value.tags=copy(action.tags or {}) end
            self.annotations[entity.id]=value
        end
        self.dirtyKinds.annotations=true; self:_privatePartitions(true); self:_queueIndex()
    elseif kind=="compareSelection" then
        self.comparison={}
        for _,entity in ipairs(selectedList(self)) do
            if #self.comparison>=100 then break end
            self.comparison[#self.comparison+1]={id=entity.id,name=entity.name,kind=entity.kind,properties=copy(entity.properties),claims=copy(entity.claims)}
        end
    else return false,"Unknown Atlas action "..kind end
    if accepted then self:publish() end
    return accepted,error
end

function App:shutdown()
    if not self.running then return end
    for _,entry in ipairs(self.scheduler:status().queued) do
        if entry.key:sub(1,8)~="persist:" and entry.key~="private-purge" then self.scheduler:cancel(entry.key) end
    end
    self:flush()
    for _=1,4096 do if #self.scheduler.jobs==0 then break end; self.scheduler:tick(10,8192) end
    if #self.scheduler.jobs>0 then self:_error("Save","Shutdown work limit reached before all private records were saved") end
    self.scheduler:shutdown(); self.bridge:shutdown(); self.running=false
end

App.copy=copy
return App
