local Bridge=require "KnoxAtlas/Bridge"
local Catalog=require "KnoxAtlas/Catalog"
local Query=require "KnoxAtlas/Query"
local Scheduler=require "KnoxAtlas/Scheduler"
local App=require "KnoxAtlas/App"

local function finish(job)
    for _=1,100000 do
        local update=job.step(1000)
        assert(not update.error,update.error)
        if update.done then return assert(update.result) end
    end
    error("catalog publication contract exceeded its bounded work limit")
end

local weight,version,folder,recipeReads=1,"1.0","42",0
local item={getFullName=function() return "Contract.Mutable" end,getDisplayName=function() return "Mutable definition" end,
    getDisplayCategory=function() return "Contract" end,getActualWeight=function() return weight end}
getActivatedMods=function() return {"ContractMod"} end
getLotDirectories=function() return {"ContractMap"} end
getModInfoByID=function(id)
    assert(id=="ContractMod")
    return {getModVersion=function() return version end,getVersionDir=function() return folder end}
end
getGameVersion=function() return "42.22.2" end
getWorld=function() return nil end
getScriptManager=function()
    return {getAllItems=function() return {item} end,getAllVehicleScripts=function() return {} end,
        getAllRecipes=function() recipeReads=recipeReads+1; return {} end,
        getAllCraftRecipes=function() recipeReads=recipeReads+1; return {} end}
end
local bridge=Bridge.new(0)
local first=finish(bridge:catalogJob())
local catalog=finish(Catalog.buildJob({first}))
local unchanged=finish(bridge:catalogJob())
assert(first.signature==unchanged.signature,"equal effective inputs have a stable fingerprint")
local unchangedJob=Catalog.buildJob({unchanged},catalog)
assert(finish(unchangedJob)==catalog,"an unchanged successful build returns its existing catalog")
assert(Catalog.resolve(catalog,"item:Contract.Mutable").properties.weight==1,"unchanged publication retains the native definition")
local completedUnchanged=unchangedJob.step(1)
assert(completedUnchanged.done and completedUnchanged.result==catalog and not completedUnchanged.error,
    "reading an already completed unchanged build retains its usable result")
weight=7
local second=finish(bridge:catalogJob())
assert(first.signature~=second.signature,"a value change invalidates the same active mod and map IDs")
local updated=finish(Catalog.buildJob({second},catalog))
assert(Catalog.resolve(updated,"item:Contract.Mutable").properties.weight==7,"the refreshed native value reaches the catalog")
assert(Catalog.resolve(updated,"item:Contract.Mutable").definitionSignature~=Catalog.resolve(catalog,"item:Contract.Mutable").definitionSignature)
version="2.0"
local nextVersion=finish(bridge:catalogJob())
assert(second.signature~=nextVersion.signature,"resolved native mod versions participate in invalidation")
folder="42.22"
local nextFolder=finish(bridge:catalogJob())
assert(nextVersion.signature~=nextFolder.signature,"resolved version folders participate in invalidation")

recipeReads=0
local acquired,ready
local job=bridge:catalogJob(function(partition)
    acquired=partition
    return function() return ready end
end)
for _=1,1000 do
    local state=job.step(1)
    assert(not state.done and not state.error)
    if acquired then break end
end
assert(acquired and acquired.coverage.definitions=="items_and_vehicles" and recipeReads==0)
local early=finish(Catalog.buildJob({acquired}))
local search=finish(Query.searchJob(early,assert(Query.parse('id = "item:Contract.Mutable"')),{},{}))
assert(search.total==1 and search.partial,"definitions are searchable with truthful incomplete coverage before recipes")
for _=1,8 do assert(not job.step(1).done) end
assert(recipeReads==0,"publication backpressure does not advance into recipe acquisition")
ready=true
assert(Catalog.sourceRecords(finish(job))().id=="item:Contract.Mutable" and recipeReads==2)
local topLevel=finish(Catalog.buildJob({{sourceId="partial",signature="one",manifest={},
    records={{id="item:partial",kind="item",name="Partial"}},relations={},coverage={state="partial"}}}))
assert(topLevel.coverage.partial,"the top-level partial state alone is sufficient")

local immutableSource=finish(bridge:catalogJob())
local immutableCatalog=finish(Catalog.buildJob({immutableSource}))
local adopted=immutableCatalog._partitions.local_game.recordSource
local immutable=assert((require "KnoxAtlas/Json").encode(adopted.storage))
getScriptManager=function()
    return {getAllItems=function() return {item} end,getAllVehicleScripts=function() return {} end,
        getAllRecipes=function() return {} end,getAllCraftRecipes=function() return {{
            getScriptObjectFullType=function() return "Contract.Recipe" end,getName=function() return "Contract recipe" end}} end}
end
local published
local transferred=finish(bridge:catalogJob(function(partition)
    if partition.coverage.definitions=="items_and_vehicles" then published=partition;return function() return true end end
end))
assert(Catalog.sourceRecordCount(transferred)==2 and Catalog.sourceRecords(transferred)().id=="item:Contract.Mutable",
    "native acquisition retains the early item and adds the recipe in the complete source")
