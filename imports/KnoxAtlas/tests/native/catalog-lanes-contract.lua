local Catalog=require "KnoxAtlas/Catalog"
local Composition=require "KnoxAtlas/CatalogComposition"
local Scheduler=require "KnoxAtlas/Scheduler"
local Query=require "KnoxAtlas/Query"
local App=require "KnoxAtlas/App"
local function clock() return probeNanos()/1000000 end
local ticks=0
local function finish(job)
    local value,failure
    local scheduler=Scheduler.new(clock)
    scheduler:submit(job,function(result,error) value=result; failure=error end)
    for _=1,1000000 do
        scheduler:tick(1,1000); ticks=ticks+1
        if #scheduler.jobs==0 then assert(not failure,failure); return assert(value) end
    end
    error("native catalog lane contract exceeded its sliced work limit")
end
local function partition(id,class,records)
    return {sourceId=id,signature=id..":contract",manifest={sourceClass=class,lineageId=id},records=records,relations={},coverage={}}
end
local function records(prefix,count,note)
    local out={}
    for i=1,count do out[i]={id=prefix..":"..i,kind=prefix=="waypoint" and "waypoint" or "item",name=prefix.." record "..i,properties={note=note and note..":"..i}} end
    return out
end
local function build(parts,allowance)
    local job=Catalog.buildJob(parts,nil,{metadataMiB=96,textBytes=128,byteAllowance=allowance})
    job.key="catalog-contract"; job.priority=5
    return finish(job)
end
local initialPrivate=build({partition("knoxatlas:private","private",records("waypoint",1,"private marker"))},96*1048576-4096)
local publicSource=partition("public","local",records("item",3500,string.rep("public pressure ",512)))
local initialAllowance=Composition.allowance(initialPrivate,96*1048576)
local initialPublic=build({publicSource},initialAllowance)
local initial=finish(Composition.job(initialPrivate,initialPublic,{metadataMiB=96}))
assert(initial.catalog and initial.catalog.resources.accountedBytes<=96*1048576)
local moderatePartition=partition("knoxatlas:private","private",records("waypoint",1901,string.rep("private growth ",545)))
local moderatePrivate=build({moderatePartition},96*1048576-4096)
assert(Catalog.count(initialPublic)==3500 and Catalog.count(moderatePrivate)==1901,
    "The pressure fixture must retain all 3500 public and 1901 private records")
assert(initialPublic.resources.accountedBytes>Composition.allowance(moderatePrivate,96*1048576),
    "private growth lowers future admission below the already completed public catalog")
local policy,configuration="fixture-policy","96:128"
local function input(parts,config)
    local values={config}
    for _,part in ipairs(parts) do values[#values+1]=part.sourceId.."="..assert(Catalog.partitionSignature(part)) end
    return table.concat(values,"|")
end
local app=setmetatable({settings={["storage.ramMiB"]=96,["search.maxFieldBytes"]=128},
    scheduler=Scheduler.new(clock),catalog=initial.catalog,scope={},packPartitions={},indexDirty=true,
    partitions={private=moderatePartition,public=publicSource},
    catalogLanes={configuration=configuration,policy=policy,accessPolicy=policy,
        private={ready=moderatePrivate,input=input({moderatePartition},configuration)},
        public={ready=initialPublic,input=input({publicSource},configuration..":"..policy)}}},App)
app._catalogPolicy=function() return policy,policy end
app.runQuery=function() end
app.publish=function() end
app._error=function(_,_,failure) error(failure) end
app:_queueIndex()
assert(app.catalogLanes.public.ready==initialPublic,"future admission estimates cannot discard a completed public snapshot")
for _=1,100000 do
    if #app.scheduler.jobs==0 then break end
    app.scheduler:tick(1,1000)
end
assert(#app.scheduler.jobs==0 and Catalog.resolve(app.catalog,"waypoint:1900"))
assert(Catalog.resolve(app.catalog,"item:1") and app.catalog.resources.accountedBytes<=96*1048576,
    "a completed public catalog and newer private visits publish when actual combined accounting fits")
local growingPrivate=build({partition("knoxatlas:private","private",records("waypoint",900,string.rep("private growth ",1230)))},96*1048576-4096)
assert(Catalog.count(growingPrivate)==900,"private records retain priority under public pressure")
local reducedAllowance=Composition.allowance(growingPrivate,96*1048576)
assert(reducedAllowance>8192 and reducedAllowance<initialAllowance,"completed private growth reduces public admission")
local reducedPublic=build({publicSource},reducedAllowance)
assert(Catalog.count(reducedPublic)<Catalog.count(initialPublic),"a smaller staged public catalog releases retained accounting for private growth")
local combined=finish(Composition.job(growingPrivate,reducedPublic,{metadataMiB=96}))
assert(combined.catalog and combined.catalog.resources.accountedBytes<=96*1048576)
assert(combined.catalog.resources.components.private==growingPrivate.resources.accountedBytes)
assert(combined.catalog.resources.components.public==reducedPublic.resources.accountedBytes)
local search=finish(Query.searchJob(combined.catalog,assert(Query.parse('id = "waypoint:900"')),{},
    {fuzzy=false,maxFieldBytes=128,maxResults=10}))
assert(search.total==1 and search.rows[1].id=="waypoint:900","private search works in the bounded composed native catalog")
local rejected=finish(Composition.job(growingPrivate,initialPublic,{metadataMiB=32}))
assert(rejected.budgetLimited and not rejected.catalog,"an oversized pair cannot publish a fabricated combined charge")
local unsupported=finish(Composition.job(growingPrivate,nil,{metadataMiB=96,budgetLimited=true}))
assert(unsupported.catalog.coverage.partial and unsupported.catalog.resources.exhausted)
assert(unsupported.catalog.coverage.gaps[#unsupported.catalog.coverage.gaps].reason=="public metadata accounting budget reached")
assert(unsupported.catalog.resources.accountedBytes==growingPrivate.resources.accountedBytes+unsupported.compositionBytes)
assert(unsupported.compositionBytes>=4096 and unsupported.catalog.resources.accountedBytes<=96*1048576)
assert(ticks>10,"native builds and composition run through the configured one millisecond scheduler slices")
return "PASS native catalog lanes, private growth, public reduction, shared 96 MiB accounting, unsupported allowance and exact search at one millisecond"
