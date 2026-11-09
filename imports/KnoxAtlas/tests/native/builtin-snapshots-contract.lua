local BuiltinSnapshots=require "KnoxAtlas/BuiltinSnapshots"
local Json=require "KnoxAtlas/Json"
local Packs=require "KnoxAtlas/Packs"

local function finish(job)
    for _=1,2000000 do
        local state=job.step(10000)
        if state.done then assert(not state.error,state.error); return state.result end
    end
    error("Bundled snapshot verification exceeded its job bound")
end
local function read(_,path,maximum)
    local filename=path:match("^media/knoxatlas/([A-Za-z0-9_.-]+)$")
    if not filename then return nil,"not_found" end
    local value=readFixture(filename)
    if #value>maximum then return nil,"oversized" end
    return value
end
local discovery=finish(Packs.discoverJob({"KnoxAtlas"},read,"42.22.2"))
local manifest
for _,value in ipairs(discovery.manifests) do if value.providerId=="pz_base_42_21" then manifest=value end end
assert(manifest,"The actual bundled manifest must pass native discovery")
local cached=assert(BuiltinSnapshots.lookup(manifest),"The actual owned manifest must match its compiled cache")
assert(#cached.records==2452 and #cached.relations==40592,"The cache must contain the complete shipped vanilla facts")
assert(Json.isArray(cached.records) and Json.isArray(cached.relations) and Json.isArray(cached.roads))
for _=1,1000 do
    local again=assert(BuiltinSnapshots.lookup(manifest))
    assert(again==cached and again.records==cached.records and again.relations==cached.relations,
        "Repeated lookup and reconnect must reuse the same immutable facts")
end
for _,key in ipairs({"modId","providerId","sourceId","datasetVersion","manifestChecksum"}) do
    local changed={}
    for field,value in pairs(manifest) do changed[field]=value end
    changed[key]="mismatched"
    assert(BuiltinSnapshots.lookup(changed)==nil,"A mismatched "..key.." must fall back to ordinary JSON loading")
    changed[key]=nil
    assert(BuiltinSnapshots.lookup(changed)==nil,"A missing "..key.." must fail closed")
end
assert(BuiltinSnapshots.lookup(nil)==nil and BuiltinSnapshots.lookup(false)==nil)
local ordinary=finish(Packs.refreshJob({manifest},{},{enabled=true,reason="manual",nowMs=0,
    build="42.22.2",mapId="fixture-active",activeMaps={"FixtureMap"},readModFile=read,
    config={pz_base_42_21={enabled=true,policy="manual"}}}))
assert(ordinary.ledger[1].status=="ready",ordinary.ledger[1].reason)
local reference=assert(ordinary.cache.pz_base_42_21)
local function same(expected,actual)
    assert(type(expected)==type(actual),"Compiled facts must preserve every value type")
    if type(expected)~="table" then assert(expected==actual,"Compiled facts must preserve every scalar value"); return end
    assert(Json.isArray(expected)==Json.isArray(actual),"Compiled facts must preserve every JSON array tag")
    for key,value in pairs(expected) do assert(actual[key]~=nil,"Compiled facts lost a key"); same(value,actual[key]) end
    for key in pairs(actual) do assert(expected[key]~=nil,"Compiled facts added a key") end
end
same(reference,cached)
for index,record in ipairs(reference.records) do assert(cached.records[index].id==record.id) end
for index,relation in ipairs(reference.relations) do assert(cached.relations[index].id==relation.id) end
assert(BuiltinSnapshots.lookup(manifest)==cached,"JSON verification must leave the shared cache unchanged")
print("PASS bundled cache equals actual native Packs normalization records=2452 orderedRelations=40592 errors=0")
return "PASS owned literal cache identity, repeated lookup, exact metadata and ordered facts; external packs use JSON"
