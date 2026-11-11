local Catalog=require "KnoxAtlas/Catalog"
local Query=require "KnoxAtlas/Query"
local Ids=require "KnoxAtlas/RecordIds"
local Refs=require "KnoxAtlas/SelectionRefs"
local Scheduler=require "KnoxAtlas/Scheduler"
local function finish(job)
    for _=1,100000 do
        local state=job.step(17)
        assert(not state.error,state.error)
        if state.done then return assert(state.result) end
    end
    error("The suspended source consumer exceeded its bound")
end
local function barrier()
    assert(finish(Scheduler.job("source-free-followup",1,"fixed",function() return true end)))
end
local function source()
    local records={{id="item:retire:1",kind="item",name="Needle label"}}
    for index=2,24 do records[index]={id="item:retire:"..index,kind="item",name="Other label "..index} end
    return finish(Catalog.buildJob({{sourceId="retirement",signature="immutable-retirement",
        manifest={sourceClass="local",lineageId="retirement"},records=records,relations={}}},nil,{textBytes=2048}))
end
local function watch(catalog)
    assert(catalog.idSource and catalog.recordSources and catalog.locationLinks)
    probeWatch(catalog)
    probeWatch(catalog.idSource)
    probeWatch(catalog.recordSources)
    probeWatch(catalog.locationLinks)
end
local function canceled(ast,fuzzy)
    local function selected()
        local catalog=source()
        local job=Query.searchJob(catalog,ast,{},{deferDetails=true,basicRows=true,fuzzy=fuzzy})
        local pending
        for _=1,100000 do
            pending=job.step(1)
            assert(not pending.error,pending.error)
            if pending.result and pending.result.total==1 then break end
            assert(not pending.done,"The independently named row must precede cancellation")
        end
        assert(pending and not pending.done and pending.result.total==1)
        job.cancel()
        local result=finish(job)
        assert(result.canceled and result.partial and not result.pending and not result.countExact and not result.selectionComplete)
        assert(result.total==1 and result.matchIds.count==1 and Ids.at(result.matchIds,1)=="item:retire:1")
        watch(result._context._catalog)
        local refs=Refs.new()
        Refs.append(refs,result.matchIds,result._context)
        return refs
    end
    local refs=selected()
    barrier()
    assert(probeLive()==4,"A canceled selection must retain its real catalog and three source payloads")
    assert(Refs.remove(refs,"item:retire:1"))
    barrier()
    assert(probeLive()==0,"The final canceled selection owner must release all four actual source witnesses")
end
canceled({type="text",value="Needle"})
canceled({type="predicate",field="id",op="=",value={type="string",value="item:retire:1"}})
canceled({type="text",value="Neddle"},true)
local function failed()
    local catalog=source()
    local job=Query.searchJob(catalog,{type="text",value="Needle"},{},{deferDetails=true,basicRows=true,includeEntity=function() error("declared visibility failure") end})
    local result=job.step(0).result
    watch(result._catalog)
    for _=1,100000 do
        local state=job.step(1)
        if state.done then
            assert(state.error and state.error:find("Visibility predicate failed",1,true) and not state.result)
            assert(result.partial and not result.pending and not result.selectionComplete)
            return
        end
    end
    error("The declared visibility failure exceeded its bound")
end
failed()
barrier()
assert(probeLive()==0,"A failed bare query must release all four actual source witnesses")
return "PASS canceled bare,identity,fuzzy and visibility-failure source retirement"
