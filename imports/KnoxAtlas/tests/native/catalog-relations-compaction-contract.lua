local Bridge=require "KnoxAtlas/Bridge"
local Candidates=require "KnoxAtlas/LocationCandidates"
local Catalog=require "KnoxAtlas/Catalog"
local CatalogRelations=require "KnoxAtlas/CatalogRelations"
local Query=require "KnoxAtlas/Query"

local function run(job,budget)
    for _=1,200000 do
        local update=job.step(budget or 41)
        assert(not update.error,update.error)
        if update.done then return assert(update.result) end
    end
    error("Compacted relation job did not finish")
end

local function list(values)
    return {size=function() return #values end,get=function(_,index) return values[index+1] end}
end

local definitions={}
for _,label in ipairs({"Tool","CounterOnly","CabinetOnly","GlobalOnly","UnmappedOnly"}) do
    local canonical="Fixture."..label
    definitions[#definitions+1]={getFullName=function() return canonical end,getDisplayName=function() return canonical end,
        getDisplayCategory=function() return "Fixture" end,getActualWeight=function() return 1 end,
        getObsolete=function() return false end}
end

local function building(label,id,x)
    local room={getName=function() return label end,getX=function() return x+1 end,getY=function() return 201 end,
        getW=function() return 8 end,getH=function() return 8 end,getZ=function() return 0 end,getIDString=function() return tostring(tonumber(id)+1) end}
    return {getIDString=function() return id end,getX=function() return x end,getY=function() return 200 end,
        getW=function() return 10 end,getH=function() return 10 end,getRooms=function() return list({room}) end}
end

getActivatedMods=function() return list({"KnoxAtlas"}) end
getLotDirectories=function() return list({"fixture-map"}) end
getTimestampMs=function() return 1000 end
getGameVersion=function() return "42-fixture" end
getScriptManager=function() return {getAllItems=function() return list(definitions) end,
    FindItem=function(_,canonical)
        for _,definition in ipairs(definitions) do if definition:getFullName()==canonical then return definition end end
    end,
    getAllVehicleScripts=function() return list({}) end,getAllRecipes=function() return list({}) end,
    getAllCraftRecipes=function() return list({}) end} end
getWorld=function() return {getMetaGrid=function() return {getBuildings=function()
    return list({building("kitchen","100",100),building("kitchen","300",300),
        building("library","500",500),building("all","700",700)}) end} end} end
local callbacks=0
local function forbidden() callbacks=callbacks+1; error("Source discovery must not execute native generators") end
ItemPickerJava={fillContainer=forbidden,rollItem=forbidden,Parse=forbidden}
SuburbsDistributions={
    kitchen={counter={procedural=true,procList={
        {name="Shared",min=0,max=2,forceForZones="Town"},
        {name="Shared",min=1,max=3,forceForItems="Fixture.CounterOnly"},
        {name="Counter",min=0,max=1},
        {name="Shared",min=0,max=0}}},
        cabinet={procedural=true,procList={{name="Shared",min=2,max=4,forceForRooms="kitchen"},
            {name="Cabinet",min=0,max=1}}}},
    all={shelves={rolls=1,items={"Fixture.GlobalOnly",1}}},
    unmapped={shelves={rolls=1,items={"Fixture.UnmappedOnly",1}}},
}
ProceduralDistributions={list={
    Shared={rolls=2,items={"Fixture.Tool",3,"Fixture.Tool",5},
        junk={rolls=1,items={"Fixture.Tool",1}},bags={rolls=1,items={"Fixture.Tool",2}},callback=forbidden},
    Counter={rolls=1,items={"Fixture.CounterOnly",1}},
    Cabinet={rolls=1,items={"Fixture.CabinetOnly",1}},
}}

local bridge=Bridge.new(0)
local partition=run(bridge:catalogJob())
local snapshot=run(Catalog.buildJob({partition}))
local function search(expression,limits)
    return run(Query.searchJob(snapshot,assert(Query.parse(expression)),{kind="entity"},limits))
end
local tool=search('id = "item:Fixture.Tool"').rows[1]
assert(tool.locationCount==2 and Candidates.count(tool.locationCandidates)==2 and tool.locationsComplete,
    "Two native kitchens produce exactly two possible locations")
local mapped={}
for _,candidate in Candidates.iter(tool.locationCandidates) do
    mapped[candidate.point.x]=true
    assert(candidate.point.y==205 and candidate.point.z==0 and candidate.possible)
    assert(#candidate.relationIds==8 and #candidate.evidence==8,
        "Four item entries, three conditional source branches, and one shared room join remain distinct")
    local entries,branches={},{}
    for _,claim in ipairs(candidate.evidence) do
        assert(claim.evidence=="possible_source" and claim.applicability=="unknown")
        local conditions=claim.conditions
        if conditions.nativeWeight then
            assert(conditions.weightIsProbability==false and conditions.eligibility=="unverified")
            entries[conditions.tablePath..":"..conditions.nativeEntryIndex]=conditions.nativeWeight
        elseif conditions.containerType then
            assert(conditions.roomCategory=="kitchen" and conditions.containerPresence=="unverified")
            branches[conditions.containerType..":"..conditions.nativeEntryIndex]=conditions
        else assert(conditions.roomCategory=="kitchen" and conditions.containerPresence==nil) end
    end
    assert(entries["ProceduralDistributions.list.Shared.items:1"]==3)
    assert(entries["ProceduralDistributions.list.Shared.items:3"]==5)
    assert(entries["ProceduralDistributions.list.Shared.junk.items:1"]==1)
    assert(entries["ProceduralDistributions.list.Shared.bags.items:1"]==2)
    assert(branches["counter:1"].min==0 and branches["counter:1"].max==2 and branches["counter:1"].forceForZones=="Town")
    assert(branches["counter:2"].min==1 and branches["counter:2"].max==3 and branches["counter:2"].forceForItems=="Fixture.CounterOnly")
    assert(branches["cabinet:1"].min==2 and branches["cabinet:1"].max==4 and branches["cabinet:1"].forceForRooms=="kitchen")
end
assert(mapped[105] and mapped[305] and not mapped[505] and not mapped[705],"Only matching native room metadata supplies locations")
for _,entry in ipairs({{item="CounterOnly",container="counter"},{item="CabinetOnly",container="cabinet"}}) do
    local row=search('id = "item:Fixture.'..entry.item..'"').rows[1]
    assert(Candidates.count(row.locationCandidates)==2)
    for _,candidate in Candidates.iter(row.locationCandidates) do
        assert(#candidate.evidence==3,"A shared room class cannot introduce another distribution's branches")
        local source
        for _,claim in ipairs(candidate.evidence) do
            if claim.conditions.containerType then source=claim.conditions.containerType end
        end
        assert(source==entry.container)
    end
end
local grouped=search('ALL(id = "item:Fixture.Tool" AND evidence = possible_source) WITHIN building')
assert(#grouped.entityIds==2 and #grouped.rows==2)
for _,id in ipairs(grouped.entityIds) do assert(id:match(":100$") or id:match(":300$")) end
for _,label in ipairs({"GlobalOnly","UnmappedOnly"}) do
    local row=search('id = "item:Fixture.'..label..'"').rows[1]
    assert(row.locationCount==0 and Candidates.count(row.locationCandidates)==0,"Global and unmatched sources remain unlocated")
end
assert(search('id = "item:Fixture.Tool" AND evidence = observation').total==0,"Mapped room metadata never establishes observed loot")
local limited=search('id = "item:Fixture.Tool"',{maxLocations=1})
assert(limited.total==1 and limited.countExact and limited.partial and not limited.locationsComplete)
local shallow=search('id = "item:Fixture.Tool"',{maxJoinDepth=2})
assert(shallow.total==1 and shallow.partial and shallow.rows[1].locationCount==0)

assert(callbacks==0 and snapshot.coverage.unresolvedRelations==0)
assert(Catalog.sourceRecordCount(partition)==21 and Catalog.sourceRelationCount(partition)==21,"The hand fixture has thirteen native records, three classes, five distributions and twenty-one joins")
assert(partition.coverage.distributions.roomClasses==3 and partition.coverage.distributions.unmappedClasses==2)
assert(partition.coverage.distributions.count==7,"Two containers retain five procedural branches and two unlocated direct sources")
local classIds,roomLinks={},{}
for record in Catalog.sourceRecords(partition) do
    if record.kind=="location_class" then
        assert(record.properties.containerType==nil,"Room classes carry no container-specific claim")
        classIds[record.id]=record.properties.roomCategory
    end
end
for edge in Catalog.sourceRelations(partition) do
    if classIds[edge.from] then
        assert(classIds[edge.from]=="kitchen" and not roomLinks[edge.to],"Each room-type target is joined once")
        roomLinks[edge.to]=true
    end
end
local second=run(bridge:catalogJob())
assert(Catalog.sourceRecordCount(partition)==Catalog.sourceRecordCount(second) and Catalog.sourceRelationCount(partition)==Catalog.sourceRelationCount(second),"Repeated discovery does not append graph data")
local canceled=bridge:catalogJob()
local linking=false
for _=1,1000 do
    local update=canceled.step(1)
    assert(not update.done and not update.error)
    if update.phase=="linking" and update.processed>0 then linking=true; break end
end
assert(linking,"The fixture reaches a cancellable linking checkpoint")
canceled.cancel()
assert(canceled.step(1).error=="Cancelled")

local function compactFixture(roomCount,containerCount)
    local records,relations,coverage,seen={{id="item:Fixture.Tool",kind="item"}},{},{},{["item:Fixture.Tool"]=true}
    local hashes,nextHash={},0
    local function hash(value)
        if not hashes[value] then nextHash=nextHash+1; hashes[value]=tostring(nextHash) end
        return hashes[value]
    end
    local context={call=function(value,method) return value and value[method] and value[method](value) end,
        items={["Fixture.Tool"]=definitions[1]},resolveItem=function() return definitions[1] end,
        hash=hash,pulse=function() end,build="fixture",modSignature="fixture"}
    local joins=CatalogRelations.new(context,records,relations,coverage,seen)
    for index=1,roomCount do
        local id="room:"..index
        records[#records+1]={id=id,kind="room"}
        joins:room("fixture_room",id)
        joins:room("fixture_room",id)
    end
    local containers={}
    for index=1,containerCount do
        containers["container"..index]={procedural=true,procList={{name="Shared",min=0,max=index}}}
    end
    joins:finish({fixture_room=containers},{list={Shared={rolls=1,items={"Fixture.Tool",1}}}})
    assert(#records==roomCount+3 and #relations==roomCount+containerCount+1)
    assert(coverage.distributions.roomClasses==1 and coverage.distributions.count==containerCount)
    local outgoing,incoming=0,0
    for _,edge in ipairs(relations) do
        if edge.from:sub(1,15)=="location_class:" then outgoing=outgoing+1
        elseif edge.from=="distribution:procedural:Shared" then incoming=incoming+1 end
    end
    assert(outgoing==roomCount and incoming==containerCount,"Repeated room registration preserves one shared join per target and every source branch")
    print("COMPACT rooms="..roomCount.." containers="..containerCount.." records="..#records.." relations="..#relations.." classes=1")
    local placeholder={}
    for index=#relations+1,350000 do relations[index]=placeholder end
    joins:edge("distribution:procedural:Shared","room:new","possible_source","possible_source")
    assert(#relations==350000 and joins.skipped==1,"Compaction retains the existing hard relation limit")
    for index=#records+1,78000 do records[index]=placeholder end
    assert(not joins:record("distribution:new","distribution","New",{}) and #records==78000,
        "Compaction retains the existing relation-record limit")
end
compactFixture(2,2)
compactFixture(10000,8)
SuburbsDistributions,ProceduralDistributions=nil,nil
print("PASS compact native room classes, conditional provenance, mapped queries, bounded graph, repeat and cancellation")
return "PASS compact catalog relations"
