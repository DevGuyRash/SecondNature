local Tables=require "KnoxAtlas/Tables"
local Catalog=require "KnoxAtlas/Catalog"
local RecordIds=require "KnoxAtlas/RecordIds"
local SelectionRefs=require "KnoxAtlas/SelectionRefs"
local CatalogComposition=require "KnoxAtlas/CatalogComposition"
local Query=require "KnoxAtlas/Query"
local Candidates=require "KnoxAtlas/LocationCandidates"
local Routing=require "KnoxAtlas/Routing"
local Navigation=require "KnoxAtlas/Navigation"
local Memory=require "KnoxAtlas/Memory"
local Learning=require "KnoxAtlas/Learning"
local TravelTracker=require "KnoxAtlas/TravelTracker"
local Risk=require "KnoxAtlas/Risk"
local Settings=require "KnoxAtlas/Settings"
local Scheduler=require "KnoxAtlas/Scheduler"
local Packs=require "KnoxAtlas/Packs"
local SourcePolicy=require "KnoxAtlas/SourcePolicy"
local LocationBindings=require "KnoxAtlas/LocationBindings"
local BuiltinSnapshots=require "KnoxAtlas/BuiltinSnapshots"
local Json=require "KnoxAtlas/Json"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Text=require "KnoxAtlas/Text"
local Exploration=require "KnoxAtlas/Exploration"
local App={}
App.__index=App

local memoryKinds={remembered_item=true,memory_container=true,memory_visit=true}

local function copy(value,seen,pulse)
    if type(value)~="table" or value==Json.null then return value end
    seen=seen or {}; if seen[value] then return seen[value] end
    local out={}; seen[value]=out
    for key,item in pairs(value) do out[key]=copy(item,seen,pulse); if pulse then pulse() end end
    return setmetatable(out,getmetatable(value))
end

local function embeddedGameSource(manifest)
    return manifest and manifest.modId=="KnoxAtlas" and manifest.providerId=="pz_base_42_21"
end

local function retainedPublicPack(partition)
    local manifest=type(partition)=="table" and partition.manifest
    return type(manifest)=="table" and type(manifest.cache)=="table" and not embeddedGameSource(manifest)
        and manifest.accessStatus=="approved" and manifest.cache.retentionAllowed==true
end

