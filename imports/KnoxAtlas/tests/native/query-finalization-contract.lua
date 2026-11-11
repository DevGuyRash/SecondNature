local Ids=require "KnoxAtlas/RecordIds"
local Query=require "KnoxAtlas/Query"
local Boundary=require "KnoxAtlas/JobBoundary"
local Refs=require "KnoxAtlas/SelectionRefs"
local source={count=100003,idAt=function(index) return "record:"..index end,
    indexOf=function(id) return tonumber(id:match("^record:(%d+)$")) end}
local base=Ids.source(source)
local builder=Ids.builder(base)
for ordinal=source.count,1,-1 do assert(builder.add(ordinal)) end
assert(builder.add(nil,"virtual:tail") and not builder.add(17))
local pulses,resumes=0,0
local thread=Boundary.create(function()
    return builder.finish(function()
        pulses=pulses+1
        if pulses%37==0 then coroutine.yield(37) end
    end)
end)
local ids
while not ids do
    local ok,value=Boundary.resume(thread)
    assert(ok,tostring(value))
    resumes=resumes+1
    if coroutine.status(thread)=="dead" then ids=value end
end
assert(resumes>1000 and pulses==source.count*2+1)
assert(ids.count==100004 and Ids.at(ids,100004)=="virtual:tail" and Ids.indexOf(ids,"virtual:tail")==100004)
for position=1,source.count do
    local id="record:"..(source.count-position+1)
    assert(Ids.at(ids,position)==id and Ids.indexOf(ids,id)==position and Ids.has(ids,id))
end
local refs=Refs.new()
local held={version="held-source"}
Refs.append(refs,ids,held)
assert(refs.count==100004 and Refs.context(refs,"record:1")==held)
assert(Refs.remove(refs,"record:100003") and Refs.remove(refs,"virtual:tail"))
assert(table.concat(Refs.batch(refs,99999,3),",")=="record:3,record:2,record:1")
print("PASS cooperative packed reverse positions preserve100004 ordered identities and selection context")
local values,lookup,entities,reverse={},{},{},{}
for index=1,130 do
    local id=string.format("fixture:%03d",index)
    values[index]=id;lookup[id]=index
    entities[id]={id=id,kind="item",name=id,properties={},claims={}}
    reverse[131-index]=id
end
local catalog={signature="finalization-fixture",revision=1,idSource=Ids.array(values,lookup),entitiesById=entities,coverage={complete=true}}
local expired={clock=function()return 1 end,deadline=0}
local function query(limit)
    return Query.searchJob(catalog,assert(Query.parse("")),{kind="entity"},
        {deferDetails=true,basicRows=true,selectionIds=reverse,maxResults=4,maxOps=limit or 100000,
            includeEntity=function(entity)return lookup[entity.id]%3~=0 end})
end
local function step(job,previous)
    local state=job.step(1,expired)
    assert(not state.error,tostring(state.error))
    local count=state.result.finalizationOperations or 0
    assert(count-(previous or 0)<=1,"An expired frame performs at most one finalization operation")
    if not state.done then assert(state.result.pending and not state.result.selectionComplete) end
    return state,count
end
local function finish(job,state,count)
    for _=1,100000 do
        if state and state.done then return state.result end
        state,count=step(job,count)
    end
    error("Bounded finalization did not complete")
end
local complete=finish(query())
assert(not complete.pending and complete.selectionComplete and complete.countExact and complete.unknown==0 and complete.total==87)
assert(complete.matchIds.count==87 and complete.pageCount==22 and complete.pagePending==false)
local index=0
for ordinal=130,1,-1 do
    local id=values[ordinal]
    assert(Ids.has(complete._context.visibility.seen,id))
    assert(Ids.has(complete._context.visibility.allowed,id)==(ordinal%3~=0))
    if ordinal%3~=0 then index=index+1;assert(Ids.at(complete.matchIds,index)==id and Ids.indexOf(complete.matchIds,id)==index) end
end
local canceled=query()
local state,count
repeat state,count=step(canceled,count) until (count or 0)>0
local total=state.result.total
canceled.cancel()
local partial=finish(canceled,state,count)
assert(partial.canceled and partial.partial and not partial.pending and not partial.selectionComplete and not partial.countExact)
assert(partial.total==total and partial.matchIds.count==total)
local early=query()
local before=early.step(1,expired)
early.cancel()
local empty=finish(early)
assert(empty.canceled and not empty.pending and not empty.countExact and empty.matchIds.count==0 and empty.total==0)
local limited=finish(query(1))
assert(not limited.pending and limited.partial and not limited.countExact and not limited.selectionComplete)
assert(limited.operations==1 and limited.total==0 and limited.matchIds.count==0 and limited.resume.startIndex==1)
print("PASS pending snapshots, visibility masks, cancellation during sealing, early cancellation and evaluation operation cap")
local callbackJob
callbackJob=Query.searchJob(catalog,assert(Query.parse("")),{kind="entity"},
    {deferDetails=true,basicRows=true,maxResults=4,includeEntity=function(entity)
        if entity.id==values[4] then callbackJob.cancel() end
        return true
    end})
local callbackResult
for _=1,1000 do
    local update=callbackJob.step(1000)
    assert(not update.error,update.error)
    if update.done then callbackResult=update.result;break end
