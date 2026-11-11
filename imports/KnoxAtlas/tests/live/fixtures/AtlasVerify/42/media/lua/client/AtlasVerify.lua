local Json=require "KnoxAtlas/Json"
local Subject=require "AtlasVerifySubject"
local last=0
local failureSeen
local Scheduler=require "KnoxAtlas/Scheduler"
local Catalog=require "KnoxAtlas/Catalog"
local BuiltinSnapshots=require "KnoxAtlas/BuiltinSnapshots"
local metrics={}
local instrumentedApp,watchedSearch,lastTextAt
local exportState="disabled"

local function writeReport(path,value)
    local text,failure=Json.encode(value,{maxBytes=1048576,maxNodes=50000})
    if not text then error(failure) end
    local writer=getFileWriter(path,true,false)
    if writer then writer:write(text); writer:close() end
end

local function instrument(app)
    if instrumentedApp~=app then
        instrumentedApp=app; watchedSearch=nil; lastTextAt=nil
        local submit=app.scheduler.submit
        app.scheduler.submit=function(scheduler,job,completed,progressed)
            if job.key~="search" then return submit(scheduler,job,completed,progressed) end
            local measure={query=app.queryText,startedAtMs=getTimestampMs(),lastTextAtMs=lastTextAt,nativePending=app.nativePending,
                entities=Catalog.count(app.catalog),backgroundExport=exportState=="running",errors=0}
            metrics[#metrics+1]=measure
            if #metrics>24 then table.remove(metrics,1) end
            local step=job.step
            job.step=function(budget,frameBudget)
                local result=step(budget,frameBudget)
                if result.result and result.result.rows and #result.result.rows>0 and not measure.firstUsefulAvailableAtMs then measure.firstUsefulAvailableAtMs=getTimestampMs() end
                return result
            end
            return submit(scheduler,job,function(result,error)
                if completed then completed(result,error) end
                measure.finishedAtMs=getTimestampMs(); measure.error=error; measure.errors=error and 1 or 0
                measure.published=app.results==result; measure.publishedAtMs=measure.published and (measure.publishedAtMs or getTimestampMs()) or nil
                measure.firstId=result and result.rows and result.rows[1] and result.rows[1].id
                measure.rows=result and #(result.rows or {}); measure.total=result and result.total; measure.unknown=result and result.unknown
                measure.operations=result and result.operations; measure.examined=result and result.examined; measure.prefilter=result and result.prefilter
                writeReport("AtlasVerify/search-timing.json",metrics)
            end,function(result,state)
                if progressed then progressed(result,state) end
                if result and app.results==result and #(result.rows or {})>0 and not measure.publishedAtMs then
                    measure.published=true; measure.publishedAtMs=getTimestampMs(); measure.firstId=result.rows[1].id
                end
            end)
        end
    end
    local map=app.mapUI
    for _,work in pairs(map and map.children or {}) do
        if work.Type=="KnoxAtlasWorkspace" and work.search and work.search~=watchedSearch then
            watchedSearch=work.search
            if work.list and not work.list.atlasVerifyRender then
                work.list.atlasVerifyRender=true
                local render=work.list.render
                work.list.render=function(list,...)
                    local result=render(list,...)
                    local measure=metrics[#metrics]
                    if measure and measure.published and not measure.renderedAtMs and (list.rows[1] or {}).id==measure.firstId then
                        measure.renderedAtMs=getTimestampMs(); writeReport("AtlasVerify/search-timing.json",metrics)
                    end
                    return result
                end
            end
            local change=watchedSearch.onTextChange
            watchedSearch.onTextChange=function(...)
                lastTextAt=getTimestampMs()
                if change then return change(...) end
            end
        end
    end
end

local function exportPartition(app)
    if exportState~="waiting" or app.nativePending or not app.partitions.local_game then return end
    exportState="running"
    local partition=app.partitions.local_game
    local writer
    local function close() if writer then pcall(writer.close,writer); writer=nil end end
    local job=Scheduler.job("verify-export",9,"private-prefix-evidence",function(pulse,currentBudget)
        writer=getFileWriter("AtlasVerify/local_game-lines.txt",true,false)
        if not writer then return {error="Evidence writer unavailable"} end
        local bytes=0
        local function row(value)
            local encode=Json.encodeJob(value,{maxBytes=2097152,maxNodes=100000,maxContainer=100000})
            local text
            while true do
                local state=encode.step(64,currentBudget())
                if state.done then if state.error then return nil,state.error end; text=state.result; break end
                coroutine.yield()
            end
            for at=1,#text,65536 do writer:write(text:sub(at,at+65535)); pulse() end
            writer:write("\n"); bytes=bytes+#text+1
            return true
        end
        local records=math.min(#partition.records,10000)
        local relations=math.min(#partition.relations,5000)
        local ok,error=row({schema=1,sourceId=partition.sourceId,manifest=partition.manifest,signature=partition.signature,
            coverage=partition.coverage,capturedRecords=records,capturedRelations=relations,
            declaredRecords=#partition.records,declaredRelations=#partition.relations,prefixOnly=true})
        if not ok then return {error=error} end
        for i=1,records do local saved,error=row({record=partition.records[i]}); if not saved then return {error=error} end; pulse() end
        for i=1,relations do local saved,error=row({relation=partition.relations[i]}); if not saved then return {error=error} end; pulse() end
        close()
        return {state="done",bytes=bytes,records=records,relations=relations,declaredRecords=#partition.records,
            declaredRelations=#partition.relations,signature=partition.signature,prefixOnly=true,file="local_game-lines.txt"}
    end)
    local step,cancel=job.step,job.cancel
    job.step=function(budget,frame) local result=step(budget,frame); if result.done then close() end; return result end
    job.cancel=function() close(); cancel() end
    app.scheduler:submit(job,function(result,error)
        exportState=not error and result and not result.error and "done" or "failed"
        result=result or {}; result.state=exportState; result.error=error or result.error
        writeReport("AtlasVerify/status.json",result)
    end)
end

local function bounded(list,limit,project)
    local result={}
    for i=1,math.min(#(list or {}),limit) do result[#result+1]=project and project(list[i]) or list[i] end
    return result
end

local function snapshot()
    if not KnoxAtlas then return {initialized=false} end
    local app=KnoxAtlas.getApp(0)
    if not app then return {initialized=false,errors=KnoxAtlas.errors} end
    local view=app:view()
    local plan=view.plan
    local base=app.packPartitions.pz_base_42_21
    local builtin=base and BuiltinSnapshots.lookup(base.manifest)
    local prepared=base and BuiltinSnapshots.preparedCatalog(base,
        {metadataMiB=app.settings["storage.ramMiB"],textBytes=app.settings["search.maxFieldBytes"]})
    local memory={}
    for _,record in ipairs(view.memory.records or {}) do
        if #memory>=32 then break end
        memory[#memory+1]={id=record.id,kind=record.kind,name=record.name,properties=record.properties,claims=record.claims}
    end
    return {initialized=true,capturedAtMs=getTimestampMs(),subject=Subject.capture(),storageScope=app.storage.scopeText,
        privateState={settings={values=app.prefs.world},waypoints={records=app.waypoints},annotations={values=app.annotations},
            library={plans=app.library},searches={values=app.searches},collections={values=app.collections},draft={plan=app.plan,dirty=app.planDirty}},version=KnoxAtlas.version,revision=view.revision,status=view.status,
        mode=view.mode,clock=view.clock,scope=app.scope,position=view.map.position,vehicle=app.telemetry and app.telemetry.vehicle,
        fps=type(getAverageFPS)=="function" and getAverageFPS() or nil,
        catalog={entityCount=Catalog.count(app.catalog),coverage=app.catalog.coverage,resources=app.catalog.resources,textComplete=app.catalog.postings.text and app.catalog.postings.text.complete},
        preparedBase=base and {available=prepared~=nil,signature=base.signature,fingerprint=Catalog.partitionSignature(base),
            manifest=base.manifest,coverage=base.coverage,records=#base.records,relations=Catalog.sourceRelationCount(base),
            rawRecords=builtin and base.records==builtin.records,rawRelations=builtin and base.relationData==builtin.relationData,
            savedConfig=app.sourceConfig.pz_base_42_21},
        queryMetrics=metrics,exportState=exportState,searchUI=watchedSearch and {focused=watchedSearch:isFocused(),text=watchedSearch:getText()},
        riskBindings={cellTiles=app.bridge:riskCellTiles(),staticAtPlayer=view.map.position and app.bridge:staticPopulationAt(view.map.position.x,view.map.position.y,view.map.position.z)},
        results={total=view.results.total,unknown=view.results.unknown,error=view.results.error,partial=view.results.partial,
            prefilter=app.results.prefilter,examined=app.results.examined,operations=app.results.operations,countExact=app.results.countExact,
            selectionComplete=app.results.selectionComplete,pending=app.results.pending,reasons=app.results.reasons,queryText=app.queryText,
            rows=bounded(view.results.rows,40,function(row) return {id=row.id,name=row.name,kind=row.kind,point=row.point} end)},
        selection=view.selection,markers=bounded(view.map.markers,100),sources=bounded(view.sources,20,function(source)
            return {id=source.id,enabled=source.enabled,status=source.status,reason=source.reason,recordCount=source.recordCount} end),
        plan=plan and {id=plan.id,name=plan.name,revision=plan.revision,dirty=plan.dirty,stops=plan.stops,roads=plan.roads,settings=plan.settings},
        library=bounded(view.library,32),preview=view.preview and {id=view.preview.id,status=view.preview.status,kind=view.preview.kind,warnings=view.preview.warnings},
        calculation=plan and plan.calculation and {feasible=plan.calculation.feasible,conflicts=plan.calculation.conflicts,
            distanceTiles=plan.calculation.distanceTiles,graphSignature=plan.calculation.graphSignature,legCount=#(plan.calculation.legs or {})},
        execution=view.execution and {id=view.execution.id,status=view.execution.status,planId=view.execution.planId,
            reached=view.execution.reached,skipped=view.execution.skipped,roadProgress=view.execution.roadProgress,objectives=view.execution.objectives},
        guidance=view.guidance,memorySummary=view.memory.summary,memory=memory,rules=app.bridge:rules(),
        nativePending=app.nativePending,nativeCoverage=app.partitions.local_game and app.partitions.local_game.coverage,
        confirmedActions=#app.memory.state.actionOrder,memoryGeneration=app.storage.loaded.memory,
        journal=(function()
            local records={}
            for _,id in ipairs(app.memory.state.order) do
                local record=app.memory.state.containers[id]
                if record and #records<16 then records[#records+1]={id=id,baseline=record.baseline,journal=record.journal,unresolvedOwnAction=record.unresolvedOwnAction} end
            end
            return records
        end)(),
        jobs=view.diagnostics.jobs,errors=view.diagnostics.messages,roadCount=#app.roads,
        nativeGraph=app.graph and {nodes=#app.graph.nodeIds,edges=#app.graph.edgeIds,coverage=app.graph.coverage},
        settings=view.settings.values,exportText=view.exportText}
end

local observeTick=Events.OnTickEvenPaused or Events.OnTick
observeTick.Add(function()
    local app=KnoxAtlas and KnoxAtlas.getApp(0)
    if app then instrument(app); exportPartition(app) end
    local now=getTimestampMs()
    if now-last<1000 then return end
    last=now
    local ok,failure=pcall(function()
        local encoded,error=Json.encode(snapshot(),{maxBytes=1048576,maxNodes=50000})
        if not encoded then return end
        local writer=getFileWriter("AtlasVerify/report.json",true,false)
        if writer then writer:write(encoded); writer:close() end
    end)
    if not ok and failureSeen~=tostring(failure) then failureSeen=tostring(failure); print("AtlasVerify "..failureSeen) end
end)