assert(Catalog.sourceRecordCount(published)==1 and Catalog.sourceRecords(published)().id=="item:Contract.Mutable",
    "the early published definition source remains a one-record snapshot")
assert(adopted.count==1 and immutable==assert((require "KnoxAtlas/Json").encode(adopted.storage)),
    "later acquisition must not append to or mutate an immutable published source")
assert(transferred.manifest.lineageId==immutableSource.manifest.lineageId,"native source lineage is stable across readiness stages")

local Text=require "KnoxAtlas/Text"
local at={x=10,y=20,z=0,mapId="contract"}
local corpus={sourceId="readiness",signature="readiness-one",manifest={sourceClass="local",lineageId="readiness"},
    records={{id="item:readable-a",kind="item",name="Mochi",aliases={"treat"},point=at,properties={weight=1}},
        {id="item:readable-b",kind="item",name="Coffee",properties={weight=7}},
        {id="item:readable-c",kind="item",name="Caf"..Text.fromCodepoint(233)}},relations={},coverage={}}
local progressive=Catalog.buildJob({corpus},nil,{metadataMiB=96,textBytes=2048,progressive=true})
local readable
for _=1,10000 do
    local state=progressive.step(1)
    assert(not state.error,state.error)
    if state.result then assert(not state.done);readable=state.result;break end
end
assert(readable and readable.coverage.textIndexing and readable.postings.text.encoding=="blocks-v1")
local frozen=assert((require "KnoxAtlas/Json").encode({entity=Catalog.resolve(readable,"item:readable-a"),
    resources=readable.resources,coverage=readable.coverage}))
for _,case in ipairs({{text="treat",id="item:readable-a"},{text="Mocho",id="item:readable-a",fuzzy=true},
    {text="CAF"..Text.fromCodepoint(233),id="item:readable-c"}}) do
    local found=finish(Query.searchJob(readable,assert(Query.parse(case.text)),{},
        {fuzzy=case.fuzzy,maxFieldBytes=2048,maxResults=10}))
    assert(found.total==1 and found.rows[1].id==case.id,"readiness text retains exact aliases, one-edit fuzzy and UTF-8 matches")
end
local numeric=finish(Query.searchJob(readable,assert(Query.parse("kind = item AND weight >= 7")),{},{}))
assert(numeric.total==1 and numeric.rows[1].id=="item:readable-b" and numeric.unknown==1)
local candidates=Catalog.pointCandidates(readable,{minX=9,minY=19,maxX=11,maxY=21,mapId="contract"},0,10)
assert(#candidates==1 and candidates[1]=="item:readable-a","the readable snapshot already contains its spatial index")
corpus.records[1].name="Changed input";at.x=100
local indexed=finish(progressive)
assert(indexed.signature==readable.signature and indexed.indexSignature~=readable.indexSignature,
    "index enrichment does not claim changed source applicability")
assert(not indexed.coverage.textIndexing and indexed.postings.text.complete)
assert(frozen==assert((require "KnoxAtlas/Json").encode({entity=Catalog.resolve(readable,"item:readable-a"),
    resources=readable.resources,coverage=readable.coverage})),"continuing indexing cannot mutate the published data snapshot")
assert(Catalog.resolve(indexed,"item:readable-a").name=="Mochi" and Catalog.resolve(indexed,"item:readable-a").point.x==10)

local old=assert(Query.parse("kind = item"))
local new=assert(Query.parse("name = Changed"))
local entities={}
for _,id in ipairs({"item:a","item:b"}) do entities[id]={id=id,kind="item",name=id,properties={},claims={}} end
local original={signature="original",entitiesById=entities,idSource=(require "KnoxAtlas/RecordIds").array({"item:a","item:b"})}
local app=setmetatable({catalog=original,selected={},selectedRows={},selectionOrder={},scope={id="fixture",maps="fixture-map"},
    results={entityIds={"item:a","item:b"},total=2,selectionComplete=true,_catalog=Catalog.project(original)},queryAst=old,
    settings={["search.pageSize"]=100},scheduler=Scheduler.new(function() return 0 end)},App)
app.publish=function() end
assert(app:dispatch({type="selectAll"}))
app.queryAst=new
app.results={entityIds={"item:a"},total=1,selectionComplete=true}
app.catalog={signature="new",entitiesById={}}
while #app.scheduler.jobs>0 do app.scheduler:tick(1,1000) end
assert(#app.selectionOrder==2 and app.selectionSnapshot.matchedCount==2)
assert(app.selectionSnapshot.catalogSignature=="original" and Query.format(app.selectionSnapshot.query)==Query.format(old),
    "selection IDs, count, query, and catalog belong to the requested snapshot")
assert(app:_selectedEntity("item:b")==entities["item:b"],"selection retains its original evidence through the compact accessor")
app.searchPending=true
assert(not app:dispatch({type="selectAll"}) and not app.pendingSelection,"rejected select-all has no pending mutation")
return "PASS native effective fingerprints, progressive publication, partial coverage and select-all snapshot"
