local Bridge=require "KnoxAtlas/Bridge"
local Scheduler=require "KnoxAtlas/Scheduler"
local Catalog=require "KnoxAtlas/Catalog"
local calls=0
local function list(values)
    return {size=function() return #values end,get=function(_,index) return values[index+1] end}
end
local function value(result)
    return function() calls=calls+1; return result end
end
local item={getFullName=value("Base.Book"),getDisplayName=value("Book"),getDisplayCategory=value("Literature"),getActualWeight=value(0.5)}
local function room(id,x)
    return {getName=value("library"),getX=value(x),getY=value(20),getW=value(4),getH=value(6),getZ=value(0),getIDString=value(id)}
end
local buildings={}
for i=1,3 do
    buildings[i]={getX=value(i*10),getY=value(20),getW=value(10),getH=value(10),getIDString=value(tostring(i)),
        getRooms=value(list({room(tostring(i*10+1),i*10+1),room(tostring(i*10+2),i*10+5)}))}
end
local recipeDomainsRead=0
local function recipeList() calls=calls+1; recipeDomainsRead=recipeDomainsRead+1; return list({}) end
getScriptManager=function() return {getAllItems=value(list({item})),getAllVehicleScripts=value(list({})),
    getAllRecipes=recipeList,getAllCraftRecipes=recipeList,FindItem=function(_,canonical)
        if canonical=="Book" or canonical=="Base.Book" then return item end
    end} end
getWorld=function() return {getMetaGrid=value({getBuildings=value(list(buildings))})} end
getTimestampMs=function() return calls end
getGameVersion=value("42-test")
SuburbsDistributions={library={shelves={rolls=1,items={"Book",1}}}}
local bridge=Bridge.new(0)
local scheduler=Scheduler.new(function() return calls end)
local source,definitions,earlyDefinitions
local publications=0
local job=bridge:catalogJob(function(partition)
    publications=publications+1
    if publications==1 then
        assert(recipeDomainsRead==0,"items and vehicles publish before either recipe domain is read")
        assert(partition.coverage.definitions=="items_and_vehicles" and partition.coverage.recipes=="indexing")
        earlyDefinitions=partition
    end
    definitions=partition
end)
scheduler:submit(job,function(partition,failure) assert(not failure,failure); source=partition end)
local phases,domains={},{}
local lastByPhase={}
for _=1,1000 do
    scheduler:tick(1,1)
    local status=scheduler:status()
    assert(status.lastMs<=30,"a frame stops at its next bounded native record checkpoint")
    if source then break end
    local active=status.queued[1]
    assert(active and active.phase,"each in-progress native job reports its phase")
    phases[active.phase]=true
    if active.domain then domains[active.domain]=true end
    if active.phase=="buildings" then
        local previous=lastByPhase.buildings or 0
        assert(active.processed>=previous and active.total==3 and active.buildings==3)
        lastByPhase.buildings=active.processed
    elseif active.phase=="rooms" then
        assert(active.total==2 and active.building>=1 and active.building<=3)
    elseif active.phase=="linking" then
        assert(active.processed>=(lastByPhase.linking or 0),"linking checkpoints keep their actual cumulative count")
        lastByPhase.linking=active.processed
    end
    assert(active.records>=0 and active.relations>=0)
end
assert(source and Catalog.sourceRecordCount(source)==12 and Catalog.sourceRelationCount(source)==14,"one item, three buildings, six rooms, class and distribution retain fourteen joins")
assert(definitions and Catalog.sourceRecordCount(definitions)==1 and Catalog.sourceRelationCount(definitions)==0,"early publication contains definitions only")
assert(publications==2 and earlyDefinitions and earlyDefinitions~=definitions,"each completed acquisition stage publishes one snapshot")
assert(earlyDefinitions.recordSource~=definitions.recordSource and Catalog.sourceRecordCount(earlyDefinitions)==1 and Catalog.sourceRelationCount(earlyDefinitions)==0,
    "later recipe and world acquisition cannot mutate the early snapshot arrays")
assert(earlyDefinitions.signature~=definitions.signature and definitions.coverage.recipes=="indexed")
assert(phases.definitions and phases.definitions_publication and phases.buildings and phases.rooms and phases.linking)
assert(domains.getAllItems and domains.getAllVehicleScripts and domains.getAllRecipes and domains.getAllCraftRecipes)
assert(source.coverage.buildings.count==3 and not source.coverage.recordLimit)
local rooms,buildingsCount,bookEdges=0,0,0
for record in Catalog.sourceRecords(source) do
    if record.kind=="room" then rooms=rooms+1
    elseif record.kind=="building" then buildingsCount=buildingsCount+1 end
end
for edge in Catalog.sourceRelations(source) do
    if edge.from=="item:Base.Book" then assert(edge.kind=="possible_source"); bookEdges=bookEdges+1 end
end
assert(rooms==6 and buildingsCount==3 and bookEdges==1,"locations and possible-source semantics survive time slicing")
local cancelled=bridge:catalogJob()
assert(not cancelled.step(1).done)
cancelled.cancel()
assert(cancelled.step(64).error=="Cancelled")
return "PASS native cold catalog phases, deadlines, definitions publication, record output and cancellation"