local function keys(map)
    local out={}; for key in pairs(map or {}) do out[#out+1]=key end; table.sort(out); return out
end

local function samePlanValue(a,b)
    if type(a)~=type(b) then return false end
    if type(a)~="table" then return a==b end
    if a==Json.null or b==Json.null then return a==b end
    if Json.isArray(a)~=Json.isArray(b) then return false end
    for key,value in pairs(a) do if not samePlanValue(value,b[key]) then return false end end
    for key in pairs(b) do if a[key]==nil then return false end end
    return true
end

local function matchesNamedPlan(plan,library)
    for _,saved in ipairs(library) do if saved.id==plan.id and samePlanValue(plan,saved) then return true end end
    return false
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

local function incompleteEmptyLocations(row)
    return row and row.locationsComplete==false and row.locationCount==0 and Candidates.count(row.locationCandidates)==0
end

local function directLocationRow(entity)
    if not entity then return end
    local p=entityPoint(entity)
    if p or Candidates.count(entity.locationCandidates)>0 then
        return {id=entity.id,entity=entity,name=entity.name,kind=entity.kind,point=p,locationCount=entity.locationCount or p and 1 or 0,
            locationCandidates=entity.locationCandidates or {},locationsComplete=entity.locationsComplete~=false,
            requiresLocationChoice=entity.requiresLocationChoice==true,matchedBy={}}
    end
end

local function waypointText(value,limit,required)
    return type(value)=="string" and Text.toBytes(value,limit)~=nil and (not required or value~="")
        and not value:find("[%z\1-\8\11\12\14-\31]")
end

local function waypointArray(value,limit,pulse)
    if not Json.isDataTable(value) or getmetatable(value)~=nil and not Json.isArray(value) and Tables.any(value) then return false end
    local count=0
    for key in pairs(value) do
        if type(key)~="number" or key%1~=0 or key<1 or key>limit then return false end
        count=count+1
        if pulse then pulse() end
    end
    return count<=limit and count==#value
end

local function normalizeWaypoint(value,mapId)
    if not Json.isDataTable(value) or Json.isArray(value) then return nil,"Invalid waypoint record" end
    if value.id~=nil and not waypointText(value.id,256,true) then return nil,"Invalid waypoint ID" end
    local p=value.point
    if not Json.isDataTable(p) or Json.isArray(p) or type(p.x)~="number" or type(p.y)~="number" or type(p.z)~="number"
        or p.x~=p.x or p.y~=p.y or math.abs(p.x)>10000000 or math.abs(p.y)>10000000 or p.z%1~=0 or p.z < -32 or p.z>64 then
        return nil,"Enter finite world coordinates and a floor from -32 to 64"
    end
    if p.mapId~=nil and (not waypointText(p.mapId,256,true) or p.mapId~=mapId) then
        return nil,"Waypoint coordinates belong to a different map. Review them before importing."
    end
    if not waypointText(value.name,256,true) then return nil,"Enter a waypoint name within 256 bytes" end
    local note=value.note==nil and "" or value.note
    local collection=value.collection==nil and "" or value.collection
    if not waypointText(note,4096) then return nil,"Enter a waypoint note within 4096 bytes" end
    if not waypointText(collection,256) then return nil,"Enter a waypoint folder within 256 bytes" end
    if value.visible~=nil and type(value.visible)~="boolean" then return nil,"Waypoint visibility must be on or off" end
    local tags=value.tags==nil and {} or value.tags
    if not waypointArray(tags,64) then return nil,"Waypoint tags must be a list of at most 64 tags" end
    local normalizedTags=Json.array()
    for _,tag in ipairs(tags) do
        if not waypointText(tag,256,true) then return nil,"Enter waypoint tags within 256 bytes each" end
        normalizedTags[#normalizedTags+1]=tag
    end
    return {name=value.name,note=note,collection=collection,visible=value.visible~=false,tags=normalizedTags,
        point={x=p.x,y=p.y,z=p.z,mapId=mapId}}
end

local function ownedWaypoint(value,id,scope)
    local p=copy(value.point)
    return {id=id,kind="waypoint",name=value.name,note=value.note,point=p,tags=copy(value.tags),
        collection=value.collection,visible=value.visible,properties={category="waypoint",tags=copy(value.tags),note=value.note},
        claims={{id=id..":annotation",sourceId="knoxatlas:private",lineageId=scope.id,evidence="annotation",point=p,
            applicability="matched",certainty="user_annotation"}}}
end

local routeAliases={objective="route.objective",surfaceRule="route.surface",avoidHighways="route.highways",
    turnPenaltyCost="route.turnPenalty",uTurnPenaltyCost="route.uTurnPenalty",allowUTurns="route.allowUTurns",
    respectManualBlocks="route.manualBlocks",enforceRegions="route.enforceRegions",optimizeSweeps="route.optimizeSweeps"}

local function settingSnapshot(values)
    local out={}
    for _,row in ipairs(Settings.schema) do
        local key=row.key
        if key:sub(1,6)=="route." or key:sub(1,8)=="vehicle." or key:sub(1,11)=="navigation." then out[key]=copy(values[key]) end
    end
    for alias,key in pairs(routeAliases) do out[alias]=copy(values[key]) end
    if out.avoidHighways=="prefer_avoid" then out.avoidHighways="prefer" end
    out.weights={distance=values["route.distanceWeight"],time=values["route.timeWeight"],fuel=values["route.fuelWeight"],risk=values["route.riskWeight"]}
    return out
end

local function currentPlanSettings(authored,values)
    local out=copy(authored or {})
    for key,value in pairs(settingSnapshot(values)) do out[key]=value end
    return out
end

local function routeRequestSettings(app,plan)
    local values={}
    for key,value in pairs(settingSnapshot(app.settings)) do if key:sub(1,11)~="navigation." then values[key]=value end end
    for key,value in pairs((plan or app.plan or {}).settings or {}) do if key:sub(1,11)~="navigation." then values[key]=value end end
    values.mapReveal=app.settings["map.reveal"]
    if values.mapReveal~="full" then
        values.explorationCellSize,values.explorationBasis=app.bridge:explorationGrid()
    end
    return assert(Json.encode(values))
end

local function validatedSettings(app,values,pulse)
    local effective=copy(app.settings)
    for key,value in pairs(values) do effective[key]=value; if pulse then pulse() end end
    for key,value in pairs(values) do
        if pulse then pulse() end
        local valid,failure=Settings.validate(key,value,effective)
        if not valid then return nil,failure end
    end
    return true
end

local function queryUsesRoute(ast)
    if type(ast)~="table" then return false end
    if ast.type=="group" and ast.within=="route" then return true end
    if ast.child and queryUsesRoute(ast.child) then return true end
    for _,child in ipairs(ast.children or {}) do if queryUsesRoute(child) then return true end end
    return false
end

local function queryUsesArea(ast)
    if type(ast)~="table" then return false end
    if ast.type=="group" and ast.within=="area" then return true end
    if ast.child and queryUsesArea(ast.child) then return true end
    for _,child in ipairs(ast.children or {}) do if queryUsesArea(child) then return true end end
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

local function selectionRefs(app)
    if not app.selectionRefs then
        app.selectionRefs=SelectionRefs.new()
        for _,id in ipairs(app.selectionOrder or {}) do
            local entity=app.selected and app.selected[id]
            if entity then SelectionRefs.append(app.selectionRefs,RecordIds.array({id}),{_catalog=Catalog.project(app.catalog),_direct=true,_directRow=directLocationRow(entity)}) end
        end
    end
    return app.selectionRefs
end

function App:selectionContains(id) return SelectionRefs.contains(selectionRefs(self),id) end

function App:_selectedContext(id) return id and SelectionRefs.context(selectionRefs(self),id) end

function App:_selectedEntity(id)
    local context=self:_selectedContext(id)
    if not context then return end
    local row=self.selectedRows and self.selectedRows[id] or context._directRow
    return row and row.entity or Catalog.resolve(context._catalog,id)
end

function App:_detailVisibilityKey()
    if self._detailSettingsOwner~=self.settings then
        self._detailSettingsOwner=self.settings;self._detailSettingsSerial=(self._detailSettingsSerial or 0)+1
    end
    return tostring(self._detailSettingsSerial)..":"..tostring(self.mode)..":"..tostring(self.settings["map.reveal"])
end

function App:_detailVisibilityRequest()
    local mode,reveal=self.mode,self.settings["map.reveal"]
    local bridge=self.bridge
    local isExplored=bridge.isExplored
    local started=bridge:clock().sessionMs
    return {key=self:_detailVisibilityKey(),window={startedSessionMs=started,reveal=reveal,mode=mode},includeEntity=function(entity)
        if mode=="Memory" and not memoryKinds[entity.kind] then return false end
        if reveal=="full" then return true end
        local point=entityPoint(entity)
        if not point then return true end
        for _,claim in ipairs(entity.claims or {}) do
            if claim.evidence=="observation" or claim.evidence=="annotation" and claim.sourceId=="knoxatlas:private" then return true end
        end
        return isExplored(bridge,point)
    end}
end

function App:_selectionToken()
    return tostring(self.scope.id)..":"..tostring(self.scope.maps)..":selection:"..tostring(self.selectionEpoch or 0)..":"..tostring(self.catalogLanes and self.catalogLanes.policy)..":"..self:_detailVisibilityKey()
end

function App:selectionIds(offset,limit,token)
    if type(offset)~="number" or offset%1~=0 or offset<0 or type(limit)~="number" or limit%1~=0 or limit<1 or limit>100 then return nil,"Choose a selection offset and a batch of at most 100 IDs" end
    local current=self:_selectionToken()
    if token and token~=current then return nil,"The selection or source policy changed. Read the selection again." end
    if self.pendingSelection or self.erasingProfile or self.purgeFailed or self.profileChangeRequested then return nil,"Wait for the selection and profile to settle" end
    local refs=selectionRefs(self)
    local ids=SelectionRefs.batch(refs,offset,limit)
    return {ids=ids,offset=offset,limit=limit,count=refs.count,token=current,complete=offset+#ids>=refs.count}
end

function App:_selectionPreview()
    local refs=selectionRefs(self)
    if self._selectionPreviewRefs~=refs or self._selectionPreviewRevision~=refs.revision then
        self.selectionOrder=SelectionRefs.batch(refs,0,100)
        self._selectionPreviewRefs=refs;self._selectionPreviewRevision=refs.revision
    end
    return self.selectionOrder,refs.count
end

local function selectedList(app,ids,limit)
    local result={}
    local read
    if ids then local index=0;read=function() index=index+1;return ids[index] end
    else read=SelectionRefs.each(selectionRefs(app),0,limit) end
    while true do
        local id=read();if not id then break end
        local entity=app:_selectedEntity(id) or Catalog.resolve(app.catalog,id)
        if entity then result[#result+1]=entity end
    end
    return result
end

local function selectable(app,id,catalog,rows)
    local row=(rows or app.resultRowsById or {})[id]
    if not rows and not row and app.selectedRows then row=app.selectedRows[id] end
    local entity=row and row.entity or Catalog.resolve(catalog or app.catalog,id)
    if not entity then return nil end
    if not row or not row.locationCandidates or Candidates.count(row.locationCandidates)==0 and row.locationCount==0 and row.locationsComplete~=false then return entity end
    local value={}
    for key,item in pairs(entity) do value[key]=item end
    value.locationCandidates=row.locationCandidates; value.locationCount=row.locationCount
    value.locationsComplete=row.locationsComplete; value.requiresLocationChoice=row.requiresLocationChoice
    return value
end

local function requiresApproach(entity)
    return entity~=nil and (entity.kind=="building" or entity.kind=="room" or entity.properties and entity.properties.approachRequired==true)
end

local function routeLocation(app,id,p,locationId)
    if id~=nil and type(id)~="string" or locationId~=nil and type(locationId)~="string" then return nil,nil,"Choose a valid target or location identity." end
    local context=app:_selectedContext(id)
    if context and context._policy and context._policy~=(app.catalogLanes and app.catalogLanes.policy) then return nil,nil,"The selected source policy changed. Prepare the selected locations again." end
    local catalog=context and context._catalog or app.results._catalog or app.catalog
    local prepared=app._preparedRows and app._preparedRows[id]
    if not context and prepared then context=prepared.context;catalog=context and context._catalog or catalog end
    local row
    if context then row=app.selectedRows[id] or prepared and prepared.context==context and prepared.row
    else row=app.resultRowsById and app.resultRowsById[id] end
    local entity=app:_selectedEntity(id) or row and row.entity or id and Catalog.resolve(catalog,id)
    local candidates=row and row.locationCandidates or entity and entity.locationCandidates or {}
    local pinnedLocation
    for _,claim in ipairs(entity and entity.claims or {}) do
        local q=claim.point
        if claim.sourceId=="knoxatlas:private" and claim.evidence=="annotation" and claim.applicability~="incompatible"
            and claim.locationId and q and q.x==p.x and q.y==p.y and q.z==p.z and q.mapId==p.mapId then
            if pinnedLocation and pinnedLocation~=claim.locationId then return nil,nil,"Choose the intended pinned source location." end
            pinnedLocation=claim.locationId
        end
    end
    locationId=locationId or pinnedLocation
    if not locationId and row and row.locationsComplete==false then return nil,nil,"Choose a location with its source identity while location coverage is incomplete." end
    local matched
    for _,candidate in Candidates.iter(candidates) do
        local q=candidate.point
        if q and q.x==p.x and q.y==p.y and q.z==p.z and (not q.mapId or q.mapId==p.mapId)
            and (not locationId or candidate.locationId==locationId) then
            if matched and matched~=candidate.locationId then return nil,nil,"Choose a location with an unambiguous room or building identity." end
            matched=candidate.locationId
        end
    end
    if Candidates.count(candidates)>0 and not matched then return nil,nil,"Choose a location from the retained result before routing." end
    if locationId and not matched then
        local direct=entity and entityPoint(entity)
        local location=locationId==pinnedLocation and Catalog.resolve(catalog,locationId)
        local placed=location and entityPoint(location)
        local own=direct and locationId==entity.id and direct.x==p.x and direct.y==p.y and direct.z==p.z and direct.mapId==p.mapId
        local bound=placed and placed.x==p.x and placed.y==p.y and placed.z==p.z and placed.mapId==p.mapId
        if not own and not bound then return nil,nil,"Prepare and choose a location from the retained result before routing." end
    end
    locationId=matched or locationId
    if locationId then
        local location=Catalog.resolve(catalog,locationId)
        if not location then return nil,nil,"The chosen location is unavailable in its source snapshot. Choose it again." end
        return location,locationId,nil,entity
    end
    if entity and not entityPoint(entity) then return nil,nil,"Prepare and choose a location with its source identity before routing." end
    return entity,nil,nil,entity
end

function App.new(bridge,storage,savedSettings)
    savedSettings=savedSettings or {}
    local self=setmetatable({bridge=bridge,storage=storage,globalStore=savedSettings.globalStore,publicStore=savedSettings.publicStore,
        prefs={global=savedSettings.global or {},world={},session={}},revision=0,idCounter=0,
        partitions={},packPartitions={},packCache={},packChecks={},packRoads={},nativeRoads={},sources={},sourceConfig={},waypoints={},annotations={},library={},collections={},searches={},
        catalog={revision=0,signature="empty",entitiesById={},idSource=RecordIds.array({}),postings={},spatial={},relationSources={},missingEndpoints={},coverage={},sources={}},
        selected={},selectedContexts={},selectedRows={},selectionOrder={},selectionRefs=SelectionRefs.new(),shownIds={},selectionSnapshot=nil,queryText="",searchVisible=false,searchRequested=false,searchPending=false,results={rows={},total=0,unknown=0,facets={},entityIds={}},
        mode="Explore",undoStack={},redoStack={},dirtyKinds={},diagnosticMessages={},roads={},
        lastSampleMs=-10000,lastPublishMs=-10000,lastSaveMs=0,lastPackCheck=0,indexDirty=false,indexBusy=false,
        mapRetries=0,running=true,nativePending=true,recovery={},waypointRevision=0},App)
    if savedSettings.globalRecovery then
        local record=savedSettings.globalRecovery
        self.prefs.global={}
        self.recovery["global:settings"]={value=record.value,raw=record.status and record.status.raw,state="future",store=self.globalStore,kind="settings"}
        self:_error("Storage","Global settings use a newer schema. Persistent global changes are read-only. Recovery export is available.")
    end
    local effectiveGlobal=Settings.resolve(self.prefs.global)
    self.scope=bridge:scope(effectiveGlobal["privacy.profile"])
    bridge.scopeId=self.scope.id
    self.scheduler=Scheduler.new(function() return self.bridge:wallNow() end)
    if bridge.configureRoadCache then bridge:configureRoadCache(self.publicStore,self.scheduler) end
    local function load(kind,target)
        target=target or storage
        local value,status=target:load(kind)
        if status and (status.readOnly or kind=="memory" and status.state=="corrupt") then
            local id=target==self.publicStore and "public:"..kind or kind
            self.recovery[id]={value=value,raw=status.raw,state=status.state or "future",store=target,kind=kind}
            self:_error("Storage",id.." uses a newer schema. It was not activated. Recovery export is available.")
            return nil
        end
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
    if self.plan then
        if type(draft.dirty)=="boolean" then self.planDirty=draft.dirty
        else self.planDirty=not matchesNamedPlan(self.plan,self.library) end
    end
    local execution=load("execution"); self.execution=execution and execution.execution
    if self.execution then
        self.execution.status=(self.execution.status=="finished" or self.execution.status=="complete") and "finished" or "paused"
    end
    local memory=load("memory")
    local memoryFailure
    if memory and (type(memory)~="table" or type(memory.state)~="table" or memory.schema~=1 and memory.schema~=2 or memory.schema==2 and memory.kind~="knoxatlas_memory") then
        memoryFailure="unsupported_memory_envelope"
    else self.memory,memoryFailure=Memory.new(memory and memory.state,self:_memoryOptions()) end
    if memoryFailure then
        self.recovery.memory={value=memory,state="invalid",store=storage,kind="memory"}
        self:_error("Memory",memoryFailure..". Recovery export is available.")
    end
    self.memory=self.memory or Memory.new(nil,self:_memoryOptions())
    if memory and memory.schema==1 and not self.recovery.memory then self.dirtyKinds.memory=true end
    bridge.inspectionSink=function() self:observeInspection(bridge:takeInspectionEvents()) end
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
        local packs=load("public_packs",self.publicStore)
        self.packCache=packs and packs.cache or {}; self.packChecks=packs and packs.checks or {}
        for _,partition in pairs(self.packCache) do
            if not retainedPublicPack(partition) then self.publicPackSnapshotRequired=true;break end
        end
    end
    local profile=load("profile")
    local clock=bridge:clock()
    local previousScope=profile and profile.scope
    if memory and self.scope.characterIdentityQuality~=nil and (not previousScope or self.scope.characterIdentityQuality=="unknown" or previousScope.characterIdentityQuality~=self.scope.characterIdentityQuality
        or previousScope.character~=self.scope.character) and not self.recovery.memory then
        self.memory:invalidateForecasts("character_context_changed_or_unverified"); self.dirtyKinds.memory=true
        self:_error("Character","World history and plans are retained. Earlier predictions are historical until new inspections establish a baseline.")
    end
    if profile and profile.lastGameHours and clock.gameHours and clock.gameHours+0.01<profile.lastGameHours then
        self.memory=Memory.new(); self.execution=nil; self.revisitModel=nil; self.travelModel=nil
        self.profileNeedsReview=true
        self.status="World time moved behind the saved history. Choose a separate Atlas profile before recording new observations."
    else self.status=self.scope.warning or "Indexing active game metadata" end
    if self.execution and self.plan then
        local eligible,reason=Navigation.compatible(self.execution,self.plan,self.scope)
        if not eligible then self.execution.pauseReason=reason; self:_error("Trip",reason) end
    end
    if not self.profileNeedsReview and not self.recovery.memory then
        local changed=self.memory:updateRules({scopeId=self.scope.id,gameHours=clock.gameHours},bridge:rules())
        if changed.changed then self.dirtyKinds.memory=true end
    end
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
        local snapshot={version=self.privateVersion,scopeId=self.scope.id,maps=self.scope.maps}
        self.privateSnapshot=snapshot
        self.partitions.private=self.partitions.private or {sourceId="knoxatlas:private",signature="private-empty",
            manifest={providerId="knoxatlas:private",lineageId=snapshot.scopeId,sourceClass="private",enabled=true},
            records={},relations={},coverage={state="private_annotations"}}
        local waypoints,annotations=self.waypoints,self.annotations
        local job=Scheduler.job("private-snapshot",3,"private-"..snapshot.version,function(pulse)
            local records={}
            for _,waypoint in ipairs(waypoints) do records[#records+1]=copy(waypoint,nil,pulse); pulse() end
            for id,annotation in pairs(annotations) do
                records[#records+1]={id=id,kind=annotation.kind,name=annotation.name,properties={tags=copy(annotation.tags,nil,pulse),pinned=annotation.pinned},
                    claims={{id="annotation:"..id,sourceId="knoxatlas:private",lineageId=snapshot.scopeId,evidence="annotation",
                        point=copy(annotation.point,nil,pulse),locationId=annotation.locationId,applicability="matched",certainty="user_annotation"}}}
                pulse()
            end
            return {sourceId="knoxatlas:private",signature="private-"..snapshot.version,
                manifest={providerId="knoxatlas:private",lineageId=snapshot.scopeId,sourceClass="private",enabled=true},
                records=records,relations={},coverage={state="private_annotations"}}
        end)
        self.scheduler:submit(job,function(partition,error)
            if self.privateSnapshot~=snapshot or self.privateVersion~=snapshot.version or self.scope.id~=snapshot.scopeId
                or self.scope.maps~=snapshot.maps or self.erasingProfile or self.purgeFailed or self.profileChangeRequested or not self.running then return end
            self.privateSnapshot=nil
            if error then self:_error("Private snapshot",error)
            else self.partitions.private=partition; self.indexDirty=true; self:_queueIndex() end
            self:publish()
        end)
    end
    local signature="memory-"..self.memory.state.revision
    if not self.partitions.memory or self.partitions.memory.signature~=signature then
        self.partitions.memory={sourceId="knoxatlas:private-memory",signature=signature,
            manifest={providerId="knoxatlas:private-memory",lineageId=self.scope.id,sourceClass="private",enabled=true},
            records=self.memory:records(),relations={},coverage={state="personal_observations"}}
    end
    self.indexDirty=true
end

function App:_nativeRefreshAdmission()
    local versions={}
    local function context(value)
        local source=value and value._catalog and value._catalog._partitions and value._catalog._partitions.local_game
        if source then versions[source.signature]=true end
    end
    for _,part in ipairs(selectionRefs(self).parts) do context(part.context) end
    for _,part in ipairs(self.shownSelection and self.shownSelection.parts or {}) do context(part.context) end
    if self.inspectorLocation then context(self.inspectorLocation.context) end
    local count=0
    for _ in pairs(versions) do count=count+1 end
    if count>=2 then return false,"Refresh deferred because selected results retain two native source versions. Release the older selection before rebuilding." end
    return true
end

function App:_queueLocalCatalog()
    local admitted,failure=self:_nativeRefreshAdmission()
    if not admitted then self.status=failure;return false,failure end
    local job
    local function publish(partition)
        if self.nativeJob~=job then return end
        local previous=self.partitions.local_game
        if previous and previous.coverage and previous.coverage.locations~="indexing" and partition.coverage and partition.coverage.locations=="indexing" then return true end
        self.partitions.local_game=partition; self.indexDirty=true
        if not partition.coverage or partition.coverage.locations~="indexing" then self:_refreshLocationBindings() end
        self:_queueIndex()
        local signature=Catalog.partitionSignature(partition)
        return function()
            local visible=self.catalog.sources and self.catalog.sources.local_game
            if not visible or visible.signature~=signature then return false end
            local public=self.catalogLanes and self.catalogLanes.public.ready
            local source=public and public._partitions and public._partitions.local_game
            if source and source.signature==signature and Catalog.sourceRecordCount(source)==Catalog.sourceRecordCount(partition) then
                partition.records=source.records;partition.recordSource=source.recordSource
                return {records=source.records,recordSource=source.recordSource}
            end
            return true
        end
    end
    local current=self.partitions.local_game
    local native=current and current.recordSource and current.recordSource.nativeLocations
    job=self.bridge:catalogJob(publish,native and native.ids,current and current.recordSource)
    self.nativeJob=job; self.nativePending=true
    self.scheduler:submit(job,function(partition,failure)
        if self.nativeJob~=job then return end
        self.nativePending=false
        if failure then
            self:_error("Local atlas",failure)
            if self.searchVisible or self.searchRequested or self.searchPending then self:runQuery() end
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

local function catalogInput(partitions,configuration,prior)
    local values,current={configuration},{}
    for _,partition in ipairs(partitions) do
        local entry=prior and prior[partition.sourceId]
        if not entry or entry.partition~=partition or entry.version~=partition.signature
            or entry.manifest~=partition.manifest or entry.coverage~=partition.coverage then
            entry={partition=partition,version=partition.signature,manifest=partition.manifest,coverage=partition.coverage,
                fingerprint=assert(Catalog.partitionSignature(partition))}
        end
        current[partition.sourceId]=entry
        values[#values+1]=partition.sourceId.."="..entry.fingerprint
    end
    return table.concat(values,"|"),current
end

function App:_setEntityInspector(entity,row,context,matchedBy,evidence)
    if not entity then self.inspector=nil;self.inspectorLocation=nil;return end
    self.inspector={kind="entity",entity=entity,matchedBy=copy(matchedBy or row and row.matchedBy),evidence=copy(Candidates.evidence(evidence or row and row.evidence))}
    row=row or directLocationRow(entity)
    self.inspector.locationsPrepared=row~=nil and not row.detailsPending
    self.inspector.visibilityBasis=row and row.visibilityBasis
    self.inspector.matchVisibilityBasis=row and row.matchVisibilityBasis
    self.inspector.visibilityWindow=copy(row and row.visibilityWindow)
    self.inspectorLocation={inspector=self.inspector,id=entity.id,row=row,context=context or {_catalog=Catalog.project(self.catalog)},
        scope=self.scope.id,maps=self.scope.maps,policy=self.catalogLanes and self.catalogLanes.policy}
end

function App:_inspectedDetails(id)
    local value=self.inspectorLocation
    if not value then return end
    if self.inspector~=value.inspector or self.scope.id~=value.scope or self.scope.maps~=value.maps or not self.running or self.erasingProfile or self.purgeFailed or self.profileChangeRequested
        or (self.catalogLanes and self.catalogLanes.policy)~=value.policy then self.inspectorLocation=nil;return end
    local row=value.row
    if value.id~=id or self.inspector.detailsPending then return end
    if value.context and value.context._pageFactory and Query.contains(value.context,id) then return value end
    if not row or self.inspector.detailsError then return end
    if row.point or Candidates.count(row.locationCandidates)>0 then return value end
end

function App:_publishCatalog(catalog)
    if catalog==self.catalog then return end
    self.catalog=catalog
    if self.inspector and self.inspector.kind=="entity" then
        local entity=Catalog.resolve(catalog,self.inspector.entity.id)
        self:_setEntityInspector(entity)
    end
    self.status=self.profileNeedsReview and "History recording is paused. Choose a separate Atlas profile after the world clock moved backwards."
        or self.nativePending and "Indexing active game metadata" or self.scope.warning or "Local atlas ready"
    if self.searchVisible or self.searchRequested or self.searchPending then self:runQuery() end
end

function App:_queueIndex(validatedSources)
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
        self.scheduler:cancel("search");self.scheduler:cancel("query-page");self.scheduler:cancel("selection-details");self.scheduler:cancel("selection-prepare")
        self.queryEpoch=(self.queryEpoch or 0)+1;self.searchPending=false
        self.selectedContexts={};self.selectedRows={}
        self.lastValidResults=nil; self.results={rows={},entityIds={},total=0,unknown=0,facets={}}
        local safe=lanes.private.ready or {signature="policy-pending:"..policy,idSource=RecordIds.array({}),entitiesById={},postings={},coverage={partial=true},sources={}}
        if safe==self.catalog then
            if self.searchVisible or self.searchRequested or self.searchPending then self:runQuery() end
        else self:_publishCatalog(safe) end
    end
    lanes.policy=policy; lanes.accessPolicy=accessPolicy
    if validatedSources then lanes.publicBlocked=false end
    local privateInputs,publicInputs={},{}
    for _,key in ipairs(keys(self.partitions)) do
        local partition=self.partitions[key]
        if key=="private" or key=="memory" then privateInputs[#privateInputs+1]=partition
        else publicInputs[#publicInputs+1]=partition end
    end
    if not lanes.publicBlocked then
        for _,key in ipairs(keys(self.packPartitions)) do publicInputs[#publicInputs+1]=self.boundPackPartitions and self.boundPackPartitions[key] or self.packPartitions[key] end
    end
    local private,public=lanes.private,lanes.public
    local privateInput,privateSignatures=catalogInput(privateInputs,configuration,private.inputSignatures)
    local publicInput,publicSignatures=catalogInput(publicInputs,configuration..":"..policy,public.inputSignatures)
    private.inputSignatures=privateSignatures;public.inputSignatures=publicSignatures
    local total=self.settings["storage.ramMiB"]*1048576
    local ready=private.ready
    local allowance=CatalogComposition.allowance(ready,total)
    if lanes.publicAllowance then allowance=math.min(allowance,lanes.publicAllowance) end
    local base=self.packPartitions.pz_base_42_21
    if ready and not lanes.publicBlocked and (not public.ready or Catalog.count(public.ready)==0)
        and base and (not self.sourceConfig.pz_base_42_21 or self.sourceConfig.pz_base_42_21.enabled~=false) then
        local prepared=BuiltinSnapshots.preparedCatalog(base,
            {metadataMiB=self.settings["storage.ramMiB"],textBytes=self.settings["search.maxFieldBytes"]})
        if prepared and prepared.resources.accountedBytes<=allowance then
            self.scheduler:cancel("catalog-public"); self.scheduler:cancel("catalog-compose")
            public={ready=prepared,input="prepared-seed:"..catalogInput({base},configuration..":"..policy)}
            lanes.public=public; lanes.composeBusy=false; lanes.published=nil
        end
    end
    local pair=ready and (ready.indexSignature or ready.signature).."|"..(public.ready and (public.ready.indexSignature or public.ready.signature) or "none")..":"..tostring(lanes.budgetLimited)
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
    if public.busy and public.buildInput~=publicInput then
        self.scheduler:cancel("catalog-public")
        public.busy=false; public.buildInput=nil;public.job=nil
    end
    if ready and not public.busy and not lanes.publicBlocked and allowance>=8192
        and public.input~=publicInput and public.failedInput~=publicInput then
        public.busy=true; public.buildInput=publicInput
        local job=Catalog.buildJob(publicInputs,public.ready,{metadataMiB=self.settings["storage.ramMiB"],
            textBytes=self.settings["search.maxFieldBytes"],byteAllowance=allowance,progressive=true})
        job.key="catalog-public"; job.priority=5
        public.job=job
        self.scheduler:submit(job,function(catalog,failure)
            if self.catalogLanes~=lanes or lanes.public~=public or lanes.policy~=policy or public.job~=job then return end
            public.busy=false; public.buildInput=nil;public.job=nil
            if failure then public.failedInput=publicInput; self:_error("Public index",failure)
            else public.ready=catalog; public.input=publicInput end
            self.indexDirty=true; self:_queueIndex(); self:publish()
        end,function(catalog)
            if not catalog or self.catalogLanes~=lanes or lanes.public~=public or lanes.policy~=policy or public.job~=job then return end
            public.ready=catalog;public.input=publicInput
            self.indexDirty=true;self:_queueIndex();self:publish()
        end)
    elseif ready and allowance<8192 then lanes.budgetLimited=true end
    self.indexBusy=private.busy or public.busy or lanes.composeBusy or false
end

function App:_queryScope(value,ast,reviewMap)
    if value~=nil and (not Json.isDataTable(value) or Json.isArray(value)) then return nil,"Invalid search scope" end
    local scope=copy(value or {kind=self.settings["search.scope"] or "entity"})
    if scope.kind==nil then scope.kind="entity" end
    if not ({entity=true,container=true,room=true,building=true,area=true,route=true})[scope.kind] then return nil,"Invalid search scope" end
    if scope.floor~=nil and (type(scope.floor)~="number" or scope.floor%1~=0 or scope.floor < -32 or scope.floor>64) then return nil,"Choose a floor from -32 to 64" end
    if scope.kind=="area" or queryUsesArea(ast) or scope.area~=nil then
        if scope.area~=nil and (not Json.isDataTable(scope.area) or Json.isArray(scope.area)) then return nil,"Invalid nearby area" end
        local area=scope.area or {}
        local live=self.telemetry and self.telemetry.position
        if not live then live=(self.bridge:telemetry() or {}).position end
        local center=area.center
        if center==nil then center=live end
        if not Json.isDataTable(center) or Json.isArray(center) then return nil,"Choose a nearby area center or wait for the current position" end
        center=copy(center)
        if center.z==nil then center.z=scope.floor;if center.z==nil and live then center.z=live.z end end
        for _,key in ipairs({"x","y"}) do
            local number=center[key]
            if type(number)~="number" or number~=number or math.abs(number)>10000000 then return nil,"Nearby center requires finite world-tile coordinates" end
        end
        if type(center.z)~="number" or center.z%1~=0 or center.z < -32 or center.z>64 then return nil,"Nearby center requires a floor from -32 to 64" end
        if center.mapId and center.mapId~=self.scope.maps and not reviewMap then return nil,"Nearby center belongs to another map. Review the saved search before reusing its coordinates." end
        center.mapId=self.scope.maps
        local radius=area.radius==nil and 100 or area.radius
        if type(radius)~="number" or radius~=radius or radius<0 or radius>100000 then return nil,"Nearby radius must be from 0 to 100000 tiles" end
        if scope.floor~=nil and scope.floor~=center.z then return nil,"Nearby center and scope must use the same floor" end
        if area.id~=nil and not waypointText(area.id,256,true) or area.name~=nil and not waypointText(area.name,256,true) then return nil,"Invalid nearby area label or identity" end
        scope.floor=center.z
        scope.area={center={x=center.x,y=center.y,z=center.z,mapId=center.mapId},radius=radius,id=area.id,name=area.name}
    end
    return scope
end

function App:_queryApplicability()
    local sources={}
    for _,source in ipairs(self.sources or {}) do
        local config=self.sourceConfig[source.id] or {}
        local effective=SourcePolicy.effective(config,self.settings["providers.precedence"])
        local manifest=source.manifest or {}
        local enabled=source.enabled==true
        if config.enabled~=nil then enabled=config.enabled==true and (source.localData==true or self.settings["providers.enabled"]==true) end
        if enabled then
            sources[source.id]={enabled=true,accessStatus=source.accessStatus,
                domains=effective and effective.config.domains,regions=effective and effective.config.regions,
                fieldPrecedence=effective and effective.fieldPrecedence,compatibility=copy(manifest.compatibility),
                availableDomains=copy(source.availableDomains),knownRegions=copy(source.knownRegions)}
        end
    end
    return {schema=1,world=self.scope.world,generation=self.scope.generation,profile=self.scope.id,
        maps=self.scope.maps,mods=self.scope.mods,rules=self.scope.rules,build=self.bridge.build,
        sourcePolicy={enabled=self.settings["providers.enabled"],precedence=self.settings["providers.precedence"],sources=sources}}
end

function App:loadSavedQuery(id)
    if self.erasingProfile or self.purgeFailed then return false,"Private profile erasure must finish before loading a saved search" end
    local saved
    for _,row in ipairs(self.searches) do if row.id==id then saved=row;break end end
    if not saved then return false,"Saved search is unavailable" end
    local ast,error
    if saved.ast~=nil then
        local text; text,error=Query.format(saved.ast)
        if text then ast=copy(saved.ast) end
    else ast,error=Query.parse(saved.text or "") end
    if not ast then return false,error end
    local current=self:_queryApplicability()
    local warnings={}
    local previous=saved.applicability
    if type(previous)~="table" or previous.schema~=1 then
        warnings[#warnings+1]="This older saved search has no applicability context. Review its expression, map and scope before reuse."
    else
        for _,field in ipairs({"world","generation","profile","maps","mods","rules","build","sourcePolicy"}) do
            if not samePlanValue(previous[field],current[field]) then warnings[#warnings+1]="Saved search "..field.." applicability changed. Results use the current context." end
        end
    end
    local scope,scopeError=self:_queryScope(saved.scope,ast,true)
    if not scope then return false,scopeError end
    local oldCenter=saved.scope and saved.scope.area and saved.scope.area.center
    if oldCenter and oldCenter.mapId~=self.scope.maps then warnings[#warnings+1]="Review the nearby coordinates in the current map before confirming reuse." end
    if scope.area and not (saved.scope and saved.scope.area and saved.scope.area.center) then warnings[#warnings+1]="This saved nearby search had no center. The preview uses your current position." end
    if #warnings==0 then self.savedQueryPreview=nil;self._savedQueryStaging=nil;return self:runQuery(Query.format(ast),scope,ast) end
    self._savedQueryStaging={id=id,saved=saved,ast=ast,scope=scope,applicability=current}
    self.savedQueryPreview={id=id,name=saved.name,text=Query.format(ast),scope=copy(scope),originalScope=copy(saved.scope),
        warnings=warnings,requiresConfirmation=true,previousApplicability=copy(previous),currentApplicability=copy(current)}
    self:publish();return true
end

function App:runQuery(text,scope,preservedAst)
    self.queryEpoch=(self.queryEpoch or 0)+1
    local epoch=self.queryEpoch
    self.scheduler:cancel("search");self.scheduler:cancel("query-page")
    self.searchPending=false
    if self.lastValidResults then self.results=self.lastValidResults
    elseif self.results.pending then self.results={rows={},entityIds={},total=0,unknown=0,facets={}} end
    if text~=nil then self.queryText=text;self.searchRequested=true end
    local ast,error
    if preservedAst then
        local formatted;formatted,error=Query.format(preservedAst)
        if formatted then ast=copy(preservedAst);self.queryText=formatted end
    else ast,error=Query.parse(self.queryText) end
    if not ast then self.queryError=error; self.results=self.lastValidResults or self.results; self:publish(); return false,error end
    if not self.settings["search.regex"] and queryUsesRegex(ast) then
        self.queryError="Regular expression search is disabled in Atlas settings"; self:publish(); return false,self.queryError
    end
    local requestedScope=scope
    if requestedScope==nil then requestedScope=self.queryScope end
    local normalized,scopeError=self:_queryScope(requestedScope,ast)
    if not normalized then self.queryError=scopeError;self:publish();return false,scopeError end
    self.queryScope=normalized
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
    local queryMode=self.mode
    local limits={candidateKinds=queryMode=="Memory" and memoryKinds or nil,signature=tostring(self.revision)..":"..tostring(self.calculation and self.calculation.signature),
        maxResults=self.settings["search.pageSize"] or 100,deferDetails=true,basicRows=true,maxMatches=math.max(100000,Catalog.count(self.catalog)),regex={maxPattern=self.settings["search.maxRegexBytes"]},
        maxFieldBytes=self.settings["search.maxFieldBytes"],fuzzy=self.settings["search.fuzzy"],aliases=self.settings["search.aliases"],
        includeEntity=function(entity)
            if queryMode=="Memory" and not memoryKinds[entity.kind] then return false end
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
            if self.nativePending then result.partial=true; result.countExact=false; result.reasons=result.reasons or {}; result.reasons[#result.reasons+1]="Native game metadata is still indexing" end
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
    self:publish()
    return true
end

function App:_selectionDetailsCurrent(context)
    return context and self.running and self.scope.id==context.scope and self.selectionEpoch==context.epoch
        and not self.erasingProfile and not self.purgeFailed and not self.profileChangeRequested
        and (self.catalogLanes and self.catalogLanes.policy)==context.policy
        and (not context.result or self.results==context.result)
        and (not context.maps or self.scope.maps==context.maps)
        and (not context.inspector or self.inspector==context.inspector)
        and (not context.visibilityKey or context.visibilityKey==self:_detailVisibilityKey())
        and (not context.queryEpoch or context.queryEpoch==self.queryEpoch)
end

function App:_clearPreparedDetails()
    for id,value in pairs(self._preparedRows or {}) do
        if self.selectedRows and self.selectedRows[id]==value.row then
            self.selectedRows[id]=nil
        end
    end
    self._preparedRows={};self._preparedOrder={}
end

function App:_checkSelectionDetails()
    self:_inspectedDetails()
    if self._inspectorDetailRequest and not self:_selectionDetailsCurrent(self._inspectorDetailRequest) then
        self.scheduler:cancel("selection-details");self._inspectorDetailRequest=nil
        self.inspectEpoch=(self.inspectEpoch or 0)+1
        if self.inspector and self.inspector.detailsPending then
            self.inspector.detailsPending=nil;self.inspector.detailsError="The settings, selection or source context changed. Inspect this result again."
        end
    end
    if self.selectionDetailContext and not self:_selectionDetailsCurrent(self.selectionDetailContext)
        or self._preparedContext and not self:_selectionDetailsCurrent(self._preparedContext) then
        self.scheduler:cancel("selection-details");self.scheduler:cancel("selection-prepare");self:_clearPreparedDetails();self.selectionDetailContext=nil;self._preparedContext=nil
        if self.selectionDetails then
            self.selectionDetails.status="error";self.selectionDetails.error="The selection, world, query or source policy changed. Prepare these locations again."
            self.selectionDetails.rows={};self.selectionDetails.preparedCount=0
        end
    end
end

function App:_rememberPreparedDetails(values,scope,epoch,policy,order)
    self.selectedRows=self.selectedRows or {};self._preparedRows=self._preparedRows or {};self._preparedOrder=self._preparedOrder or {}
    self._preparedContext={scope=scope,epoch=epoch,policy=policy,maps=self.scope.maps,visibilityKey=self:_detailVisibilityKey()}
    local kept={}
    for _,id in ipairs(self._preparedOrder) do
        local value=self._preparedRows[id]
        if value and (self:_selectedContext(id)==value.context or value.context==Query.context(self.results) or value.inspector and value.inspector==self.inspector) then
            kept[#kept+1]=id
        else
            self._preparedRows[id]=nil
            if value and self.selectedRows[id]==value.row then self.selectedRows[id]=nil end
        end
    end
    self._preparedOrder=kept
    for _,id in ipairs(order or keys(values)) do
        local value=values[id]
        if value and not incompleteEmptyLocations(value.row) then
            if value.inspector then self._preparedContext.inspector=value.inspector
            elseif not self:selectionContains(id) then self._preparedContext.result=self.results end
            if not self._preparedRows[id] then self._preparedOrder[#self._preparedOrder+1]=id end
            self._preparedRows[id]=value
            if self:_selectedContext(id)==value.context then self.selectedRows[id]=value.row end
        end
    end
    while #self._preparedOrder>300 do
        local id=table.remove(self._preparedOrder,1)
        local value=self._preparedRows[id];self._preparedRows[id]=nil
        if self.selectedRows[id]==value.row then
            self.selectedRows[id]=nil
        end
    end
end

function App:ensureSelectionDetails(ids,completed,jobKey)
    local groups,order,found={},{},{}
    local inspector,inspectorMap
    for _,id in ipairs(ids or self:_selectionPreview()) do
        local context=self:_selectedContext(id)
        if not context and self.results._pageFactory and Query.contains(self.results,id) then context=Query.context(self.results) end
        local prepared=self._preparedRows and self._preparedRows[id]
        local row
        if context and context._policy and context._policy~=(self.catalogLanes and self.catalogLanes.policy) then
            if completed then completed(false,"The selected source policy changed. Select a current source before preparing locations.") end
            return "error"
        end
        if context and context._direct then row=context._directRow
        else row=context and (self.selectedRows and self.selectedRows[id] or prepared and prepared.context==context and prepared.row) end
        local rowInspector
        if not row and context==Query.context(self.results) then row=self.resultRowsById and self.resultRowsById[id] end
        if row and row.detailsPending then row=nil end
        if context and context.pending then
            if completed then completed(false,"Wait for the matching snapshot before preparing locations") end
            return "error"
        end
        if not context then
            local inspected=self:_inspectedDetails(id)
            if inspected then context=inspected.context;row=inspected.row;inspector=inspected.inspector;inspectorMap=inspected.maps;rowInspector=inspector end
        end
        if not context and self:selectionContains(id) then
            local entity=self:_selectedEntity(id)
            local p=entityPoint(entity)
            if p then
                context={_catalog=Catalog.project(self.catalog)}
                row={id=id,entity=entity,name=entity.name,kind=entity.kind,point=p,locationCount=1,locationCandidates={},locationsComplete=true,requiresLocationChoice=false,matchedBy={}}
            end
        end
        if row then found[id]={row=row,context=context,entity=selectable(self,id,context and context._catalog,{[id]=row}),inspector=rowInspector}
        elseif context and context._pageFactory then
            if not groups[context] then groups[context]={};order[#order+1]=context end
            groups[context][#groups[context]+1]=id
        end
    end
    local scope=self.scope.id
    local selectionEpoch=self.selectionEpoch
    local policy=self.catalogLanes and self.catalogLanes.policy
    local visibilityRequest=self:_detailVisibilityRequest()
    local visibilityKey=visibilityRequest.key
    if #order==0 then if completed then completed(true,nil,found) end;return "ready" end
    local job=Scheduler.job(jobKey or "selection-details",1,tostring(self.selectionEpoch),function(pulse,currentBudget)
        for _,context in ipairs(order) do
            local selected=groups[context]
            for first=1,#selected,100 do
                local batch={}
                for index=first,math.min(first+99,#selected) do batch[#batch+1]=selected[index] end
                local child=context._pageFactory(nil,batch,false,visibilityRequest)
                while true do
                    local state=child.step(64,currentBudget())
                    if state.error then JobBoundary.fail(state.error) end
                    if state.done then
                        if state.result.selectionComplete==false then
                            JobBoundary.fail("Location preparation reached its query limits. Prepare fewer selected results or inspect them individually.")
                        end
                        for _,row in ipairs(state.result.rows) do
                            if row.visibilityWindow then row.visibilityWindow.finishedSessionMs=self.bridge:clock().sessionMs end
                            found[row.id]={row=row,context=context,entity=selectable(self,row.id,context._catalog,{[row.id]=row})};pulse()
                        end
                        break
                    end
                    pulse()
                end
            end
        end
        return found
    end)
    self.scheduler:submit(job,function(values,failure)
        if not self.running or self.scope.id~=scope or self.selectionEpoch~=selectionEpoch
            or inspector and (self.inspector~=inspector or self.scope.maps~=inspectorMap)
            or self.erasingProfile or self.purgeFailed or self.profileChangeRequested or (self.catalogLanes and self.catalogLanes.policy)~=policy or self:_detailVisibilityKey()~=visibilityKey then
            if completed then completed(false,"The world or source policy changed while reading the selection") end
            return
        end
        if failure then if completed then completed(false,failure) end;return end
        self:_rememberPreparedDetails(values,scope,selectionEpoch,policy,ids or self:_selectionPreview())
        if completed then completed(true,nil,values) end
        self:publish()
    end)
    return "pending"
end

function App:prepareSelectionDetails(action)
    self:_checkSelectionDetails();self.scheduler:cancel("selection-prepare")
    local ids,seen={},{}
    local failure
    local inspector
    local usesResults=false
    if type(action.requestId)~="string" and type(action.requestId)~="number" or #tostring(action.requestId)>128
        or type(action.requestId)=="number" and (action.requestId~=action.requestId or math.abs(action.requestId)==math.huge)
        or type(action.requestId)=="string" and action.requestId:find("[%z\1-\31]") then failure="Choose a bounded detail request identifier" end
    if not Json.isDataTable(action.ids) or action.ids==Json.null then failure="Choose an explicit selection batch of at most 100 IDs"
    else
        local count=0
        for key in pairs(action.ids) do if type(key)~="number" or key%1~=0 or key<1 or key>100 then failure="Choose at most 100 IDs per location batch" end;count=count+1 end
        if count~=#action.ids or count==0 or count>100 then failure="Choose from 1 to 100 IDs per location batch" end
        if not failure then
            for _,id in ipairs(action.ids) do
                local inspected=self:_inspectedDetails(id)
                if type(id)~="string" or seen[id] or not self:selectionContains(id) and not Query.contains(self.results,id) and not inspected then
                    failure="Choose distinct IDs from the retained selection or matching results";break
                end
                if not self:selectionContains(id) then
                    if Query.contains(self.results,id) then usesResults=true else inspector=inspected.inspector end
                end
                seen[id]=true;ids[#ids+1]=id
            end
        end
    end
    if self.pendingSelection or self.searchPending and usesResults then failure="Wait for the selection snapshot before preparing locations" end
    if failure then
        self.selectionDetails={requestId=action.requestId,status="error",ids=ids,rows={},error=failure,preparedCount=0,limit=100,total=selectionRefs(self).count}
        self:publish();return false,failure
    end
    local context=self.selectionDetailContext
    if not self:_selectionDetailsCurrent(context) or usesResults and context.result~=self.results or inspector and context.inspector~=inspector then
        self:_clearPreparedDetails();self.selectionDetailSequence=(self.selectionDetailSequence or 0)+1
        context={scope=self.scope.id,epoch=self.selectionEpoch,policy=self.catalogLanes and self.catalogLanes.policy,
            result=usesResults and self.results or nil,inspector=inspector,maps=self.scope.maps,visibilityKey=self:_detailVisibilityKey(),token=self.scope.id..":selection-details:"..self.selectionDetailSequence}
        self.selectionDetailContext=context
    end
    local state={requestId=action.requestId,contextToken=context.token,status="pending",ids=ids,rows={},preparedCount=0,limit=100,total=selectionRefs(self).count}
    self.selectionDetails=state
    self:ensureSelectionDetails(ids,function(ok,error,found)
        if self.selectionDetails~=state then return end
        if not self:_selectionDetailsCurrent(context) then self:_checkSelectionDetails();return end
        if not ok then state.status="error";state.error=error;self:publish();return end
        self:_rememberPreparedDetails(found,context.scope,context.epoch,context.policy,ids)
        local rows={}
        for _,id in ipairs(ids) do
            if not found[id] then state.status="error";state.error="A requested entity has no retained location details";state.rows={};self:publish();return end
            local row=found[id].row
            if incompleteEmptyLocations(row) then
                state.status="error";state.error="Some selected results have incomplete location coverage. Prepare fewer selected results or inspect them individually."
                state.rows={};self:publish();return
            end
            rows[#rows+1]=row
        end
        state.status="ready";state.rows=rows;state.preparedCount=#rows;self:publish()
    end,"selection-prepare")
    self:publish();return true
end

function App:queryPage(page)
    local snapshot=self.results
    if self.searchPending then return false,"Wait for matching results before changing pages" end
    if type(page)~="number" or page%1~=0 or page<1 or page>(snapshot.pageCount or math.max(1,math.ceil((snapshot.total or 0)/(snapshot.pageSize or 100)))) then
        return false,"Choose an available results page"
    end
    if type(snapshot._pageFactory)~="function" then return false,"The query snapshot has no page reader" end
    local epoch=self.queryEpoch
    snapshot.pagePending=true;snapshot.page=page
    local job=snapshot._pageFactory(page,nil,true)
    self.scheduler:submit(job,function(details,failure)
        if self.queryEpoch~=epoch or self.results~=snapshot then return end
        snapshot.pagePending=false
        if failure then self:_error("Results page",failure)
        else
            snapshot.rows=details.rows;snapshot.page=details.page;snapshot.pageCount=details.pageCount
            snapshot.detailsPartial=details.partial;snapshot.detailsReasons=details.reasons
            self.resultRowsById={}
            for _,row in ipairs(details.rows) do self.resultRowsById[row.id]=row end
        end
        self:publish()
    end)
    self:publish()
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
        local enabled,embedded,policyManifests={},{},{}
        for _,manifest in ipairs(discovery.manifests) do policyManifests[#policyManifests+1]=manifest end
        for id,partition in pairs(self.packCache) do
            if discovery.quarantined[id] and partition.manifest then policyManifests[#policyManifests+1]=partition.manifest end
        end
        for _,manifest in ipairs(policyManifests) do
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
            source.retentionRevoked=discovery.revoked[source.id]~=nil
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
            self.packPartitions={}; self.packRoads={}
            local previousCache=self.packCache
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
            for i,source in ipairs(self.sources) do
                local refreshed=byId[source.id]
                if refreshed then
                    if refreshed.retainedSnapshot then
                        local row={}; for key,value in pairs(refreshed) do row[key]=value end
                        row.rejectedSource=source; row.reason=source.reason or refreshed.reason; row.name=source.name
                        if hidden[source.id] then row.retainedSnapshot.contributionState="inspection"; row.retainedSnapshot.reason="The current stale-data policy hides this snapshot." end
                        self.sources[i]=row
                    else self.sources[i]=refreshed; byId[source.id]=nil end
                end
            end
            for _,source in pairs(byId) do if not source.retainedSnapshot then self.sources[#self.sources+1]=source end end
            self.lastPackCheck=self.bridge:clock().wallMs or 0
            self:_savePublicPacks(refresh.cacheChanges,previousCache)
            self:_refreshLocationBindings()
            self:_mergeRoads()
            self.indexDirty=true; self:_queueIndex(true); self:publish()
        end)
    end)
end

function App:_savePublicPacks(changes,previousCache)
    if not self.publicStore then return end
    local retained,checks={},{}
    local changed=changes==nil or self.publicPackSnapshotRequired==true
    for id,partition in pairs(self.packCache) do
        if retainedPublicPack(partition) then
            retained[id]=partition; checks[id]=self.packChecks[id]
            if changes and changes[id] then changed=true end
        end
    end
    if changes then
        for id in pairs(changes) do
            if retainedPublicPack(previousCache and previousCache[id]) then changed=true end
        end
    end
    if changed then
        local accepted=self:_save("public_packs",{schema=1,cache=retained,checks=checks},self.publicStore)
        if accepted then self.publicPackSnapshotRequired=nil end
    end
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
    self.roadLoadEpoch=(self.roadLoadEpoch or 0)+1
    local request=self.roadLoadEpoch
    self.scheduler:submit(self.bridge:mapJob(mapUI),function(result,error)
        if request~=self.roadLoadEpoch then return end
        self.roadLoadPending=false
        self.lastRoadCheck=self.bridge:clock().sessionMs
        if error then self:_error("Road metadata",error); self:_failGraphRequests(error); return end
        self.roadCoverage=result.coverage
        self.nativeRoadSourceState=result.sourceState
        self.nativeRoadGeometrySignature=result.geometrySignature or result.signature
        self.nativeRoadIdentity=result.nativeIdentity
        local signature=result.signature or self.scope.maps..":"..tostring(self.bridge.mapRevision)
        if result.nativeInputSignature then signature=signature.."|input:"..result.nativeInputSignature end
        if signature==self.nativeRoadSignature then self:buildGraph(); self:publish(); return end
        local requests={}
        for _,pending in pairs(self.routeRequests or {}) do
            if self:_routeRequestCurrent(pending) then requests[#requests+1]=pending end
        end
        self.roadRequest=(self.roadRequest or 0)+1
        self.nativeRoads=result.roads; self.nativeRoadSignature=signature; self.nativeRoadRevision=result.revision
        local records={}
        local recordSource=result.recordSource and Catalog.recordSource(result.recordSource)
        if not recordSource then
            for _,road in ipairs(self.nativeRoads) do
                records[#records+1]={id=road.id,kind="road",name=road.name,properties={category="road",width=road.width},
                    claims={{id="street:"..road.id,sourceId="local_streets",lineageId=self.scope.maps,
                        evidence="placement",applicability="matched",certainty="native_road_metadata"}}}
            end
        end
        self.partitions.streets={sourceId="local_streets",signature=signature,
            manifest={providerId="local_streets",lineageId=self.scope.maps,sourceClass="local",enabled=true},
            records=records,recordSource=recordSource,relations={},coverage=result.coverage}
        self.indexDirty=true; self:_queueIndex(); self:_mergeRoads()
        for _,pending in ipairs(requests) do
            if self.routeRequests[pending.key]==pending then
                local replacement={}
                for key,value in pairs(pending) do replacement[key]=value end
                replacement.roadRequest=self.roadRequest; replacement.roadLoadEpoch=self.roadLoadEpoch
                replacement.roadInputs=self.roadInputs; replacement.sourceRoads=roadInput(self,"")
                replacement.waitingNativeRoads=nil; replacement.graphMembershipChecked=nil; replacement.phase="graph"
                self.routeRequests[pending.key]=replacement; self.scheduler:cancel(pending.key)
                self:calculate(replacement.scope,replacement.preview,replacement.candidate,replacement)
            end
        end
        self:publish()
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
    local cellSize,explorationBasis=self.bridge:explorationGrid()
    local input=assert(Json.encode({geometry=options.inputSignature,reveal=self.settings["map.reveal"],inferCrossings=options.inferCrossings,maxSegments=options.maxSegments,
        explorationBasis=explorationBasis,explorationCellSize=cellSize}))
    if self.graphBuild and self.graphBuild.input==input then
        if priority then self.graphBuild.requested=true; self.scheduler:prioritize("route-graph",priority) end
        return
    end
    local source=self.roads
    local build={input=input,geometry=self.roadGeometrySignature,reveal=self.settings["map.reveal"],requested=priority~=nil,
        scope=self.scope,scopeId=self.scope.id,maps=self.scope.maps,explorationBasis=explorationBasis,cellSize=cellSize}
    self.graphBuild=build
    local job=Scheduler.job("route-graph",priority or 30,input,function(pulse,currentBudget)
        local roads,ids={},{}
        local unchanged=Routing.canReuseGraph(self.graph) and self.graphInput==input and self.graphRoadIds~=nil
        if unchanged and build.reveal=="full" and self.graphSource==source then return {graph=self.graph,ids=self.graphRoadIds,unchanged=true} end
        local hash1,hash2=7,17
        local function feed(text)
            for i=1,#text do
                local byte=text:byte(i)
                hash1=(hash1*65599+byte)%2147483647; hash2=(hash2*131071+byte)%2147483629
                if i%128==0 then pulse() end
            end
        end
        feed("app-immutable-roads-v1:"..input)
        for _,road in ipairs(source) do
            local visible=true
            if build.reveal~="full" then
                visible=Exploration.known(road.points,cellSize,self.bridge,pulse)
            end
            if visible then
                roads[#roads+1]=road; ids[#ids+1]=road.id
                local id,failure=Text.toBytes(tostring(road.id),262144,pulse)
                if not id then JobBoundary.fail(failure) end
                feed(type(road.id)..":"..#id..":"..id..";")
                if not self.graphRoadIds or self.graphRoadIds[#ids]~=road.id then unchanged=false end
            end
            pulse()
        end
        if unchanged and #ids==#self.graphRoadIds then return {graph=self.graph,ids=ids,unchanged=true} end
        options.contentSignature=string.format("immutable-roads-%08x%08x",hash1,hash2)
        local nested=Routing.graphJob(roads,options)
        while true do
            local state=nested.step(1,currentBudget())
            if state.done then
                if state.error then JobBoundary.fail(state.error) end
                return {graph=state.result,ids=ids}
            end
            pulse()
        end
    end)
    self.scheduler:submit(job,function(result,error)
        local currentCellSize,currentBasis=self.bridge:explorationGrid()
        if self.graphBuild~=build then
            if result and result.graph~=self.graph then Routing.releaseGraph(result.graph) end
            return
        end
        if self.scope~=build.scope or self.scope.id~=build.scopeId or self.scope.maps~=build.maps
            or not self.running or self.erasingProfile or self.purgeFailed or self.profileChangeRequested
            or self.settings["map.reveal"]~=build.reveal or currentBasis~=build.explorationBasis or currentCellSize~=build.cellSize then
            if result and result.graph~=self.graph then Routing.releaseGraph(result.graph) end
            self.graphBuild=nil;self:_failGraphRequests("Map exploration context changed. Recalculate the route.")
            return
        end
        self.graphBuild=nil
        if error then self:_error("Road graph",error); self:_failGraphRequests(error); return end
        if self.graph and self.graph~=result.graph then Routing.releaseGraph(self.graph) end
        self.graph=result.graph; self.graphGeometry=build.geometry; self.graphReveal=build.reveal
        self.graph.coverage.explorationBasis=build.reveal=="full" and "full_atlas" or build.explorationBasis
        self.graphInput=build.input; self.graphRoadIds=result.ids; self.graphSource=source
        local requested=self:_resumeGraphRequests(true)
        if not result.unchanged and not requested and not build.requested and self.plan then self:calculate(self.execution and {kind="remaining"} or nil,false) end
        self:publish()
    end)
end

function App:_resumeGraphRequests(membershipChecked)
    local requested=false
    for _,key in ipairs({"route-calculate","route-preview"}) do
        local request=self.routeRequests and self.routeRequests[key]
        if request and request.phase=="graph" then
            requested=true
            if membershipChecked then request.graphMembershipChecked=true end
            self:calculate(request.scope,request.preview,request.candidate,request)
        end
    end
    return requested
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

function App:_validateVehicle(plan)
    local profile=plan and plan.vehicleProfile or {}
    local mode=profile.preference
    if mode~=nil and mode~="current" and mode~="manual" and mode~="walking" then return false,"Choose the current vehicle, a manual profile, or walking" end
    if mode=="manual" or mode==nil and not preference(self,"vehicle.autoDetect",plan) then
        local id=profile.manualProfile or preference(self,"vehicle.manualProfile",plan)
        if type(id)~="string" or id=="" or #id>256 or not self.bridge.vehicleProfile or not self.bridge:vehicleProfile(id) then
            return false,"Choose an available vehicle script ID for manual planning"
        end
    end
    return true
end

function App:context(plan,currentTelemetry,execution)
    local telemetry=currentTelemetry or self.telemetry or self.bridge:telemetry() or {}
    local mode=(plan or self.plan or {}).vehicleProfile or {}
    local vehicle=telemetry.vehicle
    if mode.preference=="walking" then vehicle=nil
    elseif mode.preference=="manual" or mode.preference~="current" and not preference(self,"vehicle.autoDetect",plan) then
        vehicle=self.bridge.vehicleProfile and self.bridge:vehicleProfile(mode.manualProfile or preference(self,"vehicle.manualProfile",plan))
    end
    if vehicle and preference(self,"vehicle.trailer",plan)~="detect" then
        vehicle=copy(vehicle); vehicle.towing=preference(self,"vehicle.trailer",plan)=="manual"
        vehicle.trailerProvenance="manual_planning_assumption"
    end
    if execution==nil then execution=Navigation.compatible(self.execution,plan or self.plan,self.scope) and self.execution or false end
    local context={position=telemetry.position,currentPosition=telemetry.position,scopeId=self.scope.id,
        execution=execution or nil,vehicle=vehicle,materialSignature=self.scope.rules,
        restrictions={}}
    if not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed and self.travel and self.graph and self.settings["privacy.learning"] then
        local planningTelemetry=telemetry
        if vehicle~=telemetry.vehicle then planningTelemetry=copy(telemetry); planningTelemetry.vehicle=vehicle end
        local learned=self.travel:routeContext(self.graph,planningTelemetry,{scopeId=self.scope.id,rulesSignature=self.scope.rules,
            mapSignature=self.scope.maps,learnTime=preference(self,"vehicle.learnTime",plan),learnFuel=preference(self,"vehicle.learnFuel",plan)})
        context.edgeCosts=learned.edgeCosts; context.travelModel=learned.travelModel; context.fuelModel=learned.fuelModel
        context.modelCoverage=learned.coverage; context.modelSignature=learned.signature
    end
    if vehicle and telemetry.cruiseTilesPerSecond then context.cruiseTilesPerSecond=telemetry.cruiseTilesPerSecond end
    local manual=preference(self,"vehicle.cruiseSpeed",plan) or 0
    local scale=self.motionScale
    if manual>0 and vehicle then
        context.cruiseTilesPerSecond=scale and telemetry.vehicle and scale.vehicleDefinition==telemetry.vehicle.definition and manual*scale.tilesPerSecondPerKmH or nil
    end
    if execution and execution==self.execution and execution.match and self.calculation then
        local match=execution.match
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
        if self.risk and (riskOptions.observedRisk or riskOptions.staticRisk or riskOptions.unknownPerTile~=nil) then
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
    local encoded=Json.encode({scope={id=self.scope.id,maps=self.scope.maps,rules=self.scope.rules},floor=telemetry.position and telemetry.position.z,
        settings=routeRequestSettings(self,plan),vehicleProfile=plan and plan.vehicleProfile,
        roads=not vehicleOnly and roadInput(self,"") or nil,roadRequest=not vehicleOnly and self.roadRequest or nil,
        roadInputs=not vehicleOnly and self.roadInputs or nil,
        restrictions=context.restrictions,turns=context.turnRestrictions,material=context.materialSignature,
        vehicle={id=vehicle.id,definition=vehicle.definition,minWidth=vehicle.minWidth,maxMass=vehicle.maxMass,
            height=vehicle.height,mass=vehicle.mass,towing=vehicle.towing,towed=vehicle.towed,parts=not vehicleOnly and vehicle.parts or nil},
        model=not vehicleOnly and context.modelSignature or nil,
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
        and (self.plan and self.plan.id)==request.planId and (self.plan and self.plan.revision)==request.revision
        and (not request.candidate or request.candidate.id==request.candidateId and request.candidate.revision==request.candidateRevision)
        and request.settings==routeRequestSettings(self)
        and (not request.graph or self.graph~=request.graph or self.graph.signature==request.graphSignature)
        and (not request.waitingNativeRoads or request.roadLoadEpoch==self.roadLoadEpoch)
        and request.roadRequest==self.roadRequest and (request.waitingNativeRoads or request.roadInputs==self.roadInputs)
        and request.sourceRoads==roadInput(self,"")
        and request.world==self.scope.id and request.maps==self.scope.maps and request.rules==self.scope.rules
        and request.vehicle==self:_routingSignature(nil,request.candidate or self.plan,true)
end

function App:_discardRouteRequest(request)
    if not self.routeRequests or self.routeRequests[request.key]~=request then return end
    self.routeRequests[request.key]=nil
    local departure=request.departure
    if departure and self.calculation and self.calculation.departure and self.calculation.departure.id==departure.id then self.calculation.departure=nil end
    if departure and self.inspector and self.inspector.departureId==departure.id then self.inspector=nil end
    request.departure=nil; request.departureReceipt=nil; request.startTrip=nil; request.tripAction=nil
    if request.tripId and self.pendingTrip==request.tripId then self.pendingTrip=nil end
    if request.previewId and self.preview and self.preview.id==request.previewId then
        self.preview.status="stale"; self.preview.conflicts={{message="Route inputs changed. Recalculate this preview."}}
        if self.preview.calculation then self.preview.calculation.departure=nil end
    end
    self:_releaseGraphPriority()
end

function App:_departureContext(plan,request)
    local telemetry=self.bridge:telemetry() or {}
    local context=self:context(plan,telemetry,request and request.details and (request.details.execution or false))
    context.departureSignature=self:_routingSignature(telemetry,plan)
    return context
end

function App:_departureRequest(id)
    for _,key in ipairs({"route-calculate","route-preview"}) do
        local request=self.routeRequests and self.routeRequests[key]
        if request and request.phase=="departure" and request.departure and request.departure.id==id then return request end
    end
end

function App:_departureCurrent(request)
    local plan=request.candidate or self.plan
    return self:_routeRequestCurrent(request) and request.graph==self.graph
        and (not request.previewId or self.preview and self.preview.id==request.previewId)
        and Routing.departureCurrent(self.graph,plan,self:_departureContext(plan,request),request.departure)
end

function App:_departureView(request)
    if not request or request.phase~="departure" or not request.departure then return end
    local result=copy(request.departure)
    result.previewId=request.previewId
    local start=request.startTrip or request.tripAction
    result.continuation=start and (start.type=="resumeTrip" or start.mode=="resume") and "resume"
        or start and "start" or request.tripId and "trip" or nil
    return result
end

function App:calculate(scope,preview,candidate,request,optimize,details)
    if self.erasingProfile or self.purgeFailed or self.profileChangeRequested then return false,"The private profile is changing" end
    if not self.plan and not candidate then return false,"Create a route first" end
    if not self.graph and not self.graphBuild and not self.mapUI then return false,"Open the native map while street data is indexed" end
    local plan=candidate or self.plan
    local valid,failure=self:_validateVehicle(plan)
    if not valid then return false,failure end
    local key=preview and "route-preview" or "route-calculate"
    if request then
        if not self:_routeRequestCurrent(request) then
            self:_discardRouteRequest(request)
            return false,"The route request changed while street data was indexed"
        end
    else
        self.routeRequests=self.routeRequests or {}
        local previous=preview and self.preview and self.preview.calculation or self.calculation
        request={key=key,scope=copy(scope),preview=preview,candidate=candidate,candidateId=candidate and candidate.id,candidateRevision=candidate and candidate.revision,optimize=optimize==true,planId=self.plan and self.plan.id,
            revision=self.plan and self.plan.revision,world=self.scope.id,maps=self.scope.maps,rules=self.scope.rules,
            graph=self.graph,graphSignature=self.graph and self.graph.signature,
            roadRequest=self.roadRequest,roadLoadEpoch=self.roadLoadEpoch,roadInputs=self.roadInputs,sourceRoads=roadInput(self,""),waitingNativeRoads=self.roadLoadPending,
            tripId=not preview and self.pendingTrip or nil,vehicle=self:_routingSignature(nil,plan,true),
            settings=routeRequestSettings(self),details=details}
        if previous then request.departureReceipt=copy(previous.departureReceipt) end
        self.routeRequests[key]=request; self.scheduler:cancel(key)
        if preview then
            self.preview={id=self:_id("preview"),kind=details and details.kind or request.optimize and "optimization" or "edit",inputRevision=request.revision,
                inputPlanId=request.planId,inputWorld=request.world,inputMaps=request.maps,inputRules=request.rules,
                plan=plan,status="running",scope=scope}
            for field,value in pairs(details or {}) do if field~="execution" then self.preview[field]=value end end
            if details and details.kind=="resume" then
                self.resumePreview={id=self.preview.id,execution=details.execution,input=assert(Json.encode(Navigation.serialize(self.execution)))}
            end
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
    if not request.graphMembershipChecked or not self.graph or self.graphGeometry~=self.roadGeometrySignature or self.graphReveal~=self.settings["map.reveal"]
        or self.graph.settings and self.graph.settings.inferCrossings~=(preference(self,"route.inferConnectivity",plan)==true) then
        request.phase="graph"; self:buildGraph(plan,2)
        self.status="Route requested; building the street graph"
        self:publish(); return true
    end
    request.phase="calculation"
    self.status=preview and "Calculating route preview" or "Calculating route"
    local revision=self.plan and self.plan.revision
    local graphSignature=self.graph.signature
    local contextSignature=self:_routingSignature(nil,plan)
    local vehicleSignature=self:_routingSignature(nil,plan,true)
    local context=self:_departureContext(plan,request)
    if Routing.departureCurrent(self.graph,plan,context,request.departureReceipt) then context.departureReceipt=copy(request.departureReceipt) end
    if request.departure and self.calculation and self.calculation.departure and self.calculation.departure.id==request.departure.id then self.calculation.departure=nil end
    request.departure=nil; request.departureReceipt=context.departureReceipt
    request.graph=self.graph; request.graphSignature=graphSignature
    local job=self:_calculationJob(plan,context,scope,request.optimize)
    job.key=preview and "route-preview" or "route-calculate"; job.priority=2; job.stepBudget=128
    if preview and self.preview and self.preview.id==request.previewId then self.preview.inputGraph=graphSignature; self.preview.inputContext=contextSignature end
    local previewId=request.previewId
    self.scheduler:submit(job,function(result,error)
        if not self:_routeRequestCurrent(request) or not self.graph or self.graph.signature~=graphSignature then self:_discardRouteRequest(request); return end
        if self:_routingSignature(nil,plan)~=contextSignature then
            self:_discardRouteRequest(request)
            if preview and self.preview and self.preview.id==previewId then self.preview.status="stale"; self.preview.conflicts={{message="Vehicle or routing context changed. Recalculate this preview."}} end
            self:publish(); return
        end
        local calculation=request.optimize and result and result.calculation or result
        local resultPlan=request.optimize and result and result.plan or plan
        local departure=calculation and (calculation.departure or calculation.departureReceipt)
        if departure and (not Routing.departureCurrent(self.graph,resultPlan,self:_departureContext(resultPlan,request),departure) or request.graph~=self.graph) then
            self:_discardRouteRequest(request); self.status="Departure changed. Calculate again from the current origin."; self:publish(); return
        end
        if calculation and calculation.departure then
            request.phase="departure"; request.departure=calculation.departure; request.departure.id=self:_id("departure")
            calculation.departure=copy(request.departure)
        else self.routeRequests[key]=nil end
        if calculation then
            calculation.contextSignature=contextSignature; calculation.vehicleSignature=vehicleSignature
            calculation.fuelUnits=context.fuelModel and context.fuelModel.units
        end
        if error then self:_error("Route",error); if preview and self.preview and self.preview.id==previewId then self.preview.status="conflict"; self.preview.conflicts={{message=error}} end
        elseif preview then
            if not self.preview or self.preview.id~=previewId then return end
            if request.optimize then
                self.preview.plan=result.plan or plan
                self.preview.summary=result.label or "Heuristic stop-order preview"
            end
            self.preview.calculation=calculation; self.preview.status=calculation and calculation.feasible and "ready" or "conflict"
            self.status=calculation and calculation.feasible and "Route preview ready" or "Route preview needs review"
            if (self.preview.kind=="load" or self.preview.kind=="append") and calculation and calculation.choices then self.preview.plan.roads=calculation.choices end
            self.preview.conflicts=request.optimize and result.conflicts or calculation and calculation.conflicts
            self.preview.changedLegIds=calculation and calculation.changedLegIds
        else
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
            self.status=calculation.feasible and "Route ready" or "Route needs review"
            if not calculation.feasible and self.execution and self.execution.status=="active" then self.execution.status="paused"; self.dirtyKinds.execution=true end
            if self.pendingTrip and self.execution and self.pendingTrip==self.execution.id then
                if calculation.feasible then self.execution.status=self.execution.currentStopId and "active" or "finished" end
                if not request.departure then self.pendingTrip=nil end
                self.dirtyKinds.execution=true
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
    if self.plan then self.undoStack[#self.undoStack+1]={plan=copy(self.plan),calculation=self.calculation,departureResolved=self.calculation and self.calculation.departureReceipt~=nil,dirty=self.planDirty==true} end
    if #self.undoStack>32 then table.remove(self.undoStack,1) end
    self.redoStack={}
end

function App:_setExecution(execution)
    self.execution=execution; self.dirtyKinds.execution=true
end

function App:_markPlan(keepDeparture)
    self.planDirty=true; self.dirtyKinds.draft=true; self.preview=nil
    self.pendingTrip=nil
    self.routeRequests={}
    if self.calculation and not keepDeparture then self.calculation.departureReceipt=nil; self.calculation.departure=nil end
    self:_releaseGraphPriority()
    if self.execution and self.execution.planRevision~=self.plan.revision then self.execution.status="paused"; self.dirtyKinds.execution=true end
end

function App:_save(kind,value,store)
    local target=store or self.storage
    local recoveryId=target==self.publicStore and "public:"..kind or target==self.globalStore and "global:"..kind or kind
    if self.recovery[recoveryId] then return false,"This storage partition uses a newer schema. Export it for recovery before changing it." end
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
        else
            self.failedSaves[key]=nil
            if kind=="memory" and target==self.storage and self.memory.state.migration then
                self.memory.state.migration.status="schema2_save_completed"
            end
        end
        if pending then self:_save(pending.kind,pending.value,pending.store) end
    end)
    return true
end

function App:flush()
    local retries={}
    for _,pending in pairs(self.failedSaves or {}) do retries[#retries+1]=pending end
    for _,pending in ipairs(retries) do self:_save(pending.kind,pending.value,pending.store) end
    local execution=Navigation.serialize(self.execution)
    local values={settings={schema=1,values=self.prefs.world},waypoints={schema=1,records=self.waypoints},
        library={schema=1,plans=self.library},draft={schema=1,plan=self.plan,dirty=self.planDirty==true},execution={schema=1,execution=execution},
        memory={schema=2,kind="knoxatlas_memory",state=self.memory:serialize()},risk={schema=1,state=self.risk and self.risk:serialize()},learning={schema=1,travel=self.travel and self.travel:serialize() or self.travelModel},
        query_state={schema=1,text=self.settings["search.rememberFilters"] and self.queryText or "",scope=self.settings["search.rememberFilters"] and self.queryScope or nil},
        collections={schema=1,values=self.collections},annotations={schema=1,values=self.annotations},searches={schema=1,values=self.searches},sources={schema=1,values=self.sourceConfig}}
    for kind in pairs(self.dirtyKinds) do if values[kind] and (kind~="draft" or self.settings["library.autosave"]) then self:_save(kind,values[kind]) end end
    self.dirtyKinds={}; self.lastSaveMs=self.bridge:clock().sessionMs
    if not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed then self:_save("profile",{schema=1,lastGameHours=self.bridge:clock().gameHours,scope=self.scope}) end
end

function App:observe(sample)
    if self.recovery.memory or self.profileNeedsReview or self.erasingProfile or self.purgeFailed then return end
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
    if self.recovery.memory then return false end
    if not self.running or self.profileNeedsReview or self.erasingProfile or self.purgeFailed or record.scopeId~=self.scope.id then return false end
    local result=self.memory:transfer(record)
    if result.changed or result.stateChanged then
        self.dirtyKinds.memory=true; self:_privatePartitions(); self:_queueIndex(); self:publish()
    end
    return result
end

function App:observeInspection(events)
    if self.recovery.memory or self.profileNeedsReview or self.erasingProfile or self.purgeFailed or not self.running then return end
    local rules=self.bridge:rules();rules.memoryOptions=self:_memoryOptions()
    local result=self.memory:observeInspection(events,rules)
    if result.changed then
        self.dirtyKinds.memory=true;self:_privatePartitions();self:_queueIndex()
        self.bridge:releaseInspectionBindings(self.memory:inspectionBindingTokens())
    end
end

function App:tick()
    if not self.running then return end
    self.bridge:advance()
    local clock=self.bridge:clock()
    if not self.recovery.memory and not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed then
        local observation=self.bridge:inventoryObservation(self.settings)
        self:observeInspection(observation.events)
        if observation.derivedSettledSample then self:observe(observation.derivedSettledSample) end
    end
    if clock.worldDiscontinuity then
        self.memory:invalidateForecasts("game_clock_discontinuity"); self.dirtyKinds.memory=true
        self:_privatePartitions(); self:_queueIndex()
        self:_error("Clock","World time moved backwards. Earlier predictions are historical; new inspections can establish another baseline.")
    end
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
            if self.telemetry and self.travel then
                self.telemetry.mapSignature=self.scope.maps
                self.telemetry.travelEstimate=self.travel:calculationEstimate(self.calculation,self.telemetry,
                    {scopeId=self.scope.id,rulesSignature=self.scope.rules,mapSignature=self.scope.maps,
                        arrivalRadius=self.settings["navigation.arrivalRadius"]})
            end
            local execution,guidance,reason=Navigation.update(self.execution,self.calculation,self.telemetry,clock)
            self:_setExecution(execution); self.guidance=guidance
            if self.travel and self.settings["privacy.learning"] and not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed then
                local observed=self.travel:observeRoute(execution,self.calculation,self.telemetry,clock,
                    {scopeId=self.scope.id,rulesSignature=self.scope.rules,mapSignature=self.scope.maps,
                        learnTime=self.settings["vehicle.learnTime"],learnFuel=self.settings["vehicle.learnFuel"],arrivalRadius=self.settings["navigation.arrivalRadius"]})
                local anomalies=self.travel:observeAnomalies(guidance.events,
                    {scopeId=self.scope.id,mapSignature=self.scope.maps})
                if observed or anomalies then self.travelModel=self.travel:serialize(); self.dirtyKinds.learning=true end
            end
            if reason and not self.reroutePending then self.reroutePending=true; self:calculate({kind="remaining"},false); self.reroutePending=false end
        end
        if not self.profileNeedsReview and not self.erasingProfile and not self.purgeFailed and self.travel and self.telemetry and self.settings["privacy.learning"] then
            local match=self.execution and self.execution.match
            local road=match and self.graph and self.graph.roadsById[match.roadId]
            local properties=road and road.properties or {}
            local fuel=self.telemetry.fuelObservation or {}
            local tracked=self.travel:sample(self.telemetry,clock,{scopeId=self.scope.id,rulesSignature=self.scope.rules,
                mapSignature=self.scope.maps,roadId=match and match.roadId,roadClass=properties.class or properties.surface or "unclassified",
                learnTime=self.settings["vehicle.learnTime"],learnFuel=self.settings["vehicle.learnFuel"],
                fuelUnitsVerified=fuel.fuelUnitsVerified,fuelQuantum=fuel.fuelQuantum,
                fuelActionsKnown=fuel.fuelActionsKnown,refueled=fuel.refueled,removed=fuel.removed,
                leak=fuel.leaking,unknownExternalChange=fuel.unknownExternalChange,
                roadPositionTiles=match and match.s,mapMatchVerified=match and match.confidence=="validated" or false,
                ambiguous=not match or match.confidence=="ambiguous"})
            self.travelDiagnostics=tracked.diagnostics
            self.travelDiagnostics.fuelSource=fuel.reason
            self.travelDiagnostics.fuelEvidence=fuel.evidence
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
            local changed=self.memory:updateRules({gameHours=clock.gameHours,scopeId=self.scope.id},rules)
            local maintained=self.memory:maintain({gameHours=clock.gameHours,scopeId=self.scope.id},32)
            if changed.changed or maintained and maintained.changed then self.dirtyKinds.memory=true; self:_privatePartitions(); self:_queueIndex() end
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
    if self.bridge.submitRoadCacheJobs then self.bridge:submitRoadCacheJobs(self.scheduler) end
    if self.bridge.nativeRoadLabelsPendingPublication and self.mapUI and not self.roadLoadPending then self:attachMap(self.mapUI,true) end
    self:_queueIndex()
    if self.mapUI and not self.roadLoadPending and #self.roads==0 and self.mapRetries<20 and clock.sessionMs-(self.lastRoadCheck or 0)>1500 then
        self.mapRetries=self.mapRetries+1; self:attachMap(self.mapUI)
    end
    if self.mapUI and self.bridge.mapSourceIdentity and not self.roadLoadPending and clock.sessionMs-(self.lastRoadIdentityCheck or 0)>=10000 then
        self.lastRoadIdentityCheck=clock.sessionMs
        if self.bridge:mapSourceIdentity()~=self.nativeRoadIdentity or clock.sessionMs-(self.lastRoadCheck or 0)>=60000 then
            self:attachMap(self.mapUI,true)
        end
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
    for _,key in ipairs({"route-calculate","route-preview"}) do
        local request=self.routeRequests and self.routeRequests[key]
        if request and request.phase=="departure" and not self:_departureCurrent(request) then self:_discardRouteRequest(request) end
    end
    if self.calculation and self.calculation.departureReceipt and not Routing.departureCurrent(self.graph,self.plan,self:_departureContext(self.plan),self.calculation.departureReceipt) then
        self.calculation.departureReceipt=nil
    end
    local preview=self.preview
    if preview and preview.calculation and preview.calculation.departureReceipt and not Routing.departureCurrent(self.graph,preview.plan,self:_departureContext(preview.plan,
        {details=preview.kind=="resume" and {execution=self.resumePreview and self.resumePreview.execution} or nil}),preview.calculation.departureReceipt) then
        preview.calculation.departureReceipt=nil; preview.status="stale"; preview.conflicts={{message="Departure changed. Recalculate this preview before applying."}}
    end
    self:_checkSelectionDetails()
    self.revision=self.revision+1
    local results={rows=self.results.rows or {},total=self.results.total or 0,unknown=self.results.unknown or 0,
        partial=self.results.partial or self.searchPending,pending=self.searchPending,
        page=self.results.page,pageSize=self.results.pageSize,pageCount=self.results.pageCount,pagePending=self.results.pagePending,
        detailsPartial=self.results.detailsPartial,detailsReasons=self.results.detailsReasons,facets=self.results.facets or {},suggestions=self.results.suggestions or {},
        query=self.queryText,text=self.queryText,error=self.queryError,selectionComplete=not self.searchPending and self.results.selectionComplete}
    local ids,selectionCount=self:_selectionPreview()
    local refs=selectionRefs(self)
    local matchingPending=self.searchPending or self.results.pending==true
    if self._hiddenRefs~=refs or self._hiddenEpoch~=self.selectionEpoch or self._hiddenResults~=self.results or self._hiddenMatchingPending~=matchingPending then
        self._hiddenRefs=refs;self._hiddenEpoch=self.selectionEpoch;self._hiddenResults=self.results;self._hiddenMatchingPending=matchingPending
        self.scheduler:cancel("selection-hidden")
        self.hiddenSelectionCount=0;self.hiddenSelectionPending=refs.count>0 and (matchingPending or refs.count>100)
        if not matchingPending and refs.count<=100 then
            for _,id in ipairs(ids) do if not Query.contains(self.results,id) then self.hiddenSelectionCount=self.hiddenSelectionCount+1 end end
        elseif not matchingPending then
            local epoch,result=self.selectionEpoch,self.results
            self.scheduler:submit(Scheduler.job("selection-hidden",3,self:_selectionToken(),function(pulse)
                local hidden=0;local read=SelectionRefs.each(refs)
                while true do local id=read();if not id then break end;if not Query.contains(result,id) then hidden=hidden+1 end;pulse() end
                return hidden
            end),function(hidden,failure)
                if self.selectionEpoch~=epoch or self.results~=result or selectionRefs(self)~=refs or self.searchPending or result.pending then return end
                self.hiddenSelectionPending=false
                if not failure then self.hiddenSelectionCount=hidden end
                self:publish()
            end)
        end
    end
    local hidden=self.hiddenSelectionCount or 0
    local map={markers={},roads={},route={},previewRoute={},highlight={},position=self.telemetry and copy(self.telemetry.position),
        floor=self.telemetry and self.telemetry.position and self.telemetry.position.z or 0,restrictions={}}
    if map.position then map.position.heading=self.telemetry.headingDegrees end
    local seen={}
    local cap=self.settings["search.markerCap"] or 500
    for _,waypoint in ipairs(self.waypoints) do
        local value=marker(waypoint,self:selectionContains(waypoint.id),self.bridge)
        if value and #map.markers<cap then map.markers[#map.markers+1]=value; seen[value.id]=true end
    end
    local visibleIds={}
    for index=1,math.min(#self.shownIds,cap) do visibleIds[#visibleIds+1]=self.shownIds[index] end
    if self.shownSelection then
        local read=SelectionRefs.each(self.shownSelection,0,cap)
        while true do local id=read();if not id then break end;visibleIds[#visibleIds+1]=id end
    end
    map.selectionMarkersPartial=#self.shownIds>cap or self.shownSelection and self.shownSelection.count>cap or false
    for _,waypoint in ipairs(self.waypoints) do if waypoint.visible~=false then visibleIds[#visibleIds+1]=waypoint.id end end
    for id,annotation in pairs(self.annotations) do if annotation.pinned then visibleIds[#visibleIds+1]=id end end
    for _,id in ipairs(visibleIds) do
        if #map.markers>=cap then break end
        local entity=self:_selectedEntity(id) or selectable(self,id)
        local value=marker(entity,self:selectionContains(id),self.bridge)
        if value and not seen[value.id] then map.markers[#map.markers+1]=value; seen[value.id]=true end
        if entity and not value then
            for _,candidate in Candidates.iter(entity.locationCandidates) do
                local p=candidate.point
                local key=p and id..":"..p.x..":"..p.y..":"..tostring(p.z)
                if p and not seen[key] and #map.markers<cap then
                    map.markers[#map.markers+1]={id=id,point=p,label=entity.name.." (possible source)",evidence="possible_source",
                        selected=self:selectionContains(id),explored=self.bridge:isExplored(p),locationId=candidate.locationId}
                    seen[key]=true
                end
            end
        end
    end
    local visibleRoads,partial=self:_visibleRoads(self:_viewport(),math.min(200,self.settings["performance.overlayCap"] or 2000))
    local cellSize,explorationBasis=self.bridge:explorationGrid()
    local explorationBudget={remaining=512}
    local fullAtlas=self.settings["map.reveal"]=="full"
    local function geometryKnown(points)
        return fullAtlas or Exploration.known(points,cellSize,self.bridge,nil,explorationBudget)
    end
    map.explorationBasis=fullAtlas and "full_atlas" or explorationBasis
    map.partial=partial
    for _,road in ipairs(visibleRoads) do
        local visible=geometryKnown(road.points)
        if visible then
            map.roads[#map.roads+1]={id=road.id,geometry=road.points,label=road.name,explored=visible,
                anchor={mapSignature=road.mapSignature,sourceId=road.sourceId,geometry=road.points,
                    entry=road.points[1],exit=road.points[#road.points],contextSignature=road.id}}
        end
    end
    local function lines(calculation,target)
        for _,leg in ipairs(calculation and calculation.legs or {}) do
            if not fullAtlas and explorationBudget.remaining<=0 then explorationBudget.exhausted=true; break end
            if geometryKnown(leg.geometry) then target[#target+1]={id=leg.id,geometry=leg.geometry,explored=true} end
        end
    end
    lines(self.calculation,map.route); lines(self.preview and self.preview.calculation,map.previewRoute)
    if self.inspector then
        if self.inspector.road then
            local geometry=self.inspector.road.geometry or self.inspector.road.points
            if geometryKnown(geometry) then map.highlight={{geometry=geometry,explored=true}} end
        elseif self.inspector.leg then lines({legs={self.inspector.leg}},map.highlight)
        elseif self.inspector.stop then
            local stop=self.inspector.stop
            for _,leg in ipairs(self.calculation and self.calculation.legs or {}) do if leg.toStopId==stop.id then lines({legs={leg}},map.highlight) end end
        end
    end
    map.partial=map.partial or explorationBudget.exhausted or not fullAtlas and not cellSize
    local plan=self.plan and copy(self.plan)
    if plan then plan.calculation=self.calculation; plan.dirty=self.planDirty end
    local guidance=self.guidance
    if self.execution and self.execution.status~="active" then
        guidance={status=self.execution.status,currentStopId=self.execution.currentStopId,
            warning=self.execution.status=="paused" and "Guidance paused. Resume after reviewing the route." or "Trip finished.",
            arrivalDoesNotCompleteObjective=true}
    end
    local storageRecovery={}
    for _,id in ipairs(keys(self.recovery)) do
        local record=self.recovery[id]
        storageRecovery[#storageRecovery+1]={kind=id,state=record.state,readOnly=true,exportAvailable=record.value~=nil or record.raw~=nil}
    end
    local sources,policyViews={},{}
    local precedence=self.settings["providers.precedence"]
    for _,source in ipairs(self.sources) do
        local config=self.sourceConfig[source.id]
        local previous=self.sourcePolicyViews and self.sourcePolicyViews[source.id]
        if not previous or previous.config~=config or previous.precedence~=precedence then
            local configured,failure=SourcePolicy.effective(config or {},precedence)
            previous={config=config,precedence=precedence,value=configured,error=failure}
        end
        policyViews[source.id]=previous
        local row={}
        for key,value in pairs(source) do row[key]=value end
        row.configuredPolicy=previous.value;row.configuredPolicyError=previous.error
        row.policyPending=self.sourceLoading==true
        if row.policyPending then
            if not source.rejectedSource and source.accessStatus=="approved" and type(source.manifest)=="table" then
                for _,key in ipairs({"lineageId","datasetVersion","attribution","license"}) do row[key]=source.manifest[key] end
                row.datasetDate=source.manifest.effectiveDate
            end
            for _,key in ipairs({"coverage","contentHash","checkedAtMs","lastAttemptAtMs","recordCount","relationCount","roadCount"}) do row[key]=nil end
        end
        local partition=self.sourceLoading and not source.retentionRevoked and self.packCache[source.id]
        local manifest=type(partition)=="table" and partition.manifest
        if manifest and partition.validated==true and type(manifest)=="table" and manifest.providerId==source.id
            and manifest.accessStatus=="approved" and type(manifest.cache)=="table" and manifest.cache.retentionAllowed==true then
            row.previousSnapshot={datasetDate=manifest.effectiveDate,coverage=copy(partition.coverage),contentHash=partition.signature,
                checkedAtMs=partition.checkedAtMs,lastAttemptAtMs=partition.lastAttemptAtMs}
            for _,key in ipairs({"lineageId","datasetVersion","attribution","license"}) do row.previousSnapshot[key]=manifest[key] end
        end
        sources[#sources+1]=row
    end
    self.sourcePolicyViews=policyViews
    self.cachedView={revision=self.revision,mode=self.mode,results=results,
        selection={entityIds=ids,entityIdsComplete=selectionCount<=#ids,count=selectionCount,token=self:_selectionToken(),hiddenCount=hidden,hiddenCountPending=self.hiddenSelectionPending,querySnapshot=self.selectionSnapshot,details=self.selectionDetails},
        inspector=self.inspector,plan=plan,departure=self:_departureView(self.routeRequests and self.routeRequests["route-calculate"]),
        previewDeparture=self:_departureView(self.routeRequests and self.routeRequests["route-preview"]),library=self.library,waypoints=self.waypoints,preview=self.preview,execution=self.execution,
        guidance=guidance,memory={summary=self.memory:summary(),records=self.partitions.memory.records,rows=results.rows,
            page=results.page,pageSize=results.pageSize,pageCount=results.pageCount,pagePending=results.pagePending,reminders=self.reminders},
        settings={values=self.settings,origins=self.settingOrigins,errors=self.settingErrors,schema=Settings.schema},sources=sources,
        capabilities=self.bridge:capabilities(),diagnostics={messages=self.diagnosticMessages,jobs=self.scheduler:status(),
            coverage=self.catalog.coverage,scope=self.scope,roadCoverage=self.roadCoverage,storageRecovery=storageRecovery},map=map,
        status=self.status,collections=self.collections,searches=self.searches,savedQueryPreview=self.savedQueryPreview,effectiveQueryScope=copy(self.queryScope),exportText=self.exportText,importPreview=self.importPreview,
        comparison=self.comparison,clock=self.bridge:clock(),travel=self.travelDiagnostics,
        travelEstimate=self.travel and self.travel:calculationEstimate(self.calculation,self.telemetry,
            {scopeId=self.scope.id,rulesSignature=self.scope.rules,mapSignature=self.scope.maps,
                arrivalRadius=self.settings["navigation.arrivalRadius"]}),
        travelProposals=self.travel and self.travel:proposals() or {},
        travelProposalStatus=self.travel and self.travel:proposalStatus() or {}}
end

function App:view() return self.cachedView end

function App:_settingsChanged(changed)
    self.settings,self.settingOrigins,self.settingErrors=Settings.resolve(self.prefs.global,self.prefs.world,self.prefs.session)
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
    self.waypoints={}; self.waypointRevision=self.waypointRevision+1; self.annotations={}; self.library={}; self.plan=nil; self.collections={}; self.searches={}
    self.savedQueryPreview=nil;self._savedQueryStaging=nil
    for id,record in pairs(self.recovery) do if record.store==self.storage or id:sub(1,7)=="import:" then self.recovery[id]=nil end end
    self.sourceConfig={}; self.prefs.world={}; self.prefs.session={}; self.selected={};self.selectedContexts={};self.selectedRows={}; self.selectionOrder={};self.selectionRefs=SelectionRefs.new(); self.shownIds={}
    self.inspector=nil; self.inspectorLocation=nil; self.exportText=nil; self.comparison=nil; self.guidance=nil; self.reminders=nil; self.resultRowsById={}
    self.results={rows={},entityIds={},total=0,unknown=0,facets={}}
    self.diagnosticMessages={}; self.travelDiagnostics=nil; self.motionScale=nil
    self.queryText=""; self.queryScope=nil; self.queryAst=nil; self.queryError=nil; self.searchPending=false; self.lastValidResults=nil
    self.selectionSnapshot=nil; self.undoStack={}; self.redoStack={}; self.preview=nil; self.importPreview=nil; self._importStaging=nil; self.calculation=nil; self.pendingTrip=nil
    self.profileNeedsReview=nil
    self.settings,self.settingOrigins,self.settingErrors=Settings.resolve(self.prefs.global,self.prefs.world,self.prefs.session)
    for _,key in ipairs({"memory","risk","learning","execution","waypoints","annotations","library","draft","collections","searches","sources","settings","query_state"}) do self.dirtyKinds[key]=true end
    self.partitions.memory=nil; self.partitions.private=nil
    self:_privatePartitions(true); self:_queueIndex()
    self.memory:configure(self:_memoryOptions())
    self:refreshSources("revalidate"); self:flush()
    self.status="Private Atlas profile forgotten"
end

function App:_planCoordinateIssues(plan,sourceScope)
    local active={[self.scope.maps]=true}
    for _,id in ipairs(self.bridge.maps or {}) do active[id]=true end
    local sameFrame=sourceScope and sourceScope.maps==self.scope.maps
    local issues={}
    local function compatible(p)
        if not p then return true end
        if p.mapId then return active[p.mapId]==true end
        if sameFrame then p.mapId=self.scope.maps; return true end
        return false
    end
    local function add(kind,values)
        values.kind=kind; values.message="Choose current map coordinates for this "..kind.." before applying the route."
        issues[#issues+1]=values
    end
    for _,stop in ipairs(plan.stops or {}) do
        if not compatible(stop.target) then add("stopTarget",{stopId=stop.id}) end
        if not compatible(stop.approach) then add("stopApproach",{stopId=stop.id}) end
    end
    if plan.origin and plan.origin.mode=="fixed" and not compatible(plan.origin.point) then add("origin",{}) end
    for _,road in ipairs(plan.roads or {}) do
        local anchor=road.anchor or {}; local matches=compatible(anchor.entry) and compatible(anchor.exit)
        for _,p in ipairs(anchor.geometry or {}) do if not compatible(p) then matches=false end end
        if anchor.mapSignature and anchor.mapSignature~=self.scope.maps or not anchor.mapSignature and not sameFrame then matches=false end
        if not matches then add("roadAnchor",{roadId=road.id}) end
    end
    for i,block in ipairs(plan.blocks or {}) do
        local matches=block.mapId and active[block.mapId] or block.mapId==nil and sameFrame
        for _,p in ipairs(block.points or block.polygon or {}) do if not compatible(p) then matches=false end end
        if not matches then add("block",{blockIndex=i}) end
    end
    return issues
end

function App:_stagePlanPreview(plan,kind,warnings,sourceScope,imported,edited)
    local valid,failure=Routing.validatePlan(plan)
    if not valid then return false,failure end
    valid,failure=self:_validateVehicle(plan)
    if not valid then return false,failure end
    self.scheduler:cancel("route-preview")
    if self.routeRequests then self.routeRequests["route-preview"]=nil end
    sourceScope=copy(sourceScope or plan.scope)
    local issues=self:_planCoordinateIssues(plan,sourceScope)
    local details={kind=kind,warnings=warnings or {},sourceScope=sourceScope,coordinateIssues=issues,imported=imported,edited=edited==true,
        summary=kind=="append" and "Review appended planning intent before changing the draft." or "Review current feasibility before loading. Navigation remains stopped."}
    if #issues>0 or not self.graph and not self.graphBuild and not self.mapUI then
        self.preview={id=self:_id("preview"),kind=kind,inputRevision=self.plan and self.plan.revision,inputPlanId=self.plan and self.plan.id,
            inputWorld=self.scope.id,inputMaps=self.scope.maps,inputRules=self.scope.rules,plan=plan,
            status=#issues>0 and "needs_review" or "waiting",warnings=details.warnings,sourceScope=sourceScope,coordinateIssues=issues,summary=details.summary,imported=imported,edited=details.edited}
        if #issues==0 then self.preview.summary="Open the native map and recalculate this preview to check current feasibility." end
        self:publish(); return true
    end
    plan.scope=copy(self.scope)
    return self:calculate(nil,true,plan,nil,false,details)
end

function App:_beginImport(text,kind)
    if kind~="plan" and kind~="waypoints" and kind~="settings" then return false,"Unsupported import kind" end
    local preview={id=self:_id("import"),kind=kind,status="running",summary="Validating "..kind.." data. The current data remains active.",
        warnings={"Imported observations and trip progress are not activated."}}
    self.importPreview=preview
    local scopeId,maps=self.scope.id,self.scope.maps
    local job=Scheduler.job("import-stage",2,preview.id,function(pulse,currentBudget)
        local nested=self.storage:importJob(text,kind)
        local value,status
        while true do
            local state=nested.step(1,currentBudget())
            if state.done then
                if state.error then JobBoundary.fail(state.error) end
                value,status=state.result.value,state.result.status; break
            end
            pulse()
        end
        if status.readOnly then return {future=true,value=value} end
        if not Json.isDataTable(value) or Json.isArray(value) or value.schema~=1 or value.kind~=nil and value.kind~=kind then
            JobBoundary.fail("Invalid import schema or kind")
        end
        if kind=="plan" then
            local valid,reason=Routing.validatePlan(value.plan or value,pulse)
            if not valid then JobBoundary.fail(reason) end
            valid,reason=self:_validateVehicle(value.plan or value)
            if not valid then JobBoundary.fail(reason) end
        elseif kind=="waypoints" then
            if not waypointArray(value.records,10000,pulse) then JobBoundary.fail("Invalid waypoint import list") end
            if #self.waypoints+#value.records>10000 then JobBoundary.fail("Waypoint import exceeds the limit of 10000") end
            local records,ids=Json.array(),{}
            for _,item in ipairs(value.records) do
                local normalized,reason=normalizeWaypoint(item,maps)
                if not normalized then JobBoundary.fail(reason) end
                if item.id and ids[item.id] then JobBoundary.fail("Duplicate waypoint import ID") end
                if item.id then ids[item.id]=true end
                records[#records+1]=normalized; pulse()
            end
            value={schema=1,kind=kind,records=records}
        else
            if not Json.isDataTable(value.values) or Json.isArray(value.values) then JobBoundary.fail("Invalid settings import") end
            local valid,reason=validatedSettings(self,value.values,pulse)
            if not valid then JobBoundary.fail(reason) end
        end
        return {value=value}
    end)
    self.scheduler:submit(job,function(result,error)
        if self.importPreview~=preview or self.scope.id~=scopeId or self.scope.maps~=maps or not self.running
            or self.erasingProfile or self.purgeFailed or self.profileChangeRequested then return end
        if error or result.future then
            if result and result.future then self.recovery["import:"..kind]={value=result.value,raw=text,state="future"} end
            preview.status="error"; preview.error=error or "This import uses a future schema. Recovery export is available."
            preview.summary="Import was not applied. Review the validation error."
        else
            preview.status="ready"; preview.summary="Validated "..kind.." data. Apply explicitly to import it."
            self._importStaging={summary=preview,kind=kind,scopeId=scopeId,maps=maps,value=result.value}
        end
        self:publish()
    end)
    self:publish(); return true
end

function App:_applyWaypointImport(staging)
    local preview=staging.summary
    local scopeId,maps,revision=self.scope.id,self.scope.maps,self.waypointRevision
    local existing=self.waypoints
    preview.status="applying"; preview.summary="Preparing waypoint import. The current waypoints remain active."
    local job=Scheduler.job("import-stage",2,preview.id,function(pulse)
        local waypoints,ids={},{}
        for _,value in ipairs(existing) do waypoints[#waypoints+1]=value; ids[value.id]=true; pulse() end
        for _,value in ipairs(staging.value.records) do
            local id
            repeat id="waypoint:"..self:_id("imported") until not ids[id]
            ids[id]=true; waypoints[#waypoints+1]=ownedWaypoint(value,id,self.scope); pulse()
        end
        return waypoints
    end)
    self.scheduler:submit(job,function(waypoints,error)
        if self.importPreview~=preview or self._importStaging~=staging or self.scope.id~=scopeId or self.scope.maps~=maps
            or not self.running or self.erasingProfile or self.purgeFailed or self.profileChangeRequested then return end
        if error or self.waypointRevision~=revision then
            preview.status="error"; preview.error=error or "Waypoints changed while this import was prepared. Validate the import again."
            preview.summary="Import was not applied. The current waypoints remain active."; self._importStaging=nil
        else
            self.waypoints=waypoints; self.waypointRevision=self.waypointRevision+1
            self.dirtyKinds.waypoints=true; self:_privatePartitions(true); self:_queueIndex()
            self.importPreview=nil; self._importStaging=nil
        end
        self:publish()
    end)
    self:publish(); return true
end

local persistentActions={resolveTravelProposal="learning",addWaypoint="waypoints",editWaypoint="waypoints",deleteWaypoint="waypoints",
    createPlan="draft",addToPlan="draft",editPlan="draft",previewEdit="draft",applyPreview="draft",undo="draft",redo="draft",
    savePlan="library",savePlanAs="library",duplicatePlan="library",renamePlan="library",deletePlan="library",setPlanMetadata="library",
    startTrip="execution",resumeTrip="execution",skipStop="execution",completeObjective="execution",saveQuery="searches",saveCollection="collections",
    manualMemoryComplete="memory",excludeMemory="memory",annotateMemory="memory",setSource="sources",pinSelection="annotations",batchTag="annotations"}

function App:dispatch(action)
    if type(action)~="table" or type(action.type)~="string" then return false,"Invalid Atlas action" end
    local kind=action.type
    if action.selectionToken and action.selectionToken~=self:_selectionToken() then return false,"The selection or source policy changed. Read the selection again." end
    if kind=="resolveTravelProposal" then
        if not self.travel or not self.settings["privacy.learning"] or self.profileNeedsReview or self.erasingProfile or self.purgeFailed then return false,"Travel history is unavailable" end
        if self.recovery.learning then return false,"Travel history uses a newer schema and is read-only" end
        local changed,failure=self.travel:resolveProposal(action.id,action.decision,self.bridge:clock().sessionMs)
        if not changed then return false,failure end
        self.travelModel=self.travel:serialize(); self.dirtyKinds.learning=true
        self.status=action.decision=="accept" and "Saved a local source-review note. Roads, constraints, risk and plans are unchanged." or "Travel proposal rejected."
        self:publish(); return true
    end
    if kind=="searchVisibility" and action.visible==false then
        self.searchVisible=false; self.searchRequested=false
        self.scheduler:cancel("search");self.scheduler:cancel("query-page"); self.queryEpoch=(self.queryEpoch or 0)+1; self.searchPending=false
        self.results=self.lastValidResults or {rows={},entityIds={},total=0,unknown=0,facets={}}
        self:publish(); return true
    end
    local partition=persistentActions[kind]
    if kind=="setSetting" or kind=="resetSetting" then
        local scope=action.scope or "global"
        partition=scope=="global" and "global:settings" or scope=="world" and "settings" or nil
    elseif kind=="import" and action.apply then
        local importKind=self._importStaging and self._importStaging.kind
        partition=importKind=="plan" and "draft" or importKind=="waypoints" and "waypoints" or importKind=="settings" and "settings" or nil
        if importKind=="settings" and self._importStaging.value.values["privacy.profile"]~=nil and self.recovery["global:settings"] then partition="global:settings" end
    end
    if partition and self.recovery[partition] then return false,"The "..partition.." data uses a newer schema and is read-only. Export its recovery record before changing it." end
    if self.erasingProfile then return false,"Private Atlas records are being removed. Wait for completion." end
    if self.purgeFailed and kind~="forgetProfile" and kind~="export" then return false,"Private erasure needs retry. Export retained data or retry forgetting the profile." end
    if action.selectionContextToken then
        self:_checkSelectionDetails()
        if not self.selectionDetailContext or action.selectionContextToken~=self.selectionDetailContext.token then return false,"The prepared locations are stale. Prepare them again." end
    end
    local accepted,error=true,nil
    if kind=="searchVisibility" then
        if action.visible~=true then return false,"Search visibility must be a boolean" end
        if self.searchVisible then return true end
        self.searchVisible=true
        return self:runQuery()
    elseif kind=="setMode" then
        local mode=action.mode or action.value
        if mode~="Explore" and mode~="Plan" and mode~="Navigate" and mode~="Memory" then return false,"Unknown Atlas view" end
        self.mode=mode
        if mode=="Memory" or mode=="Explore" then self.searchRequested=true; self:runQuery() end
    elseif kind=="prepareSelectionDetails" then return self:prepareSelectionDetails(action)
    elseif kind=="queryPage" then return self:queryPage(action.page)
    elseif kind=="query" then return self:runQuery(action.text or "",action.scope)
    elseif kind=="setQueryAst" then
        local text,failure=Query.format(action.ast)
        if not text then return false,failure end
        return self:runQuery(text,action.scope)
    elseif kind=="clearSelection" then
        self.selectionEpoch=(self.selectionEpoch or 0)+1
        for _,key in ipairs({"selection","selection-hidden","selection-details","selection-prepare","selection-tags","selection-collection"}) do self.scheduler:cancel(key) end
        self.pendingSelection=nil
        self:_clearPreparedDetails();self._preparedContext=nil;self.selectionDetailContext=nil
        self.selectionRefs=SelectionRefs.new();self.selected={};self.selectedContexts={};self.selectedRows={};self.selectionOrder={};self.selectionSnapshot=nil
        self._selectionPreviewRefs=nil;self._selectionPreviewRevision=nil
        self.hiddenSelectionCount=0;self.hiddenSelectionPending=false
        self.inspectEpoch=(self.inspectEpoch or 0)+1;self._inspectorDetailRequest=nil
        if self.inspector and self.inspector.detailsPending then
            self.inspector.detailsPending=nil;self.inspector.detailsError="Selection was cleared before location preparation completed. Inspect this result again."
        end
        if self.selectionDetails then
            local previous=self.selectionDetails
            self.selectionDetails={requestId=previous.requestId,status="error",ids=previous.ids,rows={},preparedCount=0,limit=100,total=0,error="Selection was cleared. Choose the results to prepare again."}
        end
    elseif kind=="select" and #(action.ids or {})<=100 then
        if not self.pendingSelection then self.selectionEpoch=(self.selectionEpoch or 0)+1 end
        local refs=selectionRefs(self)
        for _,id in ipairs(action.ids or {}) do
            local context,row
            if action.selected~=false then
                if Query.contains(self.results,id) then
                    context=Query.context(self.results);context._policy=self.catalogLanes and self.catalogLanes.policy;row=self.resultRowsById and self.resultRowsById[id]
                else
                    local inspected=self:_inspectedDetails(id)
                    local catalog=inspected and inspected.context._catalog or self.catalog
                    local entity=inspected and inspected.inspector.entity or Catalog.resolve(catalog,id)
                    row=directLocationRow(entity)
                    if entity then context={_catalog=Catalog.project(catalog),_direct=true,_directRow=row,_policy=self.catalogLanes and self.catalogLanes.policy} end
                end
            end
            if self.pendingSelection then self.pendingSelection.overrides[id]={selected=action.selected~=false,context=context,row=row} end
            if action.selected==false then
                SelectionRefs.remove(refs,id);self.selectedRows[id]=nil
            elseif context and not SelectionRefs.contains(refs,id) then
                local builder=RecordIds.builder(context._catalog.idSource)
                builder.add(Catalog.indexOf(context._catalog,id),id)
                SelectionRefs.append(refs,builder.finish(),context)
                if row and not row.detailsPending then self:_rememberPreparedDetails({[id]={context=context,row=row}},self.scope.id,self.selectionEpoch,self.catalogLanes and self.catalogLanes.policy) end
            end
        end
        self:_selectionPreview()
        self.selectionSnapshot={catalogSignature=self.catalog.signature,query=copy(self.queryAst)}
    elseif kind=="selectAll" or kind=="selectPage" or kind=="select" then
        if kind=="selectPage" and self.results.pagePending then return false,"Wait for this results page before selecting it" end
        if kind=="selectAll" and (self.searchPending or self.results.selectionComplete==false) then return false,"Matching results are truncated. Refine or continue the search before selecting all." end
        if kind=="selectAll" and not self.results._catalog and self.results.catalogSignature and self.results.catalogSignature~=self.catalog.signature then
            return false,"The displayed results belong to an earlier catalog. Run a valid search before selecting all."
        end
        self.selectionEpoch=(self.selectionEpoch or 0)+1
        local epoch=self.selectionEpoch
        self.pendingSelection={epoch=epoch,overrides={}}
        local ids=kind=="selectAll" and Query.ids(self.results) or action.ids and RecordIds.array(action.ids)
        if not ids then
            local values={};local offset=self.results.page and 0 or action.offset or 0;local n=self.settings["search.pageSize"] or 100
            for index=offset+1,math.min(#(self.results.rows or {}),offset+n) do values[#values+1]=self.results.rows[index].id end
            ids=RecordIds.array(values)
        end
        local context=Query.context(self.results)
        context._policy=self.catalogLanes and self.catalogLanes.policy
        local catalog=context._catalog or Catalog.project(self.catalog)
        if not context._catalog then context={_catalog=catalog} end
        local snapshot={catalogSignature=self.results.catalogSignature or catalog.signature,
            query=copy(self.results.queryAst or self.queryAst),matchedCount=self.results.total}
        local original=selectionRefs(self)
        local rows=self.resultRowsById
        self.scheduler:submit(Scheduler.job("selection",1,catalog.signature,function(pulse)
            local refs=SelectionRefs.clone(original,pulse)
            local builder=RecordIds.builder(catalog.idSource,pulse)
            for index=1,ids.count do
                local id=RecordIds.at(ids,index)
                if action.selected==false then SelectionRefs.remove(refs,id)
                elseif not SelectionRefs.contains(refs,id) and Catalog.has(catalog,id) then builder.add(Catalog.indexOf(catalog,id),id) end
                pulse()
            end
            SelectionRefs.append(refs,builder.finish(),context)
            return refs
        end),function(refs,failure)
            if epoch~=self.selectionEpoch then return end
            if failure then self.pendingSelection=nil;self:_error("Selection",failure);return end
            local overrides=self.pendingSelection and self.pendingSelection.overrides or {}
            for id,override in pairs(overrides) do
                if not override.selected then SelectionRefs.remove(refs,id);self.selectedRows[id]=nil
                elseif override.context and not SelectionRefs.contains(refs,id) then
                    local builder=RecordIds.builder(override.context._catalog.idSource)
                    builder.add(Catalog.indexOf(override.context._catalog,id),id)
                    SelectionRefs.append(refs,builder.finish(),override.context)
                end
            end
            self.pendingSelection=nil;self.selectionRefs=refs;self.selected={};self.selectedContexts={}
            self:_selectionPreview();self.selectionSnapshot=snapshot;self:publish()
        end)
    elseif kind=="showSelection" then
        if action.ids then
            self.shownIds=copy(action.ids);self.shownSelection=nil
        else self.shownSelection=SelectionRefs.clone(selectionRefs(self));self.shownIds={} end
    elseif kind=="saveCollection" then
        if type(action.name)~="string" or action.name=="" or #action.name>256 then return false,"Enter a collection name" end
        local refs=selectionRefs(self)
        local token=self:_selectionToken()
        local query=copy(self.queryAst)
        local signature=self.catalog.signature
        self.scheduler:submit(Scheduler.job("selection-collection",1,token,function(pulse)
            local ids={};local read=SelectionRefs.each(refs)
            while true do local id=read();if not id then break end;ids[#ids+1]=id;pulse() end
            return ids
        end),function(ids,failure)
            if token~=self:_selectionToken() then return end
            if failure then self:_error("Collection",failure);return end
            self.collections[#self.collections+1]={id=self:_id("collection"),name=action.name,entityIds=ids,query=query,catalogSignature=signature}
            self.dirtyKinds.collections=true;self:publish()
        end)
    elseif kind=="inspect" then
        local entity=self:_selectedEntity(action.id) or selectable(self,action.id)
        if not entity then return false,"The selected entity is unavailable in this snapshot" end
        self.inspectEpoch=(self.inspectEpoch or 0)+1
        local epoch,queryEpoch=self.inspectEpoch,self.queryEpoch
        local selectedContext=self:_selectedContext(action.id)
        local heldInspector=self:_inspectedDetails(action.id)
        local row=selectedContext and self.selectedRows and self.selectedRows[action.id] or not selectedContext and self.resultRowsById and self.resultRowsById[action.id]
        local context=selectedContext or Query.contains(self.results,action.id) and Query.context(self.results) or heldInspector and heldInspector.context or {_catalog=Catalog.project(self.catalog)}
        if heldInspector and context==heldInspector.context then entity=heldInspector.inspector.entity;row=heldInspector.row end
        local queryBound=not selectedContext and not (heldInspector and context==heldInspector.context and context~=Query.context(self.results))
        self:_setEntityInspector(entity,row,context,action.matchedBy,action.evidence)
        if not row or row.detailsPending then
            local state=self:ensureSelectionDetails({action.id},function(ok,failure,found)
                if self.inspectEpoch~=epoch or queryBound and self.queryEpoch~=queryEpoch then return end
                if not ok then self._inspectorDetailRequest=nil;self.inspector.detailsPending=nil;self.inspector.detailsError=failure;self:_error("Inspector",failure);self:publish();return end
                local value=found[action.id]
                if value then
                    local detail=value.row
                    self._inspectorDetailRequest=nil
                    self:_setEntityInspector(selectable(self,action.id,value.context._catalog,{[action.id]=detail}),detail,value.context)
                    self:publish()
                end
            end)
            if state=="pending" then
                self.inspector.detailsPending=true
                self._inspectorDetailRequest={scope=self.scope.id,maps=self.scope.maps,epoch=self.selectionEpoch,policy=self.catalogLanes and self.catalogLanes.policy,
                    visibilityKey=self:_detailVisibilityKey(),inspector=self.inspector,result=queryBound and self.results or nil,queryEpoch=queryBound and queryEpoch or nil}
            end
        end
    elseif kind=="inspectRoad" then self.inspector={kind="road",road=action.road};self.inspectorLocation=nil
    elseif kind=="inspectLeg" then
        local found
        for _,leg in ipairs(self.calculation and self.calculation.legs or {}) do if leg.id==action.legId then found=leg end end
        if not found then return false,"Calculated leg unavailable" end
        self.inspector={kind="leg",leg=found};self.inspectorLocation=nil
    elseif kind=="inspectStop" then
        local found
        for _,stop in ipairs(self.plan and self.plan.stops or {}) do if stop.id==action.stopId then found=stop end end
        if not found then return false,"Route stop unavailable" end
        self.inspector={kind="stop",stop=found};self.inspectorLocation=nil
    elseif kind=="addWaypoint" or kind=="editWaypoint" then
        local fields,failure=normalizeWaypoint({id=action.id,name=action.name,note=action.note,tags=action.tags,
            collection=action.collection,visible=action.visible,point=action.point or self.telemetry and self.telemetry.position},self.scope.maps)
        if not fields then return false,failure end
        local id=action.id or self:_id("waypoint")
        if not id:find(":",1,true) then id="waypoint:"..id end
        local value=ownedWaypoint(fields,id,self.scope)
        local replaced=false
        for i,old in ipairs(self.waypoints) do if old.id==id then replaced=i; break end end
        if kind=="editWaypoint" and not replaced then return false,"Waypoint unavailable" end
        if not replaced and #self.waypoints>=10000 then return false,"Waypoint limit of 10000 reached. Export or remove waypoints before adding more." end
        if replaced then self.waypoints[replaced]=value else self.waypoints[#self.waypoints+1]=value end
        self.waypointRevision=self.waypointRevision+1
        self.dirtyKinds.waypoints=true; self:_privatePartitions(true); self:_queueIndex()
    elseif kind=="deleteWaypoint" then
        local found=false
        for i=#self.waypoints,1,-1 do if self.waypoints[i].id==action.id then table.remove(self.waypoints,i); found=true end end
        if not found then return false,"Waypoint unavailable" end
        self.waypointRevision=self.waypointRevision+1
        if self.inspector and self.inspector.kind=="entity" and self.inspector.entity.id==action.id then self.inspector=nil;self.inspectorLocation=nil end
        self.annotations[action.id]=nil; self.dirtyKinds.annotations=true
        if self.pendingSelection then self.pendingSelection.overrides[action.id]={selected=false}
        else self.selectionEpoch=(self.selectionEpoch or 0)+1 end
        SelectionRefs.remove(selectionRefs(self),action.id);self.selectedRows[action.id]=nil;self:_selectionPreview(); self.dirtyKinds.waypoints=true; self:_privatePartitions(true); self:_queueIndex()
    elseif kind=="createPlan" or kind=="addToPlan" then
        local targets={}
        for _,explicit in ipairs(action.targets or {}) do
            local p=copy(explicit.target or explicit.point)
            if not p or type(p.x)~="number" or type(p.y)~="number" then return false,"Choose valid location coordinates" end
            p.mapId=p.mapId or self.scope.maps
            local id=explicit.id or explicit.targetId
            local location,locationId,failure,source=routeLocation(self,id,p,explicit.locationId)
            if failure then return false,failure end
            local properties=location and location.properties or {}
            local sourceProperties=source and source.properties or {}
            targets[#targets+1]={targetId=id,locationId=locationId,name=explicit.label or explicit.name,point=p,
                approach=copy(explicit.approach or location and location.approach),approachReviewed=explicit.approach~=nil or nil,
                approachRequired=requiresApproach(location) or requiresApproach(source) or explicit.approachRequired,
                approachReason=properties.approachReason or sourceProperties.approachReason or explicit.approachReason}
        end
        if not action.targets and #(action.ids or {})+(action.ids and 0 or selectionRefs(self).count)>(self.settings["route.maxStops"] or 100)-(kind=="addToPlan" and self.plan and #self.plan.stops or 0) then return false,"Selection exceeds the route stop limit" end
        for _,entity in ipairs(not action.targets and selectedList(self,action.ids,self.settings["route.maxStops"] or 100) or {}) do
            local p=entityPoint(entity)
            if not p then return false,"Choose a location candidate for "..tostring(entity.name).." before routing" end
            local location,locationId,failure,source=routeLocation(self,entity.id,p)
            if failure then return false,failure end
            local properties=location and location.properties or {}
            local sourceProperties=source and source.properties or {}
            targets[#targets+1]={targetId=entity.id,locationId=locationId,name=entity.name,point=copy(p),approach=copy(location and location.approach or entity.approach),
                approachRequired=requiresApproach(location) or requiresApproach(source),
                approachReason=properties.approachReason or sourceProperties.approachReason}
        end
        if #targets==0 then return false,"Select at least one located destination" end
        if #targets+(kind=="addToPlan" and self.plan and #self.plan.stops or 0)>(self.settings["route.maxStops"] or 100) then return false,"Selection exceeds the route stop limit" end
        if kind~="addToPlan" then
            local valid,failure=self:_validateVehicle({settings=settingSnapshot(self.settings),vehicleProfile={preference=action.vehicle or "current"}})
            if not valid then return false,failure end
        end
        if kind=="addToPlan" and self.plan then
            local nextPlan=self.plan
            for _,target in ipairs(targets) do
                nextPlan,error=Routing.edit(nextPlan,{type="addStop",stop={target=target.point,targetId=target.targetId,label=target.name,approach=target.approach,
                    locationId=target.locationId,approachRequired=target.approachRequired,approachReason=target.approachReason,approachReviewed=target.approachReviewed}})
                if not nextPlan then return false,error end
            end
            self:_rememberPlan();self.plan=nextPlan
        else
            local origin=copy(action.origin or {mode="current"})
            origin.point=origin.point or copy(self.telemetry and self.telemetry.position)
            if origin.point then origin.point.mapId=origin.point.mapId or self.scope.maps end
            local preferences=settingSnapshot(self.settings)
            preferences.objective=action.objective or self.settings["route.objective"]
            preferences.returnToOrigin=action.returnToOrigin==true
            local nextPlan,failure=Routing.newPlan(targets,origin,preferences,self.scope)
            if not nextPlan then return false,failure end
            self:_rememberPlan();self.plan=nextPlan
            self.plan.id=self:_id("plan"); self.plan.created=self.bridge:clock().wallMs; self.plan.modified=self.plan.created
            self.plan.vehicleProfile={preference=action.vehicle or "current"}; self:_setExecution(nil)
        end
        self.mode="Plan"; self:_markPlan()
        if self.settings["route.order"]=="preview_optimization" then self.optimizeAfterCalculation=self.plan.revision end
        self:calculate(nil,false)
    elseif kind=="editPlan" or kind=="previewEdit" then
        if not self.plan and not (kind=="previewEdit" and action.previewId and self.preview and self.preview.plan) then return false,"Create a route first" end
        local base=self.plan
        if action.previewId then
            local preview=self.preview
            local request=self.routeRequests and self.routeRequests["route-preview"]
            if kind~="previewEdit" or not preview or preview.id~=action.previewId or preview.kind~="edit" and preview.kind~="load" and preview.kind~="append"
                or preview.inputPlanId~=(self.plan and self.plan.id) or preview.inputRevision~=(self.plan and self.plan.revision)
                or preview.inputWorld~=self.scope.id or preview.inputMaps~=self.scope.maps or preview.inputRules~=self.scope.rules
                or preview.status=="stale" or request and not self:_routeRequestCurrent(request)
                or preview.inputGraph and (not self.graph or preview.inputGraph~=self.graph.signature)
                or preview.inputContext and preview.inputContext~=self:_routingSignature(nil,preview.plan) then
                return false,"This route preview changed. Reopen the edit before reordering it."
            end
            base=preview.plan
        end
        local edit=copy(action.edit)
        if type(edit)~="table" then return false,"Choose a route edit" end
        if edit.type=="updateStop" then
            local changes=edit.changes or edit.values or {}
            for _,field in ipairs({"target","approach"}) do if changes[field] then changes[field].mapId=changes[field].mapId or self.scope.maps end end
        end
        local plan,failure=Routing.edit(base,edit)
        if not plan then return false,failure end
        local valid,vehicleFailure=self:_validateVehicle(plan)
        if not valid then return false,vehicleFailure end
        if kind=="previewEdit" then
            if action.previewId and self.preview.kind~="edit" then return self:_stagePlanPreview(plan,self.preview.kind,self.preview.warnings,self.preview.sourceScope,self.preview.imported,true) end
            return self:calculate(action.scope,true,plan)
        end
        self:_rememberPlan(); self.plan=plan; self:_markPlan(); self:calculate(action.scope,false)
    elseif kind=="chooseDeparture" or kind=="inspectDeparture" or kind=="cancelDeparture" then
        local request=self:_departureRequest(action.requestId)
        if not request then return false,"This departure choice expired. Calculate the route again." end
        if kind=="cancelDeparture" then
            self.scheduler:cancel(request.key); self:_discardRouteRequest(request)
            if request.previewId then self.preview=nil; self.resumePreview=nil end
            self.status="Departure selection cancelled. Guidance remains paused when the route needs review."
        else
            if not self:_departureCurrent(request) then
                self:_discardRouteRequest(request); self:publish(); return false,"Departure changed. Calculate again from the current origin."
            end
            local departure=request.departure; local candidate
            for _,row in ipairs(departure.candidates) do if row.id==action.candidateId then candidate=row; break end end
            if not candidate then return false,"Choose a current departure candidate" end
            if kind=="inspectDeparture" then
                self.inspector={kind="road",departureId=departure.id,road={id=candidate.roadId,label=candidate.label,geometry=copy(candidate.segment)}}
                self.inspectorLocation=nil
            else
                if departure.overflow then return false,departure.reason end
                local receipt=copy(candidate)
                receipt.candidateId=candidate.id; receipt.id=nil; receipt.segment=nil
                for _,field in ipairs({"origin","originKind","planId","planRevision","graphSignature","contextSignature"}) do receipt[field]=copy(departure[field]) end
                request.departureReceipt=receipt
                if self.inspector and self.inspector.departureId==departure.id then self.inspector=nil end
                return self:calculate(request.scope,request.preview,request.candidate,request)
            end
        end
    elseif kind=="clearDeparture" then
        local preview=action.previewId and self.preview
        if action.previewId and (not preview or preview.id~=action.previewId) then return false,"This route preview changed" end
        local calculation=preview and preview.calculation or self.calculation
        if not calculation or calculation.signature~=action.calculationSignature or not calculation.departureReceipt then return false,"This departure choice changed" end
        calculation.departureReceipt=nil
        if preview then
            local details={}
            for _,field in ipairs({"kind","warnings","sourceScope","imported","edited","reconciliation","summary"}) do details[field]=preview[field] end
            if preview.kind=="resume" then details.execution=self.resumePreview and self.resumePreview.execution end
            return self:calculate(preview.scope,true,preview.plan,nil,false,details)
        end
        return self:calculate(self.execution and {kind="remaining"} or nil,false)
    elseif kind=="calculate" then
        if action.previewId then
            local preview=self.preview
            if not preview or preview.id~=action.previewId or preview.kind~="load" and preview.kind~="append" then return false,"This route preview changed" end
            return self:_stagePlanPreview(copy(preview.plan),preview.kind,preview.warnings,preview.sourceScope,preview.imported,preview.edited)
        end
        return self:calculate(action.scope,action.preview==true)
    elseif kind=="resolvePreviewCoordinate" then
        local preview=self.preview
        if not preview or preview.id~=action.previewId or preview.kind~="load" and preview.kind~="append"
            or preview.inputRevision~=(self.plan and self.plan.revision) or preview.inputPlanId~=(self.plan and self.plan.id)
            or preview.inputWorld~=self.scope.id or preview.inputMaps~=self.scope.maps or preview.inputRules~=self.scope.rules then return false,"This route preview changed" end
        local issue=(preview.coordinateIssues or {})[action.issueIndex]
        if not issue then return false,"Choose an unresolved coordinate" end
        local candidate=copy(preview.plan)
        if issue.kind=="roadAnchor" then
            if not Json.isDataTable(action.anchor) then return false,"Choose an active road interval" end
            for _,road in ipairs(candidate.roads) do if road.id==issue.roadId then road.anchor=copy(action.anchor); road.bound=nil; road.binding="needs_review" end end
        elseif issue.kind=="block" then
            if not Json.isDataTable(action.block) then return false,"Choose the closure geometry in current map coordinates" end
            candidate.blocks[issue.blockIndex]=copy(action.block); candidate.blocks[issue.blockIndex].mapId=self.scope.maps
        else
            local value,reason=normalizeWaypoint({name="Reviewed route coordinate",point=action.point},self.scope.maps)
            if not value then return false,reason end
            if issue.kind=="origin" then candidate.origin.point=value.point
            else for _,stop in ipairs(candidate.stops) do if stop.id==issue.stopId then stop[issue.kind=="stopTarget" and "target" or "approach"]=value.point end end end
        end
        candidate.revision=candidate.revision+1
        return self:_stagePlanPreview(candidate,preview.kind,preview.warnings,preview.sourceScope,preview.imported,true)
    elseif kind=="reviewResume" then
        if not self.plan then return false,"Create a route first" end
        local execution,summary=Navigation.reconcile(self.execution,self.plan,self.scope)
        if not execution then return false,summary end
        return self:calculate({kind="remaining"},true,copy(self.plan),nil,false,{kind="resume",execution=execution,reconciliation=summary,
            summary="Review preserved and reset trip progress. Apply keeps guidance paused. Resume separately from the current position."})
    elseif kind=="cancelPreview" then
        if action.previewId and (not self.preview or self.preview.id~=action.previewId) then return false,"This route preview changed" end
        self.scheduler:cancel("route-preview"); self.preview=nil; self.resumePreview=nil
        if self.routeRequests then self.routeRequests["route-preview"]=nil end
        self:_releaseGraphPriority()
    elseif kind=="applyPreview" then
        local preview=self.preview
        if not preview or preview.id~=action.previewId or preview.status~="ready" then return false,"No ready route preview" end
        if preview.inputRevision~=(self.plan and self.plan.revision) or preview.inputPlanId and preview.inputPlanId~=(self.plan and self.plan.id)
            or preview.inputWorld and preview.inputWorld~=self.scope.id or preview.inputMaps and preview.inputMaps~=self.scope.maps
            or preview.inputRules and preview.inputRules~=self.scope.rules or preview.inputGraph and (not self.graph or preview.inputGraph~=self.graph.signature) then return false,"The route changed while this preview was running" end
        if preview.inputContext and preview.inputContext~=self:_routingSignature(nil,preview.plan) then return false,"Vehicle or routing context changed. Recalculate this preview." end
        if preview.calculation and preview.calculation.departureReceipt and not Routing.departureCurrent(self.graph,preview.plan,self:_departureContext(preview.plan,
            {details=preview.kind=="resume" and {execution=self.resumePreview and self.resumePreview.execution} or nil}),preview.calculation.departureReceipt) then
            preview.status="stale"; preview.calculation.departureReceipt=nil; self:publish()
            return false,"Departure changed. Recalculate this preview before applying."
        end
        local valid,vehicleFailure=self:_validateVehicle(preview.plan)
        if not valid then return false,vehicleFailure end
        if preview.kind=="load" or preview.kind=="append" then
            if #self:_planCoordinateIssues(copy(preview.plan),preview.sourceScope)>0 or not preview.calculation or not preview.calculation.feasible then return false,"Resolve coordinates and calculate current feasibility before applying this route" end
        elseif preview.kind=="resume" then
            local staging=self.resumePreview
            if not staging or staging.id~=preview.id or staging.input~=Json.encode(Navigation.serialize(self.execution)) then return false,"Trip progress changed. Review it again before applying." end
            self:_setExecution(staging.execution); self.calculation=preview.calculation; self.preview=nil; self.resumePreview=nil
            self.guidance=nil; self:publish(); return true
        end
        self:_rememberPlan(); self.plan=preview.plan; self.calculation=preview.calculation
        self:_markPlan(true)
        if preview.kind=="load" then self:_setExecution(nil); self.guidance=nil; self.planDirty=preview.imported==true or preview.edited==true
        elseif preview.kind=="append" then self:calculate(nil,false) end
    elseif kind=="undo" or kind=="redo" then
        local from=kind=="undo" and self.undoStack or self.redoStack
        local to=kind=="undo" and self.redoStack or self.undoStack
        local saved=table.remove(from)
        if not saved then return false,"No route edit to "..kind end
        if self.plan then to[#to+1]={plan=copy(self.plan),calculation=self.calculation,departureResolved=self.calculation and self.calculation.departureReceipt~=nil,dirty=self.planDirty==true} end
        local hadDeparture=saved.departureResolved or saved.calculation and saved.calculation.departureReceipt~=nil
        self.plan=saved.plan; self.calculation=saved.calculation; self:_markPlan()
        self.planDirty=saved.dirty~=false or not matchesNamedPlan(self.plan,self.library)
        if hadDeparture or not self.calculation or not self.graph or self.calculation.graphSignature~=self.graph.signature
            or self.calculation.contextSignature~=self:_routingSignature(nil,self.plan) then self:calculate(nil,false) end
    elseif kind=="optimize" then
        if not self.plan or not self.graph then return false,"Create and calculate a route first" end
        return self:calculate(nil,true,nil,nil,true)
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
    elseif kind=="appendPlan" then
        if not self.plan then return false,"Create a route before adding stops from a saved route" end
        local saved
        for _,value in ipairs(self.library) do if value.id==action.planId then saved=value; break end end
        if not saved then return false,"Saved route unavailable" end
        local valid,failure=Routing.validatePlan(saved)
        if not valid then return false,failure end
        if #self.plan.stops+#saved.stops>(self.settings["route.maxStops"] or 100) or #self.plan.stops+#saved.stops>300 then return false,"Appending this route exceeds the stop limit" end
        if #self.plan.roads+#saved.roads>256 then return false,"Appending this route exceeds the road choice limit" end
        local candidate=copy(self.plan); local ids={}; local warnings={}; local used={[candidate.id]=true}
        if self.plan.scope and self.plan.scope.maps==self.scope.maps then
            for _,road in ipairs(candidate.roads) do road.anchor.mapSignature=road.anchor.mapSignature or self.scope.maps end
            for _,block in ipairs(candidate.blocks or {}) do block.mapId=block.mapId or self.scope.maps end
        end
        for _,stop in ipairs(candidate.stops) do used[stop.id]=true end
        for _,road in ipairs(candidate.roads) do used[road.id]=true end
        local function fresh(prefix)
            local id
            repeat id=self:_id(prefix) until not used[id]
            used[id]=true; return id
        end
        local connector=(candidate.stops[#candidate.stops] or {}).id or "origin"
        for _,stop in ipairs(saved.stops) do ids[stop.id]=fresh("appended-stop") end
        for _,stop in ipairs(saved.stops) do
            local value=copy(stop); value.id=ids[stop.id]
            for i,dependency in ipairs(value.dependsOn or {}) do value.dependsOn[i]=ids[dependency] end
            candidate.stops[#candidate.stops+1]=value
        end
        for _,road in ipairs(saved.roads) do
            local value=copy(road); value.id=fresh("appended-road")
            value.fromStopId=(road.fromStopId or "origin")=="origin" and connector or ids[road.fromStopId] or road.fromStopId
            value.toStopId=ids[road.toStopId] or fresh("appended-unresolved-stop")
            value.bound=nil; value.binding="needs_review"
            if (road.fromStopId or "origin")=="origin" then
                value.reviewReason="The saved origin road now belongs to the connector into the appended stops. Review its geographic intent."
                warnings[#warnings+1]=value.reviewReason
            elseif not ids[road.toStopId] then
                value.reviewReason="The saved return-to-origin road is retained without a matching appended origin. Choose its owning stop relation."
                warnings[#warnings+1]=value.reviewReason
            end
            candidate.roads[#candidate.roads+1]=value
        end
        if saved.settings.returnToOrigin then warnings[#warnings+1]="The saved return-to-origin setting does not replace this draft's origin or round-trip setting." end
        if saved.scope and saved.scope.maps~=self.scope.maps then warnings[#warnings+1]="Map configuration differs. Review appended targets and road anchors." end
        candidate.revision=self.plan.revision+1; candidate.modified=self.bridge:clock().wallMs
        valid,failure=Routing.validatePlan(candidate); if not valid then return false,failure end
        self.scheduler:cancel("route-preview")
        if self.routeRequests then self.routeRequests["route-preview"]=nil end
        return self:_stagePlanPreview(candidate,"append",warnings,saved.scope)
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
            if loadSettings=="current" then candidate.settings=currentPlanSettings(candidate.settings,self.settings) end
            local valid,failure=self:_validateVehicle(candidate)
            if not valid then return false,failure end
            local warnings={}
            if candidate.scope and candidate.scope.maps~=self.scope.maps then warnings[#warnings+1]="Map configuration differs. Review incompatible coordinates and road anchors." end
            if candidate.scope and candidate.scope.mods~=self.scope.mods then warnings[#warnings+1]="Mod configuration differs. Targets and road coverage may have changed." end
            if candidate.scope and candidate.scope.rules~=self.scope.rules then warnings[#warnings+1]="Current rules differ from the saved route. Feasibility uses current restrictions." end
            if candidate.scope and candidate.scope.id~=self.scope.id then warnings[#warnings+1]="This is a template from another profile. Trip progress and observations are not imported." end
            return self:_stagePlanPreview(candidate,"load",warnings,candidate.scope,false,not samePlanValue(candidate.settings,saved.settings))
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
        local departureRequest=self.routeRequests and self.routeRequests["route-calculate"]
        if departureRequest and departureRequest.phase=="departure" and self:_departureCurrent(departureRequest) then
            departureRequest.startTrip=copy(action); self.status="Choose a departure road to continue the requested trip."; self:publish(); return true
        end
        if not self.calculation or not self.graph or self.graphBuild or self.roadLoadPending or self.roadInputs~=self.roadGeometrySignature then
            local queued,reason=self:calculate(nil,false)
            if not queued then return false,reason end
            self.routeRequests["route-calculate"].startTrip=copy(action)
            self.status="Trip requested; waiting for the route calculation"
            self:publish(); return true
        end
        local tripOrigin=mode~="resume" and self:context(nil,self.bridge:telemetry()).position or nil
        local execution,failure=Navigation.start(self.plan,self.calculation,self.scope,{kind=mode,stopId=action.stopId,id=self:_id("trip"),tripOrigin=tripOrigin},self.execution)
        if not execution then return false,failure end
        self:_setExecution(execution)
        if mode~="resume" then self.execution.startedGameHours=self.bridge:clock().gameHours end
        self.execution.status="paused"; self.pendingTrip=self.execution.id
        self.mode="Navigate"
        local queued,reason=self:calculate({kind="remaining"},false)
        if not queued then self.pendingTrip=nil; return false,reason end
        local request=self.routeRequests and self.routeRequests["route-calculate"]
        if request then request.tripAction=copy(action) end
    elseif kind=="pauseTrip" then
        self.pendingTrip=nil
        local request=self.routeRequests and self.routeRequests["route-calculate"]
        if request then request.startTrip=nil; request.tripAction=nil; request.tripId=nil end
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
        local scope=action.scope or "global"
        if not self.prefs[scope] then return false,"Unknown settings scope" end
        local allowed=false
        for _,candidate in ipairs(Settings.allowedScopes(action.key)) do if candidate==scope then allowed=true end end
        if not allowed then return false,"This setting does not support the "..scope.." scope" end
        if kind=="resetSetting" then self.prefs[scope][action.key]=nil
        else
            local ok,failure=Settings.validate(action.key,action.value,self.settings)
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
        if action.enabled~=nil then config.enabled=action.enabled end
        if action.allDomains then config.domains=nil
        elseif action.domains~=nil then config.domains=copy(action.domains) end
        if action.allRegions then config.regions=nil
        elseif action.regions~=nil then config.regions=copy(action.regions) end
        for _,key in ipairs({"policy","intervalHours","precedence","fieldPrecedence"}) do
            if action[key]~=nil then config[key]=copy(action[key]) end
        end
        local normalized,policyError=SourcePolicy.normalize(config,self.settings["providers.precedence"])
        if not normalized then return false,policyError end
        config=normalized
        self.sourceConfig[action.sourceId]=config
        local previous=self.packPartitions[action.sourceId]
        if previous and #(previous.roads or {})>0 then
            for _,key in ipairs({"route-graph","route-calculate","route-preview"}) do self.scheduler:cancel(key) end
            self.roadRequest=(self.roadRequest or 0)+1;self.routeRequests={};self.pendingTrip=nil
            Routing.releaseGraph(self.graph)
            self.graph=nil;self.graphBuild=nil;self.graphInput=nil;self.graphRoadIds=nil;self.graphSource=nil;self.graphGeometry=nil
            self.roads={};self.roadsById={};self.roadSpatial={cellSize=1024,cells={}}
            self.calculation=nil;self.preview=nil
            if self.execution then
                self.execution.status="paused";self.execution.pauseReason="Source road applicability changed";self.dirtyKinds.execution=true
            end
        end
        self.packPartitions[action.sourceId]=nil
        self.packRoads={}
        for _,partition in pairs(self.packPartitions) do
            for _,road in ipairs(partition.roads or {}) do self.packRoads[#self.packRoads+1]=road end
        end
        self.bindingsInput=nil;self.boundPackPartitions=nil;self.scheduler:cancel("location-bindings")
        self:_refreshLocationBindings();self:_mergeRoads()
        if action.enabled and not source.localData then
            self.prefs.world["providers.enabled"]=true
            self.settings,self.settingOrigins,self.settingErrors=Settings.resolve(self.prefs.global,self.prefs.world,self.prefs.session)
            self.dirtyKinds.settings=true
        end
        self.dirtyKinds.sources=true; self:refreshSources("manual",{action.sourceId})
    elseif kind=="refreshSources" then self:refreshSources(action.revalidate and "revalidate" or "manual",action.sourceIds or action.sourceId and {action.sourceId})
    elseif kind=="rebuildLocal" then
        local admitted,failure=self:_nativeRefreshAdmission()
        if not admitted then self.status=failure;self:publish();return false,failure end
        for _,key in ipairs({"route-calculate","route-preview"}) do
            local request=self.routeRequests and self.routeRequests[key]
            if request then self.scheduler:cancel(key); self:_discardRouteRequest(request) end
        end
        self.bridge.mapRevision=self.bridge.mapRevision+1
        self:_queueLocalCatalog()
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
        for i,source in ipairs(self.sources) do
            if not self.packCache[source.id] then
                if source.rejectedSource then source=source.rejectedSource; self.sources[i]=source end
                source.retainedSnapshot=nil
                for _,key in ipairs({"coverage","contentHash","checkedAtMs","lastAttemptAtMs","recordCount","relationCount","roadCount"}) do source[key]=nil end
                if source.accessStatus=="approved" and type(source.manifest)=="table" then
                    for _,key in ipairs({"lineageId","datasetVersion","attribution","license"}) do source[key]=source.manifest[key] end
                    source.datasetDate=source.manifest.effectiveDate
                end
            end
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
        local ast,failure
        if action.ast~=nil then
            local text;text,failure=Query.format(action.ast);if text then ast=copy(action.ast) end
        elseif action.text==nil and self.queryAst then ast=copy(self.queryAst)
        else ast,failure=Query.parse(action.text or self.queryText) end
        if not ast then return false,failure end
        if not waypointText(action.name,256,true) then return false,"Enter a saved search name within 256 bytes" end
        local requestedScope=action.scope
        if requestedScope==nil then requestedScope=self.queryScope end
        local scope,scopeError=self:_queryScope(requestedScope,ast)
        if not scope then return false,scopeError end
        self.searches[#self.searches+1]={id=self:_id("search"),name=action.name,text=Query.format(ast),ast=ast,scope=scope,
            applicability=self:_queryApplicability(),signature=self.catalog.signature}
        self.dirtyKinds.searches=true
    elseif kind=="loadSavedQuery" then return self:loadSavedQuery(action.id)
    elseif kind=="cancelSavedQuery" then self.savedQueryPreview=nil;self._savedQueryStaging=nil
    elseif kind=="confirmSavedQuery" then
        local staging=self._savedQueryStaging
        if not staging or staging.id~=action.id then return false,"Saved search preview is unavailable" end
        if not samePlanValue(staging.applicability,self:_queryApplicability()) then
            self:loadSavedQuery(action.id);return false,"Applicability changed again. Review the updated saved search preview."
        end
        local present=false
        for _,saved in ipairs(self.searches) do if saved==staging.saved then present=true end end
        if not present then return false,"Saved search changed while its preview was open" end
        local scope,scopeError=self:_queryScope(action.scope or staging.scope,staging.ast)
        if not scope then return false,scopeError end
        self.savedQueryPreview=nil;self._savedQueryStaging=nil
        return self:runQuery(Query.format(staging.ast),scope,staging.ast)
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
        if action.kind=="recovery" then
            local record=self.recovery[action.record]
            if not record then return false,"Recovery record unavailable" end
            local original
            if record.raw then
                original=Json.array()
                local first=1
                while first<=#record.raw do
                    local last=math.min(first+8191,#record.raw)
                    if Text.nativeUtf16 then
                        local unit=record.raw:byte(last)
                        if unit and unit>=55296 and unit<=56319 then last=last+1 end
                    else
                        local unit=record.raw:byte(last+1)
                        while unit and unit>=128 and unit<=191 do last=last+1; unit=record.raw:byte(last+1) end
                    end
                    original[#original+1]=record.raw:sub(first,last); first=last+1
                end
            end
            self.exportText,error=self.storage:export({schema=1,kind="recovery",record=action.record,state=record.state,
                payload=record.value,originalText=original,originalTextEncoding=original and "utf8" or nil},{})
            if not self.exportText then return false,error or "Recovery data is unavailable" end
            self:publish(); return true
        elseif action.kind=="plan" then
            if action.target=="saved" or action.id and (not self.plan or action.id~=self.plan.id) and action.target~="draft" then
                for _,plan in ipairs(self.library) do if plan.id==action.id then value=plan; break end end
            else value=self.plan end
            if not value then return false,"No route to export" end
            value={schema=1,kind="plan",plan=value,execution=action.includeExecution and Navigation.compatible(self.execution,value,self.scope) and Navigation.serialize(self.execution) or nil}
        elseif action.kind=="waypoints" then value={schema=1,kind="waypoints",records=Json.array(copy(self.waypoints))}
        elseif action.kind=="settings" then value={schema=1,kind="settings",values=self.settings}
        else return false,"Unsupported export kind" end
        local redaction=copy(action.redaction or {}); redaction.names=redaction.privateNames==true
        if redaction.profile==nil then redaction.profile=self.settings["privacy.redactExport"] end
        self.exportText,error=self.storage:export(value,redaction)
        if not self.exportText then return false,error end
    elseif kind=="import" then
        if (action.apply or action.cancel) and action.previewId and (not self.importPreview or self.importPreview.id~=action.previewId) then
            return false,"This import preview changed. Review the current import before applying or cancelling it."
        end
        if action.cancel then self.scheduler:cancel("import-stage"); self.importPreview=nil; self._importStaging=nil
        elseif action.apply then
            local preview=self._importStaging
            if not preview or preview.summary~=self.importPreview or preview.kind~=action.kind or preview.scopeId~=self.scope.id
                or preview.maps~=self.scope.maps or preview.summary.status~="ready" then
                return false,"Validate an import and wait until it is ready before applying it"
            end
            if preview.kind=="plan" then
                local plan=copy(preview.value.plan or preview.value)
                local valid,reason=self:_validateVehicle(plan)
                if not valid then return false,reason end
                plan.id=self:_id("plan")
                local accepted,reason=self:_stagePlanPreview(plan,"load",preview.summary.warnings,plan.scope,true)
                if not accepted then return false,reason end
            elseif preview.kind=="waypoints" then
                if #self.waypoints+#preview.value.records>10000 then return false,"Waypoint import exceeds the limit of 10000" end
                if #preview.value.records>128 or #self.waypoints>128 then return self:_applyWaypointImport(preview) end
                local waypoints,ids={},{}
                for _,value in ipairs(self.waypoints) do waypoints[#waypoints+1]=value; ids[value.id]=true end
                for _,value in ipairs(preview.value.records) do
                    local id
                    repeat id="waypoint:"..self:_id("imported") until not ids[id]
                    ids[id]=true; waypoints[#waypoints+1]=ownedWaypoint(value,id,self.scope)
                end
                self.waypoints=waypoints; self.waypointRevision=self.waypointRevision+1
                self.dirtyKinds.waypoints=true; self:_privatePartitions(true); self:_queueIndex()
            else
                local valid,failure=validatedSettings(self,preview.value.values)
                if not valid then return false,failure end
                local changed={}
                for key,value in pairs(preview.value.values) do
                    local target=key=="privacy.profile" and self.prefs.global or self.prefs.world
                    target[key]=value; changed[key]=true
                end
                self:_settingsChanged(changed)
                if changed["privacy.profile"] and self.globalStore then self:_save("settings",{schema=1,values=self.prefs.global},self.globalStore) end
                self.dirtyKinds.settings=true
            end
            self.importPreview=nil; self._importStaging=nil
        else
            self.scheduler:cancel("import-stage"); self.importPreview=nil; self._importStaging=nil
            local importKind=action.kind or "plan"
            if type(action.text)=="string" and #action.text>16384 then return self:_beginImport(action.text,importKind) end
            local value,failure,status=self.storage:import(action.text,importKind)
            if not value then return false,failure end
            if status.readOnly then
                self.recovery["import:"..importKind]={value=value,raw=action.text,state="future"}
                self:publish(); return false,"This import uses a future schema. Recovery export is available."
            end
            if not Json.isDataTable(value) or Json.isArray(value) or value.schema~=1 or value.kind~=nil and value.kind~=importKind then
                return false,"Invalid import schema or kind"
            end
            if importKind=="plan" then
                local valid,reason=Routing.validatePlan(value.plan or value)
                if not valid then return false,reason end
                valid,reason=self:_validateVehicle(value.plan or value)
                if not valid then return false,reason end
            elseif importKind=="waypoints" then
                if not waypointArray(value.records,10000) then return false,"Invalid waypoint import list" end
                if #self.waypoints+#value.records>10000 then return false,"Waypoint import exceeds the limit of 10000" end
                local records,ids=Json.array(),{}
                for _,item in ipairs(value.records) do
                    local normalized,reason=normalizeWaypoint(item,self.scope.maps)
                    if not normalized then return false,reason end
                    if item.id and ids[item.id] then return false,"Duplicate waypoint import ID" end
                    if item.id then ids[item.id]=true end
                    records[#records+1]=normalized
                end
                value={schema=1,kind=importKind,records=records}
            elseif importKind=="settings" then
                if not Json.isDataTable(value.values) or Json.isArray(value.values) then return false,"Invalid settings import" end
                local valid,reason=validatedSettings(self,value.values)
                if not valid then return false,reason end
            else return false,"Unsupported import kind" end
            self.importPreview={id=self:_id("import"),kind=importKind,status="ready",
                summary="Validated "..importKind.." data. Apply explicitly to import it.",warnings={"Imported observations and trip progress are not activated."}}
            self._importStaging={summary=self.importPreview,kind=importKind,scopeId=self.scope.id,maps=self.scope.maps,value=value}
        end
    elseif kind=="forgetProfile" then
        if not action.confirm then return false,"Confirm forgetting this private profile" end
        self.selectionEpoch=(self.selectionEpoch or 0)+1; self.pendingSelection=nil
        self.queryEpoch=(self.queryEpoch or 0)+1; self.searchPending=false
        self.routeRequests={}; self.pendingTrip=nil
        self:_releaseGraphPriority()
        for _,key in ipairs({"selection","selection-details","selection-prepare","query-page","search","catalog-private","catalog-public","catalog-compose","route-calculate","route-preview","import-stage","private-snapshot"}) do self.scheduler:cancel(key) end
        self.importPreview=nil; self._importStaging=nil
        self.savedQueryPreview=nil;self._savedQueryStaging=nil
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
        self.bridge:endInspection("explicit_private_learning_reset");self.memory:resetLearning()
        self.bridge:releaseInspectionBindings({})
        self.travelModel=nil; self.travelRate=nil; self.revisitModel=nil
        if self.travel then self.travel:reset() end
        for _,record in pairs(self.memory.state.containers) do record.forecasts={}; record.needsForecast=true end
        self.dirtyKinds.memory=true; self.dirtyKinds.learning=true
    elseif kind=="pinSelection" or kind=="batchTag" then
        local requested=action.ids
        if kind=="pinSelection" and (requested and #requested or selectionRefs(self).count)>100 then return false,"Pin at most 100 selected locations per batch" end
        if kind=="batchTag" and not requested then
            local refs=selectionRefs(self)
            local token=self:_selectionToken()
            local tags=copy(action.tags or {})
            self.scheduler:submit(Scheduler.job("selection-tags",1,token,function(pulse)
                local updates={};local read=SelectionRefs.each(refs)
                while true do
                    local id,context=read();if not id then break end
                    local entity=self:_selectedEntity(id) or Catalog.resolve(context._catalog,id)
                    if entity then
                        local value=copy(self.annotations[id] or {kind=entity.kind,name=entity.name},nil,pulse)
                        value.tags=copy(tags,nil,pulse);updates[id]=value
                    end
                    pulse()
                end
                return updates
            end),function(updates,failure)
                if token~=self:_selectionToken() then return end
                if failure then self:_error("Tags",failure);return end
                for id,value in pairs(updates) do self.annotations[id]=value end
                self.dirtyKinds.annotations=true;self:_privatePartitions(true);self:_queueIndex();self:publish()
            end)
            self:publish();return true
        end
        local entities=selectedList(self,requested)
        local chosen={}
        if kind=="pinSelection" and action.pinned~=false then
            local locations={}
            if action.locations~=nil then
                if not Json.isDataTable(action.locations) or action.locations==Json.null or #action.locations>100 then return false,"Choose at most 100 explicit pin locations" end
                local count=0
                for key in pairs(action.locations) do
                    if type(key)~="number" or key%1~=0 or key<1 or key>100 then return false,"Invalid pin location list" end
                    count=count+1
                end
                if count~=#action.locations then return false,"Invalid pin location list" end
                for _,location in ipairs(action.locations) do
                    if type(location)~="table" or type(location.id)~="string" or locations[location.id] then return false,"Choose one explicit location per selected entity" end
                    locations[location.id]=location
                end
            end
            if #entities~=(requested and #requested or selectionRefs(self).count) then return false,"A requested pin entity is unavailable in its snapshot" end
            local ids={}
            for _,entity in ipairs(entities) do
                if ids[entity.id] then return false,"Choose distinct pin entity IDs" end
                ids[entity.id]=true
                local explicit=locations[entity.id]
                local p=explicit and (explicit.point or explicit.target) or entityPoint(entity)
                if not p then return false,"Choose a location candidate before pinning "..tostring(entity.name) end
                local normalized,failure=normalizeWaypoint({name="Pinned location",point=p},self.scope.maps)
                if not normalized then return false,failure end
                p=normalized.point
                local _,locationId,error=routeLocation(self,entity.id,p,explicit and explicit.locationId)
                if error then return false,error end
                chosen[entity.id]={point=p,locationId=locationId}
            end
            for id in pairs(locations) do if not ids[id] then return false,"An explicit pin location is outside this selected batch" end end
        end
        for _,entity in ipairs(entities) do
            local value=copy(self.annotations[entity.id] or {kind=entity.kind,name=entity.name})
            if kind=="pinSelection" then
                value.pinned=action.pinned~=false
                if value.pinned then value.point=copy(chosen[entity.id].point);value.locationId=chosen[entity.id].locationId end
            else value.tags=copy(action.tags or {}) end
            self.annotations[entity.id]=value
        end
        self.dirtyKinds.annotations=true; self:_privatePartitions(true); self:_queueIndex()
    elseif kind=="compareSelection" then
        if selectionRefs(self).count>100 then return false,tostring(selectionRefs(self).count).." selected results exceed the comparison limit of 100. Select at most 100 results to compare." end
        self.comparison={}
        for _,entity in ipairs(selectedList(self,nil,100)) do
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
    self.bridge:endInspection("shutdown")
    if not self.recovery.memory then
        self.memory:invalidateForecasts("shutdown");self.dirtyKinds.memory=true
    end
    self:flush()
    for _=1,4096 do if #self.scheduler.jobs==0 then break end; self.scheduler:tick(10,8192) end
    if #self.scheduler.jobs>0 then self:_error("Save","Shutdown work limit reached before all private records were saved") end
    self.scheduler:shutdown(); self.bridge:shutdown(); self.running=false
    if self.graph then Routing.releaseGraph(self.graph); self.graph=nil end
end

App.copy=copy
return App
