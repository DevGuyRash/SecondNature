local Bridge=require "KnoxAtlas/Bridge"
local Candidates=require "KnoxAtlas/LocationCandidates"
local Catalog=require "KnoxAtlas/Catalog"
local Query=require "KnoxAtlas/Query"

local function run(job)
    for _=1,200000 do
        local result=job.step(41)
        assert(not result.error,result.error)
        if result.done then return assert(result.result) end
    end
    error("Catalog relation job did not finish")
end

local function list(values)
    return {size=function() return #values end,get=function(_,index) return values[index+1] end}
end

local function item(canonical,obsolete)
    return {getFullName=function() return canonical end,getDisplayName=function() return canonical end,
        getDisplayCategory=function() return "Fixture" end,getActualWeight=function() return 1 end,
        getObsolete=function() return obsolete==true end}
end

local book,needle,rag,result=item("Base.Book_Legal"),item("Base.Needle"),item("Base.RippedSheets"),item("Base.Hat_RagBandana")
local foreignNeedle,obsoleteBook=item("Addon.ForeignNeedle"),item("Base.ObsoleteBook",true)
local definitions={book,needle,rag,result,foreignNeedle,obsoleteBook}
local legacy={getFullType=function() return "Base.Sew" end,getName=function() return "Sew" end,
    getSource=function() return list({{isKeep=function() return true end,getItems=function() return list({"Base.Needle"}) end,
        getCount=function() return 1 end,getUse=function() return 0 end}}) end,
    getResults=function() return list({{getFullType=function() return "Base.Hat_RagBandana" end,getCount=function() return 1 end,
        getDrainableCount=function() return 0 end}}) end}
local returnedNeedle={getResourceType=function() return "Item" end,
    getPossibleResultItems=function() return list({needle}) end,getAmount=function() return 1 end,getMaxAmount=function() return 1 end}
returnedNeedle.getCreateToItemScript=function() return returnedNeedle end
local craft={getScriptObjectFullType=function() return "Base.Sew" end,getName=function() return "Sew" end,
    getInputs=function() return list({{getResourceType=function() return "Item" end,isKeep=function() return false end,
        isTool=function() return false end,getPossibleInputItems=function() return list({rag}) end,
        getCreateToItemScript=function() return returnedNeedle end,
        getAmount=function() return 2 end,getMaxAmount=function() return 2 end},
        {getResourceType=function() return "Fluid" end,getPossibleInputItems=function() error("Fluid items must not be requested") end}}) end,
    getOutputs=function() return list({{getResourceType=function() return "Item" end,
        getPossibleResultItems=function() return list({result}) end,getAmount=function() return 1 end,getMaxAmount=function() return 1 end}}) end}
local function building(label,id,x)
    local room={getName=function() return label end,getX=function() return x+1 end,getY=function() return 201 end,
        getW=function() return 8 end,getH=function() return 8 end,getZ=function() return 0 end,getIDString=function() return tostring(tonumber(id)+1) end}
    return {getIDString=function() return id end,getX=function() return x end,getY=function() return 200 end,
        getW=function() return 10 end,getH=function() return 10 end,getRooms=function() return list({room}) end}
end

getActivatedMods=function() return list({"KnoxAtlas"}) end
getLotDirectories=function() return list({"Muldraugh, KY"}) end
getTimestampMs=function() return 1000 end
getGameVersion=function() return "42.22.2" end
getScriptManager=function() return {getAllItems=function() return list(definitions) end,
    FindItem=function(_,name)
        for _,value in ipairs(definitions) do
            local canonical=value:getFullName()
            if canonical==name or canonical=="Base."..name or name=="ForeignNeedle" and canonical=="Addon.ForeignNeedle" then return value end
        end
    end,
    getAllVehicleScripts=function() return list({}) end,getAllRecipes=function() return list({legacy}) end,
    getAllCraftRecipes=function() return list({craft}) end} end
getWorld=function() return {getMetaGrid=function() return {getBuildings=function()
    return list({building("policelibrary","100",100),building("kitchen","300",300)}) end} end} end

local callbackCalls=0
local function forbidden() callbackCalls=callbackCalls+1; error("Discovery must not execute callbacks") end
SuburbsDistributions={
    policelibrary={shelves={procedural=true,procList={{name="PoliceLibraryLegal",min=0,max=99,forceForZones="TownZone"}}}},
    kitchen={counter={rolls=2,items={"RippedSheets",4,"UnknownDefinition",1},callback=forbidden}},
    all={shelves={rolls=1,items={"Needle",2}}},
    invalid=setmetatable({},{__index=forbidden}),
}
ProceduralDistributions={list={PoliceLibraryLegal={rolls=4,items={"Book_Legal",50,"Book_Legal",20,"RippedSheets",0,"ForeignNeedle",4,"ObsoleteBook",5},
    junk={rolls=1,items={"Needle",1}},callback=forbidden}}}
ItemPickerJava={fillContainer=forbidden,rollItem=forbidden,Parse=forbidden}
local bridge=Bridge.new(0)
local partition=run(bridge:catalogJob())
assert(callbackCalls==0,"Native generators and arbitrary callbacks remain untouched")
assert(partition.coverage.distributions.state=="partial")
assert(partition.coverage.distributions.unresolvedItems==1)
assert(partition.coverage.zones.state=="unavailable")
assert(partition.coverage.recipeRelations.count==5)
assert(partition.coverage.recipeRelations.unsupportedResources==1)
local snapshot=run(Catalog.buildJob({partition}))
assert(Catalog.resolve(snapshot,"recipe:legacy:Base.Sew") and Catalog.resolve(snapshot,"recipe:craft:Base.Sew"),"Recipe formats with identical names retain separate identities")
assert(snapshot.coverage.unresolvedRelations==0,"All emitted endpoints must exist")
local function search(expression)
    local ast,failure=Query.parse(expression)
    assert(ast,failure)
    return run(Query.searchJob(snapshot,ast,{kind="entity"}))
end
local candidates=search('ALL(id = "item:Base.Book_Legal" AND evidence = possible_source) WITHIN building')
assert(#candidates.entityIds==1 and candidates.entityIds[1]:match(":100$"),"Police legal books have one possible mapped library, not every building")
assert(candidates.rows[1].point.x==105 and candidates.rows[1].point.y==205)
local plainBook=search('id = "item:Base.Book_Legal"')
assert(#plainBook.rows==1 and plainBook.rows[1].locationCount==1,"Plain item search resolves the compact native source graph")
assert(plainBook.rows[1].point.x==105 and plainBook.rows[1].point.y==205)
assert(Candidates.at(plainBook.rows[1].locationCandidates,1).possible==true and plainBook.rows[1].requiresLocationChoice==true)
assert(Candidates.at(plainBook.rows[1].locationCandidates,1).point.x==105 and Candidates.at(plainBook.rows[1].locationCandidates,1).point.y==205)
local candidateEvidence=Candidates.at(plainBook.rows[1].locationCandidates,1).evidence
local weight,zone,container=false,false,false
for _,claim in ipairs(candidateEvidence) do
    assert(claim.evidence=="possible_source" and claim.applicability=="unknown","Each compact source join retains its own uncertainty")
    weight=weight or claim.conditions.nativeWeight==50 and claim.conditions.weightIsProbability==false
    zone=zone or claim.conditions.forceForZones=="TownZone"
    container=container or claim.conditions.containerPresence=="unverified"
end
assert(weight and zone and container,"Native weights, zone restrictions, and missing container presence remain explicit")
local plainNeedle=search('id = "item:Base.Needle"')
assert(plainNeedle.rows[1].locationCount==1,"Global fallback does not add guessed room coordinates to plain item search")
local plainOutput=search('id = "item:Base.Hat_RagBandana"')
assert(plainOutput.rows[1].locationCount==0,"Crafting roles cannot locate produced items")
assert(#search('ALL(id = "item:Base.Book_Legal" AND evidence = observation) WITHIN building').entityIds==0,"Static loot associations never become observations")
assert(#search('ALL(id = "item:Base.Needle" AND evidence = possible_source) WITHIN building').entityIds==1,"Global fallback remains unlocated while the library junk source stays possible")
assert(#search('ALL(id = "item:Base.Hat_RagBandana") WITHIN building').entityIds==0,"Recipe joins do not invent loot locations for outputs")
assert(#search('ALL(id = "item:Addon.ForeignNeedle") WITHIN building').entityIds==1,"Unqualified items use the native resolver rather than an assumed Base module")
assert(#search('ALL(id = "item:Base.ObsoleteBook") WITHIN building').entityIds==0,"Obsolete definitions remain searchable without claiming native loot eligibility")
local roles={}
for edge in Catalog.sourceRelations(partition) do
    if edge.to=="recipe:legacy:Base.Sew" or edge.to=="recipe:craft:Base.Sew" then
        roles[edge.kind]=(roles[edge.kind] or 0)+1
        assert(edge.claim.evidence=="definition")
    end
    if edge.kind=="possible_source" then
        assert(edge.claim.evidence=="possible_source" and edge.claim.applicability=="unknown")
        assert(edge.conditions.probability==nil)
    end
end
assert(roles.tool_for==1 and roles.ingredient_for==1 and roles.produced_by==3,"Nested create-to outputs are indexed once even if native IO references repeat")
local second=run(bridge:catalogJob())
assert(Catalog.sourceRecordCount(partition)==Catalog.sourceRecordCount(second) and Catalog.sourceRelationCount(partition)==Catalog.sourceRelationCount(second),"Repeated discovery does not append duplicates")
SuburbsDistributions,ProceduralDistributions=nil,nil
local missing=run(bridge:catalogJob())
assert(missing.coverage.distributions.state=="unavailable")
for edge in Catalog.sourceRelations(missing) do assert(edge.kind~="possible_source","Absent runtime distributions cannot be filled by guesses") end
local canceled=bridge:catalogJob()
canceled.step(1)
canceled.cancel()
assert(canceled.step(100).error=="Cancelled")
print("PASS native catalog acquisition, recipes, possible sources, mapped joins, missing data, repeat and cancellation")
