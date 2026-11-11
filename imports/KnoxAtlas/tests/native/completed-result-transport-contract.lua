local Catalog=require "KnoxAtlas/Catalog"
local Query=require "KnoxAtlas/Query"
local Ids=require "KnoxAtlas/RecordIds"
local Boundary=require "KnoxAtlas/JobBoundary"
local Data=require "KnoxAtlas/CatalogData"
local Refs=require "KnoxAtlas/SelectionRefs"
local function finish(job,previous,budget)
    for _=1,100000 do
        local state=job.step(budget or 1)
        if previous and state.result then assert(state.result==previous,"Query snapshots preserve the caller's result identity") end
        if state.done then return state end
    end
    error("The completed transport contract exceeded its bound")
end
local records={}
for index=1,193 do records[index]={id="item:transport:"..string.format("%03d",index),kind="item",name="Needle label "..index} end
local partition={sourceId="transport",signature="transport-one",manifest={sourceClass="local",lineageId="transport"},records=records,relations={}}
local create=Boundary.create
local workers={}
Boundary.create=function(work)
    local thread=create(work)
    workers[#workers+1]=thread
    return thread
end
local catalogJob=Catalog.buildJob({partition},nil,{textBytes=2048,progressive=true})
local publication
for _=1,100000 do
    local state=catalogJob.step(1)
    assert(not state.error,state.error)
    if state.result then assert(not state.done);publication=state.result;break end
end
assert(publication and publication.coverage.textIndexing and Catalog.count(publication)==193)
local catalogState=finish(catalogJob)
assert(not catalogState.error,catalogState.error)
local catalog=catalogState.result
assert(type(catalog)=="table" and catalog~=publication and Catalog.count(catalog)==193)
assert(catalogJob.step(0).result==catalog and catalogJob.step(1).result==catalog)
assert(publication.coverage.textIndexing and not catalog.coverage.textIndexing)
assert(catalog.locationLinks and catalog.locationLinks.payload)
if probeWorkerState then probeWorkerState(workers[1],"catalog-complete",true) end
local ast={type="text",value="Needle"}
local normal=Query.searchJob(catalog,ast,{},{deferDetails=true,basicRows=true,maxResults=4})
local evaluationWorker=workers[#workers]
local snapshot=normal.step(0).result
assert(snapshot and snapshot.pending and snapshot.total==0 and snapshot.operations==0 and snapshot.finalizationOperations==0)
local result=finish(normal,snapshot).result
assert(result==snapshot and not result.pending and result.selectionComplete and result.countExact)
assert(result.total==193 and result.matchIds.count==193 and result.pageCount==49 and #result.rows==4)
assert(Ids.at(result.matchIds,1)=="item:transport:001" and Ids.at(result.matchIds,193)=="item:transport:193")
assert(normal.step(0).result==result and normal.step(1).result==result)
if probeWorkerState then
    probeWorkerState(evaluationWorker,"query-evaluation-complete",true)
    probeWorkerState(workers[#workers],"query-finalization-complete",true)
end
local page=finish(result._pageFactory(2,nil,true)).result
assert(page.total==4 and #page.rows==4 and page.rows[1].id=="item:transport:005" and page.rows[4].id=="item:transport:008")
local refs=Refs.new();Refs.append(refs,result.matchIds,result._context)
local clone=Refs.clone(refs)
assert(Refs.context(clone,"item:transport:193")==result._context)
assert(Refs.remove(refs,"item:transport:001") and Refs.context(clone,"item:transport:001")==result._context)
local limited=Query.searchJob(catalog,ast,{},{deferDetails=true,basicRows=true,maxOps=1})
local limitedSnapshot=limited.step(0).result
local partial=finish(limited,limitedSnapshot).result
assert(partial==limitedSnapshot and not partial.pending and partial.partial and not partial.countExact and not partial.selectionComplete)
assert(partial.operations==1 and partial.total==0 and partial.matchIds.count==0 and partial.resume.startIndex==1)
local canceled=Query.searchJob(catalog,ast,{},{deferDetails=true,basicRows=true})
local pending
repeat pending=canceled.step(1) until pending.result.total>0
local canceledSnapshot=pending.result
assert(not pending.done)
canceled.cancel()
local canceledResult=finish(canceled,canceledSnapshot).result
assert(canceledResult==canceledSnapshot and canceledResult.canceled and not canceledResult.pending and not canceledResult.selectionComplete)
assert(canceledResult.total>0 and canceledResult.matchIds.count==canceledResult.total)
local reverse={}
for index=193,1,-1 do reverse[#reverse+1]="item:transport:"..string.format("%03d",index) end
local sealing=Query.searchJob(catalog,ast,{},{deferDetails=true,basicRows=true,selectionIds=reverse})
local sealingState
repeat sealingState=sealing.step(1) until sealingState.result.finalizationOperations>0
assert(not sealingState.done and sealingState.result.pending)
sealing.cancel()
local sealed=finish(sealing,sealingState.result).result
assert(sealed==sealingState.result and sealed.canceled and not sealed.pending and not sealed.selectionComplete and sealed.matchIds.count==193)
local visibility=Query.searchJob(catalog,ast,{},{deferDetails=true,basicRows=true,includeEntity=function(entity)
    if entity.id=="item:transport:002" then error("transport visibility fault") end
    return true
end})
local failedSnapshot=visibility.step(0).result
local failed=finish(visibility,failedSnapshot)
assert(failed.error and failed.error:find("Visibility predicate failed",1,true) and not failed.result)
assert(not failedSnapshot.pending and failedSnapshot.partial and not failedSnapshot.selectionComplete and not failedSnapshot._context.pending)
assert(visibility.step(1).error==failed.error and not visibility.step(1).result)
local finalizing=Query.searchJob(catalog,ast,{},{deferDetails=true,basicRows=true,selectionIds=reverse})
local finalizingState
repeat finalizingState=finalizing.step(1) until finalizingState.result.finalizationOperations>0
assert(not finalizingState.done)
local ordinal=Data.ordinal
Data.ordinal=function() Boundary.fail("transport finalization fault") end
local finalizationFailure=finish(finalizing,finalizingState.result)
Data.ordinal=ordinal
assert(finalizationFailure.error and finalizationFailure.error:find("transport finalization fault",1,true) and not finalizationFailure.result)
assert(not finalizingState.result.pending and not finalizingState.result._context.pending and not finalizingState.result.selectionComplete)
Boundary.create=create
local payload={kind="generic-boundary-payload"}
local thread=Boundary.create(function() return payload end)
local ok,value=Boundary.resume(thread)
assert(ok and value==payload and coroutine.status(thread)=="dead","The generic boundary still transports arbitrary results")
print("PASS catalog publication and final identity,193 exact bare-text results,zero budget,operation cap,pages,clones,evaluation and sealing cancellation,visibility and finalization errors,generic boundary payload")
return "PASS completed result transport preserves the public job contract"