end
assert(callbackResult and callbackResult.canceled and callbackResult.total==3 and callbackResult.matchIds.count==3)
assert(not callbackResult.selectionComplete and not callbackResult.pending and not callbackResult.countExact)
print("PASS cancellation from the visibility callback stops before a fourth match")
local App=require "KnoxAtlas/App"
local Storage=require "KnoxAtlas/Storage"
local Scheduler=require "KnoxAtlas/Scheduler"
local submit=Scheduler.submit
function Scheduler:submit(job,completed,progressed)
    if job.key=="search" then
        local step=job.step
        job.step=function()return step(1,expired)end
    end
    return submit(self,job,completed,progressed)
end
local bridge={mods={},build="fixture",sessionMs=0,wallMs=0}
local started=probeNanos()
function bridge:scope() return {id="fixture",maps="fixture",mods="fixture",rules="fixture"} end
function bridge:clock() return {sessionMs=self.sessionMs,wallMs=self.wallMs,gameHours=10} end
function bridge:wallNow() return probeNanos()/1000000 end
function bridge:advance() self.sessionMs=(probeNanos()-started)/1000000;self.wallMs=self.sessionMs end
function bridge:capabilities() return {} end
function bridge:telemetry() return nil end
function bridge:inventoryObservation() return {events={}} end
    function bridge:takeInspectionEvents() return {} end
    function bridge:endInspection() end
    function bridge:releaseInspectionBindings() end
function bridge:rules() return {} end
function bridge:isExplored() return true end
function bridge:explorationGrid() return 1,"fixture" end
function bridge:readModFile() return nil,"not_found" end
function bridge:catalogJob() return {key="local-catalog",step=function()return {done=true,result={sourceId="local_game",signature="empty",records={},relations={},coverage={}}}end} end
function bridge:shutdown() end
local files={}
local io={read=function(path)return files[path],files[path]==nil and "not_found" or nil end,write=function(path,value)files[path]=value;return true end,remove=function(path)files[path]=nil;return true end}
local app=App.new(bridge,assert(Storage.new(io,bridge:scope())),{global={["library.autosaveSeconds"]=3600}})
for _=1,10000 do app:tick();if #app.scheduler.jobs==0 then break end end
app.scheduler:shutdown()
app.indexDirty=false;app.nativePending=false;app.lastPackCheck=bridge.wallMs;app.lastSaveMs=bridge.sessionMs

local values,lookup,entities={},{},{}
for index=1,10 do
    local id="failure:"..index
    values[index]=id;lookup[id]=index
    entities[id]={id=id,name=id,kind="item",point={x=index,y=1,z=0,mapId="fixture"},properties={},claims={}}
end
app.catalog={signature="error-fixture",revision=1,idSource=Ids.array(values,lookup),entitiesById=entities,coverage={complete=true}}
app.mode="Atlas";app.settings["map.reveal"]="explored"
app.lastValidResults=nil;app.results={rows={},entityIds={},total=0,unknown=0,facets={}}
app.selectionRefs=Refs.new()
Refs.append(app.selectionRefs,Ids.array({"outside"}),{})
function bridge:isExplored(point)
    if point.x==4 then error("injected visibility failure") end
    return true
end
assert(app:runQuery(""))
for _=1,1000 do app:tick();if not app.searchPending then break end end
assert(not app.searchPending and app.queryError and app.queryError:find("Visibility predicate failed",1,true),tostring(app.queryError))
assert(#app.results.rows==3 and app.results.total==3,"Three prior rows must have been published")
assert(not app.results.pending and not app.results._context.pending and not app.hiddenSelectionPending)
assert(not app.results.selectionComplete and not app.results.countExact and app.results.partial)
assert(type(app.results._pageFactory)=="function" and app.results.matchIds.count==3)
for index=1,3 do assert(Ids.at(app.results.matchIds,index)=="failure:"..index) end
assert(app.scheduler.failed==1)
app:shutdown()
print("PASS first-query progressive rows terminate with sealed incomplete IDs after visibility failure")
do
local ids,lookup,entities,reverse={},{},{},{}
for index=1,193 do
    local id="error-budget:"..index
    ids[index]=id;lookup[id]=index;reverse[194-index]=id
    entities[id]={id=id,name=id,kind="item",properties={},claims={}}
end
local catalog={signature="review-error-budget",idSource=Ids.array(ids,lookup),entitiesById=entities,coverage={complete=true}}
for _,target in ipairs({2,4,6})do
    for _,normalBudget in ipairs({2,3,4,5,6,7,8,9})do
        local query=Query.searchJob(catalog,assert(Query.parse("")),{},{deferDetails=true,basicRows=true,selectionIds=reverse,includeEntity=function(entity)
            if entity.id==reverse[target]then error("independent visibility fault")end
            return true
        end})
        local snapshot=query.step(1).result
        local previous=(snapshot.operations or 0)+(snapshot.finalizationOperations or 0)
        local finalizing=false
        for _=1,100000 do
            local budget=finalizing and 1 or normalBudget
            local state=query.step(budget)
            local total=(snapshot.operations or 0)+(snapshot.finalizationOperations or 0)
            local delta=total-previous
            if delta>budget then
                print("REVIEW_ERROR_BUDGET target="..target.." preceding_budget="..normalBudget.." step_budget="..budget.." charged="..delta.." evaluation_ops="..snapshot.operations.." finalization_ops="..snapshot.finalizationOperations)
            end
            assert(delta<=budget,"Failure cleanup must fit the caller's current operation budget")
            previous=total
            if state.done then assert(state.error and state.error:find("Visibility predicate failed",1,true));break end
            if not state.result then finalizing=true end
        end
        assert(not snapshot.pending and not snapshot._context.pending)
    end
end
print("PASS error-transition cleanup respects each current operation budget")
end
return "PASS cooperative query finalization"
