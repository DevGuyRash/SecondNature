local BuiltinSnapshots=require "KnoxAtlas/BuiltinSnapshots"
local Json=require "KnoxAtlas/Json"
local Packs=require "KnoxAtlas/Packs"
local Catalog=require "KnoxAtlas/Catalog"

local function finish(job)
    for _=1,2000000 do
        local state=job.step(10000)
        if state.done then assert(not state.error,state.error); return state.result end
    end
    error("Built-in activation exceeded its fixture job bound")
end
local function expanded(value)
    if value==Json.null or type(value)~="table" then return value end
    local out=Json.isArray(value) and Json.array() or {}
    for key,item in pairs(value) do
        if key~="relationData" and key~="relationFilter" and key~="recordSignature" and key~="relationDataSignature" then out[key]=expanded(item) end
    end
    if value.relationData then
        out.relations=Json.array()
        for relation in Catalog.sourceRelations(value) do out.relations[#out.relations+1]=relation end
    end
    return out
end
local reads=0
local function read(_,path,maximum)
    reads=reads+1
    local filename=path:match("^media/knoxatlas/([A-Za-z0-9_.-]+)$")
    if not filename then return nil,"not_found" end
    local value=readFixture(filename)
    if #value>maximum then return nil,"oversized" end
    return value
end
local function clone(value)
    if value==Json.null or type(value)~="table" then return value end
    local result=Json.isArray(value) and Json.array() or {}
    for key,item in pairs(value) do result[key]=clone(item) end
    return result
end
local function same(expected,actual,path)
    path=path or "snapshot"
    assert(type(expected)==type(actual),path.." must preserve its value type")
    if type(expected)~="table" then assert(expected==actual,path.." must preserve its value"); return end
    assert(Json.isArray(expected)==Json.isArray(actual),path.." must preserve its JSON array tag")
    for key,value in pairs(expected) do
        assert(actual[key]~=nil,path.." lost "..tostring(key))
        same(value,actual[key],path.."/"..tostring(key))
    end
    for key in pairs(actual) do assert(expected[key]~=nil,path.." added "..tostring(key)) end
end
local discovery=finish(Packs.discoverJob({"KnoxAtlas"},read,"42.22.2"))
local manifest
for _,value in ipairs(discovery.manifests) do if value.providerId=="pz_base_42_21" then manifest=value end end
assert(manifest,"The shipped snapshot must pass ordinary manifest discovery")
local id=manifest.providerId
local compiled=assert(BuiltinSnapshots.lookup(manifest))
local function run(previous,config,overrides,source)
    local policy={enabled=true,reason="manual",nowMs=1000,build="42.22.2",mapId="fixture-active",activeMaps={"FixtureMap"},
        readModFile=read,builtinSnapshot=BuiltinSnapshots.lookup,config={[id]=config or {enabled=true,policy="manual"}}}
    for key,value in pairs(overrides or {}) do policy[key]=value end
    return finish(Packs.refreshJob({source or manifest},previous or {},policy))
end

local reference=run(nil,nil,{builtinSnapshot=false})
assert(reference.ledger[1].status=="ready",reference.ledger[1].reason)
assert(reads>1,"The ordinary shipped snapshot must read its actual JSON segments")
reads=0
local first=run()
assert(reads==0 and first.bytesRead==0,"The exact guarded built-in snapshot must perform no JSON reads")
same(reference.cache,expanded(first.cache))
same(reference.partitions,expanded(first.partitions))
assert(first.cache[id]~=compiled and first.cache[id].manifest~=compiled.manifest,"Session metadata must have its own descriptor")
assert(first.cache[id].checkedAtMs==1000 and compiled.checkedAtMs==0,"Session checks must not change compiled timestamps")
assert(first.cache[id].records==compiled.records and first.cache[id].relationData==compiled.relationData)
local full=first.partitions[1]
assert(full.relationData==compiled.relationData and full.roads==compiled.roads,"A full view must reuse large immutable arrays")
local wrappers=0
for index,record in ipairs(full.records) do
    local original=compiled.records[index]
    assert(record.claims==original.claims,"The coordinate-free built-in claims require no activation rewrite")
    if record.kind=="location_class" then
        wrappers=wrappers+1
        assert(record~=original and record.name==record.id and #record.aliases==0,"Location-only activation must preserve generic label filtering")
        assert(original.name~=original.id,"The normalized record must retain its original name")
    else assert(record==original,"Fully selected distribution records require no copy") end
end
assert(wrappers>0 and wrappers<#full.records,"Only location-class records need small filtered wrappers")
assert(full.manifest.sourceClass=="external_snapshot" and full.manifest.applicability=="unknown")
assert(full.records[1].claims[1].sourceId==id and full.records[1].claims[1].evidence=="annotation")
reference.partitions=nil
print("PASS built-in activation exactly equals shipped JSON records, ordered relations, claims, domains and metadata")

for _,selection in ipairs({{"distributions"},{"locations"},{"labels"},{},{"locations","distributions"}}) do
    local config={enabled=true,policy="manual",domains=Json.array(selection),precedence="supplementary"}
    local expected=run(reference.cache,config,{builtinSnapshot=false,reason="interval",nowMs=2000})
    local actual=run(first.cache,config,{reason="interval",nowMs=2000})
    same(expected.partitions,expanded(actual.partitions))
    same(expected.roads,actual.roads)
    assert(reads==0,"Changing active domains must use the retained snapshot")
    assert(actual.partitions[1].manifest.fieldPrecedence.labels==2500)
    if #selection==2 then
        assert(actual.partitions[1].records==full.records and actual.partitions[1].relationData==full.relationData,
            "Explicit complete domain selection must reuse the full immutable view")
    elseif #selection==0 or selection[1]=="labels" then
        assert(#actual.partitions[1].records==0 and Catalog.sourceRelationCount(actual.partitions[1])==0,"Unselected domains must not escape the filter")
    end
end
print("PASS exact full, distributions, locations, labels, empty and supplementary views")

local again=run(first.cache,nil,{reason="interval",nowMs=2000,readModFile=false})
assert(again.cache[id]~=first.cache[id] and again.cache[id].manifest~=first.cache[id].manifest)
assert(again.cache[id].records==compiled.records and again.cache[id].relationData==compiled.relationData)
assert(again.partitions[1].records==full.records and again.partitions[1].relationData==full.relationData)
assert(again.cache[id].checkedAtMs==1000 and again.cache[id].lastAttemptAtMs==1000)
local refreshed=run(again.cache,nil,{nowMs=3000})
assert(refreshed.ledger[1].status=="not_modified" and refreshed.checks[id].checkedAtMs==3000)
assert(first.cache[id].checkedAtMs==1000 and compiled.checkedAtMs==0)
assert(refreshed.partitions[1].records==full.records and refreshed.partitions[1].relationData==full.relationData)
assert(reads==0,"Refresh and retained offline activation must not reread compiled facts")

local disabled=run(first.cache,{enabled=false,policy="manual"})
assert(disabled.ledger[1].status=="disabled" and #disabled.partitions==0)
local revoked=run(first.cache,nil,{revoked={[id]="fixture grant withdrawn"}})
assert(revoked.cache[id]==nil and revoked.checks[id]==nil and #revoked.partitions==0)
local quarantinePolicy={nowMs=4000,quarantined={[id]="fixture quarantine"},readModFile=function()
    error("A quarantined update must not authorize snapshot reads")
end}
local quarantined=run(first.cache,{enabled=true,policy="manual",precedence="supplementary"},quarantinePolicy)
assert(#quarantined.partitions==1 and quarantined.ledger[1].status=="stale" and quarantined.ledger[1].stale,
    "A rejected update retains the last validated permitted snapshot with a visible stale state")
assert(quarantined.cache[id].validated==true and quarantined.cache[id].signature==first.cache[id].signature)
assert(quarantined.partitions[1].records==full.records and quarantined.partitions[1].relationData==full.relationData,
    "Quarantine must retain the old built-in facts without accepting replacement data")
assert(quarantined.ledger[1].reason=="fixture quarantine" and quarantined.ledger[1].lastError=="fixture quarantine")
assert(quarantined.checks[id].checkedAtMs==1000 and quarantined.checks[id].lastAttemptAtMs==4000)
local retainedSnapshot=quarantined.ledger[1].retainedSnapshot
assert(retainedSnapshot.contributionState=="active" and retainedSnapshot.contentHash==first.cache[id].signature)
assert(retainedSnapshot.datasetVersion==manifest.datasetVersion and retainedSnapshot.datasetDate==manifest.effectiveDate
    and retainedSnapshot.checkedAtMs==1000,"A rejected update cannot promote retained revision or successful-check metadata")
assert(quarantined.partitions[1].manifest.fieldPrecedence.labels==2500,
    "The retained contribution must use the current supplementary policy")
local emptyQuarantine=run(first.cache,{enabled=true,policy="manual",domains=Json.array()},quarantinePolicy)
assert(#emptyQuarantine.partitions[1].records==0 and Catalog.sourceRelationCount(emptyQuarantine.partitions[1])==0,
    "Current domain selection also filters retained data after a rejected update")
local disabledQuarantine=run(first.cache,{enabled=false,policy="manual"},quarantinePolicy)
assert(#disabledQuarantine.partitions==0 and disabledQuarantine.ledger[1].status=="disabled"
    and disabledQuarantine.ledger[1].retainedSnapshot.contributionState=="inspection")
local unvalidated={}
for key,value in pairs(first.cache[id]) do unvalidated[key]=value end
unvalidated.validated=nil
local unverifiedQuarantine=run({[id]=unvalidated},nil,quarantinePolicy)
assert(#unverifiedQuarantine.partitions==0 and unverifiedQuarantine.ledger[1].status=="quarantined"
    and unverifiedQuarantine.ledger[1].retainedSnapshot.contributionState=="inspection",
    "Quarantine cannot activate a cache that never passed validation")
local absentQuarantine=run(nil,nil,quarantinePolicy)
assert(absentQuarantine.cache[id]==nil and #absentQuarantine.partitions==0 and absentQuarantine.ledger[1].status=="quarantined")
local retainedIncompatible=run(first.cache,nil,{build="42.wrong",quarantined=quarantinePolicy.quarantined})
assert(#retainedIncompatible.partitions==0 and retainedIncompatible.ledger[1].status=="quarantined"
    and retainedIncompatible.ledger[1].retainedSnapshot.contributionState=="inspection")
assert(reads==0 and quarantined.bytesRead==0,"Quarantine controls cannot read rejected built-in data")
local incompatible=run(nil,nil,{build="42.wrong"})
assert(#incompatible.partitions==0 and incompatible.cache[id]==nil and incompatible.ledger[1].status=="quarantined")
local previousBuild=run(nil,nil,{build="42.21"})
assert(#previousBuild.partitions==0 and previousBuild.cache[id]==nil and previousBuild.ledger[1].status=="quarantined",
    "A 42.22.2 dataset must not claim compatibility with the previous 42.21 build")
local rolledBack=run(first.cache,nil,{nowMs=999})
assert(rolledBack.ledger[1].status=="clock_wait" and rolledBack.cache[id].checkedAtMs==1000)
assert(reads==0,"Blocked or deferred checks must not read built-in data")

local limited=clone(manifest); limited.minimumIntervalSeconds=60
local initial=run(nil,nil,nil,limited)
local cooldown=run(initial.cache,nil,{nowMs=2000,checks=initial.checks},limited)
assert(cooldown.ledger[1].status=="cooldown" and cooldown.cache[id].checkedAtMs==1000)
assert(cooldown.checks[id].lastAttemptAtMs==1000 and reads==0)
print("PASS per-session history, repeat refresh, offline retention, disabling, revocation, quarantine, build, clock and cooldown gates")

local tiny=assert(Json.encode({records={{id="item:Fixture.Guard",kind="item",domain="distributions",name="Guard fallback",properties={}}}}))
for _,key in ipairs({"modId","providerId","sourceId","datasetVersion","manifestChecksum"}) do
    local changed=clone(manifest); changed[key]="guard_mismatch"
    if key=="providerId" then changed.sourceId=changed.providerId end
    changed.segments=Json.array({"media/knoxatlas/guard.json"})
    local fallbackReads=0
    local result=run(nil,nil,{config={[changed.providerId]={enabled=true,policy="manual"}},readModFile=function()
        fallbackReads=fallbackReads+1; return tiny
    end},changed)
    assert(fallbackReads==1,"A mismatched "..key.." must use passive JSON intake")
    assert(result.ledger[1].status=="ready",result.ledger[1].reason)
    assert(result.cache[changed.providerId].records~=compiled.records and result.partitions[1].records[1].id=="item:Fixture.Guard")
end
local invalid=clone(manifest); invalid.datasetVersion="guard_mismatch"; invalid.segments=Json.array({"media/knoxatlas/guard.json"})
local rejected=run(nil,nil,{readModFile=function() return '{"records":[{"id":"item:Fixture.Bad","kind":"item","name":"Bad","point":{"x":1,"y":1,"z":0,"mapId":"active_world"}}]}' end},invalid)
assert(rejected.ledger[1].status=="error" and #rejected.partitions==0 and rejected.cache[id]==nil,
    "A guard mismatch must retain ordinary coordinate validation")
local failure=run(first.cache,nil,{nowMs=4000,readModFile=function() return "{broken JSON" end},invalid)
assert(failure.ledger[1].status=="error" and failure.ledger[1].stale and failure.cache[id].lastAttemptAtMs==4000)
assert(failure.partitions[1].records==full.records and failure.partitions[1].relationData==full.relationData,
    "A failed replacement must retain the previous valid built-in view")
assert(first.cache[id].lastAttemptAtMs==1000 and compiled.lastAttemptAtMs==0,"Failed attempts must change only their session descriptor")
local backoff=run(failure.cache,{enabled=true,policy="combined"},{reason="interval",nowMs=5000,checks=failure.checks,
    readModFile=function() error("A deferred retry must not read") end},invalid)
assert(backoff.ledger[1].status=="backoff" and backoff.checks[id].lastAttemptAtMs==4000)
local noRetention=clone(manifest); noRetention.cache.retentionAllowed=false
local withdrawn=run(first.cache,nil,nil,noRetention)
assert(withdrawn.cache[id]==nil and withdrawn.checks[id]==nil and #withdrawn.partitions==0)
local tagged=clone(reference.cache[id]); tagged._builtin=true
local retained=run({[id]=tagged},nil,{reason="interval",nowMs=2000,readModFile=false})
assert(retained.cache[id].records~=compiled.records and retained.partitions[1].relationData~=compiled.relationData,
    "A JSON data tag must not authorize immutable compiled views")
assert(compiled.checkedAtMs==0 and compiled.lastAttemptAtMs==0 and compiled.manifest.sourceClass=="game_snapshot")
assert(full.manifest.fieldPrecedence.labels==500 and full.manifest.selectedDomains[1]==compiled.domains[1])
print("PASS all identity mismatches use JSON, failed JSON validation stays failed, and forged cache tags cannot bypass pointer checks")
return "PASS built-in activation preserves JSON semantics without data reads or large refresh copies"
