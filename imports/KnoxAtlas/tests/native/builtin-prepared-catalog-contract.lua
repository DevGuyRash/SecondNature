local providerReads=0
getModFileReader=function() providerReads=providerReads+1; error("Preparation must use only packaged modules") end
local BuiltinSnapshots=require "KnoxAtlas/BuiltinSnapshots"
local Catalog=require "KnoxAtlas/Catalog"
local Json=require "KnoxAtlas/Json"
local Packs=require "KnoxAtlas/Packs"
local Query=require "KnoxAtlas/Query"

local function finish(job)
    for _=1,2000000 do
        local state=job.step(100000)
        if state.done then assert(not state.error,state.error); return assert(state.result) end
    end
    error("Prepared catalog fixture job exceeded its bound")
end
local function clone(value)
    if value==Json.null or type(value)~="table" then return value end
    local out=Json.isArray(value) and Json.array() or {}
    for key,item in pairs(value) do out[key]=clone(item) end
    return out
end
local function comparisonView(value)
    if type(value)~="table" or value.locationLinks==nil then return value end
    local segments,links=value.relationSources,value.locationLinks
    assert(type(segments)=="table" and type(links)=="table" and type(links.relations)=="table",
        "Location index comparison requires its declared relation sources")
    local ordinals,declared={},0
    for ordinal,segment in pairs(segments) do
        assert(type(ordinal)=="number" and ordinal%1==0 and ordinal>=1 and ordinal<=#segments,
            "Declared relation sources must be a complete ordinal array")
        assert(type(segment)=="table" and ordinals[segment]==nil,
            "Every relation descriptor must have exactly one declared ordinal")
        ordinals[segment]=ordinal;declared=declared+1
    end
    assert(declared==#segments,"No declared relation source may be omitted")
    local relations=Json.isArray(links.relations) and Json.array() or {}
    local indexed=0
    for segment,index in pairs(links.relations) do
        local ordinal=assert(ordinals[segment],"Every indexed relation descriptor must belong to the catalog")
        assert(relations[ordinal]==nil,"An indexed relation ordinal cannot be repeated")
        relations[ordinal]=index;indexed=indexed+1
    end
    local copied=0
    for ordinal,index in pairs(relations) do
        assert(links.relations[segments[ordinal]]==index,"Every indexed value must remain bound to its declared source")
        copied=copied+1
    end
    assert(copied==indexed,"No indexed relation value may be omitted")
    local view=Json.isArray(value) and Json.array() or {}
    local indexView=Json.isArray(links) and Json.array() or {}
    for key,item in pairs(value) do view[key]=item end
    for key,item in pairs(links) do indexView[key]=item end
    indexView.relations=relations;view.locationLinks=indexView
    return view
end
local function same(expected,actual,path)
    expected,actual=comparisonView(expected),comparisonView(actual)
    path=path or "catalog"
    assert(type(expected)==type(actual),path.." must preserve its type")
    if type(expected)~="table" then assert(expected==actual,path.." must preserve its value"); return end
    assert(Json.isArray(expected)==Json.isArray(actual),path.." must preserve its array tag")
    for key,value in pairs(expected) do
        assert(actual[key]~=nil,path.." lost "..tostring(key))
        same(value,actual[key],path.."/"..tostring(key))
    end
    for key in pairs(actual) do assert(expected[key]~=nil,path.." added "..tostring(key)) end
end
local manifest=(require "KnoxAtlas/BuiltinSnapshotsData/Metadata").data.cache.manifest
local compiled=assert(BuiltinSnapshots.lookup(manifest))
local id=manifest.providerId
local function activate(config,overrides)
    local policy={enabled=true,reason="manual",nowMs=1000,build="42.22.2",mapId="fixture-active",activeMaps={"FixtureMap"},
        builtinSnapshot=BuiltinSnapshots.lookup,config={[id]=config or {enabled=true,policy="manual"}}}
    for key,value in pairs(overrides or {}) do policy[key]=value end
    local result=finish(Packs.refreshJob({manifest},{[id]=compiled},policy))
    assert(result.bytesRead==0 and #result.partitions==1,"The exact active view must reuse packaged records")
    local partition=result.partitions[1]
    partition.manifest.sourceClass="game_snapshot"
    return partition
end
local options={metadataMiB=96,textBytes=2048,byteAllowance=80*1048576}
local active=activate()
assert(#active.records==2452 and Catalog.sourceRelationCount(active)==40592,"The source descriptor must retain every shipped record and relation")
local prepared=assert(BuiltinSnapshots.preparedCatalog(active,{metadataMiB=96,textBytes=2048}),
    "Normal module loading must prepare the exact default active catalog")
assert(providerReads==0,"Preparation must not read arbitrary provider files")
assert(prepared.sources[id].manifest.sourceClass=="game_snapshot")
assert(prepared.resources.metadataMiB==96 and prepared.resources.budgetBytes==80*1048576)
assert(prepared.resources.accountedBytes<=prepared.resources.budgetBytes,"Prepared data must obey actual catalog accounting")
assert(prepared.postings.text.maxBytes==2048 and prepared.coverage.limits.textBytes==2048)
assert(prepared.coverage.limits.entities==80000 and prepared.coverage.limits.relations==400000,
    "The public byte allowance must preserve the global 96 MiB count limits")
assert(prepared.coverage.partial and prepared.coverage.unresolvedRelations>0,
    "The source alone must report absent live item endpoints and admitted relation limits truthfully")
local ordinary=finish(Catalog.buildJob({active},nil,options))
same(ordinary,prepared)
print("PASS every prepared entity, contribution, claim, relation, posting, source, coverage value and resource equals an ordinary completed build")

local kinds={}
for _,record in ipairs(active.records) do kinds[record.kind]=(kinds[record.kind] or 0)+1 end
local queries={}
for kind,count in pairs(kinds) do queries[#queries+1]={text='kind = "'..kind..'"',expected=count} end
queries[#queries+1]={text='id = "'..active.records[1].id..'"',expected=1}
for _,case in ipairs(queries) do
    local ast=assert(Query.parse(case.text))
    local settings={maxResults=10000,maxCandidates=10000,maxOps=20000000}
    local expected=finish(Query.searchJob(ordinary,ast,{kind="entity"},settings))
    local actual=finish(Query.searchJob(prepared,ast,{kind="entity"},settings))
    same(expected,actual,"query "..case.text)
    assert(actual.pending==false and actual.countExact and actual.total==case.expected,
        "Prepared indexes must answer exact queries against shipped record kinds and IDs")
end
print("PASS prepared kind and ID queries equal the ordinary catalog and independently counted source records")

assert(BuiltinSnapshots.preparedCatalog(activate(),options)==prepared,"Repeated refresh must reuse the prepared object")
assert(BuiltinSnapshots.preparedCatalog(activate({enabled=true,policy="manual",domains=clone(compiled.domains)}),options)==prepared,
    "Explicit full domain selection must preserve the exact default view")
assert(BuiltinSnapshots.preparedCatalog(activate({enabled=true,policy="manual",precedence="supplementary"}),options)==nil,
    "Precedence changes must fall back even when the owned record arrays are reused")
assert(BuiltinSnapshots.preparedCatalog(activate({enabled=true,policy="manual",domains=Json.array({"distributions"})}),options)==nil,
    "Partial domains must use the ordinary catalog path")
assert(BuiltinSnapshots.preparedCatalog(nil,options)==nil and BuiltinSnapshots.preparedCatalog(active,nil)==nil)
for _,changed in ipairs({{metadataMiB=32,textBytes=2048},{metadataMiB=128,textBytes=2048},
    {metadataMiB=96,textBytes=128},{metadataMiB=96,textBytes=16384},
    {metadataMiB=96,textBytes=2048,byteAllowance=32*1048576}}) do
    assert(BuiltinSnapshots.preparedCatalog(active,changed)==nil,"Changed catalog settings must use the ordinary path")
end
local function descriptor()
    local out={}
    for key,value in pairs(active) do out[key]=value end
    out.manifest=clone(active.manifest); out.coverage=clone(active.coverage)
    return out
end
for _,key in ipairs({"sourceId","signature","records","relationData"}) do
    local changed=descriptor(); changed[key]=type(changed[key])=="table" and {} or "fixture_mismatch"
    assert(BuiltinSnapshots.preparedCatalog(changed,options)==nil,"Changed partition "..key.." must use the ordinary path")
end
for _,key in ipairs({"modId","providerId","sourceId","datasetVersion","manifestChecksum","sourceClass","lineageId","evidence","applicability"}) do
    local changed=descriptor(); changed.manifest[key]="fixture_mismatch"
    assert(BuiltinSnapshots.preparedCatalog(changed,options)==nil,"Changed manifest "..key.." must use the ordinary path")
end
local changed=descriptor(); changed.manifest.selectedDomains=Json.array({"locations"})
assert(BuiltinSnapshots.preparedCatalog(changed,options)==nil)
changed=descriptor(); changed.manifest.fieldPrecedence.labels=2500
assert(BuiltinSnapshots.preparedCatalog(changed,options)==nil)
changed=descriptor(); changed.manifest.compatibility.builds=Json.array({"42.wrong"})
assert(BuiltinSnapshots.preparedCatalog(changed,options)==nil)
changed=descriptor(); changed.coverage.complete=true
assert(BuiltinSnapshots.preparedCatalog(changed,options)==nil)
assert(BuiltinSnapshots.preparedCatalog(active,options)==prepared,"Rejected views must not discard the valid fixed preparation")
assert(compiled.manifest.sourceClass=="game_snapshot" and compiled.checkedAtMs==0 and compiled.lastAttemptAtMs==0)
print("PASS exact identity, owned arrays, full domains, precedence, build, manifest, coverage and fixed setting fences")
print("PREPARED "..assert(Json.encode({sourceRecords=#active.records,sourceRelations=Catalog.sourceRelationCount(active),
    entities=Catalog.count(prepared),relations=prepared.coverage.relationCount,accountedBytes=prepared.resources.accountedBytes,
    budgetBytes=prepared.resources.budgetBytes,unresolvedRelations=prepared.coverage.unresolvedRelations})))
return "PASS the fixed built-in catalog is prepared at module load and safely reused only for the exact production view"
